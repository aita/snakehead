(* SPDX-License-Identifier: MIT *)
(* Checking assignments, to a name, a field, an item, a slice or several, and `op=`. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Decl
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_functions
open Check_arguments
open Check_classes
open Check_attributes
open Check_operators
open Check_iterators
open Check_containers
open Check_expr
open Check_control
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast

(* CPython's texts where None is what an item is stored into or deleted from *)
let no_item_assignment = "'NoneType' object does not support item assignment"

(* CPython's text for a store to a property without a setter (assignment or setattr) *)
let no_setter_text (m : meth) (obj : expr) =
  let cls = match obj.ty with TClass k | TOptional (TClass k) -> (generic_of k).cname | _ -> m.mcls.cname in
  Printf.sprintf "property '%s' of '%s' object has no setter" m.mname cls

(* An object is given [f] of its own, which the class [o] binds: a field of the topmost class of
   the chain that binds it, once the program is loaded again *)
let object_attribute _fs loc (o : cls) f =
  if List.mem f o.finals then error loc "Cannot assign to final attribute \"%s\" of the class %s" f o.cname;
  (* an object's own over the class's: a field of the topmost class that binds it *)
  let rec top (k : cls) = match Option.bind k.base (fun b -> const_owner b f) with Some k -> top k | None -> k in
  let k = top o in
  let key (d : cls) = (d.cmod, d.cname, f) in
  if List.exists (fun (d : cls) -> derives d k && Hashtbl.mem Class_consts.class_only (key d)) !all_classes then
    error loc "Cannot assign to class variable \"%s\" via instance (a ClassVar of %s)" f o.cname;
  if List.exists (fun (d : cls) -> derives d k && Hashtbl.mem Class_consts.assigned (key d)) !all_classes then
    error loc "%s is assigned on the class %s elsewhere: giving an object one of its own too is not supported yet" f o.cname;
  if k.ckind <> CKPlain || k.dataclass || k.value || (!Class_consts.open_ended && not (Stdmods.is_std_module k.cmod)) then
    error loc "%s is a constant of the class %s: assigning it through an object is not supported yet (name the class, %s.%s)" f o.cname o.cname f;
  Class_consts.make_instance_attribute ~standard:(Stdmods.in_std_module ()) k.cmod k.cname f

(* A target that names a constant of a class (C.X, self.X) *)
let no_const_target fs loc (target : A.expr) =
  match target.desc with
  | A.Attribute ({ desc = A.Name (n, _); _ } as b, f) -> (
    let owner = match global_of fs n with
      | Some (GClass c) -> const_owner c f
      | _ when class_name fs n -> (match (class_receiver fs loc).ty with TClass c -> const_owner c f | _ -> None)
      | _ when (match lookup_local fs n with Some _ -> true | None -> n = "self" && fs.self_cls <> None) -> (
        match (check_expr_ fs b).ty with
        | TClass c when find_field c f = None && find_method c f = None -> const_owner c f
        | _ -> None)
      | _ -> None in
    match owner with
    | Some o when List.mem f o.finals -> error loc "Cannot assign to final attribute \"%s\" of the class %s" f o.cname
    | Some o ->
      (match global_of fs n with
       | Some (GClass c) when lookup_local fs n = None ->
         if generic_of c == o then error loc "assigning %s.%s here is not supported yet" n f
         else error loc "%s.%s = ... would give %s an attribute of its own (%s is bound in the class %s): not supported yet; bind it in the body of %s too" n f n f o.cname n
       | _ when class_name fs n -> error loc "assigning %s.%s, an attribute of the class the method is called on, is not supported yet: name the class (%s.%s)" n f o.cname f
       | _ ->
         object_attribute fs loc o f)
    | None -> ())
  | A.Attribute ({ desc = A.Attribute _ | A.Subscript _ | A.Call ({ desc = A.Name _; _ }, _, _); _ } as b, f)
    when (match b.desc with A.Call ({ desc = A.Name (("super" | "type"), _); _ }, _, _) -> false | _ -> true) -> (
    match (try (check_expr_ fs b).ty with Syntax.Diag.Error _ -> TNone) with
    | TClass c when find_field c f = None && find_method c f = None && const_owner c f <> None ->
      object_attribute fs loc (Option.get (const_owner c f)) f
    | _ -> ())
  | _ -> ()

(* obj.f = v of a field declared already *)
let rec assign_field fs loc (target : A.expr) f (value : A.expr) =
  no_const_target fs loc target;
  match target.desc with
  | A.Attribute (b, "default_factory") when not (Stdmods.in_std_module ()) && Dunders.as_dict (check_expr fs b).ty <> None ->
    (* a defaultdict's factory: what its repr shows of it changes with it (Dunders.shown_param) *)
    let tmp = Hidden.prop_object b.loc in
    let x = Hidden.prop_value value.loc in
    let factory = { target with desc = A.Attribute (a_name tmp b.loc, "default_factory") } in
    let shown = match value.desc with
      | A.Name (n, _) when class_as_callable fs n -> A.mk (A.Constant (A.Str (class_text fs n))) value.loc
      | A.Attribute (o, "default_factory") when Dunders.is_path o && Dunders.as_dict (check_expr fs o).ty <> None ->
        A.mk (A.Attribute (o, "_shown")) value.loc
      | _ -> A.mk (A.Constant (A.Str "<function>")) value.loc in
    (* v first, then obj *)
    let t = check_expr_ fs target in
    let fty = match t.e with NotNone (y, _) -> y.ty | _ -> t.ty in
    let v = expect_ty value.loc ~target:fty (check_expr fs ~expected:fty value) in
    let var = declare_var fs loc x fty in
    let hold = mk_stmt (Assign (var, v)) loc in
    let text = check_stmt fs (a_assign Hidden.shown_text shown loc) in
    let held = check_stmt fs (a_assign tmp b loc) in
    let set = assign_field_ fs loc factory f (a_name x value.loc) in
    let set_text = assign_field_ fs loc { target with desc = A.Attribute (a_name tmp b.loc, "_shown") } "_shown" (a_name Hidden.shown_text value.loc) in
    fs.narrowed <- drop_field f fs.narrowed;
    (hold :: text) @ held @ set @ set_text
  | _ -> assign_field_ fs loc target f value

and assign_field_ fs loc (target : A.expr) f (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  let t = match target.desc with
    | A.Attribute (b, _) when (match (check_expr_ fs b).ty with TClass c -> has_class_value c f | _ -> false) ->
      let b = check_expr fs b in
      let c = match b.ty with TClass c -> c | _ -> assert false in
      let fld = Option.get (find_field c f) in
      mk (Field (b, c, fld)) (member_ty c fld.fty) loc
    (* (a store does not ask for the type that a read of a SystemExit's code would have: known_when_run) *)
    | A.Attribute (b, "code") when (match (check_expr_ fs b).ty with TClass c -> held_by_exception c f | _ -> false) ->
      call_rt (runtime ~allocates:nothing (CFunc "snakehead::exception_value")) TAny loc [ check_expr fs b ]
    | _ -> check_expr_as_held fs target in
  (* the field itself, not what a narrowing reads it as *)
  let t = match t.e with
    | NotNone (x, _) | UnionGet (({ e = Field _; _ } as x), _) | NarrowedAs (x, _, None, _)
    | Call (Builtin { bk = AnyGet _; _ }, [ ({ e = Field _; _ } as x) ], _) -> x
    | _ -> t in
  let t = match t.e with Call (Builtin { bk = DynTo _; _ }, [ ({ e = Call (Builtin { bk = Dyn spec; _ }, _, _); _ } as x) ], _) when spec = "getattr:" ^ f -> x | _ -> unread_number f t in
  let prop_set () =
    match t.e with
    | Call (Builtin { bk = Dyn _; _ }, [ obj ], _) ->
      if f = "__class__" || f = "__dict__" then error loc "assigning %s is not supported: an object keeps the class and the fields it was made with" f;
      let of_class = match obj.e with Call (Builtin { bk = AnyBox; _ }, [ ({ ty = TClass _; _ } as o) ], _) -> o | _ -> obj in
      (* (None is told by the store itself, in its own words) *)
      let obj = match of_class.e with NotNone (o, _) when of_class != obj -> to_any obj.loc o | _ -> obj in
      let seen (x : expr) =
        (match of_class.ty with
         | TClass c | TOptional (TClass c) when mixed_now () && Hashtbl.mem mixed_mods c.cmod && find_field c f = None ->
           Late_fields.note (generic_of c) f (bound_ty x)
         | _ -> ());
        x in
      (match store_by_name fs loc of_class f value with
       | Some x -> let x = seen x in one (ExprStmt (Anys.unreached (fun () -> dyn_ordered ("setattr:" ^ f) TNone loc [ obj; x ] [ 1; 0 ])))
       | None ->
         let x = seen (as_bound (check_any fs value)) in
         one (ExprStmt (dyn_ordered ("setattr:" ^ f) TNone loc [ obj; x ] [ 1; 0 ])))
    | Call (Method m, [ obj ], _) ->
      let setter = Option.get (property_setter m) in
      let pty = member_ty (match obj.ty with TClass c -> c | _ -> m.mcls) m.msig.ret in
      let hinted, hint = match List.rev setter.msig.params with p :: _ ->
          (* (of the setter's parameter, or where that has the None, of what the property gives) *)
          (hinted_var p.pvar, if equal_ty p.pty pty then var_hint p.pvar pty
                              else with_type pty (ret_hint_of m.mcls.cmod m.mast.body))
        | [] -> (false, None) in
      let x = into ?hint hinted (fun () -> expect_ty value.loc ~target:pty (check_expr fs ~expected:pty value)) in
      one (ExprStmt (mk (Call (Method setter, [ obj; x ], [ 1; 0 ])) TNone loc))   (* v, then obj *)
    | _ -> assert false in
  match t.e with
  (* a named tuple's or a frozen dataclass's (but in the __init__ written for it): refused when it runs, as CPython's *)
  | Field (obj, c, _) when (is_namedtuple c || c.frozen) && dynamic_now () && not (fs.in_init && obj.e = Self) ->
    let x = as_bound (check_expr fs value) in
    one (ExprStmt (for_dynamic (fun () -> dyn_ordered ("setattr:" ^ f) TNone loc [ obj; x ] [ 1; 0 ])))
  | Field (obj, c, fld) ->
    if c.frozen then error loc "%s is frozen" c.cname;
    let fty = member_ty c fld.fty in
    (* the value first, under what holds before the assignment (`self.n = self.n + 1`) *)
    let written = hinted_field c fld and hint = with_type fty (field_hint c fld) in
    let x = if fty = TAny && not (dynamic_now ()) && Hashtbl.mem dynamic_mods c.cmod then given_to_dynamic fs value
      else into ~who:(Attr fld.fname) ?hint written (fun () -> check_expr fs ~expected:fty value) in
    fs.narrowed <- drop_field f fs.narrowed;
    let given = x.ty in
    let x = into ~who:(Attr fld.fname) ?hint written (fun () -> expect_ty value.loc ~target:fty x) in
    (* `self.kids = []`: the field holds a list until something may change it (each read of it
       checked again, as after `if self.kids is not None`) *)
    (match (narrow_key t, assigned_narrowing fty given) with
     | Some id, Some n -> fs.narrowed <- (id, n) :: fs.narrowed
     | _ -> ());
    (* through a field tested `is not None` that is None again: CPython's AttributeError of a store *)
    let obj = match obj.e with
      | NotNone (y, Attr a) -> { obj with e = NotNone (y, AttrStore a) }
      | NarrowedAs (y, d, None, Attr a) -> { obj with e = NarrowedAs (y, d, None, AttrStore a) }
      | _ -> obj in
    one (SetField (obj, c, fld, x))
  | Call (Builtin { bk = Dyn _; _ }, [ _ ], _) -> prop_set ()   (* o.f = v of an Any o *)
  | Call (Method m, [ obj ], _) when is_property m && property_setter m <> None ->
    (* a property with a setter: a call of the setter on the object (a host's: a host method call).
       CPython evaluates v before obj; a method's receiver comes first here, so a value that
       runs code goes into a local before an object that is not a name *)
    (match obj.e with
     | Local _ | Self -> prop_set ()
     | _ when a_runs_nothing value -> prop_set ()
     | _ ->
       let tmp = Hidden.prop_value value.loc in
       let pty = member_ty (match obj.ty with TClass c -> c | _ -> m.mcls) m.msig.ret in
       let x = expect_ty value.loc ~target:pty (check_expr fs ~expected:pty value) in
       let var = declare_var fs loc tmp pty in
       let held = mk_stmt (Assign (var, x)) loc in   (* (first: statements are placed by their ids) *)
       held :: assign_field fs loc target f (a_name tmp value.loc))
  | Call (Method m, [ obj ], _) when is_property m ->
    error loc "%s is a read-only property of %s: it cannot be assigned (CPython: AttributeError: %s)" m.mname (property_owner m) (no_setter_text m obj)
  | Call (Builtin { info = { bcall = CFunc "snakehead::exception_traceback_read"; _ }; _ }, [ obj ], _) -> (
    (* e.__traceback__ = tb (SPEC.md 4.2): e.with_traceback(tb), the value first as CPython
       evaluates it, so the object must be a name *)
    match obj.e, obj.ty with
    | (Local _ | Self), TClass c ->
      let x = as_traceback (check_expr fs ~expected:(TOptional TTraceback) value) in
      (match x.ty with
       | TTraceback | TOptional TTraceback | TNone -> ()
       | t -> error x.loc "__traceback__ takes a traceback or None, not %s" (ty_name t));
      one (ExprStmt (call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_traceback")) (TClass c) loc [ obj; x ]))
    | _ -> error loc "assign __traceback__ of a name here (e.__traceback__ = tb), or call with_traceback()")
  | Call (Builtin _, [ ({ ty = TClass c; _ } as obj) ], _) when held_by_exception c f ->
    (* what the exception's built-in base holds, in its place there (e.args = v, self.code = v): v, then obj *)
    let set name ~stored (args : expr list) =
      let n = List.length args in
      one (ExprStmt (call_rt_ (runtime ~allocates:(if stored then Some "allocates what the exception holds" else nothing) ~level:Heap ~writes:true
                                 ~escape:(ArgsStored "stored in the exception") (CFunc ("snakehead::exception_set_" ^ name))) TNone loc
                      (obj :: args) (List.init n succ @ [ 0 ]))) in
    let given t = expect_ty value.loc ~target:t (check_expr fs ~expected:t value) in
    fs.narrowed <- drop_field f fs.narrowed;
    let which = match f with "args" -> -1 | "strerror" -> 1 | "filename" -> 2 | "filename2" -> 3 | _ -> 0 in
    (match f with
     | "__cause__" | "__context__" -> set (if f = "__cause__" then "cause" else "context") ~stored:false [ given (TOptional (TClass Exceptions.base_exc)) ]
     | "__suppress_context__" -> set "suppress_context" ~stored:false [ given TBool ]
     | _ ->
       let x = match f with
         | "args" when not (dynamic_now ()) -> given (TTupleOf TAny)
         | "code" when not (dynamic_now ()) -> given (TUnion [ TInt; TStr; TNone ])
         | "errno" when not (dynamic_now ()) -> given (TUnion [ TInt; TNone ])
         | "strerror" when not (dynamic_now ()) -> given (TUnion [ TStr; TNone ])
         | _ -> as_bound (check_any fs value) in
       (* (what str() of the exception may show: exception_arg) *)
       shown_in_args x;
       iter_expr (fun (y : expr) -> match y.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> shown_in_args y | _ -> ()) x;
       set "value" ~stored:true [ mk (Int (Int64.of_int which)) TInt loc; to_any value.loc x ])
  | Call (Builtin { info = { bcall = CFunc "snakehead::traceback_next"; _ }; _ }, _, _) ->
    error loc "a traceback's tb_next cannot be assigned (it is read-only here, SPEC.md 4.2)"
  | _ when Cdata_check.is_place t -> Cdata_check.store (fun ?expected a -> check_expr fs ?expected a) loc t value   (* a C struct's member *)
  | _ -> fs.narrowed <- drop_field f fs.narrowed; error loc "unsupported assignment target"

(* setattr(x, "a", v), a statement: x.a = v, through x read as the one subclass with the
   attribute when x's class has none (an AttributeError when x is not one). *)
let setattr_stmt fs loc (o : A.expr) attr (v : A.expr) =
  let x = as_bound (check_any fs o) in
  if not (plain_read x) then error o.loc "setattr() is supported on a name or a field yet";
  let c = match x.ty with
    | TClass c -> c
    | TOptional (TClass _) -> error o.loc "this value may be None: test `is not None` first"
    | TAny -> any_use o.loc "setattr() of it"
    | t -> error o.loc "setattr() of a %s is not supported yet (of an object it is)" (ty_name t) in
  structural_attr_check o.loc "setattr" c attr;
  ensure_fields fs.menv c ~reader:fs;
  if has_attribute c attr then assign_field fs loc (A.mk (A.Attribute (o, attr)) o.loc) attr v
  else begin
    let ds = subclasses_with fs loc c attr in
    attr_checks := (!Syntax.Diag.file, loc, c, attr, ds) :: !attr_checks;
    match ds with
    | [ d ] -> (
      match find_field d attr with
      | Some fld ->
        if d.frozen then error loc "%s is frozen" d.cname;
        fs.narrowed <- drop_field attr fs.narrowed;
        let obj = mk (NarrowedAs (x, d, Some attr, Passed)) (TClass d) loc in
        let fty = member_ty d fld.fty in
        let value = expect_ty v.loc ~target:fty (check_expr fs ~expected:fty v) in
        [ mk_stmt (SetField (obj, d, fld, value)) loc ]
      | None -> error loc "setattr(x, %S) of a method is not supported" attr)
    | _ ->
      error loc "setattr(x, %S) where %d classes derive from %s with it is not supported yet: test isinstance() first" attr
        (List.length ds) c.cname
  end

(* A script class's new field may not hide a host class's property or method: the script would
   write a field of its own where CPython sets the host's attribute or raises AttributeError. *)
let no_host_shadow loc (c : cls) f =
  if held_by_exception c f then
    error loc "%s is an attribute that %s has from its built-in base, of the type it has there: assign it without an annotation" f c.cname;
  Option.iter (fun b ->
      error loc "%s.%s is an attribute of the built-in %s, which str() shows: a class below it cannot set it yet (give the field another name)" c.cname f b)
    (shown_by_exception c f);
  match find_method c f with
  | Some m when is_host_property m && host_setter m <> None ->
    error loc "%s is a property of the host class %s: a field of a subclass cannot hide it (assign it without an annotation)" f m.mcls.cname
  | Some m when is_host_property m ->
    error loc "%s is a read-only property of the host class %s: a field of a subclass cannot hide it" f m.mcls.cname
  | Some ({ mhost = Some _; _ } as m) ->
    error loc "%s is a method of the host class %s: a field of a subclass cannot hide it" f m.mcls.cname
  | Some m when is_user_property m && property_setter m <> None ->
    error loc "%s is a property of %s: a field cannot hide it (assign it without an annotation, which calls its setter)" f m.mcls.cname
  | Some m when is_user_property m ->
    error loc "%s is a read-only property of %s: a field cannot hide it (CPython: AttributeError: property '%s' of '%s' object has no setter)" f m.mcls.cname f c.cname
  | _ -> ()

(* x: T = v, and self.x: T = v in __init__ *)
let check_ann_assign fs loc (target : A.expr) (ann : A.hint) (value : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  let ty = ann_ty fs.menv ann in
  let written = written_ann ann in
  match (target.desc, value) with
  (* `x: T` alone: the variable's type; what assigns it comes later (a read before that is Defassign's error) *)
  | A.Name (n, _), None ->
    let var = declare_var fs loc n ty in
    if written then note_var ~ann var;
    []
  | _, None -> error loc "a declaration needs a value"
  | A.Name (n, _), Some v ->
    (* (a declaration narrows nothing, as in mypy: `x: int | None = 5` is an int | None) *)
    let hint = with_type ty (Wider_hints.of_hint !cur_mod ann) in
    let x = into ?hint written (fun () -> expect_ty v.loc ~target:ty (as_iterator ty (check_expr fs ~expected:ty v))) in
    let var = declare_var fs loc n ty in
    if written then note_var ~ann var;
    one (Assign (var, x))
  | A.Attribute (b, f), Some v when (not written || (dynamic_now () && ty = TAny)) && is_self fs b && held_by_exception (Option.get fs.self_cls) f ->
    (* (dynamic code's hint; the None before what sets it on some paths only, Dynamic.fields: nothing) *)
    if v.desc = A.Constant A.None_ && v.loc = target.loc then [] else assign_field fs loc target f v
  (* (dynamic code's hint again, of a name that is a property of the class or of one above: its setter) *)
  | A.Attribute (b, f), Some v when dynamic_now () && ty = TAny && is_self fs b && fs.in_init
                                    && (match find_method (Option.get fs.self_cls) f with Some m -> is_user_property m | None -> false) ->
    if v.desc = A.Constant A.None_ && v.loc = target.loc then [] else check_stmt fs { A.s = A.Assign ([ target ], v); sloc = loc }
  | A.Attribute (b, f), Some v when is_self fs b && fs.in_init ->
    let c = Option.get fs.self_cls in
    no_host_shadow loc c f;
    let x = into ?hint:(with_type ty (Wider_hints.of_hint !cur_mod ann)) written (fun () -> expect_ty v.loc ~target:ty (check_expr fs ~expected:ty v)) in
    (match find_field c f with
    | Some fld when !mono_init && List.memq fld (generic_of c).fields && equal_ty (member_ty c fld.fty) ty ->
      (* a combination of a constrained generic class's __init__: the class's field *)
      one (SetField (mk Self (TClass c) b.loc, c, fld, x))
    | Some fld when !Implicit.active && runs_on () && equal_ty (member_ty c fld.fty) ty ->
      one (SetField (mk Self (TClass c) b.loc, c, fld, x))   (* (another instance of the __init__) *)
    (* dynamic code's __init__ setting a field that its base's sets too *)
    | Some fld when dynamic_now () && ty = TAny ->
      one (SetField (mk Self (TClass c) b.loc, c, fld, if fld.fty = TAny then x else dyn_to v.loc ~target:(member_ty c fld.fty) x))
    | Some _ -> error loc "field %s is already declared" f
    | None ->
    if const_owner c f <> None then error loc "%s is a constant of the class %s: assigning it is not supported" f (Option.get (const_owner c f)).cname;
    let fld = { fname = f; fty = ty; fdefault = None; floc = target.loc; fopts = plain_fopts () } in
    let g = generic_of c in
    if written then note_field ~ann g.cmod fld;
    g.fields <- g.fields @ [ fld ];
    Implicit.note_field c fld;
    one (SetField (mk Self (TClass c) b.loc, c, fld, x)))
  | _ -> error loc "unsupported declaration"

(* What the name [n] of a class is: `cls` in a class method of a class that none derives from is that class *)
let only_class fs loc n =
  if not (class_name fs n) then global_of fs n
  else match (class_receiver fs loc).ty with TClass c when (generic_of c).subclasses = [] && not !Class_consts.open_ended -> Some (GClass c) | _ -> None

(* C.x as a target in dynamic code, x a class attribute of C's own body: its module variable. Of a base's CPython
   would give C one of its own *)
let dyn_class_target fs (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name (m, _); _ }, f) when dynamic_now () && (lookup_local fs m = None || class_name fs m) -> (
    match only_class fs t.loc m with
    | Some (GClass c) -> (
      match class_attr_owner fs c f with
      | Some _ when class_attr_owner fs c (Dynamic.special_attr f) <> None ->
        error t.loc "%s.%s, a special method given as a class attribute, set again is not supported yet" c.cname f
      | Some n when class_name fs m && n <> Dynamic.class_attr_global c.cname f -> None
      | Some n when n <> Dynamic.class_attr_global c.cname f ->
        error t.loc "%s.%s = ... would give %s an attribute of its own (%s is bound in a base class): not supported yet; bind it in the body of %s too" m f m f m
      | Some n -> (match Hashtbl.find_opt fs.menv.globals n with Some (GVar v) -> Some v | _ -> None)
      | None -> None)
    | _ -> None)
  | _ -> None

(* C.RED as a target in dynamic code, RED a member of the Enum C: the statements that raise CPython's
   AttributeError, [value] evaluated first *)
let enum_member_set fs loc (t : A.expr) (value : A.expr) =
  match t.desc with
  | A.Attribute (b, f) when dynamic_now () -> (
    match Option.bind (W.dotted_name b) (fun n -> if lookup_local fs n = None then global_of fs n else None) with
    | Some (GClass c) when List.mem_assoc f (Option.value (Dynamic.enum_members c) ~default:[]) ->
      let st s = { A.s; sloc = loc } in
      let text = A.mk (A.Constant (A.Str (Printf.sprintf "cannot reassign member '%s'" f))) loc in
      Some (List.concat_map (check_stmt fs) ((if a_runs_nothing value then [] else [ st (A.Expr value) ])
        @ [ st (A.Raise (Some (A.mk (A.Call (a_name "AttributeError" loc, [ text ], [])) loc), None)) ]))
    | _ -> None)
  | _ -> None

(* x op= v as an expression, <iadd>(x, v) *)
let inplace_call loc op (x : A.expr) (v : A.expr) =
  A.mk (A.Call (A.mk (A.Name (Dynamic.inplace_name (dyn_binop op), A.Made)) loc, [ x; v ], [])) loc

(* An expression of an augmented assignment's target, read twice (x[k] op= v reads and writes
   x[k]) and before [value]: itself where nothing that runs in between can give it another value (a
   constant, a local that only this function's statements assign), else a hidden variable and the
   statement that sets it first *)
let once fs value (e : A.expr) : A.expr * stmt list =
  let kept = match e.desc with
    | A.Constant _ -> true
    | A.Name (n, _) -> (
      (not (Dunders.assigns_name value))
      && match lookup_local fs n with
      | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
      (* (a function's own name: the function that has its attributes) *)
      | None -> (n = "self" && fs.self_cls <> None) || (match global_of fs n with Some (GFunc _) -> dynamic_now () | _ -> false))
    | _ -> false in
  if kept then (e, []) else
    let v = as_bound (check_any fs e) in
    let x = new_var (Hidden.aug_target e.loc) v.ty in
    Hashtbl.replace fs.vars x.vname x;
    (A.mk (A.Name (x.vname, A.Made)) e.loc, [ mk_stmt (Assign (x, v)) e.loc ])

(* `C.x` as a target, x a constant of C's own body: the variable of the module that holds it, as
   a name of the scope (as `global` makes one) *)
let class_attr_target fs (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name (n, _); _ }, f) when lookup_local fs n = None || class_name fs n -> (
    match only_class fs t.loc n with
    | Some (GClass c) when c.ckind = CKPlain && List.mem_assoc f c.moved && not (List.mem f c.finals) -> (
      (* the variable itself, not what a test narrowed it to *)
      let rec place (x : expr) = match x.e with
        | NotNone (y, _) | UnionGet (y, _) | NarrowedAs (y, _, _, _) | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> place y
        | e -> e in
      match place (constant_value fs t.loc c f) with
      | Local v ->   (* (of the module's top scope while its initialisation is checked) *)
        let h = List.assoc f c.moved in
        let h = if c.cmod = !cur_mod then h else h ^ "$" ^ c.cmod in
        Hashtbl.replace Syntax.Diag.shown_names h (c.cname ^ "." ^ f);
        Hashtbl.remove fs.local_names h;
        Hashtbl.replace fs.vars h v;
        Some { t with desc = A.Name (h, A.Made) }
      | _ -> None)
    | _ -> None)
  | _ -> None

(* The names the `:=`s of [es] bind *)
let bound_by (es : A.expr list) = List.concat_map W.walrus_in es

let mentions names (e : A.expr) = names <> [] && W.exists_expr (fun (x : A.expr) -> match x.desc with A.Name (n, _) -> List.mem n names | _ -> false) e

(* o[k] op= v where o's class has a __getitem__, and o.f op= v and o[k] op= v where the item's
   class has the operator's method: o and k evaluated once, first; the item into a local, changed
   in place where its type is (a list's +=, an __iadd__); then stored where it was. *)
let aug_by_item fs loc (target : A.expr) op (value : A.expr) =
  (* what [value] may assign another object to while it runs is held: anything but a constant, and
     a local that only this function's statements assign (kept as it is, for its narrowing) *)
  let kept (e : A.expr) =
    Dunders.is_constant e
    || (match e.desc with
        | A.Name ("self", _) when fs.self_cls <> None && lookup_local fs "self" = None -> true
        | A.Name (n, _) -> (
          (not (Dunders.assigns_name value))
          && match lookup_local fs n with
          | Some v -> v.vglobal = None && not (Hashtbl.mem fs.cells v.vname) && not (List.mem n fs.nonlocals)
          (* (a function's own name: the function that has its attributes) *)
          | None -> (match global_of fs n with Some (GFunc _) -> dynamic_now () | _ -> false))
        | _ -> false) in
  let once name (e : A.expr) = if kept e then ([], e) else (check_stmt fs (a_assign name e loc), a_name name e.loc) in
  let pre, target = match target.desc with
    | A.Subscript (b, k) ->
      let pre_b, b = once (Hidden.prop_object b.loc) b in
      let pre_k, k = match k.desc with
        (* (d[a, b] += x of a dict of dynamic code: its key is made as an Any, which a tuple in a variable could not become) *)
        | A.Tuple _ when mixed_now () && (match (check_expr_ fs b).ty with TDict _ -> false | _ -> true) ->
          let n = Hidden.item_key k.loc in
          (check_stmt fs { A.s = A.AnnAssign (a_name n loc, Dynamic.any_ann loc, Some k, true); sloc = loc }, a_name n k.loc)
        | _ -> once (Hidden.item_key k.loc) k in
      (pre_b @ pre_k, { target with desc = A.Subscript (b, k) })
    | A.Attribute (b, f) ->
      let pre, b = once (Hidden.prop_object b.loc) b in
      (pre, { target with desc = A.Attribute (b, f) })
    | _ -> ([], target) in
  let item = Hidden.aug_item target.loc in
  let get = check_stmt fs (a_assign item target loc) in
  let is_byte = match target.desc with A.Subscript (b, _) -> dynamic_now () && (check_expr_ fs b).ty = TByteArray | _ -> false in
  if is_byte then
    (* (what the operator gives, an Any, is stored as a byte) *)
    pre @ get @ check_stmt fs { A.s = A.Assign ([ target ], inplace_call loc op (a_name item target.loc) value); sloc = loc }
  else
  let change = check_stmt fs { A.s = A.AugAssign (a_name item target.loc, op, value); sloc = loc } in
  let set = check_stmt fs { A.s = A.Assign ([ target ], a_name item target.loc); sloc = loc } in
  pre @ get @ change @ set

(* c[k] checked as a value, for a statement that stores into it or deletes from it: a None as [c] raises [text] there *)
let stored_place text (t : expr) = match t.e with
  | Index (({ e = NotNone (x, Raises _); _ } as c), k) -> { t with e = Index ({ c with e = NotNone (x, Raises text) }, k) }
  | _ -> t

let assign_item_ fs loc (target : A.expr) (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TClass c -> is_typeddict c | _ -> false) ->
    (* d["k"] = v of a TypedDict: its field (a key not required is added, last, if missing) *)
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    let f, i = td_written c kx in
    let t = member_ty c f.fty in
    let x = into true (fun () -> expect_ty value.loc ~target:t (check_expr fs ~expected:t value)) in   (* (a TypedDict's are written) *)
    let obj = if td_required c f.fname then d
      else call_rt (td_fact ~level:Heap ~writes:true "snakehead::key_add") d.ty loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    one (SetField (obj, c, f, x))
  | A.Subscript (dv, kx) when Dunders.find (check_expr fs dv).ty "__setitem__" <> None ->
    (* o[k] = v: v first, then o, then k *)
    let d = check_expr fs dv in
    let c = match d.ty with TClass c -> c | _ -> assert false in
    let name = if Bytes_check.is_view d.ty && not (is_slice_object fs kx) then "_put" else "__setitem__" in
    one (ExprStmt (dunder fs loc d c name [ kx; value ] ~order:[ 2; 0; 1 ]))
  | A.Subscript (dv, _) when Dunders.find (check_expr fs dv).ty "__getitem__" <> None ->
    error loc "%s has no __setitem__ (CPython raises TypeError)" (ty_name (check_expr fs dv).ty)
  | A.Subscript (dv, kx) when (match (check_expr fs dv).ty with TList _ | TByteArray -> is_slice_object fs kx | _ -> false) ->
    (* xs[k] = v of a slice object k: v first. A step of 1 replaces the part by any number of items *)
    let l = check_expr fs dv in
    let x = check_expr fs ~expected:l.ty value in
    let v = new_var (Hidden.stored value.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    let pre, part = sliced_by fs loc l kx in
    let st s = { A.s; sloc = loc } in
    let to_ (t : A.expr) = st (A.Assign ([ t ], a_name v.vname value.loc)) in
    (match part.desc with
     | A.Subscript (whole, ({ desc = A.Slice (lo, hi, Some by); _ } as sl)) ->
       let plain = { part with desc = A.Subscript (whole, { sl with desc = A.Slice (lo, hi, None) }) } in
       (first :: pre) @ check_stmt fs (st (A.If (a_cmp by A.Eq (a_int 1 loc) loc, [ to_ plain ], [ to_ part ])))
     | _ -> assert false)
  | _ ->
  let t = stored_place no_item_assignment (check_expr_ fs target) in
  match t.e with
  | Call (Builtin { bk = Dyn "getitem"; _ }, [ v; k ], _) ->
    (* v[k] = x of an Any v: x first, then v, then k *)
    let x = as_bound (check_any fs value) in
    note_late_items v (`Under (bound_ty k, bound_ty x));
    one (ExprStmt (dyn_ordered "setitem" TNone loc [ v; k; x ] [ 2; 0; 1 ]))
  | Index (l, i) when (match l.ty with TDict _ -> true | _ -> false) ->
    (* a new key is kept: a fixed-width one asks for int(x) (check_subscript reads it) *)
    let x, i = into_elements l (fun () ->
        let i = match l.ty with TDict (k, _) -> expect_ty i.loc ~target:k i | _ -> i in
        let x = check_expr fs ~expected:t.ty value in
        (expect_ty value.loc ~target:t.ty x, i)) in
    (* d[k] = v: v first, then d, then k *)
    one (ExprStmt (call_builtin_ DictSet TNone loc [ l; i; x ] [ 2; 0; 1 ]))
  | _ when Cdata_check.is_place t -> Cdata_check.store (fun ?expected a -> check_expr fs ?expected a) loc t value
  | Index ({ ty = TStr; _ }, _) -> error loc "str is immutable"
  | Index ({ ty = TBytes; _ }, _) -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
  | Index ({ ty = TTupleOf _; _ }, _) -> error loc "a tuple cannot be changed"
  | Index (({ ty = TArray elt; _ } as l), i) ->
    one (SetIndex (l, i, Array_check.value (fun ?expected a -> check_expr fs ?expected a) elt value))
  | Index (({ ty = TByteArray; _ } as l), i) when dynamic_now () && dyn_any [ as_bound (check_expr fs value) ] ->
    (* an Any stored as a byte: its int, once the index is one *)
    let x = as_bound (check_expr fs value) in
    let k = match target.desc with A.Subscript (_, k) -> as_bound (check_any fs k) | _ -> i in
    if k.ty = TAny then one (ExprStmt (dyn_ordered "setitem" TNone loc [ l; k; x ] [ 2; 0; 1 ]))   (* (its index is one before its value is a byte) *)
    else one (SetIndex (l, i, any_as_byte fs x))
  | Index (l, i) ->
    let x = into_elements l (fun () -> expect_ty value.loc ~target:t.ty (check_expr fs ~expected:t.ty value)) in
    one (SetIndex (l, i, x))
  | _ -> error loc "unsupported assignment target"

let into_place fs loc (value : A.expr) store (pre, (place : A.expr)) =
  if is_quiet fs value then pre @ store fs loc place value
  else
    (* (the value is evaluated first, for the items' type) *)
    let item = match (match place.desc with A.Subscript (c, _) -> (check_expr fs c).ty | _ -> TNone) with
      | TList _ as xs when (match place.desc with A.Subscript (_, { desc = A.Slice _; _ }) -> true | _ -> false) -> if list_display value then Some xs else None
      | TList t -> Some t
      | TDict (_, t) -> Some t
      | _ -> None in
    let v, first = hold_none fs loc "value" place.loc (as_bound (check_expr fs ?expected:item value)) in
    (first :: pre) @ store fs loc place (a_name v.vname value.loc)

(* What `c[k]` is of a [c] that is a `T | None` of dynamic code, in a statement that stores into it, deletes from it or
   changes it: the container held as a T, None raising [text] once the index is evaluated: the statements, and the
   place. None for another target *)
let none_place fs loc (target : A.expr) text =
  match target.desc with
  | A.Subscript (c, k) ->
    Option.bind (none_probe fs c) @@ fun x -> begin
      let hold what (x : expr) = let (v : var), s = hold_none fs loc what target.loc x in (v, s) in
      let settled (x : expr) before k =
        let v, s = hold "held" (settle (Raises text) x) in
        Some (before @ [ s ], { target with desc = A.Subscript (a_name v.vname c.loc, k) }) in
      if is_quiet fs k then settled x [] k
      else
        let v, s = hold "of" x in
        let more, k = held_index fs loc k in
        settled (mk (Local v) x.ty c.loc) (s :: more) k
    end
  | _ -> None

let into_none_place fs loc (target : A.expr) (value : A.expr) store =
  none_or_plain (fun () -> Option.map (into_place fs loc value store) (none_place fs loc target no_item_assignment))
    (fun () -> store fs loc target value)

(* d[k] = v, xs[i] = v *)
let assign_item fs loc (target : A.expr) (value : A.expr) = into_none_place fs loc target value assign_item_

(* Whether [value] is of a type that typed code stores into a slice of a bytearray; what else CPython takes, or
   refuses, is known when it runs *)
let bytes_source fs (value : A.expr) =
  match (check_expr fs value).ty with
  | exception Syntax.Diag.Error _ -> Anys.suspect := None; true
  | t -> Bytes_check.is_byte_seq t || Bytes_check.is_view t || not (dyn_boxable [ mk None_ t value.loc ])

(* xs[a:b] = ys, xs[a:b:c] = ys *)
let assign_slice fs loc (v : A.expr) (lo : A.expr option) (hi : A.expr option) (st : A.expr option) (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  (* xs[a:b] = ys, xs[a:b:c] = ys: ys first, then xs and the bounds, as CPython evaluates them *)
  let l = sliced_by_any fs loc (check_expr fs v) [ lo; hi; st ] in
  let l = if l.ty = TByteArray && dynamic_now () && not (bytes_source fs value) then to_any loc l else l in
  (* (a value of Anys goes into a typed list by reference, each tested as it is stored) *)
  let l = match l.ty with
    | TList t when dynamic_now () && t <> TAny && dyn_boxable [ l ] ->
      (match into_elements l (fun () -> expect_ty value.loc ~target:l.ty (check_expr fs ~expected:l.ty value)) with
       | { e = Call (Builtin { bk = DynTo _; _ }, _, _); _ } -> to_any loc l
       | _ -> l
       | exception Syntax.Diag.Error _ -> Anys.suspect := None; to_any loc l)
    | _ -> l in
  match l.ty with
  | TAny when dynamic_now () ->
    let x = as_bound (check_any fs value) in
    let args = (l :: dyn_slice_bounds fs loc lo hi st) @ [ x ] in
    one (ExprStmt (match slice_maker fs loc [ "__setitem__" ] with
        | Some k -> dyn_ordered "builtin:setslice" TAny loc (args @ [ k ]) [ 4; 0; 1; 2; 3; 5 ]
        | None -> dyn_ordered "setslice" TNone loc args [ 4; 0; 1; 2; 3 ]))
  | TList _ ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let x = into_elements l (fun () -> expect_ty value.loc ~target:l.ty (check_expr fs ~expected:l.ty value)) in
    let args = [ l; lo; hi ] @ Option.to_list st @ [ x ] in
    let n = List.length args in
    one (ExprStmt (call_rt_ (method_fact ~allocates:(Some "replaces part of a list, which can allocate") ~writes:true ~fails:true "set_slice") TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)))
  | TByteArray ->
    let lo = slice_bound fs lo and hi = slice_bound fs hi in
    let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
    let x = Bytes_check.byte_like (fun ?expected a -> check_expr fs ?expected a) "assigning to a slice of a bytearray" value in
    let args = [ l; lo; hi ] @ Option.to_list st @ [ x ] in
    let n = List.length args in
    one (ExprStmt (call_rt_ (method_fact ~allocates:(Some "replaces part of a bytearray, which can allocate") ~writes:true ~fails:true "set_slice") TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)))
  | TArray _ -> one (ExprStmt (Array_check.set_slice (fun ?expected a -> check_expr fs ?expected a) loc l (array_bounds fs lo hi st) value))
  | TStr -> error loc "str is immutable"
  | TBytes -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
  | t when Cdata_check.is_cdata t ->
    one (ExprStmt (Cdata_check.store_slice (fun ?expected a -> check_expr fs ?expected a) loc l lo hi st value))
  | TClass c when Bytes_check.is_view l.ty ->
    one (ExprStmt (dunder fs loc l c "_put_part" (view_bounds lo hi st loc @ [ value ]) ~order:[ 3; 0; 1; 2 ]))
  | TClass c when Dunders.find l.ty "__setitem__" <> None ->
    one (ExprStmt (dunder fs loc l c "__setitem__" [ A.mk (A.Slice (lo, hi, st)) loc; value ] ~order:[ 2; 0; 1 ]))
  | t -> error loc "assigning to a slice of a %s is not supported" (ty_name t)

(* One target of an unpacking, given its part [x] of the value. *)
let assign_part fs loc (n : A.expr) (x : A.expr) =
  match n.desc with
  | A.Name (nm, _) when fs.comp_state <> None ->
    (* a comprehension's target: its own scope (declare_var), as the plain names' are,
       never the enclosing function's local of that name *)
    let x = unwiden (check_expr fs x) in
    let v = declare_var fs n.loc nm x.ty in
    [ mk_stmt (Assign (v, x)) loc ]
  | _ ->
    (* (`first, last = None, None`: the type that they are given later) *)
    (match n.desc with
     | A.Name (nm, _) when lookup_local fs nm = None && Hashtbl.mem fs.local_names nm -> Option.iter (fun t -> ignore (declare_var fs n.loc nm t)) (target_class n)
     | _ -> ());
    check_stmt fs { A.s = A.Assign ([ n ], x); sloc = loc }

(* a, *rest, z = v: v in a hidden name (a list as it is, another iterable as the list of its
   items, as CPython takes them all), its length tested, then each target's part of it: an item,
   and for the starred one the list of the items left. A tuple's items are known when compiling.
   The parts go straight to targets that are all names; else into hidden names first, since a
   store to a field or an item may change the list. *)
let assign_starred fs loc (names : A.expr list) (value : A.expr) =
  let star (n : A.expr) = match n.desc with A.Starred _ -> true | _ -> false in
  let targets = List.map (fun (n : A.expr) -> match n.desc with A.Starred x -> x | _ -> n) names in
  let count = List.length names - 1 in   (* the values the other targets need *)
  let before = Option.get (List.find_index star names) in
  (match List.filter star names with _ :: s :: _ -> error s.loc "multiple starred expressions in assignment" | _ -> ());
  let whole = Hidden.unpacked_whole (List.hd names).loc in
  Hashtbl.replace fs.local_names whole ();
  let v = a_name whole value.loc in
  let set x = check_stmt fs { A.s = A.Assign ([ v ], x); sloc = loc } in
  let as_list (x : A.expr) =   (* (not list(): that asks an object for its length) *)
    if iterator_arg fs x then as_list_arg fs x else a_call (Hidden.builtin "list") [ x ] x.loc in
  let ty () = match lookup_local fs whole with
    | Some v -> v.vty
    | None -> error value.loc "%s" Anys.cascade in   (* (the value's own error is told, and names an Any) *)
  let first = match value.desc with
    | A.Call ({ desc = A.Name ("range", _); _ }, _, _) when builtin_name fs "range" -> set (as_list value)
    | _ -> set value in
  let int_at k (l : A.loc) = if k >= 0 then a_int k l else A.mk (A.UnaryOp (A.USub, a_int (-k) l)) l in
  let item v k (l : A.loc) = A.mk (A.Subscript (v, int_at k l)) l in
  let of_list v =
    let l = value.loc in
    let len = a_call (Hidden.builtin "len") [ v ] l in
    let short =
      if count = 0 then []
      else
        let text = [ A.mk (A.Constant (A.Str (Printf.sprintf "not enough values to unpack (expected at least %d, got " count))) l;
                     A.mk (A.FormattedValue (len, -1, None)) l; A.mk (A.Constant (A.Str ")")) l ] in
        let raise_ = { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ A.mk (A.JoinedStr text) l ] l), None); sloc = loc } in
        check_stmt fs (a_if (a_cmp len A.Lt (a_int count l) l) [ raise_ ] [] loc) in
    let after k = k - (count + 1) in   (* a target after the star: its item from the end *)
    let part k (n : A.expr) =
      if k < before then item v k n.loc
      else if k > before then item v (after k) n.loc
      else
        let stop = if before = count then None else Some (int_at (after before + 1) n.loc) in
        let start = if before = 0 then None else Some (a_int before n.loc) in
        A.mk (A.Subscript (v, A.mk (A.Slice (start, stop, None)) n.loc)) n.loc in
    (short, part) in
  let checks, part = match ty () with
    | TClass c when is_namedtuple c || is_frame_summary c ->
      error value.loc "starred unpacking of a %s is not supported yet: name its fields" c.cname
    | TTuple ts ->
      let n = List.length ts in
      if n < count then error loc "not enough values to unpack (expected at least %d, got %d)" count n;
      ([], fun k (t : A.expr) ->
          if k < before then item v k t.loc
          else if k > before then item v (n - (count + 1) + k) t.loc
          else A.mk (A.List (List.init (n - count) (fun j -> item v (before + j) t.loc))) t.loc)
    | TList _ -> of_list v
    | TStr when not (dynamic_now ()) -> error value.loc "unpacking a str is rejected by mypy --strict (str-unpack): unpack list(s)"
    (* (dynamic code raises CPython's TypeError, below, and not list()'s) *)
    | (TInt | TFloat | TBool) as t when not (dynamic_now ()) -> error value.loc "unpacking a %s, which has no items" (ty_name t)
    | TAny | TStr | TInt | TFloat | TBool | TUnion _ when dynamic_now () && dyn_boxable [ check_expr fs v ] ->
      (* CPython's errors at run time; a tuple of the items, the starred one's a list *)
      let x = dyn (Printf.sprintf "unpack:%d*%d" before (count - before)) (TTuple (List.map (fun _ -> TAny) names)) loc
          [ to_any value.loc (check_expr fs v) ] in
      let parts = Hidden.unpacked_parts (List.hd names).loc in
      Hashtbl.replace fs.local_names parts ();
      let var, x = assign_var fs loc parts x in
      ([ mk_stmt (Assign (var, x)) loc ], fun k (t : A.expr) -> A.mk (A.Subscript (a_name parts value.loc, a_int k t.loc)) t.loc)
    | _ ->
      let items = Hidden.unpacked_parts (List.hd names).loc in
      Hashtbl.replace fs.local_names items ();
      let made = check_stmt fs { A.s = A.Assign ([ a_name items value.loc ], as_list v); sloc = loc } in
      let checks, part = of_list (a_name items value.loc) in
      (made @ checks, part) in
  let parts = List.mapi (fun k t -> (t, part k t)) targets in
  let all_names = List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) targets in
  first @ checks
  @ if all_names then List.concat_map (fun (t, x) -> assign_part fs loc t x) parts
  else begin
    let held = List.mapi (fun k ((t : A.expr), x) -> (Hidden.unpacked t.loc k, t, x)) parts in
    List.iter (fun (h, _, _) -> Hashtbl.replace fs.local_names h ()) held;
    let holds = List.concat_map (fun (h, (t : A.expr), x) -> check_stmt fs { A.s = A.Assign ([ a_name h t.loc ], x); sloc = loc }) held in
    holds @ List.concat_map (fun (h, (t : A.expr), _) -> assign_part fs loc t (a_name h t.loc)) held
  end

(* a, b = v of a value whose length is known only when the program runs (a list, s.split("x"),
   range(3)): its items in hidden names, counted before the first name is assigned, with CPython's
   ValueErrors. A list, a tuple[T, ...] and a dict tell their length; of any other iterable one item
   more than the names is taken, as CPython takes it. *)
let unpack_counted fs loc (names : A.expr list) (l : A.loc) value =
  let count = List.length names in
  let whole = Hidden.unpacked_whole (List.hd names).loc and items = Hidden.unpacked_parts (List.hd names).loc in
  let str s = A.mk (A.Constant (A.Str s)) l in
  let hold name (x : expr) =
    Hashtbl.replace fs.local_names name ();
    let v = declare_var fs l name x.ty in
    mk_stmt (Assign (v, x)) loc in
  let len n = a_call (Hidden.builtin "len") [ a_name n l ] l in
  let fault test text =
    check_stmt fs (a_if test [ { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ text ] l), None); sloc = loc } ] [] loc) in
  let got what n = A.mk (A.JoinedStr [ str (Printf.sprintf "%s values to unpack (expected %d, got " what count); A.mk (A.FormattedValue (len n, -1, None)) l; str ")" ]) l in
  let short n = fault (a_cmp (len n) A.Lt (a_int count l) l) (got "not enough" n) in
  let long n told = fault (a_cmp (len n) A.Gt (a_int count l) l) (if told then got "too many" n else str (Printf.sprintf "too many values to unpack (expected %d)" count)) in
  (* the first items of an iterable, by a loop that ends one past the names *)
  let taken (it : A.expr) elt =
    let one = Hidden.part "item" l in
    let made = hold items (mk (ListLit []) (TList elt) l) in
    let append = { A.s = A.Expr (A.mk (A.Call (A.mk (A.Attribute (a_name items l, "append")) l, [ a_name one l ], [])) l); sloc = loc } in
    let enough = a_if (a_cmp (len items) A.Gt (a_int count l) l) [ { A.s = A.Break; sloc = loc } ] [] loc in
    let loop = check_stmt fs { A.s = A.For (a_name one l, it, [ append; enough ], []); sloc = loc } in
    let s = short items in
    let t = long items false in
    ((made :: loop) @ s @ t, items) in
  let first, from =
    match value with
    | `Range it -> taken it TInt
    | `Value (x : expr) -> (
      let held = hold whole x in
      match x.ty with
      | TList _ | TTupleOf _ -> let s = short whole in let t = long whole true in ((held :: s) @ t, whole)
      | TDict (k, _) ->
        let s = short whole in
        let t = long whole true in
        let taken, from = taken (a_name whole l) k in
        ((held :: s) @ t @ taken, from)
      | t ->
        let elt = match t with
          | TDictView (w, k, v) -> dview_elt w k v
          | TSet t | TFrozenSet t | TIter t | TGen (t, _, _) -> t
          | _ -> assert false in
        let taken, from = taken (a_name whole l) elt in
        (held :: taken, from)) in
  let parts = List.concat (List.mapi (fun k (n : A.expr) -> assign_part fs loc n (A.mk (A.Subscript (a_name from l, a_int k n.loc)) n.loc)) names) in
  first @ parts

let assign_unpack_names fs loc (names : A.expr list) (value : A.expr) =
  (* a, _, _, b = v: a name's last value stays, the others go to hidden names *)
  let names = List.mapi (fun i (n : A.expr) ->
      match n.desc with
      | A.Name (x, _) when List.exists (fun (m : A.expr) -> A.is_name x m) (List.filteri (fun j _ -> j > i) names) -> a_name (Hidden.unpacked n.loc i) n.loc
      | _ -> n) names in
  let one s = [ mk_stmt s loc ] in
  match value.desc with
  | A.Call ({ desc = A.Name ("range", _); _ }, _, _) when builtin_name fs "range" && not (dynamic_now ()) -> unpack_counted fs loc names value.loc (`Range value)
  | _ ->
  let x = settle (Raises "cannot unpack non-iterable NoneType object") (check_expr fs value) in
  (* a, b = v of dynamic code: v's values as a tuple of Anys, counted when it runs *)
  let fits (n : A.expr) t = match n.desc with
    | A.Name (n, _) -> (match lookup_local fs n with Some v -> equal_ty v.vty t | None -> true)
    | _ -> false in
  let typed_fit = match x.ty with
    | TTuple ts -> List.length ts = List.length names && (not (dynamic_now ()) || List.for_all2 fits names ts)
    | TClass c -> is_namedtuple c
    (* (a list or a tuple of one type keeps it: its items are read one by one, below) *)
    | TList t | TTupleOf t when t <> TAny && mixed_now () ->
      List.for_all (fun (n : A.expr) -> fits n t || match n.desc with
        | A.Name (n, _) -> (match lookup_local fs n with Some v -> v.vty = TAny && not (copied t) | None -> true)
        | _ -> false) names
    | _ -> false in
  let x = if dynamic_now () && not typed_fit && (x.ty = TAny || dyn_boxable [ x ]) then
      let n = List.length names in
      dyn (Printf.sprintf "unpack:%d" n) (TTuple (List.init n (fun _ -> TAny))) loc [ x ]
    else x in
  no_any x "unpacking it";
  let x = match x.ty with
    | TClass c when is_namedtuple c -> as_tuple x   (* a, b = point *)
    (* done, not_done = wait(futures) *)
    | TClass c when (generic_of c).cname = "DoneAndNotDoneFutures" && Hashtbl.find_opt mod_pynames c.cmod = Some "concurrent.futures._base" ->
      let m = Option.get (find_method c "_pair") in
      mk (Call (Method m, [ x ], [ 0 ])) (member_ty c m.msig.ret) loc
    | _ -> x in
  match x.ty with
  | TTuple ts when List.length ts = List.length names ->
    let ns = List.filter_map (fun (n : A.expr) -> match n.desc with A.Name (n', _) -> Some n' | _ -> None) names in
    if List.length (List.sort_uniq compare ns) <> List.length ns then error loc "a name assigned twice in one unpacking is not supported";
    (* a value of another type than its name's (a, b = b, a where a is int | None and b an int): in
       a hidden name first, then assigned as a statement of its own is *)
    let differs (n : A.expr) t = match n.desc with
      | A.Name (n', _) when fs.comp_state = None -> (
        match lookup_local fs n' with Some v -> not (equal_ty v.vty t) | None -> false)
      | _ -> false in
    let held = List.mapi (fun k ((n : A.expr), t) -> if differs n t then Some (Hidden.unpacked n.loc k) else None) (List.combine names ts) in
    let vars =
      List.mapi (fun k (((n : A.expr), t), held) ->
          let v = match (n.desc, held) with
            | _, Some h -> Hashtbl.replace fs.local_names h (); declare_var fs n.loc h t
            | A.Name (n', _), None -> declare_var fs n.loc n' t
            | _ -> error n.loc "only names are supported when unpacking" in
          note_temp v (match x.e with TupleLit xs when List.length xs = List.length names -> List.nth xs k | _ -> x);
          v) (List.combine (List.combine names ts) held)
    in
    let unpack = one (Unpack (vars, x)) in   (* (made first: ids go up in the order statements run) *)
    unpack @ List.concat (List.map2 (fun (n : A.expr) -> Option.fold ~none:[] ~some:(fun h -> assign_part fs loc n (a_name h n.loc))) names held)
  | TClass _ when Dunders.host_container x.ty <> None ->
    (* a host container: its length, then its items, all read before the first name is assigned *)
    let _, len, at = Option.get (Dunders.host_container x.ty) in
    let l = value.loc and count = List.length names in
    let hold name (v : expr) =
      Hashtbl.replace fs.local_names name ();
      let var = declare_var fs l name v.ty in
      (mk_stmt (Assign (var, v)) loc, mk (Local var) v.ty l) in
    let first, o = hold (Hidden.host_container l) x in
    let size = Hidden.host_index l in
    let second, _ = hold size (mk (Call (Method len, [ o ], [ 0 ])) TInt l) in
    let fault op text =
      check_stmt fs (a_if (a_cmp (a_name size l) op (a_int count l) l)
                       [ { A.s = A.Raise (Some (a_call (Hidden.builtin "ValueError") [ text ] l), None); sloc = loc } ] [] loc) in
    let str s = A.mk (A.Constant (A.Str s)) l in
    let short = fault A.Lt (A.mk (A.JoinedStr [ str (Printf.sprintf "not enough values to unpack (expected %d, got " count);
                                                A.mk (A.FormattedValue (a_name size l, -1, None)) l; str ")" ]) l) in
    let long = fault A.Gt (str (Printf.sprintf "too many values to unpack (expected %d)" count)) in
    let items = List.mapi (fun k (n : A.expr) ->
        let s, _ = hold (Hidden.unpacked n.loc k) (mk (Call (Method at, [ o; mk (Int (Int64.of_int k)) TInt l ], [ 0; 1 ])) at.msig.ret l) in s) names in
    let parts = List.concat (List.mapi (fun k (n : A.expr) -> assign_part fs loc n (a_name (Hidden.unpacked n.loc k) n.loc)) names) in
    (first :: second :: short) @ long @ items @ parts
  | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TIter _ | TGen _ -> unpack_counted fs loc names value.loc (`Value x)
  | TClass c when is_frame_summary c -> traceback_not_yet ~hint:"read its attributes" loc "unpacking a FrameSummary"
  | _ -> error loc "unpacking needs a tuple of %d values" (List.length names)

(* a, b = t: a tuple unpacked into names; into other targets through hidden names *)
let assign_unpack fs loc (names : A.expr list) (value : A.expr) =
  let is_name (n : A.expr) = match n.desc with A.Name _ -> true | _ -> false in
  match List.find_opt (fun (n : A.expr) -> match n.desc with A.Starred _ -> true | _ -> false) names with
  | Some _ -> assign_starred fs loc names value
  | None when List.for_all is_name names -> assign_unpack_names fs loc names value
  | None ->
    (* self.x, self.y = v; xs[i], xs[j] = xs[j], xs[i]; a, (b, c) = v: as CPython does it, v
       first (unpacked into hidden names), then each target from left to right, its own
       operands (an object, an index) evaluated when it is assigned *)
    (* (named from each target's place: a nested tuple's own targets get other names) *)
    let tmps = List.mapi (fun k (n : A.expr) -> (Hidden.unpacked n.loc k, n)) names in
    List.iter (fun (t, _) -> Hashtbl.replace fs.local_names t ()) tmps;
    let unpack = { A.s = A.Assign ([ A.mk (A.Tuple (List.map (fun (t, (n : A.expr)) -> a_name t n.loc) tmps)) loc ], value); sloc = loc } in
    let first = check_stmt fs unpack in
    first @ List.concat_map (fun (t, (n : A.expr)) -> assign_part fs loc n (a_name t n.loc)) tmps

(* A property a script may assign: one with a setter (a host class's, by its stub) *)
let settable_host_property (c : cls) f =
  match find_method c f with Some m -> is_property m && property_setter m <> None | None -> false

let check_assign fs loc (target : A.expr) (value : A.expr) =
  let target = Option.value (class_attr_target fs target) ~default:target in
  match enum_member_set fs loc target value with
  | Some raised -> raised
  | None ->
  match dyn_class_target fs target with
  | Some v -> [ mk_stmt (Assign (v, to_any loc (as_bound (check_any fs value)))) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  let partial = match target.desc with
    | A.Name (n, _) when lookup_local fs n = None && fs.comp_state = None ->
      let inst = match Implicit.current () with Some i -> i.key | None -> "" in
      let key = local_key loc n in
      if !Implicit.active && empty_container value then begin
        Hashtbl.replace Implicit.partial_names (inst, n) key;
        if (match !top_scope with Some t -> t == fs | None -> false) then Hashtbl.replace Implicit.top_names (!cur_mod, n) key
      end;
      (match partial_value fs value ~key ~stmt:loc ~target:n with
       | Some x -> Some (n, x)
       | None -> (
         match value.desc with
         | A.Lambda _ when !Implicit.active ->
           (* a lambda bound to a name: its type, once its calls give it, is the name's hint *)
           let x = check_expr fs value in
           Implicit.hints := (!cur_mod, loc, n, x.ty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
           Some (n, x)
         | _ -> Option.map (fun x -> (n, x)) (mixed_literal fs value ~stmt:loc ~target:n)))
    | _ -> None in
  match partial with
  | Some (n, x) -> let v = declare_var fs loc n x.ty in one (Assign (v, x))
  | None ->
  match target.desc with
  | A.Name (n, _) when Hashtbl.mem Class_consts.constant_of n && lookup_local fs n = None && inherited_constant fs n <> None ->
    (* a class's constant that a base has too: of the base's type, or part of it *)
    let base, t = Option.get (inherited_constant fs n) in
    let x = check_expr fs ~expected:t value in
    let x = if x.ty = TNone then expect_ty value.loc ~target:t x else x in
    check_constant_type value.loc x.ty base t;
    let var, x = assign_var fs loc n x in
    one (Assign (var, x))
  | A.Name (n, _) ->
    let known = lookup_local fs n and empties = !Implicit.empties in
    let x = into ?hint:(Option.bind known (fun (v : var) -> var_hint v v.vty)) (match known with Some v -> hinted_var v | None -> false) (fun () ->
        check_expr fs ?expected:(Option.map (fun (v : var) -> v.vty) known) value) in
    if known = None && fs.comp_state = None then hint_empties empties ~value loc ~target:n x.ty;
    note_holder empties value x ((match Implicit.current () with Some i -> i.key | None -> ""), n);
    let var, x = assign_var fs loc n x in
    note_temp var x;
    one (Assign (var, x))
  | A.Attribute (b, f) when is_self fs b && fs.in_init && find_field (Option.get fs.self_cls) f = None
                            && const_owner (Option.get fs.self_cls) f = None
                            && not (settable_host_property (Option.get fs.self_cls) f || held_by_exception (Option.get fs.self_cls) f) ->
    let c = Option.get fs.self_cls in
    no_host_shadow loc c f;
    let key = "field@" ^ (generic_of c).cmod ^ "." ^ c.cname ^ "." ^ f in
    (* (self.xs = None, and self.xs = [] in another method: that list, or None) *)
    let filled = if value.desc <> A.Constant A.None_ || not !Implicit.active then None else
        let rec stored (s : A.stmt) = match s.s with
          | A.Assign ([ { desc = A.Attribute ({ desc = A.Name ("self", _); _ }, g); _ } ], v) when g = f && empty_container v -> Some v
          | A.FunctionDef _ | A.ClassDef _ -> None
          | _ -> List.find_map (List.find_map stored) (W.blocks s) in
        List.find_map (fun (m : meth) -> List.find_map stored m.mast.body) c.methods in
    let empties = !Implicit.empties in
    let x = match partial_value ~none_first:(filled <> None) fs (Option.value filled ~default:value) ~key ~stmt:loc ~target:("self." ^ f) with
      | Some x -> x
      | None ->
        let x = unwiden (check_expr fs value) in
        hint_empties empties ~value loc ~target:("self." ^ f) x.ty;
        note_holder empties value x (key, ""); x in
    (* the join of what the implicit __init__'s instances assign (mypy's join: T | None, the
       nearest common base), recorded by a later instance *)
    let x = match Implicit.find_partial (key ^ "#join") with
      | Some text -> let t = parse_ty ~at:value.loc fs.menv text in { (expect_ty value.loc ~target:t (callable_wanted fs ~expected:t x)) with ty = t }
      | None -> x in
    if x.ty = TNone then error loc "the type of self.%s is unknown: annotate it (self.%s: T | None = None)" f f;
    let fld = { fname = f; fty = x.ty; fdefault = None; floc = target.loc; fopts = plain_fopts () } in
    (* the class's own record (find_field reads it), also from a combination's instance *)
    let g = generic_of c in
    g.fields <- g.fields @ [ fld ];
    if !Implicit.active && g.tparams <> [] && not (List.exists (fun (k, n, _) -> k == g && n = f) !generic_field_sites) then
      generic_field_sites := (g, f, loc) :: !generic_field_sites;
    Implicit.note_field c fld;
    one (SetField (mk Self (TClass c) b.loc, c, fld, x))
  | A.Attribute (b, f) when !Implicit.active && is_self fs b && fs.in_init
                            && (generic_of (Option.get fs.self_cls)).tparams = []
                            && (match find_field (Option.get fs.self_cls) f with
                                | Some _ when nones value -> false   (* ([None] * n: a list as the field's type says, assign_field) *)
                                | Some fld ->
                                  let x = unwiden (check_expr fs value) in
                                  not (Implicit.mentions_placeholder fld.fty || Implicit.mentions_placeholder x.ty)
                                  (* (an Any given to a field with a hint is looked at where it is stored, as anywhere else) *)
                                  && not (x.ty = TAny && dynamic_now () && hinted_field (Option.get fs.self_cls) fld)
                                  && fld.fty <> TAny && not (assignable ~target:fld.fty x.ty)
                                  && not (member_of_union ~target:fld.fty x.ty)
                                  && not (equal_ty (callable_wanted fs ~expected:fld.fty x).ty fld.fty)
                                | None -> false) ->
    (* an implicit __init__'s second instance that assigns another type: the field is their join
       (T | None, a common base class), else the class would be generic *)
    let c = Option.get fs.self_cls in
    let fld = Option.get (find_field c f) in
    let t = (unwiden (check_expr fs value)).ty in
    (match Implicit.join fld.fty t with
     | Some j when not (equal_ty j fld.fty) ->
       (* (for the class that has the field, which is where the next run reads it; what is recorded already helped nothing) *)
       let owner = Option.value (field_owner c f) ~default:(generic_of c) in
       let key = "field@" ^ owner.cmod ^ "." ^ owner.cname ^ "." ^ f ^ "#join" in
       if Implicit.find_partial key <> Some (ty_name j) then begin
         Implicit.set_partial key (ty_name j);
         (* (the join put in place, and who read the field checked again) *)
         if not !Implicit.local || Implicit.mentions_placeholder j then raise Implicit.Restart;
         let g = generic_of owner in
         g.fields <- List.map (fun (x : field) -> if x == fld then { x with fty = j } else x) g.fields;
         Implicit.changed ~also:[ Implicit.field_key fld ] key
       end
     | _ -> ());
    let classy = function TClass k | TOptional (TClass k) -> not k.cbuiltin | _ -> false in
    if classy t && classy fld.fty then
      error loc "field %s of %s gets %s here, and %s from another call: their classes have no common base but object, which mypy would join them to and Snakehead does not infer (a compile-time difference); add a hint, e.g. `self.%s: %s | %s = ...`"
        f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t);
    error loc "field %s of %s gets %s here, and %s from another call: Snakehead infers one type for a field, and these have no join (a common base class or T | None); add a hint, e.g. `self.%s: %s | %s = ...`"
      f c.cname (ty_name t) (ty_name fld.fty) f (ty_name fld.fty) (ty_name t)
  | A.Attribute (_, f) -> assign_field fs loc target f value
  | A.Subscript (_, { desc = A.Slice _; _ }) ->
    into_none_place fs loc target value (fun fs loc (target : A.expr) value -> match target.desc with
        | A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }) -> assign_slice fs loc v lo hi st value
        | _ -> assert false)
  | A.Subscript _ -> assign_item fs loc target value
  | A.Tuple names | A.List names -> assign_unpack fs loc names value
  | _ -> error loc "unsupported assignment target"

(* p[i] op= v of a cdata: p[i] = p[i] op v, p and i each evaluated once, first (a variable is held
   too where v is more than a name or a constant, which could assign it) *)
let cdata_aug_assign fs loc (target : A.expr) op (value : A.expr) =
  let held name (e : A.expr) =
    match e.desc with
    | A.Constant _ -> (e, [])
    | (A.Name _ | A.Subscript ({ desc = A.Name _; _ }, { desc = A.Name _ | A.Constant _; _ }))
      when (match value.desc with A.Name _ | A.Constant _ -> true | _ -> false) -> (e, [])   (* (p[i].x += v: no cdata of p[i]) *)
    | _ -> let s = check_stmt fs (a_assign name e loc) in (a_name name e.loc, s) in
  let target, stmts = match target.desc with
    | A.Subscript (b, i) ->
      let b, s = held (Hidden.prop_object target.loc) b in
      let i, s' = held (Hidden.prop_value target.loc) i in
      ({ target with desc = A.Subscript (b, i) }, s @ s')
    | A.Attribute (b, f) ->
      let b, s = held (Hidden.prop_object target.loc) b in
      ({ target with desc = A.Attribute (b, f) }, s)
    | _ -> (target, []) in
  stmts @ check_assign fs loc target (A.mk (A.BinOp (target, op, value)) loc)

(* A list, a set, a dict or a bytearray read out of a union, an Optional or an Any it was narrowed
   from, by a name or by a field *)
let narrowed_container fs (target : A.expr) =
  (match target.desc with A.Name (n, _) -> lookup_local fs n <> None | _ -> true)
  && (let t = check_expr_ fs target in
      match t.ty, t.e with
      | (TList _ | TSet _ | TDict _ | TByteArray), (UnionGet _ | NotNone _ | Call (Builtin { bk = AnyGet _; _ }, _, _)) -> true
      | _ -> false)

(* `x op= v` of an x that is a `T | None` of dynamic code: a list or another object that changes in place is held as a
   T and changed; another's result is stored where it was *)
let none_target fs loc (target : A.expr) op (value : A.expr) =
  let quiet = match target.desc with A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _) -> true | _ -> false in
  Option.bind (if quiet then none_probe fs target else None) @@ fun x ->
  match but_none x.ty with
  | Some t when (match t with TInt | TFloat | TStr | TBytes | TTuple _ | TTupleOf _ | TList _ | TByteArray | TDict _ | TSet _ -> true | _ -> false) ->
    let st s = { A.s; sloc = loc } in
    let at = target.loc in
    let before, first = hold_none fs loc "before" at x in
    let given = as_bound (check_expr fs ?expected:(match t with TList _ when op = A.Add && list_display value -> Some t | _ -> None) value) in
    let v, second = hold_none fs loc "given" at given in
    let local (v : var) = mk (Local v) v.vty loc in
    (match t with
     | TList _ | TByteArray | TDict _ | TSet _ ->
       let left, _, _ = none_texts ~aug:true op (type_word t) (type_word given.ty) in
       let held, third = hold_none fs loc "held" at (settle (Raises left) (local before)) in
       let changed = check_stmt fs (st (A.AugAssign (a_name held.vname target.loc, op, a_name v.vname value.loc))) in
       (* (and stored where it was, as CPython does: what gave the value may have bound the target anew) *)
       let stored = if a_runs_nothing value then [] else check_stmt fs (st (A.Assign ([ target ], a_name held.vname target.loc))) in
       Some ((first :: second :: third :: changed) @ stored)
     | _ ->
       let r = check_binop ~aug:true fs loc op (local before) (local v) in
       let r, third = hold_none fs loc "after" at r in
       Some (first :: second :: third :: check_stmt fs (st (A.Assign ([ target ], a_name r.vname target.loc)))))
  | _ -> None

(* Whether the target is a name or a field of one that holds an int | float of dynamic code *)
let number_target fs (target : A.expr) =
  (* (or a union of others that no operator changes in their place: a str, a bytes, None) *)
  let plain = function
    | TUnion ts -> List.for_all (function TInt | TFloat | TStr | TBytes | TNone -> true | _ -> false) ts
    | t -> num_union t in
  let holds (x : expr) = plain (match x.e with UnionGet (y, _) | NarrowedAs (y, _, _, _) -> y.ty | _ -> x.ty) in
  let own (x : A.expr) = match x.desc with A.Name (n, _) -> not (Hashtbl.mem fs.cells n) && lookup_local fs n <> None | A.Constant _ -> true | _ -> false in
  dynamic_now () && match target.desc with
  | A.Name (n, _) -> (match lookup_local fs n with Some v -> plain v.vty | None -> false)
  | A.Subscript (({ desc = A.Name _; _ } as b), i) when own b && own i ->
    (match check_expr_ fs b with
     | { ty = TList e; _ } -> plain e
     | _ -> false
     | exception Syntax.Diag.Error _ -> false)
  | A.Attribute ({ desc = A.Name _; _ }, _) -> (match check_expr_ fs target with x -> holds x | exception Syntax.Diag.Error _ -> false)
  | _ -> false

(* `o.x op= v` or `x op= v` where a := of the statement binds a name the target reads: the
   target's operands first, into hidden names, as CPython evaluates them, whatever the forms below
   make of the statement. *)
let rec check_aug_assign fs loc (target : A.expr) op (value : A.expr) =
  let names = bound_by [ target; value ] in
  if not (mentions names target) then check_aug_assign_ fs loc target op value
  else begin
    let st d = { A.s = d; sloc = loc } in
    let pre = ref [] in
    let hold name (e : A.expr) =
      match e.desc with
      | A.Constant _ -> e
      | _ -> pre := a_assign name e loc :: !pre; a_name name e.loc in
    match target.desc with
    | A.Name (n, _) ->
      let h = Hidden.aug_object target.loc in
      List.concat_map (check_stmt fs)
        [ a_assign h (a_name n target.loc) loc; st (A.AugAssign (a_name h target.loc, op, value)); a_assign n (a_name h target.loc) loc ]
    | A.Attribute (b, f) ->
      let b = hold (Hidden.aug_object b.loc) b in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (A.AugAssign ({ target with desc = A.Attribute (b, f) }, op, value)) ])
    | A.Subscript (_, { desc = A.Slice _; loc = l }) ->
      error l "an augmented assignment to a slice whose bounds an assignment expression (:=) of the statement binds is not supported yet"
    | A.Subscript (b, i) ->
      let b = hold (Hidden.aug_object b.loc) b in
      let i = hold (Hidden.aug_index i.loc) i in
      List.concat_map (check_stmt fs) (List.rev !pre @ [ st (A.AugAssign ({ target with desc = A.Subscript (b, i) }, op, value)) ])
    | _ -> check_aug_assign_ fs loc target op value
  end

and check_aug_assign_ fs loc (target : A.expr) op (value : A.expr) =
  (* (numbers change in no place: x = x op value, whichever of the two the result is) *)
  let rec binds (e : A.expr) = (match e.desc with A.NamedExpr _ -> true | _ -> false) || List.exists binds (W.children e) in
  if number_target fs target && not (binds value) then begin
    (* (where the operator may raise, its error is the one of `op=`; the arithmetic of two numbers does not) *)
    let number (e : A.expr) = match (check_expr_ fs e).ty with TInt | TFloat | TBool -> true | t -> num_union t | exception Syntax.Diag.Error _ -> false in
    let numbers = List.mem op [ A.Add; A.Sub; A.Mult; A.Div; A.FloorDiv; A.Mod; A.Pow ] && number target && number value in
    let result = if numbers then A.mk (A.BinOp (target, op, value)) loc else inplace_call loc op target value in
    check_stmt fs { A.s = A.Assign ([ target ], result); sloc = loc }
  end else
  let target = Option.value (class_attr_target fs target) ~default:target in
  no_const_target fs loc target;
  match enum_member_set fs loc target (inplace_call loc op target value) with
  | Some raised -> raised
  | None ->
  none_or_plain (fun () ->
      match none_place fs loc target "'NoneType' object is not subscriptable" with
      | Some (pre, place) -> Some (pre @ check_aug_assign fs loc place op value)
      | None -> none_target fs loc target op value) @@ fun () ->
  match dyn_class_target fs target with
  | Some var ->
    let v = as_bound (check_any fs value) in
    let cur = mk (Local var) TAny loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ cur; v ] in
    [ mk_stmt (Assign (var, r)) loc ]
  | None ->
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | (A.Attribute _ | A.Subscript _)
    when (match target.desc with
        | A.Subscript (b, { desc = A.Slice _; _ }) -> Dunders.find (check_expr fs b).ty "__getitem__" <> None
        | A.Subscript (b, _) when Dunders.find (check_expr fs b).ty "__getitem__" <> None -> true
        (* an Any of dynamic code: known when it runs whether += changes it in place (a list's) *)
        | A.Attribute (_, f) when dynamic_now () ->
          let t = unread_number f (check_expr_ fs target) in
          t.ty = TAny || (match t.e with Call (Builtin { bk = Dyn _ | DynTo _; _ }, _, _) -> true | _ -> false)
        | A.Subscript (b, { desc = d; _ }) when dynamic_now () && (match d with A.Slice _ -> false | _ -> true)
                                               && ((check_expr_ fs b).ty = TAny || (check_expr_ fs target).ty = TAny
                                                   || ((check_expr_ fs b).ty = TByteArray && dyn_any [ as_bound (check_expr fs value) ])) -> true
        | _ -> let t = (check_expr fs target).ty in Dunders.check_iop_below loc t op; Dunders.aug t op) -> aug_by_item fs loc target op value
  | A.Name _ | A.Attribute _ when narrowed_container fs target ->
    (* changed in place, then stored where it was, as CPython does: h = x, h op= v, x = h *)
    let h = Hidden.aug_object target.loc in
    let st d = { A.s = d; sloc = loc } in
    List.concat_map (check_stmt fs)
      [ a_assign h target loc; st (A.AugAssign (a_name h target.loc, op, value)); st (A.Assign ([ target ], a_name h target.loc)) ]
  | _ ->
  (* xs += [x]: the display is a list of xs's type *)
  let expected =
    if op <> A.Add || dynamic_now () || not (list_display value) then None
    else
      let t = match target.desc with
        | A.Name (n, _) -> Option.map (fun (v : var) -> v.vty) (lookup_local fs n)
        | A.Attribute _ | A.Subscript _ -> Some (check_expr_ fs target).ty
        | _ -> None in
      (match t with Some (TList _) -> t | _ -> None) in
  let v = as_bound (check_expr fs ?expected value) in
  let v = match target.desc with
    | A.Name (n, _) -> (match lookup_local fs n with Some var -> beside_any fs (mk (Local var) var.vty loc) value v | None -> v)
    | _ -> v in
  (* xs += o where o's class has the reflected method (__radd__), which CPython asks before a list
     extends itself: xs = xs + o *)
  let reflected (t : expr) = has_reflected t v op in
  let combine (t : expr) =
    (* a fixed-width float target would store a plain float; an integer one keeps its type *)
    (match t.ty with
     | TFixed k when fixed_is_float k ->
       error loc "this would store a plain %s in %s: assign %s(...) of the result"
         (ty_name (widened k)) (fixed_name k) (fixed_name k)
     | _ -> ());
    let flag = match (op, t.ty) with (A.BitOr | A.BitAnd | A.BitXor), TEnum en -> is_flag en | _ -> false in
    (* x |= F.A of a Flag value combines Flag values, as x | F.A does *)
    let r = if flag then flag_binop loc op t v else check_binop ~aug:true fs loc op t v in
    if not (equal_ty r.ty t.ty) then
      error loc "this would change the type of the target from %s to %s" (ty_name t.ty) (ty_name r.ty);
    match r.e with
    | Arith (_, _, v') -> v'
    | Operator (_, _, _, _, v') -> v'
    | Call ((Method _ | Super _), _, _) -> error loc "this augmented assignment through a class's method is not supported yet: write x = x %s ..." (Dunders.op_text op)
    | _ -> v
  in
  (* xs += v of a typed list with an Any (or a list of them): the list changed in place, as dynamic code does *)
  let by_reference = dynamic_now () && (match (op, v.ty) with (A.Add | A.Mult), TAny | A.Add, TList TAny -> true | _ -> false) in
  let typed_list (t : expr) = match t.ty with TList e -> e <> TAny && dyn_boxable [ t ] | _ -> false in
  match target.desc with
  | A.Name (n, _) when by_reference && (match lookup_local fs n with Some var -> typed_list (local_expr fs var target.loc) | None -> false) ->
    let t = local_expr fs (Option.get (lookup_local fs n)) target.loc in
    one (ExprStmt (dyn ("i" ^ dyn_binop op) TAny loc [ to_any loc t; to_any loc v ]))
  | A.Attribute _ when by_reference && (let t = check_expr_ fs target in typed_list t && (match t.e with Field _ -> true | _ -> false)) ->
    one (ExprStmt (dyn ("i" ^ dyn_binop op) TAny loc [ to_any loc (check_expr_ fs target); to_any loc v ]))
  | (A.Attribute _ | A.Subscript (_, { desc = A.Constant _ | A.Name _ | A.BinOp _ | A.UnaryOp _ | A.Attribute _ | A.Subscript _ | A.Call _; _ }))
    when (match v.ty with TClass _ -> reflected (check_expr_ fs target) | _ -> false) -> aug_by_item fs loc target op value
  | A.Name (n, _) when dynamic_now () && (match lookup_local fs n with Some var -> var.vty = TAny | None -> false) ->
    (* x += v of an Any: x = x op v, a list, a set or a dict changed in place as CPython's *)
    let var = Option.get (lookup_local fs n) in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    let r = dyn ("i" ^ dyn_binop op) TAny loc [ t; v ] in
    one (Assign (var, r))
  | A.Subscript (b, k) when dynamic_now () && (check_expr_ fs b).ty = TAny ->
    (* v[a:b] += x of an Any: v[a:b] = v[a:b] op x, each part evaluated once (its other targets: aug_by_item) *)
    let b, first = once fs value b in
    let k, second = match k.desc with
      | A.Slice (lo, hi, st) ->
        let part = function
          | None -> (None, [])
          | Some e -> let e, s = once fs value e in (Some e, s) in
        let lo, s1 = part lo in
        let hi, s2 = part hi in
        let st, s3 = part st in
        ({ k with desc = A.Slice (lo, hi, st) }, s1 @ s2 @ s3)
      | _ -> once fs value k in
    let target = { target with desc = A.Subscript (b, k) } in
    let assign = check_stmt fs { A.s = A.Assign ([ target ], inplace_call loc op target value); sloc = loc } in
    first @ second @ assign
  | A.Name (n, _) ->
    let var = match lookup_local fs n with Some v -> v | None -> error loc "%s is used before it is assigned" n in
    if List.mem n fs.nonlocals then box fs loc var;
    let t = local_expr fs var target.loc in
    Dunders.check_iop_below loc t.ty op;
    if Dunders.iop t.ty op <> None then
      let _, x = assign_var fs loc n (Option.get (dunder_iop fs loc t op v)) in
      one (Assign (var, x))
    else if Dunders.aug t.ty op || reflected t then
      let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
      one (Assign (var, x))
    else
    let v' = combine t in
    (match t.e with
     | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
       (* an Any narrowed by isinstance: var = var op v, boxed again *)
       let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
       one (Assign (var, x))
     | UnionGet _ ->
       (* a local narrowed to one member of its union: var = var op v, stored as that member *)
       let _, x = assign_var fs loc n (check_binop ~aug:true fs loc op t v) in
       one (Assign (var, x))
     | _ -> one (AugLocal (var, op, v')))
  | A.Attribute (b, f) when (match (check_expr_ fs b).ty with TClass c -> has_class_value c f | _ -> false) ->
    (* o.x += v reads the class's x where o has none, and gives o one *)
    let t = check_expr_ fs target in
    (match b.desc, t.ty with
     | A.Name _, (TList _ | TDict _ | TSet _ | TByteArray | TArray _ | TAny) ->
       error loc "an augmented assignment to %s, a %s of the class that an object is given one of too, is not supported yet: write o.%s = o.%s + ... for a new one" f (ty_name t.ty) f f
     | A.Name _, _ -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
     | _ -> error loc "an augmented assignment to %s, an attribute of the class too, is supported on a name yet: name the object first" f)
  | A.Attribute (_, f) -> (
    let t = check_expr_ fs target in
    match t.e with
    | NotNone _ | UnionGet _ ->
      (* a field (of a local or self, read once either way) narrowed to a member: obj.f =
         obj.f op v, which narrows it to the result's member *)
      assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
    | NarrowedAs _ | Call (Builtin { bk = AnyGet _; _ }, _, _) ->
      error loc "an augmented assignment to a narrowed field is not supported yet"
    | _ ->
    fs.narrowed <- drop_field f fs.narrowed;
    match t.e with
    | Field (_, c, _) when is_namedtuple c && dynamic_now () -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
    | Field (obj, c, fld) ->
      if c.frozen then error loc "%s is frozen" c.cname;
      (* (a field of a generic class, on an instance: of the type it has there) *)
      let fty = member_ty c fld.fty in
      let fld = if equal_ty fty fld.fty then fld else { fld with fty } in
      one (AugField (obj, c, fld, op, combine t))
    | Call (Method m, [ obj ], _) when is_property m && property_setter m <> None ->
      (* a property with a setter: obj.f = obj.f op v, obj evaluated once and first, as
         CPython does (its getter, then v, then its setter) *)
      (match t.ty with
       | TInt | TFloat | TBool | TStr -> ()
       | TFixed _ when m.mhost = None -> ()
       | t when Dunders.aug t op -> ()
       | ty -> error loc "an augmented assignment to a %sproperty holding a %s is not supported yet" (if m.mhost <> None then "host " else "") (ty_name ty));
      let b = match target.desc with A.Attribute (b, _) -> b | _ -> assert false in
      (match obj.e with
       | Local _ | Self -> assign_field fs loc target f (A.mk (A.BinOp (target, op, value)) loc)
       | _ ->
         let tmp = Hidden.prop_object target.loc in
         let target' = A.mk (A.Attribute (a_name tmp b.loc, f)) target.loc in
         let held = check_stmt fs (a_assign tmp b loc) in
         held @ assign_field fs loc target' f (A.mk (A.BinOp (target', op, value)) loc))
    | Call (Method m, [ obj ], _) when is_property m ->
      error loc "%s is a read-only property of %s: it cannot be assigned (CPython: AttributeError: %s)" m.mname (property_owner m) (no_setter_text m obj)
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | A.Subscript _ -> (
    let t = check_expr_ fs target in
    match t.e with
    | Index ({ ty = TTupleOf _; _ }, _) -> error loc "a tuple cannot be changed"
    | Index ({ ty = TBytes; _ }, _) -> error loc "a bytes cannot be changed (CPython: TypeError); a bytearray can"
    | Index (l, i) -> one (AugIndex (l, i, op, combine t))
    | _ when Cdata_check.is_place t -> cdata_aug_assign fs loc target op value
    | _ -> error loc "unsupported target")
  | _ -> error loc "unsupported target"

(* `a = b = v`: v evaluated once, then assigned to each target from left to right (a constant
   is assigned as itself) *)
let assign_chained fs loc (targets : A.expr list) (value : A.expr) =
  let constant = match value.desc with
    | A.Constant _ | A.UnaryOp ((A.USub | A.UAdd), { desc = A.Constant _; _ }) -> true
    | _ -> false in
  if constant then List.concat_map (fun t -> check_stmt fs { A.s = A.Assign ([ t ], value); sloc = loc }) targets
  else begin
    let container = match value.desc with
      | A.List _ | A.Dict _ | A.Set _ | A.Call ({ desc = A.Name (("list" | "dict" | "set"), _); _ }, _, _) -> true | _ -> false in
    (match value.desc with
     | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name (("list" | "dict" | "set"), _); _ }, [], []) when not (dynamic_now ()) ->
       error value.loc "a = b = [] (one empty container for several targets) is not supported: give each its own, or annotate a first and write b = a"
     | _ -> ());
    let tmp = Hidden.chained loc in
    Hashtbl.replace fs.local_names tmp ();
    let kept =
      (* (where types are inferred: a display that a target takes as an Any is made as one, no copy of it) *)
      let rec display (e : A.expr) = match e.desc with
        | A.List _ | A.Dict _ | A.Set _ | A.Tuple _ | A.Comp ((`List | `Dict | `Set), _, _) -> true
        | A.BinOp (a, A.Mult, b) -> display a || display b
        | _ -> container in
      if (if mixed_now () then display value && List.exists (takes_any fs) targets else dynamic_now () && container) then A.AnnAssign (a_name tmp value.loc, S.mk (S.Name "Any") { value.loc with line = 0 }, Some value, true)
      else A.Assign ([ a_name tmp value.loc ], value) in
    let first = check_stmt fs { A.s = kept; sloc = loc } in
    let rest () = List.concat_map (fun (t : A.expr) -> check_stmt fs { A.s = A.Assign ([ t ], a_name tmp value.loc); sloc = loc }) targets in
    match lookup_local fs tmp with
    | Some ({ vty = TTuple _ | TTupleOf _; _ } as held) when dynamic_now () && not (mixed_now ()) ->
      let box = new_var (Hidden.part "same" loc) TAny and taken = ref 0 in
      let set = mk_stmt (Assign (box, mk (Local held) held.vty value.loc)) loc in   (* (its id comes before the targets') *)
      let was = !Types.one_box in
      let rest = Fun.protect ~finally:(fun () -> Types.one_box := was) (fun () -> Types.one_box := Some (held, box, taken); rest ()) in
      let boxed x = { set with s = Assign (box, to_any value.loc x) } in
      (match first with
       | _ when !taken = 0 -> first @ rest
       (* (every target an Any: the tuple is made as one) *)
       | [ { s = Assign (v, x); _ } ] when v == held && !taken >= List.length targets -> boxed x :: rest
       | _ -> first @ boxed (mk (Local held) held.vty value.loc) :: rest)
    | _ -> first @ rest ()
  end
