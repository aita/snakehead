(* SPDX-License-Identifier: MIT *)
(** * Fields read before they are set

    An object is made whole, then its [__init__] (its base's inside it) gives it its fields one by
    one. Code that has the object before the last one, an override the base's [__init__] calls for
    instance, may read a field that is not there: CPython's [AttributeError]. The compiler names
    the fields this can happen to ([cls.maybe_unset]), whose reads test a bit, and reads every
    other field directly. This file checks that naming, class by class.

    The construction of an object is a command [cmd]: what the [__init__]s do to the object's
    fields, everything else forgotten. A test may go either way, a loop run any number of times, an
    exception be raised at any [Fail] or [See]. [See] stands for whatever lets other code have the
    object ([self] passed on, stored, or a method called on it): that code runs at once or later,
    may read any field, set fields, and raise.

    Theorem [unset_sound]: for a construction the check [unset_ok] accepts, each time other code
    gets the object, and once it is made, every field is set but those named; and a field the
    [__init__]s read themselves is set, or named. A field once set stays set (there is no [del]
    of a field), so that a direct read of a field that is not named finds it. *)

From Stdlib Require Import List Bool PeanoNat.
Import ListNotations.

Inductive cmd : Type :=
| Skip
| Seq (a b : cmd)
| Set_ (i : nat)  (** [self.f = v] *)
| Read (i : nat)  (** [self.f] in the [__init__] itself *)
| See  (** other code gets the object *)
| Fail  (** what may raise *)
| Throw  (** [raise] *)
| Leave  (** [return] *)
| Jump  (** [break] or [continue] *)
| Choose (a b : cmd)  (** an [if] *)
| Loop (a : cmd)
| Guard (body handler orelse fin : cmd)  (** the handler may not catch the exception *)
| Base (a : cmd).  (** [super().__init__()]: a [return] in it ends it alone *)

Inductive exit : Type := Normal | Returned | Jumped | Raised.

(** What a run shows of the object: other code got it, or a field was read, with the fields set
    at that moment. *)
Inductive event : Type := Seen (set : list nat) | Got (i : nat) (set : list nat).

Inductive run : cmd -> list nat -> exit -> list nat -> list event -> Prop :=
| RSkip t : run Skip t Normal t []
| RSeq a b t t1 t2 x e1 e2 : run a t Normal t1 e1 -> run b t1 x t2 e2 -> run (Seq a b) t x t2 (e1 ++ e2)
| RSeqStop a b t t1 x e : run a t x t1 e -> x <> Normal -> run (Seq a b) t x t1 e
| RSet i t : run (Set_ i) t Normal (i :: t) []
| RRead i t : run (Read i) t Normal t [Got i t]
| RReadUnset i t : run (Read i) t Raised t [Got i t]
| RSee t t' x : incl t t' -> x = Normal \/ x = Raised -> run See t x t' [Seen t]
| RFail t x : x = Normal \/ x = Raised -> run Fail t x t []
| RThrow t : run Throw t Raised t []
| RLeave t : run Leave t Returned t []
| RJump t : run Jump t Jumped t []
| RIfTrue a b t x t' e : run a t x t' e -> run (Choose a b) t x t' e
| RIfFalse a b t x t' e : run b t x t' e -> run (Choose a b) t x t' e
| RLoopEnd a t : run (Loop a) t Normal t []
| RLoopStep a t x t1 e1 y t2 e2 :
    run a t x t1 e1 -> x = Normal \/ x = Jumped -> run (Loop a) t1 y t2 e2 -> run (Loop a) t y t2 (e1 ++ e2)
| RLoopOut a t x t1 e : run a t x t1 e -> x = Returned \/ x = Raised -> run (Loop a) t x t1 e
| RGuard b h o f t x t1 e1 y t2 e2 :
    guarded b h o t x t1 e1 -> run f t1 y t2 e2 ->
    run (Guard b h o f) t (match y with Normal => x | _ => y end) t2 (e1 ++ e2)
| RBase a t x t' e : run a t x t' e -> run (Base a) t (match x with Returned => Normal | _ => x end) t' e

(** A [try] before its [finally]. *)
with guarded : cmd -> cmd -> cmd -> list nat -> exit -> list nat -> list event -> Prop :=
| GElse b h o t t1 e1 x t2 e2 : run b t Normal t1 e1 -> run o t1 x t2 e2 -> guarded b h o t x t2 (e1 ++ e2)
| GCaught b h o t t1 e1 x t2 e2 : run b t Raised t1 e1 -> run h t1 x t2 e2 -> guarded b h o t x t2 (e1 ++ e2)
| GOut b h o t x t1 e : run b t x t1 e -> x <> Normal -> guarded b h o t x t1 e.

Scheme run_ind2 := Induction for run Sort Prop
  with guarded_ind2 := Induction for guarded Sort Prop.
Combined Scheme run_guarded_ind from run_ind2, guarded_ind2.

(** ** The check: the fields surely set, forwards *)

Definition memb (i : nat) (l : list nat) : bool := existsb (Nat.eqb i) l.

(** The fields set where two ways meet; [None]: no way gets there. *)
Definition meet (a b : option (list nat)) : option (list nat) :=
  match a, b with
  | None, c | c, None => c
  | Some x, Some y => Some (filter (fun i => memb i y) x)
  end.

Definition add (a : option (list nat)) (l : list nat) : option (list nat) :=
  match a with Some x => Some (x ++ l) | None => None end.

Section Check.

Variable named : list nat.  (** the fields that may be unset *)
Variable all : list nat.  (** the object's fields *)

Definition enough (s : list nat) : bool := forallb (fun i => memb i named || memb i s) all.

(** From the fields surely set before: those surely set where the command ends, and where it
    returns. [None]: something it does breaks the claim. *)
Fixpoint ana (c : cmd) (s : list nat) : option (option (list nat) * option (list nat)) :=
  match c with
  | Skip | Fail => Some (Some s, None)
  | Seq a b =>
    match ana a s with
    | Some (Some s1, r1) =>
      match ana b s1 with Some (n, r2) => Some (n, meet r1 r2) | None => None end
    | o => o
    end
  | Set_ i => Some (Some (i :: s), None)
  | Read i => if memb i named || memb i s then Some (Some s, None) else None
  | See => if enough s then Some (Some s, None) else None
  | Throw | Jump => Some (None, None)
  | Leave => Some (None, Some s)
  | Choose a b =>
    match ana a s, ana b s with
    | Some (n1, r1), Some (n2, r2) => Some (meet n1 n2, meet r1 r2)
    | _, _ => None
    end
  | Loop a => match ana a s with Some (_, r) => Some (Some s, r) | None => None end
  | Guard b h o f =>
    match ana b s, ana h s, ana f s with
    | Some (nb, rb), Some (nh, rh), Some (nf, rf) =>
      match (match nb with Some s1 => ana o s1 | None => Some (None, None) end) with
      | Some (no, ro) =>
        match nf with
        | Some sf => Some (add (meet no nh) sf, meet (add (meet rb (meet rh ro)) sf) rf)
        | None => Some (None, rf)
        end
      | None => None
      end
    | _, _, _ => None
    end
  | Base a => match ana a s with Some (n, r) => Some (meet n r, None) | None => None end
  end.

(** The construction [c] of an object with the fields [all] breaks no claim, and leaves every
    field that is not in [named] set. *)
Definition unset_ok (c : cmd) : bool :=
  match ana c [] with
  | Some (n, r) => match meet n r with Some s => enough s | None => true end
  | None => false
  end.

(** ** Soundness *)

Definition fine (s : list nat) : Prop := forall i, In i all -> In i named \/ In i s.

Definition event_ok (e : event) : Prop :=
  match e with Seen s => fine s | Got i s => In i named \/ In i s end.

(** What the analysis' answer promises of a way out with the fields [t] set. *)
Definition within (o : option (list nat)) (t : list nat) : Prop := exists s, o = Some s /\ incl s t.

Definition promised (n r : option (list nat)) (x : exit) (t : list nat) : Prop :=
  match x with Normal => within n t | Returned => within r t | _ => True end.

Lemma memb_In i l : memb i l = true <-> In i l.
Proof.
  unfold memb. rewrite existsb_exists. split.
  - intros (x & Hx & E). apply Nat.eqb_eq in E. subst. exact Hx.
  - intro H. exists i. split; [exact H | apply Nat.eqb_refl].
Qed.

Lemma enough_fine s t : enough s = true -> incl s t -> fine t.
Proof.
  unfold enough. intros H Ht i Hi. rewrite forallb_forall in H. specialize (H i Hi).
  apply orb_true_iff in H as [H | H]; apply memb_In in H; auto.
Qed.

Lemma within_meet_l a b t : within a t -> within (meet a b) t.
Proof.
  intros (s & -> & H). destruct b as [y |]; simpl; [| exists s; auto].
  eexists. split; [reflexivity |]. intros i Hi. apply filter_In in Hi as [Hi _]. auto.
Qed.

Lemma within_meet_r a b t : within b t -> within (meet a b) t.
Proof.
  intros (s & -> & H). destruct a as [x |]; simpl; [| exists s; auto].
  eexists. split; [reflexivity |]. intros i Hi. apply filter_In in Hi as [_ Hi]. apply memb_In in Hi. auto.
Qed.

Lemma within_add a l t t' : within a t -> incl t t' -> incl l t' -> within (add a l) t'.
Proof.
  intros (s & -> & H) Ht Hl. exists (s ++ l). split; [reflexivity |]. apply incl_app; eauto using incl_tran.
Qed.

Hint Resolve within_meet_l within_meet_r : core.

Theorem ana_sound :
  (forall c t x t' es, run c t x t' es ->
     incl t t' /\ forall s n r, ana c s = Some (n, r) -> incl s t -> Forall event_ok es /\ promised n r x t') /\
  (forall b h o t x t' es, guarded b h o t x t' es ->
     incl t t' /\ forall s nb rb nh rh no ro,
       ana b s = Some (nb, rb) -> ana h s = Some (nh, rh) ->
       (match nb with Some s1 => ana o s1 | None => Some (None, None) end) = Some (no, ro) -> incl s t ->
       Forall event_ok es /\ promised (meet no nh) (meet rb (meet rh ro)) x t').
Proof.
  apply run_guarded_ind.
  - (* Skip *) intros t. split; [apply incl_refl |]. intros s n r H Hs. injection H as <- <-. split; [constructor | exists s; auto].
  - (* Seq *) intros a b t t1 t2 x e1 e2 _ [M1 IH1] _ [M2 IH2]. split; [eauto using incl_tran |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[[s1 |] r1] |] eqn:Ea; try discriminate.
    + destruct (ana b s1) as [[n2 r2] |] eqn:Eb; [| discriminate]. injection H as <- <-.
      destruct (IH1 _ _ _ Ea Hs) as [F1 (s1' & E1 & H1)]. injection E1 as <-.
      destruct (IH2 _ _ _ Eb H1) as [F2 P2]. split; [apply Forall_app; auto |]. destruct x; simpl in *; auto.
    + destruct (IH1 _ _ _ Ea Hs) as [_ (s1' & E1 & _)]. discriminate.
  - intros a b t t1 x e _ [M1 IH1] Hx. split; [exact M1 |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[[s1 |] r1] |] eqn:Ea; try discriminate; destruct (IH1 _ _ _ Ea Hs) as [F1 P1].
    + destruct (ana b s1) as [[n2 r2] |] eqn:Eb; [| discriminate]. injection H as <- <-.
      split; [exact F1 |]. destruct x; simpl in *; auto. congruence.
    + injection H as <- <-. split; [exact F1 | exact P1].
  - (* Set *) intros i t. split; [apply incl_tl, incl_refl |]. intros s n r H Hs. injection H as <- <-.
    split; [constructor |]. exists (i :: s). split; [reflexivity |]. apply incl_cons; [left; reflexivity | apply incl_tl; exact Hs].
  - (* Read *) intros i t. split; [apply incl_refl |]. intros s n r H Hs. simpl in H.
    destruct (memb i named || memb i s) eqn:E; [| discriminate]. injection H as <- <-. split; [| exists s; auto].
    constructor; [| constructor]. simpl. apply orb_true_iff in E as [E | E]; apply memb_In in E; auto.
  - intros i t. split; [apply incl_refl |]. intros s n r H Hs. simpl in H.
    destruct (memb i named || memb i s) eqn:E; [| discriminate]. split; [| exact I].
    constructor; [| constructor]. simpl. apply orb_true_iff in E as [E | E]; apply memb_In in E; auto.
  - (* See *) intros t t' x Ht Hx. split; [exact Ht |]. intros s n r H Hs. simpl in H.
    destruct (enough s) eqn:E; [| discriminate]. injection H as <- <-.
    split; [constructor; [exact (enough_fine _ _ E Hs) | constructor] |].
    destruct Hx as [-> | ->]; [exists s; eauto using incl_tran | exact I].
  - (* Fail *) intros t x Hx. split; [apply incl_refl |]. intros s n r H Hs. injection H as <- <-.
    split; [constructor |]. destruct Hx as [-> | ->]; [exists s; auto | exact I].
  - intros t. split; [apply incl_refl |]. intros s n r H Hs. split; [constructor | exact I].
  - (* Leave *) intros t. split; [apply incl_refl |]. intros s n r H Hs. injection H as <- <-. split; [constructor | exists s; auto].
  - intros t. split; [apply incl_refl |]. intros s n r H Hs. split; [constructor | exact I].
  - (* Choose *) intros a b t x t' e _ [M IH]. split; [exact M |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[n1 r1] |] eqn:Ea; [| discriminate]. destruct (ana b s) as [[n2 r2] |]; [| discriminate].
    injection H as <- <-. destruct (IH _ _ _ Ea Hs) as [F P]. split; [exact F |]. destruct x; simpl in *; auto.
  - intros a b t x t' e _ [M IH]. split; [exact M |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[n1 r1] |]; [| discriminate]. destruct (ana b s) as [[n2 r2] |] eqn:Eb; [| discriminate].
    injection H as <- <-. destruct (IH _ _ _ Eb Hs) as [F P]. split; [exact F |]. destruct x; simpl in *; auto.
  - (* Loop *) intros a t. split; [apply incl_refl |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[n1 r1] |]; [| discriminate]. injection H as <- <-. split; [constructor | exists s; auto].
  - intros a t x t1 e1 y t2 e2 _ [M1 IH1] _ _ [M2 IH2]. split; [eauto using incl_tran |]. intros s n r H Hs.
    destruct (IH2 _ _ _ H (incl_tran Hs M1)) as [F2 P2]. simpl in H.
    destruct (ana a s) as [[n1 r1] |] eqn:Ea; [| discriminate]. destruct (IH1 _ _ _ Ea Hs) as [F1 _].
    split; [apply Forall_app; auto | exact P2].
  - intros a t x t1 e _ [M IH] Hx. split; [exact M |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[n1 r1] |] eqn:Ea; [| discriminate]. injection H as <- <-. destruct (IH _ _ _ Ea Hs) as [F P].
    split; [exact F |]. destruct Hx as [-> | ->]; [exact P | exact I].
  - (* Guard *) intros b h o f t x t1 e1 y t2 e2 _ [M1 IH1] _ [M2 IH2]. split; [eauto using incl_tran |]. intros s n r H Hs. simpl in H.
    destruct (ana b s) as [[nb rb] |] eqn:Eb; [| discriminate]. destruct (ana h s) as [[nh rh] |] eqn:Eh; [| discriminate].
    destruct (ana f s) as [[nf rf] |] eqn:Ef; [| discriminate].
    destruct (match nb with Some s1 => ana o s1 | None => Some (None, None) end) as [[no ro] |] eqn:Eo; [| discriminate].
    destruct (IH1 _ _ _ _ _ _ _ Eb Eh Eo Hs) as [F1 P1]. destruct (IH2 _ _ _ Ef (incl_tran Hs M1)) as [F2 P2].
    split; [apply Forall_app; auto |].
    destruct nf as [sf |]; injection H as <- <-.
    + destruct y; simpl in *; auto. destruct P2 as (s2 & E2 & H2). injection E2 as <-.
      destruct x; simpl in *; auto; [| apply within_meet_l]; eapply within_add; eauto.
    + destruct y; simpl in *; auto. destruct P2 as (s2 & E2 & _). discriminate.
  - (* Base *) intros a t x t' e _ [M IH]. split; [exact M |]. intros s n r H Hs. simpl in H.
    destruct (ana a s) as [[n1 r1] |] eqn:Ea; [| discriminate]. injection H as <- <-. destruct (IH _ _ _ Ea Hs) as [F P].
    split; [exact F |]. destruct x; simpl in *; auto.
  - (* else *) intros b h o t t1 e1 x t2 e2 _ [M1 IH1] _ [M2 IH2]. split; [eauto using incl_tran |].
    intros s nb rb nh rh no ro Eb Eh Eo Hs. destruct (IH1 _ _ _ Eb Hs) as [F1 (s1 & E1 & H1)]. subst nb.
    destruct (IH2 _ _ _ Eo H1) as [F2 P2]. split; [apply Forall_app; auto |]. destruct x; simpl in *; auto.
  - intros b h o t t1 e1 x t2 e2 _ [M1 IH1] _ [M2 IH2]. split; [eauto using incl_tran |].
    intros s nb rb nh rh no ro Eb Eh Eo Hs. destruct (IH1 _ _ _ Eb Hs) as [F1 _].
    destruct (IH2 _ _ _ Eh (incl_tran Hs M1)) as [F2 P2]. split; [apply Forall_app; auto |]. destruct x; simpl in *; auto.
  - intros b h o t x t1 e _ [M IH] Hx. split; [exact M |].
    intros s nb rb nh rh no ro Eb Eh Eo Hs. destruct (IH _ _ _ Eb Hs) as [F P]. split; [exact F |]. destruct x; simpl in *; auto. congruence.
Qed.

Theorem unset_sound c x t es : unset_ok c = true -> run c [] x t es ->
  Forall event_ok es /\ (x = Normal \/ x = Returned -> fine t).
Proof.
  unfold unset_ok. intros H Hr. destruct (ana c []) as [[n r] |] eqn:E; [| discriminate].
  destruct (proj2 (proj1 ana_sound _ _ _ _ _ Hr) _ _ _ E (incl_refl _)) as [F P]. split; [exact F |]. intro Hx.
  assert (Hw : within (meet n r) t) by (destruct Hx as [-> | ->]; simpl in P; auto).
  destruct Hw as (s & Es & Hs). rewrite Es in H. exact (enough_fine _ _ H Hs).
Qed.

End Check.

(** ** Examples: [class C(B)], whose [__init__] calls [super().__init__()], then sets field 1; the
    base's sets field 0, then calls a method. *)
Definition late : cmd := Seq (Base (Seq (Set_ 0) See)) (Set_ 1).

(** The method called may be an override of [C]'s that reads field 1: it must be named. *)
Example late_named : map (fun named => unset_ok named [0; 1] late) [[]; [0]; [1]] = [false; false; true].
Proof. reflexivity. Qed.

(** A [return] on one path: the field set after it is not always there. *)
Example early_return : map (fun named => unset_ok named [0] (Seq (Choose Leave Skip) (Set_ 0))) [[]; [0]] = [false; true].
Proof. reflexivity. Qed.

(** An exception that ends the construction before anything saw the object leaves none. *)
Example raising : unset_ok [] [0] (Seq (Seq Fail (Set_ 0)) See) = true.
Proof. reflexivity. Qed.
