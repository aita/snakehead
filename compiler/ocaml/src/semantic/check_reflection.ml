(* SPDX-License-Identifier: MIT *)
(* Checking reflection: getattr() and setattr(), vars(), snakehead.reflect, get_type_hints(), and dataclasses'
   functions. *)

open Hir
open Context
open Types
open Builtins
open Decl
open Check_base
open Check_tools
open Check_classes
open Check_attributes
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast

(* getattr()/hasattr() with a name that is not a literal: reflection's *)
exception Computed of A.expr * A.expr * A.expr option

(* Whether [c], a class above it or one below it is a dataclass: dataclasses.fields() of a [c]
   may then succeed (CPython's TypeError otherwise, always). *)
let dataclass_reachable (c : cls) =
  let rec up (k : cls option) = match k with Some k -> (generic_of k).dataclass || up k.base | None -> false in
  let rec down (k : cls) = (generic_of k).dataclass || List.exists down (generic_of k).subclasses in
  up (Some c) || down c

(* A class named as the argument of fields(): its descriptor, the class-level answer. *)
let reflect_class_arg fs (a : A.expr) =
  match a.desc with
  | A.Name (n, _) when lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false) -> (
    match global_of fs n with
    | Some (GClass c) ->
      if c.tparams <> [] then error a.loc "fields() of the generic class %s is not supported yet" c.cname;
      if is_typeddict c || is_protocol c then error a.loc "fields() of %s, a %s, is not supported" c.cname (if is_protocol c then "Protocol" else "TypedDict");
      Some (c, mk (TypeRef (TClass c)) (TType (TClass c)) a.loc)
    | _ -> None)
  | _ -> None

(* The object a reflective operation [what] reads by name: of a class (its dynamic descriptor
   holds the table), not None, not an Any that is not narrowed, not a str or a number (B3). *)
let reflect_object fs what (o : A.expr) =
  let x = as_bound (check_any fs o) in
  (match x.ty with
   | TClass c when is_typeddict c ->
     error o.loc "%s of a TypedDict: it is a dict at run time, and its keys are not attributes" what
   | TClass c when is_protocol c ->
     error o.loc "%s of a Protocol value is not supported: the object is stored behind a wrapper, whose type is not the object's" what
   | TClass c when c.value ->
     error o.loc "%s of a %s, a value struct, is not supported yet (reflection's step 2 reads value structs by name)" what c.cname
   | TClass c when c.tparams <> [] || is_instance_cls c ->
     error o.loc "%s of an instance of the generic class %s is not supported yet" what (generic_of c).cname
   | TClass c when Reflect_types.is_runtime_class c || c.cbuiltin ->
     error o.loc "%s of a %s is not supported" what c.cname
   | TClass c ->
     no_object_values o.loc what c;
     reflect_checks := (!Syntax.Diag.file, o.loc, what, c) :: !reflect_checks
   | TOptional (TClass _) -> error o.loc "this value may be None: test `is not None` first (%s of None would answer for None)" what
   | TAny -> any_use o.loc (what ^ " of it")
   | t ->
     error o.loc "%s of a %s is not supported: a computed name is read on an object of a class (CPython's answers for built-in values are not kept)" what
       (ty_name t));
  x

(* The class or object fields() describes: a class by name, or an object of a class (its
   dynamic descriptor; a value struct's own, which its values do not carry). *)
let fields_arg fs what (a : A.expr) =
  match reflect_class_arg fs a with
  | Some r -> r
  | None -> (
    let x = as_bound (check_any fs a) in
    match x.ty with
    | TClass c when c.value -> (c, mk (TypeRef (TClass c)) (TType (TClass c)) a.loc)
    | _ ->
      let x = reflect_object fs what a in
      match x.ty with TClass c -> (c, x) | _ -> assert false)

(* A reflective call: the runtime's snakehead::reflect::[op]; the program reflects from here on
   (every class gets a member table, Reflect_tables). *)
let reflect_call op ?t ty loc args =
  program_reflects := true;
  call_builtin (Reflect (op, t)) ty loc args

(* dataclasses.fields(x): the dataclass fields of x's class (a class, or an object's dynamic
   class), as a tuple of Field records with name, init, repr, compare, hash, kw_only and
   metadata. *)
let dc_fields_call fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "fields() takes no keyword arguments";
  let a = match args with [ a ] -> a | _ -> error loc "fields() takes one dataclass or dataclass instance" in
  let c, x = fields_arg fs "dataclasses.fields()" a in
  if not (dataclass_reachable c) then
    error a.loc "fields() of %s, which is not a dataclass: CPython raises TypeError (must be called with a dataclass type or instance)" c.cname;
  reflect_call (match x.ty with TType _ -> "dc_fields_of" | _ -> "dc_fields") (TTupleOf (TClass Reflect_types.dc_field)) loc [ x ]

(* A function of dataclasses ([n]): replace(obj, x=...), astuple(obj), and asdict(obj) of a
   dataclass whose fields are all of one type; fields() and the others are rejected. *)
let dataclass_fn fs loc n (args : A.expr list) (kws : A.keyword list) =
  let the_object ?(held = false) () =
    match args with
    | a :: _ -> (
      let x = as_bound (check_any fs a) in
      match x.ty with
      | TClass c when c.dataclass && c.ckind = CKPlain ->
        (* read field by field: the object must be one that reading does not change *)
        (match x.e with
         | Local _ | Self -> ()
         | _ when held -> ()
         | _ -> error a.loc "%s() of an expression other than a variable is not supported yet: assign it to a variable first" n);
        Closed_world.check (n ^ ":" ^ c.cmod ^ "." ^ c.cname) (fun () ->
            if (generic_of c).subclasses <> [] then
              error a.loc "%s() of a %s, a class with subclasses, is not supported yet (CPython takes the fields of the object's own class)" n c.cname);
        (x, c)
      | t -> error a.loc "%s() takes a dataclass instance, not a %s" n (ty_name t))
    | [] -> error loc "%s() takes a dataclass instance" n in
  let read (o : expr) (c : cls) (f : field) =
    let f = Option.value (find_field c f.fname) ~default:f in
    mk (Field (o, c, f)) (member_ty c f.fty) o.loc in
  match n with
  | "field" -> error loc "field() is supported only as the default of a dataclass field"
  | "fields" -> dc_fields_call fs loc args kws
  | "InitVar" | "KW_ONLY" | "ClassVar" -> error loc "%s is supported only in a class body's annotations" n
  | "replace" ->
    if List.length args <> 1 then error loc "replace() takes the object and keyword arguments: replace(obj, x=1)";
    let x, c = the_object ~held:true () in
    (* (the object first, once, then the changes; its fields read last) *)
    let always =
      let runs (e : A.expr) = match e.desc with A.Constant _ | A.Name _ -> false | _ -> true in
      let calls (e : A.expr) = match e.desc with A.Call _ | A.NamedExpr _ | A.Await _ | A.Yield _ | A.YieldFrom _ -> true | _ -> false in
      (* a change that may give the variable another object (global, nonlocal, :=) *)
      List.exists (fun (k : A.keyword) -> W.exists_expr calls k.value) kws
      || (match x.e with
          | Local v -> (module_var fs v || v.boxed) && List.exists (fun (k : A.keyword) -> runs k.value) kws
          | _ -> false) in
    bind_first ~always fs "replaced" loc x @@ fun x ->
    let params = ctor_params c in
    let slots = Array.make (List.length params) None and order = ref [] in
    (* the changes in source order, then the fields not changed, read from the object *)
    List.iter (fun (k : A.keyword) ->
        match k.arg with
        | None -> error k.kloc "** arguments are not supported"
        | Some a -> (
          match List.find_index (fun p -> p.pname = a) params with
          | Some i ->
            if slots.(i) <> None then error k.kloc "argument %s given twice" a;
            let p = List.nth params i in
            slots.(i) <- Some (expect_ty k.value.loc ~target:p.pty (check_expr fs ~expected:p.pty k.value));
            order := i :: !order
          | None ->
            if find_field c a <> None then error k.kloc "field %s is declared with init=False, it cannot be specified with replace()" a
            else error k.kloc "%s has no field %s" c.cname a)) kws;
    let xs = List.mapi (fun i p ->
        match slots.(i) with
        | Some v -> v
        | None -> (
          order := i :: !order;
          match List.find_opt (fun f -> Syntax.Own_member.unmarked f.fname = p.pname) (generic_of c).dfields with
          | Some f when not f.fopts.finitvar -> read x c f
          | _ -> (
            match p.pdefault with
            | Some d when not (is_factory_default (Some d)) -> d
            | _ -> error loc "InitVar %s must be specified with replace()" p.pname))) params in
    mk (Call (Ctor (c, fresh_site ()), xs, List.rev !order)) (TClass c) loc
  | "astuple" ->
    if List.length args <> 1 || kws <> [] then error loc "astuple() takes one dataclass instance";
    let x, c = the_object () in
    (* a nested dataclass becomes a nested tuple; what astuple() would copy deeply (lists,
       dicts, other objects) is left out yet *)
    let rec tuple_of (o : expr) (c : cls) =
      let fields = dc_fields c in
      if fields = [] then error loc "astuple() of %s, which has no fields, is not supported yet" c.cname;
      let es = List.map (fun f ->
          let v = read o c f in
          match v.ty with
          | TInt | TFloat | TBool | TStr | TEnum _ -> v
          | TFixed _ -> widen v
          | TClass k when k.dataclass && (generic_of k).subclasses = [] ->
            Closed_world.check ("astuple_in:" ^ k.cmod ^ "." ^ k.cname) (fun () ->
                if (generic_of k).subclasses <> [] then
                  error loc "astuple() of %s: its field %s is a %s, a class with subclasses: not supported yet (CPython takes the fields of the object's own class)"
                    c.cname f.fname k.cname);
            tuple_of v k
          | t ->
            error loc "astuple() of %s: its field %s is a %s, which astuple() would copy deeply: not supported yet" c.cname f.fname (ty_name t)) fields in
      mk (TupleLit es) (TTuple (List.map (fun (e : expr) -> e.ty) es)) loc in
    tuple_of x c
  | "asdict" ->
    if List.length args <> 1 || kws <> [] then error loc "asdict() takes one dataclass instance";
    let x, c = the_object () in
    let fields = dc_fields c in
    let tys = List.sort_uniq compare (List.map (fun f -> ty_name (member_ty c f.fty)) fields) in
    let vt = match fields with
      | [] -> error loc "asdict() of %s, which has no fields, is not supported yet" c.cname
      | f :: _ -> member_ty c f.fty in
    if List.length tys <> 1 then
      error loc "asdict() of %s is not supported: its fields are of several types (%s), so the dict's values would be too; read the fields, or use astuple()"
        c.cname (String.concat ", " tys);
    (match vt with
     | TInt | TFloat | TBool | TStr | TEnum _ | TFixed _ -> ()
     | t -> error loc "asdict() of %s: its fields are of type %s, which asdict() would copy deeply: not supported yet" c.cname (ty_name t));
    let items = List.concat_map (fun f -> [ mk (Str f.fname) TStr loc; widen (read x c f) ]) fields in
    let vt = (List.nth items 1).ty in
    call_builtin_ DictLit (TDict (TStr, vt)) loc items (List.mapi (fun i _ -> i) items)
  | _ -> assert false

let attr_builtin_const fs loc n (args : A.expr list) =
  let o, attr, default = match (n, args) with
    | _, [ o; { desc = A.Constant (A.Str a); _ } ] -> (o, a, None)
    | "getattr", [ o; { desc = A.Constant (A.Str a); _ }; d ] -> (o, a, Some d)
    | _, [ o; name ] -> raise (Computed (o, name, None))
    | "getattr", [ o; name; d ] -> raise (Computed (o, name, Some d))
    | _ -> error loc "%s() takes an object and an attribute name%s" n (if n = "getattr" then ", and maybe a default" else "") in
  let x = as_bound (check_any fs o) in
  let c = match x.ty with
    | TClass c | TOptional (TClass c) -> c
    | TAny -> any_use o.loc (n ^ "() of it")
    | t -> error o.loc "%s() of a %s is not supported yet (of an object it is)" n (ty_name t) in
  structural_attr_check o.loc n c attr;
  let plain_obj () = if not (plain_read x) then error o.loc "%s() is supported on a name or a field yet" n in
  let optional = match x.ty with TOptional _ -> true | _ -> false in
  ensure_fields fs.menv c ~reader:fs;
  let attr = seen_of c attr in
  (* a field may not be set yet (item 6): HasField tests it, where it can be unset (the
     lowering knows, Hir.has_field_static); otherwise it is True, or x is not None *)
  let field = if has_class_value c attr then None else find_field c attr in
  let is_set ~opt = match field with
    | Some f -> mk (HasField (x, f, opt)) TBool loc
    | None -> if opt then mk (IsNone (x, false)) TBool loc else mk (Bool true) TBool loc in
  if has_attribute c attr then begin
    match (n, default) with
    | "hasattr", _ -> plain_obj (); is_set ~opt:optional
    | _, Some d when optional ->
      plain_obj ();
      let v = field_access fs loc (mk (NotNone (x, Passed)) (TClass c) loc) attr in
      let d = expect_ty d.loc ~target:v.ty (check_expr fs ~expected:v.ty d) in
      if not (plain_read d) then error d.loc "getattr()'s default is supported as a name, a field or a literal yet";
      mk (IfExp (is_set ~opt:true, v, d)) v.ty loc
    | _, Some d ->
      let d' = check_expr fs d in
      if not (plain_read d') then error d.loc "getattr()'s default is supported as a name, a field or a literal yet";
      let v = field_access fs loc x attr in
      (* the default where the field is not set yet, when it is of the field's type *)
      (match field with
       | Some _ when plain_read x && Types.assignable ~target:v.ty d'.ty ->
         let d' = expect_ty d.loc ~target:v.ty (check_expr fs ~expected:v.ty d) in
         mk (IfExp (is_set ~opt:false, v, d')) v.ty loc
       | _ -> v)
    | _ -> field_access fs loc x attr
  end else begin
    let ds = subclasses_with fs loc c attr in
    plain_obj ();
    attr_checks := (!Syntax.Diag.file, loc, c, attr, ds) :: !attr_checks;
    (* an object of the subclass, whose field may not be set yet (item 6) *)
    let of_sub d =
      let i = mk (InstanceOf (x, d)) TBool loc in
      match find_field d attr with
      | Some f -> mk (And [ i; mk (HasField (mk (NarrowedAs (x, d, None, Passed)) (TClass d) loc, f, false)) TBool loc ]) TBool loc
      | None -> i in
    match (n, ds, default) with
    | "hasattr", [ d ], _ -> of_sub d
    | "hasattr", _, _ -> mk (Or (List.map of_sub ds)) TBool loc
    | _, [ d ], None -> field_access fs loc (mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc) attr
    | _, [ d ], Some dflt ->
      let v = field_access fs loc (mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc) attr in
      let dv = expect_ty dflt.loc ~target:v.ty (check_expr fs ~expected:v.ty dflt) in
      if not (plain_read dv) then error dflt.loc "getattr()'s default is supported as a name, a field or a literal yet";
      mk (IfExp (of_sub d, v, dv)) v.ty loc
    | _ ->
      error loc "getattr(x, %S) where %s classes derive from %s with it (%s) is not supported yet: test isinstance() first" attr
        (string_of_int (List.length ds)) c.cname (String.concat ", " (List.map (fun (d : cls) -> d.cname) ds))
  end

(* The attribute name of a computed getattr/hasattr/setattr: a str. *)
let reflect_name fs (n : A.expr) =
  let x = widen (check_expr fs ~expected:TStr n) in
  if x.ty <> TStr then error n.loc "an attribute name must be a str, not %s" (ty_name x.ty);
  x

(* hasattr(o, name), getattr(o, name) and getattr(o, name, default) with a computed name: the
   answer of o's class's member table, through o's descriptor (4.3); a value boxed as Any. *)
let reflect_attr fs loc n (o : A.expr) (name : A.expr) (default : A.expr option) =
  let x = reflect_object fs (n ^ "() with a computed name") o in
  let nm = reflect_name fs name in
  match (n, default) with
  | "hasattr", _ -> reflect_call "hasattr" TBool loc [ x; nm ]
  | _, None -> reflect_call "getattr" TAny loc [ x; nm ]
  | _, Some d ->
    let dv = to_any d.loc (as_bound (check_expr fs ~expected:TAny d)) in
    reflect_call "getattr_or" TAny loc [ x; nm; dv ]

(* hasattr(x, "a") and getattr(x, "a"[, default]) with a constant name (a computed one is
   not supported, SPEC.md 3.4). An attribute x's class has is answered when compiling (x.a);
   one only some of its subclasses have, from x's descriptor: isinstance(x, (S1, S2...)) of
   those subclasses, which narrows x where it holds, and x read as the one subclass for
   getattr (CPython's AttributeError when it is none, without a default). *)
let attr_builtin fs loc n (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" n;
  try attr_builtin_const fs loc n args
  with Computed (o, name, d) -> reflect_attr fs loc n o name d

(* setattr(o, name, value) with a computed name: a strict store (R4), the value checked against
   the field's type at run time; through the field's own store (its write barrier). *)
let reflect_setattr fs loc (o : A.expr) (name : A.expr) (v : A.expr) =
  (* (a field takes any value there, and an object a name that its class does not have) *)
  if Hashtbl.mem marked_mods !cur_mod && not (Hashtbl.mem Types.hinted_mods !cur_mod) then error loc "setattr() with a computed name, which dynamic code may give any name and value";
  let x = reflect_object fs "setattr() with a computed name" o in
  let c = match x.ty with TClass c | TOptional (TClass c) -> c | _ -> Exceptions.base_exc in
  List.iter (fun (k : cls) ->
      List.iter (fun (m : meth) ->
          if is_user_property m && property_setter m <> None && (subclass k c || subclass c k) then
            error loc "setattr() with a computed name of an object that may have the property %s.%s, which has a setter, is not supported yet: write x.%s = v"
              k.cname m.mname m.mname) k.methods) !all_classes;
  let nm = reflect_name fs name in
  let value = to_any v.loc (as_bound (check_expr fs ~expected:TAny v)) in
  [ mk_stmt (ExprStmt (reflect_call "setattr" TNone loc [ x; nm; value ])) loc ]

(* The type a snakehead.reflect function takes as its argument [t] (a type[T] form, 4.2): int,
   float, bool, str, a class, an Enum, a fixed-width type. *)
let reflect_type fs what (t : A.expr) =
  let ty = match t.desc with
    | A.Name _ | A.Attribute _ -> (try written_type fs.menv t with Syntax.Diag.Error _ -> TNone)
    | _ -> TNone in
  match ty with
  | TInt | TFloat | TBool | TStr | TEnum _ | TFixed _ -> ty
  | TClass c when c.value && what = "tag" -> ty
  | TClass c when c.value -> error t.loc "%s of a value struct (%s) is not supported yet (reflection's step 2)" what c.cname
  | TClass c when c.tparams <> [] || is_instance_cls c || is_protocol c || is_typeddict c || Reflect_types.is_runtime_class c ->
    error t.loc "%s with %s is not supported" what c.cname
  | TClass _ when what = "tag" || what = "tags" -> error t.loc "%s() reads constants: an int, float, bool, str, Enum or value struct type (N5)" what
  | TClass _ -> ty
  | _ ->
    error t.loc
      "%s() takes a type as type[T]: int, float, bool, str, a class, an Enum or a fixed-width type (for T | None, use get_optional; containers come in step 2)"
      what

(* The element type reflect.get_list() and get_dict() take (type[T] forms, and Any): a list or
   dict field declared with exactly that type is read as itself. *)
let reflect_elem fs what (t : A.expr) =
  match t.desc with
  | A.Name ("Any", _) when (try written_type fs.menv t = TAny with Syntax.Diag.Error _ -> false) -> TAny
  | _ -> reflect_type fs what t

(* T | None of a type reflect.get_optional() or reflect.tag() gives. *)
let optional_of loc t =
  match t with
  | TFixed _ -> error loc "a fixed-width type | None is not supported yet"
  | _ -> union_ty loc [ (loc, t); (loc, TNone) ]

(* reflect.find_type(name, C) (step 4): the class named "module.Name" ("Name": the main
   module's), as the module's attribute, where it is C or derives from it; None where the program
   has no module of that name, or the module no such name; TypeError "'name' is not a class
   derived from C" for another attribute (a function, a variable, an unrelated class) and for a
   dunder name. Closed world: the names are the program's modules' globals, compared one by
   one. snakehead.reflect answers the same under CPython from sys.modules (the standard
   library's modules and snakehead's are not the program's: None). *)
let reflect_find_type fs loc (n : A.expr) (base : A.expr) =
  let b = match base.desc with
    | A.Name (bn, _) -> (
        match global_of fs bn with
        | Some (GClass b) when b.tparams = [] && not (is_protocol b) && not (is_typeddict b) && b.chost = None -> b
        | _ -> error base.loc "reflect.find_type() takes a class of the program (not generic, not a Protocol) as its second argument")
    | _ -> error base.loc "reflect.find_type() takes a class, by name, as its second argument" in
  let nm = reflect_name fs n in
  let rty = TOptional (TType (TClass b)) in
  let hidden name ty =
    let v = new_var name ty in
    Hashtbl.replace fs.vars v.vname v;
    v in
  let nv = hidden (Hidden.ftype_name loc) TStr in
  let av = hidden (Hidden.ftype_attr loc) TStr in
  let res = hidden (Hidden.ftype_value loc) rty in
  let a d = A.mk d loc in
  let name_ x = a (A.Name (x, A.Made)) in
  let str_ t = a (A.Constant (A.Str t)) in
  let int_ i = a (A.Constant (A.Int (string_of_int i))) in
  let call f xs = a (A.Call (f, xs, [])) in
  let meth x m xs = call (a (A.Attribute (x, m))) xs in
  let s d = { A.s = d; sloc = loc } in
  let wrong = s (A.Raise (Some (call (name_ "TypeError")
      [ a (A.BinOp (a (A.BinOp (str_ "'", A.Add, name_ nv.vname)), A.Add, str_ ("' is not a class derived from " ^ b.cname))) ]), None)) in
  (* the attribute's name, and the dunder test *)
  let pre = [
    s (A.Assign ([ name_ av.vname ],
        a (A.Subscript (name_ nv.vname, a (A.Slice (Some (a (A.BinOp (meth (name_ nv.vname) "rfind" [ str_ "." ], A.Add, int_ 1))), None, None))))));
    s (A.If (a (A.BoolOp (A.And, [ a (A.Compare (call (name_ "len") [ name_ av.vname ], [ A.Gt ], [ int_ 4 ]));
                                     meth (name_ av.vname) "startswith" [ str_ "__" ];
                                     meth (name_ av.vname) "endswith" [ str_ "__" ] ])), [ wrong ], [])) ] in
  let set_n = mk_stmt (Assign (nv, nm)) loc in   (* (its id first: the statements' ids follow their order) *)
  let pre = set_n :: List.concat_map (check_stmt fs) pre in
  let wrong_h = check_stmt fs wrong in
  let entries = Hashtbl.fold (fun md (g : (string, global) Hashtbl.t) acc ->
      let py = Option.value (Hashtbl.find_opt mod_pynames md) ~default:"__main__" in
      Hashtbl.fold (fun x gl acc ->
          if x = "" || Names.is_hidden x then acc
          (* the built-in exceptions every module's table holds are builtins', not its attributes *)
          else if (match gl with GClass k -> List.exists (fun (n', c') -> n' = x && c' == k) Exceptions.classes | _ -> false) then acc
          else
            let v = match gl with
              | GClass k when k.tparams = [] && not (is_protocol k) && not (is_typeddict k) && subclass k b -> Some k
              | _ -> None in
            let acc = (py ^ "." ^ x, v) :: acc in
            if py = "__main__" then (x, v) :: acc else acc) g acc) pctx.module_globals [] in
  let entries = List.sort_uniq (fun (x, _) (y, _) -> compare x y) entries in
  let none_ = mk_stmt (Assign (res, mk None_ rty loc)) loc in
  let chain = List.fold_right (fun (full, v) rest ->
      let body = match v with
        | Some k -> [ mk_stmt (Assign (res, mk (TypeRef (TClass k)) rty loc)) loc ]
        | None -> wrong_h in
      [ mk_stmt (If (mk (Compare (A.Eq, mk (Local nv) TStr loc, mk (Str full) TStr loc)) TBool loc, body, rest)) loc ])
      entries [ none_ ] in
  mk (Comp (pre @ chain, res)) rty loc

(* reflect.method(o, name, R, A1, ..., An) (step 3, N1): o's bound method [name] as a
   MethodN[R, A1, ..., An], a function value of exactly that signature (R and each A as written,
   compared exactly: an int parameter is not a float one). Closed world, as a call of a type
   object: the name is compared with each method o's class and its subclasses declare (a
   subclass's own method where o is one of them); a field, a property, a static or class method
   is TypeError "'n' of 'C' is not a method", a method of another signature TypeError "method 'n'
   of 'C' is not a (A1, ...) -> R", another name CPython's AttributeError; a dunder name is the
   AttributeError too (as reflect.get's). snakehead.reflect raises the same under CPython. *)
let reflect_method ?(as_method = false) fs loc (o : A.expr) (n : A.expr) (r : A.expr) (ps : A.expr list) =
  if List.length ps > 4 then error loc "reflect.method() takes at most 4 parameter types (Method0 to Method4)";
  let x = reflect_object fs "reflect.method()" o in
  let c = match x.ty with TClass c -> c | _ -> assert false in
  let nm = reflect_name fs n in
  let sig_ty (t : A.expr) = match t.desc with
    | A.Constant A.None_ -> TNone
    | _ -> written_type fs.menv t in
  let rt = sig_ty r and pts = List.map sig_ty ps in
  let want = TFunc (pts, rt) in
  let sig_text = "(" ^ String.concat ", " (List.map ty_name pts) ^ ") -> " ^ ty_name rt in
  let hidden name ty (e : expr) =
    let v = new_var name ty in
    Hashtbl.replace fs.vars v.vname v;
    (v, mk_stmt (Assign (v, e)) e.loc) in
  let ov, set_o = hidden (Hidden.rmeth_obj loc) x.ty x in
  let nv, set_n = hidden (Hidden.rmeth_name loc) TStr nm in
  let res = new_var (Hidden.rmeth_value loc) want in
  Hashtbl.replace fs.vars res.vname res;
  let a d = A.mk d loc in
  let name_ e = a (A.Name (e, A.Made)) in
  let s d = { A.s = d; sloc = loc } in
  let str_ t = a (A.Constant (A.Str t)) in
  let cat xs = List.fold_left (fun acc y -> a (A.BinOp (acc, A.Add, y))) (List.hd xs) (List.tl xs) in
  let cls_name = a (A.Attribute (a (A.Call (name_ "type", [ name_ ov.vname ], [])), "__name__")) in
  let raise_ exc parts = s (A.Raise (Some (a (A.Call (name_ exc, [ cat parts ], []))), None)) in
  let absent = raise_ "AttributeError" [ str_ "'"; cls_name; str_ "' object has no attribute '"; name_ nv.vname; str_ "'" ] in
  let not_method m =
    (* as_method(getattr(o, n), ...): getattr read a field's value, or a static method's function *)
    if as_method then raise_ "TypeError" [ str_ "reflect.as_method() takes a bound method" ]
    else raise_ "TypeError" [ str_ ("'" ^ m ^ "' of '"); cls_name; str_ "' is not a method" ] in
  let other_sig m = raise_ "TypeError" [ str_ ("method '" ^ m ^ "' of '"); cls_name; str_ ("' is not a " ^ sig_text) ] in
  let is_static (m : meth) = List.exists (fun (d : A.expr) -> match d.desc with
      | A.Name (("staticmethod" | "classmethod"), _) -> true | _ -> false) m.mast.decorators in
  (* what [m] gives, read on o (narrowed to [k] where k is a subclass of c) *)
  let answer (k : cls) (mname : string) =
    match find_field k mname, find_method k mname with
    | Some _, _ -> [ not_method mname ]
    | None, Some m when is_property m || is_static m -> [ not_method mname ]
    | None, Some m ->
      let mty = TFunc (List.map (fun p -> member_ty k p.pty) m.msig.params, member_ty k m.msig.ret) in
      if m.mast.type_params <> [] || List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly) m.msig.params
         || not (equal_ty mty want) then [ other_sig mname ]
      else [ s (A.Assign ([ name_ res.vname ], a (A.Attribute (name_ ov.vname, mname)))) ]
    | None, None -> [ not_method mname ] in
  (* the names of k's own members (fields and methods), dunders left out *)
  let own (k : cls) =
    let k = generic_of k in
    let dunder m = String.length m > 4 && String.sub m 0 2 = "__" && String.sub m (String.length m - 2) 2 = "__" in
    List.filter (fun m -> not (dunder m))
      (List.map (fun f -> f.fname) k.fields @ List.map (fun (m : meth) -> m.mname) k.methods) in
  let rec ancestors (k : cls) = k :: (match k.base with Some b when not b.cbuiltin -> ancestors b | _ -> []) in
  let rec below (k : cls) = ensure_fields fs.menv k ~reader:fs; k :: List.concat_map below k.subclasses in
  let up = ancestors (generic_of c) in
  let names_up = List.sort_uniq compare (List.concat_map own up) in
  (* a subclass's own name (not c's): by isinstance(o, D), the subclass that declares it first *)
  let subs = List.filter (fun k -> k != generic_of c) (below (generic_of c)) in
  let sub_names = List.sort_uniq compare (List.filter (fun m -> not (List.mem m names_up)) (List.concat_map own subs)) in
  Closed_world.check (Printf.sprintf "method:%s.%s:%d:%d" c.cmod c.cname loc.line loc.col) (fun () ->
      let rec down (k : cls) = List.concat_map (fun (d : cls) -> d :: down d) k.subclasses in
      match List.find_opt (fun (k : cls) -> not (List.memq k subs) && List.exists (fun m -> not (List.mem m names_up)) (own k)) (down (generic_of c)) with
      | Some k ->
        error loc "reflect.method() on a %s is not supported yet here: %s, a class below it declared in a module checked later, has members of its own"
          c.cname (Dunders.below_name k c)
      | None -> ());
  (* a subclass's method, on o narrowed to it (the subclass need not be a name here) *)
  let answer_sub (k : cls) (mname : string) =
    match find_field k mname, find_method k mname with
    | None, Some m when not (is_property m || is_static m) ->
      let mty = TFunc (List.map (fun p -> member_ty k p.pty) m.msig.params, member_ty k m.msig.ret) in
      if m.mast.type_params <> [] || List.exists (fun p -> p.pkind = VarArgs || p.pkind = KwOnly) m.msig.params
         || not (equal_ty mty want) then check_stmt fs (other_sig mname)
      else
        let narrowed = mk (NarrowedAs (mk (Local ov) x.ty loc, k, None, Passed)) (TClass k) loc in
        [ mk_stmt (Assign (res, mk (BoundMethod (narrowed, m)) want loc)) loc ]
    | _ -> check_stmt fs (not_method mname) in
  let sub_branch m =
    let firsts = List.filter (fun (k : cls) ->
        List.mem m (own k) && not (match k.base with Some b -> find_field b m <> None || find_method b m <> None | None -> false)) subs in
    let absent_h = check_stmt fs absent in
    List.fold_right (fun (k : cls) rest ->
        [ mk_stmt (If (mk (InstanceOf (mk (Local ov) x.ty loc, k)) TBool loc, answer_sub k m, rest)) loc ]) firsts absent_h in
  let branch_h m body rest =
    [ mk_stmt (If (mk (Compare (A.Eq, mk (Local nv) TStr loc, mk (Str m) TStr loc)) TBool loc, body, rest)) loc ] in
  let chain = List.fold_right (fun m rest -> branch_h m (sub_branch m) rest) sub_names (check_stmt fs absent) in
  let chain = List.fold_right (fun m rest -> branch_h m (List.concat_map (check_stmt fs) (answer (generic_of c) m)) rest) names_up chain in
  mk (Comp (set_o :: set_n :: chain, res)) want loc

(* A call of snakehead.reflect's function [f] (4.2). *)
let reflect_fn fs loc f (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "reflect.%s() takes no keyword arguments" f;
  let field_info (a : A.expr) =
    let x = as_bound (check_any fs a) in
    if not (match x.ty with TClass c -> c == Reflect_types.field_info | _ -> false) then
      error a.loc "reflect.%s() takes a reflect.FieldInfo (from reflect.fields()), not %s" f (ty_name x.ty);
    x in
  match (f, args) with
  | "fields", [ a ] ->
    let _, x = fields_arg fs "reflect.fields()" a in
    reflect_call (match x.ty with TType _ -> "fields_of" | _ -> "fields") (TList (TClass Reflect_types.field_info)) loc [ x ]
  | "get", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get()" o in
    let nm = reflect_name fs n in
    let ty = reflect_type fs "get" t in
    reflect_call "get" ~t:ty ty loc [ x; nm ]
  | "get_optional", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get_optional()" o in
    let nm = reflect_name fs n in
    let ty = reflect_type fs "get_optional" t in
    reflect_call "get_optional" ~t:ty (optional_of t.loc ty) loc [ x; nm ]
  | "set", [ o; n; v ] ->
    let x = reflect_object fs "reflect.set()" o in
    let nm = reflect_name fs n in
    let value = to_any v.loc (as_bound (check_expr fs ~expected:TAny v)) in
    reflect_call "set" TNone loc [ x; nm; value ]
  | "tag", [ a; t ] ->
    let x = field_info a in
    let ty = reflect_type fs "tag" t in
    reflect_call "tag" ~t:ty (optional_of t.loc ty) loc [ x ]
  | "tags", [ a; t ] ->
    let x = field_info a in
    let ty = reflect_type fs "tags" t in
    reflect_call "tags" ~t:ty (TList ty) loc [ x ]
  | ("fields" | "get" | "get_optional" | "set" | "tag" | "tags"), _ ->
    let shape = match f with
      | "fields" -> "a class or an object"
      | "get" | "get_optional" -> "an object, a name and a type"
      | "set" -> "an object, a name and a value"
      | _ -> "a FieldInfo and a type" in
    error loc "reflect.%s() takes %s" f shape
  | "method", o :: n :: r :: ps -> reflect_method fs loc o n r ps
  | "as_method", { desc = A.Call ({ desc = A.Name ("getattr", _); _ }, [ o; n ], []); _ } :: r :: ps when builtin_name fs "getattr" ->
    (* as_method(getattr(o, name), R, A...): the method read by name, as reflect.method reads it *)
    reflect_method ~as_method:true fs loc o n r ps
  | "as_method", m :: r :: ps ->
    let x = as_bound (check_any fs m) in
    let sig_ty (t : A.expr) = match t.desc with A.Constant A.None_ -> TNone | _ -> written_type fs.menv t in
    let want = TFunc (List.map sig_ty ps, sig_ty r) in
    (match x.ty with
     | TFunc _ when equal_ty x.ty want -> x
     | TFunc _ -> error m.loc "reflect.as_method() of a %s, which is not a %s" (ty_name x.ty) (ty_name want)
     | t -> error m.loc "reflect.as_method() takes a bound method read by name (getattr(o, name)) or a method value, not %s" (ty_name t))
  | ("method" | "as_method"), _ -> error loc "reflect.%s() takes %s, the return type and up to 4 parameter types" f (if f = "method" then "an object, a name" else "a bound method")
  | "invoke", _ -> error loc "reflect.invoke() is not supported: read the method with reflect.method() and call it"
  | "find_type", [ n; base ] -> reflect_find_type fs loc n base
  | "find_type", _ -> error loc "reflect.find_type() takes a name and a class: reflect.find_type(\"mod.Name\", Base)"
  | ("new" | "findable"), _ -> error loc "reflect.%s() is not supported: construct with a type value, t(...), as find_type() gives it" f
  | "get_list", [ o; n; t ] ->
    let x = reflect_object fs "reflect.get_list()" o in
    let nm = reflect_name fs n in
    let ty = TList (reflect_elem fs "get_list" t) in
    reflect_call "get_list" ~t:ty ty loc [ x; nm ]
  | "get_dict", [ o; n; k; v ] ->
    let x = reflect_object fs "reflect.get_dict()" o in
    let nm = reflect_name fs n in
    let kt = reflect_elem fs "get_dict" k in
    (match kt with
     | TInt | TStr | TBool | TFloat | TEnum _ | TFixed _ -> ()
     | _ -> error k.loc "reflect.get_dict()'s key type is int, str, bool, float, an Enum or a fixed-width type");
    let ty = TDict (kt, reflect_elem fs "get_dict" v) in
    reflect_call "get_dict" ~t:ty ty loc [ x; nm ]
  | "get_list", _ -> error loc "reflect.get_list() takes an object, a name and the element type"
  | "get_dict", _ -> error loc "reflect.get_dict() takes an object, a name, the key type and the value type"
  | ("items" | "entries"), _ -> error loc "reflect.%s() is reflection's step 2: not supported yet" f
  | _ -> error loc "snakehead.reflect has no function %s" f

(* A value whose text dynamic code asks for and typed code has none of (an object of a class without a __repr__, in a
   list or a dataclass too): an Any, whose text is made when it runs, with the object's address as CPython's *)
let as_text ?(as_repr = false) (x : expr) =
  if not (dynamic_now ()) || dyn_any [ x ] || not (dyn_boxable [ x ]) then x
  else match Builtins.printable_now ~try_:true ~as_repr x.loc x.ty with
    | () -> x
    | exception Syntax.Diag.Error _ -> to_any x.loc x

(* vars(x) of dynamic code: with it, the classes whose attributes' order is not known (Dynamic.unordered), each
   " " after it; at the prompt, where every class keeps a record of the order, "* " first; "? " where the order does not show *)
let dyn_vars ?(any_order = false) loc (x : expr) =
  (* (by the classes' names: one of another module may not be declared yet) *)
  let held n f =
    let n = Syntax.Nested.own_name n in
    not (Dynamic.class_value n f)
    && List.exists (fun (b, c) -> Dynamic.derives n b && not (Hashtbl.mem Dynamic.dynamic_classes b) && held_by_exception c f) Exceptions.classes in
  let shown n xs = not (List.for_all (held n) xs) in
  let unordered = if any_order then [ "?" ] else List.sort compare (Hashtbl.fold (fun n xs l -> if shown n xs then n :: l else l) Dynamic.unordered (if !Class_consts.open_ended then [ "*" ] else [])) in
  dyn "builtin:vars" TAny loc (x :: if unordered = [] then [] else [ mk (Str (String.concat " " unordered ^ " ")) TStr loc ])

(* vars(o), where a for loop iterates it at once ([vars_at] is its place): o's fields in the
   order its __init__ assigns them, as a new dict[str, Any] (R6). *)
let builtin_vars fs loc (args : A.expr list) (kws : A.keyword list) =
  if !vars_at <> Some loc then
    error loc "vars() is supported only as what a for loop iterates at once (for k, v in vars(obj).items()): CPython's result is the object's live __dict__";
  if kws <> [] then error loc "vars() takes no keyword arguments";
  let a = match args with [ a ] -> a | _ -> error loc "vars() takes one object (vars() of the locals is not supported)" in
  let x = if dynamic_now () then check_expr fs a else reflect_object fs "vars()" a in
  (match x.ty with
   | TClass c when c.dslots && not (has_dict c) -> error a.loc "vars() of a %s, whose class has slots: CPython raises TypeError (it has no __dict__)" c.cname
   | TClass c when List.exists (fun k -> (generic_of k).dslots) (c :: strict_ancestors c) ->
     error a.loc "vars() of a %s, some of whose attributes are slots, is not supported: CPython leaves those out" c.cname
   | _ -> ());
  (* (dynamic code: with the attributes set after __init__, or by setattr()) *)
  if dynamic_now () then (program_reflects := true; dyn_vars loc (to_any a.loc x)) else   (* (their order is the reflection tables') *)
  reflect_call "vars" (TDict (TStr, TAny)) loc [ x ]

(* A loop over vars(o) iterates a dict made when it starts, where CPython's is live: its body
   may not change a field (assign one, write one by name, or call script code that might). *)
let vars_loop_body loc (b : stmt list) =
  let writes (s : stmt) =
    (match s.s with SetField _ | AugField _ -> true | _ -> false)
    || List.exists (exists_expr (fun (e : expr) ->
        match e.e with
        | Call (Builtin { bk = Reflect (("setattr" | "set"), _); _ }, _, _) -> true
        | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | CallValue _ -> true
        | _ -> false)) (stmt_exprs s) in
  if List.exists (exists_stmt writes) b then
    error loc
      "the body of a loop over vars() may change a field (an assignment, a write by name, or a call of script code): CPython iterates the live __dict__, so copy what you need first"

(* typing.get_type_hints(C) of a class of the program: its annotated names, from its base's down
   (a later class's replacing an earlier's in place, as CPython's dict update does), each to its
   type: a class, an Enum, int, float, str, bool or None as the type object itself; any other
   annotation as a form whose repr is CPython's (list[int], int | None, typing.ClassVar[int]...).
   Annotated[X, ...] is X, as get_type_hints gives it without include_extras. *)
let get_type_hints fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "get_type_hints() with keyword arguments is not supported (only the class)";
  let c = match args with
    | [ { A.desc = A.Name (n, _); _ } ] -> (
        match global_of fs n with
        | Some (GClass c) when c.tparams = [] && c.chost = None && not c.cbuiltin && not (is_protocol c) -> c
        | _ -> error loc "get_type_hints() takes a class of the program, by name (not a generic class, a protocol or a host class)")
    | _ -> error loc "get_type_hints() takes one argument: a class of the program, by name" in
  let rec chain (k : cls) acc =
    let acc = k :: acc in
    match k.base with Some b when not b.cbuiltin && b.chost = None -> chain b acc | _ -> acc in
  let str_repr s =
    let q = if String.contains s '\'' && not (String.contains s '"') then '"' else '\'' in
    let b = Buffer.create (String.length s + 2) in
    Buffer.add_char b q;
    String.iter (fun ch -> match ch with
        | '\\' -> Buffer.add_string b "\\\\"
        | '\n' -> Buffer.add_string b "\\n"
        | '\t' -> Buffer.add_string b "\\t"
        | '\r' -> Buffer.add_string b "\\r"
        | ch when ch = q -> Buffer.add_char b '\\'; Buffer.add_char b ch
        | ch -> Buffer.add_char b ch) s;
    Buffer.add_char b q;
    Buffer.contents b in
  let qual md name = if md = "builtins" || md = "" then name else md ^ "." ^ name in
  let enum_mod (en : enum_) = Option.value (Hashtbl.find_opt mod_pynames en.emod) ~default:"__main__" in
  let builtin_types = [ "int"; "float"; "str"; "bool"; "bytes"; "bytearray"; "object"; "list"; "dict"; "set"; "frozenset"; "tuple"; "type"; "complex" ] in
  let unsupported (e : S.expr) = error e.loc "get_type_hints() of %s: this annotation is not supported yet" c.cname in
  let rec strip g (e : S.expr) = match e.desc with
    | S.Constant (S.Str s) -> strip g (W.parse_string_annotation e.loc s)
    | S.Subscript ({ desc = S.Name n; _ }, { desc = S.Tuple (x :: _); _ }) when Hashtbl.find_opt g n = Some (GTyping "Annotated") -> strip g x
    | _ -> e in
  (* what a name of the annotation stands for, in its class's module *)
  let rec render g (e : S.expr) =
    let e = strip g e in
    let args_of (x : S.expr) = match x.desc with S.Tuple xs -> xs | _ -> [ x ] in
    let join xs = String.concat ", " (List.map (render g) xs) in
    match e.desc with
    | S.Constant S.None_ -> "None"
    | S.Constant S.Ellipsis -> "..."
    | S.Name n -> (
        match Hashtbl.find_opt g n with
        | Some (GClass k) -> qual (py_module_of k) k.cname
        | Some (GEnum en) -> qual (enum_mod en) en.ename
        | Some (GTyping "Any") -> "typing.Any"
        | Some (GTyping "Self") -> "typing.Self"
        | Some (GTyping ("Final" | "ClassVar" as t)) -> "typing." ^ t
        | Some (GTyping t) when fixed_of_name t <> None -> "snakehead." ^ t
        | Some _ -> unsupported e
        | None when List.mem n builtin_types -> n
        | None -> unsupported e)
    | S.BinOp (a, S.BitOr, b) -> render g a ^ " | " ^ render g b
    | S.Subscript ({ desc = S.Name n; _ } as h, x) -> (
        match Hashtbl.find_opt g n, n with
        | Some (GTyping "Optional"), _ -> render g x ^ " | None"
        | Some (GTyping "Union"), _ -> String.concat " | " (List.map (render g) (args_of x))
        | Some (GTyping ("Final" | "ClassVar" as t)), _ -> "typing." ^ t ^ "[" ^ join (args_of x) ^ "]"
        | Some (GTyping "InitVar"), _ -> "dataclasses.InitVar[" ^ join (args_of x) ^ "]"
        | Some (GTyping "Literal"), _ ->
          let lit (y : S.expr) = match y.desc with
            | S.Constant (S.Str s) -> str_repr s
            | S.Constant (S.Int s) -> s
            | S.UnaryOp (S.USub, { desc = S.Constant (S.Int s); _ }) -> "-" ^ s
            | S.Constant (S.Bool b) -> if b then "True" else "False"
            | S.Constant S.None_ -> "None"
            | S.Attribute ({ desc = S.Name en; _ }, m) -> (
                match Hashtbl.find_opt g en with
                | Some (GEnum e') -> "<" ^ e'.ename ^ "." ^ m ^ ": " ^ (match List.assoc_opt m e'.members with
                    | Some (EInt i) -> Int64.to_string i | Some (EStr s) -> str_repr s | None -> unsupported y) ^ ">"
                | _ -> unsupported y)
            | _ -> unsupported y in
          "typing.Literal[" ^ String.concat ", " (List.map lit (args_of x)) ^ "]"
        | Some (GClass k), _ when k.tparams <> [] -> qual (py_module_of k) k.cname ^ "[" ^ join (args_of x) ^ "]"
        | None, ("list" | "dict" | "set" | "frozenset" | "type") -> n ^ "[" ^ join (args_of x) ^ "]"
        | None, "tuple" -> (match x.desc with
            | S.Tuple [] -> "tuple[()]"
            | _ -> "tuple[" ^ join (args_of x) ^ "]")
        | _ -> unsupported h)
    | _ -> unsupported e in
  (* the hint's value: the type object itself where there is one; a form otherwise *)
  let value g (e : S.expr) =
    let e = strip g e in
    let tref t = mk (TypeRef t) (TType TAny) loc in
    let form text = call_rt (runtime ~allocates:nothing (CFunc "snakehead::type_form")) (TType TAny) loc [ mk (Str text) TStr loc ] in
    match e.desc with
    | S.Constant S.None_ -> tref TNone
    | S.Name n -> (
        match Hashtbl.find_opt g n, n with
        | Some (GClass k), _ when k.tparams = [] && not (is_protocol k) && not (is_typeddict k) -> tref (TClass k)
        | Some (GEnum en), _ -> tref (TEnum en)
        | Some (GTyping t), _ when fixed_of_name t <> None -> form ("<class 'snakehead.types." ^ t ^ "'>")
        | Some (GClass k), _ -> form ("<class '" ^ qual (py_module_of k) k.cname ^ "'>")
        | Some _, _ -> form (render g e)
        | None, "int" -> tref TInt
        | None, "float" -> tref TFloat
        | None, "str" -> tref TStr
        | None, "bool" -> tref TBool
        | None, _ -> form (let r = render g e in "<class '" ^ r ^ "'>"))
    | _ -> form (render g e) in
  let entries = ref [] in
  List.iter (fun (k : cls) ->
      let g = match Hashtbl.find_opt pctx.module_globals k.cmod with Some g -> g | None -> fs.menv.globals in
      let body = match Hashtbl.find_opt module_bodies k.cmod with Some b -> b | None -> [] in
      let def = List.find_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef d when d.cname = k.cname -> Some d | _ -> None) body in
      match def with
      | None -> error loc "get_type_hints() of %s: the class statement of %s is not found" c.cname k.cname
      | Some d ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.AnnAssign ({ desc = A.Name (n, _); _ }, ann, _, true) ->
              let v = value g ann in
              if List.mem_assoc n !entries then entries := List.map (fun (m, x) -> if m = n then (m, v) else (m, x)) !entries
              else entries := !entries @ [ (n, v) ]
            | _ -> ()) d.cbody) (chain c []);
  let items = List.concat_map (fun (n, v) -> [ mk (Str n) TStr loc; v ]) !entries in
  call_builtin_ DictLit (TDict (TStr, TType TAny)) loc items (List.mapi (fun i _ -> i) items)
