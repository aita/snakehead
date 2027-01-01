(* SPDX-License-Identifier: MIT *)
(* TOML 1.0 (https://toml.io/en/v1.0.0): the project file's text as values, each with its place in the file. An error is a
   Diag.Error with the place. tests/toml_test.py compares what is read, and what is refused, with CPython's tomllib. *)

type value = { d : desc; loc : Ast.loc }

and desc =
  | String of string
  | Int of int
  | Big of string  (** an int past 63 bits, as it is written *)
  | Float of float
  | Bool of bool
  | Date of string  (** a date, a time or both, as they are written *)
  | Array of value list
  | Tables of tables  (** [[name]] *)
  | Table of table

and tables = { mutable all : table list  (** the last first *) }

and table = { mutable fields : field list  (** the last first *); mutable made : made }

and field = { key : string; at : Ast.loc  (** the key's place *); value : value }

(* What made a table, which says what may add to it *)
and made =
  | Through  (** a header's part before its last, [a] of [a.b]: a header of its own may come *)
  | Header
  | Dotted  (** a key's part before its last, a of a.b = 1: more such keys may come beside it *)
  | Inline  (** { }: nothing may *)

let error = Diag.error

let fields (t : table) = List.rev t.fields
let find (t : table) key = List.find_opt (fun f -> f.key = key) t.fields

(* What a value is, for a message *)
let kind v = match v.d with
  | String _ -> "a string" | Int _ | Big _ -> "a whole number" | Float _ -> "a number with a point" | Bool _ -> "true or false" | Date _ -> "a date"
  | Array _ -> "an array" | Tables _ -> "an array of tables" | Table _ -> "a table"

let bare c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || c = '-'
let digit c = c >= '0' && c <= '9'
let hex c = digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')

(* -- numbers and dates ------------------------------------------------------------- *)

(* [s] without its underscores, each of which must be between two characters that [ok] takes; none: it is no such number *)
let digits ok s =
  let n = String.length s in
  let fine i c = if c = '_' then i > 0 && i < n - 1 && ok s.[i - 1] && ok s.[i + 1] else ok c in
  let rec all i = i >= n || (fine i s.[i] && all (i + 1)) in
  if n > 0 && all 0 then Some (String.concat "" (String.split_on_char '_' s)) else None

let after s k = String.sub s k (String.length s - k)

let number_of text =
  let signed = text <> "" && (text.[0] = '+' || text.[0] = '-') in
  let s = if signed then after text 1 else text in
  let minus = signed && text.[0] = '-' in
  let whole t = match int_of_string_opt t with Some n when n >= 0 -> Int (if minus then - n else n) | _ -> Big text in
  let prefixed p ok = if String.starts_with ~prefix:p s && not signed then Option.map (fun t -> whole (p ^ t)) (digits ok (after s 2)) else None in
  let decimal t = Option.bind (digits digit t) (fun t -> if String.length t > 1 && t.[0] = '0' then None else Some t) in
  if s = "inf" then Some (Float (if minus then neg_infinity else infinity))
  else if s = "nan" then Some (Float nan)
  else if String.starts_with ~prefix:"0x" s then prefixed "0x" hex
  else if String.starts_with ~prefix:"0o" s then prefixed "0o" (fun c -> c >= '0' && c <= '7')
  else if String.starts_with ~prefix:"0b" s then prefixed "0b" (fun c -> c = '0' || c = '1')
  else match decimal s with
    | Some t -> Some (whole t)
    | None ->
      (* WHOLE [.DIGITS] [e[+-]DIGITS] *)
      let e = match String.index_opt s 'e' with Some k -> Some k | None -> String.index_opt s 'E' in
      let mantissa, exponent = match e with Some k -> (String.sub s 0 k, Some (after s (k + 1))) | None -> (s, None) in
      let integral, fraction = match String.index_opt mantissa '.' with
        | Some k -> (String.sub mantissa 0 k, Some (after mantissa (k + 1)))
        | None -> (mantissa, None) in
      let exponent = Option.map (fun x -> if x <> "" && (x.[0] = '+' || x.[0] = '-') then (String.sub x 0 1, after x 1) else ("", x)) exponent in
      match decimal integral, Option.map (digits digit) fraction, Option.map (fun (sign, x) -> (sign, digits digit x)) exponent with
      | None, _, _ | _, Some None, _ | _, _, Some (_, None) | _, None, None -> None
      | Some i, f, x ->
        let f = match f with Some (Some f) -> "." ^ f | _ -> "" and x = match x with Some (sign, Some x) -> "e" ^ sign ^ x | _ -> "" in
        Option.map (fun v -> Float (if minus then -. v else v)) (float_of_string_opt (i ^ f ^ x))

(* Whether [s] is a date, a time or both: YYYY-MM-DD, HH:MM:SS[.DIGITS], and DATE(T| )TIME[Z|+HH:MM] *)
let is_date s =
  let n = String.length s in
  let two i = if i + 2 <= n && digit s.[i] && digit s.[i + 1] then ((Char.code s.[i] - 48) * 10) + Char.code s.[i + 1] - 48 else -1 in
  let is i c = i < n && s.[i] = c in
  let day_at i =
    let year = if two i >= 0 && two (i + 2) >= 0 then (two i * 100) + two (i + 2) else -1 in
    let month = two (i + 5) and day = two (i + 8) in
    let leap = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) in
    let days = if month = 2 then (if leap then 29 else 28) else if month = 4 || month = 6 || month = 9 || month = 11 then 30 else 31 in
    year > 0 && is (i + 4) '-' && is (i + 7) '-' && month >= 1 && month <= 12 && day >= 1 && day <= days in
  (* where the time that starts at [i] ends *)
  let time_at i =
    if two i >= 0 && two i < 24 && is (i + 2) ':' && two (i + 3) >= 0 && two (i + 3) < 60 && is (i + 5) ':' && two (i + 6) >= 0 && two (i + 6) < 60 then
      if is (i + 8) '.' then
        let rec go k = if k < n && digit s.[k] then go (k + 1) else k in
        let e = go (i + 9) in
        if e > i + 9 then Some e else None
      else Some (i + 8)
    else None in
  let offset_at i =
    i = n || ((is i 'Z' || is i 'z') && i + 1 = n)
    || ((is i '+' || is i '-') && i + 6 = n && two (i + 1) >= 0 && two (i + 1) < 24 && is (i + 3) ':' && two (i + 4) >= 0 && two (i + 4) < 60) in
  if n >= 10 && is 4 '-' then day_at 0 && (n = 10 || ((is 10 'T' || is 10 't' || is 10 ' ') && match time_at 11 with Some e -> offset_at e | None -> false))
  else time_at 0 = Some n

(* -- the text ------------------------------------------------------------------------ *)

type reader = { s : string; mutable at : int; mutable line : int; mutable start : int  (** where the line begins *) }

let place r : Ast.loc = { line = r.line; col = r.at - r.start; end_line = r.line; end_col = r.at - r.start + 1 }
let ends r = r.at >= String.length r.s
let peek r = if ends r then '\000' else r.s.[r.at]
let looks r t = let n = String.length t in r.at + n <= String.length r.s && String.sub r.s r.at n = t
let step r n = r.at <- r.at + n

let shown r =
  if ends r then "the end of the file" else
    match peek r with
    | '\n' | '\r' -> "the end of the line"
    | c when c < ' ' || c = '\127' -> Printf.sprintf "the control character %d" (Char.code c)
    | c when c < '\128' -> String.make 1 c
    | _ -> "a character that is not ASCII"

(* An end of a line, taken: \n or \r\n *)
let newline r =
  let n = if peek r = '\n' && not (ends r) then 1 else if looks r "\r\n" then 2 else 0 in
  if n > 0 then begin step r n; r.line <- r.line + 1; r.start <- r.at end;
  n > 0

let rec spaces r = if (not (ends r)) && (peek r = ' ' || peek r = '\t') then begin step r 1; spaces r end

(* (a tab is the one control character that a comment or a string may hold) *)
let control c = (c < ' ' && c <> '\t') || c = '\127'

let comment r =
  if peek r = '#' then
    while not (ends r || peek r = '\n' || looks r "\r\n") do
      if control (peek r) then error (place r) "a comment cannot hold %s" (shown r);
      step r 1
    done

let line_ends r =
  spaces r; comment r;
  if not (ends r || newline r) then error (place r) "expected the end of the line, not %s" (shown r)

(* Blanks, comments and ends of lines, inside an array and before a statement *)
let rec blanks r = spaces r; comment r; if newline r then blanks r

let escape r b =
  let loc = place r in
  step r 1;
  let code n =
    let t = if r.at + 1 + n <= String.length r.s then String.sub r.s (r.at + 1) n else "" in
    if t = "" || not (String.for_all hex t) then error loc "\\%c takes %d hexadecimal digits" (peek r) n;
    let v = int_of_string ("0x" ^ t) in
    if v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF) then error loc "%s is no character" t;
    Buffer.add_utf_8_uchar b (Uchar.of_int v);
    step r n in
  (match peek r with
   | 'b' -> Buffer.add_char b '\b' | 't' -> Buffer.add_char b '\t' | 'n' -> Buffer.add_char b '\n' | 'f' -> Buffer.add_char b '\012'
   | 'r' -> Buffer.add_char b '\r' | '"' -> Buffer.add_char b '"' | '\\' -> Buffer.add_char b '\\'
   | 'u' -> code 4 | 'U' -> code 8
   | _ -> error loc "a string has no escape \\ and %s: write \\\\ for a backslash, or the string in ''" (shown r));
  step r 1

(* '...' or "..." on one line: [q] is its quote, taken here *)
let short r q =
  let loc = place r in
  step r 1;
  let b = Buffer.create 32 in
  let rec go () =
    if ends r || peek r = '\n' || peek r = '\r' then error loc "the string has no end on its line"
    else if peek r = q then step r 1
    else if peek r = '\\' && q = '"' then (escape r b; go ())
    else if control (peek r) then error (place r) "a string cannot hold %s as it is" (shown r)
    else (Buffer.add_char b (peek r); step r 1; go ()) in
  go ();
  Buffer.contents b

(* '''...''' or """...""" *)
let long r q =
  let loc = place r and three = String.make 3 q in
  step r 3;
  ignore (newline r);   (* (one straight after the quotes is not the string's) *)
  let b = Buffer.create 128 in
  let rec go () =
    if ends r then error loc "the string has no end"
    else if looks r three then begin
      (* (up to two quotes before the last three are the string's) *)
      step r 3;
      let rec more n = if n < 2 && peek r = q then (Buffer.add_char b q; step r 1; more (n + 1)) in
      more 0
    end
    else if peek r = '\\' && q = '"' then begin
      (* a backslash at a line's end takes the blanks and the line ends after it *)
      let at = r.at and line = r.line and start = r.start in
      step r 1; spaces r;
      if newline r then begin
        let rec all () = spaces r; if newline r then all () in
        all ()
      end
      else begin r.at <- at; r.line <- line; r.start <- start; escape r b end;
      go ()
    end
    else if newline r then (Buffer.add_char b '\n'; go ())
    else if control (peek r) then error (place r) "a string cannot hold %s as it is" (shown r)
    else (Buffer.add_char b (peek r); step r 1; go ()) in
  go ();
  Buffer.contents b

let part r =
  match peek r with
  | '"' | '\'' as q ->
    if looks r (String.make 3 q) then error (place r) "a key is on one line: write it in one pair of quotes";
    short r q
  | _ ->
    let from = r.at in
    while (not (ends r)) && bare (peek r) do step r 1 done;
    if r.at = from then error (place r) "expected a key, not %s" (shown r);
    String.sub r.s from (r.at - from)

(* a.b."c d", each part with its place *)
let rec key r =
  spaces r;
  let from = place r in
  let k = part r in
  let loc = { from with end_col = r.at - r.start } in
  spaces r;
  if peek r = '.' then begin step r 1; (k, loc) :: key r end else [ (k, loc) ]

(* A key as it may be written *)
let written k = if k <> "" && String.for_all bare k then k else Printf.sprintf "%S" k
let name parts = String.concat "." (List.map (fun (k, _) -> written k) parts)

(* -- tables --------------------------------------------------------------------------- *)

let add t key at value = t.fields <- { key; at; value } :: t.fields
let make made = { fields = []; made }

let twice at key (first : field) = error at "%s is given twice: first in line %d" key first.at.line

(* The table that [parts] = VALUE goes into: [t], or one below it that such keys made *)
let rec below t whole = function
  | [] | [ _ ] -> t
  | (k, at) :: rest ->
    match find t k with
    | None -> let n = make Dotted in add t k at { d = Table n; loc = at }; below n whole rest
    | Some { value = { d = Table ({ made = Dotted | Through; _ } as n); _ }; _ } -> n.made <- Dotted; below n whole rest
    | Some ({ value = { d = Table _; _ }; _ } as f) -> error at "%s: the table %s is written in line %d, and nothing is added to it from here" (name whole) (written k) f.at.line
    | Some f -> error at "%s: %s is %s, in line %d" (name whole) (written k) (kind f.value) f.at.line

let rec last parts = match parts with [ x ] -> x | _ :: rest -> last rest | [] -> ("", Ast.no_loc)

let rec statement r t =
  let parts = key r in
  if peek r <> '=' then error (place r) "expected = after %s, not %s" (name parts) (shown r);
  step r 1;
  spaces r;
  let v = value r in
  let t = below t parts parts and k, at = last parts in
  (match find t k with Some f -> twice at (name parts) f | None -> ());
  add t k at v

and value r : value =
  let from = place r in
  let d = match peek r with
    | '"' | '\'' as q -> String (if looks r (String.make 3 q) then long r q else short r q)
    | '[' -> step r 1; Array (items r [])
    | '{' ->
      step r 1;
      let t = make Inline in
      spaces r;
      if peek r = '}' then step r 1 else entries r t;
      close t;
      Table t
    | _ -> plain r in
  { d; loc = (if r.line = from.line then { from with end_col = r.at - r.start } else from) }

and items r acc =
  blanks r;
  if peek r = ']' then (step r 1; List.rev acc)
  else begin
    let v = value r in
    blanks r;
    match peek r with
    | ',' -> step r 1; items r (v :: acc)
    | ']' -> step r 1; List.rev (v :: acc)
    | _ -> error (place r) "expected , or ] in the array, not %s" (shown r)
  end

and entries r t =
  statement r t;
  spaces r;
  match peek r with
  | ',' -> step r 1; spaces r; if peek r = '}' then error (place r) "an inline table has no comma after its last value"; entries r t
  | '}' -> step r 1
  | _ -> error (place r) "expected , or } in the inline table, not %s (it is on one line)" (shown r)

(* (nor may anything be added to what its dotted keys made) *)
and close t =
  t.made <- Inline;
  List.iter (fun f -> match f.value.d with Table n -> close n | _ -> ()) t.fields

and plain r =
  let loc = place r and from = r.at in
  let word c = bare c || c = '+' || c = '.' || c = ':' in
  let rec go () = if (not (ends r)) && word (peek r) then (step r 1; go ()) in
  go ();
  (* (a date and a time may have one space between them) *)
  if r.at - from = 10 && peek r = ' ' && r.at + 1 < String.length r.s && digit r.s.[r.at + 1] && is_date (String.sub r.s from 10) then begin step r 1; go () end;
  match String.sub r.s from (r.at - from) with
  | "" -> error loc "expected a value, not %s" (shown r)
  | "true" -> Bool true
  | "false" -> Bool false
  | t ->
    match number_of t with
    | Some n -> n
    | None ->
      if is_date t then Date t
      else error loc "%s is no value: a string is in quotes, as in \"%s\"" t t

(* The table of [parts] of a header, but for the last *)
let rec through t whole = function
  | [] | [ _ ] -> t
  | (k, at) :: rest ->
    match find t k with
    | None -> let n = make Through in add t k at { d = Table n; loc = at }; through n whole rest
    | Some { value = { d = Table { made = Inline; _ }; _ }; at = first; _ } -> error at "[%s]: %s is an inline table, in line %d, and nothing is added to one" (name whole) (written k) first.line
    | Some { value = { d = Table n; _ }; _ } -> through n whole rest
    | Some { value = { d = Tables { all = n :: _ }; _ }; _ } -> through n whole rest
    | Some f -> error at "[%s]: %s is %s, in line %d" (name whole) (written k) (kind f.value) f.at.line

let header r root =
  let from = place r in
  let many = looks r "[[" in
  step r (if many then 2 else 1);
  let parts = key r in
  let close = if many then "]]" else "]" in
  if not (looks r close) then error (place r) "expected %s after %s, not %s" close (name parts) (shown r);
  step r (String.length close);
  let loc = { from with end_col = r.at - r.start } in
  let t = through root parts parts and k, at = last parts in
  let n = make Header in
  match find t k, many with
  | None, false -> add t k at { d = Table n; loc }; n
  | None, true -> add t k at { d = Tables { all = [ n ] }; loc }; n
  | Some { value = { d = Table ({ made = Through; _ } as was); _ }; _ }, false -> was.made <- Header; was
  | Some { value = { d = Tables ts; _ }; _ }, true -> ts.all <- n :: ts.all; n
  | Some ({ value = { d = Table _; _ }; _ } as f), false -> twice at ("[" ^ name parts ^ "]") f
  | Some f, _ -> error at "%s%s%s: %s is %s, in line %d" (if many then "[[" else "[") (name parts) close (written k) (kind f.value) f.at.line

(* The whole text *)
let read (s : string) : table =
  let r = { s; at = 0; line = 1; start = 0 } in
  if not (String.is_valid_utf_8 s) then error Ast.no_loc "the file is not UTF-8";
  let root = make Header in
  let rec go t =
    blanks r;
    if not (ends r) then
      if peek r = '[' then begin
        let t = header r root in
        line_ends r; go t
      end
      else begin statement r t; line_ends r; go t end in
  go root;
  root
