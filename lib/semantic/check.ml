(* The checker (specification 3, 4.1, 7.2): declares the module's classes,
   functions and constants, checks every body against the annotations with
   inference of locals (one type per variable), and produces the HIR. Only what
   is reachable from the program's roots is checked (closed world): `main`, or,
   for a module a host drives, its public names. Host APIs come from stubs. *)

module A = Syntax.Ast
open Hir

let error = Syntax.Diag.error

(* -- module-level names ----------------------------------------------------------- *)

type modref = MRandom | MMath | MSys | MTime

type global =
  | GClass of cls
  | GFunc of func
  | GConst of const
  | GModule of modref
  | GTyping of string  (** dataclass, Final, Iterator, TracebackType, Enum, auto *)
  | GEnum of enum_

type menv = {
  globals : (string, global) Hashtbl.t;
  defs : (string, A.stmt) Hashtbl.t;  (** top-level definitions by name *)
  reachable : (string, unit) Hashtbl.t;
}

(* -- function scope --------------------------------------------------------------- *)

(* A list comprehension being checked: the hidden list it builds (made at its first append,
   when the element type is known), the element type expected, its name and place. *)
type comp_state = {
  cs_result : var option ref;
  cs_kind : [ `List | `Set | `Dict | `Any | `All ];
  cs_elt : ty option;  (** the element (a dict's key) type expected *)
  cs_val : ty option;  (** a dict's value type expected *)
  cs_name : string;
  cs_loc : A.loc;
}

(* A comprehension's kind and its element expressions (a dict's key and value). *)
let comp_form (e : A.expr) =
  match e.desc with
  | A.ListComp (x, gens) -> Some (`List, [ x ], gens)
  | A.SetComp (x, gens) -> Some (`Set, [ x ], gens)
  | A.DictComp (k, v, gens) -> Some (`Dict, [ k; v ], gens)
  | _ -> None

type fscope = {
  menv : menv;
  self_cls : cls option;
  ret : ty;
  in_init : bool;
  gen_elt : ty option;
  local_names : (string, unit) Hashtbl.t;  (** every name assigned in the body *)
  vars : (string, var) Hashtbl.t;  (** the locals typed so far *)
  mutable scoped : (string * var) list;  (** handler variables *)
  mutable narrowed : (int * ty) list;  (** var id -> narrowed type *)
  mutable loops : int;
  mutable in_finally : bool;
  mutable handler : var option list;  (** enclosing handlers' variables, innermost first *)
  mutable all_vars : var list;
  outer : fscope option;  (** a closure's enclosing function *)
  mutable captures : var list;  (** a closure's outer locals it reads *)
  body_ast : A.stmt list;
  param_names : string list;
  mutable comp_state : comp_state option;  (** inside a comprehension: its variables are its own *)
  mutable uses_self : bool;  (** a closure in a method that reads self: it captures it *)
  mutable nonlocals : string list;  (** a closure's `nonlocal` names *)
  mutable local_funcs : (int * param list) list;  (** nested functions with defaults: their variable, parameters *)
}

(* the type parameters of the generic function being declared or checked *)
let type_vars : string list ref = ref []

(* A type parameter's bound (def f[T: Shape]) or constraints (def f[T: (int, str)]). *)
type tbound = TBound of ty | TConstraints of ty list

(* the bounds and constraints of the type parameters in scope *)
let type_bounds : (string * tbound) list ref = ref []

let bound_of n = List.assoc_opt n !type_bounds

(* A value of a bounded type parameter where its bound is needed (a method of the bound, an
   operator of int): read as the bound. In C++ it is still the template parameter, of the
   type a call bound it to: a subclass (a pointer to it converts) or the bound itself. *)
let as_bound (x : expr) =
  match x.ty with
  | TVar n -> ( match bound_of n with Some (TBound b) -> { x with ty = b } | _ -> x)
  | _ -> x

(* the type parameters of the generic function being checked: a closure inside it is a
   template of them too *)
let cur_type_params : A.type_param list ref = ref []

(* The instances of generic classes made so far (Box[int]), one record each: types compare
   classes by identity. *)
let instances : cls list ref = ref []

(* the generic class whose fields and methods are being declared or checked: there Box[T] of
   its own parameters is the class itself *)
let cur_class : cls option ref = ref None

let instantiate (g : cls) (args : ty list) : cls =
  let own = List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams in
  if (match !cur_class with Some c -> c == g | None -> false) && List.length args = List.length own && List.for_all2 equal_ty own args then g   (* Box[T] in Box itself *)
  else
    match List.find_opt (fun i -> (match i.origin with Some g' -> g' == g | None -> false) && List.for_all2 equal_ty i.targs args) !instances with
    | Some i -> i
    | None ->
      let i = { g with targs = args; origin = Some g; fields = []; methods = []; tparams = [] } in
      instances := i :: !instances;
      i

let () = Hir.instantiate_hook := instantiate

(* Narrowings of fields (`if self.target is not None`, `isinstance(p.value, int)`) are kept
   with those of locals, under negative ids: one per base (a local's id, 0 for self) and
   field name. *)
let path_ids : (int * string, int) Hashtbl.t = Hashtbl.create 16
let path_info : (int, int * string) Hashtbl.t = Hashtbl.create 16

let path_id base f =
  match Hashtbl.find_opt path_ids (base, f) with
  | Some id -> id
  | None ->
    let id = -(Hashtbl.length path_ids + 1) in
    Hashtbl.replace path_ids (base, f) id;
    Hashtbl.replace path_info id (base, f);
    id

(* The narrowing key of a local or of a field of a local or self. *)
let narrow_key (x : expr) =
  match x.e with
  | Local v -> Some v.vid
  | Field ({ e = Local v; _ }, _, f) -> Some (path_id v.vid f.fname)
  | Field ({ e = Self; _ }, _, f) -> Some (path_id 0 f.fname)
  | _ -> None

(* Narrowings without those of a local [vid] and of its fields. *)
let drop_var vid narrowed =
  List.filter (fun (id, _) -> id <> vid && (match Hashtbl.find_opt path_info id with Some (b, _) -> b <> vid | None -> true)) narrowed

(* Narrowings without those of fields named [f], of any object (an assignment to one may
   change another's, through another name). *)
let drop_field f narrowed =
  List.filter (fun (id, _) -> match Hashtbl.find_opt path_info id with Some (_, g) -> g <> f | None -> true) narrowed

(* Reads of a union local narrowed to some of its members, with the union of those: where
   such a union is expected the value converts to it. *)
let narrowed_reads : (expr * ty) list ref = ref []

(* `x in flags`, found inside check_compare's `in` case *)
exception Flag_in of expr

let generic_counter = ref 0

(* the closures checked so far in the current module function, inner ones first *)
let closure_acc : func list ref = ref []

(* the closures checked so far in methods (__init__ too), with their class, inner ones first *)
let method_closure_acc : (func * cls) list ref = ref []

let var_counter = ref 0

let new_var name ty =
  incr var_counter;
  { vname = name; vty = ty; vid = !var_counter; raw = false; boxed = false; cname_ = Names.cpp name }

(* -- annotations ------------------------------------------------------------------ *)

let fault_types =
  [ ("IndexError", "check the index first: `if 0 <= i < len(xs)`");
    ("KeyError", "use `d.get(k, default)` or `if k in d`");
    ("ZeroDivisionError", "check the divisor first");
    ("OverflowError", "keep values in the 64-bit range");
    ("AssertionError", "a failed assert is a fault");
    ("RecursionError", "recursion beyond the limit is a fault");
    ("MemoryError", "heap exhaustion is a fault");
    ("ValueError", "a math domain error is a fault: check the argument first") ]

let parse_string_annotation (loc : A.loc) s =
  try !Syntax.Lexer.fstring_hook s 0 (String.length s) 1 0
  with Syntax.Diag.Error (_, msg) -> error loc "invalid annotation %S: %s" s msg

let is_reference = function
  | TClass c -> not c.value
  | TExcType | TTraceback | TIter _ | TGen _ | TCoro _ -> true
  | _ -> false

(* A written union: `T | None` of an object type is a TOptional (a null pointer); any other
   union a TUnion of its members in a canonical order. Members isinstance could not tell apart
   are rejected. *)
let union_ty loc (members : (A.loc * ty) list) =
  let flat = List.concat_map (fun (l, t) ->
      match t with
      | TUnion ts -> List.map (fun t -> (l, t)) ts
      | TOptional t -> [ (l, t); (l, TNone) ]
      | _ -> [ (l, t) ]) members in
  let ts = List.fold_left (fun acc (_, t) -> if List.exists (equal_ty t) acc then acc else acc @ [ t ]) [] flat in
  match ts with
  | [ t ] -> t
  | [ t; TNone ] | [ TNone; t ] when is_reference t -> TOptional t
  | _ ->
  List.iter (fun (l, t) ->
      match t with
      | TInt | TFloat | TBool | TStr | TNone | TList _ | TDict _ | TSet _ | TTuple _ | TClass _ | TEnum _ -> ()
      | _ -> Syntax.Diag.error l "a %s in a union is not supported yet" (ty_name t)) flat;
  let kind = function
    | TList _ -> Some "list" | TDict _ -> Some "dict" | TSet _ -> Some "set" | TTuple _ -> Some "tuple" | _ -> None in
  List.iter (fun a ->
      List.iter (fun b ->
          if a != b then begin
            (match (a, b) with
             | TClass c, TClass d when subclass c d ->
               Syntax.Diag.error loc "%s derives from %s: isinstance could not tell them apart in a union" c.cname d.cname
             | TBool, TInt -> Syntax.Diag.error loc "bool derives from int: isinstance could not tell them apart in a union"
             | _ -> ());
            match (kind a, kind b) with
            | Some k, Some k' when k = k' ->
              Syntax.Diag.error loc "two %s types in a union: isinstance could not tell them apart" k
            | _ -> ()
          end) ts) ts;
  let key t = ((if t = TNone then 1 else 0), ty_name t) in
  TUnion (List.sort (fun a b -> compare (key a) (key b)) ts)


(* wrap_i32 and the like: the type they wrap to. *)
let wrap_of_name n =
  if String.length n > 5 && String.sub n 0 5 = "wrap_" then
    match fixed_of_name (String.sub n 5 (String.length n - 5)) with
    | Some k when not (fixed_is_float k) -> Some k
    | _ -> None
  else None

(* A type whose == CPython takes from a dataclass's fields, where the generated code would
   compare objects: `in`, index(), count() and remove() on it are rejected. *)
let rec has_dataclass = function
  | TClass k -> k.dataclass
  | TTuple ts -> List.exists has_dataclass ts
  | TOptional t -> has_dataclass t
  | TUnion ts -> List.exists has_dataclass ts
  | _ -> false

(* What can be a dict key or a set element yet. *)
(* Dict keys and set elements: CPython's equality is what the runtime compares (a float nan,
   which CPython finds only as the same object, faults). A tuple of them too, not nested. An
   object by its own __hash__ (and __eq__); a union of members no value of one compares equal
   to a value of another (an IntEnum member equals its int, as 1 == 1.0). *)
let hashable = function
  | TInt | TFloat | TStr | TBool | TEnum _ -> true
  | TTuple ts -> List.for_all (function TInt | TFloat | TStr | TBool | TEnum _ -> true | _ -> false) ts
  | TClass c -> find_method c "__hash__" <> None
  | TUnion ts -> List.for_all (function TInt | TStr | TBool | TNone | TEnum { ekind = EPlain; _ } -> true | _ -> false) ts
  | _ -> false

(* a dict key or set element in a generic function: a type parameter too, checked where it is
   called (generic_call) *)
let hashable_decl = function TVar _ -> true | t -> hashable t

(* a.b.c as "a.b.c" *)
let rec dotted_name (e : A.expr) =
  match e.desc with
  | A.Name n -> Some n
  | A.Attribute (b, x) -> Option.map (fun d -> d ^ "." ^ x) (dotted_name b)
  | _ -> None

let rec ann_ty menv (e : A.expr) : ty =
  match e.desc with
  | A.Name "int" -> TInt
  | A.Name "float" -> TFloat
  | A.Name "bool" -> TBool
  | A.Name "str" -> TStr
  | A.Constant A.None_ -> TNone
  | A.Constant (A.Str s) -> ann_ty menv (parse_string_annotation e.loc s)
  | A.Name n when List.mem n !type_vars -> TVar n

  | A.Name n when (match Hashtbl.find_opt menv.globals n with Some (GTyping _) -> fixed_of_name n <> None | _ -> false) ->
    TFixed (Option.get (fixed_of_name n))
  | A.Attribute ({ desc = A.Name "snakehead"; _ }, n) when fixed_of_name n <> None -> TFixed (Option.get (fixed_of_name n))
  | A.Subscript ({ desc = A.Name n; _ }, args)
    when (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> c.tparams <> [] | _ -> false) ->
    (* an instance of a generic class: Box[int] *)
    let g = match Hashtbl.find menv.globals n with GClass c -> c | _ -> assert false in
    let args = match args.desc with A.Tuple ts -> ts | _ -> [ args ] in
    if List.length args <> List.length g.tparams then
      error e.loc "%s takes %d type argument(s), not %d" n (List.length g.tparams) (List.length args);
    let tys = List.map (fun (a : A.expr) ->
        let t = ann_ty menv a in
        if t = TNone then error a.loc "None as a type argument is not supported yet";
        t) args in
    TClass (instantiate g tys)
  | A.Name n -> (
    match Hashtbl.find_opt menv.globals n with
    | Some (GClass c) when c.tparams <> [] ->
      error e.loc "the generic class %s needs its type arguments here: %s[%s]" n n
        (String.concat ", " (List.map (fun (p : A.type_param) -> p.tname) c.tparams))
    | Some (GClass c) -> TClass c
    | Some (GEnum en) -> TEnum en
    | Some (GTyping "TracebackType") -> TTraceback
    | _ -> error e.loc "unknown type %s" n)
  | A.Subscript ({ desc = A.Name "list"; _ }, t) -> TList (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple ts; _ }) ->
    TTuple (List.map (ann_ty menv) ts)
  | A.Subscript ({ desc = A.Name "Iterator"; _ }, t) -> TIter (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "Generator"; _ }, { desc = A.Tuple [ y; s; r ]; _ }) ->
    TGen (ann_ty menv y, ann_ty menv s, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Generator"; _ }, _) -> error e.loc "write Generator[Y, S, R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, { desc = A.Tuple [ { desc = A.Constant A.None_; _ }; { desc = A.Constant A.None_; _ }; t ]; _ }) ->
    TCoro (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, _) -> error e.loc "write Coroutine[None, None, T] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Callable"; _ }, { desc = A.Tuple [ { desc = A.List ps; _ }; r ]; _ })
    when Hashtbl.find_opt menv.globals "Callable" = Some (GTyping "Callable") ->
    TFunc (List.map (ann_ty menv) ps, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Callable"; _ }, _) -> error e.loc "write Callable[[A, B], R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "type"; _ }, { desc = A.Name "BaseException"; _ }) -> TExcType
  | A.BinOp (_, A.BitOr, _) ->
    let rec leaves (x : A.expr) = match x.desc with A.BinOp (a, A.BitOr, b) -> leaves a @ leaves b | _ -> [ x ] in
    union_ty e.loc (List.map (fun (x : A.expr) -> (x.loc, ann_ty menv x)) (leaves e))
  | A.Subscript ({ desc = A.Name "dict"; _ }, { desc = A.Tuple [ k; v ]; _ }) ->
    let kt = ann_ty menv k in
    if not (hashable_decl kt) then error k.loc "dict keys must be int, float, str, bool, an Enum or a tuple of them yet";
    TDict (kt, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "set"; _ }, t) ->
    let et = ann_ty menv t in
    if not (hashable_decl et) then error t.loc "set elements must be int, float, str, bool, an Enum or a tuple of them yet";
    TSet et
  | A.Subscript ({ desc = A.Name ("dict" | "set"); _ }, _) -> error e.loc "write dict[K, V] or set[T]"
  | A.Attribute _ when dotted_name e <> None ->
    (* module.Class (in a string annotation: the module loader rewrote the others) *)
    ann_ty menv { e with desc = A.Name (Option.get (dotted_name e)) }
  | _ -> error e.loc "unsupported type annotation"

(* The bounds and constraints of type parameters: `T: Shape` (a class, or int, float, str,
   bool) and `T: (int, str)`. *)
let type_param_bounds menv (tps : A.type_param list) =
  let plain (b : A.expr) =
    let t = ann_ty menv b in
    if has_type_var t then error b.loc "a bound that names a type parameter is not supported yet";
    (match t with
     | TInt | TFloat | TStr | TBool | TClass _ -> ()
     | t -> error b.loc "a bound of type %s is not supported yet (a class, int, float, str or bool is)" (ty_name t));
    t in
  List.filter_map (fun (t : A.type_param) ->
      match t.tbound with
      | None -> None
      | Some { desc = A.Tuple cs; loc } ->
        if List.length cs < 2 then error loc "a type parameter needs two constraints or more";
        let ts = List.map plain cs in
        List.iter (fun a -> if List.length (List.filter (equal_ty a) ts) > 1 then error loc "%s is given twice" (ty_name a)) ts;
        Some (t.tname, TConstraints ts)
      | Some b -> Some (t.tname, TBound (plain b))) tps

(* -- expressions ------------------------------------------------------------------ *)

let rec assignable ~target (t : ty) =
  equal_ty target t
  ||
  match (target, t) with
  | TOptional _, TNone -> true
  | TOptional a, b -> assignable ~target:a b
  | TClass d, TClass c -> subclass c d   (* a subclass where its base is expected *)
  | TIter a, TGen (b, _, _) -> equal_ty a b   (* a generator is an iterator *)
  | _ -> false

(* The value [e] where a [target] is expected: an error when it does not fit. A fixed-width
   value read as an int (Widen) is stored as it is where the same type is expected. *)
(* An IntEnum or StrEnum member as its value (an int or a str); other values as they are. *)
let enum_as_value (e : expr) =
  match e.ty with
  | TEnum ({ ekind = EIntEnum | EStrEnum | EIntFlag; _ } as en) ->
    let ty = if en.ekind = EStrEnum then TStr else TInt in
    mk (Call (Builtin EnumValue, [ e ], [ 0 ])) ty e.loc
  | _ -> e

let rec expect_ty (loc : A.loc) ~target (e : expr) =
  match (target, e.e) with
  | _ when (match e.ty with TVar n -> not (equal_ty target e.ty) && (match bound_of n with Some (TBound _) -> true | _ -> false) | _ -> false) ->
    expect_ty loc ~target (as_bound e)   (* a bounded type parameter's value where its bound is expected *)
  | (TInt | TStr), _ when (match e.ty with TEnum { ekind = EIntEnum | EStrEnum | EIntFlag; _ } -> true | _ -> false)
                          && equal_ty target (enum_as_value e).ty ->
    enum_as_value e
  | TFixed k, Widen x when x.ty = TFixed k -> x
  | TFixed _, IfExp (c, a, b) when (match (a.e, b.e) with Widen _, Widen _ -> true | _ -> false) ->
    mk (IfExp (c, expect_ty loc ~target a, expect_ty loc ~target b)) target e.loc
  | TUnion ts, _ when (match e.ty with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty) | _ -> false) ->
    mk (ToUnion (-1, e)) target e.loc   (* a union of some of the members *)
  | TUnion ts, _ when (match List.assq_opt e !narrowed_reads with
      | Some (TUnion us) -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty)
      | _ -> false) ->
    (* narrowed to some members, which the union expected has: as that union *)
    let us = match List.assq_opt e !narrowed_reads with Some (TUnion us) -> us | _ -> assert false in
    if List.for_all (fun t -> List.exists (equal_ty t) us) ts then mk (ToUnion (-2, e)) target e.loc
    else mk (ToUnion (-1, mk (ToUnion (-2, e)) (TUnion us) e.loc)) target e.loc
  | TUnion ts, _ when not (equal_ty target e.ty) -> (
    (* a member's value (or a subclass's): as that member *)
    let rec find i = function
      | [] -> None
      | m :: rest -> if assignable ~target:m e.ty then Some (i, m) else find (i + 1) rest in
    match find 0 ts with
    | Some (k, m) -> mk (ToUnion (k, expect_ty loc ~target:m e)) target e.loc
    | None -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty))
  | _ ->
    if not (assignable ~target e.ty) then begin
      match target with
      | TFloat when e.ty = TInt -> error loc "an int where a float is expected: write a float literal (1.0) or float(x)"
      | TFixed k when e.ty = widened k ->
        error loc "a plain %s where %s is expected: write %s(x), which checks the range" (ty_name e.ty) (fixed_name k)
          (fixed_name k)
      | _ -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty)
    end;
    e

(* A fixed-width value as what it reads as, and back where the type is inferred. *)
let widen (x : expr) = match x.ty with TFixed k -> mk (Widen x) (widened k) x.loc | _ -> x

let unwiden (x : expr) = match x.e with Widen y -> y | _ -> x

let to_float (e : expr) = match e.ty with TInt -> mk (ToFloat e) TFloat e.loc | _ -> e

let rec const_int (e : expr) =
  match e.e with
  | Int n -> Some n
  | Const { kint = Some n; _ } -> Some n
  | Neg x -> Option.map Int64.neg (const_int x)
  | _ -> None

let fold_int loc op a b =
  let open Int64 in
  let ok r = Some r in
  match op with
  | A.Add ->
    let r = add a b in
    if (logxor a r) |> logand (logxor b r) < 0L then error loc "constant expression overflows 64 bits" else ok r
  | A.Sub ->
    let r = sub a b in
    if logand (logxor a b) (logxor a r) < 0L then error loc "constant expression overflows 64 bits" else ok r
  | A.Mult ->
    if a <> 0L && (div (mul a b) a <> b || (a = -1L && b = min_int)) then
      error loc "constant expression overflows 64 bits"
    else ok (mul a b)
  | A.FloorDiv | A.Mod ->
    if b = 0L then error loc "division by zero";
    if a = min_int && b = -1L then error loc "constant expression overflows 64 bits";
    let q = div a b and r = rem a b in
    let adjust = r <> 0L && (r < 0L) <> (b < 0L) in
    if op = A.FloorDiv then ok (if adjust then sub q 1L else q) else ok (if adjust then add r b else r)
  | _ -> None

let rec const_value (e : expr) : int64 option =
  match e.e with
  | Int n -> Some n
  | Const k -> k.kint
  | Neg x -> Option.map Int64.neg (const_value x)
  | Arith (op, a, b) -> (
    match (const_value a, const_value b) with
    | Some x, Some y -> fold_int e.loc op x y
    | _ -> None)
  | _ -> None

let printable_check (loc : A.loc) (t : ty) =
  let rec ok = function
    | TInt | TFloat | TBool | TStr | TEnum _ -> true
    | TFixed k -> k <> U32 && k <> U64   (* the runtime has no text for an unsigned element yet *)
    | TClass c when find_method c "__repr__" <> None -> true   (* its own __repr__ is its repr_ *)
    | TClass c when c.dataclass ->
      (generic_of c).printed <- true;
      (* a fixed-width field is read as an int or a float in its repr *)
      List.for_all (fun f -> match member_ty c f.fty with TFixed _ -> true | t -> ok t) (generic_of c).fields
    | TTuple ts -> List.for_all ok ts
    | TUnion ts -> List.for_all (fun t -> t = TNone || ok t) ts   (* in a container: its member's text *)
    | TList t -> ok t
    | TDict (k, v) -> ok k && ok v
    | TSet _ -> false   (* its order is CPython's hash order *)
    | TVar n -> (
      (* a constrained type parameter: printable as each of its types *)
      match bound_of n with
      | Some (TBound b) -> ok b
      | Some (TConstraints cs) -> List.for_all (fun c -> match c with TClass _ -> false | c -> ok c) cs
      | None -> false)
    | _ -> false
  in
  (* a union only at the top: its text is chosen by the member it holds *)
  let ok_top = function
    | TUnion ts -> List.for_all (fun t -> t = TNone || ok t) ts
    | TClass c when find_method c "__str__" <> None -> true   (* print and str() call it *)
    | TNone -> true   (* None itself *)
    | t -> ok t in
  if not (ok_top t) then error loc "printing a %s is not supported yet" (ty_name t)

let call_builtin_ b ty loc args order = mk (Call (Builtin b, args, order)) ty loc

let math_fn = function
  | "sqrt" -> Some MathSqrt
  | "sin" -> Some MathSin
  | "cos" -> Some MathCos
  | "fabs" -> Some MathFabs
  | _ -> None

let operator_methods =
  [ (A.Add, "__add__", "+"); (A.Sub, "__sub__", "-"); (A.Mult, "__mul__", "*"); (A.Div, "__truediv__", "/") ]

(* A local, or in a closure an outer local, which the closure then captures. *)
let rec lookup_local fs name =
  match List.assoc_opt name fs.scoped with
  | Some v -> Some v
  | None -> (
    match Hashtbl.find_opt fs.vars name with
    | Some v -> Some v
    | None when Hashtbl.mem fs.local_names name -> None
    | None -> (
      match fs.outer with
      | None -> None
      | Some o -> (
        match lookup_local o name with
        | Some v ->
          if not (List.memq v fs.captures) then fs.captures <- fs.captures @ [ v ];
          Some v
        | None -> None)))

let enum_value_ty (en : enum_) = match en.members with (_, EStr _) :: _ -> TStr | _ -> TInt

(* the Enum a name refers to: `Color` in len(Color) and `for c in Color` *)
let enum_named fs (e : A.expr) =
  match e.desc with
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match Hashtbl.find_opt fs.menv.globals n with Some (GEnum en) -> Some en | _ -> None)
  | _ -> None

let local_expr fs (v : var) loc =
  let ty = match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty in
  match (v.vty, ty) with
  | TUnion _, TUnion _ ->
    (* narrowed to some members: still the union, which converts to theirs where expected *)
    let x = mk (Local v) v.vty loc in
    narrowed_reads := (x, ty) :: !narrowed_reads;
    x
  | TUnion ts, _ ->
    (* narrowed to one member: that member's value *)
    let rec index i = function [] -> assert false | m :: rest -> if equal_ty m ty then i else index (i + 1) rest in
    mk (UnionGet (mk (Local v) v.vty loc, index 0 ts)) ty loc
  | _ -> mk (Local v) ty loc

(* Every value of a fixed-width type reads as an int or a float (it is one in CPython: i32
   derives from int); check_expr_ keeps it, for assignment targets. *)
let rec check_expr fs ?expected (e : A.expr) : expr = widen (check_expr_ fs ?expected e)

and check_expr_ fs ?expected (e : A.expr) : expr =
  let loc = e.loc in
  match e.desc with
  | A.Constant c -> (
    match c with
    | A.Int s -> (
      match Int64.of_string_opt s with
      | Some n -> mk (Int n) TInt loc
      | None -> error loc "integer literal beyond 64 bits")
    | A.Float (f, text) -> mk (Float (f, text)) TFloat loc
    | A.Str s -> mk (Str s) TStr loc
    | A.Bool b -> mk (Bool b) TBool loc
    | A.None_ -> mk None_ TNone loc
    | _ -> error loc "unsupported literal")
  | A.Name n when (match (expected, Hashtbl.find_opt fs.menv.globals n) with
      | Some (TFunc _), Some (GFunc f) -> f.fast.type_params <> [] && lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
      | _ -> false) -> (
    (* a generic function as a value: its type arguments from the function type expected *)
    match (expected, Hashtbl.find fs.menv.globals n) with
    | Some (TFunc (pts, r)), GFunc fn -> generic_ref fs loc fn pts r
    | _ -> assert false)
  | A.Name n -> check_name fs loc n
  | A.Attribute (base, attr) -> check_attribute fs loc base attr
  | A.Call ({ desc = A.Name "set"; _ }, [], []) when (match expected with Some (TSet _) -> lookup_local fs "set" = None | _ -> false) ->
    call_builtin_ SetLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name "dict"; _ }, [], []) when (match expected with Some (TDict _) -> lookup_local fs "dict" = None | _ -> false) ->
    call_builtin_ DictLit (Option.get expected) loc [] []
  | A.Call ({ desc = A.Name ("set" | "dict"); _ }, [], []) when expected = None ->
    error loc "an empty set or dict needs a type: annotate the variable (s: set[int] = set())"
  | A.Call (f, args, kws) -> check_call fs ?expected loc f args kws
  | A.BinOp (a, op, b) -> (
    (* each operand checked once (checking makes closures, and a chain of | would take
       exponential time), then the operator chosen by their types; the right one first, as
       before (the order a closure lists its captures in) *)
    let y = check_expr fs b in
    let x = check_expr fs a in
    let flag = match (x.ty, y.ty) with TEnum en, _ | _, TEnum en -> is_flag en | _ -> false in
    match op with
    | A.BitOr | A.BitAnd | A.BitXor when flag -> (
      (* Flag values combine into a value of the Flag; an IntFlag's with an int too *)
      match (x.ty, y.ty) with
      | TEnum e1, TEnum e2 when e1 == e2 -> mk (Arith (op, x, y)) x.ty loc
      | TEnum ({ ekind = EIntFlag; _ } as en), TInt -> mk (Arith (op, x, call_builtin (EnumOf en) x.ty y.loc [ y ])) x.ty loc
      | TInt, TEnum ({ ekind = EIntFlag; _ } as en) -> mk (Arith (op, call_builtin (EnumOf en) y.ty x.loc [ x ], y)) y.ty loc
      | _ -> error loc "unsupported operand types %s and %s" (ty_name x.ty) (ty_name y.ty))
    | _ -> check_binop fs loc op (enum_as_value (as_bound x)) (enum_as_value (as_bound y)))
  | A.UnaryOp (A.USub, a) -> (
    let a = enum_as_value (as_bound (check_expr fs a)) in
    match a.ty with
    | TInt | TFloat -> mk (Neg a) a.ty loc
    | _ -> error loc "unary - on %s is not supported" (ty_name a.ty))
  | A.UnaryOp (A.UAdd, a) ->
    let a = enum_as_value (as_bound (check_expr fs a)) in
    if a.ty = TInt || a.ty = TFloat then a else error loc "unary + on %s is not supported" (ty_name a.ty)
  | A.UnaryOp (A.Not, a) -> mk (Not (check_cond fs a)) TBool loc
  | A.UnaryOp (A.Invert, a) -> (
    let x = check_expr fs a in
    match x.ty with
    | TEnum en when is_flag en ->
      (* ~flag: the members' bits it lacks *)
      call_builtin (RuntimeFn ("enum_invert_", false, None)) x.ty loc [ x ]
    | _ ->
    let a = enum_as_value (as_bound x) in
    match a.ty with
    | TInt -> mk (Arith (A.BitXor, a, mk (Int (-1L)) TInt loc)) TInt loc   (* ~a is a ^ -1 *)
    | t -> error loc "~ on %s is not supported" (ty_name t))
  | A.BoolOp (op, vs) ->
    let vs = List.map (check_expr fs) vs in
    List.iter (fun (v : expr) -> if v.ty <> TBool then error v.loc "`and`/`or` on a %s is not supported outside a condition" (ty_name v.ty)) vs;
    mk (if op = A.And then And vs else Or vs) TBool loc
  | A.Compare (a, ops, cs) -> check_compare fs loc a ops cs
  | A.IfExp (t, b, o) ->
    let t = check_cond fs t in
    (* each branch sees what the condition narrows, as an if statement's do:
       `x.n if x is not None else 0` *)
    let then_n, else_n = narrowings fs t in
    let saved = fs.narrowed in
    fs.narrowed <- then_n @ saved;
    let b = check_expr fs ?expected b in
    fs.narrowed <- else_n @ saved;
    let o = check_expr fs ?expected o in
    fs.narrowed <- saved;
    (match expected with
    | Some (TUnion _ as u) when not (equal_ty b.ty o.ty) ->
      (* `x - 1 if x > 0 else None` where an int | None is expected: each branch as a member *)
      mk (IfExp (t, expect_ty b.loc ~target:u b, expect_ty o.loc ~target:u o)) u loc
    | _ ->
      let ty =
        if equal_ty b.ty o.ty then b.ty
        else if b.ty = TNone && is_reference o.ty then TOptional o.ty
        else if o.ty = TNone && is_reference b.ty then TOptional b.ty
        (* `x if c else y` with x: T and y: T | None: a T | None, as mypy joins them *)
        else if (match o.ty with TOptional t -> equal_ty t b.ty | _ -> false) then o.ty
        else if (match b.ty with TOptional t -> equal_ty t o.ty | _ -> false) then b.ty
        else error loc "the branches have different types: %s and %s" (ty_name b.ty) (ty_name o.ty)
      in
      mk (IfExp (t, b, o)) ty loc)
  | A.Subscript (v, i) when enum_named fs v <> None -> (
    let en = Option.get (enum_named fs v) in
    match i.desc with
    | A.Constant (A.Str n) -> (
      match List.find_index (fun (m, _) -> m = n) en.members with
      | Some k -> mk (EnumMember (en, k)) (TEnum en) loc
      | None -> (
        match List.assoc_opt n en.ealiases with
        | Some k -> mk (EnumMember (en, k)) (TEnum en) loc   (* an alias *)
        | None -> error i.loc "%s has no member %s" en.ename n))
    | _ ->
      let x = check_expr fs i in
      if x.ty <> TStr then error i.loc "%s[...] takes a member's name (a str)" en.ename;
      call_builtin (EnumNamed en) (TEnum en) loc [ x ])
  | A.Subscript (v, i) -> (
    let v = check_expr fs v in
    match (v.ty, i.desc) with
    | TStr, A.Slice (lo, hi, None) ->
      let bound d = function
        | None -> mk (Int d) TInt loc
        | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
      let lo = bound 0L lo in
      let hi = match (hi, v.e) with
        | None, (Local _ | Str _ | Const _) -> call_builtin_ Len TInt loc [ v ] [ 0 ]
        | _ -> bound Int64.max_int hi in
      call_builtin_ StrSlice TStr loc [ v; lo; hi ] [ 0; 1; 2 ]
    | TList _, A.Slice (lo, hi, None) ->
      let bound d = function
        | None -> mk (Int d) TInt loc
        | Some (x : A.expr) -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x' in
      call_builtin_ (RuntimeFn ("slice", false, Some "allocates a list")) v.ty loc [ v; bound 0L lo; bound Int64.max_int hi ] [ 0; 1; 2 ]
    | (TStr | TList _), A.Slice (lo, hi, Some st) ->
      (* xs[a:b:c]: omitted bounds are None (their meaning depends on the step's sign) *)
      let st' = check_expr fs st in
      if st'.ty <> TInt then error st.loc "a slice step must be an int";
      let what = if v.ty = TStr then "allocates a str" else "allocates a list" in
      call_builtin_ (RuntimeFn (".slice", true, Some what)) v.ty loc [ v; slice_bound fs lo; slice_bound fs hi; st' ] [ 0; 1; 2; 3 ]
    | _, A.Slice _ -> error loc "slices of a %s are not supported yet (str and list slices are)" (ty_name v.ty)
    | TDict (k, t), _ ->
      let i' = expect_ty i.loc ~target:k (check_expr fs ~expected:k i) in
      mk (Index (v, i')) t loc
    | TStr, _ ->
      let i = check_expr fs i in
      if i.ty <> TInt then error i.loc "a str index must be an int";
      mk (Index (v, i)) TStr loc
    | TList t, _ ->
      let i = check_expr fs i in
      if i.ty <> TInt then error i.loc "a list index must be an int";
      mk (Index (v, i)) t loc
    | _ -> error loc "indexing a %s is not supported yet" (ty_name v.ty))
  | A.List elts -> (
    match (expected, elts) with
    | Some (TList t), _ ->
      let es = List.map (fun x -> let x' = check_expr fs ~expected:t x in expect_ty x.A.loc ~target:t x') elts in
      mk (ListLit es) (TList t) loc
    | _, [] -> error loc "an empty list needs a type: annotate the variable (xs: list[int] = [])"
    | _, first :: rest ->
      (* the first element checked once: its type is the list's *)
      let f = unwiden (check_expr fs first) in   (* [i32(1), i32(2)]: a list[i32], as mypy infers *)
      if f.ty = TNone then error first.loc "a list of None is not supported";
      let es = List.map (fun x -> let x' = check_expr fs ~expected:f.ty x in expect_ty x.A.loc ~target:f.ty x') rest in
      mk (ListLit (f :: es)) (TList f.ty) loc)
  | A.Tuple elts ->
    let es = List.map (check_expr fs) elts in
    List.iter (fun (x : expr) -> if x.ty = TNone then error x.loc "None in a tuple is not supported") es;
    mk (TupleLit es) (TTuple (List.map (fun (x : expr) -> x.ty) es)) loc
  | A.JoinedStr parts ->
    let part (p : A.expr) =
      match p.desc with
      | A.Constant (A.Str s) -> FLit s
      | A.FormattedValue (v, conv, spec) ->
        if conv = 97 then error v.loc "f-string conversion !a is not supported";
        let v' = as_bound (check_expr fs v) in
        (* the spec: written out, or made when the program runs from its fields (f"{x:{w}}") *)
        let spec = match spec with
          | None | Some { desc = A.JoinedStr []; _ } -> `None
          | Some { desc = A.JoinedStr [ { desc = A.Constant (A.Str s); _ } ]; _ } -> `Lit s
          | Some { desc = A.JoinedStr qs; _ } ->
            `Dyn (List.map (fun (q : A.expr) ->
                match q.desc with
                | A.Constant (A.Str s) -> FLit s
                | A.FormattedValue (w, c, None) -> format_field v.loc (check_expr fs w) c `None
                | _ -> error q.loc "a replacement field with a spec inside a format spec is not supported yet") qs)
          | Some s -> error s.loc "unsupported format spec" in
        format_field v.loc v' conv spec
      | _ -> error p.loc "unsupported f-string part"
    in
    mk (Format (List.map part parts)) TStr loc
  | A.ListComp _ | A.SetComp _ | A.DictComp _ -> comp_expr fs ?expected e
  | A.Dict (ks, vs) -> (
    let keys = List.map (function Some k -> k | None -> error loc "** in a dict literal is not supported") ks in
    match (expected, keys) with
    | Some (TDict (kt, vt)), _ -> dict_lit fs loc kt vt keys vs
    | _, [] -> error loc "an empty dict needs a type: annotate the variable (d: dict[str, int] = {})"
    | _, k :: _ ->
      (* the first item checked once: its types are the dict's *)
      let k' = check_expr fs k in
      let v' = check_expr fs (List.hd vs) in
      if not (hashable k'.ty) then error k.loc "dict keys must be int, float, str, bool, an Enum or a tuple of them yet";
      dict_lit fs loc ~first:(k', v') k'.ty v'.ty keys vs)
  | A.Set elts -> (
    (* without a type expected, the first element checked once: its type is the set's *)
    let et, first = match (expected, elts) with
      | Some (TSet t), _ -> (t, None)
      | _, first :: _ -> let f = check_expr fs first in (f.ty, Some f)
      | _, [] -> error loc "unexpected empty set" in
    if not (hashable et) then error loc "set elements must be int, float, str, bool, an Enum or a tuple of them yet";
    let es = List.mapi (fun i x ->
        let x' = match first with Some f when i = 0 -> f | _ -> check_expr fs ~expected:et x in
        expect_ty x.A.loc ~target:et x') elts in
    call_builtin_ SetLit (TSet et) loc es (List.mapi (fun i _ -> i) es))
  | A.Lambda (args, body) -> (
    match expected with
    | Some (TFunc (pts, r) as ty) ->
      let a = args in
      if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None || a.defaults <> [] then
        error loc "a lambda with only plain parameters is supported";
      if List.length a.args <> List.length pts then
        error loc "this lambda takes %d argument(s), where a %s is expected" (List.length a.args) (ty_name ty);
      let params = List.map2 (fun (x : A.arg) t -> { pname = x.name; pty = t; pdefault = None; pvar = new_var x.name t }) a.args pts in
      (* a generic call's type parameters not inferred yet (T'1); the enclosing generic
         function's own (T) are known *)
      let rec open_ = function TVar n -> String.contains n '\'' | t -> has_type_var t && List.exists open_ (match t with
          | TList t | TSet t | TOptional t | TIter t -> [ t ] | TDict (a, b) -> [ a; b ]
          | TTuple ts | TUnion ts -> ts | TFunc (ps, r) -> r :: ps | _ -> []) in
      List.iter (fun t -> if open_ t then error loc "the parameter types of this lambda are not known yet: pass the arguments that fix them first") pts;
      let inner = closure_scope fs loc ~ret:r params [] in
      (* a result type a generic call has yet to infer: the body's type *)
      let x = if open_ r then check_expr inner body else expect_ty body.loc ~target:r (check_expr inner ~expected:r body) in
      let r = if open_ r then x.ty else r in
      let s = mk_stmt (if r = TNone then ExprStmt x else Return (Some x)) body.loc in
      mk (Closure (make_closure fs inner "lambda" loc params r [ s ])) (TFunc (pts, r)) loc
    | _ ->
      error loc "a lambda needs a known type: assign it to an annotated variable (f: Callable[[int], int] = lambda x: ...) or pass it as an argument")
  | A.GeneratorExp _ ->
    error loc "a generator expression is supported only as the argument of sum, min, max, any, all, sorted, list, set or str.join yet"
  | A.Yield _ | A.YieldFrom _ ->
    error loc "yield is supported only as a statement or as the whole value of an assignment to a name"
  | A.Await _ ->
    error loc "await is supported only as a statement, or as the whole value of an assignment to a name or of a return"
  | A.NamedExpr _ -> error loc "assignment expressions (:=) are not supported"
  | A.Starred _ -> error loc "* unpacking is not supported"
  | A.Slice _ -> error loc "slices are not supported yet"
  | A.FormattedValue _ -> error loc "unexpected f-string part"

(* A field read where a test narrowed it: as the member left (an `is not None` one checked
   again, a union one's member checked again: a call since the test may have changed it). *)
and narrowed_field fs (x : expr) =
  match narrow_key x with
  | Some id when id < 0 -> (
    match (List.assoc_opt id fs.narrowed, x.ty) with
    | Some t, TOptional _ -> mk (NotNone x) t x.loc
    | Some (TUnion _ as t), TUnion _ -> narrowed_reads := (x, t) :: !narrowed_reads; x
    | Some t, TUnion ts ->
      let rec index i = function [] -> assert false | m :: rest -> if equal_ty m t then i else index (i + 1) rest in
      mk (UnionGet (x, index 0 ts)) t x.loc
    | _ -> x)
  | _ -> x

(* A condition: any value Python takes as true or false. *)
and check_cond fs (e : A.expr) : expr =
  match e.desc with
  | A.BoolOp (A.And, vs) ->
    (* a later operand sees what the earlier ones narrow: isinstance(x, int) and x > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> let c = check_cond fs v in fs.narrowed <- fst (narrowings fs c) @ fs.narrowed; c) vs in
    fs.narrowed <- saved;
    mk (And vs) TBool e.loc
  | A.BoolOp (_, vs) ->
    (* a later operand runs where the earlier ones were false: x is None or x.n > 0 *)
    let saved = fs.narrowed in
    let vs = List.map (fun v -> let c = check_cond fs v in fs.narrowed <- snd (narrowings fs c) @ fs.narrowed; c) vs in
    fs.narrowed <- saved;
    mk (Or vs) TBool e.loc
  | A.UnaryOp (A.Not, a) -> mk (Not (check_cond fs a)) TBool e.loc
  | _ -> (
    let x = as_bound (check_expr fs e) in
    match x.ty with
    | TBool -> x
    | TEnum en when is_flag en ->
      (* a Flag value is false when no bit is set *)
      mk (Compare (A.NotEq, call_builtin EnumValue TInt e.loc [ x ], mk (Int 0L) TInt e.loc)) TBool e.loc
    | TInt | TFloat | TOptional _ | TList _ | TStr | TDict _ | TSet _ -> mk (Truth x) TBool e.loc
    | TUnion _ as t ->
      error e.loc "a union (%s) as a condition is not supported yet: test isinstance() or `is None` first" (ty_name t)
    | t -> error e.loc "a %s as a condition is not supported yet" (ty_name t))

and check_name fs loc n =
  match lookup_local fs n with
  | Some v -> local_expr fs v loc
  | None ->
    if Hashtbl.mem fs.local_names n then error loc "local variable %s is used before it is assigned" n
    else if n = "self" && fs.self_cls <> None then begin
      (* in a closure: captured, by it and by the closures it is in *)
      let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
      mark fs;
      mk Self (TClass (Option.get fs.self_cls)) loc
    end
    else begin
      match Hashtbl.find_opt fs.menv.globals n with
      | Some (GConst k) -> mk (Const k) k.kty loc
      | Some (GFunc f) when f.fast.type_params <> [] ->
        error loc "the generic function %s needs a function type here: assign it where one is annotated (f: Callable[[int], int] = %s)" n n
      | Some (GFunc f) when f.generator = None && f.extern = None ->
        mk (FuncRef f) (TFunc (List.map (fun p -> p.pty) f.fsig.params, f.fsig.ret)) loc   (* a function value *)
      | Some (GClass _) | Some (GFunc _) -> error loc "%s can only be called here" n
      | Some (GModule _) -> error loc "module %s can only be used as module.name" n
      | Some (GTyping _) -> error loc "%s is a typing name" n
      | Some (GEnum _) ->
        error loc "the Enum %s is supported only as %s.MEMBER, %s(value), len(%s) and `for x in %s`" n n n n n
      | None -> (
        match n with
        | "NotImplemented" when fs.ret = TBool ->
          (* __eq__'s answer for another type: never reached, `other` is of this class *)
          mk (Bool false) TBool loc
        | "print" | "len" | "int" | "float" | "range" | "abs" | "super" ->
          error loc "%s can only be called here" n
        | _ -> error loc "unknown name %s" n)
    end

and builtin_const name ty loc v = mk (Const { kname = name; kty = ty; kvalue = v; kint = None; kmod = "" }) ty loc

and check_attribute fs loc (base : A.expr) attr =
  match base.desc with
  | A.Name m when lookup_local fs m = None && not (Hashtbl.mem fs.local_names m) -> (
    match Hashtbl.find_opt fs.menv.globals m with
    | Some (GModule MMath) when attr = "pi" -> builtin_const "math.pi" TFloat loc (mk (Float (Float.pi, "")) TFloat loc)
    | Some (GModule MSys) when attr = "argv" -> builtin_const "sys.argv" (TList TStr) loc (mk None_ TNone loc)
    | Some (GModule _) -> error loc "%s.%s is not supported" m attr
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
    | _ -> field_access fs loc (check_expr fs base) attr)
  | _ -> field_access fs loc (check_expr fs base) attr

and field_access fs loc (b : expr) attr =
  let b = as_bound b in
  match b.ty with
  | TClass c -> (
    ensure_fields fs.menv c ~reader:fs;
    match find_field c attr with
    | Some f -> narrowed_field fs (mk (Field (b, c, f)) (member_ty c f.fty) loc)
    | None -> (
      match find_method c attr with
      | Some m ->
        (* a bound method as a value: the object is read now *)
        if String.length attr > 4 && String.sub attr 0 2 = "__" then error loc "%s as a value is not supported" attr;
        if m.mast.type_params <> [] then error loc "a generic method as a value is not supported yet";
        if m.mcls.chost <> None then error loc "a host class's method as a value is not supported yet";
        mk (BoundMethod (b, m)) (TFunc (List.map (fun p -> member_ty c p.pty) m.msig.params, member_ty c m.msig.ret)) loc
      | None -> error loc "%s has no attribute %s" c.cname attr))
  | TOptional (TClass _) -> error loc "this value may be None: test `is not None` first"
  | TEnum en -> (
    match attr with
    | _ when List.mem attr en.eprops ->
      (* a property: its function, on the member *)
      let fn = List.assoc attr en.emethods in
      mk (Call (Func fn, [ b ], [ 0 ])) fn.fsig.ret loc
    | "name" when is_flag en ->
      (* a combination of a Flag's members is named by them; 0 has no name *)
      call_builtin (RuntimeFn ("enum_name_or_none_", false, Some "allocates a str")) (TUnion [ TStr; TNone ]) loc [ b ]
    | "name" -> call_builtin EnumName TStr loc [ b ]
    | "value" -> call_builtin EnumValue (enum_value_ty en) loc [ b ]
    | _ -> error loc "%s has no attribute %s (an Enum member has .name and .value)" en.ename attr)
  | t -> error loc "%s has no attribute %s" (ty_name t) attr

and check_binop fs loc op (a : expr) (b : expr) =
  match (a.ty, b.ty) with
  | TVar n, TVar m when n = m && (match bound_of n with Some (TConstraints _) -> true | _ -> false) ->
    (* a constrained type parameter: the operator must give that type for each of its types *)
    let cs = match bound_of n with Some (TConstraints cs) -> cs | _ -> assert false in
    if not (List.mem op [ A.Add; A.Sub; A.Mult ]) then
      error loc "only + - * are supported yet on a value of the constrained type parameter %s" (ty_name a.ty);
    List.iter (fun c ->
        let r = check_binop fs loc op { a with ty = c } { b with ty = c } in
        (match (c, r.e) with
         | TClass _, _ | _, Operator _ -> error loc "an operator of a class on a constrained type parameter is not supported yet"
         | _ -> ());
        if not (equal_ty r.ty c) then
          error loc "%s %s %s gives a %s, not a %s: a constrained type parameter's operator must keep the type" (ty_name c)
            (match op with A.Add -> "+" | A.Sub -> "-" | _ -> "*") (ty_name c) (ty_name r.ty) (ty_name c)) cs;
    mk (Arith (op, a, b)) a.ty loc
  | TVar _, _ | _, TVar _ -> error loc "operators on a value of a type parameter are not supported (give it a bound: def f[T: int])"
  | TInt, TInt -> (
    match op with
    | A.Add | A.Sub | A.Mult ->
      (match (const_int a, const_int b) with Some x, Some y -> ignore (fold_int loc op x y) | _ -> ());
      mk (Arith (op, a, b)) TInt loc
    | A.FloorDiv | A.Mod ->
      (match const_int b with Some 0L -> error loc "division by zero" | _ -> ());
      mk (Arith (op, a, b)) TInt loc
    | A.Div ->
      (match const_int b with Some 0L -> error loc "division by zero" | _ -> ());
      mk (Arith (A.Div, a, b)) TFloat loc
    | A.Pow -> (
      (* CPython's result is an int for an exponent >= 0 and a float for a negative one: the
         compiler must know which, so the exponent is a constant *)
      match const_int b with
      | Some n when Int64.compare n 0L >= 0 -> mk (Arith (A.Pow, a, b)) TInt loc
      | Some _ -> mk (Arith (A.Pow, to_float a, to_float b)) TFloat loc
      | None ->
        (* known only when it runs: an int, and a negative exponent (a float in CPython) is a
           ValueError fault *)
        mk (Arith (A.Pow, a, b)) TInt loc)
    | A.LShift | A.RShift ->
      (match const_int b with Some n when Int64.compare n 0L < 0 -> error loc "negative shift count" | _ -> ());
      mk (Arith (op, a, b)) TInt loc
    | A.BitAnd | A.BitOr | A.BitXor -> mk (Arith (op, a, b)) TInt loc
    | A.MatMult -> error loc "@ is not supported")
  | (TInt | TFloat), (TInt | TFloat) -> (
    match op with
    | A.Add | A.Sub | A.Mult | A.Div | A.Pow -> mk (Arith (op, to_float a, to_float b)) TFloat loc
    | A.Mod | A.FloorDiv -> mk (Arith (op, to_float a, to_float b)) TFloat loc
    | _ -> error loc "bitwise operators on floats are not allowed")
  | TClass c, _ when c.value -> (
    match List.find_opt (fun (o, _, _) -> o = op) operator_methods with
    | None -> error loc "this operator is not defined for %s" c.cname
    | Some (_, mname, sym) -> (
      match find_method c mname with
      | None -> error loc "%s has no %s" c.cname mname
      | Some m ->
        let p = List.hd m.msig.params in
        let b = expect_ty loc ~target:p.pty b in
        mk (Operator (sym, c, m, a, b)) m.msig.ret loc))
  | TClass c, _ -> error loc "operators on %s objects are not supported yet (only on frozen value dataclasses)" c.cname
  | TStr, TStr when op = A.Add -> mk (Arith (A.Add, a, b)) TStr loc
  | TStr, _ when op = A.Mod -> (
    match a.e with
    | Str s ->
      let args = match (b.e, b.ty) with
        | TupleLit xs, _ -> xs
        | _, TTuple _ -> error b.loc "%% formatting with a tuple that is not written out is not supported yet"
        | _ -> [ b ] in
      percent_format loc s args
    | _ -> error loc "%% formatting needs a literal format string here")
  | TList x, TList y when op = A.Add && equal_ty x y -> mk (Arith (A.Add, a, b)) a.ty loc
  | TList _, TInt when op = A.Mult -> mk (Arith (A.Mult, a, b)) a.ty loc
  | TInt, TList _ when op = A.Mult -> mk (Arith (A.Mult, a, b)) b.ty loc
  | TStr, TInt | TInt, TStr when op = A.Mult -> mk (Arith (A.Mult, a, b)) TStr loc
  | TSet x, TSet y when equal_ty x y && (op = A.BitOr || op = A.BitAnd || op = A.Sub) -> mk (Arith (op, a, b)) a.ty loc
  | _ -> error loc "unsupported operand types %s and %s" (ty_name a.ty) (ty_name b.ty)

and check_compare fs loc (a : A.expr) ops cs =
  try check_compare_ fs loc a ops cs with Flag_in x -> x

and check_compare_ fs loc (a : A.expr) ops cs =
  match (ops, cs) with
  | [ ((A.Is | A.IsNot) as op) ], [ { desc = A.Constant A.None_; _ } ] ->
    let x = check_expr fs a in
    (match x.ty with
     | TOptional _ | TNone -> ()
     | TUnion ts when List.mem TNone ts -> ()
     | _ -> error loc "this value is never None");
    mk (IsNone (x, op = A.Is)) TBool loc
  | [ ((A.In | A.NotIn) as op) ], [ c ] ->
    let x = check_expr fs a in
    let c' = check_expr fs c in
    (match c'.ty with
     | TEnum en when is_flag en ->
       (* a Flag value holds another when it has all its bits *)
       let x = expect_ty a.loc ~target:c'.ty x in
       let has = call_builtin_ (RuntimeFn ("enum_contains_", false, None)) TBool loc [ c'; x ] [ 1; 0 ] in
       raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
     | _ -> ());
    let elt = match c'.ty with
      | TDict (k, _) -> k
      | TSet t | TList t -> t
      | TStr -> TStr
      | t -> error c.loc "`in` on a %s is not supported" (ty_name t) in
    let x = expect_ty a.loc ~target:elt x in
    if has_dataclass elt && not (hashable elt && (match c'.ty with TSet _ | TDict _ -> true | _ -> false)) then begin
      (* compared by __eq__, as CPython does *)
      (match c'.ty with
       | TList _ -> ()
       | t -> error c.loc "`in` on a %s of dataclasses is not supported yet (on a list it is)" (ty_name t));
      if not (eq_comparable elt) then error c.loc "`in` on a %s is not supported yet: an element's field cannot be compared as CPython does" (ty_name c'.ty);
      mark_compared elt;
      let has = call_builtin_ (RuntimeFn ("snakehead::py_contains", false, None)) TBool loc [ c'; x ] [ 1; 0 ] in
      raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
    end;
    (* x is evaluated first *)
    call_builtin_ (Contains (op = A.NotIn)) TBool loc [ c'; x ] [ 1; 0 ]
  | _ ->
    List.iter (fun op -> match op with
        | A.In | A.NotIn -> error loc "`in` in a comparison chain is not supported yet"
        | _ -> ()) ops;
    let xs = List.map (fun x -> as_bound (check_expr fs x)) (a :: cs) in
    match (ops, xs) with
    | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TClass c; _ } as x); y ] when c.dataclass || find_method c "__eq__" <> None ->
      if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
      if not (eq_comparable x.ty) then error loc "== on %s is not supported yet: a field's type cannot be compared as CPython does" c.cname;
      if (generic_of c).tparams <> [] && find_method c "__eq__" = None then error loc "== on an instance of a generic dataclass is not supported yet";
      mark_compared x.ty;
      mk (Compare (op, x, y)) TBool loc
    | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ ({ ty = TEnum en; _ } as x); y ]
      when en.ekind = EPlain || equal_ty x.ty y.ty ->
      if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
      (* members are singletons: identity is equality *)
      mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
    | _ ->
      List.iter (fun op -> match op with
          | A.Is | A.IsNot -> error loc "`is` is only supported as `is None` / `is not None`"
          | _ -> ()) ops;
      let xs = List.map enum_as_value xs in
      (* values of one constrained type parameter: comparable as each of its types *)
      (match xs with
       | { ty = TVar n; _ } :: _ when List.for_all (fun (x : expr) -> x.ty = TVar n) xs ->
         (match bound_of n with
          | Some (TConstraints cs) ->
            List.iter (fun c ->
                match c with
                | TInt | TFloat | TStr -> ()
                | TBool when List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops -> ()
                | c -> error loc "comparing values of %s, which may be %s, is not supported yet" n (ty_name c)) cs
          | _ -> error loc "comparing values of the type parameter %s is not supported (give it constraints: def f[T: (int, str)])" n)
       | _ -> ());
      let tvar_ok = (match xs with { ty = TVar _; _ } :: _ -> List.for_all (fun (x : expr) -> x.ty = (List.hd xs).ty) xs | _ -> false) in
      let numeric = List.for_all (fun (x : expr) -> x.ty = TInt || x.ty = TFloat) xs in
      let any_float = List.exists (fun (x : expr) -> x.ty = TFloat) xs in
      let xs =
        if tvar_ok then xs
        else if numeric then (ignore any_float; xs)
        else if List.for_all (fun (x : expr) -> x.ty = TBool) xs
             && List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops then xs
        else if List.for_all (fun (x : expr) -> x.ty = TStr) xs then xs   (* code-point order *)
        else error loc "comparing %s is not supported yet"
            (String.concat " and " (List.sort_uniq compare (List.map (fun (x : expr) -> ty_name x.ty) xs)))
      in
      (match (xs, ops) with
       | [ x; y ], [ op ] -> mk (Compare (op, x, y)) TBool loc
       | _ -> mk (Chain (xs, ops)) TBool loc)

(* Arguments to parameters: positional, then keywords, then defaults. *)
and bind_args fs loc (params : param list) (args : A.expr list) (kws : A.keyword list) =
  let n = List.length params in
  if List.length args > n then error loc "too many arguments (%d given, %d expected)" (List.length args) n;
  let slots = Array.make n None in
  let order = ref [] in
  List.iteri (fun i (a : A.expr) ->
      let p = List.nth params i in
      let x = expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a) in
      slots.(i) <- Some x;
      order := i :: !order) args;
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some name -> (
        let rec find i = function
          | [] -> error k.kloc "unexpected keyword argument %s" name
          | p :: rest -> if p.pname = name then i else find (i + 1) rest
        in
        let i = find 0 params in
        if slots.(i) <> None then error k.kloc "argument %s given twice" name;
        let p = List.nth params i in
        let x = expect_ty k.value.loc ~target:p.pty (check_expr fs ~expected:p.pty k.value) in
        slots.(i) <- Some x;
        order := i :: !order)) kws;
  let exprs =
    List.mapi (fun i p ->
        match slots.(i) with
        | Some x -> x
        | None -> (
          match p.pdefault with
          | Some d -> order := i :: !order; d
          | None -> error loc "missing argument %s" p.pname)) params
  in
  (exprs, List.rev !order)

and simple_args fs loc name (args : A.expr list) (kws : A.keyword list) k =
  if kws <> [] then error loc "%s takes no keyword arguments" name;
  if List.length args <> k then error loc "%s takes %d argument(s)" name k;
  let xs = List.map (fun a -> as_bound (check_expr fs a)) args in
  (* an IntEnum or StrEnum member as an int or a str where these builtins take one *)
  if List.mem name [ "len"; "int"; "float"; "abs"; "bool"; "ord"; "chr" ] then List.map enum_as_value xs else xs

and call_builtin b ty loc args = mk (Call (Builtin b, args, List.init (List.length args) Fun.id)) ty loc

and check_call fs ?expected loc (f : A.expr) args kws : expr =
  match f.desc with
  | A.Name n when (match lookup_local fs n with Some v -> local_func fs v <> None | None -> false) ->
    (* a nested function with default values, by its name: its parameters are known *)
    let v = Option.get (lookup_local fs n) in
    let params = Option.get (local_func fs v) in
    let xs, order = bind_args fs loc params args kws in
    (* the arguments given are evaluated in parameter order; defaults are constants *)
    let given = List.filter (fun i -> match (List.nth params i).pdefault with Some d -> List.nth xs i != d | None -> true) order in
    if given <> List.sort compare given then
      error loc "keyword arguments out of the parameters' order in a call of a nested function are not supported yet";
    mk (CallValue (local_expr fs v f.loc, xs)) (match v.vty with TFunc (_, r) -> r | _ -> assert false) loc
  | A.Subscript ({ desc = A.Name n; _ }, _)
    when lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GClass c) -> c.tparams <> [] | _ -> false) -> (
    (* Box[int](x): the instance named *)
    match ann_ty fs.menv f with
    | TClass i -> construct fs loc i args kws
    | _ -> assert false)
  | A.Name n when (match lookup_local fs n with Some { vty = TFunc _; _ } -> true | _ -> false) ->
    call_value fs loc (check_expr fs f) args kws
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                  && Hashtbl.find_opt fs.menv.globals n = Some (GTyping n)
                  && (fixed_of_name n <> None || wrap_of_name n <> None) -> (
    let x = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
    match (fixed_of_name n, wrap_of_name n) with
    | Some k, _ when fixed_is_float k ->
      let x = match x.ty with
        | TFloat -> x
        | TInt -> to_float x
        | t -> error loc "%s() of a %s is not supported" n (ty_name t) in
      (* a literal beyond float's range: CPython would raise OverflowError *)
      (match x.e with
       | Float (v, _) | Neg { e = Float (v, _); _ } when k = F32 ->
         let r = Int32.float_of_bits (Int32.bits_of_float v) in
         if Float.abs r = Float.infinity && Float.abs v <> Float.infinity then
           error loc "%s does not fit in f32" (Printf.sprintf "%g" v)
       | _ -> ());
      call_builtin (StoreFixed k) (TFixed k) loc [ x ]
    | Some k, _ ->
      if x.ty <> TInt then error loc "%s() of a %s is not supported" n (ty_name x.ty);
      (* a constant is checked here: CPython would raise OverflowError *)
      (match const_value x with
       | Some v ->
         let lo, hi = fixed_range k in
         if Int64.compare v lo < 0 || Int64.compare v hi > 0 then error loc "%Ld does not fit in %s" v n
       | None -> ());
      call_builtin (StoreFixed k) (TFixed k) loc [ x ]
    | None, Some k ->
      if x.ty <> TInt then error loc "%s() of a %s is not supported" n (ty_name x.ty);
      call_builtin (WrapFixed k) (TFixed k) loc [ x ]
    | None, None -> assert false)
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)
                  && not (Hashtbl.mem fs.menv.globals n) -> (
    match n with
    | "print" ->
      let stderr = ref false in
      List.iter (fun (k : A.keyword) ->
          match (k.arg, k.value.desc) with
          | Some "file", A.Attribute ({ desc = A.Name "sys"; _ }, "stderr") -> stderr := true
          | Some a, _ -> error k.kloc "print(%s=...) is not supported yet" a
          | None, _ -> error k.kloc "** arguments are not supported") kws;
      let xs = List.map (fun a -> let x = as_bound (check_expr fs a) in printable_check a.A.loc x.ty; via_str x) args in
      call_builtin (Print !stderr) TNone loc xs
    | "next" -> (
      if kws <> [] then error loc "next() takes no keyword arguments";
      let g, d = match args with
        | [ g ] -> (g, None)
        | [ g; d ] -> (g, Some d)
        | _ -> error loc "next() takes a generator and maybe a default" in
      let g' = check_expr fs g in
      let y = match g'.ty with
        | TIter y | TGen (y, _, _) -> y
        | t -> error g.loc "next() of a %s is not supported (only of a generator)" (ty_name t) in
      match d with
      | None -> call_builtin (GenOp "next") y loc [ g' ]
      | Some d ->
        let d' = check_expr fs ~expected:y d in
        let r = if equal_ty d'.ty y then y
          else if d'.ty = TNone && is_reference y then TOptional y
          else error d.loc "a default of type %s for a generator of %s is not supported yet (give one of type %s)" (ty_name d'.ty) (ty_name y) (ty_name y) in
        call_builtin (GenOp "next_or") r loc [ g'; d' ])
    | "len" when (match args with [ a ] -> enum_named fs a <> None | _ -> false) && kws = [] ->
      let en = Option.get (enum_named fs (List.hd args)) in
      mk (Int (Int64.of_int (List.length (canonical_members en)))) TInt loc
    | "len" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TList _ | TStr | TDict _ | TSet _; _ } as x) ] -> call_builtin Len TInt loc [ x ]
      | [ x ] -> error loc "len() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "int" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TStr; _ } as x) ] -> call_builtin ParseInt TInt loc [ x ]
      | [ ({ ty = TFloat; _ } as x) ] -> call_builtin FloatToInt TInt loc [ x ]
      | [ ({ ty = TInt; _ } as x) ] -> x
      | [ x ] -> error loc "int() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "float" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TInt; _ } as x) ] -> mk (ToFloat x) TFloat loc
      | [ ({ ty = TFloat; _ } as x) ] -> x
      | [ ({ ty = TStr; _ } as x) ] -> call_builtin ParseFloat TFloat loc [ x ]
      | [ x ] -> error loc "float() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "abs" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TFloat; _ } as x) ] -> call_builtin Abs TFloat loc [ x ]
      | [ ({ ty = TInt; _ } as x) ] -> call_builtin (RuntimeFn ("snakehead::abs_int", true, None)) TInt loc [ x ]
      | [ x ] -> error loc "abs() of %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "range" -> error loc "range() is supported only in a for loop"
    | "super" -> error loc "super() is supported only as super().__init__() in __init__"
    | "str" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TStr; _ } as x) ] -> x
      | [ ({ ty = TEnum { estr = Some _; _ }; _ } as x) ] -> via_str x
      | [ ({ ty = TInt | TFloat | TBool | TEnum _; _ } as x) ] -> call_builtin StrOf TStr loc [ x ]
      | [ ({ ty = TUnion _; _ } as x) ] -> printable_check loc x.ty; call_builtin StrOf TStr loc [ x ]
      | [ ({ ty = TClass c; _ } as x) ] when find_method c "__str__" <> None -> via_str x
      | [ ({ ty = TClass _ | TTuple _ | TList _ | TDict _; _ } as x) ] -> printable_check loc x.ty; call_builtin ReprOf TStr loc [ x ]
      | [ { ty = TNone; _ } ] -> mk (Str "None") TStr loc
      | [ x ] -> error loc "str() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "repr" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TStr | TEnum _; _ } as x) ] -> call_builtin ReprOf TStr loc [ x ]
      | [ ({ ty = TUnion _; _ } as x) ] -> printable_check loc x.ty; call_builtin ReprOf TStr loc [ x ]
      | [ ({ ty = TClass _ | TTuple _ | TList _ | TDict _; _ } as x) ] -> printable_check loc x.ty; call_builtin ReprOf TStr loc [ x ]
      | [ ({ ty = TInt | TFloat | TBool; _ } as x) ] -> call_builtin StrOf TStr loc [ x ]
      | [ { ty = TNone; _ } ] -> mk (Str "None") TStr loc
      | [ x ] -> error loc "repr() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "bool" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TBool; _ } as x) ] -> x
      | [ ({ ty = TEnum en; _ } as x) ] when is_flag en ->
        mk (Compare (A.NotEq, call_builtin EnumValue TInt loc [ x ], mk (Int 0L) TInt loc)) TBool loc
      | [ ({ ty = TInt | TFloat | TStr | TList _ | TDict _ | TSet _ | TOptional _; _ } as x) ] -> mk (Truth x) TBool loc
      | [ x ] -> error loc "bool() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | "ord" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TStr; _ } as x) ] -> call_builtin Ord TInt loc [ x ]
      | _ -> error loc "ord() takes a str")
    | "chr" -> (
      match simple_args fs loc n args kws 1 with
      | [ ({ ty = TInt; _ } as x) ] -> call_builtin Chr TStr loc [ x ]
      | _ -> error loc "chr() takes an int")
    | "sorted" -> (
      match simple_args fs loc n (List.map genexp_as_list args) [] 1 with
      | [ { ty = TSet (TEnum en); _ } ] -> error loc "sorting %s members is not supported: an Enum has no order" en.ename
      | [ ({ ty = TSet t; _ } as x) ] ->
        if kws <> [] then error loc "sorted() of a set takes no keyword arguments yet";
        call_builtin Sorted (TList t) loc [ x ]
      | [ ({ ty = TList t; _ } as x) ] when List.exists (fun (k : A.keyword) -> k.arg = Some "key") kws ->
        let key, reverse, order = sort_kws fs loc t kws in
        mk (Call (Builtin (RuntimeFn ("snakehead::sorted_by", true, Some "allocates a list")), [ x; Option.get key; reverse ], 0 :: order))
          (TList t) loc
      | [ ({ ty = TList t; _ } as x) ] when sortable t ->
        call_builtin (RuntimeFn ("snakehead::sorted", t = TFloat, Some "allocates a list")) (TList t) loc [ x; sort_reverse fs loc kws ]
      | [ x ] -> error loc "sorted() of a %s is not supported yet" (ty_name x.ty)
      | _ -> assert false)
    | ("min" | "max") as which when kws <> [] -> min_max_kws fs loc which args kws
    | ("min" | "max") as which -> (
      let xs = List.map (check_expr fs) (match args with [ a ] -> [ genexp_as_list a ] | _ -> args) in
      match xs with
      | [ ({ ty = TList t; _ } as x) ] when sortable t ->
        call_builtin (RuntimeFn ("snakehead::list_" ^ which, true, None)) t loc [ x ]
      | [ x ] -> error loc "%s() of a %s is not supported yet" which (ty_name x.ty)
      | [] -> error loc "%s() needs arguments" which
      | first :: _ ->
        (* CPython keeps the argument itself: mixed int and float would give either type *)
        if not (List.mem first.ty [ TInt; TFloat; TStr ]) then error loc "%s() of %s values is not supported yet" which (ty_name first.ty);
        List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                      error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name first.ty) (ty_name x.ty)) xs;
        let f = RuntimeFn ("snakehead::" ^ which ^ "_of<" ^ (match first.ty with TInt -> "snakehead::Int" | TFloat -> "double" | _ -> "snakehead::str") ^ ">", false, None) in
        List.fold_left (fun acc x -> call_builtin f first.ty loc [ acc; x ]) first (List.tl xs))
    | "sum" -> (
      let args = match (args, kws) with
        | [ a ], [ { arg = Some "start"; value; _ } ] -> [ a; value ]
        | _, [] -> args
        | _ -> error loc "sum() takes only start=... as a keyword" in
      match List.map (check_expr fs) (match args with a :: rest -> genexp_as_list a :: rest | [] -> []) with
      | [ ({ ty = TList TInt; _ } as x) ] -> call_builtin (RuntimeFn ("snakehead::list_sum", true, None)) TInt loc [ x ]
      | [ ({ ty = TList TInt; _ } as x); ({ ty = TInt; _ } as s) ] -> call_builtin (RuntimeFn ("snakehead::list_sum", true, None)) TInt loc [ x; s ]
      | [ ({ ty = TList TFloat; _ } as x) ] ->
        (* an empty list gives the int 0 in CPython: a fault (sum(xs, 0.0) has none) *)
        call_builtin (RuntimeFn ("snakehead::list_fsum", true, None)) TFloat loc [ x ]
      | [ ({ ty = TList TFloat; _ } as x); ({ ty = TInt; _ } as s) ] ->
        call_builtin (RuntimeFn ("snakehead::list_fsum_from", true, None)) TFloat loc [ x; s ]
      | [ ({ ty = TList TFloat; _ } as x); ({ ty = TFloat; _ } as s) ] ->
        call_builtin (RuntimeFn ("snakehead::list_fsum", false, None)) TFloat loc [ x; s ]
      | [ x ] | [ x; _ ] -> error loc "sum() of a %s is not supported yet (of a list of ints or floats it is)" (ty_name x.ty)
      | _ -> error loc "sum() takes one or two arguments")
    | "isinstance" -> (
      match (args, kws) with
      | [ a; { desc = A.Tuple types; loc = tloc } ], [] ->
        (* isinstance(x, (A, B)): one test per type, on x read once each *)
        let x = check_expr fs a in
        (match x.e with
         | Local _ | Field ({ e = Local _ | Self; _ }, _, _) -> ()
         | _ -> error a.loc "isinstance() with a tuple of types is supported on a local or a field yet");
        if types = [] then error tloc "isinstance() with an empty tuple is not supported";
        let tests = List.map (fun t -> check_expr fs (A.mk (A.Call (A.mk (A.Name "isinstance") loc, [ a; t ], [])) loc)) types in
        mk (Or tests) TBool loc
      | [ a; t ], [] ->
        let x = check_expr fs a in
        let same_class = match (x.ty, t.A.desc) with
          | TClass c, A.Name n -> (
            match Hashtbl.find_opt fs.menv.globals n with
            | Some (GClass d) -> lookup_local fs n = None && subclass c d
            | _ -> false)
          | _ -> false in
        (* `isinstance(other, P)` where other is a P (__eq__'s `other: object`): true *)
        if same_class then mk (Bool true) TBool loc else
        let ts = match x.ty with
          | TUnion ts -> ts
          | ty -> error a.loc "isinstance() is supported only on a union yet (this is %s)" (ty_name ty) in
        let matches (m : ty) =
          match (t.A.desc, m) with
          | A.Name "int", TInt | A.Name "float", TFloat | A.Name "bool", TBool | A.Name "str", TStr
          | A.Name "list", TList _ | A.Name "dict", TDict _ | A.Name "set", TSet _ | A.Name "tuple", TTuple _ -> true
          | A.Name n, TClass c ->
            lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GClass d) -> d == c | _ -> false)
          | A.Name n, TEnum en ->
            lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GEnum e') -> e' == en | _ -> false)
          | _ -> false in
        let rec find i = function [] -> None | m :: rest -> if matches m then Some i else find (i + 1) rest in
        (match find 0 ts with
         | Some k -> mk (IsInstance (x, k)) TBool loc
         | None -> error t.A.loc "isinstance() with a type that is not a member of %s" (ty_name x.ty))
      | _ -> error loc "isinstance() takes a value and a type")
    | "any" | "all" -> any_all fs loc n args kws
    | "list" when kws = [] && (match args with [ { desc = A.GeneratorExp _; _ } ] -> true | _ -> false) ->
      check_expr fs (genexp_as_list (List.hd args))
    | "set" when kws = [] && (match args with [ { desc = A.GeneratorExp _; _ } ] -> true | _ -> false) -> (
      match (List.hd args).desc with
      | A.GeneratorExp (x, gens) -> comp_of fs loc `Set [ x ] gens
      | _ -> assert false)
    | "list" when kws = [] && List.length args = 1 -> (
      match check_expr fs (List.hd args) with
      | { ty = TList _; _ } as x -> mk (Call (Builtin (BMethod ("copy", false, false)), [ x ], [ 0 ])) x.ty loc
      | x -> error loc "list() of a %s is not supported yet" (ty_name x.ty))
    | "type" | "getattr" | "setattr" | "eval" | "exec"
    | "list" | "dict" | "set" | "tuple" | "enumerate" | "zip" ->
      error loc "%s() is not supported yet" n
    | _ ->
      (* a nested function calling itself: its name is assigned only after it is made *)
      let rec outer_names s = match s.outer with Some o -> Hashtbl.mem o.local_names n || outer_names o | None -> false in
      if outer_names fs then error loc "%s cannot call itself yet: a closure reads only variables assigned before it is made" n
      else error loc "unknown function %s" n)
  | A.Name n when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GEnum en) -> (
      match simple_args fs loc n args kws 1 with
      | [ x ] -> call_builtin (EnumOf en) (TEnum en) loc [ expect_ty x.loc ~target:(enum_value_ty en) (enum_as_value x) ]
      | _ -> assert false)
    | Some (GFunc fn) when fn.fast.type_params <> [] -> generic_call fs loc fn args kws
    | Some (GFunc fn) ->
      let xs, order = bind_args fs loc fn.fsig.params args kws in
      mk (Call (Func fn, xs, order)) fn.fsig.ret loc
    | Some (GClass c) when c.tparams <> [] -> (
      ensure_fields fs.menv c ~reader:fs;
      match expected with
      | Some (TClass i) when generic_of i == c -> construct fs loc i args kws   (* b: Box[float] = Box(1.5) *)
      | _ ->
        (* the type arguments from the constructor's arguments, as a generic function's *)
        let tys, xs, order, _ = infer_generic fs loc c.cname c.tparams (ctor_params c) TNone args kws in
        let i = instantiate c tys in
        mk (Call (Ctor i, xs, order)) (TClass i) loc)
    | Some (GClass c) ->
      if c.cbuiltin then error loc "creating a built-in exception is not supported yet: define a subclass";
      construct fs loc c args kws
    | _ -> error loc "%s is not callable" n)
  | A.Attribute (base, attr) -> (
    match base.desc with
    | A.Name m when lookup_local fs m = None && not (Hashtbl.mem fs.local_names m)
                    && (match Hashtbl.find_opt fs.menv.globals m with Some (GModule _) -> true | _ -> false) -> (
      match (Hashtbl.find fs.menv.globals m, attr) with
      | GModule MMath, _ when math_fn attr <> None ->
        let xs = List.map to_float (simple_args fs loc attr args kws 1) in
        List.iter (fun (x : expr) -> if x.ty <> TFloat then error loc "math.%s takes a number" attr) xs;
        call_builtin (Option.get (math_fn attr)) TFloat loc xs
      | GModule MRandom, "random" -> call_builtin RandomRandom TFloat loc (simple_args fs loc attr args kws 0)
      | GModule MRandom, "seed" -> (
        match simple_args fs loc attr args kws 1 with
        | [ ({ ty = TInt; _ } as x) ] -> call_builtin RandomSeed TNone loc [ x ]
        | _ -> error loc "random.seed() takes an int")
      | GModule MTime, "perf_counter" -> call_builtin PerfCounter TFloat loc (simple_args fs loc attr args kws 0)
      | _ -> error loc "%s.%s() is not supported" m attr)
    | A.Call ({ desc = A.Name "super"; _ }, [], []) ->
      error loc "super().%s() is supported only as a statement super().__init__() in __init__" attr
    | A.Name m when lookup_local fs m = None && not (Hashtbl.mem fs.local_names m)
                    && (match Hashtbl.find_opt fs.menv.globals m with Some (GEnum en) -> List.mem attr en.estatics | _ -> false) ->
      (* an Enum's static or class method: a function of its own *)
      let en = match Hashtbl.find fs.menv.globals m with GEnum en -> en | _ -> assert false in
      let fn = List.assoc attr en.emethods in
      let xs, order = bind_args fs loc fn.fsig.params args kws in
      mk (Call (Func fn, xs, order)) fn.fsig.ret loc
    | A.Constant (A.Str tmpl) when attr = "format" -> str_format fs loc tmpl args kws
    | _ -> method_call fs loc f (check_expr fs base) attr args kws)
  | _ -> (
    let c = check_expr fs f in
    match c.ty with
    | TFunc _ -> call_value fs loc c args kws
    | _ -> error loc "this call is not supported")

(* A call of method [attr] of [b] (checked; [f] is the call's function, b.attr). *)
and method_call fs loc (f : A.expr) (b : expr) attr args kws =
  let b = as_bound b in
  (* an IntEnum or StrEnum member has its value's methods too *)
  let b = match b.ty with
    | TEnum en when not (List.mem_assoc attr en.emethods) -> enum_as_value b
    | _ -> b in
  match b.ty with
  | TEnum en when List.mem attr en.estatics ->
    (* a static method through a member: the member is not passed *)
    (match b.e with
     | Local _ | EnumMember _ -> ()
     | _ -> error loc "call %s.%s() on the Enum itself here" en.ename attr);
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc fn.fsig.params args kws in
    mk (Call (Func fn, xs, order)) fn.fsig.ret loc
  | TEnum en when List.mem attr en.eprops -> error loc "%s is a property: read it without calling it" attr
  | TEnum en when List.mem_assoc attr en.emethods ->
    let fn = List.assoc attr en.emethods in
    let xs, order = bind_args fs loc (List.tl fn.fsig.params) args kws in
    mk (Call (Func fn, b :: xs, 0 :: List.map (fun i -> i + 1) order)) fn.fsig.ret loc
  | TClass c -> (
    match find_method c attr with
    | Some m ->
      if String.length attr > 4 && String.sub attr 0 2 = "__" then
        error loc "calling %s directly is not supported" attr;
      (* a generic class's method on an instance: in its type arguments *)
      let params = List.map (fun p -> { p with pty = member_ty c p.pty }) m.msig.params in
      let mret = member_ty c m.msig.ret in
      if m.mast.type_params <> [] then begin
        (* a generic method: its type arguments inferred as a generic function's *)
        let tys, xs, order, ret = infer_generic fs loc attr m.mast.type_params params mret args kws in
        mk (Call (GenericMethod (m, tys), b :: xs, 0 :: List.map (fun i -> i + 1) order)) ret loc
      end else
      let xs, order = bind_args fs loc params args kws in
      mk (Call (Method m, b :: xs, 0 :: List.map (fun i -> i + 1) order)) mret loc
    | None -> (
      match find_field c attr with
      | Some { fty = TFunc _; _ } -> call_value fs loc (field_access fs f.loc b attr) args kws   (* a field holding a function *)
      | _ -> error loc "%s has no method %s" c.cname attr))
  | TList t when attr = "append" -> (
    match simple_args fs loc attr [] kws 0, args with
    | _, [ a ] ->
      let x = expect_ty a.loc ~target:t (check_expr fs ~expected:t a) in
      mk (Call (Builtin Append, [ b; x ], [ 0; 1 ])) TNone loc
    | _ -> error loc "append() takes one argument")
  | TList t when attr = "sort" && List.exists (fun (k : A.keyword) -> k.arg = Some "key") kws ->
    if args <> [] then error loc "sort() takes no positional arguments";
    let key, reverse, order = sort_kws fs loc t kws in
    mk (Call (Builtin (BMethod ("sort_by", true, true)), [ b; Option.get key; reverse ], 0 :: order)) TNone loc
  | TList t when attr = "sort" ->
    if args <> [] then error loc "sort() takes no positional arguments";
    if not (sortable t) then error loc "sorting a list[%s] is not supported" (ty_name t);
    let reverse = sort_reverse fs loc kws in
    mk (Call (Builtin (BMethod ("sort", true, t = TFloat)), [ b; reverse ], [ 0; 1 ])) TNone loc
  | TStr when (attr = "startswith" || attr = "endswith") && kws = []
              && (match args with [ { desc = A.Tuple _; _ } ] -> true | _ -> false) ->
    (* s.startswith((a, b)): any of them *)
    let tup = check_expr fs (List.hd args) in
    (match tup.ty with
     | TTuple ts when List.for_all (fun t -> t = TStr) ts -> ()
     | t -> error tup.loc "%s() of a %s is not supported (a tuple of strs is)" attr (ty_name t));
    mk (Call (Builtin (BMethod (attr ^ "_any", false, false)), [ b; tup ], [ 0; 1 ])) TBool loc
  | TStr when (attr = "split" || attr = "rsplit")
              && (match str_kw_args loc attr args kws with
                  | { A.desc = A.Constant A.None_; _ } :: _ | [] -> kws <> [] || args <> []
                  | _ -> false) -> (
    (* split(None, n), split(maxsplit=n): on whitespace, at most n times *)
    let args = str_kw_args loc attr args kws in
    let maxsplit = match args with
      | [ _; n ] -> expect_ty n.loc ~target:TInt (check_expr fs n)
      | [ _ ] | [] -> mk (Int (-1L)) TInt loc
      | _ -> error loc "%s() takes at most two arguments" attr in
    mk (Call (Builtin (BMethod ("split_whitespace", false, false)), [ b; maxsplit; mk (Bool (attr = "rsplit")) TBool loc ], [ 0; 1; 2 ]))
      (TList TStr) loc)
  | (TDict _ | TSet _ | TStr | TList _) as t -> (
    let args = if t = TStr && kws <> [] then str_kw_args loc attr args kws else args in
    let kws = if t = TStr then [] else kws in
    let xs = if t = TStr && attr = "join" then List.map genexp_as_list args else args in
    if kws <> [] then error loc "%s.%s() takes no keyword arguments here" (ty_name t) attr;
    match container_method t attr (List.length xs) with
    | None -> error loc "%s.%s() with %d argument(s) is not supported yet" (ty_name t) attr (List.length xs)
    | Some (ptys, ret, _, faults) when (match t with TList e -> has_dataclass e | _ -> false) && List.mem attr [ "remove"; "index"; "count" ] ->
      (* elements compared by __eq__, as CPython does *)
      let e = match t with TList e -> e | _ -> assert false in
      if not (eq_comparable e) then error loc "%s.%s() is not supported yet: an element's field cannot be compared as CPython does" (ty_name t) attr;
      mark_compared e;
      let xs' = List.map2 (fun (a : A.expr) pt -> let x = check_expr fs ~expected:pt a in expect_ty a.loc ~target:pt x) xs ptys in
      let why = None in
      mk (Call (Builtin (RuntimeFn ("snakehead::py_" ^ attr, faults, why)), b :: xs', List.init (List.length xs' + 1) Fun.id)) ret loc
    | Some (ptys, ret, writes, faults) ->
      let xs' = List.map2 (fun (a : A.expr) pt -> let x = check_expr fs ~expected:pt a in expect_ty a.loc ~target:pt x) xs ptys in
      mk (Call (Builtin (BMethod (attr, writes, faults)), b :: xs', List.init (List.length xs' + 1) Fun.id)) ret loc)
  | (TIter y | TGen (y, _, _)) as t -> (
    if kws <> [] then error loc "%s() takes no keyword arguments" attr;
    match (attr, args, t) with
    | ("throw" | "close"), _, TIter _ ->
      error loc "an Iterator has no %s(): annotate the generator Generator[Y, S, R]" attr
    | "close", [], _ -> call_builtin (GenOp "close") TNone loc [ b ]
    | "send", [ a ], TGen (_, s, _) ->
      let x = expect_ty a.loc ~target:s (check_expr fs ~expected:s a) in
      call_builtin (GenOp "send") y loc [ b; x ]
    | "send", [ _ ], _ -> error loc "send() needs the generator's send type: annotate it Generator[Y, S, R]"
    | "throw", [ a ], _ ->
      let x = match a.desc with
        | A.Name n when (match Hashtbl.find_opt fs.menv.globals n with Some (GClass _) -> lookup_local fs n = None | _ -> false) ->
          check_expr fs { a with desc = A.Call (a, [], []) }   (* g.throw(Stop): an instance of it *)
        | _ -> check_expr fs a in
      (match x.ty with
       | TClass c when subclass c (base_exception fs.menv) -> ()
       | t -> error a.loc "throw() takes an exception, not a %s" (ty_name t));
      call_builtin (GenOp "throw") y loc [ b; x ]
    | _ -> error loc "%s.%s() with %d argument(s) is not supported" (ty_name t) attr (List.length args))
  | TOptional _ -> error loc "this value may be None: test `is not None` first"
  | t -> error loc "%s has no method %s" (ty_name t) attr

(* A call of a generic function: its type parameters are inferred from the arguments, in
   order, so that a lambda argument knows its parameter types from earlier arguments. *)
and generic_call fs loc (fn : func) (args : A.expr list) kws =
  let tys, xs, order, ret = infer_generic fs loc fn.name fn.fast.type_params fn.fsig.params fn.fsig.ret args kws in
  mk (Call (Generic (fn, tys), xs, order)) ret loc

(* The type arguments of a call of a generic function or method ([tps], its parameters and
   result): inferred from the arguments in source order, so that a lambda argument knows its
   parameter types from earlier arguments; then the arguments in parameter order (defaults
   filled in), their evaluation order and the result's type. *)
and infer_generic fs loc name (tps : A.type_param list) (params : param list) (fret : ty) (args : A.expr list) kws =
  let n = List.length params in
  if List.length args > n then error loc "%s takes %d argument(s), not %d" name n (List.length args);
  (* each argument with its parameter, in source order *)
  let given = List.mapi (fun i a -> (i, a)) args @ List.map (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some kn -> (
        match List.find_index (fun p -> p.pname = kn) params with
        | Some i -> (i, k.value)
        | None -> error k.kloc "unexpected keyword argument %s" kn)) kws in
  List.iteri (fun j (i, (a : A.expr)) ->
      if List.exists (fun (i', _) -> i' = i) (List.filteri (fun j' _ -> j' < j) given) then
        error a.loc "argument %s given twice" (List.nth params i).pname) given;
  incr generic_counter;
  (* fresh names, which cannot meet the caller's own type parameters *)
  let names = List.map (fun (t : A.type_param) -> t.tname) tps in
  let fresh = List.map (fun n -> (n, n ^ "'" ^ string_of_int !generic_counter)) names in
  let rec rename = function
    | TVar n -> TVar (match List.assoc_opt n fresh with Some m -> m | None -> n)
    | t -> map_ty rename t in
  let bound : (string * ty) list ref = ref [] in
  let rec subst = function
    | TVar n as t when List.exists (fun (_, m) -> m = n) fresh -> (match List.assoc_opt n !bound with Some b -> b | None -> t)
    | t -> map_ty subst t in
  let open_ t = List.exists (fun (_, m) -> mentions_var m t) fresh in
  let rec unify (a : A.expr) (p : ty) (t : ty) =
    match (p, t) with
    | TVar n, _ when List.exists (fun (_, m) -> m = n) fresh -> (
      match List.assoc_opt n !bound with
      | None -> if t = TNone then error a.loc "None cannot tell the type of %s" (ty_name p); bound := (n, t) :: !bound
      | Some b -> if not (equal_ty b t) then error a.loc "expected %s, got %s" (ty_name b) (ty_name t))
    | (TList p, TList t | TSet p, TSet t | TOptional p, TOptional t | TIter p, TIter t) -> unify a p t
    | TDict (p, q), TDict (t, u) -> unify a p t; unify a q u
    | TTuple ps, TTuple ts when List.length ps = List.length ts -> List.iter2 (unify a) ps ts
    | TFunc (ps, r), TFunc (ts, s) when List.length ps = List.length ts -> List.iter2 (unify a) ps ts; unify a r s
    | TClass { origin = Some g; targs = ps; _ }, TClass ({ targs = ts; _ } as j)
      when generic_of j == g && List.length ps = List.length ts -> List.iter2 (unify a) ps ts
    | TClass { origin = Some g; targs = ps; _ }, TClass j when j == g ->
      (* the generic class itself (in its own methods): its own type parameters *)
      List.iter2 (unify a) ps (List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams)
    | _ -> if not (open_ p) && not (assignable ~target:p t) then error a.loc "expected %s, got %s" (ty_name p) (ty_name t)
             else if open_ p then error a.loc "expected %s, got %s" (ty_name (subst p)) (ty_name t) in
  let checked = List.map (fun (i, (a : A.expr)) ->
      let p = List.nth params i in
      let pt = subst (rename p.pty) in
      (* an open type guides only a lambda (its parameter types); other values give theirs *)
      let x = match a.desc with
        | A.Lambda _ -> check_expr fs ~expected:pt a
        | _ -> if open_ pt then check_expr fs a else check_expr fs ~expected:pt a in
      if open_ pt then unify a pt x.ty;
      (i, (a, x))) given in
  let tys = List.map (fun (_, m) ->
      match List.assoc_opt m !bound with
      | Some t -> t
      | None -> error loc "the type of %s could not be inferred from the arguments" (List.assoc m (List.map (fun (a, b) -> (b, a)) fresh))) fresh in
  (* bounds and constraints: what a call binds a type parameter to must meet them *)
  let bounds = type_param_bounds fs.menv tps in
  List.iter2 (fun (orig, _) t ->
      match List.assoc_opt orig bounds with
      | Some b when not (satisfies t b) ->
        error loc "%s would be %s, which does not meet its %s" orig (ty_name t)
          (match b with
           | TBound b -> "bound " ^ ty_name b
           | TConstraints cs -> "constraints (" ^ String.concat ", " (List.map ty_name cs) ^ ")")
      | _ -> ()) fresh tys;
  let slots = Array.make n None in
  List.iter (fun (i, ((a : A.expr), (x : expr))) ->
      slots.(i) <- Some (expect_ty a.loc ~target:(subst (rename (List.nth params i).pty)) x)) checked;
  let order = ref (List.rev_map fst checked) in
  let xs = List.mapi (fun i p ->
      match slots.(i) with
      | Some x -> x
      | None -> (
        match p.pdefault with
        | Some d -> order := i :: !order; d
        | None -> error loc "missing argument %s" p.pname)) params in
  let ret = subst (rename fret) in
  (* a type parameter used as a dict key or set element must be hashable where it is called *)
  let rec keys t =
    (match t with
     | TDict (k, _) | TSet k -> if not (hashable k) then error loc "dict keys and set elements must be int, float, str, bool, an Enum or a tuple of them yet (here %s)" (ty_name k)
     | _ -> ());
    ignore (map_ty (fun u -> keys u; u) t) in
  List.iter (fun (p : param) -> keys (subst (rename p.pty))) params;
  (tys, xs, List.rev !order, ret)

(* A generic function as a value of the function type Callable[pts, r]: its type parameters
   from the parameter types. *)
and generic_ref fs loc (fn : func) pts r =
  if fn.generator <> None then error loc "a generator as a value is not supported";
  if List.length pts <> List.length fn.fsig.params then
    error loc "%s takes %d argument(s), where a function of %d is expected" fn.name (List.length fn.fsig.params) (List.length pts);
  let names = List.map (fun (t : A.type_param) -> t.tname) fn.fast.type_params in
  let bound = Hashtbl.create 4 in
  let mismatch () =
    error loc "%s, a %s, is not a %s" fn.name
      (ty_name (TFunc (List.map (fun p -> p.pty) fn.fsig.params, fn.fsig.ret))) (ty_name (TFunc (pts, r))) in
  let rec unify p t =
    match (p, t) with
    | TVar n, _ when List.mem n names -> (
      match Hashtbl.find_opt bound n with
      | None -> Hashtbl.replace bound n t
      | Some b -> if not (equal_ty b t) then mismatch ())
    | (TList p, TList t | TSet p, TSet t | TOptional p, TOptional t | TIter p, TIter t) -> unify p t
    | TDict (p, q), TDict (t, u) -> unify p t; unify q u
    | (TTuple ps, TTuple ts | TUnion ps, TUnion ts) when List.length ps = List.length ts -> List.iter2 unify ps ts
    | TFunc (ps, r), TFunc (ts, s) when List.length ps = List.length ts -> List.iter2 unify ps ts; unify r s
    | TClass { origin = Some g; targs = ps; _ }, TClass ({ targs = ts; _ } as j)
      when generic_of j == g && List.length ps = List.length ts -> List.iter2 unify ps ts
    | _ -> if not (equal_ty p t) then mismatch () in
  List.iter2 (fun p t -> unify p.pty t) fn.fsig.params pts;
  let tys = List.map (fun n -> match Hashtbl.find_opt bound n with Some t -> t | None -> mismatch ()) names in
  let bounds = type_param_bounds fs.menv fn.fast.type_params in
  List.iter2 (fun n t ->
      match List.assoc_opt n bounds with
      | Some b when not (satisfies t b) -> error loc "%s would be %s, which does not meet its bound or constraints" n (ty_name t)
      | _ -> ()) names tys;
  let rec subst = function
    | TVar n when List.mem n names -> List.assoc n (List.combine names tys)
    | t -> map_ty subst t in
  let ret = subst fn.fsig.ret in
  if not (equal_ty ret r) then mismatch ();
  mk (GenericRef (fn, tys)) (TFunc (pts, ret)) loc

(* Whether a type a call binds a type parameter to meets its bound or constraints: a subclass
   of a class bound; exactly int, float, str or bool for those (a bool for `T: int` would be a
   C++ bool where the body computes with ints); one of the constraints. A type parameter of the
   caller meets them through its own. *)
and satisfies (t : ty) (b : tbound) =
  match t with
  | TVar n -> (
    match bound_of n with
    | Some (TBound tb) -> satisfies tb b
    | Some (TConstraints cs) -> List.for_all (fun c -> satisfies c b) cs
    | None -> false)
  | _ -> (
    match (t, b) with
    | TClass c, TBound (TClass d) -> subclass c d
    | _, TBound b -> equal_ty t b
    | _, TConstraints cs -> List.exists (equal_ty t) cs)

(* What sort() and sorted() order: elements with < as CPython orders them. *)
and sortable = function TInt | TFloat | TStr | TBool | TFixed _ -> true | _ -> false

(* reverse=True of sort() and sorted(): a constant *)
and sort_reverse fs loc (kws : A.keyword list) =
  match kws with
  | [] -> mk (Bool false) TBool loc
  | [ { arg = Some "reverse"; value = { desc = A.Constant (A.Bool b); _ }; _ } ] -> mk (Bool b) TBool loc
  | [ { arg = Some "reverse"; value; _ } ] -> expect_ty value.loc ~target:TBool (check_expr fs value)
  | _ -> error loc "sorting takes only reverse=... here"

(* One replacement field of an f-string or str.format(): the value with its conversion (!r,
   !s) and spec, written out (checked here as CPython would check it) or made when the program
   runs (checked then). *)
and format_field (loc : A.loc) (v' : expr) conv spec : fpart =
  (* !r: repr (quotes a str; the same text for numbers); !s: str, as without a conversion *)
  let v' = match v'.ty with
    | TStr | TEnum _ | TUnion _ | TClass _ | TTuple _ when conv = 114 -> printable_check loc v'.ty; call_builtin_ ReprOf TStr v'.loc [ v' ] [ 0 ]
    | _ -> v' in
  (* with a spec an IntEnum or StrEnum member formats as its value, as in CPython *)
  let v' = if spec <> `None then enum_as_value v' else v' in
  let fn () = match v'.ty with
    | TInt -> "snakehead::format_int" | TFloat -> "snakehead::format_float"
    | TStr -> "snakehead::format_str" | TBool -> "snakehead::format_bool"
    | t -> error loc "a format spec on a %s is not supported yet" (ty_name t) in
  match spec with
  | `None ->
    printable_check loc v'.ty;
    FValue (via_str v')
  | `Lit s
    when String.length s >= 3 && s.[0] = '.' && s.[String.length s - 1] = 'f'
         && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub s 1 (String.length s - 2)) ->
    if v'.ty <> TFloat && v'.ty <> TInt then error loc "the format .Nf needs a number";
    (match int_of_string_opt (String.sub s 1 (String.length s - 2)) with
     | Some n when n <= 100 -> FFixed (to_float v', n)
     | _ -> error loc "the precision of .Nf must be at most 100")
  | `Lit s ->
    (* Python's format-spec mini-language, checked here as CPython would check it *)
    let fn = fn () in
    (match format_spec_error v'.ty s with Some why -> error loc "format spec %S: %s" s why | None -> ());
    FValue (call_builtin_ (RuntimeFn (fn, false, Some "allocates a str")) TStr v'.loc [ v'; mk (Str s) TStr v'.loc ] [ 0; 1 ])
  | `Dyn parts ->
    (* the value first, then the spec's fields, as CPython evaluates them; an invalid spec is
       CPython's ValueError *)
    let fn = fn () in
    FValue (call_builtin_ (RuntimeFn (fn, true, Some "allocates a str")) TStr v'.loc [ v'; mk (Format parts) TStr v'.loc ] [ 0; 1 ])

(* The keyword arguments of a str method as positional ones (split(maxsplit=1) is
   split(None, 1)); a skipped sep of split is None. *)
and str_kw_args loc attr (args : A.expr list) (kws : A.keyword list) =
  let names = match attr with
    | "split" | "rsplit" -> [ "sep"; "maxsplit" ]
    | "splitlines" -> [ "keepends" ]
    | "expandtabs" -> [ "tabsize" ]
    | "replace" -> [ "old"; "new"; "count" ]
    | _ -> if kws = [] then [] else error loc "str.%s() takes no keyword arguments here" attr in
  if kws = [] then args
  else begin
    let slots = Array.make (List.length names) None in
    if List.length args > Array.length slots then error loc "str.%s() takes at most %d arguments" attr (Array.length slots);
    List.iteri (fun i a -> slots.(i) <- Some a) args;
    List.iter (fun (k : A.keyword) ->
        match Option.bind k.arg (fun n -> List.find_index (( = ) n) names) with
        | Some i when slots.(i) = None -> slots.(i) <- Some k.value
        | Some _ -> error k.kloc "argument given twice"
        | None -> error k.kloc "str.%s() has no keyword argument %s" attr (Option.value k.arg ~default:"**")) kws;
    let last = ref (-1) in
    Array.iteri (fun i s -> if s <> None then last := i) slots;
    List.init (!last + 1) (fun i ->
        match slots.(i) with
        | Some a -> a
        | None when i = 0 && (attr = "split" || attr = "rsplit") -> A.mk (A.Constant A.None_) loc
        | None -> error loc "str.%s(): argument %s is missing" attr (List.nth names i))
  end

(* "...".format(args): the template's fields as an f-string's, its numbered ({0}, {}) and
   named ({x}) fields taking the arguments. The arguments are evaluated first, once each, in
   order (hidden locals where they could have effects), as CPython evaluates them before
   formatting. *)
and str_format fs loc (tmpl : string) (args : A.expr list) (kws : A.keyword list) =
  let simple (x : expr) = match x.e with Local _ | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> true | _ -> false in
  let pre = ref [] in
  let bind k (x : expr) =
    if simple x then x
    else begin
      let v = new_var (Printf.sprintf "_arg%d" k) x.ty in
      v.cname_ <- Printf.sprintf "_arg%d_%d_%d" k loc.line loc.col;
      fs.all_vars <- v :: fs.all_vars;
      pre := !pre @ [ mk_stmt (Assign (v, x)) loc ];
      mk (Local v) x.ty x.loc
    end in
  let positional = List.mapi (fun k a -> bind k (unwiden (check_expr fs a))) args in
  let named = List.mapi (fun k (kw : A.keyword) ->
      match kw.arg with
      | Some n -> (n, bind (List.length args + k) (unwiden (check_expr fs kw.value)))
      | None -> error kw.kloc "** arguments are not supported") kws in
  let n = String.length tmpl in
  let auto = ref 0 and manual = ref false and numbered = ref false in
  let value name =
    if name = "" then begin
      if !manual then error loc "cannot switch from manual field specification to automatic field numbering";
      numbered := true;
      let k = !auto in
      incr auto;
      match List.nth_opt positional k with Some x -> widen x | None -> error loc "Replacement index %d out of range for positional args tuple" k
    end else if String.for_all (fun c -> c >= '0' && c <= '9') name then begin
      if !numbered then error loc "cannot switch from automatic field numbering to manual field specification";
      manual := true;
      let k = int_of_string name in
      match List.nth_opt positional k with Some x -> widen x | None -> error loc "Replacement index %d out of range for positional args tuple" k
    end else if String.contains name '.' || String.contains name '[' then
      error loc "attribute and index lookups in a format field are not supported"
    else match List.assoc_opt name named with
      | Some x -> widen x
      | None -> error loc "no keyword argument %s for the field {%s}" name name in
  (* a field from after its "{" to its "}": name, conversion, spec (with its own fields) *)
  let i = ref 0 in
  let parts = ref [] and lit = Buffer.create 16 in
  let flush () = if Buffer.length lit > 0 then (parts := FLit (Buffer.contents lit) :: !parts; Buffer.clear lit) in
  let rec field ~nested =
    let start = !i in
    while !i < n && tmpl.[!i] <> '!' && tmpl.[!i] <> ':' && tmpl.[!i] <> '}' && tmpl.[!i] <> '{' do incr i done;
    if !i >= n || tmpl.[!i] = '{' then error loc "expected '}' before end of string";
    let name = String.sub tmpl start (!i - start) in
    let x = value name in
    let conv =
      if tmpl.[!i] = '!' then begin
        if !i + 1 >= n then error loc "end of string while looking for conversion specifier";
        let c = tmpl.[!i + 1] in
        i := !i + 2;
        match c with 'r' -> 114 | 's' -> 115 | 'a' -> error loc "the conversion !a is not supported" | _ -> error loc "Unknown conversion specifier %c" c
      end else 0 in
    if !i < n && tmpl.[!i] = ':' && not nested then begin
      incr i;
      (* the spec, with fields of its own *)
      let sparts = ref [] and sl = Buffer.create 8 and dynamic = ref false in
      while !i < n && tmpl.[!i] <> '}' do
        if tmpl.[!i] = '{' then begin
          if Buffer.length sl > 0 then (sparts := FLit (Buffer.contents sl) :: !sparts; Buffer.clear sl);
          incr i;
          sparts := field ~nested:true :: !sparts;
          dynamic := true
        end else (Buffer.add_char sl tmpl.[!i]; incr i)
      done;
      if !i >= n then error loc "expected '}' before end of string";
      incr i;
      if Buffer.length sl > 0 then sparts := FLit (Buffer.contents sl) :: !sparts;
      let spec = match List.rev !sparts with
        | [] -> `None
        | [ FLit s ] when not !dynamic -> `Lit s
        | ps -> `Dyn ps in
      format_field loc x conv spec
    end else begin
      if !i >= n || tmpl.[!i] <> '}' then error loc "expected '}' before end of string";
      incr i;
      format_field loc x conv `None
    end in
  while !i < n do
    let c = tmpl.[!i] in
    if c = '{' && !i + 1 < n && tmpl.[!i + 1] = '{' then (Buffer.add_char lit '{'; i := !i + 2)
    else if c = '}' && !i + 1 < n && tmpl.[!i + 1] = '}' then (Buffer.add_char lit '}'; i := !i + 2)
    else if c = '}' then error loc "Single '}' encountered in format string"
    else if c = '{' then begin
      incr i;
      flush ();
      parts := field ~nested:false :: !parts
    end else (Buffer.add_char lit c; incr i)
  done;
  flush ();
  let text = mk (Format (List.rev !parts)) TStr loc in
  if !pre = [] then text
  else begin
    let res = new_var "_formatted" TStr in
    res.cname_ <- Printf.sprintf "_formatted_%d_%d" loc.line loc.col;
    fs.all_vars <- res :: fs.all_vars;
    mk (Comp (!pre @ [ mk_stmt (Assign (res, text)) loc ], res)) TStr loc
  end

(* str(x) and repr(x) of a checked value, as the builtins give them *)
and str_of loc (x : expr) =
  match x.ty with
  | TStr -> x
  | TInt | TFloat | TBool | TEnum _ -> call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TUnion _ -> printable_check loc x.ty; call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TClass c when find_method c "__str__" <> None -> via_str x
  | TClass _ | TTuple _ | TList _ | TDict _ -> printable_check loc x.ty; call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TNone -> mk (Str "None") TStr loc
  | t -> error loc "str() of a %s is not supported yet" (ty_name t)

and repr_of loc (x : expr) =
  match x.ty with
  | TStr | TEnum _ -> call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TInt | TFloat | TBool -> call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TUnion _ | TClass _ | TTuple _ | TList _ | TDict _ -> printable_check loc x.ty; call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TNone -> mk (Str "None") TStr loc
  | t -> error loc "repr() of a %s is not supported yet" (ty_name t)

(* fmt % args with a literal fmt: each conversion as the f-string field it amounts to, the
   arguments in order (a tuple literal, or one value). CPython's TypeErrors for a wrong count
   or type are errors here. *)
and percent_format loc (fmt : string) (args : expr list) : expr =
  let n = String.length fmt in
  let parts = ref [] and lit = Buffer.create 16 and rest = ref args and i = ref 0 in
  let flush () = if Buffer.length lit > 0 then (parts := FLit (Buffer.contents lit) :: !parts; Buffer.clear lit) in
  let peek () = if !i < n then fmt.[!i] else '\000' in
  while !i < n do
    if fmt.[!i] <> '%' then (Buffer.add_char lit fmt.[!i]; incr i)
    else begin
      incr i;
      if peek () = '%' then (Buffer.add_char lit '%'; incr i)
      else begin
        if peek () = '(' then error loc "%%(name) conversions are not supported yet";
        let minus = ref false and plus = ref false and space = ref false and alt = ref false and zero = ref false in
        let rec flags () =
          match peek () with
          | '-' -> minus := true; incr i; flags ()
          | '+' -> plus := true; incr i; flags ()
          | ' ' -> space := true; incr i; flags ()
          | '#' -> alt := true; incr i; flags ()
          | '0' -> zero := true; incr i; flags ()
          | _ -> () in
        flags ();
        let digits () = let start = !i in while peek () >= '0' && peek () <= '9' do incr i done; String.sub fmt start (!i - start) in
        if peek () = '*' then error loc "a * width or precision in %% formatting is not supported yet";
        let width = digits () in
        let precision = if peek () = '.' then (incr i; if peek () = '*' then error loc "a * width or precision in %% formatting is not supported yet"; Some (let d = digits () in if d = "" then "0" else d)) else None in
        while peek () = 'h' || peek () = 'l' || peek () = 'L' do incr i done;   (* ignored, as CPython ignores them *)
        if !i >= n then error loc "incomplete format";
        let c = fmt.[!i] in
        incr i;
        let x = match !rest with x :: r -> rest := r; x | [] -> error loc "not enough arguments for format string" in
        let numeric = String.contains "diuxXoeEfFgGc" c && c <> 'c' in
        let spec =
          (if width <> "" && !minus then "<" else if width <> "" && not numeric then ">" else "")
          ^ (if numeric && !plus then "+" else if numeric && !space then " " else "")
          ^ (if numeric && !alt && c <> 'd' && c <> 'i' && c <> 'u' then "#" else "")
          ^ (if numeric && !zero && not !minus && width <> "" then "0" else "")
          ^ width
          ^ (match precision with Some p when not (String.contains "diuxXo" c) -> "." ^ p | _ -> "") in
        let num_spec t = spec ^ String.make 1 t in
        let field = match c with
          | 'd' | 'i' | 'u' ->
            if precision <> None then error loc "a precision with %%%c is not supported yet" c;
            let x = match x.ty with
              | TInt | TBool -> x
              | TFloat -> call_builtin FloatToInt TInt x.loc [ x ]
              | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
            format_field loc x 0 (`Lit (num_spec 'd'))
          | 'x' | 'X' | 'o' ->
            if precision <> None then error loc "a precision with %%%c is not supported yet" c;
            (match x.ty with TInt | TBool -> () | t -> error x.loc "%%%c format: an integer is required, not %s" c (ty_name t));
            format_field loc x 0 (`Lit (num_spec c))
          | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' ->
            let x = match x.ty with
              | TInt -> to_float x
              | TFloat -> x
              | t -> error x.loc "%%%c format: a real number is required, not %s" c (ty_name t) in
            format_field loc x 0 (`Lit (num_spec c))
          | 's' | 'r' | 'c' ->
            let text = match c with
              | 's' -> str_of x.loc x
              | 'r' -> repr_of x.loc x
              | _ -> (match x.ty with
                  | TInt -> call_builtin Chr TStr x.loc [ x ]
                  | t -> error x.loc "%%c of a %s is not supported yet (of an int it is)" (ty_name t)) in
            if spec = "" then FValue text else format_field loc text 0 (`Lit spec)
          | 'a' -> error loc "%%a is not supported"
          | c -> error loc "unsupported format character '%c'" c in
        flush ();
        parts := field :: !parts
      end
    end
  done;
  if !rest <> [] then error loc "not all arguments converted during string formatting";
  flush ();
  mk (Format (List.rev !parts)) TStr loc

(* A bound of a slice with a step: an int, or None when omitted (or written None). *)
and slice_bound fs (b : A.expr option) =
  match b with
  | None | Some { desc = A.Constant A.None_; _ } -> mk None_ TNone (match b with Some x -> x.loc | None -> A.no_loc)
  | Some x -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x'

(* What a key function may give: values compared with < as CPython compares them. A tuple of
   floats is not among them: CPython compares tuples with == first, which a nan fails. *)
and key_comparable = function
  | TInt | TFloat | TStr | TBool -> true
  | TTuple ts -> List.for_all (function TInt | TStr | TBool -> true | _ -> false) ts
  | _ -> false

(* key=f of sort(), sorted(), min() and max(): a function of one element. A lambda learns its
   parameter's type from the elements. *)
and key_fn fs (elt : ty) (k : A.expr) =
  let builtin n = lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) && not (Hashtbl.mem fs.menv.globals n) in
  (* key=len, key=str.lower and the like: the lambda calling it *)
  let lambda body =
    let x = { A.name = "_key"; annotation = None; aloc = k.loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    A.mk (A.Lambda (args, body (A.mk (A.Name "_key") k.loc))) k.loc in
  let k = match k.desc with
    | A.Name n when builtin n && List.mem n [ "len"; "abs"; "str"; "int"; "float"; "ord"; "repr" ] ->
      lambda (fun x -> A.mk (A.Call (k, [ x ], [])) k.loc)
    | A.Attribute ({ desc = A.Name "str"; _ }, m) when builtin "str" ->
      lambda (fun x -> A.mk (A.Call (A.mk (A.Attribute (x, m)) k.loc, [], [])) k.loc)
    | _ -> k in
  let x = match k.desc with
    | A.Lambda _ -> check_expr fs ~expected:(TFunc ([ elt ], TVar "K'")) k
    | _ -> check_expr fs k in
  match x.ty with
  | TFunc ([ p ], r) when equal_ty p elt ->
    if not (key_comparable r) then error k.loc "a key of type %s is not supported yet (ints, floats, strs, bools and tuples of ints, strs and bools are)" (ty_name r);
    x
  | t -> error k.loc "key= must be a function of one %s (this is %s)" (ty_name elt) (ty_name t)

(* key= and reverse= of sort() and sorted(): the key, reverse, and their evaluation order (as
   the parameters 1 and 2 of the runtime function, in source order) *)
and sort_kws fs loc elt (kws : A.keyword list) =
  let key = ref None and reverse = ref None and order = ref [] in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some (key_fn fs elt k.value); order := !order @ [ 1 ]
      | Some "reverse" -> reverse := Some (sort_reverse fs loc [ k ]); order := !order @ [ 2 ]
      | _ -> error k.kloc "sorting takes only key=... and reverse=... here") kws;
  let reverse = match !reverse with Some r -> r | None -> order := !order @ [ 2 ]; mk (Bool false) TBool loc in
  (!key, reverse, !order)

(* min() and max() with key= or default=, over one iterable or several arguments *)
and min_max_kws fs loc which (args : A.expr list) (kws : A.keyword list) =
  let key = ref None and default = ref None in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some k
      | Some "default" -> default := Some k
      | _ -> error k.kloc "%s() takes only key=... and default=... as keywords" which) kws;
  (* evaluated in source order: the arguments, then the keywords as written *)
  let kw_order = List.filter_map (fun (k : A.keyword) -> k.arg) kws in
  match args with
  | [ a ] -> (
    (match (a.desc, !key) with
     | A.GeneratorExp _, Some _ ->
       error a.loc "%s() of a generator expression with key= is not supported yet: CPython calls the key between the elements (pass a list comprehension)" which
     | _ -> ());
    let xs = check_expr fs (genexp_as_list a) in
    let t = match xs.ty with TList t -> t | t -> error a.loc "%s() of a %s is not supported yet" which (ty_name t) in
    let key_x = Option.map (fun (k : A.keyword) -> key_fn fs t k.value) !key in
    let default_x, ty = match !default with
      | None -> (None, t)
      | Some k -> (
        match k.value.desc with
        | A.Constant A.None_ when is_reference t -> (Some (mk None_ TNone k.value.loc), TOptional t)
        | _ ->
          let d = check_expr fs ~expected:t k.value in
          (Some (expect_ty k.value.loc ~target:t d), t)) in
    let pos name = match List.find_index (( = ) name) kw_order with Some i -> i | None -> 0 in
    match (key_x, default_x) with
    | None, None -> assert false
    | None, Some d ->
      if not (sortable t) then error a.loc "%s() of a list[%s] is not supported yet" which (ty_name t);
      mk (Call (Builtin (RuntimeFn ("snakehead::list_" ^ which ^ "_or", false, None)), [ xs; d ], [ 0; 1 ])) ty loc
    | Some kx, None -> mk (Call (Builtin (RuntimeFn ("snakehead::list_" ^ which ^ "_by", true, Some "calls its key function, a function value, which may do anything")), [ xs; kx ], [ 0; 1 ])) ty loc
    | Some kx, Some d ->
      let order = if pos "key" < pos "default" then [ 0; 1; 2 ] else [ 0; 2; 1 ] in
      mk (Call (Builtin (RuntimeFn ("snakehead::list_" ^ which ^ "_by", true, Some "calls its key function, a function value, which may do anything")), [ xs; kx; d ], order)) ty loc)
  | first :: _ :: _ -> (
    if !default <> None then error loc "%s() with several arguments takes no default= (CPython raises TypeError)" which;
    let xs = List.map (check_expr fs) args in
    let t = (List.hd xs).ty in
    List.iter (fun (x : expr) -> if not (equal_ty x.ty t) then
                  error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name t) (ty_name x.ty)) xs;
    ignore first;
    match !key with
    | Some k ->
      let kx = key_fn fs t k.value in
      let n = List.length xs in
      (* the key is the runtime function's first parameter, evaluated after the arguments *)
      mk (Call (Builtin (RuntimeFn ("snakehead::" ^ which ^ "_by", true, Some "calls its key function, a function value, which may do anything")), kx :: xs, List.init n (fun i -> i + 1) @ [ 0 ])) t loc
    | None -> assert false)
  | _ -> error loc "%s() needs arguments" which

(* A value as print and str() show it: through its class's __str__ where it has one. *)
and via_str (x : expr) =
  match x.ty with
  | TEnum { estr = Some f; _ } -> mk (Call (Func f, [ x ], [ 0 ])) TStr x.loc   (* its own __str__ *)
  | TClass c -> (
    match find_method c "__str__" with
    | Some m -> mk (Call (Method m, [ x ], [ 0 ])) TStr x.loc
    | None -> x)
  | _ -> x

(* == between dataclasses compares their fields, as the __eq__ @dataclass makes: fields of
   types the generated code compares as CPython does (lists, dicts and tuples element by
   element, an object by its __eq__ or else its identity). *)
and eq_comparable = function
  | TInt | TFloat | TBool | TStr | TEnum _ | TFixed _ -> true
  | TClass c when find_method c "__eq__" <> None -> true   (* its own *)
  | TClass c when c.dataclass -> List.for_all (fun f -> eq_comparable f.fty) c.fields
  | TClass c -> not c.value   (* identity *)
  | TList t | TOptional t -> eq_comparable t
  | TDict (_, v) -> eq_comparable v
  | TTuple [ a; b ] -> eq_comparable a && eq_comparable b
  | _ -> false

(* The dataclasses a comparison reaches need their eq_ generated. *)
and mark_compared (t : ty) =
  match t with
  | TClass k when k.dataclass && not k.compared && find_method k "__eq__" = None ->
    k.compared <- true;
    List.iter (fun f -> mark_compared f.fty) k.fields
  | TList t | TOptional t | TDict (_, t) -> mark_compared t
  | TTuple ts -> List.iter mark_compared ts
  | _ -> ()

(* What is wrong with a format spec for a value of type t, as CPython would raise it (or
   what snakehead does not do yet): None when it is fine. *)
and format_spec_error t (s : string) =
  let n = String.length s in
  let i = ref 0 in
  let is_align c = c = '<' || c = '>' || c = '=' || c = '^' in
  let align = ref None in
  (* a fill of one character (UTF-8: its bytes) then an alignment, or an alignment *)
  let fill_len = if n = 0 then 0 else
      let c = Char.code s.[0] in if c < 0x80 then 1 else if c >= 0xF0 then 4 else if c >= 0xE0 then 3 else 2 in
  if n > fill_len && is_align s.[fill_len] then (align := Some s.[fill_len]; i := fill_len + 1)
  else if n > 0 && is_align s.[0] then (align := Some s.[0]; i := 1);
  let take p = if !i < n && p s.[!i] then (let c = s.[!i] in incr i; Some c) else None in
  let digits () = let start = !i in while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do incr i done; !i > start in
  let sign = take (fun c -> c = '+' || c = '-' || c = ' ') in
  let z = take (fun c -> c = 'z') <> None in
  let alt = take (fun c -> c = '#') <> None in
  let zero = take (fun c -> c = '0') <> None in
  ignore (digits ());
  let group = take (fun c -> c = ',' || c = '_') in
  let precision = if take (fun c -> c = '.') <> None then (if digits () then true else false) else false in
  let had_dot = String.contains s '.' in
  let ty = take (fun _ -> true) in
  let int_types = "bcdoxXn" and float_types = "eEfFgGn%" in
  let in_ c set = String.contains set c in
  if !i < n then Some "invalid format specifier"
  else if had_dot && not precision then Some "format specifier missing precision"
  else match t with
    | TStr ->
      if sign <> None then Some "sign not allowed in string format specifier"
      else if z then Some "negative zero coercion (z) not allowed in format specifier"
      else if alt then Some "alternate form (#) not allowed in string format specifier"
      else if group <> None then Some "cannot specify ',' or '_' with a string"
      else if zero || !align = Some '=' then Some "'=' alignment not allowed in string format specifier"
      else (match ty with None | Some 's' -> None | Some c -> Some (Printf.sprintf "unknown format code '%c' for a str" c))
    | TFloat -> (
      match ty with
      | Some c when not (in_ c float_types) -> Some (Printf.sprintf "unknown format code '%c' for a float" c)
      | Some 'n' when group <> None -> Some "cannot specify ',' or '_' with 'n'"
      | _ -> None)
    | _ -> (
      match ty with
      | Some c when not (in_ c int_types || in_ c float_types) -> Some (Printf.sprintf "unknown format code '%c' for an int" c)
      | Some c when in_ c float_types && c <> 'n' -> None   (* the int as a float *)
      | _ when z -> Some "negative zero coercion (z) not allowed in integer format specifier"
      | _ when precision -> Some "precision not allowed in integer format specifier"
      | Some 'c' when sign <> None || alt -> Some "sign or alternate form not allowed with integer format specifier 'c'"
      | Some ('c' | 'n') when group <> None -> Some "cannot specify ',' or '_' with 'c' or 'n'"
      | Some ('b' | 'o' | 'x' | 'X') when group = Some ',' -> Some "cannot specify ',' with 'b', 'o' or 'x'"
      | _ -> None)

(* The parameters of a nested function with defaults, held by local [v] here or outside. *)
and local_func fs (v : var) =
  match List.assoc_opt v.vid fs.local_funcs with
  | Some ps -> Some ps
  | None -> ( match fs.outer with Some o -> local_func o v | None -> None)

(* A call of a function value: positional arguments only. *)
and call_value fs loc (c : expr) (args : A.expr list) kws =
  if kws <> [] then error loc "a function value takes no keyword arguments";
  match c.ty with
  | TFunc (pts, r) ->
    if List.length args <> List.length pts then
      error loc "this %s takes %d argument(s), not %d" (ty_name c.ty) (List.length pts) (List.length args);
    let xs = List.map2 (fun (a : A.expr) t -> expect_ty a.loc ~target:t (check_expr fs ~expected:t a)) args pts in
    mk (CallValue (c, xs)) r loc
  | _ -> assert false

(* The scope of a closure's body, inside fs. *)
and closure_scope fs loc ~ret params body =
  ignore loc;

  { (make_scope fs.menv ~self_cls:fs.self_cls ~ret ~in_init:false ~gen_elt:None params body) with outer = Some fs }

(* A closure checked in [inner]: each outer local it reads must be assigned once (a parameter,
   or one assignment outside loops), so that reading its value when the closure is made gives
   what CPython reads when it runs. *)
and make_closure fs inner name loc params ret body =
  List.iter (fun (v : var) ->
      let rec owner s =
        if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false) then Some s
        else match s.outer with Some o -> owner o | None -> None in
      match owner fs with
      | None -> error loc "%s is not supported in a closure" v.vname
      | Some s ->
        let n = assignments s.body_ast v.vname + (if List.mem v.vname s.param_names then 1 else 0) in
        (* assigned again after the closure is made: it reads the variable's cell, as CPython
           reads the variable when it runs; nonlocal in the closure: the closure writes it *)
        if n > 1 || List.mem v.vname inner.nonlocals then box fs loc v)
    inner.captures;
  let fn = { name; fsig = { params; ret }; body; floc_ = loc; fdoc = None;
             fast = { A.fname = name; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = [];
                                                kwarg = None; defaults = [] };
                      body = []; decorators = []; returns = None; type_params = !cur_type_params; is_async = false };
             generator = None; locals = List.rev inner.all_vars; raises = []; faults = false; extern = None;
             realtime = None; unsafe = None; captures = inner.captures;
             captures_self = (if inner.uses_self then inner.self_cls else None); fmod = !cur_mod } in
  (match fs.self_cls with
   | Some c -> method_closure_acc := !method_closure_acc @ [ (fn, c) ]
   | None -> closure_acc := !closure_acc @ [ fn ]);
  fn

(* A variable shared with a closure that assigns it or reads it after it changes: it moves
   into a heap cell, made once per call of the function owning it. *)
and box fs loc (v : var) =
  if not v.boxed then begin
    let rec owner s =
      if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false) then Some s
      else match s.outer with Some o -> owner o | None -> None in
    match owner fs with
    | None -> error loc "%s cannot be shared with a closure" v.vname
    | Some s ->
      if List.mem v.vname s.param_names then
        error loc "a closure sharing the parameter %s, which is assigned, is not supported yet: copy it into a local first" v.vname;
      if s.gen_elt <> None then error loc "%s: a variable a closure shares in a generator is not supported yet" v.vname;
      (match plain_assigned s.body_ast v.vname with
       | Some why -> error loc "%s is assigned by %s: a closure sharing it is not supported yet" v.vname why
       | None -> ());
      v.boxed <- true
  end

(* Why a name is not assigned only by plain assignments (x = ..., x += ..., def x), which
   write its cell: None when it is. *)
and plain_assigned (body : A.stmt list) name =
  let rec target (e : A.expr) =
    match e.desc with A.Name n -> n = name | A.Tuple es | A.List es -> List.exists target es | _ -> false in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.Assign ([ { desc = A.Name _; _ } ], _) | A.AnnAssign _ | A.AugAssign _ | A.FunctionDef _ -> None
    | A.Assign (ts, _) when List.exists target ts -> Some "an unpacking"
    | A.For (t, _, b, o) -> if target t then Some "a for loop" else block (b @ o)
    | A.While (_, b, o) | A.If (_, b, o) -> block (b @ o)
    | A.With (items, b) ->
      if List.exists (fun (it : A.withitem) -> match it.optional_vars with Some t -> target t | None -> false) items
      then Some "a with statement" else block b
    | A.Try (b, hs, o, f) ->
      if List.exists (fun (h : A.handler) -> h.hname = Some name) hs then Some "an except clause"
      else block (b @ List.concat_map (fun (h : A.handler) -> h.hbody) hs @ o @ f)
    | _ -> None
  and block b = List.fold_left (fun acc s -> match acc with Some _ -> acc | None -> stmt s) None b in
  block body

(* The names a nested function's body declares nonlocal (not those of functions inside it). *)
and nonlocal_names (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Nonlocal ns -> ns
      | A.For (_, _, b, o) | A.While (_, b, o) | A.If (_, b, o) -> nonlocal_names (b @ o)
      | A.With (_, b) -> nonlocal_names b
      | A.Try (b, hs, o, f) -> nonlocal_names (b @ List.concat_map (fun (h : A.handler) -> h.hbody) hs @ o @ f)
      | _ -> []) body

(* How often a name is assigned in a body: a loop counts twice. *)
and assignments (body : A.stmt list) name =
  let rec target (e : A.expr) =
    match e.desc with
    | A.Name n -> if n = name then 1 else 0
    | A.Tuple es | A.List es -> List.fold_left (fun a e -> a + target e) 0 es
    | _ -> 0 in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.Assign (ts, _) -> List.fold_left (fun a t -> a + target t) 0 ts
    | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
    | A.FunctionDef f -> if f.fname = name then 1 else 0
    | A.For (t, _, b, o) -> 2 * (target t + block b + block o)
    | A.While (_, b, o) -> 2 * (block b + block o)
    | A.If (_, b, o) -> block b + block o
    | A.With (items, b) ->
      List.fold_left (fun a (it : A.withitem) -> a + match it.optional_vars with Some t -> target t | None -> 0) 0 items + block b
    | A.Try (b, hs, o, f) ->
      block b + List.fold_left (fun a (h : A.handler) -> a + block h.hbody + (if h.hname = Some name then 1 else 0)) 0 hs
      + block o + block f
    | _ -> 0
  and block b = List.fold_left (fun a s -> a + stmt s) 0 b in
  block body

(* The methods of dict, set and str snakehead supports: by receiver, name and number of
   arguments, their parameter types, result, whether they write the receiver and
   whether they can fault. *)
and container_method t name nargs =
  match (t, name, nargs) with
  | TList t, "pop", 0 -> Some ([], t, true, true)
  | TList t, "pop", 1 -> Some ([ TInt ], t, true, true)
  | TList t, "insert", 2 -> Some ([ TInt; t ], TNone, true, false)
  | TList t, "extend", 1 -> Some ([ TList t ], TNone, true, false)
  | TList t, "remove", 1 -> Some ([ t ], TNone, true, true)
  | TList t, "index", 1 -> Some ([ t ], TInt, false, true)
  | TList t, "count", 1 -> Some ([ t ], TInt, false, false)
  | TList _, ("clear" | "reverse"), 0 -> Some ([], TNone, true, false)
  | TList t, "copy", 0 -> Some ([], TList t, false, false)
  | TDict (k, v), "get", 2 -> Some ([ k; v ], v, false, false)
  | TDict (k, v), "pop", 1 -> Some ([ k ], v, true, true)
  | TDict (k, v), "pop", 2 -> Some ([ k; v ], v, true, false)
  | TDict (k, v), "setdefault", 2 -> Some ([ k; v ], v, true, false)
  | TDict _, "clear", 0 -> Some ([], TNone, true, false)
  | TSet t, "add", 1 -> Some ([ t ], TNone, true, false)
  | TSet t, "remove", 1 -> Some ([ t ], TNone, true, true)
  | TSet t, "discard", 1 -> Some ([ t ], TNone, true, false)
  | TSet _, "clear", 0 -> Some ([], TNone, true, false)
  | TStr, ("startswith" | "endswith"), 1 -> Some ([ TStr ], TBool, false, false)
  | TStr, ("find" | "count"), 1 -> Some ([ TStr ], TInt, false, false)
  | TStr, "replace", 2 -> Some ([ TStr; TStr ], TStr, false, false)
  | TStr, ("upper" | "lower" | "capitalize" | "title" | "swapcase" | "casefold"), 0 -> Some ([], TStr, false, false)
  | TStr, ("isdigit" | "isdecimal" | "isnumeric" | "isalpha" | "isalnum" | "isupper" | "islower" | "istitle"
          | "isprintable" | "isidentifier" | "isspace" | "isascii"), 0 -> Some ([], TBool, false, false)
  | TStr, ("zfill" | "center" | "ljust" | "rjust"), 1 -> Some ([ TInt ], TStr, false, false)
  | TStr, ("center" | "ljust" | "rjust"), 2 -> Some ([ TInt; TStr ], TStr, false, true)   (* a fill of one character *)
  | TStr, "rfind", 1 -> Some ([ TStr ], TInt, false, false)
  | TStr, ("index" | "rindex"), 1 -> Some ([ TStr ], TInt, false, true)
  | TStr, ("strip" | "lstrip" | "rstrip"), 0 -> Some ([], TStr, false, false)
  | TStr, ("strip" | "lstrip" | "rstrip"), 1 -> Some ([ TStr ], TStr, false, false)
  | TStr, "split", 0 -> Some ([], TList TStr, false, false)
  | TStr, "split", 1 -> Some ([ TStr ], TList TStr, false, true)   (* an empty separator: ValueError *)
  | TStr, "join", 1 -> Some ([ TList TStr ], TStr, false, false)
  (* within s[start:end] *)
  | TStr, ("find" | "rfind" | "count"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TInt, false, false)
  | TStr, ("index" | "rindex"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TInt, false, true)
  | TStr, ("startswith" | "endswith"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TBool, false, false)
  | TStr, "expandtabs", 0 -> Some ([], TStr, false, false)
  | TStr, "expandtabs", 1 -> Some ([ TInt ], TStr, false, false)
  | TStr, ("removeprefix" | "removesuffix"), 1 -> Some ([ TStr ], TStr, false, false)
  | TStr, ("partition" | "rpartition"), 1 -> Some ([ TStr ], TTuple [ TStr; TStr; TStr ], false, true)   (* empty: ValueError *)
  | TStr, "replace", 3 -> Some ([ TStr; TStr; TInt ], TStr, false, false)
  | TStr, "split", 2 -> Some ([ TStr; TInt ], TList TStr, false, true)
  | TStr, "rsplit", 0 -> Some ([], TList TStr, false, false)
  | TStr, "rsplit", 1 -> Some ([ TStr ], TList TStr, false, true)
  | TStr, "rsplit", 2 -> Some ([ TStr; TInt ], TList TStr, false, true)
  | TStr, "splitlines", 0 -> Some ([], TList TStr, false, false)
  | TStr, "splitlines", 1 -> Some ([ TBool ], TList TStr, false, false)
  | _ -> None

and dict_lit fs loc ?first kt vt (keys : A.expr list) (vs : A.expr list) =
  let items = List.concat (List.mapi (fun i ((k : A.expr), (v : A.expr)) ->
      let k', v' = match first with
        | Some kv when i = 0 -> kv   (* checked already, for the dict's types *)
        | _ -> let k' = check_expr fs ~expected:kt k in (k', check_expr fs ~expected:vt v) in
      [ expect_ty k.loc ~target:kt k'; expect_ty v.loc ~target:vt v' ]) (List.combine keys vs)) in
  call_builtin_ DictLit (TDict (kt, vt)) loc items (List.mapi (fun i _ -> i) items)

(* A call of class [c]'s constructor (an instance of a generic class: in its type arguments). *)
and construct fs loc (c : cls) args kws =
  ensure_fields fs.menv c ~reader:fs;
  let params = ctor_params c in
  let xs, order = bind_args fs loc params args kws in
  mk (Call (Ctor c, xs, order)) (TClass c) loc

(* The constructor's parameters: the dataclass fields or __init__'s (of an instance of a
   generic class, in its type arguments). *)
and ctor_params c =
  let params = match find_method c "__init__" with
    | Some m -> m.msig.params
    | None ->
      if c.dataclass then
        List.map (fun f -> { pname = f.fname; pty = f.fty; pdefault = f.fdefault; pvar = new_var f.fname f.fty }) (generic_of c).fields
      else [] in
  if c.origin = None then params else List.map (fun p -> { p with pty = member_ty c p.pty }) params

(* -- fields of ordinary classes, inferred from __init__ --------------------------- *)

and in_progress : (string, unit) Hashtbl.t = Hashtbl.create 8

and ensure_fields menv (c : cls) ~reader =
  let c = generic_of c in
  if not c.fields_done then begin
    if Hashtbl.mem in_progress c.cname then begin
      match reader.self_cls with
      | Some s when s == c -> ()   (* reading its own fields in __init__: they exist only once assigned *)
      | _ -> error c.cloc "the field types of %s depend on each other" c.cname
    end else begin
      Hashtbl.add in_progress c.cname ();
      (match find_method c "__init__" with
       | Some m when m.mcls == c -> m.mbody <- check_method menv c m
       | _ -> ());
      Hashtbl.remove in_progress c.cname;
      c.fields_done <- true
    end
  end

(* -- statements ------------------------------------------------------------------- *)

and stmt_ids : (int, A.loc) Hashtbl.t = Hashtbl.create 256

and mk_stmt s (loc : A.loc) =
  let id = fresh_id () in
  Hashtbl.replace stmt_ids id loc;
  { s; id; sloc = loc }

and assign_var fs (loc : A.loc) name (value : expr) : var * expr =
  match lookup_local fs name with
  | Some v ->
    let value = expect_ty loc ~target:v.vty value in
    (* an assignment ends a narrowing (`is not None`) unless the value is narrow too *)
    if not (equal_ty value.ty (match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty)) then
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
    fs.narrowed <- drop_var v.vid fs.narrowed |> List.append (List.filter (fun (id, _) -> id = v.vid) fs.narrowed);
    (v, value)
  | None ->
    let value = unwiden value in   (* x = i32(3): x is an i32, as mypy infers *)
    if value.ty = TNone then error loc "the type of %s is unknown: annotate it (x: T | None = None)" name;
    let v = new_var name value.ty in
    Hashtbl.replace fs.vars name v;
    fs.all_vars <- v :: fs.all_vars;
    (v, value)

and declare_var fs (loc : A.loc) name ty =
  match fs.comp_state with
  | Some cs ->
    (* a comprehension's variable: its own scope, as in Python 3 *)
    let v = new_var name ty in
    v.cname_ <- Printf.sprintf "%s_%d_%d" (Names.cpp name) cs.cs_loc.line cs.cs_loc.col;
    fs.scoped <- (name, v) :: fs.scoped;
    fs.all_vars <- v :: fs.all_vars;
    v
  | None ->
  match lookup_local fs name with
  | Some v -> if not (equal_ty v.vty ty) then error loc "%s already has the type %s" name (ty_name v.vty) else v
  | None ->
    let v = new_var name ty in
    Hashtbl.replace fs.vars name v;
    fs.all_vars <- v :: fs.all_vars;
    v

and check_block fs (body : A.stmt list) = List.concat_map (check_stmt fs) body

and is_self fs (e : A.expr) = match e.desc with A.Name "self" -> fs.self_cls <> None | _ -> false

and check_stmt fs (st : A.stmt) : stmt list =
  let loc = st.sloc in
  let one s = [ mk_stmt s loc ] in
  (* a comprehension as the whole value: its loop first, then the statement with its list *)
  let comp_value (v : A.expr) expected rebuild =
    match comp_form v with
    | Some (kind, elts, gens) ->
      let pre, name = desugar_comp fs ~expected v.loc kind elts gens in
      Some (pre @ check_stmt fs { st with s = rebuild (A.mk (A.Name name) v.loc) })
    | None -> None in
  let via_comp =
    match st.s with
    | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) ->
      comp_value v (Option.map (fun (x : var) -> x.vty) (lookup_local fs n)) (fun v -> A.Assign ([ t ], v))
    | A.Assign ([ t ], v) -> comp_value v None (fun v -> A.Assign ([ t ], v))
    | A.AnnAssign (t, ann, Some v, simple) -> comp_value v (Some (ann_ty fs.menv ann)) (fun v -> A.AnnAssign (t, ann, Some v, simple))
    | A.Return (Some v) -> comp_value v (Some fs.ret) (fun v -> A.Return (Some v))
    | _ -> None in
  match via_comp with
  | Some stmts -> stmts
  | None ->
  match st.s with
  | A.Expr { desc = A.Call ({ desc = A.Name "<comp>"; _ }, [ elt ], []); _ }
    when (match fs.comp_state with Some { cs_kind = `Any | `All; _ } -> true | _ -> false) ->
    (* any(): the first true element ends the loops with True; all(): the first false one
       with False *)
    let cs = Option.get fs.comp_state in
    let c = check_cond fs elt in
    let res = match !(cs.cs_result) with
      | Some r -> r
      | None -> let r = new_var cs.cs_name TBool in cs.cs_result := Some r; r in
    let found = cs.cs_kind = `Any in
    let c = if found then c else mk (Not c) TBool c.loc in
    one (If (c, [ mk_stmt (Assign (res, mk (Bool found) TBool loc)) loc; mk_stmt Break loc ], []))
  | A.Expr { desc = A.Call ({ desc = A.Name "<compdone>"; _ }, [], []); _ } ->
    let cs = Option.get fs.comp_state in
    let res = Option.get !(cs.cs_result) in
    let v = mk (Local res) TBool loc in
    one (If ((if cs.cs_kind = `Any then v else mk (Not v) TBool loc), [ mk_stmt Break loc ], []))
  | A.Expr { desc = A.Call ({ desc = A.Name "<comp>"; _ }, elts, []); _ } -> (
    (* the append of a comprehension's element (only desugar_comp writes this) *)
    let cs = Option.get fs.comp_state in
    (* an element that is itself a comprehension: its loops first *)
    let element (e : A.expr) expected =
      let pre, e = match comp_form e with
        | Some (kind, inner, gens) ->
          let pre, name = desugar_comp fs ~expected e.loc kind inner gens in
          (pre, A.mk (A.Name name) e.loc)
        | None -> ([], e) in
      let x = match expected with
        | Some t when not (has_type_var t) -> expect_ty e.loc ~target:t (check_expr fs ~expected:t e)
        | _ -> unwiden (check_expr fs e) in
      if x.ty = TNone then error e.loc "None as a comprehension's element is not supported";
      (pre, x) in
    let res_ty_of xs = match (cs.cs_kind, xs) with
      | `List, [ (x : expr) ] -> TList x.ty
      | `Set, [ x ] -> if not (hashable x.ty) then error x.loc "set elements must be int, float, str, bool, an Enum or a tuple of them yet"; TSet x.ty
      | `Dict, [ k; v ] -> if not (hashable k.ty) then error k.loc "dict keys must be int, float, str, bool, an Enum or a tuple of them yet"; TDict (k.ty, v.ty)
      | _ -> assert false in
    let pre_and_xs = match (cs.cs_kind, elts) with
      | `Dict, [ k; v ] -> [ element k cs.cs_elt; element v cs.cs_val ]
      | _, [ e ] -> [ element e cs.cs_elt ]
      | _ -> assert false in
    let pre = List.concat_map fst pre_and_xs and xs = List.map snd pre_and_xs in
    let res = match !(cs.cs_result) with
      | Some r -> r
      | None ->
        let r = new_var cs.cs_name (res_ty_of xs) in
        cs.cs_result := Some r;
        r in
    let target = mk (Local res) res.vty loc in
    let stmt = match (res.vty, xs) with
      | TList t, [ x ] -> ExprStmt (mk (Call (Builtin Append, [ target; expect_ty x.loc ~target:t x ], [ 0; 1 ])) TNone loc)
      | TSet t, [ x ] -> ExprStmt (call_builtin_ (BMethod ("add", true, false)) TNone loc [ target; expect_ty x.loc ~target:t x ] [ 0; 1 ])
      | TDict (kt, vt), [ k; v ] ->
        (* the key, then the value, as CPython evaluates them *)
        ExprStmt (call_builtin_ DictSet TNone loc [ target; expect_ty k.loc ~target:kt k; expect_ty v.loc ~target:vt v ] [ 0; 1; 2 ])
      | _ -> assert false in
    pre @ one stmt)
  | A.Expr { desc = A.Constant (A.Str _); _ } -> []   (* a docstring or a string as a comment *)
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, args, kws); _ } -> (
    if not fs.in_init then error loc "super().__init__() is supported only in __init__";
    match fs.self_cls with
    | Some { base = Some b; _ } when not b.cbuiltin && b.chost = None -> (
      (* a user base class's __init__: the C++ base initialiser (it is the first statement) *)
      match find_method b "__init__" with
      | Some m ->
        let xs, order = bind_args fs loc m.msig.params args kws in
        one (BaseInit (m, xs, order))
      | None -> if args <> [] || kws <> [] then error loc "%s has no __init__ taking arguments" b.cname; one SuperInit)
    | _ ->
      if args <> [] || kws <> [] then error loc "super().__init__() of a built-in or host base takes no arguments here";
      one SuperInit)
  | A.Expr ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v) -> check_suspend fs loc v None
  | A.Assign ([ { desc = A.Name n; loc = tloc } ], ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v)) ->
    check_suspend fs loc v (Some (tloc, n, None))
  | A.AnnAssign ({ desc = A.Name n; loc = tloc }, ann, Some ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v), _) ->
    check_suspend fs loc v (Some (tloc, n, Some (ann_ty fs.menv ann)))
  | A.Return (Some ({ desc = A.Await _ | A.YieldFrom _; _ } as v)) ->
    (* return await w: the result into a hidden local first *)
    let name = Printf.sprintf "result_%d_%d" v.loc.line v.loc.col in
    let pre = check_suspend fs loc v (Some (v.loc, name, None)) in
    pre @ check_stmt fs { st with s = A.Return (Some (A.mk (A.Name name) v.loc)) }
  | A.Expr e -> one (ExprStmt (check_expr fs e))
  | A.Assign ([ target ], value) -> check_assign fs loc target value
  | A.Assign (_, _) -> error loc "chained assignment (a = b = c) is not supported yet"
  | A.AnnAssign (target, ann, value, _) -> (
    let ty = ann_ty fs.menv ann in
    match (target.desc, value) with
    | _, None -> error loc "a declaration needs a value"
    | A.Name n, Some v ->
      let x = expect_ty v.loc ~target:ty (check_expr fs ~expected:ty v) in
      let var = declare_var fs loc n ty in
      one (Assign (var, x))
    | A.Attribute (b, f), Some v when is_self fs b && fs.in_init ->
      let c = Option.get fs.self_cls in
      let x = expect_ty v.loc ~target:ty (check_expr fs ~expected:ty v) in
      if find_field c f <> None then error loc "field %s is already declared" f;
      let fld = { fname = f; fty = ty; fdefault = None; floc = target.loc } in
      c.fields <- c.fields @ [ fld ];
      one (SetField (mk Self (TClass c) b.loc, c, fld, x))
    | _ -> error loc "unsupported declaration")
  | A.AugAssign (target, op, value) -> (
    let v = as_bound (check_expr fs value) in
    let combine (t : expr) =
      (match t.ty with
       | TFixed k ->
         error loc "this would store a plain %s in %s: assign %s(...) of the result, which checks the range"
           (ty_name (widened k)) (fixed_name k) (fixed_name k)
       | _ -> ());
      let r = check_binop fs loc op t v in
      if not (equal_ty r.ty t.ty) then
        error loc "this would change the type of the target from %s to %s" (ty_name t.ty) (ty_name r.ty);
      match r.e with Arith (_, _, v') -> v' | Operator (_, _, _, _, v') -> v' | _ -> v
    in
    match target.desc with
    | A.Name n ->
      let var = match lookup_local fs n with Some v -> v | None -> error loc "%s is used before it is assigned" n in
      if List.mem n fs.nonlocals then box fs loc var;
      let t = local_expr fs var target.loc in
      let v' = combine t in
      one (AugLocal (var, op, v'))
    | A.Attribute (_, f) -> (
      let t = check_expr_ fs target in
      (match t.e with NotNone _ | UnionGet _ -> error loc "an augmented assignment to a narrowed field is not supported yet" | _ -> ());
      fs.narrowed <- drop_field f fs.narrowed;
      match t.e with
      | Field (obj, c, fld) ->
        if c.frozen then error loc "%s is frozen" c.cname;
        one (AugField (obj, c, fld, op, combine t))
      | _ -> error loc "unsupported target")
    | A.Subscript _ -> (
      let t = check_expr_ fs target in
      match t.e with
      | Index (l, i) -> one (AugIndex (l, i, op, combine t))
      | _ -> error loc "unsupported target")
    | _ -> error loc "unsupported target")
  | A.If (test, body, orelse) ->
    let c = check_cond fs test in
    let then_n, else_n = narrowings fs c in
    let saved = fs.narrowed in
    fs.narrowed <- then_n @ saved;
    let b = check_block fs body in
    fs.narrowed <- else_n @ saved;
    let o = check_block fs orelse in
    (* after `if x is None: return`, what the other branch narrows holds on *)
    fs.narrowed <-
      (match (exits body, exits orelse) with
       | true, false -> kill_assigned fs (else_n @ saved) orelse
       | false, true -> kill_assigned fs (then_n @ saved) body
       | _ -> kill_assigned fs saved (body @ orelse));
    one (If (c, b, o))
  | A.While (test, body, orelse) ->
    if orelse <> [] then error loc "while ... else is not supported yet";
    (* the condition and the body run again after the body: no narrowing the body may undo *)
    fs.narrowed <- kill_assigned fs fs.narrowed body;
    let c = check_cond fs test in
    let saved = fs.narrowed in
    fs.narrowed <- fst (narrowings fs c) @ saved;
    fs.loops <- fs.loops + 1;
    let b = check_block fs body in
    fs.loops <- fs.loops - 1;
    fs.narrowed <- kill_assigned fs saved body;
    one (While (c, b))
  | A.For (target, iter, body, orelse) ->
    if orelse <> [] then error loc "for ... else is not supported yet";
    (* a tuple target: a hidden loop variable unpacked at the top of the body *)
    let name, body =
      match target.desc with
      | A.Name n -> (n, body)
      | A.Tuple names when List.for_all (fun (n : A.expr) -> match n.desc with A.Name _ -> true | _ -> false) names ->
        let item = "_item" ^ string_of_int target.loc.line ^ "_" ^ string_of_int target.loc.col in
        let first_line = { loc with end_line = loc.line; end_col = loc.col } in
        (item, { A.s = A.Assign ([ target ], A.mk (A.Name item) target.loc); sloc = first_line } :: body)
      | _ -> error target.loc "only a name or a tuple of names is supported as a loop target yet"
    in
    if String.length name > 5 && String.sub name 0 5 = "_item" then Hashtbl.replace fs.local_names name ();
    let loop make =
      (* the body runs again after itself: no narrowing it may undo *)
      fs.narrowed <- kill_assigned fs fs.narrowed body;
      let saved = fs.narrowed in
      fs.loops <- fs.loops + 1;
      let b = check_block fs body in
      fs.loops <- fs.loops - 1;
      fs.narrowed <- kill_assigned fs saved body;
      one (make b)
    in
    (* a loop over a value of another type *)
    let iterate (it : expr) =
      match it.ty with
      | TList t ->
        let var = declare_var fs target.loc name t in
        loop (fun b -> ForList (var, it, b))
      | TDict (k, _) ->   (* a dict iterates its keys *)
        let var = declare_var fs target.loc name k in
        loop (fun b -> ForList (var, it, b))
      | TStr ->   (* each code point as a str *)
        let var = declare_var fs target.loc name TStr in
        let chars = call_builtin_ (BMethod ("chars", false, false)) (TList TStr) iter.loc [ it ] [ 0 ] in
        loop (fun b -> ForList (var, chars, b))
      | TSet _ -> error iter.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
      | TIter t | TGen (t, _, _) ->   (* a generator value, or a generator method's *)
        let var = declare_var fs target.loc name t in
        loop (fun b -> ForIter (var, it, b))
      | t -> error iter.loc "iterating a %s is not supported yet" (ty_name t) in
    (match iter.desc with
     | A.Call ({ desc = A.Name "range"; _ }, args, []) when lookup_local fs "range" = None
                                                        && not (Hashtbl.mem fs.menv.globals "range") ->
       let ints = List.map (fun a -> let x = check_expr fs a in if x.ty <> TInt then error a.A.loc "range() takes ints"; x) args in
       let start, stop, step =
         match ints with
         | [ stop ] -> (mk (Int 0L) TInt iter.loc, stop, 1L)
         | [ start; stop ] -> (start, stop, 1L)
         | [ start; stop; step ] -> (
           match const_int step with
           | Some 0L -> error step.loc "range() step must not be zero"
           | Some s -> (start, stop, s)
           | None -> error step.loc "range() step must be a constant yet")
         | _ -> error iter.loc "range() takes 1 to 3 arguments"
       in
       let var = declare_var fs target.loc name TInt in
       loop (fun b -> ForRange (var, start, stop, step, b))
     | _ when enum_named fs iter <> None ->
       let en = Option.get (enum_named fs iter) in
       let all = call_builtin (EnumAll en) (TList (TEnum en)) iter.loc [] in
       let var = declare_var fs target.loc name (TEnum en) in
       loop (fun b -> ForList (var, all, b))
     | A.Call ({ desc = A.Name g; _ }, args, kws) when (match Hashtbl.find_opt fs.menv.globals g with
         | Some (GFunc { generator = Some _; _ }) -> lookup_local fs g = None | _ -> false) ->
       let fn = match Hashtbl.find fs.menv.globals g with GFunc f -> f | _ -> assert false in
       let xs, order = bind_args fs iter.loc fn.fsig.params args kws in
       let call = mk (Call (Func fn, xs, order)) fn.fsig.ret iter.loc in
       let var = declare_var fs target.loc name (Option.get fn.generator) in
       loop (fun b -> ForIter (var, call, b))
     | A.Call (({ desc = A.Attribute (d, (("keys" | "values" | "items") as view)); _ } as callee), [], []) -> (
       (* d checked once: a dict's view, or another object's method *)
       let d' = check_expr fs d in
       match d'.ty with
       | TDict (k, v) ->
         let elt = match view with "keys" -> k | "values" -> v | _ -> TTuple [ k; v ] in
         (* the view is an iterable of the loop only (as a list type here) *)
         let it = call_builtin_ (BMethod (view, false, false)) (TList elt) iter.loc [ d' ] [ 0 ] in
         let var = declare_var fs target.loc name elt in
         loop (fun b -> ForList (var, it, b))
       | _ -> iterate (method_call fs iter.loc callee d' view [] []))
     | _ -> iterate (check_expr fs iter))
  | A.Return v ->
    if fs.in_finally then error loc "return inside finally is not allowed (it would swallow a fault)";
    (* what return gives: in a generator its return type, in an async def its result *)
    let target = match fs.ret with
      | _ when fs.gen_elt = None -> fs.ret
      | TGen (_, _, r) -> r
      | TCoro t -> t
      | _ -> TNone in
    let x =
      match v with
      | None -> if target <> TNone then error loc "return without a value in a function returning %s" (ty_name target); None
      | Some { desc = A.Constant A.None_; _ } when target = TNone -> None
      | Some v when (match fs.ret with TIter _ -> fs.gen_elt <> None | _ -> false) ->
        error v.loc "return with a value in a generator annotated Iterator[T]: annotate it Generator[Y, S, R]"
      | Some v -> Some (expect_ty v.loc ~target (check_expr fs ~expected:target v))
    in
    one (Return x)
  | A.Pass -> one Pass
  | A.Break | A.Continue ->
    if fs.loops = 0 then error loc "break/continue outside a loop";
    if fs.in_finally then error loc "break/continue inside finally is not allowed (it would swallow a fault)";
    one (if st.s = A.Break then Break else Continue)
  | A.Raise (None, None) -> (
    match fs.handler with
    | Some v :: _ -> one (Raise (None, Some v))
    | None :: _ -> error loc "a bare raise needs `except T as name` yet"
    | [] -> error loc "a bare raise outside an except clause")
  | A.Raise (Some e, None) -> (
    let x =
      match e.desc with
      | A.Name n -> (
        match Hashtbl.find_opt fs.menv.globals n with
        | Some (GClass c) when lookup_local fs n = None -> check_expr fs { e with desc = A.Call (e, [], []) }
        | _ -> check_expr fs e)
      | _ -> check_expr fs e
    in
    match x.ty with
    | TClass c when subclass c (base_exception fs.menv) -> one (Raise (Some x, None))
    | _ -> error e.loc "raise needs an exception")
  | A.Raise (_, Some _) -> error loc "raise ... from ... is not supported yet"
  | A.Try (body, handlers, orelse, final) ->
    let b = check_block fs body in
    let hs =
      List.map (fun (h : A.handler) ->
          let cls =
            match h.htype with
            | None -> error h.hloc "a bare except is not supported: name the exception class"
            | Some { desc = A.Name n; loc } -> (
              match List.assoc_opt n fault_types with
              | Some hint -> error loc "except %s: this is a fault, which cannot be caught; %s" n hint
              | None -> (
                match Hashtbl.find_opt fs.menv.globals n with
                | Some (GClass c) when subclass c (base_exception fs.menv) -> c
                | _ -> error loc "except needs an exception class (a user subclass of Exception)"))
            | Some { loc; _ } -> error loc "except with several classes is not supported yet"
          in
          let var, saved = (match h.hname with
            | Some n ->
              if Hashtbl.mem fs.local_names n then error h.hloc "%s is also an ordinary local variable" n;
              let v = new_var n (TClass cls) in
              let saved = fs.scoped in
              fs.scoped <- (n, v) :: fs.scoped;
              (Some v, saved)
            | None -> (None, fs.scoped)) in
          fs.handler <- var :: fs.handler;
          let body = check_block fs h.hbody in
          fs.handler <- List.tl fs.handler;
          fs.scoped <- saved;
          { htype = cls; hvar = var; hbody = body; hloc = h.hloc }) handlers
    in
    let o = check_block fs orelse in
    let saved = fs.in_finally in
    fs.in_finally <- true;
    let f = check_block fs final in
    fs.in_finally <- saved;
    one (Try (b, hs, o, f))
  | A.With (items, body) ->
    let rec nest = function
      | [] -> check_block fs body
      | (it : A.withitem) :: rest -> (
        let m = check_expr fs it.context_expr in
        match m.ty with
        | TClass c -> (
          match (find_method c "__enter__", find_method c "__exit__") with
          | Some enter, Some exit ->
            let var =
              match it.optional_vars with
              | None -> None
              | Some { desc = A.Name n; loc } -> Some (declare_var fs loc n (member_ty c enter.msig.ret))
              | Some { loc; _ } -> error loc "only a name is supported after `as`"
            in
            let inner = nest rest in
            [ mk_stmt (With (m, var, enter, exit, inner)) loc ]
          | _ -> error it.context_expr.loc "%s is not a context manager (__enter__ and __exit__)" c.cname)
        | t -> error it.context_expr.loc "a %s is not a context manager" (ty_name t))
    in
    nest items
  | A.Assert (test, msg) ->
    (* a failed assert is a fault (AssertionError); the message is made only then *)
    let c = check_cond fs test in
    let m = Option.map (fun (m : A.expr) ->
        let x = check_expr fs m in
        if x.ty <> TStr then error m.loc "an assert message must be a str yet";
        x) msg in
    let fail = mk_stmt (ExprStmt (call_builtin AssertFail TNone loc (Option.to_list m))) loc in
    one (If (mk (Not c) TBool c.loc, [ fail ], []))
  | A.Global _ -> error loc "global in functions is not supported"
  | A.Nonlocal names ->
    (* taken when the nested function's scope was made *)
    List.iter (fun n -> if not (List.mem n fs.nonlocals) then error loc "nonlocal %s outside a nested function" n) names;
    []
  | A.Delete [ { desc = A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }); _ } ] -> (
    let l = check_expr fs v in
    match l.ty with
    | TList _ ->
      let lo = slice_bound fs lo and hi = slice_bound fs hi in
      let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
      let args = [ l; lo; hi ] @ Option.to_list st in
      one (ExprStmt (call_builtin_ (BMethod ("erase_slice", true, true)) TNone loc args (List.init (List.length args) Fun.id)))
    | t -> error loc "del of a slice of a %s is not supported" (ty_name t))
  | A.Delete [ ({ desc = A.Subscript (d, k); _ } as t) ] -> (
    match (check_expr_ fs t).e with
    | Index (d', k') when (match d'.ty with TDict _ | TList _ -> true | _ -> false) ->
      ignore d; ignore k;
      one (ExprStmt (call_builtin_ DelItem TNone loc [ d'; k' ] [ 0; 1 ]))
    | _ -> error loc "del is supported only as del d[k] or del xs[i] yet")
  | A.Delete _ -> error loc "del is supported only as del d[k] or del xs[i] yet"
  | A.Import _ | A.ImportFrom _ -> error loc "imports inside functions are not supported"
  | A.FunctionDef f ->
    if f.decorators <> [] then error loc "decorators on a nested function are not supported";
    let a = f.fargs in
    if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None then
      error loc "a nested function with only plain parameters (no /, *, *args, **kwargs) is supported yet";
    let nargs = List.length a.args and ndefaults = List.length a.defaults in
    let params = List.mapi (fun i (x : A.arg) ->
        let t = match x.annotation with Some t -> ann_ty fs.menv t | None -> error x.aloc "parameter %s needs a type annotation" x.name in
        (* a default: a constant, the same value at every call (CPython evaluates it once) *)
        let pdefault =
          if i < nargs - ndefaults then None
          else begin
            let d = List.nth a.defaults (i - (nargs - ndefaults)) in
            let rec constant (e : A.expr) = match e.desc with
              | A.Constant _ -> true
              | A.UnaryOp (A.USub, x) -> constant x
              | A.Name n -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GConst _) -> true | _ -> false)
              | A.Attribute ({ desc = A.Name n; _ }, _) -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GEnum _) -> true | _ -> false)
              | _ -> false in
            if not (constant d) then error d.loc "a default value of a nested function must be a constant yet";
            Some (expect_ty d.loc ~target:t (check_expr fs ~expected:t d))
          end in
        { pname = x.name; pty = t; pdefault; pvar = new_var x.name t }) a.args in
    let ret = match f.returns with Some r -> ann_ty fs.menv r | None -> error loc "function %s needs a return annotation" f.fname in
    (* declared before its body: it may call itself (through its cell, set after it is made) *)
    let var = declare_var fs loc f.fname (TFunc (List.map (fun p -> p.pty) params, ret)) in
    let inner = closure_scope fs loc ~ret params f.body in
    let nonlocals = nonlocal_names f.body in
    List.iter (fun n ->
        if List.mem n inner.param_names then error loc "%s is a parameter and nonlocal" n;
        Hashtbl.remove inner.local_names n;
        if lookup_local fs n = None then
          error loc "nonlocal %s: no variable %s assigned before this function in an enclosing function" n n) nonlocals;
    inner.nonlocals <- nonlocals;
    let body = check_block inner f.body in
    let fn = make_closure fs inner f.fname loc params ret body in
    if List.memq var fn.captures then box fs loc var;
    if List.exists (fun p -> p.pdefault <> None) params then begin
      if assignments fs.body_ast f.fname > 1 then
        error loc "%s has default values and is assigned more than once: not supported yet" f.fname;
      fs.local_funcs <- (var.vid, params) :: fs.local_funcs
    end;
    one (Assign (var, mk (Closure fn) var.vty loc))
  | A.ClassDef _ -> error loc "nested classes are not supported"

(* What a condition narrows, where it holds and where it does not: `x is not None` of an
   optional local; isinstance(x, T) and `x is None` of a union local, to the one member left. *)
(* A suspension: yield, yield from or await as a statement, or as the whole value of an
   assignment to a name ([target]: the name, with its annotation when it is declared here),
   which takes what the generator was sent, the return value of the generator delegated to,
   or the awaited result. *)
and check_suspend fs loc (v : A.expr) (target : (A.loc * string * ty option) option) : stmt list =
  let one s = [ mk_stmt s loc ] in
  let coroutine = match fs.ret with TCoro _ -> true | _ -> false in
  let bind (got : ty) =
    match target with
    | None -> None
    | Some (tloc, n, ann) ->
      let want = match (ann, lookup_local fs n) with
        | Some t, _ -> t
        | None, Some x -> x.vty
        | None, None -> got in
      if not (equal_ty want got || (assignable ~target:want got && (match want with TUnion _ -> false | _ -> true))) then
        error tloc "this gives a %s, which %s cannot hold" (ty_name got) n;
      if want = TNone then error tloc "this gives None: assign it to nothing";
      Some (declare_var fs tloc n want)
  in
  match v.desc with
  | A.Yield y -> (
    if coroutine then error v.loc "yield in an async def (an async generator) is not supported";
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some t ->
      let x = match y with
        | None when t = TNone -> mk None_ TNone v.loc
        | None -> error v.loc "a bare yield in a generator of %s: yield a value" (ty_name t)
        | Some y -> expect_ty y.loc ~target:t (check_expr fs ~expected:t y) in
      let sent = match fs.ret with TGen (_, s, _) -> s | _ -> TNone in
      if target <> None && sent = TNone then
        error v.loc "this yield's value is what send() passes: annotate the generator Generator[Y, S, R]";
      one (Yield (x, bind sent)))
  | A.YieldFrom g -> (
    if coroutine then error v.loc "yield from in an async def is not supported: await the coroutine";
    match fs.gen_elt with
    | None -> error v.loc "yield outside a generator"
    | Some t ->
      let g' = check_expr fs g in
      let y, r = match g'.ty with
        | TIter y -> (y, TNone)
        | TGen (y, _, r) -> (y, r)
        | ty -> error g.loc "yield from a %s is not supported (only from a generator)" (ty_name ty) in
      if not (equal_ty y t) then
        error g.loc "yield from a generator of %s in a generator of %s is not supported yet" (ty_name y) (ty_name t);
      (match (fs.ret, g'.ty) with
       | TGen (_, s, _), TGen (_, s', _) when s <> TNone && not (equal_ty s s') ->
         error g.loc "yield from a generator sent %s in one sent %s is not supported yet" (ty_name s') (ty_name s)
       | TGen (_, s, _), TIter _ when s <> TNone ->
         error g.loc "yield from an Iterator in a generator sent %s: annotate the inner one Generator[Y, S, R]" (ty_name s)
       | _ -> ());
      one (YieldFrom (g', bind r)))
  | A.Await w ->
    if not coroutine then error v.loc "await outside an async def";
    let w' = check_expr fs w in
    let r = match w'.ty with
      | TCoro t -> t
      | TClass ({ chost = Some _; _ } as c) -> (
        match find_method c "__await__" with
        | Some { msig = { ret = TGen (_, _, t); _ }; _ } -> t
        | _ -> error w.loc "%s is not awaitable (its stub has no __await__)" c.cname)
      | t -> error w.loc "await of the type %s is not supported (only of a coroutine or a host awaitable)" (ty_name t) in
    one (Await (w', bind r))
  | _ -> assert false

and narrowings fs (c : expr) =
  (* a union local narrows to the members it may still hold: one is read as that member; more
     (or None alone) are kept as a TUnion of them, which only later tests read *)
  let to_members id = function
    | [] -> []
    | [ t ] when t <> TNone -> [ (id, t) ]
    | ts -> [ (id, TUnion ts) ] in
  let possible id ts = match List.assoc_opt id fs.narrowed with Some (TUnion us) -> us | _ -> ts in
  let split_in id ts ms =
    let ps = possible id ts in
    let inn p = List.exists (equal_ty p) ms in
    (to_members id (List.filter inn ps), to_members id (List.filter (fun p -> not (inn p)) ps)) in
  let split id ts m = split_in id ts [ m ] in
  match c.e with
  | IsNone (({ ty = TOptional t; _ } as x), is) when narrow_key x <> None ->
    let id = Option.get (narrow_key x) in
    if is then ([], [ (id, t) ]) else ([ (id, t) ], [])
  | IsNone (({ ty = TUnion ts; _ } as x), is) when narrow_key x <> None ->
    let none, other = split (Option.get (narrow_key x)) ts TNone in
    if is then (none, other) else (other, none)
  | IsInstance (({ ty = TUnion ts; _ } as x), k) when narrow_key x <> None -> split (Option.get (narrow_key x)) ts (List.nth ts k)
  | Or (({ e = IsInstance (({ ty = TUnion ts; _ } as x), _); _ } :: _) as xs)
    when narrow_key x <> None
         && List.for_all (fun (y : expr) -> match y.e with IsInstance (z, _) -> narrow_key z = narrow_key x | _ -> false) xs ->
    (* isinstance(x, (A, B)) *)
    let ms = List.map (fun (y : expr) -> match y.e with IsInstance (_, k) -> List.nth ts k | _ -> assert false) xs in
    split_in (Option.get (narrow_key x)) ts ms
  | Not x -> let a, b = narrowings fs x in (b, a)
  | And xs -> (List.concat_map (fun x -> fst (narrowings fs x)) xs, [])
  | Or xs -> ([], List.concat_map (fun x -> snd (narrowings fs x)) xs)
  | _ -> ([], [])

(* A block that never runs on past its end: it ends in return, raise, break or continue. *)
and exits (body : A.stmt list) =
  match List.rev body with
  | { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
  | { A.s = A.If (_, b, o); _ } :: _ -> exits b && exits o
  | _ -> false

(* A comprehension where an expression may appear: its loops and the hidden local they build. *)
and comp_expr fs ?expected (e : A.expr) =
  match comp_form e with
  | Some (kind, elts, gens) -> comp_of fs ?expected e.loc kind elts gens
  | None -> assert false

and comp_of fs ?expected loc kind elts gens =
  let pre, name = desugar_comp fs ~expected loc kind elts gens in
  let res = Hashtbl.find fs.vars name in
  mk (Comp (pre, res)) res.vty loc

(* A generator expression passed to a builtin that takes all its elements before doing
   anything else (sum, min, max, sorted, list, str.join): the list comprehension it gives. *)
and genexp_as_list (e : A.expr) =
  match e.desc with A.GeneratorExp (x, gens) -> { e with desc = A.ListComp (x, gens) } | _ -> e

(* any(it) and all(it): a loop that stops at the first true (false) element, as CPython
   stops taking elements; over a list or another iterable through a hidden variable. *)
and any_all fs loc which (args : A.expr list) kws =
  if kws <> [] then error loc "%s() takes no keyword arguments" which;
  let kind = if which = "any" then `Any else `All in
  match args with
  | [ { desc = A.GeneratorExp (x, gens); _ } ] -> comp_of fs loc kind [ x ] gens
  | [ it ] ->
    let v = A.mk (A.Name "_elt") it.loc in
    comp_of fs loc kind [ v ] [ { A.target = v; iter = it; ifs = [] } ]
  | _ -> error loc "%s() takes one argument" which

(* [elt for t in it if c ...]: the loops, written as for statements whose variables are the
   comprehension's own, appending to a hidden list; it is made empty first. Gives the
   statements and the list's name. *)
and desugar_comp fs ~expected (loc : A.loc) kind (elts : A.expr list) (gens : A.comprehension list) =
  let name = Printf.sprintf "_comp_%d_%d" loc.line loc.col in
  let result = ref None in
  let first = List.hd elts in
  let append = { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name "<comp>") first.loc, elts, [])) first.loc); sloc = loc } in
  (* any() and all() leave every loop at their answer: after an inner loop, the outer one
     breaks too *)
  let done_ = { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name "<compdone>") loc, [], [])) loc); sloc = loc } in
  let shortcut = (match kind with `Any | `All -> true | _ -> false) in
  let rec build = function
    | [] -> [ append ]
    | (g : A.comprehension) :: rest ->
      let inner = build rest in
      let inner = if rest <> [] && shortcut then inner @ [ done_ ] else inner in
      let guarded = List.fold_right (fun c b -> [ { A.s = A.If (c, b, []); sloc = loc } ]) g.ifs inner in
      [ { A.s = A.For (g.target, g.iter, guarded, []); sloc = loc } ] in
  let body = build gens in
  let saved_state = fs.comp_state and saved_scoped = fs.scoped in
  let elt_ty, val_ty = match (kind, expected) with
    | `List, Some (TList t) | `Set, Some (TSet t) -> (Some t, None)
    | `Dict, Some (TDict (k, v)) -> (Some k, Some v)
    | _ -> (None, None) in
  (* the list is made before the loops: its statement id comes first (placement goes by ids) *)
  let init_id = fresh_id () in
  Hashtbl.replace stmt_ids init_id loc;
  fs.comp_state <- Some { cs_result = result; cs_kind = kind; cs_elt = elt_ty; cs_val = val_ty; cs_name = name; cs_loc = loc };
  let stmts = Fun.protect ~finally:(fun () -> fs.comp_state <- saved_state; fs.scoped <- saved_scoped)
      (fun () -> check_block fs body) in
  let res = match !result with Some r -> r | None -> error loc "this comprehension has no element" in
  Hashtbl.replace fs.vars name res;
  fs.all_vars <- res :: fs.all_vars;
  let empty = match res.vty with
    | TBool -> mk (Bool (kind = `All)) TBool loc
    | TSet _ -> call_builtin_ SetLit res.vty loc [] []
    | TDict _ -> call_builtin_ DictLit res.vty loc [] []
    | _ -> mk (ListLit []) res.vty loc in
  ({ s = Assign (res, empty); id = init_id; sloc = loc } :: stmts, name)

(* Narrowings that survive a block: those of variables the block does not assign. *)
and kill_assigned fs narrowed (body : A.stmt list) =
  let names = assigned_names body in
  let narrowed = List.filter (fun (id, _) ->
      not (Hashtbl.fold (fun n () acc -> acc || (match lookup_local fs n with Some v -> v.vid = id | None -> false)) names false))
      narrowed in
  (* fields of those locals, and fields of the names assigned there *)
  let narrowed = Hashtbl.fold (fun n () acc -> match lookup_local fs n with Some v -> drop_var v.vid acc | None -> acc) names narrowed in
  List.fold_left (fun acc f -> drop_field f acc) narrowed (assigned_fields body)

(* The field names a body assigns (self.x = ..., p.y += ...). *)
and assigned_fields (body : A.stmt list) =
  let rec target (e : A.expr) =
    match e.desc with A.Attribute (_, f) -> [ f ] | A.Tuple es | A.List es -> List.concat_map target es | _ -> [] in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign (ts, _) -> List.concat_map target ts
      | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
      | A.For (t, _, b, o) -> target t @ assigned_fields (b @ o)
      | A.While (_, b, o) | A.If (_, b, o) -> assigned_fields (b @ o)
      | A.With (_, b) -> assigned_fields b
      | A.Try (b, hs, o, f) -> assigned_fields (b @ List.concat_map (fun (h : A.handler) -> h.hbody) hs @ o @ f)
      | _ -> []) body

and check_assign fs loc (target : A.expr) (value : A.expr) =
  let one s = [ mk_stmt s loc ] in
  match target.desc with
  | A.Name n ->
    let expected = Option.map (fun (v : var) -> v.vty) (lookup_local fs n) in
    let x = check_expr fs ?expected value in
    let var, x = assign_var fs loc n x in
    one (Assign (var, x))
  | A.Attribute (b, f) when is_self fs b && fs.in_init && (find_field (Option.get fs.self_cls) f = None) ->
    let c = Option.get fs.self_cls in
    let x = unwiden (check_expr fs value) in
    if x.ty = TNone then error loc "the type of self.%s is unknown: annotate it (self.%s: T | None = None)" f f;
    let fld = { fname = f; fty = x.ty; fdefault = None; floc = target.loc } in
    c.fields <- c.fields @ [ fld ];
    one (SetField (mk Self (TClass c) b.loc, c, fld, x))
  | A.Attribute (_, f) -> (
    let t = check_expr_ fs target in
    (* the field itself, not what a narrowing reads it as *)
    let t = match t.e with NotNone x | UnionGet (({ e = Field _; _ } as x), _) -> x | _ -> t in
    fs.narrowed <- drop_field f fs.narrowed;
    match t.e with
    | Field (obj, c, fld) ->
      if c.frozen then error loc "%s is frozen" c.cname;
      let fty = member_ty c fld.fty in
      let x = check_expr fs ~expected:fty value in
      let x = expect_ty value.loc ~target:fty x in
      one (SetField (obj, c, fld, x))
    | _ -> error loc "unsupported assignment target")
  | A.Subscript (v, { desc = A.Slice (lo, hi, st); _ }) -> (
    (* xs[a:b] = ys, xs[a:b:c] = ys: ys first, then xs and the bounds, as CPython evaluates them *)
    let l = check_expr fs v in
    match l.ty with
    | TList _ ->
      let lo = slice_bound fs lo and hi = slice_bound fs hi in
      let st = Option.map (fun (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; x) st in
      let x = expect_ty value.loc ~target:l.ty (check_expr fs ~expected:l.ty value) in
      let args = [ l; lo; hi ] @ Option.to_list st @ [ x ] in
      let n = List.length args in
      one (ExprStmt (call_builtin_ (BMethod ("set_slice", true, true)) TNone loc args ((n - 1) :: List.init (n - 1) Fun.id)))
    | TStr -> error loc "str is immutable"
    | t -> error loc "assigning to a slice of a %s is not supported" (ty_name t))
  | A.Subscript _ -> (
    let t = check_expr_ fs target in
    match t.e with
    | Index (l, i) when (match l.ty with TDict _ -> true | _ -> false) ->
      let x = check_expr fs ~expected:t.ty value in
      let x = expect_ty value.loc ~target:t.ty x in
      (* d[k] = v: v first, then d, then k *)
      one (ExprStmt (call_builtin_ DictSet TNone loc [ l; i; x ] [ 2; 0; 1 ]))
    | Index ({ ty = TStr; _ }, _) -> error loc "str is immutable"
    | Index (l, i) ->
      let x = check_expr fs ~expected:t.ty value in
      let x = expect_ty value.loc ~target:t.ty x in
      one (SetIndex (l, i, x))
    | _ -> error loc "unsupported assignment target")
  | A.Tuple names -> (
    let x = check_expr fs value in
    match x.ty with
    | TTuple ts when List.length ts = List.length names ->
      let ns = List.filter_map (fun (n : A.expr) -> match n.desc with A.Name n' -> Some n' | _ -> None) names in
      if List.length (List.sort_uniq compare ns) <> List.length ns then error loc "a name assigned twice in one unpacking is not supported";
      let vars =
        List.map2 (fun (n : A.expr) t ->
            match n.desc with
            | A.Name n' -> declare_var fs n.loc n' t
            | _ -> error n.loc "only names are supported when unpacking") names ts
      in
      one (Unpack (vars, x))
    | _ -> error loc "unpacking needs a tuple of %d values" (List.length names))
  | _ -> error loc "unsupported assignment target"

and base_exception menv = match Hashtbl.find menv.globals "BaseException" with GClass c -> c | _ -> assert false

(* -- function bodies -------------------------------------------------------------- *)

and assigned_names (body : A.stmt list) =
  let names = Hashtbl.create 16 in
  let rec target (e : A.expr) =
    match e.desc with
    | A.Name n -> Hashtbl.replace names n ()
    | A.Tuple es | A.List es -> List.iter target es
    | _ -> ()
  in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.Assign (ts, _) -> List.iter target ts
    | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
    | A.FunctionDef f -> Hashtbl.replace names f.fname ()
    | A.For (t, _, b, o) -> target t; List.iter stmt b; List.iter stmt o
    | A.While (_, b, o) | A.If (_, b, o) -> List.iter stmt b; List.iter stmt o
    | A.With (items, b) ->
      List.iter (fun (it : A.withitem) -> Option.iter target it.optional_vars) items;
      List.iter stmt b
    | A.Try (b, hs, o, f) ->
      List.iter stmt b;
      List.iter (fun (h : A.handler) -> List.iter stmt h.hbody) hs;
      List.iter stmt o;
      List.iter stmt f
    | _ -> ()
  in
  List.iter stmt body;
  names

and make_scope menv ~self_cls ~ret ~in_init ~gen_elt (params : param list) (body : A.stmt list) =
  let local_names = assigned_names body in
  let vars = Hashtbl.create 16 in
  List.iter (fun p -> Hashtbl.replace local_names p.pname (); Hashtbl.replace vars p.pname p.pvar) params;
  { menv; self_cls; ret; in_init; gen_elt; local_names; vars; scoped = []; narrowed = []; loops = 0;
    in_finally = false; handler = []; all_vars = List.map (fun p -> p.pvar) params;
    outer = None; captures = []; body_ast = body; param_names = List.map (fun p -> p.pname) params;
    comp_state = None; uses_self = false; nonlocals = []; local_funcs = [] }

(* [k] checked with the type parameters [tps] in scope; the context of the body being
   checked when this one began (ensure_fields checks an __init__ in the middle of another
   body) is restored after it. *)
and with_body_context menv (tps : A.type_param list) k =
  let saved = (!type_vars, !type_bounds, !cur_type_params, !narrowed_reads) in
  narrowed_reads := [];   (* each read is converted in its own statement *)
  type_vars := List.map (fun (t : A.type_param) -> t.tname) tps;
  type_bounds := type_param_bounds menv tps;
  cur_type_params := tps;
  Fun.protect k ~finally:(fun () ->
      let tv, tb, tp, nr = saved in
      type_vars := tv; type_bounds := tb; cur_type_params := tp; narrowed_reads := nr)

and check_method menv (c : cls) (m : meth) : stmt list =
  let fs = make_scope menv ~self_cls:(Some c) ~ret:m.msig.ret ~in_init:(m.mname = "__init__") ~gen_elt:None
      m.msig.params m.mast.body in
  if m.mname = "__init__" then init_shape c m.mast.body;
  let saved_class = !cur_class in
  cur_class := Some c;
  (* a generic method's type parameters, and its class's *)
  Fun.protect ~finally:(fun () -> cur_class := saved_class) (fun () ->
      with_body_context menv (c.tparams @ m.mast.type_params) (fun () -> check_block fs m.mast.body))

(* __init__ must give every object all its fields before anything can see it:
   a new field is assigned at the top level of __init__ (not under an if or a
   loop, where some objects would lack it), and until the last such assignment
   `self` is used only to read or write fields already assigned (no method calls,
   no passing it on, where a field could be read before it exists). *)
and init_shape (c : cls) (body : A.stmt list) =
  let rec base_fields (k : cls) = (match k.base with Some b -> base_fields b | None -> []) @ List.map (fun f -> f.fname) k.fields in
  let inherited = match c.base with Some b -> base_fields b | None -> [] in
  let is_super (s : A.stmt) = match s.s with
    | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, _, _); _ } -> true
    | _ -> false in
  (* the base's fields exist once super().__init__ ran (from the start when it does not call it:
     a base without an __init__ of its own) *)
  let super_at = List.find_index is_super body in
  let self_target (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name "self"; _ }, f) -> Some f | _ -> None in
  let top_fields = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) -> self_target t
      | _ -> None) body in
  (* index of the last top-level statement that assigns a new field *)
  let last = ref (-1) and seen = Hashtbl.create 8 in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) -> (
        match self_target t with
        | Some f when not (Hashtbl.mem seen f) -> Hashtbl.replace seen f (); last := i
        | _ -> ())
      | _ -> ()) body;
  let rec nested_assigns (s : A.stmt) =
    let blocks = match s.s with
      | A.If (_, a, b) | A.While (_, a, b) | A.For (_, _, a, b) -> [ a; b ]
      | A.With (_, a) -> [ a ]
      | A.Try (a, hs, b, f) -> (a :: List.map (fun (h : A.handler) -> h.hbody) hs) @ [ b; f ]
      | _ -> [] in
    List.iter (List.iter (fun (st : A.stmt) ->
        (match st.s with
         | A.Assign ([ t ], _) | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> (
           match self_target t with
           | Some f when not (List.mem f top_fields) && not (List.mem f inherited) ->
             error st.sloc "self.%s is assigned only on some paths: assign every field at the top level of __init__" f
           | _ -> ())
         | _ -> ());
        nested_assigns st)) blocks
  in
  List.iter nested_assigns body;
  let assigned = Hashtbl.create 8 in
  if super_at = None then List.iter (fun f -> Hashtbl.replace assigned f ()) inherited;
  (* up to the last new field, and up to super().__init__ *)
  (match super_at with Some k when k > !last -> last := k | _ -> ());
  let rec uses_self (e : A.expr) =
    match e.desc with
    | A.Attribute ({ desc = A.Name "self"; _ }, f) when Hashtbl.mem assigned f -> ()
    | A.Name "self" | A.Attribute ({ desc = A.Name "self"; _ }, _) ->
      error e.loc "self is used before every field is assigned: assign the fields first in __init__"
    | _ -> List.iter uses_self (sub_exprs e)
  in
  List.iteri (fun i (s : A.stmt) ->
      if i <= !last then begin
        match s.s with
        | A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _) -> (
          uses_self v;
          match self_target t with Some f -> Hashtbl.replace assigned f () | None -> uses_self t)
        | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, args, kws); _ } ->
          List.iter uses_self (args @ List.map (fun (k : A.keyword) -> k.value) kws);
          List.iter (fun f -> Hashtbl.replace assigned f ()) inherited
        | A.Expr { desc = A.Constant (A.Str _); _ } -> ()
        | _ -> List.iter uses_self (stmt_exprs s)
      end) body

