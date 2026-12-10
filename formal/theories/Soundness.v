(** * Type soundness of the HIR slice

    A well-typed program never gets [Stuck], however much fuel it is given, and every value it
    computes has the type the rules gave it. Raising an exception and running out of fuel are
    allowed outcomes. The heap stays well typed throughout and only grows. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics Typing.
Import ListNotations.

(** [o] is not [Stuck], and a value it gives satisfies [P]. *)
Definition sound {A : Type} (P : A -> Prop) (o : outcome A) : Prop :=
  match o with
  | Ok a => P a
  | Stuck => False
  | Raise _ | Timeout => True
  end.

Lemma sound_bind {A B : Type} (P : A -> Prop) (Q : B -> Prop) o k :
  sound P o -> (forall a, P a -> sound Q (k a)) -> sound Q (bind o k).
Proof. destruct o; simpl; auto. Qed.

Lemma sound_mono {A : Type} (P Q : A -> Prop) o :
  sound P o -> (forall a, P a -> Q a) -> sound Q o.
Proof. destruct o; simpl; auto. Qed.

(** ** Lists *)

Lemma Forall2_nth_error_r {A B : Type} (R : A -> B -> Prop) l1 l2 i b :
  Forall2 R l1 l2 -> nth_error l2 i = Some b -> exists a, nth_error l1 i = Some a /\ R a b.
Proof.
  intros H. revert i. induction H as [| x y l1 l2 Hxy _ IH]; intros [| i] Hi; simpl in *;
    try discriminate.
  - inversion Hi. subst. eauto.
  - eauto.
Qed.

Lemma Forall2_set_nth {A B : Type} (R : A -> B -> Prop) l1 l2 i a b :
  Forall2 R l1 l2 -> nth_error l2 i = Some b -> R a b -> Forall2 R (set_nth l1 i a) l2.
Proof.
  intros H. revert i. induction H as [| x y l1 l2 Hxy Hl IH]; intros [| i] Hi Hab; simpl in *;
    try discriminate.
  - inversion Hi. subst. constructor; auto.
  - constructor; auto.
Qed.

Lemma Forall2_mono {A B : Type} (R S : A -> B -> Prop) l1 l2 :
  Forall2 R l1 l2 -> (forall a b, R a b -> S a b) -> Forall2 S l1 l2.
Proof. induction 1; constructor; auto. Qed.

Lemma map_set_nth {A B : Type} (f : A -> B) l i a :
  map f (set_nth l i a) = set_nth (map f l) i (f a).
Proof. revert i. induction l as [| x l IH]; intros [| i]; simpl; f_equal; auto. Qed.

Lemma set_nth_same {A : Type} (l : list A) i a :
  nth_error l i = Some a -> set_nth l i a = l.
Proof.
  revert i. induction l as [| x l IH]; intros [| i] H; simpl in *; try discriminate.
  - inversion H. reflexivity.
  - f_equal. auto.
Qed.

Lemma nth_error_set_nth {A : Type} (l : list A) i j a :
  i < length l ->
  nth_error (set_nth l i a) j = if Nat.eqb j i then Some a else nth_error l j.
Proof.
  revert i j. induction l as [| x l IH]; intros [| i] [| j] Hi; simpl in *; try lia; auto.
  - rewrite IH; [reflexivity | lia].
Qed.

Lemma length_set_nth {A : Type} (l : list A) i a : length (set_nth l i a) = length l.
Proof. revert i. induction l as [| x l IH]; intros [| i]; simpl; auto. Qed.

(** ** The heap only grows *)

Lemma extends_refl tg : extends tg tg.
Proof. exists []. rewrite app_nil_r. reflexivity. Qed.

Lemma extends_trans a b c : extends a b -> extends b c -> extends a c.
Proof. intros [r1 ->] [r2 ->]. exists (r1 ++ r2). rewrite app_assoc. reflexivity. Qed.

Lemma nth_error_extends tg tg' l c :
  extends tg tg' -> nth_error tg l = Some c -> nth_error tg' l = Some c.
Proof.
  intros [r ->] H. rewrite nth_error_app1; auto. apply nth_error_Some. congruence.
Qed.

Lemma has_type_ext tg tg' v t : extends tg tg' -> has_type tg v t -> has_type tg' v t.
Proof. intros He H. destruct H; constructor; eauto using nth_error_extends. Qed.

Lemma Forall2_has_type_ext tg tg' vs ts :
  extends tg tg' -> Forall2 (has_type tg) vs ts -> Forall2 (has_type tg') vs ts.
