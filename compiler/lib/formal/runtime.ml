(* The runtime operations the verified interpreter takes as given (Syntax.v, [runtime]): float
   text and arithmetic as CPython does them, str operations that need Unicode's tables, and
   format specifications. The proofs hold whatever these do; the corpus tests compare the
   interpreter's output with CPython's. Strings are lists of code points. *)

module F = Formal_hir

let code_points (s : string) : int list =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (Uchar.to_int (Uchar.utf_decode_uchar d) :: acc) in
  go 0 []

let utf_8 (cps : int list) : string =
  let b = Buffer.create 16 in
  List.iter (fun c -> Buffer.add_utf_8_uchar b (Uchar.of_int c)) cps;
  Buffer.contents b

let cps = code_points

(* -- floats -------------------------------------------------------------------------- *)

(* Exact decimal digits of a float (not the C library's printf, whose rounding of ties differs
   between platforms): the binary value as a rational, rounded half to even. *)
let to_q (f : float) : Q.t =
  if f = 0.0 then Q.zero
  else
    let fr, ex = Float.frexp f in
    let m = Z.of_float (Float.ldexp fr 53) and e2 = ex - 53 in
    if e2 >= 0 then Q.of_bigint (Z.shift_left m e2) else Q.make m (Z.shift_left Z.one (-e2))

let round_half_even (q : Q.t) : Z.t =
  let n = Q.num q and d = Q.den q in
  let fl = Z.fdiv n d in
  let r = Z.sub n (Z.mul fl d) in
  let c = Z.compare (Z.mul (Z.of_int 2) r) d in
  if c < 0 then fl else if c > 0 then Z.succ fl else if Z.is_even fl then fl else Z.succ fl

let pow10 k = Z.pow (Z.of_int 10) k
let scale (q : Q.t) k = if k >= 0 then Q.mul q (Q.of_bigint (pow10 k)) else Q.div q (Q.of_bigint (pow10 (-k)))

(* [prec] digits after the point of |f| (finite): "12.50" *)
let fixed_digits (f : float) (prec : int) =
  let n = round_half_even (scale (to_q (Float.abs f)) prec) in
  let s = Z.to_string n in
  let s = if String.length s <= prec then String.make (prec + 1 - String.length s) '0' ^ s else s in
  if prec = 0 then s else String.sub s 0 (String.length s - prec) ^ "." ^ String.sub s (String.length s - prec) prec

(* |f| (finite) to [prec + 1] significant digits: the digits and the decimal exponent *)
let sci_digits (f : float) (prec : int) : string * int =
  let v = to_q (Float.abs f) in
  if Q.equal v Q.zero then (String.make (prec + 1) '0', 0)
  else begin
    let e = ref (int_of_float (Float.floor (Float.log10 (Float.abs f)))) in
    while Q.gt (scale Q.one !e) v do decr e done;
    while Q.leq (scale Q.one (!e + 1)) v do incr e done;
    let n = round_half_even (scale v (prec - !e)) in
    if Z.equal n (pow10 (prec + 1)) then (Z.to_string (pow10 prec), !e + 1) else (Z.to_string n, !e)
  end

let sci_text (f : float) (prec : int) ~(alt : bool) =
  let d, e = sci_digits f prec in
  let m = if prec = 0 then (if alt then d ^ "." else d) else String.sub d 0 1 ^ "." ^ String.sub d 1 prec in
  Printf.sprintf "%se%c%02d" m (if e < 0 then '-' else '+') (abs e)

