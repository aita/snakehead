(* SPDX-License-Identifier: MIT *)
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
| Sub_NoneOpt c : sub TNone (TOptional c)
| Sub_Union t ts : In t ts -> sub t (TUnion ts)
| Sub_Unions ts ts' : incl ts ts' -> sub (TUnion ts) (TUnion ts')
| Sub_OptUnion c ts : In (TClass c) ts -> In TNone ts -> sub (TOptional c) (TUnion ts)
| Sub_Any t : sub t TAny
| Sub_Member t u ts : In u ts -> sub t u -> sub t (TUnion ts)  (** a subtype of a member *)
| Sub_Each ts u : Forall (fun t => sub t u) ts -> sub (TUnion ts) u  (** every member a subtype *)
| Sub_Tuple ts us : Forall2 sub ts us -> sub (TTuple ts) (TTuple us).
    (** item by item: a tuple never changes *)

(** What each object in the heap is. That never changes, so this only grows. *)
Definition tags (h : heap) : list otag := map fst (olist h).

(** The classes whose objects a value of [t] may be: of a class, or of a union of classes. *)
Definition classes_of (t : ty) : option (list nat) :=
  match t with
  | TClass d => Some [d]
  | TUnion ts =>
    fold_right (fun u acc => match u, acc with TClass d, Some ds => Some (d :: ds) | _, _ => None end) (Some []) ts
  | _ => None
  end.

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
| HT_Tuple vs ts : Forall2 (has_type tg) vs ts -> has_type tg (VTuple vs) (TTuple ts)
| HT_Union v t ts : In t ts -> has_type tg v t -> has_type tg v (TUnion ts)
| HT_Any v t : has_type tg v t -> has_type tg v TAny
| HT_Dict l kt vt : nth_error tg l = Some (OMap kt vt) -> has_type tg (VRef l) (TDict kt vt)
| HT_Param v i : has_type tg v (TParam i).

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
  Hypothesis HUnion : forall v t ts, In t ts -> has_type tg v t -> P v t -> P v (TUnion ts).
  Hypothesis HAny : forall v t, has_type tg v t -> P v t -> P v TAny.
  Hypothesis HDict : forall l kt vt, nth_error tg l = Some (OMap kt vt) -> P (VRef l) (TDict kt vt).
  Hypothesis HParam : forall v i, P v (TParam i).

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
    | HT_Union _ v t ts Hi Hv => HUnion v t ts Hi Hv (has_type_ind' v t Hv)
    | HT_Any _ v t Hv => HAny v t Hv (has_type_ind' v t Hv)
    | HT_Dict _ l kt vt Hl => HDict l kt vt Hl
    | HT_Param _ v i => HParam v i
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

(** Whether local [x] may hold a value of kind [k], given the facts [n]. *)
Definition kind_ok (n : list fact) (x : nat) (k : kind) : bool :=
  forallb (fun f =>
    match f with
    | FIs y j => negb (Nat.eqb y x) || kind_eqb k j
    | FIsNot y j => negb (Nat.eqb y x) || negb (kind_eqb k j)
    end) n.

Definition all_kinds : list kind := [VKInt; VKBool; VKNone; VKStr; VKFloat; VKTuple; VKRef; VKOther].

(** Whether [n] leaves some local no kind: no store is so, and its branch never runs. *)
Definition dead (n : list fact) : bool :=
  existsb (fun g => forallb (fun k => negb (kind_ok n (fact_local g) k)) all_kinds) n.

(** Whether the kinds [n] leaves the local of [f] are [f]'s too. *)
Definition holds (n : list fact) (f : fact) : bool :=
  existsb (fun g => Nat.eqb (fact_local g) (fact_local f)) n &&
  forallb (fun k => negb (kind_ok n (fact_local f) k) || kind_ok [f] (fact_local f) k) all_kinds.

(** Whether a store of which [n] holds is one of which [f] does. *)
Definition implied (n : list fact) (f : fact) : bool := holds n f || dead n.
Definition entails (n n' : list fact) : Prop := Forall (fun f => implied n f = true) n'.

Definition fmem (f : fact) (l : list fact) : bool := existsb (fact_eqb f) l.

(** What two ways to the same place both show: the facts of either that the other implies, and of a local
    that each gives a kind, the kinds that neither gives it ([isinstance(x, (int, str))]: not None). *)
Definition meet (m n : list fact) : list fact :=
  let d1 := dead m in
  let d2 := dead n in
  let both := fun f => (holds m f || d1) && (holds n f || d2) in
  filter both m ++ filter (fun f => both f && negb (fmem f m)) n ++
  filter both (flat_map (fun f => match f with
                                  | FIs x _ => if fmem f m && fmem f n then [] else map (FIsNot x) all_kinds
                                  | FIsNot _ _ => []
                                  end) (m ++ n)).

Lemma meet_both m n f : In f (meet m n) -> implied m f = true /\ implied n f = true.
Proof.
  unfold meet. cbv zeta. intro H. apply in_app_or in H as [H | H]; [| apply in_app_or in H as [H | H]];
    apply filter_In in H as [_ H]; [| apply andb_true_iff in H as [H _] |]; apply andb_true_iff in H; exact H.
Qed.

Lemma meet_l m n : entails m (meet m n).
Proof. apply Forall_forall. intros f H. apply (meet_both _ _ _ H). Qed.

Lemma meet_r m n : entails n (meet m n).
Proof. apply Forall_forall. intros f H. apply (meet_both _ _ _ H). Qed.

Fixpoint narrow (b : bool) (e : expr) : list fact :=
  match e with
  | IsNone (Local x) is_ => if Bool.eqb b is_ then [FIs x VKNone] else [FIsNot x VKNone]
  | X (XIsKind k) [Local x] => if b then [FIs x k] else [FIsNot x k]
  | Not a => narrow (negb b) a
  | And a c => if b then narrow true a ++ narrow true c else meet (narrow false a) (narrow false c)
  | Or a c => if b then meet (narrow true a) (narrow true c) else narrow false a ++ narrow false c
  | _ => []
  end.

(** [m] types alternating [a] and [b], [a] first: a dict display's keys and values. *)
Fixpoint alt (a b : ty) (m : nat) : list ty :=
  match m with O => [] | S m' => a :: alt b a m' end.

(** The keys and values of a dict of [dict[kt, vt]], alternating. *)
Fixpoint kv_ok (tg : list otag) (kt vt : ty) (kvs : list value) : Prop :=
  match kvs with
  | [] => True
  | k :: v :: r => has_type tg k kt /\ has_type tg v vt /\ kv_ok tg kt vt r
  | [_] => False
  end.

(** The kinds of a type's values. *)
Fixpoint tkinds (t : ty) : list kind :=
  match t with
  | TInt => [VKInt] | TBool => [VKBool] | TNone => [VKNone] | TStr => [VKStr] | TFloat => [VKFloat]
  | TClass _ | TList _ => [VKRef] | TOptional _ => [VKNone; VKRef] | TTuple _ => [VKTuple]
  | TUnion ts => flat_map tkinds ts
  | TAny => [VKInt; VKBool; VKNone; VKStr; VKFloat; VKTuple; VKRef; VKOther]
  | TDict _ _ => [VKRef]
  | TParam _ => [VKInt; VKBool; VKNone; VKStr; VKFloat; VKTuple; VKRef; VKOther]
  end.

(** The type whose values are those of kind [k], if one is: what an [Any] is read as. *)
Definition kind_ty (k : kind) : option ty :=
  match k with
  | VKInt => Some TInt | VKBool => Some TBool | VKNone => Some TNone | VKStr => Some TStr
  | VKFloat => Some TFloat | VKTuple | VKRef | VKOther => None
  end.

(** Whether local [x] may hold a value of type [t], given the facts [n]. *)
Definition compat (n : list fact) (x : nat) (t : ty) : bool := existsb (kind_ok n x) (tkinds t).

(** The facts about [x] a read of it goes by, [x] of a type with the kinds [ks]: the last ones, as
    far back as they leave a kind. Facts that leave none are those of a branch that never runs
    ([x = 5], then the body of [if isinstance(x, str)]): there [x] is what the last test says. *)
Fixpoint live_from (ks : list kind) (x : nat) (seen n : list fact) : list fact :=
  match n with
  | [] => seen
  | f :: n' =>
    if Nat.eqb (fact_local f) x then
      if existsb (kind_ok (f :: seen) x) ks then live_from ks x (f :: seen) n' else seen
    else live_from ks x seen n'
  end.
Definition live (ks : list kind) (x : nat) (n : list fact) : list fact := live_from ks x [] n.

Definition is_class (t : ty) : bool := match t with TClass _ => true | _ => false end.

(** What a value of type [t] in [x] shows of [x]: not None for an object, of one class or of any of several (a
    class with subclasses is their union), its kind for a plain value, a list, a dict or a tuple. *)
Definition shown (x : nat) (t : ty) : list fact :=
  match t with
  | TClass _ => [FIsNot x VKNone]
  | TUnion ts => if forallb is_class ts then [FIsNot x VKNone] else []
  | TInt => [FIs x VKInt] | TBool => [FIs x VKBool] | TNone => [FIs x VKNone]
  | TStr => [FIs x VKStr] | TFloat => [FIs x VKFloat]
  | TList _ | TDict _ _ => [FIs x VKRef] | TTuple _ => [FIs x VKTuple]
  | _ => []
  end.

(** The same of a local declared [tx]: only a union, an optional or an [Any] is told anything. *)
Definition told (x : nat) (tx t : ty) : list fact :=
  match tx with TUnion _ | TOptional _ | TAny => shown x t | _ => [] end.

(** The narrowing after [x = e], [x] declared [tx] and [e] of type [t]. *)
Definition assign_narrow (x : nat) (tx t : ty) (n : list fact) : list fact := told x tx t ++ forget x n.

(** What [print] and an f-string take here: [int], [bool], [None] and [str] values. *)
Definition printable (t : ty) : Prop := t = TInt \/ t = TBool \/ t = TNone \/ t = TStr.

(** Whether a statement holds a [break] of the loop it is in. *)
Fixpoint breaks (s : stmt) : bool :=
  match s with
  | Break => true
  | If _ s1 s2 => existsb breaks s1 || existsb breaks s2
  | Try body hs orelse fin =>
    existsb breaks body || existsb (fun hd => existsb breaks (snd hd)) hs || existsb breaks orelse || existsb breaks fin
  | _ => false
  end.

(** What the checker takes for the narrowing after [while c] of the invariant [inv]: that [c] does not hold, where
    no [break] leaves the loop. (Another choice would be checked no less: [WT_While].) *)
Definition while_out (c : expr) (body : list stmt) (inv : list fact) : list fact :=
  if existsb breaks body then inv else narrow false c ++ inv.

(** The locals a statement list assigns. *)
Fixpoint assigned_stmt (s : stmt) : list nat :=
  let fix go (l : list stmt) : list nat :=
      match l with
      | [] => []
      | x :: l' => assigned_stmt x ++ go l'
      end in
  match s with
  | Assign x _ => [x]
  | If _ s1 s2 => go s1 ++ go s2
  | While _ body => go body
  | ForRange x _ _ _ body => x :: go body
  | ListLoop x _ k body => x :: k :: go body
  | Try body hs orelse fin =>
    go body ++ concat (map (fun hd => go (snd hd)) hs) ++ go orelse ++ go fin
  | _ => []
  end.

Fixpoint assigned (l : list stmt) : list nat :=
  match l with
  | [] => []
  | x :: l' => assigned_stmt x ++ assigned l'
  end.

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
    In (FIsNot x VKNone) n ->
    wt_expr n (Local x) (TClass c)
| WT_LocalMember n0 x ts t :
    incl n0 n ->
    nth_error locals x = Some (TUnion ts) ->
    In t ts ->
    (forall t', In t' ts -> compat n0 x t' = true -> t' = t) ->
    wt_expr n (Local x) t
| WT_LocalMembers n0 x ts :
    (** a union local narrowed to the members its facts allow (an object of a class hierarchy,
        not None) *)
    nth_error locals x = Some (TUnion ts) ->
    incl n0 n ->
    wt_expr n (Local x) (TUnion (filter (compat n0 x) ts))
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
| WT_CallVirt tbl r a0 args t0 ds ps :
    (** a virtual call: the receiver an object of one of classes [ds], each of which the table
        gives a function taking an object of it first, the rest [ps], and giving a subtype of
        [r] *)
    wt_expr n a0 t0 ->
    classes_of t0 = Some ds ->
    Forall (fun d => exists f p0 r', vlookup tbl d = Some f /\ nth_error sg f = Some (p0 :: ps, r')
                                     /\ sub (TClass d) p0 /\ sub r' r) ds ->
    Forall2 (wt_expr n) args ps ->
    wt_expr n (Call (Virt tbl r) (a0 :: args)) r
| WT_Ctor c s k args :
    nth_error cl c = Some k ->
    Forall2 (wt_expr n) args (cfields k) ->
    wt_expr n (Call (Ctor c s) args) (TClass c)
| WT_Field o c i t :
    wt_expr n o (TClass c) ->
    field_ty cl c i = Some t ->
    wt_expr n (Field o c i) t
| WT_FieldUnion o ts c i t :
    (** a field of an object of one of several classes (a base class's type: its subclasses),
        at the same place and of the same type in each *)
    wt_expr n o (TUnion ts) ->
    Forall (fun u => exists d, u = TClass d /\ field_ty cl d i = Some t) ts ->
    wt_expr n (Field o c i) t
| WT_IsNone a c is_ :
    wt_expr n a (TOptional c) ->
    wt_expr n (IsNone a is_) TBool
| WT_IsNoneAny a t is_ :
    wt_expr n a t ->
    wt_expr n (IsNone a is_) TBool
| WT_NotNone a c :
    wt_expr n a (TOptional c) ->
    wt_expr n (NotNone a) (TClass c)
| WT_NotNoneUnion a ts :
    (** an object of one of several classes, or None: the classes *)
    wt_expr n a (TUnion ts) ->
    Forall (fun t => t = TNone \/ exists d, t = TClass d) ts ->
    wt_expr n (NotNone a) (TUnion (filter (fun t => match t with TNone => false | _ => true end) ts))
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
| WT_AnyGet e k t :
    wt_expr n e TAny ->
    kind_ty k = Some t ->
    wt_expr n (X (XAnyGet k) [e]) t
| WT_DictNew kt vt args :
    Forall2 (wt_expr n) args (alt kt vt (length args)) ->
    wt_expr n (X (XDictNew kt vt) args) (TDict kt vt)
| WT_DictGet d k kt vt :
    wt_expr n d (TDict kt vt) -> wt_expr n k kt -> wt_expr n (X XDictGet [d; k]) vt
| WT_DictSet d k v kt vt :
    wt_expr n d (TDict kt vt) -> wt_expr n k kt -> wt_expr n v vt -> wt_expr n (X XDictSet [d; k; v]) TNone
| WT_DictHas d k kt vt :
    wt_expr n d (TDict kt vt) -> wt_expr n k kt -> wt_expr n (X XDictHas [d; k]) TBool
| WT_DictLen d kt vt :
    wt_expr n d (TDict kt vt) -> wt_expr n (X XDictLen [d]) TInt
| WT_DictKeys d kt vt :
    wt_expr n d (TDict kt vt) -> wt_expr n (X XDictKeys [d]) (TList kt)
| WT_IsKind e t k :
    wt_expr n e t ->
    wt_expr n (X (XIsKind k) [e]) TBool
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
    wt_stmt ret lp n (Assign x e) (assign_narrow x tx t n) false
| WT_SetField lp n o c i e t :
    wt_expr n o (TClass c) ->
    field_ty cl c i = Some t ->
    wt_expr n e t ->
    wt_stmt ret lp n (SetField o c i e) n false
| WT_SetFieldUnion lp n o ts c i e t :
    (** a field of an object of one of several classes, at the same place and of the same type
        in each *)
    wt_expr n o (TUnion ts) ->
    Forall (fun u => exists d, u = TClass d /\ field_ty cl d i = Some t) ts ->
    wt_expr n e t ->
    wt_stmt ret lp n (SetField o c i e) n false
| WT_ExprStmt lp n e t :
    wt_expr n e t ->
    wt_stmt ret lp n (ExprStmt e) n false
| WT_If lp n c s1 s2 n1 n2 n' a1 a2 :
    wt_expr n c TBool ->
    wt_stmts ret lp (narrow true c ++ n) s1 n1 a1 ->
    wt_stmts ret lp (narrow false c ++ n) s2 n2 a2 ->
    (a1 = true \/ entails n1 n') ->
    (a2 = true \/ entails n2 n') ->
    wt_stmt ret lp n (If c s1 s2) n' (a1 && a2)
| WT_While lp n inv out c body nb ab :
    incl inv n ->
    wt_expr inv c TBool ->
    wt_stmts ret (Some (inv, out)) (narrow true c ++ inv) body nb ab ->
    (ab = true \/ incl inv nb) ->
    incl out (narrow false c ++ inv) ->
    wt_stmt ret lp n (While c body) out false
    (** left where the test does not hold, or by a [break], which holds [out] too *)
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
| WT_Try lp n n0 body hs orelse fin nb ab nj ah no ao nf af :
    wt_stmts ret lp n body nb ab ->
    (** a handler knows of the locals the body does not assign what held before the [try] *)
    incl n0 n -> Forall (fun f => ~ In (fact_local f) (assigned body)) n0 ->
    wt_handlers ret lp n0 hs nj ah ->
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

(** [wt_handlers ret lp n0 hs nj a]: each handler is well typed, starting with [n0], and
    leaves at least [nj] if it completes normally; [a]: none completes normally. *)
with wt_handlers (ret : ty) : loop_ctx -> list fact -> list (list exc * list stmt) -> list fact -> bool -> Prop :=
| WTH_Nil lp n0 nj :
    wt_handlers ret lp n0 [] nj true
| WTH_Cons lp n0 cs b hs nj nh ah a :
    wt_stmts ret lp n0 b nh ah ->
    (ah = true \/ incl nj nh) ->
    wt_handlers ret lp n0 hs nj a ->
    wt_handlers ret lp n0 ((cs, b) :: hs) nj (ah && a)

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
    | OMap kt vt => kv_ok (tags h) kt vt vs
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