(* The expressions directly inside an expression: all of them (a lambda's body and defaults,
   a comprehension's parts too). *)
and sub_exprs (e : A.expr) : A.expr list =
  let gens = List.concat_map (fun (g : A.comprehension) -> g.target :: g.iter :: g.ifs) in
  match e.desc with
  | A.BoolOp (_, xs) | A.List xs | A.Tuple xs | A.Set xs | A.JoinedStr xs -> xs
  | A.BinOp (a, _, b) | A.NamedExpr (a, b) | A.Subscript (a, b) -> [ a; b ]
  | A.UnaryOp (_, a) | A.Attribute (a, _) | A.Starred a | A.YieldFrom a | A.Await a -> [ a ]
  | A.IfExp (a, b, c) -> [ a; b; c ]
  | A.Compare (a, _, cs) -> a :: cs
  | A.Call (f, args, kws) -> (f :: args) @ List.map (fun (k : A.keyword) -> k.value) kws
  | A.FormattedValue (v, _, s) -> v :: Option.to_list s
  | A.Yield v -> Option.to_list v
  | A.Slice (a, b, c) -> List.filter_map Fun.id [ a; b; c ]
  | A.Dict (ks, vs) -> List.filter_map Fun.id ks @ vs
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> x :: gens gs
  | A.DictComp (k, v, gs) -> k :: v :: gens gs
  | A.Lambda (a, body) -> a.defaults @ List.filter_map Fun.id a.kw_defaults @ [ body ]
  | A.Constant _ | A.Name _ -> []

(* Every expression of a statement, nested statements included. *)
and stmt_exprs (s : A.stmt) : A.expr list =
  let b = List.concat_map stmt_exprs in
  match s.s with
  | A.Expr e -> [ e ]
  | A.Assign (ts, v) -> v :: ts
  | A.AugAssign (t, _, v) -> [ t; v ]
  | A.AnnAssign (t, _, v, _) -> t :: Option.to_list v
  | A.Return v -> Option.to_list v
  | A.Raise (x, y) -> Option.to_list x @ Option.to_list y
  | A.If (c, x, y) | A.While (c, x, y) -> (c :: b x) @ b y
  | A.For (t, it, x, y) -> (t :: it :: b x) @ b y
  | A.With (items, x) -> List.concat_map (fun (it : A.withitem) -> it.context_expr :: Option.to_list it.optional_vars) items @ b x
  | A.Try (x, hs, y, z) -> b x @ List.concat_map (fun (h : A.handler) -> b h.hbody) hs @ b y @ b z
  | A.Assert (x, y) -> x :: Option.to_list y
  | _ -> []

let check_function menv (f : func) : stmt list * var list =
  let fs = make_scope menv ~self_cls:None ~ret:f.fsig.ret ~in_init:false ~gen_elt:f.generator
      f.fsig.params f.fast.body in
  let body = with_body_context menv f.fast.type_params (fun () -> check_block fs f.fast.body) in
  (body, List.rev fs.all_vars)

(* -- declarations ----------------------------------------------------------------- *)

let docstring (body : A.stmt list) =
  match body with
  | { s = A.Expr { desc = A.Constant (A.Str s); _ }; _ } :: _ -> Some s
  | _ -> None

let rec contains_yield (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Yield _ | A.YieldFrom _; _ } -> true
      | A.Assign (_, { desc = A.Yield _ | A.YieldFrom _; _ }) | A.AnnAssign (_, _, Some { desc = A.Yield _ | A.YieldFrom _; _ }, _) -> true
      | A.Return (Some { desc = A.YieldFrom _; _ }) -> true
      | A.For (_, _, b, o) | A.While (_, b, o) | A.If (_, b, o) -> contains_yield b || contains_yield o
      | A.With (_, b) -> contains_yield b
      | A.Try (b, hs, o, f) ->
        contains_yield b || List.exists (fun (h : A.handler) -> contains_yield h.hbody) hs
        || contains_yield o || contains_yield f
      | _ -> false) body

(* A constant expression (folded from literals and other constants). *)
let rec const_expr menv (e : A.expr) : expr =
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  let rec pure (e : A.expr) =
    match e.desc with
    | A.Constant _ | A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _) -> true
    | A.Call ({ desc = A.Name n; _ }, [ a ], []) when fixed_of_name n <> None -> pure a   (* i32(3) *)
    | A.BinOp (a, _, b) -> pure a && pure b
    | A.UnaryOp (_, a) -> pure a
    | _ -> false
  in
  if not (pure e) then error e.loc "a module constant must be a constant expression";
  check_expr fs e

