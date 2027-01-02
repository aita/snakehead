(* SPDX-License-Identifier: MIT *)
(* Checking attributes read, `o.x`: of an object, a union, an exception, or by what dynamic code may have stored. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_inferred
open Check_functions
open Check_calls
open Check_classes
module A = H1.Tree
module W = H1.Walk
module Lower = H1.Lower

(* A FrameSummary's attribute CPython has and this one has not *)
let frame_summary_attribute loc (c : cls) attr =
  if is_frame_summary c && List.mem attr [ "end_lineno"; "colno"; "end_colno"; "locals" ] then
    traceback_not_yet loc (Printf.sprintf "FrameSummary.%s" attr)

(* Whether an object of [c] may have a __getattr__ (of dynamic code), which is asked for an attribute that is not there *)
let asks_getattr (c : cls) =
  dynamic_now () && (find_method c "__getattr__" <> None
                     || List.exists (fun (d : cls) -> derives d (generic_of c) && List.exists (fun (m : meth) -> m.mname = "__getattr__") d.methods) !all_classes)

(* A field narrowed by `is not None` read for its attribute or method [attr]: None by then is
   CPython's AttributeError, which names it (SPEC.md 4.3 row 11) *)
let attribute_read (b : expr) attr =
  match b.e with
  | NotNone (y, Passed) -> { b with e = NotNone (y, Attr attr) }
  (* (a class held by value: `C | None` is a union with one) *)
  | UnionGet (({ ty = TUnion [ TClass c; TNone ]; _ } as y), 0) when c.value && may_change y -> { b with e = NotNone (y, Attr attr) }
  | NarrowedAs (y, d, None, Passed) -> { b with e = NarrowedAs (y, d, None, Attr attr) }
  (* a module variable that another thread may have set to None since the test *)
  | Local { vglobal = Some _; vty = TOptional _ as t; _ } when Syntax.Threads.atomic () && (match b.ty with TClass _ -> true | _ -> false) ->
    { b with e = NotNone ({ b with ty = t }, Attr attr) }
  | _ -> b

(* An attribute every exception has (Builtins.exception_attributes), read through the runtime *)
let exception_attribute loc (b : expr) attr =
  let rt ?(fails = false) ~allocates name ty =
    call_rt (runtime ~fails ~allocates ~escape:ArgsPrinted (CFunc ("snakehead::exception_" ^ name))) ty loc [ b ] in
  match attr with
  (* (dynamic code's: the tuple itself, an Any wherever it goes) *)
  | "args" when Hashtbl.mem dynamic_mods !cur_mod -> dyn "getattr:args" TAny loc [ b ]
  | "args" -> rt ~allocates:(Some "allocates the tuple () at its first read") "args" (TTupleOf TAny)
  | "__cause__" -> rt ~allocates:nothing "cause" (TOptional (TClass Exceptions.base_exc))
  | "__context__" -> rt ~allocates:nothing "context" (TOptional (TClass Exceptions.base_exc))
  | "__suppress_context__" -> rt ~allocates:nothing "suppress_context" TBool
  | "__notes__" -> rt ~allocates:nothing ~fails:true "notes" (TList TStr)
  | "__traceback__" ->
    rt ~allocates:(Some "resolves the traceback's entries at its first read, which allocates") "traceback_read" (TOptional TTraceback)
  | _ -> invalid_arg "Check_attributes.exception_attribute"

(* Why [c] has no field [attr] yet where its __init__, whose types an inference run fills, does
   assign self.[attr]: the field's type is not known before a call of the constructor
   fills the __init__'s parameters, so the field is not declared yet. None where the __init__
   has its hints or does not assign self.[attr]: the class does not have the field. *)
let field_of_implicit_init (c : cls) attr =
  match find_method c "__init__" with
  | Some m when implicit_meth m -> (
    match m.mast.fargs.args with
    | [] -> None
    | self :: _ ->
      let rec values (body : A.stmt list) =
        List.concat_map (fun (s : A.stmt) ->
            let own = match s.s with
              | A.Assign (ts, v) ->
                (* self.f = v, or a tuple target (self.a, self.b = a, b): the value at its place *)
                let rec of_target (t : A.expr) (v : A.expr option) = match t.desc with
                  | A.Attribute ({ desc = A.Name (n, _); _ }, f) when n = self.name && f = attr -> [ v ]
                  | A.Tuple xs | A.List xs -> (
                    match Option.map (fun (v : A.expr) -> v.desc) v with
                    | Some (A.Tuple vs | A.List vs) when List.length vs = List.length xs ->
                      List.concat (List.map2 (fun x v -> of_target x (Some v)) xs vs)
                    | _ -> List.concat_map (fun x -> of_target x None) xs)
                  | _ -> [] in
                List.concat_map (fun t -> of_target t (Some v)) ts
              | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name (n, _); _ }, f); _ }, _, v, _) when n = self.name && f = attr -> [ v ]
              | _ -> [] in
            own @ List.concat_map values (W.blocks s)) body in
      let init = m.mcls.cname ^ ".__init__" in
      match values m.mast.body with
      | [] -> None
      | vs ->
        (* the parameter the field is assigned from, where it is one without a hint *)
        let param = List.find_map (function
            | Some ({ desc = A.Name (n, _); _ } : A.expr) ->
              List.find_map (fun p -> if p.pname = n && Implicit.is_placeholder p.pty then Some n else None) m.msig.params
            | _ -> None) vs in
        Some (match param with
            | Some p ->
              Printf.sprintf "the type of %s.%s is not known yet here (%s's parameter %s has no hint and no call before this use fills it): annotate %s in %s"
                c.cname attr init p p init
            | None ->
              Printf.sprintf "the type of %s.%s is not known yet here (%s has parameters without hints and no call before this use fills them): annotate the parameters of %s"
                c.cname attr init init))
  | _ -> None

(* o.x of an attribute of the class that objects are given one of too: the object's where it is set,
   else what the class of the object gives *)
let instance_attribute fs loc (b : expr) (c : cls) (f : field) =
  let k = Hashtbl.length fs.vars in
  let hidden name ty = let v = new_var name ty in Hashtbl.replace fs.vars v.vname v; v in
  let o, held = match b.e with
    | Self | Local { vglobal = None; boxed = false; _ } -> (b, [])
    | _ -> let v = hidden (Hidden.attribute_of k) b.ty in (mk (Local v) b.ty loc, [ mk_stmt (Assign (v, b)) loc ]) in
  let ty = member_ty c f.fty in
  let r = hidden (Hidden.attribute_value k) ty in
  let own = mk_stmt (Assign (r, mk (Field (o, c, f)) ty loc)) loc in
  let of_class = mk_stmt (Assign (r, expect_ty loc ~target:ty (class_constant fs loc c f.fname (Some o)))) loc in
  narrowed_field fs (mk (Comp (held @ [ mk_stmt (If (mk (HasField (o, f, false)) TBool loc, [ own ], [ of_class ])) loc ], r)) ty loc)

(* a class given for `self`: C of C.m(), cls of a class method *)
let is_class_object _fs (b : expr) = match b.e with
  | Call (Builtin { bk = ClassObject _; _ }, _, _) -> true
  | Self -> (match fctx.binding with Class _ -> true | _ -> false)
  | Local v -> (match fctx.binding with Class (Some n) -> v.vname = n | _ -> false)
  | _ -> false

(* Whether [c] has a method of the name of a field of a base's: which of the two an object has is asked as it runs *)
let method_over_field (c : cls) attr =
  let rec go (c : cls) =
    if List.exists (fun (f : field) -> f.fname = attr) (generic_of c).fields then false
    else List.exists (fun (m : meth) -> m.mname = attr) (generic_of c).methods || (match c.base with Some b -> go b | None -> false) in
  dynamic_now () && Dynamic.is_stored attr && go c

(* What `b.attr` is read from: a T of a `T | None` of dynamic code, but for what None has too *)
let none_attr (b : expr) attr = if may_be_none b && String.starts_with ~prefix:"__" attr then b else settle (Attr attr) b

let checked_by_name loc ~target x = Hashtbl.replace Whose.checked (!Syntax.Diag.file, loc) (); dyn_to loc ~target x

(* The number that a class's body gives the attribute of the variable [var], which one statement of the program binds (Dynamic.bound_once),
   as a constant: of constants, of such attributes before it and of float() of them. None for any other value *)
let class_number fs var loc : A.expr option =
  let rec value var = match Syntax.Made.parts var with
    | Some (kind, [ cls; n ]) when kind = Syntax.Made.class_attr && Dynamic.bound_once ~cls n ->
      Option.bind (Hashtbl.find_opt Dynamic.attr_values (!Syntax.Diag.file, cls, n)) (fun v -> W.const_value (constants (Lower.of_syntax v)))
    | _ -> None
  and constants (e : A.expr) = match e.desc with
    | A.Name (n, _) -> (match Option.bind (value n) (literal e.loc) with Some k -> k | None -> e)
    | A.BinOp (a, op, b) -> { e with desc = A.BinOp (constants a, op, constants b) }
    | A.UnaryOp (op, a) -> { e with desc = A.UnaryOp (op, constants a) }
    | A.Call ({ desc = A.Name ("float", _); _ }, [ x ], []) when builtin_name fs "float" ->
      let float f = Option.value (literal e.loc (W.CFloat f)) ~default:e in
      (match W.const_value (constants x) with Some (W.CInt n) -> float (Int64.to_float n) | Some (W.CFloat f) -> float f | _ -> e)
    | _ -> e
  and literal loc (k : W.const) : A.expr option =
    let signed minus x = Some (if minus then A.mk (A.UnaryOp (A.USub, x)) loc else x) in
    match k with
    | W.CInt n when n <> Int64.min_int -> signed (n < 0L) (A.mk (A.Constant (A.Int (Int64.to_string (Int64.abs n)))) loc)
    | W.CFloat f when Float.is_finite f ->
      signed (Float.sign_bit f) (A.mk (A.Constant (A.Float (Float.abs f, Syntax.Float_text.literal (Float.abs f)))) loc)
    | _ -> None in
  if not !Syntax.Int_mode.bigint then None else Option.bind (value var) (literal loc)

(* A type whose values an Any holds as they are, so that what is read back is what was put in *)
let kept_in_any (t : ty) = match t with
  | TInt | TFloat | TBool | TStr | TBytes -> true
  | TClass c | TOptional (TClass c) -> not c.value && not c.cbuiltin && c.chost = None && c.tparams = [] && unboxable (TClass c) = None
  | _ -> !Implicit.active && Implicit.is_placeholder t

(* The classes that may answer to the name [attr] of [b], where the whole program says which: those that define it (Whose), all
   declared by now, of an object of a class that has it not those below that class. None where an object that is of none of them
   may have it with a value of another kind *)
let whose (b : expr) attr : cls list =
  let above = match b.ty with TClass c -> Some (generic_of c) | _ -> None in
  (* (a computed name may be this one, of the objects that it is stored to) *)
  let by_a_name = (Dynamic.may_store attr || !Whose.by_dict) && (match above with
      | Some c -> !Dynamic.stores_so ~cname:(Syntax.Nested.own_name c.cname) attr
      | None -> !stored_to_by_names !cur_mod b.loc attr) in
  if by_a_name || !Dynamic.late_names || List.exists (fun o -> !Anys.stored_so ~origin:o attr) (Anys.from Anys.Any_set @ !Whose.by_dict_std)
     || (match above with None -> Whose.is_built_in attr | Some c -> String.starts_with ~prefix:"__" attr || subclass c Exceptions.base_exc) then []
  else
    (* (of a standard module, where the program may have an object of its where that may be anything; an exception comes by an except clause) *)
    let possible m (c : cls option) = !Anys.std_objects m || (match c with Some c -> subclass c Exceptions.base_exc && !Anys.std_raised () | None -> false) in
    let names = Hashtbl.find_all Whose.definers attr
                @ List.filter_map (fun (n, m) -> if possible m (List.find_opt (fun (c : cls) -> c.cname = n && c.cmod = m) !all_classes) then Some n else None) (Hashtbl.find_all Whose.definers_std attr) in
    let own (c : cls) = c.fields <> [] && List.exists (fun (f : field) -> f.fname = attr) c.fields || List.exists (fun (m : meth) -> m.mname = attr) c.methods in
    let there (c : cls) = not (Stdmods.is_std_module c.cmod) || possible c.cmod (Some c) in
    let here = List.filter (fun (c : cls) -> generic_of c == c && (List.mem c.cname names || own c) && there c) !all_classes in
    let plain (c : cls) = List.mem c.cname names && c.tparams = [] && c.chost = None && not c.cbuiltin in
    match above with
    | None -> if List.length here = List.length names && List.for_all plain here then here else []
    | Some c ->
      (* (one of a module that imports this one is not declared yet: by its name and its bases') *)
      let count n l = List.length (List.filter (( = ) n) l) in
      let later = List.filter (fun n -> count n names > count n (List.map (fun (k : cls) -> k.cname) here)) names in
      let own = Syntax.Nested.own_name in
      let below = List.filter (fun k -> derives k c) here in
      (* (an object of [c] itself has the one of a class above) *)
      let rec inherits (k : cls) = match k.base with
        | Some b -> List.memq (generic_of b) here || List.mem (generic_of b).cname names || inherits (generic_of b)
        | None -> false in
      if not (List.memq c below) && inherits c then [] else
      if List.exists (fun n -> Dynamic.derives (own n) (own c.cname)) later || not (List.for_all plain below) then [] else below

(* ... and whether an __init__ of its classes sets the field, whatever happens *)
let set_by_init (c : cls) attr =
  let sets (m : meth) = m.mname = "__init__" && List.exists (fun (s : A.stmt) -> match s.s with
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> match t.desc with A.Attribute ({ desc = A.Name ("self", _); _ }, n) -> n = attr | _ -> false) ts
      | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name ("self", _); _ }, n); _ }, _, Some _, _) -> n = attr
      | _ -> false) m.mast.body in
  let rec go (c : cls) = c.dataclass || List.exists sets c.methods || (match c.base with Some b -> go (generic_of b) | None -> false) in
  go (generic_of c)

