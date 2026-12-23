(* SPDX-License-Identifier: MIT *)
(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]
(* The compiler's HIR in the terms of the HIR the Rocq proofs are about (formal/theories), and the
   verified checker and interpreter run on it: `snakehead check --formal`, `snakehead interp`.

   The Rocq HIR is a slice of the compiler's: int, bool, None, str, plain classes of those fields with
   `C | None` and their methods, module functions, if / while / try and the built-in exceptions it models. A
   function wholly inside the slice is translated, its locals numbered as the proofs number them
   (its parameters, then the other locals in the order they appear); one that uses anything
   else, or calls a function outside the slice, is left out with the reason. The translated
   functions are checked together: a function the verified checker rejects is one the
   compiler accepted that the proofs do not cover (the checker is stricter in places, e.g. a
   handler starts with no narrowing).

   For `check --formal`, a call the slice cannot express whose arguments it can is taken as an
   opaque construct (XOpaque, Syntax.v): the proofs take on trust only what the construct
   promises (what it may raise, which arguments it keeps), and check the rest of the function.
   Each function with such parts is checked twice: with their worst case (anything raised, every
   argument that may hold a reference kept), and with the compiler's own raise sets and escape
   summaries for them; the report says which held. *)

module F = Formal_hir
open Hir

exception Outside of string

let outside fmt = Printf.ksprintf (fun s -> raise (Outside s)) fmt

(* The built-in exceptions the slice models, with their bases as the proofs give them. *)
let excs =
  let rec names (c : cls) = match c.base with Some b -> b.cname :: names b | None -> [] in
  List.mapi (fun i (n, c) -> (n, F.XB i, names c)) Semantic.Exceptions.classes

let rec bases (c : cls) = match c.base with Some b -> b.cname :: bases b | None -> []

let exc_of (c : cls) =
  match List.find_opt (fun (n, _, _) -> n = c.cname) excs with
  | Some (_, x, bs) when c.cbuiltin && bases c = bs -> x
  | _ -> outside "the exception class %s" c.cname

(* A class of the compiler's raise set, if the slice has it (the others, RecursionError and so
   on, the slice never raises: leaving them out of a claim only makes the check stricter). *)
let exc_opt (c : cls) = match exc_of c with x -> Some x | exception Outside _ -> None

let index_of eq x l =
  let rec go i = function [] -> None | y :: r -> if eq x y then Some i else go (i + 1) r in
  go 0 l

let own_method (c : cls) name = List.find_opt (fun (m : meth) -> m.mname = name) c.methods

(* The __init__ of a subclass that inherits its base's (and declares no field): one made as
   `def __init__(self, <the base's parameters>): super().__init__(<them>)`, the same for every
   use (the units are compared physically) *)
let inherited_inits : (cls * meth) list ref = ref []

