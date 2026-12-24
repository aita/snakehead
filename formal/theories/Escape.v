(* SPDX-License-Identifier: MIT *)
(** * Escape analysis: an object in its function's frame never outlives it

    The compiler's escape analysis puts an object in the frame of the function that makes it
    (C++ [snakehead::stack<T>], not the heap) when the object never outlives that function:
    the allocation sites it places so ([Escape.frame_sites]), with each function's parameters
    summarised as borrowed (the callee keeps no reference) or escaping. This file checks such a
    placement and proves it safe.

    A local is kept ([kept]) when it may hold an object that must not escape: a borrowed
    parameter, or a local assigned one. [sens] says which expressions may give such an object:
    a kept local, an allocation at a frame site, and what passes a value through ([if]
    expressions, [and] / [or], a checked read of a narrowed value). [esc_ok] refuses every use
    that would let one escape: returned, stored in a field (or in a new object's), or passed to a
    parameter the callee does not borrow.

    The theorem: no field of any object ever refers to an object made at a frame site, and a
    call never returns one ([escape_sound], [frame_objects_unreferenced]). So the only
    references to a frame object are in the frames of the calls that hold it: the one that made
    it, and callees it was lent to; once the maker returns, nothing refers to it.

    Not modelled: in a loop the compiler reuses a frame object's storage at the next iteration,
    so it also requires that only the local the object is assigned to holds it there; and its
    frame budget. Both only make it place fewer objects in the frame. *)

From Stdlib Require Import ZArith List Bool Lia PeanoNat.
From Snakehead.Formal Require Import Syntax Semantics Soundness Checker Raises.
Import ListNotations.

Section Escape.

Variable p : program.
Variable opq : ty -> list exc -> list bool -> list value -> heap -> outcome (value * heap).

(** The frame sites. *)
Variable FS : list nat.

(** Each function's parameters, borrowed ([true]) or escaping. *)
Variable B : list (list bool).

(** The makers: the functions that may give back an object made at a frame site (the function of
    a class's [__init__], which makes the object its caller places in its own frame). *)
Variable MK : list nat.

Definition maker (f : nat) : bool := mem f MK.

Definition borrowed (f i : nat) : bool :=
  match nth_error B f with Some bs => nth i bs false | None => false end.

(** ** The check *)

(** Whether [e] may give an object that must not escape, the locals [K] kept. *)
Fixpoint sens (K : list nat) (e : expr) : bool :=
  match e with
  | Local x => mem x K
  | Call (Ctor _ s) _ => mem s FS
  | Call (Func f) _ => maker f
  | Call (Virt tbl _) _ => existsb (fun pr => maker (snd pr)) tbl
  | IfExp _ a b => sens K a || sens K b
  | And _ b | Or _ b => sens K b
  | NotNone a => sens K a
  | X (XTupleGet _) [a] | X (XAnyGet _) [a] => sens K a
  | _ => false
  end.

(** Arguments [i], [i + 1], ... of a call of [f]: one that may give such an object goes to a
    borrowed parameter. *)
Fixpoint pass_ok (K : list nat) (f i : nat) (args : list expr) : bool :=
  match args with
  | [] => true
  | a :: args' => (negb (sens K a) || borrowed f i) && pass_ok K f (S i) args'
  end.

(** The same for a construct outside the checked part, argument [i] lent when [nth i bs]. *)
Fixpoint pass_bs (K : list nat) (bs : list bool) (i : nat) (args : list expr) : bool :=
  match args with
  | [] => true
  | a :: args' => (negb (sens K a) || nth i bs false) && pass_bs K bs (S i) args'
  end.

Fixpoint eok (K : list nat) (e : expr) : bool :=
  match e with
  | Int _ | Bool _ | None_ | Local _ | Str _ => true
  | Arith _ a b | Compare _ a b | And a b | Or a b | Concat a b | StrCompare _ a b => eok K a && eok K b
  | Neg a | Not a | Field a _ _ | IsNone a _ | NotNone a | Len a => eok K a
  | Format parts => forallb (eok K) parts
  | IfExp c a b => eok K c && eok K a && eok K b
  | Call (Func f) args => pass_ok K f 0 args && forallb (eok K) args
  | Call (Virt tbl _) args => forallb (fun pr => pass_ok K (snd pr) 0 args) tbl && forallb (eok K) args
  | Call (Ctor _ _) args => forallb (fun a => negb (sens K a)) args && forallb (eok K) args
  | ListLit _ es => forallb (fun a => negb (sens K a)) es && forallb (eok K) es
  | Index a b => eok K a && eok K b
  | Append a b => eok K a && eok K b && negb (sens K b)
  | Global _ => false  (* not yet checked *)
  | X (XOpaque _ _ _ bs) args => pass_bs K bs 0 args && forallb (eok K) args
  | X (XFloat _) args | X (XTupleGet _) args | X (XIsKind _) args | X (XAnyGet _) args => forallb (eok K) args
  | X XTuple args | X (XDictNew _ _) args => forallb (fun a => negb (sens K a)) args && forallb (eok K) args
  | X XDictGet args | X XDictHas args | X XDictLen args | X XDictKeys args => forallb (eok K) args
  | X XDictSet args =>
    forallb (eok K) args && match args with [_; k; v] => negb (sens K k) && negb (sens K v) | _ => false end
  | X _ _ => false
  end.

(** [mk]: whether the function is a maker, which may return such an object. *)
Fixpoint sok (mk : bool) (K : list nat) (s : stmt) : bool :=
  match s with
  | Assign x e => eok K e && (negb (sens K e) || mem x K)
  | SetField o _ _ e => eok K o && eok K e && negb (sens K e)
  | ExprStmt e => eok K e
  | If c s1 s2 => eok K c && forallb (sok mk K) s1 && forallb (sok mk K) s2
  | While c body => eok K c && forallb (sok mk K) body
  | ForRange _ a b _ body => eok K a && eok K b && forallb (sok mk K) body
  | SetIndex a b e => eok K e && eok K a && eok K b && negb (sens K e)
  | ListLoop _ _ _ body => forallb (sok mk K) body
  | SetGlobal _ _ => false
  | Print args => forallb (eok K) args
  | Return (Some e) => eok K e && (mk || negb (sens K e))
  | Return None | Raise _ | Break | Continue | Pass => true
  | Try body hs orelse fin =>
    forallb (sok mk K) body && forallb (fun hd => forallb (sok mk K) (snd hd)) hs &&
    forallb (sok mk K) orelse && forallb (sok mk K) fin
  end.

(** The assignments of a statement. *)
Fixpoint assigns (s : stmt) : list (nat * expr) :=
  match s with
  | Assign x e => [(x, e)]
  | If _ s1 s2 => flat_map assigns s1 ++ flat_map assigns s2
  | While _ body | ForRange _ _ _ _ body | ListLoop _ _ _ body => flat_map assigns body
  | Try body hs orelse fin =>
    flat_map assigns body ++ flat_map (fun hd => flat_map assigns (snd hd)) hs ++
    flat_map assigns orelse ++ flat_map assigns fin
  | _ => []
  end.

(** The kept locals: from the borrowed parameters, each local assigned what may give a kept
    object, to a fixed point ([sok] checks it is one). *)
Fixpoint close (n : nat) (asg : list (nat * expr)) (K : list nat) : list nat :=
  match n with
  | O => K
  | S n' =>
    close n' asg (K ++ map fst (filter (fun xe => sens K (snd xe) && negb (mem (fst xe) K)) asg))
  end.

Definition kept (f : nat) (fn : func) : list nat :=
  let asg := flat_map assigns (fbody fn) in
  close (S (length asg)) asg (filter (borrowed f) (seq 0 (length (fparams fn)))).

Definition func_esc_ok (f : nat) (fn : func) : bool :=
  let K := kept f fn in
  forallb (fun i => negb (borrowed f i) || mem i K) (seq 0 (length (fparams fn))) &&
  forallb (sok (maker f) K) (fbody fn).

Fixpoint funcs_esc_ok (i : nat) (fs : list func) : bool :=
  match fs with
  | [] => true
  | fn :: fs' => func_esc_ok i fn && funcs_esc_ok (S i) fs'
  end.

Definition esc_ok : bool := funcs_esc_ok 0 (funcs p).

Lemma funcs_esc_ok_nth i fs f fn :
  funcs_esc_ok i fs = true -> nth_error fs f = Some fn -> func_esc_ok (i + f) fn = true.
Proof.
  revert i f. induction fs as [| g fs IH]; intros i [| f] H Hf; simpl in *; try discriminate.
  - apply andb_true_iff in H as [H _]. inversion Hf. subst. rewrite Nat.add_0_r. exact H.
  - apply andb_true_iff in H as [_ H]. replace (i + S f) with (S i + f) by lia. eauto.
Qed.

(** ** Heaps *)

(** Whether an object made at site [s] is in the frame (a list never is). *)
Definition frame_site (s : option nat) : bool :=
  match s with Some s => mem s FS | None => false end.

(** [v] is no object made at a frame site. *)
Fixpoint notframe (h : heap) (v : value) : Prop :=
  match v with
  | VRef l => exists s, nth_error (vlist (sites h)) l = Some s /\ frame_site s = false
  | VTuple vs =>
    (fix all (vs : list value) : Prop :=
       match vs with [] => True | w :: ws => notframe h w /\ all ws end) vs
  | _ => True
  end.

(** A tuple is no frame object, nor holds one, when its items are not and do not. *)
Lemma notframe_tuple h vs : notframe h (VTuple vs) <-> Forall (notframe h) vs.
Proof.
  induction vs as [| w ws IH]; simpl; split; auto.
  - intros [Hw Hws]. constructor; [exact Hw | apply IH; exact Hws].
  - intros Hf. inversion Hf; subst. split; [assumption | apply IH; assumption].
Qed.

(** An induction principle that sees inside a tuple's items. *)
Section ValueInd.
  Variable P : value -> Prop.
  Hypothesis HTuple : forall vs, Forall P vs -> P (VTuple vs).
  Hypothesis HInt : forall n, P (VInt n).
  Hypothesis HBool : forall b, P (VBool b).
  Hypothesis HNone : P VNone.
  Hypothesis HStr : forall s, P (VStr s).
  Hypothesis HRef : forall l, P (VRef l).
  Hypothesis HFloat : forall f, P (VFloat f).
  Hypothesis HFun : forall f env, P (VFun f env).
  Hypothesis HBytes : forall s, P (VBytes s).

  Fixpoint value_ind' (v : value) : P v :=
    match v with
    | VTuple vs =>
      HTuple vs
        ((fix go (l : list value) : Forall P l :=
            match l with
            | [] => Forall_nil P
            | x :: l' => Forall_cons x (value_ind' x) (go l')
            end) vs)
    | VInt n => HInt n | VBool b => HBool b | VNone => HNone | VStr s => HStr s
    | VRef l => HRef l | VFloat f => HFloat f | VFun f env => HFun f env | VBytes s => HBytes s
    end.
End ValueInd.

(** No field refers to an object made at a frame site. *)
Definition G (h : heap) : Prop :=
  length (vlist (sites h)) = length (olist h) /\
  forall l c vs, nth_error (olist h) l = Some (c, vs) -> Forall (notframe h) vs.

Lemma G_empty : G empty_heap.
Proof. split; [reflexivity | intros [] c vs H; discriminate]. Qed.

(** The sites known only grow. *)
Definition hgrow (h h' : heap) : Prop := exists r, vlist (sites h') = vlist (sites h) ++ r.

Lemma hgrow_refl h : hgrow h h.
Proof. exists []. rewrite app_nil_r. reflexivity. Qed.

Lemma hgrow_trans a b c : hgrow a b -> hgrow b c -> hgrow a c.
Proof. intros [r1 E1] [r2 E2]. exists (r1 ++ r2). rewrite E2, E1, app_assoc. reflexivity. Qed.

Lemma notframe_grow h h' v : hgrow h h' -> notframe h v -> notframe h' v.
Proof.
  intros [r E]. induction v using value_ind'; simpl; auto.
  - intros H'. apply notframe_tuple in H'. apply notframe_tuple.
    induction H as [| w ws Hw Hws IH]; constructor; inversion H'; subst; auto.
  - intros (s & Hs & Hm).
    exists s. split; auto. rewrite E. rewrite nth_error_app1; auto. apply nth_error_Some. congruence.
Qed.

Lemma Forall_notframe_grow h h' vs : hgrow h h' -> Forall (notframe h) vs -> Forall (notframe h') vs.
Proof. intros Hg H. eapply Forall_impl; [| exact H]. intros. eapply notframe_grow; eauto. Qed.

(** What an evaluation from heap [h] leaves. *)
Definition hok (h h' : heap) : Prop := G h' /\ hgrow h h'.

Lemma hok_refl h : G h -> hok h h.
Proof. split; auto using hgrow_refl. Qed.

Lemma hok_trans a b c : hok a b -> hok b c -> hok a c.
Proof. intros [_ H1] [H2 H3]. split; eauto using hgrow_trans. Qed.

Lemma emit_ok h vs : G h -> hok h (emit h vs).
Proof.
  intros [Hl Ho]. split; [split |].
  - exact Hl.
  - intros l c ws Hw. eapply Forall_notframe_grow; [exists []; simpl; rewrite app_nil_r; reflexivity | exact (Ho l c ws Hw)].
  - exists []. simpl. rewrite app_nil_r. reflexivity.
Qed.

Lemma set_cur_ok h x : G h -> hok h (set_cur h x).
Proof.
  intros [Hl Ho]. split; [split |].
  - exact Hl.
  - intros l c ws Hw. eapply Forall_notframe_grow; [exists []; simpl; rewrite app_nil_r; reflexivity | exact (Ho l c ws Hw)].
  - exists []. simpl. rewrite app_nil_r. reflexivity.
Qed.

Lemma alloc_esc h c vs s :
  G h -> Forall (notframe h) vs ->
  hok h (alloc h (c, vs) s) /\
  (frame_site s = false -> notframe (alloc h (c, vs) s) (VRef (olen h))).
Proof.
  intros [Hl Ho] Hvs.
  assert (Hg : hgrow h (alloc h (c, vs) s)) by (exists [s]; apply vlist_push).
  split; [split; [split |] |].
  - rewrite olist_alloc, length_app. unfold alloc; cbn [sites]. rewrite vlist_push, length_app. simpl. lia.
  - intros l c' ws Hw. rewrite olist_alloc in Hw.
    destruct (Nat.lt_ge_cases l (length (olist h))) as [Hlt | Hge].
    + rewrite nth_error_app1 in Hw by exact Hlt. eapply Forall_notframe_grow; eauto.
    + rewrite nth_error_app2 in Hw by exact Hge.
      destruct (l - length (olist h)) as [| k]; simpl in Hw.
      * inversion Hw. subst. eapply Forall_notframe_grow; eauto.
      * destruct k; discriminate.
  - exact Hg.
  - intros Hs. simpl. exists s. split; auto.
    rewrite vlist_push, <- olen_spec, nth_error_app2 by lia. rewrite Hl, Nat.sub_diag. reflexivity.
Qed.

Lemma write_field_esc h vo i v h' :
  G h -> notframe h v -> write_field h vo i v = Ok h' -> hok h h'.
Proof.
  intros [Hl Ho] Hv E. unfold write_field in E. destruct vo; try discriminate.
  destruct (oget h l) as [[c ws] |] eqn:El; try discriminate. rewrite oget_spec in El.
  destruct (Nat.ltb i (length ws)) eqn:Ei; try discriminate. inversion E. subst. clear E.
  assert (Hl' : l < length (olist h)) by (apply nth_error_Some; congruence).
  assert (Hg : hgrow h (mkheap (oset h l (c, set_nth ws i v)) (out h) (sites h) (gs h) (cur h))).
  { exists []. simpl. rewrite app_nil_r. reflexivity. }
  split; [split |]; auto.
  - rewrite olist_mk, length_set_nth. exact Hl.
  - intros l' c' ws' Hw. rewrite olist_mk in Hw. rewrite nth_error_set_nth in Hw by exact Hl'.
    destruct (Nat.eqb l' l) eqn:E'.
    + injection Hw as <- <-. eapply Forall_notframe_grow; [exact Hg |].
      apply Nat.ltb_lt in Ei. specialize (Ho l c ws El).
      clear -Ho Hv Ei. revert i Ei. induction Ho as [| w ws Hw' Hws IH]; intros [| i] Ei; simpl in *;
        try lia; constructor; auto. apply IH. lia.
    + eapply Forall_notframe_grow; [exact Hg |]. exact (Ho l' c' ws' Hw).
Qed.

Lemma read_field_esc h vo i v : G h -> read_field h vo i = Ok v -> notframe h v.
Proof.
  intros [_ Ho] E. unfold read_field in E. destruct vo; try discriminate.
  destruct (oget h l) as [[c ws] |] eqn:El; try discriminate. rewrite oget_spec in El.
  destruct (nth_error ws i) eqn:Ew; try discriminate. inversion E. subst.
  specialize (Ho l c ws El). rewrite Forall_forall in Ho. apply Ho. eapply nth_error_In. exact Ew.
Qed.

(** Replacing an object's values by others that are no frame objects (stored as the heap keeps
    them, and as an [obj]). *)
Lemma store_obj_esc h l o ws w :
  G h -> nth_error (olist h) l = Some (o, ws) -> Forall (notframe h) (vlist w) ->
  hok h (mkheap (vset (ostore h) l (o, w)) (out h) (sites h) (gs h) (cur h)).
Proof.
  intros [Hl Ho] El Hws.
  assert (Hl' : l < length (olist h)) by (apply nth_error_Some; congruence).
  assert (Hg : hgrow h (mkheap (vset (ostore h) l (o, w)) (out h) (sites h) (gs h) (cur h))).
  { exists []. simpl. rewrite app_nil_r. reflexivity. }
  split; [split |]; auto.
  - rewrite olist_store, length_set_nth. exact Hl.
  - intros l' c' ws'' Hw. rewrite olist_store in Hw. rewrite nth_error_set_nth in Hw by exact Hl'.
    destruct (Nat.eqb l' l) eqn:E'.
    + injection Hw as <- <-. eapply Forall_notframe_grow; [exact Hg | exact Hws].
    + eapply Forall_notframe_grow; [exact Hg |]. exact (Ho l' c' ws'' Hw).
Qed.

Lemma set_obj_esc h l o ws ws' :
  G h -> nth_error (olist h) l = Some (o, ws) -> Forall (notframe h) ws' ->
  hok h (mkheap (oset h l (o, ws')) (out h) (sites h) (gs h) (cur h)).
Proof. intros HG El Hws. unfold oset, osobj; simpl. apply (store_obj_esc h l o ws); auto. rewrite vlist_of_list. exact Hws. Qed.

Lemma elem_esc h l o vs v : G h -> nth_error (olist h) l = Some (o, vs) -> In v vs -> notframe h v.
Proof. intros [_ Ho] E Hin. specialize (Ho l o vs E). rewrite Forall_forall in Ho. auto. Qed.

Lemma list_get_esc h vo n v : G h -> list_get h vo n = Ok v -> notframe h v.
Proof.
  intros HG E. unfold list_get in E. destruct vo; try discriminate.
  destruct (vget (ostore h) l) as [[[c | t | | | ? | | ? ?] vs] |] eqn:El; try discriminate. apply oget_store in El.
  destruct (norm_index n (vlen vs)) as [i |]; try discriminate.
  rewrite vget_spec in E. destruct (nth_error (vlist vs) i) eqn:Ev; try discriminate. inversion E. subst.
  eapply elem_esc; eauto using nth_error_In.
Qed.

Lemma list_next_esc h vo n v : G h -> list_next h vo n = Some v -> notframe h v.
Proof.
  intros HG E. unfold list_next in E. destruct vo; try discriminate.
  destruct (vget (ostore h) l) as [[[c | t | | | ? | | ? ?] vs] |] eqn:El; try discriminate. apply oget_store in El.
  destruct (Z.leb 0 n); try discriminate. rewrite vget_spec in E. eapply elem_esc; eauto using nth_error_In.
Qed.

Lemma list_set_esc h vo n v h' : G h -> notframe h v -> list_set h vo n v = Ok h' -> hok h h'.
Proof.
  intros HG Hv E. unfold list_set in E. destruct vo; try discriminate.
  destruct (vget (ostore h) l) as [[[c | t | | | ? | | ? ?] ws] |] eqn:El; try discriminate. apply oget_store in El.
  destruct (norm_index n (vlen ws)); try discriminate. inversion E. subst.
  apply (store_obj_esc h l (OList t) (vlist ws)); auto.
  rewrite vlist_set. apply Forall_set_nth; auto. exact (proj2 HG l _ _ El).
Qed.

Lemma list_append_esc h vo v h' : G h -> notframe h v -> list_append h vo v = Ok h' -> hok h h'.
Proof.
  intros HG Hv E. unfold list_append in E. destruct vo; try discriminate.
  destruct (vget (ostore h) l) as [[[c | t | | | ? | | ? ?] ws] |] eqn:El; try discriminate. apply oget_store in El. inversion E. subst.
  apply (store_obj_esc h l (OList t) (vlist ws)); auto.
  rewrite vlist_push. apply Forall_app. split; [exact (proj2 HG l _ _ El) | constructor; auto].
Qed.

Lemma kget_In k : forall kvs v, kget k kvs = Some v -> In v kvs.
Proof.
  fix IH 1. intros [| k' [| v' r]] v E; simpl in *; try discriminate.
  destruct (key_eqb k k').
  - injection E as <-. right; left; reflexivity.
  - right; right. exact (IH r v E).
Qed.

Lemma kput_notframe h k v : notframe h k -> notframe h v ->
  forall kvs, Forall (notframe h) kvs -> Forall (notframe h) (kput k v kvs).
Proof.
  intros Hk Hv. fix IH 1. intros [| k' [| v' r]] H; simpl.
  - repeat constructor; auto.
  - repeat constructor; auto.
  - inversion H as [| ? ? Hk' H1]; subst. inversion H1 as [| ? ? Hv' Hr]; subst.
    destruct (key_eqb k k').
    + constructor; [exact Hk' | constructor; [exact Hv | exact Hr]].
    + constructor; [exact Hk' | constructor; [exact Hv' | exact (IH r Hr)]].
Qed.

Lemma kkeys_notframe h : forall kvs, Forall (notframe h) kvs -> Forall (notframe h) (kkeys kvs).
Proof.
  fix IH 1. intros [| k [| v r]] H; simpl; [constructor | constructor |].
  inversion H as [| ? ? Hk Hr]; subst. inversion Hr; subst. constructor; [exact Hk | apply IH; assumption].
Qed.

Lemma kbuild_notframe h : forall vs acc,
  Forall (notframe h) acc -> Forall (notframe h) vs -> Forall (notframe h) (kbuild acc vs).
Proof.
  fix IH 1. intros [| k [| v r]] acc Ha Hv; simpl; auto.
  inversion Hv as [| ? ? Hk H1]; subst. inversion H1 as [| ? ? Hv' Hr]; subst.
  apply IH; [apply kput_notframe; auto | exact Hr].
Qed.

(** ** Frames *)

(** A local not kept holds no frame object. *)
Definition sto_ok (K : list nat) (h : heap) (st : store) : Prop :=
  forall x v, mem x K = false -> st x = Some v -> notframe h v.

Lemma sto_ok_grow K h h' st : hgrow h h' -> sto_ok K h st -> sto_ok K h' st.
Proof. intros Hg H x v Hx Hv. eapply notframe_grow; eauto. Qed.

Lemma sto_ok_update K h st x v :
  sto_ok K h st -> (mem x K = false -> notframe h v) -> sto_ok K h (update st x v).
Proof.
  intros H Hv y w Hy E. rewrite sget_update in E. destruct (Nat.eqb y x) eqn:Exy.
  - apply Nat.eqb_eq in Exy. subst. inversion E. subst. auto.
  - eauto.
Qed.

(** ** Soundness *)

Hypothesis Hok : esc_ok = true.

Definition ok_e (K : list nat) (e : expr) (h : heap) (o : outcome (value * heap)) : Prop :=
  match o with
  | Ok (v, h') => hok h h' /\ (sens K e = false -> notframe h' v)
  | Exn _ h' => hok h h'
  | Halt _ _ | Timeout | Stuck => True
  end.

Definition ok_a (K : list nat) (es : list expr) (h : heap) (o : outcome (list value * heap)) : Prop :=
  match o with
  | Ok (vs, h') => hok h h' /\ Forall2 (fun a v => sens K a = false -> notframe h' v) es vs
  | Exn _ h' => hok h h'
  | Halt _ _ | Timeout | Stuck => True
  end.

Definition ok_s (mk : bool) (K : list nat) (h : heap) (o : outcome result) : Prop :=
  match o with
  | Ok r =>
    hok h (snd (res_state r)) /\ sto_ok K (snd (res_state r)) (fst (res_state r)) /\
    match r with RReturn v _ h' => mk = false -> notframe h' v | _ => True end
  | Exn _ h' => hok h h'
  | Halt _ _ | Timeout | Stuck => True
  end.

Definition ok_c (mk : bool) (h : heap) (o : outcome (value * heap)) : Prop :=
  match o with
  | Ok (v, h') => hok h h' /\ (mk = false -> notframe h' v)
  | Exn _ h' => hok h h'
  | Halt _ _ | Timeout | Stuck => True
  end.

(** [opq] keeps no reference to an object it was only lent, nor gives one back: a frame object
    reaches it only as a lent argument. *)
Hypothesis Hopq : forall t rs bs vs h, G h ->
  (forall i v, nth_error vs i = Some v -> nth i bs false = false -> notframe h v) ->
  ok_c false h (opq t rs bs vs h).

Lemma ok_s_lift mk K h h1 o : hok h h1 -> ok_s mk K h1 o -> ok_s mk K h o.
Proof.
  intros H1 H. destruct o as [r | x h' | ?hm ?hh | |]; simpl in *; auto; [| eauto using hok_trans].
  destruct H as (H2 & H3 & H4). split; [eauto using hok_trans | auto].
Qed.

Lemma pass_ok_nth K f j args vs h i v :
  pass_ok K f j args = true -> Forall2 (fun a v => sens K a = false -> notframe h v) args vs ->
  nth_error vs i = Some v -> borrowed f (j + i) = false -> notframe h v.
Proof.
  intros Hp Hf. revert j i Hp. induction Hf as [| a w args vs Ha Hf IH]; intros j [| i] Hp Hi Hb;
    simpl in *; try discriminate; apply andb_true_iff in Hp as [Hp1 Hp2].
  - inversion Hi. subst. rewrite Nat.add_0_r in Hb. rewrite Hb, orb_false_r in Hp1.
    apply Ha. destruct (sens K a); simpl in *; congruence.
  - eapply IH; eauto. replace (S j + i) with (j + S i) by lia. exact Hb.
Qed.

Lemma pass_bs_nth K bs j args vs h i v :
  pass_bs K bs j args = true -> Forall2 (fun a v => sens K a = false -> notframe h v) args vs ->
  nth_error vs i = Some v -> nth (j + i) bs false = false -> notframe h v.
Proof.
  intros Hp Hf. revert j i Hp. induction Hf as [| a w args vs Ha Hf IH]; intros j [| i] Hp Hi Hb;
    simpl in *; try discriminate; apply andb_true_iff in Hp as [Hp1 Hp2].
  - inversion Hi. subst. rewrite Nat.add_0_r in Hb. rewrite Hb, orb_false_r in Hp1.
    apply Ha. destruct (sens K a); simpl in *; congruence.
  - eapply IH; eauto. replace (S j + i) with (j + S i) by lia. exact Hb.
Qed.

Lemma notsens_all K args vs h :
  forallb (fun a => negb (sens K a)) args = true ->
  Forall2 (fun a v => sens K a = false -> notframe h v) args vs -> Forall (notframe h) vs.
Proof.
  intros Hn Hf. induction Hf as [| a w args vs Ha Hf IH]; simpl in *; constructor;
    apply andb_true_iff in Hn as [H1 H2]; auto. apply Ha. destruct (sens K a); simpl in *; congruence.
Qed.

Lemma Forall2_notframe_grow K es vs h h' :
  hgrow h h' -> Forall2 (fun a v => sens K a = false -> notframe h v) es vs ->
  Forall2 (fun a v => sens K a = false -> notframe h' v) es vs.
Proof. intros Hg H. eapply Forall2_impl; [| exact H]. intros a v Hv Hs. eauto using notframe_grow. Qed.

Lemma kept_borrowed f fn i :
  func_esc_ok f fn = true -> i < length (fparams fn) -> borrowed f i = true -> mem i (kept f fn) = true.
Proof.
  unfold func_esc_ok. intros H Hi Hb. apply andb_true_iff in H as [H _].
  rewrite forallb_forall in H. specialize (H i). rewrite Hb in H. apply H. apply in_seq. lia.
Qed.

Definition expr_esc fuel := forall K st h e,
  G h -> sto_ok K h st -> eok K e = true -> ok_e K e h (eval_expr p opq fuel st h e).

Definition args_esc fuel := forall K st h es,
  G h -> sto_ok K h st -> forallb (eok K) es = true -> ok_a K es h (eval_args p opq fuel st h es).

Definition stmt_esc fuel := forall mk K st h s,
  G h -> sto_ok K h st -> sok mk K s = true -> ok_s mk K h (exec_stmt p opq fuel st h s).

Definition stmts_esc fuel := forall mk K st h ss,
  G h -> sto_ok K h st -> forallb (sok mk K) ss = true -> ok_s mk K h (exec_stmts p opq fuel st h ss).

Definition call_esc fuel := forall f vs h,
  G h -> (forall i v, nth_error vs i = Some v -> borrowed f i = false -> notframe h v) ->
  ok_c (maker f) h (call p opq fuel f vs h).

Lemma ok_s_bind mk K h (o : outcome result) (k : result -> outcome result) :
  ok_s mk K h o -> (forall r, o = Ok r -> ok_s mk K h (Ok r) -> ok_s mk K h (k r)) -> ok_s mk K h (bind o k).
Proof. intros H Hk. destruct o; simpl in *; auto. Qed.

(** An ending in the statement's frame [st] with heap [h'] ([Hk : hok h h']). *)
Ltac fin_st Hk :=
  simpl; split; [exact Hk | split; [eapply sto_ok_grow; [apply Hk | eassumption] | exact I]].

Theorem escape_all : forall fuel,
  expr_esc fuel /\ args_esc fuel /\ stmt_esc fuel /\ stmts_esc fuel /\ call_esc fuel.
Proof.
  unfold expr_esc, args_esc, stmt_esc, stmts_esc, call_esc.
  induction fuel as [| fuel IH].
  { repeat split; repeat intro; exact I. }
  destruct IH as (IHe & IHa & IHs & IHss & IHc).
  (** a subexpression evaluated from [h]: what it leaves *)
  Ltac sub IH K st h a E Hk :=
    let H := fresh "Hsub" in
    pose proof (IH K st h a) as H;
    match goal with HG : G h, Hst : sto_ok K h st |- _ => specialize (H HG Hst Hk) end;
    rewrite E in H; simpl in H.
  repeat split.
  - (* expressions *)
    intros K st h e HG Hst He. destruct e; simpl in He |- *.
    + split; [apply hok_refl; exact HG | auto].
    + split; [apply hok_refl; exact HG | auto].
    + split; [apply hok_refl; exact HG | auto].
    + destruct (st x) as [v |] eqn:E; simpl; [| apply hok_refl; exact HG].
      split; [apply hok_refl; exact HG |]. intro Hm. exact (Hst x v Hm E).
    + apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |] eqn:E2; simpl; auto;
        pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2; rewrite E2 in H2; simpl in H2;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 _].
      destruct va, vb; simpl; auto.
      assert (Hk : hok h h2) by eauto using hok_trans.
      destruct op; simpl;
        repeat match goal with |- context [if ?c then _ else _] => destruct c end; simpl; try exact Hk;
        (split; [exact Hk | intros; exact I]).
    + destruct (eval_expr p opq fuel st h e) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 _]. destruct va; simpl; auto.
    + destruct (eval_expr p opq fuel st h e) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 _]. destruct va; simpl; auto.
    + apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |] eqn:E2; simpl; auto;
        pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2; rewrite E2 in H2; simpl in H2;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 _]. destruct va, vb; simpl; auto. split; [eauto using hok_trans | auto].
    + (* and *)
      apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct va as [| [] | | | | | | |]; simpl; auto.
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 Hv]. split; [eauto using hok_trans | exact Hv].
    + (* or *)
      apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct va as [| [] | | | | | | |]; simpl; auto.
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 Hv]. split; [eauto using hok_trans | exact Hv].
    + (* if expression *)
      apply andb_true_iff in He as [Hc Hb]. apply andb_true_iff in Hc as [Hc Ha].
      destruct (eval_expr p opq fuel st h e1) as [[vc h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Hc; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct vc as [| [] | | | | | | |]; simpl; auto.
      * pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Ha) as H2.
        destruct (eval_expr p opq fuel st h1 e2) as [[v h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
          [| eauto using hok_trans].
        destruct H2 as [Hk2 Hv]. split; [eauto using hok_trans |].
        intro Hs. apply orb_false_iff in Hs as [Hs _]. auto.
      * pose proof (IHe K st h1 e3 (proj1 Hk1) Hst1 Hb) as H2.
        destruct (eval_expr p opq fuel st h1 e3) as [[v h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
          [| eauto using hok_trans].
        destruct H2 as [Hk2 Hv]. split; [eauto using hok_trans |].
        intro Hs. apply orb_false_iff in Hs as [_ Hs]. auto.
    + (* calls *)
      destruct f as [f | c s | tbl r].
      * apply andb_true_iff in He as [Hp Hes].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        assert (Hb : forall i v, nth_error vs i = Some v -> borrowed f i = false -> notframe h1 v).
        { intros i v Hi Hb. eapply (pass_ok_nth K f 0 args vs h1 i v Hp Hvs Hi). exact Hb. }
        pose proof (IHc f vs h1 (proj1 Hk1) Hb) as Hc.
        destruct (call p opq fuel f vs h1) as [[v h2] | x h2 | ?hm ?hh | |]; simpl in Hc |- *; auto;
          [| eauto using hok_trans].
        destruct Hc as [Hk2 Hv]. split; [eauto using hok_trans | exact Hv].
      * apply andb_true_iff in He as [Hn Hes].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct (nth_error (classes p) c); simpl; auto.
        destruct (Nat.eqb _ _); simpl; auto.
        destruct (alloc_esc h1 (OClass c) vs (Some s) (proj1 Hk1) (notsens_all K args vs h1 Hn Hvs)) as [Hk2 Hv].
        split; [eauto using hok_trans | exact Hv].
      * (* a virtual call: as a call of the function the table gives *)
        apply andb_true_iff in He as [Hps Hes].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct vs as [| [] ?]; simpl; auto.
        destruct (oget h1 l) as [[[] ?] |]; simpl; auto.
        destruct (vlookup tbl c) as [f |] eqn:Ev; simpl; auto.
        assert (Hp : pass_ok K f 0 args = true).
        { unfold vlookup in Ev. destruct (find _ tbl) as [[c' f'] |] eqn:Ef; try discriminate.
          injection Ev as <-. apply find_some in Ef as [Ein _].
          rewrite forallb_forall in Hps. exact (Hps _ Ein). }
        assert (Hb : forall i v, nth_error (VRef l :: vs) i = Some v -> borrowed f i = false -> notframe h1 v).
        { intros i v Hi Hb. eapply (pass_ok_nth K f 0 args _ h1 i v Hp Hvs Hi). exact Hb. }
        pose proof (IHc f _ h1 (proj1 Hk1) Hb) as Hc.
        destruct (call p opq fuel f _ h1) as [[v h2] | x h2 | ?hm ?hh | |]; simpl in Hc |- *; auto;
          [| eauto using hok_trans].
        destruct Hc as [Hk2 Hv]. split; [eauto using hok_trans |].
        intro Hs. apply Hv. destruct (maker f) eqn:Emk; [| reflexivity].
        unfold vlookup in Ev. destruct (find _ tbl) as [[c' f'] |] eqn:Ef; try discriminate.
        injection Ev as <-. apply find_some in Ef as [Ein _].
        assert (Hx : existsb (fun pr : nat * nat => maker (snd pr)) tbl = true)
          by (apply existsb_exists; exists (c', f'); auto).
        congruence.
    + (* field *)
      destruct (eval_expr p opq fuel st h e) as [[vo h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      destruct (read_field h1 vo i) as [v | | | |] eqn:Er; simpl; auto.
      split; [exact Hk1 | intros _; eapply read_field_esc; [apply Hk1 | exact Er]].
      exfalso. unfold read_field in Er. destruct vo; try discriminate.
      destruct (oget h1 l) as [[]|]; try discriminate. destruct (nth_error _ _); discriminate.
    + destruct (eval_expr p opq fuel st h e) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 _]. destruct va; simpl; auto.
    + destruct (eval_expr p opq fuel st h e) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 Hv]. destruct va; simpl; auto.
    + split; [apply hok_refl; exact HG | auto].
    + apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 _]. destruct va, vb; simpl; auto. split; [eauto using hok_trans | auto].
    + apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 _]. destruct va, vb; simpl; auto. split; [eauto using hok_trans | auto].
    + destruct (eval_expr p opq fuel st h e) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      destruct (len_of h1 va) as [z | x2 h2 | ?hm ?hh | |] eqn:El; simpl; auto;
        try (split; [exact Hk1 | intros; exact I]).
      exfalso. unfold len_of in El. destruct va; try discriminate.
      destruct (vget (ostore h1) l) as [[[] ?] |]; discriminate.
    + pose proof (IHa K st h parts HG Hst He) as Ha.
      destruct (eval_args p opq fuel st h parts) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
      destruct Ha as [Hk1 _]. destruct (texts vs); simpl; auto.
    + (* a list literal *)
      apply andb_true_iff in He as [Hn Hes].
      pose proof (IHa K st h es HG Hst Hes) as Ha.
      destruct (eval_args p opq fuel st h es) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
      destruct Ha as [Hk1 Hvs].
      destruct (alloc_esc h1 (OList t) vs None (proj1 Hk1) (notsens_all K es vs h1 Hn Hvs)) as [Hk2 Hv].
      split; [eauto using hok_trans | intros _; apply Hv; reflexivity].
    + (* an element *)
      apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 _]. destruct vb; simpl; auto.
      destruct (list_get h2 va n) as [v | x3 h3 | ?hm ?hh | |] eqn:Eg; simpl; auto.
      * split; [eauto using hok_trans | intros _; eapply list_get_esc; [apply Hk2 | exact Eg]].
      * unfold list_get in Eg. destruct va; try discriminate.
        destruct (vget (ostore h2) l) as [[[c | t | | | ? | | ? ?] vs] |]; try discriminate.
        destruct (norm_index _ _); [destruct (vget _ _); discriminate |].
        injection Eg as _ <-. eauto using hok_trans.
    + (* append *)
      apply andb_true_iff in He as [He Hn]. apply andb_true_iff in He as [Ha Hb].
      destruct (eval_expr p opq fuel st h e1) as [[va h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e1 E1 Ha; [| exact Hsub].
      destruct Hsub as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 e2 (proj1 Hk1) Hst1 Hb) as H2.
      destruct (eval_expr p opq fuel st h1 e2) as [[vb h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 Hv].
      assert (Hv' : notframe h2 vb) by (apply Hv; destruct (sens K e2); simpl in Hn; congruence).
      destruct (list_append h2 va vb) as [h3 | x3 h3 | ?hm ?hh | |] eqn:Ea; simpl; auto.
      * pose proof (list_append_esc h2 va vb h3 (proj1 Hk2) Hv' Ea) as Hk3.
        split; [eauto using hok_trans | intros; exact I].
      * exfalso. unfold list_append in Ea. destruct va; try discriminate.
        destruct (vget (ostore h2) l) as [[[c | t | | | ? | | ? ?] vs] |]; discriminate.
    + discriminate.
    + (* a construct outside the checked part: what [opq] promises *)
      destruct op; try discriminate.
      { (* a float literal *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _]. split; [exact Hk1 | intros; simpl; auto]. }
      { (* a tuple: of values that are no frame objects *)
        apply andb_true_iff in He as [Hn Hes].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs]. split; [exact Hk1 | intros _].
        apply notframe_tuple. exact (notsens_all K args vs h1 Hn Hvs). }
      { (* an item of a tuple: no frame object unless the tuple may hold one *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct vs as [| v0 rest]; simpl; auto.
        destruct v0 as [? | ? | | ? | ? | ? | xs | ? ? | ?]; simpl; auto.
        destruct rest; simpl; auto.
        destruct (nth_error xs i) as [v |] eqn:Ev; simpl; auto.
        split; [exact Hk1 | intros Hs].
        inversion Hvs as [| a v0 args' vs' Hv0 Hrest]; subst. inversion Hrest; subst.
        simpl in Hs. specialize (Hv0 Hs). apply notframe_tuple in Hv0.
        eapply Forall_forall; [exact Hv0 | eapply nth_error_In; exact Ev]. }
      { (* a kind test: a bool *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _]. destruct vs as [| v0 [| ? ?]]; simpl; auto; try (split; [exact Hk1 | intros; simpl; auto]). }
      { (* an Any read as a type: the value itself, or a TypeError *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct vs as [| v0 [| ? ?]]; simpl; auto.
        destruct (kind_eqb (vkind v0) k); simpl; auto.
        split; [exact Hk1 | intros Hs].
        inversion Hvs as [| a v1 args' vs' Hv0 Hrest]; subst. inversion Hrest; subst.
        simpl in Hs. exact (Hv0 Hs). }
      { (* a dict display: of values that are no frame objects *)
        apply andb_true_iff in He as [Hn Hes].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct (alloc_esc h1 (OMap kt vt) (kbuild [] vs) None (proj1 Hk1)
                    (kbuild_notframe h1 vs [] (Forall_nil _) (notsens_all K args vs h1 Hn Hvs))) as [Hk2 Hv].
        split; [eauto using hok_trans | intros _; apply Hv; reflexivity]. }
      { (* a dict's value: no frame object, as no value in the heap is *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _].
        destruct vs as [| [] [| k [| ? ?]]]; simpl; auto.
        destruct (oget h1 l) as [[o kvs] |] eqn:El; simpl; auto.
        destruct o; simpl; auto.
        rewrite oget_spec in El.
        destruct (kget k kvs) as [v |] eqn:Eg; simpl; [| exact Hk1].
        split; [exact Hk1 | intros _; eapply elem_esc; [apply Hk1 | exact El | eapply kget_In; exact Eg]]. }
      { (* a dict store: of a key and a value that are no frame objects *)
        apply andb_true_iff in He as [Hes Hn].
        pose proof (IHa K st h args HG Hst Hes) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 Hvs].
        destruct args as [| d [| k [| v [| ? ?]]]]; try discriminate.
        inversion Hvs as [| ? vd ? vs1 _ Hvs1]; subst. inversion Hvs1 as [| ? vk ? vs2 Hnk Hvs2]; subst.
        inversion Hvs2 as [| ? vv ? vs3 Hnv Hvs3]; subst. inversion Hvs3; subst.
        apply andb_true_iff in Hn as [Hnk' Hnv']. apply negb_true_iff in Hnk', Hnv'.
        destruct vd; simpl; auto.
        destruct (oget h1 l) as [[o kvs] |] eqn:El; simpl; auto.
        destruct o as [c | t | m | | b | | kt vt]; simpl; auto.
        rewrite oget_spec in El.
        pose proof (set_obj_esc h1 l (OMap kt vt) kvs (kput vk vv kvs) (proj1 Hk1) El
                      (kput_notframe h1 vk vv (Hnk Hnk') (Hnv Hnv') kvs (proj2 (proj1 Hk1) l _ _ El))) as Hk2.
        split; [eauto using hok_trans | intros; exact I]. }
      { (* a key test *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _].
        repeat (match goal with |- context [match ?x with _ => _ end] => destruct x end; simpl; auto);
          try (split; [exact Hk1 | intros; exact I]). }
      { (* a dict's length *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _].
        repeat (match goal with |- context [match ?x with _ => _ end] => destruct x end; simpl; auto);
          try (split; [exact Hk1 | intros; exact I]). }
      { (* a dict's keys: a new list of values of the heap *)
        pose proof (IHa K st h args HG Hst He) as Ha.
        destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
        destruct Ha as [Hk1 _].
        destruct vs as [| [] [| ? ?]]; simpl; auto.
        destruct (oget h1 l) as [[o kvs] |] eqn:El; simpl; auto.
        destruct o as [c | t | m | | b | | kt vt]; simpl; auto.
        rewrite oget_spec in El.
        destruct (alloc_esc h1 (OList kt) (kkeys kvs) None (proj1 Hk1)
                    (kkeys_notframe h1 kvs (proj2 (proj1 Hk1) l _ _ El))) as [Hk2 Hv].
        split; [eauto using hok_trans | intros _; apply Hv; reflexivity]. }
      apply andb_true_iff in He as [Hp Hes].
      pose proof (IHa K st h args HG Hst Hes) as Ha.
      destruct (eval_args p opq fuel st h args) as [[vs h1] | x h1 | ?hm ?hh | |]; simpl in Ha |- *; auto.
      destruct Ha as [Hk1 Hvs].
      assert (Hb : forall i v, nth_error vs i = Some v -> nth i bs false = false -> notframe h1 v).
      { intros i v Hi Hb. eapply (pass_bs_nth K bs 0 args vs h1 i v Hp Hvs Hi). exact Hb. }
      pose proof (Hopq t rs bs vs h1 (proj1 Hk1) Hb) as Hc.
      destruct (opq t rs bs vs h1) as [[v h2] | x h2 | ?hm ?hh | |]; simpl in Hc |- *; auto;
        [| eauto using hok_trans].
      destruct Hc as [Hk2 Hv]. split; [eauto using hok_trans | auto].
  - (* argument lists *)
    intros K st h es HG Hst Hes. destruct es as [| e es]; simpl in Hes |- *.
    + split; [apply hok_refl; exact HG | constructor].
    + apply andb_true_iff in Hes as [He Hes].
      destruct (eval_expr p opq fuel st h e) as [[v h1] | x h1 | ?hm ?hh | |] eqn:E1; simpl; auto;
        sub IHe K st h e E1 He; [| exact Hsub].
      destruct Hsub as [Hk1 Hv].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHa K st h1 es (proj1 Hk1) Hst1 Hes) as H2.
      destruct (eval_args p opq fuel st h1 es) as [[vs h2] | x h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct H2 as [Hk2 Hvs]. split; [eauto using hok_trans |].
      constructor; auto. intro Hs. eapply notframe_grow; [apply Hk2 | auto].
  - (* statements *)
    intros mk K st h s HG Hst Hs.
    destruct s as [x e | o c i e | e | c s1 s2 | c body | x a b step body | a b e | x tmp k body
                  | g e | args | [e |] | x | body hs orelse fin | | | ]; simpl in Hs |- *.
    + (* assignment *)
      apply andb_true_iff in Hs as [He Hx].
      pose proof (IHe K st h e HG Hst He) as H1.
      destruct (eval_expr p opq fuel st h e) as [[v h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 Hv]. split; [exact Hk1 | split; [| exact I]].
      apply sto_ok_update; [eapply sto_ok_grow; [apply Hk1 | exact Hst] |].
      intro Hm. apply Hv. rewrite Hm, orb_false_r in Hx. destruct (sens K e); simpl in Hx; congruence.
    + (* field store *)
      apply andb_true_iff in Hs as [Hs Hn]. apply andb_true_iff in Hs as [Ho He].
      pose proof (IHe K st h o HG Hst Ho) as H1.
      destruct (eval_expr p opq fuel st h o) as [[vo h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 e (proj1 Hk1) Hst1 He) as H2.
      destruct (eval_expr p opq fuel st h1 e) as [[v h2] | x2 h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| fin_st (hok_trans _ _ _ Hk1 H2)].
      destruct H2 as [Hk2 Hv].
      assert (Hv' : notframe h2 v) by (apply Hv; destruct (sens K e); simpl in Hn; congruence).
      destruct (write_field h2 vo i v) as [h3 | x3 h3 | ?hm ?hh | |] eqn:Ew; simpl; auto.
      * pose proof (write_field_esc h2 vo i v h3 (proj1 Hk2) Hv' Ew) as Hk3.
        assert (Hk : hok h h3) by eauto using hok_trans.
        fin_st Hk.
      * exfalso. unfold write_field in Ew. destruct vo; try discriminate.
        destruct (oget h2 l) as [[]|]; try discriminate. destruct (Nat.ltb _ _); discriminate.
    + pose proof (IHe K st h e HG Hst Hs) as H1.
      destruct (eval_expr p opq fuel st h e) as [[v h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _]. fin_st Hk1.
    + (* if *)
      apply andb_true_iff in Hs as [Hs H2s]. apply andb_true_iff in Hs as [Hc H1s].
      pose proof (IHe K st h c HG Hst Hc) as H1.
      destruct (eval_expr p opq fuel st h c) as [[vc h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct vc as [| [] | | | | | | |]; simpl; auto;
        (eapply ok_s_lift; [exact Hk1 | apply IHss; [apply Hk1 | exact Hst1 | assumption]]).
    + (* while *)
      apply andb_true_iff in Hs as [Hc Hb].
      pose proof (IHe K st h c HG Hst Hc) as H1.
      destruct (eval_expr p opq fuel st h c) as [[vc h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      destruct vc as [| [] | | | | | | |]; simpl; auto; try (fin_st Hk1; fail).
      pose proof (IHss mk K st h1 body (proj1 Hk1) Hst1 Hb) as H2.
      destruct (exec_stmts p opq fuel st h1 body) as [r | x2 h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| eauto using hok_trans].
      destruct r as [st2 h2 | st2 h2 | st2 h2 | v st2 h2 | x2 st2 h2]; simpl in H2 |- *;
        destruct H2 as (Hk2 & Hst2 & Hv).
      * eapply (ok_s_lift mk K h h2); [eauto using hok_trans |].
        apply IHs; [apply Hk2 | exact Hst2 | simpl; rewrite Hc, Hb; reflexivity].
      * split; [eauto using hok_trans | split; [exact Hst2 | exact I]].
      * eapply (ok_s_lift mk K h h2); [eauto using hok_trans |].
        apply IHs; [apply Hk2 | exact Hst2 | simpl; rewrite Hc, Hb; reflexivity].
      * split; [eauto using hok_trans | split; [exact Hst2 | exact Hv]].
      * split; [eauto using hok_trans | split; [exact Hst2 | exact I]].
    + (* for *)
      apply andb_true_iff in Hs as [Hs Hbody]. apply andb_true_iff in Hs as [Ha Hbb].
      pose proof (IHe K st h a HG Hst Ha) as H1.
      destruct (eval_expr p opq fuel st h a) as [[va h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 b (proj1 Hk1) Hst1 Hbb) as H2.
      destruct (eval_expr p opq fuel st h1 b) as [[vb h2] | x2 h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| fin_st (hok_trans _ _ _ Hk1 H2)].
      destruct H2 as [Hk2 _]. assert (Hk : hok h h2) by eauto using hok_trans.
      assert (Hst2 : sto_ok K h2 st) by (eapply sto_ok_grow; [apply Hk | exact Hst]).
      destruct va, vb; simpl; auto.
      destruct (Z.eqb step 0); simpl; [fin_st Hk |].
      destruct (if Z.ltb 0 step then Z.ltb n n0 else Z.ltb n0 n); simpl; [| fin_st Hk].
      pose proof (IHss mk K (update st x (VInt n)) h2 body (proj1 Hk)
                    (sto_ok_update K h2 st x (VInt n) Hst2 (fun _ => I)) Hbody) as H3.
      destruct (exec_stmts p opq fuel (update st x (VInt n)) h2 body) as [r | x3 h3 | ?hm ?hh | |];
        simpl in H3 |- *; auto; [| eauto using hok_trans].
      destruct r as [st3 h3 | st3 h3 | st3 h3 | v st3 h3 | x3 st3 h3]; simpl in H3 |- *;
        destruct H3 as (Hk3 & Hst3 & Hv).
      * eapply (ok_s_lift mk K h h3); [eauto using hok_trans |].
        apply IHs; [apply Hk3 | exact Hst3 | simpl; rewrite Hbody; reflexivity].
      * split; [eauto using hok_trans | split; [exact Hst3 | exact I]].
      * eapply (ok_s_lift mk K h h3); [eauto using hok_trans |].
        apply IHs; [apply Hk3 | exact Hst3 | simpl; rewrite Hbody; reflexivity].
      * split; [eauto using hok_trans | split; [exact Hst3 | exact Hv]].
      * split; [eauto using hok_trans | split; [exact Hst3 | exact I]].
    + (* an element store *)
      apply andb_true_iff in Hs as [Hs Hn]. apply andb_true_iff in Hs as [Hs Hb].
      apply andb_true_iff in Hs as [He Ha].
      pose proof (IHe K st h e HG Hst He) as H1.
      destruct (eval_expr p opq fuel st h e) as [[v h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 Hv].
      assert (Hst1 : sto_ok K h1 st) by (eapply sto_ok_grow; [apply Hk1 | exact Hst]).
      pose proof (IHe K st h1 a (proj1 Hk1) Hst1 Ha) as H2.
      destruct (eval_expr p opq fuel st h1 a) as [[va h2] | x2 h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        [| fin_st (hok_trans _ _ _ Hk1 H2)].
      destruct H2 as [Hk2 _]. assert (Hk : hok h h2) by eauto using hok_trans.
      assert (Hst2 : sto_ok K h2 st) by (eapply sto_ok_grow; [apply Hk | exact Hst]).
      pose proof (IHe K st h2 b (proj1 Hk) Hst2 Hb) as H3.
      destruct (eval_expr p opq fuel st h2 b) as [[vb h3] | x3 h3 | ?hm ?hh | |]; simpl in H3 |- *; auto;
        [| fin_st (hok_trans _ _ _ Hk H3)].
      destruct H3 as [Hk3 _]. assert (Hk' : hok h h3) by eauto using hok_trans.
      assert (Hv' : notframe h3 v).
      { eapply notframe_grow; [eapply hgrow_trans; [apply Hk2 | apply Hk3] |].
        apply Hv. destruct (sens K e); simpl in Hn; congruence. }
      destruct vb; simpl; auto.
      destruct (list_set h3 va n v) as [h4 | x4 h4 | ?hm ?hh | |] eqn:Ew; simpl; auto.
      * pose proof (list_set_esc h3 va n v h4 (proj1 Hk3) Hv' Ew) as Hk4.
        assert (Hk'' : hok h h4) by eauto using hok_trans. fin_st Hk''.
      * assert (h4 = h3) as ->.
        { unfold list_set in Ew. destruct va; try discriminate.
          destruct (vget (ostore h3) l) as [[[c | t | | | ? | | ? ?] ws] |]; try discriminate.
          destruct (norm_index _ _); [discriminate | injection Ew as _ <-; reflexivity]. }
        fin_st Hk'.
    + (* a list loop *)
      destruct (st tmp) as [vl |] eqn:Et; [destruct (st k) as [vk |] eqn:Ek |];
        try (split; [apply hok_refl; exact HG | split; [exact Hst | exact I]]).
      destruct vk as [n | | | | | | | |]; simpl; auto.
      destruct (list_next h vl n) as [ve |] eqn:En; [| split; [apply hok_refl; exact HG | split; [exact Hst | exact I]]].
      pose proof (IHss mk K (update (update st k (VInt (n + 1))) x ve) h body HG
                    (sto_ok_update K h _ x ve (sto_ok_update K h st k (VInt (n + 1)) Hst (fun _ => I))
                       (fun _ => list_next_esc h vl n ve HG En)) Hs) as H3.
      destruct (exec_stmts p opq fuel _ h body) as [r | x3 h3 | ?hm ?hh | |]; simpl in H3 |- *; auto.
      destruct r as [st3 h3 | st3 h3 | st3 h3 | v st3 h3 | x3 st3 h3]; simpl in H3 |- *;
        destruct H3 as (Hk3 & Hst3 & Hv).
      * eapply (ok_s_lift mk K h h3); [exact Hk3 |].
        apply IHs; [apply Hk3 | exact Hst3 | simpl; exact Hs].
      * split; [exact Hk3 | split; [exact Hst3 | exact I]].
      * eapply (ok_s_lift mk K h h3); [exact Hk3 |].
        apply IHs; [apply Hk3 | exact Hst3 | simpl; exact Hs].
      * split; [exact Hk3 | split; [exact Hst3 | exact Hv]].
      * split; [exact Hk3 | split; [exact Hst3 | exact I]].
    + discriminate.
    + (* print *)
      pose proof (IHa K st h args HG Hst Hs) as H1.
      destruct (eval_args p opq fuel st h args) as [[vs h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 _]. pose proof (emit_ok h1 vs (proj1 Hk1)) as Hk2.
      fin_st (hok_trans _ _ _ Hk1 Hk2).
    + (* return e *)
      apply andb_true_iff in Hs as [He Hn].
      pose proof (IHe K st h e HG Hst He) as H1.
      destruct (eval_expr p opq fuel st h e) as [[v h1] | x1 h1 | ?hm ?hh | |]; simpl in H1 |- *; auto; [| fin_st H1].
      destruct H1 as [Hk1 Hv]. split; [exact Hk1 | split; [eapply sto_ok_grow; [apply Hk1 | exact Hst] |]].
      intros ->. apply Hv. destruct (sens K e); simpl in Hn; congruence.
    + split; [apply hok_refl; exact HG | split; [exact Hst | intros _; exact I]].
    + split; [apply hok_refl; exact HG | split; [exact Hst | exact I]].
    + (* try *)
      apply andb_true_iff in Hs as [Hs Hf]. apply andb_true_iff in Hs as [Hs Ho].
      apply andb_true_iff in Hs as [Hb Hh].
      apply ok_s_bind.
      { pose proof (IHss mk K st h body HG Hst Hb) as H1.
        apply ok_s_bind; [exact H1 |]. intros r0 _ H0.
        destruct r0 as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in H0 |- *; auto.
        - destruct H0 as (Hk1 & Hst1 & _). eapply ok_s_lift; [exact Hk1 |].
          apply IHss; [apply Hk1 | exact Hst1 | exact Ho].
        - destruct (find_handler x hs) as [hb |] eqn:Efh; simpl; auto.
          destruct H0 as (Hk1 & Hst1 & _). eapply ok_s_lift; [exact Hk1 |].
          assert (Hc : hok h1 (set_cur h1 x)) by (apply set_cur_ok; apply Hk1).
          eapply ok_s_lift; [exact Hc |].
          apply IHss; [apply Hc | eapply sto_ok_grow; [apply Hc | exact Hst1] |].
          destruct (find_handler_in x hs hb Efh) as (cs & Hin).
          rewrite forallb_forall in Hh. exact (Hh (cs, hb) Hin). }
      intros r _ Hr.
      destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in Hr |- *;
        destruct Hr as (Hk1 & Hst1 & Hv);
        pose proof (IHss mk K st1 h1 fin (proj1 Hk1) Hst1 Hf) as H2;
        destruct (exec_stmts p opq fuel st1 h1 fin) as [rf | x2 h2 | ?hm ?hh | |]; simpl in H2 |- *; auto;
        try (eauto using hok_trans; fail);
        destruct rf as [st2 h2 | st2 h2 | st2 h2 | v2 st2 h2 | x2 st2 h2]; simpl in H2 |- *;
        destruct H2 as (Hk2 & Hst2 & Hv2);
        (split; [eauto using hok_trans | split; [exact Hst2 |
           first [exact I | exact Hv2 | (intro Hmk; eapply notframe_grow; [apply Hk2 | exact (Hv Hmk)])]]]).
    + split; [apply hok_refl; exact HG | split; [exact Hst | exact I]].
    + split; [apply hok_refl; exact HG | split; [exact Hst | exact I]].
    + split; [apply hok_refl; exact HG | split; [exact Hst | exact I]].
  - (* statement lists *)
    intros mk K st h ss HG Hst Hss. destruct ss as [| s ss]; simpl in Hss |- *.
    + split; [apply hok_refl; exact HG | split; [exact Hst | exact I]].
    + apply andb_true_iff in Hss as [Hs Hss].
      pose proof (IHs mk K st h s HG Hst Hs) as H1.
      destruct (exec_stmt p opq fuel st h s) as [r | x h1 | ?hm ?hh | |]; simpl in H1 |- *; auto.
      destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in H1 |- *; auto.
      destruct H1 as (Hk1 & Hst1 & _).
      eapply ok_s_lift; [exact Hk1 |]. apply IHss; auto. apply Hk1.
  - (* calls *)
    intros f vs h HG Hb. simpl. destruct (nth_error (funcs p) f) as [fn |] eqn:Ef; simpl; auto.
    destruct (Nat.eqb (length vs) (length (fparams fn))) eqn:El; simpl; auto.
    apply Nat.eqb_eq in El.
    pose proof (funcs_esc_ok_nth 0 (funcs p) f fn Hok Ef) as Hf. simpl in Hf.
    assert (Hst : sto_ok (kept f fn) h (bind_args 0 vs empty_store)).
    { intros x v Hx E. rewrite bind_args_at in E.
      destruct ((0 <=? x) && (x <? 0 + length vs)) eqn:Er; [| rewrite sget_empty in E; discriminate].
      apply andb_true_iff in Er as [_ Er]. apply Nat.ltb_lt in Er. rewrite Nat.sub_0_r in E.
      apply (Hb x v E). destruct (borrowed f x) eqn:Ebx; auto.
      rewrite (kept_borrowed f fn x Hf ltac:(lia) Ebx) in Hx. discriminate. }
    assert (Hbody : forallb (sok (maker f) (kept f fn)) (fbody fn) = true).
    { unfold func_esc_ok in Hf. apply andb_true_iff in Hf. tauto. }
    pose proof (IHss (maker f) (kept f fn) (bind_args 0 vs empty_store) h (fbody fn) HG Hst Hbody) as H.
    destruct (exec_stmts p opq fuel _ h (fbody fn)) as [r | x h' | ?hm ?hh | |]; simpl in H |- *; auto.
    destruct r as [st1 h1 | st1 h1 | st1 h1 | v st1 h1 | x st1 h1]; simpl in H |- *; auto;
      destruct H as (Hk & _ & Hv); auto.
Qed.

(** A call from a heap where no field refers to a frame object, its arguments for escaping
    parameters no frame objects: the heap it leaves is still so, and it returns no frame
    object. (A program starts so: [G_empty], its start called with no arguments.) *)
Theorem escape_sound fuel f vs h v h' :
  G h -> (forall i w, nth_error vs i = Some w -> borrowed f i = false -> notframe h w) ->
  call p opq fuel f vs h = Ok (v, h') -> G h' /\ (maker f = false -> notframe h' v).
Proof.
  intros HG Hb E. destruct (escape_all fuel) as (_ & _ & _ & _ & Hc).
  specialize (Hc f vs h HG Hb). rewrite E in Hc. destruct Hc as [[HG' _] Hv]. auto.
Qed.

(** So after the call nothing in the heap refers to an object made at a frame site, and the
    call did not return one: the only references to it were in the frames of the calls that held
    it, which are gone once the one that made it has returned. *)
Corollary frame_objects_unreferenced fuel f vs h v h' :
  G h -> (forall i w, nth_error vs i = Some w -> borrowed f i = false -> notframe h w) ->
  call p opq fuel f vs h = Ok (v, h') ->
  forall l s, nth_error (vlist (sites h')) l = Some (Some s) -> In s FS ->
  (maker f = false -> v <> VRef l) /\ forall l' c ws, nth_error (olist h') l' = Some (c, ws) -> ~ In (VRef l) ws.
Proof.
  intros HG Hb E l s Hl Hs. destruct (escape_sound fuel f vs h v h' HG Hb E) as [[_ Ho] Hv].
  assert (Hm : mem s FS = true).
  { unfold mem. apply existsb_exists. exists s. split; auto. apply Nat.eqb_refl. }
  split.
  - intros Hmk ->. destruct (Hv Hmk) as (s' & Hs' & Hm'). rewrite Hl in Hs'. injection Hs' as <-.
    simpl in Hm'. congruence.
  - intros l' c ws Hw Hin. specialize (Ho l' c ws Hw). rewrite Forall_forall in Ho.
    destruct (Ho _ Hin) as (s' & Hs' & Hm'). rewrite Hl in Hs'. injection Hs' as <-.
    simpl in Hm'. congruence.
Qed.

End Escape.
