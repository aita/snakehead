(* SPDX-License-Identifier: MIT *)
(** * Linear inequalities between ints, and the proofs of one from others

    An *atom* is an integer that never changes: what a parameter was at the call, the length a list
    had at some moment. A *term* is a sum of atoms with constant factors plus a constant, and a
    *fact* says that a term is not negative. A certificate is a list of steps: each line is the sum of
    earlier lines times factors above 0, divided by a number that divides each atom's factor, its
    constant rounded down, which is right of integers. The first lines are what the certificate starts
    from; the last must be a constant below 0, which no fact is: so those it starts from cannot all hold.

    A proof ([proof]) names what it starts from by reasons, not by terms: a fact, by its number; an
    atom's bound or one of the inequalities that define it; the negated goal. The checker looks each up
    in what it knows itself ([known]), so a proof cannot bring a fact of its own.

    - [derive_sound], [refute_sound]: the arithmetic, for any integers;
    - [proof_ok_sound]: where what is known holds, so does the goal of a proof that is accepted; one
      without a goal shows that the place is not reached;
    - [edge_sound]: the same for a fact kept where paths meet (a join, a loop's head), which speaks of new atoms:
      it holds of the values they have on the edge;
    - [bits_sound]: [a | b] and [a ^ b] of two numbers of [n] bits are such numbers, the one rule of
      which a proof needs more than facts.

    There is no search here and no limit: how the compiler found a certificate does not matter. That a
    fact holds at the place that uses it, and which term an expression of the program is, is not said here. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
Import ListNotations.
Open Scope Z_scope.

(** ** Terms *)

Record lterm : Type := mklterm { lconst : Z; lparts : list (nat * Z) }.

Fixpoint sum_parts (v : nat -> Z) (cs : list (nat * Z)) : Z :=
  match cs with [] => 0 | (a, c) :: r => c * v a + sum_parts v r end.

(** The value of a term, for the integers [v] of its atoms. *)
Definition value (v : nat -> Z) (t : lterm) : Z := lconst t + sum_parts v (lparts t).

Definition cons_part (a : nat) (c : Z) (r : list (nat * Z)) : list (nat * Z) := if c =? 0 then r else (a, c) :: r.

(** The two lists are in the order of their atoms, so equal ones meet; the sum is right in any order. *)
Fixpoint add_parts (xs : list (nat * Z)) : list (nat * Z) -> list (nat * Z) :=
  match xs with
  | [] => fun ys => ys
  | (a, c) :: xs' =>
    fix go (ys : list (nat * Z)) : list (nat * Z) :=
      match ys with
      | [] => (a, c) :: xs'
      | (b, d) :: ys' =>
        if Nat.eqb a b then cons_part a (c + d) (add_parts xs' ys')
        else if Nat.ltb a b then (a, c) :: add_parts xs' ys
        else (b, d) :: go ys'
      end
  end.

Definition lnum (z : Z) : lterm := mklterm z [].
Definition ladd (x y : lterm) : lterm := mklterm (lconst x + lconst y) (add_parts (lparts x) (lparts y)).
Definition lscale (m : Z) (x : lterm) : lterm :=
  if m =? 0 then lnum 0 else mklterm (m * lconst x) (map (fun p => (fst p, m * snd p)) (lparts x)).
Definition latom (a : nat) : lterm := mklterm 0 [(a, 1)].

(** [-x - 1]: not negative where [x] is. *)
Definition lneg (x : lterm) : lterm := ladd (lnum (-1)) (lscale (-1) x).

Fixpoint parts_eqb (x y : list (nat * Z)) : bool :=
  match x, y with
  | [], [] => true
  | (a, c) :: x', (b, d) :: y' => Nat.eqb a b && (c =? d) && parts_eqb x' y'
  | _, _ => false
  end.
Definition lterm_eqb (x y : lterm) : bool := (lconst x =? lconst y) && parts_eqb (lparts x) (lparts y).

(** [t] with the atoms [sub] gives a term replaced by it, at once. *)
Definition lsubst (sub : nat -> option lterm) (t : lterm) : lterm :=
  fold_right (fun p acc => ladd (match sub (fst p) with Some u => lscale (snd p) u | None => mklterm 0 [p] end) acc) (lnum (lconst t)) (lparts t).

Lemma cons_part_sum v a c r : sum_parts v (cons_part a c r) = c * v a + sum_parts v r.
Proof. unfold cons_part. destruct (Z.eqb_spec c 0) as [-> |]; reflexivity. Qed.

Lemma add_parts_sum v xs : forall ys, sum_parts v (add_parts xs ys) = sum_parts v xs + sum_parts v ys.
Proof.
  induction xs as [| [a c] xs IH]; [reflexivity |].
  induction ys as [| [b d] ys IHy]; [cbn; ring |]. cbn [add_parts].
  destruct (Nat.eqb_spec a b) as [<- |].
  - rewrite cons_part_sum, IH. cbn. ring.
  - destruct (Nat.ltb a b).
    + cbn [sum_parts]. rewrite IH. cbn. ring.
    + cbn [sum_parts]. cbn [add_parts] in IHy. rewrite IHy. cbn. ring.
Qed.

Lemma lnum_value v z : value v (lnum z) = z.
Proof. unfold value. cbn [lconst lparts lnum latom sum_parts]. ring. Qed.

Lemma latom_value v a : value v (latom a) = v a.
Proof. unfold value. cbn [lconst lparts lnum latom sum_parts]. ring. Qed.

Lemma ladd_value v x y : value v (ladd x y) = value v x + value v y.
Proof. unfold value, ladd. cbn. rewrite add_parts_sum. lia. Qed.

Lemma lscale_value v m x : value v (lscale m x) = m * value v x.
Proof.
  unfold lscale. destruct (Z.eqb_spec m 0) as [-> |]; [apply lnum_value |].
  unfold value. cbn. assert (E : sum_parts v (map (fun p => (fst p, m * snd p)) (lparts x)) = m * sum_parts v (lparts x)); [| rewrite E; ring].
  induction (lparts x) as [| [a c] r IH]; cbn; [| rewrite IH]; ring.
Qed.

Lemma lneg_value v x : value v (lneg x) = - value v x - 1.
Proof. unfold lneg. rewrite ladd_value, lscale_value, lnum_value. lia. Qed.

Lemma parts_eqb_eq x : forall y, parts_eqb x y = true -> x = y.
Proof.
  induction x as [| [a c] x IH]; intros [| [b d] y]; cbn; try discriminate; [reflexivity |].
  intros H. apply andb_true_iff in H as [H E]. apply andb_true_iff in H as [A C].
  apply Nat.eqb_eq in A as ->. apply Z.eqb_eq in C as ->. f_equal. auto.
Qed.

Lemma lterm_eqb_eq x y : lterm_eqb x y = true -> x = y.
Proof.
  destruct x, y. unfold lterm_eqb. cbn. intros H. apply andb_true_iff in H as [A B].
  apply Z.eqb_eq in A as ->. apply parts_eqb_eq in B as ->. reflexivity.
Qed.

(** The integers of the atoms once those [sub] names have the values of its terms. *)
Definition after (sub : nat -> option lterm) (v : nat -> Z) : nat -> Z :=
  fun a => match sub a with Some u => value v u | None => v a end.

Lemma lsubst_value sub v t : value v (lsubst sub t) = value (after sub v) t.
Proof.
  unfold lsubst. destruct t as [k cs]. cbn [lconst lparts]. induction cs as [| [a c] cs IH]; cbn [fold_right fst snd].
  - rewrite lnum_value. unfold value. cbn [lconst lparts sum_parts]. ring.
  - rewrite ladd_value, IH.
    assert (E : value v (match sub a with Some u => lscale c u | None => mklterm 0 [(a, c)] end) = c * after sub v a).
    { unfold after. destruct (sub a); [apply lscale_value | unfold value; cbn [lconst lparts sum_parts]; ring]. }
    rewrite E. unfold value. cbn [lconst lparts sum_parts]. ring.
Qed.

(** ** Certificates *)

(** A sum of earlier lines times factors above 0, divided. *)
Record step : Type := mkstep { from : list (nat * Z); by_ : Z }.

Fixpoint sum_lines (lines : list lterm) (ps : list (nat * Z)) : option lterm :=
  match ps with
  | [] => Some (lnum 0)
  | (i, m) :: r =>
    match nth_error lines i, sum_lines lines r with
    | Some l, Some t => if 0 <? m then Some (ladd (lscale m l) t) else None
    | _, _ => None
    end
  end.

Definition divided (d : Z) (t : lterm) : option lterm :=
  if d =? 1 then Some t
  else if (0 <? d) && forallb (fun p => snd p mod d =? 0) (lparts t)
  then Some (mklterm (lconst t / d) (map (fun p => (fst p, snd p / d)) (lparts t)))
  else None.

(** The last line; [None] where a step breaks a rule, or there is none. *)
Fixpoint derive (lines : list lterm) (ss : list step) : option lterm :=
  match ss with
  | [] => None
  | s :: r =>
    match sum_lines lines (from s) with
    | Some t =>
      match divided (by_ s) t with
      | Some l => match r with [] => Some l | _ :: _ => derive (lines ++ [l]) r end
      | None => None
      end
    | None => None
    end
  end.

(** The lines [hyps] cannot all hold. *)
Definition refute (hyps : list lterm) (ss : list step) : bool :=
  match derive hyps ss with
  | Some t => match lparts t with [] => lconst t <? 0 | _ :: _ => false end
  | None => false
  end.

Definition true_of (v : nat -> Z) (t : lterm) : Prop := 0 <= value v t.

Lemma sum_lines_sound v lines : Forall (true_of v) lines -> forall ps t, sum_lines lines ps = Some t -> true_of v t.
Proof.
  intros L. induction ps as [| [i m] ps IH]; cbn; intros t E.
  - injection E as <-. unfold true_of. rewrite lnum_value. lia.
  - destruct (nth_error lines i) as [l |] eqn:Ei; [| discriminate].
    destruct (sum_lines lines ps) as [u |]; [| discriminate].
    destruct (Z.ltb_spec 0 m); [| discriminate]. injection E as <-.
    pose proof (IH u eq_refl) as Hu. pose proof (proj1 (Forall_forall _ _) L l (nth_error_In _ _ Ei)) as Hl.
    unfold true_of in *. rewrite ladd_value, lscale_value. nia.
Qed.

Lemma divided_sound v d t u : divided d t = Some u -> true_of v t -> true_of v u.
Proof.
  unfold divided. destruct (d =? 1); [intros [= <-]; auto |].
  destruct (Z.ltb_spec 0 d) as [D |]; cbn [andb]; [| discriminate].
  destruct (forallb _ _) eqn:F; [| discriminate]. intros [= <-]. unfold true_of, value. cbn [lconst lparts].
  assert (E : sum_parts v (lparts t) = d * sum_parts v (map (fun p => (fst p, snd p / d)) (lparts t))).
  { induction (lparts t) as [| [a c] r IH]; cbn in *; [lia |]. apply andb_true_iff in F as [M F]. apply Z.eqb_eq in M.
    rewrite (IH F). pose proof (Z.div_mod c d ltac:(lia)). nia. }
  rewrite E. intros H. pose proof (Z.div_mod (lconst t) d ltac:(lia)). pose proof (Z.mod_pos_bound (lconst t) d D). nia.
Qed.

Theorem derive_sound v ss : forall lines t, derive lines ss = Some t -> Forall (true_of v) lines -> true_of v t.
Proof.
  induction ss as [| s ss IH]; cbn; intros lines t E L; [discriminate |].
  destruct (sum_lines lines (from s)) as [u |] eqn:Es; [| discriminate].
  destruct (divided (by_ s) u) as [l |] eqn:Ed; [| discriminate].
  assert (true_of v l) by (eapply divided_sound, sum_lines_sound; eassumption).
  destruct ss; [injection E as <-; assumption |].
  apply (IH _ _ E). apply Forall_app. auto.
Qed.

Theorem refute_sound v hyps ss : refute hyps ss = true -> ~ Forall (true_of v) hyps.
Proof.
  unfold refute. intros E L. destruct (derive hyps ss) as [t |] eqn:D; [| discriminate].
  pose proof (derive_sound v ss hyps t D L) as T. unfold true_of, value in T.
  destruct (lparts t); [| discriminate]. apply Z.ltb_lt in E. cbn in T. lia.
Qed.

(** ** Proofs *)

(** Why a line a proof starts from holds. *)
Inductive why : Type := WFact (n : nat) | WLow (a : nat) | WHigh (a : nat) | WDef (a i : nat) | WGoal.

(** Without a goal: what is known cannot all hold. *)
Record proof : Type := mkproof { goal : option lterm; starts : list why; steps : list step }.

(** What the checker knows at a place: the facts that hold there, by their numbers, and of an atom its
    bounds and the inequalities that define it. *)
Record known : Type := mkknown { fact : nat -> option lterm; low : nat -> option Z; high : nat -> option Z; def : nat -> list lterm }.

Definition start_line (kn : known) (g : option lterm) (w : why) : option lterm :=
  match w with
  | WFact n => fact kn n
  | WLow a => option_map (fun l => ladd (lnum (- l)) (latom a)) (low kn a)
  | WHigh a => option_map (fun h => ladd (lnum h) (lscale (-1) (latom a))) (high kn a)
  | WDef a i => nth_error (def kn a) i
  | WGoal => option_map lneg g
  end.

Fixpoint start_lines (kn : known) (g : option lterm) (ws : list why) : option (list lterm) :=
  match ws with
  | [] => Some []
  | w :: r => match start_line kn g w, start_lines kn g r with Some l, Some ls => Some (l :: ls) | _, _ => None end
  end.

Definition proof_ok (kn : known) (p : proof) : bool :=
  match start_lines kn (goal p) (starts p) with Some ls => refute ls (steps p) | None => false end.

Record holds (v : nat -> Z) (kn : known) : Prop := mkholds {
  fact_holds : forall n t, fact kn n = Some t -> true_of v t;
  low_holds : forall a l, low kn a = Some l -> l <= v a;
  high_holds : forall a h, high kn a = Some h -> v a <= h;
  def_holds : forall a t, In t (def kn a) -> true_of v t }.

(** What a proof says: its goal, or that the place is not reached. *)
Definition says (v : nat -> Z) (g : option lterm) : Prop := match g with Some t => true_of v t | None => False end.

Lemma start_lines_true v kn g : holds v kn -> ~ says v g -> forall ws ls, start_lines kn g ws = Some ls -> Forall (true_of v) ls.
Proof.
  intros [F L H D] N. induction ws as [| w ws IH]; cbn; intros ls E; [injection E as <-; constructor |].
  destruct (start_line kn g w) as [l |] eqn:Ew; [| discriminate].
  destruct (start_lines kn g ws) as [r |]; [| discriminate]. injection E as <-. constructor; [| auto].
  destruct w; cbn [start_line option_map] in Ew.
  - eauto.
  - destruct (low kn a) as [z |] eqn:Ea; [| discriminate]. cbn [option_map] in Ew. injection Ew as <-. specialize (L _ _ Ea).
    unfold true_of. rewrite ladd_value, lnum_value, latom_value. lia.
  - destruct (high kn a) as [z |] eqn:Ea; [| discriminate]. cbn [option_map] in Ew. injection Ew as <-. specialize (H _ _ Ea).
    unfold true_of. rewrite ladd_value, lnum_value, lscale_value, latom_value. lia.
  - eauto using nth_error_In.
  - destruct g as [t |]; [| discriminate]. cbn [option_map] in Ew. injection Ew as <-. cbn in N. unfold true_of in *. rewrite lneg_value. lia.
Qed.

Theorem proof_ok_sound v kn p : proof_ok kn p = true -> holds v kn -> says v (goal p).
Proof.
  unfold proof_ok. intros E K. destruct (start_lines kn (goal p) (starts p)) as [ls |] eqn:Es; [| discriminate].
  assert (N : ~ ~ says v (goal p)) by (intros N; exact (refute_sound v _ _ E (start_lines_true v kn _ K N _ _ Es))).
  destruct (goal p) as [t |]; cbn in *; [unfold true_of in *; lia | tauto].
Qed.

(** ** Where paths meet *)

(** A fact [t] kept there speaks of new atoms; on an edge, where [sub] gives their values, its proof is of
    [t] with them replaced, or of that the edge is not reached. *)
Definition edge_ok (kn : known) (sub : nat -> option lterm) (t : lterm) (p : proof) : bool :=
  proof_ok kn p && match goal p with Some g => lterm_eqb g (lsubst sub t) | None => true end.

Theorem edge_sound v kn sub t p : edge_ok kn sub t p = true -> holds v kn -> true_of (after sub v) t.
Proof.
  unfold edge_ok. intros E K. apply andb_true_iff in E as [E G]. pose proof (proof_ok_sound v kn p E K) as S.
  destruct (goal p) as [g |]; [| destruct S]. apply lterm_eqb_eq in G as ->.
  cbn in S. unfold true_of in *. rewrite lsubst_value in S. exact S.
Qed.

(** ** Numbers of [n] bits *)

(** [a >= 0], [a <= 2^n - 1], and the same of [b]: what the proofs of the rule are of. *)
Definition bits_goals (n : nat) (a b : lterm) : list lterm :=
  let top := lnum (2 ^ Z.of_nat n - 1) in [a; ladd top (lscale (-1) a); b; ladd top (lscale (-1) b)].

(** The fact it gives of the result. *)
Definition bits_fact (n : nat) (r : lterm) : lterm := ladd (lnum (2 ^ Z.of_nat n - 1)) (lscale (-1) r).

Fixpoint proofs_ok (kn : known) (ts : list lterm) (ps : list proof) : bool :=
  match ts, ps with
  | [], [] => true
  | t :: ts', p :: ps' => proof_ok kn p && match goal p with Some g => lterm_eqb g t | None => true end && proofs_ok kn ts' ps'
  | _, _ => false
  end.

Lemma proofs_ok_sound v kn : holds v kn -> forall ts ps, proofs_ok kn ts ps = true -> Forall (true_of v) ts.
Proof.
  intros K. induction ts as [| t ts IH]; intros [| p ps]; cbn; try discriminate; [constructor |].
  intros E. apply andb_true_iff in E as [E R]. apply andb_true_iff in E as [E G]. constructor; [| eauto].
  pose proof (proof_ok_sound v kn p E K) as S. destruct (goal p); [| destruct S]. apply lterm_eqb_eq in G as ->. exact S.
Qed.

Lemma small_bits n x : 0 <= n -> 0 <= x -> (x < 2 ^ n <-> forall i, n <= i -> Z.testbit x i = false).
Proof.
  intros N X. split.
  - intros L i I. destruct (Z.eq_dec x 0) as [-> |]; [apply Z.bits_0 |].
    apply Z.bits_above_log2; [lia |]. apply Z.log2_lt_pow2 in L; lia.
  - intros B. destruct (Z.eq_dec x 0) as [-> |]; [apply Z.pow_pos_nonneg; lia |].
    apply Z.log2_lt_pow2; [lia |]. destruct (Z.lt_ge_cases (Z.log2 x) n) as [| G]; [assumption |].
    pose proof (B _ G) as T. rewrite Z.bit_log2 in T by lia. discriminate T.
Qed.

Theorem bits_sound v kn n a b r ps : proofs_ok kn (bits_goals n a b) ps = true -> holds v kn ->
  value v r = Z.lor (value v a) (value v b) \/ value v r = Z.lxor (value v a) (value v b) -> true_of v (bits_fact n r).
Proof.
  intros E K R. pose proof (proofs_ok_sound v kn K _ _ E) as F. unfold bits_goals in F.
  inversion F as [| ? ? A F1]; subst. inversion F1 as [| ? ? A' F2]; subst. inversion F2 as [| ? ? B F3]; subst.
  inversion F3 as [| ? ? B' _]; subst. unfold true_of, bits_fact in *. rewrite ladd_value, lscale_value, lnum_value in A', B'. rewrite ladd_value, lscale_value, lnum_value.
  set (x := value v a) in *. set (y := value v b) in *. set (m := Z.of_nat n) in *. assert (0 <= m) by lia.
  assert (Hx : forall i, m <= i -> Z.testbit x i = false) by (apply small_bits; lia).
  assert (Hy : forall i, m <= i -> Z.testbit y i = false) by (apply small_bits; lia).
  assert (value v r < 2 ^ m); [| lia]. destruct R as [-> | ->].
  - apply small_bits; [assumption | apply Z.lor_nonneg; lia |]. intros i I. rewrite Z.lor_spec, Hx, Hy by assumption. reflexivity.
  - apply small_bits; [assumption | apply Z.lxor_nonneg; lia |]. intros i I. rewrite Z.lxor_spec, Hx, Hy by assumption. reflexivity.
Qed.

(** ** Examples *)

(** A binary search: from [hi <= len], [2 * mid <= lo + hi] and [lo < hi], [mid < len]. The atoms are [lo], [hi], [len], [mid]. *)
Definition search : known :=
  mkknown (fun n => nth_error [mklterm 0 [(1%nat, -1); (2%nat, 1)]; mklterm (-1) [(0%nat, -1); (1%nat, 1)]] n) (fun _ => None) (fun _ => None)
    (fun a => if Nat.eqb a 3 then [mklterm 0 [(0%nat, 1); (1%nat, 1); (3%nat, -2)]] else []).
Definition inside (starts : list why) : proof :=
  mkproof (Some (mklterm (-1) [(2%nat, 1); (3%nat, -1)])) starts
    [mkstep [(3%nat, 2); (1%nat, 1)] 1; mkstep [(4%nat, 1); (2%nat, 1)] 2; mkstep [(0%nat, 1); (5%nat, 1)] 1].

Example mid_inside : proof_ok search (inside [WFact 0; WDef 3 0; WFact 1; WGoal]) = true.
Proof. reflexivity. Qed.
(** Without [lo < hi] it is not so. *)
Example mid_outside : proof_ok search (inside [WFact 0; WDef 3 0; WFact 0; WGoal]) = false.
Proof. reflexivity. Qed.
(** A fact nobody has found. *)
Example no_fact : proof_ok search (inside [WFact 0; WDef 3 0; WFact 7; WGoal]) = false.
Proof. reflexivity. Qed.
(** Dividing rounds down, so [2x >= 1] is [x >= 1]; a factor that is not above 0 is refused. *)
Example rounds : derive [mklterm (-1) [(0%nat, 2)]] [mkstep [(0%nat, 1)] 2] = Some (mklterm (-1) [(0%nat, 1)]).
Proof. reflexivity. Qed.
Example no_minus : derive [mklterm 1 []] [mkstep [(0%nat, -1)] 1] = None.
Proof. reflexivity. Qed.