(* Whether o.attr of an object of [c] is looked up as it runs, though the class has the method: where dynamic code of the
   program stores that name (Dynamic.stored), the object, or a class below, may have another value for it *)
let stored_over fs (b : expr) (c : cls) attr =
  dynamic_now () && own_value_over c attr
  && (match find_method c attr with Some m -> not (is_property m) || Dynamic.is_class_stored attr | None -> false)
  && unboxable b.ty = None && not (is_class_object fs b)

(* An attribute of a traceback entry (SPEC.md 4.2, E3): tb_next and tb_lineno, read
   through the runtime; frames and bytecode cannot be inspected. *)
let traceback_attribute loc (b : expr) attr =
  let rt name ty = call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc ("snakehead::traceback_" ^ name))) ty loc [ b ] in
  match attr with
  | "tb_next" -> rt "next" (TOptional TTraceback)
  | "tb_lineno" -> rt "lineno" TInt
  | "tb_frame" | "tb_lasti" ->
    error loc "a traceback's %s is not supported: frames and bytecode cannot be inspected (tb_next and tb_lineno can be read, SPEC.md 4.2)" attr
  | _ -> error loc "a traceback has no attribute %s (tb_next and tb_lineno can be read)" attr

(* What [of_member] gives of the member that [b], a union of [ts], holds, one of [left]: [b] read once, and of the
   union of the types where they differ *)
