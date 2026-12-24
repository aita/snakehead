(* SPDX-License-Identifier: MIT *)
(** * What a call leaves as it was: pure functions, and functions that allocate nothing

    The compiler gives each function a side-effect level, which its order of evaluation in C++
    reads ([Hir.level]: a [Pure] call changes nothing other code can see, so it may move past
    others), and says whether it may allocate ([@noalloc]). This file checks both claims.

    One theorem serves them ([effects_sound]). A relation [R] between heaps, reflexive and
    transitive, and a choice of the operations a function may do ([allow]), each of which keeps
    [R]: a function whose body does only those, and calls only functions claimed to do so too,
    leaves a heap related to the one it started from, whether it returns or raises. A claim
    names the locals taken as fresh: those every assignment of which makes an object, so that a
    store into it reaches nothing that was there before the call.

    - [Pure] ([pure_sound]): every object that was there is as it was, and nothing was printed.
      The function may make new objects, write to those it made itself where a local only ever
      holds such an object (an [__init__] storing in the object under construction), and
      catches no exception.
    - [Ordered] ([ordered_sound]): the same, but it may print.
    - [@noalloc] ([noalloc_sound]): every object it made is at a frame site. Lists and dicts are
      objects; strs are values here, so that the check refuses what makes one ([+], an f-string)
      without the theorem saying it; that an int stays in 64 bits is the compiler's range
      analysis, not modelled. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat PrimFloat Uint63.
From Snakehead.Formal Require Import Vec Syntax Values Semantics Soundness Checker Raises.
Import ListNotations.

Inductive op : Type :=
| OMake (s : nat)  (** an object of a class, at an allocation site *)
| OCollection  (** a new list or dict *)
| OText  (** a new str *)
| OWrite  (** a store into an object *)
| OFresh  (** a store into an object this call made itself *)
| OPrint
| OCatch  (** an [except]: the exception being handled changes *)
| OOther (rs : list exc) (bs : list bool).  (** a construct outside the checked part *)

Section Effects.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).
Variable allow : op -> bool.
Variable claim : list (option (list nat)).  (** the functions claimed to keep [R], with their fresh locals *)
Variable R : heap -> heap -> Prop.

Definition claimed (f : nat) : bool := match nth f claim None with Some _ => true | None => false end.

Fixpoint eff_e (e : expr) : bool :=
  match e with
  | Int _ | Bool _ | None_ | Local _ | Str _ | Global _ => true
  | Arith _ a b | Compare _ a b | And a b | Or a b | StrCompare _ a b | Index a b => eff_e a && eff_e b
  | Concat a b => eff_e a && eff_e b && allow OText
  | Neg a | Not a | Field a _ _ | IsNone a _ | NotNone a | Len a => eff_e a
  | IfExp c a b => eff_e c && eff_e a && eff_e b
  | Format args => forallb eff_e args && allow OText
  | ListLit _ args => forallb eff_e args && allow OCollection
  | Append a b => eff_e a && eff_e b && allow OWrite
  | Call (Func f) args => forallb eff_e args && claimed f
  | Call (Ctor _ s) args => forallb eff_e args && allow (OMake s)
  | Call (Virt tbl _) args => forallb eff_e args && forallb (fun pr => claimed (snd pr)) tbl
  | X (XDictNew _ _) args | X XDictKeys args => forallb eff_e args && allow OCollection
  | X XDictSet args => forallb eff_e args && allow OWrite
  | X (XOpaque _ _ rs bs) args => forallb eff_e args && allow (OOther rs bs)
  | X (XFloat _) args | X XTuple args | X (XTupleGet _) args | X (XIsKind _) args | X (XAnyGet _) args
  | X XDictGet args | X XDictHas args | X XDictLen args => forallb eff_e args
  | X _ _ => false
  end.

Definition makes_new (e : expr) : bool := match e with Call (Ctor _ _) _ => true | _ => false end.

Section Body.

Variable fr : list nat.  (** the fresh locals *)

