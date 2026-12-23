(* SPDX-License-Identifier: MIT *)
(** * Values, heaps, and the interpreter's helpers

    What [Semantics] evaluates with: the values, a frame's store, the heap of objects, and the
    operations on them the interpreter's cases share. *)

From Stdlib Require Import ZArith List Bool PrimFloat PeanoNat.
From Snakehead.Formal Require Import Syntax.
From Snakehead.Formal Require Export Vec.
Import ListNotations.
#[local] Set Warnings "-register-all".

Inductive value : Type :=
| VInt (n : Z)
| VBool (b : bool)
| VNone
| VStr (s : list nat)  (** a [str]: its code points *)
| VRef (l : nat)  (** an object: its place in the heap *)
| VFloat (f : float)
| VTuple (vs : list value)  (** a tuple: immutable, so a value *)
| VFun (f : nat) (env : list value)  (** a function value: a function and the values it captured *)
| VBytes (s : list nat).  (** a [bytes]: its bytes, each 0 to 255 *)

(** A function's frame: each local's value, or [None] while it is unassigned. A map by [key]
    (logarithmic time), read as a function: [st x]. *)
Record store : Type := mkstore { smap : Trie.t value }.

Definition sget (st : store) (x : nat) : option value := Trie.find (key x) (smap st).
Coercion sget : store >-> Funclass.

Definition empty_store : store := mkstore Trie.empty.

Definition update (st : store) (x : nat) (v : value) : store :=
  mkstore (Trie.add (key x) v (smap st)).

Lemma sget_update st x v y : update st x v y = if Nat.eqb y x then Some v else st y.
Proof.
  unfold sget, update; simpl. destruct (Nat.eqb y x) eqn:E.
  - apply Nat.eqb_eq in E; subst. apply Trie.gss, key_pos.
  - apply Trie.gso; try apply key_pos. intros K. apply key_inj in K. apply Nat.eqb_neq in E. auto.
Qed.

Lemma sget_empty y : empty_store y = None.
Proof. unfold sget, empty_store; simpl. reflexivity. Qed.

(** A dict's table as the runtime's (detail::Table) and CPython's keep it: its entries in
    insertion order, each live or dead (the live ones are the dict's pairs, in order: a deleted
    key's entry stays, dead, until an insertion rebuilds the table); its index's size, and the
    size CPython's index has (it grows otherwise); whether the table may differ from CPython's
    (the sizes differed once: the entries then compacted at other times); a count of the
    changes to its keys. A dict's iterator walks the entries. *)
Record dmeta : Type := mkdmeta { dents : list bool; dsize : nat; dcsize : nat; dodd : bool; dver : nat }.

(** What an object is: an instance of a class, or a list of [t]s. *)
Inductive otag : Type :=
| OClass (c : nat)
| OList (t : ty)
| ODict (m : dmeta)  (** a [dict]: its keys and values, alternating, in insertion order *)
| OSet  (** a [set]: its elements, in insertion order *)
| OExc (b : exc)  (** an object of the built-in exception class [b]: its fields, [args] and its traceback ([None] as made) *)
| OBytes  (** a [bytearray]: its bytes, each an int 0 to 255 *)
| OMap (kt vt : ty).  (** a [dict[kt, vt]] of the checked slice: its keys and values, alternating, in insertion order *)

(** An object: what it is, and its fields' values or its elements. *)
Definition obj : Type := (otag * list value)%type.

(** An object as the heap keeps it: its elements in an array (logarithmic time to read, store
    or append one). Proofs see it as an [obj] ([ovals]). *)
Definition sobj : Type := (otag * vec value)%type.
Definition ovals (o : sobj) : obj := (fst o, vlist (snd o)).
Definition osobj (o : obj) : sobj := (fst o, vec_of_list (snd o)).

(** The objects, what [print] wrote (each call's values, the newest first), and the site each
    object was made at, if it has one (the escape analysis's key: [Escape.v]; a list has none). *)
Record heap : Type := mkheap {
  ostore : vec sobj;
  out : list (list value);
  sites : vec (option nat);
  gs : Trie.t value;  (** the module variables, by [key] (a map: logarithmic time) *)
  cur : option exc;  (** the exception the innermost handler entered took *)
}.

(** The objects, as proofs see them. *)
Definition oget (h : heap) (l : nat) : option obj := option_map ovals (vget (ostore h) l).
Definition olist (h : heap) : list obj := map ovals (vlist (ostore h)).
Definition olen (h : heap) : nat := vlen (ostore h).
Definition oset (h : heap) (l : nat) (o : obj) : vec sobj := vset (ostore h) l (osobj o).

Lemma ovals_osobj o : ovals (osobj o) = o.
Proof. destruct o as [t vs]. unfold ovals, osobj; simpl. rewrite vlist_of_list. reflexivity. Qed.

Lemma oget_spec h l : oget h l = nth_error (olist h) l.
Proof. unfold oget, olist. rewrite vget_spec, nth_error_map. reflexivity. Qed.

Lemma olen_spec h : length (olist h) = olen h.
Proof. unfold olist, olen. rewrite length_map, vlen_spec. reflexivity. Qed.

Lemma map_set_nth {A B : Type} (f : A -> B) (l : list A) i a : map f (set_nth l i a) = set_nth (map f l) i (f a).
Proof. revert i; induction l as [| x l IH]; intros [| i]; simpl; f_equal; auto. Qed.

(** The objects after one is stored, and after one is made *)
Lemma olist_oset h l o : map ovals (vlist (oset h l o)) = set_nth (olist h) l o.
Proof. unfold oset, olist. rewrite vlist_set, map_set_nth, ovals_osobj. reflexivity. Qed.

Lemma vlen_oset h l o : vlen (oset h l o) = olen h.
Proof. unfold oset, olen. apply vlen_set. Qed.

Definition empty_heap : heap := mkheap vempty [] vempty Trie.empty None.

Definition alloc (h : heap) (o : obj) (s : option nat) : heap :=
  mkheap (vpush (ostore h) (osobj o)) (out h) (vpush (sites h) s) (gs h) (cur h).

Lemma olist_mk h l o a b c d : olist (mkheap (oset h l o) a b c d) = set_nth (olist h) l o.
Proof. apply olist_oset. Qed.

Lemma olen_mk h l o a b c d : olen (mkheap (oset h l o) a b c d) = olen h.
Proof. apply vlen_oset. Qed.

(** An object read, and stored, as the heap keeps it *)
Lemma oget_store h l t vs : vget (ostore h) l = Some (t, vs) -> nth_error (olist h) l = Some (t, vlist vs).
Proof. intros E. rewrite <- oget_spec. unfold oget. rewrite E. reflexivity. Qed.

Lemma oget_store_none h l : vget (ostore h) l = None -> nth_error (olist h) l = None.
Proof. intros E. rewrite <- oget_spec. unfold oget. rewrite E. reflexivity. Qed.

Lemma olist_store h l t w a b c d :
  olist (mkheap (vset (ostore h) l (t, w)) a b c d) = set_nth (olist h) l (t, vlist w).
Proof. unfold olist; simpl. rewrite vlist_set, map_set_nth. reflexivity. Qed.

Lemma olen_store h l o a b c d : olen (mkheap (vset (ostore h) l o) a b c d) = olen h.
Proof. unfold olen; simpl. apply vlen_set. Qed.

Lemma olist_alloc h o s : olist (alloc h o s) = olist h ++ [o].
Proof. unfold olist, alloc; simpl. rewrite vlist_push, map_app. simpl. rewrite ovals_osobj. reflexivity. Qed.

Lemma olen_alloc h o s : olen (alloc h o s) = S (olen h).
Proof. reflexivity. Qed.

Definition emit (h : heap) (vs : list value) : heap := mkheap (ostore h) (vs :: out h) (sites h) (gs h) (cur h).

Definition set_cur (h : heap) (x : exc) : heap :=
  mkheap (ostore h) (out h) (sites h) (gs h) (Some x).

Definition set_global (h : heap) (g : nat) (v : value) : heap :=
  mkheap (ostore h) (out h) (sites h) (Trie.add (key g) v (gs h)) (cur h).

(** Module variable [g]'s value, or [None] while it is unassigned. *)
Definition gget (h : heap) (g : nat) : option value := Trie.find (key g) (gs h).

(** How an evaluation ends: a result, an exception (with the heap it left), a fatal error (its
    report, and the heap: SPEC.md 4.4, no handler or finally runs), fuel run out, or stuck. *)
Inductive outcome (A : Type) : Type :=
| Ok (a : A)
| Exn (x : exc) (h : heap)
| Halt (m : list nat) (h : heap)
| Timeout
| Stuck.

Arguments Ok {A}.
Arguments Exn {A}.
Arguments Halt {A}.
Arguments Timeout {A}.
Arguments Stuck {A}.



(** How a statement ends. *)
Inductive result : Type :=
| RNormal (st : store) (h : heap)
| RBreak (st : store) (h : heap)
| RContinue (st : store) (h : heap)
| RReturn (v : value) (st : store) (h : heap)
| RRaise (x : exc) (st : store) (h : heap).

(** The frame and heap a statement ended with, and the same ending with others: a [finally]
    runs from the first and, if it completes normally, ends as [with_state]. *)
Definition res_state (r : result) : store * heap :=
  match r with
  | RNormal st h | RBreak st h | RContinue st h | RReturn _ st h | RRaise _ st h => (st, h)
  end.

Definition with_state (r : result) (st : store) (h : heap) : result :=
  match r with
  | RNormal _ _ => RNormal st h
  | RBreak _ _ => RBreak st h
  | RContinue _ _ => RContinue st h
  | RReturn v _ _ => RReturn v st h
  | RRaise x _ _ => RRaise x st h
  end.

(** The handler that catches [x]: the first whose classes include one of [x]'s. *)
Definition handles (cs : list exc) (x : exc) : bool :=
  existsb (fun c => existsb (exc_beq c) (exc_mro x)) cs.

Fixpoint find_handler (x : exc) (hs : list (list exc * list stmt)) : option (list stmt) :=
  match hs with
  | [] => None
  | (cs, b) :: hs' => if handles cs x then Some b else find_handler x hs'
  end.

Definition bind {A B : Type} (o : outcome A) (k : A -> outcome B) : outcome B :=
  match o with
  | Ok a => k a
  | Exn x h => Exn x h
  | Halt m h => Halt m h
  | Timeout => Timeout
  | Stuck => Stuck
  end.

(** In a statement: an expression's exception ends the statement with [RRaise], in frame [st]. *)
Definition bind_s {A : Type} (st : store) (o : outcome A) (k : A -> outcome result)
  : outcome result :=
  match o with
  | Ok a => k a
  | Exn x h => Ok (RRaise x st h)
  | Halt m h => Halt m h
  | Timeout => Timeout
  | Stuck => Stuck
  end.

Notation "'let*' x := o 'in' k" := (bind o (fun x => k))
  (at level 10, x pattern, o at level 100, k at level 200).

Definition eval_arith (h : heap) (op : binop) (a b : Z) : outcome value :=
  match op with
  | Add => Ok (VInt (a + b))
  | Sub => Ok (VInt (a - b))
  | Mult => Ok (VInt (a * b))
  | FloorDiv => if Z.eqb b 0 then Exn ZeroDivisionError h else Ok (VInt (Z.div a b))
  | Mod => if Z.eqb b 0 then Exn ZeroDivisionError h else Ok (VInt (Z.modulo a b))
  | Pow =>
    if Z.ltb b 0 then (if Z.eqb a 0 then Exn ZeroDivisionError h else Exn ValueError h)
    else Ok (VInt (Z.pow a b))
  | LShift => if Z.ltb b 0 then Exn ValueError h else Ok (VInt (Z.shiftl a b))
  | RShift => if Z.ltb b 0 then Exn ValueError h else Ok (VInt (Z.shiftr a b))
  | BitAnd => Ok (VInt (Z.land a b))
  | BitOr => Ok (VInt (Z.lor a b))
  | BitXor => Ok (VInt (Z.lxor a b))
  end.

Definition eval_compare (op : cmpop) (a b : Z) : bool :=
  match op with
  | Eq => Z.eqb a b
  | NotEq => negb (Z.eqb a b)
  | Lt => Z.ltb a b
  | LtE => Z.leb a b
  | Gt => Z.ltb b a
  | GtE => Z.leb b a
  end.

(** ** Strings *)

(** [n]'s decimal digits before [acc], [n >= 0]; [fuel] bounds their count. *)
Fixpoint dec_digits (fuel : nat) (n : Z) (acc : list nat) : list nat :=
  match fuel with
  | O => acc
  | S f =>
    let d := (48 + Z.to_nat (Z.modulo n 10))%nat in
    if Z.eqb (Z.div n 10) 0 then d :: acc else dec_digits f (Z.div n 10) (d :: acc)
  end.

(** [str(n)]: a base-2 digit count bounds the decimal one. *)
Definition show_int (n : Z) : list nat :=
  let ds := dec_digits (S (Z.to_nat (Z.log2 (Z.abs n)))) (Z.abs n) [] in
  if Z.ltb n 0 then 45 :: ds else ds.

(** [str(v)] of the values an f-string and [print] take here (an object's default text holds
    its address: not modelled). *)
Definition text (v : value) : option (list nat) :=
  match v with
  | VInt n => Some (show_int n)
  | VBool true => Some [84; 114; 117; 101]  (** True *)
  | VBool false => Some [70; 97; 108; 115; 101]  (** False *)
  | VNone => Some [78; 111; 110; 101]  (** None *)
  | VStr s => Some s
  | _ => None
  end.

Fixpoint texts (vs : list value) : option (list (list nat)) :=
  match vs with
  | [] => Some []
  | v :: vs' =>
    match text v, texts vs' with
    | Some s, Some ss => Some (s :: ss)
    | _, _ => None
    end
  end.

Fixpoint str_eqb (a b : list nat) : bool :=
  match a, b with
  | [], [] => true
  | x :: a', y :: b' => Nat.eqb x y && str_eqb a' b'
  | _, _ => false
  end.

(** CPython's order of [str]s: by code point, a prefix first. *)
Fixpoint str_ltb (a b : list nat) : bool :=
  match a, b with
  | [], [] => false
  | [], _ :: _ => true
  | _ :: _, [] => false
  | x :: a', y :: b' => if Nat.ltb x y then true else if Nat.ltb y x then false else str_ltb a' b'
  end.

Definition eval_str_compare (op : cmpop) (a b : list nat) : bool :=
  match op with
  | Eq => str_eqb a b
  | NotEq => negb (str_eqb a b)
  | Lt => str_ltb a b
  | LtE => negb (str_ltb b a)
  | Gt => str_ltb b a
  | GtE => negb (str_ltb a b)
  end.

(** A new frame: the arguments bound to the parameters [0 .. n-1]. *)
Fixpoint bind_args (i : nat) (vs : list value) (st : store) : store :=
  match vs with
  | [] => st
  | v :: vs' => bind_args (S i) vs' (update st i v)
  end.

Definition read_field (h : heap) (o : value) (i : nat) : outcome value :=
  match o with
  | VRef l =>
    match oget h l with
    | Some (_, vs) =>
      match nth_error vs i with
      | Some v => Ok v
      | None => Stuck
      end
    | None => Stuck
    end
  | _ => Stuck
  end.

Definition write_field (h : heap) (o : value) (i : nat) (v : value) : outcome heap :=
  match o with
  | VRef l =>
    match oget h l with
    | Some (c, vs) =>
      if Nat.ltb i (length vs) then Ok (mkheap (oset h l (c, set_nth vs i v)) (out h) (sites h) (gs h) (cur h))
      else Stuck
    | None => Stuck
    end
  | _ => Stuck
  end.

(** ** Lists *)

(** The position [n] names in a list of [len] elements: a negative one counts from the end. *)
Definition norm_index (n : Z) (len : nat) : option nat :=
  let i := if Z.ltb n 0 then (n + Z.of_nat len)%Z else n in
  if Z.leb 0 i && Z.ltb i (Z.of_nat len) then Some (Z.to_nat i) else None.

Definition list_get (h : heap) (o : value) (n : Z) : outcome value :=
  match o with
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList _, vs) =>
      match norm_index n (vlen vs) with
      | Some i => match vget vs i with Some v => Ok v | None => Stuck end
      | None => Exn IndexError h
      end
    | _ => Stuck
    end
  | _ => Stuck
  end.

Definition list_set (h : heap) (o : value) (n : Z) (v : value) : outcome heap :=
  match o with
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList t, vs) =>
      match norm_index n (vlen vs) with
      | Some i => Ok (mkheap (vset (ostore h) l (OList t, vset vs i v)) (out h) (sites h) (gs h) (cur h))
      | None => Exn IndexError h
      end
    | _ => Stuck
    end
  | _ => Stuck
  end.

(** *** The checked slice's dicts ([OMap]): keys are ints or strs, equal as CPython's are *)

Definition key_eqb (a b : value) : bool :=
  match a, b with
  | VInt x, VInt y => Z.eqb x y
  | VStr x, VStr y => str_eqb x y
  | _, _ => false
  end.

(** The value at key [k] of [kvs] (keys and values alternating). *)
(** The keys of a dict's keys and values, alternating. *)
Fixpoint kkeys (kvs : list value) : list value :=
  match kvs with k :: _ :: r => k :: kkeys r | _ => [] end.

Fixpoint kget (k : value) (kvs : list value) : option value :=
  match kvs with
  | k' :: v :: r => if key_eqb k k' then Some v else kget k r
  | _ => None
  end.

(** [kvs] with [k] set to [v]: in its place (the key kept), or last. *)
Fixpoint kput (k v : value) (kvs : list value) : list value :=
  match kvs with
  | k' :: v' :: r => if key_eqb k k' then k' :: v :: r else k' :: v' :: kput k v r
  | _ => [k; v]
  end.

(** A dict display's keys and values, put in order: a later one of a key replaces its value. *)
Fixpoint kbuild (acc vs : list value) : list value :=
  match vs with
  | k :: v :: r => kbuild (kput k v acc) r
  | _ => acc
  end.

Definition list_append (h : heap) (o : value) (v : value) : outcome heap :=
  match o with
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList t, vs) => Ok (mkheap (vset (ostore h) l (OList t, vpush vs v)) (out h) (sites h) (gs h) (cur h))
    | _ => Stuck
    end
  | _ => Stuck
  end.

(** [len()] of a [str] or a list. *)
Definition len_of (h : heap) (v : value) : outcome Z :=
  match v with
  | VStr x => Ok (Z.of_nat (length x))
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList _, vs) => Ok (Z.of_nat (vlen vs))
    | _ => Stuck
    end
  | _ => Stuck
  end.

(** The next element of the list [o] at position [n], if [n] is one now. *)
Definition list_next (h : heap) (o : value) (n : Z) : option value :=
  match o with
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList _, vs) => if Z.leb 0 n then vget vs (Z.to_nat n) else None
    | _ => None
    end
  | _ => None
  end.

