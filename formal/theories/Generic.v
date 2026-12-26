(* SPDX-License-Identifier: MIT *)
(** * Generic functions, judged once

    The compiler checks a generic function's body once, its type parameters taken as types of which
    nothing is known, and the C++ compiler instantiates the template for each type arguments a call
    gives. So one judgement must do for all of them.

    A type parameter is an abstract type, [TParam i]: any value, used only as itself and by opaque
    parts. A generic function [gen] calls the program's other functions by their number, and generic
    ones, itself among them, by an entry of its table [gcalls]: a generic function and what stands
    for its type parameters, in terms of the caller's. An entry has the callee's signature with those types
    in it.

    A method of a generic class [Box[T]] is a function of the class's type parameters, its object
    first. [Box[T]] is a class of the body's own ([gcls]), numbered after the program's, its fields
    written with the parameters; in an instance it is one of the program's classes, whichever has the
    fields with the types in them. No test at run time tells two classes apart in the slice but a virtual call's
    table, which may therefore name the program's classes only ([virts]).

    - [instance_typed]: a function well typed so stays well typed with any types in place of its
      type parameters and classes of such fields in place of its own, calling functions of its entries' signatures with the same types in them;
    - [generics_sound]: a program made of functions of no type parameter and of instances of
      generic functions, the ones that their bodies need among them ([insts_closed]), is well typed, each
      generic body checked once ([gen_ok]). By type soundness it does not go wrong.

    An instance is the generic body with types in place of parameters: what is done with a value of
    a type parameter is an opaque part in it, whatever the type. *)

From Stdlib Require Import ZArith List Bool PeanoNat Lia.
From Snakehead.Formal Require Import Syntax Semantics Typing Checker.
Import ListNotations.

#[local] Set Warnings "-notation-for-abbreviation".

(** ** Types in place of type parameters *)

(** What stands for a type parameter, by its number. *)
Definition binding : Type := list (nat * ty).

Definition look (b : binding) (i : nat) : ty :=
  match find (fun p => Nat.eqb (fst p) i) b with Some p => snd p | None => TParam i end.

Section Inst.
Variable s : nat -> ty.
Variable c : nat -> nat.  (** the classes' numbers *)

Fixpoint inst (t : ty) : ty :=
  match t with
  | TParam i => s i
  | TClass k => TClass (c k)
  | TOptional k => TOptional (c k)
  | TList a => TList (inst a)
  | TDict a b => TDict (inst a) (inst b)
  | TTuple ts => TTuple (map inst ts)
  | TUnion ts => TUnion (map inst ts)
  | t => t
  end.

Definition inst_sig (g : sig) : sig := (map inst (fst g), inst (snd g)).
Definition inst_cls (k : cls) : cls := {| cfields := map inst (cfields k) |}.

Variable r : nat -> nat.  (** the functions' numbers *)

Definition inst_callee (f : callee) : callee :=
  match f with
  | Func f => Func (r f)
  | Ctor k s => Ctor (c k) s
  | Virt tbl t => Virt (map (fun p => (fst p, r (snd p))) tbl) (inst t)
  end.

Definition inst_op (o : xop) : xop :=
  match o with
  | XDictNew a b => XDictNew (inst a) (inst b)
  | XOpaque t ts rs bs => XOpaque (inst t) (map inst ts) rs bs
  | o => o
  end.

Fixpoint inst_expr (e : expr) : expr :=
  match e with
  | Int n => Int n | Bool b => Bool b | None_ => None_ | Local x => Local x | Str x => Str x | Global g => Global g
  | Arith op a b => Arith op (inst_expr a) (inst_expr b)
  | Neg a => Neg (inst_expr a)
  | Not a => Not (inst_expr a)
  | Compare op a b => Compare op (inst_expr a) (inst_expr b)
  | And a b => And (inst_expr a) (inst_expr b)
  | Or a b => Or (inst_expr a) (inst_expr b)
  | IfExp d a b => IfExp (inst_expr d) (inst_expr a) (inst_expr b)
  | Call f args => Call (inst_callee f) (map inst_expr args)
  | Field o k i => Field (inst_expr o) (c k) i
  | IsNone a b => IsNone (inst_expr a) b
  | NotNone a => NotNone (inst_expr a)
  | Concat a b => Concat (inst_expr a) (inst_expr b)
  | StrCompare op a b => StrCompare op (inst_expr a) (inst_expr b)
  | Len a => Len (inst_expr a)
  | Format parts => Format (map inst_expr parts)
  | ListLit t es => ListLit (inst t) (map inst_expr es)
  | Index a b => Index (inst_expr a) (inst_expr b)
  | Append a b => Append (inst_expr a) (inst_expr b)
  | X op args => X (inst_op op) (map inst_expr args)
  end.

Fixpoint inst_stmt (x : stmt) : stmt :=
  match x with
  | Assign x e => Assign x (inst_expr e)
  | SetField o k i e => SetField (inst_expr o) (c k) i (inst_expr e)
  | ExprStmt e => ExprStmt (inst_expr e)
  | If b a a' => If (inst_expr b) (map inst_stmt a) (map inst_stmt a')
  | While b a => While (inst_expr b) (map inst_stmt a)
  | ForRange x a b n body => ForRange x (inst_expr a) (inst_expr b) n (map inst_stmt body)
  | SetIndex l i e => SetIndex (inst_expr l) (inst_expr i) (inst_expr e)
  | ListLoop x tmp k body => ListLoop x tmp k (map inst_stmt body)
  | SetGlobal g e => SetGlobal g (inst_expr e)
  | Print args => Print (map inst_expr args)
  | Return e => Return (option_map inst_expr e)
  | Raise x => Raise x
  | Try body hs orelse fin =>
    Try (map inst_stmt body) (map (fun h => (fst h, map inst_stmt (snd h))) hs) (map inst_stmt orelse) (map inst_stmt fin)
  | Break => Break | Continue => Continue | Pass => Pass
  end.

Definition inst_func (f : func) : func :=
  {| fparams := map inst (fparams f); fextra := map inst (fextra f); fret := inst (fret f); fbody := map inst_stmt (fbody f) |}.

(** A virtual call's table finds a function by its receiver's class, so two classes of the body may
    not become one there: its classes are among the first [m], which keep their numbers. *)
Variable m : nat.

Definition virt_c (f : callee) : bool :=
  match f with Virt tbl _ => forallb (fun p => Nat.ltb (fst p) m) tbl | _ => true end.

Fixpoint virt_e (e : expr) : bool :=
  match e with
  | Arith _ a b | Compare _ a b | And a b | Or a b | Concat a b | StrCompare _ a b | Index a b | Append a b => virt_e a && virt_e b
  | Neg a | Not a | Field a _ _ | IsNone a _ | NotNone a | Len a => virt_e a
  | IfExp d a b => virt_e d && (virt_e a && virt_e b)
  | Call f args => virt_c f && forallb virt_e args
  | Format es | ListLit _ es | X _ es => forallb virt_e es
  | _ => true
  end.

Fixpoint virt_s (x : stmt) : bool :=
  match x with
  | Assign _ e | ExprStmt e | SetGlobal _ e | Return (Some e) => virt_e e
  | SetField o _ _ e => virt_e o && virt_e e
  | If b a a' => virt_e b && (forallb virt_s a && forallb virt_s a')
  | While b a => virt_e b && forallb virt_s a
  | ForRange _ a b _ body => virt_e a && (virt_e b && forallb virt_s body)
  | SetIndex l i e => virt_e l && (virt_e i && virt_e e)
  | ListLoop _ _ _ body => forallb virt_s body
  | Print args => forallb virt_e args
  | Try body hs orelse fin => forallb virt_s body && (forallb (fun h => forallb virt_s (snd h)) hs && (forallb virt_s orelse && forallb virt_s fin))
  | _ => true
  end.

