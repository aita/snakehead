(* SPDX-License-Identifier: MIT *)
(* Prints the tokens the lexer finds in programs, for tests/lexer_test.py: the port of the lexer
   (compiler/python/print_tokens.py) must print the same.

       tokens LIST       LIST: lines of `SOURCE OUTPUT`

   A line for each token: its name, its place, its value; an f-string's parts, and the tokens of each
   field, between brackets; the comments; or the error. An f-string's field is not parsed: its tokens
   are kept, and stand in the tree the lexer makes as a name that is their number. *)

open Syntax

let fields : (int, Lexer.tok array) Hashtbl.t = Hashtbl.create 64

let rec field src start stop line bol =
  let toks = Lexer.tokenize_expr ~parse_expr:field src ~start ~stop ~line ~bol in
  let n = Hashtbl.length fields in
  Hashtbl.replace fields n (Lexer.named toks);
  Ast.mk (Ast.Name (string_of_int n)) Ast.no_loc

let binop : Ast.binop -> string = function
  | Add -> "Add" | Sub -> "Sub" | Mult -> "Mult" | MatMult -> "MatMult" | Div -> "Div" | Mod -> "Mod" | Pow -> "Pow"
  | LShift -> "LShift" | RShift -> "RShift" | BitOr -> "BitOr" | BitXor -> "BitXor" | BitAnd -> "BitAnd" | FloorDiv -> "FloorDiv"

let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))

