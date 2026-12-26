(* SPDX-License-Identifier: MIT *)
(** * Type soundness of the HIR slice

    A well-typed program never gets [Stuck], however much fuel it is given, and every value it
    computes has the type the rules gave it. Raising an exception and running out of fuel are
    allowed outcomes; an exception leaves a well-typed heap, so a handler can go on from it. The
    heap stays well typed throughout and only grows. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics Typing.
Import ListNotations.

(** [o] is not [Stuck], a value it gives satisfies [P], and the heap an exception leaves
    satisfies [R]. *)
Definition sound {A : Type} (R : heap -> Prop) (P : A -> Prop) (o : outcome A) : Prop :=
  match o with
  | Ok a => P a
  | Exn _ h => R h
  | Halt _ _ | Timeout => True
  | Stuck => False
  end.

Lemma sound_bind {A B : Type} R (P : A -> Prop) (Q : B -> Prop) o k :
  sound R P o -> (forall a, P a -> sound R Q (k a)) -> sound R Q (bind o k).
Proof. destruct o; simpl; auto. Qed.

(** The same, keeping the equation (for [cond_facts]). *)
Lemma sound_bind_eq {A B : Type} R (P : A -> Prop) (Q : B -> Prop) o k :
  sound R P o -> (forall a, o = Ok a -> P a -> sound R Q (k a)) -> sound R Q (bind o k).
Proof. destruct o; simpl; auto. Qed.

(** In a statement: an expression's exception becomes the statement's [RRaise]. *)
Lemma sound_bind_s {A : Type} (RS : heap -> Prop) R (P : A -> Prop) (Q : result -> Prop) st o k :
  sound RS P o -> (forall x h, RS h -> Q (RRaise x st h)) ->
  (forall a, o = Ok a -> P a -> sound R Q (k a)) -> sound R Q (bind_s st o k).
Proof. destruct o; simpl; auto. Qed.

Lemma sound_mono {A : Type} R (P Q : A -> Prop) o :
  sound R P o -> (forall a, P a -> Q a) -> sound R Q o.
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
Proof.
  intros He H. induction H using has_type_ind'; econstructor; eauto using nth_error_extends.
Qed.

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
Proof.
  intros Hv Hs. revert v Hv. revert t t' Hs. fix IH 3. intros t t' Hs v Hv.
  destruct Hs as [t | c | c | t ts Hi | ts ts' Hi | c ts H1 H2 | t | t u ts Hi Hs | ts u Hf | ts us Hf].
  - exact Hv.
  - inversion Hv; subst. constructor. assumption.
  - inversion Hv; subst. constructor.
  - eapply HT_Union; eassumption.
  - inversion Hv; subst. eapply HT_Union; eauto.
  - inversion Hv; subst; [eapply HT_Union; [exact H2 | constructor] | eapply HT_Union; [exact H1 | constructor; assumption]].
  - eapply HT_Any. exact Hv.
  - eapply HT_Union; [exact Hi | exact (IH _ _ Hs v Hv)].
  - inversion Hv as [| | | | | | | | | | v' t ts' Hi Ht | | |]; subst. clear Hv.
    induction Hf as [| t' ts Ht' Hf IHf]; [contradiction |].
    destruct Hi as [<- | Hi]; [exact (IH _ _ Ht' v Ht) | exact (IHf Hi)].
  - inversion Hv as [| | | | | | | | | vs ts' Hvs | | | |]; subst. constructor. clear Hv.
    revert vs Hvs. induction Hf as [| t u ts us Ht Hf IHf]; intros vs Hvs; inversion Hvs; subst; constructor.
    + eapply IH; eassumption.
    + apply IHf. assumption.
Qed.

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
  unfold store_ok. intros Hst Hx Hv y w Hy. rewrite sget_update in Hy.
  destruct (Nat.eqb y x) eqn:E.
  - apply Nat.eqb_eq in E. subst. inversion Hy. subst. eauto.
  - eauto.
Qed.

Lemma store_ok_empty tg locals : store_ok tg locals empty_store.
Proof. unfold store_ok. intros y w. rewrite sget_empty. discriminate. Qed.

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

Lemma kv_ok_ext tg tg' kt vt : extends tg tg' -> forall kvs, kv_ok tg kt vt kvs -> kv_ok tg' kt vt kvs.
Proof.
  intros He. fix IH 1. intros [| k [| v r]] H; simpl in *; auto.
  destruct H as (Hk & Hv & Hr). split; [eauto with ext | split; [eauto with ext | exact (IH r Hr)]].
Qed.

Lemma tags_alloc h o s : tags (alloc h o s) = tags h ++ [fst o].
Proof. unfold tags. rewrite olist_alloc, map_app. reflexivity. Qed.

Lemma tags_emit h vs : tags (emit h vs) = tags h.
Proof. reflexivity. Qed.

Lemma heap_ok_emit h vs : heap_ok cl h -> heap_ok cl (emit h vs).
Proof. intros H. exact H. Qed.

(** A new object, with values its class or list type takes. *)
Lemma alloc_obj_ok h o vs s :
  heap_ok cl h ->
  match o with
  | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags h)) vs (cfields k)
  | OList t => Forall (fun v => has_type (tags h) v t) vs
  | OMap kt vt => kv_ok (tags h) kt vt vs
  | _ => False
  end ->
  heap_ok cl (alloc h (o, vs) s) /\
  extends (tags h) (tags (alloc h (o, vs) s)) /\
  nth_error (tags (alloc h (o, vs) s)) (olen h) = Some o.
Proof.
  intros Hh Ho.
  assert (He : extends (tags h) (tags (alloc h (o, vs) s))).
  { rewrite tags_alloc. eexists. reflexivity. }
  assert (Hobj : forall o' vs', match o' with
      | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags h)) vs' (cfields k)
      | OList t => Forall (fun v => has_type (tags h) v t) vs'
      | OMap kt vt => kv_ok (tags h) kt vt vs'
      | _ => False
      end -> match o' with
      | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags (alloc h (o, vs) s))) vs' (cfields k)
      | OList t => Forall (fun v => has_type (tags (alloc h (o, vs) s)) v t) vs'
      | OMap kt vt => kv_ok (tags (alloc h (o, vs) s)) kt vt vs'
      | _ => False
      end).
  { intros [c | t | | | ? | | kt vt] vs' H; try contradiction.
    - destruct H as (k & Hk & Hf). eauto with ext.
    - eapply Forall_impl; [| exact H]. intros. eauto with ext.
    - eapply kv_ok_ext; [exact He | exact H]. }
  split; [| split; [exact He |]].
  - intros l o' vs' Hl. rewrite olist_alloc in Hl.
    destruct (Nat.lt_ge_cases l (length (olist h))) as [Hlt | Hge].
    + rewrite nth_error_app1 in Hl by exact Hlt. apply Hobj. exact (Hh l o' vs' Hl).
    + rewrite nth_error_app2 in Hl by exact Hge.
      destruct (l - length (olist h)) as [| n]; simpl in Hl.
      * inversion Hl. subst. apply Hobj. exact Ho.
      * destruct n; discriminate.
  - rewrite tags_alloc, <- olen_spec. rewrite nth_error_app2; unfold tags; rewrite length_map; auto.
    rewrite Nat.sub_diag. reflexivity.
Qed.

Lemma alloc_ok h c k vs s :
  heap_ok cl h ->
  nth_error cl c = Some k ->
  Forall2 (has_type (tags h)) vs (cfields k) ->
  heap_ok cl (alloc h (OClass c, vs) s) /\
  extends (tags h) (tags (alloc h (OClass c, vs) s)) /\
  has_type (tags (alloc h (OClass c, vs) s)) (VRef (olen h)) (TClass c).
Proof.
  intros Hh Hc Hvs. destruct (alloc_obj_ok h (OClass c) vs s Hh (ex_intro _ k (conj Hc Hvs))) as (H1 & H2 & H3).
  split; [exact H1 | split; [exact H2 | constructor; exact H3]].
Qed.

Lemma alloc_list_ok h t vs :
  heap_ok cl h ->
  Forall (fun v => has_type (tags h) v t) vs ->
  heap_ok cl (alloc h (OList t, vs) None) /\
  extends (tags h) (tags (alloc h (OList t, vs) None)) /\
  has_type (tags (alloc h (OList t, vs) None)) (VRef (olen h)) (TList t).
Proof.
  intros Hh Hvs. destruct (alloc_obj_ok h (OList t) vs None Hh Hvs) as (H1 & H2 & H3).
  split; [exact H1 | split; [exact H2 | constructor; exact H3]].
Qed.

Lemma tags_lookup h l o :
  nth_error (tags h) l = Some o -> exists vs, nth_error (olist h) l = Some (o, vs).
