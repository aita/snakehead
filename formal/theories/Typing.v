(** * Typing rules of the HIR slice

    The rules the checker applies, as relations. A statement's judgement also says whether it
    never completes normally (it always returns, breaks or continues): a function whose return
    type is not [None] must not fall off its end, as the checker requires. The analysis here is
    deliberately simple: a [while] loop is taken to complete normally.

    A [while] loop keeps an invariant narrowing ([inv], at most what held before it): every
    iteration starts with it, and the loop ends with it, by its test or a [break].

    [C] is a subtype of [C | None], and so is [None] ([sub]); an expression of a type may be used
    where a supertype is expected ([WT_Sub]). The C++ holds both as a pointer, so the HIR has no
    conversion node for it.

    An exception may leave a [try] body anywhere, so a handler starts knowing no narrowing (a
    simplification: mypy keeps what the body does not assign). A [finally] is checked once for
    each way into it: from the end of the body or a handler (with what holds there), from a
    [break] or a [continue] (with what the loop requires there, which it must keep), and from a
    [return] or an exception (knowing nothing). *)

From Stdlib Require Import ZArith List Bool PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics.
Import ListNotations.

#[local] Set Warnings "-register-all".

Inductive sub : ty -> ty -> Prop :=
| Sub_Refl t : sub t t
| Sub_ClassOpt c : sub (TClass c) (TOptional c)
| Sub_NoneOpt c : sub TNone (TOptional c).

(** What each object in the heap is. That never changes, so this only grows. *)
Definition tags (h : heap) : list otag := map fst (olist h).

(** [has_type tg v t]: [v] is a value of [t] in a heap whose objects have the classes [tg]. *)
Inductive has_type (tg : list otag) : value -> ty -> Prop :=
| HT_Int n : has_type tg (VInt n) TInt
| HT_Bool b : has_type tg (VBool b) TBool
| HT_None : has_type tg VNone TNone
| HT_Str s : has_type tg (VStr s) TStr
| HT_Float f : has_type tg (VFloat f) TFloat
| HT_Ref l c : nth_error tg l = Some (OClass c) -> has_type tg (VRef l) (TClass c)
| HT_OptNone c : has_type tg VNone (TOptional c)
| HT_OptRef l c : nth_error tg l = Some (OClass c) -> has_type tg (VRef l) (TOptional c)
| HT_List l t : nth_error tg l = Some (OList t) -> has_type tg (VRef l) (TList t)
| HT_Tuple vs ts : Forall2 (has_type tg) vs ts -> has_type tg (VTuple vs) (TTuple ts).

