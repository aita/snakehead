(* SPDX-License-Identifier: MIT *)
(** * Arrays with a list view

    The heap's objects (and their sites) as an array: a map from positions to elements, so that
    reading, writing and appending take logarithmic time when extracted, not linear as a list
    does. [vlist] gives the same array as a list, and the lemmas here say that each operation
    is the list operation on that view, so proofs reason about lists. *)

From Stdlib Require Import List PeanoNat Lia Bool.
Import ListNotations.

(** [set_nth l i a]: [l] with its [i]th element replaced by [a] (unchanged past its end). *)
Fixpoint set_nth {A : Type} (l : list A) (i : nat) (a : A) : list A :=
  match l, i with
  | [], _ => []
  | _ :: l', O => a :: l'
  | x :: l', S i' => x :: set_nth l' i' a
  end.

Lemma vset_nth_length {A : Type} (l : list A) i a : length (set_nth l i a) = length l.
Proof. revert i; induction l as [| x l IH]; intros [| i]; simpl; auto. Qed.

Lemma vnth_error_set_nth {A : Type} (l : list A) i a j :
  nth_error (set_nth l i a) j = if Nat.eqb i j then (if Nat.ltb i (length l) then Some a else None) else nth_error l j.
Proof.
  revert i j; induction l as [| x l IH]; intros [| i] [| j]; simpl; auto;
    try (destruct (Nat.eqb i j); reflexivity).
Qed.

