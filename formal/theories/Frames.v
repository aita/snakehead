(* SPDX-License-Identifier: MIT *)
(** * Frames of the shadow stack, and functions without one

    The collector runs at a safe point of compiled code, and then finds the locals of the functions
    under way only in the slots of their frames (docs/memory.md, "The shadow stack"). So a function
    keeps in a slot every reference that it reads after something in which a collection may run. The
    compiler decides for each function whether one may run while the function does ([Effects.func_steps]:
    "it steps"); one that does not step has no frame, and a call of it is no place its
    caller must keep anything for. A mistake is silent: an object still in use is freed.

    What must hold, and what this file proves enough:

    - [closed]: a function steps if its body has a safe point, runs what is not known, or calls a
      function that steps, any that the call may reach (each override), whatever form the call has: an
      expression, or a statement as [super().__init__()]. Under a frame of the runtime that is not
      rooted ([Unrooted]) no safe point does anything. Theorem [quiet_sound]: no collection runs
      during a call of a function that does not step.
    - [frame_ok]: each reference read, passed, returned or put in a slot is one that was made or
      got since the last place where a collection may run, or that a slot has held since then. This
      counts the references that no local of the program names: a new object while its [__init__] runs is
      one ([snakehead::init] keeps it in no slot, [snakehead::init_rooted] does). Theorem
      [frames_sound]: then no freed object is ever read, whatever a collection frees that no slot of a
      frame under way holds.

    The model is stricter than the collector: it may free an object that the heap still refers to, so
    one read from a field is a new reference ([Get]), valid until the next collection. An exception is
    the way out its test takes in the C++ ([Jump], [Leave]). *)

From Stdlib Require Import List Bool PeanoNat Lia.
Import ListNotations.

