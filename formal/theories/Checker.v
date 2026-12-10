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
  | _, _ => false
  end.

Lemma ty_eqb_eq a b : ty_eqb a b = true -> a = b.
Proof. destruct a, b; simpl; congruence. Qed.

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
    end.
End ExprInd.

Section StmtInd.
  Variable P : stmt -> Prop.
  Hypothesis HAssign : forall x e, P (Assign x e).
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

Variable sg : list sig.
Variable locals : list ty.

Fixpoint check_expr (e : expr) : option ty :=
  match e with
  | Int _ => Some TInt
  | Bool _ => Some TBool
  | None_ => Some TNone
  | Local x => nth_error locals x
  | Arith _ a b | Compare _ a b =>
    match check_expr a, check_expr b with
    | Some TInt, Some TInt =>
      Some (match e with Compare _ _ _ => TBool | _ => TInt end)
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
    | Some TBool, Some ta, Some tb => if ty_eqb ta tb then Some ta else None
    | _, _, _ => None
    end
  | Call f args =>
    match nth_error sg f with
    | Some (ps, r) =>
      if (fix go (es : list expr) (ts : list ty) : bool :=
            match es, ts with
            | [], [] => true
            | e' :: es', t :: ts' =>
              match check_expr e' with
              | Some t' => ty_eqb t' t && go es' ts'
              | None => false
              end
            | _, _ => false
            end) args ps
      then Some r else None
    | None => None
    end
  end.

Fixpoint check_args (es : list expr) (ts : list ty) : bool :=
  match es, ts with
  | [], [] => true
  | e :: es', t :: ts' =>
    match check_expr e with
    | Some t' => ty_eqb t' t && check_args es' ts'
    | None => false
    end
  | _, _ => false
  end.

Lemma check_expr_call f args :
  check_expr (Call f args) =
  match nth_error sg f with
  | Some (ps, r) => if check_args args ps then Some r else None
  | None => None
  end.
Proof.
  simpl. destruct (nth_error sg f) as [[ps r] |]; reflexivity.
Qed.

