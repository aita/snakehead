(* SPDX-License-Identifier: MIT *)
(* Types (Types): the type that an annotation writes (ann_ty), and which modules are dynamic code. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Context
open Types_generics
open Types_keys

(* The types of snakehead.types.Numeric, a closed list: those of a body checked once for each. Decimal and
   Fraction are two in a program that loads their module (Front has it checked before every module that names Numeric). *)
let numbers = [ TInt; TFloat; TFixed I8; TFixed I16; TFixed I32; TFixed I64; TFixed U8; TFixed U16; TFixed U32; TFixed U64 ]
let numeric = ref numbers
let is_numeric ts = ts == !numeric   (* (the list itself: a program's own list of the same types is not it) *)
let bound_only loc n =
  error loc "%s is a bound, not a type of its own: write def f[T: %s](x: T)" n n

(* The generic types an annotation may name, with the form that gives their arguments. *)
let bare_generics =
  [ ("list", "list[T]"); ("dict", "dict[K, V]"); ("set", "set[T]"); ("tuple", "tuple[A, B]");
    ("Callable", "Callable[[A, B], R]"); ("Iterator", "Iterator[T]"); ("Generator", "Generator[Y, S, R]");
    ("Coroutine", "Coroutine[None, None, T]") ]

(* Whether a type meets a type parameter's bound or constraints: satisfies, defined below
   with the Protocols it checks conformance to. *)
let satisfies_hook : (ty -> tbound -> bool) ref = ref (fun _ _ -> true)

(* Annotated[T, x, ...]: T and the extras (a dataclass field's are its tags). *)
let annotated_parts menv (e : A.expr) =
  match e.desc with
  | A.Subscript ({ desc = A.Name "Annotated"; _ }, args) when Hashtbl.find_opt menv.globals "Annotated" = Some (GTyping "Annotated") -> (
    match args.desc with
    | A.Tuple (t :: (_ :: _ as xs)) -> Some (t, xs)
    | _ -> error e.loc "Annotated takes a type and at least one extra: Annotated[float, Range(0.0, 1.0)]")
  | _ -> None

(* Whether [n] names snakehead.reflect (`from snakehead import reflect`). *)
let is_reflect_module menv n = Hashtbl.find_opt menv.globals n = Some (GTyping "reflect")

(* The class of a cdata's C type by its name (Cdata_check's classes, which come later) *)
let cdata_class : (string -> cls option) ref = ref (fun _ -> None)

(* The type of `Annotated[ffi.CData, "int *"]`, `ffi` a generated module's (its name), from the C
   type's text; and back, the C type of a cdata's class where a generated module's `ffi` can
   name it (Cdata_check) *)
let cdata_annotation : (string -> A.loc -> string -> ty) ref = ref (fun _ _ _ -> TAny)
let cdata_c_type : (string -> cls -> string option) ref = ref (fun _ _ -> None)

(* What the generated module's ffi.dlopen gives, Annotated[Any, ffi.dlopen]; and whether a class is it *)
let library_type : (string -> A.loc -> ty) ref = ref (fun _ _ -> TAny)
let is_library_of : (string -> cls -> bool) ref = ref (fun _ _ -> false)

(* The generated module whose `ffi` a name of the module is *)
let ffi_module menv r = match Hashtbl.find_opt menv.globals r with Some (GModule (MCffi (cm, false))) -> Some cm | _ -> None

(* A cdata where another C type is expected, taken as cffi takes it: a `void *` (ffi.NULL) as
   another pointer type or the other way round, an array as a pointer to its items or as one of
   any length (Cdata_check) *)
let cdata_converted : (ty -> expr -> expr option) ref = ref (fun _ _ -> None)

(* Whether an annotation or a callee is array.array: `array` of `from array import array`, or
   `array.array` of `import array` *)
let is_array_type menv (e : A.expr) = match e.desc with
  | A.Name n ->
    (match Hashtbl.find_opt menv.globals n with
     | Some g -> g = GTyping "array"
     (* in a type's own text (ty_name's), which the inference reads back, placed on line 1 *)
     | None -> n = "array" && e.loc.line = 1)
  | A.Attribute ({ desc = A.Name m; _ }, ("array" | "ArrayType")) -> Hashtbl.find_opt menv.globals m = Some (GModule MArray)
  | _ -> false

(* typing's names of the built-in types, from before `list[int]`; a LiteralString is a str (which one, a type checker says) *)
let typing_names =
  [ ("List", "list"); ("Dict", "dict"); ("Set", "set"); ("FrozenSet", "frozenset"); ("Tuple", "tuple"); ("Type", "type"); ("Text", "str"); ("LiteralString", "str"); ("SupportsIndex", "int") ]

(* A result of Never or NoReturn: the function does not come back (Decl.never_returns) *)
let is_never menv (e : A.expr) = match e.desc with
  | A.Name (("Never" | "NoReturn") as n) -> Hashtbl.find_opt menv.globals n = Some (GTyping n)
  | _ -> false

(* The T of a result TypeIs[T] *)
let rec type_is_of menv (r : A.expr) = match r.desc with
  | A.Subscript ({ desc = A.Name "TypeIs"; _ }, t) when Hashtbl.find_opt menv.globals "TypeIs" = Some (GTyping "TypeIs") -> Some t
  | A.Constant (A.Str s) when String.starts_with ~prefix:"TypeIs" s -> type_is_of menv (W.parse_string_annotation r.loc s)
  | _ -> None

(* The modules written as dynamic code (`# snakehead: mode=python`, or a REPL chunk): their
   unannotated names are Anys (Dynamic.module_), and an Any is used there without narrowing,
   each use a dynamic operation (Dyn) that only the register VM runs. *)
let dynamic_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* What each module is written in (Syntax.Dialect): one of dynamic code whose types are all known is no dynamic_mods'. None said: the default.
   Lifetime: one load *)
let dialects : (string, Syntax.Dialect.t) Hashtbl.t = Hashtbl.create 4
(* The private names of a module, by its C++ name, that a module of dynamic code reads all the same (from m import _x): exported. Lifetime: one load *)
let opened : (string * string, unit) Hashtbl.t = Hashtbl.create 4
let dialect_of m = Option.value (Hashtbl.find_opt dialects m) ~default:Syntax.Dialect.default

(* The keys of TypedDicts that are ReadOnly[...]: the class's module and name, the key. Lifetime: one program *)
let read_only : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8

(* The modules with the marker that are checked as ordinary ones (docs/design/dynamic-speed.md, 1): their
   types are inferred, and an int never becomes a float in a place without a written hint, where an
   ordinary module converts it and CPython does not. *)
let marked_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* ... those of them whose functions have all their hints in the source: programs that are no dynamic code but by the marker *)
let hinted_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* The dynamic modules with types inferred but for some names (Anys), a part of dynamic_mods. In them a
   conversion that CPython would not make is an error, which makes one of its names an Any: of an Any
   to a type no hint gives, and a copy of a list made into an Any. *)
let mixed_mods : (string, unit) Hashtbl.t = Hashtbl.create 4

(* The class or Enum [n] of a module of dynamic code, where the program has one of the name alone *)
let class_elsewhere n : ty option =
  let found = Hashtbl.fold (fun md g acc ->
      if not (Hashtbl.mem mixed_mods md || Hashtbl.mem marked_mods md) then acc
      else match Hashtbl.find_opt g n with
        | Some (GClass c) when c.cmod = md && c.tparams = [] && c.chost = None && not c.cbuiltin -> TClass c :: acc
        | Some (GEnum en) when en.emod = md -> TEnum en :: acc
        | _ -> acc) pctx.module_globals [] in
  match found with [ t ] -> Some t | _ -> None

(* Literal[v, ...]: ints, strs, bools or members of one Enum, all of one type (mypy would
   read Literal[1, 'a'] as a union, which the subset does not have yet). *)
let literal_ann menv loc (args : A.expr list) =
  let one (a : A.expr) =
    match a.desc with
    | A.Constant (A.Int s) -> (
      match Int64.of_string_opt s with
      | Some n when Syntax.Int_mode.fits n -> (TInt, LInt n)
      | _ -> error a.loc "integer literal beyond %d bits" (Syntax.Int_mode.word_bits ()))
    | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) -> (
      match Int64.of_string_opt ("-" ^ s) with
      | Some n when Syntax.Int_mode.fits n -> (TInt, LInt n)
      | _ -> error a.loc "integer literal beyond %d bits" (Syntax.Int_mode.word_bits ()))
    | A.Constant (A.Str s) -> (TStr, LStr s)
    | A.Constant (A.Bool v) -> (TBool, LBool v)
    | A.Attribute ({ desc = A.Name n; _ }, m) -> (
      match Hashtbl.find_opt menv.globals n with
      | Some (GEnum en) -> (
        match List.find_index (fun (x, _) -> x = m) en.members with
        | Some k -> (TEnum en, LEnum k)
        | None -> (
          match List.assoc_opt m en.ealiases with
          | Some k -> (TEnum en, LEnum k)
          | None -> error a.loc "%s has no member %s" en.ename m))
      | _ -> error a.loc "a Literal value must be an int, a str, a bool or an Enum member")
    | A.Constant A.None_ -> error a.loc "Literal[None] is not supported yet: write None"
    | _ -> error a.loc "a Literal value must be an int, a str, a bool or an Enum member" in
  match List.map one args with
  | [] -> error loc "Literal[] needs a value"
  | ((b, _) :: _) as vs ->
    List.iter2 (fun (a : A.expr) (t, _) ->
        if not (equal_ty t b) then
          error a.loc "a Literal of values of different types (%s and %s) is not supported yet" (ty_name b) (ty_name t)) args vs;
    literal_ty b (List.map snd vs)

(* The type an annotation names. *)
let rec ann_ty menv (e : A.expr) : ty =
  let of_typing n = Hashtbl.find_opt menv.globals n = Some (GTyping n) in
  (* a Protocol says nothing in dynamic code, as in CPython (Syntax.Dyn_protocols) *)
  let protocol n = match Hashtbl.find_opt menv.globals n with
    | Some (GClass c) -> Hashtbl.mem Syntax.Dyn_protocols.names (c.cmod, c.cname) || (is_protocol c && not (Stdmods.is_std_module c.cmod))
    | _ -> false in
  match e.desc with
  | (A.Name n | A.Subscript ({ desc = A.Name n; _ }, _)) when Hashtbl.mem dynamic_mods !cur_mod && protocol n -> TAny
  | A.Name n when List.mem_assoc n typing_names && of_typing n -> ann_ty menv { e with desc = A.Name (List.assoc n typing_names) }
  | A.Subscript (({ desc = A.Name n; _ } as g), args) when List.mem_assoc n typing_names && of_typing n ->
    ann_ty menv { e with desc = A.Subscript ({ g with desc = A.Name (List.assoc n typing_names) }, args) }
  | A.Name "NoneType" when of_typing "NoneType" -> TNone
  | A.Name n when is_never menv e -> error e.loc "%s is supported as a function's result alone yet" n
  | A.Name "TypeIs" when of_typing "TypeIs" -> error e.loc "TypeIs needs the type it tells of: TypeIs[T]"
  | A.Subscript ({ desc = A.Name "TypeIs"; _ }, _) when of_typing "TypeIs" ->
    error e.loc "TypeIs[T] is supported as the whole result of a function alone (it tells of the argument)"
  (* (a type checker refuses the writes) *)
  | A.Subscript ({ desc = A.Name "ReadOnly"; _ }, t) when of_typing "ReadOnly" -> ann_ty menv t
  (* (abs() of a number is of its own type) *)
  | A.Subscript ({ desc = A.Name "SupportsAbs"; _ }, t) when of_typing "SupportsAbs" ->
    (match ann_ty menv t with
     | (TInt | TFloat | TFixed _) as t -> t
     | t -> error e.loc "SupportsAbs[%s] is not supported yet (SupportsAbs[int] and SupportsAbs[float] are)" (ty_name t))
  (* (a parameter's: Syntax.Typing_forms) *)
  | A.Name (("SupportsInt" | "SupportsFloat") as n) when of_typing n && not (List.mem n fctx.type_vars) ->
    error e.loc "%s is supported only as the whole type of a parameter of a module's function or a method (not __init__), in typed code: write int, float or int | float" n
  | A.Name n when String.length n > 0 && n.[0] = '?' -> TVar n   (* an inference run's placeholder (Implicit) *)
  | A.Name "int" -> TInt
  | A.Name n when n = Syntax.Decorate.any_name -> TAny
  | A.Name "float" -> TFloat
  | A.Name "bool" -> TBool
  | A.Name "str" -> TStr
  | A.Name "bytes" -> TBytes
  | A.Name "bytearray" -> TByteArray
  | A.Constant A.None_ -> TNone
  | A.Constant (A.Str s) -> ann_ty menv (W.parse_string_annotation e.loc s)
  | A.Name n when List.mem n fctx.type_vars -> TVar n
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "Self") -> (
    match (if fctx.self_of <> None then fctx.self_of else fctx.cls) with
    | None -> error e.loc "Self type is only allowed in annotations within class definition (in an Enum's method it is not supported yet)"
    | Some _ when fctx.self_ann = `Static -> error e.loc "Static methods cannot use Self type"
    | Some c when c.ckind = CKProtocol -> error e.loc "Self in a Protocol is not supported yet"
    | Some c -> TClass (self_class c))
  (* array.array[int], array.array[float] (Array_check) *)
  | A.Subscript (a, t) when is_array_type menv a -> (
    match ann_ty menv t with
    | (TInt | TFloat) as t -> TArray t
    | t -> error e.loc "array[%s] is not supported: an array holds ints (array[int]) or floats (array[float])" (ty_name t))
  | _ when is_array_type menv e -> error e.loc "write array[int] or array[float] (mypy --strict: missing type arguments for generic type)"
  (* concurrent.futures's (jobs, SPEC.md 5.3) *)
  | A.Subscript ({ desc = A.Name n; _ }, t) when Hashtbl.find_opt menv.globals n = Some (GTyping "Future") -> TJob (ann_ty menv t)
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "Future") ->
    error e.loc "write Future[T], T the type of the job's result (a bare Future has an implicit Any argument, which mypy --strict rejects)"
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "InterpreterPoolExecutor") -> TExecutor
  | A.Name n when traits_of menv.globals e <> no_traits -> bound_only e.loc n
  | A.Name n when (match Hashtbl.find_opt menv.globals n with Some (GTyping _) -> fixed_of_name n <> None | _ -> false) ->
    TFixed (Option.get (fixed_of_name n))
  | A.Attribute ({ desc = A.Name "snakehead" | A.Attribute ({ desc = A.Name "snakehead"; _ }, "types"); _ }, n) when fixed_of_name n <> None ->
    TFixed (Option.get (fixed_of_name n))
  | A.Subscript ({ desc = A.Name n; _ }, args)
    when (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> c.tparams <> [] | _ -> false) ->
    (* an instance of a generic class: Box[int] *)
    let g = match Hashtbl.find menv.globals n with GClass c -> c | _ -> assert false in
    let args = match args.desc with A.Tuple ts -> ts | _ -> [ args ] in
    if List.length args <> List.length g.tparams then
      error e.loc "%s takes %d type argument(s), not %d" n (List.length g.tparams) (List.length args);
    let tys = List.map (fun (a : A.expr) ->
        let t = ann_ty menv a in
        (* (a thread pool's Future[None]: a Future[Any], which gives None) *)
        let t = if t = TNone && is_pool_future g then TAny else t in
        if t = TNone then error a.loc "None as a type argument is not supported yet";
        t) args in
    (* each argument meets its parameter's bound or constraints (a type parameter of the code
       naming it is checked where that code is instantiated) *)
    (* (its bounds are names of the module that defines it) *)
    let home = match Hashtbl.find_opt pctx.module_globals g.cmod with Some globals -> { globals } | None -> menv in
    let bounds = type_param_bounds home g.tparams in
    List.iter2 (fun (p : A.type_param) ((a : A.expr), t) ->
        match List.assoc_opt p.tname bounds with
        | Some b when not (has_type_var t) && not (!satisfies_hook t b) ->
          error a.loc "%s[%s]: %s does not meet the bound or constraints of %s" n (ty_name t) (ty_name t) p.tname
        | _ -> ()) g.tparams (List.combine args tys);
    if g.ckind = CKProtocol then begin
      let inside = match fctx.cls with Some c -> c.ckind = CKProtocol | None -> !as_base in
      List.iter2 (fun (a : A.expr) t ->
          if has_type_var t && not inside then
            error a.loc "%s[%s], a Protocol given a type parameter of a function or a class, is not supported yet: give it a type" n (ty_name t)) args tys;
      TClass (if inside && List.for_all2 (fun (p : A.type_param) t -> equal_ty t (TVar p.tname)) g.tparams tys && (match fctx.cls with Some c -> c == g | None -> false) then g else protocol_instance ~written:args e.loc g tys)
    end else
    (match given_class g tys with Some c -> TClass c | None -> TClass (instantiate g tys))
  | A.Name n -> (
    match Hashtbl.find_opt menv.globals n with
    (* a bare generic in dynamic code is one of Anys, as mypy takes it (SPEC.md 3.2) *)
    | Some (GClass c) when c.tparams <> [] && Hashtbl.mem dynamic_mods !cur_mod -> TClass (instantiate c (List.map (fun _ -> TAny) c.tparams))
    | Some (GClass c) when c.tparams <> [] ->
      error e.loc "the generic class %s needs its type arguments here: %s[%s]" n n
        (String.concat ", " (List.map (fun (p : A.type_param) -> p.tname) c.tparams))
    | Some (GClass c) -> TClass c
    | Some (GEnum en) -> TEnum en
    | Some (GAlias t) -> t
    | Some (GTyping "TracebackType") -> TTraceback
    | Some (GTyping "Any") -> TAny
    | None when n = Syntax.Exit_args.traceback -> TTraceback
    | None when n = "object" -> TAny   (* SPEC.md 8.1 item 30: the Any-like top type *)
    | _ when n = "list" && Hashtbl.mem dynamic_mods !cur_mod -> TList TAny
    | _ when n = "tuple" && Hashtbl.mem dynamic_mods !cur_mod -> TTupleOf TAny
    (* (no dict or set has keys of any type but as an Any) *)
    | _ when (n = "dict" || n = "set" || n = "frozenset") && Hashtbl.mem dynamic_mods !cur_mod -> TAny
    | _ when List.mem_assoc n bare_generics ->
      (* mypy --strict (disallow_any_generics): a bare generic type would have Any arguments *)
      error e.loc "%s needs its type arguments: write %s (a bare generic type has implicit Any arguments, which mypy --strict rejects)"
        n (List.assoc n bare_generics)
    (* a cdata's class (Cdata_check), which a program cannot name: only in a type's own text
       (ty_name's), which the inference reads back, placed on line 1 *)
    | None when e.loc.line = 1 && !cdata_class n <> None -> TClass (Option.get (!cdata_class n))
    (* (so is a class of another module of dynamic code, whose objects this one holds without an import of it: the only one of
       the name in the program) *)
    | None when e.loc.line = 1 && (Hashtbl.mem mixed_mods !cur_mod || Hashtbl.mem marked_mods !cur_mod) && class_elsewhere n <> None ->
      Option.get (class_elsewhere n)
    | _ -> (
      (* a class of a module the program reads but this one does not import (a host stub's) *)
      match List.find_opt (fun (c : cls) -> c.cname = n && c.chost <> None) !all_classes with
      | Some c when py_module_of c <> "" -> error e.loc "unknown type %s: import it (from %s import %s)" n (py_module_of c) n
      | _ -> cycle_not_ready e.loc n; error e.loc "unknown type %s" n))
  | A.Subscript ({ desc = A.Name "Literal"; _ }, args) when Hashtbl.find_opt menv.globals "Literal" = Some (GTyping "Literal") ->
    literal_ann menv e.loc (match args.desc with A.Tuple ts -> ts | _ -> [ args ])
  | A.Subscript ({ desc = A.Name n; _ }, base) when String.starts_with ~prefix:Syntax.New_types.form n ->
    let k = String.length Syntax.New_types.form in
    let name = String.sub n k (String.length n - k) in
    (match ann_ty menv base with
     | (TInt | TFloat | TStr | TBytes) as t -> TLiteral (t, [ LStr (Printf.sprintf "%s%s.%s" new_type_mark !Hir.cur_mod name) ])
     | t -> error base.loc "NewType of a %s is not supported yet (of int, float, str and bytes it is)" (ty_name t))
  (* os.PathLike[str]: the Protocol of stdlib/os, which is of strs alone; as are its DirEntry and
     tempfile's TemporaryDirectory, generic in typeshed *)
  | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Name "str"; _ })
    when (match Hashtbl.find_opt menv.globals n with
        | Some (GClass c) -> List.mem c.cname [ "PathLike"; "DirEntry"; "TemporaryDirectory" ] && Stdmods.is_std_module c.cmod | _ -> false) ->
    ann_ty menv { e with desc = A.Name n }
  (* ExceptionGroup[ValueError]: its exceptions are BaseExceptions to the checker *)
  | A.Subscript (({ desc = A.Name n; _ } as c), _)
    when (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> is_group c || is_base_group c | _ -> false) -> ann_ty menv c
  | A.Subscript ({ desc = A.Name "list"; _ }, t) -> TList (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple [ t; { desc = A.Constant A.Ellipsis; _ } ]; _ }) ->
    TTupleOf (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, args)
    when List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) (match args.desc with A.Tuple ts -> ts | _ -> [ args ]) ->
    error e.loc "a tuple type with items unpacked in it (*tuple[T, ...]) is not supported yet: write tuple[A, B] of a fixed length, or tuple[T, ...]"
  | A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple ts; _ }) ->
    TTuple (List.map (ann_ty menv) ts)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, t) -> TTuple [ ann_ty menv t ]
  | A.Subscript ({ desc = A.Name "Iterator"; _ }, t) -> TIter (ann_ty menv t)
  | A.Subscript ({ desc = A.Name (("dict_keys" | "dict_values" | "dict_items") as n); _ }, { desc = A.Tuple [ k; v ]; _ })
    when Stdmods.in_std_module () && Hashtbl.find_opt menv.globals n = Some (GTyping n) ->
    (* a standard module's method giving a view of the dict it holds (_collections_abc's names) *)
    TDictView ((match n with "dict_keys" -> VKeys | "dict_values" -> VValues | _ -> VItems), ann_ty menv k, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "Iterable"; _ }, t) when Stdmods.in_std_module () ->
    (* a standard module's parameter: an iterator, which a call makes of a list or a str
       (Check_generics.infer_generic), as CPython's C code calls iter() on what it is given *)
    TIter (ann_ty menv t)
  | A.Subscript ({ desc = A.Name ("Iterable" | "Sequence" | "Mapping" as n); _ }, _) when Hashtbl.find_opt menv.globals n = Some (GTyping n) ->
    error e.loc "%s is supported as the type of a parameter of a module's function or a method, alone or with None, or as its type parameter's bound: write %s here"
      n (match n with "Iterable" -> "list[T] or Iterator[T]" | "Sequence" -> "list[T] or tuple[T, ...]" | _ -> "dict[K, V]")
  | A.Subscript ({ desc = A.Name "Generator"; _ }, { desc = A.Tuple [ y; s; r ]; _ }) ->
    TGen (ann_ty menv y, ann_ty menv s, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Generator"; _ } as g, args) when (match args.desc with A.Tuple ts -> List.length ts = 2 | _ -> true) ->
    (* (S and R are None where they are left out) *)
    let none = A.mk (A.Constant A.None_) args.loc in
    ann_ty menv { e with desc = A.Subscript (g, { args with desc = A.Tuple (match args.desc with A.Tuple ts -> ts @ [ none ] | _ -> [ args; none; none ]) }) }
  | A.Subscript ({ desc = A.Name "Generator"; _ }, _) -> error e.loc "write Generator[Y, S, R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, { desc = A.Tuple [ { desc = A.Constant A.None_; _ }; { desc = A.Constant A.None_; _ }; t ]; _ }) ->
    TCoro (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, _) -> error e.loc "write Coroutine[None, None, T] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Callable"; _ }, { desc = A.Tuple [ { desc = A.List ps; _ }; r ]; _ })
    when Hashtbl.find_opt menv.globals "Callable" = Some (GTyping "Callable") ->
    TFunc (List.map (ann_ty menv) ps, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Callable"; _ }, _) -> error e.loc "write Callable[[A, B], R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "type"; _ }, { desc = A.Name "BaseException"; _ }) -> TExcType
  | A.Subscript ({ desc = A.Name "type"; _ }, t) -> (
    (* a type object (reflection's step 2, SPEC.md 3.6): a class's, an Enum's, a built-in
       scalar's, or any (type[Any]) *)
    match ann_ty menv t with
    | TClass c when c.tparams = [] && c.targs = [] && not (is_protocol c) -> TType (TClass c)
    | (TEnum _ | TInt | TFloat | TBool | TStr | TAny) as b -> TType b
    | TVar _ as b -> TType b   (* def register[T](cls: type[T]) -> type[T] *)
    | b -> error t.loc "type[%s] is not supported yet (a class, an Enum, int, float, bool, str or Any)" (ty_name b))
  | A.Subscript ({ desc = A.Name "Optional"; _ }, t) when Hashtbl.find_opt menv.globals "Optional" = Some (GTyping "Optional") ->
    (* Optional[T] (from typing) is T | None *)
    union_ty e.loc [ (t.loc, ann_ty menv t); (e.loc, TNone) ]
  | A.Subscript ({ desc = A.Name "Union"; _ }, args) when Hashtbl.find_opt menv.globals "Union" = Some (GTyping "Union") ->
    (* Union[A, B] (from typing) is A | B *)
    union_ann e.loc (List.map (fun (x : A.expr) -> (x.loc, ann_ty menv x)) (match args.desc with A.Tuple ts -> ts | _ -> [ args ]))
  | A.BinOp (_, A.BitOr, _) ->
    let rec leaves (x : A.expr) = match x.desc with A.BinOp (a, A.BitOr, b) -> leaves a @ leaves b | _ -> [ x ] in
    let ls = leaves e in
    (* (a dict or a set of dynamic code, held as an Any, beside another type: an Any holds either) *)
    let held (x : A.expr) = match x.desc with
      | A.Name ("dict" | "set" | "frozenset") -> Hashtbl.mem dynamic_mods !cur_mod && ann_ty menv x = TAny
      | _ -> false in
    let none (x : A.expr) = x.desc = A.Constant A.None_ in
    if List.exists held ls && List.exists (fun x -> not (held x || none x)) ls then (List.iter (fun x -> if not (none x) then ignore (ann_ty menv x)) ls; TAny)
    else union_ann e.loc (List.map (fun (x : A.expr) -> (x.loc, ann_ty menv x)) ls)
  | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Tuple [ k; v ]; _ }) when n = Syntax.Memo.table ->
    (* functools.cache's: a tuple of the arguments, each of a type that can be a key itself *)
    let kt = ann_ty menv k in
    (match kt with
     | TTuple ts ->
       List.iter (fun t ->
           if not (hashable t) then
             error k.loc "a cached function's parameters are its key, and a %s is not hashable or not supported in one yet" (ty_name t);
           require_hashable `Key k.loc t) ts
     | _ -> ());
    TDict (kt, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "dict"; _ }, { desc = A.Tuple [ k; v ]; _ }) ->
    let kt = ann_ty menv k in
    require_hashable ~decl:true `Key k.loc kt;
    TDict (kt, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "set"; _ }, t) ->
    let et = ann_ty menv t in
    require_hashable ~decl:true `Elt t.loc et;
    TSet et
  | A.Subscript ({ desc = A.Name "frozenset"; _ }, t) ->
    let et = ann_ty menv t in
    require_hashable ~decl:true `Elt t.loc et;
    TFrozenSet et
  | A.Subscript ({ desc = A.Name "dict"; _ }, _) -> error e.loc "write dict[K, V] or set[T]"
  | A.Subscript ({ desc = A.Name "Annotated"; _ }, _) when annotated_parts menv e <> None -> (
    match Option.get (annotated_parts menv e) with
    (* a cdata: the first extra says its C type (docs/ffi.md, "snakehead.ffi") *)
    | { desc = A.Attribute ({ desc = A.Name r; _ }, "CData"); _ }, x :: _ when ffi_module menv r <> None -> (
      match x.desc with
      | A.Constant (A.Str text) -> !cdata_annotation (Option.get (ffi_module menv r)) x.loc text
      | _ -> error x.loc "Annotated[%s.CData, ...] takes the C type as a literal string: Annotated[%s.CData, \"int *\"]" r r)
    (* a library that ffi.dlopen opened *)
    | { desc = A.Name "Any"; _ }, [ { desc = A.Attribute ({ desc = A.Name r; _ }, "dlopen"); loc } ] when ffi_module menv r <> None ->
      !library_type (Option.get (ffi_module menv r)) loc
    | t, _ -> ann_ty menv t)
  | A.Attribute ({ desc = A.Name r; _ }, "Kind") when is_reflect_module menv r -> TEnum Reflect_types.kind_enum
  | A.Attribute ({ desc = A.Name r; _ }, "FieldInfo") when is_reflect_module menv r -> TClass Reflect_types.field_info
  | A.Subscript ({ desc = A.Attribute ({ desc = A.Name r; _ }, ("Method0" | "Method1" | "Method2" | "Method3" | "Method4" as m)); _ }, args)
    when is_reflect_module menv r ->
    (* reflect.MethodN[R, A1, ..., An]: a method read by name (step 3), a function value of that signature *)
    let ts = List.map (fun (t : A.expr) -> match t.desc with A.Constant A.None_ -> TNone | _ -> ann_ty menv t)
        (match args.desc with A.Tuple xs -> xs | _ -> [ args ]) in
    let n = Char.code m.[6] - Char.code '0' in
    if List.length ts <> n + 1 then
      error e.loc "reflect.%s takes the return type and %s" m
        (match n with 0 -> "no parameter type" | 1 -> "one parameter type" | n -> string_of_int n ^ " parameter types");
    TFunc (List.tl ts, List.hd ts)
  | A.Attribute ({ desc = A.Name r; _ }, n) when is_reflect_module menv r -> error e.loc "snakehead.reflect has no type %s" n
  | A.Attribute ({ desc = A.Name r; _ }, "CData") when ffi_module menv r <> None ->
    error e.loc "%s.CData alone does not say the C type: write Annotated[%s.CData, \"int *\"] (from typing import Annotated)" r r
  | A.Attribute _ when W.dotted_name e <> None ->
    (* module.Class (in a string annotation: the module loader rewrote the others) *)
    ann_ty menv { e with desc = A.Name (Option.get (W.dotted_name e)) }
  | A.Subscript (({ desc = A.Attribute _; _ } as f), args) when W.dotted_name f <> None ->
    (* module.Class[T], as inference may write a generic class that `import module` gives *)
    ann_ty menv { e with desc = A.Subscript ({ f with desc = A.Name (Option.get (W.dotted_name f)) }, args) }
  | A.List [ _ ] -> error e.loc "[...] is not a type: write list[T] for a list"
  | A.List _ -> error e.loc "[...] is not a type: write list[T] for a list, tuple[A, B] for a tuple"
  | _ -> error e.loc "unsupported type annotation"

(* The bounds and constraints of type parameters: `T: Shape` (a class, or int, float, str,
   bool) and `T: (int, str)`. *)
and type_param_bounds ?home menv (tps : A.type_param list) =
  match home with
  (* (another module's: its hints are read as there, where a class is no Any that dynamic code has) *)
  | Some m when m <> !cur_mod ->
    let was = !cur_mod in
    cur_mod := m;
    Fun.protect ~finally:(fun () -> cur_mod := was) (fun () -> type_param_bounds menv tps)
  | _ ->
  let plain (b : A.expr) =
    let t = ann_ty menv b in
    if has_type_var t then error b.loc "a bound that names a type parameter is not supported yet";
    let rec one = function
      | TInt | TFloat | TStr | TBool | TBytes | TByteArray | TClass _ -> true
      | TTuple (_ :: _ as ts) -> List.for_all one ts
      | _ -> false in
    (match t with
     | t when one t -> ()
     | t -> error b.loc "a bound of type %s is not supported yet (a class, int, float, str, bool, bytes, bytearray or a tuple of those is)" (ty_name t));
    t in
  List.filter_map (fun (t : A.type_param) ->
      match t.tbound with
      | None -> None
      | Some b when traits_of menv.globals b <> no_traits -> (
          match b.desc with
          | _ when (traits_of menv.globals b).ordered -> Some (t.tname, TOrdered)
          | _ when (traits_of menv.globals b).numeric -> Some (t.tname, TConstraints !numeric)
          (* (what is given for one that is hashed: Passes.hashed_type_args) *)
          | A.Name n -> (match Hashtbl.find_opt menv.globals n with
              | Some (GClass p) when p.fields <> [] || p.methods <> [] -> Some (t.tname, TBound (TClass p))
              | _ -> None)
          | _ -> None)
      | Some { desc = A.Tuple cs; loc } ->
        if List.length cs < 2 then error loc "a type parameter needs two constraints or more";
        let ts = List.map plain cs in
        List.iter (fun a -> if List.length (List.filter (equal_ty a) ts) > 1 then error loc "%s is given twice" (ty_name a)) ts;
        if List.length (List.filter is_cdata_class ts) > 1 then
          error loc "two cdata as constraints of a type parameter are not supported: write one function for each C type (an array is taken where a pointer to its items is)";
        Some (t.tname, TConstraints ts)
      | Some b -> Some (t.tname, TBound (plain b))) tps
