(* SPDX-License-Identifier: MIT *)
(* polypact's parser (pygram.ml, from python.polypact) against menhir's, over files: the same tree with
   the same places, or the same error (compiler/polypact/compare.py builds and runs it).

       trial LIST [time]       LIST: a file's path on each line; time: the seconds of both

   The lexer is the compiler's. The tree polypact builds has types of its own: it is copied into Ast. An
   f-string's expression, which the lexer has parsed already, passes through as a name that is its number. *)

module A = Syntax.Ast
module G = Pygram
module L = Syntax.Lexer
module P = Syntax.Parser
let gp (p : L.pos) : G.pos = { offset = 0; line = p.pline; col = p.pcol }
let gl a b : G.loc = { start = gp a; end_ = gp b }
let zero : G.pos = { offset = 0; line = 0; col = 0 }
let noloc : G.loc = { start = zero; end_ = zero }
let al (l : G.loc) : A.loc = { line = l.start.line; col = l.start.col; end_line = l.end_.line; end_col = l.end_.col }
let held : A.expr array ref = ref [||] and nheld = ref 0
let hold e = if !nheld >= Array.length !held then held := Array.append !held (Array.make (1024 + !nheld) e); !held.(!nheld) <- e; incr nheld; !nheld - 1
let constant : A.constant -> G.constant_kind = function
  | Int s -> Int s | Float (f, s) -> Float (f, s) | Imag f -> Imag f | Str s -> Str s | Bytes s -> Bytes s | Bool b -> Bool b | None_ -> None_ | Ellipsis -> Ellipsis
let con (c : G.constant) : A.constant = match c.kind with
  | Int s -> Int s | Float (f, s) -> Float (f, s) | Imag f -> Imag f | Str s -> Str s | Bytes s -> Bytes s | Bool b -> Bool b | None_ -> None_ | Ellipsis -> Ellipsis
let gconst c l : G.constant = { kind = constant c; loc = l }
let gexpr (e : A.expr) : G.expr = match e.desc with
  | Constant c -> { kind = Constant (gconst c noloc); loc = noloc }
  | _ -> { kind = Name (Printf.sprintf "\000%d" (hold e)); loc = noloc }
let kw : (A.binop -> G.binop) = Obj.magic
let token (t : L.tok) : G.token =
  let l = gl t.s t.e in
  let u k s = G.make_token k () l s in
  match t.t with
  | P.NAME s -> G.make_token G.tok_name s l s
  | NUMBER c -> G.make_token G.tok_number (gconst c l) l "" | STRING c -> G.make_token G.tok_string ({ kind = Constant (gconst c noloc); loc = noloc } : G.expr) l ""
  | FSTRING ps -> G.make_token G.tok_fstring (List.map gexpr ps) l ""
  | AUGASSIGN o -> G.make_token G.tok_augassign (kw o) l ""
  | NEWLINE -> u G.tok_newline "" | INDENT -> u G.tok_indent "" | DEDENT -> u G.tok_dedent "" | EOF -> u G.tok_eof ""
  | FALSE -> u G.tok_false "" | NONE -> u G.tok_none "" | TRUE -> u G.tok_true "" | AND -> u G.tok_and "" | AS -> u G.tok_as "" | ASSERT -> u G.tok_assert ""
  | ASYNC -> u G.tok_async "" | AWAIT -> u G.tok_await "" | BREAK -> u G.tok_break "" | CLASS -> u G.tok_class "" | CONTINUE -> u G.tok_continue "" | DEF -> u G.tok_def ""
  | DEL -> u G.tok_del "" | ELIF -> u G.tok_elif "" | ELSE -> u G.tok_else "" | EXCEPT -> u G.tok_except "" | FINALLY -> u G.tok_finally "" | FOR -> u G.tok_for ""
  | FROM -> u G.tok_from "" | GLOBAL -> u G.tok_global "" | IF -> u G.tok_if "" | IMPORT -> u G.tok_import "" | IN -> u G.tok_in "" | IS -> u G.tok_is "" | LAMBDA -> u G.tok_lambda ""
  | NONLOCAL -> u G.tok_nonlocal "" | NOT -> u G.tok_not "" | OR -> u G.tok_or "" | PASS -> u G.tok_pass "" | RAISE -> u G.tok_raise "" | RETURN -> u G.tok_return "" | TRY -> u G.tok_try ""
  | WHILE -> u G.tok_while "" | WITH -> u G.tok_with "" | YIELD -> u G.tok_yield "" | MATCH -> u G.tok_match "" | CASE -> u G.tok_case "" | TYPE -> u G.tok_type ""
  | LPAR -> u G.tok_lpar "" | RPAR -> u G.tok_rpar "" | LSQB -> u G.tok_lsqb "" | RSQB -> u G.tok_rsqb "" | LBRACE -> u G.tok_lbrace "" | RBRACE -> u G.tok_rbrace ""
  | COMMA -> u G.tok_comma "" | COLON -> u G.tok_colon "" | SEMI -> u G.tok_semi "" | DOT -> u G.tok_dot "" | EQUAL -> u G.tok_equal "" | ARROW -> u G.tok_arrow "" | ELLIPSIS -> u G.tok_ellipsis ""
  | AT -> u G.tok_at "" | COLONEQUAL -> u G.tok_colonequal "" | PLUS -> u G.tok_plus "" | MINUS -> u G.tok_minus "" | STAR -> u G.tok_star "" | SLASH -> u G.tok_slash "" | DSLASH -> u G.tok_dslash ""
  | PERCENT -> u G.tok_percent "" | DSTAR -> u G.tok_dstar "" | TILDE -> u G.tok_tilde "" | AMPER -> u G.tok_amper "" | VBAR -> u G.tok_vbar "" | CIRCUMFLEX -> u G.tok_circumflex ""
  | LSHIFT -> u G.tok_lshift "" | RSHIFT -> u G.tok_rshift "" | LESS -> u G.tok_less "" | GREATER -> u G.tok_greater "" | LESSEQ -> u G.tok_lesseq "" | GREATEREQ -> u G.tok_greatereq ""
  | EQEQ -> u G.tok_eqeq "" | NOTEQ -> u G.tok_noteq ""
(* the generated tree as Ast *)
let o = Option.map and m = List.map
let rec expr (e : G.expr) : A.expr = match e.kind with
  | Name s when String.length s > 0 && s.[0] = '\000' -> !held.(int_of_string (String.sub s 1 (String.length s - 1)))
  | Name "type statement" -> { desc = Name "TypeAlias"; loc = A.type_statement }
  | k -> { desc = desc k; loc = al e.loc }
and desc : G.expr_kind -> A.expr_desc = function
  | BoolOp (a, b) -> BoolOp ((Obj.magic : G.boolop -> A.boolop) a, m expr b) | NamedExpr (a, b) -> NamedExpr (expr a, expr b)
  | BinOp (a, b, c) -> BinOp (expr a, (Obj.magic : G.binop -> A.binop) b, expr c) | UnaryOp (a, b) -> UnaryOp ((Obj.magic : G.unaryop -> A.unaryop) a, expr b)
  | Lambda (a, b) -> Lambda (arguments a, expr b) | IfExp (a, b, c) -> IfExp (expr a, expr b, expr c)
  | Dict (a, b) -> Dict (m (o expr) a, m expr b) | Set a -> Set (m expr a) | ListComp (a, b) -> ListComp (expr a, m comp b) | SetComp (a, b) -> SetComp (expr a, m comp b)
  | DictComp (a, b, c) -> DictComp (expr a, expr b, m comp c) | GeneratorExp (a, b) -> GeneratorExp (expr a, m comp b)
  | Yield a -> Yield (o expr a) | YieldFrom a -> YieldFrom (expr a) | Await a -> Await (expr a)
  | Compare (a, b, c) -> Compare (expr a, m (Obj.magic : G.cmpop -> A.cmpop) b, m expr c) | Call (a, b, c) -> Call (expr a, m expr b, m keyword c)
  | FormattedValue (a, b, c) -> FormattedValue (expr a, b, o expr c) | JoinedStr a -> JoinedStr (m expr a) | Constant c -> Constant (con c)
  | Attribute (a, b) -> Attribute (expr a, b) | Subscript (a, b) -> Subscript (expr a, expr b) | Starred a -> Starred (expr a) | Name s -> Name s
  | List a -> List (m expr a) | Tuple a -> Tuple (m expr a) | Slice (a, b, c) -> Slice (o expr a, o expr b, o expr c)
and comp (c : G.comprehension) : A.comprehension = { target = expr c.target; iter = expr c.iter; ifs = m expr c.ifs }
and keyword (k : G.keyword) : A.keyword = { arg = k.arg; value = expr k.value; kloc = al k.kloc }
and arguments (a : G.arguments) : A.arguments =
  { posonlyargs = m arg a.posonlyargs; args = m arg a.args; vararg = o arg a.vararg; kwonlyargs = m arg a.kwonlyargs; kw_defaults = m (o expr) a.kw_defaults; kwarg = o arg a.kwarg; defaults = m expr a.defaults }
and arg (a : G.arg) : A.arg = { name = a.name; annotation = o expr a.annotation; aloc = al a.aloc }
let alias (a : G.alias) : A.alias = { aname = a.aname; asname = a.asname; alias_loc = al a.alias_loc }
let rec pattern (p : G.pattern) : A.pattern = { p = pdesc p.kind; ploc = al p.loc }
and pdesc : G.pattern_kind -> A.pattern_desc = function
  | MatchValue e -> MatchValue (expr e) | MatchSingleton c -> MatchSingleton (con c) | MatchSequence a -> MatchSequence (m pattern a)
  | MatchMapping (a, b, c) -> MatchMapping (m expr a, m pattern b, c) | MatchClass (a, b, c, d) -> MatchClass (expr a, m pattern b, c, m pattern d)
  | MatchStar a -> MatchStar a | MatchAs (a, b) -> MatchAs (o pattern a, b) | MatchOr a -> MatchOr (m pattern a)
let tparam (t : G.type_param) : A.type_param = { tname = t.tname; tbound = o expr t.tbound; tloc = al t.tloc }
let rec stmt (s : G.stmt) : A.stmt = { s = sdesc s.kind; sloc = al s.loc }
and ss x = m stmt x
and sdesc : G.stmt_kind -> A.stmt_desc = function
  | FunctionDef f -> FunctionDef { fname = f.fname; fargs = arguments f.fargs; body = ss f.body; decorators = m expr f.decorators; returns = o expr f.returns; type_params = m tparam f.type_params; is_async = f.is_async }
  | ClassDef c -> ClassDef { cname = c.cname; bases = m expr c.bases; keywords = m keyword c.keywords; cbody = ss c.cbody; cdecorators = m expr c.cdecorators; ctype_params = m tparam c.ctype_params }
  | Return a -> Return (o expr a) | Delete a -> Delete (m expr a) | Assign (a, b) -> Assign (m expr a, expr b) | AugAssign (a, b, c) -> AugAssign (expr a, (Obj.magic : G.binop -> A.binop) b, expr c)
  | AnnAssign (a, b, c, d) -> AnnAssign (expr a, expr b, o expr c, d) | For (a, b, c, d) -> For (expr a, expr b, ss c, ss d) | While (a, b, c) -> While (expr a, ss b, ss c)
  | If (a, b, c) -> If (expr a, ss b, ss c)
  | With (a, b) -> With (m (fun (w : G.withitem) : A.withitem -> { context_expr = expr w.context_expr; optional_vars = o expr w.optional_vars }) a, ss b)
  | Raise (a, b) -> Raise (o expr a, o expr b)
  | Try (a, b, c, d) -> Try (ss a, m (fun (h : G.handler) : A.handler -> { htype = o expr h.htype; hname = h.hname; hbody = ss h.hbody; hloc = al h.hloc }) b, ss c, ss d)
  | Assert (a, b) -> Assert (expr a, o expr b) | Import a -> Import (m alias a) | ImportFrom (a, b, c) -> ImportFrom (a, m alias b, c)
  | Global a -> Global a | Nonlocal a -> Nonlocal a | Expr a -> Expr (expr a) | Pass -> Pass | Break -> Break | Continue -> Continue
  | Match (a, b) -> Match (expr a, m (fun (c : G.case) : A.match_case -> { pattern = pattern c.pattern; guard = o expr c.guard; mbody = ss c.mbody }) b)
let failed (errors : G.syntax_error list) =
  let e = List.hd errors in
  raise (Syntax.Diag.Error (al e.loc, match e.found with
      | "" -> e.message (* of an action's fail *) | "INDENT" -> "unexpected indent" | "end of input" -> "unexpected end of file"
      | _ -> "invalid syntax (or syntax outside the subset)"))
let tokens a = List.map token (Array.to_list a)
let rec new_expr src start stop line bol = 
  let ts = L.tokenize_expr ~parse_expr:new_expr src ~start ~stop ~line ~bol in
  try expr (G.parse_expr_input_tokens ~max_errors:1 ~max_depth:100_000 (tokens ts)) with G.Parse_error e -> failed e.errors
let new_module src : A.module_ =
  let ts = L.tokenize ~parse_expr:new_expr src in
  try { body = m stmt (G.parse_file_input_tokens ~max_errors:1 ~max_depth:100_000 (tokens ts)) } with G.Parse_error e -> failed e.errors
let attempt f src = match f src with x -> Ok x | exception Syntax.Diag.Error (l, s) -> Error (l, s)
let show = function Ok _ -> "a tree" | Error ((l : A.loc), s) -> Printf.sprintf "%d:%d-%d:%d %s" l.line l.col l.end_line l.end_col s
let () =
  let files = In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n' |> List.filter (( <> ) "") in
  let srcs = m (fun f -> (f, Syntax.Parse.read_file f)) files in
  let ok = ref 0 and rej = ref 0 and bad = ref 0 in
  List.iter (fun (f, src) ->
      nheld := 0;
      let a = attempt Syntax.Parse.module_ src and b = attempt new_module src in
      if compare a b = 0 then (match a with Ok _ -> incr ok | _ -> incr rej)
      else (incr bad; if !bad <= 25 then Printf.printf "DIFFER %s\n  menhir  %s\n  polypact %s\n" f (show a) (show b))) srcs;
  Printf.printf "%d files: %d the same tree, %d the same error, %d differ\n%!" (List.length files) !ok !rej !bad;
  if Array.length Sys.argv > 2 then begin
    let toks = List.filter_map (fun (_, s) -> match L.tokenize ~parse_expr:Syntax.Parse.expr_of_string s with t -> Some t | exception _ -> None) srcs in
    Printf.printf "%d tokens\n" (List.fold_left (fun n a -> n + Array.length a) 0 toks);
    let theirs = m tokens toks in
    let parse t = G.parse_file_input_tokens ~max_errors:1 ~max_depth:100_000 t in
    let over f xs () = List.iter (fun x -> try ignore (Sys.opaque_identity (f x)) with _ -> ()) xs in
    (* in turn, so that a busy machine is so for each: the least time of each counts *)
    let runs = [ ("menhir", over (Syntax.Parse.run P.file_input) toks); ("polypact, from its tokens", over parse theirs);
                 ("our tokens as polypact's", over tokens toks); ("polypact, and its tree as Ast", over (fun t -> m stmt (parse t)) theirs) ] in
    let best = Array.make (List.length runs) infinity in
    for _ = 1 to 8 do
      List.iteri (fun i (_, f) -> Gc.full_major (); let t = Unix.gettimeofday () in f (); best.(i) <- min best.(i) (Unix.gettimeofday () -. t)) runs
    done;
    List.iteri (fun i (name, _) -> Printf.printf "%-30s %.3f s\n%!" name best.(i)) runs
  end;
  if !bad > 0 then exit 1
