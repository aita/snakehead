(* SPDX-License-Identifier: MIT *)
/* The grammar of the subset (and a little more, so that the parser can be
   compared with CPython's over ordinary Python files): statements, expressions,
   comprehensions, decorators, f-strings (already split by the lexer). Anything
   else is a syntax error at its token. Locations follow CPython: a node spans
   its first to its last token, parentheses around an operand included in the
   enclosing node. */

%{
open Ast

let loc (s : Lexing.position) (e : Lexing.position) =
  { line = s.pos_lnum; col = s.pos_cnum; end_line = e.pos_lnum; end_col = e.pos_cnum }

let st desc s e = { s = desc; sloc = loc s e }

(* The end of a compound statement: the end of the last statement of its last block. *)
let last_end (stmts : stmt list) =
  match List.rev stmts with [] -> no_loc | x :: _ -> x.sloc

let compound desc (s : Lexing.position) (e : Lexing.position) = { s = desc; sloc = loc s e }

let tuple elts s e = mk (Tuple elts) (loc s e)

(* Adjacent string literals: plain ones become one Constant, any f-string makes
   the whole a JoinedStr whose adjacent literal pieces are merged. *)
let join_strings (parts : [ `S of constant | `F of expr list ] list) l =
  let is_f = List.exists (function `F _ -> true | `S _ -> false) parts in
  if not is_f then begin
    match parts with
    | [ `S c ] -> mk (Constant c) l
    | _ ->
      let bytes = List.exists (function `S (Bytes _) -> true | _ -> false) parts in
      let strs = List.exists (function `S (Str _) -> true | _ -> false) parts in
      if bytes && strs then raise (Diag.Error (l, "cannot mix bytes and nonbytes literals"));
      let text = String.concat "" (List.map (function `S (Str s) | `S (Bytes s) -> s | _ -> "") parts) in
      mk (Constant (if bytes then Bytes text else Str text)) l
  end else begin
    let pieces =
      List.concat_map
        (function
          | `S (Str s) -> [ mk (Constant (Str s)) no_loc ]
          | `S _ -> raise (Diag.Error (l, "cannot mix bytes and nonbytes literals"))
          | `F ps -> ps)
        parts
    in
    let rec merge = function
      | { desc = Constant (Str a); _ } :: { desc = Constant (Str b); _ } :: rest ->
        merge (mk (Constant (Str (a ^ b))) no_loc :: rest)
      | { desc = Constant (Str ""); _ } :: rest -> merge rest
      | x :: rest -> x :: merge rest
      | [] -> []
    in
    mk (JoinedStr (merge pieces)) l
  end

type param =
  | P_plain of arg * expr option
  | P_slash
  | P_star
  | P_vararg of arg
  | P_kwarg of arg

let build_arguments l (ps : param list) =
  let bad () = raise (Diag.Error (l, "invalid parameter list")) in
  let posonly = ref [] and args = ref [] and defaults = ref [] in
  let vararg = ref None and kwonly = ref [] and kw_defaults = ref [] and kwarg = ref None in
  let seen_star = ref false in
  List.iter
    (fun p ->
      if !kwarg <> None then raise (Diag.Error (l, "arguments cannot follow var-keyword argument"));
      match p with
      | P_plain (a, d) ->
        if !seen_star then (kwonly := a :: !kwonly; kw_defaults := d :: !kw_defaults)
        else begin
          args := a :: !args;
          match d with
          | Some d -> defaults := d :: !defaults
          | None -> if !defaults <> [] then bad ()
        end
      | P_slash ->
        if !seen_star || !posonly <> [] || !args = [] then bad ();
        posonly := !args;
        args := []
      | P_star -> if !seen_star then bad () else seen_star := true
      | P_vararg a -> if !seen_star then bad () else (seen_star := true; vararg := Some a)
      | P_kwarg a -> kwarg := Some a)
    ps;
  (* a bare `*` needs a keyword-only parameter after it *)
  if !seen_star && !vararg = None && !kwonly = [] then
    raise (Diag.Error (l, "named arguments must follow bare *"));
  { posonlyargs = List.rev !posonly; args = List.rev !args; vararg = !vararg;
    kwonlyargs = List.rev !kwonly; kw_defaults = List.rev !kw_defaults; kwarg = !kwarg;
    defaults = List.rev !defaults }

let no_arguments =
  { posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None;
    defaults = [] }

type call_arg = A_pos of expr | A_kw of keyword

(* CPython's order of arguments: positional ones (`*it` among them) before keyword ones, and
   no positional one and no `*it` after a `**mapping`; a plain positional one is also refused
   after `name=value`. *)
let check_arg_order (xs : call_arg list) =
  ignore
    (List.fold_left
       (fun (seen_kw, seen_dstar) a ->
         match a with
         | A_pos ({ desc = Starred _; _ } as e) ->
           if seen_dstar then raise (Diag.Error (e.loc, "iterable argument unpacking follows keyword argument unpacking"));
           (seen_kw, seen_dstar)
         | A_pos e ->
           if seen_dstar then raise (Diag.Error (e.loc, "positional argument follows keyword argument unpacking"));
           if seen_kw then raise (Diag.Error (e.loc, "positional argument follows keyword argument"));
           (seen_kw, seen_dstar)
         | A_kw { arg = None; _ } -> (seen_kw, true)
         | A_kw _ -> (true, seen_dstar))
       (false, false) xs)

let split_args l (xs : call_arg list) =
  check_arg_order xs;
  let pos = List.filter_map (function A_pos e -> Some e | A_kw _ -> None) xs in
  let kws = List.filter_map (function A_kw k -> Some k | A_pos _ -> None) xs in
  ignore l;
  (pos, kws)

let simple_target (e : expr) = match e.desc with Name _ -> true | _ -> false

(* What CPython's messages call an expression that cannot be a target. *)
let expr_name (e : expr) =
  match e.desc with
  | Call _ -> "function call"
  | Constant (Bool true) -> "True"
  | Constant (Bool false) -> "False"
  | Constant None_ -> "None"
  | Constant Ellipsis -> "ellipsis"
  | Constant _ -> "literal"
  | JoinedStr _ | FormattedValue _ -> "f-string expression"
  | Compare _ -> "comparison"
  | Lambda _ -> "lambda"
  | IfExp _ -> "conditional expression"
  | NamedExpr _ -> "named expression"
  | BoolOp _ | BinOp _ | UnaryOp _ -> "expression"
  | Dict _ -> "dict literal"
  | Set _ -> "set display"
  | ListComp _ -> "list comprehension"
  | SetComp _ -> "set comprehension"
  | DictComp _ -> "dict comprehension"
  | GeneratorExp _ -> "generator expression"
  | Yield _ | YieldFrom _ -> "yield expression"
  | Await _ -> "await expression"
  | Starred _ -> "starred"
  | Slice _ -> "slice"
  | Attribute _ -> "attribute"
  | Subscript _ -> "subscript"
  | Name _ -> "name"
  | List _ -> "list"
  | Tuple _ -> "tuple"

(* The targets CPython's grammar takes: an assignment's, a for's, a with's `as`, a
   comprehension's (names, attributes, subscripts, and lists and tuples of them, a starred one
   among them), and a del's (the same without starred ones). *)
let rec check_target ~verb (e : expr) =
  match e.desc with
  | Name _ | Attribute _ | Subscript _ -> ()
  | Tuple xs | List xs -> List.iter (check_target ~verb) xs
  | Starred x when verb = "assign to" -> check_target ~verb x
  | _ -> raise (Diag.Error (e.loc, Printf.sprintf "cannot %s %s" verb (expr_name e)))

let check_assign = check_target ~verb:"assign to"
let check_delete = check_target ~verb:"delete"

(* An augmented assignment's target, and an annotated one's: a single name, attribute or
   subscript. *)
let check_single what (e : expr) =
  match e.desc with
  | Name _ | Attribute _ | Subscript _ -> ()
  | Tuple _ when what = `Ann -> raise (Diag.Error (e.loc, "only single target (not tuple) can be annotated"))
  | List _ when what = `Ann -> raise (Diag.Error (e.loc, "only single target (not list) can be annotated"))
  | _ when what = `Ann -> raise (Diag.Error (e.loc, "illegal target for annotation"))
  | _ -> raise (Diag.Error (e.loc, Printf.sprintf "'%s' is an illegal expression for augmented assignment" (expr_name e)))

let pat p s e = { p; ploc = loc s e }
%}

%token <string> NAME
%token <Ast.constant> NUMBER
%token <Ast.constant> STRING
%token <Ast.expr list> FSTRING
%token NEWLINE INDENT DEDENT EOF
%token FALSE NONE TRUE AND AS ASSERT ASYNC AWAIT BREAK CLASS CONTINUE DEF DEL ELIF ELSE
%token EXCEPT FINALLY FOR FROM GLOBAL IF IMPORT IN IS LAMBDA NONLOCAL NOT OR PASS RAISE
%token RETURN TRY WHILE WITH YIELD
%token MATCH CASE TYPE  /* soft keywords: the lexer makes them of `match`, `case` and `type` heading a statement */
%token LPAR RPAR LSQB RSQB LBRACE RBRACE COMMA COLON SEMI DOT EQUAL ARROW ELLIPSIS AT
%token COLONEQUAL PLUS MINUS STAR SLASH DSLASH PERCENT DSTAR TILDE AMPER VBAR CIRCUMFLEX
%token LSHIFT RSHIFT LESS GREATER LESSEQ GREATEREQ EQEQ NOTEQ
%token <Ast.binop> AUGASSIGN

/* `(x := e)` binds x; before any other expression, := is an error of its own (atom) */
%nonassoc NAME_ALONE
%nonassoc COLONEQUAL
%left VBAR
%left CIRCUMFLEX
%left AMPER
%left LSHIFT RSHIFT
%left PLUS MINUS
%left STAR SLASH PERCENT DSLASH AT
%nonassoc UNARY
%right DSTAR

%start <Ast.module_> file_input
%start <Ast.expr> expr_input

%%

file_input:
  | body = list(stmt) EOF { { body = List.concat body } }

expr_input:
  | e = testlist_star_expr EOF { e }
  | e = yield_expr EOF { e }

stmt:
  | s = simple_stmts { s }
  | s = compound_stmt { [ s ] }

simple_stmts:
  | s = small_stmt rest = simple_tail { s :: rest }

simple_tail:
  | NEWLINE { [] }
  | SEMI NEWLINE { [] }
  | SEMI s = small_stmt rest = simple_tail { s :: rest }

block:
  | NEWLINE INDENT body = nonempty_list(stmt) DEDENT { List.concat body }
  | s = simple_stmts { s }

/* -- simple statements ------------------------------------------------------------ */

small_stmt:
  | e = testlist_star_expr { st (Expr e) $startpos $endpos }
  | e = yield_expr { st (Expr e) $startpos $endpos }
  | t = testlist_star_expr COLON a = test v = preceded(EQUAL, rhs)?
    { check_single `Ann t;
      st (AnnAssign (t, a, v, simple_target t && t.loc.col = $startpos.Lexing.pos_cnum && t.loc.line = $startpos.Lexing.pos_lnum)) $startpos $endpos }
  | TYPE n = NAME EQUAL v = test
    { st (AnnAssign (mk (Name n) (loc $startpos(n) $endpos(n)), mk (Name "TypeAlias") type_statement, Some v, true)) $startpos $endpos }
  | TYPE NAME LSQB { raise (Diag.Error (loc $startpos $endpos, "a type alias with type parameters (type Name[T] = ...) is not supported yet")) }
  | t = testlist_star_expr op = AUGASSIGN v = rhs { check_single `Aug t; st (AugAssign (t, op, v)) $startpos $endpos }
  | t = testlist_star_expr EQUAL r = assign_rhs
    { let (ts, v) = r in List.iter check_assign (t :: ts); st (Assign (t :: ts, v)) $startpos $endpos }
  | PASS { st Pass $startpos $endpos }
  | BREAK { st Break $startpos $endpos }
  | CONTINUE { st Continue $startpos $endpos }
  | RETURN v = testlist_star_expr? { st (Return v) $startpos $endpos }
  | RAISE { st (Raise (None, None)) $startpos $endpos }
  | RAISE e = test c = preceded(FROM, test)? { st (Raise (Some e, c)) $startpos $endpos }
  | GLOBAL ns = separated_nonempty_list(COMMA, NAME) { st (Global ns) $startpos $endpos }
  | NONLOCAL ns = separated_nonempty_list(COMMA, NAME) { st (Nonlocal ns) $startpos $endpos }
  | DEL ts = exprlist_rest { List.iter check_delete ts; st (Delete ts) $startpos $endpos }
  | ASSERT t = test m = preceded(COMMA, test)? { st (Assert (t, m)) $startpos $endpos }
  | IMPORT names = separated_nonempty_list(COMMA, dotted_as_name) { st (Import names) $startpos $endpos }
  | FROM m = import_from_module IMPORT names = import_names
    { let (level, modname) = m in st (ImportFrom (modname, names, level)) $startpos $endpos }

rhs:
  | e = testlist_star_expr { e }
  | e = yield_expr { e }

assign_rhs:
  | v = rhs { ([], v) }
  | t = rhs EQUAL r = assign_rhs { let (ts, v) = r in (t :: ts, v) }

dotted_name:
  | n = NAME { n }
  | d = dotted_name DOT n = NAME { d ^ "." ^ n }

dotted_as_name:
  | n = dotted_name a = preceded(AS, NAME)? { { aname = n; asname = a; alias_loc = loc $startpos $endpos } }

import_as_name:
  | n = NAME a = preceded(AS, NAME)? { { aname = n; asname = a; alias_loc = loc $startpos $endpos } }

dots:
  | DOT { 1 }
  | ELLIPSIS { 3 }
  | d = dots DOT { d + 1 }
  | d = dots ELLIPSIS { d + 3 }

import_from_module:
  | m = dotted_name { (0, Some m) }
  | d = dots m = dotted_name { (d, Some m) }
  | d = dots { (d, None) }

import_names:
  | STAR { [ { aname = "*"; asname = None; alias_loc = loc $startpos $endpos } ] }
  | ns = separated_nonempty_list(COMMA, import_as_name) { ns }  /* a trailing comma only inside parentheses */
  | LPAR ns = import_as_names RPAR { ns }

import_as_names:
  | n = import_as_name { [ n ] }
  | n = import_as_name COMMA { [ n ] }
  | n = import_as_name COMMA rest = import_as_names { n :: rest }

/* -- compound statements ---------------------------------------------------------- */

compound_stmt:
  | s = if_stmt { s }
  | MATCH s = match_subject COLON NEWLINE INDENT cs = nonempty_list(case_block) DEDENT
    { compound (Match (s, cs)) $startpos $endpos }
  | WHILE t = namedexpr_test COLON b = block e = preceded(pair(ELSE, COLON), block)?
    { let e = Option.value e ~default:[] in compound (While (t, b, e)) $startpos $endpos }
  | FOR t = exprlist IN it = testlist_star_expr COLON b = block e = preceded(pair(ELSE, COLON), block)?
    { check_assign t; let e = Option.value e ~default:[] in compound (For (t, it, b, e)) $startpos $endpos }
  | TRY COLON b = block hs = nonempty_list(handler) e = preceded(pair(ELSE, COLON), block)?
    f = preceded(pair(FINALLY, COLON), block)?
    { let e = Option.value e ~default:[] and f = Option.value f ~default:[] in
      compound (Try (b, hs, e, f)) $startpos $endpos }
  | TRY COLON b = block FINALLY COLON f = block { compound (Try (b, [], [], f)) $startpos $endpos }
  | WITH items = separated_nonempty_list(COMMA, with_item) COLON b = block
    { compound (With (items, b)) $startpos $endpos }
  | ds = list(decorator) kw = DEF n = NAME tps = loption(delimited(LSQB, separated_nonempty_list(COMMA, type_param), RSQB))
    LPAR ps = params RPAR r = preceded(ARROW, test)? COLON b = block
    { let s = $startpos(kw) in ignore kw;
      compound (FunctionDef { fname = n; fargs = build_arguments (loc $startpos $endpos) ps; body = b;
                              decorators = ds; returns = r; type_params = tps; is_async = false }) s $endpos }
  | ds = list(decorator) kw = ASYNC DEF n = NAME tps = loption(delimited(LSQB, separated_nonempty_list(COMMA, type_param), RSQB))
    LPAR ps = params RPAR r = preceded(ARROW, test)? COLON b = block
    { let s = $startpos(kw) in ignore kw;
      compound (FunctionDef { fname = n; fargs = build_arguments (loc $startpos $endpos) ps; body = b;
                              decorators = ds; returns = r; type_params = tps; is_async = true }) s $endpos }
  | ds = list(decorator) kw = CLASS n = NAME tps = loption(delimited(LSQB, separated_nonempty_list(COMMA, type_param), RSQB))
    args = class_args COLON b = block
    { let s = $startpos(kw) in ignore kw;
      let (bases, kws) = args in
      compound (ClassDef { cname = n; bases; keywords = kws; cbody = b; cdecorators = ds; ctype_params = tps }) s $endpos }

class_args:
  | { ([], []) }
  | LPAR RPAR { ([], []) }
  | LPAR a = arglist RPAR { split_args (loc $startpos $endpos) a }

decorator:
  | AT e = namedexpr_test NEWLINE { e }

/* -- match statements ------------------------------------------------------------- */

match_subject:
  | e = namedexpr_test { e }
  | e = subject_elem COMMA { tuple [ e ] $startpos $endpos }
  | e = subject_elem COMMA rest = subject_elems { tuple (e :: rest) $startpos $endpos }

subject_elem:
  | e = namedexpr_test { e }
  | e = star_expr { e }

subject_elems:
  | e = subject_elem { [ e ] }
  | e = subject_elem COMMA { [ e ] }
  | e = subject_elem COMMA rest = subject_elems { e :: rest }

case_block:
  | CASE p = patterns g = preceded(IF, namedexpr_test)? COLON b = block { { pattern = p; guard = g; mbody = b } }

patterns:
  | ps = open_sequence_pattern { pat (MatchSequence ps) $startpos $endpos }
  | p = pattern { p }

pattern:
  | p = or_pattern { p }
  | p = or_pattern AS n = NAME
    { if n = "_" then raise (Diag.Error (loc $startpos(n) $endpos(n), "cannot use '_' as a target"));
      pat (MatchAs (Some p, Some n)) $startpos $endpos }

or_pattern:
  | p = closed_pattern { p }
  | p = closed_pattern rest = nonempty_list(preceded(VBAR, closed_pattern)) { pat (MatchOr (p :: rest)) $startpos $endpos }

closed_pattern:
  | e = literal_expr { match e.desc with Constant ((None_ | Bool _) as c) -> pat (MatchSingleton c) $startpos $endpos | _ -> pat (MatchValue e) $startpos $endpos }
  | n = NAME { pat (MatchAs (None, (if n = "_" then None else Some n))) $startpos $endpos }
  | a = name_or_attr DOT n = NAME { pat (MatchValue (mk (Attribute (a, n)) (loc $startpos $endpos))) $startpos $endpos }
  | LPAR p = pattern RPAR { p }
  | LPAR RPAR { pat (MatchSequence []) $startpos $endpos }
  | LPAR ps = open_sequence_pattern RPAR { pat (MatchSequence ps) $startpos $endpos }
  | LSQB ps = loption(maybe_sequence_pattern) RSQB { pat (MatchSequence ps) $startpos $endpos }
  | LBRACE RBRACE { pat (MatchMapping ([], [], None)) $startpos $endpos }
  | LBRACE r = double_star_pattern COMMA? RBRACE { pat (MatchMapping ([], [], Some r)) $startpos $endpos }
  | LBRACE kvs = key_value_patterns_rev COMMA? RBRACE
    { let kvs = List.rev kvs in pat (MatchMapping (List.map fst kvs, List.map snd kvs, None)) $startpos $endpos }
  | LBRACE kvs = key_value_patterns_rev COMMA r = double_star_pattern COMMA? RBRACE
    { let kvs = List.rev kvs in pat (MatchMapping (List.map fst kvs, List.map snd kvs, Some r)) $startpos $endpos }
  | c = name_or_attr LPAR a = class_args_pattern RPAR
    { let (ps, kws) = a in pat (MatchClass (c, ps, List.map fst kws, List.map snd kws)) $startpos $endpos }

literal_expr:
  | c = NUMBER { mk (Constant c) (loc $startpos $endpos) }
  | m = MINUS c = NUMBER { ignore m; mk (UnaryOp (USub, mk (Constant c) (loc $startpos(c) $endpos(c)))) (loc $startpos $endpos) }
  | a = signed_number PLUS c = NUMBER { mk (BinOp (a, Add, mk (Constant c) (loc $startpos(c) $endpos(c)))) (loc $startpos $endpos) }
  | a = signed_number MINUS c = NUMBER { mk (BinOp (a, Sub, mk (Constant c) (loc $startpos(c) $endpos(c)))) (loc $startpos $endpos) }
  | ss = nonempty_list(string)
    { let e = join_strings ss (loc $startpos $endpos) in
      (match e.desc with JoinedStr _ -> raise (Diag.Error (e.loc, "patterns may only match literals and attribute lookups")) | _ -> ());
      e }
  | NONE { mk (Constant None_) (loc $startpos $endpos) }
  | TRUE { mk (Constant (Bool true)) (loc $startpos $endpos) }
  | FALSE { mk (Constant (Bool false)) (loc $startpos $endpos) }

signed_number:
  | c = NUMBER { mk (Constant c) (loc $startpos $endpos) }
  | m = MINUS c = NUMBER { ignore m; mk (UnaryOp (USub, mk (Constant c) (loc $startpos(c) $endpos(c)))) (loc $startpos $endpos) }

name_or_attr:
  | n = NAME { mk (Name n) (loc $startpos $endpos) }
  | a = name_or_attr DOT n = NAME { mk (Attribute (a, n)) (loc $startpos $endpos) }

open_sequence_pattern:
  | p = maybe_star_pattern COMMA rest = loption(maybe_sequence_pattern) { p :: rest }

maybe_sequence_pattern:
  | p = maybe_star_pattern { [ p ] }
  | p = maybe_star_pattern COMMA { [ p ] }
  | p = maybe_star_pattern COMMA rest = maybe_sequence_pattern { p :: rest }

maybe_star_pattern:
  | p = pattern { p }
  | STAR n = NAME { pat (MatchStar (if n = "_" then None else Some n)) $startpos $endpos }

double_star_pattern:
  | DSTAR n = NAME
    { if n = "_" then raise (Diag.Error (loc $startpos(n) $endpos(n), "cannot use '_' as a target")); n }

key_value_patterns_rev:
  | kv = key_value_pattern { [ kv ] }
  | kvs = key_value_patterns_rev COMMA kv = key_value_pattern { kv :: kvs }

key_value_pattern:
  | k = literal_expr COLON p = pattern { (k, p) }
  | a = name_or_attr DOT n = NAME COLON p = pattern { (mk (Attribute (a, n)) (loc $startpos(a) $endpos(n)), p) }

class_args_pattern:
  | { ([], []) }
  | ps = positional_patterns_rev COMMA? { (List.rev ps, []) }
  | kws = keyword_patterns_rev COMMA? { ([], List.rev kws) }
  | ps = positional_patterns_rev COMMA kws = keyword_patterns_rev COMMA? { (List.rev ps, List.rev kws) }

positional_patterns_rev:
  | p = pattern { [ p ] }
  | ps = positional_patterns_rev COMMA p = pattern { p :: ps }

keyword_patterns_rev:
  | kw = keyword_pattern { [ kw ] }
  | kws = keyword_patterns_rev COMMA kw = keyword_pattern { kw :: kws }

keyword_pattern:
  | n = NAME EQUAL p = pattern { (n, p) }

if_stmt:
  | IF t = namedexpr_test COLON b = block rest = elif_chain
    { compound (If (t, b, rest)) $startpos $endpos }

elif_chain:
  | { [] }
  | ELSE COLON b = block { b }
  | ELIF t = namedexpr_test COLON b = block rest = elif_chain
    { [ compound (If (t, b, rest)) $startpos $endpos ] }

handler:
  | EXCEPT COLON b = block { { htype = None; hname = None; hbody = b; hloc = loc $startpos $endpos } }
  | EXCEPT t = test n = preceded(AS, NAME)? COLON b = block
    { { htype = Some t; hname = n; hbody = b; hloc = loc $startpos $endpos } }

type_param:
  | n = NAME b = preceded(COLON, test)? { { tname = n; tbound = b; tloc = loc $startpos $endpos } }
  | DSTAR n = NAME { { tname = "**" ^ n; tbound = None; tloc = loc $startpos $endpos } }   /* a ParamSpec */
  | STAR NAME { raise (Diag.Error (loc $startpos $endpos, "a type parameter for several types (*Ts, a TypeVarTuple) is not supported yet: write a tuple[T, ...], or a function for each number of values")) }
  | n = NAME preceded(COLON, test)? EQUAL test
    { raise (Diag.Error (loc $startpos $endpos, Printf.sprintf "a default of a type parameter (%s = ..., PEP 696) is not supported yet: write the type where the class is named" n)) }

with_item:
  | e = test v = preceded(AS, star_target)?
    { (match e.desc with
       | Tuple _ when v = None && e.loc.col = $startpos.Lexing.pos_cnum ->
         raise (Diag.Error (e.loc, "a parenthesized with statement is not supported"))
       | _ -> ());
      Option.iter check_assign v;
      { context_expr = e; optional_vars = v } }

star_target:
  | e = expr { e }

params:
  | { [] }
  | ps = param_list { ps }

param_list:
  | p = param { [ p ] }
  | p = param COMMA { [ p ] }
  | p = param COMMA rest = param_list { p :: rest }

param:
  | a = typed_arg d = preceded(EQUAL, test)? { P_plain (a, d) }
  | SLASH { P_slash }
  | STAR { P_star }
  | STAR a = typed_arg { P_vararg a }
  | DSTAR a = typed_arg { P_kwarg a }

typed_arg:
  | n = NAME t = preceded(COLON, test)? { { name = n; annotation = t; aloc = loc $startpos $endpos } }

lambda_params:
  | p = lambda_param { [ p ] }
  | p = lambda_param COMMA { [ p ] }
  | p = lambda_param COMMA rest = lambda_params { p :: rest }

lambda_param:
  | a = plain_arg d = preceded(EQUAL, test)? { P_plain (a, d) }
  | SLASH { P_slash }
  | STAR { P_star }
  | STAR a = plain_arg { P_vararg a }
  | DSTAR a = plain_arg { P_kwarg a }

plain_arg:
  | n = NAME { { name = n; annotation = None; aloc = loc $startpos $endpos } }

/* -- expressions ------------------------------------------------------------------ */

elem:
  | e = test { e }
  | e = star_expr { e }

elems:
  | e = elem { [ e ] }
  | e = elem COMMA { [ e ] }
  | e = elem COMMA rest = elems { e :: rest }

testlist_star_expr:
  | e = elem { e }
  | e = elem COMMA { tuple [ e ] $startpos $endpos }
  | e = elem COMMA rest = elems { tuple (e :: rest) $startpos $endpos }

star_expr:
  | STAR e = expr { mk (Starred e) (loc $startpos $endpos) }

expr_or_star:
  | e = expr { e }
  | e = star_expr { e }

exprlist_rest:
  | e = expr_or_star { [ e ] }
  | e = expr_or_star COMMA { [ e ] }
  | e = expr_or_star COMMA rest = exprlist_rest { e :: rest }

exprlist:
  | e = expr_or_star { e }
  | e = expr_or_star COMMA { tuple [ e ] $startpos $endpos }
  | e = expr_or_star COMMA rest = exprlist_rest { tuple (e :: rest) $startpos $endpos }

yield_expr:
  | YIELD { mk (Yield None) (loc $startpos $endpos) }
  | YIELD FROM e = test { mk (YieldFrom e) (loc $startpos $endpos) }
  | YIELD e = testlist_star_expr { mk (Yield (Some e)) (loc $startpos $endpos) }

namedexpr_test:
  | e = test { e }
  | e = namedexpr { e }

namedexpr:
  | n = NAME COLONEQUAL v = test
    { mk (NamedExpr (mk (Name n) (loc $startpos(n) $endpos(n)), v)) (loc $startpos $endpos) }

test:
  | e = or_test { e }
  | b = or_test IF t = or_test ELSE o = test { mk (IfExp (t, b, o)) (loc $startpos $endpos) }
  | LAMBDA ps = loption(lambda_params) COLON b = test
    { mk (Lambda (build_arguments (loc $startpos $endpos) ps, b)) (loc $startpos $endpos) }

test_nocond:
  | e = or_test { e }

or_test:
  | e = and_test { e }
  | e = and_test rest = nonempty_list(preceded(OR, and_test)) { mk (BoolOp (Or, e :: rest)) (loc $startpos $endpos) }

and_test:
  | e = not_test { e }
  | e = not_test rest = nonempty_list(preceded(AND, not_test)) { mk (BoolOp (And, e :: rest)) (loc $startpos $endpos) }

not_test:
  | NOT e = not_test { mk (UnaryOp (Not, e)) (loc $startpos $endpos) }
  | e = comparison { e }

comparison:
  | e = expr { e }
  | e = expr rest = nonempty_list(pair(comp_op, expr))
    { mk (Compare (e, List.map fst rest, List.map snd rest)) (loc $startpos $endpos) }

comp_op:
  | LESS { Lt }
  | GREATER { Gt }
  | EQEQ { Eq }
  | GREATEREQ { GtE }
  | LESSEQ { LtE }
  | NOTEQ { NotEq }
  | IN { In }
  | NOT IN { NotIn }
  | IS { Is }
  | IS NOT { IsNot }

expr:
  | a = expr VBAR b = expr { mk (BinOp (a, BitOr, b)) (loc $startpos $endpos) }
  | a = expr CIRCUMFLEX b = expr { mk (BinOp (a, BitXor, b)) (loc $startpos $endpos) }
  | a = expr AMPER b = expr { mk (BinOp (a, BitAnd, b)) (loc $startpos $endpos) }
  | a = expr LSHIFT b = expr { mk (BinOp (a, LShift, b)) (loc $startpos $endpos) }
  | a = expr RSHIFT b = expr { mk (BinOp (a, RShift, b)) (loc $startpos $endpos) }
  | a = expr PLUS b = expr { mk (BinOp (a, Add, b)) (loc $startpos $endpos) }
  | a = expr MINUS b = expr { mk (BinOp (a, Sub, b)) (loc $startpos $endpos) }
  | a = expr STAR b = expr { mk (BinOp (a, Mult, b)) (loc $startpos $endpos) }
  | a = expr SLASH b = expr { mk (BinOp (a, Div, b)) (loc $startpos $endpos) }
  | a = expr PERCENT b = expr { mk (BinOp (a, Mod, b)) (loc $startpos $endpos) }
  | a = expr DSLASH b = expr { mk (BinOp (a, FloorDiv, b)) (loc $startpos $endpos) }
  | a = expr AT b = expr { mk (BinOp (a, MatMult, b)) (loc $startpos $endpos) }
  | a = expr DSTAR b = expr { mk (BinOp (a, Pow, b)) (loc $startpos $endpos) }
  | MINUS e = expr %prec UNARY { mk (UnaryOp (USub, e)) (loc $startpos $endpos) }
  | PLUS e = expr %prec UNARY { mk (UnaryOp (UAdd, e)) (loc $startpos $endpos) }
  | TILDE e = expr %prec UNARY { mk (UnaryOp (Invert, e)) (loc $startpos $endpos) }
  | AWAIT e = primary { mk (Await e) (loc $startpos $endpos) }
  | e = primary { e }

primary:
  | e = atom { e }
  | f = primary LPAR a = loption(arglist) RPAR
    { let (pos, kws) = split_args (loc $startpos $endpos) a in mk (Call (f, pos, kws)) (loc $startpos $endpos) }
  | f = primary lp = LPAR g = namedexpr_test c = comp_for rp = RPAR
    { ignore lp; ignore rp;
      mk (Call (f, [ mk (GeneratorExp (g, c)) (loc $startpos(lp) $endpos(rp)) ], [])) (loc $startpos $endpos) }
  | v = primary LSQB s = subscriptlist RSQB { mk (Subscript (v, s)) (loc $startpos $endpos) }
  | v = primary DOT n = NAME { mk (Attribute (v, n)) (loc $startpos $endpos) }

arglist:
  | a = argument { [ a ] }
  | a = argument COMMA { [ a ] }
  | a = argument COMMA rest = arglist { a :: rest }

argument:
  | e = test { A_pos e }
  | n = NAME EQUAL v = test { A_kw { arg = Some n; value = v; kloc = loc $startpos $endpos } }
  | STAR e = test { A_pos (mk (Starred e) (loc $startpos $endpos)) }
  | DSTAR e = test { A_kw { arg = None; value = e; kloc = loc $startpos $endpos } }
  | e = namedexpr { A_pos e }

subscriptlist:
  | s = subscript { match s.desc with Starred _ -> tuple [ s ] $startpos $endpos | _ -> s }  /* a[*b] is a[(*b,)] */
  | s = subscript COMMA { tuple [ s ] $startpos $endpos }
  | s = subscript COMMA rest = subscript_rest { tuple (s :: rest) $startpos $endpos }

subscript_rest:
  | s = subscript { [ s ] }
  | s = subscript COMMA { [ s ] }
  | s = subscript COMMA rest = subscript_rest { s :: rest }

subscript:
  | e = namedexpr_test { e }
  | e = star_expr { e }
  | lo = test COLON r = slice_rest { let (hi, step) = r in mk (Slice (Some lo, hi, step)) (loc $startpos $endpos) }
  | COLON r = slice_rest { let (hi, step) = r in mk (Slice (None, hi, step)) (loc $startpos $endpos) }

slice_rest:
  | { (None, None) }
  | hi = test { (Some hi, None) }
  | COLON { (None, None) }
  | hi = test COLON { (Some hi, None) }
  | COLON step = test { (None, Some step) }
  | hi = test COLON step = test { (Some hi, Some step) }

atom:
  | n = NAME %prec NAME_ALONE { mk (Name n) (loc $startpos $endpos) }
  | c = NUMBER { mk (Constant c) (loc $startpos $endpos) }
  | ss = nonempty_list(string) { join_strings ss (loc $startpos $endpos) }
  | ELLIPSIS { mk (Constant Ellipsis) (loc $startpos $endpos) }
  | NONE { mk (Constant None_) (loc $startpos $endpos) }
  | TRUE { mk (Constant (Bool true)) (loc $startpos $endpos) }
  | FALSE { mk (Constant (Bool false)) (loc $startpos $endpos) }
  | LPAR RPAR { tuple [] $startpos $endpos }
  | LPAR e = yield_expr RPAR { e }
  | LPAR e = namedexpr_test RPAR { e }
  | LPAR t = test COLONEQUAL
    { raise (Diag.Error (t.loc, "cannot use assignment expressions with " ^ expr_name t)) }
  | LPAR e = list_elem COMMA RPAR { tuple [ e ] $startpos $endpos }
  | LPAR e = list_elem COMMA rest = list_elems RPAR { tuple (e :: rest) $startpos $endpos }
  | LPAR g = namedexpr_test c = comp_for RPAR { mk (GeneratorExp (g, c)) (loc $startpos $endpos) }
  | LSQB RSQB { mk (List []) (loc $startpos $endpos) }
  | LSQB es = list_elems RSQB { mk (List es) (loc $startpos $endpos) }
  | LSQB g = namedexpr_test c = comp_for RSQB { mk (ListComp (g, c)) (loc $startpos $endpos) }
  | LBRACE RBRACE { mk (Dict ([], [])) (loc $startpos $endpos) }
  | LBRACE es = list_elems RBRACE { mk (Set es) (loc $startpos $endpos) }
  | LBRACE g = namedexpr_test c = comp_for RBRACE { mk (SetComp (g, c)) (loc $startpos $endpos) }
  | LBRACE kvs = dict_items RBRACE
    { mk (Dict (List.map fst kvs, List.map snd kvs)) (loc $startpos $endpos) }
  | LBRACE k = test COLON v = test c = comp_for RBRACE { mk (DictComp (k, v, c)) (loc $startpos $endpos) }

list_elems:
  | e = list_elem { [ e ] }
  | e = list_elem COMMA { [ e ] }
  | e = list_elem COMMA rest = list_elems { e :: rest }

list_elem:
  | e = namedexpr_test { e }
  | e = star_expr { e }

dict_items:
  | kv = dict_item { [ kv ] }
  | kv = dict_item COMMA { [ kv ] }
  | kv = dict_item COMMA rest = dict_items { kv :: rest }

dict_item:
  | k = test COLON v = test { (Some k, v) }
  | DSTAR v = expr { (None, v) }

string:
  | s = STRING { `S s }
  | f = FSTRING { `F f }

comp_for:
  | FOR t = exprlist IN it = or_test ifs = list(preceded(IF, test_nocond)) rest = loption(comp_for)
    { check_assign t; { target = t; iter = it; ifs } :: rest }