(** ** Subtyping, and what a test tells *)

Fixpoint sub_inst t u (H : sub t u) {struct H} : sub (inst t) (inst u).
Proof.
  destruct H.
  - apply Sub_Refl.
  - apply Sub_ClassOpt.
  - apply Sub_NoneOpt.
  - apply Sub_Union, in_map. assumption.
  - apply Sub_Unions. intros x Hx. apply in_map_iff in Hx as (y & <- & Hy). apply in_map. auto.
  - apply Sub_OptUnion; [apply (in_map inst ts (TClass c0)) | apply (in_map inst ts TNone)]; assumption.
  - apply Sub_Any.
  - apply Sub_Member with (inst u); [apply in_map; assumption | apply sub_inst; assumption].
  - apply Sub_Each. induction H; constructor; [apply sub_inst; assumption | assumption].
  - apply Sub_Tuple. induction H; constructor; [apply sub_inst; assumption | assumption].
Defined.

Lemma kinds_inst t : incl (tkinds (inst t)) (tkinds t).
Proof.
  induction t using ty_ind'; simpl; try apply incl_refl.
  - rewrite flat_map_concat_map, map_map, <- flat_map_concat_map. intros k Hk. apply in_flat_map in Hk as (t & Ht & Hk).
    apply in_flat_map. exists t. split; [exact Ht |]. rewrite Forall_forall in H. exact (H t Ht k Hk).
  - intros k _. destruct k; simpl; tauto.
Qed.

Lemma compat_inst n x t : compat n x (inst t) = true -> compat n x t = true.
Proof. unfold compat. rewrite !existsb_exists. intros (k & Hk & E). exists k. split; [apply kinds_inst, Hk | exact E]. Qed.

Lemma narrow_inst e : forall b, narrow b (inst_expr e) = narrow b e.
Proof.
  induction e using expr_ind'; intros bb; simpl; try reflexivity.
  - apply IHe.
  - rewrite IHe1, IHe2, IHe1, IHe2. reflexivity.
  - rewrite IHe1, IHe2, IHe1, IHe2. reflexivity.
  - destruct e; reflexivity.
  - destruct op; simpl; try reflexivity. destruct args as [| a [| ? ?]]; simpl; try reflexivity; destruct a; reflexivity.
Qed.

