(* SPDX-License-Identifier: MIT AND PSF-2.0 *)
(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]
(* The whole program in the terms of the Rocq HIR, for the verified interpreter only
   (`snakehead-formal interp`): every function and method, with what the typed slice leaves out (floats,
   containers, exceptions as objects, closures, comprehensions...) as the interpreter-only
   node X (Syntax.v). Nothing here is checked: the interpreter's definition (Semantics.v,
   Prims.v) is what runs, and the corpus test compares its output with CPython's. A program
   using something this translation does not cover is not run. Generators are state machines: a resume function
   over the generator object, a list of its state and its saved locals. *)

module F = Formal_hir
open Hir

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

(* Whether a class's fields hold (through other classes' fields, lists, dicts ...) a value of
   its own kind: of the class or one deriving from it *)
and nests_itself (c : cls) =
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

(* A dataclass's generated __eq__ that the interpreter writes out (KDataEq): where a field may
   not be set, or a compared field's own == is a user's. *)
and data_eq_custom ?(seen = []) (k : cls) =
  match List.find_opt (fun (d : cls) -> d.dataclass && d.deq) (user_mro k) with
  | None -> false
  | Some d ->
    !track_order || hierarchy_unset k
    || List.length (layout k) <> List.length (layout d)   (* fields of a class deriving from it: not compared *)
    || List.exists (fun (f : field) -> not f.fopts.fcompare || user_eq ~seen f.fty) d.dfields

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

let fresh ctx = let i = ctx.n in ctx.n <- i + 1; i

let local ctx (v : var) =
  match Hashtbl.find_opt ctx.tbl v.vid with
  | Some i -> i
  | None -> let i = fresh ctx in Hashtbl.add ctx.tbl v.vid i; i

let xp op args = F.X (F.XPrim op, args)
let truth e = xp F.PTruth [ e ]
let str s = F.Str (cps s)
let int n = F.Int (zint n)
let raise_ e = F.ExprStmt (F.X (F.XRaise, [ e ]))
let new_exc name args = F.X (F.XExc (xb name), args)

let binop (op : Syntax.Ast.binop) : F.binop =
  match op with
  | Add -> F.Add | Sub -> F.Sub | Mult -> F.Mult | FloorDiv -> F.FloorDiv | Mod -> F.Mod | Pow -> F.Pow
  | LShift -> F.LShift | RShift -> F.RShift | BitAnd -> F.BitAnd | BitOr -> F.BitOr | BitXor -> F.BitXor
  | Div | MatMult -> outside "the operator / or @ here"

let arith op a b = match (op : Syntax.Ast.binop) with Div -> xp F.PTrueDiv [ a; b ] | (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv) -> xp (F.PBin (binop op)) [ a; b ]

(* A fixed-width integer value kept in its type: the int wrapped modulo the width (two's
   complement for a signed one); f64 is a float, f32 (its rounding) is not modelled. *)
let wrap_fixed (k : fixed) (v : F.expr) =
  let w = match k with I8 | U8 -> 8 | I16 | U16 -> 16 | I32 | U32 -> 32 | I64 | U64 -> 64 | F32 | F64 -> 0 in
  match k with
  | F32 -> outside "the type f32"
  | F64 -> xp F.PToFloat [ v ]
  | I8 | I16 | I32 | I64 ->
    let h = F.Int (Z.shift_left Z.one (w - 1)) and m = F.Int (Z.shift_left Z.one w) in
    xp (F.PBin F.Sub) [ xp (F.PBin F.Mod) [ xp (F.PBin F.Add) [ v; h ]; m ]; h ]
  | U8 | U16 | U32 | U64 -> xp (F.PBin F.Mod) [ v; F.Int (Z.shift_left Z.one w) ]

(* An operation's result of type [t]: wrapped when [t] is a fixed-width integer, or an int of a
   program built with 64-bit ints (bigint=False). *)
let keep_fixed (t : ty) (v : F.expr) =
  match[@warning "-4"] t with TInt when not !Syntax.Int_mode.bigint -> wrap_fixed I64 v | TFixed (F64 | F32) -> v | TFixed k -> wrap_fixed k v | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> v

let cmpop (op : Syntax.Ast.cmpop) : F.cmpop option =
  match op with
  | Eq -> Some F.Eq0 | NotEq -> Some F.NotEq | Lt -> Some F.Lt0 | LtE -> Some F.LtE | Gt -> Some F.Gt0 | GtE -> Some F.GtE
  | Syntax.Ast.Is
  | Syntax.Ast.IsNot
  | Syntax.Ast.In
  | Syntax.Ast.NotIn -> None

(* list.sort(key=f) whose key may add to a list: CPython's ValueError where the list's
   allocation changed while the keys were computed (its allocated size, -1 meanwhile, set by any
   resize), which is where something was added to it, even if taken out again. The list being
   sorted so (a global, None otherwise), and whether it grew meanwhile. *)
let sort_watch = ref false
let sorting_global env = global env { (Semantic.Check.new_var "$sorting" TInt) with vglobal = Some "$" }
let grown_global env = global env { (Semantic.Check.new_var "$grown" TBool) with vglobal = Some "$" }

(* What adding [arg] (pure; None: one item) to the list [target] (pure) notes first: a list or
   tuple added grows it only where not empty; another iterable is not modelled *)
let grow_note env (target : F.expr) (arg : F.expr option) : F.stmt list =
  if not !sort_watch then []
  else
    let set = F.SetGlobal (grown_global env, F.Bool true) in
    let on_it = match arg with
      | None -> [ set ]
      | Some a -> [ F.If (xp (F.PTypeIs 5) [ a ], [ F.If (xp (F.PCmp F.Gt0) [ xp F.PLen [ a ]; int 0 ], [ set ], []) ],
                          [ F.ExprStmt (F.Neg (F.Bool true)) ]) ] in
    [ F.If (xp F.PIs [ target; F.Global (sorting_global env) ], on_it, []) ]

(* [xs] * [n] of a list of [elem]s (both pure): the runtime's fatal error where the list's own
   bytes are past the heap's range and CPython's 8 bytes an item are not past 2**60 (which is the
   MemoryError Prims.rep_error gives). A slot's bytes are a lower bound: a bool's 1, a
   fixed-width integer's its width, an int's, a float's or a reference's 8, any other's 1. *)
let list_repeat_check (elem : ty) (xs : F.expr) (n : F.expr) : F.stmt list =
  let slot = match elem with
    | TBool -> 1
    | TFixed (I8 | U8) -> 1 | TFixed (I16 | U16) -> 2 | TFixed (I32 | U32 | F32) -> 4 | TFixed (I64 | U64 | F64) -> 8
    | TInt | TFloat | TStr | TList _ | TDict _ | TSet _ | TFrozenSet _ | TBytes | TByteArray | TArray _ -> 8
    | TClass c when not c.value -> 8
    | TClass _ | TNone | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _
    | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> 1 in
  let count = xp (F.PBin F.Mult) [ xp F.PLen [ xs ]; n ] in
  let mem_cap = F.Int (Z.shift_left Z.one 60) and own_cap = F.Int (Z.shift_left Z.one 38) in
  [ F.If (F.And (xp (F.PCmp F.Gt0) [ n; int 0 ],
                 F.And (xp F.PNot [ xp (F.PCmp F.Lt0) [ mem_cap; xp (F.PBin F.Mult) [ count; int 8 ] ] ],
                        xp (F.PCmp F.Lt0) [ own_cap; xp (F.PBin F.Mult) [ count; int slot ] ])),
          [ F.ExprStmt (xp F.PFatal [ str "Fatal error: memory exhaustion\nout of memory: a request larger than the heap can ever hold" ]) ], []) ]

(* x op= e of a list, set or dict: the object itself changes ([cur] a pure expression) *)
let in_place ?(note = fun _ _ -> []) ctx (t : ty) op (cur : F.expr) (e : F.expr) : F.stmt list option =
  let redo fill =
    let tmp = fresh ctx in
    Some [ F.Assign (tmp, arith op cur e); F.ExprStmt (xp F.PClear [ cur ]); F.ExprStmt (xp fill [ cur; F.Local tmp ]) ] in
  match (t, (op : Syntax.Ast.binop)) with
  | TList _, Add -> let tmp = fresh ctx in Some ((F.Assign (tmp, e) :: note cur (F.Local tmp)) @ [ F.ExprStmt (xp F.PExtend [ cur; F.Local tmp ]) ])
  | TList elem, Mult ->
    let n = fresh ctx in
    Option.map (fun r -> (F.Assign (n, e) :: list_repeat_check elem cur (F.Local n)) @ r)
      (let tmp = fresh ctx in
       Some [ F.Assign (tmp, arith op cur (F.Local n)); F.ExprStmt (xp F.PClear [ cur ]); F.ExprStmt (xp F.PExtend [ cur; F.Local tmp ]) ])
  | TByteArray, Add -> Some [ F.ExprStmt (xp F.PExtend [ cur; e ]) ]
  | TByteArray, Mult -> redo F.PExtend
  | (TSet _ | TDict _), BitOr -> Some [ F.ExprStmt (xp F.PUpdate [ cur; e ]) ]
  | TSet _, (BitAnd | Sub | BitXor) -> redo F.PUpdate
  | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Div | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv) -> None

(* A dict view's value is its dict (the view's kind is its type's): read where it is used, as
   the list of its elements then, which keeps it live as CPython's view is *)
let view_list (w : dview) (d : F.expr) =
  match w with VKeys -> xp F.PListOf [ xp F.PKeys [ d ] ] | VValues -> xp F.PValues [ d ] | VItems -> xp F.PItems [ d ]
let view_val (e : expr) (v : F.expr) = match e.ty with TDictView (w, _, _) -> view_list w v | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> v
let rec nested_view (t : ty) =
  match t with
  | TDictView _ -> true
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t -> nested_view t
  | TTuple ts | TUnion ts -> List.exists nested_view ts
  | TDict (k, v) -> nested_view k || nested_view v
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TClass _
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TVar _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> false
(* a frozenset is a set here, whose text only its type tells apart *)
let rec has_frozen (t : ty) =
  match t with
  | TFrozenSet _ -> true
  | TDictView (_, k, v) -> has_frozen k || has_frozen v
  | TList t | TTupleOf t | TOptional t | TSet t -> has_frozen t
  | TTuple ts | TUnion ts -> List.exists has_frozen ts
  | TDict (k, v) -> has_frozen k || has_frozen v
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TClass _
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TVar _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> false
let view_text (e : expr) (v : F.expr) =
  match e.ty with
  | TDictView (w, _, _) -> F.Format [ str (dview_name w ^ "("); F.X (F.XShow true, [ view_list w v ]); str ")" ]
  | t when nested_view t -> outside "a dict view shown inside a %s" (ty_name t)
  | TFrozenSet t when (match[@warning "-4"] v with F.Local _ | F.Global _ -> true | _ -> false) && not (has_frozen t) ->
    F.Format [ str "frozenset("; F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ v ]; F.Int Z.zero ], str "", F.X (F.XShow false, [ v ])); str ")" ]
  | t when has_frozen t -> outside "a frozenset shown inside a %s" (ty_name t)
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TList _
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
  | TLiteral _ | TMaybe _ -> F.X (F.XShow false, [ v ])

let compare op a b =
  match cmpop op with
  | Some o -> xp (F.PCmp o) [ a; b ]
  | None -> (
    match op with
    | Is -> xp F.PIs [ a; b ]
    | IsNot -> xp F.PNot [ xp F.PIs [ a; b ] ]
    | In -> xp F.PContains [ a; b ]
    | NotIn -> xp F.PNot [ xp F.PContains [ a; b ] ]
    | Syntax.Ast.Eq
    | Syntax.Ast.NotEq
    | Syntax.Ast.Lt
    | Syntax.Ast.LtE
    | Syntax.Ast.Gt
    | Syntax.Ast.GtE -> assert false)

(* An expression whose value cannot change while other code runs before it is used. *)
let pure (e : F.expr) = match[@warning "-4"] e with F.Int _ | F.Bool _ | F.None_ | F.Str _ | F.Local _ | F.X (F.XFloat _, []) -> true | (F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> false

(* The test of a type on a value, a bool. *)
let rec type_test env (t : ty) (v : F.expr) : F.expr =
  match t with
  | TInt -> xp (F.PTypeIs 0) [ v ]
  | TBool -> xp (F.PTypeIs 1) [ v ]
  | TFloat -> xp (F.PTypeIs 2) [ v ]
  | TStr -> xp (F.PTypeIs 3) [ v ]
  | TNone -> xp (F.PTypeIs 4) [ v ]
  | TList _ -> xp (F.PTypeIs 5) [ v ]
  | TDict _ -> xp (F.PTypeIs 6) [ v ]
  | TSet _ -> xp (F.PTypeIs 7) [ v ]
  | TTuple _ | TTupleOf _ -> xp (F.PTypeIs 8) [ v ]
  | TBytes -> xp (F.PTypeIs 11) [ v ]
  | TByteArray -> xp (F.PTypeIs 12) [ v ]
  | TArray _ -> outside "a test for an array"
  | TFunc _ -> xp (F.PTypeIs 9) [ v ]
  | TClass c -> class_test env c v
  | TEnum e -> xp (F.PIsInst [ enum_index env e ]) [ v ]
  | TOptional t -> if pure v then F.Or (xp (F.PTypeIs 4) [ v ], type_test env t v) else outside "a test of an optional type"
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TDictView _
  | TFrozenSet _
  | TExcType
  | TTraceback
  | TFixed _
  | TVar _
  | TUnion _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> outside "a test of the type %s" (ty_name t)

and class_test env (c : cls) v =
  let c = canon c in
  if c.cbuiltin then xp (F.PIsExc [ xb c.cname ]) [ v ] else xp (F.PIsInst [ cls_index env c ]) [ v ]

let exc_of_cls env (c : cls) =
  let c = canon c in
  if c.cbuiltin then xb c.cname else F.XUser (cls_index env c)

(* The statements an expression needs first, in order (reversed while built). *)
type pre = F.stmt list ref

let push (pre : pre) s = pre := s :: !pre
let stmts_of (pre : pre) = List.rev !pre

(* Generators. A generator object is a list: its resume function, its state (0 not started,
   -1 finished, k suspended at the k-th resumption point), then the resume function's locals
   from 2 on (local i at index i). The resume function takes the generator and the value sent,
   and gives (True, the value yielded) or (False, the value returned). *)
let is_gen (t : ty) = match t with TIter _ | TGen _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false

let resume_mode (g : F.expr) (mode : F.expr) (v : F.expr) = F.X (F.XCallV, [ F.X (F.XPrim F.PGetItem, [ g; F.Int Z.zero ]); g; mode; v ])
let resume g sent = resume_mode g (F.Int Z.zero) sent
let gen_try_states : int list ref = ref []

(* resume functions -> their states inside a try: a generator left there is closed by CPython
   when it is collected (its handlers and finally run), which this run does not do *)
let gen_try_table : (int, int list) Hashtbl.t = Hashtbl.create 8

let has_yield (s : stmt) = exists_stmt (fun (s : stmt) -> match s.s with Yield _ | YieldFrom _ -> true | (Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Return _ | Break | Continue | Pass | Raise _ | Try _ | With _ | Await _ | SuperInit | BaseInit _) -> false) s
let body_yields (b : stmt list) = List.exists has_yield b

(* A body whose call makes a generator of its own: it yields, or it returns a call of a
   generator function (the form of an overridden generator method, or a nested one) *)
let rec fresh_gen_body (b : stmt list) =
  body_yields b
  || (match[@warning "-4"] b with
      | [ { s = Return (Some { e = Call ((Func f | Generic (f, _)), _, _); _ }); _ } ] -> f.generator <> None || fresh_gen_body f.body
      | _ -> false)

(* The locals assigned once, to a local def of a generator function (anywhere in the program,
   its nested functions too): a call of one makes a generator of its own *)
let gen_locals : (int, func option) Hashtbl.t = Hashtbl.create 16

(* A call that makes a generator of its own *)
let fresh_gen_call (x : expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) -> f.generator <> None || fresh_gen_body f.body
  | Call ((Method m | GenericMethod (m, _)), _, _) -> List.for_all (fun (m : meth) -> fresh_gen_body m.mbody) (m :: m.moverrides)
  | Call (Super m, _, _) -> fresh_gen_body m.mbody
  | CallValue ({ e = Local f; _ }, _, _) -> (match Hashtbl.find_opt gen_locals f.vid with Some (Some _) -> true | _ -> false)
  | _ -> false

(* The locals that alone hold the generators they are given: assigned only fresh ones, read only
   by a loop over them or next(), send(), close() and throw(), captured by no closure, neither
   a parameter nor shared. CPython closes such a generator as its function returns (its frame's
   last reference goes); left by an exception, the traceback keeps the frame. *)
let owned_gens : (int, bool) Hashtbl.t = Hashtbl.create 16

(* A generator body whose close may run something: a yield inside a try or a with (its own,
   or through the generator function its body returns a call of) *)
let rec closes_visibly (b : stmt list) =
  List.exists (exists_stmt (fun (s : stmt) ->
      match[@warning "-4"] s.s with
      | Try (t, hs, o, f) -> body_yields t || List.exists (fun (h : handler) -> body_yields h.hbody) hs || body_yields o || body_yields f
      | With (_, _, _, _, w) -> body_yields w
      | _ -> false)) b
  || (match[@warning "-4"] b with
      | [ { s = Return (Some { e = Call ((Func f | Generic (f, _)), _, _); _ }); _ } ] -> closes_visibly f.body
      | _ -> false)

let call_closes_visibly (x : expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) -> closes_visibly f.body
  | Call ((Method m | GenericMethod (m, _)), _, _) -> List.exists (fun (m : meth) -> closes_visibly m.mbody) (m :: m.moverrides)
  | Call (Super m, _, _) -> closes_visibly m.mbody
  | CallValue ({ e = Local f; _ }, _, _) -> (match Hashtbl.find_opt gen_locals f.vid with Some (Some g) -> closes_visibly g.body | _ -> true)
  | _ -> true

(* the owned locals some generator given to which may run something when closed *)
let visible_gens : (int, unit) Hashtbl.t = Hashtbl.create 16

(* where each local is first mentioned in the source: CPython numbers a function's locals in
   that order (its slots), and clears them the last first as the function returns *)
let first_ref : (int, int * int) Hashtbl.t = Hashtbl.create 16
let note_ref (v : var) (l : loc) =
  let k = (l.line, l.col) in
  match Hashtbl.find_opt first_ref v.vid with
  | Some k0 when Stdlib.compare k0 k <= 0 -> ()
  | _ -> Hashtbl.replace first_ref v.vid k

(* the owned module variables (of the first module, assigned at its top), by where they are
   first assigned: CPython clears the module's dict in that order at the program's end *)
let owned_globals : (var * (int * int)) list ref = ref []

let scan_gen_locals ?(root = "") (funcs : func list) (meths : meth list) =
  Hashtbl.reset gen_locals;
  let seen : func list ref = ref [] in   (* by identity: the records are cyclic *)
  let note (v : var) (f : func option) =
    match Hashtbl.find_opt gen_locals v.vid with
    | None -> Hashtbl.replace gen_locals v.vid f
    | Some _ -> Hashtbl.replace gen_locals v.vid None in
  let rec body (b : stmt list) =
    List.iter (iter_stmt (fun (s : stmt) ->
        match[@warning "-4"] s.s with
        | Assign (v, { e = Closure f; _ }) when f.generator <> None || fresh_gen_body f.body -> note v (Some f)
        | Assign (v, _) -> note v None
        | Unpack (vs, _) -> List.iter (fun v -> note v None) vs
        | _ -> ())) b;
    List.iter (iter_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with
        | Closure f when not (List.memq f !seen) -> seen := f :: !seen; body f.body
        | _ -> ())) (block_exprs b) in
  List.iter (fun (f : func) -> if not (List.memq f !seen) then (seen := f :: !seen; body f.body)) funcs;
  List.iter (fun (m : meth) -> body m.mbody) meths;
  (* then the owned generator locals, over the same bodies *)
  Hashtbl.reset owned_gens;
  Hashtbl.reset visible_gens;
  Hashtbl.reset first_ref;
  let bodies = List.map (fun (f : func) -> (f.name = "$init" && f.fmod = root && root <> "", f.body)) !seen
               @ List.map (fun (m : meth) -> (false, m.mbody)) meths in
  let vars : (int, var) Hashtbl.t = Hashtbl.create 16 and first_assign : (int, int * int) Hashtbl.t = Hashtbl.create 16 in
  let bad (v : var) = Hashtbl.replace owned_gens v.vid false in
  let good (v : var) = if not (Hashtbl.mem owned_gens v.vid) then Hashtbl.replace owned_gens v.vid true in
  let uses : (int, int) Hashtbl.t = Hashtbl.create 16 and allowed : (int, int) Hashtbl.t = Hashtbl.create 16 in
  let bump t (v : var) = Hashtbl.replace t v.vid (1 + Option.value (Hashtbl.find_opt t v.vid) ~default:0) in
  List.iter (fun (top, b) ->
      List.iter (iter_stmt (fun (s : stmt) ->
          match[@warning "-4"] s.s with
          | Assign (v, x) ->
            note_ref v s.sloc;
            Hashtbl.replace vars v.vid v;
            let k = (s.sloc.line, s.sloc.col) in
            (match Hashtbl.find_opt first_assign v.vid with
             | Some k0 when Stdlib.compare k0 k <= 0 -> ()
             | _ -> Hashtbl.replace first_assign v.vid k);
            let place_ok = match v.vglobal with None -> true | Some m -> top && m = root in
            if place_ok && not v.boxed && fresh_gen_call x then begin
              good v; if call_closes_visibly x then Hashtbl.replace visible_gens v.vid ()
            end else bad v
          | Unpack (vs, _) -> List.iter bad vs
          | ForList (_, { e = Local v; _ }, _) | ForIter (_, { e = Local v; _ }, _) -> bump allowed v
          | _ -> ())) b;
      List.iter (iter_expr (fun (x : expr) ->
          match[@warning "-4"] x.e with
          | Local v -> bump uses v; note_ref v x.loc
          | Call (Builtin { bk = GenOp _; _ }, { e = Local v; _ } :: _, _) -> bump allowed v
          | Closure f -> List.iter bad f.captures
          | _ -> ())) (block_exprs b)) bodies;
  Hashtbl.filter_map_inplace (fun vid ok ->
      Some (ok && Hashtbl.find_opt uses vid = Hashtbl.find_opt allowed vid)) owned_gens;
  owned_globals :=
    List.sort (fun (_, a) (_, b) -> Stdlib.compare a b)
      (Hashtbl.fold (fun vid ok acc ->
           match Hashtbl.find_opt vars vid with
           | Some v when ok && v.vglobal <> None && Hashtbl.mem visible_gens vid ->
             (v, Option.value (Hashtbl.find_opt first_assign vid) ~default:(0, 0)) :: acc
           | _ -> acc) owned_gens [])

let gen_store_mark = F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str (List.map Char.code [ '\000'; 'g'; 's' ]) ]))
(* where a generator's handler adds the frame's entry to the exception [x] it caught: written
   out once the lines the frame may run are known (gen_body) *)
let tb_mark_text = List.map Char.code [ '\000'; 't'; 'b' ]
let tb_mark (x : F.expr) = F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str tb_mark_text; x ]))

let spill ctx pre e = if pure e then e else (let t = fresh ctx in push pre (F.Assign (t, e)); F.Local t)

(* a op b kept in type [t]. A shift of a fixed-width integer by 64 or more shifts everything out,
   whatever the count: by 64, as the runtime takes a count past 64 bits. *)
let fixed_arith ctx pre (t : ty) op a b =
  match[@warning "-4"] t, (op : Syntax.Ast.binop) with
  | TFixed _, (LShift | RShift) ->
    let a = spill ctx pre a in
    let b = spill ctx pre b in
    keep_fixed t (arith op a (F.IfExp (xp (F.PCmp F.Gt0) [ b; int 64 ], int 64, b)))
  | _ -> keep_fixed t (arith op a b)

(* An int whose text is made: past 4300 digits, CPython's ValueError *)
let short_int ctx pre (a : F.expr) =
  match[@warning "-4"] a with
  | F.Int n when Z.numbits n < 14000 -> a
  | _ ->
    let a = spill ctx pre a in
    let limit = F.Int (Z.pow (Z.of_int 10) 4300) in
    push pre (F.If (F.Or (xp (F.PCmp F.GtE) [ a; limit ], xp (F.PCmp F.GtE) [ xp F.PNeg [ a ]; limit ]),
                    [ raise_ (new_exc "ValueError" [ str "Exceeds the limit (4300 digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit" ]) ], []));
    a

(* An int as a float: from halfway between the largest float and 2**1024 on, CPython's OverflowError *)
let float_of ctx pre (t : ty) (a : F.expr) =
  match[@warning "-4"] t, a with
  | TInt, F.Int n when Z.numbits n < 1000 -> xp F.PToFloat [ a ]
  | TInt, _ when !Syntax.Int_mode.bigint ->
    let a = spill ctx pre a in
    let limit = F.Int (Z.sub (Z.shift_left Z.one 1024) (Z.shift_left Z.one 970)) in
    push pre (F.If (F.Or (xp (F.PCmp F.GtE) [ a; limit ], xp (F.PCmp F.GtE) [ xp F.PNeg [ a ]; limit ]),
                    [ raise_ (new_exc "OverflowError" [ str "int too large to convert to float" ]) ], []));
    xp F.PToFloat [ a ]
  | _ -> xp F.PToFloat [ a ]

(* The same as spill, a local's value too: what a loop runs over, or a `with`'s manager, stays the object it
   was when the body assigns the local. *)
let hold ctx pre e = let t = fresh ctx in push pre (F.Assign (t, e)); F.Local t

(* A method the compiler generates (a dataclass's __repr__, __eq__, the default __str__...):
   no body of its own. *)
let generated (m : meth) = m.mast.body = [] && m.mhost = None

let unset_mark = xp F.PTuple [ str "\000unset" ]

(* What an __eq__ or a __ne__ that returns NotImplemented gives here *)
let declined = xp F.PTuple [ str "\000declined" ]
let has_declined r = xp (F.PCmp F.Eq0) [ r; declined ]

(* A field's name as CPython stores it (Syntax.Mangle has mangled the private ones, __x) *)
let pub (_ : cls) name = name

(* A store of field [fi] (named [name]) of [o], a pure expression: its name recorded where the
   object records its assignment order. *)
let set_field (c : cls) ci (o : F.expr) fi name (v : F.expr) =
  let name = pub c name in
  F.SetField (o, ci, fi, v)
  :: (if !track_order then
        let order = F.Field (o, ci, order_slot c) in
        [ F.If (xp F.PContains [ str name; order ], [], [ F.ExprStmt (xp F.PAppend [ order; str name ]) ]) ]
      else [])

(* An int constant: a u64 one above 2**63 - 1 is held as its int64 bits. *)
let int_lit (t : ty) (n : int64) =
  match[@warning "-4"] t with TFixed U64 when n < 0L -> Z.add (Z.of_int64 n) (Z.shift_left Z.one 64) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> Z.of_int64 n

(* A class default's value: a constant. *)
let rec const_value (x : expr) : F.expr =
  match x.e with
  | Int n -> F.Int (int_lit x.ty n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Float (f, _) -> F.X (F.XFloat f, [])
  | Bool b -> F.Bool b
  | Str t -> str t
  | None_ -> F.None_
  | Neg a -> xp F.PNeg [ const_value a ]
  | ToUnion (_, a) | WidenUnion a -> const_value a   (* a union's value is its member's *)
  | Local _
  | Const _
  | Self
  | Field _
  | Call _
  | Arith _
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
  | Bytes _ -> outside "a class default that is not a constant"

let rec classes_below (k : cls) = canon k :: List.concat_map classes_below (canon k).subclasses

(* A field not set on an object of [k]: its class's default (CPython's class attribute), if any. *)
let default_for (k : cls) (f : field) =
  match class_default_of k f.fname with
  | Some fd -> (match fd.fdefault with Some d -> Some (const_value d) | None -> None)
  | None -> None

(* A read of a field that may not be set: the class attribute CPython then finds (a dataclass's
   default, by the object's own class), or its AttributeError. *)
let checked_field env ctx (pre : pre) (o : F.expr) (c : cls) (f : field) =
  let o = spill ctx pre o in
  let t = fresh ctx in
  push pre (F.Assign (t, F.Field (o, cls_index env c, field_index c f)));
  let err = raise_ (new_exc "AttributeError" [ F.Format [ str "'"; xp F.PTypeName [ o ]; str (Printf.sprintf "' object has no attribute '%s'" (pub c f.fname)) ] ]) in
  let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (classes_below c) in
  let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
  let absent =
    if List.for_all (fun k -> default_for k f = None) ks then [ err ]
    else [ List.fold_right (fun k rest ->
        F.If (class_test env k o, (match default_for k f with Some d -> [ F.Assign (t, d) ] | None -> [ err ]), [ rest ])) ks err ] in
  push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local t; unset_mark ], absent, []));
  F.Local t

(* The classes with a field of the name a Protocol's attribute has, the deepest first *)
let protocol_classes env (name : string) =
  let has (k : cls) = k.ckind <> CKProtocol && List.exists (fun (g : field) -> g.fname = name) (layout k) in
  List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) (List.filter has env.classes)

(* A Protocol's attribute read: by the object's own class, each class with that field tested
   (the deepest first); a class answering it otherwise (a property, a class variable) stops. *)
let protocol_read env ctx (pre : pre) (o : F.expr) (name : string) (call : F.expr -> F.expr option) =
  let o = spill ctx pre o in
  let t = fresh ctx in
  let cases = List.map (fun (k : cls) ->
      let sub = ref [] in
      let v = match (if find_method k name <> None then call o else None) with
        | Some v -> v
        | None ->
          let g = List.find (fun (g : field) -> g.fname = name) (layout k) in
          if may_be_unset k g then checked_field env ctx sub o k g else F.Field (o, cls_index env k, field_index k g) in
      (class_test env k o, stmts_of sub @ [ F.Assign (t, v) ])) (protocol_classes env name) in
  let otherwise = match call o with Some v -> F.Assign (t, v) | None -> F.ExprStmt (F.Neg (F.Bool true)) in
  push pre (List.fold_right (fun (c, body) rest -> F.If (c, body, [ rest ])) cases otherwise);
  F.Local t
let protocol_field env ctx pre o (f : field) = protocol_read env ctx pre o f.fname (fun _ -> None)

(* A Protocol's attribute stored: into the object's own class's field, each class with it tested *)
let protocol_store env ctx (o : F.expr) (f : field) (v : F.expr) : F.stmt list =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  [ List.fold_right (fun (k : cls) rest ->
        let g = List.find (fun (g : field) -> g.fname = f.fname) (layout k) in
        F.If (class_test env k o, set_field k (cls_index env k) o (field_index k g) g.fname v, [ rest ])) (protocol_classes env f.fname) stuck ]

let store_field env ctx (c : cls) (o : F.expr) (f : field) (v : F.expr) : F.stmt list =
  if (canon c).ckind = CKProtocol then protocol_store env ctx o f v else set_field c (cls_index env c) o (field_index c f) f.fname v

(* A range loop's step: reversed(range(..., -2**63)) counts up by 2**63, which the HIR's int64
   holds as -2**63 again (its start the range's last value) *)
let range_step (start : expr) step =
  match[@warning "-4"] start.e with
  | Call (Builtin { bk = RangeLast; _ }, _, _) when step = Int64.min_int -> Z.neg (Z.of_int64 step)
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
  | Bytes _ | BigInt _ -> Z.of_int64 step

(* The causes `raise X from Y` gave: a dict from the exception (by identity) to its cause, a
   hidden global the start sets. *)
(* Tracebacks (e.__traceback__, the traceback module, an __exit__'s third argument): kept only
   by a program that reads them. As the runtime (tb_here, SNK_HERE_), each frame of the program's
   own an exception passes adds its entry, outermost first: a statement's line where it raised or
   a call in it did, a compound statement's (its test, its iterable) where its header did; a bare
   raise adds none. An entry is a tuple (function, file, line, source line, next entry or None);
   an exception's traceback is in a global dict, by identity. *)
let tb_watch = ref false
let mod_files : (string, string * string array) Hashtbl.t = Hashtbl.create 8

(* The host replayed (snakehead-formal interp, SNAKEHEAD_INTERP_REPLAY): the events of the trace the compiled
   program wrote (runtime trace.hpp), each (kind, name, its fields as written, its values
   decoded); host code's calls, returns, raises, its calls of script code and its lines are
   taken from them in order, each call checked against the one the program makes. *)
type host_event = { hkind : string; hname : string; hraw : string list }
let host_events : host_event list ref = ref []
let host_funcs_of : func list ref = ref []
let host_classes_of : cls list ref = ref []
let rec host_rooted (c : cls) = c.chost <> None || (match c.base with Some b -> host_rooted (canon b) | None -> false)

let unescape_field (t : string) =
  let b = Buffer.create (String.length t) in
  let n = String.length t in
  let rec go i =
    if i < n then
      if t.[i] = '\\' && i + 1 < n then begin
        Buffer.add_char b (match t.[i + 1] with 'n' -> '\n' | 't' -> '\t' | c -> c);
        go (i + 2)
      end else (Buffer.add_char b t.[i]; go (i + 1)) in
  go 0;
  Buffer.contents b

let parse_host_trace (text : string) : host_event list =
  List.filter_map (fun line ->
      let line = if String.length line > 0 && line.[String.length line - 1] = '\r' then String.sub line 0 (String.length line - 1) else line in
      if line = "" then None
      else match String.split_on_char '\t' line with
        | k :: rest ->
          let rest = List.map unescape_field rest in
          (match k, rest with
           | ("C" | "B"), name :: args -> Some { hkind = k; hname = name; hraw = args }
           | ("R" | "O" | "F" | "X" | "I"), v :: more -> Some { hkind = k; hname = v; hraw = more }
           | "E", [ c; m ] -> Some { hkind = k; hname = c; hraw = [ m ] }
           | "Q", [] -> Some { hkind = k; hname = ""; hraw = [] }
           | _ -> failwith ("an event of the host trace: " ^ line))
        | [] -> None) (String.split_on_char '\n' text)

(* the markers of safe points (safe_marked): no statement of the program has a negative id *)
let safe_id = -1
let block_safe_id = -2
let rec breaks_out (b : stmt list) =
  List.exists (fun (s : stmt) -> match[@warning "-4"] s.s with
      | Break -> true
      | If (_, a, c) -> breaks_out a || breaks_out c
      | Try (a, hs, c, d) -> breaks_out a || List.exists (fun (h : handler) -> breaks_out h.hbody) hs || breaks_out c || breaks_out d
      | With (_, _, _, _, a) -> breaks_out a
      | _ -> false) b
let sp_global env = global env { (Semantic.Check.new_var "$hsp" TInt) with vglobal = Some "$" }   (* safe points since the last event *)

let hglobal env name = global env { (Semantic.Check.new_var name (TList TNone)) with vglobal = Some "$" }
let trace_global env = hglobal env "$htrace"   (* the events: (kind, name, fields, values) *)
let tpos_global env = hglobal env "$htpos"     (* the next event's index *)
let objs_global env = hglobal env "$hobjs"     (* the objects numbered: [object, "h" or "o", n] *)
let count_global env = hglobal env "$hcount"   (* the objects numbered so far *)
let unseen_global env = hglobal env "$hunseen" (* the objects whose type script code cannot see *)
let cbexc_global env = hglobal env "$hcbexc"   (* what the script code host code called raised *)

let causes_global env =
  global env { (Semantic.Check.new_var "$causes" (TDict (TNone, TNone))) with vglobal = Some "$" }
(* e.__traceback__ ([e] pure): None where no frame added an entry; a stand-in where not kept *)
let tb_value (e : F.expr) = if !tb_watch then F.Field (e, 0, tb_slot) else str "<traceback>"

(* a virtual clock, in nanoseconds: each reading moves it on by one, sleep() by the time asked;
   time() counts from a fixed moment (2027-01-15) *)
let clock_global env =
  global env { (Semantic.Check.new_var "$clock" TInt) with vglobal = Some "$" }

(* random's generator: CPython's MT19937 (Modules/_randommodule.c), its state and position; a
   position of -1 until seeded (then seeded with 5489, as Snakehead's runtime does: CPython's
   own unseeded generator is seeded from the system's randomness) *)
let mt_global env = global env { (Semantic.Check.new_var "$mt" (TList TInt)) with vglobal = Some "$" }
let mti_global env = global env { (Semantic.Check.new_var "$mti" TInt) with vglobal = Some "$" }

let mt_mask = F.Int (Z.of_string "4294967295")
let band a b = xp (F.PBin F.BitAnd) [ a; b ]
let bxor a b = xp (F.PBin F.BitXor) [ a; b ]
let shr a k = xp (F.PBin F.RShift) [ a; F.Int (Z.of_int k) ]
let shl a k = xp (F.PBin F.LShift) [ a; F.Int (Z.of_int k) ]
let addi a b = xp (F.PBin F.Add) [ a; b ]
let subi a b = xp (F.PBin F.Sub) [ a; b ]
let muli a b = xp (F.PBin F.Mult) [ a; b ]
let zi s = F.Int (Z.of_string s)

(* init_genrand(s) *)
let mt_init_genrand env ctx (s : F.expr) : F.stmt list =
  let mt = F.Global (mt_global env) and i = fresh ctx in
  let prev = xp F.PGetItem [ mt; subi (F.Local i) (int 1) ] in
  [ F.SetGlobal (mt_global env, F.ListLit (F.TNone, List.init 624 (fun _ -> int 0)));
    F.SetIndex (mt, int 0, band s mt_mask);
    F.ForRange (i, int 1, int 624, Z.one,
                [ F.SetIndex (mt, F.Local i, band (addi (muli (zi "1812433253") (bxor prev (shr prev 30))) (F.Local i)) mt_mask) ]);
    F.SetGlobal (mti_global env, int 624) ]

(* random.seed(n): init_by_array of |n|'s 32-bit words *)
let mt_seed env ctx (n : F.expr) : F.stmt list =
  let mt = F.Global (mt_global env) in
  let key = fresh ctx and m = fresh ctx and i = fresh ctx and j = fresh ctx and k = fresh ctx and kl = fresh ctx in
  let li = F.Local i and lj = F.Local j in
  let prev = xp F.PGetItem [ mt; subi li (int 1) ] in
  let wrap = F.If (xp (F.PCmp F.GtE) [ li; int 624 ],
                   [ F.SetIndex (mt, int 0, xp F.PGetItem [ mt; int 623 ]); F.Assign (i, int 1) ], []) in
  [ F.Assign (m, xp F.PAbs [ n ]); F.Assign (key, F.ListLit (F.TNone, []));
    F.While (xp (F.PCmp F.Gt0) [ F.Local m; int 0 ],
             [ F.ExprStmt (xp F.PAppend [ F.Local key; band (F.Local m) mt_mask ]); F.Assign (m, shr (F.Local m) 32) ]);
    F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ F.Local key ]; int 0 ], [ F.ExprStmt (xp F.PAppend [ F.Local key; int 0 ]) ], []) ]
  @ mt_init_genrand env ctx (zi "19650218")
  @ [ F.Assign (i, int 1); F.Assign (j, int 0);
      F.Assign (kl, xp F.PLen [ F.Local key ]);
      F.ForRange (k, int 0, F.IfExp (xp (F.PCmp F.Gt0) [ F.Local kl; int 624 ], F.Local kl, int 624), Z.one,
                  [ F.SetIndex (mt, li, band (addi (addi (bxor (xp F.PGetItem [ mt; li ]) (muli (bxor prev (shr prev 30)) (zi "1664525")))
                                                     (xp F.PGetItem [ F.Local key; lj ])) lj) mt_mask);
                    F.Assign (i, addi li (int 1)); F.Assign (j, addi lj (int 1)); wrap;
                    F.If (xp (F.PCmp F.GtE) [ lj; F.Local kl ], [ F.Assign (j, int 0) ], []) ]);
      F.ForRange (k, int 0, int 623, Z.one,
                  [ F.SetIndex (mt, li, band (subi (bxor (xp F.PGetItem [ mt; li ]) (muli (bxor prev (shr prev 30)) (zi "1566083941"))) li) mt_mask);
                    F.Assign (i, addi li (int 1)); wrap ]);
      F.SetIndex (mt, int 0, zi "2147483648") ]

(* genrand_uint32, its result in the local [y] *)
let mt_next env ctx (y : int) : F.stmt list =
  let mt = F.Global (mt_global env) and mti = F.Global (mti_global env) in
  let kk = fresh ctx and t = fresh ctx in
  let at e = xp F.PGetItem [ mt; e ] in
  let ly = F.Local y in
  [ F.If (xp (F.PCmp F.Lt0) [ mti; int 0 ], mt_init_genrand env ctx (int 5489), []);
    F.If (xp (F.PCmp F.GtE) [ mti; int 624 ],
          [ F.ForRange (kk, int 0, int 624, Z.one,
                        [ F.Assign (t, xp (F.PBin F.BitOr) [ band (at (F.Local kk)) (zi "2147483648");
                                                             band (at (xp (F.PBin F.Mod) [ addi (F.Local kk) (int 1); int 624 ])) (zi "2147483647") ]);
                          F.SetIndex (mt, F.Local kk,
                                      bxor (bxor (at (xp (F.PBin F.Mod) [ addi (F.Local kk) (int 397); int 624 ])) (shr (F.Local t) 1))
                                        (F.IfExp (xp (F.PCmp F.Eq0) [ band (F.Local t) (int 1); int 0 ], int 0, zi "2567483615"))) ]);
            F.SetGlobal (mti_global env, int 0) ], []);
    F.Assign (y, at mti);
    F.SetGlobal (mti_global env, addi mti (int 1));
    F.Assign (y, bxor ly (shr ly 11));
    F.Assign (y, bxor ly (band (shl ly 7) (zi "2636928640")));
    F.Assign (y, bxor ly (band (shl ly 15) (zi "4022730752")));
    F.Assign (y, bxor ly (shr ly 18)) ]

(* each exception's __notes__ (add_note), by identity *)
let notes_global env =
  global env { (Semantic.Check.new_var "$notes" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* The hashes CPython keeps with the keys of a dict or set whose keys have a user __eq__: by the
   container's id, a dict of each key's hash when it went in; None after a key was taken out
   (CPython's table then has dummies, which change the order it meets equal hashes in) *)
let htab_global env =
  global env { (Semantic.Check.new_var "$htab" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* CPython's __context__: the exceptions being handled (a stack, innermost last) and the context
   each exception got, by identity; kept only by a program that reads __context__. *)
let track_context = ref false


(* Jobs (InterpreterPoolExecutor): each run at its submit, as SNAKEHEAD_MAX_WORKERS=0 runs them
   (a job reaches nothing of the caller's, its arguments are immutable: only what it prints
   could come otherwise, on worker threads); the jobs under way on such a pool, a global *)
let uses_jobs = ref false
let jobs_inline () = Sys.getenv_opt "SNAKEHEAD_MAX_WORKERS" = Some "0"
(* The depth of calls, a global: CPython's RecursionError past its limit. *)
let depth_global env = global env { (Semantic.Check.new_var "$depth" TInt) with vglobal = Some "$" }
let injob_global env =
  global env { (Semantic.Check.new_var "$injob" TInt) with vglobal = Some "$" }
let handling_global env =
  global env { (Semantic.Check.new_var "$handling" (TList TNone)) with vglobal = Some "$" }
let contexts_global env =
  global env { (Semantic.Check.new_var "$contexts" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* [x] gets the innermost exception being handled as its context: always ([over], a raise
   statement, as CPython sets it at each raise), or only when it has none (an exception the
   runtime raised, seen as it leaves a handler or is caught). Never itself. *)
let note_context env ctx ~over (x : F.expr) : F.stmt list =
  let st = F.Global (handling_global env) and cs = F.Global (contexts_global env) in
  let top = fresh ctx in
  let n = xp F.PLen [ st ] in
  let fresh_one = if over then F.Bool true else xp F.PNot [ xp F.PContains [ x; cs ] ] in
  [ F.If (F.And (xp (F.PCmp F.Gt0) [ n; F.Int Z.zero ], fresh_one),
          [ F.Assign (top, xp F.PGetItem [ st; F.Int Z.minus_one ]);
            (* None: a generator's finally run with no exception, where nothing was handled *)
            F.If (F.Or (xp F.PIs [ F.Local top; x ], xp F.PIs [ F.Local top; F.None_ ]), [],
                  [ F.ExprStmt (xp F.PSetItem [ cs; x; F.Local top ]) ]) ], []) ]

(* A handler's body (or a finally run for an exception [x]) with [x] being handled: pushed,
   popped however the body ends; an exception leaving it gets [x] as its context. *)
let handling env ctx (x : F.expr) (body : F.stmt list) : F.stmt list =
  let st = F.Global (handling_global env) in
  let y = fresh ctx in
  [ F.ExprStmt (xp F.PAppend [ st; x ]);
    F.Try ([ F.Try (body, [ ([ xb "BaseException" ],
                             F.Assign (y, F.X (F.XCurExc, [])) :: note_context env ctx ~over:false (F.Local y)
                             @ [ raise_ (F.Local y) ]) ], [], []) ],
           [], [], [ F.ExprStmt (xp F.PPop [ st ]) ]) ]

(* The objects whose dataclass __repr__ is under way (reprlib's recursive_repr: "..." for one met
   again inside its own repr), innermost last. *)
let reprs_global env =
  global env { (Semantic.Check.new_var "$reprs" (TList TNone)) with vglobal = Some "$" }

let enum_global env i =
  global env { (Semantic.Check.new_var (Printf.sprintf "$enum%d" i) (TList TNone)) with vglobal = Some "$" }

(* A Flag's values made so far, by value (CPython's _value2member_map_): its members first. *)
let flags_global env i =
  global env { (Semantic.Check.new_var (Printf.sprintf "$flags%d" i) (TDict (TNone, TNone))) with vglobal = Some "$" }

let flag_value (e : enum_) k = match snd (List.nth e.members k) with EInt v -> Z.of_int64 v | EStr _ -> Z.zero
let flag_mask (e : enum_) = List.fold_left (fun acc (_, v) -> match v with EInt k -> Z.logor acc (Z.of_int64 k) | EStr _ -> acc) Z.zero e.members
(* A type as a value: its text, <class 'module.Name'> (a built-in type's without a module), as
   CPython's repr gives it. *)
let class_text (c : cls) =
  if c.chost <> None then outside "a host class as a value";
  let m = py_module_of c in
  "<class '" ^ (if m = "" || m = "builtins" then "" else m ^ ".") ^ c.cname ^ "'>"

let enum_module (e : enum_) = Option.value (Hashtbl.find_opt mod_pynames e.emod) ~default:"__main__"

(* an Enum class's repr, EnumType's *)
let enum_text (e : enum_) =
  match e.ekind with
  | EFlag | EIntFlag -> "<flag '" ^ e.ename ^ "'>"
  | EPlain | EIntEnum | EStrEnum -> "<enum '" ^ e.ename ^ "'>"

let builtin_text name = "<class '" ^ name ^ "'>"

let static_type_text (t : ty) =
  match t with
  | TInt -> Some (builtin_text "int") | TFloat -> Some (builtin_text "float") | TBool -> Some (builtin_text "bool")
  | TStr -> Some (builtin_text "str") | TBytes -> Some (builtin_text "bytes") | TByteArray -> Some (builtin_text "bytearray")
  | TArray _ -> None
  | TNone -> Some (builtin_text "NoneType") | TList _ -> Some (builtin_text "list") | TDict _ -> Some (builtin_text "dict")
  | TSet _ -> Some (builtin_text "set") | TFrozenSet _ -> Some (builtin_text "frozenset")
  | TTuple _ | TTupleOf _ -> Some (builtin_text "tuple")
  | TClass c when (match c.ckind with CKTypedDict _ -> true | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> false) -> Some (builtin_text "dict")
  | TClass c -> Some (class_text (canon c))
  | TEnum e -> Some (enum_text e)
  | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFixed _ | TFunc _
  | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> None

let canonical_index (e : enum_) =
  List.filteri (fun _ (_, v) -> match v with EInt k -> k > 0L && Int64.logand k (Int64.sub k 1L) = 0L | EStr _ -> false) e.members
  |> List.map (fun m -> Option.get (index_of ( == ) m e.members))

(* A type's name as the runtime's TypeErrors give it (Lower.Lexpr.py_type_name) *)
let rec py_type_name (t : ty) =
  match[@warning "-4"] t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TBytes -> "bytes" | TByteArray -> "bytearray" | TArray _ -> "array"
  | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TFrozenSet _ -> "frozenset"
  | TTuple _ | TTupleOf _ -> "tuple"
  | TFixed k -> if fixed_is_float k then "float" else "int"
  | TLiteral (b, _) -> py_type_name b
  | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_type_name t ^ " | NoneType"
  | TEnum en -> en.ename
  | TUnion ts -> String.concat " | " (List.map py_type_name ts)
  | t -> ty_name t

(* A class the reflection on CPython calls a CLASS: a user's, not generic, frozen, a value struct
   or a special kind (the cases where its classification could differ are not run) *)
let plain_class (c : cls) =
  let c = canon c in
  let g = generic_of c in
  not (c.value || g.frozen || c.tparams <> [] || c.origin <> None || c.chost <> None || c.cbuiltin
       || Semantic.Reflect_types.is_runtime_class c)
  && (match c.ckind with CKPlain -> true | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> false)

let rec expr env ctx (pre : pre) (x : expr) : F.expr =
  (* (typeshed's `T | Any`, Hir.TMaybe: told by its type here, not followed) *)
  (match[@warning "-4"] x.ty with TMaybe _ -> outside "a value of the type %s" (ty_name x.ty) | _ -> ());
  let is_meta (c : expr) = match[@warning "-4"] c.e with Field (_, k, f) -> (is_dc_field k || is_field_info k) && f.fname = "metadata" | _ -> false in
  (match[@warning "-4"] x.e with
   | Call (Builtin { bk = Len; _ }, [ c ], _) when (match[@warning "-4"] c.ty with TList (TClass k) -> is_field_info k | _ -> false) ->
     rf_ok := c :: !rf_ok
   | _ -> ());
  (match[@warning "-4"] x.e with
   | Call (Builtin { bk = Len; _ }, [ c ], _) when is_meta c -> meta_ok := c :: !meta_ok
   | Call (Builtin { info = { bcall = CMethod ("get" | "__contains__"); _ }; _ }, c :: _, _) when is_meta c -> meta_ok := c :: !meta_ok
   | Compare ((In | NotIn), _, c) when is_meta c -> meta_ok := c :: !meta_ok
   | Call (Builtin { bk = Contains _; _ }, [ c; _ ], _) when is_meta c -> meta_ok := c :: !meta_ok   (* container, x *)
   | Index (c, _) when is_meta c -> meta_ok := c :: !meta_ok
   | _ -> ());
  match[@warning "-4"] x.e with
  | _ when (match[@warning "-4"] x.ty with TClass c -> is_dc_field c | _ -> false) -> outside "a dataclasses.Field as a value"
  | _ when (match[@warning "-4"] x.ty with TClass c -> is_field_info c | _ -> false) -> outside "a reflect.FieldInfo as a value"
  | _ when (match[@warning "-4"] x.ty with TList (TClass c) -> is_field_info c | _ -> false)
           && not (List.memq x !rf_ok) -> outside "reflect.fields() other than in a for loop or len()"
  | Field ({ e = Local v; _ }, c, f) when is_field_info c -> (
    match List.assoc_opt f.fname fi_attrs with
    | Some 3 when not (List.memq x !meta_ok) -> outside "a FieldInfo's metadata as a value"
    | Some i -> xp F.PGetItem [ F.Local (local ctx v); int i ]
    | None -> outside "reflect.FieldInfo.%s" f.fname)
  | Field (_, c, _) when is_field_info c -> outside "a reflect.FieldInfo as a value"
  | _ when (match[@warning "-4"] x.ty with TTupleOf (TClass c) -> is_dc_field c | _ -> false)
           && not (List.memq x !fields_ok) -> outside "dataclasses.fields() other than in a for loop"
  | Field (_, c, { fname = "metadata"; _ }) when is_dc_field c && not (List.memq x !meta_ok) ->
    outside "a dataclasses.Field's metadata as a value"
  | Field ({ e = Local v; _ }, c, f) when is_dc_field c -> (
    match List.assoc_opt f.fname dc_attrs with
    | Some i -> xp F.PGetItem [ F.Local (local ctx v); int i ]
    | None -> outside "dataclasses.Field.%s" f.fname)
  | Field (_, c, _) when is_dc_field c -> outside "a dataclasses.Field as a value"
  | Int n -> F.Int (int_lit x.ty n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Float (f, _) -> F.X (F.XFloat f, [])
  | Bool b -> F.Bool b
  | Str s -> str s
  | None_ -> F.None_
  | Local v -> read_var env ctx v
  | Const k -> (
    match k.kruntime with
    | Some SysArgv ->
      (* the program's path as the command named it, as CPython's sys.argv (no arguments) *)
      F.ListLit (F.TNone, [ str !program_path ])
    | Some _ -> outside "the runtime's constant %s" k.kname
    | None -> expr env ctx pre k.kvalue)
  | Self -> (match ctx.self with Some i -> F.Local i | None -> outside "self outside a method")
  | Field (o, c, _) when (match (canon c).ckind with CKErased _ -> true | (CKPlain | CKNamedTuple | CKTypedDict _ | CKProtocol) -> false) -> expr env ctx pre o
  (* a field the host's own code sets (its constructor does): in no event of the trace *)
  | Field (_, c, f) when !host_on && List.exists (fun (k : cls) -> k.chost <> None && List.exists (fun (g : field) -> g.fname = f.fname) k.fields) (canon c :: strict_ancestors (canon c)) ->
    outside "a host class's field"
  | Field (o, c, f) -> (
    let i = field_index c f in
    match exprs env ctx pre [ o ] with
    | [ o ] when (canon c).ckind = CKProtocol -> protocol_field env ctx pre o f
    | [ o ] when may_be_unset c f -> checked_field env ctx pre o c f
    | [ o ] -> F.Field (o, cls_index env c, i)
    | _ -> assert false)
  | Call (callee, args, order) -> call env ctx pre x callee args order
  | Arith (op, a, b) when (match x.ty with TEnum e -> is_flag e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    let e = match x.ty with TEnum e -> e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> assert false in
    let ci = enum_index env e in
    two env ctx pre (fun a b -> F.Call (F.Func (fidx env (KFlagOf e)), [ xp (F.PBin (binop op)) [ F.Field (a, ci, 1); F.Field (b, ci, 1) ] ])) a b
  | Arith (op, a, b) -> (
    match ((op : Syntax.Ast.binop), a.ty, b.ty) with
    | _, TFixed F32, _ | _, _, TFixed F32 when x.ty = TFixed F32 -> outside "f32 arithmetic kept in f32"
    | _, TFixed F32, _ | _, _, TFixed F32 -> two env ctx pre (arith op) a b   (* an f32 is a float: arithmetic gives a float *)
    | _, TFixed _, _ | _, _, TFixed _ -> two env ctx pre (fixed_arith ctx pre x.ty op) a b
    | Mult, TStr, TInt | Mult, TInt, TStr -> two env ctx pre (fun a b -> xp F.PStrMul [ a; b ]) a b
    | Mult, TList elem, TInt | Mult, TInt, TList elem ->
      two env ctx pre (fun a' b' ->
          let a' = spill ctx pre a' and b' = spill ctx pre b' in
          let xs, n = (match[@warning "-4"] a.ty with TList _ -> (a', b') | _ -> (b', a')) in
          List.iter (push pre) (list_repeat_check elem xs n);
          arith op a' b') a b
    | Pow, TFloat, (TFloat | TInt | TBool) | Pow, (TInt | TBool), TFloat -> (
      (* a finite float ** past the range: CPython's OverflowError from errno, (34, strerror(ERANGE)) *)
      match !erange_text with
      | None -> outside "a float ** without the C library's ERANGE text"
      | Some why ->
        two env ctx pre (fun a b ->
            let a = spill ctx pre a and b = spill ctx pre b in
            let fl v = xp F.PToFloat [ v ] in
            let finite v = xp (F.PCmp F.Eq0) [ xp (F.PBin F.Sub) [ fl v; fl v ]; F.X (F.XFloat 0.0, []) ] in
            let r = xp (F.PFloatOp 60) [ fl a; fl b ] in
            let inf = xp (F.PCmp F.Eq0) [ xp F.PAbs [ r ]; F.X (F.XFloat Float.infinity, []) ] in
            (* (0.0 to a power below 0 is the operation's own ZeroDivisionError) *)
            let zero = xp (F.PCmp F.Eq0) [ fl a; F.X (F.XFloat 0.0, []) ] in
            push pre (F.If (F.And (finite a, F.And (finite b, F.And (inf, xp F.PNot [ zero ]))), [ raise_ (new_exc "OverflowError" [ int 34; str why ]) ], []));
            arith op a b) a b)
    | (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Div | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> keep_fixed x.ty (two env ctx pre (arith op) a b))
  | Neg a -> keep_fixed x.ty (xp F.PNeg (exprs env ctx pre [ a ]))
  | Not a -> xp F.PNot (exprs env ctx pre [ a ])
  | Compare ((In | NotIn) as op, a, b) ->
    (match exprs env ctx pre [ a; b ] with [ a; b ] -> compare op a b | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeOf b; _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    (match exprs env ctx pre [ a; b ] with
     | [ a; b ] ->
       let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; xp F.PTypeName [ b ] ] in
       if op = Is || op = Eq then same else xp F.PNot [ same ]
     | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeRef (TClass c); _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    let a = expr env ctx pre a in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; str (canon c).cname ] in
    if op = Is || op = Eq then same else xp F.PNot [ same ]
  | Compare (((Is | Eq | IsNot | NotEq) as op), ({ ty = TType _; _ } as a), ({ ty = TType _; _ } as b)) ->
    (* type values: their texts *)
    (match exprs env ctx pre [ a; b ] with
     | [ a; b ] -> let same = xp (F.PCmp F.Eq0) [ a; b ] in if op = Is || op = Eq then same else xp F.PNot [ same ]
     | _ -> assert false)
  | Compare (((Eq | NotEq) as op), a, b) when user_eq a.ty || user_eq b.ty -> (
    let direct t = match t with TClass _ | TOptional (TClass _) -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
    match exprs env ctx pre [ a; b ] with
    | [ va; vb ] when direct a.ty || direct b.ty -> rich_eq env ctx pre ~ne:(op = NotEq) a.ty b.ty va vb
    | [ va; vb ] ->
      let r = deep_eq env ctx pre a.ty va vb in
      if op = Eq then r else xp F.PNot [ r ]
    | _ -> assert false)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TSet _ | TFrozenSet _; _ } as a), ({ ty = TSet _ | TFrozenSet _; _ } as b)) -> (
    (* subset and superset: by the differences' sizes *)
    match exprs env ctx pre [ a; b ] with
    | [ va; vb ] ->
      let va = spill ctx pre va and vb = spill ctx pre vb in
      let within x y = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.Sub) [ x; y ] ]; int 0 ] in
      let fewer x y = xp (F.PCmp F.Lt0) [ xp F.PLen [ x ]; xp F.PLen [ y ] ] in
      (match op with
       | LtE -> within va vb
       | GtE -> within vb va
       | Lt -> F.And (within va vb, fewer va vb)
       | Syntax.Ast.Eq
       | Syntax.Ast.NotEq
       | Syntax.Ast.Gt
       | Syntax.Ast.Is
       | Syntax.Ast.IsNot
       | Syntax.Ast.In
       | Syntax.Ast.NotIn -> F.And (within vb va, fewer vb va))
    | _ -> assert false)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TClass ca; _ } as a), ({ ty = TClass cb; _ } as b))
    when canon ca == canon cb && (is_namedtuple (canon ca) || List.exists (fun (k : cls) -> k.dataclass && k.dorder) (user_mro (canon ca))) ->
    (* @dataclass(order=True): the compared fields as tuples, as CPython's generated __lt__; a
       NamedTuple: its fields, as a tuple *)
    let c = canon ca in
    if hierarchy_unset c then outside "an ordered dataclass whose field may be unset";
    let compared =
      if is_namedtuple c then layout c
      else
        let data = List.find (fun (k : cls) -> k.dataclass && k.dorder) (user_mro c) in
        List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) data.dfields) (layout c) in
    let ci = cls_index env c in
    (* a field as a value Prims orders: plain values, lists of them, NamedTuples as tuples *)
    let rec plain t = match t with TInt | TFloat | TStr | TBool -> true | TList t | TTupleOf t -> plain t | TTuple ts -> List.for_all plain ts | (TBytes | TByteArray | TArray _ | TNone | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
    let rec as_val v (t : ty) = match t with
      | _ when plain t -> v
      | TClass k when is_namedtuple (canon k) ->
        let k = canon k in
        let o = v in
        xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (o, cls_index env k, field_index k f)) f.fty) (layout k))
      | TClass k when (let k = canon k in
                       let rec no_float t = match t with TFloat -> false | TList t | TTupleOf t -> no_float t | TTuple ts -> List.for_all no_float ts | (TInt | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true in
                       (match subtree k with [ k' ] -> k' == k | _ -> false)
                       && (not (hierarchy_unset k))
                       && (match List.find_opt (fun (d : cls) -> d.dataclass) (user_mro k) with
                           | Some d -> d.dorder && d.deq && List.for_all (fun (f : field) -> no_float f.fty) d.dfields
                           | None -> false)
                       && not (List.exists (fun m -> List.exists (fun k -> own_meth k m) (user_mro k)) [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__" ])) ->
        (* a nested ordered dataclass: its compared fields as a tuple (with no float, == and the
           order of the tuples are those of the objects, identity aside) *)
        let k = canon k in
        let d = List.find (fun (d : cls) -> d.dataclass) (user_mro k) in
        let fs = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) d.dfields) (layout k) in
        xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (v, cls_index env k, field_index k f)) f.fty) fs)
      | TInt
      | TFloat
      | TBool
      | TStr
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TList _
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
      | TLiteral _ | TMaybe _ -> outside "an ordered class with a field Prims does not order" in
    (match exprs env ctx pre [ a; b ] with
     | [ va; vb ] ->
       let va = spill ctx pre va in
       let vb = spill ctx pre vb in
       let tup v = xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (v, ci, field_index c f)) f.fty) compared) in
       (* a subclass's object compared with its base's is not modelled (CPython: NotImplemented) *)
       push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PTypeName [ va ]; xp F.PTypeName [ vb ] ], [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
       if is_namedtuple c then compare op (tup va) (tup vb)
       else
         (* (one dataclass object is not less than itself, whatever its fields say) *)
         F.IfExp (xp F.PIs [ va; vb ], F.Bool (op = Syntax.Ast.LtE || op = Syntax.Ast.GtE), compare op (tup va) (tup vb))
     | _ -> assert false)
  | Compare (op, a, b) ->
    (* an int the checker promoted (the ToFloat at the int's own place) compares exactly; an
       explicit float(n) (at the call's place) is the rounded float *)
    let unf (e : expr) = match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e in
    (match exprs env ctx pre [ unf a; unf b ] with [ va; vb ] -> compare op (view_val a va) (view_val b vb) | _ -> assert false)
  | Chain (es, ops) ->
    (* a < b < c: each operand evaluated once, the comparisons stopping at the first false *)
    let t = fresh ctx in
    let first = let e = List.hd es in expr env ctx pre (match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e) in
    let rec go prev es ops =
      match (es, ops) with
      | e :: es', op :: ops' ->
        let sub = ref [] in
        let e = match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e in
        let v = spill ctx sub (expr env ctx sub e) in
        let rest = if es' = [] then [] else [ F.If (F.Local t, go v es' ops', []) ] in
        stmts_of sub @ [ F.Assign (t, compare op prev v) ] @ rest
      | _, _ -> [] in
    let p0 = spill ctx pre first in
    List.iter (push pre) (go p0 (List.tl es) ops);
    F.Local t
  | And l -> andor env ctx pre x true l
  | Or l -> andor env ctx pre x false l
  | IfExp (c, a, b) ->
    let c = cond env ctx pre c in
    let sa = ref [] and sb = ref [] in
    let a = expr env ctx sa a and b = expr env ctx sb b in
    if !sa = [] && !sb = [] then F.IfExp (c, a, b)
    else (
      let t = fresh ctx in
      push pre (F.If (c, stmts_of sa @ [ F.Assign (t, a) ], stmts_of sb @ [ F.Assign (t, b) ]));
      F.Local t)
  | Index (({ ty = TDict (kt, _); _ } as a), i) when user_eq kt -> (
    match exprs env ctx pre [ a; i ] with
    | [ d; k ] -> Option.get (user_keyed env ctx pre kt ~is_set:false "getitem" d [ k ])
    | _ -> assert false)
  | Index (a, i) -> xp F.PGetItem (exprs env ctx pre [ a; i ])
  | ListLit es -> F.ListLit (F.TNone, exprs env ctx pre es)
  | TupleLit es -> xp F.PTuple (exprs env ctx pre es)
  | Pack parts ->
    let es = exprs env ctx pre (List.map fst parts) in
    let pieces = List.map2 (fun e (_, spread) -> if spread then xp F.PTupleOf [ e ] else xp F.PTuple [ e ]) es parts in
    (match pieces with
     | [] -> xp F.PTuple []
     | p :: r -> if List.for_all (fun (_, s) -> not s) parts then xp F.PTuple es
       else List.fold_left (fun acc p -> xp (F.PBin F.Add) [ acc; p ]) p r)
  | Format parts ->
    let vals = List.filter_map (function FValue e | FFixed (e, _) -> Some e | FLit _ -> None) parts in
    (* an int too long to be text: the error, once the values are there (one that comes before an operand's
       own effects has its test there, snakehead::int_text) *)
    let texts = List.filter_map (function FValue e -> Some (e.ty = TInt) | FFixed _ -> Some false | FLit _ -> None) parts in
    let vs = exprs env ctx pre vals in
    let vs = if List.mem true texts then List.map2 (fun int v -> if int then short_int ctx pre v else v) texts (List.map (spill ctx pre) vs) else vs in
    let vs = ref vs in
    F.Format (List.map (function
        | FLit s -> str s
        | FValue e ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          view_text e v
        | FFixed (_, k) ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          xp F.PFormat [ v; str (Printf.sprintf ".%df" k) ]) parts)
  | ToFloat a -> float_of ctx pre a.ty (List.hd (exprs env ctx pre [ a ]))
  | Widen ({ ty = TFixed F32; _ } as y) -> expr env ctx pre y   (* an f32 is a float *)
  | Widen { e = Widen ({ ty = TFixed U64; _ } as y); _ } when not !Syntax.Int_mode.bigint ->
    (* int(x) of a u64 (Builtins.int_of): one above 2**63 - 1 does not fit a 64-bit int *)
    let v = spill ctx pre (expr env ctx pre y) in
    push pre (F.If (xp (F.PCmp F.GtE) [ v; F.Int (Z.shift_left Z.one 63) ],
                    [ raise_ (new_exc "OverflowError" [ str "a u64 value above 2**63 - 1 does not fit in an int" ]) ], []));
    v
  | Widen y -> expr env ctx pre y
  | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) -> expr env ctx pre a
  | IsInstance (a, k) -> (
    match a.ty with
    | TUnion ts -> let v = spill ctx pre (expr env ctx pre a) in type_test env (List.nth ts k) v
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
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
    | TAny
    | TType _
    | TLiteral _ | TMaybe _ -> outside "isinstance of a value that is not a union")
  | InstanceOf (a, c) -> class_test env c (expr env ctx pre a)
  | NarrowedAs (a, c, attr, use) -> (
    match use with
    | Passed when attr <> None ->
      (* getattr(x, "a") of a field only a subclass has: CPython's AttributeError on another object *)
      let n = Option.get attr in
      let v = spill ctx pre (expr env ctx pre a) in
      let msg = F.Format [ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ] in
      push pre (F.If (xp F.PNot [ class_test env c v ], [ raise_ (new_exc "AttributeError" [ msg ]) ], []));
      v
    | Passed | KeyOf | Raises _ -> expr env ctx pre a
    | Attr n | AttrStore n ->
      (* None, or another object, has no such attribute: CPython's AttributeError *)
      let v = spill ctx pre (expr env ctx pre a) in
      let msg = F.Format ([ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ]
                          @ (match use with AttrStore _ -> [ str " and no __dict__ for setting new attributes" ] | (Passed | KeyOf | Raises _ | Attr _) -> [])) in
      let msg = match use with
        | AttrStore _ -> F.IfExp (xp F.PIs [ v; F.None_ ], msg, F.Format [ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ])
        | Passed | KeyOf | Raises _
        | Attr _ -> msg in
      push pre (F.If (xp F.PNot [ class_test env c v ], [ raise_ (new_exc "AttributeError" [ msg ]) ], []));
      v)
  | TypeOf a when !host_on ->
    let v = spill ctx pre (expr env ctx pre a) in
    unseen_check env ctx pre a v;
    type_text env ctx pre a v
  | TypeOf a -> type_text env ctx pre a (spill ctx pre (expr env ctx pre a))
  | TypeRef t -> (match static_type_text t with Some x -> str x | None -> outside "the type %s as a value" (ty_name t))
  | Closure f ->
    let caps = List.map (fun (v : var) -> F.Local (local ctx v)) f.captures in
    let caps = if f.captures_self <> None then (match ctx.self with Some s -> F.Local s | None -> outside "self in a closure") :: caps else caps in
    F.X (F.XFn (fidx env (KFunc f)), caps)
  | GenericRef (f, tys) -> expr env ctx pre { x with e = FuncRef (mono f tys) }
  | FuncRef f ->
    if f.extern <> None then outside "a host function";
    F.X (F.XFn (fidx env (KFunc f)), [])
  | BoundMethod (o, m) -> F.X (F.XFn (fidx env (KInvoke m)), exprs env ctx pre [ o ])
  | NotNone (a, Passed) -> expr env ctx pre a  (* CPython passes the None on *)
  | NotNone (a, use) ->
    let v = spill ctx pre (expr env ctx pre a) in
    let what = match use with
      | Passed -> new_exc "TypeError" [ str "an object that is no longer None was expected" ]
      | Attr n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s'" n) ]
      | AttrStore n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s' and no __dict__ for setting new attributes" n) ]
      | KeyOf -> new_exc "KeyError" [ F.None_ ]
      | Raises text -> new_exc "TypeError" [ str text ] in
    push pre (F.If (xp F.PIs [ v; F.None_ ], [ raise_ what ], []));
    v
  | HasField (o, f, may_none) -> (
    match o.ty with
    | TClass c | TOptional (TClass c) ->
      let v = spill ctx pre (expr env ctx pre o) in
      let set = if may_be_unset c f then xp (F.PCmp F.NotEq) [ F.Field (v, cls_index env c, field_index c f); unset_mark ] else F.Bool true in
      (* not set, the class attribute the object's class gives answers *)
      let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (classes_below c) in
      let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
      let set = if may_be_unset c f && List.exists (fun k -> default_for k f <> None) ks then
          F.Or (set, List.fold_right (fun k rest -> F.IfExp (class_test env k v, F.Bool (default_for k f <> None), rest)) ks (F.Bool false))
        else set in
      if may_none || (match o.ty with TOptional _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) then F.And (xp F.PNot [ xp F.PIs [ v; F.None_ ] ], set) else set
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
    | TTuple _
    | TTupleOf _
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
    | TLiteral _ | TMaybe _ -> outside "hasattr of a %s" (ty_name o.ty))
  | CallValue (f, args, order) ->
    if order = List.init (List.length args) Fun.id then F.X (F.XCallV, exprs env ctx pre (f :: args))
    else begin
      (* the function first, then the arguments in the order written, passed in parameter order *)
      let fv = spill ctx pre (expr env ctx pre f) in
      ordered env ctx pre (fun xs -> F.X (F.XCallV, fv :: xs)) args order None
    end
  | Truth a -> truth (expr env ctx pre a)
  | IsNone (a, is_) ->
    let t = xp F.PIs [ expr env ctx pre a; F.None_ ] in
    if is_ then t else xp F.PNot [ t ]
  | Operator (_, _, m, a, b) -> F.Call (F.Func (fidx env (KMeth m)), exprs env ctx pre [ a; b ])
  | Comp (ss, v) ->
    List.iter (push pre) (block env ctx ss);
    read_var env ctx v
  | EnumMember (e, k) ->
    let i = enum_index env e in
    xp F.PGetItem [ F.Global (enum_global env i); int k ]
  | Bytes b -> xp F.PBytes [ F.Str (List.init (String.length b) (fun i -> Char.code b.[i])) ]

(* a op b of two values of a Flag: the combination's value *)
and flag_arith env ctx pre (en : enum_) op a b =
  let ci = enum_index env en in
  let a = spill ctx pre a in
  F.Call (F.Func (fidx env (KFlagOf en)), [ xp (F.PBin (binop op)) [ F.Field (a, ci, 1); F.Field (b, ci, 1) ] ])

and read_var env ctx (v : var) =
  if v.vglobal <> None then F.Global (global env v)
  else if v.boxed then xp F.PGetItem [ F.Local (local ctx v); int 0 ]
  else F.Local (local ctx v)

and two env ctx pre f a b = match exprs env ctx pre [ a; b ] with [ a; b ] -> f a b | _ -> assert false

(* Expressions evaluated in order: where a later one needs statements first, the earlier ones'
   values are kept in locals before them. *)
and exprs env ctx (pre : pre) (es : expr list) : F.expr list =
  let done_ = ref [] in
  List.iter (fun e ->
      let sub = ref [] in
      let v = expr env ctx sub e in
      if !sub <> [] then begin
        done_ := List.map (spill ctx pre) (List.rev !done_) |> List.rev;
        pre := !sub @ !pre
      end;
      done_ := v :: !done_) es;
  List.rev !done_

(* A condition: a bool. *)
and cond env ctx pre (c : expr) =
  let v = expr env ctx pre c in
  if c.ty = TBool then v else truth v

and andor env ctx pre (x : expr) is_and l =
  match l with
  | [] -> F.Bool is_and
  | [ a ] -> expr env ctx pre a
  | _ when x.ty = TBool && List.for_all (fun (a : expr) -> a.ty = TBool) l ->
    let subs = List.map (fun a -> let sub = ref [] in let v = expr env ctx sub a in (sub, v)) l in
    if List.for_all (fun (s, _) -> !s = []) (List.tl subs) then begin
      List.iter (fun s -> pre := !s @ !pre) [ fst (List.hd subs) ];
      let vs = List.map snd subs in
      List.fold_right (fun a acc -> match acc with None -> Some a | Some b -> Some (if is_and then F.And (a, b) else F.Or (a, b))) vs None |> Option.get
    end else andor_stmts env ctx pre is_and l
  | _ -> andor_stmts env ctx pre is_and l

(* `a and b`, `a or b` of any values: the first operand deciding is the value *)
and andor_stmts env ctx pre is_and l =
  let t = fresh ctx in
  let rec go = function
    | [] -> []
    | a :: r ->
      let sub = ref [] in
      let v = expr env ctx sub a in
      let rest = go r in
      stmts_of sub @ [ F.Assign (t, v) ] @ (if r = [] then [] else
                                             if is_and then [ F.If (truth (F.Local t), rest, []) ] else [ F.If (truth (F.Local t), [], rest) ]) in
  List.iter (push pre) (go l);
  F.Local t

(* A call with its arguments in parameter order, evaluated in the order given (the defaults
   left out of it after). *)
(* replayed: a loop's safe point (SPEC.md 4.6, as the lowering places it: Effects.polls), the
   first statement of its body, a marker; a range loop's outside a generator without a break,
   strip-mined, once per block *)
and safe_marked ctx (s : stmt) =
  let mark (b : stmt list) id = match b with { id = i; _ } :: _ when i = safe_id || i = block_safe_id -> b | _ -> { s = Pass; id; sloc = s.sloc } :: b in
  if not (!host_on && Semantic.Effects.polls s) then s
  else match[@warning "-4"] s.s with
    | While (c, b) -> { s with s = While (c, mark b safe_id) }
    | ForRange (v, a, z, k, b) ->
      { s with s = ForRange (v, a, z, k, mark b (if ctx.in_gen || breaks_out b then safe_id else block_safe_id)) }
    | ForList (v, x, b) -> { s with s = ForList (v, x, mark b safe_id) }
    | ForIter (v, x, b) -> { s with s = ForIter (v, x, mark b safe_id) }
    | _ -> s

(* replayed: an object host code made whose type script code cannot see, its type read: the
   trace's fatal error (the next event) *)
and unseen_check env ctx pre (a : expr) v =
  if !host_on && (match[@warning "-4"] a.ty with TClass c -> host_rooted (canon c) | _ -> false) then begin
    let e = fresh ctx and k = fresh ctx and src = fresh ctx in
    push pre (F.Assign (k, int 0));
    push pre (F.Assign (src, F.Global (unseen_global env)));
    push pre (F.ListLoop (e, src, k, [ F.If (xp F.PIs [ F.Local e; v ], [ F.ExprStmt (F.Call (F.Func (fidx env (KHostLoop false)), [])) ], []) ]))
  end

(* a host function's or method's call, replayed: checked against the trace, its result the trace's *)
and host_called env (h : extern) (xs : F.expr list) =
  F.Call (F.Func (fidx env KHostCall), [ str h.cpp; F.ListLit (F.TNone, xs) ])

and ordered env ctx pre (mk : F.expr list -> F.expr) (args : expr list) (order : int list) (target : int option) =
  let n = List.length args in
  let rest = List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
  let perm = order @ rest in
  if perm = List.init n Fun.id then mk (exprs env ctx pre args)
  else
    match target with
    | Some f ->
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      F.Call (F.Func (fidx env (KPerm (f, perm))), xs)
    | None ->
      (* evaluate in the order given into locals, then call *)
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      let ts = List.map (spill ctx pre) xs in
      let by_param = List.init n (fun i -> List.nth ts (Option.get (index_of ( = ) i perm))) in
      mk by_param

and recv_targs (args : expr list) =
  match[@warning "-4"] args with { ty = TClass c | TOptional (TClass c); _ } :: _ -> c.targs | _ -> []

and call env ctx pre (x : expr) callee args order =
  let direct k = let f = fidx env k in ordered env ctx pre (fun xs -> F.Call (F.Func f, xs)) args order (Some f) in
  match callee with
  | Generic (f, tys) -> call env ctx pre x (Func (mono f (resolve_targs f tys args))) args order
  | GenericMethod (m, tys) when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args @ tys))) args order
  | Method m when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args))) args order
  | GenericMethod (m, tys) when not (List.mem_assq m !inst_binds) ->
    call env ctx pre x (Method (method_instance m (List.map subst_binds tys))) args order
  | GenericMethod (m, _) when List.mem_assq m !inst_binds -> call env ctx pre x (Method m) args order
  | GenericMethod (m, _) when constrained_method m && m.mmono = [] -> outside "a constrained method's type arguments"
  | GenericMethod (m, _) -> call env ctx pre x (Method m) args order
  | Method m when method_by_args m args != m -> call env ctx pre x (Method (method_by_args m args)) args order
  | Method m when List.mem_assq m !inst_binds ->
    (* a constrained method's copy: called directly (C++'s template is never virtual) *)
    if m.moverrides <> [] then outside "an overridden constrained method";
    direct (KMeth m)
  | Method m when constrained_method m && m.mmono = [] -> outside "a constrained method's type arguments"
  | Func ({ extern = Some h; _ }) when !host_on -> ordered env ctx pre (host_called env h) args order None
  | Method ({ mhost = Some h; _ }) when !host_on -> ordered env ctx pre (host_called env h) args order None
  | Func f ->
    if f.extern <> None then outside "a host function (%s)" f.name;
    direct (KFunc f)
  | Method m ->
    if m.mhost <> None then outside "a host method";
    if generated m then direct (KMeth m)
    (* a Protocol's property: a field of the object's class, or a property of it *)
    else if (canon m.mcls).ckind = CKProtocol && is_property m && List.length args = 1 && protocol_classes env m.mname <> [] then
      protocol_read env ctx pre (expr env ctx pre (List.hd args)) m.mname (fun o -> Some (F.X (F.XInvoke (mname env m.mname), [ o ])))
    else if m.mvirtual || m.moverrides <> [] || (canon m.mcls).subclasses <> [] then
      ordered env ctx pre (fun xs -> F.X (F.XInvoke (mname env m.mname), xs)) args order None
    else direct (KMeth m)
  | Super m -> direct (KMeth m)
  | Ctor (c, _) when (match (canon c).ckind with CKErased _ -> true | (CKPlain | CKNamedTuple | CKTypedDict _ | CKProtocol) -> false) -> (
    (* a Protocol's wrapper of a conforming object: the object itself, as CPython keeps it *)
    match args with [ a ] -> expr env ctx pre a | _ -> outside "a Protocol wrapper")
  | Ctor (c, _) when is_typeddict c ->
    (* the keys given, in the order given, and their values; a missing key's field None *)
    let c = canon c in
    let ci = cls_index env c in
    let names = List.map (fun i -> str (List.nth (layout c) i).fname) order in
    let lead = if field_offset c = 1 then [ xp F.PList [] ] else [] in
    ordered env ctx pre (fun xs -> F.Call (F.Ctor (ci, 0), lead @ xs @ [ F.ListLit (F.TNone, names) ])) args order None
  | Ctor (c, site) ->
    let lead = match[@warning "-4"] Hashtbl.find_opt exception_sites site with Some (Leading k) -> Some k | _ -> None in
    direct (KCtor (canon c, List.length args, lead, c.targs))
  | Builtin b ->
    (* with 64-bit ints, int arithmetic wraps (abs, round(n, -k), math's int functions, sum of
       ints); a conversion (int() of a float or a str) does not *)
    let ints = List.for_all (fun (a : expr) -> match[@warning "-4"] a.ty with
        | TInt | TBool | TFixed _ -> true
        | TList TInt -> (match[@warning "-4"] b.info.bcall with CFunc f -> String.starts_with ~prefix:"snakehead::sum" f | _ -> false)
        | _ -> false) args in
    keep_fixed (if x.ty = TInt && ints then TInt else TNone) (builtin env ctx pre x b args order)

and builtin env ctx pre (x : expr) (b : builtin) args order =
  (* a generator object is a list underneath: a built-in other than these would take it as one *)
  (match b.bk with
   | GenOp _ | IterOp ("iter" | "borrow" | "map" | "zip" | "enumerate" | "filter" | "filter_true") -> ()
   (* stored, not looked at: an element appended, a dict's value *)
   | Append when not (is_gen (List.hd args).ty) -> ()
   | DictSet when (match args with [ d; k; _ ] -> not (is_gen d.ty || is_gen k.ty) | _ -> false) -> ()
   | DictLit when List.for_all (fun (a : expr) -> not (is_gen a.ty)) (List.filteri (fun i _ -> i mod 2 = 0) args) -> ()
   | _ when List.exists (fun (a : expr) -> is_gen a.ty) args -> outside "a built-in of a generator value (%s)" (bk_name b)
   | Print _
   | Len
   | ParseInt
   | ParseIntBase
   | FloatToInt
   | Abs
   | RandomRandom
   | RandomSeed
   | ThirdPartyNotices
   | Append
   | DictView _
   | Contains _
   | DictLit
   | DictMerge
   | SetLit
   | DictSet
   | DelItem
   | Sorted
   | StrOf
   | ReprOf
   | Ord
   | Chr
   | ParseFloat
   | StrSlice
   | EnumName
   | EnumValue
   | EnumOf _
   | EnumNamed _
   | EnumAll _
   | Runtime
   | AssertFail
   | StoreFixed _
   | WrapFixed _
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
   | Reflect _ | Dyn _ | DynTo _ -> ());
  (* a dict or set whose keys have a user __eq__: only what user_keyed models, and what does not
     compare its keys *)
  (let keyed = List.exists (fun (a : expr) -> ukey a.ty <> None) args || ukey x.ty <> None in
   let plain = ukey x.ty = None in
   let ok = match b.bk with
     | Len | Print _ | StrOf | ReprOf | DictView _ | Sorted | IterOp _ | GenOp _ -> plain
     | Contains _ | DictLit | SetLit | DictSet | DelItem -> true
     | Runtime -> (match b.info.bcall with
         | CMethod m -> List.mem m [ "get"; "get_or_none"; "setdefault"; "pop"; "add"; "discard"; "remove"; "contains"; "clear"; "copy";
                                     "keys_view"; "values_view"; "items_view"; "mapping" ]
         | CFunc f -> plain && List.mem f [ "snakehead::iter_view"; "snakehead::reversed_view"; "snakehead::py_contains" ]
         | CForm -> false)
     | ParseInt
     | ParseIntBase
     | FloatToInt
     | Abs
     | RandomRandom
     | RandomSeed
     | ThirdPartyNotices
     | Append
     | DictMerge
     | Ord
     | Chr
     | ParseFloat
     | StrSlice
     | EnumName
     | EnumValue
     | EnumOf _
     | EnumNamed _
     | EnumAll _
     | AssertFail
     | StoreFixed _
     | WrapFixed _
     | Round
     | RoundDigits _
     | DivMod _
     | PowMod
     | Hash _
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
     | Reflect _ | Dyn _ | DynTo _ -> false in
   if keyed && not ok then outside "%s on a dict or set whose keys have a user __eq__" (bk_name b));
  let raw_vs () = ordered env ctx pre (fun xs -> xp F.PTuple xs) args order None |> (function F.X (_, xs) -> xs | (F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _) -> assert false) in
  let vs () = let xs = raw_vs () in if List.length xs = List.length args then List.map2 view_val args xs else xs in
  let p op = xp op (vs ()) in
  match[@warning "-4"] (b.bk, args) with
  | Print (to_err, sepend), _ ->
    let xs = raw_vs () in
    let sep, end_, xs = if sepend then (List.nth xs 0, List.nth xs 1, List.filteri (fun i _ -> i >= 2) xs) else (str " ", str "\n", xs) in
    let shown_args = if sepend then List.filteri (fun i _ -> i >= 2) args else args in
    (* every argument evaluated before any is shown: print(d, d.pop(k), d) shows d after the pop twice *)
    let xs = List.map (spill ctx pre) xs in
    let shown = if List.length xs = List.length shown_args then List.map2 view_text shown_args xs
                else List.map (fun v -> F.X (F.XShow false, [ v ])) xs in
    let rec inter = function [] -> [] | [ a ] -> [ a ] | a :: r -> a :: sep :: inter r in
    if to_err then (push pre (F.ExprStmt (F.Format (inter shown @ [ end_ ]))); F.None_)
    else begin
      (* stdout's errors are strict: a piece holding a lone surrogate is CPython's
         UnicodeEncodeError as that piece is written, the pieces before it written *)
      let pieces = List.map (fun e -> let t = fresh ctx in push pre (F.Assign (t, F.Format [ e ])); F.Local t) (inter shown @ [ end_ ]) in
      let text = F.Format pieces in
      let check e = F.ExprStmt (xp (F.PCodec 0) [ e; str "utf-8"; str "strict" ]) in
      let uee = [ xb "UnicodeEncodeError" ] in
      let ex = fresh ctx in
      let rec each before = function
        | [] -> []
        | e :: rest ->
          F.Try ([ check e ], [ (uee, F.Assign (ex, F.X (F.XCurExc, []))
                                      :: (if before = [] then [] else [ F.Print [ F.Format (List.rev before) ] ])
                                      @ [ raise_ (F.Local ex) ]) ], [], [])
          :: each (e :: before) rest in
      (* printed by a job on a worker thread: when, against the caller's lines, is not known *)
      if !uses_jobs then
        push pre (F.If (xp (F.PCmp F.Gt0) [ F.Global (injob_global env); int 0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
      push pre (F.Try ([ check text ], [ (uee, each [] pieces) ], [], []));
      push pre (F.Print [ text ]);
      F.None_
    end
  (* the class itself as a receiver: an object that no __init__ ran on *)
  | ClassObject c, _ -> F.Call (F.Ctor (cls_index env c, 0), List.init (slots c) (fun _ -> F.None_))
  | ExecutorNew, [] -> F.ListLit (F.TNone, [ F.Bool (jobs_inline ()); F.Bool false ])
  | ExecutorNew, [ _ ] ->
    let n = spill ctx pre (List.hd (vs ())) in
    push pre (F.If (xp (F.PCmp F.LtE) [ n; int 0 ], [ raise_ (new_exc "ValueError" [ str "max_workers must be greater than 0" ]) ], []));
    F.ListLit (F.TNone, [ F.Bool false; F.Bool false ])
  | JobSubmit, _ :: { e = FuncRef fn; _ } :: rest ->
    if List.length rest <> List.length fn.fsig.params then outside "a job of an inferred function";
    let vals = List.map (spill ctx pre) (vs ()) in
    let ex = List.hd vals and xs = List.tl (List.tl vals) in
    push pre (F.If (xp F.PGetItem [ ex; int 1 ], [ raise_ (new_exc "RuntimeError" [ str "cannot schedule new futures after shutdown" ]) ], []));
    (* the future: an exception or not, the result or the exception, taken, run inline *)
    let fut = fresh ctx and d0 = fresh ctx and h0 = fresh ctx and e = fresh ctx in
    let inline = xp F.PGetItem [ ex; int 0 ] in
    let dg = depth_global env and ig = injob_global env and hg = handling_global env in
    let tc = !track_context in
    push pre (F.Assign (fut, F.ListLit (F.TNone, [ int 0; F.None_; F.Bool false; inline ])));
    push pre (F.If (inline, [], [ F.SetGlobal (ig, xp (F.PBin F.Add) [ F.Global ig; int 1 ]) ]));
    (* on a worker thread: its own depth of calls, nothing being handled (run inline, on the
       caller's thread, the caller's) *)
    push pre (F.Assign (d0, F.Global dg));
    push pre (F.If (inline, [], [ F.SetGlobal (dg, int 0) ]));
    if tc then (push pre (F.Assign (h0, F.Global hg)); push pre (F.If (inline, [], [ F.SetGlobal (hg, xp F.PList []) ])));
    push pre (F.Try ([ F.ExprStmt (xp F.PSetItem [ F.Local fut; int 1; F.Call (F.Func (fidx env (KFunc fn)), xs) ]) ],
                     [ ([ xb "BaseException" ], [ F.Assign (e, F.X (F.XCurExc, []));
                                                  F.ExprStmt (xp F.PSetItem [ F.Local fut; int 0; int 1 ]);
                                                  F.ExprStmt (xp F.PSetItem [ F.Local fut; int 1; F.Local e ]) ]) ], [],
                     [ F.SetGlobal (dg, F.Local d0) ]
                     @ (if tc then [ F.SetGlobal (hg, F.Local h0) ] else [])
                     @ [ F.If (inline, [], [ F.SetGlobal (ig, xp (F.PBin F.Sub) [ F.Global ig; int 1 ]) ]) ]));
    F.Local fut
  | JobOp "result", [ _ ] ->
    let f = spill ctx pre (List.hd (vs ())) in
    push pre (F.ExprStmt (xp F.PSetItem [ f; int 2; F.Bool true ]));
    push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ f; int 0 ]; int 1 ], [ raise_ (xp F.PGetItem [ f; int 1 ]) ], []));
    xp F.PGetItem [ f; int 1 ]
  | JobOp "done", [ _ ] ->
    (* a job on a worker thread may not have run yet, until its result is taken *)
    let f = spill ctx pre (List.hd (vs ())) in
    push pre (F.If (F.Or (xp F.PGetItem [ f; int 3 ], xp F.PGetItem [ f; int 2 ]), [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
    F.Bool true
  | JobOp "shutdown", [ _; _ ] ->
    let ex = spill ctx pre (List.hd (vs ())) in
    push pre (F.ExprStmt (xp F.PSetItem [ ex; int 1; F.Bool true ]));
    F.None_
  | Len, _ -> p F.PLen
  | ParseInt, _ | FloatToInt, _ -> p F.PIntOf
  | ParseIntBase, _ -> p F.PIntOf
  | ParseFloat, _ -> p F.PFloatOf
  | Abs, _ -> p F.PAbs
  | Append, _ ->
    if !sort_watch then
      (match vs () with
       | [ l; x ] -> let l = spill ctx pre l and x = spill ctx pre x in
         List.iter (push pre) (grow_note env l None); xp F.PAppend [ l; x ]
       | _ -> p F.PAppend)
    else p F.PAppend
  | DictView "keys", _ -> p F.PKeys
  | DictView "values", _ -> p F.PValues
  | DictView "items", _ -> p F.PItems
  | Contains neg, [ c; v ] when user_eq c.ty -> (
    match exprs env ctx pre [ v; c ] with
    | [ v; cv ] -> let t = user_search env ctx pre `Contains c.ty cv v in if neg then xp F.PNot [ t ] else t
    | _ -> assert false)
  | Contains neg, _ ->
    (* container, x; x evaluated first *)
    let c, v = match args with [ c; v ] -> (c, v) | _ -> outside "in" in
    (match exprs env ctx pre [ v; c ] with
     | [ vv; cv ] -> let t = xp F.PContains [ vv; view_val c cv ] in if neg then xp F.PNot [ t ] else t
     | _ -> assert false)
  | (DictLit | SetLit), _ when ukey x.ty <> None ->
    (* every item evaluated, then each put in, in order (BUILD_MAP, BUILD_SET) *)
    let kt = Option.get (ukey x.ty) in
    let xs = List.map (spill ctx pre) (vs ()) in
    let is_set = b.bk = SetLit in
    let c = fresh ctx in
    push pre (F.Assign (c, xp (if is_set then F.PSet else F.PDict) []));
    let rec go = function
      | k :: v :: r when not is_set -> ignore (user_keyed env ctx pre kt ~is_set "setitem" (F.Local c) [ k; v ]); go r
      | k :: r when is_set -> ignore (user_keyed env ctx pre kt ~is_set "add" (F.Local c) [ k ]); go r
      | [] -> ()
      | _ -> assert false in
    go xs;
    F.Local c
  | DictLit, _ -> p F.PDict
  | DictMerge, _ -> (
    match vs () with
    | [ into; other ] -> let t = spill ctx pre into in push pre (F.ExprStmt (xp F.PUpdate [ t; other ])); t
    | _ -> outside "a dict merge")
  | SetLit, _ -> p F.PSet
  | DictSet, [ ({ ty = TDict (kt, _); _ } as d); k; v ] when user_eq kt -> (
    match exprs env ctx pre [ v; d; k ] with
    | [ v; d; k ] -> Option.get (user_keyed env ctx pre kt ~is_set:false "setitem" d [ k; v ])
    | _ -> assert false)
  | DelItem, [ ({ ty = TDict (kt, _); _ } as d); _ ] when user_eq kt -> (
    match vs () with
    | [ dv; k ] -> ignore d; Option.get (user_keyed env ctx pre kt ~is_set:false "delitem" dv [ k ])
    | _ -> assert false)
  (* a comprehension's item: its key, then its value (`d[k] = v`: its value first) *)
  | DictSet, [ d; k; v ] when order = [ 0; 1; 2 ] -> (
    match exprs env ctx pre [ d; k; v ] with
    | [ d; k; v ] -> xp F.PSetItem [ d; k; v ]
    | _ -> assert false)
  | DictSet, [ d; k; v ] -> (
    match exprs env ctx pre [ v; d; k ] with
    | [ v; d; k ] -> let v = if pure d && pure k then v else spill ctx pre v in xp F.PSetItem [ d; k; v ]
    | _ -> assert false)
  | DelItem, _ -> p F.PDelItem
  | Sorted, _ -> xp F.PSorted (vs () @ [ F.Bool false ])
  | StrOf, [ a ] when (match a.ty with TDictView _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> view_text a (List.hd (raw_vs ()))
  | ReprOf, [ a ] when (match a.ty with TDictView _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> view_text a (List.hd (raw_vs ()))
  | (StrOf | ReprOf), [ { ty = TInt; _ } ] -> F.X (F.XShow false, List.map (short_int ctx pre) (vs ()))
  | (StrOf | ReprOf), [ a ] when has_frozen a.ty -> view_text a (spill ctx pre (List.hd (vs ())))
  | StrOf, [ _ ] -> F.X (F.XShow false, vs ())
  | ReprOf, [ { ty = TType _; _ } ] -> List.hd (vs ())   (* a type's text is its repr *)
  | ReprOf, [ _ ] -> F.X (F.XShow true, vs ())
  | DictView _, [ d ] -> expr env ctx pre d   (* the view's value: its dict *)
  | Ord, _ -> p F.POrd
  | Chr, _ -> p F.PChr
  | StrSlice, _ -> (match vs () with [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ] | _ -> outside "a str slice")
  | AssertFail, _ -> F.X (F.XRaise, [ new_exc "AssertionError" (vs ()) ])
  | Round, _ -> p F.PRound
  | RoundDigits _, _ -> p F.PRound
  | DivMod _, _ -> p F.PDivmod
  | Hash t, _ when (let rec plain (t : ty) = match t with
                     | TInt | TBool | TFloat | TStr | TBytes -> true
                     | TTuple ts -> List.for_all plain ts
                     | TTupleOf t | TFrozenSet t -> plain t
                     | TByteArray
                     | TArray _
                     | TNone
                     | TList _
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
                     | TExcType
                     | TTraceback
                     | TEnum _
                     | TFixed _
                     | TFunc _
                     | TVar _
                     | TUnion _
                     | TAny
                     | TType _
                     | TLiteral _ | TMaybe _ -> false in plain t) -> p F.PHash   (* CPython's (Prims.hash_val) *)
  (* an Enum member's: its name's (Enum.__hash__); an int's or a str's value where the member is one *)
  | Hash (TEnum e), [ _ ] when e.ekind <> EFlag ->
    let field = match e.ekind with EPlain -> 0 | (EIntEnum | EStrEnum | EFlag | EIntFlag) -> 1 in
    xp F.PHash [ F.Field (List.hd (vs ()), enum_index env e, field) ]
  | AnyBox, [ a ] -> expr env ctx pre a
  | AnyIs (TLiteral (TInt, [])), [ a ] -> type_test env TInt (spill ctx pre (expr env ctx pre a))
  | AnyIs TInt, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in F.Or (type_test env TInt v, type_test env TBool v)
  (* a NamedTuple held as an object is a tuple: here an object of its class, read as the tuple of its fields *)
  | AnyIs ((TTuple _ | TTupleOf _) as t), [ a ] ->
    let v = spill ctx pre (expr env ctx pre a) in
    List.fold_left (fun test c -> F.Or (test, class_test env c v)) (type_test env t v) (List.filter is_namedtuple env.classes)
  | AnyIs t, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in type_test env t v
  | AnyGet (TTuple _ | TTupleOf _), [ a ] when List.exists is_namedtuple env.classes ->
    let v = spill ctx pre (expr env ctx pre a) in
    List.fold_left (fun rest c ->
        let items = List.map (fun (f : field) -> F.Field (v, cls_index env c, field_index c f)) (layout c) in
        F.IfExp (class_test env c v, F.X (F.XTuple, items), rest)) v (List.filter is_namedtuple env.classes)
  | AnyGet _, [ a ] -> expr env ctx pre a
  | IterOp "reversed", [ a ] -> (
    match a.ty with
    | TList _ | TTupleOf _ | TStr ->
      (* CPython's reversed iterator: an index from the end, read from the sequence as it is then *)
      let l = spill ctx pre (expr env ctx pre a) in
      F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("rlist", 1))), []); int 0; F.None_;
                            xp (F.PBin F.Sub) [ xp F.PLen [ l ]; int 1 ]; l ])
    | ( TInt
      | TFloat
      | TBool
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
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
      | TLiteral _ | TMaybe _ ) as t -> outside "reversed() of a %s" (ty_name t))
  | IterOp "iter", [ a ] when is_gen a.ty -> expr env ctx pre a
  (* a generator held in a variable or a field: the generator itself, which a loop over it
     leaves open (closers takes only a generator made for the loop) *)
  | IterOp "borrow", [ a ] when is_gen a.ty -> expr env ctx pre a
  | IterOp "iter", [ a ] -> (
    match a.ty with
    | TList _ | TTupleOf _ | TStr ->
      (* a list's iterator: an object resumed as a generator is, its place and the list *)
      let l = expr env ctx pre a in
      F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("list", 1))), []); int 0; F.None_; int 0; l ])
    | ( TInt
      | TFloat
      | TBool
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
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
      | TLiteral _ | TMaybe _ ) as t -> outside "iter() of a %s" (ty_name t))
  | IterOp (("map" | "zip" | "enumerate" | "filter" | "filter_true") as k), _ ->
    (* an iterator object over iterator objects, taking their next items as it is resumed (the
       arguments evaluated in their order first) *)
    let xs = List.map (spill ctx pre) (vs ()) in
    let extra, srcs = match k, xs with
      | ("map" | "filter"), f :: srcs -> (f, srcs)
      | "filter_true", [ src ] -> (F.None_, [ src ])
      | "enumerate", [ src; st ] -> (st, [ src ])
      | "zip", srcs -> (F.None_, srcs)
      | _, _ -> outside "the iterator %s" k in
    if not (List.for_all (fun (a : expr) -> is_gen a.ty) (match k with "map" | "filter" -> List.tl args | "enumerate" -> [ List.hd args ] | _ -> args)) then
      outside "%s of a source that is not an iterator" k;
    F.ListLit (F.TNone, F.X (F.XFn (fidx env (KIterGen (k, List.length srcs))), []) :: int 0 :: F.None_ :: extra :: srcs)
  | GenOp op, _ -> (
    let xs = vs () in
    let g = spill ctx pre (List.hd xs) in
    let state = xp F.PGetItem [ g; int 1 ] in
    let stop r = new_exc "StopIteration" [] |> fun _ ->
      F.IfExp (xp F.PIs [ r; F.None_ ], new_exc "StopIteration" [], new_exc "StopIteration" [ r ]) in
    let step sent ~dflt =
      let r = fresh ctx in
      push pre (F.Assign (r, resume g sent));
      let v = xp F.PGetItem [ F.Local r; int 1 ] in
      (match dflt with
       | None -> push pre (F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ raise_ (stop v) ])); v
       | Some d -> F.IfExp (xp F.PGetItem [ F.Local r; int 0 ], v, d)) in
    match (op, xs) with
    | "next", [ _ ] -> step F.None_ ~dflt:None
    | "next_or", [ _; d ] -> let d = spill ctx pre d in step F.None_ ~dflt:(Some d)
    | "send", [ _; v ] ->
      let v = spill ctx pre v in
      push pre (F.If (F.And (xp (F.PCmp F.Eq0) [ state; int 0 ], xp F.PNot [ xp F.PIs [ v; F.None_ ] ]),
                      [ raise_ (new_exc "TypeError" [ str "can't send non-None value to a just-started generator" ]) ], []));
      step v ~dflt:None
    | "close", [ _ ] -> List.iter (push pre) (gen_close ctx g); F.None_
    | "throw", [ _; e ] ->
      let e = spill ctx pre e in
      let r = fresh ctx in
      push pre (F.Assign (r, resume_mode g (int 1) e));
      let v = xp F.PGetItem [ F.Local r; int 1 ] in
      push pre (F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ raise_ (stop v) ]));
      v
    | _, _ -> outside "the generator operation %s" op)
  | EnumName, [ { ty = TEnum e; _ } ] -> F.Field (List.hd (vs ()), enum_index env e, 0)
  | EnumValue, [ { ty = TEnum e; _ } ] -> F.Field (List.hd (vs ()), enum_index env e, 1)
  | EnumAll e, _ when is_flag e ->
    let g = F.Global (enum_global env (enum_index env e)) in
    F.ListLit (F.TNone, List.map (fun k -> xp F.PGetItem [ g; int k ]) (canonical_index e))
  | EnumAll e, _ -> xp F.PListOf [ F.Global (enum_global env (enum_index env e)) ]
  | EnumOf e, [ _ ] when is_flag e ->
    let v = spill ctx pre (List.hd (vs ())) in
    let mask = flag_mask e in
    let bad = if e.ekind = EIntFlag then xp (F.PCmp F.Lt0) [ v; int 0 ]
      else xp (F.PCmp F.NotEq) [ xp (F.PBin F.BitAnd) [ v; F.Int (Z.lognot mask) ]; int 0 ] in
    (* IntFlag: a negative value's ValueError; Flag (boundary STRICT): with the value's bits and
       the members', as wide as the wider (a negative value's sign bits are not modelled) *)
    let head = F.Format [ str (Printf.sprintf "<flag '%s'> invalid value " e.ename); F.X (F.XShow false, [ v ]) ] in
    let err = if e.ekind = EIntFlag then [ raise_ (new_exc "ValueError" [ head ]) ]
      else begin
        let w = fresh ctx and t = fresh ctx in
        let spec = F.Format [ str "0"; F.X (F.XShow false, [ F.Local w ]); str "b" ] in
        [ F.If (xp (F.PCmp F.Lt0) [ v; int 0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []);
          F.Assign (t, xp F.PMax [ xp F.PTuple [ v; F.Int mask ] ]);
          F.Assign (w, int 0);
          F.While (xp (F.PCmp F.NotEq) [ F.Local t; int 0 ],
                   [ F.Assign (t, xp (F.PBin F.RShift) [ F.Local t; int 1 ]); F.Assign (w, xp (F.PBin F.Add) [ F.Local w; int 1 ]) ]);
          raise_ (new_exc "ValueError" [ F.Format [ head; str "\n    given 0b0 "; xp F.PFormat [ v; spec ];
                                                    str "\n  allowed 0b0 "; xp F.PFormat [ F.Int mask; spec ] ] ]) ]
      end in
    push pre (F.If (bad, err, []));
    F.Call (F.Func (fidx env (KFlagOf e)), [ v ])
  | (EnumOf e | EnumNamed e), [ _ ] ->
    let ci = enum_index env e in
    let by_name = match b.bk with EnumNamed _ -> true | (Print _ | Len | ParseInt | ParseIntBase | FloatToInt | Abs | RandomRandom | RandomSeed | ThirdPartyNotices | Append | DictView _ | Contains _ | DictLit | DictMerge | SetLit | DictSet | DelItem | Sorted | StrOf | ReprOf | Ord | Chr | ParseFloat | StrSlice | EnumName | EnumValue | EnumOf _ | EnumAll _ | Runtime | AssertFail | StoreFixed _ | WrapFixed _ | GenOp _ | Round | RoundDigits _ | DivMod _ | PowMod | Hash _ | IterOp _ | FrozenSetOf | RangeLast | AnyBox | AnyIs _ | IsType _ | AnyGet _ | Narrow _ | JobSubmit | JobOp _ | ExecutorNew | ClassObject _ | Reflect _ | Dyn _ | DynTo _) -> false in
    let v = spill ctx pre (List.hd (vs ())) in
    let r = fresh ctx and it = fresh ctx and k = fresh ctx and l = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (F.Assign (l, F.Global (enum_global env ci)));
    push pre (F.Assign (k, int 0));
    let key = F.Field (F.Local it, ci, if by_name then 0 else 1) in
    push pre (F.ListLoop (it, l, k, [ F.If (xp (F.PCmp F.Eq0) [ key; v ], [ F.Assign (r, F.Local it); F.Break ], []) ]));
    let err = if by_name then new_exc "KeyError" [ v ]
      else new_exc "ValueError" [ F.Format [ F.X (F.XShow true, [ v ]); str (" is not a valid " ^ e.ename) ] ] in
    push pre (F.If (xp F.PIs [ F.Local r; F.None_ ], [ raise_ err ], []));
    F.Local r
  | Reflect ("vars", _), [ { ty = TClass c0; _ } ] when !track_order ->
    (* the fields set on the object, in the order they were first assigned: by its own class *)
    let v = spill ctx pre (List.hd (vs ())) in
    let d = fresh ctx and nm = fresh ctx and k = fresh ctx and ord = fresh ctx in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let case (kc : cls) =
      let ci = cls_index env kc in
      let chain = List.fold_right (fun (f : field) rest ->
          [ F.If (xp (F.PCmp F.Eq0) [ F.Local nm; str (pub kc f.fname) ],
                  [ F.ExprStmt (xp F.PSetItem [ F.Local d; F.Local nm; F.Field (v, ci, field_index kc f) ]) ], rest) ])
          (layout kc) [ stuck ] in
      (* a class with slots (or a slots=True base), or one that is not closed (an exception's):
         CPython's TypeError, as compiled code raises it (row 22) *)
      let no_vars = raise_ (new_exc "TypeError" [ str "vars() argument must have __dict__ attribute" ]) in
      let body = if List.exists (fun (c : cls) -> (generic_of c).dslots) (user_mro kc) || is_exc_class kc then [ no_vars ]
        else [ F.Assign (ord, F.Field (v, ci, order_slot kc)); F.Assign (k, int 0); F.ListLoop (nm, ord, k, chain) ] in
      (class_test env kc v, body) in
    push pre (F.Assign (d, xp F.PDict []));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local d
  | Reflect ((("hasattr" | "getattr" | "getattr_or" | "setattr") as op), _), { ty = TClass c0; _ } :: _ ->
    (* as compiled code answers (runtime/src/reflect.cpp, SPEC.md 4.3 rows 14 to 22), by the
       object's own class: a test of each class below the static one, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 in
    let r = fresh ctx in
    (* what this does not model: the run stops here, not run *)
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let q = [ str "'"; nm; str "'" ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let dunder_name = type_err ([ str "cannot answer for " ] @ q @ [ str ": a dunder name is not looked up by name (SPEC.md 4.3)" ]) in
    let rec closed (c : cls) =
      c.ckind = CKPlain && c.chost = None && not c.cbuiltin && (match c.base with None -> true | Some b -> closed (canon b)) in
    (* a field's type as the runtime's FieldType reads (and strictly writes) it by name: `Yes, a
       TypeError (`No: opaque, a Literal's write, an Enum), or not modelled (`Unsure) *)
    let table_class (c : cls) =
      let c = canon c in
      not (c.value || is_typeddict c || is_protocol c || c.chost <> None || c.origin <> None || c.cbuiltin
           || Semantic.Reflect_types.is_runtime_class c) in
    let rec readable (t : ty) = match t with
      | TNone | TBool | TInt | TFloat | TStr | TAny -> `Yes
      | TFixed U64 -> `Unsure
      | TFixed _ -> `Yes
      | TLiteral (b, _) -> readable b
      | TList TAny | TDict (TStr, TAny) -> `Yes
      | TClass c | TOptional (TClass c) -> if table_class c then `Yes else `No
      | TEnum _ | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ | TFunc _ | TType _ | TBytes | TByteArray | TArray _
      | TUnion _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback -> `No
      | TOptional _ | TMaybe _ | TVar _ -> `Unsure in
    let case (k : cls) =
      let ci = cls_index env k in
      let attr_err = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let mro = user_mro k in
      let some_slotted = List.exists (fun (c : cls) -> let g = generic_of c in g.dataclass && g.dslots) mro in
      let no_dict = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm;
                                                                  str "' and no __dict__ for setting new attributes" ] ]) in
      let read_only = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object attribute '"); nm; str "' is read-only" ] ]) in
      let field_case (f : field) =
        let fi = field_index k f in
        let cur = F.Field (v, ci, fi) in
        let dflt = if may_be_unset k f then default_for k f else None in   (* read only where the field may be unset *)
        let unset = if may_be_unset k f then Some (xp (F.PCmp F.Eq0) [ cur; unset_mark ]) else None in
        let body = match op with
          | "hasattr" -> [ F.Assign (r, match unset with Some u when dflt = None -> xp F.PNot [ u ] | _ -> F.Bool true) ]
          | "getattr" | "getattr_or" ->
            let absent = match dflt with Some d -> [ F.Assign (r, d) ] | None -> if op = "getattr" then [ attr_err ] else [ F.Assign (r, List.nth vals 2) ] in
            let read = match readable f.fty with
              | `Yes -> [ F.Assign (r, cur) ]
              | `No -> [ type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' is of a type reflection does not read by name yet (reflection's step 2)") ]) ]
              | `Unsure -> [ stuck ] in
            (match unset with Some u -> [ F.If (u, absent, read) ] | None -> read)
          | _ ->
            (* a strict store: the value must be of the field's type (row 21) *)
            let value = List.nth vals 2 in
            let store e = set_field k ci v fi f.fname e @ [ F.Assign (r, F.None_) ] in
            let wrong text = type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' takes " ^ text ^ ", not "); xp F.PTypeName [ value ] ]) in
            let unwritable = type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' is of a type reflection does not write by name yet (reflection's step 2)") ]) in
            if k.frozen then [ stuck ]
            else (match f.fty with
                | TInt -> [ F.If (xp (F.PTypeIs 0) [ value ], store value, [ wrong "int" ]) ]
                | TBool -> [ F.If (xp (F.PTypeIs 1) [ value ], store value, [ wrong "bool" ]) ]
                | TStr -> [ F.If (xp (F.PTypeIs 3) [ value ], store value, [ wrong "str" ]) ]
                | TFloat -> [ F.If (xp (F.PTypeIs 2) [ value ], store value, [ wrong "float" ]) ]
                | TNone -> [ F.If (xp F.PIs [ value; F.None_ ], store value, [ wrong "None" ]) ]
                | TAny -> store value
                | TFixed F64 -> [ F.If (xp (F.PTypeIs 2) [ value ], store value, [ wrong "f64" ]) ]
                | TFixed F32 ->
                  (* f32(x)'s OverflowError first, then a float the store would round *)
                  let r32 = fresh ctx in
                  [ F.If (xp (F.PTypeIs 2) [ value ],
                          [ F.Assign (r32, F.Call (F.Func (fidx env KF32), [ value ]));
                            F.If (F.And (xp (F.PCmp F.NotEq) [ F.Local r32; value ], xp (F.PCmp F.Eq0) [ value; value ]),
                                  [ type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' takes f32, not float: storing would round it (reflect.set() rounds, on both sides)") ]) ],
                                  store (F.Local r32)) ],
                          [ wrong "f32" ]) ]
                | TFixed fk -> [ F.If (xp (F.PTypeIs 0) [ value ], store (wrap_fixed fk value), [ wrong (fixed_name fk) ]) ]
                | (TClass c | TOptional (TClass c)) as t when table_class c ->
                  let c = canon c in
                  let opt = (match[@warning "-4"] t with TOptional _ -> true | _ -> false) in
                  let text = c.cname ^ (if opt then " | None" else "") in
                  [ F.If (xp F.PIs [ value; F.None_ ], (if opt then store value else [ wrong text ]),
                          [ F.If (class_test env c value, store value, [ wrong text ]) ]) ]
                | TLiteral _ | TClass _ | TEnum _ | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ | TFunc _ | TType _
                | TBytes | TByteArray | TArray _ | TUnion _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback ->
                  (match f.fty with
                   | TList TAny | TDict (TStr, TAny) -> [ stuck ]   (* the object's own list[Any] or dict[str, Any] *)
                   | _ -> [ unwritable ])
                | TOptional _ | TMaybe _ | TVar _ -> [ stuck ]) in
        (is_ (pub k f.fname), body) in
      (* an InitVar: no attribute of the object, its class default (if any) a class attribute *)
      let initvar_default name =
        let rec up (c : cls option) =
          match c with
          | Some c when not c.cbuiltin && c.chost = None -> (
            let g = generic_of c in
            match List.find_opt (fun (f : field) -> f.fname = name && f.fopts.finitvar) g.dfields with
            | Some ({ fdefault = Some d; _ } as f) when g.dataclass && f.fopts.ffactory = None -> Some (Some d)
            | Some { fdefault = Some _; _ } -> None   (* not modelled *)
            | Some _ | None -> up g.base)
          | Some _ | None -> Some None in
        up (Some k) in
      let initvars =
        List.sort_uniq String.compare (List.concat_map (fun (c : cls) ->
            List.filter_map (fun (f : field) -> if f.fopts.finitvar then Some f.fname else None) (generic_of c).dfields) mro)
        |> List.filter (fun n -> not (List.exists (fun (f : field) -> f.fname = n) (layout k))) in
      let initvar_cases = List.map (fun n ->
          (is_ n, match op, initvar_default n with
            | "setattr", Some (Some _) -> [ read_only ]
            | "setattr", Some None -> [ no_dict ]
            | _, None -> [ stuck ]
            | "hasattr", Some d -> [ F.Assign (r, F.Bool (d <> None)) ]
            | ("getattr" | "getattr_or"), Some (Some d) -> (
              match const_value d with v -> [ F.Assign (r, v) ] | exception Outside _ -> [ stuck ])
            | "getattr", Some None -> [ attr_err ]
            | "getattr_or", Some None -> [ F.Assign (r, List.nth vals 2) ]
            | _, Some _ -> [ stuck ])) initvars in
      let method_gap = type_err (q @ [ str (" is a method of '" ^ k.cname ^ "': getattr() of a method, the bound method, is not supported yet (reflection's step 3)") ]) in
      let others = initvar_cases @ List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, match op with
            | "hasattr" -> [ F.Assign (r, F.Bool true) ]
            | "setattr" -> [ read_only ]
            | _ when is_property m -> [ stuck ]   (* (its getter would run: not modelled) *)
            | _ -> [ method_gap ])) c.methods
          @ List.map (fun (q : const) ->
              (is_ q.kname, match (op, q.kint) with
                | "hasattr", _ -> [ F.Assign (r, F.Bool true) ]
                | ("getattr" | "getattr_or"), Some n -> [ F.Assign (r, F.Int (Z.of_int64 n)) ]
                | "setattr", _ -> [ read_only ]
                | _, _ -> [ stuck ])) c.classvars) mro in
      (* a name the tables lack: absent from a closed class; a class that is not closed (an
         exception's: CPython gives it args, add_note...) may have it, a TypeError (row 14) *)
      let open_class = type_err ([ str "cannot answer for " ] @ q @ [ str (": '" ^ k.cname ^ "' is not a closed class (SPEC.md 4.3)") ]) in
      let fallback = match op with
        | "setattr" -> [ no_dict ]
        | _ when not (closed k) -> [ open_class ]
        | "hasattr" -> [ F.Assign (r, F.Bool false) ]
        | "getattr" -> [ attr_err ]
        | _ -> [ F.Assign (r, List.nth vals 2) ] in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (List.map field_case (layout k) @ others) fallback in
      (* a frozen dataclass's own __setattr__ refuses every name, before anything else *)
      let frozen = raise_ (new_exc "FrozenInstanceError" [ F.Format [ str "cannot assign to field "; F.X (F.XShow true, [ nm ]) ] ]) in
      (* a dunder name: `__dict__` answered from the class (absent where it has slots), any other
         a TypeError of Snakehead's (row 15); setattr's, CPython's AttributeError *)
      let dunder_case = match op with
        | "setattr" -> [ attr_err ]
        | _ ->
          let dict_case = match op with
            | _ when not (closed k) -> [ dunder_name ]
            (* the table's slots flag: the class or a base slots=True *)
            | _ when some_slotted -> (match op with "hasattr" -> [ F.Assign (r, F.Bool false) ] | "getattr" -> [ attr_err ] | _ -> [ F.Assign (r, List.nth vals 2) ])
            | "hasattr" -> [ F.Assign (r, F.Bool true) ]
            | _ -> [ dunder_name ] in
          [ F.If (xp (F.PCmp F.Eq0) [ nm; str "__dict__" ], dict_case, [ dunder_name ]) ] in
      (class_test env k v,
       if not (closed k || (is_exc_class k && k.chost = None) || (!host_on && k.chost = None && host_rooted k)) then [ stuck ]
       else if op = "setattr" && k.dataclass && k.frozen then [ frozen ]
       else if op = "setattr" && List.exists (fun (c : cls) -> c.frozen) mro then [ stuck ]
       else [ F.If (dunder, dunder_case, chain) ]) in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local r
  | Reflect (("dc_fields" | "dc_fields_of"), _), [ a ] -> dc_fields_value env ctx pre a
  | Reflect (("fields" | "fields_of"), _), [ a ] -> rf_fields_value env ctx pre a
  | Reflect ((("tag" | "tags") as op), Some t), [ { e = Local fv; ty = TClass fc; _ } ] when is_field_info fc ->
    (* the extras of type t exactly, by their keys *)
    let key = tag_key env t in
    let tl = fresh ctx and i = fresh ctx and r = fresh ctx in
    push pre (F.Assign (tl, xp F.PGetItem [ F.Local (local ctx fv); int 4 ]));
    push pre (F.Assign (i, int 0));
    push pre (F.Assign (r, if op = "tag" then F.None_ else F.ListLit (F.TNone, [])));
    let item k = xp F.PGetItem [ xp F.PGetItem [ F.Local tl; F.Local i ]; int k ] in
    let hit = xp (F.PCmp F.Eq0) [ item 0; str key ] in
    push pre (F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ F.Local tl ] ],
                       [ F.If (hit, (if op = "tag" then [ F.Assign (r, item 1); F.Break ]
                                    else [ F.ExprStmt (xp F.PAppend [ F.Local r; item 1 ]) ]), []);
                         F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]));
    F.Local r
  | Reflect ("set", _), { ty = TClass c0; _ } :: _ ->
    (* reflect.set(o, name, value) as snakehead.reflect does it on CPython, a field of a plain
       or an integer fixed-width type: by the object's own class, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 and value = List.nth vals 2 in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let case (k : cls) =
      let ci = cls_index env k in
      let mro = user_mro k in
      let no_dict = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm;
                                                                   str "' and no __dict__ for setting new attributes" ] ]) in
      let absent = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let unannotated = type_err [ str "'"; nm; str ("' of '" ^ k.cname ^ "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)") ] in
      let frozen = raise_ (new_exc "FrozenInstanceError" [ F.Format [ str "cannot assign to field '"; nm; str "'" ] ]) in
      let all_dc = List.for_all (fun (c : cls) -> c.dataclass) mro in
      let field_case (f : field) =
        let fi = field_index k f in
        let body =
          if not all_dc || may_be_unset k f then [ stuck ]
          else
            let wrong text = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' takes " ^ text ^ ", not "); xp F.PTypeName [ value ] ] in
            let store e = set_field k ci v fi f.fname e in
            match f.fty with
            | TInt -> [ F.If (xp (F.PTypeIs 0) [ value ], store value, [ wrong "int" ]) ]
            | TBool -> [ F.If (xp (F.PTypeIs 1) [ value ], store value, [ wrong "bool" ]) ]
            | TStr -> [ F.If (xp (F.PTypeIs 3) [ value ], store value, [ wrong "str" ]) ]
            | TFloat -> [ F.If (xp (F.PTypeIs 2) [ value ], store value,
                                [ F.If (xp (F.PTypeIs 0) [ value ], store (xp F.PToFloat [ value ]), [ wrong "float" ]) ]) ]
            | TFixed fk when fk <> F32 && fk <> F64 ->
              [ F.If (xp (F.PTypeIs 0) [ value ], store (wrap_fixed fk value), [ wrong (fixed_name fk) ]) ]
            | TFixed F32 ->
              (* a float or an int, rounded to f32 (OverflowError past its range) *)
              [ F.If (F.Or (xp (F.PTypeIs 2) [ value ], xp (F.PTypeIs 0) [ value ]),
                      store (F.Call (F.Func (fidx env KF32), [ value ])), [ wrong "f32" ]) ]
            | (TClass c | TOptional (TClass c)) as t
              when (match (canon c).ckind with CKPlain -> true | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> false)
                   && (canon c).tparams = [] && (canon c).origin = None && (canon c).chost = None
                   && (try ignore (cls_index env (canon c)); true with Outside _ -> false) ->
              let c = canon c in
              let opt = (match[@warning "-4"] t with TOptional _ -> true | _ -> false) in
              let text = c.cname ^ (if opt then " | None" else "") in
              [ F.If (xp F.PIs [ value; F.None_ ], (if opt then store value else [ wrong text ]),
                      [ F.If (class_test env c value, store value, [ wrong text ]) ]) ]
            | TBytes
            | TByteArray
            | TArray _
            | TNone
            | TList _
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
            | TLiteral _ | TMaybe _ -> [ stuck ] in
        (is_ (pub k f.fname), body) in
      let others = List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, [ unannotated ])) c.methods
          @ List.map (fun (q : const) -> (is_ q.kname, [ unannotated ])) c.classvars) mro in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let fields = if all_dc then List.map field_case (layout k) else [] in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (fields @ others) [ no_dict ] in
      (class_test env k v,
       if is_exc_class k || k.chost <> None || not all_dc then [ stuck ]
       else if k.frozen then [ frozen ]
       else if List.exists (fun (c : cls) -> c.frozen) mro then [ stuck ]
       else [ F.If (dunder, [ absent ], chain) ]) in
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.None_
  | Reflect ((("get" | "get_optional") as op), Some t), { ty = TClass c0; _ } :: _
    when (match t with
        | TInt | TBool | TFloat | TStr | TEnum _ -> true
        | TClass c -> plain_class c
        | (TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    (* reflect.get(o, name, t) of a field of a plain type, as snakehead.reflect answers it on
       CPython: by the object's own class, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 in
    let r = fresh ctx in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let case (k : cls) =
      let ci = cls_index env k in
      let absent = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let unannotated = type_err [ str "'"; nm; str ("' of '" ^ k.cname ^ "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)") ] in
      let all_dc = List.for_all (fun (c : cls) -> c.dataclass) (user_mro k) in
      let field_case (f : field) =
        let cur = F.Field (v, ci, field_index k f) in
        let body =
          if not all_dc then (if may_be_unset k f then [ stuck ] else [ unannotated ])
          else if may_be_unset k f then [ stuck ]
          else
            (* the field's kind as the CPython module classifies it, and whether it may be None *)
            let kind, optional = match f.fty with
              | TInt -> (Some `Int, false) | TFloat -> (Some `Float, false) | TBool -> (Some `Bool, false)
              | TStr -> (Some `Str, false) | TFixed _ -> (Some `Fixed, false) | TEnum e -> (Some (`Enum e), false)
              | TClass c when plain_class c -> (Some `Class, false)
              | TOptional (TClass c) | TUnion [ TClass c; TNone ] | TUnion [ TNone; TClass c ] when plain_class c -> (Some `Class, true)
              | TClass _ | TOptional _ | TUnion _ | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TIter _ | TGen _
              | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFunc _
              | TVar _ | TAny | TType _ | TLiteral _ | TMaybe _ -> (None, false) in
            match kind with
            | None -> [ stuck ]
            | Some kind ->
              let x = fresh ctx in
              let wrong = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' holds a "); xp F.PTypeName [ F.Local x ];
                                     str ", not the type reflect.get() asked for (only an int converts, to a float: 4.2)" ] in
              let is_int = xp (F.PTypeIs 0) [ F.Local x ] and is_float = xp (F.PTypeIs 2) [ F.Local x ] in
              let give e = [ F.Assign (r, e) ] in
              let read = match t with
                | TInt -> [ F.If ((match kind with `Int | `Fixed -> is_int | `Float | `Bool | `Str | `Enum _ | `Class -> F.Bool false),
                                  give (F.Local x), [ wrong ]) ]
                | TFloat ->
                  [ F.If ((match kind with `Float | `Fixed -> is_float | `Int | `Bool | `Str | `Enum _ | `Class -> F.Bool false), give (F.Local x),
                          [ F.If ((match kind with `Int | `Fixed -> is_int | `Float | `Bool | `Str | `Enum _ | `Class -> F.Bool false),
                                  give (xp F.PFloatOf [ F.Local x ]), [ wrong ]) ]) ]
                | TBool -> [ F.If (xp (F.PTypeIs 1) [ F.Local x ], give (F.Local x), [ wrong ]) ]
                | TStr -> [ F.If (xp (F.PTypeIs 3) [ F.Local x ], give (F.Local x), [ wrong ]) ]
                | TEnum e -> [ (match kind with `Enum e' when e' == e -> F.Pass | `Enum _ | `Int | `Float | `Bool | `Str | `Fixed | `Class -> wrong) ]
                              @ (match kind with `Enum e' when e' == e -> give (F.Local x) | `Enum _ | `Int | `Float | `Bool | `Str | `Fixed | `Class -> [])
                | TClass c -> [ F.If ((match kind with `Class -> class_test env (canon c) (F.Local x) | `Int | `Float | `Bool | `Str | `Fixed | `Enum _ -> F.Bool false),
                                      give (F.Local x), [ wrong ]) ]
                | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _
                | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _
                | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> [ stuck ] in
              let none = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' is None: read it with reflect.get_optional()") ] in
              let on_none = if op = "get_optional" && kind = `Class then give F.None_ else [ none ] in
              ignore optional;
              [ F.Assign (x, cur); F.If (xp (F.PTypeIs 4) [ F.Local x ], on_none, read) ] in
        (is_ (pub k f.fname), body) in
      let others = List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, [ unannotated ])) c.methods
          @ List.map (fun (q : const) -> (is_ q.kname, [ unannotated ])) c.classvars) (user_mro k) in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (List.map field_case (layout k) @ others) [ absent ] in
      (class_test env k v, if is_exc_class k || k.chost <> None then [ stuck ] else [ F.If (dunder, [ absent ], chain) ]) in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local r
  | Narrow t, [ a ] ->
    (* narrow(cls, x): x when it is a cls, else CPython's TypeError naming both *)
    let v = spill ctx pre (expr env ctx pre a) in
    let name = match t with
      | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TList _ -> "list" | TDict _ -> "dict"
      | TClass c -> (canon c).cname
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
      | TTupleOf _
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
      | TFunc _
      | TVar _
      | TUnion _
      | TAny
      | TType _
      | TLiteral _ | TMaybe _ -> outside "narrow() to a %s" (ty_name t) in
    (* isinstance's: a bool is an int *)
    let test = if t = TInt then F.Or (type_test env TInt v, type_test env TBool v) else type_test env t v in
    push pre (F.If (test, [], [ raise_ (new_exc "TypeError" [ F.Format [ str ("expected " ^ name ^ ", got "); xp F.PTypeName [ v ] ] ]) ]));
    v
  | FrozenSetOf, [ a ] ->
    (* a set underneath (its type keeps it from changing; a set is not printed) *)
    xp F.PSetOf [ expr env ctx pre a ]
  | RangeLast, _ -> (
    (* start + (stop - start - sign) // step * step: the last value range(start, stop, step) gives *)
    match List.map (spill ctx pre) (vs ()) with
    | [ a; z; st ] ->
      let bin o x y = xp (F.PBin o) [ x; y ] in
      let sgn = F.IfExp (xp (F.PCmp F.Gt0) [ st; int 0 ], int 1, int (-1)) in
      bin F.Add a (bin F.Mult (bin F.FloorDiv (bin F.Sub (bin F.Sub z a) sgn) st) st)
    | _ -> outside "RangeLast")
  | WrapFixed k, [ _ ] -> wrap_fixed k (List.hd (vs ()))
  | PowMod, [ _; _; _ ] -> (
    match vs () with
    | [ a; b; m ] ->
      (* pow(a, b, m): square and multiply; a negative b with the inverse of a modulo |m| (the
         extended Euclid), CPython's ValueError when there is none *)
      let a = spill ctx pre a and b = spill ctx pre b and m = spill ctx pre m in
      let r = fresh ctx and base = fresh ctx and e = fresh ctx in
      let bin op x y = xp (F.PBin op) [ x; y ] in
      push pre (F.If (xp (F.PCmp F.Eq0) [ m; int 0 ], [ raise_ (new_exc "ValueError" [ str "pow() 3rd argument cannot be 0" ]) ], []));
      push pre (F.Assign (r, int 1));
      push pre (F.Assign (base, bin F.Mod a m));
      push pre (F.Assign (e, b));
      let mm = fresh ctx and or_ = fresh ctx and rr = fresh ctx and os = fresh ctx and ss = fresh ctx and q = fresh ctx and t = fresh ctx in
      let l x = F.Local x in
      push pre (F.If (xp (F.PCmp F.Lt0) [ b; int 0 ],
                      [ F.Assign (mm, xp F.PAbs [ m ]);
                        F.Assign (or_, bin F.Mod a (l mm)); F.Assign (rr, l mm); F.Assign (os, int 1); F.Assign (ss, int 0);
                        F.While (xp (F.PCmp F.NotEq) [ l rr; int 0 ],
                                 [ F.Assign (q, bin F.FloorDiv (l or_) (l rr));
                                   F.Assign (t, l rr); F.Assign (rr, bin F.Sub (l or_) (bin F.Mult (l q) (l rr))); F.Assign (or_, l t);
                                   F.Assign (t, l ss); F.Assign (ss, bin F.Sub (l os) (bin F.Mult (l q) (l ss))); F.Assign (os, l t) ]);
                        F.If (xp (F.PCmp F.NotEq) [ l or_; int 1 ],
                              [ raise_ (new_exc "ValueError" [ str "base is not invertible for the given modulus" ]) ], []);
                        F.Assign (base, bin F.Mod (bin F.Mod (l os) (l mm)) m);
                        F.Assign (e, xp F.PNeg [ b ]) ], []));
      push pre (F.While (xp (F.PCmp F.Gt0) [ F.Local e; int 0 ],
                         [ F.If (xp (F.PCmp F.Eq0) [ bin F.BitAnd (F.Local e) (int 1); int 1 ],
                                 [ F.Assign (r, bin F.Mod (bin F.Mult (F.Local r) (F.Local base)) m) ], []);
                           F.Assign (base, bin F.Mod (bin F.Mult (F.Local base) (F.Local base)) m);
                           F.Assign (e, bin F.RShift (F.Local e) (int 1)) ]));
      bin F.Mod (F.Local r) m
    | _ -> assert false)
  | StoreFixed F64, [ _ ] -> xp F.PToFloat [ List.hd (vs ()) ]
  | StoreFixed F32, [ _ ] -> F.Call (F.Func (fidx env KF32), [ List.hd (vs ()) ])
  | RandomSeed, [ _ ] ->
    let n = spill ctx pre (List.hd (vs ())) in
    List.iter (push pre) (mt_seed env ctx n);
    F.None_
  | RandomRandom, [] ->
    (* genrand_res53: two words, 27 and 26 bits, as a float in [0, 1) *)
    let a = fresh ctx and b2 = fresh ctx in
    List.iter (push pre) (mt_next env ctx a);
    List.iter (push pre) (mt_next env ctx b2);
    xp F.PTrueDiv [ addi (muli (shr (F.Local a) 5) (zi "67108864")) (shr (F.Local b2) 6); zi "9007199254740992" ]
  | Runtime, _ -> runtime env ctx pre x b args order vs
  | ThirdPartyNotices, [] -> (
    (* the runtime's notices, which a program without hosts' notices returns, as CPython's copy *)
    match !notices_text with Some t -> str t | None -> outside "the built-in notices (no runtime notices given)")
  | ((RandomRandom | RandomSeed | ThirdPartyNotices | DictView _ | DictSet | StrOf | ReprOf | EnumName | EnumValue | EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _ | PowMod | Hash _ | IterOp _ | FrozenSetOf | AnyBox | AnyIs _ | IsType _ | AnyGet _ | Narrow _ | JobSubmit | JobOp _ | ExecutorNew | Reflect _ | Dyn _ | DynTo _) as k), _ -> outside "the built-in %s" (bk_name { b with bk = k })

and bk_name (b : builtin) =
  match b.bk with
      | Runtime -> (match b.info.bcall with CFunc f -> f | CMethod m -> "method " ^ m | CForm -> "form")
      | GenOp s -> "generator " ^ s | IterOp s -> "iterator " ^ s | Reflect (s, _) -> "reflect " ^ s
      | RangeLast -> "RangeLast" | FrozenSetOf -> "frozenset" | PowMod -> "pow(a, b, m)" | Hash _ -> "hash"
      | JobSubmit | JobOp _ | ExecutorNew -> "a job" | EnumName | EnumValue | EnumOf _ | EnumNamed _ | EnumAll _ -> "an enum's"
      | StoreFixed _ | WrapFixed _ -> "a fixed-width type's" | RandomRandom | RandomSeed -> "random"
      | ClassObject _ -> "a class as a receiver" | ThirdPartyNotices -> "notices" | DictView v -> "dict view " ^ v | Sorted -> "sorted" | AnyIs _ -> "AnyIs"
      | Dyn _ | DynTo _ -> "dynamic code" | IsType _ -> "is_type" | Narrow _ -> "narrow" | (Print _ | Len | ParseInt | ParseIntBase | FloatToInt | Abs | Append | Contains _ | DictLit | DictMerge | SetLit | DictSet | DelItem | StrOf | ReprOf | Ord | Chr | ParseFloat | StrSlice | AssertFail | Round | RoundDigits _ | DivMod _ | AnyBox | AnyGet _) -> "(other)"

(* Whether a function may add to a list (directly or through the functions it calls): a key that
   does so during list.sort is outside the translation, as CPython tells such a change from the
   list's allocation, even where the list is empty again after it. *)
and may_grow_lists ?(depth = 3) (f : func) =
  depth > 0
  && List.exists (fun (x : expr) ->
         exists_expr (fun (y : expr) ->
             match[@warning "-4"] y.e with
             | Call (Builtin { info = { bcall = CMethod ("append" | "insert" | "extend" | "push_back"); _ }; _ }, _, _) -> true
             | Call ((Func g | Generic (g, _)), _, _) -> g != f && may_grow_lists ~depth:(depth - 1) g
             | Call (Method _, _, _) | Call (Super _, _, _) -> true
             | Closure g -> g != f && may_grow_lists ~depth:(depth - 1) g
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
             | Bytes _ | BigInt _ -> false) x) (block_exprs f.body)

(* x in a list, list.index(x), list.count(x) where == is a user's: CPython's item == x for each
   item (identity first), the item on the left. *)
and user_search env ctx pre kind (cty : ty) (c : F.expr) (x : F.expr) =
  match (kind, ukey cty) with
  | `Contains, None when (match cty with TDict (k, _) -> not (user_eq k) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> xp F.PContains [ x; c ]
  | `Contains, Some kt ->
    (match user_keyed env ctx pre kt ~is_set:(match cty with TDict _ -> false | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true) "contains" c [ x ] with
     | Some r -> r
     | None -> assert false)
  | _, _ ->
  (match cty with
   | TList (TClass _ | TOptional (TClass _)) -> ()
   | TInt
   | TFloat
   | TBool
   | TStr
   | TBytes
   | TByteArray
   | TArray _
   | TNone
   | TList _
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
   | TLiteral _ | TMaybe _ -> outside "a search of values with a user __eq__ in a %s" (ty_name cty));
  let c = spill ctx pre c and x = spill ctx pre x in
  let r = fresh ctx and it = fresh ctx and k = fresh ctx and n = fresh ctx in
  push pre (F.Assign (r, match kind with `Contains -> F.Bool false | `Index | `Remove -> int (-1) | `Count -> int 0));
  push pre (F.Assign (n, int 0));
  push pre (F.Assign (k, int 0));
  (* the item == x: None's == answers NotImplemented, so x's own is called (reflected) *)
  let elt = match cty with TList t -> t | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> TNone in
  let hit_pre = ref [] in
  let hit_e = rich_eq env ctx hit_pre ~ne:false elt elt (F.Local it) x in
  let on_hit = match kind with
    | `Contains -> [ F.Assign (r, F.Bool true); F.Break ]
    | `Index | `Remove -> [ F.Assign (r, F.Local n); F.Break ]
    | `Count -> [ F.Assign (r, xp (F.PBin F.Add) [ F.Local r; int 1 ]) ] in
  let cl = fresh ctx in
  push pre (F.Assign (cl, c));
  push pre (F.ListLoop (it, cl, k, [ F.If (xp F.PIs [ F.Local it; x ], on_hit, stmts_of hit_pre @ [ F.If (hit_e, on_hit, []) ]);
                                     F.Assign (n, xp (F.PBin F.Add) [ F.Local n; int 1 ]) ]));
  (match kind with
   | `Index -> push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local r; int (-1) ],
                               [ raise_ (new_exc "ValueError" [ str "list.index(x): x not in list" ]) ], []))
   | `Remove -> push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local r; int (-1) ],
                                [ raise_ (new_exc "ValueError" [ str "list.remove(x): x not in list" ]) ], []))
   | _ -> ());
  F.Local r

(* Two items of a container are the same nan or equal, as `in` asks it *)
and same_item (a : F.expr) (b : F.expr) : F.expr = xp F.PContains [ a; xp F.PTuple [ b ] ]

(* == of two values of type t that may hold objects with a user __eq__, as CPython's
   containers compare their items (PyObject_RichCompareBool: the same object is equal, else
   ==): lists by length first, tuples item by item, dicts by each key's value *)
and deep_eq env ctx pre (t : ty) (a : F.expr) (b : F.expr) : F.expr =
  let a = spill ctx pre a and b = spill ctx pre b in
  let r = fresh ctx in
  let eqs t x y = let sub = ref [] in let e = deep_eq env ctx sub t x y in (List.rev !sub, e) in
  (match t with
   (* (an item: a nan is the same as a nan, as `in` takes it) *)
   | _ when not (user_eq t) -> push pre (F.Assign (r, same_item a b))
   | TClass _ | TOptional (TClass _) ->
     (* the same object; None against an object: the object's __eq__ with None *)
     let sub = ref [] in
     let e = rich_eq env ctx sub ~ne:false t t a b in
     push pre (F.If (xp F.PIs [ a; b ], [ F.Assign (r, F.Bool true) ], stmts_of sub @ [ F.Assign (r, e) ]))
   | TOptional t' ->
     let st, e = eqs t' a b in
     push pre (F.If (xp F.PIs [ a; b ], [ F.Assign (r, F.Bool true) ],
                     [ F.If (F.Or (xp F.PIs [ a; F.None_ ], xp F.PIs [ b; F.None_ ]), [ F.Assign (r, F.Bool false) ], st @ [ F.Assign (r, e) ]) ]))
   | TList t' | TTupleOf t' ->
     let is_list = match t with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
     let i = fresh ctx in
     let st, e = eqs t' (xp F.PGetItem [ a; F.Local i ]) (xp F.PGetItem [ b; F.Local i ]) in
     let n = xp F.PLen [ a ] and m = xp F.PLen [ b ] in
     let lt x y = xp (F.PCmp F.Lt0) [ x; y ] in
     (* the first unequal item (within both, as they are now); then the lengths *)
     let loop = [ F.Assign (r, F.Bool true); F.Assign (i, int 0);
                  F.While (F.And (lt (F.Local i) n, lt (F.Local i) m),
                           st @ [ F.If (e, [ F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ], [ F.Assign (r, F.Bool false); F.Break ]) ]);
                  F.If (F.Local r, [ F.Assign (r, xp (F.PCmp F.Eq0) [ n; m ]) ], []) ] in
     if is_list then push pre (F.If (xp (F.PCmp F.NotEq) [ n; m ], [ F.Assign (r, F.Bool false) ], loop))
     else List.iter (push pre) loop
   | TTuple ts ->
     push pre (F.Assign (r, F.Bool true));
     let rec go i = function
       | [] -> []
       | t' :: rest ->
         let st, e = eqs t' (xp F.PGetItem [ a; int i ]) (xp F.PGetItem [ b; int i ]) in
         st @ [ F.If (e, go (i + 1) rest, [ F.Assign (r, F.Bool false) ]) ] in
     List.iter (push pre) (go 0 ts)
   | TDict (k, v) when not (user_eq k) ->
     let l = fresh ctx and it = fresh ctx and kk = fresh ctx in
     let st, e = eqs v (xp F.PGetItem [ a; F.Local it ]) (xp F.PGetItem [ b; F.Local it ]) in
     push pre (F.Assign (r, xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; xp F.PLen [ b ] ]));
     push pre (F.If (F.Local r,
                     [ F.Assign (l, xp F.PListOf [ xp F.PKeys [ a ] ]); F.Assign (kk, int 0);
                       F.ListLoop (it, l, kk,
                                   [ F.If (xp F.PContains [ F.Local it; b ], st @ [ F.If (e, [], [ F.Assign (r, F.Bool false); F.Break ]) ],
                                           [ F.Assign (r, F.Bool false); F.Break ]) ]) ], []))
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
   | TLiteral _ | TMaybe _ ->
     (* not modelled: stuck where it runs (a generated __eq__ is written out whether it runs or not) *)
     push pre (F.ExprStmt (F.Neg (F.Bool true))); push pre (F.Assign (r, F.Bool false)));
  F.Local r

(* v == w (v != w with ne) of two values that may be objects with a user __eq__, as CPython's
   do_richcompare: where w's class is a strict subclass of v's, w's method first (reflected);
   else v's, and where v's is object's (it answers NotImplemented but for the same object, as
   None's does) w's. A dataclass's generated __eq__ answers NotImplemented for another class:
   not modelled where that class may have an __eq__ of its own. *)
and rich_eq env ctx pre ~ne (ta : ty) (tb : ty) (v : F.expr) (w : F.expr) : F.expr =
  let name = if ne then "__ne__" else "__eq__" in
  let classes t = match t with TClass c | TOptional (TClass c) -> subtree (canon c) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> [] in
  let ca = classes ta and cb = classes tb in
  let mro_has k n = List.exists (fun (m : cls) -> own_meth m n) (user_mro k) in
  let data_eq k = List.exists (fun (m : cls) -> (m.dataclass && m.deq) || is_typeddict m) (user_mro k) in
  let has_eq k = mro_has k "__eq__" || data_eq k in
  let default k = not (has_eq k || (ne && mro_has k "__ne__")) in
  let strict_subs k = List.filter (fun s -> s != k && List.memq k (user_mro s)) in
  (* a generated __eq__ (NotImplemented for another class) meeting a class with an __eq__ of
     its own that is not a strict subclass (where the reflected one runs first): not modelled,
     stuck where it runs *)
  if List.exists (fun k ->
      data_eq k && not (mro_has k "__eq__")
      && List.exists (fun j -> j != k && mro_has j "__eq__" && not (List.memq k (user_mro j))) (ca @ cb)) (ca @ cb)
  then push pre (F.ExprStmt (F.Neg (F.Bool true)));
  let v = spill ctx pre v and w = spill ctx pre w in
  let isinst ks x = match ks with [] -> F.Bool false | _ -> xp (F.PIsInst (List.map (cls_index env) ks)) [ x ] in
  let exactly k x = match strict_subs k (subtree k) with [] -> isinst [ k ] x | subs -> F.And (isinst [ k ] x, xp F.PNot [ isinst subs x ]) in
  let swap = List.fold_left (fun acc k -> match strict_subs k cb with
      | [] -> acc
      | subs -> F.Or (acc, F.And (exactly k v, isinst subs w))) (F.Bool false) ca in
  let call x y = xp F.PTruth [ F.X (F.XInvoke (mname env name), [ x; y ]) ] in
  let same = xp F.PIs [ v; w ] in
  let dflt = if ca = [] then F.Bool true else F.Or (xp F.PIs [ v; F.None_ ], isinst (List.filter default ca) v) in
  let w_obj = match cb with [] -> F.Bool false | _ -> xp F.PNot [ xp F.PIs [ w; F.None_ ] ] in
  let identity = if ne then xp F.PNot [ same ] else same in
  if List.exists Semantic.Dunders.eq_may_decline (ca @ cb) then begin
    (* one operand's method, the other's where it declines, then identity *)
    let swap = spill ctx pre swap in
    let first = spill ctx pre (F.IfExp (swap, w, v)) in
    let second = spill ctx pre (F.IfExp (swap, v, w)) in
    let plain = List.filter default (ca @ cb) in
    let r = fresh ctx in
    let ask x y = F.If (F.Or (xp F.PIs [ x; F.None_ ], isinst plain x), [], [ F.Assign (r, F.X (F.XInvoke (mname env name), [ x; y ])) ]) in
    push pre (F.Assign (r, declined));
    push pre (ask first second);
    push pre (F.If (has_declined (F.Local r), [ ask second first ], []));
    push pre (F.If (has_declined (F.Local r), [ F.Assign (r, identity) ], []));
    spill ctx pre (xp F.PTruth [ F.Local r ])
  end
  else
  spill ctx pre
    (F.IfExp (swap, call w v,
              F.IfExp (dflt, F.IfExp (same, F.Bool (not ne), F.IfExp (w_obj, call w v, identity)), call v w)))

(* The key type of a dict or set whose keys have a user __eq__ *)
and ukey (t : ty) = match t with TDict (k, _) | TSet k | TFrozenSet k when user_eq k -> Some k | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> None

(* hash(x) of a key: a user __hash__'s result as CPython's slot keeps it (the int itself where
   it fits a Py_ssize_t, -1 as -2, else its hash); a dataclass's generated one, the hash of its
   hashed fields as a tuple *)
and own_meth (k : cls) n = List.exists (fun (m : meth) -> m.mname = n && m.mast.body <> []) k.methods
and user_hash_cls (c : cls) =
  let c = canon c in
  let all = user_mro c @ subtree c in
  (* a class with its own __eq__ and no __hash__ of its own has none (CPython sets it to None) *)
  if List.exists (fun k -> own_meth k "__eq__" && not (own_meth k "__hash__")) all then None
  else if List.exists (fun k -> own_meth k "__hash__") (user_mro c)
       && not (List.exists (fun (k : cls) -> k.dataclass && k.dhash) all) then Some `User
  else match List.find_opt (fun (k : cls) -> k.dataclass) (user_mro c) with
    | Some d when d.dhash && (match subtree c with [ k ] -> k == c | _ -> false) && not (List.exists (fun k -> own_meth k "__hash__") (user_mro c)) -> Some (`Data d)
    | _ -> None

(* A value whose hash is the hash of the value (CPython's tuple hash uses its items' hashes) *)
and hash_proxy env ctx pre (t : ty) (v : F.expr) : F.expr =
  match t with
  | TInt | TBool | TStr | TFloat | TNone | TBytes -> v
  | TOptional t' -> let v = spill ctx pre v in F.IfExp (xp F.PIs [ v; F.None_ ], F.None_, hash_proxy env ctx pre t' v)
  | TTuple ts -> let v = spill ctx pre v in xp F.PTuple (List.mapi (fun i t -> hash_proxy env ctx pre t (xp F.PGetItem [ v; int i ])) ts)
  | TEnum e when e.ekind = EPlain -> F.Field (v, enum_index env e, 0)   (* Enum's hash: its name's *)
  | TEnum e when e.ekind = EIntEnum || e.ekind = EStrEnum -> F.Field (v, enum_index env e, 1)   (* int's or str's *)
  | TClass c -> (
    let c = canon c in
    match user_hash_cls c with
    | Some (`Data d) ->
      let v = spill ctx pre v in
      let hashed = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && hash_field g) d.dfields) (layout c) in
      if List.exists (fun f -> may_be_unset c f) hashed then outside "a hash of a dataclass whose field may be unset";
      xp F.PTuple (List.map (fun (f : field) -> hash_proxy env ctx pre f.fty (F.Field (v, cls_index env c, field_index c f))) hashed)
    | Some `User ->
      (* its hash as an int whose own hash it is *)
      let h = spill ctx pre (F.X (F.XInvoke (mname env "__hash__"), [ v ])) in
      let p = F.Int (Z.pred (Z.shift_left Z.one 61)) in
      push pre (F.If (F.And (F.And (xp (F.PCmp F.Lt0) [ xp F.PNeg [ p ]; h ], xp (F.PCmp F.Lt0) [ h; p ]), xp (F.PCmp F.NotEq) [ h; int (-1) ]),
                      [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
      h
    | None -> outside "a hash of a %s" (ty_name t))
  | TByteArray
  | TArray _
  | TList _
  | TTupleOf _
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
  | TLiteral _ | TMaybe _ -> outside "a hash of a %s" (ty_name t)

and user_hash env ctx pre (k : ty) (x : F.expr) : F.expr =
  match k with
  | TClass c when (match user_hash_cls c with Some `User -> true | _ -> false) ->
    let r = spill ctx pre (F.X (F.XInvoke (mname env "__hash__"), [ x ])) in
    let fits = F.And (xp (F.PCmp F.GtE) [ r; F.Int (Z.neg (Z.shift_left Z.one 63)) ], xp (F.PCmp F.Lt0) [ r; F.Int (Z.shift_left Z.one 63) ]) in
    spill ctx pre (F.IfExp (fits, F.IfExp (xp (F.PCmp F.Eq0) [ r; int (-1) ], int (-2), r), xp F.PHash [ r ]))
  | TClass _ -> spill ctx pre (xp F.PHash [ hash_proxy env ctx pre k x ])
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TList _
  | TTuple _
  | TTupleOf _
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
  | TLiteral _ | TMaybe _ -> outside "a hash of a %s with a user __eq__" (ty_name k)

(* The container's table of hashes (made for an empty one; stuck where there is none) *)
and user_tab env ctx pre (c : F.expr) : F.expr =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let g = F.Global (htab_global env) in
  let cid = spill ctx pre (xp F.PId [ c ]) in
  push pre (F.If (xp F.PContains [ cid; g ], [],
                  [ F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ c ]; int 0 ], [ F.ExprStmt (xp F.PSetItem [ g; cid; xp F.PDict [] ]) ], [ stuck ]) ]));
  let tab = spill ctx pre (xp F.PGetItem [ g; cid ]) in
  push pre (F.If (xp F.PIs [ tab; F.None_ ], [ stuck ], []));
  tab

(* CPython's lookup of x (its hash hx) in a dict or set whose keys have a user __eq__: the keys
   met in the order they went in (with no key taken out, the order CPython's probes meet the
   keys of one hash in), each with the same hash compared: the same object, else the stored
   key's == (stored == x). Gives (found, the stored key). *)
and user_lookup env ctx pre ~is_set (kt : ty) (c : F.expr) (tab : F.expr) (hx : F.expr) (x : F.expr) =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let found = fresh ctx and fk = fresh ctx and l = fresh ctx and it = fresh ctx and k = fresh ctx and cnt = fresh ctx and n0 = fresh ctx in
  push pre (F.Assign (found, F.Bool false));
  push pre (F.Assign (fk, F.None_));
  push pre (F.Assign (cnt, int 0));
  push pre (F.Assign (l, xp F.PListOf [ if is_set then c else xp F.PKeys [ c ] ]));
  push pre (F.Assign (k, int 0));
  let ith = F.Local it in
  let hit = [ F.Assign (found, F.Bool true); F.Assign (fk, ith); F.Break ] in
  let eq_pre, eq_e = let sub = ref [] in let e = rich_eq env ctx sub ~ne:false kt kt ith x in (stmts_of sub, e) in
  push pre (F.ListLoop (it, l, k,
    [ F.If (xp F.PContains [ ith; tab ], [], [ stuck ]);
      F.If (xp F.PIs [ ith; x ], (F.If (xp (F.PCmp F.NotEq) [ xp F.PGetItem [ tab; ith ]; hx ], [ stuck ], []) :: hit), []);
      F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ tab; ith ]; hx ],
            [ F.Assign (cnt, xp (F.PBin F.Add) [ F.Local cnt; int 1 ]);
              (* a set's probes run linearly for nine slots, then jump: past that its order is the table's *)
              F.If (F.And (F.Bool is_set, xp (F.PCmp F.Gt0) [ F.Local cnt; int 8 ]), [ stuck ], []);
              F.Assign (n0, xp F.PLen [ c ]) ]
            @ eq_pre @ [
              F.If (eq_e,
                    [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ c ]; F.Local n0 ], [ stuck ], []) ] @ hit,
                    (* an __eq__ that changed the container: CPython starts the lookup again *)
                    [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ c ]; F.Local n0 ], [ stuck ], []) ]) ], []) ]));
  (F.Local found, F.Local fk)

(* An operation on a dict or set whose keys have a user __eq__ (key type kt): None where it is
   not one of these *)
and user_keyed env ctx pre (kt : ty) ~is_set (op : string) (c : F.expr) (rest : F.expr list) : F.expr option =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let c = spill ctx pre c in
  let start x =
    let x = spill ctx pre x in
    let hx = user_hash env ctx pre kt x in
    let tab = user_tab env ctx pre c in
    let found, fk = user_lookup env ctx pre ~is_set kt c tab hx x in
    (x, hx, tab, found, fk) in
  (* a key that the stored ones do not equal but the interpreter's own == would: not modelled *)
  let fresh_key x = F.If (xp F.PContains [ x; c ], [ stuck ], []) in
  let poison () = push pre (F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; F.None_ ])) in
  let insert tab x hx store = [ fresh_key x; store; F.ExprStmt (xp F.PSetItem [ tab; x; hx ]) ] in
  match op, rest with
  | "contains", [ x ] -> let _, _, _, found, _ = start x in Some found
  | "getitem", [ x ] ->
    let x, _, _, found, fk = start x in
    push pre (F.If (found, [], [ fresh_key x ]));
    Some (F.IfExp (found, xp F.PGetItem [ c; fk ], xp F.PGetItem [ c; x ]))
  | "get", [ x; dflt ] ->
    let dflt = spill ctx pre dflt in
    let x, _, _, found, fk = start x in
    push pre (F.If (found, [], [ fresh_key x ]));
    Some (F.IfExp (found, xp F.PGetItem [ c; fk ], dflt))
  | "setitem", [ x; v ] ->
    let v = spill ctx pre v in
    let x, hx, tab, found, fk = start x in
    push pre (F.If (found, [ F.ExprStmt (xp F.PSetItem [ c; fk; v ]) ], insert tab x hx (F.ExprStmt (xp F.PSetItem [ c; x; v ]))));
    Some F.None_
  | "setdefault", [ x; v ] ->
    let v = spill ctx pre v in
    let x, hx, tab, found, fk = start x in
    push pre (F.If (found, [], insert tab x hx (F.ExprStmt (xp F.PSetItem [ c; x; v ])) @ [ F.Assign ((match fk with F.Local i -> i | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> assert false), x) ]));
    Some (xp F.PGetItem [ c; fk ])
  | "add", [ x ] ->
    let x, hx, tab, found, _ = start x in
    push pre (F.If (found, [], insert tab x hx (F.ExprStmt (xp F.PAdd [ c; x ]))));
    Some F.None_
  | ("delitem" | "pop" | "remove" | "discard"), x :: dflt ->
    let dflt = List.map (spill ctx pre) dflt in
    let x, _, _, found, fk = start x in
    let r = fresh ctx in
    let take = match op with
      | "delitem" -> F.ExprStmt (xp F.PDelItem [ c; fk ])
      | "pop" -> F.Assign (r, xp F.PDPop [ c; fk ])
      | _ -> F.ExprStmt (xp F.PDiscard [ c; fk ]) in
    let miss = match op, dflt with
      | "pop", [ d ] -> F.Assign (r, d)
      | "discard", _ -> F.Pass
      | "pop", _ -> F.Assign (r, xp F.PDPop [ c; x ])   (* its KeyError *)
      | "remove", _ -> F.ExprStmt (xp F.PSRemove [ c; x ])
      | _, _ -> F.ExprStmt (xp F.PDelItem [ c; x ]) in
    push pre (F.Assign (r, F.None_));
    push pre (F.If (found, [ take; F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; F.None_ ]) ],
                    [ fresh_key x; miss ]));
    ignore poison;
    Some (F.Local r)
  | "clear", [] ->
    push pre (F.ExprStmt (xp F.PClear [ c ]));
    push pre (F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; xp F.PDict [] ]));
    Some F.None_
  | _, _ -> None

(* s.find(t, start, end) and its kin: t in s[start:end], at its index in s; -1 (or index's
   ValueError) where it is not, or where start is past end or past the str. *)
and str_find ctx pre ~rev ~must s t range =
  let s = spill ctx pre s and t = spill ctx pre t in
  let n = spill ctx pre (xp F.PLen [ s ]) in
  let lt a b = xp (F.PCmp F.Lt0) [ a; b ] and add a b = xp (F.PBin F.Add) [ a; b ] in
  let norm v ~dflt =
    match v with
    | None -> dflt
    | Some v ->
      let v = spill ctx pre v in
      spill ctx pre (F.IfExp (xp F.PIs [ v; F.None_ ], dflt,
                              F.IfExp (lt v (int 0), F.IfExp (lt (add n v) (int 0), int 0, add n v),
                                       F.IfExp (lt n v, n, v)))) in
  let start_raw = match range with a :: _ -> Some a | [] -> None in
  let st = match start_raw with
    | None -> int 0
    | Some a ->
      let a = spill ctx pre a in
      (* past the end stays past it: start > len gives -1 *)
      spill ctx pre (F.IfExp (xp F.PIs [ a; F.None_ ], int 0,
                              F.IfExp (lt a (int 0), F.IfExp (lt (add n a) (int 0), int 0, add n a), a))) in
  let en = norm (match range with [ _; b ] -> Some b | _ -> None) ~dflt:n in
  let sub = xp F.PSlice [ s; st; en; F.None_ ] in
  let r = fresh ctx in
  push pre (F.Assign (r, F.IfExp (F.Or (lt n st, lt en st), int (-1),
                                  xp F.PFind [ sub; t; F.Bool rev ])));
  push pre (F.If (lt (F.Local r) (int 0), (if must then [ raise_ (new_exc "ValueError" [ str "substring not found" ]) ] else []),
                  [ F.Assign (r, add (F.Local r) st) ]));
  F.Local r

(* g.close(): GeneratorExit thrown in, the generator may not yield again *)
and gen_close ctx (g : F.expr) =
  let r = fresh ctx in
  [ F.Try ([ F.Assign (r, resume_mode g (int 1) (new_exc "GeneratorExit" []));
             F.If (xp F.PGetItem [ F.Local r; int 0 ],
                   [ raise_ (new_exc "RuntimeError" [ str "generator ignored GeneratorExit" ]) ], []) ],
           [ ([ xb "GeneratorExit"; xb "StopIteration" ], []) ], [], []) ]

and keyed env ctx pre key xs =
  (* the keys of a sort, max or min: key(x) of each x, in a new list *)
  let xs = spill ctx pre xs and key = spill ctx pre key in
  let ks = fresh ctx and it = fresh ctx and k = fresh ctx and tmp = fresh ctx in
  push pre (F.Assign (ks, F.ListLit (F.TNone, [])));
  push pre (F.Assign (tmp, xp F.PListOf [ xs ]));
  push pre (F.Assign (k, int 0));
  push pre (F.ListLoop (it, tmp, k, [ F.ExprStmt (xp F.PAppend [ F.Local ks; F.X (F.XCallV, [ key; F.Local it ]) ]) ]));
  (F.Local ks, xs)

(* type(a) of the value v: by its own class, the deepest first, for an object; by the value's
   type name for a built-in one *)
and type_text env ctx pre (a : expr) (v : F.expr) : F.expr =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let by_class (c0 : cls) =
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, str (class_text k)) ], [ rest ]))
                ks (F.If (xp (F.PTypeIs 4) [ v ], [ F.Assign (r, str (builtin_text "NoneType")) ], [ stuck ])));
    F.Local r in
  match a.ty with
  | TClass c when is_exc_class c -> outside "type() of an exception as a value"
  | TClass c when (match c.ckind with CKTypedDict _ -> false | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> true) -> by_class (canon c)
  | TOptional (TClass c) when (match c.ckind with CKTypedDict _ -> false | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> true) -> by_class (canon c)
  | TEnum e -> str (enum_text e)
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _
  | TTupleOf _ | TLiteral _ | TClass _ | TOptional (TInt | TFloat | TBool | TStr) ->
    F.Format [ str "<class '"; xp F.PTypeName [ v ]; str "'>" ]
  | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFixed _
  | TFunc _ | TVar _ | TUnion _ | TMaybe _ | TAny | TType _ -> outside "type() of a %s" (ty_name a.ty)

(* A tag's type as a key: a constant's type exactly (type(x) is t) *)
and tag_key env (t : ty) =
  match t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "None"
  | TEnum e -> Printf.sprintf "enum %d" (enum_index env e)
  | TClass c -> Printf.sprintf "class %d" (cls_index env (canon c))
  | TBytes | TByteArray | TArray _ | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor
  | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny
  | TType _ | TLiteral _ | TMaybe _ -> outside "a tag of type %s" (ty_name t)

(* snakehead.reflect.fields() of a class, or of an object by its own class, as the CPython
   module answers it (its _classify): the kinds both sides agree on, others not run *)
and rf_fields_value env ctx pre (a : expr) : F.expr =
  let kind_member n = expr env ctx pre { e = EnumMember (Semantic.Reflect_types.kind_enum, Semantic.Reflect_types.kind_index n);
                                         ty = TEnum Semantic.Reflect_types.kind_enum; loc = a.loc } in
  let rec kind (t : ty) : string * bool =
    match t with
    | TNone -> ("NONE", false) | TBool -> ("BOOL", false) | TInt -> ("INT", false) | TFloat -> ("FLOAT", false)
    | TStr -> ("STR", false) | TFixed _ -> ("FIXED", false) | TEnum _ -> ("ENUM", false) | TAny -> ("ANY", false)
    | TList _ -> ("LIST", false) | TDict _ -> ("DICT", false)
    | TClass c ->
      let c = canon c and g = generic_of c in
      if c.value || g.frozen || c.tparams <> [] || c.origin <> None || c.chost <> None || c.cbuiltin
         || Semantic.Reflect_types.is_runtime_class c
         || (match c.ckind with CKPlain -> false | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> true)
      then outside "reflect.fields() of a field of class %s" c.cname
      else ("CLASS", false)
    | TOptional t | TUnion [ t; TNone ] | TUnion [ TNone; t ] ->
      (match[@warning "-4"] t with TNone | TOptional _ | TUnion _ -> outside "reflect.fields() of this optional" | _ -> ());
      (fst (kind t), true)
    | TBytes | TByteArray | TArray _ | TTuple _ | TTupleOf _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _
    | TFrozenSet _ | TExcType | TTraceback | TFunc _ | TVar _ | TUnion _ | TType _ | TLiteral _ | TMaybe _ ->
      outside "reflect.fields() of a field of type %s" (ty_name t) in
  let rec tag_val (t : tagv) : string * F.expr =
    match t with
    | TagInt n -> ("int", F.Int (Z.of_int64 n))
    | TagFloat (fl, _) -> ("float", F.X (F.XFloat fl, []))
    | TagBool b -> ("bool", F.Bool b)
    | TagStr s -> ("str", str s)
    | TagNone -> ("None", F.None_)
    | TagEnum (e, i) -> (tag_key env (TEnum e), expr env ctx pre { e = EnumMember (e, i); ty = TEnum e; loc = a.loc })
    | TagValue (c, vs) ->
      let c = canon c in
      let args = List.map (fun v -> snd (tag_val v)) vs in
      (tag_key env (TClass c), F.Call (F.Func (fidx env (KCtor (c, List.length args, None, c.targs))), args)) in
  let tuple_of (k : cls) =
    if not (generic_of k).dataclass then outside "reflect.fields() of a class that is not a dataclass itself";
    xp F.PList (List.map (fun (f : field) ->
        if f.fopts.fmeta_src <> [] && f.fopts.fmeta = [] then outside "a metadata not resolved to constants";
        if f.fopts.ftags_src <> [] && List.length f.fopts.ftags <> List.length f.fopts.ftags_src then outside "tags not resolved to constants";
        let kn, opt = kind f.fty in
        let d = fresh ctx in
        push pre (F.Assign (d, xp F.PDict []));
        List.iter (fun (key, t) -> push pre (F.ExprStmt (xp F.PSetItem [ F.Local d; str key; snd (tag_val t) ]))) f.fopts.fmeta;
        let tags = List.map (fun t -> let key, v = tag_val t in xp F.PTuple [ str key; v ]) f.fopts.ftags in
        xp F.PTuple [ str (pub k f.fname); kind_member kn; F.Bool opt; F.Local d; F.ListLit (F.TNone, tags) ])
        (dc_fields k)) in
  match[@warning "-4"] a.e, a.ty with
  | TypeRef (TClass c), _ -> tuple_of (canon c)
  | _, TClass c0 ->
    let v = spill ctx pre (expr env ctx pre a) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below (canon c0)) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, tuple_of k) ], [ rest ]))
                ks (F.ExprStmt (F.Neg (F.Bool true))));
    F.Local r
  | _ -> outside "reflect.fields() of this argument"

(* dataclasses.fields() of a class, or of an object by its own class *)
and dc_fields_value env ctx pre (a : expr) : F.expr =
  let tuple_of (k : cls) =
    if not (generic_of k).dataclass then outside "fields() of a class that is not a dataclass itself";
    let meta (f : field) =
      if f.fopts.fmeta_src <> [] && f.fopts.fmeta = [] then outside "a metadata not resolved to constants";
      let d = fresh ctx in
      push pre (F.Assign (d, xp F.PDict []));
      List.iter (fun (key, t) ->
          let v = match t with
            | TagInt n -> F.Int (Z.of_int64 n)
            | TagFloat (fl, _) -> F.X (F.XFloat fl, [])
            | TagBool b -> F.Bool b
            | TagStr s -> str s
            | TagNone -> F.None_
            | TagEnum (e, i) -> expr env ctx pre { e = EnumMember (e, i); ty = TEnum e; loc = f.floc }
            | TagValue _ -> outside "a value struct in a field's metadata" in
          push pre (F.ExprStmt (xp F.PSetItem [ F.Local d; str key; v ]))) f.fopts.fmeta;
      F.Local d in
    xp F.PTuple (List.map (fun (f : field) ->
        xp F.PTuple [ str (pub k f.fname); F.Bool f.fopts.finit; F.Bool f.fopts.frepr; F.Bool f.fopts.fcompare; F.Bool f.fopts.fkw_only; meta f ])
        (dc_fields k)) in
  match[@warning "-4"] a.e, a.ty with
  | TypeRef (TClass c), _ -> tuple_of (canon c)
  | _, TClass c0 ->
    let v = spill ctx pre (expr env ctx pre a) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below (canon c0)) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, tuple_of k) ], [ rest ]))
                ks (F.ExprStmt (F.Neg (F.Bool true))));
    F.Local r
  | _ -> outside "fields() of this argument"

(* a type value's __name__ or __module__: by the types the program names, else a built-in's *)
(* The exception classes a type value may name: the built-in ones and the program's, each with
   its text (a type value is its text) and its bases' texts, itself first *)
and exc_classes env : (cls * string * string list) list =
  let users = List.filter (fun (c : cls) -> is_exc_class c && (try ignore (class_text c); ignore (cls_index env c); true with Outside _ -> false)) env.classes in
  let all = List.map snd Semantic.Exceptions.classes @ users in
  let rec up (c : cls) = class_text (canon c) :: (match c.base with Some b -> up (canon b) | None -> []) in
  List.map (fun c -> (canon c, class_text (canon c), up c)) all

(* type(e) of an exception e, as a type value: the deepest class it is an instance of *)
and exc_class_text env ctx pre (e : F.expr) : F.expr =
  let ks = List.stable_sort (fun (_, _, a) (_, _, b) -> Int.compare (List.length b) (List.length a)) (exc_classes env) in
  let r = fresh ctx in
  push pre (F.Assign (r, F.None_));
  push pre (List.fold_right (fun (k, t, _) rest -> F.If (xp (F.PIsExc [ exc_of_cls env k ]) [ e ], [ F.Assign (r, str t) ], [ rest ]))
              ks (F.ExprStmt (F.Neg (F.Bool true))));
  F.Local r

(* issubclass(c, b) of two type values *)
and exc_subtype env ctx pre (c : F.expr) (b : F.expr) : F.expr =
  let c = spill ctx pre c and b = spill ctx pre b in
  List.fold_right (fun (_, t, ups) rest ->
      F.IfExp (xp (F.PCmp F.Eq0) [ c; str t ], xp F.PContains [ b; F.ListLit (F.TNone, List.map str ups) ], rest))
    (exc_classes env) (F.Neg (F.Bool true))

and type_attr env (t : F.expr) ~(name : bool) : F.expr =
  let classes = List.filter_map (fun (c : cls) -> match class_text c with
      | x -> Some (x, if name then c.cname else py_module_of c) | exception Outside _ -> None) env.classes in
  let enums = List.map (fun ((e : enum_), _) -> (enum_text e, if name then e.ename else enum_module e)) env.enums in
  let classes = classes @ enums in
  let fallback = if name then xp F.PSlice [ t; int 8; int (-2); F.None_ ] else str "builtins" in
  List.fold_right (fun (x, v) rest -> F.IfExp (xp (F.PCmp F.Eq0) [ t; str x ], str v, rest)) classes fallback

and runtime env ctx pre (x : expr) (b : builtin) args order vs =
  let p op = xp op (vs ()) in
  let recv_ty = match args with a :: _ -> a.ty | [] -> TNone in
  let u64_method fn =
    (* xs.count(m), s.discard(m)...: a u64 compared by its value, which here is the int's *)
    let pre_, post = ("snakehead::", "_u64") in
    if String.starts_with ~prefix:pre_ fn && String.ends_with ~suffix:post fn then
      let m = String.sub fn (String.length pre_) (String.length fn - String.length pre_ - String.length post) in
      if List.mem m [ "count"; "index"; "remove"; "get"; "pop"; "discard" ] then Some m else None
    else None in
  match b.info.bcall with
  | CFunc fn when u64_method fn <> None ->
    runtime env ctx pre x { b with info = { b.info with bcall = CMethod (Option.get (u64_method fn)) } } args order vs
  | CFunc "snakehead::contains_u64" -> (
    match (args, vs ()) with
    | [ c; _ ], [ cv; v ] when not (user_eq c.ty) -> xp F.PContains [ v; view_val c cv ]
    | _, _ -> outside "a u64 in a container of objects")
  | CFunc "snakehead::delitem_u64" -> (
    match[@warning "-4"] (args, vs ()) with
    | [ { ty = TDict (kt, _); _ }; _ ], [ d; k ] when not (user_eq kt) -> xp F.PDelItem [ d; k ]
    | _, _ -> outside "del of a u64 key in a dict of objects")
  | CFunc fn -> (
    let excw = "snakehead::exception_with<snakehead::" in
    if String.starts_with ~prefix:excw fn then
      let name = String.sub fn (String.length excw) (String.length fn - String.length excw - 1) in
      F.X (F.XExc (xb name), vs ())
    else if user_eq recv_ty && List.mem fn [ "snakehead::py_contains"; "snakehead::py_index"; "snakehead::py_count" ] then
      match vs () with
      | [ c; v ] -> user_search env ctx pre (match fn with "snakehead::py_contains" -> `Contains | "snakehead::py_index" -> `Index | _ -> `Count) recv_ty c v
      | _ -> outside "%s of values with a user __eq__" fn
    else if user_eq recv_ty && fn = "snakehead::py_remove" then
      match vs () with
      | [ c; v ] ->
        (* list.remove(x): the first item == x (index's search), popped *)
        let c = spill ctx pre c in
        let i = spill ctx pre (user_search env ctx pre `Remove recv_ty c v) in
        push pre (F.ExprStmt (xp F.PPop [ c; i ]));
        F.None_
      | _ -> outside "%s of values with a user __eq__" fn
    else if fn = "snakehead::iter_view" || fn = "snakehead::reversed_view" then
      match args with
      | [ a ] -> (
        match sized_source a with
        | Some (d, kind, msg) ->
          (* the dict's iterator (or its reverse one), as a loop over it steps (sized_step) *)
          let rev = fn = "snakehead::reversed_view" in
          ignore msg;
          let dv = spill ctx pre (expr env ctx pre d) in
          let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx in
          List.iter (push pre) (dict_iter_init dv ~back:rev ~pos ~left ~used0 ~ver0);
          (* its state: pos, left, the dict, used0, ver0, the kind, back *)
          F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("view", 1))), []); int 0; F.None_;
                                F.Local pos; F.Local left; dv; F.Local used0; F.Local ver0; int kind; F.Bool rev ])
        | None -> outside "iter() of a dict view held elsewhere (%s)" (match[@warning "-4"] a.e with Call (Builtin { info = { bcall = CFunc m; _ }; _ }, _, _) -> m | Call (Builtin b, _, _) -> bk_name b | Call _ -> "call" | Local _ -> "local" | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | Field _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> "other"))
      | _ -> outside "iter_view"
    else if fn = "snakehead::free_var" then
      (* a closure's read of a local its function assigns later: the value once assigned (read
         only then); before, CPython's NameError *)
      match args with
      | [ v; bound; name ] ->
        let bound = expr env ctx pre bound and name = expr env ctx pre name in
        (* the flag's box holds None until the assignment sets it *)
        push pre (F.If (xp F.PIs [ bound; F.Bool true ], [], [ raise_ (new_exc "NameError" [ F.Format [ str "cannot access free variable '"; name;
                                                                              str "' where it is not associated with a value in enclosing scope" ] ]) ]));
        expr env ctx pre v
      | _ -> outside "free_var"
    else if fn = "snakehead::is_subtype" then
      (match vs () with [ c; b ] -> exc_subtype env ctx pre c b | _ -> outside "is_subtype")
    else if fn = "snakehead::type_repr" && (match[@warning "-4"] args with [ { ty = (TType _ | TExcType); _ } ] -> true | _ -> false) then
      List.hd (vs ())   (* a type value is its text *)
    else if fn = "snakehead::type_attr_name" || fn = "snakehead::type_attr_module" then
      match[@warning "-4"] args with
      | [ { e = TypeOf a; _ } ] when fn = "snakehead::type_attr_name" ->
        let v = spill ctx pre (expr env ctx pre a) in
        unseen_check env ctx pre a v;
        xp F.PTypeName [ v ]
      | [ { e = TypeRef (TClass c); _ } ] when fn = "snakehead::type_attr_name" -> str (canon c).cname
      | [ a ] -> type_attr env (spill ctx pre (expr env ctx pre a)) ~name:(fn = "snakehead::type_attr_name")
      | _ -> outside "a type's name"
    else
      match[@warning "-4"] fn, vs () with
      | ("snakehead::exception_str" | "snakehead::exception_str_or_none"), [ e ] -> F.X (F.XShow false, [ e ])
      | ("snakehead::exception_repr" | "snakehead::exception_repr_or_none"), [ e ] -> F.X (F.XShow true, [ e ])
      | "snakehead::exception_args", [ e ] -> xp F.PExcArgs [ e ]
      | "snakehead::with_cause", [ e; c ] ->
        let e = spill ctx pre e in
        push pre (F.ExprStmt (xp F.PSetItem [ F.Global (causes_global env); e; c ]));
        e
      | f, [ v ] when String.starts_with ~prefix:"snakehead::overload_member<" f || f = "snakehead::overload_not_none" ->
        (* the overload's result type: when the value has it, the value; otherwise the TypeError
           compiled code raises (SPEC.md 4.3 row 12; CPython goes on with the value):
           "f() returned U, but the overload chosen for this call gives T" *)
        let v = spill ctx pre v in
        let ok = if f = "snakehead::overload_not_none" then xp F.PNot [ xp F.PIs [ v; F.None_ ] ]
                 else if x.ty = TInt then F.Or (type_test env TInt v, type_test env TBool v)
                 else type_test env x.ty v in
        let fname = match[@warning "-4"] args with { e = Call (Func fn, _, _); _ } :: _ -> Some fn.name | _ -> None in
        (match fname with
         | Some fname ->
           let got = F.IfExp (xp F.PIs [ v; F.None_ ], str "None", xp F.PTypeName [ v ]) in
           push pre (F.If (ok, [], [ raise_ (new_exc "TypeError" [ F.Format [ str (fname ^ "() returned "); got;
                                                                              str (", but the overload chosen for this call gives " ^ py_type_name x.ty) ] ]) ]))
         | None -> push pre (F.If (ok, [], [ F.ExprStmt (F.Neg (F.Bool true)) ])));
        v
      | "snakehead::handling", [] when !track_context ->
        let st = F.Global (handling_global env) in
        F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ st ]; int 0 ], xp F.PGetItem [ st; int (-1) ], F.None_)
      | "snakehead::exception_add_note", [ e; n ] ->
        let e = spill ctx pre e and n = spill ctx pre n in
        let notes = F.Global (notes_global env) in
        push pre (F.If (xp F.PContains [ e; notes ], [], [ F.ExprStmt (xp F.PSetItem [ notes; e; F.ListLit (F.TNone, []) ]) ]));
        push pre (F.ExprStmt (xp F.PAppend [ xp F.PGetItem [ notes; e ]; n ]));
        F.None_
      | "snakehead::exception_notes", [ e ] ->
        let e = spill ctx pre e in
        let notes = F.Global (notes_global env) in
        push pre (F.If (xp F.PContains [ e; notes ], [],
                        [ raise_ (new_exc "AttributeError" [ F.Format [ str "'"; xp F.PTypeName [ e ]; str "' object has no attribute '__notes__'" ] ]) ]));
        xp F.PGetItem [ notes; e ]
      | "snakehead::with_traceback", [ e; tb ] when !tb_watch ->
        let e = spill ctx pre e in
        push pre (F.SetField (e, 0, tb_slot, tb));
        e
      | "snakehead::exception_traceback_read", [ e ] when !tb_watch -> tb_value e
      | ("snakehead::traceback_name" | "snakehead::traceback_filename" | "snakehead::traceback_lineno"
        | "snakehead::traceback_source" | "snakehead::traceback_next"), [ tb ] when !tb_watch ->
        let k = match fn with
          | "snakehead::traceback_name" -> 0 | "snakehead::traceback_filename" -> 1 | "snakehead::traceback_lineno" -> 2
          | "snakehead::traceback_source" -> 3 | _ -> 4 in
        xp F.PGetItem [ tb; int k ]
      | "snakehead::exception_type_name", [ e ] ->
        (* the report's name: the module before it outside __main__ *)
        let e = spill ctx pre e in
        let k = exc_class_text env ctx pre e in
        let r = fresh ctx in
        push pre (F.Assign (r, F.None_));
        push pre (List.fold_right (fun (_, t, _) rest ->
            let n = String.sub t 8 (String.length t - 10) in
            let n = if String.starts_with ~prefix:"__main__." n then String.sub n 9 (String.length n - 9) else n in
            F.If (xp (F.PCmp F.Eq0) [ k; str t ], [ F.Assign (r, str n) ], [ rest ])) (exc_classes env) (F.ExprStmt (F.Neg (F.Bool true))));
        F.Local r
      | "snakehead::exception_report_str", [ e ] ->
        (* str(e), or "<exception str() failed>" when its __str__ raises (a fatal error stops) *)
        let e = spill ctx pre e in
        let r = fresh ctx in
        push pre (F.Try ([ F.Assign (r, F.X (F.XShow false, [ e ])) ], [ ([ xb "Exception" ], [ F.Assign (r, str "<exception str() failed>") ]) ], [], []));
        F.Local r
      | "snakehead::with_traceback", [ e; tb ] ->
        (* with None, or __exit__'s stand-in for the traceback it was given: e itself (what a
           traceback holds reaches only the text of an uncaught one, on stderr, and reads of it,
           which are not modelled); another traceback object is not modelled *)
        let e = spill ctx pre e and tb = spill ctx pre tb in
        push pre (F.If (F.Or (xp F.PIs [ tb; F.None_ ], xp (F.PCmp F.Eq0) [ tb; str "<traceback>" ]), [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
        e
      | "snakehead::list_as_floats", [ l ] ->
        let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
        push pre (F.Assign (src, xp F.PListOf [ l ]));
        push pre (F.Assign (out, F.ListLit (F.TNone, [])));
        push pre (F.Assign (k, int 0));
        push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; xp F.PToFloat [ F.Local it ] ]) ]));
        F.Local out
      | ("snakehead::time::perf_counter" | "snakehead::time::perf_counter_ns" | "snakehead::time::time" | "snakehead::time::time_ns"), [] ->
        let g = clock_global env in
        push pre (F.SetGlobal (g, xp (F.PBin F.Add) [ F.Global g; int 1 ]));
        let ns = if String.ends_with ~suffix:"::time" fn || String.ends_with ~suffix:"::time_ns" fn
          then xp (F.PBin F.Add) [ F.Global g; F.Int (Z.of_string "1800000000000000000") ] else F.Global g in
        if String.ends_with ~suffix:"_ns" fn then ns else xp F.PTrueDiv [ ns; F.X (F.XFloat 1e9, []) ]
      | "snakehead::time::sleep", [ secs ] ->
        let secs = spill ctx pre secs in
        let g = clock_global env in
        (* CPython's _PyTime_FromSecondsObject first: a NaN, and nanoseconds past a 64-bit count *)
        let lo = F.Int (Z.neg (Z.shift_left Z.one 63)) and hi = F.Int (Z.shift_left Z.one 63) in
        let out_of v = F.Or (xp (F.PCmp F.Lt0) [ v; lo ], xp (F.PCmp F.GtE) [ v; hi ]) in
        push pre (F.If (type_test env TFloat secs,
                        [ F.If (xp (F.PCmp F.NotEq) [ secs; secs ], [ raise_ (new_exc "ValueError" [ str "Invalid value NaN (not a number)" ]) ], []);
                          F.If (out_of (xp (F.PBin F.Mult) [ secs; F.X (F.XFloat 1e9, []) ]),
                                [ raise_ (new_exc "OverflowError" [ str "timestamp out of range for platform time_t" ]) ], []) ],
                        [ F.If (out_of (xp (F.PBin F.Mult) [ secs; F.Int (Z.of_int 1000000000) ]),
                                [ raise_ (new_exc "OverflowError" [ str "timestamp too large to convert to C PyTime_t" ]) ], []) ]));
        push pre (F.If (xp (F.PCmp F.Lt0) [ secs; int 0 ], [ raise_ (new_exc "ValueError" [ str "sleep length must be non-negative" ]) ], []));
        push pre (F.SetGlobal (g, xp (F.PBin F.Add) [ F.Global g; xp F.PIntOf [ xp (F.PBin F.Mult) [ secs; F.X (F.XFloat 1e9, []) ] ] ]));
        F.None_
      | "snakehead::percent_spec", [ fl; c; t; w; hp; pr ] ->
        xp (F.PStrOp 25) [ fl; c; t; F.X (F.XShow false, [ w ]); F.X (F.XShow false, [ hp ]); F.X (F.XShow false, [ pr ]) ]
      | "snakehead::str_maketrans", xs ->
        (* the table as a dict of code points *)
        let d = fresh ctx in
        push pre (F.Assign (d, xp F.PDict []));
        let loop src body =
          let l = fresh ctx and it = fresh ctx and k = fresh ctx in
          push pre (F.Assign (l, src)); push pre (F.Assign (k, int 0));
          push pre (F.ListLoop (it, l, k, body (F.Local it) (F.Local k))) in
        let set k v = F.ExprStmt (xp F.PSetItem [ F.Local d; k; v ]) in
        (match[@warning "-4"] args, xs with
         | { ty = TStr; _ } :: _, x :: y :: z ->
           let x = spill ctx pre x and y = spill ctx pre y in
           push pre (F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ x ]; xp F.PLen [ y ] ],
                           [ raise_ (new_exc "ValueError" [ str "the first two maketrans arguments must have equal length" ]) ], []));
           loop (xp F.PListOf [ x ]) (fun c i -> [ set (xp F.POrd [ c ]) (xp F.POrd [ xp F.PGetItem [ y; xp (F.PBin F.Sub) [ i; int 1 ] ] ]) ]);
           (match z with [ z ] -> loop (xp F.PListOf [ z ]) (fun c _ -> [ set (xp F.POrd [ c ]) F.None_ ]) | _ -> ())
         | [ { ty = TDict (TStr, _); _ } ], [ m ] ->
           let m = spill ctx pre m in
           loop (xp F.PListOf [ m ]) (fun key _ ->
               [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ key ]; int 1 ],
                       [ raise_ (new_exc "ValueError" [ str "string keys in translatetable must be of length 1" ]) ], []);
                 set (xp F.POrd [ key ]) (xp F.PGetItem [ m; key ]) ])
         | [ { ty = TDict (TInt, _); _ } ], [ m ] ->
           let m = spill ctx pre m in
           loop (xp F.PListOf [ m ]) (fun key _ -> [ set key (xp F.PGetItem [ m; key ]) ])
         | _, _ -> outside "str.maketrans of these");
        F.Local d
      | "snakehead::str_translate", [ s0; tbl ] ->
        let s0 = spill ctx pre s0 and tbl = spill ctx pre tbl in
        let out = fresh ctx and l = fresh ctx and it = fresh ctx and k = fresh ctx and v = fresh ctx and c = fresh ctx in
        push pre (F.Assign (out, str ""));
        push pre (F.Assign (l, xp F.PListOf [ s0 ])); push pre (F.Assign (k, int 0));
        let add e = F.Assign (out, xp (F.PBin F.Add) [ F.Local out; e ]) in
        push pre (F.ListLoop (it, l, k,
          [ F.Assign (c, xp F.POrd [ F.Local it ]);
            F.If (xp F.PContains [ F.Local c; tbl ],
                  [ F.Assign (v, xp F.PGetItem [ tbl; F.Local c ]);
                    F.If (xp F.PIs [ F.Local v; F.None_ ], [],
                          [ F.If (F.Or (type_test env TInt (F.Local v), type_test env TBool (F.Local v)),
                                  [ F.If (F.Or (xp (F.PCmp F.Lt0) [ F.Local v; int 0 ], xp (F.PCmp F.GtE) [ F.Local v; int 0x110000 ]),
                                          [ raise_ (new_exc "ValueError" [ str "character mapping must be in range(0x110000)" ]) ], []);
                                    add (xp F.PChr [ F.Local v ]) ],
                                  [ add (F.Local v) ]) ]) ],
                  [ add (F.Local it) ]) ]));
        F.Local out
      | "snakehead::view_eq", [ a; b ] ->
        (* keys and items views as sets of their elements; values views (by identity) not modelled *)
        let fresh_view (e : expr) = match[@warning "-4"] e.e with
          | Call (Builtin { bk = DictView _; _ }, _, _)
          | Call (Builtin { info = { bcall = CMethod ("keys_view" | "values_view" | "items_view"); _ }; _ }, _, _) -> true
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
          | Bytes _ | BigInt _ -> false in
        if List.exists (fun (e : expr) -> match[@warning "-4"] e.ty with TDictView (VValues, _, _) -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) args then
          (* values views by identity: one local with itself, or a view made for this == *)
          match[@warning "-4"] args with
          | [ { e = Local v; _ }; { e = Local w; _ } ] when v == w -> F.Bool true
          | [ x1; x2 ] when fresh_view x1 || fresh_view x2 -> ignore (spill ctx pre a); ignore (spill ctx pre b); F.Bool false
          | _ -> outside "== of values views held elsewhere"
        else
        let sa = spill ctx pre (xp F.PSetOf [ xp F.PListOf [ a ] ]) and sb = spill ctx pre (xp F.PSetOf [ xp F.PListOf [ b ] ]) in
        let empty x y = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.Sub) [ x; y ] ]; int 0 ] in
        F.And (empty sa sb, empty sb sa)
      | "snakehead::frozenset_isdisjoint", [ a; b ] ->
        xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.BitAnd) [ a; b ] ]; int 0 ]
      | "snakehead::exception_cause", [ e ] -> xp F.PDGet [ F.Global (causes_global env); e; F.None_ ]
      | "snakehead::exception_suppress_context", [ e ] ->
        (* set by raise ... from (a cause given, None too) *)
        xp F.PContains [ e; F.Global (causes_global env) ]
      | "snakehead::exception_context", [ e ] when !track_context -> xp F.PDGet [ F.Global (contexts_global env); e; F.None_ ]
      | "snakehead::exception_code", [ e ] ->
        (* SystemExit.code: None for no args, the one arg, or the args *)
        let a = spill ctx pre (xp F.PExcArgs [ e ]) in
        let n = xp F.PLen [ a ] in
        F.IfExp (xp (F.PCmp F.Eq0) [ n; int 0 ], F.None_, F.IfExp (xp (F.PCmp F.Eq0) [ n; int 1 ], xp F.PGetItem [ a; int 0 ], a))
      | "snakehead::unreachable", _ ->
        (* a branch the checker proved unreachable: reached, the run is not modelled *)
        push pre (F.ExprStmt (F.Neg (F.Bool true))); F.None_
      | "snakehead::set_exception_args", e :: a -> xp F.PSetArgs [ e; xp F.PTuple a ]
      | "snakehead::type_attr_name", _ -> (
        match args with
        | [ { e = TypeOf a; _ } ] -> xp F.PTypeName [ expr env ctx pre a ]
        | [ { e = TypeRef (TClass c); _ } ] -> str (canon c).cname
        | _ -> outside "a type's name")
      | "snakehead::any_is", [ a; b ] ->
        (* an Any and an object (the checker's restriction): whether the box holds that very
           object; an Any is its value here *)
        xp F.PIs [ a; b ]
      | "snakehead::hash_result", [ r ] ->
        (* a user __hash__'s result as CPython's slot keeps it: the int where it fits a
           Py_ssize_t, -1 made -2, else the int's own hash *)
        let r = spill ctx pre r in
        let fits = F.And (xp (F.PCmp F.GtE) [ r; F.Int (Z.neg (Z.shift_left Z.one 63)) ], xp (F.PCmp F.Lt0) [ r; F.Int (Z.shift_left Z.one 63) ]) in
        F.IfExp (fits, F.IfExp (xp (F.PCmp F.Eq0) [ r; int (-1) ], int (-2), r), xp F.PHash [ r ])
      | "snakehead::list_sum", [ a ] -> xp F.PSum [ a; int 0 ]
      | "snakehead::list_sum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a ] -> xp F.PSum [ a; F.X (F.XFloat 0.0, []) ]
      | ("snakehead::list_max" | "snakehead::list_max_or"), [ a ] -> xp F.PMax [ a ]
      | ("snakehead::list_max_or" | "snakehead::list_min_or"), [ a; d ] ->
        (* max(xs, default=d): d for an empty xs; d evaluated before (both are arguments) *)
        let a = spill ctx pre a and d = spill ctx pre d in
        let p = if fn = "snakehead::list_max_or" then F.PMax else F.PMin in
        F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], d, xp p [ a ])
      | "snakehead::exception_value", [ e ] ->
        (* StopIteration.value: its first arg, or None *)
        let a = spill ctx pre (xp F.PExcArgs [ e ]) in
        F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], F.None_, xp F.PGetItem [ a; int 0 ])
      | ("snakehead::list_min" | "snakehead::list_min_or"), [ a ] -> xp F.PMin [ a ]
      | "snakehead::sorted", [ a ] -> xp F.PSorted [ a; F.Bool false ]
      | "snakehead::sorted", [ a; r ] -> xp F.PSorted [ a; r ]
      | "snakehead::sorted_by", a :: key :: r ->
        let ks, a = keyed env ctx pre key a in
        xp F.PSortBy [ ks; a; (match r with [ r ] -> r | _ -> F.Bool false) ]
      | "snakehead::list_max_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMaxBy [ ks; a ]
      | "snakehead::list_min_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMinBy [ ks; a ]
      | ("snakehead::list_max_by" | "snakehead::list_min_by"), [ a; key; d ] ->
        (* with a default: the default when the list is empty *)
        let a = spill ctx pre a and key = spill ctx pre key in
        let d = spill ctx pre d in
        let ks, a = keyed env ctx pre key a in
        let r = fresh ctx in
        let op = if fn = "snakehead::list_max_by" then F.PMaxBy else F.PMinBy in
        push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; int 0 ], [ F.Assign (r, d) ], [ F.Assign (r, xp op [ ks; a ]) ]));
        F.Local r
      | ("snakehead::max_by" | "snakehead::min_by"), key :: (_ :: _ as xs) ->
        (* max(a, b, ..., key=f): over the arguments *)
        let ks, a = keyed env ctx pre key (F.ListLit (F.TNone, xs)) in
        xp (if fn = "snakehead::max_by" then F.PMaxBy else F.PMinBy) [ ks; a ]
      (* an int whose text is made later: its error, past 4300 digits, here *)
      | "snakehead::int_text", [ a ] -> short_int ctx pre a
      | "snakehead::same_object", [ a; b ] -> xp F.PIs [ a; b ]
      | "snakehead::decline", [] -> declined   (* (rich_eq asks the other operand then) *)
      (* (a declined answer is a value here, which nothing a finally clause does can reach) *)
      | "snakehead::put_aside", [] -> F.Bool false
      | "snakehead::put_back", [ a ] -> a
      | "snakehead::undeclined", [ a ] ->
        let r = spill ctx pre a in
        F.IfExp (has_declined r, F.Bool false, r)
      | "snakehead::Int", [ a ] -> xp F.PIntOf [ a ]   (* int() of a bool *)
      (* id() of an object: its place in the heap. A value's (an int, a str) hangs on the
         implementation: outside *)
      | "snakehead::id_of", [ a ] when (match[@warning "-4"] (List.hd args).ty with
          | TList _ | TDict _ | TSet _ | TClass _ | TByteArray -> true | _ -> false) -> xp F.PId [ a ]
      | "snakehead::int_bit_length", [ a ] ->
        let v = spill ctx pre a in
        F.IfExp (xp (F.PCmp F.Eq0) [ v; int 0 ], int 0,
                 xp (F.PBin F.Sub) [ xp F.PLen [ xp F.PBin2 [ xp F.PAbs [ v ] ] ]; int 2 ])
      | "snakehead::math::gcd2", [ a; b ] ->
        (* Euclid's: while y: x, y = y, x % y *)
        let x = fresh ctx and y = fresh ctx and t = fresh ctx in
        push pre (F.Assign (x, xp F.PAbs [ a ]));
        push pre (F.Assign (y, xp F.PAbs [ b ]));
        push pre (F.While (xp (F.PCmp F.NotEq) [ F.Local y; int 0 ],
                           [ F.Assign (t, xp (F.PBin F.Mod) [ F.Local x; F.Local y ]);
                             F.Assign (x, F.Local y); F.Assign (y, F.Local t) ]));
        F.Local x
      | "snakehead::py_contains", [ c; v ] -> xp F.PContains [ v; c ]
      | "snakehead::abs_int", [ a ] -> (
        match args with
        | [ { e = Widen { ty = TFixed k; _ }; _ } ] when not !Syntax.Int_mode.bigint ->
          (* abs of a fixed-width value: a 64-bit int (a u64 above 2**63 - 1 does not fit), wrapped
             as its arithmetic wraps; a plain int's abs is CPython's *)
          let v = spill ctx pre a in
          if k = U64 then
            push pre (F.If (xp (F.PCmp F.GtE) [ v; F.Int (Z.shift_left Z.one 63) ],
                            [ raise_ (new_exc "OverflowError" [ str "a u64 value above 2**63 - 1 does not fit in an int" ]) ], []));
          wrap_fixed I64 (xp F.PAbs [ v ])
        | _ -> xp F.PAbs [ a ])
      (* a container of constants looked into where it is written, and not made (Opt.Literals): each key in turn *)
      | "snakehead::in_literals", v :: ks -> xp F.PContains [ v; xp F.PTuple ks ]
      | ("snakehead::literal_item" | "snakehead::literal_get" | "snakehead::literal_get_or_none"), v :: rest ->
        let v = spill ctx pre v in
        let rec among otherwise = function
          | k :: value :: more -> F.IfExp (xp (F.PCmp F.Eq0) [ v; k ], value, among otherwise more)
          | _ -> otherwise in
        let rec keys = function k :: _ :: more -> k :: keys more | _ -> [] in
        (match fn, rest with
         | "snakehead::literal_item", _ ->
           push pre (F.If (xp F.PContains [ v; xp F.PTuple (keys rest) ], [], [ raise_ (new_exc "KeyError" [ v ]) ]));
           among F.None_ rest
         | "snakehead::literal_get", otherwise :: entries -> among (spill ctx pre otherwise) entries
         | _ -> among F.None_ rest)
      | "snakehead::py_index", [ c; v ] -> xp F.PIndexOf [ c; v ]
      | "snakehead::py_count", [ c; v ] -> xp F.PCount [ c; v ]
      | "snakehead::py_remove", [ c; v ] -> xp F.PRemove [ c; v ]
      | "snakehead::to_tuple", [ a ] -> xp F.PTupleOf [ a ]
      | "snakehead::set_of", [ a ] -> xp F.PSetOf [ a ]
      | ("snakehead::format_int" | "snakehead::format_float" | "snakehead::format_str" | "snakehead::format_u64"), [ v; s ] -> xp F.PFormat [ v; s ]
      | "snakehead::tuple_index", [ t; i ] -> xp F.PGetItem [ t; i ]
      | "snakehead::percent_chr", [ n ] ->
        let n = spill ctx pre n in
        push pre (F.If (F.Or (xp (F.PCmp F.Lt0) [ n; int 0 ], xp (F.PCmp F.Gt0) [ n; int 0x10FFFF ]),
                        [ raise_ (new_exc "OverflowError" [ str "%c arg not in range(0x110000)" ]) ], []));
        xp F.PChr [ n ]
      | "snakehead::format_bool", [ v; s ] ->
        (* bool.__format__: str(b) for an empty spec, else int's *)
        let v = spill ctx pre v and s = spill ctx pre s in
        F.IfExp (xp (F.PCmp F.Eq0) [ s; str "" ], F.X (F.XShow false, [ v ]), xp F.PFormat [ v; s ])
      | ("snakehead::has_key" | "snakehead::key_check" | "snakehead::key_add" | "snakehead::del_key"), d :: F.Int i :: _ -> (
        match args with
        | { ty = TClass c; _ } :: _ ->
          let c = canon c in
          let ci = cls_index env c in
          let d = spill ctx pre d in
          let n = str (List.nth (layout c) (Z.to_int i)).fname in
          let keys = F.Field (d, ci, keys_slot c) in
          let has = xp F.PContains [ n; keys ] in
          (match fn with
           | "snakehead::has_key" -> has
           | "snakehead::key_check" -> push pre (F.If (has, [], [ raise_ (new_exc "KeyError" [ n ]) ])); d
           | "snakehead::key_add" -> push pre (F.If (has, [], [ F.ExprStmt (xp F.PAppend [ keys; n ]) ])); d
           | _ -> push pre (F.If (has, [ F.ExprStmt (xp F.PRemove [ keys; n ]) ], [ raise_ (new_exc "KeyError" [ n ]) ])); F.None_)
        | _ -> assert false)
      | "as_tuple_", [ o ] -> (
        match args with
        | [ { ty = TClass c; _ } ] ->
          let c = canon c in
          let ci = cls_index env c in
          let o = spill ctx pre o in
          xp F.PTuple (List.map (fun f -> F.Field (o, ci, field_index c f)) (layout c))
        | _ -> assert false)
      | "snakehead::key_count", [ d ] -> (
        match args with
        | [ { ty = TClass c; _ } ] -> xp F.PLen [ F.Field (d, cls_index env c, keys_slot (canon c)) ]
        | _ -> assert false)
      | "enum_invert_", [ a ] -> (
        match x.ty with
        | TEnum e ->
          let ci = enum_index env e in
          let v = spill ctx pre (F.Field (a, ci, 1)) in
          let mask = F.Int (flag_mask e) in
          let r = if e.ekind = EIntFlag then begin
              (* its bits flipped up to the highest of its members' and its own *)
              let all = fresh ctx and top = fresh ctx in
              push pre (F.Assign (top, xp F.PMax [ xp F.PTuple [ mask; v ] ]));
              push pre (F.Assign (all, int 0));
              push pre (F.While (xp (F.PCmp F.Lt0) [ F.Local all; F.Local top ],
                                 [ F.Assign (all, xp (F.PBin F.BitOr) [ xp (F.PBin F.LShift) [ F.Local all; int 1 ]; int 1 ]) ]));
              xp (F.PBin F.BitXor) [ F.Local all; v ]
            end else xp (F.PBin F.BitXor) [ v; mask ] in
          F.Call (F.Func (fidx env (KFlagOf e)), [ r ])
        | TInt
        | TFloat
        | TBool
        | TStr
        | TBytes
        | TByteArray
        | TArray _
        | TNone
        | TList _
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
        | TFixed _
        | TFunc _
        | TVar _
        | TUnion _
        | TAny
        | TType _
        | TLiteral _ | TMaybe _ -> outside "~ of a %s" (ty_name x.ty))
      | "enum_contains_", [ w; pt ] -> (
        match args with
        | { ty = TEnum e; _ } :: _ ->
          let ci = enum_index env e in
          let pv = spill ctx pre (F.Field (pt, ci, 1)) in
          xp (F.PCmp F.Eq0) [ xp (F.PBin F.BitAnd) [ F.Field (w, ci, 1); pv ]; pv ]
        | _ -> assert false)
      | "enum_name_or_none_", [ a ] -> (
        match args with [ { ty = TEnum e; _ } ] -> F.Field (a, enum_index env e, 0) | _ -> assert false)
      | "enum_bit_count_", [ a ] -> (
        match args with
        | [ { ty = TEnum e; _ } ] ->
          let b = fresh ctx and n = fresh ctx in
          push pre (F.Assign (b, F.Field (a, enum_index env e, 1)));
          push pre (F.Assign (n, int 0));
          push pre (F.While (xp (F.PCmp F.NotEq) [ F.Local b; int 0 ],
                             [ F.Assign (b, xp (F.PBin F.BitAnd) [ F.Local b; xp (F.PBin F.Sub) [ F.Local b; int 1 ] ]);
                               F.Assign (n, xp (F.PBin F.Add) [ F.Local n; int 1 ]) ]));
          F.Local n
        | _ -> assert false)
      | "enum_value_members_", [ a ] -> (
        match args with
        | [ { ty = TEnum e; _ } ] ->
          let ci = enum_index env e in
          let v = spill ctx pre (F.Field (a, ci, 1)) in
          let l = fresh ctx in
          push pre (F.Assign (l, F.ListLit (F.TNone, [])));
          List.iter (fun k ->
              let mv = F.Int (flag_value e k) in
              push pre (F.If (xp (F.PCmp F.Eq0) [ xp (F.PBin F.BitAnd) [ v; mv ]; mv ],
                              [ F.ExprStmt (xp F.PAppend [ F.Local l; xp F.PGetItem [ F.Global (enum_global env ci); int k ] ]) ], [])))
            (canonical_index e);
          F.Local l
        | _ -> assert false)
      | "snakehead::sys_platform", [] ->
        (* (the machine this runs on, as a build for it says: modules.hpp) *)
        str (if Sys.win32 then "win32" else if Sys.file_exists "/System/Library" then "darwin" else "linux")
      | "snakehead::system_exit", [ a ] ->
        (* sys.exit(None) (and sys.exit()): SystemExit(), no args, as CPython's *)
        let a = spill ctx pre a in
        F.IfExp (xp F.PIs [ a; F.None_ ], F.X (F.XExc (xb "SystemExit"), []), F.X (F.XExc (xb "SystemExit"), [ a ]))
      | "snakehead::bytes", [] -> xp F.PBytes [ F.Str [] ]
      | "snakehead::bytearray", [] -> xp F.PByteArrayOf [ int 0 ]
      | ("snakehead::bytes::of_count" | "snakehead::bytes::of_view" | "snakehead::bytes::of_ints"), [ a ] -> xp F.PBytesOf [ a ]
      | ("snakehead::bytearray::of_count" | "snakehead::bytearray::of_view" | "snakehead::bytearray::of_ints"), [ a ] -> xp F.PByteArrayOf [ a ]
      | "snakehead::bytes::fromhex", [ a ] -> xp (F.PCodec 2) [ a ]
      | "snakehead::bytearray::fromhex", [ a ] -> xp F.PByteArrayOf [ xp (F.PCodec 2) [ a ] ]
      | "snakehead::encode_utf8", [ a ] -> xp (F.PCodec 0) [ a; str "utf-8"; str "strict" ]
      | "snakehead::encode_ascii", [ a ] -> xp (F.PCodec 0) [ a; str "ascii"; str "strict" ]
      | "snakehead::encode_latin1", [ a ] -> xp (F.PCodec 0) [ a; str "latin-1"; str "strict" ]
      | "snakehead::encode_named", [ a; n; e ] -> xp (F.PCodec 0) [ a; n; e ]
      | f, xs when String.starts_with ~prefix:"std::get<" f ->
        let k = int_of_string (String.sub f 9 (String.length f - 10)) in
        xp F.PGetItem [ List.hd xs; int k ]
      | f, xs when String.starts_with ~prefix:"snakehead::min_of" f -> xp F.PMin [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::max_of" f -> xp F.PMax [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::math::" f -> (
        let n = String.sub f 17 (String.length f - 17) in
        match (n, xs) with
        | ("floor" | "ceil" | "trunc"), [ a ] ->
          let k = match n with "floor" -> 15 | "ceil" -> 16 | _ -> 22 in
          if x.ty = TInt then xp F.PIntOf [ xp (F.PFloatOp k) [ xp F.PToFloat [ a ] ] ] else xp (F.PFloatOp k) [ a ]
        | "fma", [ a; b; c ] ->
          (* x * y + z rounded once; CPython's ValueError for a nan from numbers, OverflowError
             for an infinity from finite ones *)
          let fs = List.map (fun v -> spill ctx pre (xp F.PToFloat [ v ])) [ a; b; c ] in
          let r = spill ctx pre (xp (F.PFloatOp 28) fs) in
          let nan v = xp (F.PCmp F.NotEq) [ v; v ] in
          let inf v = xp (F.PCmp F.Eq0) [ xp F.PAbs [ v ]; F.X (F.XFloat Float.infinity, []) ] in
          let any f = List.fold_left (fun acc v -> F.Or (acc, f v)) (F.Bool false) fs in
          push pre (F.If (F.And (nan r, xp F.PNot [ any nan ]), [ raise_ (new_exc "ValueError" [ str "invalid operation in fma" ]) ], []));
          push pre (F.If (F.And (inf r, xp F.PNot [ F.Or (any nan, any inf) ]), [ raise_ (new_exc "OverflowError" [ str "overflow in fma" ]) ], []));
          r
        | "nextafter", [ a; b ] -> xp (F.PFloatOp 29) [ xp F.PToFloat [ a ]; xp F.PToFloat [ b ]; F.X (F.XFloat 1.0, []) ]
        | "nextafter_steps", [ a; b; st ] ->
          let st = spill ctx pre (xp F.PIntOf [ st ]) in
          push pre (F.If (xp (F.PCmp F.Lt0) [ st; int 0 ], [ raise_ (new_exc "ValueError" [ str "steps must be a non-negative integer" ]) ], []));
          (* steps past 2**53: not exact as the float the runtime takes *)
          push pre (F.If (xp (F.PCmp F.Gt0) [ st; F.Int (Z.shift_left Z.one 53) ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
          xp (F.PFloatOp 29) [ xp F.PToFloat [ a ]; xp F.PToFloat [ b ]; xp F.PToFloat [ st ] ]
        | "ulp", [ a ] -> xp (F.PFloatOp 30) [ xp F.PToFloat [ a ] ]
        | "frexp_exponent", [ a ] -> xp F.PIntOf [ xp (F.PFloatOp 46) [ xp F.PToFloat [ a ] ] ]
        | "ldexp", [ a; i ] ->
          (* an exponent past 100000 gives what 100000 gives (0, or an infinity: the range error) *)
          let i = xp F.PMax [ xp F.PTuple [ int (-100000); xp F.PMin [ xp F.PTuple [ int 100000; i ] ] ] ] in
          xp (F.PFloatOp 26) [ xp F.PToFloat [ a ]; xp F.PToFloat [ i ] ]
        | "vector_norm", [ vec; mx; nan ] -> xp (F.PFloatOp 31) [ mx; xp F.PToFloat [ nan ]; vec ]
        | ("isnan" | "isinf" | "isfinite"), [ a ] ->
          let t = spill ctx pre (xp F.PToFloat [ a ]) in
          let nan = xp (F.PCmp F.NotEq) [ t; t ] in
          let inf = xp (F.PCmp F.Eq0) [ xp F.PAbs [ t ]; F.X (F.XFloat Float.infinity, []) ] in
          (match n with "isnan" -> nan | "isinf" -> inf | _ -> xp F.PNot [ F.Or (nan, inf) ])
        | _, _ -> (
          match List.assoc_opt n Runtime.float_ops with
          | Some k -> xp (F.PFloatOp k) (List.map (fun a -> xp F.PToFloat [ a ]) xs)
          | None -> outside "math.%s" n))
      | ("snakehead::truediv_u64" | "snakehead::truediv_u64_int" | "snakehead::truediv_int_u64"), [ a; b ] ->
        (* a u64 is an int here: CPython's true division of the two ints, rounded once *)
        xp F.PTrueDiv [ a; b ]
      | "snakehead::hash_u64", [ a ] -> xp F.PHash [ a ]   (* the int's, as CPython hashes it *)
      | f, _ -> outside "the runtime's %s" f)
  | CMethod (("upper" | "lower") as m) when (match recv_ty with TBytes | TByteArray -> true | (TArray _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    (* ASCII letters' case only, byte by byte *)
    let lo, hi, d = if m = "upper" then (97, 122, -32) else (65, 90, 32) in
    let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
    push pre (F.Assign (src, xp F.PListOf [ List.hd (vs ()) ]));
    push pre (F.Assign (out, F.ListLit (F.TNone, [])));
    push pre (F.Assign (k, int 0));
    let b = F.Local it in
    let letter = F.And (xp (F.PCmp F.GtE) [ b; int lo ], xp (F.PCmp F.LtE) [ b; int hi ]) in
    push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; F.IfExp (letter, xp (F.PBin F.Add) [ b; int d ], b) ]) ]));
    xp (if recv_ty = TByteArray then F.PByteArrayOf else F.PBytesOf) [ F.Local out ]
  | CMethod m when (match recv_ty with TBytes | TByteArray -> true | (TArray _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false)
                  && List.mem m [ "find"; "rfind"; "count"; "startswith"; "endswith"; "replace"; "strip"; "lstrip"; "rstrip";
                                  "split"; "split_whitespace"; "join" ] ->
    (* a bytes method that acts on the bytes as on a str of the same code points (latin-1):
       the receiver and the bytes (or a byte) it is given made strs, the str method run, a bytes
       result made bytes again *)
    let to_s v = xp (F.PCodec 1) [ v; str "latin-1"; str "strict" ] in
    let map_list f l =
      let src = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
      push pre (F.Assign (src, xp F.PListOf [ l ]));
      push pre (F.Assign (out, F.ListLit (F.TNone, [])));
      push pre (F.Assign (k, int 0));
      push pre (F.ListLoop (it, src, k, [ F.ExprStmt (xp F.PAppend [ F.Local out; f (F.Local it) ]) ]));
      F.Local out in
    let xs = List.map2 (fun (a : expr) v ->
        match a.ty with
        | TArray _ -> v
        | TBytes | TByteArray -> to_s v
        | (TList (TBytes | TByteArray) | TTupleOf (TBytes | TByteArray)) when m = "join" -> map_list to_s v
        | TInt when a != List.hd args && List.mem m [ "find"; "rfind"; "count" ] && a == List.nth args 1 -> to_s (xp F.PByteArrayOf [ xp F.PTuple [ v ] ])
        | TInt
        | TFloat
        | TBool
        | TStr
        | TNone
        | TList _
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
        | TLiteral _ | TMaybe _ -> v) args (List.map (spill ctx pre) (vs ())) in
    let args' = List.map (fun (a : expr) -> match a.ty with
        | TArray _ -> a
        | TBytes | TByteArray -> { a with ty = TStr }
        | TList (TBytes | TByteArray) | TTupleOf (TBytes | TByteArray) -> { a with ty = TList TStr }
        | TInt
        | TFloat
        | TBool
        | TStr
        | TNone
        | TList _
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
        | TLiteral _ | TMaybe _ -> a) args in
    let args' = match (m, args') with
      | ("find" | "rfind" | "count"), r :: k :: rest when k.ty = TInt -> r :: { k with ty = TStr } :: rest
      | _, _ -> args' in
    (* bytes' whitespace, case and letters are ASCII's: the same as a str's for ASCII text
       without \x1c to \x1f (a str's separators); other text is not modelled *)
    let classed = List.mem m [ "split_whitespace" ]
                  || (List.mem m [ "strip"; "lstrip"; "rstrip"; "split" ] && List.length args = 1) in
    if classed then begin
      let s0 = spill ctx pre (List.hd xs) in
      let ascii = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PCodec 0) [ s0; str "ascii"; str "ignore" ] ]; xp F.PLen [ s0 ] ] in
      let seps = List.map (fun c -> xp F.PContains [ str (String.make 1 (Char.chr c)); s0 ]) [ 0x1c; 0x1d; 0x1e; 0x1f ] in
      let bad = List.fold_left (fun acc c -> F.Or (acc, c)) (xp F.PNot [ ascii ]) seps in
      push pre (F.If (bad, [ F.ExprStmt (F.Neg (F.Bool true)) ], []))
    end;
    let r = runtime env ctx pre x b args' order (fun () -> xs) in
    let back r =
      let back = xp (F.PCodec 0) [ r; str "latin-1"; str "strict" ] in
      if recv_ty = TByteArray then xp F.PByteArrayOf [ back ] else back in
    (match m with
     | "replace" | "strip" | "lstrip" | "rstrip" | "join" -> back r
     | "split" | "split_whitespace" ->
       (* each part made bytes again *)
       let parts = fresh ctx and out = fresh ctx and it = fresh ctx and k = fresh ctx in
       push pre (F.Assign (parts, r));
       push pre (F.Assign (out, F.ListLit (F.TNone, [])));
       push pre (F.Assign (k, int 0));
       push pre (F.ListLoop (it, parts, k,
                             [ F.ExprStmt (xp F.PAppend [ F.Local out; back (F.Local it) ]) ]));
       F.Local out
     | _ -> r)
  (* (k, v) in d.items(): the entry of k looked up, its value compared *)
  | CMethod "contains" when (match[@warning "-4"] recv_ty with TDictView (VItems, kt, vt) -> user_eq kt || user_eq vt | _ -> false) -> (
    match[@warning "-4"] recv_ty, exprs env ctx pre (List.rev args) with
    | TDictView (_, kt, vt), [ p; d ] when not (user_eq vt) ->
      let p = spill ctx pre p in
      let d = spill ctx pre d in
      let part i = xp F.PGetItem [ p; int i ] in
      let absent = xp F.PTuple [ str "\000absent" ] in
      let found = Option.get (user_keyed env ctx pre kt ~is_set:false "get" d [ part 0; absent ]) in
      xp (F.PCmp F.Eq0) [ found; part 1 ]
    | _ -> outside "a pair in d.items(), its value with a user __eq__")
  | CMethod m -> (
    let xs = vs () in
    let str_op n = xp (F.PStrOp n) xs in
    let ukeyed = match (ukey recv_ty, xs) with
      | Some kt, c :: rest when List.mem m [ "get"; "get_or_none"; "setdefault"; "pop"; "add"; "discard"; "remove"; "contains"; "clear" ] ->
        let is_set = match recv_ty with TDict _ -> false | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true in
        let op, rest = match m, rest with
          | "get_or_none", _ -> ("get", rest @ [ F.None_ ])
          | "setdefault", [ _ ] -> ("setdefault", rest @ [ F.None_ ])
          | _, _ -> (m, rest) in
        (match user_keyed env ctx pre kt ~is_set op c rest with
         | Some r -> Some r
         | None -> outside "%s of values with a user __eq__" m)
      | _, _ -> None in
    match ukeyed with
    | Some r -> r
    | None ->
    if user_eq (match recv_ty with TDict (k, _) -> k | ((TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) as t) -> t) && List.mem m [ "index"; "count"; "remove"; "contains"; "pop"; "get"; "setdefault"; "discard"; "add" ]
       && not (m = "pop" && (match recv_ty with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false)) then
      outside "%s of values with a user __eq__" m;
    (match recv_ty with
     | TArray _ -> outside "the array method %s" m
     | TBytes | TByteArray ->
       if not (List.mem m [ "index"; "append"; "extend"; "pop"; "insert"; "remove"; "clear"; "reverse"; "copy"; "slice"; "set_slice"; "erase_slice";
                            "decode_utf8"; "decode_ascii"; "decode_latin1"; "decode_named"; "contains"; "hex"; "to_list" ]) then outside "the bytes method %s" m
     | TInt
     | TFloat
     | TBool
     | TStr
     | TNone
     | TList _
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
     | TLiteral _ | TMaybe _ -> ());
    match[@warning "-4"] (m, recv_ty, xs) with
    | "contains", (TBytes | TByteArray), [ b; x ] -> xp F.PContains [ x; b ]
    | "hex", (TBytes | TByteArray), [ b ] -> xp (F.PCodec 3) [ b ]
    | "decode_utf8", _, [ b ] -> xp (F.PCodec 1) [ b; str "utf-8"; str "strict" ]
    | "decode_ascii", _, [ b ] -> xp (F.PCodec 1) [ b; str "ascii"; str "strict" ]
    | "decode_latin1", _, [ b ] -> xp (F.PCodec 1) [ b; str "latin-1"; str "strict" ]
    | "decode_named", _, [ b; n; e ] -> xp (F.PCodec 1) [ b; n; e ]
    | "pop", TDict _, _ -> xp F.PDPop xs
    | "pop", _, _ -> xp F.PPop xs
    | "join", _, _ -> xp F.PJoin xs
    | "slice", _, [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ]
    | "slice", _, [ s; a; b; st ] -> xp F.PSlice [ s; a; b; st ]
    | "set_slice", _, [ s; a; b; v ] when !sort_watch ->
      let s = spill ctx pre s and a = spill ctx pre a and b = spill ctx pre b and v = spill ctx pre v in
      List.iter (push pre) (grow_note env s (Some v)); xp F.PSetSlice [ s; a; b; v ]
    | "set_slice", _, [ s; a; b; v ] -> xp F.PSetSlice [ s; a; b; v ]
    | "set_slice", _, [ s; a; b; st; v ] -> xp F.PSetSlice [ s; a; b; st; v ]
    | "erase_slice", _, [ s; a; b ] -> xp F.PDelSlice [ s; a; b; F.None_ ]
    | "erase_slice", _, [ s; a; b; st ] -> xp F.PDelSlice [ s; a; b; st ]
    | "index", _, [ c; v ] -> xp F.PIndexOf [ c; v ]
    | "find", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool false ]
    | "rfind", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool true ]
    | ("find" | "rfind" | "index" | "rindex"), TStr, s :: t :: range ->
      str_find ctx pre ~rev:(m = "rfind" || m = "rindex") ~must:(m = "index" || m = "rindex") s t range
    | "chars", TStr, [ s ] -> xp F.PListOf [ s ]
    | "to_list", (TBytes | TByteArray), [ b ] -> xp F.PListOf [ b ]   (* its byte values *)
    | "count", _, [ c; v ] -> xp F.PCount [ c; v ]
    | "count", TStr, s :: t :: (([ _ ] | [ _; _ ]) as range) ->
      (* s[start:end].count(t), but 0 where start is past the end (CPython's, even of "") *)
      let s = spill ctx pre s and t = spill ctx pre t in
      let a = spill ctx pre (List.hd range) in
      let b = match range with [ _; b ] -> b | _ -> F.None_ in
      let n = xp F.PLen [ s ] in
      let a' = F.IfExp (xp (F.PCmp F.Lt0) [ a; int 0 ], xp F.PMax [ xp F.PTuple [ xp (F.PBin F.Add) [ a; n ]; int 0 ] ], a) in
      F.IfExp (xp (F.PCmp F.Gt0) [ a'; n ], int 0, xp F.PCount [ xp F.PSlice [ s; a; b; F.None_ ]; t ])
    | "clear", _, _ -> xp F.PClear xs
    | "add", _, _ -> xp F.PAdd xs
    | "splitlines", _, ([ _ ] | [ _; _ ]) -> xp F.PSplitLines xs
    | ("split" | "split_whitespace"), _, [ s ] -> xp F.PSplit [ s; F.None_; int (-1) ]
    | "split_whitespace", TStr, [ s; n ] -> xp F.PSplit [ s; F.None_; n ]
    | "split_whitespace", TStr, [ s; n; F.Bool r ] -> xp (if r then F.PRSplit else F.PSplit) [ s; F.None_; n ]
    | "split", _, [ s; t ] -> xp F.PSplit [ s; t; int (-1) ]
    | "split", _, [ s; t; n ] -> xp F.PSplit [ s; t; n ]
    | "rsplit", _, [ s ] -> xp F.PRSplit [ s; F.None_; int (-1) ]
    | "rsplit", _, [ s; t ] -> xp F.PRSplit [ s; t; int (-1) ]
    | "rsplit", _, [ s; t; n ] -> xp F.PRSplit [ s; t; n ]
    | "copy", TTupleOf _, [ t ] -> xp F.PListOf [ t ]   (* list(t) of a tuple[T, ...] *)
    | "copy", TList _, [ l ] ->
      (* a tuple[T, ...] the type calls a list (args, a sequence view of one): list(t) *)
      let l = spill ctx pre l in
      F.IfExp (xp (F.PTypeIs 5) [ l ], xp F.PCopy [ l ], xp F.PListOf [ l ])
    | "copy", _, _ -> xp F.PCopy xs
    | "sort", _, [ l ] -> xp F.PSort [ l; F.Bool false ]
    | "sort", _, [ l; r ] -> xp F.PSort [ l; r ]
    | "sort_by", _, l :: key :: r ->
      (* CPython empties the list while the keys are computed: a key reading it sees it empty;
         what a key leaves in it means the list was changed (ValueError, the list sorted) *)
      let l = spill ctx pre l in
      let items = fresh ctx in
      push pre (F.Assign (items, xp F.PListOf [ l ]));
      push pre (F.ExprStmt (xp F.PClear [ l ]));
      let ks = fresh ctx in
      let restore = [ F.ExprStmt (xp F.PClear [ l ]); F.ExprStmt (xp F.PExtend [ l; F.Local items ]) ] in
      let grows = match[@warning "-4"] args with _ :: { e = Closure f | FuncRef f; _ } :: _ -> may_grow_lists f | _ -> true in
      if grows && not !sort_watch then outside "a sort key that may add to a list";
      (* the list watched while the keys are computed (an outer sort's after) *)
      let sg = sorting_global env and gg = grown_global env in
      let s0 = fresh ctx and g0 = fresh ctx in
      let watch = if grows then [ F.Assign (s0, F.Global sg); F.Assign (g0, F.Global gg); F.SetGlobal (sg, l); F.SetGlobal (gg, F.Bool false) ] else [] in
      let unwatch = if grows then [ F.SetGlobal (sg, F.Local s0); F.SetGlobal (gg, F.Local g0) ] else [] in
      let sub = ref [] in
      let kl, _ = keyed env ctx sub key (F.Local items) in
      let changed = fresh ctx in
      List.iter (push pre) watch;
      push pre (F.Try (stmts_of sub @ [ F.Assign (ks, kl) ],
                       [ ([ xb "BaseException" ], unwatch @ restore @ [ raise_ (F.X (F.XCurExc, [])) ]) ], [], []));
      push pre (F.Assign (changed, F.Or ((if grows then F.Global gg else F.Bool false), xp (F.PCmp F.NotEq) [ xp F.PLen [ l ]; int 0 ])));
      List.iter (push pre) unwatch;
      push pre (F.ExprStmt (xp F.PSort [ F.Local items; F.Local ks; (match r with [ r ] -> r | _ -> F.Bool false) ]));
      List.iter (push pre) restore;
      push pre (F.If (F.Local changed, [ raise_ (new_exc "ValueError" [ str "list modified during sort" ]) ], []));
      F.None_
    | "get", _, [ d; k; v ] -> xp F.PDGet [ d; k; v ]
    | "get_or_none", _, [ d; k ] -> xp F.PDGet [ d; k; F.None_ ]
    | ("strip" | "lstrip" | "rstrip"), _, s :: r ->
      let side = match m with "strip" -> 0 | "lstrip" -> 1 | _ -> 2 in
      xp F.PStrip [ s; (match r with [ c ] -> c | _ -> F.None_); int side ]
    | ("startswith" | "startswith_any"), _, [ s; t ] -> xp F.PStartsWith [ s; t ]
    | ("startswith" | "startswith_any" | "endswith" | "endswith_any"), _, s :: t :: (([ _ ] | [ _; _ ]) as range) ->
      (* s[start:end].startswith(t), but False where start is past the end (CPython's, even of "") *)
      let s = spill ctx pre s and t = spill ctx pre t in
      let a = spill ctx pre (List.hd range) in
      let b = match range with [ _; b ] -> b | _ -> F.None_ in
      let n = xp F.PLen [ s ] in
      let a' = F.IfExp (xp (F.PCmp F.Lt0) [ a; int 0 ], xp F.PMax [ xp F.PTuple [ xp (F.PBin F.Add) [ a; n ]; int 0 ] ], a) in
      let p = if m = "startswith" || m = "startswith_any" then F.PStartsWith else F.PEndsWith in
      F.IfExp (xp (F.PCmp F.Gt0) [ a'; n ], F.Bool false, xp p [ xp F.PSlice [ s; a; b; F.None_ ]; t ])
    | ("endswith" | "endswith_any"), _, [ s; t ] -> xp F.PEndsWith [ s; t ]
    | "insert", _, l :: rest when !sort_watch ->
      let l = spill ctx pre l in
      let rest = List.map (spill ctx pre) rest in
      List.iter (push pre) (grow_note env l None); xp F.PInsert (l :: rest)
    | "extend", _, [ l; a ] when !sort_watch ->
      let l = spill ctx pre l and a = spill ctx pre a in
      List.iter (push pre) (grow_note env l (Some a)); xp F.PExtend [ l; a ]
    | "insert", _, _ -> xp F.PInsert xs
    | "extend", _, _ -> xp F.PExtend xs
    | "remove", TSet _, _ -> xp F.PSRemove xs
    | "remove", _, _ -> xp F.PRemove xs
    | "discard", _, _ -> xp F.PDiscard xs
    | "update", _, _ -> xp F.PUpdate xs
    | "setdefault", _, _ -> xp F.PSetDefault xs
    | "reverse", _, _ -> xp F.PReverse xs
    | "append", _, [ l; x ] when !sort_watch ->
      let l = spill ctx pre l and x = spill ctx pre x in
      List.iter (push pre) (grow_note env l None); xp F.PAppend [ l; x ]
    | "append", _, _ -> xp F.PAppend xs
    | "contains", _, [ c; v ] -> xp F.PContains [ v; c ]
    (* d[k] = d.get(k, c) + x, one lookup (Opt's probe) *)
    | "add_or", TDict _, [ d; k; c; x ] ->
      let d = spill ctx pre d in
      let k = spill ctx pre k in
      let c = spill ctx pre c in
      let x = spill ctx pre x in
      push pre (F.ExprStmt (xp F.PSetItem [ d; k; arith Add (F.IfExp (xp F.PContains [ k; d ], xp F.PGetItem [ d; k ], c)) x ]));
      F.None_
    | ("keys_view" | "values_view" | "items_view"), _, [ d ] -> d   (* the view's value: its dict *)
    | "replace", _, [ s; a; b ] -> xp F.PReplace [ s; a; b; F.None_ ]
    | "replace", _, [ s; a; b; n ] -> xp F.PReplace [ s; a; b; n ]
    | "zfill", _, _ -> xp F.PZfill xs
    | "partition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool false ]
    | "rpartition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool true ]
    | ("ljust" | "rjust" | "center"), _, s :: w :: r ->
      let side = match m with "ljust" -> 0 | "rjust" -> 1 | _ -> 2 in
      xp (F.PJust side) [ s; w; (match r with [ f ] -> f | _ -> str " ") ]
    | "expandtabs", _, [ _ ] -> str_op 7
    | "expandtabs", TStr, [ s; n ] ->
      (* a C int: past its range CPython's OverflowError; a tab size past a million (the result's
         length, another OverflowError or memory) not modelled *)
      let n = spill ctx pre n in
      push pre (F.If (F.Or (xp (F.PCmp F.Gt0) [ n; F.Int (Z.of_string "2147483647") ], xp (F.PCmp F.Lt0) [ n; F.Int (Z.of_string "-2147483648") ]),
                      [ raise_ (new_exc "OverflowError" [ str "Python int too large to convert to C int" ]) ], []));
      push pre (F.If (xp (F.PCmp F.Gt0) [ n; int 1000000 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
      xp (F.PStrOp 7) [ s; F.X (F.XShow false, [ n ]) ]
    | n, TStr, _ -> (
      let n' = if String.length n > 2 && n.[String.length n - 1] = '_' then String.sub n 0 (String.length n - 1) else n in
      match List.assoc_opt n' Runtime.str_ops with
      | Some k when String.length n' > 2 && String.sub n' 0 2 = "is" -> truth (str_op k)
      | Some k -> str_op k
      | None -> outside "the str method %s" n)
    (* a dict view is a list of its elements underneath (taken where it is made) *)
    | "list", TDictView _, [ v ] -> xp F.PListOf [ v ]
    | "mapping", TDictView _, [ F.X (F.XPrim F.PListOf, [ F.X (F.XPrim F.PKeys, [ d ]) ]) ] -> d   (* the view's dict *)
    | "mapping", TDictView _, _ -> outside "a view's mapping"
    | n, (TInt | TFloat | TBool | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), _ -> outside "the runtime's method %s" n)
  | CForm -> outside "a built-in the lowering writes"

(* -- statements ----------------------------------------------------------------------- *)

(* Whether an __exit__ uses its exception type and traceback parameters only in `is None` tests. *)
and exit_args_only_tested (m : meth) =
  match m.msig.params with
  | [ t; _; tb ] ->
    let watched (v : var) = v.vid = t.pvar.vid || (v.vid = tb.pvar.vid && not !tb_watch) in
    let all = ref 0 and tested = ref 0 in
    let tvar (a : expr) = match[@warning "-4"] a.e with
      | Local v | NotNone ({ e = Local v; _ }, _) -> v.vid = t.pvar.vid | _ -> false in
    let type_fns = [ "snakehead::type_repr"; "snakehead::type_attr_name"; "snakehead::type_attr_module"; "snakehead::is_subtype" ] in
    List.iter (iter_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with
        | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _) when List.mem f type_fns ->
          List.iter (fun a -> if tvar a then incr tested) xs
        | Call (Builtin { info = { bcall = CFunc "snakehead::with_traceback"; _ }; _ }, [ _; a ], _) ->
          (match[@warning "-4"] a.e with
           | Local v | NotNone ({ e = Local v; _ }, _) when v.vid = tb.pvar.vid && not !tb_watch -> incr tested
           | _ -> ())
        | Local v when watched v -> incr all
        | IsNone ({ e = Local v; _ }, _) when watched v -> incr tested
        | Compare ((Is | IsNot), { e = Local v; _ }, { e = None_; _ }) when watched v -> incr tested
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
        | Bytes _ | BigInt _ -> ())) (block_exprs m.mbody);
    !all = !tested
  | _ -> false

and assign env ctx (v : var) (e : F.expr) : F.stmt =
  if v.vglobal <> None then F.SetGlobal (global env v, e)
  else if v.boxed then F.ExprStmt (xp F.PSetItem [ F.Local (local ctx v); int 0; e ])
  else F.Assign (local ctx v, e)

(* A local the loop statements can count with: the variable's own, or one copied into it. *)
and loop_var env ctx (v : var) =
  if v.vglobal = None && not v.boxed then (local ctx v, [])
  else let t = fresh ctx in (t, [ assign env ctx v (F.Local t) ])

and stmt env ctx (s : stmt) : F.stmt list =
  let r = stmt_ env ctx s in
  match ctx.frame, ctx.tb_last with
  | Some (name, file, lines), Some last when !tb_watch && r <> [] && not (has_yield s) ->
    let line = s.sloc.line in
    let src = if line >= 1 && line <= Array.length lines then String.trim lines.(line - 1) else "" in
    let x = fresh ctx in
    let add = [ F.SetField (F.Local x, 0, tb_slot, xp F.PTuple [ str name; str file; int line; str src; F.Field (F.Local x, 0, tb_slot) ]);
                F.Assign (last, F.Local x) ] in
    let caught = F.Assign (x, F.X (F.XCurExc, [])) in
    (match[@warning "-4"] s.s with
     | Raise (None, _) | Break | Continue | Pass | SuperInit -> r
     | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ ->
       (* its header's exception alone: what its body raised has this frame's entry already *)
       [ F.Try (r, [ ([ xb "BaseException" ], [ caught; F.If (xp F.PIs [ F.Local x; F.Local last ], [], add); raise_ (F.Local x) ]) ], [], []) ]
     | _ -> [ F.Try (r, [ ([ xb "BaseException" ], (caught :: add) @ [ raise_ (F.Local x) ]) ], [], []) ])
  | _ -> r

and stmt_ env ctx (s : stmt) : F.stmt list =
  let pre = ref [] in
  let fin st = stmts_of pre @ st in
  match[@warning "-4"] (safe_marked ctx s).s with
  | Pass when s.id = safe_id -> [ F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) ]
  | ForList (v, x, body) when is_gen x.ty -> stmt_ env ctx { s with s = ForIter (v, x, body) }   (* an iterator object *)
  | Assign (v, ({ e = Widen ({ ty = TFixed U64; _ } as y); _ } as x)) when x.ty = TInt ->
    (* a u64 stored as an int (int(x), widen_u64): one above 2**63 - 1 does not fit *)
    let e = expr env ctx pre { x with e = Widen { x with e = Widen y } } in
    fin [ assign env ctx v e ]
  | Assign (v, x) when Hashtbl.find_opt owned_gens v.vid = Some true && Hashtbl.mem visible_gens v.vid ->
    (* the generator it held, if still suspended, closed as the store drops it (CPython's) *)
    let e = expr env ctx pre x in
    let old = fresh ctx in
    (* (not assigned yet: nothing held) *)
    fin [ F.Try ([ F.Assign (old, read_var env ctx v) ], [ ([ xb "UnboundLocalError" ], [ F.Assign (old, F.None_) ]) ], [], []); assign env ctx v e;
          F.If (F.And (xp (F.PTypeIs 5) [ F.Local old ], xp (F.PCmp F.Gt0) [ xp F.PGetItem [ F.Local old; int 1 ]; int 0 ]),
                [ F.Try (gen_close ctx (F.Local old), [ ([ xb "BaseException" ], []) ], [], []) ], []) ]
  | Assign (v, x) -> let e = expr env ctx pre x in fin [ assign env ctx v e ]
  | AugLocal (v, op, x) ->
    let cur = read_var env ctx v in
    (* the target read first, as CPython reads it (the value may rebind a global or a cell) *)
    let cur = if v.vglobal <> None || v.boxed then spill ctx pre cur else cur in
    let e = expr env ctx pre x in
    (match[@warning "-4"] v.vty with
     | TEnum en when is_flag en -> fin [ assign env ctx v (flag_arith env ctx pre en op cur e) ]
     | TFixed F32 -> outside "the type f32"
     | TFixed _ -> fin [ assign env ctx v (fixed_arith ctx pre v.vty op cur e) ]
     | TInt
     | TFloat
     | TBool
     | TStr
     | TBytes
     | TByteArray
     | TArray _
     | TNone
     | TList _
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
     | TFunc _
     | TVar _
     | TUnion _
     | TAny
     | TType _
     | TLiteral _ | TMaybe _ ->
       let cur = if pure cur then cur else spill ctx pre cur in
       match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx v.vty op cur e with
       | Some st -> fin (st @ (if v.vglobal <> None || v.boxed then [ assign env ctx v cur ] else []))   (* stored back *)
       | None -> fin [ assign env ctx v (arith op cur e) ])
  | SetField (o, c, f, x) ->
    let v = expr env ctx pre x in
    let v = spill ctx pre v in
    let o = spill ctx pre (expr env ctx pre o) in
    fin (store_field env ctx c o f v)
  | AugField (o, c, f, op, x) ->
    let o = spill ctx pre (expr env ctx pre o) in
    let cur = if (canon c).ckind = CKProtocol then protocol_field env ctx pre o f else if may_be_unset c f then checked_field env ctx pre o c f else F.Field (o, cls_index env c, field_index c f) in
    let cur = spill ctx pre cur in   (* read before the value, as CPython reads it *)
    let e = expr env ctx pre x in
    (match f.fty with
    | TEnum en when is_flag en ->
      let t = fresh ctx in
      fin (F.Assign (t, flag_arith env ctx pre en op cur e) :: store_field env ctx c o f (F.Local t))
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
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
    | TLiteral _ | TMaybe _ ->
    match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx f.fty op cur e with
     | Some st -> fin (st @ store_field env ctx c o f cur)   (* the object updated, stored back *)
     | None ->
       let t = fresh ctx in
       fin (F.Assign (t, fixed_arith ctx pre f.fty op cur e) :: store_field env ctx c o f (F.Local t)))
  | SetIndex (l, i, x) -> (
    match exprs env ctx pre [ x; l; i ] with
    | [ v; l; i ] ->
      let v = if pure l && pure i then v else spill ctx pre v in
      fin [ F.ExprStmt (xp F.PSetItem [ l; i; v ]) ]
    | _ -> assert false)
  | AugIndex (l0, i, op, x) ->
    let elt = match l0.ty with TList t -> t | TDict (_, t) -> t | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> TNone in
    let l = spill ctx pre (expr env ctx pre l0) in
    let i = spill ctx pre (expr env ctx pre i) in
    (* a dict whose keys have a user __eq__: looked up for the read and again for the store *)
    let keyed = match l0.ty with TDict (kt, _) when user_eq kt -> Some kt | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> None in
    let store v = match keyed with
      | Some kt -> let sub = ref [] in ignore (user_keyed env ctx sub kt ~is_set:false "setitem" l [ i; v ]); List.rev !sub
      | None -> [ F.ExprStmt (xp F.PSetItem [ l; i; v ]) ] in
    let cur = spill ctx pre (match keyed with
        | Some kt -> Option.get (user_keyed env ctx pre kt ~is_set:false "getitem" l [ i ])
        | None -> xp F.PGetItem [ l; i ]) in   (* read before the value, as CPython reads it *)
    let e = expr env ctx pre x in
    (match[@warning "-4"] elt with
     | TEnum en when is_flag en -> fin (store (flag_arith env ctx pre en op cur e))
     | TList _ | TSet _ | TDict _ | TByteArray -> (
       let c = spill ctx pre cur in
       match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx elt op c e with
       | Some st -> fin (st @ store c)   (* stored back *)
       | None -> fin (store (arith op c e)))
     | TFixed F32 -> outside "the type f32"
     | TInt
     | TFloat
     | TBool
     | TStr
     | TBytes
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
     | TDictView _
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
     | TLiteral _ | TMaybe _ -> fin (store (fixed_arith ctx pre elt op cur e)))
  | Unpack (vs, x) ->
    let t = spill ctx pre (expr env ctx pre x) in
    let n = List.length vs in
    let check = match x.ty with
      | TTuple _ -> []
      | TInt
      | TFloat
      | TBool
      | TStr
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TList _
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
      | TLiteral _ | TMaybe _ ->
        let len = xp F.PLen [ t ] in
        [ F.If (xp (F.PCmp F.Gt0) [ len; int n ], [ raise_ (new_exc "ValueError" [ str (Printf.sprintf "too many values to unpack (expected %d)" n) ]) ], []);
          F.If (xp (F.PCmp F.Lt0) [ len; int n ],
                [ raise_ (new_exc "ValueError" [ F.Format [ str (Printf.sprintf "not enough values to unpack (expected %d, got " n); F.X (F.XShow false, [ len ]); str ")" ] ]) ], []) ] in
    fin (check @ List.mapi (fun k v -> assign env ctx v (xp F.PGetItem [ t; int k ])) vs)
  | ExprStmt x -> let e = expr env ctx pre x in fin (if e = F.None_ then [] else [ F.ExprStmt e ])
  | If (c, a, b) -> let c = cond env ctx pre c in fin [ F.If (c, block env ctx a, block env ctx b) ]
  | While (c, b) ->
    let sub = ref [] in
    let c' = cond env ctx sub c in
    if !sub = [] then [ F.While (c', block env ctx b) ]
    else [ F.While (F.Bool true, stmts_of sub @ [ F.If (c', [], [ F.Break ]) ] @ block env ctx b) ]
  | ForRange (v, a0, b, step, ({ id; _ } :: body)) when id = block_safe_id ->
    (* strip-mined (replayed): the safe point once per block of poll_block_steps steps *)
    let a = expr env ctx pre a0 in
    let a = spill ctx pre a in
    let b = spill ctx pre (expr env ctx pre b) in
    let i, copy = loop_var env ctx v in
    let zs = range_step a0 step in
    let first = xp (F.PCmp F.Eq0) [ xp (F.PBin F.Mod) [ xp (F.PBin F.Sub) [ F.Local i; a ]; F.Int (Z.mul zs (Z.of_int64 Semantic.Effects.short_range_steps)) ]; int 0 ] in
    fin [ F.ForRange (i, a, b, zs, F.If (first, [ F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) ], []) :: copy @ block env ctx body) ]
  | ForRange (v, a0, b, step, body) ->
    let a = expr env ctx pre a0 in
    let a = spill ctx pre a in
    let b = spill ctx pre (expr env ctx pre b) in
    let i, copy = loop_var env ctx v in
    fin [ F.ForRange (i, a, b, range_step a0 step, copy @ block env ctx body) ]
  | ForList (v, x, body) when sized_source x <> None && is_dict_source x ->
    let d, kind, _ = Option.get (sized_source x) in
    let d = hold ctx pre (expr env ctx pre d) in
    let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx in
    List.iter (push pre) (dict_iter_init d ~back:false ~pos ~left ~used0 ~ver0);
    fin [ F.While (F.Bool true,
                   dict_iter_step ctx d ~back:false ~pos ~left ~used0 ~ver0 ~key ~stop:[ F.Break ]
                   @ [ assign env ctx v (sized_elem kind d (F.Local key)) ]
                   @ block env ctx body) ]
  | ForList (v, x, body) when sized_source x <> None ->
    let d, kind, msg = Option.get (sized_source x) in
    let d = hold ctx pre (expr env ctx pre d) in
    let n0 = fresh ctx and tmp = fresh ctx and k = fresh ctx in
    push pre (F.Assign (n0, xp F.PLen [ d ]));
    push pre (F.Assign (tmp, sized_keys d));
    push pre (F.Assign (k, int 0));
    fin [ F.While (F.Bool true,
                   sized_step d (F.Local tmp) (F.Local n0) (str msg)
                   @ [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local tmp ] ], [], [ F.Break ]);
                     assign env ctx v (sized_elem kind d (xp F.PGetItem [ F.Local tmp; F.Local k ]));
                     F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ]
                   @ block env ctx body) ]
  | ForList (v, x, body) ->
    fields_ok := x :: !fields_ok;
    rf_ok := x :: !rf_ok;
    let e = expr env ctx pre x in
    let lst = match (x.ty, x.e) with
      | TList _, Local v when not (List.mem v.vid ctx.varargs) && (match v.vty with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> e
      | TList _, (ListLit _ | Comp _) -> e
      | TList _, _ ->
        (* a list as it is (changes during the loop are seen); a tuple the type calls a list (args) *)
        let v = spill ctx pre e in
        F.IfExp (xp (F.PTypeIs 5) [ v ], v, xp F.PListOf [ v ])
      | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> xp F.PListOf [ e ] in
    let tmp = fresh ctx and k = fresh ctx in
    let i, copy = loop_var env ctx v in
    fin [ F.Assign (tmp, lst); F.Assign (k, int 0); F.ListLoop (i, tmp, k, copy @ block env ctx body) ]
  | ForIter (v, x, body) ->
    let t = hold ctx pre (expr env ctx pre x) in
    let t = match t with F.Local _ -> t | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> let i = fresh ctx in push pre (F.Assign (i, t)); F.Local i in
    let r = fresh ctx in
    let lp = F.While (F.Bool true,
                      [ F.Assign (r, resume t F.None_);
                        F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ F.Break ]);
                        assign env ctx v (xp F.PGetItem [ F.Local r; int 1 ]) ]
                      @ block env ctx body) in
    (* a generator made for the loop alone: CPython closes it as the loop is left (break,
       return, an exception), when nothing holds it any more; one inside an iterator made for
       the loop (map, zip, enumerate) too, as that is dropped (its sources the last first) *)
    (* what that close raises is reported as ignored (stderr) and dropped *)
    (match loop_closers x t with
     | [] -> fin [ lp ]
     | gs -> fin [ F.Try ([ lp ], [], [], List.map (fun g -> F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], [])) gs) ])
  | Return x -> (
    match x with
    | None -> [ F.Return None ]
    | Some x -> let e = expr env ctx pre x in fin [ F.Return (Some e) ])
  | Break -> [ F.Break ]
  | Continue -> [ F.Continue ]
  | Pass -> []
  | Raise (Some x, _) ->
    let e = expr env ctx pre x in
    if !track_context then
      let e = spill ctx pre e in
      fin (note_context env ctx ~over:true e @ [ raise_ e ])
    else fin [ raise_ e ]
  | Raise (None, Some v) -> [ raise_ (read_var env ctx v) ]
  | Raise (None, None) -> (
    match ctx.handlers with
    | h :: _ -> [ raise_ (F.Local h) ]
    | [] when !track_context ->
      (* the innermost exception being handled, from a function a handler called *)
      let st = F.Global (handling_global env) in
      let top = fresh ctx in
      [ F.Assign (top, F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ st ]; int 0 ], xp F.PGetItem [ st; int (-1) ], F.None_));
        F.If (xp F.PIs [ F.Local top; F.None_ ], [ raise_ (new_exc "RuntimeError" [ str "No active exception to reraise" ]) ],
              [ raise_ (F.Local top) ]) ]
    | [] -> [ raise_ (F.X (F.XCurExc, [])) ])
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let hid = fresh ctx in
      let saved = ctx.handlers in
      ctx.handlers <- hid :: saved;
      let bind = match h.hvar with Some v -> [ assign env ctx v (F.Local hid) ] | None -> [] in
      let body = block env ctx h.hbody in
      ctx.handlers <- saved;
      let body = if !track_context then note_context env ctx ~over:false (F.Local hid) @ handling env ctx (F.Local hid) (bind @ body) else bind @ body in
      (List.map (exc_of_cls env) h.hclasses, F.Assign (hid, F.X (F.XCurExc, [])) :: body) in
    if !track_context && f <> [] then
      (* a finally run for an exception: that exception is being handled meanwhile *)
      let hit = fresh ctx and x = fresh ctx in
      let fb = block env ctx f in
      (* run for an exception, a bare raise in the finally raises that one *)
      let saved = ctx.handlers in
      ctx.handlers <- x :: saved;
      let fx = block env ctx f in
      ctx.handlers <- saved;
      [ F.Assign (hit, F.Bool false);
        F.Try ([ F.Try (block env ctx b, List.map handler hs, block env ctx o, []) ],
               [ ([ xb "BaseException" ],
                  [ F.Assign (hit, F.Bool true); F.Assign (x, F.X (F.XCurExc, [])) ]
                  @ handling env ctx (F.Local x) fx @ [ raise_ (F.Local x) ]) ],
               [], [ F.If (F.Local hit, [], fb) ]) ]
    else [ F.Try (block env ctx b, List.map handler hs, block env ctx o, block env ctx f) ]
  | With (m, var, enter, exit, body) ->
    (* PEP 343: __exit__ gets the exception as its type too, and a stand-in traceback: an
       __exit__ that does more with them than test for None is outside the translation *)
    if not (exit_args_only_tested exit) then outside "an __exit__ that reads its exception type or traceback";
    let mgr = hold ctx pre (expr env ctx pre m) in
    ignore enter;
    let value = F.X (F.XInvoke (mname env "__enter__"), [ mgr ]) in
    let hit = fresh ctx and e = fresh ctx and r = fresh ctx in
    let bind = match var with Some v -> [ assign env ctx v value ] | None -> [ F.ExprStmt value ] in
    let call_exit args = F.X (F.XInvoke (mname env "__exit__"), mgr :: args) in
    fin (bind @ [ F.Assign (hit, F.Bool false);
                  F.Try (block env ctx body,
                         [ ([ xb "BaseException" ],
                            [ F.Assign (hit, F.Bool true); F.Assign (e, F.X (F.XCurExc, [])) ]
                            @ (let ex = [ (let sub = ref [] in let k = exc_class_text env ctx sub (F.Local e) in
                               F.If (F.Bool true, stmts_of sub @ [ F.Assign (r, call_exit [ k; F.Local e; tb_value (F.Local e) ]) ], []));
                                          F.If (xp F.PTruth [ F.Local r ], [], [ raise_ (F.Local e) ]) ] in
                               (* __exit__ runs with the body's exception being handled *)
                               if !track_context then handling env ctx (F.Local e) ex else ex)) ],
                         [], [ F.If (F.Local hit, [], [ F.ExprStmt (call_exit [ F.None_; F.None_; F.None_ ]) ]) ]) ])
  | Yield _ | YieldFrom _ -> outside "a generator"
  | Await _ -> outside "await"
  | SuperInit -> []
  | BaseInit (m, xs, order) ->
    let self = match ctx.self with Some i -> F.Local i | None -> outside "super().__init__ outside a method" in
    let f = init_fn env (canon m.mcls) in
    let call = ordered env ctx pre (fun xs -> F.Call (F.Func f, self :: xs)) xs order None in
    fin [ F.ExprStmt call ]

and fresh_gen_meth (m : meth) = fresh_gen_body m.mbody

(* The generators a loop over [x] (its iterator [v]) closes as it is left: one made for the loop
   alone, or inside an iterator made for it (map, zip, enumerate), its sources the last first *)
and loop_closers (x : expr) (v : F.expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) when f.generator <> None || body_yields f.body -> [ v ]
  | Call ((Method m | GenericMethod (m, _)), _, _) when List.for_all fresh_gen_meth (m :: m.moverrides) -> [ v ]
  | Call (Super m, _, _) when fresh_gen_meth m -> [ v ]
  | CallValue ({ e = Local f; _ }, _, _) when (match Hashtbl.find_opt gen_locals f.vid with Some (Some _) -> true | _ -> false) -> [ v ]
  | Call (Builtin { bk = IterOp (("map" | "zip" | "enumerate" | "filter" | "filter_true") as k); _ }, args, _) ->
    let srcs = match k with "map" | "filter" -> List.tl args | "enumerate" -> [ List.hd args ] | _ -> args in
    List.concat (List.rev (List.mapi (fun i a -> loop_closers a (xp F.PGetItem [ v; int (4 + i) ])) srcs))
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
  | Bytes _ | BigInt _ -> []

and block env ctx (ss : stmt list) : F.stmt list = List.concat_map (stmt env ctx) ss

(* A loop over a dict, a set or a dict's view: the container (CPython's RuntimeError where its
   size changes during the loop), the items from it, the error's message. *)
and sized_source (x : expr) =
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

(* A loop over a dict or a set, CPython's iterator: the keys as they were at the start; at each
   step RuntimeError when the size changed; the same size with other keys (CPython then follows
   its table's free slots) is not modelled; a value read as the dict holds it then *)
and sized_keys (d : F.expr) = xp F.PListOf [ d ]
and sized_step (d : F.expr) (keys0 : F.expr) (n0 : F.expr) (msg : F.expr) =
  [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ d ]; n0 ], [ raise_ (new_exc "RuntimeError" [ msg ]) ], []);
    F.If (xp (F.PCmp F.NotEq) [ sized_keys d; keys0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []) ]
(* A dict's iterator, as the runtime's and CPython's walk its entries (forward, or [back] from
   the last): [left] counts the keys still to come (-1: ended by "keys changed"; -2: ended by
   the reverse one's size check, after which CPython raises again where the runtime stops: not
   modelled), [pos] the entry next looked at. A step leaves the key in [key], or runs [stop].
   Where the table may differ from CPython's (dodd) and the keys changed meanwhile, CPython may
   have compacted the entries elsewhere: not modelled. *)
and dict_iter_init (d : F.expr) ~back ~pos ~left ~used0 ~ver0 =
  [ F.Assign (used0, xp F.PLen [ d ]); F.Assign (left, F.Local used0);
    F.Assign (pos, if back then xp (F.PBin F.Sub) [ xp F.PGetItem [ xp F.PDictMeta [ d ]; int 0 ]; int 1 ] else int 0);
    F.Assign (ver0, xp F.PGetItem [ xp F.PDictMeta [ d ]; int 1 ]) ]
and dict_iter_step ctx (d : F.expr) ~back ~pos ~left ~used0 ~ver0 ~key ~(stop : F.stmt list) =
  let meta = fresh ctx and ent = fresh ctx in
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  [ F.If (xp (F.PCmp F.Eq0) [ F.Local left; int (-2) ], [ stuck ], []);
    F.If (xp (F.PCmp F.Lt0) [ F.Local left; int 0 ], stop, []);
    F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ d ]; F.Local used0 ],
          (if back then [ F.Assign (left, int (-2)) ] else [])
          @ [ raise_ (new_exc "RuntimeError" [ str "dictionary changed size during iteration" ]) ], []);
    F.Assign (meta, xp F.PDictMeta [ d ]);
    F.If (F.And (xp F.PGetItem [ F.Local meta; int 2 ], xp (F.PCmp F.NotEq) [ xp F.PGetItem [ F.Local meta; int 1 ]; F.Local ver0 ]),
          [ stuck ], []);
    F.Assign (ent, xp F.PDictEntry [ d; F.Local pos; F.Bool back ]);
    F.If (xp F.PIs [ F.Local ent; F.None_ ], stop, []) ]
  @ (if back then [] else
       [ F.If (xp (F.PCmp F.Eq0) [ F.Local left; int 0 ],
               [ F.Assign (left, int (-1));
                 raise_ (new_exc "RuntimeError" [ str "dictionary keys changed during iteration" ]) ], []) ])
  @ [ F.Assign (pos, xp (F.PBin (if back then F.Sub else F.Add)) [ xp F.PGetItem [ F.Local ent; int 0 ]; int 1 ]);
      F.Assign (left, xp (F.PBin F.Sub) [ F.Local left; int 1 ]);
      F.Assign (key, xp F.PGetItem [ F.Local ent; int 1 ]) ]
and is_dict_source (x : expr) =
  match[@warning "-4"] x.ty, x.e with
  | (TDict _ | TDictView _), _ -> true
  | TList _, Call (Builtin { bk = DictView _; _ }, [ { ty = TDict _; _ } ], _) -> true
  | _ -> false
and sized_elem (kind : int) (d : F.expr) (key : F.expr) =
  match kind with
  | 0 -> key
  | 1 -> xp F.PGetItem [ d; key ]
  | _ -> xp F.PTuple [ key; xp F.PGetItem [ d; key ] ]

(* A generator's whole list from a value of one (drained): list(g), sorted(g), ... *)
and drain ctx pre (g : F.expr) =
  let g = spill ctx pre g in
  let l = fresh ctx and r = fresh ctx in
  push pre (F.Assign (l, F.ListLit (F.TNone, [])));
  push pre (F.While (F.Bool true,
                     [ F.Assign (r, resume g F.None_);
                       F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ F.Break ]);
                       F.ExprStmt (xp F.PAppend [ F.Local l; xp F.PGetItem [ F.Local r; int 1 ] ]) ]));
  F.Local l

(* The body of a generator's resume function: the generator in local 0, the value sent in
   local 1, the generator function's own locals from 2 on ([ctx] has them up to [np]: self,
   captures, parameters); [wrap] makes the boxed locals' cells, on the first resumption. The
   body is cut into blocks at each yield and each loop or if around one; a dispatch loop runs
   the block the state names. A yield inside a try or a with is outside the translation (close()
   and throw() at such a yield would run handlers). *)
and gen_body env ctx ~np ~(wrap : F.stmt list) (body : stmt list) : F.stmt list =
  ctx.in_gen <- true;
  let g = F.Local 0 and mode = F.Local 1 and value = F.Local 2 in
  let pc = fresh ctx and susp = fresh ctx in
  (* __context__: the generator's frame has its own exceptions being handled (gh, innermost
     last), on top of the caller's while it runs (from base on), taken off as it suspends; the
     number of them is known at each point (hdepth: the handlers and finallys that yield
     around it) *)
  let tc = !track_context in
  let gh = if tc then fresh ctx else 0 and base = if tc then fresh ctx else 0 in
  let hdepth = ref 0 in
  let hst = F.Global (handling_global env) in
  let trunc d = if not tc then [] else
      [ F.ExprStmt (xp F.PDelSlice [ F.Local gh; int d; F.None_; F.None_ ]);
        F.ExprStmt (xp F.PDelSlice [ hst; xp (F.PBin F.Add) [ F.Local base; int d ]; F.None_; F.None_ ]) ] in
  let hpush x = if not tc then [] else [ F.ExprStmt (xp F.PAppend [ F.Local gh; x ]); F.ExprStmt (xp F.PAppend [ hst; x ]) ] in
  let hpop () = if not tc then [] else [ F.ExprStmt (xp F.PPop [ F.Local gh ]); F.ExprStmt (xp F.PPop [ hst ]) ] in
  (* what throw() raises in the frame gets the frame's own innermost one as its context *)
  let chain x =
    if not tc then [] else
      let t = fresh ctx in
      [ F.If (xp (F.PCmp F.Gt0) [ xp F.PLen [ F.Local gh ]; int 0 ],
              [ F.Assign (t, xp F.PGetItem [ F.Local gh; int (-1) ]);
                F.If (xp F.PIs [ F.Local t; x ], [], [ F.ExprStmt (xp F.PSetItem [ F.Global (contexts_global env); x; F.Local t ]) ]) ], []) ] in
  (* blocks, each in a region: the trys (by number) around it, innermost first *)
  let blocks : (int, F.stmt list * int list) Hashtbl.t = Hashtbl.create 8 in
  let trys : (int, int list * ((F.exc list * F.stmt list) list) * F.stmt list) Hashtbl.t = Hashtbl.create 4 in
  let region = ref [] and ntry = ref 0 in
  let cur = ref (List.rev wrap) and cur_id = ref 0 and cur_region = ref [] and next = ref 0 in
  let loops = ref [] and loop_depths = ref [] in
  let emit ss = cur := List.rev_append ss !cur in
  let label () = incr next; !next in
  (* tracebacks: the line the frame runs, set by each statement that yields (the others add
     their entries as a function's do, Interp.stmt) and at each block it starts with *)
  let lines = ref [] and lstack = ref [] in
  let set_line l = match ctx.tb_line with
    | Some v when !tb_watch -> if not (List.mem l !lines) then lines := l :: !lines; [ F.Assign (v, int l) ]
    | _ -> [] in
  (* the frame's entry, at the line it runs, added to [x] unless it has it already *)
  let tb_add_dyn (x : F.expr) = match ctx.frame, ctx.tb_line, ctx.tb_last with
    | Some (name, file, src), Some v, Some last when !tb_watch ->
      let text l = if l >= 1 && l <= Array.length src then String.trim src.(l - 1) else "" in
      let srcx = List.fold_left (fun rest l -> F.IfExp (xp (F.PCmp F.Eq0) [ F.Local v; int l ], str (text l), rest)) (str "") !lines in
      [ F.If (xp F.PIs [ x; F.Local last ], [],
              [ F.SetField (x, 0, tb_slot, xp F.PTuple [ str name; str file; F.Local v; srcx; F.Field (x, 0, tb_slot) ]); F.Assign (last, x) ]) ]
    | _ -> [] in
  let jump l = [ F.Assign (pc, int l); F.Continue ] in
  let start l =
    Hashtbl.replace blocks !cur_id (List.rev !cur, !cur_region);
    cur_id := l; cur := []; cur_region := !region;
    (match !lstack with t :: _ when l >= 0 -> emit (set_line t) | _ -> ()) in
  let finish e = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]);
                   F.Return (Some (xp F.PTuple [ F.Bool false; (match e with Some e -> e | None -> F.None_) ])) ] in
  (* leaving the handlers that yield inside the loop: they are done *)
  let to_loop () = match !loop_depths with d :: _ when d < !hdepth -> trunc d | _ -> [] in
  let rec remap depth (st : F.stmt) : F.stmt list =
    let m d = List.concat_map (remap d) in
    match st with
    | F.Break when depth = 0 -> (match !loops with (x, _) :: _ -> to_loop () @ jump x | [] -> [ st ])
    | F.Continue when depth = 0 -> (match !loops with (_, c) :: _ -> to_loop () @ jump c | [] -> [ st ])
    | F.Return e -> finish e
    | F.If (c, a, b) -> [ F.If (c, m depth a, m depth b) ]
    | F.While (c, b) -> [ F.While (c, m (depth + 1) b) ]
    | F.ForRange (i, a, b, st', body) -> [ F.ForRange (i, a, b, st', m (depth + 1) body) ]
    | F.ListLoop (x, t, k, body) -> [ F.ListLoop (x, t, k, m (depth + 1) body) ]
    | F.Try (b, hs, o, f) -> [ F.Try (m depth b, List.map (fun (c, h) -> (c, m depth h)) hs, m depth o, m depth f) ]
    | F.Assign _
    | F.SetField _
    | F.ExprStmt _
    | F.SetIndex _
    | F.SetGlobal _
    | F.Print _
    | F.Raise _
    | F.Break
    | F.Continue
    | F.Pass -> [ st ] in
  (* suspending: the locals saved, the state the resumption point's; resumed by throw(), the
     exception raised there *)
  let suspend (v : F.expr) =
    let l = label () in
    let v = if pure v then v else (let t = fresh ctx in emit [ F.Assign (t, v) ]; F.Local t) in
    emit [ gen_store_mark; F.ExprStmt (xp F.PSetItem [ g; int 1; int l ]); F.Assign (susp, F.Bool true);
           F.Return (Some (xp F.PTuple [ F.Bool true; v ])) ];
    start l;
    l in
  let raise_thrown () = emit [ F.If (xp (F.PCmp F.Eq0) [ mode; int 1 ], chain value @ [ raise_ value ], []) ] in
  let rec comp (st : stmt) =
    let st = safe_marked ctx st in
    if not (has_yield st) then emit (List.concat_map (remap 0) (stmt env ctx st))
    else begin
      lstack := st.sloc.line :: !lstack;
      emit (set_line st.sloc.line);
      comp_y st;
      lstack := List.tl !lstack
    end
  and comp_y (st : stmt) =
      let pre = ref [] in
      match st.s with
      | ForList (v, x, body) when is_gen x.ty -> comp_y { st with s = ForIter (v, x, body) }
      | Yield (e, var) ->
        let v = expr env ctx pre e in
        emit (stmts_of pre);
        ignore (suspend v);
        raise_thrown ();
        (match var with Some x -> emit [ assign env ctx x value ] | None -> ())
      | YieldFrom (e, var) when is_gen e.ty ->
        (* what is sent or thrown goes on to the generator delegated to *)
        let t = fresh ctx and sm = fresh ctx and sv = fresh ctx and r = fresh ctx in
        let v = expr env ctx pre e in
        emit (stmts_of pre @ [ F.Assign (t, v); F.Assign (sm, int 0); F.Assign (sv, F.None_) ]);
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        let step = F.Assign (r, resume_mode (F.Local t) (F.Local sm) (F.Local sv)) in
        let step = if not tc then step else
            (* thrown on, and raised by the generator delegated to: raised in this frame too *)
            let ex = fresh ctx in
            F.Try ([ step ], [ ([ xb "BaseException" ], F.Assign (ex, F.X (F.XCurExc, [])) ::
                                                        [ F.If (xp (F.PCmp F.Eq0) [ F.Local sm; int 1 ], chain (F.Local ex), []);
                                                          raise_ (F.Local ex) ]) ], [], []) in
        emit [ step;
               F.If (xp F.PGetItem [ F.Local r; int 0 ], [],
                     (match var with Some x -> [ assign env ctx x (xp F.PGetItem [ F.Local r; int 1 ]) ] | None -> []) @ jump lx) ];
        ignore (suspend (xp F.PGetItem [ F.Local r; int 1 ]));
        emit (F.Assign (sm, mode) :: F.Assign (sv, value) :: jump lh);
        start lx
      | YieldFrom (e, var) ->
        let t = fresh ctx and k = fresh ctx in
        let v = expr env ctx pre e in
        emit (stmts_of pre @ [ F.Assign (t, xp F.PListOf [ v ]); F.Assign (k, int 0) ]);
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        emit [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local t ] ], [], jump lx) ];
        let it = fresh ctx in
        emit [ F.Assign (it, xp F.PGetItem [ F.Local t; F.Local k ]); F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ];
        ignore (suspend (F.Local it));
        raise_thrown ();
        emit (jump lh);
        start lx;
        (match var with Some x -> emit [ assign env ctx x F.None_ ] | None -> ())
      | If (c, a, b) ->
        let c = cond env ctx pre c in
        let la = label () and lb = label () and lj = label () in
        emit (stmts_of pre @ [ F.If (c, jump la, jump lb) ]);
        start la; List.iter comp a; emit (jump lj);
        start lb; List.iter comp b; emit (jump lj);
        start lj
      | While (c, b) ->
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        let c = cond env ctx pre c in
        emit (stmts_of pre @ [ F.If (c, [], jump lx) ]);
        loop lx lh b;
        emit (jump lh);
        start lx
      | ForRange (v, a0, b, step, body) ->
        let zstep = range_step a0 step in
        let a = expr env ctx pre a0 in
        let c = fresh ctx and e = fresh ctx in
        emit (stmts_of pre);
        emit [ F.Assign (c, a) ];
        let pre2 = ref [] in
        let bv = expr env ctx pre2 b in
        emit (stmts_of pre2 @ [ F.Assign (e, bv) ]);
        let lh = label () and li = label () and lx = label () in
        emit (jump lh);
        start lh;
        let test = if Z.sign zstep > 0 then xp (F.PCmp F.Lt0) [ F.Local c; F.Local e ] else xp (F.PCmp F.Gt0) [ F.Local c; F.Local e ] in
        emit [ F.If (test, [], jump lx); assign env ctx v (F.Local c) ];
        loop lx li body;
        emit (jump li);
        start li;
        emit (F.Assign (c, xp (F.PBin F.Add) [ F.Local c; F.Int zstep ]) :: jump lh);
        start lx
      | ForList (v, x, body) ->
        fields_ok := x :: !fields_ok;
        rf_ok := x :: !rf_ok;
        let sized = sized_source x in
        if sized <> None && is_dict_source x then begin
          let d, kind, _ = Option.get sized in
          let dv = fresh ctx in
          let de = expr env ctx pre d in
          let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx in
          emit (stmts_of pre @ (F.Assign (dv, de) :: dict_iter_init (F.Local dv) ~back:false ~pos ~left ~used0 ~ver0));
          let lh = label () and lx = label () in
          emit (jump lh);
          start lh;
          emit (dict_iter_step ctx (F.Local dv) ~back:false ~pos ~left ~used0 ~ver0 ~key ~stop:(jump lx));
          emit [ assign env ctx v (sized_elem kind (F.Local dv) (F.Local key)) ];
          loop lx lh body;
          emit (jump lh);
          start lx
        end else
        let tmp = fresh ctx and k = fresh ctx and n0 = fresh ctx in
        let check, elem = match sized with
          | Some (d, kind, msg) ->
            let dv = fresh ctx in
            let d = expr env ctx pre d in
            emit (stmts_of pre @ [ F.Assign (dv, d); F.Assign (n0, xp F.PLen [ F.Local dv ]); F.Assign (tmp, sized_keys (F.Local dv)) ]);
            (sized_step (F.Local dv) (F.Local tmp) (F.Local n0) (str msg), sized_elem kind (F.Local dv))
          | None ->
            let e = expr env ctx pre x in
            let lst = match x.ty with TList _ -> e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> xp F.PListOf [ e ] in
            emit (stmts_of pre @ [ F.Assign (tmp, lst) ]);
            ([], Fun.id) in
        emit [ F.Assign (k, int 0) ];
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        emit check;
        emit [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local tmp ] ], [], jump lx);
               assign env ctx v (elem (xp F.PGetItem [ F.Local tmp; F.Local k ]));
               F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ];
        loop lx lh body;
        emit (jump lh);
        start lx
      | ForIter (v, x, body) ->
        let t = fresh ctx and r = fresh ctx in
        let e = expr env ctx pre x in
        emit (stmts_of pre @ [ F.Assign (t, e) ]);
        let lh = label () and lx = label () in
        let run () =
          start lh;
          emit [ F.Assign (r, resume (F.Local t) F.None_);
                 F.If (xp F.PGetItem [ F.Local r; int 0 ], [], jump lx);
                 assign env ctx v (xp F.PGetItem [ F.Local r; int 1 ]) ];
          loop lx lh body;
          emit (jump lh);
          start lx in
        (match loop_closers x (F.Local t) with
         | [] -> emit (jump lh); run ()
         | gs ->
           (* a generator made for the loop alone: closed as the loop is left, however (CPython's,
              as the loop drops it; an ended one runs nothing), what that close raises dropped *)
           try_region (fun () -> emit (jump lh); run ()) (fun _ -> [])
             (fun () -> List.map (fun g -> F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], [])) gs)
             (fun () -> []))
      | Try (b, hs, o, f) when f <> [] && (hs <> [] || o <> []) ->
        (* try/except/else/finally: the finally around a try/except/else *)
        comp { st with s = Try ([ { st with s = Try (b, hs, o, []) } ], [], [], f) }
      | Try (b, [], [], f) when body_yields f ->
        (* a finally that yields: run as a block after the body, which a catch-all enters with
           the exception held, to raise it again at the finally's end *)
        let rec escapes depth (s : stmt) =
          match s.s with
          | Return _ -> true
          | Break | Continue -> depth = 0
          | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> List.exists (escapes (depth + 1)) b
          | Assign _
          | SetField _
          | SetIndex _
          | AugLocal _
          | AugField _
          | AugIndex _
          | Unpack _
          | ExprStmt _
          | If _
          | Pass
          | Raise _
          | Try _
          | With _
          | Yield _
          | YieldFrom _
          | Await _
          | SuperInit
          | BaseInit _ -> List.exists (List.exists (escapes depth)) (stmt_blocks s) in
        if List.exists (escapes 0) b then outside "a yield in a finally whose try is left by break, continue or return";
        let fe = fresh ctx and act = fresh ctx in
        let lfin = label () in
        try_region (fun () -> List.iter comp b; emit (F.Assign (act, int 0) :: jump lfin))
          (fun _ -> [ ([ xb "BaseException" ], [ F.Assign (fe, F.X (F.XCurExc, [])); F.Assign (act, int 1) ] @ jump lfin) ])
          (fun () -> []) (fun () -> [])
          ~extra:(fun lafter ->
              start lfin;
              (* run for an exception, that one is being handled meanwhile; else what was *)
              emit (hpush (F.IfExp (xp (F.PCmp F.Eq0) [ F.Local act; int 1 ], F.Local fe,
                                    F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ hst ]; int 0 ], xp F.PGetItem [ hst; int (-1) ], F.None_))));
              incr hdepth;
              List.iter comp f;
              decr hdepth;
              emit (hpop ());
              emit [ F.If (xp (F.PCmp F.Eq0) [ F.Local act; int 1 ], [ raise_ (F.Local fe) ], []) ];
              emit (jump lafter))
      | Try (b, hs, o, f) ->
        (* an else that yields: its blocks after the try's, outside its handlers *)
        let else_comp = if body_yields o then Some (fun () -> List.iter comp o) else None in
        let later = ref [] in
        let handler lafter (h : handler) =
          let hid = fresh ctx in
          let bind = match h.hvar with Some v -> [ assign env ctx v (F.Local hid) ] | None -> [] in
          if body_yields h.hbody then begin
            (* a handler that yields: its body a block after the try, entered with the exception held *)
            let lh = label () in
            later := (lh, hid, h) :: !later;
            (List.map (exc_of_cls env) h.hclasses, (F.Assign (hid, F.X (F.XCurExc, [])) :: bind) @ jump lh)
          end else begin
            let saved = ctx.handlers in
            ctx.handlers <- hid :: saved;
            let hb = List.concat_map (remap 0) (block env ctx h.hbody) in
            ctx.handlers <- saved;
            (List.map (exc_of_cls env) h.hclasses, (F.Assign (hid, F.X (F.XCurExc, [])) :: bind) @ hb @ jump lafter)
          end in
        try_region (fun () -> List.iter comp b) (fun lafter -> List.map (handler lafter) hs)
          (fun () -> List.concat_map (remap 0) (block env ctx f))
          (fun () -> if else_comp <> None then [] else List.concat_map (remap 0) (block env ctx o))
          ?else_comp
          ~extra:(fun lafter ->
              List.iter (fun (lh, hid, (h : handler)) ->
                  start lh;
                  let saved = ctx.handlers in
                  ctx.handlers <- hid :: saved;
                  emit (hpush (F.Local hid));
                  incr hdepth;
                  List.iter comp h.hbody;
                  decr hdepth;
                  emit (hpop ());
                  ctx.handlers <- saved;
                  emit (jump lafter)) (List.rev !later))
      | With (m, var, _, exit, body) ->
        if not (exit_args_only_tested exit) then outside "an __exit__ that reads its exception type or traceback";
        let mgr = hold ctx pre (expr env ctx pre m) in
        let mgr = match mgr with F.Local _ -> mgr | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> let i = fresh ctx in push pre (F.Assign (i, mgr)); F.Local i in
        let value = F.X (F.XInvoke (mname env "__enter__"), [ mgr ]) in
        let hit = fresh ctx and e = fresh ctx and r = fresh ctx in
        emit (stmts_of pre);
        emit ((match var with Some v -> [ assign env ctx v value ] | None -> [ F.ExprStmt value ]) @ [ F.Assign (hit, F.Bool false) ]);
        let call_exit args = F.X (F.XInvoke (mname env "__exit__"), mgr :: args) in
        try_region (fun () -> List.iter comp body)
          (fun lafter -> [ ([ xb "BaseException" ],
                            [ F.Assign (hit, F.Bool true); F.Assign (e, F.X (F.XCurExc, []));
                              (let sub = ref [] in let k = exc_class_text env ctx sub (F.Local e) in
                               F.If (F.Bool true, stmts_of sub @ [ F.Assign (r, call_exit [ k; F.Local e; tb_value (F.Local e) ]) ], []));
                              F.If (xp F.PTruth [ F.Local r ], [], [ raise_ (F.Local e) ]) ] @ jump lafter) ])
          (fun () -> [ F.If (F.Local hit, [], [ F.ExprStmt (call_exit [ F.None_; F.None_; F.None_ ]) ]) ])
          (fun () -> [])
      | Assign _
      | SetField _
      | SetIndex _
      | AugLocal _
      | AugField _
      | AugIndex _
      | Unpack _
      | ExprStmt _
      | Return _
      | Break
      | Continue
      | Pass
      | Raise _
      | Await _
      | SuperInit
      | BaseInit _ -> outside "a yield inside this statement"
  (* a try's body as a region of blocks, run inside an F.Try that the dispatch enters for any of
     them; leaving it (a jump out) runs the finally, suspending does not *)
  and try_region ?(extra = fun _ -> ()) ?else_comp body handlers fin orelse =
    let t = !ntry in
    incr ntry;
    let lbody = label () and lafter = label () in
    let o = orelse () in
    let has_else = o <> [] || else_comp <> None in
    let lend = if has_else then label () else lafter in
    emit (jump lbody);
    region := t :: !region;
    start lbody;
    body ();
    emit (jump lend);
    region := List.tl !region;
    let d = !hdepth in
    let hs' = List.map (fun (c, h) ->
        let h = match ctx.tb_line with
          | Some _ when !tb_watch -> let x = fresh ctx in F.Assign (x, F.X (F.XCurExc, [])) :: tb_mark (F.Local x) :: h
          | _ -> h in
        if not tc then (c, h) else
          (* caught here: what left the handlers inside gets its context, which are done *)
          let ex = fresh ctx in
          (c, (F.Assign (ex, F.X (F.XCurExc, [])) :: note_context env ctx ~over:false (F.Local ex)) @ trunc d @ h)) (handlers lafter) in
    let fin = fin () in
    Hashtbl.replace trys t (!region, hs', fin);
    extra lafter;
    if has_else then begin
      start lend;
      (match else_comp with Some f -> f () | None -> emit o);
      emit (jump lafter)
    end;
    start lafter
  and loop lx lc b =
    loops := (lx, lc) :: !loops;
    loop_depths := !hdepth :: !loop_depths;
    List.iter comp b;
    loops := List.tl !loops;
    loop_depths := List.tl !loop_depths in
  List.iter comp body;
  emit (finish None);
  start (-1);
  let n = ctx.n in
  let rec fill (st : F.stmt) : F.stmt list =
    let m = List.concat_map fill in
    if st = gen_store_mark then List.init (n - 3) (fun i -> F.ExprStmt (xp F.PSetItem [ g; int (i + 3); F.Local (i + 3) ]))
    else match (match[@warning "-4"] st with F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str m; x ])) when m = tb_mark_text -> Some x | _ -> None) with
    | Some x -> tb_add_dyn x
    | None -> match st with
      | F.If (c, a, b) -> [ F.If (c, m a, m b) ]
      | F.While (c, b) -> [ F.While (c, m b) ]
      | F.ForRange (i, a, b, s', body) -> [ F.ForRange (i, a, b, s', m body) ]
      | F.ListLoop (x, t, k, body) -> [ F.ListLoop (x, t, k, m body) ]
      | F.Try (b, hs, o, f) -> [ F.Try (m b, List.map (fun (c, h) -> (c, m h)) hs, m o, m f) ]
      | F.Assign _
      | F.SetField _
      | F.ExprStmt _
      | F.SetIndex _
      | F.SetGlobal _
      | F.Print _
      | F.Return _
      | F.Raise _
      | F.Break
      | F.Continue
      | F.Pass -> [ st ] in
  let ids = List.sort Int.compare (Hashtbl.fold (fun k _ acc -> if k >= 0 then k :: acc else acc) blocks []) in
  (* the dispatch of a region (rg: its trys, innermost first): its own blocks, then for each
     try directly inside it the F.Try that runs that try's blocks *)
  let rec dispatch rg ~outer =
    let own = List.filter (fun k -> snd (Hashtbl.find blocks k) = rg) ids in
    let inner = Hashtbl.fold (fun t (r, _, _) acc -> if r = rg then t :: acc else acc) trys [] |> List.sort Int.compare in
    let within t = List.filter (fun k -> let r = snd (Hashtbl.find blocks k) in List.mem t r) ids in
    let rest = if outer then [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] else [ F.Break ] in
    let tries = List.fold_right (fun t rest ->
        let _, hs, fin = Hashtbl.find trys t in
        let ks = within t in
        [ F.If (xp F.PContains [ F.Local pc; xp F.PTuple (List.map int ks) ],
                [ F.Try ([ F.While (F.Bool true, dispatch (t :: rg) ~outer:false) ], List.map (fun (c, h) -> (c, List.concat_map fill h)) hs, [],
                         if fin = [] then [] else [ F.If (F.Local susp, [], fin) ]);
                  F.Continue ],
                rest) ]) inner rest in
    List.fold_right (fun k rest ->
        [ F.If (xp (F.PCmp F.Eq0) [ F.Local pc; int k ], List.concat_map fill (fst (Hashtbl.find blocks k)), rest) ])
      own tries in
  let in_try = List.filter (fun k -> snd (Hashtbl.find blocks k) <> []) ids in
  gen_try_states := in_try;
  let state = xp F.PGetItem [ g; int 1 ] in
  (* -2 while it runs *)
  (if not tc then [] else
     (* what throw() raises gets a context only from the frame (chain), never as an exception
        the runtime raised does: its context decided *)
     let cs = F.Global (contexts_global env) in
     [ F.If (F.And (xp (F.PCmp F.Eq0) [ mode; int 1 ], xp F.PNot [ xp F.PContains [ value; cs ] ]),
             [ F.ExprStmt (xp F.PSetItem [ cs; value; F.None_ ]) ], []) ])
  @ [ F.If (xp (F.PCmp F.Eq0) [ state; int (-2) ], [ raise_ (new_exc "ValueError" [ str "generator already executing" ]) ], []);
    F.If (xp (F.PCmp F.Eq0) [ state; int 0 ],
          [ F.ExprStmt (xp F.PExtend [ g; F.ListLit (F.TNone, List.init (max 0 (n - 3 - np)) (fun _ -> F.None_)) ]) ], []);
    (* thrown into a generator not started or finished: it ends, the exception raised *)
    F.If (F.And (xp (F.PCmp F.Eq0) [ mode; int 1 ], F.Or (xp (F.PCmp F.Eq0) [ state; int 0 ], xp (F.PCmp F.Eq0) [ state; int (-1) ])),
          [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ value ], []) ]
  @ List.init (n - 3) (fun i -> F.Assign (i + 3, xp F.PGetItem [ g; int (i + 3) ]))
  @ [ F.If (xp (F.PCmp F.Eq0) [ state; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []) ]
  @ (if not tc then [] else
       [ F.If (xp (F.PCmp F.Eq0) [ state; int 0 ], [ F.Assign (gh, F.ListLit (F.TNone, [])) ], []);
         F.Assign (base, xp F.PLen [ hst ]);
         F.ExprStmt (xp F.PExtend [ hst; F.Local gh ]) ])
  @ [ F.Assign (pc, state);
      F.Assign (susp, F.Bool false);
      F.ExprStmt (xp F.PSetItem [ g; int 1; int (-2) ]);
      (let ex = fresh ctx in
       let rt = fresh ctx in
       let run = [ F.While (F.Bool true, dispatch [] ~outer:true) ] in
       let run = match ctx.tb_line with
         | Some _ when !tb_watch -> let x = fresh ctx in [ F.Try (run, [ ([ xb "BaseException" ], [ F.Assign (x, F.X (F.XCurExc, [])) ] @ tb_add_dyn (F.Local x) @ [ raise_ (F.Local x) ]) ], [], []) ]
         | _ -> run in
       F.Try ([ F.Try (run,
                       (* PEP 479: a StopIteration leaving the body is a RuntimeError, with it
                          as its cause and context *)
                       [ ([ xb "StopIteration" ],
                          [ F.Assign (ex, F.X (F.XCurExc, []));
                            F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]);
                            F.Assign (rt, new_exc "RuntimeError" [ str "generator raised StopIteration" ]);
                            F.ExprStmt (xp F.PSetItem [ F.Global (causes_global env); F.Local rt; F.Local ex ]) ]
                          @ (if tc then [ F.ExprStmt (xp F.PSetItem [ F.Global (contexts_global env); F.Local rt; F.Local ex ]) ] else [])
                          @ [ raise_ (F.Local rt) ]);
                         ([ xb "BaseException" ],
                          (F.Assign (ex, F.X (F.XCurExc, [])) :: (if tc then note_context env ctx ~over:false (F.Local ex) else []))
                          @ [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local ex) ]) ], [], []) ],
              [], [], if tc then [ F.ExprStmt (xp F.PDelSlice [ hst; F.Local base; F.None_; F.None_ ]) ] else [])) ]

(* The function running a class's __init__ on an object (the object first). *)
and init_fn ?(targs = []) env (c : cls) =
  match List.find_opt (fun (m : meth) -> m.mname = "__init__") c.methods with
  | Some m -> fidx env (KMeth (if m.mmono <> [] then mono_m m targs else m))
  | None when c.dataclass && not c.dnoinit -> fidx env (KDcInit c)
  | None -> (
    match c.base with
    | Some b when not b.cbuiltin -> init_fn env (canon b)
    | _ -> outside "a class without __init__ (%s)" c.cname)

(* -- functions -------------------------------------------------------------------------- *)

(* A function's traceback entry (ctx.frame): none in a standard module or the compiler's own *)
let frame_of (md : string) name hidden =
  if hidden || Semantic.Stdmods.is_std_module md then None
  else match Hashtbl.find_opt mod_files md with Some (file, lines) -> Some (name, file, lines) | None -> None

let new_ctx self = { tbl = Hashtbl.create 16; n = 0; self; handlers = []; varargs = []; frame = None; tb_last = None; tb_line = None; in_gen = false }

(* The boxed locals a body assigns that are not parameters: their cells are made on entry. *)
let boxed_locals (params : var list) (body : stmt list) =
  let seen = Hashtbl.create 8 in
  let add (v : var) = if v.boxed && v.vglobal = None && not (List.memq v params) then Hashtbl.replace seen v.vid v in
  let rec in_e (x : expr) = iter_expr (fun (x : expr) -> match x.e with Local v -> add v | Comp (ss, v) -> add v; List.iter in_s ss | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Bytes _ | BigInt _) -> ()) x
  and in_s (s : stmt) =
    iter_stmt (fun (s : stmt) ->
        (match s.s with
         | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
         | Unpack (vs, _) -> List.iter add vs
         | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
         | SetField _
         | SetIndex _
         | AugField _
         | AugIndex _
         | ExprStmt _
         | If _
         | While _
         | Return _
         | Break
         | Continue
         | Pass
         | Raise _
         | With _
         | Yield _
         | YieldFrom _
         | Await _
         | SuperInit
         | BaseInit _ -> ());
        List.iter in_e (stmt_exprs s)) s in
  List.iter in_s body;
  Hashtbl.fold (fun _ v acc -> v :: acc) seen []

(* The owned generator locals a body assigns, the last mentioned first (CPython clears a frame's
   locals in that order) *)
let owned_of (body : stmt list) : var list =
  List.sort_uniq (fun (a : var) b ->
      let k (v : var) = Option.value (Hashtbl.find_opt first_ref v.vid) ~default:(0, 0) in
      let c = Stdlib.compare (k b) (k a) in if c <> 0 then c else Int.compare b.vid a.vid)
    (List.concat_map (fun st -> fold_stmt (fun acc (s : stmt) ->
         match[@warning "-4"] s.s with
         | Assign (v, _) when v.vglobal = None && Hashtbl.find_opt owned_gens v.vid = Some true && Hashtbl.mem visible_gens v.vid -> v :: acc
         | _ -> acc) [] st) body)

let gen_live (g : F.expr) = F.And (xp (F.PTypeIs 5) [ g ], xp (F.PCmp F.Gt0) [ xp F.PGetItem [ g; int 1 ]; int 0 ])

(* Each value read (into a local of its own, None where never assigned), then [act] on each *)
let on_owned env ctx (vs : var list) (act : F.expr -> F.stmt list) : F.stmt list =
  let reads = List.map (fun (v : var) -> let t = fresh ctx in
                         (t, F.Try ([ F.Assign (t, read_var env ctx v) ], [ ([ xb "UnboundLocalError" ], [ F.Assign (t, F.None_) ]) ], [], []))) vs in
  List.map snd reads @ List.concat_map (fun (t, _) -> act (F.Local t)) reads

(* closed as CPython's frame clearing closes it (what the close raises reported and dropped) *)
let close_if_live ctx (g : F.expr) =
  [ F.If (gen_live g, [ F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], []) ], []) ]

(* The frames an exception leaves, with the owned generators they still hold: kept by its
   traceback, freed (the innermost first) when it goes; at the program's end for an uncaught one *)
let pending_global env = global env { (Semantic.Check.new_var "$pending" TInt) with vglobal = Some "$" }

let func_body env ctx ~(caps : var list) (params : var list) (body : stmt list) =
  List.iter (fun v -> ignore (local ctx v)) caps;
  List.iter (fun v -> ignore (local ctx v)) params;
  let nparams = ctx.n in
  let own_boxed = List.filter (fun (v : var) -> v.boxed) params in
  let others = boxed_locals (caps @ params) body in
  List.iter (fun v -> ignore (local ctx v)) others;
  let owned = owned_of body in
  let tb_init = if ctx.frame <> None && !tb_watch then (let l = fresh ctx in ctx.tb_last <- Some l; [ F.Assign (l, F.None_) ]) else [] in
  let body = tb_init @ block env ctx body in
  let body =
    if owned = [] then body
    else begin
      (* returned normally: each such generator still suspended is closed, as CPython clears the
         frame, its locals the last first; what a close raises is reported and dropped *)
      let raised = fresh ctx and ex = fresh ctx in
      (* left by an exception: its traceback keeps the frame, the generators noted with it *)
      let note g = [ F.If (gen_live g, [ F.ExprStmt (xp F.PAppend [ F.Global (pending_global env); xp F.PTuple [ F.Local ex; g ] ]) ], []) ] in
      [ F.Assign (raised, F.Bool false);
        F.Try (body, [ ([ xb "BaseException" ], [ F.Assign (raised, F.Bool true); F.Assign (ex, F.X (F.XCurExc, []));
                                                  raise_ (F.Local ex) ]) ], [],
               [ F.If (F.Local raised, on_owned env ctx owned note, on_owned env ctx owned (close_if_live ctx)) ]) ]
    end in
  let wrap = List.map (fun (v : var) -> let i = local ctx v in F.Assign (i, F.ListLit (F.TNone, [ F.Local i ]))) own_boxed
             @ List.map (fun (v : var) -> F.Assign (local ctx v, F.ListLit (F.TNone, [ F.None_ ]))) others in
  { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = wrap @ body }

(* A generator's resume function (gen_body), its locals set out as func_body's. *)
let gen_func env ctx ~(caps : var list) (params : var list) (body : stmt list) =
  List.iter (fun v -> ignore (local ctx v)) caps;
  List.iter (fun v -> ignore (local ctx v)) params;
  let np = ctx.n - 3 in
  let own_boxed = List.filter (fun (v : var) -> v.boxed) params in
  let others = boxed_locals (caps @ params) body in
  List.iter (fun v -> ignore (local ctx v)) others;
  let wrap = List.map (fun (v : var) -> let i = local ctx v in F.Assign (i, F.ListLit (F.TNone, [ F.Local i ]))) own_boxed
             @ List.map (fun (v : var) -> F.Assign (local ctx v, F.ListLit (F.TNone, [ F.None_ ]))) others in
  let wrap = if ctx.frame <> None && !tb_watch then begin
      let last = fresh ctx and line = fresh ctx in
      ctx.tb_last <- Some last; ctx.tb_line <- Some line;
      wrap @ [ F.Assign (last, F.None_); F.Assign (line, int 0) ]
    end else wrap in
  let owned = owned_of body in
  let fbody = gen_body env ctx ~np ~wrap body in
  let fbody =
    if owned = [] then fbody
    else begin
      (* ended (returned, or closed: GeneratorExit out of it), CPython clears its frame: the
         generators it alone holds closed, the last mentioned first; ended by another exception,
         the traceback keeps the frame (not modelled: the run's end finds them suspended) *)
      let ex = fresh ctx in
      let ended = F.And (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ F.Local 0; int 1 ]; int (-1) ],
                         F.Or (xp F.PIs [ F.Local ex; F.None_ ], xp (F.PIsExc [ xb "GeneratorExit" ]) [ F.Local ex ])) in
      [ F.Assign (ex, F.None_);
        F.Try (fbody, [ ([ xb "BaseException" ], [ F.Assign (ex, F.X (F.XCurExc, [])); raise_ (F.Local ex) ]) ], [],
               [ F.If (ended, on_owned env ctx owned (close_if_live ctx), []) ]) ]
    end in
  { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (ctx.n - 3) (fun _ -> F.TNone); fret = F.TNone; fbody }

let generated_body env (m : meth) : F.func =
  let c = canon m.mcls in
  let n = List.length m.msig.params + 1 in
  let fields o = xp F.PTuple (List.map (fun (f : field) -> F.Field (o, cls_index env c, field_index c f)) (List.filter (fun (f : field) -> f.fopts.fcompare) c.dfields)) in
  let ret e = { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some e) ] } in
  let self = F.Local 0 and other = F.Local 1 in
  match m.mname with
  | "__str__" | "__format__" -> ret (F.X (F.XShow false, [ self ]))
  | "__repr__" -> ret (F.X (F.XShow true, [ self ]))
  | "__eq__" -> ret (xp (F.PCmp F.Eq0) [ self; other ])
  | "__ne__" -> ret (xp (F.PCmp F.NotEq) [ self; other ])
  | "__lt__" -> ret (xp (F.PCmp F.Lt0) [ fields self; fields other ])
  | "__le__" -> ret (xp (F.PCmp F.LtE) [ fields self; fields other ])
  | "__gt__" -> ret (xp (F.PCmp F.Gt0) [ fields self; fields other ])
  | "__ge__" -> ret (xp (F.PCmp F.GtE) [ fields self; fields other ])
  | "__hash__" -> ret (xp F.PHash [ fields self ])
  | n -> outside "the generated method %s" n

let param_vars (sg : signature) = List.map (fun (p : param) -> p.pvar) sg.params
let varargs_of (sg : signature) = List.filter_map (fun (p : param) -> if p.pkind = VarArgs then Some p.pvar.vid else None) sg.params

let recursion_limit = 1000

let counted env (f : F.func) : F.func =
  let d = depth_global env in
  let dg = F.Global d in
  { f with fbody =
             [ F.SetGlobal (d, xp (F.PBin F.Add) [ dg; int 1 ]);
               F.If (xp (F.PCmp F.Gt0) [ dg; int recursion_limit ],
                     [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]);
                       raise_ (new_exc "RecursionError" [ str "maximum recursion depth exceeded" ]) ], []);
               F.Try (f.fbody, [], [], [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]) ]) ] }

(* A module's initialisation runs once: an import cycle's second import of it runs nothing. *)
let guarded env (fn : func) (f : F.func) : F.func =
  if fn.name <> "$init" then f
  else
    let g = global env { (Semantic.Check.new_var ("$init_" ^ fn.fmod) TBool) with vglobal = Some "$" } in
    env.guards <- (fn.fmod, g) :: env.guards;
    { f with fbody = F.If (F.Global g, [ F.Return None ], []) :: F.SetGlobal (g, F.Bool true) :: f.fbody }

(* -- the host replayed (host_on) ----------------------------------------------------------- *)

(* A value of the trace, decoded at translation: ("v", the value), ("o", n) for an object seen
   before, ("h", n, its class's name) for one host code made, ("?",) for one not written out. *)
let host_value (t : string) : F.expr =
  let tup xs = xp F.PTuple xs in
  let after = if String.length t >= 2 then String.sub t 2 (String.length t - 2) else "" in
  match String.split_on_char ':' t with
  | [ "n" ] -> tup [ str "v"; F.None_ ]
  | "b" :: _ -> tup [ str "v"; F.Bool (after = "1") ]
  | "i" :: _ -> tup [ str "v"; F.Int (Z.of_string after) ]
  | "f" :: _ -> tup [ str "v"; F.X (F.XFloat (float_of_string after), []) ]
  | "s" :: _ -> tup [ str "v"; str after ]
  | [ ("o" | "h"); n ] -> tup [ str "o"; F.Int (Z.of_string n) ]
  | "h" :: n :: name -> tup [ str "h"; F.Int (Z.of_string n); str (String.concat ":" name) ]
  | _ -> tup [ str "?" ]

let host_event_expr (e : host_event) =
  let values = match e.hkind with
    | "C" -> []
    | "B" -> List.map host_value e.hraw
    | "R" -> [ host_value e.hname ]
    | _ -> [] in
  xp F.PTuple [ str e.hkind; str e.hname; xp F.PTuple (List.map str e.hraw); xp F.PTuple values ]

(* the script functions and methods host code calls (the trace's B events), by their names *)
let host_callee env (name : string) (args : F.expr list) : F.expr option =
  match String.index_opt name ':' with
  | None -> None
  | Some i ->
    let md = String.sub name 0 i and rest = String.sub name (i + 1) (String.length name - i - 1) in
    match String.index_opt rest '.' with
    | None ->
      List.find_opt (fun (f : func) -> f.fmod = md && f.name = rest) !host_funcs_of
      |> Option.map (fun f -> F.Call (F.Func (fidx env (KFunc f)), args))
    | Some j ->
      let cn = String.sub rest 0 j and mn = String.sub rest (j + 1) (String.length rest - j - 1) in
      if List.exists (fun (c : cls) -> c.cmod = md && c.cname = cn) !host_classes_of then Some (F.X (F.XInvoke (mname env mn), args))
      else None

let host_func env (k : key) : F.func =
  let mk np nl body = { F.fparams = List.init np (fun _ -> F.TNone); fextra = List.init nl (fun _ -> F.TNone); fret = F.TNone; fbody = body } in
  let g f = F.Global (f env) in
  let ix e i = xp F.PGetItem [ e; int i ] in
  let eq a b = xp (F.PCmp F.Eq0) [ a; b ] in
  let incr_g gl =
    let st = F.SetGlobal (gl env, xp (F.PBin F.Add) [ g gl; int 1 ]) in
    (* the next event: the safe points are counted from here *)
    if gl == tpos_global then F.If (F.Bool true, [ st; F.SetGlobal (sp_global env, int 0) ], []) else st in
  let disagree at = F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; at ] ]) in
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  match[@warning "-4"] k with
  | KHostRender ->
    let v = F.Local 0 and e = 1 and kk = 2 and src = 3 in
    let repl s a b = xp F.PReplace [ s; str a; str b; F.None_ ] in
    mk 1 3
      [ F.If (xp F.PIs [ v; F.None_ ], [ F.Return (Some (str "n")) ], []);
        F.If (xp (F.PTypeIs 1) [ v ], [ F.Return (Some (F.IfExp (v, str "b:1", str "b:0"))) ], []);
        F.If (xp (F.PTypeIs 0) [ v ], [ F.Return (Some (F.Format [ str "i:"; v ])) ], []);
        F.If (xp (F.PTypeIs 2) [ v ], [ F.Return (Some (F.Format [ str "f:"; F.X (F.XShow false, [ v ]) ])) ], []);
        F.If (xp (F.PTypeIs 3) [ v ], [ F.Return (Some (F.Format [ str "s:"; repl (repl (repl v "\\" "\\\\") "\t" "\\t") "\n" "\\n" ])) ], []);
        F.Assign (kk, int 0); F.Assign (src, g objs_global);
        F.ListLoop (e, src, kk,
                    [ F.If (xp F.PIs [ ix (F.Local e) 0; v ], [ F.Return (Some (F.Format [ ix (F.Local e) 1; str ":"; ix (F.Local e) 2 ])) ], []) ]);
        incr_g count_global;
        F.ExprStmt (xp F.PAppend [ g objs_global; F.ListLit (F.TNone, [ v; str "o"; g count_global ]) ]);
        F.Return (Some (F.Format [ str "o:"; g count_global ])) ]
  | KHostDecode ->
    let d = F.Local 0 and e = 1 and kk = 2 and o = 3 and src = 4 in
    let make =
      List.fold_right (fun (c : cls) rest ->
          F.If (eq (ix d 2) (str c.cname), [ F.Assign (o, F.Call (F.Ctor (cls_index env c, 0), List.init (slots c) (fun _ -> F.None_))) ], [ rest ]))
        (List.filter (fun (c : cls) -> c.chost <> None) !host_classes_of)
        (F.If (eq (ix d 2) (str "?"), [ F.Assign (o, F.ListLit (F.TNone, [])); F.ExprStmt (xp F.PAppend [ g unseen_global; F.Local o ]) ], [ stuck ])) in
    mk 1 4
      [ F.If (eq (ix d 0) (str "v"), [ F.Return (Some (ix d 1)) ], []);
        F.If (eq (ix d 0) (str "?"), [ stuck ], []);
        F.Assign (kk, int 0); F.Assign (src, g objs_global);
        F.ListLoop (e, src, kk, [ F.If (eq (ix (F.Local e) 2) (ix d 1), [ F.Return (Some (ix (F.Local e) 0)) ], []) ]);
        F.If (eq (ix d 0) (str "o"), [ stuck ], []);
        make;
        incr_g count_global;
        F.ExprStmt (xp F.PAppend [ g objs_global; F.ListLit (F.TNone, [ F.Local o; str "h"; ix d 1 ]) ]);
        F.Return (Some (F.Local o)) ]
  | KHostCall ->
    (* (name, args) *)
    let name = F.Local 0 and args = F.Local 1 and pos = 2 and ev = 3 and a = 4 and kk = 5 and j = 6 in
    let render x = F.Call (F.Func (fidx env KHostRender), [ x ]) in
    mk 2 5
      [ F.Assign (pos, g tpos_global);
        F.If (xp (F.PCmp F.GtE) [ F.Local pos; xp F.PLen [ g trace_global ] ], [ disagree (F.Local pos) ], []);
        F.Assign (ev, xp F.PGetItem [ g trace_global; F.Local pos ]);
        incr_g tpos_global;
        F.If (F.And (eq (ix (F.Local ev) 0) (str "C"), F.And (eq (ix (F.Local ev) 1) name, eq (xp F.PLen [ ix (F.Local ev) 2 ]) (xp F.PLen [ args ]))),
              [], [ F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; F.Local pos; str ": the program calls "; name ] ]) ]);
        F.Assign (kk, int 0); F.Assign (j, int 0);
        F.ListLoop (a, 1, kk,
                    [ F.If (eq (render (F.Local a)) (xp F.PGetItem [ ix (F.Local ev) 2; F.Local j ]), [],
                            [ F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; F.Local pos; str ": "; name; str " given "; render (F.Local a) ] ]) ]);
                      F.Assign (j, xp (F.PBin F.Add) [ F.Local j; int 1 ]) ]);
        F.Return (Some (F.Call (F.Func (fidx env (KHostLoop false)), []))) ]
  | KHostLoop top ->
    let ev = 0 and kind = 1 and x = 2 and nx = 3 in
    let decode v = F.Call (F.Func (fidx env KHostDecode), [ v ]) in
    let names = List.sort_uniq Stdlib.compare (List.filter_map (fun e -> if e.hkind = "B" then Some (e.hname, List.length e.hraw) else None) !host_events) in
    let dispatch =
      List.fold_right (fun (n, arity) rest ->
          match host_callee env n (List.init arity (fun i -> decode (ix (ix (F.Local ev) 3) i))) with
          | Some call -> F.If (F.And (eq (ix (F.Local ev) 1) (str n), eq (xp F.PLen [ ix (F.Local ev) 3 ]) (int arity)), [ F.ExprStmt call ], [ rest ])
          | None -> rest) names (disagree (g tpos_global)) in
    let raise_named =
      List.fold_right (fun (_, (c : cls)) rest -> F.If (eq (ix (F.Local ev) 1) (str c.cname), [ raise_ (new_exc c.cname [ ix (ix (F.Local ev) 2) 0 ]) ], [ rest ]))
        Semantic.Exceptions.classes (disagree (g tpos_global)) in
    let next_is kd = F.And (xp (F.PCmp F.Lt0) [ g tpos_global; xp F.PLen [ g trace_global ] ], eq (ix (xp F.PGetItem [ g trace_global; g tpos_global ]) 0) (str kd)) in
    mk 0 4
      [ F.While (F.Bool true,
                 (if top then [ F.If (xp (F.PCmp F.GtE) [ g tpos_global; xp F.PLen [ g trace_global ] ], [ F.Return (Some F.None_) ], []) ] else [])
                 @ [ F.If (xp (F.PCmp F.GtE) [ g tpos_global; xp F.PLen [ g trace_global ] ], [ disagree (g tpos_global) ], []);
                     F.Assign (ev, xp F.PGetItem [ g trace_global; g tpos_global ]);
                     incr_g tpos_global;
                     F.Assign (kind, ix (F.Local ev) 0);
                     F.If (eq (F.Local kind) (str "R"), [ F.Return (Some (decode (ix (ix (F.Local ev) 3) 0))) ], []);
                     F.If (eq (F.Local kind) (str "E"),
                           [ F.If (xp F.PIs [ g cbexc_global; F.None_ ], [ raise_named ],
                                   [ F.Assign (x, g cbexc_global); F.SetGlobal (cbexc_global env, F.None_); raise_ (F.Local x) ]) ], []);
                     F.If (eq (F.Local kind) (str "F"), [ F.ExprStmt (xp F.PFatal [ ix (F.Local ev) 1 ]) ], []);
                     F.If (eq (F.Local kind) (str "O"), [ F.Print [ ix (F.Local ev) 1 ] ], []);
                     F.If (eq (F.Local kind) (str "B"),
                           [ F.Assign (nx, F.None_);
                             F.Try ([ dispatch ], [ ([ xb "BaseException" ], [ F.Assign (nx, F.X (F.XCurExc, [])) ]) ], [], []);
                             F.If (next_is "Q", [ F.If (xp F.PIs [ F.Local nx; F.None_ ], [], [ disagree (g tpos_global) ]); incr_g tpos_global ], []);
                             F.If (next_is "X", [ F.If (xp F.PIs [ F.Local nx; F.None_ ], [ disagree (g tpos_global) ], []); incr_g tpos_global ], []);
                             F.SetGlobal (cbexc_global env, F.Local nx) ], []);
                     F.If (F.Or (eq (F.Local kind) (str "C"), F.Or (eq (F.Local kind) (str "Q"), eq (F.Local kind) (str "X"))), [ disagree (g tpos_global) ], []) ]) ]
  | KHostSafe ->
    let ev = 0 in
    mk 0 1
      [ F.SetGlobal (sp_global env, xp (F.PBin F.Add) [ F.Global (sp_global env); int 1 ]);
        F.If (xp (F.PCmp F.Lt0) [ g tpos_global; xp F.PLen [ g trace_global ] ],
              [ F.Assign (ev, xp F.PGetItem [ g trace_global; g tpos_global ]);
                F.If (F.And (eq (ix (F.Local ev) 0) (str "I"), eq (ix (F.Local ev) 1) (F.Format [ F.Global (sp_global env) ])),
                      [ incr_g tpos_global; raise_ (new_exc "KeyboardInterrupt" []) ], []) ], []) ]
  | _ -> invalid_arg "host_func"

(* replayed: a function's entry, a safe point where it is on a cycle of calls (Effects.polls_at_entry) *)
let entry_safe env (f : F.func) : F.func = { f with fbody = F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) :: f.fbody }

let rec translate env (k : key) : F.func =
  match k with
  | KFunc f when f.name = "$start" -> guarded env f (translate_plain env k)   (* not a frame of CPython's: it runs the modules *)
  | KFunc f when !host_on && Semantic.Effects.polls_at_entry_func f -> counted env (entry_safe env (guarded env f (translate_plain env k)))
  | KFunc f -> counted env (guarded env f (translate_plain env k))
  | KMeth m when !host_on && Semantic.Effects.polls_at_entry_meth m -> counted env (entry_safe env (translate_plain env k))
  | KMeth _ | KDcInit _ | KGenF _ | KGenM _ | KDataEq _ -> counted env (translate_plain env k)
  (* a dataclass's generated __repr__ is two frames in CPython (reprlib's recursive_repr wrapper) *)
  | KDataRepr _ -> counted env (counted env (translate_plain env k))
  | KCtor _
  | KInvoke _
  | KPerm _
  | KDefault _
  | KEnumStr _
  | KEnumRepr _
  | KTdRepr _
  | KTdEq _
  | KIterGen _
  | KF32
  | KFlagOf _
  | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe -> translate_plain env k

and translate_plain env (k : key) : F.func =
  match k with
  | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe -> host_func env k
  | KFunc f when f.generator <> None || body_yields f.body ->
    (* making the generator: its resume function, state 0, the arguments *)
    let np = (if f.captures_self <> None then 1 else 0) + List.length f.captures + List.length f.fsig.params in
    { F.fparams = List.init np (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.ListLit (F.TNone, F.X (F.XFn (fidx env (KGenF f)), []) :: int 0 :: F.None_ :: List.init np (fun i -> F.Local i)))) ] }
  | KGenF f when List.mem_assq f !func_binds && !cur_binds == [] ->
    cur_binds := List.assq f !func_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KGenF f ->
    let ctx = new_ctx (if f.captures_self <> None then Some 3 else None) in
    ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx);
    if f.captures_self <> None then ignore (fresh ctx);
    ctx.varargs <- varargs_of f.fsig;
    ctx.frame <- frame_of f.fmod f.name (Semantic.Names.is_made f.name);
    let r = gen_func env ctx ~caps:f.captures (param_vars f.fsig) f.body in
    Hashtbl.replace gen_try_table (fidx env k) !gen_try_states;
    r
  | KMeth m when m.mhost = None && not (generated m) && body_yields m.mbody ->
    let np = 1 + List.length m.msig.params in
    { F.fparams = List.init np (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.ListLit (F.TNone, F.X (F.XFn (fidx env (KGenM m)), []) :: int 0 :: F.None_ :: List.init np (fun i -> F.Local i)))) ] }
  | KGenM m when List.mem_assq m !inst_binds && !cur_binds == [] ->
    cur_binds := List.assq m !inst_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KGenM m ->
    let ctx = new_ctx (Some 3) in
    ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx);
    ctx.varargs <- varargs_of m.msig;
    ctx.frame <- frame_of m.mcls.cmod m.mname false;
    let r = gen_func env ctx ~caps:[] (param_vars m.msig) m.mbody in
    Hashtbl.replace gen_try_table (fidx env k) !gen_try_states;
    r
  | KFunc f when List.mem_assq f !func_binds && !cur_binds == [] ->
    cur_binds := List.assq f !func_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KFunc ({ extern = Some h; _ } as f) when !host_on ->
    let n = List.length f.fsig.params in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (host_called env h (List.init n (fun i -> F.Local i)))) ] }
  | KMeth ({ mhost = Some _; _ } as m) when !host_on && m.mname = "__init__" ->
    (* a host class's constructor: the object, a proxy; not traced (the compiled program's C++ constructor) *)
    { F.fparams = List.init (1 + List.length m.msig.params) (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return None ] }
  | KMeth ({ mhost = Some h; _ } as m) when !host_on ->
    let n = 1 + List.length m.msig.params in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (host_called env h (List.init n (fun i -> F.Local i)))) ] }
  | KFunc f ->
    if f.extern <> None then outside "a host function";
    let ctx = new_ctx (if f.captures_self <> None then Some 0 else None) in
    if f.captures_self <> None then ignore (fresh ctx);
    ctx.varargs <- varargs_of f.fsig;
    ctx.frame <- frame_of f.fmod (if f.name = "$init" then "<module>" else if f.name = "lambda" then "<lambda>" else f.name)
                   (Semantic.Names.is_made f.name && f.name <> "$init");
    func_body env ctx ~caps:f.captures (param_vars f.fsig) f.body
  | KMeth m when generated m -> generated_body env m
  | KMeth m when List.mem_assq m !inst_binds && !cur_binds == [] ->
    cur_binds := List.assq m !inst_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KMeth m ->
    if m.mhost <> None then outside "a host method";
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ctx.varargs <- varargs_of m.msig;
    ctx.frame <- frame_of m.mcls.cmod m.mname (Semantic.Decl.trampoline_of_name m.mname);
    func_body env ctx ~caps:[] (param_vars m.msig) m.mbody
  | KInvoke m ->
    let n = List.length m.msig.params + 1 in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.X (F.XInvoke (mname env m.mname), List.init n (fun i -> F.Local i)))) ] }
  | KEnumStr e ->
    let ci = enum_index env e in
    { F.fparams = [ F.TNone ]; fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (match e.ekind with
          (* IntEnum, StrEnum and IntFlag: str() is the value's (3.11 on) *)
          | EIntEnum | EStrEnum | EIntFlag -> F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ])
          | EFlag ->
            F.IfExp (xp F.PIs [ F.Field (F.Local 0, ci, 0); F.None_ ],
                     F.Format [ str (e.ename ^ "("); F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ]); str ")" ],
                     F.Format [ str (e.ename ^ "."); F.Field (F.Local 0, ci, 0) ])
          | EPlain -> F.Format [ str (e.ename ^ "."); F.Field (F.Local 0, ci, 0) ])) ] }
  | KEnumRepr e ->
    let ci = enum_index env e in
    { F.fparams = [ F.TNone ]; fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (if is_flag e then
          F.Format [ str ("<" ^ e.ename);
                     F.IfExp (xp F.PIs [ F.Field (F.Local 0, ci, 0); F.None_ ], str "", F.Format [ str "."; F.Field (F.Local 0, ci, 0) ]);
                     str ": "; F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ]); str ">" ]
        else F.Format [ str ("<" ^ e.ename ^ "."); F.Field (F.Local 0, ci, 0); str ": ";
                        F.X (F.XShow true, [ F.Field (F.Local 0, ci, 1) ]); str ">" ])) ] }
  | KFlagOf e ->
    (* the value's member, or a new combination named by its members of one bit in the order
       they are defined (bits no member has as a number); None when it has none of their bits *)
    let ci = enum_index env e in
    let d = F.Global (flags_global env ci) in
    let r = 1 and parts = 2 and rest = 3 in
    let bits =
      List.filter_map (fun k -> let v = flag_value e k in
                        (* the first member of that value *)
                        if index_of (fun a (_, b) -> (match b with EInt x -> Z.equal (Z.of_int64 x) a | (EStr _) -> false)) v e.members = Some k
                        then Some (v, fst (List.nth e.members k)) else None) (canonical_index e) in
    let band a b = xp (F.PBin F.BitAnd) [ a; b ] in
    let name = [ F.Assign (parts, F.ListLit (F.TNone, [])); F.Assign (rest, F.Local 0) ]
               @ List.map (fun (bv, n) ->
                   F.If (xp (F.PCmp F.NotEq) [ band (F.Local 0) (F.Int bv); int 0 ],
                         [ F.ExprStmt (xp F.PAppend [ F.Local parts; str n ]);
                           F.Assign (rest, band (F.Local rest) (F.Int (Z.lognot bv))) ], [])) bits
               @ [ F.If (xp (F.PCmp F.NotEq) [ F.Local rest; int 0 ],
                         [ F.ExprStmt (xp F.PAppend [ F.Local parts; F.X (F.XShow false, [ F.Local rest ]) ]) ], []) ] in
    let made = F.IfExp (xp (F.PCmp F.Eq0) [ F.Local rest; F.Local 0 ], F.None_, xp F.PJoin [ str "|"; F.Local parts ]) in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (r, xp F.PDGet [ d; F.Local 0; F.None_ ]);
                F.If (xp F.PIs [ F.Local r; F.None_ ],
                      name @ [ F.Assign (r, F.Call (F.Ctor (ci, 0), [ made; F.Local 0 ]));
                               F.ExprStmt (xp F.PSetItem [ d; F.Local 0; F.Local r ]) ], []);
                F.Return (Some (F.Local r)) ] }
  | KIterGen ("list", _) ->
    let g = F.Local 0 and k = 3 and l = 4 in
    let done_ = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []);
                F.Assign (k, xp F.PGetItem [ g; int 3 ]);
                F.Assign (l, xp F.PGetItem [ g; int 4 ]);
                F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local l ] ], [], done_);
                F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Add) [ F.Local k; int 1 ] ]);
                F.Return (Some (xp F.PTuple [ F.Bool true; xp F.PGetItem [ F.Local l; F.Local k ] ])) ] }
  | KIterGen ("view", _) ->
    let ctx = new_ctx None in
    for _ = 0 to 2 do ignore (fresh ctx) done;
    let g = F.Local 0 in
    let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx and d = fresh ctx in
    let none = F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) in
    let stop = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); none ] in
    let save = [ F.ExprStmt (xp F.PSetItem [ g; int 3; F.Local pos ]); F.ExprStmt (xp F.PSetItem [ g; int 4; F.Local left ]) ] in
    let step back = dict_iter_step ctx (F.Local d) ~back ~pos ~left ~used0 ~ver0 ~key ~stop in
    (* what a step changes kept, raising too *)
    let guarded back = let ex = fresh ctx in
      [ F.Try (step back, [ ([ xb "BaseException" ], (F.Assign (ex, F.X (F.XCurExc, [])) :: save) @ [ raise_ (F.Local ex) ]) ], [], []) ] in
    let body =
      [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
        F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ none ], []);
        F.Assign (pos, xp F.PGetItem [ g; int 3 ]); F.Assign (left, xp F.PGetItem [ g; int 4 ]);
        F.Assign (d, xp F.PGetItem [ g; int 5 ]); F.Assign (used0, xp F.PGetItem [ g; int 6 ]);
        F.Assign (ver0, xp F.PGetItem [ g; int 7 ]);
        F.If (xp F.PGetItem [ g; int 9 ], guarded true, guarded false) ]
      @ save
      @ [ F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 8 ]; int 0 ],
                [ F.Return (Some (xp F.PTuple [ F.Bool true; F.Local key ])) ], []);
          F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 8 ]; int 1 ],
                [ F.Return (Some (xp F.PTuple [ F.Bool true; sized_elem 1 (F.Local d) (F.Local key) ])) ], []);
          F.Return (Some (xp F.PTuple [ F.Bool true; sized_elem 2 (F.Local d) (F.Local key) ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (ctx.n - 3) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KIterGen ("rlist", _) ->
    let g = F.Local 0 and k = 3 and l = 4 in
    let done_ = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []);
                F.Assign (k, xp F.PGetItem [ g; int 3 ]);
                F.Assign (l, xp F.PGetItem [ g; int 4 ]);
                F.If (F.And (xp (F.PCmp F.GtE) [ F.Local k; int 0 ], xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local l ] ]), [], done_);
                F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Sub) [ F.Local k; int 1 ] ]);
                F.Return (Some (xp F.PTuple [ F.Bool true; xp F.PGetItem [ F.Local l; F.Local k ] ])) ] }
  | KIterGen (kind, n) ->
    let g = F.Local 0 in
    (* not latched, as CPython's map and zip: each step asks the sources again *)
    let done_ = [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    let r = 3 in
    let x i = 4 + i in
    let take i =
      [ F.Assign (r, resume (xp F.PGetItem [ g; int (4 + i) ]) F.None_);
        F.If (xp F.PGetItem [ F.Local r; int 0 ], [], done_);
        F.Assign (x i, xp F.PGetItem [ F.Local r; int 1 ]) ] in
    let items = List.init n (fun i -> F.Local (x i)) in
    let extra = xp F.PGetItem [ g; int 3 ] in
    let result, after = match kind with
      | "map" -> (F.X (F.XCallV, extra :: items), [])
      | "enumerate" -> (xp F.PTuple [ extra; List.hd items ], [ F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Add) [ extra; int 1 ] ]) ])
      | _ -> (xp F.PTuple items, []) in
    let t = 4 + n in
    let take_all, result, after =
      match kind with
      | "filter" | "filter_true" ->
        (* the next item the function (or its own truth) finds true *)
        let test = if kind = "filter" then truth (F.X (F.XCallV, [ extra; F.Local (x 0) ])) else truth (F.Local (x 0)) in
        ([ F.While (F.Bool true, take 0 @ [ F.If (test, [ F.Break ], []) ]) ], F.Local (x 0), [])
      | _ -> (List.concat (List.init n take), result, after) in
    (* a StopIteration of the function's own ends the iteration, as whoever asks __next__ takes it; the next step goes on *)
    let ends steps = if kind = "map" || kind = "filter" then [ F.Try (steps, [ ([ xb "StopIteration" ], done_) ], [], []) ] else steps in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (n + 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []) ]
              @ ends (take_all @ [ F.Assign (t, result) ]) @ after
              @ [ F.Return (Some (xp F.PTuple [ F.Bool true; F.Local t ])) ] }
  | KF32 ->
    let t = 1 and r = 2 in
    let inf v = xp F.PContains [ v; F.ListLit (F.TNone, [ F.X (F.XFloat infinity, []); F.X (F.XFloat neg_infinity, []) ]) ] in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (t, xp F.PToFloat [ F.Local 0 ]);
                F.Assign (r, xp (F.PFloatOp 27) [ F.Local t ]);
                F.If (F.And (inf (F.Local r), xp F.PNot [ inf (F.Local t) ]),
                      [ raise_ (new_exc "OverflowError" [ F.Format [ F.X (F.XShow false, [ F.Local t ]); str " does not fit in f32" ] ]) ], []);
                F.Return (Some (F.Local r)) ] }
  | KTdRepr c ->
    let ci = cls_index env c in
    let parts = 1 and l = 2 and it = 3 and k = 4 in
    let case (f : field) =
      F.If (xp (F.PCmp F.Eq0) [ F.Local it; str f.fname ],
            [ F.ExprStmt (xp F.PAppend [ F.Local parts; F.Format [ str ("'" ^ f.fname ^ "': ");
                                                                   F.X (F.XShow true, [ F.Field (F.Local 0, ci, field_index c f) ]) ] ]) ], []) in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone; F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (parts, F.ListLit (F.TNone, [])); F.Assign (l, F.Field (F.Local 0, ci, keys_slot c)); F.Assign (k, int 0);
                F.ListLoop (it, l, k, List.map case (layout c));
                F.Return (Some (F.Format [ str "{"; xp F.PJoin [ str ", "; F.Local parts ]; str "}" ])) ] }
  | KTdEq c when List.exists (fun (f : field) ->
      user_eq f.fty && (match f.fty with TClass k | TList (TClass k) -> not (is_typeddict (canon k)) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true)) (layout c) ->
    (* a value whose == may be a user's: CPython's dict_equal, the keys of the first in their
       order, each value compared as PyObject_RichCompareBool (the same object, else ==) *)
    let ci = cls_index env c in
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ignore (fresh ctx);
    let ka = F.Field (F.Local 0, ci, keys_slot c) and kb = F.Field (F.Local 1, ci, keys_slot c) in
    let no = [ F.Return (Some (F.Bool false)) ] in
    let l = fresh ctx and it = fresh ctx and k = fresh ctx in
    let check (f : field) =
      let fi = field_index c f in
      let sub = ref [] in
      let e = deep_eq env ctx sub f.fty (F.Field (F.Local 0, ci, fi)) (F.Field (F.Local 1, ci, fi)) in
      F.If (xp (F.PCmp F.Eq0) [ F.Local it; str f.fname ],
            [ F.If (xp F.PContains [ str f.fname; kb ], stmts_of sub @ [ F.If (e, [], no) ], no) ], []) in
    let body = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                 F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ ka ]; xp F.PLen [ kb ] ], no, []);
                 F.Assign (l, xp F.PListOf [ ka ]); F.Assign (k, int 0);
                 F.ListLoop (it, l, k, List.map check (layout c));
                 F.Return (Some (F.Bool true)) ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (ctx.n - 2) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KTdEq c ->
    (* the same keys, each with an equal value *)
    let ci = cls_index env c in
    let ka = F.Field (F.Local 0, ci, keys_slot c) and kb = F.Field (F.Local 1, ci, keys_slot c) in
    let no = [ F.Return (Some (F.Bool false)) ] in
    let n = ref 2 in
    let local () = let i = !n in incr n; i in
    let td_eq x y = xp F.PTruth [ F.X (F.XInvoke (mname env "__eq__"), [ x; y ]) ] in
    let check (f : field) =
      let fi = field_index c f in
      let x = F.Field (F.Local 0, ci, fi) and y = F.Field (F.Local 1, ci, fi) in
      let same = match f.fty with
        | TClass k when is_typeddict (canon k) -> [ F.If (td_eq x y, [], no) ]
        | TList (TClass k) when is_typeddict (canon k) ->
          (* a list of TypedDicts: element by element *)
          let lx = local () and ly = local () and i = local () in
          [ F.Assign (lx, x); F.Assign (ly, y);
            F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ F.Local lx ]; xp F.PLen [ F.Local ly ] ], no, []);
            F.Assign (i, int 0);
            F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ F.Local lx ] ],
                     [ F.If (td_eq (xp F.PGetItem [ F.Local lx; F.Local i ]) (xp F.PGetItem [ F.Local ly; F.Local i ]), [], no);
                       F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]) ]
        | t when user_eq t -> outside "a TypedDict's value with a user's =="
        | TInt
        | TFloat
        | TBool
        | TStr
        | TBytes
        | TByteArray
        | TArray _
        | TNone
        | TList _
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
        | TLiteral _ | TMaybe _ -> [ F.If (same_item x y, [], no) ] in
      F.If (xp F.PContains [ str f.fname; ka ],
            F.If (xp F.PContains [ str f.fname; kb ], [], no) :: same, []) in
    let checks = List.map check (layout c) in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (!n - 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ ka ]; xp F.PLen [ kb ] ], no, []) ]
              @ checks @ [ F.Return (Some (F.Bool true)) ] }
  | KDataRepr c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.drepr) (user_mro c) in
    let shown = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) data.dfields) (layout c) in
    let parts = List.concat (List.mapi (fun i (f : field) ->
        let v = if may_be_unset c f then checked_field env ctx pre (F.Local 0) c f else F.Field (F.Local 0, cls_index env c, field_index c f) in
        (if i > 0 then [ str ", " ] else []) @ [ str (pub c f.fname ^ "="); F.X (F.XShow true, [ v ]) ]) shown) in
    let rg = F.Global (reprs_global env) in
    let i = fresh ctx and r = fresh ctx in
    let body =
      [ F.Assign (i, int 0);
        F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ rg ] ],
                 [ F.If (xp F.PIs [ xp F.PGetItem [ rg; F.Local i ]; F.Local 0 ], [ F.Return (Some (str "...")) ], []);
                   F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]);
        F.ExprStmt (xp F.PAppend [ rg; F.Local 0 ]);
        F.Try (stmts_of pre @ [ F.Assign (r, F.Format ((xp F.PTypeName [ F.Local 0 ] :: str "(" :: parts) @ [ str ")" ])) ],
               [], [], [ F.ExprStmt (xp F.PPop [ rg ]) ]);
        F.Return (Some (F.Local r)) ] in
    { F.fparams = [ F.TNone ]; fextra = List.init (ctx.n - 1) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KDataEq c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.deq) (user_mro c) in
    let compared = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) data.dfields) (layout c) in
    let read sub o (f : field) = if may_be_unset c f then checked_field env ctx sub o c f else F.Field (o, cls_index env c, field_index c f) in
    (* CPython 3.13 on: True of the same object, whatever its fields' == say; then self.x == other.x and self.y == other.y ... *)
    let checks = List.concat_map (fun (f : field) ->
        let x = fresh ctx and y = fresh ctx in
        let sub = ref [] in
        let ax = read sub (F.Local 0) f in
        push sub (F.Assign (x, ax));
        let by = read sub (F.Local 1) f in
        push sub (F.Assign (y, by));
        let eq = match f.fty with
          (* (a NamedTuple is a tuple: its items are asked for the same object, or nan, first) *)
          | t when is_namedtuple c -> deep_eq env ctx sub t (F.Local x) (F.Local y)
          | TClass _ | TOptional (TClass _) when user_eq f.fty -> rich_eq env ctx sub ~ne:false f.fty f.fty (F.Local x) (F.Local y)
          | t when user_eq t -> deep_eq env ctx sub t (F.Local x) (F.Local y)
          | TInt
          | TFloat
          | TBool
          | TStr
          | TBytes
          | TByteArray
          | TArray _
          | TNone
          | TList _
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
          | TLiteral _ | TMaybe _ -> xp (F.PCmp F.Eq0) [ F.Local x; F.Local y ] in
        stmts_of sub @ [ F.If (eq, [], [ F.Return (Some (F.Bool false)) ]) ]) compared in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ F.Local 0 ]; xp F.PTypeName [ F.Local 1 ] ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (ctx.n - 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                F.If (same, stmts_of pre @ checks @ [ F.Return (Some (F.Bool true)) ],
                      [ F.Return (Some (xp F.PIs [ F.Local 0; F.Local 1 ])) ]) ] }
  | KDefault "__eq__" -> { F.fparams = [ F.TNone; F.TNone ]; fextra = []; fret = F.TNone; fbody = [ F.Return (Some (xp (F.PCmp F.Eq0) [ F.Local 0; F.Local 1 ])) ] }
  | KDefault _ ->
    (* not __eq__'s answer, a NotImplemented as it is *)
    { F.fparams = [ F.TNone; F.TNone ]; fextra = [ F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (2, F.X (F.XInvoke (mname env "__eq__"), [ F.Local 0; F.Local 1 ]));
                F.Return (Some (F.IfExp (has_declined (F.Local 2), F.Local 2, xp F.PNot [ F.Local 2 ]))) ] }
  | KPerm (f, perm) ->
    (* called with the arguments in the order given: calls f with them in parameter order *)
    let n = List.length perm in
    let args = List.init n (fun i -> F.Local (Option.get (index_of ( = ) i perm))) in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (F.Call (F.Func f, args))) ] }
  | KCtor (c, n, lead, targs) ->
    let ci = cls_index env c in
    let nf = List.length (layout c) + field_offset c in
    let off = field_offset c in
    let lay = Array.of_list (layout c) in
    let fields = List.init nf (fun i ->
        if i < off then (if is_exc_class c && i = 0 then xp F.PTuple [] else if is_exc_class c && i = tb_slot then F.None_ else xp F.PList [])
        else if may_be_unset c lay.(i - off) then unset_mark else F.None_) in
    let self = n in
    let args = List.init n (fun i -> F.Local i) in
    let init =
      match (try Some (init_fn ~targs env c) with Outside _ -> None) with
      | Some f ->
        (match lead with
         | Some k -> [ F.ExprStmt (xp F.PSetArgs [ F.Local self; xp F.PTuple (List.filteri (fun i _ -> i < k) args) ]) ]
         | None -> [])
        @ [ F.ExprStmt (F.Call (F.Func f, F.Local self :: args)) ]
      | None when is_exc_class c -> [ F.ExprStmt (xp F.PSetArgs [ F.Local self; xp F.PTuple args ]) ]
      | None -> if n = 0 then [] else outside "a class without __init__ called with arguments (%s)" c.cname in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = [ F.TNone ]; fret = F.TNone;
      fbody = (F.Assign (self, F.Call (F.Ctor (ci, 0), fields)) :: init) @ [ F.Return (Some (F.Local self)) ] }
  | KDcInit c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let params = Semantic.Decl.dc_init_params c in
    let pvars = List.map (fun (p : param) -> (p.pname, fresh ctx)) params in
    let ci = cls_index env c in
    let stores = List.concat_map (fun (f : field) ->
        if f.fopts.finitvar then []
        else match List.assoc_opt f.fname pvars with
          | Some i when f.fopts.finit -> set_field c ci (F.Local 0) (field_index c f) f.fname (F.Local i)
          | _ ->
            let d = match f.fopts.ffactory_x with Some x -> Some x | None -> f.fdefault in
            match d with
            | Some d ->
              let pre = ref [] in
              let e = expr env ctx pre d in
              let t = fresh ctx in
              (* init=False with a plain default: CPython's __init__ leaves it to the class
                 attribute (not in the object's __dict__); the slot holds its value *)
              if (not f.fopts.finit) && f.fopts.ffactory = None then stmts_of pre @ [ F.SetField (F.Local 0, ci, field_index c f, e) ]
              else stmts_of pre @ [ F.Assign (t, e) ] @ set_field c ci (F.Local 0) (field_index c f) f.fname (F.Local t)
            | None -> []) c.dfields in
    let nparams = List.length pvars + 1 in
    let post = match find_method c "__post_init__" with
      | Some m ->
        let initvars = List.filter_map (fun (f : field) -> if f.fopts.finitvar then Option.map (fun i -> F.Local i) (List.assoc_opt f.fname pvars) else None) c.dfields in
        [ F.ExprStmt (F.X (F.XInvoke (mname env m.mname), F.Local 0 :: initvars)) ]
      | None -> [] in
    { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = stores @ post }

(* -- the program ---------------------------------------------------------------------- *)

(* The methods the runtime calls by itself, by the object's class alone *)
let by_class = [ "__repr__"; "__str__"; "__format__"; "__eq__"; "__ne__"; "__hash__"; "__lt__"; "__bool__"; "__len__" ]

(* Such a method of a class with a constrained type parameter (Numeric's too), of which the compiler has a copy for each
   combination: an object here does not know its own, so the copies must do the same *)
let same_copies env (m : meth) =
  let copies = List.map (fun (ks, _) -> mono_m m ks) m.mmono in
  match List.sort_uniq Stdlib.compare (List.map (fun n -> translate env (KMeth n)) copies) with
  | [ _ ] -> List.hd copies
  | _ -> outside "%s of a constrained type parameter, called by the object's class" m.mname

let meta env (c : cls) : F.cmeta =
  let mro = user_mro c in
  (* the methods along the mro, the class's own last (overriding) *)
  let vt = Hashtbl.create 8 in
  List.iter (fun (k : cls) ->
      List.iter (fun (m : meth) ->
          if m.mhost = None && m.mname <> "__init__" && not (generated m) && m.mmono = [] && not (constrained_method m) then Hashtbl.replace vt (mname env m.mname) (fidx env (KMeth m))
          else if m.mhost = None && m.mmono <> [] && not (generated m) && List.mem m.mname by_class then
            Hashtbl.replace vt (mname env m.mname) (fidx env (KMeth (same_copies env m)))) k.methods;
      (* a dataclass's generated __repr__ replaces an inherited one *)
      if k.dataclass && k.drepr && not (List.exists (fun (m : meth) -> m.mname = "__repr__") k.methods) then Hashtbl.remove vt 1) (List.rev mro);
  if hierarchy_unset c || nests_itself c then begin
    if not (Hashtbl.mem vt 1) && List.exists (fun (k : cls) -> k.dataclass && k.drepr) mro then Hashtbl.replace vt 1 (fidx env (KDataRepr c));
  end;
  if is_typeddict c then begin
    Hashtbl.replace vt 1 (fidx env (KTdRepr c));
    Hashtbl.replace vt (mname env "__eq__") (fidx env (KTdEq c))
  end;
  (let eqn = mname env "__eq__" in
   if not (Hashtbl.mem vt eqn) && data_eq_custom c then Hashtbl.replace vt eqn (fidx env (KDataEq c)));
  List.iter (fun n -> let k = mname env n in if not (Hashtbl.mem vt k) then Hashtbl.replace vt k (fidx env (KDefault n))) [ "__eq__"; "__ne__" ];
  let xbase = match builtin_base c with Some b -> Some (xb b.cname) | None -> None in
  (* the nearest dataclass making the repr: the fields it shows *)
  let data = List.find_opt (fun (k : cls) -> k.dataclass && k.drepr) mro in
  let shown (f : field) = match data with
    | Some d -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) d.dfields
    | None -> false in
  (* (the repr of a NamedTuple in a class says its __name__, a dataclass's its __qualname__) *)
  { F.m_name = cps (if is_namedtuple c then Syntax.Nested.own_name c.cname else c.cname);
    m_fields = (if !track_order && not (is_exc_class c) then [ [] ] else [])
               @ List.map (fun (f : field) -> if shown f then cps (pub c f.fname) else []) (layout c)
               @ (if is_typeddict c then [ [] ] else []);
    m_data = data <> None;
    (* == from the fields: the nearest dataclass's generated __eq__ (where it does not compare
       them all, or the class has more, data_eq_custom writes it out: KDataEq) *)
    m_eq = List.exists (fun (k : cls) -> k.dataclass && k.deq) mro;
    m_tuple = is_namedtuple c || c.value;
    m_mro = List.map (cls_index env) mro;
    m_xbase = xbase;
    m_vt = Hashtbl.fold (fun k v acc -> (k, v) :: acc) vt [] }

(* -- a dump of the translation (SNAKEHEAD_INTERP_DUMP), for debugging ------------------- *)

let rec dump_e (e : F.expr) : string =
  let l es = String.concat ", " (List.map dump_e es) in
  match e with
  | F.Int n -> Z.to_string n
  | F.Bool b -> string_of_bool b
  | F.None_ -> "None"
  | F.Local i -> Printf.sprintf "l%d" i
  | F.Global g -> Printf.sprintf "g%d" g
  | F.Str s -> Printf.sprintf "%S" (Runtime.utf_8 s)
  | F.Call (F.Func f, es) -> Printf.sprintf "f%d(%s)" f (l es)
  | F.Call (F.Ctor (c, _), es) -> Printf.sprintf "C%d(%s)" c (l es)
  | F.Call (F.Virt (tbl, _), es) -> Printf.sprintf "v[%s](%s)" (String.concat "," (List.map (fun (c, f) -> Printf.sprintf "%d:f%d" c f) tbl)) (l es)
  | F.Field (o, _, i) -> Printf.sprintf "%s.%d" (dump_e o) i
  | F.And (a, b) -> Printf.sprintf "(%s and %s)" (dump_e a) (dump_e b)
  | F.Or (a, b) -> Printf.sprintf "(%s or %s)" (dump_e a) (dump_e b)
  | F.IfExp (c, a, b) -> Printf.sprintf "(%s if %s else %s)" (dump_e a) (dump_e c) (dump_e b)
  | F.ListLit (_, es) -> Printf.sprintf "[%s]" (l es)
  | F.Format es -> Printf.sprintf "fmt(%s)" (l es)
  | F.X (op, es) ->
    let o = match op with
      | F.XFloat f -> string_of_float f | F.XTuple -> "tuple" | F.XTupleGet i -> Printf.sprintf "item%d" i | F.XIsKind _ -> "iskind" | F.XAnyGet _ -> "anyget" | F.XDictNew _ -> "dictnew" | F.XDictGet -> "dictget" | F.XDictSet -> "dictset" | F.XDictHas -> "dicthas" | F.XDictLen -> "dictlen" | F.XDictKeys -> "dictkeys" | F.XPrim _ -> "prim" | F.XInvoke m -> Printf.sprintf "invoke%d" m
      | F.XCurExc -> "curexc" | F.XFn f -> Printf.sprintf "fn%d" f | F.XCallV -> "callv"
      | F.XShow r -> if r then "repr" else "str" | F.XRaise -> "raise" | F.XExc _ -> "exc" | F.XOpaque _ -> "opaque" in
    Printf.sprintf "%s(%s)" o (l es)
  | F.Arith _
  | F.Neg _
  | F.Not _
  | F.Compare _
  | F.IsNone _
  | F.NotNone _
  | F.Concat _
  | F.StrCompare _
  | F.Len _
  | F.Index _
  | F.Append _ -> "?"

let rec dump_s ind (s : F.stmt) : string =
  let b ss = String.concat "" (List.map (dump_s (ind ^ "  ")) ss) in
  let line x = ind ^ x ^ "
" in
  match s with
  | F.Assign (i, e) -> line (Printf.sprintf "l%d = %s" i (dump_e e))
  | F.SetField (o, _, i, e) -> line (Printf.sprintf "%s.%d = %s" (dump_e o) i (dump_e e))
  | F.ExprStmt e -> line (dump_e e)
  | F.If (c, a, e) -> line ("if " ^ dump_e c) ^ b a ^ line "else" ^ b e
  | F.While (c, a) -> line ("while " ^ dump_e c) ^ b a
  | F.ForRange (i, a, c, st, body) -> line (Printf.sprintf "for l%d in range(%s, %s, %s)" i (dump_e a) (dump_e c) (Z.to_string st)) ^ b body
  | F.ListLoop (x, t, k, body) -> line (Printf.sprintf "for l%d in l%d (l%d)" x t k) ^ b body
  | F.SetGlobal (g, e) -> line (Printf.sprintf "g%d = %s" g (dump_e e))
  | F.Print es -> line ("print " ^ String.concat ", " (List.map dump_e es))
  | F.Return e -> line ("return " ^ (match e with Some e -> dump_e e | None -> ""))
  | F.Try (body, hs, o, f) -> line "try" ^ b body ^ String.concat "" (List.map (fun (_, h) -> line "except" ^ b h) hs) ^ line "else" ^ b o ^ line "finally" ^ b f
  | F.Break -> line "break" | F.Continue -> line "continue" | F.Pass -> line "pass"
  | F.Raise _ -> line "raise const"
  | F.SetIndex _ -> line "setindex"

let contains s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  go 0

type outcome = Finished | Raised of string * int  (* the exception's text (stderr) and the exit status *)
  | Interrupted of string  (* an uncaught KeyboardInterrupt's text: the process ends as Ctrl+C ends it *)
  | Not_run of string

let run (p : program) : string * outcome =
  let buf = Buffer.create 256 in
  track_order := !Hir.program_reflects;
  (* __context__ (and sys.exception(), the exception being handled) is read only by name: a
     program without them needs no record *)
  sort_watch := List.exists (fun (m : module_) ->
      let n = String.length m.source and w = "key=" in
      let k = String.length w in
      let rec has i = i + k <= n && (String.sub m.source i k = w || has (i + 1)) in
      has 0) p.modules;
  uses_jobs := List.exists (fun (m : module_) ->
      let n = String.length m.source and w = "InterpreterPoolExecutor" in
      let k = String.length w in
      let rec has i = i + k <= n && (String.sub m.source i k = w || has (i + 1)) in
      has 0) p.modules;
  Hashtbl.reset mod_files;
  List.iter (fun (m : module_) -> Hashtbl.replace mod_files m.mod_name (m.file, Array.of_list (String.split_on_char '\n' m.source))) p.modules;
  tb_watch := List.exists (fun (m : module_) ->
      let src = String.lowercase_ascii m.source and w = "traceback" in
      let n = String.length src and k = String.length w in
      let rec has i = i + k <= n && (String.sub src i k = w || has (i + 1)) in
      not (Semantic.Stdmods.is_std_module m.mod_name) && has 0) p.modules;
  track_context := List.exists (fun (m : module_) ->
      let n = String.length m.source in
      let rec has w i = let k = String.length w in i + k <= n && (String.sub m.source i k = w || has w (i + 1)) in
      has "__context__" 0 || has "exception()" 0 || has "exc_info()" 0) p.modules
    || (* a bare raise outside an except clause: it raises the exception being handled then *)
    (let rec bare (b : stmt list) = List.exists (fun (s : stmt) ->
         match s.s with
         | Raise (None, None) -> true
         | Try (b, _, o, f) -> bare b || bare o || bare f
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
         | ForList _
         | ForIter _
         | Return _
         | Break
         | Continue
         | Pass
         | Raise _
         | With _
         | Yield _
         | YieldFrom _
         | Await _
         | SuperInit
         | BaseInit _ -> List.exists bare (sub_blocks s)) b in
     List.exists (fun (f : func) -> bare f.body) (program_funcs p)
     || List.exists (fun (c : cls) -> List.exists (fun (m : meth) -> bare m.mbody) c.methods) (program_classes p));
  scan_gen_locals ~root:p.root.mod_name (program_funcs p) (List.concat_map (fun (c : cls) -> c.methods) (program_classes p));
  let result =
    try
      let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
        | Some f -> Some f
        | None -> p.root.main in
      match entry with
      | None when not !host_on -> Not_run "the program has nothing to run"
      | main ->
        let classes = List.filter (fun (c : cls) -> not c.cbuiltin && (c.chost = None || !host_on) && c.origin = None) (program_classes p) in
        (* replayed, the stubs' classes too: their objects are proxies, numbered as the trace's *)
        let classes = if not !host_on then classes
          else List.rev (List.filter (fun (c : cls) -> c.chost <> None && not (is_exc_class c) && not (List.memq c classes)) !all_classes) @ classes in
        host_funcs_of := program_funcs p;
        host_classes_of := classes;
        let env = { classes; guards = []; keys = []; funcs = []; todo = []; next = 0; globals = Hashtbl.create 16; mnames = Hashtbl.create 16; enums = [] } in
        ignore (mname env "__str__");
        ignore (mname env "__repr__");
        (* a program whose main is the host's (replayed): the host from the start *)
        let start = match main with Some main -> fidx env (KFunc main) | None -> fidx env (KHostLoop true) in
        let metas = List.map (meta env) classes in
        let rec drain () =
          match env.todo with
          | [] -> ()
          | (k, i) :: r ->
            env.todo <- r;
            env.funcs <- (i, translate env k) :: env.funcs;
            drain () in
        drain ();
        (* the Enums used: their classes' metas (str, repr, the default == and != by identity) *)
        let enum_metas = List.mapi (fun i (e, _) ->
            let ci = List.length classes + i in
            let vt = [ (0, (match e.estr with Some f -> fidx env (KFunc f) | None -> fidx env (KEnumStr e)));
                       (1, (match e.erepr with Some f -> fidx env (KFunc f) | None -> fidx env (KEnumRepr e)));
                       (mname env "__eq__", fidx env (KDefault "__eq__")); (mname env "__ne__", fidx env (KDefault "__ne__")) ] in
            { F.m_name = cps e.ename; m_fields = [ cps "name"; cps "value" ]; m_data = false; m_eq = false; m_tuple = false; m_mro = [ ci ]; m_xbase = None; m_vt = vt })
            env.enums in
        drain ();
        let enum_inits = List.mapi (fun i (e, _) ->
            let ci = List.length classes + i in
            F.SetGlobal (enum_global env ci,
                         F.ListLit (F.TNone, List.map (fun (n, v) ->
                             F.Call (F.Ctor (ci, 0), [ str n; (match v with EInt k -> F.Int (Z.of_int64 k) | EStr t -> str t) ])) e.members)))
            env.enums
          @ List.concat (List.mapi (fun i (e, _) ->
              if not (is_flag e) then [] else
              let ci = List.length classes + i in
              let d = F.Global (flags_global env ci) in
              F.SetGlobal (flags_global env ci, xp F.PDict [])
              :: List.mapi (fun k _ -> F.ExprStmt (xp F.PSetDefault [ d; F.Int (flag_value e k); xp F.PGetItem [ F.Global (enum_global env ci); int k ] ])) e.members)
              env.enums) in
        (* the entry: the depth and the initialisations' flags set, then the start *)
        let d = depth_global env in
        let entry = env.next in
        env.next <- entry + 1;
        (* the program's end: the frames an uncaught exception's traceback kept (the innermost
           first), then the first module's variables in the order it first assigned them, each
           owned generator still suspended closed, as CPython's finalisation clears them *)
        let ectx = new_ctx None in
        let any_owned = Hashtbl.fold (fun _ ok a -> a || ok) owned_gens false in
        let host_inits =
          if not !host_on then []
          else [ F.SetGlobal (trace_global env, F.ListLit (F.TNone, List.map host_event_expr !host_events));
                 F.SetGlobal (tpos_global env, int 0); F.SetGlobal (objs_global env, F.ListLit (F.TNone, []));
                 F.SetGlobal (count_global env, int 0); F.SetGlobal (unseen_global env, F.ListLit (F.TNone, []));
                 F.SetGlobal (cbexc_global env, F.None_); F.SetGlobal (sp_global env, int 0) ] in
        let host_rest = if !host_on then [ F.ExprStmt (F.Call (F.Func (fidx env (KHostLoop true)), [])) ] else [] in
        let run_start =
          if not any_owned then [ F.ExprStmt (F.Call (F.Func start, [])) ] @ host_rest
          else begin
            let pg = pending_global env in
            let globals_end = on_owned env ectx (List.map fst !owned_globals) (close_if_live ectx) in
            let e = fresh ectx and it = fresh ectx and src = fresh ectx and k = fresh ectx in
            [ F.SetGlobal (pg, F.ListLit (F.TNone, [])) ]
            @ List.map (fun ((v : var), _) -> F.SetGlobal (global env v, F.None_)) !owned_globals
            @ [ F.Try ([ F.ExprStmt (F.Call (F.Func start, [])) ],
                       [ ([ xb "BaseException" ],
                          [ F.Assign (e, F.X (F.XCurExc, []));
                            F.Assign (src, xp F.PListOf [ F.Global pg ]);
                            F.Assign (k, int 0);
                            F.ListLoop (it, src, k,
                                        [ F.If (xp F.PIs [ xp F.PGetItem [ F.Local it; int 0 ]; F.Local e ],
                                                close_if_live ectx (xp F.PGetItem [ F.Local it; int 1 ]), []) ]) ]
                          @ globals_end @ [ raise_ (F.Local e) ]) ], [], []) ]
            @ globals_end
          end in
        env.funcs <- (entry, { F.fparams = []; fextra = List.init ectx.n (fun _ -> F.TNone); fret = F.TNone;
                               fbody = F.SetGlobal (d, int 0) :: List.map (fun (_, g) -> F.SetGlobal (g, F.Bool false)) env.guards
                                       @ enum_inits @ [ F.SetGlobal (causes_global env, xp F.PDict []); F.SetGlobal (notes_global env, xp F.PDict []); F.SetGlobal (clock_global env, int 0); F.SetGlobal (htab_global env, xp F.PDict []);
                                               F.SetGlobal (mt_global env, F.ListLit (F.TNone, [])); F.SetGlobal (mti_global env, int (-1));
                                               F.SetGlobal (reprs_global env, F.ListLit (F.TNone, [])) ]
                                       @ (if !uses_jobs then [ F.SetGlobal (injob_global env, int 0) ] else [])
                                       @ (if !sort_watch then [ F.SetGlobal (sorting_global env, F.None_); F.SetGlobal (grown_global env, F.Bool false) ] else [])
                                       @ (if !track_context then [ F.SetGlobal (handling_global env, xp F.PList []);
                                                                  F.SetGlobal (contexts_global env, xp F.PDict []) ] else [])
                                       @ host_inits @ run_start }) :: env.funcs;
        drain ();
        let fp = { F.classes = List.map (fun (c : cls) -> List.init (slots c) (fun _ -> F.TNone)) classes
                               @ List.map (fun _ -> [ F.TNone; F.TNone ]) env.enums;
                   funcs = List.init env.next (fun i -> List.assoc i env.funcs); meta = metas @ enum_metas; rt = Runtime.runtime } in
        if Sys.getenv_opt "SNAKEHEAD_INTERP_DUMP" <> None then
          List.iteri (fun i (f : F.func) ->
              prerr_string (Printf.sprintf "f%d(%d params, %d locals):
%s" i (List.length f.fparams) (List.length f.fextra)
                              (String.concat "" (List.map (dump_s "  ") f.fbody)))) fp.funcs;
        let printed (h : F.heap) =
          List.iter (fun vs -> List.iter (fun v -> match F.text v with Some s -> Buffer.add_string buf (Runtime.utf_8_out s) | None -> ()) vs) (List.rev h.out) in
        let left_in_try (h : F.heap) =
          List.exists (fun (o : F.obj) -> match[@warning "-4"] o with
              | F.OList _, F.VFun (f, _) :: F.VInt k :: _ ->
                (match Hashtbl.find_opt gen_try_table f with
                 | Some ks ->
                   let left = List.mem (Z.to_int k) ks in
                   if left && Sys.getenv_opt "SNAKEHEAD_INTERP_DUMP" <> None then
                     prerr_endline (Printf.sprintf "left suspended: f%d at %s" f (Z.to_string k));
                   left
                 | None -> false)
              | _ -> false) (List.map (fun (t, v) -> (t, F.vlist v)) (F.vlist h.F.ostore)) in
        let closed_late = Not_run "a generator left suspended inside a try (CPython runs its handlers or finally when it is collected)" in
        (match F.call fp F.no_opq max_int entry [] F.empty_heap with
         | F.Ok (_, h) when left_in_try h -> closed_late
         | F.Exn (_, h) when left_in_try h -> closed_late
         | F.Ok (_, h) -> printed h; Finished
         | F.Exn (x, h) ->
           printed h;
           let v, h = F.exc_value x h in
           let name = Runtime.utf_8 (F.type_name fp h v) in
           let text = match[@warning "-4"] F.show fp F.no_opq max_int false v h with F.Ok (s, _) -> Runtime.utf_8 s | _ -> "" in
           let mro = F.exc_mro x in
           if List.exists (fun e -> e = xb "KeyboardInterrupt") mro then
             Interrupted ("Traceback (most recent call last):\n" ^ name ^ (if text = "" then "" else ": " ^ text))
           else if name = "SystemExit" then
             let args = match F.exc_args h v with Some a -> a | None -> [] in
             (match[@warning "-4"] args with
              | [] | [ F.VNone ] -> Raised ("", 0)
              | [ F.VInt n ] -> Raised ("", Z.to_int n)
              | [ F.VBool b ] -> Raised ("", if b then 1 else 0)
              | _ -> Raised (text, 1))
           else Raised ("Traceback (most recent call last):\n" ^ name ^ (if text = "" then "" else ": " ^ text), 1)
         | F.Halt (m, h) ->
           (* a fatal error: what was printed, its report, status 1, no handler or finally run *)
           printed h;
           Raised ((match F.text (F.VStr m) with Some t -> Runtime.utf_8 t | None -> "Fatal error"), 1)
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck: the interpreter met a value it cannot use here")
    with
    | Outside why -> Not_run why
    | Invalid_argument m when contains m "Unicode scalar" ->
      (* a lone surrogate printed: CPython's UnicodeEncodeError at that print *)
      Buffer.clear buf; Not_run "a str with a lone surrogate printed" in
  (Buffer.contents buf, result)
