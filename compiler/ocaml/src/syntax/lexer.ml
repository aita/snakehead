(* SPDX-License-Identifier: MIT *)
(* The hand-written lexer: indentation (INDENT, DEDENT, NEWLINE), implicit line
   joining inside brackets, numbers, strings with their escapes, and f-strings,
   whose replacement fields are parsed as expressions by the [parse_expr] Parse gives
   (Parse.expr_of_string) on the same source text, so their locations are right. Its tokens are
   the parser's own (Pygram.token), made by Token.make; the formatter reads them by name ([tok]). *)

open Token
module G = Pygram

type pos = { pline : int; pcol : int }

(* A token as the formatter reads it *)
type tok = { t : Token.t; s : pos; e : pos }

(* A comment, kept as trivia for the formatter (snakehead fmt): the parser never sees it. [ctext]
   is the comment from its # to the end of the line. *)
type comment = { cs : pos; ce : pos; ctext : string }

type st = {
  src : string;
  stop : int;
  expr_mode : bool;
  parse_expr : string -> int -> int -> int -> int -> Ast.expr;
      (** parses src.[start, stop) as an expression (an f-string's field); line and bol locate start *)
  mutable i : int;
  mutable line : int;
  mutable bol : int;
  mutable depth : int;
  mutable indents : (int * int) list;  (** columns: a tab to a multiple of 8, a tab as one *)
  mutable at_bol : bool;
  mutable toks : G.token list;  (** the last first *)
  mutable last_end : G.pos;
  mutable line_has_tokens : bool;
  mutable comments : comment list;  (** the comments seen, last first *)
}

let pos st : G.pos = { offset = 0; line = st.line; col = st.i - st.bol }

let loc_of a b = { Ast.line = a.pline; col = a.pcol; end_line = b.pline; end_col = b.pcol }
let seen (p : G.pos) = { pline = p.line; pcol = p.col }

(* The tokens as the formatter reads them *)
let named toks =
  Array.of_list (List.map (fun (t : G.token) -> { t = Token.of_parser t; s = seen t.loc.start; e = seen t.loc.end_ }) toks)

let err st (start : G.pos) msg = raise (Diag.Error (loc_of (seen start) (seen (pos st)), msg))

let peek st k = if st.i + k < st.stop then st.src.[st.i + k] else '\000'

let emit st t s =
  let e = pos st in
  st.toks <- Token.make t { G.start = s; end_ = e } :: st.toks;
  st.last_end <- e;
  st.line_has_tokens <- true

let emit_synthetic st t = st.toks <- Token.make t { G.start = st.last_end; end_ = st.last_end } :: st.toks

(* A word: a keyword, or a name *)
let word_token = function
  | "False" -> FALSE | "None" -> NONE | "True" -> TRUE | "and" -> AND | "as" -> AS | "assert" -> ASSERT
  | "async" -> ASYNC | "await" -> AWAIT | "break" -> BREAK | "class" -> CLASS | "continue" -> CONTINUE
  | "def" -> DEF | "del" -> DEL | "elif" -> ELIF | "else" -> ELSE | "except" -> EXCEPT | "finally" -> FINALLY
  | "for" -> FOR | "from" -> FROM | "global" -> GLOBAL | "if" -> IF | "import" -> IMPORT | "in" -> IN
  | "is" -> IS | "lambda" -> LAMBDA | "nonlocal" -> NONLOCAL | "not" -> NOT | "or" -> OR | "pass" -> PASS
  | "raise" -> RAISE | "return" -> RETURN | "try" -> TRY | "while" -> WHILE | "with" -> WITH
  | "yield" -> YIELD
  | word -> NAME word

let is_keyword word = match word_token word with NAME _ -> false | _ -> true

let is_ident_start c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_' || Char.code c >= 0x80
let is_ident_char c = is_ident_start c || (c >= '0' && c <= '9')
let is_digit c = c >= '0' && c <= '9'

(* -- numbers ---------------------------------------------------------------------- *)

(* A non-negative integer in base [base] (digits as a string) as decimal digits. *)
let to_decimal base digits =
  let acc = ref [ 0 ] in   (* little-endian base-10 digits *)
  String.iter
    (fun c ->
      let d =
        match c with
        | '0' .. '9' -> Char.code c - 48
        | 'a' .. 'f' -> Char.code c - 87
        | 'A' .. 'F' -> Char.code c - 55
        | _ -> 0
      in
      let carry = ref d in
      acc :=
        List.map
          (fun x ->
            let v = (x * base) + !carry in
            carry := v / 10;
            v mod 10)
          !acc;
      while !carry > 0 do
        acc := !acc @ [ !carry mod 10 ];
        carry := !carry / 10
      done)
    digits;
  let s = String.concat "" (List.rev_map string_of_int !acc) in
  let n = String.length s in
  let k = ref 0 in
  while !k < n - 1 && s.[!k] = '0' do incr k done;
  String.sub s !k (n - !k)

let strip_underscores s = String.concat "" (String.split_on_char '_' s)

(* A number literal followed at once by a letter, a digit or `_` (`1if x else y`, `0x1for`):
   CPython 3.14 warns "invalid decimal literal" (a SyntaxWarning) before the keywords that may
   follow a number in valid code and rejects the rest; Snakehead always rejects it
   (SPEC.md 7.1). [kind]: decimal, hexadecimal, octal, binary or imaginary. *)
let end_of_number st start kind =
  let c = peek st 0 in
  if Char.code c < 0x80 && is_ident_char c then
    err st start (Printf.sprintf "invalid %s literal (a SyntaxWarning in CPython before a keyword): put a space after the number" kind)

(* The digits of a part of a number, as written: an underscore only between two digits
   ([prefixed]: or right after a 0x, 0o or 0b), each digit one of the base's. *)
let check_digits ?(prefixed = false) ?(base = 10) st start kind part =
  let n = String.length part in
  String.iteri (fun i c ->
      if c = '_' then begin
        if (i = 0 && not prefixed) || i = n - 1 || part.[i + 1] = '_' then err st start (Printf.sprintf "invalid %s literal" kind)
      end
      else if base < 10 && Char.code c - 48 >= base then err st start (Printf.sprintf "invalid digit '%c' in %s literal" c kind)) part

let read_number st =
  let start = pos st in
  let i0 = st.i in
  let c1 = peek st 1 in
  if peek st 0 = '0' && (c1 = 'x' || c1 = 'X' || c1 = 'o' || c1 = 'O' || c1 = 'b' || c1 = 'B') then begin
    let base = match c1 with 'x' | 'X' -> 16 | 'o' | 'O' -> 8 | _ -> 2 in
    st.i <- st.i + 2;
    let d0 = st.i in
    while
      let c = peek st 0 in
      c = '_' || is_digit c || (base = 16 && ((c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')))
    do st.i <- st.i + 1 done;
    let digits = strip_underscores (String.sub st.src d0 (st.i - d0)) in
    let kind = match base with 16 -> "hexadecimal" | 8 -> "octal" | _ -> "binary" in
    if digits = "" then err st start (Printf.sprintf "invalid %s literal" kind);
    check_digits ~prefixed:true ~base st start kind (String.sub st.src d0 (st.i - d0));
    end_of_number st start kind;
    emit st (NUMBER (Ast.Int (to_decimal base digits))) start
  end else begin
    let is_float = ref false in
    let digits () =
      let d0 = st.i in
      while is_digit (peek st 0) || peek st 0 = '_' do st.i <- st.i + 1 done;
      check_digits st start "decimal" (String.sub st.src d0 (st.i - d0)) in
    digits ();
    if peek st 0 = '.' then begin
      is_float := true;
      st.i <- st.i + 1;
      digits ()
    end;
    (match peek st 0 with
     | ('e' | 'E') when is_digit (peek st 1) || ((peek st 1 = '+' || peek st 1 = '-') && is_digit (peek st 2)) ->
       is_float := true;
       st.i <- st.i + (if is_digit (peek st 1) then 1 else 2);
       digits ()
     | _ -> ());
    let text = strip_underscores (String.sub st.src i0 (st.i - i0)) in
    if peek st 0 = 'j' || peek st 0 = 'J' then begin
      st.i <- st.i + 1;
      end_of_number st start "imaginary";
      emit st (NUMBER (Ast.Imag (float_of_string text))) start
    end else if (end_of_number st start "decimal"; !is_float) then emit st (NUMBER (Ast.Float (float_of_string text, text))) start
    else begin
      let n = String.length text in
      if n > 1 && text.[0] = '0' && String.exists (fun c -> c <> '0') text then
        err st start "leading zeros in decimal integer literals are not permitted; use an 0o prefix for octal integers";
      let k = ref 0 in
      while !k < n - 1 && text.[!k] = '0' do incr k done;
      emit st (NUMBER (Ast.Int (String.sub text !k (n - !k)))) start
    end
  end

(* -- strings ---------------------------------------------------------------------- *)

let add_utf8 buf cp =
  let add i = Buffer.add_char buf (Char.chr i) in
  if cp < 0x80 then add cp
  else if cp < 0x800 then (add (0xC0 lor (cp lsr 6)); add (0x80 lor (cp land 0x3F)))
  else if cp < 0x10000 then (
    add (0xE0 lor (cp lsr 12));
    add (0x80 lor ((cp lsr 6) land 0x3F));
    add (0x80 lor (cp land 0x3F)))
  else (
    add (0xF0 lor (cp lsr 18));
    add (0x80 lor ((cp lsr 12) land 0x3F));
    add (0x80 lor ((cp lsr 6) land 0x3F));
    add (0x80 lor (cp land 0x3F)))

let newline_at st =
  match peek st 0 with
  | '\n' -> Some 1
  | '\r' -> Some (if peek st 1 = '\n' then 2 else 1)
  | _ -> None

let consume_newline st n =
  st.i <- st.i + n;
  st.line <- st.line + 1;
  st.bol <- st.i

type quote = { q : char; triple : bool }

let at_close st qt =
  peek st 0 = qt.q && ((not qt.triple) || (peek st 1 = qt.q && peek st 2 = qt.q))

(* An escape CPython 3.14 warns of (SyntaxWarning: "invalid escape sequence", or "invalid octal
   escape sequence" above \377), which Snakehead always rejects (SPEC.md 7.1):
   CPython's own words, with the error in place of the warning's "will not work in the future".
   [text]: what follows the backslash. *)
let invalid_escape st start ~octal text =
  err st start (Printf.sprintf
                  "\"\\%s\" is an invalid %sescape sequence (a SyntaxWarning in CPython): did you mean \"\\\\%s\"? A raw string is also an option"
                  text (if octal then "octal " else "") text)

(* One character (or escape) of a string body into buf. *)
let string_char st start buf qt ~raw ~bytes =
  match newline_at st with
  | Some n ->
    if not qt.triple then err st start "unterminated string literal";
    Buffer.add_char buf '\n';
    consume_newline st n
  | None ->
    let c = peek st 0 in
    let ascii_only c = if bytes && Char.code c >= 0x80 then err st start "bytes can only contain ASCII literal characters" in
    ascii_only c;
    if c = '\\' && raw then begin
      Buffer.add_char buf '\\';
      st.i <- st.i + 1;
      match newline_at st with
      | Some n -> Buffer.add_char buf '\n'; consume_newline st n
      | None ->
        ascii_only (peek st 0);
        if st.i < st.stop then (Buffer.add_char buf (peek st 0); st.i <- st.i + 1)
    end else if c = '\\' then begin
      st.i <- st.i + 1;
      let code cp = if bytes then Buffer.add_char buf (Char.chr (cp land 0xFF)) else add_utf8 buf cp in
      let hex n =
        let s = String.sub st.src st.i (min n (st.stop - st.i)) in
        if String.length s < n || not (String.for_all (fun c -> is_digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) s)
        then err st start "invalid escape in string literal";
        st.i <- st.i + n;
        int_of_string ("0x" ^ s)
      in
      match newline_at st with
      | Some n -> consume_newline st n
      | None ->
        let e = peek st 0 in
        st.i <- st.i + 1;
        (match e with
         | '\\' -> Buffer.add_char buf '\\'
         | '\'' -> Buffer.add_char buf '\''
         | '"' -> Buffer.add_char buf '"'
         | 'a' -> Buffer.add_char buf '\007'
         | 'b' -> Buffer.add_char buf '\b'
         | 'f' -> Buffer.add_char buf '\012'
         | 'n' -> Buffer.add_char buf '\n'
         | 'r' -> Buffer.add_char buf '\r'
         | 't' -> Buffer.add_char buf '\t'
         | 'v' -> Buffer.add_char buf '\011'
         | 'x' -> code (hex 2)
         | 'u' when not bytes -> add_utf8 buf (hex 4)
         | 'U' when not bytes ->
           let cp = hex 8 in
           if cp > 0x10FFFF then
             err st start (Printf.sprintf "\\U%08x is not a Unicode character (the last is \\U0010ffff)" cp);
           add_utf8 buf cp
         | 'N' when not bytes -> err st start "\\N{...} escapes are not supported"
         | '0' .. '7' ->
           let first = st.i - 1 in
           let v = ref (Char.code e - 48) in
           let k = ref 1 in
           while !k < 3 && peek st 0 >= '0' && peek st 0 <= '7' do
             v := (!v * 8) + Char.code (peek st 0) - 48;
             st.i <- st.i + 1;
             incr k
           done;
           (* above \377: CPython 3.14's SyntaxWarning, always an error here (SW2) *)
           if !v > 0o377 then invalid_escape st start ~octal:true (String.sub st.src first (st.i - first));
           code !v
         | _ ->
           (* CPython 3.14's SyntaxWarning, always an error here (SW1): the character after
              the backslash, whole when it is not ASCII *)
           let first = st.i - 1 in
           let n = if Char.code e < 0x80 then 1 else if Char.code e >= 0xF0 then 4 else if Char.code e >= 0xE0 then 3 else 2 in
           invalid_escape st start ~octal:false (String.sub st.src first (min n (st.stop - first))))
    end else begin
      Buffer.add_char buf c;
      st.i <- st.i + 1
    end

let open_quote st =
  let q = peek st 0 in
  let triple = peek st 1 = q && peek st 2 = q in
  st.i <- st.i + (if triple then 3 else 1);
  { q; triple }

let close_quote st qt = st.i <- st.i + (if qt.triple then 3 else 1)

let read_plain_string st start ~raw ~bytes =
  let qt = open_quote st in
  let buf = Buffer.create 32 in
  while not (at_close st qt) do
    if st.i >= st.stop then err st start "unterminated string literal";
    string_char st start buf qt ~raw ~bytes
  done;
  close_quote st qt;
  let v = Buffer.contents buf in
  emit st (STRING (if bytes then Ast.Bytes v else Ast.Str v)) start

(* Skip a string literal (not an f-string) inside an f-string replacement field. *)
let skip_nested_string st start =
  let qt = open_quote st in
  let buf = Buffer.create 16 in
  while not (at_close st qt) do
    if st.i >= st.stop then err st start "unterminated string literal";
    string_char st start buf qt ~raw:true ~bytes:false
  done;
  close_quote st qt

let fconst s = Ast.mk (Ast.Constant (Ast.Str s)) Ast.no_loc

(* The pieces of an f-string up to its closing quote (or, for a format spec, up
   to the '}' that ends it). *)
let rec fstring_parts st start qt ~raw ~in_spec =
  let parts = ref [] in
  let buf = Buffer.create 32 in
  let flush () =
    if Buffer.length buf > 0 then (parts := fconst (Buffer.contents buf) :: !parts; Buffer.clear buf)
  in
  let finished = ref false in
  while not !finished do
    if st.i >= st.stop then err st start "unterminated f-string";
    if in_spec && peek st 0 = '}' then finished := true
    else if in_spec && at_close st qt then err st start "f-string: expecting '}'"
    else if (not in_spec) && at_close st qt then finished := true
    else
      match peek st 0 with
      | '{' when peek st 1 = '{' && not in_spec -> Buffer.add_char buf '{'; st.i <- st.i + 2
      | '}' when peek st 1 = '}' && not in_spec -> Buffer.add_char buf '}'; st.i <- st.i + 2
      | '{' ->
        st.i <- st.i + 1;
        let shown, field = replacement_field st start qt ~raw in
        Buffer.add_string buf shown;
        flush ();
        parts := field :: !parts
      | '}' -> err st start "f-string: single '}' is not allowed"
      (* in a raw f-string a backslash does not escape a brace: rf"\{x}" is a backslash, then a field *)
      | '\\' when raw && (peek st 1 = '{' || peek st 1 = '}') -> Buffer.add_char buf '\\'; st.i <- st.i + 1
      | _ -> string_char st start buf qt ~raw ~bytes:false
  done;
  flush ();
  List.rev !parts

(* A replacement field, and the text `=` shows before it (f"{x=}": "x=", then repr(x)) *)
and replacement_field st start qt ~raw =
  let e_start = st.i and e_line = st.line and e_bol = st.bol in
  let depth = ref 0 in
  let stop = ref false in
  let debug = ref None in   (* where the expression before `=` ends *)
  while not !stop do
    if st.i >= st.stop then
      err st start "f-string: expecting '}'";
    let c = peek st 0 in
    match c with
    | '(' | '[' | '{' -> incr depth; st.i <- st.i + 1
    | ')' | ']' -> decr depth; st.i <- st.i + 1
    | '}' -> if !depth = 0 then stop := true else (decr depth; st.i <- st.i + 1)
    | '\'' | '"' ->
      (* the prefix before the quote: a nested f-string's own fields may hold any quote (PEP 701) *)
      let rec from i = if i > e_start && is_ident_char st.src.[i - 1] then from (i - 1) else i in
      let i0 = from st.i in
      (match String.lowercase_ascii (String.sub st.src i0 (st.i - i0)) with
       | ("f" | "rf" | "fr") as prefix ->
         (* scanned only: the field's expression is parsed below, this string with it *)
         let inner = { st with parse_expr = (fun _ _ _ _ _ -> fconst "") } in
         let q = open_quote inner in
         ignore (fstring_parts inner start q ~raw:(prefix <> "f") ~in_spec:false);
         close_quote inner q;
         st.i <- inner.i; st.line <- inner.line; st.bol <- inner.bol
       | _ -> skip_nested_string st start)
    | '!' when !depth = 0 && peek st 1 <> '=' -> stop := true
    | ':' when !depth = 0 -> stop := true
    | '=' when !depth = 0 && peek st 1 <> '=' && (st.i = e_start || not (String.contains "=!<>" st.src.[st.i - 1])) ->
      debug := Some st.i;
      st.i <- st.i + 1;
      while st.i < st.stop && (peek st 0 = ' ' || peek st 0 = '\t') do st.i <- st.i + 1 done;
      stop := true
    | '#' -> err st start "f-string: comments are not allowed in replacement fields"
    | _ -> (
      match newline_at st with
      | Some n -> consume_newline st n
      | None -> st.i <- st.i + 1)
  done;
  let shown = match !debug with Some _ -> String.sub st.src e_start (st.i - e_start) | None -> "" in
  let e_stop = Option.value !debug ~default:st.i in
  let value = st.parse_expr st.src e_start e_stop e_line e_bol in
  let conversion =
    if peek st 0 = '!' then begin
      let c = peek st 1 in
      st.i <- st.i + 2;
      match c with
      | 'r' -> 114
      | 's' -> 115
      | 'a' -> 97
      | _ -> err st start "f-string: invalid conversion character"
    end else -1
  in
  let spec =
    if peek st 0 = ':' then begin
      st.i <- st.i + 1;
      let parts = fstring_parts st start qt ~raw ~in_spec:true in
      Some (Ast.mk (Ast.JoinedStr parts) Ast.no_loc)
    end else None
  in
  if peek st 0 <> '}' then err st start "f-string: expecting '}'";
  st.i <- st.i + 1;
  let conversion = if !debug <> None && conversion = -1 && spec = None then 114 else conversion in
  (shown, Ast.mk (Ast.FormattedValue (value, conversion, spec)) Ast.no_loc)

(* The field of an f-string whose { is just before [start] in [src] (the string is [qt]'s, its body
   ends before [stop]): where its expression ends and where the field does, after its }. *)
let field_extent src ~start ~stop qt ~raw =
  let expr_stop = ref start in
  let parse_expr _ a b _ _ = if a = start then expr_stop := b; fconst "" in
  let st = { src; stop; expr_mode = false; parse_expr; i = start; line = 1; bol = 0; depth = 0; indents = [ (0, 0) ];
             at_bol = false; toks = []; last_end = { offset = 0; line = 1; col = 0 }; line_has_tokens = false; comments = [] } in
  ignore (replacement_field st (pos st) qt ~raw);
  (!expr_stop, st.i)

let read_fstring st start ~raw =
  let qt = open_quote st in
  let parts = fstring_parts st start qt ~raw ~in_spec:false in
  close_quote st qt;
  emit st (FSTRING parts) start

(* -- operators -------------------------------------------------------------------- *)

(* The operator that starts with these characters (\000: the end of what is read), the longest, and its length *)
let operator c c2 c3 =
  let assign op one = if c2 = '=' then (AUGASSIGN op, 2) else (one, 1) in
  let twice op2 two op one =
    if c2 = c then (if c3 = '=' then (AUGASSIGN op2, 3) else (two, 2)) else assign op one in
  match c with
  | '(' -> (LPAR, 1) | ')' -> (RPAR, 1) | '[' -> (LSQB, 1) | ']' -> (RSQB, 1) | '{' -> (LBRACE, 1) | '}' -> (RBRACE, 1)
  | ',' -> (COMMA, 1) | ';' -> (SEMI, 1) | '~' -> (TILDE, 1)
  | '.' -> if c2 = '.' && c3 = '.' then (ELLIPSIS, 3) else (DOT, 1)
  | ':' -> if c2 = '=' then (COLONEQUAL, 2) else (COLON, 1)
  | '=' -> if c2 = '=' then (EQEQ, 2) else (EQUAL, 1)
  | '-' when c2 = '>' -> (ARROW, 2)
  | '!' when c2 = '=' -> (NOTEQ, 2)
  | '<' when c2 = '=' -> (LESSEQ, 2)
  | '>' when c2 = '=' -> (GREATEREQ, 2)
  | '<' -> if c2 <> '<' then (LESS, 1) else if c3 = '=' then (AUGASSIGN Ast.LShift, 3) else (LSHIFT, 2)
  | '>' -> if c2 <> '>' then (GREATER, 1) else if c3 = '=' then (AUGASSIGN Ast.RShift, 3) else (RSHIFT, 2)
  | '*' -> twice Ast.Pow DSTAR Ast.Mult STAR
  | '/' -> twice Ast.FloorDiv DSLASH Ast.Div SLASH
  | '+' -> assign Ast.Add PLUS
  | '-' -> assign Ast.Sub MINUS
  | '%' -> assign Ast.Mod PERCENT
  | '&' -> assign Ast.BitAnd AMPER
  | '|' -> assign Ast.BitOr VBAR
  | '^' -> assign Ast.BitXor CIRCUMFLEX
  | '@' -> assign Ast.MatMult AT
  | _ -> (EOF, 0)

let read_operator st =
  let start = pos st in
  let t, n = operator (peek st 0) (peek st 1) (peek st 2) in
  if n = 0 then err st start (Printf.sprintf "invalid character %C" (peek st 0));
  st.i <- st.i + n;
  (match t with
   | LPAR | LSQB | LBRACE -> st.depth <- st.depth + 1
   | RPAR | RSQB | RBRACE -> st.depth <- max 0 (st.depth - 1)
   | _ -> ());
  emit st t start

(* -- the main loop ---------------------------------------------------------------- *)

let indentation st =
  (* the column with a tab to the next multiple of 8, and with a tab as one column: lines whose
     order the two disagree on mix tabs and spaces (CPython's TabError) *)
  let col = ref 0 and alt = ref 0 in
  (* the column of a backslash that joins this line to the next: the statement's indentation is
     its own, or the next line's where it stands at the start of the line (as CPython counts) *)
  let joined = ref 0 in
  let continue = ref true in
  while !continue && st.i < st.stop do
    match st.src.[st.i] with
    | ' ' -> incr col; incr alt; st.i <- st.i + 1
    | '\t' -> col := ((!col / 8) + 1) * 8; incr alt; st.i <- st.i + 1
    | '\012' -> col := 0; alt := 0; st.i <- st.i + 1
    | '\\' when newline_at { st with i = st.i + 1 } <> None ->
      if !joined = 0 then joined := !col;
      st.i <- st.i + 1;
      Option.iter (consume_newline st) (newline_at st)
    | _ -> continue := false
  done;
  if !joined > 0 then (col := !joined; alt := !joined);
  st.at_bol <- false;
  let blank = st.i >= st.stop || st.src.[st.i] = '#' || st.src.[st.i] = '\n' || st.src.[st.i] = '\r' in
  if not blank then begin
    let mixed () = err st (pos st) "inconsistent use of tabs and spaces in indentation" in
    let top, alt_top = List.hd st.indents in
    if !col > top then begin
      if !alt <= alt_top then mixed ();
      st.indents <- (!col, !alt) :: st.indents;
      emit_synthetic st INDENT
    end else begin
      while !col < fst (List.hd st.indents) do
        st.indents <- List.tl st.indents;
        emit_synthetic st DEDENT
      done;
      let top, alt_top = List.hd st.indents in
      if !col <> top then
        err st (pos st) "unindent does not match any outer indentation level";
      if !alt <> alt_top then mixed ()
    end
  end

(* A comment mypy reads (`# type: ignore`, `# type: list[int]`), which Snakehead would not: the
   program Snakehead accepts must pass mypy --strict as it is, and mypy reports an ignore that is not
   needed (warn_unused_ignores) and checks a type comment Snakehead never sees. [text] is the comment
   from its #. *)
let type_comment st start text =
  let n = String.length text in
  let rec skip_space i = if i < n && (text.[i] = ' ' || text.[i] = '\t') then skip_space (i + 1) else i in
  let rec find i =
    if i >= n then None
    else if text.[i] = '#' then
      let j = skip_space (i + 1) in
      if j + 5 <= n && String.sub text j 5 = "type:" then Some (skip_space (j + 5)) else find (i + 1)
    else find (i + 1) in
  match find 0 with
  | Some k when k + 6 <= n && String.sub text k 6 = "ignore" ->
    err st start "`# type: ignore` is not supported: Snakehead checks every line, and mypy --strict reports an ignore it does not need"
  | Some _ -> err st start "type comments are not supported: write an annotation (mypy reads `# type:` comments; Snakehead does not)"
  | None -> ()

let rec scan st =
  if st.at_bol && st.depth = 0 && not st.expr_mode then indentation st;
  if st.i >= st.stop then ()
  else begin
    let c = peek st 0 in
    (match c with
     | ' ' | '\t' | '\012' -> st.i <- st.i + 1
     | '#' ->
       let start = pos st and i0 = st.i in
       while st.i < st.stop && newline_at st = None do st.i <- st.i + 1 done;
       let text = String.sub st.src i0 (st.i - i0) in
       type_comment st start text;
       st.comments <- { cs = seen start; ce = seen (pos st); ctext = text } :: st.comments
     | '\\' when newline_at { st with i = st.i + 1 } <> None ->
       st.i <- st.i + 1;
       (match newline_at st with Some n -> consume_newline st n | None -> ())
     | '\n' | '\r' ->
       if st.depth = 0 && st.line_has_tokens && not st.expr_mode then begin
         emit_synthetic st NEWLINE;
         st.line_has_tokens <- false
       end;
       (match newline_at st with Some n -> consume_newline st n | None -> ());
       if st.depth = 0 then st.at_bol <- true
     | _ when is_digit c || (c = '.' && is_digit (peek st 1)) -> read_number st
     | '\'' | '"' -> read_plain_string st (pos st) ~raw:false ~bytes:false
     | _ when is_ident_start c ->
       let start = pos st in
       let i0 = st.i in
       while st.i < st.stop && is_ident_char (peek st 0) do st.i <- st.i + 1 done;
       let word = String.sub st.src i0 (st.i - i0) in
       if String.exists (fun c -> Char.code c >= 0x80) word then
         err st start "non-ASCII identifiers are not supported";
       let emit_word () = emit st (word_token word) start in
       let q = peek st 0 in
       if (q = '\'' || q = '"') && String.length word <= 2 then begin
         match String.lowercase_ascii word with
         | "r" -> read_plain_string st start ~raw:true ~bytes:false
         | "u" -> read_plain_string st start ~raw:false ~bytes:false
         | "b" -> read_plain_string st start ~raw:false ~bytes:true
         | "br" | "rb" -> read_plain_string st start ~raw:true ~bytes:true
         | "f" -> read_fstring st start ~raw:false
         | "fr" | "rf" -> read_fstring st start ~raw:true
         | "t" | "tr" | "rt" -> err st start "template strings are not supported"
         | _ -> emit_word ()   (* no prefix: `x if"a"else y`, `"a"in"abc"` *)
       end else emit_word ()
     | _ -> read_operator st);
    scan st
  end

let make ~parse_expr src ~start ~stop ~line ~bol ~expr_mode =
  { src; stop; expr_mode; parse_expr; i = start; line; bol; depth = (if expr_mode then 1 else 0);
    indents = [ (0, 0) ]; at_bol = not expr_mode; toks = [];
    last_end = { offset = 0; line; col = start - bol }; line_has_tokens = false; comments = [] }

(* What cannot follow `match` or `case` where it heads a statement, by the token's number *)
let not_headed =
  let a = Array.make (Array.length Token.by_number) false in
  List.iter (fun t -> a.(Token.number t) <- true)
    [ COLON; EQUAL; AUGASSIGN Ast.Add; DOT; COMMA; RPAR; RSQB; RBRACE; SEMI; NEWLINE; EOF; IF; ELSE; AND; OR; IN; IS; AS;
      COLONEQUAL; VBAR; AMPER; CIRCUMFLEX; LSHIFT; RSHIFT; SLASH; DSLASH; PERCENT; AT; LESS; GREATER; LESSEQ; GREATEREQ;
      EQEQ; NOTEQ; ARROW ];
  a

let rec finish st =
  if not st.expr_mode then begin
    if st.line_has_tokens then emit_synthetic st NEWLINE;
    List.iter (fun (n, _) -> if n > 0 then emit_synthetic st DEDENT) st.indents
  end;
  emit_synthetic st EOF;
  soft_keywords st.toks

(* `match` and `case` are keywords only where they head a match statement or a case clause
   (PEP 634's soft keywords): first in a statement, followed by something that can start an
   expression or a pattern, with a colon later on the line outside brackets and no `=` before
   it (`match = 1`, `match: int`, `match.x = lambda: 0` keep the names). *)
and soft_keywords (last_first : G.token list) : G.token list =
  let is k (t : G.token) = t.kind = k in
  (* whether a colon comes later on the line, outside brackets, with no `=` before it *)
  let rec has_colon ~case (toks : G.token list) depth =
    match toks with
    | [] -> false
    | t :: rest ->
      let k = t.kind in
      if k = G.tok_newline || k = G.tok_eof then false
      else if k = G.tok_lpar || k = G.tok_lsqb || k = G.tok_lbrace then has_colon ~case rest (depth + 1)
      else if k = G.tok_rpar || k = G.tok_rsqb || k = G.tok_rbrace then has_colon ~case rest (max 0 (depth - 1))
      (* a match statement's colon ends its line (`match[0]: int = 1` annotates an item) *)
      else if k = G.tok_colon && depth = 0 && (case || (match rest with n :: _ -> is G.tok_newline n | [] -> false)) then true
      else if (k = G.tok_equal || k = G.tok_augassign) && depth = 0 then false
      else has_colon ~case rest depth in
  let heads ~case (after : G.token list) =
    match after with [] -> false | t :: _ -> (not not_headed.(t.kind)) && has_colon ~case after 0 in
  let starts_statement (before : G.token list) =
    match before with [] -> true | t :: _ -> is G.tok_newline t || is G.tok_indent t || is G.tok_dedent t in
  let rec go (before : G.token list) (after : G.token list) =
    match before with
    | [] -> after
    | t :: before ->
      let t =
        if not (is G.tok_name t) then t
        else
          match Token.of_parser t with
          | NAME "match" when starts_statement before && heads ~case:false after -> Token.make MATCH t.loc
          | NAME "case" when starts_statement before && heads ~case:true after -> Token.make CASE t.loc
          (* `type Name =`, `type Name[T] =`: no two names stand side by side elsewhere *)
          | NAME "type" when (match after with a :: b :: _ -> is G.tok_name a && (is G.tok_equal b || is G.tok_lsqb b) | _ -> false) ->
            Token.make TYPE t.loc
          | _ -> t in
      go before (t :: after) in
  go last_first []

(* A source encoding other than UTF-8 (PEP 263) is not supported. *)
let check_coding src =
  let lines = String.split_on_char '
' src in
  let first = match lines with a :: b :: _ -> [ (1, a); (2, b) ] | [ a ] -> [ (1, a) ] | [] -> [] in
  List.iter
    (fun (n, l) ->
      let l = String.lowercase_ascii l in
      let t = String.trim l in
      if String.length t > 0 && t.[0] = '#' then
        match String.index_opt l 'c' with
        | _ ->
          let has sub =
            let k = String.length sub in
            let rec go i = i + k <= String.length l && (String.sub l i k = sub || go (i + 1)) in
            go 0
          in
          if (has "coding:" || has "coding=") && not (has "utf-8" || has "utf8") then
            raise (Diag.Error ({ Ast.line = n; col = 0; end_line = n; end_col = 0 },
                               "source encodings other than UTF-8 are not supported")))
    first

(* The tokens and the comments (the trivia snakehead fmt keeps; the parser never sees them). *)
(* A source that is not valid UTF-8, in a string, a comment or anywhere else, is an error as in CPython:
   its message names the first byte of the bad sequence and its line. A BOM is skipped. *)
let check_utf8 src =
  let n = String.length src in
  let rec go i line =
    if i < n then
      match src.[i] with
      | '\n' -> go (i + 1) (line + 1)
      | '\000' ->
        raise (Diag.Error ({ Ast.line; col = 0; end_line = line; end_col = 0 }, "source code cannot contain null bytes"))
      | c when Char.code c < 0x80 -> go (i + 1) line
      | c ->
        let d = String.get_utf_8_uchar src i in
        if Uchar.utf_decode_is_valid d then go (i + Uchar.utf_decode_length d) line
        else
          raise (Diag.Error ({ Ast.line; col = 0; end_line = line; end_col = 0 },
                             Printf.sprintf "Non-UTF-8 code starting with '\\x%02x' on line %d, but no encoding declared; see https://peps.python.org/pep-0263/ for details" (Char.code c) line))
  in
  go (if n >= 3 && String.sub src 0 3 = "\xEF\xBB\xBF" then 3 else 0) 1

(* The tokens and the comments (the trivia snakehead fmt keeps; the parser never sees them). *)
let tokenize_with_trivia ~parse_expr src =
  check_coding src;
  check_utf8 src;
  let start = if String.length src >= 3 && String.sub src 0 3 = "\xEF\xBB\xBF" then 3 else 0 in
  let st = make ~parse_expr src ~start ~stop:(String.length src) ~line:1 ~bol:start ~expr_mode:false in
  scan st;
  let toks = finish st in
  (toks, List.rev st.comments)

let tokenize ~parse_expr src = fst (tokenize_with_trivia ~parse_expr src)

let tokenize_expr ~parse_expr src ~start ~stop ~line ~bol =
  let st = make ~parse_expr src ~start ~stop ~line ~bol ~expr_mode:true in
  scan st;
  finish st
