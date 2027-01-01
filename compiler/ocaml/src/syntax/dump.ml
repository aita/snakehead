(* SPDX-License-Identifier: MIT *)
(* The normalised dump that tests/parser/ast_dump.py prints for CPython's tree:
   see that file for the format. *)

open Ast

let text s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (fun c ->
      let n = Char.code c in
      if n >= 0x20 && n < 0x7F && c <> '"' && c <> '\\' then Buffer.add_char b c
      else Buffer.add_string b (Printf.sprintf "\\x%02X" n))
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let latin1_to_utf8 s =
  let b = Buffer.create (String.length s) in
  String.iter (fun c -> Lexer.add_utf8 b (Char.code c)) s;
  Buffer.contents b

let float_bits f = Printf.sprintf "float:%016LX" (Int64.bits_of_float f)

let loc_text (l : loc) = Printf.sprintf "@%d:%d-%d:%d" l.line l.col l.end_line l.end_col

let node name l fields =
  name ^ l ^ "(" ^ String.concat ", " (List.map (fun (k, v) -> k ^ "=" ^ v) fields) ^ ")"

let list f xs = "[" ^ String.concat ", " (List.map f xs) ^ "]"
let opt f = function None -> "None" | Some x -> f x
let str_opt = opt text

let constant = function
  | Int s -> s
  | Float (f, _) -> float_bits f
  | Imag f -> Printf.sprintf "complex:%016LX" (Int64.bits_of_float f)
  | Str s -> text s
  | Bytes s -> "b" ^ text (latin1_to_utf8 s)
  | Bool true -> "True"
  | Bool false -> "False"
  | None_ -> "None"
  | Ellipsis -> "Ellipsis"

let boolop = function And -> "And()" | Or -> "Or()"

let binop = function
  | Add -> "Add()" | Sub -> "Sub()" | Mult -> "Mult()" | MatMult -> "MatMult()"
  | Div -> "Div()" | Mod -> "Mod()" | Pow -> "Pow()" | LShift -> "LShift()"
  | RShift -> "RShift()" | BitOr -> "BitOr()" | BitXor -> "BitXor()"
  | BitAnd -> "BitAnd()" | FloorDiv -> "FloorDiv()"

let unaryop = function Invert -> "Invert()" | Not -> "Not()" | UAdd -> "UAdd()" | USub -> "USub()"

let cmpop = function
  | Eq -> "Eq()" | NotEq -> "NotEq()" | Lt -> "Lt()" | LtE -> "LtE()" | Gt -> "Gt()"
  | GtE -> "GtE()" | Is -> "Is()" | IsNot -> "IsNot()" | In -> "In()" | NotIn -> "NotIn()"

let rec expr ?(in_fstring = false) (e : expr) =
  let l = if in_fstring then "" else loc_text e.loc in
  let n name fields = node name l fields in
  match e.desc with
  | BoolOp (op, vs) -> n "BoolOp" [ ("op", boolop op); ("values", list expr vs) ]
  | NamedExpr (t, v) -> n "NamedExpr" [ ("target", expr t); ("value", expr v) ]
  | BinOp (a, op, b) -> n "BinOp" [ ("left", expr a); ("op", binop op); ("right", expr b) ]
  | UnaryOp (op, a) -> n "UnaryOp" [ ("op", unaryop op); ("operand", expr a) ]
  | Lambda (a, b) -> n "Lambda" [ ("args", arguments a); ("body", expr b) ]
  | IfExp (t, b, o) -> n "IfExp" [ ("test", expr t); ("body", expr b); ("orelse", expr o) ]
  | Dict (ks, vs) -> n "Dict" [ ("keys", list (opt expr) ks); ("values", list expr vs) ]
  | Set es -> n "Set" [ ("elts", list expr es) ]
  | ListComp (e, cs) -> n "ListComp" [ ("elt", expr e); ("generators", list comprehension cs) ]
  | SetComp (e, cs) -> n "SetComp" [ ("elt", expr e); ("generators", list comprehension cs) ]
  | DictComp (k, v, cs) ->
    n "DictComp" [ ("key", expr k); ("value", expr v); ("generators", list comprehension cs) ]
  | GeneratorExp (e, cs) -> n "GeneratorExp" [ ("elt", expr e); ("generators", list comprehension cs) ]
  | Yield v -> n "Yield" [ ("value", opt expr v) ]
  | YieldFrom v -> n "YieldFrom" [ ("value", expr v) ]
  | Await v -> n "Await" [ ("value", expr v) ]
  | Compare (a, ops, cs) ->
    n "Compare" [ ("left", expr a); ("ops", list cmpop ops); ("comparators", list expr cs) ]
  | Call (f, args, kws) ->
    n "Call" [ ("func", expr f); ("args", list expr args); ("keywords", list keyword kws) ]
  | FormattedValue (v, conv, spec) ->
    n "FormattedValue"
      [ ("value", expr v); ("conversion", string_of_int conv);
        ("format_spec", opt (expr ~in_fstring:true) spec) ]
  | JoinedStr vs -> n "JoinedStr" [ ("values", list (expr ~in_fstring:true) vs) ]
  | Constant c -> n "Constant" [ ("value", constant c) ]
  | Attribute (v, a) -> n "Attribute" [ ("value", expr v); ("attr", text a) ]
  | Subscript (v, s) -> n "Subscript" [ ("value", expr v); ("slice", expr s) ]
  | Starred v -> n "Starred" [ ("value", expr v) ]
  | Name id -> n "Name" [ ("id", text id) ]
  | List es -> n "List" [ ("elts", list expr es) ]
  | Tuple es -> n "Tuple" [ ("elts", list expr es) ]
  | Slice (a, b, c) -> n "Slice" [ ("lower", opt expr a); ("upper", opt expr b); ("step", opt expr c) ]

