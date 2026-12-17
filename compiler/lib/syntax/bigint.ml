(* SPDX-License-Identifier: MIT *)
(* Exact integers for the compiler (docs/design/integers.md, task I3): Python's int as a value
   the compiler computes with, of any size. The range rules (I2) need bounds of 128 bits and
   their 256-bit products; literals and constant folding of any size (C9a, C9c) need the rest.

   A value is a sign and a magnitude: [sign] is -1, 0 or 1, [mag] the limbs, least significant
   first, each of [bits] bits, with no zero limb at the top (zero has none). One form per value,
   so the structural [=] and [compare] of OCaml are not used: [equal] and [compare] are.
   Every operation gives Python's result: [fdiv] and [fmod] round toward minus infinity and the
   remainder takes the divisor's sign; the bit operations and [shift_right] read a negative value
   as an infinite two's complement. A zero divisor raises [Division_by_zero], a negative shift
   count or exponent [Invalid_argument]. Nothing here bounds a result's size: the caller does
   (a folded constant, a bound cut at 128 bits).

   Only the standard library of OCaml 4.14 is used, so that the module also builds alone. A
   product of two limbs and its carries needs 61 bits: the compiler is a 64-bit program. *)

let bits = 30
let () = assert (Sys.int_size >= 62)
let base = 1 lsl bits
let mask = base - 1

type t = { sign : int; mag : int array }

let zero = { sign = 0; mag = [||] }

(* -- magnitudes: int arrays of [bits]-bit limbs, least significant first ------------------- *)

let top a =
  let n = ref (Array.length a) in
  while !n > 0 && a.(!n - 1) = 0 do decr n done;
  !n

let trim a = let n = top a in if n = Array.length a then a else Array.sub a 0 n

let make sign a = let a = trim a in if Array.length a = 0 then zero else { sign; mag = a }

let cmp_mag a b =
  let la = Array.length a and lb = Array.length b in
  if la <> lb then compare la lb
  else begin
    let i = ref (la - 1) in
    while !i >= 0 && a.(!i) = b.(!i) do decr i done;
    if !i < 0 then 0 else compare a.(!i) b.(!i)
  end

let add_mag a b =
  let a, b = if Array.length a >= Array.length b then (a, b) else (b, a) in
  let la = Array.length a and lb = Array.length b in
  let r = Array.make (la + 1) 0 in
  let carry = ref 0 in
  for i = 0 to la - 1 do
    let s = a.(i) + (if i < lb then b.(i) else 0) + !carry in
    r.(i) <- s land mask;
    carry := s lsr bits
  done;
  r.(la) <- !carry;
  trim r

(* a - b, where a >= b *)
let sub_mag a b =
  let la = Array.length a and lb = Array.length b in
  let r = Array.make la 0 in
  let borrow = ref 0 in
  for i = 0 to la - 1 do
    let d = a.(i) - (if i < lb then b.(i) else 0) - !borrow in
    if d < 0 then (r.(i) <- d + base; borrow := 1) else (r.(i) <- d; borrow := 0)
  done;
  trim r

let mul_mag a b =
  let la = Array.length a and lb = Array.length b in
  if la = 0 || lb = 0 then [||]
  else begin
    let r = Array.make (la + lb) 0 in
    for i = 0 to la - 1 do
      let ai = a.(i) in
      if ai <> 0 then begin
        let carry = ref 0 in
        for j = 0 to lb - 1 do
          (* below 2**60 + 2**31: an OCaml int holds it on a 64-bit host *)
          let p = (ai * b.(j)) + r.(i + j) + !carry in
          r.(i + j) <- p land mask;
          carry := p lsr bits
        done;
        let k = ref (i + lb) in
        while !carry <> 0 do
          let s = r.(!k) + !carry in
          r.(!k) <- s land mask;
          carry := s lsr bits;
          incr k
        done
      end
    done;
    trim r
  end

(* a * m + c, 0 <= m, c < base *)
let mul_small_add a m c =
  let la = Array.length a in
  let r = Array.make (la + 1) 0 in
  let carry = ref c in
  for i = 0 to la - 1 do
    let p = (a.(i) * m) + !carry in
    r.(i) <- p land mask;
    carry := p lsr bits
  done;
  r.(la) <- !carry;
  trim r

