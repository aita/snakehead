(* SPDX-License-Identifier: MIT *)
(* Declarations: what a module's definitions declare before any body is checked. Signatures,
   Enums, classes (bases, decorators, fields, methods, overrides, value structs), constants,
   what may run at import time (module_shape) and what __init__ must do first (init_shape).
   The checker passes what needs it: [const], a constant expression's value; [check_value], an
   Enum member's. *)

open Hir
open Context
open Types
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

(* Whether the class [c] of dynamic code has the class attribute [attr] itself, which a module variable holds *)
let own_class_attr (c : cls) attr =
  match Hashtbl.find_opt pctx.module_globals c.cmod with
  | Some g -> (match Hashtbl.find_opt g (Dynamic.class_attr_global c.cname attr) with Some (GVar _) -> true | _ -> false)
  | None -> false
let () = Stdmods.has_attribute := own_class_attr

(* (such an attribute hides what the exception holds, as a constant of the class does) *)
let held_by_exception (c : cls) f =
  let rec hides (c : cls) = own_class_attr c f || (match c.base with Some b -> hides b | None -> false) in
  Builtins.held_by_exception c f && not (hides c)


let error = Syntax.Diag.error

(* Whether two signatures take and give the same types (an override keeps its base's). *)
let same_signature (a : signature) (b : signature) =
  (* (a Self is the Self of either class) *)
  let rec norm t = match t with TClass { cself = true; _ } -> TVar "Self" | t -> map_ty norm t in
  let equal_ty x y = equal_ty x y || (mentions_self x && mentions_self y && equal_ty (norm x) (norm y)) in
  List.length a.params = List.length b.params
  && List.for_all2 (fun x y -> equal_ty x.pty y.pty && x.pkind = y.pkind && (x.pkind <> KwOnly || x.pname = y.pname)) a.params b.params
  && equal_ty a.ret b.ret

(* The same for a method [m] that overrides [b], which may take by keyword too what [b] takes by
   position only *)
let overrides_signature (b : signature) (m : signature) =
  List.length b.params = List.length m.params
  && same_signature b { m with params = List.map2 (fun x y -> if x.pkind = PosOnly && y.pkind = Positional then { y with pkind = PosOnly } else y) b.params m.params }

(* Whether two constant expressions of a default value are the same value. *)
let rec const_same (a : expr) (b : expr) =
  match (a.e, b.e) with
  | Int x, Int y -> x = y
  | Float (x, _), Float (y, _) -> Int64.bits_of_float x = Int64.bits_of_float y
  | Bool x, Bool y -> x = y
  | Str x, Str y -> x = y
  | None_, None_ -> true
  | Const k, _ -> const_same k.kvalue b
  | _, Const k -> const_same a k.kvalue
  | Neg x, Neg y -> const_same x y
  | ToFloat x, ToFloat y | Widen x, Widen y -> const_same x y
  | ToUnion (i, x), ToUnion (j, y) -> i = j && const_same x y
  | WidenUnion x, WidenUnion y -> const_same x y
  | Arith (op, x1, x2), Arith (op', y1, y2) -> op = op' && const_same x1 y1 && const_same x2 y2
  | Call (Builtin { bk = WrapFixed w1; _ }, [ x ], _),
    Call (Builtin { bk = WrapFixed w2; _ }, [ y ], _) -> w1 = w2 && const_same x y
  | Call (Builtin { bk = StoreFixed w1; _ }, [ x ], _),
    Call (Builtin { bk = StoreFixed w2; _ }, [ y ], _) -> w1 = w2 && const_same x y
  | Call (Builtin { bk = AnyBox; _ }, [ x ], _), Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> const_same x y
  | TupleLit xs, TupleLit ys -> List.length xs = List.length ys && List.for_all2 const_same xs ys
  | _ -> false

(* An override of a host class's virtual method keeps its base's defaults: a call through the
   host type fills a missing argument with the stub's default, and a host class has no
   trampoline (add_default_trampolines, for script classes). A base without a default is safe:
   every call passes the argument. *)
let defaults_compatible (base : signature) (over : signature) =
  List.length base.params = List.length over.params
  && List.for_all2 (fun (b : param) (o : param) ->
      match b.pdefault with
      | None -> true
      | Some d -> (match o.pdefault with Some d' -> const_same d d' | None -> false)) base.params over.params

(* The shape of a constant expression (Check.const_expr folds it): literals, names of
   constants, i32(3), operators on them, and tuples of them (a tuple is immutable, so one
   default value every call shares is still the same value). *)
let rec const_shape (e : A.expr) =
  match e.desc with
  | A.Constant _ | A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _) -> true
  | A.Call ({ desc = A.Name (n, _); _ }, [ a ], []) when fixed_of_name n <> None -> const_shape a   (* i32(3) *)
  | A.BinOp (a, _, b) -> const_shape a && const_shape b
  | A.UnaryOp (_, a) -> const_shape a
  | A.Tuple xs -> List.for_all const_shape xs
  | _ -> false

(* A parameter's default of a shape that is not a constant: the error says why. A list, dict
   or set is one object CPython makes when the def runs, which every call shares and may
   change. Module_shape and the signature both check with it. *)
(* (a built-in as a value is a lambda, which no function holds here) *)
let check_builtin_default (d : A.expr) =
  match d.desc with
  | A.Name ((("int" | "float" | "str" | "bool" | "len" | "abs" | "repr" | "hash" | "min" | "max" | "sum" | "sorted" | "list" | "tuple"
            | "dict" | "set" | "reversed" | "iter" | "next" | "print" | "ord" | "chr" | "round" | "range" | "enumerate" | "zip") as n), _)
    when dynamic_now () -> error d.loc "the built-in %s as a default value is not supported yet" n
  | _ -> ()

(* while a host's stub is read *)
let host_stub = ref false

let check_default (d : A.expr) =
  match d.desc with
  | A.List _ | A.Dict _ | A.Set _ | A.Comp ((`List | `Dict | `Set), _, _) ->
    error d.loc "a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs and every call shares; not supported, default to None and make it in the body"
  | _ when not (const_shape d) ->
    error d.loc "a default value must be a constant: literals, names of constants, operators on them, or a tuple of them"
  | _ -> ()

(* What a field made by default_factory takes as its default in a parameter list: a mark the
   checker replaces at each call by a new value (Check.fill_factories), since a default is
   otherwise one constant expression shared by every call. *)
(* Whether the expression being checked is a dataclass field's default (dc_field), for the
   advice of Check's error on a module variable read there. *)
let in_field_default = ref false

(* Whether the expression being checked runs where a def, class or constant statement runs
   (a parameter's or a field's default): a read of this module's own variable is then rejected,
   as before, even in a cycle where the variables are declared earlier (Check.check_name). *)
let in_def_time = ref false

(* [f] runs with [in_def_time] set (a default, a field's default, a constant's value). *)
let at_def_time f =
  let saved = !in_def_time and scope = !Types.scope in
  in_def_time := true;
  Types.scope := None;   (* (no body to hold a part of the value in) *)
  Fun.protect ~finally:(fun () -> in_def_time := saved; Types.scope := scope) f

let factory_default : expr = { e = None_; ty = TNone; loc = A.no_loc }

let is_factory_default (d : expr option) = match d with Some d -> d == factory_default | None -> false

(* The parameters of the __init__ dataclass [d] generates: its fields in __init__ (InitVars
   too), the keyword-only ones last, as CPython orders them. *)
let dc_init_fields (d : cls) =
  let d = generic_of d in
  let inits = List.filter (fun f -> f.fopts.finit) d.dfields in
  List.filter (fun f -> not f.fopts.fkw_only) inits @ List.filter (fun f -> f.fopts.fkw_only) inits

let dc_init_params (d : cls) =
  List.map (fun f ->
      let pdefault = if f.fopts.ffactory <> None then Some factory_default else f.fdefault in
      { pname = Syntax.Own_member.unmarked f.fname; pty = f.fty; pdefault; (* (always annotated) *)
        pvar = (let v = new_var f.fname f.fty in if f.fopts.finitvar || hinted_field d f then note_var v else Hashtbl.replace field_params v.vid f.fname; Option.iter (Hashtbl.replace var_hints v.vid) (field_hint d f); v);
        pkind = (if f.fopts.fkw_only then KwOnly else Positional) }) (dc_init_fields d)

(* How many of them a call may pass by position (the others are keyword-only). *)
let positional_count (c : cls) =
  match init_source c with
  | `Gen d -> List.length (List.filter (fun f -> not f.fopts.fkw_only) (dc_init_fields d))
  | `Own m -> List.length m.msig.params
  | `None -> 0

(* The constructor's parameters: __init__'s, or those of the __init__ a dataclass generates (of
   an instance of a generic class, in its type arguments). *)
let ctor_params c =
  let params = match init_source c with
    | `Own m -> m.msig.params
    | `Gen d -> dc_init_params d
    | `None -> [] in
  if List.for_all (fun (k : cls) -> k.origin = None) (c :: strict_ancestors c) && not (List.exists (fun p -> mentions_self p.pty) params) then params else List.map (fun p -> { p with pty = member_ty c p.pty }) params

(* ... and its name in CPython's errors, before its "()": a NamedTuple's is its __new__ *)
let ctor_shown c =
  match init_source c with
  | `Own m -> m.mcls.cname ^ ".__init__"
  | `Gen d -> d.cname ^ if is_namedtuple d then ".__new__" else ".__init__"
  | `None -> c.cname

(* Whether [e] is `type(self)` *)
let type_self (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name ("type", _); _ }, [ { desc = A.Name ("self", _); _ } ], []) -> true
  | _ -> false

(* __init__ must give every object all its fields before anything can see it:
   a new field is assigned on every path through __init__, and until the last such
   assignment `self` is used only to read or write fields already assigned (no method
   calls, no passing it on, where a field could be read before it exists). The fields
   that a statement below the top level assigns first (an if's branches) are followed here
   as if every branch ran; Defassign.check_meth follows the paths, on the checked body. *)
let init_shape (c : cls) (body : A.stmt list) =
  (* (a host class's properties are there as its fields are: `self.x = v` and `self.x` call
     the host once its __init__ ran) *)
  let rec base_fields (k : cls) =
    let k = generic_of k in
    (match k.base with Some b -> base_fields b | None -> []) @ List.map (fun f -> f.fname) k.fields
    @ List.filter_map (fun (m : meth) -> if is_host_property m then Some m.mname else None) k.methods in
  let inherited = match c.base with Some b -> base_fields b | None -> [] in
  (* (a property's setter would run with self) *)
  let rec has_method (k : cls) f =
    List.exists (fun (m : meth) -> m.mname = f) k.methods || (match k.base with Some b -> has_method b f | None -> false) in
  (* the base's fields exist once super().__init__ ran (from the start when it does not call it:
     a base without an __init__ of its own) *)
  let super_at = List.find_index W.is_super_init body in
  (* (a property with a setter is no field: `self.x = v` calls a method on self) *)
  let settable f = held_by_exception c f || (match find_method c f with Some m -> is_user_property m && property_setter m <> None | None -> false) in
  let self_target (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name ("self", _); _ }, f) when not (settable f) -> Some f | _ -> None in
  (* the targets a statement assigns, in order: those of `a = b = v` and the leaves of
     `self.x, (self.y, z) = v` too *)
  let rec leaves (t : A.expr) = match t.desc with
    | A.Tuple xs | A.List xs -> List.concat_map leaves xs
    | A.Starred x -> leaves x
    | _ -> [ t ] in
  let targets (s : A.stmt) = match s.s with
    | A.Assign (ts, _) -> List.concat_map leaves ts
    | A.AnnAssign (t, _, _, _) -> [ t ]
    | _ -> [] in
  let is_new f = not (List.mem f inherited) && const_owner c f = None in
  (* the fields a statement assigns: at the top level, and new ones in its blocks *)
  let rec below (s : A.stmt) =
    List.concat_map (List.concat_map (fun (t : A.stmt) -> List.filter is_new (List.filter_map self_target (targets t)) @ below t)) (W.blocks s) in
  let fields_of s = List.filter_map self_target (targets s) @ below s in
  let all_fields = List.concat_map fields_of body in
  (* index of the last top-level statement that assigns a new field *)
  let last = ref (-1) and seen = Hashtbl.create 8 in
  List.iteri (fun i (s : A.stmt) ->
      List.iter (fun f -> if not (Hashtbl.mem seen f) then begin Hashtbl.replace seen f (); last := i end) (fields_of s)) body;
  (* `self.n += 1` of a field that nothing assigns *)
  let rec added (s : A.stmt) =
    List.iter (List.iter (fun (st : A.stmt) ->
        (match st.s with
         | A.AugAssign (t, _, _) ->
           (match self_target t with
            | Some f when is_new f && not (List.mem f all_fields) ->
              error st.sloc "self.%s is assigned only on some paths: every path through __init__ must assign every field" f
            | _ -> ())
         | _ -> ());
        added st)) (W.blocks s) in
  List.iter added body;
  let assigned = Hashtbl.create 8 in
  if super_at = None then List.iter (fun f -> Hashtbl.replace assigned f ()) inherited;
  (* up to the last new field, and up to super().__init__ *)
  (match super_at with Some k when k > !last -> last := k | _ -> ());
  (* (inside the last statement that assigns one, after the last field) *)
  let nested = ref false in
  let whole () = !nested && List.for_all (Hashtbl.mem assigned) (inherited @ all_fields) in
  let rec uses_self (e : A.expr) =
    match e.desc with
    | A.Attribute ({ desc = A.Name ("self", _); _ }, f) when Hashtbl.mem assigned f || held_by_exception c f -> ()
    | (A.Name ("self", _) | A.Attribute ({ desc = A.Name ("self", _); _ }, _)) when whole () -> ()
    | A.Attribute (t, _) when type_self t -> ()   (* its class *)
    (* its static and class methods read no field *)
    | A.Attribute ({ desc = A.Name ("self", _); _ }, f)
      when (match find_method c f with Some m -> is_class_level m | None -> false)
        || const_owner c f <> None -> ()   (* (the class's, where the object has none) *)
    | A.Name ("self", _) | A.Attribute ({ desc = A.Name ("self", _); _ }, _) when Hashtbl.mem Types.dynamic_mods c.cmod && c.ckind = CKPlain && not c.dataclass ->
      (generic_of c).init_skipped <- true
    | A.Name ("self", _) | A.Attribute ({ desc = A.Name ("self", _); _ }, _) ->
      error e.loc "self is used before every field is assigned: assign the fields first in __init__"
    | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, [], []); _ }, m); _ }, _, _) when m <> "__init__" && not (whole ()) ->
      (* super().m(): the base's method gets self *)
      error e.loc "self is used before every field is assigned (super().%s() gets it): assign the fields first in __init__" m
    | _ -> List.iter uses_self (W.children e)
  in
  let rec step (s : A.stmt) =
        match s.s with
        (* `self.next = self`: a store into the object, which nothing reads then *)
        | (A.Assign (_, { desc = A.Name ("self", _); _ }) | A.AnnAssign (_, _, Some { desc = A.Name ("self", _); _ }, _))
          when List.for_all (fun t -> match self_target t with Some f -> not (has_method c f) | None -> false) (targets s) ->
          List.iter (fun t -> Option.iter (fun f -> Hashtbl.replace assigned f ()) (self_target t)) (targets s)
        | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) ->
          uses_self v;
          List.iter (fun t -> match self_target t with Some f -> Hashtbl.replace assigned f () | None -> uses_self t) (targets s)
        | A.Expr _ when W.is_super_init s ->
          let args, kws = Option.get (W.super_init s) in
          List.iter uses_self (args @ List.map (fun (k : A.keyword) -> k.value) kws);
          List.iter (fun f -> Hashtbl.replace assigned f ()) inherited
        | A.Expr { desc = A.Constant (A.Str _); _ } -> ()
        | _ when below s <> [] ->
          List.iter uses_self (W.own_exprs s);
          let outer = !nested in
          nested := true;
          List.iter (List.iter step) (W.blocks s);
          nested := outer
        | _ -> List.iter uses_self (W.stmt_exprs s) in
  List.iteri (fun i s -> if i <= !last then step s) body

(* The functions and methods whose result is Never or NoReturn, by module, name and place: a statement that calls one ends
   its block (Check.is_sys_exit) *)
let never_returns : (string * string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The generators whose result is written Iterable[T], each by its place, as above *)
let iterable_results : (string * string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The functions and methods whose result is a TypeIs[T], each by its place, as above: the types T is one of, and whether the body is that
   test of its first parameter and no more, so that a call is the test (Check.told) *)
let type_is : (string * string * A.loc, ty list * bool) Hashtbl.t = Hashtbl.create 8

(* The result TypeIs[t] of [f]: a bool, of which a condition is told more *)
let type_is_result menv ~is_method loc (f : A.funcdef) (t : A.hint) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let ty = ann_ty menv t in
  let no why = error t.loc "TypeIs[%s] is not supported: %s" (ty_name ty) why in
  if not (dynamic_now ()) then
    List.iter (function
        | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TEnum _ | TList TAny | TDict (TStr, TAny) -> ()
        | TClass c when is_protocol c -> no "a Protocol's members are looked for when compiling, not while the program runs"
        | TClass c when is_typeddict c -> no "a TypedDict is a dict while the program runs, and no test shows its keys' types"
        | TClass c when c.tparams = [] && c.targs = [] && c.origin = None -> ()
        | TClass _ -> no "no test shows a class's type arguments while the program runs"
        | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ ->
          no "no test shows the types of a container's items while the program runs (list[Any] and dict[str, Any] can be tested)"
        | TAny -> no "every value is one"
        | TVar _ -> no "what the type parameter stands for is not known while the program runs"
        | _ -> no "no test shows it while the program runs yet") (members ty);
  let a = f.fargs in
  let first = match a.posonlyargs @ a.args with
    | _ :: x :: _ when is_method && not (List.exists (fun (d : A.expr) -> A.is_name "staticmethod" d) f.decorators) -> x.name
    | x :: _ when not is_method || List.exists (fun (d : A.expr) -> A.is_name "staticmethod" d) f.decorators -> x.name
    | _ -> error t.loc "a function whose result is a TypeIs[T] takes the value it tells of as its first argument" in
  let same (x : A.expr) = A.is_name first x in
  let rec tests (e : A.expr) = match e.desc with
    | A.Compare (x, [ A.Is ], [ { desc = A.Constant A.None_; _ } ]) when same x -> Some [ TNone ]
    | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ x; t ], []) when same x && not (Hashtbl.mem menv.globals "isinstance") -> named t
    | A.BoolOp (A.Or, es) -> all tests es
    | _ -> None
  and named (t : A.expr) = match t.desc with
    | A.Tuple ts -> all named ts
    | A.BinOp (a, A.BitOr, b) -> all named [ a; b ]
    | A.Name ("list", _) -> Some [ TList TAny ]
    | A.Name ("dict", _) -> Some [ TDict (TStr, TAny) ]
    | A.Constant A.None_ | A.Name (("int" | "float" | "bool" | "str" | "bytes" | "bytearray"), _) -> Some [ ann_ty menv (A.as_hint t) ]
    | A.Name (n, _) -> (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> Some [ TClass c ] | Some (GEnum en) -> Some [ TEnum en ] | _ -> None)
    | _ -> None
  and all f xs =
    List.fold_left (fun got x -> match got, f x with Some a, Some b -> Some (a @ b) | _ -> None) (Some []) xs in
  let within xs ys = List.for_all (fun x -> List.exists (equal_ty x) ys) xs in
  let bare = match (match f.body with { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: rest -> rest | b -> b) with
    | [ { A.s = A.Return (Some e); _ } ] when not is_method -> (match tests e with Some ts -> within ts (members ty) && within (members ty) ts | None -> false)
    | _ -> false in
  Hashtbl.replace type_is (!Hir.cur_mod, f.fname, loc) (members ty, bare);
  TBool

(* A function's or method's signature (a method's without self): its parameters with their
   defaults ([const]: a constant expression's value) and its result. A generic one's type
   parameters must each appear in a parameter's type. *)
let rec signature ~const ?(loc = A.no_loc) ?none_params menv (f : A.funcdef) ~is_method : signature =
  match f.type_params with
  | [] -> plain_signature ~const ~loc ?none_params menv f ~is_method
  | tps ->
    let names = List.map (fun (t : A.type_param) -> t.tname) tps in
    let saved = fctx.type_vars and saved_b = fctx.type_bounds in
    fctx.type_vars <- names @ saved;
    fctx.type_bounds <- type_param_bounds menv tps @ saved_b;
    let s = Fun.protect ~finally:(fun () -> fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> plain_signature ~const ~loc ?none_params menv f ~is_method) in
    let constrained n = match List.assoc_opt n (type_param_bounds menv tps) with Some (TConstraints _) -> true | _ -> false in
    List.iter (fun p ->
        match p.pdefault with
        | Some { e = (None_ | ToUnion (_, { e = None_; _ })); _ } -> ()   (* None (of `T | None`): typed at each call (Check.infer_generic) *)
        | Some _ when (match p.pty with TVar n -> constrained n | _ -> false) -> ()   (* a value of each constraint (plain_signature), converted at each call *)
        | Some _ when has_type_var p.pty ->
          error loc "a default value for %s, whose type has a type parameter, is not supported yet (None is)" p.pname
        | _ -> ()) s.params;
    (* each must be inferred from the arguments: the C++ call names them all *)
    List.iter (fun (t : A.type_param) ->
        if not (List.exists (fun p -> mentions_var t.tname p.pty) s.params) then
          error t.tloc "%s appears in no parameter type, so a call could not infer it" t.tname) tps;
    s

(* [none_params]: a parameter may be of type None (an overload's, which only matches a call:
   the implementation takes it) *)
and plain_signature ~const ?(loc = A.no_loc) ?(none_params = false) menv (f : A.funcdef) ~is_method : signature =
  let a = f.fargs in
  (match a.kwarg with
   | Some _ when dynamic_now () -> ()   (* dynamic code: a dict[str, Any] (below) *)
   | Some k -> error k.aloc "**%s is not supported: name the keyword parameters (after * they can only be passed by keyword)" k.name
   | None -> ());
  (* by position: those before / only so; then *args, then the keyword-only ones. (The first parameters of a function
     without a / that are named __x are so for a type checker, though CPython takes them by keyword.) *)
  let rec by_name = function
    | (x : A.arg) :: rest when a.posonlyargs = [] && not is_method && not (dynamic_now ())
                               && String.starts_with ~prefix:"__" x.name && not (String.ends_with ~suffix:"__" x.name) -> (x, PosOnly) :: by_name rest
    | rest -> List.map (fun x -> (x, Positional)) rest in
  let positional = List.map (fun x -> (x, PosOnly)) a.posonlyargs @ by_name a.args in
  let bound k = is_method && List.exists (fun (d : A.expr) -> A.is_name k d) f.decorators in
  let saved_ann = fctx.self_ann in
  if bound "staticmethod" then fctx.self_ann <- `Static;
  Fun.protect ~finally:(fun () -> fctx.self_ann <- saved_ann) @@ fun () ->
  let positional = if bound "staticmethod" then positional else if bound "classmethod" then (match positional with
      | ({ name = "cls"; _ }, _) :: rest -> rest
      | (x, _) :: _ -> error x.aloc "a class method's first parameter must be cls"
      | [] -> error loc "a class method needs cls") else if is_method then (match positional with
      | ({ name = "self"; _ }, _) :: rest -> rest
      | (x, _) :: _ when f.fname = "__new__" ->   (* (Syntax.New_method has taken those that it can) *)
        if dynamic_now () then
          error x.aloc "__new__ here is not supported yet: only in classes of a module's top without a decorator or an argument of the class statement, whose bases are of the same module"
        else error x.aloc "__new__ is not supported in typed code"
      | (x, _) :: _ -> error x.aloc "a method's first parameter must be self"
      | [] -> error loc "a method needs self") else positional in
  let ndefaults = List.length a.defaults in
  let npos = List.length positional in
  let param_ty i (x : A.arg) =
    let ty = match (x.annotation, fctx.eq_other) with
      | Some { desc = S.Name "object"; _ }, Some c when f.fname = "__eq__" && i = 0 -> TClass c
      | Some { desc = S.Name "object"; _ }, _ when is_method && f.fname = "__ne__" && i = 0 -> TAny   (* the object's, narrowed inside *)
      | Some t, _ ->
        let ty = ann_ty menv t in
        (* an override of object's __eq__ or __ne__ takes object (or Any) as mypy requires (Liskov) *)
        if is_method && (f.fname = "__eq__" || f.fname = "__ne__") && i = 0 && ty <> TAny then
          error x.aloc "Argument 1 of \"%s\" is incompatible with supertype \"object\"; supertype defines the argument type as \"object\" (take other: object and narrow it with isinstance)" f.fname;
        ty
      | None, _ when !Implicit.active -> Implicit.param_placeholder   (* an implicit template (Implicit) *)
      | None, _ -> error x.aloc "parameter %s needs a type annotation" x.name in
    if ty = TNone && not none_params && not (Hashtbl.mem Syntax.Overloads.none_params (!Syntax.Diag.file, x.aloc)) then begin
      if x.annotation <> None && Hashtbl.length Anys.trees > 0 then Anys.suspect := Some (Param_at (!Syntax.Diag.file, x.aloc));
      error x.aloc "a parameter of type None is not supported"
    end;
    ty in
  let make_param (x : A.arg) ty kind (d : A.expr option) =
    (* `[]` in a host's stub, a std::span's `{}`: no list is made (Host_spans) *)
    let empty = match (d, ty) with
      | Some { desc = A.List []; loc }, TUnion ts when !host_stub ->
        Option.map (fun t -> expect_ty loc ~target:ty (mk (ListLit []) t loc)) (List.find_opt (function TList _ -> true | _ -> false) ts)
      | _ -> None in
    if empty <> None then { pname = x.name; pty = ty; pdefault = empty; pvar = new_var x.name ty; pkind = kind } else begin
    Option.iter check_default d;
    let pdefault = Option.map (fun (d : A.expr) -> at_def_time (fun () ->
        Def_defaults.checking := Some (A.to_syntax d);
        Fun.protect ~finally:(fun () -> Def_defaults.checking := None) @@ fun () ->
        match d.desc with
        | A.Name (n, _) when Def_defaults.is_hidden n ->
          (* computed where the def runs: the module's variable that holds it *)
          let held () =
            let v = new_var n ty in
            v.vglobal <- Some !cur_mod; v in
          (match ty with
           | TVar _ when not (Implicit.is_placeholder ty) ->
             error d.loc "a default value computed where the def runs, for parameter %s of %s, whose type is a type parameter, is not supported yet" x.name f.fname
           | _ -> ());
          (* (while types are looked for, the variable's is the default's: Check.implicit_args) *)
          let v = if Implicit.is_placeholder ty then held () else match Hashtbl.find_opt menv.globals n with
            | Some (GVar v) -> v
            | _ ->
              let v = held () in
              Hashtbl.replace menv.globals n (GVar v);
              v in
          mk (Local v) v.vty d.loc
        | _ ->
        if Implicit.is_placeholder ty then const menv d
        else match ty with
          | TVar n when (match bound_of n with Some (TConstraints _) -> true | _ -> false) ->
            (* a constrained type parameter's default (`b: T = 0`, T: (int, float)): a value of
               each constraint, as mypy checks it; each call converts it to the type it gives T
               (Check.infer_generic) *)
            let x = const menv d in
            let cs = match bound_of n with Some (TConstraints cs) -> cs | _ -> [] in
            List.iter (fun c ->
                if not (assignable ~target:c x.ty || (c = TFloat && x.ty = TInt)) then
                  error d.A.loc "expected %s, got %s (the default of a parameter of type %s is a value of each of its constraints)" (ty_name c) (ty_name x.ty) n) cs;
            x
          | _ -> expect_ty d.A.loc ~target:ty (const menv d))) d in
    { pname = x.name; pty = ty; pdefault; pvar = new_var x.name ty; pkind = kind } end in
  let make (x : A.arg) ty kind (d : A.expr option) =
    let p = into ?hint:(with_type ty (Option.bind x.annotation (Wider_hints.of_hint !cur_mod))) (match x.annotation with Some a -> written_ann a | None -> false) (fun () -> make_param x ty kind d) in
    note_param p.pvar x; p in
  let params =
    List.mapi (fun i ((x : A.arg), kind) ->
        let d = if i >= npos - ndefaults then Some (List.nth a.defaults (i - (npos - ndefaults))) else None in
        make x (param_ty i x) kind d) positional
  in
  (* *args: T collects the extra positional arguments as a tuple[T, ...] *)
  let vararg = match a.vararg with
    | None -> []
    | Some x -> (
      match x.annotation with
      | Some { desc = S.Subscript ({ desc = S.Name "Unpack"; _ }, _); _ } ->
        error x.aloc "*%s: Unpack[...] is not supported: annotate *%s with the type of each argument" x.name x.name
      | _ -> [ make x (TTupleOf (param_ty npos x)) VarArgs None ]) in
  let kwonly = List.map2 (fun (x : A.arg) d -> make x (param_ty (-1) x) KwOnly d) a.kwonlyargs a.kw_defaults in
  let kwarg = List.map (fun (x : A.arg) -> make x (TDict (TStr, param_ty (-1) x)) KwArgs None) (Option.to_list a.kwarg) in
  (* (a method's `self` or `cls` that a keyword argument could name: for the runtimes, which bind dynamic code's calls;
     as the default of **kwargs, which has none) *)
  let kwarg = match a.posonlyargs, a.args with
    | [], x :: _ when is_method && not (bound "staticmethod") ->
      List.map (fun p -> { p with pdefault = Some (mk (Str x.name) TStr x.aloc) }) kwarg
    | _ -> kwarg in
  let params = params @ vararg @ kwonly @ kwarg in
  if dynamic_now () then List.iter (fun p -> Hashtbl.replace dynamic_params p.pvar.vid ()) params;
  note_ret f;
  let ret =
    match f.returns with
    | Some r when is_never menv r ->
      let rec returns (s : A.stmt) = match s.s with
        | A.Return _ -> error s.sloc "Return statement in function which does not return"
        | A.FunctionDef _ | A.ClassDef _ -> ()
        | _ -> List.iter (List.iter returns) (W.blocks s) in
      if not (dynamic_now ()) then List.iter returns f.body;
      Hashtbl.replace never_returns (!Hir.cur_mod, f.fname, loc) (); TNone
    (* a generator's `-> Iterable[T]`: an Iterator[T], which next() does not take (Check.iterable_only) *)
    | Some { desc = S.Subscript ({ desc = S.Name "Iterable"; _ }, t); _ }
      when Hashtbl.find_opt menv.globals "Iterable" = Some (GTyping "Iterable") && (not (dynamic_now ())) && (not f.is_async) && W.contains_yield f.body ->
      Hashtbl.replace iterable_results (!Hir.cur_mod, f.fname, loc) ();
      TIter (ann_ty menv t)
    | Some r -> (match type_is_of menv r with Some t -> type_is_result menv ~is_method loc f t | None -> ann_ty menv r)
    | None when !Implicit.active -> TVar "?ret"
    | None -> error loc "function %s needs a return annotation" f.fname
  in
  { params; ret }

(* What an async def yields to the task running it: the host awaitable it waits on
   (snakehead::Awaitable, SPEC.md 9.4 C6). *)
let awaitable_cls = builtin_class "Awaitable" None

(* A function with a yield is a generator, of the element type its annotation gives; an
   async def is a coroutine, which yields what it waits on and returns its annotated result
   (its call gives a Coroutine[None, None, T]). *)
let generator_of loc (f : A.funcdef) (fsig : signature) =
  if f.is_async then begin
    if W.contains_yield f.body then error loc "async generators (yield in an async def) are not supported";
    ({ fsig with ret = TCoro fsig.ret }, Some (TClass awaitable_cls))
  end
  else if W.contains_yield f.body then
    match fsig.ret with
    | TVar "?ret" -> (fsig, Some (TVar "?yield"))
    | TIter t | TGen (t, _, _) -> (fsig, Some t)
    | _ -> error loc "a generator must be annotated -> Iterator[T] or Generator[Y, S, R]"
  else (fsig, None)

(* The decorators a function or method may carry besides those of its kind: the claims @noalloc
   and @noraise (from snakehead.pragma import noalloc, noraise; SPEC.md 4.5), checked by the effects pass,
   not run at import time, and typing's @final and @override, checked as mypy checks them
   (Decl.overrides). *)
let claim_names = [ "noalloc"; "noraise"; "final"; "override" ]

let is_claim (d : A.expr) = match d.desc with A.Name (n, _) -> List.mem n claim_names | _ -> false

(* What the decorators [ds] of a function or method ([what]) claim: (@noalloc, @noraise, @final,
   @override), each by its place. Each needs its import; any other decorator is refused. *)
type claims = { c_noalloc : loc option; c_noraise : loc option; c_final : loc option; c_override : loc option }

let claims_of menv what (ds : A.expr list) =
  List.fold_left (fun c (d : A.expr) ->
      match d.desc with
      | A.Name (n, _) when List.mem n claim_names ->
        let from = if n = "final" || n = "override" then "typing" else "snakehead.pragma" in
        if Hashtbl.find_opt menv.globals n <> Some (GTyping n) then error d.loc "@%s needs `from %s import %s`" n from n;
        let again = function Some _ -> error d.loc "@%s twice" n | None -> Some d.loc in
        (match n with
         | "noalloc" -> { c with c_noalloc = again c.c_noalloc }
         | "noraise" -> { c with c_noraise = again c.c_noraise }
         | "final" -> { c with c_final = again c.c_final }
         | _ -> { c with c_override = again c.c_override })
      | _ -> error d.loc "%s decorators other than @noalloc, @noraise, @final and @override are not supported yet" what)
    { c_noalloc = None; c_noraise = None; c_final = None; c_override = None } ds

(* The methods claimed @final and @override, and the classes claimed @final, by Stdmods.abstract_key
   (a class by its key with an empty method name), for Decl.overrides. *)
let final_methods : (string, unit) Hashtbl.t = Hashtbl.create 8
let override_methods : (string, unit) Hashtbl.t = Hashtbl.create 8
let final_classes : (string, unit) Hashtbl.t = Hashtbl.create 8

(* the alias a top-level statement defines, if it is one (W.type_alias) *)
let type_alias = W.type_alias

(* The module's type aliases, after its Enums and classes, which they may name: the reachable
   ones ([ordered]) and every alias of a Literal (an annotation may name one the loader did not
   see as used). *)
let declare_aliases menv ~ordered (body : A.stmt list) =
  (* (a type statement's value is read only where a type is asked of it, so it may name aliases below it: those first) *)
  let lazily (s : A.stmt) = match s.s with A.AnnAssign (_, ann, _, _) -> ann.loc = A.type_statement | _ -> false in
  let named = List.filter_map (fun (s : A.stmt) -> Option.map (fun (n, _) -> (n, s)) (type_alias body s)) body in
  let begun = ref [] and declared = ref [] in
  let rec declare (s : A.stmt) =
    if not (List.memq s !begun) then begin
      begun := s :: !begun;
      match type_alias body s with
      | Some (n, v) when List.memq s ordered || (match v.desc with A.Subscript ({ desc = A.Name ("Literal", _); _ }, _) -> true | _ -> false) ->
        (match s.s with
         | A.AnnAssign (_, ann, _, _) when Hashtbl.find_opt menv.globals "TypeAlias" <> Some (GTyping "TypeAlias") && ann.loc <> A.no_loc && not (lazily s) ->
           error ann.loc "TypeAlias needs `from typing import TypeAlias`"
         | _ -> ());
        (* the names it reads when CPython runs it: a class or an alias defined below is a
           NameError there (a string is read only by type checkers) *)
        let rec after = function
          | [] -> []
          | (st : A.stmt) :: rest when st == s -> rest
          | _ :: rest -> after rest in
        let later = if lazily s then [] else List.filter_map (fun (st : A.stmt) ->
            match st.s with
            | A.ClassDef c -> Some c.cname
            | _ -> Option.map fst (type_alias body st)) (after body) in
        let rec reads (x : A.expr) =
          match x.desc with
          | A.Name (m, _) when m = n -> error x.loc "the alias %s names itself: a recursive type alias is not supported" n
          | A.Name (m, _) when lazily s && (match Option.bind (List.assoc_opt m named) (fun d -> if List.memq d !declared then None else Some d) with
              | Some d -> List.memq d !begun
              | None -> false) ->
            error x.loc "the alias %s names %s, which names it: a recursive type alias is not supported" n m
          | A.Name (m, _) when lazily s && List.mem_assoc m named -> declare (List.assoc m named)
          | A.Name (m, _) when List.mem m later ->
            error x.loc "%s is defined below this alias: CPython raises NameError here (move the alias below it, or quote the type)" m
          | A.Constant (A.Str text) ->
            (* a recursive alias in a string, `Tree = list["Tree"]` *)
            let words = String.split_on_char ' ' (String.map (fun ch -> if ch = '_' || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') then ch else ' ') text) in
            if List.mem n words then error x.loc "the alias %s names itself: a recursive type alias is not supported" n
          | _ -> List.iter reads (W.children x) in
        reads v;
        let t = ann_ty menv (A.as_hint v) in
        if t = TNone then error v.loc "an alias of None is not supported: write None";
        declared := s :: !declared;
        Hashtbl.replace menv.globals n (GAlias t)
      | _ -> ()
    end in
  List.iter declare body

(* @overload (from typing) *)
(* the decorators apart: a standard module's @cpp(...), and the others *)
let split_cpp (ds : A.expr list) =
  let cpp, _ = Stdmods.split_cpp (List.map A.to_syntax ds) in
  (cpp, if cpp = None then ds else List.filter (fun d -> not (Stdmods.is_cpp_decorator (A.to_syntax d))) ds)

let is_overload_dec d = Syntax.Overloads.is_overload (A.to_syntax d)

(* What CPython runs when it imports the module, of every definition (reachable or not):
   module-level statements, class bodies, decorators, defaults. Only imports, definitions,
   constants, pure values and the main guard may be there. *)
let module_shape ?(type_checking = false) (body : A.stmt list) =
  (* the last def of an overloaded name is its implementation *)
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname (s, f) | _ -> ()) body;
  Hashtbl.iter (fun name ((s : A.stmt), (f : A.funcdef)) ->
      if List.exists is_overload_dec f.decorators then
        error s.sloc "the overloads of %s need an implementation: a def of it without @overload after them" name) last;
  (* a function defined again (CPython keeps the later def; mypy --strict rejects it,
     [no-redef], as for a method in a class body below); overloads are answered above *)
  let plain_def (s : A.stmt) = match s.s with A.FunctionDef f when not (List.exists is_overload_dec f.decorators) -> Some f.fname | _ -> None in
  ignore (List.fold_left (fun seen (s : A.stmt) ->
      match plain_def s with
      | Some n ->
        (match List.assoc_opt n seen with
         | Some (first : A.stmt) ->
           error s.sloc "%s is defined twice in this module (first on line %d): CPython keeps the later def, and mypy --strict rejects it too (no-redef); rename one, or remove the earlier"
             n first.sloc.line
         | None -> (n, s) :: seen)
      | None -> seen) [] body);
  let pure = W.pure_expr ~cast:(fun n -> fixed_of_name n <> None) in
  let known_decorator (d : A.expr) =
    match d.desc with
    | A.Name (("dataclass" | "final"), _) | A.Call ({ desc = A.Name ("dataclass", _); _ }, [], _) -> ()
    | _ -> error d.loc "this decorator would run at import time; only @dataclass and @final are supported"
  in
  let defaults (f : A.funcdef) =
    (* what would run at import time; the shapes pure_expr lets through are checked again with
       the signature *)
    List.iter check_builtin_default (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
    List.iter (fun (d : A.expr) -> if not (pure d) then check_default d) f.fargs.defaults;
    List.iter (fun d -> match d with Some (d : A.expr) when not (pure d) -> check_default d | _ -> ()) f.fargs.kw_defaults
  in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> ()
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.FunctionDef f when List.exists is_overload_dec f.decorators ->
        (* an overload's signature: its defaults are `...` *)
        List.iter (fun (d : A.expr) -> if not (is_overload_dec d) then error d.loc "an overload takes only the @overload decorator") f.decorators
      | A.FunctionDef f ->
        List.iter (fun d -> if not (is_claim d) then error d.A.loc "function decorators are not supported yet")
          (snd (split_cpp f.decorators));
        defaults f
      | A.ClassDef c ->
        List.iter known_decorator c.cdecorators;
        let enum = match c.bases with [ { desc = S.Name ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag"); _ } ] -> true | _ -> false in
        let class_own = W.assigned_names c.cbody in
        List.iter (fun n -> Hashtbl.replace class_own n ()) (W.other_bindings c.cbody);
        List.iteri (fun j (st : A.stmt) ->
            match st.s with
            | A.Expr { desc = A.Constant (A.Str _); _ } when j = 0 -> ()
            | A.Assign ([ { desc = A.Name _; _ } ], _) when enum -> ()   (* members: checked by enum_decl *)
            | A.Pass -> ()
            | (A.Assign ([ { desc = A.Name ("__slots__", _); _ } ], _) | A.AnnAssign ({ desc = A.Name ("__slots__", _); _ }, _, Some _, _)) when not enum -> ()   (* declare_slots *)
            | A.AnnAssign (_, _, None, _) -> ()
            | A.AnnAssign (_, _, Some { desc = A.Call ({ desc = A.Name ("field", _); _ }, _, kws); _ }, _) ->
              (* dataclasses.field(...): a default made by a function (default_factory: a name or
                 a lambda) is called later, by __init__ *)
              List.iter (fun (k : A.keyword) ->
                  match (k.arg, k.value.desc) with
                  | Some "default_factory", (A.Name _ | A.Lambda _) -> ()
                  | Some "metadata", A.Dict (ks, vs) ->
                    (* constants only (N5), checked again where the checker resolves them *)
                    List.iter (fun (x : A.expr) -> if not (pure x) then error x.loc "a metadata value must be a constant")
                      (List.filter_map Fun.id ks @ vs)
                  | _ -> if not (pure k.value) then error k.value.loc "a field default must be a constant") kws
            | A.AnnAssign (_, ann, Some _, _) when Class_consts.mark_of ann <> None -> ()
            | A.AnnAssign (_, _, Some v, _) -> if not (pure v) then error v.loc "a field default must be a constant"
            | A.FunctionDef f ->
              (* an Enum's static and class methods and properties: their decorators are known *)
              let known (d : A.expr) =
                (enum && (match d.desc with A.Name (("staticmethod" | "classmethod" | "property"), _) -> true | _ -> false))
                || (match d.desc with A.Name (("abstractmethod" | "abc.abstractmethod"), _) -> true | _ -> false)
                || (match d.desc with A.Name (("property" | "staticmethod" | "classmethod"), _) -> true | _ -> false) in
              (* a script class's read-only property: a getter of self alone, not a dunder *)
              if not enum then
                List.iter (fun (d : A.expr) ->
                    match d.desc with
                    | A.Name (("staticmethod" | "classmethod" as k), _) ->
                      if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error d.loc "a @%s named %s is not supported" k f.fname;
                      if List.length (List.filter (fun (d : A.expr) -> match d.desc with A.Name (("staticmethod" | "classmethod" | "property"), _) -> true | _ -> false) f.decorators) > 1 then
                        error d.loc "a method decorated with two of @staticmethod, @classmethod and @property is not supported"
                    | A.Name ("property", _) ->
                      if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error d.loc "a property named %s is not supported" f.fname;
                      (match f.fargs.args with
                       | [ { name = "self"; _ } ] when f.fargs.vararg = None && f.fargs.kwarg = None && f.fargs.kwonlyargs = [] -> ()
                       | _ -> error st.sloc "a property's getter takes self alone")
                    | A.Attribute ({ desc = A.Name (p, _); _ }, "setter") ->
                      if p <> f.fname then error st.sloc "@%s.setter decorates a method of another name, %s: not supported (def %s)" p f.fname p;
                      let getter (g : A.stmt) = match g.s with
                        | A.FunctionDef g -> g.fname = p && List.exists (fun (d : A.expr) -> A.is_name "property" d) g.decorators
                        | _ -> false in
                      if not (List.exists getter (List.filteri (fun i _ -> i < j) c.cbody)) then
                        error d.loc "@%s.setter needs the @property %s before it in the same class" p p;
                      if List.length f.decorators > 1 then error d.loc "a property's setter takes no other decorator";
                      (match f.fargs.args with
                       | [ { name = "self"; _ }; _ ] when f.fargs.posonlyargs = [] && f.fargs.vararg = None && f.fargs.kwarg = None && f.fargs.kwonlyargs = [] && f.fargs.defaults = [] -> ()
                       | _ -> error st.sloc "a property's setter takes self and one value")
                    | A.Attribute ({ desc = A.Name _; _ }, "deleter") -> error d.loc "a property's deleter is not supported yet"
                    | _ -> ()) f.decorators;
              let setter (d : A.expr) = (not enum) && (match d.desc with A.Attribute ({ desc = A.Name _; _ }, "setter") -> true | _ -> false) in
              List.iter (fun d -> if not (is_claim d) && not (known d) && not (setter d) then error d.A.loc "method decorators are not supported yet") f.decorators;
              (* CPython evaluates a method's default in the class body, where the class's own
                 names (a field's default, a method) hide the module's *)
              let rec own_read (x : A.expr) =
                match x.desc with
                | A.Name (n, _) when Hashtbl.mem class_own n -> Some n
                | _ -> List.find_map own_read (W.children x) in
              List.iter (fun (d : A.expr) ->
                  Option.iter (fun n ->
                      error d.loc "this default reads %s, which the class body binds: CPython reads the class's %s here (a method's default is evaluated in the class body, when the def runs); not supported yet: give the value a module-level name the class does not bind" n n)
                    (own_read d))
                (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
              defaults f
            | _ -> error st.sloc "this statement in a class body would run at import time; it is not supported") c.cbody
      | _ when type_alias body s <> None -> ()
      (* an assignment to anything but names (`a, b = ...`, `T[k] = v`): a statement of the top *)
      | A.Assign (ts, _) when List.exists (fun (t : A.expr) -> match t.desc with A.Name _ -> false | _ -> true) ts -> ()
      (* a module variable, computed by the module's initialisation; an import of one of the
         program's modules, which runs that one's *)
      | _ when W.is_module_var s || W.marker_module s <> None -> ()
      (* `x: T` alone: the type of the variable that another statement of the top assigns *)
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _)
        when List.exists (fun (t : A.stmt) -> t != s && t.sloc.line < s.sloc.line && (match t.s with A.AnnAssign ({ desc = A.Name (m, _); _ }, _, _, _) -> m = n | _ -> false)) body ->
        error s.sloc "Name \"%s\" already defined: its type is written once" n
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _) when Hashtbl.mem (W.assigned_names (List.filter (fun t -> t != s) body)) n -> ()
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, None, _) ->
        error s.sloc "module variable %s has no value: give it one (%s: T = ...), here or in a later statement of the module's top" n n
      | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) ->
        if not (pure v || W.float_special v <> None) then error v.loc "a module-level value must be a constant expression"
      | A.If _ when W.is_main_guard s <> None -> ()
      (* `if TYPE_CHECKING:`: checked for types, not run; the loader bound its imports *)
      | A.If _ when type_checking && W.type_checking_block s <> None ->
        List.iter (fun (st : A.stmt) ->
            match st.s with
            | A.Import _ | A.ImportFrom _ -> ()
            | _ -> error st.sloc "an `if TYPE_CHECKING:` block may hold imports only yet") (Option.get (W.type_checking_block s))
      (* a statement of the module's top: the initialisation runs it (Check.module_init) *)
      | _ when W.is_module_statement ~first:(i = 0) s -> ()
      | _ -> error s.sloc "this statement at module level is not supported") body

(* The kind of Enum a class is, by its base (Enum, IntEnum, StrEnum, Flag, IntFlag): None
   for a class that is not one. *)
let enum_kind_of menv (c : A.classdef) =
  match c.bases with
  | [ { desc = S.Name b; _ } ] -> (
    match Hashtbl.find_opt menv.globals b with
    | Some (GTyping "Enum") -> Some EPlain
    | Some (GTyping "IntEnum") -> Some EIntEnum
    | Some (GTyping "StrEnum") -> Some EStrEnum
    | Some (GTyping "Flag") -> Some EFlag
    | Some (GTyping "IntFlag") -> Some EIntFlag
    | _ -> None)
  | _ -> None

(* class Color(Enum): RED = 1 ... Members are int or str literals, or auto() (the
   previous int value plus one, from 1; in a StrEnum the member's name in lower case; in a
   Flag the next power of two); a Flag's may also combine earlier members (RW = R | W). A
   name with an earlier member's value is an alias of it. Its methods come back as
   definitions, checked as functions later, with their kind. *)
let enum_decl menv ~check_value (c : A.classdef) (s : A.stmt) : enum_ * (A.stmt * string) list =
  if c.keywords <> [] then error s.sloc "class keywords are not supported";
  List.iter (fun (d : A.expr) -> error d.loc "decorators on an Enum are not supported yet") c.cdecorators;
  let ekind = Option.value (enum_kind_of menv c) ~default:EPlain in
  let flag = ekind = EFlag || ekind = EIntFlag in
  let methods = ref [] in
  let members = ref [] and aliases = ref [] in
  let last_int = ref 0L in
  List.iteri (fun i (st : A.stmt) ->
      match st.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Pass -> ()
      | A.Assign ([ { desc = A.Name (n, _); loc } ], v) ->
        if n <> "" && n.[0] = '_' then error loc "Enum members starting with _ are not supported";
        if n = "mro" then error loc "invalid enum member name(s) 'mro' (CPython raises ValueError)";
        let rec flag_value (e : A.expr) =
          (* R | W of earlier members, or ints *)
          match e.desc with
          | A.BinOp (a, A.BitOr, b) -> (
            match (flag_value a, flag_value b) with Some x, Some y -> Some (Int64.logor x y) | _ -> None)
          | A.Name (m, _) -> (
            match List.assoc_opt m !members with
            | Some (EInt k) -> Some k
            | _ -> Option.map (fun k -> match snd (List.nth !members k) with EInt x -> x | EStr _ -> 0L) (List.assoc_opt m !aliases))
          | A.Constant (A.Int t) -> Int64.of_string_opt t
          | _ -> None in
        (* (a member is a machine integer, whatever the size of int) *)
        let held k =
          if Syntax.Int_mode.fits k then EInt k
          else error v.loc "the Enum member %s is past the %d bits of an int (int = %d)" n (Syntax.Int_mode.word_bits ()) (Syntax.Int_mode.word_bits ()) in
        let past () = error v.loc "auto() passes the %d bits of an Enum member's value" (Syntax.Int_mode.word_bits ()) in
        let value =
          match v.desc with
          | A.Constant (A.Str x) -> EStr x
          | A.Call ({ desc = A.Name ("auto", _); _ }, [], []) when Hashtbl.find_opt menv.globals "auto" = Some (GTyping "auto") ->
            if ekind = EStrEnum then EStr (String.lowercase_ascii n)
            else if flag then begin
              (* the power of two above every value so far *)
              let top = List.fold_left (fun acc (_, x) -> match x with EInt k -> max acc k | EStr _ -> acc) 0L !members in
              let rec next p = if Int64.compare p top > 0 then p else if Int64.compare p 0L < 0 || not (Syntax.Int_mode.fits (Int64.shift_left p 1)) || Int64.compare (Int64.shift_left p 1) 0L < 0 then past () else next (Int64.shift_left p 1) in
              EInt (next 1L)
            end
            else if !last_int = Syntax.Int_mode.max_value () then past ()
            else EInt (Int64.add !last_int 1L)
          | A.Constant (A.Int t) when (match Int64.of_string_opt t with Some k -> not (Syntax.Int_mode.fits k) | None -> false) -> held (Int64.of_string t)
          | _ when flag && flag_value v <> None -> held (Option.get (flag_value v))
          | _ -> (
            let x = (try Some (check_value v) with Syntax.Diag.Error _ -> None) in
            match Option.bind x const_int with
            | Some k -> EInt k
            | None -> error v.loc "an Enum member's value must be an int or str literal, or auto()")
        in
        (match (ekind, value) with
         | EIntEnum, EStr _ -> error v.loc "an IntEnum's values must be ints"
         | EStrEnum, EInt _ -> error v.loc "a StrEnum's values must be strs"
         | (EFlag | EIntFlag), EStr _ -> error v.loc "a Flag's values must be ints"
         | (EFlag | EIntFlag), EInt k when Int64.compare k 0L < 0 -> error v.loc "a negative Flag value is not supported"
         | _ -> ());
        (match value with EInt k -> last_int := k | EStr _ -> ());
        (match !members with
         | (_, first) :: _ -> (
           match (first, value) with
           | EInt _, EStr _ | EStr _, EInt _ -> error v.loc "an Enum's values must be all ints or all strs yet"
           | _ -> ())
         | [] -> ());
        if List.mem_assoc n !members || List.mem_assoc n !aliases then error loc "%s is defined twice" n;
        (match List.find_index (fun (_, w) -> w = value) !members with
         | Some k -> aliases := !aliases @ [ (n, k) ]   (* an alias: the member with this value *)
         | None -> members := !members @ [ (n, value) ])
      | A.FunctionDef f ->
        let kind = match f.decorators with
          | [] -> "method"
          | [ { desc = A.Name ((("staticmethod" | "classmethod" | "property") as k), _); _ } ] -> k
          | d :: _ -> error d.loc "this decorator on an Enum's method is not supported" in
        if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then begin
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then
            error st.sloc "%s in an Enum is not supported yet (__str__ and __repr__ are)" f.fname;
          if kind <> "method" || List.length f.fargs.args <> 1 || (match f.returns with Some { desc = S.Name "str"; _ } -> false | _ -> true) then
            error st.sloc "%s must be `def %s(self) -> str`" f.fname f.fname
        end;
        if List.mem f.fname [ "_missing_"; "_generate_next_value_" ] then   (* (Enum calls it by itself) *)
          error st.sloc "%s in an Enum is not supported yet" f.fname;
        if f.fname = "name" || f.fname = "value" then error st.sloc "a method named %s would hide the member's %s" f.fname f.fname;
        (match (kind, f.fargs.args) with
         | ("method" | "property"), { name = "self"; annotation = None; _ } :: rest ->
           if kind = "property" && rest <> [] then error st.sloc "a property takes only self"
         | "classmethod", { name = "cls"; annotation = None; _ } :: _ -> ()
         | "classmethod", _ -> error st.sloc "a class method takes cls first"
         | "staticmethod", _ -> ()
         | _ -> error st.sloc "an Enum's method takes self first");
        if List.exists (fun ((m : A.stmt), _) -> match m.s with A.FunctionDef g -> g.fname = f.fname | _ -> false) !methods then
          error st.sloc "%s is defined twice" f.fname;
        methods := !methods @ [ (st, kind) ]
      | _ -> error st.sloc "only members (NAME = value) and methods are supported in an Enum yet") c.cbody;
  if !members = [] then error s.sloc "an Enum without members is not supported";
  ({ ename = c.cname; eloc = s.sloc; members = !members; edoc = W.docstring c.cbody; ekind; emethods = []; emod = !cur_mod;
     ealiases = !aliases; estatics = []; eprops = []; estr = None; erepr = None }, !methods)

(* -- a module's declarations ------------------------------------------------------ *)

(* The Enums among a module's reachable definitions [ordered], declared (before the classes,
   so that annotations can name them); each comes back with its methods, which are checked
   as functions later. *)
let declare_enums menv ~check_value (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c <> None ->
        let en, ms = enum_decl menv ~check_value c s in
        Hashtbl.replace menv.globals c.cname (GEnum en);
        Some (en, ms)
      | _ -> None) ordered

(* The other classes: made, so that annotations can name them; filled in by class_header and
   class_members. *)
let declare_classes menv mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c = None ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; cloc = s.sloc; fields_done = false;
                                                      doc = W.docstring c.cbody; cmod = mod_name; tparams = c.ctype_params } in
        Hashtbl.replace menv.globals c.cname (GClass cls);
        all_classes := cls :: !all_classes;
        Some (cls, c, s)
      | _ -> None) ordered

(* The names of each class's `__slots__ = (...)`, mangled, by module and class. What an object holds stays as it is:
   what CPython refuses of such a class is refused when compiling (declare_slots, check_slots). *)
let slots : (string * string, string list) Hashtbl.t = Hashtbl.create 8

let slots_value (s : A.stmt) = match s.s with
  | A.Assign ([ { desc = A.Name ("__slots__", _); _ } ], v) | A.AnnAssign ({ desc = A.Name ("__slots__", _); _ }, _, Some v, _) -> Some v
  | _ -> None

let declared_slots (c : cls) = let g = generic_of c in Hashtbl.find_opt slots (g.cmod, g.cname)

(* What a class with slots has of its own by them: `__slots__`, and a descriptor for each *)
let slot_names (c : cls) =
  let g = generic_of c in
  match declared_slots g with
  | Some ns -> "__slots__" :: ns
  | None -> if g.dslots then "__slots__" :: List.map (fun (f : field) -> f.fname) g.dfields else []

(* Whether an object of [c] has a __dict__: a class above it, or it, says no slots (typing's Protocol and
   Generic and abc's ABC do) *)
let rec has_dict (c : cls) =
  let g = generic_of c in
  let bare = g.ckind = CKProtocol || (g.cname = "ABC" && Stdmods.is_std_module g.cmod) in
  g.chost <> None || g.cbuiltin
  || (declared_slots g = None && not g.dslots && not bare)
  || (match g.base with Some b -> has_dict b | None -> false)

(* Whether an object of [c], or of a class below it, has a __dict__ *)
let rec family_has_dict (c : cls) = has_dict c || List.exists family_has_dict (generic_of c).subclasses

let declare_slots (cls : cls) (c : A.classdef) =
  let key = (cls.cmod, cls.cname) in
  Hashtbl.remove slots key;
  (* (dynamic code's is a class attribute as well: Dynamic.class_attrs) *)
  match List.filter_map (fun s -> Option.map (fun v -> (s, v)) (slots_value s)) c.cbody with
  | [] -> ()
  | _ :: ((s : A.stmt), _) :: _ -> error s.sloc "__slots__ is given twice in class %s" cls.cname
  | [ (st, v) ] ->
    if cls.ckind <> CKPlain then error st.sloc "__slots__ in a NamedTuple, a TypedDict or a Protocol is not supported";
    let name (e : A.expr) = match e.desc with
      | A.Constant (A.Str n) -> (n, e.loc)
      | _ -> error e.loc "__slots__ takes a tuple or a list of names written out, or one name" in
    let names = match v.desc with
      | A.Tuple xs | A.List xs | A.Set xs -> List.map name xs
      | _ -> [ name v ] in
    let identifier n =
      let n = Syntax.Own_member.unmarked n in
      n <> "" && not (n.[0] >= '0' && n.[0] <= '9')
      && String.for_all (fun ch -> ch = '_' || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || Char.code ch >= 128) n in
    let bound = W.assigned_names (List.filter (fun s -> slots_value s = None && (match s.A.s with A.AnnAssign (_, _, None, _) -> false | _ -> true)) c.cbody) in
    List.iter (fun n -> Hashtbl.replace bound n ()) (W.other_bindings c.cbody);
    let names = List.map (fun (n, loc) ->
        if not (identifier n) then error loc "__slots__ must be identifiers (CPython raises TypeError)";
        if n = "__dict__" || n = "__weakref__" then error loc "%s in __slots__ is not supported yet" n;
        let m = Syntax.Mangle.mangle cls.cname n in
        if Hashtbl.mem bound m then error loc "'%s' in __slots__ conflicts with class variable (CPython raises ValueError)" m;
        m) names in
    if cls.dslots then error st.sloc "%s already specifies __slots__ (CPython raises TypeError): leave out slots=True or __slots__" cls.cname;
    Hashtbl.replace slots key names;
    cls.dslots <- true

(* Once the fields of [c] are known: one that no __slots__ of the class or above it names cannot be assigned *)
let check_slots (c : cls) =
  let c = generic_of c in
  if declared_slots c <> None && not (has_dict c) then
    List.iter (fun (f : field) ->
        let named (k : cls) =
          let g = generic_of k in
          match declared_slots g with Some ns -> List.mem f.fname ns | None -> g.dslots && List.exists (fun (h : field) -> h.fname = f.fname) g.fields in
        if not (List.exists named (c :: strict_ancestors c)) then
          error f.floc "%s is not in the __slots__ of %s: assigning it raises AttributeError ('%s' object has no attribute '%s' and no __dict__ for setting new attributes)"
            f.fname c.cname c.cname f.fname) c.fields

(* The dataclasses declared with unsafe_hash=True and with kw_only=True. *)
let dc_unsafe_hash : cls list ref = ref []
let dc_kw_only : cls list ref = ref []
(* ... of match_args=False: no __match_args__ of its own *)
let dc_no_match_args : cls list ref = ref []

(* `class IntBox(Box[int])`, `class Pair[T](Box[list[T]])`: the base is the instance the class names.
   A type parameter of the class and one of a generic class above it may share a name only where they
   are the same type (`class Sub[T](Box[T])`), since a member's type names its class's (Types.member_ty). *)
let generic_base menv (cls : cls) loc (b : S.expr) =
  let saved = fctx.type_vars and saved_b = fctx.type_bounds in
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
  fctx.type_bounds <- type_param_bounds menv cls.tparams;
  as_base := true;
  let t = Fun.protect ~finally:(fun () -> as_base := false; fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> ann_ty menv b) in
  match t with
  (* (a generic Protocol's instance, as a Protocol by its name) *)
  | TClass i when Types.instance_of_protocol i <> None -> cls.base <- Some i   (* (class_header leaves it out) *)
  | TClass ({ origin = Some g; _ } as i) ->
    if maker g <> None then error loc "deriving from %s is not supported: the arguments of its call choose its type parameter; hold one in a field" g.cname;
    if g == cls then error loc "%s cannot derive from itself" cls.cname;
    if g.ckind <> CKPlain then error loc "deriving from %s is not supported" (ty_name t);
    cls.base <- Some i;
    let named = Hashtbl.create 4 in
    let note n t =
      match Hashtbl.find_opt named n with
      | Some u when not (equal_ty t u) ->
        error loc "the type parameter %s names %s in one class of %s's chain and %s in another: not supported yet; give the type parameter of %s another name"
          n (ty_name t) cls.cname (ty_name u) cls.cname
      | _ -> Hashtbl.replace named n t in
    List.iter (fun (p : A.type_param) -> note p.tname (TVar p.tname)) cls.tparams;
    List.iter (fun (k : cls) ->
        if k.origin <> None then List.iter2 (fun (p : A.type_param) a -> note p.tname a) (generic_of k).tparams k.targs) (i :: strict_ancestors i)
  | t -> error loc "deriving from %s is not supported" (ty_name t)

(* The Protocols a Protocol names beside Protocol itself (`class ReadSeeker(Reader, Seeker, Protocol)`), with their
   places: it has the members of all of them (protocol_members) *)
let protocol_bases : (cls * (cls * A.loc) list) list ref = ref []

(* A class's base and decorators (@dataclass, @dataclass(frozen=True, order=True, ...)). *)
(* The Protocols that a class which is none names among its bases: the file, the place, the class and the Protocol. Lifetime: a load *)
let named_protocols : (string * A.loc * cls * cls) list ref = ref []

(* The methods that a class leaves out of a Protocol it names, whose bodies there give nothing: abstract ones of its own, so that an
   object of it cannot be made and a class below may have them, as mypy takes it. One that returns None is there as CPython's is. *)
let leave_out (cls : cls) =
  if not (Hashtbl.mem Types.dynamic_mods cls.cmod) then
    List.iter (fun (_, _, k, (p : cls)) ->
        if k == cls then List.iter (fun (pm : meth) ->
            if find_method cls pm.mname = None then begin
              let params = List.map (fun (q : param) -> { q with pvar = new_var q.pname q.pty }) pm.msig.params in
              let mast = if pm.msig.ret = TNone then { pm.mast with body = [ { A.s = A.Pass; sloc = pm.mloc } ] } else pm.mast in
              cls.methods <- cls.methods @ [ { pm with mcls = cls; mast; msig = { pm.msig with params }; moverrides = []; mvirtual = false } ];
              if pm.msig.ret <> TNone then begin
                Hashtbl.replace Stdmods.abstract (Stdmods.abstract_key cls pm.mname) ();
                Hashtbl.replace Stdmods.left_out (Stdmods.abstract_key cls pm.mname) p.cname
              end
            end) p.methods) (List.rev !named_protocols)

(* Where an object of a class that names Protocols, or of one below it, is made (Check.construct): it must have their attributes *)
let made_of_named : (string * A.loc * cls) list ref = ref []
let note_made loc (c : cls) =
  let rec named (k : cls) = List.exists (fun (_, _, x, _) -> x == generic_of k) !named_protocols || (match k.base with Some b -> named b | None -> false) in
  if !named_protocols <> [] && named c then made_of_named := (!Syntax.Diag.file, loc, c) :: !made_of_named

let named_protocol menv (b : S.expr) = match b.desc with
  | S.Name n -> Hashtbl.find_opt menv.globals n = Some (GTyping "Protocol")
  | _ -> false
let class_header menv (cls, (c : A.classdef), (s : A.stmt)) =
  let structural = match c.bases with
    | [ { desc = S.Name b; _ } ] -> (
      match Hashtbl.find_opt menv.globals b with
      | Some (GTyping ("NamedTuple" | "TypedDict" | "Protocol" as k)) -> Some k
      | _ -> None)
    | bs when List.length bs > 1 && List.exists (named_protocol menv) bs -> Some "Protocol"
    | _ -> None in
  (* (below one of its own module: Syntax.Typing_forms) *)
  (match c.bases with
   | [ { desc = S.Name b; loc } ] when (match Hashtbl.find_opt menv.globals b with Some (GClass bc) -> bc != cls && is_typeddict bc | _ -> false) ->
     error loc "a TypedDict below %s, one of another module or one defined after it, is not supported yet: write its keys here too" b
   | _ -> ());
  if c.keywords <> [] && structural <> Some "TypedDict" then if !Dynamic.hooks_found then raise Class_consts.Load_again else error s.sloc "class keywords (metaclasses) are not supported";
  (match structural with
   | Some k ->
     if c.ctype_params <> [] && k <> "Protocol" then error s.sloc "a generic %s is not supported yet" k;
     List.iter (fun (d : A.expr) -> error d.loc "a decorator on a %s is not supported" k) c.cdecorators;
     (match k with
      | "NamedTuple" ->
        (* a frozen dataclass that is also a tuple (COMPILER.md, "Structural types") *)
        cls.ckind <- CKNamedTuple; cls.dataclass <- true; cls.frozen <- true
      | "Protocol" ->
        cls.ckind <- CKProtocol;
        let note_traits (t : Types.traits) =
          let k = (cls.cmod, cls.cname) in
          let u = Option.value (Hashtbl.find_opt Types.protocol_traits k) ~default:Types.no_traits in
          Hashtbl.replace Types.protocol_traits k { ordered = t.ordered || u.ordered; hashed = t.hashed || u.hashed; numeric = false } in
        Hashtbl.remove Types.protocol_traits (cls.cmod, cls.cname);   (* (a program compiled before) *)
        let above = List.filter_map (fun (b : S.expr) ->
            if named_protocol menv b then None
            else match b.desc with
              | S.Name _ when Types.traits_of menv.globals b <> Types.no_traits
                              && (match b.desc with S.Name n -> (match Hashtbl.find_opt menv.globals n with Some (GClass _) -> false | _ -> true) | _ -> false) ->
                if (Types.traits_of menv.globals b).numeric then error b.loc "Numeric among a Protocol's bases is not supported yet: it is the bound of a type parameter alone";
                note_traits (Types.traits_of menv.globals b);
                None
              | S.Name n -> (match Hashtbl.find_opt menv.globals n with
                  | Some (GClass p) when p != cls ->
                    if is_protocol p then note_traits (Types.traits_of menv.globals b);
                    Some (p, b.loc)
                  | _ -> error b.loc "a Protocol's bases are Protocols: %s is not one" n)
              | S.Subscript ({ desc = S.Name n; _ }, _) when (match Hashtbl.find_opt menv.globals n with Some (GClass p) -> is_protocol p && p.tparams <> [] | _ -> false) ->
                let saved = fctx.type_vars and saved_b = fctx.type_bounds in
                fctx.type_vars <- List.map (fun (t : S.type_param) -> t.tname) cls.tparams;
                fctx.type_bounds <- type_param_bounds menv cls.tparams;
                as_base := true;
                (match Fun.protect ~finally:(fun () -> as_base := false; fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> ann_ty menv b) with
                 | TClass p -> Some (p, b.loc)
                 | _ -> None)
              | _ -> error b.loc "a Protocol's base is the name of a Protocol, or a generic one with its type arguments") c.bases in
        if above <> [] then protocol_bases := (cls, above) :: !protocol_bases
      | _ ->
        let total = List.fold_left (fun _ (kw : A.keyword) ->
            match (kw.arg, kw.value.desc) with
            | Some "total", A.Constant (A.Bool b) -> b
            | _ -> error kw.kloc "only total=True or total=False is supported on a TypedDict") true c.keywords in
        (* the keys not required, filled in by class_members: all of them when total=False
           (marked by the empty name until then) *)
        cls.ckind <- CKTypedDict (if total then [] else [ "" ]);
        (* its keys are fields, made by its constructor (dict syntax), printed and compared as
           a dict: the dataclass machinery with a repr, an __eq__ and a constructor of its own *)
        cls.dataclass <- true)
   | None ->
  (* `class File(Reader, Source[str])`, Reader and Source Protocols: what CPython's class takes of them is their methods, which have no
     body here; so they are no bases, and the class is checked to have what they ask for (check_protocol_calls) *)
  let is_named_protocol (b : S.expr) = match b.desc with
    | S.Name n | S.Subscript ({ desc = S.Name n; _ }, _) -> (match Hashtbl.find_opt menv.globals n with Some (GClass p) -> is_protocol p && p != cls | _ -> false)
    | _ -> false in
  let protocols, bases = List.partition is_named_protocol c.bases in
  List.iter (fun (b : S.expr) ->
      let p = match b.desc with
        | S.Subscript _ -> generic_base menv cls b.loc b; let p = cls.base in cls.base <- None; p
        | _ -> (match ann_ty menv b with TClass p -> Some p | _ -> None) in
      Option.iter (fun p -> named_protocols := (!Syntax.Diag.file, b.loc, cls, p) :: !named_protocols) p) protocols;
  (match bases with
   | [] -> ()
   | [ { desc = S.Name b; loc } ] -> (
     match Hashtbl.find_opt menv.globals b with
     | Some (GClass bc) ->
       let rec reaches (k : cls) = k == cls || (match k.base with Some x -> reaches x | None -> false) in
       if reaches bc then error loc "%s cannot derive from itself" cls.cname;
       if bc.tparams <> [] then
         error loc "the generic class %s needs its type arguments here: %s[%s]" b b (String.concat ", " (List.map (fun (p : S.type_param) -> p.tname) bc.tparams));
       if Hashtbl.mem Types.dynamic_mods cls.cmod && cls.cmod <> Dynamic.enum_module && cls.cmod <> Syntax.Module_stores.re_flags && Dynamic.is_enum_base bc && not (Hashtbl.mem Dynamic.own_enums (!Syntax.Diag.file, cls.cname)) then
         error loc "an Enum derived from another module's (%s) is not supported in dynamic code yet: derive it from Enum" b;
       (* (by the names: a method that nothing is known to call is not declared) *)
       if not (Hashtbl.mem Types.dynamic_mods cls.cmod) then
         List.iter (fun (h, _) -> if Syntax.Attribute_hooks.above h bc.cname then
             error loc "a class of typed code below %s, which has a %s, is not supported yet: mark the module as dynamic code (# snakehead: mode=python)" b h)
           Syntax.Attribute_hooks.methods;
       cls.base <- Some bc
     | _ -> error loc "unknown base class %s" b)
   | [ ({ desc = S.Subscript _; loc } as b) ] -> generic_base menv cls loc b
   | _ -> error s.sloc "multiple inheritance is not supported");
  (match cls.base with Some b when not b.cbuiltin -> let b = generic_of b in b.subclasses <- b.subclasses @ [ cls ] | _ -> ());
  List.iter (fun (d : A.expr) ->
      cls.decorators <- cls.decorators @ [ d.loc ];
      match d.desc with
      | A.Name ("dataclass", _) -> cls.dataclass <- true
      | A.Name ("final", _) ->
        if Hashtbl.find_opt menv.globals "final" <> Some (GTyping "final") then error d.loc "@final needs `from typing import final`";
        Hashtbl.replace final_classes (Stdmods.abstract_key cls "") ()
      | A.Call ({ desc = A.Name ("dataclass", _); _ }, [], kws) ->
        cls.dataclass <- true;
        List.iter (fun (k : A.keyword) ->
            let flag () = match k.value.desc with
              | A.Constant (A.Bool b) -> b
              | _ -> error k.value.loc "@dataclass(%s=...) takes True or False" (Option.value k.arg ~default:"**") in
            match k.arg with
            | Some "frozen" -> cls.frozen <- flag ()
            | Some "eq" -> cls.deq <- flag ()
            | Some "order" -> cls.dorder <- flag ()
            | Some "repr" -> cls.drepr <- flag ()
            | Some "unsafe_hash" -> if flag () then dc_unsafe_hash := cls :: !dc_unsafe_hash
            | Some "kw_only" -> if flag () then dc_kw_only := cls :: !dc_kw_only
            (* __slots__ only keeps attributes outside the fields from being added, which the
               subset never does *)
            | Some "slots" -> cls.dslots <- flag ()   (* vars() of one is CPython's TypeError *)
            | Some "match_args" -> if not (flag ()) then dc_no_match_args := cls :: !dc_no_match_args
            | Some "init" -> cls.dnoinit <- not (flag ())
            | Some a -> error k.kloc "@dataclass(%s=...) is not supported" a
            | None -> error k.kloc "** arguments are not supported") kws
      | _ -> error d.loc "unsupported class decorator") c.cdecorators);
  declare_slots cls c;
  if cls.dorder && not cls.deq then error s.sloc "@dataclass(order=True) needs eq=True (CPython raises ValueError)";
  (* a generated __hash__ (an explicit one wins, class_members): eq and frozen, or unsafe_hash;
     a NamedTuple hashes as its tuple instead (Structural.nt_decls) *)
  cls.dhash <- cls.dataclass && cls.ckind = CKPlain && (List.memq cls !dc_unsafe_hash || (cls.deq && cls.frozen));
  (* the instances made of it already (a class above it derives from `Box[Item[int]]`) *)
  List.iter (fun (i : cls) ->
      if (match i.origin with Some g -> g == cls | None -> false) then begin
        i.base <- instance_base cls i.targs;
        i.dataclass <- cls.dataclass; i.frozen <- cls.frozen; i.deq <- cls.deq; i.dorder <- cls.dorder; i.drepr <- cls.drepr;
        i.dhash <- cls.dhash; i.dslots <- cls.dslots; i.dnoinit <- cls.dnoinit; i.ckind <- cls.ckind
      end) pctx.instances;
  if cls.dataclass && (match cls.base with Some b -> List.exists (fun (k : cls) -> k.origin <> None && k.dataclass) (b :: strict_ancestors b) | None -> false) then
    error s.sloc "a dataclass deriving from a generic dataclass is not supported yet"

(* The module's constants (NAME: Final = value of literals and constants); its other variables
   are the initialisation's (Check.module_init). *)
let declare_constants menv ~const mod_name (ordered : A.stmt list) =
  List.iter (fun (s : A.stmt) ->
      let define n v =
        let x = at_def_time (fun () -> unwiden (const menv v)) in   (* X: Final = i32(3): an i32 *)
        (* a str constant: one literal (of literals and other str constants joined by +), which
           each use reads as written there (Check.check_name) *)
        let rec text (e : expr) = match e.e with
          | Str s -> Some s
          | Arith (A.Add, a, b) -> (match (text a, text b) with Some a, Some b -> Some (a ^ b) | _ -> None)
          | _ -> None in
        let x = match (x.ty, text x) with
          | TStr, Some s -> mk (Str s) TStr x.loc
          | TStr, None -> error x.loc "a str constant must be a literal, or literals and str constants joined by +"
          | _ -> x in
        (* with big integers, a constant folds exactly: one past 64 bits is a BigInt, which the
           lowering writes into the program's data (Types.exact_int_const) *)
        let x =
          if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
            Option.value (exact_int_const x) ~default:x
          else x in
        (* a float past the largest one on the way (1e308 * 10): GCC and MSVC take no such constant expression, so its value is written *)
        let x =
          let passes = ref false in
          let seen f = if not (Float.is_finite f) then passes := true; f in
          let rec value (e : expr) = match e.e with
            | Float (f, _) -> f
            | Const k -> value k.kvalue
            | ToFloat i -> (match const_value i with Some v -> Int64.to_float v | None -> raise Exit)
            | Neg a -> -. (value a)
            | Arith (A.Add, a, b) -> let a = value a in seen (a +. value b)
            | Arith (A.Sub, a, b) -> let a = value a in seen (a -. value b)
            | Arith (A.Mult, a, b) -> let a = value a in seen (a *. value b)
            | _ -> raise Exit in
          if x.ty <> TFloat then x
          else match value x with
            | f when !passes -> mk (Float (f, Syntax.Pygram.ty_float_repr f)) TFloat x.loc
            | _ | exception Exit -> x in
        let kint = if x.ty = TInt then const_value x else None in
        (* an int constant is a constexpr std::int64_t: its value must fold (one past 64 bits
           wraps, Types.fold_int, with a warning; with big integers it is a BigInt). A
           fixed-width value read as an int is written as its C++ expression. *)
        let rec widens (e : expr) = match e.e with
          | Widen _ -> true
          | Arith (_, a, b) -> widens a || widens b
          | Neg a -> widens a
          | _ -> false in
        if x.ty = TInt && kint = None && not (widens x) && (match x.e with BigInt _ -> false | _ -> true) then
          error x.loc (if !Syntax.Int_mode.bigint then "constant expression does not fold to an int" else "constant expression does not fold to a 64-bit int");
        let k = { kname = n; kty = x.ty; kvalue = x; kint; kmod = mod_name; kruntime = None; kcls = None } in
        Hashtbl.replace menv.globals n (GConst k)
      in
      match s.s with
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, { desc = S.Name "Final"; _ }, Some v, _) when W.is_module_constant s -> define n v
      | _ when type_alias ordered s <> None -> ()
      | _ -> ()) ordered

(* What a dunder method must look like, and the methods a class may not define. *)
let check_special_method cls (s : A.stmt) (f : A.funcdef) (msig : signature) =
  if List.mem f.fname [ "__str__"; "__repr__" ] && (msig.params <> [] || msig.ret <> TStr) then
    error s.sloc "%s must be `def %s(self) -> str`" f.fname f.fname;
  (* the report of an uncaught exception and the traceback module call an exception class's own
     __str__ through a registration beside its descriptor, which a template has one of per
     instantiation (E3); so do str(e) and repr(e) where only the object tells the class *)
  if f.fname = "__str__" && cls.tparams <> [] && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a generic exception class's own __str__ is not supported by Snakehead yet: the report of an uncaught exception cannot call it (SPEC.md 4.2); define it on a class that is not generic";
  if f.fname = "__repr__" && cls.tparams <> [] && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a generic exception class's own __repr__ is not supported yet: repr(e) of a base class's variable cannot call it; define it on a class that is not generic";
  (* an exception in an f-string or format() shows its str() (Builtins.exc_text) *)
  if f.fname = "__format__" && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a __format__ of an exception class is not supported yet: an f-string and format() show an exception by its __str__";
  if f.fname = "__format__" && ((match msig.params with [ p ] -> p.pty <> TStr || p.pkind = KwOnly | _ -> true) || msig.ret <> TStr) then
    error s.sloc "__format__ must be `def __format__(self, spec: str) -> str`";
  if f.fname = "__post_init__" && not cls.dataclass then error s.sloc "__post_init__ outside a dataclass is never called";
  (* (Syntax.New_method knows the classes of one module) *)
  if f.fname = "__init__" && Option.bind cls.base (fun b -> find_method b Syntax.New_method.make) <> None then
    error s.sloc "__init__ of a class below %s, which has a __new__ and is another module's, is not supported yet"
      (Syntax.Made.written_name (Option.fold ~none:"" ~some:(fun (b : cls) -> b.cname) cls.base));
  (* its parameters are the InitVars, checked once the fields are known (dc_fields_of) *)
  if f.fname = "__post_init__" && msig.ret <> TNone then
    error s.sloc "__post_init__ must be annotated -> None";
  if f.fname = "__post_init__" && cls.frozen && not (dynamic_now ()) then error s.sloc "__post_init__ in a frozen dataclass is not supported yet";
  if f.fname = "__eq__" && (List.length msig.params <> 1 || (msig.ret <> TBool && not (Syntax.Diag.is_own_class cls.cname))) then
    error s.sloc "__eq__ must be `def __eq__(self, other: object) -> bool`";
  if f.fname = "__hash__" && (msig.params <> [] || msig.ret <> TInt) then
    error s.sloc "__hash__ must be `def __hash__(self) -> int`";
  if f.fname = "__init__" && (match f.returns with Some { desc = S.Constant S.None_; _ } -> false | _ -> true) then
    error s.sloc "__init__ must be annotated -> None";
  if f.fname = "__enter__" && List.length f.fargs.args <> 1 then error s.sloc "__enter__ takes only self";
  (* compiled code reads and sets a field where it lies: these would never be called *)
  if List.mem f.fname [ "__getattr__"; "__getattribute__"; "__setattr__"; "__delattr__" ] && not (f.fname = "__getattr__" && dynamic_now ()) then
    error s.sloc "%s is not supported: attributes are read and set directly, without calling it" f.fname;
  (* (a descriptor in a class body: what reads or sets the attribute would get or replace the object itself) *)
  if List.mem f.fname [ "__get__"; "__set__"; "__delete__"; "__set_name__" ] then
    error s.sloc "%s is not supported: an object in a class body is an attribute like others, and reading or setting it does not call it (a property does)" f.fname;
  (* CPython calls __del__ when the last reference goes; compiled objects are freed by
     the collector, which runs no user code (specification 5) *)
  if f.fname = "__del__" then
    error s.sloc "__del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)"

(* The shapes of the calls of cls in a class method, or of `type(self)` ([of_self]). *)
let cls_calls ?(of_self = false) (f : A.funcdef) =
  let found = ref [] in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Call (callee, args, kws)
       when (if of_self then type_self callee else A.is_name "cls" callee) && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
         && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
       let shape = (List.length args, List.map (fun (k : A.keyword) -> Option.get k.arg) kws) in
       if not (List.mem shape !found) then found := !found @ [ shape ]
     | _ -> ());
    List.iter expr (W.children e) in
  let rec body b = List.iter (fun s -> List.iter expr (W.stmt_exprs s)) b; nested b
  and nested b = List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef g -> body g.body | _ -> List.iter nested (W.blocks s)) b in
  body f.body;
  !found

(* The shapes of the calls of cls that every call of the class method evaluates (or raises before):
   none of a generator's or a coroutine's, whose call runs nothing. *)
let sure_cls_calls (f : A.funcdef) =
  let found = ref [] in
  let rec expr (e : A.expr) =
    match e.desc with
    | A.Lambda _ | A.Comp _ -> ()
    | A.IfExp (c, _, _) -> expr c
    | A.BoolOp (_, x :: _) -> expr x
    | A.Compare (a, _, b :: _) -> expr a; expr b
    | A.Call ({ desc = A.Name ("cls", _); _ }, args, kws) ->
      if List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
         && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws then
        found := (List.length args, List.map (fun (k : A.keyword) -> Option.get k.arg) kws) :: !found;
      List.iter expr (W.children e)
    | _ -> List.iter expr (W.children e) in
  let rec leaves (s : A.stmt) = match s.s with
    | A.Return _ | A.Raise _ -> true
    | A.FunctionDef _ -> false
    | _ -> List.exists (List.exists leaves) (W.blocks s) in
  let rec body = function
    | [] -> ()
    | (s : A.stmt) :: rest -> (
      match s.s with
      | A.Return _ | A.Raise _ -> List.iter expr (W.stmt_exprs s)
      | A.Expr _ | A.Assign _ | A.AnnAssign _ | A.AugAssign _ -> List.iter expr (W.stmt_exprs s); body rest
      | _ -> if not (leaves s) then body rest) in
  if not (f.is_async || W.contains_yield f.body) then body f.body;
  !found

(* Those of each class method, and of each method whose signature names Self, by Hir.meth_key (a generator's body moves to its function).
   Lifetime: the process; a program's classes set theirs as they are declared. *)
let class_method_calls : (string, (int * string list) list) Hashtbl.t = Hashtbl.create 8

(* One overload [f] of a function or a method whose implementation has the signature [impl]: its
   signature, its `...` defaults as defaults, checked against the implementation's, which takes
   every call: each parameter is one of the implementation's by name, of a type it accepts, and
   the result is the implementation's or part of it (a member of its union, its object where it
   may be None), which a call converts it to (COMPILER.md, "Overloads"). *)
let overload_signature menv ~const ~is_method (s : A.stmt) (f : A.funcdef) (impl : signature) : signature =
  let nd = List.length f.fargs.defaults in
  let sg = signature ~const ~loc:s.sloc ~none_params:true menv { f with fargs = { f.fargs with defaults = [] } } ~is_method in
  let n = List.length sg.params in
  (* the positional ones with a default, then the keyword-only ones *)
  let npos = n - List.length f.fargs.kwonlyargs in
  let optional i = if i < npos then i >= npos - nd else List.nth f.fargs.kw_defaults (i - npos) <> None in
  let params = List.mapi (fun i p ->
      if optional i then { p with pdefault = Some (mk None_ TNone s.sloc) } else { p with pdefault = None }) sg.params in
  List.iter (fun p ->
      match List.find_opt (fun (q : param) -> q.pname = p.pname) impl.params with
      | None -> error s.sloc "parameter %s of this overload is not a parameter of the implementation of %s" p.pname f.fname
      | Some q ->
        let probe = mk (Local p.pvar) p.pty s.sloc in
        (try Syntax.Diag.quietly (fun () -> ignore (expect_ty s.sloc ~target:q.pty probe)) with Syntax.Diag.Error _ ->
           error s.sloc "parameter %s of this overload is a %s, which the implementation's (%s) does not take" p.pname
             (ty_name p.pty) (ty_name q.pty))) params;
  List.iter (fun (q : param) ->
      if q.pdefault = None && not (List.exists (fun p -> p.pname = q.pname) params) then
        error s.sloc "this overload has no parameter %s, which the implementation needs" q.pname) impl.params;
  let ok_ret = equal_ty sg.ret impl.ret
               || (match impl.ret with
                   | TUnion ts -> List.exists (equal_ty sg.ret) ts
                                  || (match sg.ret with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us | _ -> false)
                   | TOptional t -> equal_ty t sg.ret
                   (* an implementation giving Any: its box read as the overload's type,
                      its tag checked (a TypeError if it holds another) *)
                   | TAny -> any_reads_as sg.ret || (match sg.ret with TOptional t -> any_reads_as t | TUnion ts -> List.for_all (fun t -> t = TNone || any_reads_as t) ts | _ -> false)
                     || (Hashtbl.mem Types.dynamic_mods !cur_mod && dyn_reads_as sg.ret)
                   | _ -> false) in
  if not ok_ret && impl.ret = TAny then
    error s.sloc "this overload gives a %s, which an Any the implementation returns cannot be read back as (int, float, bool, str, list[Any], dict[str, Any], a class or Any can)" (ty_name sg.ret);
  if not ok_ret then
    error s.sloc "this overload gives a %s, which is not the implementation's result (%s) nor part of it" (ty_name sg.ret) (ty_name impl.ret);
  { params; ret = sg.ret }

(* The overloads of method [m] (Syntax.Overloads), its def [f] *)
let declare_method_overloads menv ~const (m : meth) (f : A.funcdef) (stubs : A.stmt list) =
  let one (s : A.stmt) =
    match s.s with
    | A.FunctionDef o ->
      if Hashtbl.find_opt menv.globals "overload" <> Some (GTyping "overload") then
        error s.sloc "@overload needs `from typing import overload`";
      let kind = List.find_map (fun (d : A.expr) ->
          match d.desc with
          | A.Name (("staticmethod" | "classmethod" | "property" as k), _) -> Some ("@" ^ k)
          | _ -> None) (o.decorators @ f.decorators) in
      Option.iter (fun k -> error s.sloc "overloads of a %s are not supported yet" k) kind;
      List.iter (fun (d : A.expr) -> if not (is_overload_dec d) then error d.loc "an overload takes only the @overload decorator") o.decorators;
      if m.mname = "__init__" then error s.sloc "overloads of __init__ are not supported yet";
      if m.mcls.ckind = CKProtocol then error s.sloc "overloads in a Protocol are not supported yet";
      if o.type_params <> [] || f.type_params <> [] then error s.sloc "generic overloads are not supported yet";
      if W.contains_yield f.body then error s.sloc "overloads of a generator or coroutine are not supported yet";
      if o.is_async || f.is_async then error s.sloc "async overloads are not supported";
      let sg = overload_signature menv ~const ~is_method:true s o m.msig in
      if signature_names_self sg then error s.sloc "an overload that names Self is not supported yet: write %s" m.mcls.cname;
      (sg, s.sloc)
    | _ -> assert false in
  Hashtbl.replace overloads (meth_key m) (List.map one stubs)

(* A method of [cls], declared (its signature). A generator or async method becomes the
   generator function Class_method (self first), which the method calls: that function's
   class, statement, definition and name come back. *)
let declare_method menv ~const cls (s : A.stmt) (f : A.funcdef) =
  (* (a tuple's order is C++'s: nothing would ask the method) *)
  if is_namedtuple cls && List.mem f.fname Types.order_methods then
    error s.sloc "a NamedTuple's own %s is not supported yet: it is ordered as the tuple it is" f.fname;
  if is_namedtuple cls && List.mem f.fname [ "__len__"; "__iter__"; "__bool__"; "__getitem__"; "__contains__" ] then
    error s.sloc "a NamedTuple's own %s is not supported yet: its length, items and truth are the tuple's it is" f.fname;
  if cls.ckind = CKProtocol then begin
    (* a Protocol's method: a signature, its body `...` (or a docstring) *)
    if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" && f.fname <> "__fspath__" then error s.sloc "a Protocol's %s is not supported yet (plain methods are)" f.fname;
    if f.type_params <> [] then error s.sloc "a generic method in a Protocol is not supported yet";
    List.iter (fun (d : A.expr) -> match d.desc with
        | A.Name (("staticmethod" | "classmethod" as k), _) -> error d.loc "a @%s in a Protocol is not supported yet" k
        | _ -> ()) f.decorators;
    List.iter (fun (d : A.expr) -> if d.desc = A.Constant A.Ellipsis then
                  error d.loc "a Protocol's default value is written out here, as a call through the Protocol gives it: not `...`") f.fargs.defaults;
    if f.is_async || W.contains_yield f.body then error s.sloc "a generator or async method in a Protocol is not supported yet";
    List.iter (fun (st : A.stmt) ->
        match st.s with
        | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } | A.Pass -> ()
        | _ -> error st.sloc "a Protocol's method has no body here: write `...`") f.body
  end;
  (* @abc.abstractmethod: recorded for the instantiation check (Stdmods) *)
  let abstract, decorators = List.partition (fun (d : A.expr) ->
      match d.desc with A.Name (n, _) -> Stdmods.is_abstractmethod (Hashtbl.find_opt menv.globals n) | _ -> false) f.decorators in
  if abstract <> [] then Hashtbl.replace Stdmods.abstract (Stdmods.abstract_key cls f.fname) ();
  (* @property: a read-only property (Hir.is_user_property reads it from the method's AST); not
     a generator, a coroutine or a generic method *)
  if List.exists (fun (d : A.expr) -> match d.desc with A.Name ("property", _) -> true | _ -> false) f.decorators
     && (f.is_async || W.contains_yield f.body || f.type_params <> []) then
    error s.sloc "a property that is a generator, a coroutine or generic is not supported";
  let decorators = List.filter (fun (d : A.expr) -> match d.desc with A.Name (("property" | "staticmethod" | "classmethod"), _) -> false | _ -> true) decorators in
  let claims = claims_of menv "method" decorators in
  let key = Stdmods.abstract_key cls f.fname in
  if claims.c_final <> None then Hashtbl.replace final_methods key ();
  if claims.c_override <> None then Hashtbl.replace override_methods key ();
  (* `other: object` of __eq__ is the class, or, in an override of a base's __eq__ that took it
     so, that base's class: the override keeps its base's signature, so that a == through the
     base calls it (an `other` of a subclass is then narrowed with isinstance). In dynamic code it
     is what `object` is anywhere else, an Any: == there has operands of every type *)
  fctx.eq_other <- (match Option.bind cls.base (fun b -> find_method b "__eq__") with
      | Some { mcls; msig = { params = [ { pty = TClass c; _ } ]; _ }; _ } when mcls.chost = None && not mcls.cbuiltin && subclass cls c -> Some c
      (* (an adapter's takes the place of the one that @dataclass generated above) *)
      | None when Class_consts.is_adapter cls.cmod && Option.fold ~none:false ~some:has_gen_eq cls.base -> Some (eq_root (Option.get cls.base))
      | _ -> if Hashtbl.mem Types.dynamic_mods cls.cmod then None else Some cls);
  let msig = Fun.protect ~finally:(fun () -> fctx.eq_other <- None) (fun () -> signature ~const ~loc:s.sloc menv f ~is_method:true) in
  let whole = f in
  let mdoc = W.docstring f.body in
  let gen = ref None in
  let msig, f =
    if W.contains_yield f.body || f.is_async then begin
      let gname = cls.cname ^ "_" ^ f.fname in
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      gen := Some (cls, s, f, gname);
      (* the generator function takes the method's parameters (self first) as they came *)
      let name (a : A.arg) = A.mk (A.Name ((if a.name = "cls" then Hidden.class_object else a.name), A.Made)) s.sloc in
      let names = List.map name (f.fargs.posonlyargs @ f.fargs.args)
                  @ List.map (fun a -> A.mk (A.Starred (name a)) s.sloc) (Option.to_list f.fargs.vararg) in
      let kws = List.map (fun (a : A.arg) -> { A.arg = Some a.name; value = name a; kloc = s.sloc }) f.fargs.kwonlyargs
                @ List.map (fun (a : A.arg) -> { A.arg = None; value = name a; kloc = s.sloc }) (Option.to_list f.fargs.kwarg) in
      let call = A.mk (A.Call (A.mk (A.Name (gname, A.Made)) s.sloc, names, kws)) s.sloc in
      ((if f.is_async then { msig with ret = TCoro msig.ret } else msig),
       { f with body = [ { A.s = A.Return (Some call); sloc = s.sloc } ]; is_async = false })
    end else (msig, f) in
  check_special_method cls s f msig;
  (if List.mem f.fname Dunders.host_container_own then
     match Option.bind cls.base (fun b -> Dunders.host_container (TClass b)) with
     | Some (_, _, at) ->
       error s.sloc "%s.%s: %s derives from the host container %s, whose items a loop reads through its C++: a %s of its own is not supported"
         cls.cname f.fname cls.cname at.mcls.cname f.fname
     | None -> ());
  (match (cls.base, List.find_opt (List.mem f.fname) Dunders.host_groups) with
   | Some b, Some group -> (
     match List.find_map (Dunders.host_special (TClass b)) group with
     | Some m when m.mname <> f.fname ->
       error s.sloc "%s.%s: the host class %s has a %s, and a call through it would not come here: a %s in a class deriving from it is not supported"
         cls.cname f.fname m.mcls.cname m.mname f.fname
     | _ -> ())
   | _ -> ());
  (* overriding a host class's function: only a virtual one, with the same signature *)
  (match Option.bind cls.base (fun b -> find_method b f.fname) with
   | Some bm when bm.mcls.chost <> None && f.fname <> "__init__" ->
     (match Option.bind bm.mhost (fun h -> Hashtbl.find_opt host_no_override h.cpp) with
      | Some why -> error s.sloc "%s.%s cannot be overridden in a compiled program: %s" bm.mcls.cname f.fname why
      | None -> ());
     if not bm.mvirtual then error s.sloc "%s.%s is not virtual: a script class cannot override it" bm.mcls.cname f.fname;
     if not (same_signature bm.msig msig) then error s.sloc "%s overrides %s.%s with a different signature" f.fname bm.mcls.cname f.fname
     else if not (defaults_compatible bm.msig msig) then
       error s.sloc "%s overrides %s.%s with different default argument values: not supported by Snakehead yet for a host class's method (a call through the host type would use the base's, where CPython uses the override's)" f.fname bm.mcls.cname f.fname
   | _ -> ());
  let m = { mname = f.fname; mcls = cls; msig; mbody = []; mloc = s.sloc; mdoc;
            mast = f; mraises = []; mfails = false; mvirtual = false; moverrides = [];
            mnoalloc = claims.c_noalloc; mnoraise = claims.c_noraise; munsafe = None; mhost = None; mmono = [] } in
  let of_self = not (is_class_level m) && signature_names_self msig in
  if is_class_method m || of_self then Hashtbl.replace class_method_calls (meth_key m) (cls_calls ~of_self whole);
  cls.methods <- cls.methods @ [ m ];
  (* (a standard module's of dynamic code: for the typed code that calls it, Check.method_overloads) *)
  if not (Hashtbl.mem Types.dynamic_mods cls.cmod) || Stdmods.is_std_module cls.cmod then
    Option.iter (declare_method_overloads menv ~const m whole) (Option.map Lower.of_body (Hashtbl.find_opt Syntax.Overloads.of_methods (cls.cmod, s.sloc)));
  !gen

(* A property's setter (`@x.setter`), a method under a hidden name (Hir.property_setter): one
   value, of the type the getter gives, and no result. *)
let declare_setter menv ~const cls (s : A.stmt) (f : A.funcdef) =
  if cls.ckind = CKProtocol then error s.sloc "a property's setter in a Protocol is not supported yet: declare an attribute, `%s: T`, for what is assigned too" f.fname;
  if cls.frozen then error s.sloc "a property's setter in a frozen dataclass is not supported";
  if f.is_async || W.contains_yield f.body then error s.sloc "a property's setter that is a generator or a coroutine is not supported";
  (match f.returns with
   | Some { desc = S.Constant S.None_; _ } -> ()
   | None when !Implicit.active -> ()
   | _ -> error s.sloc "a property's setter must be annotated -> None");
  Hashtbl.replace Syntax.Diag.shown_names (setter_prefix ^ f.fname) f.fname;
  ignore (declare_method menv ~const cls s { f with fname = setter_prefix ^ f.fname; decorators = [] });
  let last l = List.nth l (List.length l - 1) in
  let m = last cls.methods in
  let g = List.find (fun (g : meth) -> g.mname = f.fname) cls.methods in
  match m.msig.params with
  | [ p ] when not (Implicit.is_placeholder p.pty || Implicit.is_placeholder g.msig.ret || equal_ty p.pty g.msig.ret) ->
    (* (one of them has the None that came to it: the other's hint too) *)
    if Wider_hints.any () then begin
      if equal_ty p.pty (or_none g.msig.ret) then Option.iter widen_hint (ret_hint_of !cur_mod g.mast.body)
      else if equal_ty g.msig.ret (or_none p.pty) then Option.iter widen_hint (Hashtbl.find_opt var_hints p.pvar.vid)
    end;
    error s.sloc "the setter of %s takes %s and its getter gives %s: not supported yet (the same type in both)" f.fname (ty_name p.pty) (ty_name g.msig.ret)
  | _ -> ()

(* The __init__ that makes the base of [b]'s subclasses: its own or an inherited one, or the
   one a dataclass generates (Hir.init_source). *)
let base_ctor (b : cls) =
  match init_source b with
  | `Own m -> Some m
  | `Gen d -> d.dinit
  | `None -> None

(* A subclass's __init__ calls its base's (a script class's) with super().__init__(...): once at
   its top level, so that every object has the base's fields, or only on some paths (under an
   `if`, a loop, a `with`, a `try` or a `match`), or not at all (item 6). The base is made
   in two phases as every class with an __init__ is (two_phase_classes): the call is a call of
   its init_ on self, where it is. Where the base's __init__ may not run, the base and the
   classes above it are init_skipped: their fields are default-initialised and a read of one
   not set yet is CPython's AttributeError. *)

(* The fields that an __init__ surely assigns before it lets `self` be seen: by the plain assignments it starts with, whose values
   read of `self` those fields alone. [has]: whether the class gives a name another meaning (a property, a method) *)
let assigned_first ~has (body : A.stmt list) =
  let done_ = Hashtbl.create 8 in
  let rec sees_self (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name ("self", _); _ }, f) -> not (Hashtbl.mem done_ f)
    | A.Name (("self" | "super" | "__class__" | "locals" | "vars"), _) -> true
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | _ -> List.exists sees_self (W.children e) in
  let rec go = function
    | { A.s = A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _); _ } :: rest when not (sees_self v) ->
      (match t.desc with
       | A.Attribute ({ desc = A.Name ("self", _); _ }, f) when not (has f) -> Hashtbl.replace done_ f (); go rest
       | A.Name (n, _) when n <> "self" -> go rest
       | _ -> ())
    | _ -> () in
  go body;
  done_

let base_init_shape cls =
  match cls.base with
  | Some b when b.chost = None && not b.cbuiltin -> (
    match (List.find_opt (fun m -> m.mname = "__init__") cls.methods, base_ctor b) with
    | Some own, Some _ ->
      let body = List.filter (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) own.mast.body in
      (* a `return` before it (at any depth, not in a nested def) skips it on that path *)
      let rec has_return (st : A.stmt) = (match st.s with A.Return _ -> true | _ -> false) || List.exists (List.exists has_return) (W.blocks st) in
      let top = match List.filter W.is_super_init body with
        | [ st ] ->
          let rec before = function
            | [] -> []
            | (x : A.stmt) :: rest -> if x == st then [] else x :: before rest in
          not (List.exists has_return (before body))
        | [] -> false
        | _ :: st :: _ -> error st.sloc "super().__init__(...) is called twice" in
      if not top then begin
        cls.skips_base_init <- true;
        (* the flag is the generic class's, which Hir.checked_field reads (a base given as
           Base[int]); a dataclass's generated methods read its fields through their bits too
           *)
        let rec method_of (k : cls) f = List.exists (fun m -> m.mname = f) k.methods || (match k.base with Some b -> method_of b f | None -> false) in
        let first = if method_of cls "__setattr__" then Hashtbl.create 1 else assigned_first ~has:(method_of cls) body in
        (* (what its own __init__ assigns, as written: dynamic code's fields are found later; another field is a late one as it is) *)
        let covered (k : cls) = Hashtbl.mem Types.dynamic_mods k.cmod && not k.dataclass && k.ckind = CKPlain && k.tparams = []
                                && List.for_all (fun (f : field) -> Hashtbl.mem first f.fname) k.fields
                                && List.for_all (fun m -> m.mname <> "__init__" || List.for_all (Hashtbl.mem first) (W.assigned_fields m.mast.body)) k.methods in
        let rec skip (k : cls) =
          let k = generic_of k in
          if not (covered k) then k.init_skipped <- true;
          match k.base with Some kb when kb.chost = None && not kb.cbuiltin -> skip kb | _ -> () in
        skip b
      end
    | _ -> ())
  | _ -> ()

(* -- dataclass fields ------------------------------------------------------------- *)

let typing_name menv n = Hashtbl.find_opt menv.globals n = Some (GTyping n)

(* The T of ClassVar[T] or InitVar[T] ([what]) *)
let wrapped_ann menv what (ann : S.expr) =
  match ann.desc with
  | S.Subscript ({ desc = S.Name n; _ }, t) when n = what && typing_name menv what -> Some t
  | S.Name n when n = what && typing_name menv what -> error ann.loc "%s needs its type: %s[int]" what what
  | _ -> None

(* A constant default or factory value as written: a literal, a container of them. *)
let literal_value (e : A.expr) =
  let pure = W.pure_expr ~cast:(fun n -> fixed_of_name n <> None) in
  match e.desc with
  | A.List xs | A.Set xs | A.Tuple xs -> List.for_all pure xs
  | A.Dict (ks, vs) -> List.for_all (function Some k -> pure k | None -> false) ks && List.for_all pure vs
  | _ -> pure e

(* What a default_factory makes a new value with, as an expression checked where the value is
   needed (Check.fill_factories): [] for list, {} for dict, an empty set for set, a call without
   arguments of a class or a function, a lambda's body. *)
let factory_expr (v : A.expr) : A.expr =
  let mk d = A.mk d v.loc in
  match v.desc with
  | A.Name ("list", _) -> mk (A.List [])
  | A.Name ("dict", _) -> mk (A.Dict ([], []))
  | A.Name ("set", _) -> mk (A.Set [])
  | A.Name _ -> mk (A.Call (v, [], []))
  | A.Lambda (a, body) ->
    if a.args <> [] || a.posonlyargs <> [] || a.kwonlyargs <> [] || a.vararg <> None || a.kwarg <> None then
      error v.loc "a default_factory takes no arguments";
    if W.exists_expr (fun e -> match e.desc with
        | A.Comp _ | A.Lambda _ | A.NamedExpr _ -> true
        | _ -> false) body then
      error body.loc "a default_factory lambda with a comprehension, a lambda or := inside is not supported yet";
    body
  | _ -> error v.loc "a default_factory must be list, dict, set, a class, a function or a lambda"

(* A dataclass field [f] of type [ty] with its default [d]: a constant, or field(...) with its
   options; [kw_default]: keyword-only unless field() says otherwise (kw_only=True on the
   class, or after KW_ONLY). *)
let dc_field menv ~const ~kw_default ?(written = true) ?(tags = []) (f : string) (loc : A.loc) ty ~initvar ?hint (d : A.expr option) : field =
  let init = ref true and repr = ref true and compare = ref true and hash = ref None and kw = ref kw_default in
  let factory = ref None and default = ref None and meta = ref [] in
  let set_default (v : A.expr) =
    (match v.desc with
     | A.List _ | A.Dict _ | A.Set _ ->
       let k = match v.desc with A.List _ -> "list" | A.Dict _ -> "dict" | _ -> "set" in
       error v.loc "mutable default %s for field %s is not allowed: use default_factory" k f
     | _ when not (const_shape v) ->
       error v.loc "the default of field %s must be a constant: literals, names of constants, operators on them, or a tuple of them (default_factory for others)" f
     | _ -> ());
    in_field_default := true;
    let x = Fun.protect ~finally:(fun () -> in_field_default := false) (fun () -> at_def_time (fun () -> const menv v)) in
    default := Some (into ?who:(if written then None else Some (Attr f)) ?hint written (fun () -> expect_ty v.loc ~target:ty x)) in
  (match d with
   | None -> ()
   | Some { desc = A.Call ({ desc = A.Name ("field", _); _ }, args, kws); loc = cl } when typing_name menv "field" ->
     if args <> [] then error cl "field() takes keyword arguments only";
     List.iter (fun (k : A.keyword) ->
         let flag () = match k.value.desc with
           | A.Constant (A.Bool b) -> b
           | _ -> error k.value.loc "field(%s=...) takes True or False" (Option.value k.arg ~default:"**") in
         match k.arg with
         | Some "default" -> set_default k.value
         | Some "default_factory" -> factory := Some (factory_expr k.value)
         | Some "init" -> init := flag ()
         | Some "repr" -> repr := flag ()
         | Some "compare" -> compare := flag ()
         | Some "kw_only" -> kw := flag ()
         | Some "hash" -> (match k.value.desc with A.Constant A.None_ -> hash := None | _ -> hash := Some (flag ()))
         | Some "metadata" -> (
           (* a dict literal of str keys and constant values (N5), resolved by the checker *)
           match k.value.desc with
           | A.Dict (ks, vs) ->
             List.iter2 (fun (key : A.expr option) v ->
                 match key with
                 | Some { desc = A.Constant (A.Str n); _ } ->
                   if List.mem_assoc n !meta then error k.value.loc "metadata key %S is given twice" n;
                   meta := !meta @ [ (n, v) ]
                 | Some kx -> error kx.loc "field(metadata=...) takes a dict literal whose keys are str literals"
                 | None -> error k.value.loc "** in field(metadata=...) is not supported") ks vs
           | _ -> error k.value.loc "field(metadata=...) takes a dict literal of constants: {'doc': '...'}")
         | Some a -> error k.kloc "field(%s=...) is not supported" a
         | None -> error k.kloc "** arguments are not supported") kws;
     if !default <> None && !factory <> None then error cl "cannot specify both default and default_factory (CPython raises ValueError)"
   | Some v -> set_default v);
  if initvar && (!factory <> None || not !init) then error loc "an InitVar takes a plain default only";
  (* a field outside __init__ is made by the constructor: from a default, or a factory that only
     builds a literal (which neither raises nor runs code); without either, by __post_init__ (Defassign.check_post_init) *)
  if not !init then begin
    match !factory with
    | Some fx when not (literal_value fx) ->
      error fx.loc "a field outside __init__ (init=False) made by a default_factory other than a literal (list, dict, set, a lambda giving a literal) is not supported yet"
    | _ -> ()
  end;
  { fname = f; fty = ty; fdefault = !default; floc = loc;
    fopts = { finit = !init; frepr = !repr; fcompare = !compare; fhash = !hash; fkw_only = !kw; ffactory = !factory;
              ffactory_x = None; finitvar = initvar; ftags_src = tags; ftags = []; fmeta_src = !meta; fmeta = [] } }

(* Whether a class above [cls] has [f] as a field already, which it declares (`f: T` in its body): the one
   member serves both *)
let declared_above (cls : cls) (f : field) =
  match Option.bind cls.base (fun b -> find_field b f.fname) with
  | None -> false
  | Some g ->
    if not (equal_ty f.fty g.fty) then
      error f.floc "field %s redefines a base class's field of type %s with type %s: not supported" f.fname (ty_name g.fty) (ty_name f.fty);
    true

(* A dataclass's fields as CPython collects them ([own]: those its body declares): the nearest
   dataclass above it first (a field redefined keeps its place), then the new ones; its C++
   members are only the new ones (a redefined field stays the base's member). *)
let dc_fields_of (cls : cls) (own : field list) =
  let rec base_dc (k : cls option) =
    match k with
    | None -> None
    | Some b when b.cbuiltin -> None
    | Some b when b.chost <> None -> error cls.cloc "a dataclass deriving from a host class is not supported yet"
    | Some b when b.dataclass -> Some b
    | Some b ->
      if List.exists (fun m -> m.mname = "__init__") b.methods then
        error cls.cloc "%s derives from %s, whose __init__ the __init__ @dataclass generates does not call (its fields would be missing): not supported"
          cls.cname b.cname;
      base_dc b.base in
  let bdc = base_dc cls.base in
  (match bdc with
   | Some b when b.frozen && not cls.frozen -> error cls.cloc "cannot inherit non-frozen dataclass from a frozen one (CPython raises TypeError)"
   | Some b when cls.frozen && not b.frozen -> error cls.cloc "cannot inherit frozen dataclass from a non-frozen one (CPython raises TypeError)"
   | _ -> ());
  if cls.frozen && cls.base <> None && not (Option.get cls.base).cbuiltin then
    error cls.cloc "a frozen dataclass deriving from a class is not supported yet (a frozen dataclass is a C++ value struct)";
  let inherited = match bdc with Some b -> b.dfields | None -> [] in
  let redefined (f : field) = List.exists (fun (g : field) -> g.fname = f.fname) inherited in
  let dfields =
    List.map (fun (g : field) ->
        match List.find_opt (fun (f : field) -> f.fname = g.fname) own with
        | Some f ->
          if f.fopts.finitvar <> g.fopts.finitvar then
            error f.floc "%s redefines the %s %s of a base class as %s" f.fname (if g.fopts.finitvar then "InitVar" else "field") f.fname
              (if f.fopts.finitvar then "an InitVar" else "a field");
          if not (equal_ty f.fty g.fty) then
            error f.floc "field %s redefines a base class's field of type %s with type %s: not supported" f.fname (ty_name g.fty) (ty_name f.fty);
          f
        | None -> g) inherited
    @ List.filter (fun f -> not (redefined f)) own in
  cls.dfields <- dfields;
  cls.fields <- List.filter (fun (f : field) -> not f.fopts.finitvar && not (redefined f) && not (declared_above cls f)) own;
  List.iter (fun (k : const) ->
      if List.exists (fun (f : field) -> f.fname = k.kname) dfields then error k.kvalue.loc "%s is both a ClassVar and a field" k.kname) cls.classvars;
  List.iter (fun (f : field) ->
      match Option.bind cls.base (fun b -> const_owner b f.fname) with
      | Some o -> error f.floc "the field %s of %s has the name of a constant of the class %s: not supported yet" f.fname cls.cname o.cname
      | None -> ()) dfields;
  List.iter (fun (n, _) -> if List.exists (fun (f : field) -> f.fname = n) dfields then error cls.cloc "%s is both a constant of the class %s and a field" n cls.cname) cls.moved;
  (* CPython's rule for the positional parameters of the generated __init__ *)
  let seen = ref None in
  List.iter (fun (f : field) ->
      if f.fopts.finit && not f.fopts.fkw_only then
        if f.fdefault <> None || f.fopts.ffactory <> None then seen := Some f
        else
          match !seen with
          | Some d ->
            error (if List.memq f own then f.floc else cls.cloc) "non-default argument '%s' follows default argument '%s' (CPython raises TypeError)"
              f.fname d.fname
          | None -> ()) dfields;
  (* __post_init__ takes the InitVars, in order *)
  let initvars = List.filter (fun (f : field) -> f.fopts.finitvar) dfields in
  match find_method cls "__post_init__" with
  | Some m ->
    let at = if m.mcls == cls then m.mloc else cls.cloc in
    if List.length m.msig.params <> List.length initvars
    || not (List.for_all2 (fun p (f : field) -> equal_ty p.pty f.fty) m.msig.params initvars) then begin
      if initvars = [] then error at "__post_init__ must be `def __post_init__(self) -> None`"
      else
        error at "__post_init__ must take the InitVars: `def __post_init__(self, %s) -> None`"
          (String.concat ", " (List.map (fun (f : field) -> f.fname ^ ": " ^ ty_name f.fty) initvars))
    end
  | None -> ()

(* The method record of the __init__ a dataclass generates (Hir.cls.dinit): no body, never
   lowered; super().__init__(...) of a subclass calls it. *)
let dc_init_meth (cls : cls) =
  let no_args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  { mname = "__init__"; mcls = cls; msig = { params = dc_init_params cls; ret = TNone }; mbody = []; mloc = cls.cloc; mdoc = None;
    mast = { A.fname = "__init__"; fargs = no_args; body = []; decorators = []; returns = None; type_params = []; is_async = false };
    mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

(* The default __str__ and __format__ of [cls] (Hir.cls.dstr, dfmt), as object's: __str__ and
   __repr__ (and __format__) are one family of virtual methods on the class that first defines
   one of them. A class gets the default __str__ where it is the first to define __repr__
   (or to generate one) and has no __str__ above; the default __format__ where it is the first to
   define any of them and defines no __format__. A class deriving from a built-in (an exception,
   whose __str__ is BaseException's) or a host class, a frozen dataclass (a value struct, which
   has no virtual methods), a NamedTuple, a TypedDict and a Protocol get neither. *)
let text_defaults (cls : cls) =
  let own n = List.exists (fun m -> m.mname = n) cls.methods in
  let repr_text (k : cls) = List.exists (fun m -> m.mname = "__repr__") k.methods || (k.dataclass && k.drepr) in
  let text (k : cls) = repr_text k || List.exists (fun m -> List.mem m.mname [ "__str__"; "__format__" ]) k.methods in
  let rec above (b : cls option) = match b with
    | Some (k : cls) when k.cbuiltin || k.chost <> None -> None
    | Some k -> Option.map (fun ks -> k :: ks) (above k.base)
    | None -> Some [] in
  let eligible = cls.ckind = CKPlain && not (cls.dataclass && cls.frozen) && cls.chost = None && not cls.cbuiltin in
  match above cls.base with
  | Some ups when eligible ->
    let made name params =
      let no_args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
      { mname = name; mcls = cls; msig = { params; ret = TStr }; mbody = []; mloc = cls.cloc; mdoc = None;
        mast = { A.fname = name; fargs = no_args; body = []; decorators = []; returns = None; type_params = []; is_async = false };
        mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] } in
    if repr_text cls && (not (own "__str__")) && not (List.exists (fun k -> repr_text k || find_method k "__str__" <> None) ups) then
      cls.dstr <- Some (made "__str__" []);
    if text cls && (not (own "__format__")) && not (List.exists text ups) then
      cls.dfmt <- Some (made "__format__" [ { pname = "spec"; pty = TStr; pdefault = None; pvar = new_var "spec" TStr; pkind = Positional } ])
  | _ -> ()

(* A field that an ordinary class declares, `x: T`, has no value until an object is given one: a read of it does not
   find what a class of the chain has under that name, as CPython's does. So a name is not both, in one class or in
   one and another above it. *)
let no_declared_twice (cls : cls) =
  let is_declared f = List.memq f !Class_consts.declared in
  let above = Option.map generic_of cls.base in
  let meth (k : cls) n = Option.map (fun (m : meth) -> ((if is_property m then "a property" else "a method"), m.mcls)) (find_method k n) in
  let const (k : cls) n = Option.map (fun o -> ("a constant", o)) (const_owner k n) in
  let first fs = List.find_map (fun f -> f ()) fs in
  let of_exception n =
    let one c = subclass cls (Exceptions.find c) in
    match n with
    | "args" -> subclass cls Exceptions.base_exc
    | "code" -> one "SystemExit"
    | "value" -> one "StopIteration"
    | "errno" | "strerror" | "filename" | "filename2" | "winerror" -> one "OSError"
    | "encoding" | "object" | "start" | "end" | "reason" -> one "UnicodeDecodeError" || one "UnicodeEncodeError"
    | _ -> false in
  List.iter (fun (f : field) ->
      if is_declared f then
        match first [ (fun () -> const cls f.fname); (fun () -> meth cls f.fname) ] with
        | Some (what, (o : cls)) ->
          error f.floc "%s declares the field %s, which is %s of the class %s: not supported yet (leave the declaration out, or rename one)" cls.cname f.fname what o.cname
        | None ->
          if of_exception f.fname then
            error f.floc "%s declares the field %s, which the exception has already: not supported yet (leave the declaration out, or rename it)" cls.cname f.fname) cls.fields;
  let bound = List.map (fun (k : const) -> (k.kname, "a constant", k.kvalue.loc)) cls.classvars
              @ List.map (fun (n, _) -> (n, "a constant", cls.cloc)) cls.moved
              @ List.map (fun (m : meth) -> (m.mname, (if is_property m then "a property" else "a method"), m.mloc)) cls.methods in
  Option.iter (fun b ->
      List.iter (fun (n, what, loc) ->
          match find_field b n with
          | Some f when is_declared f ->
            error loc "%s is %s of the class %s, and %s declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)"
              n what cls.cname (match field_owner b n with Some o -> o.cname | None -> b.cname)
          | _ -> ()) bound) above

(* A class that writes an __eq__ and no __hash__ has none, though a class above it has one (CPython sets its
   __hash__ to None): it gets one that says so. *)
let with_no_hash (cls : cls) (c : A.classdef) =
  let defines n = List.find_opt (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> f.fname = n
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> A.is_name n t) ts
      | _ -> false) c.cbody in
  let above = match Option.bind cls.base (fun b -> find_method b "__hash__") with
    | Some m -> m.mcls.chost = None && not m.mcls.cbuiltin
    | None -> false in
  match defines "__eq__", defines "__hash__" with
  | Some { s = A.FunctionDef eq; sloc }, None when above && cls.ckind = CKPlain && not cls.dhash && not (dynamic_now ()) -> (
    match eq.fargs.posonlyargs @ eq.fargs.args with
    | self :: _ :: _ ->
      let e d = A.mk d sloc and st d = { A.s = d; sloc } in
      let raised = e (A.Call (e (A.Name (Hidden.builtin "TypeError", A.Made)), [ e (A.Constant (A.Str (Printf.sprintf "unhashable type: '%s'" c.cname))) ], [])) in
      let fargs = { eq.fargs with posonlyargs = []; args = [ { self with annotation = None } ] } in
      let hash = st (A.FunctionDef { eq with fname = "__hash__"; fargs; returns = Some (S.mk (S.Name "int") sloc); body = [ st (A.Raise (Some raised, None)) ]; decorators = [] }) in
      { c with cbody = c.cbody @ [ hash ] }
    | _ -> c)
  | _ -> c

(* Whether [n] is a private member of a standard module's class that CPython's class has not (Private_names) *)
let is_ours md cname n =
  Stdmods.is_std_module md
  && match List.assoc_opt (md, cname) Private_names.names with
  | Some (methods, fields) -> List.mem n (String.split_on_char ' ' methods) || List.mem n (String.split_on_char ' ' fields)
  | None -> false
let () = Syntax.Own_member.is_ours := is_ours
let ours_somewhere : (string, unit) Hashtbl.t Lazy.t = lazy (
  let t = Hashtbl.create 1024 in
  List.iter (fun (_, (methods, fields)) -> List.iter (fun n -> Hashtbl.replace t n ()) (String.split_on_char ' ' methods @ String.split_on_char ' ' fields)) Private_names.names;
  t)

(* Notes [x], a member that the class [cls] of a program gives itself, where a class above it has one of that name that is ours
   alone: the program is loaded again, with a name of its own for it (Syntax.Own_member) *)
let private_clash (cls : cls) x =
  if W.is_private x && not (Stdmods.in_std_module ())
     && List.exists (fun (c : cls) -> let g = generic_of c in is_ours g.cmod g.cname x) (strict_ancestors cls)
     (* (a file of stdlib/ may be the program itself, by a path from the current directory) *)
     && not (Stdmods.in_dir (Filename.concat (Sys.getcwd ()) !Syntax.Diag.file)) then Syntax.Own_member.meet x

(* The class statement [c] of [cls], whose methods override those above it by the name as written, where such a name is another
   class's own and here one that CPython has (queue.Queue._put) *)
let shared_names (cls : cls) (c : A.classdef) =
  if Hashtbl.length Syntax.Own_member.names = 0 then c else
  let name n = match cls.base with
    | Some b when Syntax.Own_member.is_own n && not (List.exists (fun (k : cls) -> plain_method_ k n <> None) [ b ]) && find_method b n <> None ->
      Syntax.Own_member.unmarked n
    | _ -> n in
  { c with cbody = List.map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f -> { s with s = A.FunctionDef { f with fname = name f.fname } }
        | _ -> s) c.cbody }

(* The same for what the class statement [c] of [cls] gives it: its methods, its body's names, and what its methods store in their
   own object *)
let private_clashes (cls : cls) (c : A.classdef) =
  if cls.base <> None then begin
    let rec store self (t : A.expr) = match t.desc with
      | A.Attribute ({ desc = A.Name (n, _); _ }, x) when Some n = self -> private_clash cls x
      | A.Tuple ts | A.List ts -> List.iter (store self) ts
      | A.Starred t -> store self t
      | _ -> () in
    let rec inside self (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter (store self) ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> store self t
       | A.With (items, _) -> List.iter (fun (it : A.withitem) -> Option.iter (store self) it.optional_vars) items
       | A.FunctionDef f when not (List.exists (fun (a : A.arg) -> Some a.name = self) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs)) ->
         List.iter (inside self) f.body
       | _ -> ());
      List.iter (List.iter (inside self)) (W.blocks s) in
    let rec bound (t : A.expr) = match t.desc with
      | A.Name (x, _) -> private_clash cls x
      | A.Tuple ts | A.List ts -> List.iter bound ts
      | _ -> () in
    List.iter (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f ->
          if Syntax.Ctxmgr.source_name f.fname s.sloc.line = None then private_clash cls f.fname;
          (match f.fargs.posonlyargs @ f.fargs.args with
           | first :: _ -> List.iter (inside (Some first.name)) f.body
           | [] -> ())
        | A.Assign (ts, _) -> List.iter bound ts
        | A.AnnAssign (t, _, _, _) -> bound t
        | _ -> ()) c.cbody;
    Hashtbl.iter (fun (file, k, x) _ -> if file = !Syntax.Diag.file && k = cls.cname then private_clash cls x) Dynamic.attr_places
  end

(* The type, in an inference run, of an attribute that objects have of their own over a class's one that begins empty (Check) *)
(* ... of one that a method gives a value first, with the hint for its assignment *)
let late_attribute : (menv -> A.loc -> cls -> string -> ty) ref = ref (fun _ _ _ _ -> assert false)
let empty_attribute : (menv -> A.loc -> string -> A.expr -> ty option) ref = ref (fun _ _ _ _ -> None)

(* A class's members: dataclass fields (with their InitVars and KW_ONLY), ClassVars, and
   methods (their signatures), with its generic type parameters in scope; then what a
   dataclass and a subclass's __init__ need. Gives the generator methods (declare_method). *)
let class_members menv ~const (cls, (c : A.classdef), (_ : A.stmt)) =
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
  fctx.cls <- Some cls;
  fctx.type_bounds <- type_param_bounds menv cls.tparams;
  Fun.protect ~finally:(fun () -> fctx.type_vars <- []; fctx.type_bounds <- []; fctx.cls <- None) @@ fun () ->
  let c = shared_names cls c in
  private_clashes cls c;
  let c = with_no_hash cls c in
  let own = ref [] and kw_marker = ref false in
  let class_kw = List.memq cls !dc_kw_only in
  let gens = List.concat (List.mapi (fun i (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> []
      | A.Pass -> []
      | _ when slots_value s <> None -> []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) when cls.ckind <> CKPlain && cls.ckind <> CKNamedTuple ->
        (* a TypedDict's key, maybe Required[T] or NotRequired[T]; a Protocol's attribute *)
        let td = cls.ckind <> CKProtocol in
        let f = if td then Syntax.Own_member.unmarked f else f in   (* (a key, which is text) *)
        if d <> None then error s.sloc "%s" (if td then "a TypedDict's key has no default" else "a Protocol's attribute has no value: declare its type only");
        let req, ann = match ann.desc with
          | S.Subscript ({ desc = S.Name ("Required" | "NotRequired" as w); _ }, t)
            when td && Hashtbl.find_opt menv.globals w = Some (GTyping w) -> (Some (w = "Required"), t)
          | _ -> (None, ann) in
        let read_only (a : S.expr) = match a.desc with
          | S.Subscript ({ desc = S.Name "ReadOnly"; _ }, _) -> Hashtbl.find_opt menv.globals "ReadOnly" = Some (GTyping "ReadOnly")
          | _ -> false in
        let ty = ann_ty menv ann in
        if td then begin
          if read_only ann then Hashtbl.replace Types.read_only (cls.cmod, cls.cname, f) ();
          match Hashtbl.find_opt Syntax.Typing_forms.declared_twice (!Syntax.Diag.file, cls.cname, loc) with
          | Some other when not (read_only other) && not (equal_ty (ann_ty menv other) ty) ->
            error (if loc.line < cls.cloc.line then cls.cloc else loc) "Definition of field \"%s\" of %s incompatible with a base's: %s and %s" f cls.cname (ty_name (ann_ty menv other)) (ty_name ty)
          | _ -> ()
        end;
        let fld = { fname = f; fty = ty; fdefault = None; floc = loc; fopts = plain_fopts () } in
        if written_ann ann then note_field ~ann cls.cmod fld;
        (* a TypedDict is a dataclass: dc_fields_of makes its fields of these *)
        if td then own := !own @ [ fld ] else cls.fields <- cls.fields @ [ fld ];
        (match cls.ckind with
         | CKTypedDict nr ->
           let total = not (List.mem "" nr) in
           let required = match req with Some r -> r | None -> total in
           if not required then cls.ckind <- CKTypedDict (nr @ [ f ])
         | _ -> ());
        []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, Some v, _) when Class_consts.mark_of ann <> None ->
        (* a constant of the class (Class_consts): a number, or the module's variable holding it *)
        let final, t = Option.get (Class_consts.mark_of ann) in
        (match Option.bind cls.base (fun b -> Option.map (fun o -> (b, o)) (const_owner b f)) with
         | Some (_, o) when List.mem f o.finals ->
           error s.sloc "Cannot assign to final name \"%s\" (declared in base class \"%s\")" f o.cname
         | _ -> ());
        if final then cls.finals <- cls.finals @ [ f ];
        let add_field ?(hinted = false) fty =
          let fld = { fname = f; fty; fdefault = None; floc = loc; fopts = plain_fopts () } in
          if hinted then note_field cls.cmod fld;
          cls.fields <- cls.fields @ [ fld ] in
        (match v.desc with
         | A.Name (h, _) when Hashtbl.mem Class_consts.constant_of h ->
           cls.moved <- cls.moved @ [ (f, h) ];
           if is_instance_attribute cls f then begin
             match t with
             | Some t when Syntax.Ast_walk.empty_or_none t ->
               add_field (match if !Implicit.active then !empty_attribute menv s.sloc h (Lower.of_syntax t) else None with
                   | Some ty -> ty
                   | None -> error s.sloc "an object is given a %s of its own over the class's: annotate it here (%s: T = ...)" f f);
               if !Implicit.local then Implicit.waiting_fields := (cls, f) :: !Implicit.waiting_fields
             | Some t -> add_field ~hinted:true (ann_ty menv t)
             | None -> error s.sloc "an object is given a %s of its own over the class's: annotate it here (%s: T = ...)" f f
           end
         | _ ->
           let x = at_def_time (fun () -> unwiden (const menv v)) in
           let ty = match t with Some t -> ann_ty menv t | None -> x.ty in
           let x = into (t <> None) (fun () -> expect_ty v.loc ~target:ty x) in
           let x =
             if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
               Option.value (exact_int_const x) ~default:x
             else x in
           cls.classvars <- cls.classvars @ [ { kname = f; kty = ty; kvalue = x; kint = (if ty = TInt then const_value x else None);
                                                 kmod = cls.cmod; kruntime = None; kcls = Some cls } ];
           if is_instance_attribute cls f then add_field ~hinted:(t <> None) ty);
        []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) when wrapped_ann menv "ClassVar" ann <> None ->
        (* a class-level constant: a static member *)
        let t = Option.get (wrapped_ann menv "ClassVar" ann) in
        let ty = ann_ty menv t in
        (match ty with
         | TInt | TFloat | TBool | TEnum _ | TFixed _ -> ()
         | _ -> error t.loc "a ClassVar of type %s is not supported yet (int, float, bool, Enum and fixed-width constants are)" (ty_name ty));
        if cls.ckind = CKNamedTuple then error s.sloc "a ClassVar in a NamedTuple is not supported";
        let v = match d with Some v -> v | None -> error s.sloc "a ClassVar needs its value here (ClassVar[int] = 3)" in
        if cls.tparams <> [] then error s.sloc "a ClassVar in a generic class is not supported yet";
        let x = at_def_time (fun () -> into true (fun () -> expect_ty v.loc ~target:ty (const menv v))) in
        let x =
          if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
            Option.value (exact_int_const x) ~default:x
          else x in
        if List.exists (fun (k : const) -> k.kname = f) cls.classvars then error loc "%s is defined twice" f;
        cls.classvars <- cls.classvars @ [ { kname = f; kty = ty; kvalue = x; kint = (if ty = TInt then const_value x else None);
                                              kmod = cls.cmod; kruntime = None; kcls = Some cls } ];
        []
      | A.AnnAssign ({ desc = A.Name _; _ }, { desc = S.Name "KW_ONLY"; _ }, d, _) when cls.dataclass && typing_name menv "KW_ONLY" ->
        if d <> None then error s.sloc "KW_ONLY takes no value";
        if !kw_marker then error s.sloc "KW_ONLY is given twice (CPython raises TypeError)";
        kw_marker := true;
        []
      (* an attribute that a method gives a value first, of a type to be found (Late_attributes) *)
      | A.AnnAssign (_, ann, None, _) when Late_attributes.is_mark ann && not !Implicit.active -> []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) ->
        if not cls.dataclass then begin
          (* `x: T` alone: a field that __init__, a subclass or some other code gives its value; until
             then a read of it is CPython's AttributeError (Unset.late_fields) *)
          if d <> None && cls.ckind = CKPlain && dynamic_now () && not (Stdmods.in_std_module ()) && not (Hashtbl.mem Class_consts.stored_hinted (cls.cname, f)) then begin
            let t = match ann_ty menv ann with (TInt | TFloat | TBool | TStr) as t -> Some t | _ -> None | exception Syntax.Diag.Error _ -> None in
            Hashtbl.replace Class_consts.stored_hinted (cls.cname, f) t;
            raise Class_consts.Load_again
          end;
          if d <> None || cls.ckind <> CKPlain then error s.sloc "a class-level field with a value is not supported here";
          let late = Late_attributes.is_mark ann in
          let fty = if late then !late_attribute menv s.sloc cls f else ann_ty menv ann in
          if late && !Implicit.local && Implicit.waits_in fty then Implicit.waiting_fields := (cls, f) :: !Implicit.waiting_fields;
          let fld = { fname = f; fty; fdefault = None; floc = loc; fopts = plain_fopts () } in
          if List.exists (fun (g : field) -> g.fname = f) cls.fields then error loc "field %s is defined twice" f;
          if String.starts_with ~prefix:"__" f && String.ends_with ~suffix:"__" f then
            error loc "declaring %s in the body of a class is not supported" f;
          if not (declared_above cls fld) then begin
            note_field ~ann cls.cmod fld;
            Class_consts.declared := fld :: !Class_consts.declared;
            cls.fields <- cls.fields @ [ fld ]
          end;
          []
        end else
        let whole = ann in
        let initvar, ann = match wrapped_ann menv "InitVar" ann with Some t -> (true, t) | None -> (false, ann) in
        (* Annotated[T, extras...]: the field is a T; its extras are its tags (R1, N5) *)
        let tags = match annotated_parts menv ann with Some (_, xs) -> List.map Lower.of_syntax xs | None -> [] in
        if tags <> [] && initvar then error ann.loc "an InitVar's Annotated extras are not supported";
        let ty = ann_ty menv ann in
        if List.exists (fun (g : field) -> g.fname = f) !own then error loc "field %s is defined twice" f;
        let fld = dc_field menv ~const ~kw_default:(class_kw || !kw_marker) ~written:(initvar || written_ann ann) ~tags f loc ty ~initvar ?hint:(with_type ty (Wider_hints.of_hint !cur_mod whole)) d in
        if written_ann ann then note_field ~ann:whole cls.cmod fld;
        own := !own @ [ fld ];
        []
      | A.FunctionDef _ when (match cls.ckind with CKTypedDict _ -> true | _ -> false) ->
        error s.sloc "a TypedDict has no methods"
      | A.FunctionDef f ->
        (* a method defined again (CPython keeps the later def; mypy --strict rejects it,
           [no-redef]); its overloads were taken out (Syntax.Overloads) *)
        let setter (g : A.funcdef) = List.exists (fun (d : A.expr) -> match d.desc with A.Attribute ({ desc = A.Name _; _ }, "setter") -> true | _ -> false) g.decorators in
        (match List.find_opt (fun (t : A.stmt) ->
             t.sloc.line < s.sloc.line && (match t.s with A.FunctionDef g -> g.fname = f.fname && setter g = setter f | _ -> false)) c.cbody with
         | Some first ->
           error s.sloc "%s is defined twice in class %s (first on line %d): CPython keeps the later def, and mypy --strict rejects it too (no-redef); rename one, or remove the earlier"
             f.fname c.cname first.sloc.line
         | None -> ());
        if setter f then declare_setter menv ~const cls s f;
        if setter f then [] else Option.to_list (declare_method menv ~const cls s f)
      | _ -> error s.sloc "unsupported statement in a class body") c.cbody) in
  (match cls.ckind with CKTypedDict nr -> cls.ckind <- CKTypedDict (List.filter (( <> ) "") nr) | _ -> ());
  (* what dynamic code stores into its objects outside __init__, as if it were declared here (Late_fields) *)
  if (not cls.dataclass) && cls.ckind = CKPlain && declared_slots cls = None then begin
    let find m n = match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with Some (GClass c) -> Some c | _ -> None in
    List.iter (fun (f, fty) ->
        let has (k : cls) = List.exists (fun (g : field) -> g.fname = f) k.fields || List.exists (fun (m : meth) -> m.mname = f) k.methods in
        let rec above (k : cls) = has k || (match k.base with Some b -> above (generic_of b) | None -> false) in
        if not (above cls) then begin
          let fld = { fname = f; fty; fdefault = None; floc = cls.cloc; fopts = plain_fopts () } in
          (* (not as a hint: a value of another type stored into it is an error, and takes the declaration away) *)
          Class_consts.declared := fld :: !Class_consts.declared;
          cls.fields <- cls.fields @ [ fld ]
        end) (Late_fields.of_class ~find cls)
  end;
  if cls.dataclass then begin
    let own_init = List.exists (fun m -> m.mname = "__init__") cls.methods in
    if own_init && not cls.dnoinit then error cls.cloc "a dataclass with its own __init__ is not supported";
    (* @dataclass(init=False) generates no __init__; the class's own makes the object. Without
       one, CPython gives object's constructor, which leaves every field unset *)
    if cls.dnoinit && not own_init then
      error cls.cloc "@dataclass(init=False) without its own __init__ is not supported yet: write __init__, or leave init=True";
    (* a NamedTuple's fields are names with types and maybe defaults *)
    if cls.ckind = CKNamedTuple then
      List.iter (fun (f : field) ->
          let o = f.fopts in
          if o.finitvar || o.ffactory <> None || not o.finit || o.fkw_only || not o.frepr || not o.fcompare || o.fhash <> None then
            error f.floc "a NamedTuple's field takes a plain default only (no field(), InitVar or KW_ONLY)";
          if String.starts_with ~prefix:"_" (Syntax.Own_member.unmarked f.fname) then
            error f.floc "a NamedTuple's field cannot start with an underscore: %s (CPython raises ValueError)" (Syntax.Own_member.unmarked f.fname)) !own;
    dc_fields_of cls !own;
    (* a dataclass whose fields are declared has its __init__ generated, so nothing checks a
       body; with init=False the body is the class's own, which ensure_fields checks (its
       assignments then write fields that already exist) *)
    cls.fields_done <- not cls.dnoinit;
    if cls.fields_done then check_slots cls;
    (* an explicit __hash__ wins over the generated one; with unsafe_hash it is CPython's TypeError *)
    if List.exists (fun m -> m.mname = "__hash__") cls.methods then begin
      if List.memq cls !dc_unsafe_hash then error cls.cloc "Cannot overwrite attribute __hash__ in class %s (unsafe_hash=True)" cls.cname;
      cls.dhash <- false
    end;
    if List.memq cls !dc_unsafe_hash && not cls.deq then error cls.cloc "@dataclass(unsafe_hash=True, eq=False) is not supported yet";
    if cls.frozen && not (dynamic_now ()) && List.exists (fun (f : field) -> f.fopts.finitvar) cls.dfields then
      error cls.cloc "an InitVar in a frozen dataclass is not supported yet (it has no __post_init__ to take it)";
    (* @dataclass generates __repr__ and __eq__ even where a base class wrote its own, which
       the C++ would not override yet *)
    let own n = List.exists (fun m -> m.mname = n) cls.methods in
    let inherited n = (not (own n)) && (match Option.bind cls.base (fun b -> find_method b n) with Some m -> not m.mcls.cbuiltin | None -> false) in
    if cls.drepr && inherited "__repr__" then
      error cls.cloc "%s inherits a __repr__ written in a base class, which the __repr__ @dataclass generates would replace: not supported yet (write repr=False, or a __repr__ here)" cls.cname;
    if cls.deq && inherited "__eq__" then
      error cls.cloc "%s inherits an __eq__ written in a base class, which the __eq__ @dataclass generates would replace: not supported yet (write eq=False, or an __eq__ here)" cls.cname;
    if not cls.dnoinit then cls.dinit <- Some (dc_init_meth cls)
  end;
  no_declared_twice cls;
  base_init_shape cls;
  text_defaults cls;
  gens

(* What classes may derive from: not from a frozen dataclass, which is a C++ value struct. *)
(* The members a Protocol has of the Protocols it names, the bases' in their order and then its own; one that two of them
   have, or that it writes again, is of one type *)
let protocol_members classes =
  let ready = Hashtbl.create 4 in
  let rec members (p : cls) =
    if not (Hashtbl.mem ready (p.cmod, p.cname)) then begin
      Hashtbl.replace ready (p.cmod, p.cname) ();
      match List.assq_opt p !protocol_bases with
      | None -> ()
      | Some above ->
        protocol_bases := List.filter (fun (q, _) -> q != p) !protocol_bases;
        let own_fields = p.fields and own_methods = p.methods in
        p.fields <- []; p.methods <- [];
        let differs loc n = error loc "%s has a member %s of its own or of another base with another type" p.cname n in
        let same_field (f : field) (g : field) = equal_ty f.fty g.fty in
        let same_method (m : meth) (n : meth) =
          equal_ty m.msig.ret n.msig.ret && List.length m.msig.params = List.length n.msig.params
          && List.for_all2 (fun a b -> equal_ty a.pty b.pty && (match a.pdefault, b.pdefault with
              | Some d, Some e -> const_same d e
              | None, None -> true
              | _ -> false)) m.msig.params n.msig.params in
        let add loc fields methods =
          List.iter (fun (f : field) ->
              if List.exists (fun (m : meth) -> m.mname = f.fname) p.methods then differs loc f.fname;
              match List.find_opt (fun (g : field) -> g.fname = f.fname) p.fields with
              | Some g -> if not (same_field f g) then differs loc f.fname
              | None -> p.fields <- p.fields @ [ f ]) fields;
          List.iter (fun (m : meth) ->
              if List.exists (fun (f : field) -> f.fname = m.mname) p.fields then differs loc m.mname;
              match List.find_opt (fun (n : meth) -> n.mname = m.mname) p.methods with
              | Some n -> if not (same_method m n) then differs loc m.mname
              | None -> p.methods <- p.methods @ [ (if m.mcls == p then m else { m with mcls = p; moverrides = []; mvirtual = false }) ]) methods in
        List.iter (fun ((b : cls), loc) ->
            if b.ckind <> CKProtocol then error loc "a Protocol's bases are Protocols: %s is not one" b.cname;
            (match Types.instance_of_protocol b with Some i -> members i.pgeneric; Types.fill_protocol i | None -> members b);
            add loc b.fields b.methods) above;
        add p.cloc own_fields own_methods
    end in
  List.iter (fun ((cls : cls), _, _) ->
      members cls;
      match Hashtbl.find_opt Types.protocol_traits (cls.cmod, cls.cname) with
      | Some { ordered = true; _ } when cls.ckind = CKProtocol && (cls.fields <> [] || cls.methods <> []) ->
        error cls.cloc "%s, a Protocol with Ordered among its bases, has other members too: not supported yet" cls.cname
      | _ -> ()) classes

let check_bases classes =
  List.iter (fun (cls, _, _) -> match cls.base with
      (* (dynamic code's NamedTuple is an object, whose subclass's is a tuple too) *)
      | Some b when is_namedtuple b && Hashtbl.mem Types.dynamic_mods b.cmod && not cls.dataclass -> ()
      | Some b when b.frozen && b.dataclass && not cls.frozen && not cls.dataclass ->
        error cls.cloc "deriving from the frozen dataclass %s is not supported yet (a frozen dataclass is a C++ value struct)" b.cname
      | _ -> ()) classes

(* Dynamic code's method calls by name. A subclass's method may take other parameters than the one it
   overrides (one more with a default, *args): no virtual function serves both, so such a method is
   not linked to the other, and a call of it on an object of the base looks the name up as it runs, as
   a call on an Any does. At the REPL's prompt every method call is one, a later chunk's class may
   override any. Not a special method, whose calls the operators make, but __call__; and in a program
   only within a module: another's calls of the base's method are compiled already. *)
let loose_methods : meth list ref = ref []

let named_call (m : meth) =
  Hashtbl.mem Types.dynamic_mods m.mcls.cmod && not (is_class_level m) && not (is_property m) && m.mast.type_params = [] && m.mhost = None
  && (m.mname = "__call__" || not (String.starts_with ~prefix:"__" m.mname)) && not (Names.is_hidden m.mname)

(* (a standard module's code calls its own methods through their table there too: CALLV) *)
let by_name (m : meth) =
  named_call m && ((!Class_consts.open_ended && not (Stdmods.in_std_module () && Stdmods.is_std_module m.mcls.cmod)) || List.memq m !loose_methods)

(* (not where the class below is generic itself, whose objects are no Anys: a bridge, or an error) *)
let loosely (bm : meth) (m : meth) = m.mcls.tparams = [] && named_call bm && named_call m && (!Class_consts.open_ended || bm.mcls.cmod = m.mcls.cmod)

(* [bm] and those it overrides itself: each may be the one a call finds *)
let rec note_loose (bm : meth) =
  loose_methods := bm :: !loose_methods;
  match Option.bind bm.mcls.base (fun b -> find_method b bm.mname) with Some up -> note_loose up | None -> ()

(* Of a method and the one above it that it overrides, where one has a `T | None` by what came to it (Wider_hints) and the other a T: the other's hint too *)
let wider_override (seen : signature) (bm : meth) (m : meth) =
  if Wider_hints.any () then begin
    let more a b = equal_ty b (or_none a) && not (equal_ty a b) in
    let hint (p : param) = Option.iter widen_hint (Hashtbl.find_opt var_hints p.pvar.vid) in
    List.iteri (fun i (s : param) ->
        match List.nth_opt m.msig.params i, List.nth_opt bm.msig.params i with
        | Some q, Some p -> if more q.pty s.pty then hint q else if more s.pty q.pty then hint p
        | _ -> ()) seen.params;
    if more seen.ret m.msig.ret then
      Option.iter widen_hint (ret_hint_of bm.mcls.cmod bm.mast.body)
  end

(* Whether [m], a method of dynamic code, overrides [bm] ([seen]: its signature) with one whose only difference
   is the result, or gives a value where [bm] gives None alone: what calls [bm] would take the None. The result
   of [bm], and of each it overrides itself, is an Any in the next load of the program (Dynamic.gives_more), and
   [m]'s is where it gives None alone. True where that is new. *)
let gives_more (seen : signature) (bm : meth) (m : meth) =
  let dynamic (x : meth) = Hashtbl.mem Types.dynamic_mods x.mcls.cmod in
  let note (x : meth) = match Hashtbl.find_opt Log_calls.places x.mcls.cmod with
    | Some (_, _, path) when dynamic x -> Dynamic.may_give_more path x.mloc
    | _ -> false in
  let only_result = overrides_signature { seen with ret = m.msig.ret } m.msig in
  if equal_ty seen.ret m.msig.ret || not (dynamic bm)
     || not ((seen.ret = TNone && dynamic m) || (only_result && (loosely bm m || (is_class_level m && is_class_level bm)))) then false
  else begin
    if !Dynamic.why then prerr_endline (Printf.sprintf "%s.%s gives an Any in the next load: %s here, %s in %s's" bm.mcls.cname bm.mname (ty_name seen.ret) (ty_name m.msig.ret) m.mcls.cname);
    let rec up (x : meth) =
      let above = Option.bind x.mcls.base (fun b -> find_method b x.mname) in
      let here = x.msig.ret <> TAny && note x in
      let above = match above with Some y -> up y | None -> false in
      here || above in
    let base = up bm in
    let own = (m.msig.ret = TNone || is_class_level m) && note m in
    base || own
  end

(* The methods of no dynamic module that give None by their hint, and that one of dynamic code overrides which
   gives a value: dynamic code looks a call of one up by its name, for the value *)
let valued : meth list ref = ref []
let rec note_valued (bm : meth) =
  if not (List.memq bm !valued) then valued := bm :: !valued;
  match Option.bind bm.mcls.base (fun b -> find_method b bm.mname) with Some up -> note_valued up | None -> ()

(* The default value of each parameter of [f] (a method's, without self) as written, in the
   signature's order (by position, *args, keyword-only). *)
let default_exprs (f : A.funcdef) =
  let a = f.fargs in
  let static = List.exists (fun (d : A.expr) -> A.is_name "staticmethod" d) f.decorators in
  let positional = match a.posonlyargs @ a.args with ps when static -> ps | _self :: rest -> rest | [] -> [] in
  let npos = List.length positional and nd = List.length a.defaults in
  List.mapi (fun i _ -> if i >= npos - nd then Some (List.nth a.defaults (i - (npos - nd))) else None) positional
  @ (match a.vararg with Some _ -> [ None ] | None -> [])
  @ a.kw_defaults
  @ (match a.kwarg with Some _ -> [ None ] | None -> [])

(* Whether a method of signature [m] may stand for one of signature [b] (what a class above gives
   it) through a bridge, as mypy takes it: the parameters of [b], each of a type [m]'s takes, then
   others with defaults or a *args, and a result that is one of [b]'s (an object of a subclass, a member of its
   union). [dynamic]: [m] is a method of dynamic code, whose Any parameters take what can be boxed
   and whose Any result is read as [b]'s when it comes back (Types.dyn_to); [stars]: [m]'s *args has a hint (one without
   has no type while types are looked for, and a method that nothing gives one is made no function) *)
let widens ?(dynamic = false) ?(library = false) ?(stars = true) (b : signature) (m : signature) =
  (* (a list or a dict that the caller, which is typed code, gives a parameter of dynamic code: one of Anys made of it, as of any such value) *)
  let rec container = function
    | TList t | TSet t -> held t | TDict (k, v) -> held k && held v
    | TUnion ts when library -> List.for_all (fun t -> unboxable t = None || match t with TList t -> held t | _ -> false) ts   (* (configparser's read(filenames: str | list[str])) *)
    | _ -> false
  and held t = unboxable t = None || container t in
  let n = List.length b.params in
  let fits ~target ty =
    let probe = mk (Local (new_var "probe" ty)) ty A.no_loc in
    equal_ty target ty
    || (target = TAny && (unboxable ty = None || dynamic && (match ty with TVar _ | TOptional (TVar _) | TUnion [ TVar _; TNone ] -> true | _ -> false)))   (* (boxed; object too) *)
    || (dynamic && ty = TAny && dyn_reads_as target)
    || (not (target = TFloat || ty = TAny || target = TAny))
       && (try Syntax.Diag.quietly (fun () -> ignore (expect_ty A.no_loc ~target probe)); true with Syntax.Diag.Error _ -> false) in
  let plain (p : param) = p.pkind = Positional || p.pkind = PosOnly in
  (* (both take a *args as their last: the bridge hands it on, http.server's log_message()) *)
  let rest (x : param) (y : param) = match x.pkind, x.pty, y.pkind, y.pty with
    | VarArgs, TTupleOf x, VarArgs, TTupleOf y -> fits ~target:y x
    | _ -> false in
  (* (def handle_charref(self, data) for the library's handle_charref(self, name), as where the types are the same: not a name that the other gives another
     parameter, which a call by keyword would mix up) *)
  let renamed (y : param) = not (List.exists (fun (p : param) -> p.pname = y.pname) b.params) in
  List.length m.params >= n
  && List.for_all (fun (p : param) -> plain p || (p.pkind = VarArgs && List.length m.params = n && p == List.nth b.params (n - 1))) b.params
  && List.for_all2 (fun (x : param) (y : param) ->
      rest x y || plain x && plain y && (x.pkind = PosOnly || (y.pkind = Positional && (x.pname = y.pname || (library && dynamic && renamed y)))) && (fits ~target:y.pty x.pty || (dynamic && y.pty = TAny && container x.pty)))
    b.params (List.filteri (fun i _ -> i < n) m.params)
  && List.for_all (fun (p : param) -> p.pdefault <> None || (p.pkind = VarArgs && stars && not dynamic)) (List.filteri (fun i _ -> i >= n) m.params)
  && (if dynamic && b.ret = TAny && (match m.ret with TGen _ | TIter _ -> true | _ -> false) then true   (* (boxed as it is) *)
      else if dynamic && (b.ret = TNone || (m.ret = TNone && dyn_reads_as b.ret)) then true
      else if b.ret = TNone || m.ret = TNone then equal_ty b.ret m.ret || (b.ret <> TNone && fits ~target:b.ret m.ret) else fits ~target:b.ret m.ret)

(* The default of [p], a parameter of dynamic code, as one of type [ty], where it is one *)
let default_as ty (p : param) =
  match p.pdefault with
  | Some { e = Call (Builtin { bk = AnyBox; _ }, [ d ], _); _ } when equal_ty ty d.ty -> Some d
  | Some ({ e = None_; _ } as d) when (match ty with TOptional _ -> true | _ -> false) -> Some { d with ty }
  | Some ({ e = None_; loc; _ } | { e = Call (Builtin { bk = AnyBox; _ }, [ { e = None_; _ } ], _); loc; _ }) when (match ty with TUnion ts -> List.mem TNone ts | _ -> false) -> Some (expect_ty loc ~target:ty (mk None_ TNone loc))
  | Some ({ e = None_; _ } as d) when ty = TAny && d.ty <> TAny -> Some (to_any d.loc { d with ty = TNone })
  | d -> d

let moved_facts ~from ~into =
  let move table = Option.iter (fun v -> Hashtbl.replace table (meth_key into) v) (Hashtbl.find_opt table (meth_key from)) in
  move class_method_calls;
  move overloads

(* The method [name] of signature [seen], its defaults [m]'s, that calls [target] of self: a bridge
   to [m]'s body, which is there *)
let bridge_to (seen : signature) name ~target (m : meth) =
  let loc = m.mloc in
  let e d = A.mk d loc in
  let first k xs = List.filteri (fun i _ -> i < k) xs in
  let n = List.length seen.params in
  let own = first n m.msig.params in
  let it = e (A.Attribute (e (A.Name ("self", A.Made)), target)) in
  let named (p : param) = e (A.Name (p.pname, A.Made)) in
  let call = if is_user_property m then it
    else e (A.Call (it, List.map (fun (p : param) -> if p.pkind = VarArgs then e (A.Starred (named p)) else named p) own, [])) in
  let self = List.hd (m.mast.fargs.posonlyargs @ m.mast.fargs.args) in
  let fargs = { A.posonlyargs = []; args = { self with annotation = None } :: List.filter_map (fun (p : param) -> if p.pkind = VarArgs then None else Some { A.name = p.pname; annotation = None; aloc = loc }) own;
                vararg = List.find_map (fun (p : param) -> if p.pkind = VarArgs then Some { A.name = p.pname; annotation = None; aloc = loc } else None) own; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = List.filter_map Fun.id (first n (default_exprs m.mast)) } in
  let body = [ { A.s = (if seen.ret = TNone then A.Expr call else A.Return (Some call)); sloc = loc } ] in
  { m with mname = name; mast = { m.mast with fname = name; fargs; body; returns = None };
           msig = { params = List.map2 (fun (b : param) (p : param) -> { b with pname = p.pname; pdefault = default_as b.pty p; pvar = new_var p.pname b.pty }) seen.params own;
                    ret = seen.ret };
           mbody = []; moverrides = []; mdoc = None }

(* Method [m] of [cls], which overrides one of signature [seen] with another that widens it, made two
   (Hir.bridges): the bridge comes back. *)
let make_bridge (cls : cls) (seen : signature) (m : meth) =
  let shown = shown_own m.mname in
  let name = Printf.sprintf "%s%d_%s_%s" own_prefix (String.length shown) shown cls.cname in
  (* (one of dynamic code that returns nothing where the base's gives a value: its None is read as one) *)
  let msig, mast =
    if m.msig.ret = TNone && seen.ret <> TNone && Hashtbl.mem dynamic_mods cls.cmod then
      ({ m.msig with ret = TAny },
       { m.mast with body = m.mast.body @ [ { A.s = A.Return (Some (A.mk (A.Constant A.None_) m.mloc)); sloc = m.mloc } ] })
    else (m.msig, m.mast) in
  let wide = { m with mname = name; msig; mast } in
  let bridge = bridge_to seen m.mname ~target:name m in
  moved_facts ~from:m ~into:wide;
  Hashtbl.remove overloads (meth_key bridge);
  Hashtbl.replace Syntax.Diag.shown_names name shown;
  bridges := (bridge, wide) :: !bridges;
  cls.methods <- List.concat_map (fun x -> if x == m then [ bridge; wide ] else [ x ]) cls.methods;
  bridge

let same_default (a : param) (b : param) =
  match (a.pdefault, default_as a.pty b) with
  | _ when a.pkind = KwArgs && b.pkind = KwArgs -> true   (* (what stands there names the method's `self`) *)
  | None, None -> true
  | Some d, Some d' -> const_same d d'
  | _ -> false

(* Method [m] of [cls], which overrides the one behind the bridges of the classes above, [b] the
   nearest: under that one's name, with a bridge of its own for each of theirs whose defaults are
   not [m]'s (a call through the base that leaves an argument out takes the object's class's) *)
let behind_bridges (cls : cls) (b : cls) (bm : meth) (m : meth) =
  let renamed = { m with mname = bm.mname } in
  moved_facts ~from:m ~into:renamed;
  let rec own name =
    match plain_method b name with
    | Some br when List.mem_assq br !bridges ->
      let w = List.assq br !bridges in
      let same = List.for_all2 same_default br.msig.params (List.filteri (fun i _ -> i < List.length br.msig.params) m.msig.params) in
      if same then own w.mname
      else begin
        let x = bridge_to br.msig name ~target:w.mname m in
        bridges := (x, renamed) :: !bridges;
        br.mvirtual <- true;
        br.moverrides <- br.moverrides @ [ x ];
        x :: own w.mname
      end
    | _ -> [] in
  let made = own m.mname in
  cls.methods <- List.concat_map (fun x -> if x == m then made @ [ renamed ] else [ x ]) cls.methods;
  renamed

(* The bridges that Protocols of typed code want over methods of dynamic code's classes (Types.want_bridge) *)
let protocol_bridges classes =
  if Hashtbl.length Types.wanted_bridges > 0 then
    List.iter (fun ((cls : cls), _, _) ->
        List.iter (fun (m : meth) ->
            match Hashtbl.find_opt Types.wanted_bridges (cls.cmod, cls.cname, m.mname) with
            | None -> ()
            | Some (md, name, shape) ->
              let seen = match shape with
                | Some s -> Some s
                | None -> Option.bind (List.find_opt (fun (p : cls) -> p.cmod = md && p.cname = name) !all_classes)
                            (fun p -> Option.map (fun (pm : meth) -> pm.msig) (find_method p m.mname)) in
              match seen with
              | Some seen when not (overrides_signature seen m.msig) && not (is_class_level m) && m.mast.type_params = [] && cls.tparams = []
                               && not (Hashtbl.mem overloads (meth_key m)) && not (is_user_property m)
                               && widens ~dynamic:true ~stars:(match m.mast.fargs.vararg with Some x -> x.annotation <> None | None -> true) seen m.msig ->
                ignore (make_bridge cls seen m)
              | _ -> ()) cls.methods) classes

(* A method a subclass overrides is virtual: same signature (the "may raise" part is checked
   with the effects). *)
let overrides classes =
  (* a method over a base's constant, or the reverse *)
  List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
      match cls.base with
      | None -> ()
      | Some b ->
        List.iter (fun (m : meth) -> match const_owner b m.mname with
            | Some o when m.mname <> "__init__" -> error m.mloc "%s overrides %s.%s, a constant of the class, with a method: not supported" m.mname o.cname m.mname
            | _ -> ()) cls.methods;
        List.iter (fun n -> match find_method b n with
            | Some m -> error s.sloc "%s.%s, a constant of the class, overrides the method %s.%s: not supported" cls.cname n m.mcls.cname n
            | None -> ()) (List.map (fun (k : const) -> k.kname) cls.classvars @ List.map fst cls.moved)) classes;
  (* a class of the body over a base's method, or the reverse (dynamic code looks such a name up as it runs) *)
  let inner (c : cls) n = List.exists (fun (k : cls) -> k.cmod = c.cmod && k.cname = c.cname ^ "." ^ n) (List.map (fun (k, _, _) -> k) classes @ !all_classes) in
  let rec above (c : cls) = match c.base with Some b -> b :: above b | None -> [] in
  List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
      if not (Hashtbl.mem dynamic_mods cls.cmod) then begin
        List.iter (fun (m : meth) ->
            Option.iter (fun (o : cls) -> error m.mloc "%s overrides %s.%s, a class defined inside the class, with a method: not supported" m.mname o.cname m.mname)
              (List.find_opt (fun b -> inner b m.mname) (above cls))) cls.methods;
        match Syntax.Nested.outer cls.cname with
        | None -> ()
        | Some o ->
          let n = Syntax.Nested.own_name cls.cname in
          List.iter (fun ((c : cls), _, _) ->
              if c.cname = o then
                match Option.bind c.base (fun b -> find_method b n) with
                | Some m -> error s.sloc "%s, a class defined inside the class, overrides the method %s.%s: not supported" cls.cname m.mcls.cname n
                | None -> ()) classes
      end) classes;
  (* typing's @final and @override, with mypy's messages: no class derives from a final class,
     no method overrides a final method, and an @override method overrides one (object's
     methods count) *)
  let object_methods = [ "__init__"; "__str__"; "__repr__"; "__eq__"; "__ne__"; "__hash__"; "__format__" ] in
  List.iter (fun (cls, _, _) ->
      (match cls.base with
       | Some b when Hashtbl.mem final_classes (Stdmods.abstract_key b "") ->
         error cls.cloc "Cannot inherit from final class \"%s\"" b.cname
       | _ -> ());
      List.iter (fun m ->
          match Option.bind cls.base (fun b -> find_method b m.mname) with
          | Some bm when Hashtbl.mem final_methods (Stdmods.abstract_key bm.mcls bm.mname) ->
            error m.mloc "Cannot override final attribute \"%s\" (previously declared in base class \"%s\")" m.mname bm.mcls.cname
          | Some _ -> ()
          | None ->
            let of_protocol = List.exists (fun (_, _, k, (p : cls)) -> k == cls && find_method p m.mname <> None) !named_protocols in
            if Hashtbl.mem override_methods (Stdmods.abstract_key cls m.mname) && not (List.mem m.mname object_methods || of_protocol) then
              error m.mloc "Method \"%s\" is marked as an override, but no base method was found with this name" m.mname)
        cls.methods) classes;
  List.iter (fun (cls, _, _) ->
      match cls.base with
      | Some b when b.chost = None && not b.cbuiltin ->
        List.iter (fun m ->
            (* a dataclass's __post_init__ takes its own InitVars: only its own __init__ calls it *)
            let own_post_init bm = m.mname = "__post_init__" && not (same_signature bm.msig m.msig) in
            if m.mname <> "__init__" then
              match find_method b m.mname with
              | Some bm when own_post_init bm -> ()
              | Some bm when is_user_property bm && is_user_property m && property_setter bm <> None && property_setter m = None ->
                error m.mloc "%s overrides %s.%s, a property with a setter, without one: not supported (mypy: a read-only property cannot override a read-write one)"
                  m.mname bm.mcls.cname m.mname
              | Some bm when (let memo (x : meth) =
                                List.exists (fun (k : meth) -> k.mname = Syntax.Memo.method_impl (Option.value (Hashtbl.find_opt mod_files x.mcls.cmod) ~default:"") x.mcls.cname x.mname) x.mcls.methods in
                              memo bm || memo m) ->
                error m.mloc "%s overrides %s.%s, one of them under functools.cache: not supported yet" m.mname bm.mcls.cname m.mname
              | Some bm when (String.starts_with ~prefix:"_decorated_" m.mname || String.starts_with ~prefix:"_cached_" m.mname) && Syntax.Ctxmgr.source_name m.mname m.mloc.line <> None ->
                error m.mloc "a decorated method of %s and one of its base class of the same name, in a file of the same name: not supported yet, rename the class" bm.mcls.cname
              | Some bm when bm.mcls.chost = None && is_user_property bm <> is_user_property m ->
                error m.mloc "%s overrides %s.%s, a %s, with a %s: not supported" m.mname bm.mcls.cname m.mname
                  (if is_user_property bm then "property" else "method") (if is_user_property m then "property" else "method")
              | Some bm when bm.mcls.chost = None && not (Class_consts.is_adapter m.mcls.cmod && is_class_level bm && is_class_level m) && (is_static_method bm <> is_static_method m || is_class_method bm <> is_class_method m) ->
                let kind x = if is_static_method x then "static method" else if is_class_method x then "class method" else "method" in
                error m.mloc "%s overrides %s.%s, a %s, with a %s: not supported" m.mname bm.mcls.cname m.mname (kind bm) (kind m)
              | Some bm when bm.mcls.chost = None ->
                let implicit (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
                let seen = { params = List.map (fun p -> { p with pty = member_ty b p.pty }) bm.msig.params; ret = member_ty b bm.msig.ret } in
                let seen = if signature_names_self bm.msig then bm.msig else seen in
                (* one that overrides the method behind a bridge has its name *)
                let m =
                  if bm.mname = m.mname then m
                  else behind_bridges cls b bm m in
                let fits = overrides_signature seen m.msig || implicit bm.msig || implicit m.msig in
                (* a call that gives them by their names would give each the other's value (mypy: the same error) *)
                if fits && not (Hashtbl.mem dynamic_mods cls.cmod) then
                  List.iteri (fun i (q : param) ->
                      if q.pkind = Positional && List.exists (fun (j, (r : param)) -> j <> i && r.pname = q.pname) (List.mapi (fun j r -> (j, r)) m.msig.params) then
                        error m.mloc "%s overrides %s.%s with its parameters in another order: %s is at another place, so a call that gives it by name and one that does not would differ"
                          (shown_own m.mname) bm.mcls.cname (shown_own m.mname) q.pname) seen.params;
                (* (an object where the base's gives an object or None: a bridge makes the one of the other, and neither need be an Any) *)
                let narrower = not fits && Hashtbl.mem dynamic_mods cls.cmod && bm.mname = m.mname && not (is_class_level m)
                               && (match seen.ret, m.msig.ret with TOptional (TClass c), TClass d -> subclass d c | _ -> false)
                               && m.mast.type_params = [] && cls.tparams = [] && not (signature_names_self bm.msig || signature_names_self m.msig)
                               && not (Hashtbl.mem overloads (meth_key bm)) && overrides_signature { seen with ret = m.msig.ret } m.msig in
                if not fits && not narrower then wider_override seen bm m;
                let more = not fits && not narrower && gives_more seen bm m in
                (* (one that gives an Any, as dynamic code's do once gives_more found them, is overridden through a bridge) *)
                let bridged = narrower || seen.ret = TAny && overrides_signature { seen with ret = m.msig.ret } m.msig in
                if not fits && bm.mname = m.mname && loosely bm m && not bridged then note_loose bm
                else if more then ()   (* (the program is loaded again) *)
                else begin
                if seen.ret = TNone && m.msig.ret <> TNone && not fits then note_valued bm;
                let m =
                  if fits then m
                  else if (not (is_class_level m)) && m.mast.type_params = [] && not (signature_names_self bm.msig || signature_names_self m.msig)
                          && not (Hashtbl.mem overloads (meth_key bm)) && (cls.tparams = [] || Hashtbl.mem dynamic_mods cls.cmod) && widens ~dynamic:(Hashtbl.mem dynamic_mods cls.cmod)
                            ~library:(match Hashtbl.find_opt mod_files bm.mcls.cmod with Some f -> Stdmods.in_dir f | None -> false)
                                ~stars:(match m.mast.fargs.vararg with Some x -> x.annotation <> None | None -> true) seen m.msig then make_bridge cls seen m
                  else if seen.ret = TFloat && m.msig.ret = TInt && overrides_signature { seen with ret = TInt } m.msig then
                    error m.mloc "%s overrides %s.%s, which gives a float, with one that gives an int: not supported, as CPython keeps the int where the call through %s has a float here; write -> float, and float(...) of what it returns"
                      (shown_own m.mname) bm.mcls.cname (shown_own m.mname) bm.mcls.cname
                  else begin
                  (* (a bridge that only dynamic code has) *)
                  if Hashtbl.mem marked_mods cls.cmod && not (Hashtbl.mem dynamic_mods cls.cmod) && widens ~dynamic:true seen m.msig then param_asked := true;
                  error m.mloc "%s overrides %s.%s with a different signature" (shown_own m.mname) bm.mcls.cname (shown_own m.mname) end in
                (* Self in an override: C++ takes another class's pointer as a result only *)
                if List.exists (fun p -> mentions_self p.pty) (bm.msig.params @ m.msig.params) then
                  error m.mloc "%s overrides %s.%s, one of whose parameters is a Self: not supported yet" m.mname bm.mcls.cname m.mname;
                if self_inside bm.msig.ret || self_inside m.msig.ret then
                  error m.mloc "%s overrides %s.%s, which gives a %s: a Self inside another type is not supported in an override yet" m.mname bm.mcls.cname m.mname (ty_name bm.msig.ret);
                if bm.mast.type_params <> [] || m.mast.type_params <> [] then
                  error m.mloc "a generic method cannot be overridden yet (a C++ member template cannot be virtual)";
                bm.mvirtual <- true;
                bm.moverrides <- bm.moverrides @ [ m ]
                end
              | None when m.mname = "__ne__" -> (
                (* the default __ne__ of the topmost class above (Hir.ne_defaults), which a !=
                   through that class or one below it calls, virtual *)
                let rec top (k : cls) = match k.base with Some u when u.chost = None && not u.cbuiltin -> top u | _ -> k in
                let a = generic_of (top b) in
                match List.assq_opt a !ne_defaults with
                | Some d when not (same_signature d.msig m.msig) ->
                  error m.mloc "__ne__ takes another type here than in %s, both below %s, whose != calls either: not supported yet" d.mcls.cname a.cname
                | Some _ -> ()
                | None -> ne_defaults := (a, m) :: !ne_defaults)
              | None when m.mname = "__str__" || m.mname = "__format__" -> (
                (* overriding the default __str__ or __format__ of a class above (text_defaults) *)
                match find_default (fun k -> if m.mname = "__str__" then k.dstr else k.dfmt) b with
                | Some d when not (List.memq m d.moverrides) -> d.mvirtual <- true; d.moverrides <- d.moverrides @ [ m ]
                | _ -> ())
              | _ -> ()) cls.methods
      | _ -> ()) classes;
  (* (what is called by name is no virtual function: C++ would ask one result of all) *)
  List.iter (fun (m : meth) -> m.mvirtual <- false; m.moverrides <- []) !loose_methods;
  if !Dynamic.found_more then raise Class_consts.Load_again

(* A class below one with an __init_subclass__ that Dynamic.subclass_hooks has not seen by the names of its bases *)
let hooks_called classes =
  if Hashtbl.length Dynamic.hooked > 0 then
    List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
        let hooked (k : cls) = Hashtbl.mem Types.dynamic_mods k.cmod && List.exists (fun (m : meth) -> String.starts_with ~prefix:Dynamic.hook_prefix m.mname) k.methods in
        let rec above (k : cls) = match k.base with Some b -> hooked (generic_of b) || above (generic_of b) | None -> false in
        if above cls && not (Hashtbl.mem Types.dynamic_mods cls.cmod && Dynamic.is_hooked cls.cname) then
          error s.sloc "class %s: the __init_subclass__ of a class above it is called only where its base is written by the name of its class statement, in dynamic code" cls.cname)
      classes

let overrides classes =
  if !Dynamic.hooks_found then raise Class_consts.Load_again;
  if not !Dynamic.found_more then hooks_called classes;
  Dynamic.found_more := false;
  (* (another method's error may be one the next load has not) *)
  protocol_bridges classes;
  try overrides classes with Syntax.Diag.Error _ when !Dynamic.found_more -> raise Class_consts.Load_again

(* The generic methods of a standard module's classes for dynamic code, which looks a method up by name
   when it runs (r.sample(xs, 2)): each with Any for its type parameters, under the hidden name whose
   shown one the engines' tables have (Hir.shown_own), calling the generic one. Of a method that takes
   or gives what dynamic code does not pass yet, none. *)
let dynamic_instances classes =
  if Hashtbl.length dynamic_mods > 0 then
    List.iter (fun ((cls : cls), _, _) ->
        if Stdmods.is_std_module cls.cmod && cls.tparams = [] then
          cls.methods <- List.concat_map (fun (m : meth) ->
              let tparams = m.mast.type_params in
              let rec any (t : ty) = match t with
                | TVar n when List.exists (fun (p : A.type_param) -> p.tname = n) tparams -> TAny
                | t -> map_ty any t in
              let kind (p : param) = match any p.pty with
                | TList TAny when Dynamic.chooses cls.cmod m.mname -> Some (TAny, `Sequence)
                | TIter TAny when cls.cmod = "random" && m.mname = "sample" -> Some (TAny, `Sequence)
                | TIter t when Dynamic.items_name t <> None -> Some (TAny, `Items (Option.get (Dynamic.items_name t)))
                | TOptional (TIter t) when Dynamic.items_name t <> None -> Some (TAny, `Items_or_none (Option.get (Dynamic.items_name t)))
                | t when dyn_reads_as t -> Some (t, `Same)
                | _ -> None in
              let kinds = List.map kind m.msig.params in
              if tparams = [] || List.exists (fun (p : A.type_param) -> p.tbound <> None) tparams || is_class_level m || is_user_property m
                 || List.exists (fun (p : param) -> p.pkind = VarArgs || p.pkind = KwArgs) m.msig.params
                 || List.mem None kinds || not (any m.msig.ret = TNone || dyn_reads_as (any m.msig.ret)) then [ m ]
              else begin
                let loc = m.mloc in
                let e d = A.mk d loc in
                let params = List.map2 (fun (p : param) k -> (p, Option.get k)) m.msig.params kinds in
                let given ((p : param), (_, how)) =
                  let x = e (A.Name (p.pname, A.Made)) in
                  let call n = e (A.Call (e (A.Name (n, A.Made)), [ x ], [])) in
                  match how with
                  | `Same -> x
                  | `Sequence -> W.of_sequence x
                  | `Items name -> call name
                  | `Items_or_none name ->
                    let items = e (A.Call (e (A.Name (Hidden.builtin "iter", A.Made)), [ call name ], [])) in
                    e (A.IfExp (e (A.Compare (x, [ A.Is ], [ e (A.Constant A.None_) ])), e (A.Constant A.None_), items)) in
                let by_name, positional = List.partition (fun ((p : param), _) -> p.pkind = KwOnly) params in
                let call = e (A.Call (e (A.Attribute (e (A.Name ("self", A.Made)), m.mname)), List.map given positional,
                                      List.map (fun ((p : param), k) -> { A.arg = Some p.pname; value = given (p, k); kloc = loc }) by_name)) in
                (* random.Random's choice(xs) of dynamic code: xs[self._index_below(len(xs))], as choices() and sample() *)
                let call = match List.partition (fun (_, (_, k)) -> k = `Sequence) params with
                  | [ ((p : param), _) ], rest ->
                    let xs = e (A.Name (p.pname, A.Made)) in
                    let special n args = e (A.Call (e (A.Name (n, A.Made)), args, [])) in
                    let own n args = e (A.Call (e (A.Attribute (e (A.Name ("self", A.Made)), n)), special "<len>" [ xs ] :: args, [])) in
                    let floats ((p : param), (_, how)) = match how with
                      | `Items_or_none name ->
                        let x = e (A.Name (p.pname, A.Made)) in
                        e (A.IfExp (e (A.Compare (x, [ A.Is ], [ e (A.Constant A.None_) ])), e (A.Constant A.None_), special name [ x ]))
                      | `Items (_ : string) | `Sequence | `Same -> e (A.Name (p.pname, A.Made)) in
                    if m.mname = "choice" then special "<at>" [ xs; own "_index_below" [] ]
                    else
                      let places = own (if m.mname = "sample" then "_sample_indices" else "_weighted") (List.map floats rest) in
                      let i = e (A.Name ("at", A.Made)) in
                      e (A.Comp (`List, [ special "<at>" [ xs; i ] ], [ { A.target = i; iter = places; ifs = [] } ]))
                  | _ -> call in
                let name = Printf.sprintf "%s%d_%s_%s" own_prefix (String.length m.mname) m.mname cls.cname in
                Hashtbl.replace Syntax.Diag.shown_names name m.mname;
                [ m;
                  { m with mname = name;
                           mast = { m.mast with fname = name; type_params = []; returns = None;
                                                body = [ { A.s = (if m.msig.ret = TNone then A.Expr call else A.Return (Some call)); sloc = loc } ] };
                           msig = { params = List.map (fun ((p : param), (t, _)) -> { p with pty = t; pdefault = default_as t p; pvar = new_var p.pname t }) params; ret = any m.msig.ret };
                           mbody = []; moverrides = []; mdoc = None } ]
              end) cls.methods) classes

(* What a maker that always raises says, by its Hir.meth_key: its class's __init__ takes an
   argument of the shape in another type. Lifetime: the process. *)
let misfits : (string, string) Hashtbl.t = Hashtbl.create 8

(* Each maker's call shape, by its name (add_makers). Lifetime: the process (the name says the
   shape). *)
let makers : (string, int * string list) Hashtbl.t = Hashtbl.create 8

(* -- default values of overrides ------------------------------------------------------ *)

(* A call leaves an argument out: CPython fills it with the default of the function it calls, the
   override of the receiver's class. Where the overrides of a
   method disagree on a default (another value, or none), every method of the family gets a
   trampoline `$dflt_<name>(mask, params...)` (C++ `snk_h_dflt_<name>`, a hidden name), virtual as the method is: each class's fills
   the parameters the mask names with its own defaults (CPython's TypeError for one it has no
   default for) and calls its own method. A call that leaves out such a parameter calls the
   trampoline (Check.object_method_call); a call that passes every argument, or leaves out only
   parameters whose default the whole family shares, calls the method itself. *)
let default_trampolines : (meth * meth) list ref = ref []

let trampoline_of (m : meth) = List.assq_opt m !default_trampolines

(* A trampoline's name: its frame is hidden from a traceback (CPython's TypeError for a missing
   argument comes from the call's frame). *)
let trampoline_prefix = Names.hidden "dflt_"

(* The makers: what `cls(...)` in a class method calls (add_makers). *)
let maker_prefix = Names.hidden "new_"

(* a method the compiler made between a call and what it calls, which no traceback shows *)
let trampoline_of_name n = String.starts_with ~prefix:trampoline_prefix n || String.starts_with ~prefix:maker_prefix n

(* Whether [m] is a bridge (Hir.bridges), read from its checked body, which a program read from HIR
   JSON has too: a call of the method behind it; or from the list of them, where the body is no such call any more
   (a release build's inlining puts the method behind it there) *)
let is_bridge (m : meth) =
  List.mem_assq m !bridges ||
  let behind (x : expr) = match x.e with
    | Call (Method w, { e = Self; _ } :: _, _) when String.starts_with ~prefix:trampoline_prefix w.mname ->
      (* (through the trampoline of defaults the overrides disagree on) *)
      let k = String.length trampoline_prefix in
      shown_own ("$" ^ String.sub w.mname k (String.length w.mname - k)) = shown_own m.mname
    | Call (Method w, { e = Self; _ } :: _, _) -> String.starts_with ~prefix:own_prefix w.mname && w.mname <> m.mname && shown_own w.mname = shown_own m.mname
    | _ -> false in
  match m.mbody with
  | [ { s = Return (Some x) | ExprStmt x; _ } ] ->
    let rec any (x : expr) = behind x || List.exists any (children x) in
    any x
  | _ -> false

let hidden_frame (m : meth) = trampoline_of_name m.mname || is_bridge m || Class_consts.is_adapter m.mcls.cmod

let rec family_members (m : meth) = m :: List.concat_map family_members m.moverrides

(* For each parameter of [m]: whether an override below [m] gives it another default or none, so
   that a call through [m] leaving it out must take the receiver's (the trampoline). *)
let varying_defaults (m : meth) =
  let below = List.concat_map family_members m.moverrides in
  List.mapi (fun i (p : param) ->
      p.pdefault <> None
      && List.exists (fun (o : meth) -> match List.nth_opt o.msig.params i with Some q -> not (same_default p q) | None -> true) below)
    m.msig.params

(* CPython's TypeError for arguments missing from a call of [qual] (Python/ceval.c
   missing_arguments): "C.f() missing 2 required positional arguments: 'a' and 'b'". *)
let missing_message qual kind (names : string list) =
  let q = List.map (fun n -> "'" ^ n ^ "'") names in
  let listed = match List.rev q with
    | [ a ] -> a
    | [ b; a ] -> a ^ " and " ^ b
    | last :: rest -> String.concat ", " (List.rev rest) ^ ", and " ^ last
    | [] -> "" in
  let n = List.length names in
  Printf.sprintf "%s() missing %d required %s argument%s: %s" qual n kind (if n = 1 then "" else "s") listed

(* The trampoline of [m] (its class's own method of the family): see default_trampolines. *)
let make_trampoline (m : meth) =
  let loc = m.mloc in
  let e d = A.mk d loc in
  let st s = { A.s; sloc = loc } in
  let name n = e (A.Name (n, A.Made)) in
  let int k = e (A.Constant (A.Int (string_of_int k))) in
  let mask = Names.hidden "mask" in
  let params = m.msig.params in
  let defaults = default_exprs m.mast in
  let bit i = 1 lsl i in
  if List.length params > 30 then error loc "a method with more than 30 parameters whose overrides differ in their default values is not supported by Snakehead yet";
  let masked i = e (A.BinOp (name mask, A.BitAnd, int (bit i))) in
  (* the parameters this class has defaults for, filled where the mask names them *)
  let fills = List.concat (List.mapi (fun i ((p : param), d) ->
      match d with
      | Some (d : A.expr) when p.pkind <> VarArgs && p.pkind <> KwArgs -> [ st (A.If (masked i, [ st (A.Assign ([ name p.pname ], d)) ], [])) ]
      | _ -> []) (List.combine params defaults)) in
  (* those it has none for: CPython's TypeError, positional ones reported first *)
  let lacking = List.filter_map (fun (i, ((p : param), d)) -> if d = None && p.pkind <> VarArgs && p.pkind <> KwArgs then Some (i, p) else None)
      (List.mapi (fun i x -> (i, x)) (List.combine params defaults)) in
  if List.length lacking > 6 then error loc "an override leaving out the defaults of more than 6 parameters is not supported by Snakehead yet";
  let qual = m.mcls.cname ^ "." ^ m.mname in
  let all_bits = List.fold_left (fun acc (i, _) -> acc lor bit i) 0 lacking in
  let rec subsets = function [] -> [ [] ] | x :: rest -> let r = subsets rest in List.map (fun s -> x :: s) r @ r in
  let raises = List.filter_map (fun combo ->
      if combo = [] then None
      else
        let pos = List.filter (fun (_, (p : param)) -> p.pkind <> KwOnly) combo in
        let msg = if pos <> [] then missing_message qual "positional" (List.map (fun (_, (p : param)) -> p.pname) pos)
          else missing_message qual "keyword-only" (List.map (fun (_, (p : param)) -> p.pname) combo) in
        let bits = List.fold_left (fun acc (i, _) -> acc lor bit i) 0 combo in
        let test = e (A.Compare (e (A.BinOp (name mask, A.BitAnd, int all_bits)), [ A.Eq ], [ int bits ])) in
        let exc = e (A.Call (name "TypeError", [ e (A.Constant (A.Str msg)) ], [])) in
        Some (st (A.If (test, [ st (A.Raise (Some exc, None)) ], [])))) (subsets lacking) in
  let pos_args = List.filter_map (fun (p : param) ->
      match p.pkind with
      | Positional | PosOnly -> Some (name p.pname)
      | VarArgs -> Some (e (A.Starred (name p.pname)))
      | KwOnly | KwArgs -> None) params in
  let kw_args = List.filter_map (fun (p : param) ->
      if p.pkind = KwOnly then Some { A.arg = Some p.pname; value = name p.pname; kloc = loc }
      else if p.pkind = KwArgs then Some { A.arg = None; value = name p.pname; kloc = loc } else None) params in
  let call = e (A.Call (e (A.Attribute (name "self", m.mname)), pos_args, kw_args)) in
  let last = if m.msig.ret = TNone then [ st (A.Expr call) ] else [ st (A.Return (Some call)) ] in
  let arg n = { A.name = n; annotation = None; aloc = loc } in
  let tname = trampoline_prefix ^ (if Names.is_hidden m.mname then String.sub m.mname 1 (String.length m.mname - 1) else m.mname) in
  let fargs = { A.posonlyargs = []; args = List.map arg ("self" :: mask :: List.filter_map (fun (p : param) -> if p.pkind = Positional || p.pkind = PosOnly then Some p.pname else None) params);
                vararg = List.find_map (fun (p : param) -> if p.pkind = VarArgs then Some (arg p.pname) else None) params;
                kwonlyargs = List.filter_map (fun (p : param) -> if p.pkind = KwOnly then Some (arg p.pname) else None) params;
                kw_defaults = List.filter_map (fun (p : param) -> if p.pkind = KwOnly then Some None else None) params;
                kwarg = List.find_map (fun (p : param) -> if p.pkind = KwArgs then Some (arg p.pname) else None) params; defaults = [] } in
  let fast = { A.fname = tname; fargs; body = raises @ fills @ last; decorators = []; returns = None; type_params = []; is_async = false } in
  let fresh (p : param) = { p with pdefault = None; pvar = new_var p.pname p.pty } in
  let msig = { params = { pname = mask; pty = TInt; pdefault = None; pvar = new_var mask TInt; pkind = PosOnly } :: List.map fresh params;
               ret = m.msig.ret } in
  { m with mname = tname; msig; mbody = []; mdoc = None; mast = fast; mraises = []; mfails = false;
           mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

(* The trampolines of this module's method families whose overrides disagree on a default
   (default_trampolines): added to each class of the family, and overriding one another as the
   methods do. *)
let add_default_trampolines classes =
  let implicit (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
  let script_base (x : meth) = match x.mcls.base with
    | Some b -> (match plain_method b x.mname with
        (* (one that dynamic code calls by name is not of its overrides' family: loose_methods) *)
        | Some bm when bm.mcls.chost = None && not bm.mcls.cbuiltin && not (by_name bm && not (List.memq x bm.moverrides)) -> Some bm
        | _ -> None)
    | None -> None in
  let same_defaults (a : meth) (b : meth) =
    List.length a.msig.params = List.length b.msig.params && List.for_all2 same_default a.msig.params b.msig.params in
  List.iter (fun (cls, _, _) ->
      List.iter (fun (m : meth) ->
          if m.mname <> "__init__" then
            match script_base m with
            | Some bm ->
              (* an override: its family's top decides, unless the top is in another module, whose
                 calls were checked without a trampoline *)
              let rec root (x : meth) = match script_base x with Some y -> root y | None -> x in
              let r = root m in
              (* (a family that is called by name has no trampolines: nor are the calls through [bm] for its default) *)
              if by_name r && not (same_defaults bm m) && loosely bm m then note_loose bm;
              if r.mcls.cmod <> cls.cmod && not (same_defaults bm m) then
                error m.mloc "%s overrides %s.%s with different default argument values, %s being defined in another module: not supported by Snakehead yet (CPython uses the override's default; define the override in %s's module, or give it the same defaults)"
                  (shown_own m.mname) bm.mcls.cname (shown_own m.mname) r.mcls.cname r.mcls.cname
            | None when by_name m -> ()   (* (its calls take the default of the method they find) *)
            | None ->
              let members = family_members m in
              if m.moverrides <> [] && trampoline_of m = None && List.exists (fun o -> not (same_defaults m o)) members then begin
                List.iter (fun (o : meth) ->
                    if implicit o.msig then
                      error o.mloc "%s overrides %s.%s with different default argument values in a method without type hints: not supported by Snakehead yet (annotate it)" (shown_own o.mname) m.mcls.cname (shown_own m.mname)) members;
                let pairs = List.map (fun (o : meth) -> (o, make_trampoline o)) members in
                default_trampolines := pairs @ !default_trampolines;
                List.iter (fun ((o : meth), t) ->
                    o.mcls.methods <- o.mcls.methods @ [ t ];
                    let subs = List.map (fun x -> List.assq x pairs) o.moverrides in
                    if subs <> [] then begin t.mvirtual <- true; t.moverrides <- subs end) pairs
              end) cls.methods) classes

(* The calls of a Protocol's method that leave arguments out or give some by keyword: the method, the places of those
   parameters, where. CPython takes the default and the names of the object's class, compiled code the Protocol's *)
let protocol_calls : (meth * int list * int list * A.loc * string) list ref = ref []

(* Each class that may be called so, and those below it, must have the Protocol's there *)
let check_protocol_calls () =
  (* (once the types are inferred) *)
  if not !Implicit.active then List.iter (fun (file, loc, (c : cls), (p : cls)) ->
      if c.tparams = [] && not (Hashtbl.mem Types.dynamic_mods c.cmod) then
        match Types.conform_error c p with
        (* (a class below may have it) *)
        | Some why when String.starts_with ~prefix:"it has no attribute" why ->
          List.iter (fun (file, loc, (k : cls)) ->
              if k == c || List.memq c (List.map generic_of (strict_ancestors k)) then
                match Types.conform_error k p with
                | Some why -> Syntax.Diag.file := file; error loc "%s cannot be made: it names the Protocol %s among its bases and has not what it asks for: %s" k.cname p.cname why
                | None -> ()) (List.rev !made_of_named)
        | Some why -> Syntax.Diag.file := file; error loc "%s names the Protocol %s among its bases and has not what it asks for: %s" c.cname p.cname why
        | None -> ()) (List.rev !named_protocols);
  List.iter (fun ((pm : meth), left_out, by_keyword, loc, file) ->
      let what = pm.mcls.cname ^ "." ^ pm.mname in
      let seen = ref [] in
      let same (m : meth) =
        let at i = List.nth_opt m.msig.params i and of_p i = List.nth pm.msig.params i in
        let whose = m.mcls.cname ^ "." ^ pm.mname in
        let stop fmt = Printf.ksprintf (fun s -> Syntax.Diag.file := file; error loc "%s" s) fmt in
        List.iter (fun i -> match (of_p i).pdefault, at i with
            | Some d, Some { pdefault = Some e; pname; _ } when not (const_same d e) ->
              stop "this call through %s gives its default value of %s, where %s, which it may call, has another (CPython gives the object's class's): give the argument here, or write the same default value there" what pname whose
            | _ -> ()) left_out;
        List.iter (fun i -> match at i with
            | Some q when (q.pkind = Positional || q.pkind = KwOnly) && q.pname = (of_p i).pname -> ()
            | Some q ->
              stop "this call through %s gives %s by keyword, where the parameter of %s, which it may call, is %s%s (CPython reads the names of the object's class): give it by position, or name it alike"
                what (of_p i).pname whose q.pname (if q.pkind = PosOnly then ", taken by position alone" else "")
            | None -> ()) (by_keyword @ List.filter (fun i -> (of_p i).pkind = KwOnly) left_out) in
      let rec below (c : cls) =
        List.iter (fun (m : meth) -> if shown_own m.mname = pm.mname && not (trampoline_of_name m.mname) then same m) c.methods;
        List.iter below c.subclasses in
      let rec from (m : meth) =
        if not (List.memq m !seen) then begin
          seen := m :: !seen;
          if is_protocol m.mcls then List.iter from m.moverrides
          else begin same m; List.iter below (generic_of m.mcls).subclasses end
        end in
      if is_protocol pm.mcls then List.iter from pm.moverrides else from pm) (List.rev !protocol_calls)

(* -- cls(...) in a class method ------------------------------------------------------- *)

(* `cls(a, k=b)` makes an object of the class the method is called on, a subclass's too: its
   __init__, its defaults. Class C whose class methods call cls gets, for each shape of
   such a call (how many positional arguments, which keywords), a maker: a hidden class
   method `$new_<n>_C_<shape>(args)` that returns C(args), its parameters of the types C's own
   __init__ takes there (what mypy checks the call by); each class below C overrides it with
   its own call. A class whose __init__ does not take the arguments raises CPython's TypeError. *)
let depth (c : cls) = List.length (strict_ancestors (generic_of c))

let maker_name (c : cls) npos kws =
  Printf.sprintf "%s%d_%s_%s" maker_prefix (depth c) (generic_of c).cname (String.concat "_" (string_of_int npos :: kws))

(* What the arguments of a shape bind to among [params]: each argument's parameter, or CPython's
   TypeError (its text after the function's name). *)
let bind_shape (params : param list) npos kws =
  let positional = List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params in
  let vararg = List.find_opt (fun p -> p.pkind = VarArgs) params in
  let quoted (ps : param list) = List.map (fun p -> p.pname) ps in
  let elt (p : param) = match p.pty with TTupleOf t -> { p with pty = t } | _ -> p in
  let given = List.filteri (fun i _ -> i < npos) positional in
  let n = List.length positional in
  let rec keywords acc = function
    | [] -> Ok (List.rev acc)
    | k :: rest -> (
      match List.find_opt (fun p -> p.pname = k && (p.pkind = Positional || p.pkind = KwOnly)) params with
      | None -> Error (Printf.sprintf " got an unexpected keyword argument '%s'" k)
      | Some p when List.memq p given -> Error (Printf.sprintf " got multiple values for argument '%s'" k)
      | Some p -> keywords (p :: acc) rest) in
  match keywords [] kws with
  | Error e -> Error e
  | Ok byname when npos > n && vararg = None ->   (* (after the keywords' errors, as CPython looks) *)
    let required = List.length (List.filter (fun p -> p.pdefault = None) positional) in
    let takes = if required < n then Printf.sprintf "from %d to %d" (required + 1) (n + 1) else string_of_int (n + 1) in
    let kwonly = match List.length (List.filter (fun p -> p.pkind = KwOnly) byname) with
      | 0 -> ""
      | k -> Printf.sprintf " positional arguments (and %d keyword-only argument%s)" k (if k = 1 then "" else "s") in
    Error (Printf.sprintf " takes %s positional argument%s but %d%s were given" takes (if n = 0 then "" else "s") (npos + 1) kwonly)
  | Ok byname -> (
    let missing kind = List.filter (fun p -> kind p.pkind && p.pdefault = None && not (List.memq p given) && not (List.memq p byname)) params in
    let tail kind ps = let full = missing_message "" kind (quoted ps) in String.sub full 2 (String.length full - 2) in
    match (missing (fun k -> k = Positional || k = PosOnly), missing (fun k -> k = KwOnly)) with
    | (_ :: _ as ps), _ -> Error (tail "positional" ps)
    | [], (_ :: _ as ps) -> Error (tail "keyword-only" ps)
    | [], [] ->
      let extra = List.init (max 0 (npos - n)) (fun _ -> elt (Option.get vararg)) in
      Ok (given @ extra @ byname))

(* A class whose `cls(...)` is C(...) itself: nothing derives from it. *)
let makes_itself (c : cls) = c.value || Hashtbl.mem final_classes (Stdmods.abstract_key (generic_of c) "")

(* What a call of [cls] of a shape binds to: bind_shape of its __init__'s parameters, or, of an
   exception class without one, any positional arguments (BaseException's *args: object). *)
let bind_ctor (cls : cls) npos kws =
  if init_source cls = `None && subclass cls Exceptions.base_exc then
    if kws <> [] then Error (cls.cname ^ "() takes no keyword arguments")
    else Ok (List.init npos (fun i -> let n = Hidden.maker_arg i in { pname = n; pty = TAny; pdefault = None; pvar = new_var n TAny; pkind = PosOnly }))
  else
    match bind_shape (ctor_params cls) npos kws with
    | Ok ps -> Ok ps
    | Error msg -> Error (match init_source cls with
        | `None -> Syntax.Redefined.written_name cls.cname ^ "() takes no arguments"
        | `Own _ | `Gen _ -> ctor_shown cls ^ "()" ^ msg)

(* The types a value of type [t] may be of, a union's members *)
let members_of = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ]

let add_makers menv classes =
  (* a name for isinstance() of type [t] in the module, or none *)
  let test_name (t : ty) =
    let bound n g same =
      if Option.fold ~none:false ~some:same (Hashtbl.find_opt menv.globals n) then Some n
      else (let h = Names.hidden ("type_" ^ n) in Hashtbl.replace menv.globals h g; Some h) in
    match t with
    | TInt -> Some "int" | TFloat -> Some "float" | TBool -> Some "bool" | TStr -> Some "str"
    | TList _ -> Some "list" | TDict _ -> Some "dict" | TSet _ -> Some "set" | TTuple _ -> Some "tuple"
    | TClass c when c.tparams = [] && c.origin = None && c.ckind = CKPlain -> bound c.cname (GClass c) (function GClass d -> d == c | _ -> false)
    | TEnum en -> bound en.ename (GEnum en) (function GEnum d -> d == en | _ -> false)
    | _ -> None in
  let implicit (ps : param list) = List.exists Implicit.open_param ps in
  let maker (cls : cls) loc name npos kws (ptys : ty list) ret =
    let e d = A.mk d loc in
    let params = List.mapi (fun i ty ->
        let n = Hidden.maker_arg i in { pname = n; pty = ty; pdefault = None; pvar = new_var n ty; pkind = PosOnly }) ptys in
    let arg i = e (A.Name (Hidden.maker_arg i, A.Made)) in
    let raise_expr x = A.Raise (Some (e (A.Call (e (A.Name ("TypeError", A.Made)), [ x ], []))), None) in
    let raises msg = raise_expr (e (A.Constant (A.Str msg))) in
    let stmt s = { A.s; sloc = loc } in
    let body =
      match Stdmods.missing_abstract cls with
      | Some msg when Stdmods.checks_abstract cls -> [ stmt (raises msg) ]
      | Some msg -> error cls.cloc "%s, which cls(...) in a class method makes: not supported where the class does not derive from abc.ABC (CPython makes it)" msg
      | None -> (
        match bind_ctor cls npos kws with
        | Error msg -> [ stmt (raises msg) ]
        | Ok ps ->
          (* [nones]: the arguments that are None there *)
          let made nones =
            let arg i = if List.mem i nones then e (A.Constant A.None_) else arg i in
            let kw = List.mapi (fun i k -> { A.arg = Some k; value = arg (npos + i); kloc = loc }) kws in
            (* (an adapter's: the class of the loaded module that the method is called on, Driver.Adapters) *)
            let made = if not (Class_consts.is_adapter cls.cmod) then e (A.Name (cls.cname, A.Made))
              else e (A.Call (e (A.Name ("_over", A.Made)), [ e (A.Name ("cls", A.Made)); e (A.Constant (A.Str "$class")) ], [])) in
            [ stmt (A.Return (Some (e (A.Call (made, List.init npos arg, kw))))) ] in
          (* each argument of a type the __init__'s parameter takes, tested where only the value
             tells; another raises TypeError before the object is made *)
          let owner = match init_source cls with `Own m -> m.mcls.cname | `Gen d -> d.cname | `None -> cls.cname in
          let rec fit nones i = function
            | [] -> made nones
            | ((p : param), t) :: rest when Implicit.is_placeholder p.pty || assignable ~target:p.pty t || (p.pty = TFloat && t = TInt) -> fit nones (i + 1) rest
            | (p, t) :: rest ->
              let unsupported () =
                error cls.cloc "the __init__ of %s takes %s: %s, where cls(...) in a class method of a class above passes %s: not supported yet"
                  cls.cname p.pname (ty_name p.pty) (ty_name t) in
              let must = Printf.sprintf "%s.__init__() argument %s must be %s, not " owner
                  (if i < npos then string_of_int (i + 1) else "'" ^ List.nth kws (i - npos) ^ "'") (ty_name p.pty) in
              let is_a (m : ty) =
                if m = TNone then e (A.Compare (arg i, [ A.Is ], [ e (A.Constant A.None_) ]))
                else match test_name m with
                  | Some n -> e (A.Call (e (A.Name ("isinstance", A.Made)), [ arg i; e (A.Name (n, A.Made)) ], []))
                  | None -> unsupported () in
              let wrong (m : ty) = match m with
                | TAny ->
                  List.map (fun m -> stmt (A.If (is_a m, [ stmt (raises (must ^ ty_name m)) ], [])))
                    (List.filter (fun m -> not (List.exists (equal_ty m) (members_of p.pty))) [ TNone; TBool; TInt; TFloat; TStr ])
                  @ [ stmt (raises (must ^ "a value of another type")) ]
                | TClass _ ->
                  let name = e (A.Attribute (e (A.Call (e (A.Name ("type", A.Made)), [ arg i ], [])), "__name__")) in
                  [ stmt (raise_expr (e (A.BinOp (e (A.Constant (A.Str must)), A.Add, name)))) ]
                | m -> [ stmt (raises (must ^ ty_name m)) ] in
              let members = members_of t and wanted = members_of p.pty in
              let takes m = List.exists (fun w -> equal_ty w m || assignable ~target:w m) (p.pty :: wanted) || (m = TInt && List.mem TFloat wanted) in
              (* the types [m] may turn out to be that the parameter takes *)
              let below (m : ty) = match m with
                | TClass c -> List.filter (function TClass d -> not (is_protocol d) && derives d c | _ -> false) wanted
                | TAny ->
                  List.iter (function TInt | TFloat | TBool | TStr | TNone | TClass { origin = None; _ } -> () | _ -> unsupported ()) wanted;
                  wanted @ (if List.mem TFloat wanted && not (List.mem TInt wanted) then [ TInt ] else [])
                | _ -> [] in
              let taken = List.filter takes members in
              let tested = List.concat_map (fun m -> if takes m then [] else below m) members in
              let refused = List.filter (fun m -> not (takes m) && below m = []) members in
              if taken = [] && tested = [] then begin
                Hashtbl.replace misfits (Printf.sprintf "m:%s:%s.%s" cls.cmod cls.cname name) (must ^ ty_name t);
                let rec each = function
                  | [] -> []
                  | [ m ] -> wrong m
                  | m :: ms -> stmt (A.If (is_a m, wrong m, [])) :: each ms in
                each refused
              end
              else
                List.map (fun m -> stmt (A.If (is_a m, wrong m, []))) refused
                @ (match taken, tested with
                    | _, [] -> fit nones (i + 1) rest
                    | [], [ d ] ->
                      let other = List.find (fun m -> below m <> []) members in
                      stmt (A.If (e (A.UnaryOp (A.Not, is_a d)), wrong other, [])) :: fit nones (i + 1) rest
                    | _ ->
                      let other = List.find (fun m -> below m <> []) members in
                      List.map (fun m -> stmt (A.If (is_a m, fit (if m = TNone then i :: nones else nones) (i + 1) rest, []))) (taken @ tested)
                      @ wrong other) in
          fit [] 0 (List.combine ps ptys)) in
    let arg n = { A.name = n; annotation = None; aloc = loc } in
    let fargs = { A.posonlyargs = []; args = arg "cls" :: List.map (fun p -> arg p.pname) params; vararg = None; kwonlyargs = [];
                  kw_defaults = []; kwarg = None; defaults = [] } in
    let mast = { A.fname = name; fargs; body; decorators = [ e (A.Name ("classmethod", A.Made)) ]; returns = None;
                 type_params = []; is_async = false } in
    { mname = name; mcls = cls; msig = { params; ret }; mbody = []; mloc = loc; mdoc = None; mast; mraises = []; mfails = false;
      mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] } in
  List.iter (fun ((cls : cls), _, _) ->
      if not cls.value && cls.ckind = CKPlain then begin
        (* the makers of the classes above, for this class (a @final one's too) *)
        let rec above seen = function
          | Some (b : cls) when b.chost = None && not b.cbuiltin ->
            let b = generic_of b in
            let own = List.filter (fun (m : meth) -> String.starts_with ~prefix:maker_prefix m.mname && not (List.mem m.mname seen)) b.methods in
            own @ above (List.map (fun (m : meth) -> m.mname) own @ seen) b.base
          | _ -> [] in
        List.iter (fun (bm : meth) ->
            if cls.tparams <> [] then
              error cls.cloc "a generic class deriving from %s, whose class methods call cls(...), is not supported yet" bm.mcls.cname;
            let npos, kws = Hashtbl.find makers bm.mname in
            let m = maker cls cls.cloc bm.mname npos kws (List.map (fun p -> p.pty) bm.msig.params) bm.msig.ret in
            cls.methods <- cls.methods @ [ m ];
            bm.mvirtual <- true;
            bm.moverrides <- bm.moverrides @ [ m ]) (above [] cls.base);
        (* its own *)
        if cls.tparams = [] && not (makes_itself cls) then
          List.iter (fun (m : meth) ->
              if not (String.starts_with ~prefix:maker_prefix m.mname) then
                List.iter (fun (npos, kws) ->
                    let name = maker_name cls npos kws in
                    let params = ctor_params cls in
                    if not (List.exists (fun (x : meth) -> x.mname = name) cls.methods) && not (implicit params) then
                      match bind_ctor cls npos kws with
                      | Error _ -> ()   (* the call's error is reported where it is *)
                      | Ok ps ->
                        Hashtbl.replace makers name (npos, kws);
                        Hashtbl.replace Syntax.Diag.shown_names name "cls(...)";
                        cls.methods <- cls.methods @ [ maker cls m.mloc name npos kws (List.map (fun p -> p.pty) ps) (TClass cls) ])
                  (Option.value (Hashtbl.find_opt class_method_calls (meth_key m)) ~default:[])) cls.methods
      end) classes

(* A frozen dataclass whose objects may be held by value. Not a class of a dynamic module, whose
   names are Anys: they keep one object. (A typed module's goes into an Any in a box: snakehead::ValueBox)
   Nor one whose own __eq__ may answer False of an object and itself (Own_eq), nor one with a __ne__ written in it, which
   takes any object: a value has no box that keeps its class's methods. *)
let writes_ne (c : A.classdef) = List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef { fname = "__ne__"; _ } -> true | _ -> false) c.cbody
let may_be_value (c : cls) = c.frozen && c.base = None && not (Hashtbl.mem dynamic_mods c.cmod)

(* Value structs, decided first from the field annotations alone, before class_members types
   the fields and methods: `T | None` of a value struct is a union (std::variant), of a heap
   class an optional pointer (Types.union_ty), so the classes' annotations need to know which
   is which (a field `base: Reg | None` of a value struct Reg was a null pointer). A
   union with None is never a value, however it is held, so the annotations decide alone;
   value_structs decides again from the fields. *)
let early_value_structs menv classes =
  let fields = List.map (fun (cls, (c : A.classdef), _) ->
      if not (cls.frozen && cls.base = None) then (cls, [])
      else begin
        fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
        fctx.type_bounds <- type_param_bounds menv cls.tparams;
        Fun.protect ~finally:(fun () -> fctx.type_vars <- []; fctx.type_bounds <- []) @@ fun () ->
        (cls, List.filter_map (fun (s : A.stmt) ->
             match s.s with
             | A.AnnAssign ({ desc = A.Name (n, _); _ }, ann, _, _)
               when wrapped_ann menv "ClassVar" ann = None && wrapped_ann menv "InitVar" ann = None
                    && (match ann.desc with S.Name "KW_ONLY" -> false | _ -> true) ->
               Some (n, (try ann_ty menv ann with Syntax.Diag.Error _ -> TAny))   (* class_members reports it *)
             | _ -> None) c.cbody)
      end) classes in
  List.iter2 (fun (cls, tys) (_, c, _) -> cls.value <- may_be_value cls && not (writes_ne c) && Own_eq.sure_of_itself c tys) fields classes;
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (cls, tys) ->
        if cls.value && not (List.for_all (fun (_, t) -> is_value_ty t) tys) then (cls.value <- false; changed := true)) fields
  done

(* Value structs: frozen dataclasses of value fields (a fixed point: a field of another such
   class is a value only while that class stays one). *)
let value_structs classes =
  let changed = ref true in
  List.iter (fun (cls, c, _) -> cls.value <- may_be_value cls && not (writes_ne c) && Own_eq.sure_of_itself c (List.map (fun (f : field) -> (f.fname, f.fty)) cls.fields)) classes;
  while !changed do
    changed := false;
    List.iter (fun (cls, _, _) ->
        if cls.value && not (List.for_all (fun f -> is_value_ty f.fty) cls.fields) then (cls.value <- false; changed := true)) classes
  done
  (* the others (reference fields, a base class, type parameters) are heap objects whose fields
     the checker does not let anything assign *)

(* Two-phase construction (specification 4.2): every class with an __init__, its own or
   the one a dataclass generates, is allocated whole and then its __init__ runs as the member
   init_ on the finished object. The object has its final C++ dynamic type while __init__
   runs, so a method a subclass overrides, called from a base's __init__ (on self, through a
   function self is passed to, a closure or an implicit dunder call), runs the override, as
   CPython runs it. Not a value struct (an aggregate built with braces, which no class derives
   from and which has no __post_init__ yet), a TypedDict or a Protocol; a class with no
   __init__ of its own inherits its base's init_. *)
let two_phase_classes classes =
  (* a class's Self was made before its value struct was decided *)
  List.iter (fun ((cls : cls), _, _) -> Option.iter (fun (s : cls) -> s.value <- cls.value; s.frozen <- cls.frozen) cls.selfty) classes;
  List.iter (fun (cls, _, _) ->
      let kind_ok = match cls.ckind with CKPlain | CKNamedTuple -> true | CKTypedDict _ | CKProtocol | CKErased _ -> false in
      if kind_ok && (not cls.value) && (cls.dataclass || List.exists (fun m -> m.mname = "__init__") cls.methods) then
        cls.two_phase <- true) classes

(* A module function's parameters of a Protocol type, each a type parameter of its own bounded by
   the Protocol: the function is a template, which a call instantiates with the argument's class
   (static dispatch, no wrapper). Not for a generator or coroutine, nor a parameter with a
   default, nor one whose class the body asks (isinstance(x, C), a class pattern: the instances would
   be of different types there); those keep the Protocol type (a wrapper, Types.erase). *)
let protocol_params menv (f : A.funcdef) =
  if f.is_async || W.contains_yield f.body then f
  else begin
    let a = f.fargs in
    let nd = List.length a.defaults and n = List.length a.args in
    let extra = ref [] in
    let rec asks n (s : A.stmt) =
      List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Name ("isinstance", _); _ }, { desc = A.Name (m, _); _ } :: _, _) -> m = n
          | _ -> false)) (W.stmt_exprs s)
      || (match s.s with A.Match ({ desc = A.Name (m, _); _ }, _) -> m = n | A.FunctionDef f -> List.exists (asks n) f.body | _ -> false)
      || List.exists (List.exists (asks n)) (W.blocks s) in
    let args = List.mapi (fun i (x : A.arg) ->
        match x.annotation with
        | Some ({ desc = (S.Name pn | S.Subscript ({ desc = S.Name pn; _ }, _)); _ } as ann) when i < n - nd && not (List.exists (asks x.name) f.body) -> (
          let generic = match ann.desc with S.Name _ -> false | _ -> true in
          match Hashtbl.find_opt menv.globals pn with
          | Some (GClass p) when is_protocol p && generic = (p.tparams <> [])
                                 && not (generic && List.exists (fun (t : A.type_param) -> SW.exists_expr (fun (e : A.hint) -> e.desc = S.Name t.tname) ann) f.type_params) && not (Hashtbl.mem Types.dynamic_mods !cur_mod) && Types.traits_of menv.globals ann = Types.no_traits ->
            let p = if generic then (match ann_ty menv ann with TClass i -> i | _ -> p) else p in
            (* (a name for one Protocol in the whole program: two functions may ask for Source[int] and Source[str] by one name) *)
            let rec free k =
              let n = pn ^ "_" ^ x.name ^ (if k = 1 then "" else string_of_int k) in
              match Hashtbl.find_opt protocol_tvars n with Some q when q != p -> free (k + 1) | _ -> n in
            let tname = free 1 in
            Hashtbl.replace protocol_tvars tname p;
            extra := !extra @ [ { A.tname; tbound = Some ann; tloc = x.aloc } ];
            { x with annotation = Some { ann with desc = S.Name tname } }
          | _ -> x)
        | _ -> x) a.args in
    if !extra = [] then f else { f with fargs = { a with args }; type_params = f.type_params @ !extra }
  end

(* A standard module's function declared @cpp (Stdmods.externs): plain parameters, no generics,
   and a body that only says so (a docstring, `...`). Gives its facts. *)
let extern_shape loc (f : A.funcdef) (fn : func) d =
  if f.type_params <> [] || fn.generator <> None || f.is_async then error loc "a @cpp function is neither generic, a generator nor async";
  if List.exists (fun p -> p.pkind = VarArgs) fn.fsig.params || f.fargs.kwarg <> None then
    error loc "a @cpp function takes no *args or **kwargs";
  if not (List.for_all (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _ | A.Ellipsis); _ } -> true | _ -> false) f.body) then
    error loc "a @cpp function's body is `...` (its C++ is the runtime's)";
  Stdmods.cpp_info d

(* The module's functions, declared (their signatures). *)
let declare_functions menv ~const mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let f = protocol_params menv f in
        let cpp, decorators = split_cpp f.decorators in
        let claims = claims_of menv "function" decorators in
        (* mypy's errors *)
        Option.iter (fun l -> error l "@final cannot be used with non-method functions") claims.c_final;
        Option.iter (fun l -> error l "\"override\" used with a non-method") claims.c_override;
        let fsig = signature ~const ~loc:s.sloc menv f ~is_method:false in
        let fsig, generator = generator_of s.sloc f fsig in
        let fn = make_func ?fdoc:(W.docstring f.body) ?generator ?noalloc:claims.c_noalloc ?noraise:claims.c_noraise ~fmod:mod_name ~name:f.fname ~fsig ~floc:s.sloc f in
        Option.iter (fun d -> Hashtbl.replace Stdmods.externs (func_key fn) (extern_shape s.sloc f fn d)) cpp;
        Hashtbl.replace menv.globals f.fname (GFunc fn);
        Some fn
      | _ -> None) ordered

(* An Enum's methods: functions named Enum_method whose self is the member (a static or
   class method's without it). Gives them, and the class methods with their Enum (in a class
   method `cls` is the Enum). *)
let enum_functions menv ~const mod_name enum_methods =
  let class_methods = ref [] in
  let funcs = List.concat_map (fun ((en : enum_), ms) ->
      List.map (fun ((s : A.stmt), kind) ->
          let f = match s.s with A.FunctionDef f -> f | _ -> assert false in
          let self_ann = { S.desc = S.Name en.ename; loc = s.sloc } in
          let args = match (kind, f.fargs.args) with
            | "staticmethod", args -> args
            | "classmethod", _ :: rest -> rest
            | _, self :: rest -> { self with A.annotation = Some self_ann } :: rest
            | _, [] -> assert false in
          let own = match f.fname with "__str__" -> "str_" | "__repr__" -> "repr_" | n -> n in
          let f' = { f with fname = en.ename ^ "_" ^ own; fargs = { f.fargs with args }; decorators = [] } in
          if W.contains_yield f.body then error s.sloc "generator methods are not supported yet";
          if Hashtbl.mem menv.globals f'.fname then error s.sloc "%s.%s would clash with the name %s" en.ename f.fname f'.fname;
          let fsig = signature ~const ~loc:s.sloc menv f' ~is_method:false in
          let fcname = Names.join (Names.cpp en.ename) own in
          let fn = make_func ?fdoc:(W.docstring f.body) ~fcname ~fmod:mod_name ~name:f'.fname ~fsig ~floc:s.sloc f' in
          (match (kind, f.fname) with
           | _, "__str__" -> en.estr <- Some fn
           | _, "__repr__" -> en.erepr <- Some fn
           | ("staticmethod" | "classmethod"), _ -> en.estatics <- en.estatics @ [ f.fname ]
           | "property", _ -> en.eprops <- en.eprops @ [ f.fname ]
           | _ -> ());
          if kind = "classmethod" then class_methods := (fn, en) :: !class_methods;
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then en.emethods <- en.emethods @ [ (f.fname, fn) ];
          fn) ms) enum_methods in
  (funcs, !class_methods)

(* The generator functions of generator and async methods (declare_method): self first. *)
let generator_method_functions menv ~const mod_name gen_methods =
  List.map (fun (cls, (s : A.stmt), (f : A.funcdef), gname) ->
      (* of a generic class: a generic generator of the class's type parameters (Box[T]'s
         items(self) is Box_items[T](self: Box[T])) *)
      let cname = { S.desc = S.Name cls.cname; loc = s.sloc } in
      let self_ann = match cls.tparams with
        | [] -> cname
        | tps ->
          let names = List.map (fun (t : A.type_param) -> S.mk (S.Name t.tname) s.sloc) tps in
          S.mk (S.Subscript (cname, (match names with [ n ] -> n | ns -> S.mk (S.Tuple ns) s.sloc))) s.sloc in
      let bound k = List.exists (fun (d : A.expr) -> A.is_name k d) f.decorators in
      let args = match f.fargs.args with
        | args when bound "staticmethod" -> args
        | self :: rest ->
          { self with A.annotation = Some self_ann; name = (if bound "classmethod" then Hidden.class_object else self.name) } :: rest
        | [] -> error s.sloc "a method needs self" in
      let f' = { f with fname = gname; fargs = { f.fargs with args }; decorators = []; type_params = cls.tparams @ f.type_params } in
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      let saved = fctx.self_of in
      fctx.self_of <- Some cls;
      let fsig = Fun.protect ~finally:(fun () -> fctx.self_of <- saved) (fun () -> signature ~const ~loc:s.sloc menv f' ~is_method:false) in
      (* its self is a Self where the method names one *)
      let fsig = match fsig.params with
        | p :: rest when signature_names_self fsig && not (bound "staticmethod") ->
          let ty = TClass (self_class cls) in
          { fsig with params = { p with pty = ty; pvar = new_var p.pname ty } :: rest }
        | _ -> fsig in
      let fsig, generator = generator_of s.sloc f' fsig in
      let fcname = Names.join (Names.cpp cls.cname) f.fname in
      let fn = make_func ?fdoc:(W.docstring f.body) ?generator ~fcname ~fmod:mod_name ~name:gname ~fsig ~floc:s.sloc f' in
      Hashtbl.replace menv.globals gname (GFunc fn);
      fn) gen_methods

(* The overloads of the module's functions: each @overload def before its implementation (the
   last def of the name, which the module's own definitions hold), its signature read with its
   `...` defaults as defaults, and checked against the implementation's (overload_signature). *)
let declare_overloads menv ~const (body : A.stmt list) =
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname s | _ -> ()) body;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f when List.exists is_overload_dec f.decorators -> (
        if Hashtbl.find_opt menv.globals "overload" <> Some (GTyping "overload") then
          error s.sloc "@overload needs `from typing import overload`";
        let impl_stmt = Hashtbl.find last f.fname in
        (match impl_stmt.s with
         | A.FunctionDef g when List.exists is_overload_dec g.decorators ->
           error impl_stmt.sloc "the overloads of %s need an implementation: a def of it without @overload after them" f.fname
         | _ -> ());
        match Hashtbl.find_opt menv.globals f.fname with
        | Some (GFunc fn) when fn.fast != f && fn.fmod = !cur_mod ->
          if f.type_params <> [] || fn.fast.type_params <> [] then error s.sloc "generic overloads are not supported yet";
          if fn.generator <> None then error s.sloc "overloads of a generator or coroutine are not supported yet";
          if f.is_async then error s.sloc "async overloads are not supported";
          let sg = overload_signature menv ~const ~is_method:false s f fn.fsig in
          let k = func_key fn in
          Hashtbl.replace overloads k ((match Hashtbl.find_opt overloads k with Some l -> l | None -> []) @ [ (sg, s.sloc) ])
        | _ -> ())
      | _ -> ()) body
