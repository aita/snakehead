(* SPDX-License-Identifier: MIT *)
(** * The typed-HIR checker

    An executable checker of the core HIR, proved to accept only programs the typing rules
    accept. With [Soundness], a program it accepts never gets stuck, whichever compiler (or
    inference) produced its types: the compiler and its inference stay outside the trusted base. *)

From Stdlib Require Import ZArith List Bool PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics Typing.
Import ListNotations.

Fixpoint ty_eqb (a b : ty) : bool :=
  match a, b with
  | TInt, TInt | TBool, TBool | TNone, TNone | TStr, TStr | TFloat, TFloat | TAny, TAny => true
  | TClass c, TClass d | TOptional c, TOptional d => Nat.eqb c d
  | TList a', TList b' => ty_eqb a' b'
  | TDict a1 a2, TDict b1 b2 => ty_eqb a1 b1 && ty_eqb a2 b2
  | TParam i, TParam j => Nat.eqb i j
  | TTuple xs, TTuple ys | TUnion xs, TUnion ys =>
    (fix go (xs ys : list ty) : bool :=
       match xs, ys with
       | [], [] => true
       | x :: xs', y :: ys' => ty_eqb x y && go xs' ys'
       | _, _ => false
       end) xs ys
  | _, _ => false
  end.