(* a / d and a mod d, 0 < d < base *)
let divmod_small a d =
  let la = Array.length a in
  let q = Array.make la 0 in
  let rem = ref 0 in
  for i = la - 1 downto 0 do
    let cur = (!rem lsl bits) lor a.(i) in
    q.(i) <- cur / d;
    rem := cur mod d
  done;
  (trim q, !rem)

let shl_mag a k =
  if Array.length a = 0 then [||]
  else begin
    let limbs = k / bits and s = k mod bits in
    let la = Array.length a in
    let r = Array.make (la + limbs + 1) 0 in
    if s = 0 then Array.blit a 0 r limbs la
    else begin
      let carry = ref 0 in
      for i = 0 to la - 1 do
        let v = (a.(i) lsl s) lor !carry in
        r.(i + limbs) <- v land mask;
        carry := v lsr bits
      done;
      r.(la + limbs) <- !carry
    end;
    trim r
  end

(* a >> k, rounded toward zero, and whether a bit shifted out was set *)
let shr_mag a k =
  let limbs = k / bits and s = k mod bits in
  let la = Array.length a in
  if limbs >= la then ([||], la > 0)
  else begin
    let lost = ref false in
    for i = 0 to limbs - 1 do if a.(i) <> 0 then lost := true done;
    if s > 0 && a.(limbs) land ((1 lsl s) - 1) <> 0 then lost := true;
    let n = la - limbs in
    let r = Array.make n 0 in
    for i = 0 to n - 1 do
      let lo = a.(i + limbs) lsr s in
      let hi = if s > 0 && i + limbs + 1 < la then (a.(i + limbs + 1) lsl (bits - s)) land mask else 0 in
      r.(i) <- lo lor hi
    done;
    (trim r, !lost)
  end

let bit_length_mag a =
  let n = Array.length a in
  if n = 0 then 0
  else begin
    let t = a.(n - 1) in
    let b = ref 0 in
    while t lsr !b <> 0 do incr b done;
    ((n - 1) * bits) + !b
  end

