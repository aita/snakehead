(** * Typing rules of the core HIR

    The rules the checker applies, as relations. A statement's judgement also says whether it
    never completes normally (it always returns, breaks or continues): a function whose return
    type is not [None] must not fall off its end, as the checker requires. The analysis here is
    deliberately simple: a [while] loop is taken to complete normally. *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax Semantics.
Import ListNotations.

#[local] Set Warnings "-register-all".

Inductive has_type : value -> ty -> Prop :=
| HT_Int n : has_type (VInt n) TInt
| HT_Bool b : has_type (VBool b) TBool
| HT_None : has_type VNone TNone.

(** A function's signature: its parameter types and its return type. *)
Definition sig : Type := (list ty * ty)%type.

Definition fsig (f : func) : sig := (fparams f, fret f).

Definition sigs (p : program) : list sig := map fsig p.

Section Rules.

Variable sg : list sig.
Variable locals : list ty.

Inductive wt_expr : expr -> ty -> Prop :=
| WT_Int n : wt_expr (Int n) TInt
| WT_Bool b : wt_expr (Bool b) TBool
| WT_None : wt_expr None_ TNone
| WT_Local x t :
    nth_error locals x = Some t ->
    wt_expr (Local x) t
| WT_Arith op a b :
    wt_expr a TInt -> wt_expr b TInt ->
    wt_expr (Arith op a b) TInt
| WT_Neg a :
    wt_expr a TInt ->
    wt_expr (Neg a) TInt
| WT_Not a :
    wt_expr a TBool ->
    wt_expr (Not a) TBool
| WT_Compare op a b :
    wt_expr a TInt -> wt_expr b TInt ->
    wt_expr (Compare op a b) TBool
| WT_And a b :
    wt_expr a TBool -> wt_expr b TBool ->
    wt_expr (And a b) TBool
| WT_Or a b :
    wt_expr a TBool -> wt_expr b TBool ->
    wt_expr (Or a b) TBool
| WT_IfExp c a b t :
    wt_expr c TBool -> wt_expr a t -> wt_expr b t ->
    wt_expr (IfExp c a b) t
| WT_Call f args ps r :
    nth_error sg f = Some (ps, r) ->
    Forall2 wt_expr args ps ->
    wt_expr (Call f args) r.

(** [wt_stmt ret loop s abrupt]: [s] is well typed in a function returning [ret], inside a loop
    when [loop]; [abrupt] means it never completes normally. *)
Inductive wt_stmt (ret : ty) : bool -> stmt -> bool -> Prop :=
| WT_Assign loop x e t :
    nth_error locals x = Some t ->
    wt_expr e t ->
    wt_stmt ret loop (Assign x e) false
| WT_ExprStmt loop e t :
    wt_expr e t ->
    wt_stmt ret loop (ExprStmt e) false
| WT_If loop c s1 s2 a1 a2 :
    wt_expr c TBool ->
    wt_stmts ret loop s1 a1 ->
    wt_stmts ret loop s2 a2 ->
    wt_stmt ret loop (If c s1 s2) (a1 && a2)
| WT_While loop c body a :
    wt_expr c TBool ->
    wt_stmts ret true body a ->
    wt_stmt ret loop (While c body) false
| WT_ReturnNone loop :
    ret = TNone ->
    wt_stmt ret loop (Return None) true
| WT_Return loop e :
    wt_expr e ret ->
    wt_stmt ret loop (Return (Some e)) true
| WT_Break :
    wt_stmt ret true Break true
| WT_Continue :
    wt_stmt ret true Continue true
| WT_Pass loop :
    wt_stmt ret loop Pass false

with wt_stmts (ret : ty) : bool -> list stmt -> bool -> Prop :=
| WT_Nil loop :
    wt_stmts ret loop [] false
| WT_Cons loop s ss a1 a2 :
    wt_stmt ret loop s a1 ->
    wt_stmts ret loop ss a2 ->
    wt_stmts ret loop (s :: ss) (a1 || a2).

End Rules.

Definition wt_func (sg : list sig) (f : func) : Prop :=
  exists a,
    wt_stmts sg (flocals f) (fret f) false (fbody f) a /\
    (a = true \/ fret f = TNone).

Definition wt_program (p : program) : Prop :=
  Forall (wt_func (sigs p)) p.

(** A frame agrees with the locals' types. *)
Definition store_ok (locals : list ty) (st : store) : Prop :=
  forall x v, st x = Some v -> exists t, nth_error locals x = Some t /\ has_type v t.
