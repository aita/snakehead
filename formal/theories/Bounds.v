(* SPDX-License-Identifier: MIT *)
(** * Ranges of ints: the operations

    The compiler gives every int expression a range, from which it takes what is computed in a
    machine integer, tested nowhere, and what [@noalloc] accepts (docs/design/integers.md, section 2;
    [compiler/ocaml/src/semantic/ranges.ml]). This file has its bounds and its rule for each operation, as
    that file computes them, and proves each: where the operands are in their ranges and the operation
    has a value, the value is in the range the rule gives ([binop_sound] and the rest). [Ranges.v] does
    the same for a function.

    A bound is an integer or missing. What leaves 128 bits goes missing as soon as it is computed
    ([cut_lo], [cut_hi]), so a rule may give any nonsense there: a shift by more than 256 bits, say,
    gives an infinity of the sign, as the lower bound too. *)

From Stdlib Require Import ZArith List Bool Lia Zpow_facts.
From Snakehead.Formal Require Import LowBits.
Import ListNotations.
Open Scope Z_scope.

Inductive bound : Type := NegInf | Fin (z : Z) | PosInf.

Record range : Type := mkrange { lo : bound; hi : bound }.

Definition cap_hi : Z := 2 ^ 127 - 1.
Definition cap_lo : Z := - 2 ^ 127.
Definition outside (z : Z) : bool := (z <? cap_lo) || (cap_hi <? z).

Definition cut_lo (b : bound) : bound :=
  match b with Fin z => if outside z then NegInf else b | _ => NegInf end.
Definition cut_hi (b : bound) : bound :=
  match b with Fin z => if outside z then PosInf else b | _ => PosInf end.

Definition make (l h : bound) : range := mkrange (cut_lo l) (cut_hi h).
Definition none : range := mkrange NegInf PosInf.
Definition point (z : Z) : range := make (Fin z) (Fin z).

(** ** What a range says *)

Definition above (b : bound) (z : Z) : Prop := match b with NegInf => True | Fin l => l <= z | PosInf => False end.
Definition below (b : bound) (z : Z) : Prop := match b with PosInf => True | Fin h => z <= h | NegInf => False end.
Definition within (r : range) (z : Z) : Prop := above (lo r) z /\ below (hi r) z.

(** What a bound computed by a rule says before it is cut: one that is past 128 bits on the wrong
    side says only that the value is too. *)
Definition over (b : bound) (z : Z) : Prop :=
  match b with NegInf => True | Fin l => l <= z \/ (cap_hi < l /\ cap_hi < z) | PosInf => cap_hi < z end.
Definition under (b : bound) (z : Z) : Prop :=
  match b with PosInf => True | Fin h => z <= h \/ (h < cap_lo /\ z < cap_lo) | NegInf => z < cap_lo end.

Definition bleb (a b : bound) : bool :=
  match a, b with
  | NegInf, _ | _, PosInf => true
  | Fin x, Fin y => x <=? y
  | _, _ => false
  end.

Definition bmin (a b : bound) : bound := if bleb a b then a else b.
Definition bmax (a b : bound) : bound := if bleb b a then a else b.
Definition bneg (b : bound) : bound := match b with NegInf => PosInf | PosInf => NegInf | Fin z => Fin (- z) end.
Definition bsign (b : bound) : Z := match b with NegInf => -1 | PosInf => 1 | Fin z => Z.sgn z end.
Definition inf_of (s : Z) : bound := if s <? 0 then NegInf else PosInf.

Definition badd (a b : bound) : bound :=
  match a, b with
  | Fin x, Fin y => Fin (x + y)
  | Fin _, _ => b
  | _, _ => a
  end.

Definition bmul (a b : bound) : bound :=
  match a, b with
  | Fin x, Fin y => Fin (x * y)
  | _, _ => let s := bsign a * bsign b in if s =? 0 then Fin 0 else inf_of s
  end.

Definition bfdiv (a b : bound) : bound :=
  match a, b with
  | Fin x, Fin y => Fin (x / y)
  | _, NegInf | _, PosInf => if (bsign a =? 0) || (bsign a =? bsign b) then Fin 0 else Fin (-1)
  | _, Fin _ => inf_of (bsign a * bsign b)
  end.

(** ** The rules *)

Definition hull (a b : range) : range := make (bmin (lo a) (lo b)) (bmax (hi a) (hi b)).
Definition add (a b : range) : range := make (badd (lo a) (lo b)) (badd (hi a) (hi b)).
Definition sub (a b : range) : range := make (badd (lo a) (bneg (hi b))) (badd (hi a) (bneg (lo b))).
Definition neg (a : range) : range := make (bneg (hi a)) (bneg (lo a)).

Definition min4 (a b c d : bound) : bound := bmin (bmin (bmin a b) c) d.
Definition max4 (a b c d : bound) : bound := bmax (bmax (bmax a b) c) d.
Definition corners (f : bound -> bound -> bound) (al ah bl bh : bound) : bound * bound :=
  (min4 (f al bl) (f al bh) (f ah bl) (f ah bh), max4 (f al bl) (f al bh) (f ah bl) (f ah bh)).

Definition mul (a b : range) : range :=
  let '(l, h) := corners bmul (lo a) (hi a) (lo b) (hi b) in make l h.

Definition nonneg (r : range) : bool := 0 <=? bsign (lo r).
Definition nonpos (r : range) : bool := bsign (hi r) <=? 0.

Definition abs (a : range) : range :=
  if nonneg a then a else if nonpos a then neg a else make (Fin 0) (bmax (bneg (lo a)) (hi a)).

