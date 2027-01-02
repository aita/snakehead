(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): the default values of parameters, the parameters of a constructor, and what __init__ must do
   first (init_shape). *)

open Hir
open Context
open Types
module A = H1.Tree
module W = H1.Walk

let error = Syntax.Diag.error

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

(* Whether the expression being checked is a dataclass field's default (dc_field), for the
   advice of Check's error on a module variable read there. *)
let in_field_default = ref false

(* Whether the expression being checked runs where a def, class or constant statement runs
   (a parameter's or a field's default): a read of this module's own variable is then rejected,
   as before, even in a cycle where the variables are declared earlier (Check_expr.check_name). *)
let in_def_time = ref false

(* [f] runs with [in_def_time] set (a default, a field's default, a constant's value). *)
let at_def_time f =
  let saved = !in_def_time and scope = !Types.scope in
  in_def_time := true;
  Types.scope := None;   (* (no body to hold a part of the value in) *)
  Fun.protect ~finally:(fun () -> in_def_time := saved; Types.scope := scope) f

(* What a field made by default_factory takes as its default in a parameter list: a mark the
   checker replaces at each call by a new value (Check_classes.fill_factories), since a default is
   otherwise one constant expression shared by every call. *)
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
   its block (Check_tools.is_sys_exit) *)
let never_returns : (string * string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The generators whose result is written Iterable[T], each by its place, as above *)
let iterable_results : (string * string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The functions and methods whose result is a TypeIs[T], each by its place, as above: the types T is one of, and whether the body is that
   test of its first parameter and no more, so that a call is the test (Check_operators.told) *)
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
