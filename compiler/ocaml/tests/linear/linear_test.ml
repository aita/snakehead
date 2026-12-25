(* SPDX-License-Identifier: MIT *)
(* Semantic.Linear against brute force: random inequalities over three atoms in a small box.
   A goal it proves must hold at every point of the box the hypotheses hold at, and each bound
   it gives too; a certificate, also one altered at random, that Linear.check accepts must have
   hypotheses no point satisfies. How many true goals are not proven is counted, and must stay
   small: the procedure is not complete, but it should not get worse unseen. Then the
   examples of the design note, and the limits. *)

module L = Semantic.Linear

let failures = ref 0
let checks = ref 0
let fail fmt = Printf.ksprintf (fun s -> incr failures; if !failures <= 30 then print_endline s) fmt
let expect what b = incr checks; if not b then fail "%s" what

let term k cs : L.term = { k; cs = List.filter (fun (_, c) -> c <> 0) (List.sort compare cs) }
let name a = if a < 0 then "v" else String.make 1 (Char.chr (Char.code 'a' + a mod 26))
let show t = L.show_fact name t

let box = 4
let points =
  let r = List.init ((2 * box) + 1) (fun i -> i - box) in
  List.concat_map (fun x -> List.concat_map (fun y -> List.map (fun z -> [| x; y; z |]) r) r) r

let value (p : int array) (t : L.term) = List.fold_left (fun acc (a, c) -> acc + (c * p.(a))) t.k t.cs
let holds p t = value p t >= 0

let random_term st ~factor ~const =
  let f () = Random.State.int st ((2 * factor) + 1) - factor in
  term (Random.State.int st ((2 * const) + 1) - const) [ (0, f ()); (1, f ()); (2, f ()) ]

let in_box = List.concat_map (fun a -> [ term box [ (a, 1) ]; term box [ (a, -1) ] ]) [ 0; 1; 2 ]

