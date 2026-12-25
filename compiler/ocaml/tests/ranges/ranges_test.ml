(* SPDX-License-Identifier: MIT *)
(* The operations of 2.3 over every range of [-L, L] (and ranges missing a bound, as a window
   of [-W, W]) against the values they hold, pair by pair: +, -, *, //, unary -, abs, <<, >>,
   ** of a constant, min and max must give exactly the smallest and largest result (of the
   pairs that do not raise); %, &, | and ^ must hold every result. The cut at 128 bits and
   the bound's text are checked last. *)

module R = Semantic.Ranges
module B = Syntax.Bigint
module A = Syntax.Ast

let failures = ref 0
let checks = ref 0

let fail fmt = Printf.ksprintf (fun s -> incr failures; if !failures <= 30 then print_endline s) fmt

let l = 7
let w = 40

let show (r : R.range) = Printf.sprintf "[%s, %s]" (R.show_bound r.lo) (R.show_bound r.hi)

(* the ranges taken: every [a, b] of [-L, L], and some missing a bound *)
let ranges =
  let full = List.concat_map (fun a -> List.init (l - a + 1) (fun k -> R.of_ints (B.of_int a) (B.of_int (a + k)))) (List.init (2 * l + 1) (fun i -> i - l)) in
  let half = List.concat_map (fun a -> [ R.make (R.Fin (B.of_int a)) R.PosInf; R.make R.NegInf (R.Fin (B.of_int a)) ]) [ -3; 0; 2 ] in
  full @ half @ [ R.make R.NegInf R.PosInf ]

(* the values of a range, a missing bound read as the window's *)
let values (r : R.range) =
  let lo = match r.lo with Fin x -> Option.get (B.to_int x) | _ -> -w in
  let hi = match r.hi with Fin x -> Option.get (B.to_int x) | _ -> w in
  List.init (max 0 (hi - lo + 1)) (fun i -> lo + i)

let exact_window (r : R.range) = R.is_full r

let inside (r : R.range) v =
  let v = R.Fin (B.of_int v) in
  R.bcmp r.lo v <= 0 && R.bcmp v r.hi <= 0

let pyfloordiv a b = let q = a / b in if (a mod b <> 0) && ((a < 0) <> (b < 0)) then q - 1 else q
let pymod a b = a - b * pyfloordiv a b

let rec ipow a n = if n = 0 then 1 else a * ipow a (n - 1)

(* [op] on the ranges against [f] on their values (None: that pair raises) *)
let check2 name ~exact (op : R.range -> R.range -> R.range) (f : int -> int -> int option) =
  List.iter (fun a ->
      List.iter (fun b ->
          let r = op a b in
          let results = List.concat_map (fun x -> List.filter_map (fun y -> f x y) (values b)) (values a) in
          incr checks;
          List.iter (fun v -> if not (inside r v) then fail "%s %s %s = %s misses %d" (show a) name (show b) (show r) v) results;
          if exact && results <> [] && exact_window a && exact_window b then begin
            let lo = List.fold_left min max_int results and hi = List.fold_left max min_int results in
            if not (R.is_full r && R.bcmp r.lo (R.Fin (B.of_int lo)) = 0 && R.bcmp r.hi (R.Fin (B.of_int hi)) = 0) then
              fail "%s %s %s = %s, not [%d, %d]" (show a) name (show b) (show r) lo hi
          end) ranges) ranges

let check1 name ~exact (op : R.range -> R.range) (f : int -> int) =
  List.iter (fun a ->
      let r = op a in
      let results = List.map f (values a) in
      incr checks;
      List.iter (fun v -> if not (inside r v) then fail "%s %s = %s misses %d" name (show a) (show r) v) results;
      if exact && exact_window a then begin
        let lo = List.fold_left min max_int results and hi = List.fold_left max min_int results in
        if not (R.bcmp r.lo (R.Fin (B.of_int lo)) = 0 && R.bcmp r.hi (R.Fin (B.of_int hi)) = 0) then
          fail "%s %s = %s, not [%d, %d]" name (show a) (show r) lo hi
      end) ranges

let () =
  check2 "+" ~exact:true R.add (fun a b -> Some (a + b));
  check2 "-" ~exact:true R.sub (fun a b -> Some (a - b));
  check2 "*" ~exact:true R.mul (fun a b -> Some (a * b));
  check2 "//" ~exact:true R.floordiv (fun a b -> if b = 0 then None else Some (pyfloordiv a b));
  check2 "%" ~exact:false R.modulo (fun a b -> if b = 0 then None else Some (pymod a b));
  check2 "&" ~exact:false R.bitand (fun a b -> Some (a land b));
  check2 "|" ~exact:false (R.bitor_xor ~xor:false) (fun a b -> Some (a lor b));
  check2 "^" ~exact:false (R.bitor_xor ~xor:true) (fun a b -> Some (a lxor b));
  (* a shift's count is small: values of the window would leave the machine's int *)
  let count r = R.bcmp r.R.hi (R.Fin (B.of_int 8)) <= 0 in
  check2 "<<" ~exact:true (fun a n -> if count n then R.shift ~left:true a n else R.shift ~left:true a n)
    (fun a n -> if n < 0 then None else if n > 20 then None else Some (a lsl n));
  check2 ">>" ~exact:true (R.shift ~left:false) (fun a n -> if n < 0 then None else Some (a asr min n 62));
  check2 "min" ~exact:true R.min_ (fun a b -> Some (min a b));
  check2 "max" ~exact:true R.max_ (fun a b -> Some (max a b));
  check1 "-" ~exact:true R.neg (fun a -> -a);
  check1 "abs" ~exact:true R.abs_ abs;
  for n = 0 to 5 do
    check1 (Printf.sprintf "** %d of" n) ~exact:true (fun a -> R.power a (Int64.of_int n)) (fun a -> ipow a n)
  done;
  (* % by one constant keeps the run of values it maps without wrapping *)
  let m7 = R.of_ints (B.of_int 7) (B.of_int 7) in
  let r = R.modulo (R.of_ints (B.of_int 15) (B.of_int 19)) m7 in
  incr checks;
  if show r <> "[1, 5]" then fail "[15, 19] %% 7 = %s, not [1, 5]" (show r);
  (* 128 bits: 2**100 * 2**100 has none, 2**63 * 2**63 has one *)
  let p k = R.of_ints (B.pow2 k) (B.pow2 k) in
  incr checks;
  if R.is_full (R.mul (p 100) (p 100)) then fail "2**100 * 2**100 has a range";
  incr checks;
  if not (R.is_full (R.mul (p 63) (p 63))) then fail "2**63 * 2**63 has no range";
  incr checks;
  if (R.mul (p 100) (p 100)).why <> Some "leaves 128 bits" then fail "2**200 does not say it leaves 128 bits";
  (* the cut: 2**127 - 1 is kept, 2**127 is not *)
  incr checks;
  if not (R.is_full (R.add (p 126) (R.of_ints (B.pred (B.pow2 126)) (B.pred (B.pow2 126))))) then fail "2**127 - 1 is cut";
  incr checks;
  if R.is_full (R.add (p 126) (p 126)) then fail "2**127 is kept";
  (* held: 64 bits, 128 bits *)
  incr checks;
  if R.width (p 62) <> R.H64 || R.width (p 63) <> R.H128 || R.width (R.make R.NegInf R.zero) <> R.Tagged then fail "width";
  (* the text of bounds *)
  List.iter (fun (x, s) ->
      incr checks;
      let got = R.show_bound (Fin x) in
      if got <> s then fail "show_bound: %s, not %s" got s)
    [ (B.of_int 999_999, "999999"); (B.pow2 60, "2**60"); (B.pred (B.pow2 31), "2**31 - 1"); (B.neg (B.pow2 63), "-2**63");
      (B.sub (B.pow2 91) (B.pow2 60), "2**91 - 2**60"); (B.add (B.neg (B.pow2 62)) (B.pow2 31), "-2**62 + 2**31");
      (B.of_int 2_997_000, "2997000"); (B.add (B.pow2 60) (B.of_int 364), "2**60 + 364") ];
  Printf.printf "ranges: %d of %d checks failed\n" !failures !checks;
  if !failures > 0 then exit 1