(** An induction principle that sees inside a tuple's items. *)
Section HasTypeInd.
  Variable tg : list otag.
  Variable P : value -> ty -> Prop.
  Hypothesis HInt : forall n, P (VInt n) TInt.
  Hypothesis HBool : forall b, P (VBool b) TBool.
  Hypothesis HNone : P VNone TNone.
  Hypothesis HStr : forall s, P (VStr s) TStr.
  Hypothesis HFloat : forall f, P (VFloat f) TFloat.
  Hypothesis HRef : forall l c, nth_error tg l = Some (OClass c) -> P (VRef l) (TClass c).
  Hypothesis HOptNone : forall c, P VNone (TOptional c).
  Hypothesis HOptRef : forall l c, nth_error tg l = Some (OClass c) -> P (VRef l) (TOptional c).
  Hypothesis HList : forall l t, nth_error tg l = Some (OList t) -> P (VRef l) (TList t).
  Hypothesis HTuple : forall vs ts, Forall2 (has_type tg) vs ts -> Forall2 P vs ts -> P (VTuple vs) (TTuple ts).

  Fixpoint has_type_ind' (v : value) (t : ty) (H : has_type tg v t) {struct H} : P v t :=
    match H in has_type _ v t return P v t with
    | HT_Int _ n => HInt n
    | HT_Bool _ b => HBool b
    | HT_None _ => HNone
    | HT_Str _ s => HStr s
    | HT_Float _ f => HFloat f
    | HT_Ref _ l c E => HRef l c E
    | HT_OptNone _ c => HOptNone c
    | HT_OptRef _ l c E => HOptRef l c E
    | HT_List _ l t E => HList l t E
    | HT_Tuple _ vs ts Hf =>
      HTuple vs ts Hf
        ((fix go (vs : list value) (ts : list ty) (Hf : Forall2 (has_type tg) vs ts) {struct Hf}
            : Forall2 P vs ts :=
            match Hf in Forall2 _ vs ts return Forall2 P vs ts with
            | @Forall2_nil _ _ _ => Forall2_nil P
            | @Forall2_cons _ _ _ v t vs' ts' Hv Hvs => Forall2_cons v t (has_type_ind' v t Hv) (go vs' ts' Hvs)
            end) vs ts Hf)
    end.
End HasTypeInd.

(** A function's signature: its parameter types and its return type. *)
Definition sig : Type := (list ty * ty)%type.

Definition fsig (f : func) : sig := (fparams f, fret f).

Definition sigs (p : program) : list sig := map fsig (funcs p).

Definition field_ty (cl : list cls) (c i : nat) : option ty :=
  match nth_error cl c with
  | Some k => nth_error (cfields k) i
  | None => None
  end.

(** ** Narrowing

    The checker narrows a local of type [C | None] to [C] where a test has shown it is not None,
    as mypy does: inside [if x is not None:], after [x is not None and], after
    [if x is None: return], and so on. A narrowing set lists the locals known not to be None;
    [narrow b e] is what the condition [e] having the value [b] shows. *)
(** A value's kind: what a run-time test of it (`is None`, [isinstance]) can tell apart. *)
Inductive kind : Type := KInt | KBool | KNone | KStr | KFloat | KTuple | KRef | KOther.

Definition vkind (v : value) : kind :=
  match v with
  | VInt _ => KInt | VBool _ => KBool | VNone => KNone | VStr _ => KStr | VFloat _ => KFloat
  | VTuple _ => KTuple | VRef _ => KRef | VFun _ _ | VBytes _ => KOther
  end.

Definition kind_eqb (a b : kind) : bool :=
  match a, b with
  | KInt, KInt | KBool, KBool | KNone, KNone | KStr, KStr | KFloat, KFloat | KTuple, KTuple
  | KRef, KRef | KOther, KOther => true
  | _, _ => false
  end.

Lemma kind_eqb_eq a b : kind_eqb a b = true <-> a = b.
Proof. destruct a, b; simpl; split; congruence. Qed.

(** A narrowing fact: local [x] holds a value of kind [k] ([FIs]), or of another kind ([FIsNot]). *)
Inductive fact : Type :=
| FIs (x : nat) (k : kind)
| FIsNot (x : nat) (k : kind).

Definition fact_local (f : fact) : nat := match f with FIs x _ | FIsNot x _ => x end.

Definition fact_eqb (a b : fact) : bool :=
  match a, b with
  | FIs x k, FIs y j | FIsNot x k, FIsNot y j => Nat.eqb x y && kind_eqb k j
  | _, _ => false
  end.

Lemma fact_eqb_eq a b : fact_eqb a b = true <-> a = b.
Proof.
  destruct a, b; simpl; split; intro H; try discriminate;
    try (apply andb_true_iff in H as [H1 H2]; apply Nat.eqb_eq in H1; apply kind_eqb_eq in H2; subst; reflexivity);
    try (injection H as <- <-; apply andb_true_iff; split; [apply Nat.eqb_refl | apply kind_eqb_eq; reflexivity]).
Qed.

(** The facts not about [x]. *)
Definition forget (x : nat) (n : list fact) : list fact :=
  filter (fun f => negb (Nat.eqb (fact_local f) x)) n.

Fixpoint narrow (b : bool) (e : expr) : list fact :=
  match e with
  | IsNone (Local x) is_ => if Bool.eqb b is_ then [] else [FIsNot x KNone]
  | Not a => narrow (negb b) a
  | And a c => if b then narrow true a ++ narrow true c else []
  | Or a c => if b then [] else narrow false a ++ narrow false c
  | _ => []
  end.

Definition is_class (t : ty) : bool :=
  match t with TClass _ => true | _ => false end.

(** The narrowing after [x = e], [e] of type [t]: [x] is not None when [t] is a class. *)
Definition assign_narrow (x : nat) (t : ty) (n : list fact) : list fact :=
  (if is_class t then [FIsNot x KNone] else []) ++ forget x n.

(** What [print] and an f-string take here: [int], [bool], [None] and [str] values. *)
Definition printable (t : ty) : Prop := t = TInt \/ t = TBool \/ t = TNone \/ t = TStr.

Section Rules.

Variable cl : list cls.
Variable sg : list sig.
Variable locals : list ty.

(** [wt_expr n e t]: [e] has type [t] where the locals in [n] are known not to be None. *)
Inductive wt_expr (n : list fact) : expr -> ty -> Prop :=
| WT_Sub e t t' :
    wt_expr n e t -> sub t t' ->
    wt_expr n e t'
| WT_Int z : wt_expr n (Int z) TInt
| WT_Bool b : wt_expr n (Bool b) TBool
| WT_None : wt_expr n None_ TNone
| WT_Local x t :
    nth_error locals x = Some t ->
    wt_expr n (Local x) t
| WT_LocalNarrowed x c :
    nth_error locals x = Some (TOptional c) ->
    In (FIsNot x KNone) n ->
    wt_expr n (Local x) (TClass c)
| WT_Arith op a b :
    wt_expr n a TInt -> wt_expr n b TInt ->
    wt_expr n (Arith op a b) TInt
| WT_Neg a :
    wt_expr n a TInt ->
    wt_expr n (Neg a) TInt
| WT_Not a :
    wt_expr n a TBool ->
    wt_expr n (Not a) TBool
| WT_Compare op a b :
    wt_expr n a TInt -> wt_expr n b TInt ->
    wt_expr n (Compare op a b) TBool
| WT_And a b :
    wt_expr n a TBool -> wt_expr (narrow true a ++ n) b TBool ->
    wt_expr n (And a b) TBool
| WT_Or a b :
    wt_expr n a TBool -> wt_expr (narrow false a ++ n) b TBool ->
    wt_expr n (Or a b) TBool
| WT_IfExp c a b t :
    wt_expr n c TBool -> wt_expr (narrow true c ++ n) a t -> wt_expr (narrow false c ++ n) b t ->
    wt_expr n (IfExp c a b) t
| WT_Call f args ps r :
    nth_error sg f = Some (ps, r) ->
    Forall2 (wt_expr n) args ps ->
    wt_expr n (Call (Func f) args) r
| WT_Ctor c s k args :
    nth_error cl c = Some k ->
    Forall2 (wt_expr n) args (cfields k) ->
    wt_expr n (Call (Ctor c s) args) (TClass c)
| WT_Field o c i t :
    wt_expr n o (TClass c) ->
    field_ty cl c i = Some t ->
    wt_expr n (Field o c i) t
| WT_IsNone a c is_ :
    wt_expr n a (TOptional c) ->
    wt_expr n (IsNone a is_) TBool
| WT_NotNone a c :
    wt_expr n a (TOptional c) ->
    wt_expr n (NotNone a) (TClass c)
| WT_Str s : wt_expr n (Str s) TStr
| WT_Concat a b :
    wt_expr n a TStr -> wt_expr n b TStr ->
    wt_expr n (Concat a b) TStr
| WT_StrCompare op a b :
    wt_expr n a TStr -> wt_expr n b TStr ->
    wt_expr n (StrCompare op a b) TBool
| WT_Len a :
    wt_expr n a TStr ->
    wt_expr n (Len a) TInt
| WT_LenList a t :
    wt_expr n a (TList t) ->
    wt_expr n (Len a) TInt
| WT_Format parts ts :
    Forall2 (wt_expr n) parts ts ->
    Forall printable ts ->
    wt_expr n (Format parts) TStr
| WT_ListLit t es :
    Forall (fun e => wt_expr n e t) es ->
    wt_expr n (ListLit t es) (TList t)
| WT_Index a b t :
    wt_expr n a (TList t) -> wt_expr n b TInt ->
    wt_expr n (Index a b) t
| WT_Append a b t :
    wt_expr n a (TList t) -> wt_expr n b t ->
    wt_expr n (Append a b) TNone
| WT_Float f : wt_expr n (X (XFloat f) []) TFloat
| WT_Tuple args ts :
    Forall2 (wt_expr n) args ts ->
    wt_expr n (X XTuple args) (TTuple ts)
| WT_TupleGet e ts i t :
    wt_expr n e (TTuple ts) -> nth_error ts i = Some t ->
    wt_expr n (X (XTupleGet i) [e]) t
| WT_Opaque t ts rs bs args :
    Forall2 (wt_expr n) args ts ->
    wt_expr n (X (XOpaque t ts rs bs) args) t.

(** The enclosing loop, if any: what a [continue] and a [break] must leave narrowed. *)
Definition loop_ctx : Type := option (list fact * list fact).

(** [wt_stmt ret lp n s n' abrupt]: [s] is well typed in a function returning [ret], in the
    loop [lp], starting with the narrowing [n]; it completes normally with the narrowing [n'],
    unless [abrupt]: then it never completes normally. *)
Inductive wt_stmt (ret : ty) : loop_ctx -> list fact -> stmt -> list fact -> bool -> Prop :=
| WT_Assign lp n x e t tx :
    nth_error locals x = Some tx ->
    wt_expr n e t ->
    sub t tx ->
    wt_stmt ret lp n (Assign x e) (assign_narrow x t n) false
| WT_SetField lp n o c i e t :
    wt_expr n o (TClass c) ->
    field_ty cl c i = Some t ->
    wt_expr n e t ->
    wt_stmt ret lp n (SetField o c i e) n false
| WT_ExprStmt lp n e t :
    wt_expr n e t ->
    wt_stmt ret lp n (ExprStmt e) n false
| WT_If lp n c s1 s2 n1 n2 n' a1 a2 :
    wt_expr n c TBool ->
    wt_stmts ret lp (narrow true c ++ n) s1 n1 a1 ->
    wt_stmts ret lp (narrow false c ++ n) s2 n2 a2 ->
    (a1 = true \/ incl n' n1) ->
    (a2 = true \/ incl n' n2) ->
    wt_stmt ret lp n (If c s1 s2) n' (a1 && a2)
| WT_While lp n inv c body nb ab :
    incl inv n ->
    wt_expr inv c TBool ->
    wt_stmts ret (Some (inv, inv)) (narrow true c ++ inv) body nb ab ->
    (ab = true \/ incl inv nb) ->
    wt_stmt ret lp n (While c body) inv false
| WT_ForRange lp n inv x a b step body nb ab :
    nth_error locals x = Some TInt ->
    wt_expr n a TInt -> wt_expr n b TInt ->
    incl inv n -> Forall (fun f => fact_local f <> x) inv ->
    wt_stmts ret (Some (inv, inv)) inv body nb ab ->
    (ab = true \/ incl inv nb) ->
    wt_stmt ret lp n (ForRange x a b step body) inv false
| WT_SetIndex lp n a b e t :
    wt_expr n a (TList t) -> wt_expr n b TInt -> wt_expr n e t ->
    wt_stmt ret lp n (SetIndex a b e) n false
| WT_ListLoop lp n inv x tmp k t body nb ab :
    nth_error locals x = Some t ->
    nth_error locals tmp = Some (TList t) ->
    nth_error locals k = Some TInt ->
    incl inv n -> Forall (fun f => fact_local f <> x) inv -> Forall (fun f => fact_local f <> k) inv ->
    wt_stmts ret (Some (inv, inv)) inv body nb ab ->
    (ab = true \/ incl inv nb) ->
    wt_stmt ret lp n (ListLoop x tmp k body) inv false
| WT_Print lp n args ts :
    Forall2 (wt_expr n) args ts ->
    Forall printable ts ->
    wt_stmt ret lp n (Print args) n false
| WT_ReturnNone lp n n' :
    sub TNone ret ->
    wt_stmt ret lp n (Return None) n' true
| WT_Return lp n n' e :
    wt_expr n e ret ->
    wt_stmt ret lp n (Return (Some e)) n' true
| WT_Raise lp n n' x :
    wt_stmt ret lp n (Raise x) n' true
| WT_Try lp n body hs orelse fin nb ab nj ah no ao nf af :
    wt_stmts ret lp n body nb ab ->
    wt_handlers ret lp hs nj ah ->
    wt_stmts ret lp nb orelse no ao ->
    (ao = true \/ incl nj no) ->
    wt_stmts ret lp nj fin nf af ->
    wt_fin ret lp fin ->
    wt_stmt ret lp n (Try body hs orelse fin) nf (af || ((ab || ao) && ah))
| WT_Break n n' lc lb :
    incl lb n ->
    wt_stmt ret (Some (lc, lb)) n Break n' true
| WT_Continue n n' lc lb :
    incl lc n ->
    wt_stmt ret (Some (lc, lb)) n Continue n' true
| WT_Pass lp n :
    wt_stmt ret lp n Pass n false

with wt_stmts (ret : ty) : loop_ctx -> list fact -> list stmt -> list fact -> bool -> Prop :=
| WT_Nil lp n :
    wt_stmts ret lp n [] n false
| WT_Cons lp n s ss n1 n2 a1 a2 :
    wt_stmt ret lp n s n1 a1 ->
    wt_stmts ret lp n1 ss n2 a2 ->
    wt_stmts ret lp n (s :: ss) n2 (a1 || a2)

(** [wt_handlers ret lp hs nj a]: each handler is well typed, starting with no narrowing, and
    leaves at least [nj] if it completes normally; [a]: none completes normally. *)
with wt_handlers (ret : ty) : loop_ctx -> list (list exc * list stmt) -> list fact -> bool -> Prop :=
| WTH_Nil lp nj :
    wt_handlers ret lp [] nj true
| WTH_Cons lp cs b hs nj nh ah a :
    wt_stmts ret lp [] b nh ah ->
    (ah = true \/ incl nj nh) ->
    wt_handlers ret lp hs nj a ->
    wt_handlers ret lp ((cs, b) :: hs) nj (ah && a)

(** [wt_fin ret lp fin]: [fin] is well typed when entered by a [return] or an exception, and
    by a [break] or a [continue], keeping what the loop requires. *)
with wt_fin (ret : ty) : loop_ctx -> list stmt -> Prop :=
| WTF_NoLoop fin nr ar :
    wt_stmts ret None [] fin nr ar ->
    wt_fin ret None fin
| WTF_Loop lc lb fin nr ar nfb afb nfc afc :
    wt_stmts ret (Some (lc, lb)) [] fin nr ar ->
    wt_stmts ret (Some (lc, lb)) lb fin nfb afb ->
    (afb = true \/ incl lb nfb) ->
    wt_stmts ret (Some (lc, lb)) lc fin nfc afc ->
    (afc = true \/ incl lc nfc) ->
    wt_fin ret (Some (lc, lb)) fin.

End Rules.

Definition wt_func (cl : list cls) (sg : list sig) (f : func) : Prop :=
  exists n a,
    wt_stmts cl sg (flocals f) (fret f) None [] (fbody f) n a /\
    (a = true \/ sub TNone (fret f)).

Definition wt_program (p : program) : Prop :=
  Forall (wt_func (classes p) (sigs p)) (funcs p).

(** A frame agrees with the locals' types. *)
Definition store_ok (tg : list otag) (locals : list ty) (st : store) : Prop :=
  forall x v, st x = Some v -> exists t, nth_error locals x = Some t /\ has_type tg v t.

(** Every object holds values of its class's field types, and every list values of its
    element type. *)
Definition heap_ok (cl : list cls) (h : heap) : Prop :=
  forall l o vs, nth_error (olist h) l = Some (o, vs) ->
    match o with
    | OClass c => exists k, nth_error cl c = Some k /\ Forall2 (has_type (tags h)) vs (cfields k)
    | OList t => Forall (fun v => has_type (tags h) v t) vs
    | _ => False  (** what only the interpreter makes *)
    end.

(** The locals in [n] hold objects (are not None). *)
Definition narrow_ok (n : list fact) (st : store) : Prop :=
  forall f, In f n ->
    match f with
    | FIs x k => exists v, st x = Some v /\ vkind v = k
    | FIsNot x k => exists v, st x = Some v /\ vkind v <> k
    end.

(** The heap only grows: objects are added at the end. *)
Definition extends (tg tg' : list otag) : Prop := exists rest, tg' = tg ++ rest.
