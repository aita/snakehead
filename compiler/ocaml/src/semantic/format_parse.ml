(* SPDX-License-Identifier: MIT *)
(* The little languages inside strings: str.format() templates, % conversions and format
   specs. The parsers read the text and hand each field to the checker as they meet it (so
   that errors come in the order CPython would raise them); the checker types the values. *)

open Hir

let error = Syntax.Diag.error

(* The character of [s] that starts at byte [i], for a message: its bytes in UTF-8 *)
let character s i =
  let d = String.get_utf_8_uchar s i in
  String.sub s i (Uchar.utf_decode_length d)

(* A field's spec: none, written out, or made when the program runs from fields of its own
   (f"{x:{w}}"), given as the parts that make it. *)
type 'p spec = [ `None | `Lit of string | `Dyn of 'p list ]

(* The parts of a "...".format() template [tmpl]: its literal text ([lit]) and its fields
   ([field] of the value, the conversion (114 for !r, 115 for !s, 0 for none) and the spec).
   A numbered ({0}, {}) field's value is [positional k], a named one's ({x}) [named x]. *)
let str_format loc (tmpl : string) ~(positional : int -> 'v) ~(named : string -> 'v) ~(lit : string -> 'p)
    ~(lookup : 'v -> [ `Attr of string | `Key of string ] -> 'v) ~(field : 'v -> int -> 'p spec -> 'p) : 'p list =
  let n = String.length tmpl in
  let auto = ref 0 and manual = ref false and numbered = ref false in
  let rec value name =
    (* {0.x}, {p[1]}, {d[key]}: the argument, then each lookup in turn *)
    match String.index_from_opt name 0 '.', String.index_from_opt name 0 '[' with
    | None, None -> argument name
    | a, b ->
      let first = match (a, b) with Some a, Some b -> min a b | Some a, None | None, Some a -> a | None, None -> assert false in
      let x = ref (argument (String.sub name 0 first)) in
      let m = String.length name and j = ref first in
      while !j < m do
        if name.[!j] = '.' then begin
          let start = !j + 1 in
          j := start;
          while !j < m && name.[!j] <> '.' && name.[!j] <> '[' do incr j done;
          if !j = start then error loc "Empty attribute in format string";
          x := lookup !x (`Attr (String.sub name start (!j - start)))
        end else if name.[!j] = '[' then begin
          let start = !j + 1 in
          (match String.index_from_opt name start ']' with
           | None -> error loc "Missing ']' in format string"
           | Some e ->
             if e = start then error loc "Empty attribute in format string";
             x := lookup !x (`Key (String.sub name start (e - start)));
             j := e + 1);
          if !j < m && name.[!j] <> '.' && name.[!j] <> '[' then
            error loc "Only '.' or '[' may follow ']' in format field specifier"
        end else assert false
      done;
      !x
  and argument name =
    if name = "" then begin
      if !manual then error loc "cannot switch from manual field specification to automatic field numbering";
      numbered := true;
      let k = !auto in
      incr auto;
      positional k
    end else if String.for_all (fun c -> c >= '0' && c <= '9') name then begin
      if !numbered then error loc "cannot switch from automatic field numbering to manual field specification";
      manual := true;
      (match int_of_string_opt name with
       | Some k -> positional k
       | None -> error loc "Too many decimal digits in format string")
    end else named name in
  (* a field from after its "{" to its "}": name, conversion, spec (with its own fields) *)
  let i = ref 0 in
  let parts = ref [] and text = Buffer.create 16 in
  let flush () = if Buffer.length text > 0 then (parts := lit (Buffer.contents text) :: !parts; Buffer.clear text) in
  let rec one_field ~nested =
    let start = !i in
    (* the name; inside [...] anything but ] (CPython reads {0[a:b]} as the key 'a:b') *)
    let in_key = ref false in
    while !i < n && (!in_key || (tmpl.[!i] <> '!' && tmpl.[!i] <> ':' && tmpl.[!i] <> '}' && tmpl.[!i] <> '{')) do
      (match tmpl.[!i] with '[' -> in_key := true | ']' -> in_key := false | _ -> ());
      incr i
    done;
    if !i >= n || tmpl.[!i] = '{' then error loc "expected '}' before end of string";
    let name = String.sub tmpl start (!i - start) in
    let x = value name in
    let conv =
      if tmpl.[!i] = '!' then begin
        if !i + 1 >= n then error loc "end of string while looking for conversion specifier";
        let c = tmpl.[!i + 1] and shown = character tmpl (!i + 1) in
        i := !i + 2;
        match c with 'r' -> 114 | 's' -> 115 | 'a' -> error loc "the conversion !a is not supported" | _ -> error loc "Unknown conversion specifier %s" shown
      end else 0 in
    if !i < n && tmpl.[!i] = ':' && not nested then begin
      incr i;
      (* the spec, with fields of its own *)
      let sparts = ref [] and sl = Buffer.create 8 and dynamic = ref false in
      while !i < n && tmpl.[!i] <> '}' do
        if tmpl.[!i] = '{' then begin
          if Buffer.length sl > 0 then (sparts := `Text (Buffer.contents sl) :: !sparts; Buffer.clear sl);
          incr i;
          sparts := `Part (one_field ~nested:true) :: !sparts;
          dynamic := true
        end else (Buffer.add_char sl tmpl.[!i]; incr i)
      done;
      if !i >= n then error loc "expected '}' before end of string";
      incr i;
      if Buffer.length sl > 0 then sparts := `Text (Buffer.contents sl) :: !sparts;
      let spec = match List.rev !sparts with
        | [] -> `None
        | [ `Text s ] when not !dynamic -> `Lit s
        | ps -> `Dyn (List.map (function `Text s -> lit s | `Part p -> p) ps) in
      field x conv spec
    end else begin
      if !i >= n || tmpl.[!i] <> '}' then error loc "expected '}' before end of string";
      incr i;
      field x conv `None
    end in
  while !i < n do
    let c = tmpl.[!i] in
    if c = '{' && !i + 1 < n && tmpl.[!i + 1] = '{' then (Buffer.add_char text '{'; i := !i + 2)
    else if c = '}' && !i + 1 < n && tmpl.[!i + 1] = '}' then (Buffer.add_char text '}'; i := !i + 2)
    else if c = '}' then error loc "Single '}' encountered in format string"
    else if c = '{' then begin
      incr i;
      flush ();
      parts := one_field ~nested:false :: !parts
    end else (Buffer.add_char text c; incr i)
  done;
  flush ();
  List.rev !parts

(* One conversion of fmt % args: its key (%(name)s), its conversion character, the format spec
   its flags and width amount to (without a type), its precision, and, where a * takes the
   width or the precision from the arguments, its flags as written ("-+ #0"): the spec is then
   made when the program runs (snakehead::percent_spec). *)
type conversion = {
  key : string option;
  conv : char;
  shown : string;   (* the same for a message: a character of several bytes whole *)
  spec : string;
  precision : string option;
  star_width : bool;
  star_precision : bool;
  flags : string;
  width : string;   (* as written, "" for none or a * *)
}

(* The parts of fmt % args, [fmt] a literal: its text ([lit]) and its conversions, in order. *)
let percent loc (fmt : string) ~(lit : string -> 'p) ~(conversion : conversion -> 'p) : 'p list =
  let n = String.length fmt in
  let parts = ref [] and text = Buffer.create 16 and i = ref 0 in
  let flush () = if Buffer.length text > 0 then (parts := lit (Buffer.contents text) :: !parts; Buffer.clear text) in
  let peek () = if !i < n then fmt.[!i] else '\000' in
  while !i < n do
    if fmt.[!i] <> '%' then (Buffer.add_char text fmt.[!i]; incr i)
    else begin
      incr i;
      if peek () = '%' then (Buffer.add_char text '%'; incr i)
      else begin
        let key =
          if peek () <> '(' then None
          else begin
            (* %(name): to the matching ), parentheses nesting as CPython counts them *)
            incr i;
            let start = !i and depth = ref 1 in
            while !i < n && !depth > 0 do
              (match fmt.[!i] with '(' -> incr depth | ')' -> decr depth | _ -> ());
              if !depth > 0 then incr i
            done;
            if !i >= n then error loc "incomplete format key";
            let k = String.sub fmt start (!i - start) in
            incr i;
            Some k
          end in
        let minus = ref false and plus = ref false and space = ref false and alt = ref false and zero = ref false in
        let rec flags () =
          match peek () with
          | '-' -> minus := true; incr i; flags ()
          | '+' -> plus := true; incr i; flags ()
          | ' ' -> space := true; incr i; flags ()
          | '#' -> alt := true; incr i; flags ()
          | '0' -> zero := true; incr i; flags ()
          | _ -> () in
        flags ();
        let digits () = let start = !i in while peek () >= '0' && peek () <= '9' do incr i done; String.sub fmt start (!i - start) in
        let star_width = peek () = '*' in
        if star_width then incr i;
        let width = if star_width then "" else digits () in
        let star_precision = ref false in
        let precision =
          if peek () = '.' then begin
            incr i;
            if peek () = '*' then (incr i; star_precision := true; Some "")
            else Some (let d = digits () in if d = "" then "0" else d)
          end else None in
        while peek () = 'h' || peek () = 'l' || peek () = 'L' do incr i done;   (* ignored, as CPython ignores them *)
        if !i >= n then error loc "incomplete format";
        let c = fmt.[!i] and shown = character fmt !i in
        i := !i + String.length shown;
        let numeric = String.contains "diuxXoeEfFgGc" c && c <> 'c' in
        let spec =
          (if width <> "" && !minus then "<" else if width <> "" && not numeric then ">" else "")
          ^ (if numeric && !plus then "+" else if numeric && !space then " " else "")
          ^ (if numeric && !alt && c <> 'd' && c <> 'i' && c <> 'u' then "#" else "")
          ^ (if numeric && !zero && not !minus && width <> "" then "0" else "")
          ^ width
          ^ (match precision with Some p when not (String.contains "diuxXo" c) -> "." ^ p | _ -> "") in
        let flags =
          (if !minus then "-" else "") ^ (if !plus then "+" else "") ^ (if !space then " " else "")
          ^ (if !alt then "#" else "") ^ (if !zero then "0" else "") in
        let part =
          conversion { key; conv = c; shown; spec; precision; star_width; star_precision = !star_precision; flags; width } in
        flush ();
        parts := part :: !parts
      end
    end
  done;
  flush ();
  List.rev !parts

(* What is wrong with a format spec for a value of type t, as CPython would raise it (or
   what Snakehead does not do yet): None when it is fine. *)
let spec_error t (s : string) =
  let n = String.length s in
  let i = ref 0 in
  let is_align c = c = '<' || c = '>' || c = '=' || c = '^' in
  let align = ref None in
  (* a fill of one character (UTF-8: its bytes) then an alignment, or an alignment *)
  let fill_len = if n = 0 then 0 else
      let c = Char.code s.[0] in if c < 0x80 then 1 else if c >= 0xF0 then 4 else if c >= 0xE0 then 3 else 2 in
  if n > fill_len && is_align s.[fill_len] then (align := Some s.[fill_len]; i := fill_len + 1)
  else if n > 0 && is_align s.[0] then (align := Some s.[0]; i := 1);
  let take p = if !i < n && p s.[!i] then (let c = s.[!i] in incr i; Some c) else None in
  (* a width or precision above sys.maxsize: CPython's parse stops there (get_integer) *)
  let too_many = ref false in
  let digits () =
    let start = !i in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do incr i done;
    if !i > start && Int64.of_string_opt (String.sub s start (!i - start)) = None then too_many := true;
    !i > start in
  let sign = take (fun c -> c = '+' || c = '-' || c = ' ') in
  let z = take (fun c -> c = 'z') <> None in
  let alt = take (fun c -> c = '#') <> None in
  ignore (take (fun c -> c = '0'));   (* zero padding: allowed for every type (a str's stays left-aligned) *)
  ignore (digits ());
  let group = take (fun c -> c = ',' || c = '_') in
  let had_dot = take (fun c -> c = '.') <> None in   (* (not a '.' that is the fill) *)
  let precision = had_dot && digits () in
  (* a separator of the fraction's digits (CPython 3.14): with or without a precision *)
  let fraction = if had_dot then take (fun c -> c = ',' || c = '_') else None in
  let ty = take (fun _ -> true) in
  let int_types = "bcdoxXn" and float_types = "eEfFgGn%" in
  let in_ c set = String.contains set c in
  if !too_many then Some "Too many decimal digits in format string"
  else if !i < n then Some "invalid format specifier"
  else if ty = Some 'n' && fraction <> None then Some "cannot specify ',' or '_' with 'n'"
  else if had_dot && not precision && fraction = None then Some "format specifier missing precision"
  else match t with
    | TStr ->
      if sign <> None then Some "sign not allowed in string format specifier"
      else if z then Some "negative zero coercion (z) not allowed in format specifier"
      else if alt then Some "alternate form (#) not allowed in string format specifier"
      else if group <> None then Some "cannot specify ',' or '_' with a string"
      else if !align = Some '=' then Some "'=' alignment not allowed in string format specifier"
      else (match ty with None | Some 's' -> None | Some c -> Some (Printf.sprintf "unknown format code '%c' for a str" c))
    | TFloat -> (
      match ty with
      | Some c when not (in_ c float_types) -> Some (Printf.sprintf "unknown format code '%c' for a float" c)
      | Some 'n' when group <> None || fraction <> None -> Some "cannot specify ',' or '_' with 'n'"
      | _ -> None)
    | _ -> (
      match ty with
      | Some c when not (in_ c int_types || in_ c float_types) -> Some (Printf.sprintf "unknown format code '%c' for an int" c)
      | Some c when in_ c float_types && c <> 'n' -> None   (* the int as a float *)
      | _ when z -> Some "negative zero coercion (z) not allowed in integer format specifier"
      | _ when precision -> Some "precision not allowed in integer format specifier"
      | Some 'c' when sign <> None || alt -> Some "sign or alternate form not allowed with integer format specifier 'c'"
      | Some 'n' when fraction <> None -> Some "cannot specify ',' or '_' with 'n'"
      | Some ('c' | 'n') when group <> None -> Some "cannot specify ',' or '_' with 'c' or 'n'"
      | Some ('b' | 'o' | 'x' | 'X') when group = Some ',' -> Some "cannot specify ',' with 'b', 'o' or 'x'"
      | _ -> None)

(* How many values a literal `%` format takes, where CPython 3.14 compiles it, over a tuple display with as many
   items and none starred, as an f-string (Python/ast_preprocess.c, optimize_format): only %s, %r, %a and %%, each with
   any flags, a width and a precision of two digits at most, none from an argument. The text of each value is
   made before the next is read then; of any other format every value is read first. [ascii]: with %a or not. *)
let as_fstring ?(ascii = true) (s : string) =
  let n = String.length s in
  let rec skip p i = if i < n && p s.[i] then skip p (i + 1) else i in
  let digit c = c >= '0' && c <= '9' in
  let rec go i count =
    match String.index_from_opt s i '%' with
    | None -> Some count
    | Some i when i + 1 < n && s.[i + 1] = '%' -> go (i + 2) count
    | Some i ->
      let w = skip (fun c -> String.contains "-+ #0" c) (i + 1) in
      let w' = skip digit w in
      let p = if w' < n && s.[w'] = '.' then w' + 1 else w' in
      let p' = if p > w' then skip digit p else p in
      if w' - w <= 2 && p' - p <= 2 && p' < n && String.contains (if ascii then "sra" else "sr") s.[p'] then go (p' + 1) (count + 1) else None in
  go 0 0