Proof. intros He H. eapply Forall2_mono; eauto using has_type_ext. Qed.

Lemma store_ok_ext tg tg' locals st :
  extends tg tg' -> store_ok tg locals st -> store_ok tg' locals st.
Proof.
  unfold store_ok. intros He H x v Hx. destruct (H x v Hx) as (t & Ht & Hv).
  eauto using has_type_ext.
Qed.

Lemma has_type_sub tg v t t' : has_type tg v t -> sub t t' -> has_type tg v t'.
Proof. intros Hv Hs. destruct Hs; auto; inversion Hv; subst; constructor; auto. Qed.

Create HintDb ext.
#[local] Hint Resolve extends_refl extends_trans has_type_ext Forall2_has_type_ext store_ok_ext : ext.
#[local] Hint Constructors has_type : ext.

(** ** Frames *)

Lemma store_ok_update tg locals st x v t :
  store_ok tg locals st ->
  nth_error locals x = Some t ->
  has_type tg v t ->
  store_ok tg locals (update st x v).
Proof.
  unfold store_ok, update. intros Hst Hx Hv y w Hy.
  destruct (Nat.eqb y x) eqn:E.
  - apply Nat.eqb_eq in E. subst. inversion Hy. subst. eauto.
  - eauto.
Qed.

Lemma store_ok_empty tg locals : store_ok tg locals empty_store.
Proof. unfold store_ok, empty_store. discriminate. Qed.

Lemma store_ok_bind_args tg locals vs ps :
  Forall2 (has_type tg) vs ps ->
  forall i st,
    (forall k t, nth_error ps k = Some t -> nth_error locals (i + k) = Some t) ->
    store_ok tg locals st ->
    store_ok tg locals (bind_args i vs st).
Proof.
  induction 1 as [| v t vs ps Hv _ IH]; intros i st Hps Hst; simpl.
  - exact Hst.
  - apply IH.
    + intros k t' Hk. rewrite Nat.add_succ_comm. apply (Hps (S k)). exact Hk.
    + apply store_ok_update with (t := t); auto.
      specialize (Hps 0 t eq_refl). rewrite Nat.add_0_r in Hps. exact Hps.
Qed.

Lemma store_ok_frame tg (f : func) vs :
  Forall2 (has_type tg) vs (fparams f) ->
  store_ok tg (flocals f) (bind_args 0 vs empty_store).
Proof.
  intros H. apply store_ok_bind_args with (ps := fparams f); auto using store_ok_empty.
  intros k t Hk. simpl. unfold flocals. rewrite nth_error_app1; auto.
  apply nth_error_Some. congruence.
Qed.

(** ** Operations on objects *)

Section Objects.

Variable cl : list cls.

Lemma tags_app h o : tags (h ++ [o]) = tags h ++ [fst o].
Proof. unfold tags. rewrite map_app. reflexivity. Qed.

Lemma alloc_ok h c k vs :
  heap_ok cl h ->
  nth_error cl c = Some k ->
  Forall2 (has_type (tags h)) vs (cfields k) ->
  heap_ok cl (h ++ [(c, vs)]) /\
  extends (tags h) (tags (h ++ [(c, vs)])) /\
  has_type (tags (h ++ [(c, vs)])) (VRef (length h)) (TClass c).
Proof.
  intros Hh Hc Hvs.
  assert (He : extends (tags h) (tags (h ++ [(c, vs)]))).
  { rewrite tags_app. eexists. reflexivity. }
  split; [| split; [exact He |]].
  - intros l c' vs' Hl.
    destruct (Nat.lt_ge_cases l (length h)) as [Hlt | Hge].
    + rewrite nth_error_app1 in Hl by exact Hlt.
      destruct (Hh l c' vs' Hl) as (k' & Hk' & Hf). eauto with ext.
    + rewrite nth_error_app2 in Hl by exact Hge.
      destruct (l - length h) as [| n]; simpl in Hl.
      * inversion Hl. subst. eauto with ext.
      * destruct n; discriminate.
  - constructor. rewrite tags_app. rewrite nth_error_app2; unfold tags; rewrite length_map; auto.
    rewrite Nat.sub_diag. reflexivity.
