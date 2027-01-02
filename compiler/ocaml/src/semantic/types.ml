(* SPDX-License-Identifier: MIT *)
(* Types: annotations read into types, unions, type parameters and their bounds, generic class instances, what may be
   a dict key, what a value fits (assignable, expect_ty) and matching types with type parameters to infer (unify).

   It is made of the files below, each of which uses only those before it; constant expressions, folded, are here. *)

open Hir
include Types_generics
include Types_keys
include Types_hints
include Types_protocols
include Types_dynamic
include Types_fit
module A = Syntax.Ast

(* -- constants ---------------------------------------------------------------------- *)

(* An int known when compiling: a literal, an int constant, or minus one. *)
let rec const_int (e : expr) =
  match e.e with
  | Int n -> Some n
  | Const { kint = Some n; _ } -> Some n
  | Neg x -> Option.map (fun n -> Syntax.Int_mode.wrap (Int64.neg n)) (const_int x)
  | _ -> None

(* ... on 64 bits *)
let fold_int_64 op a b : (int64 * bool) option =
  let open Int64 in
  match op with
  | A.Add -> let r = add a b in Some (r, logand (logxor a r) (logxor b r) < 0L)
  | A.Sub -> let r = sub a b in Some (r, logand (logxor a b) (logxor a r) < 0L)
  | A.Mult ->
    let r = mul a b in
    Some (r, a <> 0L && (div r a <> b || (a = -1L && b = min_int)))
  | A.Mod when b = -1L -> Some (0L, false)   (* min_int % -1 too, as CPython gives *)
  | A.FloorDiv | A.Mod ->
    if b = 0L then None   (* a fault when it runs *)
    else if a = min_int && b = -1L then Some (min_int, true)   (* -(min_int) wraps to itself *)
    else begin
      let q = div a b and r = rem a b in
      let adjust = r <> 0L && (r < 0L) <> (b < 0L) in
      Some ((if op = A.FloorDiv then (if adjust then sub q 1L else q) else (if adjust then add r b else r)), false)
    end
  (* & | ^ (~a is a ^ -1) and shifts: `(1 << 32) - 1` is a constant *)
  | A.BitAnd -> Some (logand a b, false)
  | A.BitOr -> Some (logor a b, false)
  | A.BitXor -> Some (logxor a b, false)
  | (A.LShift | A.RShift) when b < 0L -> None
  | A.RShift -> Some ((if b >= 63L then (if a < 0L then -1L else 0L) else shift_right a (to_int b)), false)
  | A.LShift ->
    if b >= 64L then Some (0L, a <> 0L)
    else let r = shift_left a (to_int b) in Some (r, shift_right r (to_int b) <> a)
  (* a constant exponent that is not negative (2 ** 10): a negative one is a float's *)
  | A.Pow when b < 0L ->
    None
  | A.Pow ->
    (* the wrapped power by squaring; CPython's value fits only for a base of 0, 1 or -1 or an
       exponent below 64 whose every partial product fits *)
    let rec wrapped r x k = if k = 0L then r else wrapped (if logand k 1L = 1L then mul r x else r) (mul x x) (shift_right_logical k 1) in
    let v = wrapped 1L a b in
    let exact =
      a = 0L || a = 1L || a = -1L
      || (b < 64L && (let rec go r k = k = 0 || (let m = mul r a in div m a = r && not (a = -1L && r = min_int) && go m (k - 1)) in go 1L (to_int b))) in
    Some (v, not exact)
  | _ -> None

(* ... on 32 bits, from the 64-bit result, whose low bits are the narrow one's *)
let fold_int_narrow _loc op a b =
  let narrowed (v, wrapped) = let w = Syntax.Int_mode.wrap v in (w, wrapped || not (Int64.equal w v)) in
  Option.map narrowed (fold_int_64 op a b)

(* a op b of constants, as compiled code computes it: wrapped modulo 2**N, as int arithmetic of N
   bits is (SPEC.md 3.3, 8.1 item 20; 64 with an int of any size, whose caller drops a wrapped one),
   with whether CPython's value differs (it does not fit in N bits: CPython's int is unbounded). A zero divisor is an error; a negative shift count or
   exponent is left to the run (ValueError; a float for a negative constant exponent). *)
let fold_int_wrapped loc op a b : (int64 * bool) option =
  if Syntax.Int_mode.narrow () then fold_int_narrow loc op a b else fold_int_64 op a b

let fold_int loc op a b = Option.map fst (fold_int_wrapped loc op a b)

(* The value of a constant int expression, folded (wrapped modulo 2**N). *)
let rec const_value (e : expr) : int64 option =
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None   (* wraps: not an int's value *)
  | Int n -> Some n
  | Const k -> k.kint
  | Neg x when !Syntax.Int_mode.bigint -> (match const_value x with Some v when v <> Int64.min_int -> Some (Int64.neg v) | _ -> None)
  | Neg x -> Option.map (fun v -> Syntax.Int_mode.wrap (Int64.neg v)) (const_value x)   (* -(min_int) wraps to itself *)
  | Arith (op, a, b) -> (
    (* (the right operand first: in a chain, n + m + ..., it is the short one, and one that is no
       constant ends the walk) *)
    let y = const_value b in
    match ((if y = None then None else const_value a), y) with
    | Some x, Some y when !Syntax.Int_mode.bigint -> (
      (* with big integers a value past 64 bits is not folded: computed when the program runs *)
      match fold_int_wrapped e.loc op x y with Some (v, false) -> Some v | _ -> None)
    | Some x, Some y -> fold_int e.loc op x y
    | _ -> None)
  | _ -> None

(* A constant int expression's exact value, of any size (big integers on: docs/design/integers.md
   section 1, rule 7; C9c): None where it is not a constant, a zero divides, a shift count or
   exponent is negative, or the value would pass [big_fold_bits] (computed when the program
   runs instead). *)
let big_fold_bits = 1_000_000

let rec const_big (e : expr) : Syntax.Bigint.t option =
  let module B = Syntax.Bigint in
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None
  | BigInt b -> Some b
  | Int n -> Some (B.of_int64 n)
  | Const k -> (match (k.kint, k.kvalue.e) with Some n, _ -> Some (B.of_int64 n) | None, BigInt b -> Some b | _ -> None)
  | Neg x -> Option.map B.neg (const_big x)
  | Arith (op, a, b) -> (
    let y = const_big b in   (* (first, as const_value's) *)
    match ((if y = None then None else const_big a), y) with
    | Some x, Some y -> (
      (* (compared so that no count overflows: 3 ** (2**62 - 1)) *)
      let small_count y = match B.to_int y with Some k when k >= 0 -> Some k | _ -> None in
      match op with
      | A.Add -> Some (B.add x y)
      | A.Sub -> Some (B.sub x y)
      | A.Mult -> if B.bit_length x + B.bit_length y > big_fold_bits then None else Some (B.mul x y)
      | A.FloorDiv -> if B.is_zero y then None else Some (B.fdiv x y)
      | A.Mod -> if B.is_zero y then None else Some (B.fmod x y)
      | A.BitAnd -> Some (B.logand x y)
      | A.BitOr -> Some (B.logor x y)
      | A.BitXor -> Some (B.logxor x y)
      | A.LShift -> (
        match small_count y with
        | Some k when B.is_zero x -> ignore k; Some B.zero
        | Some k when k <= big_fold_bits - B.bit_length x -> Some (B.shift_left x k)
        | _ -> None)
      | A.RShift -> (
        match small_count y with
        | Some k -> Some (B.shift_right x (min k (B.bit_length x + 1)))
        | None when B.sign y > 0 -> Some (if B.sign x < 0 then B.minus_one else B.zero)
        | None -> None)
      | A.Pow -> (
        match small_count y with
        | Some k when B.is_zero x || B.equal (B.abs x) B.one || k <= big_fold_bits / B.bit_length x -> Some (B.pow x k)
        | _ -> None)
      | _ -> None)
    | _ -> None)
  | _ -> Option.map B.of_int64 (const_value e)

(* A constant int expression as the value it folds to: an Int where it fits 64 bits, else a
   BigInt (big integers on); None where it does not fold. *)
let exact_int_const (x : expr) : expr option =
  match const_big x with
  | Some b -> (
    match Syntax.Bigint.to_int64 b with
    | Some n -> Some { x with e = Int n }
    | None -> Some { x with e = BigInt b })
  | None -> None

(* Whether an int expression is a constant the compiler folds: a 64-bit value, or with big
   integers one of any size (the lowering writes it as a literal, Lexpr's BigInt case), so it
   cannot raise where the program runs. *)
let int_folded (e : expr) =
  e.ty = TInt && (const_value e <> None || (!Syntax.Int_mode.bigint && const_big e <> None))

(* Whether a constant int expression's folding wrapped nowhere: its value is CPython's, and
   C++ can compute it as written (std::int64_t arithmetic, whose overflow is undefined). *)
let rec const_exact (e : expr) =
  match e.e with
  | Neg x -> const_exact x && const_value x <> Some (Syntax.Int_mode.min_value ())
  | Arith (op, a, b) -> (
    const_exact a && const_exact b
    && match (const_value a, const_value b) with
    | Some x, Some y -> (match fold_int_wrapped e.loc op x y with Some (_, wrapped) -> not wrapped | None -> true)
    | _ -> true)
  | _ -> true

(* What the checker knows of a constant int expression against CPython's value of it: its
   wrapped value [w], [f] a float near CPython's value, and whether [w] is CPython's value modulo
   2**N ([consistent]: + - * << ** & | ^ and unary minus keep that; // % >> of a value past N
   bits lose it). Where it is consistent and [f] is nearer [w] than any other value congruent to
   it, [w] is CPython's value itself: `2**63 - 1` wraps on the way and is exact at the end. *)
type folded = { w : int64; f : float; consistent : bool }

let exact_fold (k : folded) =
  k.consistent && Float.abs k.f < 0x1p100 && Float.abs (k.f -. Int64.to_float k.w) < (if Syntax.Int_mode.narrow () then 0x1p30 else 0x1p62)

let rec folded (e : expr) : folded option =
  let known w = Some { w; f = Int64.to_float w; consistent = true } in
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None
  | Int n -> known n
  | Const { kint = Some n; _ } -> known n   (* a constant's own declaration was warned about *)
  | Neg x -> Option.map (fun k -> { w = Syntax.Int_mode.wrap (Int64.neg k.w); f = -.k.f; consistent = k.consistent }) (folded x)
  | Arith (op, a, b) -> (
    match (folded a, folded b, const_value e) with
    | Some x, Some y, Some w ->
      let both = exact_fold x && exact_fold y in
      let ring f = Some { w; f; consistent = x.consistent && y.consistent } in
      (match op with
       | A.Add -> ring (x.f +. y.f)
       | A.Sub -> ring (x.f -. y.f)
       | A.Mult -> ring (x.f *. y.f)
       | A.Pow -> ring (Float.pow x.f y.f)
       | A.LShift -> ring (Float.ldexp x.f (Int64.to_int (Int64.min y.w 4096L)))
       | A.FloorDiv when both -> Some { w; f = Float.floor (x.f /. y.f); consistent = true }   (* min_int // -1 *)
       | A.BitAnd when (exact_fold x && Int64.compare x.w 0L >= 0) || (exact_fold y && Int64.compare y.w 0L >= 0) ->
         known w   (* a mask that is not negative bounds it *)
       | (A.BitAnd | A.BitOr | A.BitXor) when both -> known w
       | (A.BitAnd | A.BitOr | A.BitXor) -> Some { w; f = Float.nan; consistent = x.consistent && y.consistent }
       | _ when both -> known w   (* % and >> of values that fit *)
       | _ -> Some { w; f = Float.nan; consistent = false })
    | _ -> None)
  | _ -> None

let wrapped_what () = Printf.sprintf "this constant does not fit in %d bits" (Syntax.Int_mode.word_bits ())

(* Where the checker makes a constant int operation [e] (of operands [xs]): a cpython-diff
   warning if its wrapped value is not CPython's, and none left at its operands, whose own
   warnings this one replaces (`2**63 - 1` is exact, though 2**63 wraps): only the outermost
   operation of a constant expression keeps one. *)
let warn_wrapped (e : expr) (xs : expr list) =
  (* (a standard module knows the int's size: sys.maxsize + 1 < 0 asks it) *)
  if not !Syntax.Int_mode.bigint && not (Stdmods.in_std_module ()) then begin
  let wrapped_what = wrapped_what () in
  let prefix = String.length wrapped_what in
  let mine (w : Syntax.Diag.warning) =
    w.wtag = Syntax.Diag.Diff && String.length w.what >= prefix && String.sub w.what 0 prefix = wrapped_what
    && List.exists (fun (x : expr) -> x.loc = w.wloc) xs in
  (* only where [e] folds too: `x + 2**64` keeps its operand's warning *)
  if folded e <> None then
    Syntax.Diag.warnings := List.filter (fun w -> not (mine w)) !Syntax.Diag.warnings;
  match folded e with
  | Some k when not (exact_fold k) ->
    Syntax.Diag.warn Syntax.Diag.Diff e.loc ~hint:(Printf.sprintf "keep the value within %d bits, or write the wrapped value itself" (Syntax.Int_mode.word_bits ()))
      "%s: int arithmetic wraps it to %Ld, where CPython gives another int" wrapped_what k.w
  | _ -> ()
  end

(* `(x << n) & mask` or `mask & (x << n)` on ints, the mask a constant that is not negative and
   the shift not a constant itself: x, n and the mask. Lexpr lowers it unchecked
   (snakehead::lshift_masked), and Effects knows it fails only on a negative count. *)
let masked_shift (e : expr) (a : expr) (b : expr) =
  let shift (s : expr) (m : expr) =
    match (s.e, const_value m) with
    | Arith (A.LShift, x, n), Some mask
      when s.ty = TInt && x.ty = TInt && n.ty = TInt && m.ty = TInt && Int64.compare mask 0L >= 0
           && const_value s = None ->
      Some (x, n, mask)
    | _ -> None in
  if e.ty <> TInt then None else match shift a b with Some r -> Some r | None -> shift b a

let () =
  Implicit.equal_hook := equal_ty;
  Implicit.joins_functions := (fun () -> !Implicit.active);
  (* (asked between the modules too, of what their runs found) *)
  Implicit.joins_hinted := (fun () -> Hashtbl.length marked_mods > 0 || Hashtbl.length mixed_mods > 0);
  Implicit.union_hook := (fun ts -> union_ty A.no_loc (List.map (fun t -> (A.no_loc, t)) ts))