(* (`async for`, `async with`: python.polypact's $async(e)) *)
and unasync (e : expr) = match e.desc with Call ({ desc = Name "$async"; _ }, [ x ], []) -> (true, x) | _ -> (false, e)

and comprehension (c : comprehension) =
  let c = { c with iter = snd (unasync c.iter) } in
  node "comprehension" ""
    [ ("target", expr c.target); ("iter", expr c.iter); ("ifs", list expr c.ifs) ]

and keyword (k : keyword) = node "keyword" (loc_text k.kloc) [ ("arg", str_opt k.arg); ("value", expr k.value) ]

and arg (a : arg) = node "arg" (loc_text a.aloc) [ ("arg", text a.name); ("annotation", opt expr a.annotation) ]

and arguments (a : arguments) =
  node "arguments" ""
    [ ("posonlyargs", list arg a.posonlyargs); ("args", list arg a.args); ("vararg", opt arg a.vararg);
      ("kwonlyargs", list arg a.kwonlyargs); ("kw_defaults", list (opt expr) a.kw_defaults);
      ("kwarg", opt arg a.kwarg); ("defaults", list expr a.defaults) ]

let alias (a : alias) = node "alias" (loc_text a.alias_loc) [ ("name", text a.aname); ("asname", str_opt a.asname) ]

let rec stmt (s : stmt) =
  let n name fields = node name (loc_text s.sloc) fields in
  let body = list stmt in
  match s.s with
  | FunctionDef f ->
    n (if f.is_async then "AsyncFunctionDef" else "FunctionDef")
      ([ ("name", text f.fname); ("args", arguments f.fargs); ("body", body f.body);
         ("decorator_list", list expr f.decorators); ("returns", opt expr f.returns) ]
       @ (if f.type_params = [] then []   (* dropped when empty, as tests/parser/ast_dump.py does *)
         else [ ("type_params", list (fun (t : type_param) ->
             if String.starts_with ~prefix:"**" t.tname then
               node "ParamSpec" (loc_text t.tloc) [ ("name", text (String.sub t.tname 2 (String.length t.tname - 2))); ("default_value", "None") ]
             else node "TypeVar" (loc_text t.tloc) [ ("name", text t.tname); ("bound", opt expr t.tbound); ("default_value", "None") ])
             f.type_params) ]))
  | ClassDef c ->
    n "ClassDef"
      ([ ("name", text c.cname); ("bases", list expr c.bases); ("keywords", list keyword c.keywords);
         ("body", body c.cbody); ("decorator_list", list expr c.cdecorators) ]
       @ (if c.ctype_params = [] then []
         else [ ("type_params", list (fun (t : type_param) ->
             if String.starts_with ~prefix:"**" t.tname then
               node "ParamSpec" (loc_text t.tloc) [ ("name", text (String.sub t.tname 2 (String.length t.tname - 2))); ("default_value", "None") ]
             else node "TypeVar" (loc_text t.tloc) [ ("name", text t.tname); ("bound", opt expr t.tbound); ("default_value", "None") ])
             c.ctype_params) ]))
  | Return v -> n "Return" [ ("value", opt expr v) ]
  | Delete ts -> n "Delete" [ ("targets", list expr ts) ]
  | Assign (ts, v) -> n "Assign" [ ("targets", list expr ts); ("value", expr v) ]
  | AugAssign (t, op, v) -> n "AugAssign" [ ("target", expr t); ("op", binop op); ("value", expr v) ]
  | AnnAssign (t, a, Some v, _) when a.loc = type_statement -> n "TypeAlias" [ ("name", expr t); ("value", expr v) ]
  | AnnAssign (t, a, v, simple) ->
    n "AnnAssign"
      [ ("target", expr t); ("annotation", expr a); ("value", opt expr v);
        ("simple", if simple then "1" else "0") ]
  | For (t, it, b, e) ->
    let is_async, it = unasync it in
    n (if is_async then "AsyncFor" else "For") [ ("target", expr t); ("iter", expr it); ("body", body b); ("orelse", body e) ]
  | While (t, b, e) -> n "While" [ ("test", expr t); ("body", body b); ("orelse", body e) ]
  | If (t, b, e) -> n "If" [ ("test", expr t); ("body", body b); ("orelse", body e) ]
  | With (items, b) ->
    let is_async = List.exists (fun (i : withitem) -> fst (unasync i.context_expr)) items in
    let items = List.map (fun (i : withitem) -> { i with context_expr = snd (unasync i.context_expr) }) items in
    n (if is_async then "AsyncWith" else "With") [ ("items", list withitem items); ("body", body b) ]
  | Raise (e, c) -> n "Raise" [ ("exc", opt expr e); ("cause", opt expr c) ]
  | Try (b, hs, e, f) ->
    n (if List.exists is_star hs then "TryStar" else "Try")
      [ ("body", body b); ("handlers", list handler hs); ("orelse", body e); ("finalbody", body f) ]
  | Assert (t, m) -> n "Assert" [ ("test", expr t); ("msg", opt expr m) ]
  | Import names -> n "Import" [ ("names", list alias names) ]
  | ImportFrom (m, names, level) ->
    n "ImportFrom" [ ("module", str_opt m); ("names", list alias names); ("level", string_of_int level) ]
  | Global names -> n "Global" [ ("names", list text names) ]
  | Nonlocal names -> n "Nonlocal" [ ("names", list text names) ]
  | Expr e -> n "Expr" [ ("value", expr e) ]
  | Pass -> n "Pass" []
  | Break -> n "Break" []
  | Continue -> n "Continue" []
  | Match (subject, cases) -> n "Match" [ ("subject", expr subject); ("cases", list match_case cases) ]

and match_case (c : match_case) =
  node "match_case" "" [ ("pattern", pattern c.pattern); ("guard", opt expr c.guard); ("body", list stmt c.mbody) ]

and pattern (p : pattern) =
  let n name fields = node name (loc_text p.ploc) fields in
  match p.p with
  | MatchValue e -> n "MatchValue" [ ("value", expr e) ]
  | MatchSingleton c -> n "MatchSingleton" [ ("value", constant c) ]
  | MatchSequence ps -> n "MatchSequence" [ ("patterns", list pattern ps) ]
  | MatchMapping (ks, ps, rest) -> n "MatchMapping" [ ("keys", list expr ks); ("patterns", list pattern ps); ("rest", str_opt rest) ]
  | MatchClass (c, ps, kws, kps) ->
    n "MatchClass" [ ("cls", expr c); ("patterns", list pattern ps); ("kwd_attrs", list text kws); ("kwd_patterns", list pattern kps) ]
  | MatchStar name -> n "MatchStar" [ ("name", str_opt name) ]
  | MatchAs (q, name) -> n "MatchAs" [ ("pattern", opt pattern q); ("name", str_opt name) ]
  | MatchOr ps -> n "MatchOr" [ ("patterns", list pattern ps) ]

and withitem (w : withitem) =
  node "withitem" "" [ ("context_expr", expr w.context_expr); ("optional_vars", opt expr w.optional_vars) ]

and handler (h : handler) =
  node "ExceptHandler" (loc_text h.hloc)
    [ ("type", opt expr (star_type h)); ("name", str_opt h.hname); ("body", list stmt h.hbody) ]

let module_ (m : module_) = node "Module" "" [ ("body", list stmt m.body); ("type_ignores", "[]") ]
