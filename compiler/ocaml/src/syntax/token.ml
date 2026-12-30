(* SPDX-License-Identifier: MIT *)
(* The tokens by name, for the lexer that makes them and the formatter that reads them. The parser's own (Pygram.token) are
   numbers with a value: those of compiler/polypact/python.polypact, in which the lexer hands them over. *)

module G = Pygram

type t =
  | NAME of string
  | NUMBER of Ast.constant
  | STRING of Ast.constant
  | FSTRING of Ast.expr list
  | AUGASSIGN of Ast.binop
  | NEWLINE | INDENT | DEDENT | EOF | FALSE | NONE | TRUE | AND | AS | ASSERT | ASYNC | AWAIT | BREAK | CLASS
  | CONTINUE | DEF | DEL | ELIF | ELSE | EXCEPT | FINALLY | FOR | FROM | GLOBAL | IF | IMPORT | IN | IS | LAMBDA
  | NONLOCAL | NOT | OR | PASS | RAISE | RETURN | TRY | WHILE | WITH | YIELD | MATCH | CASE | TYPE | LPAR | RPAR
  | LSQB | RSQB | LBRACE | RBRACE | COMMA | COLON | SEMI | DOT | EQUAL | ARROW | ELLIPSIS | AT | COLONEQUAL | PLUS
  | MINUS | STAR | SLASH | DSLASH | PERCENT | DSTAR | TILDE | AMPER | VBAR | CIRCUMFLEX | LSHIFT | RSHIFT | LESS
  | GREATER | LESSEQ | GREATEREQ | EQEQ | NOTEQ

(* The tokens without a value of their own *)
let plain =
  [ NEWLINE; INDENT; DEDENT; EOF; FALSE; NONE; TRUE; AND; AS; ASSERT; ASYNC; AWAIT; BREAK; CLASS; CONTINUE; DEF; DEL;
    ELIF; ELSE; EXCEPT; FINALLY; FOR; FROM; GLOBAL; IF; IMPORT; IN; IS; LAMBDA; NONLOCAL; NOT; OR; PASS; RAISE;
    RETURN; TRY; WHILE; WITH; YIELD; MATCH; CASE; TYPE; LPAR; RPAR; LSQB; RSQB; LBRACE; RBRACE; COMMA; COLON; SEMI;
    DOT; EQUAL; ARROW; ELLIPSIS; AT; COLONEQUAL; PLUS; MINUS; STAR; SLASH; DSLASH; PERCENT; DSTAR; TILDE; AMPER;
    VBAR; CIRCUMFLEX; LSHIFT; RSHIFT; LESS; GREATER; LESSEQ; GREATEREQ; EQEQ; NOTEQ ]

let number = function
  | NAME _ -> G.tok_name
  | NUMBER _ -> G.tok_number
  | STRING _ -> G.tok_string
  | FSTRING _ -> G.tok_fstring
  | AUGASSIGN _ -> G.tok_augassign
  | NEWLINE -> G.tok_newline | INDENT -> G.tok_indent | DEDENT -> G.tok_dedent | EOF -> G.tok_eof
  | FALSE -> G.tok_false | NONE -> G.tok_none | TRUE -> G.tok_true | AND -> G.tok_and | AS -> G.tok_as
  | ASSERT -> G.tok_assert | ASYNC -> G.tok_async | AWAIT -> G.tok_await | BREAK -> G.tok_break
  | CLASS -> G.tok_class | CONTINUE -> G.tok_continue | DEF -> G.tok_def | DEL -> G.tok_del | ELIF -> G.tok_elif
  | ELSE -> G.tok_else | EXCEPT -> G.tok_except | FINALLY -> G.tok_finally | FOR -> G.tok_for | FROM -> G.tok_from
  | GLOBAL -> G.tok_global | IF -> G.tok_if | IMPORT -> G.tok_import | IN -> G.tok_in | IS -> G.tok_is
  | LAMBDA -> G.tok_lambda | NONLOCAL -> G.tok_nonlocal | NOT -> G.tok_not | OR -> G.tok_or | PASS -> G.tok_pass
  | RAISE -> G.tok_raise | RETURN -> G.tok_return | TRY -> G.tok_try | WHILE -> G.tok_while | WITH -> G.tok_with
  | YIELD -> G.tok_yield | MATCH -> G.tok_match | CASE -> G.tok_case | TYPE -> G.tok_type | LPAR -> G.tok_lpar
  | RPAR -> G.tok_rpar | LSQB -> G.tok_lsqb | RSQB -> G.tok_rsqb | LBRACE -> G.tok_lbrace | RBRACE -> G.tok_rbrace
  | COMMA -> G.tok_comma | COLON -> G.tok_colon | SEMI -> G.tok_semi | DOT -> G.tok_dot | EQUAL -> G.tok_equal
  | ARROW -> G.tok_arrow | ELLIPSIS -> G.tok_ellipsis | AT -> G.tok_at | COLONEQUAL -> G.tok_colonequal
  | PLUS -> G.tok_plus | MINUS -> G.tok_minus | STAR -> G.tok_star | SLASH -> G.tok_slash | DSLASH -> G.tok_dslash
  | PERCENT -> G.tok_percent | DSTAR -> G.tok_dstar | TILDE -> G.tok_tilde | AMPER -> G.tok_amper
  | VBAR -> G.tok_vbar | CIRCUMFLEX -> G.tok_circumflex | LSHIFT -> G.tok_lshift | RSHIFT -> G.tok_rshift
  | LESS -> G.tok_less | GREATER -> G.tok_greater | LESSEQ -> G.tok_lesseq | GREATEREQ -> G.tok_greatereq
  | EQEQ -> G.tok_eqeq | NOTEQ -> G.tok_noteq

(* `type X = T` is held as `X: TypeAlias = T`: that annotation *)
let type_alias = Ast.mk (Ast.Name "TypeAlias") Ast.type_statement

(* The parser's token *)
let make t (loc : G.loc) : G.token =
  match t with
  | NAME n -> G.make_token G.tok_name n loc ""
  | NUMBER c -> G.make_token G.tok_number c loc ""
  | STRING c -> G.make_token G.tok_string (Ast.mk (Ast.Constant c) Ast.no_loc) loc ""
  | FSTRING parts -> G.make_token G.tok_fstring parts loc ""
  | AUGASSIGN op -> G.make_token G.tok_augassign op loc ""
  | TYPE -> G.make_token G.tok_type type_alias loc ""
  | t -> G.make_token (number t) () loc ""

let by_number =
  let a = Array.make (1 + List.fold_left (fun n t -> max n (number t)) 0 plain) EOF in
  List.iter (fun t -> a.(number t) <- t) plain;
  a

(* ... and back: a token's value is of the type its number says, as [make] gave it *)
let of_parser (t : G.token) =
  if t.kind = G.tok_name then NAME (Obj.obj t.value)
  else if t.kind = G.tok_number then NUMBER (Obj.obj t.value)
  else if t.kind = G.tok_string then
    (match (Obj.obj t.value : Ast.expr).desc with Ast.Constant c -> STRING c | _ -> assert false)
  else if t.kind = G.tok_fstring then FSTRING (Obj.obj t.value)
  else if t.kind = G.tok_augassign then AUGASSIGN (Obj.obj t.value)
  else by_number.(t.kind)
