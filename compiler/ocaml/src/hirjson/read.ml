(* SPDX-License-Identifier: MIT *)
(* The checked program back from its JSON (Write; docs/design/hir-json.md): the HIR, and the
   checker's tables beside it that the analyses and the lowering read (Hir.mod_pynames,
   Context.mod_inits...), so that Passes.analyse and Lowering.Decls run on it as on a program
   Front.load_program checked.

   The reader is strict: another version, a missing key, a key it does not know, an index out of
   its table is an error naming the entry ("functions[12]: ..."), a [Failure].

   The HIR's records name each other in cycles. An entry is made in two steps: first the record
   with its immutable fields, when something first names it (what those hold was made before it
   when the checker made it, so this ends; a file where it does not is an error), then, once
   every entry is made, its mutable fields. *)

module Json = Syntax.Json

module A = Syntax.Ast
open Hir

type json = Json.t

(* -- values ------------------------------------------------------------------------------ *)

let bad fmt = Printf.ksprintf failwith fmt

(* [f ()], its error said to be of [what]. *)
let within what f = try f () with Failure m -> bad "%s: %s" what m

let kind_of : json -> string = function
  | Json.Assoc _ -> "an object" | Json.List _ -> "a list" | Json.String _ -> "a string" | Json.Int _ -> "an integer" | Json.Bool _ -> "a boolean"
  | Json.Float _ -> "a number that is no integer" | Json.Null -> "null"

let expected what j = bad "expected %s, not %s" what (kind_of j)

let int : json -> int = function Json.Int n -> n | j -> expected "an integer" j
let bool : json -> bool = function Json.Bool b -> b | j -> expected "a boolean" j
let text : json -> string = function Json.String s -> s | j -> expected "a string" j
let list f : json -> _ = function Json.List xs -> List.map f xs | j -> expected "a list" j
let each f = function Json.List xs -> List.iter f xs | j -> expected "a list" j
let opt f : json -> _ = function Json.Null -> None | j -> Some (f j)
let named what to_string all j = Format.named what to_string all (text j)

let int64 j = match Int64.of_string_opt (text j) with Some n -> n | None -> bad "%S is no 64-bit integer" (text j)

let hex j =
  let s = text j in
  let digit c = match c with
    | '0' .. '9' -> Char.code c - 48
    | 'a' .. 'f' -> Char.code c - 87
    | _ -> bad "%S is not in hexadecimal" s in
  if String.length s mod 2 <> 0 then bad "%S is not in hexadecimal" s;
  String.init (String.length s / 2) (fun i -> Char.chr ((digit s.[2 * i] * 16) + digit s.[(2 * i) + 1]))

let float_bits j =
  let s = hex j in
  if String.length s <> 8 then bad "a float has 16 hexadecimal digits";
  Int64.float_of_bits (String.get_int64_be s 0)

let loc : json -> loc = function
  | Json.List [ Json.Int line; Json.Int col; Json.Int end_line; Json.Int end_col ] -> { line; col; end_line; end_col }
  | j -> expected "a place [line, column, end line, end column]" j

(* An object being read: each key once, none left at the end. *)
type fields = { of_ : (string * json) list; mutable read : string list }

let get o k =
  match List.assoc_opt k o.of_ with
  | Some v -> o.read <- k :: o.read; (fun f -> try f v with Failure m -> bad "%s: %s" k m)
  | None -> bad "no key %S" k

let obj (j : json) f =
  match j with
  | Json.Assoc fields ->
    let o = { of_ = fields; read = [] } in
    let x = f o in
    if List.compare_lengths o.read fields <> 0 then
      (match List.find_opt (fun (k, _) -> not (List.mem k o.read)) fields with
       | Some (k, _) -> bad "unknown key %S" k
       | None -> bad "a key comes twice");
    x
  | j -> expected "an object" j

(* A node: an object whose "k" says what it is. *)
let node j f = obj j (fun o -> let k = get o "k" text in f k o)
let unknown what k = bad "%S is no %s" k what