Fixpoint eff_s (s : stmt) : bool :=
  match s with
  | Assign x e => eff_e e && (negb (mem x fr) || (makes_new e && allow OFresh))
  | ExprStmt e | Return (Some e) => eff_e e
  | SetField o _ _ e =>
    eff_e o && eff_e e && (allow OWrite || match o with Local x => mem x fr && allow OFresh | _ => false end)
  | If c s1 s2 => eff_e c && forallb eff_s s1 && forallb eff_s s2
  | While c body => eff_e c && forallb eff_s body
  | ForRange x a b _ body => eff_e a && eff_e b && forallb eff_s body && negb (mem x fr)
  | SetIndex a b e => eff_e a && eff_e b && eff_e e && allow OWrite
  | ListLoop x _ k body => forallb eff_s body && negb (mem x fr) && negb (mem k fr)
  | SetGlobal _ _ => false
  | Print args => forallb eff_e args && allow OPrint
  | Return None | Raise _ | Break | Continue | Pass => true
  | Try body hs orelse fin =>
    forallb eff_s body && forallb (fun hd => forallb eff_s (snd hd)) hs && forallb eff_s orelse && forallb eff_s fin &&
    match hs with [] => true | _ => allow OCatch end
  end.

End Body.

Fixpoint effs_ok (cs : list (option (list nat))) (fs : list func) : bool :=
  match cs, fs with
  | c :: cs', fn :: fs' =>
    match c with
    | None => true
    | Some fr => forallb (fun x => Nat.leb (length (fparams fn)) x) fr && forallb (eff_s fr) (fbody fn)
    end && effs_ok cs' fs'
  | _, _ => true
  end.

Definition effects_ok : bool := effs_ok claim (funcs p).