Qed.

Lemma tags_lookup h l c :
  nth_error (tags h) l = Some c -> exists vs, nth_error h l = Some (c, vs).
Proof.
  unfold tags. revert l. induction h as [| [c' vs] h IH]; intros [| l] H; simpl in *;
    try discriminate.
  - inversion H. subst. eauto.
  - auto.
Qed.

Lemma read_field_ok h vo c i t :
  heap_ok cl h ->
  has_type (tags h) vo (TClass c) ->
  field_ty cl c i = Some t ->
  sound (fun v => has_type (tags h) v t) (read_field h vo i).
Proof.
  intros Hh Hvo Hf. inversion Hvo as [| | | l c' Hl | |]. subst. simpl.
  destruct (tags_lookup h l c Hl) as (vs & Hobj). rewrite Hobj.
  destruct (Hh l c vs Hobj) as (k & Hk & Hvs).
  unfold field_ty in Hf. rewrite Hk in Hf.
  destruct (Forall2_nth_error_r _ _ _ _ _ Hvs Hf) as (v & Hv & Ht). rewrite Hv. exact Ht.
Qed.

Lemma write_field_ok h vo c i t v :
  heap_ok cl h ->
  has_type (tags h) vo (TClass c) ->
  field_ty cl c i = Some t ->
  has_type (tags h) v t ->
  sound (fun h' => heap_ok cl h' /\ tags h' = tags h) (write_field h vo i v).
Proof.
  intros Hh Hvo Hf Hv. inversion Hvo as [| | | l c' Hl | |]. subst. simpl.
  destruct (tags_lookup h l c Hl) as (vs & Hobj). rewrite Hobj.
  destruct (Hh l c vs Hobj) as (k & Hk & Hvs).
  unfold field_ty in Hf. rewrite Hk in Hf.
  destruct (Forall2_nth_error_r _ _ _ _ _ Hvs Hf) as (v0 & Hv0 & _).
  assert (Hi : Nat.ltb i (length vs) = true).
  { apply Nat.ltb_lt. apply nth_error_Some. congruence. }
  rewrite Hi. simpl.
  assert (Hlen : l < length h). { apply nth_error_Some. congruence. }
  assert (Htags : tags (set_nth h l (c, set_nth vs i v)) = tags h).
  { unfold tags. rewrite map_set_nth. simpl. apply set_nth_same.
    exact Hl. }
  split; [| exact Htags].
  intros l' c' vs' Hl'. rewrite Htags.
  rewrite nth_error_set_nth in Hl' by exact Hlen.
  destruct (Nat.eqb l' l) eqn:E.
  - inversion Hl'. subst. exists k. split; auto. eapply Forall2_set_nth; eauto.
  - eauto.
Qed.

End Objects.

Lemma sound_arith op a b : sound (fun v => has_type [] v TInt) (eval_arith op a b).
Proof. destruct op; simpl; try destruct (Z.eqb b 0); simpl; constructor. Qed.

Lemma sigs_nth p f ps r :
  nth_error (sigs p) f = Some (ps, r) ->
  exists fn, nth_error (funcs p) f = Some fn /\ fparams fn = ps /\ fret fn = r.
Proof.
  unfold sigs. rewrite nth_error_map. destruct (nth_error (funcs p) f) as [fn |]; simpl; intro H.
  - inversion H. eauto.
  - discriminate.
Qed.

(** ** Narrowing *)

Lemma narrow_ok_nil st : narrow_ok [] st.
Proof. intros x []. Qed.

Lemma narrow_ok_app a b st : narrow_ok a st -> narrow_ok b st -> narrow_ok (a ++ b) st.
Proof. intros Ha Hb x Hx. apply in_app_or in Hx as [Hx | Hx]; auto. Qed.

Lemma narrow_ok_incl a b st : incl a b -> narrow_ok b st -> narrow_ok a st.
Proof. intros Hi Hb x Hx. apply Hb, Hi, Hx. Qed.

Lemma narrow_ok_assign tg n st x v t :
  narrow_ok n st -> has_type tg v t -> narrow_ok (assign_narrow x t n) (update st x v).
Proof.
  unfold assign_narrow, update. intros Hn Hv y Hy. apply in_app_or in Hy as [Hy | Hy].
  - destruct t; simpl in Hy; try contradiction.
    destruct Hy as [<- | []]. rewrite Nat.eqb_refl. inversion Hv. eauto.
  - apply in_remove in Hy as [Hy Hne]. apply Nat.eqb_neq in Hne. rewrite Hne. auto.
Qed.

Lemma bind_ok {A B : Type} (o : outcome A) (k : A -> outcome B) r :
  bind o k = Ok r -> exists a, o = Ok a /\ k a = Ok r.
Proof. destruct o; simpl; try discriminate; eauto. Qed.

(** What a condition's value shows: evaluation leaves the frame alone, so the locals the
    condition tested are still not None. *)
Lemma cond_facts p : forall fuel st h c b h',
  eval_expr p fuel st h c = Ok (VBool b, h') -> narrow_ok (narrow b c) st.
Proof.
  induction fuel as [| fuel IH]; intros st h c b h' E; [discriminate |].
  destruct c; try (apply narrow_ok_nil; fail); simpl in E.
  - (* Not *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va; try discriminate.
    inversion E. subst. simpl. rewrite negb_involutive. eapply IH; eauto.
  - (* And *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va as [| [] | |]; try discriminate.
    + simpl. destruct b; [| apply narrow_ok_nil].
      apply narrow_ok_app; eapply IH; eauto.
    + inversion E. subst. apply narrow_ok_nil.
  - (* Or *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va as [| [] | |]; try discriminate.
    + inversion E. subst. apply narrow_ok_nil.
    + simpl. destruct b; [apply narrow_ok_nil |].
      apply narrow_ok_app; eapply IH; eauto.
  - (* IsNone *)
    destruct c; try (apply narrow_ok_nil; fail).
    apply bind_ok in E as ([va h1] & Ea & E).
    destruct fuel as [| fuel']; [discriminate |]. simpl in Ea.
    destruct (st x) as [v |] eqn:Sx; [| discriminate]. inversion Ea. subst.
    destruct va; try discriminate; destruct is_, b; simpl in E |- *; inversion E; subst;
      try apply narrow_ok_nil; intros y [<- | []]; eauto.
Qed.

(** ** The theorem *)

Section Soundness.

Variable p : program.
Hypothesis Hp : wt_program p.

Abbreviation cl := (classes p).
Abbreviation sg := (sigs p).

(** What evaluating from heap [h] may give: a value of [t] and a grown, well-typed heap. *)
Definition val_ok (h : heap) (t : ty) (r : value * heap) : Prop :=
  let '(v, h') := r in heap_ok cl h' /\ extends (tags h) (tags h') /\ has_type (tags h') v t.

Definition vals_ok (h : heap) (ts : list ty) (r : list value * heap) : Prop :=
  let '(vs, h') := r in
  heap_ok cl h' /\ extends (tags h) (tags h') /\ Forall2 (has_type (tags h')) vs ts.

(** How a statement may end, given its judgement. *)
Definition result_ok (tg : list nat) (locals : list ty) (ret : ty) (lp : loop_ctx)
  (n' : list nat) (abrupt : bool) (r : result) : Prop :=
  match r with
  | RNormal st h =>
    heap_ok cl h /\ extends tg (tags h) /\ store_ok (tags h) locals st /\
    narrow_ok n' st /\ abrupt = false
  | RBreak st h =>
    heap_ok cl h /\ extends tg (tags h) /\ store_ok (tags h) locals st /\
    exists lc lb, lp = Some (lc, lb) /\ narrow_ok lb st
  | RContinue st h =>
    heap_ok cl h /\ extends tg (tags h) /\ store_ok (tags h) locals st /\
    exists lc lb, lp = Some (lc, lb) /\ narrow_ok lc st
  | RReturn v h => heap_ok cl h /\ extends tg (tags h) /\ has_type (tags h) v ret
  end.

Lemma result_ok_ext tg tg' locals ret lp n' a r :
  extends tg tg' -> result_ok tg' locals ret lp n' a r -> result_ok tg locals ret lp n' a r.
Proof. destruct r; simpl; intuition eauto with ext. Qed.

Lemma if_then_ok tg tg0 locals ret lp n1 n' a1 a2 r :
  extends tg tg0 -> (a1 = true \/ incl n' n1) ->
  result_ok tg0 locals ret lp n1 a1 r -> result_ok tg locals ret lp n' (a1 && a2) r.
Proof.
  intros He Hd. destruct r; simpl.
  - intros (? & ? & ? & ? & Ha). subst a1. destruct Hd as [Hd | Hd]; [discriminate |].
    split; auto. split; [eauto with ext | split; [auto | split; [eapply narrow_ok_incl; eauto | auto]]].
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ?). eauto with ext.
Qed.

Lemma if_else_ok tg tg0 locals ret lp n2 n' a1 a2 r :
  extends tg tg0 -> (a2 = true \/ incl n' n2) ->
  result_ok tg0 locals ret lp n2 a2 r -> result_ok tg locals ret lp n' (a1 && a2) r.
Proof.
  intros He Hd. destruct r; simpl.
  - intros (? & ? & ? & ? & Ha). subst a2. destruct Hd as [Hd | Hd]; [discriminate |].
    split; auto. split; [eauto with ext | split; [auto | split; [eapply narrow_ok_incl; eauto | apply andb_false_r]]].
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ?). eauto with ext.
Qed.

Definition expr_sound fuel := forall locals n st h e t,
  wt_expr cl sg locals n e t -> heap_ok cl h -> store_ok (tags h) locals st -> narrow_ok n st ->
  sound (val_ok h t) (eval_expr p fuel st h e).

Definition args_sound fuel := forall locals n st h es ts,
  Forall2 (wt_expr cl sg locals n) es ts -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (vals_ok h ts) (eval_args p fuel st h es).

Definition stmt_sound fuel := forall locals ret lp n st h s n' a,
  wt_stmt cl sg locals ret lp n s n' a -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (result_ok (tags h) locals ret lp n' a) (exec_stmt p fuel st h s).

Definition stmts_sound fuel := forall locals ret lp n st h ss n' a,
  wt_stmts cl sg locals ret lp n ss n' a -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (result_ok (tags h) locals ret lp n' a) (exec_stmts p fuel st h ss).

Definition call_sound fuel := forall f ps r vs h,
  nth_error sg f = Some (ps, r) -> heap_ok cl h -> Forall2 (has_type (tags h)) vs ps ->
  sound (val_ok h r) (call p fuel f vs h).

Ltac fin :=
  let r := fresh "r" in let Hr := fresh "Hr" in
  intros r Hr; destruct r; simpl in Hr |- *; destruct Hr as (? & ? & ?).

Ltac step IH :=
  eapply sound_bind; [eapply IH; eauto with ext |];
  let r := fresh "r" in let Hr := fresh "Hr" in
  intros r Hr; destruct r; simpl in Hr; destruct Hr as (? & ? & ?).

(** Evaluate a condition, keeping the equation for [cond_facts]. *)
Ltac cond IH c E :=
  match goal with |- context [eval_expr p ?f ?st ?h c] =>
    let Hs := fresh "Hs" in
    assert (Hs : sound (val_ok h TBool) (eval_expr p f st h c)) by (eapply IH; eauto with ext);
    destruct (eval_expr p f st h c) as [[? ?] | | |] eqn:E; simpl in Hs |- *; auto;
    destruct Hs as (? & ? & ?)
  end.

Theorem soundness : forall fuel,
  expr_sound fuel /\ args_sound fuel /\ stmt_sound fuel /\ stmts_sound fuel /\ call_sound fuel.
Proof.
  unfold expr_sound, args_sound, stmt_sound, stmts_sound, call_sound.
  induction fuel as [| fuel IH].
  { repeat split; repeat intro; exact I. }
  destruct IH as (IHe & IHa & IHs & IHss & IHc).
  repeat split.
  - (* expressions: induction on the derivation, for [WT_Sub] *)
    intros locals n st h e t Ht Hh Hst Hn. induction Ht.
    + eapply sound_mono; [apply IHHt; auto |].
      fin. eauto using has_type_sub.
    + simpl. eauto with ext.
    + simpl. split; [auto | split; [auto with ext | constructor]].
    + simpl. split; [auto | split; [auto with ext | constructor]].
    + simpl. destruct (st x) as [v |] eqn:E; simpl; auto.
      destruct (Hst x v E) as (t' & Ht' & Hv). rewrite H in Ht'. inversion Ht'. subst.
      eauto with ext.
    + simpl. destruct (Hn x H0) as (l & E). rewrite E. simpl.
      destruct (Hst x _ E) as (t' & Ht' & Hv). rewrite H in Ht'. inversion Ht'. subst.
      inversion Hv. subst. eauto with ext.
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TInt, Hb : has_type _ ?vb TInt |- _ =>
        inversion Ha; inversion Hb; subst end.
      eapply sound_bind; [apply (sound_arith op) |]. intros v Hv. simpl.
      inversion Hv. subst. eauto 6 with ext.
    + simpl. step IHe. match goal with Ha : has_type _ _ TInt |- _ => inversion Ha; subst end.
      simpl. eauto with ext.
    + simpl. step IHe. match goal with Ha : has_type _ _ TBool |- _ => inversion Ha; subst end.
      simpl. eauto with ext.
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TInt, Hb : has_type _ ?vb TInt |- _ =>
        inversion Ha; inversion Hb; subst end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + simpl. cond IHe a Ea.
      match goal with Ha : has_type _ _ TBool |- _ => inversion Ha as [| b' | | | |]; subst end.
      destruct b'.
      * eapply sound_mono.
        { eapply IHe; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        fin. eauto with ext.
      * simpl. split; [auto | split; [auto | constructor]].
    + simpl. cond IHe a Ea.
      match goal with Ha : has_type _ _ TBool |- _ => inversion Ha as [| b' | | | |]; subst end.
      destruct b'.
      * simpl. split; [auto | split; [auto | constructor]].
      * eapply sound_mono.
        { eapply IHe; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        fin. eauto with ext.
    + simpl. cond IHe c Ec.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | |]; subst end.
      destruct b'; (eapply sound_mono;
        [eapply IHe; eauto with ext; apply narrow_ok_app; [eapply cond_facts; eauto | auto] |]);
        fin; eauto with ext.
    + simpl. step IHa.
      eapply sound_mono; [eapply IHc; eauto |].
      fin. eauto with ext.
    + simpl. step IHa. rewrite H.
      match goal with Hvs : Forall2 (has_type _) _ (cfields k) |- _ =>
        rewrite (proj2 (Nat.eqb_eq _ _) (Forall2_length Hvs)) end.
      simpl. match goal with Hh1 : heap_ok _ ?h1, Hvs : Forall2 (has_type _) ?vs _ |- _ =>
        destruct (alloc_ok cl h1 c k vs Hh1 H Hvs) as (? & ? & ?) end.
      eauto with ext.
    + simpl. step IHe.
      eapply sound_bind; [eapply read_field_ok; eauto |]. intros vf Hvf. simpl. eauto with ext.
    + simpl. step IHe.
      match goal with Ha : has_type _ _ (TOptional _) |- _ => inversion Ha; subst end;
        simpl; split; auto; split; auto; constructor.
    + simpl. step IHe.
      match goal with Ha : has_type _ _ (TOptional _) |- _ => inversion Ha; subst end;
        simpl; auto.
      split; auto; split; auto; constructor; auto.
  - (* argument lists *)
    intros locals n st h es ts Hts Hh Hst Hn. destruct Hts as [| e t es ts He Hes]; simpl.
    + eauto with ext.
    + step IHe. step IHa. eauto with ext.
      simpl. split; auto. split; eauto with ext.
  - (* statements *)
    intros locals ret lp n st h s n' a Hs Hh Hst Hn. destruct Hs; simpl.
    + step IHe. simpl. split; auto. split; auto. split; [| split; [| auto]].
      * eapply store_ok_update; eauto using has_type_sub with ext.
      * eapply narrow_ok_assign; eauto.
    + step IHe. step IHe. eauto with ext.
      eapply sound_bind; [eapply write_field_ok; eauto with ext |].
      intros h3 (Hh3 & Htg). simpl. rewrite Htg.
      split; auto. split; [eauto with ext | split; [eauto with ext | auto]].
    + step IHe. simpl. split; auto. split; auto. split; eauto with ext.
    + cond IHe c Ec.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | |]; subst end.
      destruct b'.
      * eapply sound_mono.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros r Hr. eapply if_then_ok; eauto.
      * eapply sound_mono.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros r Hr. eapply if_else_ok; eauto.
    + assert (Hinv : narrow_ok inv st) by (eapply narrow_ok_incl; eauto).
      cond IHe c Ec.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | |]; subst end.
      destruct b'.
      * eapply sound_bind.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros [st' h' | st' h' | st' h' | v h'] Hr; simpl in Hr |- *.
        -- destruct Hr as (? & ? & ? & Hnb & Hab). subst ab.
           destruct H2 as [H2 | H2]; [discriminate |].
           eapply sound_mono.
           { apply (IHs locals ret lp inv st' h' (While c body) inv false);
               [eapply WT_While; eauto using incl_refl | auto | auto | eapply narrow_ok_incl; eauto]. }
           intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
        -- destruct Hr as (? & ? & ? & lc & lb & Hl & Hlb). injection Hl as <- <-.
           intuition eauto with ext.
        -- destruct Hr as (? & ? & ? & lc & lb & Hl & Hlc). injection Hl as <- <-.
           eapply sound_mono.
           { apply (IHs locals ret lp inv st' h' (While c body) inv false);
               [eapply WT_While; eauto using incl_refl | auto | auto | auto]. }
           intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
        -- intuition eauto with ext.
      * simpl. intuition eauto with ext.
    + simpl. split; auto. split; auto with ext. eapply has_type_sub; [constructor | auto].
    + step IHe. simpl. eauto with ext.
    + simpl. intuition auto with ext. exists lc, lb. split; auto. eapply narrow_ok_incl; eauto.
    + simpl. intuition auto with ext. exists lc, lb. split; auto. eapply narrow_ok_incl; eauto.
    + simpl. intuition auto with ext.
  - (* statement lists *)
    intros locals ret lp n st h ss n' a Hss Hh Hst Hn.
    destruct Hss as [| lp' n0 s ss n1 n2 a1 a2 Hs Hss']; simpl.
    + intuition auto with ext.
    + eapply sound_bind. { eapply IHs; eauto. }
      intros [st' h' | st' h' | st' h' | v h'] Hr; simpl in Hr |- *.
      * destruct Hr as (? & ? & ? & ? & Ha1). subst. simpl.
        eapply sound_mono; [eapply IHss; eauto |].
        intros r Hr. eapply result_ok_ext; [| exact Hr]. auto.
      * exact Hr.
      * exact Hr.
      * exact Hr.
  - (* calls *)
    intros f ps r vs h Hf Hh Hvs. simpl.
    destruct (sigs_nth p f ps r Hf) as (fn & Hfn & Hps & Hr). rewrite Hfn.
    assert (Hlen : Nat.eqb (length vs) (length (fparams fn)) = true).
    { apply Nat.eqb_eq. rewrite Hps. eapply Forall2_length; eauto. }
    rewrite Hlen.
    assert (Hwt : wt_func cl sg fn).
    { eapply Forall_forall; [exact Hp | eapply nth_error_In; eauto]. }
    destruct Hwt as (n & a & Hbody & Hend).
    eapply sound_bind.
    { eapply IHss; [exact Hbody | exact Hh | apply store_ok_frame; congruence | apply narrow_ok_nil]. }
    intros [st' h' | st' h' | st' h' | v h'] Hres; simpl in Hres |- *.
    + destruct Hres as (? & ? & _ & _ & Ha). subst a. destruct Hend as [Hend | Hend]; [discriminate |].
      split; auto. split; auto. rewrite <- Hr. eapply has_type_sub; [constructor | exact Hend].
    + destruct Hres as (_ & _ & _ & lc & lb & Hl & _). discriminate.
    + destruct Hres as (_ & _ & _ & lc & lb & Hl & _). discriminate.
    + rewrite <- Hr. exact Hres.
Qed.

(** The headline result: running a function of a well-typed program, from a well-typed heap,
    on arguments of its parameter types never gets stuck, and what it returns has its return
    type. *)
Corollary call_never_stuck fuel f fn vs h :
  nth_error (funcs p) f = Some fn ->
  heap_ok cl h ->
  Forall2 (has_type (tags h)) vs (fparams fn) ->
  sound (val_ok h (fret fn)) (call p fuel f vs h).
Proof.
  intros Hf Hh Hvs. destruct (soundness fuel) as (_ & _ & _ & _ & Hc).
  eapply Hc; eauto. unfold sigs. rewrite nth_error_map, Hf. reflexivity.
Qed.

End Soundness.