(** the divisors below 0 and those above it *)
Definition floordiv (a b : range) : range :=
  let part l h := corners bfdiv (lo a) (hi a) l h in
  let below0 := bleb (lo b) (Fin (-1)) in
  let above0 := bleb (Fin 1) (hi b) in
  if below0 then
    let '(l, h) := part (lo b) (bmin (hi b) (Fin (-1))) in
    if above0 then
      let '(l', h') := part (bmax (lo b) (Fin 1)) (hi b) in make (bmin l l') (bmax h h')
    else make l h
  else if above0 then let '(l, h) := part (bmax (lo b) (Fin 1)) (hi b) in make l h
  else none.

Definition blt (a b : bound) : bool := negb (bleb b a).

Definition modulo_ (a b : range) : range :=
  if 0 <? bsign (lo b) then
    if nonneg a && blt (hi a) (lo b) then a
    else if nonneg a then make (Fin 0) (bmin (hi a) (badd (hi b) (Fin (-1))))
    else make (Fin 0) (badd (hi b) (Fin (-1)))
  else if bsign (hi b) <? 0 then
    if nonpos a && blt (hi b) (lo a) then a
    else if nonpos a then make (bmax (lo a) (badd (lo b) (Fin 1))) (Fin 0)
    else make (badd (lo b) (Fin 1)) (Fin 0)
  else make (bmin (Fin 0) (badd (lo b) (Fin 1))) (bmax (Fin 0) (badd (hi b) (Fin (-1)))).

Definition modulo (a b : range) : range :=
  match a, b with
  | mkrange (Fin al) (Fin ah), mkrange (Fin m) (Fin m') =>
    if (m =? m') && negb (m =? 0) && (al / m =? ah / m) then make (Fin (al mod m)) (Fin (ah mod m)) else modulo_ a b
  | _, _ => modulo_ a b
  end.

Definition full (r : range) : bool := match r with mkrange (Fin _) (Fin _) => true | _ => false end.

(** the smallest power of 2 with -P <= the lower bounds and 0, and the upper ones and 0 < P *)
Definition pow2_above (a b : range) : bound :=
  match bmin (bmin (lo a) (lo b)) (Fin 0), bmax (bmax (hi a) (hi b)) (Fin 0) with
  | Fin l, Fin h => let m := Z.max (- l) (h + 1) in if m <=? 1 then Fin 1 else Fin (2 ^ (Z.log2 (m - 1) + 1))
  | _, _ => PosInf
  end.

Definition bitand (a b : range) : range :=
  if nonneg a && nonneg b then make (Fin 0) (bmin (hi a) (hi b))
  else if nonneg a then make (Fin 0) (hi a)
  else if nonneg b then make (Fin 0) (hi b)
  else if full a && full b then let p := pow2_above a b in make (bneg p) (badd p (Fin (-1)))
  else none.

Definition bitor_xor (xor : bool) (a b : range) : range :=
  let p := pow2_above a b in
  if nonneg a && nonneg b then make (if xor then Fin 0 else bmax (lo a) (lo b)) (badd p (Fin (-1)))
  else if full a && full b then make (bneg p) (badd p (Fin (-1)))
  else none.

Definition shift_cap : Z := 256.

Definition shl_b (x k : bound) : bound :=
  match x with
  | Fin z =>
    if z =? 0 then Fin 0
    else match k with Fin c => if c <=? shift_cap then Fin (z * 2 ^ c) else inf_of (Z.sgn z) | _ => inf_of (Z.sgn z) end
  | _ => x
  end.

Definition shr_b (x k : bound) : bound :=
  match k with
  | PosInf | NegInf => if bsign x <? 0 then Fin (-1) else Fin 0
  | Fin c =>
    match x with
    | Fin z => if c <=? shift_cap then Fin (z / 2 ^ c) else if z <? 0 then Fin (-1) else Fin 0
    | _ => x
    end
  end.

Definition shift (left : bool) (a n : range) : range :=
  if bsign (hi n) <? 0 then none
  else let '(l, h) := corners (if left then shl_b else shr_b) (lo a) (hi a) (bmax (lo n) (Fin 0)) (hi n) in make l h.

(** [x ** n] of a constant [n]: a power known to pass 2^512 is not computed *)
Definition pow_b (x : bound) (n : Z) : bound :=
  match x with
  | NegInf => if Z.odd n then NegInf else PosInf
  | PosInf => PosInf
  | Fin z =>
    if z =? 0 then Fin 0 else if z =? 1 then Fin 1 else if z =? -1 then (if Z.odd n then Fin (-1) else Fin 1)
    else if (1000000 <? n) || (2 * shift_cap <? Z.log2 (Z.abs z) * n) then inf_of (if (z <? 0) && Z.odd n then -1 else 1)
    else Fin (z ^ n)
  end.

Definition power (a : range) (n : Z) : range :=
  if n =? 0 then point 1
  else
    let pl := pow_b (lo a) n in let ph := pow_b (hi a) n in
    if Z.odd n then make pl ph
    else if (bsign (lo a) <? 0) && (0 <? bsign (hi a)) then make (Fin 0) (bmax pl ph)
    else make (bmin pl ph) (bmax pl ph).

Definition min_ (a b : range) : range := make (bmin (lo a) (lo b)) (bmin (hi a) (hi b)).
Definition max_ (a b : range) : range := make (bmax (lo a) (lo b)) (bmax (hi a) (hi b)).

(** ** Bounds *)

Ltac bools :=
  repeat match goal with
  | H : (_ <=? _) = true |- _ => apply Z.leb_le in H
  | H : (_ <=? _) = false |- _ => apply Z.leb_gt in H
  | H : (_ <? _) = true |- _ => apply Z.ltb_lt in H
  | H : (_ <? _) = false |- _ => apply Z.ltb_ge in H
  | H : (_ =? _) = true |- _ => apply Z.eqb_eq in H
  | H : (_ =? _) = false |- _ => apply Z.eqb_neq in H
  | H : _ && _ = true |- _ => apply andb_true_iff in H as [? ?]
  | H : _ || _ = false |- _ => apply orb_false_iff in H as [? ?]
  | H : negb _ = true |- _ => apply negb_true_iff in H
  | H : negb _ = false |- _ => apply negb_false_iff in H
  end.

Lemma caps : cap_lo < 0 < cap_hi. Proof. split; reflexivity. Qed.

Lemma cut_lo_above b z : over b z -> above (cut_lo b) z.
Proof.
  destruct b as [| l |]; simpl; auto. destruct (outside l) eqn:O; simpl; auto.
  unfold outside in O. bools. lia.
Qed.

Lemma cut_hi_below b z : under b z -> below (cut_hi b) z.
Proof.
  destruct b as [| l |]; simpl; auto. destruct (outside l) eqn:O; simpl; auto.
  unfold outside in O. bools. lia.
Qed.

Lemma make_within l h z : over l z -> under h z -> within (make l h) z.
Proof. split; [apply cut_lo_above | apply cut_hi_below]; assumption. Qed.

Lemma above_over b z : above b z -> over b z. Proof. destruct b; simpl; tauto. Qed.
Lemma below_under b z : below b z -> under b z. Proof. destruct b; simpl; tauto. Qed.
Lemma above_bleb b z : above b z <-> bleb b (Fin z) = true.
Proof. destruct b; simpl; [tauto | symmetry; apply Z.leb_le | split; [tauto | discriminate]]. Qed.
Lemma below_bleb b z : below b z <-> bleb (Fin z) b = true.
Proof. destruct b; simpl; [split; [tauto | discriminate] | symmetry; apply Z.leb_le | tauto]. Qed.

Lemma bleb_refl a : bleb a a = true.
Proof. destruct a; simpl; auto. apply Z.leb_refl. Qed.

Lemma bleb_trans a b c : bleb a b = true -> bleb b c = true -> bleb a c = true.
Proof. destruct a, b, c; simpl; intros; auto; try discriminate. bools. apply Z.leb_le. lia. Qed.

Lemma bleb_total a b : bleb a b = false -> bleb b a = true.
Proof. destruct a, b; simpl; intros; auto; try discriminate. bools. apply Z.leb_le. lia. Qed.

Lemma bneg_bleb a b : bleb (bneg a) (bneg b) = bleb b a.
Proof.
  destruct a, b; simpl; auto. destruct (Z.leb_spec z0 z); [apply Z.leb_le | apply Z.leb_gt]; lia.
Qed.

Lemma over_bmin_l a b z : over a z -> over (bmin a b) z.
Proof.
  unfold bmin. destruct (bleb a b) eqn:E; [auto |].
  destruct a, b; simpl in *; intros; auto; try discriminate; bools; lia.
Qed.

Lemma over_bmin_r a b z : over b z -> over (bmin a b) z.
Proof.
  unfold bmin. destruct (bleb a b) eqn:E; [| auto].
  destruct a, b; simpl in *; intros; auto; try discriminate; bools; lia.
Qed.

Lemma under_bmax_l a b z : under a z -> under (bmax a b) z.
Proof.
  unfold bmax. destruct (bleb b a) eqn:E; [auto |].
  destruct a, b; simpl in *; intros; auto; try discriminate; bools; lia.
Qed.

Lemma under_bmax_r a b z : under b z -> under (bmax a b) z.
Proof.
  unfold bmax. destruct (bleb b a) eqn:E; [| auto].
  destruct a, b; simpl in *; intros; auto; try discriminate; bools; lia.
Qed.

Lemma above_bmax a b z : above a z -> above b z -> above (bmax a b) z.
Proof. unfold bmax. destruct (bleb b a); auto. Qed.
Lemma below_bmin a b z : below a z -> below b z -> below (bmin a b) z.
Proof. unfold bmin. destruct (bleb a b); auto. Qed.

(** One of the four corners is enough at each end. *)
Lemma corners_within f al ah bl bh z :
  (over (f al bl) z \/ over (f al bh) z \/ over (f ah bl) z \/ over (f ah bh) z) ->
  (under (f al bl) z \/ under (f al bh) z \/ under (f ah bl) z \/ under (f ah bh) z) ->
  over (fst (corners f al ah bl bh)) z /\ under (snd (corners f al ah bl bh)) z.
Proof.
  intros L U. unfold corners, min4, max4. simpl. split.
  - destruct L as [L | [L | [L | L]]]; auto using over_bmin_l, over_bmin_r.
  - destruct U as [U | [U | [U | U]]]; auto using under_bmax_l, under_bmax_r.
Qed.

(** ** Sums *)

Lemma badd_over a b x y : above a x -> above b y -> over (badd a b) (x + y).
Proof. destruct a, b; simpl; try tauto. lia. Qed.
Lemma badd_under a b x y : below a x -> below b y -> under (badd a b) (x + y).
Proof. destruct a, b; simpl; try tauto. lia. Qed.
Lemma bneg_above b y : below b y -> above (bneg b) (- y). Proof. destruct b; simpl; lia. Qed.
Lemma bneg_below b y : above b y -> below (bneg b) (- y). Proof. destruct b; simpl; lia. Qed.

Lemma hull_l a b z : within a z -> within (hull a b) z.
Proof. intros [L U]. apply make_within; [apply over_bmin_l, above_over, L | apply under_bmax_l, below_under, U]. Qed.
Lemma hull_r a b z : within b z -> within (hull a b) z.
Proof. intros [L U]. apply make_within; [apply over_bmin_r, above_over, L | apply under_bmax_r, below_under, U]. Qed.

Lemma point_sound z : within (point z) z.
Proof. apply make_within; simpl; lia. Qed.

Lemma add_sound a b x y : within a x -> within b y -> within (add a b) (x + y).
Proof. intros [L U] [L' U']. apply make_within; [apply badd_over | apply badd_under]; assumption. Qed.

Lemma sub_sound a b x y : within a x -> within b y -> within (sub a b) (x - y).
Proof.
  intros [L U] [L' U']. unfold Z.sub. apply make_within; [apply badd_over | apply badd_under]; auto using bneg_above, bneg_below.
Qed.

Lemma neg_sound a x : within a x -> within (neg a) (- x).
Proof. intros [L U]. apply make_within; [apply above_over, bneg_above, U | apply below_under, bneg_below, L]. Qed.

Lemma nonneg_spec a x : nonneg a = true -> within a x -> 0 <= x.
Proof. unfold nonneg. intros H [L _]. bools. destruct (lo a); simpl in *; try tauto; try lia. Qed.
Lemma nonpos_spec a x : nonpos a = true -> within a x -> x <= 0.
Proof. unfold nonpos. intros H [_ U]. bools. destruct (hi a); simpl in *; try tauto; try lia. Qed.

Lemma abs_sound a x : within a x -> within (abs a) (Z.abs x).
Proof.
  intros H. unfold abs. destruct (nonneg a) eqn:N; [rewrite Z.abs_eq by (eapply nonneg_spec; eauto); exact H |].
  destruct (nonpos a) eqn:P; [rewrite Z.abs_neq by (eapply nonpos_spec; eauto); apply neg_sound, H |].
  destruct H as [L U]. apply make_within; [simpl; lia |].
  destruct (Z.abs_spec x) as [[_ ->] | [_ ->]]; [apply under_bmax_r, below_under, U | apply under_bmax_l, below_under, bneg_below, L].
Qed.

Lemma min_sound a b x y : within a x -> within b y -> within (min_ a b) (Z.min x y).
Proof.
  intros [L U] [L' U']. apply make_within.
  - destruct (Z.min_spec x y) as [[_ ->] | [_ ->]]; [apply over_bmin_l | apply over_bmin_r]; apply above_over; assumption.
  - apply below_under, below_bmin; [destruct (hi a) | destruct (hi b)]; simpl in *; lia.
Qed.

Lemma max_sound a b x y : within a x -> within b y -> within (max_ a b) (Z.max x y).
Proof.
  intros [L U] [L' U']. apply make_within.
  - apply above_over, above_bmax; [destruct (lo a) | destruct (lo b)]; simpl in *; lia.
  - destruct (Z.max_spec x y) as [[_ ->] | [_ ->]]; [apply under_bmax_r | apply under_bmax_l]; apply below_under; assumption.
Qed.

(** ** Products and quotients: monotone in each operand, whichever way the sign of the other says *)

Ltac signs :=
  repeat match goal with
  | |- context [Z.sgn ?z] => let E := fresh "S" in destruct (Z.sgn_spec z) as [[? E] | [[? E] | [? E]]]; rewrite E in *; clear E
  | H : context [Z.sgn ?z] |- _ => let E := fresh "S" in destruct (Z.sgn_spec z) as [[? E] | [[? E] | [? E]]]; rewrite E in *; clear E
  end.

Lemma bmul_comm a b : bmul a b = bmul b a.
Proof. destruct a, b; simpl; rewrite ?(Z.mul_comm z); try rewrite Z.mul_comm; try reflexivity; f_equal; ring. Qed.

Lemma bmul_mono a a' b : 0 <= bsign b -> bleb a a' = true -> bleb (bmul a b) (bmul a' b) = true.
Proof.
  destruct a, a', b; cbn [bsign bleb bmul]; intros H E; try discriminate; try reflexivity; signs; cbn; auto; try lia;
    bools; try (apply Z.leb_le); try nia; try (subst; cbn; auto; fail); try lia.
Qed.

Lemma bmul_neg_r a b : bmul a (bneg b) = bneg (bmul a b).
Proof. destruct a, b; cbn [bneg bmul bsign]; rewrite ?Z.sgn_opp; signs; cbn; auto; f_equal; ring. Qed.

Lemma bmul_anti a a' b : bsign b <= 0 -> bleb a a' = true -> bleb (bmul a' b) (bmul a b) = true.
Proof.
  intros H E. rewrite <- bneg_bleb, <- !bmul_neg_r. apply bmul_mono; [| exact E].
  destruct b; cbn [bneg bsign] in *; rewrite ?Z.sgn_opp; lia.
Qed.

(** Every value is between two of the corners. *)
Definition some4 (P : bound -> Prop) (f : bound -> bound -> bound) (al ah bl bh : bound) : Prop :=
  P (f al bl) \/ P (f al bh) \/ P (f ah bl) \/ P (f ah bh).

Lemma mul_corner_low al ah bl bh x y : above al x -> below ah x -> above bl y -> below bh y ->
  some4 (fun c => bleb c (Fin (x * y)) = true) bmul al ah bl bh.
Proof.
  rewrite !above_bleb, !below_bleb. intros A1 A2 B1 B2. unfold some4.
  assert (S : forall A, bleb (bmul A (Fin y)) (Fin (x * y)) = true ->
            bleb (bmul A bl) (Fin (x * y)) = true \/ bleb (bmul A bh) (Fin (x * y)) = true).
  { intros A H. destruct (Z.le_ge_cases 0 (bsign A)) as [G | G]; [left | right]; refine (bleb_trans _ _ _ _ H); rewrite !(bmul_comm A);
      [apply bmul_mono | apply bmul_anti]; assumption. }
  destruct (Z.le_ge_cases 0 y) as [G | G].
  - destruct (S al); [| tauto | tauto]. apply (bmul_mono al (Fin x) (Fin y)); [cbn [bsign]; lia | exact A1].
  - destruct (S ah); [| tauto | tauto]. apply (bmul_anti (Fin x) ah (Fin y)); [cbn [bsign]; lia | exact A2].
Qed.

Lemma mul_corner_high al ah bl bh x y : above al x -> below ah x -> above bl y -> below bh y ->
  some4 (fun c => bleb (Fin (x * y)) c = true) bmul al ah bl bh.
Proof.
  rewrite !above_bleb, !below_bleb. intros A1 A2 B1 B2. unfold some4.
  assert (S : forall A, bleb (Fin (x * y)) (bmul A (Fin y)) = true ->
            bleb (Fin (x * y)) (bmul A bl) = true \/ bleb (Fin (x * y)) (bmul A bh) = true).
  { intros A H. destruct (Z.le_ge_cases 0 (bsign A)) as [G | G]; [right | left]; refine (bleb_trans _ _ _ H _); rewrite !(bmul_comm A);
      [apply bmul_mono | apply bmul_anti]; assumption. }
  destruct (Z.le_ge_cases 0 y) as [G | G].
  - destruct (S ah); [| tauto | tauto]. apply (bmul_mono (Fin x) ah (Fin y)); [cbn [bsign]; lia | exact A2].
  - destruct (S al); [| tauto | tauto]. apply (bmul_anti al (Fin x) (Fin y)); [cbn [bsign]; lia | exact A1].
Qed.

Lemma bleb_over b z : bleb b (Fin z) = true -> over b z.
Proof. rewrite <- above_bleb. apply above_over. Qed.
Lemma bleb_under b z : bleb (Fin z) b = true -> under b z.
Proof. rewrite <- below_bleb. apply below_under. Qed.

Lemma corners_sound f al ah bl bh z :
  some4 (fun c => bleb c (Fin z) = true) f al ah bl bh -> some4 (fun c => bleb (Fin z) c = true) f al ah bl bh ->
  over (fst (corners f al ah bl bh)) z /\ under (snd (corners f al ah bl bh)) z.
Proof.
  unfold some4. intros L U. apply corners_within.
  - destruct L as [L | [L | [L | L]]]; apply bleb_over in L; tauto.
  - destruct U as [U | [U | [U | U]]]; apply bleb_under in U; tauto.
Qed.

Lemma mul_sound a b x y : within a x -> within b y -> within (mul a b) (x * y).
Proof.
  intros [L U] [L' U']. unfold mul.
  destruct (corners_sound bmul (lo a) (hi a) (lo b) (hi b) (x * y)) as [H1 H2];
    [apply mul_corner_low; assumption | apply mul_corner_high; assumption |].
  destruct (corners bmul (lo a) (hi a) (lo b) (hi b)). apply make_within; assumption.
Qed.

(** *** Floor quotients *)

Lemma bfdiv_opp a b : bfdiv (bneg a) (bneg b) = bfdiv a b.
Proof.
  destruct a as [| x |], b as [| y |]; cbn [bneg bfdiv bsign]; try reflexivity; try (rewrite Zdiv_opp_opp; reflexivity);
    rewrite ?Z.sgn_opp; signs; reflexivity.
Qed.

Lemma bfdiv_mono a a' b : 0 < bsign b -> bleb a a' = true -> bleb (bfdiv a b) (bfdiv a' b) = true.
Proof.
  destruct a as [| x |], a' as [| x' |], b as [| y |]; cbn [bsign bleb bfdiv]; intros H E; try discriminate; try reflexivity; bools;
    try (apply Z.leb_le, Z.div_le_mono; lia); signs; cbn; auto; lia.
Qed.

Lemma div_anti x y y' : 0 <= x -> 0 < y <= y' -> x / y' <= x / y.
Proof. intros. apply Z.div_le_compat_l; assumption. Qed.
Lemma div_neg x y : x < 0 -> 0 < y -> x / y <= -1.
Proof. intros Hx Hy. assert (x / y < 0) by (apply Z.div_lt_upper_bound; lia). lia. Qed.
Lemma div_mono_neg x y y' : x < 0 -> 0 < y <= y' -> x / y <= x / y'.
Proof.
  intros Hx Hy. apply Z.div_le_lower_bound; [lia |]. pose proof (Z.mul_div_le x y ltac:(lia)).
  pose proof (div_neg x y Hx ltac:(lia)). nia.
Qed.

Lemma bfdiv_anti A b b' : 0 <= bsign A -> 0 < bsign b -> bleb b b' = true -> bleb (bfdiv A b') (bfdiv A b) = true.
Proof.
  destruct A as [| x |], b as [| y |], b' as [| y' |]; cbn [bsign bleb bfdiv]; intros HA Hb E; try discriminate; try reflexivity; try lia; bools.
  - apply Z.leb_le, div_anti; lia.
  - signs; cbn; try lia; try (apply Z.leb_le); try (subst; rewrite Z.div_0_l by lia; lia); apply Z.div_pos; lia.
  - signs; cbn; auto; lia.
  - signs; cbn; auto; lia.
  - signs; cbn; auto; lia.
Qed.

Lemma bfdiv_neg A b b' : bsign A < 0 -> 0 < bsign b -> bleb b b' = true -> bleb (bfdiv A b) (bfdiv A b') = true.
Proof.
  destruct A as [| x |], b as [| y |], b' as [| y' |]; cbn [bsign bleb bfdiv]; intros HA Hb E; try discriminate; try reflexivity; try lia; bools.
  - signs; cbn; auto; lia.
  - signs; cbn; auto; lia.
  - apply Z.leb_le, div_mono_neg; lia.
  - signs; cbn; try lia. apply Z.leb_le, div_neg; lia.
  - signs; cbn; auto; lia.
Qed.

Lemma div_corner_low al l h x y : above al x -> above l y -> below h y -> 0 < bsign l -> 0 < y ->
  bleb (bfdiv al l) (Fin (x / y)) = true \/ bleb (bfdiv al h) (Fin (x / y)) = true.
Proof.
  rewrite !above_bleb, below_bleb. intros A1 B1 B2 P Py.
  pose proof (bfdiv_mono al (Fin x) (Fin y) ltac:(cbn; lia) A1) as H.
  destruct (Z.le_gt_cases 0 (bsign al)) as [G | G]; [right | left]; refine (bleb_trans _ _ _ _ H).
  - apply bfdiv_anti; [exact G | cbn; lia | exact B2].
  - apply bfdiv_neg; [exact G | exact P | exact B1].
Qed.

Lemma div_corner_high ah l h x y : below ah x -> above l y -> below h y -> 0 < bsign l -> 0 < y ->
  bleb (Fin (x / y)) (bfdiv ah l) = true \/ bleb (Fin (x / y)) (bfdiv ah h) = true.
Proof.
  rewrite above_bleb, !below_bleb. intros A1 B1 B2 P Py.
  pose proof (bfdiv_mono (Fin x) ah (Fin y) ltac:(cbn; lia) A1) as H.
  destruct (Z.le_gt_cases 0 (bsign ah)) as [G | G]; [left | right]; refine (bleb_trans _ _ _ H _).
  - apply bfdiv_anti; [exact G | exact P | exact B1].
  - apply bfdiv_neg; [exact G | cbn; lia | exact B2].
Qed.

Lemma div_pos_part al ah l h x y : above al x -> below ah x -> above l y -> below h y -> 0 < bsign l -> 0 < y ->
  over (fst (corners bfdiv al ah l h)) (x / y) /\ under (snd (corners bfdiv al ah l h)) (x / y).
Proof.
  intros A1 A2 B1 B2 P Py. apply corners_sound; unfold some4.
  - destruct (div_corner_low al l h x y); tauto.
  - destruct (div_corner_high ah l h x y); tauto.
Qed.

Lemma div_neg_part al ah l h x y : above al x -> below ah x -> above l y -> below h y -> bsign h < 0 -> y < 0 ->
  over (fst (corners bfdiv al ah l h)) (x / y) /\ under (snd (corners bfdiv al ah l h)) (x / y).
Proof.
  intros A1 A2 B1 B2 P Py. rewrite <- (Zdiv_opp_opp x y).
  assert (Ph : 0 < bsign (bneg h)) by (destruct h; cbn [bneg bsign] in *; rewrite ?Z.sgn_opp; lia).
  apply corners_sound; unfold some4; rewrite <- (bfdiv_opp al l), <- (bfdiv_opp al h), <- (bfdiv_opp ah l), <- (bfdiv_opp ah h).
  - destruct (div_corner_low (bneg ah) (bneg h) (bneg l) (- x) (- y)); auto using bneg_above, bneg_below; try lia; tauto.
  - destruct (div_corner_high (bneg al) (bneg h) (bneg l) (- x) (- y)); auto using bneg_above, bneg_below; try lia; tauto.
Qed.

Lemma floordiv_sound a b x y : within a x -> within b y -> y <> 0 -> within (floordiv a b) (x / y).
Proof.
  intros [L U] [L' U'] Hy. unfold floordiv.
  destruct (bleb (lo b) (Fin (-1))) eqn:N; destruct (bleb (Fin 1) (hi b)) eqn:P.
  - destruct (Z.lt_ge_cases y 0) as [G | G].
    + destruct (div_neg_part (lo a) (hi a) (lo b) (bmin (hi b) (Fin (-1))) x y) as [H1 H2]; auto.
      { apply below_bmin; [exact U' | simpl; lia]. }
      { unfold bmin. destruct (bleb (hi b) (Fin (-1))) eqn:E; [| reflexivity]. destruct (hi b); cbn in *; bools; lia. }
      destruct (corners bfdiv (lo a) (hi a) (lo b) (bmin (hi b) (Fin (-1)))).
      destruct (corners bfdiv (lo a) (hi a) (bmax (lo b) (Fin 1)) (hi b)).
      apply make_within; [apply over_bmin_l | apply under_bmax_l]; assumption.
    + destruct (div_pos_part (lo a) (hi a) (bmax (lo b) (Fin 1)) (hi b) x y) as [H1 H2]; auto; try lia.
      { apply above_bmax; [exact L' | simpl; lia]. }
      { unfold bmax. destruct (bleb (Fin 1) (lo b)) eqn:E; [| reflexivity]. destruct (lo b); cbn in *; bools; lia. }
      destruct (corners bfdiv (lo a) (hi a) (lo b) (bmin (hi b) (Fin (-1)))).
      destruct (corners bfdiv (lo a) (hi a) (bmax (lo b) (Fin 1)) (hi b)).
      apply make_within; [apply over_bmin_r | apply under_bmax_r]; assumption.
  - assert (G : y < 0) by (destruct (hi b); cbn in *; try discriminate; try tauto; bools; lia).
    destruct (div_neg_part (lo a) (hi a) (lo b) (bmin (hi b) (Fin (-1))) x y) as [H1 H2]; auto.
    { apply below_bmin; [exact U' | simpl; lia]. }
    { unfold bmin. destruct (bleb (hi b) (Fin (-1))) eqn:E; [| reflexivity]. destruct (hi b); cbn in *; bools; lia. }
    destruct (corners bfdiv (lo a) (hi a) (lo b) (bmin (hi b) (Fin (-1)))). apply make_within; assumption.
  - assert (G : 0 < y) by (destruct (lo b); cbn in *; try discriminate; try tauto; bools; lia).
    destruct (div_pos_part (lo a) (hi a) (bmax (lo b) (Fin 1)) (hi b) x y) as [H1 H2]; auto; try lia.
    { apply above_bmax; [exact L' | simpl; lia]. }
    { unfold bmax. destruct (bleb (Fin 1) (lo b)) eqn:E; [| reflexivity]. destruct (lo b); cbn in *; bools; lia. }
    destruct (corners bfdiv (lo a) (hi a) (bmax (lo b) (Fin 1)) (hi b)). apply make_within; assumption.
  - split; exact I.
Qed.

(** *** Remainders *)

Lemma pred_under b y z : below b y -> z < y -> under (badd b (Fin (-1))) z.
Proof. destruct b; simpl; try tauto. lia. Qed.
Lemma succ_over b y z : above b y -> y < z -> over (badd b (Fin 1)) z.
Proof. destruct b; simpl; try tauto. lia. Qed.

Lemma modulo__sound a b x y : within a x -> within b y -> y <> 0 -> within (modulo_ a b) (x mod y).
Proof.
  intros Hx Hy N. pose proof Hx as [L U]. pose proof Hy as [L' U']. unfold modulo_.
  destruct (0 <? bsign (lo b)) eqn:P.
  - assert (Py : 0 < y) by (destruct (lo b); cbn in *; try tauto; bools; lia). pose proof (Z.mod_pos_bound x y Py) as M.
    destruct (nonneg a) eqn:G; cbn [andb].
    + pose proof (nonneg_spec a x G Hx) as Px. destruct (blt (hi a) (lo b)) eqn:Lt.
      * rewrite Z.mod_small; [exact Hx |]. unfold blt in Lt. bools.
        destruct (hi a), (lo b); cbn in *; try discriminate; try tauto; bools; lia.
      * apply make_within; [simpl; lia |]. pose proof (Z.mod_le x y Px Py) as M'.
        unfold bmin. destruct (bleb (hi a) (badd (hi b) (Fin (-1)))).
        -- destruct (hi a); cbn in *; try tauto; lia.
        -- apply (pred_under _ y); [exact U' | lia].
    + apply make_within; [simpl; lia | apply (pred_under _ y); [exact U' | lia]].
  - destruct (bsign (hi b) <? 0) eqn:Q.
    + assert (Py : y < 0) by (destruct (hi b); cbn in *; try tauto; bools; lia). pose proof (Z.mod_neg_bound x y Py) as M.
      destruct (nonpos a) eqn:G; cbn [andb].
      * pose proof (nonpos_spec a x G Hx) as Px. destruct (blt (hi b) (lo a)) eqn:Lt.
        -- rewrite <- (Z.opp_involutive x), <- (Z.opp_involutive y), Zmod_opp_opp, Z.mod_small, Z.opp_involutive; [exact Hx |].
           unfold blt in Lt. bools. destruct (lo a), (hi b); cbn in *; try discriminate; try tauto; bools; lia.
        -- apply make_within; [| simpl; lia].
           assert (M' : x <= x mod y).
           { rewrite <- (Z.opp_involutive x) at 2. rewrite <- (Z.opp_involutive y), Zmod_opp_opp.
             pose proof (Z.mod_le (- x) (- y) ltac:(lia) ltac:(lia)). lia. }
           unfold bmax. destruct (bleb (badd (lo b) (Fin 1)) (lo a)).
           ++ destruct (lo a); cbn in *; try tauto; lia.
           ++ apply (succ_over _ y); [exact L' | lia].
      * apply make_within; [apply (succ_over _ y); [exact L' | lia] | simpl; lia].
    + apply make_within.
      * destruct (Z.lt_ge_cases y 0) as [G | G].
        -- apply over_bmin_r, (succ_over _ y); [exact L' | apply Z.mod_neg_bound; lia].
        -- apply over_bmin_l. simpl. left. apply Z.mod_pos_bound. lia.
      * destruct (Z.lt_ge_cases y 0) as [G | G].
        -- apply under_bmax_l. simpl. left. apply Z.mod_neg_bound. lia.
        -- apply under_bmax_r, (pred_under _ y); [exact U' | apply Z.mod_pos_bound; lia].
Qed.

Lemma modulo_sound a b x y : within a x -> within b y -> y <> 0 -> within (modulo a b) (x mod y).
Proof.
  intros Hx Hy N. unfold modulo. destruct a as [[| al |] [| ah |]], b as [[| m |] [| m' |]]; try (apply modulo__sound; assumption).
  destruct ((m =? m') && negb (m =? 0) && (al / m =? ah / m)) eqn:E; [| apply modulo__sound; assumption].
  bools. subst m'. destruct Hx as [L U], Hy as [L' U']. simpl in *. assert (y = m) by lia. subst y.
  assert (Q : x / m = al / m).
  { destruct (Z.lt_ge_cases m 0).
    - pose proof (Z.div_le_mono (- ah) (- x) (- m) ltac:(lia) ltac:(lia)). pose proof (Z.div_le_mono (- x) (- al) (- m) ltac:(lia) ltac:(lia)).
      rewrite !Zdiv_opp_opp in *. lia.
    - pose proof (Z.div_le_mono al x m ltac:(lia) L). pose proof (Z.div_le_mono x ah m ltac:(lia) U). lia. }
  pose proof (Z.div_mod x m N). pose proof (Z.div_mod al m N). pose proof (Z.div_mod ah m N).
  apply make_within; simpl; left; nia.
Qed.

(** ** Bits

    An int is in [-2^k, 2^k - 1] when shifted right by [k] it is 0 or -1, which the operations on
    bits keep. *)
Lemma small_bits k z : 0 <= k -> (- 2 ^ k <= z < 2 ^ k <-> Z.shiftr z k = 0 \/ Z.shiftr z k = -1).
Proof.
  intros Hk. rewrite Z.shiftr_div_pow2 by exact Hk. pose proof (Z.pow_pos_nonneg 2 k ltac:(lia) Hk) as P.
  pose proof (Z.div_mod z (2 ^ k) ltac:(lia)). pose proof (Z.mod_pos_bound z (2 ^ k) P). split.
  - intros. assert (- 1 <= z / 2 ^ k < 1); [split |]; [apply Z.div_le_lower_bound; lia | apply Z.div_lt_upper_bound; lia | lia].
  - nia.
Qed.

Lemma bits_closed k x y : 0 <= k -> - 2 ^ k <= x < 2 ^ k -> - 2 ^ k <= y < 2 ^ k ->
  - 2 ^ k <= Z.land x y < 2 ^ k /\ - 2 ^ k <= Z.lor x y < 2 ^ k /\ - 2 ^ k <= Z.lxor x y < 2 ^ k.
Proof.
  intros Hk Hx Hy. rewrite (small_bits k x Hk) in Hx. rewrite (small_bits k y Hk) in Hy.
  rewrite !(small_bits k _ Hk), Z.shiftr_land, Z.shiftr_lor, Z.shiftr_lxor.
  destruct Hx as [-> | ->], Hy as [-> | ->]; simpl; lia.
Qed.

Lemma bmin_fin a b l : bmin a b = Fin l -> bleb (Fin l) a = true /\ bleb (Fin l) b = true.
Proof.
  unfold bmin. destruct (bleb a b) eqn:E; intros ->; [rewrite bleb_refl; auto |].
  split; [apply bleb_total, E | apply bleb_refl].
Qed.
Lemma bmax_fin a b h : bmax a b = Fin h -> bleb a (Fin h) = true /\ bleb b (Fin h) = true.
Proof.
  unfold bmax. destruct (bleb b a) eqn:E; intros ->; [rewrite bleb_refl; auto |].
  split; [apply bleb_total, E | apply bleb_refl].
Qed.

Lemma pow2_above_spec a b : pow2_above a b = PosInf \/
  exists k, 0 <= k /\ pow2_above a b = Fin (2 ^ k) /\
    forall x y, within a x -> within b y -> - 2 ^ k <= x < 2 ^ k /\ - 2 ^ k <= y < 2 ^ k.
Proof.
  unfold pow2_above.
  destruct (bmin (bmin (lo a) (lo b)) (Fin 0)) as [| l |] eqn:El; auto.
  destruct (bmax (bmax (hi a) (hi b)) (Fin 0)) as [| h |] eqn:Eh; auto. right.
  apply bmin_fin in El as [El _]. apply bmax_fin in Eh as [Eh _].
  assert (V : forall x y, within a x -> within b y -> l <= x <= h /\ l <= y <= h).
  { intros x y [L U] [L' U'].
    unfold bmin in El. unfold bmax in Eh.
    destruct (bleb (lo a) (lo b)) eqn:E1; destruct (bleb (hi b) (hi a)) eqn:E2; try (apply bleb_total in E1); try (apply bleb_total in E2);
      destruct (lo a), (lo b), (hi a), (hi b); cbn in *; try tauto; try discriminate; bools; lia. }
  set (m := Z.max (- l) (h + 1)). destruct (m <=? 1) eqn:M; bools.
  - exists 0. split; [lia |]. split; [reflexivity |]. intros x y Hx Hy. destruct (V x y Hx Hy). change (2 ^ 0) with 1. lia.
  - exists (Z.log2 (m - 1) + 1). pose proof (Z.log2_nonneg (m - 1)). split; [lia |]. split; [reflexivity |].
    pose proof (Z.log2_spec (m - 1) ltac:(lia)) as [_ P]. replace (Z.succ (Z.log2 (m - 1))) with (Z.log2 (m - 1) + 1) in P by lia.
    intros x y Hx Hy. destruct (V x y Hx Hy). lia.
Qed.

Lemma bitand_sound a b x y : within a x -> within b y -> within (bitand a b) (Z.land x y).
Proof.
  intros Hx Hy. pose proof Hx as [_ U]. pose proof Hy as [_ U']. unfold bitand.
  assert (R1 : nonneg a = true -> 0 <= Z.land x y /\ below (hi a) (Z.land x y)).
  { intros N. rewrite Z.land_comm. pose proof (land_range y x (nonneg_spec a x N Hx)). split; [lia |].
    destruct (hi a); simpl in *; lia. }
  assert (R2 : nonneg b = true -> 0 <= Z.land x y /\ below (hi b) (Z.land x y)).
  { intros N. pose proof (land_range x y (nonneg_spec b y N Hy)). split; [lia |]. destruct (hi b); simpl in *; lia. }
  destruct (nonneg a) eqn:Na; destruct (nonneg b) eqn:Nb; cbn [andb].
  - destruct (R1 eq_refl), (R2 eq_refl). apply make_within; [simpl; lia | apply below_under, below_bmin; assumption].
  - destruct (R1 eq_refl). apply make_within; [simpl; lia | apply below_under; assumption].
  - destruct (R2 eq_refl). apply make_within; [simpl; lia | apply below_under; assumption].
  - destruct (full a && full b); [| split; exact I].
    destruct (pow2_above_spec a b) as [-> | (k & Hk & -> & V)]; [split; exact I |].
    destruct (V x y Hx Hy) as [Vx Vy]. destruct (bits_closed k x y Hk Vx Vy) as [H _]. apply make_within; simpl; lia.
Qed.

Lemma lor_ge x y : 0 <= x -> 0 <= y -> x <= Z.lor x y.
Proof.
  intros Hx Hy. assert (E : Z.lor x y = x + Z.ldiff y x).
  { rewrite Z.add_nocarry_lxor.
    - apply Z.bits_inj'. intros i Hi. rewrite Z.lor_spec, Z.lxor_spec, Z.ldiff_spec.
      destruct (Z.testbit x i), (Z.testbit y i); reflexivity.
    - apply Z.bits_inj'. intros i Hi. rewrite Z.land_spec, Z.ldiff_spec, Z.bits_0.
      destruct (Z.testbit x i), (Z.testbit y i); reflexivity. }
  pose proof (proj2 (Z.ldiff_nonneg y x) (or_introl Hy)). lia.
Qed.

Lemma bitor_xor_sound xor a b x y : within a x -> within b y ->
  within (bitor_xor xor a b) (if xor then Z.lxor x y else Z.lor x y).
Proof.
  intros Hx Hy. unfold bitor_xor.
  assert (V : forall k, 0 <= k -> - 2 ^ k <= x < 2 ^ k /\ - 2 ^ k <= y < 2 ^ k -> - 2 ^ k <= (if xor then Z.lxor x y else Z.lor x y) < 2 ^ k).
  { intros k Hk [Vx Vy]. destruct (bits_closed k x y Hk Vx Vy) as (_ & H1 & H2). destruct xor; assumption. }
  assert (H2 : under (badd (pow2_above a b) (Fin (-1))) (if xor then Z.lxor x y else Z.lor x y)).
  { destruct (pow2_above_spec a b) as [-> | (k & Hk & -> & W)]; [exact I |]. specialize (V k Hk (W x y Hx Hy)). simpl. lia. }
  destruct (nonneg a && nonneg b) eqn:N.
  - bools. match goal with H : nonneg a = true, H' : nonneg b = true |- _ =>
      pose proof (nonneg_spec a x H Hx) as Px; pose proof (nonneg_spec b y H' Hy) as Py end.
    apply make_within; [| exact H2]. destruct xor.
    + simpl. left. apply Z.lxor_nonneg. lia.
    + pose proof (lor_ge x y Px Py). pose proof (lor_ge y x Py Px) as H'. rewrite Z.lor_comm in H'.
      destruct Hx as [L _], Hy as [L' _]. apply above_over, above_bmax; [destruct (lo a) | destruct (lo b)]; simpl in *; lia.
  - destruct (full a && full b); [| split; exact I]. apply make_within; [| exact H2].
    destruct (pow2_above_spec a b) as [-> | (k & Hk & -> & W)]; [exact I |]. specialize (V k Hk (W x y Hx Hy)). simpl. lia.
Qed.

(** ** Shifts and powers

    These read a bound past a power of 2 as past 128 bits: the operands' bounds are inside them. *)
Definition fits (r : range) : Prop :=
  (forall l, lo r = Fin l -> outside l = false) /\ (forall h, hi r = Fin h -> outside h = false).

Lemma make_fits l h : fits (make l h).
Proof.
  split; simpl; intros z.
  - destruct l as [| x |]; simpl; try discriminate. destruct (outside x) eqn:E; [discriminate | intros [= <-]; exact E].
  - destruct h as [| x |]; simpl; try discriminate. destruct (outside x) eqn:E; [discriminate | intros [= <-]; exact E].
Qed.

Lemma inside z : outside z = false -> - 2 ^ 127 <= z < 2 ^ 127.
Proof. unfold outside, cap_lo, cap_hi. intros H. bools. lia. Qed.

Lemma pow_ge a b : 0 <= a <= b -> 2 ^ a <= 2 ^ b.
Proof. intros. apply Z.pow_le_mono_r; lia. Qed.

Lemma cap_pow c : shift_cap < c -> cap_hi < 2 ^ c /\ - 2 ^ c < cap_lo /\ 2 ^ 127 <= 2 ^ c.
Proof.
  intros H. unfold shift_cap in H. pose proof (pow_ge 128 c ltac:(lia)) as P. unfold cap_hi, cap_lo.
  change (2 ^ 128) with (2 * 2 ^ 127) in P. lia.
Qed.

Lemma bmax0 l n : above l n -> 0 <= n -> exists k, bmax l (Fin 0) = Fin k /\ 0 <= k <= n.
Proof.
  intros L N. unfold bmax. destruct l as [| z |]; cbn in *; [exists 0; split; [reflexivity | lia] | | tauto].
  destruct (0 <=? z) eqn:E; bools; eexists; (split; [reflexivity |]); lia.
Qed.

Lemma shl_sound a n x c : within a x -> within n c -> 0 <= c -> within (shift true a n) (Z.shiftl x c).
Proof.
  intros [L U] [L' U'] Hc. rewrite Z.shiftl_mul_pow2 by exact Hc. unfold shift.
  destruct (bsign (hi n) <? 0) eqn:S; [split; exact I |].
  destruct (bmax0 _ _ L' Hc) as (k & Ek & Hk). rewrite Ek.
  pose proof (pow_ge k c Hk) as Pk. pose proof (Z.pow_pos_nonneg 2 k ltac:(lia) ltac:(lia)) as Pk0.
  pose proof (Z.pow_pos_nonneg 2 c ltac:(lia) Hc) as Pc.
  assert (Low : over (shl_b (lo a) (Fin k)) (x * 2 ^ c) \/ over (shl_b (lo a) (hi n)) (x * 2 ^ c)).
  { destruct (lo a) as [| l |]; simpl in L; try tauto; try (left; exact I). cbn [shl_b].
    destruct (Z.eqb_spec l 0) as [-> | Nl]; [left; simpl; nia |].
    destruct (Z.lt_ge_cases l 0) as [G | G].
    - right. destruct (hi n) as [| h |]; simpl in U'; try tauto; [| rewrite Z.sgn_neg by exact G; exact I].
      destruct (h <=? shift_cap); [| rewrite Z.sgn_neg by exact G; exact I].
      pose proof (pow_ge c h ltac:(lia)). simpl. left. nia.
    - left. destruct (k <=? shift_cap) eqn:C; [simpl; left; nia |]. rewrite Z.sgn_pos by lia. bools.
      destruct (cap_pow k C). simpl. nia. }
  assert (High : under (shl_b (hi a) (Fin k)) (x * 2 ^ c) \/ under (shl_b (hi a) (hi n)) (x * 2 ^ c)).
  { destruct (hi a) as [| l |]; simpl in U; try tauto; try (left; exact I). cbn [shl_b].
    destruct (Z.eqb_spec l 0) as [-> | Nl]; [left; simpl; nia |].
    destruct (Z.lt_ge_cases l 0) as [G | G].
    - left. destruct (k <=? shift_cap) eqn:C; [simpl; left; nia |]. rewrite Z.sgn_neg by lia. bools.
      destruct (cap_pow k C) as (_ & C2 & _). simpl. nia.
    - right. destruct (hi n) as [| h |]; simpl in U'; try tauto; [| rewrite Z.sgn_pos by lia; exact I].
      destruct (h <=? shift_cap); [| rewrite Z.sgn_pos by lia; exact I].
      pose proof (pow_ge c h ltac:(lia)). simpl. left. nia. }
  destruct (corners_within shl_b (lo a) (hi a) (Fin k) (hi n) (x * 2 ^ c)) as [H1 H2]; [tauto | tauto |].
  destruct (corners shl_b (lo a) (hi a) (Fin k) (hi n)). apply make_within; assumption.
Qed.

Lemma div_pow_far x c : - 2 ^ 127 <= x < 2 ^ 127 -> shift_cap < c -> x / 2 ^ c = if x <? 0 then -1 else 0.
Proof.
  intros Hx Hc. destruct (cap_pow c Hc) as (_ & _ & P). destruct (Z.ltb_spec x 0).
  - symmetry. apply Z.div_unique with (r := x + 2 ^ c); lia.
  - apply Z.div_small. lia.
Qed.

Lemma shr_sound a n x c : fits a -> within a x -> within n c -> 0 <= c -> within (shift false a n) (Z.shiftr x c).
Proof.
  intros [Fl Fh] [L U] [L' U'] Hc. rewrite Z.shiftr_div_pow2 by exact Hc. unfold shift.
  destruct (bsign (hi n) <? 0) eqn:S; [split; exact I |].
  destruct (bmax0 _ _ L' Hc) as (k & Ek & Hk). rewrite Ek.
  pose proof (pow_ge k c Hk) as Pk. pose proof (Z.pow_pos_nonneg 2 k ltac:(lia) ltac:(lia)) as Pk0.
  pose proof (Z.pow_pos_nonneg 2 c ltac:(lia) Hc) as Pc.
  assert (Low : over (shr_b (lo a) (Fin k)) (x / 2 ^ c) \/ over (shr_b (lo a) (hi n)) (x / 2 ^ c)).
  { destruct (lo a) as [| l |]; simpl in L; try tauto; try (left; exact I).
    pose proof (inside l (Fl l eq_refl)) as Il. pose proof (Z.div_le_mono l x (2 ^ c) Pc L) as M.
    destruct (Z.lt_ge_cases l 0) as [G | G].
    - left. cbn [shr_b]. pose proof (div_mono_neg l (2 ^ k) (2 ^ c) G ltac:(lia)) as D.
      destruct (k <=? shift_cap) eqn:C; [simpl; left; lia |]. bools.
      rewrite (div_pow_far l k Il C) in D. destruct (l <? 0); simpl; left; lia.
    - right. assert (P : 0 <= x / 2 ^ c) by (apply Z.div_pos; lia).
      destruct (hi n) as [| h |]; simpl in U'; try tauto; cbn [shr_b bsign].
      + pose proof (pow_ge c h ltac:(lia)). pose proof (div_anti l (2 ^ c) (2 ^ h) G ltac:(lia)).
        destruct (h <=? shift_cap); [simpl; left; lia |]. destruct (Z.ltb_spec l 0); [lia |]. simpl; left; lia.
      + destruct (Z.ltb_spec (Z.sgn l) 0); [pose proof (Z.sgn_nonneg l); lia |]. simpl. left. lia. }
  assert (High : under (shr_b (hi a) (Fin k)) (x / 2 ^ c) \/ under (shr_b (hi a) (hi n)) (x / 2 ^ c)).
  { destruct (hi a) as [| l |]; simpl in U; try tauto; try (left; exact I).
    pose proof (inside l (Fh l eq_refl)) as Il. pose proof (Z.div_le_mono x l (2 ^ c) Pc U) as M.
    destruct (Z.lt_ge_cases l 0) as [G | G].
    - right. assert (P : x / 2 ^ c <= -1) by (apply div_neg; lia).
      destruct (hi n) as [| h |]; simpl in U'; try tauto; cbn [shr_b bsign].
      + pose proof (pow_ge c h ltac:(lia)). pose proof (div_mono_neg l (2 ^ c) (2 ^ h) G ltac:(lia)).
        destruct (h <=? shift_cap); [simpl; left; lia |]. destruct (Z.ltb_spec l 0); [| lia]. simpl; left; lia.
      + rewrite Z.sgn_neg by exact G. simpl. left. lia.
    - left. cbn [shr_b]. pose proof (div_anti l (2 ^ k) (2 ^ c) G ltac:(lia)) as D.
      destruct (k <=? shift_cap) eqn:C; [simpl; left; lia |]. bools.
      rewrite (div_pow_far l k Il C) in D. destruct (l <? 0); simpl; left; lia. }
  destruct (corners_within shr_b (lo a) (hi a) (Fin k) (hi n) (x / 2 ^ c)) as [H1 H2]; [tauto | tauto |].
  destruct (corners shr_b (lo a) (hi a) (Fin k) (hi n)). apply make_within; assumption.
Qed.

Lemma pow_abs z n : 0 <= n -> Z.abs (z ^ n) = Z.abs z ^ n.
Proof. intros. apply Z.abs_pow. Qed.

(** A bound's power is computed, or known to leave 128 bits. *)
Lemma pow_b_spec z n : 0 < n ->
  pow_b (Fin z) n = Fin (z ^ n) \/ (pow_b (Fin z) n = PosInf /\ cap_hi < z ^ n) \/ (pow_b (Fin z) n = NegInf /\ z ^ n < cap_lo).
Proof.
  intros Hn. cbn [pow_b].
  destruct (Z.eqb_spec z 0) as [-> |]; [rewrite Z.pow_0_l by exact Hn; auto |].
  destruct (Z.eqb_spec z 1) as [-> |]; [rewrite Z.pow_1_l by lia; auto |].
  destruct (Z.eqb_spec z (-1)) as [-> |].
  { left. change ((-1) ^ n) with ((- (1)) ^ n). destruct (Z.odd n) eqn:O.
    - apply Z.odd_spec in O. rewrite (Z.pow_opp_odd 1 n O), Z.pow_1_l by lia. reflexivity.
    - rewrite <- Z.negb_even in O. apply negb_false_iff, Z.even_spec in O. rewrite (Z.pow_opp_even 1 n O), Z.pow_1_l by lia. reflexivity. }
  destruct ((1000000 <? n) || (2 * shift_cap <? Z.log2 (Z.abs z) * n)) eqn:Big; [| auto]. right.
  assert (G : 2 ^ 128 <= Z.abs z ^ n).
  { pose proof (Z.log2_spec (Z.abs z) ltac:(lia)) as [Lg _]. pose proof (Z.log2_nonneg (Z.abs z)).
    assert (1 <= Z.log2 (Z.abs z)) by (apply (Z.log2_le_pow2 (Z.abs z) 1); lia).
    transitivity (2 ^ (Z.log2 (Z.abs z) * n)).
    - apply pow_ge. apply orb_true_iff in Big as [B | B]; bools; unfold shift_cap in *; nia.
    - rewrite Z.pow_mul_r by lia. apply Z.pow_le_mono_l. lia. }
  rewrite <- pow_abs in G by lia. change (2 ^ 128) with (2 * 2 ^ 127) in G. unfold cap_hi, cap_lo.
  destruct (Z.ltb_spec z 0) as [Nz | Pz]; cbn [andb].
  - destruct (Z.odd n) eqn:O; cbn [inf_of Z.ltb Z.compare].
    + right. split; [reflexivity |]. apply Z.odd_spec in O. pose proof (Z.pow_opp_odd (- z) n O) as Q. rewrite Z.opp_involutive in Q.
      pose proof (Z.pow_pos_nonneg (- z) n ltac:(lia) ltac:(lia)). lia.
    + left. split; [reflexivity |]. rewrite <- Z.negb_even in O. apply negb_false_iff, Z.even_spec in O.
      pose proof (Z.pow_even_nonneg z n O). lia.
  - left. split; [reflexivity |]. pose proof (Z.pow_pos_nonneg z n ltac:(lia) ltac:(lia)). lia.
Qed.

Lemma pow_over b n z : 0 < n -> (forall l, b = Fin l -> l ^ n <= z) -> (b = NegInf -> Z.odd n = true) -> b <> PosInf -> over (pow_b b n) z.
Proof.
  intros Hn H1 H2 H3. destruct b as [| l |]; [cbn; rewrite (H2 eq_refl); exact I | | congruence].
  specialize (H1 l eq_refl). destruct (pow_b_spec l n Hn) as [-> | [[-> C] | [-> C]]]; simpl; [lia | lia | exact I].
Qed.

Lemma pow_under b n z : 0 < n -> (forall h, b = Fin h -> z <= h ^ n) -> (b = NegInf -> Z.odd n = false) -> under (pow_b b n) z.
Proof.
  intros Hn H1 H2. destruct b as [| h |]; [cbn; rewrite (H2 eq_refl); exact I | | exact I].
  specialize (H1 h eq_refl). destruct (pow_b_spec h n Hn) as [-> | [[-> C] | [-> C]]]; simpl; [lia | exact I | lia].
Qed.

Lemma pow_odd_mono x y n : 0 < n -> Z.Odd n -> x <= y -> x ^ n <= y ^ n.
Proof.
  intros Hn O H. destruct (Z.lt_ge_cases y 0) as [Ny | Py].
  - pose proof (Z.pow_opp_odd (- x) n O) as Qx. pose proof (Z.pow_opp_odd (- y) n O) as Qy. rewrite Z.opp_involutive in Qx, Qy.
    pose proof (Z.pow_le_mono_l (- y) (- x) n ltac:(lia)). lia.
  - destruct (Z.lt_ge_cases x 0) as [Nx | Px].
    + pose proof (Z.pow_opp_odd (- x) n O) as Qx. rewrite Z.opp_involutive in Qx.
      pose proof (Z.pow_nonneg (- x) n ltac:(lia)). pose proof (Z.pow_nonneg y n Py). lia.
    + apply Z.pow_le_mono_l. lia.
Qed.

Lemma pow_even_mono x y n : Z.Even n -> Z.abs x <= Z.abs y -> x ^ n <= y ^ n.
Proof.
  intros E H. rewrite (Z.pow_even_abs x n E), (Z.pow_even_abs y n E). apply Z.pow_le_mono_l. lia.
Qed.

Lemma power_sound a n x : 0 <= n -> within a x -> within (power a n) (x ^ n).
Proof.
  intros Hn Hx. pose proof Hx as [L U]. unfold power. destruct (Z.eqb_spec n 0) as [-> | N]; [apply point_sound |].
  assert (Pn : 0 < n) by lia. destruct (Z.odd n) eqn:O.
  - apply Z.odd_spec in O. assert (O' : Z.odd n = true) by (apply Z.odd_spec; exact O). apply make_within.
    + apply pow_over; auto; [| intros E; rewrite E in L; exact L]. intros l E. rewrite E in L. apply pow_odd_mono; auto.
    + destruct (hi a) as [| h |]; simpl in U; try tauto; try exact I. apply pow_under; auto; [| discriminate].
      intros h' [= <-]. apply pow_odd_mono; auto.
  - rewrite <- Z.negb_even in O. apply negb_false_iff, Z.even_spec in O. assert (O' : Z.odd n = false).
    { rewrite <- Z.negb_even. apply negb_false_iff, Z.even_spec, O. }
    assert (UL : x <= 0 -> under (pow_b (lo a) n) (x ^ n)).
    { intros Nx. apply pow_under; auto. intros l E. rewrite E in L. simpl in L. apply pow_even_mono; [exact O | lia]. }
    assert (UH : 0 <= x -> under (pow_b (hi a) n) (x ^ n)).
    { intros Px. apply pow_under; auto. intros h E. rewrite E in U. simpl in U. apply pow_even_mono; [exact O | lia]. }
    destruct ((bsign (lo a) <? 0) && (0 <? bsign (hi a))) eqn:Sp.
    + apply make_within; [simpl; left; apply Z.pow_even_nonneg, O |].
      destruct (Z.le_ge_cases x 0); [apply under_bmax_l | apply under_bmax_r]; auto.
    + apply andb_false_iff in Sp. destruct Sp as [Sp | Sp]; bools.
      * assert (P : nonneg a = true) by (apply Z.leb_le; exact Sp). pose proof (nonneg_spec a x P Hx) as Px.
        apply make_within; [| apply under_bmax_r; auto]. apply over_bmin_l. unfold nonneg in P.
        apply pow_over; auto; [| intros E; rewrite E in Sp; cbn in Sp; lia | intros E; rewrite E in L; exact L].
        intros l E. rewrite E in *. simpl in *. apply pow_even_mono; [exact O |]. pose proof (Z.sgn_nonneg l). lia.
      * assert (P : nonpos a = true) by (apply Z.leb_le; exact Sp). pose proof (nonpos_spec a x P Hx) as Px.
        apply make_within; [| apply under_bmax_l; auto]. apply over_bmin_r. unfold nonpos in P.
        apply pow_over; auto; [| intros E; rewrite E in U; destruct U | intros E; rewrite E in Sp; cbn in Sp; lia].
        intros h E. rewrite E in *. simpl in U. cbn [bsign] in Sp. apply pow_even_mono; [exact O |].
        pose proof (Z.sgn_pos_iff h). lia.
Qed.

(** ** One rule for every operation *)
Inductive iop : Type := OAdd | OSub | OMul | ODiv | OMod | OAnd | OOr | OXor | OShl | OShr | OMin | OMax.
Inductive uop : Type := UNeg | UAbs | UPow (n : Z).  (** [UPow]: by a constant *)

(** Python's value; [None]: the operation raises. *)
Definition pyop (o : iop) (x y : Z) : option Z :=
  match o with
  | OAdd => Some (x + y) | OSub => Some (x - y) | OMul => Some (x * y)
  | ODiv => if y =? 0 then None else Some (x / y)
  | OMod => if y =? 0 then None else Some (x mod y)
  | OAnd => Some (Z.land x y) | OOr => Some (Z.lor x y) | OXor => Some (Z.lxor x y)
  | OShl => if y <? 0 then None else Some (Z.shiftl x y)
  | OShr => if y <? 0 then None else Some (Z.shiftr x y)
  | OMin => Some (Z.min x y) | OMax => Some (Z.max x y)
  end.

Definition pyun (u : uop) (x : Z) : option Z :=
  match u with UNeg => Some (- x) | UAbs => Some (Z.abs x) | UPow n => if n <? 0 then None else Some (x ^ n) end.

Definition binop (o : iop) (a b : range) : range :=
  match o with
  | OAdd => add a b | OSub => sub a b | OMul => mul a b | ODiv => floordiv a b | OMod => modulo a b
  | OAnd => bitand a b | OOr => bitor_xor false a b | OXor => bitor_xor true a b
  | OShl => shift true a b | OShr => shift false a b | OMin => min_ a b | OMax => max_ a b
  end.

Definition unop (u : uop) (a : range) : range := match u with UNeg => neg a | UAbs => abs a | UPow n => power a n end.

Theorem binop_sound o a b x y z : fits a -> within a x -> within b y -> pyop o x y = Some z -> within (binop o a b) z.
Proof.
  intros F Hx Hy. destruct o; simpl; try (intros [= <-]).
  - apply add_sound; assumption.
  - apply sub_sound; assumption.
  - apply mul_sound; assumption.
  - destruct (Z.eqb_spec y 0); [discriminate |]. intros [= <-]. apply floordiv_sound; assumption.
  - destruct (Z.eqb_spec y 0); [discriminate |]. intros [= <-]. apply modulo_sound; assumption.
  - apply bitand_sound; assumption.
  - apply (bitor_xor_sound false); assumption.
  - apply (bitor_xor_sound true); assumption.
  - destruct (Z.ltb_spec y 0); [discriminate |]. intros [= <-]. apply shl_sound; assumption.
  - destruct (Z.ltb_spec y 0); [discriminate |]. intros [= <-]. apply shr_sound; assumption.
  - apply min_sound; assumption.
  - apply max_sound; assumption.
Qed.

Theorem unop_sound u a x z : within a x -> pyun u x = Some z -> within (unop u a) z.
Proof.
  intros Hx. destruct u; simpl; try (intros [= <-]).
  - apply neg_sound, Hx.
  - apply abs_sound, Hx.
  - destruct (Z.ltb_spec n 0); [discriminate |]. intros [= <-]. apply power_sound; assumption.
Qed.

Lemma none_fits : fits none. Proof. split; discriminate. Qed.

Lemma corner_fits (p : bound * bound) : fits (let '(l, h) := p in make l h).
Proof. destruct p. apply make_fits. Qed.

Lemma binop_fits o a b : fits a -> fits (binop o a b).
Proof.
  intros F.
  assert (M : forall a b, fits a -> fits (modulo_ a b)).
  { intros a' b' F'. unfold modulo_. repeat (match goal with |- context [if ?c then _ else _] => destruct c end); try apply make_fits; exact F'. }
  destruct o; cbn [binop]; unfold add, sub, min_, max_, bitand, bitor_xor, shift; try apply make_fits;
    try (repeat (match goal with |- context [if ?c then _ else _] => destruct c end); solve [apply make_fits | apply none_fits | apply corner_fits]).
  - unfold floordiv. repeat (match goal with |- context [if ?c then _ else _] => destruct c
      | |- context [let '(_, _) := ?c in _] => destruct c end); try apply make_fits; apply none_fits.
  - unfold modulo. destruct a as [[| al |] [| ah |]], b as [[| m |] [| m' |]]; try (apply M; exact F).
    destruct (_ && _); [apply make_fits | apply M; exact F].
Qed.

Lemma unop_fits u a : fits a -> fits (unop u a).
Proof.
  intros F. destruct u; simpl; try apply make_fits.
  - unfold abs. destruct (nonneg a); [exact F |]. destruct (nonpos a); apply make_fits.
  - unfold power, point. repeat (match goal with |- context [if ?c then _ else _] => destruct c end); apply make_fits.
Qed.

(** One range inside another. *)
Definition inside_of (a b : range) : bool := bleb (lo b) (lo a) && bleb (hi a) (hi b).

Lemma inside_within a b z : inside_of a b = true -> within a z -> within b z.
Proof.
  unfold inside_of. intros H [L U]. bools. split.
  - apply above_bleb in L. apply above_bleb. eapply bleb_trans; eassumption.
  - apply below_bleb in U. apply below_bleb. eapply bleb_trans; eassumption.
Qed.

(** ** Ints of a fixed size

    An int is then one of [n] bits, whose arithmetic wraps modulo 2^n ([--int 64], [--int 32], SPEC.md 3.3): the size
    is a parameter, and what is proved holds of every one. A result that is not proven inside the [n] bits has no range,
    nor one bound of one ([wrapping]). *)
Inductive intsize : Type := AnySize | Bits (n : positive).

Definition any_size (s : intsize) : bool := match s with AnySize => true | Bits _ => false end.
(** Half the values of an int: those not below 0. *)
Definition half (n : positive) : Z := 2 ^ (Zpos n - 1).
Definition in_word (s : intsize) (z : Z) : bool := match s with AnySize => true | Bits n => (- half n <=? z) && (z <? half n) end.
Definition word (s : intsize) : range := match s with AnySize => none | Bits n => mkrange (Fin (- half n)) (Fin (half n - 1)) end.

Definition held (s : intsize) (z : Z) : Z := match s with AnySize => z | Bits n => signed (Zpos n) z end.

(** the operations whose result may pass its operands' bounds *)
Definition wraps (o : iop) : bool := match o with OAdd | OSub | OMul | ODiv | OShl => true | _ => false end.

Definition wrapping (size : intsize) (r : range) : range := if any_size size || inside_of r (word size) then r else none.

Definition op_val (size : intsize) (o : iop) (x y : Z) : option Z := option_map (if wraps o then held size else fun z => z) (pyop o x y).
Definition un_val (size : intsize) (u : uop) (x : Z) : option Z := option_map (held size) (pyun u x).
Definition op_range (size : intsize) (o : iop) (a b : range) : range := if wraps o then wrapping size (binop o a b) else binop o a b.
Definition un_range (size : intsize) (u : uop) (a : range) : range := wrapping size (unop u a).

Lemma held_in size z : in_word size z = true -> held size z = z.
Proof.
  destruct size as [| n]; [reflexivity |]. unfold held, in_word, signed, half. intros H. bools.
  assert (E : 2 ^ Zpos n = 2 ^ (Zpos n - 1) + 2 ^ (Zpos n - 1)).
  { replace (2 ^ Zpos n) with (2 ^ (Zpos n - 1 + 1)) by (f_equal; lia). rewrite Z.pow_add_r by lia. lia. }
  rewrite Z.mod_small; lia.
Qed.

Lemma word_in size z : within (word size) z <-> in_word size z = true.
Proof.
  destruct size as [| n]; [split; [reflexivity | intros _; split; exact I] |].
  unfold within, in_word. simpl. rewrite andb_true_iff, Z.leb_le, Z.ltb_lt. lia.
Qed.

Lemma none_within z : within none z. Proof. split; exact I. Qed.

Lemma wrapping_sound size r z : within r z -> within (wrapping size r) (held size z).
Proof.
  intros W. unfold wrapping. destruct (any_size size) eqn:A; [destruct size; [exact W | discriminate] |]. cbn [orb].
  destruct (inside_of r (word size)) eqn:E; [| apply none_within]. rewrite held_in; [exact W |]. apply word_in. eapply inside_within; eassumption.
Qed.

Theorem op_range_sound size o a b x y z : fits a -> within a x -> within b y -> op_val size o x y = Some z -> within (op_range size o a b) z.
Proof.
  intros F Hx Hy. unfold op_val, op_range. destruct (pyop o x y) as [w |] eqn:E; [| discriminate]. simpl. intros [= <-].
  pose proof (binop_sound o a b x y w F Hx Hy E) as W. destruct (wraps o); [apply wrapping_sound, W | exact W].
Qed.

Theorem un_range_sound size u a x z : within a x -> un_val size u x = Some z -> within (un_range size u a) z.
Proof.
  intros Hx. unfold un_val, un_range. destruct (pyun u x) as [w |] eqn:E; [| discriminate]. simpl. intros [= <-].
  apply wrapping_sound. eapply unop_sound; eassumption.
Qed.

Lemma wrapping_fits size r : fits r -> fits (wrapping size r).
Proof. intros F. unfold wrapping. destruct (_ || _); [exact F | apply none_fits]. Qed.
Lemma op_range_fits size o a b : fits a -> fits (op_range size o a b).
Proof. intros F. unfold op_range. destruct (wraps o); [apply wrapping_fits |]; apply binop_fits, F. Qed.
Lemma un_range_fits size u a : fits a -> fits (un_range size u a).
Proof. intros F. apply wrapping_fits, unop_fits, F. Qed.

(** [min(x + 1, 2)] of an [x] at least 0: at most 2, and not at least 1, as [x + 1] of 2^63 - 1 is -2^63. *)
Example wrapped_min :
  op_range (Bits 64) OMin (op_range (Bits 64) OAdd (mkrange (Fin 0) PosInf) (point 1)) (point 2) = mkrange NegInf (Fin 2) /\
  op_range AnySize OMin (op_range AnySize OAdd (mkrange (Fin 0) PosInf) (point 1)) (point 2) = mkrange (Fin 1) (Fin 2) /\
  op_val (Bits 64) OAdd (2 ^ 63 - 1) 1 = Some (- 2 ^ 63) /\
  op_range (Bits 32) OAdd (mkrange (Fin 0) (Fin (2 ^ 31 - 1))) (point 1) = none /\ op_val (Bits 32) OAdd (2 ^ 31 - 1) 1 = Some (- 2 ^ 31).
Proof. repeat split; reflexivity. Qed.
