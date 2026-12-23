(* SPDX-License-Identifier: MIT AND PSF-2.0 *)
(** * Listsort: CPython's list sort (Timsort with the powersort merge policy)

    A port of the C++ runtime's runtime/include/snakehead/listsort.hpp, itself adapted from
    CPython 3.14.0's Objects/listobject.c. It makes the comparisons CPython makes, in the same
    order and with the same operands, so that where [<] is not a total order (a float nan) the
    order that comes out is CPython's too.

    [listsort lt xs]: [lt a b] is [Some true] when a < b, [Some false] when not, and [None] when
    the comparison raises; the result is then [None]. [reverse=True] is the caller's (reverse,
    sort, reverse, as list.hpp does).

    Representation: lists, no arrays. The merges are written as pure functions over the two runs
    (the C++ moves elements through a merge area and a destination pointer; here the output is
    built in an accumulator, which gives the same elements in the same places, the "inconsistent
    comparison" exits included). Every loop takes fuel; running out gives [None]. Each loop of the
    C++ runs at most about n times, so every loop is given the same fuel [F] (see [listsort]). *)

From Stdlib Require Import List Arith Bool.
Import ListNotations.

Section ListsortDef.
Context {A : Type} (lt : A -> A -> option bool).

Definition bind {X Y : Type} (m : option X) (f : X -> option Y) : option Y :=
  match m with Some x => f x | None => None end.
Local Notation "'let*' x ':=' m 'in' e" := (bind m (fun x => e))
  (at level 61, x name, m at next level, right associativity).
