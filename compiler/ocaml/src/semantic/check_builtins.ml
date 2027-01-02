(* SPDX-License-Identifier: MIT *)
(* Checking calls of the built-in functions: print(), len(), isinstance(), type() and the others. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_arguments
open Check_attributes
open Check_reflection
open Check_text
open Check_operators
open Check_iterators
open Check_containers
open Check_comparisons
module A = H1.Tree

(* Python's built-in functions and exceptions the subset does not have: named in the message
   of a call of one, rather than "unknown function" *)
let python_builtin_functions =
  [ "aiter"; "anext"; "ascii"; "breakpoint"; "callable"; "classmethod";
    "compile"; "complex"; "delattr"; "dir"; "globals"; "hasattr"; "help"; "input"; "locals";
    "memoryview"; "object"; "open"; "property"; "slice"; "staticmethod"; "vars" ]

let python_builtin_exceptions = [ "BaseExceptionGroup"; "ExceptionGroup" ]

(* divmod(a, b): (a // b, a % b) of ints, or of floats where either is a float *)
let builtin_divmod fs loc (args : A.expr list) (kws : A.keyword list) =
  match simple_args fs loc "divmod" args kws 2 with
  | [ a; ({ ty = TClass cb; _ } as b) ] when Dunders.find b.ty "__rdivmod__" <> None && a.ty <> TAny && not (equal_ty a.ty b.ty) -> (
    (* (as reflected_binop: a's __divmod__ where it has one that takes b, else b's __rdivmod__) *)
    let attempt f = try Ok (f ()) with Syntax.Diag.Error _ as e -> Error e in
    Dunders.check_first loc a.ty b.ty "__divmod__" "__rdivmod__";
    let right () = dunder_of fs loc b cb "__rdivmod__" [ (loc, unwiden a) ] ~order:[ 1; 0 ] in
    match (a.ty, Dunders.find a.ty "__divmod__") with
    | TClass ca, Some own -> (
      let mine = own :: List.map snd (Dunders.own_below ca "__divmod__") in
      match attempt (fun () -> Option.get (special_result fs loc a [ "__divmod__" ] [ b ] None)) with
      | Ok r when not (List.exists Dunders.declines mine) -> r
      | Error _ when Stdmods.is_std_module own.mcls.cmod && List.length mine = 1 -> right ()
      | Error e when not (List.exists Dunders.declines mine) -> raise e
      | _ -> error loc "divmod() where both classes may have a method for it (__divmod__, __rdivmod__) is not supported yet")
    | _ -> right ())
  | [ ({ ty = TClass _; _ } as a); b ] when Dunders.find a.ty "__divmod__" <> None ->
    Option.get (special_result fs loc a [ "__divmod__" ] [ b ] None)
  | [ a; b ] -> (
    let a = enum_as_value a and b = enum_as_value b in
    match (a.ty, b.ty) with
    | TInt, TInt -> call_builtin (DivMod TInt) (TTuple [ TInt; TInt ]) loc [ a; b ]
    | (TInt | TFloat), (TInt | TFloat) ->
      call_builtin (DivMod TFloat) (TTuple [ TFloat; TFloat ]) loc [ float_of a.loc a; float_of b.loc b ]
    | _ -> error loc "divmod() of %s and %s is not supported (of ints and floats it is)" (ty_name a.ty) (ty_name b.ty))
  | _ -> assert false

(* format(x) and format(x, spec): as the f-string f"{x:spec}" formats it; a spec that is not a
   literal is read when the program runs *)
let builtin_format fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "format() takes its arguments by position here";
  match args with
  | [ a; ({ desc; _ } as spec) ] when dynamic_now () && (match desc with A.Constant (A.Str _) -> false | _ -> true) ->
    dyn_to loc ~target:TStr (dyn "builtin:format" TAny loc (List.map (fun e -> as_bound (check_any fs e)) [ a; spec ]))
  | [ a ] -> mk (Format [ format_field loc (as_bound (check_any fs a)) 0 `None ]) TStr loc
  | [ a; { desc = A.Constant (A.Str s); _ } ] ->
    let x = as_bound (check_any fs a) in
    mk (Format [ format_field loc x 0 (if s = "" then `None else `Lit s) ]) TStr loc
  | [ a; spec ] ->
    let x = as_bound (check_any fs a) in
    let s = check_expr fs spec in
    if s.ty <> TStr then error spec.loc "format()'s spec must be a str, not a %s" (ty_name s.ty);
    mk (Format [ format_field loc x 0 (`Dyn [ format_field spec.loc s 0 `None ]) ]) TStr loc
  | _ -> error loc "format() takes a value and maybe a spec"

(* hash(x) as CPython 3.14 gives it (64 bits): of an int, a float, a bool, a str, a tuple of
   those, a frozenset of those, an Enum member, an object by its own __hash__ *)
let builtin_hash fs loc (args : A.expr list) (kws : A.keyword list) =
  let x = match simple_args fs loc "hash" args kws 1 with [ x ] -> x | _ -> assert false in
  let rec ok = function
    | TInt | TFloat | TBool | TStr -> true
    | TTuple ts -> List.for_all ok ts
    | TFrozenSet t -> ok t
    | _ -> false in
  match x.ty with
  | _ when (match fixed_int_of x with Some k -> past_int k | None -> false) ->
    (* the u64 itself, above 2**63 - 1 too *)
    let f = if fixed_int_of x = Some I64 then "snakehead::hash_i64" else "snakehead::hash_u64" in
    call_rt (runtime ~allocates:nothing (CFunc f)) TInt loc [ unwiden x ]
  | TEnum { ekind = EPlain; _ } ->
    (* Enum.__hash__ is the hash of the member's name *)
    call_builtin (Hash TStr) TInt loc [ call_builtin EnumName TStr loc [ x ] ]
  | TEnum { ekind = EIntEnum | EStrEnum; _ } ->
    (* int's or str's own __hash__, of the value *)
    let v = enum_as_value x in
    call_builtin (Hash v.ty) TInt loc [ v ]
  | TClass c when !typed_only && may_lose_hash c -> error loc "whether a %s has a __hash__ is known only when it runs" c.cname
  | TClass c when find_method c "__hash__" <> None ->
    (* its own __hash__, -1 made -2 as CPython makes it *)
    let h = mk (Call (Method (Option.get (find_method c "__hash__")), [ x ], [ 0 ])) TInt loc in
    call_rt (runtime ~allocates:nothing (CFunc "snakehead::hash_result")) TInt loc [ h ]
  | TBytes -> call_builtin (Hash TBytes) TInt loc [ x ]
  | TByteArray -> error loc "a bytearray is unhashable (CPython: TypeError: unhashable type: 'bytearray'): hash bytes(b)"
  | t when ok t -> call_builtin (Hash t) TInt loc [ x ]
  | TVar n when (match bound_of n with Some (TConstraints _) -> false | _ -> true) ->
    call_builtin (Hash x.ty) TInt loc [ x ]   (* (of what types: Passes.hashed_type_args; of a list of types, checked once for each) *)
  | t -> error loc "hash() of a %s is not supported yet" (ty_name t)

(* id(x): the identity of a value that is a heap object, as `is` compares it (SPEC.md 3.6 N9): an
   object of a class (not a value struct), a list, a dict, a set or a bytearray; the collector's
   identity number of it (snakehead::gc::identity, not its address, so that a collector that moves
   objects keeps it), which stays the object's for its life, as CPython's id() does. A value that is no heap object here
   (an int, a float, a str, a tuple, a value struct) is not supported yet. *)
let builtin_id fs loc (args : A.expr list) (kws : A.keyword list) =
  let x = match simple_args fs loc "id" args kws 1 with [ x ] -> x | _ -> assert false in
  let x = as_bound x in
  (match x.ty with
   | TClass c when identity_class x.ty <> None && not (is_namedtuple c) -> ()
   | TList _ | TDict _ | TSet _ | TByteArray | TArray _ -> ()
   | TOptional _ -> error loc "id() of a value that may be None is not supported yet: test `is not None` first"
   | t -> error loc "id() of %s is not supported yet: only of a value with an identity of its own, as `is` compares (an object, a list, a dict, a set, a bytearray)" (ty_name t));
  call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::id_of")) TInt loc [ x ]

(* isinstance(x, D) of an object x of static class [c] (or None): D a subclass of c, tested
   on x's descriptor (InstanceOf), which narrows x to D where it holds; D = c (or a base) of an
   optional x, `x is not None`. *)
let instance_of fs loc (x : expr) (c : cls) (t : A.expr) =
  let c = unself c in
  let d = match t.A.desc with
    | A.Name (n, _) -> (
      match global_of fs n with
      | Some (GClass d) when lookup_local fs n = None -> d
      (* (at the call: the class may be a member of a union that a name stands for, written elsewhere) *)
      | _ -> error (if mixed_mod () then loc else t.A.loc) "isinstance() of a %s with %s: a class is expected" (ty_name x.ty) n)
    | _ -> error t.A.loc "isinstance() of a %s takes a class (or a tuple of classes) here" (ty_name x.ty) in
  (* (an Exception that is a BaseExceptionGroup is an ExceptionGroup, or of a class below it) *)
  let d = if is_base_group d && List.exists is_exception (c :: strict_ancestors c) then List.find is_group d.subclasses
    else if is_base_group c && is_exception d then List.find is_group c.subclasses else d in
  (* a generic class: any instance of it (Box[int], Box[str]) is one, by the class it was made
     from; nothing says which, so it narrows nothing (mypy: Box[Any]) *)
  let subclass c d = if d.tparams = [] then subclass c d else List.exists (fun a -> generic_of a == d) (c :: strict_ancestors c) in
  if d.value then error t.A.loc "isinstance() with the value dataclass %s: an object of %s is never one" d.cname c.cname;
  if (not (Hir.subclass c d || Hir.subclass d c || subclass c d)) && derives d c && (c.tparams <> [] || List.exists has_type_var c.targs) then
    error t.A.loc "isinstance() of a %s with %s, a class deriving from an instance of %s, is not supported yet where its type arguments are type parameters"
      (ty_name x.ty) d.cname (generic_of c).cname;
  if is_protocol c then mk (InstanceOf (x, d)) TBool loc   (* the object it was made from (Cnames.object_of) *)
  else if subclass c d then mk (IsNone (x, false)) TBool loc   (* an optional x: anything but None is one *)
  else if subclass d c then mk (InstanceOf (x, d)) TBool loc
  (* a generic class below c's (class Sub[T, U](Base[T]) of a Base[int]): the object may be of an instance of it *)
  else if d.tparams <> [] && derives d c then mk (InstanceOf (x, d)) TBool loc
  else if plain_read x then mk (Bool false) TBool loc   (* unrelated classes: single inheritance, no object is both *)
  else error t.A.loc "isinstance() of a %s with %s, which does not derive from it: always false" (ty_name x.ty) d.cname

(* Whether the type named [n] in an isinstance() is the union member [m] *)
let isinstance_names fs n (m : ty) =
  match (n, m) with
  | "int", TInt | "float", TFloat | "bool", TBool | "str", TStr | "bytes", TBytes | "bytearray", TByteArray
  | "list", TList _ | "dict", TDict _ | "set", TSet _ | "frozenset", TFrozenSet _ | "tuple", (TTuple _ | TTupleOf _) -> true
  (* a bool is an int, as a member of an IntEnum is; one of a StrEnum is a str *)
  | "int", TBool -> true
  | "int", TEnum { ekind = EIntEnum | EIntFlag; _ } | "str", TEnum { ekind = EStrEnum; _ } -> true
  | "int", TClass c when Dynamic.is_enum_of "IntEnum" c -> true
  | "str", TClass c when Dynamic.is_enum_of "StrEnum" c -> true
  | _, TClass c -> (match global_of fs n with Some (GClass d) -> d == generic_of c | _ -> false)
  | _, TEnum en -> (match global_of fs n with Some (GEnum e') -> e' == en | _ -> false)
  | _ -> false

let isinstance_one fs loc (a : A.expr) (t : A.expr) =
    let x = check_expr fs a in
    (* (what an assignment alone tells of x is not what the test asks: `v = 5`, isinstance(v, int)) *)
    (* (nor what a test found before a call that may have changed the field) *)
    let x = if assigned_read fs x <> None || not (still_so fs x) then whole x else x in
    (* a union narrowed to one member, asked for another (`v = 5`, then isinstance(v, str)): the
       union asked, which says no *)
    let x = match x.ty, whole x, t.A.desc with
      | (TInt | TFloat | TBool | TStr | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TClass _ | TEnum _), ({ ty = TUnion ts; _ } as u), A.Name (n, _)
        when not (isinstance_names fs n x.ty)
             && (match x.ty with TClass c -> (match global_of fs n with Some (GClass d) -> not (subclass d (generic_of c) || subclass (generic_of c) d) | _ -> true) | _ -> true)
             && List.exists (isinstance_names fs n) ts -> u
      | _ -> x in
    let same_class = match (x.ty, t.A.desc) with
      | TClass c, A.Name (n, _) -> (
        match Hashtbl.find_opt fs.menv.globals n with
        | Some (GClass d) -> lookup_local fs n = None && subclass c d
        | _ -> false)
      | _ -> false in
    (* an Any narrowed already (`isinstance(x, int) and not isinstance(x, bool)`): its box *)
    let x = match x.e with Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y | _ -> x in
    (* a typed value of dynamic code (a display, a str method's result): as an Any *)
    let x = match x.ty with
      | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList _ | TTuple _ | TTupleOf _ | TDict _ when dyn_boxable [ x ] -> to_any x.loc x
      | _ -> x in
    (match t.A.desc with
     | A.Name (n, _) when (match global_of fs n with Some (GClass p) -> is_protocol p || Hashtbl.mem Syntax.Dyn_protocols.names (p.cmod, p.cname) | _ -> false) ->
       error t.A.loc "isinstance() with a Protocol is not supported: it would need the members at run time (Protocols are checked when compiling)"
     | A.Name (n, _) when (match global_of fs n with Some (GClass p) -> is_typeddict p | _ -> false) ->
       error t.A.loc "isinstance() with a TypedDict is not allowed (CPython raises TypeError): it is a dict at run time"
     | _ -> ());
    (match x.ty with
     | TClass c | TOptional (TClass c) when is_typeddict c ->
       error a.loc "isinstance() of a TypedDict is not supported: it is a dict at run time, of a type known when compiling"
     | _ -> ());
    (* `isinstance(other, P)` where other is a P (__eq__'s `other: object`): true *)
    if same_class && plain_read x then always (mk (Bool true) TBool loc) x
    else if same_class then (
      match x.ty with
      | TClass { value = false; _ } -> mk (IsNone (x, false)) TBool loc   (* evaluated, and never None *)
      | TClass _ ->
        (* a value: evaluated into a hidden local, then True *)
        let hidden name t = let v = new_var name t in Hashtbl.replace fs.local_names name (); Hashtbl.replace fs.vars name v; v in
        let held = hidden (Hidden.taken loc) x.ty in
        let first = mk_stmt (Assign (held, x)) loc in
        let res = hidden (Hidden.taken_items loc) TBool in
        mk (Comp ([ first; mk_stmt (Assign (res, mk (Bool true) TBool loc)) loc ], res)) TBool loc
      | _ -> error a.loc "isinstance() of a %s, always true, is supported on a name or a field yet" (ty_name x.ty))
    else if x.ty = TAny then begin
      (* an Any: which type its box holds (its descriptor), and the type it narrows to *)
      let nt = match t.A.desc with
        | A.Name ("int", _) -> TInt
        | A.Name ("float", _) -> TFloat
        | A.Name ("bool", _) -> TBool
        | A.Name ("str", _) -> TStr
        | A.Name ("list", _) -> TList TAny
        | A.Name ("dict", _) -> TDict (TStr, TAny)
        | A.Name ("bytes", _) when builtin_name fs "bytes" && not (dynamic_now ()) -> TBytes
        | A.Name ("bytearray", _) when builtin_name fs "bytearray" && not (dynamic_now ()) -> TByteArray
        | A.Name ("tuple", _) when builtin_name fs "tuple" && not (dynamic_now ()) -> TTupleOf TAny
        | A.Name (n, _) when (match global_of fs n with Some (GClass _) -> true | _ -> false) -> (
          let c = match global_of fs n with Some (GClass c) -> c | _ -> assert false in
          match unboxable (TClass c) with
          | Some why -> error t.A.loc "isinstance() of an Any with %s: %s" n why
          | None -> TClass c)
        (* a member that dynamic code has given (Enum_twins) *)
        | A.Name (n, _) when (match global_of fs n with Some (GEnum en) -> Enum_twins.has_twin en | _ -> false) ->
          (match global_of fs n with Some (GEnum en) -> TEnum en | _ -> assert false)
        | A.Name ((("tuple" | "object" | "range" | "type" | "set" | "frozenset" | "bytes" | "bytearray") as n), _) when dynamic_now () && builtin_name fs n -> TNone
        | _ -> error t.A.loc "isinstance() of an Any takes int, float, bool, str, bytes, bytearray, list, dict, tuple or a class here" in
      match t.A.desc with
      | A.Name (n, _) when nt = TNone -> dyn "builtin:isinstance_builtin" TBool loc [ x; mk (Str n) TStr loc ]
      | _ -> call_builtin (AnyIs nt) TBool loc [ x ]
    end else
    match x.ty with
    | TClass c | TOptional (TClass c) when not c.value -> instance_of fs loc x c t
    | _ ->
    let asked = match t.A.desc with A.Name (n, _) -> (match global_of fs n with Some (GClass d) when d.tparams = [] -> Some d | _ -> None) | _ -> None in
    (* a class that members lie below holds of each of those, where none lies above it *)
    let of_below = match asked, x.ty with
      | Some d, TUnion ts -> not (List.exists (function TClass c -> generic_of c != d && subclass d (generic_of c) | _ -> false) ts)
      | _ -> false in
    let matches (m : ty) = match t.A.desc with
      | A.Name (n, _) -> isinstance_names fs n m || (of_below && match asked, m with Some d, TClass c -> subclass (generic_of c) d | _ -> false)
      | _ -> false in
    let ts = match x.ty with
      | TUnion ts -> ts
      (* a value already of that type (a union narrowed to it: a match statement's literal
         pattern after `case int():`): true, as mypy reads it *)
      | ty when matches ty && plain_read x -> []
      | ty -> error a.loc "isinstance() is supported only on an object or a union yet (this is %s)" (ty_name ty) in
    if ts = [] then always (mk (Bool true) TBool loc) x else
    (match List.filter_map (fun (i, m) -> if matches m then Some i else None) (List.mapi (fun i m -> (i, m)) ts) with
     | [ k ] ->
       (match List.nth ts k with TClass c -> may_be_hidden t.A.loc ts c | _ -> ());
       mk (IsInstance (x, k)) TBool loc
     | _ :: _ :: _ as ks ->
       (* several instances of a generic class (Box[int] | Box[str]), an int and an IntEnum: any of them *)
       if not (plain_read x) then error a.loc "isinstance() of a %s with a type that several of its members are of is supported on a name or a field yet" (ty_name x.ty);
       mk (Or (List.map (fun k -> mk (IsInstance (x, k)) TBool loc) ks)) TBool loc
     | [] ->
       (* a subclass of a member class (isinstance(v, B) of an `A | int`, B derived from A): the
          member, then the object's class (Narrow.narrowings narrows v to B where both hold) *)
       let d = match t.A.desc with A.Name (n, _) -> (match global_of fs n with Some (GClass d) when not d.value && d.tparams = [] -> Some d | _ -> None) | _ -> None in
       let above = match d with
         | Some d -> List.filter_map (fun (i, m) -> match m with TClass c when not c.value && subclass d (generic_of c) -> Some (i, c) | _ -> None)
                       (List.mapi (fun i m -> (i, m)) ts)
         | None -> [] in
       match d, above with
       | Some d, [ (k, c) ] when plain_read x ->
         may_be_hidden t.A.loc ts c;
         mk (And [ mk (IsInstance (x, k)) TBool loc; mk (InstanceOf (mk (UnionGet (x, k)) (TClass c) loc, d)) TBool loc ]) TBool loc
       | Some _, [ _ ] -> error a.loc "isinstance() of a %s with a subclass of a member is supported on a name or a field yet" (ty_name x.ty)
       | Some _, _ :: _ :: _ -> error t.A.loc "isinstance() of a %s with a class derived from several of its members is not supported yet" (ty_name x.ty)
       | _ -> error t.A.loc "isinstance() with a type that is not a member of %s" (ty_name x.ty))

let rec builtin_isinstance fs loc (args : A.expr list) (kws : A.keyword list) =
  match (args, kws) with
  (* isinstance(x, A | B) *)
  | [ a; ({ desc = A.BinOp (_, A.BitOr, _); _ } as t) ], [] ->
    let rec leaves (t : A.expr) = match t.desc with A.BinOp (l, A.BitOr, r) -> leaves l @ leaves r | _ -> [ t ] in
    builtin_isinstance fs loc [ a; { t with desc = A.Tuple (leaves t) } ] kws
  (* None in such a union, and types.NoneType *)
  | [ a; t ], [] when (match t.desc with A.Constant A.None_ -> true | A.Name ("NoneType", _) -> global_of fs "NoneType" = Some (GTyping "NoneType") | _ -> false) ->
    check_expr fs (A.mk (A.Compare (a, [ A.Is ], [ A.mk (A.Constant A.None_) t.loc ])) loc)
  (* (dynamic code's x may be any expression: into a local first) *)
  | [ a; ({ desc = A.Tuple (_ :: _); _ } as t) ], []
    when dynamic_now () && walrus_name a == a && (match (whole (check_expr fs a)).e with
        | Local _ | Const _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> false | _ -> true) ->
    bind_first ~always:true fs "asked" a.loc (check_expr fs a) (function
        | { e = Local v; _ } -> builtin_isinstance fs loc [ a_name v.vname a.loc; t ] kws
        | _ -> assert false)
  | [ a; { desc = A.Tuple types; loc = tloc } ], [] ->
    (* isinstance(x, (A, B)): one test per type, on x read once each *)
    let x = check_expr fs a in
    (match (whole x).e with
     | Local _ | Field ({ e = Local _ | Self; _ }, _, _) -> ()
     | Comp _ when walrus_name a != a -> ()   (* the name, after the first test *)
     | _ when dynamic_now () -> ()   (* read again for each type *)
     | _ -> error a.loc "isinstance() with a tuple of types is supported on a local or a field yet");
    if types = [] then error tloc "isinstance() with an empty tuple is not supported";
    (* a str or a bytes that is no member of the union: never, beside one that is (the body checked
       for T = str asks isinstance(x, (str, bytes)) of a `T | Callable[...]`) *)
    let types =
      let named n (t : A.expr) = A.is_name n t && builtin_name fs n in
      let absent t = match x.ty with
        | TUnion ts ->
          (named "str" t && not (List.exists (function TStr | TEnum _ | TLiteral _ -> true | _ -> false) ts))
          || (named "bytes" t && not (List.mem TBytes ts)) || (named "bytearray" t && not (List.mem TByteArray ts))
        | _ -> false in
      match List.filter (fun t -> not (absent t)) types with [] -> types | ts -> ts in
    let tests = List.mapi (fun i t ->
        check_expr fs (A.mk (A.Call (a_name (own_builtin fs "isinstance") loc, [ (if i = 0 then a else walrus_name a); t ], [])) loc)) types in
    mk (Or tests) TBool loc
  | [ a; { desc = A.Constant (A.Str "<sequence>"); _ } ], [] when dynamic_now () ->   (* (sequence_pattern's: a range, a deque) *)
    dyn "builtin:isinstance_builtin" TBool loc [ as_bound (check_expr fs a); mk (Str "<sequence>") TStr loc ]
  | [ a; t ], [] when dynamic_now () && (match t.desc with
      | A.Name ("cls", _) when lookup_local fs "cls" = None && global_of fs "cls" = None -> true   (* (a class method's) *)
      | A.Name (n, _) -> not (builtin_name fs n || (lookup_local fs n = None && match global_of fs n with
          | Some (GClass c) -> not (Hashtbl.mem Syntax.Dyn_protocols.names (c.cmod, c.cname))
          | Some (GEnum _ | GTyping _) -> true
          | _ -> false))
      | A.Tuple _ -> false
      | _ -> true) ->
    (* the types known when it runs *)
    dyn "builtin:isinstance" TBool loc [ as_bound (check_any fs a); as_bound (check_any fs t) ]
  (* (a defaultdict is a dict too, by its class, and a NamedTuple a tuple: the runtime's question) *)
  | [ a; ({ desc = A.Name (("dict" | "tuple" | "list" | "set" | "frozenset" | "int" | "float" | "str" | "bytes" as n), _); _ } as t) ], []
    when dynamic_now () && builtin_name fs n
         && (n = "dict" || n = "tuple" || Hashtbl.mem pctx.module_globals (if List.mem n Dynamic.value_kinds then "_dyn_values" else "_dyn_bases")) && dyn_any [ check_expr fs a ] ->
    let x = as_bound (check_expr fs a) in
    let asked = dyn "builtin:isinstance_builtin" TBool loc [ x; mk (Str n) TStr t.loc ] in
    if n <> "tuple" && plain_read x then mk (Or [ isinstance_one fs loc a t; asked ]) TBool loc else asked
  | [ a; t ], [] -> isinstance_one fs loc a t
  | _ -> error loc "isinstance() takes a value and a type"

(* issubclass(C, B): classes are not values, so both are class names, and the answer is known
   when the program is compiled; issubclass(C, (B, D)) is either *)
let builtin_issubclass fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "issubclass() takes no keyword arguments";
  let cls_of (a : A.expr) =
    match a.desc with
    | A.Name (n, _) when lookup_local fs n = None -> (
      match global_of fs n with
      | Some (GClass c) -> c
      | _ -> error a.loc "issubclass() takes class names here (a class is not a value in compiled code)")
    | _ -> error a.loc "issubclass() takes class names here (a class is not a value in compiled code)" in
  (* an exception class held in a value (a type[BaseException], C7): the runtime compares
     the type objects; a class name beside it is its type object *)
  let is_name (a : A.expr) = match a.desc with
    | A.Name (n, _) -> lookup_local fs n = None && (match global_of fs n with Some (GClass _) -> true | _ -> false)
    | _ -> false in
  let exc_type_value (a : A.expr) =
    let x = check_expr fs a in
    (match x.ty with
     | TExcType -> ()
     | TType (TClass _) -> ()   (* a type object (step 2) *)
     | t -> error a.loc "issubclass() takes classes (names or type[C] values), not %s" (ty_name t));
    x in
  let subtype c b = call_rt (runtime ~allocates:nothing (CFunc "snakehead::is_subtype")) TBool loc [ c; b ] in
  match args with
  | [ c; b ] when dynamic_now () && not (is_name c && (is_name b || (match b.desc with A.Tuple bs -> List.for_all is_name bs | _ -> false))) ->
    (* the classes known when it runs *)
    dyn "builtin:issubclass" TBool loc [ as_bound (check_any fs c); as_bound (check_any fs b) ]
  | [ c; { desc = A.Tuple bases; _ } ] when not (is_name c) || not (List.for_all is_name bases) ->
    if bases = [] then (ignore (exc_type_value c); mk (Bool false) TBool loc)
    else begin
      (* CPython's issubclass(c, (A, B)) is issubclass(c, A) or issubclass(c, B) *)
      let cx = exc_type_value c in
      if List.length bases > 1 && not (plain_read cx) then
        error c.loc "issubclass() of this value and a tuple is not supported yet: store it in a local first";
      mk (Or (List.map (fun b -> subtype cx (exc_type_value b)) bases)) TBool loc
    end
  | [ c; ({ desc = A.Name _ | A.Attribute _ | A.Subscript _ | A.Call _; _ } as b) ] when not (is_name c) || not (is_name b) ->
    let cx = exc_type_value c in
    subtype cx (exc_type_value b)
  | [ c; { desc = A.Tuple bases; _ } ] ->
    let c = cls_of c in
    mk (Bool (List.exists (fun b -> subclass c (cls_of b)) bases)) TBool loc
  | [ c; b ] -> mk (Bool (subclass (cls_of c) (cls_of b))) TBool loc
  | _ -> error loc "issubclass() takes two arguments"

let builtin_len fs loc (args : A.expr list) (kws : A.keyword list) =
  match args with
  | [ a ] when enum_named fs a <> None && kws = [] ->
    let en = Option.get (enum_named fs a) in
    mk (Int (Int64.of_int (List.length (canonical_members en)))) TInt loc
  | _ -> (
    match List.map (fun (x : expr) -> match x.ty with TDictView _ -> x | _ -> as_seq x) (simple_args fs loc "len" args kws 1) with
    | [ ({ ty = TList _ | TStr | TBytes | TByteArray | TArray _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _; _ } as x) ] -> call_builtin Len TInt loc [ x ]
    | [ ({ ty = TEnum en; _ } as x) ] when is_flag en ->
      (* a Flag value: its bits, as CPython counts them (an IntFlag's bits no member has too) *)
      call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc "enum_bit_count_")) TInt loc [ x ]
    | [ ({ ty = TClass c; _ } as x) ] when is_typeddict c -> call_rt (td_fact ~level:Pure "snakehead::key_count") TInt loc [ x ]
    | [ ({ ty = TClass c; e = (Local _ | Self | Field _ | Const _); _ }) ] when is_namedtuple c ->
      mk (Int (Int64.of_int (List.length (generic_of c).fields))) TInt loc   (* its number of fields *)
    | [ { ty = TClass c; _ } ] when is_namedtuple c -> error loc "len() of a NamedTuple is supported on a name or a field yet"
    | [ ({ ty = TClass c; _ } as x) ] when Dunders.find x.ty "__len__" <> None -> dunder_len fs loc x c
    | [ ({ ty = TTuple ts; _ } as x) ] when fixed_tuple_read x -> mk (Int (Int64.of_int (List.length ts))) TInt loc   (* its length, known *)
    | [ ({ ty = TTuple _; _ } as x) ] when dyn_boxable [ x ] -> dyn "len" TInt loc [ to_any loc x ]
    | [ { ty = TTuple _; _ } ] -> error loc "len() of a tuple is supported on a name, a field or a literal yet"
    | [ x ] -> error loc "len() of a %s is not supported yet" (ty_name x.ty)
    | _ -> assert false)

(* pow(base, exp) is base ** exp; pow(base, exp, mod) of ints *)
let builtin_pow fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "pow() takes its arguments by position here";
  match args with
  | [ a; b ] -> check_expr fs (A.mk (A.BinOp (a, A.Pow, b)) loc)
  | [ _; _; _ ] -> (
    let xs = List.map (fun a -> enum_as_value (as_bound (check_any fs a))) args in
    List.iter (fun x -> no_any x "passing it to pow()") xs;
    List.iter (fun (x : expr) -> if x.ty <> TInt then
                  error x.loc "pow() with a modulus takes ints (CPython: TypeError), not a %s" (ty_name x.ty)) xs;
    call_builtin PowMod TInt loc xs)
  | _ -> error loc "pow() takes two or three arguments"

(* print(..., file=f) of a file of the program's: f.write() of the text, made by an f-string *)
let print_to_file fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some ("sep" | "end" | "file") -> ()
      | Some a -> error k.kloc "print(%s=...) is not supported yet" a
      | None -> error k.kloc "** arguments are not supported") kws;
  (* CPython evaluates the values and the keywords', as they are written, and then makes the texts: they are held where that
     could tell *)
  let fixed (x : A.expr) = match x.desc with A.Constant _ -> true | A.Name (n, _) -> lookup_local fs n <> None | _ -> false in
  let pre = ref [] in
  let hold (x : A.expr) =
    if fixed x || (match x.desc with A.Starred _ -> true | _ -> false) then x
    else begin
      let y = check_expr fs x in
      let y = if y.ty = TNone then to_any x.loc y else y in
      let v, s = hold_hidden fs loc "printed" x.loc y in
      pre := s :: !pre;
      a_name v.vname x.loc
    end in
  let in_order = List.for_all (fun (k : A.keyword) -> fixed k.value) kws && (match args with [] -> true | _ :: rest -> List.for_all fixed rest) in
  let args = if in_order then args else List.map hold args in
  (* (the file is the write()'s object, evaluated before the text; without a name it is closed after, so it is given none where
     no other keyword's value comes after it) *)
  let rec held = function
    | [] -> []
    | (k : A.keyword) :: rest when k.arg = Some "file" && List.for_all (fun (k : A.keyword) -> fixed k.value) rest -> k :: held rest
    | k :: rest -> let k = { k with A.value = hold k.value } in k :: held rest in
  let kws = if in_order then kws else held kws in
  let f = match List.find_opt (fun (k : A.keyword) -> k.arg = Some "file") kws with Some k -> k.value | None -> f in
  let text a default =
    match List.filter (fun (k : A.keyword) -> k.arg = Some a) kws with
    | [] | { value = { desc = A.Constant A.None_; _ }; _ } :: _ -> A.mk (A.Constant (A.Str default)) loc
    | { value = { desc = A.Constant (A.Str _); _ } as v; _ } :: _ -> v
    | k :: _ ->
      if a = "sep" && List.length args > 2 && (match k.value.desc with A.Name _ -> false | _ -> true) then
        error k.value.loc "print()'s sep= is a literal or a variable here: assign it to a variable first";
      ignore (expect_ty k.value.loc ~target:TStr (check_expr fs k.value));
      A.mk (A.FormattedValue (k.value, 115, None)) k.value.loc in
  let sep = text "sep" " " in
  let shown (a : A.expr) = match a.desc with
    | A.Constant (A.Str _) -> a
    | A.Starred _ -> error a.loc "print(*xs, file=f) is not supported yet: write the values out, or f.write() of their text"
    | _ -> A.mk (A.FormattedValue (a, 115, None)) a.loc in
  let values = List.concat (List.mapi (fun i a -> if i = 0 then [ shown a ] else [ sep; shown a ]) args) in
  let line = A.mk (A.JoinedStr (values @ [ text "end" "\n" ])) loc in
  let call = check_expr fs (A.mk (A.Call (A.mk (A.Attribute (f, "write")) f.loc, [ line ], [])) loc) in
  if !pre = [] then call
  else begin
    let v, last = hold_hidden fs loc "wrote" loc call in
    mk (Comp (List.rev (last :: !pre), v)) call.ty loc
  end

(* print(a, *xs, b, sep=s, end=e): the values, and what the keywords are given, evaluated first as they are written, then the texts
   joined, [str(a), *[str(x) for x in xs], str(b)], printed as one *)
let rec print_starred fs loc (args : A.expr list) (kws : A.keyword list) =
  let pre = ref [] in
  let hold ?(what = "printed") (x : A.expr) =
    let y = check_expr fs x in
    let v, s = hold_hidden fs loc what x.loc (if y.ty = TNone then to_any x.loc y else y) in
    pre := s :: !pre;
    a_name v.vname x.loc in
  let each what (at : A.loc) (made : A.expr -> A.expr) (e : A.expr) =
    let x = Hidden.part what at in
    A.mk (A.Comp (`List, [ made (a_name x at) ], [ { A.target = a_name x at; iter = e; ifs = [] } ])) at in
  let given (xs : A.expr) = hold (each "given" xs.loc Fun.id xs) in
  (* *xs alone is iterated after the keywords' values, as CPython does *)
  let fixed = List.for_all (fun (k : A.keyword) -> match k.value.desc with A.Constant _ -> true | _ -> false) kws in
  let late = ref None in
  let shown (x : A.expr) = match x.desc with A.Constant (A.Str _) -> x | _ -> a_call (Hidden.builtin "str") [ x ] x.loc in
  let args = List.map (fun (a : A.expr) -> match a.desc with
      | A.Starred xs ->
        let fresh = match xs.desc with A.Comp (`Gen, _, _) -> true | A.Call ({ desc = A.Name (n, _); _ }, _, _) -> builtin_name fs n | _ -> false in
        if List.length args = 1 && not fixed && not fresh then (late := Some (hold ~what:"iterated" xs); a) else { a with desc = A.Starred (given xs) }
      | A.Constant _ -> a
      | _ -> hold a) args in
  let kws = List.map (fun (k : A.keyword) -> match k.value.desc with
      | A.Constant _ -> k
      | A.Attribute ({ desc = A.Name ("sys", _); _ }, ("stderr" | "stdout")) when k.arg = Some "file" -> k
      | A.Call ({ desc = A.Name ("open", _); _ }, _, _) when k.arg = Some "file" -> k   (* (a file without a name is closed after) *)
      | _ -> { k with value = hold k.value }) kws in
  let args = match !late, args with Some xs, [ a ] -> [ { a with desc = A.Starred (given xs) } ] | _ -> args in
  let own = List.filter (fun (k : A.keyword) -> k.arg <> Some "sep") kws in
  let sep = match List.filter (fun (k : A.keyword) -> k.arg = Some "sep") kws with
    | [] | [ { value = { desc = A.Constant A.None_; _ }; _ } ] -> A.mk (A.Constant (A.Str " ")) loc
    | [ { value; _ } ] -> value
    | _ :: k :: _ -> error k.kloc "print() takes sep= once" in
  let joined = match args with
    | [ { desc = A.Starred xs; loc = at } ] -> each "shown" at shown xs
    | _ -> A.mk (A.List (List.map (fun (a : A.expr) -> match a.desc with
        | A.Starred xs -> { a with desc = A.Starred (each "shown" a.loc shown xs) }
        | _ -> shown a) args)) loc in
  let call = builtin_print fs loc [ A.mk (A.Call (A.mk (A.Attribute (sep, "join")) loc, [ joined ], [])) loc ] own in
  let last, v = match !pre with { s = Assign (v, _); _ } :: _ -> [ mk_stmt (ExprStmt call) loc ], v | _ -> assert false in
  mk (Comp (List.rev !pre @ last, v)) TNone loc

and builtin_print fs loc (args : A.expr list) (kws : A.keyword list) =
  if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then print_starred fs loc args kws else
  match List.find_opt (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with
      | A.Attribute ({ desc = A.Name ("sys", _); _ }, ("stderr" | "stdout")) -> false | _ -> true)) kws with
  | Some k -> print_to_file fs loc k.value args kws
  | None ->
  let stderr = ref false in
  (* sep= and end=: strs (None is the default), evaluated after the values in their own order *)
  let seps = ref [] in
  List.iter (fun (k : A.keyword) ->
      match (k.arg, k.value.desc) with
      | Some "file", A.Attribute ({ desc = A.Name ("sys", _); _ }, "stderr") -> stderr := true
      | Some "file", A.Attribute ({ desc = A.Name ("sys", _); _ }, "stdout") -> ()
      | Some (("sep" | "end") as a), _ ->
        if List.mem_assoc a !seps then error k.kloc "print() takes %s= once" a;
        seps := !seps @ [ (a, k.value) ]
      | Some "flush", A.Constant (A.Bool false | A.None_) -> ()
      | Some "flush", _ -> error k.kloc "print(flush=...) is supported only where the print() is a statement of its own"
      | Some a, _ -> error k.kloc "print() has no parameter %s (CPython raises TypeError)" a
      | None, _ -> error k.kloc "** arguments are not supported") kws;
  let simple (x : expr) =
    match x.e with
    | Local v -> not v.boxed
    | Self | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> true
    | _ -> false in
  (* the values, and the text print shows for each (a class's __str__, which is a call, where it
     has one) *)
  let vals = List.map (fun a ->
      let x = as_bound (check_any fs a) in
      (* a list[Any] or a tuple of Anys of dynamic code: printed as an Any *)
      let x = if dynamic_now () && x.ty <> TAny && (mentions_any x.ty || x.ty = TTupleOf TAny || shows_any x.ty || may_be_object x.ty) && dyn_boxable [ x ] then to_any x.loc x else x in
      if !typed_only && may_be_object x.ty then ignore (known_when_run x.loc "what the text of a union raises");
      (* an Any of dynamic code: its text made by print, after every argument, as for a value *)
      let x = as_text x in
      if not (dyn_any [ x ]) then (no_any x "printing it"; printable_check a.A.loc x.ty);
      x) args in
  let texts = List.map via_str vals in
  let checked = List.map (fun (a, (v : A.expr)) ->
      let x = match v.desc with
        | A.Constant A.None_ -> mk (Str (if a = "sep" then " " else "\n")) TStr v.loc
        | _ -> check_expr fs v in
      if x.ty <> TStr then error v.loc "print()'s %s must be a str or None (CPython raises TypeError)" a;
      (a, x)) !seps in
  let n = List.length vals in
  (* CPython evaluates every argument, and sep and end, first, then converts each value to text
     in order. Where a conversion (a __str__ call) comes before an argument that can have
     effects (another conversion, a call, sep= or end=), the direct call would let C++ run the
     conversion first, or the conversions in another order: the values are held in hidden locals
     first, then the texts. Zero- and one-argument print()s, and those with nothing to reorder,
     keep the direct call. *)
  let va = Array.of_list vals and ta = Array.of_list texts in
  let needs_pre = ref false in
  (* a text that the runtime makes may run the program's code too (a __repr__): a value after it that C++
     is given by its place (a module variable, a field, an item) is read before: Hold.values_first *)
  let placed (x : expr) = match (unwiden x).e with Local v -> module_var fs v || v.boxed | Field _ | Index _ -> true | _ -> false in
  let runs (x : expr) = Runtime_calls.runs_text x.ty in
  List.iteri (fun k x -> if k > 0 && runs x then Hold.any_text := true) vals;
  ignore (List.fold_left (fun before x -> if before && placed x then Hold.any_text := true; before || runs x) false vals);
  (* ... and one whose text is made before the call (a class's __str__, a union) comes after those before it:
     up to the last of these, all are made here *)
  let made_first = Array.mapi (fun i (x : expr) -> not (ta.(i) == va.(i)) || (runs x && match x.ty with TUnion _ -> true | _ -> false)) va in
  let texts_to = ref (-1) in
  Array.iteri (fun j first -> if first && List.exists (fun i -> i < j && runs va.(i)) (List.init n Fun.id) then texts_to := j) made_first;
  if !texts_to >= 0 then needs_pre := true;
  for i = 0 to n - 1 do
    if not (ta.(i) == va.(i)) then begin
      for j = i + 1 to n - 1 do
        if (not (simple va.(j))) || not (ta.(j) == va.(j)) then needs_pre := true
      done;
      if List.exists (fun (_, x) -> not (simple x)) checked then needs_pre := true;
      if i > 0 then needs_pre := true   (* (the texts before it are written first) *)
    end
  done;
  if not !needs_pre then begin
    if !seps = [] then call_builtin (Print (!stderr, false)) TNone loc texts
    else begin
      let get a d = match List.assoc_opt a checked with Some x -> x | None -> mk (Str d) TStr loc in
      (* evaluated: the values, then sep and end in the order they are written *)
      let written = List.map (fun (a, _) -> if a = "sep" then 0 else 1) checked in
      let order = List.init n (fun i -> i + 2) @ written @ List.filter (fun i -> not (List.mem i written)) [ 0; 1 ] in
      call_builtin_ (Print (!stderr, true)) TNone loc (get "sep" " " :: get "end" "\n" :: texts) order
    end
  end else begin
    let pre = ref [] and res = ref None in
    (* (at: the line of an error in it: an argument's own, where print() makes a text its own) *)
    let hold ?(at = loc) name cname (x : expr) =
      let v = new_var name x.ty in
      v.cname_ <- cname;
      res := Some v;
      pre := !pre @ [ mk_stmt (Assign (v, x)) at ];
      mk (Local v) x.ty x.loc in
    (* every value first, in order; a module variable too where a later argument (or sep=,
       end=) is held: a call there may assign it (the review's print(p, (p := P(2))); the
       subset has no walrus, and a nested function writing a local makes it a cell, not simple) *)
    let later_held k =
      List.exists (fun (j, x) -> j > k && not (simple x)) (List.mapi (fun j x -> (j, x)) vals)
      || List.exists (fun (_, x) -> not (simple x)) checked in
    let held = List.mapi (fun k (x : expr) ->
        let local = match x.e with Local v -> module_var fs v | _ -> false in
        let after_text = List.exists (fun (j, (y : expr)) -> j < k && Runtime_calls.runs_text y.ty) (List.mapi (fun j y -> (j, y)) vals) in
        if simple x && not (local && (after_text || later_held k)) then x else hold ~at:x.loc (Hidden.print_arg k) (Hidden.print_arg_cpp k loc) x) vals in
    (* then sep and end, in the order they are written *)
    let checked = List.map (fun (a, x) ->
        (a, if simple x then x else hold ~at:x.loc (Hidden.print_sep a) (Hidden.print_sep_cpp a loc) x)) checked in
    (* then each text, in order, written before the next one that code of the program makes: that may print, or raise *)
    let get a d = match List.assoc_opt a checked with Some x -> x | None -> mk (Str d) TStr loc in
    let sep = get "sep" " " and end_ = get "end" "\n" in
    let write texts last =
      let call =
        if last && !seps = [] then call_builtin (Print (!stderr, false)) TNone loc texts
        else   (* (all held: nothing is left for C++ to order) *)
          call_builtin_ (Print (!stderr, true)) TNone loc (sep :: (if last then end_ else sep) :: texts) (List.init (List.length texts + 2) Fun.id) in
      pre := !pre @ [ mk_stmt (ExprStmt call) loc ] in
    let waiting = ref [] in
    List.iteri (fun k (v : expr) ->
        let c = via_str v in
        let c = if c == v && k <= !texts_to && runs v then Hold.text_of v else c in
        if c == v && runs v then begin   (* (its text is made in the call that writes it: what is before it is written) *)
          if !waiting <> [] then write !waiting false;
          waiting := [ c ]
        end
        else if c == v then waiting := !waiting @ [ c ]
        else begin
          if !waiting <> [] then write !waiting false;
          let t = hold (Hidden.print_text k) (Hidden.print_text_cpp k loc) c in
          waiting := [ t ]
        end) held;
    write !waiting true;
    (* print is no value: the Comp's own (a text just made) is never read, but a Comp is how
       statements before an expression are held (as with "...".format's arguments) *)
    let v = match !res with Some v -> v | None -> assert false in
    mk (Comp (!pre, v)) TNone loc
  end

(* hex(n), bin(n), oct(n): the int in that base with its prefix, as f"{n:#x}" gives it *)
let builtin_radix fs loc which (args : A.expr list) (kws : A.keyword list) =
  let x = match simple_args fs loc which args kws 1 with [ x ] -> enum_as_value x | _ -> assert false in
  if x.ty <> TInt && x.ty <> TBool then error loc "%s() takes an int, not a %s" which (ty_name x.ty);
  let spec = match which with "hex" -> "#x" | "bin" -> "#b" | _ -> "#o" in
  mk (Format [ format_field loc x 0 (`Lit spec) ]) TStr loc

(* -- round, divmod, pow, hash, hex/bin/oct, format, issubclass ---------------------- *)

(* round(x) and round(x, ndigits): an int of a float (a half to even), x itself of an int;
   with ndigits, of the type of x *)
let builtin_round fs loc (args : A.expr list) (kws : A.keyword list) =
  let args = match (args, kws) with
    | _, [] -> args
    | [ a ], [ { arg = Some "ndigits"; value; _ } ] -> [ a; value ]
    | _ -> error loc "round() takes only ndigits=... as a keyword" in
  let number (a : A.expr) = enum_as_value (as_bound (check_any fs a)) in
  let special (x : expr) ns = special_result fs loc x [ "__round__" ] ns None in
  match args with
  | [ a ] | [ a; { desc = A.Constant A.None_; _ } ] -> (
    let x = number a in
    match special x (List.map (fun a -> check_expr fs a) (List.tl args)) with Some r -> r | None ->
    no_any x "passing it to round()";
    match x.ty with
    | TFloat -> call_builtin Round TInt loc [ x ]
    | TInt -> int_of loc x   (* round(u8(3)): a plain int, as CPython's int.__round__ gives *)
    | t -> error a.loc "round() of a %s is not supported yet (of an int or a float it is)" (ty_name t))
  | [ a; n ] -> (
    let x = number a in
    no_any x "passing it to round()";
    let n' = number n in
    match special x [ n' ] with Some r -> r | None ->
    if n'.ty <> TInt then error n.loc "round()'s ndigits must be an int, not a %s" (ty_name n'.ty);
    match x.ty with
    | TFloat | TInt -> call_builtin (RoundDigits x.ty) x.ty loc [ x; n' ]
    | t -> error a.loc "round() of a %s is not supported yet (of an int or a float it is)" (ty_name t))
  | _ -> error loc "round() takes a number and maybe ndigits"

let int_base_call fs loc (args : A.expr list) (kws : A.keyword list) =
  (* int(s, base): a base other than 0 or 2 to 36 is CPython's ValueError when it runs; a
     constant one is also warned of (always-raises) *)
  let positional, kbase =
    match kws with
    | [] -> (args, None)
    | [ { arg = Some "base"; value; _ } ] -> (args, Some value)
    | [ k ] -> error k.kloc "int() takes no keyword argument %s" (Option.value k.arg ~default:"**")
    | _ -> error loc "int() takes one str, and its base (positionally or base=...)" in
  let x, b = match (positional, kbase) with
    | [ a; b ], None | [ a ], Some b -> (a, b)
    | [], _ -> error loc "int() needs a str and a base"
    | _ -> error loc "int() takes one str and a base" in
  let x = enum_as_value (as_bound (check_any fs x)) in
  (* (dynamic code's: a str or a bytes, and an int, or CPython's TypeError as it runs) *)
  let x = if x.ty = TAny && dynamic_now () then dyn_to x.loc ~target:TStr (dyn "builtin:digits_of" TAny x.loc [ x ]) else x in
  no_any x "passing it to int()";
  let b' = as_bound (check_any fs b) in
  let b' = if b'.ty = TAny && dynamic_now () then dyn_to b'.loc ~target:TInt (dyn "builtin:index_of" TAny b'.loc [ b' ]) else b' in
  no_any b' "passing it to int()";
  let base = match (b'.ty, const_value b') with
    | TInt, Some n when not (n = 0L || (n >= 2L && n <= 36L)) ->
      (* CPython's ValueError when it runs, catchable (as did for
         a constant zero divisor), and a warning here *)
      Syntax.Diag.warn Syntax.Diag.Raises b.loc ~hint:"give a base of 0, or 2 to 36"
        "int(s, %Ld): ValueError when it runs, as in CPython (int() base must be >= 2 and <= 36, or 0)" n;
      b'
    | TInt, _ -> b'
    | t, _ -> error b.loc "int(s, base): base must be an int, not a %s" (ty_name t) in
  int_base_of loc base x

(* type(x): an object's type from its descriptor (TypeOf); a value's of another type known
   when compiling, which reads it only if it has no effect. *)
let type_of fs loc (a : A.expr) =
  let x = as_bound (check_any fs a) in
  match x.ty with
  | TClass c when is_typeddict c ->
    (* a dict at run time, as CPython's type() says *)
    if not (plain_read x) then error a.loc "type() of a TypedDict is supported on a name or a field yet";
    let t = TDict (TStr, TStr) in
    mk (TypeRef t) (TType t) loc
  | (TClass c | TOptional (TClass c)) when is_protocol c ->
    error a.loc "type() of a %s value is not supported yet: the class of the object stored as one is not known when compiling" c.cname
  | TClass c when not c.value -> mk (TypeOf x) (TType x.ty) loc
  | TOptional (TClass _) -> mk (TypeOf x) (TType x.ty) loc
  | _ when dynamic_now () && not (plain_read x) && dyn_boxable [ x ] -> dyn "builtin:type" TAny loc [ x ]
  | TClass _ | TInt | TFloat | TBool | TStr | TNone | TList _ | TDict _ | TSet _ | TTuple _ | TEnum _ ->
    if not (plain_read x) then error a.loc "type() of a %s is supported on a name, a field or a literal yet" (ty_name x.ty);
    mk (TypeOf x) (TType x.ty) loc
  | _ when dyn_boxable [ x ] -> dyn "builtin:type" TAny loc [ x ]
  | TAny -> any_use a.loc "type() of it"
  | t -> error a.loc "type() of a %s is not supported yet" (ty_name t)

let builtin_fn fs loc ~typed n (args : A.expr list) (kws : A.keyword list) =
  let one () = match simple_args fs loc n args kws 1 with [ x ] -> x | _ -> assert false in
  if n = "id" then Types.note_identity ();
  let empty_literal = match args with
    | [ { desc = A.List [] | A.Tuple [] | A.Dict ([], []); _ } ] -> kws = []
    | [ { desc = A.Call ({ desc = A.Name ((("list" | "set" | "dict" | "tuple") as c), _); _ }, [], []); _ } ] -> kws = [] && builtin_name fs c
    | _ -> false in
  (* sorted(), sum(), min() ... of dynamic code given an Any, a container of Anys or a tuple:
     the VM's built-in over Anys (its keyword arguments' names after a "/") *)
  let dyn_seq_builtin = match n with
    | "sorted" | "sum" | "min" | "max" | "enumerate" | "zip" | "list" | "tuple" | "any" | "all" | "reversed" | "iter"
    | "round" | "divmod" | "pow" | "hex" | "oct" | "bin" | "chr" | "ord" | "getattr" | "hasattr" | "setattr" | "delattr" | "dict"
    | "set" | "hash" | "id" | "map" | "filter" | "object" | "callable" | "frozenset" | "bytes" | "bytearray" | "str"
    (* the standard modules' own: an object like x with the values of its fields, and the names of
       those whose values a deep copy copies, a field made another's typed list or that list
       filled, and setattr() that a frozen dataclass takes too (stdlib/copy.py) *)
    | "__clone__" | "__fields__" | "__alias__" | "__fill__" | "__put__"
      when dynamic_now () && not typed && (Stdmods.in_std_module () || not (String.starts_with ~prefix:"__" n))
           && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
           && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
      (* a generator expression that the built-in consumes whole: a list comprehension (the
         values and their effects are the same, in the same order). Not a set's: it hashes each value as it comes *)
      let eager = List.mem n [ "sorted"; "sum"; "min"; "max"; "list"; "tuple"; "dict"; "set"; "frozenset"; "bytes"; "bytearray" ] in
      let genexp = List.exists (fun (a : A.expr) -> match a.desc with A.Comp (`Gen, _, _) -> true | _ -> false) args in
      let in_step = kws = [] && (match args with
          | [ { desc = A.Comp (`Gen, [ x ], _); _ } ] -> n = "set" || (n = "dict" && (match x.desc with A.Tuple [ k; v ] -> not_starred k && not_starred v | _ -> false))
          | _ -> false) in
      if genexp && (not eager || in_step) then None else
      let args = List.map (fun (a : A.expr) -> match a.desc with A.Comp (`Gen, _, _) -> genexp_as_list a | _ -> a) args in
      let xs = List.map (fun a -> as_bound (check_any fs a)) args in
      let ks = List.map (fun (k : A.keyword) -> (Option.get k.arg, as_bound (check_any fs k.value))) kws in
      let all = xs @ List.map snd ks in
      if genexp && not (dyn_boxable all) then error loc "%s() of a generator expression with these arguments is not supported in dynamic code yet" n;
      (* bytes(x) of typed values stays typed, as str(x) does; str(b, encoding) has no typed form *)
      let of_any = match n with
        | "bytes" | "bytearray" -> List.exists (fun (x : expr) -> match x.ty with
            | TAny | TList TAny | TTupleOf TAny -> true
            | TTuple ts -> List.exists (fun t -> t <> TInt) ts   (* (or its TypeError, when it runs) *)
            | _ -> false) all
        | "str" -> List.length all > 1
        (* (of values of one type: CPython's answer has that type too; an int beside a float is given back as it is, an Any) *)
        | "min" | "max" -> mixed_now () || not (ks = [] && one_order_type xs)
        | _ -> true in
      if of_any && (all <> [] || List.mem n [ "list"; "tuple"; "dict"; "set"; "object"; "frozenset" ]) && dyn_boxable all then
        (* (a list that nothing else has: the tuple is made of it as it is) *)
        let n = if n = "tuple" && genexp && ks = [] && List.map (fun (x : expr) -> x.ty) all = [ TList TAny ] then "tuple_of" else n in
        let r = dyn ("builtin:" ^ n ^ (if ks = [] then "" else "/" ^ String.concat "," (List.map fst ks))) TAny loc all in
        Some (if mixed_now () && (n = "any" || n = "all") then dyn_to loc ~target:TBool r else r)
      else None
    | _ -> None in
  (* of one Any of dynamic code: a dynamic operation *)
  let dyn_one = match (n, args, kws) with
    | ("int" | "float" | "abs"), [ a ], [] when not (dynamic_now ()) && Hashtbl.length dynamic_mods > 0
                                                 && (match a.desc with A.Starred _ -> false | _ -> of_dynamic_class (check_expr fs a)) ->
      Some (for_dynamic (fun () -> dyn n (match n with "int" -> TInt | "float" -> TFloat | _ -> TAny) loc [ check_expr fs a ]))
    | ("len" | "int" | "float" | "str" | "repr" | "abs" | "bool"), [ a ], [] when dynamic_now () && (match a.desc with A.Starred _ -> false | _ -> true) ->
      let x = as_bound (enum_class_value fs (check_any fs a)) in
      let x = match if n = "len" then held_list fs loc x "__len__" else None with Some l -> l | None -> x in
      let x = if n = "str" || n = "repr" then boxed_anys x
        else match x.ty with TClass c when find_method c ("__" ^ n ^ "__") <> None && dyn_boxable [ x ] -> to_any loc x | _ -> x in
      (* of a typed value that ordinary code refuses: CPython's answer, or its TypeError, when it runs *)
      let refused = match (n, x.ty) with
        | ("int" | "float" | "abs" | "bool"), t when num_union t -> true
        | "len", (TInt | TFloat | TBool | TNone | TFunc _ | TClass _) -> true
        | ("len" | "bool"), TTuple _ -> (match a.desc with A.Name _ | A.Attribute _ | A.Tuple _ -> false | _ -> true)
        | "bool", (TNone | TFunc _ | TClass _) -> true
        | ("int" | "float"), (TNone | TList _ | TTuple _ | TTupleOf _ | TDict _ | TFunc _ | TClass _) -> true
        | "abs", (TNone | TStr | TList _ | TTuple _ | TTupleOf _ | TDict _ | TFunc _ | TClass _) -> true
        | ("str" | "repr"), TFunc _ -> true
        | ("str" | "repr"), _ -> as_text ~as_repr:(n = "repr") x != x
        | _ -> false in
      let x = if refused && dyn_boxable [ x ] then to_any loc x else x in
      if x.ty <> TAny then None
      else Some (match n with
        | "len" -> dyn "len" TInt loc [ x ]
        | "int" -> dyn "int" TInt loc [ x ]
        | "float" -> dyn "float" TFloat loc [ x ]
        | "str" -> dyn "str" TStr loc [ x ]
        | "repr" -> dyn "repr" TStr loc [ x ]
        | "bool" -> dyn "truth" TBool loc [ x ]
        | _ -> (match x.e with
            | Call (Builtin { bk = AnyBox; _ }, [ y ], _) when num_union y.ty -> known_as y.ty (dyn "abs" TAny loc [ x ])
            | _ -> dyn "abs" TAny loc [ x ]))
    | _ -> None in
  (* of a cdata (snakehead.ffi) *)
  let cdata = match args with
    | [ a ] when Cdata_check.any () && kws = [] && List.mem n [ "len"; "int"; "float"; "bool"; "list"; "bytes" ]
                 && (match a.desc with A.Starred _ | A.Comp (`Gen, _, _) | A.List _ | A.Constant _ -> false | _ -> true)
                 && not (iterator_arg fs a) ->
      Cdata_check.builtin loc n (check_expr fs a)
    | _ -> None in
  match n with
  | _ when cdata <> None -> Option.get cdata
  | _ when dyn_seq_builtin <> None -> Option.get dyn_seq_builtin
  | _ when dyn_one <> None -> Option.get dyn_one
  (* of an empty literal, whose element type nothing gives: CPython's answer *)
  | "any" when empty_literal -> mk (Bool false) TBool loc
  | "all" when empty_literal -> mk (Bool true) TBool loc
  | "len" when empty_literal -> mk (Int 0L) TInt loc
  | "sum" when empty_literal -> mk (Int 0L) TInt loc
  | "print" -> builtin_print fs loc args kws
  | "next" -> builtin_next fs loc args kws
  | "len" -> builtin_len fs loc args kws
  | "int" when List.length args <> 1 || kws <> [] -> int_base_call fs loc args kws
  | "int" -> (
    let x = one () in
    match special_result fs loc x [ "__int__"; "__index__" ] [] (Some TInt) with Some r -> r | None -> int_of loc x)
  | "float" -> (
    let x = one () in
    (* (an int that a __float__ gives is a TypeError) *)
    (match x.ty with TClass _ when !typed_only && Dunders.find x.ty "__float__" <> None -> ignore (known_when_run loc "whether __float__ gives a float") | _ -> ());
    match special_result fs loc x [ "__float__" ] [] (Some TFloat) with
    | Some r -> r
    | None -> (match special_result fs loc x [ "__index__" ] [] (Some TInt) with Some r -> float_of loc r | None -> float_of loc x))
  | "abs" -> (
    let x = one () in
    match special_result fs loc x [ "__abs__" ] [] None with Some r -> r | None ->
    match soft_number x with
    | Some n -> soft_relaxed := true; mk (Call (Builtin { bk = Abs; info = info_of Abs (TVar n) }, [ x ], [ 0 ])) (TVar n) loc
    | None -> abs_of loc x)
  | "str" -> (
    let x = one () in
    match soft_number x with
    | Some _ -> soft_relaxed := true; mk (Call (Builtin { bk = StrOf; info = info_of StrOf TStr }, [ x ], [ 0 ])) TStr loc
    | None -> str_builtin loc x)
  | "repr" -> repr_of loc (one ())
  | "bool" -> (
    let x = one () in
    match (match x.ty with TClass _ when assigned_read fs x <> None && Dunders.truth x.ty = None -> whole x | _ -> x) with
    | { ty = TTuple ts; _ } as x when fixed_tuple_read x -> mk (Bool (ts <> [])) TBool loc   (* bool(()) is False *)
    | { ty = TTuple _; _ } as x when dyn_boxable [ x ] -> dyn "truth" TBool loc [ to_any loc x ]
    | { ty = TTuple _; _ } -> error loc "bool() of a tuple is supported on a name, a field or a literal yet"
    | { ty = TClass _ | TOptional (TClass _) as t; _ }
      when Dunders.truth (match t with TOptional t -> t | t -> t) <> None -> check_cond fs (List.hd args)
    | { ty = TOptional (TClass _); _ } as x -> Dunders.check_truth loc x.ty; bool_of loc x
    | x -> bool_of loc x)
  | "ord" -> ord_of loc (one ())
  | "chr" -> chr_of loc (one ())
  | "sorted" -> builtin_sorted fs loc args (no_none_key kws)
  | ("min" | "max") as which when no_none_key kws <> [] -> min_max_kws fs loc which args (no_none_key kws)
  | "min" | "max" -> builtin_min_max fs loc n args
  | "sum" -> builtin_sum fs loc args kws
  | "isinstance" -> builtin_isinstance fs loc args kws
  | "type" when List.length args = 1 && kws = [] -> type_of fs loc (List.hd args)
  | "any" | "all" -> any_all fs loc n args kws
  | "round" -> builtin_round fs loc args kws
  | "divmod" -> builtin_divmod fs loc args kws
  | "pow" -> builtin_pow fs loc args kws
  | "hash" -> builtin_hash fs loc args kws
  | "id" -> builtin_id fs loc args kws
  | ("hex" | "bin" | "oct") as which -> builtin_radix fs loc which args kws
  | "format" -> builtin_format fs loc args kws
  | "issubclass" -> builtin_issubclass fs loc args kws
  | "iter" -> builtin_iter fs loc args kws
  | "reversed" -> builtin_reversed fs loc args kws
  | "map" -> builtin_map fs loc args kws
  | "filter" -> builtin_filter fs loc args kws
  | "zip" -> builtin_zip fs loc args kws
  | "enumerate" -> builtin_enumerate fs loc args kws
  | "frozenset" -> builtin_frozenset fs loc args kws
  | "list" when kws = [] && (match args with [ a ] -> iterator_arg fs a | _ -> false) ->
    check_expr fs (as_list_arg fs (sized fs (List.hd args)))
  (* (a name that no program has: [sized]) *)
  | "iter and len" ->
    let hold what e = hold_hidden fs loc what loc e in
    let x, first = hold "sized" (check_expr fs (List.hd args)) in
    let o = mk (Local x) x.vty loc in
    let it, second = hold "sized_iter" (fst (iter_source fs o)) in
    let c = match x.vty with TClass c -> c | _ -> assert false in
    mk (Comp ([ first; second; mk_stmt (ExprStmt (dunder_len fs loc o c)) loc ], it)) it.vty loc
  | "set" when kws = [] && (match args with [ a ] -> iterator_arg fs a | _ -> false) -> (
    match (as_list_arg fs (List.hd args)).desc with
    | A.Comp (`List, [ x ], gens) -> comp_of fs loc `Set [ x ] gens
    | _ -> assert false)
  (* dict((k, v) for ...) of dynamic code: the dict comprehension, each pair put in as it comes *)
  | "dict" when kws = [] && dynamic_now () && (match args with
      | [ { desc = A.Comp (`Gen, [ { desc = A.Tuple [ k; v ]; _ } ], _); _ } ] -> not_starred k && not_starred v | _ -> false) -> (
    match (List.hd args).desc with
    | A.Comp (`Gen, [ { desc = A.Tuple [ k; v ]; _ } ], gens) ->
      no_super_in_genexp (List.hd args);
      genexp_any fs (fun expected -> comp_of fs ?expected loc `Dict [ k; v ] (as_genexp gens))
    | _ -> assert false)
  | "dict" when kws = [] && (match args with [ a ] -> iterator_arg fs a && Dunders.as_dict (check_expr fs a).ty = None | _ -> false) ->
    (* dict(zip(ks, vs)), dict(it) of pairs: the dict comprehension taking them *)
    let a = List.hd args in
    let k = A.mk (A.Name (Hidden.dict_key, A.Made)) a.loc and v = A.mk (A.Name (Hidden.dict_value, A.Made)) a.loc in
    comp_of fs loc `Dict [ k; v ] [ { A.target = A.mk (A.Tuple [ k; v ]) a.loc; iter = a; ifs = [] } ]
  | "list" when kws = [] && (match args with [ { desc = A.Comp (`Gen, _, _); _ } ] -> true | _ -> false) ->
    check_expr fs (genexp_as_list (List.hd args))
  | "set" when kws = [] && (match args with [ { desc = A.Comp (`Gen, _, _); _ } ] -> true | _ -> false) -> (
    match (List.hd args).desc with
    | A.Comp (`Gen, [ x ], gens) ->
      no_super_in_genexp (List.hd args);
      genexp_any fs (fun expected -> comp_of fs ?expected loc `Set [ x ] (as_genexp gens))
    | _ -> assert false)
  | ("bytes" | "bytearray") as n ->
    let t = if n = "bytes" then TBytes else TByteArray in
    let ints ?expected a = match check_expr fs ?expected a with
      | { ty = TTuple (_ :: _ as ts); _ } as x when List.for_all (( = ) TInt) ts -> items_taken fs x
      | x -> x in
    Bytes_check.construct ints loc t (List.map (ints_source fs) args) kws
  | "list" when kws = [] && List.length args = 1 -> (
    match check_expr fs (List.hd (List.map display_as_list args)) with
    | { ty = TDictView _ | TDict _; _ } as v -> { (as_seq_keys v) with loc }   (* list(d.keys()), list(d): the one list it makes *)
    | { ty = TBytes | TByteArray; _ } as x -> Bytes_check.to_list loc x
    | { ty = TArray _; _ } as x -> { (as_seq_keys x) with loc }
    | { ty = TIter _ | TGen _ | TStr | TTuple (_ :: _); _ } as x -> { (items_taken fs x) with loc }
    | x ->
    match as_seq x with
    | { ty = TList _; _ } as x -> call_rt (container_method_info x.ty "copy" ~nargs:0 ~ret:x.ty ~writes:false ~fails:false) x.ty loc [ x ]
    | x -> error loc "list() of a %s is not supported yet" (ty_name x.ty))
  | "tuple" when kws = [] && args = [] -> mk (TupleLit []) (TTuple []) loc
  | "tuple" when kws = [] && List.length args = 1 -> (
    let x = check_expr fs (as_list_arg fs (List.hd args)) in
    let to_tuple t (x : expr) =
      call_rt (runtime ~allocates:(Some "copies the items into a tuple") (CFunc "snakehead::to_tuple")) (TTupleOf t) loc [ x ] in
    let x = match x.ty with
      | TDictView _ | TDict _ | TArray _ -> as_seq_keys x
      | TIter _ | TGen _ | TStr -> items_taken fs x
      | _ -> x in
    match x.ty with
    | TTuple _ | TTupleOf _ -> x
    | TList t -> to_tuple t x
    | t -> error loc "tuple() of a %s is not supported yet" (ty_name t))
  | "set" when kws = [] && List.length args = 1 -> (
    (* set(xs) of a list, a tuple or another iterable, set(s) of a set (a copy) or a frozenset *)
    let a = List.hd args in
    let x = check_expr fs (display_as_list (as_list_arg fs a)) in
    no_any x "passing it to set()";
    let of_dict = match x.ty with TDict _ -> true | _ -> false in
    let x = match x.ty with
      | TIter _ | TGen _ | TStr | TTuple (_ :: _) -> items_taken fs x
      | _ -> as_seq_keys x in
    match x.ty with
    | TList t | TSet t | TFrozenSet t ->
      require_hashable `Elt a.loc t;
      (* (CPython makes a dict's set as large as its keys need first: its order) *)
      let of_ = if of_dict then "snakehead::set_of_keys" else "snakehead::set_of" in
      call_rt (runtime ~fails:true ~allocates:(Some "allocates a set") (CFunc of_)) (TSet t) loc [ x ]
    | t -> error loc "set() of a %s is not supported yet" (ty_name t))
  | "dict" when kws = [] && List.length args = 1 -> (
    (* dict(d): a copy of a dict *)
    let x = check_expr fs (List.hd args) in
    no_any x "passing it to dict()";
    let x = match Dunders.as_dict x.ty with Some c -> dunder_of fs loc x c "_as_dict" [] ~order:[ 0 ] | None -> x in
    match x.ty with
    | TDict _ -> call_rt (container_method_info x.ty "copy" ~nargs:0 ~ret:x.ty ~writes:false ~fails:false) x.ty loc [ x ]
    | t -> error loc "dict() of a %s is not supported yet" (ty_name t))
  (* a range object in dynamic code (r = range(5), zip(range(3), xs)): the VM's, over Anys *)
  | "range" when dynamic_now () && kws = [] && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args ->
    dyn "builtin:range" TAny loc (List.map (fun a -> as_bound (check_any fs a)) args)
  | "range" -> error loc "range() is supported only in a for loop"
  | "super" -> error loc "super() is supported only as super().__init__() in __init__ and super().m(...) in a method"
  | "type" -> error loc "type() takes one argument here (type(x)); making a class with it is not supported"
  | "hasattr" | "getattr" -> attr_builtin fs loc n args kws
  | "vars" -> builtin_vars fs loc args kws
  | "setattr" -> error loc "setattr() is supported only as a statement of its own"
  | "open" -> error loc "%s" (Stdmods.open_message ())
  | "input" when not !Stdmods.files_allowed -> error loc "%s" (Stdmods.no_files "input()")
  | "eval" | "exec"
  | "list" | "dict" | "set" | "tuple" ->
    error loc "%s() is not supported yet" n
  | _ ->
    (* a nested function calling itself: its name is assigned only after it is made *)
    let rec outer_names s = match s.outer with Some o -> if Hashtbl.mem o.local_names n then Some o else outer_names o | None -> None in
    match outer_names fs with
    | Some o ->
      (* a def of n in the enclosing function after this closure (nested functions calling
         each other; one calling itself has its variable while its body is checked) *)
      let rec find (b : A.stmt list) = List.find_map (fun (st : A.stmt) -> match st.s with
          | A.FunctionDef f when f.fname = n -> Some st
          | A.If (_, x, y) | A.While (_, x, y) | A.For (_, _, x, y) -> (match find x with Some d -> Some d | None -> find y)
          | A.With (_, x) -> find x
          | A.Try (x, _, y, z) -> find (x @ y @ z)
          | _ -> None) b in
      (match find o.body_ast with
       | Some _ ->
         error loc "%s is a nested function defined after this closure is made: nested functions calling each other are not supported yet (a closure reads only the variables assigned before it is made); define them at the module level" n
       | None ->
         error loc "%s is assigned in the enclosing function after this closure is made: a closure reads only the variables assigned before it is made (not supported yet)" n)
    | None ->
    (* (dynamic code's may never run: the runtime's TypeError where it does) *)
    if n = "memoryview" && dynamic_now () && not (Syntax.Diag.is_pedantic !Syntax.Diag.file) then dyn "builtin:memoryview" TAny loc (List.map (check_any fs) args)
    else if List.mem n python_builtin_functions then error loc "%s() is not supported yet" n
    else if List.mem n python_builtin_exceptions then
      error loc "creating the built-in exception %s is not supported: define an exception class of your own (class E(Exception))" n
    else if late_name () then undefined_name loc n   (* (its arguments are not evaluated: the name is read first) *)
    else (cycle_not_ready loc n; error loc "unknown function %s" n)

(* type(x) of the object of a class method *)
let type_of_object loc (x : expr) = mk (TypeOf x) (TType x.ty) loc