(* C's %g (and %#g with [alt]) of |f| *)
let g_text (f : float) (p : int) ~(alt : bool) =
  let p = if p = 0 then 1 else p in
  let _, x = sci_digits f (p - 1) in
  let strip s =
    if alt || not (String.contains s '.') then s
    else
      let n = ref (String.length s) in
      while !n > 0 && s.[!n - 1] = '0' do decr n done;
      if !n > 0 && s.[!n - 1] = '.' then decr n;
      String.sub s 0 !n in
  if x >= -4 && x < p then strip (fixed_digits f (p - 1 - x))
  else
    let t = sci_text f (p - 1) ~alt in
    let i = String.index t 'e' in
    strip (String.sub t 0 i) ^ String.sub t i (String.length t - i)

(* The shortest digits that read back as [f] (f finite, positive), and the decimal exponent of
   the first: 1234.5 is ("12345", 3). *)
let shortest (f : float) =
  let rec go p =
    let d, e = sci_digits f (p - 1) in
    let text = String.sub d 0 1 ^ "." ^ String.sub d 1 (p - 1) ^ "e" ^ string_of_int e in
    if p >= 17 || float_of_string text = f then (d, e) else go (p + 1) in
  let digits, exp = go 1 in
  let n = ref (String.length digits) in
  while !n > 1 && digits.[!n - 1] = '0' do decr n done;
  (String.sub digits 0 !n, exp)

(* repr() of a float: the shortest digits, in positional notation for exponents in [-4, 16),
   else scientific (CPython's float_repr_style 'short', format code 'r'). *)
let float_repr_s (f : float) =
  if Float.is_nan f then "nan"
  else if f = Float.infinity then "inf"
  else if f = Float.neg_infinity then "-inf"
  else if f = 0.0 then (if 1.0 /. f < 0.0 then "-0.0" else "0.0")
  else
    let neg = f < 0.0 in
    let digits, e = shortest (Float.abs f) in
    let nd = String.length digits in
    let body =
      if e < -4 || e >= 16 then
        let m = if nd = 1 then digits else String.sub digits 0 1 ^ "." ^ String.sub digits 1 (nd - 1) in
        Printf.sprintf "%se%c%02d" m (if e < 0 then '-' else '+') (abs e)
      else if e < 0 then "0." ^ String.make (-e - 1) '0' ^ digits
      else if nd <= e + 1 then digits ^ String.make (e + 1 - nd) '0' ^ ".0"
      else String.sub digits 0 (e + 1) ^ "." ^ String.sub digits (e + 1) (nd - e - 1) in
    (if neg then "-" else "") ^ body

let float_parse (s : int list) : float option =
  let s = String.trim (utf_8 s) in
  let l = String.lowercase_ascii s in
  let unsigned, sign = match l with
    | "" -> ("", 1.0)
    | _ when l.[0] = '-' -> (String.sub l 1 (String.length l - 1), -1.0)
    | _ when l.[0] = '+' -> (String.sub l 1 (String.length l - 1), 1.0)
    | _ -> (l, 1.0) in
  match unsigned with
  | "inf" | "infinity" -> Some (sign *. Float.infinity)
  | "nan" -> Some Float.nan
  | "" -> None
  | u ->
    let ok_chars = String.for_all (fun c -> (c >= '0' && c <= '9') || c = '.' || c = 'e' || c = '+' || c = '-' || c = '_') u in
    let digit_first = (u.[0] >= '0' && u.[0] <= '9') || u.[0] = '.' in
    (* an underscore only between digits *)
    let rec unders i =
      i >= String.length u
      || ((u.[i] <> '_' || (i > 0 && i + 1 < String.length u
                            && u.[i - 1] >= '0' && u.[i - 1] <= '9' && u.[i + 1] >= '0' && u.[i + 1] <= '9'))
          && unders (i + 1)) in
    if ok_chars && digit_first && unders 0 && String.exists (fun c -> c >= '0' && c <= '9') u then
      match float_of_string_opt (String.concat "" (String.split_on_char '_' u)) with
      | Some f -> Some (sign *. f)
      | None -> None
    else None

let float_trunc (f : float) : Z.t option = if Float.is_finite f then Some (Z.of_float (Float.trunc f)) else None

(* round-half-even to an integral float *)
let round_even (x : float) =
  let r = Float.round x in
  if Float.abs (x -. Float.trunc x) = 0.5 then 2.0 *. Float.round (x /. 2.0) else r

let float_divmod (vx : float) (wx : float) =
  let md = Float.rem vx wx in
  let dv = (vx -. md) /. wx in
  let md, dv =
    if md <> 0.0 then (if (wx < 0.0) <> (md < 0.0) then (md +. wx, dv -. 1.0) else (md, dv))
    else (Float.copy_sign 0.0 wx, dv) in
  let fd =
    if dv <> 0.0 then (let fd = Float.floor dv in if dv -. fd > 0.5 then fd +. 1.0 else fd)
    else Float.copy_sign 0.0 (vx /. wx) in
  (fd, md)

let finite_or_none inputs r =
  if Float.is_finite r || not (List.for_all Float.is_finite inputs) then Some r else None

let domain f x = if Float.is_nan (f x) && not (Float.is_nan x) then None else Some (f x)

(* The float operations by number (Prims.v's [float_op]): 0 //, 1 %, 2 **, 3 round(), 4
   round(x, n), then math's functions. *)
let float_op (n : int) (xs : float list) : float option =
  match (n, xs) with
  | 0, [ x; y ] -> Some (fst (float_divmod x y))
  | 1, [ x; y ] -> Some (snd (float_divmod x y))
  | 2, [ x; y ] ->
    let r = Float.pow x y in
    if Float.is_nan r && x < 0.0 then None else finite_or_none [ x; y ] r
  | 3, [ x ] -> Some (round_even x)
  | 4, [ x; nd ] ->
    let nd = int_of_float nd in
    if not (Float.is_finite x) then Some x
    else if nd >= 0 then
      if nd > 320 then Some x else Some (Float.copy_sign (float_of_string (fixed_digits x nd)) x)
    else
      let p = Float.pow 10.0 (float_of_int (-nd)) in
      let y = round_even (x /. p) *. p in
      Some (if y = 0.0 then Float.copy_sign 0.0 x else y)
  | 5, [ x ] -> if x < 0.0 then None else Some (Float.sqrt x)
  | 6, [ x ] -> finite_or_none [ x ] (Float.exp x)
  | 7, [ x ] -> if x <= 0.0 then None else Some (Float.log x)
  | 8, [ x ] -> domain Float.sin x
  | 9, [ x ] -> domain Float.cos x
  | 10, [ x ] -> domain Float.tan x
  | 11, [ x ] -> Some (Float.atan x)
  | 12, [ y; x ] -> Some (Float.atan2 y x)
  | 13, [ x; b ] -> if x <= 0.0 || b <= 0.0 || b = 1.0 then None else Some (Float.log x /. Float.log b)
  | 14, [ x ] -> Some (Float.abs x)
  | 15, [ x ] -> Some (Float.floor x)
  | 16, [ x ] -> Some (Float.ceil x)
  | 17, [ x; y ] -> Some (Float.hypot x y)
  | 18, [ x ] -> if x <= 0.0 then None else Some (Float.log10 x)
  | 19, [ x ] -> if x <= 0.0 then None else Some (Float.log2 x)
  | 20, [ x ] -> if x < -1.0 || x > 1.0 then None else Some (Float.asin x)
  | 21, [ x ] -> if x < -1.0 || x > 1.0 then None else Some (Float.acos x)
  | 22, [ x ] -> Some (Float.trunc x)
  | 23, [ x; y ] -> if y = 0.0 then None else Some (Float.rem x y)  (* math.fmod *)
  | 24, [ x; y ] -> Some (Float.copy_sign x y)
  | 25, [ x; y ] -> finite_or_none [ x; y ] (Float.pow x y)  (* math.pow *)
  | 26, [ x; k ] -> finite_or_none [ x ] (Float.ldexp x (int_of_float k))
  | _ -> None

let float_ops =
  [ ("sqrt", 5); ("exp", 6); ("log", 7); ("sin", 8); ("cos", 9); ("tan", 10); ("atan", 11); ("atan2", 12);
    ("fabs", 14); ("hypot", 17); ("log10", 18); ("log2", 19); ("asin", 20); ("acos", 21); ("fmod", 23);
    ("copysign", 24); ("pow", 25) ]

(* -- strs ----------------------------------------------------------------------------- *)

let upper1 c =
  if (c >= 0x61 && c <= 0x7a) || (c >= 0xe0 && c <= 0xfe && c <> 0xf7) || (c >= 0x3b1 && c <= 0x3c9 && c <> 0x3c2)
     || (c >= 0x430 && c <= 0x44f) then c - 32
  else if c >= 0x450 && c <= 0x45f then c - 80
  else if c = 0x3c2 then 0x3a3
  else if c = 0xff then 0x178
  else c

let lower1 c =
  if (c >= 0x41 && c <= 0x5a) || (c >= 0xc0 && c <= 0xde && c <> 0xd7) || (c >= 0x391 && c <= 0x3a9 && c <> 0x3a2)
     || (c >= 0x410 && c <= 0x42f) then c + 32
  else if c >= 0x400 && c <= 0x40f then c + 80
  else if c = 0x178 then 0xff
  else c

let is_upper c = lower1 c <> c
let is_lower c = upper1 c <> c || c = 0xdf
let is_alpha c = is_upper c || is_lower c || (c >= 0xaa && (c = 0xaa || c = 0xba || (c >= 0x4e00 && c <= 0x9fff) || (c >= 0x3040 && c <= 0x30ff)))
let is_digit c = (c >= 0x30 && c <= 0x39) || (c >= 0x660 && c <= 0x669) || (c >= 0xff10 && c <= 0xff19)
let is_numeric c = is_digit c || c = 0xb2 || c = 0xb3 || c = 0xb9 || (c >= 0xbc && c <= 0xbe) || (c >= 0x2160 && c <= 0x2188)
let is_space c = c = 32 || (c >= 9 && c <= 13) || (c >= 0x1c && c <= 0x1f) || c = 0x85 || c = 0xa0 || c = 0x3000 || (c >= 0x2000 && c <= 0x200a) || c = 0x2028 || c = 0x2029
let is_printable c = not ((c < 0x20) || (c >= 0x7f && c <= 0xa0) || c = 0xad || c = 0x2028 || c = 0x2029 || (c >= 0xd800 && c <= 0xdfff))

let upper s = List.concat_map (fun c -> if c = 0xdf then [ 0x53; 0x53 ] else [ upper1 c ]) s
let lower s = List.map lower1 s

let title s =
  let _, r = List.fold_left (fun (prev, acc) c ->
      let c' = if prev then lower1 c else upper1 c in
      (is_alpha c, List.rev_append (if (not prev) && c = 0xdf then [ 0x53; 0x73 ] else [ c' ]) acc)) (false, []) s in
  List.rev r

let istitle s =
  let ok, cased, _ = List.fold_left (fun (ok, cased, prev) c ->
      if is_upper c then (ok && not prev, true, true)
      else if is_lower c then (ok && prev, true, true)
      else (ok, cased, false)) (true, false, false) s in
  ok && cased

let repr_str (s : int list) =
  let has c = List.mem c s in
  let q = if has 39 && not (has 34) then 34 else 39 in
  let b = Buffer.create 16 in
  Buffer.add_char b (Char.chr q);
  List.iter (fun c ->
      if c = q || c = 92 then (Buffer.add_char b '\\'; Buffer.add_char b (Char.chr c))
      else if c = 10 then Buffer.add_string b "\\n"
      else if c = 13 then Buffer.add_string b "\\r"
      else if c = 9 then Buffer.add_string b "\\t"
      else if not (is_printable c) then
        Buffer.add_string b (if c < 0x100 then Printf.sprintf "\\x%02x" c else if c < 0x10000 then Printf.sprintf "\\u%04x" c else Printf.sprintf "\\U%08x" c)
      else Buffer.add_utf_8_uchar b (Uchar.of_int c)) s;
  Buffer.add_char b (Char.chr q);
  cps (Buffer.contents b)

let flag b = if b then [ 1 ] else []
let nonempty_all p s = s <> [] && List.for_all p s

let rec starts p s = match (p, s) with [], _ -> true | a :: p', b :: s' -> a = b && starts p' s' | _ -> false

let expandtabs s n =
  let col = ref 0 in
  List.concat_map (fun c ->
      if c = 9 then (let k = if n > 0 then n - (!col mod n) else 0 in col := !col + k; List.init k (fun _ -> 32))
      else (if c = 10 || c = 13 then col := 0 else incr col; [ c ])) s

let is_ident s =
  match s with
  | [] -> false
  | c :: r ->
    (c = 95 || is_alpha c || c > 0x7f) && List.for_all (fun c -> c = 95 || is_alpha c || is_digit c || c > 0x7f) r

(* The str operations by number (Prims.v's [str_op]); the predicates give "" for False and a
   nonempty str for True (the translation takes the truth of it). *)
let str_op (n : int) (args : int list list) : int list option =
  match (n, args) with
  | 0, [ s ] -> Some (repr_str s)
  | 1, [ s ] -> Some (upper s)
  | 2, [ s ] -> Some (lower s)
  | 3, [ s ] -> Some (match s with [] -> [] | c :: r -> upper [ c ] @ lower r)
  | 4, [ s ] -> Some (title s)
  | 5, [ s ] -> Some (List.map (fun c -> if is_upper c then lower1 c else upper1 c) s)
  | 6, [ s ] -> Some (List.concat_map (fun c -> if c = 0xdf then [ 0x73; 0x73 ] else [ lower1 c ]) s)
  | 7, [ s ] -> Some (expandtabs s 8)
  | 7, [ s; k ] -> Some (expandtabs s (int_of_string (utf_8 k)))
  | 8, [ s; p ] -> Some (if starts p s then List.filteri (fun i _ -> i >= List.length p) s else s)
  | 9, [ s; p ] ->
    let rs = List.rev s and rp = List.rev p in
    Some (if starts rp rs then List.rev (List.filteri (fun i _ -> i >= List.length p) rs) else s)
  | 12, [ s ] -> Some (flag (nonempty_all is_digit s))
  | 13, [ s ] -> Some (flag (nonempty_all is_digit s))
  | 14, [ s ] -> Some (flag (nonempty_all is_numeric s))
  | 15, [ s ] -> Some (flag (nonempty_all is_alpha s))
  | 16, [ s ] -> Some (flag (nonempty_all (fun c -> is_alpha c || is_numeric c) s))
  | 17, [ s ] -> Some (flag (List.exists is_upper s && not (List.exists (fun c -> is_lower c) s)))
  | 18, [ s ] -> Some (flag (List.exists is_lower s && not (List.exists is_upper s)))
  | 19, [ s ] -> Some (flag (istitle s))
  | 20, [ s ] -> Some (flag (List.for_all is_printable s))
  | 21, [ s ] -> Some (flag (is_ident s))
  | 22, [ s ] -> Some (flag (nonempty_all is_space s))
  | 23, [ s ] -> Some (flag (List.for_all (fun c -> c < 128) s))
  | 24, [ s ] -> (* ascii() of a str *)
    let r = repr_str s in
    Some (List.concat_map (fun c ->
        if c < 128 then [ c ]
        else cps (if c < 0x100 then Printf.sprintf "\\x%02x" c else if c < 0x10000 then Printf.sprintf "\\u%04x" c else Printf.sprintf "\\U%08x" c)) r)
  | _ -> None

let str_ops =
  [ ("upper", 1); ("lower", 2); ("capitalize", 3); ("title", 4); ("swapcase", 5); ("casefold", 6); ("expandtabs", 7);
    ("removeprefix", 8); ("removesuffix", 9); ("isdigit", 12); ("isdecimal", 13); ("isnumeric", 14); ("isalpha", 15);
    ("isalnum", 16); ("isupper", 17); ("islower", 18); ("istitle", 19); ("isprintable", 20); ("isidentifier", 21);
    ("isspace", 22); ("isascii", 23) ]

(* -- format specifications ------------------------------------------------------------ *)

type spec = {
  fill : string; align : char option; sign : char; zero : bool; alt : bool; width : int;
  group : char option; prec : int option; typ : char option;
}

let parse_spec (s : string) : spec option =
  let n = String.length s in
  let i = ref 0 in
  let peek k = if !i + k < n then Some s.[!i + k] else None in
  let is_align c = c = '<' || c = '>' || c = '^' || c = '=' in
  (* the fill may be any character, possibly several bytes long *)
  let fill, align =
    if n > 0 then
      let d = String.get_utf_8_uchar s 0 in
      let l = Uchar.utf_decode_length d in
      if l < n && is_align s.[l] then (let f = String.sub s 0 l in i := l + 1; (f, Some s.[l]))
      else if is_align s.[0] then (incr i; (" ", Some s.[0]))
      else (" ", None)
    else (" ", None) in
  let sign = match peek 0 with Some ('+' | '-' | ' ' as c) -> incr i; c | _ -> '-' in
  if peek 0 = Some 'z' then incr i;
  let alt = peek 0 = Some '#' in
  if alt then incr i;
  let zero = peek 0 = Some '0' in
  if zero then incr i;
  let num () =
    let st = !i in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do incr i done;
    if !i > st then Some (Option.value (int_of_string_opt (String.sub s st (!i - st))) ~default:max_int) else None in
  let width = Option.value (num ()) ~default:0 in
  let group = match peek 0 with Some (',' | '_' as c) -> incr i; Some c | _ -> None in
  let prec = if peek 0 = Some '.' then (incr i; match num () with Some p -> Some (Some p) | None -> None) else Some None in
  match prec with
  | None -> None
  | Some prec ->
    let typ = if !i < n then (let c = s.[!i] in incr i; Some c) else None in
    if !i <> n then None else Some { fill; align; sign; zero; alt; width; group; prec; typ }

let utf8_len s = List.length (code_points s)

let pad sp ~default_align ~(sign : string) (body : string) =
  let fill, align = if sp.zero && sp.align = None then ("0", '=') else (sp.fill, Option.value sp.align ~default:default_align) in
  let len = utf8_len sign + utf8_len body in
  let k = max 0 (sp.width - len) in
  let rep m = String.concat "" (List.init m (fun _ -> fill)) in
  match align with
  | '<' -> sign ^ body ^ rep k
  | '>' -> rep k ^ sign ^ body
  | '^' -> rep (k / 2) ^ sign ^ body ^ rep (k - k / 2)
  | _ -> sign ^ rep k ^ body

let group_digits (sep : char) (every : int) (digits : string) =
  let n = String.length digits in
  let b = Buffer.create (n + n / every) in
  String.iteri (fun i c -> if i > 0 && (n - i) mod every = 0 then Buffer.add_char b sep; Buffer.add_char b c) digits;
  Buffer.contents b

(* the integer part of a number's text grouped *)
let group_int sp every (body : string) =
  match sp.group with
  | None -> body
  | Some g ->
    let n = String.length body in
    let j = ref 0 in
    while !j < n && ((body.[!j] >= '0' && body.[!j] <= '9') || (every = 4 && ((body.[!j] >= 'a' && body.[!j] <= 'f') || (body.[!j] >= 'A' && body.[!j] <= 'F')))) do incr j done;
    group_digits g every (String.sub body 0 !j) ^ String.sub body !j (n - !j)

let sign_text sp neg = if neg then "-" else match sp.sign with '+' -> "+" | ' ' -> " " | _ -> ""

let float_body sp typ (x : float) =
  let ax = Float.abs x in
  if Float.is_nan x then (match typ with 'E' | 'F' | 'G' -> "NAN" | _ -> "nan")
  else if not (Float.is_finite ax) then (match typ with 'E' | 'F' | 'G' -> "INF" | _ -> "inf")
  else
    let p = Option.value sp.prec ~default:6 in
    match typ with
    | 'e' | 'E' ->
      let s = sci_text ax p ~alt:sp.alt in
      if typ = 'E' then String.uppercase_ascii s else s
    | 'f' | 'F' | '%' ->
      let s = if typ = '%' then (let q = Q.mul (to_q ax) (Q.of_int 100) in
                                 let n = round_half_even (scale q p) in
                                 let t = Z.to_string n in
                                 let t = if String.length t <= p then String.make (p + 1 - String.length t) '0' ^ t else t in
                                 if p = 0 then t else String.sub t 0 (String.length t - p) ^ "." ^ String.sub t (String.length t - p) p)
        else fixed_digits ax p in
      let s = if sp.alt && p = 0 then s ^ "." else s in
      if typ = '%' then s ^ "%" else s
    | 'g' | 'G' | 'n' ->
      let p = if p = 0 then 1 else p in
      let s = g_text ax p ~alt:sp.alt in
      if typ = 'G' then String.uppercase_ascii s else s
    | _ -> (* no type: repr, or 'g' with at least one digit after the point *)
      (match sp.prec with
       | None -> float_repr_s ax
       | Some p ->
         let p = if p = 0 then 1 else p in
         let s = g_text ax p ~alt:false in
         if String.contains s '.' || String.contains s 'e' || String.contains s 'n' || String.contains s 'i' then s else s ^ ".0")

let fmt_float_s sp (x : float) =
  match sp.typ with
  | Some ('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%' | 'n') | None ->
    let typ = Option.value sp.typ ~default:'r' in
    let neg = x < 0.0 || (x = 0.0 && 1.0 /. x < 0.0) in
    let body = group_int sp 3 (float_body sp typ x) in
    Some (pad sp ~default_align:'>' ~sign:(sign_text sp neg) body)
  | _ -> None

let fmt_int_s sp (n : Z.t) =
  match sp.typ with
  | Some ('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%') -> if sp.prec = None && sp.typ = None then None else fmt_float_s sp (Z.to_float n)
  | _ when sp.prec <> None -> None
  | Some 'c' -> if sp.sign <> '-' then None else Some (pad sp ~default_align:'<' ~sign:"" (utf_8 [ Z.to_int n ]))
  | Some ('d' | 'n' | 'b' | 'o' | 'x' | 'X') | None ->
    let typ = Option.value sp.typ ~default:'d' in
    let neg = Z.sign n < 0 in
    let a = Z.abs n in
    let digits, prefix, every = match typ with
      | 'b' -> (Z.format "%b" a, "0b", 4)
      | 'o' -> (Z.format "%o" a, "0o", 4)
      | 'x' -> (Z.format "%x" a, "0x", 4)
      | 'X' -> (Z.format "%X" a, "0X", 4)
      | _ -> (Z.to_string a, "", 3) in
    let body = group_int sp every digits in
    Some (pad sp ~default_align:'>' ~sign:(sign_text sp neg ^ (if sp.alt then prefix else "")) body)
  | _ -> None

let fmt_str_s sp (s : string) =
  match sp.typ with
  | Some 's' | None ->
    if sp.sign <> '-' || sp.align = Some '=' || sp.alt || sp.group <> None then None
    else
      let s = match sp.prec with Some p -> utf_8 (List.filteri (fun i _ -> i < p) (code_points s)) | None -> s in
      let sp = if sp.zero && sp.align = None then { sp with zero = false; fill = "0"; align = Some '<' } else sp in
      Some (pad sp ~default_align:'<' ~sign:"" s)
  | _ -> None

let fmt_with f spec x = match parse_spec (utf_8 spec) with Some sp -> Option.map cps (f sp x) | None -> None

let exc_names = Array.of_list (List.map fst Semantic.Exceptions.classes)
let bname n = if n < Array.length exc_names then cps exc_names.(n) else cps "Exception"

(* An int as the nearest float, ties to even. *)
let float_of_z (n : Z.t) =
  let a = Z.abs n in
  let nb = Z.numbits a in
  if nb <= 53 then Z.to_float n
  else
    let s = nb - 54 in
    let top = Z.shift_right a s in
    let sticky = s > 0 && not (Z.equal (Z.extract a 0 s) Z.zero) in
    let m = Z.shift_right top 1 in
    let half = Z.testbit top 0 in
    let m = if half && (sticky || Z.testbit m 0) then Z.succ m else m in
    let f = Float.ldexp (Z.to_float m) (s + 1) in
    if Z.sign n < 0 then -.f else f

let runtime : F.runtime =
  { F.float_repr = (fun f -> cps (float_repr_s f));
    float_of_z;
    float_parse;
    float_trunc;
    float_op;
    str_op;
    bname;
    fmt_int = fmt_with fmt_int_s;
    fmt_float = fmt_with fmt_float_s;
    fmt_str = (fun spec s -> fmt_with fmt_str_s spec (utf_8 s)) }
