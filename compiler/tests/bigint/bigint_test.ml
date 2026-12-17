(* SPDX-License-Identifier: MIT *)
(* Syntax.Bigint against CPython: every line of cases.txt (gen_cases.py writes it with CPython),
   then properties that need no oracle: division checked by q * b + r = a with the remainder
   in range, over divisors whose limbs are drawn from the values that make Knuth's estimate
   wrong; text read back; literals; int64 at its ends. *)

module B = Syntax.Bigint

let failures = ref 0
let checked = ref 0

let fail fmt =
  Printf.ksprintf
    (fun s ->
      incr failures;
      if !failures <= 30 then prerr_endline s)
    fmt

let check what got want =
  incr checked;
  if got <> want then fail "%s: got %s, want %s" what got want

let s = B.to_string
let n = B.of_string

let run_line line =
  match String.split_on_char ' ' line with
  | [ op; a; b; r ] -> (
    let x = n a in
    let what = Printf.sprintf "%s %s %s" op a b in
    match op with
    | "add" -> check what (s (B.add x (n b))) r
    | "sub" -> check what (s (B.sub x (n b))) r
    | "mul" -> check what (s (B.mul x (n b))) r
    | "fdiv" -> check what (s (B.fdiv x (n b))) r
    | "fmod" -> check what (s (B.fmod x (n b))) r
    | "and" -> check what (s (B.logand x (n b))) r
    | "or" -> check what (s (B.logor x (n b))) r
    | "xor" -> check what (s (B.logxor x (n b))) r
    | "cmp" -> check what (string_of_int (B.compare x (n b))) r
    | "shl" -> check what (s (B.shift_left x (int_of_string b))) r
    | "shr" -> check what (s (B.shift_right x (int_of_string b))) r
    | "pow" -> check what (s (B.pow x (int_of_string b))) r
    | _ -> fail "unknown operation %s" op)
  | [ op; a; r ] -> (
    let x = n a in
    let what = Printf.sprintf "%s %s" op a in
    match op with
    | "neg" -> check what (s (B.neg x)) r
    | "not" -> check what (s (B.lognot x)) r
    | "hex" -> check what (B.to_string_base 16 x) r
    | "oct" -> check what (B.to_string_base 8 x) r
    | "bin" -> check what (B.to_string_base 2 x) r
    | "bit_length" -> check what (string_of_int (B.bit_length x)) r
    | "float" ->
      incr checked;
      let got = B.to_float x and want = float_of_string r in
      if not (Float.equal got want) then fail "%s: got %h, want %h" what got want
    | "int64" -> check what (match B.to_int64 x with Some v -> Int64.to_string v | None -> "none") r
    | "wrapped" -> check what (Int64.to_string (B.to_int64_wrapped x)) r
    | _ -> fail "unknown operation %s" op)
  | [ "" ] -> ()
  | _ -> fail "bad line: %s" line

let cases () =
  let ic = open_in "cases.txt" in
  (try
     while true do
       run_line (input_line ic)
     done
   with End_of_file -> ());
  close_in ic

(* a value of [k] limbs, each 0, 1, the top limb value, base - 1 or random *)
let edgy rng k =
  let limb () =
    match Random.State.int rng 6 with
    | 0 -> 0
    | 1 -> 1
    | 2 -> B.base - 1
    | 3 -> B.base / 2
    | 4 -> (B.base / 2) - 1
    | _ -> Random.State.bits rng land (B.base - 1)
  in
  let x = ref B.zero in
  for _ = 1 to k do
    x := B.add (B.shift_left !x B.bits) (B.of_int (limb ()))
  done;
  if Random.State.bool rng then B.neg !x else !x

let division () =
  let rng = Random.State.make [| 20261217 |] in
  for _ = 1 to 20000 do
    let a = edgy rng (1 + Random.State.int rng 12) and b = edgy rng (1 + Random.State.int rng 6) in
    if not (B.is_zero b) then begin
      incr checked;
      let q, r = B.fdivmod a b in
      let back = B.add (B.mul q b) r in
      let in_range = B.is_zero r || (B.sign r = B.sign b && B.compare (B.abs r) (B.abs b) < 0) in
      if not (B.equal back a && in_range) then fail "fdivmod %s %s: %s %s" (s a) (s b) (s q) (s r)
    end
  done

let text () =
  let rng = Random.State.make [| 7 |] in
  for _ = 1 to 2000 do
    let a = edgy rng (1 + Random.State.int rng 40) in
    check "of_string (to_string a)" (s (n (s a))) (s a)
  done;
  List.iter
    (fun (lit, want) ->
      check ("of_literal " ^ lit) (match B.of_literal_opt lit with Some x -> s x | None -> "none") want)
    [ ("0", "0"); ("1_000_000", "1000000"); ("0xff", "255"); ("0XFF", "255"); ("0x_f_f", "255");
      ("0o17", "15"); ("0b1010", "10"); ("0B_1", "1");
      ("340282366920938463463374607431768211456", "340282366920938463463374607431768211456");
      ("0x1_0000_0000_0000_0000", "18446744073709551616"); ("1__0", "none"); ("1_", "none");
      ("_1", "none"); ("0x", "none"); ("0x_", "none"); ("0b2", "none"); ("12a", "none"); ("", "none") ];
  List.iter
    (fun (str, want) -> check ("of_string_opt " ^ str) (match B.of_string_opt str with Some x -> s x | None -> "none") want)
    [ ("-0", "0"); ("+12", "12"); ("-000123", "-123"); ("-", "none"); ("1 2", "none") ]

let machine () =
  List.iter
    (fun v -> check "of_int64 / to_int64" (match B.to_int64 (B.of_int64 v) with Some w -> Int64.to_string w | None -> "none") (Int64.to_string v))
    [ 0L; 1L; -1L; Int64.max_int; Int64.min_int; Int64.add Int64.min_int 1L; 0x3fff_ffffL; 0x4000_0000L ];
  List.iter
    (fun v -> check "of_int" (s (B.of_int v)) (string_of_int v))
    [ 0; 1; -1; max_int; min_int; B.base; -B.base; B.base - 1 ];
  check "to_int max_int" (match B.to_int (B.of_int max_int) with Some v -> string_of_int v | None -> "none") (string_of_int max_int);
  check "to_int min_int" (match B.to_int (B.of_int min_int) with Some v -> string_of_int v | None -> "none") (string_of_int min_int);
  check "to_int 2**62" (match B.to_int (B.pow2 62) with Some v -> string_of_int v | None -> "none") "none";
  check "to_int64 2**63" (match B.to_int64 (B.pow2 63) with Some _ -> "some" | None -> "none") "none";
  check "to_int64 -2**63 - 1" (match B.to_int64 (B.pred (B.neg (B.pow2 63))) with Some _ -> "some" | None -> "none") "none";
  (match B.fdiv B.one B.zero with
   | _ -> fail "1 // 0 did not raise"
   | exception Division_by_zero -> incr checked);
  match B.shift_left B.one (-1) with
  | _ -> fail "1 << -1 did not raise"
  | exception Invalid_argument _ -> incr checked

let () =
  cases ();
  division ();
  text ();
  machine ();
  if !failures > 0 then (Printf.eprintf "bigint: %d of %d checks failed\n" !failures !checked; exit 1)
  else Printf.printf "bigint: %d checks passed\n" !checked
