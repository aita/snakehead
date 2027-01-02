(* SPDX-License-Identifier: MIT *)
(* The checked program as JSON: the format docs/design/hir-json.md specifies, which back ends,
   passes and checkers in other languages read (and Read reads back).

   The HIR is a graph: a class names its methods, a method its class. Each record another may
   name (a class, an enum, a field, a function, a method, a variable, a constant) is one entry of
   its table, found by identity, and named by its index there. Types and built-ins are values:
   equal ones are one entry. An entry's index is the place of its first mention, walking the
   program from its modules, first in, first out, so a program has one text: nothing here
   follows a hash table's order or an address. A value is therefore a function that writes it,
   run in the order of the text (OCaml leaves the order of a list's elements open).

   Every match names every constructor, and every record pattern every field (the dune file makes
   warnings 8 and 9 errors). What is left out on purpose is matched as [_name] with why. *)

module Json = Syntax.Json

module A = Syntax.Ast
open Hir

type json = Buffer.t -> unit

(* -- values ------------------------------------------------------------------------------ *)

let raw text : json = fun b -> Buffer.add_string b text
let null = raw "null"
let int n = raw (string_of_int n)
let bool b = raw (string_of_bool b)
let string s : json = fun b -> Json.write_string b s

let sequence left right (f : 'a -> json) xs : json = fun b ->
  Buffer.add_char b left;
  List.iteri (fun i x -> if i > 0 then Buffer.add_char b ','; f x b) xs;
  Buffer.add_char b right

let list f xs = sequence '[' ']' f xs
let obj (fields : (string * json) list) = sequence '{' '}' (fun (k, v) b -> string k b; Buffer.add_char b ':'; v b) fields
let opt f : _ -> json = function Some x -> f x | None -> null
let node k fields = obj (("k", string k) :: fields)
let name f x = string (f x)

let rendered (v : json) = let b = Buffer.create 256 in v b; Buffer.contents b

let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))

(* A str: a JSON string, or its bytes where it is not UTF-8 (a lone surrogate, which a Python
   str may hold and Snakehead encodes as three bytes). *)
let str s : json = if String.is_valid_utf_8 s then string s else obj [ ("hex", string (hex s)) ]

(* A number a program computes with, in decimal: a JSON number loses digits past 2**53 in many
   readers. *)
let int64 n : json = string (Int64.to_string n)

let float_bits f : json = string (Printf.sprintf "%016Lx" (Int64.bits_of_float f))

let loc ({ line; col; end_line; end_col } : loc) : json = list int [ line; col; end_line; end_col ]

(* -- the tables -------------------------------------------------------------------------- *)