Local Notation "'let*' ' p ':=' m 'in' e" := (bind m (fun x => let 'p := x in e))
  (at level 61, p pattern, m at next level, right associativity).

Definition negb_opt (c : option bool) : option bool := option_map negb c.

Definition hd_opt (l : list A) : option A := match l with x :: _ => Some x | [] => None end.

(** Reversal of l[i .. i+len) (the C++ [reverse] on a slice). *)
Definition rev_range (l : list A) (i len : nat) : list A :=
  firstn i l ++ rev (firstn len (skipn i l)) ++ skipn (i + len) l.

(** [lt l[i] l[j]] *)
Definition lt_at (l : list A) (i j : nat) : option bool :=
  let* x := nth_error l i in let* y := nth_error l j in lt x y.

(** How a merge loop left: finished with the merged region, or continuing with the state *)
Inductive step : Type :=
| Fin (res : list A)
| Cont (out : list A) (a : list A) (na : nat) (b : list A) (nb : nat).

Section Fuel.
(** The fuel each loop gets. *)
Variable F : nat.

(** ** Search helpers shared by gallop_left and gallop_right *)

(** The doubling loop: while ofs < maxofs and [go ofs], lastofs = ofs, ofs = 2 ofs + 1.
    Returns (lastofs, ofs), ofs clamped to maxofs. *)
Fixpoint doubling (fuel : nat) (go : nat -> option bool) (maxofs lastofs ofs : nat)
  : option (nat * nat) :=
  match fuel with
  | O => None
  | S f =>
      if ofs <? maxofs then
        let* c := go ofs in
        if c then doubling f go maxofs ofs (2 * ofs + 1) else Some (lastofs, ofs)
      else Some (lastofs, Nat.min ofs maxofs)
  end.

(** The binary search: while lo < hi, m = lo + (hi - lo) / 2, lo = m + 1 if [right m]
    else hi = m. Returns hi. *)
Fixpoint bsearch (fuel : nat) (right : nat -> option bool) (lo hi : nat) : option nat :=
  match fuel with
  | O => None
  | S f =>
      if lo <? hi then
        let m := lo + Nat.div2 (hi - lo) in
        let* c := right m in
        if c then bsearch f right (S m) hi else bsearch f right lo m
      else Some hi
  end.

(** ** gallop_left: k in 0..n with a[k-1] < key <= a[k], searched from a[hint]
    ([get] is the run, read by index) *)
Definition gallop_left (key : A) (get : nat -> option A) (n hint : nat) : option nat :=
  let* ah := get hint in
  let* c := lt ah key in
  let* '(lo, hi) :=
    if c then
      (* a[hint] < key: gallop right *)
      let* '(lastofs, ofs) :=
        doubling F (fun ofs => let* x := get (hint + ofs) in lt x key) (n - hint) 0 1 in
      Some (lastofs + hint + 1, ofs + hint)
    else
      (* key <= a[hint]: gallop left *)
      let* '(lastofs, ofs) :=
        doubling F (fun ofs => let* x := get (hint - ofs) in negb_opt (lt x key))
          (hint + 1) 0 1 in
      (* lastofs = hint - ofs, then ++lastofs *)
      Some (hint + 1 - ofs, hint - lastofs) in
  bsearch F (fun m => let* x := get m in lt x key) lo hi.

(** ** gallop_right: k in 0..n with a[k-1] <= key < a[k], searched from a[hint] *)
Definition gallop_right (key : A) (get : nat -> option A) (n hint : nat) : option nat :=
  let* ah := get hint in
  let* c := lt key ah in
  let* '(lo, hi) :=
    if c then
      (* key < a[hint]: gallop left *)
      let* '(lastofs, ofs) :=
        doubling F (fun ofs => let* x := get (hint - ofs) in lt key x) (hint + 1) 0 1 in
      Some (hint + 1 - ofs, hint - lastofs)
    else
      (* a[hint] <= key: gallop right *)
      let* '(lastofs, ofs) :=
        doubling F (fun ofs => let* x := get (hint + ofs) in negb_opt (lt key x))
          (n - hint) 0 1 in
      Some (lastofs + hint + 1, ofs + hint) in
  bsearch F (fun m => let* x := get m in negb_opt (lt key x)) lo hi.

(** ** binarysort: a[:n] sorted by stable binary insertion, a[:ok] already sorted *)
Fixpoint binarysort_loop (fuel : nat) (a : list A) (n ok : nat) : option (list A) :=
  match fuel with
  | O => None
  | S f =>
      if ok <? n then
        let* pivot := nth_error a ok in
        let* l := bsearch F (fun m => let* x := nth_error a m in negb_opt (lt pivot x)) 0 ok in
        let a := firstn l a ++ pivot :: firstn (ok - l) (skipn l a) ++ skipn (S ok) a in
        binarysort_loop f a n (S ok)
      else Some a
  end.

Definition binarysort (a : list A) (n ok : nat) : option (list A) :=
  binarysort_loop F a n (Nat.max 1 ok).

(** ** count_run: the length of the run at the front of lo (of length nremaining), a
    descending one reversed in place, its all-equal stretches reversed first *)

(** for (; n < nremaining; ++n) if (IF_NEXT_SMALLER) break; *)
Fixpoint ascending (fuel : nat) (lo : list A) (n nremaining : nat) : option nat :=
  match fuel with
  | O => None
  | S f =>
      if n <? nremaining then
        let* c := lt_at lo n (n - 1) in
        if c then Some n else ascending f lo (S n) nremaining
      else Some n
  end.

(** REVERSE_LAST_NEQ *)
Definition reverse_last_neq (lo : list A) (n neq : nat) : list A :=
  if neq =? 0 then lo else rev_range lo (n - S neq) (S neq).

(** The descending run's loop: returns (lo, n, neq) *)
Fixpoint descending (fuel : nat) (lo : list A) (n neq nremaining : nat)
  : option (list A * nat * nat) :=
  match fuel with
  | O => None
  | S f =>
      if n <? nremaining then
        let* smaller := lt_at lo n (n - 1) in
        if smaller then descending f (reverse_last_neq lo n neq) (S n) 0 nremaining
        else
          let* larger := lt_at lo (n - 1) n in
          if larger then Some (lo, n, neq)
          else descending f lo (S n) (S neq) nremaining
      else Some (lo, n, neq)
  end.

Definition count_run (lo : list A) (nremaining : nat) : option (nat * list A) :=
  let* n := ascending F lo 1 nremaining in
  if n =? nremaining then Some (n, lo) else
  (* lo[n] is strictly less: with n > 1 a descending run only if the prefix is all equal *)
  let* pre :=
    if 1 <? n then
      let* c := lt_at lo 0 (n - 1) in
      if c then Some None else Some (Some (rev_range lo 0 n))
    else Some (Some lo) in
  match pre with
  | None => Some (n, lo)
  | Some lo =>
      let* '(lo, n, neq) := descending F lo (S n) 0 nremaining in
      let lo := rev_range (reverse_last_neq lo n neq) 0 n in
      let* n := ascending F lo n nremaining in
      Some (n, lo)
  end.

(** ** merge_lo: a (na elements) merged with b (nb after it), na <= nb, from the left.
    The output so far is [out], reversed; the C++'s dest is always just before what is left
    of b, so the merged region is always rev out ++ a ++ b at Succeed and rev out ++ b ++ a
    at CopyB. *)
Definition lo_succeed (out a b : list A) : list A := rev_append out (a ++ b).
Definition lo_copyb (out a b : list A) : list A := rev_append out (b ++ a).

(** One at a time, until one run seems to win consistently *)
Fixpoint lo_one (fuel mg : nat) (out a : list A) (na : nat) (b : list A) (nb acount bcount : nat)
  : option step :=
  match fuel with
  | O => None
  | S f =>
      let* a0 := hd_opt a in
      let* b0 := hd_opt b in
      let* c := lt b0 a0 in
      if c then
        let out := b0 :: out in let b := tl b in let nb := nb - 1 in
        if nb =? 0 then Some (Fin (lo_succeed out a b))
        else if mg <=? S bcount then Some (Cont out a na b nb)
        else lo_one f mg out a na b nb 0 (S bcount)
      else
        let out := a0 :: out in let a := tl a in let na := na - 1 in
        if na =? 1 then Some (Fin (lo_copyb out a b))
        else if mg <=? S acount then Some (Cont out a na b nb)
        else lo_one f mg out a na b nb (S acount) 0
  end.

(** Galloping, until neither run seems to win consistently: the do-while loop, entered with
    min_gallop already incremented. Returns the step and min_gallop_ at the exit. *)
Fixpoint lo_gallop (fuel mg : nat) (out a : list A) (na : nat) (b : list A) (nb : nat)
  : option (step * nat) :=
  match fuel with
  | O => None
  | S f =>
      let mg := if 1 <? mg then mg - 1 else mg in
      let* b0 := hd_opt b in
      let* k := gallop_right b0 (nth_error a) na 0 in
      let out := rev_append (firstn k a) out in
      let a := skipn k a in let na := na - k in
      if (0 <? k) && (na =? 1) then Some (Fin (lo_copyb out a b), mg)
      (* na == 0 only with an inconsistent comparison *)
      else if (0 <? k) && (na =? 0) then Some (Fin (lo_succeed out a b), mg)
      else
      let out := b0 :: out in let b := tl b in let nb := nb - 1 in
      if nb =? 0 then Some (Fin (lo_succeed out a b), mg) else
      let* a0 := hd_opt a in
      let* k2 := gallop_left a0 (nth_error b) nb 0 in
      let out := rev_append (firstn k2 b) out in
      let b := skipn k2 b in let nb := nb - k2 in
      if (0 <? k2) && (nb =? 0) then Some (Fin (lo_succeed out a b), mg) else
      let out := a0 :: out in let a := tl a in let na := na - 1 in
      if na =? 1 then Some (Fin (lo_copyb out a b), mg)
      else if (7 <=? k) || (7 <=? k2) then lo_gallop f mg out a na b nb
      else Some (Cont out a na b nb, S mg)   (* penalised for leaving galloping *)
  end.

Fixpoint lo_outer (fuel mg : nat) (out a : list A) (na : nat) (b : list A) (nb : nat)
  : option (list A * nat) :=
  match fuel with
  | O => None
  | S f =>
      let* s := lo_one F mg out a na b nb 0 0 in
      match s with
      | Fin r => Some (r, mg)
      | Cont out a na b nb =>
          let* '(s, mg) := lo_gallop F (S mg) out a na b nb in
          match s with
          | Fin r => Some (r, mg)
          | Cont out a na b nb => lo_outer f mg out a na b nb
          end
      end
  end.

Definition merge_lo (mg : nat) (a : list A) (na : nat) (b : list A) (nb : nat)
  : option (list A * nat) :=
  let* b0 := hd_opt b in
  let out := [b0] in let b := tl b in let nb := nb - 1 in
  if nb =? 0 then Some (lo_succeed out a b, mg)
  else if na =? 1 then Some (lo_copyb out a b, mg)
  else lo_outer F mg out a na b nb.

(** ** merge_hi: as merge_lo for na >= nb, from the right. What is left of a and b is held
    reversed (ar, br: the head is the run's last element); the output so far, [out], is the
    end of the region. Succeed leaves a ++ b ++ out, CopyA b ++ a ++ out. *)
Definition hi_succeed (ar br out : list A) : list A := rev_append ar (rev_append br out).
Definition hi_copya (ar br out : list A) : list A := rev_append br (rev_append ar out).

(** a[i], with a of length n held reversed *)
Definition rget (r : list A) (n i : nat) : option A := nth_error r (n - 1 - i).

Fixpoint hi_one (fuel mg : nat) (ar : list A) (na : nat) (br : list A) (nb : nat) (out : list A)
  (acount bcount : nat) : option step :=
  match fuel with
  | O => None
  | S f =>
      let* al := hd_opt ar in
      let* bl := hd_opt br in
      let* c := lt bl al in
      if c then
        let out := al :: out in let ar := tl ar in let na := na - 1 in
        if na =? 0 then Some (Fin (hi_succeed ar br out))
        else if mg <=? S acount then Some (Cont out ar na br nb)
        else hi_one f mg ar na br nb out (S acount) 0
      else
        let out := bl :: out in let br := tl br in let nb := nb - 1 in
        if nb =? 1 then Some (Fin (hi_copya ar br out))
        else if mg <=? S bcount then Some (Cont out ar na br nb)
        else hi_one f mg ar na br nb out 0 (S bcount)
  end.

Fixpoint hi_gallop (fuel mg : nat) (ar : list A) (na : nat) (br : list A) (nb : nat)
  (out : list A) : option (step * nat) :=
  match fuel with
  | O => None
  | S f =>
      let mg := if 1 <? mg then mg - 1 else mg in
      let* bl := hd_opt br in
      let* k := gallop_right bl (rget ar na) na (na - 1) in
      let k := na - k in
      let out := rev_append (firstn k ar) out in
      let ar := skipn k ar in let na := na - k in
      if (0 <? k) && (na =? 0) then Some (Fin (hi_succeed ar br out), mg) else
      let out := bl :: out in let br := tl br in let nb := nb - 1 in
      if nb =? 1 then Some (Fin (hi_copya ar br out), mg) else
      let* al := hd_opt ar in
      let* k2 := gallop_left al (rget br nb) nb (nb - 1) in
      let k2 := nb - k2 in
      let out := rev_append (firstn k2 br) out in
      let br := skipn k2 br in let nb := nb - k2 in
      if (0 <? k2) && (nb =? 1) then Some (Fin (hi_copya ar br out), mg)
      (* nb == 0 only with an inconsistent comparison *)
      else if (0 <? k2) && (nb =? 0) then Some (Fin (hi_succeed ar br out), mg) else
      let out := al :: out in let ar := tl ar in let na := na - 1 in
      if na =? 0 then Some (Fin (hi_succeed ar br out), mg)
      else if (7 <=? k) || (7 <=? k2) then hi_gallop f mg ar na br nb out
      else Some (Cont out ar na br nb, S mg)
  end.

Fixpoint hi_outer (fuel mg : nat) (ar : list A) (na : nat) (br : list A) (nb : nat)
  (out : list A) : option (list A * nat) :=
  match fuel with
  | O => None
  | S f =>
      let* s := hi_one F mg ar na br nb out 0 0 in
      match s with
      | Fin r => Some (r, mg)
      | Cont out ar na br nb =>
          let* '(s, mg) := hi_gallop F (S mg) ar na br nb out in
          match s with
          | Fin r => Some (r, mg)
          | Cont out ar na br nb => hi_outer f mg ar na br nb out
          end
      end
  end.

Definition merge_hi (mg : nat) (a : list A) (na : nat) (b : list A) (nb : nat)
  : option (list A * nat) :=
  let ar := rev a in let br := rev b in
  let* al := hd_opt ar in
  let out := [al] in let ar := tl ar in let na := na - 1 in
  if na =? 0 then Some (hi_succeed ar br out, mg)
  else if nb =? 1 then Some (hi_copya ar br out, mg)
  else hi_outer F mg ar na br nb out.

(** ** The pending stack: runs (base, len, power), bottom first *)
Definition run : Type := (nat * nat * nat)%type.

(** merge_at: the runs at stack indices i and i + 1 merged. The state is the list, the stack
    and min_gallop_. *)
Definition merge_at (arr : list A) (p : list run) (mg i : nat)
  : option (list A * list run * nat) :=
  let* '(sa, na, pa) := nth_error p i in
  let* '(sb, nb, _) := nth_error p (S i) in
  let p := firstn i p ++ (sa, na + nb, pa) :: skipn (S (S i)) p in
  let a := firstn na (skipn sa arr) in
  let b := firstn nb (skipn sb arr) in
  (* where b starts in a: the elements of a before are in place *)
  let* b0 := hd_opt b in
  let* k := gallop_right b0 (nth_error a) na 0 in
  let a1 := firstn k a in let a := skipn k a in let na := na - k in
  if na =? 0 then Some (arr, p, mg) else
  (* where a ends in b: the elements of b after are in place *)
  let* alast := nth_error a (na - 1) in
  let* nb := gallop_left alast (nth_error b) nb (nb - 1) in
  if nb =? 0 then Some (arr, p, mg) else
  let b2 := skipn nb b in let b := firstn nb b in
  let* '(m, mg) := if na <=? nb then merge_lo mg a na b nb else merge_hi mg a na b nb in
  Some (firstn sa arr ++ a1 ++ m ++ b2 ++ skipn (sb + length b + length b2) arr, p, mg).

(** powerloop: the power of the run of n1 at s1 followed by one of n2, in a list of n *)
Fixpoint powerloop_go (fuel a b n result : nat) : option nat :=
  match fuel with
  | O => None
  | S f =>
      let result := S result in
      if n <=? a then powerloop_go f (2 * (a - n)) (2 * (b - n)) n result  (* both bits 1 *)
      else if n <=? b then Some result                                   (* they differ *)
      else powerloop_go f (2 * a) (2 * b) n result
  end.

Definition powerloop (s1 n1 n2 n : nat) : option nat :=
  let a := 2 * s1 + n1 in powerloop_go F a (a + n1 + n2) n 0.

(** found_new_run's merge loop: while n_ > 1 and pending[n_-2].power > power, merge_at(n_-2) *)
Fixpoint merge_greater (fuel : nat) (arr : list A) (p : list run) (mg power : nat)
  : option (list A * list run * nat) :=
  match fuel with
  | O => None
  | S f =>
      let n := length p in
      if 1 <? n then
        let* '(_, _, pw) := nth_error p (n - 2) in
        if power <? pw then
          let* '(arr, p, mg) := merge_at arr p mg (n - 2) in merge_greater f arr p mg power
        else Some (arr, p, mg)
      else Some (arr, p, mg)
  end.

Definition set_top_power (p : list run) (power : nat) : list run :=
  match rev p with
  | (s, l, _) :: r => rev ((s, l, power) :: r)
  | [] => []
  end.

(** found_new_run: the runs of a greater power than the topmost's merged, before a run of n2
    is pushed, in a list of listlen *)
Definition found_new_run (arr : list A) (p : list run) (mg n2 listlen : nat)
  : option (list A * list run * nat) :=
  match rev p with
  | [] => Some (arr, p, mg)
  | (s1, n1, _) :: _ =>
      let* power := powerloop s1 n1 n2 listlen in
      let* '(arr, p, mg) := merge_greater F arr p mg power in
      Some (arr, set_top_power p power, mg)
  end.

(** merge_force_collapse: every run on the stack merged, at the end *)
Fixpoint merge_force_collapse (fuel : nat) (arr : list A) (p : list run) (mg : nat)
  : option (list A) :=
  match fuel with
  | O => None
  | S f =>
      let len := length p in
      if 1 <? len then
        let n := len - 2 in
        let* n :=
          if 0 <? n then
            let* '(_, l0, _) := nth_error p (n - 1) in
            let* '(_, l2, _) := nth_error p (S n) in
            Some (if l0 <? l2 then n - 1 else n)
          else Some n in
        let* '(arr, p, mg) := merge_at arr p mg n in
        merge_force_collapse f arr p mg
      else Some arr
  end.

(** merge_compute_minrun *)
Fixpoint compute_minrun_go (fuel n r : nat) : option nat :=
  match fuel with
  | O => None
  | S f =>
      if 64 <=? n then
        compute_minrun_go f (Nat.div2 n) (if n - 2 * Nat.div2 n =? 1 then 1 else r)
      else Some (n + r)
  end.

(** list_sort_impl's run loop: the natural runs found left to right, a short one extended to
    minrun by binarysort, the stack merged by powersort's rule, then collapsed. [lo] is where
    the remaining nremaining elements start. *)
Fixpoint run_loop (fuel : nat) (arr : list A) (p : list run) (mg minrun listlen lo nremaining : nat)
  : option (list A) :=
  match fuel with
  | O => None
  | S f =>
      let* '(n, rest) := count_run (skipn lo arr) nremaining in
      let* '(n, rest) :=
        if n <? minrun then
          let force := if nremaining <=? minrun then nremaining else minrun in
          let* s := binarysort (firstn force rest) force n in
          Some (force, s ++ skipn force rest)
        else Some (n, rest) in
      let arr := firstn lo arr ++ rest in
      let* '(arr, p, mg) := found_new_run arr p mg n listlen in
      let p := p ++ [(lo, n, 0)] in
      let lo := lo + n in
      let nremaining := nremaining - n in
      if nremaining =? 0 then merge_force_collapse F arr p mg
      else run_loop f arr p mg minrun listlen lo nremaining
  end.

End Fuel.

(** The sorted list, in CPython's order (stable, the same comparisons in the same order), or
    [None] when a comparison raises. The fuel, 2n + 128 for each loop, is never the limit:
    no loop of the sort runs more than about n + 64 times. *)
Definition listsort (xs : list A) : option (list A) :=
  let n := length xs in
  if n <? 2 then Some xs else
  let F := 2 * n + 128 in
  let* minrun := compute_minrun_go F n 0 in
  run_loop F F xs [] 7 minrun n 0 n.

End ListsortDef.