(** An induction principle that sees inside a tuple type's items. *)
Section TyInd.
  Variable P : ty -> Prop.
  Hypothesis HInt : P TInt.
  Hypothesis HBool : P TBool.
  Hypothesis HNone : P TNone.
  Hypothesis HStr : P TStr.
  Hypothesis HFloat : P TFloat.
  Hypothesis HClass : forall c, P (TClass c).
  Hypothesis HOptional : forall c, P (TOptional c).
  Hypothesis HList : forall t, P t -> P (TList t).
  Hypothesis HTuple : forall ts, Forall P ts -> P (TTuple ts).
  Hypothesis HUnion : forall ts, Forall P ts -> P (TUnion ts).
  Hypothesis HAny : P TAny.
  Hypothesis HDict : forall a b, P a -> P b -> P (TDict a b).
  Hypothesis HParam : forall i, P (TParam i).

  Fixpoint ty_ind' (t : ty) : P t :=
    match t with
    | TInt => HInt | TBool => HBool | TNone => HNone | TStr => HStr | TFloat => HFloat | TAny => HAny
    | TClass c => HClass c | TOptional c => HOptional c
    | TList a => HList a (ty_ind' a)
    | TDict a b => HDict a b (ty_ind' a) (ty_ind' b)
    | TParam i => HParam i
    | TTuple ts =>
      HTuple ts
        ((fix go (l : list ty) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (ty_ind' x) (go l')
            end) ts)
    | TUnion ts =>
      HUnion ts
        ((fix go (l : list ty) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (ty_ind' x) (go l')
            end) ts)
    end.
End TyInd.

Lemma ty_eqb_eq a b : ty_eqb a b = true -> a = b.
Proof.
  revert b. induction a using ty_ind'; destruct b; simpl; try congruence; intro H';
    try (apply Nat.eqb_eq in H'; subst; reflexivity).
  - f_equal. auto.
  - match goal with Hf : Forall _ ?xs |- TTuple ?xs = TTuple ?ys => revert ys H'; induction Hf as [| x xs Hx Hxs IH] end;
      intros [| y ys] Hb; simpl in Hb; try discriminate; auto.
    apply andb_true_iff in Hb as [Hb1 Hb2].
    apply Hx in Hb1. specialize (IH ys Hb2). injection IH as IH. subst. reflexivity.
  - match goal with Hf : Forall _ ?xs |- TUnion ?xs = TUnion ?ys => revert ys H'; induction Hf as [| x xs Hx Hxs IH] end;
      intros [| y ys] Hb; simpl in Hb; try discriminate; auto.
    apply andb_true_iff in Hb as [Hb1 Hb2].
    apply Hx in Hb1. specialize (IH ys Hb2). injection IH as IH. subst. reflexivity.
  - apply andb_true_iff in H' as [H1 H2]. f_equal; auto.
Qed.

Lemma existsb_ty_In t ts : existsb (ty_eqb t) ts = true -> In t ts.
Proof.
  intro H. apply existsb_exists in H as (t' & Hi & He). apply ty_eqb_eq in He. subst. exact Hi.
Qed.

(** How deep a type's tuples and unions nest: what [subb] recurs on. *)
Fixpoint tdepth (t : ty) : nat :=
  let fix all (ts : list ty) : nat := match ts with [] => 0 | a :: ts' => Nat.max (tdepth a) (all ts') end in
  match t with TTuple ts | TUnion ts => S (all ts) | _ => 0 end.

Fixpoint subn (n : nat) (t t' : ty) : bool :=
  (ty_eqb t t' ||
   match n with
   | 0 => false
   | S k =>
     match t, t' with
     | _, TAny => true
     | TUnion xs, _ => forallb (fun x => subn k x t') xs
     | TClass c, TOptional d => Nat.eqb c d
     | TNone, TOptional _ => true
     | TTuple xs, TTuple ys => Nat.eqb (length xs) (length ys) && forallb (fun xy => subn k (fst xy) (snd xy)) (combine xs ys)
     | TOptional c, TUnion ts =>
       (existsb (ty_eqb (TClass c)) ts && existsb (ty_eqb TNone) ts) || existsb (subn k t) ts
     | _, TUnion ts => existsb (subn k t) ts
     | _, _ => false
     end
   end)%bool.

(** [subb t t']: [t] is a subtype of [t']. *)
Definition subb (t t' : ty) : bool := subn (S (tdepth t + tdepth t')) t t'.

Lemma subn_sound n : forall t t', subn n t t' = true -> sub t t'.
Proof.
  induction n as [| k IH]; intros t t' H; simpl in H; apply orb_true_iff in H as [H | H];
    try discriminate; try (apply ty_eqb_eq in H; subst; constructor).
  assert (Hm : forall ts, existsb (subn k t) ts = true -> sub t (TUnion ts)).
  { intros ts E. apply existsb_exists in E as (u & Hi & E). eapply Sub_Member; [exact Hi | apply IH; exact E]. }
  assert (He : forall ts, forallb (fun x => subn k x t') ts = true -> sub (TUnion ts) t').
  { intros ts E. apply Sub_Each. apply Forall_forall. intros u Hi. apply IH. exact (proj1 (forallb_forall _ _) E u Hi). }
  destruct t, t'; try discriminate; try (apply Sub_Any); try (apply Hm; exact H); try (apply He; exact H); try (apply Sub_NoneOpt).
  - apply Nat.eqb_eq in H. subst. constructor.
  - apply orb_true_iff in H as [H | H]; [| apply Hm; exact H].
    apply andb_true_iff in H as [H1 H2]. apply Sub_OptUnion; apply existsb_ty_In; assumption.
  - clear Hm He. apply andb_true_iff in H as [Hl H]. apply Nat.eqb_eq in Hl. constructor.
    revert ts0 Hl H. induction ts as [| a ts IHts]; intros [| b us] Hl H; simpl in *; try discriminate; constructor.
    + apply andb_true_iff in H as [H _]. apply IH. exact H.
    + apply andb_true_iff in H as [_ H]. injection Hl as Hl. exact (IHts us Hl H).
Qed.

Lemma subb_sound t t' : subb t t' = true -> sub t t'.
Proof. apply subn_sound. Qed.

#[global] Arguments subb : simpl never.

(** The types a value of [t] may be of, as members of a union. *)
Definition members (t : ty) : list ty :=
  match t with TOptional c => [TClass c; TNone] | TUnion ts => ts | _ => [t] end.

Lemma members_sub t us : incl (members t) us -> sub t (TUnion us).
Proof.
  destruct t; simpl; intro Hi; try (apply Sub_Union, Hi; simpl; auto; fail).
  - apply Sub_OptUnion; apply Hi; simpl; auto.
  - apply Sub_Unions. exact Hi.
Qed.

(** The least type both branches of a conditional expression have: where neither's is the
    other's, their union. *)
Definition join (a b : ty) : option ty :=
  if subb a b then Some b
  else if subb b a then Some a
  else match a, b with
       | TClass c, TNone | TNone, TClass c => Some (TOptional c)
       | _, _ => Some (TUnion (members a ++ filter (fun y => negb (existsb (ty_eqb y) (members a))) (members b)))
       end.

Lemma join_sound a b t : join a b = Some t -> sub a t /\ sub b t.
Proof.
  unfold join. destruct (subb a b) eqn:Hab.
  - intro H. inversion H. subst. split; [apply subb_sound; auto | constructor].
  - destruct (subb b a) eqn:Hba.
    + intro H. inversion H. subst. split; [constructor | apply subb_sound; auto].
    + assert (Hm : forall r, Some (TUnion (members a ++ filter (fun y => negb (existsb (ty_eqb y) (members a))) (members b))) = Some r ->
          sub a r /\ sub b r).
      { intros r H. inversion H. subst. split; apply members_sub; intros x Hx; apply in_or_app; [auto |].
        destruct (existsb (ty_eqb x) (members a)) eqn:E; [left; apply existsb_ty_In; exact E |].
        right. apply filter_In. split; [exact Hx |]. rewrite E. reflexivity. }
      destruct a, b; try (exact (Hm t)); intro H; inversion H; subst; split; constructor.
Qed.

(** Induction principles that see inside the lists of arguments and statements. *)
Section ExprInd.
  Variable P : expr -> Prop.
  Hypothesis HInt : forall z, P (Int z).
  Hypothesis HBool : forall b, P (Bool b).
  Hypothesis HNone : P None_.
  Hypothesis HLocal : forall x, P (Local x).
  Hypothesis HArith : forall op a b, P a -> P b -> P (Arith op a b).
  Hypothesis HNeg : forall a, P a -> P (Neg a).
  Hypothesis HNot : forall a, P a -> P (Not a).
  Hypothesis HCompare : forall op a b, P a -> P b -> P (Compare op a b).
  Hypothesis HAnd : forall a b, P a -> P b -> P (And a b).
  Hypothesis HOr : forall a b, P a -> P b -> P (Or a b).
  Hypothesis HIfExp : forall c a b, P c -> P a -> P b -> P (IfExp c a b).
  Hypothesis HCall : forall f args, Forall P args -> P (Call f args).
  Hypothesis HField : forall o c i, P o -> P (Field o c i).
  Hypothesis HIsNone : forall a b, P a -> P (IsNone a b).
  Hypothesis HNotNone : forall a, P a -> P (NotNone a).
  Hypothesis HStr : forall s, P (Str s).
  Hypothesis HConcat : forall a b, P a -> P b -> P (Concat a b).
  Hypothesis HStrCompare : forall op a b, P a -> P b -> P (StrCompare op a b).
  Hypothesis HLen : forall a, P a -> P (Len a).
  Hypothesis HFormat : forall parts, Forall P parts -> P (Format parts).
  Hypothesis HListLit : forall et es, Forall P es -> P (ListLit et es).
  Hypothesis HIndex : forall a b, P a -> P b -> P (Index a b).
  Hypothesis HAppend : forall a b, P a -> P b -> P (Append a b).
  Hypothesis HGlobal : forall g, P (Global g).
  Hypothesis HX : forall op args, Forall P args -> P (X op args).

  Fixpoint expr_ind' (e : expr) : P e :=
    match e with
    | Int z => HInt z
    | Bool b => HBool b
    | None_ => HNone
    | Local x => HLocal x
    | Arith op a b => HArith op a b (expr_ind' a) (expr_ind' b)
    | Neg a => HNeg a (expr_ind' a)
    | Not a => HNot a (expr_ind' a)
    | Compare op a b => HCompare op a b (expr_ind' a) (expr_ind' b)
    | And a b => HAnd a b (expr_ind' a) (expr_ind' b)
    | Or a b => HOr a b (expr_ind' a) (expr_ind' b)
    | IfExp c a b => HIfExp c a b (expr_ind' c) (expr_ind' a) (expr_ind' b)
    | Call f args =>
      HCall f args
        ((fix go (l : list expr) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (expr_ind' x) (go l')
            end) args)
    | Field o c i => HField o c i (expr_ind' o)
    | IsNone a b => HIsNone a b (expr_ind' a)
    | NotNone a => HNotNone a (expr_ind' a)
    | Str s => HStr s
    | Concat a b => HConcat a b (expr_ind' a) (expr_ind' b)
    | StrCompare op a b => HStrCompare op a b (expr_ind' a) (expr_ind' b)
    | Len a => HLen a (expr_ind' a)
    | Format parts =>
      HFormat parts
        ((fix go (l : list expr) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (expr_ind' x) (go l')
            end) parts)
    | ListLit t es =>
      HListLit t es
        ((fix go (l : list expr) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (expr_ind' x) (go l')
            end) es)
    | Index a b => HIndex a b (expr_ind' a) (expr_ind' b)
    | Append a b => HAppend a b (expr_ind' a) (expr_ind' b)
    | Global g => HGlobal g
    | X op args =>
      HX op args
        ((fix go (l : list expr) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (expr_ind' x) (go l')
            end) args)
    end.
End ExprInd.

Section StmtInd.
  Variable P : stmt -> Prop.
  Hypothesis HAssign : forall x e, P (Assign x e).
  Hypothesis HSetField : forall o c i e, P (SetField o c i e).
  Hypothesis HExprStmt : forall e, P (ExprStmt e).
  Hypothesis HIf : forall c s1 s2, Forall P s1 -> Forall P s2 -> P (If c s1 s2).
  Hypothesis HWhile : forall c body, Forall P body -> P (While c body).
  Hypothesis HForRange : forall x lo hi step body, Forall P body -> P (ForRange x lo hi step body).
  Hypothesis HSetIndex : forall sl si se, P (SetIndex sl si se).
  Hypothesis HListLoop : forall lx ltmp lk body, Forall P body -> P (ListLoop lx ltmp lk body).
  Hypothesis HSetGlobal : forall sg se, P (SetGlobal sg se).
  Hypothesis HPrint : forall args, P (Print args).
  Hypothesis HReturn : forall e, P (Return e).
  Hypothesis HRaise : forall x, P (Raise x).
  Hypothesis HTry : forall body hs orelse fin,
    Forall P body -> Forall (fun hd => Forall P (snd hd)) hs -> Forall P orelse -> Forall P fin ->
    P (Try body hs orelse fin).
  Hypothesis HBreak : P Break.
  Hypothesis HContinue : P Continue.
  Hypothesis HPass : P Pass.

  Fixpoint stmt_ind' (s : stmt) : P s :=
    let fix go (l : list stmt) : Forall P l :=
        match l with
        | [] => Forall_nil P
        | x :: l' => Forall_cons x (stmt_ind' x) (go l')
        end in
    let fix goh (l : list (list exc * list stmt)) : Forall (fun hd => Forall P (snd hd)) l :=
        match l with
        | [] => Forall_nil _
        | (cs, b) :: l' => Forall_cons (cs, b) (go b) (goh l')
        end in
    match s with
    | Assign x e => HAssign x e
    | SetField o c i e => HSetField o c i e
    | ExprStmt e => HExprStmt e
    | If c s1 s2 => HIf c s1 s2 (go s1) (go s2)
    | While c body => HWhile c body (go body)
    | ForRange x a b step body => HForRange x a b step body (go body)
    | SetIndex a b e => HSetIndex a b e
    | SetGlobal g e => HSetGlobal g e
    | ListLoop x tmp k body => HListLoop x tmp k body (go body)
    | Print args => HPrint args
    | Return e => HReturn e
    | Raise x => HRaise x
    | Try body hs orelse fin => HTry body hs orelse fin (go body) (goh hs) (go orelse) (go fin)
    | Break => HBreak
    | Continue => HContinue
    | Pass => HPass
    end.
End StmtInd.

(** ** Narrowing sets, decided *)

Definition mem (x : nat) (l : list nat) : bool := existsb (Nat.eqb x) l.

Lemma mem_In x l : mem x l = true -> In x l.
Proof.
  unfold mem. intro H. apply existsb_exists in H as (y & Hy & E).
  apply Nat.eqb_eq in E. subst. exact Hy.
Qed.

(** The same for sets of locals. *)
Definition inter_nat (a b : list nat) : list nat := filter (fun x => mem x b) a.

Lemma inter_nat_incl_l a b : incl (inter_nat a b) a.
Proof. intros x Hx. unfold inter_nat in Hx. apply filter_In in Hx. tauto. Qed.

Lemma inter_nat_incl_r a b : incl (inter_nat a b) b.
Proof. intros x Hx. unfold inter_nat in Hx. apply filter_In in Hx as [_ H]. apply mem_In. exact H. Qed.

Definition fmem (f : fact) (l : list fact) : bool := existsb (fact_eqb f) l.

Lemma fmem_In f l : fmem f l = true -> In f l.
Proof.
  unfold fmem. intro H. apply existsb_exists in H as (g & Hg & E).
  apply fact_eqb_eq in E. subst. exact Hg.
Qed.

Definition incl_b (a b : list fact) : bool := forallb (fun f => fmem f b) a.

Lemma incl_b_sound a b : incl_b a b = true -> incl a b.
Proof.
  unfold incl_b. intros H x Hx. rewrite forallb_forall in H. apply fmem_In. auto.
Qed.

Definition inter (a b : list fact) : list fact := filter (fun f => fmem f b) a.

Lemma inter_incl_l a b : incl (inter a b) a.
Proof. intros x Hx. unfold inter in Hx. apply filter_In in Hx. tauto. Qed.

Lemma inter_incl_r a b : incl (inter a b) b.
Proof. intros x Hx. unfold inter in Hx. apply filter_In in Hx as [_ H]. apply fmem_In. exact H. Qed.

Lemma live_incl ks x n : incl (live ks x n) n.
Proof.
  unfold live. assert (H : forall n seen, incl (live_from ks x seen n) (seen ++ n)).
  { clear n. induction n as [| f n IH]; simpl; intros seen y Hy; [apply in_or_app; auto |].
    destruct (Nat.eqb (fact_local f) x).
    - destruct (existsb (kind_ok (f :: seen) x) ks).
      + apply IH in Hy. simpl in Hy. destruct Hy as [<- | Hy]; [apply in_or_app; simpl; auto |].
        apply in_app_or in Hy as [Hy | Hy]; apply in_or_app; simpl; auto.
      + apply in_or_app; auto.
    - apply IH in Hy. apply in_app_or in Hy as [Hy | Hy]; apply in_or_app; simpl; auto. }
  exact (H n []).
Qed.

(** A loop's invariant narrowing: what held before it, less the locals its body assigns. *)
Definition loop_inv (n : list fact) (body : list stmt) : list fact :=
  filter (fun f => negb (mem (fact_local f) (assigned body))) n.

Lemma loop_inv_incl n body : incl (loop_inv n body) n.
Proof. intros x Hx. unfold loop_inv in Hx. apply filter_In in Hx. tauto. Qed.

Lemma loop_inv_notin n body : Forall (fun f => ~ In (fact_local f) (assigned body)) (loop_inv n body).
Proof.
  apply Forall_forall. intros f Hf Hi. unfold loop_inv in Hf. apply filter_In in Hf as [_ Hf].
  apply negb_true_iff in Hf. unfold mem in Hf.
  assert (E : existsb (Nat.eqb (fact_local f)) (assigned body) = true).
  { apply existsb_exists. exists (fact_local f). split; [exact Hi | apply Nat.eqb_refl]. }
  congruence.
Qed.

(** A [for] loop's: also less its variable. *)
Definition range_inv (n : list fact) (x : nat) (body : list stmt) : list fact :=
  forget x (loop_inv n body).

Lemma range_inv_incl n x body : incl (range_inv n x body) n.
Proof.
  intros y Hy. unfold range_inv, forget in Hy. apply filter_In in Hy as [Hy _].
  apply loop_inv_incl in Hy. exact Hy.
Qed.

Lemma forget_notin x n : Forall (fun f => fact_local f <> x) (forget x n).
Proof.
  apply Forall_forall. intros f Hf E. unfold forget in Hf. apply filter_In in Hf as [_ Hf].
  rewrite E, Nat.eqb_refl in Hf. discriminate.
Qed.

Lemma range_inv_notin n x body : Forall (fun f => fact_local f <> x) (range_inv n x body).
Proof. apply forget_notin. Qed.

(** A list loop's: also less its position local. *)
Definition list_inv (n : list fact) (x k : nat) (body : list stmt) : list fact :=
  range_inv (range_inv n x body) k body.

Lemma list_inv_incl n x k body : incl (list_inv n x k body) n.
Proof.
  intros y Hy. unfold list_inv in Hy. apply range_inv_incl in Hy. apply range_inv_incl in Hy. exact Hy.
Qed.

Lemma list_inv_notin_x n x k body : Forall (fun f => fact_local f <> x) (list_inv n x k body).
Proof.
  apply Forall_forall. intros f Hf. unfold list_inv in Hf. apply range_inv_incl in Hf.
  exact (proj1 (Forall_forall _ _) (range_inv_notin n x body) f Hf).
Qed.

Lemma list_inv_notin_k n x k body : Forall (fun f => fact_local f <> k) (list_inv n x k body).
Proof. unfold list_inv. apply range_inv_notin. Qed.

Definition printable_b (t : ty) : bool :=
  match t with TInt | TBool | TNone | TStr => true | _ => false end.

Lemma printable_b_sound t : printable_b t = true -> printable t.
Proof. unfold printable. destruct t; simpl; try discriminate; auto 6. Qed.

Section Check.

Variable cl : list cls.
Variable sg : list sig.
Variable locals : list ty.

(** Field [i] of an object of one of [ts]'s classes: of one type in each, else [None]. *)
Definition union_field (ts : list ty) (i : nat) : option ty :=
  match ts with
  | TClass d :: rest =>
    match field_ty cl d i with
    | Some t =>
      if forallb (fun u => match u with
                           | TClass e => match field_ty cl e i with Some t' => ty_eqb t t' | None => false end
                           | _ => false
                           end) rest
      then Some t else None
    | None => None
    end
  | _ => None
  end.

Lemma union_field_sound ts i t :
  union_field ts i = Some t -> Forall (fun u => exists d, u = TClass d /\ field_ty cl d i = Some t) ts.
Proof.
  unfold union_field. intro H. destruct ts as [| u0 rest]; [discriminate |].
  destruct u0; try discriminate.
  match goal with H : match field_ty cl ?d i with _ => _ end = _ |- _ =>
    destruct (field_ty cl d i) as [t0 |] eqn:E0; [| discriminate] end.
  destruct (forallb _ rest) eqn:Ef; [| discriminate]. injection H as <-.
  constructor; [eauto |].
  apply Forall_forall. intros u Hu. rewrite forallb_forall in Ef. specialize (Ef u Hu).
  destruct u; try discriminate.
  match goal with Ef : match field_ty cl ?d i with _ => _ end = true |- _ =>
    destruct (field_ty cl d i) as [t' |] eqn:E'; [| discriminate];
    apply ty_eqb_eq in Ef; subst; eauto end.
Qed.

(** The parameters after the receiver a virtual call's table gives class [d]'s function, when
    that function takes an object of [d] first and gives a subtype of [r]. *)
Definition virt_entry (tbl : list (nat * nat)) (r : ty) (d : nat) : option (list ty) :=
  match vlookup tbl d with
  | Some f =>
    match nth_error sg f with
    | Some (p0 :: ps, r') => if subb (TClass d) p0 && subb r' r then Some ps else None
    | _ => None
    end
  | None => None
  end.

Fixpoint tys_eqb (a b : list ty) : bool :=
  match a, b with
  | [], [] => true
  | x :: a', y :: b' => ty_eqb x y && tys_eqb a' b'
  | _, _ => false
  end.

Lemma tys_eqb_eq a b : tys_eqb a b = true -> a = b.
Proof.
  revert b. induction a as [| x a IH]; destruct b as [| y b]; simpl; try congruence.
  intro H. apply andb_true_iff in H as [H1 H2]. apply ty_eqb_eq in H1. f_equal; auto.
Qed.

(** The parameters every class of [ds] takes the same. *)
Fixpoint virt_ps (tbl : list (nat * nat)) (r : ty) (ds : list nat) : option (list ty) :=
  match ds with
  | [] => None
  | [d] => virt_entry tbl r d
  | d :: ds' =>
    match virt_entry tbl r d, virt_ps tbl r ds' with
    | Some ps, Some ps' => if tys_eqb ps ps' then Some ps else None
    | _, _ => None
    end
  end.

Lemma virt_ps_sound tbl r ds ps :
  virt_ps tbl r ds = Some ps ->
  Forall (fun d => exists f p0 r', vlookup tbl d = Some f /\ nth_error sg f = Some (p0 :: ps, r')
                                   /\ sub (TClass d) p0 /\ sub r' r) ds.
Proof.
  assert (He : forall d ps, virt_entry tbl r d = Some ps ->
             exists f p0 r', vlookup tbl d = Some f /\ nth_error sg f = Some (p0 :: ps, r')
                             /\ sub (TClass d) p0 /\ sub r' r).
  { intros d ps0 H. unfold virt_entry in H.
    destruct (vlookup tbl d) as [f |]; [| discriminate].
    destruct (nth_error sg f) as [[[| p0 ps1] r'] |] eqn:Ef; try discriminate.
    destruct (subb (TClass d) p0) eqn:E1; [| discriminate].
    destruct (subb r' r) eqn:E2; [| discriminate]. simpl in H. injection H as <-.
    exists f, p0, r'. repeat split; auto using subb_sound. }
  revert ps. induction ds as [| d ds IH]; intros ps H; [discriminate |].
  destruct ds as [| d' ds''].
  - constructor; [eauto | constructor].
  - simpl in H. destruct (virt_entry tbl r d) as [ps1 |] eqn:E1; [| discriminate].
    destruct (match ds'' with [] => virt_entry tbl r d' | _ => _ end) as [ps2 |] eqn:E2; [| discriminate].
    destruct (tys_eqb ps1 ps2) eqn:E3; [| discriminate]. injection H as <-.
    apply tys_eqb_eq in E3. subst. constructor; [eauto |]. apply IH. exact E2.
Qed.

(** [check_expr n e]: the type of [e] where the locals in [n] are not None, the least the rules
    give it. *)
Fixpoint check_expr (n : list fact) (e : expr) : option ty :=
  let fix args_ok (es : list expr) (ts : list ty) : bool :=
      match es, ts with
      | [], [] => true
      | e' :: es', t :: ts' =>
        match check_expr n e' with
        | Some t' => subb t' t && args_ok es' ts'
        | None => false
        end
      | _, _ => false
      end in
  let fix parts_ok (es : list expr) : bool :=
      match es with
      | [] => true
      | e' :: es' =>
        match check_expr n e' with
        | Some t' => printable_b t' && parts_ok es'
        | None => false
        end
      end in
  match e with
  | Int _ => Some TInt
  | Bool _ => Some TBool
  | None_ => Some TNone
  | Local x =>
    match nth_error locals x with
    | Some (TOptional c) => if fmem (FIsNot x VKNone) n then Some (TClass c) else Some (TOptional c)
    | Some (TUnion ts) => match filter (compat (live (tkinds (TUnion ts)) x n) x) ts with [t] => Some t | [] => Some (TUnion ts) | l => Some (TUnion l) end
    | t => t
    end
  | Arith _ a b =>
    match check_expr n a, check_expr n b with
    | Some TInt, Some TInt => Some TInt
    | _, _ => None
    end
  | Compare _ a b =>
    match check_expr n a, check_expr n b with
    | Some TInt, Some TInt => Some TBool
    | _, _ => None
    end
  | Neg a =>
    match check_expr n a with Some TInt => Some TInt | _ => None end
  | Not a =>
    match check_expr n a with Some TBool => Some TBool | _ => None end
  | And a b =>
    match check_expr n a, check_expr (narrow true a ++ n) b with
    | Some TBool, Some TBool => Some TBool
    | _, _ => None
    end
  | Or a b =>
    match check_expr n a, check_expr (narrow false a ++ n) b with
    | Some TBool, Some TBool => Some TBool
    | _, _ => None
    end
  | IfExp c a b =>
    match check_expr n c, check_expr (narrow true c ++ n) a,
          check_expr (narrow false c ++ n) b with
    | Some TBool, Some ta, Some tb => join ta tb
    | _, _, _ => None
    end
  | Call (Func f) args =>
    match nth_error sg f with
    | Some (ps, r) => if args_ok args ps then Some r else None
    | None => None
    end
  | Call (Ctor c _) args =>
    match nth_error cl c with
    | Some k => if args_ok args (cfields k) then Some (TClass c) else None
    | None => None
    end
  | Call (Virt tbl r) (a0 :: args) =>
    match check_expr n a0 with
    | Some t0 =>
      match classes_of t0 with
      | Some ds => match virt_ps tbl r ds with Some ps => if args_ok args ps then Some r else None | None => None end
      | None => None
      end
    | None => None
    end
  | Call (Virt _ _) [] => None
  | Field o c i =>
    match check_expr n o with
    | Some (TClass d) => if Nat.eqb d c then field_ty cl c i else None
    | Some (TUnion ts) => union_field ts i
    | _ => None
    end
  | IsNone a _ =>
    match check_expr n a with
    | Some _ => Some TBool
    | None => None
    end
  | NotNone a =>
    match check_expr n a with
    | Some (TOptional c | TClass c) => Some (TClass c)
    | Some (TUnion ts) =>
      if forallb (fun t => match t with TNone | TClass _ => true | _ => false end) ts
      then Some (TUnion (filter (fun t => match t with TNone => false | _ => true end) ts)) else None
    | _ => None
    end
  | Str _ => Some TStr
  | Concat a b =>
    match check_expr n a, check_expr n b with
    | Some TStr, Some TStr => Some TStr
    | _, _ => None
    end
  | StrCompare _ a b =>
    match check_expr n a, check_expr n b with
    | Some TStr, Some TStr => Some TBool
    | _, _ => None
    end
  | Len a =>
    match check_expr n a with Some TStr | Some (TList _) => Some TInt | _ => None end
  | Format parts => if parts_ok parts then Some TStr else None
  | ListLit t es => if args_ok es (repeat t (length es)) then Some (TList t) else None
  | Index a b =>
    match check_expr n a, check_expr n b with
    | Some (TList t), Some TInt => Some t
    | _, _ => None
    end
  | Append a b =>
    match check_expr n a, check_expr n b with
    | Some (TList t), Some t' => if subb t' t then Some TNone else None
    | _, _ => None
    end
  | Global _ => None  (* the interpreter's only, not yet typed *)
  | X (XOpaque t ts _ _) args => if args_ok args ts then Some t else None
  | X (XFloat _) [] => Some TFloat
  | X XTuple args =>
    option_map TTuple
      ((fix types (es : list expr) : option (list ty) :=
          match es with
          | [] => Some []
          | e' :: es' => match check_expr n e', types es' with Some t, Some ts => Some (t :: ts) | _, _ => None end
          end) args)
  | X (XTupleGet i) [a] =>
    match check_expr n a with Some (TTuple ts) => nth_error ts i | _ => None end
  | X (XIsKind _) [a] => match check_expr n a with Some _ => Some TBool | None => None end
  | X (XAnyGet k) [a] => match check_expr n a with Some TAny => kind_ty k | _ => None end
  | X (XDictNew kt vt) args => if args_ok args (alt kt vt (length args)) then Some (TDict kt vt) else None
  | X XDictGet [d; k] =>
    match check_expr n d with Some (TDict kt vt) => if args_ok [k] [kt] then Some vt else None | _ => None end
  | X XDictSet [d; k; v] =>
    match check_expr n d with Some (TDict kt vt) => if args_ok [k; v] [kt; vt] then Some TNone else None | _ => None end
  | X XDictHas [d; k] =>
    match check_expr n d with Some (TDict kt vt) => if args_ok [k] [kt] then Some TBool else None | _ => None end
  | X XDictLen [d] => match check_expr n d with Some (TDict _ _) => Some TInt | _ => None end
  | X XDictKeys [d] => match check_expr n d with Some (TDict kt _) => Some (TList kt) | _ => None end
  | X _ _ => None
  end.

Definition check_types (n : list fact) : list expr -> option (list ty) :=
  fix types (es : list expr) : option (list ty) :=
    match es with
    | [] => Some []
    | e' :: es' => match check_expr n e', types es' with Some t, Some ts => Some (t :: ts) | _, _ => None end
    end.

Lemma check_expr_tuple n args : check_expr n (X XTuple args) = option_map TTuple (check_types n args).
Proof. reflexivity. Qed.

Definition check_parts (n : list fact) : list expr -> bool :=
  fix parts_ok (es : list expr) : bool :=
    match es with
    | [] => true
    | e' :: es' =>
      match check_expr n e' with
      | Some t' => printable_b t' && parts_ok es'
      | None => false
      end
    end.

Lemma check_expr_format n parts :
  check_expr n (Format parts) = if check_parts n parts then Some TStr else None.
Proof. reflexivity. Qed.

Definition check_args (n : list fact) : list expr -> list ty -> bool :=
  fix args_ok (es : list expr) (ts : list ty) : bool :=
    match es, ts with
    | [], [] => true
    | e' :: es', t :: ts' =>
      match check_expr n e' with
      | Some t' => subb t' t && args_ok es' ts'
      | None => false
      end
    | _, _ => false
    end.

Lemma check_expr_dictnew n kt vt args :
  check_expr n (X (XDictNew kt vt) args) =
  if check_args n args (alt kt vt (length args)) then Some (TDict kt vt) else None.
Proof. reflexivity. Qed.

Lemma check_expr_dictget n d k :
  check_expr n (X XDictGet [d; k]) =
  match check_expr n d with Some (TDict kt vt) => if check_args n [k] [kt] then Some vt else None | _ => None end.
Proof. reflexivity. Qed.

Lemma check_expr_dictset n d k v :
  check_expr n (X XDictSet [d; k; v]) =
  match check_expr n d with Some (TDict kt vt) => if check_args n [k; v] [kt; vt] then Some TNone else None | _ => None end.
Proof. reflexivity. Qed.

Lemma check_expr_dicthas n d k :
  check_expr n (X XDictHas [d; k]) =
  match check_expr n d with Some (TDict kt vt) => if check_args n [k] [kt] then Some TBool else None | _ => None end.
Proof. reflexivity. Qed.

Lemma check_expr_listlit n t es :
  check_expr n (ListLit t es) = if check_args n es (repeat t (length es)) then Some (TList t) else None.
Proof. reflexivity. Qed.

Lemma check_expr_call n f args :
  check_expr n (Call f args) =
  match f with
  | Func f =>
    match nth_error sg f with
    | Some (ps, r) => if check_args n args ps then Some r else None
    | None => None
    end
  | Ctor c _ =>
    match nth_error cl c with
    | Some k => if check_args n args (cfields k) then Some (TClass c) else None
    | None => None
    end
  | Virt tbl r =>
    match args with
    | a0 :: rest =>
      match check_expr n a0 with
      | Some t0 =>
        match classes_of t0 with
        | Some ds => match virt_ps tbl r ds with Some ps => if check_args n rest ps then Some r else None | None => None end
        | None => None
        end
      | None => None
      end
    | [] => None
    end
  end.
Proof.
  destruct f; simpl; [destruct (nth_error sg f) as [[ps r] |] | destruct (nth_error cl c) | destruct args];
    try reflexivity.
Qed.

(** [e] checks against [t]: its type is a subtype of [t]. *)
Definition check_against (n : list fact) (e : expr) (t : ty) : bool :=
  match check_expr n e with Some t' => subb t' t | None => false end.

Lemma args_sound_of n args :
  Forall (fun e => forall n t, check_expr n e = Some t -> wt_expr cl sg locals n e t) args ->
  forall ts, check_args n args ts = true -> Forall2 (wt_expr cl sg locals n) args ts.
Proof.
  induction 1 as [| e es He _ IH]; intros [| t ts] Ha; simpl in Ha; try discriminate.
  - constructor.
  - destruct (check_expr n e) as [t' |] eqn:Ht; try discriminate.
    apply andb_true_iff in Ha as [Hs Ha]. constructor; auto.
    eapply WT_Sub; [apply He; exact Ht | apply subb_sound; exact Hs].
Qed.

Lemma parts_sound_of n parts :
  Forall (fun e => forall n t, check_expr n e = Some t -> wt_expr cl sg locals n e t) parts ->
  check_parts n parts = true ->
  exists ts, Forall2 (wt_expr cl sg locals n) parts ts /\ Forall printable ts.
Proof.
  induction 1 as [| e es He _ IH]; simpl; intro Ha.
  - exists []. split; constructor.
  - destruct (check_expr n e) as [t |] eqn:Ht; try discriminate.
    apply andb_true_iff in Ha as [Hp Ha]. destruct (IH Ha) as (ts & Hts & Hps).
    exists (t :: ts). split; constructor; auto using printable_b_sound.
Qed.

Lemma types_sound_of n args :
  Forall (fun e => forall n t, check_expr n e = Some t -> wt_expr cl sg locals n e t) args ->
  forall ts, check_types n args = Some ts -> Forall2 (wt_expr cl sg locals n) args ts.
Proof.
  induction 1 as [| e es He Hes IH]; intros ts Hc; simpl in Hc.
  - injection Hc as <-. constructor.
  - destruct (check_expr n e) as [t |] eqn:E; try discriminate.
    destruct (check_types n es) as [ts' |] eqn:Es; try discriminate.
    injection Hc as <-. constructor; auto.
Qed.

Theorem check_expr_sound e : forall n t, check_expr n e = Some t -> wt_expr cl sg locals n e t.
Proof.
  induction e using expr_ind'; intros n t Hc.
  - inversion Hc. constructor.
  - inversion Hc. constructor.
  - inversion Hc. constructor.
  - simpl in Hc. destruct (nth_error locals x) as [[] |] eqn:Hx; try discriminate;
      try (inversion Hc; subst; constructor; exact Hx).
    destruct (fmem (FIsNot x VKNone) n) eqn:Hm; inversion Hc; subst.
    + apply WT_LocalNarrowed; [exact Hx | apply fmem_In; exact Hm].
    + constructor. exact Hx.
    + pose proof (live_incl (tkinds (TUnion ts)) x n) as Hl. set (n0 := live (tkinds (TUnion ts)) x n) in *.
      change (match filter (compat n0 x) ts with [t] => Some t | [] => Some (TUnion ts) | l => Some (TUnion l) end = Some t) in Hc.
      destruct (filter (compat n0 x) ts) as [| t0 [| t1 l]] eqn:Ef; injection Hc as <-;
        [apply WT_Local; exact Hx | | rewrite <- Ef; apply WT_LocalMembers; [exact Hx | exact Hl]].
      apply (WT_LocalMember _ _ _ n n0 x ts t0); [exact Hl | exact Hx | |].
      * assert (Hi : In t0 (filter (compat n0 x) ts)) by (rewrite Ef; left; reflexivity).
        apply filter_In in Hi. tauto.
      * intros t' Hi Hc'. assert (Hf : In t' (filter (compat n0 x) ts)) by (apply filter_In; auto).
        rewrite Ef in Hf. destruct Hf as [-> | []]. reflexivity.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc. destruct (check_expr n e) as [[] |] eqn:H1; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc. destruct (check_expr n e) as [[] |] eqn:H1; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr (narrow true e1 ++ n) e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr (narrow false e1 ++ n) e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr (narrow true e1 ++ n) e2) as [ta |] eqn:H2; try discriminate;
    destruct (check_expr (narrow false e1 ++ n) e3) as [tb |] eqn:H3; try discriminate.
    destruct (join_sound _ _ _ Hc) as [Ha Hb].
    constructor; [auto | eapply WT_Sub; eauto | eapply WT_Sub; eauto].
  - rewrite check_expr_call in Hc. destruct f as [f | c | tbl ret].
    + destruct (nth_error sg f) as [[ps r] |] eqn:Hf; try discriminate.
      destruct (check_args n args ps) eqn:Ha; try discriminate.
      inversion Hc. subst. econstructor; [exact Hf |]. eapply args_sound_of; eauto.
    + destruct (nth_error cl c) as [k |] eqn:Hk; try discriminate.
      destruct (check_args n args (cfields k)) eqn:Ha; try discriminate.
      inversion Hc. subst. econstructor; [exact Hk |]. eapply args_sound_of; eauto.
    + destruct args as [| a0 rest]; try discriminate.
      match goal with HF : Forall _ (a0 :: rest) |- _ => inversion HF as [| ? ? Ha0 Hrest]; subst end.
      destruct (check_expr n a0) as [t0 |] eqn:H0; try discriminate.
      destruct (classes_of t0) as [ds |] eqn:Hds; try discriminate.
      destruct (virt_ps tbl ret ds) as [ps |] eqn:Hps; try discriminate.
      destruct (check_args n rest ps) eqn:Ha; try discriminate.
      inversion Hc. subst. eapply WT_CallVirt; [apply Ha0; exact H0 | exact Hds | | ].
      * apply virt_ps_sound. exact Hps.
      * eapply args_sound_of; eauto.
  - simpl in Hc. destruct (check_expr n e) as [[] |] eqn:He; try discriminate.
    + destruct (Nat.eqb c0 c) eqn:E; try discriminate. apply Nat.eqb_eq in E. subst.
      eapply WT_Field; [apply IHe; exact He | exact Hc].
    + eapply WT_FieldUnion; [apply IHe; exact He | eapply union_field_sound; exact Hc].
  - simpl in Hc. destruct (check_expr n e) as [te |] eqn:He; try discriminate.
    inversion Hc; subst. eapply WT_IsNoneAny. apply IHe; exact He.
  - simpl in Hc. destruct (check_expr n e) as [[] |] eqn:He; try discriminate;
      inversion Hc; subst.
    + apply (WT_NotNone _ _ _ _ _ c). eapply WT_Sub; [apply IHe; exact He | constructor].
    + apply (WT_NotNone _ _ _ _ _ c). apply IHe; exact He.
    + match goal with Hc : (if forallb ?p ?l then _ else _) = _ |- _ =>
        destruct (forallb p l) eqn:Ef; try discriminate end.
      inversion Hc. subst. apply WT_NotNoneUnion; [apply IHe; exact He |].
      apply Forall_forall. intros t Ht. rewrite forallb_forall in Ef. specialize (Ef t Ht).
      destruct t; try discriminate; eauto.
  - inversion Hc. constructor.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc. destruct (check_expr n e) as [[] |] eqn:H1; try discriminate;
      inversion Hc; subst; [apply WT_Len; auto | eapply WT_LenList; apply IHe; exact H1].
  - rewrite check_expr_format in Hc. destruct (check_parts n parts) eqn:Hp; try discriminate.
    inversion Hc. subst. destruct (parts_sound_of n parts H Hp) as (ts & Hts & Hps).
    exact (WT_Format _ _ _ _ _ _ Hts Hps).
  - rewrite check_expr_listlit in Hc. destruct (check_args n es (repeat et (length es))) eqn:Ha; try discriminate.
    inversion Hc. subst. constructor.
    pose proof (args_sound_of n es H _ Ha) as Hf. clear -Hf.
    remember (repeat et (length es)) as ts eqn:Ets. revert Ets.
    induction Hf as [| e t' es ts' He Hes IH]; intros Ets; constructor.
    + simpl in Ets. inversion Ets. subst. exact He.
    + apply IH. simpl in Ets. inversion Ets. reflexivity.
  - simpl in Hc. destruct (check_expr n e1) as [[] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [[] |] eqn:H2; try discriminate.
    inversion Hc. subst. eapply WT_Index; eauto.
  - simpl in Hc. destruct (check_expr n e1) as [[ | | | | | ? | ? | et | ? | ? | | ? ? | ?] |] eqn:H1; try discriminate;
    destruct (check_expr n e2) as [t' |] eqn:H2; try discriminate.
    destruct (subb t' et) eqn:Hs; try discriminate. inversion Hc. subst.
    eapply WT_Append; [eauto | eapply WT_Sub; [eauto | apply subb_sound; exact Hs]].
  - discriminate.
  - destruct op; try discriminate.
    all: try match goal with
         | [ Hc : check_expr ?n (X XTuple ?args) = Some _ |- _ ] =>
           (* a tuple *)
           rewrite check_expr_tuple in Hc; destruct (check_types n args) as [ts |] eqn:Ht; try discriminate;
           injection Hc as <-; apply WT_Tuple; exact (types_sound_of n args H _ Ht)
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X (XTupleGet ?i) ?args) = Some _ |- _ ] =>
           (* an item of a tuple *)
           destruct args as [| a [| ? ?]]; simpl in Hc; try discriminate;
           destruct (check_expr n a) as [[ | | | | | ? | ? | ? | ts | ? | | ? ? | ?] |] eqn:Ha; try discriminate;
           eapply WT_TupleGet; [exact (Forall_inv H n _ Ha) | exact Hc]
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X (XIsKind ?k) ?args) = Some _ |- _ ] =>
           (* a kind test *)
           destruct args as [| a [| ? ?]]; simpl in Hc; try discriminate;
           destruct (check_expr n a) as [ta |] eqn:Ha; try discriminate;
           injection Hc as <-; eapply WT_IsKind; exact (Forall_inv H n _ Ha)
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X (XDictNew ?kt ?vt) ?args) = Some _ |- _ ] =>
           (* a dict display *)
           rewrite check_expr_dictnew in Hc;
           destruct (check_args n args (alt kt vt (length args))) eqn:Ha; try discriminate;
           injection Hc as <-; apply WT_DictNew; exact (args_sound_of n args H _ Ha)
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X XDictGet ?args) = Some _ |- _ ] =>
           (* a dict's value at a key *)
           destruct args as [| d [| k [| ? ?]]]; try (simpl in Hc; discriminate);
           rewrite check_expr_dictget in Hc;
           destruct (check_expr n d) as [[] |] eqn:Hd; try discriminate;
           destruct (check_args n [k] _) eqn:Ha; try discriminate; injection Hc as <-;
           let Hk := fresh "Hk" in
           pose proof (args_sound_of n [k] (Forall_inv_tail H) _ Ha) as Hk; inversion Hk; subst;
           eapply WT_DictGet; [exact (Forall_inv H n _ Hd) | eassumption]
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X XDictSet ?args) = Some _ |- _ ] =>
           (* a dict store *)
           destruct args as [| d [| k [| v [| ? ?]]]]; try (simpl in Hc; discriminate);
           rewrite check_expr_dictset in Hc;
           destruct (check_expr n d) as [[] |] eqn:Hd; try discriminate;
           destruct (check_args n [k; v] _) eqn:Ha; try discriminate; injection Hc as <-;
           let Hk := fresh "Hk" in
           pose proof (args_sound_of n [k; v] (Forall_inv_tail H) _ Ha) as Hk; inversion Hk; subst;
           match goal with Hr : Forall2 _ [v] _ |- _ => inversion Hr; subst end;
           eapply WT_DictSet; [exact (Forall_inv H n _ Hd) | eassumption | eassumption]
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X XDictHas ?args) = Some _ |- _ ] =>
           (* a key test *)
           destruct args as [| d [| k [| ? ?]]]; try (simpl in Hc; discriminate);
           rewrite check_expr_dicthas in Hc;
           destruct (check_expr n d) as [[] |] eqn:Hd; try discriminate;
           destruct (check_args n [k] _) eqn:Ha; try discriminate; injection Hc as <-;
           let Hk := fresh "Hk" in
           pose proof (args_sound_of n [k] (Forall_inv_tail H) _ Ha) as Hk; inversion Hk; subst;
           eapply WT_DictHas; [exact (Forall_inv H n _ Hd) | eassumption]
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X XDictLen ?args) = Some _ |- _ ] =>
           (* a dict's length *)
           destruct args as [| d [| ? ?]]; simpl in Hc; try discriminate;
           destruct (check_expr n d) as [[] |] eqn:Hd; try discriminate; injection Hc as <-;
           eapply WT_DictLen; exact (Forall_inv H n _ Hd)
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X XDictKeys ?args) = Some _ |- _ ] =>
           (* a dict's keys *)
           destruct args as [| d [| ? ?]]; simpl in Hc; try discriminate;
           destruct (check_expr n d) as [[] |] eqn:Hd; try discriminate; injection Hc as <-;
           eapply WT_DictKeys; exact (Forall_inv H n _ Hd)
         end.
    all: try match goal with
         | [ Hc : check_expr ?n (X (XAnyGet ?k) ?args) = Some _ |- _ ] =>
           (* an Any read as a type *)
           destruct args as [| a [| ? ?]]; simpl in Hc; try discriminate;
           destruct (check_expr n a) as [[] |] eqn:Ha; try discriminate;
           eapply WT_AnyGet; [exact (Forall_inv H n _ Ha) | exact Hc]
         end.
    all: try (destruct args; [simpl in Hc; inversion Hc; subst; constructor | discriminate]).
    all: match goal with
         | [ Hc : check_expr ?n (X (XOpaque ?t0 ?ts ?rs ?bs) ?args) = Some _ |- _ ] =>
           change (check_expr n (X (XOpaque t0 ts rs bs) args)) with (if check_args n args ts then Some t0 else None) in Hc;
           destruct (check_args n args ts) eqn:Ha; try discriminate; inversion Hc; subst;
           constructor; exact (args_sound_of n args H _ Ha)
         end.
Qed.

Lemma check_against_sound n e t : check_against n e t = true -> wt_expr cl sg locals n e t.
Proof.
  unfold check_against. destruct (check_expr n e) as [t' |] eqn:H; try discriminate.
  intro Hs. eapply WT_Sub; [apply check_expr_sound; exact H | apply subb_sound; exact Hs].
Qed.

Definition check_class (n : list fact) (e : expr) (c : nat) : bool :=
  match check_expr n e with Some (TClass d) => Nat.eqb d c | _ => false end.

Lemma check_class_sound n e c : check_class n e c = true -> wt_expr cl sg locals n e (TClass c).
Proof.
  unfold check_class. destruct (check_expr n e) as [[] |] eqn:H; try discriminate.
  intro E. apply Nat.eqb_eq in E. subst. apply check_expr_sound. exact H.
Qed.

(** The narrowing after an [if]: a branch that never completes normally does not count. *)
Definition join_narrow (n1 : list fact) (a1 : bool) (n2 : list fact) (a2 : bool) : list fact :=
  if a1 then n2 else if a2 then n1
  else
    let d1 := dead n1 in
    let d2 := dead n2 in
    let both := fun f => (holds n1 f || d1) && (holds n2 f || d2) in
    filter both n1 ++ filter (fun f => both f && negb (fmem f n1)) n2 ++
    (** [x = 5] in one and a test of [x is not None] in the other: not None after both *)
    filter both (flat_map (fun f => match f with
                                    | FIs x _ => if fmem f n1 && fmem f n2 then [] else map (FIsNot x) all_kinds
                                    | FIsNot _ _ => []
                                    end) (n1 ++ n2)).

Lemma entails_incl n n' : incl n' n -> entails n n'.
Proof.
  intro H. apply Forall_forall. intros f Hf. unfold implied. apply orb_true_iff. left.
  apply andb_true_iff. split.
  - apply existsb_exists. exists f. split; [apply H, Hf | apply Nat.eqb_refl].
  - apply forallb_forall. intros k _. destruct (kind_ok n (fact_local f) k) eqn:E; [simpl | reflexivity].
    unfold kind_ok in *. rewrite forallb_forall in E. simpl. rewrite (E f (H f Hf)). reflexivity.
Qed.

Lemma join_both n1 n2 f : In f (join_narrow n1 false n2 false) -> implied n1 f = true /\ implied n2 f = true.
Proof.
  unfold join_narrow. cbv zeta. intro H. apply in_app_or in H as [H | H]; [| apply in_app_or in H as [H | H]];
    apply filter_In in H as [_ H]; [| apply andb_true_iff in H as [H _] |]; apply andb_true_iff in H; exact H.
Qed.

Lemma join_narrow_l n1 a1 n2 a2 : a1 = true \/ entails n1 (join_narrow n1 a1 n2 a2).
Proof.
  destruct a1; [left; reflexivity | right].
  destruct a2; [apply entails_incl, incl_refl | apply Forall_forall; intros f H; apply (join_both _ _ _ H)].
Qed.

Lemma join_narrow_r n1 a1 n2 a2 : a2 = true \/ entails n2 (join_narrow n1 a1 n2 a2).
Proof.
  destruct a1; [right; apply entails_incl, incl_refl |].
  destruct a2; [left; reflexivity | right; apply Forall_forall; intros f H; apply (join_both _ _ _ H)].
Qed.

(** The narrowing after a [try] body and its handlers: what holds at every normal end. The
    checker checks the inclusions it needs again, so this needs no proof. *)
Definition join_all (rs : list (list fact * bool)) : list fact :=
  match filter (fun r => negb (snd r)) rs with
  | [] => []
  | (n1, _) :: rest => fold_left (fun acc r => inter acc (fst r)) rest n1
  end.

(** The [finally] entered by a [break] or a [continue] keeps what the loop requires. *)
Definition fin_loop_ok (lp : loop_ctx) (rb rc : option (list fact * bool)) : bool :=
  match lp, rb, rc with
  | None, _, _ => true
  | Some (lc, lb), Some (nfb, afb), Some (nfc, afc) =>
    (afb || incl_b lb nfb) && (afc || incl_b lc nfc)
  | Some _, _, _ => false
  end.

Definition loop_lb (lp : loop_ctx) : list fact := match lp with Some (_, lb) => lb | None => [] end.
Definition loop_lc (lp : loop_ctx) : list fact := match lp with Some (lc, _) => lc | None => [] end.

Definition handlers_ok (nj : list fact) (rs : list (list fact * bool)) : bool :=
  forallb (fun r => snd r || incl_b nj (fst r)) rs.

Definition print_ok (n : list fact) (args : list expr) : bool :=
  forallb (fun a => match check_expr n a with Some t => printable_b t | None => false end) args.

Lemma print_ok_sound n args :
  print_ok n args = true ->
  exists ts, Forall2 (wt_expr cl sg locals n) args ts /\ Forall printable ts.
Proof.
  induction args as [| a args IH]; simpl; intro H.
  - exists []. split; constructor.
  - apply andb_true_iff in H as [Ha Hr].
    destruct (check_expr n a) as [t |] eqn:E; try discriminate.
    destruct (IH Hr) as (ts & Hts & Hp).
    exists (t :: ts). split; constructor; auto using check_expr_sound, printable_b_sound.
Qed.

Section Stmt.

Variable ret : ty.

(** [check_stmt lp n s]: [Some (n', abrupt)] when [s] is well typed. *)
Fixpoint check_stmt (lp : loop_ctx) (n : list fact) (s : stmt) : option (list fact * bool) :=
  let fix go (lp : loop_ctx) (n : list fact) (l : list stmt) : option (list fact * bool) :=
      match l with
      | [] => Some (n, false)
      | x :: l' =>
        match check_stmt lp n x with
        | Some (n1, a1) =>
          match go lp n1 l' with
          | Some (n2, a2) => Some (n2, a1 || a2)
          | None => None
          end
        | None => None
        end
      end in
  let fix goh (lp : loop_ctx) (n0 : list fact) (l : list (list exc * list stmt))
      : option (list (list fact * bool)) :=
      match l with
      | [] => Some []
      | (_, b) :: l' =>
        match go lp n0 b, goh lp n0 l' with
        | Some r, Some rs => Some (r :: rs)
        | _, _ => None
        end
      end in
  match s with
  | Assign x e =>
    match nth_error locals x, check_expr n e with
    | Some tx, Some t => if subb t tx then Some (assign_narrow x tx t n, false) else None
    | _, _ => None
    end
  | SetField o c i e =>
    match check_expr n o with
    | Some (TUnion ts) =>
      match union_field ts i with
      | Some t => if check_against n e t then Some (n, false) else None
      | None => None
      end
    | _ =>
      match field_ty cl c i with
      | Some t => if check_class n o c && check_against n e t then Some (n, false) else None
      | None => None
      end
    end
  | ExprStmt e =>
    match check_expr n e with Some _ => Some (n, false) | None => None end
  | If c s1 s2 =>
    if check_against n c TBool then
      match go lp (narrow true c ++ n) s1, go lp (narrow false c ++ n) s2 with
      | Some (n1, a1), Some (n2, a2) => Some (join_narrow n1 a1 n2 a2, a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    let inv := loop_inv n body in
    if check_against inv c TBool then
      match go (Some (inv, inv)) (narrow true c ++ inv) body with
      | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
      | None => None
      end
    else None
  | ForRange x a b step body =>
    let inv := range_inv n x body in
    match nth_error locals x with
    | Some TInt =>
      if check_against n a TInt && check_against n b TInt then
        match go (Some (inv, inv)) inv body with
        | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
        | None => None
        end
      else None
    | _ => None
    end
  | SetIndex a b e =>
    match check_expr n a with
    | Some (TList t) => if check_against n b TInt && check_against n e t then Some (n, false) else None
    | _ => None
    end
  | ListLoop x tmp k body =>
    let inv := list_inv n x k body in
    match nth_error locals tmp, nth_error locals k with
    | Some (TList t), Some TInt =>
      match nth_error locals x with
      | Some tx =>
        if ty_eqb tx t then
          match go (Some (inv, inv)) inv body with
          | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
          | None => None
          end
        else None
      | None => None
      end
    | _, _ => None
    end
  | SetGlobal _ _ => None
  | Print args => if print_ok n args then Some (n, false) else None
  | Return None => if subb TNone ret then Some (n, true) else None
  | Return (Some e) => if check_against n e ret then Some (n, true) else None
  | Raise _ => Some (n, true)
  | Try body hs orelse fin =>
    match go lp n body with
    | Some (nb, ab) =>
      match goh lp (loop_inv n body) hs, go lp nb orelse with
      | Some rs, Some (no, ao) =>
        let nj := join_all ((no, ao) :: rs) in
        if (ao || incl_b nj no) && handlers_ok nj rs then
          match go lp nj fin, go lp [] fin with
          | Some (nf, af), Some _ =>
            if fin_loop_ok lp (go lp (loop_lb lp) fin) (go lp (loop_lc lp) fin)
            then Some (nf, af || ((ab || ao) && forallb snd rs)) else None
          | _, _ => None
          end
        else None
      | _, _ => None
      end
    | None => None
    end
  | Break =>
    match lp with
    | Some (_, lb) => if incl_b lb n then Some (n, true) else None
    | None => None
    end
  | Continue =>
    match lp with
    | Some (lc, _) => if incl_b lc n then Some (n, true) else None
    | None => None
    end
  | Pass => Some (n, false)
  end.

Fixpoint check_stmts (lp : loop_ctx) (n : list fact) (l : list stmt) : option (list fact * bool) :=
  match l with
  | [] => Some (n, false)
  | x :: l' =>
    match check_stmt lp n x with
    | Some (n1, a1) =>
      match check_stmts lp n1 l' with
      | Some (n2, a2) => Some (n2, a1 || a2)
      | None => None
      end
    | None => None
    end
  end.

Fixpoint check_handlers (lp : loop_ctx) (n0 : list fact) (l : list (list exc * list stmt))
  : option (list (list fact * bool)) :=
  match l with
  | [] => Some []
  | (_, b) :: l' =>
    match check_stmts lp n0 b, check_handlers lp n0 l' with
    | Some r, Some rs => Some (r :: rs)
    | _, _ => None
    end
  end.

Lemma check_stmt_unfold lp n s :
  check_stmt lp n s =
  match s with
  | Assign x e =>
    match nth_error locals x, check_expr n e with
    | Some tx, Some t => if subb t tx then Some (assign_narrow x tx t n, false) else None
    | _, _ => None
    end
  | SetField o c i e =>
    match check_expr n o with
    | Some (TUnion ts) =>
      match union_field ts i with
      | Some t => if check_against n e t then Some (n, false) else None
      | None => None
      end
    | _ =>
      match field_ty cl c i with
      | Some t => if check_class n o c && check_against n e t then Some (n, false) else None
      | None => None
      end
    end
  | ExprStmt e =>
    match check_expr n e with Some _ => Some (n, false) | None => None end
  | If c s1 s2 =>
    if check_against n c TBool then
      match check_stmts lp (narrow true c ++ n) s1, check_stmts lp (narrow false c ++ n) s2 with
      | Some (n1, a1), Some (n2, a2) => Some (join_narrow n1 a1 n2 a2, a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    let inv := loop_inv n body in
    if check_against inv c TBool then
      match check_stmts (Some (inv, inv)) (narrow true c ++ inv) body with
      | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
      | None => None
      end
    else None
  | ForRange x a b step body =>
    let inv := range_inv n x body in
    match nth_error locals x with
    | Some TInt =>
      if check_against n a TInt && check_against n b TInt then
        match check_stmts (Some (inv, inv)) inv body with
        | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
        | None => None
        end
      else None
    | _ => None
    end
  | SetIndex a b e =>
    match check_expr n a with
    | Some (TList t) => if check_against n b TInt && check_against n e t then Some (n, false) else None
    | _ => None
    end
  | ListLoop x tmp k body =>
    let inv := list_inv n x k body in
    match nth_error locals tmp, nth_error locals k with
    | Some (TList t), Some TInt =>
      match nth_error locals x with
      | Some tx =>
        if ty_eqb tx t then
          match check_stmts (Some (inv, inv)) inv body with
          | Some (nb, ab) => if ab || incl_b inv nb then Some (inv, false) else None
          | None => None
          end
        else None
      | None => None
      end
    | _, _ => None
    end
  | SetGlobal _ _ => None
  | Print args => if print_ok n args then Some (n, false) else None
  | Return None => if subb TNone ret then Some (n, true) else None
  | Return (Some e) => if check_against n e ret then Some (n, true) else None
  | Raise _ => Some (n, true)
  | Try body hs orelse fin =>
    match check_stmts lp n body with
    | Some (nb, ab) =>
      match check_handlers lp (loop_inv n body) hs, check_stmts lp nb orelse with
      | Some rs, Some (no, ao) =>
        let nj := join_all ((no, ao) :: rs) in
        if (ao || incl_b nj no) && handlers_ok nj rs then
          match check_stmts lp nj fin, check_stmts lp [] fin with
          | Some (nf, af), Some _ =>
            if fin_loop_ok lp (check_stmts lp (loop_lb lp) fin) (check_stmts lp (loop_lc lp) fin)
            then Some (nf, af || ((ab || ao) && forallb snd rs)) else None
          | _, _ => None
          end
        else None
      | _, _ => None
      end
    | None => None
    end
  | Break =>
    match lp with
    | Some (_, lb) => if incl_b lb n then Some (n, true) else None
    | None => None
    end
  | Continue =>
    match lp with
    | Some (lc, _) => if incl_b lc n then Some (n, true) else None
    | None => None
    end
  | Pass => Some (n, false)
  end.
Proof.
  destruct s; reflexivity.
Qed.

Lemma check_stmts_sound_of (l : list stmt) :
  Forall (fun s => forall lp n n' a, check_stmt lp n s = Some (n', a) ->
                     wt_stmt cl sg locals ret lp n s n' a) l ->
  forall lp n n' a, check_stmts lp n l = Some (n', a) -> wt_stmts cl sg locals ret lp n l n' a.
Proof.
  induction 1 as [| s l Hs _ IH]; intros lp n n' a H; simpl in H.
  - inversion H. constructor.
  - destruct (check_stmt lp n s) as [[n1 a1] |] eqn:H1; try discriminate.
    destruct (check_stmts lp n1 l) as [[n2 a2] |] eqn:H2; try discriminate.
    inversion H. subst. econstructor; eauto.
Qed.

Lemma check_handlers_sound_of hs :
  Forall (fun hd => Forall (fun s => forall lp n n' a, check_stmt lp n s = Some (n', a) ->
                              wt_stmt cl sg locals ret lp n s n' a) (snd hd)) hs ->
  forall lp n0 rs nj, check_handlers lp n0 hs = Some rs -> handlers_ok nj rs = true ->
  wt_handlers cl sg locals ret lp n0 hs nj (forallb snd rs).
Proof.
  induction 1 as [| [cs b] hs Hb _ IH]; intros lp n0 rs nj Hc Hok; simpl in Hc.
  - inversion Hc. subst. constructor.
  - destruct (check_stmts lp n0 b) as [[nh ah] |] eqn:H1; try discriminate.
    destruct (check_handlers lp n0 hs) as [rs' |] eqn:H2; try discriminate.
    inversion Hc. subst. simpl in Hok |- *. apply andb_true_iff in Hok as [Hok1 Hok2].
    eapply WTH_Cons with (nh := nh).
    + eapply check_stmts_sound_of; eauto.
    + apply orb_true_iff in Hok1 as [? | ?]; [left; auto | right; apply incl_b_sound; auto].
    + apply IH; auto.
Qed.

Theorem check_stmt_sound s :
  forall lp n n' a, check_stmt lp n s = Some (n', a) -> wt_stmt cl sg locals ret lp n s n' a.
Proof.
  induction s using stmt_ind'; intros lp n n' a Hc; rewrite check_stmt_unfold in Hc.
  - destruct (nth_error locals x) as [tx |] eqn:Hx; try discriminate.
    destruct (check_expr n e) as [t |] eqn:He; try discriminate.
    destruct (subb t tx) eqn:Hs; try discriminate.
    inversion Hc. subst. econstructor; eauto using check_expr_sound, subb_sound.
  - destruct (check_expr n o) as [to |] eqn:Hto.
    1: destruct to; try (destruct (field_ty cl c i) as [t |] eqn:Hf; try discriminate;
      destruct (check_class n o c && check_against n e t) eqn:He; try discriminate;
      apply andb_true_iff in He as [Ho He];
      inversion Hc; subst; econstructor; eauto using check_class_sound, check_against_sound; fail).
    + match goal with Hc : match union_field ?l i with _ => _ end = _ |- _ =>
        destruct (union_field l i) as [t |] eqn:Hu; try discriminate end.
      destruct (check_against n e t) eqn:He; try discriminate.
      inversion Hc. subst. eapply WT_SetFieldUnion; eauto using check_expr_sound, union_field_sound, check_against_sound.
    + destruct (field_ty cl c i) as [t |] eqn:Hf; try discriminate.
      destruct (check_class n o c && check_against n e t) eqn:He; try discriminate.
      apply andb_true_iff in He as [Ho He].
      inversion Hc. subst. econstructor; eauto using check_class_sound, check_against_sound.
  - destruct (check_expr n e) as [t |] eqn:He; try discriminate.
    inversion Hc. subst. econstructor. apply check_expr_sound. exact He.
  - destruct (check_against n c TBool) eqn:Hcc; try discriminate.
    destruct (check_stmts lp (narrow true c ++ n) s1) as [[n1 a1] |] eqn:H1; try discriminate.
    destruct (check_stmts lp (narrow false c ++ n) s2) as [[n2 a2] |] eqn:H2; try discriminate.
    inversion Hc. subst. econstructor; eauto using check_against_sound, check_stmts_sound_of,
      join_narrow_l, join_narrow_r.
  - simpl in Hc.
    destruct (check_against (loop_inv n body) c TBool) eqn:Hcc; try discriminate.
    destruct (check_stmts (Some (loop_inv n body, loop_inv n body))
                (narrow true c ++ loop_inv n body) body) as [[nb ab] |] eqn:H1; try discriminate.
    destruct (ab || incl_b (loop_inv n body) nb) eqn:Hab; try discriminate.
    inversion Hc. subst. econstructor; eauto using loop_inv_incl, check_against_sound,
      check_stmts_sound_of.
    apply orb_true_iff in Hab as [Hab | Hab]; [left; exact Hab | right; apply incl_b_sound; exact Hab].
  - simpl in Hc. destruct (nth_error locals x) as [[] |] eqn:Hx; try discriminate.
    destruct (check_against n lo TInt && check_against n hi TInt) eqn:Hab; try discriminate.
    apply andb_true_iff in Hab as [Ha Hb].
    destruct (check_stmts (Some (range_inv n x body, range_inv n x body)) (range_inv n x body) body)
      as [[nb ab] |] eqn:H1; try discriminate.
    destruct (ab || incl_b (range_inv n x body) nb) eqn:Hd; try discriminate.
    inversion Hc. subst. econstructor; eauto using range_inv_incl, range_inv_notin,
      check_against_sound, check_stmts_sound_of.
    apply orb_true_iff in Hd as [Hd | Hd]; [left; exact Hd | right; apply incl_b_sound; exact Hd].
  - destruct (check_expr n sl) as [[ | | | | | ? | ? | et | ? | ? | | ? ? | ?] |] eqn:Hl; try discriminate.
    destruct (check_against n si TInt && check_against n se et) eqn:Hie; try discriminate.
    apply andb_true_iff in Hie as [Hi He].
    inversion Hc. subst. eapply WT_SetIndex; eauto using check_expr_sound, check_against_sound.
  - simpl in Hc.
    destruct (nth_error locals ltmp) as [[ | | | | | ? | ? | et | ? | ? | | ? ? | ?] |] eqn:Ht; try discriminate;
    destruct (nth_error locals lk) as [[] |] eqn:Hk; try discriminate.
    destruct (nth_error locals lx) as [tx |] eqn:Hx; try discriminate.
    destruct (ty_eqb tx et) eqn:Hte; try discriminate. apply ty_eqb_eq in Hte. subst.
    destruct (check_stmts (Some (list_inv n lx lk body, list_inv n lx lk body)) (list_inv n lx lk body) body)
      as [[nb ab] |] eqn:H1; try discriminate.
    destruct (ab || incl_b (list_inv n lx lk body) nb) eqn:Hd; try discriminate.
    inversion Hc. subst. econstructor; eauto using list_inv_incl, list_inv_notin_x, list_inv_notin_k,
      check_stmts_sound_of.
    apply orb_true_iff in Hd as [Hd | Hd]; [left; exact Hd | right; apply incl_b_sound; exact Hd].
  - discriminate.
  - destruct (print_ok n args) eqn:Hp; try discriminate.
    destruct (print_ok_sound n args Hp) as (ts & Hts & Hpr).
    inversion Hc. subst. econstructor; eauto.
  - destruct e as [e |].
    + destruct (check_against n e ret) eqn:He; try discriminate.
      inversion Hc. subst. constructor. apply check_against_sound. exact He.
    + destruct (subb TNone ret) eqn:E; try discriminate.
      inversion Hc. subst. constructor. apply subb_sound. exact E.
  - inversion Hc. constructor.
  - match goal with
    | Hb : Forall _ body, Hh : Forall _ hs, Ho : Forall _ orelse, Hf : Forall _ fin |- _ =>
        rename Hb into IHb, Hh into IHh, Ho into IHo, Hf into IHf
    end.
    destruct (check_stmts lp n body) as [[nb ab] |] eqn:Hb; try discriminate.
    destruct (check_handlers lp (loop_inv n body) hs) as [rs |] eqn:Hh; try discriminate.
    destruct (check_stmts lp nb orelse) as [[no ao] |] eqn:Ho; try discriminate.
    cbv zeta in Hc. set (nj := join_all ((no, ao) :: rs)) in Hc.
    destruct ((ao || incl_b nj no) && handlers_ok nj rs) eqn:Hk; try discriminate.
    destruct (check_stmts lp nj fin) as [[nf af] |] eqn:Hf; try discriminate.
    destruct (check_stmts lp [] fin) as [[nr ar] |] eqn:Hr; try discriminate.
    destruct (fin_loop_ok lp (check_stmts lp (loop_lb lp) fin) (check_stmts lp (loop_lc lp) fin))
      eqn:Hl; try discriminate.
    inversion Hc. subst. apply andb_true_iff in Hk as [Hk1 Hk2].
    eapply WT_Try with (n0 := loop_inv n body) (nj := nj) (no := no).
    + eapply check_stmts_sound_of; eauto.
    + apply loop_inv_incl.
    + apply loop_inv_notin.
    + eapply check_handlers_sound_of; eauto.
    + eapply check_stmts_sound_of; eauto.
    + apply orb_true_iff in Hk1 as [? | ?]; [left; auto | right; apply incl_b_sound; auto].
    + eapply check_stmts_sound_of; eauto.
    + destruct lp as [[lc lb] |]; simpl in Hl.
      * destruct (check_stmts (Some (lc, lb)) lb fin) as [[nfb afb] |] eqn:Hfb; try discriminate.
        destruct (check_stmts (Some (lc, lb)) lc fin) as [[nfc afc] |] eqn:Hfc; try discriminate.
        apply andb_true_iff in Hl as [Hl1 Hl2].
        eapply WTF_Loop; try (eapply check_stmts_sound_of; eauto; fail).
        -- apply orb_true_iff in Hl1 as [? | ?]; [left; auto | right; apply incl_b_sound; auto].
        -- apply orb_true_iff in Hl2 as [? | ?]; [left; auto | right; apply incl_b_sound; auto].
      * eapply WTF_NoLoop. eapply check_stmts_sound_of; eauto.
  - destruct lp as [[lc lb] |]; try discriminate.
    destruct (incl_b lb n) eqn:Hi; try discriminate.
    inversion Hc. subst. constructor. apply incl_b_sound. exact Hi.
  - destruct lp as [[lc lb] |]; try discriminate.
    destruct (incl_b lc n) eqn:Hi; try discriminate.
    inversion Hc. subst. constructor. apply incl_b_sound. exact Hi.
  - inversion Hc. constructor.
Qed.

Corollary check_stmts_sound l lp n n' a :
  check_stmts lp n l = Some (n', a) -> wt_stmts cl sg locals ret lp n l n' a.
Proof.
  apply check_stmts_sound_of. apply Forall_forall. intros s _. apply check_stmt_sound.
Qed.

End Stmt.

End Check.

Definition check_func (cl : list cls) (sg : list sig) (f : func) : bool :=
  match check_stmts cl sg (flocals f) (fret f) None [] (fbody f) with
  | Some (_, a) => a || subb TNone (fret f)
  | None => false
  end.

Definition check_program (p : program) : bool :=
  forallb (check_func (classes p) (sigs p)) (funcs p).

Lemma check_func_sound cl sg f : check_func cl sg f = true -> wt_func cl sg f.
Proof.
  unfold check_func, wt_func.
  destruct (check_stmts cl sg (flocals f) (fret f) None [] (fbody f)) as [[n a] |] eqn:H;
    try discriminate.
  intros Ha. exists n, a. split; [apply check_stmts_sound; exact H |].
  apply orb_true_iff in Ha as [Ha | Ha]; [left; exact Ha | right; apply subb_sound; exact Ha].
Qed.

Theorem check_program_sound p : check_program p = true -> wt_program p.
Proof.
  unfold check_program, wt_program. intros H.
  apply Forall_forall. intros f Hf. apply check_func_sound.
  rewrite forallb_forall in H. auto.
Qed.
