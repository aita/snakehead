(* SPDX-License-Identifier: MIT *)
(** * The low 64 bits of an int

    [E & m] with a constant [m] from 0 to 2^64 - 1, [E % 2^k], and the conversion of [E] to an
    integer of a fixed width read only the low 64 bits of [E]. The compiler computes them in C++'s
    [std::uint64_t], which wraps, whatever the size of the operands: no big integer is made for a
    step on the way (docs/design/integers.md, "Low bits": [low_mask], [low_step] and [llow] of the
    lowering). An error there would give a wrong value and no other sign, so the rule is proved
    here as the code states it:

    - [low_ok]: which C++ expression may stand for which int expression. It leaves open what the
      compiler decides by its ranges and by folding: any part may be computed whole, and its low
      bits read. [llow] is the lowering's function, with that decision as its parameter;
    - [low_ok_sound]: that expression has a value, no shift in it is by 64 or more (which C++ leaves
      undefined), and the value is the int's, modulo 2^64;
    - [mask_sound], [mod_sound]: what the program gets for [E & m] and [E % b] is Python's value, for
      the test the compiler makes of [b] ([b > 0] and [b & (b - 1)] = 0) and the C++ type it gives
      the result; [wrap_sound]: the same for a conversion to a fixed width;
    - [low_bits_sound]: the loop that reads the low bits of a big integer from its digits of 30 bits;
    - [shift_masked_sound]: [(x << n) & m] of a count known only when the program runs.

    Taken as given: that a part computed whole has Python's value; that C++'s unsigned arithmetic is
    arithmetic modulo 2^64, and its conversions between integer types keep the value modulo 2^N
    (C++20); that a machine integer becomes an int of its value. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(** ** Python's side *)

Inductive op : Type := Add | Sub | Mul | And | Or | Xor.

(** The operations [low_step] names. [~x] is [Bin Xor x (Const (-1))], as in the HIR. *)
Inductive iexp : Type :=
| Leaf (n : nat)  (** any other int expression *)
| Const (z : Z)
| Bin (o : op) (a b : iexp)
| Shl (a : iexp) (k : Z)  (** a constant count, not negative *)
| Neg (a : iexp).

Definition apply (o : op) (x y : Z) : Z :=
  match o with
  | Add => x + y | Sub => x - y | Mul => x * y
  | And => Z.land x y | Or => Z.lor x y | Xor => Z.lxor x y
  end.

Fixpoint eval (env : nat -> Z) (e : iexp) : Z :=
  match e with
  | Leaf n => env n
  | Const z => z
  | Bin o a b => apply o (eval env a) (eval env b)
  | Shl a k => Z.shiftl (eval env a) k
  | Neg a => - eval env a
  end.

(** ** C++'s side: a value of [std::uint64_t] is its integer, from 0 to 2^64 - 1 *)

Definition u64 (z : Z) : Z := z mod 2 ^ 64.

Inductive cexp : Type :=
| CWhole (e : iexp)  (** [e] computed whole, as an int or a [std::int64_t]: [.low_bits()] or a cast *)
| CLit (z : Z)
| CBin (o : op) (a b : cexp)
| CShl (a : cexp) (k : Z)
| CNeg (a : cexp)  (** [0ULL - a] *)
| CZero (a : cexp).  (** [a * 0ULL] *)

(** [None]: C++ leaves the behaviour undefined, or the literal is none of the type. *)
Fixpoint ceval (env : nat -> Z) (c : cexp) : option Z :=
  match c with
  | CWhole e => Some (u64 (eval env e))
  | CLit z => if (0 <=? z) && (z <? 2 ^ 64) then Some z else None
  | CBin o a b =>
    match ceval env a, ceval env b with
    | Some x, Some y => Some (u64 (apply o x y))
    | _, _ => None
    end
  | CShl a k =>
    match ceval env a with
    | Some x => if (0 <=? k) && (k <? 64) then Some (u64 (Z.shiftl x k)) else None
    | None => None
    end
  | CNeg a => match ceval env a with Some x => Some (u64 (0 - x)) | None => None end
  | CZero a => match ceval env a with Some x => Some (u64 (x * 0)) | None => None end
  end.

(** ** The rule *)

(** The value of a constant expression ([const_big]). *)
Fixpoint fold (e : iexp) : option Z :=
  match e with
  | Leaf _ => None
  | Const z => Some z
  | Bin o a b => match fold a, fold b with Some x, Some y => Some (apply o x y) | _, _ => None end
  | Shl a k => match fold a with Some x => Some (Z.shiftl x k) | None => None end
  | Neg a => match fold a with Some x => Some (- x) | None => None end
  end.

Definition op_eqb (a b : op) : bool :=
  match a, b with
  | Add, Add | Sub, Sub | Mul, Mul | And, And | Or, Or | Xor, Xor => true
  | _, _ => false
  end.

Fixpoint iexp_eqb (a b : iexp) : bool :=
  match a, b with
  | Leaf n, Leaf m => Nat.eqb n m
  | Const x, Const y => x =? y
  | Bin o a b, Bin o' a' b' => op_eqb o o' && iexp_eqb a a' && iexp_eqb b b'
  | Shl a k, Shl a' k' => iexp_eqb a a' && (k =? k')
  | Neg a, Neg a' => iexp_eqb a a'
  | _, _ => false
  end.

(** Whether [c] may stand for the low 64 bits of [e]. *)
Fixpoint low_ok (e : iexp) (c : cexp) {struct c} : bool :=
  match c with
  | CWhole e' => iexp_eqb e e'
  | CLit z => match fold e with Some v => z =? u64 v | None => false end
  | CBin o a b => match e with Bin o' x y => op_eqb o' o && low_ok x a && low_ok y b | _ => false end
  | CShl a k => match e with Shl x k' => (k' =? k) && (0 <=? k) && (k <? 64) && low_ok x a | _ => false end
  | CNeg a => match e with Neg x => low_ok x a | _ => false end
  | CZero a => match e with Shl x k => (64 <=? k) && low_ok x a | _ => false end
  end.

(** The lowering's function. [whole]: what the ranges prove to be a 64-bit value already; [folds]:
    whether a constant is folded (not past a size). *)
Section Lower.
Variables whole folds : iexp -> bool.

Fixpoint llow (e : iexp) : cexp :=
  match (if folds e then fold e else None) with
  | Some z => CLit (u64 z)
  | None =>
    if whole e then CWhole e else
    match e with
    | Leaf _ | Const _ => CWhole e
    | Bin o a b => CBin o (llow a) (llow b)
    | Shl a k => if k <? 0 then CWhole e else if 64 <=? k then CZero (llow a) else CShl (llow a) k
    | Neg a => CNeg (llow a)
    end
  end.

End Lower.

(** ** Residues *)

Lemma pow64 : 2 ^ 64 <> 0. Proof. discriminate. Qed.

Lemma u64_range z : 0 <= u64 z < 2 ^ 64.
Proof. apply Z.mod_pos_bound. reflexivity. Qed.

Lemma u64_u64 z : u64 (u64 z) = u64 z.
Proof. apply Z.mod_mod. exact pow64. Qed.

Lemma u64_small z : 0 <= z < 2 ^ 64 -> u64 z = z.
Proof. apply Z.mod_small. Qed.

Lemma u64_bits z i : 0 <= i -> Z.testbit (u64 z) i = Z.testbit z i && (i <? 64).
Proof.
  intros Hi. unfold u64. destruct (Z.ltb_spec i 64) as [H | H].
  - rewrite Z.mod_pow2_bits_low, andb_true_r by lia. reflexivity.
  - rewrite Z.mod_pow2_bits_high, andb_false_r by lia. reflexivity.
Qed.

Lemma apply_low o x y : u64 (apply o (u64 x) (u64 y)) = u64 (apply o x y).
Proof.
  destruct o; simpl.
  - symmetry. apply Z.add_mod. exact pow64.
  - unfold u64. symmetry. apply Zminus_mod.
  - symmetry. apply Z.mul_mod. exact pow64.
  - apply Z.bits_inj'. intros i Hi. rewrite !u64_bits, !Z.land_spec, !u64_bits by exact Hi.
    destruct (Z.testbit x i), (Z.testbit y i), (i <? 64); reflexivity.
  - apply Z.bits_inj'. intros i Hi. rewrite !u64_bits, !Z.lor_spec, !u64_bits by exact Hi.
    destruct (Z.testbit x i), (Z.testbit y i), (i <? 64); reflexivity.
  - apply Z.bits_inj'. intros i Hi. rewrite !u64_bits, !Z.lxor_spec, !u64_bits by exact Hi.
    destruct (Z.testbit x i), (Z.testbit y i), (i <? 64); reflexivity.
Qed.

Lemma shl_low x k : 0 <= k -> u64 (Z.shiftl (u64 x) k) = u64 (Z.shiftl x k).
Proof.
  intros Hk. rewrite !Z.shiftl_mul_pow2 by exact Hk. unfold u64. rewrite Zmult_mod_idemp_l. reflexivity.
Qed.

Lemma shl_out x k : 64 <= k -> u64 (Z.shiftl x k) = 0.
Proof.
  intros Hk. rewrite Z.shiftl_mul_pow2 by lia. unfold u64.
  replace k with ((k - 64) + 64) by lia. rewrite Z.pow_add_r, Z.mul_assoc by lia.
  apply Z.mod_mul. exact pow64.
Qed.

Lemma neg_low x : u64 (0 - u64 x) = u64 (- x).
Proof. unfold u64. rewrite Zminus_mod_idemp_r. f_equal. Qed.

(** ** The rule is right *)

Lemma op_eqb_eq a b : op_eqb a b = true -> a = b.
Proof. destruct a, b; simpl; congruence. Qed.

Lemma iexp_eqb_eq a : forall b, iexp_eqb a b = true -> a = b.
Proof.
  induction a; destruct b; simpl; intros H; try discriminate.
  - apply Nat.eqb_eq in H. congruence.
  - apply Z.eqb_eq in H. congruence.
  - apply andb_true_iff in H as [H H2]. apply andb_true_iff in H as [H0 H1].
    apply op_eqb_eq in H0. f_equal; auto.
  - apply andb_true_iff in H as [H1 H2]. apply Z.eqb_eq in H2. f_equal; auto.
  - f_equal; auto.
Qed.

Lemma fold_eval env e : forall z, fold e = Some z -> eval env e = z.
Proof.
  induction e; simpl; intros v H; try congruence.
  - destruct (fold e1); [| discriminate]. destruct (fold e2); [| discriminate].
    injection H as <-. rewrite (IHe1 _ eq_refl), (IHe2 _ eq_refl). reflexivity.
  - destruct (fold e); [| discriminate]. injection H as <-. rewrite (IHe _ eq_refl). reflexivity.
  - destruct (fold e); [| discriminate]. injection H as <-. rewrite (IHe _ eq_refl). reflexivity.
Qed.

Theorem low_ok_sound env c : forall e, low_ok e c = true -> ceval env c = Some (u64 (eval env e)).
Proof.
  induction c as [e' | z | o a IHa b IHb | a IHa k | a IHa | a IHa]; intros e H; simpl in H.
  - apply iexp_eqb_eq in H. subst e'. reflexivity.
  - destruct (fold e) as [v |] eqn:E; [| discriminate]. apply Z.eqb_eq in H. subst z.
    rewrite (fold_eval env _ _ E). cbn [ceval]. destruct (u64_range v) as [L U].
    apply Z.leb_le in L. apply Z.ltb_lt in U. rewrite L, U. reflexivity.
  - destruct e as [| | o' x y | |]; try discriminate.
    apply andb_true_iff in H as [H Hb]. apply andb_true_iff in H as [Ho Ha]. apply op_eqb_eq in Ho. subst o'.
    cbn [ceval eval]. rewrite (IHa _ Ha), (IHb _ Hb), apply_low. reflexivity.
  - destruct e as [| | | x k' |]; try discriminate.
    apply andb_true_iff in H as [H Ha]. apply andb_true_iff in H as [H Hu]. apply andb_true_iff in H as [Hk Hl].
    apply Z.eqb_eq in Hk. subst k'. cbn [ceval eval]. rewrite (IHa _ Ha), Hl, Hu.
    cbn [andb]. rewrite shl_low by (apply Z.leb_le; exact Hl). reflexivity.
  - destruct e as [| | | | x]; try discriminate.
    cbn [ceval eval]. rewrite (IHa _ H), neg_low. reflexivity.
  - destruct e as [| | | x k |]; try discriminate.
    apply andb_true_iff in H as [Hk Ha]. apply Z.leb_le in Hk.
    cbn [ceval eval]. rewrite (IHa _ Ha), shl_out, Z.mul_0_r by exact Hk. reflexivity.
Qed.

Lemma op_eqb_refl o : op_eqb o o = true. Proof. destruct o; reflexivity. Qed.

Lemma iexp_eqb_refl e : iexp_eqb e e = true.
Proof.
  induction e; simpl; rewrite ?Nat.eqb_refl, ?Z.eqb_refl, ?op_eqb_refl, ?IHe, ?IHe1, ?IHe2; reflexivity.
Qed.

(** What the lowering writes is allowed, whatever it decides to compute whole or to fold. *)
Theorem llow_ok whole folds e : low_ok e (llow whole folds e) = true.
Proof.
  assert (F : forall e c, low_ok e c = true ->
            low_ok e (match (if folds e then fold e else None) with Some z => CLit (u64 z) | None => c end) = true).
  { intros e' c H. destruct (folds e'); [| exact H]. destruct (fold e') as [z |] eqn:E; [| exact H].
    simpl. rewrite E. apply Z.eqb_refl. }
  induction e as [n | z | o a IHa b IHb | a IHa k | a IHa]; cbn [llow]; apply F;
    destruct (whole _); try apply iexp_eqb_refl.
  - simpl. rewrite op_eqb_refl, IHa, IHb. reflexivity.
  - destruct (Z.ltb_spec k 0); [apply iexp_eqb_refl |]. destruct (Z.leb_spec 64 k); simpl.
    + rewrite IHa, andb_true_r. apply Z.leb_le. assumption.
    + rewrite Z.eqb_refl, IHa, andb_true_r. apply andb_true_iff. split; [apply Z.leb_le | apply Z.ltb_lt]; assumption.
  - simpl. exact IHa.
Qed.

(** ** What is made of the low bits *)

(** A cast to a signed type of [w] bits, from a value of any integer type. *)
Definition signed (w z : Z) : Z := (z + 2 ^ (w - 1)) mod 2 ^ w - 2 ^ (w - 1).
Definition unsigned (w z : Z) : Z := z mod 2 ^ w.

(** The value of [E & m]: [& m] is left out where [m] is all of the 64 bits; then a
    [std::int64_t] where [m] fits one, an int made of the [std::uint64_t] where not. *)
Definition masked (m u : Z) : Z :=
  let v := if m =? 2 ^ 64 - 1 then u else u64 (Z.land u m) in
  if m <? 2 ^ 63 then signed 64 v else v.

Lemma signed_small z : 0 <= z < 2 ^ 63 -> signed 64 z = z.
Proof.
  intros H. unfold signed. change (2 ^ (64 - 1)) with (2 ^ 63). rewrite Z.mod_small; [lia |].
  change (2 ^ 64) with (2 ^ 63 + 2 ^ 63). lia.
Qed.

Lemma land_low x m : 0 <= m < 2 ^ 64 -> Z.land (u64 x) m = Z.land x m.
Proof.
  intros Hm. rewrite <- (u64_small m Hm). apply Z.bits_inj'. intros i Hi.
  rewrite !Z.land_spec, !u64_bits by exact Hi. destruct (Z.testbit x i), (Z.testbit m i), (i <? 64); reflexivity.
Qed.

Lemma land_range x m : 0 <= m -> 0 <= Z.land x m <= m.
Proof.
  intros Hm. split; [apply Z.land_nonneg; right; exact Hm |].
  rewrite Z.land_comm. pose proof (Z.ldiff_nonneg m x) as [_ H]. specialize (H (or_introl Hm)).
  assert (E : m = Z.land m x + Z.ldiff m x).
  { rewrite Z.add_nocarry_lxor.
    - apply Z.bits_inj'. intros i Hi. rewrite Z.lxor_spec, Z.land_spec, Z.ldiff_spec.
      destruct (Z.testbit m i), (Z.testbit x i); reflexivity.
    - apply Z.bits_inj'. intros i Hi. rewrite !Z.land_spec, Z.ldiff_spec, Z.bits_0.
      destruct (Z.testbit m i), (Z.testbit x i); reflexivity. }
  lia.
Qed.

Lemma masked_land x m : 0 <= m < 2 ^ 64 -> masked m (u64 x) = Z.land x m.
Proof.
  intros Hm. pose proof (land_range x m (proj1 Hm)) as R.
  assert (V : (if m =? 2 ^ 64 - 1 then u64 x else u64 (Z.land (u64 x) m)) = Z.land x m).
  { destruct (Z.eqb_spec m (2 ^ 64 - 1)) as [-> |].
    - rewrite <- (land_low x) by exact Hm. change (2 ^ 64 - 1) with (Z.ones 64).
      rewrite Z.land_ones by discriminate. symmetry. apply u64_u64.
    - rewrite land_low by exact Hm. apply u64_small. lia. }
  unfold masked. rewrite V. destruct (Z.ltb_spec m (2 ^ 63)); [| reflexivity].
  apply signed_small. lia.
Qed.

(** [E & m] *)
Theorem mask_sound env e c m : low_ok e c = true -> 0 <= m < 2 ^ 64 ->
  exists u, ceval env c = Some u /\ masked m u = Z.land (eval env e) m /\ 0 <= masked m u <= m.
Proof.
  intros H Hm. exists (u64 (eval env e)). split; [exact (low_ok_sound env c e H) |].
  rewrite masked_land by exact Hm. split; [reflexivity | apply land_range, Hm].
Qed.

(** The compiler's test of a divisor: a power of 2. *)
Lemma pow2_test b : 0 < b -> Z.land b (b - 1) = 0 -> b = 2 ^ Z.log2 b.
Proof.
  intros Hb H. destruct (Z.log2_spec b Hb) as [L U]. pose proof (Z.log2_nonneg b) as N.
  destruct (Z.eq_dec b (2 ^ Z.log2 b)) as [E | E]; [exact E | exfalso].
  assert (E' : Z.log2 (b - 1) = Z.log2 b) by (apply Z.log2_unique; lia).
  assert (P : 0 < b - 1) by (pose proof (Z.pow_pos_nonneg 2 (Z.log2 b) eq_refl N); lia).
  pose proof (f_equal (fun z => Z.testbit z (Z.log2 b)) H) as B. cbv beta in B.
  rewrite Z.land_spec, Z.bits_0, Z.bit_log2 in B by exact Hb.
  rewrite <- E' in B at 1. rewrite Z.bit_log2 in B by exact P. discriminate.
Qed.

(** [E % b], of a negative [E] too: Python's [%] has the sign of the divisor, as [Z.modulo]. *)
Theorem mod_sound env e c b : low_ok e c = true -> 0 < b <= 2 ^ 64 -> Z.land b (b - 1) = 0 ->
  exists u, ceval env c = Some u /\ masked (b - 1) u = eval env e mod b.
Proof.
  intros H Hb Ht. destruct (mask_sound env e c (b - 1) H ltac:(lia)) as (u & Hu & Hv & _).
  exists u. split; [exact Hu |]. rewrite Hv. pose proof (pow2_test b (proj1 Hb) Ht) as E.
  rewrite E at 1 2. rewrite <- Z.land_ones by apply Z.log2_nonneg.
  rewrite Z.ones_equiv. reflexivity.
Qed.

(** A conversion to a width [w] of at most 64 bits: the [std::uint64_t] cast to [std::int64_t], then
    to the type, a signed one by way of the unsigned one. *)
Lemma unsigned_low w z : 0 <= w <= 64 -> unsigned w (u64 z) = unsigned w z.
Proof.
  intros Hw. unfold unsigned, u64. apply Z.mod_mod_divide. exists (2 ^ (64 - w)).
  rewrite <- Z.pow_add_r by lia. f_equal. lia.
Qed.

Lemma signed_unsigned w z : 1 <= w -> unsigned w (signed w z) = unsigned w z.
Proof.
  intros Hw. unfold signed, unsigned. rewrite Zminus_mod_idemp_l. f_equal. lia.
Qed.

Lemma unsigned_signed w z : 1 <= w -> signed w (unsigned w z) = signed w z.
Proof. intros Hw. unfold signed, unsigned. rewrite Zplus_mod_idemp_l. reflexivity. Qed.

Lemma signed64_low w z : 1 <= w <= 64 -> unsigned w (signed 64 (u64 z)) = unsigned w z.
Proof.
  intros Hw. rewrite <- unsigned_low by lia. change (u64 (signed 64 (u64 z))) with (unsigned 64 (signed 64 (u64 z))).
  rewrite signed_unsigned by lia. change (unsigned 64 (u64 z)) with (u64 (u64 z)). rewrite u64_u64.
  apply unsigned_low. lia.
Qed.

Theorem wrap_sound env e c w : low_ok e c = true -> 1 <= w <= 64 ->
  exists u, ceval env c = Some u /\
    unsigned w (signed 64 u) = unsigned w (eval env e) /\  (** [u8] ... [u64] *)
    signed w (unsigned w (signed 64 u)) = signed w (eval env e) /\  (** [i8], [i16], [i32] *)
    (w = 64 -> signed 64 u = signed w (eval env e)).  (** [i64]: the first cast alone *)
Proof.
  intros H Hw. exists (u64 (eval env e)). split; [exact (low_ok_sound env c e H) |].
  pose proof (signed64_low w (eval env e) Hw) as U. split; [exact U |]. split.
  - rewrite U. apply unsigned_signed. lia.
  - intros ->. change (u64 (eval env e)) with (unsigned 64 (eval env e)). apply unsigned_signed. lia.
Qed.

(** ** The low bits of a big integer

    Its magnitude is a list of digits of 30 bits, the lowest first. The runtime reads the three
    lowest, from the third down: [u = (u << 30) | d]; then [0 - u] for a negative one. *)
Fixpoint magnitude (ds : list Z) : Z := match ds with [] => 0 | d :: r => d + 2 ^ 30 * magnitude r end.

Fixpoint read_down (ds : list Z) : Z :=
  match ds with [] => 0 | d :: r => u64 (Z.lor (u64 (Z.shiftl (read_down r) 30)) d) end.

Definition low_bits (negative : bool) (ds : list Z) : Z :=
  let u := read_down (firstn 3 ds) in if negative then u64 (0 - u) else u.

Definition digit (d : Z) : Prop := 0 <= d < 2 ^ 30.

(** the digit goes where the shift left zeros *)
Lemma lor_digit x d : digit d -> Z.lor (Z.shiftl x 30) d = Z.shiftl x 30 + d.
Proof.
  intros [L U]. symmetry. rewrite Z.add_nocarry_lxor, Z.lxor_lor; [reflexivity | |];
    apply Z.bits_inj'; intros i Hi; rewrite Z.land_spec, Z.bits_0;
    destruct (Z.ltb_spec i 30) as [H | H];
    try (rewrite Z.shiftl_spec_low by exact H; reflexivity);
    rewrite <- (Z.mod_small d (2 ^ 30)) by lia; rewrite Z.mod_pow2_bits_high by lia; apply andb_false_r.
Qed.

Lemma read_down_magnitude ds : Forall digit ds -> read_down ds = u64 (magnitude ds).
Proof.
  induction 1 as [| d r Hd _ IH]; [reflexivity |]. cbn [read_down magnitude]. rewrite IH.
  rewrite shl_low by discriminate.
  assert (E : u64 d = d) by (apply u64_small; destruct Hd; change (2 ^ 64) with (2 ^ 30 * 2 ^ 34); lia).
  transitivity (u64 (Z.lor (Z.shiftl (magnitude r) 30) d)).
  - pose proof (apply_low Or (Z.shiftl (magnitude r) 30) d) as H. cbn [apply] in H. rewrite E in H. exact H.
  - rewrite lor_digit by exact Hd. f_equal. rewrite Z.shiftl_mul_pow2 by discriminate. ring.
Qed.

Lemma magnitude_app a b : magnitude (a ++ b) = magnitude a + 2 ^ (30 * Z.of_nat (length a)) * magnitude b.
Proof.
  induction a as [| d r IH]; [cbn [app magnitude length]; change (2 ^ (30 * Z.of_nat 0)) with 1; ring |].
  cbn [app magnitude length]. rewrite IH.
  replace (30 * Z.of_nat (S (length r))) with (30 + 30 * Z.of_nat (length r)) by lia.
  rewrite Z.pow_add_r by lia. ring.
Qed.

(** Three digits have 90 bits, so the others change none of the low 64. *)
Lemma three_digits ds : u64 (magnitude (firstn 3 ds)) = u64 (magnitude ds).
Proof.
  destruct (Nat.le_gt_cases (length ds) 3) as [H | H]; [rewrite firstn_all2 by exact H; reflexivity |].
  rewrite <- (firstn_skipn 3 ds) at 2. rewrite magnitude_app, firstn_length_le by lia.
  change (2 ^ (30 * Z.of_nat 3)) with (2 ^ 26 * 2 ^ 64). unfold u64.
  rewrite <- Z.mul_assoc, (Z.mul_comm (2 ^ 64)), Z.mul_assoc, Z.mod_add by exact pow64. reflexivity.
Qed.

Theorem low_bits_sound negative ds : Forall digit ds ->
  low_bits negative ds = u64 (if negative then - magnitude ds else magnitude ds).
Proof.
  intros H. unfold low_bits. rewrite read_down_magnitude, three_digits.
  - destruct negative; [apply neg_low | reflexivity].
  - rewrite Forall_forall in *. intros d Hd. apply H. rewrite <- (firstn_skipn 3 ds). apply in_or_app. left. exact Hd.
Qed.

(** ** [(x << n) & m] of a count [n] known when the program runs ([lshift_masked]) *)
Definition shift_masked (x n m : Z) : Z := if 63 <=? n then 0 else signed 64 (u64 (Z.land (u64 (Z.shiftl (u64 x) n)) m)).

Theorem shift_masked_sound x n m : 0 <= n -> 0 <= m < 2 ^ 63 -> shift_masked x n m = Z.land (Z.shiftl x n) m.
Proof.
  intros Hn Hm. assert (Hm' : 0 <= m < 2 ^ 64) by (change (2 ^ 64) with (2 ^ 63 + 2 ^ 63); lia).
  unfold shift_masked. destruct (Z.leb_spec 63 n) as [H | H].
  - symmetry. apply Z.bits_inj'. intros i Hi. rewrite Z.land_spec, Z.bits_0.
    destruct (Z.ltb_spec i n) as [L | L]; [rewrite Z.shiftl_spec_low by exact L; reflexivity |].
    rewrite <- (Z.mod_small m (2 ^ 63)), Z.mod_pow2_bits_high by lia. apply andb_false_r.
  - pose proof (land_range (Z.shiftl x n) m (proj1 Hm)) as R.
    rewrite shl_low, land_low by (lia || exact Hm'). rewrite u64_small by lia. apply signed_small. lia.
Qed.

(** ** Examples *)

(** [(x * 1103515245 + 12345) & 0x7FFFFFFF], as the lowering writes it with nothing proven of [x] *)
Definition lcg : iexp := Bin Add (Bin Mul (Leaf 0) (Const 1103515245)) (Const 12345).

Example lcg_low : llow (fun _ => false) (fun _ => true) lcg = CBin Add (CBin Mul (CWhole (Leaf 0)) (CLit 1103515245)) (CLit 12345).
Proof. reflexivity. Qed.

(** What would be wrong is refused: a shift by the type's width, and a part of another expression. *)
Example no_wide_shift : low_ok (Shl (Leaf 0) 64) (CShl (CWhole (Leaf 0)) 64) = false.
Proof. reflexivity. Qed.

(** [>>] is no step of the rule: the low bits of [x >> 1] are not those of [x]'s low bits shifted. *)
Example shift_right_is_none : Z.shiftr (u64 (2 ^ 64)) 1 <> u64 (Z.shiftr (2 ^ 64) 1).
Proof. discriminate. Qed.

(** [~x] *)
Lemma invert_xor x : apply Xor x (-1) = Z.lnot x.
Proof. apply Z.lxor_m1_r. Qed.
