(* SPDX-License-Identifier: MIT AND PSF-2.0 *)
(* The runtime operations the verified interpreter takes as given (Syntax.v, [runtime]): float
   text and arithmetic as CPython does them, str operations that need Unicode's tables, and
   format specifications. The proofs hold whatever these do; the corpus tests compare the
   interpreter's output with CPython's. Strings are lists of code points. *)

module F = Formal_hir

let code_points (s : string) : int list =
  (* the lexer's generalized UTF-8: a lone surrogate (\udc80) is its own three bytes, kept *)
  let n = String.length s in
  let b k = Char.code s.[k] in
  let rec go i acc =
    if i >= n then List.rev acc
    else
      let c = b i in
      let len = if c < 0x80 then 1 else if c < 0xE0 then 2 else if c < 0xF0 then 3 else 4 in
      if i + len > n || (len > 1 && c < 0xC0) then go (i + 1) (0xFFFD :: acc)
      else
        let v = match len with
          | 1 -> c
          | 2 -> ((c land 0x1F) lsl 6) lor (b (i + 1) land 0x3F)
          | 3 -> ((c land 0x0F) lsl 12) lor ((b (i + 1) land 0x3F) lsl 6) lor (b (i + 2) land 0x3F)
          | _ -> ((c land 0x07) lsl 18) lor ((b (i + 1) land 0x3F) lsl 12) lor ((b (i + 2) land 0x3F) lsl 6) lor (b (i + 3) land 0x3F) in
        go (i + len) (v :: acc) in
  go 0 []

let utf_8 (cps : int list) : string =
  (* generalized UTF-8: a surrogate as three bytes, as the lexer writes it *)
  let b = Buffer.create 16 in
  let add c = Buffer.add_char b (Char.chr c) in
  List.iter (fun c ->
      if c < 0x80 then add c
      else if c < 0x800 then (add (0xC0 lor (c lsr 6)); add (0x80 lor (c land 0x3F)))
      else if c < 0x10000 then (add (0xE0 lor (c lsr 12)); add (0x80 lor ((c lsr 6) land 0x3F)); add (0x80 lor (c land 0x3F)))
      else (add (0xF0 lor (c lsr 18)); add (0x80 lor ((c lsr 12) land 0x3F)); add (0x80 lor ((c lsr 6) land 0x3F)); add (0x80 lor (c land 0x3F)))) cps;
  Buffer.contents b

(* what print writes: a lone surrogate is CPython's UnicodeEncodeError there *)
let utf_8_out (cps : int list) : string =
  if List.exists (fun c -> c >= 0xD800 && c <= 0xDFFF) cps then invalid_arg "not a Unicode scalar value" else utf_8 cps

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
let rec g_text ?hi (f : float) (p : int) ~(alt : bool) =
  let p = if p = 0 then 1 else p in
  let hi = Option.value hi ~default:p in
  let _, x = sci_digits f (p - 1) in
  let strip s =
    if alt || not (String.contains s '.') then s
    else
      let n = ref (String.length s) in
      while !n > 0 && s.[!n - 1] = '0' do decr n done;
      if !n > 0 && s.[!n - 1] = '.' then decr n;
      String.sub s 0 !n in
  if x >= -4 && x < hi then strip (fixed_digits f (p - 1 - x))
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

(* CPython's math_1: a nan from a number is a domain error, an infinity from a finite number a
   range error (where the function can overflow) or a domain error *)
let math_1 ~overflow f x =
  let r = f x in
  if Float.is_nan r && not (Float.is_nan x) then None
  else if Float.is_infinite r && Float.is_finite x then None
  else Some r

(* The float operations by number (Prims.v's [float_op]): 0 //, 1 %, 2 **, 3 round(), 4
   round(x, n), then math's functions. *)
(* math.nextafter with steps (CPython's math_nextafter_impl): the steps as a distance in the
   floats' bit patterns, unsigned *)
let nextafter_steps x y (steps : int64) =
  if steps = 0L then x
  else if Float.is_nan x then x
  else if Float.is_nan y then y
  else
    let ux = Int64.bits_of_float x and uy = Int64.bits_of_float y in
    if ux = uy then x
    else
      let sign = Int64.min_int in
      let ax = Int64.logand ux Int64.max_int and ay = Int64.logand uy Int64.max_int in
      let ule a b = Int64.unsigned_compare a b <= 0 and ult a b = Int64.unsigned_compare a b < 0 in
      if Int64.logand (Int64.logxor ux uy) sign <> 0L then
        if ule (Int64.add ax ay) steps then y
        else if ult ax steps then Int64.float_of_bits (Int64.logor (Int64.logand uy sign) (Int64.sub steps ax))
        else Int64.float_of_bits (Int64.sub ux steps)
      else if Int64.unsigned_compare ax ay > 0 then
        if ule steps (Int64.sub ax ay) then Int64.float_of_bits (Int64.sub ux steps) else y
      else if ule steps (Int64.sub ay ax) then Int64.float_of_bits (Int64.add ux steps) else y

(* math's vector_norm (CPython's, with its DoubleLength, dl_mul and dl_fast_sum): the maximum
   and whether a nan was met given by the caller (math.py's hypot and dist) *)
let rec vector_norm (vec : float array) mx found_nan =
  let n = Array.length vec in
  if Float.abs mx = Float.infinity then mx
  else if found_nan then Float.nan
  else if mx = 0.0 || n <= 1 then mx
  else
    let _, max_e = Float.frexp mx in
    if max_e < -1023 then begin
      let dbl_min = 2.2250738585072014e-308 in
      dbl_min *. vector_norm (Array.map (fun x -> x /. dbl_min) vec) (mx /. dbl_min) found_nan
    end else begin
      let scale = Float.ldexp 1.0 (- max_e) in
      let dl_mul x y = let z = x *. y in (z, Float.fma x y (-. z)) in
      let dl_fast_sum a b = let x = a +. b in let z = x -. a in (x, b -. z) in
      let csum = ref 1.0 and frac1 = ref 0.0 and frac2 = ref 0.0 in
      Array.iter (fun x ->
          let x = x *. scale in
          let hi, lo = dl_mul x x in
          let shi, slo = dl_fast_sum !csum hi in
          csum := shi; frac1 := !frac1 +. lo; frac2 := !frac2 +. slo) vec;
      let h = Float.sqrt (!csum -. 1.0 +. (!frac1 +. !frac2)) in
      let hi, lo = dl_mul (-. h) h in
      let shi, slo = dl_fast_sum !csum hi in
      csum := shi; frac1 := !frac1 +. lo; frac2 := !frac2 +. slo;
      let x = !csum -. 1.0 +. (!frac1 +. !frac2) in
      let h = h +. x /. (2.0 *. h) in
      h /. scale
    end

let m_remainder x y =
  if Float.is_nan x then Some x
  else if Float.is_nan y then Some y
  else if Float.is_infinite x then None
  else if Float.is_infinite y then Some x
  else if y = 0.0 then None
  else
    let absx = Float.abs x and absy = Float.abs y in
    let m = Float.rem absx absy in
    let c = absy -. m in
    let r = if m < c then m else if m > c then -. c else m -. 2.0 *. Float.rem (0.5 *. (absx -. m)) absy in
    Some (Float.copy_sign 1.0 x *. r)

(* math.lgamma: CPython's m_lgamma (Lanczos' approximation, the reflection formula for a
   negative x); None at a pole (a nonpositive integer) and where the result overflows *)
let lanczos_g = 6.024680040776729583740234375
let lanczos_num = [| 23531376880.410759688572007674451636754734846804940; 42919803642.649098768957899047001988850926355848959;
                     35711959237.355668049440185451547166705960488635843; 17921034426.037209699919755754458931112671403265390;
                     6039542586.3520280050642916443072979210699388420708; 1439720407.3117216736632230727949123939715485786772;
                     248874557.86205415651146038641322942321632125127801; 31426415.585400194380614231628318205362874684987640;
                     2876370.6289353724412254090516208496135991145378768; 186056.26539522349504029498971604569928220784236328;
                     8071.6720023658162106380029022722506138218516325024; 210.82427775157934587250973392071336271166969580291;
                     2.5066282746310002701649081771338373386264310793408 |]
let lanczos_den = [| 0.0; 39916800.0; 120543840.0; 150917976.0; 105258076.0; 45995730.0; 13339535.0; 2637558.0; 357423.0;
                     32670.0; 1925.0; 66.0; 1.0 |]
let lanczos_sum x =
  let num = ref 0.0 and den = ref 0.0 in
  if x < 5.0 then
    for i = 12 downto 0 do num := !num *. x +. lanczos_num.(i); den := !den *. x +. lanczos_den.(i) done
  else
    for i = 0 to 12 do num := !num /. x +. lanczos_num.(i); den := !den /. x +. lanczos_den.(i) done;
  !num /. !den
let m_pi = 3.141592653589793238462643383279502884197
let m_sinpi x =
  let y = Float.rem (Float.abs x) 2.0 in
  let n = int_of_float (Float.round (2.0 *. y)) in
  let r = match n with
    | 0 -> Float.sin (m_pi *. y)
    | 1 -> Float.cos (m_pi *. (y -. 0.5))
    | 2 -> Float.sin (m_pi *. (1.0 -. y))
    | 3 -> -. Float.cos (m_pi *. (y -. 1.5))
    | _ -> Float.sin (m_pi *. (y -. 2.0)) in
  Float.copy_sign 1.0 x *. r
(* math.gamma: CPython's m_tgamma; None at a pole, -inf, and where the result overflows *)
let gamma_integral = [| 1.0; 1.0; 2.0; 6.0; 24.0; 120.0; 720.0; 5040.0; 40320.0; 362880.0; 3628800.0; 39916800.0;
                        479001600.0; 6227020800.0; 87178291200.0; 1307674368000.0; 20922789888000.0; 355687428096000.0;
                        6402373705728000.0; 121645100408832000.0; 2432902008176640000.0; 51090942171709440000.0;
                        1124000727777607680000.0 |]
let lanczos_g_minus_half = 5.524680040776729583740234375
let m_tgamma x =
  if not (Float.is_finite x) then (if Float.is_nan x || x > 0.0 then Some x else None)
  else if x = 0.0 then None
  else if x = Float.floor x && x < 0.0 then None
  else if x = Float.floor x && x <= 23.0 then Some gamma_integral.(int_of_float x - 1)
  else
    let absx = Float.abs x in
    if absx < 1e-20 then (let r = 1.0 /. x in if Float.is_infinite r then None else Some r)
    else if absx > 200.0 then (if x < 0.0 then Some (0.0 /. m_sinpi x) else None)
    else begin
      let y = absx +. lanczos_g_minus_half in
      let z = if absx > lanczos_g_minus_half then (y -. absx) -. lanczos_g_minus_half else (y -. lanczos_g_minus_half) -. absx in
      let z = z *. lanczos_g /. y in
      let r =
        if x < 0.0 then begin
          let r = -. m_pi /. m_sinpi absx /. absx *. Float.exp y /. lanczos_sum absx in
          let r = r -. z *. r in
          if absx < 140.0 then r /. Float.pow y (absx -. 0.5)
          else let sp = Float.pow y (absx /. 2.0 -. 0.25) in r /. sp /. sp
        end else begin
          let r = lanczos_sum absx /. Float.exp y in
          let r = r +. z *. r in
          if absx < 140.0 then r *. Float.pow y (absx -. 0.5)
          else let sp = Float.pow y (absx /. 2.0 -. 0.25) in r *. sp *. sp
        end in
      if Float.is_infinite r then None else Some r
    end

let m_lgamma x =
  if not (Float.is_finite x) then (if Float.is_nan x then Some x else Some Float.infinity)
  else if x = Float.floor x && x <= 2.0 then (if x <= 0.0 then None else Some 0.0)
  else
    let absx = Float.abs x in
    if absx < 1e-20 then Some (-. Float.log absx)
    else begin
      let r = Float.log (lanczos_sum absx) -. lanczos_g in
      let r = r +. (absx -. 0.5) *. (Float.log (absx +. lanczos_g -. 0.5) -. 1.0) in
      let r = if x < 0.0 then 1.144729885849400174143427351353058711647 -. Float.log (Float.abs (m_sinpi absx)) -. Float.log absx -. r else r in
      if Float.is_infinite r then None else Some r
    end

let float_op (n : int) (xs : float list) : float option =
  match (n, xs) with
  | 0, [ x; y ] -> Some (fst (float_divmod x y))
  | 1, [ x; y ] -> Some (snd (float_divmod x y))
  | 2, [ x; y ] ->
    let r = Float.pow x y in
    (* a negative base to a finite non-integer power: CPython's complex result *)
    if Float.is_nan r && x < 0.0 && not (Float.is_nan y) then None else finite_or_none [ x; y ] r
  | 60, [ x; y ] -> Some (Float.pow x y)   (* x ** y unchecked: the interpreter tests for overflow itself *)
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
  | 23, [ x; y ] ->   (* math.fmod (CPython's math_fmod) *)
    let r = if Float.is_infinite y && Float.is_finite x then x else Float.rem x y in
    if Float.is_nan r && not (Float.is_nan x) && not (Float.is_nan y) then None else Some r
  | 24, [ x; y ] -> Some (Float.copy_sign x y)
  | 25, [ x; y ] -> finite_or_none [ x; y ] (Float.pow x y)  (* math.pow *)
  | 26, [ x; k ] -> finite_or_none [ x ] (Float.ldexp x (int_of_float k))
  | 27, [ x ] -> Some (Int32.float_of_bits (Int32.bits_of_float x))  (* f32(x): to the nearest float32 *)
  | 28, [ x; y; z ] -> Some (Float.fma x y z)  (* math.fma, its errors the caller's *)
  | 29, [ x; y; st ] -> Some (nextafter_steps x y (Int64.of_float st))   (* math.nextafter, steps < 2**53 *)
  | 32, [ x ] -> math_1 ~overflow:false Float.acosh x
  | 33, [ x ] -> math_1 ~overflow:false Float.asinh x
  | 34, [ x ] -> math_1 ~overflow:false Float.atanh x
  | 35, [ x ] -> math_1 ~overflow:false Float.cbrt x
  | 36, [ x ] -> math_1 ~overflow:true Float.cosh x
  | 37, [ x ] -> math_1 ~overflow:true Float.sinh x
  | 38, [ x ] -> math_1 ~overflow:false Float.tanh x
  | 39, [ x ] -> Some (Float.erf x)
  | 40, [ x ] -> Some (Float.erfc x)
  | 41, [ x ] -> math_1 ~overflow:true Float.exp2 x
  | 42, [ x ] -> math_1 ~overflow:true Float.expm1 x
  | 43, [ x ] -> math_1 ~overflow:false (fun x -> if x <= -1.0 then Float.nan else Float.log1p x) x
  | 44, [ x; y ] -> m_remainder x y
  | 45, [ x ] -> Some (if Float.is_finite x && x <> 0.0 then fst (Float.frexp x) else x)   (* frexp's mantissa *)
  | 46, [ x ] -> Some (if Float.is_finite x && x <> 0.0 then float_of_int (snd (Float.frexp x)) else 0.0)
  | 47, [ x ] -> Some (if Float.is_infinite x then Float.copy_sign 0.0 x else Float.copy_sign (fst (Float.modf x)) x)   (* modf's fraction *)
  | 48, [ x ] -> Some (if Float.is_infinite x then x else snd (Float.modf x))
  | 49, [ x ] -> m_lgamma x
  | 50, [ x ] -> m_tgamma x
  | 31, mx :: nan :: vec -> Some (vector_norm (Array.of_list vec) mx (nan <> 0.0))   (* hypot, dist *)
  | (51 | 52), xs ->   (* hypot of two and of three *)
    let vec = List.map Float.abs xs in
    Some (vector_norm (Array.of_list vec) (List.fold_left (fun m x -> if x > m then x else m) 0.0 vec) (List.exists Float.is_nan vec))
  | 30, [ x ] ->   (* math.ulp (CPython's math_ulp) *)
    if Float.is_nan x then Some x
    else
      let x = Float.abs x in
      if x = Float.infinity then Some x
      else
        let x2 = Float.succ x in
        if x2 = Float.infinity then Some (x -. Float.pred x) else Some (x2 -. x)
  | _ -> None

(* The error a float operation's None stands for (Prims.v's [float_err]): 1 ValueError, 2
   OverflowError, 4 ZeroDivisionError with the message; 3 where it is not modelled (a complex
   result, CPython's OverflowError with an errno) *)
let float_err (n : int) (xs : float list) : int * int list =
  let got m x = (1, cps (m ^ ", got " ^ float_repr_s x)) in
  let domain_err = (1, cps "math domain error") and range_err = (2, cps "math range error") in
  let math1 x r_ok = if Float.is_infinite r_ok && Float.is_finite x then range_err else domain_err in
  match (n, xs) with
  | 5, [ x ] -> got "expected a nonnegative input" x
  | (7 | 18 | 19), [ x ] -> got "expected a positive input" x
  | 13, [ x; b ] -> if x <= 0.0 || Float.is_nan x && false then got "expected a positive input" x
    else if b <= 0.0 then got "expected a positive input" b else if b = 1.0 then (4, cps "division by zero") else (3, [])
  | (8 | 9 | 10), [ x ] -> got "expected a finite input" x
  | (20 | 21), [ x ] -> got "expected a number in range from -1 up to 1" x
  | 32, [ x ] -> got "expected argument value not less than 1" x
  | 34, [ x ] -> got "expected a number between -1 and 1" x
  | 43, [ x ] -> got "expected argument value > -1" x
  | 49, [ x ] -> if x <= 0.0 && x = Float.floor x then got "expected a noninteger or positive integer" x else range_err
  | 50, [ x ] -> if (x <= 0.0 && x = Float.floor x) || x = Float.neg_infinity then got "expected a noninteger or positive integer" x else range_err
  | (36 | 37 | 41 | 42), [ x ] -> math1 x (match n with 36 -> Float.cosh x | 37 -> Float.sinh x | 41 -> Float.exp2 x | _ -> Float.expm1 x)
  | 6, [ x ] -> math1 x (Float.exp x)
  | (23 | 44), _ -> domain_err
  | 25, [ x; y ] -> if Float.is_nan (Float.pow x y) || x = 0.0 then domain_err else range_err
  | 26, _ -> range_err
  | _ -> (3, [])

let float_ops =
  [ ("sqrt", 5); ("exp", 6); ("log", 7); ("sin", 8); ("cos", 9); ("tan", 10); ("atan", 11); ("atan2", 12);
    ("fabs", 14); ("hypot", 17); ("log10", 18); ("log2", 19); ("asin", 20); ("acos", 21); ("fmod", 23);
    ("copysign", 24); ("pow", 25); ("acosh", 32); ("asinh", 33); ("atanh", 34); ("cbrt", 35); ("cosh", 36);
    ("sinh", 37); ("tanh", 38); ("erf", 39); ("erfc", 40); ("exp2", 41); ("expm1", 42); ("log1p", 43);
    ("remainder", 44); ("lgamma", 49); ("gamma", 50); ("frexp_mantissa", 45); ("modf_fraction", 47); ("modf_integer", 48);
    ("hypot2", 51); ("hypot3", 52) ]

(* -- strs ----------------------------------------------------------------------------- *)

(* Unicode's properties and case mappings, as CPython's (Unicode_tables, generated from its
   unicodedata) *)
let in_ranges (r : int array) c =
  let rec go lo hi =
    if lo > hi then false
    else
      let mid = (lo + hi) / 2 in
      if c < r.(2 * mid) then go lo (mid - 1) else if c > r.(2 * mid + 1) then go (mid + 1) hi else true in
  go 0 (Array.length r / 2 - 1)

let table (m : int array) =
  let t = Hashtbl.create 2048 in
  let i = ref 0 in
  while !i < Array.length m do
    let c = m.(!i) and n = m.(!i + 1) in
    Hashtbl.replace t c (Array.to_list (Array.sub m (!i + 2) n));
    i := !i + 2 + n
  done;
  t

let t_upper = lazy (table Unicode_tables.m_upper)
let t_lower = lazy (table Unicode_tables.m_lower)
let t_title = lazy (table Unicode_tables.m_title)
let t_fold = lazy (table Unicode_tables.m_fold)
let mapped t c = match Hashtbl.find_opt (Lazy.force t) c with Some l -> l | None -> [ c ]

let is_alpha = in_ranges Unicode_tables.r_alpha
let is_decimal = in_ranges Unicode_tables.r_decimal
let is_digit = in_ranges Unicode_tables.r_digit
let is_numeric = in_ranges Unicode_tables.r_numeric
let is_space = in_ranges Unicode_tables.r_space
let is_upper = in_ranges Unicode_tables.r_upper   (* CPython's UPPER flag (Uppercase) *)
let is_lower = in_ranges Unicode_tables.r_lower   (* its LOWER flag (Lowercase) *)
let is_titlecase = in_ranges Unicode_tables.r_title   (* its TITLE flag (category Lt) *)
let is_cased c = is_upper c || is_lower c || is_titlecase c
let is_case_ignorable = in_ranges Unicode_tables.r_case_ignorable
let is_xid_start = in_ranges Unicode_tables.r_xid_start
let is_xid_continue = in_ranges Unicode_tables.r_xid_continue

(* str.isprintable() and repr()'s escapes: the code points CPython 3.14 (Unicode 16.0) takes as not
   printable (categories Cc, Cf, Cs, Co, Cn, Zl, Zp and Zs but the space), as ranges; generated
   from unicodedata *)
let not_printable = [|
  (0x0, 0x1f); (0x7f, 0xa0); (0xad, 0xad); (0x378, 0x379); (0x380, 0x383); (0x38b, 0x38b);
  (0x38d, 0x38d); (0x3a2, 0x3a2); (0x530, 0x530); (0x557, 0x558); (0x58b, 0x58c); (0x590, 0x590);
  (0x5c8, 0x5cf); (0x5eb, 0x5ee); (0x5f5, 0x605); (0x61c, 0x61c); (0x6dd, 0x6dd); (0x70e, 0x70f);
  (0x74b, 0x74c); (0x7b2, 0x7bf); (0x7fb, 0x7fc); (0x82e, 0x82f); (0x83f, 0x83f); (0x85c, 0x85d);
  (0x85f, 0x85f); (0x86b, 0x86f); (0x88f, 0x896); (0x8e2, 0x8e2); (0x984, 0x984); (0x98d, 0x98e);
  (0x991, 0x992); (0x9a9, 0x9a9); (0x9b1, 0x9b1); (0x9b3, 0x9b5); (0x9ba, 0x9bb); (0x9c5, 0x9c6);
  (0x9c9, 0x9ca); (0x9cf, 0x9d6); (0x9d8, 0x9db); (0x9de, 0x9de); (0x9e4, 0x9e5); (0x9ff, 0xa00);
  (0xa04, 0xa04); (0xa0b, 0xa0e); (0xa11, 0xa12); (0xa29, 0xa29); (0xa31, 0xa31); (0xa34, 0xa34);
  (0xa37, 0xa37); (0xa3a, 0xa3b); (0xa3d, 0xa3d); (0xa43, 0xa46); (0xa49, 0xa4a); (0xa4e, 0xa50);
  (0xa52, 0xa58); (0xa5d, 0xa5d); (0xa5f, 0xa65); (0xa77, 0xa80); (0xa84, 0xa84); (0xa8e, 0xa8e);
  (0xa92, 0xa92); (0xaa9, 0xaa9); (0xab1, 0xab1); (0xab4, 0xab4); (0xaba, 0xabb); (0xac6, 0xac6);
  (0xaca, 0xaca); (0xace, 0xacf); (0xad1, 0xadf); (0xae4, 0xae5); (0xaf2, 0xaf8); (0xb00, 0xb00);
  (0xb04, 0xb04); (0xb0d, 0xb0e); (0xb11, 0xb12); (0xb29, 0xb29); (0xb31, 0xb31); (0xb34, 0xb34);
  (0xb3a, 0xb3b); (0xb45, 0xb46); (0xb49, 0xb4a); (0xb4e, 0xb54); (0xb58, 0xb5b); (0xb5e, 0xb5e);
  (0xb64, 0xb65); (0xb78, 0xb81); (0xb84, 0xb84); (0xb8b, 0xb8d); (0xb91, 0xb91); (0xb96, 0xb98);
  (0xb9b, 0xb9b); (0xb9d, 0xb9d); (0xba0, 0xba2); (0xba5, 0xba7); (0xbab, 0xbad); (0xbba, 0xbbd);
  (0xbc3, 0xbc5); (0xbc9, 0xbc9); (0xbce, 0xbcf); (0xbd1, 0xbd6); (0xbd8, 0xbe5); (0xbfb, 0xbff);
  (0xc0d, 0xc0d); (0xc11, 0xc11); (0xc29, 0xc29); (0xc3a, 0xc3b); (0xc45, 0xc45); (0xc49, 0xc49);
  (0xc4e, 0xc54); (0xc57, 0xc57); (0xc5b, 0xc5c); (0xc5e, 0xc5f); (0xc64, 0xc65); (0xc70, 0xc76);
  (0xc8d, 0xc8d); (0xc91, 0xc91); (0xca9, 0xca9); (0xcb4, 0xcb4); (0xcba, 0xcbb); (0xcc5, 0xcc5);
  (0xcc9, 0xcc9); (0xcce, 0xcd4); (0xcd7, 0xcdc); (0xcdf, 0xcdf); (0xce4, 0xce5); (0xcf0, 0xcf0);
  (0xcf4, 0xcff); (0xd0d, 0xd0d); (0xd11, 0xd11); (0xd45, 0xd45); (0xd49, 0xd49); (0xd50, 0xd53);
  (0xd64, 0xd65); (0xd80, 0xd80); (0xd84, 0xd84); (0xd97, 0xd99); (0xdb2, 0xdb2); (0xdbc, 0xdbc);
  (0xdbe, 0xdbf); (0xdc7, 0xdc9); (0xdcb, 0xdce); (0xdd5, 0xdd5); (0xdd7, 0xdd7); (0xde0, 0xde5);
  (0xdf0, 0xdf1); (0xdf5, 0xe00); (0xe3b, 0xe3e); (0xe5c, 0xe80); (0xe83, 0xe83); (0xe85, 0xe85);
  (0xe8b, 0xe8b); (0xea4, 0xea4); (0xea6, 0xea6); (0xebe, 0xebf); (0xec5, 0xec5); (0xec7, 0xec7);
  (0xecf, 0xecf); (0xeda, 0xedb); (0xee0, 0xeff); (0xf48, 0xf48); (0xf6d, 0xf70); (0xf98, 0xf98);
  (0xfbd, 0xfbd); (0xfcd, 0xfcd); (0xfdb, 0xfff); (0x10c6, 0x10c6); (0x10c8, 0x10cc);
  (0x10ce, 0x10cf); (0x1249, 0x1249); (0x124e, 0x124f); (0x1257, 0x1257); (0x1259, 0x1259);
  (0x125e, 0x125f); (0x1289, 0x1289); (0x128e, 0x128f); (0x12b1, 0x12b1); (0x12b6, 0x12b7);
  (0x12bf, 0x12bf); (0x12c1, 0x12c1); (0x12c6, 0x12c7); (0x12d7, 0x12d7); (0x1311, 0x1311);
  (0x1316, 0x1317); (0x135b, 0x135c); (0x137d, 0x137f); (0x139a, 0x139f); (0x13f6, 0x13f7);
  (0x13fe, 0x13ff); (0x1680, 0x1680); (0x169d, 0x169f); (0x16f9, 0x16ff); (0x1716, 0x171e);
  (0x1737, 0x173f); (0x1754, 0x175f); (0x176d, 0x176d); (0x1771, 0x1771); (0x1774, 0x177f);
  (0x17de, 0x17df); (0x17ea, 0x17ef); (0x17fa, 0x17ff); (0x180e, 0x180e); (0x181a, 0x181f);
  (0x1879, 0x187f); (0x18ab, 0x18af); (0x18f6, 0x18ff); (0x191f, 0x191f); (0x192c, 0x192f);
  (0x193c, 0x193f); (0x1941, 0x1943); (0x196e, 0x196f); (0x1975, 0x197f); (0x19ac, 0x19af);
  (0x19ca, 0x19cf); (0x19db, 0x19dd); (0x1a1c, 0x1a1d); (0x1a5f, 0x1a5f); (0x1a7d, 0x1a7e);
  (0x1a8a, 0x1a8f); (0x1a9a, 0x1a9f); (0x1aae, 0x1aaf); (0x1acf, 0x1aff); (0x1b4d, 0x1b4d);
  (0x1bf4, 0x1bfb); (0x1c38, 0x1c3a); (0x1c4a, 0x1c4c); (0x1c8b, 0x1c8f); (0x1cbb, 0x1cbc);
  (0x1cc8, 0x1ccf); (0x1cfb, 0x1cff); (0x1f16, 0x1f17); (0x1f1e, 0x1f1f); (0x1f46, 0x1f47);
  (0x1f4e, 0x1f4f); (0x1f58, 0x1f58); (0x1f5a, 0x1f5a); (0x1f5c, 0x1f5c); (0x1f5e, 0x1f5e);
  (0x1f7e, 0x1f7f); (0x1fb5, 0x1fb5); (0x1fc5, 0x1fc5); (0x1fd4, 0x1fd5); (0x1fdc, 0x1fdc);
  (0x1ff0, 0x1ff1); (0x1ff5, 0x1ff5); (0x1fff, 0x200f); (0x2028, 0x202f); (0x205f, 0x206f);
  (0x2072, 0x2073); (0x208f, 0x208f); (0x209d, 0x209f); (0x20c1, 0x20cf); (0x20f1, 0x20ff);
  (0x218c, 0x218f); (0x242a, 0x243f); (0x244b, 0x245f); (0x2b74, 0x2b75); (0x2b96, 0x2b96);
  (0x2cf4, 0x2cf8); (0x2d26, 0x2d26); (0x2d28, 0x2d2c); (0x2d2e, 0x2d2f); (0x2d68, 0x2d6e);
  (0x2d71, 0x2d7e); (0x2d97, 0x2d9f); (0x2da7, 0x2da7); (0x2daf, 0x2daf); (0x2db7, 0x2db7);
  (0x2dbf, 0x2dbf); (0x2dc7, 0x2dc7); (0x2dcf, 0x2dcf); (0x2dd7, 0x2dd7); (0x2ddf, 0x2ddf);
  (0x2e5e, 0x2e7f); (0x2e9a, 0x2e9a); (0x2ef4, 0x2eff); (0x2fd6, 0x2fef); (0x3000, 0x3000);
  (0x3040, 0x3040); (0x3097, 0x3098); (0x3100, 0x3104); (0x3130, 0x3130); (0x318f, 0x318f);
  (0x31e6, 0x31ee); (0x321f, 0x321f); (0xa48d, 0xa48f); (0xa4c7, 0xa4cf); (0xa62c, 0xa63f);
  (0xa6f8, 0xa6ff); (0xa7ce, 0xa7cf); (0xa7d2, 0xa7d2); (0xa7d4, 0xa7d4); (0xa7dd, 0xa7f1);
  (0xa82d, 0xa82f); (0xa83a, 0xa83f); (0xa878, 0xa87f); (0xa8c6, 0xa8cd); (0xa8da, 0xa8df);
  (0xa954, 0xa95e); (0xa97d, 0xa97f); (0xa9ce, 0xa9ce); (0xa9da, 0xa9dd); (0xa9ff, 0xa9ff);
  (0xaa37, 0xaa3f); (0xaa4e, 0xaa4f); (0xaa5a, 0xaa5b); (0xaac3, 0xaada); (0xaaf7, 0xab00);
  (0xab07, 0xab08); (0xab0f, 0xab10); (0xab17, 0xab1f); (0xab27, 0xab27); (0xab2f, 0xab2f);
  (0xab6c, 0xab6f); (0xabee, 0xabef); (0xabfa, 0xabff); (0xd7a4, 0xd7af); (0xd7c7, 0xd7ca);
  (0xd7fc, 0xf8ff); (0xfa6e, 0xfa6f); (0xfada, 0xfaff); (0xfb07, 0xfb12); (0xfb18, 0xfb1c);
  (0xfb37, 0xfb37); (0xfb3d, 0xfb3d); (0xfb3f, 0xfb3f); (0xfb42, 0xfb42); (0xfb45, 0xfb45);
  (0xfbc3, 0xfbd2); (0xfd90, 0xfd91); (0xfdc8, 0xfdce); (0xfdd0, 0xfdef); (0xfe1a, 0xfe1f);
  (0xfe53, 0xfe53); (0xfe67, 0xfe67); (0xfe6c, 0xfe6f); (0xfe75, 0xfe75); (0xfefd, 0xff00);
  (0xffbf, 0xffc1); (0xffc8, 0xffc9); (0xffd0, 0xffd1); (0xffd8, 0xffd9); (0xffdd, 0xffdf);
  (0xffe7, 0xffe7); (0xffef, 0xfffb); (0xfffe, 0xffff); (0x1000c, 0x1000c); (0x10027, 0x10027);
  (0x1003b, 0x1003b); (0x1003e, 0x1003e); (0x1004e, 0x1004f); (0x1005e, 0x1007f);
  (0x100fb, 0x100ff); (0x10103, 0x10106); (0x10134, 0x10136); (0x1018f, 0x1018f);
  (0x1019d, 0x1019f); (0x101a1, 0x101cf); (0x101fe, 0x1027f); (0x1029d, 0x1029f);
  (0x102d1, 0x102df); (0x102fc, 0x102ff); (0x10324, 0x1032c); (0x1034b, 0x1034f);
  (0x1037b, 0x1037f); (0x1039e, 0x1039e); (0x103c4, 0x103c7); (0x103d6, 0x103ff);
  (0x1049e, 0x1049f); (0x104aa, 0x104af); (0x104d4, 0x104d7); (0x104fc, 0x104ff);
  (0x10528, 0x1052f); (0x10564, 0x1056e); (0x1057b, 0x1057b); (0x1058b, 0x1058b);
  (0x10593, 0x10593); (0x10596, 0x10596); (0x105a2, 0x105a2); (0x105b2, 0x105b2);
  (0x105ba, 0x105ba); (0x105bd, 0x105bf); (0x105f4, 0x105ff); (0x10737, 0x1073f);
  (0x10756, 0x1075f); (0x10768, 0x1077f); (0x10786, 0x10786); (0x107b1, 0x107b1);
  (0x107bb, 0x107ff); (0x10806, 0x10807); (0x10809, 0x10809); (0x10836, 0x10836);
  (0x10839, 0x1083b); (0x1083d, 0x1083e); (0x10856, 0x10856); (0x1089f, 0x108a6);
  (0x108b0, 0x108df); (0x108f3, 0x108f3); (0x108f6, 0x108fa); (0x1091c, 0x1091e);
  (0x1093a, 0x1093e); (0x10940, 0x1097f); (0x109b8, 0x109bb); (0x109d0, 0x109d1);
  (0x10a04, 0x10a04); (0x10a07, 0x10a0b); (0x10a14, 0x10a14); (0x10a18, 0x10a18);
  (0x10a36, 0x10a37); (0x10a3b, 0x10a3e); (0x10a49, 0x10a4f); (0x10a59, 0x10a5f);
  (0x10aa0, 0x10abf); (0x10ae7, 0x10aea); (0x10af7, 0x10aff); (0x10b36, 0x10b38);
  (0x10b56, 0x10b57); (0x10b73, 0x10b77); (0x10b92, 0x10b98); (0x10b9d, 0x10ba8);
  (0x10bb0, 0x10bff); (0x10c49, 0x10c7f); (0x10cb3, 0x10cbf); (0x10cf3, 0x10cf9);
  (0x10d28, 0x10d2f); (0x10d3a, 0x10d3f); (0x10d66, 0x10d68); (0x10d86, 0x10d8d);
  (0x10d90, 0x10e5f); (0x10e7f, 0x10e7f); (0x10eaa, 0x10eaa); (0x10eae, 0x10eaf);
  (0x10eb2, 0x10ec1); (0x10ec5, 0x10efb); (0x10f28, 0x10f2f); (0x10f5a, 0x10f6f);
  (0x10f8a, 0x10faf); (0x10fcc, 0x10fdf); (0x10ff7, 0x10fff); (0x1104e, 0x11051);
  (0x11076, 0x1107e); (0x110bd, 0x110bd); (0x110c3, 0x110cf); (0x110e9, 0x110ef);
  (0x110fa, 0x110ff); (0x11135, 0x11135); (0x11148, 0x1114f); (0x11177, 0x1117f);
  (0x111e0, 0x111e0); (0x111f5, 0x111ff); (0x11212, 0x11212); (0x11242, 0x1127f);
  (0x11287, 0x11287); (0x11289, 0x11289); (0x1128e, 0x1128e); (0x1129e, 0x1129e);
  (0x112aa, 0x112af); (0x112eb, 0x112ef); (0x112fa, 0x112ff); (0x11304, 0x11304);
  (0x1130d, 0x1130e); (0x11311, 0x11312); (0x11329, 0x11329); (0x11331, 0x11331);
  (0x11334, 0x11334); (0x1133a, 0x1133a); (0x11345, 0x11346); (0x11349, 0x1134a);
  (0x1134e, 0x1134f); (0x11351, 0x11356); (0x11358, 0x1135c); (0x11364, 0x11365);
  (0x1136d, 0x1136f); (0x11375, 0x1137f); (0x1138a, 0x1138a); (0x1138c, 0x1138d);
  (0x1138f, 0x1138f); (0x113b6, 0x113b6); (0x113c1, 0x113c1); (0x113c3, 0x113c4);
  (0x113c6, 0x113c6); (0x113cb, 0x113cb); (0x113d6, 0x113d6); (0x113d9, 0x113e0);
  (0x113e3, 0x113ff); (0x1145c, 0x1145c); (0x11462, 0x1147f); (0x114c8, 0x114cf);
  (0x114da, 0x1157f); (0x115b6, 0x115b7); (0x115de, 0x115ff); (0x11645, 0x1164f);
  (0x1165a, 0x1165f); (0x1166d, 0x1167f); (0x116ba, 0x116bf); (0x116ca, 0x116cf);
  (0x116e4, 0x116ff); (0x1171b, 0x1171c); (0x1172c, 0x1172f); (0x11747, 0x117ff);
  (0x1183c, 0x1189f); (0x118f3, 0x118fe); (0x11907, 0x11908); (0x1190a, 0x1190b);
  (0x11914, 0x11914); (0x11917, 0x11917); (0x11936, 0x11936); (0x11939, 0x1193a);
  (0x11947, 0x1194f); (0x1195a, 0x1199f); (0x119a8, 0x119a9); (0x119d8, 0x119d9);
  (0x119e5, 0x119ff); (0x11a48, 0x11a4f); (0x11aa3, 0x11aaf); (0x11af9, 0x11aff);
  (0x11b0a, 0x11bbf); (0x11be2, 0x11bef); (0x11bfa, 0x11bff); (0x11c09, 0x11c09);
  (0x11c37, 0x11c37); (0x11c46, 0x11c4f); (0x11c6d, 0x11c6f); (0x11c90, 0x11c91);
  (0x11ca8, 0x11ca8); (0x11cb7, 0x11cff); (0x11d07, 0x11d07); (0x11d0a, 0x11d0a);
  (0x11d37, 0x11d39); (0x11d3b, 0x11d3b); (0x11d3e, 0x11d3e); (0x11d48, 0x11d4f);
  (0x11d5a, 0x11d5f); (0x11d66, 0x11d66); (0x11d69, 0x11d69); (0x11d8f, 0x11d8f);
  (0x11d92, 0x11d92); (0x11d99, 0x11d9f); (0x11daa, 0x11edf); (0x11ef9, 0x11eff);
  (0x11f11, 0x11f11); (0x11f3b, 0x11f3d); (0x11f5b, 0x11faf); (0x11fb1, 0x11fbf);
  (0x11ff2, 0x11ffe); (0x1239a, 0x123ff); (0x1246f, 0x1246f); (0x12475, 0x1247f);
  (0x12544, 0x12f8f); (0x12ff3, 0x12fff); (0x13430, 0x1343f); (0x13456, 0x1345f);
  (0x143fb, 0x143ff); (0x14647, 0x160ff); (0x1613a, 0x167ff); (0x16a39, 0x16a3f);
  (0x16a5f, 0x16a5f); (0x16a6a, 0x16a6d); (0x16abf, 0x16abf); (0x16aca, 0x16acf);
  (0x16aee, 0x16aef); (0x16af6, 0x16aff); (0x16b46, 0x16b4f); (0x16b5a, 0x16b5a);
  (0x16b62, 0x16b62); (0x16b78, 0x16b7c); (0x16b90, 0x16d3f); (0x16d7a, 0x16e3f);
  (0x16e9b, 0x16eff); (0x16f4b, 0x16f4e); (0x16f88, 0x16f8e); (0x16fa0, 0x16fdf);
  (0x16fe5, 0x16fef); (0x16ff2, 0x16fff); (0x187f8, 0x187ff); (0x18cd6, 0x18cfe);
  (0x18d09, 0x1afef); (0x1aff4, 0x1aff4); (0x1affc, 0x1affc); (0x1afff, 0x1afff);
  (0x1b123, 0x1b131); (0x1b133, 0x1b14f); (0x1b153, 0x1b154); (0x1b156, 0x1b163);
  (0x1b168, 0x1b16f); (0x1b2fc, 0x1bbff); (0x1bc6b, 0x1bc6f); (0x1bc7d, 0x1bc7f);
  (0x1bc89, 0x1bc8f); (0x1bc9a, 0x1bc9b); (0x1bca0, 0x1cbff); (0x1ccfa, 0x1ccff);
  (0x1ceb4, 0x1ceff); (0x1cf2e, 0x1cf2f); (0x1cf47, 0x1cf4f); (0x1cfc4, 0x1cfff);
  (0x1d0f6, 0x1d0ff); (0x1d127, 0x1d128); (0x1d173, 0x1d17a); (0x1d1eb, 0x1d1ff);
  (0x1d246, 0x1d2bf); (0x1d2d4, 0x1d2df); (0x1d2f4, 0x1d2ff); (0x1d357, 0x1d35f);
  (0x1d379, 0x1d3ff); (0x1d455, 0x1d455); (0x1d49d, 0x1d49d); (0x1d4a0, 0x1d4a1);
  (0x1d4a3, 0x1d4a4); (0x1d4a7, 0x1d4a8); (0x1d4ad, 0x1d4ad); (0x1d4ba, 0x1d4ba);
  (0x1d4bc, 0x1d4bc); (0x1d4c4, 0x1d4c4); (0x1d506, 0x1d506); (0x1d50b, 0x1d50c);
  (0x1d515, 0x1d515); (0x1d51d, 0x1d51d); (0x1d53a, 0x1d53a); (0x1d53f, 0x1d53f);
  (0x1d545, 0x1d545); (0x1d547, 0x1d549); (0x1d551, 0x1d551); (0x1d6a6, 0x1d6a7);
  (0x1d7cc, 0x1d7cd); (0x1da8c, 0x1da9a); (0x1daa0, 0x1daa0); (0x1dab0, 0x1deff);
  (0x1df1f, 0x1df24); (0x1df2b, 0x1dfff); (0x1e007, 0x1e007); (0x1e019, 0x1e01a);
  (0x1e022, 0x1e022); (0x1e025, 0x1e025); (0x1e02b, 0x1e02f); (0x1e06e, 0x1e08e);
  (0x1e090, 0x1e0ff); (0x1e12d, 0x1e12f); (0x1e13e, 0x1e13f); (0x1e14a, 0x1e14d);
  (0x1e150, 0x1e28f); (0x1e2af, 0x1e2bf); (0x1e2fa, 0x1e2fe); (0x1e300, 0x1e4cf);
  (0x1e4fa, 0x1e5cf); (0x1e5fb, 0x1e5fe); (0x1e600, 0x1e7df); (0x1e7e7, 0x1e7e7);
  (0x1e7ec, 0x1e7ec); (0x1e7ef, 0x1e7ef); (0x1e7ff, 0x1e7ff); (0x1e8c5, 0x1e8c6);
  (0x1e8d7, 0x1e8ff); (0x1e94c, 0x1e94f); (0x1e95a, 0x1e95d); (0x1e960, 0x1ec70);
  (0x1ecb5, 0x1ed00); (0x1ed3e, 0x1edff); (0x1ee04, 0x1ee04); (0x1ee20, 0x1ee20);
  (0x1ee23, 0x1ee23); (0x1ee25, 0x1ee26); (0x1ee28, 0x1ee28); (0x1ee33, 0x1ee33);
  (0x1ee38, 0x1ee38); (0x1ee3a, 0x1ee3a); (0x1ee3c, 0x1ee41); (0x1ee43, 0x1ee46);
  (0x1ee48, 0x1ee48); (0x1ee4a, 0x1ee4a); (0x1ee4c, 0x1ee4c); (0x1ee50, 0x1ee50);
  (0x1ee53, 0x1ee53); (0x1ee55, 0x1ee56); (0x1ee58, 0x1ee58); (0x1ee5a, 0x1ee5a);
  (0x1ee5c, 0x1ee5c); (0x1ee5e, 0x1ee5e); (0x1ee60, 0x1ee60); (0x1ee63, 0x1ee63);
  (0x1ee65, 0x1ee66); (0x1ee6b, 0x1ee6b); (0x1ee73, 0x1ee73); (0x1ee78, 0x1ee78);
  (0x1ee7d, 0x1ee7d); (0x1ee7f, 0x1ee7f); (0x1ee8a, 0x1ee8a); (0x1ee9c, 0x1eea0);
  (0x1eea4, 0x1eea4); (0x1eeaa, 0x1eeaa); (0x1eebc, 0x1eeef); (0x1eef2, 0x1efff);
  (0x1f02c, 0x1f02f); (0x1f094, 0x1f09f); (0x1f0af, 0x1f0b0); (0x1f0c0, 0x1f0c0);
  (0x1f0d0, 0x1f0d0); (0x1f0f6, 0x1f0ff); (0x1f1ae, 0x1f1e5); (0x1f203, 0x1f20f);
  (0x1f23c, 0x1f23f); (0x1f249, 0x1f24f); (0x1f252, 0x1f25f); (0x1f266, 0x1f2ff);
  (0x1f6d8, 0x1f6db); (0x1f6ed, 0x1f6ef); (0x1f6fd, 0x1f6ff); (0x1f777, 0x1f77a);
  (0x1f7da, 0x1f7df); (0x1f7ec, 0x1f7ef); (0x1f7f1, 0x1f7ff); (0x1f80c, 0x1f80f);
  (0x1f848, 0x1f84f); (0x1f85a, 0x1f85f); (0x1f888, 0x1f88f); (0x1f8ae, 0x1f8af);
  (0x1f8bc, 0x1f8bf); (0x1f8c2, 0x1f8ff); (0x1fa54, 0x1fa5f); (0x1fa6e, 0x1fa6f);
  (0x1fa7d, 0x1fa7f); (0x1fa8a, 0x1fa8e); (0x1fac7, 0x1facd); (0x1fadd, 0x1fade);
  (0x1faea, 0x1faef); (0x1faf9, 0x1faff); (0x1fb93, 0x1fb93); (0x1fbfa, 0x1ffff);
  (0x2a6e0, 0x2a6ff); (0x2b73a, 0x2b73f); (0x2b81e, 0x2b81f); (0x2cea2, 0x2ceaf);
  (0x2ebe1, 0x2ebef); (0x2ee5e, 0x2f7ff); (0x2fa1e, 0x2ffff); (0x3134b, 0x3134f);
  (0x323b0, 0xe00ff); (0xe01f0, 0x10ffff);
|]

let is_printable c =
  let rec go lo hi =
    if lo > hi then true
    else
      let mid = (lo + hi) / 2 in
      let a, b = not_printable.(mid) in
      if c < a then go lo (mid - 1) else if c > b then go (mid + 1) hi else false in
  go 0 (Array.length not_printable - 1)

let upper_full = mapped t_upper
let title_full = mapped t_title
let fold_full = mapped t_fold

(* lower() of the code point at position i of s (CPython's lower_ucs4): the capital sigma by
   handle_capital_sigma, final where the nearest code point before it that is not
   case-ignorable is cased and the nearest after it is not cased (or there is none) *)
let lower_at (a : int array) i =
  let c = a.(i) in
  if c <> 0x3a3 then mapped t_lower c
  else begin
    let rec back j = if j < 0 then false else if is_case_ignorable a.(j) then back (j - 1) else is_cased a.(j) in
    let rec fwd j = if j >= Array.length a then true else if is_case_ignorable a.(j) then fwd (j + 1) else not (is_cased a.(j)) in
    [ (if back (i - 1) && fwd (i + 1) then 0x3c2 else 0x3c3) ]
  end

let each_at f s = let a = Array.of_list s in List.concat (List.init (Array.length a) (fun i -> f a i))

let upper s = List.concat_map upper_full s
let lower s = each_at lower_at s
let casefold s = List.concat_map fold_full s

(* title(): a cased code point after a cased one lowered, any other title-cased *)
let title s =
  each_at (fun a i ->
      if i > 0 && is_cased a.(i - 1) then lower_at a i else title_full a.(i)) s
let capitalize s = each_at (fun a i -> if i = 0 then title_full a.(0) else lower_at a i) s
let swapcase s =
  each_at (fun a i -> let c = a.(i) in if is_upper c then lower_at a i else if is_lower c then upper_full c else [ c ]) s

let istitle s =
  let rec go cased prev = function
    | [] -> cased
    | c :: r ->
      if is_upper c || is_titlecase c then (if prev then false else go true true r)
      else if is_lower c then (if not prev then false else go true true r)
      else go cased false r in
  go false false s

let isupper s =
  let rec go cased = function [] -> cased | c :: r -> if is_lower c || is_titlecase c then false else go (cased || is_upper c) r in
  go false s
let islower s =
  let rec go cased = function [] -> cased | c :: r -> if is_upper c || is_titlecase c then false else go (cased || is_lower c) r in
  go false s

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
  | c :: r -> (c = 95 || is_xid_start c) && List.for_all is_xid_continue r

(* The str operations by number (Prims.v's [str_op]); the predicates give "" for False and a
   nonempty str for True (the translation takes the truth of it). *)
let str_op (n : int) (args : int list list) : int list option =
  match (n, args) with
  | 0, [ s ] -> Some (repr_str s)
  | 1, [ s ] -> Some (upper s)
  | 2, [ s ] -> Some (lower s)
  | 3, [ s ] -> Some (capitalize s)
  | 4, [ s ] -> Some (title s)
  | 5, [ s ] -> Some (swapcase s)
  | 6, [ s ] -> Some (casefold s)
  | 7, [ s ] -> Some (expandtabs s 8)
  | 7, [ s; k ] -> Some (expandtabs s (int_of_string (utf_8 k)))
  | 8, [ s; p ] -> Some (if starts p s then List.filteri (fun i _ -> i >= List.length p) s else s)
  | 9, [ s; p ] ->
    let rs = List.rev s and rp = List.rev p in
    Some (if starts rp rs then List.rev (List.filteri (fun i _ -> i >= List.length p) rs) else s)
  | 12, [ s ] -> Some (flag (nonempty_all is_digit s))
  | 13, [ s ] -> Some (flag (nonempty_all is_decimal s))
  | 14, [ s ] -> Some (flag (nonempty_all is_numeric s))
  | 15, [ s ] -> Some (flag (nonempty_all is_alpha s))
  | 16, [ s ] -> Some (flag (nonempty_all (fun c -> is_alpha c || is_decimal c || is_digit c || is_numeric c) s))
  | 17, [ s ] -> Some (flag (isupper s))
  | 18, [ s ] -> Some (flag (islower s))
  | 19, [ s ] -> Some (flag (istitle s))
  | 20, [ s ] -> Some (flag (List.for_all is_printable s))
  | 21, [ s ] -> Some (flag (is_ident s))
  | 22, [ s ] -> Some (flag (nonempty_all is_space s))
  | 23, [ s ] -> Some (flag (List.for_all (fun c -> c < 128) s))
  | 25, [ flags; conv; ty; w; hp; p ] -> (* percent_spec: a % conversion's spec from its * arguments *)
    let f = utf_8 flags and c = (utf_8 conv).[0] in
    let has ch = String.contains f ch in
    let w = int_of_string (utf_8 w) and p = int_of_string (utf_8 p) in
    let minus = has '-' || w < 0 and w = abs w and p = max p 0 in
    let numeric = String.contains "diuxXoeEfFgG" c in
    let b = Buffer.create 16 in
    if w > 0 && minus then Buffer.add_char b '<' else if w > 0 && not numeric then Buffer.add_char b '>';
    if numeric && has '+' then Buffer.add_char b '+' else if numeric && has ' ' then Buffer.add_char b ' ';
    if numeric && has '#' && c <> 'd' && c <> 'i' && c <> 'u' then Buffer.add_char b '#';
    if numeric && has '0' && (not minus) && w > 0 then Buffer.add_char b '0';
    if w > 0 then Buffer.add_string b (string_of_int w);
    if utf_8 hp = "True" && not (String.contains "diuxXo" c) then (Buffer.add_char b '.'; Buffer.add_string b (string_of_int p));
    Buffer.add_string b (utf_8 ty);
    Some (List.init (Buffer.length b) (fun i -> Char.code (Buffer.nth b i)))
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
  fill : string; fill_given : bool; align : char option; sign : char; coerce : bool; zero : bool; alt : bool; width : int;
  group : char option; prec : int option; typ : char option;
}

let parse_spec (s : string) : spec option =
  let n = String.length s in
  let i = ref 0 in
  let peek k = if !i + k < n then Some s.[!i + k] else None in
  let is_align c = c = '<' || c = '>' || c = '^' || c = '=' in
  (* the fill may be any character, possibly several bytes long *)
  let fill, fill_given, align =
    if n > 0 then
      let d = String.get_utf_8_uchar s 0 in
      let l = Uchar.utf_decode_length d in
      if l < n && is_align s.[l] then (let f = String.sub s 0 l in i := l + 1; (f, true, Some s.[l]))
      else if is_align s.[0] then (incr i; (" ", false, Some s.[0]))
      else (" ", false, None)
    else (" ", false, None) in
  let sign = match peek 0 with Some ('+' | '-' | ' ' as c) -> incr i; c | _ -> '-' in
  let coerce = peek 0 = Some 'z' in
  if coerce then incr i;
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
    if !i <> n then None else Some { fill; fill_given; align; coerce; sign; zero; alt; width; group; prec; typ }

let utf8_len s = List.length (code_points s)

let pad sp ~default_align ~(sign : string) (body : string) =
  (* the 0 flag: 0 as the fill where none is given ('=' where no alignment is) *)
  let fill, align = if sp.zero && not sp.fill_given then ("0", Option.value sp.align ~default:'=') else (sp.fill, Option.value sp.align ~default:default_align) in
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

(* A number's text padded: with the 0 flag and a grouping, the zeros are grouped too (as wide
   as the width asks, a leading separator made a 0) *)
let zero_grouped sp every (sign : string) (text : string) =
  let zero_fill = (sp.zero && not sp.fill_given && (sp.align = None || sp.align = Some '=')) || (sp.fill_given && sp.fill = "0" && sp.align = Some '=') in
  if zero_fill && sp.group <> None then begin
    let n = String.length text in
    let j = ref 0 in
    while !j < n && ((text.[!j] >= '0' && text.[!j] <= '9') || (every = 4 && ((text.[!j] >= 'a' && text.[!j] <= 'f') || (text.[!j] >= 'A' && text.[!j] <= 'F')))) do incr j done;
    let digits = String.sub text 0 !j and rest = String.sub text !j (n - !j) in
    let need = sp.width - utf8_len sign - utf8_len rest in
    let g = Option.get sp.group in
    let rec go d = let t = group_digits g every d in if String.length t >= need then t else go ("0" ^ d) in
    sign ^ go digits ^ rest
  end else pad sp ~default_align:'>' ~sign (group_int sp every text)

let sign_text sp neg = if neg then "-" else match sp.sign with '+' -> "+" | ' ' -> " " | _ -> ""

let float_body sp typ (x : float) =
  let ax = Float.abs x in
  if Float.is_nan x then (match typ with 'E' | 'F' | 'G' -> "NAN" | '%' -> "nan%" | _ -> "nan")
  else if not (Float.is_finite ax) then (match typ with 'E' | 'F' | 'G' -> "INF" | '%' -> "inf%" | _ -> "inf")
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
       | None ->
         let s = float_repr_s ax in
         (* '#': a point even with an exponent *)
         if sp.alt && not (String.contains s '.') then
           (match String.index_opt s 'e' with Some i -> String.sub s 0 i ^ "." ^ String.sub s i (String.length s - i) | None -> s)
         else s
       | Some p ->
         (* 'g', but scientific from an exponent of p - 1 on, and a digit after a fixed point *)
         let p = if p = 0 then 1 else p in
         let s = g_text ~hi:(p - 1) ax p ~alt:sp.alt in
         if String.contains s '.' || String.contains s 'e' || String.contains s 'n' || String.contains s 'i' then s else s ^ ".0")

let fmt_float_s sp (x : float) =
  match sp.typ with
  | Some ('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%' | 'n') | None ->
    let typ = Option.value sp.typ ~default:'r' in
    let neg = x < 0.0 || (x = 0.0 && 1.0 /. x < 0.0) in
    let text = float_body sp typ x in
    (* 'z': a negative number that rounds to zero shown as positive *)
    let mant = match String.index_opt (String.lowercase_ascii text) 'e' with Some i -> String.sub text 0 i | None -> text in
    let neg = neg && not (sp.coerce && Float.is_finite x && String.for_all (fun c -> not (c >= '1' && c <= '9')) mant) in
    Some (zero_grouped sp 3 (sign_text sp neg) text)
  | _ -> None

let fmt_int_s sp (n : Z.t) =
  match sp.typ with
  | Some ('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%') -> if sp.prec = None && sp.typ = None then None else fmt_float_s sp (Z.to_float n)
  | _ when sp.prec <> None -> None
  | Some 'c' -> if sp.sign <> '-' || Z.sign n < 0 || Z.gt n (Z.of_int 0x10FFFF) then None else Some (pad sp ~default_align:'<' ~sign:"" (utf_8 [ Z.to_int n ]))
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
    Some (zero_grouped sp every (sign_text sp neg ^ (if sp.alt then prefix else "")) digits)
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

(* A spec's limits (CPython's formatter): a width or precision past sys.maxsize, a precision past
   INT_MAX for a float, a precision for an int's own types; a width past 2**60 asks for more memory
   than any machine has (MemoryError), one past 10**7 is not run here *)
let fmt_check (spec : int list) (kind : int) : int * int list =
  let s = utf_8 spec in
  let n = String.length s in
  let digits = ref [] and i = ref 0 in
  while !i < n do
    if s.[!i] >= '0' && s.[!i] <= '9' then begin
      let st = !i in
      while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do incr i done;
      digits := (st > 0 && s.[st - 1] = '.', Z.of_string (String.sub s st (!i - st))) :: !digits
    end else incr i
  done;
  let maxsize = Z.of_string "9223372036854775807" in
  let typ = if n > 0 then Some s.[n - 1] else None in
  let float_typ = match typ with Some ('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%') -> true | _ -> false in
  let int_typ = match typ with Some ('b' | 'c' | 'd' | 'o' | 'x' | 'X' | 'n') -> true | None -> true | _ -> false in
  if List.exists (fun (_, d) -> Z.gt d maxsize) !digits then (1, cps "Too many decimal digits in format string")
  else
    match parse_spec s with
    | None -> (0, [])
    | Some sp ->
      let prec = List.find_map (fun (dot, d) -> if dot then Some d else None) !digits in
      let width = List.find_map (fun (dot, d) -> if dot then None else Some d) !digits in
      let wide = match width with Some w -> sp.width > 0 && Z.gt w (Z.of_int 10_000_000) | None -> false in
      if kind = 2 && int_typ && prec <> None then (1, cps "Precision not allowed in integer format specifier")
      else if (kind = 1 || (kind = 2 && float_typ)) && (match prec with Some p -> Z.gt p (Z.of_int 2147483647) | None -> false) then
        (1, cps "precision too big")
      else if (match width with Some w -> sp.width > 0 && Z.geq w (Z.shift_left Z.one 60) | None -> false) then (2, [])
      else if wide || (match prec with Some p -> Z.gt p (Z.of_int 10_000_000) && kind <> 0 | None -> false) then (3, [])
      else (0, [])

let fmt_with f spec x = match parse_spec (utf_8 spec) with Some sp -> Option.map cps (f sp x) | None -> None

let exc_names = Array.of_list (List.map fst Semantic.Exceptions.numbered)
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


(* -- codecs: str.encode, bytes.decode, bytes.fromhex ------------------------------------ *)

(* What a codec call gives: 0 and the result, or an error's code and message (Syntax.v,
   runtime.codec); 5 where it is not modelled. *)
let codec_name = function Semantic.Bytes_check.Utf8 -> "utf-8" | Ascii -> "ascii" | Latin1 -> "latin-1"

let known_handlers = [ "strict"; "ignore"; "replace"; "backslashreplace"; "xmlcharrefreplace"; "namereplace"; "surrogateescape"; "surrogatepass" ]

exception Codec_result of int * string

let hex2 n = Printf.sprintf "%02x" n

let char_escape c = if c <= 0xff then Printf.sprintf "\\x%02x" c else if c <= 0xffff then Printf.sprintf "\\u%04x" c else Printf.sprintf "\\U%08x" c

(* the handler's answer at an error: what goes in, or the error *)
let handle errs (fail : unit -> 'a) (ignore_ : 'a) (replace : 'a) (backslash : 'a) =
  match errs with
  | "strict" -> fail ()
  | "ignore" -> ignore_
  | "replace" -> replace
  | "backslashreplace" -> backslash
  | e when List.mem e known_handlers -> raise (Codec_result (5, ""))
  | e -> raise (Codec_result (3, Printf.sprintf "unknown error handler name '%s'" e))

let utf8_bytes c =
  if c < 0x80 then [ c ]
  else if c < 0x800 then [ 0xC0 lor (c lsr 6); 0x80 lor (c land 0x3F) ]
  else if c < 0x10000 then [ 0xE0 lor (c lsr 12); 0x80 lor ((c lsr 6) land 0x3F); 0x80 lor (c land 0x3F) ]
  else [ 0xF0 lor (c lsr 18); 0x80 lor ((c lsr 12) land 0x3F); 0x80 lor ((c lsr 6) land 0x3F); 0x80 lor (c land 0x3F) ]

let encode codec errs (s : int list) =
  let a = Array.of_list s in
  let n = Array.length a in
  let bad c = match codec with
    | Semantic.Bytes_check.Utf8 -> c >= 0xD800 && c <= 0xDFFF
    | Ascii -> c >= 0x80
    | Latin1 -> c >= 0x100 in
  let reason = match codec with Semantic.Bytes_check.Utf8 -> "surrogates not allowed" | Ascii -> "ordinal not in range(128)" | Latin1 -> "ordinal not in range(256)" in
  let out = ref [] in
  let i = ref 0 in
  while !i < n do
    let c = a.(!i) in
    if not (bad c) then begin
      out := List.rev_append (match codec with Semantic.Bytes_check.Utf8 -> utf8_bytes c | _ -> [ c ]) !out;
      incr i
    end else begin
      let j = ref (!i + 1) in
      while !j < n && bad a.(!j) do incr j done;
      let fail_from st =
        let msg = if !j - st = 1 then Printf.sprintf "'%s' codec can't encode character '%s' in position %d: %s" (codec_name codec) (char_escape a.(st)) st reason
          else Printf.sprintf "'%s' codec can't encode characters in position %d-%d: %s" (codec_name codec) st (!j - 1) reason in
        raise (Codec_result (1, msg)) in
      let fail () = fail_from !i in
      let range = Array.to_list (Array.sub a !i (!j - !i)) in
      let text t = List.map Char.code (List.of_seq (String.to_seq t)) in
      let ins = match errs with
        (* CPython's encoders: the whole run, or the run's error where a character will not go *)
        | "xmlcharrefreplace" -> List.concat_map (fun c -> text (Printf.sprintf "&#%d;" c)) range
        | "surrogateescape" -> (
          (* the error from the first character that does not escape to the run's end *)
          let k = ref !i in
          while !k < !j && a.(!k) >= 0xDC80 && a.(!k) <= 0xDCFF do incr k done;
          if !k < !j then fail_from !k else List.map (fun c -> c - 0xDC00) range)
        | "surrogatepass" -> (
          match codec with
          | Semantic.Bytes_check.Utf8 -> List.concat_map utf8_bytes range
          | _ -> fail ())
        | _ -> handle errs fail [] (List.map (fun _ -> 63) range) (List.concat_map (fun c -> text (char_escape c)) range) in
      out := List.rev_append ins !out;
      i := !j
    end
  done;
  List.rev !out

(* the utf-8 decoder's next error, as CPython's: from byte i, the bytes it covers and why *)
let utf8_step (a : int array) i =
  let n = Array.length a in
  let c = a.(i) in
  let cont lo hi k = k < n && a.(k) >= lo && a.(k) <= hi in
  let seq need lo2 hi2 =
    (* the byte after the first is in lo2..hi2, the others 0x80..0xBF *)
    let rec go k =
      if k = i + need then `Ok (k - i)
      else if k >= n then `Bad (n - i, "unexpected end of data")
      else if (if k = i + 1 then cont lo2 hi2 k else cont 0x80 0xBF k) then go (k + 1)
      else `Bad (k - i, "invalid continuation byte") in
    go (i + 1) in
  if c < 0x80 then `Ok 1
  else if c < 0xC2 then `Bad (1, "invalid start byte")
  else if c < 0xE0 then seq 2 0x80 0xBF
  else if c < 0xF0 then seq 3 (if c = 0xE0 then 0xA0 else 0x80) (if c = 0xED then 0x9F else 0xBF)
  else if c < 0xF5 then seq 4 (if c = 0xF0 then 0x90 else 0x80) (if c = 0xF4 then 0x8F else 0xBF)
  else `Bad (1, "invalid start byte")

let decode codec errs (s : int list) =
  let a = Array.of_list s in
  let n = Array.length a in
  let out = ref [] in
  let i = ref 0 in
  let error k reason =
    let fail () =
      let msg = if k = 1 then Printf.sprintf "'%s' codec can't decode byte 0x%s in position %d: %s" (codec_name codec) (hex2 a.(!i)) !i reason
        else Printf.sprintf "'%s' codec can't decode bytes in position %d-%d: %s" (codec_name codec) !i (!i + k - 1) reason in
      raise (Codec_result (2, msg)) in
    let range = Array.to_list (Array.sub a !i k) in
    let ins = match errs with
      (* CPython's: an ASCII byte is not escaped (the error) *)
      | "surrogateescape" -> if List.for_all (fun b -> b >= 128) range then List.map (fun b -> 0xDC00 + b) range else fail ()
      | "surrogatepass" when codec <> Semantic.Bytes_check.Utf8 -> fail ()
      | _ -> handle errs fail [] [ 0xFFFD ] (List.concat_map (fun b -> List.map Char.code (List.of_seq (String.to_seq (Printf.sprintf "\\x%02x" b)))) range) in
    out := List.rev_append ins !out;
    i := !i + k in
  while !i < n do
    match codec with
    | Semantic.Bytes_check.Latin1 -> out := a.(!i) :: !out; incr i
    | Ascii -> if a.(!i) < 0x80 then (out := a.(!i) :: !out; incr i) else error 1 "ordinal not in range(128)"
    | Utf8 -> (
      match utf8_step a !i with
      | `Ok k ->
        let c = a.(!i) in
        let v = if k = 1 then c
          else if k = 2 then ((c land 0x1F) lsl 6) lor (a.(!i + 1) land 0x3F)
          else if k = 3 then ((c land 0x0F) lsl 12) lor ((a.(!i + 1) land 0x3F) lsl 6) lor (a.(!i + 2) land 0x3F)
          else ((c land 0x07) lsl 18) lor ((a.(!i + 1) land 0x3F) lsl 12) lor ((a.(!i + 2) land 0x3F) lsl 6) lor (a.(!i + 3) land 0x3F) in
        out := v :: !out;
        i := !i + k
      | `Bad (k, reason) -> error k reason)
  done;
  List.rev !out

let fromhex (s : int list) =
  let a = Array.of_list s in
  let n = Array.length a in
  let hexv c = if c >= 48 && c <= 57 then Some (c - 48) else if c >= 97 && c <= 102 then Some (c - 87) else if c >= 65 && c <= 70 then Some (c - 55) else None in
  let space c = c = 32 || (c >= 9 && c <= 13) in
  let out = ref [] in
  let i = ref 0 in
  let bad k = raise (Codec_result (4, Printf.sprintf "non-hexadecimal number found in fromhex() arg at position %d" k)) in
  while !i < n do
    if space a.(!i) then incr i
    else begin
      let hi = match hexv a.(!i) with Some v -> v | None -> bad !i in
      if !i + 1 >= n then raise (Codec_result (4, "fromhex() arg must contain an even number of hexadecimal digits"));
      let lo = match hexv a.(!i + 1) with Some v -> v | None -> bad (!i + 1) in
      out := (hi * 16 + lo) :: !out;
      i := !i + 2
    end
  done;
  List.rev !out


(* The names CPython 3.14 has codecs under (encodings.aliases and the encodings package's
   modules), normalized: a name the runtime does not have that CPython has is not modelled;
   another is CPython's LookupError. *)
let cpython_codecs = String.split_on_char ' ' "037 1026 1125 1140 1250 1251 1252 1253 1254 1255 1256 1257 1258 273 424 437 500 646 775 850 852 \n   855 857 858 860 861 862 863 864 865 866 869 874 8859 932 936 949 950 _win_cp_codecs ansi \n   ansi_x3.4_1968 ansi_x3.4_1986 ansi_x3_4_1968 arabic ascii asmo_708 base64 base64_codec base_64 \n   big5 big5_hkscs big5_tw big5hkscs bz2 bz2_codec charmap chinese cp037 cp1006 cp1026 cp1051 \n   cp1125 cp1140 cp1250 cp1251 cp1252 cp1253 cp1254 cp1255 cp1256 cp1257 cp1258 cp1361 cp154 cp273 \n   cp367 cp424 cp437 cp500 cp65001 cp720 cp737 cp775 cp819 cp850 cp852 cp855 cp856 cp857 cp858 \n   cp860 cp861 cp862 cp863 cp864 cp865 cp866 cp866u cp869 cp874 cp875 cp932 cp936 cp949 cp950 \n   cp_gr cp_is csHPRoman8 csascii csbig5 cseuckr csibm037 csibm1026 csibm273 csibm424 csibm500 \n   csibm855 csibm857 csibm858 csibm860 csibm861 csibm863 csibm864 csibm865 csibm866 csibm869 \n   csiso2022jp csiso2022kr csiso58gb231280 csisolatin1 csisolatin2 csisolatin3 csisolatin4 \n   csisolatin5 csisolatin6 csisolatinarabic csisolatincyrillic csisolatingreek csisolatinhebrew \n   cskoi8r cspc775baltic cspc850multilingual cspc862latinhebrew cspc8codepage437 cspcp852 \n   csptcp154 csshiftjis cyrillic cyrillic_asian dbcs ebcdic_cp_be ebcdic_cp_ca ebcdic_cp_ch \n   ebcdic_cp_he ebcdic_cp_nl ebcdic_cp_us ebcdic_cp_wt ecma_114 ecma_118 elot_928 euc_cn \n   euc_jis2004 euc_jis_2004 euc_jisx0213 euc_jp euc_kr euccn eucgb2312_cn eucjis2004 eucjisx0213 \n   eucjp euckr gb18030 gb18030_2000 gb2312 gb2312_1980 gb2312_80 gbk greek greek8 hebrew hex \n   hex_codec hkscs hp_roman8 hz hz_gb hz_gb_2312 hzgb ibm037 ibm039 ibm1026 ibm1051 ibm1125 \n   ibm1140 ibm273 ibm367 ibm424 ibm437 ibm500 ibm775 ibm819 ibm850 ibm852 ibm855 ibm857 ibm858 \n   ibm860 ibm861 ibm862 ibm863 ibm864 ibm865 ibm866 ibm869 idna iso2022_jp iso2022_jp_1 \n   iso2022_jp_2 iso2022_jp_2004 iso2022_jp_3 iso2022_jp_ext iso2022_kr iso2022jp iso2022jp_1 \n   iso2022jp_2 iso2022jp_2004 iso2022jp_3 iso2022jp_ext iso2022kr iso646_us iso8859 iso8859_1 \n   iso8859_10 iso8859_11 iso8859_13 iso8859_14 iso8859_15 iso8859_16 iso8859_2 iso8859_3 iso8859_4 \n   iso8859_5 iso8859_6 iso8859_7 iso8859_8 iso8859_9 iso_2022_jp iso_2022_jp_1 iso_2022_jp_2 \n   iso_2022_jp_2004 iso_2022_jp_3 iso_2022_jp_ext iso_2022_kr iso_646.irv_1991 iso_8859_1 \n   iso_8859_10 iso_8859_10_1992 iso_8859_11 iso_8859_11_2001 iso_8859_13 iso_8859_14 \n   iso_8859_14_1998 iso_8859_15 iso_8859_16 iso_8859_16_2001 iso_8859_1_1987 iso_8859_2 \n   iso_8859_2_1987 iso_8859_3 iso_8859_3_1988 iso_8859_4 iso_8859_4_1988 iso_8859_5 \n   iso_8859_5_1988 iso_8859_6 iso_8859_6_1987 iso_8859_7 iso_8859_7_1987 iso_8859_8 \n   iso_8859_8_1988 iso_8859_8_e iso_8859_8_i iso_8859_9 iso_8859_9_1989 iso_celtic iso_ir_100 \n   iso_ir_101 iso_ir_109 iso_ir_110 iso_ir_126 iso_ir_127 iso_ir_138 iso_ir_144 iso_ir_148 \n   iso_ir_157 iso_ir_166 iso_ir_199 iso_ir_226 iso_ir_58 iso_ir_6 jisx0213 johab koi8_r koi8_t \n   koi8_u korean ks_c_5601 ks_c_5601_1987 ks_x_1001 ksc5601 ksx1001 kz1048 kz_1048 l1 l10 l2 l3 l4 \n   l5 l6 l7 l8 l9 latin latin1 latin10 latin2 latin3 latin4 latin5 latin6 latin7 latin8 latin9 \n   latin_1 mac_arabic mac_centeuro mac_croatian mac_cyrillic mac_farsi mac_greek mac_iceland \n   mac_latin2 mac_roman mac_romanian mac_turkish maccentraleurope maccyrillic macgreek maciceland \n   macintosh maclatin2 macroman macturkish mbcs ms1361 ms874 ms932 ms936 ms949 ms950 ms_kanji \n   mskanji oem palmos pt154 ptcp154 punycode quopri quopri_codec quoted_printable quotedprintable \n   r8 raw_unicode_escape rk1048 roman8 rot13 rot_13 ruscii s_jis s_jis_2004 s_jisx0213 shift_jis \n   shift_jis_2004 shift_jisx0213 shiftjis shiftjis2004 shiftjisx0213 sjis sjis_2004 sjisx0213 \n   strk1048_2002 thai tis620 tis_620 tis_620_0 tis_620_2529_0 tis_620_2529_1 u16 u32 u7 u8 u_jis \n   uhc ujis undefined unicode_1_1_utf_7 unicode_escape unicodebigunmarked unicodelittleunmarked us \n   us_ascii utf utf16 utf32 utf7 utf8 utf8_ucs2 utf8_ucs4 utf_16 utf_16_be utf_16_le utf_16be \n   utf_16le utf_32 utf_32_be utf_32_le utf_32be utf_32le utf_7 utf_8 utf_8_sig uu uu_codec \n   windows_1250 windows_1251 windows_1252 windows_1253 windows_1254 windows_1255 windows_1256 \n   windows_1257 windows_1258 windows_31j windows_874 x_mac_japanese x_mac_korean \n   x_mac_simp_chinese x_mac_trad_chinese zip zlib zlib_codec"

let normalize_codec_name (name : string) =
  let b = Buffer.create (String.length name) in
  let gap = ref false in
  String.iter (fun c ->
      let c = Char.lowercase_ascii c in
      let kept = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '.' in
      if Char.code c >= 0x80 && Char.code c < 0xC0 then ()
      else if kept || Char.code c >= 0xC0 then begin
        if !gap && Buffer.length b > 0 then Buffer.add_char b '_';
        gap := false;
        if kept then Buffer.add_char b c
      end else gap := true) name;
  Buffer.contents b

let codec (op : int) (args : int list list) : int * int list =
  let utf s = utf_8 s in
  try
    match op, args with
    | (0 | 1), [ _; enc; errs ] when List.mem 0 enc || List.mem 0 errs -> (4, cps "embedded null character")
    | (0 | 1), [ s; enc; errs ] -> (
      match Semantic.Bytes_check.codec_of_name (utf enc) with
      | None ->
        let n = normalize_codec_name (utf enc) in
        if n <> "" && List.mem n cpython_codecs then (5, [])
        else (3, cps ("unknown encoding: " ^ utf enc))
      | Some c -> (0, (if op = 0 then encode else decode) c (utf errs) s))
    | 2, [ s ] -> (0, fromhex s)
    | 3, [ b ] -> (0, cps (String.concat "" (List.map hex2 b)))
    | _ -> (5, [])
  with Codec_result (k, m) -> (k, cps m)

let runtime : F.runtime =
  { F.float_repr = (fun f -> cps (float_repr_s f));
    float_of_z;
    float_parse;
    float_trunc;
    float_op;
    float_err;
    str_op;
    bname;
    fmt_int = fmt_with fmt_int_s;
    fmt_float = fmt_with fmt_float_s;
    fmt_str = (fun spec s -> fmt_with fmt_str_s spec (utf_8 s));
    codec;
    fmt_check }