(* `other: object` of __eq__ (mypy wants object there): the class itself, the only type `==`
   compares it with *)
let eq_other_class : cls option ref = ref None

let rec signature ?(loc = A.no_loc) menv (f : A.funcdef) ~is_method : signature =
  match f.type_params with
  | [] -> plain_signature ~loc menv f ~is_method
  | tps ->
    let names = List.map (fun (t : A.type_param) -> t.tname) tps in
    let saved = !type_vars and saved_b = !type_bounds in
    type_vars := names @ saved;
    type_bounds := type_param_bounds menv tps @ saved_b;
    let s = Fun.protect ~finally:(fun () -> type_vars := saved; type_bounds := saved_b) (fun () -> plain_signature ~loc menv f ~is_method) in
    List.iter (fun p ->
        if p.pdefault <> None && has_type_var p.pty then
          error loc "a default value for %s, whose type has a type parameter, is not supported yet" p.pname) s.params;
    (* each must be inferred from the arguments: the C++ call names them all *)
    List.iter (fun (t : A.type_param) ->
        if not (List.exists (fun p -> mentions_var t.tname p.pty) s.params) then
          error t.tloc "%s appears in no parameter type, so a call could not infer it" t.tname) tps;
    s

and plain_signature ?(loc = A.no_loc) menv (f : A.funcdef) ~is_method : signature =
  let a = f.fargs in
  if a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> [] || a.kwarg <> None then
    error (match a.args with x :: _ -> x.aloc | [] -> A.no_loc) "only plain parameters are supported yet (no /, *, *args, **kwargs)";
  let args = if is_method then (match a.args with
      | { name = "self"; _ } :: rest -> rest
      | x :: _ -> error x.aloc "a method's first parameter must be self"
      | [] -> error loc "a method needs self") else a.args in
  let ndefaults = List.length a.defaults in
  let nargs = List.length args in
  let params =
    List.mapi (fun i (x : A.arg) ->
        let ty = match (x.annotation, !eq_other_class) with
          | Some { desc = A.Name "object"; _ }, Some c when f.fname = "__eq__" && i = 0 -> TClass c
          | Some t, _ -> ann_ty menv t
          | None, _ -> error x.aloc "parameter %s needs a type annotation" x.name in
        if ty = TNone then error x.aloc "a parameter of type None is not supported";
        let d = if i >= nargs - ndefaults then Some (List.nth a.defaults (i - (nargs - ndefaults))) else None in
        let pdefault = Option.map (fun d ->
            let x' = const_expr menv d in
            expect_ty d.A.loc ~target:ty x') d in
        { pname = x.name; pty = ty; pdefault; pvar = new_var x.name ty }) args
  in
  let ret =
    match f.returns with
    | Some r -> ann_ty menv r
    | None -> error loc "function %s needs a return annotation" f.fname
  in
  { params; ret }

(* Names a definition refers to (for reachability). *)
let rec names_in_expr acc (e : A.expr) =
  let go = names_in_expr acc in
  match e.desc with
  | A.Name n -> Hashtbl.replace acc n ()
  | A.Constant (A.Str s) -> (
    (* a string may be a forward-referencing annotation; one that does not parse names nothing *)
    match parse_string_annotation e.loc s with
    | x -> go x
    | exception Syntax.Diag.Error _ -> ())
  | A.BoolOp (_, es) | A.List es | A.Tuple es | A.Set es | A.JoinedStr es -> List.iter go es
  | A.BinOp (a, _, b) | A.NamedExpr (a, b) | A.Subscript (a, b) -> go a; go b
  | A.Attribute (a, _) ->
    (* module.name: what an import names *)
    Option.iter (fun d -> Hashtbl.replace acc d ()) (dotted_name e);
    go a
  | A.UnaryOp (_, a) | A.Starred a | A.YieldFrom a | A.Await a -> go a
  | A.IfExp (a, b, c) -> go a; go b; go c
  | A.Compare (a, _, cs) -> go a; List.iter go cs
  | A.Call (f, args, kws) -> go f; List.iter go args; List.iter (fun (k : A.keyword) -> go k.value) kws
  | A.FormattedValue (v, _, s) -> go v; Option.iter go s
  | A.Yield v -> Option.iter go v
  | A.ListComp (x, cs) | A.SetComp (x, cs) | A.GeneratorExp (x, cs) ->
    go x; List.iter (fun (c : A.comprehension) -> go c.iter; List.iter go c.ifs) cs
  | A.DictComp (k, v, cs) ->
    go k; go v; List.iter (fun (c : A.comprehension) -> go c.iter; List.iter go c.ifs) cs
  | A.Dict (ks, vs) -> List.iter (Option.iter go) ks; List.iter go vs
  | A.Slice (a, b, c) -> Option.iter go a; Option.iter go b; Option.iter go c
  | A.Lambda (_, b) -> go b
  | A.Constant _ -> ()

let rec names_in_stmt acc (s : A.stmt) =
  let e = names_in_expr acc and b = List.iter (names_in_stmt acc) in
  let args (a : A.arguments) =
    List.iter (fun (x : A.arg) -> Option.iter e x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs);
    List.iter e a.defaults
  in
  match s.s with
  | A.FunctionDef f -> args f.fargs; Option.iter e f.returns; List.iter e f.decorators; b f.body
  | A.ClassDef c -> List.iter e c.bases; List.iter e c.cdecorators; b c.cbody
  | A.Return v -> Option.iter e v
  | A.Delete ts -> List.iter e ts
  | A.Assign (ts, v) -> List.iter e ts; e v
  | A.AugAssign (t, _, v) -> e t; e v
  | A.AnnAssign (t, a, v, _) -> e t; e a; Option.iter e v
  | A.For (t, it, x, y) -> e t; e it; b x; b y
  | A.While (t, x, y) | A.If (t, x, y) -> e t; b x; b y
  | A.With (items, x) ->
    List.iter (fun (it : A.withitem) -> e it.context_expr; Option.iter e it.optional_vars) items; b x
  | A.Raise (x, y) -> Option.iter e x; Option.iter e y
  | A.Try (x, hs, y, z) ->
    b x; List.iter (fun (h : A.handler) -> Option.iter e h.htype; b h.hbody) hs; b y; b z
  | A.Assert (x, y) -> e x; Option.iter e y
  | A.Expr x -> e x
  | _ -> ()

let def_name (s : A.stmt) =
  match s.s with
  | A.FunctionDef f -> Some f.fname
  | A.ClassDef c -> Some c.cname
  | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Some n
  | A.Assign ([ { desc = A.Name n; _ } ], _) -> Some n
  | _ -> None

let is_main_guard (s : A.stmt) =
  match s.s with
  | A.If ({ desc = A.Compare ({ desc = A.Name "__name__"; _ }, [ A.Eq ], [ { desc = A.Constant (A.Str "__main__"); _ } ]); _ },
          [ { s = A.Expr { desc = A.Call ({ desc = A.Name main; _ }, [], []); _ }; _ } ], []) -> Some main
  | _ -> None

let builtin_class name base =
  { cname = name; cloc = A.no_loc; cbuiltin = true; chost = None; base; dataclass = false; frozen = false;
    value = false; fields = []; methods = []; fields_done = true; decorators = []; doc = None;
    printed = false; compared = false; host_export = false; cmod = ""; two_phase = false; tparams = []; targs = []; origin = None }

(* What an async def yields to the task running it: the host awaitable it waits on
   (snakehead::Awaitable, SPEC.md 9.4 C6). *)
let awaitable_cls = builtin_class "Awaitable" None

(* A function with a yield is a generator, of the element type its annotation gives; an
   async def is a coroutine, which yields what it waits on and returns its annotated result
   (its call gives a Coroutine[None, None, T]). *)
let generator_of loc (f : A.funcdef) (fsig : signature) =
  if (f.is_async || contains_yield f.body) && f.type_params <> [] then
    error loc "generic generators and coroutines are not supported yet";
  if f.is_async then begin
    if contains_yield f.body then error loc "async generators (yield in an async def) are not supported";
    ({ fsig with ret = TCoro fsig.ret }, Some (TClass awaitable_cls))
  end
  else if contains_yield f.body then
    match fsig.ret with
    | TIter t | TGen (t, _, _) -> (fsig, Some t)
    | _ -> error loc "a generator must be annotated -> Iterator[T] or Generator[Y, S, R]"
  else (fsig, None)

(* -- host API stubs (.pyi from snakehead stubgen) -------------------------------------- *)

let decorator_name (d : A.expr) =
  match d.desc with
  | A.Name n -> Some (n, [])
  | A.Call ({ desc = A.Name n; _ }, args, []) -> Some (n, args)
  | _ -> None

let cpp_name loc (ds : A.expr list) =
  match
    List.find_map (fun d ->
        match decorator_name d with
        | Some ("cpp", [ { desc = A.Constant (A.Str q); _ } ]) -> Some q
        | _ -> None) ds
  with
  | Some q -> q
  | None -> error loc "a stub definition needs @cpp(\"C++ name\")"

let has_decorator name (ds : A.expr list) =
  List.exists (fun d -> match decorator_name d with Some (n, _) -> n = name | None -> false) ds

(* The names a stub module defines, and where its C++ comes from. *)
let unusable : (string, string) Hashtbl.t = Hashtbl.create 8   (* "module.name" -> why *)

let stub_cache : (string, (string, global) Hashtbl.t * host_import) Hashtbl.t = Hashtbl.create 4

(* A stub is loaded once in a program: modules importing one host class share its record. *)
let rec load_stub (spec : Project.stubspec) =
  match Hashtbl.find_opt stub_cache spec.output with
  | Some r -> r
  | None -> let r = load_stub_ spec in Hashtbl.replace stub_cache spec.output r; r

and load_stub_ (spec : Project.stubspec) : (string, global) Hashtbl.t * host_import =
  let file = spec.output in
  if not (Sys.file_exists file) then failwith (file ^ " does not exist: run snakehead stubgen");
  let m = Syntax.Parse.module_ (Syntax.Parse.read_file file) in
  let globals = Hashtbl.create 16 in
  let senv = { globals; defs = Hashtbl.create 1; reachable = Hashtbl.create 1 } in
  let origin = ref None in
  (* classes first, so that signatures can name them; Callable for function values passed to
     the host *)
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some ("collections.abc" | "typing"), names, 0) ->
        List.iter (fun (a : A.alias) -> if a.aname = "Callable" then Hashtbl.replace globals "Callable" (GTyping "Callable")) names
      | A.ClassDef c ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; chost = Some (cpp_name s.sloc c.cdecorators);
                                                      cloc = s.sloc } in
        Hashtbl.replace globals c.cname (GClass cls)
      | _ -> ()) m.body;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c ->
        let cls = match Hashtbl.find globals c.cname with GClass k -> k | _ -> assert false in
        (match c.bases with
         | [ { desc = A.Name b; loc } ] -> (
           match Hashtbl.find_opt globals b with
           | Some (GClass bc) -> cls.base <- Some bc
           | _ -> error loc "unknown base class %s in %s" b file)
         | _ -> ());
        List.iter (fun (st : A.stmt) ->
            match st.s with
            | A.FunctionDef f -> (
              match signature ~loc:st.sloc senv f ~is_method:true with
              | exception Syntax.Diag.Error _ -> ()   (* types snakehead does not support yet *)
              | msig ->
                cls.methods <- cls.methods @ [ { mname = f.fname; mcls = cls; msig; mbody = []; mloc = st.sloc; mdoc = None;
                                                 mast = f; mraises = []; mfaults = true;
                                                 mvirtual = has_decorator "virtual" f.decorators; moverrides = [];
                                                 mrealtime = None; munsafe = None } ])
            | _ -> ()) c.cbody
      | A.FunctionDef f -> (
        match signature ~loc:s.sloc senv f ~is_method:false with
        | exception Syntax.Diag.Error (_, why) -> Hashtbl.replace unusable (spec.module_name ^ "." ^ f.fname) why
        | fsig ->
          let ext = { cpp = cpp_name s.sloc f.decorators; reenters = has_decorator "reenters" f.decorators;
                      allocates = has_decorator "allocates" f.decorators } in
          Hashtbl.replace globals f.fname
            (GFunc { name = f.fname; fsig; body = []; floc_ = s.sloc; fdoc = None; fast = f; generator = None; locals = [];
                     raises = []; faults = true; extern = Some ext;
                     realtime = None; unsafe = None; captures = []; captures_self = None; fmod = "" }))
      | A.AnnAssign ({ desc = A.Name "__cpp_module__"; _ }, _, Some { desc = A.Constant (A.Str n); _ }, _) ->
        origin := Some (HostModule n)
      | A.AnnAssign ({ desc = A.Name "__cpp_header__"; _ }, _, Some { desc = A.Constant (A.Str h); _ }, _) ->
        let header = match spec.header with Some h' -> h' | None -> Filename.concat (Filename.dirname file) h in
        origin := Some (HostHeader header)
      | _ -> ()) m.body;
  match !origin with
  | Some o -> (globals, o)
  | None -> error A.no_loc "%s names neither __cpp_module__ nor __cpp_header__" file