let () =
  let st = Random.State.make [| 20261223 |] in
  let rounds = 6000 in
  let truths = ref 0 and missed = ref 0 and proofs = ref 0 and settled = ref 0 in
  for i = 1 to rounds do
    let factor = 1 + (i mod 3) and const = 2 + (i mod 5) in
    let hyps = List.init (1 + Random.State.int st 4) (fun _ -> random_term st ~factor ~const) in
    let goal = random_term st ~factor ~const in
    let all = hyps @ in_box in
    let inside = List.filter (fun p -> List.for_all (holds p) hyps) points in
    let truth = List.for_all (fun p -> holds p goal) inside in
    let text () = String.concat ", " (List.map show hyps) ^ " |- " ^ show goal in
    incr checks;
    (match L.prove all goal with
     | Some c ->
       incr proofs;
       if not truth then fail "proven, and false: %s" (text ());
       if not (L.check c) then fail "a certificate that does not check: %s" (text ());
       (* altered: a factor, a divisor or a line changed *)
       List.iteri (fun k (_ : L.step) ->
           let bad = { c with steps = List.mapi (fun j (s : L.step) ->
               if j <> k then s
               else match Random.State.int st 3 with
                 | 0 -> { s with div = s.div + 1 }
                 | 1 -> { s with parts = List.map (fun (l, m) -> (l, m + Random.State.int st 2)) s.parts }
                 | _ -> { s with parts = List.map (fun (l, m) -> ((l + 1) mod (Array.length c.hyps + j + 1), m)) s.parts }) c.steps } in
           incr checks;
           if L.check bad && List.exists (fun p -> Array.for_all (holds p) bad.hyps) points then
             fail "an altered certificate accepted: %s" (text ())) c.steps
     | None -> ());
    (* (hypotheses that hold nowhere prove anything; the search does not look for that) *)
    if truth && inside <> [] then begin
      incr truths;
      if L.prove all goal = None then incr missed
    end;
    if L.impossible all <> None && inside <> [] then fail "called impossible: %s" (text ());
    (* the bounds of the goal's term *)
    let lo, hi = try L.bounds all goal with L.Impossible -> if inside <> [] then fail "called impossible: %s" (text ()); (None, None) in
    (match L.bound ~low:true all goal, L.bound ~low:false all goal with
     | exception L.Impossible -> ()
     | low, high ->
       (* each bound as a goal of its own: its certificate, from the same hypotheses *)
       let one low (b : L.bound) =
         if not (L.is_const goal) then begin
           incr checks;
           incr settled;
           let g, c = L.settled ~low goal b in
           let negated = L.plus (L.neg g) (-1) in
           if not (L.check c && L.equal g (if low then L.plus goal (-b.at) else L.sub (L.const b.at) goal)
                     && Array.for_all (fun h -> L.equal h negated || List.exists (L.equal h) all) c.hyps) then
             fail "a bound's certificate: %s" (text ())
         end in
       Option.iter (one true) low;
       Option.iter (one false) high);
    incr checks;
    List.iter (fun p ->
        let v = value p goal in
        if (match lo with Some l -> v < l | None -> false) || (match hi with Some h -> v > h | None -> false) then
          fail "a bound that does not hold: %s" (text ())) inside
  done;
  Printf.printf "linear: %d bounds have a certificate\n" !settled;
  Printf.printf "linear: %d questions, %d proven, %d of %d true ones not proven\n" rounds !proofs !missed !truths;
  if !missed * 25 > !truths then fail "more than 4%% of the true goals are not proven";

  (* lo <= (lo + hi) // 2 < hi for lo < hi: q = (lo + hi) // 2 is 2q <= lo + hi <= 2q + 1 *)
  let lo = L.atom 0 and hi = L.atom 1 and q = L.atom 2 and n = L.atom 3 in
  let le a b = L.sub b a and lt a b = L.plus (L.sub b a) (-1) in
  let twice = L.scale 2 q in
  let half = [ le twice (L.add lo hi); le (L.add lo hi) (L.plus twice 1) ] in
  let search = half @ [ lt lo hi; le (L.const 0) lo; le hi n ] in
  expect "lo <= mid" (L.prove search (le lo q) <> None);
  expect "mid < hi" (L.prove search (lt q hi) <> None);
  expect "mid < n" (L.prove search (lt q n) <> None);
  expect "not mid < hi - 1" (L.prove search (lt q (L.plus hi (-1))) = None);
  (* the rounding: 2a <= 2b + 1 gives a <= b *)
  expect "2a <= 2b + 1" (L.prove [ le (L.scale 2 lo) (L.plus (L.scale 2 hi) 1) ] (le lo hi) <> None);
  (* a chain of comparisons *)
  let chain k = List.init k (fun i -> lt (L.atom i) (L.atom (i + 1))) in
  expect "a chain of 40" (L.prove (chain 40) (L.plus (L.sub (L.atom 40) (L.atom 0)) (-40)) <> None);
  expect "a chain of 40, one less" (L.prove (chain 40) (L.plus (L.sub (L.atom 40) (L.atom 0)) (-41)) = None);
  (* a factor times one: the exact product, or none, also where OCaml's 63 bits wrap *)
  let module B = Syntax.Bigint in
  let big_of n = B.of_int64 (Int64.of_int n) in
  let sizes = [ 1; 2; 3; 7; 8; 1 lsl 15; (1 lsl 30) - 1; 1 lsl 30; 1 lsl 31; (1 lsl 60) - 1; 1 lsl 60; (1 lsl 60) + 1; max_int - 1; max_int ] in
  let signed = 0 :: min_int :: List.concat_map (fun n -> [ n; -n ]) sizes in
  List.iter (fun m -> List.iter (fun c -> if c <> 0 && c <> min_int && abs c < L.max_factor then begin
      let right k limit = B.compare (B.abs (B.mul (big_of m) (big_of k))) (big_of limit) <= 0 in
      let same (t : L.term) k = B.compare (B.mul (big_of m) (big_of k)) (big_of t.k) = 0 in
      expect (Printf.sprintf "%d * (%d * a)" m c) (match L.scale m (term 0 [ (0, c) ]) with
          | { cs = [ (0, f) ]; k = 0 } -> right c (L.max_factor - 1) && same (L.const f) c
          | { cs = []; k = 0 } -> m = 0
          | _ -> false
          | exception L.Big -> not (right c (L.max_factor - 1)));
      expect (Printf.sprintf "%d * %d" m c) (match L.scale m (L.const c) with t -> t.cs = [] && right c L.max_const && same t c | exception L.Big -> not (right c L.max_const)) end) signed) signed;
  (* the limits: an answer, not a number that wraps *)
  let big = L.max_const in
  expect "a constant past the limit" (match L.plus (L.const big) 1 with exception L.Big -> true | _ -> false);
  expect "a factor past the limit" (match L.scale (1 lsl 20) (L.scale (1 lsl 20) lo) with exception L.Big -> true | _ -> false);
  expect "sums at the limit" (L.prove [ L.plus lo (-big); L.plus (L.neg lo) (-big) ] (L.const (-1)) = None);
  let dense = List.init 60 (fun i -> term (i mod 7) (List.init 12 (fun a -> (a, ((i * (a + 3)) mod 11) - 5)))) in
  ignore (L.prove dense (L.atom 0));
  expect "an empty certificate" (not (L.check { hyps = [||]; steps = [] }));
  expect "a negative factor" (not (L.check { hyps = [| L.const 1 |]; steps = [ { parts = [ (0, -1) ]; div = 1 } ] }));
  expect "a line of its own" (not (L.check { hyps = [| L.const (-1) |]; steps = [ { parts = [ (1, 1) ]; div = 1 } ] }));
  expect "a divisor that does not divide" (not (L.check { hyps = [| L.plus lo (-1); L.neg lo |]; steps = [ { parts = [ (0, 1); (1, 1) ]; div = 0 } ] }));
  Printf.printf "linear: %d of %d checks failed\n" !failures !checks;
  if !failures > 0 then exit 1