(* the token's name, what it is, its text *)
let shown : Token.t -> string * string * string = function
  | NAME s -> ("NAME", "", s)
  | NUMBER (Int s) -> ("NUMBER", "int", s)
  | NUMBER (Float (f, s)) -> ("NUMBER", "float", Printf.sprintf "%s %.17e" s f)
  | NUMBER (Imag f) -> ("NUMBER", "imag", Printf.sprintf "%.17e" f)
  | STRING (Str s) -> ("STRING", "str", hex s)
  | STRING (Bytes s) -> ("STRING", "bytes", hex s)
  | AUGASSIGN o -> ("AUGASSIGN", binop o, "")
  | NUMBER _ | STRING _ | FSTRING _ -> assert false
  | NEWLINE -> ("NEWLINE", "", "") | INDENT -> ("INDENT", "", "") | DEDENT -> ("DEDENT", "", "") | EOF -> ("EOF", "", "")
  | FALSE -> ("FALSE", "", "") | NONE -> ("NONE", "", "") | TRUE -> ("TRUE", "", "") | AND -> ("AND", "", "") | AS -> ("AS", "", "")
  | ASSERT -> ("ASSERT", "", "") | ASYNC -> ("ASYNC", "", "") | AWAIT -> ("AWAIT", "", "") | BREAK -> ("BREAK", "", "")
  | CLASS -> ("CLASS", "", "") | CONTINUE -> ("CONTINUE", "", "") | DEF -> ("DEF", "", "") | DEL -> ("DEL", "", "")
  | ELIF -> ("ELIF", "", "") | ELSE -> ("ELSE", "", "") | EXCEPT -> ("EXCEPT", "", "") | FINALLY -> ("FINALLY", "", "")
  | FOR -> ("FOR", "", "") | FROM -> ("FROM", "", "") | GLOBAL -> ("GLOBAL", "", "") | IF -> ("IF", "", "") | IMPORT -> ("IMPORT", "", "")
  | IN -> ("IN", "", "") | IS -> ("IS", "", "") | LAMBDA -> ("LAMBDA", "", "") | NONLOCAL -> ("NONLOCAL", "", "") | NOT -> ("NOT", "", "")
  | OR -> ("OR", "", "") | PASS -> ("PASS", "", "") | RAISE -> ("RAISE", "", "") | RETURN -> ("RETURN", "", "") | TRY -> ("TRY", "", "")
  | WHILE -> ("WHILE", "", "") | WITH -> ("WITH", "", "") | YIELD -> ("YIELD", "", "") | MATCH -> ("MATCH", "", "") | CASE -> ("CASE", "", "") | TYPE -> ("TYPE", "", "")
  | LPAR -> ("LPAR", "", "") | RPAR -> ("RPAR", "", "") | LSQB -> ("LSQB", "", "") | RSQB -> ("RSQB", "", "") | LBRACE -> ("LBRACE", "", "")
  | RBRACE -> ("RBRACE", "", "") | COMMA -> ("COMMA", "", "") | COLON -> ("COLON", "", "") | SEMI -> ("SEMI", "", "") | DOT -> ("DOT", "", "")
  | EQUAL -> ("EQUAL", "", "") | ARROW -> ("ARROW", "", "") | ELLIPSIS -> ("ELLIPSIS", "", "") | AT -> ("AT", "", "")
  | COLONEQUAL -> ("COLONEQUAL", "", "") | PLUS -> ("PLUS", "", "") | MINUS -> ("MINUS", "", "") | STAR -> ("STAR", "", "")
  | SLASH -> ("SLASH", "", "") | DSLASH -> ("DSLASH", "", "") | PERCENT -> ("PERCENT", "", "") | DSTAR -> ("DSTAR", "", "")
  | TILDE -> ("TILDE", "", "") | AMPER -> ("AMPER", "", "") | VBAR -> ("VBAR", "", "") | CIRCUMFLEX -> ("CIRCUMFLEX", "", "")
  | LSHIFT -> ("LSHIFT", "", "") | RSHIFT -> ("RSHIFT", "", "") | LESS -> ("LESS", "", "") | GREATER -> ("GREATER", "", "")
  | LESSEQ -> ("LESSEQ", "", "") | GREATEREQ -> ("GREATEREQ", "", "") | EQEQ -> ("EQEQ", "", "") | NOTEQ -> ("NOTEQ", "", "")

let place (l : Ast.loc) = Printf.sprintf "%d:%d-%d:%d" l.line l.col l.end_line l.end_col

let rec show b (toks : Lexer.tok array) =
  Array.iter (fun (t : Lexer.tok) ->
      let at = place (Lexer.loc_of t.s t.e) in
      match t.t with
      | Token.FSTRING ps -> Printf.bprintf b "FSTRING %s [\n" at; List.iter (part b) ps; Buffer.add_string b "]\n"
      | t -> let name, what, text = shown t in Printf.bprintf b "%s %s %s %s\n" name at what text) toks

and part b (e : Ast.expr) = match e.desc with
  | Constant (Str s) -> Printf.bprintf b "text %s\n" (hex s)
  | FormattedValue ({ desc = Name n; _ }, conversion, spec) ->
    Printf.bprintf b "field %d (\n" conversion;
    show b (Hashtbl.find fields (int_of_string n));
    (match spec with
     | Some { desc = JoinedStr ps; _ } -> Buffer.add_string b "spec\n"; List.iter (part b) ps
     | _ -> ());
    Buffer.add_string b ")\n"
  | _ -> assert false

let () =
  let files = ref 0 and count = ref 0 and seconds = ref 0. in
  In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n'
  |> List.iter (fun job -> match String.split_on_char ' ' job with
      | [ path; out ] ->
        let src = In_channel.with_open_bin path In_channel.input_all in
        let b = Buffer.create 65536 in
        Hashtbl.reset fields;
        let start = Unix.gettimeofday () in
        (match Lexer.tokenize_with_trivia ~parse_expr:field src with
         | toks, comments ->
           seconds := !seconds +. Unix.gettimeofday () -. start;
           count := !count + List.length toks;
           show b (Lexer.named toks);
           List.iter (fun (c : Lexer.comment) -> Printf.bprintf b "comment %s %s\n" (place (Lexer.loc_of c.cs c.ce)) (hex c.ctext)) comments
         | exception Diag.Error (l, msg) -> Printf.bprintf b "error %s %s\n" (place l) msg);
        Out_channel.with_open_bin out (fun oc -> Buffer.output_buffer oc b);
        incr files
      | _ -> ());
  Printf.printf "%d files, %d tokens in %.3f s\n" !files !count !seconds
