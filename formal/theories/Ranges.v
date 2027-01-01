(* SPDX-License-Identifier: MIT *)
(** * Ranges of ints: a function

    The compiler gives each int local of a function one range for the whole function, and each int
    expression the range its operands give it where it stands (docs/design/integers.md, section 2;
    [compiler/ocaml/src/semantic/ranges.ml]). This file checks what it found, given the ranges of the
    locals; the operations are [Bounds.v]'s.

    - *Facts*: a comparison on the branch taken cuts the range of the locals compared, until one of
      them is defined again.
    - *Rule 3*: a local moved by [+=] and [-=] in loops of a known number of steps stays within what it
      was last given, plus what the steps can add.

    The function is a statement [stm] over its int locals, whatever else it does forgotten: [ESay r e]
    marks an expression to which the compiler gives the range [r]. A run stops, [Bad], where a local
    is given a value outside its range.

    The same holds with big integers and without them, where an int of [n] bits wraps modulo 2^n ([size]).

    Theorem [ranges_sound]: if the check [ranges_ok] accepts a function, no run of it is ever [Bad],
    and every expression marked has, each time it is computed, a value in its range.

    The check has two parts, proved apart. [walk] follows the facts and finds each expression's
    range from those of the locals; it leaves a skeleton of the function, the definitions of the
    locals and the loops around them. [side_ok] checks on it, for each end of each local's range, that no
    definition passes it. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Bounds.
Import ListNotations.
Open Scope Z_scope.

(** ** The function *)

Inductive cmp : Type := CLt | CLe | CGt | CGe | CEq | CNe.

Inductive exp : Type :=
| EVal (r : range)  (** a value of which only a range is known, or nothing ([none]) *)
| EVar (v : nat)
| EOp (o : iop) (a b : exp)
| EUn (u : uop) (a : exp)
| EIf (c : cnd) (a b : exp)
| EFrom (c : cnd) (r : range)  (** computed from [c]'s parts by a rule that does not look at them *)
| ESay (r : range) (a : exp)
| EMeet (r : range) (a : exp)  (** [a], whose value is known to be in [r] by something else than these rules *)
with cnd : Type :=
| CCmp (o : cmp) (a b : exp)
| CAnd (c d : cnd)
| COr (c d : cnd)
| CNot (c : cnd)
| CAny  (** any other test *)
| CUse (e : exp)  (** computes [e]; true or false *)
| CThen (c d : cnd).  (** computes both; true or false *)

Inductive exit : Type := XBreak | XContinue | XRaise | XReturn.

Inductive stm : Type :=
| SSkip
| SAssign (v : nat) (e : exp)
| SAug (v : nat) (o : iop) (e : exp) (old new says : range)  (** [v op= e]; [says]: the compiler's range of the value; what [v] held is
                                                                   known to be in [old], and the value in [new], as in [EMeet] *)
| SAny (v : nat) (r : range)  (** another definition of [v], by any value of [r] *)
| SUse (c : cnd)
| SSeq (a b : stm)
| SIf (c : cnd) (a b : stm)
| SWhile (c : cnd) (a : stm)
| SFor (v : nat) (a b : exp) (step : Z) (body : stm)  (** [for v in range(a, b, step)] *)
| SRange (v : nat) (x y step : Z) (body : stm)  (** what is left of one: the value [x] next *)
| SEach (n : option Z) (body : stm)  (** any other [for]: at most [n] steps *)
| STry (b h o f : stm)  (** its body, the handlers, the [else], the [finally] *)
| SExit (x : exit).

(** ** What it does *)

Definition store : Type := nat -> option Z.  (** [None]: not set yet *)
Definition upd (s : store) (v : nat) (z : Z) : store := fun w => if Nat.eqb w v then Some z else s w.

Definition compare (o : cmp) (x y : Z) : bool :=
  match o with CLt => x <? y | CLe => x <=? y | CGt => y <? x | CGe => y <=? x | CEq => x =? y | CNe => negb (x =? y) end.

Definition said : Type := list (range * Z).

Section Semantics.
Variable size : intsize.  (** ints of any size, or of [n] bits that wrap ([Bounds.v]) *)

(** [None]: it raises. *)
Inductive ev (s : store) : exp -> option Z -> said -> Prop :=
| EvVal r z : within r z -> ev s (EVal r) (Some z) []
| EvValR r : ev s (EVal r) None []
| EvVar v : ev s (EVar v) (s v) []
| EvOp o a b x y e1 e2 : ev s a (Some x) e1 -> ev s b (Some y) e2 -> ev s (EOp o a b) (op_val size o x y) (e1 ++ e2)
| EvOpA o a b e1 : ev s a None e1 -> ev s (EOp o a b) None e1
| EvOpB o a b x e1 e2 : ev s a (Some x) e1 -> ev s b None e2 -> ev s (EOp o a b) None (e1 ++ e2)
| EvUn u a x e1 : ev s a (Some x) e1 -> ev s (EUn u a) (un_val size u x) e1
| EvUnA u a e1 : ev s a None e1 -> ev s (EUn u a) None e1
| EvIf c a b (t : bool) z e1 e2 : cev s c (Some t) e1 -> ev s (if t then a else b) z e2 -> ev s (EIf c a b) z (e1 ++ e2)
| EvIfC c a b e1 : cev s c None e1 -> ev s (EIf c a b) None e1
| EvFrom c r t z e1 : cev s c (Some t) e1 -> within r z -> ev s (EFrom c r) (Some z) e1
| EvFromR c r t e1 : cev s c t e1 -> ev s (EFrom c r) None e1
| EvSay r a z e1 : ev s a (Some z) e1 -> ev s (ESay r a) (Some z) (e1 ++ [(r, z)])
| EvSayR r a e1 : ev s a None e1 -> ev s (ESay r a) None e1
| EvMeet r a z e1 : ev s a (Some z) e1 -> within r z -> ev s (EMeet r a) (Some z) e1
| EvMeetR r a e1 : ev s a None e1 -> ev s (EMeet r a) None e1
with cev (s : store) : cnd -> option bool -> said -> Prop :=
| CvCmp o a b x y e1 e2 : ev s a (Some x) e1 -> ev s b (Some y) e2 -> cev s (CCmp o a b) (Some (compare o x y)) (e1 ++ e2)
| CvCmpA o a b e1 : ev s a None e1 -> cev s (CCmp o a b) None e1
| CvCmpB o a b x e1 e2 : ev s a (Some x) e1 -> ev s b None e2 -> cev s (CCmp o a b) None (e1 ++ e2)
| CvAnd c d t e1 e2 : cev s c (Some true) e1 -> cev s d t e2 -> cev s (CAnd c d) t (e1 ++ e2)
| CvAndF c d t e1 : cev s c t e1 -> t <> Some true -> cev s (CAnd c d) t e1
| CvOr c d t e1 e2 : cev s c (Some false) e1 -> cev s d t e2 -> cev s (COr c d) t (e1 ++ e2)
| CvOrT c d t e1 : cev s c t e1 -> t <> Some false -> cev s (COr c d) t e1
| CvNot c t e1 : cev s c t e1 -> cev s (CNot c) (option_map negb t) e1
| CvAny t : cev s CAny t []
| CvUse e z t e1 : ev s e z e1 -> (z = None -> t = None) -> cev s (CUse e) t e1
| CvThen c d u t e1 e2 : cev s c (Some u) e1 -> cev s d t e2 -> cev s (CThen c d) t (e1 ++ e2)
| CvThenT c d u t e1 e2 : cev s c (Some u) e1 -> cev s d (Some t) e2 -> cev s (CThen c d) (Some (negb t)) (e1 ++ e2)
| CvThenR c d e1 : cev s c None e1 -> cev s (CThen c d) None e1.

Scheme ev_mut := Induction for ev Sort Prop with cev_mut := Induction for cev Sort Prop.
Combined Scheme ev_both from ev_mut, cev_mut.

Inductive out : Type := Normal | Exit (x : exit) | Bad.

Variable R : nat -> range.  (** the locals' ranges *)

Definition given (v : nat) (z : Z) : out -> Prop := fun o => (within (R v) z /\ o = Normal) \/ (~ within (R v) z /\ o = Bad).

(** An augmented assignment that wraps has a value outside the range of its local, where that is one
    of a word's: the run stops there, with the value before it wraps. *)
Definition followed (v : nat) (o : iop) (x y : Z) : bool :=
  any_size size || negb (inside_of (R v) (word size)) || match pyop o x y with Some z => in_word size z | None => true end.

(** A step of [range()] is left. *)
Definition left_ (x y step : Z) : bool := if 0 <? step then x <? y else y <? x.

Inductive run : stm -> store -> out -> store -> said -> Prop :=
| RSkip s : run SSkip s Normal s []
| RAssign v e z s o es : ev s e (Some z) es -> given v z o -> run (SAssign v e) s o (upd s v z) es
| RAssignR v e s es : ev s e None es -> run (SAssign v e) s (Exit XRaise) s es
| RAug v o e old new says z0 y z s x es : s v = Some z0 -> within old z0 -> ev s e (Some y) es -> op_val size o z0 y = Some z -> within new z ->
    followed v o z0 y = true -> given v z x -> run (SAug v o e old new says) s x (upd s v z) (es ++ [(says, z)])
| RAugWraps v o e old new says z0 y z s es : s v = Some z0 -> within old z0 -> ev s e (Some y) es -> pyop o z0 y = Some z -> followed v o z0 y = false ->
    run (SAug v o e old new says) s Bad (upd s v z) es
| RAugR v o e old new says z s es : ev s e z es -> run (SAug v o e old new says) s (Exit XRaise) s es
| RAny v r z s o : within r z -> given v z o -> run (SAny v r) s o (upd s v z) []
| RAnyR v r s : run (SAny v r) s (Exit XRaise) s []
| RUse c t s es : cev s c (Some t) es -> run (SUse c) s Normal s es
| RUseR c t s es : cev s c t es -> run (SUse c) s (Exit XRaise) s es
| RSeq a b s s1 o s2 e1 e2 : run a s Normal s1 e1 -> run b s1 o s2 e2 -> run (SSeq a b) s o s2 (e1 ++ e2)
| RSeqX a b s o s1 e1 : run a s o s1 e1 -> o <> Normal -> run (SSeq a b) s o s1 e1
| RIf c (t : bool) a b s o s1 e1 e2 : cev s c (Some t) e1 -> run (if t then a else b) s o s1 e2 -> run (SIf c a b) s o s1 (e1 ++ e2)
| RIfR c a b s e1 : cev s c None e1 -> run (SIf c a b) s (Exit XRaise) s e1
| RWhileEnd c a s e1 : cev s c (Some false) e1 -> run (SWhile c a) s Normal s e1
| RWhileR c a s e1 : cev s c None e1 -> run (SWhile c a) s (Exit XRaise) s e1
| RWhile c a s o1 s1 o s2 e1 e2 e3 : cev s c (Some true) e1 -> run a s o1 s1 e2 -> (o1 = Normal \/ o1 = Exit XContinue) ->
    run (SWhile c a) s1 o s2 e3 -> run (SWhile c a) s o s2 (e1 ++ e2 ++ e3)
| RWhileBreak c a s s1 e1 e2 : cev s c (Some true) e1 -> run a s (Exit XBreak) s1 e2 -> run (SWhile c a) s Normal s1 (e1 ++ e2)
| RWhileX c a s o s1 e1 e2 : cev s c (Some true) e1 -> run a s o s1 e2 -> (o = Bad \/ o = Exit XRaise \/ o = Exit XReturn) ->
    run (SWhile c a) s o s1 (e1 ++ e2)
| RFor v a b step body x y s o s1 e1 e2 e3 : ev s a (Some x) e1 -> ev s b (Some y) e2 -> step <> 0 ->
    run (SRange v x y step body) s o s1 e3 -> run (SFor v a b step body) s o s1 (e1 ++ e2 ++ e3)
| RForA v a b step body s z e1 : ev s a z e1 -> run (SFor v a b step body) s (Exit XRaise) s e1
| RForB v a b step body x z s e1 e2 : ev s a (Some x) e1 -> ev s b z e2 -> run (SFor v a b step body) s (Exit XRaise) s (e1 ++ e2)
| RRangeEnd v x y step body s : left_ x y step = false -> run (SRange v x y step body) s Normal s []
| RRangeBad v x y step body s : left_ x y step = true -> ~ within (R v) x -> run (SRange v x y step body) s Bad (upd s v x) []
| RRange v x y step body s o1 s1 o s2 e1 e2 : left_ x y step = true -> within (R v) x ->
    run body (upd s v x) o1 s1 e1 -> (o1 = Normal \/ o1 = Exit XContinue) ->
    run (SRange v (x + step) y step body) s1 o s2 e2 -> run (SRange v x y step body) s o s2 (e1 ++ e2)
| RRangeBreak v x y step body s s1 e1 : left_ x y step = true -> within (R v) x ->
    run body (upd s v x) (Exit XBreak) s1 e1 -> run (SRange v x y step body) s Normal s1 e1
| RRangeX v x y step body s o s1 e1 : left_ x y step = true -> within (R v) x ->
    run body (upd s v x) o s1 e1 -> (o = Bad \/ o = Exit XRaise \/ o = Exit XReturn) -> run (SRange v x y step body) s o s1 e1
| REachEnd n body s : run (SEach n body) s Normal s []
| REachR n body s : run (SEach n body) s (Exit XRaise) s []
| REach n body s o1 s1 o s2 e1 e2 : (forall m, n = Some m -> 0 < m) -> run body s o1 s1 e1 -> (o1 = Normal \/ o1 = Exit XContinue) ->
    run (SEach (option_map Z.pred n) body) s1 o s2 e2 -> run (SEach n body) s o s2 (e1 ++ e2)
| REachBreak n body s s1 e1 : (forall m, n = Some m -> 0 < m) -> run body s (Exit XBreak) s1 e1 -> run (SEach n body) s Normal s1 e1
| REachX n body s o s1 e1 : (forall m, n = Some m -> 0 < m) -> run body s o s1 e1 -> (o = Bad \/ o = Exit XRaise \/ o = Exit XReturn) ->
    run (SEach n body) s o s1 e1
| RTryBad b h o f s s1 e1 : run b s Bad s1 e1 -> run (STry b h o f) s Bad s1 e1
| RTry b h o f s o1 s1 o2 s2 o3 s3 e1 e2 e3 : run b s o1 s1 e1 -> o1 <> Bad -> middle h o o1 s1 o2 s2 e2 -> o2 <> Bad ->
    run f s2 o3 s3 e3 -> run (STry b h o f) s (match o3 with Normal => o2 | _ => o3 end) s3 (e1 ++ e2 ++ e3)
| RTryMid b h o f s o1 s1 s2 e1 e2 : run b s o1 s1 e1 -> o1 <> Bad -> middle h o o1 s1 Bad s2 e2 ->
    run (STry b h o f) s Bad s2 (e1 ++ e2)
| RExit x s : run (SExit x) s (Exit x) s []
(** between the body of a [try] and its [finally]: the [else], a handler, or nothing *)
with middle : stm -> stm -> out -> store -> out -> store -> said -> Prop :=
| MElse h o s o2 s2 es : run o s o2 s2 es -> middle h o Normal s o2 s2 es
| MHandler h o s o2 s2 es : run h s o2 s2 es -> middle h o (Exit XRaise) s o2 s2 es
| MNone h o x s : middle h o (Exit x) s (Exit x) s [].

Scheme run_mut := Induction for run Sort Prop with middle_mut := Induction for middle Sort Prop.

End Semantics.

(** ** What is left when only the definitions of the locals count *)
Inductive sk : Type :=
| KSkip
| KDef (v : nat) (r : range)  (** [v] given some value of [r] *)
| KAug (v : nat) (o : iop) (e r : range)  (** [v op= y] by some [y] of [e]; the value is in [r] *)
| KSeq (a b : sk)
| KAlt (a b : sk)
| KLoop (n : option Z) (a : sk)  (** at most [n] steps *)
| KTry (b h o f : sk).

(** A run of it may be left anywhere. *)
Inductive krun : sk -> store -> out -> store -> Prop :=
| KRExit k s x : x <> Normal -> krun k s x s
| KRSkip s : krun KSkip s Normal s
| KRDef v r z s o : within r z -> krun (KDef v r) s o (upd s v z)
| KRAug v o e r z0 y z s x : s v = Some z0 -> within e y -> pyop o z0 y = Some z -> within r z -> krun (KAug v o e r) s x (upd s v z)
| KRSeq a b s s1 o s2 : krun a s Normal s1 -> krun b s1 o s2 -> krun (KSeq a b) s o s2
| KRSeqX a b s o s1 : krun a s o s1 -> o <> Normal -> krun (KSeq a b) s o s1
| KRAltL a b s o s1 : krun a s o s1 -> krun (KAlt a b) s o s1
| KRAltR a b s o s1 : krun b s o s1 -> krun (KAlt a b) s o s1
| KRLoopEnd n a s : krun (KLoop n a) s Normal s
| KRLoop n a s o1 s1 o s2 : (forall m, n = Some m -> 0 < m) -> krun a s o1 s1 ->
    krun (KLoop (option_map Z.pred n) a) s1 o s2 -> krun (KLoop n a) s o s2
| KRLoopX n a s o1 s1 o : (forall m, n = Some m -> 0 < m) -> krun a s o1 s1 -> krun (KLoop n a) s o s1
| KRTry1 b h o f s o1 s1 x : krun b s o1 s1 -> x <> Normal -> krun (KTry b h o f) s x s1
| KRTry2 b h o f s o1 s1 o2 s2 x : krun b s o1 s1 -> krun (KAlt KSkip (KAlt h o)) s1 o2 s2 -> x <> Normal -> krun (KTry b h o f) s x s2
| KRTry3 b h o f s o1 s1 o2 s2 o3 s3 x : krun b s o1 s1 -> krun (KAlt KSkip (KAlt h o)) s1 o2 s2 -> krun f s2 o3 s3 -> krun (KTry b h o f) s x s3.

(** ** One end of one local's range

    [up]: its upper end; the lower end is the upper one of the values negated. [H] is what the
    definitions that do not count give at most. How far past it the local may be is followed
    through the skeleton: from at most [x] past it, it is at most [max (x + gain, base)] past it
    where the part ends, and never past [max (x + peak, top)] on the way ([None]: no value). *)
Section Side.
Variable v : nat.
Variable up : bool.
Variable count : bool.  (** whether [+=] and [-=] are counted, or taken as any definition *)
Variable H : Z.

Definition sg (z : Z) : Z := if up then z else - z.
Definition end_ (u : bool) (r : range) : bound := if u then hi r else bneg (lo r).

Record sum : Type := mksum { gain : option Z; base : option Z; peak : Z; top : option Z }.

Definition omax (a b : option Z) : option Z :=
  match a, b with Some x, Some y => Some (Z.max x y) | None, _ => b | _, None => a end.
Definition oadd (a : option Z) (k : Z) : option Z := option_map (fun x => x + k) a.
Definition zmax (k : Z) (a : option Z) : Z := match a with Some x => Z.max k x | None => k end.

Definition same : sum := mksum (Some 0) None 0 None.
Definition reset : sum := mksum None (Some 0) 0 (Some 0).
Definition loose (a : sum) : sum := mksum (Some (peak a)) (top a) (peak a) (top a).

Definition seq_ (a b : sum) : sum :=
  mksum (match gain a, gain b with Some x, Some y => Some (x + y) | _, _ => None end)
        (omax (match base a, gain b with Some x, Some y => Some (x + y) | _, _ => None end) (base b))
        (zmax (peak a) (oadd (gain a) (peak b)))
        (omax (omax (top a) (oadd (base a) (peak b))) (top b)).
Definition alt (a b : sum) : sum :=
  mksum (omax (gain a) (gain b)) (omax (base a) (base b)) (Z.max (peak a) (peak b)) (omax (top a) (top b)).

(** [n] steps, each of which may add [peak a], and where a step gives it another value, the steps
    after that one. *)
Definition loop (n : option Z) (a : sum) : option sum :=
  if peak a =? 0 then Some (loose a)
  else match n with
       | None => None
       | Some m =>
         let m := Z.max 0 m in let k := Z.max 0 (m - 1) * peak a in
         Some (mksum (Some (m * peak a)) (oadd (top a) k) (m * peak a) (oadd (top a) k))
       end.

Definition least (e : range) (z : Z) : bool := bleb (Fin z) (lo e).

(** A definition of the local: one that gives at most [H]; [+=], [-=]; [//=] and [>>=] toward 0. *)
Definition step_of (o : iop) (e r : range) : option sum :=
  if bleb (end_ up r) (Fin H) then Some reset
  else if negb count then None
  else match o with
       | OAdd => match end_ up e with Fin t => Some (mksum (Some (Z.max 0 t)) None (Z.max 0 t) None) | _ => None end
       | OSub => match end_ (negb up) e with Fin t => Some (mksum (Some (Z.max 0 t)) None (Z.max 0 t) None) | _ => None end
       | ODiv => if (0 <=? H) && least e 1 then Some same else None
       | OShr => if (0 <=? H) && least e 0 then Some same else None
       | _ => None
       end.

Fixpoint sum_of (k : sk) : option sum :=
  match k with
  | KSkip => Some same
  | KDef w r => if Nat.eqb w v then (if bleb (end_ up r) (Fin H) then Some reset else None) else Some same
  | KAug w o e r => if Nat.eqb w v then step_of o e r else Some same
  | KSeq a b => match sum_of a, sum_of b with Some x, Some y => Some (seq_ x y) | _, _ => None end
  | KAlt a b => match sum_of a, sum_of b with Some x, Some y => Some (alt x y) | _, _ => None end
  | KLoop n a => match sum_of a with Some x => loop n x | None => None end
  | KTry b h o f =>
    match sum_of b, sum_of h, sum_of o, sum_of f with
    | Some b, Some h, Some o, Some f => Some (loose (seq_ (loose b) (seq_ (loose (alt same (alt h o))) f)))
    | _, _, _, _ => None
    end
  end.

(** *** It is right *)

Definition lim (a b : option Z) (x t : Z) : Prop :=
  (exists g, a = Some g /\ t <= x + g) \/ (exists c, b = Some c /\ t <= c).

Definition past (s : store) (P : Z -> Prop) : Prop := forall z, s v = Some z -> P (sg z - H).

Definition good (a : sum) : Prop :=
  (forall g, gain a = Some g -> 0 <= g <= peak a) /\ (forall c, base a = Some c -> 0 <= c /\ exists t, top a = Some t /\ c <= t) /\
  0 <= peak a /\ (forall t, top a = Some t -> 0 <= t).

Lemma lim_peak a x t : good a -> lim (gain a) (base a) x t -> lim (Some (peak a)) (top a) x t.
Proof.
  intros (G & B & _) [(g & E & L) | (c & E & L)].
  - left. exists (peak a). split; [reflexivity |]. specialize (G g E). lia.
  - right. destruct (B c E) as (_ & t' & E' & L'). exists t'. split; [exact E' | lia].
Qed.

Lemma good_same : good same.
Proof. unfold good, same; simpl. repeat split; intros; try discriminate; try lia; injection H0 as <-; lia. Qed.
Lemma good_reset : good reset.
Proof.
  unfold good, reset; simpl. split; [discriminate |]. split; [| split; [lia |]].
  - intros c [= <-]. split; [lia |]. exists 0. split; [reflexivity | lia].
  - intros t [= <-]. lia.
Qed.
Lemma good_loose a : good a -> good (loose a).
Proof.
  intros (_ & _ & P & T). unfold good, loose; simpl. split; [intros g [= <-]; lia |]. split; [| auto].
  intros c E. split; [auto |]. exists c. split; [exact E | lia].
Qed.

Lemma omax_l a b x : a = Some x -> exists y, omax a b = Some y /\ x <= y.
Proof. intros ->. destruct b; simpl; eexists; (split; [reflexivity | lia]). Qed.
Lemma omax_r a b x : b = Some x -> exists y, omax a b = Some y /\ x <= y.
Proof. intros ->. destruct a; simpl; eexists; (split; [reflexivity | lia]). Qed.
Lemma omax_some a b y : omax a b = Some y -> (a = Some y \/ b = Some y).
Proof. destruct a, b; simpl; intros [= <-]; auto. destruct (Z.max_spec z z0) as [[_ ->] | [_ ->]]; auto. Qed.
Lemma zmax_ge k a : k <= zmax k a. Proof. destruct a; simpl; lia. Qed.
Lemma zmax_in k a x : a = Some x -> x <= zmax k a. Proof. intros ->. simpl. lia. Qed.

Lemma good_alt a b : good a -> good b -> good (alt a b).
Proof.
  intros (G & B & P & T) (G' & B' & P' & T'). unfold good, alt; simpl. repeat split.
  - apply omax_some in H0 as [E | E]; [apply G in E | apply G' in E]; lia.
  - apply omax_some in H0 as [E | E]; [apply G in E | apply G' in E]; lia.
  - apply omax_some in H0 as [E | E]; [apply B in E | apply B' in E]; tauto.
  - apply omax_some in H0 as [E | E].
    + destruct (B c E) as (_ & t & Et & L). destruct (omax_l _ (top b) _ Et) as (y & Ey & L'). exists y. split; [exact Ey | lia].
    + destruct (B' c E) as (_ & t & Et & L). destruct (omax_r (top a) _ _ Et) as (y & Ey & L'). exists y. split; [exact Ey | lia].
  - lia.
  - intros t E. apply omax_some in E as [E | E]; auto.
Qed.

Lemma good_seq a b : good a -> good b -> good (seq_ a b).
Proof.
  intros (G & B & P & T) (G' & B' & P' & T'). unfold good, seq_; simpl. repeat split.
  - destruct (gain a) as [x |] eqn:Ea; [| discriminate]. destruct (gain b) as [y |] eqn:Eb; [| discriminate]. injection H0 as <-.
    specialize (G x eq_refl). specialize (G' y eq_refl). lia.
  - destruct (gain a) as [x |] eqn:Ea; [| discriminate]. destruct (gain b) as [y |] eqn:Eb; [| discriminate]. injection H0 as <-.
    specialize (G' y eq_refl). simpl. lia.
  - apply omax_some in H0 as [E | E]; [| apply B' in E; tauto].
    destruct (base a) as [x |] eqn:Ea; [| discriminate]. destruct (gain b) as [y |] eqn:Eb; [| discriminate]. injection E as <-.
    specialize (B x eq_refl). specialize (G' y eq_refl). lia.
  - apply omax_some in H0 as [E | E].
    + destruct (base a) as [x |] eqn:Ea; [| discriminate]. destruct (gain b) as [y |] eqn:Eb; [| discriminate]. injection E as <-.
      specialize (G' y eq_refl). simpl. destruct (omax_r (top a) (Some (x + peak b)) _ eq_refl) as (y1 & E1 & L1).
      destruct (omax_l _ (top b) _ E1) as (y2 & E2 & L2). exists y2. split; [exact E2 | lia].
    + destruct (B' c E) as (_ & t & Et & L). destruct (omax_r (omax (top a) (oadd (base a) (peak b))) _ _ Et) as (y & Ey & L'). exists y. split; [exact Ey | lia].
  - pose proof (zmax_ge (peak a) (oadd (gain a) (peak b))). lia.
  - intros t E. apply omax_some in E as [E | E]; [| auto]. apply omax_some in E as [E | E]; [auto |].
    destruct (base a) as [x |] eqn:Ea; [| discriminate]. injection E as <-. specialize (B x eq_refl). lia.
Qed.

Lemma good_loop n a b : good a -> loop n a = Some b -> good b.
Proof.
  intros Ga. unfold loop. destruct (Z.eqb_spec (peak a) 0); [intros [= <-]; apply good_loose, Ga |].
  destruct n as [m |]; [| discriminate]. intros [= <-]. destruct Ga as (_ & _ & P & T). unfold good; simpl.
  assert (K : 0 <= Z.max 0 (Z.max 0 m - 1) * peak a) by nia. assert (K' : 0 <= Z.max 0 m * peak a) by nia.
  assert (T' : forall t, oadd (top a) (Z.max 0 (Z.max 0 m - 1) * peak a) = Some t -> 0 <= t).
  { intros t E. destruct (top a) as [x |] eqn:Ex; [| discriminate]. injection E as <-. specialize (T x eq_refl). lia. }
  split; [intros g [= <-]; lia |]. split; [| split; [exact K' | exact T']].
  intros c E. split; [exact (T' c E) |]. exists c. split; [exact E | lia].
Qed.

Lemma step_of_good o e r a : step_of o e r = Some a -> good a.
Proof.
  unfold step_of. destruct (bleb _ _); [intros [= <-]; apply good_reset |]. destruct (negb count); [discriminate |].
  assert (C : forall t, good (mksum (Some (Z.max 0 t)) None (Z.max 0 t) None)).
  { intros t. unfold good; simpl. split; [intros g [= <-]; lia |]. split; [discriminate |]. split; [lia | discriminate]. }
  destruct o; try discriminate.
  - destruct (end_ up e); try discriminate. intros [= <-]. apply C.
  - destruct (end_ (negb up) e); try discriminate. intros [= <-]. apply C.
  - destruct (_ && _); [| discriminate]. intros [= <-]. apply good_same.
  - destruct (_ && _); [| discriminate]. intros [= <-]. apply good_same.
Qed.

Lemma sum_of_good k : forall a, sum_of k = Some a -> good a.
Proof.
  induction k; cbn [sum_of]; intros x E.
  - injection E as <-. apply good_same.
  - destruct (Nat.eqb v0 v); [| injection E as <-; apply good_same]. destruct (bleb _ _); [| discriminate]. injection E as <-. apply good_reset.
  - destruct (Nat.eqb v0 v); [eapply step_of_good, E | injection E as <-; apply good_same].
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. injection E as <-. apply good_seq; auto.
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. injection E as <-. apply good_alt; auto.
  - destruct (sum_of k); [| discriminate]. eapply good_loop; [| exact E]. auto.
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. destruct (sum_of k3); [| discriminate].
    destruct (sum_of k4); [| discriminate]. injection E as <-.
    apply good_loose, good_seq; [apply good_loose; auto |]. apply good_seq; [| auto]. apply good_loose, good_alt; [apply good_same |]. apply good_alt; auto.
Qed.

Lemma end_spec r z : within r z -> below (end_ up r) (sg z).
Proof. intros [L U]. unfold end_, sg. destruct up; [exact U | apply bneg_below, L]. Qed.

Lemma reset_ok s r z : within r z -> bleb (end_ up r) (Fin H) = true -> past (upd s v z) (fun t => t <= 0).
Proof.
  intros W E z' Ez. unfold upd in Ez. rewrite Nat.eqb_refl in Ez. injection Ez as <-.
  apply end_spec, below_bleb in W. pose proof (bleb_trans _ _ _ W E) as L. simpl in L. apply Z.leb_le in L. lia.
Qed.

Lemma toward_zero z0 y : 1 <= y -> sg (z0 / y) <= Z.max 0 (sg z0).
Proof.
  intros Hy. unfold sg. pose proof (Z.div_mod z0 y ltac:(lia)). pose proof (Z.mod_pos_bound z0 y ltac:(lia)).
  destruct up; destruct (Z.lt_ge_cases z0 0).
  - assert (z0 / y < 0) by (apply Z.div_lt_upper_bound; lia). lia.
  - pose proof (Z.div_le_upper_bound z0 y z0 ltac:(lia) ltac:(nia)). lia.
  - pose proof (Z.div_le_lower_bound z0 y z0 ltac:(lia) ltac:(nia)). lia.
  - pose proof (Z.div_pos z0 y ltac:(lia) ltac:(lia)). lia.
Qed.

(** What a definition does to the distance. *)
Lemma step_ok o e r a s z0 y z x : step_of o e r = Some a -> 0 <= x -> s v = Some z0 -> sg z0 - H <= x ->
  within e y -> pyop o z0 y = Some z -> within r z -> lim (gain a) (base a) x (sg z - H).
Proof.
  unfold step_of. intros E Hx _ Hz We P Wr.
  destruct (bleb (end_ up r) (Fin H)) eqn:Er.
  { injection E as <-. right. exists 0. split; [reflexivity |].
    apply (reset_ok (fun _ => None) r z Wr Er z). unfold upd. rewrite Nat.eqb_refl. reflexivity. }
  destruct (negb count); [discriminate |]. destruct o; try discriminate; cbn [pyop] in P.
  - pose proof (end_spec e y We) as B. destruct (end_ up e) as [| t |]; try discriminate. injection E as <-. injection P as <-.
    left. exists (Z.max 0 t). split; [reflexivity |]. simpl in B. unfold sg in *. destruct up; lia.
  - assert (B : below (end_ (negb up) e) (sg (- y))).
    { destruct We as [L U]. unfold end_, sg. destruct up; simpl; [apply bneg_below, L | rewrite Z.opp_involutive; exact U]. }
    destruct (end_ (negb up) e) as [| t |]; try discriminate. injection E as <-. injection P as <-.
    left. exists (Z.max 0 t). split; [reflexivity |]. simpl in B. unfold sg in *. destruct up; lia.
  - destruct (0 <=? H) eqn:Eh; [| discriminate]. destruct (least e 1) eqn:El; [| discriminate]. injection E as <-.
    destruct (y =? 0); [discriminate |]. injection P as <-. apply Z.leb_le in Eh.
    destruct We as [L _]. unfold least in El. apply above_bleb in L. pose proof (bleb_trans _ _ _ El L) as G. simpl in G. apply Z.leb_le in G.
    left. exists 0. split; [reflexivity |]. pose proof (toward_zero z0 y G). lia.
  - destruct (0 <=? H) eqn:Eh; [| discriminate]. destruct (least e 0) eqn:El; [| discriminate]. injection E as <-.
    destruct (Z.ltb_spec y 0); [discriminate |]. injection P as <-. apply Z.leb_le in Eh. rewrite Z.shiftr_div_pow2 by lia.
    left. exists 0. split; [reflexivity |]. pose proof (Z.pow_pos_nonneg 2 y ltac:(lia) ltac:(lia)). pose proof (toward_zero z0 (2 ^ y) ltac:(lia)). lia.
Qed.

(** From one bound to the next. *)
Lemma lim_seq a b x t t' : good a -> good b -> 0 <= x -> lim (gain a) (base a) x t ->
  (forall x', 0 <= x' -> t <= x' -> lim (gain b) (base b) x' t') -> lim (gain (seq_ a b)) (base (seq_ a b)) x t'.
Proof.
  intros (G & B & _) _ Hx L K. destruct L as [(g & E & L) | (c & E & L)].
  - specialize (G g E). destruct (K (x + g) ltac:(lia) L) as [(g' & E' & L') | (c' & E' & L')].
    + left. exists (g + g'). simpl. rewrite E, E'. split; [reflexivity | lia].
    + right. simpl. destruct (omax_r (match base a, gain b with Some x, Some y => Some (x + y) | _, _ => None end) _ _ E') as (y & Ey & Ly).
      exists y. split; [exact Ey | lia].
  - destruct (B c E) as [Pc _]. destruct (K c Pc L) as [(g' & E' & L') | (c' & E' & L')].
    + right. simpl. rewrite E, E'. destruct (omax_l (Some (c + g')) (base b) _ eq_refl) as (y & Ey & Ly). exists y. split; [exact Ey | lia].
    + right. simpl. destruct (omax_r (match base a, gain b with Some x, Some y => Some (x + y) | _, _ => None end) _ _ E') as (y & Ey & Ly).
      exists y. split; [exact Ey | lia].
Qed.

Lemma peak_seq_l a b x t : lim (Some (peak a)) (top a) x t -> lim (Some (peak (seq_ a b))) (top (seq_ a b)) x t.
Proof.
  intros [(g & [= <-] & L) | (c & E & L)].
  - left. eexists. split; [reflexivity |]. simpl. pose proof (zmax_ge (peak a) (oadd (gain a) (peak b))). lia.
  - right. simpl. destruct (omax_l _ (oadd (base a) (peak b)) _ E) as (y & Ey & Ly). destruct (omax_l _ (top b) _ Ey) as (y' & Ey' & Ly').
    exists y'. split; [exact Ey' | lia].
Qed.

Lemma peak_seq_r a b x t t' : good a -> 0 <= x -> lim (gain a) (base a) x t ->
  (forall x', 0 <= x' -> t <= x' -> lim (Some (peak b)) (top b) x' t') -> lim (Some (peak (seq_ a b))) (top (seq_ a b)) x t'.
Proof.
  intros (G & B & _) Hx L K. destruct L as [(g & E & L) | (c & E & L)].
  - specialize (G g E). destruct (K (x + g) ltac:(lia) L) as [(g' & [= <-] & L') | (c' & E' & L')].
    + left. eexists. split; [reflexivity |]. simpl. rewrite E. pose proof (zmax_in (peak a) (oadd (Some g) (peak b)) _ eq_refl). lia.
    + right. simpl. destruct (omax_r (omax (top a) (oadd (base a) (peak b))) _ _ E') as (y & Ey & Ly). exists y. split; [exact Ey | lia].
  - destruct (B c E) as [Pc _]. destruct (K c Pc L) as [(g' & [= <-] & L') | (c' & E' & L')].
    + right. simpl. rewrite E. destruct (omax_r (top a) (oadd (Some c) (peak b)) _ eq_refl) as (y & Ey & Ly).
      destruct (omax_l _ (top b) _ Ey) as (y' & Ey' & Ly'). exists y'. split; [exact Ey' | lia].
    + right. simpl. destruct (omax_r (omax (top a) (oadd (base a) (peak b))) _ _ E') as (y & Ey & Ly). exists y. split; [exact Ey | lia].
Qed.

Lemma lim_alt_l a b x t (f : sum -> option Z) (g : sum -> option Z) :
  f (alt a b) = omax (f a) (f b) -> g (alt a b) = omax (g a) (g b) -> lim (f a) (g a) x t -> lim (f (alt a b)) (g (alt a b)) x t.
Proof.
  intros -> -> [(y & E & L) | (y & E & L)].
  - left. destruct (omax_l _ (f b) _ E) as (y' & E' & L'). exists y'. split; [exact E' | lia].
  - right. destruct (omax_l _ (g b) _ E) as (y' & E' & L'). exists y'. split; [exact E' | lia].
Qed.
Lemma lim_alt_r a b x t (f : sum -> option Z) (g : sum -> option Z) :
  f (alt a b) = omax (f a) (f b) -> g (alt a b) = omax (g a) (g b) -> lim (f b) (g b) x t -> lim (f (alt a b)) (g (alt a b)) x t.
Proof.
  intros -> -> [(y & E & L) | (y & E & L)].
  - left. destruct (omax_r (f a) _ _ E) as (y' & E' & L'). exists y'. split; [exact E' | lia].
  - right. destruct (omax_r (g a) _ _ E) as (y' & E' & L'). exists y'. split; [exact E' | lia].
Qed.

Definition follows (k : sk) (s : store) (o : out) (s' : store) : Prop :=
  forall a, sum_of k = Some a -> forall x, 0 <= x -> past s (fun t => t <= x) ->
  (o = Normal -> past s' (lim (gain a) (base a) x)) /\ past s' (lim (Some (peak a)) (top a) x).

Lemma past_same s x a : good a -> 0 <= x -> past s (fun t => t <= x) -> past s (lim (Some (peak a)) (top a) x).
Proof. intros (_ & _ & P & _) Hx Hs z Ez. left. exists (peak a). split; [reflexivity |]. specialize (Hs z Ez). simpl in Hs. lia. Qed.

(** There is a bound where a part ends. *)
Definition ends (a : sum) : Prop := gain a <> None \/ base a <> None.

Lemma omax_none a b : omax a b = None -> a = None /\ b = None.
Proof. destruct a, b; simpl; intros; try discriminate; auto. Qed.

Lemma ends_seq a b : ends a -> ends b -> ends (seq_ a b).
Proof.
  unfold ends, seq_; simpl. destruct (gain a) as [x |], (base a) as [y |], (gain b) as [x' |], (base b) as [y' |]; simpl;
    intros [Ha | Ha] [Hb | Hb]; try congruence; auto; try (left; discriminate); right; discriminate.
Qed.
Lemma ends_alt a b : ends a -> ends (alt a b).
Proof.
  unfold ends, alt; simpl. intros [Ha | Ha]; [left | right]; intros E; apply omax_none in E; tauto.
Qed.

Lemma step_of_ends o e r a : step_of o e r = Some a -> ends a.
Proof.
  unfold step_of. destruct (bleb _ _); [intros [= <-]; right; discriminate |]. destruct (negb count); [discriminate |].
  destruct o; try discriminate.
  - destruct (end_ up e); try discriminate. intros [= <-]. left. discriminate.
  - destruct (end_ (negb up) e); try discriminate. intros [= <-]. left. discriminate.
  - destruct (_ && _); [| discriminate]. intros [= <-]. left. discriminate.
  - destruct (_ && _); [| discriminate]. intros [= <-]. left. discriminate.
Qed.

(** A loop and a [try] have one bound for wherever they are left. *)
Definition flat (a : sum) : Prop := gain a = Some (peak a) /\ base a = top a.

Lemma loop_flat n a b : loop n a = Some b -> flat b.
Proof.
  unfold loop. destruct (peak a =? 0); [intros [= <-]; split; reflexivity |].
  destruct n; [| discriminate]. intros [= <-]. split; reflexivity.
Qed.

Lemma sum_of_ends k : forall a, sum_of k = Some a -> ends a.
Proof.
  induction k; cbn [sum_of]; intros x E.
  - injection E as <-. left. discriminate.
  - destruct (Nat.eqb v0 v); [| injection E as <-; left; discriminate]. destruct (bleb _ _); [| discriminate]. injection E as <-. right. discriminate.
  - destruct (Nat.eqb v0 v); [eapply step_of_ends, E | injection E as <-; left; discriminate].
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. injection E as <-. apply ends_seq; auto.
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. injection E as <-. apply ends_alt; auto.
  - destruct (sum_of k); [| discriminate]. left. rewrite (proj1 (loop_flat _ _ _ E)). discriminate.
  - destruct (sum_of k1); [| discriminate]. destruct (sum_of k2); [| discriminate]. destruct (sum_of k3); [| discriminate].
    destruct (sum_of k4); [| discriminate]. injection E as <-. left. discriminate.
Qed.

(** The bound a state has, as the start of what follows. *)
Lemma past_bound s a x : ends a -> past s (lim (gain a) (base a) x) ->
  exists t, lim (gain a) (base a) x t /\ past s (fun u => u <= t).
Proof.
  intros Ha P. destruct (s v) as [z |] eqn:E.
  - exists (sg z - H). split; [apply P, E |]. intros z' E'. rewrite E in E'. injection E' as <-. lia.
  - assert (N : forall t, past s (fun u => u <= t)) by (intros t z' E'; congruence).
    destruct (gain a) as [g |] eqn:Eg; [exists (x + g); split; [left; exists g; split; [reflexivity | lia] | apply N] |].
    destruct (base a) as [c |] eqn:Ec; [| destruct Ha; congruence]. exists c. split; [right; exists c; split; [reflexivity | lia] | apply N].
Qed.

Lemma then_ends a b s1 s2 x : good a -> good b -> ends a -> 0 <= x -> past s1 (lim (gain a) (base a) x) ->
  (forall x', 0 <= x' -> past s1 (fun t => t <= x') -> past s2 (lim (gain b) (base b) x')) ->
  past s2 (lim (gain (seq_ a b)) (base (seq_ a b)) x).
Proof.
  intros Ga Gb Ea Hx P K z Ez. destruct (past_bound _ _ _ Ea P) as (t & Lt & Pt).
  apply (lim_seq a b x t _ Ga Gb Hx Lt). intros x' Hx' Lx'. apply (K x' Hx'); [| exact Ez].
  intros u Eu. specialize (Pt u Eu). simpl in *. lia.
Qed.

Lemma then_peak a b s1 s2 x : good a -> ends a -> 0 <= x -> past s1 (lim (gain a) (base a) x) ->
  (forall x', 0 <= x' -> past s1 (fun t => t <= x') -> past s2 (lim (Some (peak b)) (top b) x')) ->
  past s2 (lim (Some (peak (seq_ a b))) (top (seq_ a b)) x).
Proof.
  intros Ga Ea Hx P K z Ez. destruct (past_bound _ _ _ Ea P) as (t & Lt & Pt).
  apply (peak_seq_r a b x t _ Ga Hx Lt). intros x' Hx' Lx'. apply (K x' Hx'); [| exact Ez].
  intros u Eu. specialize (Pt u Eu). simpl in *. lia.
Qed.

Lemma both_flat s o a x : flat a -> past s (lim (Some (peak a)) (top a) x) ->
  (o = Normal -> past s (lim (gain a) (base a) x)) /\ past s (lim (Some (peak a)) (top a) x).
Proof. intros [E1 E2] P. rewrite E1, E2. auto. Qed.

Lemma both_reset s r z o x : within r z -> bleb (end_ up r) (Fin H) = true ->
  (o = Normal -> past (upd s v z) (lim (gain reset) (base reset) x)) /\ past (upd s v z) (lim (Some (peak reset)) (top reset) x).
Proof.
  intros W E. pose proof (reset_ok s r z W E) as P. split; [intros _ |]; intros u Eu; specialize (P u Eu); right; exists 0; auto.
Qed.

Lemma both_other s w z o x : 0 <= x -> w <> v -> past s (fun t => t <= x) ->
  (o = Normal -> past (upd s w z) (lim (gain same) (base same) x)) /\ past (upd s w z) (lim (Some (peak same)) (top same) x).
Proof.
  intros Hx N P. assert (Q : past (upd s w z) (lim (Some 0) None x)).
  { intros u Eu. unfold upd in Eu. destruct (Nat.eqb_spec v w); [congruence |]. specialize (P u Eu). simpl in P. left. exists 0. split; [reflexivity | lia]. }
  split; [intros _ |]; exact Q.
Qed.

(** One step more. *)
Lemma loop_step n a b b' s1 s2 x : good a -> loop n a = Some b -> loop (option_map Z.pred n) a = Some b' ->
  (forall m, n = Some m -> 0 < m) -> 0 <= x -> past s1 (lim (Some (peak a)) (top a) x) ->
  (forall x', 0 <= x' -> past s1 (fun t => t <= x') -> past s2 (lim (Some (peak b')) (top b') x')) ->
  past s2 (lim (Some (peak b)) (top b) x).
Proof.
  intros Ga E E' Hn Hx P K z Ez. pose proof (good_loose a Ga) as Gl.
  destruct (past_bound s1 (loose a) x) as (t & Lt & Pt); [left; discriminate | exact P |].
  destruct Ga as (_ & _ & Pp & Pt').
  assert (Q : exists x', 0 <= x' /\ t <= x' /\ (x' = x + peak a \/ top a = Some x')).
  { destruct Lt as [(g & [= <-] & L) | (c & Ec & L)]; [exists (x + peak a) | exists c]; simpl in *; auto. split; [lia | auto]. }
  destruct Q as (x' & Hx' & Lx' & Q).
  assert (K' := K x' Hx' ltac:(intros u Eu; specialize (Pt u Eu); simpl in *; lia) z Ez). clear K.
  unfold loop in E, E'. destruct (Z.eqb_spec (peak a) 0) as [Z0 | NZ].
  - injection E as <-. injection E' as <-. simpl in *. destruct K' as [(g & [= <-] & L) | (c & Ec & L)].
    + destruct Q as [-> | Q]; [left; eexists; split; [reflexivity | lia] | right; exists x'; split; [exact Q | lia]].
    + right. exists c. auto.
  - destruct n as [m |]; [| discriminate]. simpl in E'. specialize (Hn m eq_refl). injection E as <-. injection E' as <-. simpl in *.
    rewrite (Z.max_r 0 m) by lia. rewrite (Z.max_r 0 (Z.pred m)) in K' by lia. rewrite (Z.max_r 0 (m - 1)) by lia.
    destruct K' as [(g & [= <-] & L) | (c & Ec & L)].
    + destruct Q as [-> | Q].
      * left. eexists. split; [reflexivity |]. nia.
      * right. rewrite Q. simpl. eexists. split; [reflexivity |]. nia.
    + destruct (top a) as [q |] eqn:Et; [| discriminate]. injection Ec as <-. right. simpl. eexists. split; [reflexivity |].
      assert (Z.max 0 (Z.pred m - 1) <= m - 1) by lia. nia.
Qed.

Lemma loop_pred n a b : (forall m, n = Some m -> 0 < m) -> loop n a = Some b -> exists b', loop (option_map Z.pred n) a = Some b'.
Proof. unfold loop. destruct (peak a =? 0); [eauto |]. destruct n; [simpl; eauto | discriminate]. Qed.

Lemma loop_one n a b x t : good a -> loop n a = Some b -> (forall m, n = Some m -> 0 < m) ->
  lim (Some (peak a)) (top a) x t -> lim (Some (peak b)) (top b) x t.
Proof.
  intros (_ & _ & Pp & _) E Hn L. unfold loop in E. destruct (peak a =? 0); [injection E as <-; exact L |].
  destruct n as [m |]; [| discriminate]. injection E as <-. specialize (Hn m eq_refl). cbn [peak top].
  destruct L as [(g & [= <-] & L) | (c & Ec & L)].
  - left. eexists. split; [reflexivity |]. rewrite Z.max_r by lia. nia.
  - right. rewrite Ec. simpl. eexists. split; [reflexivity |].
    assert (0 <= Z.max 0 (Z.max 0 m - 1) * peak a) by nia. lia.
Qed.

Theorem drift k s o s' : krun k s o s' -> forall a, sum_of k = Some a -> forall x, 0 <= x -> past s (fun t => t <= x) ->
  (o = Normal -> past s' (lim (gain a) (base a) x)) /\ past s' (lim (Some (peak a)) (top a) x).
Proof.
  induction 1; intros A E x0 Hx P; pose proof (sum_of_good _ _ E) as G.
  - split; [contradiction |]. apply past_same; assumption.
  - injection E as <-. assert (Q : past s (lim (Some 0) None x0)) by (intros z Ez; left; exists 0; split; [reflexivity | specialize (P z Ez); simpl in P; lia]).
    split; [intros _ |]; exact Q.
  - cbn [sum_of] in E. destruct (Nat.eqb_spec v0 v) as [-> | N].
    + destruct (bleb (end_ up r) (Fin H)) eqn:Er; [| discriminate]. injection E as <-. eapply both_reset; eassumption.
    + injection E as <-. apply both_other; assumption.
  - cbn [sum_of] in E. destruct (Nat.eqb_spec v0 v) as [-> | N].
    + assert (Q : past (upd s v z) (lim (gain A) (base A) x0)).
      { intros u Eu. unfold upd in Eu. rewrite Nat.eqb_refl in Eu. injection Eu as <-.
        eapply step_ok; try eassumption. exact (P z0 H0). }
      split; [intros _; exact Q |]. intros u Eu. apply lim_peak; [exact G | exact (Q u Eu)].
    + injection E as <-. apply both_other; assumption.
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. destruct (sum_of b) as [sb |] eqn:Eb; [| discriminate].
    injection E as <-. pose proof (sum_of_good _ _ Ea) as Ga. pose proof (sum_of_good _ _ Eb) as Gb.
    destruct (IHkrun1 _ eq_refl x0 Hx P) as [P1 _]. specialize (P1 eq_refl). split.
    + intros En. apply (then_ends sa sb s1); auto; [eapply sum_of_ends, Ea |]. intros x' Hx' P'. exact (proj1 (IHkrun2 _ eq_refl x' Hx' P') En).
    + apply (then_peak sa sb s1); auto; [eapply sum_of_ends, Ea |]. intros x' Hx' P'. exact (proj2 (IHkrun2 _ eq_refl x' Hx' P')).
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. destruct (sum_of b) as [sb |] eqn:Eb; [| discriminate].
    injection E as <-. split; [contradiction |]. intros z Ez. apply peak_seq_l. exact (proj2 (IHkrun _ eq_refl x0 Hx P) z Ez).
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. destruct (sum_of b) as [sb |] eqn:Eb; [| discriminate].
    injection E as <-. destruct (IHkrun _ eq_refl x0 Hx P) as [P1 P2]. split.
    + intros En z Ez. exact (lim_alt_l sa sb _ _ gain base eq_refl eq_refl (P1 En z Ez)).
    + intros z Ez. destruct (P2 z Ez) as [(g & [= <-] & L) | (c & Ec & L)].
      * left. eexists. split; [reflexivity |]. simpl. lia.
      * right. simpl. destruct (omax_l _ (top sb) _ Ec) as (y & Ey & Ly). exists y. split; [exact Ey | lia].
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. destruct (sum_of b) as [sb |] eqn:Eb; [| discriminate].
    injection E as <-. destruct (IHkrun _ eq_refl x0 Hx P) as [P1 P2]. split.
    + intros En z Ez. exact (lim_alt_r sa sb _ _ gain base eq_refl eq_refl (P1 En z Ez)).
    + intros z Ez. destruct (P2 z Ez) as [(g & [= <-] & L) | (c & Ec & L)].
      * left. eexists. split; [reflexivity |]. simpl. lia.
      * right. simpl. destruct (omax_r (top sa) _ _ Ec) as (y & Ey & Ly). exists y. split; [exact Ey | lia].
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate].
    apply both_flat; [eapply loop_flat, E | apply past_same; assumption].
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. pose proof (sum_of_good _ _ Ea) as Ga.
    apply both_flat; [eapply loop_flat, E |]. destruct (loop_pred _ _ _ H0 E) as (b' & E').
    destruct (IHkrun1 _ eq_refl x0 Hx P) as [_ P1]. eapply loop_step; try eassumption.
    intros x' Hx' P'. assert (Eb : sum_of (KLoop (option_map Z.pred n) a) = Some b') by (cbn [sum_of]; rewrite Ea; exact E').
    exact (proj2 (IHkrun2 _ Eb x' Hx' P')).
  - cbn [sum_of] in E. destruct (sum_of a) as [sa |] eqn:Ea; [| discriminate]. pose proof (sum_of_good _ _ Ea) as Ga.
    apply both_flat; [eapply loop_flat, E |]. destruct (IHkrun _ eq_refl x0 Hx P) as [_ P1].
    intros z Ez. eapply loop_one; try eassumption. exact (P1 z Ez).
  - cbn [sum_of] in E. destruct (sum_of b) as [b' |] eqn:Eb; [| discriminate]. destruct (sum_of h) as [h' |] eqn:Eh; [| discriminate].
    destruct (sum_of o) as [o' |] eqn:Eo; [| discriminate]. destruct (sum_of f) as [f' |] eqn:Ef; [| discriminate]. injection E as <-.
    apply both_flat; [split; reflexivity |]. destruct (IHkrun _ eq_refl x0 Hx P) as [_ P1].
    intros z Ez. apply peak_seq_l. exact (P1 z Ez).
  - cbn [sum_of] in E, IHkrun2. destruct (sum_of b) as [b' |] eqn:Eb; [| discriminate]. destruct (sum_of h) as [h' |] eqn:Eh; [| discriminate].
    destruct (sum_of o) as [o' |] eqn:Eo; [| discriminate]. destruct (sum_of f) as [f' |] eqn:Ef; [| discriminate]. injection E as <-.
    apply both_flat; [split; reflexivity |]. destruct (IHkrun1 _ eq_refl x0 Hx P) as [_ P1].
    pose proof (sum_of_good _ _ Eb) as Gb. unfold loose at 1 5. cbn [peak top].
    apply (then_peak (loose b') _ s1); [apply good_loose, Gb | left; discriminate | exact Hx | exact P1 |].
    intros x' Hx' P'. intros z Ez. apply peak_seq_l. exact (proj2 (IHkrun2 _ eq_refl x' Hx' P') z Ez).
  - cbn [sum_of] in E, IHkrun2. destruct (sum_of b) as [b' |] eqn:Eb; [| discriminate]. destruct (sum_of h) as [h' |] eqn:Eh; [| discriminate].
    destruct (sum_of o) as [o' |] eqn:Eo; [| discriminate]. destruct (sum_of f) as [f' |] eqn:Ef; [| discriminate]. injection E as <-.
    apply both_flat; [split; reflexivity |]. destruct (IHkrun1 _ eq_refl x0 Hx P) as [_ P1].
    pose proof (sum_of_good _ _ Eb) as Gb. unfold loose at 1 5. cbn [peak top].
    apply (then_peak (loose b') _ s1); [apply good_loose, Gb | left; discriminate | exact Hx | exact P1 |].
    intros x' Hx' P'. apply (then_peak (loose (alt same (alt h' o'))) f' s2); [| left; discriminate | exact Hx' | exact (proj2 (IHkrun2 _ eq_refl x' Hx' P')) |].
    + apply good_loose, good_alt; [apply good_same |]. apply good_alt; eapply sum_of_good; eassumption.
    + intros x'' Hx'' P''. exact (proj2 (IHkrun3 _ eq_refl x'' Hx'' P'')).
Qed.

End Side.

(** ** The walk *)

(** [v]'s value is in [r], until one of [ds] is defined: [v] and the locals it was compared with. *)
Record fact : Type := mkfact { fv : nat; fr : range; fds : list nat }.

Definition holds (s : store) (F : list fact) : Prop :=
  forall f z, In f F -> s (fv f) = Some z -> within (fr f) z.

Definition memb (x : nat) (l : list nat) : bool := existsb (Nat.eqb x) l.
Definition drop (vs : list nat) (F : list fact) : list fact :=
  filter (fun f => negb (memb (fv f) vs || existsb (fun d => memb d vs) (fds f))) F.

Fixpoint locals (e : exp) : list nat :=
  match e with
  | EVal _ => [] | EVar v => [v] | EOp _ a b => locals a ++ locals b | EUn _ a | ESay _ a | EMeet _ a => locals a
  | EIf c a b => clocals c ++ locals a ++ locals b | EFrom c _ => clocals c
  end
with clocals (c : cnd) : list nat :=
  match c with
  | CCmp _ a b => locals a ++ locals b | CAnd c d | COr c d | CThen c d => clocals c ++ clocals d
  | CNot c => clocals c | CAny => [] | CUse e => locals e
  end.

Fixpoint local_of (e : exp) : option nat := match e with EVar v => Some v | ESay _ a | EMeet _ a => local_of a | _ => None end.

(** What [v <> n] says of a [v] in [mine]: where [n] is an end of it, the end is the next. *)
Definition cut_apart (mine : range) (n : Z) : range :=
  mkrange (match lo mine with Fin l => if l =? n then Fin (n + 1) else NegInf | _ => NegInf end)
          (match hi mine with Fin h => if h =? n then Fin (n - 1) else PosInf | _ => PosInf end).

(** What [v o w] says of [v], which is in [mine], for a [w] of the range [r]. *)
Definition cut_of (o : cmp) (mine r : range) : range :=
  match o with
  | CLt => mkrange NegInf (badd (hi r) (Fin (-1))) | CLe => mkrange NegInf (hi r)
  | CGt => mkrange (badd (lo r) (Fin 1)) PosInf | CGe => mkrange (lo r) PosInf
  | CEq => r
  | CNe => match lo r, hi r with Fin l, Fin h => if l =? h then cut_apart mine l else none | _, _ => none end
  end.
Definition turned (o : cmp) : cmp := match o with CLt => CGt | CLe => CGe | CGt => CLt | CGe => CLe | o => o end.
Definition opposite (o : cmp) : cmp := match o with CLt => CGe | CLe => CGt | CGt => CLe | CGe => CLt | CEq => CNe | CNe => CEq end.

Definition facts_of (o : cmp) (a b : exp) (ra rb : range) : list fact :=
  let one x o' other mine r := match local_of x with Some v => [mkfact v (cut_of o' mine r) (v :: locals other)] | None => [] end in
  one a o b ra rb ++ one b (turned o) a rb ra.

(** A local's range where it is read; a cut that leaves nothing, where it cannot be read, is not made. *)
Definition cut (F : list fact) (v : nat) (r : range) : range :=
  let '(l, h) := fold_left (fun p f => if Nat.eqb (fv f) v then (bmax (fst p) (lo (fr f)), bmin (snd p) (hi (fr f))) else p) F (lo r, hi r) in
  if bleb l h then make l h else r.

(** What is in [x] and known to be in [r] too; where nothing can be, the code does not run and it is left as it was. *)
Definition confine (x r : range) : range :=
  let l := bmax (lo x) (lo r) in let h := bmin (hi x) (hi r) in if bleb l h then make l h else x.

Section Walk.
Variable size : intsize.
Variable R : nat -> range.

Fixpoint rng (F : list fact) (e : exp) : option range :=
  match e with
  | EVal r => Some (make (lo r) (hi r))
  | EVar v => Some (cut F v (R v))
  | EOp o a b => match rng F a, rng F b with Some x, Some y => Some (op_range size o x y) | _, _ => None end
  | EUn u a => option_map (un_range size u) (rng F a)
  | EIf c a b =>
    match cfacts F c with
    | Some (h, f) => match rng (h ++ F) a, rng (f ++ F) b with Some x, Some y => Some (hull x y) | _, _ => None end
    | None => None
    end
  | EFrom c r => match cfacts F c with Some _ => Some (make (lo r) (hi r)) | None => None end
  | ESay r a => match rng F a with Some x => if inside_of x r then Some x else None | None => None end
  | EMeet r a => option_map (fun x => confine x r) (rng F a)
  end
(** the facts where a condition holds, and where it does not *)
with cfacts (F : list fact) (c : cnd) : option (list fact * list fact) :=
  match c with
  | CCmp o a b => match rng F a, rng F b with Some x, Some y => Some (facts_of o a b x y, facts_of (opposite o) a b x y) | _, _ => None end
  | CAnd c d => match cfacts F c with Some (h, _) => match cfacts (h ++ F) d with Some (h', _) => Some (h ++ h', []) | None => None end | None => None end
  | COr c d => match cfacts F c with Some (_, f) => match cfacts (f ++ F) d with Some (_, f') => Some ([], f ++ f') | None => None end | None => None end
  | CNot c => match cfacts F c with Some (h, f) => Some (f, h) | None => None end
  | CAny => Some ([], [])
  | CUse e => match rng F e with Some _ => Some ([], []) | None => None end
  | CThen c d => match cfacts F c, cfacts F d with Some _, Some _ => Some ([], []) | _, _ => None end
  end.

Fixpoint defs (s : stm) : list nat :=
  match s with
  | SAssign v _ | SAug v _ _ _ _ _ | SAny v _ => [v]
  | SSeq a b | SIf _ a b => defs a ++ defs b
  | SWhile _ a | SEach _ a => defs a
  | SFor v _ _ _ a | SRange v _ _ _ a => v :: defs a
  | STry b h o f => defs b ++ defs h ++ defs o ++ defs f
  | _ => []
  end.

(** it never ends normally: its last statement does not *)
Fixpoint leaves (s : stm) : bool :=
  match s with SExit _ => true | SSeq _ b => leaves b | SIf _ a b => leaves a && leaves b | _ => false end.

Fixpoint breaks (s : stm) : bool :=
  match s with
  | SExit XBreak => true | SSeq a b | SIf _ a b => breaks a || breaks b
  | STry b h o f => breaks b || breaks h || breaks o || breaks f | _ => false
  end.

Definition range_var (ra rb : range) (step : Z) : range :=
  if 0 <? step then make (lo ra) (badd (hi rb) (Fin (-1))) else make (badd (lo rb) (Fin 1)) (hi ra).

Definition range_steps (ra rb : range) (step : Z) : option Z :=
  match (if 0 <? step then (hi rb, lo ra) else (hi ra, lo rb)) with
  | (Fin h, Fin l) => Some (Z.max 0 (- (- (h - l) / Z.abs step)))
  | _ => None
  end.

(** the facts after the statement, and its skeleton; [None]: an expression is not in the range marked *)
Fixpoint walk (F : list fact) (s : stm) : option (list fact * sk) :=
  match s with
  | SSkip | SExit _ => Some (F, KSkip)
  | SAssign v e => match rng F e with Some r => Some (drop [v] F, KDef v r) | None => None end
  | SAug v o e old new says =>
    match rng F e with
    | Some re =>
      let r0 := confine (cut F v (R v)) old in
      let r := confine (op_range size o r0 re) new in
      if inside_of (mkrange (bmax (lo r) (lo (R v))) (bmin (hi r) (hi (R v)))) says
      then Some (drop [v] F, if any_size size || inside_of (R v) (word size) then KAug v o re (if any_size size then confine (binop o r0 re) new else binop o r0 re) else KDef v r) else None
    | None => None
    end
  | SAny v r => Some (drop [v] F, KDef v r)
  | SUse c => match cfacts F c with Some _ => Some (F, KSkip) | None => None end
  | SSeq a b => match walk F a with Some (F1, k1) => match walk F1 b with Some (F2, k2) => Some (F2, KSeq k1 k2) | None => None end | None => None end
  | SIf c a b =>
    match cfacts F c with
    | Some (h, f) =>
      match walk (h ++ F) a, walk (f ++ F) b with
      | Some (Fa, ka), Some (Fb, kb) =>
        Some (if leaves a && negb (leaves b) then Fb else if leaves b && negb (leaves a) then Fa else drop (defs a ++ defs b) F, KAlt ka kb)
      | _, _ => None
      end
    | None => None
    end
  | SWhile c a =>
    let F0 := drop (defs a) F in
    match cfacts F0 c with
    | Some (h, f) => match walk (h ++ F0) a with Some (_, k) => Some (if breaks a then F0 else f ++ F0, KLoop None k) | None => None end
    | None => None
    end
  | SFor v a b step body =>
    match rng F a, rng F b with
    | Some ra, Some rb =>
      let F0 := drop (v :: defs body) F in
      match walk F0 body with
      | Some (_, k) => Some (F0, KLoop (range_steps ra rb step) (KSeq (KDef v (range_var ra rb step)) k))
      | None => None
      end
    | _, _ => None
    end
  | SRange _ _ _ _ _ => None
  | SEach n a =>
    let F0 := drop (defs a) F in
    match walk F0 a with Some (_, k) => Some (F0, KLoop n k) | None => None end
  | STry b h o f =>
    let F0 := drop (defs b ++ defs h ++ defs o ++ defs f) F in
    match walk F b, walk F0 h, walk F0 o, walk F0 f with
    | Some (_, kb), Some (_, kh), Some (_, ko), Some (_, kf) => Some (F0, KTry kb kh ko kf)
    | _, _, _, _ => None
    end
  end.

(** *** Expressions *)

Definition said_ok (es : said) : Prop := Forall (fun p => within (fst p) (snd p)) es.
Definition in_range (s : store) : Prop := forall v z, s v = Some z -> within (R v) z.

Hypothesis R_fits : forall v, fits (R v).

Lemma make_keeps r z : within r z -> within (make (lo r) (hi r)) z.
Proof. intros [L U]. apply make_within; [apply above_over, L | apply below_under, U]. Qed.

Lemma cut_sound s F v z : in_range s -> holds s F -> s v = Some z -> within (cut F v (R v)) z.
Proof.
  intros I HF E. unfold cut.
  assert (K : forall G p, incl G F -> above (fst p) z -> below (snd p) z ->
    let q := fold_left (fun p f => if Nat.eqb (fv f) v then (bmax (fst p) (lo (fr f)), bmin (snd p) (hi (fr f))) else p) G p in
    above (fst q) z /\ below (snd q) z).
  { induction G as [| f G IH]; intros p Hi L U; simpl; [auto |].
    assert (Hi' : incl G F) by (intros x Hx; apply Hi; right; exact Hx).
    destruct (Nat.eqb_spec (fv f) v) as [Ef |]; [| apply IH; assumption].
    destruct (HF f z (Hi f (or_introl eq_refl)) ltac:(rewrite Ef; exact E)) as [L' U'].
    apply IH; [exact Hi' | apply above_bmax; assumption | apply below_bmin; assumption]. }
  specialize (K F (lo (R v), hi (R v)) (incl_refl F) (proj1 (I v z E)) (proj2 (I v z E))). cbv zeta in K.
  destruct (fold_left _ F (lo (R v), hi (R v))) as [l h]. simpl in K. destruct K as [L U].
  destruct (bleb l h); [apply make_within; [apply above_over, L | apply below_under, U] | exact (I v z E)].
Qed.

Lemma cut_fits F v : fits (cut F v (R v)).
Proof. unfold cut. destruct (fold_left _ _ _) as [l h]. destruct (bleb l h); [apply make_fits | apply R_fits]. Qed.

Lemma confine_fits x r : fits x -> fits (confine x r).
Proof. intros H. unfold confine. destruct (bleb _ _); [apply make_fits | exact H]. Qed.
Lemma confine_sound x r z : within x z -> within r z -> within (confine x r) z.
Proof.
  intros [L U] [L' U']. unfold confine. destruct (bleb _ _); [| split; assumption].
  apply make_within; [apply above_over, above_bmax; assumption | apply below_under, below_bmin; assumption].
Qed.

Lemma holds_app s F G : holds s F -> holds s G -> holds s (F ++ G).
Proof. intros H1 H2 f z Hf. apply in_app_iff in Hf as [Hf | Hf]; [apply H1 | apply H2]; exact Hf. Qed.

Lemma holds_nil s : holds s []. Proof. intros f z []. Qed.

Lemma cut_apart_ok m n x : within m x -> x <> n -> within (cut_apart m n) x.
Proof.
  intros [L U] D. unfold cut_apart, within; simpl. split.
  - destruct (lo m) as [| l |]; simpl in *; auto. destruct (Z.eqb_spec l n); simpl; auto. lia.
  - destruct (hi m) as [| h |]; simpl in *; auto. destruct (Z.eqb_spec h n); simpl; auto. lia.
Qed.

Lemma cut_of_ok o m r x y : compare o x y = true -> within m x -> within r y -> within (cut_of o m r) x.
Proof.
  intros C M [L U]. unfold within. destruct o; simpl in *; try apply Z.ltb_lt in C; try apply Z.leb_le in C.
  - split; [exact I |]. destruct (hi r); simpl in *; try tauto. lia.
  - split; [exact I |]. destruct (hi r); simpl in *; try tauto. lia.
  - split; [| exact I]. destruct (lo r); simpl in *; try tauto. lia.
  - split; [| exact I]. destruct (lo r); simpl in *; try tauto. lia.
  - apply Z.eqb_eq in C. subst. split; assumption.
  - destruct (lo r) as [| l |]; try (split; exact I). destruct (hi r) as [| h |]; try (split; exact I).
    destruct (Z.eqb_spec l h); [| split; exact I]. simpl in *. apply negb_true_iff, Z.eqb_neq in C.
    apply cut_apart_ok; [exact M | lia].
Qed.

Lemma compare_turned o x y : compare (turned o) y x = compare o x y.
Proof. destruct o; simpl; auto; rewrite Z.eqb_sym; reflexivity. Qed.
Lemma compare_opposite o x y : compare (opposite o) x y = negb (compare o x y).
Proof. destruct o; simpl; rewrite ?negb_involutive; auto; rewrite ?Z.ltb_antisym, ?Z.leb_antisym, ?negb_involutive; auto. Qed.

(** A local compared has, in the store, the value the comparison saw. *)
Lemma local_of_val s e v z es : local_of e = Some v -> ev size s e (Some z) es -> s v = Some z.
Proof.
  revert z es. induction e; simpl; intros z es E H; try discriminate.
  - injection E as <-. inversion H; auto.
  - inversion H; subst. eapply IHe; eassumption.
  - inversion H; subst. eapply IHe; eassumption.
Qed.

Lemma facts_of_ok s o a b ra rb x y ea eb : ev size s a (Some x) ea -> ev size s b (Some y) eb -> within ra x -> within rb y ->
  compare o x y = true -> holds s (facts_of o a b ra rb).
Proof.
  intros Ha Hb Wa Wb C. unfold facts_of. apply holds_app.
  - destruct (local_of a) as [v |] eqn:E; [| apply holds_nil]. intros f z [<- | []] Ez. simpl in *.
    rewrite (local_of_val _ _ _ _ _ E Ha) in Ez. injection Ez as <-. eapply cut_of_ok; eassumption.
  - destruct (local_of b) as [v |] eqn:E; [| apply holds_nil]. intros f z [<- | []] Ez. simpl in *.
    rewrite (local_of_val _ _ _ _ _ E Hb) in Ez. injection Ez as <-. eapply cut_of_ok; [rewrite compare_turned; exact C | exact Wb | exact Wa].
Qed.

Lemma said_app a b : said_ok a -> said_ok b -> said_ok (a ++ b). Proof. intros. apply Forall_app. auto. Qed.

Lemma ev_sound s : in_range s ->
  (forall e z es, ev size s e z es -> forall F r, holds s F -> rng F e = Some r ->
     said_ok es /\ fits r /\ (forall x, z = Some x -> within r x)) /\
  (forall c t es, cev size s c t es -> forall F h f, holds s F -> cfacts F c = Some (h, f) ->
     said_ok es /\ (t = Some true -> holds s h) /\ (t = Some false -> holds s f)).
Proof.
  intros Hs. apply (ev_both size s
    (fun e z es _ => forall F r, holds s F -> rng F e = Some r -> said_ok es /\ fits r /\ (forall x, z = Some x -> within r x))
    (fun c t es _ => forall F h f, holds s F -> cfacts F c = Some (h, f) -> said_ok es /\ (t = Some true -> holds s h) /\ (t = Some false -> holds s f)));
    intros; cbn [rng cfacts] in *.
  - injection H0 as <-. split; [constructor |]. split; [apply make_fits |]. intros x [= <-]. apply make_keeps. assumption.
  - injection H0 as <-. split; [constructor |]. split; [apply make_fits | discriminate].
  - injection H0 as <-. split; [constructor |]. split; [apply cut_fits |]. intros x E. eapply cut_sound; eassumption.
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate]. injection H2 as <-.
    destruct (H _ _ H1 Ea) as (O1 & F1 & W1). destruct (H0 _ _ H1 Eb) as (O2 & F2 & W2).
    split; [apply said_app; assumption |]. split; [apply op_range_fits, F1 |]. intros z E. eapply op_range_sound; eauto.
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate]. injection H1 as <-.
    destruct (H _ _ H0 Ea) as (O1 & F1 & _). split; [exact O1 |]. split; [apply op_range_fits, F1 | discriminate].
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate]. injection H2 as <-.
    destruct (H _ _ H1 Ea) as (O1 & F1 & _). destruct (H0 _ _ H1 Eb) as (O2 & _ & _).
    split; [apply said_app; assumption |]. split; [apply op_range_fits, F1 | discriminate].
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. injection H1 as <-. destruct (H _ _ H0 Ea) as (O1 & F1 & W1).
    split; [exact O1 |]. split; [apply un_range_fits, F1 |]. intros z E. eapply un_range_sound; eauto.
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. injection H1 as <-. destruct (H _ _ H0 Ea) as (O1 & F1 & _).
    split; [exact O1 |]. split; [apply un_range_fits, F1 | discriminate].
  - destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. destruct (rng (h ++ F) a) as [ra |] eqn:Ea; [| discriminate].
    destruct (rng (f ++ F) b) as [rb |] eqn:Eb; [| discriminate]. injection H2 as <-. destruct (H _ _ _ H1 Ec) as (O1 & T & T').
    destruct t.
    + destruct (H0 _ _ (holds_app _ _ _ (T eq_refl) H1) Ea) as (O2 & _ & W). split; [apply said_app; assumption |].
      split; [apply make_fits |]. intros x E. apply hull_l, W, E.
    + destruct (H0 _ _ (holds_app _ _ _ (T' eq_refl) H1) Eb) as (O2 & _ & W). split; [apply said_app; assumption |].
      split; [apply make_fits |]. intros x E. apply hull_r, W, E.
  - destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. destruct (rng (h ++ F) a) as [ra |] eqn:Ea; [| discriminate].
    destruct (rng (f ++ F) b) as [rb |] eqn:Eb; [| discriminate]. injection H1 as <-. destruct (H _ _ _ H0 Ec) as (O1 & _).
    split; [exact O1 |]. split; [apply make_fits | discriminate].
  - destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. injection H1 as <-. destruct (H _ _ _ H0 Ec) as (O1 & _).
    split; [exact O1 |]. split; [apply make_fits |]. intros x [= <-]. apply make_keeps. assumption.
  - destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. injection H1 as <-. destruct (H _ _ _ H0 Ec) as (O1 & _).
    split; [exact O1 |]. split; [apply make_fits | discriminate].
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (inside_of ra r) eqn:Ei; [| discriminate]. injection H1 as <-.
    destruct (H _ _ H0 Ea) as (O1 & F1 & W1). split; [| split; [exact F1 | exact W1]].
    apply said_app; [exact O1 |]. constructor; [| constructor]. simpl. eapply inside_within; [exact Ei | apply W1; reflexivity].
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (inside_of ra r) eqn:Ei; [| discriminate]. injection H1 as <-.
    destruct (H _ _ H0 Ea) as (O1 & F1 & W1). split; [exact O1 | split; [exact F1 | discriminate]].
  - (* what is known besides *)
    destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. injection H1 as <-. destruct (H _ _ H0 Ea) as (O1 & F1 & W1).
    split; [exact O1 |]. split; [apply confine_fits, F1 |]. intros x [= <-]. apply confine_sound; auto.
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. injection H1 as <-. destruct (H _ _ H0 Ea) as (O1 & F1 & W1).
    split; [exact O1 |]. split; [apply confine_fits, F1 | discriminate].
  - (* a comparison *)
    destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate]. injection H2 as <- <-.
    destruct (H _ _ H1 Ea) as (O1 & _ & W1). destruct (H0 _ _ H1 Eb) as (O2 & _ & W2).
    split; [apply said_app; assumption |].
    split; intros [= E]; eapply facts_of_ok; eauto. rewrite compare_opposite, E. reflexivity.
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (H _ _ H0 Ea) as (O1 & _). split; [exact O1 | split; discriminate].
  - destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate].
    destruct (H _ _ H1 Ea) as (O1 & _). destruct (H0 _ _ H1 Eb) as (O2 & _). split; [apply said_app; assumption | split; discriminate].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts (h1 ++ F) d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H2 as <- <-. destruct (H _ _ _ H1 Ec) as (O1 & T & _). specialize (T eq_refl).
    destruct (H0 _ _ _ (holds_app _ _ _ T H1) Ed) as (O2 & T2 & _). split; [apply said_app; assumption |].
    split; [intros E; apply holds_app; auto | intros _; apply holds_nil].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts (h1 ++ F) d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H1 as <- <-. destruct (H _ _ _ H0 Ec) as (O1 & _). split; [exact O1 |]. split; [contradiction | intros _; apply holds_nil].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts (f1 ++ F) d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H2 as <- <-. destruct (H _ _ _ H1 Ec) as (O1 & _ & T). specialize (T eq_refl).
    destruct (H0 _ _ _ (holds_app _ _ _ T H1) Ed) as (O2 & _ & T2). split; [apply said_app; assumption |].
    split; [intros _; apply holds_nil | intros E; apply holds_app; auto].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts (f1 ++ F) d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H1 as <- <-. destruct (H _ _ _ H0 Ec) as (O1 & _). split; [exact O1 |]. split; [intros _; apply holds_nil | contradiction].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. injection H1 as <- <-. destruct (H _ _ _ H0 Ec) as (O1 & T & T').
    split; [exact O1 |]. destruct t as [[|] |]; simpl; split; intros E; try discriminate; auto.
  - injection H0 as <- <-. split; [constructor | split; intros _; apply holds_nil].
  - destruct (rng F e) eqn:Ee; [| discriminate]. injection H1 as <- <-. destruct (H _ _ H0 Ee) as (O1 & _). split; [exact O1 | split; intros _; apply holds_nil].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts F d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H2 as <- <-. destruct (H _ _ _ H1 Ec) as (O1 & _). destruct (H0 _ _ _ H1 Ed) as (O2 & _). split; [apply said_app; assumption | split; intros _; apply holds_nil].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts F d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H2 as <- <-. destruct (H _ _ _ H1 Ec) as (O1 & _). destruct (H0 _ _ _ H1 Ed) as (O2 & _). split; [apply said_app; assumption | split; intros _; apply holds_nil].
  - destruct (cfacts F c) as [[h1 f1] |] eqn:Ec; [| discriminate]. destruct (cfacts F d) as [[h2 f2] |] eqn:Ed; [| discriminate].
    injection H1 as <- <-. destruct (H _ _ _ H0 Ec) as (O1 & _). split; [exact O1 | split; intros _; apply holds_nil].
Qed.

(** *** Statements *)

Lemma memb_In x l : memb x l = true <-> In x l.
Proof.
  unfold memb. rewrite existsb_exists. split; [intros (y & H & E); apply Nat.eqb_eq in E; congruence | intros H; exists x; split; [exact H | apply Nat.eqb_refl]].
Qed.

Lemma holds_drop s s' vs F : holds s F -> (forall w, ~ In w vs -> s' w = s w) -> holds s' (drop vs F).
Proof.
  intros H E f z Hf Ez. unfold drop in Hf. apply filter_In in Hf as [Hf N]. apply negb_true_iff, orb_false_iff in N as [N _].
  apply (H f z Hf). rewrite <- E; [exact Ez |]. intros C. apply memb_In in C. congruence.
Qed.

Lemma drop_drop vs F : drop vs (drop vs F) = drop vs F.
Proof.
  unfold drop. induction F as [| f F IH]; simpl; [reflexivity |].
  destruct (negb _) eqn:E; simpl; [rewrite E, IH; reflexivity | exact IH].
Qed.

Lemma upd_other s v z w : w <> v -> upd s v z w = s w.
Proof. intros N. unfold upd. destruct (Nat.eqb_spec w v); [contradiction | reflexivity]. Qed.

(** Only what a statement defines changes. *)
Lemma run_defs s0 st o s1 es : run size R st s0 o s1 es -> forall w, ~ In w (defs st) -> s1 w = s0 w.
Proof.
  revert st s0 o s1 es.
  apply (run_mut size R (fun st s0 o s1 es _ => forall w, ~ In w (defs st) -> s1 w = s0 w)
    (fun h o' o1 s0 o2 s1 es _ => forall w, ~ In w (defs h ++ defs o') -> s1 w = s0 w));
    intros; cbn [defs] in *; simpl in *; try match goal with _ : cev _ _ _ (Some ?t) _, _ : run _ _ (if ?t then _ else _) _ _ _ _ |- _ => destruct t end;
    repeat match goal with IH : (forall w, ~ _ -> ?s1 w = ?s0 w) |- ?s1 ?w = _ => rewrite IH by (simpl; rewrite ?in_app_iff in *; tauto) end;
    try reflexivity; apply upd_other; intros ->; tauto.
Qed.

Lemma leaves_run st s o s' es : run size R st s o s' es -> leaves st = true -> o <> Normal.
Proof.
  intros H. induction H; simpl; intros L; try discriminate; auto.
  apply andb_true_iff in L as [L1 L2]. destruct t; auto.
Qed.

Lemma breaks_run st s o s' es : run size R st s o s' es -> o = Exit XBreak -> breaks st = true.
Proof.
  revert st s o s' es.
  apply (run_mut size R (fun st s o s' es _ => o = Exit XBreak -> breaks st = true)
    (fun h o' o1 s0 o2 s1 es _ => o2 = Exit XBreak -> breaks h || breaks o' = true \/ o1 = Exit XBreak));
    intros; cbn [breaks] in *; try discriminate; try congruence; auto; rewrite ?orb_true_iff in *;
    try (match goal with g : given _ _ _ _ |- _ => destruct g as [[_ ->] | [_ ->]]; discriminate end);
    try (match goal with _ : cev _ _ _ (Some ?t) _, _ : run _ _ (if ?t then _ else _) _ _ _ _ |- _ => destruct t end); try tauto;
    try (match goal with o : _ \/ _ \/ _ |- _ => destruct o as [-> | [-> | ->]]; discriminate end).
  - destruct o3; [destruct (H0 H2) as [K | K]; [tauto | specialize (H K); tauto] | specialize (H1 H2); tauto | discriminate].
  - match goal with E : Exit _ = Exit _ |- _ => injection E as -> end. reflexivity.
Qed.

(** What the walk says of a statement; a [range()] loop under way is one of which every step left
    is in what the walk found of the whole. *)
Definition shape (F : list fact) (st : stm) (F' : list fact) (k : sk) : Prop :=
  match st with
  | SRange v x y step body =>
    exists n r Fb kb, walk F body = Some (Fb, kb) /\ drop (v :: defs body) F = F /\ F' = F /\ k = KLoop n (KSeq (KDef v r) kb) /\
      forall i, 0 <= i -> left_ (x + i * step) y step = true -> within r (x + i * step) /\ (forall m, n = Some m -> i < m)
  | _ => walk F st = Some (F', k)
  end.

Lemma range_inside ra rb x y step i : within ra x -> within rb y -> step <> 0 -> 0 <= i -> left_ (x + i * step) y step = true ->
  within (range_var ra rb step) (x + i * step) /\ (forall m, range_steps ra rb step = Some m -> i < m).
Proof.
  intros [La Ua] [Lb Ub] Ns Hi L. unfold left_, range_var, range_steps in *. destruct (Z.ltb_spec 0 step).
  - apply Z.ltb_lt in L. split.
    + apply make_within; [apply above_over; destruct (lo ra); simpl in *; try tauto; nia | apply (pred_under _ y); [exact Ub | lia]].
    + intros m E. destruct (hi rb) as [| h |]; try discriminate. destruct (lo ra) as [| l |]; try discriminate. injection E as <-. simpl in *.
      rewrite Z.abs_eq by lia. assert (- (h - l) / step < - i) by (apply Z.div_lt_upper_bound; nia). lia.
  - apply Z.ltb_lt in L. split.
    + apply make_within; [apply (succ_over _ y); [exact Lb | lia] | apply below_under; destruct (hi ra); simpl in *; try tauto; nia].
    + intros m E. destruct (hi ra) as [| h |]; try discriminate. destruct (lo rb) as [| l |]; try discriminate. injection E as <-. simpl in *.
      rewrite Z.abs_neq by lia. assert (- (h - l) / - step < - i) by (apply Z.div_lt_upper_bound; nia). lia.
Qed.

Lemma in_range_upd s v z : in_range s -> within (R v) z -> in_range (upd s v z).
Proof. intros I W w y. unfold upd. destruct (Nat.eqb_spec w v) as [-> |]; [intros [= <-]; exact W | apply I]. Qed.

Definition walked (F : list fact) (k : sk) (F' : list fact) (s : store) (o : out) (s' : store) (es : said) : Prop :=
  krun k s o s' /\ (o <> Bad -> said_ok es /\ in_range s') /\ (o = Normal -> holds s' F').

Lemma one_def F v r s o z : in_range s -> holds s F -> within r z -> given R v z o -> forall es, said_ok es ->
  walked F (KDef v r) (drop [v] F) s o (upd s v z) es.
Proof.
  intros I HF Wr G es O. split; [constructor; exact Wr |]. split.
  - intros N. split; [exact O |]. destruct G as [[W _] | [_ ->]]; [apply in_range_upd; assumption | contradiction].
  - intros _. eapply holds_drop; [exact HF |]. intros w Hw. apply upd_other. simpl in Hw. intros ->. tauto.
Qed.

Lemma stays F k F' s o es : krun k s o s -> in_range s -> said_ok es -> (o = Normal -> holds s F') -> walked F k F' s o s es.
Proof. intros. split; [assumption |]. split; [auto | assumption]. Qed.

Lemma app3 a b c : said_ok a -> said_ok b -> said_ok c -> said_ok (a ++ b ++ c).
Proof. intros. repeat apply said_app; assumption. Qed.

Ltac kr := solve [apply KRSkip | apply KRLoopEnd | constructor; discriminate | constructor | discriminate].

Theorem walk_sound st s o s' es : run size R st s o s' es -> forall F F' k, shape F st F' k -> in_range s -> holds s F -> walked F k F' s o s' es.
Proof.
  revert st s o s' es.
  apply (run_mut size R (fun st s o s' es _ => forall F F' k, shape F st F' k -> in_range s -> holds s F -> walked F k F' s o s' es)
    (fun h o' o1 s o2 s' es _ => forall F Fh kh Fo ko, walk F h = Some (Fh, kh) -> walk F o' = Some (Fo, ko) -> in_range s -> holds s F ->
       krun (KAlt KSkip (KAlt kh ko)) s o2 s' /\ (o2 <> Bad -> said_ok es /\ in_range s'))).
  - intros s F F' k E I HF. injection E as <- <-. apply stays; auto; kr.
  - (* an assignment *)
    intros v e z s o es He G F F' k E I HF. cbn [shape walk] in E. destruct (rng F e) as [r |] eqn:Er; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ He _ _ HF Er) as (O & _ & W). apply one_def; auto.
  - intros v e s es He F F' k E I HF. cbn [shape walk] in E. destruct (rng F e) as [r |] eqn:Er; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ He _ _ HF Er) as (O & _). apply stays; auto; kr.
  - (* an augmented one *)
    intros v o e old new says z0 y z s x es Ez Wo He P Wn Fo G F F' k E I HF. cbn [shape walk] in E. destruct (rng F e) as [re |] eqn:Er; [| discriminate].
    destruct (inside_of _ says) eqn:Is; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ He _ _ HF Er) as (O & _ & W). specialize (W y eq_refl).
    pose proof (confine_sound _ _ _ (cut_sound s F v z0 I HF Ez) Wo) as W0. pose proof (confine_fits _ old (cut_fits F v)) as F0.
    pose proof (confine_sound _ _ _ (op_range_sound size o _ _ _ _ _ F0 W0 W P) Wn) as Wz.
    split.
    { destruct (any_size size || inside_of (R v) (word size)) eqn:Ei; [| constructor; exact Wz].
      (* the value did not wrap *)
      unfold op_val in P. destruct (pyop o z0 y) as [w |] eqn:Ep; [| discriminate]. simpl in P. injection P as <-.
      assert (Eh : (if wraps o then held size else fun z => z) w = w).
      { destruct (wraps o); [| reflexivity]. apply held_in. unfold followed in Fo. rewrite Ep in Fo. destruct (any_size size) eqn:A; [destruct size; [reflexivity | discriminate] |].
        cbn [orb] in Ei, Fo. rewrite Ei in Fo. exact Fo. }
      rewrite Eh in *. econstructor; [exact Ez | exact W | exact Ep | destruct (any_size size); [exact (confine_sound _ _ _ (binop_sound o _ _ _ _ _ F0 W0 W Ep) Wn) | exact (binop_sound o _ _ _ _ _ F0 W0 W Ep)]]. }
    split.
    + intros N. destruct G as [[Wv _] | [_ ->]]; [| contradiction]. split; [| apply in_range_upd; assumption].
      apply said_app; [exact O |]. constructor; [| constructor]. simpl. eapply inside_within; [exact Is |].
      destruct Wz as [L1 U1], Wv as [L2 U2]. split; [apply above_bmax; assumption | apply below_bmin; assumption].
    + intros _. eapply holds_drop; [exact HF |]. intros w Hw. apply upd_other. simpl in Hw. intros ->. tauto.
  - (* one that wraps *)
    intros v o e old new says z0 y z s es Ez Wo He P Fo F F' k E I HF. cbn [shape walk] in E. destruct (rng F e) as [re |] eqn:Er; [| discriminate].
    destruct (inside_of _ says) eqn:Is; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ He _ _ HF Er) as (O & _ & W). specialize (W y eq_refl).
    pose proof (confine_sound _ _ _ (cut_sound s F v z0 I HF Ez) Wo) as W0. pose proof (confine_fits _ old (cut_fits F v)) as F0.
    assert (Ei : any_size size || inside_of (R v) (word size) = true).
    { unfold followed in Fo. destruct (any_size size); [discriminate |]. cbn [orb] in *. destruct (inside_of (R v) (word size)); [reflexivity | discriminate]. }
    assert (An : any_size size = false) by (unfold followed in Fo; destruct (any_size size); [discriminate | reflexivity]).
    rewrite Ei, An. split; [| split; [contradiction | discriminate]].
    econstructor; [exact Ez | exact W | exact P | exact (binop_sound o _ _ _ _ _ F0 W0 W P)].
  - intros v o e old new says z s es He F F' k E I HF. cbn [shape walk] in E. destruct (rng F e) as [re |] eqn:Er; [| discriminate].
    destruct (inside_of _ says) eqn:Is; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ He _ _ HF Er) as (O & _). apply stays; auto; kr.
  - intros v r z s o W G F F' k E I HF. injection E as <- <-. apply one_def; auto. constructor.
  - intros v r s F F' k E I HF. injection E as <- <-. apply stays; auto; kr.
  - intros c t s es Hc F F' k E I HF. cbn [shape walk] in E. destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. injection E as <- <-.
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF Ec) as (O & _). apply stays; auto. kr.
  - intros c t s es Hc F F' k E I HF. cbn [shape walk] in E. destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. injection E as <- <-.
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF Ec) as (O & _). apply stays; auto; kr.
  - (* a sequence *)
    intros a b s s1 o s2 e1 e2 Ha IHa Hb IHb F F' k E I HF. cbn [shape walk] in E.
    destruct (walk F a) as [[F1 k1] |] eqn:Ea; [| discriminate]. destruct (walk F1 b) as [[F2 k2] |] eqn:Eb; [| discriminate]. injection E as <- <-.
    assert (Sa : shape F a F1 k1) by (destruct a; try exact Ea; discriminate).
    assert (Sb : shape F1 b F2 k2) by (destruct b; try exact Eb; discriminate).
    destruct (IHa _ _ _ Sa I HF) as (K1 & O1 & P1). destruct (O1 ltac:(discriminate)) as [Q1 I1].
    destruct (IHb _ _ _ Sb I1 (P1 eq_refl)) as (K2 & O2 & P2).
    split; [econstructor; eassumption |]. split; [| exact P2]. intros N. destruct (O2 N). split; [apply said_app; assumption | assumption].
  - intros a b s o s1 e1 Ha IHa No F F' k E I HF. cbn [shape walk] in E.
    destruct (walk F a) as [[F1 k1] |] eqn:Ea; [| discriminate]. destruct (walk F1 b) as [[F2 k2] |] eqn:Eb; [| discriminate]. injection E as <- <-.
    assert (Sa : shape F a F1 k1) by (destruct a; try exact Ea; discriminate).
    destruct (IHa _ _ _ Sa I HF) as (K1 & O1 & P1). split; [apply KRSeqX; assumption |]. split; [exact O1 | contradiction].
  - (* an if *)
    intros c t a b s o s1 e1 e2 Hc Hr IH F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. destruct (walk (h ++ F) a) as [[Fa ka] |] eqn:Ea; [| discriminate].
    destruct (walk (f ++ F) b) as [[Fb kb] |] eqn:Eb; [| discriminate]. injection E as <- <-.
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF Ec) as (O & Th & Tf).
    assert (Sa : shape (h ++ F) a Fa ka) by (destruct a; try exact Ea; discriminate).
    assert (Sb : shape (f ++ F) b Fb kb) by (destruct b; try exact Eb; discriminate).
    assert (D : holds s1 (drop (defs a ++ defs b) F)).
    { eapply holds_drop; [exact HF |]. intros w Hw. apply (run_defs _ _ _ _ _ Hr). rewrite in_app_iff in Hw. destruct t; tauto. }
    destruct t.
    + destruct (IH _ _ _ Sa I (holds_app _ _ _ (Th eq_refl) HF)) as (K & O2 & P). split; [apply KRAltL, K |].
      split; [intros N; destruct (O2 N); split; [apply said_app; assumption | assumption] |]. intros En.
      destruct (leaves a) eqn:La; [exfalso; exact (leaves_run _ _ _ _ _ Hr La En) |]. simpl.
      destruct (leaves b); simpl; [exact (P En) | exact D].
    + destruct (IH _ _ _ Sb I (holds_app _ _ _ (Tf eq_refl) HF)) as (K & O2 & P). split; [apply KRAltR, K |].
      split; [intros N; destruct (O2 N); split; [apply said_app; assumption | assumption] |]. intros En.
      destruct (leaves b) eqn:Lb; [exfalso; exact (leaves_run _ _ _ _ _ Hr Lb En) |]. rewrite andb_true_r. simpl.
      destruct (leaves a); [exact (P En) | exact D].
  - intros c a b s e1 Hc F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts F c) as [[h f] |] eqn:Ec; [| discriminate]. destruct (walk (h ++ F) a) as [[Fa ka] |] eqn:Ea; [| discriminate].
    destruct (walk (f ++ F) b) as [[Fb kb] |] eqn:Eb; [| discriminate]. injection E as <- <-.
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF Ec) as (O & _). apply stays; auto; kr.
  - (* a while: its end *)
    intros c a s e1 Hc F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts (drop (defs a) F) c) as [[h f] |] eqn:Ec; [| discriminate].
    destruct (walk (h ++ drop (defs a) F) a) as [[Fa ka] |] eqn:Ea; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs a) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF0 Ec) as (O & _ & Tf). apply stays; auto; try kr.
    intros _. destruct (breaks a); [exact HF0 | apply holds_app; auto].
  - intros c a s e1 Hc F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts (drop (defs a) F) c) as [[h f] |] eqn:Ec; [| discriminate].
    destruct (walk (h ++ drop (defs a) F) a) as [[Fa ka] |] eqn:Ea; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs a) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF0 Ec) as (O & _). apply stays; auto; kr.
  - (* a step, and the rest *)
    intros c a s o1 s1 o s2 e1 e2 e3 Hc Ha IHa Ho Hw IHw F F' k E I HF. pose proof E as E0. cbn [shape walk] in E.
    destruct (cfacts (drop (defs a) F) c) as [[h f] |] eqn:Ec; [| discriminate].
    destruct (walk (h ++ drop (defs a) F) a) as [[Fa ka] |] eqn:Ea; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs a) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF0 Ec) as (O & Th & _).
    assert (Sa : shape (h ++ drop (defs a) F) a Fa ka) by (destruct a; try exact Ea; discriminate).
    destruct (IHa _ _ _ Sa I (holds_app _ _ _ (Th eq_refl) HF0)) as (K1 & O1 & _).
    destruct (O1 ltac:(destruct Ho; subst; discriminate)) as [Q1 I1].
    assert (HF1 : holds s1 (drop (defs a) F)) by (eapply holds_drop; [exact HF | exact (run_defs _ _ _ _ _ Ha)]).
    destruct (IHw (drop (defs a) F) (if breaks a then drop (defs a) F else f ++ drop (defs a) F) (KLoop None ka)) as (K2 & O2 & P2); auto.
    { cbn [shape walk]. rewrite drop_drop, Ec, Ea. reflexivity. }
    split; [eapply KRLoop; [discriminate | exact K1 | exact K2] |]. split; [| exact P2].
    intros N. destruct (O2 N). split; [apply app3; assumption | assumption].
  - intros c a s s1 e1 e2 Hc Ha IHa F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts (drop (defs a) F) c) as [[h f] |] eqn:Ec; [| discriminate].
    destruct (walk (h ++ drop (defs a) F) a) as [[Fa ka] |] eqn:Ea; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs a) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF0 Ec) as (O & Th & _).
    assert (Sa : shape (h ++ drop (defs a) F) a Fa ka) by (destruct a; try exact Ea; discriminate).
    destruct (IHa _ _ _ Sa I (holds_app _ _ _ (Th eq_refl) HF0)) as (K1 & O1 & _).
    destruct (O1 ltac:(discriminate)) as [Q1 I1]. split; [eapply KRLoopX; [discriminate | exact K1] |].
    split; [intros _; split; [apply said_app; assumption | exact I1] |]. intros _.
    rewrite (breaks_run _ _ _ _ _ Ha eq_refl). eapply holds_drop; [exact HF | exact (run_defs _ _ _ _ _ Ha)].
  - intros c a s o s1 e1 e2 Hc Ha IHa Ho F F' k E I HF. cbn [shape walk] in E.
    destruct (cfacts (drop (defs a) F) c) as [[h f] |] eqn:Ec; [| discriminate].
    destruct (walk (h ++ drop (defs a) F) a) as [[Fa ka] |] eqn:Ea; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs a) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (proj2 (ev_sound s I) _ _ _ Hc _ _ _ HF0 Ec) as (O & Th & _).
    assert (Sa : shape (h ++ drop (defs a) F) a Fa ka) by (destruct a; try exact Ea; discriminate).
    destruct (IHa _ _ _ Sa I (holds_app _ _ _ (Th eq_refl) HF0)) as (K1 & O1 & _).
    split; [eapply KRLoopX; [discriminate | exact K1] |].
    split; [intros N; destruct (O1 N); split; [apply said_app; assumption | assumption] |]. intros ->. destruct Ho as [Ho | [Ho | Ho]]; discriminate.
  - (* a for over a range() *)
    intros v a b step body x y s o s1 e1 e2 e3 Ha Hb Ns Hr IH F F' k E I HF. cbn [shape walk] in E.
    destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate].
    destruct (walk (drop (v :: defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ Ha _ _ HF Ea) as (O1 & _ & W1). destruct (proj1 (ev_sound s I) _ _ _ Hb _ _ HF Eb) as (O2 & _ & W2).
    assert (HF0 : holds s (drop (v :: defs body) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    destruct (IH (drop (v :: defs body) F) (drop (v :: defs body) F) (KLoop (range_steps ra rb step) (KSeq (KDef v (range_var ra rb step)) kb))) as (K & O3 & P); auto.
    { exists (range_steps ra rb step), (range_var ra rb step), Fb, kb. do 4 (split; [try reflexivity; auto using drop_drop |]).
      intros i Hi L. apply (range_inside ra rb x y step i); auto. }
    split; [exact K |]. split; [| exact P]. intros N. destruct (O3 N). split; [apply app3; assumption | assumption].
  - intros v a b step body s z e1 Ha F F' k E I HF. cbn [shape walk] in E.
    destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate].
    destruct (walk (drop (v :: defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ Ha _ _ HF Ea) as (O1 & _). apply stays; auto; kr.
  - intros v a b step body x z s e1 e2 Ha Hb F F' k E I HF. cbn [shape walk] in E.
    destruct (rng F a) as [ra |] eqn:Ea; [| discriminate]. destruct (rng F b) as [rb |] eqn:Eb; [| discriminate].
    destruct (walk (drop (v :: defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    destruct (proj1 (ev_sound s I) _ _ _ Ha _ _ HF Ea) as (O1 & _). destruct (proj1 (ev_sound s I) _ _ _ Hb _ _ HF Eb) as (O2 & _).
    apply stays; auto; try kr; apply said_app; assumption.
  - (* what is left of one *)
    intros v x y step body s L F F' k (n & r & Fb & kb & Ew & Ed & -> & -> & Q) I HF. apply stays; auto; kr.
  - intros v x y step body s L Nw F F' k (n & r & Fb & kb & Ew & Ed & -> & -> & Q) I HF.
    destruct (Q 0 ltac:(lia) ltac:(rewrite Z.mul_0_l, Z.add_0_r; exact L)) as [W C]. rewrite Z.mul_0_l, Z.add_0_r in W.
    split; [| split; [contradiction | discriminate]].
    eapply KRLoopX with (o1 := Bad); [exact C |]. apply KRSeqX; [constructor; exact W | discriminate].
  - intros v x y step body s o1 s1 o s2 e1 e2 L W Hb IHb Ho Hr IHr F F' k (n & r & Fb & kb & Ew & Ed & -> & -> & Q) I HF.
    destruct (Q 0 ltac:(lia) ltac:(rewrite Z.mul_0_l, Z.add_0_r; exact L)) as [Wr C]. rewrite Z.mul_0_l, Z.add_0_r in Wr.
    assert (HF0 : holds (upd s v x) F).
    { rewrite <- Ed. eapply holds_drop; [exact HF |]. intros w Hw. apply upd_other. simpl in Hw. intros ->. tauto. }
    assert (Sb : shape F body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb (in_range_upd _ _ _ I W) HF0) as (K1 & O1 & _). destruct (O1 ltac:(destruct Ho; subst; discriminate)) as [Q1 I1].
    assert (HF1 : holds s1 F).
    { rewrite <- Ed. eapply holds_drop; [exact HF |]. intros w Hw. simpl in Hw.
      rewrite (run_defs _ _ _ _ _ Hb w) by tauto. apply upd_other. intros ->. tauto. }
    destruct (IHr F F (KLoop (option_map Z.pred n) (KSeq (KDef v r) kb))) as (K2 & O2 & P2); auto.
    { exists (option_map Z.pred n), r, Fb, kb. do 4 (split; [auto |]). intros i Hi Li.
      replace (x + step + i * step) with (x + (i + 1) * step) in * by ring. destruct (Q (i + 1) ltac:(lia) Li) as [W' C']. split; [exact W' |].
      intros m Em. destruct n as [m' |]; [| discriminate]. injection Em as <-. specialize (C' m' eq_refl). lia. }
    split; [| split; [| exact P2]].
    + eapply KRLoop; [exact C | eapply KRSeq; [constructor; exact Wr | exact K1] | exact K2].
    + intros N. destruct (O2 N). split; [apply said_app; assumption | assumption].
  - intros v x y step body s s1 e1 L W Hb IHb F F' k (n & r & Fb & kb & Ew & Ed & -> & -> & Q) I HF.
    destruct (Q 0 ltac:(lia) ltac:(rewrite Z.mul_0_l, Z.add_0_r; exact L)) as [Wr C]. rewrite Z.mul_0_l, Z.add_0_r in Wr.
    assert (HF0 : holds (upd s v x) F).
    { rewrite <- Ed. eapply holds_drop; [exact HF |]. intros w Hw. apply upd_other. simpl in Hw. intros ->. tauto. }
    assert (Sb : shape F body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb (in_range_upd _ _ _ I W) HF0) as (K1 & O1 & _). destruct (O1 ltac:(discriminate)) as [Q1 I1].
    split; [eapply KRLoopX; [exact C | eapply KRSeq; [constructor; exact Wr | exact K1]] |]. split; [auto |]. intros _.
    rewrite <- Ed. eapply holds_drop; [exact HF |]. intros w Hw. simpl in Hw.
    rewrite (run_defs _ _ _ _ _ Hb w) by tauto. apply upd_other. intros ->. tauto.
  - intros v x y step body s o s1 e1 L W Hb IHb Ho F F' k (n & r & Fb & kb & Ew & Ed & -> & -> & Q) I HF.
    destruct (Q 0 ltac:(lia) ltac:(rewrite Z.mul_0_l, Z.add_0_r; exact L)) as [Wr C]. rewrite Z.mul_0_l, Z.add_0_r in Wr.
    assert (HF0 : holds (upd s v x) F).
    { rewrite <- Ed. eapply holds_drop; [exact HF |]. intros w Hw. apply upd_other. simpl in Hw. intros ->. tauto. }
    assert (Sb : shape F body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb (in_range_upd _ _ _ I W) HF0) as (K1 & O1 & _).
    split; [eapply KRLoopX; [exact C | eapply KRSeq; [constructor; exact Wr | exact K1]] |]. split; [exact O1 |].
    intros ->. destruct Ho as [Ho | [Ho | Ho]]; discriminate.
  - (* any other for *)
    intros n body s F F' k E I HF. cbn [shape walk] in E. destruct (walk (drop (defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate].
    injection E as <- <-. apply stays; auto; try kr. intros _. eapply holds_drop; [exact HF | reflexivity].
  - intros n body s F F' k E I HF. cbn [shape walk] in E. destruct (walk (drop (defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate].
    injection E as <- <-. apply stays; auto; kr.
  - intros n body s o1 s1 o s2 e1 e2 C Hb IHb Ho Hr IHr F F' k E I HF. cbn [shape walk] in E.
    destruct (walk (drop (defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs body) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    assert (Sb : shape (drop (defs body) F) body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb I HF0) as (K1 & O1 & _). destruct (O1 ltac:(destruct Ho; subst; discriminate)) as [Q1 I1].
    assert (HF1 : holds s1 (drop (defs body) F)) by (eapply holds_drop; [exact HF | exact (run_defs _ _ _ _ _ Hb)]).
    destruct (IHr (drop (defs body) F) (drop (defs body) F) (KLoop (option_map Z.pred n) kb)) as (K2 & O2 & P2); auto.
    { cbn [shape walk]. rewrite drop_drop, Ew. reflexivity. }
    split; [eapply KRLoop; eassumption |]. split; [| exact P2]. intros N. destruct (O2 N). split; [apply said_app; assumption | assumption].
  - intros n body s s1 e1 C Hb IHb F F' k E I HF. cbn [shape walk] in E.
    destruct (walk (drop (defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs body) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    assert (Sb : shape (drop (defs body) F) body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb I HF0) as (K1 & O1 & _). destruct (O1 ltac:(discriminate)) as [Q1 I1].
    split; [eapply KRLoopX; eassumption |]. split; [auto |]. intros _. eapply holds_drop; [exact HF | exact (run_defs _ _ _ _ _ Hb)].
  - intros n body s o s1 e1 C Hb IHb Ho F F' k E I HF. cbn [shape walk] in E.
    destruct (walk (drop (defs body) F) body) as [[Fb kb] |] eqn:Ew; [| discriminate]. injection E as <- <-.
    assert (HF0 : holds s (drop (defs body) F)) by (eapply holds_drop; [exact HF | reflexivity]).
    assert (Sb : shape (drop (defs body) F) body Fb kb) by (destruct body; try exact Ew; discriminate).
    destruct (IHb _ _ _ Sb I HF0) as (K1 & O1 & _).
    split; [eapply KRLoopX; eassumption |]. split; [exact O1 |]. intros ->. destruct Ho as [Ho | [Ho | Ho]]; discriminate.
  - (* a try *)
    intros b h o f s s1 e1 Hb IHb F F' k E I HF. cbn [shape walk] in E.
    set (F0 := drop (defs b ++ defs h ++ defs o ++ defs f) F) in *.
    destruct (walk F b) as [[Fb kb] |] eqn:Eb; [| discriminate]. destruct (walk F0 h) as [[Fh kh] |] eqn:Eh; [| discriminate].
    destruct (walk F0 o) as [[Fo ko] |] eqn:Eo; [| discriminate]. destruct (walk F0 f) as [[Ff kf] |] eqn:Ef; [| discriminate]. injection E as <- <-.
    assert (Sb : shape F b Fb kb) by (destruct b; try exact Eb; discriminate).
    destruct (IHb _ _ _ Sb I HF) as (K1 & _). split; [eapply KRTry1; [exact K1 | discriminate] | split; [contradiction | discriminate]].
  - intros b h o f s o1 s1 o2 s2 o3 s3 e1 e2 e3 Hb IHb N1 Hm IHm N2 Hf IHf F F' k E I HF. cbn [shape walk] in E.
    set (F0 := drop (defs b ++ defs h ++ defs o ++ defs f) F) in *.
    destruct (walk F b) as [[Fb kb] |] eqn:Eb; [| discriminate]. destruct (walk F0 h) as [[Fh kh] |] eqn:Eh; [| discriminate].
    destruct (walk F0 o) as [[Fo ko] |] eqn:Eo; [| discriminate]. destruct (walk F0 f) as [[Ff kf] |] eqn:Ef; [| discriminate]. injection E as <- <-.
    assert (Sb : shape F b Fb kb) by (destruct b; try exact Eb; discriminate).
    assert (Sf : shape F0 f Ff kf) by (destruct f; try exact Ef; discriminate).
    destruct (IHb _ _ _ Sb I HF) as (K1 & O1 & _). destruct (O1 N1) as [Q1 I1].
    assert (D1 : forall w, ~ In w (defs b ++ defs h ++ defs o ++ defs f) -> s1 w = s w).
    { intros w Hw. rewrite !in_app_iff in Hw. apply (run_defs _ _ _ _ _ Hb). tauto. }
    assert (H1 : holds s1 F0) by (eapply holds_drop; [exact HF | exact D1]).
    destruct (IHm _ _ _ _ _ Eh Eo I1 H1) as (K2 & O2). destruct (O2 N2) as [Q2 I2].
    assert (D2 : forall w, ~ In w (defs b ++ defs h ++ defs o ++ defs f) -> s2 w = s w).
    { intros w Hw. rewrite <- (D1 w Hw). rewrite !in_app_iff in Hw. destruct Hm; try (eapply run_defs; [eassumption | tauto]); reflexivity. }
    assert (H2 : holds s2 F0) by (eapply holds_drop; [exact HF | exact D2]).
    destruct (IHf _ _ _ Sf I2 H2) as (K3 & O3 & _).
    split; [eapply KRTry3; eassumption |]. split.
    + intros N. destruct (O3 ltac:(intros ->; apply N; reflexivity)) as [Q3 I3]. split; [apply app3; assumption | exact I3].
    + intros _. eapply holds_drop; [exact HF |]. intros w Hw. rewrite <- (D2 w Hw). rewrite !in_app_iff in Hw. apply (run_defs _ _ _ _ _ Hf). tauto.
  - intros b h o f s o1 s1 s2 e1 e2 Hb IHb N1 Hm IHm F F' k E I HF. cbn [shape walk] in E.
    set (F0 := drop (defs b ++ defs h ++ defs o ++ defs f) F) in *.
    destruct (walk F b) as [[Fb kb] |] eqn:Eb; [| discriminate]. destruct (walk F0 h) as [[Fh kh] |] eqn:Eh; [| discriminate].
    destruct (walk F0 o) as [[Fo ko] |] eqn:Eo; [| discriminate]. destruct (walk F0 f) as [[Ff kf] |] eqn:Ef; [| discriminate]. injection E as <- <-.
    assert (Sb : shape F b Fb kb) by (destruct b; try exact Eb; discriminate).
    destruct (IHb _ _ _ Sb I HF) as (K1 & O1 & _). destruct (O1 N1) as [Q1 I1].
    assert (H1 : holds s1 F0).
    { eapply holds_drop; [exact HF |]. intros w Hw. rewrite !in_app_iff in Hw. apply (run_defs _ _ _ _ _ Hb). tauto. }
    destruct (IHm _ _ _ _ _ Eh Eo I1 H1) as (K2 & _). split; [eapply KRTry2; [exact K1 | exact K2 | discriminate] | split; [contradiction | discriminate]].
  - intros x s F F' k E I HF. injection E as <- <-. apply stays; auto; kr.
  - intros h o s o2 s2 es Hr IH F Fh kh Fo ko Eh Eo I HF. assert (So : shape F o Fo ko) by (destruct o; try exact Eo; discriminate).
    destruct (IH _ _ _ So I HF) as (K & O & _). split; [apply KRAltR, KRAltR, K | exact O].
  - intros h o s o2 s2 es Hr IH F Fh kh Fo ko Eh Eo I HF. assert (Sh : shape F h Fh kh) by (destruct h; try exact Eh; discriminate).
    destruct (IH _ _ _ Sh I HF) as (K & O & _). split; [apply KRAltR, KRAltL, K | exact O].
  - intros h o x s F Fh kh Fo ko Eh Eo I HF. split; [apply KRAltL; constructor; discriminate |]. intros _. split; [constructor | exact I].
Qed.

End Walk.

(** ** The check *)

(** What the definitions that do not count give at most at one end. *)
Fixpoint tops (v : nat) (up : bool) (k : sk) : option Z :=
  match k with
  | KSkip => None
  | KDef w r => if Nat.eqb w v then match end_ up r with Fin t => Some t | _ => None end else None
  | KAug w o e r =>
    if Nat.eqb w v then
      match o with
      | OAdd | OSub => None
      | _ =>
        if match o with ODiv => least e 1 | OShr => least e 0 | _ => false end then Some 0
        else match end_ up r with Fin t => Some t | _ => None end
      end
    else None
  | KSeq a b | KAlt a b => omax (tops v up a) (tops v up b)
  | KLoop _ a => tops v up a
  | KTry b h o f => omax (omax (tops v up b) (tops v up h)) (omax (tops v up o) (tops v up f))
  end.

(** No definition passes the end of the range: each one alone, or the counted ones together. *)
Definition kept_in (v : nat) (up count : bool) (H B : Z) (k : sk) : bool :=
  match sum_of v up count H k with Some a => H + zmax (peak a) (top a) <=? B | None => false end.

Definition side_ok (R : nat -> range) (v : nat) (up : bool) (k : sk) : bool :=
  match end_ up (R v) with
  | PosInf => true
  | NegInf => false
  | Fin B => kept_in v up false B B k || kept_in v up true (match tops v up k with Some H => H | None => B end) B k
  end.

Definition fitsb (r : range) : bool :=
  match lo r with Fin l => negb (outside l) | _ => true end && match hi r with Fin h => negb (outside h) | _ => true end.

(** [rs]: the ranges of the locals, by their number; one that is not there has none. *)
Definition range_of (rs : list range) (v : nat) : range := nth v rs none.

Definition ranges_ok (size : intsize) (rs : list range) (st : stm) : bool :=
  match walk size (range_of rs) [] st with
  | Some (_, k) =>
    forallb (fun v => fitsb (range_of rs v) && side_ok (range_of rs) v true k && side_ok (range_of rs) v false k) (seq 0 (length rs))
  | None => false
  end.

Lemma fitsb_ok r : fitsb r = true -> fits r.
Proof.
  unfold fitsb. intros H. apply andb_true_iff in H as [H1 H2]. split.
  - intros l E. rewrite E in H1. apply negb_true_iff, H1.
  - intros h E. rewrite E in H2. apply negb_true_iff, H2.
Qed.

Lemma kept_in_ok v up count H B k s o s' : kept_in v up count H B k = true -> krun k s o s' -> s v = None ->
  forall z, s' v = Some z -> sg up z <= B.
Proof.
  unfold kept_in. intros E K N z Ez. destruct (sum_of v up count H k) as [a |] eqn:Ea; [| discriminate]. apply Z.leb_le in E.
  destruct (drift v up count H k s o s' K a Ea 0 ltac:(lia) ltac:(intros y Ey; congruence)) as [_ P].
  destruct (P z Ez) as [(g & [= <-] & L) | (c & Ec & L)].
  - pose proof (zmax_ge (peak a) (top a)). lia.
  - pose proof (zmax_in (peak a) (top a) c Ec). lia.
Qed.

Lemma side_ok_ok R v up k s o s' : side_ok R v up k = true -> krun k s o s' -> s v = None ->
  forall z, s' v = Some z -> below (end_ up (R v)) (sg up z).
Proof.
  unfold side_ok. intros E K N z Ez. destruct (end_ up (R v)) as [| B |]; [discriminate | | exact I].
  simpl. apply orb_true_iff in E as [E | E]; eapply kept_in_ok; eassumption.
Qed.

(** A run that stops [Bad] shows the local that left its range. *)
Lemma run_bad size R st s o s' es : run size R st s o s' es -> o = Bad -> exists v z, s' v = Some z /\ ~ within (R v) z.
Proof.
  revert st s o s' es.
  assert (U : forall s v z, upd s v z v = Some z) by (intros; unfold upd; rewrite Nat.eqb_refl; reflexivity).
  apply (run_mut size R (fun st s o s' es _ => o = Bad -> exists v z, s' v = Some z /\ ~ within (R v) z)
    (fun h o' o1 s0 o2 s1 es _ => o1 <> Bad -> o2 = Bad -> exists v z, s1 v = Some z /\ ~ within (R v) z));
    intros; try discriminate; try contradiction; auto;
    try (match goal with g : given _ _ _ _ |- _ => destruct g as [[_ ->] | [N _]]; [discriminate | eauto] end); eauto.
  - (* one that wraps: its value is past the word, and the local's range is not *)
    match goal with F : followed _ _ ?v _ _ _ = false, P : pyop _ _ _ = Some ?z |- _ =>
      exists v, z; split; [apply U |]; unfold followed in F; rewrite P in F; intros W;
      destruct (any_size size); [discriminate |]; cbn [orb] in F; apply orb_false_iff in F as [Ni N]; apply negb_false_iff in Ni;
      apply (inside_within _ _ _ Ni), word_in in W; congruence end.
  - destruct o3; [contradiction | discriminate | apply H1; reflexivity].
Qed.

(** Where the function starts, the locals the check follows are not set; a parameter has no range. *)
Definition starts (rs : list range) (s : store) : Prop :=
  forall v z, s v = Some z -> lo (range_of rs v) = NegInf /\ hi (range_of rs v) = PosInf.

Theorem ranges_sound size rs st s o s' es : ranges_ok size rs st = true -> starts rs s -> run size (range_of rs) st s o s' es ->
  o <> Bad /\ Forall (fun p => within (fst p) (snd p)) es /\ forall v z, s' v = Some z -> within (range_of rs v) z.
Proof.
  unfold ranges_ok. intros E St Hr. destruct (walk size (range_of rs) [] st) as [[F k] |] eqn:Ew; [| discriminate].
  rewrite forallb_forall in E.
  assert (Out : forall v, (length rs <= v)%nat -> range_of rs v = none) by (intros v Hv; apply nth_overflow, Hv).
  assert (Fit : forall v, fits (range_of rs v)).
  { intros v. destruct (Nat.lt_ge_cases v (length rs)) as [L | L]; [| rewrite (Out v L); apply none_fits].
    specialize (E v ltac:(apply in_seq; lia)). apply andb_true_iff in E as [E _]. apply andb_true_iff in E as [E _]. apply fitsb_ok, E. }
  assert (I0 : in_range (range_of rs) s).
  { intros v z Ez. destruct (St v z Ez) as [L U]. unfold within. rewrite L, U. split; exact I. }
  assert (Sh : shape size (range_of rs) [] st F k) by (destruct st; try exact Ew; discriminate).
  destruct (walk_sound size (range_of rs) Fit st s o s' es Hr [] F k Sh I0 (holds_nil s)) as (K & O & _).
  assert (All : forall v z, s' v = Some z -> within (range_of rs v) z).
  { intros v z Ez. destruct (Nat.lt_ge_cases v (length rs)) as [L | L]; [| rewrite (Out v L); split; exact I].
    destruct (s v) as [z0 |] eqn:Es; [destruct (St v z0 Es) as [Lo Hi]; unfold within; rewrite Lo, Hi; split; exact I |].
    specialize (E v ltac:(apply in_seq; lia)). apply andb_true_iff in E as [E Lo]. apply andb_true_iff in E as [_ Up].
    pose proof (side_ok_ok _ _ _ _ _ _ _ Up K Es z Ez) as Bu. pose proof (side_ok_ok _ _ _ _ _ _ _ Lo K Es z Ez) as Bl.
    unfold end_, sg in Bu, Bl. split; [| exact Bu]. destruct (lo (range_of rs v)); simpl in *; try tauto. lia. }
  assert (NB : o <> Bad) by (intros ->; destruct (run_bad _ _ _ _ _ _ _ Hr eq_refl) as (v & z & Ez & N); exact (N (All v z Ez))).
  split; [exact NB |]. split; [exact (proj1 (O NB)) | exact All].
Qed.

(** ** Examples *)
Definition rg (l h : Z) : range := mkrange (Fin l) (Fin h).
Definition lit (z : Z) : exp := EVal (rg z z).

(** [total = 0; for i in range(100): total += i]: [i] is local 0, [total] 1. *)
Definition summing : stm := SSeq (SAssign 1 (lit 0)) (SFor 0 (lit 0) (lit 100) 1 (SAug 1 OAdd (EVar 0) none none (rg 0 9900))).

Example counted : ranges_ok AnySize [rg 0 99; rg 0 9900] summing = true.
Proof. reflexivity. Qed.
Example one_less : ranges_ok AnySize [rg 0 99; rg 0 9899] summing = false.
Proof. reflexivity. Qed.

(** With ints of 64 bits a sum that may pass them is no range: four times 2^62, and four times 2^60. *)
Definition four_times (k : Z) : stm := SSeq (SAssign 1 (lit 0)) (SFor 0 (lit 0) (lit 4) 1 (SAug 1 OAdd (lit (2 ^ k)) none none none)).
Example may_wrap : ranges_ok (Bits 64) [rg 0 3; rg 0 (2 ^ 64)] (four_times 62) = false /\ ranges_ok AnySize [rg 0 3; rg 0 (2 ^ 64)] (four_times 62) = true.
Proof. split; reflexivity. Qed.
Example of_32 : ranges_ok (Bits 32) [rg 0 3; rg 0 (2 ^ 31 - 1)] (four_times 29) = false /\ ranges_ok (Bits 32) [rg 0 3; rg 0 (2 ^ 30)] (four_times 28) = true.
Proof. split; reflexivity. Qed.
Example no_wrap : ranges_ok (Bits 64) [rg 0 3; rg 0 (2 ^ 62)] (four_times 60) = true.
Proof. reflexivity. Qed.

(** A [while] has no count. *)
Example no_count : ranges_ok AnySize [none; rg 0 1000] (SSeq (SAssign 1 (lit 0)) (SWhile CAny (SAug 1 OAdd (lit 1) none none none))) = false.
Proof. reflexivity. Qed.

(** [while k < 10: k += 1]: the fact bounds it. *)
Example by_fact : ranges_ok AnySize [rg 0 10] (SSeq (SAssign 0 (lit 0)) (SWhile (CCmp CLt (EVar 0) (lit 10)) (SAug 0 OAdd (lit 1) none none (rg 1 10)))) = true.
Proof. reflexivity. Qed.
(** What something else proved is taken where the rules know less, and no further. *)
Example by_another : ranges_ok AnySize [none] (SUse (CUse (ESay (rg 0 10) (EMeet (rg 0 10) (EVar 0))))) = true.
Proof. reflexivity. Qed.
Example no_further : ranges_ok AnySize [none] (SUse (CUse (ESay (rg 1 10) (EMeet (rg 0 10) (EVar 0))))) = false.
Proof. reflexivity. Qed.

(** [for i in range(1000): (for s in range(min(k, 5)): pass); for j in range(10): s += 1]: the inner
    [for] may run no step, so it stops no count (the design's first program). [s] is 0, [k] 1. *)
Definition no_reset : stm :=
  SSeq (SAssign 0 (lit 0))
    (SFor 2 (lit 0) (lit 1000) 1
      (SSeq (SFor 0 (lit 0) (EOp OMin (EVar 1) (lit 5)) 1 SSkip) (SFor 3 (lit 0) (lit 10) 1 (SAug 0 OAdd (lit 1) none none none)))).
Example wide : ranges_ok AnySize [rg 0 10004; none; rg 0 999; rg 0 9] no_reset = true.
Proof. reflexivity. Qed.
Example narrow : ranges_ok AnySize [rg 0 14; none; rg 0 999; rg 0 9] no_reset = false.
Proof. reflexivity. Qed.