Inductive cmd : Type :=
| Skip
| Seq (a b : cmd)
| New (x : nat)  (** a new object *)
| Get (x : nat)  (** an object from elsewhere: a field, an element, a module's variable *)
| Copy (x y : nat)  (** [x = y] *)
| Read (x : nat)
| Slot (x : nat)  (** the local's slot takes its value *)
| Unslot (x : nat)
| Point  (** a safe point *)
| Any  (** code that is not known, which may have safe points *)
| Call (x : nat) (fs : list nat) (args : list nat)  (** [x] = one of the functions [fs], by the class of the object *)
| Unrooted (a : cmd)  (** run by a frame of the runtime that holds references in no slot *)
| Choose (a b : cmd)
| Loop (a : cmd)
| Jump  (** [break], [continue] *)
| Leave  (** [return] with no reference, or with an exception pending *)
| Ret (x : nat).

Inductive out : Type := Normal | Jumped | Left (v : option nat).

Record state : Type := mkstate {
  loc : nat -> option nat;  (** the locals' objects, by number *)
  slot : nat -> option nat;
  freed : nat -> Prop;
  next : nat  (** the objects made so far are those below *)
}.

Inductive event : Type :=
| Used (o : nat) (gone : nat -> Prop)  (** the object, and what was freed by then *)
| Collected.

Definition event_ok (e : event) : Prop := match e with Used o gone => ~ gone o | Collected => True end.

Definition upd {A} (m : nat -> A) (x : nat) (v : A) : nat -> A := fun y => if Nat.eqb y x then v else m y.

Definition uses (s : state) (x : nat) : list event :=
  match loc s x with Some o => [Used o (freed s)] | None => [] end.

Definition slotted (s : state) (o : nat) : Prop := exists x, slot s x = Some o.

(** A collection: it may free any object that is in no slot, of this frame or of those under it
    ([kept]). *)
Definition collection (kept : nat -> Prop) (s : state) (gone : nat -> Prop) : Prop :=
  (forall o, freed s o -> gone o) /\
  (forall o, gone o -> freed s o \/ (~ kept o /\ ~ slotted s o /\ o < next s)).

Section Program.
Variable funcs : list cmd.

(** [on]: whether safe points take steps. The locals of a function called are its parameters, in
    their order. *)
Inductive run : bool -> (nat -> Prop) -> cmd -> state -> out -> state -> list event -> Prop :=
| RSkip on K s : run on K Skip s Normal s []
| RSeq on K a b s s1 es1 r s2 es2 : run on K a s Normal s1 es1 -> run on K b s1 r s2 es2 ->
    run on K (Seq a b) s r s2 (es1 ++ es2)
| RSeqOut on K a b s r s1 es : run on K a s r s1 es -> r <> Normal -> run on K (Seq a b) s r s1 es
| RNew on K x s :
    run on K (New x) s Normal (mkstate (upd (loc s) x (Some (next s))) (slot s) (freed s) (S (next s))) []
| RGet on K x v s : (forall o, v = Some o -> ~ freed s o) ->
    run on K (Get x) s Normal (mkstate (upd (loc s) x v) (slot s) (freed s) (next s)) []
| RCopy on K x y s :
    run on K (Copy x y) s Normal (mkstate (upd (loc s) x (loc s y)) (slot s) (freed s) (next s)) (uses s y)
| RRead on K x s : run on K (Read x) s Normal s (uses s x)
| RSlot on K x s :
    run on K (Slot x) s Normal (mkstate (loc s) (upd (slot s) x (loc s x)) (freed s) (next s)) (uses s x)
| RUnslot on K x s :
    run on K (Unslot x) s Normal (mkstate (loc s) (upd (slot s) x None) (freed s) (next s)) []
| RPointNone on K s : run on K Point s Normal s []  (** no step was due, or none is taken here *)
| RPoint K s gone : collection K s gone ->
    run true K Point s Normal (mkstate (loc s) (slot s) gone (next s)) [Collected]
| RAnyNone on K s n : next s <= n -> run on K Any s Normal (mkstate (loc s) (slot s) (freed s) n) []
| RAny K s gone n : collection K s gone -> next s <= n ->
    run true K Any s Normal (mkstate (loc s) (slot s) gone n) [Collected]
| RCall on K x fs args s f body r s1 es : In f fs -> nth_error funcs f = Some body ->
    run on (fun o => K o \/ slotted s o) body
        (mkstate (fun i => match nth_error args i with Some y => loc s y | None => None end) (fun _ => None) (freed s) (next s)) r s1 es ->
    run on K (Call x fs args) s Normal
        (mkstate (upd (loc s) x (match r with Left v => v | _ => None end)) (slot s) (freed s1) (next s1))
        (flat_map (uses s) args ++ es)
| RUnrooted on K a s r s1 es : run false K a s r s1 es -> run on K (Unrooted a) s r s1 es
| RChooseL on K a b s r s1 es : run on K a s r s1 es -> run on K (Choose a b) s r s1 es
| RChooseR on K a b s r s1 es : run on K b s r s1 es -> run on K (Choose a b) s r s1 es
| RLoopEnd on K a s : run on K (Loop a) s Normal s []
| RLoopStep on K a s r s1 es1 r2 s2 es2 : run on K a s r s1 es1 -> (r = Normal \/ r = Jumped) ->
    run on K (Loop a) s1 r2 s2 es2 -> run on K (Loop a) s r2 s2 (es1 ++ es2)
| RLoopLeave on K a s v s1 es : run on K a s (Left v) s1 es -> run on K (Loop a) s (Left v) s1 es
| RJump on K s : run on K Jump s Jumped s []
| RLeave on K s : run on K Leave s (Left None) s []
| RRet on K x s : run on K (Ret x) s (Left (loc s x)) s (uses s x).

(** ** Which functions step *)
Variable steps : list bool.

(** (a function that is not known steps) *)
Definition steps_of (f : nat) : bool := nth f steps true.

(** Whether a collection may run while [c] does. *)
Fixpoint may (c : cmd) : bool :=
  match c with
  | Point | Any => true
  | Call _ fs _ => existsb steps_of fs
  | Seq a b | Choose a b => may a || may b
  | Loop a => may a
  | _ => false
  end.

Definition closed : bool :=
  forallb (fun f => match nth_error funcs f with Some c => implb (may c) (steps_of f) | None => true end) (seq 0 (length funcs)).

Lemma closed_step f c : closed = true -> nth_error funcs f = Some c -> steps_of f = false -> may c = false.
Proof.
  intros H E F. unfold closed in H. rewrite forallb_forall in H.
  assert (L : f < length funcs) by (apply nth_error_Some; rewrite E; discriminate).
  specialize (H f ltac:(apply in_seq; lia)). rewrite E, F in H. destruct (may c); [discriminate | reflexivity].
Qed.

Lemma uses_no_collection s x : ~ In Collected (uses s x).
Proof. unfold uses. destruct (loc s x); simpl; [intros [H | []]; discriminate | tauto]. Qed.

(** No collection runs where none may, nor under an unrooted frame. *)
Lemma run_quiet on K c s r s' es : closed = true -> run on K c s r s' es ->
  on = false \/ may c = false -> freed s' = freed s /\ ~ In Collected es.
Proof.
  intros Hc H. induction H; intros Q; simpl in Q |- *;
    try (split; [reflexivity | apply uses_no_collection || tauto]).
  - assert (Q1 : on = false \/ may a = false) by (destruct Q as [| Q]; [auto | apply orb_false_iff in Q; tauto]).
    assert (Q2 : on = false \/ may b = false) by (destruct Q as [| Q]; [auto | apply orb_false_iff in Q; tauto]).
    destruct (IHrun1 Q1) as [F1 E1]. destruct (IHrun2 Q2) as [F2 E2].
    split; [congruence | rewrite in_app_iff; tauto].
  - apply IHrun. destruct Q as [| Q]; [auto | apply orb_false_iff in Q; tauto].
  - destruct Q; discriminate.
  - destruct Q; discriminate.
  - destruct IHrun as [F E].
    { destruct Q as [| Q]; [auto |]. right. apply (closed_step f); [exact Hc | assumption |].
      destruct (steps_of f) eqn:S; [| reflexivity]. rewrite <- Q. symmetry. apply existsb_exists. eauto. }
    split; [exact F |]. rewrite in_app_iff, in_flat_map. intros [(y & _ & Hy) | Hy]; [exact (uses_no_collection s y Hy) | tauto].
  - apply IHrun. auto.
  - apply IHrun. destruct Q as [| Q]; [auto | apply orb_false_iff in Q; tauto].
  - apply IHrun. destruct Q as [| Q]; [auto | apply orb_false_iff in Q; tauto].
  - destruct (IHrun1 Q) as [F1 E1]. destruct (IHrun2 Q) as [F2 E2].
    split; [congruence | rewrite in_app_iff; tauto].
  - apply IHrun. exact Q.
Qed.

(** ** What a frame keeps

    What is known where the C++ stands: the locals whose object is not freed, and those whose slot
    has their value. *)
Definition known : Type := (list nat * list nat)%type.

Definition mem (x : nat) (l : list nat) : bool := existsb (Nat.eqb x) l.
Definition without (x : nat) (l : list nat) : list nat := filter (fun y => negb (Nat.eqb y x)) l.
Definition both (a b : list nat) : list nat := filter (fun x => mem x b) a.
Definition sub (a b : list nat) : bool := forallb (fun x => mem x b) a.

Definition meet (a b : known) : known := (both (fst a) (fst b), both (snd a) (snd b)).
Definition below (a b : known) : bool := sub (fst a) (fst b) && sub (snd a) (snd b).

(** ([None]: that way out is not taken) *)
Definition join (a b : option known) : option known :=
  match a, b with Some a, Some b => Some (meet a b) | None, b => b | a, None => a end.
Definition under (a : known) (b : option known) : bool := match b with Some b => below a b | None => true end.

(** The state at the head of a loop, which each step leaves as it was: found from above, in at
    most [n] rounds. *)
Fixpoint settle (step : known -> option (option known * option known)) (n : nat) (a : known) : option known :=
  match step a with
  | None => None
  | Some (e, j) =>
    if under a e && under a j then Some a
    else match n with 0 => None | S n => match join (Some a) (join e j) with Some b => settle step n b | None => None end end
  end.

(** Where [c] ends normally, and where it jumps. *)
Fixpoint chk (c : cmd) (a : known) : option (option known * option known) :=
  let '(v, r) := a in
  let ok x k := if mem x v then Some (Some k, None) else None in
  match c with
  | Skip => Some (Some a, None)
  | Seq c1 c2 =>
    match chk c1 a with
    | Some (Some b, j) => match chk c2 b with Some (e, j') => Some (e, join j j') | None => None end
    | other => other
    end
  | New x | Get x => Some (Some (x :: v, without x r), None)
  | Copy x y => ok y (x :: v, without x r)
  | Read x => ok x a
  | Slot x => ok x (v, x :: r)
  | Unslot x => Some (Some (v, without x r), None)
  | Point | Any => Some (Some (both v r, r), None)
  | Call x fs args =>
    if forallb (fun y => mem y v) args
    then Some (Some (x :: (if existsb steps_of fs then both v r else v), without x r), None) else None
  | Unrooted c1 => chk c1 a
  | Choose c1 c2 =>
    match chk c1 a, chk c2 a with
    | Some (e, j), Some (e', j') => Some (join e e', join j j')
    | _, _ => None
    end
  | Loop c1 => match settle (chk c1) (length v + length r) a with Some b => Some (Some b, None) | None => None end
  | Jump => Some (None, Some a)
  | Leave => Some (None, None)
  | Ret x => if mem x v then Some (None, None) else None
  end.

(** A function of [n] locals: those that hold nothing yet are no freed object. *)
Definition frame_ok (n : nat) (c : cmd) : bool := match chk c (seq 0 n, []) with Some _ => true | None => false end.

Variable size : nat -> nat.  (** a function's number of locals, its parameters first *)

Definition frames_ok : bool :=
  forallb (fun f => match nth_error funcs f with Some c => frame_ok (size f) c | None => true end) (seq 0 (length funcs)).

(** ** The check is right *)

Lemma mem_In x l : mem x l = true <-> In x l.
Proof.
  unfold mem. rewrite existsb_exists. split.
  - intros (y & H & E). apply Nat.eqb_eq in E. congruence.
  - intros H. exists x. split; [exact H | apply Nat.eqb_refl].
Qed.

Lemma In_without x y l : In y (without x l) <-> In y l /\ y <> x.
Proof. unfold without. rewrite filter_In, negb_true_iff, Nat.eqb_neq. tauto. Qed.

Lemma In_both x a b : In x (both a b) <-> In x a /\ In x b.
Proof. unfold both. rewrite filter_In, mem_In. tauto. Qed.

Lemma sub_incl a b : sub a b = true -> incl a b.
Proof. unfold sub. rewrite forallb_forall. intros H x Hx. apply mem_In, H, Hx. Qed.

(** What the state keeps of what is known. *)
Definition inv (a : known) (s : state) : Prop :=
  (forall x o, In x (fst a) -> loc s x = Some o -> ~ freed s o) /\
  (forall x, In x (snd a) -> slot s x = loc s x).

Definition fits (a : option known) (s : state) : Prop := match a with Some a => inv a s | None => False end.

Lemma inv_incl a b s : incl (fst a) (fst b) -> incl (snd a) (snd b) -> inv b s -> inv a s.
Proof. intros H1 H2 [V R]. split; [intros x o Hx; apply V, H1, Hx | intros x Hx; apply R, H2, Hx]. Qed.

Lemma meet_l a b s : inv a s -> inv (meet a b) s.
Proof. apply inv_incl; intros x H; apply In_both in H; apply H. Qed.

Lemma meet_r a b s : inv b s -> inv (meet a b) s.
Proof. apply inv_incl; intros x H; apply In_both in H; apply H. Qed.

Lemma fits_join_l a b s : fits a s -> fits (join a b) s.
Proof. destruct a, b; simpl; try tauto. apply meet_l. Qed.

Lemma fits_join_r a b s : fits b s -> fits (join a b) s.
Proof. destruct a, b; simpl; try tauto. apply meet_r. Qed.

Lemma fits_under a b s : under a b = true -> fits b s -> inv a s.
Proof.
  destruct b as [b |]; simpl; [| tauto]. unfold below. rewrite andb_true_iff. intros [H1 H2].
  apply inv_incl; apply sub_incl; assumption.
Qed.

Lemma settle_spec step n : forall a b, settle step n a = Some b ->
  (forall s, inv a s -> inv b s) /\ (forall m, settle step m b = Some b) /\
  exists e j, step b = Some (e, j) /\ under b e = true /\ under b j = true.
Proof.
  induction n as [| n IH]; intros a b H; cbn [settle] in H; destruct (step a) as [[e j] |] eqn:E; try discriminate;
    destruct (under a e && under a j) eqn:U; try discriminate.
  1, 2: injection H as <-; split; [auto |]; split; [intros [| m]; cbn [settle]; rewrite E, U; reflexivity |];
    apply andb_true_iff in U; exists e, j; tauto.
  destruct (join (Some a) (join e j)) as [c |] eqn:J; [| discriminate].
  destruct (IH _ _ H) as (I & S & e' & j' & E' & U1 & U2).
  split; [| split].
  - intros s Hs. apply I. change (fits (Some c) s). rewrite <- J. apply fits_join_l. exact Hs.
  - exact S.
  - exists e', j'. auto.
Qed.

Lemma uses_ok a s x : inv a s -> In x (fst a) -> Forall event_ok (uses s x).
Proof.
  intros [V _] Hx. unfold uses. destruct (loc s x) as [o |] eqn:E; constructor; [| constructor].
  simpl. exact (V x o Hx E).
Qed.

(** After what may have freed objects in no slot. *)
Lemma inv_collected v r s gone n : inv (v, r) s -> (forall o, gone o -> freed s o \/ ~ slotted s o) ->
  inv (both v r, r) (mkstate (loc s) (slot s) gone n).
Proof.
  intros [V R] H. split; simpl in *; [| exact R].
  intros x o Hx E G. apply In_both in Hx as [Hv Hr].
  destruct (H o G) as [F | N]; [exact (V x o Hv E F) |]. apply N. exists x. rewrite (R x Hr). exact E.
Qed.

(** [x] given a value that is not freed, in a frame that keeps the rest *)
Lemma inv_put v r s x w n : inv (v, r) s -> (forall o, w = Some o -> ~ freed s o) ->
  inv (x :: v, without x r) (mkstate (upd (loc s) x w) (slot s) (freed s) n).
Proof.
  intros [V R] Hw. split; simpl in *.
  - intros y o Hy. unfold upd. destruct (Nat.eqb_spec y x) as [-> | N]; [apply Hw |].
    destruct Hy as [-> | Hy]; [congruence | apply V, Hy].
  - intros y Hy. apply In_without in Hy as [Hy N]. unfold upd. destruct (Nat.eqb_spec y x); [contradiction | apply R, Hy].
Qed.

Definition made (s : state) : Prop := forall o, freed s o -> o < next s.

Hypothesis Hclosed : closed = true.
Hypothesis Hframes : frames_ok = true.

Theorem run_sound on K c s r s' es : run on K c s r s' es -> made s ->
  forall a e j, chk c a = Some (e, j) -> inv a s ->
  Forall event_ok es /\
  made s' /\ next s <= next s' /\ (forall o, freed s' o -> freed s o \/ ~ K o) /\
  match r with
  | Normal => fits e s'
  | Jumped => fits j s'
  | Left w => forall o, w = Some o -> ~ freed s' o
  end.
Proof.
  intros H. induction H; intros M [v0 r0] e0 j0 E I; cbn [chk] in E.
  - injection E as <- <-. repeat split; auto. all: apply I.
  - (* Seq *)
    destruct (chk a (v0, r0)) as [[[c1 |] j1] |] eqn:E1; try discriminate.
    + destruct (chk b c1) as [[e2 j2] |] eqn:E2; [| discriminate]. injection E as <- <-.
      destruct (IHrun1 M _ _ _ E1 I) as (O1 & M1 & N1 & F1 & P1).
      destruct (IHrun2 M1 _ _ _ E2 P1) as (O2 & M2 & N2 & F2 & P2).
      split; [apply Forall_app; auto |]. split; [exact M2 |]. split; [lia |]. split.
      * intros o Ho. destruct (F2 o Ho) as [Ho' |]; [apply F1, Ho' | auto].
      * destruct r; [exact P2 | apply fits_join_r, P2 | exact P2].
    + destruct (IHrun1 M _ _ _ E1 I) as (_ & _ & _ & _ & []).
  - destruct (chk a (v0, r0)) as [[[c1 |] j1] |] eqn:E1; try discriminate.
    + destruct (chk b c1) as [[e2 j2] |] eqn:E2; [| discriminate]. injection E as <- <-.
      destruct (IHrun M _ _ _ E1 I) as (O1 & M1 & N1 & F1 & P1). repeat (split; [assumption |]).
      destruct r; [congruence | apply fits_join_l, P1 | exact P1].
    + injection E as <- <-. destruct (IHrun M _ _ _ E1 I) as (O1 & M1 & N1 & F1 & P1). repeat (split; [assumption |]).
      destruct r; [congruence | exact P1 | exact P1].
  - (* New *)
    injection E as <- <-. split; [constructor |]. split; [intros o Ho; simpl in *; specialize (M o Ho); lia |].
    split; [simpl; lia |]. split; [simpl; auto |]. apply inv_put; [exact I |].
    intros o [= <-] F. specialize (M _ F). lia.
  - (* Get *)
    injection E as <- <-. split; [constructor |]. split; [exact M |]. split; [simpl; lia |]. split; [simpl; auto |].
    apply inv_put; assumption.
  - (* Copy *)
    destruct (mem y v0) eqn:My; [| discriminate]. injection E as <- <-. apply mem_In in My.
    split; [exact (uses_ok _ _ _ I My) |]. split; [exact M |]. split; [simpl; lia |]. split; [simpl; auto |].
    apply inv_put; [exact I |]. intros o Eo. exact (proj1 I y o My Eo).
  - (* Read *)
    destruct (mem x v0) eqn:Mx; [| discriminate]. injection E as <- <-. apply mem_In in Mx.
    split; [exact (uses_ok _ _ _ I Mx) |]. split; [exact M |]. split; [lia |]. split; [auto | exact I].
  - (* Slot *)
    destruct (mem x v0) eqn:Mx; [| discriminate]. injection E as <- <-. apply mem_In in Mx.
    split; [exact (uses_ok _ _ _ I Mx) |]. split; [exact M |]. split; [simpl; lia |]. split; [simpl; auto |].
    destruct I as [V R]. split; simpl in *; [exact V |].
    intros y Hy. unfold upd. destruct (Nat.eqb_spec y x) as [-> | N]; [reflexivity |].
    destruct Hy as [-> | Hy]; [congruence | apply R, Hy].
  - (* Unslot *)
    injection E as <- <-. split; [constructor |]. split; [exact M |]. split; [simpl; lia |]. split; [simpl; auto |].
    destruct I as [V R]. split; simpl in *; [exact V |].
    intros y Hy. apply In_without in Hy as [Hy N]. unfold upd. destruct (Nat.eqb_spec y x); [contradiction | apply R, Hy].
  - (* Point, no step *)
    injection E as <- <-. split; [constructor |]. split; [exact M |]. split; [lia |]. split; [auto |].
    revert I. apply inv_incl; simpl; [intros x Hx; apply In_both in Hx; apply Hx | apply incl_refl].
  - (* Point *)
    destruct H as [Hm Hg]. injection E as <- <-. split; [repeat constructor |].
    split; [intros o Ho; simpl in *; destruct (Hg o Ho) as [F | (_ & _ & L)]; [exact (M o F) | exact L] |].
    split; [simpl; lia |]. split; [simpl; intros o Ho; destruct (Hg o Ho) as [F | (NK & _)]; auto |].
    apply inv_collected; [exact I |]. intros o Ho. destruct (Hg o Ho) as [F | (_ & NS & _)]; auto.
  - (* Any, no step *)
    injection E as <- <-. split; [constructor |]. split; [intros o Ho; simpl in *; specialize (M o Ho); lia |].
    split; [simpl; lia |]. split; [simpl; auto |]. apply inv_collected; auto.
  - (* Any *)
    destruct H as [Hm Hg]. injection E as <- <-. split; [repeat constructor |].
    split; [intros o Ho; simpl in *; destruct (Hg o Ho) as [F | (_ & _ & L)]; [specialize (M o F); lia | lia] |].
    split; [simpl; lia |]. split; [simpl; intros o Ho; destruct (Hg o Ho) as [F | (NK & _)]; auto |].
    apply inv_collected; [exact I |]. intros o Ho. destruct (Hg o Ho) as [F | (_ & NS & _)]; auto.
  - (* Call *)
    destruct (forallb (fun y => mem y v0) args) eqn:A; [| discriminate]. injection E as <- <-.
    rewrite forallb_forall in A.
    assert (Af : forall y, In y args -> In y v0) by (intros y Hy; apply mem_In, A, Hy).
    pose proof Hframes as Hf. unfold frames_ok in Hf. rewrite forallb_forall in Hf.
    assert (L : f < length funcs) by (apply nth_error_Some; rewrite H0; discriminate).
    specialize (Hf f ltac:(apply in_seq; lia)). rewrite H0 in Hf. unfold frame_ok in Hf.
    destruct (chk body (seq 0 (size f), [])) as [[e1 j1] |] eqn:Eb; [| discriminate].
    destruct (IHrun M _ _ _ Eb) as (O1 & M1 & N1 & F1 & P1).
    { split; simpl; [| tauto]. intros i o _ Ei. destruct (nth_error args i) as [y |] eqn:Ey; [| discriminate].
      exact (proj1 I y o (Af y (nth_error_In _ _ Ey)) Ei). }
    split; [| split; [exact M1 | split; [exact N1 | split]]].
    + apply Forall_app. split; [| exact O1]. apply Forall_forall. intros ev Hev. apply in_flat_map in Hev as (y & Hy & Hev).
      pose proof (uses_ok _ _ _ I (Af y Hy)) as U. rewrite Forall_forall in U. exact (U ev Hev).
    + simpl. intros o Ho. destruct (F1 o Ho) as [F | N]; auto.
    + (* what the caller knows after *)
      set (gone := freed s1) in *.
      assert (I' : inv ((if existsb steps_of fs then both v0 r0 else v0), r0) (mkstate (loc s) (slot s) gone (next s1))).
      { destruct (existsb steps_of fs) eqn:S.
        - apply inv_collected; [exact I |]. intros o Ho. destruct (F1 o Ho) as [F | N]; auto.
        - assert (Q : gone = freed s).
          { apply (run_quiet _ _ _ _ _ _ _ Hclosed H1). right. apply (closed_step f); [exact Hclosed | exact H0 |].
            destruct (steps_of f) eqn:Sf; [| reflexivity]. rewrite <- S. symmetry. apply existsb_exists. eauto. }
          rewrite Q. exact I. }
      pose proof (inv_put _ _ _ x (match r with Left w => w | _ => None end) (next s1) I') as P. simpl in P. apply P.
      intros o Eo. destruct r as [| | w]; try discriminate. exact (P1 o Eo).
  - (* Unrooted *) exact (IHrun M _ _ _ E I).
  - (* Choose *)
    destruct (chk a (v0, r0)) as [[e1 j1] |] eqn:E1; [| discriminate].
    destruct (chk b (v0, r0)) as [[e2 j2] |] eqn:E2; [| discriminate]. injection E as <- <-.
    destruct (IHrun M _ _ _ E1 I) as (O1 & M1 & N1 & F1 & P1). repeat (split; [assumption |]).
    destruct r; [apply fits_join_l, P1 | apply fits_join_l, P1 | exact P1].
  - destruct (chk a (v0, r0)) as [[e1 j1] |] eqn:E1; [| discriminate].
    destruct (chk b (v0, r0)) as [[e2 j2] |] eqn:E2; [| discriminate]. injection E as <- <-.
    destruct (IHrun M _ _ _ E2 I) as (O1 & M1 & N1 & F1 & P1). repeat (split; [assumption |]).
    destruct r; [apply fits_join_r, P1 | apply fits_join_r, P1 | exact P1].
  - (* Loop *)
    destruct (settle (chk a) (length v0 + length r0) (v0, r0)) as [b |] eqn:S; [| discriminate]. injection E as <- <-.
    destruct (settle_spec _ _ _ _ S) as (Ib & _). split; [constructor |]. split; [exact M |]. split; [lia |].
    split; [auto | exact (Ib s I)].
  - destruct (settle (chk a) (length v0 + length r0) (v0, r0)) as [b |] eqn:S; [| discriminate]. injection E as <- <-.
    destruct (settle_spec _ _ _ _ S) as (Ib & Sb & e1 & j1 & E1 & U1 & U2).
    destruct (IHrun1 M _ _ _ E1 (Ib s I)) as (O1 & M1 & N1 & F1 & P1).
    assert (I1 : inv b s1) by (destruct H0; subst r; [exact (fits_under _ _ _ U1 P1) | exact (fits_under _ _ _ U2 P1)]).
    destruct (IHrun2 M1 b (Some b) None) as (O2 & M2 & N2 & F2 & P2); [| exact I1 |].
    { destruct b as [vb rb]. cbn [chk]. rewrite Sb. reflexivity. }
    split; [apply Forall_app; auto |]. split; [exact M2 |]. split; [lia |]. split; [| exact P2].
    intros o Ho. destruct (F2 o Ho) as [Ho' |]; [apply F1, Ho' | auto].
  - destruct (settle (chk a) (length v0 + length r0) (v0, r0)) as [b |] eqn:S; [| discriminate]. injection E as <- <-.
    destruct (settle_spec _ _ _ _ S) as (Ib & _ & e1 & j1 & E1 & _). exact (IHrun M _ _ _ E1 (Ib s I)).
  - injection E as <- <-. split; [constructor |]. split; [exact M |]. split; [lia |]. split; [auto | exact I].
  - injection E as <- <-. split; [constructor |]. split; [exact M |]. split; [lia |]. split; [auto | discriminate].
  - destruct (mem x v0) eqn:Mx; [| discriminate]. injection E as <- <-. apply mem_In in Mx.
    split; [exact (uses_ok _ _ _ I Mx) |]. split; [exact M |]. split; [lia |]. split; [auto |].
    intros o Eo. exact (proj1 I x o Mx Eo).
Qed.

(** No freed object is read in a call of a function, given arguments that are not freed. *)
Theorem frames_sound f c vs s r s' es : nth_error funcs f = Some c ->
  made s -> (forall i o, nth_error vs i = Some (Some o) -> ~ freed s o) ->
  run true (fun _ => False) c (mkstate (fun i => nth i vs None) (fun _ => None) (freed s) (next s)) r s' es ->
  Forall event_ok es.
Proof.
  intros Hf M Hv H. pose proof Hframes as F. unfold frames_ok in F. rewrite forallb_forall in F.
  assert (L : f < length funcs) by (apply nth_error_Some; rewrite Hf; discriminate).
  specialize (F f ltac:(apply in_seq; lia)). rewrite Hf in F. unfold frame_ok in F.
  destruct (chk c (seq 0 (size f), [])) as [[e j] |] eqn:E; [| discriminate].
  apply (run_sound _ _ _ _ _ _ _ H) with (2 := E); [exact M |].
  split; simpl; [| tauto]. intros i o _ Ei. apply (Hv i). rewrite <- Ei. apply nth_error_nth'.
  destruct (Nat.lt_ge_cases i (length vs)) as [L' | L']; [exact L' |]. rewrite nth_overflow in Ei by exact L'. discriminate.
Qed.

(** No collection runs during a call of a function that does not step. *)
Theorem quiet_sound f c on K s r s' es : nth_error funcs f = Some c -> steps_of f = false ->
  run on K c s r s' es -> freed s' = freed s /\ ~ In Collected es.
Proof.
  intros Hf Hs H. apply (run_quiet _ _ _ _ _ _ _ Hclosed H). right. exact (closed_step f c Hclosed Hf Hs).
Qed.

End Program.

(** ** Examples

    [super().__init__()] into a base whose [__init__] has a safe point: function 0 is the base's
    [__init__], 1 the subclass's, 2 makes an object of the subclass (local 0) and returns it. *)
Definition base_init : cmd := Seq (Read 0) Point.
Definition sub_init : cmd := Call 1 [0] [0].
Definition maker (rooted : bool) : cmd :=
  Seq (New 0) (Seq (if rooted then Slot 0 else Skip) (Seq (Call 1 [1] [0]) (Ret 0))).

(** The subclass's [__init__] said not to step is refused: its call is a statement, which is easily
    forgotten where only the calls in expressions are looked at. *)
Example forgotten_call : closed [base_init; sub_init; maker false] [true; false; true] = false.
Proof. reflexivity. Qed.

(** Said to step, the new object must be in a slot meanwhile. *)
Example unrooted_object : frames_ok [base_init; sub_init; maker false] [true; true; true] (fun _ => 2) = false.
Proof. reflexivity. Qed.

Example rooted_object :
  closed [base_init; sub_init; maker true] [true; true; true] = true /\
  frames_ok [base_init; sub_init; maker true] [true; true; true] (fun _ => 2) = true.
Proof. split; reflexivity. Qed.

(** A base's [__init__] without a safe point: none of the three steps, and no slot is needed. *)
Example no_frames :
  closed [Read 0; sub_init; maker false] [false; false; false] = true /\
  frames_ok [Read 0; sub_init; maker false] [false; false; false] (fun _ => 2) = true.
Proof. split; reflexivity. Qed.
