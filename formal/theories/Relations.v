(* SPDX-License-Identifier: MIT *)
(** * Relations between ints and lengths: a function

    The compiler leaves out the check of an index, a divisor, a shift's count or a [pop()] where inequalities
    between the function's values prove it (docs/design/relations.md, [compiler/ocaml/src/semantic/relations.ml]). This
    file checks such claims of a function by a walk of its own.

    The function is a statement [stm] over int locals and locals that name an object with a length (a list), whatever
    else it does forgotten. Two locals may name one object. What the walk knows at a place ([st]) is, of each local, a term
    ([Linear.v]) that is its value, or the length of its object; which locals name different objects; and facts, terms that are
    not negative. An atom of these terms is a value the run had at some moment. So an assignment binds the local to another
    term, and no fact ends.

    The walk is given an [oracle], a function of which nothing is assumed: it proposes the proof of a goal, and what holds
    where paths meet and at a loop's head. The walk checks each proof ([proof_ok]) and that what is proposed follows on
    every edge ([enter]); a loop's body is walked from what holds at its head, and must give it back. A bad proposal
    is a claim not proven, never a wrong one.

    A call ([TCall]) runs a function of the program on the same objects, its own names apart. A table says which functions leave
    every length as it was; it is checked to be closed: such a function changes none, and calls only such ones ([closed]).

    Theorem [walk_sound]: in any run of the function, each claim the walk does not name as failed is true whenever the run
    comes to it.

    The runs are those that end. One that does not is covered as far as it goes: any statement may raise, so what it met
    until some moment, a run that ends met too.

    Theorem [program_sound]: the same of a whole program's functions, with their calls.

    Not here: fields, elements, a function that changes the length of its own new objects alone (its caller forgets every length); threads. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Bounds Ranges Linear.
Import ListNotations.
Open Scope Z_scope.

(** ** The function *)

Inductive rexp : Type :=
| XConst (z : Z)
| XVar (i : nat)  (** an int local *)
| XLen (r : nat)  (** the length of the object a local names *)
| XAny (lo hi : option Z)  (** some value between two bounds *)
| XOp (o : iop) (a b : rexp)
| XUn (u : uop) (a : rexp)
| XFit (lo hi : Z) (a : rexp).  (** [a] where it is between the two, else some value that is (one that wraps) *)

Inductive source : Type :=
| FromLocal (q : nat)  (** the object another local names *)
| FromNew (n : rexp)  (** a new one, of this length *)
| FromAny.  (** any *)

Inductive claim : Type :=
| ClLe (a b : rexp)  (** [a <= b] *)
| ClNonzero (a : rexp).

Inductive rstm : Type :=
| TSkip
| TInt (i : nat) (e : rexp)
| TRef (r : nat) (e : source)
| TLen (r : nat) (a b : rexp)  (** the object's length changes by [a] at least and [b] at most *)
| THavoc  (** every object's length may change, and objects be made *)
| TCall (f : nat)  (** a function of the program *)
| TClaim (n : nat) (c : claim)
| TSeq (a b : rstm)
| TIf (c : rcnd) (a b : rstm)
| TLoop (c : rcnd) (a : rstm)
| TTry (b h o f : rstm)  (** its body, the handlers, the [else], the [finally] *)
| TExit (x : exit)
with rcnd : Type :=
| DCmp (o : cmp) (a b : rexp)
| DAny  (** any other test *)
| DNot (c : rcnd)
| DAnd (c d : rcnd)
| DOr (c d : rcnd)
| DDo (s : rstm) (c : rcnd).  (** [s], which ends normally or raises, then [c] *)

(** ** What it does *)

(** The ints; the objects named; each object's length; the number of the next object. *)
Record rstore : Type := mkrstore { ints : nat -> option Z; refs : nat -> option nat; lens : nat -> Z; made : nat }.

(** No object has more items (docs/design/relations.md, section 2). *)
Definition maxlen : Z := 2 ^ 48.

Definition set_ {A} (f : nat -> A) (i : nat) (x : A) : nat -> A := fun j => if Nat.eqb j i then x else f j.
Definition set_int (s : rstore) (i : nat) (z : Z) : rstore := mkrstore (set_ (ints s) i (Some z)) (refs s) (lens s) (made s).
Definition set_ref (s : rstore) (r l : nat) : rstore := mkrstore (ints s) (set_ (refs s) r (Some l)) (lens s) (made s).
Definition set_len (s : rstore) (l : nat) (n : Z) : rstore := mkrstore (ints s) (refs s) (set_ (lens s) l n) (made s).
Definition new_ref (s : rstore) (r : nat) (n : Z) : rstore :=
  mkrstore (ints s) (set_ (refs s) r (Some (made s))) (set_ (lens s) (made s) n) (S (made s)).

Record store_ok (s : rstore) : Prop := mkstore_ok {
  refs_made : forall r l, refs s r = Some l -> (l < made s)%nat;
  lens_ok : forall l, (l < made s)%nat -> 0 <= lens s l <= maxlen }.

Definition above (lo : option Z) (z : Z) : Prop := match lo with Some l => l <= z | None => True end.
Definition under (hi : option Z) (z : Z) : Prop := match hi with Some h => z <= h | None => True end.

(** The value of an expression where it does not raise. *)
Inductive xev (s : rstore) : rexp -> Z -> Prop :=
| XeConst z : xev s (XConst z) z
| XeVar i z : ints s i = Some z -> xev s (XVar i) z
| XeLen r l : refs s r = Some l -> xev s (XLen r) (lens s l)
| XeAny lo hi z : above lo z -> under hi z -> xev s (XAny lo hi) z
| XeOp o a b x y z : xev s a x -> xev s b y -> pyop o x y = Some z -> xev s (XOp o a b) z
| XeUn u a x z : xev s a x -> pyun u x = Some z -> xev s (XUn u a) z
| XeFit lo hi a x z : xev s a x -> (lo <= x <= hi -> z = x) -> lo <= z <= hi -> xev s (XFit lo hi a) z.

Inductive claimed (s : rstore) : claim -> bool -> Prop :=
| ClmLe a b x y : xev s a x -> xev s b y -> claimed s (ClLe a b) (x <=? y)
| ClmNonzero a x : xev s a x -> claimed s (ClNonzero a) (negb (x =? 0)).

Inductive rout : Type := Ends | Leaves (x : exit).

(** What the claims met were. *)
Definition trace : Type := list (nat * bool).

(** Any of these may raise, having done nothing. *)
Definition atomic (st : rstm) : bool :=
  match st with TInt _ _ | TRef _ _ | TLen _ _ _ | THavoc | TClaim _ _ | TCall _ => true | _ => false end.

(** What a function starts with: its own names say nothing yet, the objects are those there are. Its parameters are
    statements at its start, each any value there is. *)
Definition entered (s : rstore) : rstore := mkrstore (fun _ => None) (fun _ => None) (lens s) (made s).
(** What its caller goes on with. *)
Definition returned (s s' : rstore) : rstore := mkrstore (ints s) (refs s) (lens s') (made s').
Inductive comes_back : rout -> rout -> Prop :=
| BackEnds : comes_back Ends Ends
| BackReturn : comes_back (Leaves XReturn) Ends
| BackRaise : comes_back (Leaves XRaise) (Leaves XRaise).

(** The runs of the program's functions, by number (made of [rrun] itself below, under "The program"). *)
Section Calls.
Variable calls : nat -> rstore -> rout -> rstore -> trace -> Prop.

Inductive rrun : rstm -> rstore -> rout -> rstore -> trace -> Prop :=
| NSkip s : rrun TSkip s Ends s []
| NRaise st s : atomic st = true -> rrun st s (Leaves XRaise) s []
| NInt i e z s : xev s e z -> rrun (TInt i e) s Ends (set_int s i z) []
| NLocal r q l s : refs s q = Some l -> rrun (TRef r (FromLocal q)) s Ends (set_ref s r l) []
| NNew r e n s : xev s e n -> 0 <= n <= maxlen -> rrun (TRef r (FromNew e)) s Ends (new_ref s r n) []
| NOld r l s : (l < made s)%nat -> rrun (TRef r FromAny) s Ends (set_ref s r l) []
| NFresh r n s : 0 <= n <= maxlen -> rrun (TRef r FromAny) s Ends (new_ref s r n) []
| NLen r a b l x y n s : refs s r = Some l -> xev s a x -> xev s b y -> lens s l + x <= n <= lens s l + y -> 0 <= n <= maxlen ->
    rrun (TLen r a b) s Ends (set_len s l n) []
| NHavoc s h m o : (made s <= m)%nat -> (forall l, (l < m)%nat -> 0 <= h l <= maxlen) -> o = Ends \/ o = Leaves XRaise ->
    rrun THavoc s o (mkrstore (ints s) (refs s) h m) []
| NCall f s o s1 o1 t : calls f (entered s) o s1 t -> comes_back o o1 -> rrun (TCall f) s o1 (returned s s1) t
| NClaim n c b s : claimed s c b -> rrun (TClaim n c) s Ends s [(n, b)]
| NSeq a b s s1 o s2 t1 t2 : rrun a s Ends s1 t1 -> rrun b s1 o s2 t2 -> rrun (TSeq a b) s o s2 (t1 ++ t2)
| NSeqX a b s x s1 t1 : rrun a s (Leaves x) s1 t1 -> rrun (TSeq a b) s (Leaves x) s1 t1
| NIf c (t : bool) a b s s1 o s2 t1 t2 : rcrun c s (Some t) s1 t1 -> rrun (if t then a else b) s1 o s2 t2 -> rrun (TIf c a b) s o s2 (t1 ++ t2)
| NIfR c a b s s1 t1 : rcrun c s None s1 t1 -> rrun (TIf c a b) s (Leaves XRaise) s1 t1
| NLoopEnd c a s s1 t1 : rcrun c s (Some false) s1 t1 -> rrun (TLoop c a) s Ends s1 t1
| NLoopR c a s s1 t1 : rcrun c s None s1 t1 -> rrun (TLoop c a) s (Leaves XRaise) s1 t1
| NLoop c a s s1 o1 s2 o s3 t1 t2 t3 : rcrun c s (Some true) s1 t1 -> rrun a s1 o1 s2 t2 -> o1 = Ends \/ o1 = Leaves XContinue ->
    rrun (TLoop c a) s2 o s3 t3 -> rrun (TLoop c a) s o s3 (t1 ++ t2 ++ t3)
| NLoopBreak c a s s1 s2 t1 t2 : rcrun c s (Some true) s1 t1 -> rrun a s1 (Leaves XBreak) s2 t2 -> rrun (TLoop c a) s Ends s2 (t1 ++ t2)
| NLoopX c a s s1 x s2 t1 t2 : rcrun c s (Some true) s1 t1 -> rrun a s1 (Leaves x) s2 t2 -> x = XRaise \/ x = XReturn ->
    rrun (TLoop c a) s (Leaves x) s2 (t1 ++ t2)
| NTry b h o f s o1 s1 o2 s2 o3 s3 t1 t2 t3 : rrun b s o1 s1 t1 -> between h o o1 s1 o2 s2 t2 -> rrun f s2 o3 s3 t3 ->
    rrun (TTry b h o f) s (match o3 with Ends => o2 | _ => o3 end) s3 (t1 ++ t2 ++ t3)
| NExit x s : rrun (TExit x) s (Leaves x) s []
(** [None]: it raises *)
with rcrun : rcnd -> rstore -> option bool -> rstore -> trace -> Prop :=
| CCmp_ o a b x y s : xev s a x -> xev s b y -> rcrun (DCmp o a b) s (Some (compare o x y)) s []
| CCmpR o a b s : rcrun (DCmp o a b) s None s []
| CAny_ t s : rcrun DAny s t s []
| CNot_ c t s s1 t1 : rcrun c s t s1 t1 -> rcrun (DNot c) s (option_map negb t) s1 t1
| CAnd_ c d t s s1 s2 t1 t2 : rcrun c s (Some true) s1 t1 -> rcrun d s1 t s2 t2 -> rcrun (DAnd c d) s t s2 (t1 ++ t2)
| CAndF c d t s s1 t1 : rcrun c s t s1 t1 -> t <> Some true -> rcrun (DAnd c d) s t s1 t1
| COr_ c d t s s1 s2 t1 t2 : rcrun c s (Some false) s1 t1 -> rcrun d s1 t s2 t2 -> rcrun (DOr c d) s t s2 (t1 ++ t2)
| COrT c d t s s1 t1 : rcrun c s t s1 t1 -> t <> Some false -> rcrun (DOr c d) s t s1 t1
| CDo_ st c t s s1 s2 t1 t2 : rrun st s Ends s1 t1 -> rcrun c s1 t s2 t2 -> rcrun (DDo st c) s t s2 (t1 ++ t2)
| CDoR st c s s1 t1 : rrun st s (Leaves XRaise) s1 t1 -> rcrun (DDo st c) s None s1 t1
(** between the body of a [try] and its [finally]: the [else], a handler, or nothing *)
with between : rstm -> rstm -> rout -> rstore -> rout -> rstore -> trace -> Prop :=
| BElse h o s o2 s2 t : rrun o s o2 s2 t -> between h o Ends s o2 s2 t
| BHandler h o s o2 s2 t : rrun h s o2 s2 t -> between h o (Leaves XRaise) s o2 s2 t
| BNone h o x s : between h o (Leaves x) s (Leaves x) s [].

Scheme rrun_mut := Induction for rrun Sort Prop with rcrun_mut := Induction for rcrun Sort Prop with between_mut := Induction for between Sort Prop.
Combined Scheme rrun_all from rrun_mut, rcrun_mut, between_mut.

(** ** What is known at a place *)

(** The locals' terms by their number; the locals that name different objects; the facts; a number above every atom's. *)
Record st : Type := mkst { sints : list (option lterm); slens : list (option lterm); apart : list (nat * nat); facts : list lterm; next : nat }.

Definition got (l : list (option lterm)) (i : nat) : option lterm := nth i l None.
Fixpoint put (l : list (option lterm)) (i : nat) (x : option lterm) {struct i} : list (option lterm) :=
  match i, l with
  | O, [] => [x]
  | O, _ :: r => x :: r
  | S j, [] => None :: put [] j x
  | S j, y :: r => y :: put r j x
  end.

(** Every atom of the term is below [n]. *)
Definition old (n : nat) (t : lterm) : bool := forallb (fun p => Nat.ltb (fst p) n) (lparts t).
Definition old_opt (n : nat) (t : option lterm) : bool := match t with Some t => old n t | None => true end.

Definition wf (a : st) : bool :=
  forallb (old_opt (next a)) (sints a) && forallb (old_opt (next a)) (slens a) && forallb (old (next a)) (facts a).

Definition are_apart (l : list (nat * nat)) (r q : nat) : bool :=
  existsb (fun p => (Nat.eqb (fst p) r && Nat.eqb (snd p) q) || (Nat.eqb (fst p) q && Nat.eqb (snd p) r)) l.

(** What is known holds of the store, for the integers [v] of the atoms. *)
Record fits (v : nat -> Z) (a : st) (s : rstore) : Prop := mkfits {
  f_wf : wf a = true;
  f_ints : forall i t, got (sints a) i = Some t -> ints s i = Some (value v t);
  f_lens : forall r t, got (slens a) r = Some t -> exists l, refs s r = Some l /\ lens s l = value v t;
  f_apart : forall r q l, are_apart (apart a) r q = true -> refs s r = Some l -> refs s q = Some l -> False;
  f_facts : Forall (true_of v) (facts a) }.

Definition sat (a : st) (s : rstore) : Prop := exists v, fits v a s.

(** Nothing. *)
Definition top : st := mkst [] [] [] [] 0.

Definition with_ints (a : st) (l : list (option lterm)) : st := mkst l (slens a) (apart a) (facts a) (next a).
Definition with_lens (a : st) (l : list (option lterm)) : st := mkst (sints a) l (apart a) (facts a) (next a).
Definition with_apart (a : st) (l : list (nat * nat)) : st := mkst (sints a) (slens a) l (facts a) (next a).
(** (a term with an atom of no value is left out: there is none, and the proof need not say so) *)
Definition learn (a : st) (ts : list lterm) : st := mkst (sints a) (slens a) (apart a) (filter (old (next a)) ts ++ facts a) (next a).

(** A new atom, of which the terms [f] gives are not negative. *)
Definition fresh (a : st) (f : lterm -> list lterm) : st * lterm :=
  let p := latom (next a) in (learn (mkst (sints a) (slens a) (apart a) (facts a) (S (next a))) (f p), p).

Definition lsub (x y : lterm) : lterm := ladd x (lscale (-1) y).
Definition lplus (x : lterm) (z : Z) : lterm := ladd x (lnum z).

(** ** The oracle *)

Record oracle : Type := mkoracle {
  ask : list lterm -> option lterm -> option proof;  (** a proof of the goal from these facts, or that they cannot all hold *)
  bits_of : list lterm -> lterm -> lterm -> nat;  (** a number of bits that holds both terms *)
  meet : st -> st -> st * (list (nat * lterm) * list (nat * lterm));  (** what holds after either, and its new atoms' values there *)
  guess : st -> rcnd -> rstm -> st * list (nat * lterm);  (** what holds at the head of a loop, and the same before it *)
  back : st -> st -> list (nat * lterm);  (** the values at the end of a pass of the head's new atoms *)
  weaken : nat -> st -> st -> list st -> st * list (nat * lterm) }.  (** another guess, after one that did not hold at these ends *)

Section Walk.
Variable keeps : nat -> bool.  (** the functions said to leave every length as it was *)
Variable Or : oracle.
Variable rounds : nat.  (** how often a loop is tried again *)

Definition from_facts (fs : list lterm) : known := mkknown (nth_error fs) (fun _ => None) (fun _ => None) (fun _ => []).

Definition proves (a : st) (t : lterm) : bool :=
  match ask Or (facts a) (Some t) with
  | Some p => proof_ok (from_facts (facts a)) p && match goal p with Some g => lterm_eqb g t | None => true end
  | None => false
  end.
(** The place is not reached. *)
Definition refuted (a : st) : bool :=
  match ask Or (facts a) None with
  | Some p => proof_ok (from_facts (facts a)) p && match goal p with Some _ => false | None => true end
  | None => false
  end.

(** ** Expressions *)

Definition nonneg (a : st) (t : lterm) : bool := proves a t.

(** Of the quotient [q] of [x] by [k > 0]. *)
Definition quotient_facts (x : lterm) (k : Z) (q : lterm) : list lterm :=
  [lsub x (lscale k q); lsub (lplus (lscale k q) (k - 1)) x].

Definition const_of (t : lterm) : option Z := match lparts t with [] => Some (lconst t) | _ :: _ => None end.

(** How the value of an operation is written: a term; by a quotient; or a new atom. *)
Inductive plan : Type := PTerm (t : lterm) | PDiv (k : Z) | PMod (k : Z) | PNew (f : lterm -> list lterm).

(** [2^n], for the count or the mask [k] *)
Definition mask_bits (k : Z) : option Z := let n := Z.log2 (k + 1) in if (0 <? k) && (k =? 2 ^ n - 1) then Some n else None.
Definition small_count (k : Z) : bool := (0 <=? k) && (k <=? 64).

Definition bits_facts (a : st) (x y : lterm) (p : lterm) : list lterm :=
  let n := bits_of Or (facts a) x y in
  if Nat.leb n 64 && forallb (proves a) (bits_goals n x y) then [bits_fact n p] else [].

Definition plan_new (a : st) (o : iop) (x y : lterm) : plan :=
  PNew (fun p =>
    match o with
    | OMul => if lterm_eqb x y || (nonneg a x && nonneg a y) then [p] else []
    | ODiv => if proves a (lplus y (-1)) && nonneg a x then [p; lsub x p] else []
    | OMod => if proves a (lplus y (-1)) then [p; lsub (lplus y (-1)) p] ++ (if nonneg a x then [lsub x p] else []) else []
    | OAnd => (if nonneg a x then [p; lsub x p] else []) ++ (if nonneg a y then [p; lsub y p] else [])
    | OOr => if nonneg a x && nonneg a y then [p; lsub (ladd x y) p; lsub p x; lsub p y] ++ bits_facts a x y p else []
    | OXor => if nonneg a x && nonneg a y then [p; lsub (ladd x y) p] ++ bits_facts a x y p else []
    | OShl => if nonneg a x then [lsub p x] else []
    | OShr => if nonneg a x then [p; lsub x p] else []
    | OMin => [lsub x p; lsub y p] ++ (if nonneg a x && nonneg a y then [p] else [])
    | OMax => [lsub p x; lsub p y]
    | OAdd | OSub => []
    end).

Definition plan_of (a : st) (o : iop) (x y : lterm) : plan :=
  match o with
  | OAdd => PTerm (ladd x y)
  | OSub => PTerm (lsub x y)
  | OMul => match const_of x, const_of y with Some k, _ => PTerm (lscale k y) | None, Some k => PTerm (lscale k x) | None, None => plan_new a o x y end
  | ODiv => match const_of y with Some k => if 0 <? k then PDiv k else plan_new a o x y | None => plan_new a o x y end
  | OMod => match const_of y with Some k => if 0 <? k then PMod k else plan_new a o x y | None => plan_new a o x y end
  | OShl => match const_of y with Some k => if small_count k then PTerm (lscale (2 ^ k) x) else plan_new a o x y | None => plan_new a o x y end
  | OShr => match const_of y with Some k => if small_count k then PDiv (2 ^ k) else plan_new a o x y | None => plan_new a o x y end
  | OAnd => match const_of y with Some k => match mask_bits k with Some n => PMod (2 ^ n) | None => plan_new a o x y end | None => plan_new a o x y end
  | OMin => if proves a (lsub y x) then PTerm x else if proves a (lsub x y) then PTerm y else plan_new a o x y
  | OMax => if proves a (lsub y x) then PTerm y else if proves a (lsub x y) then PTerm x else plan_new a o x y
  | OOr | OXor => plan_new a o x y
  end.

Definition carry_out (a : st) (x : lterm) (p : plan) : st * lterm :=
  match p with
  | PTerm t => (a, t)
  | PDiv k => fresh a (quotient_facts x k)
  | PMod k => let '(a1, q) := fresh a (quotient_facts x k) in (a1, lsub x (lscale k q))
  | PNew f => fresh a f
  end.

Definition un_of (a : st) (u : uop) (x : lterm) : st * lterm :=
  match u with
  | UNeg => (a, lscale (-1) x)
  | UAbs => if nonneg a x then (a, x) else fresh a (fun p => [p; lsub p x; ladd p x])
  | UPow n => fresh a (fun p => if nonneg a x then [p] else [])
  end.

Definition bounded (lo hi : option Z) (p : lterm) : list lterm :=
  (match lo with Some l => [lplus p (- l)] | None => [] end) ++ (match hi with Some h => [lsub (lnum h) p] | None => [] end).
Definition a_length (p : lterm) : list lterm := bounded (Some 0) (Some maxlen) p.

(** The term of an expression, and what is known once it is computed: a local that had none gets one. *)
Fixpoint term_of (a : st) (e : rexp) : st * lterm :=
  match e with
  | XConst z => (a, lnum z)
  | XVar i => match got (sints a) i with
              | Some t => (a, t)
              | None => let '(a1, p) := fresh a (fun _ => []) in (with_ints a1 (put (sints a1) i (Some p)), p)
              end
  | XLen r => match got (slens a) r with
              | Some t => (a, t)
              | None => let '(a1, p) := fresh a a_length in (with_lens a1 (put (slens a1) r (Some p)), p)
              end
  | XAny lo hi => fresh a (bounded lo hi)
  | XOp o x y => let '(a1, tx) := term_of a x in let '(a2, ty) := term_of a1 y in carry_out a2 tx (plan_of a2 o tx ty)
  | XUn u x => let '(a1, tx) := term_of a x in un_of a1 u tx
  | XFit lo hi x =>
    let '(a1, tx) := term_of a x in
    if proves a1 (lplus tx (- lo)) && proves a1 (lsub (lnum hi) tx) then (a1, tx) else fresh a1 (bounded (Some lo) (Some hi))
  end.

(** ** Claims and tests *)

Definition sure (a : st) (c : claim) : st * bool :=
  match c with
  | ClLe x y => let '(a1, tx) := term_of a x in let '(a2, ty) := term_of a1 y in (a2, proves a2 (lsub ty tx))
  | ClNonzero x => let '(a1, tx) := term_of a x in (a1, proves a1 (lplus tx (-1)) || proves a1 (lplus (lscale (-1) tx) (-1)))
  end.

(** What is known once [t >= 0] too; [None]: it cannot be. *)
Definition assume (a : st) (t : lterm) : option st :=
  match const_of t with Some k => if k <? 0 then None else Some a | None => Some (learn a [t]) end.
Definition both (a : option st) (t : lterm) : option st := match a with Some a => assume a t | None => None end.

Definition when (a : st) (o : cmp) (x y : lterm) : option st :=
  let le x y := lsub y x in
  let lt x y := lplus (lsub y x) (-1) in
  match o with
  | CLt => assume a (lt x y) | CLe => assume a (le x y) | CGt => assume a (lt y x) | CGe => assume a (le y x)
  | CEq => both (assume a (le x y)) (le y x)
  | CNe => if proves a (le x y) then assume a (lt x y) else if proves a (le y x) then assume a (lt y x) else Some a
  end.

(** ** Where paths meet *)

Definition sub_of (l : list (nat * lterm)) (a : nat) : option lterm := option_map snd (find (fun p => Nat.eqb (fst p) a) l).

Definition same_terms (sub : nat -> option lterm) (la lh : list (option lterm)) : bool :=
  forallb (fun i => match got lh i with
                    | Some t => match got la i with Some u => lterm_eqb (lsubst sub t) u | None => false end
                    | None => true
                    end) (seq 0 (length lh)).

(** What [h] says holds wherever [a] does, its new atoms having the values [l] gives. *)
Definition enter (a h : st) (l : list (nat * lterm)) : bool :=
  let sub := sub_of l in
  wf h && (refuted a ||
    same_terms sub (sints a) (sints h) && same_terms sub (slens a) (slens h)
    && forallb (fun p => are_apart (apart a) (fst p) (snd p)) (apart h) && forallb (fun t => proves a (lsubst sub t)) (facts h)).

Definition join (a b : st) : st :=
  let '(j, (sa, sb)) := meet Or a b in if enter a j sa && enter b j sb then j else top.
Fixpoint joins (l : list st) : option st :=
  match l with [] => None | a :: r => match joins r with None => Some a | Some b => Some (join a b) end end.

(** ** Statements *)

Definition unnamed (r : nat) (l : list (nat * nat)) : list (nat * nat) := filter (fun p => negb (Nat.eqb (fst p) r || Nat.eqb (snd p) r)) l.

Definition ref_to (a : st) (r : nat) (e : source) : st :=
  match e with
  | FromLocal q =>
    let '(a1, t) := term_of a (XLen q) in
    if Nat.eqb r q then a1
    else mkst (sints a1) (put (slens a1) r (Some t))
              (map (fun w => (r, w)) (filter (fun w => negb (Nat.eqb w r) && are_apart (apart a1) q w) (seq 0 (length (slens a1)))) ++ unnamed r (apart a1))
              (facts a1) (next a1)
  | FromNew n =>
    let '(a1, t) := term_of a n in
    let a2 := learn a1 (a_length t) in
    mkst (sints a2) (put (slens a2) r (Some t)) (map (fun w => (r, w)) (filter (fun w => negb (Nat.eqb w r)) (seq 0 (length (slens a2)))) ++ unnamed r (apart a2))
         (facts a2) (next a2)
  | FromAny =>
    let '(a1, p) := fresh a a_length in mkst (sints a1) (put (slens a1) r (Some p)) (unnamed r (apart a1)) (facts a1) (next a1)
  end.

(** The lengths of the objects [ls] of locals from number [w] on, where that of [r] changes by [x] to [y]: one
    that may be the same object changes as it does, or not at all. *)
Fixpoint others (a : st) (r : nat) (x y : lterm) (w : nat) (ls : list (option lterm)) : st * list (option lterm) :=
  match ls with
  | [] => (a, [])
  | None :: l => let '(a1, l1) := others a r x y (S w) l in (a1, None :: l1)
  | Some t :: l =>
    if are_apart (apart a) r w then let '(a1, l1) := others a r x y (S w) l in (a1, Some t :: l1)
    else if proves a x then
      let '(a1, p) := fresh a (fun p => [lsub p t; lsub (ladd t y) p]) in let '(a2, l2) := others a1 r x y (S w) l in (a2, Some p :: l2)
    else if proves a (lscale (-1) y) then
      let '(a1, p) := fresh a (fun p => [lsub t p; lsub p (ladd t x)]) in let '(a2, l2) := others a1 r x y (S w) l in (a2, Some p :: l2)
    else let '(a1, l1) := others a r x y (S w) l in (a1, None :: l1)
  end.

Definition resized (a : st) (r : nat) (x y : rexp) : st :=
  let '(a1, tl) := term_of a (XLen r) in
  let '(a2, tx) := term_of a1 x in
  let '(a3, ty) := term_of a2 y in
  let '(a4, n) := if lterm_eqb tx ty then (a3, ladd tl tx) else fresh a3 (fun p => [lsub p (ladd tl tx); lsub (ladd tl ty) p]) in
  let '(a5, ls) := others (learn a4 (a_length n)) r tx ty 0 (slens a4) in
  with_lens a5 (put ls r (Some n)).

(** What a statement may change: ints and names, by number, and whether lengths. *)
Record changes : Type := mkchanges { cints : list nat; crefs : list nat; clens : bool }.
Definition none_ : changes := mkchanges [] [] false.
Definition and_ (a b : changes) : changes := mkchanges (cints a ++ cints b) (crefs a ++ crefs b) (clens a || clens b).
Fixpoint changed (s : rstm) : changes :=
  match s with
  | TSkip | TClaim _ _ | TExit _ => none_
  | TInt i _ => mkchanges [i] [] false
  | TRef r _ => mkchanges [] [r] false
  | TLen _ _ _ | THavoc => mkchanges [] [] true
  | TCall f => mkchanges [] [] (negb (keeps f))
  | TSeq a b => and_ (changed a) (changed b)
  | TIf c a b => and_ (cchanged c) (and_ (changed a) (changed b))
  | TLoop c a => and_ (cchanged c) (changed a)
  | TTry b h o f => and_ (changed b) (and_ (and_ (changed h) (changed o)) (changed f))
  end
with cchanged (c : rcnd) : changes :=
  match c with
  | DCmp _ _ _ | DAny => none_
  | DNot c => cchanged c
  | DAnd c d | DOr c d => and_ (cchanged c) (cchanged d)
  | DDo s c => and_ (changed s) (cchanged c)
  end.

Definition mem (i : nat) (l : list nat) : bool := existsb (Nat.eqb i) l.
Fixpoint without (l : list nat) (i : nat) (ts : list (option lterm)) : list (option lterm) :=
  match ts with [] => [] | t :: r => (if mem i l then None else t) :: without l (S i) r end.

(** What is known where a statement was left at any moment. *)
Definition forget (a : st) (c : changes) : st :=
  mkst (without (cints c) 0 (sints a)) (if clens c then [] else without (crefs c) 0 (slens a))
       (filter (fun p => negb (mem (fst p) (crefs c) || mem (snd p) (crefs c))) (apart a)) (facts a) (next a).

(** What holds after a statement, by how it ends ([None], no state: it does not end so), and the claims that failed. *)
Record after_ : Type := mkafter { normal : option st; breaks : list st; conts : list st; failed : list nat }.
Record tested : Type := mktested { yes : option st; no : option st; cfailed : list nat }.
Definition nowhere : after_ := mkafter None [] [] [].

Definition listed (a : option st) : list st := match a with Some a => [a] | None => [] end.
Definition is_skip (s : rstm) : bool := match s with TSkip => true | _ => false end.

Definition from (a : option st) (w : st -> option after_) : option after_ := match a with Some a => w a | None => Some nowhere end.
Definition cfrom (a : option st) (w : st -> option tested) : option tested := match a with Some a => w a | None => Some (mktested None None []) end.

(** Through a [finally]: every way out goes by its end. *)
Definition through (m f : after_) : after_ :=
  let on (l : list st) := match l with [] => [] | _ :: _ => listed (normal f) end in
  mkafter (match normal m with Some _ => normal f | None => None end) (on (breaks m) ++ breaks f) (on (conts m) ++ conts f) (failed m ++ failed f).

Fixpoint walk (a : st) (s : rstm) {struct s} : option after_ :=
  match s with
  | TSkip => Some (mkafter (Some a) [] [] [])
  | TInt i e => let '(a1, t) := term_of a e in Some (mkafter (Some (with_ints a1 (put (sints a1) i (Some t)))) [] [] [])
  | TRef r e => Some (mkafter (Some (ref_to a r e)) [] [] [])
  | TLen r x y => Some (mkafter (Some (resized a r x y)) [] [] [])
  | THavoc => Some (mkafter (Some (with_lens a [])) [] [] [])
  | TCall f => Some (mkafter (Some (if keeps f then a else with_lens a [])) [] [] [])
  | TClaim n c => let '(a1, b) := sure a c in Some (mkafter (Some a1) [] [] (if b then [] else [n]))
  | TExit x => Some (match x with XBreak => mkafter None [a] [] [] | XContinue => mkafter None [] [a] [] | _ => nowhere end)
  | TSeq s1 s2 =>
    match walk a s1 with
    | Some r1 => match from (normal r1) (fun a1 => walk a1 s2) with
                 | Some r2 => Some (mkafter (normal r2) (breaks r1 ++ breaks r2) (conts r1 ++ conts r2) (failed r1 ++ failed r2))
                 | None => None
                 end
    | None => None
    end
  | TIf c s1 s2 =>
    match cwalk a c with
    | Some t => match from (yes t) (fun a1 => walk a1 s1), from (no t) (fun a2 => walk a2 s2) with
                | Some r1, Some r2 =>
                  Some (mkafter (joins (listed (normal r1) ++ listed (normal r2))) (breaks r1 ++ breaks r2) (conts r1 ++ conts r2) (cfailed t ++ failed r1 ++ failed r2))
                | _, _ => None
                end
    | None => None
    end
  | TLoop c b =>
    (fix tries (n : nat) (g : st * list (nat * lterm)) {struct n} : option after_ :=
       let h := fst g in
       let again ends := match n with O => None | S m => tries m (weaken Or m a h ends) end in
       if enter a h (snd g) then
         match cwalk h c with
         | Some t => match from (yes t) (fun a1 => walk a1 b) with
                     | Some r =>
                       let ends := listed (normal r) ++ conts r in
                       if forallb (fun e => enter e h (back Or h e)) ends
                       then Some (mkafter (joins (listed (no t) ++ breaks r)) [] [] (cfailed t ++ failed r))
                       else again ends
                     | None => None
                     end
         | None => None
         end
       else again []) rounds (guess Or a c b)
  | TTry b h o f =>
    match walk a b, walk (forget a (changed b)) h with
    | Some rb, Some rh =>
      match from (normal rb) (fun a1 => walk a1 o) with
      | Some ro =>
        let m := mkafter (joins (listed (normal ro) ++ listed (normal rh))) (breaks rb ++ breaks ro ++ breaks rh) (conts rb ++ conts ro ++ conts rh)
                         (failed rb ++ failed ro ++ failed rh) in
        if is_skip f then Some m
        else match walk (forget a (and_ (changed b) (and_ (changed h) (changed o)))) f with Some rf => Some (through m rf) | None => None end
      | None => None
      end
    | _, _ => None
    end
  end
with cwalk (a : st) (c : rcnd) {struct c} : option tested :=
  match c with
  | DCmp o x y =>
    let '(a1, tx) := term_of a x in let '(a2, ty) := term_of a1 y in Some (mktested (when a2 o tx ty) (when a2 (opposite o) tx ty) [])
  | DAny => Some (mktested (Some a) (Some a) [])
  | DNot c => match cwalk a c with Some t => Some (mktested (no t) (yes t) (cfailed t)) | None => None end
  | DAnd c d =>
    match cwalk a c with
    | Some t => match cfrom (yes t) (fun a1 => cwalk a1 d) with
                | Some u => Some (mktested (yes u) (joins (listed (no t) ++ listed (no u))) (cfailed t ++ cfailed u))
                | None => None
                end
    | None => None
    end
  | DOr c d =>
    match cwalk a c with
    | Some t => match cfrom (no t) (fun a1 => cwalk a1 d) with
                | Some u => Some (mktested (joins (listed (yes t) ++ listed (yes u))) (no u) (cfailed t ++ cfailed u))
                | None => None
                end
    | None => None
    end
  | DDo s c =>
    match walk a s with
    | Some r => match cfrom (normal r) (fun a1 => cwalk a1 c) with
                | Some u => Some (mktested (yes u) (no u) (failed r ++ cfailed u))
                | None => None
                end
    | None => None
    end
  end.

(** The claims of a function that are not proven; [None]: the walk gave it up. *)
Definition unproven (s : rstm) : option (list nat) := option_map failed (walk top s).


(** ** Terms and states *)

Create HintDb olds.

Lemma got_put l i x : forall j, got (put l i x) j = if Nat.eqb j i then x else got l j.
Proof.
  unfold got. revert l. induction i as [| i IH]; intros [| y l] [| j]; cbn; try reflexivity.
  - destruct j; reflexivity.
  - rewrite IH. destruct (Nat.eqb j i); [reflexivity | destruct j; reflexivity].
  - apply IH.
Qed.

Definition same_below (n : nat) (v v' : nat -> Z) : Prop := forall x, (x < n)%nat -> v' x = v x.

Lemma same_trans n m v v' v'' : same_below n v v' -> same_below m v' v'' -> (n <= m)%nat -> same_below n v v''.
Proof. intros A B L x X. rewrite B by lia. apply A, X. Qed.

Lemma old_value n t v v' : old n t = true -> same_below n v v' -> value v' t = value v t.
Proof.
  unfold old, value. intros H S. f_equal. induction (lparts t) as [| [a c] r IH]; [reflexivity |].
  cbn in *. apply andb_true_iff in H as [A R]. apply Nat.ltb_lt in A. rewrite (S a A), (IH R). reflexivity.
Qed.

Lemma old_mono n m t : (n <= m)%nat -> old n t = true -> old m t = true.
Proof.
  unfold old. intros L H. rewrite forallb_forall in *. intros p I. specialize (H p I). apply Nat.ltb_lt in H. apply Nat.ltb_lt. lia.
Qed.

Lemma add_parts_old (P : nat * Z -> bool) (E : forall a c d, P (a, c) = P (a, d)) xs :
  forall ys, forallb P xs = true -> forallb P ys = true -> forallb P (add_parts xs ys) = true.
Proof.
  induction xs as [| [a c] xs IH]; [auto |]. induction ys as [| [b d] ys IHy]; [auto |].
  intros X Y. cbn [add_parts]. cbn in X, Y. apply andb_true_iff in X as [Xa X]. apply andb_true_iff in Y as [Yb Y].
  destruct (Nat.eqb a b).
  - unfold cons_part. destruct (c + d =? 0); [auto |]. cbn. rewrite (E a (c + d) c), Xa. cbn. auto.
  - destruct (Nat.ltb a b).
    + cbn [forallb]. rewrite Xa. cbn [andb]. apply IH; [exact X |]. cbn. rewrite Yb, Y. reflexivity.
    + cbn [forallb]. rewrite Yb. cbn [andb]. apply IHy; [cbn; rewrite Xa, X; reflexivity | exact Y].
Qed.

Lemma old_ladd n x y : old n x = true -> old n y = true -> old n (ladd x y) = true.
Proof. unfold old, ladd. cbn [lparts]. apply add_parts_old. reflexivity. Qed.
Lemma old_lscale n m x : old n x = true -> old n (lscale m x) = true.
Proof.
  unfold old, lscale. destruct (m =? 0); [reflexivity |]. cbn [lparts]. intros H. rewrite forallb_forall in *.
  intros p I. apply in_map_iff in I as (q & <- & I). exact (H q I).
Qed.
Lemma old_lnum n z : old n (lnum z) = true. Proof. reflexivity. Qed.
Lemma old_latom n : old (S n) (latom n) = true.
Proof. unfold old. cbn [latom lparts forallb fst]. rewrite (proj2 (Nat.ltb_lt n (S n)) ltac:(lia)). reflexivity. Qed.
Hint Resolve old_ladd old_lscale old_lnum old_latom : olds.

Lemma lsub_value v x y : value v (lsub x y) = value v x - value v y.
Proof. unfold lsub. rewrite ladd_value, lscale_value. ring. Qed.
Lemma lplus_value v x z : value v (lplus x z) = value v x + z.
Proof. unfold lplus. rewrite ladd_value, lnum_value. ring. Qed.
Lemma old_lsub n x y : old n x = true -> old n y = true -> old n (lsub x y) = true.
Proof. unfold lsub. auto with olds. Qed.
Hint Resolve old_lsub : olds.

Create Rewrite HintDb value.
Hint Rewrite lplus_value lsub_value ladd_value lscale_value lnum_value latom_value : value.
Ltac vals := unfold true_of in *; autorewrite with value in *.

Lemma wf_parts a : wf a = true <-> forallb (old_opt (next a)) (sints a) = true /\ forallb (old_opt (next a)) (slens a) = true /\ forallb (old (next a)) (facts a) = true.
Proof. unfold wf. rewrite !andb_true_iff. tauto. Qed.

Lemma opts_mono n m l : (n <= m)%nat -> forallb (old_opt n) l = true -> forallb (old_opt m) l = true.
Proof. intros L H. rewrite forallb_forall in *. intros [t |] I; [| reflexivity]. exact (old_mono n m t L (H _ I)). Qed.
Lemma olds_mono n m l : (n <= m)%nat -> forallb (old n) l = true -> forallb (old m) l = true.
Proof. intros L H. rewrite forallb_forall in *. intros t I. exact (old_mono n m t L (H _ I)). Qed.

Lemma got_old n l i t : forallb (old_opt n) l = true -> got l i = Some t -> old n t = true.
Proof.
  intros H G. unfold got in G. destruct (Nat.lt_ge_cases i (length l)) as [L | L].
  - rewrite forallb_forall in H. specialize (H (nth i l None) (nth_In l None L)). rewrite G in H. exact H.
  - rewrite nth_overflow in G by exact L. discriminate.
Qed.

Lemma put_old n l i x : forallb (old_opt n) l = true -> old_opt n x = true -> forallb (old_opt n) (put l i x) = true.
Proof.
  revert l. induction i as [| i IH]; intros [| y l] H X; cbn in *; rewrite ?X; auto.
  - apply andb_true_iff in H as [_ H]. exact H.
  - apply andb_true_iff in H as [Y H]. rewrite Y. cbn. auto.
Qed.

Lemma facts_same n v v' ts : forallb (old n) ts = true -> same_below n v v' -> Forall (true_of v) ts -> Forall (true_of v') ts.
Proof.
  intros W S F. rewrite forallb_forall in W. rewrite Forall_forall in *. intros t I. unfold true_of. rewrite (old_value n t v v' (W t I) S). exact (F t I).
Qed.

Lemma fits_same v v' a s : fits v a s -> same_below (next a) v v' -> fits v' a s.
Proof.
  intros [W I L A F] S. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; auto.
  - intros i t G. rewrite (I i t G). rewrite (old_value _ _ _ _ (got_old _ _ _ _ Wi G) S). reflexivity.
  - intros r t G. destruct (L r t G) as (l & R & E). exists l. split; [exact R |].
    rewrite E. rewrite (old_value _ _ _ _ (got_old _ _ _ _ Wl G) S). reflexivity.
  - exact (facts_same _ _ _ _ Wf S F).
Qed.

Lemma learn_fits v a s ts : fits v a s -> Forall (true_of v) ts -> fits v (learn a ts) s.
Proof.
  intros [W I L A F] T. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; auto.
  - apply wf_parts. cbn. repeat split; auto. rewrite forallb_app, Wf, andb_true_r.
    apply forallb_forall. intros t J. apply filter_In in J. apply J.
  - cbn. apply Forall_app. split; [| exact F]. rewrite Forall_forall in *. intros t J. apply filter_In in J. apply T, J.
Qed.

Lemma fresh_fits v a s f z : fits v a s -> Forall (true_of (set_ v (next a) z)) (f (latom (next a))) ->
  fits (set_ v (next a) z) (fst (fresh a f)) s /\ same_below (next a) v (set_ v (next a) z).
Proof.
  intros K T. set (v' := set_ v (next a) z) in *.
  assert (S : same_below (next a) v v').
  { intros x X. unfold v', set_. destruct (Nat.eqb_spec x (next a)); [lia | reflexivity]. }
  split; [| exact S]. unfold fresh. cbn [fst]. apply learn_fits; [| exact T].
  pose proof (fits_same _ _ _ _ K S) as [W I L A F]. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; [| exact I | exact L | exact A | exact F].
  apply wf_parts. cbn. repeat split.
  - eapply opts_mono; [| exact Wi]; lia.
  - eapply opts_mono; [| exact Wl]; lia.
  - eapply olds_mono; [| exact Wf]; lia.
Qed.

(** ** Proofs *)

Lemma from_facts_holds v fs : Forall (true_of v) fs -> holds v (from_facts fs).
Proof.
  intros F. constructor; cbn; try discriminate; [| intros _ t []]. intros n t E. rewrite Forall_forall in F. exact (F t (nth_error_In _ _ E)).
Qed.

Lemma proves_sound v a s t : proves a t = true -> fits v a s -> true_of v t.
Proof.
  unfold proves. intros E K. destruct (ask Or (facts a) (Some t)) as [p |]; [| discriminate]. apply andb_true_iff in E as [E G].
  pose proof (proof_ok_sound v _ p E (from_facts_holds v _ (f_facts _ _ _ K))) as S.
  destruct (goal p); [| destruct S]. apply lterm_eqb_eq in G as ->. exact S.
Qed.

Lemma refuted_sound v a s : refuted a = true -> fits v a s -> False.
Proof.
  unfold refuted. intros E K. destruct (ask Or (facts a) None) as [p |]; [| discriminate]. apply andb_true_iff in E as [E G].
  pose proof (proof_ok_sound v _ p E (from_facts_holds v _ (f_facts _ _ _ K))) as S.
  destruct (goal p); [discriminate G | exact S].
Qed.

(** ** Expressions *)

(** [r] is what is known after, and a term that is [z]; the atoms there were keep their values. *)
Definition gives (v : nat -> Z) (a : st) (s : rstore) (z : Z) (r : st * lterm) : Prop :=
  exists v', fits v' (fst r) s /\ same_below (next a) v v' /\ (next a <= next (fst r))%nat /\ old (next (fst r)) (snd r) = true /\ value v' (snd r) = z.

Lemma gives_here v a s t z : fits v a s -> old (next a) t = true -> value v t = z -> gives v a s z (a, t).
Proof. intros K W E. exists v. cbn [fst snd]. split; [exact K |]. split; [intros x _; reflexivity |]. split; [lia |]. split; assumption. Qed.

Lemma gives_fresh v a s f z : fits v a s -> (forall v', same_below (next a) v v' -> v' (next a) = z -> Forall (true_of v') (f (latom (next a)))) ->
  gives v a s z (fresh a f).
Proof.
  intros K T. assert (Z0 : set_ v (next a) z (next a) = z) by (unfold set_; rewrite Nat.eqb_refl; reflexivity).
  assert (S0 : same_below (next a) v (set_ v (next a) z)) by (intros x X; unfold set_; destruct (Nat.eqb_spec x (next a)); [lia | reflexivity]).
  destruct (fresh_fits v a s f z K (T _ S0 Z0)) as [K' S]. exists (set_ v (next a) z).
  split; [exact K' |]. split; [exact S |]. cbn [fst snd next]. split; [cbn; lia |]. split; [apply old_latom |]. cbn [snd fresh]. rewrite latom_value. exact Z0.
Qed.

(** What the new atom's facts are proved from: the values of the terms, which it does not change. *)
Lemma gives_plan v a s x y zx zy f z : fits v a s -> old (next a) x = true -> old (next a) y = true -> value v x = zx -> value v y = zy ->
  (forall v' p, value v' x = zx -> value v' y = zy -> value v' p = z -> Forall (true_of v') (f p)) -> gives v a s z (fresh a f).
Proof.
  intros K Wx Wy Ex Ey T. apply gives_fresh; [exact K |]. intros v' S E. apply T.
  - rewrite (old_value _ _ _ _ Wx S). exact Ex.
  - rewrite (old_value _ _ _ _ Wy S). exact Ey.
  - rewrite latom_value. exact E.
Qed.

Lemma const_of_value t k : const_of t = Some k -> forall v, value v t = k.
Proof. unfold const_of, value. destruct (lparts t); [| discriminate]. intros [= <-] v. cbn. lia. Qed.

Lemma mask_bits_ok k n : mask_bits k = Some n -> 0 <= n /\ k = Z.ones n.
Proof.
  unfold mask_bits. destruct ((0 <? k) && (k =? 2 ^ Z.log2 (k + 1) - 1)) eqn:E; [| discriminate]. intros [= <-].
  apply andb_true_iff in E as [_ E]. apply Z.eqb_eq in E. split; [apply Z.log2_nonneg |]. rewrite Z.ones_equiv. lia.
Qed.

Lemma bits_facts_sound v0 v a s x y p r : fits v0 a s -> value v x = value v0 x -> value v y = value v0 y ->
  value v p = r -> r = Z.lor (value v0 x) (value v0 y) \/ r = Z.lxor (value v0 x) (value v0 y) -> Forall (true_of v) (bits_facts a x y p).
Proof.
  intros K Ex Ey Ep R. unfold bits_facts. destruct (_ && _) eqn:E; [| constructor]. apply andb_true_iff in E as [_ E].
  constructor; [| constructor]. set (n := bits_of Or (facts a) x y) in *. unfold bits_goals in E. cbn [forallb] in E.
  repeat (apply andb_true_iff in E as [? E]).
  repeat match goal with P : proves a _ = true |- _ => apply (proves_sound v0 a s) in P; [| exact K] end.
  unfold bits_fact. vals. rewrite Ep. set (m := Z.of_nat n) in *. assert (0 <= m) by lia.
  assert (Hx : forall i, m <= i -> Z.testbit (value v0 x) i = false) by (apply small_bits; lia).
  assert (Hy : forall i, m <= i -> Z.testbit (value v0 y) i = false) by (apply small_bits; lia).
  assert (r < 2 ^ m); [| lia]. destruct R as [-> | ->].
  - apply small_bits; [assumption | apply Z.lor_nonneg; lia |]. intros i I. rewrite Z.lor_spec, Hx, Hy by assumption. reflexivity.
  - apply small_bits; [assumption | apply Z.lxor_nonneg; lia |]. intros i I. rewrite Z.lxor_spec, Hx, Hy by assumption. reflexivity.
Qed.

Lemma land_bounds x y : (0 <= x -> 0 <= Z.land x y <= x) /\ (0 <= y -> 0 <= Z.land x y <= y).
Proof.
  assert (P : forall a b, 0 <= a -> 0 <= Z.land a b <= a).
  { intros a b A. assert (N : 0 <= Z.land a b) by (apply Z.land_nonneg; auto). split; [exact N |].
    assert (D : Z.land (Z.land a b) (Z.ldiff a b) = 0).
    { apply Z.bits_inj'. intros i I. rewrite !Z.land_spec, Z.ldiff_spec, Z.bits_0. destruct (Z.testbit a i), (Z.testbit b i); reflexivity. }
    assert (E : a = Z.land a b + Z.ldiff a b).
    { rewrite Z.add_nocarry_lxor by exact D. apply Z.bits_inj'. intros i I. rewrite Z.lxor_spec, Z.land_spec, Z.ldiff_spec.
      destruct (Z.testbit a i), (Z.testbit b i); reflexivity. }
    assert (0 <= Z.ldiff a b) by (apply Z.ldiff_nonneg; auto). lia. }
  split; [apply P |]. rewrite Z.land_comm. apply P.
Qed.
Lemma lor_bounds x y : 0 <= x -> 0 <= y -> x <= Z.lor x y /\ y <= Z.lor x y /\ Z.lor x y <= x + y.
Proof.
  intros X Y. pose proof (Z.add_lor_land x y). pose proof (land_bounds x y) as [L1 L2]. specialize (L1 X). specialize (L2 Y). lia.
Qed.
Lemma lxor_bounds x y : 0 <= x -> 0 <= y -> 0 <= Z.lxor x y <= x + y.
Proof.
  intros X Y. split; [apply Z.lxor_nonneg; tauto |].
  assert (E : Z.lxor x y + Z.land x y = Z.lor x y).
  { assert (D : Z.land (Z.lxor x y) (Z.land x y) = 0).
    { apply Z.bits_inj'. intros i I. rewrite !Z.land_spec, Z.lxor_spec, Z.bits_0. destruct (Z.testbit x i), (Z.testbit y i); reflexivity. }
    rewrite Z.add_nocarry_lxor by exact D. apply Z.bits_inj'. intros i I. rewrite !Z.lxor_spec, Z.land_spec, Z.lor_spec.
    destruct (Z.testbit x i), (Z.testbit y i); reflexivity. }
  pose proof (proj1 (land_bounds x y) X). pose proof (lor_bounds x y X Y). lia.
Qed.

(** An operation: the plan's value is Python's. *)
Definition plan_right (v : nat -> Z) (x : lterm) (zx zy z : Z) (n : nat) (p : plan) (y : lterm) : Prop :=
  match p with
  | PTerm t => old n t = true /\ value v t = z
  | PDiv k => 0 < k /\ z = zx / k
  | PMod k => 0 < k /\ z = zx mod k
  | PNew f => forall v' q, value v' x = zx -> value v' y = zy -> value v' q = z -> Forall (true_of v') (f q)
  end.

Lemma carry_out_gives v a s x y zx zy z p : fits v a s -> old (next a) x = true -> old (next a) y = true -> value v x = zx -> value v y = zy ->
  plan_right v x zx zy z (next a) p y -> gives v a s z (carry_out a x p).
Proof.
  intros K Wx Wy Ex Ey R. destruct p as [t | k | k | f]; cbn [plan_right carry_out] in R |- *.
  - destruct R. apply gives_here; assumption.
  - destruct R as [Kp ->]. apply (gives_plan v a s x y zx zy); try assumption. intros v' p X _ P. unfold quotient_facts.
    pose proof (Z.div_mod zx k ltac:(lia)). pose proof (Z.mod_pos_bound zx k Kp).
    repeat constructor; vals; rewrite ?X, ?P; nia.
  - destruct R as [Kp ->].
    assert (G : gives v a s (zx / k) (fresh a (quotient_facts x k))).
    { apply (gives_plan v a s x y zx zy); try assumption. intros v' p X _ P. unfold quotient_facts.
      pose proof (Z.div_mod zx k ltac:(lia)). pose proof (Z.mod_pos_bound zx k Kp). repeat apply Forall_cons; [| | constructor]; vals; rewrite ?X, ?P; nia. }
    destruct (fresh a (quotient_facts x k)) as [a1 q]. destruct G as (v' & K' & S & L & W & E). cbn [fst snd] in *.
    exists v'. cbn [fst snd]. split; [exact K' |]. split; [exact S |]. split; [exact L |]. split.
    + apply old_lsub; [eapply old_mono; eassumption | apply old_lscale, W].
    + vals. rewrite E, (old_value _ _ _ _ Wx S), Ex. pose proof (Z.div_mod zx k ltac:(lia)). lia.
  - apply (gives_plan v a s x y zx zy); assumption.
Qed.

Ltac proven K :=
  repeat match goal with
  | H : _ && _ = true |- _ => apply andb_true_iff in H as [? H]
  | H : proves _ _ = true |- _ => pose proof (proves_sound _ _ _ _ H K); clear H
  | H : nonneg _ _ = true |- _ => pose proof (proves_sound _ _ _ _ H K); clear H
  end.

Ltac each := repeat (apply Forall_cons; [vals; lia |]).

Lemma plan_new_right v a s o x y zx zy z : fits v a s -> value v x = zx -> value v y = zy -> pyop o zx zy = Some z ->
  plan_right v x zx zy z (next a) (plan_new a o x y) y.
Proof.
  intros K Ex Ey P v' q X Y Q.
  assert (B : z = Z.lor zx zy \/ z = Z.lxor zx zy -> Forall (true_of v') (bits_facts a x y q)).
  { intros R. eapply bits_facts_sound; [exact K | | | exact Q |]; rewrite ?Ex, ?Ey; assumption. }
  destruct o; cbn in P |- *.
  - constructor.
  - constructor.
  - injection P as <-. destruct (_ || _) eqn:E; [| constructor]. constructor; [| constructor]. vals. rewrite Q.
    apply orb_true_iff in E as [E | E]; [apply lterm_eqb_eq in E as ->; assert (zx = zy) as -> by congruence; nia |].
    proven K. vals. nia.
  - destruct (Z.eqb_spec zy 0); [discriminate |]. injection P as <-. destruct (_ && _) eqn:E; [| constructor]. proven K. vals.
    assert (0 <= zx / zy) by (apply Z.div_pos; lia). assert (zx / zy <= zx) by (apply Z.div_le_upper_bound; nia).
    repeat constructor; vals; lia.
  - destruct (Z.eqb_spec zy 0); [discriminate |]. injection P as <-. destruct (proves a (lplus y (-1))) eqn:E; [| constructor]. proven K. vals.
    pose proof (Z.mod_pos_bound zx zy ltac:(lia)). each.
    destruct (nonneg a x) eqn:N; [| constructor]. proven K. vals. repeat constructor. vals. pose proof (Z.mod_le zx zy). lia.
  - injection P as <-. pose proof (land_bounds zx zy) as [L1 L2]. apply Forall_app.
    split; [destruct (nonneg a x) eqn:N | destruct (nonneg a y) eqn:N]; try constructor; proven K; vals; repeat constructor; vals; lia.
  - injection P as <-. destruct (_ && _) eqn:E; [| constructor]. proven K. vals. pose proof (lor_bounds zx zy ltac:(lia) ltac:(lia)).
    each. apply B; auto.
  - injection P as <-. destruct (_ && _) eqn:E; [| constructor]. proven K. vals. pose proof (lxor_bounds zx zy ltac:(lia) ltac:(lia)).
    each. apply B; auto.
  - destruct (Z.ltb_spec zy 0); [discriminate |]. injection P as <-. destruct (nonneg a x) eqn:N; [| constructor]. proven K. vals.
    repeat constructor. vals. rewrite Z.shiftl_mul_pow2 in Q by assumption. pose proof (Z.pow_pos_nonneg 2 zy). nia.
  - destruct (Z.ltb_spec zy 0); [discriminate |]. injection P as <-. destruct (nonneg a x) eqn:N; [| constructor]. proven K. vals.
    rewrite Z.shiftr_div_pow2 in Q by assumption. pose proof (Z.pow_pos_nonneg 2 zy ltac:(lia) ltac:(lia)).
    assert (0 <= zx / 2 ^ zy) by (apply Z.div_pos; lia). assert (zx / 2 ^ zy <= zx) by (apply Z.div_le_upper_bound; nia).
    repeat constructor; vals; lia.
  - injection P as <-. each.
    destruct (_ && _) eqn:E; [| constructor]. proven K. vals. repeat constructor. vals. lia.
  - injection P as <-. repeat constructor; vals; lia.
Qed.


Lemma plan_of_right v a s o x y zx zy z : fits v a s -> old (next a) x = true -> old (next a) y = true -> value v x = zx -> value v y = zy ->
  pyop o zx zy = Some z -> plan_right v x zx zy z (next a) (plan_of a o x y) y.
Proof.
  intros K Wx Wy Ex Ey P. pose proof (plan_new_right v a s o x y zx zy z K Ex Ey P) as N.
  destruct o; cbn [plan_of]; try exact N.
  - cbn in P. injection P as <-. split; [auto with olds |]. vals. congruence.
  - cbn in P. injection P as <-. split; [auto with olds |]. vals. congruence.
  - cbn in P. injection P as <-. destruct (const_of x) as [k |] eqn:Cx; [| destruct (const_of y) as [k |] eqn:Cy; [| exact N]].
    + split; [auto with olds |]. vals. rewrite <- (const_of_value x k Cx v). congruence.
    + split; [auto with olds |]. vals. rewrite <- (const_of_value y k Cy v), Ex, Ey. ring.
  - destruct (const_of y) as [k |] eqn:Cy; [| exact N]. destruct (Z.ltb_spec 0 k) as [Kp |]; [| exact N].
    pose proof (const_of_value y k Cy v). assert (zy = k) as -> by congruence. cbn in P. destruct (Z.eqb_spec k 0); [lia |].
    injection P as <-. split; [exact Kp | reflexivity].
  - destruct (const_of y) as [k |] eqn:Cy; [| exact N]. destruct (Z.ltb_spec 0 k) as [Kp |]; [| exact N].
    pose proof (const_of_value y k Cy v). assert (zy = k) as -> by congruence. cbn in P. destruct (Z.eqb_spec k 0); [lia |].
    injection P as <-. split; [exact Kp | reflexivity].
  - destruct (const_of y) as [k |] eqn:Cy; [| exact N]. destruct (mask_bits k) as [n |] eqn:M; [| exact N].
    pose proof (const_of_value y k Cy v). assert (zy = k) as -> by congruence. apply mask_bits_ok in M as [Np ->].
    cbn in P. injection P as <-. split; [apply Z.pow_pos_nonneg; lia | apply Z.land_ones, Np].
  - destruct (const_of y) as [k |] eqn:Cy; [| exact N]. unfold small_count. destruct (Z.leb_spec 0 k) as [Kp |]; cbn [andb]; [| exact N].
    destruct (k <=? 64); [| exact N].
    pose proof (const_of_value y k Cy v). assert (zy = k) as -> by congruence. cbn in P. destruct (Z.ltb_spec k 0); [lia |]. injection P as <-.
    split; [auto with olds |]. vals. rewrite Ex, Z.shiftl_mul_pow2 by assumption. ring.
  - destruct (const_of y) as [k |] eqn:Cy; [| exact N]. unfold small_count. destruct (Z.leb_spec 0 k) as [Kp |]; cbn [andb]; [| exact N].
    destruct (k <=? 64); [| exact N].
    pose proof (const_of_value y k Cy v). assert (zy = k) as -> by congruence. cbn in P. destruct (Z.ltb_spec k 0); [lia |]. injection P as <-.
    split; [apply Z.pow_pos_nonneg; lia | apply Z.shiftr_div_pow2, Kp].
  - cbn in P. injection P as <-. destruct (proves a (lsub y x)) eqn:E1; [| destruct (proves a (lsub x y)) eqn:E2; [| exact N]].
    + proven K. vals. split; [exact Wx |]. lia.
    + proven K. vals. split; [exact Wy |]. lia.
  - cbn in P. injection P as <-. destruct (proves a (lsub y x)) eqn:E1; [| destruct (proves a (lsub x y)) eqn:E2; [| exact N]].
    + proven K. vals. split; [exact Wy |]. lia.
    + proven K. vals. split; [exact Wx |]. lia.
Qed.

Lemma un_of_gives v a s u x zx z : fits v a s -> old (next a) x = true -> value v x = zx -> pyun u zx = Some z -> gives v a s z (un_of a u x).
Proof.
  intros K Wx Ex P. destruct u as [| | n]; cbn [pyun un_of] in P |- *.
  - injection P as <-. apply gives_here; [exact K | auto with olds |]. vals. lia.
  - injection P as <-. destruct (nonneg a x) eqn:N.
    + apply gives_here; [exact K | exact Wx |]. proven K. vals. lia.
    + apply (gives_plan v a s x x zx zx); try assumption. intros v' p X _ E. each. constructor.
  - destruct (Z.ltb_spec n 0); [discriminate |]. injection P as <-. apply (gives_plan v a s x x zx zx); try assumption. intros v' p X _ E.
    destruct (nonneg a x) eqn:N; [| constructor]. proven K. vals. constructor; [| constructor]. vals. rewrite E. apply Z.pow_nonneg. lia.
Qed.

Lemma bounded_true v lo hi p : above lo (value v p) -> under hi (value v p) -> Forall (true_of v) (bounded lo hi p).
Proof. unfold bounded. destruct lo, hi; cbn; intros A B; each; constructor. Qed.

Lemma gives_bounded v a s lo hi z : fits v a s -> above lo z -> under hi z -> gives v a s z (fresh a (bounded lo hi)).
Proof.
  intros K A B. apply gives_fresh; [exact K |]. intros v' _ E. apply bounded_true; rewrite latom_value, E; assumption.
Qed.

Lemma put_int v a s s' i t : fits v a s -> old (next a) t = true -> ints s' i = Some (value v t) -> (forall j, j <> i -> ints s' j = ints s j) ->
  refs s' = refs s -> lens s' = lens s -> fits v (with_ints a (put (sints a) i (Some t))) s'.
Proof.
  intros [W I L A F] O E Oth R Le. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; cbn [with_ints sints slens apart facts].
  - apply wf_parts. cbn. repeat split; auto. apply put_old; assumption.
  - intros j u. rewrite got_put. destruct (Nat.eqb_spec j i) as [-> |]; [intros [= <-]; exact E |]. intros G. rewrite Oth by assumption. auto.
  - rewrite R, Le. exact L.
  - rewrite R. exact A.
  - exact F.
Qed.

Lemma put_len v a s r l t : fits v a s -> old (next a) t = true -> refs s r = Some l -> lens s l = value v t -> fits v (with_lens a (put (slens a) r (Some t))) s.
Proof.
  intros [W I L A F] O R E. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; cbn [with_lens sints slens apart facts]; auto.
  - apply wf_parts. cbn. repeat split; auto. apply put_old; assumption.
  - intros q u. rewrite got_put. destruct (Nat.eqb_spec q r) as [-> |]; [intros [= <-]; eauto | auto].
Qed.

Lemma gives_then v a s z zz r w : gives v a s z r -> (forall v', fits v' (fst r) s -> same_below (next a) v v' -> old (next (fst r)) (snd r) = true ->
  value v' (snd r) = z -> gives v' (fst r) s zz w) -> gives v a s zz w.
Proof.
  intros (v1 & K1 & S1 & L1 & W1 & E1) H. destruct (H v1 K1 S1 W1 E1) as (v2 & K2 & S2 & L2 & W2 & E2).
  exists v2. split; [exact K2 |]. split; [exact (same_trans _ _ _ _ _ S1 S2 L1) |]. split; [lia |]. split; assumption.
Qed.

Lemma term_of_gives s : store_ok s -> forall e v a z, fits v a s -> xev s e z -> gives v a s z (term_of a e).
Proof.
  intros [Rm Lo]. induction e as [z0 | i | r | lo hi | o x IHx y IHy | u x IHx | lo hi x IHx]; intros v a z K X; inversion X; subst; cbn [term_of].
  - apply gives_here; [exact K | reflexivity | apply lnum_value].
  - destruct (got (sints a) i) as [t |] eqn:G.
    + pose proof (f_ints _ _ _ K i t G). apply gives_here; [exact K | | congruence].
      eapply got_old; [| exact G]. apply wf_parts. exact (f_wf _ _ _ K).
    + pose proof (gives_fresh v a s (fun _ => []) z K (fun _ _ _ => Forall_nil _)) as (v' & K' & S & L & W & E).
      destruct (fresh a (fun _ => [])) as [a1 p]. cbn [fst snd] in *. exists v'. cbn [fst snd].
      split; [apply (put_int v' a1 s); try assumption; try reflexivity; congruence |]. repeat split; assumption.
  - destruct (got (slens a) r) as [t |] eqn:G.
    + destruct (f_lens _ _ _ K r t G) as (l' & R & E). apply gives_here; [exact K | | congruence].
      eapply got_old; [| exact G]. apply wf_parts. exact (f_wf _ _ _ K).
    + match goal with H : refs s r = Some ?l |- _ => pose proof (Lo l (Rm r l H)) as B; pose proof H as R end.
      pose proof (gives_bounded v a s (Some 0) (Some maxlen) (lens s l) K (proj1 B) (proj2 B)) as (v' & K' & S & L & W & E).
      change (bounded (Some 0) (Some maxlen)) with a_length in *.
      destruct (fresh a a_length) as [a1 p]. cbn [fst snd] in *. exists v'. cbn [fst snd].
      split; [| repeat split; assumption].
      eapply put_len; [exact K' | exact W | exact R | congruence].
  - apply gives_bounded; assumption.
  - assert (exists zx zy, xev s x zx /\ xev s y zy /\ pyop o zx zy = Some z) as (zx & zy & Hx & Hy & P) by eauto. specialize (IHx v a zx K Hx).
    destruct (term_of a x) as [a1 tx]. eapply gives_then; [exact IHx |]. cbn [fst snd]. intros v1 K1 S1 W1 E1.
    specialize (IHy v1 a1 _ K1 Hy). destruct (term_of a1 y) as [a2 ty]. destruct IHy as (v2 & K2 & S2 & L2 & W2 & E2). cbn [fst snd] in *.
    assert (W1' : old (next a2) tx = true) by (eapply old_mono; eassumption).
    assert (E1' : value v2 tx = value v1 tx) by exact (old_value _ _ _ _ W1 S2). rewrite E1 in E1'.
    pose proof (carry_out_gives v2 a2 s tx ty zx zy z _ K2 W1' W2 E1' E2 (plan_of_right v2 a2 s o tx ty zx zy z K2 W1' W2 E1' E2 P))
      as (v3 & K3 & S3 & L3 & W3 & E3).
    exists v3. split; [exact K3 |]. split; [exact (same_trans _ _ _ _ _ S2 S3 L2) |]. split; [lia |]. split; assumption.
  - match goal with H : xev s x ?zx |- _ => specialize (IHx v a zx K H) end.
    destruct (term_of a x) as [a1 tx]. eapply gives_then; [exact IHx |]. cbn [fst snd]. intros v1 K1 S1 W1 E1. eapply un_of_gives; eassumption.
  - match goal with H : xev s x ?zx |- _ => specialize (IHx v a zx K H) end.
    destruct (term_of a x) as [a1 tx]. eapply gives_then; [exact IHx |]. cbn [fst snd]. intros v1 K1 S1 W1 E1.
    destruct (_ && _) eqn:P; [| apply gives_bounded; cbn; tauto]. proven K1. vals. apply gives_here; [exact K1 | exact W1 |].
    match goal with H : _ -> z = _ |- _ => rewrite H; [exact E1 | lia] end.
Qed.

Lemma sat_of_gives v a s z r : gives v a s z r -> sat (fst r) s.
Proof. intros (v' & K & _). exists v'. exact K. Qed.

(** Two expressions, one after the other. *)
Lemma two_terms s v a x y zx zy : store_ok s -> fits v a s -> xev s x zx -> xev s y zy ->
  let '(a1, tx) := term_of a x in let '(a2, ty) := term_of a1 y in
  exists v2, fits v2 a2 s /\ same_below (next a) v v2 /\ (next a <= next a2)%nat /\ old (next a2) tx = true /\ old (next a2) ty = true /\ value v2 tx = zx /\ value v2 ty = zy.
Proof.
  intros Ok K X Y. pose proof (term_of_gives s Ok x v a zx K X) as G1. destruct (term_of a x) as [a1 tx]. destruct G1 as (v1 & K1 & S1 & L1 & W1 & E1). cbn [fst snd] in *.
  pose proof (term_of_gives s Ok y v1 a1 zy K1 Y) as G2. destruct (term_of a1 y) as [a2 ty]. destruct G2 as (v2 & K2 & S2 & L2 & W2 & E2). cbn [fst snd] in *.
  exists v2. split; [exact K2 |]. split; [exact (same_trans _ _ _ _ _ S1 S2 L1) |]. split; [lia |]. split; [eapply old_mono; eassumption |].
  split; [exact W2 |]. split; [| exact E2]. rewrite (old_value _ _ _ _ W1 S2). exact E1.
Qed.

(** ** Claims and tests *)

Lemma sure_sound a s c b : store_ok s -> sat a s -> claimed s c b -> sat (fst (sure a c)) s /\ (snd (sure a c) = true -> b = true).
Proof.
  intros Ok [v K] C. destruct C as [x y zx zy X Y | x zx X]; cbn [sure].
  - pose proof (two_terms s v a x y zx zy Ok K X Y) as G. destruct (term_of a x) as [a1 tx]. destruct (term_of a1 y) as [a2 ty].
    destruct G as (v2 & K2 & _ & _ & _ & _ & E1 & E2). cbn [fst snd]. split; [exists v2; exact K2 |]. intros P. proven K2. vals. apply Z.leb_le. lia.
  - pose proof (term_of_gives s Ok x v a zx K X) as G. destruct (term_of a x) as [a1 tx]. destruct G as (v1 & K1 & _ & _ & _ & E1). cbn [fst snd] in *.
    split; [exists v1; exact K1 |]. intros P. apply orb_true_iff in P as [P | P]; proven K1; vals; apply negb_true_iff, Z.eqb_neq; lia.
Qed.

Lemma assume_sound v a s t : fits v a s -> true_of v t -> exists a', assume a t = Some a' /\ fits v a' s.
Proof.
  intros K T. unfold assume. destruct (const_of t) as [k |] eqn:C.
  - unfold true_of in T. rewrite (const_of_value t k C v) in T. destruct (Z.ltb_spec k 0); [lia |]. eauto.
  - eexists. split; [reflexivity |]. apply learn_fits; [exact K | repeat constructor; exact T].
Qed.

Lemma when_sound v a s o x y : fits v a s -> compare o (value v x) (value v y) = true -> exists a', when a o x y = Some a' /\ sat a' s.
Proof.
  intros K C.
  assert (One : forall b t, fits v b s -> true_of v t -> exists a', assume b t = Some a' /\ sat a' s).
  { intros b t Kb T. destruct (assume_sound v b s t Kb T) as (a' & E & K'). exists a'. split; [exact E | exists v; exact K']. }
  destruct o; cbn in C |- *.
  - apply One; [exact K |]. vals. lia.
  - apply One; [exact K |]. vals. lia.
  - apply One; [exact K |]. vals. lia.
  - apply One; [exact K |]. vals. lia.
  - apply Z.eqb_eq in C. destruct (assume_sound v a s (lsub y x) K) as (a' & E & K'); [vals; lia |]. rewrite E. cbn [both]. apply One; [exact K' |]. vals. lia.
  - apply negb_true_iff, Z.eqb_neq in C. destruct (proves a (lsub y x)) eqn:P1; [| destruct (proves a (lsub x y)) eqn:P2].
    + proven K. apply One; [exact K |]. vals. lia.
    + proven K. apply One; [exact K |]. vals. lia.
    + exists a. split; [reflexivity | exists v; exact K].
Qed.

Lemma opposite_compare o x y : compare (opposite o) x y = negb (compare o x y).
Proof.
  destruct o; cbn; try reflexivity; try (rewrite ?Z.leb_antisym, ?Z.ltb_antisym, ?negb_involutive; reflexivity).
Qed.

(** ** Where paths meet *)

Lemma are_apart_in l r q : are_apart l r q = true <-> In (r, q) l \/ In (q, r) l.
Proof.
  unfold are_apart. rewrite existsb_exists. split.
  - intros ([a b] & I & E). cbn in E. apply orb_true_iff in E as [E | E]; apply andb_true_iff in E as [A B]; apply Nat.eqb_eq in A, B; subst; auto.
  - intros [I | I]; eexists; (split; [exact I |]); cbn; rewrite !Nat.eqb_refl; cbn; rewrite ?orb_true_r; reflexivity.
Qed.

(** Enough of the pairs as they are in the list. *)
Lemma apart_all (l : list (nat * nat)) (R : nat -> option nat) : (forall r q x, In (r, q) l -> R r = Some x -> R q = Some x -> False) ->
  forall r q x, are_apart l r q = true -> R r = Some x -> R q = Some x -> False.
Proof. intros H r q x A Rr Rq. apply are_apart_in in A as [A | A]; eauto. Qed.
Lemma apart_one v a s r q x : fits v a s -> In (r, q) (apart a) -> refs s r = Some x -> refs s q = Some x -> False.
Proof. intros K I. apply (f_apart _ _ _ K). apply are_apart_in. auto. Qed.

Lemma top_sat s : sat top s.
Proof.
  exists (fun _ => 0). constructor; try reflexivity; cbn; try constructor; try discriminate;
    intros i t H; unfold got in H; destruct i; discriminate.
Qed.

Lemma same_terms_got sub la lh i t : same_terms sub la lh = true -> got lh i = Some t -> got la i = Some (lsubst sub t).
Proof.
  unfold same_terms. intros H G. rewrite forallb_forall in H. destruct (Nat.lt_ge_cases i (length lh)) as [L | L].
  - specialize (H i ltac:(apply in_seq; lia)). rewrite G in H. destruct (got la i) as [u |]; [| discriminate]. apply lterm_eqb_eq in H as ->. reflexivity.
  - unfold got in G. rewrite nth_overflow in G by exact L. discriminate.
Qed.

Lemma enter_sound a h l s : enter a h l = true -> sat a s -> sat h s.
Proof.
  unfold enter. intros E [v K]. apply andb_true_iff in E as [W E]. apply orb_true_iff in E as [E | E]; [destruct (refuted_sound v a s E K) |].
  apply andb_true_iff in E as [E Ef]. apply andb_true_iff in E as [E Ea]. apply andb_true_iff in E as [Ei El].
  rewrite forallb_forall in Ef, Ea. set (sub := sub_of l) in *. exists (after sub v). constructor.
  - exact W.
  - intros i t G. rewrite <- lsubst_value. exact (f_ints _ _ _ K i _ (same_terms_got _ _ _ _ _ Ei G)).
  - intros r t G. rewrite <- lsubst_value. exact (f_lens _ _ _ K r _ (same_terms_got _ _ _ _ _ El G)).
  - apply apart_all. intros r q x I. exact (f_apart _ _ _ K r q x (Ea _ I)).
  - apply Forall_forall. intros t I. pose proof (proves_sound _ _ _ _ (Ef t I) K) as T. unfold true_of in *. rewrite <- lsubst_value. exact T.
Qed.

Lemma join_sound a b s : sat a s \/ sat b s -> sat (join a b) s.
Proof.
  unfold join. destruct (meet Or a b) as [j [sa sb]]. destruct (_ && _) eqn:E; [| intros _; apply top_sat].
  apply andb_true_iff in E as [A B]. intros [K | K]; [exact (enter_sound _ _ _ _ A K) | exact (enter_sound _ _ _ _ B K)].
Qed.

Lemma joins_sound l a s : In a l -> sat a s -> exists j, joins l = Some j /\ sat j s.
Proof.
  induction l as [| b l IH]; [intros [] |]. intros I K. cbn. destruct I as [-> | I].
  - destruct (joins l); eexists; (split; [reflexivity |]); [apply join_sound; auto | exact K].
  - destruct (IH I K) as (j & -> & Kj). eexists. split; [reflexivity |]. apply join_sound. auto.
Qed.

(** ** What a statement leaves *)

Lemma ref_to_sound a s r e s' : store_ok s -> sat a s -> rrun (TRef r e) s Ends s' [] -> sat (ref_to a r e) s'.
Proof.
  intros Ok [v K] R.
  (* what holds once the local names the object [l], whose length is the term [t] *)
  assert (Name : forall v' a1 h m l t new, fits v' a1 s -> old (next a1) t = true -> h l = value v' t -> (forall q k, refs s q = Some k -> h k = lens s k) ->
    (forall q, In q new -> q <> r /\ forall k, refs s q = Some k -> k <> l) ->
    fits v' (mkst (sints a1) (put (slens a1) r (Some t)) (map (fun w => (r, w)) new ++ unnamed r (apart a1)) (facts a1) (next a1)) (mkrstore (ints s) (set_ (refs s) r (Some l)) h m)).
  { intros v' a1 h m l t new K1 W E Same New. pose proof K1 as [Wf I L A F]. pose proof (proj1 (wf_parts a1) Wf) as (Wi & Wl & Wfa).
    constructor; cbn [sints slens apart facts next refs ints lens made with_lens set_len]; auto.
    - apply wf_parts. cbn. repeat split; auto. apply put_old; assumption.
    - intros q u. rewrite got_put. unfold set_. destruct (Nat.eqb_spec q r) as [-> |]; [intros [= <-]; eauto |].
      intros G. destruct (L q u G) as (k & Rq & Ek). exists k. split; [exact Rq |]. rewrite (Same q k Rq). exact Ek.
    - apply apart_all. intros q w x J. unfold set_. apply in_app_iff in J as [J | J].
      + apply in_map_iff in J as (w' & [= <- <-] & J). destruct (New w' J) as [N D]. rewrite Nat.eqb_refl.
        destruct (Nat.eqb_spec w' r); [contradiction |]. intros [= <-] Rw. exact (D l Rw eq_refl).
      + unfold unnamed in J. apply filter_In in J as [J N]. cbn in N. apply negb_true_iff, orb_false_iff in N as [N1 N2]. rewrite N1, N2.
        eapply apart_one; eassumption. }
  assert (Below : forall q k, refs s q = Some k -> k <> made s) by (intros q k Q; pose proof (refs_made _ Ok q k Q); lia).
  inversion R; subst; cbn [ref_to].
  - pose proof (term_of_gives s Ok (XLen q) v a (lens s l) K ltac:(constructor; assumption)) as G. destruct (term_of a (XLen q)) as [a1 t].
    destruct G as (v1 & K1 & _ & _ & W1 & E1). cbn [fst snd] in *. exists v1. destruct (Nat.eqb_spec r q) as [-> | N].
    + destruct K1 as [Wf I L A F]. assert (Same : forall q', refs (set_ref s q l) q' = refs s q').
      { intros q'. cbn. unfold set_. destruct (Nat.eqb_spec q' q) as [-> |]; congruence. }
      constructor; auto; [intros r t' G; rewrite Same; cbn; auto | intros r q' x; rewrite !Same; apply A].
    + apply (Name v1 a1 (lens s) (made s) l t); auto. intros w J. apply filter_In in J as [_ J]. apply andb_true_iff in J as [N' Ap].
      split; [apply negb_true_iff, Nat.eqb_neq in N'; exact N' |]. intros k Rk ->. eapply (f_apart _ _ _ K1); eassumption.
  - match goal with H : xev s ?n0 ?z |- _ => pose proof (term_of_gives s Ok n0 v a z K H) as G; destruct (term_of a n0) as [a1 t] end.
    destruct G as (v1 & K1 & _ & _ & W1 & E1). cbn [fst snd] in *. exists v1.
    assert (K2 : fits v1 (learn a1 (a_length t)) s) by (apply learn_fits; [exact K1 | apply bounded_true; unfold above, under; lia]).
    apply Name; auto.
    + unfold set_. rewrite Nat.eqb_refl. congruence.
    + intros q k Q. unfold set_. destruct (Nat.eqb_spec k (made s)); [destruct (Below q k Q); assumption | reflexivity].
    + intros w J. apply filter_In in J as [_ J]. split; [apply negb_true_iff, Nat.eqb_neq in J; exact J | intros k Rk; exact (Below w k Rk)].
  - pose proof (lens_ok _ Ok l ltac:(assumption)) as B.
    pose proof (gives_bounded v a s (Some 0) (Some maxlen) (lens s l) K (proj1 B) (proj2 B)) as (v' & K' & _ & _ & W & E).
    change (bounded (Some 0) (Some maxlen)) with a_length in *. destruct (fresh a a_length) as [a1 p]. cbn [fst snd] in *. exists v'.
    apply (Name v' a1 (lens s) (made s) l p []); auto; intros q [].
  - assert (Hn : 0 <= n <= maxlen) by assumption. pose proof (gives_bounded v a s (Some 0) (Some maxlen) n K (proj1 Hn) (proj2 Hn)) as (v' & K' & _ & _ & W & E).
    change (bounded (Some 0) (Some maxlen)) with a_length in *. destruct (fresh a a_length) as [a1 p]. cbn [fst snd] in *. exists v'.
    apply (Name v' a1 _ _ (made s) p []); auto.
    + unfold set_. rewrite Nat.eqb_refl. congruence.
    + intros q k Q. unfold set_. destruct (Nat.eqb_spec k (made s)); [destruct (Below q k Q); assumption | reflexivity].
Qed.

(** The lengths [ls] of the locals from [w] on, where that of the object [l] is [n] now. *)
Definition now_long (v : nat -> Z) (m : nat) (s : rstore) (h : nat -> Z) (w : nat) (ls : list (option lterm)) : Prop :=
  forall i t, got ls i = Some t -> old m t = true /\ exists k, refs s (w + i) = Some k /\ h k = value v t.

Lemma now_long_same v v' m m' s h w ls : now_long v m s h w ls -> same_below m v v' -> (m <= m')%nat -> now_long v' m' s h w ls.
Proof.
  intros H S L i t G. destruct (H i t G) as (O & k & R & E). split; [eapply old_mono; eassumption |]. exists k. split; [exact R |].
  rewrite E. symmetry. eapply old_value; eassumption.
Qed.
Lemma now_long_tail v m s h w x ls : now_long v m s h w (x :: ls) -> now_long v m s h (S w) ls.
Proof. intros H i t G. destruct (H (S i) t G) as (O & k & R & E). split; [exact O |]. exists k. rewrite <- plus_n_Sm in R. auto. Qed.
Lemma now_long_cons v m s h w x ls : (forall t, x = Some t -> old m t = true /\ exists k, refs s w = Some k /\ h k = value v t) ->
  now_long v m s h (S w) ls -> now_long v m s h w (x :: ls).
Proof.
  intros X H [| i] t G; cbn in G.
  - rewrite Nat.add_0_r. auto.
  - destruct (H i t G) as (O & k & R & E). split; [exact O |]. exists k. rewrite <- plus_n_Sm. auto.
Qed.

Lemma others_sound s r l n x y zx zy : refs s r = Some l -> lens s l + zx <= n <= lens s l + zy ->
  forall ls w v a, fits v a s -> old (next a) x = true -> old (next a) y = true -> value v x = zx -> value v y = zy -> now_long v (next a) s (lens s) w ls ->
  let '(a', ls') := others a r x y w ls in
  exists v', fits v' a' s /\ same_below (next a) v v' /\ (next a <= next a')%nat /\ now_long v' (next a') s (set_ (lens s) l n) w ls'.
Proof.
  intros R N. induction ls as [| [t |] ls IH]; intros w v a K Wx Wy Ex Ey H.
  - cbn. exists v. split; [exact K |]. split; [intros ? ?; reflexivity |]. split; [lia |]. intros i u G. unfold got in G. destruct i; discriminate.
  - pose proof (now_long_tail _ _ _ _ _ _ _ H) as T. destruct (H O t eq_refl) as (Wt & k & Rk & Ek). rewrite Nat.add_0_r in Rk.
    (* a new atom for the new length *)
    assert (New : forall f, (forall v' p, value v' x = zx -> value v' y = zy -> value v' t = value v t -> value v' p = set_ (lens s) l n k -> Forall (true_of v') (f p)) ->
      let '(a1, p) := fresh a f in let '(a2, l2) := others a1 r x y (S w) ls in
      exists v', fits v' a2 s /\ same_below (next a) v v' /\ (next a <= next a2)%nat /\ now_long v' (next a2) s (set_ (lens s) l n) w (Some p :: l2)).
    { intros f Fs. pose proof (gives_fresh v a s f (set_ (lens s) l n k) K) as G. destruct (fresh a f) as [a1 p] eqn:Ef.
      assert (p = latom (next a)) as Ep by (unfold fresh in Ef; congruence).
      destruct G as (v1 & K1 & S1 & L1 & W1 & E1).
      { intros v' S E. apply Fs; [rewrite (old_value _ _ _ _ Wx S); exact Ex | rewrite (old_value _ _ _ _ Wy S); exact Ey | apply (old_value _ _ _ _ Wt S) | rewrite latom_value; exact E]. }
      cbn [fst snd] in *.
      specialize (IH (S w) v1 a1 K1 (old_mono _ _ _ L1 Wx) (old_mono _ _ _ L1 Wy)). rewrite (old_value _ _ _ _ Wx S1), (old_value _ _ _ _ Wy S1) in IH.
      specialize (IH Ex Ey (now_long_same _ _ _ _ _ _ _ _ T S1 L1)). destruct (others a1 r x y (S w) ls) as [a2 l2].
      destruct IH as (v2 & K2 & S2 & L2 & T2). exists v2. split; [exact K2 |]. split; [exact (same_trans _ _ _ _ _ S1 S2 L1) |]. split; [lia |].
      apply now_long_cons; [| exact T2]. intros u [= <-]. split; [eapply old_mono; eassumption |]. exists k. split; [exact Rk |].
      rewrite (old_value _ _ _ _ W1 S2). congruence. }
    (* the same, or none *)
    assert (Keep : forall o, (forall u, o = Some u -> u = t /\ k <> l) -> let '(a1, l1) := others a r x y (S w) ls in
      exists v', fits v' a1 s /\ same_below (next a) v v' /\ (next a <= next a1)%nat /\ now_long v' (next a1) s (set_ (lens s) l n) w (o :: l1)).
    { intros o Ho. specialize (IH (S w) v a K Wx Wy Ex Ey T). destruct (others a r x y (S w) ls) as [a1 l1].
      destruct IH as (v1 & K1 & S1 & L1 & T1). exists v1. split; [exact K1 |]. split; [exact S1 |]. split; [exact L1 |].
      apply now_long_cons; [| exact T1]. intros u Eu. destruct (Ho u Eu) as [-> D]. split; [eapply old_mono; eassumption |]. exists k. split; [exact Rk |].
      unfold set_. destruct (Nat.eqb_spec k l); [contradiction |]. rewrite (old_value _ _ _ _ Wt S1). exact Ek. }
    cbn [others]. destruct (are_apart (apart a) r w) eqn:Ap.
    + specialize (Keep (Some t)). destruct (others a r x y (S w) ls) as [a1 l1]. apply Keep. intros u [= <-]. split; [reflexivity |].
      intros ->. exact (f_apart _ _ _ K r w l Ap R Rk).
    + destruct (proves a x) eqn:Px; [| destruct (proves a (lscale (-1) y)) eqn:Py].
      * specialize (New (fun p => [lsub p t; lsub (ladd t y) p])). destruct (fresh a _) as [a1 p]. destruct (others a1 r x y (S w) ls) as [a2 l2]. apply New.
        proven K. vals. intros v' u X Y T' P. unfold set_ in P. destruct (Nat.eqb_spec k l) as [-> |]; each; constructor.
      * specialize (New (fun p => [lsub t p; lsub p (ladd t x)])). destruct (fresh a _) as [a1 p]. destruct (others a1 r x y (S w) ls) as [a2 l2]. apply New.
        proven K. vals. intros v' u X Y T' P. unfold set_ in P. destruct (Nat.eqb_spec k l) as [-> |]; each; constructor.
      * specialize (Keep None). destruct (others a r x y (S w) ls) as [a1 l1]. apply Keep. discriminate.
  - cbn [others]. pose proof (now_long_tail _ _ _ _ _ _ _ H) as T. specialize (IH (S w) v a K Wx Wy Ex Ey T). destruct (others a r x y (S w) ls) as [a1 l1].
    destruct IH as (v1 & K1 & S1 & L1 & T1). exists v1. split; [exact K1 |]. split; [exact S1 |]. split; [exact L1 |]. apply now_long_cons; [discriminate | exact T1].
Qed.

Lemma resized_sound a s r x y l zx zy n : store_ok s -> sat a s -> refs s r = Some l -> xev s x zx -> xev s y zy ->
  lens s l + zx <= n <= lens s l + zy -> 0 <= n <= maxlen -> sat (resized a r x y) (set_len s l n).
Proof.
  intros Ok [v K] R X Y N B. unfold resized.
  pose proof (term_of_gives s Ok (XLen r) v a (lens s l) K ltac:(constructor; exact R)) as G. destruct (term_of a (XLen r)) as [a1 tl].
  destruct G as (v1 & K1 & S1 & L1 & W1 & E1). cbn [fst snd] in *.
  pose proof (two_terms s v1 a1 x y zx zy Ok K1 X Y) as G. destruct (term_of a1 x) as [a2 tx]. destruct (term_of a2 y) as [a3 ty].
  destruct G as (v3 & K3 & S3 & L3 & Wx & Wy & Ex & Ey).
  assert (Wl : old (next a3) tl = true) by (eapply old_mono; eassumption). assert (El : value v3 tl = lens s l) by (rewrite (old_value _ _ _ _ W1 S3); exact E1).
  assert (G : gives v3 a3 s n (if lterm_eqb tx ty then (a3, ladd tl tx) else fresh a3 (fun p => [lsub p (ladd tl tx); lsub (ladd tl ty) p]))).
  { destruct (lterm_eqb tx ty) eqn:Eq.
    - apply lterm_eqb_eq in Eq as <-. apply gives_here; [exact K3 | auto with olds |]. vals. lia.
    - apply gives_fresh; [exact K3 |]. intros v' S E. pose proof (old_value _ _ _ _ Wx S). pose proof (old_value _ _ _ _ Wy S). pose proof (old_value _ _ _ _ Wl S).
      each. constructor. }
  destruct (if lterm_eqb tx ty then _ else _) as [a4 tn]. destruct G as (v4 & K4 & S4 & L4 & Wn & En). cbn [fst snd] in *.
  assert (K4' : fits v4 (learn a4 (a_length tn)) s) by (apply learn_fits; [exact K4 | apply bounded_true; unfold above, under; lia]).
  assert (Now : now_long v4 (next (learn a4 (a_length tn))) s (lens s) 0 (slens a4)).
  { intros i t G. split; [exact (got_old _ _ _ _ (proj1 (proj2 (proj1 (wf_parts a4) (f_wf _ _ _ K4)))) G) | exact (f_lens _ _ _ K4 i t G)]. }
  pose proof (others_sound s r l n tx ty zx zy R N (slens a4) 0 v4 _ K4' (old_mono _ _ _ L4 Wx) (old_mono _ _ _ L4 Wy)) as G.
  rewrite (old_value _ _ _ _ Wx S4), (old_value _ _ _ _ Wy S4) in G. specialize (G Ex Ey Now).
  destruct (others (learn a4 (a_length tn)) r tx ty 0 (slens a4)) as [a5 ls]. destruct G as (v5 & K5 & S5 & L5 & T5). cbn [next learn] in *.
  exists v5. destruct K5 as [Wf I L A F]. pose proof (proj1 (wf_parts a5) Wf) as (Wi & _ & Wfa).
  assert (Wls : forallb (old_opt (next a5)) ls = true).
  { apply forallb_forall. intros [t |] J; [| reflexivity]. destruct (In_nth _ _ None J) as (i & _ & Ei). apply (T5 i t Ei). }
  constructor; cbn [sints slens apart facts next refs ints lens made with_lens set_len]; auto.
  - apply wf_parts. cbn. repeat split; auto. apply put_old; [exact Wls | eapply old_mono; eassumption].
  - intros q t. rewrite got_put. destruct (Nat.eqb_spec q r) as [-> |].
    + intros [= <-]. exists l. split; [exact R |]. unfold set_. rewrite Nat.eqb_refl, (old_value _ _ _ _ Wn S5). congruence.
    + intros G. exact (proj2 (T5 q t G)).
Qed.


(** ** What a run changes *)

(** What the program's own proof gives of a call: what is there stays well formed, the functions [keeps] names change no
    length, and each claim met inside is true or among those not proven of the whole program. *)
Variable open : list nat.
Definition call_keeps (f : nat) (s s' : rstore) : Prop := (made s <= made s')%nat /\ (keeps f = true -> forall l, (l < made s)%nat -> lens s' l = lens s l).
Definition call_right (s' : rstore) (t : trace) : Prop := store_ok s' /\ (forall n b, In (n, b) t -> In n open \/ b = true).
Hypothesis calls_keep : forall f s o s' t, calls f s o s' t -> call_keeps f s s'.
Hypothesis calls_right : forall f s o s' t, calls f s o s' t -> store_ok s -> call_right s' t.

Lemma entered_ok s : store_ok s -> store_ok (entered s).
Proof. intros [R L]. constructor; cbn; [discriminate | exact L]. Qed.
Lemma returned_ok s s' : store_ok s -> store_ok s' -> (made s <= made s')%nat -> store_ok (returned s s').
Proof. intros [R _] [_ L] M. constructor; cbn; [| exact L]. intros r l Q. specialize (R r l Q). lia. Qed.

Lemma set_ok s l n : store_ok s -> 0 <= n <= maxlen -> store_ok (set_len s l n).
Proof.
  intros [R L] N. constructor; cbn; [exact R |]. intros k K. unfold set_. destruct (Nat.eqb k l); [exact N | auto].
Qed.
Lemma ref_ok s r l : store_ok s -> (l < made s)%nat -> store_ok (set_ref s r l).
Proof.
  intros [R L] N. constructor; cbn; [| exact L]. intros q k. unfold set_. destruct (Nat.eqb q r); [intros [= <-]; exact N | apply R].
Qed.
Lemma new_ok s r n : store_ok s -> 0 <= n <= maxlen -> store_ok (new_ref s r n).
Proof.
  intros [R L] N. constructor; cbn.
  - intros q k. unfold set_. destruct (Nat.eqb q r); [intros [= <-]; lia |]. intros Q. pose proof (R q k Q). lia.
  - intros k K. unfold set_. destruct (Nat.eqb_spec k (made s)); [exact N | apply L; lia].
Qed.

Lemma run_ok : (forall x s o s' t, rrun x s o s' t -> store_ok s -> store_ok s') /\ (forall c s b s' t, rcrun c s b s' t -> store_ok s -> store_ok s') /\
  (forall h o o1 s o2 s' t, between h o o1 s o2 s' t -> store_ok s -> store_ok s').
Proof.
  apply rrun_all; intros; auto 6 using set_ok, new_ok.
  - match goal with H : store_ok _ |- _ => destruct H as [R L]; constructor; assumption end.
  - apply ref_ok; [assumption |]. eapply refs_made; eassumption.
  - apply ref_ok; assumption.
  - match goal with H : store_ok _ |- _ => destruct H as [R L] end. constructor; cbn; [| assumption]. intros r k Q. pose proof (R r k Q). lia.
  - match goal with C : calls _ _ _ _ _ |- _ => destruct (calls_right _ _ _ _ _ C) as [K _]; [apply entered_ok; assumption |]; destruct (calls_keep _ _ _ _ _ C) as [M _] end. apply returned_ok; assumption.
Qed.

(** Outside of what [c] names nothing changed. *)
Record kept (c : changes) (s s' : rstore) : Prop := mkkept {
  k_ints : forall i, mem i (cints c) = false -> ints s' i = ints s i;
  k_refs : forall r, mem r (crefs c) = false -> refs s' r = refs s r;
  k_lens : clens c = false -> forall l, (l < made s)%nat -> lens s' l = lens s l;
  k_made : (made s <= made s')%nat }.

Lemma mem_app i a b : mem i (a ++ b) = mem i a || mem i b.
Proof. apply existsb_app. Qed.
Lemma kept_refl c s : kept c s s.
Proof. constructor; auto. Qed.
Lemma kept_trans c s s1 s2 : kept c s s1 -> kept c s1 s2 -> kept c s s2.
Proof.
  intros [I R L M] [I' R' L' M']. constructor; [| | | lia].
  - intros i H. rewrite I', I; auto.
  - intros r H. rewrite R', R; auto.
  - intros H l K. rewrite L', L; auto. lia.
Qed.
Lemma kept_l c d s s' : kept c s s' -> kept (and_ c d) s s'.
Proof.
  intros [I R L M]. constructor; cbn [and_ cints crefs clens]; auto.
  - intros i H. rewrite mem_app in H. apply orb_false_iff in H as [H _]. auto.
  - intros i H. rewrite mem_app in H. apply orb_false_iff in H as [H _]. auto.
  - intros H. apply orb_false_iff in H as [H _]. auto.
Qed.
Lemma kept_r c d s s' : kept d s s' -> kept (and_ c d) s s'.
Proof.
  intros [I R L M]. constructor; cbn [and_ cints crefs clens]; auto.
  - intros i H. rewrite mem_app in H. apply orb_false_iff in H as [_ H]. auto.
  - intros i H. rewrite mem_app in H. apply orb_false_iff in H as [_ H]. auto.
  - intros H. apply orb_false_iff in H as [_ H]. auto.
Qed.
Create HintDb kept.
Hint Resolve kept_refl kept_l kept_r : kept.

Lemma run_kept : (forall x s o s' t, rrun x s o s' t -> kept (changed x) s s') /\ (forall c s b s' t, rcrun c s b s' t -> kept (cchanged c) s s') /\
  (forall h o o1 s o2 s' t, between h o o1 s o2 s' t -> kept (and_ (changed h) (changed o)) s s').
Proof.
  apply rrun_all; intros; cbn [changed cchanged]; auto 6 with kept;
    try (match goal with t : bool |- _ => destruct t end); try solve [eauto 8 using kept_trans with kept].
  - constructor; cbn; auto. intros j Hj. unfold set_. apply orb_false_iff in Hj as [Hj _]. rewrite Hj. reflexivity.
  - constructor; cbn; auto. intros j Hj. unfold set_. apply orb_false_iff in Hj as [Hj _]. rewrite Hj. reflexivity.
  - constructor; cbn; auto; [| intros _ l K; unfold set_; destruct (Nat.eqb_spec l (made s)); [lia | reflexivity]].
    intros j Hj. unfold set_. apply orb_false_iff in Hj as [Hj _]. rewrite Hj. reflexivity.
  - constructor; cbn; auto. intros j Hj. unfold set_. apply orb_false_iff in Hj as [Hj _]. rewrite Hj. reflexivity.
  - constructor; cbn; auto; [| intros _ l K; unfold set_; destruct (Nat.eqb_spec l (made s)); [lia | reflexivity]].
    intros j Hj. unfold set_. apply orb_false_iff in Hj as [Hj _]. rewrite Hj. reflexivity.
  - constructor; cbn; auto. discriminate.
  - constructor; cbn; auto. discriminate.
  - match goal with C : calls _ _ _ _ _ |- _ => destruct (calls_keep _ _ _ _ _ C) as [M L] end.
    constructor; cbn; auto. intros K. apply negb_false_iff in K. exact (L K).
Qed.

Lemma got_without l i ts : forall w, got (without l w ts) i = if mem (w + i) l then None else got ts i.
Proof.
  unfold got. revert i. induction ts as [| t ts IH]; intros i w; cbn.
  - destruct i; destruct (mem _ l); reflexivity.
  - destruct i as [| i]; cbn; [rewrite Nat.add_0_r; reflexivity |]. rewrite IH, <- plus_n_Sm. reflexivity.
Qed.
Lemma without_old n l ts : forall w, forallb (old_opt n) ts = true -> forallb (old_opt n) (without l w ts) = true.
Proof.
  induction ts as [| t ts IH]; intros w H; [reflexivity |]. cbn in *. apply andb_true_iff in H as [T H]. rewrite (IH _ H).
  destruct (mem w l); [reflexivity |]. rewrite T. reflexivity.
Qed.

Lemma forget_sat a c s s' : store_ok s -> sat a s -> kept c s s' -> sat (forget a c) s'.
Proof.
  intros Ok [v [W I L A F]] [Ki Kr Kl Km]. exists v. pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf). constructor; cbn [forget sints slens apart facts]; auto.
  - apply wf_parts. cbn. repeat split; [apply without_old, Wi | destruct (clens c); [reflexivity | apply without_old, Wl] | exact Wf].
  - intros i t G. rewrite got_without in G. cbn in G. destruct (mem i (cints c)) eqn:M; [discriminate |]. rewrite (Ki i M). auto.
  - intros r t G. destruct (clens c) eqn:C; [unfold got in G; destruct r; discriminate |].
    rewrite got_without in G. cbn in G. destruct (mem r (crefs c)) eqn:M; [discriminate |]. destruct (L r t G) as (l & R & E).
    exists l. rewrite (Kr r M). split; [exact R |]. rewrite (Kl eq_refl l (refs_made _ Ok r l R)). exact E.
  - apply apart_all. intros r q x J. apply filter_In in J as [J N]. cbn in N. apply negb_true_iff, orb_false_iff in N as [N1 N2].
    rewrite (Kr r N1), (Kr q N2). apply A, are_apart_in. auto.
Qed.

(** ** Soundness *)

Definition covers (r : after_) (o : rout) (s : rstore) : Prop :=
  match o with
  | Ends => exists a, normal r = Some a /\ sat a s
  | Leaves XBreak => exists a, In a (breaks r) /\ sat a s
  | Leaves XContinue => exists a, In a (conts r) /\ sat a s
  | Leaves _ => True
  end.
Definition ccovers (u : tested) (b : option bool) (s : rstore) : Prop :=
  match b with
  | Some true => exists a, yes u = Some a /\ sat a s
  | Some false => exists a, no u = Some a /\ sat a s
  | None => True
  end.

(** Each claim met is true, or it is among [fl], or among the program's in a function called. *)
Definition honest (t : trace) (fl : list nat) : Prop := forall n b, In (n, b) t -> In n fl \/ In n open \/ b = true.

Lemma honest_nil fl : honest [] fl. Proof. intros n b []. Qed.
Lemma honest_app t1 t2 fl : honest t1 fl -> honest t2 fl -> honest (t1 ++ t2) fl.
Proof. intros A B n b I. apply in_app_iff in I as [I | I]; auto. Qed.
Lemma honest_more t f1 f2 : honest t f1 -> incl f1 f2 -> honest t f2.
Proof. intros A I n b J. destruct (A n b J); auto. Qed.

(** A loop walked from [h] at its head. *)
Definition loop_shape (h : st) (c : rcnd) (b : rstm) (r : after_) : Prop :=
  exists t u, cwalk h c = Some t /\ from (yes t) (fun a => walk a b) = Some u /\
    (forall e s, In e (listed (normal u) ++ conts u) -> sat e s -> sat h s) /\
    r = mkafter (joins (listed (no t) ++ breaks u)) [] [] (cfailed t ++ failed u).

Definition shape (a : st) (x : rstm) (r : after_) : Prop :=
  match x with
  | TLoop c b => exists h, (forall s, sat a s -> sat h s) /\ loop_shape h c b r
  | _ => walk a x = Some r
  end.

Lemma walk_shape a x r : walk a x = Some r -> shape a x r.
Proof.
  destruct x; try (intros E; exact E). cbn [walk shape]. generalize (guess Or a c x). generalize rounds.
  intros n. induction n as [| n IH]; intros [h l] E; cbn [fst snd] in E.
  - destruct (enter a h l) eqn:En; [| discriminate]. destruct (cwalk h c) as [t |] eqn:Ec; [| discriminate].
    destruct (from (yes t) (fun a1 => walk a1 x)) as [u |] eqn:Eu; [| discriminate]. destruct (forallb _ _) eqn:Ef; [| discriminate]. injection E as <-.
    exists h. split; [intros s; exact (enter_sound _ _ _ s En) |]. exists t, u. repeat split; auto.
    intros e s I. rewrite forallb_forall in Ef. exact (enter_sound _ _ _ s (Ef e I)).
  - destruct (enter a h l) eqn:En; [| exact (IH _ E)]. destruct (cwalk h c) as [t |] eqn:Ec; [| discriminate].
    destruct (from (yes t) (fun a1 => walk a1 x)) as [u |] eqn:Eu; [| discriminate]. destruct (forallb _ _) eqn:Ef; [| exact (IH _ E)]. injection E as <-.
    exists h. split; [intros s; exact (enter_sound _ _ _ s En) |]. exists t, u. repeat split; auto.
    intros e s I. rewrite forallb_forall in Ef. exact (enter_sound _ _ _ s (Ef e I)).
Qed.

Lemma from_some a (w : st -> option after_) r x : from a w = Some r -> a = Some x -> w x = Some r.
Proof. intros E ->. exact E. Qed.
Lemma in_listed a x : a = Some x -> In x (listed a). Proof. intros ->. left. reflexivity. Qed.

(** What holds after the body, the handlers and the [else] of a [try]. *)
Definition middle (rb ro rh : after_) : after_ :=
  mkafter (joins (listed (normal ro) ++ listed (normal rh))) (breaks rb ++ breaks ro ++ breaks rh) (conts rb ++ conts ro ++ conts rh)
          (failed rb ++ failed ro ++ failed rh).

Ltac sides := repeat (rewrite ?in_app_iff; auto).

Definition stm_right (x : rstm) (s : rstore) (o : rout) (s' : rstore) (t : trace) : Prop :=
  forall a r, store_ok s -> sat a s -> shape a x r -> covers r o s' /\ honest t (failed r).
Definition cnd_right (c : rcnd) (s : rstore) (b : option bool) (s' : rstore) (t : trace) : Prop :=
  forall a u, store_ok s -> sat a s -> cwalk a c = Some u -> ccovers u b s' /\ honest t (cfailed u).
Definition between_right (h o : rstm) (o1 : rout) (s : rstore) (o2 : rout) (s' : rstore) (t : trace) : Prop :=
  forall ah rb ro rh, store_ok s -> covers rb o1 s -> (o1 = Leaves XRaise -> sat ah s) -> walk ah h = Some rh -> from (normal rb) (fun a => walk a o) = Some ro ->
    covers (middle rb ro rh) o2 s' /\ honest t (failed ro ++ failed rh).

Lemma some_eq {A} (x y : A) : Some x = Some y -> x = y. Proof. congruence. Qed.

Lemma all_right : (forall x s o s' t, rrun x s o s' t -> stm_right x s o s' t) /\ (forall c s b s' t, rcrun c s b s' t -> cnd_right c s b s' t) /\
  (forall h o o1 s o2 s' t, between h o o1 s o2 s' t -> between_right h o o1 s o2 s' t).
Proof.
  assert (OkS := proj1 run_ok). assert (OkC := proj1 (proj2 run_ok)).
  apply rrun_all; unfold stm_right, cnd_right, between_right.
  - intros s a r Ok K E. injection E as <-. split; [cbn; eauto | apply honest_nil].
  - intros x s At a r Ok K E. split; [exact I | apply honest_nil].
  - intros i e z s X a r Ok [v K] E. cbn in E. pose proof (term_of_gives s Ok e v a z K X) as G. destruct (term_of a e) as [a1 t]. injection E as <-.
    destruct G as (v1 & K1 & _ & _ & W1 & E1). cbn [fst snd] in *. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |]. exists v1.
    apply (put_int v1 a1 s); try assumption; try reflexivity; cbn; unfold set_; [rewrite Nat.eqb_refl; congruence |].
    intros j N. destruct (Nat.eqb_spec j i); [contradiction | reflexivity].
  - intros r q l s Q a r0 Ok K E. cbn [shape walk] in E. apply some_eq in E as <-. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |]. eapply ref_to_sound; [exact Ok | exact K | constructor; assumption].
  - intros r e n s X N a r0 Ok K E. cbn [shape walk] in E. apply some_eq in E as <-. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |]. eapply ref_to_sound; [exact Ok | exact K | constructor; assumption].
  - intros r l s L a r0 Ok K E. cbn [shape walk] in E. apply some_eq in E as <-. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |]. eapply ref_to_sound; [exact Ok | exact K | constructor; assumption].
  - intros r n s N a r0 Ok K E. cbn [shape walk] in E. apply some_eq in E as <-. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |]. eapply ref_to_sound; [exact Ok | exact K | constructor; assumption].
  - intros r x y l zx zy n s R X Y N B a r0 Ok K E. cbn [shape walk] in E. apply some_eq in E as <-. split; [| apply honest_nil]. cbn [covers normal]. eexists. split; [reflexivity |].
    eapply resized_sound; eassumption.
  - intros s h m o M L [-> | ->] a r Ok [v K] E; injection E as <-; (split; [| apply honest_nil]); [| exact I]. cbn. eexists. split; [reflexivity |].
    exists v. destruct K as [W I Le A F]. pose proof (proj1 (wf_parts a) W) as (Wi & _ & Wf). constructor; cbn [with_lens sints slens apart facts]; auto.
    + apply wf_parts. cbn. auto.
    + intros r t G. unfold got in G. destruct r; discriminate.
  - (* a call *)
    intros f s o s1 o1 t C B a r Ok [v K] E. cbn in E. injection E as <-. destruct (calls_right _ _ _ _ _ C (entered_ok s Ok)) as [_ H]. destruct (calls_keep _ _ _ _ _ C) as [M L].
    split; [| intros n b I; right; exact (H n b I)]. destruct B; [| | exact I]; cbn; eexists; (split; [reflexivity |]); exists v;
      destruct K as [W Ii Le A F]; pose proof (proj1 (wf_parts a) W) as (Wi & Wl & Wf); destruct (keeps f) eqn:Kf; constructor; cbn [with_lens sints slens apart facts returned ints refs lens]; auto;
      try (apply wf_parts; cbn; auto; fail); try (intros r t' G; unfold got in G; destruct r; discriminate);
      intros r t' G; destruct (Le r t' G) as (l & Q & Eq); exists l; (split; [exact Q |]); rewrite (L eq_refl l (refs_made _ Ok r l Q)); exact Eq.
  - intros n c b s C a r Ok K E. cbn in E. pose proof (sure_sound a s c b Ok K C) as [K1 P]. destruct (sure a c) as [a1 q]. injection E as <-. cbn [fst snd] in *.
    split; [cbn; eauto |]. intros n' b' [[= <- <-] | []]. destruct q; [auto | left; left; reflexivity].
  - (* one after the other *)
    intros x y s s1 o s2 t1 t2 R1 IH1 R2 IH2 a r Ok K E. cbn [shape walk] in E. destruct (walk a x) as [r1 |] eqn:E1; [| discriminate].
    destruct (from (normal r1) (fun a1 => walk a1 y)) as [r2 |] eqn:E2; [| discriminate]. injection E as <-.
    destruct (IH1 a r1 Ok K (walk_shape _ _ _ E1)) as [(a1 & N1 & K1) H1]. pose proof (from_some _ _ _ _ E2 N1) as E2'.
    destruct (IH2 a1 r2 (OkS _ _ _ _ _ R1 Ok) K1 (walk_shape _ _ _ E2')) as [C2 H2]. split.
    + destruct o as [| []]; cbn in C2 |- *; try exact I; [exact C2 | |]; destruct C2 as (a2 & J & K2); exists a2; sides.
    + cbn. apply honest_app; [eapply honest_more; [exact H1 |] | eapply honest_more; [exact H2 |]]; auto with datatypes.
  - intros x y s z s1 t1 R1 IH1 a r Ok K E. cbn [shape walk] in E. destruct (walk a x) as [r1 |] eqn:E1; [| discriminate].
    destruct (from (normal r1) (fun a1 => walk a1 y)) as [r2 |] eqn:E2; [| discriminate]. injection E as <-.
    destruct (IH1 a r1 Ok K (walk_shape _ _ _ E1)) as [C1 H1]. split.
    + destruct z; cbn in C1 |- *; try exact I; destruct C1 as (a1 & J & K1); exists a1; sides.
    + cbn. eapply honest_more; [exact H1 | auto with datatypes].
  - (* if *)
    intros c t x y s s1 o s2 t1 t2 Rc IHc R IH a r Ok K E. cbn [shape walk] in E. destruct (cwalk a c) as [u |] eqn:Ec; [| discriminate].
    destruct (from (yes u) (fun a1 => walk a1 x)) as [r1 |] eqn:E1; [| discriminate].
    destruct (from (no u) (fun a1 => walk a1 y)) as [r2 |] eqn:E2; [| discriminate]. injection E as <-.
    destruct (IHc a u Ok K Ec) as [Cc Hc]. pose proof (OkC _ _ _ _ _ Rc Ok) as Ok1. destruct t; cbn in Cc; destruct Cc as (a1 & N1 & K1).
    + destruct (IH a1 r1 Ok1 K1 (walk_shape _ _ _ (from_some _ _ _ _ E1 N1))) as [C H]. split.
      * destruct o as [| []]; cbn in C |- *; try exact I; destruct C as (a2 & J & K2); [apply joins_sound with (a := a2); [apply in_app_iff; left; apply in_listed, J | exact K2] | |];
          exists a2; sides.
      * cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact H |]]; intros q; sides.
    + destruct (IH a1 r2 Ok1 K1 (walk_shape _ _ _ (from_some _ _ _ _ E2 N1))) as [C H]. split.
      * destruct o as [| []]; cbn in C |- *; try exact I; destruct C as (a2 & J & K2); [apply joins_sound with (a := a2); [apply in_app_iff; right; apply in_listed, J | exact K2] | |];
          exists a2; sides.
      * cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact H |]]; intros q; sides.
  - intros c x y s s1 t1 Rc IHc a r Ok K E. cbn [shape walk] in E. destruct (cwalk a c) as [u |] eqn:Ec; [| discriminate].
    destruct (from (yes u) (fun a1 => walk a1 x)) as [r1 |] eqn:E1; [| discriminate].
    destruct (from (no u) (fun a1 => walk a1 y)) as [r2 |] eqn:E2; [| discriminate]. injection E as <-.
    destruct (IHc a u Ok K Ec) as [_ Hc]. split; [exact I |]. cbn. eapply honest_more; [exact Hc | auto with datatypes].
  - (* loops: the walk is the one from the head *)
    intros c x s s1 t1 Rc IHc a r Ok K (h & En & u & w & Ec & Eb & Back & ->). destruct (IHc h u Ok (En s K) Ec) as [(a1 & N1 & K1) Hc]. split.
    + cbn. apply joins_sound with (a := a1); [apply in_app_iff; left; apply in_listed, N1 | exact K1].
    + cbn. eapply honest_more; [exact Hc | auto with datatypes].
  - intros c x s s1 t1 Rc IHc a r Ok K (h & En & u & w & Ec & Eb & Back & ->). destruct (IHc h u Ok (En s K) Ec) as [_ Hc]. split; [exact I |].
    cbn. eapply honest_more; [exact Hc | auto with datatypes].
  - intros c x s s1 o1 s2 o s3 t1 t2 t3 Rc IHc Rx IHx Eo Rl IHl a r Ok K (h & En & u & w & Ec & Eb & Back & Er).
    destruct (IHc h u Ok (En s K) Ec) as [(a1 & N1 & K1) Hc]. pose proof (OkC _ _ _ _ _ Rc Ok) as Ok1.
    destruct (IHx a1 w Ok1 K1 (walk_shape _ _ _ (from_some _ _ _ _ Eb N1))) as [Cx Hx]. pose proof (OkS _ _ _ _ _ Rx Ok1) as Ok2.
    assert (K2 : sat h s2).
    { destruct Eo as [-> | ->]; cbn in Cx; destruct Cx as (a2 & J & K2); apply (Back a2 s2); auto; apply in_app_iff; [left; apply in_listed, J | right; exact J]. }
    destruct (IHl h r Ok2 K2) as [Cl Hl]; [exists h; split; [auto | exists u, w; auto] |]. split; [exact Cl |].
    subst r. cbn in Hl |- *. apply honest_app; [eapply honest_more; [exact Hc | auto with datatypes] |].
    apply honest_app; [eapply honest_more; [exact Hx | auto with datatypes] | exact Hl].
  - intros c x s s1 s2 t1 t2 Rc IHc Rx IHx a r Ok K (h & En & u & w & Ec & Eb & Back & ->).
    destruct (IHc h u Ok (En s K) Ec) as [(a1 & N1 & K1) Hc]. pose proof (OkC _ _ _ _ _ Rc Ok) as Ok1.
    destruct (IHx a1 w Ok1 K1 (walk_shape _ _ _ (from_some _ _ _ _ Eb N1))) as [(a2 & J & K2) Hx]. split.
    + cbn. apply joins_sound with (a := a2); [apply in_app_iff; right; exact J | exact K2].
    + cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact Hx |]]; auto with datatypes.
  - intros c x s s1 z s2 t1 t2 Rc IHc Rx IHx Ez a r Ok K (h & En & u & w & Ec & Eb & Back & ->).
    destruct (IHc h u Ok (En s K) Ec) as [(a1 & N1 & K1) Hc]. pose proof (OkC _ _ _ _ _ Rc Ok) as Ok1.
    destruct (IHx a1 w Ok1 K1 (walk_shape _ _ _ (from_some _ _ _ _ Eb N1))) as [_ Hx]. split; [destruct Ez as [-> | ->]; exact I |].
    cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact Hx |]]; auto with datatypes.
  - (* try *)
    intros b h o f s o1 s1 o2 s2 o3 s3 t1 t2 t3 Rb IHb Rm IHm Rf IHf a r Ok K E. cbn [shape walk] in E.
    destruct (walk a b) as [rb |] eqn:Eb; [| discriminate]. destruct (walk (forget a (changed b)) h) as [rh |] eqn:Eh; [| discriminate].
    destruct (from (normal rb) (fun a1 => walk a1 o)) as [ro |] eqn:Eo; [| discriminate].
    destruct (IHb a rb Ok K (walk_shape _ _ _ Eb)) as [Cb Hb]. pose proof (OkS _ _ _ _ _ Rb Ok) as Ok1. pose proof (proj1 run_kept _ _ _ _ _ Rb) as Kb.
    destruct (IHm (forget a (changed b)) rb ro rh Ok1 Cb (fun _ => forget_sat _ _ _ _ Ok K Kb) Eh Eo) as [Cm Hm].
    pose proof (proj2 (proj2 run_ok) _ _ _ _ _ _ _ Rm Ok1) as Ok2. pose proof (proj2 (proj2 run_kept) _ _ _ _ _ _ _ Rm) as Km.
    fold (middle rb ro rh) in E. destruct (is_skip f) eqn:Sk.
    + destruct f; try discriminate. injection E as <-. inversion Rf; subst; [| discriminate]. split; [exact Cm |].
      rewrite app_nil_r. cbn. apply honest_app; [eapply honest_more; [exact Hb |] | eapply honest_more; [exact Hm |]]; auto with datatypes.
    + destruct (walk _ f) as [rf |] eqn:Ef; [| discriminate]. injection E as <-.
      assert (K2 : sat (forget a (and_ (changed b) (and_ (changed h) (changed o)))) s2).
      { eapply forget_sat; [exact Ok | exact K |]. eapply kept_trans; [apply kept_l, Kb | apply kept_r, Km]. }
      destruct (IHf _ rf Ok2 K2 (walk_shape _ _ _ Ef)) as [Cf Hf]. split.
      * destruct o3 as [| x3].
        { (* the [finally] ends: the way out is the one before it *)
          destruct Cf as (a3 & N3 & K3). unfold through. destruct o2 as [| []]; cbn in Cm |- *; try exact I; destruct Cm as (am & Jm & _).
          - rewrite Jm. eauto.
          - exists a3. split; [| exact K3]. apply in_app_iff. left. destruct (breaks rb ++ breaks ro ++ breaks rh); [destruct Jm | apply in_listed, N3].
          - exists a3. split; [| exact K3]. apply in_app_iff. left. destruct (conts rb ++ conts ro ++ conts rh); [destruct Jm | apply in_listed, N3]. }
        { destruct x3; cbn in Cf |- *; try exact I; destruct Cf as (a3 & J3 & K3); exists a3; (split; [apply in_app_iff; right; exact J3 | exact K3]). }
      * cbn. apply honest_app; [eapply honest_more; [exact Hb |] | apply honest_app; [eapply honest_more; [exact Hm |] | eapply honest_more; [exact Hf |]]];
          intros q; rewrite !in_app_iff; tauto.
  - intros x s a r Ok K E. injection E as <-. split; [| apply honest_nil]. destruct x; cbn; eauto.
  - (* tests *)
    intros o x y zx zy s X Y a u Ok [v K] E. cbn in E. pose proof (two_terms s v a x y zx zy Ok K X Y) as G.
    destruct (term_of a x) as [a1 tx]. destruct (term_of a1 y) as [a2 ty]. injection E as <-. destruct G as (v2 & K2 & _ & _ & _ & _ & <- & <-).
    split; [| apply honest_nil]. destruct (compare o _ _) eqn:C; cbn.
    + exact (when_sound v2 a2 s o tx ty K2 C).
    + apply (when_sound v2 a2 s (opposite o) tx ty K2). rewrite opposite_compare, C. reflexivity.
  - intros o x y s a u Ok K E. split; [exact I | apply honest_nil].
  - intros [[] |] s a u Ok K E; injection E as <-; (split; [cbn; eauto | apply honest_nil]).
  - intros c t s s1 t1 Rc IH a u Ok K E. cbn in E. destruct (cwalk a c) as [w |] eqn:Ec; [| discriminate]. injection E as <-.
    destruct (IH a w Ok K Ec) as [C H]. split; [| exact H]. destruct t as [[] |]; exact C.
  - intros c d t s s1 s2 t1 t2 Rc IHc Rd IHd a u Ok K E. cbn in E. destruct (cwalk a c) as [w |] eqn:Ec; [| discriminate].
    destruct (cfrom (yes w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHc a w Ok K Ec) as [(a1 & N1 & K1) Hc].
    rewrite N1 in Ed. destruct (IHd a1 z (OkC _ _ _ _ _ Rc Ok) K1 Ed) as [Cd Hd]. split.
    + destruct t as [[] |]; cbn in Cd |- *; try exact I; [exact Cd |]. destruct Cd as (a2 & N2 & K2).
      apply joins_sound with (a := a2); [apply in_app_iff; right; apply in_listed, N2 | exact K2].
    + cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact Hd |]]; auto with datatypes.
  - intros c d t s s1 t1 Rc IHc Nt a u Ok K E. cbn in E. destruct (cwalk a c) as [w |] eqn:Ec; [| discriminate].
    destruct (cfrom (yes w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHc a w Ok K Ec) as [C Hc]. split.
    + destruct t as [[] |]; cbn in C |- *; try exact I; [congruence |]. destruct C as (a2 & N2 & K2).
      apply joins_sound with (a := a2); [apply in_app_iff; left; apply in_listed, N2 | exact K2].
    + cbn. eapply honest_more; [exact Hc | auto with datatypes].
  - intros c d t s s1 s2 t1 t2 Rc IHc Rd IHd a u Ok K E. cbn in E. destruct (cwalk a c) as [w |] eqn:Ec; [| discriminate].
    destruct (cfrom (no w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHc a w Ok K Ec) as [(a1 & N1 & K1) Hc].
    rewrite N1 in Ed. destruct (IHd a1 z (OkC _ _ _ _ _ Rc Ok) K1 Ed) as [Cd Hd]. split.
    + destruct t as [[] |]; cbn in Cd |- *; try exact I; [| exact Cd]. destruct Cd as (a2 & N2 & K2).
      apply joins_sound with (a := a2); [apply in_app_iff; right; apply in_listed, N2 | exact K2].
    + cbn. apply honest_app; [eapply honest_more; [exact Hc |] | eapply honest_more; [exact Hd |]]; auto with datatypes.
  - intros c d t s s1 t1 Rc IHc Nt a u Ok K E. cbn in E. destruct (cwalk a c) as [w |] eqn:Ec; [| discriminate].
    destruct (cfrom (no w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHc a w Ok K Ec) as [C Hc]. split.
    + destruct t as [[] |]; cbn in C |- *; try exact I; [| congruence]. destruct C as (a2 & N2 & K2).
      apply joins_sound with (a := a2); [apply in_app_iff; left; apply in_listed, N2 | exact K2].
    + cbn. eapply honest_more; [exact Hc | auto with datatypes].
  - intros x c t s s1 s2 t1 t2 Rx IHx Rc IHc a u Ok K E. cbn in E. destruct (walk a x) as [w |] eqn:Ex; [| discriminate].
    destruct (cfrom (normal w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHx a w Ok K (walk_shape _ _ _ Ex)) as [(a1 & N1 & K1) Hx].
    rewrite N1 in Ed. destruct (IHc a1 z (OkS _ _ _ _ _ Rx Ok) K1 Ed) as [Cc Hc]. split; [destruct t as [[] |]; exact Cc |].
    cbn. apply honest_app; [eapply honest_more; [exact Hx |] | eapply honest_more; [exact Hc |]]; auto with datatypes.
  - intros x c s s1 t1 Rx IHx a u Ok K E. cbn in E. destruct (walk a x) as [w |] eqn:Ex; [| discriminate].
    destruct (cfrom (normal w) _) as [z |] eqn:Ed; [| discriminate]. injection E as <-. destruct (IHx a w Ok K (walk_shape _ _ _ Ex)) as [_ Hx].
    split; [exact I |]. cbn. eapply honest_more; [exact Hx | auto with datatypes].
  - (* the else, a handler, or nothing *)
    intros h o s o2 s2 t R IH ah rb ro rh Ok (a1 & N1 & K1) _ Eh Eo. destruct (IH a1 ro Ok K1 (walk_shape _ _ _ (from_some _ _ _ _ Eo N1))) as [C H]. split.
    + destruct o2 as [| []]; cbn in C |- *; try exact I; destruct C as (a2 & J & K2);
        [apply joins_sound with (a := a2); [apply in_app_iff; left; apply in_listed, J | exact K2] | |]; exists a2; rewrite !in_app_iff; auto.
    + eapply honest_more; [exact H | auto with datatypes].
  - intros h o s o2 s2 t R IH ah rb ro rh Ok _ Kh Eh Eo. destruct (IH ah rh Ok (Kh eq_refl) (walk_shape _ _ _ Eh)) as [C H]. split.
    + destruct o2 as [| []]; cbn in C |- *; try exact I; destruct C as (a2 & J & K2);
        [apply joins_sound with (a := a2); [apply in_app_iff; right; apply in_listed, J | exact K2] | |]; exists a2; rewrite !in_app_iff; auto.
    + eapply honest_more; [exact H | auto with datatypes].
  - intros h o x s ah rb ro rh Ok C _ Eh Eo. split; [| apply honest_nil].
    destruct x; cbn in C |- *; try exact I; destruct C as (a2 & J & K2); exists a2; rewrite !in_app_iff; auto.
Qed.

(** A claim met is one written in the function, or is right as the calls' are. *)
Fixpoint claims (s : rstm) : list nat :=
  match s with
  | TClaim n _ => [n]
  | TSkip | TInt _ _ | TRef _ _ | TLen _ _ _ | THavoc | TCall _ | TExit _ => []
  | TSeq a b => claims a ++ claims b
  | TIf c a b => cclaims c ++ claims a ++ claims b
  | TLoop c a => cclaims c ++ claims a
  | TTry b h o f => claims b ++ (claims h ++ claims o) ++ claims f
  end
with cclaims (c : rcnd) : list nat :=
  match c with
  | DCmp _ _ _ | DAny => []
  | DNot c => cclaims c
  | DAnd c d | DOr c d => cclaims c ++ cclaims d
  | DDo s c => claims s ++ cclaims c
  end.

Lemma run_claims : (forall x s o s' t, rrun x s o s' t -> store_ok s -> honest t (claims x)) /\ (forall c s b s' t, rcrun c s b s' t -> store_ok s -> honest t (cclaims c)) /\
  (forall h o o1 s o2 s' t, between h o o1 s o2 s' t -> store_ok s -> honest t (claims h ++ claims o)).
Proof.
  assert (OkS := proj1 run_ok). assert (OkC := proj1 (proj2 run_ok)). assert (OkB := proj2 (proj2 run_ok)).
  apply rrun_all; intros; cbn [claims cclaims]; try apply honest_nil;
    try (match goal with t : bool |- _ => destruct t end); cbn [claims cclaims] in *; cbv iota in *;
    repeat match goal with
    | H : store_ok ?s -> honest _ _, K : store_ok ?s |- _ => specialize (H K)
    | H : rrun _ ?s _ _ _, K : store_ok ?s |- _ => apply OkS in H; [| exact K]
    | H : rcrun _ ?s _ _ _, K : store_ok ?s |- _ => apply OkC in H; [| exact K]
    | H : between _ _ _ ?s _ _ _, K : store_ok ?s |- _ => apply OkB in H; [| exact K]
    end;
    try solve [repeat apply honest_app; (eapply honest_more; [eassumption |]); intros q; rewrite ?in_app_iff; tauto].
  - (* a call *)
    intros n b I. right. match goal with H : calls _ _ _ _ _ |- _ => destruct (calls_right _ _ _ _ _ H) as [_ Hc]; [apply entered_ok; assumption |] end. exact (Hc n b I).
  - intros n' b' [[= <- <-] | []]. left. left. reflexivity.
  - intros n' b' [[= <- <-] | []]. left. left. reflexivity.
Qed.

(** Each claim the run comes to is true, but for those the walk names and those of the functions it calls. Of the store the function starts with only
    this is asked: each local that names an object names one there is, and no object is longer than one can be. *)
Theorem walk_sound x fl s o s' t : unproven x = Some fl -> store_ok s -> rrun x s o s' t -> honest t fl.
Proof.
  unfold unproven. destruct (walk top x) as [r |] eqn:E; [| discriminate]. intros [= <-] Ok R.
  exact (proj2 (proj1 all_right x s o s' t R top r Ok (top_sat s) (walk_shape _ _ _ E))).
Qed.

End Walk.
End Calls.

(** ** The program *)

Section Program.
Variable bodies : list rstm.  (** the functions, by number *)

(** A function's run whose calls go no deeper than [n]. *)
Fixpoint runs_to (n : nat) (f : nat) (s : rstore) (o : rout) (s' : rstore) (t : trace) : Prop :=
  match n with
  | O => False
  | S m => exists x, nth_error bodies f = Some x /\ rrun (runs_to m) x s o s' t
  end.
Definition runs (f : nat) (s : rstore) (o : rout) (s' : rstore) (t : trace) : Prop := exists n, runs_to n f s o s' t.

(** That is what a program does: a run of a function's body, its calls such runs, is one. *)
Lemma rrun_more (c d : nat -> rstore -> rout -> rstore -> trace -> Prop) : (forall f s o s' t, c f s o s' t -> d f s o s' t) ->
  (forall x s o s' t, rrun c x s o s' t -> rrun d x s o s' t) /\ (forall e s b s' t, rcrun c e s b s' t -> rcrun d e s b s' t) /\
  (forall h o o1 s o2 s' t, between c h o o1 s o2 s' t -> between d h o o1 s o2 s' t).
Proof. intros M. apply rrun_all; intros; solve [econstructor; eauto]. Qed.

Lemma runs_deeper n : forall m, (n <= m)%nat -> forall f s o s' t, runs_to n f s o s' t -> runs_to m f s o s' t.
Proof.
  induction n as [| n IH]; intros m L f s o s' t R; [destruct R |]. destruct m as [| m]; [lia |]. destruct R as (x & Nx & R).
  exists x. split; [exact Nx |]. exact (proj1 (rrun_more _ _ (IH m (le_S_n _ _ L))) _ _ _ _ _ R).
Qed.

Lemma deep_enough : (forall x s o s' t, rrun runs x s o s' t -> exists n, forall m, (n <= m)%nat -> rrun (runs_to m) x s o s' t) /\
  (forall e s b s' t, rcrun runs e s b s' t -> exists n, forall m, (n <= m)%nat -> rcrun (runs_to m) e s b s' t) /\
  (forall h o o1 s o2 s' t, between runs h o o1 s o2 s' t -> exists n, forall m, (n <= m)%nat -> between (runs_to m) h o o1 s o2 s' t).
Proof.
  apply rrun_all; intros;
    repeat match goal with H : exists n, _ |- _ => let n := fresh "n" in destruct H as [n H] end;
    match goal with
    | C : runs _ _ _ _ _ |- _ => destruct C as [n C]; exists n; let k := fresh "k" in let Lk := fresh "Lk" in intros k Lk; econstructor; [exact (runs_deeper n k Lk _ _ _ _ _ C) | assumption]
    | H1 : forall m, (?n1 <= m)%nat -> _, H2 : forall m, (?n2 <= m)%nat -> _, H3 : forall m, (?n3 <= m)%nat -> _ |- _ =>
        exists (n1 + n2 + n3)%nat; let k := fresh "k" in let Lk := fresh "Lk" in intros k Lk; specialize (H1 k ltac:(lia)); specialize (H2 k ltac:(lia)); specialize (H3 k ltac:(lia)); solve [econstructor; eauto]
    | H1 : forall m, (?n1 <= m)%nat -> _, H2 : forall m, (?n2 <= m)%nat -> _ |- _ =>
        exists (n1 + n2)%nat; let k := fresh "k" in let Lk := fresh "Lk" in intros k Lk; specialize (H1 k ltac:(lia)); specialize (H2 k ltac:(lia)); solve [econstructor; eauto]
    | H1 : forall m, (?n1 <= m)%nat -> _ |- _ => exists n1; let k := fresh "k" in let Lk := fresh "Lk" in intros k Lk; specialize (H1 k Lk); solve [econstructor; eauto]
    | _ => exists O; let k := fresh "k" in let Lk := fresh "Lk" in intros k Lk; solve [econstructor; eauto]
    end.
Qed.

Lemma runs_step f x s o s' t : nth_error bodies f = Some x -> rrun runs x s o s' t -> runs f s o s' t.
Proof. intros Nx R. destruct (proj1 deep_enough _ _ _ _ _ R) as [n H]. exists (S n), x. split; [exact Nx | exact (H n (le_n n))]. Qed.

Variable kept_by : list bool.
Definition keeps_ (f : nat) : bool := nth f kept_by false.
Variable Or : nat -> oracle.
Variable rounds : nat.

Fixpoint numbered {A} (n : nat) (l : list A) : list (nat * A) := match l with [] => [] | x :: r => (n, x) :: numbered (S n) r end.
Lemma numbered_in {A} (l : list A) : forall n f x, nth_error l f = Some x -> In ((n + f)%nat, x) (numbered n l).
Proof.
  induction l as [| y l IH]; intros n f x H; [destruct f; discriminate |]. destruct f as [| f]; cbn in *.
  - injection H as <-. left. rewrite Nat.add_0_r. reflexivity.
  - right. rewrite <- plus_n_Sm. exact (IH (S n) f x H).
Qed.

(** The functions said to change no length change none themselves and call none that may. *)
Definition closed : bool := forallb (fun p => negb (keeps_ (fst p)) || negb (clens (changed keeps_ (snd p)))) (numbered 0 bodies).

(** The claims not proven of one function: all, where the walk gave it up. *)
Definition left_of (p : nat * rstm) : list nat :=
  match claims (snd p) with
  | [] => []
  | all => match unproven keeps_ (Or (fst p)) rounds (snd p) with Some fl => fl | None => all end
  end.
(** Those of the program; [None]: what is said of its calls is wrong. *)
Definition program_unproven : option (list nat) := if closed then Some (flat_map left_of (numbered 0 bodies)) else None.

Lemma runs_keep : closed = true -> forall n f s o s' t, runs_to n f s o s' t -> call_keeps keeps_ f s s'.
Proof.
  unfold closed. intros C. rewrite forallb_forall in C. induction n as [| n IH]; intros f s o s' t R; [destruct R |]. destruct R as (x & Nx & R).
  pose proof (numbered_in _ 0 f x Nx) as I. cbn in I. destruct (proj1 (run_kept _ keeps_ IH) _ _ _ _ _ R) as [_ _ Kl Km]. split; [exact Km |].
  intros K. apply Kl. specialize (C _ I). cbn in C. rewrite K in C. cbn in C. apply negb_true_iff in C. exact C.
Qed.

Lemma runs_right : closed = true -> forall n f s o s' t, runs_to n f s o s' t -> store_ok s -> call_right (flat_map left_of (numbered 0 bodies)) s' t.
Proof.
  intros C. pose proof (runs_keep C) as Kp. induction n as [| n IH]; intros f s o s' t R Ok; [destruct R |]. destruct R as (x & Nx & R).
  pose proof (numbered_in _ 0 f x Nx) as I. cbn in I. split; [exact (proj1 (run_ok _ keeps_ _ (Kp n) IH) _ _ _ _ _ R Ok) |].
  assert (H : honest (flat_map left_of (numbered 0 bodies)) t (left_of (f, x))).
  { unfold left_of. cbn [fst snd]. pose proof (proj1 (run_claims _ keeps_ _ (Kp n) IH) _ _ _ _ _ R Ok) as Hc. destruct (claims x) as [| c cs]; [exact Hc |].
    destruct (unproven keeps_ (Or f) rounds x) as [fl |] eqn:U; [| exact Hc]. exact (walk_sound _ _ _ _ _ (Kp n) IH _ _ _ _ _ _ U Ok R). }
  intros m b J. destruct (H m b J) as [L | [L | L]]; auto. left. apply in_flat_map. eauto.
Qed.

(** In any run of any function of the program, whatever functions it calls and however deep, each claim it comes to, its own or
    one of a function called, is true or named as not proven. *)
Theorem program_sound fl f s o s' t : program_unproven = Some fl -> store_ok s -> runs f s o s' t -> forall n b, In (n, b) t -> In n fl \/ b = true.
Proof.
  unfold program_unproven. destruct closed eqn:C; [| discriminate]. intros [= <-] Ok [n R]. exact (proj2 (runs_right C n f s o s' t R Ok)).
Qed.

End Program.