(** ** A binary trie over positions

    Key [k >= 1] is the path its binary digits give (least significant first, the leading 1 the
    end): [Nat.div2] and [Nat.even] walk it, which extracted are OCaml's [int] operations. *)
Module Trie.
Section Trie.
Context {A : Type}.

Inductive t : Type := Leaf | Node (l : t) (o : option A) (r : t).

Definition empty : t := Leaf.

Fixpoint find (k : nat) (m : t) {struct m} : option A :=
  match m with
  | Leaf => None
  | Node l o r => if Nat.leb k 1 then o else find (Nat.div2 k) (if Nat.even k then l else r)
  end.

(** [fuel] bounds the path's length: [add] gives it [k] *)
Fixpoint add_f (fuel : nat) (k : nat) (a : A) (m : t) {struct fuel} : t :=
  match fuel with
  | O => m
  | S f =>
    let '(l, o, r) := match m with Leaf => (Leaf, None, Leaf) | Node l o r => (l, o, r) end in
    if Nat.leb k 1 then Node l (Some a) r
    else if Nat.even k then Node (add_f f (Nat.div2 k) a l) o r else Node l o (add_f f (Nat.div2 k) a r)
  end.

Definition add (k : nat) (a : A) (m : t) : t := add_f k k a m.

Lemma find_leaf k : find k Leaf = None.
Proof. reflexivity. Qed.

Lemma div2_lt k : 2 <= k -> 1 <= Nat.div2 k /\ Nat.div2 k < k.
Proof. intros H. pose proof (Nat.div2_odd k). destruct (Nat.odd k); simpl in *; lia. Qed.

Lemma div2_even_inj k k' : Nat.even k = Nat.even k' -> Nat.div2 k = Nat.div2 k' -> k = k'.
Proof.
  intros E D. rewrite (Nat.div2_odd k), (Nat.div2_odd k'). rewrite <- !Nat.negb_even, E, D. reflexivity.
Qed.

Lemma add_f_same fuel k a m : 1 <= k <= fuel -> find k (add_f fuel k a m) = Some a.
Proof.
  revert k m; induction fuel as [| f IH]; intros k m Hk; [lia |].
  cbn [add_f]. destruct (match m with Leaf => (Leaf, None, Leaf) | Node l o r => (l, o, r) end) as [[l o] r].
  destruct (Nat.leb k 1) eqn:K; [cbn [find]; rewrite K; reflexivity |].
  apply Nat.leb_gt in K. destruct (div2_lt k) as [D1 D2]; [lia |].
  destruct (Nat.even k) eqn:Ek; cbn [find];
    replace (Nat.leb k 1) with false by (symmetry; apply Nat.leb_gt; lia); rewrite Ek; apply IH; lia.
Qed.

Lemma add_f_other fuel k k' a m :
  1 <= k <= fuel -> 1 <= k' -> k <> k' -> find k' (add_f fuel k a m) = find k' m.
Proof.
  revert k k' m; induction fuel as [| f IH]; intros k k' m Hk Hk' Hne; [lia |].
  assert (Hm : exists l o r, find k' m = (if Nat.leb k' 1 then o else find (Nat.div2 k') (if Nat.even k' then l else r))
                             /\ add_f (S f) k a m = (if Nat.leb k 1 then Node l (Some a) r
                                                    else if Nat.even k then Node (add_f f (Nat.div2 k) a l) o r
                                                    else Node l o (add_f f (Nat.div2 k) a r))).
  { destruct m as [| l o r].
    - exists Leaf, None, Leaf. split; [| reflexivity]. cbn [find].
      destruct (Nat.leb k' 1); [reflexivity |]. destruct (Nat.even k'); reflexivity.
    - exists l, o, r. split; reflexivity. }
  destruct Hm as (l & o & r & Hf & Ha). rewrite Ha, Hf.
  destruct (Nat.leb k 1) eqn:K.
  - apply Nat.leb_le in K. cbn [find]. replace (Nat.leb k' 1) with false by (symmetry; apply Nat.leb_gt; lia). reflexivity.
  - apply Nat.leb_gt in K. destruct (div2_lt k) as [D1 D2]; [lia |].
    destruct (Nat.leb k' 1) eqn:K'; [destruct (Nat.even k); cbn [find]; rewrite K'; reflexivity |].
    apply Nat.leb_gt in K'. destruct (div2_lt k') as [D1' D2']; [lia |].
    destruct (Nat.even k) eqn:Ek, (Nat.even k') eqn:Ek'; cbn [find];
      replace (Nat.leb k' 1) with false by (symmetry; apply Nat.leb_gt; lia); rewrite Ek'; auto;
      apply IH; try lia; intro D; apply Hne; apply div2_even_inj; congruence.
Qed.

Lemma gss k a m : 1 <= k -> find k (add k a m) = Some a.
Proof. intros H. apply add_f_same. lia. Qed.

Lemma gso k k' a m : 1 <= k -> 1 <= k' -> k <> k' -> find k' (add k a m) = find k' m.
Proof. intros H H' Hne. apply add_f_other; lia. Qed.

End Trie.
Arguments t : clear implicits.
End Trie.

(** Position [i]'s key *)
Definition key (i : nat) : nat := S i.

Lemma key_inj i j : key i = key j -> i = j.
Proof. unfold key. lia. Qed.

Lemma key_pos i : 1 <= key i.
Proof. unfold key. lia. Qed.

Record vec (A : Type) : Type := mkvec {
  vlen : nat;
  vmap : Trie.t A;
  vok : forall i, i < vlen -> Trie.find (key i) vmap <> None;
}.

Arguments mkvec {A}.
Arguments vlen {A}.
Arguments vmap {A}.
Arguments vok {A}.

Section Vec.
Context {A : Type}.

Definition vget (v : vec A) (i : nat) : option A :=
  if Nat.ltb i (vlen v) then Trie.find (key i) (vmap v) else None.

Program Definition vempty : vec A := mkvec 0 Trie.empty _.
Next Obligation. lia. Qed.

Program Definition vpush (v : vec A) (a : A) : vec A :=
  mkvec (S (vlen v)) (Trie.add (key (vlen v)) a (vmap v)) _.
Next Obligation.
  destruct (Nat.eq_dec i (vlen v)) as [-> | Hne].
  - rewrite Trie.gss by apply key_pos. discriminate.
  - rewrite Trie.gso by (apply key_pos || (intro E; apply key_inj in E; lia)). apply (vok v). lia.
Qed.

Program Definition vset_in (v : vec A) (i : nat) (a : A) : vec A :=
  mkvec (vlen v) (Trie.add (key i) a (vmap v)) _.
Next Obligation.
  destruct (Nat.eq_dec i0 i) as [-> | Hne].
  - rewrite Trie.gss by apply key_pos. discriminate.
  - rewrite Trie.gso by (apply key_pos || (intro E; apply key_inj in E; lia)). apply (vok v). lia.
Qed.

(** The array without its last element (its entry stays in the map, past the length). *)
Program Definition vpop (v : vec A) : vec A := mkvec (Nat.pred (vlen v)) (vmap v) _.
Next Obligation. apply (vok v). lia. Qed.

Definition vset (v : vec A) (i : nat) (a : A) : vec A :=
  if Nat.ltb i (vlen v) then vset_in v i a else v.

Fixpoint take (m : Trie.t A) (n : nat) : list A :=
  match n with
  | O => []
  | S n' => take m n' ++ match Trie.find (key n') m with Some a => [a] | None => [] end
  end.

(** [take] with an accumulator: linear time, where [take]'s appends are quadratic. *)
Fixpoint take_acc (m : Trie.t A) (n : nat) (acc : list A) : list A :=
  match n with
  | O => acc
  | S n' => take_acc m n' (match Trie.find (key n') m with Some a => a :: acc | None => acc end)
  end.

Lemma take_acc_take m n acc : take_acc m n acc = take m n ++ acc.
Proof.
  revert acc; induction n as [| n IH]; intros acc; simpl; auto.
  rewrite IH, <- app_assoc. destruct (Trie.find (key n) m); reflexivity.
Qed.

Definition vlist (v : vec A) : list A := take_acc (vmap v) (vlen v) [].

Lemma take_full m n :
  (forall i, i < n -> Trie.find (key i) m <> None) ->
  length (take m n) = n /\ forall i, nth_error (take m n) i = if Nat.ltb i n then Trie.find (key i) m else None.
Proof.
  induction n as [| n IH]; intros Hok; simpl.
  - split; auto. intros [| i]; reflexivity.
  - destruct IH as [Hl Hn]. { intros i Hi. apply Hok. lia. }
    destruct (Trie.find (key n) m) as [a |] eqn:E.
    2:{ exfalso. apply (Hok n); auto. }
    rewrite length_app; simpl. split; [lia |].
    intros i. destruct (Nat.lt_ge_cases i n) as [Hi | Hi].
    + rewrite nth_error_app1 by lia. rewrite Hn.
      replace (Nat.ltb i n) with true by (symmetry; apply Nat.ltb_lt; lia).
      replace (Nat.ltb i (S n)) with true by (symmetry; apply Nat.ltb_lt; lia). reflexivity.
    + rewrite nth_error_app2 by lia. rewrite Hl.
      destruct (Nat.eq_dec i n) as [-> | Hne].
      * rewrite Nat.sub_diag. simpl. replace (Nat.ltb n (S n)) with true by (symmetry; apply Nat.ltb_lt; lia).
        auto.
      * destruct (i - n) as [| k] eqn:K; [lia |]. simpl. destruct k; simpl;
        replace (Nat.ltb i (S n)) with false by (symmetry; apply Nat.ltb_ge; lia); reflexivity.
Qed.

Lemma vlen_spec v : length (vlist v) = vlen v.
Proof. unfold vlist. rewrite take_acc_take, app_nil_r. apply (take_full (vmap v) (vlen v) (vok v)). Qed.

Lemma vget_spec v i : vget v i = nth_error (vlist v) i.
Proof. unfold vget, vlist. rewrite take_acc_take, app_nil_r, (proj2 (take_full (vmap v) (vlen v) (vok v))). reflexivity. Qed.

Lemma vlist_ext (v w : vec A) : (forall i, vget v i = vget w i) -> vlist v = vlist w.
Proof. intros H. apply nth_error_ext. intros i. rewrite <- !vget_spec. apply H. Qed.

Lemma vlist_empty : vlist vempty = [].
Proof. reflexivity. Qed.

Lemma vget_push v a i : vget (vpush v a) i = if Nat.eqb i (vlen v) then Some a else vget v i.
Proof.
  unfold vget, vpush; simpl. destruct (Nat.eqb i (vlen v)) eqn:E.
  - apply Nat.eqb_eq in E; subst. rewrite Trie.gss by apply key_pos.
    replace (Nat.ltb (vlen v) (S (vlen v))) with true by (symmetry; apply Nat.ltb_lt; lia). reflexivity.
  - apply Nat.eqb_neq in E. rewrite Trie.gso by (apply key_pos || (intro K; apply key_inj in K; lia)).
    destruct (Nat.ltb i (vlen v)) eqn:L1; destruct (Nat.ltb i (S (vlen v))) eqn:L2; auto;
      apply Nat.ltb_lt in L1 || apply Nat.ltb_ge in L1;
      apply Nat.ltb_lt in L2 || apply Nat.ltb_ge in L2; lia.
Qed.

Lemma vlist_push v a : vlist (vpush v a) = vlist v ++ [a].
Proof.
  apply nth_error_ext. intros i. rewrite <- vget_spec, vget_push.
  destruct (Nat.lt_ge_cases i (vlen v)) as [Hi | Hi].
  - rewrite nth_error_app1 by (rewrite vlen_spec; lia). rewrite vget_spec.
    replace (Nat.eqb i (vlen v)) with false by (symmetry; apply Nat.eqb_neq; lia). reflexivity.
  - rewrite nth_error_app2 by (rewrite vlen_spec; lia). rewrite vlen_spec.
    destruct (Nat.eq_dec i (vlen v)) as [-> | Hne].
    + rewrite Nat.eqb_refl, Nat.sub_diag. reflexivity.
    + replace (Nat.eqb i (vlen v)) with false by (symmetry; apply Nat.eqb_neq; lia).
      rewrite vget_spec. rewrite (proj2 (nth_error_None _ _)) by (rewrite vlen_spec; lia).
      destruct (i - vlen v) as [| k] eqn:K; [lia |]. destruct k; reflexivity.
Qed.

Lemma vlen_push v a : vlen (vpush v a) = S (vlen v).
Proof. reflexivity. Qed.

Lemma vget_set v i a j :
  vget (vset v i a) j = if Nat.eqb i j then (if Nat.ltb i (vlen v) then Some a else None) else vget v j.
Proof.
  unfold vset. destruct (Nat.ltb i (vlen v)) eqn:L.
  - unfold vget, vset_in; simpl. destruct (Nat.eqb i j) eqn:E.
    + apply Nat.eqb_eq in E; subst. rewrite L, Trie.gss by apply key_pos. reflexivity.
    + apply Nat.eqb_neq in E. rewrite Trie.gso by (apply key_pos || (intro K; apply key_inj in K; lia)). reflexivity.
  - destruct (Nat.eqb i j) eqn:E; auto. apply Nat.eqb_eq in E; subst. unfold vget. rewrite L. reflexivity.
Qed.

Lemma vlist_set v i a : vlist (vset v i a) = set_nth (vlist v) i a.
Proof.
  apply nth_error_ext. intros j. rewrite <- vget_spec, vget_set, vnth_error_set_nth, vlen_spec, vget_spec.
  reflexivity.
Qed.

Lemma vlen_set v i a : vlen (vset v i a) = vlen v.
Proof. unfold vset. destruct (Nat.ltb i (vlen v)); reflexivity. Qed.

(** An array of a list's elements (examples write heaps so). *)
Definition vec_of_list (l : list A) : vec A := fold_left vpush l vempty.

Lemma vlist_fold l : forall v, vlist (fold_left vpush l v) = vlist v ++ l.
Proof.
  induction l as [| a l IH]; intros v; simpl.
  - rewrite app_nil_r. reflexivity.
  - rewrite IH, vlist_push, <- app_assoc. reflexivity.
Qed.

Lemma vlist_of_list l : vlist (vec_of_list l) = l.
Proof. unfold vec_of_list. rewrite vlist_fold, vlist_empty. reflexivity. Qed.

Lemma vlen_of_list l : vlen (vec_of_list l) = length l.
Proof. rewrite <- vlen_spec, vlist_of_list. reflexivity. Qed.

End Vec.

(** Every array operation as its list view's (proofs reason about lists). *)
Ltac vl :=
  rewrite ?vlen_push, ?vlen_set in *;
  rewrite ?vlist_push, ?vlist_set, ?vget_spec in *;
  rewrite <- ?vlen_spec in *.
