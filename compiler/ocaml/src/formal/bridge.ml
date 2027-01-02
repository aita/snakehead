(* SPDX-License-Identifier: MIT *)
(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]
(* The compiler's HIR in the terms of the HIR the Rocq proofs are about (formal/theories), and the
   verified checker and interpreter run on it: `snakehead-formal check` and `interp`.

   The Rocq HIR is a slice of the compiler's: int, bool, None, str, plain classes of those fields with
   `C | None` and their methods, module functions, if / while / try and the built-in exceptions it models. A
   function wholly inside the slice is translated, its locals numbered as the proofs number them
   (its parameters, then the other locals in the order they appear); one that uses anything
   else, or calls a function outside the slice, is left out with the reason. The translated
   functions are checked together: a function the verified checker rejects is one the
   compiler accepted that the proofs do not cover (the checker is stricter in places, e.g. a
   handler starts with no narrowing).

   For `check`, a call the slice cannot express whose arguments it can is taken as an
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

(* Those left out by the limits of find_insts, which the slice then has no function for *)
let insts_beyond : string list ref = ref []
let beyond name tys =
  let n = name ^ "[" ^ String.concat ", " (List.map ty_name tys) ^ "]" in
  if not (List.mem n !insts_beyond) then insts_beyond := n :: !insts_beyond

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

(* run: translating for the interpreter, which also takes what the proofs do not cover yet;
   globals: each module variable's number, by its module and name. *)
(* What follows a match that covers every value, or a `while True` with no `break`, is not reached, as
   the compiler says: how a function is asked for whether that alone keeps the checker from accepting
   it (unseen, below) *)
let no_way_past = ref false

(* opq: what a construct outside the slice becomes: 0 none (the function is left out), 1 an
   opaque one with the worst case (any exception, every argument escaping), 2 an opaque one with
   the compiler's own raise set and escape summary for it (XOpaque, Syntax.v), 3 (inference's,
   which compares types only) as 1, with an exception object a value of an abstract type (see
   [exc_object]): a handler that binds one, and a raise of one, are then inside *)
(* The allocation site of an object an __init__'s function makes for the heap: none of the
   compiler's *)
let heap_site = -1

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
let rec exc_object (t : ty) =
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

and tag_index n = abs_index ("tag " ^ n) TNone

(* The kind and element types of such a type *)
and tag_of (t : ty) =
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

(* The type iterating a value of [t] gives *)
and element (t : ty) = match[@warning "-4"] t with
  | TList t | TIter t | TGen (t, _, _) | TSet t | TFrozenSet t | TTupleOf t | TDict (t, _) | TDictView (VKeys, t, _) | TDictView (VValues, _, t) -> Some t
  | TDictView (VItems, k, v) -> Some (TTuple [ k; v ])
  | TStr -> Some TStr
  | _ -> None

(* Whether the slice has the type itself, not an abstract one *)
(* Whether a test at run time tells the members of a union apart: not one of a type the slice has
   no rules for, nor of a Protocol, which may be anything there *)
and told_apart env (t : ty) = match[@warning "-4"] sub_ty t with
  | TUnion ts -> List.for_all (fun m -> has_ty env m && (match m with TClass c -> protocol_class c = None | _ -> true)) ts
  | _ -> true

and has_ty env t = not (whole_union (sub_ty t)) && match ty_in env (as_held (sub_ty t)) with _ -> true | exception Outside _ -> false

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
  | IsType _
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

(* A local the checker or the translation made, which no source could annotate: inference types
   it, but there is nothing to compare *)
(* A base's __init__'s parameter, in the function of a class below it *)
let base_param = "\000base"

let made_up n = n = yields_name || String.starts_with ~prefix:"$" n

(* The last function translated: its locals' names (inference reads them) *)
(* What the generator being translated is declared to yield; a control of the checks says that each
   yields another type (snakehead-formal check --wrong-yield) *)
let yields : ty option ref = ref None
let wrong_yield = ref false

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

(* The compiler's raise set of a construct the slice takes as opaque: BaseException where it has
   a class the slice does not model (RecursionError and KeyboardInterrupt the slice never
   raises, as for a function's claim). *)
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

let rec expr env ls (x : expr) : F.expr =
  (* (the node itself where nothing changes: the compiler's facts are found by it) *)
  let x = if env.opq > 0 && List.exists (fun y -> as_tuple y != y) (children x) then map_children as_tuple x else x in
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
  | None -> (
    match strict_parts env ls x with
    | None -> None
    | Some parts -> (
      try
        let rs = if env.opq = 2 then opaque_raises x else [ exc_of Semantic.Exceptions.base_exc ] in
        Some (match[@warning "-4"] part ~lent:(fun y -> env.opq = 2 && lent_by x y) env ls x.ty rs parts with
            | F.X (F.XOpaque (t, ts, rs, [ false ]), args) when passes_on x -> F.X (F.XOpaque (t, ts, rs, same), args)
            | e -> e)
      with Outside _ -> None))
  | Some (c, args, order) -> (
    try
      (* a built-in that gives back one of its arguments, the others constants (the test of a TypedDict's
         key): of that one alone *)
      let args, order = match[@warning "-4"] c, Semantic.Escape.gives_back x with
        | Some (Builtin _), [ y ] when List.for_all (fun (a : expr) -> a == y || match a.e with Int _ | Str _ | Bool _ | None_ -> true | _ -> false) args -> ([ y ], [ 0 ])
        | _ -> (args, order) in
      let t = ty env x.ty in
      let n = List.length args in
      let perm = order @ List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
      let hoisted = List.map (fun i -> let a = List.nth args i in (i, expr env ls a, part_ty env a)) perm in
      (* an argument of a type with no references cannot be an object of the frame: lent *)
      let plain i = match (List.nth args i).ty with TInt | TBool | TNone | TStr | TFloat -> true | (TBytes | TByteArray | TArray _ | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
      let rs, bs = if env.opq = 1 || env.opq = 3 then ([ exc_of Semantic.Exceptions.base_exc ], List.map (fun (i, _, _) -> plain i) hoisted)
        else (opaque_raises x, List.map (fun (i, _, _) -> plain i || (match[@warning "-4"] c with Some (Builtin _) | None -> lent_by x (List.nth args i) | Some c -> not (Semantic.Escape.arg_escapes c i))) hoisted) in
      let bs = if bs = [ false ] && passes_on x then same else bs in
      let back = Semantic.Escape.gives_back x in
      let kept y = List.exists (fun (z, _) -> z == y) (Semantic.Escape.kept_operands x) in
      if env.opq = 2 && n > 1 && back <> [] && (match[@warning "-4"] c with Some (Builtin _) -> true | _ -> false) && not (no_object x.ty)
         && List.for_all (fun y -> read_again y && not (kept y)) back then
        (* a built-in of several arguments that may give back one of them and keeps none of those: it runs on them, then what it gives is
           one of these or anything else (an opaque part of several operands can only be said to keep one or not) *)
        let runs = F.X (F.XOpaque (F.TBool, List.map (fun (_, _, t) -> t) hoisted, rs, List.map (fun (i, _, _) -> plain i || not (kept (List.nth args i))) hoisted), List.map (fun (_, e, _) -> e) hoisted) in
        let any_bool = F.X (F.XOpaque (F.TBool, [], [], []), []) in
        Some (fst (List.fold_left (fun (rest, left) y ->
            (F.IfExp ((if left = 1 then runs else any_bool), F.X (F.XOpaque (t, [ part_ty env y ], [], same), [ expr env ls y ]), rest), left - 1))
            (F.X (F.XOpaque (t, [], [], []), []), List.length back) (List.rev back)))
      else
      Some (F.X (F.XOpaque (t, List.map (fun (_, _, t) -> t) hoisted, rs, bs), List.map (fun (_, e, _) -> e) hoisted))
    with Outside _ -> None)

(* An opaque part of type [t] over [parts]: they are evaluated in order, then it raises one of
   [rs] or gives any value of its type; a part that may hold an object of a frame is kept. *)
(* The type of an operand of an opaque part: in an instance, a value of a bounded type parameter,
   or a Protocol's, is of its own *)
and part_ty env (y : expr) = ty env (if env.opq <> 3 && !entries = None && as_bound y then own_ty y else y.ty)

and part ?(lent = fun _ -> false) env ls (t : ty) rs (parts : expr list) : F.expr =
  let plain (y : expr) = lent y || match[@warning "-4"] y.ty with TInt | TBool | TNone | TStr | TFloat -> true | _ -> false in
  F.X (F.XOpaque (ty env t, List.map (part_ty env) parts, rs, List.map plain parts), List.map (expr env ls) parts)

(* The operands of an expression outside the slice that evaluates each of them, once, in order,
   and then does what only it does: an opaque part over them. None: an expression that may
   skip one, or that makes an object in a frame. *)
and strict_parts env ls (x : expr) : expr list option =
  match x.e with
  | Const _ | EnumMember _ | TypeRef _ | Bytes _ | FuncRef _ | GenericRef _ -> Some []
  | Int _ | BigInt _ -> if x.ty = TInt then None else Some []
  | Local v -> if v.vglobal <> None then Some [] else None
  | Field _ | Arith _ | Neg _ | Not _ | Compare _ | Index _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _
  | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _
  | BoundMethod _ | NotNone _ | HasField _ | Truth _ | IsNone _ | Operator _ -> Some (children x)
  | CallValue (_, _, order) -> if in_order order || env.opq = 3 then Some (children x) else None
  (* its captured values, which it keeps *)
  | Closure f ->
    if env.opq = 3 then Some []
    else if List.exists (fun (v : var) -> v.boxed || v.vglobal <> None) f.captures || (f.captures_self <> None && ls.self = None) then None
    else Some ((match f.captures_self with Some c -> [ mk Self (TClass c) x.loc ] | None -> [])
               @ List.map (fun (v : var) -> mk (Local v) v.vty x.loc) f.captures)
  (* the types are the same whichever operand runs *)
  | Chain _ | And _ | Or _ | IfExp _ | ListLit _ | Call _ -> if env.opq = 3 then Some (children x) else None
  | Float _ | Bool _ | Str _ | None_ | Self | Comp _ -> None

(* Inference only (types): the encodings of [tagged] *)
and any_bool = F.X (F.XOpaque (F.TBool, [], [], []), [])
and tag n = F.X (F.XOpaque (F.TParam (tag_index n), [], [], []), [])
and zero = F.Int Big_int_Z.zero_big_int
and item i e = F.X (F.XTupleGet i, [ e ])

(* A value of kind [n] holding elements of these: each of [es] a row of them *)
and tagged_lit env t n (rows : F.expr list list) = F.ListLit (row_ty env t, List.map (fun r -> F.X (F.XTuple, tag n :: r)) rows)

(* The element type of a type that is a list's for inference *)
and row_ty env t = match[@warning "-4"] ty env t with F.TList r -> r | _ -> outside "a type inference takes as no list"

(* [e], evaluated beside [others] (their calls are seen) *)
and beside e others = if others = [] then e else item 0 (F.X (F.XTuple, e :: others))

(* An element of the iterable [e] of type [t], as iterating it gives *)
and elem (t : ty) (e : F.expr) : F.expr option =
  let row = F.Index (e, zero) in
  match[@warning "-4"] t with
  | TList _ -> Some row
  | TIter _ | TGen _ | TTupleOf _ | TSet _ | TFrozenSet _ | TDictView (VKeys, _, _) -> Some (item 1 row)
  | TDictView (VValues, _, _) -> Some (item 2 row)
  | TDictView (VItems, _, _) -> Some (F.X (F.XTuple, [ item 1 row; item 2 row ]))
  | TDict _ -> Some (F.Index (F.X (F.XDictKeys, [ e ]), zero))
  | TStr -> Some e
  | _ -> None

and typed_builtin env ls (x : expr) (b : builtin) (args : expr list) : F.expr option =
  let e a = expr env ls a in
  let elems xs = let es = List.map (fun (a : expr) -> elem a.ty (e a)) xs in
    if List.for_all Option.is_some es then Some (List.map Option.get es) else None in
  (* a new value of the result's type over one row *)
  let made row = match[@warning "-4"] x.ty, tag_of x.ty, row with
    | TList _, _, [ r ] -> Some (F.ListLit (row_ty env x.ty, [ r ]))
    | (TIter _ | TSet _ | TFrozenSet _ | TTupleOf _), Some (n, _), [ r ] -> Some (tagged_lit env x.ty n [ [ r ] ])
    | _ -> None in
  let fn = match b.info.bcall with CFunc f -> f | CMethod f -> "." ^ f | CForm -> "" in
  match[@warning "-4"] b.bk, fn, args with
  | IterOp ("iter" | "reversed" | "borrow" | "filter_true"), _, [ a ] | Sorted, _, [ a ]
  | FrozenSetOf, _, [ a ] | Runtime, ("snakehead::set_of" | "snakehead::sorted" | "snakehead::to_list" | "snakehead::list_of"), [ a ] ->
    let t1 = element a.ty and t2 = element x.ty in
    (match e a with
     | F.ListLit (_, []) -> (match tag_of x.ty with Some (n, _) -> Some (tagged_lit env x.ty n []) | None -> Some (F.ListLit (row_ty env x.ty, [])))
     | a' when Option.is_some t1 && Option.is_some t2 && equal_ty (sub_ty (Option.get t1)) (sub_ty (Option.get t2)) ->
       Option.bind (elem a.ty a') (fun r -> made [ r ])
     | _ -> None)
  | IterOp "filter", _, [ f; a ] -> Option.bind (elem a.ty (e a)) (fun r -> Option.map (fun m -> beside m [ e f ]) (made [ r ]))
  | IterOp "enumerate", _, [ a; st ] -> Option.bind (elem a.ty (e a)) (fun r -> made [ F.X (F.XTuple, [ e st; r ]) ])
  | IterOp "zip", _, xs -> Option.bind (elems xs) (fun rs -> made [ F.X (F.XTuple, rs) ])
  | IterOp "map", _, ({ ty = TFunc (_, r); _ } as f) :: xs ->
    Option.bind (elems xs) (fun rs -> match F.Call (F.Virt (fv_table env f.ty, ty env r), e f :: rs) with
        | c -> made [ c ]
        | exception Outside _ -> None)
  | GenOp "next", _, [ g ] -> elem g.ty (e g)
  | GenOp "next_or", _, [ g; d ] -> Option.map (fun r -> F.IfExp (any_bool, r, e d)) (elem g.ty (e g))
  | SetLit, _, xs -> (match tag_of x.ty with Some (n, _) -> Some (tagged_lit env x.ty n (List.map (fun a -> [ e a ]) xs)) | None -> None)
  | DictView _, _, [ ({ ty = TDict _; _ } as d) ] ->
    let d = e d in
    let k = F.Index (F.X (F.XDictKeys, [ d ]), zero) in
    Option.map (fun (n, _) -> tagged_lit env x.ty n [ [ k; F.X (F.XDictGet, [ d; k ]) ] ]) (tag_of x.ty)
  | Runtime, ".add", [ ({ ty = TSet _; _ } as s); a ] -> Some (F.Append (e s, F.X (F.XTuple, [ tag "set"; e a ])))
  | Runtime, (".get" | ".get_or_none"), [ ({ ty = TDict _; _ } as d); k ] -> Some (F.IfExp (any_bool, F.X (F.XDictGet, [ e d; e k ]), F.None_))
  | Runtime, (".get" | ".pop"), [ ({ ty = TDict _; _ } as d); k; v ] -> Some (F.IfExp (any_bool, F.X (F.XDictGet, [ e d; e k ]), e v))
  | (Runtime | DelItem), ".pop", [ ({ ty = TDict _; _ } as d); k ] -> Some (F.X (F.XDictGet, [ e d; e k ]))
  | Runtime, ".pop", ({ ty = TList _; _ } as l) :: rest -> Some (beside (F.Index (e l, zero)) (List.map e rest))
  | Runtime, ".insert", [ ({ ty = TList _; _ } as l); i; a ] -> Some (beside (F.Append (e l, e a)) [ e i ])
  | Runtime, ".copy", [ a ] when equal_ty a.ty x.ty -> Some (e a)
  | StrSlice, _, a :: rest when a.ty = TStr -> Some (beside (e a) (List.map e rest))
  | Runtime, ".slice", a :: rest when equal_ty a.ty x.ty -> Some (beside (e a) (List.map e rest))
  | _ -> None

(* The functions a value of function type [t] may be, by its kind's class *)
and fv_table env (t : ty) =
  List.map (fun k ->
      let kind = fst (List.nth !fv_list (k - List.length env.classes)) in
      match unit_index env (UVal kind) with
      | Some i -> (k, i)
      | None -> outside "a call of a function value whose function is outside the slice") (fv_kinds env (sub_ty t))

and expr_in env ls (x : expr) : F.expr =
  match[@warning "-4"] (if env.opq = 3 then x.e else None_) with
  | Call (Builtin b, args, _) -> (
    match (try typed_builtin env ls x b args with Outside _ -> None) with Some e -> e | None -> expr_slice env ls x)
  (* xs + ys, xs * n of lists: a list of what both hold *)
  | Arith (Syntax.Ast.Add, a, b) when (match[@warning "-4"] x.ty with TList _ -> equal_ty a.ty x.ty && equal_ty b.ty x.ty | _ -> false) ->
    F.IfExp (any_bool, expr env ls a, expr env ls b)
  | Arith (Syntax.Ast.Mult, a, b) when (match[@warning "-4"] x.ty with TList _ -> equal_ty a.ty x.ty | _ -> false) -> beside (expr env ls a) [ expr env ls b ]
  | Pack xs when tag_of x.ty <> None ->
    let row ((a : expr), spread) = if spread then (match elem a.ty (expr env ls a) with Some r -> [ r ] | None -> outside "a spread of something else") else [ expr env ls a ] in
    tagged_lit env x.ty (fst (Option.get (tag_of x.ty))) (List.map row xs)
  | NotNone (a, _) when (match[@warning "-4"] ty env a.ty with F.TOptional _ -> true | _ -> false) -> F.NotNone (expr env ls a)
  | _ -> expr_slice env ls x

and expr_slice env ls (x : expr) : F.expr =
  match[@warning "-4"] x.e with
  | (Int _ | BigInt _) when env.opq > 0 && not (has_ty env x.ty) -> outside "a constant of a type outside the slice"
  | Int n -> F.Int (Big_int_Z.big_int_of_int64 n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Bool b -> F.Bool b
  | None_ when whole_union x.ty -> F.X (F.XOpaque (ty env x.ty, [], [], []), [])
  | None_ -> F.None_
  (* a value of a bounded type parameter read as its bound, where the parameter is abstract *)
  | (Local _ | Field _ | Index _ | Call _) when !entries <> None && as_bound x ->
    F.X (F.XOpaque (ty env x.ty, [ ty env (own_ty x) ], [], same), [ expr env ls { x with ty = own_ty x } ])
  (* (a cast of the object the Protocol's wrapper holds: no class below the Protocol) *)
  | Local v when (match[@warning "-4"] v.vty, x.ty with
      | (TClass p | TOptional (TClass p)), TClass c -> is_protocol p && not (is_protocol c)
      | _ -> false) -> outside "a Protocol's value narrowed to its object's class"
  (* a module variable: an opaque part of its declared type, which every store into it keeps *)
  | Local v when v.vglobal <> None -> F.Global (global env v)
  | Local v when v.boxed && v.vglobal = None -> F.Field (F.Local (cell_local env ls v), cell_index env v, 0)
  (* a *args parameter read as a list of its values (inference) *)
  | Local ({ vty = TTupleOf t; _ } as v) when env.opq = 3 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.ListLit (ty env t, [ Option.get (elem v.vty (F.Local (local env ls v))) ])
  | Local ({ vty = TTupleOf _; _ } as v) when env.opq > 0 && not (equal_ty v.vty x.ty) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env v.vty ], [], same), [ F.Local (local env ls v) ])
  (* a local narrowed to a class below its own, by a test the slice has no fact for *)
  | Local v when env.opq > 0 && (narrowed_class v.vty x.ty || not (has_ty env v.vty)) && ty env v.vty <> ty env x.ty ->
    F.X (F.XOpaque (ty env x.ty, [ ty env v.vty ], [], same), [ F.Local (local env ls v) ])
  | Local v -> F.Local (local env ls v)
  | Field (o, c, ({ fty = TTupleOf t; _ } as f)) when env.opq = 3 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.ListLit (ty env t, [ Option.get (elem f.fty (expr env ls { x with e = Field (o, c, f); ty = f.fty })) ])
  (* ... or a field of one, elsewhere: an opaque reading *)
  | Field (o, c, ({ fty = TTupleOf _; _ } as f)) when env.opq > 0 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env f.fty ], [], same), [ expr env ls { x with e = Field (o, c, f); ty = f.fty } ])
  | Field (o, c, f) -> let c = recv_cls o c in F.Field (expr env ls o, cls_index env c, field_index env c f)
  | Call (Func f, args, order) -> call env ls (UFunc f) args order
  (* in a generic function translated once: a call of another (or itself), by its signature with
     the call's type arguments *)
  | Call (Generic (f, tys), args, order) when generic_index (UFunc f) <> None && not (is_generator (UFunc f)) -> generic_call env ls (UFunc f) tys args order
  | Call (Method m, args, order) when generic_meth m [] args <> None ->
    let u, tys = Option.get (generic_meth m [] args) in
    generic_call env ls u tys args order
  | Call (GenericMethod (m, tys), args, order) when generic_meth m tys args <> None ->
    let u, tys = Option.get (generic_meth m tys args) in
    generic_call env ls u tys args order
  | Call (Ctor (c, _), args, order) when generic_init (made_cls x c) <> None ->
    let u, tys = Option.get (generic_init (made_cls x c)) in
    generic_call env ls u tys args order
  (* a constrained generic function's call: its combination's copy, a function of those types *)
  | Call (Generic (f, tys), args, order) when mono_copy f tys <> None -> call env ls (UFunc (Option.get (mono_copy f tys))) args order
  | Call (Method m, args, order) when m.moverrides = [] && not m.mvirtual -> call env ls (UMeth (norm_meth m [] args)) args order
  | Call (GenericMethod (m, tys), args, order) when m.moverrides = [] && not m.mvirtual && not (norm_meth m tys args == m) ->
    call env ls (UMeth (norm_meth m tys args)) args order
  (* inference: a virtual call on an object of an abstract type is a call of one of the
     methods that may run, an opaque test choosing *)
  | Call (Method m, args, _) when env.opq = 3 && (match[@warning "-4"] args with { ty = TClass rc; _ } :: _ -> not (has_ty env (TClass rc)) | _ -> true) ->
    let units = List.filter_map (fun (m : meth) -> unit_index env (UMeth m)) (m :: Semantic.Effects.all_overrides m) in
    let test = F.X (F.XOpaque (F.TBool, [], [], []), []) in
    let args = List.map (expr env ls) args in
    (match units with
     | [] -> outside "a method call that may be overridden"
     | u :: us -> List.fold_left (fun e u -> F.IfExp (test, F.Call (F.Func u, args), e)) (F.Call (F.Func u, args)) us)
  (* ... and C(args) of an abstract class with an __init__ a call of it, then an object *)
  | Call (Ctor (c, _), args, _) when env.opq = 3 && not (has_ty env x.ty) && made_by env (made_cls x c) <> None ->
    F.Call (F.Func (Option.get (made_by env (made_cls x c))), List.map (expr env ls) args)
  | Call (Ctor (c, _), args, _) when env.opq = 3 && not (has_ty env x.ty) && init_unit env (made_cls x c) <> None ->
    let i = Option.get (init_unit env (made_cls x c)) in
    let t = ty env x.ty in
    let o = F.X (F.XOpaque (t, [], [], []), []) in
    F.X (F.XOpaque (t, [ F.TNone ], [ exc_of Semantic.Exceptions.base_exc ], [ true ]), [ F.Call (F.Func i, o :: List.map (expr env ls) args) ])
  | Operator (_, _, m, a, b) when env.opq = 3 && unit_index env (UMeth m) <> None ->
    F.Call (F.Func (Option.get (unit_index env (UMeth m))), [ expr env ls a; expr env ls b ])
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
  | Call (Ctor (c, site), args, order) when init_of (made_cls x c) <> None ->
    let c = made_cls x c in
    ignore (cls_index env c);
    call env ls (UInit (Option.get (init_of c), maker_site env site)) args order
  (* a generic class made in a generic function, whose __init__ is not among those checked once *)
  | Call (Ctor (c, _), _, _) when !entries <> None && (made_cls x c).targs <> [] && own_method (generic_of (made_cls x c)) "__init__" <> None ->
    outside "an object made by an __init__ outside the slice"
  | Call (Ctor (c, site), args, order) ->
    let c = made_cls x c in
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Call (F.Ctor (cls_index env c, site), List.map (expr env ls) args)
  | Self -> (match ls.self with Some i -> F.Local i | None -> outside "self before its fields are set")
  (* a constant, as the compiler folds it (`2**32`) *)
  | Arith _ when x.ty = TInt && env.opq > 0 && !Syntax.Int_mode.bigint && Semantic.Types.const_big x <> None ->
    F.Int (Z.of_string (Syntax.Bigint.to_string (Option.get (Semantic.Types.const_big x))))
  | Arith _ when x.ty = TInt && env.opq > 0 && (not !Syntax.Int_mode.bigint) && Semantic.Types.const_value x <> None ->
    (* folded as an int of a fixed size wraps (`a // (1 << 40)` divides by no 0; `1 << 64` is 0) *)
    F.Int (Z.of_int64 (Option.get (Semantic.Types.const_value x)))
  | Arith (op, a, b) when x.ty = TInt -> int_arith op b (expr env ls a) (expr env ls b)
  | Neg a when x.ty = TInt -> F.Neg (expr env ls a)
  | Not a -> F.Not (expr env ls a)
  (* `a == b` of a class with its own __eq__ (no subclass, so no reflected __eq__ comes first):
     a.__eq__(b); `!=` its negation, as object.__ne__ (where the class has no __ne__). Not where it may
     return NotImplemented: b's is asked too then *)
  | Compare (((Eq | NotEq) as op), ({ ty = TClass c; _ } as a), b)
    when c.subclasses = [] && own_method (norm_cls c) "__eq__" <> None && own_method c "__ne__" = None
      && not (Semantic.Dunders.eq_may_decline c) ->
    let m = Option.get (own_method (norm_cls c) "__eq__") in
    let call = expr env ls { x with e = Call (Method m, [ a; b ], [ 0; 1 ]); ty = TBool } in
    if op = Eq then call else F.Not call
  | Widen y when (match[@warning "-4"] y.ty, x.ty with TMaybe _, _ | _, TMaybe _ -> true | _ -> false) -> expr env ls y
  | Widen y when env.opq > 0 && (match[@warning "-4"] y.ty with TLiteral _ -> true | _ -> false) -> expr env ls y
  | Compare (op, a, b) when a.ty = TInt && b.ty = TInt -> F.Compare (cmpop op, expr env ls a, expr env ls b)
  | Compare (op, a, b) when a.ty = TStr && b.ty = TStr -> F.StrCompare (cmpop op, expr env ls a, expr env ls b)
  | Str s -> F.Str (code_points s)
  | Arith (Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr -> F.Concat (expr env ls a, expr env ls b)
  | Call (Builtin { bk = Len; _ }, [ a ], _) when a.ty = TStr -> F.Len (expr env ls a)
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TList _; _ } as a) ], _) -> F.Len (expr env ls a)
  | (Call (Builtin { bk = Len | Contains _; _ }, ({ ty = TDict _; _ } as d) :: _, _) | Index (({ ty = TDict _; _ } as d), _)) when not (has_ty env d.ty) ->
    outside "a dict whose keys are not ints or strs"
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TDict _; _ } as a) ], _) -> F.X (F.XDictLen, [ expr env ls a ])
  (* a dict display: its keys and values in order, a later key's value replacing an earlier's *)
  | Call (Builtin { bk = DictLit; _ }, args, order) -> (
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    match[@warning "-4"] x.ty with
    | TDict _ when not (has_ty env x.ty) -> outside "a dict whose keys are not ints or strs"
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
    | TArray _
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
    | TLiteral _ | TMaybe _ -> outside "a list literal of no list type")
  | Index (({ ty = TList t; _ } as l), i) when i.ty = TInt && safe_index l ->
    F.X (F.XOpaque (ty env t, [ ty env l.ty; F.TInt ], [], [ false; true ]), [ expr env ls l; expr env ls i ])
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
  | NotNone (a, (Passed | Raises _)) when env.opq > 0 && (match[@warning "-4"] ty env a.ty with F.TOptional _ -> false | _ -> true) ->
    outside "a narrowed read of a type outside the slice"
  | NotNone (a, (Passed | Raises _)) -> F.NotNone (expr env ls a)
  (* None read for an attribute raises AttributeError, not the TypeError NotNone raises *)
  | NotNone (_, (Attr _ | AttrStore _)) -> outside "a narrowed field read for an attribute"
  | NotNone (_, KeyOf) -> outside "a key that may be None"
  (* a condition that is not a bool: an int is true unless 0; an object (a plain dataclass,
     without __bool__ or __len__) is true unless None *)
  | Truth a when a.ty = TInt -> F.Compare (F.NotEq, expr env ls a, F.Int Big_int_Z.zero_big_int)
  | Truth a when a.ty = TStr -> F.StrCompare (F.NotEq, expr env ls a, F.Str [])
  | Truth ({ ty = TClass _ | TOptional (TClass _); _ } as a) when has_ty env a.ty -> F.IsNone (expr env ls a, false)
  | Truth ({ ty = TOptional u; e = Local _; _ } as a) when env.opq > 0 ->
    F.And (F.IsNone (expr env ls a, false), part env ls TBool (if env.opq = 2 then opaque_raises x else [ exc_of Semantic.Exceptions.base_exc ]) [ a ])
    |> fun e -> ignore (ty env u); e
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
    | TLiteral (TInt, []) -> test F.VKInt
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
  | (ToUnion (_, a) | WidenUnion a) when whole_union x.ty && not (whole_union a.ty) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env a.ty ], [], same), [ expr env ls a ])
  | ToUnion (_, a) | WidenUnion a -> ignore (ty env x.ty); expr env ls a
  (* a member read: the checker takes it from what the tests showed *)
  (* (what a test shows of a module variable, or of a local shared with a closure, is the
     compiler's to know: it may test again, an opaque part) *)
  | UnionGet (({ e = Local v; _ } as a), _) when has_ty env a.ty && told_apart env a.ty && not (env.opq > 0 && (v.vglobal <> None || may_change a)) -> expr env ls a
  | UnionGet _ -> outside "a member read of a union other than a local's"
  | IsInstance (a, _) when env.opq > 0 && not (told_apart env a.ty) -> outside "a test of a union with a member of a type outside the slice"
  | IsInstance (a, i) -> (
    match a.ty with
    | TUnion ts -> (
      if not (has_ty env a.ty) then outside "a union whose members a run-time test cannot tell apart";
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
    if not (in_order order || env.opq = 3) then outside "arguments evaluated out of parameter order";
    let tbl = fv_table env fx.ty in
    F.Call (F.Virt (tbl, ty env r), expr env ls fx :: List.map (expr env ls) args)
  | CallValue _ -> outside "a call of a function value"
  | Comp _ -> outside "a comprehension"
  | Const { kvalue = { e = Int _ | Bool _ | Str _; _ } as y; _ } when env.opq > 0 && equal_ty y.ty x.ty -> expr env ls y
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

(* The function that makes an object of [c], where [c] has the slice's shape but was left out *)
and made_by env (c : cls) = Option.bind (init_of c) (fun m -> unit_index env (UInit (m, heap_site)))

(* The function of an abstract class's __init__ (its own or the nearest base's), taking the
   object first *)
and init_unit env (c : cls) =
  match own_method c "__init__", c.base with
  | Some m, _ -> unit_index env (UMeth m)
  | None, Some b when not c.dataclass -> init_unit env b
  | None, _ -> None

(* The function that makes the object of [site]: the site's own where the compiler places it in a
   frame *)
and maker_site env site = if (env.opq = 1 || env.opq = 2) && Semantic.Escape.is_frame site then site else heap_site

and fv_new env ls (x : expr) (f : func) =
  match index_of (fun a (b, _) -> same_fv a b) (match[@warning "-4"] x.e with Closure _ -> FClo f | _ -> FRef f) !fv_list with
  | None -> outside "a function value the slice did not find"
  | Some i ->
    let kind, _ = List.nth !fv_list i in
    ignore (fv_kinds env (sub_ty x.ty));
    let caps, self = match kind with FClo f -> (f.captures, f.captures_self <> None) | FRef _ -> ([], false) in
    F.Call (F.Ctor (List.length env.classes + i, init_site_fv),
            (if self then [ expr env ls { x with e = Self } ] else [])
            @ List.map (fun (v : var) -> if v.boxed then F.Local (cell_local env ls v) else F.Local (local env ls v)) caps)

and call env ls u args order =
  if not (in_order order || env.opq = 3) then outside "arguments evaluated out of parameter order";
  if env.opq <> 3 && is_generator u then outside "a generator made";
  match unit_index env u with
  | Some i -> F.Call (F.Func i, List.map (expr env ls) args)
  | None -> outside "a call of %s, outside the slice" (unit_name u)

(* A method of a generic class or a generic method, of those translated once, with the type
   arguments the call gives it: its object's, then its own *)
and generic_meth (m : meth) tys args =
  if !entries = None || m.moverrides <> [] || m.mvirtual then None
  else
    let g = generic_of m.mcls in
    let base = Option.value (own_method g m.mname) ~default:m in
    let of_class = match[@warning "-4"] args with
      | _ when g.tparams = [] -> Some []
      | { ty = TClass c; _ } :: _ when generic_of c == g -> Some (class_args c)
      | _ -> None in
    match of_class with
    | Some cs when generic_index (UMeth base) <> None -> Some (UMeth base, cs @ tys)
    | Some _ | None -> None

and generic_init (c : cls) =
  if !entries = None then None
  else match own_method (generic_of c) "__init__" with
    | Some m when generic_index (UInit (m, heap_site)) <> None -> Some (UInit (m, heap_site), class_args c)
    | Some _ | None -> None

(* What an instance of the generic function [u] puts in for the type arguments [tys]: a type for
   each of its type parameters and of the types [derived] from them, and a class for each of its own *)
and type_args env (o : own) u tys : F.binding * int list =
  let own = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) (unit_tparams u) tys in
  let rec put t = match[@warning "-4"] t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Semantic.Types.map_ty put t in
  ( List.map (fun (n, t) -> (tvar_index n (TVar n), ty env t)) own
    @ List.map (fun (n, t) -> (derived_index n t, ty env (put t))) o.derived,
    List.map (fun (g, k) -> cls_index env (Semantic.Types.instantiate g (List.map put k))) o.rows )

and generic_call env ls u tys args order =
  if not (in_order order) then outside "arguments evaluated out of parameter order";
  let e = Option.get !entries in
  let call = (Option.get (generic_index u), type_args env (known_own e.known u) u tys) in
  (* a member (None, a dict) where the callee takes a union that is a parameter of its own: a value of it *)
  let own = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) (unit_tparams u) tys in
  let rec put t = match[@warning "-4"] t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Semantic.Types.map_ty put t in
  let ps = match u with
    | UFunc f | UVal (FClo f | FRef f) -> List.map (fun (p : param) -> Some p.pty) f.fsig.params
    | UMeth m -> None :: List.map (fun (p : param) -> Some p.pty) m.msig.params
    | UInit (m, _) -> List.map (fun (p : param) -> Some p.pty) m.msig.params in
  let arg i (a : expr) = match Option.join (List.nth_opt ps i) with
    | Some t when whole_union (put t) && not (equal_ty a.ty (put t)) -> F.X (F.XOpaque (ty env (put t), [ ty env a.ty ], [], same), [ expr env ls a ])
    | Some _ | None -> expr env ls a in
  let args = List.mapi arg args in
  let k = match index_of ( = ) call e.calls with
    | Some k -> k
    | None -> e.calls <- e.calls @ [ call ]; List.length e.calls - 1 in
  F.Call (F.Func (e.before + k), args)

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
    F.SetGlobal (g, int_arith op x (F.Global g) (expr env ls x))
  | AugLocal (v, op, x) when sub_ty v.vty = TInt ->
    let i = local env ls v in
    F.Assign (i, int_arith op x (F.Local i) (expr env ls x))
  (* `v op= x` of a float or a str: `v = v op x` (an immutable value: no in-place operator) *)
  | AugLocal (v, op, x) when v.vglobal = None && (sub_ty v.vty = TFloat || sub_ty v.vty = TStr) ->
    let t = sub_ty v.vty in
    let i = local env ls v in
    F.Assign (i, expr env ls { e = Arith (op, { e = Local v; ty = t; loc = x.loc }, x); ty = t; loc = x.loc })
  | SetField (o, c, f, x) -> let c = recv_cls o c in F.SetField (target env ls o, cls_index env c, field_index env c f, expr env ls x)
  | AugField (o, c, f, op, x) when f.fty = TInt ->
    let c = recv_cls o c in
    let o' = target env ls o and ci = cls_index env c and fi = field_index env c f in
    F.SetField (o', ci, fi, int_arith op x (F.Field (o', ci, fi)) (expr env ls x))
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
  | Raise _ when env.opq = 3 ->
    F.Raise (exc_of Semantic.Exceptions.base_exc)
  | Raise (None, _) -> outside "a re-raise"
  | Raise (_, Some _) -> outside "a raise from"
  | Raise _ -> outside "a raise outside the slice"
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let bound = match h.hvar with
        | None -> []
        (* the exception object: any value of its (abstract) type *)
        | Some v when env.opq > 0 ->
          let t = ty env v.vty in
          [ F.Assign (local env ls v, F.X (F.XOpaque (t, [], [], []), [])) ]
        | Some _ -> outside "a handler binding the exception" in
      (List.map class_exc h.hclasses, bound @ block env ls h.hbody)
    in
    F.Try (block env ls b, List.map handler hs, block env ls o, block env ls f)
  | ForIter _ -> outside "a for over a generator"
  | SetIndex (({ ty = TList t; _ } as l), i, x) when i.ty = TInt && safe_index l ->
    F.ExprStmt (F.X (F.XOpaque (F.TNone, [ ty env l.ty; F.TInt; ty env t ], [], [ false; true; false ]), [ expr env ls l; expr env ls i; expr env ls x ]))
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

(* `case True: A`, `case False: B`, then C, of a local that is a union with bool in it: if it is a bool, A or B by its value,
   else C. The same in the same order (each test only reads the local), and what is left in C is seen to be no bool. *)
and bool_cases (s : stmt) : stmt option =
  let case (c : expr) = match[@warning "-4"] c.e with
    | And [ ({ e = IsInstance ({ e = Local v; _ }, i); _ } as is); ({ e = UnionGet ({ e = Local w; _ }, k); _ } as got) ] when v == w && i = k && got.ty = TBool -> Some (v, is, got, true)
    | And [ ({ e = IsInstance ({ e = Local v; _ }, i); _ } as is); { e = Not ({ e = UnionGet ({ e = Local w; _ }, k); _ } as got); _ } ] when v == w && i = k && got.ty = TBool -> Some (v, is, got, false)
    | _ -> None in
  match[@warning "-4"] s.s with
  | If (c, a, [ ({ s = If (d, b, rest); _ } as inner) ]) -> (
    match case c, case d with
    | Some (v, is, got, yes), Some (w, _, _, no) when v == w && yes <> no && not v.boxed && v.vglobal = None ->
      let on_true, on_false = if yes then (a, b) else (b, a) in
      Some { s with s = If (is, [ { inner with s = If (got, on_true, on_false) } ], rest) }
    | _ -> None)
  | _ -> None

(* `for v in xs`: the list and the next position in two hidden locals, then the loop. *)
and stmts env ls (s : stmt) : F.stmt list =
  match hoist_stmt ~all:(env.opq = 3) s with
  | [], _ -> stmts_of env ls s
  | pre, s' -> block env ls pre @ stmts env ls s'

and stmts_of env ls (s : stmt) : F.stmt list =
  (* (what the statement keeps is Escape's word too) *)
  let act t parts =
    let kept = Semantic.Escape.kept_by s in
    F.ExprStmt (part ~lent:(fun y -> env.opq = 2 && not (List.exists (fun (z, _) -> z == y) kept)) env ls t (part_raises env s) parts) in
  (* [v = e] for a variable of any kind: a module variable's store is an opaque part taking a
     value of its declared type *)
  let set (v : var) (e : F.expr) =
    if v.vglobal <> None then begin
      if env.opq = 0 then only_run env "a module variable";
      let plain = match[@warning "-4"] v.vty with TInt | TBool | TNone | TStr | TFloat -> true | _ -> false in
      F.ExprStmt (F.X (F.XOpaque (F.TNone, [ ty env v.vty ], [], [ plain ]), [ e ]))
    end
    else if v.boxed then (let c = cell_local env ls v in F.SetField (F.Local c, cell_index env v, 0, e))
    else F.Assign (local env ls v, e) in
  (* the loop of `for v in it` over what is not a list: any number of times, any value of the
     variable's type *)
  let any_loop (v : var) (it : expr) body =
    let e = expr env ls it in
    let tmp = fresh_local ls it.ty in
    let given = if env.opq = 3 then elem it.ty (F.Local tmp) else None in
    (* what iterating it raises, by the compiler's word that of the loop with no body; it keeps
       nothing *)
    let bare = match[@warning "-4"] s.s with ForList _ -> ForList (v, it, []) | _ -> ForIter (v, it, []) in
    (* (the RuntimeError of a dict that changes its size is raised by what the body does to it) *)
    let rs = if env.opq = 2 then slice_raises (Semantic.Effects.(union (stmt_raises { s with s = bare }) (stmt_op_raises s))) else part_raises env s in
    let next t = F.X (F.XOpaque (t, [ ty env it.ty ], rs, [ env.opq = 2 ]), [ F.Local tmp ]) in
    [ F.Assign (tmp, e); F.While ((if given = None then next F.TBool else any_bool), set v (match given with Some e -> e | None -> next (ty env v.vty)) :: block env ls body) ] in
  let types_only = env.opq = 3 in
  let dict_set d k v =
    (* `d[k] = v` evaluates v first, then d and k: v into a new local *)
    let e = expr env ls v in
    let tmp = fresh_local ls v.ty in
    [ F.Assign (tmp, e); F.ExprStmt (F.X (F.XDictSet, [ expr env ls d; expr env ls k; F.Local tmp ])) ]
  in
  let s = match bool_cases s with Some s -> s | None -> s in
  match[@warning "-4"] s.s with
  | ExprStmt { e = Call (Builtin { bk = DictSet; _ }, [ ({ ty = TDict _; _ } as d); k; v ], _); _ } when has_ty env d.ty -> dict_set d k v
  | SetIndex (({ ty = TDict _; _ } as d), k, v) when has_ty env d.ty -> dict_set d k v
  (* `a, b = t` of a tuple: t into a new local, then each item in order (CPython unpacks the
     whole tuple first, but a tuple's items are read without effects) *)
  | Unpack (vs, ({ ty = TTuple ts; _ } as x)) when List.length vs = List.length ts ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    F.Assign (tmp, e)
    :: List.mapi (fun i (v : var) ->
        if v.vglobal <> None then outside "an unpacking into a module variable";
        F.Assign (local env ls v, F.X (F.XTupleGet i, [ F.Local tmp ]))) vs
  (* a failed assert: its message evaluated, then the error *)
  | While (({ e = Bool true; _ } as c), b) when !no_way_past && not (Semantic.Defassign.breaks b) ->
    [ F.While (expr env ls c, block env ls b); F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ExprStmt { e = Call (Builtin { info = { bcall = CFunc "snakehead::unreachable"; _ }; _ }, _, _); _ } when !no_way_past ->
    [ F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, args, _); _ } when env.opq > 0 ->
    (if args = [] then [] else
       let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises args) else [ exc_of Semantic.Exceptions.base_exc ] in
       [ F.ExprStmt (part env ls TNone rs args) ])
    @ [ F.Raise (match List.find_opt (fun (n, _, _) -> n = "AssertionError") excs with Some (_, x, _) -> x | None -> outside "AssertionError") ]
  (* with opaque parts: *)
  | Assign (v, x) when v.vglobal <> None && env.opq > 0 -> [ set v (expr env ls x) ]
  (* `v op= x` of a type the slice has no operator for: `v = v op x`, the operator opaque *)
  | AugLocal (v, op, x) when env.opq > 0 && not (v.vglobal = None && List.mem (sub_ty v.vty) [ TInt; TFloat; TStr ]) ->
    [ set v (expr env ls (mk (Arith (op, mk (Local v) v.vty x.loc, x)) v.vty x.loc)) ]
  | AugField (o, c, f, op, x) when env.opq > 0 && not (f.fty = TInt && has_ty env (TClass (recv_cls o c))) ->
    let t = sub_ty f.fty in
    stmts_of env ls { s with s = SetField (o, c, f, mk (Arith (op, mk (Field (o, c, f)) t x.loc, x)) t x.loc) }
  | SetField (o, _, _, x) when env.opq > 0 && (match target env ls o with _ -> not (has_ty env o.ty) | exception Outside _ -> true) ->
    [ act TNone [ o; x ] ]
  | AugIndex (l, i, op, x) when types_only && (match[@warning "-4"] l.ty with TList _ | TDict _ -> true | _ -> false) ->
    let t = match[@warning "-4"] l.ty with TList t | TDict (_, t) -> t | t -> t in
    stmts_of env ls { s with s = SetIndex (l, i, mk (Arith (op, mk (Index (l, i)) t x.loc, x)) t x.loc) }
  | (SetIndex (l, i, x) | AugIndex (l, i, _, x)) when env.opq > 0 && (match[@warning "-4"] s.s, l.ty with SetIndex _, TList _ -> i.ty <> TInt | _ -> true) ->
    [ act TNone [ l; i; x ] ]
  | Unpack (vs, x) when env.opq > 0 && not (match[@warning "-4"] x.ty with TTuple ts -> List.length vs = List.length ts && List.for_all (fun (v : var) -> v.vglobal = None && not v.boxed) vs | _ -> false) ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    let rs = part_raises env s in
    let item i (v : var) = match[@warning "-4"] x.ty with
      | TTuple ts when List.length vs = List.length ts -> F.X (F.XTupleGet i, [ F.Local tmp ])
      | TList _ when types_only -> F.Index (F.Local tmp, F.Int Big_int_Z.zero_big_int)
      | _ -> F.X (F.XOpaque (ty env v.vty, [ ty env x.ty ], rs, if rs = [] then same else [ false ]), [ F.Local tmp ]) in
    F.Assign (tmp, e) :: List.mapi (fun i v -> set v (item i v)) vs
  (* a built-in exception made with arguments: they are evaluated, then it is raised *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, (_ :: _ as args), _); ty = TClass c; loc; _ }, None)
    when env.opq > 0 && fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">"
         && not (match[@warning "-4"] args with [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str _; _ } ], _); _ } ] -> true | _ -> false) ->
    let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises args) else [ exc_of Semantic.Exceptions.base_exc ] in
    ignore loc;
    [ F.ExprStmt (part env ls TNone rs args); F.Raise (exc_of c) ]
  (* any other: what it evaluates, then an object of the class, or of one below it ([part] raises
     any of them) *)
  | Raise (x, hv) when not types_only && env.opq > 0 && (match stmt env ls s with _ -> false | exception Outside _ -> true) ->
    let c = match x, hv with
      | Some { ty = TClass c; _ }, _ | None, Some { vty = TClass c; _ } -> c
      | _ -> Semantic.Exceptions.base_exc in
    let made = match[@warning "-4"] x with
      | Some { e = Call (Ctor _, args, order); _ } when in_order order -> args
      | x -> Option.to_list x in
    let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises (Option.to_list x)) else [ exc_of Semantic.Exceptions.base_exc ] in
    [ F.ExprStmt (part env ls TNone (List.sort_uniq compare (class_exc c :: rs)) made); F.Raise (class_exc c) ]
  | Raise (x, _) when types_only ->
    (match x with Some x -> [ F.ExprStmt (expr env ls x) ] | None -> []) @ [ F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ForIter (v, it, body) when env.opq > 0 -> any_loop v it body
  | ForList (v, it, body) when env.opq > 0 && (match[@warning "-4"] (as_tuple it).ty with TTupleOf _ -> true | _ -> false) ->
    any_loop v (as_tuple it) body
  | ForList (v, xs, body) when env.opq > 0 && (Semantic.Effects.iterates_dict xs || match[@warning "-4"] xs.ty with TList t -> v.vglobal <> None || v.boxed || not (equal_ty (sub_ty v.vty) (sub_ty t)) | _ -> true) ->
    any_loop v xs body
  | ForRange (v, a, b, step, body) when env.opq > 0 && (sub_ty v.vty <> TInt || v.vglobal <> None || v.boxed) ->
    let i = fresh_local ls TInt in
    let it = if sub_ty v.vty = TInt then F.Local i else F.X (F.XOpaque (ty env v.vty, [], [], []), []) in
    [ F.ForRange (i, expr env ls a, expr env ls b, Big_int_Z.big_int_of_int64 step, set v it :: block env ls body) ]
  (* inference (types only): the manager entered, its target set, the body, then left *)
  | With (m, v, enter, exit_, body) when types_only ->
    let e = expr env ls m in
    let tmp = fresh_local ls m.ty in
    let got = match own_unit env enter with
      | Some i -> F.Call (F.Func i, [ F.Local tmp ])
      | None -> F.X (F.XOpaque (ty env (match v with Some v -> v.vty | None -> enter.msig.ret), [ ty env m.ty ], [], [ false ]), [ F.Local tmp ]) in
    ignore exit_;
    (F.Assign (tmp, e) :: (match v with Some v -> set v got | None -> F.ExprStmt got) :: block env ls body)
  | SuperInit when env.opq > 0 -> [ F.Pass ]
  (* a generator: its yields gathered in a local it gives back (inference) *)
  | Yield (x, v) when ls.gen <> None ->
    yielded env ls (expr env ls x)
    :: (match v with Some v -> [ set v (F.X (F.XOpaque (ty env v.vty, [], [], []), [])) ] | None -> [])
  | YieldFrom (x, v) when ls.gen <> None ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    F.Assign (tmp, e)
    :: (match elem x.ty (F.Local tmp) with Some r -> [ yielded env ls r ] | None -> outside "a yield from of something other than an iterator")
    @ (match v with Some v -> [ set v (F.X (F.XOpaque (ty env v.vty, [], [], []), [])) ] | None -> [])
  (* a generator's body: the value given out, then anything at all, until it is resumed with a
     value or an exception (throw(), close()) *)
  | (Yield (x, v) | YieldFrom (x, v) | Await (x, v)) when env.opq > 0 ->
    let e = part env ls (match v with Some v -> v.vty | None -> TNone) (part_raises env s) [ x ] in
    (* a value yielded is of the type the generator is declared to give *)
    let e = match[@warning "-4"] s.s, !yields, e with
      | Yield _, Some t, F.X (F.XOpaque (r, [ _ ], rs, bs), args) -> F.X (F.XOpaque (r, [ (if !wrong_yield then F.TClass (-1) else ty env t) ], rs, bs), args)
      | _ -> e in
    [ (match v with Some v -> set v e | None -> F.ExprStmt e) ]
  | Return x when ls.gen <> None ->
    (match x with Some x -> [ F.ExprStmt (expr env ls x) ] | None -> []) @ [ F.Return (Some (F.Local (fst (Option.get ls.gen)))) ]
  (* super().__init__(args), as a call: of the function of an abstract class's __init__ on the
     object, or of the one that makes an object of a class of the slice *)
  | BaseInit (m, args, _) when types_only ->
    let args' = List.map (expr env ls) args in
    (match unit_index env (UMeth m), unit_index env (UInit (m, heap_site)) with
     | Some i, _ -> [ F.ExprStmt (F.Call (F.Func i, expr env ls (mk Self (TClass m.mcls) s.sloc) :: args')) ]
     | None, Some i -> [ F.ExprStmt (F.Call (F.Func i, args')) ]
     | None, None -> [ act TNone args ])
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
    | TArray _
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
    | TLiteral _ | TMaybe _ -> outside "a for over something other than a list")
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

(* What every break of a loop gives a value has one after the loop's else, where the flag (Context.Hidden.broke) says that a break
   ended it. The verified analysis of raises does not follow flags: such a name is given a value there by the compiler's word,
   an opaque one of its type, as what a | pattern captures is. *)
and block env ls (l : stmt list) =
  match[@warning "-4"] l with
  | ({ s = ForRange (_, _, _, _, body) | ForList (_, _, body) | ForIter (_, _, body) | While (_, body); _ } as loop)
    :: ({ s = If ({ e = Not { e = Local b; _ }; _ }, _, []); _ } as last) :: rest when Semantic.Context.Hidden.is_broke b.vname ->
    let target = match[@warning "-4"] loop.s with ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ] | _ -> [] in
    let given = List.filter (fun (v : var) -> v.vglobal = None && not v.boxed && v != b) (Option.value (at_breaks target body) ~default:[]) in
    let asked = List.filter (fun (v : var) -> List.exists (exists_stmt (fun s -> List.exists (exists_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with Local w -> w == v | _ -> false)) (stmt_exprs s))) rest) given in
    if asked <> [] && env.opq = 0 then outside "a name that every break of a loop gives a value";
    let after = List.map (function
        | F.If (c, e, []) -> F.If (c, e, List.map (fun (v : var) -> F.Assign (local env ls v, F.X (F.XOpaque (ty env v.vty, [], [], []), []))) asked)
        | s -> s) (stmts env ls last) in
    let first = stmts env ls loop in
    first @ after @ block env ls rest
  | s :: rest -> let first = stmts env ls s in first @ block env ls rest
  | [] -> []

(* The locals that a loop's [body] has given a value at each of its own breaks, those of [set] among them; None: it has none *)
and at_breaks (set : var list) (body : stmt list) : var list option =
  let both a b = match a, b with
    | None, o | o, None -> o
    | Some a, Some b -> Some (List.filter (fun v -> List.memq v b) a) in
  let found = ref None in
  (* what is assigned after the statements; None: nothing runs on *)
  let rec run set (l : stmt list) : var list option =
    match[@warning "-4"] l with
    | [] -> Some set
    | { s = ForRange (v, _, _, _, b) | ForList (v, _, b) | ForIter (v, _, b); _ } :: { s = If ({ e = Not { e = Local f; _ }; _ }, e, []); _ } :: rest
      when Semantic.Context.Hidden.is_broke f.vname -> on (both (at_breaks (v :: set) b) (run set e)) rest
    | s :: rest -> on (step set s) rest
  and on st rest = Option.bind st (fun set -> run set rest)
  and step set (s : stmt) : var list option =
    match[@warning "-4"] s.s with
    | Assign (v, _) -> Some (v :: set)
    | If (_, a, b) -> let a = run set a in both a (run set b)
    | Break -> found := both !found (Some set); None
    | Continue | Return _ | Raise _ -> None
    (* (a finally that breaks or goes on itself is followed from what held before) *)
    | Try (b, hs, o, f) ->
      let ran = on (run set b) o in
      let after = List.fold_left (fun acc h -> both acc (run set h.hbody)) ran hs in
      (match run set f with None -> None | Some _ -> after)
    | _ -> Some set in
  ignore (run set body);
  !found

(* [e] yielded: a row of the generator's *)
and yielded env ls (e : F.expr) =
  let g, t = Option.get ls.gen in
  let n, rest = match[@warning "-4"] tag_of t with Some (n, _ :: rest) -> (n, rest) | _ -> outside "a generator of no iterator type" in
  F.ExprStmt (F.Append (F.Local g, F.X (F.XTuple, tag n :: e :: List.map (fun t -> F.X (F.XOpaque (ty env t, [], [], []), [])) rest)))

(* A generator's body, its yields' local made first *)
and gen_body env ls (ret : ty) body =
  let g = fresh_local ls ret in
  ls.names <- (g, yields_name) :: ls.names;
  ls.gen <- Some (g, sub_ty ret);
  let b = block env ls body in
  (F.Assign (g, F.ListLit (row_ty env ret, [])) :: b) @ [ F.Return (Some (F.Local g)) ]

(* The unit of a method no subclass overrides, where the slice has it *)
and own_unit env (m : meth) = if m.moverrides = [] then unit_index env (UMeth (norm_meth m [] [])) else None

(* A comprehension (Comp: the statements that build its hidden local, then the local) where the
   slice's expressions cannot have statements: run before the statement, when nothing the
   statement evaluates before it can tell (only literals and locals: the comprehension's
   statements assign only its own locals), so the order of effects and exceptions is CPython's.
   The comprehensions of [x] evaluated first, and [x] with each of them its hidden local. *)
(* The test that a condition f(x) of a TypeIs[T] ends in (Check.told: [said] is the call, [is] the test, a TypeError where the
   two differ, then [is]): asked again in the place of the hidden local that holds it, so that the condition says what the
   test does. The same value: only tests of it and raises come between, and the test reads locals and fields alone. *)
and told_test (ss : stmt list) (h : var) : expr option =
  let rec reads (x : expr) = match[@warning "-4"] x.e with
    | Local v -> v.vglobal = None && not v.boxed
    | Self -> true
    | Field (o, _, _) -> reads o
    | _ -> false in
  let rec test (x : expr) = match[@warning "-4"] x.e with
    | IsInstance (a, _) | InstanceOf (a, _) | IsNone (a, _) -> reads a
    | Not a | Truth a -> test a
    | And xs | Or xs -> List.for_all test xs
    | _ -> false in
  let stops (s : stmt) = match[@warning "-4"] s.s with If (_, [ { s = Raise _; _ } ], []) -> true | _ -> false in
  let rec from (ss : stmt list) = match[@warning "-4"] ss with
    | { s = Assign (v, x); _ } :: rest when v == h -> if test x && List.for_all stops rest then Some x else None
    | _ :: rest -> from rest
    | [] -> None in
  from ss

and hoist_expr all (x : expr) : stmt list * expr =
  let pre = ref [] and ok = ref true in
  let rec go (x : expr) : expr =
    match[@warning "-4"] x.e with
    (* (inference compares types only: any of them) *)
    | _ when all && (match[@warning "-4"] x.e with Comp _ -> false | _ -> true) -> map_children go x
    | Comp (ss, h) when !ok || all ->
      pre := !pre @ ss;
      (match told_test ss h with Some test when not all -> { test with loc = x.loc } | _ -> Hir.mk (Local h) x.ty x.loc)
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

and hoist_stmt ?(all = false) (s : stmt) : stmt list * stmt =
  let with_ x mk = match hoist_expr all x with [], _ -> ([], s) | pre, x' -> (pre, { s with s = mk x' }) in
  match[@warning "-4"] s.s with
  | Assign (v, x) -> with_ x (fun x -> Assign (v, x))
  | AugLocal (v, op, x) when v.vglobal = None -> with_ x (fun x -> AugLocal (v, op, x))
  | ExprStmt x -> with_ x (fun x -> ExprStmt x)
  | Return (Some x) -> with_ x (fun x -> Return (Some x))
  | If (c, a, b) -> with_ c (fun c -> If (c, a, b))
  | ForList (v, xs, body) -> with_ xs (fun xs -> ForList (v, xs, body))
  | While (c, body) when all -> with_ c (fun c -> While (c, body))
  | ForIter (v, xs, body) when all -> with_ xs (fun xs -> ForIter (v, xs, body))
  | Unpack (vs, x) when all -> with_ x (fun x -> Unpack (vs, x))
  | Yield (x, v) when all -> with_ x (fun x -> Yield (x, v))
  | YieldFrom (x, v) when all -> with_ x (fun x -> YieldFrom (x, v))
  | Raise (Some x, v) when all -> with_ x (fun x -> Raise (Some x, v))
  | With (x, v, a, b, body) when all -> with_ x (fun x -> With (x, v, a, b, body))
  | SetField (o, c, f, x) when all -> with_ x (fun x -> SetField (o, c, f, x))
  | AugField (o, c, f, op, x) when all -> with_ x (fun x -> AugField (o, c, f, op, x))
  | SetIndex (l, i, x) when all -> with_ x (fun x -> SetIndex (l, i, x))
  | AugIndex (l, i, op, x) when all -> with_ x (fun x -> AugIndex (l, i, op, x))
  | ForRange (v, a, b, k, body) when all ->
    let pre, a = hoist_expr all a in
    let pre', b = hoist_expr all b in
    if pre @ pre' = [] then ([], s) else (pre @ pre', { s with s = ForRange (v, a, b, k, body) })
  | _ -> ([], s)

let params env ls (sg : signature) =
  List.map (fun (p : param) ->
      if p.pkind = VarArgs && env.opq = 0 then outside "a *args parameter";
      ignore (if p.pvar.boxed then plain_local env ls p.pvar else local env ls p.pvar);
      ty env (if p.pkind = VarArgs then p.pvar.vty else p.pty)) sg.params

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

(* The HIR with the combination's types for its type parameters (tsubst): each expression's
   type, and the type arguments of the calls in it. Expressions the slice does not take keep
   their own (the slice then leaves them out). *)
let rec sub_expr (x : expr) : expr =
  let x' = map_children sub_expr x in
  let e = match[@warning "-4"] x'.e with
    | Call (Generic (f, tys), xs, o) -> Call (Generic (f, List.map sub_ty tys), xs, o)
    | Call (GenericMethod (m, tys), xs, o) -> Call (GenericMethod (m, List.map sub_ty tys), xs, o)
    | e -> e in
  let copy = { x' with e; ty = sub_ty x.ty } in
  Range_bridge.copied ~from:x copy;
  (match[@warning "-4"] x.ty, copy.ty with TVar _, TFunc _ -> Semantic.Relations.Phys.replace any_value copy x.ty | _ -> ());
  copy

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

let new_locals init = { tbl = Hashtbl.create 8; tys = []; self = None; init; names = []; ftys = []; cells = []; pro = []; gen = None }

let init_fn env site (m : meth) : F.func =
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
      let sets = List.map2 (fun (p : param) a -> let x = local env ls p.pvar in
          (* (annotated in the base: no hole of this one's) *)
          ls.names <- (x, base_param) :: List.remove_assoc x ls.names;
          F.Assign (x, expr env ls a)) bm.msig.params args in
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
  let mk = F.Assign (s, F.Call (F.Ctor (cls_index env c, site), inits)) in
  ls.self <- Some s;
  let rest = block env ls rest in
  finish env ls ps (ty env (TClass c)) ((pre @ mk :: rest) @ [ F.Return (Some (F.Local s)) ])

(* What the compiler says an opaque part may raise rests on the ranges of the ints of the function it
   is in (float(n) of an n that may be past a float's range): its body translated with them *)
let in_ranges (ps : param list) body k = Semantic.Effects.with_ranges ps body (fun () -> k body)

(* Whether an instance's body compares functions, alone or in a container: the compiler refuses a program that calls one
   that does (Semantic.Passes.compared_functions), so this one is never called *)
let compares_functions (body : stmt list) =
  let rec func (t : ty) = match[@warning "-4"] t with
    | TFunc _ -> true
    | TOptional t | TMaybe t | TList t | TTupleOf t | TDict (_, t) -> func t
    | TTuple ts | TUnion ts -> List.exists func ts
    | _ -> false in
  let found = ref false in
  List.iter (iter_stmt (fun s -> List.iter (iter_expr (fun (x : expr) -> match[@warning "-4"] x.e with
      | Compare ((Eq | NotEq), a, _) when func a.ty -> found := true
      | Call (Builtin ({ bk = Contains _; _ }
                      | { info = { bcall = CMethod ("contains" | "index" | "count" | "remove")
                                         | CFunc ("snakehead::py_contains" | "snakehead::py_index" | "snakehead::py_count" | "snakehead::py_remove" | "snakehead::py_eq" | "snakehead::py_ne"); _ }; _ }),
              { ty = TList _ | TTuple _ | TTupleOf _ | TFunc _ as t; _ } :: _, _) when func t -> found := true
      | _ -> ())) (stmt_exprs s))) body;
  !found

let unit_fn env (u : unit_) : F.func =
  let bounded_of (ps : Syntax.Ast.type_param list) = List.filter_map (fun (p : Syntax.Ast.type_param) -> if p.tbound <> None then Some p.tname else None) ps in
  bounded := (match u with
      | UFunc f | UVal (FClo f | FRef f) -> bounded_of f.fast.type_params
      | UMeth m | UInit (m, _) -> bounded_of m.mast.type_params @ bounded_of (base_cls m.mcls).tparams);
  tsubst := (match u with UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
                      | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[] | UVal (FClo _) -> []);
  cur_unit := unit_name u;
  yields := (match[@warning "-4"] u with
      | UFunc { generator = Some _; fsig = { ret = TGen (y, _, _) | TIter y; _ }; _ } -> Some y
      | _ -> None);
  match u with
  | UFunc f ->
    let f = if !tsubst = [] then f else { f with body = List.map sub_stmt f.body } in
    if !tsubst <> [] && compares_functions f.body then outside "a comparison of functions, in an instance no program can call";
    if f.generator <> None && env.opq = 0 then outside "a generator";
    if f.extern <> None then outside "a host function";
    if f.captures <> [] || f.captures_self <> None then outside "a closure";
    if f.mono <> [] then outside "a generic function";
    let ls = new_locals false in
    let ps = params env ls f.fsig in
    let ret = match[@warning "-4"] f.fsig.ret with
      | t when f.generator = None || env.opq = 3 -> ty env t
      | TGen (_, _, r) | TCoro r -> ty env r
      | _ -> F.TNone in
    finish env ls ps ret (if f.generator <> None && env.opq = 3 then gen_body env ls f.fsig.ret f.body else in_ranges f.fsig.params f.body (block env ls))
  | UMeth m ->
    if m.mmono <> [] then outside "a generic method";
    let body = if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody in
    if !tsubst <> [] && compares_functions body then outside "a comparison of functions, in an instance no program can call";
    let ls = new_locals false in
    let self_ty = TClass m.mcls in
    let s = fresh_local ls self_ty in
    ls.self <- Some s;
    let ps = ty env self_ty :: params env ls m.msig in
    let ret = ty env m.msig.ret in
    finish env ls ps ret (in_ranges m.msig.params body (block env ls))
  | UInit (m, _) when env.opq = 3 && (match init_fn env heap_site { m with mbody = m.mbody } with _ -> false | exception Outside _ -> true) ->
    (* inference, an __init__ of another shape: an object, the __init__'s statements on it (a
       store of a field seen as any other's), the object *)
    let ls = new_locals true in
    let ps = params env ls m.msig in
    let t = TClass m.mcls in
    let s = fresh_local ls t in
    ls.self <- Some s;
    let body = block env ls (if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody) in
    finish env ls ps (ty env t) (F.Assign (s, F.X (F.XOpaque (ty env t, [], [], []), [])) :: body @ [ F.Return (Some (F.Local s)) ])
  | UInit (m, site) -> in_ranges m.msig.params m.mbody (fun _ -> init_fn env site m)
  | UVal kind ->
    (* a function value's function: its object first (the captured values its fields) *)
    let i = match index_of same_fv kind (List.map fst !fv_list) with Some i -> i | None -> outside "a function value the slice did not find" in
    let k = List.length env.classes + i in
    let ls = new_locals false in
    let s = fresh_local ls TNone in
    (match kind with
     | FClo f ->
       if f.generator <> None && env.opq <> 3 then outside "a generator";
       let ps = params env ls f.fsig in
       let own = match f.captures_self with
         | None -> []
         | Some c ->
           let o = fresh_flocal ls (ty env (TClass c)) in
           ls.self <- Some o;
           [ F.Assign (o, F.Field (F.Local s, k, 0)) ] in
       let caps = own @ List.mapi (fun j (v : var) ->
           let j = j + List.length own in
           if v.boxed then begin
             let c = fresh_flocal ls (F.TClass (cell_index env v)) in
             ls.cells <- (v.vid, c) :: ls.cells;
             F.Assign (c, F.Field (F.Local s, k, j))
           end else F.Assign (local env ls v, F.Field (F.Local s, k, j))) f.captures in
       ignore (fv_fields env kind);
       finish env ls (F.TClass k :: ps) (ty env f.fsig.ret) (caps @ (if f.generator <> None then gen_body env ls f.fsig.ret f.body else in_ranges f.fsig.params f.body (block env ls)))
     | FRef g ->
       let ps = params env ls g.fsig in
       let args = List.map (fun (p : param) -> F.Local (local env ls p.pvar)) g.fsig.params in
       if env.opq <> 3 && g.generator <> None then outside "a generator made";
       let gi = match unit_index env (UFunc g) with Some gi -> gi | None -> outside "a function value of a function outside the slice" in
       finish env ls (F.TClass k :: ps) (ty env g.fsig.ret) [ F.Return (Some (F.Call (F.Func gi, args))) ])

let rec exc_name (x : F.exc) = match[@warning "-4"] x with
  | F.XUser i | F.XObj (i :: _, _, _) | F.XClass (i :: _, _) -> (match List.nth_opt !user_excs i with Some c -> c.cname | None -> "?")
  | F.XObj ([], b, _) | F.XMsg (b, _) | F.XClass ([], b) -> exc_name b
  | x -> match List.find_opt (fun (_, y, _) -> y = x) excs with Some (n, _, _) -> n | None -> "?"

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

(* The kind a tag of inference's encodings is of (see [tagged]), "" for another type *)
let tag_name i = Hashtbl.fold (fun n (j, _) acc -> if j + abstract_from = i && String.starts_with ~prefix:"\000tag " n then String.sub n 5 (String.length n - 5) else acc) tvar_names ""

(* The nodes of a translated body that [here] counts *)
let rec count_e here (e : F.expr) =
  let kids = match e with
    | F.Call (_, args) | F.Format args | F.ListLit (_, args) | F.X (_, args) -> args
    | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) | F.Concat (a, b) | F.StrCompare (_, a, b)
    | F.Index (a, b) | F.Append (a, b) -> [ a; b ]
    | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> [ a ]
    | F.IfExp (c, a, b) -> [ c; a; b ]
    | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _ -> [] in
  List.fold_left (fun n a -> n + count_e here a) (if here e then 1 else 0) kids

let rec count_s here (s : F.stmt) =
  let e = count_e here in
  let block = List.fold_left (fun n s -> n + count_s here s) 0 in
  match s with
  | F.Assign (_, a) | F.ExprStmt a | F.Return (Some a) | F.SetGlobal (_, a) -> e a
  | F.SetField (o, _, _, a) -> e o + e a
  | F.If (c, a, b) -> e c + block a + block b
  | F.While (c, b) -> e c + block b
  | F.ForRange (_, a, b, _, body) -> e a + e b + block body
  | F.SetIndex (a, b, c) -> e a + e b + e c
  | F.ListLoop (_, _, _, body) -> block body
  | F.Print args -> List.fold_left (fun n a -> n + e a) 0 args
  | F.Try (b, hs, o, f) -> block b + List.fold_left (fun n (_, h) -> n + block h) 0 hs + block o + block f
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> 0

let opaques_s = count_s (fun e -> match[@warning "-4"] e with F.X (F.XOpaque _, _) -> true | _ -> false)

(* The parts of a body whose types the translation takes from the compiler (inference's report:
   what its types rest on): an opaque part, but for the ones that stand for a choice or a kind's
   tag, and a virtual call, whose result is of the overridden method's (the Callable's) type *)
let given_types_s = count_s (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque ((F.TBool | F.TParam _) as t, _, _, _), []) -> (match[@warning "-4"] t with F.TParam i -> tag_name i = "" | _ -> false)
    | F.X (F.XOpaque _, _) | F.Call (F.Virt _, _) -> true
    | _ -> false)

(* The frame sites a translated body makes objects of in a loop: a constructor's own, or a
   maker's ([makers]: each maker's function, with its site) *)
let loop_sites makers (fn : F.func) =
  let site (e : F.expr) = match[@warning "-4"] e with
    | F.Call (F.Ctor (_, s), _) when Semantic.Escape.is_frame s -> Some s
    | F.Call (F.Func f, _) -> List.assoc_opt f makers
    | _ -> None in
  let found = ref [] in
  let rec go in_loop (s : F.stmt) =
    let block = List.iter (go in_loop) and loop = List.iter (go true) in
    let note e = ignore (count_e (fun e -> (match site e with Some s when not (List.mem s !found) -> found := s :: !found | _ -> ()); false) e) in
    match s with
    | F.If (c, a, b) -> (if in_loop then note c); block a; block b
    | F.While (c, b) -> note c; loop b
    | F.ForRange (_, _, _, _, b) | F.ListLoop (_, _, _, b) -> loop b
    | F.Try (b, hs, o, f) -> block b; List.iter (fun (_, h) -> block h) hs; block o; block f
    | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) | F.SetGlobal (_, e) -> if in_loop then note e
    | F.SetField (o, _, _, e) -> if in_loop then (note o; note e)
    | F.SetIndex (a, b, e) -> if in_loop then (note a; note b; note e)
    | F.Print es -> if in_loop then List.iter note es
    | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> () in
  List.iter (go false) fn.fbody;
  List.rev !found

(* How a claim of the compiler's about an accepted function fares: verified, whatever the opaque
   parts of the program do; verified given the compiler's summaries (raise sets, escapes) for
   them; or not verified. A theorem is about a whole program, so a function whose claim is not
   verified is taken at its worst by its callers (any exception, every argument kept): the claim
   of a function verified here rests on no other function's that is not. *)
type partial = Worst | Trusted | Unverified

(* An accepted function's raise set (Raises.v) and frame placement (Escape.v). Beyond, or an
   escape: what the function's own statements do, its opaque parts taken to raise and keep nothing and
   the functions it calls to keep to the compiler's word: a bug of the compiler. *)
type raises = Raises of partial | Raises_beyond of string list
type frame = Frame of partial | Frame_escapes

(* How the reuse of a frame object's storage at each iteration of a loop fares (Reuse.v), over the
   function's sites in loops, how many: verified; verified given the compiler's summaries for
   opaque parts of the program; not verified, because of what another function may do with such
   an object; or the function itself may read an object whose storage is reused *)
type reuse = No_loop | Reuse_verified of int | Reuse_trusted of int | Reuse_unverified of int | Reuse_read

(* Accepted by the verified checker, with how many constructs outside the slice taken as opaque
   parts. A function rejected for its opaque parts alone (the worst case may be what the checker
   cannot type) is left out: its callers take a call of it as an opaque part. *)
type verdict = Accepted of int * raises * frame * reuse | Rejected | Left_out of string

(* What the compiler says a function leaves as it was, where it says so, and how that fares
   (Effects.v): its side-effect level below Heap, and that it allocates nothing. [breaks]: the
   claims its own statements break, whatever the functions it calls do: a bug of the compiler *)
type effects = { level : (level * partial) option; no_alloc : partial option; breaks : string list }

(* The program in the slice: the classes and functions inside it, and the translation. *)
type sliced = { all : unit_ list; env : env; inside : unit_ list; fp : F.program }

(* The instantiations of generic functions, classes and methods the program makes,
   transitively: those its functions name, then those of each instantiation's body (its type
   parameters read as its types). At most 64 functions and classes, and no types that nest more than
   four deep, so that they end: every method of a class's instance is one, called or not, and a
   method may name an instance of a larger type (def wrap(self) -> Box[list[T]]) *)
let find_insts (bodies : ((string * ty) list * stmt list) list) =
  let found = ref [] and work = Queue.create () in
  let count = ref 0 in
  let rec depth (t : ty) =
    let d = ref 0 in
    ignore (Semantic.Types.map_ty (fun u -> d := max !d (1 + depth u); u) t);
    !d in
  let deep tys = List.exists (fun t -> depth t > 4) tys in
  let names ps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) ps in
  let push binding body = Queue.add (binding, body) work in
  let limit tys = !count >= 64 || deep tys in
  let add f tys =
    if f.fast.type_params <> [] && not_constrained f && f.mono = [] && List.length tys = List.length f.fast.type_params && List.for_all concrete tys
       && not (List.exists (fun (h, k) -> h == f && List.for_all2 equal_ty k tys) !found) then
      if limit tys then beyond f.name tys
      else begin
        incr count;
        found := (f, tys) :: !found;
        push (List.combine (names f.fast.type_params) tys) f.body
      end in
  let add_meth c (m : meth) binding =
    if not (List.exists (fun ((m' : meth), (b, k)) -> b == m && m'.mcls == c && same_tys k (List.map snd binding)) !meth_copies) then begin
      push binding (copy_meth c m binding).mbody
    end in
  let add_class (g : cls) tys =
    if generic_fits g && List.length tys = List.length g.tparams && List.for_all concrete tys && class_copy g tys = None then
      if limit tys then beyond g.cname tys else begin
      incr count;
      let binding = List.combine (names g.tparams) tys in
      let saved = !tsubst in
      tsubst := binding;
      (* the class named in itself (next: Node[T] | None) is the instance too *)
      let self_inst = { g with origin = Some g; targs = tys; tparams = [] } in
      let rec inst (t : ty) = match[@warning "-4"] t with TClass c when c == g -> TClass self_inst | t -> Semantic.Types.map_ty inst t in
      let fields = List.map (fun (f : field) -> (f, { f with fty = sub_ty (inst f.fty) })) g.fields in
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
            | Call (GenericMethod (m, tys), o :: _, _) when not (deep (List.map sub_ty tys)) && List.for_all (fun t -> concrete (sub_ty t)) tys ->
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

let program_units ~opq (p : program) =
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
      (match inherited_init c with Some m -> [ UInit (m, heap_site) ] | None -> [])
      @ List.map (fun (m : meth) -> if m.mname = "__init__" then UInit (m, heap_site) else UMeth m) (class_meths c)) classes
  (* the methods of the classes outside the slice (an __init__ among them): functions of an
     object of an abstract type *)
  @ List.concat_map (fun (c : cls) ->
      if List.memq c classes || protocol_class c <> None || c.tparams <> [] || c.cbuiltin || c.chost <> None then []
      else List.filter_map (fun (m : meth) -> if m.mast.type_params <> [] || m.mhost <> None then None else Some (UMeth m)) c.methods) (program_classes p)
  |> fun units ->
  (* the program's function values, each kind with its type, and a unit for each kind *)
  List.iter (fun u ->
      let body, binding = match u with
        | UFunc f -> (f.body, Option.value (List.assq_opt f !mono_binding) ~default:[])
        | UMeth m | UInit (m, _) -> (m.mbody, Option.value (List.assq_opt m !meth_binding) ~default:[])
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
  |> fun units ->
  (* a maker for each site in a frame whose class has an __init__ *)
  if opq <> 1 && opq <> 2 then units
  else begin
    let makers = ref [] in
    List.iter (fun u ->
        tsubst := (match u with
            | UFunc f -> Option.value (List.assq_opt f !mono_binding) ~default:[]
            | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[]
            | UVal _ -> []);
        let body = match u with UFunc f | UVal (FClo f) -> f.body | UMeth m | UInit (m, _) -> m.mbody | UVal (FRef _) -> [] in
        List.iter (iter_expr (fun (e : expr) -> match[@warning "-4"] e.e with
            | Call (Ctor (c, site), _, _) when Semantic.Escape.is_frame site ->
              (match init_of (made_cls e c) with
               | Some m when not (List.exists (fun x -> same_unit x (UInit (m, site))) !makers) -> makers := UInit (m, site) :: !makers
               | _ -> ())
            | _ -> ())) (block_exprs body);
        tsubst := []) units;
    units @ List.rev !makers
  end

(* One claim of the compiler's about the function numbered so in the slice, made wrong: a class left
   out of its raise set, another type for its result or for a parameter, a parameter lent
   (snakehead-formal mutate) *)
type mutation = No_raise of int * int | Other_return of int | Other_param of int * int | Lent of int * int
let mutation : mutation option ref = ref None

let another (t : F.ty) = if t = F.TStr then F.TInt else F.TStr
(* (nothing asks for a number without a mutation) *)
let number_in all u = if !mutation = None then -1 else Option.value (index_of same_unit u all) ~default:(-1)
let mutated_func i (fn : F.func) = match !mutation with
  | Some (Other_return j) when i = j -> { fn with F.fret = another fn.fret }
  | Some (Other_param (j, k)) when i = j -> { fn with F.fparams = List.mapi (fun n t -> if n = k then another t else t) fn.fparams }
  | Some (No_raise _ | Other_return _ | Other_param _ | Lent _) | None -> fn

let slice ?(run = false) ?(opq = 0) ?(without = []) (p : program) : sliced =
  let all = program_units ~opq p in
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
  let env, inside = settle (List.filter (fun u -> not (List.exists (same_unit u) without)) all) in
  (* (by its number among all, which leaving a function out does not change) *)
  let translated = List.map (fun u -> mutated_func (number_in all u) (unit_fn env u)) inside in
  let fp = { F.classes = List.map (fun (c : cls) -> List.map (fun (f : field) -> ty env f.fty) (layout c)) classes
                         @ List.map (fun (k, _) -> try fv_fields env k with Outside _ -> []) !fv_list
                         @ List.map (fun (v : var) -> [ (try ty env v.vty with Outside _ -> F.TAny) ]) !cell_list;
             funcs = translated; meta = []; rt = Runtime.runtime } in
  { all; env; inside; fp }

let unit_body = function UFunc f | UVal (FClo f) -> f.body | UMeth m | UInit (m, _) -> m.mbody | UVal (FRef _) -> []

(* The checks' own controls (snakehead-formal check --forget-raise, --lend-all): the compiler's word made
   wrong, which the checks must refuse: a class left out of every raise set, every parameter lent *)
let forget_raise : string option ref = ref None
let lend_all = ref false


(* The compiler's raise set of a function of the slice: an __init__'s is its C(...)'s. *)
let unit_raises = function
  (* (a StopIteration that leaves a generator's body becomes a RuntimeError, PEP 479) *)
  | UFunc f when f.generator <> None && List.memq Semantic.Exceptions.runtime_error (base_func f).raises ->
    Semantic.Exceptions.stop_iteration :: (base_func f).raises
  | UFunc f | UVal (FRef f) -> (base_func f).raises | UMeth m | UInit (m, _) -> m.mraises | UVal (FClo f) -> f.raises

(* Its parameters the compiler lets borrow (Escape): a method's object is the first. *)
let unit_borrowed u =
  let open Semantic.Escape in
  (* a parameter whose values hold no object is taken as kept: no frame object can be one. A
     tuple too: the compiler's word is of the tuple, not of what is in it, and it puts no object
     stored in one in a frame (the callers are checked to pass none) *)
  (* (a type parameter: what the instance has for it) *)
  let binding = match u with
    | UFunc f | UVal (FRef f) -> List.assq_opt f !mono_binding
    | UMeth m | UInit (m, _) -> List.assq_opt m !meth_binding
    | UVal (FClo _) -> None in
  let rec no_refs (t : ty) = match[@warning "-4"] t with
    | TVar n -> (match Option.bind binding (List.assoc_opt n) with Some (TVar _) | None -> false | Some t -> no_refs t)
    | TMaybe t -> no_refs t
    | TInt | TBool | TNone | TStr | TFloat | TBytes | TEnum _ | TFixed _ | TLiteral _ | TTuple _ -> true
    | TUnion ts -> List.for_all no_refs ts
    | _ -> false in
  let b (p : param) e = e && not (no_refs p.pty) in
  match u with
  | UFunc { name = "lambda"; fsig; _ } -> List.map (fun _ -> false) fsig.params   (* only called as a value: below *)
  | UFunc f -> List.mapi (fun i p -> b p (not (arg_escapes (Func (base_func f)) i))) f.fsig.params
  | UMeth m -> not (arg_escapes (Method (base_meth m)) 0)
               :: List.mapi (fun i p -> b p (not (arg_escapes (Method (base_meth m)) (i + 1)))) m.msig.params
  | UInit (m, _) -> List.mapi (fun i p -> b p (not (arg_escapes (Ctor (base_cls m.mcls, 0)) i))) m.msig.params
  (* a function value's: its object only lent (its body reads its fields first; the escape check
     verifies it) *)
  (* a call of a function value takes every argument for one that escapes (SPEC.md 5.1), so that
     its parameters are the caller's to give away *)
  | UVal (FClo f | FRef f) -> true :: List.map (fun _ -> false) f.fsig.params

(* The opaque constructs of a translated body. *)
(* The compiler's side-effect level of a unit (Semantic.Levels) *)
let unit_level u =
  let of_key k = Option.value (Hashtbl.find_opt Semantic.Levels.func_levels k) ~default:Heap in
  match u with
  | UFunc f -> of_key (Semantic.Levels.key_func f)
  | UMeth m | UInit (m, _) ->
    (* a class's own, or (an inherited __init__) that of the nearest class above that has it *)
    let rec find (k : cls) =
      match Hashtbl.find_opt Semantic.Levels.func_levels (Semantic.Levels.key_meth { m with mcls = k }), k.base with
      | Some l, _ -> l
      | None, Some b -> find (generic_of b)
      | None, None -> Heap in
    find m.mcls
  | UVal _ -> Heap

(* Whether the compiler says a unit allocates nothing (an __init__: the one that makes its
   object at a site in a frame) *)
let unit_no_alloc = function
  | UFunc f -> f.generator = None && (base_func f).unsafe = None   (* a combination of a constrained generic function: its own *)
  | UMeth m -> m.munsafe = None
  | UInit (m, s) -> s <> heap_site && m.munsafe = None
  | UVal _ -> false

(* The compiler's word on what each function changes and allocates, checked (Effects.v) for the
   functions of [inside]: the largest set of those it makes the claim for whose bodies keep it,
   calling only one another. With [calm], the claim is taken from the compiler for opaque parts.
   For each: whether the level holds, whether it allocates nothing, and the claims its own
   statements break. *)
let side_effects (sl : sliced) frame ~calm =
  let units = Array.of_list sl.inside in
  let hold ?(funcs = Array.of_list sl.fp.funcs) ok allow claimed =
    (* the locals only ever given a new object: an __init__'s own *)
    let fresh i (fn : F.func) =
      if not (allow F.OFresh) then []
      else
        match units.(i) with
        | UInit _ ->
          let ass = List.concat_map F.assigns fn.fbody in
          List.sort_uniq compare (List.filter_map (fun (x, e) -> match[@warning "-4"] e with F.Call (F.Ctor _, _) -> Some x | _ -> None) ass)
          |> List.filter (fun x -> x >= List.length fn.fparams
                                   && List.for_all (fun (y, e) -> y <> x || match[@warning "-4"] e with F.Call (F.Ctor _, _) -> true | _ -> false) ass)
        | UFunc _ | UMeth _ | UVal _ -> [] in
    let cs = Array.mapi (fun i u -> if claimed u then Some (fresh i funcs.(i)) else None) units in
    let any = List.map (fun _ -> Some []) sl.inside in   (* every call taken as keeping the claim *)
    let own = List.mapi (fun i c -> match c with
        | Some fr -> List.for_all (F.eff_s allow any fr) funcs.(i).fbody
        | None -> true) (Array.to_list cs) in
    let again = ref true in
    while !again do
      again := false;
      let l = Array.to_list cs in
      Array.iteri (fun i c -> match c with
          | Some fr when not (List.for_all (F.eff_s allow l fr) funcs.(i).fbody) -> cs.(i) <- None; again := true
          | Some _ | None -> ()) cs
    done;
    let l = Array.to_list cs in
    let held = ok l in
    List.map2 (fun c own -> (held && c <> None, own)) l own in
  let fp = sl.fp in
  let pure = hold (F.pure_ok fp calm) (F.allow_pure calm) (fun u -> unit_level u = Pure) in
  let ordered = hold (F.ordered_ok fp calm) (F.allow_ordered calm) (fun u -> unit_level u <> Heap) in
  (* (what a raise evaluates for its exception does not count: a path that raises may allocate) *)
  let rec quiet (l : F.stmt list) = match[@warning "-4"] l with
    | F.ExprStmt (F.X (F.XOpaque (F.TNone, _, _, _), _)) :: (F.Raise _ as r) :: rest -> r :: quiet rest
    | s :: rest -> deep s :: quiet rest
    | [] -> []
  and deep (s : F.stmt) = match s with
    | F.If (c, a, b) -> F.If (c, quiet a, quiet b)
    | F.While (c, b) -> F.While (c, quiet b)
    | F.ForRange (x, a, b, k, body) -> F.ForRange (x, a, b, k, quiet body)
    | F.ListLoop (x, t, k, body) -> F.ListLoop (x, t, k, quiet body)
    | F.Try (b, hs, o, f) -> F.Try (quiet b, List.map (fun (c, h) -> (c, quiet h)) hs, quiet o, quiet f)
    | (F.Assign _ | F.SetField _ | F.ExprStmt _ | F.SetIndex _ | F.SetGlobal _ | F.Print _ | F.Return _ | F.Raise _
      | F.Break | F.Continue | F.Pass) as s -> s in
  let raising = { fp with F.funcs = List.map (fun (f : F.func) -> { f with F.fbody = quiet f.fbody }) fp.funcs } in
  let noalloc = hold ~funcs:(Array.of_list raising.funcs) (F.noalloc_ok raising calm frame) (F.allow_noalloc calm frame) unit_no_alloc in
  let level = List.map2 (fun u (p, o) -> match unit_level u with Pure -> p | Ordered -> o | Heap -> (false, true)) sl.inside (List.combine pure ordered) in
  List.map2 (fun (l, lown) (a, aown) ->
      (l, a, (if lown then [] else [ "CHANGES AN OBJECT OR PRINTS" ]) @ if aown then [] else [ "ALLOCATES" ])) level noalloc

(* A translated body with [e] in place of each opaque part, and [s] of each simple statement *)
let rec map_e f (e : F.expr) : F.expr =
  let g = map_e f in
  let l = List.map g in
  f (match e with
    | F.Call (c, args) -> F.Call (c, l args)
    | F.Format args -> F.Format (l args)
    | F.ListLit (t, args) -> F.ListLit (t, l args)
    | F.X (op, args) -> F.X (op, l args)
    | F.Arith (op, a, b) -> F.Arith (op, g a, g b)
    | F.Compare (op, a, b) -> F.Compare (op, g a, g b)
    | F.And (a, b) -> F.And (g a, g b)
    | F.Or (a, b) -> F.Or (g a, g b)
    | F.Concat (a, b) -> F.Concat (g a, g b)
    | F.StrCompare (op, a, b) -> F.StrCompare (op, g a, g b)
    | F.Index (a, b) -> F.Index (g a, g b)
    | F.Append (a, b) -> F.Append (g a, g b)
    | F.Neg a -> F.Neg (g a)
    | F.Not a -> F.Not (g a)
    | F.Field (a, c, i) -> F.Field (g a, c, i)
    | F.IsNone (a, b) -> F.IsNone (g a, b)
    | F.NotNone a -> F.NotNone (g a)
    | F.Len a -> F.Len (g a)
    | F.IfExp (c, a, b) -> F.IfExp (g c, g a, g b)
    | (F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _) as e -> e)

(* [cond]: a condition; [int]: a range's bound; [simple]: a statement with no block in it *)
let rec map_s ~cond ~int ~simple (s : F.stmt) : F.stmt =
  let b = List.map (map_s ~cond ~int ~simple) in
  match s with
  | F.If (c, x, y) -> F.If (cond c, b x, b y)
  | F.While (c, x) -> F.While (cond c, b x)
  | F.ForRange (i, x, y, k, body) -> F.ForRange (i, int x, int y, k, b body)
  | F.ListLoop (x, t, k, body) -> F.ListLoop (x, t, k, b body)
  | F.Try (x, hs, o, f) -> F.Try (b x, List.map (fun (c, h) -> (c, b h)) hs, b o, b f)
  | F.Assign _ | F.ExprStmt _ | F.Return _ | F.SetField _ | F.SetIndex _ | F.Print _ | F.SetGlobal _
  | F.Raise _ | F.Break | F.Continue | F.Pass -> simple s

let has_opaque (e : F.expr) = count_e (fun e -> match[@warning "-4"] e with F.X (F.XOpaque _, _) -> true | _ -> false) e > 0

(* [fn] with [f] of each of its expressions *)
let with_exprs f (fn : F.func) : F.func =
  let e = map_e f in
  let simple (s : F.stmt) = match s with
    | F.Assign (x, a) -> F.Assign (x, e a)
    | F.ExprStmt a -> F.ExprStmt (e a)
    | F.Return a -> F.Return (Option.map e a)
    | F.SetField (o, c, i, a) -> F.SetField (e o, c, i, e a)
    | F.SetIndex (l, i, a) -> F.SetIndex (e l, e i, e a)
    | F.Print args -> F.Print (List.map e args)
    | F.SetGlobal (g, a) -> F.SetGlobal (g, e a)
    | (F.If _ | F.While _ | F.ForRange _ | F.ListLoop _ | F.Try _ | F.Raise _ | F.Break | F.Continue | F.Pass) as s -> s in
  { fn with fbody = List.map (map_s ~cond:e ~int:e ~simple) fn.fbody }

(* [fn] as the escape check reads it: a value read as another type is that value ([same]) *)
let same_values = with_exprs (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque (_, [ _ ], [], bs), [ a ]) when bs = same -> a
    (* (one that may raise: the local read, then an error or not, and it) *)
    | F.X (F.XOpaque (_, [ t ], rs, bs), [ (F.Local _ as a) ]) when bs = same ->
      F.IfExp (F.X (F.XOpaque (F.TBool, [ t ], rs, [ true ]), [ a ]), a, a)
    | e -> e)

(* ... and an argument of a parameter that is an int, a bool or a str is an expression of its value that no object comes from
   (the escape check, whose theorem knows no types, follows locals: the int of a `T | int` that holds a borrowed T, where a test
   says that it is the int). The call was accepted, so its argument is of the parameter's type. *)
let scalar_arguments (funcs : F.func list) =
  let params = Array.of_list (List.map (fun (fn : F.func) -> Array.of_list fn.fparams) funcs) in
  let param f i = if f < Array.length params && i < Array.length params.(f) then Some params.(f).(i) else None in
  let value (t : F.ty option) (a : F.expr) = match[@warning "-4"] t, a with
    | Some F.TInt, F.Local _ -> F.Arith (F.Add, a, F.Int Z.zero)
    | Some F.TBool, F.Local _ -> F.Not (F.Not a)
    | Some F.TStr, F.Local _ -> F.Concat (a, F.Str [])
    | _ -> a in
  with_exprs (fun e -> match[@warning "-4"] e with
      | F.Call (F.Func f, args) -> F.Call (F.Func f, List.mapi (fun i a -> value (param f i) a) args)
      | F.Call (F.Virt ((((_, f) :: _) as tbl), s), args) ->
        let at i = let t = param f i in if List.for_all (fun (_, g) -> param g i = t) tbl then t else None in
        F.Call (F.Virt (tbl, s), List.mapi (fun i a -> value (at i) a) args)
      | e -> e)

(* The same with opaque parts that keep none of their arguments, but for those of the translation's
   own (which raise nothing even in the worst case): a store into a module variable keeps its value *)
let lending fn = with_exprs (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque (t, ts, (_ :: _ as rs), bs), args) -> F.X (F.XOpaque (t, ts, rs, List.map (fun _ -> true) bs), args)
    | e -> e) (same_values fn)

let opaques_of (fn : F.func) = List.fold_left (fun n s -> n + opaques_s s) 0 fn.fbody

(* Why the checker rejects [fn], where it is one of two things it cannot see: that a match which
   covers every value (the compiler marks the place) or a `while True` has no way past it, or that a
   type the slice has no rules for passes for another (a Generator for an Iterator). None: anything
   else. [again]: the function translated once more *)
let unseen ~again classes sg (fn : F.func) =
  let given flag =
    Fun.protect ~finally:(fun () -> flag := false) (fun () -> flag := true; again ()) in
  let one i = F.TParam (if i >= abstract_from then abstract_from else i) in
  let classes' = List.map (List.map (F.inst one Fun.id)) classes and sg' = List.map (F.inst_sig one Fun.id) sg in
  if F.check_func classes sg (given no_way_past) then Some "a match or a while True with no way past it"
  else if F.check_func classes' sg' (F.inst_func one Fun.id Fun.id fn) then Some "a type outside the slice passes for another"
  else None

(* The program's functions the verified checker accepts, with those it rejects: a function it
   rejects for its opaque parts, or for what it cannot see, is left out, and a call of it an opaque part,
   until all that is left passes; one it rejects for its own statements stays, and is reported *)
let checked_slice (p : program) : sliced * (unit_ * string option) list =
  let rec go without =
    let sl = slice ~opq:1 ~without:(List.map fst without) p in
    let sg = F.sigs sl.fp in
    let bad = List.concat (List.map2 (fun u (fn : F.func) ->
        if F.check_func sl.fp.classes sg fn then []
        else
          match unseen ~again:(fun () -> mutated_func (number_in sl.all u) (unit_fn sl.env u)) sl.fp.classes sg fn with
          | None when opaques_of fn = 0 -> []
          | why -> [ (u, why) ]) sl.inside sl.fp.funcs) in
    if bad = [] then (sl, without) else go (bad @ without) in
  go []

(* The compiler's raise sets over the whole program: those that hold where a function whose set
   does not is taken to raise anything (then raises_sound is about the program), with the sets
   so taken *)
let settle_raises claims (funcs : F.func list) =
  let claimed = Array.of_list claims in
  let held = Array.map (fun _ -> true) claimed in
  let again = ref true in
  while !again do
    again := false;
    let l = Array.to_list claimed in
    List.iteri (fun i fn ->
        if held.(i) && not (F.func_raises_ok l i fn) then begin
          held.(i) <- false;
          claimed.(i) <- [ exc_of Semantic.Exceptions.base_exc ];
          again := true
        end) funcs
  done;
  let l = Array.to_list claimed in
  if not (List.for_all Fun.id (List.mapi (F.func_raises_ok l) funcs)) then Array.fill held 0 (Array.length held) false;
  (held, l)

(* The compiler's frame placement likewise: a function that may let go of an object it is lent, or
   of one it places, is taken to keep every argument, and its objects as placed on the heap
   (then escape_sound is about the program, with the sites left). [makers]: each function that
   makes the object of a site, with it *)
let settle_frames frame borrowed makers (funcs : F.func list) =
  let lent = Array.of_list borrowed in
  let held = Array.map (fun _ -> true) lent in
  let frame = ref frame in
  let sites_of (fn : F.func) =
    let calls = ref [] in
    let note (e : F.expr) =
      (match[@warning "-4"] e with
       | F.Call (F.Func g, _) -> calls := g :: !calls
       | F.Call (F.Virt (tbl, _), _) -> calls := List.map snd tbl @ !calls
       | _ -> ());
      false in
    List.iter (fun s -> ignore (count_s note s)) fn.fbody;
    List.fold_left sites_s [] fn.fbody @ List.concat_map (fun g -> List.filter_map (fun (m, s) -> if m = g then Some s else None) makers) !calls in
  let sites = List.map sites_of funcs in
  let mk () = List.filter_map (fun (i, s) -> if List.mem s !frame then Some i else None) makers in
  let ok i fn = F.func_esc_ok !frame (Array.to_list lent) (mk ()) i fn in
  let again = ref true in
  while !again do
    again := false;
    List.iteri (fun i fn ->
        if held.(i) && not (ok i fn) then begin
          held.(i) <- false;
          lent.(i) <- List.map (fun _ -> false) lent.(i);
          let mine = List.nth sites i in
          frame := List.filter (fun s -> not (List.mem s mine)) !frame;
          again := true
        end) funcs
  done;
  let all = List.for_all Fun.id (List.mapi ok funcs) in
  List.iteri (fun i mine ->
      if not all || List.exists (fun s -> Semantic.Escape.is_frame s && not (List.mem s !frame)) mine then held.(i) <- false) sites;
  (held, !frame, Array.to_list lent)

(* Each function of the program with its verdict, in the program's order: a construct outside
   the slice is taken as opaque (once with its worst case, once with the compiler's summaries
   of it), so only what the slice cannot express at all leaves a function out. *)
let check (p : program) : (unit_ * verdict * effects) list =
  let worst, without = checked_slice p in
  let trusted = slice ~opq:2 ~without:(List.map fst without) p in
  let { all; env; inside; fp } = worst in
  let sg = F.sigs fp in
  let same = List.length trusted.inside = List.length inside && List.for_all2 same_unit trusted.inside inside in
  let trusted = if same then trusted else worst in
  let mild = { worst with fp = { fp with funcs = List.map lending fp.funcs } } in
  let forgotten x = !forget_raise <> Some (exc_name x) in
  let number u = number_in all u in
  let unit_raises u = match[@warning "-4"] !mutation with
    | Some (No_raise (i, k)) when number u = i -> List.filteri (fun n _ -> n <> k) (unit_raises u)
    | Some _ | None -> unit_raises u in
  let claims = List.map (fun u -> List.filter forgotten (List.map class_exc (unit_raises u))) inside in
  let borrowed = List.map (fun u -> let l = unit_borrowed u in if !lend_all then List.map (fun _ -> true) l
      else match[@warning "-4"] !mutation with
        | Some (Lent (i, k)) when number u = i -> List.mapi (fun n b -> b || n = k) l
        | Some _ | None -> l) inside in
  (* the compiler's placement: the sites it puts in a frame, the parameters it lets borrow *)
  let frame_of (fp : F.program) = List.filter Semantic.Escape.is_frame
      (List.sort_uniq compare (List.fold_left (fun acc (fn : F.func) -> List.fold_left sites_s acc fn.fbody) [] fp.funcs)) in
  let frame = frame_of fp in
  let makers = List.concat (List.mapi (fun i u -> match u with
      | UInit (_, s) when s <> heap_site -> [ (i, s) ]
      | UInit _ | UFunc _ | UMeth _ | UVal _ -> []) inside) in
  let mk = List.map fst makers in
  (* the raise sets, of the program where what relations between values keep from raising does not: what the verified walk
     proves of that, and with the compiler's word for the rest *)
  let related opq (sl : sliced) f =
    let r = safely f (fun () -> slice ~opq ~without:(List.map fst without) p) in
    if List.compare_lengths r.inside inside = 0 && List.for_all2 same_unit r.inside inside then r else sl in
  let raising_worst, raising_given =
    if not (Range_bridge.any_place ()) then (worst, trusted)
    else (related 1 worst Range_bridge.place_proven, if same then related 2 trusted (fun _ -> true) else trusted) in
  let raises_worst, claims_worst = settle_raises claims raising_worst.fp.funcs in
  let raises_given, claims_given = settle_raises claims raising_given.fp.funcs in
  let flowing (sl : sliced) = { sl with fp = { sl.fp with funcs = List.map (fun fn -> scalar_arguments sl.fp.funcs (same_values fn)) sl.fp.funcs } } in
  let worst_flow = flowing worst and trusted_flow = flowing trusted in
  let frames_worst, _, lent_worst = settle_frames frame borrowed makers worst_flow.fp.funcs in
  let frames_given, _, lent_given = settle_frames (frame_of trusted.fp) borrowed makers trusted_flow.fp.funcs in
  let how worst given i = if worst.(i) then Worst else if given.(i) then Trusted else Unverified in
  (* what the function does itself: with the compiler's own raise sets for the opaque parts *)
  let raises i =
    let fn = List.nth raising_given.fp.funcs i in
    if F.func_raises_ok claims i fn then Raises (how raises_worst raises_given i)
    else
      let own = snd (F.rss claims (List.init (List.length fn.fparams) Fun.id) fn.fbody) in
      let beyond = List.filter (fun x -> not (F.handles (List.nth claims i) x)) own in
      Raises_beyond (List.sort_uniq compare (List.map exc_name beyond)) in
  (* what the function does itself likewise: its opaque parts keeping what the compiler says they do *)
  let frames i =
    if F.func_esc_ok (frame_of trusted.fp) borrowed mk i (List.nth trusted_flow.fp.funcs i) then Frame (how frames_worst frames_given i) else Frame_escapes in
  let reuse i =
    let judge (sl : sliced) claims borrowed s =
      let mk = List.filter_map (fun (j, s') -> if s' = s then Some j else None) makers in
      let fn = List.nth sl.fp.funcs i in
      (* no caller lends the function an object of the site: checked with the rest *)
      let bs = List.mapi (fun j l -> if j = i then List.map (fun _ -> false) l else l) borrowed in
      let making = List.filter (fun (_, e) -> F.makes s mk e) (List.concat_map F.assigns fn.fbody) in
      let x = match making with (x, _) :: _ -> x | [] -> 0 in
      (* by the verified analysis of raises, with the makers' sets (each checked): making the
         object raises nothing, so that a try around it does not matter *)
      let every = List.init (List.length (F.flocals fn)) Fun.id in
      let calm = List.for_all (fun (_, e) -> snd (F.rss claims every [ F.ExprStmt e ]) = []) making in
      if F.reuse_ok sl.fp s bs mk calm i x then `Ok
      else
        let kept = F.kept [ s ] bs mk i fn in
        if List.for_all (( = ) x) kept && List.for_all (F.reuse_stmt s mk calm kept x false) fn.fbody then `Elsewhere else `Read in
    match loop_sites makers (List.nth fp.funcs i) with
    | [] -> No_loop
    | ss ->
      let n = List.length ss in
      let worst = List.map (judge worst_flow claims_worst lent_worst) ss in
      if List.for_all (( = ) `Ok) worst then Reuse_verified n
      else if List.mem `Read (List.map (judge mild claims borrowed) ss) then Reuse_read
      else
        let given = List.map (judge trusted_flow claims_given lent_given) ss in
        if List.for_all2 (fun a b -> a = `Ok || b = `Ok) worst given then Reuse_trusted n
        else Reuse_unverified n in
  let eff_worst = side_effects worst frame ~calm:false in
  let eff_given = side_effects trusted (frame_of trusted.fp) ~calm:same in
  let effects i u =
    let of_pair claimed get =
      if not claimed then None
      else Some (if get (List.nth eff_worst i) then Worst else if get (List.nth eff_given i) then Trusted else Unverified) in
    { level = Option.map (fun v -> (unit_level u, v)) (of_pair (unit_level u <> Heap) (fun (l, _, _) -> l));
      no_alloc = of_pair (unit_no_alloc u) (fun (_, a, _) -> a);
      breaks = (let _, _, b = List.nth eff_given i in b) } in
  let nothing = { level = None; no_alloc = None; breaks = [] } in
  List.map (fun u ->
      match index_of ( == ) u inside, List.find_opt (fun (w, _) -> same_unit u w) without with
      | Some i, _ ->
        let fn = List.nth fp.funcs i in
        if not (F.check_func fp.classes sg fn) then (u, Rejected, nothing)
        else (u, Accepted (opaques_of fn, raises i, frames i, reuse i), effects i u)
      | None, Some (_, why) -> (u, (match why with None -> Rejected | Some why -> Left_out ("rejected by the verified checker: " ^ why)), nothing)
      | None, None -> (u, Left_out (match unit_fn env u with _ -> "?" | exception Outside why -> why), nothing)) all

(* -- generic functions, each checked once (Generic.v) ----------------------------------- *)

type generic_verdict =
  | Once of int * int * int
      (* well typed whatever its type parameters are: its instances, how many of them the slice leaves
         out by themselves (whose signature is then compared with nothing), its opaque parts *)
  | Once_rejected
  | Per_instance of string  (* why not: its instances are checked, each as a function of its own *)

(* The program's generic functions of type parameters any type may fill, the methods of its
   generic classes among them, each translated once, its parameters abstract, and checked once
   (gen_ok); and the hypotheses of generics_sound for the whole program: the functions beside
   them checked where a call of a generic function is one of its instance, whose signature is the
   generic one's with the type arguments put in, each instance's classes those its body takes
   them for, and each instance a body calls among the program's. A generic function that breaks one is
   left out of those checked once, and the rest checked again without it. The flag: all hold. *)
let generics (sl : sliced) (p : program) : (unit_ * generic_verdict) list * bool =
  let base = abstract_from in
  let classes = sl.fp.classes in
  (* (not constrained to a list of types: each combination is then a function of its own) *)
  let any (ps : Syntax.Ast.type_param list) = ps <> [] && List.for_all (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Tuple _; _ } -> false | _ -> true) ps in
  let all =
    List.filter_map (fun (f : func) -> if f.mono = [] && f.extern = None && any f.fast.type_params then Some (UFunc f) else None) (program_funcs p)
    @ List.concat_map (fun (c : cls) ->
        if c.cbuiltin || c.chost <> None || (c.tparams <> [] && not (generic_fits c)) then []
        else List.filter_map (fun (m : meth) ->
            let u = if m.mname = "__init__" then UInit (m, heap_site) else UMeth m in
            if m.mmono = [] && m.mhost = None && m.moverrides = [] && not m.mvirtual && any (unit_tparams u) then Some u else None) c.methods)
      (program_classes p) in
  (* the generic function an instance is of, and its type arguments *)
  let instance_of u = match u with
    | UFunc g -> Option.map (fun (f, k) -> (UFunc f, k)) (List.assq_opt g !mono_copies)
    | UMeth m -> Option.map (fun (b, k) -> (UMeth b, k)) (List.assq_opt m !meth_copies)
    | UInit (m, s) when s = heap_site -> Option.map (fun (b, k) -> (UInit (b, s), k)) (List.assq_opt m !meth_copies)
    | UInit _ | UVal _ -> None in
  (* a function still generic (one no call instantiates, bounded or left out) is none of the program's *)
  let template u = match u with
    | UFunc f -> f.fast.type_params <> [] && not (List.mem_assq f !mono_binding) && f.mono = []
    | UMeth m | UInit (m, _) -> unit_tparams u <> [] && not (List.mem_assq m !meth_binding)
    | UVal _ -> false in
  let find u l = List.find_map (fun (v, x) -> if same_unit u v then Some x else None) l in
  let rec settle ?(whole = []) (gens : unit_ list) out =
    let of_gens u = Option.bind (instance_of u) (fun (g, k) -> Option.map (fun i -> (i, g, k, u)) (index_of same_unit g gens)) in
    let mono = List.filter (fun u -> of_gens u = None && not (template u)) sl.inside in
    let before = List.length mono in
    let insts = List.filter_map of_gens sl.all in
    let env = { sl.env with funcs = mono @ List.map (fun (_, _, _, u) -> u) insts } in
    let one known u =
      let e = { gens; before; before_classes = List.length classes; known; whole = List.exists (same_unit u) whole; calls = []; own = { derived = []; rows = [] } } in
      entries := Some e;
      let r = match
          let env = { env with funcs = mono } in
          let fn = unit_fn env u in
          (* its own classes' fields, which may name more of them *)
          let rec rows k =
            match List.nth_opt e.own.rows k with
            | None -> []
            | Some (g, tys) ->
              let c = Semantic.Types.instantiate g tys in
              let fs = List.map (fun (f : field) -> ty env (Semantic.Types.member_ty c f.fty)) g.fields in
              fs :: rows (k + 1) in
          let gcls = rows 0 in
          { F.gbody = fn; gcls; gcalls = e.calls }
        with
        | g -> Ok g
        | exception Outside why -> Error why in
      entries := None;
      (r, e.own) in
    (* a call's type arguments give the caller more derived types and classes, until there are no
       more (a function that calls itself with ever larger types has no end of them: its instances
       are not all there either, below) *)
    let rec translate k known =
      let l = List.map (fun u -> (u, one known u)) gens in
      let known' = List.map (fun (u, (_, own)) -> (u, own)) l in
      let size = List.fold_left (fun n (_, o) -> n + List.length o.derived + List.length o.rows) 0 in
      if size known' = size known || k = 0 then (List.map (fun (u, (r, _)) -> (u, r)) l, known) else translate (k - 1) known' in
    let bodies, known = translate 8 [] in
    let drop l = settle ~whole (List.filter (fun u -> find u l = None) gens) (l @ out) in
    match List.filter_map (fun (u, r) -> match r with Error why -> Some (u, Per_instance why) | Ok _ -> None) bodies with
    | _ :: _ as l -> drop l
    | [] ->
      let gs = List.map (fun (_, r) -> Result.get_ok r) bodies in
      let opaques (g : F.gen) = List.fold_left (fun n s -> n + opaques_s s) 0 g.gbody.fbody in
      let monos = List.map (fun u -> List.nth sl.fp.funcs (Option.get (index_of ( == ) u sl.inside))) mono in
      (* where some are translated whole, one that fails is tried so with those it calls: the two
         may read a union differently *)
      let retry =
        if whole = [] then []
        else List.concat (List.map2 (fun u (g : F.gen) ->
            if F.gen_ok base classes monos gs g then [] else u :: List.map (fun (h, _) -> List.nth gens h) g.gcalls) gens gs)
             |> List.filter (fun u -> not (List.exists (same_unit u) whole)) in
      if retry <> [] then settle ~whole:(retry @ whole) gens out else
      match List.filter_map (fun (u, g) ->
          if F.gen_ok base classes monos gs g then None
          else
            let why = match F.all_some (List.map (F.entry_sig base classes gs) g.F.gcalls) with
              | Some es when opaques g > 0 ->
                let again () = match fst (one known u) with Ok h -> h.F.gbody | Error _ -> g.F.gbody in
                unseen ~again (classes @ g.F.gcls) (List.map F.fsig monos @ es) g.gbody
              | Some _ | None -> None in
            Some (u, match why with None -> Once_rejected | Some why -> Per_instance ("rejected by the verified checker: " ^ why))) (List.combine gens gs) with
      | _ :: _ as l -> drop l
      | [] ->
        (match List.map (fun (i, g, k, u) ->
             match type_args env (known_own known g) g k with
             | a -> Ok (i, g, u, a)
             | exception Outside why -> Error (g, Per_instance ("an instance: " ^ why))) insts
               |> List.partition_map (function Ok x -> Left x | Error x -> Right x) with
        | _, (_ :: _ as l) -> drop l
        | insts, [] ->
          let is = List.map (fun (i, _, _, a) -> (i, a)) insts in
          let expanded = F.expanded classes monos gs is in
          (* an instance: its classes', the signature its callers were translated with, and its calls' instances *)
          let wrong = List.concat (List.mapi (fun k (i, f, u, (b, ks)) ->
              let g = List.nth gs i in
              let same = match unit_fn env u with
                | fn -> F.fsig fn = F.fsig (List.nth expanded (before + k))
                | exception Outside _ -> true in
              if not (F.rows_ok classes (b, ks) g.F.gcls ks) then [ (f, Per_instance "an instance's class has not the generic one's fields with its types") ]
              else if not same then [ (f, Per_instance "an instance's signature is not the generic one's with its types") ]
              else if not (List.for_all (fun (h, a) -> List.mem (h, F.apply_to (F.look b) (F.cnum classes ks) a) is) g.F.gcalls)
              then [ (f, Per_instance "an instance it calls is not among the program's") ]
              else []) insts) in
          let wrong = List.fold_left (fun l (u, v) -> if find u l <> None then l else (u, v) :: l) [] wrong in
          (* once more with its unions whole, and only then left out *)
          let again = List.filter (fun u -> not (List.exists (same_unit u) whole)) (List.map fst wrong) in
          if again <> [] then settle ~whole:(again @ whole) gens out
          else if wrong <> [] then drop wrong
          else
            let monos' = List.map (unit_fn env) mono in
            let sigs = List.map F.fsig (F.expanded classes monos' gs is) in
            let ok = F.closed_ok base classes monos' && List.for_all (F.gen_ok base classes monos' gs) gs && F.insts_closed base classes gs is
                     && List.for_all (F.check_func classes sigs) monos' in
            let n i = List.length (List.filter (fun (j, _) -> j = i) is) in
            let alone i = List.length (List.filter (fun (j, _, u, _) ->
                j = i && match unit_fn env u with _ -> false | exception Outside _ -> true) insts) in
            (List.mapi (fun i (u, g) -> (u, Once (n i, alone i, opaques g))) (List.combine gens gs) @ out, ok)) in
  let vs, ok = settle all [] in
  (List.map (fun u -> (u, Option.get (find u vs))) all, ok)

let generic_report (p : program) : string list * bool =
  if not (List.exists (fun (f : func) -> f.fast.type_params <> []) (program_funcs p)
          || List.exists (fun (c : cls) -> c.tparams <> [] || List.exists (fun (m : meth) -> m.mast.type_params <> []) c.methods) (program_classes p)) then ([], true)
  else
    let vs, ok = generics (fst (checked_slice p)) p in
    let plural n = if n = 1 then "" else "s" in
    ( List.map (fun (u, v) ->
          "generic " ^ unit_name u ^ ": "
          ^ match v with
          | Once (n, a, k) -> Printf.sprintf "checked once for every type%s, %d instance%s%s" (if k = 0 then "" else Printf.sprintf " with %d opaque part%s" k (plural k)) n (plural n)
            (if a = 0 then "" else Printf.sprintf " (%d outside the slice by %s)" a (if a = 1 then "itself" else "themselves"))
          | Once_rejected -> "REJECTED by the verified checker"
          | Per_instance why -> "checked per instance (" ^ why ^ ")") vs
      @ (if ok then [] else [ "generic functions: REJECTED, the program's functions with the instances" ]),
      ok && List.for_all (fun (_, v) -> v <> Once_rejected) vs )

(* -- fields read before they are set (Unset.v) --------------------------------------- *)

(* What making an object of [c] does to its fields: the __init__ of its class (its bases' inside
   it), or a dataclass's generated one and its __post_init__. An expression that uses `self`
   but to read a field of it lets other code have the object (`x = self` too). A function that
   captures `self`, stored in a field of `self`, has it only once that field is read. *)
let construction (c : cls) (number : string -> int) : F.cmd =
  let seq l = List.fold_right (fun a b -> match[@warning "-4"] a, b with F.Skip, x | x, F.Skip -> x | _ -> F.Seq (a, b)) l F.Skip in
  let script (b : cls option) = match b with Some b when not b.cbuiltin && b.chost = None -> Some (generic_of b) | _ -> None in
  let own_function (x : expr) = match[@warning "-4"] x.e with Closure f -> f.captures_self <> None | _ -> false in
  let holders =
    List.concat_map (fun (k : cls) -> match Semantic.Unset.own_init k with
        | None -> []
        | Some m ->
          let l = ref [] in
          List.iter (iter_stmt (fun (s : stmt) -> match[@warning "-4"] s.s with
              | SetField ({ e = Self; _ }, _, f, x) when own_function x -> l := f.fname :: !l
              | _ -> ())) m.mbody;
          !l) (Semantic.Unset.chain c) in
  (* an attribute that the class has too (`x = 0` in its body): the object's is read where it is
     set, so that this read is none of an unset field *)
  let rec plain (x : expr) = match[@warning "-4"] own_attribute_read x with
    | Some { e = Field ({ e = Self; _ }, _, _); _ } -> { x with e = None_ }
    | Some _ | None -> map_children plain x in
  let expr (x : expr) =
    let x = plain x in
    let reads = ref [] in
    iter_expr (fun (y : expr) -> match[@warning "-4"] y.e with
        | Field ({ e = Self; _ }, _, f) ->
          if List.mem f.fname holders then reads := F.See :: !reads;
          reads := F.Read (number f.fname) :: !reads
        | _ -> ()) x;
    seq (List.rev !reads @ [ (if Semantic.Unset.sees_self x then F.See else F.Skip); F.Fail ]) in
  let rec init (k : cls) =
    match Semantic.Unset.own_init k with
    | Some m -> block k m.mbody
    | None when k.dataclass ->
      let fields = List.filter (fun (f : field) -> not f.fopts.finitvar) (dc_fields k) in
      let post, given = List.partition by_post_init fields in
      seq (List.map (fun (f : field) -> F.Set_ (number f.fname)) given
           @ F.Fail :: (match find_method k "__post_init__" with
               | Some m when post <> [] -> [ block k m.mbody; F.See ]
               | Some _ -> [ F.See ]
               | None -> []))
    | None -> base k
  and base k =
    match k.base with
    (* a host class's C++ constructor cannot reach the object's overrides; its method init, which
       super().__init__() calls, is below *)
    | Some b when b.chost <> None -> F.Fail
    | b -> (match script b with Some b -> F.Base (init b) | None -> F.Fail)
  and block k l = seq (List.map (stmt k) l)
  and stmt k (s : stmt) =
    let xs = List.map expr (stmt_exprs s) in
    match[@warning "-4"] s.s with
    | SetField ({ e = Self; _ }, _, f, x) when own_function x -> F.Set_ (number f.fname)
    (* `self.next = self`: a store in the object, which reads none of its fields *)
    | SetField ({ e = Self; _ }, _, f, { e = Self; _ }) -> F.Set_ (number f.fname)
    | SetField ({ e = Self; _ }, _, f, x) -> F.Seq (expr x, F.Set_ (number f.fname))
    | AugField ({ e = Self; _ }, _, f, _, x) -> seq [ F.Read (number f.fname); expr x; F.Set_ (number f.fname) ]
    | BaseInit (m, args, _) -> seq (List.map expr args @ [ F.Fail; F.Base (init (generic_of m.mcls)) ])
    | ExprStmt { e = Call (Method ({ mname = "__init__"; _ } as m), { e = Self; _ } :: args, _); _ } ->
      seq (List.map expr args @ [ F.Fail; F.Base (init (generic_of m.mcls)) ])
    | ExprStmt { e = Call (Super ({ mname = "__post_init__"; _ } as m), { e = Self; _ } :: args, _); _ } when m.mcls.dataclass ->
      seq (List.map expr args @ [ block k m.mbody ])
    | SuperInit -> base k
    (* a host method cannot re-enter script code (SPEC.md 5.2 B19) *)
    | ExprStmt { e = Call (Method { mhost = Some _; mname = "init"; _ }, { e = Self; _ } :: args, _); _ } ->
      seq (List.map expr args @ [ F.Fail ])
    (* BaseException.__init__, and a store to what an exception holds itself (args, code, value): they store the arguments *)
    | ExprStmt { e = Call (Builtin { info = { bcall = CFunc f; _ }; _ }, { e = Self; _ } :: args, _); _ }
      when f = "snakehead::set_exception_args" || String.starts_with ~prefix:"snakehead::exception_set_" f ->
      seq (List.map expr args @ [ F.Fail ])
    (* the same by name, in dynamic code: no property of the program has such a name in such a class *)
    | ExprStmt { e = Call (Builtin { bk = Dyn op; _ }, { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Self; _ } ], _); _ } :: args, _); _ }
      when String.starts_with ~prefix:"setattr:" op && Semantic.Decl.held_by_exception k (String.sub op 8 (String.length op - 8))
           && find_method k (String.sub op 8 (String.length op - 8)) = None ->
      seq (List.map expr args @ [ F.Fail ])
    | If (_, a, b) -> seq (xs @ [ F.Choose (block k a, block k b) ])
    | While (_, b) -> seq (xs @ [ F.Loop (seq (block k b :: xs)) ])
    | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> seq (xs @ [ F.Loop (F.Seq (F.Fail, block k b)) ])
    | Try (b, hs, o, f) ->
      let handler = List.fold_right (fun (h : handler) rest -> F.Choose (block k h.hbody, rest)) hs F.Throw in
      F.Guard (block k b, handler, block k o, block k f)
    (* (an __exit__ that gives None lets the exception out) *)
    | With (m, _, _, exit, b) ->
      seq (xs @ [ F.Fail; F.Guard (block k b, (if exit_may_swallow m exit then F.Skip else F.Throw), F.Skip, F.Fail) ])
    | Return _ -> seq (xs @ [ F.Leave ])
    | Raise _ -> seq (xs @ [ F.Throw ])
    | Break | Continue -> F.Jump
    | Pass -> F.Skip
    | Yield _ | YieldFrom _ | Await _ -> F.See
    | SetField _ | Assign _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ ->
      seq (xs @ [ F.Fail ]) in
  init c

(* Each class of the program whose objects its own code makes: whether every field the compiler
   reads without a test is set before anything can read it, and how many it tests. *)
let unset (p : program) : (cls * (int, string list) result) list =
  List.filter_map (fun (c : cls) ->
      let fields = List.sort_uniq compare (List.concat_map (fun (k : cls) -> List.map (fun (f : field) -> f.fname) k.fields) (Semantic.Unset.chain c)) in
      if c.cbuiltin || c.chost <> None || c.origin <> None || c.ckind <> CKPlain || fields = [] then None
      else begin
        enter_mod c.cmod;
        let number n = match List.find_index (( = ) n) fields with Some i -> i | None -> List.length fields in
        (* a field that serves its class default is never read before it is set *)
        let tested n = bit_field c n <> None in
        let named = List.filter (fun n -> tested n || Semantic.Unset.class_attribute_only c n) fields in
        let com = construction c number in
        let ok named = F.unset_ok (List.map number named) (List.map number fields) com in
        if ok named then Some (c, Ok (List.length (List.filter tested fields)))
        else
          (* the fields that settle it when named one by one *)
          let missing = List.filter (fun n -> not (List.mem n named)) fields in
          let needed = List.filter (fun n -> not (ok (List.filter (( <> ) n) fields))) missing in
          Some (c, Error needed)
      end) (program_classes p)

let unset_report p =
  let vs = unset p in
  ( List.map (fun ((c : cls), v) ->
        "class " ^ c.cname ^ ": " ^ match v with
          | Ok 0 -> "every field set before it is read, verified"
          | Ok n -> Printf.sprintf "every field set before it is read but the %d the compiler tests, verified" n
          | Error l -> "A FIELD MAY BE READ BEFORE IT IS SET (" ^ String.concat ", " l ^ ")") vs,
    List.for_all (fun (_, v) -> Result.is_ok v) vs )

(* -- integers given back early (Owner.v) ---------------------------------------------- *)

module Eager = Lowering.Eager

(* What a function does with the integers its exclusive locals hold, and the strs that grow in
   place (Eager), as a command. The decisions are the compiler's: the exclusive locals, the moves,
   the parallel assignments; the locals with a room, the reads that leave it and the statements
   that set it to 0. What the statements do is read from the HIR here: a read lends the object
   where it is an operand of an int operation or of a str's + or *, a comparison, a truth test, an
   index, a slice, or an argument of a built-in of plain values, and keeps it anywhere else.
   A known limit (formal/README.md): each operand's loan ends here once the operand is evaluated, not
   where the operation reads them all. What a later operand does to an earlier one's object (only a `:=`
   can, `f"{s}{(s := s + t)}"`) is not checked: the compiler lets no such str grow. *)
let ownership (params : param list) (body : stmt list) : F.ocmd * int list * int list * int list =
  let ids = Hashtbl.create 16 and count = ref 0 in
  let hidden () = incr count; !count - 1 in
  let id (v : var) = match Hashtbl.find_opt ids v.vid with
    | Some i -> i
    | None -> let i = hidden () in Hashtbl.replace ids v.vid i; i in
  let excl = ref [] and movable = ref [] and grown = ref [] in
  let grows (v : var) =
    let t = Eager.room v <> None in
    if t && not (List.mem (id v) !grown) then grown := id v :: !grown;
    t in
  let seq l = List.fold_right (fun a b -> match[@warning "-4"] a, b with F.OSkip, x | x, F.OSkip -> x | _ -> F.OSeq (a, b)) l F.OSkip in
  let tracked (v : var) =
    let t = Eager.exclusive v in
    if t && not (List.mem (id v) !excl) then excl := id v :: !excl;
    t in
  let operand t = t = TInt || t = TBool || t = TFloat || t = TStr in
  (* what evaluating [x] does before its value, and its value *)
  let rec value (x : expr) : F.ocmd list * F.iexp =
    let op a b =
      let pa, a = value a in
      let pb, b = match b with Some b -> value b | None -> ([], F.Zero) in
      (pa @ pb, F.Op (a, b)) in
    let test a b = let pre, e = op a b in (pre @ [ F.OEval e ], F.Zero) in
    match[@warning "-4"] x.e with
    | Int _ | BigInt _ | Bool _ -> ([], F.Zero)   (* a constant is no object of the heap *)
    | _ when x.ty = TInt && Semantic.Types.int_folded x -> ([], F.Zero)
    | Local v when tracked v -> ([], F.Look (id v))
    (* a read the compiler does not take for a loan is a share (own::share) *)
    | Local v when grows v -> if Eager.lends v x then ([], F.Look (id v)) else ([ F.OShare (id v) ], F.Far)
    | Arith ((Add | Mult), a, b) when x.ty = TStr && operand a.ty && operand b.ty -> op a (Some b)
    | Index (a, i) when a.ty = TStr -> (lent a @ lent i @ [ F.OFail ], F.Far)
    | Call (Builtin { bk = StrSlice; _ }, xs, _) -> (List.concat_map lent xs @ [ F.OFail ], F.Far)
    | Call (Builtin _, xs, _) when x.ty <> TStr && operand x.ty && x.ty <> TInt && List.for_all (fun (y : expr) -> operand y.ty) xs ->
      (List.concat_map lent xs @ [ F.OFail ], F.Far)
    | Call (Builtin _, xs, _) when x.ty = TInt && List.exists (fun (y : expr) -> y.ty = TStr) xs && List.for_all (fun (y : expr) -> operand y.ty) xs ->
      (List.concat_map (fun (y : expr) -> if y.ty = TStr then lent y else kept y) xs @ [ F.OFail ], F.Far)
    (* an f-string of strs and numbers: its pieces' text is copied into one new str *)
    | Format _ when List.for_all (fun (y : expr) -> operand y.ty) (children x) ->
      (List.concat_map (fun (y : expr) -> if y.ty = TStr then lent y else kept y) (children x) @ [ F.OFail ], F.Far)
    | Arith (_, a, b) when a.ty = TInt && b.ty = TInt -> if x.ty = TInt then op a (Some b) else test a (Some b)
    | Neg a when a.ty = TInt -> op a None
    | Compare (_, a, b) when operand a.ty && operand b.ty -> test a (Some b)
    | Truth a -> test a None
    | Call (Builtin { info = { bcall = CFunc "snakehead::int_bit_length"; _ }; _ }, [ a ], _) -> test a None
    | Closure f -> (List.map (fun v -> F.OKeep (id v)) (List.filter (fun v -> tracked v || grows v) f.captures), F.Far)
    | Comp (b, _) -> ([ F.OLoop (block b) ], F.Far)
    | _ -> (List.concat_map kept (children x) @ [ F.OFail ], F.Far)
  and lent x = let pre, e = value x in pre @ [ F.OEval e ]
  and kept x = match[@warning "-4"] value x with pre, F.Look v -> pre @ [ F.OKeep v ] | pre, e -> pre @ [ F.OEval e ]
  and block b = seq (List.map stmt b)
  and unknown vs = List.map (fun v -> F.OLet (id v, F.Far)) (List.filter tracked vs)
             @ List.map (fun v -> F.OKeep (id v)) (List.filter grows vs)   (* refused: such a store resets no room *)
  and stmt (s : stmt) : F.ocmd =
    match[@warning "-4"] s.s with
    (* a move resets its source only where the target is a C++ variable of its own (lstmt) *)
    | Assign (v, { e = Local w; _ }) when Eager.is_move s && (not v.boxed) && v.vglobal = None && v.vforward = None ->
      ignore (tracked w);
      movable := id w :: !movable;
      if tracked v then F.OMove (id v, id w) else F.OSend (id w)
    | (Assign (v, _) | AugLocal (v, _, _)) when grows v -> (
      match Eager.appended s with
      | Some (_, xs) ->
        let values = List.map value xs in
        seq (List.concat_map fst values @ [ F.OGrow (id v, List.fold_right (fun (_, e) rest -> F.Op (e, rest)) values F.Zero) ])
      | None ->
        let own, x = match[@warning "-4"] s.s with AugLocal (_, _, x) -> (F.Look (id v), x) | Assign (_, x) -> (F.Zero, x) | _ -> assert false in
        let pre, e = value x in
        let e = match[@warning "-4"] s.s with AugLocal _ -> F.Op (own, e) | _ -> e in
        seq (pre @ (if Eager.resets s = None then [ F.OKeep (id v) ] else []) @ [ F.OLet (id v, e) ]))
    | Assign (v, x) when tracked v -> let pre, e = value x in seq (pre @ [ F.OSwap (id v, e) ])
    | AugLocal (v, _, x) when tracked v -> let pre, e = value x in seq (pre @ [ F.OSwap (id v, F.Op (F.Look (id v), e)) ])
    | AugLocal (v, _, x) when operand v.vty -> seq (lent x)
    | Unpack (vs, x) when Eager.is_parallel s ->
      (* the new integers first, into hidden locals, then the moves *)
      let items = List.map2 (fun (v : var) (x : expr) ->
          ignore (tracked v);
          let t = hidden () in
          excl := t :: !excl;
          movable := t :: !movable;
          match[@warning "-4"] x.e with
          | Local w when tracked w -> movable := id w :: !movable; (v, t, `Move (id w))
          | _ -> (v, t, `New (value x))) vs (Option.get (Eager.parallel_items vs x)) in
      seq (List.concat_map (function (_, t, `New (pre, e)) -> pre @ [ F.OLet (t, e) ] | (_, _, `Move _) -> []) items
           @ List.filter_map (function (_, t, `Move w) -> Some (F.OMove (t, w)) | (_, _, `New _) -> None) items
           @ List.map (fun (v, t, _) -> F.OMove (id v, t)) items)
    | Unpack (vs, x) -> seq (kept x @ unknown vs)
    | If (c, a, b) -> seq (lent c @ [ F.OChoose (block a, block b) ])
    | While (c, b) -> seq (lent c @ [ F.OLoop (seq (block b :: lent c)) ])
    | ForRange (v, a, b, _, l) -> seq (lent a @ lent b @ [ F.OLoop (seq (unknown [ v ] @ [ block l ])) ])
    | ForList (v, x, l) | ForIter (v, x, l) -> seq (kept x @ [ F.OLoop (seq (F.OFail :: unknown [ v ] @ [ block l ])) ])
    | Return (Some { e = Local v; _ }) when tracked v -> F.ORet (id v)
    | Return x -> seq ((match x with Some x -> kept x | None -> []) @ [ F.OLeave ])
    | Raise (x, v) -> seq ((match x with Some x -> kept x | None -> []) @ unknown (Option.to_list v) @ [ F.OThrow ])
    | Break | Continue -> F.OJump
    | Pass | SuperInit -> F.OSkip
    | Try (b, hs, o, f) ->
      F.OGuard (block b, List.fold_right (fun (h : handler) rest -> F.OChoose (seq (unknown (Option.to_list h.hvar) @ [ block h.hbody ]), rest)) hs F.OThrow,
                block o, block f)
    | With (m, v, _, _, b) -> seq (kept m @ unknown (Option.to_list v) @ [ F.OFail; F.OGuard (block b, F.OSkip, F.OSkip, F.OFail) ])
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> seq (kept x @ [ F.OFail ] @ unknown (Option.to_list v))
    | _ -> seq (List.concat_map kept (stmt_exprs s) @ [ F.OFail ]) in
  (* a parameter's object is the caller's too, and its room is 0 *)
  let given = List.filter_map (fun (p : param) -> if tracked p.pvar || grows p.pvar then Some (F.OLet (id p.pvar, F.Far)) else None) params in
  let c = seq (given @ [ block body ]) in
  (c, !excl, !grown, !movable)

(* Each function with such locals: how many, and whether the rules hold in it *)
let owners (p : program) : (string * int * int * bool) list =
  let go name cmod params generator body =
    enter_mod cmod;
    Eager.compute ~params:(List.map (fun (p : param) -> p.pvar) params) ~generator body;
    Eager.grow ~generator ~name:(fun v -> v.cname_) body;
    if generator then None
    else
      let c, excl, grown, movable = ownership params body in
      if excl = [] && grown = [] then None else Some (name, List.length excl, List.length grown, F.owner_ok excl grown movable c) in
  List.filter_map (fun (f : func) -> if f.extern <> None then None else go f.name f.fmod f.fsig.params (f.generator <> None) f.body) (program_funcs p)
  @ List.concat_map (fun (f : func) -> List.filter_map (fun (_, (g : func)) -> go f.name f.fmod g.fsig.params (g.generator <> None) g.body) f.mono) (program_funcs p)
  @ List.filter_map (fun (m : meth) -> if m.mhost <> None then None else go (m.mcls.cname ^ "." ^ m.mname) m.mcls.cmod m.msig.params false m.mbody) (program_meths p)

let owner_report p =
  let vs = owners p in
  let locals k = Printf.sprintf "%d local%s" k (if k = 1 then "" else "s") in
  ( List.map (fun (n, k, g, ok) ->
        let what = String.concat " and " ((if k > 0 then [ "integers given back early (" ^ locals k ^ ")" ] else [])
                                          @ if g > 0 then [ "strs that grow in place (" ^ locals g ^ ")" ] else []) in
        n ^ ": " ^ what ^ if ok then ", verified" else ": AN OBJECT MAY BE CHANGED OR GIVEN BACK WHILE IT IS IN USE") vs,
    List.for_all (fun (_, _, _, ok) -> ok) vs )

let report (p : program) : string list * bool =
  let vs = check p in
  let owned, owned_ok = owner_report p in
  let fields, fields_ok = unset_report p in
  let generic, generic_ok = generic_report p in
  (* a maker (an __init__'s function once more for a site in a frame) only where it fails *)
  let vs = List.filter (fun (u, v, _) -> match u with
      | UInit (_, s) when s <> heap_site -> (match v with
          | Accepted (_, Raises _, Frame _, _) | Left_out _ -> false
          | Accepted (_, (Raises _ | Raises_beyond _), (Frame _ | Frame_escapes), _) | Rejected -> true)
      | UInit _ | UFunc _ | UMeth _ | UVal _ -> true) vs in
  let part what = function
    | Worst -> ", " ^ what ^ " verified"
    | Trusted -> ", " ^ what ^ " verified given the compiler's for opaque parts"
    | Unverified -> ", " ^ what ^ " not verified" in
  let in_loop = function
    | No_loop -> ""
    | Reuse_verified n -> Printf.sprintf ", storage reused in a loop verified (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_trusted n -> Printf.sprintf ", storage reused in a loop verified given the compiler's for opaque parts (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_unverified n -> Printf.sprintf ", storage reused in a loop not verified (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_read -> ", and a FRAME OBJECT MAY BE READ AFTER ITS STORAGE IS REUSED (in a loop)" in
  let effects { level; no_alloc; breaks } =
    String.concat "" (List.map (fun b -> ", but " ^ b ^ " beyond the compiler's word") breaks)
    ^ (match level with
     | None -> ""
     | Some (l, v) -> part (match l with Pure -> "pure" | Ordered -> "changing no object" | Heap -> "?") v)
    ^ (match no_alloc with None -> "" | Some v -> part "allocating nothing" v) in
  let line (u, v, e) = match v with
    | Accepted (k, r, frame, reuse) ->
      unit_name u ^ ": accepted" ^ (if k = 0 then "" else Printf.sprintf " with %d opaque part%s" k (if k = 1 then "" else "s"))
      ^ (match r with
          | Raises v -> part "raise set" v
          | Raises_beyond xs -> ", but RAISES " ^ String.concat ", " xs ^ " beyond the compiler's raise set")
      ^ (match frame with
          | Frame v -> part "frame placement" v
          | Frame_escapes -> ", and a FRAME OBJECT MAY ESCAPE (the compiler's placement)")
      ^ in_loop reuse ^ effects e
    | Rejected -> unit_name u ^ ": REJECTED by the verified checker"
    | Left_out why -> unit_name u ^ ": outside the slice (" ^ why ^ ")" in
  let n k = List.length (List.filter (fun (_, v, _) -> k v) vs) in
  let bad = n (function
      | Accepted (_, Raises_beyond _, _, _) | Accepted (_, _, Frame_escapes, _) | Accepted (_, _, _, Reuse_read) | Rejected -> true
      | Accepted (_, Raises _, Frame _, (No_loop | Reuse_verified _ | Reuse_trusted _ | Reuse_unverified _)) | Left_out _ -> false) in
  let accepted k = n (function Accepted (n, r, f, _) -> k n r f | Rejected | Left_out _ -> false) in
  let summary = Printf.sprintf
      "formal: %d accepted (%d with opaque parts), %d rejected, %d outside the slice; raise sets: %d verified, %d given the compiler's for opaque parts; frame placements: %d verified, %d given the compiler's"
      (accepted (fun _ _ _ -> true)) (accepted (fun k _ _ -> k > 0)) (n (( = ) Rejected)) (n (function Left_out _ -> true | Accepted _ | Rejected -> false))
      (accepted (fun _ r _ -> r = Raises Worst)) (accepted (fun _ r _ -> r = Raises Trusted))
      (accepted (fun _ _ f -> f = Frame Worst)) (accepted (fun _ _ f -> f = Frame Trusted)) in
  let broken = List.exists (fun (_, _, e) -> e.breaks <> []) vs in
  let limits = match !insts_beyond with
    | [] -> []
    | l -> [ Printf.sprintf "beyond the limits of instances (calls of them are opaque parts): at least %d, %s" (List.length l) (List.hd (List.rev l)) ] in
  (List.map line vs @ generic @ limits @ fields @ owned @ [ summary ], bad = 0 && not broken && fields_ok && owned_ok && generic_ok)

(* The control of the checks: each claim of the compiler's about a function of the slice made wrong,
   one at a time. How many of each kind the check refuses; how many only change its report (exit 0);
   and how many change nothing (a class the function does not raise, a parameter with no object).
   The two classes no statement of the slice raises are not tried. *)
let mutate (p : program) : string list =
  let never = Semantic.Exceptions.[ recursion_error; keyboard_interrupt ] in
  let sl, _ = checked_slice p in
  let before, _ = report p in
  let number u = Option.get (index_of same_unit u sl.all) in
  let claims = List.concat (List.map2 (fun u (fn : F.func) ->
      let i = number u in
      let params f = List.mapi f fn.fparams in
      List.concat (List.mapi (fun k c -> if List.memq c never then [] else [ No_raise (i, k) ]) (unit_raises u)) @ [ Other_return i ] @ params (fun k _ -> Other_param (i, k))
      @ List.concat (List.mapi (fun k b -> if b then [] else [ Lent (i, k) ]) (unit_borrowed u))) sl.inside sl.fp.funcs) in
  let kind = function No_raise _ -> "a raise left out" | Other_return _ -> "another return type" | Other_param _ -> "another parameter type" | Lent _ -> "a parameter lent" in
  let results = List.map (fun m ->
      mutation := Some m;
      let r = Fun.protect ~finally:(fun () -> mutation := None) (fun () ->
          let lines, ok = report p in
          if not ok then `Refused
          else match List.find_opt (fun l -> not (List.mem l before)) lines with
            | Some now -> `Silent (m, now)
            | None -> `Same m) in
      (kind m, r)) claims in
  List.map (fun k ->
      let n f = List.length (List.filter (fun (k', r) -> k = k' && f r) results) in
      Printf.sprintf "%s: %d refused, %d silent, %d of no effect" k
        (n (function `Refused -> true | `Silent _ | `Same _ -> false)) (n (function `Silent _ -> true | `Refused | `Same _ -> false)) (n (function `Same _ -> true | `Refused | `Silent _ -> false)))
    [ "a raise left out"; "another return type"; "another parameter type"; "a parameter lent" ]
  @ List.filter_map (fun (k, r) -> match r with
      | `Silent ((No_raise (i, _) | Other_return i | Other_param (i, _) | Lent (i, _)), now) ->
        Some (Printf.sprintf "silent: %s of %s: %s" k (unit_name (List.nth sl.all i)) now)
      | `Same m ->
        let of_unit i = unit_name (List.nth sl.all i) in
        Some ("no effect: " ^ (match m with
            | No_raise (i, j) -> Printf.sprintf "%s: %s of %s" k (List.nth (unit_raises (List.nth sl.all i)) j).cname (of_unit i)
            | Other_return i -> Printf.sprintf "%s of %s" k (of_unit i)
            | Other_param (i, j) | Lent (i, j) -> Printf.sprintf "%s, number %d, of %s" k (j + 1) (of_unit i)))
      | `Refused -> None) results

(* -- type inference ------------------------------------------------------------------ *)

(* Inference proved sound (Inference.v, infer_check_func) against the compiler's: each function
   of the slice with the locals its source leaves unannotated as holes (an annotation the
   compiler's inference wrote in is a hole too) and its list literals' element types erased,
   inferred, then compared with the types the compiler gave them. *)
type culprit = Local_hole | Unseen_param

type inferred =
  | Infer_same of int * int
      (* the same types; how many holes, and how many parts whose types are the compiler's *)
  | Infer_failed of (string * culprit * string) list
      (* the verified inference finds no typing the checker accepts: what it fails on (a local
         that fails as the only hole, a parameter no call it sees constrains), with the type the
         compiler's inference gave it *)
  | Infer_different of string  (* which local or list literal, and both types *)
  | Infer_outside of string

let is_tag i = tag_name i <> ""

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
  | F.TList (F.TTuple (F.TParam i :: ts)) when is_tag i -> tag_name i ^ "[" ^ String.concat ", " (List.map (ty_text cs) ts) ^ "]"
  | F.TTuple ts -> "tuple[" ^ String.concat ", " (List.map (ty_text cs) ts) ^ "]"
  | F.TClass c -> cname c | F.TOptional c -> cname c ^ " | None" | F.TList a -> "list[" ^ ty_text cs a ^ "]"

(* The names a function's source annotates (x: T = ..., x: T), not in its nested functions or
   classes, without those the compiler's inference wrote in (Infer.last) *)
let annotated (fd : H1.Tree.funcdef) =
  let filled = match !Semantic.Infer.last with
    | Some r ->
      List.concat_map (fun (ff : Semantic.Infer.fn_fill) -> match ff.forms with fm :: _ -> List.map fst fm.locals | [] -> []) r.fns
      @ List.map (fun (v : Semantic.Infer.var_fill) -> v.vloc) r.vars
    | None -> [] in
  let names = ref [] in
  let rec go (l : H1.Tree.stmt list) =
    List.iter (fun (st : H1.Tree.stmt) -> match[@warning "-4"] st.s with
        | AnnAssign ({ desc = Name (n, _); _ }, _, _, _) when not (List.mem st.sloc filled) -> names := n :: !names
        | For (_, _, a, b) | While (_, a, b) | If (_, a, b) -> go a; go b
        | With (_, a) -> go a
        | Try (a, hs, b, c) -> go a; List.iter (fun (h : H1.Tree.handler) -> go h.hbody) hs; go b; go c
        | Match (_, cases) -> List.iter (fun (c : H1.Tree.match_case) -> go c.mbody) cases
        | _ -> ()) l in
  go fd.body;
  !names

let unit_ast = function UFunc f | UVal (FClo f | FRef f) -> f.fast | UMeth m | UInit (m, _) -> m.mast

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
let source_def u : H1.Tree.funcdef option =
  match[@warning "-4"] source_fill u, u with
  | Some ff, _ -> Some ff.fdef
  | None, (UFunc f | UVal (FClo f)) when f.name = "lambda" -> Some f.fast
  | None, _ -> None

(* The source's parameters, as the slice's function takes them: an __init__'s without self (the
   slice's makes the object itself) *)
let source_params u (fd : H1.Tree.funcdef) =
  let ps = fd.fargs.posonlyargs @ fd.fargs.args in
  match u with UInit _ -> (match ps with _ :: r -> r | [] -> []) | UFunc _ | UMeth _ | UVal _ -> ps

(* A union of dynamic code that the flow of types found (`int | float`, two classes that nothing joins): it is a hint given to the
   compiler's inference, and the verified one, which makes no union of its own but of a class and those below, takes it as given too *)
let given_union md (t : F.ty) =
  Hashtbl.mem Semantic.Types.dynamic_mods md
  && (match[@warning "-4"] t with F.TUnion ts -> List.length (List.filter (fun t -> t <> F.TNone) ts) > 1 | _ -> false)

(* The parameters and return type the source leaves unannotated: holes, as the locals' (a
   method's self never: it is its class) *)
let sig_holes u (fn : F.func) : bool list * bool =
  let none = (List.map (fun _ -> false) fn.fparams, false) in
  (* a hint left out where the method overridden has one is that one (Infer.forced_hints) *)
  let above = match[@warning "-4"] u with
    | UMeth m ->
      let rec up (c : cls) = Option.bind c.base (fun b -> match own_method b m.mname with Some bm -> Some (Option.value (source_def (UMeth bm)) ~default:bm.mast) | None -> up b) in
      up (generic_of m.mcls)
    | _ -> None in
  let given k = match above with
    | Some fd -> (match List.nth_opt (fd.fargs.posonlyargs @ fd.fargs.args) k with Some x -> x.annotation <> None | None -> false)
    | None -> false in
  match source_def u with
  | None -> none
  | Some fd ->
    let ps = source_params u fd in
    (* a function value's object first: never a hole *)
    let env = match u with UVal _ -> [ false ] | UFunc _ | UMeth _ | UInit _ -> [] in
    if fd.fargs.vararg <> None || fd.fargs.kwonlyargs <> [] || fd.fargs.kwarg <> None || List.length env + List.length ps <> List.length fn.fparams then none
    else
      let self = match u with UMeth _ -> true | UFunc _ | UInit _ | UVal _ -> false in
      (env @ List.mapi (fun k (x : Syntax.Ast.arg) -> x.annotation = None && not (self && k = 0) && not (given k)) ps,
       fd.returns = None && (match above with Some b -> b.returns = None | None -> true) && (match u with UInit _ -> false | UFunc _ | UMeth _ | UVal _ -> true)
       (* `lambda: []` (defaultdict(list) makes one): only where it is used says of what *)
       && not (fd.fname = "lambda" && List.exists (fun s -> count_s (fun e -> match[@warning "-4"] e with
           | F.ListLit (_, []) | F.X (F.XDictNew _, []) -> true | _ -> false) s > 0) fn.fbody))

(* Types equal, any two type parameters taken as one (inference numbers its own by position) *)
let rec same_ty (a : F.ty) (b : F.ty) =
  match[@warning "-4"] (a, b) with
  | F.TParam i, F.TParam j -> (i < abstract_from && j < abstract_from) || i = j
  | F.TList a, F.TList b -> same_ty a b
  | F.TDict (a1, a2), F.TDict (b1, b2) -> same_ty a1 b1 && same_ty a2 b2
  | F.TTuple xs, F.TTuple ys -> List.length xs = List.length ys && List.for_all2 same_ty xs ys
  | F.TUnion xs, F.TUnion ys ->
    List.length xs = List.length ys && List.for_all (fun x -> List.exists (same_ty x) ys) xs && List.for_all (fun y -> List.exists (same_ty y) xs) ys
  | _ -> a = b

let rec has_param (t : F.ty) =
  match[@warning "-4"] t with
  | F.TParam i -> i < abstract_from
  | F.TList a -> has_param a
  | F.TDict (a, b) -> has_param a || has_param b
  | F.TTuple xs | F.TUnion xs -> List.exists has_param xs
  | _ -> false

(* The calls the functions outside the slice make of those inside, each argument typed by the
   compiler (None where the slice has no such type): what inference cannot see, given *)
let unit_binding = function
  | UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
  | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[]
  | UVal (FClo _) -> []

let given_calls env all inside : F.event list =
  let arg_ty (t : Hir.ty) = try Some (F.of_ty (ty env t)) with Outside _ -> None in
  List.concat_map (fun u ->
      let outside_unit = index_of ( == ) u inside = None in
      tsubst := unit_binding u;
      (* `a == b` of objects: the __eq__ or __ne__ of any class either may be of, given the other *)
      let compared (e : expr) = match[@warning "-4"] e.e with
        | Compare ((Eq | NotEq), a, b) ->
          let rec classes (t : Hir.ty) = match[@warning "-4"] t with TClass c -> [ c ] | TOptional t -> classes t | TUnion ts -> List.concat_map classes ts | _ -> [] in
          let rec up (c : cls) = c :: (match c.base with Some b -> up b | None -> []) in
          let of_ x other = List.concat_map (fun c ->
              List.concat_map (fun (d : cls) ->
                  List.filter_map (fun n -> Option.bind (own_method d n) (fun m ->
                      Option.map (fun i -> F.ECall (i, [ None; (if n = "__ne__" then arg_ty TAny else arg_ty other) ])) (unit_index env (UMeth m)))) [ "__eq__"; "__ne__" ])
                (up (norm_cls c) @ List.tl (subtree c))) (classes x) in
          of_ a.ty b.ty @ of_ b.ty a.ty
        | _ -> [] in
      List.concat_map (fun x ->
          fold_expr (fun acc (e : expr) ->
              let acc = compared e @ acc in
              (* each callee, with what each argument is typed *)
              let callee = match[@warning "-4"] e.e with
                (* calls the slice translates: seen by inference itself where the caller is inside *)
                | Call (Func f, args, _) when outside_unit -> Some (UFunc f, List.map (fun (a : expr) -> a.ty) args)
                | Call (Generic (f, tys), args, _) when outside_unit && mono_copy f (List.map sub_ty tys) <> None ->
                  Some (UFunc (Option.get (mono_copy f (List.map sub_ty tys))), List.map (fun (a : expr) -> a.ty) args)
                | Call (Method m, args, _) when outside_unit -> Some (UMeth (norm_meth m [] args), List.map (fun (a : expr) -> a.ty) args)
                | Call (GenericMethod (m, tys), args, _) when outside_unit -> Some (UMeth (norm_meth m tys args), List.map (fun (a : expr) -> a.ty) args)
                | Call (Ctor (c, _), args, _) when outside_unit ->
                  let c = made_cls e c in
                  (match init_of c with
                   | Some m when unit_index env (UInit (m, heap_site)) <> None -> Some (UInit (m, heap_site), List.map (fun (a : expr) -> a.ty) args)
                   | _ -> Option.map (fun i -> (List.nth env.funcs i, e.ty :: List.map (fun (a : expr) -> a.ty) args)) (init_unit env c))
                (* calls no caller shows as one: an operator's method, `==` of a class with __eq__,
                   a function passed as a value (called as its Callable type says) *)
                | Operator (_, _, m, a, b) -> Some (UMeth m, [ a.ty; b.ty ])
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
               match unit_index env (UInit (bm, heap_site)) with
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

let unit_module = function
  | UFunc f | UVal (FClo f | FRef f) -> f.fmod
  | UMeth m | UInit (m, _) -> m.mcls.cmod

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
      let parts = List.fold_left (fun n s -> n + given_types_s s) 0 fn.fbody in
      let names = !last_names and written = annotated (unit_ast u) in
      let np = List.length fn.fparams in
      let pholes, rhole = sig_holes u fn in
      let given = given_union (unit_module u) in
      let pholes = List.map2 (fun h t -> h && not (given t)) pholes fn.fparams and rhole = rhole && not (given fn.fret) in
      let hole k = match List.assoc_opt (np + k) names with
        (* a module of dynamic code: a name without a hint there is an Any, never inferred *)
        | _ when Hashtbl.mem Semantic.Types.dynamic_mods (unit_module u) -> false
        | Some n -> if n = yields_name then rhole else n <> base_param && not (List.mem n written)
        | None -> true (* one the translation made *) in
      let pf = { F.pparams = List.map2 (fun h t -> if h then None else Some t) pholes fn.fparams;
                 pextra = List.mapi (fun k t -> if hole k then None else Some t) fn.fextra;
                 pret = (if rhole then None else Some fn.fret); pbody = fn.fbody } in
      (names, np, pholes, rhole, pf, parts)) inside fp.funcs in
  let pfs = List.map (fun (_, _, _, _, pf, _) -> pf) infos in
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
            | Some q when not (given_union c.cmod t) -> holes := (ci, fi, q, "self." ^ f.fname) :: !holes; None
            | Some _ | None -> Some t) (List.combine (owned (List.nth env.classes ci)) ftys)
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
  (* the class declaring each field of an object *)
  let decl = List.mapi (fun ci (c : cls) ->
      List.map (fun (d, _) -> Option.value (index_of ( == ) d env.classes) ~default:ci) (owned c)) env.classes in
  let solve given =
    let cl = F.infer_classes hier decl pcl given pfs in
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
      (* an override no call inference sees: called as the method it overrides says *)
      | UMeth m when List.exists has_param (fst (List.nth seen i)) ->
        let rec above (c : cls) = Option.bind c.base (fun b -> match own_method b m.mname with Some bm -> Some bm | None -> above b) in
        (match above m.mcls with
         | Some bm when List.length bm.msig.params = List.length m.msig.params ->
           (match List.map (fun (p : param) -> Some (F.of_ty (ty env p.pty))) bm.msig.params with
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
        (* the compiler's own types rejected (what `check` says): nothing to compare *)
        (u, Infer_outside "rejected by the verified checker with its opaque parts")
      | Some i ->
        let fn = List.nth fp.funcs i and names, np, pholes, rhole, pf, parts = List.nth infos i in
        let pnames = match source_def u with Some fd -> List.map (fun (x : Syntax.Ast.arg) -> x.name) (source_params u fd) | None -> [] in
        let named k = match List.assoc_opt (np + k) names with Some n -> not (made_up n) | None -> false in
        let holes = List.length (List.filter Fun.id (List.mapi (fun k t -> t = None && named k) pf.pextra)) + List.length (List.filter Fun.id pholes) + (if rhole then 1 else 0) in
        let fps, fr = List.nth found i in
        (* a parameter no call constrains (one the slice leaves out as an opaque part), where the
           compiler's did *)
        let unconstrained = List.filter_map (fun ((h, n), (a, b)) -> if h && has_param a && not (has_param b) then Some (n, ty_text env.classes b) else None)
            (List.combine (List.combine pholes (List.filteri (fun k _ -> k < List.length pholes) (pnames @ List.map (fun _ -> "?") pholes)))
               (List.combine fps fn.fparams)) in
        if unconstrained <> [] then (u, Infer_failed (List.map (fun (n, t) -> (n, Unseen_param, t)) unconstrained))
        else
          match List.nth results i with
          (* nothing left to inference: the compiler's types, which the checker accepted *)
          | None when not (rhole || List.mem true pholes || List.mem None pf.pextra) && field_holes (unit_name u) = 0 -> (u, Infer_same (0, parts))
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
                 @ List.mapi (fun k (a, b) -> match List.assoc_opt (np + k) names with
                     | Some n when not (made_up n) -> slot n a b
                     | _ -> None) (List.combine g.fextra fn.fextra)) in
            let diff = match diff with Some d -> Some d | None -> field_diff (unit_name u) in
            match diff with
            | Some d -> (u, Infer_different d)
            | None when g.fbody <> fn.fbody && not (List.exists has_param (g.fparams @ [ g.fret ])) -> (u, Infer_different "a list literal's element type")
            | None -> (u, Infer_same (holes + field_holes (unit_name u), parts))) all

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
    | Infer_same (0, _) -> "nothing to infer"
    | Infer_same (n, k) ->
      Printf.sprintf "inferred the same (%d hole%s%s)" n (if n = 1 then "" else "s")
        (if k = 0 then "" else Printf.sprintf ", beside %d part%s typed by the compiler" k (if k = 1 then "" else "s"))
    | Infer_failed [] -> "not inferred (outside the verified inference)"
    | Infer_failed xs ->
      "not inferred (outside the verified inference: "
      ^ String.concat ", " (List.map (fun (n, c, _) -> match c with Local_hole -> n | Unseen_param -> n ^ " (no call seen)") xs) ^ ")"
    | Infer_different d -> "DIFFERENT: " ^ d
    | Infer_outside why -> "outside the slice (" ^ why ^ ")"  in
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  let summary = Printf.sprintf "formal inference: %d the same (%d with holes inferred, %d of them with no part typed by the compiler), %d not inferred, %d different, %d outside the slice"
      (n (function Infer_same _ -> true | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_same (k, _) -> k > 0 | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
      (n (function Infer_same (k, o) -> k > 0 && o = 0 | (Infer_failed _ | Infer_different _ | Infer_outside _) -> false))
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

(* snakehead-formal types: the types of what the source leaves unannotated, in each function of the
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
        (* the signature the compiler's inference wrote, as --report=types prints it *)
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
        let loc = match source_def u with Some fd -> Option.value (name_loc (H1.Lower.back_def fd) n) ~default:at | None -> at in
        match c with
        | Unseen_param ->
          Syntax.Diag.error loc "parameter %s of %s: no call the verified inference sees gives it a type (its calls are through a function value, an operator or a generic function); write its hint (%s: %s, the compiler's inference's)" n (unit_name u) n t
        | Local_hole ->
          Syntax.Diag.error loc "%s in %s: the verified inference finds no type for it that the checker accepts; write its hint (%s: %s = ..., the compiler's inference's)" n (unit_name u) n t)
    vs;
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  (n (function Infer_same (k, _) -> k > 0 | Infer_failed _ | Infer_different _ | Infer_outside _ -> false),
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