Theorem check_expr_sound e : forall t, check_expr e = Some t -> wt_expr sg locals e t.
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
    destruct (ty_eqb ta tb) eqn:E; try discriminate.
    apply ty_eqb_eq in E. subst. inversion Hc. subst.
    constructor; auto.
  - rewrite check_expr_call in Hc.
    destruct (nth_error sg f) as [[ps r] |] eqn:Hf; try discriminate.
    destruct (check_args args ps) eqn:Ha; try discriminate.
    inversion Hc. subst. econstructor; [exact Hf |].
    clear Hc Hf. revert ps Ha. induction H as [| e es He Hes IH]; intros [| t0 ts] Ha;
      simpl in Ha; try discriminate.
    + constructor.
    + destruct (check_expr e) as [t' |] eqn:Ht; try discriminate.
      apply andb_true_iff in Ha as [Ht' Ha]. apply ty_eqb_eq in Ht'. subst.
      constructor; auto.
Qed.

Lemma check_args_sound es ts : check_args es ts = true -> Forall2 (wt_expr sg locals) es ts.
Proof.
  revert ts. induction es as [| e es IH]; intros [| t ts] H; simpl in H; try discriminate.
  - constructor.
  - destruct (check_expr e) as [t' |] eqn:Ht; try discriminate.
    apply andb_true_iff in H as [Ht' H]. apply ty_eqb_eq in Ht'. subst.
    constructor; auto using check_expr_sound.
Qed.

Definition check_cond (e : expr) : bool :=
  match check_expr e with Some TBool => true | _ => false end.

Lemma check_cond_sound e : check_cond e = true -> wt_expr sg locals e TBool.
Proof.
  unfold check_cond. destruct (check_expr e) as [[] |] eqn:H; try discriminate.
  intros _. apply check_expr_sound. exact H.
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
    match nth_error locals x, check_expr e with
    | Some t, Some t' => if ty_eqb t' t then Some false else None
    | _, _ => None
    end
  | ExprStmt e =>
    match check_expr e with Some _ => Some false | None => None end
  | If c s1 s2 =>
    if check_cond c then
      match go loop s1, go loop s2 with
      | Some a1, Some a2 => Some (a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    if check_cond c then
      match go true body with Some _ => Some false | None => None end
    else None
  | Return None => if ty_eqb ret TNone then Some true else None
  | Return (Some e) =>
    match check_expr e with
    | Some t => if ty_eqb t ret then Some true else None
    | None => None
    end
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
    match nth_error locals x, check_expr e with
    | Some t, Some t' => if ty_eqb t' t then Some false else None
    | _, _ => None
    end
  | ExprStmt e =>
    match check_expr e with Some _ => Some false | None => None end
  | If c s1 s2 =>
    if check_cond c then
      match check_stmts loop s1, check_stmts loop s2 with
      | Some a1, Some a2 => Some (a1 && a2)
      | _, _ => None
      end
    else None
  | While c body =>
    if check_cond c then
      match check_stmts true body with Some _ => Some false | None => None end
    else None
  | Return None => if ty_eqb ret TNone then Some true else None
  | Return (Some e) =>
    match check_expr e with
    | Some t => if ty_eqb t ret then Some true else None
    | None => None
    end
  | Break | Continue => if loop then Some true else None
  | Pass => Some false
  end.
Proof.
  destruct s; reflexivity.
Qed.

Lemma check_stmts_sound_of (l : list stmt) :
  Forall (fun s => forall loop a, check_stmt loop s = Some a -> wt_stmt sg locals ret loop s a) l ->
  forall loop a, check_stmts loop l = Some a -> wt_stmts sg locals ret loop l a.
Proof.
  induction 1 as [| s l Hs _ IH]; intros loop a H; simpl in H.
  - inversion H. constructor.
  - destruct (check_stmt loop s) as [a1 |] eqn:H1; try discriminate.
    destruct (check_stmts loop l) as [a2 |] eqn:H2; try discriminate.
    inversion H. constructor; auto.
Qed.

Theorem check_stmt_sound s : forall loop a, check_stmt loop s = Some a -> wt_stmt sg locals ret loop s a.
Proof.
  induction s using stmt_ind'; intros loop a Hc; rewrite check_stmt_unfold in Hc.
  - destruct (nth_error locals x) as [t |] eqn:Hx; try discriminate.
    destruct (check_expr e) as [t' |] eqn:He; try discriminate.
    destruct (ty_eqb t' t) eqn:E; try discriminate.
    apply ty_eqb_eq in E. subst. inversion Hc.
    econstructor; eauto using check_expr_sound.
  - destruct (check_expr e) as [t |] eqn:He; try discriminate.
    inversion Hc. econstructor. apply check_expr_sound. exact He.
  - destruct (check_cond c) eqn:Hcc; try discriminate.
    destruct (check_stmts loop s1) as [a1 |] eqn:H1; try discriminate.
    destruct (check_stmts loop s2) as [a2 |] eqn:H2; try discriminate.
    inversion Hc. constructor; auto using check_cond_sound, check_stmts_sound_of.
  - destruct (check_cond c) eqn:Hcc; try discriminate.
    destruct (check_stmts true body) as [a1 |] eqn:H1; try discriminate.
    inversion Hc. econstructor; eauto using check_cond_sound, check_stmts_sound_of.
  - destruct e as [e |].
    + destruct (check_expr e) as [t |] eqn:He; try discriminate.
      destruct (ty_eqb t ret) eqn:E; try discriminate.
      apply ty_eqb_eq in E. subst. inversion Hc. constructor. apply check_expr_sound. exact He.
    + destruct (ty_eqb ret TNone) eqn:E; try discriminate.
      apply ty_eqb_eq in E. inversion Hc. constructor. exact E.
  - destruct loop; try discriminate. inversion Hc. constructor.
  - destruct loop; try discriminate. inversion Hc. constructor.
  - inversion Hc. constructor.
Qed.

Corollary check_stmts_sound l loop a :
  check_stmts loop l = Some a -> wt_stmts sg locals ret loop l a.
Proof.
  apply check_stmts_sound_of. apply Forall_forall. intros s _. apply check_stmt_sound.
Qed.

End Stmt.

End Check.

Definition check_func (sg : list sig) (f : func) : bool :=
  match check_stmts sg (flocals f) (fret f) false (fbody f) with
  | Some a => a || ty_eqb (fret f) TNone
  | None => false
  end.

Definition check_program (p : program) : bool :=
  forallb (check_func (sigs p)) p.

Lemma check_func_sound sg f : check_func sg f = true -> wt_func sg f.
Proof.
  unfold check_func, wt_func.
  destruct (check_stmts sg (flocals f) (fret f) false (fbody f)) as [a |] eqn:H; try discriminate.
  intros Ha. exists a. split; [apply check_stmts_sound; exact H |].
  apply orb_true_iff in Ha as [Ha | Ha]; [left; exact Ha | right; apply ty_eqb_eq; exact Ha].
Qed.

Theorem check_program_sound p : check_program p = true -> wt_program p.
Proof.
  unfold check_program, wt_program. intros H.
  apply Forall_forall. intros f Hf. apply check_func_sound.
  rewrite forallb_forall in H. auto.
Qed.
