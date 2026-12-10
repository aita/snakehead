(** * The typed-HIR checker

    An executable checker of the core HIR, proved to accept only programs the typing rules
    accept. With [Soundness], a program it accepts never gets stuck, whichever compiler (or
    inference) produced its types: the compiler and its inference stay outside the trusted base. *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax Semantics Typing.
Import ListNotations.

Definition ty_eqb (a b : ty) : bool :=
  match a, b with
  | TInt, TInt | TBool, TBool | TNone, TNone => true
  | TClass c, TClass d | TOptional c, TOptional d => Nat.eqb c d
  | _, _ => false
  end.

Lemma ty_eqb_eq a b : ty_eqb a b = true -> a = b.
Proof.
  destruct a, b; simpl; try congruence; intro H; apply Nat.eqb_eq in H; subst; reflexivity.
Qed.

(** [subb t t']: [t] is a subtype of [t']. *)
Definition subb (t t' : ty) : bool :=
  ty_eqb t t' ||
  match t, t' with
  | TClass c, TOptional d => Nat.eqb c d
  | TNone, TOptional _ => true
  | _, _ => false
  end.

Lemma subb_sound t t' : subb t t' = true -> sub t t'.
Proof.
  unfold subb. intro H. apply orb_true_iff in H as [H | H].
  - apply ty_eqb_eq in H. subst. constructor.
  - destruct t, t'; try discriminate.
    + constructor.
    + apply Nat.eqb_eq in H. subst. constructor.
Qed.

(** The least type both branches of a conditional expression have. *)
Definition join (a b : ty) : option ty :=
  if subb a b then Some b
  else if subb b a then Some a
  else match a, b with
       | TClass c, TNone | TNone, TClass c => Some (TOptional c)
       | _, _ => None
       end.

Lemma join_sound a b t : join a b = Some t -> sub a t /\ sub b t.
Proof.
  unfold join. destruct (subb a b) eqn:Hab.
  - intro H. inversion H. subst. split; [apply subb_sound; auto | constructor].
  - destruct (subb b a) eqn:Hba.
    + intro H. inversion H. subst. split; [constructor | apply subb_sound; auto].
    + destruct a, b; try discriminate; intro H; inversion H; subst; split; constructor.
Qed.

(** Induction principles that see inside the lists of arguments and statements. *)
Section ExprInd.
  Variable P : expr -> Prop.
  Hypothesis HInt : forall n, P (Int n).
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

  Fixpoint expr_ind' (e : expr) : P e :=
    match e with
    | Int n => HInt n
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
    end.
End ExprInd.

Section StmtInd.
  Variable P : stmt -> Prop.
  Hypothesis HAssign : forall x e, P (Assign x e).
  Hypothesis HSetField : forall o c i e, P (SetField o c i e).
  Hypothesis HExprStmt : forall e, P (ExprStmt e).
  Hypothesis HIf : forall c s1 s2, Forall P s1 -> Forall P s2 -> P (If c s1 s2).
  Hypothesis HWhile : forall c body, Forall P body -> P (While c body).
  Hypothesis HReturn : forall e, P (Return e).
  Hypothesis HBreak : P Break.
  Hypothesis HContinue : P Continue.
  Hypothesis HPass : P Pass.

  Fixpoint stmt_ind' (s : stmt) : P s :=
    let fix go (l : list stmt) : Forall P l :=
        match l with
        | [] => Forall_nil P
        | x :: l' => Forall_cons x (stmt_ind' x) (go l')
        end in
    match s with
    | Assign x e => HAssign x e
    | SetField o c i e => HSetField o c i e
    | ExprStmt e => HExprStmt e
    | If c s1 s2 => HIf c s1 s2 (go s1) (go s2)
    | While c body => HWhile c body (go body)
    | Return e => HReturn e
    | Break => HBreak
    | Continue => HContinue
    | Pass => HPass
    end.
End StmtInd.

Section Check.

Variable cl : list cls.
Variable sg : list sig.
Variable locals : list ty.

(** [check_expr e]: the type of [e], the least the rules give it. *)
Fixpoint check_expr (e : expr) : option ty :=
  let fix args_ok (es : list expr) (ts : list ty) : bool :=
      match es, ts with
      | [], [] => true
      | e' :: es', t :: ts' =>
        match check_expr e' with
        | Some t' => subb t' t && args_ok es' ts'
        | None => false
        end
      | _, _ => false
      end in
  match e with
  | Int _ => Some TInt
  | Bool _ => Some TBool
  | None_ => Some TNone
  | Local x => nth_error locals x
  | Arith _ a b =>
    match check_expr a, check_expr b with
    | Some TInt, Some TInt => Some TInt
    | _, _ => None
    end
  | Compare _ a b =>
    match check_expr a, check_expr b with
    | Some TInt, Some TInt => Some TBool
    | _, _ => None
    end
  | Neg a =>
    match check_expr a with Some TInt => Some TInt | _ => None end
  | Not a =>
    match check_expr a with Some TBool => Some TBool | _ => None end
  | And a b | Or a b =>
    match check_expr a, check_expr b with
    | Some TBool, Some TBool => Some TBool
    | _, _ => None
    end
  | IfExp c a b =>
    match check_expr c, check_expr a, check_expr b with
    | Some TBool, Some ta, Some tb => join ta tb
    | _, _, _ => None
    end
  | Call (Func f) args =>
    match nth_error sg f with
    | Some (ps, r) => if args_ok args ps then Some r else None
    | None => None
    end
  | Call (Ctor c) args =>
    match nth_error cl c with
    | Some k => if args_ok args (cfields k) then Some (TClass c) else None
    | None => None
    end
  | Field o c i =>
    match check_expr o with
    | Some (TClass d) => if Nat.eqb d c then field_ty cl c i else None
    | _ => None
    end
  | IsNone a _ =>
    match check_expr a with
    | Some (TOptional _ | TClass _ | TNone) => Some TBool
    | _ => None
    end
  | NotNone a =>
    match check_expr a with
    | Some (TOptional c | TClass c) => Some (TClass c)
    | _ => None
    end
  end.

Fixpoint check_args (es : list expr) (ts : list ty) : bool :=
  match es, ts with
  | [], [] => true
  | e :: es', t :: ts' =>
    match check_expr e with
    | Some t' => subb t' t && check_args es' ts'
    | None => false
    end
  | _, _ => false
  end.

Lemma check_expr_call f args :
  check_expr (Call f args) =
  match f with
  | Func f =>
    match nth_error sg f with
    | Some (ps, r) => if check_args args ps then Some r else None
    | None => None
    end
  | Ctor c =>
    match nth_error cl c with
    | Some k => if check_args args (cfields k) then Some (TClass c) else None
    | None => None
    end
  end.
Proof.
  destruct f; simpl; [destruct (nth_error sg f) as [[ps r] |] | destruct (nth_error cl c)];
    reflexivity.
Qed.

(** [e] checks against [t]: its type is a subtype of [t]. *)
Definition check_against (e : expr) (t : ty) : bool :=
  match check_expr e with Some t' => subb t' t | None => false end.

Lemma args_sound_of args :
  Forall (fun e => forall t, check_expr e = Some t -> wt_expr cl sg locals e t) args ->
  forall ts, check_args args ts = true -> Forall2 (wt_expr cl sg locals) args ts.
Proof.
  induction 1 as [| e es He _ IH]; intros [| t ts] Ha; simpl in Ha; try discriminate.
  - constructor.
  - destruct (check_expr e) as [t' |] eqn:Ht; try discriminate.
    apply andb_true_iff in Ha as [Hs Ha]. constructor; auto.
    eapply WT_Sub; [apply He; reflexivity | apply subb_sound; exact Hs].
Qed.

Theorem check_expr_sound e : forall t, check_expr e = Some t -> wt_expr cl sg locals e t.
Proof.
  induction e using expr_ind'; intros t Hc.
  - inversion Hc. constructor.
  - inversion Hc. constructor.
  - inversion Hc. constructor.
  - constructor. exact Hc.
  - simpl in Hc.
    destruct (check_expr e1) as [[] |]; try discriminate;
    destruct (check_expr e2) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc. destruct (check_expr e) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc. destruct (check_expr e) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr e1) as [[] |]; try discriminate;
    destruct (check_expr e2) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr e1) as [[] |]; try discriminate;
    destruct (check_expr e2) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr e1) as [[] |]; try discriminate;
    destruct (check_expr e2) as [[] |]; try discriminate.
    inversion Hc. constructor; auto.
  - simpl in Hc.
    destruct (check_expr e1) as [[] |]; try discriminate;
    destruct (check_expr e2) as [ta |]; try discriminate;
    destruct (check_expr e3) as [tb |]; try discriminate.
    destruct (join_sound _ _ _ Hc) as [Ha Hb].
    constructor; [auto | eapply WT_Sub; eauto | eapply WT_Sub; eauto].
  - rewrite check_expr_call in Hc. destruct f as [f | c].
    + destruct (nth_error sg f) as [[ps r] |] eqn:Hf; try discriminate.
      destruct (check_args args ps) eqn:Ha; try discriminate.
      inversion Hc. subst. econstructor; [exact Hf |]. eapply args_sound_of; eauto.
    + destruct (nth_error cl c) as [k |] eqn:Hk; try discriminate.
      destruct (check_args args (cfields k)) eqn:Ha; try discriminate.
      inversion Hc. subst. econstructor; [exact Hk |]. eapply args_sound_of; eauto.
  - simpl in Hc. destruct (check_expr e) as [[] |] eqn:He; try discriminate.
    destruct (Nat.eqb c0 c) eqn:E; try discriminate. apply Nat.eqb_eq in E. subst.
    eapply WT_Field; [apply IHe; reflexivity | exact Hc].
  - simpl in Hc. destruct (check_expr e) as [[] |] eqn:He; try discriminate;
      inversion Hc; subst.
    + apply WT_IsNone with (c := 0). eapply WT_Sub; [apply IHe; reflexivity | constructor].
    + apply WT_IsNone with (c := c). eapply WT_Sub; [apply IHe; reflexivity | constructor].
    + apply WT_IsNone with (c := c). apply IHe; reflexivity.
  - simpl in Hc. destruct (check_expr e) as [[] |] eqn:He; try discriminate;
      inversion Hc; subst.
    + apply (WT_NotNone _ _ _ _ c). eapply WT_Sub; [apply IHe; reflexivity | constructor].
    + apply (WT_NotNone _ _ _ _ c). apply IHe; reflexivity.
