(** * Type soundness of the core HIR

    A well-typed program never gets [Stuck], however much fuel it is given, and every value it
    computes has the type the rules gave it. Raising an exception and running out of fuel are
    allowed outcomes. *)

From Stdlib Require Import ZArith List Bool Lia.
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

(** How a statement may end, given its judgement. *)
Definition result_ok (locals : list ty) (ret : ty) (loop abrupt : bool) (r : result) : Prop :=
  match r with
  | RNormal st => store_ok locals st /\ abrupt = false
  | RBreak st | RContinue st => store_ok locals st /\ loop = true
  | RReturn v => has_type v ret
  end.

Lemma store_ok_update locals st x v t :
  store_ok locals st ->
  nth_error locals x = Some t ->
  has_type v t ->
  store_ok locals (update st x v).
Proof.
  unfold store_ok, update. intros Hst Hx Hv y w Hy.
  destruct (Nat.eqb y x) eqn:E.
  - apply Nat.eqb_eq in E. subst. inversion Hy. subst. eauto.
  - eauto.
Qed.

Lemma store_ok_empty locals : store_ok locals empty_store.
Proof. unfold store_ok, empty_store. discriminate. Qed.

Lemma store_ok_bind_args locals vs ps :
  Forall2 has_type vs ps ->
  forall i st,
    (forall k t, nth_error ps k = Some t -> nth_error locals (i + k) = Some t) ->
    store_ok locals st ->
    store_ok locals (bind_args i vs st).
Proof.
  induction 1 as [| v t vs ps Hv _ IH]; intros i st Hps Hst; simpl.
  - exact Hst.
  - apply IH.
    + intros k t' Hk. rewrite Nat.add_succ_comm. apply (Hps (S k)). exact Hk.
    + apply store_ok_update with (t := t); auto.
      specialize (Hps 0 t eq_refl). rewrite Nat.add_0_r in Hps. exact Hps.
Qed.

Lemma store_ok_frame (f : func) vs :
  Forall2 has_type vs (fparams f) ->
  store_ok (flocals f) (bind_args 0 vs empty_store).
Proof.
  intros H. apply store_ok_bind_args with (ps := fparams f); auto using store_ok_empty.
  intros k t Hk. simpl. unfold flocals. rewrite nth_error_app1; auto.
  apply nth_error_Some. congruence.
Qed.

Lemma sound_arith op a b : sound (fun v => has_type v TInt) (eval_arith op a b).
Proof. destruct op; simpl; try destruct (Z.eqb b 0); simpl; constructor. Qed.

Lemma sigs_nth p f ps r :
  nth_error (sigs p) f = Some (ps, r) ->
  exists fn, nth_error p f = Some fn /\ fparams fn = ps /\ fret fn = r.
Proof.
  unfold sigs. rewrite nth_error_map. destruct (nth_error p f) as [fn |]; simpl; intro H.
  - inversion H. eauto.
  - discriminate.
Qed.

Section Soundness.

Variable p : program.
Hypothesis Hp : wt_program p.

Definition expr_sound fuel := forall locals st e t,
  wt_expr (sigs p) locals e t -> store_ok locals st ->
  sound (fun v => has_type v t) (eval_expr p fuel st e).

Definition args_sound fuel := forall locals st es ts,
  Forall2 (wt_expr (sigs p) locals) es ts -> store_ok locals st ->
  sound (fun vs => Forall2 has_type vs ts) (eval_args p fuel st es).

Definition stmt_sound fuel := forall locals ret loop st s a,
  wt_stmt (sigs p) locals ret loop s a -> store_ok locals st ->
  sound (result_ok locals ret loop a) (exec_stmt p fuel st s).

Definition stmts_sound fuel := forall locals ret loop st ss a,
  wt_stmts (sigs p) locals ret loop ss a -> store_ok locals st ->
  sound (result_ok locals ret loop a) (exec_stmts p fuel st ss).

Definition call_sound fuel := forall f ps r vs,
  nth_error (sigs p) f = Some (ps, r) -> Forall2 has_type vs ps ->
  sound (fun v => has_type v r) (call p fuel f vs).

Theorem soundness : forall fuel,
  expr_sound fuel /\ args_sound fuel /\ stmt_sound fuel /\ stmts_sound fuel /\ call_sound fuel.