Hypothesis Hok : effects_ok = true.
Hypothesis Rrefl : forall h, R h h.
Hypothesis Rtrans : forall a b c, R a b -> R b c -> R a c.
Hypothesis Rmake : forall s, allow (OMake s) = true -> forall h c vs, R h (alloc h (OClass c, vs) (Some s)).
Hypothesis Rlist : allow OCollection = true -> forall h t vs, R h (alloc h (OList t, vs) None).
Hypothesis Rdict : allow OCollection = true -> forall h kt vt vs, R h (alloc h (OMap kt vt, vs) None).
Hypothesis Rwrite : allow OWrite = true -> forall h os, R h (mkheap os (out h) (sites h) (gs h) (cur h)).
Hypothesis Rprint : allow OPrint = true -> forall h vs, R h (emit h vs).
Hypothesis Rcatch : allow OCatch = true -> forall h x, R h (set_cur h x).
Hypothesis Rother : forall rs bs, allow (OOther rs bs) = true -> forall t vs h,
  match opq t rs bs vs h with Ok (_, h') | Exn _ h' => R h h' | _ => True end.
Hypothesis Rgrow : allow OFresh = true -> forall b h, R b h -> olen b <= olen h.
Hypothesis Rfresh : allow OFresh = true -> forall b h l o, R b h -> olen b <= l ->
  R b (mkheap (oset h l o) (out h) (sites h) (gs h) (cur h)).

(** An outcome that ends as [Q] says or, raising, with a heap related to [b]. *)
Definition eff {A} (Q : A -> Prop) (b : heap) (o : outcome A) : Prop :=
  match o with Ok a => Q a | Exn _ h' => R b h' | _ => True end.

(** What the fresh locals hold: an object made since [b]. *)
Definition fresh (b : heap) (fr : list nat) (st : store) : Prop :=
  forall x, mem x fr = true -> match sget st x with Some v => exists l, v = VRef l /\ olen b <= l | None => True end.

Definition after (b : heap) {A} (r : A * heap) : Prop := R b (snd r).
Definition ended (b : heap) (fr : list nat) (r : result) : Prop :=
  fresh b fr (fst (res_state r)) /\ R b (snd (res_state r)).

Lemma eff_bind {A C} (Q : A -> Prop) (Q' : C -> Prop) b o (k : A -> outcome C) :
  eff Q b o -> (forall a, Q a -> eff Q' b (k a)) -> eff Q' b (bind o k).
Proof. intros H Hk. destruct o as [a | x h' | | |]; simpl in *; auto. Qed.

Lemma eff_bind_s {A} (Q : A -> Prop) b fr st o (k : A -> outcome result) :
  fresh b fr st -> eff Q b o -> (forall a, Q a -> eff (ended b fr) b (k a)) -> eff (ended b fr) b (bind_s st o k).
Proof. intros Hf H Hk. destruct o as [a | x h' | | |]; simpl in *; auto. split; assumption. Qed.

Lemma fresh_update_other b fr st x v : mem x fr = false -> fresh b fr st -> fresh b fr (update st x v).
Proof.
  intros Hx Hf y Hy. rewrite sget_update. destruct (Nat.eqb y x) eqn:E; [| exact (Hf y Hy)].
  apply Nat.eqb_eq in E. subst. congruence.
Qed.

Lemma fresh_update_new b fr st x l : olen b <= l -> fresh b fr st -> fresh b fr (update st x (VRef l)).
Proof.
  intros Hl Hf y Hy. rewrite sget_update. destruct (Nat.eqb y x); [eauto | exact (Hf y Hy)].
Qed.

Lemma bind_args_none vs : forall i st x, i + length vs <= x -> sget st x = None -> sget (bind_args i vs st) x = None.
Proof.
  induction vs as [| v vs IH]; intros i st x Hi Hx; simpl in *; [exact Hx |].
  apply IH; [lia |]. rewrite sget_update. destruct (Nat.eqb x i) eqn:E; [apply Nat.eqb_eq in E; lia | exact Hx].
Qed.

(** Splits what an evaluated operand's value is looked up as: no heap changes there. *)
Ltac leaf := repeat (match goal with
  | |- eff _ _ (match ?x with _ => _ end) => destruct x eqn:?
  | |- eff _ _ (if ?x then _ else _) => destruct x eqn:?
  | |- eff _ _ (let '(_, _) := ?x in _) => destruct x eqn:?
  | |- eff _ _ (bind (match ?x with _ => _ end) _) => destruct x eqn:?
  | |- eff _ _ (bind (Ok _) _) => simpl
  | |- eff _ _ (bind (Exn _ _) _) => simpl
  | |- eff _ _ (bind Stuck _) => simpl
  | |- eff _ _ (bind (read_field _ _ _) _) => unfold read_field
  | |- eff _ _ (bind (len_of _ _) _) => unfold len_of
  | |- eff _ _ (bind (list_get _ _ _) _) => unfold list_get
  | |- eff _ _ (bind (eval_arith _ _ _ _) _) => unfold eval_arith
  end); unfold after in *; simpl in *; try exact I; try assumption; eauto.

Lemma write_field_eff b h vo i v : R b h -> (allow OWrite = true \/ (allow OFresh = true /\ exists l, vo = VRef l /\ olen b <= l)) ->
  eff (R b) b (write_field h vo i v).
Proof.
  intros Hb H. destruct vo; simpl; auto. destruct (oget h l) as [[c vs] |]; simpl; auto.
  destruct (Nat.ltb i (length vs)); simpl; auto.
  destruct H as [H | (H & l' & El & Hl)]; [unfold oset; eauto |]. injection El as <-. auto.
Qed.
Lemma list_set_eff b h vo n v : R b h -> allow OWrite = true -> eff (R b) b (list_set h vo n v).
Proof.
  intros Hb H. unfold list_set. destruct vo; simpl; auto. destruct (vget (ostore h) l) as [[[] vs] |]; simpl; auto.
  destruct (norm_index _ _); simpl; eauto.
Qed.
Lemma list_append_eff b h vo v : R b h -> allow OWrite = true -> eff (R b) b (list_append h vo v).
Proof. intros Hb H. unfold list_append. destruct vo; simpl; auto. destruct (vget (ostore h) l) as [[[] vs] |]; simpl; eauto. Qed.

Lemma effs_ok_nth cs fs f fn fr : effs_ok cs fs = true -> nth_error fs f = Some fn -> nth f cs None = Some fr ->
  forallb (fun x => Nat.leb (length (fparams fn)) x) fr = true /\ forallb (eff_s fr) (fbody fn) = true.
Proof.
  revert fs f. induction cs as [| c cs IH]; intros [| g fs] [| f] H Hf Hc; simpl in *; try discriminate;
    apply andb_true_iff in H as [H1 H2].
  - injection Hf as ->. subst c. apply andb_true_iff in H1. exact H1.
  - eapply IH; eauto.
Qed.

Lemma handler_eff fr x hs hb : forallb (fun hd => forallb (eff_s fr) (snd hd)) hs = true -> find_handler x hs = Some hb ->
  forallb (eff_s fr) hb = true.
Proof.
  intros H F. destruct (find_handler_in x hs hb F) as (cs & Hin). rewrite forallb_forall in H. exact (H _ Hin).
Qed.

Ltac ands := repeat match goal with
  | H : (_ && _)%bool = true |- _ => apply andb_true_iff in H as [? ?]
  | H : negb _ = true |- _ => apply negb_true_iff in H
  end.

Theorem effects_all : forall fuel b,
  (forall e st h, R b h -> eff_e e = true -> eff (after b) b (eval_expr p opq fuel st h e)) /\
  (forall es st h, R b h -> forallb eff_e es = true -> eff (after b) b (eval_args p opq fuel st h es)) /\
  (forall fr s st h, R b h -> fresh b fr st -> eff_s fr s = true -> eff (ended b fr) b (exec_stmt p opq fuel st h s)) /\
  (forall fr ss st h, R b h -> fresh b fr st -> forallb (eff_s fr) ss = true -> eff (ended b fr) b (exec_stmts p opq fuel st h ss)) /\
  (forall f vs h, R b h -> claimed f = true -> eff (after b) b (call p opq fuel f vs h)) /\
  (forall e st h, R b h -> eff_e e = true -> makes_new e = true -> allow OFresh = true ->
     match eval_expr p opq fuel st h e with Ok (v, _) => exists l, v = VRef l /\ olen b <= l | _ => True end).
Proof.
  induction fuel as [| k IH]; intro b; [repeat split; intros; exact I |].
  destruct (IH b) as (IHe & IHa & IHs & IHss & IHc & IHn).
  Ltac ev IH := eapply eff_bind; [apply IH; assumption | intros [? ?] ?; unfold after in *; simpl in * |-; cbn beta iota].
  Ltac evs IH := eapply eff_bind_s; [assumption | apply IH; assumption | intros [? ?] ?; unfold after in *; simpl in * |-; cbn beta iota].
  Ltac done := simpl; split; simpl; first [assumption | eauto].
  repeat split.
  - intros e st h Hh He. destruct e; simpl in He |- *; ands.
    1-3: exact Hh.
    all: try discriminate.
    all: repeat match goal with
      | |- eff _ _ (bind (eval_expr _ _ _ _ _ _) _) => ev IHe
      | |- eff _ _ (bind (eval_args _ _ _ _ _ _) _) => ev IHa
      end.
    all: try (leaf; try (apply IHe; assumption); fail).
    + destruct f as [f | c s | tbl r]; ands; ev IHa.
      * apply IHc; assumption.
      * leaf.
      * destruct l as [| [] vs]; simpl; auto.
        match goal with |- eff _ _ (match oget ?h ?l with _ => _ end) => destruct (oget h l) as [[[c | | | | | |] ws] |] end; simpl; auto.
        destruct (vlookup tbl c) as [f |] eqn:Ev; simpl; auto. apply IHc; [assumption |].
        match goal with H : forallb _ tbl = true |- _ => rewrite forallb_forall in H; rename H into Ht end.
        unfold vlookup in Ev. destruct (find _ tbl) as [[c' f'] |] eqn:Ef; try discriminate.
        injection Ev as <-. apply find_some in Ef as [Ein _]. exact (Ht _ Ein).
    + eapply eff_bind; [apply list_append_eff; assumption | intros h9 H9; exact H9].
    + destruct op0; try discriminate; ands; ev IHa; try (leaf; fail).
      match goal with H : allow (OOther _ _) = true |- eff _ _ (opq ?t _ _ ?vs ?h) => pose proof (Rother _ _ H t vs h) as Ho end.
      destruct (opq _ _ _ _ _) as [[? ?] | | | |]; unfold after; simpl; eauto.
  - intros es st h Hh Hs. destruct es as [| e es]; simpl in Hs |- *; [exact Hh |]. ands. ev IHe. ev IHa. assumption.
  - intros fr s st h Hh Hf Hs. destruct s; simpl in Hs |- *; ands.
    + pose proof (IHe e st h Hh ltac:(assumption)) as He. pose proof (IHn e st h Hh ltac:(assumption)) as Hn.
      destruct (eval_expr p opq k st h e) as [[v h1] | x' h1 | | |]; simpl in *; auto; [| split; assumption].
      split; [| exact He]. simpl.
      match goal with H : (_ || _)%bool = true |- _ => apply orb_true_iff in H as [H | H] end; ands.
      * apply fresh_update_other; assumption.
      * destruct Hn as (l & -> & Hl); [assumption .. |]. apply fresh_update_new; assumption.
    + assert (Hw : allow OWrite = true \/ (allow OFresh = true /\
          match eval_expr p opq k st h o with Ok (v, _) => exists l, v = VRef l /\ olen b <= l | _ => True end)).
      { match goal with H : (_ || _)%bool = true |- _ => apply orb_true_iff in H as [Hw | Hw]; [left; exact Hw | right] end.
        destruct o; try discriminate. ands. split; [assumption |]. destruct k; simpl; [exact I |].
        pose proof (Hf x ltac:(assumption)) as Hx. destruct (sget st x); [exact Hx | exact I]. }
      pose proof (IHe o st h Hh ltac:(assumption)) as Ho.
      destruct (eval_expr p opq k st h o) as [[vo h1] | x' h1 | | |]; simpl in *; auto; [| split; assumption].
      evs IHe. eapply eff_bind; [apply write_field_eff; [assumption | exact Hw] | intros h9 H9; done].
    + evs IHe. done.
    + evs IHe. destruct v; try exact I. destruct b0; apply IHss; assumption.
    + evs IHe. destruct v; try exact I. destruct b0; [| done]. eapply eff_bind; [apply (IHss fr); assumption |].
      intros [st' h' | st' h' | st' h' | v' st' h' | x' st' h'] [? ?]; simpl in *; try (split; assumption);
        (apply IHs; [assumption .. |]; simpl; apply andb_true_iff; auto).
    + evs IHe. evs IHe. destruct v; simpl; auto. destruct v0; simpl; auto.
      destruct (Z.eqb step 0); [done |].
      match goal with |- eff _ _ (if ?c then _ else _) => destruct c end; [| done].
      eapply eff_bind; [apply (IHss fr); auto using fresh_update_other |].
      intros [st' h' | st' h' | st' h' | v' st' h' | x' st' h'] [? ?]; simpl in *; try (split; assumption);
        (apply IHs; [assumption .. |]; simpl; repeat (apply andb_true_iff; split); auto; apply negb_true_iff; assumption).
    + evs IHe. evs IHe. evs IHe. destruct v1; simpl; auto.
      eapply eff_bind_s; [assumption | apply list_set_eff; assumption | intros h9 H9; done].
    + destruct (sget st tmp); [| done]. destruct (sget st k0) as [[] |]; simpl; auto; [| done].
      destruct (list_next h v n); [| done].
      eapply eff_bind; [apply (IHss fr); auto using fresh_update_other |].
      intros [st' h' | st' h' | st' h' | v' st' h' | x' st' h'] [? ?]; simpl in *; try (split; assumption);
        (apply IHs; [assumption .. |]; simpl; repeat (apply andb_true_iff; split); auto; apply negb_true_iff; assumption).
    + discriminate.
    + evs IHa. done.
    + destruct e as [e |]; [evs IHe; done | done].
    + done.
    + rename handlers into hs.
      apply (eff_bind (ended b fr)).
      { eapply eff_bind; [apply (IHss fr); assumption |].
        intros [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1] [? ?]; simpl in *; try (split; assumption).
        - apply IHss; assumption.
        - destruct (find_handler x hs) as [hb |] eqn:Fh; [| split; assumption].
          assert (Hb : forallb (eff_s fr) hb = true) by (eapply handler_eff; eassumption).
          assert (Ha : allow OCatch = true) by (destruct hs; [discriminate | assumption]).
          apply IHss; eauto. }
      intros r [Hr1 Hr2]. destruct (res_state r) as [st1 h1] eqn:Es. simpl in *.
      eapply eff_bind; [apply (IHss fr); eassumption |].
      intros [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x st2 h2] [? ?]; simpl in *; try (split; assumption).
      destruct r; split; assumption.
    + done.
    + done.
    + done.
  - intros fr ss st h Hh Hf Hs. destruct ss as [| s ss]; simpl in Hs |- *; [done |]. ands.
    eapply eff_bind; [apply (IHs fr); assumption |].
    intros [st' h' | st' h' | st' h' | v' st' h' | x' st' h'] [? ?]; simpl in *; try (split; assumption).
    apply IHss; assumption.
  - intros f vs h Hh Hc. simpl. destruct (nth_error (funcs p) f) as [fn |] eqn:Ef; simpl; auto.
    destruct (Nat.eqb _ _) eqn:Hlen; simpl; auto. apply Nat.eqb_eq in Hlen.
    unfold claimed in Hc. destruct (nth f claim None) as [fr |] eqn:Ec; [| discriminate].
    destruct (effs_ok_nth _ _ f fn fr Hok Ef Ec) as [Hfr Hbody].
    destruct (IH h) as (_ & _ & _ & IHss' & _).
    assert (Hf : fresh h fr (bind_args 0 vs empty_store)).
    { intros x Hx. rewrite bind_args_none; [exact I | | apply sget_empty].
      unfold mem in Hx. apply existsb_exists in Hx as (y & Hy & E). apply Nat.eqb_eq in E. subst y.
      rewrite forallb_forall in Hfr. specialize (Hfr x Hy). apply Nat.leb_le in Hfr. lia. }
    pose proof (IHss' fr (fbody fn) (bind_args 0 vs empty_store) h (Rrefl h) Hf Hbody) as H.
    destruct (exec_stmts p opq k _ h (fbody fn)) as [r | | | |]; simpl in *; eauto.
    destruct H as [_ H]. destruct r; unfold after; simpl in *; eauto.
  - intros e st h Hh He Hm Ha. destruct e; try discriminate. destruct f as [| c s |]; try discriminate.
    simpl in He |- *. ands. pose proof (IHa args st h Hh ltac:(assumption)) as Hv.
    destruct (eval_args p opq k st h args) as [[vs h1] | | | |]; simpl in *; auto.
    destruct (nth_error (classes p) c); simpl; auto. destruct (Nat.eqb _ _); simpl; auto.
    exists (olen h1). split; [reflexivity | auto].
Qed.

(** A call of a claimed function leaves a related heap, however it ends. *)
Theorem effects_sound fuel f vs h : claimed f = true ->
  match call p opq fuel f vs h with Ok (_, h') | Exn _ h' => R h h' | _ => True end.
Proof.
  intro Hc. destruct (effects_all fuel h) as (_ & _ & _ & _ & H & _). specialize (H f vs h (Rrefl h) Hc).
  destruct (call p opq fuel f vs h) as [[v h'] | | | |]; exact H.
Qed.

End Effects.

(** ** Pure functions *)

(** Every object of [h] is in [h'] as it was, and nothing was printed. *)
Definition untouched (h h' : heap) : Prop :=
  (exists r, olist h' = olist h ++ r) /\ out h' = out h.

(** The compiler's word for an opaque part's level decides [OOther]: [calm]. *)
Definition allow_pure (calm : bool) (o : op) : bool :=
  match o with OMake _ | OCollection | OText | OFresh => true | OWrite | OPrint | OCatch => false | OOther _ _ => calm end.

Definition pure_ok (p : program) (calm : bool) (claim : list (option (list nat))) : bool := effects_ok p (allow_pure calm) claim.

Lemma untouched_refl h : untouched h h.
Proof. split; [exists []; rewrite app_nil_r; reflexivity | reflexivity]. Qed.

Lemma untouched_trans a b c : untouched a b -> untouched b c -> untouched a c.
Proof.
  intros [[r1 E1] O1] [[r2 E2] O2]. split; [exists (r1 ++ r2); rewrite E2, E1, app_assoc; reflexivity | congruence].
Qed.

Lemma untouched_alloc h o s : untouched h (alloc h o s).
Proof. split; [exists [o]; apply olist_alloc | reflexivity]. Qed.

Lemma untouched_grow a b : untouched a b -> olen a <= olen b.
Proof. intros [[r E] _]. rewrite <- !olen_spec, E, length_app. lia. Qed.

Lemma set_nth_app {A} (l r : list A) i a : length l <= i -> set_nth (l ++ r) i a = l ++ set_nth r (i - length l) a.
Proof.
  revert i. induction l as [| x l IH]; intros i Hi; simpl in *; [rewrite Nat.sub_0_r; reflexivity |].
  destruct i as [| i]; [lia |]. simpl. rewrite IH by lia. reflexivity.
Qed.

Lemma untouched_fresh b h l o g c : untouched b h -> olen b <= l ->
  untouched b (mkheap (oset h l o) (out h) (sites h) g c).
Proof.
  intros [[r E] Ho] Hl. split; [| exact Ho]. exists (set_nth r (l - length (olist b)) o).
  rewrite olist_mk, E, set_nth_app by (rewrite olen_spec; exact Hl). reflexivity.
Qed.

Theorem pure_sound p opq calm claim fuel f vs h :
  pure_ok p calm claim = true -> claimed claim f = true ->
  (calm = true -> forall t rs bs vs h,
     match opq t rs bs vs h with Ok (_, h') | Exn _ h' => untouched h h' | _ => True end) ->
  match call p opq fuel f vs h with Ok (_, h') | Exn _ h' => untouched h h' | _ => True end.
Proof.
  intros H Hc Ho.
  apply (effects_sound p opq (allow_pure calm) claim untouched H);
    first [exact untouched_trans | discriminate | exact Hc | exact (fun rs bs H t => Ho H t rs bs)
      | intros; apply untouched_alloc | exact untouched_refl
      | intros _; exact untouched_grow | intros; apply untouched_fresh; assumption].
Qed.

(** ** Functions that change no object, but may print ([Hir.level]'s [Ordered]) *)

Definition kept_objects (h h' : heap) : Prop := exists r, olist h' = olist h ++ r.

Definition allow_ordered (calm : bool) (o : op) : bool :=
  match o with OPrint => true | _ => allow_pure calm o end.

Definition ordered_ok (p : program) (calm : bool) (claim : list (option (list nat))) : bool :=
  effects_ok p (allow_ordered calm) claim.

Theorem ordered_sound p opq calm claim fuel f vs h :
  ordered_ok p calm claim = true -> claimed claim f = true ->
  (calm = true -> forall t rs bs vs h,
     match opq t rs bs vs h with Ok (_, h') | Exn _ h' => kept_objects h h' | _ => True end) ->
  match call p opq fuel f vs h with Ok (_, h') | Exn _ h' => kept_objects h h' | _ => True end.
Proof.
  intros H Hc Ho.
  assert (Hr : forall h, kept_objects h h) by (intro h0; exists []; rewrite app_nil_r; reflexivity).
  apply (effects_sound p opq (allow_ordered calm) claim kept_objects H).
  - exact Hr.
  - intros a b c [r1 E1] [r2 E2]. exists (r1 ++ r2). rewrite E2, E1, app_assoc. reflexivity.
  - intros. exact (proj1 (untouched_alloc _ _ _)).
  - intros. exact (proj1 (untouched_alloc _ _ _)).
  - intros. exact (proj1 (untouched_alloc _ _ _)).
  - discriminate.
  - intros _ h0 vs0. exists []. rewrite app_nil_r. reflexivity.
  - discriminate.
  - exact (fun rs bs H t => Ho H t rs bs).
  - intros _ a b [r E]. rewrite <- !olen_spec, E, length_app. lia.
  - intros _ b h0 l o Hb Hl. exact (proj1 (untouched_fresh b (mkheap (ostore h0) (out b) (sites h0) (gs h0) (cur h0)) l o (gs h0) (cur h0) (conj Hb eq_refl) Hl)).
  - exact Hc.
Qed.

(** ** Functions that allocate nothing *)

(** Every object [h'] has beyond [h]'s was made at a site of [FS] (a frame's). *)
Definition only_at (FS : list nat) (h h' : heap) : Prop :=
  exists r, vlist (sites h') = vlist (sites h) ++ r /\ Forall (fun s => exists k, s = Some k /\ mem k FS = true) r.

Definition allow_noalloc (calm : bool) (FS : list nat) (o : op) : bool :=
  match o with OMake s => mem s FS | OCollection | OText | OFresh => false | OWrite | OPrint | OCatch => true | OOther _ _ => calm end.

Definition noalloc_ok (p : program) (calm : bool) (FS : list nat) (claim : list (option (list nat))) : bool :=
  effects_ok p (allow_noalloc calm FS) claim.

Lemma only_at_same FS h os o g c : only_at FS h (mkheap os o (sites h) g c).
Proof. exists []. simpl. rewrite app_nil_r. auto. Qed.

Theorem noalloc_sound p opq calm FS claim fuel f vs h :
  noalloc_ok p calm FS claim = true -> claimed claim f = true ->
  (calm = true -> forall t rs bs vs h,
     match opq t rs bs vs h with Ok (_, h') | Exn _ h' => only_at FS h h' | _ => True end) ->
  match call p opq fuel f vs h with Ok (_, h') | Exn _ h' => only_at FS h h' | _ => True end.
Proof.
  intros H Hc Ho. apply (effects_sound p opq (allow_noalloc calm FS) claim (only_at FS) H).
  - intros h0. exists []. rewrite app_nil_r. auto.
  - intros a b c (r1 & E1 & F1) (r2 & E2 & F2). exists (r1 ++ r2). rewrite E2, E1, app_assoc.
    split; [reflexivity | apply Forall_app; auto].
  - intros s Hs h0 c vs0. exists [Some s]. split; [apply vlist_push | constructor; [exists s; auto | constructor]].
  - discriminate.
  - discriminate.
  - intros _ h0 os. apply only_at_same.
  - intros _ h0 vs0. apply only_at_same.
  - intros _ h0 x. apply only_at_same.
  - exact (fun rs bs H t => Ho H t rs bs).
  - discriminate.
  - discriminate.
  - exact Hc.
Qed.

(** ** Examples

    The class [C] with one [int] field. Function 0 is its [__init__]: it makes the object in
    local 1, then stores in it. Function 1 calls it. Function 2 stores in the object it is given. *)
Definition effects_prog : program :=
  {| classes := [{| cfields := [TInt] |}];
     funcs := [{| fparams := [TInt]; fextra := [TClass 0]; fret := TClass 0;
                  fbody := [Assign 1 (Call (Ctor 0 7) [Int 0]); SetField (Local 1) 0 0 (Local 0);
                            Return (Some (Local 1))] |};
               {| fparams := []; fextra := []; fret := TInt;
                  fbody := [Return (Some (Field (Call (Func 0) [Int 3]) 0 0))] |};
               {| fparams := [TClass 0]; fextra := []; fret := TNone;
                  fbody := [SetField (Local 0) 0 0 (Int 1)] |}];
     meta := [];
     rt := {| float_repr := fun _ => []; float_of_z := fun _ => PrimFloat.of_uint63 0%uint63;
              float_parse := fun _ => None; float_trunc := fun _ => None;
              float_op := fun _ _ => None; str_op := fun _ _ => None; bname := fun _ => [];
              fmt_int := fun _ _ => None; fmt_float := fun _ _ => None; fmt_str := fun _ _ => None;
              codec := fun _ _ => (5, []); float_err := fun _ _ => (3, []); fmt_check := fun _ _ => (0, []) |} |}.

(** The [__init__] and its caller are pure: what they write is new. *)
Example init_pure : pure_ok effects_prog false [Some [1]; Some []; None] = true.
Proof. vm_compute. reflexivity. Qed.

(** Without the local named as fresh, or for an object that was given (a parameter is never
    fresh), the store refuses the claim. *)
Example store_impure :
  map (pure_ok effects_prog false) [[Some []; None; None]; [None; None; Some []]; [None; None; Some [0]]] = [false; false; false].
Proof. vm_compute. reflexivity. Qed.

(** Nothing is allocated where site 7 is a frame's; elsewhere the [__init__] allocates. *)
Example init_noalloc : map (fun FS => noalloc_ok effects_prog false FS [Some []; Some []; Some []]) [[7]; []] = [true; false].
Proof. vm_compute. reflexivity. Qed.
