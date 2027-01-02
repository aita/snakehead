(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): the tables of the program that is translated. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
module F = Formal_hir

exception Outside of string

let outside fmt = Printf.ksprintf (fun s -> raise (Outside s)) fmt

let cps = Runtime.code_points
let zint n = Z.of_int n

(* -- the program's tables -------------------------------------------------------------- *)

(* The program's path as the command line gave it: sys.argv[0]. *)
let program_path = ref ""

(* snakehead.third_party_notices()'s text: the runtime's, when the project adds none of its own *)
let notices_text : string option ref = ref None

(* the C library's strerror(ERANGE), the text of a float **'s OverflowError (CPython's, from errno) *)
let erange_text : string option ref = ref None

let canon (c : cls) = match c.origin with Some o -> o | None -> c

let exc_index name =
  let rec go i = function [] -> None | (n, _) :: r -> if n = name then Some i else go (i + 1) r in
  go 0 Semantic.Exceptions.numbered

let exc_no name = match exc_index name with Some i -> i | None -> outside "the built-in exception %s" name
let xb name = F.XB (exc_no name)

(* The host replayed from a trace (snakehead-formal interp with SNAKEHEAD_INTERP_REPLAY): see host_event *)
let host_on = ref false

(* What a function of the Rocq program is made from. *)
type key =
  | KFunc of func
  | KMeth of meth
  | KCtor of cls * int * int option * ty list  (* the class's constructor, by its arity; an exception's leading args; the instance's type arguments *)
  | KDcInit of cls  (* a dataclass's generated __init__ *)
  | KInvoke of meth  (* a bound method: self first, then the call's arguments, dispatched *)
  | KPerm of int * int list  (* a function called with its arguments in another order *)
  | KDefault of string  (* object's __eq__ or __ne__, for a class without its own *)
  | KGenF of func  (* a generator function's resume function: (generator, sent) -> (yielded?, value) *)
  | KGenM of meth  (* a generator method's *)
  | KEnumStr of enum_  (* str() of an Enum's member: Color.RED *)
  | KEnumRepr of enum_  (* repr(): <Color.RED: 1> *)
  | KTdRepr of cls  (* a TypedDict's repr: a dict's, in the order of its keys *)
  | KTdEq of cls  (* its ==: a dict's *)
  | KIterGen of string * int  (* an iterator object's resume function: a list's, or map, zip,
                                enumerate of n sources (each an iterator object) *)
  | KF32  (* f32(x): x rounded to the nearest float32, an OverflowError beyond its range *)
  | KFlagOf of enum_  (* a Flag's value of an int: its member, or the combination's (made once) *)
  | KDataRepr of cls  (* a dataclass's __repr__ where a field may not be set *)
  | KDataEq of cls  (* its __eq__ *)
  (* the host replayed from its trace (host_trace): *)
  | KHostCall  (* (name, args): a call of host code, checked against the trace's next event *)
  | KHostLoop of bool  (* what host code does until it returns (or, top: until the trace ends) *)
  | KHostRender  (* a value as the trace writes it *)
  | KHostDecode  (* a value of the trace as the program's *)
  | KHostSafe  (* a safe point: KeyboardInterrupt where the trace's I event is *)

let same_tys a b = List.length a = List.length b && List.for_all2 equal_ty a b

let same_key a b =
  match (a, b) with
  | KFunc f, KFunc g -> f == g
  | KMeth m, KMeth n | KInvoke m, KInvoke n -> m == n
  | KCtor (c, n, a, ts), KCtor (d, k, b, us) -> c == d && n = k && a = b && same_tys ts us
  | KDcInit c, KDcInit d -> c == d
  | KPerm (f, p), KPerm (g, q) -> f = g && p = q
  | KDefault a, KDefault b -> a = b
  | KGenF f, KGenF g -> f == g
  | KGenM m, KGenM n -> m == n
  | KEnumStr a, KEnumStr b | KEnumRepr a, KEnumRepr b | KFlagOf a, KFlagOf b -> a == b
  | KTdRepr c, KTdRepr d | KTdEq c, KTdEq d -> c == d
  | KF32, KF32 -> true
  | KIterGen (a, n), KIterGen (b, m) -> a = b && n = m
  | KDataRepr c, KDataRepr d | KDataEq c, KDataEq d -> c == d
  | KHostCall, KHostCall | KHostRender, KHostRender | KHostDecode, KHostDecode | KHostSafe, KHostSafe -> true
  | KHostLoop a, KHostLoop b -> a = b
  | (KFunc _ | KMeth _ | KCtor _ | KDcInit _ | KInvoke _ | KPerm _ | KDefault _ | KGenF _ | KGenM _ | KEnumStr _ | KEnumRepr _ | KTdRepr _ | KTdEq _ | KIterGen _ | KF32 | KFlagOf _ | KDataRepr _ | KDataEq _ | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe), (KFunc _ | KMeth _ | KCtor _ | KDcInit _ | KInvoke _ | KPerm _ | KDefault _ | KGenF _ | KGenM _ | KEnumStr _ | KEnumRepr _ | KTdRepr _ | KTdEq _ | KIterGen _ | KF32 | KFlagOf _ | KDataRepr _ | KDataEq _ | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe) -> false

type env = {
  classes : cls list;  (* the user classes, by index *)
  mutable guards : (string * int) list;  (* each module initialisation's flag: a global *)
  mutable keys : (key * int) list;
  mutable funcs : (int * F.func) list;
  mutable todo : (key * int) list;
  mutable next : int;
  globals : (string * string, int) Hashtbl.t;
  mnames : (string, int) Hashtbl.t;  (* method names: __str__ 0, __repr__ 1 *)
  mutable enums : (enum_ * int) list;  (* the Enums used, each a class after the user classes; its members in a global *)
}

let index_of eq x l =
  let rec go i = function [] -> None | y :: r -> if eq x y then Some i else go (i + 1) r in
  go 0 l

(* An Enum (a plain one: its members are objects, fields name and value, compared by identity):
   its class's index, after the user classes, and the global holding its members' list. *)
let enum_index env (e : enum_) =
  ignore e.ekind;
  match index_of (fun a (b, _) -> a == b) e env.enums with
  | Some i -> List.length env.classes + i
  | None ->
    let i = List.length env.enums in
    env.enums <- env.enums @ [ (e, 0) ];
    List.length env.classes + i

let cls_index env (c : cls) =
  let c = canon c in
  let rec host (k : cls) = k.chost <> None || (match k.base with Some b -> host (canon b) | None -> false) in
  if host c && not !host_on then outside "a class deriving from a host class";
  match index_of ( == ) c env.classes with Some i -> i | None -> outside "the class %s" c.cname

let rec user_mro (c : cls) = match c.base with Some b when not b.cbuiltin && b.chost = None -> c :: user_mro (canon b) | _ -> [ c ]

(* The nearest built-in base of an exception class. *)
let rec builtin_base (c : cls) = if c.cbuiltin then Some c else match c.base with Some b -> builtin_base (canon b) | None -> None

let is_exc_class (c : cls) = builtin_base (canon c) <> None

(* An object's fields: its bases' then its own; an exception's args first. *)
let rec layout (c : cls) = (match c.base with Some b when not b.cbuiltin -> layout (canon b) | _ -> []) @ c.fields

(* A field that may be read before it is set (Hir.cls.maybe_unset, init_skipped): it starts as a
   mark, which a read checks (CPython's AttributeError). *)
let rec declaring (c : cls) (f : field) =
  if List.exists (fun (g : field) -> g.fname = f.fname) c.fields then Some c
  else match c.base with Some b when not b.cbuiltin -> declaring (canon b) f | _ -> None

let may_be_unset (c : cls) (f : field) =
  match declaring (canon c) f with
  | Some k -> k.init_skipped || List.mem f.fname k.maybe_unset || k.skips_base_init && false
  | None -> false

let hierarchy_unset (c : cls) = List.exists (fun (f : field) -> may_be_unset c f) (layout c)

(* A program that reflects (vars()): each object records the names of its fields in the order
   they were first assigned on it, as CPython's __dict__ holds them, in a hidden slot after an
   exception's args. *)
let track_order = ref false

(* dataclasses.fields(): a tuple of (name, init, repr, compare, kw_only) per field, run only where
   a for loop takes it (these expressions) and the loop's variable is read for those attributes *)
let fields_ok : expr list ref = ref []
let dc_attrs = [ ("name", 0); ("init", 1); ("repr", 2); ("compare", 3); ("kw_only", 4); ("metadata", 5) ]

(* A Field's metadata (CPython's mappingproxy, whose repr is not a dict's): run only where len(),
   get(), in or an index reads it (these expressions) *)
let meta_ok : expr list ref = ref []
let is_dc_field (c : cls) = c == Semantic.Reflect_types.dc_field

(* snakehead.reflect.fields(): a list of (name, kind, optional, metadata, tags) per field, a tag
   (an Annotated extra) a pair of its type's key and its value; run only where a for loop or
   len() takes the list, and a FieldInfo only where its attributes, tag() or tags() read it *)
let is_field_info (c : cls) = c == Semantic.Reflect_types.field_info
let fi_attrs = [ ("name", 0); ("kind", 1); ("optional", 2); ("metadata", 3) ]
let rf_ok : expr list ref = ref []
(* An exception's slots first: its args (0) and its traceback (1, as a built-in exception's,
   Values.OExc), then the order its attributes were set in (track_order), then its fields. *)
let tb_slot = 1
let order_slot (c : cls) = if is_exc_class c then 2 else 0

let field_offset (c : cls) = (if is_exc_class c then 2 else 0) + (if !track_order then 1 else 0)

(* A TypedDict's keys present, in the order they were added: a list of their names, in a slot
   after its fields. *)
let keys_slot (c : cls) = List.length (layout c) + field_offset c
let slots (c : cls) = keys_slot c + (if is_typeddict c then 1 else 0)

let field_index (c : cls) (f : field) =
  let c = canon c in
  match index_of (fun (a : field) (b : field) -> a.fname = b.fname) f (layout c) with
  | Some i -> i + field_offset c
  | None -> outside "the field %s" f.fname

let mname env n =
  match Hashtbl.find_opt env.mnames n with
  | Some i -> i
  | None -> let i = Hashtbl.length env.mnames in Hashtbl.add env.mnames n i; i

let fidx env (k : key) =
  match List.find_opt (fun (k', _) -> same_key k k') env.keys with
  | Some (_, i) -> i
  | None ->
    let i = env.next in
    env.next <- i + 1;
    env.keys <- (k, i) :: env.keys;
    env.todo <- (k, i) :: env.todo;
    i

let global env (v : var) =
  let key = (Option.get v.vglobal, v.vname) in
  match Hashtbl.find_opt env.globals key with
  | Some g -> g
  | None -> let g = Hashtbl.length env.globals in Hashtbl.add env.globals key g; g

let rec subtree (c : cls) = c :: List.concat_map (fun k -> subtree (canon k)) c.subclasses

(* A class (or one deriving from it, or a base) with its own __eq__: CPython's == calls it. *)
let rec user_eq ?(seen = []) (t : ty) =
  let user_eq = user_eq ~seen in
  match t with
  | TClass c when List.memq (canon c) seen ->
    (* a dataclass whose fields nest its own kind: its generated __eq__ written out, one call a
       level (CPython's RecursionError counts them) *)
    List.exists (fun (k : cls) -> k.dataclass && k.deq) (user_mro (canon c) @ subtree (canon c))
  | TClass c ->
    let c = canon c in
    (is_typeddict c || List.exists (fun (k : cls) -> List.exists (fun (m : meth) -> List.mem m.mname [ "__eq__"; "__ne__" ] && m.mast.body <> []) k.methods
                                     || data_eq_custom ~seen:(c :: seen) k)
         (user_mro c @ subtree c))
  | TOptional t -> user_eq t
  | TList t | TSet t | TFrozenSet t | TTupleOf t -> user_eq t
  | TDict (k, v) -> user_eq k || user_eq v
  | TTuple ts | TUnion ts -> List.exists user_eq ts
  | TAny -> true
  (* one body runs for every type a parameter is given (a constrained function's copies apart) *)
  | TVar _ when List.exists (fun c -> user_eq (TClass c)) !Semantic.Type_args.classes ->
    outside "a comparison of a type parameter's values, where one of the types has its own __eq__"
  | TVar _ -> false
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TDictView _
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TType _
  | TLiteral _ | TMaybe _ -> false

(* A dataclass's generated __eq__ that the interpreter writes out (KDataEq): where a field may
   not be set, or a compared field's own == is a user's. *)
and data_eq_custom ?(seen = []) (k : cls) =
  match List.find_opt (fun (d : cls) -> d.dataclass && d.deq) (user_mro k) with
  | None -> false
  | Some d ->
    !track_order || hierarchy_unset k
    || List.length (layout k) <> List.length (layout d)   (* fields of a class deriving from it: not compared *)
    || List.exists (fun (f : field) -> not f.fopts.fcompare || user_eq ~seen f.fty) d.dfields

(* Whether a class's fields hold (through other classes' fields, lists, dicts ...) a value of
   its own kind: of the class or one deriving from it *)
let nests_itself (c : cls) =
  let rec mentions seen (t : ty) =
    match t with
    | TClass k ->
      let k = canon k in
      List.memq c (subtree k) || ((not (List.memq k seen)) && List.exists (fun (f : field) -> mentions (k :: seen) f.fty) (layout k))
    | TOptional t | TList t | TSet t | TFrozenSet t | TTupleOf t -> mentions seen t
    | TDict (a, b) -> mentions seen a || mentions seen b
    | TTuple ts | TUnion ts -> List.exists (mentions seen) ts
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TIter _
    | TGen _
    | TCoro _
    | TJob _
    | TExecutor
    | TDictView _
    | TExcType
    | TTraceback
    | TEnum _
    | TFixed _
    | TFunc _
    | TVar _
    | TAny
    | TType _
    | TLiteral _ | TMaybe _ -> false in
  List.exists (fun (f : field) -> mentions [ c ] f.fty) (layout c)

(* The type arguments of a function's constrained parameters (its instances' keys): a parameter
   with constraints (T: (int, float)), not a bound. *)
let constrained_args (tps : Syntax.Ast.type_param list) tys =
  if List.length tps <> List.length tys then tys
  else List.concat (List.map2 (fun (t : Syntax.Ast.type_param) ty ->
      match[@warning "-4"] t.tbound with Some { desc = Syntax.Ast.Tuple _; _ } -> [ ty ] | _ -> []) tps tys)

(* The type arguments a constrained method's instance stands for, by its type parameters'
   names; those of the instance whose body is being translated. *)
let inst_binds : (meth * (string * ty) list) list ref = ref []
let cur_binds : (string * ty) list ref = ref []
let func_binds : (func * (string * ty) list) list ref = ref []

(* the names of the type parameters [ks], a constrained instance's keys, stand for *)
let key_names (tps : Syntax.Ast.type_param list) ks =
  let names tps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) tps in
  let constrained = List.filter (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Syntax.Ast.Tuple _; _ } -> true | _ -> false) tps in
  List.find_opt (fun ns -> List.length ns = List.length ks) [ names tps; names constrained ]

let rec subst_binds (t : ty) =
  match[@warning "-4"] t with
  | TVar n -> (match List.assoc_opt n !cur_binds with Some b -> b | None -> t)
  | TClass _ -> t
  | t -> Semantic.Types.map_ty subst_binds t

(* Type arguments still naming a type variable (a generic function called from a constrained
   method's body, which C++ resolves when it instantiates the template): bound by the
   arguments' types against the parameters'. *)
let resolve_targs (f : func) tys (args : expr list) =
  let rec has_var (t : ty) =
    match[@warning "-4"] t with
    | TVar _ -> true
    | TClass _ -> false   (* a generic class's instance: not looked into *)
    | t -> let found = ref false in ignore (Semantic.Types.map_ty (fun u -> if has_var u then found := true; u) t); !found in
  let tys = List.map subst_binds tys in
  if not (List.exists has_var tys) || List.length args <> List.length f.fsig.params then tys
  else
    let binds = ref [] in
    let tps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) f.fast.type_params in
    List.iter2 (fun (p : param) (a : expr) ->
        Semantic.Types.unify ~unknown:(fun n -> List.mem n tps)
          ~bind:(fun n t -> if not (List.mem_assoc n !binds) then binds := (n, t) :: !binds) ~leaf:(fun _ _ -> ()) p.pty a.ty)
      f.fsig.params args;
    match List.map (fun n -> List.assoc_opt n !binds) tps with
    | ts when List.for_all Option.is_some ts && List.length ts = List.length tys -> List.map Option.get ts
    | _ -> tys

(* A constrained method with one generic body (C++ instantiates its template per call): a copy
   per type arguments, translated with them bound. *)
let method_copies : ((meth * ty list) * meth) list ref = ref []

(* A method with a constrained type parameter: C++ instantiates it per call (a template, never
   virtual), so its generic body is not translated on its own, only its copies. *)
let constrained_method (m : meth) =
  List.exists (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Syntax.Ast.Tuple _; _ } -> true | _ -> false) m.mast.type_params

let method_instance (m : meth) tys =
  let tps = m.mast.type_params in
  let constrained = constrained_method m in
  let rec has_var (t : ty) =
    match[@warning "-4"] t with
    | TVar _ -> true
    | TClass _ -> false
    | t -> let found = ref false in ignore (Semantic.Types.map_ty (fun u -> if has_var u then found := true; u) t); !found in
  if not constrained || List.length tps <> List.length tys || List.exists has_var tys then m
  else
    match List.find_opt (fun ((k, ts), _) -> k == m && same_tys ts tys) !method_copies with
    | Some (_, n) -> n
    | None ->
      let n = { m with mname = m.mname } in
      method_copies := ((m, tys), n) :: !method_copies;
      inst_binds := (n, List.combine (List.map (fun (p : Syntax.Ast.type_param) -> p.tname) tps) tys) :: !inst_binds;
      n

(* a constrained method called without its type arguments: by the arguments' types *)
let method_by_args (m : meth) (args : expr list) =
  if m.mast.type_params = [] || List.mem_assq m !inst_binds || List.length args < List.length m.msig.params then m
  else
    let tps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) m.mast.type_params in
    let own = List.filteri (fun i _ -> i >= List.length args - List.length m.msig.params) args in
    let binds = ref [] in
    List.iter2 (fun (p : param) (a : expr) ->
        Semantic.Types.unify ~unknown:(fun n -> List.mem n tps)
          ~bind:(fun n t -> if not (List.mem_assoc n !binds) then binds := (n, subst_binds t) :: !binds) ~leaf:(fun _ _ -> ()) p.pty a.ty)
      m.msig.params own;
    method_instance m (List.map (fun n -> Option.value (List.assoc_opt n !binds) ~default:(TVar n)) tps)

(* A constrained function with one generic body (a generator a constrained method's body makes):
   a copy per type arguments, as C++ instantiates its template. *)
let func_copies : ((func * ty list) * func) list ref = ref []

let func_instance (f : func) tys =
  let tps = f.fast.type_params in
  let constrained = List.exists (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Syntax.Ast.Tuple _; _ } -> true | _ -> false) tps in
  let rec has_var (t : ty) =
    match[@warning "-4"] t with
    | TVar _ -> true
    | TClass _ -> false
    | t -> let found = ref false in ignore (Semantic.Types.map_ty (fun u -> if has_var u then found := true; u) t); !found in
  if not constrained || List.mem_assq f !func_binds then f
  else if List.length tps <> List.length tys || List.exists has_var tys then outside "a constrained function's type arguments"
  else
    match List.find_opt (fun ((k, ts), _) -> k == f && same_tys ts tys) !func_copies with
    | Some (_, g) -> g
    | None ->
      let g = { f with name = f.name } in
      func_copies := ((f, tys), g) :: !func_copies;
      func_binds := (g, List.combine (List.map (fun (p : Syntax.Ast.type_param) -> p.tname) tps) tys) :: !func_binds;
      g

let mono (f : func) tys =
  let tys = List.map subst_binds tys in
  if f.mono = [] then func_instance f tys
  else
    let pick ts = List.find_opt (fun (ks, _) -> same_tys ks ts) f.mono in
    let found (ks, g) =
      (match key_names f.fast.type_params ks with
       | Some ns when not (List.mem_assq g !func_binds) -> func_binds := (g, List.combine ns ks) :: !func_binds
       | Some _ | None -> ());
      g in
    match pick tys with
    | Some r -> found r
    | None -> (
      match pick (constrained_args f.fast.type_params tys) with
      | Some r -> found r
      | None -> outside "a constrained function's instance")
let mono_m (m : meth) tys =
  let tys = List.map subst_binds tys in
  let pick ts = List.find_opt (fun (ks, _) -> same_tys ks ts) m.mmono in
  let ctps = (canon m.mcls).tparams and mtps = m.mast.type_params in
  let nc = List.length ctps in
  let cls_tys = List.filteri (fun i _ -> i < nc) tys and own = List.filteri (fun i _ -> i >= nc) tys in
  let tries = [ tys; cls_tys @ constrained_args mtps own; constrained_args ctps cls_tys @ constrained_args mtps own;
                constrained_args mtps own ] in
  if m.mmono = [] then m
  else match List.find_map pick tries with
    | Some (ks, n) ->
      let names (tps : Syntax.Ast.type_param list) = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) tps in
      let constrained (tps : Syntax.Ast.type_param list) =
        names (List.filter (fun (p : Syntax.Ast.type_param) -> match[@warning "-4"] p.tbound with Some { desc = Syntax.Ast.Tuple _; _ } -> true | _ -> false) tps) in
      let ns = List.find_opt (fun ns -> List.length ns = List.length ks)
          [ names ctps @ names mtps; constrained ctps @ constrained mtps; constrained mtps ] in
      (match ns with
       | Some ns when not (List.mem_assq n !inst_binds) -> inst_binds := (n, List.combine ns ks) :: !inst_binds
       | Some _ | None -> ());
      n
    | None -> outside "a constrained method's instance"

let rec find_method (c : cls) name =
  match List.find_opt (fun (m : meth) -> m.mname = name) c.methods with
  | Some m -> Some m
  | None -> match c.base with Some b when not b.cbuiltin -> find_method (canon b) name | _ -> None

(* -- one function --------------------------------------------------------------------- *)

type fctx = {
  tbl : (int, int) Hashtbl.t;
  mutable n : int;
  self : int option;
  mutable handlers : int list;  (* the hidden locals of the handlers we are in: the exception *)
  mutable varargs : int list;  (* the vids of *args parameters: tuples, whatever their type says *)
  mutable frame : (string * string * string array) option;
    (* where tracebacks are read (tb_watch): the frame's entry, its function's name, its file and
       its module's source lines; None in a standard module's code and the compiler's own *)
  mutable tb_last : int option;  (* the hidden local: the exception this frame's entry was last added to *)
  mutable tb_line : int option;  (* a generator's: the line it runs (its frame's f_lineno) *)
  mutable in_gen : bool;  (* a generator's resume function: its loops are not strip-mined *)
}

(* The statements an expression needs first, in order (reversed while built). *)
type pre = F.stmt list ref

let recv_targs (args : expr list) =
  match[@warning "-4"] args with { ty = TClass c | TOptional (TClass c); _ } :: _ -> c.targs | _ -> []

(* A loop over a dict, a set or a dict's view: the container (CPython's RuntimeError where its
   size changes during the loop), the items from it, the error's message. *)
let sized_source (x : expr) =
  let dmsg = "dictionary changed size during iteration" in
  let kind w = match w with "keys" | "keys_view" -> 0 | "values" | "values_view" -> 1 | _ -> 2 in
  (* d.keys(), d.values(), d.items() typed as a list: the compiled loop walks the dict live *)
  match[@warning "-4"] x.e with
  | Call (Builtin { bk = DictView w; _ }, [ ({ ty = TDict _; _ } as d) ], _) -> Some (d, kind w, dmsg)
  | _ ->
  match (x.ty, x.e) with
  | TDictView (w, _, _), _ -> Some (x, (match w with VKeys -> 0 | VValues -> 1 | VItems -> 2), dmsg)   (* its value is its dict *)
  | TDict _, _ -> Some (x, 0, dmsg)
  | TSet _, _ -> Some (x, 0, "Set changed size during iteration")
  | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> None