let of_each_member fs loc (b : expr) ts left (of_member : expr -> expr) =
  bind_first fs "union" loc b (fun b ->
      let reads = List.map (fun t ->
          let k = Option.get (List.find_index (equal_ty t) ts) in
          (k, of_member (mk (UnionGet (b, k)) t b.loc))) left in
      (* (dynamic code: a call that gives nothing beside others that give a value, as a method that only raises) *)
      let as_ ty k (r : expr) = match r.e with
        | (Call _ | CallValue _ | Comp _) when r.ty = TNone && dynamic_now () ->
          let res = new_var (Hidden.part (Printf.sprintf "union_none%d" k) loc) ty in
          mk (Comp ([ mk_stmt (ExprStmt r) loc; mk_stmt (Assign (res, expect_ty loc ~target:ty (mk None_ TNone loc))) loc ], res)) ty loc
        | _ -> expect_ty loc ~target:ty r in
      if List.for_all (fun (_, (r : expr)) -> r.ty = TNone) reads then begin
        (* calls without a result: statements *)
        let rec chain = function
          | [] -> []
          | [ (_, r) ] -> [ mk_stmt (ExprStmt r) loc ]
          | (k, r) :: rest -> [ mk_stmt (If (mk (IsInstance (b, k)) TBool loc, [ mk_stmt (ExprStmt r) loc ], chain rest)) loc ] in
        let res = new_var (Hidden.part "union_none" loc) TNone in
        mk (Comp (chain reads @ [ mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
      end
      else
      let types = List.fold_left (fun acc (_, (r : expr)) -> if List.exists (equal_ty r.ty) acc then acc else acc @ [ r.ty ]) [] reads in
      let ty = match types with [ t ] -> t | ts when dynamic_now () && List.mem TAny ts -> TAny | ts -> Types.union_ty loc (List.map (fun t -> (loc, t)) ts) in
      let rec chain = function
        | [] -> assert false
        | [ (k, r) ] -> as_ ty k r
        | (k, r) :: rest -> mk (IfExp (mk (IsInstance (b, k)) TBool loc, as_ ty k r, chain rest)) ty loc in
      chain reads)

(* The members of the union [ts] that [given] may hold where it is read *)
let union_left (given : expr) ts =
  match List.assq_opt given fctx.narrowed_reads with Some (TUnion us) -> us | _ -> ts

let rec field_access fs loc (b : expr) attr =
  let b = none_attr b attr in
  let given = b in
  let b = attribute_read (as_bound (param_any b)) attr in
  (* no field, property or value of the name in the program's classes, which would hide a built-in exception's *)
  let bare c = ensure_fields fs.menv c ~reader:fs; find_field c attr = None && find_method c attr = None && const_owner c attr = None in
  match b.ty with
  | TClass _ when Cdata_check.is_cdata b.ty -> Cdata_check.attribute loc b attr
  (* a member's value, in dynamic code, where each is a constant of one type *)
  | TClass c when attr = "value" && Dynamic.enum_value c <> None && (match find_method c "value" with Some m -> is_property m && m.mcls.cmod = Dynamic.enum_module | None -> false) ->
    let t = Option.get (Dynamic.enum_value c) in
    let m = Option.get (find_method c "value") in
    call_builtin_ (AnyGet t) t loc [ mk (Call (Method m, [ b ], [ 0 ])) TAny loc ] [ 0 ]
  | TArray _ when Array_check.attribute loc b attr <> None -> Option.get (Array_check.attribute loc b attr)
  | TClass c when is_typeddict c ->
    error loc "a TypedDict's keys are read as d[\"%s\"] (it has no attribute %s)" attr attr
  | TClass c when subclass c Exceptions.base_exc && List.mem attr exception_attributes
                  && bare c ->
    (* __cause__ and __context__ narrow as a field does (Narrow.narrow_key) *)
    narrowed_field fs (exception_attribute loc b attr)
  (* a class's own attribute (SPEC.md 4.2): SystemExit.code (typeshed's sys._ExitCode) and
     StopIteration.value (Any), from the args as CPython's __init__ sets them *)
  | TClass c when ((attr = "code" && subclass c (Exceptions.find "SystemExit"))
                   || (attr = "value" && subclass c (Exceptions.find "StopIteration")))
                  && bare c ->
    if attr = "code" && known_when_run loc "the type of a SystemExit's code" then dyn "getattr:code" TAny loc [ b ]   (* (of any type) *)
    else if attr = "code" then
      call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::exception_code")) (TUnion [ TInt; TStr; TNone ]) loc [ b ]
    else call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc "snakehead::exception_value")) TAny loc [ b ]
  (* OSError's own, as typeshed types them (winerror is Windows') *)
  | TClass c when List.mem attr [ "errno"; "strerror"; "filename"; "filename2"; "winerror" ]
                  && subclass c (Exceptions.find "OSError")
                  && bare c ->
    if Hashtbl.mem dynamic_mods !cur_mod then dyn ("getattr:" ^ attr) TAny loc [ b ] else   (* (what dynamic code set, of any type) *)
    let fails, ty = match attr with
      | "errno" -> (true, TUnion [ TInt; TNone ])
      | "strerror" -> (true, TUnion [ TStr; TNone ])
      | "winerror" -> (true, TInt)
      | _ -> (false, TAny) in
    call_rt (runtime ~allocates:nothing ~fails ~escape:ArgsPrinted (CFunc ("snakehead::os_error_" ^ attr))) ty loc [ b ]
  (* UnicodeDecodeError's and UnicodeEncodeError's own: encoding, object, start, end and reason, as
     typeshed types them (object: the bytes decoded, the str encoded), from the codec that raised it *)
  | TClass c when List.mem attr [ "encoding"; "object"; "start"; "end"; "reason" ]
                  && (subclass c (Exceptions.find "UnicodeDecodeError") || subclass c (Exceptions.find "UnicodeEncodeError"))
                  && bare c ->
    let decode = subclass c (Exceptions.find "UnicodeDecodeError") in
    let name, ty = match attr with
      | "start" | "end" -> (attr, TInt)
      | "object" -> ((if decode then "decode_object" else "encode_object"), (if decode then TBytes else TStr))
      | _ -> (attr, TStr) in
    call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc ("snakehead::unicode_error_" ^ name))) ty loc [ b ]
  | TClass c -> (
    (* (dynamic code: a class whose __init__ is being checked, further down the calls it makes, has the fields that it was
       given so far) *)
    if not (mixed_now () && Hashtbl.mem mctx.in_progress (generic_of c).cname && find_field c attr <> None) then ensure_fields fs.menv c ~reader:fs;
    let attr = if dialect_of !cur_mod = Syntax.Dialect.Python || dynamic_now () then Stdmods.given_as c attr else attr in
    match find_field c attr with
    | Some _ when (method_over_field c attr || (asks_getattr c && not (set_by_init c attr))) && unboxable b.ty = None -> dyn ("getattr:" ^ attr) TAny loc [ b ]
    | Some f when has_class_value c attr -> instance_attribute fs loc b c f
    | Some f ->
      if mentions_self f.fty then
        Option.iter (fun (o : cls) ->
            if generic_of o != generic_of c then
              error loc "the field %s of %s, a %s, read on an object of its subclass %s is not supported yet: annotate it as %s's, or read it in %s" attr
                o.cname (ty_name f.fty) (generic_of c).cname o.cname o.cname) (field_owner c attr);
      narrowed_field fs (mk (Field (b, c, f)) (member_ty c f.fty) loc)
    | None when const_owner c attr <> None ->
      let x = class_constant fs loc c attr (Some b) in
      (match x.ty with
       | TFunc _ | TOptional (TFunc _) ->
         error loc "%s.%s, a function, read through an object is not supported: CPython binds it to the object, as a method; read it on the class (%s.%s)" c.cname attr c.cname attr
       | _ -> x)
    | None -> (
      (* (a property of a class of stdlib/ that a subclass there gives a narrower type, which an override
         cannot have: pathlib's Path.parents, of Paths) *)
      let narrower = find_method c ("_snk_narrow_" ^ attr) in
      match (match narrower with Some _ -> narrower | None -> find_method c attr) with
      | Some _ when stored_over fs b c attr -> dyn ("getattr:" ^ attr) TAny loc [ b ]
      | Some m when not (dynamic_now ()) && own_value_over ~known:true c attr && not (is_class_object fs b) && not (is_class_level m)
                    && (not (is_property m) || Dynamic.is_class_stored attr) ->
        error loc "%s.%s, which dynamic code of the program gives objects another value of, cannot be read from typed code yet: call it" c.cname attr
      (* (its AttributeError asks the __getattr__) *)
      | Some m when is_property m && asks_getattr c && unboxable b.ty = None -> dyn ("getattr:" ^ attr) TAny loc [ b ]
      | Some m when is_property m && implicit_meth m ->
        (* a getter without hints: inferred as a call of it with no arguments is (its result
           from its body) *)
        implicit_method_call fs loc b m [] []
      | Some m when is_property m ->
        (* a property (a host class's, or a script class's @property): a call of its method on
           the object *)
        self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, [ b ], [ 0 ])) t loc)
      | Some m ->
        (* a bound method as a value: the object is read now *)
        if String.length attr > 4 && String.sub attr 0 2 = "__" && attr <> "__call__" then error loc "%s as a value is not supported" attr;
        if Log_calls.is_method m then Log_calls.no_value loc (m.mcls.cname ^ "." ^ attr);
        if m.mast.type_params <> [] then error loc "a generic method as a value is not supported yet";
        if method_overloads c m <> None then error loc "the overloaded method %s.%s as a value is not supported yet: call it" c.cname attr;
        plain_params loc attr m.msig.params;
        if generic_of c != generic_of m.mcls && signature_names_self m.msig then
          error loc "%s.%s, whose signature names Self, as a value of an object of its subclass %s is not supported yet: write a lambda" m.mcls.cname attr (generic_of c).cname;
        let pts = List.map (fun p -> member_ty c p.pty) m.msig.params and r = member_ty c m.msig.ret in
        (* (one whose types are inferred: from what calls the value) *)
        if implicit_meth m && not (runs_on ()) && c.origin = None && m.mcls.origin = None then
          mk (BoundMethod (b, m)) (inferred_method_value fs m) loc
        else
        if m.mcls.chost <> None && m.mhost <> None then method_lambda fs loc b attr pts r   (* a host class's *)
        else mk (BoundMethod (b, m)) (TFunc (pts, r)) loc
      | None -> (
        match Reflect_types.later_attribute c attr with
        | Some why -> error loc "%s" why
        | None -> (
          match field_of_implicit_init c attr with
          | Some why when !Implicit.active -> raise (Implicit.Unfilled (loc, why, !Syntax.Diag.file))
          | Some why -> error loc "%s" why
          | None ->
            frame_summary_attribute loc c attr;
            (* dynamic code: looked up when it runs (a class attribute of the object's class) *)
            if dynamic_now () && unboxable b.ty = None then
              if attr = "__class__" then dyn "builtin:type" TAny loc [ to_any loc b ] else read_by_name fs loc b attr
            else (of_inner_class loc c attr; error loc "%s has no attribute %s" c.cname attr)))))
  (* (dynamic code: what None has too, `x.__class__`) *)
  | TOptional (TClass _) when dynamic_now () && unboxable b.ty = None -> field_access fs loc (to_any loc b) attr
  | TOptional (TClass _) | TOptional TTraceback -> error loc "this value may be None: test `is not None` first"
  | TTraceback -> traceback_attribute loc b attr
  | TAny when dynamic_now () && attr = "__class__" -> dyn "builtin:type" TAny loc [ b ]
  | TAny when dynamic_now () ->
    read_by_name fs loc b attr
  (* typed code's Color.RED, of an Enum of dynamic code: an object of the class *)
  | TType (TClass c) when not (dynamic_now ()) && Dynamic.is_enum_class c && String.length attr > 0 && attr.[0] <> '_' ->
    for_dynamic (fun () -> dyn_to loc ~target:(TClass c) (dyn ("getattr:" ^ attr) TAny loc [ to_any loc b ]))
  | TAny -> any_use loc ("reading its attribute " ^ attr)
  | TExcType -> field_access fs loc { b with ty = TType (TClass Exceptions.base_exc) } attr   (* __exit__'s exc_type *)
  | TType _ -> (
    match attr with
    (* (one a class defined inside another may have) *)
    | "__qualname__" when (match b.ty with TType (TClass c | TOptional (TClass c)) -> not c.cbuiltin | _ -> true) && inner_classes () ->
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_qualname")) TStr loc [ b ]
    | "__name__" | "__qualname__" ->
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_name")) TStr loc [ b ]
    | "__module__" -> call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_attr_module")) TStr loc [ b ]
    | _ when dynamic_now () -> dyn ("getattr:" ^ attr) TAny loc [ b ]   (* a class attribute, a method *)
    | _ -> (
      match b.e, b.ty with
      | TypeRef _, TType ((TInt | TFloat | TStr | TBool) as t) ->
        let n = ty_name t in
        error loc "the built-in %s as a value (or its methods, %s.name) is not supported here: write a lambda" n n
      | _ -> error loc "a type object's %s is not supported (__name__, __qualname__ and __module__ are)" attr))
  | TEnum en -> (
    match attr with
    | _ when List.mem attr en.eprops ->
      (* a property: its function, on the member *)
      let fn = List.assoc attr en.emethods in
      mk (Call (Func fn, [ b ], [ 0 ])) fn.fsig.ret loc
    | "name" when is_flag en ->
      (* a combination of a Flag's members is named by them; 0 has no name *)
      call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "enum_name_or_none_")) (TUnion [ TStr; TNone ]) loc [ b ]
    | "name" -> call_builtin EnumName TStr loc [ b ]
    | "value" -> call_builtin EnumValue (enum_value_ty en) loc [ b ]
    | _ -> error loc "%s has no attribute %s (an Enum member has .name and .value)" en.ename attr)
  (* a built-in value's method, or no attribute: known when it runs (not of a typed list) *)
  | (TFunc _ | TStr | TInt | TFloat | TBool | TList TAny | TTupleOf TAny | TTuple _ | TDict (TStr, TAny)) when dyn_boxable [ b ] ->
    if attr = "__class__" then dyn "builtin:type" TAny loc [ b ] else dyn ("getattr:" ^ attr) TAny loc [ b ]
  | TUnion ts -> union_field fs loc given b ts attr
  | TList t when attr = "append" && not (dynamic_now ()) -> method_lambda fs loc b attr [ t ] TNone   (* xs.append as a value *)
  | t -> error loc "%s has no attribute %s" (ty_name t) attr

(* r.line of a union whose members (those left by the narrowing) all have the attribute: read of
   the member it holds, as mypy types it (the union of the types, where they differ). *)
and union_field fs loc given (b : expr) ts attr =
  let left = union_left given ts in
  let has = function
    | TClass c when not (is_typeddict c || is_protocol c) ->
      ensure_fields fs.menv c ~reader:fs;
      find_field c attr <> None || (match find_method c attr with Some m -> is_property m | None -> false)
    | _ -> false in
  (match List.filter (fun t -> not (has t)) left with
   | t :: _ -> error loc "%s has no attribute %s: a field is read of a union where each member's class has it, and %s has none" (ty_name (TUnion left)) attr (ty_name t)
   | [] -> ());
  of_each_member fs loc b ts left (fun x -> field_access fs loc x attr)

(* o.attr of an Any [b] where each class that has the name gives it one type: that type, and the fields. What is read is
   looked up as it runs, and checked to be of it: what else of the program stores the name stores that type
   (store_by_name), or makes the field an Any (Anys.Set) *)
and field_by_name fs loc (b : expr) attr : (ty * (cls * field) list) option =
  let field (c : cls) =
    ensure_fields fs.menv c ~reader:fs;
    if find_field c attr = None && field_of_implicit_init c attr = None then None else
    let x = field_access fs loc { b with ty = TClass c } attr in
    let x = match x.e with NotNone (x, _) | NarrowedAs (x, _, None, _) -> x | _ -> x in
    match find_field c attr with
    | Some f when not (has_class_value c attr) && kept_in_any x.ty -> Some (x.ty, (c, f))
    | _ -> None in
  if not (mixed_now ()) || Dynamic.is_class_stored attr then None
  else match whose b attr with
    | [] -> None
    | cs -> (
      match (try Anys.tried (fun () -> Anys.unreached (fun () -> List.map field cs)) with Syntax.Diag.Error _ -> [ None ]) with
      | Some (t, _) :: _ as all when List.for_all (function Some (u, _) -> equal_ty t u | None -> false) all -> Some (t, List.map (fun x -> snd (Option.get x)) all)
      | _ -> None
      (* (no call before this one says the field's type, and what is checked is not put off until one does: an Any) *)
      | exception Implicit.Unfilled _ when not (Implicit.may_wait ()) -> None)

(* b.attr of an Any, or of an object whose class has no such field. What the body of its class alone binds is that class's
   module variable: no object, no class below it and no other statement of the program has another value for the name *)
and read_by_name fs loc (b : expr) attr =
  let name = "getattr:" ^ attr in
  match field_by_name fs loc b attr with
  | None ->
    let x = dyn name TAny loc [ b ] in
    (match b.ty with
     | TClass c when dynamic_now () ->
       (match class_attr_owner fs c attr with
        | None -> x
        | Some var ->
          (* (not where it may be a function, or an object with a __get__: self.f binds those) *)
          let unbound (t : ty) = match t with TInt | TFloat | TBool | TStr | TBytes | TNone | TList _ | TTuple _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ | TArray _ | TEnum _ -> true | _ -> false in
          let x = if b.e = Self && Dynamic.bound_once ~cls:c.cname attr && not (!Whose.by_dict && !Dynamic.stores_so ~cname:(Syntax.Nested.own_name c.cname) attr || List.exists (fun o -> !Anys.stored_so ~origin:o attr) !Whose.by_dict_std) && find_method c "__getattribute__" = None then begin
              let read = check_expr fs (match class_number fs var loc with Some n -> n | None -> A.mk (A.Name (var, A.Made)) loc) in
              if unbound read.ty then read
              else match read_as_number read with Some y -> y | None -> x
            end else x in
          (* (a number where the flow of types proves the read one: arithmetic keeps its type) *)
          if x.ty <> TAny then x
          else match read_as_number x with Some y -> y | None -> x)
     | _ -> x)
  | Some (t, _) ->
    let x = Anys.unreached (fun () -> dyn name TAny loc [ b ]) in
    if !Implicit.active then { x with ty = t } else checked_by_name loc ~target:t x

(* An error where a class below [c] has one: what cls.m() calls is then known as it runs alone *)
let no_attr_below loc (c : cls) attr =
  if Hashtbl.length Types.dynamic_mods > 0 && Dynamic.is_stored attr then
    List.iter (fun (d : cls) ->
        if derives d (generic_of c) && attr_over_method d attr <> None then
          error loc "%s.%s, which %s gives another value of as a class attribute, looked up on a class that may be any of them is not supported yet" c.cname attr d.cname)
      !all_classes

let check_attribute fs loc (base : A.expr) attr =
  match class_level_receiver fs base attr with
  | Some { ty = TClass c; e = Call (Builtin { bk = ClassObject _; _ }, _, _); _ } when dynamic_now () && attr_over_method c attr <> None && class_attr_owner fs c attr <> None ->
    check_expr fs (A.mk (A.Name (Option.get (class_attr_owner fs c attr), A.Made)) loc)
  | Some recv when (match recv.ty with TClass c -> find_method c attr <> None | _ -> false) ->
    let c = match recv.ty with TClass c -> c | _ -> assert false in
    (match recv.e with Call (Builtin { bk = ClassObject _; _ }, _, _) -> () | _ -> no_attr_below loc c attr);
    if not (is_class_level (Option.get (find_method c attr))) then
      error loc "%s.%s is a method of an object: reading it from the class is not supported" c.cname attr;
    field_access fs loc recv attr
  | Some ({ ty = TClass c; _ } as recv) when const_owner c attr <> None -> class_constant fs loc c attr (Some recv)
  (* (dynamic code's: looked up when it runs, in the class that `cls` is then) *)
  | Some { ty = TClass _; _ } when dynamic_now () && (match base.desc with A.Name (n, _) -> class_name fs n | _ -> false) ->
    dyn ("getattr:" ^ attr) TAny loc [ to_any loc (check_expr fs base) ]
  | Some { ty = TClass c; _ } when attr <> "__name__" && attr <> "__qualname__" && attr <> "__module__" ->
    error loc "%s has no class attribute %s" c.cname attr
  | _ ->
  match base.desc with
  (* super().x: the getter the base classes give, called on self *)
  | A.Call ({ desc = A.Name ("super", _); _ }, [], []) when builtin_name fs "super" -> super_call ~read:true fs loc attr [] []
  | A.Name (m, _) -> (
    match global_of fs m with
    | Some (GModule MArray) when attr = "typecodes" -> mk (Str "bBuwhHiIlLqQfd") TStr loc
    | Some (GModule MSys) when attr = "argv" -> builtin_const SysArgv (TList TStr) loc (mk None_ TNone loc)
    | Some (GModule MSys) when attr = "maxsize" ->
      (* an int is N bits (SPEC.md 3.3), so the largest list index and int is 2**(N - 1) - 1, as
         CPython's sys.maxsize is on a 64-bit build *)
      mk (Int (Syntax.Int_mode.max_value ())) TInt loc
    | Some (GModule (MCffi (cm, true))) when Hashtbl.mem cffi_funcs (!cur_mod, cm, attr) ->
      error loc "the C function %s.%s can only be called here (a C function as a value comes later)" m attr
    | Some (GModule (MCffi (cm, true))) -> (
      match Cdata_check.lib_value (Ffi.find cm) loc attr with
      | Some x -> x
      | None -> cffi_unknown loc cm m attr)
    | Some (GModule (MCffi (cm, false))) -> Cdata_check.ffi_attribute (Ffi.find cm) loc m attr
    | Some (GModule MSys) when not !Stdmods.files_allowed && List.mem attr [ "stdin"; "stdout"; "stderr" ] ->
      error loc "%s" (Stdmods.no_files (Printf.sprintf "%s.%s" m attr))
    | Some (GModule _) -> error loc "%s.%s is not supported" m attr
    | Some (GClass c) when lookup_local fs m = None && List.mem attr [ "__name__"; "__qualname__"; "__module__" ] ->
      (* a class's names, known when compiling *)
      mk (Str (match attr with "__module__" -> py_module_of c | "__name__" -> Syntax.Made.written_name (Syntax.Nested.own_name c.cname) | _ -> Syntax.Made.written_name c.cname)) TStr loc
    | Some (GClass c) when const_owner c attr <> None -> class_constant fs loc c attr None
    (* C.x of a class attribute of dynamic code: its module variable, of C or the nearest base *)
    | Some (GClass c) when dynamic_now () && lookup_local fs m = None && class_attr_owner fs c attr <> None ->
      let x = check_expr fs (A.mk (A.Name (Option.get (class_attr_owner fs c attr), A.Made)) loc) in
      (* (a number where the flow of types proves the read one, as an object's attribute: read_by_name) *)
      if x.ty <> TAny || not (mixed_now ()) then x
      else Option.value (read_as_number x) ~default:x
    | Some (GEnum en) -> (
      let rec find i = function
        | [] -> (
          (* an alias: the member with its value *)
          match List.assoc_opt attr en.ealiases with
          | Some k -> k
          | None -> error loc "%s has no member %s" en.ename attr)
        | (n, _) :: rest -> if n = attr then i else find (i + 1) rest
      in
      mk (EnumMember (en, find 0 en.members)) (TEnum en) loc)
    | Some (GTyping "reflect") when lookup_local fs m = None -> error loc "snakehead.reflect.%s is not supported as a value" attr
    | _ -> field_access fs loc (check_expr fs base) attr)
  | A.Attribute ({ desc = A.Name (r, _); _ }, "Kind") when is_reflect_module fs.menv r && lookup_local fs r = None -> (
    (* reflect.Kind.FLOAT: a member of the runtime's Enum *)
    match List.find_index (( = ) attr) Reflect_types.kind_names with
    | Some k -> mk (EnumMember (Reflect_types.kind_enum, k)) (TEnum Reflect_types.kind_enum) loc
    | None -> error loc "reflect.Kind has no member %s" attr)
  | _ -> field_access fs loc (check_expr fs base) attr

(* b.f = v or b.f op= v of [b], a union of classes: [set] for the member it holds, in a local of its own *)
let union_store fs loc (b : A.expr) f (set : A.expr -> A.stmt) =
  let bx = check_expr fs b in
  let whole = as_bound bx in
  let ts = match whole.ty with TUnion ts -> ts | _ -> assert false in
  let left = union_left bx ts in
  List.iter (function
      | TNone -> error loc "this value may be None: test `is not None` first"
      | TClass _ -> ()
      | t -> error loc "%s has no attribute %s to assign" (ty_name t) f) left;
  let local n ty =
    let v = new_var n ty in
    Hashtbl.replace fs.vars n v;
    v in
  let held = local (Hidden.part "union_object" b.loc) whole.ty in
  (* (the statements' ids in order: Cpp_shape.place) *)
  let hold = mk_stmt (Assign (held, whole)) loc in
  let of_member t =
    let k = Option.get (List.find_index (equal_ty t) ts) in
    let v = local (Hidden.part (Printf.sprintf "union_member%d" k) b.loc) t in
    let take = mk_stmt (Assign (v, mk (UnionGet (mk (Local held) held.vty loc, k)) t loc)) loc in
    (k, take :: check_stmt fs (set (A.mk (A.Name (v.vname, A.Made)) b.loc))) in
  let parts = List.map of_member left in
  let rec chain = function
    | [] -> []
    | [ (_, body) ] -> body
    | (k, body) :: rest -> [ mk_stmt (If (mk (IsInstance (mk (Local held) held.vty loc, k)) TBool loc, body, chain rest)) loc ] in
  fs.narrowed <- drop_field f fs.narrowed;
  let set = chain parts in
  hold :: set

(* [x] as the union [u], which has its type's members: a `T | None` of an object, a pointer, is
   None or a T of it. *)
let as_union fs loc u (x : expr) =
  match (x.ty, u) with
  | TOptional t, TUnion _ ->
    bind_first fs "operand" loc x (fun x ->
        mk (IfExp (mk (IsNone (x, true)) TBool loc,
                   expect_ty loc ~target:u (mk None_ TNone loc),
                   expect_ty loc ~target:u { x with ty = t })) u loc)
  | _ -> expect_ty loc ~target:u x

(* e.add_note(note) and e.with_traceback(tb) (SPEC.md 4.2): tb a traceback (__exit__'s) or None *)
let as_traceback (x : expr) = if x.ty = TAny && dynamic_now () then dyn_to x.loc ~target:(TOptional TTraceback) x else x

let exception_method fs loc (b : expr) (c : cls) attr (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  let x = match args with
    | [ a ] -> check_expr fs a
    | _ -> error loc "%s() takes exactly one argument (%d given)" attr (List.length args) in
  let x = if attr = "with_traceback" then as_traceback x else x in
  match attr with
  | "add_note" ->
    if x.ty <> TStr then error x.loc "add_note() takes a str (CPython raises TypeError for a %s)" (ty_name x.ty);
    call_rt (runtime ~level:Heap ~writes:true ~allocates:(Some "allocates the list of notes")
               ~escape:(ArgsStored "stored in the exception's notes") (CFunc "snakehead::exception_add_note")) TNone loc [ b; x ]
  | _ ->
    (match x.ty with
     | TTraceback | TOptional TTraceback | TNone -> ()
     | t -> error x.loc "with_traceback() takes a traceback or None, not %s" (ty_name t));
    (* it gives the exception back: every argument escapes *)
    call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_traceback")) (TClass c) loc [ b; x ]

(* Whether class [c] has attribute [a] (a field, a method or a ClassVar, its own or inherited). *)
let has_attribute (c : cls) a = find_field c a <> None || find_method c a <> None || const_owner c a <> None

(* hasattr(), getattr() and setattr() [n] of a value of a structural type: a TypedDict is a
   dict at run time, whose keys are no attributes; a Protocol value's class is not known when
   compiling, so only the Protocol's own members are answered. *)
let structural_attr_check loc n (c : cls) attr =
  if is_typeddict c then
    error loc "%s() of a TypedDict: it is a dict at run time, and its keys are not attributes (test `\"%s\" in d`)" n attr;
  if is_protocol c && not (has_attribute c attr) then
    error loc "%s(x, %S) of a %s value: %s has no member %s, and the class of the object stored as one is not known when compiling" n attr c.cname
      c.cname attr

(* Whether that attribute is a class defined inside the class (Syntax.Nested) *)
let inner_attr fs (c : cls) attr =
  let rec go (c : cls) = Hashtbl.mem fs.menv.globals (c.cname ^ "." ^ attr) || (match c.base with Some b -> go b | None -> false) in
  go c && class_attr_owner fs c attr <> None

(* The subclasses of [c] that have attribute [a] and derive from no other that has it, among
   the classes declared so far: an error when there are none (CPython's AttributeError, always). *)
let subclasses_with fs loc (c : cls) a =
  let own (k : cls) =
    ensure_fields fs.menv k ~reader:fs;
    own_attribute k a in
  let ds = attr_subclasses ~own c a in
  if Cdata_check.is_cdata (TClass c) then error loc "hasattr() and getattr() of %s are not supported: write its .%s" (Cdata_check.describe (TClass c)) a;
  if ds = [] then begin
    (* an InitVar is no attribute of the class, but CPython's getattr/hasattr find its class
       default (review): reflection answers that by name only at run time (row 19) *)
    match List.find_opt (fun (f : field) -> f.fname = a && f.fopts.finitvar) (let rec up (k : cls) = (generic_of k).dfields @ (match k.base with Some b -> up b | None -> []) in up c) with
    | Some _ ->
      error loc "%s is an InitVar of %s, not a field: it is answered by name only at run time, with a computed name (CPython finds its class default; SPEC.md 4.3 row 19)" a c.cname
    | None -> error loc "%s has no attribute %s, nor does any class derived from it" c.cname a
  end;
  List.iter (fun (d : cls) -> if d.tparams <> [] then error loc "the generic class %s has %s: not supported yet" d.cname a) ds;
  ds

(* The call of such a method: CPython has looked it up before the arguments run, which may store another *)
let stored_call fs loc (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  if quiet_args args kws then method_by_name fs loc b attr args kws
  else
    let k = Hashtbl.length fs.vars in
    let f = new_var (Hidden.attribute_of k) TAny in
    Hashtbl.replace fs.vars f.vname f;
    (* (of a value of the runtime's own, a list or a generator, its method by the name) *)
    let looked_up = if b.ty = TAny then dyn "builtin:method_held" TAny loc [ b; mk (Str attr) TStr loc ] else dyn ("getattr:" ^ attr) TAny loc [ b ] in
    let held = mk_stmt (Assign (f, looked_up)) loc in
    let call = call_of_any fs loc (mk (Local f) TAny loc) args kws in
    let r = new_var (Hidden.attribute_value k) TAny in
    Hashtbl.replace fs.vars r.vname r;
    mk (Comp ([ held; mk_stmt (Assign (r, call)) loc ], r)) TAny loc

(* The attribute as it is looked up, where read_by_name read it as a number: what stores to it takes any value *)
let unread_number attr (t : expr) = match t.e with
  | Call (Builtin { bk = AnyGet _; _ }, [ x ], _) ->
    let x = match x.e with Call (Builtin { bk = Dyn "builtin:exact"; _ }, x :: _, _) -> x | _ -> x in
    (match x.e with Call (Builtin { bk = Dyn read; _ }, _, _) when read = "getattr:" ^ attr -> x | _ -> t)
  | _ -> t

(* [x] stored under such a name, by an Any: whether it is of the fields' type, which it settles where an inference run looks for it *)
let store_by_name fs loc (b : expr) attr (value : A.expr) : expr option =
  match field_by_name fs loc b attr with
  | None -> None
  | Some (t, fields) ->
    let x = into_ ?hint:(List.find_map (fun (c, f) -> with_type t (field_hint c f)) fields) !into_hinted (fun () -> check_expr fs ~expected:t value) in
    let same (u : ty) = equal_ty t u || (match t with TClass _ | TOptional _ -> assignable ~target:t u | _ -> false) in
    if !Implicit.active then begin
      let y = unwiden x in
      if Implicit.mentions_placeholder t || Implicit.mentions_placeholder y.ty then begin
        List.iter (fun ((_ : cls), (f : field)) -> ignore (expect_placeholder value.loc ~target:f.fty y)) fields;
        Some x
      end else if same y.ty then Some x else None
    end
    else if same (unwiden x).ty then Some x else None

(* The class that an object has whose attribute [n] was read: the one that defines it, and those below it; where the program
   gives the name to no object of another class (Whose.given). Of an object of a class above: an Any would be converted at each use *)
let proof_of (b : expr) n : cls option =
  if not (mixed_now ()) || Hashtbl.mem Whose.no_proof n || Dynamic.is_class_stored n then None
  else
    let cs = whose b n in
    match List.find_opt (fun c -> List.for_all (fun d -> derives d c) cs) cs with
    | Some c when kept_in_any (TClass c) && (find_method c n = None || not (Dynamic.is_stored n))
                  && (match b.ty with TClass k -> k != c && derives c (generic_of k) | _ -> false) -> Some c
    | _ -> None

(* The locals that hold objects of a known class from here on, as [reads] were done (not in [e], where they may be read before) *)
let prove fs reads (e : A.expr) =
  if reads <> [] && mixed_now () && W.walrus_in e = [] then
    List.iter (fun (d, n) -> match lookup_local fs d with
        | Some v when not (v.boxed || is_rebound v || !top_rebound v) && v.vglobal = None -> (
          let ty = Option.value (List.assoc_opt v.vid fs.narrowed) ~default:v.vty in
          match proof_of (mk (Local v) ty e.loc) n with
          | Some c ->
            if not !Implicit.active then Hashtbl.replace Whose.proofs n ();
            fs.narrowed <- (v.vid, TClass c) :: List.remove_assoc v.vid fs.narrowed
          | None -> ())
        | _ -> ()) reads

(* The list that an object of dynamic code's class below list holds (stdlib/_dyn_bases.py), where [name], what is done with it,
   is list's own for every object that it can be: it is done with the list then, with no call between *)
let held_list fs loc (x : expr) name =
  match x.ty with
  | TClass c when dynamic_now () && not (may_be_none x)
                  && List.exists (fun (k : cls) -> k.cname = "ListObject" && k.cmod = "_dyn_bases") (strict_ancestors c)
                  && find_field c name = None && !Types.lists_own c.cmod c.cname name
                  && (match find_method c name with Some m -> m.mcls.cmod = "_dyn_bases" | None -> false) ->
    let l = field_access fs loc x "_snk_l" in
    if l.ty = TList TAny then Some l else None
  | _ -> None
