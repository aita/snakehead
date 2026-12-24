(* SPDX-License-Identifier: MIT *)
(* The prover of docs/design/relations.md, section 4: linear inequalities over the integers.

   An atom is an integer nobody changes, by its number; a term a sum of atoms with constant
   factors and a constant; a fact the statement `term >= 0`. [prove] says whether a goal
   follows from hypotheses, by Fourier-Motzkin elimination with the constant rounded after each
   addition, and gives a certificate; [check] computes a certificate again, and shares nothing
   with the search but the arithmetic of terms. The module knows nothing of Python.

   The answers are the same on every machine: the limits are counts, and the order of the
   elimination is fixed. OCaml's 63-bit ints hold every number: a factor of 2**30 or more, or a
   constant above 2**62 - 2, is an inequality left out ([Big]), never one rounded. *)

(* -- terms -------------------------------------------------------------------------- *)

(* the constant, and the atoms with their factors: by atom, increasing, no factor 0 *)
type term = { k : int; cs : (int * int) list }

exception Big

let max_factor = 1 lsl 30
let max_const = max_int - 1

let const_ok k = if k > max_const || k < -max_const then raise Big else k
let factor_ok c = if c >= max_factor || c <= -max_factor then raise Big else c

(* a + b, where neither the sum nor OCaml's addition passes the limit *)
let add_const a b =
  let s = a + b in
  if (a >= 0) = (b >= 0) && (s >= 0) <> (a >= 0) then raise Big else const_ok s

let const k = { k = const_ok k; cs = [] }
let atom a = { k = 0; cs = [ (a, 1) ] }

let add x y =
  let rec go xs ys =
    match (xs, ys) with
    | [], r | r, [] -> r
    | ((a, c) as p) :: xs', ((b, d) as q) :: ys' ->
      if a < b then p :: go xs' ys
      else if b < a then q :: go xs ys'
      else
        let s = factor_ok (c + d) in
        if s = 0 then go xs' ys' else (a, s) :: go xs' ys'
  in
  { k = add_const x.k y.k; cs = go x.cs y.cs }

(* m * k where neither passes [limit], k being inside it: tested by a division, before OCaml's
   63 bits can wrap (m is any int: a program's constant) *)
let times ~limit m k =
  if k <> 0 && (m = min_int || abs m > limit / abs k) then raise Big else m * k

let mul_const = times ~limit:max_const

let scale m x =
  if m = 0 then const 0
  else { k = mul_const m x.k; cs = List.map (fun (a, c) -> (a, times ~limit:(max_factor - 1) m c)) x.cs }

let neg x = scale (-1) x

(* a goal's negation, -g - 1 >= 0: a constant at the limit goes one past it, which an int holds *)
let negated g = { k = -g.k - 1; cs = List.map (fun (a, c) -> (a, -c)) g.cs }
let sub x y = add x (neg y)
let plus x n = { x with k = add_const x.k n }
let is_const x = x.cs = []

let rec same_atoms (x : (int * int) list) (y : (int * int) list) =
  x == y || match (x, y) with (a, c) :: x, (b, d) :: y -> a = b && c = d && same_atoms x y | [], [] -> true | _ -> false

let equal (x : term) (y : term) = x == y || (x.k = y.k && same_atoms x.cs y.cs)

let compare (x : term) (y : term) =
  let rec go (x : (int * int) list) (y : (int * int) list) = match (x, y) with
    | [], [] -> 0
    | [], _ -> -1
    | _, [] -> 1
    | (a, c) :: x, (b, d) :: y -> if a <> b then Int.compare a b else if c <> d then Int.compare c d else go x y in
  if x.k <> y.k then Int.compare x.k y.k else go x.cs y.cs
let atoms x = List.map fst x.cs
let factor (a : int) x =
  let rec go = function [] -> 0 | (b, c) :: r -> if a = b then c else go r in
  go x.cs

(* x with each atom replaced by the term [f] gives it *)
let subst f x = List.fold_left (fun acc (a, c) -> add acc (match f a with Some t -> scale c t | None -> { k = 0; cs = [ (a, c) ] })) (const x.k) x.cs

let rec gcd a b = if b = 0 then a else gcd b (a mod b)

(* the floor quotient, d > 0 *)
let fdiv k d = if k >= 0 then k / d else -((-k - 1) / d) - 1

(* d divides every factor: over integers t >= 0 is then t / d >= 0 with the constant rounded
   down *)
let divide d x = if d = 1 then x else { k = fdiv x.k d; cs = List.map (fun (a, c) -> (a, c / d)) x.cs }

(* -- certificates -------------------------------------------------------------------- *)

(* One line of a derivation: a sum of earlier lines (a hypothesis or a step, numbered from 0,
   the hypotheses first) times factors above 0, divided by [div]. *)
type step = { parts : (int * int) list; div : int }

type cert = { hyps : term array; steps : step list }

(* The last line of a certificate, computed from its hypotheses, or None where a step breaks a
   rule: each line is true of integers of which the hypotheses are. *)
let derive (c : cert) : term option =
  let lines = Array.append c.hyps (Array.make (List.length c.steps) (const 0)) in
  let n = Array.length c.hyps in
  let step i s =
    let sum = List.fold_left (fun acc (l, m) ->
        if l < 0 || l >= i || m <= 0 then raise Exit;
        add acc (scale m lines.(l))) (const 0) s.parts in
    if s.div <= 0 || List.exists (fun (_, f) -> f mod s.div <> 0) sum.cs then raise Exit;
    lines.(i) <- divide s.div sum;
    i + 1
  in
  match List.fold_left step n c.steps with
  | 0 -> None
  | i -> Some lines.(i - 1)
  | exception (Exit | Big) -> None

(* Whether a certificate shows its hypotheses cannot all hold: its last line is a constant
   below 0. *)
let check c = match derive c with Some t -> is_const t && t.k < 0 | None -> false

(* -- the search ---------------------------------------------------------------------- *)

(* the limits: additions made for one question, and lines alive at once *)
let max_additions = 100
let max_live = 60

(* every addition made since the caller set it to 0: a function's questions together have a limit
   too (Relations) *)
let spent = ref 0

(* A line of the elimination: its factors by column (the atoms of the question, oldest first),
   its constant, how it was made (no part: a hypothesis), and whether the question's own line is
   among what it was made of. *)
type line = { f : int array; c : int; made : step; asked : bool; hash : int; mutable live : bool; mutable next : int  (** the line before it in its bucket *) }

exception Found of int
exception Give_up

type search = {
  column : int array;  (** the atoms *)
  mutable lines : line array;
  mutable count : int;
  mutable alive : int;  (** the lines not eliminated yet (live) *)
  buckets : int array;  (** the last line of each hash, or -1 *)
  mutable from : int;  (** no line before this one is live *)
  pos : int array;  (** how many live lines have the atom with a factor above 0, and below *)
  neg : int array;
  mutable additions : int;
  mutable asking : int;  (** the live lines made of the question's *)
}

let no_step = { parts = []; div = 1 }

let tally s l d =
  for j = 0 to Array.length l.f - 1 do
    let x = Array.unsafe_get l.f j in
    if x > 0 then s.pos.(j) <- s.pos.(j) + d else if x < 0 then s.neg.(j) <- s.neg.(j) + d
  done;
  s.alive <- s.alive + d;
  if l.asked then s.asking <- s.asking + d

let drop s l =
  l.live <- false;
  tally s l (-1)

let same (a : int array) (b : int array) =
  let rec go j = j < 0 || (Array.unsafe_get a j = Array.unsafe_get b j && go (j - 1)) in
  go (Array.length a - 1)

let rec all_zero (f : int array) j = j < 0 || (Array.unsafe_get f j = 0 && all_zero f (j - 1))

(* A line found: kept where no live line says as much of the same sum of atoms, in place of one
   that says less. Raises [Found] at a constant below 0. *)
let consider s (l : line) =
  if s.count >= Array.length s.lines then s.lines <- Array.append s.lines (Array.make (Array.length s.lines) l);
  let i = s.count in
  s.lines.(i) <- l;
  s.count <- i + 1;
  if all_zero l.f (Array.length l.f - 1) then begin
    if l.c < 0 then raise (Found i)
  end
  else begin
    let rec like j =
      if j < 0 then -1
      else
        let m = s.lines.(j) in
        if m.live && m.hash = l.hash && same m.f l.f then j else like m.next in
    let b = l.hash land (Array.length s.buckets - 1) in
    let j = like s.buckets.(b) in
    if j < 0 || s.lines.(j).c > l.c then begin
      if j >= 0 then drop s s.lines.(j);
      l.live <- true;
      l.next <- s.buckets.(b);
      s.buckets.(b) <- i;
      tally s l 1
    end
  end

let hash (f : int array) =
  let h = ref 17 in
  for j = 0 to Array.length f - 1 do h := (!h * 1000003) + Array.unsafe_get f j done;
  !h

(* The sum of two lines that cancels column [j] *)
let combine s j p n =
  s.additions <- s.additions + 1;
  incr spent;
  if s.additions > max_additions then raise Give_up;
  let lp = s.lines.(p) and ln = s.lines.(n) in
  let cp = lp.f.(j) and cn = -ln.f.(j) in
  let g = gcd cp cn in
  let mp = cn / g and mn = cp / g in
  let small x = if x >= max_factor || x <= -max_factor then raise Big else x in
  match
    let d = ref 0 in
    let m = Array.length lp.f in
    let f = Array.make m 0 in
    for i = 0 to m - 1 do
      let x = Array.unsafe_get lp.f i and y = Array.unsafe_get ln.f i in
      if x <> 0 || y <> 0 then begin
        let v = small (small (mp * x) + small (mn * y)) in
        if v <> 0 && !d <> 1 then d := gcd !d (abs v);
        Array.unsafe_set f i v
      end
    done;
    let c = add_const (const_ok (mul_const mp lp.c)) (const_ok (mul_const mn ln.c)) in
    let d = if !d = 0 then 1 else !d in
    let f = if d = 1 then f else Array.map (fun x -> x / d) f in
    { f; c = fdiv c d; made = { parts = [ (p, mp); (n, mn) ]; div = d }; asked = lp.asked || ln.asked; hash = hash f; live = false; next = -1 }
  with
  | l -> consider s l
  | exception Big -> ()

(* Eliminate every atom but [keep]: always the one with the fewest pairs, of those the oldest.
   Ends where no line is left that the question's is part of: the hypotheses say nothing more of
   it (that they alone cannot hold is not looked for). *)
let eliminate s ~keep =
  let m = Array.length s.column in
  let rec go () =
    if s.asking > 0 then begin
      if s.alive > max_live then raise Give_up;
      let best = ref (-1) and cost = ref max_int in
      for j = 0 to m - 1 do
        if s.column.(j) <> keep && s.pos.(j) + s.neg.(j) > 0 then begin
          let k = s.pos.(j) * s.neg.(j) in
          if k < !cost then begin best := j; cost := k end
        end
      done;
      if !best >= 0 then begin
        let j = !best in
        let ps = ref [] and ns = ref [] in
        while s.from < s.count && not s.lines.(s.from).live do s.from <- s.from + 1 done;
        for i = s.from to s.count - 1 do
          let l = s.lines.(i) in
          if l.live then begin
            let x = Array.unsafe_get l.f j in
            if x <> 0 then begin (if x > 0 then ps := i :: !ps else ns := i :: !ns); drop s l end
          end
        done;
        let ps = !ps and ns = !ns in
        List.iter (fun p -> List.iter (fun n -> combine s j p n) ns) ps;
        go ()
      end
    end
  in
  go ()

(* A search over [asked], the question's own lines, and [hyps]: they are its first lines, the
   hypotheses first. Raises [Found] as [consider]. *)
let start hyps asked =
  let all = hyps @ asked in
  let column = Array.of_list (List.sort_uniq Int.compare (List.fold_left (fun acc t -> List.fold_left (fun acc (a, _) -> a :: acc) acc t.cs) [] all)) in
  let m = Array.length column in
  let rec place a lo hi =
    let mid = (lo + hi) / 2 in
    let b = column.(mid) in
    if b = a then mid else if b < a then place a (mid + 1) hi else place a lo (mid - 1) in
  let nh = List.length hyps in
  let line i t =
    let f = Array.make m 0 in
    List.iter (fun (a, c) -> f.(place a 0 (m - 1)) <- c) t.cs;
    { f; c = t.k; made = no_step; asked = i >= nh; hash = hash f; live = false; next = -1 } in
  let lines = Array.of_list (List.mapi line all) in
  let empty = { f = [||]; c = 0; made = no_step; asked = false; hash = 0; live = false; next = -1 } in
  let room = Array.make (Array.length lines + 16) empty in
  Array.blit lines 0 room 0 (Array.length lines);
  let s = { column; lines = room; count = 0; alive = 0; from = 0; buckets = Array.make 32 (-1); pos = Array.make m 0; neg = Array.make m 0;
            additions = 0; asking = 0 } in
  (s, lines)

(* The derivation of one line, with only the lines it uses. *)
let certificate s (given : term array) last : cert =
  let nhyps = Array.length given in
  let used = Array.make (last + 1) false in
  let rec mark i = if not used.(i) then begin
      used.(i) <- true;
      List.iter (fun (l, _) -> mark l) s.lines.(i).made.parts
    end in
  mark last;
  let place = Array.make (last + 1) (-1) in
  let hyps = ref [] and steps = ref [] and n = ref 0 in
  for i = 0 to last do
    if used.(i) then begin
      place.(i) <- !n;
      incr n;
      if i < nhyps then hyps := given.(i) :: !hyps
      else
        let st = s.lines.(i).made in
        steps := { st with parts = List.map (fun (l, m) -> (place.(l), m)) st.parts } :: !steps
    end
  done;
  (* a hypothesis that is the answer itself: one step, once it *)
  let steps = if last < nhyps then [ { parts = [ (place.(last), 1) ]; div = 1 } ] else List.rev !steps in
  { hyps = Array.of_list (List.rev !hyps); steps }

(* The certificate that [hyps] (each >= 0) give [goal] >= 0: they and `-goal - 1 >= 0`, the
   last hypothesis, cannot all hold. None: not proven. Each is checked before it is given. *)
let prove (hyps : term list) (goal : term) : cert option =
  if is_const goal then
    if goal.k >= 0 then Some { hyps = [| plus (neg goal) (-1) |]; steps = [ { parts = [ (0, 1) ]; div = 1 } ] }
    else None
  else
    match plus (neg goal) (-1) with
    | exception Big -> None
    | negated -> (
      let given = Array.of_list (hyps @ [ negated ]) in
      let s, lines = start hyps [ negated ] in
      match Array.iter (consider s) lines; eliminate s ~keep:(-1) with
      | () -> None
      | exception (Give_up | Big) -> None
      | exception Found i ->
        let c = certificate s given i in
        let known h = h == negated || List.memq h hyps in
        if check c && Array.for_all known c.hyps then Some c else None)

(* The certificate that [hyps] cannot all hold, whatever is asked of them *)
let impossible (hyps : term list) : cert option =
  let given = Array.of_list hyps in
  let s, lines = start [] hyps in
  match Array.iter (consider s) lines; eliminate s ~keep:(-1) with
  | () -> None
  | exception (Give_up | Big) -> None
  | exception Found i -> let c = certificate s given i in if check c then Some c else None

(* The least constant bound above, or the greatest below ([low]), that the hypotheses give [t]:
   None where they give none. The bound's value is an atom of its own ([value]) kept to the end,
   tied to [t] on the one side that matters: t <= value for a lower bound. Each bound's derivation
   is computed again, and given beside it ([settled]). Raises [Impossible] where the hypotheses
   cannot all hold. *)
exception Impossible

type bound = { at : int; by : cert }

(* that [t] is not below, or not above, [at], as a goal *)
let past ~low t at = if low then plus t (-at) else sub (const at) t

let value = -1

let bound ~low (hyps : term list) (t : term) : bound option =
  if is_const t then Some { at = t.k; by = { hyps = [||]; steps = [] } }
  else
    match if low then sub (atom value) t else sub t (atom value) with
    | exception Big -> None
    | tie -> (
      let given = Array.of_list (hyps @ [ tie ]) in
      let s, lines = start hyps [ tie ] in
      match Array.iter (consider s) lines; eliminate s ~keep:value with
      | exception (Give_up | Big) -> None
      | exception Found _ -> raise Impossible
      | () ->
        List.fold_left (fun best i ->
            let by = certificate s given i in
            match derive by with
            | Some { cs = [ (a, c) ]; k } when a = value && c > 0 = low ->
              (* c * value + k >= 0 *)
              let at = if low then -fdiv k c else fdiv k (-c) in
              (match best with
               | Some b when (if low then b.at >= at else b.at <= at) -> best
               (* (one past the limit as a goal is none) *)
               | _ -> (match past ~low t at with _ -> Some { at; by } | exception Big -> best))
            | _ -> best) None (List.filter (fun i -> s.lines.(i).live) (List.init s.count Fun.id)))

let bounds hyps t =
  let at low = Option.map (fun b -> b.at) (bound ~low hyps t) in
  let lo = at true in
  (lo, at false)

(* The certificate that [t] is not past a bound of it that [bound] found, as [prove] gives one of
   the goal `t - at` ([low]) or `at - t`, with that goal. The value takes the number next to the
   bound on its wrong side: the line that ties it to [t] is then the goal negated, and the
   derivation, step by step the same, ends in a constant below 0. ([check] may not say so: beside
   a bound near 2**61 the lines between pass the limit of a constant, which the certificate does
   not write and a checker over all integers does not have.) *)
let settled ~low (t : term) (b : bound) : term * cert =
  let goal = past ~low t b.at in
  let hyps = Array.map (fun h -> if factor value h = 0 then h else negated goal) b.by.hyps in
  (goal, { b.by with hyps })

(* -- text ---------------------------------------------------------------------------- *)

(* a term as a sum: `2*q - n + 1` *)
let show name (t : term) =
  let b = Buffer.create 32 in
  let part c text =
    if Buffer.length b = 0 then (if c < 0 then Buffer.add_string b "-")
    else Buffer.add_string b (if c < 0 then " - " else " + ");
    Buffer.add_string b text in
  let many a = String.contains a ' ' in
  List.iter (fun (a, c) ->
      let n = name a in
      part c (if abs c = 1 then n else Printf.sprintf "%d*%s" (abs c) (if many n then "(" ^ n ^ ")" else n))) t.cs;
  if t.k <> 0 || t.cs = [] then part t.k (string_of_int (abs t.k));
  Buffer.contents b

(* `term >= 0` with its negative parts on the other side: `lo + 1 <= hi` *)
let show_fact name (t : term) =
  let pos = List.filter (fun (_, c) -> c > 0) t.cs and neg = List.filter (fun (_, c) -> c < 0) t.cs in
  let right = { k = max t.k 0; cs = pos } and left = { k = max (-t.k) 0; cs = List.map (fun (a, c) -> (a, -c)) neg } in
  show name left ^ " <= " ^ show name right