Qed.

Lemma check_against_sound e t : check_against e t = true -> wt_expr cl sg locals e t.
Proof.
  unfold check_against. destruct (check_expr e) as [t' |] eqn:H; try discriminate.
  intro Hs. eapply WT_Sub; [apply check_expr_sound; exact H | apply subb_sound; exact Hs].
Qed.

Definition check_class (e : expr) (c : nat) : bool :=
  match check_expr e with Some (TClass d) => Nat.eqb d c | _ => false end.

Lemma check_class_sound e c : check_class e c = true -> wt_expr cl sg locals e (TClass c).
Proof.
  unfold check_class. destruct (check_expr e) as [[] |] eqn:H; try discriminate.
  intro E. apply Nat.eqb_eq in E. subst. apply check_expr_sound. exact H.
Qed.

Section Stmt.

Variable ret : ty.

(** [check_stmt loop s]: [Some abrupt] when [s] is well typed. *)
Fixpoint check_stmt (loop : bool) (s : stmt) : option bool :=
  let fix go (loop : bool) (l : list stmt) : option bool :=
      match l with
      | [] => Some false
      | x :: l' =>
        match check_stmt loop x, go loop l' with
        | Some a1, Some a2 => Some (a1 || a2)
        | _, _ => None
        end
      end in
  match s with
  | Assign x e =>
    match nth_error locals x with
    | Some t => if check_against e t then Some false else None
    | None => None
    end
  | SetField o c i e =>
    match field_ty cl c i with
    | Some t => if check_class o c && check_against e t then Some false else None
    | None => None
    end
  | ExprStmt e =>
    match check_expr e with Some _ => Some false | None => None end
  | If c s1 s2 =>
    if check_against c TBool then
      match go loop s1, go loop s2 with
      | Some a1, Some a2 => Some (a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    if check_against c TBool then
      match go true body with Some _ => Some false | None => None end
    else None
  | Return None => if subb TNone ret then Some true else None
  | Return (Some e) => if check_against e ret then Some true else None
  | Break | Continue => if loop then Some true else None
  | Pass => Some false
  end.

Fixpoint check_stmts (loop : bool) (l : list stmt) : option bool :=
  match l with
  | [] => Some false
  | x :: l' =>
    match check_stmt loop x, check_stmts loop l' with
    | Some a1, Some a2 => Some (a1 || a2)
    | _, _ => None
    end
  end.

Lemma check_stmt_unfold loop s :
  check_stmt loop s =
  match s with
  | Assign x e =>
    match nth_error locals x with
    | Some t => if check_against e t then Some false else None
    | None => None
    end
  | SetField o c i e =>
    match field_ty cl c i with
    | Some t => if check_class o c && check_against e t then Some false else None
    | None => None
    end
  | ExprStmt e =>
    match check_expr e with Some _ => Some false | None => None end
  | If c s1 s2 =>
    if check_against c TBool then
      match check_stmts loop s1, check_stmts loop s2 with
      | Some a1, Some a2 => Some (a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    if check_against c TBool then
      match check_stmts true body with Some _ => Some false | None => None end
    else None
  | Return None => if subb TNone ret then Some true else None
  | Return (Some e) => if check_against e ret then Some true else None
  | Break | Continue => if loop then Some true else None
  | Pass => Some false
  end.
Proof.
  destruct s; reflexivity.
Qed.

Lemma check_stmts_sound_of (l : list stmt) :
  Forall (fun s => forall loop a, check_stmt loop s = Some a -> wt_stmt cl sg locals ret loop s a) l ->
  forall loop a, check_stmts loop l = Some a -> wt_stmts cl sg locals ret loop l a.
Proof.
  induction 1 as [| s l Hs _ IH]; intros loop a H; simpl in H.
  - inversion H. constructor.
  - destruct (check_stmt loop s) as [a1 |] eqn:H1; try discriminate.
    destruct (check_stmts loop l) as [a2 |] eqn:H2; try discriminate.
    inversion H. constructor; auto.
Qed.

Theorem check_stmt_sound s :
  forall loop a, check_stmt loop s = Some a -> wt_stmt cl sg locals ret loop s a.
Proof.
  induction s using stmt_ind'; intros loop a Hc; rewrite check_stmt_unfold in Hc.
  - destruct (nth_error locals x) as [t |] eqn:Hx; try discriminate.
    destruct (check_against e t) eqn:He; try discriminate.
    inversion Hc. econstructor; eauto using check_against_sound.
  - destruct (field_ty cl c i) as [t |] eqn:Hf; try discriminate.
    destruct (check_class o c && check_against e t) eqn:He; try discriminate.
    apply andb_true_iff in He as [Ho He].
    inversion Hc. econstructor; eauto using check_class_sound, check_against_sound.
  - destruct (check_expr e) as [t |] eqn:He; try discriminate.
    inversion Hc. econstructor. apply check_expr_sound. exact He.
  - destruct (check_against c TBool) eqn:Hcc; try discriminate.
    destruct (check_stmts loop s1) as [a1 |] eqn:H1; try discriminate.
    destruct (check_stmts loop s2) as [a2 |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto using check_against_sound, check_stmts_sound_of.
  - destruct (check_against c TBool) eqn:Hcc; try discriminate.
    destruct (check_stmts true body) as [a1 |] eqn:H1; try discriminate.
    inversion Hc. econstructor; eauto using check_against_sound, check_stmts_sound_of.
  - destruct e as [e |].
    + destruct (check_against e ret) eqn:He; try discriminate.
      inversion Hc. constructor. apply check_against_sound. exact He.
    + destruct (subb TNone ret) eqn:E; try discriminate.
      inversion Hc. constructor. apply subb_sound. exact E.
  - destruct loop; try discriminate. inversion Hc. constructor.
  - destruct loop; try discriminate. inversion Hc. constructor.
  - inversion Hc. constructor.
Qed.

Corollary check_stmts_sound l loop a :
  check_stmts loop l = Some a -> wt_stmts cl sg locals ret loop l a.
Proof.
  apply check_stmts_sound_of. apply Forall_forall. intros s _. apply check_stmt_sound.
Qed.

End Stmt.

End Check.

Definition check_func (cl : list cls) (sg : list sig) (f : func) : bool :=
  match check_stmts cl sg (flocals f) (fret f) false (fbody f) with
  | Some a => a || subb TNone (fret f)
  | None => false
  end.

Definition check_program (p : program) : bool :=
  forallb (check_func (classes p) (sigs p)) (funcs p).

Lemma check_func_sound cl sg f : check_func cl sg f = true -> wt_func cl sg f.
Proof.
  unfold check_func, wt_func.
  destruct (check_stmts cl sg (flocals f) (fret f) false (fbody f)) as [a |] eqn:H; try discriminate.
  intros Ha. exists a. split; [apply check_stmts_sound; exact H |].
  apply orb_true_iff in Ha as [Ha | Ha]; [left; exact Ha | right; apply subb_sound; exact Ha].
Qed.

Theorem check_program_sound p : check_program p = true -> wt_program p.
Proof.
  unfold check_program, wt_program. intros H.
  apply Forall_forall. intros f Hf. apply check_func_sound.
  rewrite forallb_forall in H. auto.
Qed.
