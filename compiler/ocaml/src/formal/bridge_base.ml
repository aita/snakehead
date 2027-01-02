(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): types, classes, the built-ins that the slice has, and the function that is being
   translated. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
module F = Formal_hir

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

(* The program's own exception classes, by number. An exception's class as a raise set, a claim, a
   `raise` and an `except` clause name it: a built-in one, or any object of the program's class and of
   those below it (XClass: its own classes, itself first, and its built-in base). *)
let user_excs : cls list ref = ref []
let user_exc (c : cls) =
  match List.find_index (( == ) c) !user_excs with
  | Some i -> i
  | None -> user_excs := !user_excs @ [ c ]; List.length !user_excs - 1
let class_exc (c : cls) =
  let rec up (c : cls) = match exc_of c with
    | x -> ([], x)
    | exception Outside _ ->
      let ids, b = (match c.base with Some b -> up b | None -> ([], F.XB 0)) in
      (user_exc c :: ids, b) in
  match up c with [], x -> x | ids, b -> F.XClass (ids, b)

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
   object: one for the objects on the heap, [heap_site], and one more for each allocation site
   the compiler places in a frame, so that the escape check sees that site's object where it is
   made and in the function that holds it. *)
type unit_ = UFunc of func | UMeth of meth | UInit of meth * int | UVal of fv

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
   functions of concrete types, one per combination; the checker's own (Check_bodies.monomorphise), or,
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

(* Those left out by the limits of find_insts, which the slice then has no function for *)
let insts_beyond : string list ref = ref []
let beyond name tys =
  let n = name ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]" in
  if not (List.mem n !insts_beyond) then insts_beyond := n :: !insts_beyond

let mono_new (f : func) =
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

let mono_of (f : func) =
  match List.assq_opt f !made with
  | Some ms -> Some ms
  | None ->
    let r = mono_new f in
    Option.iter (fun ms -> made := (f, ms) :: !made) r;
    r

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
  | UInit (m, _) -> m.mcls.cname ^ ".__init__"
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
  | UInit (m, _) -> class_text m.mcls ^ ".__init__"
  | UFunc g -> (
    match List.assq_opt g !mono_copies with
    | Some (_, tys) -> unit_qual u ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]"
    | None -> unit_qual u)
  | UVal _ -> unit_qual u

let same_unit a b =
  match (a, b) with
  | UFunc f, UFunc g -> f == g
  | UMeth m, UMeth n -> m == n
  | UInit (m, a), UInit (n, b) -> m == n && a = b
  | UVal a, UVal b -> same_fv a b
  | (UFunc _ | UMeth _ | UInit _ | UVal _), (UFunc _ | UMeth _ | UInit _ | UVal _) -> false

