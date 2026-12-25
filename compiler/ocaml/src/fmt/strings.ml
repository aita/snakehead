(* SPDX-License-Identifier: MIT *)
(* String and number literals as ruff format writes them: double quotes unless that needs more
   escapes, the prefix normalised (u dropped, F and B lowered, R kept), and numbers with lower
   case prefixes and exponents and upper case hex digits. *)

type lit = { prefix : string; quote : char; triple : bool; body : string }

let parse text =
  let n = String.length text in
  let i = ref 0 in
  while !i < n && text.[!i] <> '\'' && text.[!i] <> '"' do incr i done;
  let prefix = String.sub text 0 !i in
  let q = text.[!i] in
  let triple = n - !i >= 6 && text.[!i + 1] = q && text.[!i + 2] = q in
  let ql = if triple then 3 else 1 in
  { prefix; quote = q; triple; body = String.sub text (!i + ql) (n - !i - (2 * ql)) }

let normalize_prefix p =
  let b = Buffer.create 3 in
  String.iter (fun c -> match c with
      | 'u' | 'U' -> ()
      | 'F' -> Buffer.add_char b 'f'
      | 'B' -> Buffer.add_char b 'b'
      | c -> Buffer.add_char b c) p;
  Buffer.contents b

let is_raw p = String.contains p 'r' || String.contains p 'R'
let is_f p = String.contains p 'f' || String.contains p 'F'
let is_bytes p = String.contains p 'b' || String.contains p 'B'
let other q = if q = '"' then '\'' else '"'

(* Whether a triple-quoted body holds the preferred quote three times in a row, or ends with
   it: then the string keeps its quotes. *)
let uses_triple q body =
  let n = String.length body in
  let rec go i =
    if i >= n then false
    else if body.[i] = '\\' then go (i + 2)
    else if body.[i] = q then
      if i + 1 >= n then true
      else if body.[i + 1] = q then (if i + 2 >= n || body.[i + 2] = q then true else go (i + 2))
      else go (i + 1)
    else go (i + 1)
  in
  go 0

(* The number of each quote in a body (escaped ones count; escaped backslashes do not). *)
let count_quotes body =
  let n = String.length body in
  let s = ref 0 and d = ref 0 in
  let i = ref 0 in
  while !i < n do
    (match body.[!i] with
     | '\\' -> if !i + 1 < n && body.[!i + 1] = '\\' then incr i
     | '\'' -> incr s
     | '"' -> incr d
     | _ -> ());
    incr i
  done;
  (!s, !d)

let choose ~preferred (l : lit) bodies =
  if l.triple then (if List.exists (uses_triple preferred) bodies then l.quote else preferred)
  else if is_raw l.prefix then (if List.exists (fun b -> String.contains b preferred) bodies then l.quote else preferred)
  else
    let s, d = List.fold_left (fun (s, d) b -> let s', d' = count_quotes b in (s + s', d + d')) (0, 0) bodies in
    let pref_n, other_n = if preferred = '"' then (d, s) else (s, d) in
    if pref_n > other_n then other preferred else preferred

(* The body re-escaped for quote [q]: the other quote unescaped, [q] escaped. *)
let reescape ~raw ~triple ~q body =
  if raw || triple then body
  else begin
    let o = other q in
    let b = Buffer.create (String.length body + 4) in
    let n = String.length body in
    let i = ref 0 in
    while !i < n do
      let c = body.[!i] in
      if c = '\\' && !i + 1 < n then begin
        let c1 = body.[!i + 1] in
        if c1 = o then Buffer.add_char b o
        else (Buffer.add_char b '\\'; Buffer.add_char b c1);
        i := !i + 2
      end else begin
        if c = q then Buffer.add_char b '\\';
        Buffer.add_char b c;
        incr i
      end
    done;
    Buffer.contents b
  end

(* Escapes: \x, \u, \U hex digits lower case, \N{...} names upper case (ruff's
   normalisation of escape sequences). Raw strings are left alone. *)
let normalize_escapes ~raw ~bytes body =
  if raw then body
  else begin
    let n = String.length body in
    let b = Buffer.create n in
    let i = ref 0 in
    while !i < n do
      let c = body.[!i] in
      if c = '\\' && !i + 1 < n then begin
        let c1 = body.[!i + 1] in
        let hex k =
          Buffer.add_char b '\\'; Buffer.add_char b c1;
          let j = ref (!i + 2) in
          while !j < n && !j < !i + 2 + k
                && (match body.[!j] with '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false) do
            Buffer.add_char b (Char.lowercase_ascii body.[!j]); incr j
          done;
          i := !j
        in
        match c1 with
        | 'x' -> hex 2
        | ('u' | 'U') when not bytes -> hex (if c1 = 'u' then 4 else 8)
        | 'N' when (not bytes) && !i + 2 < n && body.[!i + 2] = '{' ->
          Buffer.add_string b "\\N{";
          let j = ref (!i + 3) in
          while !j < n && body.[!j] <> '}' do Buffer.add_char b (Char.uppercase_ascii body.[!j]); incr j done;
          i := !j
        | _ -> Buffer.add_char b c; Buffer.add_char b c1; i := !i + 2
      end else (Buffer.add_char b c; incr i)
    done;
    Buffer.contents b
  end

(* A plain (not f-) string or bytes token, normalised. [preferred] is the quote to use when
   escapes allow (the other one inside an f-string's replacement field). *)
let format_plain ?(preferred = '"') text =
  let l = parse text in
  let prefix = normalize_prefix l.prefix in
  let raw = is_raw prefix in
  let body = normalize_escapes ~raw ~bytes:(is_bytes prefix) l.body in
  let q = choose ~preferred l [ body ] in
  let body = if q = l.quote then body else reescape ~raw ~triple:l.triple ~q body in
  let body = if q = l.quote && not l.triple && not raw then reescape ~raw ~triple:false ~q body else body in
  let qs = if l.triple then String.make 3 q else String.make 1 q in
  prefix ^ qs ^ body ^ qs

(* -- numbers ------------------------------------------------------------------------ *)

let format_number text =
  let n = String.length text in
  if n >= 2 && text.[0] = '0' && (match text.[1] with 'x' | 'X' | 'o' | 'O' | 'b' | 'B' -> true | _ -> false) then
    let p = Char.lowercase_ascii text.[1] in
    let digits = String.sub text 2 (n - 2) in
    "0" ^ String.make 1 p ^ (if p = 'x' then String.uppercase_ascii digits else digits)
  else begin
    let t = String.lowercase_ascii text in
    let t, j = if String.length t > 0 && t.[String.length t - 1] = 'j' then (String.sub t 0 (String.length t - 1), "j") else (t, "") in
    let mant, exp = match String.index_opt t 'e' with
      | Some i -> (String.sub t 0 i, String.sub t i (String.length t - i))
      | None -> (t, "") in
    let mant =
      if String.contains mant '.' then
        let mant = if mant.[0] = '.' then "0" ^ mant else mant in
        if mant.[String.length mant - 1] = '.' then mant ^ "0" else mant
      else mant
    in
    mant ^ exp ^ j
  end