Proof.
  unfold tags. revert l. generalize (olist h) as os.
  induction os as [| [o' vs] os IH]; intros [| l] H; simpl in *; try discriminate.
  - inversion H. subst. eauto.
  - auto.
Qed.

Lemma has_type_union_inv tg v ts : has_type tg v (TUnion ts) -> exists u, In u ts /\ has_type tg v u.
Proof. intro H. inversion H; subst; eauto. Qed.

Lemma classes_of_has_type tg v t ds :
  has_type tg v t -> classes_of t = Some ds ->
  exists l d, v = VRef l /\ nth_error tg l = Some (OClass d) /\ In d ds.
Proof.
  intros Hv Hc. destruct t; simpl in Hc; try discriminate.
  - injection Hc as <-. inversion Hv. subst.
    match goal with H : nth_error tg ?l = Some (OClass ?d) |- _ =>
      exists l, d; split; [reflexivity | split; [exact H | left; reflexivity]] end.
  - apply has_type_union_inv in Hv as (u & Hi & Hu). revert ds Hc.
    match type of Hi with In _ ?l0 => induction l0 as [| u0 ts IH] end; intros ds Hc; [destruct Hi |].
    simpl in Hc. destruct u0; try discriminate.
    destruct (fold_right _ (Some []) ts) as [ds' |] eqn:E; try discriminate.
    injection Hc as <-. destruct Hi as [<- | Hi].
    + inversion Hu. subst.
      match goal with H : nth_error tg ?l = Some (OClass ?d) |- _ =>
        exists l, d; split; [reflexivity | split; [exact H | left; reflexivity]] end.
    + destruct (IH Hi ds' eq_refl) as (l' & d & -> & Hl & Hd).
      exists l', d. split; [reflexivity | split; [exact Hl | right; exact Hd]].
Qed.

Lemma read_field_ok R h vo c i t :
  heap_ok cl h ->
  has_type (tags h) vo (TClass c) ->
  field_ty cl c i = Some t ->
  sound R (fun v => has_type (tags h) v t) (read_field h vo i).
Proof.
  intros Hh Hvo Hf. inversion Hvo as [| | | | | l c' Hl | | | | | | | |]. subst. simpl.
  destruct (tags_lookup h l (OClass c) Hl) as (vs & Hobj). rewrite oget_spec, Hobj.
  destruct (Hh l (OClass c) vs Hobj) as (k & Hk & Hvs).
  unfold field_ty in Hf. rewrite Hk in Hf.
  destruct (Forall2_nth_error_r _ _ _ _ _ Hvs Hf) as (v & Hv & Ht). rewrite Hv. exact Ht.
Qed.

(** Replacing object [l]'s values by others its type takes keeps the heap well typed (stored as
    the heap keeps them, and as an [obj]). *)
Lemma heap_ok_store h l o vs w :
  heap_ok cl h -> nth_error (olist h) l = Some (o, vs) ->
  match o with
  | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags h)) (vlist w) (cfields k)
  | OList t => Forall (fun v => has_type (tags h) v t) (vlist w)
  | OMap kt vt => kv_ok (tags h) kt vt (vlist w)
  | _ => False
  end ->
  heap_ok cl (mkheap (vset (ostore h) l (o, w)) (out h) (sites h) (gs h) (cur h)) /\
  tags (mkheap (vset (ostore h) l (o, w)) (out h) (sites h) (gs h) (cur h)) = tags h.
Proof.
  intros Hh Hl Ho.
  assert (Hlen : l < length (olist h)). { apply nth_error_Some. congruence. }
  assert (Htags : tags (mkheap (vset (ostore h) l (o, w)) (out h) (sites h) (gs h) (cur h)) = tags h).
  { unfold tags. rewrite olist_store, map_set_nth. simpl. apply set_nth_same.
    change o with (fst (o, vs)). apply map_nth_error. exact Hl. }
  split; [| exact Htags].
  intros l' o' vs'' Hl'. rewrite Htags. rewrite olist_store in Hl'.
  rewrite nth_error_set_nth in Hl' by exact Hlen.
  destruct (Nat.eqb l' l) eqn:E.
  - inversion Hl'. subst. exact Ho.
  - exact (Hh l' o' vs'' Hl').
Qed.

Lemma heap_ok_set h l o vs vs' :
  heap_ok cl h -> nth_error (olist h) l = Some (o, vs) ->
  match o with
  | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags h)) vs' (cfields k)
  | OList t => Forall (fun v => has_type (tags h) v t) vs'
  | OMap kt vt => kv_ok (tags h) kt vt vs'
  | _ => False
  end ->
  heap_ok cl (mkheap (oset h l (o, vs')) (out h) (sites h) (gs h) (cur h)) /\
  tags (mkheap (oset h l (o, vs')) (out h) (sites h) (gs h) (cur h)) = tags h.
Proof.
  intros Hh Hl Ho. unfold oset, osobj; simpl. apply (heap_ok_store h l o vs); auto. rewrite vlist_of_list. exact Ho.
Qed.

Lemma write_field_ok R h vo c i t v :
  heap_ok cl h ->
  has_type (tags h) vo (TClass c) ->
  field_ty cl c i = Some t ->
  has_type (tags h) v t ->
  sound R (fun h' => heap_ok cl h' /\ tags h' = tags h) (write_field h vo i v).
Proof.
  intros Hh Hvo Hf Hv. inversion Hvo as [| | | | | l c' Hl | | | | | | | |]. subst. simpl.
  destruct (tags_lookup h l (OClass c) Hl) as (vs & Hobj). rewrite oget_spec, Hobj.
  destruct (Hh l (OClass c) vs Hobj) as (k & Hk & Hvs).
  unfold field_ty in Hf. rewrite Hk in Hf.
  destruct (Forall2_nth_error_r _ _ _ _ _ Hvs Hf) as (v0 & Hv0 & _).
  assert (Hi : Nat.ltb i (length vs) = true).
  { apply Nat.ltb_lt. apply nth_error_Some. congruence. }
  rewrite Hi. simpl.
  apply (heap_ok_set h l (OClass c) vs (set_nth vs i v) Hh Hobj).
  exists k. split; auto. eapply Forall2_set_nth; eauto.
Qed.

(** A list's object: its elements, of its type. *)
Lemma list_lookup h l t :
  heap_ok cl h -> nth_error (tags h) l = Some (OList t) ->
  exists vs, nth_error (olist h) l = Some (OList t, vs) /\ Forall (fun v => has_type (tags h) v t) vs.
Proof.
  intros Hh Hl. destruct (tags_lookup h l (OList t) Hl) as (vs & Hobj).
  exists vs. split; [exact Hobj | exact (Hh l (OList t) vs Hobj)].
Qed.

Lemma Forall_Forall2_repeat {A B : Type} (R : A -> B -> Prop) l b :
  Forall (fun a => R a b) l -> Forall2 R l (repeat b (length l)).
Proof. induction 1; simpl; constructor; auto. Qed.

Lemma Forall2_repeat_Forall {A B : Type} (R : A -> B -> Prop) l b n :
  Forall2 R l (repeat b n) -> Forall (fun a => R a b) l.
Proof.
  revert n. induction l as [| a l IH]; intros [| n] H; inversion H; subst; constructor; eauto.
Qed.

Lemma Forall_nth_error {A : Type} (P : A -> Prop) l i a :
  Forall P l -> nth_error l i = Some a -> P a.
Proof. intros H Hi. rewrite Forall_forall in H. apply H. eapply nth_error_In. exact Hi. Qed.

Lemma Forall_set_nth {A : Type} (P : A -> Prop) l i a :
  Forall P l -> P a -> Forall P (set_nth l i a).
Proof. intros H Ha. revert i. induction H as [| x l Hx Hl IH]; intros [| i]; simpl; constructor; auto. Qed.

Lemma norm_index_lt n len i : norm_index n len = Some i -> i < len.
Proof.
  unfold norm_index. destruct (Z.leb 0 _ && Z.ltb _ _) eqn:E; try discriminate.
  intro H. inversion H. subst. apply andb_true_iff in E as [E1 E2].
  apply Z.leb_le in E1. apply Z.ltb_lt in E2. lia.
Qed.

Lemma list_lookup_store h l t :
  heap_ok cl h -> nth_error (tags h) l = Some (OList t) ->
  exists w, vget (ostore h) l = Some (OList t, w) /\ nth_error (olist h) l = Some (OList t, vlist w) /\
            Forall (fun v => has_type (tags h) v t) (vlist w).
Proof.
  intros Hh Hl. destruct (list_lookup h l t Hh Hl) as (vs & Hobj & Hvs).
  destruct (vget (ostore h) l) as [[t' w] |] eqn:E.
  - pose proof (oget_store h l t' w E) as H. rewrite Hobj in H. injection H as Ht Hv. subst t' vs. eauto.
  - apply oget_store_none in E. congruence.
Qed.

Lemma list_get_ok (R : heap -> Prop) h vo n t :
  R h -> heap_ok cl h -> has_type (tags h) vo (TList t) ->
  sound R (fun v => has_type (tags h) v t) (list_get h vo n).
Proof.
  intros Hr Hh Hvo. inversion Hvo as [| | | | | | | | l t' Hl | | | | |]. subst. simpl.
  destruct (list_lookup_store h l t Hh Hl) as (w & Ew & Hobj & Hvs). rewrite Ew, <- vlen_spec.
  destruct (norm_index n (length (vlist w))) as [i |] eqn:Hi; simpl; auto.
  rewrite vget_spec. destruct (nth_error (vlist w) i) eqn:Hv; simpl.
  - exact (Forall_nth_error _ _ _ _ Hvs Hv).
  - apply nth_error_None in Hv. apply norm_index_lt in Hi. lia.
Qed.

Lemma list_set_ok (R : heap -> Prop) h vo n t v :
  R h -> heap_ok cl h -> has_type (tags h) vo (TList t) -> has_type (tags h) v t ->
  sound R (fun h' => heap_ok cl h' /\ tags h' = tags h) (list_set h vo n v).
Proof.
  intros Hr Hh Hvo Hv. inversion Hvo as [| | | | | | | | l t' Hl | | | | |]. subst. simpl.
  destruct (list_lookup_store h l t Hh Hl) as (w & Ew & Hobj & Hvs). rewrite Ew, <- vlen_spec.
  destruct (norm_index n (length (vlist w))) as [i |] eqn:Hi; simpl; auto.
  apply (heap_ok_store h l (OList t) (vlist w) (vset w i v) Hh Hobj).
  rewrite vlist_set. apply Forall_set_nth; auto.
Qed.

Lemma list_append_ok (R : heap -> Prop) h vo t v :
  heap_ok cl h -> has_type (tags h) vo (TList t) -> has_type (tags h) v t ->
  sound R (fun h' => heap_ok cl h' /\ tags h' = tags h) (list_append h vo v).
Proof.
  intros Hh Hvo Hv. inversion Hvo as [| | | | | | | | l t' Hl | | | | |]. subst. simpl.
  destruct (list_lookup_store h l t Hh Hl) as (w & Ew & Hobj & Hvs). rewrite Ew. simpl.
  apply (heap_ok_store h l (OList t) (vlist w) (vpush w v) Hh Hobj).
  rewrite vlist_push. apply Forall_app. split; auto.
Qed.

(** *** The checked slice's dicts *)

Lemma kv_ok_kput tg kt vt k v : has_type tg k kt -> has_type tg v vt ->
  forall kvs, kv_ok tg kt vt kvs -> kv_ok tg kt vt (kput k v kvs).
Proof.
  intros Hk Hv. fix IH 1. intros [| k' [| v' r]] H; simpl in *.
  - repeat split; auto.
  - contradiction.
  - destruct H as (Hk' & Hv' & Hr). destruct (key_eqb k k'); simpl; repeat split; auto.
Qed.

Lemma kv_ok_kget tg kt vt k : forall kvs v, kv_ok tg kt vt kvs -> kget k kvs = Some v -> has_type tg v vt.
Proof.
  fix IH 1. intros [| k' [| v' r]] v H E; simpl in *; try discriminate; try contradiction.
  destruct H as (_ & Hv' & Hr). destruct (key_eqb k k'); [injection E as <-; exact Hv' | exact (IH r v Hr E)].
Qed.

Lemma alt_length a b m : length (alt a b m) = m.
Proof. revert a b. induction m; intros; simpl; auto. Qed.

Lemma kv_ok_kkeys tg kt vt : forall kvs, kv_ok tg kt vt kvs -> Forall (fun v => has_type tg v kt) (kkeys kvs).
Proof.
  fix IH 1. intros [| k [| v r]] H; simpl in *; [constructor | contradiction |].
  destruct H as (Hk & _ & Hr). constructor; [exact Hk | exact (IH r Hr)].
Qed.

Lemma kv_ok_kbuild tg kt vt : forall vs acc, kv_ok tg kt vt acc ->
  Forall2 (has_type tg) vs (alt kt vt (length vs)) -> kv_ok tg kt vt (kbuild acc vs).
Proof.
  fix IH 1. intros [| k [| v r]] acc Ha Hf; simpl in *; auto.
  inversion Hf as [| ? ? ? ? Hk Hf']; subst. inversion Hf' as [| ? ? ? ? Hv Hr]; subst.
  apply IH; [apply kv_ok_kput; auto | exact Hr].
Qed.

Lemma dict_lookup h l kt vt : heap_ok cl h -> nth_error (tags h) l = Some (OMap kt vt) ->
  exists kvs, nth_error (olist h) l = Some (OMap kt vt, kvs) /\ kv_ok (tags h) kt vt kvs.
Proof.
  intros Hh Hl. destruct (tags_lookup h l _ Hl) as (vs & Hobj).
  exists vs. split; [exact Hobj | exact (Hh l _ vs Hobj)].
Qed.

Lemma list_next_ok h vo n t v :
  heap_ok cl h -> has_type (tags h) vo (TList t) -> list_next h vo n = Some v -> has_type (tags h) v t.
Proof.
  intros Hh Hvo E. inversion Hvo as [| | | | | | | | l t' Hl | | | | |]. subst. simpl in E.
  destruct (list_lookup_store h l t Hh Hl) as (w & Ew & Hobj & Hvs). rewrite Ew in E.
  destruct (Z.leb 0 n); try discriminate. rewrite vget_spec in E. exact (Forall_nth_error _ _ _ _ Hvs E).
Qed.

End Objects.

Lemma sound_arith (R : heap -> Prop) h op a b :
  R h -> sound R (fun v => has_type [] v TInt) (eval_arith h op a b).
Proof.
  intro Hr. destruct op; simpl;
    repeat match goal with |- context [if ?c then _ else _] => destruct c end; simpl; auto; constructor.
Qed.

(** A value of a type [print] and an f-string take has a text. *)
Lemma texts_ok tg vs ts :
  Forall2 (has_type tg) vs ts -> Forall printable ts -> exists ss, texts vs = Some ss.
Proof.
  induction 1 as [| v t vs ts Hv _ IH]; intro Hp; simpl.
  - eauto.
  - inversion Hp as [| ? ? Ht Hps]. subst. destruct (IH Hps) as (ss & E). rewrite E.
    destruct Ht as [-> | [-> | [-> | ->]]]; inversion Hv; subst; simpl;
      try destruct b; eauto.
Qed.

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
Proof. intros f []. Qed.

Lemma narrow_ok_app a b st : narrow_ok a st -> narrow_ok b st -> narrow_ok (a ++ b) st.
Proof. intros Ha Hb x Hx. apply in_app_or in Hx as [Hx | Hx]; [apply Ha | apply Hb]; exact Hx. Qed.

Lemma narrow_ok_incl a b st : incl a b -> narrow_ok b st -> narrow_ok a st.
Proof. intros Hi Hb x Hx. apply Hb, Hi, Hx. Qed.

Lemma kind_ok_store n st x v : narrow_ok n st -> st x = Some v -> kind_ok n x (vkind v) = true.
Proof.
  intros Hn E. apply forallb_forall. intros f Hf. specialize (Hn f Hf).
  destruct f as [y k | y k]; destruct (Nat.eqb_spec y x) as [-> | Hne]; simpl; auto;
    destruct Hn as (w & Ew & Hw); rewrite E in Ew; injection Ew as <-.
  - apply kind_eqb_eq. exact Hw.
  - destruct (kind_eqb (vkind v) k) eqn:C; auto. apply kind_eqb_eq in C. contradiction.
Qed.

Lemma narrow_ok_bound n st f : narrow_ok n st -> In f n -> exists v, st (fact_local f) = Some v.
Proof. intros Hn Hf. specialize (Hn f Hf). destruct f; destruct Hn as (v & E & _); eauto. Qed.

Lemma all_kinds_in k : In k all_kinds.
Proof. destruct k; simpl; tauto. Qed.

Lemma narrow_ok_entails n n' st : entails n n' -> narrow_ok n st -> narrow_ok n' st.
Proof.
  intros He Hn f Hf. pose proof (proj1 (Forall_forall _ _) He f Hf) as Hi. unfold implied in Hi.
  apply orb_true_iff in Hi as [Hi | Hi].
  - apply andb_true_iff in Hi as [Hb Hk]. apply existsb_exists in Hb as (g & Hg & Eg). apply Nat.eqb_eq in Eg.
    destruct (narrow_ok_bound _ _ _ Hn Hg) as (v & Ev). rewrite Eg in Ev.
    pose proof (proj1 (forallb_forall _ _) Hk (vkind v) (all_kinds_in _)) as H. cbv beta in H.
    rewrite (kind_ok_store _ _ _ _ Hn Ev) in H. simpl in H. rewrite andb_true_r in H.
    destruct f as [x k | x k]; simpl in *; rewrite Nat.eqb_refl in H; simpl in H; exists v; split; auto.
    + apply kind_eqb_eq. exact H.
    + intro C. rewrite C, (proj2 (kind_eqb_eq k k) eq_refl) in H. discriminate.
  - apply existsb_exists in Hi as (g & Hg & Hk). destruct (narrow_ok_bound _ _ _ Hn Hg) as (v & Ev).
    pose proof (proj1 (forallb_forall _ _) Hk (vkind v) (all_kinds_in _)) as H. cbv beta in H.
    rewrite (kind_ok_store _ _ _ _ Hn Ev) in H. discriminate.
Qed.

Lemma meet_l m n : incl (meet m n) m.
Proof. intros f Hf. apply filter_In in Hf as [Hf _]. exact Hf. Qed.

Lemma meet_r m n : incl (meet m n) n.
Proof.
  intros f Hf. apply filter_In in Hf as [_ Hf]. apply existsb_exists in Hf as (g & Hg & E).
  apply fact_eqb_eq in E. subst. exact Hg.
Qed.

Lemma narrow_ok_assign tg n st x v tx t :
  narrow_ok n st -> has_type tg v t -> narrow_ok (assign_narrow x tx t n) (update st x v).
Proof.
  unfold assign_narrow. intros Hn Hv f Hf. apply in_app_or in Hf as [Hf | Hf].
  1: assert (Ht : In f (shown x t)) by (destruct tx; simpl in Hf; try contradiction; exact Hf); clear Hf; rename Ht into Hf.
  - destruct t; simpl in Hf; try contradiction;
      try (match type of Hf with In _ (if forallb is_class ?l then _ else _) =>
             destruct (forallb is_class l) eqn:Hc; [| contradiction];
             inversion Hv; subst;
             match goal with Hi : In ?t0 l, Ht : has_type _ _ ?t0 |- _ =>
               pose proof (proj1 (forallb_forall _ _) Hc t0 Hi) as Hk; destruct t0; try discriminate Hk; clear Hv; rename Ht into Hv
             end
           end);
      destruct Hf as [<- | []]; simpl; rewrite sget_update, Nat.eqb_refl; inversion Hv; subst;
      eexists; (split; [reflexivity | first [reflexivity | discriminate]]).
  - unfold forget in Hf. apply filter_In in Hf as [Hf Hne]. apply negb_true_iff, Nat.eqb_neq in Hne.
    pose proof (Hn f Hf) as H. destruct f; simpl in *; rewrite sget_update;
      apply Nat.eqb_neq in Hne; rewrite Hne; exact H.
Qed.

Lemma narrow_ok_update_notin n st x v :
  Forall (fun f => fact_local f <> x) n -> narrow_ok n st -> narrow_ok n (update st x v).
Proof.
  intros Hx Hn f Hf. pose proof (Hn f Hf) as H.
  pose proof (proj1 (Forall_forall _ _) Hx f Hf) as Hne.
  destruct f; simpl in *; rewrite sget_update; apply Nat.eqb_neq in Hne; rewrite Hne; exact H.
Qed.

Lemma bind_ok {A B : Type} (o : outcome A) (k : A -> outcome B) r :
  bind o k = Ok r -> exists a, o = Ok a /\ k a = Ok r.
Proof. destruct o; simpl; try discriminate; eauto. Qed.

(** What a condition's value shows: evaluation leaves the frame alone, so the locals the
    condition tested are still not None. *)
Lemma cond_facts p opq : forall fuel st h c b h',
  eval_expr p opq fuel st h c = Ok (VBool b, h') -> narrow_ok (narrow b c) st.
Proof.
  induction fuel as [| fuel IH]; intros st h c b h' E; [discriminate |].
  destruct c; try (apply narrow_ok_nil; fail); simpl in E.
  - (* Not *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va; try discriminate.
    inversion E. subst. simpl. rewrite negb_involutive. eapply IH; eauto.
  - (* And *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va as [| [] | | | | | | |]; try discriminate.
    + simpl. destruct b.
      * apply narrow_ok_app; eapply IH; eauto.
      * eapply narrow_ok_incl; [apply meet_r | eapply IH; eauto].
    + inversion E. subst. eapply narrow_ok_incl; [apply meet_l | eapply IH; eauto].
  - (* Or *)
    apply bind_ok in E as ([va h1] & Ea & E). destruct va as [| [] | | | | | | |]; try discriminate.
    + inversion E. subst. eapply narrow_ok_incl; [apply meet_l | eapply IH; eauto].
    + simpl. destruct b.
      * eapply narrow_ok_incl; [apply meet_r | eapply IH; eauto].
      * apply narrow_ok_app; eapply IH; eauto.
  - (* IsNone *)
    destruct c; try (apply narrow_ok_nil; fail).
    apply bind_ok in E as ([va h1] & Ea & E).
    destruct fuel as [| fuel']; [discriminate |]. simpl in Ea.
    destruct (st x) as [v |] eqn:Sx; [| discriminate]. inversion Ea. subst.
    destruct va; destruct is_, b; simpl in E |- *; inversion E; subst;
      intros fct [<- | []]; simpl; eexists; (split; [eassumption | try reflexivity; discriminate]).
  - (* a kind test of a local *)
    destruct op; try (apply narrow_ok_nil; fail).
    destruct args as [| a [| a2 args]]; try (apply narrow_ok_nil; fail); [| destruct a; apply narrow_ok_nil].
    destruct a; try (apply narrow_ok_nil; fail).
    destruct fuel as [| f1]; [discriminate |]. simpl in E.
    destruct f1 as [| f2]; [discriminate |]. simpl in E.
    destruct (st x) as [v |] eqn:Sx; simpl in E; [| discriminate].
    injection E as Eb _. subst b.
    destruct (kind_eqb (vkind v) k) eqn:Ek; simpl; intros f [<- | []]; simpl; exists v; split; auto.
    + apply kind_eqb_eq. exact Ek.
    + intro C. rewrite C, (proj2 (kind_eqb_eq k k) eq_refl) in Ek. discriminate.
Qed.


(** ** Handlers and [finally] *)

Lemma assigned_go l : (fix go (l : list stmt) : list nat :=
    match l with [] => [] | x :: l' => assigned_stmt x ++ go l' end) l = assigned l.
Proof. induction l as [| s l IH]; simpl; [reflexivity | rewrite IH; reflexivity]. Qed.

Lemma find_handler_assigned x hs hb y : find_handler x hs = Some hb ->
  In y (assigned hb) -> In y (concat (map (fun hd => assigned (snd hd)) hs)).
Proof.
  induction hs as [| [cs b] hs IH]; simpl; [discriminate |]. destruct (handles cs x); intros E Hy.
  - injection E as <-. apply in_or_app. auto.
  - apply in_or_app. auto.
Qed.

Definition res_store (r : result) : store := fst (res_state r).

(** What an outcome's store keeps of [st] at [y], if it has one. *)
Definition keeps (st : store) (y : nat) (o : outcome result) : Prop :=
  match o with Ok r => sget (res_store r) y = sget st y | _ => True end.

Lemma keeps_bind_s {A} st y (o : outcome A) (k : A -> outcome result) :
  (forall a, keeps st y (k a)) -> keeps st y (bind_s st o k).
Proof. intro H. destruct o; simpl; auto. Qed.

Lemma keeps_bind {A} st y (o : outcome A) (k : A -> outcome result) :
  (forall a, o = Ok a -> keeps st y (k a)) -> keeps st y (bind o k).
Proof. intro H. destruct o; simpl; auto. Qed.

(** A statement changes no local it does not assign, however it ends. *)
Lemma exec_keeps p opq : forall fuel,
  (forall s st h y, ~ In y (assigned_stmt s) -> keeps st y (exec_stmt p opq fuel st h s)) /\
  (forall ss st h y, ~ In y (assigned ss) -> keeps st y (exec_stmts p opq fuel st h ss)).
Proof.
  induction fuel as [| fuel [IHs IHss]]; [split; intros; exact I |].
  assert (Hup : forall st x v y, y <> x -> sget (update st x v) y = sget st y).
  { intros st x v y Hn. rewrite sget_update. apply Nat.eqb_neq in Hn. rewrite Hn. reflexivity. }
  assert (Htr : forall st st' y o, sget st' y = sget st y -> keeps st' y o -> keeps st y o).
  { intros st st' y o E H. unfold keeps in *. destruct o; auto. congruence. }
  (* the store after a block, from a store that agrees at [y] *)
  assert (Hblock : forall st st0 h b y r, sget st0 y = sget st y -> ~ In y (assigned b) ->
            exec_stmts p opq fuel st0 h b = Ok r -> sget (res_store r) y = sget st y).
  { intros st st0 h b y r E Hn Er. pose proof (IHss b st0 h y Hn) as H. rewrite Er in H. simpl in H. congruence. }
  split.
  - intros s st h y Hy. destruct s; simpl in Hy |- *; rewrite ?assigned_go in Hy.
    + (* assign *) apply keeps_bind_s. intros [v h1]. simpl. unfold res_store. simpl. apply Hup. intro. subst. auto.
    + apply keeps_bind_s. intros [vo h1]. apply keeps_bind_s. intros [v h2]. apply keeps_bind. intros h3 _. reflexivity.
    + apply keeps_bind_s. intros [v h1]. reflexivity.
    + (* if *) apply keeps_bind_s. intros [vc h1]. destruct vc as [| [] | | | | | | |]; try exact I;
        apply IHss; intro Hi; apply Hy; apply in_or_app; auto.
    + (* while *) apply keeps_bind_s. intros [vc h1]. destruct vc as [| [] | | | | | | |]; try exact I; try reflexivity.
      apply keeps_bind. intros r Er. pose proof (Hblock st st h1 body y r eq_refl Hy Er) as E.
      destruct r as [st' h' | st' h' | st' h' | v st' h' | x st' h']; unfold res_store in E; simpl in E; try exact E;
        (eapply Htr; [exact E | apply IHs; simpl; rewrite assigned_go; exact Hy]).
    + (* for over a range *)
      apply keeps_bind_s. intros [va h1]. apply keeps_bind_s. intros [vb h2].
      destruct va; try exact I. destruct vb; try exact I.
      destruct (Z.eqb step 0); [reflexivity |].
      match goal with |- context [if ?c then _ else _] => destruct c end; [| reflexivity].
      apply keeps_bind. intros r Er.
      assert (Hx : y <> x) by (intro; subst; simpl in Hy; auto).
      assert (Hb : ~ In y (assigned body)) by (intro; simpl in Hy; auto).
      pose proof (Hblock st _ h2 body y r (Hup st x _ y Hx) Hb Er) as E.
      destruct r as [st' h' | st' h' | st' h' | v st' h' | x' st' h']; unfold res_store in E; simpl in E; try exact E;
        (eapply Htr; [exact E | apply IHs; simpl; rewrite assigned_go; exact Hy]).
    + apply keeps_bind_s. intros [v h1]. apply keeps_bind_s. intros [va h2]. apply keeps_bind_s. intros [vb h3].
      destruct vb; try exact I. apply keeps_bind_s. intros h4. reflexivity.
    + (* a list's loop *)
      destruct (sget st tmp) as [vl |]; [| reflexivity].
      destruct (sget st k) as [[] |]; try exact I; try reflexivity.
      destruct (list_next h vl n) as [v |]; [| reflexivity].
      apply keeps_bind. intros r Er.
      assert (Hx : y <> x) by (intro; subst; simpl in Hy; auto).
      assert (Hk : y <> k) by (intro; subst; simpl in Hy; auto).
      assert (Hb : ~ In y (assigned body)) by (intro; simpl in Hy; auto).
      pose proof (Hblock st _ h body y r (eq_trans (Hup _ x _ y Hx) (Hup st k _ y Hk)) Hb Er) as E.
      destruct r as [st' h' | st' h' | st' h' | w st' h' | x' st' h']; unfold res_store in E; simpl in E; try exact E;
        (eapply Htr; [exact E | apply IHs; simpl; rewrite assigned_go; exact Hy]).
    + apply keeps_bind_s. intros [v h1]. reflexivity.
    + apply keeps_bind_s. intros [v h1]. reflexivity.
    + destruct e as [e |]; [apply keeps_bind_s; intros [v h1]; reflexivity | reflexivity].
    + reflexivity.
    + (* try *)
      rename handlers into hs.
      rewrite (map_ext _ (fun hd : list exc * list stmt => assigned (snd hd)) (fun hd => assigned_go (snd hd))) in Hy.
      assert (Hb : ~ In y (assigned body)) by (intro Hi; apply Hy; rewrite !in_app_iff; auto).
      assert (Hh : ~ In y (concat (map (fun hd : list exc * list stmt => assigned (snd hd)) hs)))
        by (intro Hi; apply Hy; rewrite !in_app_iff; auto).
      assert (Ho : ~ In y (assigned orelse)) by (intro Hi; apply Hy; rewrite !in_app_iff; auto).
      assert (Hf : ~ In y (assigned fin)) by (intro Hi; apply Hy; rewrite !in_app_iff; auto).
      apply keeps_bind. intros r Er.
      assert (E : sget (res_store r) y = sget st y).
      { destruct (exec_stmts p opq fuel st h body) as [r0 | | | |] eqn:E0; simpl in Er; try discriminate.
        pose proof (Hblock st st h body y r0 eq_refl Hb E0) as E.
        destruct r0 as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; unfold res_store in E; simpl in E;
          try (injection Er as <-; exact E).
        - eapply Hblock; [exact E | exact Ho | exact Er].
        - destruct (find_handler x hs) as [hb |] eqn:Fh; [| injection Er as <-; exact E].
          eapply Hblock; [exact E | | exact Er]. intro Hi. apply Hh. eapply find_handler_assigned; eauto. }
      unfold res_store in E. destruct (res_state r) as [st1 h1] eqn:Es. simpl in E.
      apply keeps_bind. intros rf Erf. pose proof (Hblock st st1 h1 fin y rf E Hf Erf) as E2.
      destruct rf as [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2]; try exact E2.
      unfold res_store in E2. simpl in E2 |- *. unfold res_store. destruct r; exact E2.
    + reflexivity.
    + reflexivity.
    + reflexivity.
  - intros ss st h y Hy. destruct ss as [| s ss]; simpl in Hy |- *; [reflexivity |].
    apply keeps_bind. intros r Er.
    assert (Hs : ~ In y (assigned_stmt s)) by (intro; apply Hy; apply in_or_app; auto).
    pose proof (IHs s st h y Hs) as E. rewrite Er in E. simpl in E.
    destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; unfold res_store in E; simpl in E; try exact E.
    eapply Htr; [exact E | apply IHss; intro; apply Hy; apply in_or_app; auto].
Qed.

Lemma narrow_ok_same n st st' : Forall (fun f => sget st' (fact_local f) = sget st (fact_local f)) n ->
  narrow_ok n st -> narrow_ok n st'.
Proof.
  intros Hs Hn f Hf. pose proof (proj1 (Forall_forall _ _) Hs f Hf) as E. pose proof (Hn f Hf) as H.
  destruct f; simpl in *; rewrite E; exact H.
Qed.

Lemma handler_typed cl sg locals ret lp n0 x hs nj ah hb :
  wt_handlers cl sg locals ret lp n0 hs nj ah ->
  find_handler x hs = Some hb ->
  exists nh ah', wt_stmts cl sg locals ret lp n0 hb nh ah' /\ (ah' = true \/ incl nj nh) /\
    (ah' = false -> ah = false).
Proof.
  induction 1 as [lp n0 nj | lp n0 cs b hs nj nh ah' a Hb Hd Hs IH]; simpl; [discriminate |].
  destruct (handles cs x).
  - intro E. inversion E. subst. exists nh, ah'. split; [auto | split; [auto |]].
    intros ->. reflexivity.
  - intro E. destruct (IH E) as (nh' & ah'' & ? & ? & Ha).
    exists nh', ah''. split; [auto | split; [auto |]].
    intro Hf. rewrite (Ha Hf). apply andb_false_r.
Qed.

Lemma fin_any cl sg locals ret lp fin :
  wt_fin cl sg locals ret lp fin -> exists n a, wt_stmts cl sg locals ret lp [] fin n a.
Proof. destruct 1; eauto. Qed.

Lemma fin_break cl sg locals ret lc lb fin :
  wt_fin cl sg locals ret (Some (lc, lb)) fin ->
  exists n a, wt_stmts cl sg locals ret (Some (lc, lb)) lb fin n a /\ (a = true \/ incl lb n).
Proof. intro H. inversion H. subst. eauto. Qed.

Lemma fin_continue cl sg locals ret lc lb fin :
  wt_fin cl sg locals ret (Some (lc, lb)) fin ->
  exists n a, wt_stmts cl sg locals ret (Some (lc, lb)) lc fin n a /\ (a = true \/ incl lc n).
Proof. intro H. inversion H. subst. eauto. Qed.

(** ** The theorem *)

Section Soundness.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).
Hypothesis Hp : wt_program p.

Abbreviation cl := (classes p).
Abbreviation sg := (sigs p).

(** What evaluating from heap [h] may give: a value of [t] and a grown, well-typed heap. *)
Definition val_ok (h : heap) (t : ty) (r : value * heap) : Prop :=
  let '(v, h') := r in heap_ok cl h' /\ extends (tags h) (tags h') /\ has_type (tags h') v t.

Definition vals_ok (h : heap) (ts : list ty) (r : list value * heap) : Prop :=
  let '(vs, h') := r in
  heap_ok cl h' /\ extends (tags h) (tags h') /\ Forall2 (has_type (tags h')) vs ts.

(** What an exception raised after heap [h0] leaves: a grown, well-typed heap. *)
Definition raise_ok (h0 h : heap) : Prop := heap_ok cl h /\ extends (tags h0) (tags h).

(** [opq] (a construct outside the checked part) keeps the heap well typed and gives a value
    of its type. *)
Hypothesis Hopq : forall t rs bs vs h0 h,
  extends (tags h0) (tags h) -> heap_ok cl h -> sound (raise_ok h0) (val_ok h t) (opq t rs bs vs h).

(** How a statement may end, given its judgement. *)
Definition result_ok (tg : list otag) (locals : list ty) (ret : ty) (lp : loop_ctx)
  (n' : list fact) (abrupt : bool) (r : result) : Prop :=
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
  | RReturn v st h =>
    heap_ok cl h /\ extends tg (tags h) /\ store_ok (tags h) locals st /\ has_type (tags h) v ret
  | RRaise _ st h =>
    heap_ok cl h /\ extends tg (tags h) /\ store_ok (tags h) locals st
  end.

Lemma result_ok_ext tg tg' locals ret lp n' a r :
  extends tg tg' -> result_ok tg' locals ret lp n' a r -> result_ok tg locals ret lp n' a r.
Proof. destruct r; simpl; intuition eauto with ext. Qed.

(** An ending other than a normal one does not depend on the narrowing or the flag. *)
Lemma result_ok_abrupt tg locals ret lp n a n' a' r :
  (forall st h, r <> RNormal st h) ->
  result_ok tg locals ret lp n a r -> result_ok tg locals ret lp n' a' r.
Proof. intro H. destruct r; simpl; auto. exfalso. eapply H. reflexivity. Qed.

Lemma if_then_ok tg tg0 locals ret lp n1 n' a1 a2 r :
  extends tg tg0 -> (a1 = true \/ entails n1 n') ->
  result_ok tg0 locals ret lp n1 a1 r -> result_ok tg locals ret lp n' (a1 && a2) r.
Proof.
  intros He Hd. destruct r; simpl.
  - intros (? & ? & ? & ? & Ha). subst a1. destruct Hd as [Hd | Hd]; [discriminate |].
    split; auto. split; [eauto with ext | split; [auto | split; [eapply narrow_ok_entails; eauto | auto]]].
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ?). eauto with ext.
Qed.

Lemma if_else_ok tg tg0 locals ret lp n2 n' a1 a2 r :
  extends tg tg0 -> (a2 = true \/ entails n2 n') ->
  result_ok tg0 locals ret lp n2 a2 r -> result_ok tg locals ret lp n' (a1 && a2) r.
Proof.
  intros He Hd. destruct r; simpl.
  - intros (? & ? & ? & ? & Ha). subst a2. destruct Hd as [Hd | Hd]; [discriminate |].
    split; auto. split; [eauto with ext | split; [auto | split; [eapply narrow_ok_entails; eauto | apply andb_false_r]]].
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ? & ?). eauto with ext.
  - intros (? & ? & ?). eauto with ext.
Qed.

Definition expr_sound fuel := forall locals n st h0 h e t,
  extends (tags h0) (tags h) ->
  wt_expr cl sg locals n e t -> heap_ok cl h -> store_ok (tags h) locals st -> narrow_ok n st ->
  sound (raise_ok h0) (val_ok h t) (eval_expr p opq fuel st h e).

Definition args_sound fuel := forall locals n st h0 h es ts,
  extends (tags h0) (tags h) ->
  Forall2 (wt_expr cl sg locals n) es ts -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (raise_ok h0) (vals_ok h ts) (eval_args p opq fuel st h es).

Definition stmt_sound fuel := forall locals ret lp n st h0 h s n' a,
  extends (tags h0) (tags h) ->
  wt_stmt cl sg locals ret lp n s n' a -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (raise_ok h0) (result_ok (tags h) locals ret lp n' a) (exec_stmt p opq fuel st h s).

Definition stmts_sound fuel := forall locals ret lp n st h0 h ss n' a,
  extends (tags h0) (tags h) ->
  wt_stmts cl sg locals ret lp n ss n' a -> heap_ok cl h -> store_ok (tags h) locals st ->
  narrow_ok n st ->
  sound (raise_ok h0) (result_ok (tags h) locals ret lp n' a) (exec_stmts p opq fuel st h ss).

Definition call_sound fuel := forall f ps r vs h0 h,
  extends (tags h0) (tags h) ->
  nth_error sg f = Some (ps, r) -> heap_ok cl h -> Forall2 (has_type (tags h)) vs ps ->
  sound (raise_ok h0) (val_ok h r) (call p opq fuel f vs h).

Ltac fin :=
  let r := fresh "r" in let Hr := fresh "Hr" in
  intros r Hr; destruct r; simpl in Hr |- *; destruct Hr as (? & ? & ?).

Ltac post :=
  let r := fresh "r" in let E := fresh "E" in let Hr := fresh "Hr" in
  intros r E Hr; destruct r; simpl in Hr; destruct Hr as (? & ? & ?).

Ltac step IH := eapply sound_bind_eq; [eapply IH; eauto with ext | post].

Ltac raise_case :=
  let x := fresh "x" in let h' := fresh "h'" in
  intros x h' [? ?]; simpl; split; [assumption | split; eauto with ext].

(** An expression of a statement that starts from heap [h]. *)
Ltac step_s IH h :=
  eapply (sound_bind_s (raise_ok h)); [eapply IH; eauto with ext | raise_case | post].

Ltac raise_here := split; [assumption | eauto with ext].

Ltac inv_args :=
  repeat match goal with
  | Hf : Forall2 (has_type _) _ (_ :: _) |- _ => inversion Hf; subst; clear Hf
  | Hf : Forall2 (has_type _) _ [] |- _ => inversion Hf; subst; clear Hf
  end.

Lemma Forall2_nth_some {A B : Type} (R : A -> B -> Prop) xs ys i y :
  Forall2 R xs ys -> nth_error ys i = Some y -> exists x, nth_error xs i = Some x /\ R x y.
Proof.
  intros Hf. revert i. induction Hf as [| x y' xs ys Hx Hxs IH]; intros [| i] Hi; simpl in Hi |- *;
    try discriminate.
  - injection Hi as <-. eauto.
  - eauto.
Qed.

Lemma kind_ty_has_type tg v k t : kind_ty k = Some t -> vkind v = k -> has_type tg v t.
Proof. intros Hk Hv. destruct v, k; simpl in *; try discriminate; injection Hk as <-; constructor. Qed.

Lemma has_type_kind tg v t : has_type tg v t -> In (vkind v) (tkinds t).
Proof.
  intro H. induction H using has_type_ind'; simpl; auto.
  - apply in_flat_map. eauto.
  - destruct v; simpl; tauto.
  - destruct v; simpl; tauto.
Qed.

(** A local's value is of a kind the facts allow. *)
Lemma kind_ok_of n st x v : narrow_ok n st -> st x = Some v -> kind_ok n x (vkind v) = true.
Proof.
  intros Hn E. unfold kind_ok. apply forallb_forall. intros f Hf.
  pose proof (Hn f Hf) as Hfact.
  destruct f as [y j | y j]; destruct (Nat.eqb y x) eqn:Eyx; simpl; auto;
    apply Nat.eqb_eq in Eyx; subst; destruct Hfact as (v' & E' & Hk); rewrite E in E';
    injection E' as <-.
  - apply kind_eqb_eq. exact Hk.
  - apply negb_true_iff. destruct (kind_eqb (vkind v) j) eqn:Ej; auto.
    apply kind_eqb_eq in Ej. contradiction.
Qed.

Lemma compat_of n st x v tg t :
  narrow_ok n st -> st x = Some v -> has_type tg v t -> compat n x t = true.
Proof.
  intros Hn E Hv. unfold compat. apply existsb_exists. exists (vkind v).
  split; [eapply has_type_kind; eauto | eapply kind_ok_of; eauto].
Qed.

Theorem soundness : forall fuel,
  expr_sound fuel /\ args_sound fuel /\ stmt_sound fuel /\ stmts_sound fuel /\ call_sound fuel.
Proof.
  unfold expr_sound, args_sound, stmt_sound, stmts_sound, call_sound.
  induction fuel as [| fuel IH].
  { repeat split; repeat intro; exact I. }
  destruct IH as (IHe & IHa & IHs & IHss & IHc).
  repeat split.
  - (* expressions: induction on the derivation, for [WT_Sub] *)
    intros locals n st h0 h e t H0 Ht Hh Hst Hn. induction Ht.
    + eapply sound_mono; [apply IHHt; auto |].
      fin. eauto using has_type_sub.
    + simpl. eauto with ext.
    + simpl. split; [auto | split; [auto with ext | constructor]].
    + simpl. split; [auto | split; [auto with ext | constructor]].
    + simpl. destruct (st x) as [v |] eqn:E; simpl; [| raise_here].
      destruct (Hst x v E) as (t' & Ht' & Hv). rewrite H in Ht'. inversion Ht'. subst.
      eauto with ext.
    + simpl. destruct (Hn _ H1) as (v & E & Hk). rewrite E. simpl.
      destruct (Hst x _ E) as (t' & Ht' & Hv). rewrite H in Ht'. inversion Ht'. subst.
      inversion Hv; subst; [simpl in Hk; congruence |]. eauto with ext.
    + (* a union local narrowed to one member *)
      simpl. destruct (st x) as [v |] eqn:E; simpl; [| raise_here].
      destruct (Hst x v E) as (t' & Ht' & Hv). match goal with Hx : nth_error _ _ = Some (TUnion _) |- _ => rewrite Hx in Ht' end. inversion Ht'. subst.
      inversion Hv as [| | | | | | | | | | v0 t0 ts0 Hi Hv0 | | |]; subst.
      match goal with Hu : forall t', In t' _ -> compat _ _ t' = true -> t' = _, Hi0 : incl ?m n |- _ =>
        pose proof (Hu t0 Hi (compat_of _ _ _ _ _ _ (narrow_ok_incl _ _ _ Hi0 Hn) E Hv0)); subst t0 end.
      eauto with ext.
    + (* a union local narrowed to the members its facts allow *)
      simpl. destruct (st x) as [v |] eqn:E; simpl; [| raise_here].
      destruct (Hst x v E) as (t' & Ht' & Hv). rewrite H in Ht'. inversion Ht'. subst.
      apply has_type_union_inv in Hv as (u & Hi & Hu).
      split; [assumption | split; [eauto with ext |]].
      apply HT_Union with u; [| eauto with ext].
      apply filter_In. split; [exact Hi | eapply compat_of; [eapply narrow_ok_incl; eassumption | eassumption | eassumption]].
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TInt, Hb : has_type _ ?vb TInt |- _ =>
        inversion Ha; inversion Hb; subst end.
      eapply sound_bind; [apply sound_arith; split; eauto with ext |]. intros v Hv. simpl.
      inversion Hv. subst. eauto 6 with ext.
    + simpl. step IHe. match goal with Ha : has_type _ _ TInt |- _ => inversion Ha; subst end.
      simpl. eauto with ext.
    + simpl. step IHe. match goal with Ha : has_type _ _ TBool |- _ => inversion Ha; subst end.
      simpl. eauto with ext.
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TInt, Hb : has_type _ ?vb TInt |- _ =>
        inversion Ha; inversion Hb; subst end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + simpl. step IHe.
      match goal with Ha : has_type _ _ TBool |- _ => inversion Ha as [| b' | | | | | | | | | | | |]; subst end.
      destruct b'.
      * eapply sound_mono.
        { eapply IHe; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        fin. eauto with ext.
      * simpl. split; [auto | split; [auto | constructor]].
    + simpl. step IHe.
      match goal with Ha : has_type _ _ TBool |- _ => inversion Ha as [| b' | | | | | | | | | | | |]; subst end.
      destruct b'.
      * simpl. split; [auto | split; [auto | constructor]].
      * eapply sound_mono.
        { eapply IHe; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        fin. eauto with ext.
    + simpl. step IHe.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | | | | | | | | | |]; subst end.
      destruct b'; (eapply sound_mono;
        [eapply IHe; eauto with ext; apply narrow_ok_app; [eapply cond_facts; eauto | auto] |]);
        fin; eauto with ext.
    + simpl. step IHa.
      eapply sound_mono; [eapply IHc; eauto with ext |].
      fin. eauto with ext.
    + (* a virtual call: the receiver's class picks the function *)
      simpl. eapply sound_bind_eq.
      { eapply IHa with (ts := t0 :: ps); eauto with ext. }
      intros [vs h1] _ (Hh1 & Hx1 & Hvs). simpl.
      inversion Hvs as [| v0 ? vs' ? Hv0 Hvs']. subst.
      match goal with Hc : classes_of _ = Some _ |- _ =>
        destruct (classes_of_has_type _ _ _ _ Hv0 Hc) as (l & d & -> & Hl & Hd) end.
      destruct (tags_lookup h1 l (OClass d) Hl) as (ovs & Hobj). rewrite oget_spec, Hobj.
      match goal with HF : Forall (fun d => exists f p0 r', vlookup _ d = Some f /\ _) _ |- _ =>
        destruct (proj1 (Forall_forall _ _) HF d Hd) as (f & p0 & r' & Hf & Hsg & Hs0 & Hsr) end.
      rewrite Hf.
      eapply sound_mono.
      { eapply IHc with (ps := p0 :: ps); eauto with ext.
        constructor; [| exact Hvs']. eapply has_type_sub; [| exact Hs0]. constructor. exact Hl. }
      fin. eauto using has_type_sub with ext.
    + simpl. step IHa. rewrite H.
      match goal with Hvs : Forall2 (has_type _) _ (cfields k) |- _ =>
        rewrite (proj2 (Nat.eqb_eq _ _) (Forall2_length Hvs)) end.
      simpl. match goal with Hh1 : heap_ok _ ?h1, Hvs : Forall2 (has_type _) ?vs _ |- _ =>
        destruct (alloc_ok cl h1 c k vs (Some s) Hh1 H Hvs) as (? & ? & ?) end.
      eauto with ext.
    + simpl. step IHe.
      eapply sound_bind; [eapply read_field_ok; eauto |]. intros vf Hvf. simpl. eauto with ext.
    + (* a field of an object of one of several classes *)
      simpl. step IHe.
      match goal with Ha : has_type _ _ (TUnion _) |- _ =>
        inversion Ha as [| | | | | | | | | | v0 u ts0 Hi Hv0 | | |]; subst end.
      match goal with Hf : Forall _ ?ts, Hi : In ?u ?ts |- _ =>
        destruct (proj1 (Forall_forall _ _) Hf u Hi) as (d & -> & Hd) end.
      eapply sound_bind; [eapply read_field_ok; eauto |]. intros vf Hvf. simpl. eauto with ext.
    + simpl. step IHe.
      match goal with Ha : has_type _ _ (TOptional _) |- _ => inversion Ha; subst end;
        simpl; split; auto; split; auto; constructor.
    + (* is None of a union *)
      simpl. step IHe.
      match goal with |- context [match ?v with VNone => _ | _ => _ end] => destruct v end;
        simpl; split; auto; split; auto; constructor.
    + simpl. step IHe.
      match goal with Ha : has_type _ _ (TOptional _) |- _ => inversion Ha; subst end;
        simpl; [raise_here |].
      split; auto; split; auto; constructor; auto.
    + (* not None of a union of classes and None *)
      simpl. step IHe.
      match goal with Ha : has_type _ ?va (TUnion _), Hf : Forall _ _ |- _ =>
        pose proof Ha as Ha2; apply has_type_union_inv in Ha2 as (u & Hi & Hu);
        destruct (proj1 (Forall_forall _ _) Hf u Hi) as [-> | (d & ->)] end.
      * inversion Hu. subst. simpl. raise_here.
      * inversion Hu. subst. simpl. split; auto. split; auto.
        apply HT_Union with (TClass d); [| assumption]. apply filter_In. auto.
    + simpl. split; [auto | split; [auto with ext | constructor]].
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TStr, Hb : has_type _ ?vb TStr |- _ =>
        inversion Ha; inversion Hb; subst end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + simpl. step IHe. step IHe. eauto with ext.
      match goal with Ha : has_type _ ?va TStr, Hb : has_type _ ?vb TStr |- _ =>
        inversion Ha; inversion Hb; subst end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + simpl. step IHe. match goal with Ha : has_type _ _ TStr |- _ => inversion Ha; subst end.
      simpl. split; [auto | split; [auto | constructor]].
    + simpl. step IHe.
      match goal with Ha : has_type _ _ (TList _) |- _ => inversion Ha; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OList _) |- _ =>
        destruct (list_lookup_store cl h1 l _ Hh1 Hl) as (w & Ew & _); simpl; rewrite Ew end.
      simpl. split; [auto | split; [auto | constructor]].
    + simpl. step IHa.
      match goal with Hvs : Forall2 (has_type _) ?vs ts, Hp : Forall printable ts |- _ =>
        destruct (texts_ok _ _ _ Hvs Hp) as (ss & Ess); rewrite Ess end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + (* a list literal *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; try (apply Forall_Forall2_repeat; eassumption); eauto with ext | post].
      match goal with Hh1 : heap_ok _ ?h1, Hvs : Forall2 (has_type _) ?vs (repeat _ _) |- _ =>
        destruct (alloc_list_ok cl h1 t vs Hh1 (Forall2_repeat_Forall _ _ _ _ Hvs)) as (? & ? & ?) end.
      simpl. eauto with ext.
    + (* an element *)
      simpl. step IHe. step IHe. eauto with ext.
      match goal with Hb : has_type _ ?vb TInt |- _ => inversion Hb; subst end.
      eapply sound_bind; [eapply list_get_ok; [| eassumption | eauto with ext] |].
      { split; [assumption | eauto with ext]. }
      intros ve Hve. simpl. split; [auto | split; [eauto with ext | exact Hve]].
    + (* append *)
      simpl. step IHe. step IHe. eauto with ext.
      eapply sound_bind; [eapply list_append_ok; [eassumption | eauto with ext | eassumption] |].
      intros h3 [Hh3 Ht3]. simpl. split; [exact Hh3 | split; [rewrite Ht3; eauto with ext | constructor]].
    + (* a float literal *)
      simpl. destruct fuel; simpl; [exact I |].
      split; [auto | split; [eauto with ext | constructor]].
    + (* a tuple *)
      simpl. step IHa. simpl. split; [auto | split; [eauto with ext | constructor; eauto with ext]].
    + (* an item of a tuple *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; try (constructor; [eassumption | constructor]) | post].
      match goal with Hf : Forall2 (has_type _) ?vs [TTuple _] |- _ =>
        inversion Hf as [| v0 t0 vs0 ts0 Hv0 Hvs0]; subst; inversion Hvs0; subst;
        inversion Hv0 as [| | | | | | | | | xs ts1 Hxs | | | |]; subst end.
      match goal with Hi : nth_error _ ?i = Some _ |- _ =>
        destruct (Forall2_nth_some _ _ _ _ _ Hxs Hi) as (v & Ev & Hv); rewrite Ev end.
      simpl. split; [auto | split; [eauto with ext | exact Hv]].
    + (* an Any read as a type: TypeError unless it holds a value of the kind *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; try (constructor; [eassumption | constructor]) | post].
      match goal with Hf : Forall2 (has_type _) ?vs [_] |- _ =>
        inversion Hf as [| v0 t0 vs0 ts0 Hv0 Hvs0]; subst; inversion Hvs0; subst end.
      simpl. destruct (kind_eqb (vkind v0) k) eqn:Ek; simpl; [| raise_here].
      apply kind_eqb_eq in Ek.
      split; [auto | split; [eauto with ext | eapply kind_ty_has_type; eauto]].
    + (* a dict display *)
      simpl. eapply sound_bind_eq; [eapply IHa; eauto with ext | post].
      match goal with Hh1 : heap_ok _ ?h1, Hvs : Forall2 (has_type _) ?vs (alt _ _ _) |- _ =>
        assert (Hl : length vs = length args) by (rewrite (Forall2_length Hvs); apply alt_length);
        rewrite <- Hl in Hvs;
        destruct (alloc_obj_ok cl h1 (OMap kt vt) (kbuild [] vs) None Hh1 (kv_ok_kbuild _ _ _ vs [] I Hvs))
          as (? & ? & ?) end.
      simpl. split; [auto | split; [eauto with ext | constructor; assumption]].
    + (* a dict's value at a key *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; repeat (constructor; [eassumption |]); constructor | post].
      inv_args.
      match goal with Hd : has_type _ _ (TDict _ _) |- _ => inversion Hd; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OMap _ _) |- _ =>
        destruct (dict_lookup cl h1 l _ _ Hh1 Hl) as (kvs & Hobj & Hkv); rewrite oget_spec, Hobj end.
      simpl. destruct (kget _ kvs) eqn:Eg; simpl; [| raise_here].
      split; [auto | split; [eauto with ext | eapply kv_ok_kget; eauto]].
    + (* a dict's key set *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; repeat (constructor; [eassumption |]); constructor | post].
      inv_args.
      match goal with Hd : has_type _ _ (TDict _ _) |- _ => inversion Hd; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OMap _ _) |- _ =>
        destruct (dict_lookup cl h1 l _ _ Hh1 Hl) as (kvs & Hobj & Hkv); rewrite oget_spec, Hobj end.
      simpl.
      match goal with Hk : has_type _ ?k _, Hv : has_type _ ?v _ |- context [kput ?k ?v kvs] =>
        pose proof (kv_ok_kput _ _ _ _ _ Hk Hv _ Hkv) as Hkv' end.
      pose proof (heap_ok_set cl _ _ _ _ _ ltac:(eassumption) Hobj Hkv') as (Hhs & Hts).
      split; [exact Hhs | split; [rewrite Hts; eauto with ext | constructor]].
    + (* a key test *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; repeat (constructor; [eassumption |]); constructor | post].
      inv_args.
      match goal with Hd : has_type _ _ (TDict _ _) |- _ => inversion Hd; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OMap _ _) |- _ =>
        destruct (dict_lookup cl h1 l _ _ Hh1 Hl) as (kvs & Hobj & Hkv); rewrite oget_spec, Hobj end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + (* a dict's length *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; repeat (constructor; [eassumption |]); constructor | post].
      inv_args.
      match goal with Hd : has_type _ _ (TDict _ _) |- _ => inversion Hd; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OMap _ _) |- _ =>
        destruct (dict_lookup cl h1 l _ _ Hh1 Hl) as (kvs & Hobj & Hkv); rewrite oget_spec, Hobj end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + (* a dict's keys *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; repeat (constructor; [eassumption |]); constructor | post].
      inv_args.
      match goal with Hd : has_type _ _ (TDict _ _) |- _ => inversion Hd; subst end.
      match goal with Hh1 : heap_ok _ ?h1, Hl : nth_error (tags ?h1) ?l = Some (OMap _ _) |- _ =>
        destruct (dict_lookup cl h1 l _ _ Hh1 Hl) as (kvs & Hobj & Hkv); rewrite oget_spec, Hobj;
        destruct (alloc_obj_ok cl h1 (OList kt) (kkeys kvs) None Hh1 (kv_ok_kkeys _ _ _ _ Hkv)) as (? & ? & ?) end.
      simpl. split; [auto | split; [eauto with ext | constructor; assumption]].
    + (* a kind test *)
      simpl. eapply sound_bind_eq;
        [eapply IHa; eauto with ext; try (constructor; [eassumption | constructor]) | post].
      match goal with Hf : Forall2 (has_type _) ?vs [_] |- _ =>
        inversion Hf as [| v0 t0 vs0 ts0 Hv0 Hvs0]; subst; inversion Hvs0; subst end.
      simpl. split; [auto | split; [eauto with ext | constructor]].
    + (* a construct outside the checked part: what [opq] promises *)
      simpl. step IHa.
      eapply sound_mono; [eapply Hopq; eauto with ext |].
      fin. eauto with ext.
  - (* argument lists *)
    intros locals n st h0 h es ts H0 Hts Hh Hst Hn. destruct Hts as [| e t es ts He Hes]; simpl.
    + eauto with ext.
    + step IHe. step IHa. eauto with ext.
      simpl. split; auto. split; eauto with ext.
  - (* statements *)
    intros locals ret lp n st h0 h s n' a H0 Hs Hh Hst Hn. destruct Hs; simpl.
    + step_s IHe h. simpl. split; auto. split; auto. split; [| split; [| auto]].
      * eapply store_ok_update; eauto using has_type_sub with ext.
      * eapply narrow_ok_assign; eauto.
    + step_s IHe h. step_s IHe h.
      eapply sound_bind; [eapply write_field_ok; eauto with ext |].
      intros h3 (Hh3 & Htg). simpl. rewrite Htg.
      split; auto. split; [eauto with ext | split; [eauto with ext | auto]].
    + (* a field of an object of one of several classes *)
      step_s IHe h. step_s IHe h.
      match goal with Ha : has_type _ ?vo (TUnion ?ts), Hf : Forall _ ?ts |- context [write_field _ ?vo _ _] =>
        apply has_type_union_inv in Ha as (u & Hi & Hu);
        destruct (proj1 (Forall_forall _ _) Hf u Hi) as (d & -> & Hd) end.
      eapply sound_bind; [eapply write_field_ok; eauto with ext |].
      intros h3 (Hh3 & Htg). simpl. rewrite Htg.
      split; auto. split; [eauto with ext | split; [eauto with ext | auto]].
    + step_s IHe h. simpl. split; auto. split; auto. split; eauto with ext.
    + step_s IHe h.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | | | | | | | | | |]; subst end.
      destruct b'.
      * eapply sound_mono.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros r Hr. eapply if_then_ok; eauto.
      * eapply sound_mono.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros r Hr. eapply if_else_ok; eauto.
    + assert (Hinv : narrow_ok inv st) by (eapply narrow_ok_incl; eauto).
      step_s IHe h.
      match goal with Hc : has_type _ _ TBool |- _ => inversion Hc as [| b' | | | | | | | | | | | |]; subst end.
      destruct b'.
      * eapply sound_bind.
        { eapply IHss; eauto with ext. apply narrow_ok_app; [eapply cond_facts; eauto | auto]. }
        intros [st' h' | st' h' | st' h' | v st' h' | x st' h'] Hr; simpl in Hr |- *.
        -- destruct Hr as (? & ? & ? & Hnb & Hab). subst ab.
           match goal with Hd : false = true \/ _ |- _ =>
             destruct Hd as [Hd | Hd]; [discriminate |] end.
           eapply sound_mono.
           { apply (IHs locals ret lp inv st' h0 h' (While c body) inv false);
               [eauto with ext | eapply WT_While; eauto using incl_refl | auto | auto
               | eapply narrow_ok_incl; eauto]. }
           intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
        -- destruct Hr as (? & ? & ? & lc & lb & Hl & Hlb). injection Hl as <- <-.
           intuition eauto with ext.
        -- destruct Hr as (? & ? & ? & lc & lb & Hl & Hlc). injection Hl as <- <-.
           eapply sound_mono.
           { apply (IHs locals ret lp inv st' h0 h' (While c body) inv false);
               [eauto with ext | eapply WT_While; eauto using incl_refl | auto | auto | auto]. }
           intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
        -- intuition eauto with ext.
        -- intuition eauto with ext.
      * simpl. intuition eauto with ext.
    + (* for range *)
      match goal with
      | Hx : nth_error locals x = Some TInt, Hni : Forall (fun f => fact_local f <> x) inv,
        Hbody : wt_stmts _ _ _ _ _ inv body nb ab, Hd : ab = true \/ _ |- _ =>
          rename Hx into Hxt, Hni into Hxi, Hbody into Hbd, Hd into Hdi
      end.
      assert (Hinv : narrow_ok inv st) by (eapply narrow_ok_incl; eauto).
      step_s IHe h. step_s IHe h.
      match goal with Ha : has_type _ ?va TInt, Hb : has_type _ ?vb TInt |- _ =>
        inversion Ha; inversion Hb; subst end.
      simpl. destruct (Z.eqb step 0); [simpl; intuition eauto with ext |].
      lazymatch goal with |- context [if (if ?c then ?d else ?e) then _ else _] =>
        destruct (if c then d else e) end; [| simpl; intuition eauto with ext].
      eapply sound_bind.
      { eapply IHss; eauto with ext.
        - eapply store_ok_update; eauto with ext.
        - apply narrow_ok_update_notin; auto. }
      intros [st' h' | st' h' | st' h' | v st' h' | x' st' h'] Hr; simpl in Hr |- *.
      * destruct Hr as (? & ? & ? & Hnb & Hab). subst ab.
        destruct Hdi as [Hdi | Hdi]; [discriminate |].
        eapply sound_mono.
        { apply (IHs locals ret lp inv st' h0 h' (ForRange x (Int (n0 + step)) (Int n1) step body) inv false);
            [eauto with ext | eapply WT_ForRange; eauto using incl_refl; constructor | auto | auto
            | eapply narrow_ok_incl; eauto]. }
        intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
      * destruct Hr as (? & ? & ? & lc & lb & Hl & Hlb). injection Hl as <- <-.
        intuition eauto with ext.
      * destruct Hr as (? & ? & ? & lc & lb & Hl & Hlc). injection Hl as <- <-.
        eapply sound_mono.
        { apply (IHs locals ret lp inv st' h0 h' (ForRange x (Int (n0 + step)) (Int n1) step body) inv false);
            [eauto with ext | eapply WT_ForRange; eauto using incl_refl; constructor | auto | auto | auto]. }
        intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
      * intuition eauto with ext.
      * intuition eauto with ext.
    + (* an element store *)
      step_s IHe h. step_s IHe h. step_s IHe h.
      match goal with Hb : has_type _ ?vb TInt |- _ => inversion Hb; subst end.
      eapply (sound_bind_s (raise_ok h));
        [eapply list_set_ok; [| eassumption | eauto with ext | eauto with ext] | raise_case |].
      { split; [assumption | eauto with ext]. }
      intros h4 _ (Hh4 & Htg). simpl. rewrite Htg.
      split; auto. split; [eauto with ext | split; [eauto with ext | auto]].
    + (* a list loop *)
      match goal with
      | Hx : nth_error locals x = Some ?t, Ht : nth_error locals tmp = Some (TList ?t),
        Hk : nth_error locals k = Some TInt, Hxi : Forall (fun f => fact_local f <> x) inv, Hki : Forall (fun f => fact_local f <> k) inv,
        Hbody : wt_stmts _ _ _ _ _ inv body nb ab, Hd : ab = true \/ _ |- _ =>
          rename Hx into Hxt, Ht into Htt, Hk into Hkt, Hxi into Hxn, Hki into Hkn,
            Hbody into Hbd, Hd into Hdi
      end.
      assert (Hinv : narrow_ok inv st) by (eapply narrow_ok_incl; eauto).
      destruct (st tmp) as [vl |] eqn:Evl; [| simpl; intuition eauto with ext].
      destruct (st k) as [vk |] eqn:Evk; [| simpl; intuition eauto with ext].
      destruct (Hst tmp vl Evl) as (tl & Etl & Hvl). rewrite Htt in Etl. injection Etl as <-.
      destruct (Hst k vk Evk) as (tk & Etk & Hvk). rewrite Hkt in Etk. injection Etk as <-.
      inversion Hvk as [n0 | | | | | | | | | | | | |]; subst.
      destruct (list_next h vl n0) as [ve |] eqn:En; [| simpl; intuition eauto with ext].
      eapply sound_bind.
      { eapply IHss; eauto with ext.
        - eapply store_ok_update; [eapply store_ok_update; [eassumption | exact Hkt | constructor] | exact Hxt |].
          eapply list_next_ok; eauto.
        - apply narrow_ok_update_notin; auto. apply narrow_ok_update_notin; auto. }
      intros [st' h' | st' h' | st' h' | v' st' h' | x' st' h'] Hr; simpl in Hr |- *.
      * destruct Hr as (? & ? & ? & Hnb & Hab). subst ab.
        destruct Hdi as [Hdi | Hdi]; [discriminate |].
        eapply sound_mono.
        { apply (IHs locals ret lp inv st' h0 h' (ListLoop x tmp k body) inv false);
            [eauto with ext | eapply WT_ListLoop; eauto using incl_refl | auto | auto
            | eapply narrow_ok_incl; eauto]. }
        intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
      * destruct Hr as (? & ? & ? & lc & lb & Hl & Hlb). injection Hl as <- <-.
        intuition eauto with ext.
      * destruct Hr as (? & ? & ? & lc & lb & Hl & Hlc). injection Hl as <- <-.
        eapply sound_mono.
        { apply (IHs locals ret lp inv st' h0 h' (ListLoop x tmp k body) inv false);
            [eauto with ext | eapply WT_ListLoop; eauto using incl_refl | auto | auto | auto]. }
        intros r Hr. eapply result_ok_ext; [| exact Hr]. eauto with ext.
      * intuition eauto with ext.
      * intuition eauto with ext.
    + (* print *)
      step_s IHa h. simpl. split; [assumption |]. split; [assumption |].
      split; [eauto with ext | split; [assumption | reflexivity]].
    + simpl. split; auto. split; auto with ext. split; auto.
      eapply has_type_sub; [constructor | auto].
    + step_s IHe h. simpl. eauto with ext.
    + (* raise *) split; auto. split; auto with ext.
    + (* try *)
      match goal with
      | Hb : wt_stmts _ _ _ _ _ n body nb ab, Hh' : wt_handlers _ _ _ _ _ n0 hs nj ah,
        Ho : wt_stmts _ _ _ _ _ nb orelse no ao, Hj' : ao = true \/ _,
        Hf : wt_stmts _ _ _ _ _ nj fin nf af, Hfs : wt_fin _ _ _ _ _ fin |- _ =>
          rename Hb into Hbody, Hh' into Hhs, Ho into Hor, Hj' into Hj, Hf into Hfin,
            Hfs into Hfins
      end.
      eapply sound_bind with
        (P := result_ok (tags h) locals ret lp nj ((ab || ao) && ah)).
      { eapply sound_bind_eq; [eapply IHss; eauto |].
        intros [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1] Er Hr; simpl in Hr |- *.
        - destruct Hr as (? & ? & ? & ? & ->).
          eapply sound_mono; [eapply IHss; eauto with ext |].
          intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2] Hr2; simpl in Hr2 |- *;
            try (intuition eauto with ext; fail).
          destruct Hr2 as (? & ? & ? & ? & ->). destruct Hj as [Hj | Hj]; [discriminate |].
          intuition eauto using narrow_ok_incl with ext.
        - intuition eauto with ext.
        - intuition eauto with ext.
        - intuition eauto with ext.
        - destruct (find_handler x hs) as [hb |] eqn:Fh; simpl; [| intuition eauto with ext].
          destruct (handler_typed _ _ _ _ _ _ _ _ _ _ _ Hhs Fh) as (nh & ah' & Hhb & Hd & Ha).
          destruct Hr as (? & ? & ?).
          assert (Hn0 : narrow_ok n0 st1).
          { apply (narrow_ok_same n0 st); [| eapply narrow_ok_incl; eassumption].
            eapply Forall_impl; [| eassumption]. intros f Hf. simpl in Hf.
            pose proof (proj2 (exec_keeps p opq fuel) body st h (fact_local f) Hf) as Hk. rewrite Er in Hk. exact Hk. }
          eapply sound_mono; [eapply IHss; eauto with ext |].
          intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x' st2 h2] Hr2; simpl in Hr2 |- *;
            try (intuition eauto with ext; fail).
          destruct Hr2 as (? & ? & ? & ? & ->). destruct Hd as [Hd | Hd]; [discriminate |].
          rewrite (Ha eq_refl), andb_false_r.
          intuition eauto using narrow_ok_incl with ext. }
      intros r Hr.
      (* the [finally], from the way the body and handlers ended *)
      assert (Abr : forall tg1 n1 a1 rf, extends (tags h) tg1 ->
                      (forall st h, rf <> RNormal st h) ->
                      result_ok tg1 locals ret lp n1 a1 rf ->
                      sound (raise_ok h0)
                        (result_ok (tags h) locals ret lp nf (af || ((ab || ao) && ah)))
                        (Ok rf)).
      { intros tg1 n1 a1 rf He Hnn Hrf. simpl. eapply result_ok_abrupt; [exact Hnn |].
        eapply result_ok_ext; eauto. }
      destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in Hr |- *.
      * destruct Hr as (? & ? & ? & ? & Hm).
        eapply sound_bind; [eapply IHss; eauto with ext |].
        intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2] Hrf;
          try (eapply Abr; [| | exact Hrf]; [eauto with ext | intros ? ? ?; discriminate]).
        simpl in Hrf |- *. destruct Hrf as (? & ? & ? & ? & ->). rewrite Hm.
        intuition eauto with ext.
      * destruct Hr as (? & ? & ? & lc & lb & -> & Hlb).
        destruct (fin_break _ _ _ _ _ _ _ Hfins) as (nfb & afb & Hfb & Hdb).
        eapply sound_bind; [eapply IHss; eauto with ext |].
        intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2] Hrf;
          try (eapply Abr; [| | exact Hrf]; [eauto with ext | intros ? ? ?; discriminate]).
        simpl in Hrf |- *. destruct Hrf as (? & ? & ? & ? & ->).
        destruct Hdb as [Hdb | Hdb]; [discriminate |].
        intuition eauto 7 using narrow_ok_incl with ext.
      * destruct Hr as (? & ? & ? & lc & lb & -> & Hlc).
        destruct (fin_continue _ _ _ _ _ _ _ Hfins) as (nfc & afc & Hfc & Hdc).
        eapply sound_bind; [eapply IHss; eauto with ext |].
        intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2] Hrf;
          try (eapply Abr; [| | exact Hrf]; [eauto with ext | intros ? ? ?; discriminate]).
        simpl in Hrf |- *. destruct Hrf as (? & ? & ? & ? & ->).
        destruct Hdc as [Hdc | Hdc]; [discriminate |].
        intuition eauto 7 using narrow_ok_incl with ext.
      * destruct Hr as (? & ? & ? & ?).
        destruct (fin_any _ _ _ _ _ _ Hfins) as (nr & ar & Hfr).
        eapply sound_bind; [eapply IHss; eauto using narrow_ok_nil with ext |].
        intros [st2 h2 | st2 h2 | st2 h2 | v' st2 h2 | x st2 h2] Hrf;
          try (eapply Abr; [| | exact Hrf]; [eauto with ext | intros ? ? ?; discriminate]).
        simpl in Hrf |- *. destruct Hrf as (? & ? & ? & ? & _).
        intuition eauto with ext.
      * destruct Hr as (? & ? & ?).
        destruct (fin_any _ _ _ _ _ _ Hfins) as (nr & ar & Hfr).
        eapply sound_bind; [eapply IHss; eauto using narrow_ok_nil with ext |].
        intros [st2 h2 | st2 h2 | st2 h2 | v' st2 h2 | x' st2 h2] Hrf;
          try (eapply Abr; [| | exact Hrf]; [eauto with ext | intros ? ? ?; discriminate]).
        simpl in Hrf |- *. destruct Hrf as (? & ? & ? & ? & _).
        intuition eauto with ext.
    + simpl. intuition auto with ext. exists lc, lb. split; auto. eapply narrow_ok_incl; eauto.
    + simpl. intuition auto with ext. exists lc, lb. split; auto. eapply narrow_ok_incl; eauto.
    + simpl. intuition auto with ext.
  - (* statement lists *)
    intros locals ret lp n st h0 h ss n' a H0 Hss Hh Hst Hn.
    destruct Hss as [| lp' n0 s ss n1 n2 a1 a2 Hs Hss']; simpl.
    + intuition auto with ext.
    + eapply sound_bind. { eapply IHs; eauto. }
      intros [st' h' | st' h' | st' h' | v st' h' | x st' h'] Hr; simpl in Hr |- *;
        try exact Hr.
      destruct Hr as (? & ? & ? & ? & Ha1). subst. simpl.
      eapply sound_mono; [eapply IHss; eauto with ext |].
      intros r Hr. eapply result_ok_ext; [| exact Hr]. auto.
  - (* calls *)
    intros f ps r vs h0 h H0 Hf Hh Hvs. simpl.
    destruct (sigs_nth p f ps r Hf) as (fn & Hfn & Hps & Hr). rewrite Hfn.
    assert (Hlen : Nat.eqb (length vs) (length (fparams fn)) = true).
    { apply Nat.eqb_eq. rewrite Hps. eapply Forall2_length; eauto. }
    rewrite Hlen.
    assert (Hwt : wt_func cl sg fn).
    { eapply Forall_forall; [exact Hp | eapply nth_error_In; eauto]. }
    destruct Hwt as (n & a & Hbody & Hend).
    eapply sound_bind.
    { eapply IHss; [exact H0 | exact Hbody | exact Hh | apply store_ok_frame; congruence
                   | apply narrow_ok_nil]. }
    intros [st' h' | st' h' | st' h' | v st' h' | x st' h'] Hres; simpl in Hres |- *.
    + destruct Hres as (? & ? & _ & _ & Ha). subst a. destruct Hend as [Hend | Hend]; [discriminate |].
      split; auto. split; auto. rewrite <- Hr. eapply has_type_sub; [constructor | exact Hend].
    + destruct Hres as (_ & _ & _ & lc & lb & Hl & _). discriminate.
    + destruct Hres as (_ & _ & _ & lc & lb & Hl & _). discriminate.
    + rewrite <- Hr. destruct Hres as (? & ? & _ & ?). auto.
    + destruct Hres as (? & ? & _). split; eauto with ext.
Qed.

(** The headline result: running a function of a well-typed program, from a well-typed heap,
    on arguments of its parameter types never gets stuck, what it returns has its return
    type, and an exception it raises leaves a well-typed heap. *)
Corollary call_never_stuck fuel f fn vs h :
  nth_error (funcs p) f = Some fn ->
  heap_ok cl h ->
  Forall2 (has_type (tags h)) vs (fparams fn) ->
  sound (raise_ok h) (val_ok h (fret fn)) (call p opq fuel f vs h).
Proof.
  intros Hf Hh Hvs. destruct (soundness fuel) as (_ & _ & _ & _ & Hc).
  eapply Hc; eauto with ext. unfold sigs. rewrite nth_error_map, Hf. reflexivity.
Qed.

End Soundness.