Lemma classes_inst t ds : classes_of t = Some ds -> classes_of (inst t) = Some (map c ds).
Proof.
  destruct t; simpl; try discriminate; [intros [= <-]; reflexivity |].
  revert ds. induction ts as [| u ts IH]; intros ds; simpl; [intros [= <-]; reflexivity |].
  destruct u; try discriminate. destruct (fold_right _ (Some []) ts) as [ds' |] eqn:E; [| discriminate].
  intros [= <-]. simpl. rewrite (IH ds' eq_refl). reflexivity.
Qed.

Lemma printable_inst t : printable t -> printable (inst t).
Proof. intros [-> | [-> | [-> | ->]]]; simpl; unfold printable; tauto. Qed.

Lemma printables_inst ts : Forall printable ts -> Forall printable (map inst ts).
Proof. intros H. apply Forall_map. eapply Forall_impl; [exact printable_inst | exact H]. Qed.

Lemma alt_inst a b k : map inst (alt a b k) = alt (inst a) (inst b) k.
Proof. revert a b. induction k; intros a b; simpl; [reflexivity | rewrite IHk; reflexivity]. Qed.

(** ** Expressions *)

Variables (cl cl' : list cls) (sg sg' : list sig) (locals : list ty).
(** The functions called have the signatures, with the types in them. *)
Hypothesis Hsg : forall f g, nth_error sg f = Some g -> nth_error sg' (r f) = Some (inst_sig g).
(** Each class becomes one whose fields have its fields' types, with the types in them. *)
Hypothesis Hcl : forall k f, nth_error cl k = Some f -> nth_error cl' (c k) = Some (inst_cls f).
Hypothesis Hm : forall k, k < m -> c k = k.
Let locals' := map inst locals.

Lemma local_inst x t : nth_error locals x = Some t -> nth_error locals' x = Some (inst t).
Proof. intros H. unfold locals'. rewrite nth_error_map, H. reflexivity. Qed.

Lemma field_inst k i t : field_ty cl k i = Some t -> field_ty cl' (c k) i = Some (inst t).
Proof.
  unfold field_ty. destruct (nth_error cl k) eqn:E; [| discriminate]. rewrite (Hcl _ _ E). simpl.
  intros H. rewrite nth_error_map, H. reflexivity.
Qed.

Lemma vlookup_inst tbl d f : vlookup tbl d = Some f -> vlookup (map (fun p => (fst p, r (snd p))) tbl) d = Some (r f).
Proof.
  unfold vlookup. induction tbl as [| [k g] tbl IH]; simpl; [discriminate |].
  destruct (Nat.eqb k d); simpl; [intros [= <-]; reflexivity | exact IH].
Qed.

Lemma vlookup_in tbl d f : vlookup tbl d = Some f -> forallb (fun p => Nat.ltb (fst p) m) tbl = true -> d < m.
Proof.
  unfold vlookup. induction tbl as [| [k g] tbl IH]; simpl; [discriminate |]. intros H V. apply andb_true_iff in V as [V1 V2].
  destruct (Nat.eqb k d) eqn:E; [| exact (IH H V2)]. apply Nat.eqb_eq in E. apply Nat.ltb_lt in V1. lia.
Qed.

Lemma fields_union ts i t : Forall (fun u => exists d, u = TClass d /\ field_ty cl d i = Some t) ts ->
  Forall (fun u => exists d, u = TClass d /\ field_ty cl' d i = Some (inst t)) (map inst ts).
Proof.
  intros H. induction H as [| u ts (d & -> & E) _ IH]; simpl; constructor; [| exact IH].
  exists (c d). split; [reflexivity | apply field_inst, E].
Qed.

Ltac parts V := simpl in V; repeat match goal with H : (_ && _)%bool = true |- _ => apply andb_true_iff in H as [? ?] end.

(** (an induction on the derivation, and on the lists of them in it) *)
Ltac each n IH F V :=
  exact ((fix go es0 ts0 (F0 : Forall2 (wt_expr cl sg locals n) es0 ts0) {struct F0} : forallb virt_e es0 = true -> Forall2 (wt_expr cl' sg' locals' n) (map inst_expr es0) (map inst ts0) :=
    match F0 in Forall2 _ es1 ts1 return forallb virt_e es1 = true -> Forall2 (wt_expr cl' sg' locals' n) (map inst_expr es1) (map inst ts1) with
    | Forall2_nil _ => fun _ => Forall2_nil _
    | Forall2_cons e1 t1 H1' F1 => fun V1 => Forall2_cons _ _ (IH _ _ _ H1' (proj1 (andb_prop _ _ V1))) (go _ _ F1 (proj2 (andb_prop _ _ V1)))
    end) _ _ F V).

Theorem expr_inst n e t : wt_expr cl sg locals n e t -> virt_e e = true -> wt_expr cl' sg' locals' n (inst_expr e) (inst t).
Proof.
  revert n e t. fix IH 4. intros n e t H V. destruct H; cbn [inst_expr inst inst_callee inst_op map].
  - eapply WT_Sub; [apply (IH _ _ _ H V) | apply sub_inst; assumption].
  - constructor.
  - constructor.
  - constructor.
  - apply WT_Local, local_inst. assumption.
  - apply WT_LocalNarrowed; [exact (local_inst _ _ H) | assumption].
  - eapply WT_LocalMember; [exact H | exact (local_inst _ _ H0) | apply in_map; assumption |].
    intros t' Ht' C. apply in_map_iff in Ht' as (u & <- & Hu). rewrite (H2 u Hu (compat_inst n0 x u C)). reflexivity.
  - eapply WT_Sub; [eapply WT_LocalMembers; [exact (local_inst _ _ H) | exact H0] |]. apply Sub_Unions. intros u Hu.
    apply filter_In in Hu as [Hu C]. apply in_map_iff in Hu as (w & <- & Hw). apply in_map, filter_In.
    split; [exact Hw | exact (compat_inst n0 x w C)].
  - parts V. apply WT_Arith; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - apply WT_Neg, (IH _ _ _ H V).
  - apply WT_Not, (IH _ _ _ H V).
  - parts V. apply WT_Compare; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - parts V. apply WT_And; [apply (IH _ _ _ H) | rewrite narrow_inst; apply (IH _ _ _ H0)]; assumption.
  - parts V. apply WT_Or; [apply (IH _ _ _ H) | rewrite narrow_inst; apply (IH _ _ _ H0)]; assumption.
  - parts V. apply WT_IfExp; [apply (IH _ _ _ H) | rewrite narrow_inst; apply (IH _ _ _ H0) | rewrite narrow_inst; apply (IH _ _ _ H1)]; assumption.
  - (* a call *)
    eapply WT_Call; [exact (Hsg _ _ H) |]. cbn [fst]. each n IH H0 V.
  - (* a virtual one: the receiver's classes are in the table, so they keep their numbers *)
    simpl in V. apply andb_true_iff in V as [Vt V]. apply andb_true_iff in V as [V0 V].
    eapply WT_CallVirt with (ps := map inst ps); [exact (IH _ _ _ H V0) | exact (classes_inst _ _ H0) | |].
    + apply Forall_forall. intros d' Hd. apply in_map_iff in Hd as (d & <- & Hd). rewrite Forall_forall in H1.
      destruct (H1 d Hd) as (f & p0 & r' & L & Sg & S1 & S2). rewrite (Hm d (vlookup_in _ _ _ L Vt)).
      exists (r f), (inst p0), (inst r'). split; [apply vlookup_inst, L |]. split; [exact (Hsg _ _ Sg) |].
      split; [| exact (sub_inst _ _ S2)]. pose proof (sub_inst _ _ S1) as S1'. simpl in S1'. rewrite (Hm d (vlookup_in _ _ _ L Vt)) in S1'. exact S1'.
    + each n IH H2 V.
  - eapply WT_Ctor with (k := inst_cls k); [exact (Hcl _ _ H) |]. simpl. each n IH H0 V.
  - eapply WT_Field; [apply (IH _ _ _ H V) | apply field_inst; assumption].
  - eapply WT_FieldUnion; [exact (IH _ _ _ H V) | exact (fields_union _ _ _ H0)].
  - eapply WT_IsNone. apply (IH _ _ _ H V).
  - eapply WT_IsNoneAny. apply (IH _ _ _ H V).
  - apply WT_NotNone, (IH _ _ _ H V).
  - assert (E' : map inst (filter (fun t => match t with TNone => false | _ => true end) ts) = filter (fun t => match t with TNone => false | _ => true end) (map inst ts)).
    { clear H. induction H0 as [| t ts [-> | (d & ->)] _ IHts]; simpl; [reflexivity | exact IHts | rewrite IHts; reflexivity]. }
    rewrite E'. apply WT_NotNoneUnion; [exact (IH _ _ _ H V) |].
    clear - H0. induction H0 as [| t ts [-> | (d & ->)] _ IHts]; simpl; constructor; eauto.
  - constructor.
  - parts V. apply WT_Concat; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - parts V. apply WT_StrCompare; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - apply WT_Len, (IH _ _ _ H V).
  - eapply WT_LenList, (IH _ _ _ H V).
  - eapply WT_Format with (ts := map inst ts).
    + each n IH H V.
    + apply printables_inst. assumption.
  - apply WT_ListLit. simpl in V. revert es H V. fix go 2. intros es H V. destruct H; simpl; constructor.
    + apply IH; [assumption | exact (proj1 (andb_prop _ _ V))].
    + apply go; [assumption | exact (proj2 (andb_prop _ _ V))].
  - parts V. eapply WT_Index; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - parts V. eapply WT_Append; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - constructor.
  - apply WT_Tuple. each n IH H V.
  - parts V. eapply WT_TupleGet; [apply (IH _ _ _ H); assumption | rewrite nth_error_map, H0; reflexivity].
  - assert (E : inst t = t) by (destruct k; simpl in H0; try discriminate; injection H0 as <-; reflexivity).
    parts V. rewrite E. eapply WT_AnyGet; [apply (IH _ _ _ H); assumption | exact H0].
  - apply WT_DictNew. rewrite length_map, <- alt_inst. each n IH H V.
  - parts V. eapply WT_DictGet; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - parts V. eapply WT_DictSet; [apply (IH _ _ _ H) | apply (IH _ _ _ H0) | apply (IH _ _ _ H1)]; assumption.
  - parts V. eapply WT_DictHas; [apply (IH _ _ _ H) | apply (IH _ _ _ H0)]; assumption.
  - parts V. eapply WT_DictLen. apply (IH _ _ _ H). assumption.
  - parts V. eapply WT_DictKeys. apply (IH _ _ _ H). assumption.
  - parts V. eapply WT_IsKind. apply (IH _ _ _ H). assumption.
  - apply WT_Opaque. each n IH H V.
Qed.

(** ** Statements *)

Lemma each_inst n args ts :
  Forall2 (wt_expr cl sg locals n) args ts -> forallb virt_e args = true -> Forall2 (wt_expr cl' sg' locals' n) (map inst_expr args) (map inst ts).
Proof. induction 1; simpl; intros V; constructor; apply andb_true_iff in V as [V1 V2]; auto using expr_inst. Qed.

Scheme wt_stmt_m := Minimality for wt_stmt Sort Prop
  with wt_stmts_m := Minimality for wt_stmts Sort Prop
  with wt_handlers_m := Minimality for wt_handlers Sort Prop
  with wt_fin_m := Minimality for wt_fin Sort Prop.
Combined Scheme wt_all from wt_stmt_m, wt_stmts_m, wt_handlers_m, wt_fin_m.

Lemma assigned_inst x : assigned_stmt (inst_stmt x) = assigned_stmt x.
Proof.
  assert (L : forall l, Forall (fun x => assigned_stmt (inst_stmt x) = assigned_stmt x) l ->
            (fix go (l : list stmt) : list nat := match l with [] => [] | x :: l' => assigned_stmt x ++ go l' end) (map inst_stmt l)
            = (fix go (l : list stmt) : list nat := match l with [] => [] | x :: l' => assigned_stmt x ++ go l' end) l).
  { induction 1 as [| y l E _ IHl]; [reflexivity |]. cbn [map]. rewrite E, IHl. reflexivity. }
  induction x using stmt_ind'; cbn [inst_stmt assigned_stmt]; try reflexivity; rewrite ?L by assumption; try reflexivity.
  f_equal. f_equal. rewrite map_map. simpl.
  match goal with Hh : Forall _ hs |- _ => induction Hh as [| h hs Eh _ IHh]; [reflexivity |] end.
  simpl. rewrite (L _ Eh). f_equal. exact IHh.
Qed.

Lemma assigned_all_inst l : assigned (map inst_stmt l) = assigned l.
Proof. induction l as [| x l IH]; simpl; [reflexivity | rewrite assigned_inst, IH; reflexivity]. Qed.

Variable ret : ty.
Let ret' := inst ret.

Lemma stmts_inst :
  (forall lp n x n' a, wt_stmt cl sg locals ret lp n x n' a -> virt_s x = true -> wt_stmt cl' sg' locals' ret' lp n (inst_stmt x) n' a) /\
  (forall lp n l n' a, wt_stmts cl sg locals ret lp n l n' a -> forallb virt_s l = true -> wt_stmts cl' sg' locals' ret' lp n (map inst_stmt l) n' a) /\
  (forall lp n hs nj a, wt_handlers cl sg locals ret lp n hs nj a -> forallb (fun h => forallb virt_s (snd h)) hs = true ->
     wt_handlers cl' sg' locals' ret' lp n (map (fun h => (fst h, map inst_stmt (snd h))) hs) nj a) /\
  (forall lp l, wt_fin cl sg locals ret lp l -> forallb virt_s l = true -> wt_fin cl' sg' locals' ret' lp (map inst_stmt l)).
Proof.
  apply (wt_all cl sg locals ret); intros; cbn [inst_stmt map option_map fst snd];
    try match goal with V : virt_s _ = true |- _ => parts V | V : forallb _ (_ :: _) = true |- _ => parts V end.
  - (* [x = e]: where [e]'s type is an object's or a plain value's only once instantiated, the fact it would give is left out *)
    assert (C : told x tx t = told x (inst tx) (inst t) \/ told x tx t = []) by 
      (destruct tx; simpl; auto; destruct t; simpl; auto;
       match goal with |- (if forallb is_class ?ts then _ else _) = _ \/ _ =>
         destruct (forallb is_class ts) eqn:Hc; [left | right; reflexivity];
         assert (Hall : forallb is_class (map inst ts) = true)
           by (apply forallb_forall; intros a Ha; apply in_map_iff in Ha as (b & <- & Hb);
               pose proof (proj1 (forallb_forall _ _) Hc b Hb) as Hk; destruct b; try discriminate Hk; reflexivity);
         rewrite Hall; reflexivity
       end).
    destruct C as [C | C].
    + assert (E : assign_narrow x tx t n = assign_narrow x (inst tx) (inst t) n) by (unfold assign_narrow; rewrite C; reflexivity).
      rewrite E. eapply WT_Assign; [exact (local_inst _ _ H) | apply (expr_inst _ _ _ H0); assumption | exact (sub_inst _ _ H1)].
    + assert (E : assign_narrow x tx t n = assign_narrow x (inst tx) (TUnion [TUnion [inst t]]) n) by (unfold assign_narrow; rewrite C; destruct (inst tx); reflexivity).
      rewrite E. eapply WT_Assign; [exact (local_inst _ _ H) | |].
      * eapply WT_Sub; [apply (expr_inst _ _ _ H0); assumption |].
        apply Sub_Member with (u := TUnion [inst t]); [left; reflexivity | apply Sub_Union; left; reflexivity].
      * apply Sub_Each. constructor; [| constructor]. apply Sub_Each. constructor; [exact (sub_inst _ _ H1) | constructor].
  - eapply WT_SetField; [apply (expr_inst _ _ _ H) | exact (field_inst _ _ _ H0) | apply (expr_inst _ _ _ H1)]; assumption.
  - eapply WT_SetFieldUnion; [apply (expr_inst _ _ _ H) | exact (fields_union _ _ _ H0) | apply (expr_inst _ _ _ H1)]; assumption.
  - eapply WT_ExprStmt. apply (expr_inst _ _ _ H); assumption.
  - eapply WT_If; [apply (expr_inst _ _ _ H); assumption | rewrite narrow_inst; eauto | rewrite narrow_inst; eauto | assumption | assumption].
  - eapply WT_While with (inv := inv); [exact H | apply (expr_inst _ _ _ H0); assumption | rewrite narrow_inst; eauto | assumption | rewrite narrow_inst; assumption].
  - eapply WT_ForRange; [exact (local_inst _ _ H) | apply (expr_inst _ _ _ H0); assumption | apply (expr_inst _ _ _ H1); assumption | assumption | assumption | eauto | assumption].
  - eapply WT_SetIndex; [apply (expr_inst _ _ _ H) | apply (expr_inst _ _ _ H0) | apply (expr_inst _ _ _ H1)]; assumption.
  - eapply WT_ListLoop; [exact (local_inst _ _ H) | exact (local_inst _ _ H0) | exact (local_inst _ _ H1) | assumption | assumption | assumption | eauto | assumption].
  - eapply WT_Print with (ts := map inst ts).
    + apply each_inst; assumption.
    + apply printables_inst. assumption.
  - apply WT_ReturnNone. exact (sub_inst _ _ H).
  - apply WT_Return. apply (expr_inst _ _ _ H); assumption.
  - apply WT_Raise.
  - eapply WT_Try; try eassumption; eauto. rewrite assigned_all_inst. assumption.
  - apply WT_Break. assumption.
  - apply WT_Continue. assumption.
  - apply WT_Pass.
  - apply WT_Nil.
  - eapply WT_Cons; eauto.
  - apply WTH_Nil.
  - eapply WTH_Cons; eauto.
  - eapply WTF_NoLoop; eauto.
  - eapply WTF_Loop; eauto.
Qed.

End Inst.

(** Whether a body's virtual calls keep to the first [m] classes. *)
Definition virts (m : nat) (f : func) : bool := forallb (virt_s m) (fbody f).

(** A function well typed with its type parameters abstract is well typed with any types in their
    place, and with any class in place of one of its own whose fields are so. *)
Theorem instance_typed s c r m cl cl' sg sg' f :
  (forall g t, nth_error sg g = Some t -> nth_error sg' (r g) = Some (inst_sig s c t)) ->
  (forall k d, nth_error cl k = Some d -> nth_error cl' (c k) = Some (inst_cls s c d)) ->
  (forall k, k < m -> c k = k) -> virts m f = true ->
  wt_func cl sg f -> wt_func cl' sg' (inst_func s c r f).
Proof.
  intros Hsg Hcl Hm V (n & a & W & E). exists n, a. unfold flocals, inst_func; simpl. rewrite <- map_app. split.
  - exact (proj1 (proj2 (stmts_inst s c r m cl cl' sg sg' (flocals f) Hsg Hcl Hm (fret f))) _ _ _ _ _ W V).
  - destruct E as [E | E]; [left; exact E | right; exact (sub_inst s c _ _ E)].
Qed.

(** ** A program of functions and instances of generic ones *)

(** What an instance puts in: types for the type parameters, and for each class of the body's own
    (a generic class's instance that names them: [Box[T]]) the program's class it is. *)
Notation args := (binding * list nat)%type.

Record gen : Type := {
  gbody : func;
  gcls : list cls;  (** its own classes, numbered after the program's: their fields *)
  gcalls : list (nat * args)  (** its calls of generic functions, by the number after the program's own functions *)
}.

(** Types without the parameters of any function: their abstract types are numbered from [base]. *)
Section Program.
Variable base : nat.
Variable cl : list cls.  (** the program's classes, the instances of its generic ones among them *)
Variable mono : list func.  (** the program's functions that are not generic *)
Variable gens : list gen.

(** Its parameters among [ok], its classes the first [m]. *)
Fixpoint closed_in (ok : nat -> bool) (m : nat) (t : ty) : bool :=
  match t with
  | TParam i => ok i || Nat.leb base i
  | TClass k | TOptional k => Nat.ltb k m
  | TList a => closed_in ok m a
  | TDict a b => closed_in ok m a && closed_in ok m b
  | TTuple ts | TUnion ts => forallb (closed_in ok m) ts
  | _ => true
  end.

Definition none : nat -> bool := fun _ => false.
Definition bound_in (b : binding) (i : nat) : bool := existsb (fun p => Nat.eqb (fst p) i) b.

Definition sig_closed (ok : nat -> bool) (m : nat) (g : sig) : bool := forallb (closed_in ok m) (fst g) && closed_in ok m (snd g).

(** The parameters bound are parameters. *)
Definition binds (b : binding) : bool := forallb (fun p => Nat.ltb (fst p) base) b.

(** The program's class for each number. *)
Definition cnum (ks : list nat) (k : nat) : nat := if Nat.ltb k (length cl) then k else nth (k - length cl) ks k.

Definition put (a : args) : ty -> ty := inst (look (fst a)) (cnum (snd a)).

Definition apply_to (s : nat -> ty) (c : nat -> nat) (a : args) : args :=
  (map (fun p => (fst p, inst s c (snd p))) (fst a), map c (snd a)).

(** What an entry's callee takes and gives, in the caller's terms. *)
Definition entry_sig (e : nat * args) : option sig :=
  match nth_error gens (fst e) with
  | Some g =>
    if binds (fst (snd e)) && Nat.eqb (length (snd (snd e))) (length (gcls g))
       && sig_closed (bound_in (fst (snd e))) (length cl + length (gcls g)) (fsig (gbody g))
    then Some (inst_sig (look (fst (snd e))) (cnum (snd (snd e))) (fsig (gbody g))) else None
  | None => None
  end.

Fixpoint all_some {A} (l : list (option A)) : option (list A) :=
  match l with
  | [] => Some []
  | x :: l => match x, all_some l with Some x, Some l => Some (x :: l) | _, _ => None end
  end.

(** The one judgement of a generic function. *)
Definition gen_ok (g : gen) : bool :=
  virts (length cl) (gbody g) &&
  match all_some (map entry_sig (gcalls g)) with
  | Some es => check_func (cl ++ gcls g) (map fsig mono ++ es) (gbody g)
  | None => false
  end.

(** *** The instances *)

Fixpoint tys_eqb (a b : list ty) : bool :=
  match a, b with [], [] => true | t :: a, u :: b => ty_eqb t u && tys_eqb a b | _, _ => false end.

Fixpoint nats_eqb (a b : list nat) : bool :=
  match a, b with [], [] => true | i :: a, j :: b => Nat.eqb i j && nats_eqb a b | _, _ => false end.

Fixpoint binding_eqb (a b : binding) : bool :=
  match a, b with
  | [], [] => true
  | p :: a, q :: b => Nat.eqb (fst p) (fst q) && ty_eqb (snd p) (snd q) && binding_eqb a b
  | _, _ => false
  end.

Definition same_inst (a b : nat * args) : bool :=
  Nat.eqb (fst a) (fst b) && binding_eqb (fst (snd a)) (fst (snd b)) && nats_eqb (snd (snd a)) (snd (snd b)).

Fixpoint place (x : nat * args) (l : list (nat * args)) : nat :=
  match l with [] => 0 | y :: l => if same_inst x y then 0 else S (place x l) end.

(** The number of the function that a body's call [k] is of, in the instance [a]. *)
Definition resolve (insts : list (nat * args)) (g : gen) (a : args) (k : nat) : nat :=
  if Nat.ltb k (length mono) then k
  else match nth_error (gcalls g) (k - length mono) with
       | Some (h, a') => length mono + place (h, apply_to (look (fst a)) (cnum (snd a)) a') insts
       | None => k
       end.

Definition instance (insts : list (nat * args)) (i : nat * args) : func :=
  match nth_error gens (fst i) with
  | Some g => inst_func (look (fst (snd i))) (cnum (snd (snd i))) (resolve insts g (snd i)) (gbody g)
  | None => {| fparams := []; fextra := []; fret := TNone; fbody := [] |}
  end.

(** The program's class [k] has the fields of the body's own class [row], with the instance's types. *)
Definition row_ok (a : args) (row : cls) (k : nat) : bool :=
  match nth_error cl k with Some d => tys_eqb (cfields d) (map (put a) (cfields row)) | None => false end.

Fixpoint rows_ok (a : args) (rows : list cls) (ks : list nat) : bool :=
  match rows, ks with
  | [], [] => true
  | row :: rows, k :: ks => row_ok a row k && rows_ok a rows ks
  | _, _ => false
  end.

(** Each instance is of a generic function, its classes are what the body takes them for, and the
    ones its body calls are there. *)
Definition insts_closed (insts : list (nat * args)) : bool :=
  forallb (fun i =>
    binds (fst (snd i)) &&
    match nth_error gens (fst i) with
    | Some g => rows_ok (snd i) (gcls g) (snd (snd i))
                && forallb (fun e => existsb (same_inst (fst e, apply_to (look (fst (snd i))) (cnum (snd (snd i))) (snd e))) insts) (gcalls g)
    | None => false
    end) insts.

(** The program: its functions, then the instances. *)
Definition expanded (insts : list (nat * args)) : list func := mono ++ map (instance insts) insts.

Definition closed_ok : bool :=
  forallb (fun k => forallb (closed_in none (length cl)) (cfields k)) cl && forallb (fun f => sig_closed none (length cl) (fsig f)) mono.

(** *** It is well typed *)

Lemma inst_ext s c s' c' ok m t : closed_in ok m t = true ->
  (forall i, ok i || Nat.leb base i = true -> s i = s' i) -> (forall k, k < m -> c k = c' k) -> inst s c t = inst s' c' t.
Proof.
  intros H E Ec. induction t using ty_ind'; simpl in *; try reflexivity.
  - f_equal. apply Ec, Nat.ltb_lt, H.
  - f_equal. apply Ec, Nat.ltb_lt, H.
  - rewrite IHt by exact H. reflexivity.
  - f_equal. match goal with F : Forall _ ts |- _ => induction F as [| u us Hu _ IHu]; simpl in *; [reflexivity |] end.
    apply andb_true_iff in H as [Ha Hb]. rewrite Hu, IHu by assumption. reflexivity.
  - f_equal. match goal with F : Forall _ ts |- _ => induction F as [| u us Hu _ IHu]; simpl in *; [reflexivity |] end.
    apply andb_true_iff in H as [Ha Hb]. rewrite Hu, IHu by assumption. reflexivity.
  - apply andb_true_iff in H as [Ha Hb]. rewrite IHt1, IHt2 by assumption. reflexivity.
  - apply E, H.
Qed.

Lemma inst_id t : inst TParam (fun k => k) t = t.
Proof.
  induction t using ty_ind'; simpl; try congruence;
    f_equal; induction H; simpl; congruence.
Qed.

Lemma inst_inst s c s' c' t : inst s c (inst s' c' t) = inst (fun i => inst s c (s' i)) (fun k => c (c' k)) t.
Proof.
  induction t using ty_ind'; simpl; try congruence;
    f_equal; rewrite map_map; induction H; simpl; congruence.
Qed.

Lemma look_free b i : binds b = true -> Nat.leb base i = true -> look b i = TParam i.
Proof.
  intros B L. unfold look. destruct (find _ b) as [p |] eqn:F; [| reflexivity]. apply find_some in F as [Hp E].
  unfold binds in B. rewrite forallb_forall in B. specialize (B p Hp). apply Nat.ltb_lt in B. apply Nat.eqb_eq in E. apply Nat.leb_le in L. lia.
Qed.

Lemma cnum_own ks k : k < length cl -> cnum ks k = k.
Proof. intros H. unfold cnum. apply Nat.ltb_lt in H. rewrite H. reflexivity. Qed.

Lemma closed_same a t : binds (fst a) = true -> closed_in none (length cl) t = true -> put a t = t.
Proof.
  intros B C. rewrite <- (inst_id t) at 2. eapply inst_ext; [exact C | |].
  - intros i Hi. simpl in Hi. apply look_free; assumption.
  - intros k. apply cnum_own.
Qed.

Lemma closed_all a ts : binds (fst a) = true -> forallb (closed_in none (length cl)) ts = true -> map (put a) ts = ts.
Proof.
  intros B C. rewrite <- (map_id ts) at 2. apply map_ext_in. intros t Ht. rewrite forallb_forall in C. apply closed_same; auto.
Qed.

Lemma look_apply s c b ks i : bound_in b i = true -> look (fst (apply_to s c (b, ks))) i = inst s c (look b i).
Proof.
  unfold look, apply_to, bound_in. simpl. induction b as [| [j t] b IH]; simpl; [discriminate |].
  destruct (Nat.eqb j i); [reflexivity | exact IH].
Qed.

(** An entry's signature, with the caller's types in it, is the callee's with the instance's. *)
Lemma compose a a' t : binds (fst a) = true -> binds (fst a') = true ->
  closed_in (bound_in (fst a')) (length cl + length (snd a')) t = true ->
  put a (put a' t) = put (apply_to (look (fst a)) (cnum (snd a)) a') t.
Proof.
  destruct a as [b ks], a' as [b' ks']. simpl. intros B B' C. unfold put at 1 2. simpl. rewrite inst_inst. eapply inst_ext; [exact C | |].
  - intros i Hi. simpl in Hi. destruct (bound_in b' i) eqn:E; [symmetry; apply look_apply, E |]. simpl in Hi.
    rewrite (look_free b' i B' Hi). simpl. rewrite (look_free b i B Hi). symmetry.
    apply look_free; [| exact Hi]. unfold binds in *. clear - B'. induction b' as [| p b' IH]; simpl in *; [reflexivity |].
    apply andb_true_iff in B' as [Ha Hb]. rewrite Ha, IH by exact Hb. reflexivity.
  - intros k Hk. simpl. unfold cnum at 2 3. destruct (Nat.ltb_spec k (length cl)) as [L | L]; [apply cnum_own, L |].
    rewrite (nth_indep (map _ ks') k (cnum ks k)) by (rewrite length_map; lia). rewrite map_nth. reflexivity.
Qed.

Lemma tys_eqb_eq a b : tys_eqb a b = true -> a = b.
Proof.
  revert b. induction a as [| t a IH]; destruct b as [| u b]; simpl; try discriminate; [reflexivity |].
  intros H. apply andb_true_iff in H as [H1 H2]. apply ty_eqb_eq in H1. rewrite (IH b H2). congruence.
Qed.

Lemma nats_eqb_eq a b : nats_eqb a b = true -> a = b.
Proof.
  revert b. induction a as [| t a IH]; destruct b as [| u b]; simpl; try discriminate; [reflexivity |].
  intros H. apply andb_true_iff in H as [H1 H2]. apply Nat.eqb_eq in H1. rewrite (IH b H2). congruence.
Qed.

Lemma binding_eqb_eq a b : binding_eqb a b = true -> a = b.
Proof.
  revert b. induction a as [| [i t] a IH]; destruct b as [| [j u] b]; simpl; try discriminate; [reflexivity |].
  intros H. apply andb_true_iff in H as [H H2]. apply andb_true_iff in H as [H0 H1].
  apply Nat.eqb_eq in H0. apply ty_eqb_eq in H1. rewrite (IH b H2). congruence.
Qed.

Lemma place_ok x l : existsb (same_inst x) l = true -> nth_error l (place x l) = Some x.
Proof.
  induction l as [| y l IH]; simpl; [discriminate |]. destruct (same_inst x y) eqn:E; simpl; [| exact IH].
  intros _. unfold same_inst in E. apply andb_true_iff in E as [E E3]. apply andb_true_iff in E as [E1 E2].
  apply Nat.eqb_eq in E1. apply binding_eqb_eq in E2. apply nats_eqb_eq in E3.
  destruct x as [? [? ?]], y as [? [? ?]]; simpl in *; congruence.
Qed.

Lemma all_some_nth {A} (l : list (option A)) l' k : all_some l = Some l' -> nth_error l k = option_map Some (nth_error l' k).
Proof.
  revert l' k. induction l as [| x l IH]; intros l' k; simpl; [intros [= <-]; destruct k; reflexivity |].
  destruct x as [x |]; [| discriminate]. destruct (all_some l) as [m |]; [| discriminate]. intros [= <-]. destruct k; simpl; [reflexivity | apply IH; reflexivity].
Qed.

Lemma rows_nth a rows ks j row : rows_ok a rows ks = true -> nth_error rows j = Some row ->
  forall d, nth_error cl (nth j ks d) = Some (inst_cls (look (fst a)) (cnum (snd a)) row).
Proof.
  revert ks j. induction rows as [| w rows IH]; intros ks j; [destruct j; discriminate |].
  destruct ks as [| k ks]; [discriminate |]. simpl.
  intros H. apply andb_true_iff in H as [H1 H2]. destruct j; simpl; [| apply IH; exact H2]. intros [= ->] _. unfold row_ok in H1.
  destruct (nth_error cl k) as [[fs] |]; [| discriminate]. apply tys_eqb_eq in H1. simpl in H1. unfold inst_cls. simpl. rewrite H1. reflexivity.
Qed.

Lemma rows_length a rows ks : rows_ok a rows ks = true -> length ks = length rows.
Proof.
  revert ks. induction rows as [| w rows IH]; intros [| k ks]; simpl; try discriminate; [reflexivity |].
  intros H. apply andb_true_iff in H as [_ H]. rewrite (IH ks H). reflexivity.
Qed.

Lemma instance_sig insts i g : nth_error gens (fst i) = Some g ->
  fsig (instance insts i) = inst_sig (look (fst (snd i))) (cnum (snd (snd i))) (fsig (gbody g)).
Proof. intros E. unfold instance. rewrite E. reflexivity. Qed.

Theorem generics_sound insts :
  closed_ok = true -> forallb gen_ok gens = true -> insts_closed insts = true ->
  forallb (check_func cl (map fsig (expanded insts))) mono = true ->
  Forall (wt_func cl (map fsig (expanded insts))) (expanded insts).
Proof.
  intros C G I M. apply Forall_app. split.
  - apply Forall_forall. intros f Hf. rewrite forallb_forall in M. apply check_func_sound, M, Hf.
  - apply Forall_forall. intros f Hf. apply in_map_iff in Hf as (i & <- & Hi).
    unfold insts_closed in I. rewrite forallb_forall in I. specialize (I i Hi). apply andb_true_iff in I as [B I].
    destruct (nth_error gens (fst i)) as [g |] eqn:Eg; rewrite ?Eg in I; [| discriminate I]. apply andb_true_iff in I as [Rw I].
    rewrite forallb_forall in G. pose proof (G g (nth_error_In _ _ Eg)) as Gg. unfold gen_ok in Gg. apply andb_true_iff in Gg as [V Gg].
    destruct (all_some (map entry_sig (gcalls g))) as [es |] eqn:Es; rewrite ?Es in Gg; [| discriminate Gg]. apply check_func_sound in Gg.
    apply andb_true_iff in C as [Cc Cm]. rewrite forallb_forall in Cc, Cm.
    unfold instance. rewrite Eg. eapply instance_typed with (m := length cl); [| | intros k; apply cnum_own | exact V | exact Gg].
    + (* the functions called *)
      intros h t Eh. unfold expanded. rewrite map_app. unfold resolve. destruct (Nat.ltb_spec h (length mono)) as [L | L].
      * (* one of the program's own *)
        rewrite nth_error_app1 in Eh by (rewrite length_map; exact L). rewrite nth_error_app1 by (rewrite length_map; exact L).
        rewrite Eh. f_equal. rewrite nth_error_map in Eh. destruct (nth_error mono h) as [f |] eqn:Ef; [| discriminate]. injection Eh as <-.
        specialize (Cm f (nth_error_In _ _ Ef)). unfold sig_closed in Cm. apply andb_true_iff in Cm as [C1 C2].
        unfold inst_sig, fsig in *. simpl in *. f_equal; symmetry; [exact (closed_all (snd i) _ B C1) | exact (closed_same (snd i) _ B C2)].
      * (* an entry *)
        rewrite nth_error_app2 in Eh by (rewrite length_map; exact L). rewrite length_map in Eh.
        pose proof (all_some_nth _ _ (h - length mono) Es) as Ee. rewrite nth_error_map, Eh in Ee.
        destruct (nth_error (gcalls g) (h - length mono)) as [[h' a'] |] eqn:Ek; [| discriminate Ee]. simpl in Ee. injection Ee as Ee.
        rewrite forallb_forall in I. pose proof (I (h', a') (nth_error_In _ _ Ek)) as P. simpl in P. apply place_ok in P.
        rewrite nth_error_app2 by (rewrite length_map; lia). rewrite length_map, Nat.add_comm, Nat.add_sub, map_map, nth_error_map, P. simpl. f_equal.
        unfold entry_sig in Ee. simpl in Ee. destruct (nth_error gens h') as [g' |] eqn:Eg'; [| discriminate Ee].
        rewrite (instance_sig insts _ g') by exact Eg'. simpl.
        destruct (binds (fst a') && _ && _) eqn:Q; [| discriminate Ee]. injection Ee as <-.
        apply andb_true_iff in Q as [Q Q3]. apply andb_true_iff in Q as [Q1 Q2]. apply Nat.eqb_eq in Q2. rewrite <- Q2 in Q3.
        unfold sig_closed in Q3. apply andb_true_iff in Q3 as [S1 S2]. rewrite forallb_forall in S1.
        unfold inst_sig. simpl in *. f_equal; symmetry.
        -- rewrite map_map. apply map_ext_in. intros u Hu. exact (compose (snd i) a' u B Q1 (S1 u Hu)).
        -- exact (compose (snd i) a' _ B Q1 S2).
    + (* the classes *)
      intros k d Ed. destruct (Nat.ltb_spec k (length cl)) as [L | L].
      * rewrite nth_error_app1 in Ed by exact L. rewrite (cnum_own _ _ L), Ed. f_equal. destruct d as [fs]. unfold inst_cls. simpl. f_equal.
        symmetry. exact (closed_all (snd i) fs B (Cc _ (nth_error_In _ _ Ed))).
      * rewrite nth_error_app2 in Ed by exact L. unfold cnum at 1. apply Nat.ltb_ge in L. rewrite L. exact (rows_nth _ _ _ _ _ Rw Ed k).
Qed.

End Program.

(** ** Examples

    [def first[T](xs: list[T]) -> T: return xs[0]] and [def pick[U](xs: list[U], b: bool) -> U:
    return first[U](xs) if b else xs[1]]: [T] is parameter 0, [U] 1. No function of the program is
    not generic, so that number 0 in a body is its first entry. *)
Definition first_ : gen :=
  {| gbody := {| fparams := [TList (TParam 0)]; fextra := []; fret := TParam 0; fbody := [Return (Some (Index (Local 0) (Int 0)))] |}; gcls := []; gcalls := [] |}.
Definition pick_ : gen :=
  {| gbody := {| fparams := [TList (TParam 1); TBool]; fextra := []; fret := TParam 1;
                 fbody := [Return (Some (IfExp (Local 1) (Call (Func 0) [Local 0]) (Index (Local 0) (Int 1))))] |};
     gcls := []; gcalls := [(0, ([(0, TParam 1)], []))] |}.

Example picked : forallb (gen_ok 100 [] [] [first_; pick_]) [first_; pick_] = true /\
  insts_closed 100 [] [first_; pick_] [(1, ([(1, TInt)], [])); (0, ([(0, TInt)], []))] = true.
Proof. split; reflexivity. Qed.

(** An instance the body needs may not be left out, and an entry of a wrong type is refused. *)
Example left_out : insts_closed 100 [] [first_; pick_] [(1, ([(1, TInt)], []))] = false.
Proof. reflexivity. Qed.
Example wrong_entry : gen_ok 100 [] [] [first_; pick_] {| gbody := gbody pick_; gcls := []; gcalls := [(0, ([(0, TStr)], []))] |} = false.
Proof. reflexivity. Qed.

(** What the body does with a value of its parameter, it must do for every type. *)
Example no_sum : gen_ok 100 [] [] [] {| gbody := {| fparams := [TParam 0]; fextra := []; fret := TInt; fbody := [Return (Some (Arith Add (Local 0) (Int 1)))] |}; gcls := []; gcalls := [] |} = false.
Proof. reflexivity. Qed.

(** [class Box[T]], its field [x: T], and [def swap(self, x: T) -> T: old = self.x; self.x = x;
    return old]. The program has [Box[int]] (class 0) and [Box[str]] (class 1); in the body [Box[T]] is
    class 2. *)
Definition swap_ : gen :=
  {| gbody := {| fparams := [TClass 2; TParam 0]; fextra := [TParam 0]; fret := TParam 0;
                 fbody := [Assign 2 (Field (Local 0) 2 0); SetField (Local 0) 2 0 (Local 1); Return (Some (Local 2))] |};
     gcls := [{| cfields := [TParam 0] |}]; gcalls := [] |}.
Definition boxes : list cls := [{| cfields := [TInt] |}; {| cfields := [TStr] |}].

Example swapped : gen_ok 100 boxes [] [swap_] swap_ = true /\
  insts_closed 100 boxes [swap_] [(0, ([(0, TInt)], [0])); (0, ([(0, TStr)], [1]))] = true.
Proof. split; reflexivity. Qed.

(** [Box[int]] is not the class of [T = str]'s instance. *)
Example wrong_class : insts_closed 100 boxes [swap_] [(0, ([(0, TStr)], [0]))] = false.
Proof. reflexivity. Qed.

(** [def same[T](x: T | None, d: T) -> T], its union a parameter of its own: [T] is 0, [T | None] 1,
    and what is read from the union an opaque part. The program's [main] calls the instance of [T =
    Box[int]] (class 0) with a [Box[int] | None]; [Lazy[T]], its field [make: T | None], is class 2 of a
    body, class 1 of the program for that [T]. *)
Definition same_ : gen :=
  {| gbody := {| fparams := [TParam 1; TParam 0]; fextra := []; fret := TParam 0;
                 fbody := [If (IsNone (Local 0) true) [Return (Some (Local 1))] [];
                           Return (Some (X (XOpaque (TParam 0) [TParam 1] [] [false]) [Local 0]))] |};
     gcls := []; gcalls := [] |}.
Definition make_ : gen :=
  {| gbody := {| fparams := [TClass 2]; fextra := []; fret := TParam 1; fbody := [Return (Some (Field (Local 0) 2 0))] |};
     gcls := [{| cfields := [TParam 1] |}]; gcalls := [] |}.
Definition lazies : list cls := [{| cfields := [TInt] |}; {| cfields := [TOptional 0] |}].
Definition main_ : func :=
  {| fparams := [TOptional 0; TClass 0]; fextra := []; fret := TClass 0; fbody := [Return (Some (Call (Func 1) [Local 0; Local 1]))] |}.
Definition main_ok (u : ty) : bool := check_func lazies (map fsig (expanded lazies [main_] [same_; make_] [(0, ([(0, TClass 0); (1, u)], []))])) main_.
Definition lazy_ok (u : ty) : bool := insts_closed 100 lazies [same_; make_] [(1, ([(0, TClass 0); (1, u)], [1]))].

Example union_put : gen_ok 100 lazies [main_] [same_; make_] same_ = true /\ gen_ok 100 lazies [main_] [same_; make_] make_ = true /\
  main_ok (TOptional 0) = true /\ lazy_ok (TOptional 0) = true.
Proof. repeat split; reflexivity. Qed.

(** A wrong type for the union: the member without [None], [None] alone, another member. *)
Example wrong_union : map main_ok [TClass 0; TNone; TOptional 1; TUnion [TInt; TNone]] = [false; false; false; false] /\
  map lazy_ok [TClass 0; TNone; TOptional 1; TUnion [TInt; TNone]] = [false; false; false; false].
Proof. split; reflexivity. Qed.