(* -- the whole module ------------------------------------------------------------- *)

(* What CPython runs when it imports the module, of every definition (reachable
   or not): module-level statements, class bodies, decorators, defaults. Only
   definitions, constants and pure values are allowed there. *)
let rec pure_expr (e : A.expr) =
  match e.desc with
  | A.Constant _ | A.Name _ -> true
  | A.BinOp (a, _, b) -> pure_expr a && pure_expr b
  | A.UnaryOp (_, a) -> pure_expr a
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when fixed_of_name n <> None -> pure_expr a   (* i32(3): checked *)
  | A.List xs | A.Tuple xs -> List.for_all pure_expr xs
  | A.Attribute (a, _) -> pure_expr a
  | A.Subscript (a, b) -> pure_expr a && pure_expr b
  | A.BoolOp (_, xs) -> List.for_all pure_expr xs
  | _ -> false

(* @realtime (from snakehead): a claim checked by the effects pass, not run at import time *)
let is_realtime (d : A.expr) = match d.desc with A.Name "realtime" -> true | _ -> false

let realtime_claim menv what (ds : A.expr list) =
  match ds with
  | [] -> None
  | [ ({ desc = A.Name "realtime"; _ } as d) ] -> (
    match Hashtbl.find_opt menv.globals "realtime" with
    | Some (GTyping "realtime") -> Some d.loc
    | _ -> error d.loc "@realtime needs `from snakehead import realtime`")
  | d :: _ -> error d.loc "%s decorators other than @realtime are not supported yet" what

