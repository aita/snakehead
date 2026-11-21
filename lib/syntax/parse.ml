(* Entry points: tokens from the hand-written lexer fed to the Menhir parser. *)

let position (p : Lexer.pos) =
  { Lexing.pos_fname = ""; pos_lnum = p.pline; pos_bol = 0; pos_cnum = p.pcol }

let run entry (toks : Lexer.tok array) =
  let lexbuf = Lexing.from_string "" in
  let k = ref 0 in
  let next _ =
    let t = toks.(min !k (Array.length toks - 1)) in
    incr k;
    lexbuf.Lexing.lex_start_p <- position t.Lexer.s;
    lexbuf.Lexing.lex_curr_p <- position t.Lexer.e;
    t.Lexer.t
  in
  try entry next lexbuf
  with Parser.Error ->
    let t = toks.(max 0 (min (!k - 1) (Array.length toks - 1))) in
    let l = Lexer.loc_of t.Lexer.s t.Lexer.e in
    let what =
      match t.Lexer.t with
      | Parser.INDENT -> "unexpected indent"
      | Parser.EOF -> "unexpected end of file"
      | _ -> "invalid syntax (or syntax outside the subset)"
    in
    raise (Diag.Error (l, what))

let () =
  Lexer.fstring_hook :=
    fun src start stop line bol ->
      run Parser.expr_input (Lexer.tokenize_expr src ~start ~stop ~line ~bol)

let module_ (src : string) : Ast.module_ = run Parser.file_input (Lexer.tokenize src)

let read_file path =
  let ic = open_in_bin path in
  let n = in_channel_length ic in
  let s = really_input_string ic n in
  close_in ic;
  s