(* The entries of one table, by identity: [key] is a hash of what never changes in a record. *)
type 'a table = {
  key : 'a -> int;
  ids : (int, ('a * int) list) Hashtbl.t;
  mutable count : int;
  mutable rows : (int * string) list;
}

let table key = { key; ids = Hashtbl.create 64; count = 0; rows = [] }

type w = {
  classes : cls table;
  enums : enum_ table;
  fields : field table;
  functions : func table;
  methods : meth table;
  variables : var table;
  constants : const table;
  types : (string, int) Hashtbl.t;  (** the types met, by their text *)
  builtins : (string, int) Hashtbl.t;
  todo : (unit -> unit) Queue.t;  (** the entries named and not written yet *)
}

(* The index of [x], whose entry [row] writes once this mention's own entry is written. *)
let entry w t row x : json = fun b ->
  let h = t.key x in
  let known = Option.value (Hashtbl.find_opt t.ids h) ~default:[] in
  match List.find_opt (fun (y, _) -> y == x) known with
  | Some (_, id) -> int id b
  | None ->
    let id = t.count in
    t.count <- id + 1;
    Hashtbl.replace t.ids h ((x, id) :: known);
    Queue.add (fun () -> t.rows <- (id, rendered (row w x)) :: t.rows) w.todo;
    int id b

(* The index of an equal value among those met, a new one at the end: what it names in the same
   table is before it. *)
let intern seen (v : json) : json = fun b ->
  let text = rendered v in
  match Hashtbl.find_opt seen text with
  | Some id -> int id b
  | None -> let id = Hashtbl.length seen in Hashtbl.replace seen text id; int id b

(* -- syntax ------------------------------------------------------------------------------ *)

(* The expressions of the syntax tree the HIR holds as written (a type parameter's bound, a
   decorator, a default_factory, an annotation's extras). *)

let constant (c : A.constant) : json =
  match c with
  | Int text -> node "int" [ ("text", str text) ]
  | Float (f, text) -> node "float" [ ("bits", float_bits f); ("text", str text) ]
  | Imag f -> node "imag" [ ("bits", float_bits f) ]
  | Str s -> node "str" [ ("value", str s) ]
  | Bytes s -> node "bytes" [ ("hex", string (hex s)) ]
  | Bool b -> node "bool" [ ("value", bool b) ]
  | None_ -> node "none" []
  | Ellipsis -> node "ellipsis" []

let rec syntax ({ desc; loc = l } : A.expr) : json =
  let node k fields = node k (("loc", loc l) :: fields) in
  match desc with
  | BoolOp (op, xs) -> node "bool_op" [ ("op", name Format.boolop op); ("operands", list syntax xs) ]
  | NamedExpr (t, v) -> node "named_expr" [ ("target", syntax t); ("value", syntax v) ]
  | BinOp (a, op, b) -> node "bin_op" [ ("op", name Format.binop op); ("left", syntax a); ("right", syntax b) ]
  | UnaryOp (op, x) -> node "unary_op" [ ("op", name Format.unaryop op); ("operand", syntax x) ]
  | Lambda (args, body) -> node "lambda" [ ("args", arguments args); ("body", syntax body) ]
  | IfExp (c, a, b) -> node "if_exp" [ ("test", syntax c); ("then", syntax a); ("else", syntax b) ]
  | Dict (ks, vs) -> node "dict" [ ("keys", list (opt syntax) ks); ("values", list syntax vs) ]
  | Set xs -> node "set" [ ("items", list syntax xs) ]
  | ListComp (x, gs) -> node "list_comp" [ ("item", syntax x); ("generators", list comprehension gs) ]
  | SetComp (x, gs) -> node "set_comp" [ ("item", syntax x); ("generators", list comprehension gs) ]
  | DictComp (k, v, gs) ->
    node "dict_comp" [ ("key", syntax k); ("value", syntax v); ("generators", list comprehension gs) ]
  | GeneratorExp (x, gs) -> node "generator_exp" [ ("item", syntax x); ("generators", list comprehension gs) ]
  | Yield x -> node "yield" [ ("value", opt syntax x) ]
  | YieldFrom x -> node "yield_from" [ ("value", syntax x) ]
  | Await x -> node "await" [ ("value", syntax x) ]
  | Compare (x, ops, xs) ->
    node "compare" [ ("left", syntax x); ("ops", list (name Format.cmpop) ops); ("operands", list syntax xs) ]
  | Call (f, xs, kws) -> node "call" [ ("function", syntax f); ("args", list syntax xs); ("keywords", list keyword kws) ]
  | FormattedValue (x, conversion, spec) ->
    node "formatted_value" [ ("value", syntax x); ("conversion", int conversion); ("spec", opt syntax spec) ]
  | JoinedStr xs -> node "joined_str" [ ("parts", list syntax xs) ]
  | Constant c -> node "constant" [ ("value", constant c) ]
  | Attribute (x, a) -> node "attribute" [ ("value", syntax x); ("name", str a) ]
  | Subscript (x, i) -> node "subscript" [ ("value", syntax x); ("index", syntax i) ]
  | Starred x -> node "starred" [ ("value", syntax x) ]
  | Name n -> node "name" [ ("name", str n) ]
  | List xs -> node "list" [ ("items", list syntax xs) ]
  | Tuple xs -> node "tuple" [ ("items", list syntax xs) ]
  | Slice (a, b, c) -> node "slice" [ ("start", opt syntax a); ("stop", opt syntax b); ("step", opt syntax c) ]

and comprehension ({ target; iter; ifs } : A.comprehension) : json =
  obj [ ("target", syntax target); ("iter", syntax iter); ("ifs", list syntax ifs) ]

and keyword ({ arg; value; kloc } : A.keyword) : json =
  obj [ ("name", opt str arg); ("value", syntax value); ("loc", loc kloc) ]

and arguments ({ posonlyargs; args; vararg; kwonlyargs; kw_defaults; kwarg; defaults } : A.arguments) : json =
  obj [ ("positional_only", list argument posonlyargs); ("args", list argument args); ("var_args", opt argument vararg);
           ("keyword_only", list argument kwonlyargs); ("keyword_defaults", list (opt syntax) kw_defaults);
           ("var_keywords", opt argument kwarg); ("defaults", list syntax defaults) ]

and argument ({ name; annotation; aloc } : A.arg) : json =
  obj [ ("name", str name); ("annotation", opt syntax annotation); ("loc", loc aloc) ]

let type_param ({ tname; tbound; tloc } : A.type_param) : json =
  obj [ ("name", str tname); ("bound", opt syntax tbound); ("loc", loc tloc) ]

(* an expression that the records hold (H1), written as it was *)
let h1 e = syntax (H1.Tree.to_syntax e)

(* What the HIR reads of a definition's syntax once it is checked. Its parameters and its body
   are in the HIR, checked; its return annotation is the signature's; its name, the record's. *)
let definition ({ fname = _name; fargs = _params; body = _body; decorators; returns = _result; type_params; is_async } : H1.Tree.funcdef) =
  [ ("async", bool is_async); ("type_params", list type_param type_params); ("decorators", list h1 decorators) ]

(* -- types ------------------------------------------------------------------------------- *)

let rec ty w t : json =
  let ty = ty w in
  let v = match t with
    | TInt -> node "int" []
    | TFloat -> node "float" []
    | TBool -> node "bool" []
    | TStr -> node "str" []
    | TBytes -> node "bytes" []
    | TByteArray -> node "bytearray" []
    | TArray t -> node "array" [ ("item", ty t) ]
    | TNone -> node "none" []
    | TList t -> node "list" [ ("item", ty t) ]
    | TTuple ts -> node "tuple" [ ("items", list ty ts) ]
    | TTupleOf t -> node "tuple_of" [ ("item", ty t) ]
    | TClass c -> node "class" [ ("class", cls w c) ]
    | TOptional t -> node "optional" [ ("item", ty t) ]
    | TIter t -> node "iterator" [ ("item", ty t) ]
    | TGen (y, s, r) ->
      node "generator" [ ("yields", ty y); ("sends", ty s); ("returns", ty r) ]
    | TCoro t -> node "coroutine" [ ("result", ty t) ]
    | TJob t -> node "job" [ ("result", ty t) ]
    | TExecutor -> node "executor" []
    | TDict (k, v) -> node "dict" [ ("key", ty k); ("value", ty v) ]
    | TDictView (view, k, v) ->
      node "dict_view" [ ("view", name Format.dview view); ("key", ty k); ("value", ty v) ]
    | TSet t -> node "set" [ ("item", ty t) ]
    | TFrozenSet t -> node "frozenset" [ ("item", ty t) ]
    | TExcType -> node "exception_type" []
    | TTraceback -> node "traceback" []
    | TEnum e -> node "enum" [ ("enum", enum w e) ]
    | TFixed f -> node "fixed" [ ("fixed", name Format.fixed f) ]
    | TFunc (ps, r) -> node "function" [ ("params", list ty ps); ("result", ty r) ]
    | TVar n -> node "type_var" [ ("name", str n) ]
    | TUnion ts -> node "union" [ ("members", list ty ts) ]
    | TAny -> node "any" []
    | TType t -> node "type" [ ("of", ty t) ]
    | TMaybe t -> node "maybe" [ ("item", ty t) ]
    | TLiteral (t, ls) -> node "literal" [ ("base", ty t); ("values", list literal ls) ] in
  intern w.types v

and literal = function
  | LInt n -> node "int" [ ("value", int64 n) ]
  | LStr s -> node "str" [ ("value", str s) ]
  | LBool b -> node "bool" [ ("value", bool b) ]
  | LEnum k -> node "enum" [ ("member", int k) ]

(* -- declarations ------------------------------------------------------------------------ *)

and enum w e : json = entry w w.enums enum_row e

and enum_row w { ename; eloc; members; edoc; ekind; emod; emethods; ealiases; estatics; eprops; estr; erepr } : json =
  let value = function
    | EInt n -> node "int" [ ("value", int64 n) ]
    | EStr s -> node "str" [ ("value", str s) ] in
  obj [ ("name", str ename); ("module", str emod); ("loc", loc eloc); ("kind", name Format.ekind ekind);
           ("members", list (fun (n, v) -> obj [ ("name", str n); ("value", value v) ]) members);
           ("aliases", list (fun (n, k) -> obj [ ("name", str n); ("member", int k) ]) ealiases);
           ("doc", opt str edoc);
           ("methods", list (fun (n, f) -> obj [ ("name", str n); ("function", func w f) ]) emethods);
           ("statics", list str estatics); ("properties", list str eprops);
           ("str", opt (func w) estr); ("repr", opt (func w) erepr) ]

and cls w c : json = entry w w.classes cls_row c

and cls_row w
    ({ cname; cloc; cbuiltin; chost; base; dataclass; frozen; value; fields; methods; fields_done; decorators; doc; printed;
      compared; host_export; cmod; two_phase; init_skipped; skips_base_init; maybe_unset; tparams; targs; origin; deq; dorder;
      dhash; drepr; dfields; classvars; subclasses; dinit; dnoinit; ordered; hashed; ckind; dslots; dstr; dstr_used; dfmt;
      dfmt_used; cself; selfty; moved; finals; mark = _ } as c) : json =
  let kind = match ckind with
    | CKPlain -> node "plain" []
    | CKNamedTuple -> node "named_tuple" []
    | CKTypedDict not_required -> node "typed_dict" [ ("not_required", list str not_required) ]
    | CKProtocol -> node "protocol" []
    | CKErased p -> node "erased" [ ("protocol", cls w p) ] in
  let host cpp : json = obj [ ("cpp", str cpp); ("module", opt str (Hashtbl.find_opt host_pymods cpp)) ] in
  obj [ ("name", str cname); ("module", str cmod); ("loc", loc cloc); ("kind", kind); ("builtin", bool cbuiltin);
           ("host", opt host chost); ("base", opt (cls w) base); ("subclasses", list (cls w) subclasses);
           ("type_params", list type_param tparams); ("origin", opt (cls w) origin); ("type_args", list (ty w) targs);
           ("value", bool value); ("fields", list (field w) fields); ("methods", list (meth w) methods);
           ("class_vars", list (const w) classvars); ("doc", opt str doc); ("decorator_locs", list loc decorators);
           ("dataclass", bool dataclass); ("frozen", bool frozen); ("slots", bool dslots); ("eq", bool deq); ("order", bool dorder);
           ("hash", bool dhash); ("repr", bool drepr); ("no_init", bool dnoinit); ("dataclass_fields", list (field w) dfields);
           ("dataclass_init", opt (meth w) dinit); ("default_str", opt (meth w) dstr); ("default_str_used", bool dstr_used);
           ("default_format", opt (meth w) dfmt); ("default_format_used", bool dfmt_used); ("fields_done", bool fields_done);
           ("printed", bool printed); ("compared", bool compared); ("ordered", bool ordered); ("hashed", bool hashed);
           ("host_export", bool host_export); ("two_phase", bool two_phase); ("init_skipped", bool init_skipped);
           ("skips_base_init", bool skips_base_init); ("maybe_unset", list str maybe_unset);
           ("is_self", bool cself); ("self_type", opt (cls w) selfty);
           ("class_values", list (fun (n, v) -> obj [ ("name", str n); ("variable", str v) ]) moved); ("final_names", list str finals);
           ("object_values", list str (List.filter_map (fun (f : field) ->
                if Hashtbl.mem instance_attributes (cmod, cname, f.fname) then Some f.fname else None) fields));
           ("only_its_attributes", bool (Hashtbl.mem Semantic.Extras.without (cmod, cname)));
           ("enum_members", list (fun (n, of_) -> obj [ ("name", str n); ("member", str of_) ]) (Option.value (Semantic.Dynamic.enum_members c) ~default:[])) ]

and field w f : json = entry w w.fields field_row f

and field_row w { fname; fty; fdefault; floc; fopts } : json =
  let { finit; frepr; fcompare; fhash; fkw_only; ffactory; ffactory_x; finitvar; ftags_src; ftags; fmeta_src; fmeta } = fopts in
  let pair f (n, x) : json = obj [ ("name", str n); ("value", f x) ] in
  obj [ ("name", str fname); ("type", ty w fty); ("loc", loc floc); ("default", opt (expr w) fdefault);
           ("factory_syntax", opt h1 ffactory); ("factory", opt (expr w) ffactory_x); ("init", bool finit);
           ("repr", bool frepr); ("compare", bool fcompare); ("hash", opt bool fhash); ("keyword_only", bool fkw_only);
           ("init_var", bool finitvar); ("tags_syntax", list h1 ftags_src); ("tags", list (tag w) ftags);
           ("metadata_syntax", list (pair h1) fmeta_src); ("metadata", list (pair (tag w)) fmeta) ]

and tag w : tagv -> json = function
  | TagInt n -> node "int" [ ("value", int64 n) ]
  | TagFloat (f, text) -> node "float" [ ("bits", float_bits f); ("text", str text) ]
  | TagBool b -> node "bool" [ ("value", bool b) ]
  | TagStr s -> node "str" [ ("value", str s) ]
  | TagNone -> node "none" []
  | TagEnum (e, k) -> node "enum" [ ("enum", enum w e); ("member", int k) ]
  | TagValue (c, vs) -> node "value" [ ("class", cls w c); ("fields", list (tag w) vs) ]

and signature w lents { params; ret } =
  [ ("params", list (fun (l, p) -> param w l p) (List.combine (Semantic.Given.written lents params) params)); ("result", ty w ret) ]

and param w lent { pname; pty; pdefault; pvar; pkind } : json =
  obj [ ("name", str pname); ("type", ty w pty); ("kind", name Format.pkind pkind); ("default", opt (expr w) pdefault);
           ("var", var w pvar); ("lent", name Format.lent lent) ]

and extern { cpp; reenters; allocates } =
  [ ("cpp", str cpp); ("reenters", bool reenters); ("allocates", bool allocates) ]

(* a body, where float_overflows is what the raise sets were found with: the ranges of its ints *)
and ranged w params body : json = fun b -> Semantic.Effects.with_ranges params body (fun () -> block w body b)

and unsafe { at; path; root_at; root } : json =
  obj [ ("at", loc at); ("path", list str path); ("root_at", loc root_at); ("root", str root) ]

and meth w m : json = entry w w.methods meth_row m

and meth_row w
    ({ mname; mcls; msig; mbody; mloc; mdoc; mast; mraises; mfails; mvirtual; moverrides; mnoalloc; mnoraise; munsafe; mhost;
      mmono } as self) : json =
  let host (h : extern) : json =
    obj (extern h @ [ ("property", bool (Hashtbl.mem host_properties h.cpp));
                         ("setter", opt (meth w) (Hashtbl.find_opt host_setters h.cpp));
                         ("unchecked", opt (meth w) (if mname = "__getitem__" then Hashtbl.find_opt host_unchecked h.cpp else None)) ]) in
  obj ([ ("name", str mname); ("class", cls w mcls); ("loc", loc mloc) ] @ signature w (fun () -> Semantic.Given.meth_lents self) msig
          @ [ ("doc", opt str mdoc) ] @ definition mast
          @ [ ("traceback_name", opt str (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files mcls.cmod) mname mloc.line));
              ("host", opt host mhost); ("virtual", bool mvirtual); ("overridden_by", list (meth w) moverrides);
              ("instances", list (fun (ts, m) -> obj [ ("type_args", list (ty w) ts); ("method", meth w m) ]) mmono);
              ("noalloc", opt loc mnoalloc); ("noraise", opt loc mnoraise); ("raises", list (cls w) (Semantic.Effects.(written (settled mraises))));
              ("fails", bool mfails); ("allocation", opt unsafe munsafe); ("body", ranged w msig.params mbody) ])

and func w f : json = entry w w.functions func_row f

and func_row w
    ({ name; fsig; body; floc_; fdoc; fast; generator; raises; fails; extern = host; noalloc; noraise; unsafe = why; captures;
      captures_self; fmod; fcname; mono; keyed = _ } as self) : json =
  obj ([ ("name", str name); ("module", str fmod); ("cpp_name", opt str fcname); ("loc", loc floc_) ] @ signature w (fun () -> Semantic.Given.func_lents self) fsig
          @ [ ("yields", opt (ty w) generator); ("doc", opt str fdoc) ] @ definition fast
          @ [ ("traceback_name", opt str (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files fmod) name floc_.line));
              ("exceptions_pass", bool (Hashtbl.mem Syntax.Ctxmgr.passes_on (Option.value (Hashtbl.find_opt mod_files fmod) ~default:"", floc_)));
              ("host", opt (fun h -> obj (extern h)) host); ("captures", list (var w) captures);
              ("captures_self", opt (cls w) captures_self);
              ("instances", list (fun (ts, f) -> obj [ ("type_args", list (ty w) ts); ("function", func w f) ]) mono);
              ("noalloc", opt loc noalloc); ("noraise", opt loc noraise); ("raises", list (cls w) (Semantic.Effects.(written (settled raises)))); ("fails", bool fails);
              ("allocation", opt unsafe why); ("body", ranged w fsig.params body) ])

and var w v : json = entry w w.variables var_row v

and var_row w ({ vname; vty; vid; raw; boxed; cname_; vglobal; vmaybe; vforward } as v) : json =
  obj [ ("name", str vname); ("type", ty w vty); ("id", int vid); ("cpp_name", str cname_); ("global", opt str vglobal);
           ("rebound", bool (is_rebound v)); ("maybe_unbound", bool vmaybe);
           ("flag", opt (var w) (Hashtbl.find_opt Semantic.Check.flags vid)); ("forward_flag", opt str vforward);
           ("boxed", bool boxed); ("raw", bool raw) ]

and const w k : json = entry w w.constants const_row k

and const_row w { kname; kty; kvalue; kint; kmod; kruntime; kcls } : json =
  let runtime = function
    | SysArgv -> node "sys_argv" []
    | HostValue cpp -> node "host_value" [ ("cpp", str cpp) ] in
  obj [ ("name", str kname); ("module", str kmod); ("type", ty w kty); ("class", opt (cls w) kcls);
           ("runtime", opt runtime kruntime); ("int", opt int64 kint); ("value", expr w kvalue) ]

(* -- expressions ------------------------------------------------------------------------- *)

and expr w ({ e; ty = t; loc = l } : expr) : json =
  let node k fields = node k (("type", ty w t) :: ("loc", loc l) :: fields) in
  let expr = expr w and exprs = list (expr w) in
  match e with
  | Int n -> node "int" [ ("value", int64 n) ]
  | BigInt n -> node "big_int" [ ("value", string (Syntax.Bigint.to_string n)) ]
  | Float (f, text) -> node "float" [ ("bits", float_bits f); ("text", str text) ]
  | Bool b -> node "bool" [ ("value", bool b) ]
  | Str s -> node "str" [ ("value", str s) ]
  | Bytes s -> node "bytes" [ ("hex", string (hex s)) ]
  | None_ -> node "none" []
  | Local v -> node "local" [ ("var", var w v) ]
  | Const k -> node "const" [ ("const", const w k) ]
  | Self -> node "self" []
  | Field (x, c, f) -> node "field" [ ("object", expr x); ("class", cls w c); ("field", field w f) ]
  | Call (c, xs, order) -> node "call" [ ("callee", callee w c); ("args", exprs xs); ("order", list int order) ]
  | Arith (op, a, b) ->
    node "arith" [ ("op", name Format.binop op); ("left", expr a); ("right", expr b);
                   ("overflows", bool (op = A.Div && Semantic.Effects.float_overflows a)) ]
  | Neg x -> node "neg" [ ("value", expr x) ]
  | Not x -> node "not" [ ("value", expr x) ]
  | Compare (op, a, b) -> node "compare" [ ("op", name Format.cmpop op); ("left", expr a); ("right", expr b) ]
  | Chain (xs, ops) -> node "chain" [ ("operands", exprs xs); ("ops", list (name Format.cmpop) ops) ]
  | And xs -> node "and" [ ("operands", exprs xs) ]
  | Or xs -> node "or" [ ("operands", exprs xs) ]
  | IfExp (c, a, b) -> node "if_exp" [ ("test", expr c); ("then", expr a); ("else", expr b) ]
  | Index (x, i) -> node "index" [ ("object", expr x); ("index", expr i) ]
  | ListLit xs -> node "list" [ ("items", exprs xs) ]
  | TupleLit xs -> node "tuple" [ ("items", exprs xs) ]
  | Pack xs -> node "pack" [ ("items", list (fun (x, spread) -> obj [ ("value", expr x); ("spread", bool spread) ]) xs) ]
  | Format ps -> node "format" [ ("parts", list (fpart w) ps) ]
  | ToFloat x -> node "to_float" [ ("value", expr x); ("overflows", bool (Semantic.Effects.float_overflows x)) ]
  | Widen x -> node "widen" [ ("value", expr x) ]
  | ToUnion (k, x) -> node "to_union" [ ("member", int k); ("value", expr x) ]
  | WidenUnion x -> node "widen_union" [ ("value", expr x) ]
  | UnionCast x -> node "union_cast" [ ("value", expr x) ]
  | UnionGet (x, k) -> node "union_get" [ ("value", expr x); ("member", int k) ]
  | IsInstance (x, k) -> node "is_instance" [ ("value", expr x); ("member", int k) ]
  | InstanceOf (x, c) -> node "instance_of" [ ("value", expr x); ("class", cls w c) ]
  | NarrowedAs (x, c, attribute, use) ->
    node "narrowed_as" [ ("value", expr x); ("class", cls w c); ("attribute", opt str attribute); ("use", none_use use) ]
  | TypeOf x -> node "type_of" [ ("value", expr x) ]
  | TypeRef t -> node "type_ref" [ ("of", ty w t) ]
  | Closure f -> node "closure" [ ("function", func w f) ]
  | FuncRef f -> node "func_ref" [ ("function", func w f) ]
  | GenericRef (f, ts) -> node "generic_ref" [ ("function", func w f); ("type_args", list (ty w) ts) ]
  | BoundMethod (x, m) -> node "bound_method" [ ("object", expr x); ("method", meth w m) ]
  | NotNone (x, use) -> node "not_none" [ ("value", expr x); ("use", none_use use) ]
  | HasField (x, f, optional) -> node "has_field" [ ("object", expr x); ("field", field w f); ("optional", bool optional) ]
  | CallValue (f, xs, order) -> node "call_value" [ ("function", expr f); ("args", exprs xs); ("order", list int order) ]
  | Truth x -> node "truth" [ ("value", expr x) ]
  | IsNone (x, positive) -> node "is_none" [ ("value", expr x); ("is", bool positive) ]
  | Operator (op, c, m, a, b) ->
    node "operator" [ ("name", str op); ("class", cls w c); ("method", meth w m); ("left", expr a); ("right", expr b) ]
  | EnumMember (e, k) -> node "enum_member" [ ("enum", enum w e); ("member", int k) ]
  | Comp (body, v) -> node "comp" [ ("body", block w body); ("result", var w v) ]

and fpart w : fpart -> json = function
  | FLit s -> node "text" [ ("value", str s) ]
  | FValue x -> node "value" [ ("value", expr w x) ]
  | FFixed (x, digits) -> node "fixed" [ ("value", expr w x); ("digits", int digits) ]

and none_use : none_use -> json = function
  | Passed -> node "passed" []
  | Attr a -> node "attr" [ ("name", str a) ]
  | AttrStore a -> node "attr_store" [ ("name", str a) ]
  | KeyOf -> node "key" []
  | Raises s -> node "raises" [ ("text", str s) ]

and callee w : callee -> json = function
  | Func f -> node "function" [ ("function", func w f) ]
  | Generic (f, ts) -> node "generic" [ ("function", func w f); ("type_args", list (ty w) ts) ]
  | Method m -> node "method" [ ("method", meth w m) ]
  | GenericMethod (m, ts) -> node "generic_method" [ ("method", meth w m); ("type_args", list (ty w) ts) ]
  | Super m -> node "super" [ ("method", meth w m) ]
  | Ctor (c, site) ->
    let args = function Boxed -> node "boxed" [] | Leading k -> node "leading" [ ("count", int k) ] in
    node "constructor" [ ("class", cls w c); ("site", int site); ("exception_args", opt args (Hashtbl.find_opt exception_sites site)) ]
  | Builtin b -> node "builtin" [ ("builtin", builtin w b) ]

and builtin w { bk; info = { bcall; bfails; balloc; bwaits; level; writes_receiver; args_escape } } : json =
  let call = match bcall with
    | CFunc n -> node "function" [ ("name", str n) ]
    | CMethod n -> node "method" [ ("name", str n) ]
    | CForm -> node "form" [] in
  let args = match args_escape with
    | ArgsPrinted -> node "read" []
    | ArgsStored why -> node "stored" [ ("why", str why) ]
    | ArgsPassed -> node "passed" [] in
  intern w.builtins
    (obj [ ("op", bkind w bk); ("cpp", call); ("fails", bool bfails); ("allocates", opt str balloc); ("waits", bool bwaits);
              ("effect", name Format.level level); ("writes_receiver", bool writes_receiver); ("args", args) ])

and bkind w (k : bkind) : json =
  let op k name = node k [ ("name", str name) ] and of_ k t = node k [ ("of", ty w t) ] in
  match k with
  | Print (stderr, sep_end) -> node "print" [ ("stderr", bool stderr); ("sep_end", bool sep_end) ]
  | Len -> node "len" []
  | ParseInt -> node "parse_int" []
  | ParseIntBase -> node "parse_int_base" []
  | FloatToInt -> node "float_to_int" []
  | Abs -> node "abs" []
  | RandomRandom -> node "random_random" []
  | RandomSeed -> node "random_seed" []
  | ThirdPartyNotices -> node "third_party_notices" []
  | Append -> node "append" []
  | DictView n -> op "dict_view" n
  | Contains negated -> node "contains" [ ("negated", bool negated) ]
  | DictLit -> node "dict" []
  | DictMerge -> node "dict_merge" []
  | SetLit -> node "set" []
  | DictSet -> node "dict_set" []
  | DelItem -> node "del_item" []
  | Sorted -> node "sorted" []
  | StrOf -> node "str" []
  | ReprOf -> node "repr" []
  | Ord -> node "ord" []
  | Chr -> node "chr" []
  | ParseFloat -> node "parse_float" []
  | StrSlice -> node "str_slice" []
  | EnumName -> node "enum_name" []
  | EnumValue -> node "enum_value" []
  | EnumOf e -> node "enum_of" [ ("enum", enum w e) ]
  | EnumNamed e -> node "enum_named" [ ("enum", enum w e) ]
  | EnumAll e -> node "enum_all" [ ("enum", enum w e) ]
  | Runtime -> node "runtime" []
  | AssertFail -> node "assert_fail" []
  | StoreFixed f -> node "store_fixed" [ ("fixed", name Format.fixed f) ]
  | WrapFixed f -> node "wrap_fixed" [ ("fixed", name Format.fixed f) ]
  | GenOp n -> op "generator_op" n
  | Round -> node "round" []
  | RoundDigits t -> of_ "round_digits" t
  | DivMod t -> of_ "divmod" t
  | PowMod -> node "pow_mod" []
  | Hash t -> of_ "hash" t
  | IterOp n -> op "iterator_op" n
  | FrozenSetOf -> node "frozenset" []
  | RangeLast -> node "range_last" []
  | Dyn n -> op "dynamic" n
  | DynTo (t, l) -> node "dynamic_to" [ ("of", ty w t); ("lent", name Format.lent l) ]
  | AnyBox -> node "any_box" []
  | AnyIs t -> of_ "any_is" t
  | AnyGet t -> of_ "any_get" t
  | IsType t -> of_ "is_type" t
  | Narrow t -> of_ "narrow" t
  | JobSubmit -> node "job_submit" []
  | JobOp n -> op "job_op" n
  | ExecutorNew -> node "executor_new" []
  | ClassObject c -> node "class_object" [ ("class", cls w c) ]
  | Reflect (n, t) -> node "reflect" [ ("name", str n); ("of", opt (ty w) t) ]

(* -- statements -------------------------------------------------------------------------- *)

and block w b : json = list (stmt w) b

and stmt w ({ s; id; sloc } : stmt) : json =
  let node k fields = node k (("id", int id) :: ("loc", loc sloc) :: fields) in
  let expr = expr w and var = var w and block = block w in
  match s with
  | Assign (v, x) -> node "assign" [ ("target", var v); ("value", expr x) ]
  | SetField (o, c, f, x) -> node "set_field" [ ("object", expr o); ("class", cls w c); ("field", field w f); ("value", expr x) ]
  | SetIndex (o, i, x) -> node "set_index" [ ("object", expr o); ("index", expr i); ("value", expr x) ]
  | AugLocal (v, op, x) -> node "aug_local" [ ("target", var v); ("op", name Format.binop op); ("value", expr x) ]
  | AugField (o, c, f, op, x) ->
    node "aug_field" [ ("object", expr o); ("class", cls w c); ("field", field w f); ("op", name Format.binop op); ("value", expr x) ]
  | AugIndex (o, i, op, x) ->
    node "aug_index" [ ("object", expr o); ("index", expr i); ("op", name Format.binop op); ("value", expr x) ]
  | Unpack (vs, x) -> node "unpack" [ ("targets", list var vs); ("value", expr x) ]
  | ExprStmt x -> node "expr" [ ("value", expr x) ]
  | If (c, a, b) -> node "if" [ ("test", expr c); ("then", block a); ("else", block b) ]
  | While (c, b) -> node "while" [ ("test", expr c); ("body", block b) ]
  | ForRange (v, start, stop, step, b) ->
    node "for_range" [ ("target", var v); ("start", expr start); ("stop", expr stop); ("step", int64 step); ("body", block b) ]
  | ForList (v, x, b) -> node "for_list" [ ("target", var v); ("iterable", expr x); ("body", block b) ]
  | ForIter (v, x, b) -> node "for_iter" [ ("target", var v); ("iterable", expr x); ("body", block b) ]
  | Return x -> node "return" [ ("value", opt expr x) ]
  | Break -> node "break" []
  | Continue -> node "continue" []
  | Pass -> node "pass" []
  | Raise (x, v) -> node "raise" [ ("exception", opt expr x); ("caught", opt var v) ]
  | Try (b, hs, orelse, final) ->
    node "try" [ ("body", block b); ("handlers", list (handler w) hs); ("else", block orelse); ("finally", block final) ]
  | With (x, v, enter, exit, b) ->
    node "with" [ ("manager", expr x); ("target", opt var v); ("enter", meth w enter); ("exit", meth w exit); ("body", block b) ]
  | Yield (x, v) -> node "yield" [ ("value", expr x); ("target", opt var v) ]
  | YieldFrom (x, v) -> node "yield_from" [ ("value", expr x); ("target", opt var v) ]
  | Await (x, v) -> node "await" [ ("value", expr x); ("target", opt var v) ]
  | SuperInit -> node "super_init" []
  | BaseInit (m, xs, order) -> node "base_init" [ ("method", meth w m); ("args", list expr xs); ("order", list int order) ]

and handler w { htype; hclasses; hvar; hunbind; hbody; hloc } : json =
  obj [ ("class", cls w htype); ("classes", list (cls w) hclasses); ("var", opt (var w) hvar);
           ("unbind", opt (var w) hunbind); ("loc", loc hloc); ("body", block w hbody) ]

(* -- the program ------------------------------------------------------------------------- *)

let module_ w
    ({ mod_name; file; source; doc; items; main; host_imports; private_names; stmt_locs = _places; closures; method_closures;
       imports } : module_) : json =
  (* [stmt_locs]: the places of the statements by their ids, which each statement holds *)
  let item = function
    | IClass c -> node "class" [ ("class", cls w c) ]
    | IFunc f -> node "function" [ ("function", func w f) ]
    | IConst k -> node "const" [ ("const", const w k) ]
    | IEnum e -> node "enum" [ ("enum", enum w e) ] in
  let host = function
    | HostHeader f -> node "header" [ ("path", str f) ]
    | HostModule n -> node "module" [ ("name", str n) ] in
  obj [ ("name", str mod_name); ("python_name", opt str (Hashtbl.find_opt mod_pynames mod_name)); ("file", str file);
           ("path", opt str (Hashtbl.find_opt mod_files mod_name));
           ("mode", str (Syntax.Dialect.name (Semantic.Types.dialect_of mod_name)));
           ("dynamic", bool (Hashtbl.mem Semantic.Types.dynamic_mods mod_name)); ("doc", opt str doc); ("imports", list str imports);
           ("host_imports", list host host_imports); ("private_names", list str private_names); ("items", list item items);
           ("main", opt (func w) main); ("init", opt (func w) (Hashtbl.find_opt Semantic.Context.mod_inits mod_name));
           ("closures", list (fun (f, outer) -> obj [ ("function", func w f); ("outer", func w outer) ]) closures);
           ("method_closures", list (fun (f, c) -> obj [ ("function", func w f); ("class", cls w c) ]) method_closures);
           ("source", str source) ]

let sorted_keys t = List.sort compare (Hashtbl.fold (fun k _ acc -> k :: acc) t [])

let rec index_of p i = function [] -> failwith "Hirjson: the root is not among the modules" | x :: r -> if p x then i else index_of p (i + 1) r

(* The text: a line for each key, and for each entry of a table, so that two versions of a
   program compare line by line. [source]: the file it was compiled from, as given. [beside]: more
   keys, whose records join the tables (the tests of the checker's port; no reader of this format
   sees them). *)
let to_string ?(beside : w -> (string * json) list = fun _ -> []) ~source ({ name = pname; root; modules } as p : program) =
  let by_loc n (l : loc) = Hashtbl.hash (n, l.line, l.col) in
  let w = {
    classes = table (fun c -> by_loc c.cname c.cloc); enums = table (fun e -> by_loc e.ename e.eloc);
    fields = table (fun f -> by_loc f.fname f.floc); functions = table (fun (f : func) -> by_loc f.name f.floc_);
    methods = table (fun m -> by_loc m.mname m.mloc); variables = table (fun v -> v.vid);
    constants = table (fun k -> Hashtbl.hash (k.kname, k.kmod));
    types = Hashtbl.create 64; builtins = Hashtbl.create 64; todo = Queue.create () } in
  let b = Buffer.create 65536 in
  let key first k (v : json) = Buffer.add_string b (if first then "{\n" else ",\n"); string k b; Buffer.add_string b ": "; v b in
  let rows f xs : json = fun b ->
    if xs = [] then Buffer.add_string b "[]"
    else begin
      List.iteri (fun i x -> Buffer.add_string b (if i = 0 then "[\n" else ",\n"); f x b) xs;
      Buffer.add_string b "\n]"
    end in
  key true "format" (string Format.name);
  key false "version" (int Format.version);
  key false "name" (str pname);
  key false "source" (str source);
  key false "int" (string (if !Syntax.Int_mode.bigint then "big" else if Syntax.Int_mode.narrow () then "wrap32" else "wrap64"));
  key false "host_threads" (bool !Semantic.Relations.host_threads);
  key false "root" (int (index_of (( == ) root) 0 modules));
  key false "modules" (rows (module_ w) modules);
  (* the facts on the whole program the checker keeps beside the HIR *)
  key false "reflects" (bool !program_reflects);
  key false "declared_classes" (list (cls w) (List.rev !all_classes));
  key false "protocol_params" (rows (fun n -> obj [ ("name", str n); ("class", cls w (Hashtbl.find protocol_tvars n)) ])
                                 (sorted_keys protocol_tvars));
  key false "called_by_c" (opt (list (func w)) (if Semantic.Ffi.may_call_back () then
                                                 Some (List.filter (fun (f : Hir.func) -> Semantic.Ffi.called_by_c f.fmod f.name) (program_funcs p))
                                               else None));
  key false "ffi" (bool (Semantic.Ffi.in_use ()));
  key false "default_ne" (list (fun (c, m) -> obj [ ("class", cls w c); ("method", meth w m) ]) !ne_defaults);
  key false "tuple_orders" (rows (fun (md, c, m) -> obj [ ("module", str md); ("class", str c); ("method", str m) ])
                              (sorted_keys nt_order_used));
  key false "type_arguments" (list (cls w) !Semantic.Type_args.classes);
  List.iter (fun (k, v) -> key false k v) (beside w);
  while not (Queue.is_empty w.todo) do (Queue.pop w.todo) () done;
  let table k t = key false k (rows raw (List.map snd (List.sort (fun (a, _) (b, _) -> compare (a : int) b) t.rows))) in
  let values k seen =
    let all = Hashtbl.fold (fun v id acc -> (id, v) :: acc) seen [] in
    key false k (rows raw (List.map snd (List.sort compare all))) in
  values "types" w.types;
  values "builtins" w.builtins;
  table "classes" w.classes;
  table "enums" w.enums;
  table "fields" w.fields;
  table "functions" w.functions;
  table "methods" w.methods;
  table "variables" w.variables;
  table "constants" w.constants;
  Buffer.add_string b "\n}\n";
  Buffer.contents b
