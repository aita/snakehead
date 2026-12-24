(* SPDX-License-Identifier: MIT *)
(** * Objects given back early, and objects changed in place

    An [int] too large for a machine word and a [str] are objects that never change, so that any
    number of references may share one. Two rules of the lowering act on such an object all the
    same, where the reference it goes by is the only one:

    - it is given back to the heap at once, not left to the collector ([eager.ml]): the result of
      an operation that is an operand of another one, once that is done; and what an *exclusive*
      local held, when the local is assigned;
    - its text grows in place ([s += t]): the local has a *room* beside it, not 0 only where the
      object is the local's alone. A read that only lends the object leaves the room, any other
      read sets it to 0 (a share).

    A function is a command [cmd], which keeps what is done to the objects its locals hold; what
    happens elsewhere (containers, callers, other functions) is the list [ext] of the objects that
    are referred to from there. The run of a command records an event wherever an object is read,
    given back or changed, with the state at that moment.

    Theorem [owner_sound]: in a function the check [owner_ok] accepts, an object is given back, or
    changed, only when nothing else refers to it (no other local, nothing elsewhere, no operand
    that waits for its operation); what is read was not given back; and no local is read after its
    object moved to another.

    What the model takes as given: an operation's result is a new object, never an operand's own. *)

From Stdlib Require Import List Bool PeanoNat Lia.
From Snakehead.Formal Require Import Unset.
Import ListNotations.

(** An expression that gives an object: an operation on two operands (one of them [Zero] where
    there is one), a value that is no object (a small [int]), or one from elsewhere. *)
Inductive iexp : Type :=
| Look (x : nat)  (** a local, lent *)
| Zero
| Far
| Op (a b : iexp).