let module_shape (body : A.stmt list) =
  let known_decorator (d : A.expr) =
    match d.desc with
    | A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, [], _) -> ()
    | _ -> error d.loc "this decorator would run at import time; only @dataclass is supported"
  in
  let defaults (f : A.funcdef) =
    List.iter (fun (d : A.expr) -> if not (pure_expr d) then error d.loc "a default value must be a constant") f.fargs.defaults;
    List.iter (fun d -> match d with Some (d : A.expr) when not (pure_expr d) -> error d.loc "a default value must be a constant" | _ -> ())
      f.fargs.kw_defaults
  in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> ()
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.FunctionDef f ->
        List.iter (fun d -> if not (is_realtime d) then error d.A.loc "function decorators are not supported yet") f.decorators;
        defaults f
      | A.ClassDef c ->
        List.iter known_decorator c.cdecorators;
        let enum = match c.bases with [ { desc = A.Name ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag"); _ } ] -> true | _ -> false in
        List.iteri (fun j (st : A.stmt) ->
            match st.s with
            | A.Expr { desc = A.Constant (A.Str _); _ } when j = 0 -> ()
            | A.Assign ([ { desc = A.Name _; _ } ], _) when enum -> ()   (* members: checked by enum_decl *)
            | A.Pass -> ()
            | A.AnnAssign (_, _, None, _) -> ()
            | A.AnnAssign (_, _, Some v, _) -> if not (pure_expr v) then error v.loc "a field default must be a constant"
            | A.FunctionDef f ->
              (* an Enum's static and class methods and properties: their decorators are known *)
              let known (d : A.expr) = enum && (match d.desc with A.Name ("staticmethod" | "classmethod" | "property") -> true | _ -> false) in
              List.iter (fun d -> if not (is_realtime d) && not (known d) then error d.A.loc "method decorators are not supported yet") f.decorators;
              defaults f
            | _ -> error st.sloc "this statement in a class body would run at import time; it is not supported") c.cbody
      | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) ->
        if not (pure_expr v) then error v.loc "a module-level value must be a constant expression"
      | A.If _ when is_main_guard s <> None -> ()
      | _ -> error s.sloc "statements at module level are not supported (only imports, definitions, constants and the main guard)") body

(* -- Enums ---------------------------------------------------------------------------- *)

let is_enum_class menv (c : A.classdef) =
  match c.bases with
  | [ { desc = A.Name b; _ } ] -> (
    match Hashtbl.find_opt menv.globals b with
    | Some (GTyping ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag")) -> true
    | _ -> false)
  | _ -> false

(* class Color(Enum): RED = 1 ... Members are int or str literals, or auto() (the
   previous int value plus one, from 1; in a StrEnum the member's name in lower case; in a
   Flag the next power of two); a Flag's may also combine earlier members (RW = R | W). A
   name with an earlier member's value is an alias of it. Its methods come back as
   definitions, checked as functions later, with their kind. *)
let enum_decl menv (c : A.classdef) (s : A.stmt) : enum_ * (A.stmt * string) list =
  if c.keywords <> [] then error s.sloc "class keywords are not supported";
  List.iter (fun (d : A.expr) -> error d.loc "decorators on an Enum are not supported yet") c.cdecorators;
  let ekind = match c.bases with
    | [ { desc = A.Name b; _ } ] -> (
      match Hashtbl.find_opt menv.globals b with
      | Some (GTyping "IntEnum") -> EIntEnum
      | Some (GTyping "StrEnum") -> EStrEnum
      | Some (GTyping "Flag") -> EFlag
      | Some (GTyping "IntFlag") -> EIntFlag
      | _ -> EPlain)
    | _ -> EPlain in
  let flag = ekind = EFlag || ekind = EIntFlag in
  let methods = ref [] in
  let members = ref [] and aliases = ref [] in
  let last_int = ref 0L in
  List.iteri (fun i (st : A.stmt) ->
      match st.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Pass -> ()
      | A.Assign ([ { desc = A.Name n; loc } ], v) ->
        if n <> "" && n.[0] = '_' then error loc "Enum members starting with _ are not supported";
        let rec flag_value (e : A.expr) =
          (* R | W of earlier members, or ints *)
          match e.desc with
          | A.BinOp (a, A.BitOr, b) -> (
            match (flag_value a, flag_value b) with Some x, Some y -> Some (Int64.logor x y) | _ -> None)
          | A.Name m -> (
            match List.assoc_opt m !members with
            | Some (EInt k) -> Some k
            | _ -> Option.map (fun k -> match snd (List.nth !members k) with EInt x -> x | EStr _ -> 0L) (List.assoc_opt m !aliases))
          | A.Constant (A.Int t) -> Int64.of_string_opt t
          | _ -> None in
        let value =
          match v.desc with
          | A.Constant (A.Str x) -> EStr x
          | A.Call ({ desc = A.Name "auto"; _ }, [], []) when Hashtbl.find_opt menv.globals "auto" = Some (GTyping "auto") ->
            if ekind = EStrEnum then EStr (String.lowercase_ascii n)
            else if flag then begin
              (* the power of two above every value so far *)
              let top = List.fold_left (fun acc (_, x) -> match x with EInt k -> max acc k | EStr _ -> acc) 0L !members in
              let rec next p = if Int64.compare p top > 0 then p else next (Int64.shift_left p 1) in
              EInt (next 1L)
            end
            else EInt (Int64.add !last_int 1L)
          | _ when flag && flag_value v <> None -> EInt (Option.get (flag_value v))
          | _ -> (
            let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
            let x = (try Some (check_expr fs v) with Syntax.Diag.Error _ -> None) in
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
          | [ { desc = A.Name (("staticmethod" | "classmethod" | "property") as k); _ } ] -> k
          | d :: _ -> error d.loc "this decorator on an Enum's method is not supported" in
        if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then begin
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then
            error st.sloc "%s in an Enum is not supported yet (__str__ and __repr__ are)" f.fname;
          if kind <> "method" || List.length f.fargs.args <> 1 || (match f.returns with Some { desc = A.Name "str"; _ } -> false | _ -> true) then
            error st.sloc "%s must be `def %s(self) -> str`" f.fname f.fname
        end;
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
  ({ ename = c.cname; eloc = s.sloc; members = !members; edoc = docstring c.cbody; ekind; emethods = []; emod = !cur_mod;
     ealiases = !aliases; estatics = []; eprops = []; estr = None; erepr = None }, !methods)

(* _x and __x are private; dunder names (__init__) are protocol, not private. *)
(* _x and __x are private; dunder names (__init__) are protocol, not private. *)
let is_private n =
  let k = String.length n in
  k > 0 && n.[0] = '_' && not (k > 4 && String.sub n 0 2 = "__" && String.sub n (k - 2) 2 = "__")

(* Each checked module's names (by C++ module name), for the modules importing it. *)
let module_globals : (string, (string, global) Hashtbl.t) Hashtbl.t = Hashtbl.create 8

(* The built-in exception classes: one pair for the whole program. *)
let base_exc = builtin_class "BaseException" None
let exc = builtin_class "Exception" (Some base_exc)
let generator_exit = builtin_class "GeneratorExit" (Some base_exc)
let stop_iteration = builtin_class "StopIteration" (Some exc)
(* the tasks' exceptions (SPEC.md 9.4 C6, D6), from the support package: `from snakehead import TaskFailed` *)
let task_failed = builtin_class "TaskFailed" (Some exc)
let task_cancelled = builtin_class "TaskCancelled" (Some exc)

let () =
  Effects.builtin_exc := (function
      | "StopIteration" -> stop_iteration
      | "TaskFailed" -> task_failed
      | "TaskCancelled" -> task_cancelled
      | n -> failwith n)

(* [bindings]: names other modules of the program give it (`from m import x`, and `m.x`
   rewritten as the name "m.x" by the loader); [roots]: for a module other than the program's
   first, the names of it that the program reaches (its main guard does not run); [imports]:
   the modules it imports. *)
let check_module ~mod_name ~file ~source ?(stubs : Project.stubspec list = []) ?(bindings = []) ?roots ?(imports = [])
    ?(imported = []) (m : A.module_) : module_ =
  Hashtbl.reset in_progress;
  enter_mod mod_name;
  let globals = Hashtbl.create 32 and defs = Hashtbl.create 32 and reachable = Hashtbl.create 32 in
  let menv = { globals; defs; reachable } in
  Hashtbl.replace module_globals mod_name globals;
  Hashtbl.replace globals "BaseException" (GClass base_exc);
  Hashtbl.replace globals "Exception" (GClass exc);
  Hashtbl.replace globals "GeneratorExit" (GClass generator_exit);
  Hashtbl.replace globals "StopIteration" (GClass stop_iteration);
  List.iter (fun (n, g) -> Hashtbl.replace globals n g) bindings;
  let main = ref None in
  let all = ref None in
  let host_imports = ref [] in
  let doc = docstring m.body in
  let stub_for n = List.find_opt (fun (sp : Project.stubspec) -> sp.module_name = n) stubs in
  (* imports and the definitions *)
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import names ->
        List.iter (fun (a : A.alias) ->
            let r = match a.aname with
              | "random" -> MRandom | "math" -> MMath | "sys" -> MSys | "time" -> MTime
              | n ->
                if stub_for n <> None then error a.alias_loc "import %s: write `from %s import name` for a host API" n n
                else error a.alias_loc "import %s: only math, random, sys, time and host APIs (stubs in snakehead.build) can be imported, besides the program's own modules (no %s.py beside it)" n n in
            Hashtbl.replace globals (Option.value a.asname ~default:a.aname) (GModule r)) names
      | A.ImportFrom (Some modname, names, 0) when stub_for modname <> None ->
        let sglobals, origin = load_stub (Option.get (stub_for modname)) in
        if not (List.mem origin !host_imports) then host_imports := !host_imports @ [ origin ];
        List.iter (fun (a : A.alias) ->
            match Hashtbl.find_opt sglobals a.aname with
            | Some g -> Hashtbl.replace globals (Option.value a.asname ~default:a.aname) g
            | None -> (
              match Hashtbl.find_opt unusable (modname ^ "." ^ a.aname) with
              | Some why -> error a.alias_loc "%s.%s cannot be used yet: %s" modname a.aname why
              | None -> error a.alias_loc "the host API %s has no %s" modname a.aname)) names
      | A.ImportFrom (Some modname, names, 0) ->
        List.iter (fun (a : A.alias) ->
            let ok = match (modname, a.aname) with
              | "collections.abc", "Callable" | "typing", "Callable"
              | "dataclasses", "dataclass" | "typing", "Final" | ("collections.abc" | "typing"), ("Iterator" | "Generator" | "Coroutine")
              | "types", "TracebackType" | "snakehead", ("realtime" | "TaskFailed" | "TaskCancelled")
              | "enum", ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag" | "auto") -> true
              | "snakehead", n -> fixed_of_name n <> None || wrap_of_name n <> None
              | _ -> false in

            if modname = "enum" && not ok then
              error a.alias_loc "from enum import %s is not supported yet (only Enum, IntEnum, StrEnum, Flag, IntFlag and auto)" a.aname;
            if not ok || a.asname <> None then begin
              let builtin = List.mem (List.hd (String.split_on_char '.' modname)) [ "math"; "random"; "sys"; "time"; "typing"; "dataclasses"; "collections"; "enum"; "types"; "snakehead" ] in
              if builtin then error a.alias_loc "from %s import %s is not supported (a host API needs its stub in snakehead.build)" modname a.aname
              else error a.alias_loc "from %s import %s: no module %s beside the program, and no host API stub for it in snakehead.build" modname a.aname modname
            end;
            Hashtbl.replace globals a.aname
              (match (modname, a.aname) with
               | "snakehead", "TaskFailed" -> GClass task_failed
               | "snakehead", "TaskCancelled" -> GClass task_cancelled
               | _ -> GTyping a.aname)) names
      | A.ImportFrom _ -> error s.sloc "relative imports are not supported"
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Assign ([ { desc = A.Name "__all__"; _ } ], { desc = A.List xs | A.Tuple xs; _ }) ->
        all := Some (List.map (fun (x : A.expr) ->
            match x.desc with A.Constant (A.Str n) -> n | _ -> error x.loc "__all__ must list names as strings") xs)
      | _ -> (
        match is_main_guard s with
        | Some name -> if roots = None then main := Some (name, s.sloc)
        | None -> (
          match def_name s with
          | Some n -> Hashtbl.replace defs n s
          | None -> ()))) m.body;
  (* nothing may run at import time that the compiled program would skip *)
  module_shape m.body;
  (* public names: __all__, or those not starting with _ *)
  let public n = match !all with Some names -> List.mem n names | None -> not (is_private n) in
  (match !all with
   | Some names ->
     List.iter (fun n -> if not (Hashtbl.mem defs n || List.mem n imported) then error A.no_loc "__all__ names %s, which is not defined" n) names
   | None -> ());
  (* reachability from the roots: main, or (a module a host drives) the public names *)
  let roots =
    match (roots, !main) with
    | Some rs, _ -> rs
    | None, Some (name, _) -> [ name ]
    | None, None -> List.filter public (Hashtbl.fold (fun k _ acc -> k :: acc) defs [])
  in
  let rec visit n =
    if Hashtbl.mem defs n && not (Hashtbl.mem reachable n) then begin
      Hashtbl.replace reachable n ();
      let acc = Hashtbl.create 16 in
      names_in_stmt acc (Hashtbl.find defs n);
      Hashtbl.iter (fun k () -> visit k) acc
    end
  in
  List.iter (fun r -> if not (Hashtbl.mem defs r) then error A.no_loc "entry %s is not defined" r; visit r) roots;
  let ordered = List.filter (fun (s : A.stmt) ->
      match def_name s with Some n -> Hashtbl.mem reachable n && Hashtbl.find defs n == s | None -> false) m.body in
  (* Enums, then classes, so that annotations can name them *)
  let enum_methods = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when is_enum_class menv c ->
        let en, ms = enum_decl menv c s in
        Hashtbl.replace globals c.cname (GEnum en);
        Some (en, ms)
      | _ -> None) ordered in
  let classes = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when not (is_enum_class menv c) ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; cloc = s.sloc; fields_done = false;
                                                      doc = docstring c.cbody; cmod = mod_name; tparams = c.ctype_params } in
        List.iter (fun (t : A.type_param) ->
            if t.tbound <> None then error t.tloc "bounds on a generic class's type parameters are not supported yet") c.ctype_params;
        Hashtbl.replace globals c.cname (GClass cls);
        Some (cls, c, s)
      | _ -> None) ordered in
  List.iter (fun (cls, (c : A.classdef), (s : A.stmt)) ->
      if c.keywords <> [] then error s.sloc "class keywords (metaclasses) are not supported";
      (match c.bases with
       | [] -> ()
       | [ { desc = A.Name b; loc } ] -> (
         match Hashtbl.find_opt globals b with
         | Some (GClass bc) ->
           let rec reaches (k : cls) = k == cls || (match k.base with Some x -> reaches x | None -> false) in
           if reaches bc then error loc "%s cannot derive from itself" cls.cname;
           cls.base <- Some bc
         | _ -> error loc "unknown base class %s" b)
       | [ { desc = A.Subscript _; loc } ] -> error loc "deriving from a generic class is not supported yet"
       | _ -> error s.sloc "multiple inheritance is not supported");
      (match (cls.tparams, cls.base) with
       | _ :: _, _ when cls.frozen -> error s.sloc "a frozen generic dataclass is not supported yet"
       | _ -> ());
      List.iter (fun (d : A.expr) ->
          cls.decorators <- cls.decorators @ [ d.loc ];
          match d.desc with
          | A.Name "dataclass" -> cls.dataclass <- true
          | A.Call ({ desc = A.Name "dataclass"; _ }, [], kws) ->
            cls.dataclass <- true;
            List.iter (fun (k : A.keyword) ->
                match (k.arg, k.value.desc) with
                | Some "frozen", A.Constant (A.Bool b) -> cls.frozen <- b
                | _ -> error k.kloc "only @dataclass(frozen=True) is supported") kws
          | _ -> error d.loc "unsupported class decorator") c.cdecorators) classes;
  (* constants *)
  List.iter (fun (s : A.stmt) ->
      let define n v =
        let x = unwiden (const_expr menv v) in   (* X: Final = i32(3): an i32 *)
        let k = { kname = n; kty = x.ty; kvalue = x; kint = (if x.ty = TInt then const_value x else None); kmod = mod_name } in
        Hashtbl.replace globals n (GConst k)
      in
      match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some v, _) -> define n v
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) | A.Assign ([ { desc = A.Name n; _ } ], _) ->
        error s.sloc "module variable %s: only constants (NAME: Final = ...) are supported yet" n
      | _ -> ()) ordered;
  (* generator and async methods: each is the generator function Class_method (self first),
     which the method calls *)
  let gen_methods = ref [] in
  (* dataclass fields, method and function signatures *)
  List.iter (fun (cls, (c : A.classdef), (_ : A.stmt)) ->
      (* a generic class's type parameters are in scope in its fields and methods *)
      type_vars := List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
      cur_class := Some cls;
      Fun.protect ~finally:(fun () -> type_vars := []; cur_class := None) @@ fun () ->
      List.iteri (fun i (s : A.stmt) ->
          match s.s with
          | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
          | A.Pass -> ()
          | A.AnnAssign ({ desc = A.Name f; loc }, ann, d, _) ->
            if not cls.dataclass then error s.sloc "class-level fields are supported only in dataclasses yet";
            let ty = ann_ty menv ann in
            let fdefault = Option.map (fun d -> let x = const_expr menv d in expect_ty d.A.loc ~target:ty x) d in
            cls.fields <- cls.fields @ [ { fname = f; fty = ty; fdefault; floc = loc } ]
          | A.FunctionDef f ->
            let mrealtime = realtime_claim menv "method" f.decorators in
            eq_other_class := Some cls;
            let msig = Fun.protect ~finally:(fun () -> eq_other_class := None) (fun () -> signature ~loc:s.sloc menv f ~is_method:true) in
            let mdoc = docstring f.body in
            let msig, f =
              if contains_yield f.body || f.is_async then begin
                let gname = cls.cname ^ "_" ^ f.fname in
                if cls.tparams <> [] then error s.sloc "generator and async methods of a generic class are not supported yet";
                if Hashtbl.mem globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
                if f.fargs.kwonlyargs <> [] || f.fargs.posonlyargs <> [] then
                  error s.sloc "keyword-only and positional-only parameters of a generator method are not supported yet";
                gen_methods := !gen_methods @ [ (cls, s, f, gname) ];
                let names = List.map (fun (a : A.arg) -> A.mk (A.Name a.name) s.sloc) f.fargs.args in
                let call = A.mk (A.Call (A.mk (A.Name gname) s.sloc, names, [])) s.sloc in
                ((if f.is_async then { msig with ret = TCoro msig.ret } else msig),
                 { f with body = [ { A.s = A.Return (Some call); sloc = s.sloc } ]; is_async = false })
              end else (msig, f) in
            if List.mem f.fname [ "__str__"; "__repr__" ] && (msig.params <> [] || msig.ret <> TStr) then
              error s.sloc "%s must be `def %s(self) -> str`" f.fname f.fname;
            if f.fname = "__post_init__" && not cls.dataclass then error s.sloc "__post_init__ outside a dataclass is never called";
            if f.fname = "__post_init__" && (msig.params <> [] || msig.ret <> TNone) then
              error s.sloc "__post_init__ must be `def __post_init__(self) -> None`";
            if f.fname = "__post_init__" && cls.frozen then error s.sloc "__post_init__ in a frozen dataclass is not supported yet";
            if f.fname = "__eq__" && (List.length msig.params <> 1 || msig.ret <> TBool) then
              error s.sloc "__eq__ must be `def __eq__(self, other: object) -> bool`";
            if f.fname = "__hash__" && (msig.params <> [] || msig.ret <> TInt) then
              error s.sloc "__hash__ must be `def __hash__(self) -> int`";
            if f.fname = "__init__" && (match f.returns with Some { desc = A.Constant A.None_; _ } -> false | _ -> true) then
              error s.sloc "__init__ must be annotated -> None";
            if f.fname = "__enter__" && List.length f.fargs.args <> 1 then error s.sloc "__enter__ takes only self";
            (* CPython calls __del__ when the last reference goes; compiled objects are freed by
               the collector, which runs no user code (specification 5) *)
            if f.fname = "__del__" then
              error s.sloc "__del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)";
            (* overriding a host class's function: only a virtual one, with the same signature *)
            (match Option.bind cls.base (fun b -> find_method b f.fname) with
             | Some bm when bm.mcls.chost <> None && f.fname <> "__init__" ->
               if not bm.mvirtual then error s.sloc "%s.%s is not virtual: a script class cannot override it" bm.mcls.cname f.fname;
               let same = List.length bm.msig.params = List.length msig.params
                          && List.for_all2 (fun a b -> equal_ty a.pty b.pty) bm.msig.params msig.params
                          && equal_ty bm.msig.ret msig.ret in
               if not same then error s.sloc "%s overrides %s.%s with a different signature" f.fname bm.mcls.cname f.fname
             | _ -> ());
            let m = { mname = f.fname; mcls = cls; msig; mbody = []; mloc = s.sloc; mdoc;
                      mast = f; mraises = []; mfaults = false; mvirtual = false; moverrides = [];
                      mrealtime; munsafe = None } in
            cls.methods <- cls.methods @ [ m ]
          | _ -> error s.sloc "unsupported statement in a class body") c.cbody;
      if cls.dataclass then begin
        cls.fields_done <- true;
        if find_method cls "__init__" <> None then error cls.cloc "a dataclass with its own __init__ is not supported"
      end;
      (match cls.base with
       | Some b when b.chost = None && not b.cbuiltin -> (
         (* the base's __init__ is called first, as the C++ base initialiser *)
         match (List.find_opt (fun m -> m.mname = "__init__") cls.methods, find_method b "__init__") with
         | Some own, Some bm ->
           (* the base's __init__ is called once, at the top level (so that every object has the
              base's fields); called first with arguments that do not use self, it is the C++
              base initialiser, otherwise the base is made in two phases and its init_ is
              called where the call is *)
           let is_super (st : A.stmt) = match st.s with
             | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, _, _); _ } -> true
             | _ -> false in
           let body = List.filter (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) own.mast.body in
           (match List.filter is_super body with
            | [ st ] ->
              let rec mentions_self (e : A.expr) = (match e.desc with A.Name "self" -> true | _ -> false) || List.exists mentions_self (sub_exprs e) in
              let args_use_self = match st.s with
                | A.Expr { desc = A.Call (_, args, kws); _ } -> List.exists mentions_self (args @ List.map (fun (k : A.keyword) -> k.value) kws)
                | _ -> false in
              if List.hd body != st || args_use_self then bm.mcls.two_phase <- true
            | [] -> error own.mloc "%s.__init__ must call super().__init__(...) at its top level, as %s has an __init__" cls.cname b.cname
            | _ :: st :: _ -> error st.sloc "super().__init__(...) is called twice");
           let rec nested (st : A.stmt) =
             let blocks = match st.s with
               | A.If (_, a, b) | A.While (_, a, b) | A.For (_, _, a, b) -> a @ b
               | A.With (_, a) -> a
               | A.Try (a, hs, b, f) -> a @ List.concat_map (fun (h : A.handler) -> h.hbody) hs @ b @ f
               | _ -> [] in
             List.iter (fun s -> if is_super s then error s.sloc "super().__init__(...) is supported at the top level of __init__ only"; nested s) blocks in
           List.iter nested body
         | _ -> ())
       | _ -> ())) classes;
  List.iter (fun (cls, _, _) -> match cls.base with
      | Some b when not b.cbuiltin && (cls.dataclass || b.dataclass) -> error cls.cloc "dataclass inheritance is not supported yet"
      | _ -> ()) classes;
  (* a method a subclass overrides is virtual: same signature (the "may raise"
     part is checked with the effects) *)
  List.iter (fun (cls, _, _) ->
      match cls.base with
      | Some b when b.chost = None && not b.cbuiltin ->
        List.iter (fun m ->
            if m.mname <> "__init__" then
              match find_method b m.mname with
              | Some bm when bm.mcls.chost = None ->
                let same = List.length bm.msig.params = List.length m.msig.params
                           && List.for_all2 (fun a b -> equal_ty a.pty b.pty) bm.msig.params m.msig.params
                           && equal_ty bm.msig.ret m.msig.ret in
                if not same then error m.mloc "%s overrides %s.%s with a different signature" m.mname bm.mcls.cname m.mname;
                if bm.mast.type_params <> [] || m.mast.type_params <> [] then
                  error m.mloc "a generic method cannot be overridden yet (a C++ member template cannot be virtual)";
                bm.mvirtual <- true;
                bm.moverrides <- bm.moverrides @ [ m ]
              | _ -> ()) cls.methods
      | _ -> ()) classes;
  (* value structs: frozen dataclasses of value fields *)
  let changed = ref true in
  List.iter (fun (cls, _, _) -> cls.value <- cls.frozen && cls.base = None) classes;
  while !changed do
    changed := false;
    List.iter (fun (cls, _, _) ->
        if cls.value && not (List.for_all (fun f -> is_value_ty f.fty) cls.fields) then (cls.value <- false; changed := true)) classes
  done;
  List.iter (fun (cls, _, _) -> if cls.frozen && not cls.value then
                error cls.cloc "a frozen dataclass with reference fields is not supported yet") classes;
  let funcs = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let realtime = realtime_claim menv "function" f.decorators in
        let fsig = signature ~loc:s.sloc menv f ~is_method:false in
        let fsig, generator = generator_of s.sloc f fsig in
        let fn = { name = f.fname; fsig; body = []; floc_ = s.sloc; fdoc = docstring f.body; fast = f; generator;
                   locals = []; raises = []; faults = false; extern = None;
                   realtime; unsafe = None; captures = []; captures_self = None; fmod = mod_name } in
        Hashtbl.replace globals f.fname (GFunc fn);
        Some fn
      | _ -> None) ordered in
  (* an Enum's methods: functions named Enum_method whose self is the member (a static or
     class method's without it; in a class method `cls` is the Enum) *)
  let class_methods = ref [] in
  let funcs = funcs @ List.concat_map (fun ((en : enum_), ms) ->
      List.map (fun ((s : A.stmt), kind) ->
          let f = match s.s with A.FunctionDef f -> f | _ -> assert false in
          let self_ann = { A.desc = A.Name en.ename; loc = s.sloc } in
          let args = match (kind, f.fargs.args) with
            | "staticmethod", args -> args
            | "classmethod", _ :: rest -> rest
            | _, self :: rest -> { self with A.annotation = Some self_ann } :: rest
            | _, [] -> assert false in
          let own = match f.fname with "__str__" -> "str_" | "__repr__" -> "repr_" | n -> n in
          let f' = { f with fname = en.ename ^ "_" ^ own; fargs = { f.fargs with args }; decorators = [] } in
          if contains_yield f.body then error s.sloc "generator methods are not supported yet";
          if Hashtbl.mem globals f'.fname then error s.sloc "%s.%s would clash with the name %s" en.ename f.fname f'.fname;
          let fsig = signature ~loc:s.sloc menv f' ~is_method:false in
          let fn = { name = f'.fname; fsig; body = []; floc_ = s.sloc; fdoc = docstring f.body; fast = f'; generator = None;
                     locals = []; raises = []; faults = false; extern = None;
                     realtime = None; unsafe = None; captures = []; captures_self = None; fmod = mod_name } in
          (match (kind, f.fname) with
           | _, "__str__" -> en.estr <- Some fn
           | _, "__repr__" -> en.erepr <- Some fn
           | ("staticmethod" | "classmethod"), _ -> en.estatics <- en.estatics @ [ f.fname ]
           | "property", _ -> en.eprops <- en.eprops @ [ f.fname ]
           | _ -> ());
          if kind = "classmethod" then class_methods := (fn, en) :: !class_methods;
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then en.emethods <- en.emethods @ [ (f.fname, fn) ];
          fn) ms) enum_methods in
  let gen_method_funcs = List.map (fun (cls, (s : A.stmt), (f : A.funcdef), gname) ->
      let self_ann = { A.desc = A.Name cls.cname; loc = s.sloc } in
      let args = match f.fargs.args with
        | self :: rest -> { self with A.annotation = Some self_ann } :: rest
        | [] -> error s.sloc "a method needs self" in
      let f' = { f with fname = gname; fargs = { f.fargs with args }; decorators = [] } in
      if Hashtbl.mem globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      let fsig = signature ~loc:s.sloc menv f' ~is_method:false in
      let fsig, generator = generator_of s.sloc f' fsig in
      let fn = { name = gname; fsig; body = []; floc_ = s.sloc; fdoc = docstring f.body; fast = f'; generator;
                 locals = []; raises = []; faults = false; extern = None;
                 realtime = None; unsafe = None; captures = []; captures_self = None; fmod = mod_name } in
      Hashtbl.replace globals gname (GFunc fn);
      fn) !gen_methods in
  let funcs = funcs @ gen_method_funcs in
  (* bodies: __init__s first (they define the fields), then the rest *)
  let dummy = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  method_closure_acc := [];
  List.iter (fun (cls, _, _) -> ensure_fields menv cls ~reader:dummy) classes;
  List.iter (fun (cls, _, _) ->
      List.iter (fun m -> if m.mname <> "__init__" then m.mbody <- check_method menv cls m) cls.methods) classes;
  let method_closures = ref !method_closure_acc in
  method_closure_acc := [];
  closure_acc := [];
  let closures = ref [] in
  List.iter (fun fn ->
      (* in an Enum's class method, `cls` is the Enum *)
      let cls_enum = List.assq_opt fn !class_methods in
      let saved_cls = Hashtbl.find_opt globals "cls" in
      Option.iter (fun en -> Hashtbl.replace globals "cls" (GEnum en)) cls_enum;
      let body, locals = Fun.protect ~finally:(fun () ->
          if cls_enum <> None then
            match saved_cls with Some g -> Hashtbl.replace globals "cls" g | None -> Hashtbl.remove globals "cls")
          (fun () -> check_function menv fn) in
      fn.body <- body;
      fn.locals <- locals;
      closures := !closures @ List.map (fun c -> (c, fn)) !closure_acc;
      closure_acc := []) funcs;
  List.iter (fun (cls, _, _) -> if public cls.cname then cls.host_export <- true) classes;
  let main_fn =
    match !main with
    | Some (name, loc) -> (
      match Hashtbl.find_opt globals name with
      | Some (GFunc fn) ->
        if fn.fsig.params <> [] || fn.fsig.ret <> TNone then error loc "%s must be `def %s() -> None`" name name;
        Some fn
      | _ -> error loc "%s is not a function" name)
    | None -> None
  in
  let items = List.filter_map (fun (s : A.stmt) ->
      match def_name s with
      | None -> None
      | Some n -> (
        match Hashtbl.find_opt globals n with
        | Some (GClass c) -> Some (IClass c)
        | Some (GFunc f) -> Some (IFunc f)
        | Some (GConst k) -> Some (IConst k)
        | Some (GEnum en) -> Some (IEnum en)
        | _ -> None)) ordered in
  (* an Enum's methods after all the definitions: they may use any of them *)
  let items = items @ List.concat_map (fun ((en : enum_), _) ->
      List.map (fun (_, f) -> IFunc f) en.emethods @ List.map (fun f -> IFunc f) (Option.to_list en.estr @ Option.to_list en.erepr))
      enum_methods in
  let items = items @ List.map (fun f -> IFunc f) gen_method_funcs in
  let private_names = List.filter (fun n -> not (public n)) (List.filter_map def_name ordered) in
  { mod_name; file; source; doc; items; main = main_fn; externs = []; host_imports = !host_imports; private_names;
    stmt_locs = stmt_ids; closures = !closures; method_closures = !method_closures; imports }
