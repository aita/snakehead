(* SPDX-License-Identifier: MIT *)
(* Entry points: tokens from the hand-written lexer through the parser that polypact makes
   (pygram.ml, of compiler/polypact/python.polypact), which builds the tree of Ast. *)

(* How deep a tree may be: what the stack holds *)
let max_depth = 100_000

(* Its first error in our words: an action's own, or of the token it cannot take *)
let run entry (toks : Pygram.token list) =
  try entry toks
  with Pygram.Parse_error { errors = e :: _; _ } ->
    let l = { Ast.line = e.loc.start.line; col = e.loc.start.col; end_line = e.loc.end_.line; end_col = e.loc.end_.col } in
    raise (Diag.Error (l, match e.found with
        | "" -> e.message
        | "INDENT" -> "unexpected indent"
        | "end of input" -> "unexpected end of file"
        | _ -> "invalid syntax (or syntax outside the subset)"))

let file_input = Pygram.parse_file_input_tokens ~max_errors:1 ~max_depth ?reports:None
let expr_input = Pygram.parse_expr_input_tokens ~max_errors:1 ~max_depth ?reports:None

(* src.[start, stop) parsed as an expression (an f-string's replacement field, a string
   annotation); line and bol locate start, so the locations are the source's. *)
let rec expr_of_string src start stop line bol =
  run expr_input (Lexer.tokenize_expr ~parse_expr:expr_of_string src ~start ~stop ~line ~bol)

(* The tree of a module and its comments. Those of the text read last are kept: what reads the comments comes right after the parse
   (Options.note, Ignores.note) *)
let last : (string * (Ast.module_ * Lexer.comment list)) option ref = ref None
let module_and_comments (src : string) : Ast.module_ * Lexer.comment list =
  match !last with
  | Some (s, read) when s == src -> read
  | _ ->
    let toks, comments = Lexer.tokenize_with_trivia ~parse_expr:expr_of_string src in
    let read = ({ Ast.body = run file_input toks }, comments) in
    last := Some (src, read);
    read

let module_ (src : string) : Ast.module_ = fst (module_and_comments src)

(* What [f] makes of a text and of nothing else, made once: a program with dynamic code is loaded many times *)
let once f =
  let made = Hashtbl.create 8 in
  fun (src : string) ->
    let key = Digest.string src in
    match Hashtbl.find_opt made key with
    | Some x -> x
    | None -> let x = f src in Hashtbl.replace made key x; x
let module_once : string -> Ast.module_ = once module_

(* The tree with the tokens and the comments it was parsed from: what snakehead fmt needs to keep
   the comments, the parentheses and the literals as written. *)
let module_with_trivia (src : string) : Ast.module_ * Lexer.tok array * Lexer.comment list =
  let toks, comments = Lexer.tokenize_with_trivia ~parse_expr:expr_of_string src in
  ({ body = run file_input toks }, Lexer.named toks, comments)

(* The tokens of src.[start, stop) read as an expression (an f-string's replacement field). *)
let expr_tokens src start stop line bol =
  Lexer.named (Lexer.tokenize_expr ~parse_expr:expr_of_string src ~start ~stop ~line ~bol)

let read_file = Seen.read_file
