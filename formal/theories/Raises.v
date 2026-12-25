(* SPDX-License-Identifier: MIT *)
(** * What a function may raise, and definite assignment

    The compiler's effects analysis gives each function the classes it may raise (its raise
    set: where the C++ checks for an error after a call, and what [@noraise] is checked
    against), and its definite-assignment pass rejects a read of a local that some path reaches
    unassigned (CPython's [UnboundLocalError]). This file is the analysis both rest on, proved
    against the interpreter.

    [rs A s] follows a statement from the locals [A] assigned on every path to it: the locals
    assigned on every path out of it normally ([None] when it never completes normally), and
    the classes it may raise. A read of a local not in [A] may raise [UnboundLocalError]; a
    call raises what its callee's claimed set allows. A program's claims [T] (one raise set per
    function, as the compiler's analysis gives them) are accepted by [raises_ok] when each
    function's body raises nothing outside its claim; then (theorem [raises_sound]) an exception
    a call ends with is one of its claimed classes or a subclass of one.

    So a function whose claim leaves out [UnboundLocalError] (every function the compiler's
    definite-assignment pass accepts) never reads an unassigned local, except by raising that
    class itself. The analysis needs no types: it holds for any program. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics Checker.
Import ListNotations.

(** ** Classes *)

Lemma list_nat_beq_true a b : nats_beq a b = true -> a = b.
Proof.
  revert b; induction a as [| x a IH]; destruct b as [| y b]; simpl; try discriminate; auto.
  intro E. apply andb_true_iff in E as [E1 E2]. apply Nat.eqb_eq in E1. f_equal; auto.
Qed.

Lemma list_nat_beq_refl a : nats_beq a a = true.
Proof. induction a; simpl; auto. rewrite Nat.eqb_refl. auto. Qed.

Lemma exc_beq_true x y : exc_beq x y = true -> x = y.
Proof.
  revert y; induction x as [a | a | ms b IH l | b IH m | ms b IH]; destruct y; simpl; try discriminate;
    intro E; repeat rewrite andb_true_iff in E.
  - apply Nat.eqb_eq in E. congruence.
  - apply Nat.eqb_eq in E. congruence.
  - destruct E as [[E1 E2] E3]. apply list_nat_beq_true in E1. apply IH in E2.
    apply Nat.eqb_eq in E3. congruence.
  - destruct E as [E1 E2]. apply IH in E1. apply list_nat_beq_true in E2. congruence.
  - destruct E as [E1 E2]. apply list_nat_beq_true in E1. apply IH in E2. congruence.
Qed.

Lemma exc_beq_refl x : exc_beq x x = true.
Proof.
  induction x; simpl; rewrite ?Nat.eqb_refl, ?list_nat_beq_refl, ?IHx; reflexivity.
Qed.

(** [x] is one of [cs] or a subclass of one. *)
Definition covers (cs : list exc) (x : exc) : Prop := exists c, In c cs /\ In c (exc_mro x).

Lemma handles_covers cs x : handles cs x = true <-> covers cs x.
Proof.
  unfold handles, covers. rewrite existsb_exists. split.
  - intros (c & Hc & H). apply existsb_exists in H as (d & Hd & E).
    apply exc_beq_true in E. subst. eauto.
  - intros (c & Hc & H). exists c. split; auto. apply existsb_exists. exists c.
    auto using exc_beq_refl.
Qed.

(** The built-in table lists each class's bases with their own bases: checked by computation. *)
Definition builtin_closed : bool :=
  forallb (fun n => forallb (fun c => match c with
                                     | XB k => forallb (fun d => existsb (exc_beq d) (builtin_mro n)) (builtin_mro k)
                                     | _ => false
                                     end) (builtin_mro n))
          (seq 0 (length builtin_bases)).

Lemma builtin_closed_ok : builtin_closed = true.
Proof. vm_compute. reflexivity. Qed.

Lemma builtin_mro_xb n c : In c (builtin_mro n) -> exists k, c = XB k.
Proof.
  unfold builtin_mro. destruct (nth_error builtin_bases n); simpl.
  - intros [<- | H]; eauto. apply in_map_iff in H as (k & <- & _). eauto.
  - intros [<- | [<- | []]]; eauto.
Qed.

Lemma builtin_mro_trans n c d : In c (builtin_mro n) -> In d (exc_mro c) -> In d (builtin_mro n).
Proof.
  intros H1 H2. destruct (builtin_mro_xb n c H1) as (k & ->). simpl in H2.
  destruct (Nat.ltb n (length builtin_bases)) eqn:Hn.
  - pose proof builtin_closed_ok as Hc. unfold builtin_closed in Hc.
    rewrite forallb_forall in Hc. apply Nat.ltb_lt in Hn.
    specialize (Hc n ltac:(apply in_seq; lia)). rewrite forallb_forall in Hc.
    specialize (Hc _ H1). simpl in Hc. rewrite forallb_forall in Hc.
    specialize (Hc _ H2). apply existsb_exists in Hc as (e & He & E).
    apply exc_beq_true in E. subst. exact He.
  - apply Nat.ltb_ge in Hn. unfold builtin_mro in H1 |- *.
    rewrite (proj2 (nth_error_None builtin_bases n) Hn) in H1 |- *.
    destruct H1 as [E | [E | []]]; inversion E; subst.
    + unfold builtin_mro in H2. rewrite (proj2 (nth_error_None builtin_bases k) Hn) in H2. exact H2.
    + vm_compute in H2. destruct H2 as [<- | []]. simpl. auto.
Qed.

Lemma user_mro_in ms b l y :
  In y (user_mro ms b l) ->
  (exists a ms', ms = a ++ ms' /\ ms' <> [] /\ y = XClass ms' b) \/ (exists c, y = XUser c) \/ In y l.
Proof.
  induction ms as [| c ms IH]; simpl; auto. intros [<- | [<- | H]]; eauto.
  - left. exists [], (c :: ms). repeat split. discriminate.
  - destruct (IH H) as [(a & ms' & -> & Hn & ->) | H']; auto.
    left. exists (c :: a), ms'. auto.
Qed.

Lemma user_mro_rest ms b l : incl l (user_mro ms b l).
Proof. induction ms as [| c ms IH]; simpl; intros y Hy; auto. right. right. auto. Qed.

(** What is below in the hierarchy holds all that is above. *)
Lemma user_mro_suffix a ms b l : incl (user_mro ms b l) (user_mro (a ++ ms) b l).
Proof. induction a as [| c a IH]; simpl; intros y Hy; auto. right. right. auto. Qed.

Lemma base_in_mro x : In BaseException (exc_mro x).
Proof.
  induction x as [n | c | ms b IH l | b IH m | ms b IH]; simpl; auto.
  - unfold builtin_mro. destruct (nth_error builtin_bases n) eqn:E.
    + destruct (Nat.eq_dec n 0) as [-> | Hn]; [simpl; auto |].
      pose proof builtin_closed_ok as Hc. unfold builtin_closed in Hc.
      rewrite forallb_forall in Hc.
      assert (n < length builtin_bases) as Hl by (apply nth_error_Some; congruence).
      specialize (Hc n ltac:(apply in_seq; lia)). rewrite forallb_forall in Hc.
      clear Hc. right. destruct n as [| n]; [lia |].
      do 66 (destruct n as [| n]; [vm_compute in E; inversion E; subst; simpl; tauto |]).
      simpl in Hl. lia.
    + simpl. auto.
  - right. apply user_mro_rest. exact IH.
  - right. apply user_mro_rest. exact IH.
Qed.

Lemma self_in_mro x : In x (exc_mro x).
Proof. destruct x; simpl; auto. unfold builtin_mro. destruct (nth_error _ _); simpl; auto. Qed.

Lemma mro_trans x c d : In c (exc_mro x) -> In d (exc_mro c) -> In d (exc_mro x).
Proof.
  assert (User : forall ms b, (In c (exc_mro b) -> In d (exc_mro c) -> In d (exc_mro b)) ->
            In c (user_mro ms b (exc_mro b)) -> In d (exc_mro c) -> In d (user_mro ms b (exc_mro b))).
  { intros ms b IH H1 H2. pose proof H1 as H1'. apply user_mro_in in H1 as [(a & ms' & -> & Hn & ->) | [(k & ->) | H1]].
    - simpl in H2. apply user_mro_suffix. destruct H2 as [<- | H2]; auto.
      destruct ms'; [contradiction Hn; reflexivity | simpl; auto].
    - simpl in H2. destruct H2 as [<- | [<- | []]]; [exact H1' |].
      apply user_mro_rest, base_in_mro.
    - apply user_mro_rest. auto. }
  induction x as [n | k | ms b IH l | b IH m | ms b IH]; simpl; intros H1 H2.
  - eapply builtin_mro_trans; eauto.
  - destruct H1 as [<- | [<- | []]]; simpl in H2; [exact H2 |].
    destruct H2 as [<- | []]; auto.
  - destruct H1 as [<- | H1]; [exact H2 |]. right. exact (User ms b IH H1 H2).
  - destruct H1 as [<- | H1]; [exact H2 |]. right. eauto.
  - destruct H1 as [<- | H1]; [exact H2 |]. right. exact (User ms b IH H1 H2).
Qed.

Lemma covers_incl a b x : incl a b -> covers a x -> covers b x.
Proof. intros Hi (c & Hc & H). exists c. auto. Qed.

Lemma covers_app_l a b x : covers a x -> covers (a ++ b) x.
Proof. apply covers_incl. intros y Hy. apply in_or_app. auto. Qed.

Lemma covers_app_r a b x : covers b x -> covers (a ++ b) x.
Proof. apply covers_incl. intros y Hy. apply in_or_app. auto. Qed.

Lemma covers_in cs x : In x cs -> covers cs x.
Proof. intro H. exists x. split; [exact H |]. apply self_in_mro. Qed.

Lemma covers_one x : covers [x] x.
Proof. exists x. split; [left; reflexivity |]. apply self_in_mro. Qed.

(** Every class of [a] is one of [b]'s or a subclass of one. *)
Lemma covers_trans a b x :
  (forall c, In c a -> covers b c) -> covers a x -> covers b x.
Proof.
  intros H (c & Hc & Hx). destruct (H c Hc) as (d & Hd & Hcd). exists d. eauto using mro_trans.
Qed.

Create HintDb cov.
Create HintDb fr.
#[local] Hint Resolve covers_app_l covers_app_r covers_one : cov.

(** ** Outcomes *)

(** [o] raises only what [R] allows, and a value it gives satisfies [P]. *)
Definition ok {A : Type} (R : exc -> Prop) (P : A -> Prop) (o : outcome A) : Prop :=
  match o with
  | Ok a => P a
  | Exn x _ => R x
  | Halt _ _ | Timeout | Stuck => True
  end.

(** What the interpreter's only constructs raise: anything, every class being a [BaseException]. *)
Lemma ok_top {A : Type} (o : outcome A) : ok (covers [BaseException]) (fun _ => True) o.
Proof. destruct o; simpl; auto. exists BaseException. split; [left; reflexivity | apply base_in_mro]. Qed.

Lemma ok_bind {A B : Type} R (P : A -> Prop) (Q : B -> Prop) o k :
  ok R P o -> (forall a, o = Ok a -> P a -> ok R Q (k a)) -> ok R Q (bind o k).
Proof. destruct o; simpl; auto. Qed.

Lemma ok_bind_s {A : Type} RS R (P : A -> Prop) (Q : result -> Prop) st o k :
  ok RS P o -> (forall x h, RS x -> Q (RRaise x st h)) ->
  (forall a, o = Ok a -> P a -> ok R Q (k a)) -> ok R Q (bind_s st o k).
Proof. destruct o; simpl; auto. Qed.

Lemma ok_mono {A : Type} R R' (P Q : A -> Prop) o :
  ok R P o -> (forall x, R x -> R' x) -> (forall a, P a -> Q a) -> ok R' Q o.
Proof. destruct o; simpl; auto. Qed.

(** ** Frames *)

Definition assigned_ok (A : list nat) (st : store) : Prop := forall x, In x A -> st x <> None.

(** The locals assigned only grow: no statement unassigns one. *)
Definition grows (st st' : store) : Prop := forall y, st y <> None -> st' y <> None.

Lemma grows_refl st : grows st st.
Proof. intros y H. exact H. Qed.

Lemma grows_trans a b c : grows a b -> grows b c -> grows a c.
Proof. unfold grows. auto. Qed.

Lemma grows_update st x v : grows st (update st x v).
Proof. unfold grows. intros y H. rewrite sget_update. destruct (Nat.eqb y x); congruence. Qed.

Lemma assigned_grows A st st' : assigned_ok A st -> grows st st' -> assigned_ok A st'.
Proof. unfold assigned_ok, grows. auto. Qed.

Lemma assigned_incl A A' st : incl A' A -> assigned_ok A st -> assigned_ok A' st.
Proof. unfold assigned_ok. auto. Qed.

Lemma assigned_update A st x v : assigned_ok A st -> assigned_ok (x :: A) (update st x v).
Proof.
  unfold assigned_ok. intros H y [-> | Hy]; rewrite sget_update.
  - rewrite Nat.eqb_refl. discriminate.
  - destruct (Nat.eqb y x); [discriminate | auto].
Qed.

#[local] Hint Resolve grows_refl grows_trans grows_update assigned_grows assigned_update : fr.

Lemma bind_args_at i vs st y :
  bind_args i vs st y = if (i <=? y) && (y <? i + length vs) then nth_error vs (y - i) else st y.
Proof.
  revert i st. induction vs as [| v vs IH]; intros i st; simpl.
  - destruct (i <=? y) eqn:E1, (y <? i + 0) eqn:E2; simpl; auto.
    apply Nat.leb_le in E1. apply Nat.ltb_lt in E2. lia.
  - rewrite IH, sget_update.
    destruct (S i <=? y) eqn:E1, (y <? S i + length vs) eqn:E2, (i <=? y) eqn:E3,
      (y <? i + S (length vs)) eqn:E4, (Nat.eqb y i) eqn:E5; simpl;
      repeat match goal with
             | H : (_ <=? _) = true |- _ => apply Nat.leb_le in H
             | H : (_ <=? _) = false |- _ => apply Nat.leb_gt in H
             | H : (_ <? _) = true |- _ => apply Nat.ltb_lt in H
             | H : (_ <? _) = false |- _ => apply Nat.ltb_ge in H
             | H : Nat.eqb _ _ = true |- _ => apply Nat.eqb_eq in H
             | H : Nat.eqb _ _ = false |- _ => apply Nat.eqb_neq in H
             end; try lia; auto.
    + replace (y - i) with (S (y - S i)) by lia. reflexivity.
    + subst. rewrite Nat.sub_diag. reflexivity.
Qed.

Lemma assigned_frame vs : assigned_ok (seq 0 (length vs)) (bind_args 0 vs empty_store).
Proof.
  intros y Hy. apply in_seq in Hy. rewrite bind_args_at.
  replace ((0 <=? y) && (y <? 0 + length vs)) with true.
  - rewrite Nat.sub_0_r. intro E. apply nth_error_None in E. lia.
  - symmetry. apply andb_true_iff. split; [apply Nat.leb_le | apply Nat.ltb_lt]; lia.
Qed.

(** ** The analysis *)

Section Raises.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).

(** Each function's claimed raise set, by its index. *)
Variable T : list (list exc).

Definition claims (f : nat) : list exc :=
  match nth_error T f with Some cs => cs | None => [] end.

(** A divisor known not to be 0: a literal, or its negation (the compiler's [nonzero]). *)
Fixpoint nonzero (e : expr) : bool :=
  match e with
  | Int n => negb (Z.eqb n 0)
  | Neg a => nonzero a
  | _ => false
  end.

Lemma nonzero_sound fuel st h e v h' :
  nonzero e = true -> eval_expr p opq fuel st h e = Ok (VInt v, h') -> v <> 0%Z.
Proof.
  revert fuel v h'. induction e; intros [| fuel] v h' Hn E; simpl in *; try discriminate.
  - inversion E. subst. intro. subst. discriminate.
  - destruct (eval_expr p opq fuel st h e) as [[va h1] | | | |] eqn:Ea; simpl in E; try discriminate.
    destruct va; try discriminate. inversion E. subst.
    pose proof (IHe _ _ _ Hn Ea). lia.
Qed.

(** An exponent or a shift count known not to be negative: a literal. *)
Definition nonneg (e : expr) : bool :=
  match e with Int n => Z.leb 0 n | _ => false end.

Lemma nonneg_sound fuel st h e v h' :
  nonneg e = true -> eval_expr p opq fuel st h e = Ok (VInt v, h') -> (0 <= v)%Z.
Proof.
  destruct e; intros Hn E; simpl in Hn; try discriminate. destruct fuel; simpl in E; try discriminate.
  inversion E. subst. apply Z.leb_le. exact Hn.
Qed.

(** [a // b], [a % b]: [ZeroDivisionError], unless [b] is known not to be 0; [a ** b]: also
    [ValueError], and [a << b], [a >> b] that alone, unless [b] is known not negative. *)
Definition div_raises (op : binop) (b : expr) : list exc :=
  match op with
  | FloorDiv | Mod => if nonzero b then [] else [ZeroDivisionError]
  | Pow => if nonneg b then [] else [ZeroDivisionError; ValueError]
  | LShift | RShift => if nonneg b then [] else [ValueError]
  | _ => []
  end.

Fixpoint er (A : list nat) (e : expr) : list exc :=
  match e with
  | Int _ | Bool _ | None_ => []
  | Local x => if mem x A then [] else [UnboundLocalError]
  | Arith op a b => er A a ++ er A b ++ div_raises op b
  | Neg a | Not a => er A a
  | Compare _ a b | And a b | Or a b => er A a ++ er A b
  | IfExp c a b => er A c ++ er A a ++ er A b
  | Call (Func f) args => flat_map (er A) args ++ claims f
  | Call (Ctor _ _) args => flat_map (er A) args
  | Call (Virt tbl _) args => flat_map (er A) args ++ flat_map claims (map snd tbl)
  | Field o _ _ => er A o
  | IsNone a _ => er A a
  | NotNone a => er A a ++ [TypeError]
  | Str _ => []
  | Concat a b | StrCompare _ a b => er A a ++ er A b
  | Len a => er A a
  | Format parts => flat_map (er A) parts
  | ListLit _ es => flat_map (er A) es
  | Index a b => er A a ++ er A b ++ [IndexError]
  | Append a b => er A a ++ er A b
  | Global _ => [NameError]
  | X (XOpaque _ _ rs _) args => flat_map (er A) args ++ rs
  | X (XFloat _) args | X XTuple args | X (XTupleGet _) args | X (XIsKind _) args => flat_map (er A) args
  | X (XAnyGet _) args => flat_map (er A) args ++ [TypeError]
  | X (XDictNew _ _) args | X XDictSet args | X XDictHas args | X XDictLen args | X XDictKeys args => flat_map (er A) args
  | X XDictGet args => flat_map (er A) args ++ [KeyError]
  | X _ _ => [BaseException]  (* the interpreter's only: anything *)
  end.

(** A list loop's hidden locals: [UnboundLocalError] unless both are known assigned. *)
Definition loop_locals (A : list nat) (tmp k : nat) : list exc :=
  if mem tmp A && mem k A then [] else [UnboundLocalError].

(** The locals assigned on every path out normally, of two alternatives. *)
Definition join (a b : option (list nat)) : option (list nat) :=
  match a, b with
  | None, o => o
  | o, None => o
  | Some a, Some b => Some (inter_nat a b)
  end.

Definition is_true (c : expr) : bool := match c with Bool true => true | _ => false end.

(** Whether no exception is of both classes: two built-in ones, neither below the other (no
    class has two built-in bases); a class of the program's, whose nearest built-in base is said and is that of all below it, and a
    built-in one that is neither this base nor above it. [XUser], which does not say its bases, is never told apart. *)
Definition apart (c d : exc) : bool :=
  match c, d with
  | XB _, XB _ => negb (existsb (exc_beq d) (exc_mro c)) && negb (existsb (exc_beq c) (exc_mro d))
  | XClass _ b, XB _ => negb (existsb (exc_beq d) (exc_mro b))
  | _, _ => false
  end.

(** Whether a clause that names [cs] may catch what a body raising [rb] raises. *)
Definition meets (rb cs : list exc) : bool := existsb (fun c => existsb (fun d => negb (apart c d)) cs) rb.

Definition builtin_chains : bool :=
  forallb (fun n => forallb (fun c => forallb (fun d =>
    existsb (exc_beq d) (exc_mro c) || existsb (exc_beq c) (exc_mro d)) (builtin_mro n)) (builtin_mro n))
    (seq 0 (length builtin_bases)).

Lemma builtin_chains_ok : builtin_chains = true.
Proof. vm_compute. reflexivity. Qed.

Lemma in_existsb c l : In c l -> existsb (exc_beq c) l = true.
Proof. intro H. apply existsb_exists. exists c. split; [exact H | apply exc_beq_refl]. Qed.

Lemma builtin_chain n c d : In c (builtin_mro n) -> In d (builtin_mro n) ->
  existsb (exc_beq d) (exc_mro c) || existsb (exc_beq c) (exc_mro d) = true.
Proof.
  intros Hc Hd. destruct (Nat.ltb n (length builtin_bases)) eqn:Hn.
  - pose proof builtin_chains_ok as H. unfold builtin_chains in H. rewrite forallb_forall in H.
    apply Nat.ltb_lt in Hn. specialize (H n ltac:(apply in_seq; lia)). cbv beta in H.
    rewrite forallb_forall in H. specialize (H c Hc). rewrite forallb_forall in H. exact (H d Hd).
  - apply Nat.ltb_ge in Hn. unfold builtin_mro in Hc, Hd. rewrite (proj2 (nth_error_None builtin_bases n) Hn) in Hc, Hd.
    apply orb_true_iff.
    destruct Hc as [<- | [<- | []]].
    + destruct Hd as [<- | [<- | []]]; left; apply in_existsb; [apply self_in_mro | apply base_in_mro].
    + right. apply in_existsb, base_in_mro.
Qed.

Lemma user_mro_builtin ms b l n : In (XB n) (user_mro ms b l) -> In (XB n) l.
Proof. induction ms as [| c ms IH]; simpl; auto. intros [H | [H | H]]; try discriminate; auto. Qed.

Lemma builtin_line x n m : In (XB n) (exc_mro x) -> In (XB m) (exc_mro x) ->
  existsb (exc_beq (XB m)) (exc_mro (XB n)) || existsb (exc_beq (XB n)) (exc_mro (XB m)) = true.
Proof.
  induction x as [k | k | ms b IH l | b IH k | ms b IH]; intros H1 H2.
  - exact (builtin_chain k _ _ H1 H2).
  - destruct H1 as [H1 | [H1 | []]]; [discriminate |]. destruct H2 as [H2 | [H2 | []]]; [discriminate |].
    injection H1 as <-. injection H2 as <-. vm_compute. reflexivity.
  - destruct H1 as [H1 | H1]; [discriminate |]. destruct H2 as [H2 | H2]; [discriminate |].
    apply IH; eapply user_mro_builtin; eassumption.
  - destruct H1 as [H1 | H1]; [discriminate |]. destruct H2 as [H2 | H2]; [discriminate |]. auto.
  - destruct H1 as [H1 | H1]; [discriminate |]. destruct H2 as [H2 | H2]; [discriminate |].
    apply IH; eapply user_mro_builtin; eassumption.
Qed.

(** The built-in classes of an exception of a class of the program's are those of this class's base. *)
Lemma class_builtins x ms b n : In (XClass ms b) (exc_mro x) -> In (XB n) (exc_mro x) -> In (XB n) (exc_mro b).
Proof.
  assert (U : forall ms' b', (In (XClass ms b) (exc_mro b') -> In (XB n) (exc_mro b') -> In (XB n) (exc_mro b)) ->
    In (XClass ms b) (user_mro ms' b' (exc_mro b')) -> In (XB n) (user_mro ms' b' (exc_mro b')) -> In (XB n) (exc_mro b)).
  { intros ms' b' IH H1 H2. apply user_mro_builtin in H2. apply user_mro_in in H1 as [(a & m & _ & _ & E) | [(c & E) | H1]]; [| discriminate | auto].
    injection E as _ ->. exact H2. }
  induction x as [k | k | ms' b' IH l | b' IH k | ms' b' IH]; intros H1 H2.
  - exfalso. cbn in H1. unfold builtin_mro in H1. destruct (nth_error builtin_bases k).
    + destruct H1 as [H1 | H1]; [discriminate |]. apply in_map_iff in H1 as (j & E & _). discriminate.
    + destruct H1 as [H1 | [H1 | []]]; discriminate.
  - destruct H1 as [H1 | [H1 | []]]; discriminate.
  - destruct H1 as [H1 | H1]; [discriminate |]. destruct H2 as [H2 | H2]; [discriminate |]. exact (U _ _ IH H1 H2).
  - destruct H1 as [H1 | H1]; [discriminate |]. destruct H2 as [H2 | H2]; [discriminate |]. auto.
  - destruct H2 as [H2 | H2]; [discriminate |]. destruct H1 as [H1 | H1]; [| exact (U _ _ IH H1 H2)].
    injection H1 as _ <-. exact (user_mro_builtin _ _ _ _ H2).
Qed.

Lemma apart_sound c d x : apart c d = true -> In c (exc_mro x) -> In d (exc_mro x) -> False.
Proof.
  destruct c as [n | n | ms b l | b k | ms b]; try discriminate; intros A Hc Hd;
    destruct d as [m | | | |]; try discriminate; cbn [apart] in A.
  - apply andb_true_iff in A as [A1 A2]. apply negb_true_iff in A1, A2.
    pose proof (builtin_line x n m Hc Hd) as H. rewrite A1, A2 in H. discriminate.
  - apply negb_true_iff in A. rewrite (in_existsb _ _ (class_builtins x ms b m Hc Hd)) in A. discriminate.
Qed.

Lemma meets_of rb cs x : covers rb x -> handles cs x = true -> meets rb cs = true.
Proof.
  intros (c & Hc & Hx) H. apply handles_covers in H as (d & Hd & Hdx).
  apply existsb_exists. exists c. split; [exact Hc |]. apply existsb_exists. exists d. split; [exact Hd |].
  apply negb_true_iff. destruct (apart c d) eqn:A; [exfalso; exact (apart_sound c d x A Hx Hdx) | reflexivity].
Qed.

(** Whether a handler of [hs] catches every instance of [c]. *)
Definition handled (hs : list (list exc * list stmt)) (c : exc) : bool :=
  existsb (fun hd => handles (fst hd) c) hs.

Fixpoint rs (A : list nat) (s : stmt) : option (list nat) * list exc :=
  let fix go (A : list nat) (l : list stmt) : option (list nat) * list exc :=
      match l with
      | [] => (Some A, [])
      | x :: l' =>
        let (o, r) := rs A x in
        match o with
        | None => (None, r)
        | Some A' => let (o', r') := go A' l' in (o', r ++ r')
        end
      end in
  let fix goh (A : list nat) (rb : list exc) (hs : list (list exc * list stmt)) : option (list nat) * list exc :=
      match hs with
      | [] => (None, [])
      | (cs, b) :: hs' =>
        let (o, r) := go A b in
        let (o', r') := goh A rb hs' in
        (join o o', (if meets rb cs then r else []) ++ r')
      end in
  let fix bk (A : list nat) (l : list stmt) : option (list nat) :=
      match l with
      | [] => None
      | x :: l' => match fst (rs A x) with None => brk A x | Some A' => join (brk A x) (bk A' l') end
      end in
  match s with
  | Assign x e => (Some (x :: A), er A e)
  | SetField o _ _ e => (Some A, er A o ++ er A e)
  | ExprStmt e => (Some A, er A e)
  | If c s1 s2 =>
    let (o1, r1) := go A s1 in
    let (o2, r2) := go A s2 in
    (join o1 o2, er A c ++ r1 ++ r2)
  | While c body =>
    (** only a [break] leaves [while True] *)
    (if is_true c then bk A body else Some A, er A c ++ snd (go A body))
  | ForRange x a b step body =>
    (Some A, er A a ++ er A b ++ (if Z.eqb step 0 then [ValueError] else []) ++ snd (go (x :: A) body))
  | SetIndex a b e => (Some A, er A e ++ er A a ++ er A b ++ [IndexError])
  | ListLoop x tmp k body => (Some A, loop_locals A tmp k ++ snd (go (x :: k :: A) body))
  | SetGlobal _ e => (Some A, er A e)
  | Print args => (Some A, flat_map (er A) args)
  | Return None => (None, [])
  | Return (Some e) => (None, er A e)
  | Raise x => (None, [x])
  | Try body hs orelse fin =>
    let (ob, rb) := go A body in
    (** a handler that catches nothing of the body's raises nothing *)
    let (oh, rh) := goh A rb hs in
    let (oo, ro) := match ob with None => (None, []) | Some Ab => go Ab orelse end in
    (** a [finally] may start from any point of the [try]: [A] is all it can count on *)
    let rf := snd (go A fin) in
    let o := match join oo oh with None => None | Some An => fst (go An fin) end in
    (o, filter (fun c => negb (handled hs c)) rb ++ rh ++ ro ++ rf)
  | Break | Continue => (None, [])
  | Pass => (Some A, [])
  end

(** What is assigned at every [break] of the loop [s] is in, from [A]; [None]: it has none. *)
with brk (A : list nat) (s : stmt) : option (list nat) :=
  let fix go (A : list nat) (l : list stmt) : option (list nat) * list exc :=
      match l with
      | [] => (Some A, [])
      | x :: l' =>
        let (o, r) := rs A x in
        match o with
        | None => (None, r)
        | Some A' => let (o', r') := go A' l' in (o', r ++ r')
        end
      end in
  let fix bk (A : list nat) (l : list stmt) : option (list nat) :=
      match l with
      | [] => None
      | x :: l' => match fst (rs A x) with None => brk A x | Some A' => join (brk A x) (bk A' l') end
      end in
  let fix bkh (A : list nat) (hs : list (list exc * list stmt)) : option (list nat) :=
      match hs with
      | [] => None
      | (_, b) :: hs' => join (bk A b) (bkh A hs')
      end in
  match s with
  | Break => Some A
  | If _ s1 s2 => join (bk A s1) (bk A s2)
  | Try body hs orelse fin =>
    join (join (bk A body) (join (bkh A hs) (match fst (go A body) with None => None | Some Ab => bk Ab orelse end))) (bk A fin)
  | _ => None
  end.

Fixpoint rss (A : list nat) (l : list stmt) : option (list nat) * list exc :=
  match l with
  | [] => (Some A, [])
  | x :: l' =>
    let (o, r) := rs A x in
    match o with
    | None => (None, r)
    | Some A' => let (o', r') := rss A' l' in (o', r ++ r')
    end
  end.

Fixpoint bks (A : list nat) (l : list stmt) : option (list nat) :=
  match l with
  | [] => None
  | x :: l' => match fst (rs A x) with None => brk A x | Some A' => join (brk A x) (bks A' l') end
  end.

Fixpoint bksh (A : list nat) (hs : list (list exc * list stmt)) : option (list nat) :=
  match hs with
  | [] => None
  | (_, b) :: hs' => join (bks A b) (bksh A hs')
  end.

Fixpoint rsh (A : list nat) (rb : list exc) (hs : list (list exc * list stmt)) : option (list nat) * list exc :=
  match hs with
  | [] => (None, [])
  | (cs, b) :: hs' =>
    let (o, r) := rss A b in
    let (o', r') := rsh A rb hs' in
    (join o o', (if meets rb cs then r else []) ++ r')
  end.

Lemma rs_unfold A s :
  rs A s =
  match s with
  | Assign x e => (Some (x :: A), er A e)
  | SetField o _ _ e => (Some A, er A o ++ er A e)
  | ExprStmt e => (Some A, er A e)
  | If c s1 s2 =>
    let (o1, r1) := rss A s1 in
    let (o2, r2) := rss A s2 in
    (join o1 o2, er A c ++ r1 ++ r2)
  | While c body =>
    (if is_true c then bks A body else Some A, er A c ++ snd (rss A body))
  | ForRange x a b step body =>
    (Some A, er A a ++ er A b ++ (if Z.eqb step 0 then [ValueError] else []) ++ snd (rss (x :: A) body))
  | SetIndex a b e => (Some A, er A e ++ er A a ++ er A b ++ [IndexError])
  | ListLoop x tmp k body => (Some A, loop_locals A tmp k ++ snd (rss (x :: k :: A) body))
  | SetGlobal _ e => (Some A, er A e)
  | Print args => (Some A, flat_map (er A) args)
  | Return None => (None, [])
  | Return (Some e) => (None, er A e)
  | Raise x => (None, [x])
  | Try body hs orelse fin =>
    let (ob, rb) := rss A body in
    let (oh, rh) := rsh A rb hs in
    let (oo, ro) := match ob with None => (None, []) | Some Ab => rss Ab orelse end in
    let rf := snd (rss A fin) in
    let o := match join oo oh with None => None | Some An => fst (rss An fin) end in
    (o, filter (fun c => negb (handled hs c)) rb ++ rh ++ ro ++ rf)
  | Break | Continue => (None, [])
  | Pass => (Some A, [])
  end.
Proof. destruct s; reflexivity. Qed.

Lemma brk_unfold A s :
  brk A s =
  match s with
  | Break => Some A
  | If _ s1 s2 => join (bks A s1) (bks A s2)
  | Try body hs orelse fin =>
    join (join (bks A body) (join (bksh A hs) (match fst (rss A body) with None => None | Some Ab => bks Ab orelse end))) (bks A fin)
  | _ => None
  end.
Proof. destruct s; reflexivity. Qed.

(** Each function's body raises only what its claim allows (a class of the claim, or a
    subclass of one), its parameters assigned. *)
Definition func_raises_ok (f : nat) (fn : func) : bool :=
  forallb (handles (claims f)) (snd (rss (seq 0 (length (fparams fn))) (fbody fn))).

Fixpoint funcs_raises_ok (i : nat) (fs : list func) : bool :=
  match fs with
  | [] => true
  | fn :: fs' => func_raises_ok i fn && funcs_raises_ok (S i) fs'
  end.

Definition raises_ok : bool := funcs_raises_ok 0 (funcs p).

Lemma funcs_raises_ok_nth i fs f fn :
  funcs_raises_ok i fs = true -> nth_error fs f = Some fn -> func_raises_ok (i + f) fn = true.
Proof.
  revert i f. induction fs as [| g fs IH]; intros i [| f] H Hf; simpl in *; try discriminate.
  - apply andb_true_iff in H as [H _]. inversion Hf. subst. rewrite Nat.add_0_r. exact H.
  - apply andb_true_iff in H as [_ H]. replace (i + S f) with (S i + f) by lia. eauto.
Qed.

(** ** Soundness *)

Hypothesis Hok : raises_ok = true.

(** [opq] raises only what the construct's raise set covers. *)
Hypothesis Hopq : forall t rs bs vs h, ok (covers rs) (fun _ => True) (opq t rs bs vs h).

(** How a statement may end: it raises only [rr] (as [RRaise]: an exception of its expressions
    becomes the statement's ending, so a statement itself never ends with [Exn]); a normal ending leaves the locals [o]
    promised assigned; and no ending unassigns a local. *)
Definition res_ok (o : option (list nat)) (st : store) (r : result) : Prop :=
  grows st (fst (res_state r)) /\
  match r with
  | RNormal st' _ => exists A', o = Some A' /\ assigned_ok A' st'
  | _ => True
  end.

Definition rraise (rr : list exc) (r : result) : Prop :=
  match r with RRaise x _ _ => covers rr x | _ => True end.

Definition stmt_ok (o : option (list nat)) (rr : list exc) (st : store) (out : outcome result) :=
  ok (fun _ => False) (fun r => res_ok o st r /\ rraise rr r) out.

Definition expr_sound fuel := forall A st h e,
  assigned_ok A st -> ok (covers (er A e)) (fun _ => True) (eval_expr p opq fuel st h e).

Definition args_sound fuel := forall A st h es,
  assigned_ok A st -> ok (covers (flat_map (er A) es)) (fun _ => True) (eval_args p opq fuel st h es).

Definition stmt_sound fuel := forall A st h s,
  assigned_ok A st -> stmt_ok (fst (rs A s)) (snd (rs A s)) st (exec_stmt p opq fuel st h s).

Definition stmts_sound fuel := forall A st h ss,
  assigned_ok A st -> stmt_ok (fst (rss A ss)) (snd (rss A ss)) st (exec_stmts p opq fuel st h ss).

Definition call_sound fuel := forall f vs h,
  ok (covers (claims f)) (fun _ => True) (call p opq fuel f vs h).

(** A break's state: what [o] says is assigned. *)
Definition at_break (o : option (list nat)) (r : outcome result) : Prop :=
  match r with Ok (RBreak st' _) => exists B, o = Some B /\ assigned_ok B st' | _ => True end.

Definition brk_sound fuel := forall A st h s,
  assigned_ok A st -> at_break (brk A s) (exec_stmt p opq fuel st h s).

Definition bks_sound fuel := forall A st h ss,
  assigned_ok A st -> at_break (bks A ss) (exec_stmts p opq fuel st h ss).

(** *** Facts the cases share *)

Lemma join_l a b A : a = Some A -> exists A', join a b = Some A' /\ incl A' A.
Proof.
  intros ->. destruct b as [B |]; simpl; eexists; split; eauto using inter_nat_incl_l, incl_refl.
Qed.

Lemma join_r a b A : b = Some A -> exists A', join a b = Some A' /\ incl A' A.
Proof.
  intros ->. destruct a as [B |]; simpl; eexists; split; eauto using inter_nat_incl_r, incl_refl.
Qed.

Lemma find_handler_catches x hs hb : find_handler x hs = Some hb -> exists cs, In (cs, hb) hs /\ handles cs x = true.
Proof.
  induction hs as [| [cs b] hs IH]; simpl; intro H; try discriminate.
  destruct (handles cs x) eqn:E.
  - inversion H. subst. eauto.
  - destruct (IH H) as (cs' & ? & ?). eauto.
Qed.

Lemma find_handler_in x hs hb : find_handler x hs = Some hb -> exists cs, In (cs, hb) hs.
Proof. intro H. destruct (find_handler_catches x hs hb H) as (cs & Hin & _). eauto. Qed.

Lemma find_handler_none x hs c :
  find_handler x hs = None -> In c (exc_mro x) -> handled hs c = false.
Proof.
  intros H Hc. induction hs as [| [cs b] hs IH]; simpl in *; auto.
  destruct (handles cs x) eqn:Ex; try discriminate.
  rewrite IH by exact H. rewrite orb_false_r.
  destruct (handles cs c) eqn:Ec; auto.
  apply handles_covers in Ec as (d & Hd & Hdc).
  assert (handles cs x = true) as E by (apply handles_covers; exists d; eauto using mro_trans).
  congruence.
Qed.

(** An exception the [try]'s body lets through: one of the classes no handler catches. *)
Lemma escapes rb hs x :
  covers rb x -> find_handler x hs = None -> covers (filter (fun c => negb (handled hs c)) rb) x.
Proof.
  intros (c & Hc & Hx) Hn. exists c. split; auto.
  apply filter_In. split; auto. rewrite (find_handler_none x hs c Hn Hx). reflexivity.
Qed.

Lemma rsh_in A rb hs cs hb :
  In (cs, hb) hs -> meets rb cs = true ->
  incl (snd (rss A hb)) (snd (rsh A rb hs)) /\
  (forall A1, fst (rss A hb) = Some A1 -> exists A2, fst (rsh A rb hs) = Some A2 /\ incl A2 A1).
Proof.
  intros H M. induction hs as [| [cs' b] hs IH]; simpl; [contradiction |].
  destruct (rss A b) as [o r] eqn:Eb. destruct (rsh A rb hs) as [o' r'] eqn:Eh. simpl.
  destruct H as [H | H].
  - inversion H. subst. rewrite Eb, M. simpl. split.
    + intros y Hy. apply in_or_app. auto.
    + intros A1 E. eapply join_l. exact E.
  - destruct (IH H) as [H1 H2]. split.
    + intros y Hy. apply in_or_app. right. auto.
    + intros A1 E. destruct (H2 A1 E) as (A2 & E2 & Hi).
      destruct (join_r o o' A2 E2) as (A3 & E3 & Hi3). eauto using incl_tran.
Qed.

Lemma at_break_l a b r : at_break a r -> at_break (join a b) r.
Proof.
  destruct r as [[] | | | |]; simpl; auto. intros (B & E & H). destruct (join_l a b B E) as (B' & E' & Hi). eauto using assigned_incl.
Qed.

Lemma at_break_r a b r : at_break b r -> at_break (join a b) r.
Proof.
  destruct r as [[] | | | |]; simpl; auto. intros (B & E & H). destruct (join_r a b B E) as (B' & E' & Hi). eauto using assigned_incl.
Qed.

Lemma bksh_in A hs cs hb r : In (cs, hb) hs -> at_break (bks A hb) r -> at_break (bksh A hs) r.
Proof.
  induction hs as [| [cs' b] hs IH]; simpl; intros H Hb; [contradiction |].
  destruct H as [H | H]; [injection H as -> ->; apply at_break_l, Hb | apply at_break_r; auto].
Qed.

Lemma at_break_bind_s {A} st (o : outcome A) k b : (forall a, o = Ok a -> at_break b (k a)) -> at_break b (bind_s st o k).
Proof. intros H. destruct o; simpl; auto. Qed.

Lemma at_break_bind {A} (o : outcome A) k b : (forall a, o = Ok a -> at_break b (k a)) -> at_break b (bind o k).
Proof. intros H. destruct o; simpl; auto. Qed.

(** The re-entered [for] loop, its bounds values now, raises no more than the first. *)
Lemma rs_range_incl A x a b i j step body :
  incl (snd (rs A (ForRange x (Int i) (Int j) step body))) (snd (rs A (ForRange x a b step body))).
Proof.
  rewrite !rs_unfold. simpl. intros y Hy. apply in_or_app. right. apply in_or_app. auto.
Qed.

Lemma res_ok_mono o o' st r :
  (forall A', o = Some A' -> exists A'', o' = Some A'' /\ incl A'' A') -> res_ok o st r -> res_ok o' st r.
Proof.
  intros H [Hg Hn]. split; auto. destruct r; auto.
  destruct Hn as (A' & E & HA). destruct (H A' E) as (A'' & E' & Hi). eauto using assigned_incl.
Qed.

Lemma res_ok_grows o st st' r : grows st st' -> res_ok o st' r -> res_ok o st r.
Proof. intros Hg [Hg' Hn]. split; eauto with fr. Qed.

Lemma rraise_incl a b r : incl a b -> rraise a r -> rraise b r.
Proof. destruct r; simpl; auto. intros. eapply covers_incl; eauto. Qed.

Ltac incl_tac :=
  let y := fresh "y" in let Hy := fresh "Hy" in
  intros y Hy; simpl in Hy |- *; rewrite ?in_app_iff in *; simpl in Hy |- *; tauto.

(** An expression's exception, as the statement's [RRaise]. *)
Ltac raise_s :=
  let x := fresh "x" in let h1 := fresh "h1" in let Hx := fresh "Hx" in
  intros x h1 Hx; unfold res_ok; simpl;
  split; [split; [apply grows_refl | exact I] | eapply covers_incl; [| exact Hx]; incl_tac].

(** A normal ending that leaves [A] assigned. *)
Ltac fin_normal A :=
  unfold res_ok; simpl;
  split; [split; [eauto with fr | exists A; split; [reflexivity | eauto with fr]] | exact I].

Ltac fin_normal_from A Hg :=
  unfold res_ok; simpl;
  split; [split; [exact Hg | exists A; split; [reflexivity | eauto with fr]] | exact I].

Theorem raises_all : forall fuel,
  expr_sound fuel /\ args_sound fuel /\ stmt_sound fuel /\ stmts_sound fuel /\ call_sound fuel /\ brk_sound fuel /\ bks_sound fuel.
Proof.
  unfold expr_sound, args_sound, stmt_sound, stmts_sound, call_sound, brk_sound, bks_sound.
  induction fuel as [| fuel IH].
  { repeat split; repeat intro; exact I. }
  destruct IH as (IHe & IHa & IHs & IHss & IHc & IHb & IHbs).
  (** an expression's subexpression: its exceptions are among the whole's *)
  assert (Hsub : forall A st h e rr, assigned_ok A st -> incl (er A e) rr ->
            ok (covers rr) (fun _ => True) (eval_expr p opq fuel st h e)).
  { intros. eapply ok_mono; [eapply IHe; eauto | | auto]. intros x. apply covers_incl. auto. }
  assert (Hsubs : forall A st h es rr, assigned_ok A st -> incl (flat_map (er A) es) rr ->
            ok (covers rr) (fun _ => True) (eval_args p opq fuel st h es)).
  { intros. eapply ok_mono; [eapply IHa; eauto | | auto]. intros x. apply covers_incl. auto. }
  refine (conj _ (conj _ (conj _ (conj _ (conj _ (conj _ _)))))).
  - (* expressions *)
    intros A st h e HA. destruct e; simpl.
    + exact I.
    + exact I.
    + exact I.
    + destruct (st x) eqn:E; simpl; auto. destruct (mem x A) eqn:Em.
      * exfalso. apply mem_In in Em. exact (HA x Em E).
      * apply covers_one.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] Eb _.
      destruct va; try exact I. destruct vb; try exact I.
      apply (ok_bind _ (fun _ : value => True)); [| intros; exact I].
      (* a divisor 0: a literal one evaluates to itself *)
      unfold eval_arith. destruct op; simpl; auto.
      * destruct (Z.eqb n0 0) eqn:Ez; simpl; auto.
        apply Z.eqb_eq in Ez; subst; apply covers_app_r, covers_app_r.
        destruct (nonzero e2) eqn:Enz; try apply covers_one.
        exfalso; exact (nonzero_sound _ _ _ _ _ _ Enz Eb eq_refl).
      * destruct (Z.eqb n0 0) eqn:Ez; simpl; auto.
        apply Z.eqb_eq in Ez; subst; apply covers_app_r, covers_app_r.
        destruct (nonzero e2) eqn:Enz; try apply covers_one.
        exfalso; exact (nonzero_sound _ _ _ _ _ _ Enz Eb eq_refl).
      * destruct (Z.ltb n0 0) eqn:El; simpl; auto.
        destruct (nonneg e2) eqn:Enn.
        { pose proof (nonneg_sound _ _ _ _ _ _ Enn Eb). apply Z.ltb_lt in El. lia. }
        destruct (Z.eqb n 0); simpl; apply covers_app_r, covers_app_r, covers_in; simpl; auto.
      * destruct (Z.ltb n0 0) eqn:El; simpl; auto.
        destruct (nonneg e2) eqn:Enn.
        { pose proof (nonneg_sound _ _ _ _ _ _ Enn Eb). apply Z.ltb_lt in El. lia. }
        simpl. apply covers_app_r, covers_app_r, covers_one.
      * destruct (Z.ltb n0 0) eqn:El; simpl; auto.
        destruct (nonneg e2) eqn:Enn.
        { pose proof (nonneg_sound _ _ _ _ _ _ Enn Eb). apply Z.ltb_lt in El. lia. }
        simpl. apply covers_app_r, covers_app_r, covers_one.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] _ _.
      destruct va, vb; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va as [| [] | | | | | | |]; try exact I. eapply Hsub; eauto; incl_tac.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va as [| [] | | | | | | |]; try exact I. eapply Hsub; eauto; incl_tac.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va as [| [] | | | | | | |]; try exact I; eapply Hsub; eauto; incl_tac.
    + destruct f as [f | c | tbl r].
      * eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h1] _ _.
        eapply ok_mono; [apply IHc | | auto]. intros x. apply covers_app_r.
      * eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h1] _ _.
        destruct (nth_error (classes p) c); try exact I.
        destruct (Nat.eqb _ _); exact I.
      * eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h1] _ _.
        destruct vs as [| [] ?]; try exact I.
        destruct (oget h1 l) as [[[] ?] |]; try exact I.
        destruct (vlookup tbl c) as [f |] eqn:Ev; try exact I.
        eapply ok_mono; [apply IHc | | auto]. intros x. apply covers_incl.
        intros y Hy. apply in_or_app. right. apply in_flat_map. exists f. split; [| exact Hy].
        unfold vlookup in Ev. destruct (find _ tbl) as [[c' f'] |] eqn:Ef; try discriminate.
        injection Ev as <-. apply find_some in Ef as [Ein _]. apply in_map_iff. exists (c', f'). auto.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vo h1] _ _.
      apply (ok_bind _ (fun _ : value => True)); [| intros; exact I].
      unfold read_field. destruct vo; simpl; auto.
      destruct (oget h1 l) as [[]|]; simpl; auto.
      match goal with |- context [nth_error ?l ?i] => destruct (nth_error l i) end; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      destruct va; simpl; auto. apply covers_app_r, covers_one.
    + exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] _ _.
      destruct va, vb; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] _ _.
      destruct va, vb; exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      apply (ok_bind _ (fun _ : Z => True)); [| intros; exact I].
      unfold len_of. destruct va; simpl; auto.
      destruct (vget (ostore h1) l) as [[[c | t | | | ? | | ? ?] vs] |]; simpl; exact I.
    + eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h1] _ _.
      destruct (texts vs); exact I.
    + eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h1] _ _. exact I.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] _ _.
      destruct vb; try exact I.
      apply (ok_bind _ (fun _ : value => True)); [| intros; exact I].
      unfold list_get. destruct va; simpl; auto.
      destruct (vget (ostore h2) l) as [[[c | t | | | ? | | ? ?] vs] |]; simpl; auto.
      destruct (norm_index _ _); simpl; [destruct (vget _ _); exact I |].
      apply covers_app_r, covers_app_r, covers_one.
    + eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [va h1] _ _.
      eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [vb h2] _ _.
      apply (ok_bind _ (fun _ : heap => True)); [| intros; exact I].
      unfold list_append. destruct va; simpl; auto.
      destruct (vget (ostore h2) l) as [[[c | t | | | ? | | ? ?] vs] |]; simpl; exact I.
    + destruct (gget h g); simpl; auto. apply covers_one.
    + destruct op; try apply ok_top.
      all: eapply ok_bind; [eapply Hsubs; [eauto | first [apply incl_appl, incl_refl | apply incl_refl]] |];
        intros [vs h1] _ _.
      all: first [solve [simpl; repeat match goal with |- context [match ?x with _ => _ end] => destruct x end; exact I]
                 | solve [simpl; repeat match goal with |- context [match ?x with _ => _ end] => destruct x end;
                          first [exact I | apply covers_app_r, covers_one]]
                 | eapply ok_mono; [apply Hopq | | auto]; intros x; apply covers_incl; apply incl_appr, incl_refl].
  - (* argument lists *)
    intros A st h es HA. destruct es as [| e es]; simpl; auto.
    eapply ok_bind; [eapply Hsub; eauto; incl_tac |]. intros [v h1] _ _.
    eapply ok_bind; [eapply Hsubs; eauto; incl_tac |]. intros [vs h2] _ _. exact I.
  - (* statements *)
    intros A st h s HA. unfold stmt_ok. rewrite rs_unfold.
    destruct s as [x e | o c i e | e | c s1 s2 | c body | x a b step body | a b e | x tmp k body
                  | g e | args | [e |] | x | body hs orelse fin | | | ]; simpl.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h1] _ _. fin_normal (x :: A).
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [vo h1] _ _.
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h2] _ _.
      apply (ok_bind _ (fun _ : heap => True)).
      { unfold write_field. destruct vo; simpl; auto.
        destruct (oget h2 l) as [[]|]; simpl; auto. destruct (Nat.ltb _ _); exact I. }
      intros h3 _ _. fin_normal A.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h1] _ _. fin_normal A.
    + destruct (rss A s1) as [o1 r1] eqn:E1. destruct (rss A s2) as [o2 r2] eqn:E2. simpl.
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [vc h1] _ _.
      destruct vc as [| [] | | | | | | |]; try exact I.
      * pose proof (IHss A st h1 s1 HA) as H. rewrite E1 in H. simpl in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr Hrr]. split.
        -- eapply res_ok_mono; [| exact Hr]. intros; eapply join_l; eauto.
        -- eapply rraise_incl; [| exact Hrr]. incl_tac.
      * pose proof (IHss A st h1 s2 HA) as H. rewrite E2 in H. simpl in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr Hrr]. split.
        -- eapply res_ok_mono; [| exact Hr]. intros; eapply join_r; eauto.
        -- eapply rraise_incl; [| exact Hrr]. incl_tac.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [vc h1] Ec _.
      set (out := if is_true c then bks A body else Some A).
      destruct vc as [| [] | | | | | | |]; try exact I.
      2: { assert (Eo : out = Some A).
           { unfold out. destruct c; try reflexivity. destruct b; [| reflexivity]. destruct fuel; discriminate Ec. }
           rewrite Eo. fin_normal A. }
      eapply ok_bind; [exact (IHss A st h1 body HA) |].
      intros r Er [Hr Hrr]. destruct Hr as [Hg _].
      destruct r as [st' h' | st' h' | st' h' | v st' h' | x st' h']; simpl in Hg, Hrr |- *.
      * pose proof (IHs A st' h' (While c body) (assigned_grows _ _ _ HA Hg)) as H.
        rewrite rs_unfold in H. simpl in H. fold out in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split; [eapply res_ok_grows; eauto | exact Hrr'].
      * unfold res_ok; simpl. split; [split; [exact Hg |] | exact I]. unfold out. destruct (is_true c).
        -- pose proof (IHbs A st h1 body HA) as Hb. rewrite Er in Hb. exact Hb.
        -- exists A. split; [reflexivity | exact (assigned_grows _ _ _ HA Hg)].
      * pose proof (IHs A st' h' (While c body) (assigned_grows _ _ _ HA Hg)) as H.
        rewrite rs_unfold in H. simpl in H. fold out in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split; [eapply res_ok_grows; eauto | exact Hrr'].
      * unfold res_ok; simpl. split; [split; [exact Hg | exact I] | exact I].
      * unfold res_ok; simpl. split; [split; [exact Hg | exact I] |].
        eapply covers_incl; [| exact Hrr]. incl_tac.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [va h1] _ _.
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [vb h2] _ _.
      destruct va; try exact I. destruct vb; try exact I.
      destruct (Z.eqb step 0) eqn:Es.
      * unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] |].
        eapply covers_incl; [| apply covers_one]. incl_tac.
      * destruct (if Z.ltb 0 step then Z.ltb n n0 else Z.ltb n0 n); [| fin_normal A].
        eapply ok_bind; [exact (IHss (x :: A) (update st x (VInt n)) h2 body (assigned_update _ _ _ _ HA)) |].
        intros r _ [Hr Hrr]. destruct Hr as [Hg _].
        assert (Hg0 : forall st', grows (update st x (VInt n)) st' -> grows st st') by eauto with fr.
        destruct r as [st' h' | st' h' | st' h' | v st' h' | x' st' h']; simpl in Hg, Hrr |- *;
          try (unfold res_ok; simpl; split; [split; [eauto | exact I] |
                                             first [exact I | eapply covers_incl; [| exact Hrr]; incl_tac]]).
        -- pose proof (IHs A st' h' (ForRange x (Int (n + step)) (Int n0) step body)
                         (assigned_grows _ _ _ HA (Hg0 _ Hg))) as H.
           rewrite rs_unfold in H. simpl in H. rewrite Es in H. simpl in H.
           eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split.
           ++ eapply res_ok_grows; [| exact Hr']. eauto.
           ++ eapply rraise_incl; [| exact Hrr']. incl_tac.
        -- unfold res_ok; simpl. split; [split; [eauto | exists A; split; [reflexivity | eauto with fr]] | exact I].
        -- pose proof (IHs A st' h' (ForRange x (Int (n + step)) (Int n0) step body)
                         (assigned_grows _ _ _ HA (Hg0 _ Hg))) as H.
           rewrite rs_unfold in H. simpl in H. rewrite Es in H. simpl in H.
           eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split.
           ++ eapply res_ok_grows; [| exact Hr']. eauto.
           ++ eapply rraise_incl; [| exact Hrr']. incl_tac.
    + (* an element store *)
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h1] _ _.
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [va h2] _ _.
      eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [vb h3] _ _.
      destruct vb; try exact I.
      apply (ok_bind_s (covers [IndexError]) _ (fun _ : heap => True)).
      { unfold list_set. destruct va; simpl; auto.
        destruct (vget (ostore h3) l) as [[[c | t | | | ? | | ? ?] vs] |]; simpl; auto.
        destruct (norm_index _ _); simpl; auto. apply covers_one. }
      { intros x h4 Hx. unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] |].
        eapply covers_incl; [| exact Hx]. incl_tac. }
      intros h4 _ _. fin_normal A.
    + (* a list loop *)
      assert (Hun : st tmp = None \/ st k = None ->
                    covers (loop_locals A tmp k ++ snd (rss (x :: k :: A) body)) UnboundLocalError).
      { intros Hn. apply covers_app_l. unfold loop_locals.
        destruct (mem tmp A) eqn:E1, (mem k A) eqn:E2; simpl; try apply covers_one.
        exfalso. apply mem_In in E1. apply mem_In in E2.
        destruct Hn as [Hn | Hn]; [exact (HA _ E1 Hn) | exact (HA _ E2 Hn)]. }
      destruct (st tmp) as [vl |] eqn:Et.
      2: { unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | apply Hun; auto]. }
      destruct (st k) as [vk |] eqn:Ek.
      2: { unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | apply Hun; auto]. }
      destruct vk as [n | | | | | | | |]; try exact I.
      destruct (list_next h vl n) as [ve |] eqn:En; [| fin_normal A].
      eapply ok_bind; [exact (IHss (x :: k :: A) (update (update st k (VInt (n + 1))) x ve) h body
                                (assigned_update _ _ _ _ (assigned_update _ _ _ _ HA))) |].
      intros r _ [Hr Hrr]. destruct Hr as [Hg _].
      assert (Hg0 : forall st', grows (update (update st k (VInt (n + 1))) x ve) st' -> grows st st')
        by eauto with fr.
      destruct r as [st' h' | st' h' | st' h' | v st' h' | x' st' h']; simpl in Hg, Hrr |- *;
        try (unfold res_ok; simpl; split; [split; [eauto | exact I] |
                                           first [exact I | eapply covers_incl; [| exact Hrr]; incl_tac]]).
      * pose proof (IHs A st' h' (ListLoop x tmp k body) (assigned_grows _ _ _ HA (Hg0 _ Hg))) as H.
        rewrite rs_unfold in H. simpl in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split.
        -- eapply res_ok_grows; [| exact Hr']. eauto.
        -- eapply rraise_incl; [| exact Hrr']. incl_tac.
      * unfold res_ok; simpl. split; [split; [eauto | exists A; split; [reflexivity | eauto with fr]] | exact I].
      * pose proof (IHs A st' h' (ListLoop x tmp k body) (assigned_grows _ _ _ HA (Hg0 _ Hg))) as H.
        rewrite rs_unfold in H. simpl in H.
        eapply ok_mono; [exact H | auto |]. intros r [Hr' Hrr']. split.
        -- eapply res_ok_grows; [| exact Hr']. eauto.
        -- eapply rraise_incl; [| exact Hrr']. incl_tac.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h1] _ _. fin_normal A.
    + eapply ok_bind_s; [apply IHa; exact HA | raise_s |]. intros [vs h1] _ _. fin_normal A.
    + eapply ok_bind_s; [apply IHe; exact HA | raise_s |]. intros [v h1] _ _.
      unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | exact I].
    + unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | exact I].
    + unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | apply covers_one].
    + (* try *)
      destruct (rss A body) as [ob rb] eqn:Eb. destruct (rsh A rb hs) as [oh rh] eqn:Eh.
      destruct (match ob with None => (None, []) | Some Ab => rss Ab orelse end) as [oo ro] eqn:Eo.
      simpl.
      set (RR := filter (fun c => negb (handled hs c)) rb ++ rh ++ ro ++ snd (rss A fin)).
      apply (ok_bind (fun _ => False) (fun r => grows st (fst (res_state r)) /\
               (forall st1 h1, r = RNormal st1 h1 -> exists An, join oo oh = Some An /\ assigned_ok An st1) /\
               rraise RR r)).
      { pose proof (IHss A st h body HA) as Hb. rewrite Eb in Hb. simpl in Hb.
        eapply ok_bind; [exact Hb |].
        intros r0 _ [[Hg Hn] Hrr0].
        destruct r0 as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in Hg, Hn, Hrr0 |- *;
          try (split; [exact Hg | split; [intros ? ? E; discriminate E | exact I]]).
        - destruct Hn as (A' & -> & HA'). simpl in Eo.
          pose proof (IHss A' st1 h1 orelse HA') as Ho. rewrite Eo in Ho. simpl in Ho.
          eapply ok_mono; [exact Ho | auto |]. intros r [[Hg2 Hn2] Hrr2].
          split; [eauto with fr | split].
          + intros st2 h2 ->. simpl in Hn2. destruct Hn2 as (Ao & -> & HAo).
            destruct (join_l (Some Ao) oh Ao eq_refl) as (An & E & Hi).
            exists An. split; [exact E | eapply assigned_incl; eauto].
          + eapply rraise_incl; [| exact Hrr2]. unfold RR. incl_tac.
        - destruct (find_handler x hs) as [hb |] eqn:Ef.
          + destruct (find_handler_catches x hs hb Ef) as (cs & Hin & Hcs).
            destruct (rsh_in A rb hs cs hb Hin (meets_of _ _ _ Hrr0 Hcs)) as [Hi1 Hi2]. rewrite Eh in Hi1, Hi2. simpl in Hi1, Hi2.
            pose proof (IHss A st1 (set_cur h1 x) hb (assigned_grows _ _ _ HA Hg)) as Hh.
            eapply ok_mono; [exact Hh | auto |]. intros r [[Hg2 Hn2] Hrr2].
            split; [eauto with fr | split].
            * intros st2 h2 ->. simpl in Hn2. destruct Hn2 as (A1 & E1 & HA1).
              destruct (Hi2 A1 E1) as (A2 & E2 & Hi). destruct (join_r oo oh A2 E2) as (An & E & Hi').
              exists An. split; [exact E |]. eapply assigned_incl; [| exact HA1]. eauto using incl_tran.
            * eapply rraise_incl; [| exact Hrr2]. unfold RR.
              intros y Hy. apply in_or_app. right. apply in_or_app. left. auto.
          + simpl. split; [exact Hg | split; [intros ? ? E; discriminate E |]].
            simpl. unfold RR. apply covers_app_l. apply escapes; auto. }
      intros r _ (Hg & Hn & Hrr).
      destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in Hg, Hrr |- *;
        pose proof (IHss A st1 h1 fin (assigned_grows _ _ _ HA Hg)) as Hf;
        destruct (exec_stmts p opq fuel st1 h1 fin) as [rf | xf hf | ?hm ?hh | |] eqn:Ef; simpl in Hf |- *;
        try contradiction; auto;
        destruct Hf as [[Hgf Hnf] Hrrf];
        destruct rf as [st2 h2 | st2 h2 | st2 h2 | v2 st2 h2 | x2 st2 h2]; simpl in Hgf, Hrrf |- *;
        unfold res_ok; simpl;
        try (split; [split; [eauto with fr | exact I] |
                     first [exact I | exact Hrr | (eapply covers_incl; [| exact Hrrf]; unfold RR; incl_tac)]]).
      (* a normal [try] and [finally]: the locals assigned on the normal paths *)
      destruct (Hn st1 h1 eq_refl) as (An & EJ & HAn). rewrite EJ.
      pose proof (IHss An st1 h1 fin HAn) as Hf2. rewrite Ef in Hf2. simpl in Hf2.
      destruct Hf2 as [[_ Hn2] _]. simpl in Hn2. split; [split; [eauto with fr | exact Hn2] | exact I].
    + unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | exact I].
    + unfold res_ok; simpl. split; [split; [apply grows_refl | exact I] | exact I].
    + fin_normal A.
  - (* statement lists *)
    intros A st h ss HA. destruct ss as [| s ss]; simpl.
    + split; [split; [apply grows_refl | eauto] | exact I].
    + destruct (rs A s) as [o r] eqn:Es.
      pose proof (IHs A st h s HA) as Hs. rewrite Es in Hs. simpl in Hs.
      destruct (exec_stmt p opq fuel st h s) as [res | x h' | ?hm ?hh | |] eqn:Ex; simpl in *; auto; try contradiction.
      * destruct Hs as [[Hg Hn] Hr].
        destruct res; simpl in Hg, Hn, Hr |- *.
        -- destruct Hn as (A' & -> & HA').
           destruct (rss A' ss) as [o' r'] eqn:Ess. simpl.
           pose proof (IHss A' st0 h0 ss HA') as H2. rewrite Ess in H2. simpl in H2.
           eapply ok_mono; [exact H2 | auto |].
           intros r0 [[Hg2 Hn2] Hr2]. split; [split; eauto with fr |].
           destruct r0; simpl in *; auto. apply covers_app_r. auto.
        -- destruct o as [A' |]; [destruct (rss A' ss) |]; simpl; (split; [split; [exact Hg | exact I] | auto using covers_app_l]).
        -- destruct o as [A' |]; [destruct (rss A' ss) |]; simpl; (split; [split; [exact Hg | exact I] | auto using covers_app_l]).
        -- destruct o as [A' |]; [destruct (rss A' ss) |]; simpl; (split; [split; [exact Hg | exact I] | auto using covers_app_l]).
        -- destruct o as [A' |]; [destruct (rss A' ss) |]; simpl; (split; [split; [exact Hg | exact I] | auto using covers_app_l]).
  - (* calls *)
    intros f vs h. simpl. destruct (nth_error (funcs p) f) as [fn |] eqn:Ef; simpl; auto.
    destruct (Nat.eqb (length vs) (length (fparams fn))) eqn:El; simpl; auto.
    apply Nat.eqb_eq in El.
    pose proof (funcs_raises_ok_nth 0 (funcs p) f fn Hok Ef) as Hf. simpl in Hf.
    unfold func_raises_ok in Hf. rewrite forallb_forall in Hf.
    assert (Hc : forall x, covers (snd (rss (seq 0 (length (fparams fn))) (fbody fn))) x ->
                           covers (claims f) x).
    { intros x Hx. eapply covers_trans; [| exact Hx]. intros c Hc. apply handles_covers. auto. }
    pose proof (IHss (seq 0 (length (fparams fn))) (bind_args 0 vs empty_store) h (fbody fn)) as H.
    rewrite <- El in H. specialize (H (assigned_frame vs)). rewrite El in H.
    destruct (exec_stmts p opq fuel _ h (fbody fn)) as [r | x h' | ?hm ?hh | |]; simpl in *; auto; try contradiction.
    destruct H as [_ Hr]. destruct r; simpl in *; auto.
  - (* what is assigned at the breaks of a statement *)
    intros A st h s HA. rewrite brk_unfold.
    destruct s as [x e | o c i e | e | c s1 s2 | c body | x a b step body | a b e | x tmp k body
                  | g e | args | [e |] | x | body hs orelse fin | | | ]; simpl; try exact I.
    + apply at_break_bind_s. intros [? ?] _. exact I.
    + apply at_break_bind_s. intros [? ?] _. apply at_break_bind_s. intros [? ?] _. apply at_break_bind. intros ? _. exact I.
    + apply at_break_bind_s. intros [? ?] _. exact I.
    + apply at_break_bind_s. intros [v h1] _. destruct v as [| [] | | | | | | |]; try exact I; [apply at_break_l | apply at_break_r]; apply IHbs, HA.
    + apply at_break_bind_s. intros [v h1] _. destruct v as [| [] | | | | | | |]; try exact I.
      apply at_break_bind. intros r Er. pose proof (IHss A st h1 body HA) as H. rewrite Er in H. destruct H as [[Hg _] _].
      destruct r as [st' h' | | st' h' | |]; try exact I; simpl in Hg;
        pose proof (IHb A st' h' (While c body) (assigned_grows _ _ _ HA Hg)) as H; rewrite brk_unfold in H; exact H.
    + apply at_break_bind_s. intros [va h1] _. apply at_break_bind_s. intros [vb h2] _. destruct va, vb; try exact I.
      destruct (Z.eqb step 0); [exact I |]. destruct (if Z.ltb 0 step then _ else _); [| exact I].
      apply at_break_bind. intros r Er.
      destruct r as [st' h' | | st' h' | |]; try exact I;
        pose proof (IHb [] st' h' (ForRange x (Int (n + step)) (Int n0) step body) (fun _ F => match F with end)) as H;
        rewrite brk_unfold in H; exact H.
    + apply at_break_bind_s. intros [? ?] _. apply at_break_bind_s. intros [? ?] _. apply at_break_bind_s. intros [vb ?] _.
      destruct vb; try exact I. apply at_break_bind_s. intros ? _. exact I.
    + destruct (st tmp); [| exact I]. destruct (st k) as [[] |]; try exact I. destruct (list_next _ _ _); [| exact I].
      apply at_break_bind. intros r Er.
      destruct r as [st' h' | | st' h' | |]; try exact I;
        pose proof (IHb [] st' h' (ListLoop x tmp k body) (fun _ F => match F with end)) as H; rewrite brk_unfold in H; exact H.
    + apply at_break_bind_s. intros [? ?] _. exact I.
    + apply at_break_bind_s. intros [? ?] _. exact I.
    + apply at_break_bind_s. intros [? ?] _. exact I.
    + (* a try: a break of its body, a handler or the else, kept by a finally that ends normally; or the finally's *)
      set (J := join (bks A body) (join (bksh A hs) (match fst (rss A body) with None => None | Some Ab => bks Ab orelse end))).
      apply at_break_bind. intros r Er.
      assert (Hr : at_break J (Ok r) /\ grows st (fst (res_state r))).
      { revert Er. pose proof (IHss A st h body HA) as Hb. pose proof (IHbs A st h body HA) as Hbb.
        destruct (exec_stmts p opq fuel st h body) as [r0 | | | |]; try (intros Er; discriminate Er).
        destruct Hb as [[Hg Hn] _].
        destruct r0 as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in Hg, Hn; intros Er; simpl in Er.
        - destruct Hn as (Ab & Eb & HAb). pose proof (IHss Ab st1 h1 orelse HAb) as Ho. pose proof (IHbs Ab st1 h1 orelse HAb) as Hob.
          rewrite Er in Ho, Hob. destruct Ho as [[Hg2 _] _]. split; [| eauto with fr].
          unfold J. rewrite Eb. apply at_break_r. apply at_break_r. exact Hob.
        - injection Er as <-. split; [apply at_break_l; exact Hbb | exact Hg].
        - injection Er as <-. split; [exact I | exact Hg].
        - injection Er as <-. split; [exact I | exact Hg].
        - destruct (find_handler x hs) as [hb |] eqn:Ef; [| injection Er as <-; split; [exact I | exact Hg]].
          destruct (find_handler_in x hs hb Ef) as (cs & Hin). pose proof (assigned_grows _ _ _ HA Hg) as HA1.
          pose proof (IHss A st1 (set_cur h1 x) hb HA1) as Hh. pose proof (IHbs A st1 (set_cur h1 x) hb HA1) as Hhb.
          rewrite Er in Hh, Hhb. destruct Hh as [[Hg2 _] _]. split; [| eauto with fr].
          unfold J. apply at_break_r. apply at_break_l. exact (bksh_in A hs cs hb _ Hin Hhb). }
      destruct Hr as [Hr Hg]. destruct (res_state r) as [st1 h1] eqn:Es. simpl in Hg.
      pose proof (IHss A st1 h1 fin (assigned_grows _ _ _ HA Hg)) as Hf. pose proof (IHbs A st1 h1 fin (assigned_grows _ _ _ HA Hg)) as Hfb.
      apply at_break_bind. intros rf Erf. rewrite Erf in Hf, Hfb. destruct Hf as [[Hgf _] _].
      destruct rf as [st2 h2 | st2 h2 | | |]; try exact I; [| apply at_break_r, Hfb].
      destruct r as [| st0 h0 | | |]; try exact I. simpl in Es, Hgf. injection Es as -> ->.
      apply at_break_l. destruct Hr as (B & E & HB). exists B. split; [exact E | exact (assigned_grows _ _ _ HB Hgf)].
    + exists A. split; [reflexivity | exact HA].
  - (* and of a statement list *)
    intros A st h ss HA. destruct ss as [| s ss]; simpl; [exact I |].
    pose proof (IHs A st h s HA) as Hs. pose proof (IHb A st h s HA) as Hb.
    destruct (exec_stmt p opq fuel st h s) as [r | | | |]; simpl; try exact I. destruct Hs as [[Hg Hn] _].
    destruct r as [st1 h1 | st1 h1 | | |]; simpl in Hn; try exact I.
    + destruct Hn as (A' & -> & HA'). apply at_break_r, IHbs, HA'.
    + destruct (fst (rs A s)) as [A' |]; [apply at_break_l |]; exact Hb.
Qed.

(** A call ends only with an exception its callee's claim allows: one of its classes, or a
    subclass of one. *)
Theorem raises_sound fuel f vs h x h' :
  call p opq fuel f vs h = Exn x h' -> handles (claims f) x = true.
Proof.
  intro E. apply handles_covers.
  destruct (raises_all fuel) as (_ & _ & _ & _ & Hc & _). specialize (Hc f vs h). rewrite E in Hc. exact Hc.
Qed.

(** In particular a function whose claim has no [UnboundLocalError] (nor [NameError], ...) never
    reads a local before assigning it: the read would raise it. *)
Corollary no_unbound_read fuel f vs h h' :
  ~ covers (claims f) UnboundLocalError -> call p opq fuel f vs h <> Exn UnboundLocalError h'.
Proof. intros Hn E. apply Hn. apply handles_covers. eapply raises_sound. exact E. Qed.

End Raises.