(* While a generic function is translated once, its type parameters abstract (Generic.v, gen_ok):
   the generic functions so translated (a method of a generic class, or its __init__, is one of
   the class's type parameters too), how many functions the program has beside them, and the
   calls of generic functions found so far, each with its type arguments. The k-th call is of the
   function numbered k after the program's. None otherwise.

   A type the slice has no rules for that names a type parameter (Iterator[T]) is a parameter
   more of the function: abstract in its body, and what it becomes (Iterator[int]) in an instance.
   An instance of a generic class that names one (Box[T]) is a class of the function's own,
   numbered after the program's [before_classes], and in an instance the program's Box[int].
   [own]: those of the function being translated; [known]: each function's, as last found.

   A union with a type parameter in it (T | None) is a union of an abstract type; where T is a
   class or a union itself, the instance's (one union of all the members) is not that one with T's type put
   in. A function with such an instance is translated [whole]: the union a parameter more, like
   Iterator[T], and what tells its members apart an opaque part. *)
type own = {
  derived : (string * ty) list;  (* each with its name in the numbering (abs_index's) *)
  rows : (cls * ty list) list;   (* the generic class, its type arguments *)
}
type entries = {
  gens : unit_ list;
  before : int;
  before_classes : int;
  known : (unit_ * own) list;
  whole : bool;
  mutable calls : (int * (F.binding * int list)) list;
  mutable own : own;
}
let entries : entries option ref = ref None

(* A generator's unit is its body's run from its first step to its end (or an async function's),
   which no call of the generator is: that makes the object *)
let is_generator u = match u with
  | UFunc f | UVal (FClo f | FRef f) -> f.generator <> None
  | UMeth _ | UInit _ -> false

let generic_index (u : unit_) = match !entries with
  | Some e -> index_of same_unit u e.gens
  | None -> None

(* No type parameter in [t], nor a generic class as its own methods name it *)
let concrete (t : ty) =
  let found = ref false in
  let rec go t = match[@warning "-4"] t with
    | TVar _ -> found := true; t
    | TClass c when c.origin = None && c.tparams <> [] -> found := true; t
    | t -> Semantic.Types.map_ty go t in
  ignore (go t);
  not !found

let whole_union (t : ty) = match[@warning "-4"] !entries, t with
  | Some { whole = true; _ }, (TOptional _ | TUnion _) -> not (concrete t)
  | _, _ -> false

let known_own known u = match List.find_opt (fun (v, _) -> same_unit u v) known with
  | Some (_, o) -> o
  | None -> { derived = []; rows = [] }

(* The type arguments of a generic class as a type names it (in its own methods, its parameters) *)
let class_args (c : cls) = match c.origin with
  | Some _ -> c.targs
  | None -> List.map (fun (p : Syntax.Ast.type_param) -> TVar p.tname) c.tparams

(* The type parameters of a generic function; a method's: its class's, then its own *)
let unit_tparams u : Syntax.Ast.type_param list = match u with
  | UFunc f | UVal (FClo f | FRef f) -> f.fast.type_params
  | UMeth m | UInit (m, _) -> (generic_of m.mcls).tparams @ m.mast.type_params

(* What follows a match that covers every value, or a `while True` with no `break`, is not reached, as
   the compiler says: how a function is asked for whether that alone keeps the checker from accepting
   it (unseen, below) *)
let no_way_past = ref false

(* The allocation site of an object an __init__'s function makes for the heap: none of the
   compiler's *)
let heap_site = -1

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
  (* a class's typing.Self is the class *)
  let c = if c.cself && c.targs = [] then generic_of c else c in
  let tys = match c.origin with
    | Some _ -> List.map sub_ty c.targs
    | None -> List.map (fun (p : Syntax.Ast.type_param) -> sub_ty (TVar p.tname)) c.tparams in
  if tys = [] then c else Option.value (class_copy (generic_of c) tys) ~default:c

(* The type a value has where it comes from (a local, a field, an element, a call): the HIR gives a
   value of a bounded type parameter (S: Shape) its bound's type where the body uses it so *)
let own_ty (x : expr) : ty =
  let member (o : expr) (g : cls) t = match[@warning "-4"] o.ty with
    | TClass d when generic_of d == generic_of g -> Semantic.Types.member_ty d t
    | _ -> t in
  match[@warning "-4"] x.e with
  | Local v -> v.vty
  | Field (o, c, f) -> member o c f.fty
  | Index (l, _) -> (match[@warning "-4"] l.ty with TList t -> t | _ -> x.ty)
  | Call (Generic (f, tys), _, _) when List.length tys = List.length f.fast.type_params ->
    let own = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) f.fast.type_params tys in
    let rec put t = match[@warning "-4"] t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Semantic.Types.map_ty put t in
    put f.fsig.ret
  | Call (Method m, o :: _, _) -> member o m.mcls m.msig.ret
  | _ -> x.ty

(* A value of a type parameter read as its bound; in an instance's body whose types are put in
   already (sub_expr), a value of the class that fills the parameter *)
let as_bound (x : expr) = match[@warning "-4"] own_ty x, x.ty with
  | TVar _, TVar _ -> false
  | TVar _, t -> not (equal_ty t (own_ty x))
  | TClass d, TClass c when !tsubst <> [] && d != c && d.ckind = CKPlain -> c.ckind = CKProtocol || subclass d c
  | _ -> false

(* The class a member is read of: where that is a generic class, the instance [o] is of *)
let recv_cls (o : expr) (c : cls) =
  if (generic_of c).tparams = [] then
    (* a value of a bounded type parameter used as its bound: of the instance's class *)
    match[@warning "-4"] (if as_bound o then sub_ty (own_ty o) else TNone) with
    | TClass d when d.tparams = [] && d.origin = None -> d
    | _ -> c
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

(* A generic class's instance that names type parameters, in a generic function translated once *)
let own_class (c : cls) =
  !entries <> None && (generic_of c).tparams <> [] && not (List.for_all concrete (class_args c))

(* (a function whose classes have no end, by the fields of one another, is left out) *)
let own_row (e : entries) (c : cls) =
  let g = generic_of c and tys = class_args c in
  let same (g', k) = g' == g && same_tys k tys in
  if not (List.exists same e.own.rows) then begin
    if List.length e.own.rows >= 16 then outside "too many instances of generic classes";
    e.own <- { e.own with rows = e.own.rows @ [ (g, tys) ] }
  end;
  Option.get (index_of (fun f r -> f r) same e.own.rows)

(* The slice's shape for a generic class: with no base and no subclass *)
let generic_fits (g : cls) =
  g.tparams <> [] && g.origin = None && Option.is_none g.base && g.subclasses = [] && g.ckind = CKPlain
  && Option.is_none g.chost && not g.cbuiltin

let cls_index env (c : cls) =
  let c = norm_cls c in
  match !entries with
  | Some e when own_class c ->
    let g = generic_of c in
    if not (generic_fits g && class_fits { g with tparams = [] }) then outside "the class %s" c.cname;
    e.before_classes + own_row e c
  | Some _ | None ->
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

(* An abstract type: a type of the program the slice has no rules for (bytes, set[int], an Enum,
   a class it leaves out), taken as a type parameter of its own: any value, used only as itself
   and by opaque parts. Numbered apart from the type parameters inference makes itself (by a
   parameter's position), so that two different ones never pass for each other. *)
let abstract_from = 1_000_000
let abs_index n t = tvar_index ("\000" ^ n) t + abstract_from

(* The number of the parameter a type naming type parameters is, in a generic function
   translated once: under those of the types of no function (abstract_from) *)
let derived_index n t = tvar_index ("\000" ^ n) t

(* The bounded or constrained type parameters of the unit being sliced (def f[N: int], or its
   class's): used as their bound, so not abstract *)
let bounded : string list ref = ref []

let tvar_ty i =
  let i = if i >= abstract_from then i - abstract_from else i in
  Hashtbl.fold (fun _ (j, t) acc -> if i = j then Some t else acc) tvar_names None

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

(* An exception object of a built-in class, or a traceback: one abstract type for them all, so
   that one passes where a base class's is taken *)
let exc_object (t : ty) =
  match[@warning "-4"] t with
  | TClass c -> c.cbuiltin && subclass c Semantic.Exceptions.base_exc
  | TTraceback -> true
  | _ -> false

(* A `T | Any` (Hir.TMaybe) as the `T | None` it is held as *)
let as_held (t : ty) = match[@warning "-4"] t with TMaybe u -> or_none u | t -> t

(* A tuple[T, ...] that the compiler reads as a list where it is iterated, measured or indexed
   (Check's as_seq gives the expression that type): as the tuple a function returns, or a dict, a
   list or a field holds *)
let as_tuple (x : expr) =
  match[@warning "-4"] x.ty, x.e with
  | TList _, (Index ({ ty = TDict (_, (TTupleOf _ as t)) | TList (TTupleOf _ as t); _ }, _)
             | Call (Func { fsig = { ret = TTupleOf _ as t; _ }; _ }, _, _)
             | Call (Method { msig = { ret = TTupleOf _ as t; _ }; _ }, _, _)) -> { x with ty = t }
  | TList t, (Call (Generic ({ fsig = { ret = TTupleOf _; _ }; _ }, _), _, _)   (* (its item type, with the type arguments) *)
             | Call (GenericMethod ({ msig = { ret = TTupleOf _; _ }; _ }, _), _, _)) -> { x with ty = TTupleOf t }
  | _ -> x

(* The kind and element types of such a type *)
let tag_of (t : ty) =
  match[@warning "-4"] t with
  | TIter t -> Some ("Iterator", [ t ])
  (* a generator passes where an iterator is taken: what it is sent and returns is left out *)
  | TGen (y, _, _) -> Some ("Iterator", [ y ])
  | TTupleOf t -> Some ("tuple of", [ t ])
  | TSet t -> Some ("set", [ t ])
  | TFrozenSet t -> Some ("frozenset", [ t ])
  | TDictView (VKeys, k, v) -> Some ("dict_keys", [ k; v ])
  | TDictView (VValues, k, v) -> Some ("dict_values", [ k; v ])
  | TDictView (VItems, k, v) -> Some ("dict_items", [ k; v ])
  | _ -> None

let tag_index n = abs_index ("tag " ^ n) TNone

(* The kinds of function value of type [t], as class numbers: none (a type no value of the
   program has) or one whose captured values are outside the slice makes it outside too. *)
let rec fv_kinds env (t : ty) : int list =
  let ks = List.filter_map (fun (i, (k, t')) -> if equal_ty t t' then Some (i, k) else None)
      (List.mapi (fun i x -> (i, x)) !fv_list) in
  if ks = [] then outside "a function type no function value of the program has (%s)" (ty_name t);
  (* (for inference every field has a type, abstract at worst; a value may capture one of its
     own type) *)
  if env.opq <> 3 then List.iter (fun (_, k) -> ignore (fv_fields env k)) ks;
  List.map (fun (i, _) -> List.length env.classes + i) ks

(* A kind's fields: its captured values' types *)
and fv_fields env (k : fv) : F.ty list =
  match k with
  | FRef _ -> []
  | FClo f ->
    if List.exists (fun (v : var) -> v.vglobal <> None) f.captures then outside "a closure capturing a module variable";
    (* self first, where it reads it *)
    (match f.captures_self with Some c -> [ ty env (TClass c) ] | None -> [])
    @ List.map (fun (v : var) -> match[@warning "-4"] v.vty with
        | TFunc _ when env.opq <> 3 -> outside "a closure capturing a function value"
        | _ when v.boxed -> F.TClass (cell_index env v)
        | t -> ty env t) f.captures

(* With opaque parts (env.opq), a type outside the slice is an abstract one *)
and ty env (t : ty) : F.ty =
  let t = as_held (if !tsubst = [] then t else sub_ty t) in
  match if whole_union t then outside "a union with a type parameter" else ty_in env t with
  | t' -> t'
  | exception (Outside _ as out) -> if env.opq = 0 then raise out else abstract env t

and abstract env (t : ty) : F.ty =
  let t = as_held (sub_ty t) in
  let abs n t' = match !entries with
    | Some e when not (concrete t') ->
      if not (List.mem_assoc n e.own.derived) then e.own <- { e.own with derived = e.own.derived @ [ (n, t') ] };
      F.TParam (derived_index n t')
    | Some _ | None -> F.TParam (abs_index n t') in
  (* a union of the members' types, as its members pass where it is taken; a test of it the
     slice cannot express is an opaque part *)
  let union ts =
    let flat = List.concat_map (fun t -> match[@warning "-4"] ty env t with F.TUnion us -> us | F.TOptional c -> [ F.TClass c; F.TNone ] | u -> [ u ]) ts in
    let once = List.fold_left (fun acc t -> if List.mem t acc then acc else acc @ [ t ]) [] flat in
    match once with [ t ] -> t | _ -> F.TUnion once in
  match[@warning "-4"] t with
  | t when whole_union t -> abs (ty_name t) t
  | TOptional u -> union [ u; TNone ]
  | TUnion ts -> union ts
  (* read as its underlying type (Widen does nothing) *)
  | TLiteral (u, _) -> ty env u
  (* an object of a class outside the slice: of its hierarchy's one abstract type, so that a
     subclass's passes where a base's is taken *)
  | TClass c ->
    let rec root (c : cls) = match (generic_of c).base with Some b -> root b | None -> c in
    let r = root c in
    abs ("class " ^ r.cmod ^ "." ^ ty_name (TClass r)) (TClass r)
  (* a type object: a class's passes where its base's is taken *)
  (* (type[T] too: whatever T is) *)
  | TType _ | TExcType -> F.TParam (abs_index "a type object" t)
  | t -> abs (ty_name t) t

(* For inference, which compares types only, a set, an iterator, a generator or a dict's view is a
   list of tuples: the kind's own abstract tag, then its element types. What fills one (a set's
   add, a generator's yields) is then an append, so that its element types are inferred as a
   list's are, and two kinds never pass for each other. *)
and tagged env n ts = F.TList (F.TTuple (F.TParam (tag_index n) :: List.map (ty env) ts))

and ty_in env (t : ty) : F.ty =
  match t with
  | t when env.opq = 3 && exc_object t -> F.TParam (abs_index "exception object" (TClass Semantic.Exceptions.base_exc))
  | t when env.opq = 3 && tag_of t <> None -> let n, ts = Option.get (tag_of t) in tagged env n ts
  | TInt -> F.TInt
  | TBool -> F.TBool
  | TNone -> F.TNone
  | TStr -> F.TStr
  | TClass c when protocol_class c <> None ->
    let p = Option.get (protocol_class c) in
    F.TParam (abs_index ("Protocol " ^ p.cname) (TClass p))
  | TClass c when c.cself && c.targs = [] && (generic_of c).subclasses <> [] -> ty env (TClass (generic_of c))   (* (Self: any of them) *)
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
  | TDict (k, v) when env.opq = 3 -> F.TDict (ty env k, ty env v)
  | TDict _ -> outside "a dict whose keys are not ints or strs"
  | TTuple ts -> F.TTuple (List.map (ty env) ts)
  | TTupleOf _ -> outside "a tuple[T, ...] type"
  | ( TBytes
    | TByteArray
    | TArray _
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
    | TLiteral _ | TMaybe _ ) as t -> outside "the type %s" (ty_name t)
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
    | Some p when !entries = None -> F.TParam (abs_index ("Protocol " ^ p.cname) (TClass p))
    | Some _ | None ->
      if !entries = None && List.mem n !bounded then outside "a bounded or constrained type parameter";
      F.TParam (tvar_index n t))
  | TUnion ts ->
    let ks = List.concat_map member_kinds ts in
    if List.length (List.sort_uniq compare ks) <> List.length ks then
      outside "a union whose members a run-time test cannot tell apart";
    (* isinstance(True, int) holds in Python, the tag test does not: kept out *)
    if List.mem TInt ts && List.mem TBool ts then outside "a union of int and bool";
    F.TUnion (List.map (ty env) ts)

(* The type iterating a value of [t] gives *)
let element (t : ty) = match[@warning "-4"] t with
  | TList t | TIter t | TGen (t, _, _) | TSet t | TFrozenSet t | TTupleOf t | TDict (t, _) | TDictView (VKeys, t, _) | TDictView (VValues, _, t) -> Some t
  | TDictView (VItems, k, v) -> Some (TTuple [ k; v ])
  | TStr -> Some TStr
  | _ -> None

(* Whether the slice has the type itself, not an abstract one *)
let has_ty env t = not (whole_union (sub_ty t)) && match ty_in env (as_held (sub_ty t)) with _ -> true | exception Outside _ -> false

(* Whether a test at run time tells the members of a union apart: not one of a type the slice has
   no rules for, nor of a Protocol, which may be anything there *)
let told_apart env (t : ty) = match[@warning "-4"] sub_ty t with
  | TUnion ts -> List.for_all (fun m -> has_ty env m && (match m with TClass c -> protocol_class c = None | _ -> true)) ts
  | _ -> true

let field_index env (c : cls) (f : field) =
  ignore (cls_index env c);
  let c = norm_cls c in
  if own_class c then
    match index_of (fun (a : field) (b : field) -> a.fname = b.fname) f (generic_of c).fields with Some i -> i | None -> outside "the field %s" f.fname
  else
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
  | ClassObject _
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
  mutable gen : (int * ty) option;  (* a generator's yields (inference): the local they are gathered in *)
}

(* The unit being translated (whose shared locals' cells it makes) *)
let cur_unit = ref ""

(* The local a generator's yields are gathered in: a hole where its return type is *)
let yields_name = "\000yields"

(* A base's __init__'s parameter, in the function of a class below it *)
let base_param = "\000base"

(* A local the checker or the translation made, which no source could annotate: inference types
   it, but there is nothing to compare *)
let made_up n = n = yields_name || String.starts_with ~prefix:"$" n

(* What the generator being translated is declared to yield; a control of the checks says that each
   yields another type (snakehead-formal check --wrong-yield) *)
let yields : ty option ref = ref None
let wrong_yield = ref false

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

let plain_local env (ls : locals) (v : var) =
  match Hashtbl.find_opt ls.tbl v.vid with
  | Some i -> i
  | None ->
    ignore (ty env v.vty);
    let i = fresh_local ls v.vty in
    Hashtbl.add ls.tbl v.vid i;
    ls.names <- (i, v.vname) :: ls.names;
    i

let cell_local env (ls : locals) (v : var) =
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
        | t when env.opq = 3 -> F.X (F.XOpaque (ty env t, [], [], []), [])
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
    (* what the alternatives of a | pattern capture: declared with a value in the C++, and read only
       where one matched, by the compiler's word (its flag) *)
    if env.opq > 0 && env.opq < 3 && Semantic.Context.Hidden.is_capture v.vname then
      ls.pro <- ls.pro @ [ F.Assign (i, F.X (F.XOpaque (ty env v.vty, [], [], []), [])) ];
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
let printable (t : ty) = match t with TInt | TBool | TNone | TStr -> true | (TFloat | TBytes | TByteArray | TArray _ | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false

(* The arguments of a call: the slice evaluates them in parameter order. *)
let in_order order = order = List.init (List.length order) Fun.id

(* For the check of the raise sets: the operations that relations between values keep from raising (Semantic.Relations), by the operand
   the compiler's answer is about, which are then an opaque part that raises nothing. None: every operation may raise.
   Lifetime: a translation (safely) *)
let safe : (expr -> bool) option ref = ref None

let safely f k = Fun.protect ~finally:(fun () -> safe := None) (fun () -> safe := Some f; k ())

let is_safe answered (x : expr) = match !safe with Some f -> answered x && f x | None -> false

let safe_index = is_safe (fun l -> match Semantic.Relations.index l with Inside | Safe -> true | Kept _ -> false)

let safe_arith (op : Syntax.Ast.binop) = match[@warning "-4"] op with
  | FloorDiv | Mod -> is_safe Semantic.Relations.nonzero
  | LShift | RShift -> is_safe Semantic.Relations.nonnegative
  | _ -> fun _ -> false

(* an int operation, of the second operand [b] *)
let int_arith op (b : expr) x y =
  if safe_arith op b then F.X (F.XOpaque (F.TInt, [ F.TInt; F.TInt ], [], [ true; true ]), [ x; y ]) else F.Arith (binop op, x, y)

(* An expression over exception objects only: one's attribute, `is None` of one, a new one *)
let of_exception (x : expr) =
  let exc t = exc_object t || (match[@warning "-4"] t with TOptional t -> exc_object t | _ -> false) in
  exc x.ty
  || (match[@warning "-4"] x.e with IsNone (y, _) | NotNone (y, _) | Truth y -> exc y.ty | _ -> false)

(* The mark of an opaque part that gives back the value it is given, read as another type: its one
   operand not lent (the rest says nothing: there is no other operand). The escape check, whose
   theorem knows no types, is given the value itself in its place (same_values) *)
let same = [ false; true ]

(* Whether a value of type [t] can be no object, nor hold one that a frame may have *)
let rec no_object (t : ty) = match[@warning "-4"] t with
  | TInt | TBool | TNone | TStr | TFloat | TBytes | TEnum _ | TFixed _ | TLiteral _ -> true
  | TUnion ts -> List.for_all no_object ts
  | TOptional t -> no_object t
  | _ -> false

(* The compiler's word on an operand [y] of [x], outside the slice: that [x] only reads it. It is none
   of those [x] keeps, nor one it may give back (Escape's own lists), unless what [x] gives is no
   object. What a closure captures is kept, though no operand. *)
let lent_by (x : expr) (y : expr) =
  let open Semantic.Escape in
  not (List.exists (fun (z, _) -> z == y) (kept_operands x))
  && (no_object x.ty || not (List.memq y (gives_back x)))
  && (match[@warning "-4"] x.e with Closure _ -> false | _ -> true)

(* Whether [x] gives back the value of its one operand, read as another type (Escape.flows) *)
let passes_on (x : expr) = match Semantic.Escape.gives_back x with [ _ ] -> true | [] | _ :: _ :: _ -> false

(* Whether reading [y] once more gives the same object and does nothing else: a local, or a field of one *)
let rec read_again (y : expr) = match[@warning "-4"] y.e with
  | Local _ | Self -> true
  | Field (o, _, _) -> read_again o
  | _ -> (match Semantic.Escape.gives_back y with [ z ] -> read_again z | [] | _ :: _ :: _ -> false)

(* The compiler's raise set of a construct the slice takes as opaque: BaseException where it has
   a class the slice does not model (RecursionError and KeyboardInterrupt the slice never
   raises, as for a function's claim). *)
let slice_raises cs =
  let cs = Semantic.Effects.claimed_raises cs in
  List.sort_uniq compare (List.map class_exc cs)

(* The expressions of an instance that are a function where the generic code has a value of a type parameter (sub_expr),
   with that type: no built-in given one there calls it, as the generic code could give it any value.
   Lifetime: none, by the expression *)
let any_value : ty Semantic.Relations.Phys.t = Semantic.Relations.Phys.create 16

let opaque_raises (x : expr) =
  let plain (a : expr) = match Semantic.Relations.Phys.find_opt any_value a with Some ty -> { a with ty } | None -> a in
  let x = match[@warning "-4"] x.e with
    | Call ((Builtin _ as b), args, order) when List.exists (Semantic.Relations.Phys.mem any_value) args -> { x with e = Call (b, List.map plain args, order) }
    | _ -> x in
  slice_raises (Semantic.Effects.expr_raises x)

(* What an opaque part standing for a statement of these fields may raise: the compiler's set
   for it, or (the worst case) anything *)
let part_raises env (s : stmt) =
  if env.opq = 2 then slice_raises (Semantic.Effects.stmt_raises s) else [ exc_of Semantic.Exceptions.base_exc ]

(* An expression with [f] of each operand (Hir.children's) *)
let map_children f (x : expr) : expr =
  let fs = List.map f in
  let e = match x.e with
    | Call (c, xs, o) -> Call (c, fs xs, o)
    | And xs -> And (fs xs)
    | Or xs -> Or (fs xs)
    | ListLit xs -> ListLit (fs xs)
    | TupleLit xs -> TupleLit (fs xs)
    | Pack xs -> Pack (List.map (fun (y, spread) -> (f y, spread)) xs)
    | Chain (xs, ops) -> Chain (fs xs, ops)
    | Field (y, c, k) -> Field (f y, c, k)
    | Neg y -> Neg (f y)
    | Not y -> Not (f y)
    | ToFloat y -> ToFloat (f y)
    | Widen y -> Widen (f y)
    | ToUnion (i, y) -> ToUnion (i, f y)
    | WidenUnion y -> WidenUnion (f y)
    | UnionCast y -> UnionCast (f y)
    | UnionGet (y, i) -> UnionGet (f y, i)
    | IsInstance (y, i) -> IsInstance (f y, i)
    | InstanceOf (y, c) -> InstanceOf (f y, c)
    | NarrowedAs (y, c, n, u) -> NarrowedAs (f y, c, n, u)
    | TypeOf y -> TypeOf (f y)
    | BoundMethod (y, m) -> BoundMethod (f y, m)
    | HasField (y, k, b) -> HasField (f y, k, b)
    | Truth y -> Truth (f y)
    | IsNone (y, b) -> IsNone (f y, b)
    | NotNone (y, k) -> NotNone (f y, k)
    | Arith (op, a, b) -> let a = f a in Arith (op, a, f b)
    | Compare (op, a, b) -> let a = f a in Compare (op, a, f b)
    | Index (a, b) -> let a = f a in Index (a, f b)
    | Operator (n, c, m, a, b) -> let a = f a in Operator (n, c, m, a, f b)
    | IfExp (a, b, c) -> let a = f a in let b = f b in IfExp (a, b, f c)
    | CallValue (g, xs, o) -> let g = f g in CallValue (g, fs xs, o)
    | Format ps -> Format (List.map (function FLit l -> FLit l | FValue y -> FValue (f y) | FFixed (y, k) -> FFixed (f y, k)) ps)
    | ( Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | EnumMember _ | TypeRef _
      | Closure _ | FuncRef _ | GenericRef _ | Comp _ ) as e -> e in
  { x with e }

(* Whether [t], what a read of a local of type [declared] gives, is a class strictly below one
   the local may hold (isinstance() narrowed it) *)
let narrowed_class (declared : ty) (t : ty) =
  let rec classes (t : ty) = match[@warning "-4"] t with
    | TClass c -> [ generic_of c ] | TOptional t -> classes t | TUnion ts -> List.concat_map classes ts | _ -> [] in
  let below (c : cls) d = c != d && subclass c d in
  match classes t, classes declared with
  | (_ :: _ as cs), (_ :: _ as ds) -> List.for_all (fun c -> not (List.memq c ds) && List.exists (below c) ds) cs
  | _ -> false