let inherited_init (c : cls) =
  match List.assq_opt c !inherited_inits with
  | Some m -> Some m
  | None -> (
    match c.base, Hir.init_source c with
    | Some b, `Own bm when own_method c "__init__" = None && c.fields = [] && not c.dataclass && not b.dataclass ->
      let args = List.map (fun (p : param) -> Hir.mk (Local p.pvar) p.pty bm.mloc) bm.msig.params in
      let call = { s = BaseInit (bm, args, List.init (List.length args) Fun.id); id = -1; sloc = bm.mloc } in
      let m = { bm with mcls = c; mbody = [ call ]; moverrides = []; mvirtual = false } in
      inherited_inits := (c, m) :: !inherited_inits;
      Some m
    | _ -> None)

(* A class's __init__: its own, or one inheriting its base's *)
let init_of (c : cls) = match own_method c "__init__" with Some m -> Some m | None -> inherited_init c

(* The classes inside the slice: plain classes (no base or subclass, not generic, not a host's,
   not a NamedTuple or a TypedDict) that are either a dataclass whose fields its generated
   __init__ sets, in order (with no __post_init__), or a class with its own __init__ that no
   field may be read before it sets (the compiler's Unset). Their methods are functions taking
   the object first; an __init__ is a function that makes the object (see [init]). *)
let class_fits (c : cls) =
  (* (physical comparisons only: a class's records are cyclic) *)
  c.ckind = CKPlain && c.tparams = [] && c.targs = []
  && Option.is_none c.chost
  (* a class hierarchy: plain classes with their own __init__ (a dataclass's fields are not in
     the order of the base's then its own) *)
  && ((Option.is_none c.base && c.subclasses = []) || not c.dataclass)
  && (match c.base with Some b -> (not b.cbuiltin) && Option.is_none b.chost | None -> true)
  && (not c.cbuiltin) && (not c.value)
  && (if c.dataclass then
        own_method c "__init__" = None && own_method c "__post_init__" = None
        && List.length c.fields = List.length c.dfields && List.for_all2 ( == ) c.fields c.dfields
        && List.for_all (fun (f : field) -> f.fopts.finit && f.fdefault = None) c.fields
      else
        (* or a class of no fields and no __init__ in its chain: object.__init__, made with no
           arguments *)
        let rec bare (c : cls) = c.fields = [] && own_method c "__init__" = None && (match c.base with Some b -> bare b | None -> true) in
        (init_of c <> None || bare c) && c.maybe_unset = [] && not c.init_skipped)

(* What the slice translates into a function of the Rocq HIR: a module function, a method (the
   object its first parameter), or a class's own __init__ as the function that makes the
   object. *)
type unit_ = UFunc of func | UMeth of meth | UInit of meth | UVal of fv

(* A function value, defunctionalised: a closure (a nested def or a lambda, with the outer
   locals it captures) or a module function as a value. Each kind is a class of the Rocq HIR
   (after the program's classes) whose fields are the captured values, and a call of a value a
   virtual call (Virt) over the kinds of its Callable type, each to the kind's function taking
   the object first (UVal). *)
and fv = FClo of func | FRef of func

(* The program's function values, each with its Callable type (program_units finds them) *)
let fv_list : (fv * ty) list ref = ref []

let same_fv a b = match a, b with FClo f, FClo g | FRef f, FRef g -> f == g | (FClo _ | FRef _), (FClo _ | FRef _) -> false

(* The combinations of constrained generic functions the slice takes (Hir.func.mono): each copy,
   with its generic function and its types *)
let mono_copies : (func * (func * ty list)) list ref = ref []

(* Each combination the slice makes itself: the copy, and its type parameters' types *)
let mono_binding : (func * (string * ty) list) list ref = ref []

(* A type the constraint names (T: (int, str)): the slice's own scalar types only *)
let constraint_ty (e : Syntax.Ast.expr) =
  match[@warning "-4"] e.desc with
  | Name "int" -> Some TInt | Name "str" -> Some TStr | Name "float" -> Some TFloat | Name "bool" -> Some TBool
  | _ -> None

(* A constrained generic function every type parameter of which is constrained: its copies are
   functions of concrete types, one per combination; the checker's own (Check.monomorphise), or,
   where the checker checked the body once with the constraints, copies the slice makes, each
   translated with the type parameters read as the combination's types (tsubst) *)
let made : (func * (ty list * func) list) list ref = ref []

(* No type parameter of [f] constrained to a list of types (T: (int, str)): unbounded ones, or
   bounded (N: int) *)
let not_constrained (f : func) =
  List.for_all (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Tuple _; _ } -> false | _ -> true) f.fast.type_params

(* The instantiations of generic functions of unbounded type parameters the program makes:
   each function with its concrete type arguments (program_units finds them) *)
let insts : (func * ty list) list ref = ref []
let insts_found = ref false

let rec mono_of (f : func) =
  match List.assq_opt f !made with
  | Some ms -> Some ms
  | None ->
    let r = mono_new f in
    Option.iter (fun ms -> made := (f, ms) :: !made) r;
    r

and mono_new (f : func) =
  match f.mono with
  | (_, g) :: _ when g.fast.type_params = [] -> Some f.mono
  | _ :: _ -> None
  | [] ->
    let cs = List.map (fun (p : Syntax.Ast.type_param) ->
        match[@warning "-4"] p.tbound with
        | Some { desc = Tuple es; _ } ->
          let ts = List.filter_map constraint_ty es in
          if List.length ts = List.length es then Some (p.tname, ts) else None
        | _ -> None) f.fast.type_params in
    if f.fast.type_params <> [] && not_constrained f then
      (* type parameters any type (or any of a bound's) may fill: a copy per instantiation the
         program makes (as C++ instantiates the template), each a function of concrete types *)
      match List.filter_map (fun (h, tys) -> if h == f then Some tys else None) !insts with
      | [] -> None
      | tyss ->
        Some (List.map (fun tys ->
            let binding = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) f.fast.type_params tys in
            let g = { f with name = f.name } in
            mono_binding := (g, binding) :: !mono_binding;
            (tys, g)) tyss)
    else if f.fast.type_params = [] || List.mem None cs then None
    else
      let rec combos = function
        | [] -> [ [] ]
        | (n, ts) :: rest -> List.concat_map (fun t -> List.map (fun c -> (n, t) :: c) (combos rest)) ts in
      Some (List.map (fun binding ->
          let g = { f with name = f.name } in
          mono_binding := (g, binding) :: !mono_binding;
          (List.map snd binding, g)) (combos (List.filter_map Fun.id cs)))

(* The copy of [f] for type arguments [tys], of those program_units made *)
let mono_copy (f : func) (tys : ty list) =
  List.find_map (fun (g, (f', k)) ->
      if f' == f && List.length k = List.length tys && List.for_all2 equal_ty k tys then Some g else None) !mono_copies

(* A combination's generic function, whose summaries (raise set, escapes) cover every
   combination (the lowering gives them to its copies) *)
let base_func (g : func) = match List.assq_opt g !mono_copies with Some (f, _) -> f | None -> g

(* An instance of a generic class (Box[int]) the program makes, as a class of its own: a copy
   of the generic class with the instance's types for its type parameters, as C++ instantiates
   the template. Each copy, with its generic class and its types *)
let class_copies : (cls * (cls * ty list)) list ref = ref []

(* Each copy of a method (of such an instance, or of a generic method: its own type arguments
   after its class's), with the method it is of and those types; and the type parameters its
   body is read with *)
let meth_copies : (meth * (meth * ty list)) list ref = ref []
let meth_binding : (meth * (string * ty) list) list ref = ref []

let base_meth (m : meth) = match List.assq_opt m !meth_copies with Some (b, _) -> b | None -> m
let base_cls (c : cls) = match List.assq_opt c !class_copies with Some (g, _) -> g | None -> generic_of c

let same_tys a b = List.length a = List.length b && List.for_all2 equal_ty a b

let own_tparams (m : meth) = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) m.mast.type_params

(* [m] with the types [binding] gives its class's and its own type parameters, as a method of
   [c]: the checker's combination of them (Hir.meth.mmono), or its body read with them *)
let copy_meth (c : cls) (m : meth) (binding : (string * ty) list) : meth =
  let tys = List.map snd binding in
  match List.find_opt (fun (m', (b, k)) -> b == m && m'.mcls == c && same_tys k tys) !meth_copies with
  | Some (m', _) -> m'
  | None ->
    let m' = match List.find_opt (fun (k, _) -> same_tys k tys) m.mmono with
      | Some (_, g) -> { m with mcls = c; msig = g.msig; mbody = g.mbody; mmono = [] }
      | None -> { m with mcls = c } in
    meth_copies := (m', (m, tys)) :: !meth_copies;
    meth_binding := (m', binding) :: !meth_binding;
    m'

let class_copy (g : cls) tys = List.find_map (fun (c, (g', k)) -> if g' == g && same_tys k tys then Some c else None) !class_copies

(* The name the source gives a unit (Infer's qual) *)
let unit_qual = function
  | UFunc f -> f.name
  | UMeth m -> m.mcls.cname ^ "." ^ m.mname
  | UInit m -> m.mcls.cname ^ ".__init__"
  | UVal (FClo f) -> f.name ^ " (value)"
  | UVal (FRef f) -> f.name ^ " (value)"

(* How reports name a unit: a combination's with its types (add[int]) *)
let class_text (c : cls) =
  match List.assq_opt c !class_copies with
  | Some (_, tys) -> c.cname ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]"
  | None -> c.cname

let unit_name u =
  match u with
  | UMeth m ->
    let own = match List.assq_opt m !meth_copies with
      | Some (b, tys) when own_tparams b <> [] ->
        let n = List.length tys - List.length (own_tparams b) in
        "[" ^ String.concat ", " (List.map ty_name (List.filteri (fun i _ -> i >= n) tys)) ^ "]"
      | _ -> "" in
    class_text m.mcls ^ "." ^ m.mname ^ own
  | UInit m -> class_text m.mcls ^ ".__init__"
  | UFunc g -> (
    match List.assq_opt g !mono_copies with
    | Some (_, tys) -> unit_qual u ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]"
    | None -> unit_qual u)
  | UVal _ -> unit_qual u

let same_unit a b =
  match (a, b) with
  | UFunc f, UFunc g -> f == g
  | UMeth m, UMeth n | UInit m, UInit n -> m == n
  | UVal a, UVal b -> same_fv a b
  | (UFunc _ | UMeth _ | UInit _ | UVal _), (UFunc _ | UMeth _ | UInit _ | UVal _) -> false

(* run: translating for the interpreter, which also takes what the proofs do not cover yet;
   globals: each module variable's number, by its module and name. *)
(* opq: what a construct outside the slice becomes: 0 none (the function is left out), 1 an
   opaque one with the worst case (any exception, every argument escaping), 2 an opaque one with
   the compiler's own raise set and escape summary for it (XOpaque, Syntax.v), 3 (inference's,
   which compares types only) as 1, with an exception object a value of an abstract type (see
   [exc_object]): a handler that binds one, and a raise of one, are then inside *)
type env = { classes : cls list; funcs : unit_ list; run : bool; globals : (string * string, int) Hashtbl.t; opq : int }

(* What only the interpreter takes: outside the slice the proofs cover. *)
let only_run env what = if not env.run then outside "%s (the interpreter's only, not yet in the proofs)" what

let global env (v : var) =
  only_run env "a module variable";
  let key = (Option.get v.vglobal, v.vname) in
  match Hashtbl.find_opt env.globals key with
  | Some g -> g
  | None ->
    let g = Hashtbl.length env.globals in
    Hashtbl.add env.globals key g;
    g

let unit_index env u = index_of same_unit u env.funcs

(* An object's fields: its base class's, then its own (as the C++ struct derives), so that a
   field is at the same place in an object of every class below the one declaring it *)
let rec layout (c : cls) = (match c.base with Some b -> layout b | None -> []) @ c.fields

(* A class and the classes below it, in preorder: the classes an object of its type may have *)
let rec subtree (c : cls) = c :: List.concat_map subtree c.subclasses

(* The constrained type parameters of the combination being translated, each with its type *)
let tsubst : (string * Hir.ty) list ref = ref []

(* A HIR type with the combination's types for its type parameters *)
let sub_ty (t : ty) =
  let rec go t = match[@warning "-4"] t with TVar n when List.mem_assoc n !tsubst -> List.assoc n !tsubst | t -> Semantic.Types.map_ty go t in
  go t

(* The class of the slice a HIR class stands for: an instance of a generic class's (Box[int],
   Box[T] where T is read as a type, Box in its own methods) is its copy *)
let norm_cls (c : cls) : cls =
  let tys = match c.origin with
    | Some _ -> List.map sub_ty c.targs
    | None -> List.map (fun (p : Syntax.Ast.type_param) -> sub_ty (TVar p.tname)) c.tparams in
  if tys = [] then c else Option.value (class_copy (generic_of c) tys) ~default:c

(* The class a member is read of: where that is a generic class, the instance [o] is of *)
let recv_cls (o : expr) (c : cls) =
  if (generic_of c).tparams = [] then c
  else match[@warning "-4"] sub_ty o.ty with
    | TClass d when generic_of d == generic_of c -> norm_cls d
    | _ -> norm_cls c

(* The class C(...) makes *)
let made_cls (x : expr) (c : cls) = recv_cls x c

(* The method a call names: a generic class's, or a generic method's, is a copy *)
let norm_meth (m : meth) (tys : ty list) (args : expr list) : meth =
  let g = generic_of m.mcls in
  if g.tparams = [] && tys = [] then m
  else
    let tys = List.map sub_ty tys in
    let c = match args with o :: _ -> recv_cls o m.mcls | [] -> norm_cls m.mcls in
    let ctys = match List.assq_opt c !class_copies with Some (_, k) -> k | None -> [] in
    match List.find_opt (fun ((m' : meth), (_, k)) -> m'.mcls == c && m'.mname = m.mname && same_tys k (ctys @ tys)) !meth_copies with
    | Some (m', _) -> m'
    | None -> m

let cls_index env (c : cls) =
  let c = norm_cls c in
  match index_of ( == ) c env.classes with Some i -> i | None -> outside "the class %s" c.cname

(* Type parameters, and Protocols, by name: one number each, and the type it stands for *)
let tvar_names : (string, int * ty) Hashtbl.t = Hashtbl.create 8

let tvar_index n (t : ty) =
  match Hashtbl.find_opt tvar_names n with
  | Some (i, _) -> i
  | None ->
    let i = Hashtbl.length tvar_names in
    Hashtbl.add tvar_names n (i, t);
    i

(* The bounded or constrained type parameters of the unit being sliced (def f[N: int], or its
   class's): used as their bound, so not abstract *)
let bounded : string list ref = ref []

let tvar_ty i = Hashtbl.fold (fun _ (j, t) acc -> if i = j then Some t else acc) tvar_names None

(* A Protocol, or the wrapper the compiler makes for one (P_of[T]): its values are of any class
   that conforms *)
let protocol_class (c : cls) =
  match c.ckind with
  | CKProtocol -> Some c
  | CKErased p -> Some p
  | CKPlain | CKNamedTuple | CKTypedDict _ -> None

(* The kinds of a union member's values (Typing.tkinds): a union is taken when a run-time test
   tells its members apart, as the compiler's tag does. *)
let member_kinds (t : ty) : F.kind list =
  match[@warning "-4"] t with
  | TInt -> [ F.VKInt ]
  | TBool -> [ F.VKBool ]
  | TNone -> [ F.VKNone ]
  | TStr -> [ F.VKStr ]
  | TFloat -> [ F.VKFloat ]
  | TTuple _ -> [ F.VKTuple ]
  | TClass _ | TList _ -> [ F.VKRef ]
  | TOptional (TClass _) -> [ F.VKNone; F.VKRef ]
  | t -> outside "a union member of type %s" (ty_name t)

(* A function value's allocation site: none of the compiler's (not a frame object) *)
let init_site_fv = -1

(* A local shared with a closure (nonlocal): a cell, an object of a class of one field after
   the program's and the function values' classes, made where its function starts (a parameter's
   with its value) and read and set through; the closure's object holds the cell. *)
let cell_list : var list ref = ref []
let cell_owner : (int * string) list ref = ref []

let cell_index env (v : var) =
  let i = match index_of (fun (a : var) (b : var) -> a.vid = b.vid) v !cell_list with
    | Some i -> i
    | None -> cell_list := !cell_list @ [ v ]; List.length !cell_list - 1 in
  List.length env.classes + List.length !fv_list + i

(* An exception object of a built-in class, a traceback, or one of them or None: one abstract
   type for them all, so that one passes where a base class's is taken *)
let rec exc_object (t : ty) =
  match[@warning "-4"] t with
  | TClass c -> c.cbuiltin && subclass c Semantic.Exceptions.base_exc
  | TTraceback -> true
  | TOptional t -> exc_object t
  | _ -> false

(* The kinds of function value of type [t], as class numbers: none (a type no value of the
   program has) or one whose captured values are outside the slice makes it outside too. *)
let rec fv_kinds env (t : ty) : int list =
  let ks = List.filter_map (fun (i, (k, t')) -> if equal_ty t t' then Some (i, k) else None)
      (List.mapi (fun i x -> (i, x)) !fv_list) in
  if ks = [] then outside "a function type no function value of the program has (%s)" (ty_name t);
  List.iter (fun (_, k) -> ignore (fv_fields env k)) ks;
  List.map (fun (i, _) -> List.length env.classes + i) ks

(* A kind's fields: its captured values' types *)
and fv_fields env (k : fv) : F.ty list =
  match k with
  | FRef _ -> []
  | FClo f ->
    if f.captures_self <> None then outside "a closure that reads self";
    if List.exists (fun (v : var) -> v.vglobal <> None) f.captures then outside "a closure capturing a module variable";
    List.map (fun (v : var) -> match[@warning "-4"] v.vty with
        | TFunc _ -> outside "a closure capturing a function value"
        | _ when v.boxed -> F.TClass (cell_index env v)
        | t -> ty env t) f.captures

and ty env (t : ty) : F.ty =
  match t with
  | t when env.opq = 3 && exc_object t -> F.TParam (tvar_index "exception object" (TClass Semantic.Exceptions.base_exc))
  | TInt -> F.TInt
  | TBool -> F.TBool
  | TNone -> F.TNone
  | TStr -> F.TStr
  | TClass c when protocol_class c <> None ->
    let p = Option.get (protocol_class c) in
    F.TParam (tvar_index ("Protocol " ^ p.cname) (TClass p))
  | TClass c when c.subclasses = [] -> F.TClass (cls_index env c)
  (* a class with subclasses: an object of any of them *)
  | TClass c -> F.TUnion (List.map (fun d -> F.TClass (cls_index env d)) (subtree c))
  | TOptional (TClass c) when c.subclasses = [] -> F.TOptional (cls_index env c)
  (* an object of one of the classes below it, or None *)
  | TOptional (TClass c) -> F.TUnion (List.map (fun d -> F.TClass (cls_index env d)) (subtree c) @ [ F.TNone ])
  | TFloat -> F.TFloat
  | TList t -> F.TList (ty env t)
  (* a dict of int or str keys: equal as CPython's are, without __eq__ or __hash__ *)
  | TDict (((TInt | TStr) as k), v) -> F.TDict (ty env k, ty env v)
  | TDict _ -> outside "a dict whose keys are not ints or strs"
  | TTuple ts -> F.TTuple (List.map (ty env) ts)
  | TTupleOf _ -> outside "a tuple[T, ...] type"
  | ( TBytes
    | TByteArray
    | TOptional _
    | TIter _
    | TGen _
    | TCoro _
    | TJob _
    | TExecutor
    | TDictView _
    | TSet _
    | TFrozenSet _
    | TExcType
    | TTraceback
    | TEnum _
    | TFixed _
    | TType _
    | TLiteral _ ) as t -> outside "the type %s" (ty_name t)
  (* a function value: an object of one of the kinds of that type (fv_kinds) *)
  | TFunc (ps, r) -> (
    match fv_kinds env (TFunc (List.map sub_ty ps, sub_ty r)) with
    | [ k ] -> F.TClass k
    | ks -> F.TUnion (List.map (fun k -> F.TClass k) ks))
  | TAny -> F.TAny
  (* a type parameter (a generic function's, or a Protocol parameter's): any value, used only as
     itself; a call of the function stays an opaque part *)
  | TVar n when List.mem_assoc n !tsubst -> ty env (List.assoc n !tsubst)
  | TVar n -> (
    (* a Protocol parameter's (def f(s: Shape) is a template of Shape_s): the Protocol's *)
    match Hashtbl.find_opt protocol_tvars n with
    | Some p -> F.TParam (tvar_index ("Protocol " ^ p.cname) (TClass p))
    | None ->
      if List.mem n !bounded then outside "a bounded or constrained type parameter";
      F.TParam (tvar_index n t))
  | TUnion ts ->
    let ks = List.concat_map member_kinds ts in
    if List.length (List.sort_uniq compare ks) <> List.length ks then
      outside "a union whose members a run-time test cannot tell apart";
    (* isinstance(True, int) holds in Python, the tag test does not: kept out *)
    if List.mem TInt ts && List.mem TBool ts then outside "a union of int and bool";
    F.TUnion (List.map (ty env) ts)

let field_index env (c : cls) (f : field) =
  ignore (cls_index env c);
  let c = norm_cls c in
  match index_of (fun (a : field) (b : field) -> a == b || (List.mem_assq c !class_copies && a.fname = b.fname)) f (layout c) with Some i -> i | None -> outside "the field %s" f.fname

let builtin_name (b : bkind) =
  match b with
  | Print _ -> "print with sep, end or file"
  | Len -> "len"
  | Append -> "append"
  | StrOf | ReprOf -> "str"
  | Abs -> "abs"
  | AssertFail -> "assert"
  | Runtime -> "a runtime function"
  | ParseInt
  | ParseIntBase
  | FloatToInt
  | RandomRandom
  | RandomSeed
  | ThirdPartyNotices
  | DictView _
  | Contains _
  | DictLit
  | DictMerge
  | SetLit
  | DictSet
  | DelItem
  | Sorted
  | Ord
  | Chr
  | ParseFloat
  | StrSlice
  | EnumName
  | EnumValue
  | EnumOf _
  | EnumNamed _
  | EnumAll _
  | StoreFixed _
  | WrapFixed _
  | GenOp _
  | Round
  | RoundDigits _
  | DivMod _
  | PowMod
  | Hash _
  | IterOp _
  | FrozenSetOf
  | RangeLast
  | AnyBox
  | AnyIs _
  | AnyGet _
  | Narrow _
  | JobSubmit
  | JobOp _
  | ExecutorNew
  | Reflect _ -> "another built-in"
  | Dyn _ | DynTo _ -> "an operation of dynamic code"

(* One function's locals: vid -> number; and in a method or an __init__, the local that holds
   the object (`self`), once it may be read. *)
type locals = {
  tbl : (int, int) Hashtbl.t;
  mutable tys : ty list;  (* reversed *)
  mutable self : int option;
  init : bool;  (* an __init__: its `return` returns the object *)
  mutable names : (int * string) list;  (* the program's locals: their index and name *)
  mutable ftys : (int * F.ty) list;  (* locals of a type the HIR has none for (a cell's) *)
  mutable cells : (int * int) list;  (* a local shared with a closure: its vid, the local holding its cell *)
  mutable pro : F.stmt list;  (* made first: the cells of the function's own shared locals *)
}

(* The unit being translated (whose shared locals' cells it makes) *)
let cur_unit = ref ""

(* The last function translated: its locals' names (inference reads them) *)
let last_names : (int * string) list ref = ref []

(* A new local of type t (not one of the HIR's: `self`). *)
let fresh_local ls t =
  let i = List.length ls.tys in
  ls.tys <- t :: ls.tys;
  i

let fresh_flocal ls (ft : F.ty) =
  let i = fresh_local ls TNone in
  ls.ftys <- (i, ft) :: ls.ftys;
  i

let rec plain_local env (ls : locals) (v : var) =
  match Hashtbl.find_opt ls.tbl v.vid with
  | Some i -> i
  | None ->
    ignore (ty env v.vty);
    let i = fresh_local ls v.vty in
    Hashtbl.add ls.tbl v.vid i;
    ls.names <- (i, v.vname) :: ls.names;
    i

and cell_local env (ls : locals) (v : var) =
  match List.assoc_opt v.vid ls.cells with
  | Some c -> c
  | None ->
    if v.vglobal <> None then outside "the module variable %s" v.vname;
    let k = cell_index env v in
    let init = match Hashtbl.find_opt ls.tbl v.vid with
      | Some p -> F.Local p
      | None -> (
        match[@warning "-4"] sub_ty v.vty with
        | TInt -> F.Int Big_int_Z.zero_big_int
        | TBool -> F.Bool false
        | TStr -> F.Str []
        | TNone -> F.None_
        | t -> ignore (ty env t); outside "a local of type %s shared with a closure" (ty_name t)) in
    let c = fresh_flocal ls (F.TClass k) in
    ls.cells <- (v.vid, c) :: ls.cells;
    if not (List.mem_assoc v.vid !cell_owner) then cell_owner := (v.vid, !cur_unit) :: !cell_owner;
    ls.pro <- ls.pro @ [ F.Assign (c, F.Call (F.Ctor (k, init_site_fv), [ init ])) ];
    c

let local env (ls : locals) (v : var) =
  if v.vglobal <> None then outside "the module variable %s" v.vname;
  if v.boxed then outside "the local %s shared with a closure" v.vname;
  match Hashtbl.find_opt ls.tbl v.vid with
  | Some i -> i
  | None ->
    ignore (ty env v.vty);
    let i = fresh_local ls v.vty in
    Hashtbl.add ls.tbl v.vid i;
    ls.names <- (i, v.vname) :: ls.names;
    i

let binop (op : Syntax.Ast.binop) : F.binop =
  match op with
  | Add -> F.Add
  | Sub -> F.Sub
  | Mult -> F.Mult
  | FloorDiv -> F.FloorDiv
  | Mod -> F.Mod
  | Pow -> F.Pow
  | LShift -> F.LShift
  | RShift -> F.RShift
  | BitAnd -> F.BitAnd
  | BitOr -> F.BitOr
  | BitXor -> F.BitXor
  | Syntax.Ast.MatMult
  | Syntax.Ast.Div -> outside "an operator outside the slice"

let cmpop (op : Syntax.Ast.cmpop) : F.cmpop =
  match op with
  | Eq -> F.Eq0  (* (the extraction renames Eq, Lt, Gt: they are also Stdlib's comparison) *)
  | NotEq -> F.NotEq
  | Lt -> F.Lt0
  | LtE -> F.LtE
  | Gt -> F.Gt0
  | GtE -> F.GtE
  | Syntax.Ast.Is
  | Syntax.Ast.IsNot
  | Syntax.Ast.In
  | Syntax.Ast.NotIn -> outside "a comparison outside the slice"

(* A str's code points (the HIR keeps its UTF-8). *)
let code_points (s : string) : int list =
  (* the lexer's generalized UTF-8: a lone surrogate (\udc80) is its own three bytes, kept *)
  let n = String.length s in
  let b k = Char.code s.[k] in
  let rec go i acc =
    if i >= n then List.rev acc
    else
      let c = b i in
      let len = if c < 0x80 then 1 else if c < 0xE0 then 2 else if c < 0xF0 then 3 else 4 in
      if i + len > n || (len > 1 && c < 0xC0) then go (i + 1) (0xFFFD :: acc)
      else
        let v = match len with
          | 1 -> c
          | 2 -> ((c land 0x1F) lsl 6) lor (b (i + 1) land 0x3F)
          | 3 -> ((c land 0x0F) lsl 12) lor ((b (i + 1) land 0x3F) lsl 6) lor (b (i + 2) land 0x3F)
          | _ -> ((c land 0x07) lsl 18) lor ((b (i + 1) land 0x3F) lsl 12) lor ((b (i + 2) land 0x3F) lsl 6) lor (b (i + 3) land 0x3F) in
        go (i + len) (v :: acc) in
  go 0 []

let utf_8 (cps : int list) : string =
  (* generalized UTF-8: a surrogate as three bytes, as the lexer writes it *)
  let b = Buffer.create 16 in
  let add c = Buffer.add_char b (Char.chr c) in
  List.iter (fun c ->
      if c < 0x80 then add c
      else if c < 0x800 then (add (0xC0 lor (c lsr 6)); add (0x80 lor (c land 0x3F)))
      else if c < 0x10000 then (add (0xE0 lor (c lsr 12)); add (0x80 lor ((c lsr 6) land 0x3F)); add (0x80 lor (c land 0x3F)))
      else (add (0xF0 lor (c lsr 18)); add (0x80 lor ((c lsr 12) land 0x3F)); add (0x80 lor ((c lsr 6) land 0x3F)); add (0x80 lor (c land 0x3F)))) cps;
  Buffer.contents b

(* What print and an f-string take here: their text is str()'s. *)
let printable (t : ty) = match t with TInt | TBool | TNone | TStr -> true | (TFloat | TBytes | TByteArray | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _) -> false

(* The arguments of a call: the slice evaluates them in parameter order. *)
let in_order order = order = List.init (List.length order) Fun.id

(* The compiler's raise set of a construct the slice takes as opaque: BaseException where it has
   a class the slice does not model (RecursionError and KeyboardInterrupt the slice never
   raises, as for a function's claim). *)
(* An expression over exception objects only: one's attribute, `is None` of one, a new one *)
let of_exception (x : expr) =
  exc_object x.ty
  || (match[@warning "-4"] x.e with IsNone (y, _) | NotNone (y, _) | Truth y -> exc_object y.ty | _ -> false)

let opaque_raises (x : expr) =
  let cs = Semantic.Effects.claimed_raises (Semantic.Effects.expr_raises x) in
  match List.map exc_of cs with
  | xs -> List.sort_uniq compare xs
  | exception Outside _ -> [ exc_of Semantic.Exceptions.base_exc ]

let rec expr env ls (x : expr) : F.expr =
  match expr_in env ls x with
  | ( F.Int _
    | F.Bool _
    | F.None_
    | F.Local _
    | F.Arith _
    | F.Neg _
    | F.Not _
    | F.Compare _
    | F.And _
    | F.Or _
    | F.IfExp _
    | F.Call _
    | F.Field _
    | F.IsNone _
    | F.NotNone _
    | F.Str _
    | F.Concat _
    | F.StrCompare _
    | F.Len _
    | F.Format _
    | F.ListLit _
    | F.Index _
    | F.Append _
    | F.Global _
    | F.X _ ) as e -> e
  | exception (Outside _ as out) when env.opq > 0 -> (
    match opaque env ls x with Some e -> e | None -> raise out)

(* A call outside the slice, its arguments inside: an opaque construct over them (evaluated in
   their order first, then anything the call may do; Syntax.v's XOpaque). Not an object made
   at a frame site: the escape proof takes an opaque construct as giving back no frame
   object. *)
and opaque env ls (x : expr) : F.expr option =
  let call = match[@warning "-4"] x.e with
    | Call (((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Builtin _) as c), args, order) -> Some (Some c, args, order)
    | Call ((Ctor (_, site) as c), args, order) when not (Semantic.Escape.is_frame site) -> Some (Some c, args, order)
    | Operator (_, _, m, a, b) -> Some (Some (Method m), [ a; b ], [ 0; 1 ])
    (* float arithmetic and comparisons (the slice takes float literals only): no callee, their
       operands numbers *)
    | Arith (_, a, b) | Compare (_, a, b) when List.for_all (fun (y : expr) -> y.ty = TInt || y.ty = TFloat || y.ty = TBool) [ a; b ]
                                               && (a.ty = TFloat || b.ty = TFloat || x.ty = TFloat) ->
      Some (None, [ a; b ], [ 0; 1 ])
    | Neg a when a.ty = TFloat -> Some (None, [ a ], [ 0 ])
    | ToFloat a when a.ty = TInt || a.ty = TBool -> Some (None, [ a ], [ 0 ])
    | Int _
    | Float _
    | Bool _
    | Str _
    | None_
    | Local _
    | Const _
    | Self
    | Field _
    | Call _
    | Arith _
    | Neg _
    | Not _
    | Compare _
    | Chain _
    | And _
    | Or _
    | IfExp _
    | Index _
    | ListLit _
    | TupleLit _
    | Pack _
    | Format _
    | ToFloat _
    | Widen _
    | ToUnion _
    | WidenUnion _
    | UnionCast _
    | UnionGet _
    | IsInstance _
    | InstanceOf _
    | NarrowedAs _
    | TypeOf _
    | TypeRef _
    | Closure _
    | FuncRef _
    | GenericRef _
    | BoundMethod _
    | NotNone _
    | HasField _
    | CallValue _
    | Truth _
    | IsNone _
    | EnumMember _
    | Comp _
    | Bytes _ | BigInt _ -> None in
  match call with
  (* inference: reading or making an exception object, or a test of one, is of its type *)
  | None when env.opq = 3 && of_exception x ->
    (match ty env x.ty with
     | t -> Some (F.X (F.XOpaque (t, [], [ exc_of Semantic.Exceptions.base_exc ], []), []))
     | exception Outside _ -> None)
  | None -> None
  | Some (c, args, order) -> (
    try
      let t = ty env x.ty in
      let n = List.length args in
      let perm = order @ List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
      let hoisted = List.map (fun i -> let a = List.nth args i in (i, expr env ls a, ty env a.ty)) perm in
      (* an argument of a type with no references cannot be an object of the frame: lent *)
      let plain i = match (List.nth args i).ty with TInt | TBool | TNone | TStr | TFloat -> true | (TBytes | TByteArray | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _) -> false in
      let rs, bs = if env.opq = 1 || env.opq = 3 then ([ exc_of Semantic.Exceptions.base_exc ], List.map (fun (i, _, _) -> plain i) hoisted)
        else (opaque_raises x, List.map (fun (i, _, _) -> plain i || (match c with Some c -> not (Semantic.Escape.arg_escapes c i) | None -> false)) hoisted) in
      Some (F.X (F.XOpaque (t, List.map (fun (_, _, t) -> t) hoisted, rs, bs), List.map (fun (_, e, _) -> e) hoisted))
    with Outside _ -> None)

and expr_in env ls (x : expr) : F.expr =
  match[@warning "-4"] x.e with
  | Int n -> F.Int (Big_int_Z.big_int_of_int64 n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Bool b -> F.Bool b
  | None_ -> F.None_
  | Local v when v.vglobal <> None -> F.Global (global env v)
  | Local v when v.boxed && v.vglobal = None -> F.Field (F.Local (cell_local env ls v), cell_index env v, 0)
  | Local v -> F.Local (local env ls v)
  | Field (o, c, f) -> let c = recv_cls o c in F.Field (expr env ls o, cls_index env c, field_index env c f)
  | Call (Func f, args, order) -> call env ls (UFunc f) args order
  (* a constrained generic function's call: its combination's copy, a function of those types *)
  | Call (Generic (f, tys), args, order) when mono_copy f tys <> None -> call env ls (UFunc (Option.get (mono_copy f tys))) args order
  | Call (Method m, args, order) when m.moverrides = [] && not m.mvirtual -> call env ls (UMeth (norm_meth m [] args)) args order
  | Call (GenericMethod (m, tys), args, order) when m.moverrides = [] && not m.mvirtual && not (norm_meth m tys args == m) ->
    call env ls (UMeth (norm_meth m tys args)) args order
  (* a virtual call: the method of the receiver's class, of each class its type may hold *)
  | Call (Method m, (({ ty = TClass rc; _ } :: _) as args), order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    let rec resolve (d : cls) =
      match own_method d m.mname with
      | Some md -> md
      | None -> (match d.base with Some b -> resolve b | None -> outside "a virtual call with no method for %s" d.cname) in
    let tbl = List.map (fun d ->
        match unit_index env (UMeth (resolve d)) with
        | Some i -> (cls_index env d, i)
        | None -> outside "a virtual call of a method outside the slice") (subtree rc) in
    F.Call (F.Virt (tbl, ty env x.ty), List.map (expr env ls) args)
  (* super().m(...): the base class's method itself, never virtual *)
  | Call (Super m, args, order) when m.mname <> "__init__" -> call env ls (UMeth m) args order
  | Call (Ctor (c, _), args, order) when init_of (made_cls x c) <> None ->
    let c = made_cls x c in
    ignore (cls_index env c);
    call env ls (UInit (Option.get (init_of c))) args order
  | Call (Ctor (c, site), args, order) ->
    let c = made_cls x c in
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Call (F.Ctor (cls_index env c, site), List.map (expr env ls) args)
  | Self -> (match ls.self with Some i -> F.Local i | None -> outside "self before its fields are set")
  | Arith (op, a, b) when x.ty = TInt -> F.Arith (binop op, expr env ls a, expr env ls b)
  | Neg a when x.ty = TInt -> F.Neg (expr env ls a)
  | Not a -> F.Not (expr env ls a)
  (* `a == b` of a class with its own __eq__ (no subclass, so no reflected __eq__ comes first):
     a.__eq__(b); `!=` its negation, as object.__ne__ (where the class has no __ne__) *)
  | Compare (((Eq | NotEq) as op), ({ ty = TClass c; _ } as a), b)
    when c.subclasses = [] && own_method (norm_cls c) "__eq__" <> None && own_method c "__ne__" = None ->
    let m = Option.get (own_method (norm_cls c) "__eq__") in
    let call = expr env ls { x with e = Call (Method m, [ a; b ], [ 0; 1 ]); ty = TBool } in
    if op = Eq then call else F.Not call
  | Compare (op, a, b) when a.ty = TInt && b.ty = TInt -> F.Compare (cmpop op, expr env ls a, expr env ls b)
  | Compare (op, a, b) when a.ty = TStr && b.ty = TStr -> F.StrCompare (cmpop op, expr env ls a, expr env ls b)
  | Str s -> F.Str (code_points s)
  | Arith (Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr -> F.Concat (expr env ls a, expr env ls b)
  | Call (Builtin { bk = Len; _ }, [ a ], _) when a.ty = TStr -> F.Len (expr env ls a)
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TList _; _ } as a) ], _) -> F.Len (expr env ls a)
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TDict _; _ } as a) ], _) -> F.X (F.XDictLen, [ expr env ls a ])
  (* a dict display: its keys and values in order, a later key's value replacing an earlier's *)
  | Call (Builtin { bk = DictLit; _ }, args, order) -> (
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    match[@warning "-4"] x.ty with
    | TDict (k, v) -> F.X (F.XDictNew (ty env k, ty env v), List.map (expr env ls) args)
    | _ -> outside "a dict display of no dict type")
  | Index (({ ty = TDict _; _ } as d), k) -> F.X (F.XDictGet, [ expr env ls d; expr env ls k ])
  (* `k in d` evaluates k first: kept to a dict in a local, whose read does nothing *)
  | Call (Builtin { bk = Contains neg; _ }, [ ({ ty = TDict _; e = Local _; _ } as d); k ], _) ->
    let t = F.X (F.XDictHas, [ expr env ls d; expr env ls k ]) in
    if neg then F.Not t else t
  | ListLit es -> (
    match x.ty with
    | TList t -> F.ListLit (ty env t, List.map (expr env ls) es)
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TNone
    | TTuple _
    | TTupleOf _
    | TClass _
    | TOptional _
    | TIter _
    | TGen _
    | TCoro _
    | TJob _
    | TExecutor
    | TDict _
    | TDictView _
    | TSet _
    | TFrozenSet _
    | TExcType
    | TTraceback
    | TEnum _
    | TFixed _
    | TFunc _
    | TVar _
    | TUnion _
    | TAny
    | TType _
    | TLiteral _ -> outside "a list literal of no list type")
  | Index (({ ty = TList _; _ } as l), i) when i.ty = TInt -> F.Index (expr env ls l, expr env ls i)
  (* an item of a tuple at a constant index: in range, as the compiler checks *)
  | Index (({ ty = TTuple ts; _ } as a), { e = Int k; _ }) ->
    let n = List.length ts in
    let k = Int64.to_int k in
    let k = if k < 0 then n + k else k in
    if k < 0 || k >= n then outside "a tuple index out of range";
    F.X (F.XTupleGet k, [ expr env ls a ])
  | Call (Builtin { bk = Append; _ }, [ l; a ], order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Append (expr env ls l, expr env ls a)
  | Call (Builtin { bk = StrOf; _ }, [ a ], _) when printable a.ty -> F.Format [ expr env ls a ]
  | Format parts ->
    F.Format (List.map (function
        | FLit s -> F.Str (code_points s)
        | FValue a when printable a.ty -> expr env ls a
        | FValue _ -> outside "an f-string of a value other than an int, a bool, None or a str"
        | FFixed _ -> outside "an f-string with a format spec") parts)
  | And l when x.ty = TBool -> chain env ls (fun a b -> F.And (a, b)) l
  | Or l when x.ty = TBool -> chain env ls (fun a b -> F.Or (a, b)) l
  | IfExp (c, a, b) -> F.IfExp (expr env ls c, expr env ls a, expr env ls b)
  | IsNone (a, is_) -> F.IsNone (expr env ls a, is_)
  | NotNone (a, Passed) -> F.NotNone (expr env ls a)
  (* None read for an attribute raises AttributeError, not the TypeError NotNone raises *)
  | NotNone (_, (Attr _ | AttrStore _)) -> outside "a narrowed field read for an attribute"
  (* a condition that is not a bool: an int is true unless 0; an object (a plain dataclass,
     without __bool__ or __len__) is true unless None *)
  | Truth a when a.ty = TInt -> F.Compare (F.NotEq, expr env ls a, F.Int Big_int_Z.zero_big_int)
  | Truth a when a.ty = TStr -> F.StrCompare (F.NotEq, expr env ls a, F.Str [])
  | Truth ({ ty = TClass _ | TOptional (TClass _); _ } as a) -> F.IsNone (expr env ls a, false)
  (* t[k] of a tuple, k a constant within it (Check.tuple_item) *)
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ }; _ }, [ ({ ty = TTuple ts; _ } as a) ], _)
    when String.length fn > 9 && String.sub fn 0 9 = "std::get<" ->
    let k = int_of_string (String.sub fn 9 (String.length fn - 10)) in
    if k < 0 || k >= List.length ts then outside "a tuple index out of range";
    F.X (F.XTupleGet k, [ expr env ls a ])
  (* Any: a value boxed as it is; a test of its kind; a read as a type, which tests it again *)
  | Call (Builtin { bk = AnyBox; _ }, [ a ], _) -> expr env ls a
  | Call (Builtin { bk = AnyIs t; _ }, [ ({ e = Local _; _ } as a) ], _) -> (
    let test k = F.X (F.XIsKind k, [ expr env ls a ]) in
    match[@warning "-4"] t with
    (* isinstance(True, int) holds: an int test takes a bool too *)
    | TInt -> F.Or (test F.VKInt, test F.VKBool)
    | TBool -> test F.VKBool
    | TFloat -> test F.VKFloat
    | TStr -> test F.VKStr
    | TNone -> test F.VKNone
    | t -> outside "an isinstance of an Any against %s" (ty_name t))
  | Call (Builtin { bk = AnyGet t; _ }, [ a ], _) -> (
    let get k = F.X (F.XAnyGet k, [ expr env ls a ]) in
    match[@warning "-4"] t with
    | TInt -> get F.VKInt
    | TBool -> get F.VKBool
    | TFloat -> get F.VKFloat
    | TStr -> get F.VKStr
    | TNone -> get F.VKNone
    | t -> outside "an Any read as %s" (ty_name t))
  | Call (Builtin b, _, _) -> outside "a built-in call (%s)" (builtin_name b.bk)
  | Call ((Method _ | GenericMethod _ | Super _), _, _) -> outside "a method call that may be overridden"
  | Float (f, _) -> F.X (F.XFloat f, [])
  (* a union holds its member's value as it is: a member is a union by subtyping *)
  | ToUnion (_, a) | WidenUnion a -> ignore (ty env x.ty); expr env ls a
  (* a member read: the checker takes it from what the tests showed *)
  | UnionGet (({ e = Local _; _ } as a), _) -> ignore (ty env a.ty); expr env ls a
  | UnionGet _ -> outside "a member read of a union other than a local's"
  | IsInstance (a, i) -> (
    match a.ty with
    | TUnion ts -> (
      ignore (ty env a.ty);
      match member_kinds (List.nth ts i) with
      | [ k ] -> F.X (F.XIsKind k, [ expr env ls a ])
      | _ -> outside "an isinstance of a member of two kinds")
    | _ -> outside "an isinstance of something other than a union")
  | ToFloat _ -> outside "a conversion to float"
  | Index _ -> outside "an index of something other than a list"
  | TupleLit es when (match[@warning "-4"] x.ty with TTuple _ -> true | _ -> false) -> F.X (F.XTuple, List.map (expr env ls) es)
  | TupleLit _ -> outside "a tuple"
  (* a function value: an object of its kind, its captured values read now *)
  | Closure f | FuncRef f -> fv_new env ls x f
  | GenericRef (g, tys) -> (
    match mono_copy g (List.map sub_ty tys) with
    | Some g' -> fv_new env ls x g'
    | None -> outside "a generic function as a value")
  (* a call of a function value: the function of the value's kind *)
  | CallValue (({ ty = TFunc (_, r); _ } as fx), args, order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    let ks = fv_kinds env (sub_ty fx.ty) in
    let tbl = List.map (fun k ->
        let kind = fst (List.nth !fv_list (k - List.length env.classes)) in
        match unit_index env (UVal kind) with
        | Some i -> (k, i)
        | None -> outside "a call of a function value whose function is outside the slice") ks in
    F.Call (F.Virt (tbl, ty env r), expr env ls fx :: List.map (expr env ls) args)
  | CallValue _ -> outside "a call of a function value"
  | Comp _ -> outside "a comprehension"
  | Const _ -> outside "an expression outside the slice (a constant)"
  | Call _ -> outside "an expression outside the slice (a call)"
  | Arith _ -> outside "an expression outside the slice (an arithmetic operation)"
  | Neg _ -> outside "an expression outside the slice (a negation)"
  | Compare _ -> outside "an expression outside the slice (a comparison)"
  | Chain _ -> outside "an expression outside the slice (a chained comparison)"
  | And _ | Or _ -> outside "an expression outside the slice (and/or)"
  | Pack _ -> outside "an expression outside the slice (a pack)"
  | Widen _ -> outside "an expression outside the slice (a widening)"
  | UnionCast _ -> outside "an expression outside the slice (a union cast)"
  | InstanceOf _ -> outside "an expression outside the slice (isinstance)"
  | NarrowedAs _ -> outside "an expression outside the slice (a narrowed value)"
  | TypeOf _ | TypeRef _ -> outside "an expression outside the slice (a type value)"
  | BoundMethod _ -> outside "an expression outside the slice (a bound method)"
  | HasField _ -> outside "an expression outside the slice (hasattr)"
  | Truth _ -> outside "an expression outside the slice (a truth test)"
  | Operator _ -> outside "an expression outside the slice (an operator method)"
  | EnumMember _ -> outside "an expression outside the slice (an enum member)"
  | Bytes _ -> outside "an expression outside the slice (bytes)"

and fv_new env ls (x : expr) (f : func) =
  match index_of (fun a (b, _) -> same_fv a b) (match[@warning "-4"] x.e with Closure _ -> FClo f | _ -> FRef f) !fv_list with
  | None -> outside "a function value the slice did not find"
  | Some i ->
    let kind, _ = List.nth !fv_list i in
    ignore (fv_kinds env (sub_ty x.ty));
    let caps = match kind with FClo f -> f.captures | FRef _ -> [] in
    F.Call (F.Ctor (List.length env.classes + i, init_site_fv),
            List.map (fun (v : var) -> if v.boxed then F.Local (cell_local env ls v) else F.Local (local env ls v)) caps)

and call env ls u args order =
  if not (in_order order) then outside "arguments evaluated out of parameter order";
  match unit_index env u with
  | Some i -> F.Call (F.Func i, List.map (expr env ls) args)
  | None -> outside "a call of %s, outside the slice" (unit_name u)

and chain env ls mk = function
  | [] -> outside "an empty and/or"
  | [ a ] -> expr env ls a
  | a :: r -> mk (expr env ls a) (chain env ls mk r)

(* The slice evaluates `o.f = e` object first, CPython value first: only an object that is a
   local or `self` (so the order cannot show) is taken. *)
let target env ls (o : expr) =
  match o.e with Local _ | Self -> expr env ls o | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> outside "a field store on an object that is not a local"

let rec stmt env ls (s : stmt) : F.stmt =
  match[@warning "-4"] s.s with
  | Assign (v, x) when v.vglobal <> None -> F.SetGlobal (global env v, expr env ls x)
  | Assign (v, x) when v.boxed ->
    let e = expr env ls x in
    let c = cell_local env ls v in
    F.SetField (F.Local c, cell_index env v, 0, e)
  | AugLocal (v, op, x) when v.boxed && v.vglobal = None && List.mem (sub_ty v.vty) [ TInt; TFloat; TStr ] ->
    let t = sub_ty v.vty in
    stmt env ls { s with s = Assign (v, { e = Arith (op, { e = Local v; ty = t; loc = x.loc }, x); ty = t; loc = x.loc }) }
  | Assign (v, x) -> F.Assign (local env ls v, expr env ls x)
  | AugLocal (v, op, x) when sub_ty v.vty = TInt && v.vglobal <> None ->
    let g = global env v in
    F.SetGlobal (g, F.Arith (binop op, F.Global g, expr env ls x))
  | AugLocal (v, op, x) when sub_ty v.vty = TInt ->
    let i = local env ls v in
    F.Assign (i, F.Arith (binop op, F.Local i, expr env ls x))
  (* `v op= x` of a float or a str: `v = v op x` (an immutable value: no in-place operator) *)
  | AugLocal (v, op, x) when v.vglobal = None && (sub_ty v.vty = TFloat || sub_ty v.vty = TStr) ->
    let t = sub_ty v.vty in
    let i = local env ls v in
    F.Assign (i, expr env ls { e = Arith (op, { e = Local v; ty = t; loc = x.loc }, x); ty = t; loc = x.loc })
  | SetField (o, c, f, x) -> let c = recv_cls o c in F.SetField (target env ls o, cls_index env c, field_index env c f, expr env ls x)
  | AugField (o, c, f, op, x) when f.fty = TInt ->
    let c = recv_cls o c in
    let o' = target env ls o and ci = cls_index env c and fi = field_index env c f in
    F.SetField (o', ci, fi, F.Arith (binop op, F.Field (o', ci, fi), expr env ls x))
  (* a print of other values: for the checker, an opaque part over its arguments (the
     interpreter's text of them is Prims', not the typed slice's) *)
  | ExprStmt ({ e = Call (Builtin { bk = Print (false, false); _ }, args, _); _ } as x)
    when env.opq > 0 && (not env.run) && not (List.for_all (fun (a : expr) -> printable a.ty) args) ->
    (match opaque env ls x with Some e -> F.ExprStmt e | None -> outside "a print of a value outside the slice")
  | ExprStmt { e = Call (Builtin { bk = Print (false, false); _ }, args, order); _ } ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    List.iter (fun (a : expr) ->
        if not (printable a.ty) then outside "a print of a value other than an int, a bool, None or a str") args;
    F.Print (List.map (expr env ls) args)
  | ExprStmt x -> (
    (* a value thrown away: an opaque call's may be of any type, taken as None *)
    match expr env ls x with
    | ( F.Int _
      | F.Bool _
      | F.None_
      | F.Local _
      | F.Arith _
      | F.Neg _
      | F.Not _
      | F.Compare _
      | F.And _
      | F.Or _
      | F.IfExp _
      | F.Call _
      | F.Field _
      | F.IsNone _
      | F.NotNone _
      | F.Str _
      | F.Concat _
      | F.StrCompare _
      | F.Len _
      | F.Format _
      | F.ListLit _
      | F.Index _
      | F.Append _
      | F.Global _
      | F.X _ ) as e -> F.ExprStmt e
    | exception (Outside _ as out) when env.opq > 0 -> (
      match opaque env ls { x with ty = TNone } with Some e -> F.ExprStmt e | None -> raise out))
  | If (c, a, b) -> F.If (expr env ls c, block env ls a, block env ls b)
  | While (c, b) -> F.While (expr env ls c, block env ls b)
  | ForRange (v, a, b, step, body) when sub_ty v.vty = TInt ->
    let i = local env ls v in
    F.ForRange (i, expr env ls a, expr env ls b, Big_int_Z.big_int_of_int64 step, block env ls body)
  (* an __init__ returns the object it made *)
  | Return None when ls.init -> F.Return (Some (F.Local (Option.get ls.self)))
  | Return x -> F.Return (Option.map (expr env ls) x)
  | Break -> F.Break
  | Continue -> F.Continue
  | Pass -> F.Pass
  (* `raise ValueError` / `raise ValueError()`: the runtime makes a built-in exception *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, [], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  (* `raise ValueError("...")`: a literal message (its args, boxed as Any), which only a handler
     binding the exception (outside the slice) or the traceback (stderr) reads *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } },
                           [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str _; _ } ], _); _ } ], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  | Raise (Some { e = Call (Builtin { bk = Runtime; _ }, _ :: _, _); _ }, None) -> outside "an exception with arguments"
  (* inference: only that the statement ends its block, and what its value names *)
  | Raise (x, _) when env.opq = 3
                       && List.for_all (fun (y : expr) -> exc_object y.ty) (Option.to_list x) ->
    F.Raise (exc_of Semantic.Exceptions.base_exc)
  | Raise (None, _) -> outside "a re-raise"
  | Raise (_, Some _) -> outside "a raise from"
  | Raise _ -> outside "a raise outside the slice"
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let bound = match h.hvar with
        | None -> []
        | Some v when env.opq = 3 ->
          let t = ty env v.vty in
          [ F.Assign (local env ls v, F.X (F.XOpaque (t, [], [], []), [])) ]
        | Some _ -> outside "a handler binding the exception" in
      (List.map exc_of h.hclasses, bound @ block env ls h.hbody)
    in
    F.Try (block env ls b, List.map handler hs, block env ls o, block env ls f)
  | ForIter _ -> outside "a for over a generator"
  | SetIndex (({ ty = TList _; _ } as l), i, x) when i.ty = TInt ->
    F.SetIndex (expr env ls l, expr env ls i, expr env ls x)
  | SetIndex _ -> outside "an index store into something other than a list"
  | AugIndex _ -> outside "an augmented index store"
  | Unpack _ -> outside "an unpacking assignment of something other than a tuple"
  | With _ -> outside "a with statement"
  | AugLocal _
  | AugField _
  | ForRange _
  | ForList _
  | Yield _
  | YieldFrom _
  | Await _
  | SuperInit
  | BaseInit _ -> outside "a statement outside the slice"

(* `for v in xs`: the list and the next position in two hidden locals, then the loop. *)
and stmts env ls (s : stmt) : F.stmt list =
  match hoist_stmt s with
  | [], _ -> stmts_of env ls s
  | pre, s' -> block env ls pre @ stmts env ls s'

and stmts_of env ls (s : stmt) : F.stmt list =
  let dict_set d k v =
    (* `d[k] = v` evaluates v first, then d and k: v into a new local *)
    let e = expr env ls v in
    let tmp = fresh_local ls v.ty in
    [ F.Assign (tmp, e); F.ExprStmt (F.X (F.XDictSet, [ expr env ls d; expr env ls k; F.Local tmp ])) ]
  in
  match[@warning "-4"] s.s with
  | ExprStmt { e = Call (Builtin { bk = DictSet; _ }, [ ({ ty = TDict _; _ } as d); k; v ], _); _ } -> dict_set d k v
  | SetIndex (({ ty = TDict _; _ } as d), k, v) -> dict_set d k v
  (* `a, b = t` of a tuple: t into a new local, then each item in order (CPython unpacks the
     whole tuple first, but a tuple's items are read without effects) *)
  | Unpack (vs, ({ ty = TTuple ts; _ } as x)) when List.length vs = List.length ts ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    F.Assign (tmp, e)
    :: List.mapi (fun i (v : var) ->
        if v.vglobal <> None then outside "an unpacking into a module variable";
        F.Assign (local env ls v, F.X (F.XTupleGet i, [ F.Local tmp ]))) vs
  | ForList (v, xs, body) -> (
    match xs.ty with
    | TList t ->
      let x = local env ls v in
      let l = expr env ls xs in
      let tmp = fresh_local ls (TList t) and k = fresh_local ls TInt in
      if not (equal_ty (sub_ty v.vty) t) then outside "a for whose variable is not of the element type";
      [ F.Assign (tmp, l); F.Assign (k, F.Int Big_int_Z.zero_big_int); F.ListLoop (x, tmp, k, block env ls body) ]
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TNone
    | TTuple _
    | TTupleOf _
    | TClass _
    | TOptional _
    | TIter _
    | TGen _
    | TCoro _
    | TJob _
    | TExecutor
    | TDict _
    | TDictView _
    | TSet _
    | TFrozenSet _
    | TExcType
    | TTraceback
    | TEnum _
    | TFixed _
    | TFunc _
    | TVar _
    | TUnion _
    | TAny
    | TType _
    | TLiteral _ -> outside "a for over something other than a list")
  | Assign _
  | SetField _
  | SetIndex _
  | AugLocal _
  | AugField _
  | AugIndex _
  | Unpack _
  | ExprStmt _
  | If _
  | While _
  | ForRange _
  | ForIter _
  | Return _
  | Break
  | Continue
  | Pass
  | Raise _
  | Try _
  | With _
  | Yield _
  | YieldFrom _
  | Await _
  | SuperInit
  | BaseInit _ -> [ stmt env ls s ]

and block env ls l = List.concat_map (stmts env ls) l

(* A comprehension (Comp: the statements that build its hidden local, then the local) where the
   slice's expressions cannot have statements: run before the statement, when nothing the
   statement evaluates before it can tell (only literals and locals: the comprehension's
   statements assign only its own locals), so the order of effects and exceptions is CPython's.
   The comprehensions of [x] evaluated first, and [x] with each of them its hidden local. *)
and hoist_expr (x : expr) : stmt list * expr =
  let pre = ref [] and ok = ref true in
  let rec go (x : expr) : expr =
    match[@warning "-4"] x.e with
    | Comp (ss, h) when !ok -> pre := !pre @ ss; Hir.mk (Local h) x.ty x.loc
    | Int _ | Bool _ | Str _ | None_ | Float _ -> x
    | Local v when v.vglobal = None -> x
    | Call (c, args, order) when in_order order && (match[@warning "-4"] c with Func _ | Generic _ | Method _ | Super _ | Builtin _ | Ctor _ -> true | _ -> false) ->
      let args = List.map go args in
      ok := false;
      { x with e = Call (c, args, order) }
    | Arith (op, a, b) -> let a = go a in let b = go b in ok := false; { x with e = Arith (op, a, b) }
    | Compare (op, a, b) -> let a = go a in let b = go b in ok := false; { x with e = Compare (op, a, b) }
    | Neg a -> let a = go a in ok := false; { x with e = Neg a }
    | Not a -> let a = go a in ok := false; { x with e = Not a }
    | Truth a -> let a = go a in ok := false; { x with e = Truth a }
    | ToFloat a -> let a = go a in ok := false; { x with e = ToFloat a }
    | Field (o, c, f) -> let o = go o in ok := false; { x with e = Field (o, c, f) }
    | ListLit es -> let es = List.map go es in ok := false; { x with e = ListLit es }
    | _ -> ok := false; x in
  let x = go x in
  (!pre, x)

and hoist_stmt (s : stmt) : stmt list * stmt =
  let with_ x mk = match hoist_expr x with [], _ -> ([], s) | pre, x' -> (pre, { s with s = mk x' }) in
  match[@warning "-4"] s.s with
  | Assign (v, x) -> with_ x (fun x -> Assign (v, x))
  | AugLocal (v, op, x) when v.vglobal = None -> with_ x (fun x -> AugLocal (v, op, x))
  | ExprStmt x -> with_ x (fun x -> ExprStmt x)
  | Return (Some x) -> with_ x (fun x -> Return (Some x))
  | If (c, a, b) -> with_ c (fun c -> If (c, a, b))
  | ForList (v, xs, body) -> with_ xs (fun xs -> ForList (v, xs, body))
  | _ -> ([], s)

let params env ls (sg : signature) =
  List.map (fun (p : param) ->
      if p.pkind = VarArgs then outside "a *args parameter";
      ignore (if p.pvar.boxed then plain_local env ls p.pvar else local env ls p.pvar);
      ty env p.pty) sg.params

let finish env ls params ret body =
  last_names := ls.names;
  let np = List.length params in
  let extra = List.filteri (fun i _ -> i >= np) (List.rev ls.tys) in
  { F.fparams = params;
    fextra = List.mapi (fun k t -> match List.assoc_opt (np + k) ls.ftys with Some ft -> ft | None -> ty env t) extra;
    fret = ret; fbody = ls.pro @ body }

(* An __init__'s statements that set the object's fields, in field order, before anything else:
   the values they store, and the statements after them. *)
let rec field_inits (fields : field list) (body : stmt list) =
  match[@warning "-4"] (fields, body) with
  | [], rest -> ([], rest)
  | f :: fs, { s = SetField ({ e = Self; _ }, _, f', x); _ } :: rest when f' == f || f'.fname = f.fname ->
    let xs, rest = field_inits fs rest in
    (x :: xs, rest)
  | _, _ -> outside "an __init__ that does not first set every field, in order"

(* The allocation site of the object an __init__'s function makes: none of the compiler's (the
   compiler's sites are its callers' C(...), whose placement the slice does not check: see
   [uncovered]). *)
let init_site (_ : cls) = -1

(* The HIR with the combination's types for its type parameters (tsubst): each expression's
   type, and the type arguments of the calls in it. Expressions the slice does not take keep
   their own (the slice then leaves them out). *)
let rec sub_expr (x : expr) : expr =
  let e = match[@warning "-4"] x.e with
    | Call (c, xs, o) ->
      let c = match[@warning "-4"] c with Generic (f, tys) -> Generic (f, List.map sub_ty tys) | GenericMethod (m, tys) -> GenericMethod (m, List.map sub_ty tys) | c -> c in
      Call (c, List.map sub_expr xs, o)
    | And xs -> And (List.map sub_expr xs)
    | Or xs -> Or (List.map sub_expr xs)
    | ListLit xs -> ListLit (List.map sub_expr xs)
    | TupleLit xs -> TupleLit (List.map sub_expr xs)
    | Chain (xs, ops) -> Chain (List.map sub_expr xs, ops)
    | Field (y, c, f) -> Field (sub_expr y, c, f)
    | Neg y -> Neg (sub_expr y)
    | Not y -> Not (sub_expr y)
    | ToFloat y -> ToFloat (sub_expr y)
    | Widen y -> Widen (sub_expr y)
    | Truth y -> Truth (sub_expr y)
    | IsNone (y, b) -> IsNone (sub_expr y, b)
    | NotNone (y, k) -> NotNone (sub_expr y, k)
    | Arith (op, a, b) -> Arith (op, sub_expr a, sub_expr b)
    | Compare (op, a, b) -> Compare (op, sub_expr a, sub_expr b)
    | Index (a, b) -> Index (sub_expr a, sub_expr b)
    | IfExp (a, b, c) -> IfExp (sub_expr a, sub_expr b, sub_expr c)
    | Format ps -> Format (List.map (function FLit l -> FLit l | FValue y -> FValue (sub_expr y) | FFixed (y, k) -> FFixed (sub_expr y, k)) ps)
    | e -> e in
  { x with e; ty = sub_ty x.ty }

and sub_stmt (st : stmt) : stmt =
  let b = List.map sub_stmt in
  let s = match[@warning "-4"] st.s with
    | Assign (v, x) -> Assign (v, sub_expr x)
    | SetField (o, c, f, x) -> SetField (sub_expr o, c, f, sub_expr x)
    | SetIndex (l, i, x) -> SetIndex (sub_expr l, sub_expr i, sub_expr x)
    | AugLocal (v, op, x) -> AugLocal (v, op, sub_expr x)
    | ExprStmt x -> ExprStmt (sub_expr x)
    | If (c, s1, s2) -> If (sub_expr c, b s1, b s2)
    | While (c, s1) -> While (sub_expr c, b s1)
    | ForRange (v, x, y, k, s1) -> ForRange (v, sub_expr x, sub_expr y, k, b s1)
    | ForList (v, x, s1) -> ForList (v, sub_expr x, b s1)
    | Return x -> Return (Option.map sub_expr x)
    | Try (s1, hs, s2, s3) -> Try (b s1, List.map (fun h -> { h with hbody = b h.hbody }) hs, b s2, b s3)
    | s -> s in
  { st with s }

let unit_fn env (u : unit_) : F.func =
  let bounded_of (ps : Syntax.Ast.type_param list) = List.filter_map (fun (p : Syntax.Ast.type_param) -> if p.tbound <> None then Some p.tname else None) ps in
  bounded := (match u with
      | UFunc f | UVal (FClo f | FRef f) -> bounded_of f.fast.type_params
      | UMeth m | UInit m -> bounded_of m.mast.type_params @ bounded_of (base_cls m.mcls).tparams);
  tsubst := (match u with UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
                      | UMeth m | UInit m -> Option.value (List.assq_opt m !meth_binding) ~default:[] | UVal (FClo _) -> []);
  let new_locals init = { tbl = Hashtbl.create 8; tys = []; self = None; init; names = []; ftys = []; cells = []; pro = [] } in
  cur_unit := unit_name u;
  match u with
  | UFunc f ->
    let f = if !tsubst = [] then f else { f with body = List.map sub_stmt f.body } in
    if f.generator <> None then outside "a generator";
    if f.extern <> None then outside "a host function";
    if f.captures <> [] || f.captures_self <> None then outside "a closure";
    if f.mono <> [] then outside "a generic function";
    let ls = new_locals false in
    let ps = params env ls f.fsig in
    let ret = ty env f.fsig.ret in
    finish env ls ps ret (block env ls f.body)
  | UMeth m ->
    if m.mmono <> [] then outside "a generic method";
    let body = if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody in
    let ls = new_locals false in
    let self_ty = TClass m.mcls in
    let s = fresh_local ls self_ty in
    ls.self <- Some s;
    let ps = ty env self_ty :: params env ls m.msig in
    let ret = ty env m.msig.ret in
    finish env ls ps ret (block env ls body)
  | UInit m ->
    (* C(args): the object made with the values the __init__ first stores in its fields (as
       the compiler allocates it whole), then the rest of the __init__ run on it *)
    let c = m.mcls in
    let ls = new_locals true in
    let ps = params env ls m.msig in
    (* a subclass's: first its base's __init__ (super().__init__(args)), its parameters set to
       the arguments, which sets the base's fields and does nothing else *)
    let rec base_part (c : cls) body =
      match[@warning "-4"] c.base, body with
      | None, _ -> ([], [], body)
      | Some _, { s = BaseInit (bm, args, order); _ } :: rest ->
        if not (in_order order) then outside "arguments evaluated out of parameter order";
        if List.length args <> List.length bm.msig.params then outside "a base __init__ call with defaults";
        let sets = List.map2 (fun (p : param) a -> F.Assign (local env ls p.pvar, expr env ls a)) bm.msig.params args in
        let pre, vals, brest = base_part bm.mcls bm.mbody in
        let own, brest = field_inits bm.mcls.fields brest in
        if brest <> [] then outside "a base __init__ that does more than set its fields";
        (sets @ pre, vals @ own, rest)
      | Some _, _ -> outside "a subclass's __init__ that does not first call its base's"
    in
    let pre, base_vals, body = base_part c (if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody) in
    let inits, rest = field_inits c.fields body in
    let inits = List.map (expr env ls) (base_vals @ inits) in
    let s = fresh_local ls (TClass c) in
    let mk = F.Assign (s, F.Call (F.Ctor (cls_index env c, init_site c), inits)) in
    ls.self <- Some s;
    let rest = block env ls rest in
    finish env ls ps (ty env (TClass c)) ((pre @ mk :: rest) @ [ F.Return (Some (F.Local s)) ])
  | UVal kind ->
    (* a function value's function: its object first (the captured values its fields) *)
    let i = match index_of same_fv kind (List.map fst !fv_list) with Some i -> i | None -> outside "a function value the slice did not find" in
    let k = List.length env.classes + i in
    let ls = new_locals false in
    let s = fresh_local ls TNone in
    (match kind with
     | FClo f ->
       if f.generator <> None then outside "a generator";
       let ps = params env ls f.fsig in
       let caps = List.mapi (fun j (v : var) ->
           if v.boxed then begin
             let c = fresh_flocal ls (F.TClass (cell_index env v)) in
             ls.cells <- (v.vid, c) :: ls.cells;
             F.Assign (c, F.Field (F.Local s, k, j))
           end else F.Assign (local env ls v, F.Field (F.Local s, k, j))) f.captures in
       ignore (fv_fields env kind);
       finish env ls (F.TClass k :: ps) (ty env f.fsig.ret) (caps @ block env ls f.body)
     | FRef g ->
       let ps = params env ls g.fsig in
       let args = List.map (fun (p : param) -> F.Local (local env ls p.pvar)) g.fsig.params in
       let gi = match unit_index env (UFunc g) with Some gi -> gi | None -> outside "a function value of a function outside the slice" in
       finish env ls (F.TClass k :: ps) (ty env g.fsig.ret) [ F.Return (Some (F.Call (F.Func gi, args))) ])

let exc_name (x : F.exc) = match List.find_opt (fun (_, y, _) -> y = x) excs with Some (n, _, _) -> n | None -> "?"

(* An accepted function's raise set: the compiler's, checked by the verified analysis of what
   it may raise (Raises.v), or the classes the analysis finds beyond it. *)
type raises = Raises_verified | Raises_beyond of string list

(* The allocation sites of a translated body. *)
let rec sites_e acc (e : F.expr) =
  match e with
  | F.Call (F.Ctor (_, s), args) -> List.fold_left sites_e (s :: acc) args
  | F.Call ((F.Func _ | F.Virt _), args) -> List.fold_left sites_e acc args
  | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) -> sites_e (sites_e acc a) b
  | F.Concat (a, b) | F.StrCompare (_, a, b) -> sites_e (sites_e acc a) b
  | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> sites_e acc a
  | F.IfExp (c, a, b) -> sites_e (sites_e (sites_e acc c) a) b
  | F.Format parts | F.ListLit (_, parts) -> List.fold_left sites_e acc parts
  | F.Index (a, b) | F.Append (a, b) -> sites_e (sites_e acc a) b
  | F.X (_, args) -> List.fold_left sites_e acc args
  | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _ -> acc

let rec sites_s acc (s : F.stmt) =
  let block = List.fold_left sites_s in
  match s with
  | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) -> sites_e acc e
  | F.SetField (o, _, _, e) -> sites_e (sites_e acc o) e
  | F.If (c, a, b) -> block (block (sites_e acc c) a) b
  | F.While (c, b) -> block (sites_e acc c) b
  | F.ForRange (_, a, b, _, body) -> block (sites_e (sites_e acc a) b) body
  | F.SetIndex (a, b, e) -> sites_e (sites_e (sites_e acc a) b) e
  | F.ListLoop (_, _, _, body) -> block acc body
  | F.Print args -> List.fold_left sites_e acc args
  | F.Try (b, hs, o, f) -> block (block (List.fold_left (fun acc (_, h) -> block acc h) (block acc b) hs) o) f
  | F.SetGlobal (_, e) -> sites_e acc e
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> acc

(* How the compiler's frame placement fares in an accepted function: safe (Escape.v), an object
   it places in a frame may escape, or it places in a frame an object an __init__ makes, which
   the slice makes in that __init__'s function and so does not check. *)
type frame = Frame_safe | Frame_escapes | Frame_uncovered

(* An accepted function's raise set and frame placement. *)
type verdict = Accepted of raises * frame | Rejected | Left_out of string | Partial of int * partial * partial

(* A function with constructs outside the slice taken as opaque, accepted by the verified
   checker: its raise set (and its frame placement) verified with those constructs' worst case,
   or given the compiler's own raise sets (escape summaries) for them, or not verified. A
   function with opaque parts the checker rejects is reported as outside: the worst case may be
   what it cannot type. *)
and partial = Worst | Trusted | Unverified | Uncovered

(* The program in the slice: the classes and functions inside it, and the translation. *)
type sliced = { all : unit_ list; env : env; inside : unit_ list; fp : F.program }

(* A type with no type parameter left *)
let concrete (t : ty) =
  let found = ref false in
  let rec go t = match[@warning "-4"] t with TVar _ -> found := true; t | t -> Semantic.Types.map_ty go t in
  ignore (go t);
  not !found

(* A generic class whose instances the slice takes: with no base and no subclass *)
let generic_fits (g : cls) =
  g.tparams <> [] && g.origin = None && Option.is_none g.base && g.subclasses = [] && g.ckind = CKPlain
  && Option.is_none g.chost && not g.cbuiltin

(* The instantiations of generic functions, classes and methods the program makes,
   transitively: those its functions name, then those of each instantiation's body (its type
   parameters read as its types); a bounded number of them, so that polymorphic recursion ends *)
let find_insts (bodies : ((string * ty) list * stmt list) list) =
  let found = ref [] and work = Queue.create () in
  let count = ref 0 in
  let names ps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) ps in
  let push binding body = Queue.add (binding, body) work in
  let add f tys =
    if f.fast.type_params <> [] && not_constrained f && f.mono = [] && List.length tys = List.length f.fast.type_params && List.for_all concrete tys
       && !count < 64
       && not (List.exists (fun (h, k) -> h == f && List.for_all2 equal_ty k tys) !found) then begin
      incr count;
      found := (f, tys) :: !found;
      push (List.combine (names f.fast.type_params) tys) f.body
    end in
  let add_meth c (m : meth) binding =
    if not (List.exists (fun ((m' : meth), (b, k)) -> b == m && m'.mcls == c && same_tys k (List.map snd binding)) !meth_copies) then begin
      incr count;
      push binding (copy_meth c m binding).mbody
    end in
  let add_class (g : cls) tys =
    if generic_fits g && List.length tys = List.length g.tparams && List.for_all concrete tys && !count < 64 && class_copy g tys = None then begin
      incr count;
      let binding = List.combine (names g.tparams) tys in
      let saved = !tsubst in
      tsubst := binding;
      let fields = List.map (fun (f : field) -> (f, { f with fty = sub_ty f.fty })) g.fields in
      tsubst := saved;
      let of_ (f : field) = match List.assq_opt f fields with Some f' -> f' | None -> f in
      let c = { g with targs = []; tparams = []; origin = None; fields = List.map snd fields; dfields = List.map of_ g.dfields; methods = [] } in
      class_copies := !class_copies @ [ (c, (g, tys)) ];
      c.methods <- List.filter_map (fun (m : meth) ->
          if m.mast.type_params <> [] then None
          else begin
            add_meth c m binding;
            Some (copy_meth c m binding)
          end) g.methods
    end in
  let rec in_ty (t : ty) =
    (match[@warning "-4"] t with TClass { origin = Some g; targs; _ } -> add_class g targs | _ -> ());
    ignore (Semantic.Types.map_ty (fun t -> in_ty t; t) t) in
  let scan binding body =
    let saved = !tsubst in
    tsubst := binding;
    List.iter (fun x ->
        iter_expr (fun (e : expr) ->
            in_ty (sub_ty e.ty);
            match[@warning "-4"] e.e with
            | Call (Generic (g, tys), _, _) | GenericRef (g, tys) -> add g (List.map sub_ty tys)
            | Call (GenericMethod (m, tys), o :: _, _) when !count < 64 && List.for_all (fun t -> concrete (sub_ty t)) tys ->
              let g = generic_of m.mcls in
              let c = recv_cls o m.mcls in
              let cb = match List.assq_opt c !class_copies with Some (_, k) -> List.combine (names g.tparams) k | None -> [] in
              if (g.tparams = [] || cb <> []) && List.length tys = List.length (own_tparams m) then
                add_meth c (match own_method g m.mname with Some m -> m | None -> m) (cb @ List.combine (own_tparams m) (List.map sub_ty tys))
            | _ -> ()) x) (block_exprs body);
    tsubst := saved in
  List.iter (fun (binding, body) -> scan binding body) bodies;
  while not (Queue.is_empty work) do
    let binding, body = Queue.pop work in
    scan binding body
  done;
  List.rev !found

(* The program's classes in the slice, each instance of a generic class one *)
let slice_classes (p : program) = List.filter class_fits (program_classes p @ List.map fst !class_copies)

(* The functions of a class's methods: a generic method's are its copies' *)
let class_meths (c : cls) =
  let copies (m : meth) = List.filter_map (fun ((m' : meth), (b, _)) -> if m'.mcls == c && b == m then Some m' else None) !meth_copies |> List.rev in
  match List.assq_opt c !class_copies with
  | Some (g, _) -> c.methods @ List.concat_map (fun (m : meth) -> if m.mast.type_params = [] then [] else copies m) g.methods
  | None -> List.concat_map (fun (m : meth) -> match if m.mast.type_params = [] then [] else copies m with [] -> [ m ] | ms -> ms) c.methods

let program_units (p : program) =
  if not !insts_found then begin
    insts_found := true;
    insts := find_insts (List.concat_map (fun (f : func) ->
        if f.fast.type_params = [] || not_constrained f then [ ([], f.body) ]
        else match mono_of f with
          | Some ms -> List.map (fun (_, (g : func)) -> (Option.value (List.assq_opt g !mono_binding) ~default:[], g.body)) ms
          | None -> [ ([], f.body) ]) (program_funcs p)
                         @ List.concat_map (fun (c : cls) -> List.map (fun (m : meth) -> ([], m.mbody)) c.methods) (program_classes p))
  end;
  let classes = slice_classes p in
  List.concat_map (fun f ->
      match mono_of f with
      | Some ms ->
        List.map (fun (tys, g) ->
            if not (List.mem_assq g !mono_copies) then mono_copies := (g, (f, tys)) :: !mono_copies;
            UFunc g) ms
      | None -> [ UFunc f ]) (program_funcs p)
  @ List.concat_map (fun (c : cls) ->
      (match inherited_init c with Some m -> [ UInit m ] | None -> [])
      @ List.map (fun (m : meth) -> if m.mname = "__init__" then UInit m else UMeth m) (class_meths c)) classes
  |> fun units ->
  (* the program's function values, each kind with its type, and a unit for each kind *)
  List.iter (fun u ->
      let body, binding = match u with
        | UFunc f -> (f.body, Option.value (List.assq_opt f !mono_binding) ~default:[])
        | UMeth m | UInit m -> (m.mbody, Option.value (List.assq_opt m !meth_binding) ~default:[])
        | UVal _ -> ([], []) in
      tsubst := binding;
      let add k t = if not (List.exists (fun (k', _) -> same_fv k k') !fv_list) then fv_list := !fv_list @ [ (k, t) ] in
      List.iter (iter_expr (fun (e : expr) -> match[@warning "-4"] e.e with
          (* one kind per function: not a closure in a generic function, whose type each
             instantiation reads with its own types *)
          | Closure f when concrete e.ty && List.for_all (fun (v : var) -> concrete v.vty) f.captures -> add (FClo f) e.ty
          | FuncRef g when concrete e.ty -> add (FRef g) e.ty
          | GenericRef (g, tys) -> (match mono_copy g (List.map sub_ty tys) with Some g' -> add (FRef g') (sub_ty e.ty) | None -> ())
          | _ -> ())) (block_exprs body);
      tsubst := []) units;
  (* a closure is only a value: its function is the kind's *)
  List.filter (fun u -> match u with
      | UFunc f -> not (List.exists (fun (k, _) -> same_fv k (FClo f)) !fv_list)
      | UMeth _ | UInit _ | UVal _ -> true) units
  @ List.map (fun (k, _) -> UVal k) !fv_list

let slice ?(run = false) ?(opq = 0) (p : program) : sliced =
  let all = program_units p in
  (* the classes whose fields' types are inside the slice, given the classes kept *)
  let rec settle_classes cs =
    let env = { classes = cs; funcs = []; run; globals = Hashtbl.create 8; opq } in
    (* a class of a hierarchy only with its base and its subclasses (else a value of its type
       could be an object of a class the slice does not know) *)
    let kept (d : cls) = List.memq d cs in
    let ok (c : cls) = List.for_all (fun (f : field) -> match ty env f.fty with _ -> true | exception Outside _ -> false) c.fields
                       && (match c.base with Some b -> kept b | None -> true) && List.for_all kept c.subclasses in
    let cs' = List.filter ok cs in
    if List.length cs' = List.length cs then cs else settle_classes cs'
  in
  let classes = settle_classes (slice_classes p) in
  (* drop the functions outside the slice until the rest only call each other *)
  let rec settle funcs =
    let env = { classes; funcs; run; globals = Hashtbl.create 8; opq } in
    let bad = List.filter (fun u -> match unit_fn env u with _ -> false | exception Outside _ -> true) funcs in
    if bad = [] then (env, funcs) else settle (List.filter (fun u -> not (List.memq u bad)) funcs)
  in
  let env, inside = settle all in
  let translated = List.map (unit_fn env) inside in
  let fp = { F.classes = List.map (fun (c : cls) -> List.map (fun (f : field) -> ty env f.fty) (layout c)) classes
                         @ List.map (fun (k, _) -> try fv_fields env k with Outside _ -> []) !fv_list
                         @ List.map (fun (v : var) -> [ (try ty env v.vty with Outside _ -> F.TAny) ]) !cell_list;
             funcs = translated; meta = []; rt = Runtime.runtime } in
  { all; env; inside; fp }

let unit_body = function UFunc f | UVal (FClo f) -> f.body | UMeth m | UInit m -> m.mbody | UVal (FRef _) -> []

(* The compiler's raise set of a function of the slice: an __init__'s is its C(...)'s. *)
let unit_raises = function UFunc f | UVal (FRef f) -> (base_func f).raises | UMeth m | UInit m -> m.mraises | UVal (FClo f) -> f.raises

(* Its parameters the compiler lets borrow (Escape): a method's object is the first. *)
let unit_borrowed u =
  let open Semantic.Escape in
  (* a parameter whose values hold no object is taken as kept: no frame object can be one *)
  let rec no_refs (t : ty) = match[@warning "-4"] t with
    | TInt | TBool | TNone | TStr | TFloat -> true
    | TTuple ts | TUnion ts -> List.for_all no_refs ts
    | _ -> false in
  let b (p : param) e = e && not (no_refs p.pty) in
  match u with
  | UFunc f -> List.mapi (fun i p -> b p (not (arg_escapes (Func (base_func f)) i))) f.fsig.params
  | UMeth m -> not (arg_escapes (Method (base_meth m)) 0)
               :: List.mapi (fun i p -> b p (not (arg_escapes (Method (base_meth m)) (i + 1)))) m.msig.params
  | UInit m -> List.mapi (fun i p -> b p (not (arg_escapes (Ctor (base_cls m.mcls, 0)) i))) m.msig.params
  (* a function value's: its object only lent (its body reads its fields first; the escape check
     verifies it) *)
  | UVal (FClo f | FRef f) -> true :: List.mapi (fun i p -> b p (not (arg_escapes (Func (base_func f)) i))) f.fsig.params

(* Whether its body places in a frame an object an __init__ makes. *)
let uncovered u =
  List.exists (Hir.exists_stmt (fun s ->
      List.exists (Hir.exists_expr (fun x -> match[@warning "-4"] x.e with
          | Call (Ctor (c, site), _, _) -> own_method (generic_of c) "__init__" <> None && Semantic.Escape.is_frame site
          | Int _
          | Float _
          | Bool _
          | Str _
          | None_
          | Local _
          | Const _
          | Self
          | Field _
          | Call _
          | Arith _
          | Neg _
          | Not _
          | Compare _
          | Chain _
          | And _
          | Or _
          | IfExp _
          | Index _
          | ListLit _
          | TupleLit _
          | Pack _
          | Format _
          | ToFloat _
          | Widen _
          | ToUnion _
          | WidenUnion _
          | UnionCast _
          | UnionGet _
          | IsInstance _
          | InstanceOf _
          | NarrowedAs _
          | TypeOf _
          | TypeRef _
          | Closure _
          | FuncRef _
          | GenericRef _
          | BoundMethod _
          | NotNone _
          | HasField _
          | CallValue _
          | Truth _
          | IsNone _
          | Operator _
          | EnumMember _
          | Comp _
          | Bytes _ | BigInt _ -> false)) (Hir.stmt_exprs s))) (unit_body u)

(* The opaque constructs of a translated body. *)
let rec opaques_e (e : F.expr) =
  match[@warning "-4"] e with
  | F.X (F.XOpaque _, args) -> 1 + List.fold_left (fun n a -> n + opaques_e a) 0 args
  | F.Call (_, args) | F.Format args | F.ListLit (_, args) | F.X (_, args) -> List.fold_left (fun n a -> n + opaques_e a) 0 args
  | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) | F.Concat (a, b) | F.StrCompare (_, a, b)
  | F.Index (a, b) | F.Append (a, b) -> opaques_e a + opaques_e b
  | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> opaques_e a
  | F.IfExp (c, a, b) -> opaques_e c + opaques_e a + opaques_e b
  | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _ -> 0

let rec opaques_s (s : F.stmt) =
  let block = List.fold_left (fun n s -> n + opaques_s s) 0 in
  match s with
  | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) -> opaques_e e
  | F.SetField (o, _, _, e) -> opaques_e o + opaques_e e
  | F.If (c, a, b) -> opaques_e c + block a + block b
  | F.While (c, b) -> opaques_e c + block b
  | F.ForRange (_, a, b, _, body) -> opaques_e a + opaques_e b + block body
  | F.SetIndex (a, b, e) -> opaques_e a + opaques_e b + opaques_e e
  | F.ListLoop (_, _, _, body) -> block body
  | F.Print args -> List.fold_left (fun n a -> n + opaques_e a) 0 args
  | F.Try (b, hs, o, f) -> block b + List.fold_left (fun n (_, h) -> n + block h) 0 hs + block o + block f
  | F.SetGlobal (_, e) -> opaques_e e
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> 0

(* Each function of the program with its verdict, in the program's order: a construct outside
   the slice is taken as opaque (once with its worst case, once with the compiler's summaries
   of it), so only what the slice cannot express at all leaves a function out. *)
let check (p : program) : (unit_ * verdict) list =
  let worst = slice ~opq:1 p and trusted = slice ~opq:2 p in
  let { all; env; inside; fp } = worst in
  let sg = F.sigs fp in
  let claims = List.map (fun u -> List.filter_map exc_opt (unit_raises u)) inside in
  let borrowed = List.map unit_borrowed inside in
  (* the compiler's placement: the sites it puts in a frame, the parameters it lets borrow *)
  let frame_of (fp : F.program) = List.filter Semantic.Escape.is_frame
      (List.sort_uniq compare (List.fold_left (fun acc (fn : F.func) -> List.fold_left sites_s acc fn.fbody) [] fp.funcs)) in
  let frame = frame_of fp in
  let raises i (fn : F.func) =
    if F.func_raises_ok claims i fn then Raises_verified
    else
      let own = snd (F.rss claims (List.init (List.length fn.fparams) Fun.id) fn.fbody) in
      let beyond = List.filter (fun x -> not (F.handles (List.nth claims i) x)) own in
      Raises_beyond (List.sort_uniq compare (List.map exc_name beyond)) in
  let same = List.length trusted.inside = List.length inside in
  List.map (fun u ->
      match index_of ( == ) u inside with
      | Some i ->
        let fn = List.nth fp.funcs i in
        let k = List.fold_left (fun n s -> n + opaques_s s) 0 fn.fbody in
        if not (F.check_func fp.classes sg fn) then
          (u, if k = 0 then Rejected else Left_out "rejected by the verified checker with its opaque parts")
        else if k = 0 then
          let fr = if not (F.func_esc_ok frame borrowed i fn) then Frame_escapes
            else if uncovered u then Frame_uncovered else Frame_safe in
          (u, Accepted (raises i fn, fr))
        else
          let tfn = if same then Some (List.nth trusted.fp.funcs i) else None in
          let r = if F.func_raises_ok claims i fn then Worst
            else match tfn with Some t when F.func_raises_ok claims i t -> Trusted | _ -> Unverified in
          let f = if uncovered u then Uncovered
            else if F.func_esc_ok frame borrowed i fn then Worst
            else match tfn with Some t when F.func_esc_ok (frame_of trusted.fp) borrowed i t -> Trusted | _ -> Unverified in
          (u, Partial (k, r, f))
      | None ->
        let why = match unit_fn env u with _ -> "?" | exception Outside why -> why in
        (u, Left_out why)) all

let report (p : program) : string list * bool =
  let vs = check p in
  let part what = function
    | Worst -> ", " ^ what ^ " verified"
    | Trusted -> ", " ^ what ^ " verified given the compiler's for its opaque parts"
    | Unverified -> ", " ^ what ^ " not verified"
    | Uncovered -> " (a frame object an __init__ makes: its placement not checked)" in
  let line (u, v) = match v with
    | Accepted (r, frame) ->
      unit_name u ^ ": accepted"
      ^ (match r with
          | Raises_verified -> ", raise set verified"
          | Raises_beyond xs -> ", but RAISES " ^ String.concat ", " xs ^ " beyond the compiler's raise set")
      ^ (match frame with
          | Frame_safe -> ""
          | Frame_escapes -> ", and a FRAME OBJECT MAY ESCAPE (the compiler's placement)"
          | Frame_uncovered -> " (a frame object an __init__ makes: its placement not checked)")
    | Partial (k, r, f) ->
      Printf.sprintf "%s: accepted with %d opaque part%s%s%s" (unit_name u) k (if k = 1 then "" else "s")
        (part "raise set" r) (part "frame placement" f)
    | Rejected -> unit_name u ^ ": REJECTED by the verified checker"
    | Left_out why -> unit_name u ^ ": outside the slice (" ^ why ^ ")" in
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  let bad = n (function[@warning "-4"] Accepted (Raises_beyond _, _) | Accepted (_, Frame_escapes) | Rejected -> true | (Accepted _ | Left_out _ | Partial _) -> false) in
  let parts = n (function Partial _ -> true | (Accepted _ | Rejected | Left_out _) -> false) in
  let summary = Printf.sprintf "formal: %d accepted (%d raise sets, %d frame placements verified), %d rejected, %d outside the slice%s"
      (n (function Accepted _ | Partial _ -> true | (Rejected | Left_out _) -> false))
      (n (function[@warning "-4"] Accepted (Raises_verified, _) | Partial (_, Worst, _) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false))
      (n (function[@warning "-4"] Accepted (_, Frame_safe) | Partial (_, _, Worst) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false))
      (n (( = ) Rejected)) (n (function Left_out _ -> true | (Accepted _ | Rejected | Partial _) -> false))
      (if parts = 0 then ""
       else Printf.sprintf "; %d of the accepted with opaque parts (raise sets: %d verified, %d given the compiler's; frame placements: %d verified, %d given the compiler's)"
           parts
           (n (function[@warning "-4"] Partial (_, Worst, _) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false)) (n (function[@warning "-4"] Partial (_, Trusted, _) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false))
           (n (function[@warning "-4"] Partial (_, _, Worst) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false)) (n (function[@warning "-4"] Partial (_, _, Trusted) -> true | (Accepted _ | Rejected | Left_out _ | Partial _) -> false))) in
  (List.map line vs @ [ summary ], bad = 0)

(* -- type inference ------------------------------------------------------------------ *)

(* Inference proved sound (Inference.v, infer_check_func) against the compiler's: each function
   of the slice with the locals its source leaves unannotated as holes (an annotation the
   compiler's inference wrote in is a hole too) and its list literals' element types erased,
   inferred, then compared with the types the compiler gave them. *)
type culprit = Local_hole | Unseen_param

type inferred =
  | Infer_same of int  (* the same types; how many holes *)
  | Infer_failed of (string * culprit * string) list
      (* the verified inference finds no typing the checker accepts: what it fails on (a local
         that fails as the only hole, a parameter no call it sees constrains), with the type the
         compiler's inference gave it *)
  | Infer_different of string  (* which local or list literal, and both types *)
  | Infer_outside of string

let rec ty_text (cs : cls list) (t : F.ty) =
  let cname c = match List.nth_opt cs c with
    | Some (k : cls) -> class_text k
    | None -> (match List.nth_opt !fv_list (c - List.length cs) with Some ((FClo f | FRef f), _) -> "function value " ^ f.name | None -> "?") in
  match t with
  | F.TInt -> "int" | F.TBool -> "bool" | F.TNone -> "None" | F.TStr -> "str" | F.TFloat -> "float"
  | F.TUnion ts -> String.concat " | " (List.map (ty_text cs) ts)
  | F.TAny -> "Any"
  | F.TDict (k, v) -> "dict[" ^ ty_text cs k ^ ", " ^ ty_text cs v ^ "]"
  | F.TParam i -> (match tvar_ty i with Some t -> ty_name t | None -> "?")
  | F.TTuple ts -> "tuple[" ^ String.concat ", " (List.map (ty_text cs) ts) ^ "]"
  | F.TClass c -> cname c | F.TOptional c -> cname c ^ " | None" | F.TList a -> "list[" ^ ty_text cs a ^ "]"

(* The names a function's source annotates (x: T = ..., x: T), not in its nested functions or
   classes, without those the compiler's inference wrote in (Infer.last) *)
let annotated (fd : Syntax.Ast.funcdef) =
  let filled = match !Semantic.Infer.last with
    | Some r ->
      List.concat_map (fun (ff : Semantic.Infer.fn_fill) -> match ff.forms with fm :: _ -> List.map fst fm.locals | [] -> []) r.fns
      @ List.map (fun (v : Semantic.Infer.var_fill) -> v.vloc) r.vars
    | None -> [] in
  let names = ref [] in
  let rec go (l : Syntax.Ast.stmt list) =
    List.iter (fun (st : Syntax.Ast.stmt) -> match[@warning "-4"] st.s with
        | AnnAssign ({ desc = Name n; _ }, _, _, _) when not (List.mem st.sloc filled) -> names := n :: !names
        | For (_, _, a, b) | While (_, a, b) | If (_, a, b) -> go a; go b
        | With (_, a) -> go a
        | Try (a, hs, b, c) -> go a; List.iter (fun (h : Syntax.Ast.handler) -> go h.hbody) hs; go b; go c
        | Match (_, cases) -> List.iter (fun (c : Syntax.Ast.match_case) -> go c.mbody) cases
        | _ -> ()) l in
  go fd.body;
  !names

let unit_ast = function UFunc f | UVal (FClo f | FRef f) -> f.fast | UMeth m | UInit m -> m.mast

(* The source as inference found it (Infer.last): the function's own definition, before the
   hints it wrote in *)
let source_fill u : Semantic.Infer.fn_fill option =
  match !Semantic.Infer.last with
  | None -> None
  | Some r ->
    (* a function by its definition's place (a nested one's qual has its outer's name) *)
    let at (f : func) (ff : Semantic.Infer.fn_fill) = ff.fu.cname = f.fmod && ff.fstmt.sloc.line = f.floc_.line && ff.fdef.fname = f.name in
    let by_qual (ff : Semantic.Infer.fn_fill) = ff.qual = unit_qual u in
    match u with
    | UFunc f | UVal (FClo f | FRef f) ->
      let f = base_func f in
      (match List.find_opt (at f) r.fns with
       | Some ff -> Some ff
       | None -> (match u with UFunc _ -> List.find_opt by_qual r.fns | UMeth _ | UInit _ | UVal _ -> None))
    | UMeth _ | UInit _ -> List.find_opt by_qual r.fns

(* A lambda's parameters and result are never annotated *)
let source_def u : Syntax.Ast.funcdef option =
  match[@warning "-4"] source_fill u, u with
  | Some ff, _ -> Some ff.fdef
  | None, (UFunc f | UVal (FClo f)) when f.name = "lambda" -> Some f.fast
  | None, _ -> None

(* The source's parameters, as the slice's function takes them: an __init__'s without self (the
   slice's makes the object itself) *)
let source_params u (fd : Syntax.Ast.funcdef) =
  let ps = fd.fargs.posonlyargs @ fd.fargs.args in
  match u with UInit _ -> (match ps with _ :: r -> r | [] -> []) | UFunc _ | UMeth _ | UVal _ -> ps

(* The parameters and return type the source leaves unannotated: holes, as the locals' (a
   method's self never: it is its class) *)
let sig_holes u (fn : F.func) : bool list * bool =
  let none = (List.map (fun _ -> false) fn.fparams, false) in
  match source_def u with
  | None -> none
  | Some fd ->
    let ps = source_params u fd in
    (* a function value's object first: never a hole *)
    let env = match u with UVal _ -> [ false ] | UFunc _ | UMeth _ | UInit _ -> [] in
    if fd.fargs.vararg <> None || fd.fargs.kwonlyargs <> [] || fd.fargs.kwarg <> None || List.length env + List.length ps <> List.length fn.fparams then none
    else
      let self = match u with UMeth _ -> true | UFunc _ | UInit _ | UVal _ -> false in
      (env @ List.mapi (fun k (x : Syntax.Ast.arg) -> x.annotation = None && not (self && k = 0)) ps,
       fd.returns = None && (match u with UInit _ -> false | UFunc _ | UMeth _ | UVal _ -> true))

(* Types equal, any two type parameters taken as one (inference numbers its own by position) *)
let rec same_ty (a : F.ty) (b : F.ty) =
  match[@warning "-4"] (a, b) with
  | F.TParam _, F.TParam _ -> true
  | F.TList a, F.TList b -> same_ty a b
  | F.TDict (a1, a2), F.TDict (b1, b2) -> same_ty a1 b1 && same_ty a2 b2
  | F.TTuple xs, F.TTuple ys -> List.length xs = List.length ys && List.for_all2 same_ty xs ys
  | F.TUnion xs, F.TUnion ys ->
    List.length xs = List.length ys && List.for_all (fun x -> List.exists (same_ty x) ys) xs && List.for_all (fun y -> List.exists (same_ty y) xs) ys
  | _ -> a = b

let rec has_param (t : F.ty) =
  match[@warning "-4"] t with
  | F.TParam _ -> true
  | F.TList a -> has_param a
  | F.TDict (a, b) -> has_param a || has_param b
  | F.TTuple xs | F.TUnion xs -> List.exists has_param xs
  | _ -> false

(* The calls the functions outside the slice make of those inside, each argument typed by the
   compiler (None where the slice has no such type): what inference cannot see, given *)
let unit_binding = function
  | UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
  | UMeth m | UInit m -> Option.value (List.assq_opt m !meth_binding) ~default:[]
  | UVal (FClo _) -> []

let given_calls env all inside : F.event list =
  let arg_ty (t : Hir.ty) = try Some (F.of_ty (ty env t)) with Outside _ -> None in
  List.concat_map (fun u ->
      let outside_unit = index_of ( == ) u inside = None in
      tsubst := unit_binding u;
      List.concat_map (fun x ->
          fold_expr (fun acc (e : expr) ->
              (* each callee, with what each argument is typed *)
              let callee = match[@warning "-4"] e.e with
                (* calls the slice translates: seen by inference itself where the caller is inside *)
                | Call (Func f, args, _) when outside_unit -> Some (UFunc f, List.map (fun (a : expr) -> a.ty) args)
                | Call (Generic (f, tys), args, _) when outside_unit && mono_copy f (List.map sub_ty tys) <> None ->
                  Some (UFunc (Option.get (mono_copy f (List.map sub_ty tys))), List.map (fun (a : expr) -> a.ty) args)
                | Call (Method m, args, _) when outside_unit -> Some (UMeth (norm_meth m [] args), List.map (fun (a : expr) -> a.ty) args)
                | Call (GenericMethod (m, tys), args, _) when outside_unit -> Some (UMeth (norm_meth m tys args), List.map (fun (a : expr) -> a.ty) args)
                | Call (Ctor (c, _), args, _) when outside_unit ->
                  Option.map (fun m -> (UInit m, List.map (fun (a : expr) -> a.ty) args)) (init_of (made_cls e c))
                (* calls no caller shows as one: an operator's method, `==` of a class with __eq__,
                   a function passed as a value (called as its Callable type says) *)
                | Operator (_, _, m, a, b) -> Some (UMeth m, [ a.ty; b.ty ])
                | Compare ((Eq | NotEq), ({ ty = TClass c; _ } as a), b) ->
                  Option.map (fun m -> (UMeth m, [ a.ty; b.ty ])) (own_method (norm_cls c) "__eq__")
                (* (where the slice has the value's kind, inference sees its calls) *)
                | FuncRef f when unit_index env (UVal (FRef f)) = None -> (match[@warning "-4"] e.ty with TFunc (ps, _) -> Some (UFunc f, ps) | _ -> None)
                | _ -> None in
              match callee with
              | Some (cu, tys) -> (
                match unit_index env cu with
                | Some i -> F.ECall (i, List.map arg_ty tys) :: acc
                | None -> acc)
              | None -> acc) [] x)
        (block_exprs (unit_body u))
      (* super().__init__(args): a call of the base's __init__ (inlined in the subclass's) *)
      @ (let acc = ref [] in
         List.iter (iter_stmt (fun (s : stmt) -> match[@warning "-4"] s.s with
             | BaseInit (bm, args, _) -> (
               match unit_index env (UInit bm) with
               | Some i -> acc := F.ECall (i, List.map (fun (a : expr) -> arg_ty a.ty) args) :: !acc
               | None -> ())
             (* a field set outside the slice: a store inference sees as the compiler types it *)
             | SetField (o, c, f, x) when index_of ( == ) u inside = None -> (
               let c = recv_cls o c in
               match cls_index env c, field_index env c f with
               | ci, fi -> acc := F.EField (ci, fi, arg_ty x.ty) :: !acc
               | exception Outside _ -> ())
             | _ -> ())) (unit_body u);
         List.rev !acc)) all

let inference (p : program) : (unit_ * inferred) list =
  let { all; env; inside; fp } = slice ~opq:3 p in
  let sg = F.sigs fp in
  let given = given_calls env all inside in
  (* every function of the slice, its parameters, return type and locals left to inference
     where the source leaves them *)
  (* a cell made outside the slice, or set there: what the compiler types its local *)
  let given = given @ List.concat_map (fun (v : var) ->
      let owner = List.assoc_opt v.vid !cell_owner in
      if List.exists (fun u -> Some (unit_name u) = owner) inside then []
      else match ty env v.vty with
        | t -> [ F.EField (cell_index env v, 0, Some (F.of_ty t)) ]
        | exception Outside _ -> []) !cell_list in
  let infos = List.map2 (fun u (fn : F.func) ->
      ignore (unit_fn env u);
      let names = !last_names and written = annotated (unit_ast u) in
      let np = List.length fn.fparams in
      let hole k = match List.assoc_opt (np + k) names with
        | Some n -> not (List.mem n written)
        | None -> false in
      let pholes, rhole = sig_holes u fn in
      let pf = { F.pparams = List.map2 (fun h t -> if h then None else Some t) pholes fn.fparams;
                 pextra = List.mapi (fun k t -> if hole k then None else Some t) fn.fextra;
                 pret = (if rhole then None else Some fn.fret); pbody = fn.fbody } in
      (names, np, pholes, rhole, pf)) inside fp.funcs in
  let pfs = List.map (fun (_, _, _, _, pf) -> pf) infos in
  (* the classes' fields left to inference: a field the compiler's inference writes a hint for
     (in a method of the class declaring it), and every cell's *)
  let hint_of (c : cls) (f : field) =
    let unit q = class_text c ^ String.sub q (String.length c.cname) (String.length q - String.length c.cname) in
    Option.map unit (match !Semantic.Infer.last with
    | Some r -> (
      match List.find_opt (fun (v : Semantic.Infer.var_fill) -> v.vtarget = "self." ^ f.fname && String.starts_with ~prefix:(c.cname ^ ".") v.vqual) r.vars with
      | Some v -> Some v.vqual
      (* in a function whose signature inference fills too: a hint of its form, at the
         statement that first sets the field *)
      | None ->
        List.find_map (fun (ff : Semantic.Infer.fn_fill) ->
            match ff.forms with
            | fm :: _ when String.starts_with ~prefix:(c.cname ^ ".") ff.qual
                           && List.exists (fun ((l : Syntax.Ast.loc), _) -> l.line = f.floc.line) fm.locals -> Some ff.qual
            | _ -> None) r.fns)
    | None -> None) in
  let rec owned (c : cls) = (match c.base with Some b -> owned b | None -> []) @ List.map (fun f -> (c, f)) c.fields in
  let nh = List.length env.classes and nf = List.length !fv_list in
  (* each hole: its class and field number, the unit a difference is told of, its name *)
  let holes = ref [] in
  let pcl = List.mapi (fun ci ftys ->
      if ci < nh then
        List.mapi (fun fi ((c, f), t) -> match hint_of c f with
            | Some q -> holes := (ci, fi, q, "self." ^ f.fname) :: !holes; None
            | None -> Some t) (List.combine (owned (List.nth env.classes ci)) ftys)
      else if ci < nh + nf then List.map Option.some ftys
      else begin
        let v = List.nth !cell_list (ci - nh - nf) in
        holes := (ci, 0, Option.value (List.assoc_opt v.vid !cell_owner) ~default:"", v.vname) :: !holes;
        [ None ]
      end) fp.classes in
  let holes_of = List.rev !holes in
  (* the unions of classes a type may be (Inference.v, hierarchy), smallest first: each class's
     with subclasses, and each kind of function value's (the kinds of its Callable type) *)
  let hier =
    List.filter_map (fun (c : cls) ->
        if c.subclasses = [] then None
        else try Some (Some (cls_index env c), List.map (fun d -> cls_index env d) (subtree c)) with Outside _ -> None) env.classes
    @ List.filter_map Fun.id (List.mapi (fun i (_, t) -> match fv_kinds env t with
        | [] | [ _ ] -> None
        | ks -> Some (Some (nh + i), ks)
        | exception Outside _ -> None) !fv_list)
    |> List.stable_sort (fun (_, a) (_, b) -> compare (List.length a) (List.length b)) in
  let solve given =
    let cl = F.infer_classes hier pcl given pfs in
    (cl, F.infer_program hier cl given pfs, F.call_sigs hier cl given pfs) in
  let (_, _, seen) as first = solve given in
  (* a function value no call inference sees is of (a key given to sorted()): called as its
     Callable type says *)
  let unseen = List.concat (List.mapi (fun i u -> match u with
      | UVal kind when List.exists has_param (fst (List.nth seen i)) -> (
        match[@warning "-4"] List.find_opt (fun (k, _) -> same_fv k kind) !fv_list with
        | Some (_, TFunc (ps, _)) -> (
          match List.map (fun t -> Some (F.of_ty (ty env t))) ps with
          | ps -> [ F.ECall (i, None :: ps) ]
          | exception Outside _ -> [])
        | _ -> [])
      | UFunc _ | UMeth _ | UInit _ | UVal _ -> []) inside) in
  let cl', results, found = if unseen = [] then first else solve (given @ unseen) in
  let field_diff q = List.find_map (fun (ci, fi, q', n) ->
      if q' <> q then None
      else
        let a = List.nth (List.nth cl' ci) fi and b = List.nth (List.nth fp.classes ci) fi in
        if same_ty a b then None else Some (Printf.sprintf "%s: %s, the compiler's %s" n (ty_text env.classes a) (ty_text env.classes b))) holes_of in
  let field_holes q = List.length (List.filter (fun (_, _, q', _) -> q' = q) holes_of) in
  List.map (fun u ->
      match index_of ( == ) u inside with
      | None -> (u, Infer_outside (match unit_fn env u with _ -> "?" | exception Outside why -> why))
      | Some i when not (F.check_func fp.classes sg (List.nth fp.funcs i)) ->
        (* the compiler's own types rejected (--formal's verdict): nothing to compare *)
        (u, Infer_outside "rejected by the verified checker with its opaque parts")
      | Some i ->
        let fn = List.nth fp.funcs i and names, np, pholes, rhole, pf = List.nth infos i in
        let pnames = match source_def u with Some fd -> List.map (fun (x : Syntax.Ast.arg) -> x.name) (source_params u fd) | None -> [] in
        let holes = List.length (List.filter Option.is_none pf.pextra) + List.length (List.filter Fun.id pholes) + (if rhole then 1 else 0) in
        let fps, fr = List.nth found i in
        (* a parameter no call constrains (one the slice leaves out as an opaque part), where the
           compiler's did *)
        let unconstrained = List.filter_map (fun ((h, n), (a, b)) -> if h && has_param a && not (has_param b) then Some (n, ty_text env.classes b) else None)
            (List.combine (List.combine pholes (List.filteri (fun k _ -> k < List.length pholes) (pnames @ List.map (fun _ -> "?") pholes)))
               (List.combine fps fn.fparams)) in
        if unconstrained <> [] then (u, Infer_failed (List.map (fun (n, t) -> (n, Unseen_param, t)) unconstrained))
        else
          match List.nth results i with
          | None ->
            let alone k = { F.eparams = fn.fparams; eret = fn.fret; ebody = fn.fbody;
                            eextra = List.mapi (fun j t -> if j = k then None else Some t) fn.fextra } in
            let culprits = List.filter_map (fun (k, o) ->
                if o = None && F.infer_check_func hier fp.classes sg (alone k) = None then Option.map (fun n -> (n, Local_hole, ty_text env.classes (List.nth fn.fextra k))) (List.assoc_opt (np + k) names) else None)
                (List.mapi (fun k o -> (k, o)) pf.pextra) in
            (u, Infer_failed culprits)
          | Some g ->
            let slot name a b = if same_ty a b then None
              else Some (Printf.sprintf "%s: %s, the compiler's %s" name (ty_text env.classes a) (ty_text env.classes b)) in
            let diff = List.find_map Fun.id
                (List.mapi (fun k (a, b) -> slot (match List.nth_opt pnames k with Some n -> n | None -> "a parameter") a b) (List.combine g.fparams fn.fparams)
                 @ [ slot "the return type" g.fret fn.fret ]
                 @ List.mapi (fun k (a, b) -> slot (Option.value (List.assoc_opt (np + k) names) ~default:"a hidden local") a b) (List.combine g.fextra fn.fextra)) in
            let diff = match diff with Some d -> Some d | None -> field_diff (unit_name u) in
            match diff with
            | Some d -> (u, Infer_different d)
            | None when g.fbody <> fn.fbody && not (List.exists has_param (g.fparams @ [ g.fret ])) -> (u, Infer_different "a list literal's element type")
            | None -> (u, Infer_same (holes + field_holes (unit_name u)))) all

(* What the compiler's inference filled, by the definition it filled it in (its module, its
   name; "" the module's own variables): how many types, whatever became of them here *)
let fills () : ((string * string) * int) list =
  match !Semantic.Infer.last with
  | None -> []
  | Some r ->
    let each =
      List.map (fun (ff : Semantic.Infer.fn_fill) ->
          ((ff.fu.cname, ff.qual), match ff.forms with
            | fm :: _ -> List.length fm.params + (if fm.ret = None then 0 else 1) + List.length fm.locals
            | [] -> 0)) r.fns
      @ List.map (fun (v : Semantic.Infer.var_fill) -> ((v.vu.cname, v.vqual), 1)) r.vars in
    List.fold_left (fun acc (q, n) ->
        if n = 0 then acc
        else match List.assoc_opt q acc with
          | Some m -> (q, m + n) :: List.remove_assoc q acc
          | None -> (q, n) :: acc) [] each |> List.rev

let unit_module = function
  | UFunc f | UVal (FClo f | FRef f) -> f.fmod
  | UMeth m | UInit m -> m.mcls.cmod

(* The definition of a unit, as [fills] names it *)
let unit_fill_key u = match source_fill u with
  | Some ff -> (ff.fu.cname, ff.qual)
  | None -> (unit_module u, unit_qual u)

(* The definitions the compiler's inference filled that the verified inference does not type:
   those with a unit it does not type the same, and those with none (a class outside the
   slice, a module's variables). *)
let unverified_fills (vs : (unit_ * inferred) list) : ((string * string) * int) list =
  let keyed = List.map (fun (u, v) -> (unit_fill_key u, v)) vs in
  List.filter (fun (q, _) ->
      match List.filter (fun (q', _) -> q' = q) keyed with
      | [] -> true
      | l -> List.exists (fun (_, v) -> match v with Infer_same _ -> false | Infer_failed _ | Infer_different _ | Infer_outside _ -> true) l) (fills ())

let inference_report (p : program) : string list * bool =
  let vs = inference p in
  let line (u, v) = unit_name u ^ ": " ^ match v with
    | Infer_same 0 -> "nothing to infer"
    | Infer_same n -> Printf.sprintf "inferred the same (%d hole%s)" n (if n = 1 then "" else "s")
    | Infer_failed [] -> "not inferred (outside the verified inference)"
    | Infer_failed xs ->
      "not inferred (outside the verified inference: "
      ^ String.concat ", " (List.map (fun (n, c, _) -> match c with Local_hole -> n | Unseen_param -> n ^ " (no call seen)") xs) ^ ")"
    | Infer_different d -> "DIFFERENT: " ^ d
    | Infer_outside why -> "outside the slice (" ^ why ^ ")"  in
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  let summary = Printf.sprintf "formal inference: %d the same (%d with holes inferred), %d not inferred, %d different, %d outside the slice"
      (n (function Infer_same _ -> true | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_same k -> k > 0 | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_failed _ -> true | (Infer_same _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_different _ -> true | (Infer_same _ | Infer_failed _ | Infer_outside _) -> false))
      (n (function Infer_outside _ -> true | (Infer_same _ | Infer_failed _ | Infer_different _) -> false)) in
  let bad = n (function Infer_different _ -> true | (Infer_same _ | Infer_failed _ | Infer_outside _) -> false) in
  let left = unverified_fills vs in
  let left_line ((m, q), k) = Printf.sprintf "left to the compiler's inference: %s (%d type%s)" (if q = "" then "the variables of module " ^ m else q) k (if k = 1 then "" else "s") in
  (List.map line vs @ List.map left_line left @ [ summary ], bad = 0)

(* The definition statement of a unit, as inference found it (where its errors point) *)
let def_loc u =
  match !Semantic.Infer.last with
  | Some r -> (
    match List.find_opt (fun (ff : Semantic.Infer.fn_fill) -> ff.qual = unit_qual u) r.fns with
    | Some ff -> ff.fstmt.sloc
    | None -> Syntax.Ast.no_loc)
  | None -> Syntax.Ast.no_loc

(* Where a name of [fd] is first given a value: its parameter, else its first assignment *)
let name_loc (fd : Syntax.Ast.funcdef) n =
  let params = fd.fargs.posonlyargs @ fd.fargs.args in
  match List.find_opt (fun (x : Syntax.Ast.arg) -> x.name = n) params with
  | Some x -> Some x.aloc
  | None ->
    let rec find (l : Syntax.Ast.stmt list) =
      List.find_map (fun (st : Syntax.Ast.stmt) -> match[@warning "-4"] st.s with
          | Assign (ts, _) when List.exists (fun (t : Syntax.Ast.expr) -> t.desc = Name n) ts -> Some st.sloc
          | AnnAssign ({ desc = Name m; _ }, _, _, _) | AugAssign ({ desc = Name m; _ }, _, _) when m = n -> Some st.sloc
          | For ({ desc = Name m; _ }, _, _, _) when m = n -> Some st.sloc
          | For (_, _, a, b) | While (_, a, b) | If (_, a, b) -> (match find a with Some l -> Some l | None -> find b)
          | With (_, a) -> find a
          | Try (a, hs, b, c) -> List.find_map find (a :: List.map (fun (h : Syntax.Ast.handler) -> h.hbody) hs @ [ b; c ])
          | _ -> None) l in
    find fd.body

(* --verified-infer: the types of what the source leaves unannotated, in each function of the
   slice, are the verified inference's (Inference.v, infer_program_sound), which must give them;
   the functions outside the slice keep the compiler's inference. An error where it gives none,
   in the compiler's words: which name, and the hint that settles it. Returns how many functions
   it typed and how many it left to the compiler's inference. *)
let verified_inference (p : program) : int * int =
  let vs = inference p in
  List.iter (fun (u, v) ->
      let at = def_loc u in
      match v with
      | Infer_same _ | Infer_outside _ -> ()
      | Infer_different d ->
        Syntax.Diag.error at "%s: the verified inference types it otherwise than the compiler's inference (%s): a bug of the compiler; write the hints" (unit_name u) d
      | Infer_failed [] ->
        (* the signature the compiler's inference wrote, as --show-inferred prints it *)
        let written = match !Semantic.Infer.last with
          | Some r ->
            let q = "def " ^ unit_qual u in
            let find l =
              let n = String.length l and m = String.length q in
              let rec go k = if k + m >= n then None else if String.sub l k m = q && (l.[k + m] = '(' || l.[k + m] = '[') then Some k else go (k + 1) in
              go 0 in
            List.find_map (fun l -> Option.map (fun k -> String.sub l k (String.length l - k)) (find l)) (Semantic.Infer.report r)
          | None -> None in
        Syntax.Diag.error at "%s: the verified inference finds no types for its unannotated names that the checker accepts; write their hints%s" (unit_name u)
          (match written with Some d -> " (the compiler's inference's: " ^ d ^ ")" | None -> "")
      | Infer_failed ((n, c, t) :: _) ->
        let loc = match source_def u with Some fd -> Option.value (name_loc fd n) ~default:at | None -> at in
        match c with
        | Unseen_param ->
          Syntax.Diag.error loc "parameter %s of %s: no call the verified inference sees gives it a type (its calls are through a function value, an operator or a generic function); write its hint (%s: %s, the compiler's inference's)" n (unit_name u) n t
        | Local_hole ->
          Syntax.Diag.error loc "%s in %s: the verified inference finds no type for it that the checker accepts; write its hint (%s: %s = ..., the compiler's inference's)" n (unit_name u) n t)
    vs;
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  (n (function Infer_same k -> k > 0 | Infer_failed _ | Infer_different _ | Infer_outside _ -> false),
   n (function Infer_outside _ -> true | Infer_same _ | Infer_failed _ | Infer_different _ -> false))

(* -- the interpreter ----------------------------------------------------------------- *)

(* A printed value's text: str()'s, as the verified interpreter defines it (Semantics.text). *)
let show (v : F.value) = match F.text v with Some cps -> utf_8 cps | None -> "<object>"


(* What the program printed, newest last. *)
let printed (h : F.heap) = List.rev_map (fun vs -> String.concat " " (List.map show vs)) h.out

type run = Finished of string list | Raised of string list * string | Not_run of string

(* Runs the program's start (its initialisation and main), or its main, through the verified
   interpreter: what it printed, and the exception it ended with. The functions inside the
   slice are checked first, so the interpreter cannot get stuck. *)
let run (p : program) : run =
  let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
    | Some f -> Some f
    | None -> p.root.main in
  match entry with
  | None -> Not_run "the program has nothing to run"
  | Some f ->
    let sl = slice ~run:true p in
    (match unit_index { sl.env with funcs = sl.inside } (UFunc f) with
     | None ->
       (* the reasons at the bottom: the functions outside for themselves, not for a call *)
       let env = { sl.env with funcs = sl.inside } in
       let whys = List.filter_map (fun u ->
           if List.memq u sl.inside then None
           else match unit_fn env u with
             | _ -> None
             | exception Outside why ->
               if String.starts_with ~prefix:"a call of" why then None else Some (unit_name u ^ ": " ^ why)) sl.all in
       let why = match unit_fn env (UFunc f) with _ -> "?" | exception Outside why -> why in
       Not_run (Printf.sprintf "%s is outside the slice (%s)%s" f.name why
                  (String.concat "" (List.map (fun w -> "
  " ^ w) whys)))
     | Some i ->
       match F.call sl.fp F.no_opq max_int i [] F.empty_heap with
         | F.Ok (_, h) -> Finished (printed h)
         | F.Exn (x, h) -> Raised (printed h, exc_name x)
         | F.Halt (_, _) -> Not_run "a fatal error"
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck: the interpreter met a value it cannot use here")