(* Knuth's algorithm D (TAOCP 4.3.1): the quotient and remainder of magnitudes, b <> 0 *)
let divmod_mag a b =
  let lb = Array.length b in
  if lb = 0 then raise Division_by_zero
  else if cmp_mag a b < 0 then ([||], a)
  else if lb = 1 then let q, r = divmod_small a b.(0) in (q, if r = 0 then [||] else [| r |])
  else begin
    (* normalise: the divisor's top limb gets its top bit set *)
    let s = bits - bit_length_mag [| b.(lb - 1) |] in
    let v = shl_mag b s in
    let u0 = shl_mag a s in
    let n = lb in
    let m = Array.length a + 1 - n in
    let u = Array.make (n + m) 0 in
    Array.blit u0 0 u 0 (Array.length u0);
    let q = Array.make m 0 in
    let vtop = v.(n - 1) and vnext = v.(n - 2) in
    for j = m - 1 downto 0 do
      let num = (u.(j + n) lsl bits) lor u.(j + n - 1) in
      let qhat = ref (num / vtop) and rhat = ref (num mod vtop) in
      if !qhat >= base then (qhat := base - 1; rhat := num - (!qhat * vtop));
      while !rhat < base && !qhat * vnext > (!rhat lsl bits) lor u.(j + n - 2) do
        decr qhat;
        rhat := !rhat + vtop
      done;
      (* u[j .. j+n] -= qhat * v *)
      let borrow = ref 0 and carry = ref 0 in
      for i = 0 to n - 1 do
        let p = (!qhat * v.(i)) + !carry in
        carry := p lsr bits;
        let d = u.(i + j) - (p land mask) - !borrow in
        if d < 0 then (u.(i + j) <- d + base; borrow := 1) else (u.(i + j) <- d; borrow := 0)
      done;
      let d = u.(j + n) - !carry - !borrow in
      if d < 0 then begin
        (* qhat was one too large: add v back *)
        u.(j + n) <- d + base;
        decr qhat;
        let c = ref 0 in
        for i = 0 to n - 1 do
          let s = u.(i + j) + v.(i) + !c in
          u.(i + j) <- s land mask;
          c := s lsr bits
        done;
        u.(j + n) <- (u.(j + n) + !c) land mask
      end
      else u.(j + n) <- d;
      q.(j) <- !qhat
    done;
    let r, _ = shr_mag (trim (Array.sub u 0 n)) s in
    (trim q, r)
  end

(* -- construction and reading ------------------------------------------------------------- *)

let of_int n =
  if n = 0 then zero
  else if n = min_int then
    (* |min_int| does not fit an int: its limbs are made from -(n / base) and -(n mod base) *)
    let lo = -(n mod base) and hi = -(n / base) in
    let rec limbs x = if x = 0 then [] else (x land mask) :: limbs (x lsr bits) in
    make (-1) (Array.of_list (lo :: limbs hi))
  else begin
    let a = abs n in
    let rec limbs x = if x = 0 then [] else (x land mask) :: limbs (x lsr bits) in
    { sign = (if n < 0 then -1 else 1); mag = Array.of_list (limbs a) }
  end

let of_int64 n =
  if Int64.equal n 0L then zero
  else begin
    (* the magnitude as an unsigned 64-bit pattern: -min_int is itself, read unsigned *)
    let u = if Int64.compare n 0L < 0 then Int64.neg n else n in
    let m = Int64.of_int mask in
    let l0 = Int64.to_int (Int64.logand u m)
    and l1 = Int64.to_int (Int64.logand (Int64.shift_right_logical u bits) m)
    and l2 = Int64.to_int (Int64.shift_right_logical u (2 * bits)) in
    make (if Int64.compare n 0L < 0 then -1 else 1) [| l0; l1; l2 |]
  end

let one = of_int 1
let minus_one = of_int (-1)
let sign x = x.sign
let is_zero x = x.sign = 0
let equal x y = x.sign = y.sign && cmp_mag x.mag y.mag = 0

let compare x y =
  if x.sign <> y.sign then compare x.sign y.sign
  else if x.sign >= 0 then cmp_mag x.mag y.mag
  else cmp_mag y.mag x.mag

let min x y = if compare x y <= 0 then x else y
let max x y = if compare x y >= 0 then x else y

(* The low 64 bits of the two's complement, as an int64: Snakehead 0.1's wrapped int. *)
let to_int64_wrapped x =
  let limb i = if i < Array.length x.mag then Int64.of_int x.mag.(i) else 0L in
  let u = Int64.logor (limb 0) (Int64.logor (Int64.shift_left (limb 1) bits) (Int64.shift_left (limb 2) (2 * bits))) in
  if x.sign < 0 then Int64.neg u else u

let bit_length x = bit_length_mag x.mag

(* the value as an int64, when it is in [-2**63, 2**63 - 1] *)
let to_int64 x =
  let n = bit_length x in
  if n <= 63 then Some (to_int64_wrapped x)
  else if n = 64 && x.sign < 0 && Array.length x.mag = 3 && x.mag.(0) = 0 && x.mag.(1) = 0 && x.mag.(2) = 1 lsl 3 then
    Some Int64.min_int
  else None

let to_int x =
  match to_int64 x with
  | Some v when Int64.compare v (Int64.of_int min_int) >= 0 && Int64.compare v (Int64.of_int max_int) <= 0 -> Some (Int64.to_int v)
  | _ -> None

let fits_int64 x = to_int64 x <> None

(* -- arithmetic --------------------------------------------------------------------------- *)

let neg x = { x with sign = -x.sign }
let abs x = if x.sign < 0 then neg x else x

let add x y =
  if x.sign = 0 then y
  else if y.sign = 0 then x
  else if x.sign = y.sign then { sign = x.sign; mag = add_mag x.mag y.mag }
  else begin
    let c = cmp_mag x.mag y.mag in
    if c = 0 then zero
    else if c > 0 then make x.sign (sub_mag x.mag y.mag)
    else make y.sign (sub_mag y.mag x.mag)
  end

let sub x y = add x (neg y)
let succ x = add x one
let pred x = sub x one

let mul x y = if x.sign = 0 || y.sign = 0 then zero else make (x.sign * y.sign) (mul_mag x.mag y.mag)

(* the quotient rounded toward zero and the remainder with the dividend's sign *)
let tdivmod x y =
  if y.sign = 0 then raise Division_by_zero;
  let q, r = divmod_mag x.mag y.mag in
  (make (x.sign * y.sign) q, make x.sign r)

(* Python's // and %: the quotient rounded toward minus infinity, the remainder with the
   divisor's sign *)
let fdivmod x y =
  let q, r = tdivmod x y in
  if r.sign <> 0 && r.sign <> y.sign then (pred q, add r y) else (q, r)

let fdiv x y = fst (fdivmod x y)
let fmod x y = snd (fdivmod x y)

let shift_left x k =
  if k < 0 then invalid_arg "Bigint.shift_left: negative shift count"
  else if x.sign = 0 then zero
  else { x with mag = shl_mag x.mag k }

(* Python's >>: rounded toward minus infinity, so -1 >> k is -1 *)
let shift_right x k =
  if k < 0 then invalid_arg "Bigint.shift_right: negative shift count"
  else begin
    let q, lost = shr_mag x.mag k in
    if x.sign >= 0 then make 1 q
    else if lost then make (-1) (add_mag q [| 1 |])
    else make (-1) q
  end

let pow2 k = shift_left one k

let pow x e =
  if e < 0 then invalid_arg "Bigint.pow: negative exponent"
  else begin
    let rec go acc b e = if e = 0 then acc else go (if e land 1 = 1 then mul acc b else acc) (if e > 1 then mul b b else b) (e lsr 1) in
    go one x e
  end

(* -- the bit operations, on an infinite two's complement ---------------------------------- *)

(* the low [n] limbs of x's two's complement, and whether the bits above are ones *)
let twos x n =
  let r = Array.make n 0 in
  if x.sign >= 0 then (Array.blit x.mag 0 r 0 (Array.length x.mag); (r, false))
  else begin
    let m = sub_mag x.mag [| 1 |] in   (* -x - 1, whose complement is x *)
    Array.blit m 0 r 0 (Array.length m);
    (Array.map (fun l -> l lxor mask) r, true)
  end

let of_twos r neg = if not neg then make 1 r else make (-1) (add_mag (trim (Array.map (fun l -> l lxor mask) r)) [| 1 |])

let bitop f fneg x y =
  let n = Stdlib.max (Array.length x.mag) (Array.length y.mag) + 1 in
  let a, na = twos x n and b, nb = twos y n in
  of_twos (Array.init n (fun i -> f a.(i) b.(i) land mask)) (fneg na nb)

let logand = bitop ( land ) ( && )
let logor = bitop ( lor ) ( || )
let logxor = bitop ( lxor ) ( <> )
let lognot x = pred (neg x)   (* ~x is -x - 1 *)

(* -- text --------------------------------------------------------------------------------- *)

let chunk = 1_000_000_000   (* 10**9 < base * 2: one division by a small number per 9 digits *)

let to_string x =
  if x.sign = 0 then "0"
  else begin
    let parts = ref [] and m = ref x.mag in
    while Array.length !m > 0 do
      let q, r = divmod_small !m chunk in
      parts := r :: !parts;
      m := q
    done;
    let b = Buffer.create (Array.length x.mag * 10) in
    if x.sign < 0 then Buffer.add_char b '-';
    (match !parts with
     | first :: rest ->
       Buffer.add_string b (string_of_int first);
       List.iter (fun p -> Buffer.add_string b (Printf.sprintf "%09d" p)) rest
     | [] -> ());
    Buffer.contents b
  end

(* Python's hex(), oct() and bin(): "-0x1f" for -31, base 2, 8 or 16 *)
let to_string_base radix x =
  let prefix, shift = match radix with 2 -> ("0b", 1) | 8 -> ("0o", 3) | 16 -> ("0x", 4) | _ -> invalid_arg "Bigint.to_string_base" in
  let digits = "0123456789abcdef" in
  let n = bit_length x in
  let count = Stdlib.max 1 ((n + shift - 1) / shift) in
  let b = Buffer.create (count + 3) in
  if x.sign < 0 then Buffer.add_char b '-';
  Buffer.add_string b prefix;
  for d = count - 1 downto 0 do
    let pos = d * shift in
    let limb = pos / bits and off = pos mod bits in
    let get i = if i < Array.length x.mag then x.mag.(i) else 0 in
    let v = ((get limb lsr off) lor (get (limb + 1) lsl (bits - off))) land ((1 lsl shift) - 1) in
    Buffer.add_char b digits.[v]
  done;
  Buffer.contents b

let digit_value c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'z' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'Z' -> Char.code c - Char.code 'A' + 10
  | _ -> 99

(* Digits in [radix] (2 to 36) from [s.[i]] to the end, with single underscores between
   digits, as Python's literals and int() write them; None if anything else is there. *)
let digits_of radix s i =
  let n = String.length s in
  if i >= n then None
  else begin
    let acc = ref [||] and ok = ref true and prev_digit = ref false in
    (* decimal: nine digits at a time *)
    let group = if radix = 10 then 9 else 1 in
    let pending = ref 0 and pending_n = ref 0 in
    let flush () =
      if !pending_n > 0 then begin
        let scale = if radix = 10 then int_of_float (10. ** float_of_int !pending_n) else radix in
        acc := mul_small_add !acc scale !pending;
        pending := 0;
        pending_n := 0
      end
    in
    let j = ref i in
    while !ok && !j < n do
      let c = s.[!j] in
      if c = '_' then (if not !prev_digit || !j + 1 >= n then ok := false; prev_digit := false)
      else begin
        let d = digit_value c in
        if d >= radix then ok := false
        else begin
          pending := (!pending * radix) + d;
          incr pending_n;
          if !pending_n = group then flush ();
          prev_digit := true
        end
      end;
      incr j
    done;
    if !ok && !prev_digit then (flush (); Some !acc) else None
  end

(* A decimal integer with an optional sign: "-123", "1_000". *)
let of_string_opt s =
  let n = String.length s in
  let sign, i = if n > 0 && s.[0] = '-' then (-1, 1) else if n > 0 && s.[0] = '+' then (1, 1) else (1, 0) in
  Option.map (make sign) (digits_of 10 s i)

let of_string s = match of_string_opt s with Some x -> x | None -> invalid_arg ("Bigint.of_string: " ^ s)

(* A Python integer literal: decimal, or 0x, 0o, 0b and their capitals, with underscores. The
   lexer has already rejected what Python rejects (a decimal literal with a leading zero). *)
let of_literal_opt s =
  let n = String.length s in
  let radix =
    if n > 2 && s.[0] = '0' then (match s.[1] with 'x' | 'X' -> 16 | 'o' | 'O' -> 8 | 'b' | 'B' -> 2 | _ -> 10) else 10 in
  if radix = 10 then Option.map (make 1) (digits_of 10 s 0)
  else
    (* a single underscore may follow the prefix: 0x_ff *)
    let i = if n > 3 && s.[2] = '_' then 3 else 2 in
    Option.map (make 1) (digits_of radix s i)

let of_literal s = match of_literal_opt s with Some x -> x | None -> invalid_arg ("Bigint.of_literal: " ^ s)

(* -- float -------------------------------------------------------------------------------- *)

(* The nearest float, ties to even, as CPython's float(n); infinity with the value's sign where
   CPython raises OverflowError (from 2**1024 - 2**970 on). *)
let to_float x =
  let n = bit_length x in
  let f =
    if n <= 62 then float_of_int (match to_int x with Some v -> Stdlib.abs v | None -> assert false)
    else begin
      (* 55 bits and a sticky bit: rounding those to 53 is rounding the whole value *)
      let shift = n - 55 in
      let q, lost = shr_mag x.mag shift in
      let m = match to_int (make 1 q) with Some v -> v | None -> assert false in
      ldexp (float_of_int (if lost then m lor 1 else m)) shift
    end
  in
  if x.sign < 0 then -.f else f

let pp fmt x = Format.pp_print_string fmt (to_string x)