Inductive ocmd : Type :=
| OSkip
| OSeq (a b : ocmd)
| OFail | OThrow | OLeave | OJump
| OChoose (a b : ocmd)
| OLoop (a : ocmd)
| OGuard (body handler orelse fin : ocmd)
| OEval (e : iexp)  (** a test *)
| OLet (x : nat) (e : iexp)  (** [x = e]: what [x] held is left to the collector *)
| OSwap (x : nat) (e : iexp)  (** the same, but it is given back *)
| OMove (x y : nat)  (** [x = y], [y] gives its object up; what [x] held is given back *)
| OSend (y : nat)  (** a local that is not followed takes [y]'s object, and [y] gives it up *)
| OKeep (x : nat)  (** a read that may keep the object *)
| OShare (x : nat)  (** the same, and the room is set to 0 *)
| ORet (x : nat)  (** [return x]: the caller has the object, and [x] still holds it for a [finally] *)
| OGrow (x : nat) (e : iexp).  (** [x += e] *)

Record state : Type := mkstate {
  obj_of : nat -> option nat;  (** the object each local holds *)
  lost : nat -> bool;  (** the locals whose object moved to another *)
  room : nat -> bool;  (** the locals whose room is not 0 *)
  ext : list nat;  (** the objects referred to from elsewhere *)
  freed : list nat;
  next : nat;  (** the next object *)
}.

Inductive event : Type :=
| Used (l : nat) (s : state)
| Asked (x : nat) (s : state)
| Freed (l : nat) (held : list nat) (s : state)
| Changed (x l : nat) (s : state).

Definition upd {A} (f : nat -> A) (x : nat) (v : A) : nat -> A := fun y => if Nat.eqb y x then v else f y.

Definition is_op (e : iexp) : bool := match e with Op _ _ => true | _ => false end.

(** The object is given back, where there is one. *)
Definition give (o : option nat) (s : state) : state :=
  match o with
  | Some l => mkstate (obj_of s) (lost s) (room s) (ext s) (l :: freed s) (next s)
  | None => s
  end.
Definition give_events (o : option nat) (held : list nat) (s : state) : list event :=
  match o with Some l => [Freed l held s] | None => [] end.
Definition used (o : option nat) (s : state) : list event := match o with Some l => [Used l s] | None => [] end.
Definition holds (o : option nat) (held : list nat) : list nat := match o with Some l => l :: held | None => held end.
Definition temp (e : iexp) (o : option nat) : option nat := if is_op e then o else None.

Definition fresh (s : state) : state := mkstate (obj_of s) (lost s) (room s) (ext s) (freed s) (S (next s)).
Definition put (s : state) (x : nat) (o : option nat) (r : bool) : state :=
  mkstate (upd (obj_of s) x o) (upd (lost s) x false) (upd (room s) x r) (ext s) (freed s) (next s).

(** The value of an expression, while the operands [held] wait. *)
Inductive ev : list nat -> iexp -> state -> option nat -> state -> list event -> Prop :=
| VLook held x s : ev held (Look x) s (obj_of s x) s (Asked x s :: used (obj_of s x) s)
| VZero held s : ev held Zero s None s []
| VFarNone held s : ev held Far s None s []
| VFar held s l : In l (ext s) -> ev held Far s (Some l) s [Used l s]
| VFarNew held s : ev held Far s (Some (next s))
    (mkstate (obj_of s) (lost s) (room s) (next s :: ext s) (freed s) (S (next s))) []
| VOp held a b s ra s1 e1 rb s2 e2 :
    ev held a s ra s1 e1 -> ev (holds ra held) b s1 rb s2 e2 ->
    let s3 := fresh s2 in
    let s4 := give (temp a ra) s3 in
    let s5 := give (temp b rb) s4 in
    ev held (Op a b) s (Some (next s2)) s5
      (e1 ++ e2 ++ used ra s2 ++ used rb s2 ++ give_events (temp a ra) (holds rb (next s2 :: held)) s3
       ++ give_events (temp b rb) (next s2 :: held) s4)
| VOpSmall held a b s ra s1 e1 rb s2 e2 :  (** a small result, or an exception *)
    ev held a s ra s1 e1 -> ev (holds ra held) b s1 rb s2 e2 ->
    let s4 := give (temp a ra) s2 in
    let s5 := give (temp b rb) s4 in
    ev held (Op a b) s None s5
      (e1 ++ e2 ++ used ra s2 ++ used rb s2 ++ give_events (temp a ra) (holds rb held) s2 ++ give_events (temp b rb) held s4).

Inductive orun : ocmd -> state -> exit -> state -> list event -> Prop :=
| NSkip s : orun OSkip s Normal s []
| NSeq a b s s1 s2 x e1 e2 : orun a s Normal s1 e1 -> orun b s1 x s2 e2 -> orun (OSeq a b) s x s2 (e1 ++ e2)
| NSeqStop a b s s1 x e : orun a s x s1 e -> x <> Normal -> orun (OSeq a b) s x s1 e
| NFail s x : x = Normal \/ x = Raised -> orun OFail s x s []
| NThrow s : orun OThrow s Raised s []
| NLeave s : orun OLeave s Returned s []
| NJump s : orun OJump s Jumped s []
| NChooseL a b s x s' e : orun a s x s' e -> orun (OChoose a b) s x s' e
| NChooseR a b s x s' e : orun b s x s' e -> orun (OChoose a b) s x s' e
| NLoopEnd a s : orun (OLoop a) s Normal s []
| NLoopStep a s x s1 e1 y s2 e2 :
    orun a s x s1 e1 -> x = Normal \/ x = Jumped -> orun (OLoop a) s1 y s2 e2 -> orun (OLoop a) s y s2 (e1 ++ e2)
| NLoopOut a s x s1 e : orun a s x s1 e -> x = Returned \/ x = Raised -> orun (OLoop a) s x s1 e
| NGuard b h o f s x s1 e1 y s2 e2 :
    oguarded b h o s x s1 e1 -> orun f s1 y s2 e2 ->
    orun (OGuard b h o f) s (match y with Normal => x | _ => y end) s2 (e1 ++ e2)
| NEval e s r s1 es x : ev [] e s r s1 es -> x = Normal \/ x = Raised -> orun (OEval e) s x s1 es
| NSet x e s r s1 es : ev [] e s r s1 es -> orun (OLet x e) s Normal (put s1 x r false) es
| NSwap x e s r s1 es : ev [] e s r s1 es ->
    orun (OSwap x e) s Normal (give (obj_of s1 x) (put s1 x r false)) (es ++ give_events (obj_of s1 x) [] (put s1 x r false))
| NMove x y s :
    let s1 := put s x (obj_of s y) false in
    let s2 := mkstate (upd (obj_of s1) y None) (upd (lost s1) y true) (room s1) (ext s1) (freed s1) (next s1) in
    orun (OMove x y) s Normal (give (obj_of s x) s2) (Asked y s :: used (obj_of s y) s ++ give_events (obj_of s x) [] s2)
| NSend y s : orun (OSend y) s Normal
    (mkstate (upd (obj_of s) y None) (upd (lost s) y true) (upd (room s) y false) (holds (obj_of s y) (ext s)) (freed s) (next s))
    (Asked y s :: used (obj_of s y) s)
| NKeep x s : orun (OKeep x) s Normal
    (mkstate (obj_of s) (lost s) (room s) (holds (obj_of s x) (ext s)) (freed s) (next s)) (Asked x s :: used (obj_of s x) s)
| NShare x s : orun (OShare x) s Normal
    (mkstate (obj_of s) (lost s) (upd (room s) x false) (holds (obj_of s x) (ext s)) (freed s) (next s)) (Asked x s :: used (obj_of s x) s)
| NRet x s : orun (ORet x) s Returned
    (mkstate (obj_of s) (lost s) (room s) (holds (obj_of s x) (ext s)) (freed s) (next s)) (Asked x s :: used (obj_of s x) s)
| NGrowIn x e s r s1 es l : ev [] e s r s1 es -> room s1 x = true -> obj_of s1 x = Some l ->
    orun (OGrow x e) s Normal s1 (es ++ [Changed x l s1])  (** there is room *)
| NGrowMore x e s r s1 es : ev [] e s r s1 es -> room s1 x = true ->
    let s2 := put (fresh s1) x (Some (next s1)) true in
    orun (OGrow x e) s Normal (give (obj_of s1 x) s2) (es ++ used (obj_of s1 x) s1 ++ give_events (obj_of s1 x) [] s2)
| NGrowCopy x e s r s1 es : ev [] e s r s1 es -> room s1 x = false ->
    orun (OGrow x e) s Normal (put (fresh s1) x (Some (next s1)) true) (es ++ used (obj_of s1 x) s1)

with oguarded : ocmd -> ocmd -> ocmd -> state -> exit -> state -> list event -> Prop :=
| MElse b h o s s1 e1 x s2 e2 : orun b s Normal s1 e1 -> orun o s1 x s2 e2 -> oguarded b h o s x s2 (e1 ++ e2)
| MCaught b h o s s1 e1 x s2 e2 : orun b s Raised s1 e1 -> orun h s1 x s2 e2 -> oguarded b h o s x s2 (e1 ++ e2)
| MOut b h o s x s1 e : orun b s x s1 e -> x <> Normal -> oguarded b h o s x s1 e.

Scheme orun_ind2 := Induction for orun Sort Prop
  with oguarded_ind2 := Induction for oguarded Sort Prop.
Combined Scheme orun_oguarded_ind from orun_ind2, oguarded_ind2.

(** ** The check *)

Section Check.

Variable excl : list nat.  (** the exclusive locals *)
Variable grown : list nat.  (** the locals with a room *)
Variable movable : list nat.  (** those whose object some move takes *)

(** A read of [x] where the locals [v] surely have their object. *)
Definition has (v : list nat) (x : nat) : bool := negb (memb x movable) || memb x v.

Fixpoint reads (v : list nat) (e : iexp) : bool :=
  match e with
  | Look x => has v x
  | Zero | Far => true
  | Op a b => reads v a && reads v b
  end.

(** What an exclusive local may be given: a new object, or none. *)
Definition own_value (e : iexp) : bool := match e with Op _ _ | Zero => true | _ => false end.

Definition without (y : nat) (v : list nat) : list nat := filter (fun x => negb (Nat.eqb x y)) v.
Definition inclb (a b : list nat) : bool := forallb (fun x => memb x b) a.

(** A loop: the locals that have their object before each of its turns ([f]: one turn's analysis),
    found by dropping from [w] those a turn may leave without. *)
Fixpoint settle (f : list nat -> option (option (list nat) * option (list nat))) (k : nat) (w : list nat)
  : option (option (list nat) * option (list nat)) :=
  match f w with
  | Some (n, j) =>
    match meet (Some w) (meet n j) with
    | Some w' => if inclb w w' then Some (Some w, None) else match k with S k' => settle f k' w' | O => None end
    | None => None
    end
  | None => None
  end.

(** Whether the command may return a local. *)
Fixpoint rets (c : ocmd) : bool :=
  match c with
  | ORet _ => true
  | OSeq a b | OChoose a b => rets a || rets b
  | OLoop a => rets a
  | OGuard b h o f => rets b || rets h || rets o || rets f
  | _ => false
  end.

Definition is_skip (c : ocmd) : bool := match c with OSkip => true | _ => false end.

(** The locals that surely have their object where the command ends, and where it jumps. *)
Fixpoint chk (c : ocmd) (v : list nat) : option (option (list nat) * option (list nat)) :=
  match c with
  | OSkip | OFail => Some (Some v, None)
  | OThrow | OLeave => Some (None, None)
  | OJump => Some (None, Some v)
  | OSeq a b =>
    match chk a v with
    | Some (Some v1, j1) => match chk b v1 with Some (n, j2) => Some (n, meet j1 j2) | None => None end
    | o => o
    end
  | OChoose a b =>
    match chk a v, chk b v with Some (n1, j1), Some (n2, j2) => Some (meet n1 n2, meet j1 j2) | _, _ => None end
  | OLoop a =>
    settle (chk a) (S (length v)) v
  | OGuard b h o f =>
    match chk b v, chk h [], chk f [] with
    | Some (nb, _), Some _, Some (nf, jf) =>
      match (match nb with Some v1 => chk o v1 | None => Some (None, None) end) with
      | Some _ => if is_skip f || negb (rets b || rets h || rets o) then Some (nf, meet nf jf) else None
      | None => None
      end
    | _, _, _ => None
    end
  | OEval e => if reads v e then Some (Some v, None) else None
  | OLet x e =>
    if reads v e && (own_value e || (match e with Far => negb (memb x excl) | _ => false end)) then Some (Some (x :: v), None) else None
  | OSwap x e => if reads v e && own_value e && memb x excl then Some (Some (x :: v), None) else None
  | OMove x y =>
    if memb x excl && memb y excl && memb y movable && has v y && negb (Nat.eqb x y)
    then Some (Some (x :: without y v), None) else None
  | OSend y => if has v y && memb y excl && memb y movable then Some (Some (without y v), None) else None
  | OKeep x => if has v x && negb (memb x excl) && negb (memb x grown) then Some (Some v, None) else None
  | OShare x => if has v x && negb (memb x excl) then Some (Some v, None) else None
  | ORet x => if has v x then Some (None, None) else None
  | OGrow x e => if reads v e && has v x && memb x grown && negb (memb x excl) then Some (Some v, None) else None
  end.

Definition owner_ok (c : ocmd) : bool := match chk c [] with Some _ => true | None => false end.

(** ** Soundness *)

Record inv (v : list nat) (s : state) : Prop := {
  i_obj : forall x l, obj_of s x = Some l -> l < next s /\ ~ In l (freed s);
  i_ext : forall l, In l (ext s) -> l < next s /\ ~ In l (freed s);
  i_freed : forall l, In l (freed s) -> l < next s;
  i_own : forall x l, In x excl \/ room s x = true -> obj_of s x = Some l ->
    ~ In l (ext s) /\ forall y, y <> x -> obj_of s y <> Some l;
  i_lost : forall x, lost s x = true -> In x movable /\ ~ In x v;
  i_room : forall x, room s x = true -> In x grown;
}.

Definition event_ok (e : event) : Prop :=
  match e with
  | Used l s => ~ In l (freed s)
  | Asked x s => lost s x = false
  | Freed l held s => ~ In l held /\ ~ In l (ext s) /\ ~ In l (freed s) /\ forall x, obj_of s x <> Some l
  | Changed x l s => ~ In l (ext s) /\ ~ In l (freed s) /\ forall y, y <> x -> obj_of s y <> Some l
  end.

Lemma inv_weaken v w s : inv v s -> incl w v -> inv w s.
Proof. intros [A B C D E F] H. split; auto. intros x Hx. destruct (E x Hx). split; auto. Qed.

Lemma has_ok v s x : inv v s -> has v x = true -> lost s x = false.
Proof.
  intros H Hx. destruct (lost s x) eqn:E; [| reflexivity]. destruct (i_lost _ _ H x E) as [Hm Hv].
  unfold has in Hx. apply memb_In in Hm. rewrite Hm in Hx. simpl in Hx. apply memb_In in Hx. contradiction.
Qed.

(** Two states that differ only in what evaluating an expression does. *)
Record grew (s s' : state) : Prop := {
  g_obj : obj_of s' = obj_of s;
  g_lost : lost s' = lost s;
  g_room : room s' = room s;
  g_next : next s <= next s';
  g_ext : forall l, In l (ext s') -> In l (ext s) \/ next s <= l;
  g_ext_in : incl (ext s) (ext s');
  g_freed : forall l, In l (freed s') -> In l (freed s) \/ next s <= l;
}.

Lemma grew_refl s : grew s s.
Proof. split; auto using incl_refl. Qed.

Lemma grew_trans a b c : grew a b -> grew b c -> grew a c.
Proof.
  intros [O1 L1 R1 N1 E1 I1 F1] [O2 L2 R2 N2 E2 I2 F2]. split; try congruence; [lia | | eauto using incl_tran |].
  - intros l H. destruct (E2 l H) as [H' | H']; [| right; lia]. apply E1. exact H'.
  - intros l H. destruct (F2 l H) as [H' | H']; [| right; lia]. apply F1. exact H'.
Qed.

Lemma grew_give s s2 s5 : grew s s2 -> obj_of s5 = obj_of s2 -> lost s5 = lost s2 -> room s5 = room s2 -> ext s5 = ext s2 ->
  next s2 <= next s5 -> (forall l, In l (freed s5) -> In l (freed s2) \/ next s <= l) -> grew s s5.
Proof.
  intros [O L R N E I F] A1 A2 A3 A4 A5 H. split; try congruence; [lia | | |].
  - intros l. rewrite A4. apply E.
  - rewrite A4. exact I.
  - intros l Hl. destruct (H l Hl); auto.
Qed.

(** The new object [l] of an operand is given back. *)
Lemma give_ok v s o l0 held :
  inv v s -> l0 <= next s ->
  (forall l, o = Some l -> l0 <= l /\ l < next s /\ ~ In l (freed s) /\ ~ In l (ext s) /\ ~ In l held /\ forall x, obj_of s x <> Some l) ->
  Forall event_ok (give_events o held s) /\ inv v (give o s) /\
  (forall l, In l (freed (give o s)) -> In l (freed s) \/ o = Some l).
Proof.
  intros H Hl0 Ho. destruct o as [l |]; simpl; [| split; [constructor | split; auto]].
  destruct (Ho l eq_refl) as (H1 & H2 & H3 & H4 & H5 & H6). destruct H as [A B C D E F].
  split; [constructor; [simpl; auto | constructor] |]. split; [| intros l' [<- | Hl]; auto].
  split; simpl; auto.
  - intros x l' Hx. destruct (A x l' Hx). split; [assumption |]. intros [<- | Hf]; [exact (H6 x Hx) | contradiction].
  - intros l' Hl. destruct (B l' Hl). split; [assumption |]. intros [<- | Hf]; contradiction.
  - intros l' [<- | Hf]; auto.
Qed.

Lemma inv_fresh v s : inv v s -> inv v (fresh s).
Proof.
  intros [A B C D E F]. split; simpl; auto.
  - intros x l Hx. destruct (A x l Hx). auto.
  - intros l Hl. destruct (B l Hl). auto.
  - intros l Hl. specialize (C l Hl). lia.
Qed.

Lemma used_ok o s : (forall l, o = Some l -> ~ In l (freed s)) -> Forall event_ok (used o s).
Proof. destruct o; simpl; constructor; simpl; auto. Qed.

(** Giving back both operands of an operation, where they are new themselves. *)
Lemma give_two v held a b s ra rb :
  inv v s ->
  (forall l, temp a ra = Some l -> l < next s /\ ~ In l (freed s) /\ ~ In l (ext s) /\ ~ In l held /\ (forall x, obj_of s x <> Some l) /\ rb <> Some l) ->
  (forall l, temp b rb = Some l -> l < next s /\ ~ In l (freed s) /\ ~ In l (ext s) /\ ~ In l held /\ forall x, obj_of s x <> Some l) ->
  Forall event_ok (give_events (temp a ra) (holds rb held) s ++ give_events (temp b rb) held (give (temp a ra) s)) /\
  inv v (give (temp b rb) (give (temp a ra) s)) /\
  forall l, In l (freed (give (temp b rb) (give (temp a ra) s))) -> In l (freed s) \/ temp a ra = Some l \/ temp b rb = Some l.
Proof.
  intros Hi Ha Hb.
  destruct (give_ok v s (temp a ra) 0 (holds rb held) Hi (Nat.le_0_l _)) as (F1 & I1 & R1).
  { intros l E. destruct (Ha l E) as (H1 & H2 & H3 & H4 & H5 & H6). repeat split; auto using Nat.le_0_l.
    destruct rb as [lb |]; simpl; [intros [<- | Hin]; [apply H6; reflexivity | contradiction] | exact H4]. }
  assert (Es : obj_of (give (temp a ra) s) = obj_of s /\ ext (give (temp a ra) s) = ext s /\ next (give (temp a ra) s) = next s)
    by (destruct (temp a ra); auto). destruct Es as (E1 & E2 & E3).
  destruct (give_ok v (give (temp a ra) s) (temp b rb) 0 held I1 (Nat.le_0_l _)) as (F2 & I2 & R2).
  { intros l E. destruct (Hb l E) as (H1 & H2 & H3 & H4 & H5). rewrite E1, E2, E3. repeat split; auto using Nat.le_0_l.
    intro Hf. destruct (R1 l Hf) as [Hf' | Hf']; [contradiction |]. destruct (Ha l Hf') as (_ & _ & _ & _ & _ & H6).
    apply H6. unfold temp in E. destruct (is_op b); [exact E | discriminate]. }
  split; [apply Forall_app; auto | split; [exact I2 |]]. intros l Hl. destruct (R2 l Hl) as [H | H]; auto. destruct (R1 l H); auto.
Qed.

(** What the two operands of an operation gave: neither is given back meanwhile, and one that is
    new itself is held by nothing else. *)
Lemma operands v held a b s ra s1 rb s2 : inv v s -> (forall l, In l held -> l < next s) ->
  grew s s1 ->
  (forall l, ra = Some l -> l < next s1 /\ ~ In l (freed s1) /\ (is_op a = true -> next s <= l /\ ~ In l (ext s1)) /\
     (l < next s -> (exists x, obj_of s x = Some l) \/ In l (ext s))) ->
  grew s1 s2 ->
  (forall l, rb = Some l -> l < next s2 /\ ~ In l (freed s2) /\ (is_op b = true -> next s1 <= l /\ ~ In l (ext s2)) /\
     (l < next s1 -> (exists x, obj_of s1 x = Some l) \/ In l (ext s1))) ->
  (forall l, ra = Some l -> l < next s2 /\ ~ In l (freed s2)) /\
  (forall l, rb = Some l -> l < next s2 /\ ~ In l (freed s2)) /\
  (forall l, temp a ra = Some l -> next s <= l /\ l < next s2 /\ ~ In l (freed s2) /\ ~ In l (ext s2) /\ ~ In l held
     /\ (forall x, obj_of s2 x <> Some l) /\ rb <> Some l) /\
  (forall l, temp b rb = Some l -> next s <= l /\ l < next s2 /\ ~ In l (freed s2) /\ ~ In l (ext s2) /\ ~ In l held
     /\ (forall x, obj_of s2 x <> Some l)).
Proof.
  intros Hi Hh Ga Ra Gb Rb. pose proof (g_next _ _ Ga) as Na. pose proof (g_next _ _ Gb) as Nb.
  assert (Hobj : forall l x, next s <= l -> obj_of s2 x <> Some l).
  { intros l x Hl Hx. rewrite (g_obj _ _ Gb), (g_obj _ _ Ga) in Hx. destruct (i_obj _ _ Hi _ _ Hx). lia. }
  assert (Hheld : forall l, next s <= l -> ~ In l held) by (intros l Hl Hin; specialize (Hh _ Hin); lia).
  assert (Ua : forall l, ra = Some l -> l < next s2 /\ ~ In l (freed s2)).
  { intros l E. destruct (Ra l E) as (R1 & R2 & _). split; [lia |]. intro Hf. destruct (g_freed _ _ Gb l Hf); [auto | lia]. }
  split; [exact Ua |]. split; [intros l E; destruct (Rb l E) as (R1 & R2 & _); auto |]. split.
  - unfold temp. intros l E. destruct (is_op a); [| discriminate]. destruct (Ra l E) as (R1 & R2 & R3 & _). destruct (R3 eq_refl) as [R4 R5].
    destruct (Ua l E) as [U1 U2]. repeat split; auto.
    + intro He. destruct (g_ext _ _ Gb l He); [contradiction | lia].
    + intro Eb. destruct (Rb l Eb) as (_ & _ & _ & R6). destruct (R6 R1) as [[x Hx] | He]; [| contradiction].
      rewrite (g_obj _ _ Ga) in Hx. destruct (i_obj _ _ Hi _ _ Hx). lia.
  - unfold temp. intros l E. destruct (is_op b); [| discriminate]. destruct (Rb l E) as (R1 & R2 & R3 & _). destruct (R3 eq_refl) as [R4 R5].
    repeat split; auto; try lia; [apply Hheld | intro x; apply Hobj]; lia.
Qed.

Lemma give_same o s : obj_of (give o s) = obj_of s /\ lost (give o s) = lost s /\ room (give o s) = room s /\
  ext (give o s) = ext s /\ next (give o s) = next s.
Proof. destruct o; simpl; auto. Qed.

Lemma ev_sound v held e s r s' es : ev held e s r s' es -> inv v s -> reads v e = true ->
  (forall l, In l held -> l < next s) ->
  Forall event_ok es /\ inv v s' /\ grew s s' /\
  (forall l, r = Some l -> l < next s' /\ ~ In l (freed s') /\ (is_op e = true -> next s <= l /\ ~ In l (ext s')) /\
     (l < next s -> (exists x, obj_of s x = Some l) \/ In l (ext s))).
Proof.
  intros H. induction H as [held x s | held s | held s | held s l Hl | held s
      | held a b s ra s1 e1 rb s2 e2 Ha IHa Hb IHb s3 s4 s5 | held a b s ra s1 e1 rb s2 e2 Ha IHa Hb IHb s4 s5];
    intros Hi Hr Hh; simpl in Hr.
  - split; [| split; [exact Hi | split; [apply grew_refl |]]].
    + constructor; [exact (has_ok _ _ _ Hi Hr) |]. apply used_ok. intros l E. exact (proj2 (i_obj _ _ Hi _ _ E)).
    + intros l E. destruct (i_obj _ _ Hi _ _ E). repeat split; try discriminate; eauto.
  - split; [constructor | split; [exact Hi | split; [apply grew_refl | discriminate]]].
  - split; [constructor | split; [exact Hi | split; [apply grew_refl | discriminate]]].
  - destruct (i_ext _ _ Hi l Hl). split; [constructor; [simpl; assumption | constructor] | split; [exact Hi | split; [apply grew_refl |]]].
    intros l' [= <-]. repeat split; try discriminate; auto.
  - split; [constructor | split; [| split]].
    + destruct Hi as [A B C D E F]. split; simpl; auto.
      * intros x l Hx. destruct (A x l Hx). auto.
      * intros l [<- | Hl]; [split; [lia |] | destruct (B l Hl); auto]. intro Hf. specialize (C _ Hf). lia.
      * intros l Hl. specialize (C l Hl). lia.
      * intros x l Hx Hl. destruct (D x l Hx Hl) as [D1 D2]. split; [| exact D2]. intros [<- | He]; [| contradiction].
        destruct (A x _ Hl). lia.
    + split; simpl; auto using incl_refl.
      * intros l [<- | Hl]; auto.
      * apply incl_tl, incl_refl.
    + intros l [= <-]. simpl. repeat split; try discriminate; [lia | | lia]. intro Hf. apply (i_freed _ _ Hi) in Hf. lia.
  - (* an operation: a new object *)
    apply andb_true_iff in Hr as [Hra Hrb]. destruct (IHa Hi Hra Hh) as (Fa & Ia & Ga & Ra). clear IHa.
    assert (Hh' : forall l, In l (holds ra held) -> l < next s1).
    { intros l Hl. pose proof (g_next _ _ Ga). destruct ra as [la |]; simpl in Hl; [destruct Hl as [<- | Hl] |].
      - exact (proj1 (Ra _ eq_refl)).
      - specialize (Hh _ Hl). lia.
      - specialize (Hh _ Hl). lia. }
    destruct (IHb Ia Hrb Hh') as (Fb & Ib & Gb & Rb). clear IHb.
    destruct (operands v held a b s ra s1 rb s2 Hi Hh Ga Ra Gb Rb) as (Ua & Ub & Ta & Tb).
    pose proof (g_next _ _ Ga) as Na. pose proof (g_next _ _ Gb) as Nb.
    destruct (give_two v (next s2 :: held) a b s3 ra rb (inv_fresh _ _ Ib)) as (F3 & I3 & R3).
    { intros l E. destruct (Ta l E) as (H1 & H2 & H3 & H4 & H5 & H6 & H7). simpl. repeat split; auto. intros [E' | E']; [lia | contradiction]. }
    { intros l E. destruct (Tb l E) as (H1 & H2 & H3 & H4 & H5 & H6). simpl. repeat split; auto. intros [E' | E']; [lia | contradiction]. }
    fold s4 in F3, I3, R3. fold s5 in I3, R3.
    destruct (give_same (temp a ra) s3) as (A1 & A2 & A3 & A4 & A5). destruct (give_same (temp b rb) s4) as (B1 & B2 & B3 & B4 & B5).
    fold s4 in A1, A2, A3, A4, A5. fold s5 in B1, B2, B3, B4, B5.
    assert (Hold : forall l, In l (freed s5) -> In l (freed s2) \/ (next s <= l /\ l < next s2)).
    { intros l Hl. destruct (R3 l Hl) as [H | [H | H]];
        [left; exact H | right; destruct (Ta l H) as (? & ? & _) | right; destruct (Tb l H) as (? & ? & _)]; auto. }
    split; [| split; [exact I3 | split]].
    + apply Forall_app; split; [exact Fa |]. apply Forall_app; split; [exact Fb |].
      apply Forall_app; split; [apply used_ok; intros l E; exact (proj2 (Ua l E)) |].
      apply Forall_app; split; [apply used_ok; intros l E; exact (proj2 (Ub l E)) | exact F3].
    + apply (grew_give _ _ _ (grew_trans _ _ _ Ga Gb)).
      * rewrite B1, A1. reflexivity.
      * rewrite B2, A2. reflexivity.
      * rewrite B3, A3. reflexivity.
      * rewrite B4, A4. reflexivity.
      * rewrite B5, A5. simpl. lia.
      * intros l Hl. destruct (Hold l Hl) as [H | [H _]]; auto.
    + intros l [= <-]. rewrite B4, A4, B5, A5. simpl. repeat split; try lia.
      * intro Hf. destruct (Hold _ Hf) as [H | H]; [apply (i_freed _ _ Ib) in H |]; lia.
      * intro He. apply (i_ext _ _ Ib) in He. lia.
  - (* a small result *)
    apply andb_true_iff in Hr as [Hra Hrb]. destruct (IHa Hi Hra Hh) as (Fa & Ia & Ga & Ra). clear IHa.
    assert (Hh' : forall l, In l (holds ra held) -> l < next s1).
    { intros l Hl. pose proof (g_next _ _ Ga). destruct ra as [la |]; simpl in Hl; [destruct Hl as [<- | Hl] |].
      - exact (proj1 (Ra _ eq_refl)).
      - specialize (Hh _ Hl). lia.
      - specialize (Hh _ Hl). lia. }
    destruct (IHb Ia Hrb Hh') as (Fb & Ib & Gb & Rb). clear IHb.
    destruct (operands v held a b s ra s1 rb s2 Hi Hh Ga Ra Gb Rb) as (Ua & Ub & Ta & Tb).
    pose proof (g_next _ _ Ga) as Na. pose proof (g_next _ _ Gb) as Nb.
    destruct (give_two v held a b s2 ra rb Ib) as (F3 & I3 & R3).
    { intros l E. destruct (Ta l E) as (H1 & H2 & H3 & H4 & H5 & H6 & H7). repeat split; auto. }
    { intros l E. destruct (Tb l E) as (H1 & H2 & H3 & H4 & H5 & H6). repeat split; auto. }
    fold s4 in F3, I3, R3. fold s5 in I3, R3.
    destruct (give_same (temp a ra) s2) as (A1 & A2 & A3 & A4 & A5). destruct (give_same (temp b rb) s4) as (B1 & B2 & B3 & B4 & B5).
    fold s4 in A1, A2, A3, A4, A5. fold s5 in B1, B2, B3, B4, B5.
    assert (Hold : forall l, In l (freed s5) -> In l (freed s2) \/ (next s <= l /\ l < next s2)).
    { intros l Hl. destruct (R3 l Hl) as [H | [H | H]];
        [left; exact H | right; destruct (Ta l H) as (? & ? & _) | right; destruct (Tb l H) as (? & ? & _)]; auto. }
    split; [| split; [exact I3 | split]].
    + apply Forall_app; split; [exact Fa |]. apply Forall_app; split; [exact Fb |].
      apply Forall_app; split; [apply used_ok; intros l E; exact (proj2 (Ua l E)) |].
      apply Forall_app; split; [apply used_ok; intros l E; exact (proj2 (Ub l E)) | exact F3].
    + apply (grew_give _ _ _ (grew_trans _ _ _ Ga Gb)).
      * rewrite B1, A1. reflexivity.
      * rewrite B2, A2. reflexivity.
      * rewrite B3, A3. reflexivity.
      * rewrite B4, A4. reflexivity.
      * rewrite B5, A5. simpl. lia.
      * intros l Hl. destruct (Hold l Hl) as [H | [H _]]; auto.
    + discriminate.
Qed.

Definition within (o : option (list nat)) (s : state) : Prop := exists w, o = Some w /\ inv w s.

(** [rt]: whether a local may have been returned, which the caller then has too. *)
Definition promised (n j : option (list nat)) (rt : bool) (x : exit) (s : state) : Prop :=
  match x with Normal => within n s | Jumped => within j s | Raised => inv [] s | Returned => rt = false -> inv [] s end.

Lemma within_l a b s : within a s -> within (meet a b) s.
Proof.
  intros (w & -> & H). destruct b as [y |]; simpl; [| exists w; auto].
  eexists. split; [reflexivity |]. apply (inv_weaken _ _ _ H). intros i Hi. apply filter_In in Hi as [Hi _]. exact Hi.
Qed.

Lemma within_r a b s : within b s -> within (meet a b) s.
Proof.
  intros (w & -> & H). destruct a as [x |]; simpl; [| exists w; auto].
  eexists. split; [reflexivity |]. apply (inv_weaken _ _ _ H). intros i Hi. apply filter_In in Hi as [_ Hi]. apply memb_In in Hi. exact Hi.
Qed.
Hint Resolve within_l within_r : core.

Lemma promised_inv n j rt x s : promised n j rt x s -> x = Returned /\ rt = true \/ inv [] s.
Proof.
  destruct x; simpl; auto; try (intros (w & _ & H); right; apply (inv_weaken _ _ _ H); intros i []).
  destruct rt; auto.
Qed.

Lemma promised_or n j r1 r2 x s : promised n j r1 x s \/ promised n j r2 x s -> promised n j (r1 || r2) x s.
Proof. destruct x; simpl; try tauto. intros [H | H] E; apply orb_false_iff in E as [E1 E2]; auto. Qed.

(** What a loop's analysis settles on holds before each turn. *)
Lemma settle_ok f r j0 : forall k v, settle f k v = Some (r, j0) ->
  exists w n j, r = Some w /\ j0 = None /\ incl w v /\ f w = Some (n, j) /\
    (forall k, settle f k w = Some (Some w, None)) /\
    (forall s, within n s -> inv w s) /\ (forall s, within j s -> inv w s).
Proof.
  assert (Hd : forall v w' n j, meet (Some v) (meet n j) = Some w' -> inclb v w' = true ->
            (forall s, within n s -> inv v s) /\ (forall s, within j s -> inv v s)).
  { intros v w' n j M I. split; intros s Hs; assert (Hw : within (meet (Some v) (meet n j)) s) by auto;
      rewrite M in Hw; destruct Hw as (w & [= <-] & Hw); apply (inv_weaken _ _ _ Hw);
      intros i Hi; unfold inclb in I; rewrite forallb_forall in I; apply memb_In; auto. }
  assert (Hs : forall v w' n j, f v = Some (n, j) -> meet (Some v) (meet n j) = Some w' -> inclb v w' = true ->
            forall k, settle f k v = Some (Some v, None)).
  { intros v w' n j E M I k. destruct k; cbn [settle]; rewrite E, M, I; reflexivity. }
  induction k as [| k IH]; intros v H; cbn [settle] in H;
    (destruct (f v) as [[n j] |] eqn:E; [| discriminate]);
    (destruct (meet (Some v) (meet n j)) as [w' |] eqn:M; [| discriminate]);
    (destruct (inclb v w') eqn:I;
      [injection H as <- <-; exists v, n, j; exact (conj eq_refl (conj eq_refl (conj (incl_refl v) (conj E (conj (Hs _ _ _ _ E M I) (Hd _ _ _ _ M I)))))) |]).
  - discriminate.
  - destruct (IH w' H) as (w & n1 & j1 & -> & -> & Hw & R). exists w, n1, j1. split; [reflexivity | split; [reflexivity | split; [| exact R]]].
    intros i Hi. apply Hw in Hi. simpl in M. destruct (meet n j); injection M as <-; [apply filter_In in Hi as [Hi _] |]; exact Hi.
Qed.

(** A local gets the object [o]: a new one no one has, or, where it is not exclusive, one from
    elsewhere. [r]: whether it has a room now. *)
Lemma put_ok v s1 x o r :
  inv v s1 -> (r = true -> In x grown) ->
  (forall l, o = Some l -> l < next s1 /\ ~ In l (freed s1) /\
     ((~ In l (ext s1) /\ forall y, obj_of s1 y <> Some l) \/ (In l (ext s1) /\ ~ In x excl /\ r = false))) ->
  inv (x :: v) (put s1 x o r).
Proof.
  intros [A B C D E F] Hr Ho. split; simpl; auto; unfold upd.
  - intros y l. destruct (Nat.eqb y x); [| apply A]. intro Eo. destruct (Ho l Eo) as (H1 & H2 & _). auto.
  - intros y l Hy Hl. destruct (Nat.eqb y x) eqn:Ey.
    + apply Nat.eqb_eq in Ey. subst y. destruct (Ho l Hl) as (_ & _ & [[H1 H2] | (H1 & H2 & H3)]).
      * split; [exact H1 |]. intros z Hz Ez. apply Nat.eqb_neq in Hz. rewrite Hz in Ez. exact (H2 z Ez).
      * subst r. destruct Hy; [contradiction | discriminate].
    + destruct (D y l Hy Hl) as [D1 D2]. split; [exact D1 |]. intros z Hz Ez. destruct (Nat.eqb z x) eqn:Ezx; [| exact (D2 z Hz Ez)].
      destruct (Ho l Ez) as (_ & _ & [[_ H2] | (H1 & _)]); [exact (H2 y Hl) | contradiction].
  - intros y. destruct (Nat.eqb y x) eqn:Ey; [discriminate |]. intro Hy. destruct (E y Hy) as [E1 E2]. split; [exact E1 |].
    intros [<- | Hv]; [rewrite Nat.eqb_refl in Ey; discriminate | contradiction].
  - intros y. destruct (Nat.eqb y x) eqn:Ey; [| apply F]. apply Nat.eqb_eq in Ey. subst y. exact Hr.
Qed.

(** What the exclusive (or growing) local [x] held is given back once it holds another. *)
Lemma give_old v s1 x o r l0 :
  inv v s1 -> inv (x :: v) (put s1 x o r) -> In x excl \/ room s1 x = true ->
  (forall l, obj_of s1 x = Some l -> o <> Some l) -> l0 = obj_of s1 x ->
  Forall event_ok (give_events l0 [] (put s1 x o r)) /\ inv (x :: v) (give l0 (put s1 x o r)).
Proof.
  intros H Hp Hx Ho ->. destruct (give_ok (x :: v) (put s1 x o r) (obj_of s1 x) 0 [] Hp (Nat.le_0_l _)) as (G1 & G2 & _); [| auto].
  intros l E. destruct (i_obj _ _ H _ _ E) as [H1 H2]. destruct (i_own _ _ H x l Hx E) as [H3 H4].
  simpl. repeat split; auto using Nat.le_0_l. intros y. unfold upd. destruct (Nat.eqb y x) eqn:Ey; [exact (Ho l E) |].
  apply H4. apply Nat.eqb_neq. exact Ey.
Qed.

Lemma keep_ok v s x r :
  inv v s -> ~ In x excl -> (r x = true -> False) -> (forall y, y <> x -> r y = room s y) ->
  inv v (mkstate (obj_of s) (lost s) r (holds (obj_of s x) (ext s)) (freed s) (next s)).
Proof.
  intros [A B C D E F] Hx Hr Hy.
  assert (Hroom : forall y, r y = true -> y <> x /\ room s y = true).
  { intros y H. destruct (Nat.eq_dec y x) as [-> | N]; [destruct (Hr H) |]. rewrite <- (Hy y N). auto. }
  split; simpl; auto.
  - intros l. destruct (obj_of s x) as [lx |] eqn:Ex; simpl; [intros [<- | Hl]; [exact (A _ _ Ex) |] | intro Hl]; auto.
  - intros y l Ho Hl.
    assert (N : y <> x) by (intros ->; destruct Ho as [Ho | Ho]; [contradiction | destruct (Hroom _ Ho); contradiction]).
    assert (Ho' : In y excl \/ room s y = true) by (destruct Ho as [Ho | Ho]; [auto | right; exact (proj2 (Hroom _ Ho))]).
    destruct (D y l Ho' Hl) as [D1 D2]. split; [| exact D2].
    destruct (obj_of s x) as [lx |] eqn:Ex; simpl; [intros [<- | He]; [| contradiction] | exact D1]. apply (D2 x); auto.
  - intros y H. apply F. exact (proj2 (Hroom _ H)).
Qed.

Lemma move_ok v s x y :
  inv v s -> In x excl -> In y excl -> In y movable -> x <> y ->
  let s1 := put s x (obj_of s y) false in
  let s2 := mkstate (upd (obj_of s1) y None) (upd (lost s1) y true) (room s1) (ext s1) (freed s1) (next s1) in
  Forall event_ok (give_events (obj_of s x) [] s2) /\ inv (x :: without y v) (give (obj_of s x) s2).
Proof.
  intros H Hx Hy Hm Hxy s1 s2.
  assert (I2 : inv (x :: without y v) s2).
  { destruct H as [A B C D E F]. subst s1 s2. split; simpl; auto; unfold upd.
    - intros z l. destruct (Nat.eqb z y); [discriminate |]. destruct (Nat.eqb z x); apply A.
    - intros z l Hz. destruct (Nat.eqb z y) eqn:Ezy; [discriminate |]. destruct (Nat.eqb z x) eqn:Ezx; intro Hl.
      + destruct (D y l (or_introl Hy) Hl) as [D1 D2]. split; [exact D1 |]. intros w Hw. destruct (Nat.eqb w y) eqn:Ewy; [discriminate |].
        apply Nat.eqb_eq in Ezx. subst z. apply Nat.eqb_neq in Hw. rewrite Hw. apply D2. apply Nat.eqb_neq. exact Ewy.
      + destruct (D z l) as [D1 D2]; [destruct Hz; auto | exact Hl |]. split; [exact D1 |]. intros w Hw.
        destruct (Nat.eqb w y) eqn:Ewy; [discriminate |]. destruct (Nat.eqb w x) eqn:Ewx; [| auto]. apply D2. intros <-.
        rewrite Nat.eqb_refl in Ezy. discriminate.
    - intros z. destruct (Nat.eqb z y) eqn:Ezy.
      + apply Nat.eqb_eq in Ezy. subst z. intros _. split; [exact Hm |]. intros [<- | Hv]; [contradiction |].
        apply filter_In in Hv as [_ Hv]. rewrite Nat.eqb_refl in Hv. discriminate.
      + destruct (Nat.eqb z x) eqn:Ezx; [discriminate |]. intro Hz. destruct (E z Hz) as [E1 E2]. split; [exact E1 |].
        intros [<- | Hv]; [rewrite Nat.eqb_refl in Ezx; discriminate |]. apply filter_In in Hv as [Hv _]. contradiction.
    - intros z. destruct (Nat.eqb z x); [discriminate | apply F]. }
  destruct (give_ok (x :: without y v) s2 (obj_of s x) 0 [] I2 (Nat.le_0_l _)) as (G1 & G2 & _); [| auto].
  intros l E. destruct (i_obj _ _ H _ _ E) as [H1 H2]. destruct (i_own _ _ H x l (or_introl Hx) E) as [H3 H4].
  simpl. split; [apply Nat.le_0_l |]. split; [exact H1 |]. split; [exact H2 |]. split; [exact H3 |]. split; [intros [] |].
  intros z. unfold upd. destruct (Nat.eqb z y) eqn:Ezy; [discriminate |]. destruct (Nat.eqb z x) eqn:Ezx.
  - apply H4. auto.
  - apply H4. apply Nat.eqb_neq. exact Ezx.
Qed.

Lemma send_ok v s y : inv v s -> In y excl -> In y movable ->
  inv (without y v) (mkstate (upd (obj_of s) y None) (upd (lost s) y true) (upd (room s) y false) (holds (obj_of s y) (ext s)) (freed s) (next s)).
Proof.
  intros [A B C D E F] Hy Hm. split; simpl; auto; unfold upd.
  - intros x l. destruct (Nat.eqb x y); [discriminate | apply A].
  - intros l. destruct (obj_of s y) as [ly |] eqn:Ey; simpl; [intros [<- | Hl]; [exact (A _ _ Ey) |] | intro Hl]; auto.
  - intros x l Hx. destruct (Nat.eqb x y) eqn:Exy; [discriminate |]. intro Hl. destruct (D x l Hx Hl) as [D1 D2]. split.
    + destruct (obj_of s y) as [ly |] eqn:Ey; simpl; [intros [<- | He]; [| contradiction] | exact D1].
      apply (D2 y); [| exact Ey]. intros ->. rewrite Nat.eqb_refl in Exy. discriminate.
    + intros z Hz. destruct (Nat.eqb z y); [discriminate | auto].
  - intros x. destruct (Nat.eqb x y) eqn:Exy.
    + apply Nat.eqb_eq in Exy. subst x. intros _. split; [exact Hm |]. intro Hv.
      apply filter_In in Hv as [_ Hv]. rewrite Nat.eqb_refl in Hv. discriminate.
    + intro Hx. destruct (E x Hx) as [E1 E2]. split; [exact E1 |]. intro Hv. apply filter_In in Hv as [Hv _]. contradiction.
  - intros x. destruct (Nat.eqb x y); [discriminate | apply F].
Qed.

(** What evaluating the value of an assignment gives [put_ok]. *)
Lemma value_ok v e s o s' es x : ev [] e s o s' es -> inv v s -> reads v e = true ->
  own_value e || (match e with Far => negb (memb x excl) | _ => false end) = true ->
  Forall event_ok es /\ inv v s' /\
  (forall l, o = Some l -> l < next s' /\ ~ In l (freed s') /\
     ((~ In l (ext s') /\ forall y, obj_of s' y <> Some l) \/ (In l (ext s') /\ ~ In x excl /\ false = false))).
Proof.
  intros H Hi Hr Hv. destruct (ev_sound _ _ _ _ _ _ _ H Hi Hr (fun l (Hl : In l []) => match Hl with end)) as (F & I & G & R).
  split; [exact F | split; [exact I |]]. intros l E. destruct (R l E) as (R1 & R2 & R3 & _). split; [exact R1 | split; [exact R2 |]].
  destruct e as [y | | | a b]; simpl in Hv; try discriminate.
  - rewrite E in H. inversion H.
  - right. assert (Hx : ~ In x excl) by (intro Hx; apply memb_In in Hx; rewrite Hx in Hv; discriminate).
    rewrite E in H. inversion H; subst; simpl; auto.
  - left. destruct (R3 eq_refl) as [R4 R5]. split; [exact R5 |]. intros y Ey. rewrite (g_obj _ _ G) in Ey.
    destruct (i_obj _ _ Hi _ _ Ey). lia.
Qed.

Lemma eval_ok v e s o s' es : ev [] e s o s' es -> inv v s -> reads v e = true -> Forall event_ok es /\ inv v s' /\ grew s s'.
Proof.
  intros H Hi Hr. destruct (ev_sound _ _ _ _ _ _ _ H Hi Hr (fun l (Hl : In l []) => match Hl with end)) as (F & I & G & _). auto.
Qed.

Lemma In_memb i l : memb i l = true -> In i l.
Proof. apply memb_In. Qed.
Lemma not_memb i l : negb (memb i l) = true -> ~ In i l.
Proof. intros H Hi. apply memb_In in Hi. rewrite Hi in H. discriminate. Qed.

Lemma inv_tail x v s : inv (x :: v) s -> inv v s.
Proof. intro H. apply (inv_weaken _ _ _ H). apply incl_tl, incl_refl. Qed.

Lemma inv_nil v s : inv v s -> inv [] s.
Proof. intro H. apply (inv_weaken _ _ _ H). intros i []. Qed.

Ltac bools := repeat match goal with
  | H : (_ && _)%bool = true |- _ => apply andb_true_iff in H as [? ?]
  | H : memb _ _ = true |- _ => apply In_memb in H
  | H : negb (memb _ _) = true |- _ => apply not_memb in H
  end.

Theorem chk_sound :
  (forall c s x s' es, orun c s x s' es -> forall v n j, chk c v = Some (n, j) -> inv v s ->
     Forall event_ok es /\ promised n j (rets c) x s') /\
  (forall b h o s x s' es, oguarded b h o s x s' es -> forall v nb jb nh no,
     chk b v = Some (nb, jb) -> chk h [] = Some nh ->
     (match nb with Some v1 => chk o v1 | None => Some (None, None) end) = Some no -> inv v s ->
     Forall event_ok es /\ (x = Returned /\ rets b || rets h || rets o = true \/ inv [] s')).
Proof.
  apply orun_oguarded_ind.
  - intros s v n j H Hi. injection H as <- <-. split; [constructor | exists v; auto].
  - (* OSeq *) intros a b s s1 s2 x e1 e2 _ IH1 _ IH2 v n j H Hi. cbn [chk] in H.
    destruct (chk a v) as [[[v1 |] j1] |] eqn:Ea; try discriminate; destruct (IH1 _ _ _ Ea Hi) as [F1 (w & E1 & I1)]; [| discriminate].
    injection E1 as <-. destruct (chk b v1) as [[n2 j2] |] eqn:Eb; [| discriminate]. injection H as <- <-.
    destruct (IH2 _ _ _ Eb I1) as [F2 P2]. split; [apply Forall_app; auto |]. simpl. apply promised_or. right.
    destruct x; simpl in *; auto.
  - intros a b s s1 x e _ IH1 Hx v n j H Hi. cbn [chk] in H.
    destruct (chk a v) as [[[v1 |] j1] |] eqn:Ea; try discriminate; destruct (IH1 _ _ _ Ea Hi) as [F1 P1]; (split; [| ]).
    + exact F1.
    + destruct (chk b v1) as [[n2 j2] |] eqn:Eb; [| discriminate]. injection H as <- <-. simpl. apply promised_or. left.
      destruct x; simpl in *; auto. congruence.
    + exact F1.
    + injection H as <- <-. simpl. apply promised_or. left. exact P1.
  - intros s x Hx v n j H Hi. injection H as <- <-. split; [constructor |].
    destruct Hx as [-> | ->]; [exists v; auto | exact (inv_nil _ _ Hi)].
  - intros s v n j H Hi. split; [constructor | exact (inv_nil _ _ Hi)].
  - intros s v n j H Hi. split; [constructor | intros _; exact (inv_nil _ _ Hi)].
  - intros s v n j H Hi. injection H as <- <-. split; [constructor | exists v; auto].
  - (* OChoose *) intros a b s x s' e _ IH v n j H Hi. cbn [chk] in H.
    destruct (chk a v) as [[n1 j1] |] eqn:Ea; [| discriminate]. destruct (chk b v) as [[n2 j2] |]; [| discriminate].
    injection H as <- <-. destruct (IH _ _ _ Ea Hi) as [F P]. split; [exact F |]. simpl. apply promised_or. left. destruct x; simpl in *; auto.
  - intros a b s x s' e _ IH v n j H Hi. cbn [chk] in H.
    destruct (chk a v) as [[n1 j1] |]; [| discriminate]. destruct (chk b v) as [[n2 j2] |] eqn:Eb; [| discriminate].
    injection H as <- <-. destruct (IH _ _ _ Eb Hi) as [F P]. split; [exact F |]. simpl. apply promised_or. right. destruct x; simpl in *; auto.
  - (* OLoop *) intros a s v n j H Hi. destruct (settle_ok _ _ _ _ _ H) as (w & n1 & j1 & -> & -> & Hw & _).
    split; [constructor |]. exists w. split; [reflexivity | exact (inv_weaken _ _ _ Hi Hw)].
  - intros a s x s1 e1 y s2 e2 _ IH1 Hx _ IH2 v n j H Hi. destruct (settle_ok _ _ _ _ _ H) as (w & n1 & j1 & -> & -> & Hw & Ea & Es & Hn & Hj).
    destruct (IH1 _ _ _ Ea (inv_weaken _ _ _ Hi Hw)) as [F1 P1].
    assert (I1 : inv w s1) by (destruct Hx as [-> | ->]; auto).
    destruct (IH2 w _ _ (Es _) I1) as [F2 P2]. split; [apply Forall_app; auto | exact P2].
  - intros a s x s1 e _ IH Hx v n j H Hi. destruct (settle_ok _ _ _ _ _ H) as (w & n1 & j1 & -> & -> & Hw & Ea & _).
    destruct (IH _ _ _ Ea (inv_weaken _ _ _ Hi Hw)) as [F P]. split; [exact F |].
    destruct Hx as [-> | ->]; exact P.
  - (* OGuard *) intros b h o f s x s1 e1 y s2 e2 _ IH1 Hf IH2 v n j H Hi. cbn [chk] in H.
    destruct (chk b v) as [[nb jb] |] eqn:Eb; [| discriminate]. destruct (chk h []) as [nh |] eqn:Eh; [| discriminate].
    destruct (chk f []) as [[nf jf] |] eqn:Ef; [| discriminate].
    destruct (match nb with Some v1 => chk o v1 | None => Some (None, None) end) as [no |] eqn:Eo; [| discriminate].
    destruct (is_skip f || _) eqn:Ek; [| discriminate].
    injection H as <- <-. destruct (IH1 _ _ _ _ _ Eb eq_refl Eo Hi) as [F1 I1]. simpl.
    destruct I1 as [[-> Hrt] | I1].
    + (* a local returned: no [finally] *)
      rewrite Hrt in Ek. rewrite orb_false_r in Ek. destruct f; try discriminate. inversion Hf; subst. simpl in *.
      split; [rewrite app_nil_r; exact F1 |]. intro E. rewrite Hrt in E. discriminate.
    + destruct (IH2 _ _ _ Ef I1) as [F2 P2]. split; [apply Forall_app; auto |]. apply promised_or. right.
      destruct y; simpl in *; auto. destruct P2 as (w & Ew & Hw). pose proof (inv_nil _ _ Hw). destruct x; simpl; auto; [exists w; auto | apply within_l; exists w; auto].
  - (* OEval *) intros e s r s1 es x He Hx v n j H Hi. cbn [chk] in H. destruct (reads v e) eqn:Er; [| discriminate].
    injection H as <- <-. destruct (eval_ok _ _ _ _ _ _ He Hi Er) as (F & I & _). split; [exact F |].
    destruct Hx as [-> | ->]; [exists v; auto | exact (inv_nil _ _ I)].
  - (* OLet *) intros x e s r s1 es He v n j H Hi. cbn [chk] in H.
    destruct (reads v e && _) eqn:Er; [| discriminate]. injection H as <- <-. apply andb_true_iff in Er as [Er Ev].
    destruct (value_ok _ _ _ _ _ _ _ He Hi Er Ev) as (F & I & O). split; [exact F |]. exists (x :: v). split; [reflexivity |].
    apply put_ok; [exact I | discriminate | exact O].
  - (* OSwap *) intros x e s r s1 es He v n j H Hi. cbn [chk] in H.
    destruct (reads v e && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    destruct (value_ok v e s r s1 es x He Hi) as (F & I & O); [assumption | apply orb_true_iff; auto |].
    pose proof (put_ok v s1 x r false I ltac:(discriminate) O) as Hp.
    destruct (give_old v s1 x r false (obj_of s1 x) I Hp) as [G1 G2]; [auto | | reflexivity |].
    { intros l E1 E2. destruct (O l E2) as (_ & _ & [[_ O2] | (_ & O2 & _)]); [exact (O2 x E1) | contradiction]. }
    split; [apply Forall_app; auto | exists (x :: v); auto].
  - (* OMove *) intros x y s s1 s2 v n j H Hi. cbn [chk] in H.
    destruct (memb x excl && _ && _ && _ && _) eqn:Er; [| discriminate]. injection H as <- <-.
    repeat (apply andb_true_iff in Er as [Er ?]). bools.
    match goal with H : negb (Nat.eqb x y) = true |- _ => apply negb_true_iff, Nat.eqb_neq in H end.
    destruct (move_ok v s x y Hi) as [G1 G2]; auto. split; [| exists (x :: without y v); auto].
    constructor; [eapply has_ok; eassumption |]. apply Forall_app. split; [| exact G1].
    apply used_ok. intros l E. exact (proj2 (i_obj _ _ Hi _ _ E)).
  - (* OSend *) intros y s v n j H Hi. cbn [chk] in H. destruct (has v y && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    split; [constructor; [eapply has_ok; eassumption | apply used_ok; intros l E; exact (proj2 (i_obj _ _ Hi _ _ E))] |].
    exists (without y v). split; [reflexivity |]. apply send_ok; auto.
  - (* OKeep *) intros x s v n j H Hi. cbn [chk] in H. destruct (has v x && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    split; [constructor; [eapply has_ok; eassumption | apply used_ok; intros l E; exact (proj2 (i_obj _ _ Hi _ _ E))] |].
    exists v. split; [reflexivity |]. apply keep_ok; auto. intro Hr. apply (i_room _ _ Hi) in Hr. contradiction.
  - (* OShare *) intros x s v n j H Hi. cbn [chk] in H. destruct (has v x && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    split; [constructor; [eapply has_ok; eassumption | apply used_ok; intros l E; exact (proj2 (i_obj _ _ Hi _ _ E))] |].
    exists v. split; [reflexivity |]. apply keep_ok; auto; unfold upd.
    + rewrite Nat.eqb_refl. discriminate.
    + intros y Hy. apply Nat.eqb_neq in Hy. rewrite Hy. reflexivity.
  - (* ORet *) intros x s v n j H Hi. cbn [chk] in H. destruct (has v x) eqn:Er; [| discriminate].
    split; [constructor; [eapply has_ok; eassumption | apply used_ok; intros l E; exact (proj2 (i_obj _ _ Hi _ _ E))] |].
    simpl. discriminate.
  - (* OGrow: in place *) intros x e s r s1 es l He Hroom Hl v n j H Hi. cbn [chk] in H.
    destruct (reads v e && _ && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    destruct (eval_ok _ _ _ _ _ _ He Hi) as (F & I & _); [assumption |]. split; [| exists v; auto].
    apply Forall_app. split; [exact F |]. constructor; [| constructor]. simpl.
    destruct (i_own _ _ I x l (or_intror Hroom) Hl) as [O1 O2]. split; [exact O1 | split; [exact (proj2 (i_obj _ _ I _ _ Hl)) | exact O2]].
  - (* anew, the old one given back *) intros x e s r s1 es He Hroom s2 v n j H Hi. cbn [chk] in H.
    destruct (reads v e && _ && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    destruct (eval_ok _ _ _ _ _ _ He Hi) as (F & I & _); [assumption |].
    assert (Hp : inv (x :: v) s2).
    { apply put_ok; [exact (inv_fresh _ _ I) | auto |]. intros l [= <-]. simpl. split; [lia |]. split.
      - intro Hf. apply (i_freed _ _ I) in Hf. lia.
      - left. split; [intro He'; apply (i_ext _ _ I) in He'; lia | intros y Ey; apply (i_obj _ _ I) in Ey; lia]. }
    destruct (give_old v (fresh s1) x (Some (next s1)) true (obj_of s1 x) (inv_fresh _ _ I) Hp) as [G1 G2]; [auto | | reflexivity |].
    { intros l E1 [= <-]. simpl in E1. apply (i_obj _ _ I) in E1. lia. }
    split; [| exists v; split; [reflexivity | exact (inv_tail _ _ _ G2)]].
    apply Forall_app; split; [exact F |]. apply Forall_app; split; [| exact G1].
    apply used_ok. intros l E. exact (proj2 (i_obj _ _ I _ _ E)).
  - (* a copy *) intros x e s r s1 es He Hroom v n j H Hi. cbn [chk] in H.
    destruct (reads v e && _ && _ && _) eqn:Er; [| discriminate]. injection H as <- <-. bools.
    destruct (eval_ok _ _ _ _ _ _ He Hi) as (F & I & _); [assumption |].
    split; [apply Forall_app; split; [exact F | apply used_ok; intros l E; exact (proj2 (i_obj _ _ I _ _ E))] |].
    exists v. split; [reflexivity |]. apply (inv_tail x). apply put_ok; [exact (inv_fresh _ _ I) | auto |].
    intros l [= <-]. simpl. split; [lia |]. split.
    + intro Hf. apply (i_freed _ _ I) in Hf. lia.
    + left. split; [intro He'; apply (i_ext _ _ I) in He'; lia | intros y Ey; apply (i_obj _ _ I) in Ey; lia].
  - (* else *) intros b h o s s1 e1 x s2 e2 _ IH1 _ IH2 v nb jb nh no Eb Eh Eo Hi.
    destruct (IH1 _ _ _ Eb Hi) as [F1 (w & -> & I1)]. destruct no as [n j]. destruct (IH2 _ _ _ Eo I1) as [F2 P2].
    split; [apply Forall_app; auto |]. destruct (promised_inv _ _ _ _ _ P2) as [[-> ->] | I2]; [| auto]. left. rewrite orb_true_r. auto.
  - intros b h o s s1 e1 x s2 e2 _ IH1 _ IH2 v nb jb nh no Eb Eh Eo Hi.
    destruct (IH1 _ _ _ Eb Hi) as [F1 I1]. destruct nh as [n j]. destruct (IH2 _ _ _ Eh I1) as [F2 P2].
    split; [apply Forall_app; auto |]. destruct (promised_inv _ _ _ _ _ P2) as [[-> ->] | I2]; [| auto]. left. rewrite orb_true_r. auto.
  - intros b h o s x s1 e _ IH Hx v nb jb nh no Eb Eh Eo Hi. destruct (IH _ _ _ Eb Hi) as [F P].
    split; [exact F |]. destruct (promised_inv _ _ _ _ _ P) as [[-> ->] | I2]; auto.
Qed.

(** Where a function starts: its locals hold nothing (a parameter is then set to [Far]), nothing
    was given back. *)
Definition start (e : list nat) (n : nat) : state := mkstate (fun _ => None) (fun _ => false) (fun _ => false) e [] n.

Theorem owner_sound c e n x s' es : owner_ok c = true -> (forall l, In l e -> l < n) ->
  orun c (start e n) x s' es -> Forall event_ok es.
Proof.
  unfold owner_ok. intros H He Hr. destruct (chk c []) as [[m j] |] eqn:E; [| discriminate].
  apply (proj1 chk_sound _ _ _ _ _ Hr [] m j E). split; simpl; auto; try discriminate; intros l [].
Qed.

End Check.

(** ** Examples

    [while ...: a, b = b, a + b] of exclusive locals 0 and 1: every item is evaluated first (the new
    object into a hidden local, 2), then [b]'s object moves to [a], whose old one is given back. *)
Definition fib : ocmd :=
  OSeq (OLet 0 (Op Zero Zero)) (OSeq (OLet 1 (Op Zero Zero))
    (OLoop (OSeq (OLet 2 (Op (Look 0) (Look 1))) (OSeq (OMove 0 1) (OMove 1 2))))).

Example fib_ok : owner_ok [0; 1; 2] [] [1; 2] fib = true.
Proof. reflexivity. Qed.

(** [a, b, c = c, c, a + 1]: the object of [c] (2) cannot move to both [a] and [b]. *)
Example moved_twice :
  owner_ok [0; 1; 2; 3] [] [2; 3]
    (OSeq (OLet 2 (Op Zero Zero)) (OSeq (OLet 3 (Op (Look 0) Zero)) (OSeq (OMove 0 2) (OSeq (OMove 1 2) (OMove 2 3))))) = false.
Proof. reflexivity. Qed.

(** [x = x + 1] of an exclusive local gives the old object back; of one whose object was stored
    somewhere, it may not. *)
Example swap_kept : map (fun c => owner_ok [0] [] [] (OSeq (OLet 0 (Op Zero Zero)) (OSeq c (OSwap 0 (Op (Look 0) Zero))))) [OSkip; OKeep 0]
  = [true; false].
Proof. reflexivity. Qed.

(** [try: return x / finally: x = x + 1]: the caller's object would be given back. *)
Example return_finally : map (fun f => owner_ok [0] [] [] (OSeq (OLet 0 (Op Zero Zero)) (OGuard (ORet 0) OSkip OSkip f)))
    [OSkip; OSwap 0 (Op (Look 0) Zero)] = [true; false].
Proof. reflexivity. Qed.

(** [t = s; s += u] of a growing [s] (0): the read has to set the room to 0. *)
Example grow_shared : map (fun read => owner_ok [] [0] [] (OSeq (OGrow 0 Far) (OSeq read (OGrow 0 Far)))) [OKeep 0; OShare 0; OEval (Look 0)]
  = [false; true; true].
Proof. reflexivity. Qed.