(* a text of the program's: a constant *)
let constant_text j = match j with Json.String s -> s | j -> obj j (fun o -> get o "hex" hex)

let str j =
  let s = constant_text j in
  (* (a name with the mark of the program's own, beside which the C++ names are chosen: Syntax.Own_member) *)
  Syntax.Own_member.meet_marked s;
  s

(* -- syntax ------------------------------------------------------------------------------ *)

let constant j : A.constant =
  node j (fun k o ->
      match k with
      | "int" -> A.Int (get o "text" str)
      | "float" -> Float (get o "bits" float_bits, get o "text" str)
      | "imag" -> Imag (get o "bits" float_bits)
      | "str" -> Str (get o "value" constant_text)
      | "bytes" -> Bytes (get o "hex" hex)
      | "bool" -> Bool (get o "value" bool)
      | "none" -> None_
      | "ellipsis" -> Ellipsis
      | k -> unknown "constant" k)

let rec syntax j : A.expr =
  node j (fun k o ->
      let loc = get o "loc" loc in
      let one k = get o k syntax and maybe k = get o k (opt syntax) and many k = get o k (list syntax) in
      let generators () = get o "generators" (list comprehension) in
      let desc : A.expr_desc = match k with
        | "bool_op" -> BoolOp (get o "op" (named "operator" Format.boolop Format.boolops), many "operands")
        | "named_expr" -> NamedExpr (one "target", one "value")
        | "bin_op" -> BinOp (one "left", get o "op" (named "operator" Format.binop Format.binops), one "right")
        | "unary_op" -> UnaryOp (get o "op" (named "operator" Format.unaryop Format.unaryops), one "operand")
        | "lambda" -> Lambda (get o "args" arguments, one "body")
        | "if_exp" -> IfExp (one "test", one "then", one "else")
        | "dict" -> Dict (get o "keys" (list (opt syntax)), many "values")
        | "set" -> Set (many "items")
        | "list_comp" -> ListComp (one "item", generators ())
        | "set_comp" -> SetComp (one "item", generators ())
        | "dict_comp" -> DictComp (one "key", one "value", generators ())
        | "generator_exp" -> GeneratorExp (one "item", generators ())
        | "yield" -> Yield (maybe "value")
        | "yield_from" -> YieldFrom (one "value")
        | "await" -> Await (one "value")
        | "compare" -> Compare (one "left", get o "ops" (list (named "operator" Format.cmpop Format.cmpops)), many "operands")
        | "call" -> Call (one "function", many "args", get o "keywords" (list keyword))
        | "formatted_value" -> FormattedValue (one "value", get o "conversion" int, maybe "spec")
        | "joined_str" -> JoinedStr (many "parts")
        | "constant" -> Constant (get o "value" constant)
        | "attribute" -> Attribute (one "value", get o "name" str)
        | "subscript" -> Subscript (one "value", one "index")
        | "starred" -> Starred (one "value")
        | "name" -> Name (get o "name" str)
        | "list" -> List (many "items")
        | "tuple" -> Tuple (many "items")
        | "slice" -> Slice (maybe "start", maybe "stop", maybe "step")
        | k -> unknown "syntax node" k in
      { A.desc; loc })

and comprehension j : A.comprehension =
  obj j (fun o -> { A.target = get o "target" syntax; iter = get o "iter" syntax; ifs = get o "ifs" (list syntax) })

and keyword j : A.keyword =
  obj j (fun o -> { A.arg = get o "name" (opt str); value = get o "value" syntax; kloc = get o "loc" loc })

and arguments j : A.arguments =
  obj j (fun o ->
      { A.posonlyargs = get o "positional_only" (list argument); args = get o "args" (list argument);
        vararg = get o "var_args" (opt argument); kwonlyargs = get o "keyword_only" (list argument);
        kw_defaults = get o "keyword_defaults" (list (opt syntax)); kwarg = get o "var_keywords" (opt argument);
        defaults = get o "defaults" (list syntax) })

and argument j : A.arg =
  obj j (fun o -> { A.name = get o "name" str; annotation = get o "annotation" (opt syntax); aloc = get o "loc" loc })

let type_param j : A.type_param =
  obj j (fun o -> { A.tname = get o "name" str; tbound = get o "bound" (opt syntax); tloc = get o "loc" loc })

let h1 j = H1.Lower.of_syntax (syntax j)

(* A definition's syntax, without what the format leaves out (Write.definition). *)
let definition o fname : H1.Tree.funcdef = H1.Lower.of_def @@
  { fname; body = []; returns = None; is_async = get o "async" bool; type_params = get o "type_params" (list type_param);
    decorators = get o "decorators" (list syntax);
    fargs = { posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }

(* -- the tables -------------------------------------------------------------------------- *)

type 'a table = { tname : string; rows : json array; made : 'a option array; busy : bool array }

type r = {
  types : ty table;
  builtins : builtin table;
  classes : cls table;
  enums : enum_ table;
  fields : field table;
  functions : func table;
  methods : meth table;
  variables : var table;
  constants : const table;
  places : (int, loc) Hashtbl.t;  (** the statements' places by id (Hir.module_.stmt_locs), one for the program *)
  stmts : (int, (json * stmt) list) Hashtbl.t;  (** the statements read, by id: see [stmt] *)
  mutable shown : ((unit -> string) * string * int * string) list;
      (** the functions and methods a traceback names otherwise: module (once the classes are
          read), name, line, that name *)
  mutable passing : (string * A.loc) list;  (** the functions with exceptions_pass, by module *)
}

let entry (t : 'a table) (make : json -> 'a) i =
  if i < 0 || i >= Array.length t.rows then bad "%s has no entry %d" t.tname i;
  match t.made.(i) with
  | Some x -> x
  | None ->
    let what = Printf.sprintf "%s[%d]" t.tname i in
    if t.busy.(i) then bad "%s is part of its own definition" what;
    t.busy.(i) <- true;
    let x = within what (fun () -> make t.rows.(i)) in
    t.made.(i) <- Some x;
    x

(* The keys of a row its first step reads; the second step reads the whole row. *)
let peek (j : json) = match j with Json.Assoc of_ -> { of_; read = [] } | j -> expected "an object" j
let made_from o keys = List.iter (fun k -> get o k ignore) keys

(* The compiler's own records of the runtime's classes, which its passes know by identity. *)
let own_classes =
  List.map snd Semantic.Exceptions.classes
  @ [ Semantic.Exceptions.frozen_instance_error; Semantic.Exceptions.ffi_error; Semantic.Decl.awaitable_cls; Semantic.Reflect_types.field_info;
      Semantic.Reflect_types.dc_field ]

let own_class r ~name ~builtin ~host =
  match List.find_opt (fun (c : cls) -> c.cname = name && c.cbuiltin = builtin && c.chost = host) own_classes with
  | Some c when builtin || host <> None ->
    if Array.exists (function Some d -> d == c | None -> false) r.classes.made then bad "the class %s of the runtime comes twice" name;
    Some c
  | _ -> None

(* -- types ------------------------------------------------------------------------------- *)

let rec ty r j = entry r.types (type_row r) (int j)

and type_row r j : ty =
  node j (fun k o ->
      let ty = ty r in
      let one k = get o k ty and many k = get o k (list ty) in
      match k with
      | "int" -> TInt
      | "float" -> TFloat
      | "bool" -> TBool
      | "str" -> TStr
      | "bytes" -> TBytes
      | "bytearray" -> TByteArray
      | "array" -> TArray (one "item")
      | "none" -> TNone
      | "list" -> TList (one "item")
      | "tuple" -> TTuple (many "items")
      | "tuple_of" -> TTupleOf (one "item")
      | "class" -> TClass (get o "class" (cls r))
      | "optional" -> TOptional (one "item")
      | "iterator" -> TIter (one "item")
      | "generator" -> TGen (one "yields", one "sends", one "returns")
      | "coroutine" -> TCoro (one "result")
      | "job" -> TJob (one "result")
      | "executor" -> TExecutor
      | "dict" -> TDict (one "key", one "value")
      | "dict_view" -> TDictView (get o "view" (named "view" Format.dview Format.dviews), one "key", one "value")
      | "set" -> TSet (one "item")
      | "frozenset" -> TFrozenSet (one "item")
      | "exception_type" -> TExcType
      | "traceback" -> TTraceback
      | "enum" -> TEnum (get o "enum" (enum r))
      | "fixed" -> TFixed (get o "fixed" (named "fixed-width type" Format.fixed Format.fixeds))
      | "function" -> TFunc (many "params", one "result")
      | "type_var" -> TVar (get o "name" str)
      | "union" -> TUnion (many "members")
      | "any" -> TAny
      | "type" -> TType (one "of")
      | "maybe" -> TMaybe (one "item")
      | "literal" -> TLiteral (one "base", get o "values" (list literal))
      | k -> unknown "type" k)

and literal j =
  node j (fun k o ->
      match k with
      | "int" -> LInt (get o "value" int64)
      | "str" -> LStr (get o "value" constant_text)
      | "bool" -> LBool (get o "value" bool)
      | "enum" -> LEnum (get o "member" int)
      | k -> unknown "literal" k)

(* -- declarations, their first step --------------------------------------------------------- *)

and enum r j = entry r.enums (fun j ->
    let o = peek j in
    let emod = get o "module" str and ename = get o "name" str in
    let value j = node j (fun k o -> match k with
        | "int" -> EInt (get o "value" int64)
        | "str" -> EStr (get o "value" constant_text)
        | k -> unknown "member's value" k) in
    if emod = Semantic.Reflect_types.runtime_mod && ename = Semantic.Reflect_types.kind_enum.ename then Semantic.Reflect_types.kind_enum
    else
      { ename; emod; eloc = get o "loc" loc; edoc = get o "doc" (opt str);
        ekind = get o "kind" (named "kind of enum" Format.ekind Format.ekinds);
        members = get o "members" (list (fun j -> obj j (fun o -> (get o "name" str, get o "value" value))));
        emethods = []; ealiases = []; estatics = []; eprops = []; estr = None; erepr = None }) (int j)

and cls r j = entry r.classes (fun j ->
    let o = peek j in
    let name = get o "name" str and builtin = get o "builtin" bool in
    let host = get o "host" (opt (fun j -> obj j (fun o -> (get o "cpp" str, get o "module" (opt str))))) in
    Option.iter (fun (cpp, m) -> Option.iter (Hashtbl.replace host_pymods cpp) m) host;
    let host = Option.map fst host in
    match own_class r ~name ~builtin ~host with
    | Some c -> c
    | None -> { (Semantic.Context.builtin_class name None) with cloc = get o "loc" loc; cbuiltin = builtin; chost = host; cself = get o "is_self" bool }) (int j)

and field r j = entry r.fields (fun j ->
    let o = peek j in
    { fname = get o "name" str; fty = get o "type" (ty r); floc = get o "loc" loc; fdefault = None;
      fopts =
        { finit = get o "init" bool; frepr = get o "repr" bool; fcompare = get o "compare" bool; fhash = get o "hash" (opt bool);
          fkw_only = get o "keyword_only" bool; ffactory = get o "factory_syntax" (opt h1); ffactory_x = None;
          finitvar = get o "init_var" bool; ftags_src = get o "tags_syntax" (list h1); ftags = [];
          fmeta_src = get o "metadata_syntax" (list (pair h1)); fmeta = [] } }) (int j)

and pair : 'a. (json -> 'a) -> json -> string * 'a = fun f j -> obj j (fun o -> (get o "name" str, get o "value" f))

and signature r o = { params = get o "params" (list (param r)); ret = get o "result" (ty r) }

and param r j =
  obj j (fun o ->
      let p = { pname = get o "name" str; pty = get o "type" (ty r); pdefault = get o "default" (opt (expr r)); pvar = get o "var" (var r);
                pkind = get o "kind" (named "kind of parameter" Format.pkind Format.pkinds) } in
      let lent = get o "lent" (named "way a list is lent" Format.lent Format.lents) in
      Hashtbl.replace Semantic.Given.read p.pvar.vid lent;
      Hashtbl.replace Semantic.Given.fixed p.pvar.vid lent;
      p)

and extern o = { cpp = get o "cpp" str; reenters = get o "reenters" bool; allocates = get o "allocates" bool }

and meth r j = entry r.methods (fun j ->
    let o = peek j in
    let mname = get o "name" str in
    (* its setter waits for the second step *)
    let host j = let o = peek j in
      let h = extern o in if get o "property" bool then Hashtbl.replace host_properties h.cpp (); h in
    { mname; mcls = get o "class" (cls r); msig = signature r o; mbody = []; mloc = get o "loc" loc; mdoc = get o "doc" (opt str);
      mast = definition o mname; mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = get o "noalloc" (opt loc);
      mnoraise = get o "noraise" (opt loc); munsafe = None; mhost = get o "host" (opt host); mmono = [] }) (int j)

(* (a traceback's name is kept by its module's file, which the modules give, read last) *)
and func r j = entry r.functions (fun j ->
    let o = peek j in
    let name = get o "name" str and floc_ = get o "loc" loc in
    let fmod = get o "module" str in
    if get o "exceptions_pass" bool then r.passing <- (fmod, floc_) :: r.passing;
    Option.iter (fun shown -> r.shown <- ((fun () -> fmod), name, floc_.line, shown) :: r.shown) (get o "traceback_name" (opt str));
    { name; floc_; fsig = signature r o; body = []; fdoc = get o "doc" (opt str); fast = definition o name;
      generator = get o "yields" (opt (ty r)); raises = []; fails = false; extern = get o "host" (opt (fun j -> obj j extern));
      noalloc = get o "noalloc" (opt loc); noraise = get o "noraise" (opt loc); unsafe = None; captures = []; captures_self = None;
      fmod; fcname = get o "cpp_name" (opt str); mono = []; keyed = not_keyed }) (int j)

and var r j = entry r.variables (fun j ->
    let o = peek j in
    let vname = get o "name" str and vglobal = get o "global" (opt str) in
    if get o "rebound" bool then
      (match vglobal with
       | Some m -> Hashtbl.replace rebound_vars (m, vname) ()
       | None -> bad "a rebound variable is a module's");
    { vname; vglobal; vty = get o "type" (ty r); vid = get o "id" int; raw = get o "raw" bool; boxed = get o "boxed" bool;
      cname_ = get o "cpp_name" str; vmaybe = get o "maybe_unbound" bool; vforward = get o "forward_flag" (opt str) }) (int j)

and const r j = entry r.constants (fun j ->
    obj j (fun o ->
        let runtime j = node j (fun k o -> match k with
            | "sys_argv" -> SysArgv
            | "host_value" -> HostValue (get o "cpp" str)
            | k -> unknown "constant of the runtime's" k) in
        { kname = get o "name" str; kmod = get o "module" str; kty = get o "type" (ty r); kcls = get o "class" (opt (cls r));
          kruntime = get o "runtime" (opt runtime); kint = get o "int" (opt int64); kvalue = get o "value" (expr r) })) (int j)

(* -- expressions ------------------------------------------------------------------------- *)

and expr r j : expr =
  node j (fun k o ->
      let t = get o "type" (ty r) and loc = get o "loc" loc in
      let one k = get o k (expr r) and many k = get o k (list (expr r)) in
      let value () = one "value" and member () = get o "member" int and order () = get o "order" (list int) in
      let cls () = get o "class" (cls r) and field () = get o "field" (field r) and func () = get o "function" (func r) in
      let meth () = get o "method" (meth r) and type_args () = get o "type_args" (list (ty r)) in
      let binop () = get o "op" (named "operator" Format.binop Format.binops) in
      let cmpop = named "operator" Format.cmpop Format.cmpops in
      let overflows () = ignore (get o "overflows" bool) in   (* (for other readers: the analyses find it again) *)
      let e = match k with
        | "int" -> Int (get o "value" int64)
        | "big_int" ->
          let s = get o "value" text in
          BigInt (match Syntax.Bigint.of_string_opt s with Some n -> n | None -> bad "%S is no integer" s)
        | "float" -> Float (get o "bits" float_bits, get o "text" str)
        | "bool" -> Bool (get o "value" bool)
        | "str" -> Str (get o "value" constant_text)
        | "bytes" -> Bytes (get o "hex" hex)
        | "none" -> None_
        | "local" -> Local (get o "var" (var r))
        | "const" -> Const (get o "const" (const r))
        | "self" -> Self
        | "field" -> Field (one "object", cls (), field ())
        | "call" -> Call (get o "callee" (callee r), many "args", order ())
        | "arith" -> overflows (); Arith (binop (), one "left", one "right")
        | "neg" -> Neg (value ())
        | "not" -> Not (value ())
        | "compare" -> Compare (get o "op" cmpop, one "left", one "right")
        | "chain" -> Chain (many "operands", get o "ops" (list cmpop))
        | "and" -> And (many "operands")
        | "or" -> Or (many "operands")
        | "if_exp" -> IfExp (one "test", one "then", one "else")
        | "index" -> Index (one "object", one "index")
        | "list" -> ListLit (many "items")
        | "tuple" -> TupleLit (many "items")
        | "pack" -> Pack (get o "items" (list (fun j -> obj j (fun o -> (get o "value" (expr r), get o "spread" bool)))))
        | "format" -> Format (get o "parts" (list (fpart r)))
        | "to_float" -> overflows (); ToFloat (value ())
        | "widen" -> Widen (value ())
        | "to_union" -> ToUnion (member (), value ())
        | "widen_union" -> WidenUnion (value ())
        | "union_cast" -> UnionCast (value ())
        | "union_get" -> UnionGet (value (), member ())
        | "is_instance" -> IsInstance (value (), member ())
        | "instance_of" -> InstanceOf (value (), cls ())
        | "narrowed_as" -> NarrowedAs (value (), cls (), get o "attribute" (opt str), get o "use" none_use)
        | "type_of" -> TypeOf (value ())
        | "type_ref" -> TypeRef (get o "of" (ty r))
        | "closure" -> Closure (func ())
        | "func_ref" -> FuncRef (func ())
        | "generic_ref" -> GenericRef (func (), type_args ())
        | "bound_method" -> BoundMethod (one "object", meth ())
        | "not_none" -> NotNone (value (), get o "use" none_use)
        | "has_field" -> HasField (one "object", field (), get o "optional" bool)
        | "call_value" -> CallValue (one "function", many "args", order ())
        | "truth" -> Truth (value ())
        | "is_none" -> IsNone (value (), get o "is" bool)
        | "operator" -> Operator (get o "name" str, cls (), meth (), one "left", one "right")
        | "enum_member" -> EnumMember (get o "enum" (enum r), member ())
        | "comp" -> Comp (get o "body" (block r), get o "result" (var r))
        | k -> unknown "expression" k in
      { e; ty = t; loc })

and fpart r j =
  node j (fun k o ->
      match k with
      | "text" -> FLit (get o "value" constant_text)
      | "value" -> FValue (get o "value" (expr r))
      | "fixed" -> FFixed (get o "value" (expr r), get o "digits" int)
      | k -> unknown "part of a format" k)

and none_use j : none_use =
  node j (fun k o ->
      match k with
      | "passed" -> Passed
      | "attr" -> Attr (get o "name" str)
      | "attr_store" -> AttrStore (get o "name" str)
      | "key" -> KeyOf
      | "raises" -> Raises (get o "text" str)
      | k -> unknown "use" k)

and callee r j =
  node j (fun k o ->
      let func () = get o "function" (func r) and meth () = get o "method" (meth r) in
      let type_args () = get o "type_args" (list (ty r)) in
      match k with
      | "function" -> Func (func ())
      | "generic" -> Generic (func (), type_args ())
      | "method" -> Method (meth ())
      | "generic_method" -> GenericMethod (meth (), type_args ())
      | "super" -> Super (meth ())
      | "constructor" ->
        let site = get o "site" int in
        next_site := max site !next_site;
        let args j = node j (fun k o -> match k with
            | "boxed" -> Boxed
            | "leading" -> Leading (get o "count" int)
            | k -> unknown "way to keep an exception's arguments" k) in
        Option.iter (Hashtbl.replace exception_sites site) (get o "exception_args" (opt args));
        Ctor (get o "class" (cls r), site)
      | "builtin" -> Builtin (get o "builtin" (fun j -> entry r.builtins (builtin_row r) (int j)))
      | k -> unknown "callee" k)

and builtin_row r j =
  let call j = node j (fun k o -> match k with
      | "function" -> CFunc (get o "name" str)
      | "method" -> CMethod (get o "name" str)
      | "form" -> CForm
      | k -> unknown "way to call a built-in" k) in
  let args j = node j (fun k o -> match k with
      | "read" -> ArgsPrinted
      | "stored" -> ArgsStored (get o "why" str)
      | "passed" -> ArgsPassed
      | k -> unknown "effect on the arguments" k) in
  obj j (fun o ->
      { bk = get o "op" (bkind r);
        info = { bcall = get o "cpp" call; bfails = get o "fails" bool; balloc = get o "allocates" (opt str); bwaits = get o "waits" bool;
                 level = get o "effect" (named "effect" Format.level Format.levels);
                 writes_receiver = get o "writes_receiver" bool; args_escape = get o "args" args } })

and bkind r j =
  node j (fun k o ->
      let name () = get o "name" str and of_ () = get o "of" (ty r) and enum () = get o "enum" (enum r) in
      let fixed () = get o "fixed" (named "fixed-width type" Format.fixed Format.fixeds) in
      match k with
      | "print" -> Print (get o "stderr" bool, get o "sep_end" bool)
      | "len" -> Len
      | "parse_int" -> ParseInt
      | "parse_int_base" -> ParseIntBase
      | "float_to_int" -> FloatToInt
      | "abs" -> Abs
      | "random_random" -> RandomRandom
      | "random_seed" -> RandomSeed
      | "third_party_notices" -> ThirdPartyNotices
      | "append" -> Append
      | "dict_view" -> DictView (name ())
      | "contains" -> Contains (get o "negated" bool)
      | "dict" -> DictLit
      | "dict_merge" -> DictMerge
      | "set" -> SetLit
      | "dict_set" -> DictSet
      | "del_item" -> DelItem
      | "sorted" -> Sorted
      | "str" -> StrOf
      | "repr" -> ReprOf
      | "ord" -> Ord
      | "chr" -> Chr
      | "parse_float" -> ParseFloat
      | "str_slice" -> StrSlice
      | "enum_name" -> EnumName
      | "enum_value" -> EnumValue
      | "enum_of" -> EnumOf (enum ())
      | "enum_named" -> EnumNamed (enum ())
      | "enum_all" -> EnumAll (enum ())
      | "runtime" -> Runtime
      | "assert_fail" -> AssertFail
      | "store_fixed" -> StoreFixed (fixed ())
      | "wrap_fixed" -> WrapFixed (fixed ())
      | "generator_op" -> GenOp (name ())
      | "round" -> Round
      | "round_digits" -> RoundDigits (of_ ())
      | "divmod" -> DivMod (of_ ())
      | "pow_mod" -> PowMod
      | "hash" -> Hash (of_ ())
      | "iterator_op" -> IterOp (name ())
      | "frozenset" -> FrozenSetOf
      | "range_last" -> RangeLast
      | "dynamic" -> Dyn (name ())
      | "dynamic_to" -> let t = of_ () in DynTo (t, get o "lent" (named "way a list is lent" Format.lent Format.lents))
      | "any_box" -> AnyBox
      | "any_is" -> AnyIs (of_ ())
      | "any_get" -> AnyGet (of_ ())
      | "is_type" -> IsType (of_ ())
      | "narrow" -> Narrow (of_ ())
      | "job_submit" -> JobSubmit
      | "job_op" -> JobOp (name ())
      | "executor_new" -> ExecutorNew
      | "class_object" -> ClassObject (get o "class" (cls r))
      | "reflect" -> Reflect (name (), get o "of" (opt (ty r)))
      | k -> unknown "built-in" k)

(* -- statements -------------------------------------------------------------------------- *)

and block r j = list (stmt r) j

(* (a function checked once per combination of its constrained types shares its statements with its
   instances: what an analysis finds of one of them, it finds of both, as in the program written) *)
and stmt r j : stmt =
  let id = match j with Json.Assoc l -> (match List.assoc_opt "id" l with Some (Json.Int id) -> Some id | _ -> None) | _ -> None in
  let made = match id with Some id -> Option.value (Hashtbl.find_opt r.stmts id) ~default:[] | None -> [] in
  match List.find_opt (fun (j', _) -> j' = j) made with
  | Some (_, s) -> s
  | None ->
    let s = read_stmt r j in
    Option.iter (fun id -> Hashtbl.replace r.stmts id ((j, s) :: made)) id;
    s

and read_stmt r j : stmt =
  node j (fun k o ->
      let id = get o "id" int and sloc = get o "loc" loc in
      Hashtbl.replace r.places id sloc;
      let one k = get o k (expr r) and block k = get o k (block r) and maybe_var k = get o k (opt (var r)) in
      let value () = one "value" and target () = get o "target" (var r) and body () = block "body" in
      let cls () = get o "class" (cls r) and field () = get o "field" (field r) in
      let op () = get o "op" (named "operator" Format.binop Format.binops) in
      let s = match k with
        | "assign" -> Assign (target (), value ())
        | "set_field" -> SetField (one "object", cls (), field (), value ())
        | "set_index" -> SetIndex (one "object", one "index", value ())
        | "aug_local" -> AugLocal (target (), op (), value ())
        | "aug_field" -> AugField (one "object", cls (), field (), op (), value ())
        | "aug_index" -> AugIndex (one "object", one "index", op (), value ())
        | "unpack" -> Unpack (get o "targets" (list (var r)), value ())
        | "expr" -> ExprStmt (value ())
        | "if" -> If (one "test", block "then", block "else")
        | "while" -> While (one "test", body ())
        | "for_range" -> ForRange (target (), one "start", one "stop", get o "step" int64, body ())
        | "for_list" -> ForList (target (), one "iterable", body ())
        | "for_iter" -> ForIter (target (), one "iterable", body ())
        | "return" -> Return (get o "value" (opt (expr r)))
        | "break" -> Break
        | "continue" -> Continue
        | "pass" -> Pass
        | "raise" -> Raise (get o "exception" (opt (expr r)), maybe_var "caught")
        | "try" -> Try (body (), get o "handlers" (list (handler r)), block "else", block "finally")
        | "with" -> With (one "manager", maybe_var "target", get o "enter" (meth r), get o "exit" (meth r), body ())
        | "yield" -> Yield (value (), maybe_var "target")
        | "yield_from" -> YieldFrom (value (), maybe_var "target")
        | "await" -> Await (value (), maybe_var "target")
        | "super_init" -> SuperInit
        | "base_init" -> BaseInit (get o "method" (meth r), get o "args" (list (expr r)), get o "order" (list int))
        | k -> unknown "statement" k in
      { s; id; sloc })

and handler r j =
  obj j (fun o ->
      { htype = get o "class" (cls r); hclasses = get o "classes" (list (cls r)); hvar = get o "var" (opt (var r));
        hunbind = get o "unbind" (opt (var r)); hloc = get o "loc" loc; hbody = get o "body" (block r) })

(* -- declarations, their second step -------------------------------------------------------- *)

let rec tag r j =
  node j (fun k o ->
      match k with
      | "int" -> TagInt (get o "value" int64)
      | "float" -> TagFloat (get o "bits" float_bits, get o "text" str)
      | "bool" -> TagBool (get o "value" bool)
      | "str" -> TagStr (get o "value" constant_text)
      | "none" -> TagNone
      | "enum" -> TagEnum (get o "enum" (enum r), get o "member" int)
      | "value" -> TagValue (get o "class" (cls r), get o "fields" (list (tag r)))
      | k -> unknown "constant" k)

let unsafe j = obj j (fun o -> { at = get o "at" loc; path = get o "path" (list str); root_at = get o "root_at" loc; root = get o "root" str })

let fill_enum r (e : enum_) o =
  made_from o [ "name"; "module"; "loc"; "kind"; "members"; "doc" ];
  e.ealiases <- get o "aliases" (list (fun j -> obj j (fun o -> (get o "name" str, get o "member" int))));
  e.emethods <- get o "methods" (list (fun j -> obj j (fun o -> (get o "name" str, get o "function" (func r)))));
  e.estatics <- get o "statics" (list str);
  e.eprops <- get o "properties" (list str);
  e.estr <- get o "str" (opt (func r));
  e.erepr <- get o "repr" (opt (func r))

let fill_class r (c : cls) o =
  made_from o [ "name"; "loc"; "builtin"; "host"; "is_self" ];
  let cls = cls r and field = field r and meth = meth r in
  c.cmod <- get o "module" str;
  c.ckind <- get o "kind" (fun j -> node j (fun k o -> match k with
      | "plain" -> CKPlain
      | "named_tuple" -> CKNamedTuple
      | "typed_dict" -> CKTypedDict (get o "not_required" (list str))
      | "protocol" -> CKProtocol
      | "erased" -> CKErased (get o "protocol" cls)
      | k -> unknown "kind of class" k));
  c.base <- get o "base" (opt cls);
  c.subclasses <- get o "subclasses" (list cls);
  c.tparams <- get o "type_params" (list type_param);
  c.origin <- get o "origin" (opt cls);
  c.targs <- get o "type_args" (list (ty r));
  c.value <- get o "value" bool;
  c.fields <- get o "fields" (list field);
  c.methods <- get o "methods" (list meth);
  c.classvars <- get o "class_vars" (list (const r));
  c.doc <- get o "doc" (opt str);
  c.decorators <- get o "decorator_locs" (list loc);
  c.dataclass <- get o "dataclass" bool;
  c.frozen <- get o "frozen" bool;
  c.dslots <- get o "slots" bool;
  c.deq <- get o "eq" bool;
  c.dorder <- get o "order" bool;
  c.dhash <- get o "hash" bool;
  c.drepr <- get o "repr" bool;
  c.dnoinit <- get o "no_init" bool;
  c.dfields <- get o "dataclass_fields" (list field);
  c.dinit <- get o "dataclass_init" (opt meth);
  c.dstr <- get o "default_str" (opt meth);
  c.dstr_used <- get o "default_str_used" bool;
  c.dfmt <- get o "default_format" (opt meth);
  c.dfmt_used <- get o "default_format_used" bool;
  c.fields_done <- get o "fields_done" bool;
  c.printed <- get o "printed" bool;
  c.compared <- get o "compared" bool;
  c.ordered <- get o "ordered" bool;
  c.hashed <- get o "hashed" bool;
  c.host_export <- get o "host_export" bool;
  c.two_phase <- get o "two_phase" bool;
  c.init_skipped <- get o "init_skipped" bool;
  c.skips_base_init <- get o "skips_base_init" bool;
  c.maybe_unset <- get o "maybe_unset" (list str);
  c.selfty <- get o "self_type" (opt cls);
  c.moved <- get o "class_values" (list (fun j -> obj j (fun o -> (get o "name" str, get o "variable" str))));
  c.finals <- get o "final_names" (list str);
  List.iter (fun n -> Hashtbl.replace instance_attributes (c.cmod, c.cname, n) ()) (get o "object_values" (list str));
  if get o "only_its_attributes" bool then Semantic.Extras.read_one (c.cmod, c.cname);
  match get o "enum_members" (list (fun j -> obj j (fun o -> (get o "name" str, get o "member" str)))) with
  | [] -> ()
  | members -> Hashtbl.replace Semantic.Dynamic.read_enums (c.cmod, c.cname) members

let fill_field r (f : field) o =
  made_from o [ "name"; "type"; "loc"; "factory_syntax"; "init"; "repr"; "compare"; "hash"; "keyword_only"; "init_var"; "tags_syntax";
                "metadata_syntax" ];
  f.fdefault <- get o "default" (opt (expr r));
  f.fopts.ffactory_x <- get o "factory" (opt (expr r));
  f.fopts.ftags <- get o "tags" (list (tag r));
  f.fopts.fmeta <- get o "metadata" (list (pair (tag r)))

let fill_method r (m : meth) o =
  made_from o [ "name"; "class"; "loc"; "params"; "result"; "doc"; "async"; "type_params"; "decorators"; "noalloc"; "noraise" ];
  Option.iter (fun shown -> r.shown <- ((fun () -> m.mcls.cmod), m.mname, m.mloc.line, shown) :: r.shown) (get o "traceback_name" (opt str));
  get o "host" (function Json.Null -> () | j -> obj j (fun o ->
      let h = extern o in
      made_from o [ "property" ];
      Option.iter (Hashtbl.replace host_setters h.cpp) (get o "setter" (opt (meth r)));
      Option.iter (Hashtbl.replace host_unchecked h.cpp) (get o "unchecked" (opt (meth r)))));
  m.mvirtual <- get o "virtual" bool;
  (* (a host's record of the program tells an abstract class: Dyn_tables; the check of calls was before the JSON) *)
  if m.mhost = None && List.exists (H1.Tree.is_name "abstractmethod") m.mast.decorators then
    Hashtbl.replace Semantic.Stdmods.abstract (Semantic.Stdmods.abstract_key m.mcls m.mname) ();
  m.moverrides <- get o "overridden_by" (list (meth r));
  m.mmono <- get o "instances" (list (fun j -> obj j (fun o -> (get o "type_args" (list (ty r)), get o "method" (meth r)))));
  m.mraises <- get o "raises" (list (cls r));
  m.mfails <- get o "fails" bool;
  m.munsafe <- get o "allocation" (opt unsafe);
  m.mbody <- get o "body" (block r)

let fill_function r (f : func) o =
  made_from o [ "name"; "module"; "cpp_name"; "loc"; "params"; "result"; "yields"; "doc"; "async"; "type_params"; "decorators";
                "traceback_name"; "exceptions_pass"; "host"; "noalloc"; "noraise" ];
  f.captures <- get o "captures" (list (var r));
  f.captures_self <- get o "captures_self" (opt (cls r));
  f.mono <- get o "instances" (list (fun j -> obj j (fun o -> (get o "type_args" (list (ty r)), get o "function" (func r)))));
  f.raises <- get o "raises" (list (cls r));
  f.fails <- get o "fails" bool;
  f.unsafe <- get o "allocation" (opt unsafe);
  f.body <- get o "body" (block r)

let fill_variable r (v : var) o =
  made_from o [ "name"; "type"; "id"; "cpp_name"; "global"; "rebound"; "maybe_unbound"; "forward_flag"; "boxed"; "raw" ];
  Option.iter (Hashtbl.replace Semantic.Check.flags v.vid) (get o "flag" (opt (var r)))

(* -- the program ------------------------------------------------------------------------- *)

let module_ r j : module_ =
  obj j (fun o ->
      let func = func r and cls = cls r in
      let mod_name = get o "name" str in
      Option.iter (Hashtbl.replace mod_pynames mod_name) (get o "python_name" (opt str));
      Option.iter (Hashtbl.replace mod_files mod_name) (get o "path" (opt str));
      let mode = get o "mode" str in
      (match Syntax.Dialect.of_name mode with
       | Some d -> Hashtbl.replace Semantic.Types.dialects mod_name d
       | None -> failwith (Printf.sprintf "no mode %S: one of %s" mode (String.concat ", " (List.map fst Syntax.Dialect.table))));
      if get o "dynamic" bool then Hashtbl.replace Semantic.Types.dynamic_mods mod_name ();
      Option.iter (Hashtbl.replace Semantic.Context.mod_inits mod_name) (get o "init" (opt func));
      let private_names = get o "private_names" (list str) in
      Hashtbl.replace mod_private mod_name private_names;
      let item j = node j (fun k o -> match k with
          | "class" -> IClass (get o "class" cls)
          | "function" -> IFunc (get o "function" func)
          | "const" -> IConst (get o "const" (const r))
          | "enum" -> IEnum (get o "enum" (enum r))
          | k -> unknown "definition" k) in
      let host j = node j (fun k o -> match k with
          | "header" -> HostHeader (get o "path" str)
          | "module" -> HostModule (get o "name" str)
          | k -> unknown "host import" k) in
      { mod_name; private_names; file = get o "file" str; source = get o "source" str; doc = get o "doc" (opt str);
        items = get o "items" (list item); main = get o "main" (opt func); host_imports = get o "host_imports" (list host);
        stmt_locs = r.places; imports = get o "imports" (list str);
        closures = get o "closures" (list (fun j -> obj j (fun o -> (get o "function" func, get o "outer" func))));
        method_closures = get o "method_closures" (list (fun j -> obj j (fun o -> (get o "function" func, get o "class" cls)))) })

(* The tables of one program (as Front.load_program resets them) *)
let reset () =
  Hashtbl.reset Syntax.Own_member.names;
  Hashtbl.reset mod_files; Hashtbl.reset mod_private; Hashtbl.reset mod_pynames; Hashtbl.reset rebound_vars; Hashtbl.reset instance_attributes;
  Hashtbl.reset host_pymods; Hashtbl.reset host_properties; Hashtbl.reset host_setters; Hashtbl.reset host_unchecked; Hashtbl.reset nt_order_used;
  Hashtbl.reset protocol_tvars; Hashtbl.reset pattern_fields; Hashtbl.reset exception_sites; Hashtbl.reset Semantic.Context.mod_inits;
  Hashtbl.reset Semantic.Given.read; Hashtbl.reset Semantic.Given.fixed;
  Hashtbl.reset Semantic.Types.dynamic_mods; Hashtbl.reset Semantic.Types.dialects; Hashtbl.reset Semantic.Check.flags; Hashtbl.reset Syntax.Ctxmgr.source_names; Hashtbl.reset Syntax.Ctxmgr.passes_on;
  Semantic.Ffi.reset (); Hashtbl.reset Semantic.Stdmods.abstract;
  all_classes := []; attr_checks := []; ne_defaults := []; program_reflects := false; Semantic.Type_args.reset ();
  Semantic.Front.closing := []; Semantic.Front.cycle_rejected := None

(* The program of the text [s], and the file it was compiled from. *)
let of_string s : string * program =
  let j = try Json.of_string s with Json.Error m -> bad "not JSON: %s" m in
  let o = peek j in
  if List.assoc_opt "format" o.of_ <> Some (Json.String Format.name) then bad "not a program's HIR (no \"format\": %S)" Format.name;
  (match List.assoc_opt "version" o.of_ with
   | Some (Json.Int v) when v = Format.version -> ()
   | Some (Json.Int v) -> bad "version %d of the HIR's format: this compiler reads version %d" v Format.version
   | _ -> bad "no version of the HIR's format");
  reset ();
  Semantic.Extras.start_read ();
  Hashtbl.reset Semantic.Dynamic.read_enums;
  obj j (fun o ->
      made_from o [ "format"; "version" ];
      let table tname =
        let rows = Array.of_list (get o tname (list Fun.id)) in
        { tname; rows; made = Array.make (Array.length rows) None; busy = Array.make (Array.length rows) false } in
      let r = { types = table "types"; builtins = table "builtins"; classes = table "classes"; enums = table "enums";
                fields = table "fields"; functions = table "functions"; methods = table "methods"; variables = table "variables";
                constants = table "constants"; places = Hashtbl.create 256; stmts = Hashtbl.create 256; shown = []; passing = [] } in
      let fill t get_ f = Array.iteri (fun i row ->
          let x = get_ r (Json.Int i) in
          within (Printf.sprintf "%s[%d]" t.tname i) (fun () -> obj row (f r x))) t.rows in
      fill r.enums enum fill_enum;
      fill r.classes cls fill_class;
      fill r.fields field fill_field;
      fill r.methods meth fill_method;
      fill r.functions func fill_function;
      fill r.variables var fill_variable;
      Array.iteri (fun i _ -> ignore (const r (Json.Int i))) r.constants.rows;
      Array.iteri (fun i _ -> ignore (ty r (Json.Int i))) r.types.rows;
      Array.iteri (fun i _ -> ignore (entry r.builtins (builtin_row r) i)) r.builtins.rows;
      let cls = cls r in
      Syntax.Int_mode.set (get o "int" (fun j -> match text j with
          | "big" -> Syntax.Int_mode.Big | "wrap64" -> Bits 64 | "wrap32" -> Bits 32 | k -> unknown "meaning of int" k));
      (* (the option -X host-threads adds to what the file says, never takes away) *)
      if get o "host_threads" bool then Semantic.Relations.host_threads := true;
      program_reflects := get o "reflects" bool;
      all_classes := List.rev (get o "declared_classes" (list cls));
      get o "protocol_params" (each (fun j -> obj j (fun o ->
          Hashtbl.replace protocol_tvars (get o "name" str) (get o "class" cls))));
      Semantic.Ffi.read_called_by_c := Option.map (List.map (fun (f : Hir.func) -> (f.fmod, f.name))) (get o "called_by_c" (opt (list (func r))));
      Semantic.Ffi.read_in_use := get o "ffi" bool;
      ne_defaults := get o "default_ne" (list (fun j -> obj j (fun o -> (get o "class" cls, get o "method" (meth r)))));
      get o "tuple_orders" (each (fun j -> obj j (fun o ->
          Hashtbl.replace nt_order_used (get o "module" str, get o "class" str, get o "method" str) ())));
      Semantic.Type_args.classes := get o "type_arguments" (list cls);
      let modules = get o "modules" (list (module_ r)) in
      Semantic.Enum_twins.read modules;
      (* (as Front.load_program: the module's presence says it) *)
      Syntax.Threads.on := List.exists (fun (m : module_) -> m.mod_name = "threading") modules;
      List.iter (fun (m, name, line, shown) ->
          Syntax.Ctxmgr.name_source ?file:(Hashtbl.find_opt mod_files (m ())) name line shown) r.shown;
      (* the C functions of the system that modules of stdlib/ import: the build file is the
         compiler's own (Stdmods.build_file), not the project's *)
      Semantic.Ffi.std_build_file := Semantic.Stdmods.build_file;
      Semantic.Ffi.of_std := (fun () -> true);
      List.iter (fun (m : module_) ->
          if Semantic.Stdmods.is_std_module m.mod_name then
            match Hashtbl.find_opt mod_files m.mod_name with
            | Some f when Sys.file_exists f ->
              Semantic.Ffi.scan ~cname:m.mod_name (Syntax.Parse.module_ (Syntax.Parse.read_file f)).body
            | _ -> ()) modules;
      List.iter (fun (m, at) -> Hashtbl.replace Syntax.Ctxmgr.passes_on (Option.value (Hashtbl.find_opt mod_files m) ~default:"", at) ()) r.passing;
      let root = get o "root" (fun j -> match List.nth_opt modules (int j) with
          | Some m -> m
          | None | exception Invalid_argument _ -> bad "there is no module %d" (int j)) in
      (* new variables, statements and allocation sites come after the program's *)
      let top f t = Array.fold_left (fun n x -> match x with Some x -> max n (f x) | None -> n) 0 t.made in
      Semantic.Context.pctx.var_count <- max Semantic.Context.pctx.var_count (top (fun v -> v.vid) r.variables);
      next_id := Hashtbl.fold (fun id _ n -> max id n) r.places !next_id;
      enter_mod root.mod_name;
      (get o "source" str, { name = get o "name" str; root; modules }))

(* What the analyses find on the program as it is now *)
let analyse (p : program) =
  Semantic.Passes.analyse_again p;
  enter_mod p.root.mod_name