Proof.
  unfold expr_sound, args_sound, stmt_sound, stmts_sound, call_sound.
  induction fuel as [| fuel IH].
  { repeat split; repeat intro; exact I. }
  destruct IH as (IHe & IHa & IHs & IHss & IHc).
  repeat split.
  - (* expressions *)
    intros locals st e t Ht Hst. destruct Ht; simpl.
    + constructor.
    + constructor.
    + constructor.
    + destruct (st x) as [v |] eqn:E; simpl; auto.
      destruct (Hst x v E) as (t' & Ht' & Hv). congruence.
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      eapply sound_bind. { eapply IHe; eauto. } intros vb Hb.
      inversion Ha. inversion Hb. apply sound_arith.
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      inversion Ha. constructor.
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      inversion Ha. constructor.
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      eapply sound_bind. { eapply IHe; eauto. } intros vb Hb.
      inversion Ha. inversion Hb. constructor.
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      inversion Ha as [| b' |]. destruct b'; [eapply IHe; eauto | constructor].
    + eapply sound_bind. { eapply IHe; eauto. } intros va Ha.
      inversion Ha as [| b' |]. destruct b'; [constructor | eapply IHe; eauto].
    + eapply sound_bind. { eapply IHe; eauto. } intros vc Hc.
      inversion Hc as [| b' |]. destruct b'; eapply IHe; eauto.
    + eapply sound_bind. { eapply IHa; eauto. } intros vs Hvs.
      eapply IHc; eauto.
  - (* argument lists *)
    intros locals st es ts Hts Hst. destruct Hts as [| e t es ts He Hes]; simpl.
    + constructor.
    + eapply sound_bind. { eapply IHe; eauto. } intros v Hv.
      eapply sound_bind. { eapply IHa; eauto. } intros vs Hvs.
      simpl. constructor; auto.
  - (* statements *)
    intros locals ret loop st s a Hs Hst. destruct Hs; simpl.
    + eapply sound_bind. { eapply IHe; eauto. } intros v Hv.
      simpl. split; auto. eapply store_ok_update; eauto.
    + eapply sound_bind. { eapply IHe; eauto. } intros v Hv.
      simpl. auto.
    + eapply sound_bind. { eapply IHe; eauto. } intros vc Hc.
      inversion Hc as [| b' |]. subst.
      destruct b'; (eapply sound_mono; [eapply IHss; eauto |]);
        intros [st' | st' | st' | v] Hr; simpl in *; intuition; subst;
        auto using andb_false_l, andb_false_r.
    + eapply sound_bind. { eapply IHe; eauto. } intros vc Hc.
      inversion Hc as [| b' |]. subst. destruct b'.
      * eapply sound_bind. { eapply IHss; eauto. }
        intros [st' | st' | st' | v] Hr; simpl in Hr |- *.
        -- eapply IHs; [econstructor; eauto | tauto].
        -- tauto.
        -- eapply IHs; [econstructor; eauto | tauto].
        -- exact Hr.
      * simpl. auto.
    + simpl. subst. constructor.
    + eapply sound_bind. { eapply IHe; eauto. } intros v Hv. simpl. exact Hv.
    + simpl. auto.
    + simpl. auto.
    + simpl. auto.
  - (* statement lists *)
    intros locals ret loop st ss a Hss Hst. destruct Hss as [| loop' s ss a1 a2 Hs Hss']; simpl.
    + auto.
    + eapply sound_bind. { eapply IHs; eauto. }
      intros [st' | st' | st' | v] Hr; simpl in Hr |- *.
      * destruct Hr as [Hst' Ha1]. subst. simpl.
        eapply IHss; eauto.
      * exact Hr.
      * exact Hr.
      * exact Hr.
  - (* calls *)
    intros f ps r vs Hf Hvs. simpl.
    destruct (sigs_nth p f ps r Hf) as (fn & Hfn & Hps & Hr). rewrite Hfn.
    assert (Hlen : Nat.eqb (length vs) (length (fparams fn)) = true).
    { apply Nat.eqb_eq. rewrite Hps. eapply Forall2_length; eauto. }
    rewrite Hlen.
    assert (Hwt : wt_func (sigs p) fn).
    { eapply Forall_forall; [exact Hp | eapply nth_error_In; eauto]. }
    destruct Hwt as (a & Hbody & Hend).
    eapply sound_bind.
    { eapply IHss; [exact Hbody | apply store_ok_frame; congruence]. }
    intros [st' | st' | st' | v] Hres; simpl in Hres |- *.
    + destruct Hres as [_ Ha]. subst a. destruct Hend as [Hend | Hend]; [discriminate |].
      rewrite <- Hr, Hend. constructor.
    + destruct Hres as [_ Hl]. discriminate.
    + destruct Hres as [_ Hl]. discriminate.
    + rewrite <- Hr. exact Hres.
Qed.

(** The headline result: running a function of a well-typed program on arguments of its
    parameter types never gets stuck, and what it returns has its return type. *)
Corollary call_never_stuck fuel f fn vs :
  nth_error p f = Some fn ->
  Forall2 has_type vs (fparams fn) ->
  sound (fun v => has_type v (fret fn)) (call p fuel f vs).
Proof.
  intros Hf Hvs. destruct (soundness fuel) as (_ & _ & _ & _ & Hc).
  eapply Hc; eauto. unfold sigs. rewrite nth_error_map, Hf. reflexivity.
Qed.

End Soundness.
