(** * The runtime's operations the interpreter takes

    What only the interpreter runs, outside the slice the proofs cover yet: generic operations
    on values ([Prim]), each a function of the values and the heap, as CPython's built-ins and
    methods behave. The operations that need Unicode's tables or IEEE formatting come from the
    bridge ([runtime]). *)

From Stdlib Require Import String Ascii ZArith List Bool PrimFloat Uint63.
Open Scope list_scope.
From Snakehead.Formal Require Import Syntax Values Listsort.
Import ListNotations.
#[local] Set Warnings "-register-all -abstract-large-number".

(** ** Helpers *)

Definition msg (s : string) : list nat := map nat_of_ascii (list_ascii_of_string s).

(** An exception the runtime raises: a new object of the built-in class [b] with these
    arguments, raised. *)
Definition err_args {A : Type} (b : exc) (args : list value) (h : heap) : outcome A :=
  Exn (XObj [] b (olen h)) (alloc h (OExc b, [VTuple args]) None).

Definition errm {A : Type} (b : exc) (m : list nat) (h : heap) : outcome A := err_args b [VStr m] h.

Definition err {A : Type} (b : exc) (s : string) (h : heap) : outcome A := errm b (msg s) h.

Definition obj_at (h : heap) (v : value) : option obj :=
  match v with VRef l => oget h l | _ => None end.

Definition put (h : heap) (l : nat) (o : obj) : heap :=
  mkheap (oset h l o) (out h) (sites h) (gs h) (cur h).

Definition new_obj (h : heap) (o : obj) : value * heap := (VRef (olen h), alloc h o None).

Definition newv (h : heap) (o : obj) : outcome (value * heap) := Ok (new_obj h o).

(** ** Bytes *)

(** A bytearray's elements as bytes: each an int 0 to 255. *)
Definition byte_vals (xs : list value) : option (list nat) :=
  fold_right (fun v acc => match v, acc with
                           | VInt n, Some r => if (Z.leb 0 n && Z.ltb n 256)%bool then Some (Z.to_nat n :: r) else None
                           | _, _ => None
                           end) (Some []) xs.

(** The bytes of a [bytes] or a [bytearray]. *)
Definition bytes_of (h : heap) (v : value) : option (list nat) :=
  match v with
  | VBytes s => Some s
  | VRef l => match oget h l with Some (OBytes, xs) => byte_vals xs | _ => None end
  | _ => None
  end.

(** A size past which what CPython does depends on the machine's memory (MemoryError or not):
    2**31 bytes. *)
Definition big_size : Z := 2147483648.

Definition byte_ints (s : list nat) : list value := map (fun c => VInt (Z.of_nat c)) s.

Definition hex_digit (d : nat) : nat := if Nat.ltb d 10 then 48 + d else 87 + d.

(** [repr()] of a [bytes], as CPython writes it: in single quotes unless it holds one and no
    double quote; [\t], [\n], [\r], [\\] and the quote escaped, other bytes outside 32 to 126 as [\xhh]. *)
Definition bytes_repr (s : list nat) : list nat :=
  let q := if existsb (Nat.eqb 39) s && negb (existsb (Nat.eqb 34) s) then 34 else 39 in
  [98; q] ++ flat_map (fun c =>
      if Nat.eqb c q || Nat.eqb c 92 then [92; c]
      else if Nat.eqb c 9 then [92; 116]
      else if Nat.eqb c 10 then [92; 110]
      else if Nat.eqb c 13 then [92; 114]
      else if Nat.ltb c 32 || Nat.leb 127 c then [92; 120; hex_digit (c / 16); hex_digit (c mod 16)]
      else [c]) s ++ [q].

Definition as_int (v : value) : option Z :=
  match v with VInt n => Some n | VBool b => Some (if b then 1 else 0)%Z | _ => None end.

Definition tofl (p : program) (v : value) : option float :=
  match v with
  | VFloat f => Some f
  | _ => match as_int v with Some n => Some (float_of_z (rt p) n) | None => None end
  end.

Definition is_float (v : value) : bool := match v with VFloat _ => true | _ => false end.

Definition fzero : float := PrimFloat.of_uint63 0%uint63.

Fixpoint pairs (vs : list value) : list (value * value) :=
  match vs with k :: v :: r => (k, v) :: pairs r | _ => [] end.

Fixpoint unpairs (ps : list (value * value)) : list value :=
  match ps with [] => [] | (k, v) :: r => k :: v :: unpairs r end.

Fixpoint join_with (sep : list nat) (ss : list (list nat)) : list nat :=
  match ss with [] => [] | [s] => s | s :: r => s ++ sep ++ join_with sep r end.

Definition str_cmp (a b : list nat) : comparison :=
  if str_eqb a b then Datatypes.Eq else if str_ltb a b then Datatypes.Lt else Datatypes.Gt.

Definition meta_of (p : program) (c : nat) : option cmeta := nth_error (meta p) c.

Definition is_data (p : program) (c : nat) : bool :=
  match meta_of p c with Some m => m_data m | None => false end.

Definition is_eqdata (p : program) (c : nat) : bool :=
  match meta_of p c with Some m => m_eq m | None => false end.

(** The depth containers nest to in [==] and orderings. *)
Definition depth : nat := 200.

(** ** Equality and order *)

(** An int and a float compared exactly, as CPython does (not the int rounded to a float). *)
Definition cmp_int_float (p : program) (n : Z) (f : float) : option comparison :=
  if negb (PrimFloat.eqb f f) then None
  else match float_trunc (rt p) f with
       | None => Some (if PrimFloat.ltb fzero f then Datatypes.Lt else Datatypes.Gt)
       | Some t =>
         match Z.compare n t with
         | Datatypes.Eq =>
           let frac := PrimFloat.sub f (float_of_z (rt p) t) in
           Some (if PrimFloat.ltb fzero frac then Datatypes.Lt
                 else if PrimFloat.ltb frac fzero then Datatypes.Gt else Datatypes.Eq)
         | c => Some c
         end
       end.

Definition cmp_mixed (p : program) (a b : value) : option (option comparison) :=
  match a, b with
  | VFloat f, _ => match as_int b with
                   | Some n => Some (option_map CompOpp (cmp_int_float p n f))
                   | None => None
                   end
  | _, VFloat f => match as_int a with Some n => Some (cmp_int_float p n f) | None => None end
  | _, _ => None
  end.

Fixpoint veq (p : program) (d : nat) (h : heap) (a b : value) {struct d} : bool :=
  match d with
  | O => false
  | S d' =>
    let fix eqs (xs ys : list value) : bool :=
        match xs, ys with
        | [], [] => true
        | x :: xs', y :: ys' => veq p d' h x y && eqs xs' ys'
        | _, _ => false
        end in
    match bytes_of h a, bytes_of h b with
    | Some x, Some y => str_eqb x y
    | _, _ =>
    match a, b with
    | VNone, VNone => true
    | VStr x, VStr y => str_eqb x y
    | VTuple xs, VTuple ys => eqs xs ys
    | VFun f xs, VFun g ys => Nat.eqb f g && eqs xs ys
    | VRef l, VRef m =>
      Nat.eqb l m ||
      match oget h l, oget h m with
      | Some (OList _, xs), Some (OList _, ys) => eqs xs ys
      | Some (OSet, xs), Some (OSet, ys) =>
        Nat.eqb (length xs) (length ys) && forallb (fun x => existsb (veq p d' h x) ys) xs
      | Some (ODict _, xs), Some (ODict _, ys) =>
        Nat.eqb (length xs) (length ys) &&
        forallb (fun kv => existsb (fun kv' => veq p d' h (fst kv) (fst kv') && veq p d' h (snd kv) (snd kv'))
                                   (pairs ys)) (pairs xs)
      | Some (OClass c, xs), Some (OClass c', ys) => Nat.eqb c c' && is_eqdata p c && eqs xs ys
      | _, _ => false
      end
    | _, _ =>
      match as_int a, as_int b with
      | Some x, Some y => Z.eqb x y
      | _, _ => match cmp_mixed p a b with
                | Some c => match c with Some Datatypes.Eq => true | _ => false end
                | None => match tofl p a, tofl p b with Some x, Some y => PrimFloat.eqb x y | _, _ => false end
                end
      end
    end
    end
  end.

Definition veqd (p : program) (h : heap) (a b : value) : bool := veq p depth h a b.

(** [a < b] (and the other orderings) of two values, as CPython's: [None] when they do not
    compare (a [TypeError]). *)
Fixpoint vcmp (p : program) (d : nat) (h : heap) (a b : value) {struct d} : option comparison :=
  match d with
  | O => None
  | S d' =>
    let fix cmps (xs ys : list value) : option comparison :=
        match xs, ys with
        | [], [] => Some Datatypes.Eq
        | [], _ => Some Datatypes.Lt
        | _, [] => Some Datatypes.Gt
        | x :: xs', y :: ys' => if veq p d' h x y then cmps xs' ys' else vcmp p d' h x y
        end in
    match bytes_of h a, bytes_of h b with
    | Some x, Some y => Some (str_cmp x y)
    | _, _ =>
    match a, b with
    | VStr x, VStr y => Some (str_cmp x y)
    | VTuple xs, VTuple ys => cmps xs ys
    | VRef l, VRef m =>
      match oget h l, oget h m with
      | Some (OList _, xs), Some (OList _, ys) => cmps xs ys
      | _, _ => None
      end
    | _, _ =>
      match as_int a, as_int b with
      | Some x, Some y => Some (Z.compare x y)
      | _, _ =>
        match cmp_mixed p a b with Some c => c | None =>
        match tofl p a, tofl p b with
        | Some x, Some y =>
          if PrimFloat.ltb x y then Some Datatypes.Lt else if PrimFloat.eqb x y then Some Datatypes.Eq
          else if PrimFloat.ltb y x then Some Datatypes.Gt else None
        | _, _ => None
        end end
      end
    end
    end
  end.

Definition cmp_holds (op : cmpop) (c : comparison) : bool :=
  match op, c with
  | Eq, Datatypes.Eq | LtE, Datatypes.Eq | GtE, Datatypes.Eq => true
  | NotEq, Datatypes.Lt | NotEq, Datatypes.Gt => true
  | Lt, Datatypes.Lt | LtE, Datatypes.Lt => true
  | Gt, Datatypes.Gt | GtE, Datatypes.Gt => true
  | _, _ => false
  end.

Definition type_name (p : program) (h : heap) (v : value) : list nat :=
  match v with
  | VInt _ => msg "int"
  | VBool _ => msg "bool"
  | VNone => msg "NoneType"
  | VStr _ => msg "str"
  | VFloat _ => msg "float"
  | VTuple _ => msg "tuple"
  | VFun _ _ => msg "function"
  | VBytes _ => msg "bytes"
  | VRef l =>
    match oget h l with
    | Some (OBytes, _) => msg "bytearray"
    | Some (OClass c, _) => match meta_of p c with Some m => m_name m | None => msg "object" end
    | Some (OList _, _) => msg "list"
    | Some (ODict _, _) => msg "dict"
    | Some (OSet, _) => msg "set"
    | Some (OExc (XB b), _) => bname (rt p) b
    | _ => msg "object"
    end
  end.

Definition cmpop_text (op : cmpop) : string :=
  match op with Lt => "<" | LtE => "<=" | Gt => ">" | GtE => ">=" | Eq => "==" | NotEq => "!=" end.

(** A value nesting deeper than [d] (through tuples, lists, sets, dicts and dataclass
    objects): [==] and orderings recurse through it, as CPython's do until its recursion limit
    (a RecursionError, not modelled). *)
Fixpoint too_deep (p : program) (d : nat) (h : heap) (v : value) {struct d} : bool :=
  let inner (v : value) : option (list value) :=
    match v with
    | VTuple vs | VFun _ vs => Some vs
    | VRef l => match oget h l with
                | Some (OList _, xs) | Some (OSet, xs) | Some (ODict _, xs) => Some xs
                | Some (OClass c, xs) => if is_data p c then Some xs else None
                | _ => None
                end
    | _ => None
    end in
  match inner v with
  | None => false
  | Some xs => match d with O => true | S d' => existsb (too_deep p d' h) xs end
  end.

(** CPython's ordering [a op b]: tuples and lists at their first unequal items (by [op] there),
    else by their lengths; with a float, a nan makes it false; [None] for values it cannot order
    (TypeError). Each nan is taken as its own object, as [veq] takes it. *)
Fixpoint vord (p : program) (d : nat) (h : heap) (op : cmpop) (a b : value) {struct d} : option bool :=
  match d with
  | O => None
  | S d' =>
    let fix seq (xs ys : list value) : option bool :=
        match xs, ys with
        | x :: xs', y :: ys' => if veq p d' h x y then seq xs' ys' else vord p d' h op x y
        | _, _ => Some (cmp_holds op (Nat.compare (length xs) (length ys)))
        end in
    let scalar :=
        match cmp_mixed p a b with
        | Some c => Some (match c with Some c => cmp_holds op c | None => false end)
        | None =>
          match is_float a || is_float b, tofl p a, tofl p b with
          | true, Some x, Some y =>
            Some (match op with
                  | Lt => PrimFloat.ltb x y | LtE => PrimFloat.leb x y
                  | Gt => PrimFloat.ltb y x | GtE => PrimFloat.leb y x | _ => false
                  end)
          | _, _, _ => match vcmp p d h a b with Some c => Some (cmp_holds op c) | None => None end
          end
        end in
    match a, b with
    | VTuple xs, VTuple ys => seq xs ys
    | VRef l, VRef m =>
      match oget h l, oget h m with
      | Some (OList _, xs), Some (OList _, ys) => seq xs ys
      | _, _ => scalar
      end
    | _, _ => scalar
    end
  end.

Definition vlt (p : program) (d : nat) (h : heap) (a b : value) : option bool := vord p d h Lt a b.

Definition cmp_vals (p : program) (h : heap) (op : cmpop) (a b : value) : outcome bool :=
  if (too_deep p depth h a || too_deep p depth h b)%bool then Stuck else
  match op with
  | Eq => Ok (veqd p h a b)
  | NotEq => Ok (negb (veqd p h a b))
  | _ => match vord p depth h op a b with
         | Some r => Ok r
         | None => errm TypeError (msg (String.append "'" (String.append (cmpop_text op) "' not supported between instances of '")) ++
                                   type_name p h a ++ msg "' and '" ++ type_name p h b ++ msg "'") h
         end
  end.

(** ** Basic texts (the values whose [str()] needs no method) *)

Definition str_repr (p : program) (s : list nat) : list nat :=
  match str_op (rt p) 0 [s] with Some r => r | None => [39] ++ s ++ [39] end.

(** [repr()] of a key in a [KeyError]'s message. *)
Fixpoint repr_basic (p : program) (d : nat) (v : value) {struct d} : list nat :=
  match d with
  | O => []
  | S d' =>
    match v with
    | VInt n => show_int n
    | VBool true => msg "True"
    | VBool false => msg "False"
    | VNone => msg "None"
    | VStr s => str_repr p s
    | VBytes s => bytes_repr s
    | VFloat f => float_repr (rt p) f
    | VTuple [x] => msg "(" ++ repr_basic p d' x ++ msg ",)"
    | VTuple xs => msg "(" ++ join_with (msg ", ") (map (repr_basic p d') xs) ++ msg ")"
    | _ => msg "<object>"
    end
  end.

(** ** Indexing *)

Definition index_in (n : Z) (len : nat) : option nat := norm_index n len.

(** The positions a slice [a:b:c] takes in a sequence of [len] items, as [slice.indices]. *)
Definition slice_positions (len : nat) (a b c : value) : option (list nat) :=
  let n := Z.of_nat len in
  let step := match c with VNone => Some 1%Z | _ => as_int c end in
  match step with
  | None => None
  | Some s =>
    if Z.eqb s 0 then None
    else
      let clamp (x : Z) (lo hi : Z) := if Z.ltb x lo then lo else if Z.ltb hi x then hi else x in
      let pos (v : value) (dflt : Z) (lo hi : Z) :=
          match v with
          | VNone => Some dflt
          | _ => match as_int v with
                 | Some x => Some (clamp (if Z.ltb x 0 then x + n else x) lo hi)
                 | None => None
                 end
          end in
      if Z.ltb 0 s then
        match pos a 0 0 n, pos b n 0 n with
        | Some lo, Some hi =>
          let k := if Z.ltb lo hi then Z.div (hi - lo + s - 1) s else 0 in
          Some (map (fun i => Z.to_nat (lo + Z.of_nat i * s)) (seq 0 (Z.to_nat k)))
        | _, _ => None
        end
      else
        match pos a (n - 1) (-1) (n - 1), pos b (-1) (-1) (n - 1) with
        | Some lo, Some hi =>
          let k := if Z.ltb hi lo then Z.div (lo - hi - s - 1) (- s) else 0 in
          Some (map (fun i => Z.to_nat (lo + Z.of_nat i * s)) (seq 0 (Z.to_nat k)))
        | _, _ => None
        end
  end%Z.

Definition picks {A : Type} (xs : list A) (ps : list nat) : list A :=
  flat_map (fun i => match nth_error xs i with Some x => [x] | None => [] end) ps.

Fixpoint dfind (p : program) (h : heap) (k : value) (kvs : list value) (i : nat) : option nat :=
  match kvs with
  | k' :: _ :: r => if veqd p h k k' then Some i else dfind p h k r (S (S i))
  | _ => None
  end.

Fixpoint remove_at {A : Type} (xs : list A) (i : nat) : list A :=
  match xs, i with
  | [], _ => []
  | _ :: r, O => r
  | x :: r, S i' => x :: remove_at r i'
  end.

Fixpoint insert_at {A : Type} (xs : list A) (i : nat) (a : A) : list A :=
  match xs, i with
  | _, O => a :: xs
  | [], _ => [a]
  | x :: r, S i' => x :: insert_at r i' a
  end.

Definition key_error {A : Type} (p : program) (k : value) (h : heap) : outcome A :=
  err_args KeyError [k] h.

(** The items of an iterable as a list: a list's own, a tuple's, a [str]'s characters, a dict's
    keys, a set's elements. *)
Definition items_of (h : heap) (v : value) : option (list value) :=
  match v with
  | VTuple xs => Some xs
  | VStr s => Some (map (fun c => VStr [c]) s)
  | VBytes s => Some (byte_ints s)
  | VRef l =>
    match oget h l with
    | Some (OList _, xs) | Some (OSet, xs) | Some (OBytes, xs) => Some xs
    | Some (ODict _, xs) => Some (map fst (pairs xs))
    | _ => None
    end
  | _ => None
  end.

Definition not_iterable {A : Type} (p : program) (h : heap) (v : value) : outcome A :=
  errm TypeError (msg "'" ++ type_name p h v ++ msg "' object is not iterable") h.

Fixpoint dedup (p : program) (h : heap) (acc xs : list value) : list value :=
  match xs with
  | [] => rev acc
  | x :: r => if existsb (veqd p h x) acc then dedup p h acc r else dedup p h (x :: acc) r
  end.

Definition dict_put (p : program) (h : heap) (kvs : list value) (k v : value) : list value :=
  match dfind p h k kvs 0 with
  | Some i => set_nth kvs (S i) v
  | None => kvs ++ [k; v]
  end.

(** *** A dict's table ([dmeta]) *)

Fixpoint grow_size (fuel s need : nat) : nat :=
  match fuel with
  | O => s
  | S f => if Nat.ltb s (need * 3) then grow_size f (s * 2) need else s
  end.

Definition dm_empty : dmeta := mkdmeta [] 0 0 false 0.

Definition dm_used (m : dmeta) : nat := length (filter (fun b : bool => b) (dents m)).

(** A new key's entry appended; first, where the index would be more than two thirds full (as
    CPython's usable count runs out), the table rebuilt: the dead entries dropped, the index
    sized for one more key at most a third full (8 slots at least). CPython sizes its own for
    three times the keys it has (GROWTH_RATE): where the two differ, so may the later
    rebuilds. *)
Definition dm_append (m : dmeta) : dmeta :=
  if Nat.ltb (dsize m * 2) ((length (dents m) + 1) * 3) then
    let s := grow_size 64 8 (dm_used m + 1) in
    let c := grow_size 64 8 (dm_used m) in
    mkdmeta (repeat true (dm_used m) ++ [true]) s c (orb (dodd m) (negb (Nat.eqb s c))) (S (dver m))
  else mkdmeta (dents m ++ [true]) (dsize m) (dcsize m) (dodd m) (S (dver m)).

(** The [j]th live entry dead. *)
Fixpoint kill_live (bs : list bool) (j : nat) : list bool :=
  match bs with
  | [] => []
  | true :: r => match j with O => false :: r | S j' => true :: kill_live r j' end
  | false :: r => false :: kill_live r j
  end.

Definition dm_kill (m : dmeta) (j : nat) : dmeta := mkdmeta (kill_live (dents m) j) (dsize m) (dcsize m) (dodd m) (S (dver m)).

(** Emptied: a new table, on both sides. *)
Definition dm_clear (m : dmeta) : dmeta := mkdmeta [] 0 0 false (S (dver m)).

(** popitem: the last live entry gone, and the dead ones after it (CPython's [dk_nentries]
    lowered, its usable count not: its table then differs). *)
Fixpoint drop_last_live (rbs : list bool) : list bool :=
  match rbs with
  | [] => []
  | false :: r => drop_last_live r
  | true :: r => r
  end.

Definition dm_popitem (m : dmeta) : dmeta := mkdmeta (rev (drop_last_live (rev (dents m)))) (dsize m) (dcsize m) true (S (dver m)).

(** A dict of [n] keys made by inserting them. A copy is made so too; CPython clones the
    original's table, or presizes one past 5 keys: the table may differ where the original's
    may, is past 8 slots, or the copy has more than 5 keys. *)
Definition dm_fresh (n : nat) : dmeta := Nat.iter n dm_append dm_empty.
Definition dm_copy (m : dmeta) (n : nat) : dmeta :=
  let f := dm_fresh n in
  mkdmeta (dents f) (dsize f) (dsize f) (orb (dodd m) (orb (Nat.ltb 8 (dcsize m)) (orb (Nat.ltb 5 n) (dodd f)))) 0.

Definition dict_put_m (p : program) (h : heap) (m : dmeta) (kvs : list value) (k v : value) : dmeta * list value :=
  match dfind p h k kvs 0 with
  | Some i => (m, set_nth kvs (S i) v)
  | None => (dm_append m, kvs ++ [k; v])
  end.

Definition dict_puts (p : program) (h : heap) (m : dmeta) (kvs : list value) (ps : list (value * value)) : dmeta * list value :=
  fold_left (fun acc kv => dict_put_m p h (fst acc) (snd acc) (fst kv) (snd kv)) ps (m, kvs).

(** The live entries: each one's position and its index among the live ones. *)
Fixpoint live_positions (bs : list bool) (pos live : nat) : list (nat * nat) :=
  match bs with
  | [] => []
  | true :: r => (pos, live) :: live_positions r (S pos) (S live)
  | false :: r => live_positions r (S pos) live
  end.

(** The live entry at or after position [i] (at or before it, [back]). *)
Definition near_live (bs : list bool) (i : Z) (back : bool) : option (nat * nat) :=
  let lp := live_positions bs 0 0 in
  if back then (if Z.ltb i 0 then None else find (fun pl => Nat.leb (fst pl) (Z.to_nat i)) (rev lp))
  else find (fun pl => Nat.leb (Z.to_nat i) (fst pl)) lp.

(** ** CPython's [hash] (64-bit, PYTHONHASHSEED=0) *)

Local Open Scope Z_scope.

Definition m64 : Z := 2 ^ 64.
Definition u64 (x : Z) : Z := Z.modulo x m64.
Definition rotl64 (x : Z) (n : Z) : Z := u64 (Z.lor (Z.shiftl x n) (Z.shiftr x (64 - n))).
Definition signed64 (x : Z) : Z := if Z.leb (2 ^ 63) x then x - m64 else x.
Definition hash_fix (r : Z) : Z := if Z.eqb r (-1) then -2 else r.

(** an int's: its value modulo the prime 2^61 - 1, with its sign *)
Definition hash_mod : Z := 2 ^ 61 - 1.
Definition hash_z (n : Z) : Z :=
  let r := Z.modulo (Z.abs n) hash_mod in hash_fix (if Z.ltb n 0 then - r else r).

(** a finite float's: the rational m / 2^k it is, m times 2^-k modulo the prime (2^61 is 1
    there); infinities 314159 and its negation; a nan's is its object's, not modelled *)
Fixpoint float_frac (p : program) (fuel : nat) (f : float) (k : Z) : option (Z * Z) :=
  match fuel with
  | O => None
  | S fuel' =>
    match float_trunc (rt p) f with
    | Some z => if PrimFloat.eqb (float_of_z (rt p) z) f then Some (z, k)
                else float_frac p fuel' (PrimFloat.mul f (float_of_z (rt p) 2)) (k + 1)
    | None => None
    end
  end.
Definition hash_float (p : program) (f : float) : option Z :=
  if negb (PrimFloat.eqb f f) then None
  else if PrimFloat.eqb f (PrimFloat.div (float_of_z (rt p) 1) fzero) then Some 314159
  else if PrimFloat.eqb f (PrimFloat.div (float_of_z (rt p) (-1)) fzero) then Some (-314159)
  else match float_frac p 1200%nat f 0 with
       | Some (z, k) =>
         let e := Z.modulo (61 - Z.modulo k 61) 61 in
         let r := Z.modulo (Z.modulo (Z.abs z) hash_mod * 2 ^ e) hash_mod in
         Some (hash_fix (if Z.ltb z 0 then - r else r))
       | None => None
       end.

(** SipHash-1-3 with a zero key over bytes, as CPython hashes a str's code units and a bytes *)
Definition sip_round (v : Z * Z * Z * Z) : Z * Z * Z * Z :=
  let '(v0, v1, v2, v3) := v in
  let v0 := u64 (v0 + v1) in let v1 := rotl64 v1 13 in let v1 := Z.lxor v1 v0 in let v0 := rotl64 v0 32 in
  let v2 := u64 (v2 + v3) in let v3 := rotl64 v3 16 in let v3 := Z.lxor v3 v2 in
  let v0 := u64 (v0 + v3) in let v3 := rotl64 v3 21 in let v3 := Z.lxor v3 v0 in
  let v2 := u64 (v2 + v1) in let v1 := rotl64 v1 17 in let v1 := Z.lxor v1 v2 in let v2 := rotl64 v2 32 in
  (v0, v1, v2, v3).
Fixpoint le_word (bs : list nat) : Z :=
  match bs with [] => 0 | b :: r => Z.lor (Z.of_nat b) (Z.shiftl (le_word r) 8) end.
Fixpoint sip_blocks (fuel : nat) (v : Z * Z * Z * Z) (bs : list nat) (len : Z) : Z :=
  match fuel with
  | O => 0
  | S fuel' =>
    if Nat.leb 8%nat (length bs) then
      let m := le_word (firstn 8%nat bs) in
      let '(v0, v1, v2, v3) := v in
      let '(v0, v1, v2, v3) := sip_round (v0, v1, v2, Z.lxor v3 m) in
      sip_blocks fuel' (Z.lxor v0 m, v1, v2, v3) (skipn 8%nat bs) len
    else
      let b := Z.lor (Z.shiftl (Z.modulo len 256) 56) (le_word bs) in
      let '(v0, v1, v2, v3) := v in
      let '(v0, v1, v2, v3) := sip_round (v0, v1, v2, Z.lxor v3 b) in
      let v := (Z.lxor v0 b, v1, Z.lxor v2 255, v3) in
      let '(v0, v1, v2, v3) := sip_round (sip_round (sip_round v)) in
      Z.lxor (Z.lxor v0 v1) (Z.lxor v2 v3)
  end.
Definition hash_bytes (bs : list nat) : Z :=
  match bs with
  | [] => 0
  | _ => hash_fix (signed64 (sip_blocks (S (length bs)) (8317987319222330741, 7237128888997146477,
                                                         7816392313619706465, 8387220255154660723)
                                       bs (Z.of_nat (length bs))))
  end.
(** a str's code units, each in its widest one's size (1, 2 or 4 bytes, little-endian) *)
Definition hash_str (s : list nat) : Z :=
  let w := Z.of_nat (fold_left Nat.max s 0%nat) in
  let byte (c : Z) (k : Z) := Z.to_nat (Z.modulo (Z.shiftr c (8 * k)) 256) in
  let unit (c : nat) := let c := Z.of_nat c in
                        if Z.ltb w 256 then [byte c 0]
                        else if Z.ltb w 65536 then [byte c 0; byte c 1]
                        else [byte c 0; byte c 1; byte c 2; byte c 3] in
  hash_bytes (flat_map unit s).

(** a tuple's: CPython's xxHash-like combination of its items' *)
Definition hash_tuple (hs : list Z) : Z :=
  let p1 := 11400714785074694791 in let p2 := 14029467366897019727 in let p5 := 2870177450012600261 in
  let acc := fold_left (fun acc lane => u64 (rotl64 (u64 (acc + u64 lane * p2)) 31 * p1)) hs p5 in
  let acc := u64 (acc + Z.lxor (Z.of_nat (length hs)) (Z.lxor p5 3527539)) in
  if Z.eqb acc (m64 - 1) then 1546275796 else signed64 acc.

(** a frozenset's: CPython's frozenset_hash, its items' hashes shuffled and xor-ed (no order) *)
Definition hash_frozenset (hs : list Z) : Z :=
  let shuffle (x : Z) := let x := u64 x in u64 (Z.lxor (Z.lxor x 89869747) (u64 (Z.shiftl x 16)) * 3644798167) in
  let acc := fold_left (fun acc x => Z.lxor acc (shuffle x)) hs 0 in
  let acc := Z.lxor acc (u64 ((Z.of_nat (length hs) + 1) * 1927868237)) in
  let acc := Z.lxor acc (Z.lxor (Z.shiftr acc 11) (Z.shiftr acc 25)) in
  let acc := u64 (acc * 69069 + 907133923) in
  if Z.eqb acc (m64 - 1) then 590923713 else signed64 acc.

Fixpoint hash_val (p : program) (d : nat) (h : heap) (v : value) {struct d} : option Z :=
  match d with
  | O => None
  | S d' =>
    match v with
    | VBool b => Some (if b then 1 else 0)
    | VInt n => Some (hash_z n)
    | VFloat f => hash_float p f
    | VStr s => Some (hash_str s)
    | VBytes bs => Some (hash_bytes bs)
    | VTuple vs =>
      let hs := map (hash_val p d' h) vs in
      if forallb (fun o => match o with Some _ => true | None => false end) hs
      then Some (hash_tuple (flat_map (fun o => match o with Some z => [z] | None => [] end) hs))
      else None
    (* a set here is a frozenset: the checker takes no hash() of a set *)
    | VRef l =>
      match oget h l with
      | Some (OSet, vs) =>
        let hs := map (hash_val p d' h) vs in
        if forallb (fun o => match o with Some _ => true | None => false end) hs
        then Some (hash_frozenset (flat_map (fun o => match o with Some z => [z] | None => [] end) hs))
        else None
      | _ => None
      end
    | _ => None
    end
  end.

Local Close Scope Z_scope.

(** A sort that met items it cannot order: CPython's TypeError. *)
Definition sort_failed {A B : Type} (h : heap) (key : A -> value) (xs : list A) : outcome B :=
  err TypeError "'<' not supported between instances" h.

(** CPython's [sorted] (its timsort, [Listsort.v]): with [reverse], the list reversed, sorted
    and reversed back, as CPython keeps equal items in their order. *)
Definition sort_vals {A : Type} (p : program) (h : heap) (key : A -> value) (rev_ : bool) (xs : list A)
  : option (list A) :=
  let xs' := if rev_ then rev xs else xs in
  match listsort (fun a b => vlt p depth h (key a) (key b)) xs' with
  | Some ys => Some (if rev_ then rev ys else ys)
  | None => None
  end.

Fixpoint z_range (lo : Z) (step : Z) (k : nat) : list value :=
  match k with O => [] | S k' => VInt lo :: z_range (lo + step)%Z step k' end.

Definition range_vals (a b c : Z) : option (list value) :=
  if Z.eqb c 0 then None
  else
    let k := (if Z.ltb 0 c then (if Z.ltb a b then Z.div (b - a + c - 1) c else 0)
              else (if Z.ltb b a then Z.div (a - b - c - 1) (- c) else 0))%Z in
    Some (z_range a c (Z.to_nat k)).

(** ** Strings *)

Definition is_space (c : nat) : bool :=
  ((Nat.leb 9 c && Nat.leb c 13)
   || existsb (Nat.eqb c) [32; 28; 29; 30; 31; 133; 160; 5760; 8232; 8233; 8239; 8287; 12288]
   || (Nat.leb 8192 c && Nat.leb c 8202))%bool.

Fixpoint prefix (a s : list nat) : bool :=
  match a, s with
  | [], _ => true
  | x :: a', y :: s' => Nat.eqb x y && prefix a' s'
  | _, _ => false
  end.

(** The first place [sub] occurs in [s], counting from [i]. *)
Fixpoint find_from (sub s : list nat) (i : nat) : option nat :=
  if prefix sub s then Some i
  else match s with [] => None | _ :: s' => find_from sub s' (S i) end.

Fixpoint find_last (sub s : list nat) (i : nat) (best : option nat) : option nat :=
  let best' := if prefix sub s then Some i else best in
  match s with [] => best' | _ :: s' => find_last sub s' (S i) best' end.

Fixpoint count_sub (fuel : nat) (sub s : list nat) : nat :=
  match fuel with
  | O => 0
  | S f =>
    match find_from sub s 0 with
    | Some i => S (count_sub f sub (skipn (i + length sub) s))
    | None => 0
    end
  end.

Fixpoint split_on (fuel : nat) (sep s : list nat) (maxs : Z) : list (list nat) :=
  match fuel with
  | O => [s]
  | S f =>
    if Z.eqb maxs 0 then [s]
    else match find_from sep s 0 with
         | Some i => firstn i s :: split_on f sep (skipn (i + length sep) s) (Z.pred maxs)
         | None => [s]
         end
  end.

Fixpoint replace_all (fuel : nat) (old new s : list nat) (cnt : Z) : list nat :=
  match fuel with
  | O => s
  | S f =>
    if Z.eqb cnt 0 then s
    else match old with
         | [] => (* an empty old: new between every character *)
           new ++ match s with [] => [] | c :: r => c :: replace_all f old new r (Z.pred cnt) end
         | _ =>
           match find_from old s 0 with
           | Some i => firstn i s ++ new ++ replace_all f old new (skipn (i + length old) s) (Z.pred cnt)
           | None => s
           end
         end
  end.

Fixpoint drop_while (f : nat -> bool) (s : list nat) : list nat :=
  match s with c :: r => if f c then drop_while f r else s | [] => [] end.

Fixpoint words (fuel : nat) (s : list nat) (maxs : Z) : list (list nat) :=
  match fuel with
  | O => []
  | S f =>
    let s := drop_while is_space s in
    match s with
    | [] => []
    | _ =>
      if Z.eqb maxs 0 then [s]   (* the rest as it is, its trailing whitespace kept (CPython's) *)
      else
        let rest := drop_while (fun c => negb (is_space c)) s in
        firstn (length s - length rest) s :: words f rest (Z.pred maxs)
    end
  end.

Fixpoint lines (fuel : nat) (keep : bool) (s : list nat) (cur_ : list nat) : list (list nat) :=
  match fuel with
  | O => []
  | S f =>
    match s with
    | [] => match cur_ with [] => [] | _ => [rev cur_] end
    | c :: r =>
      if Nat.eqb c 13 && match r with d :: _ => Nat.eqb d 10 | [] => false end then
        rev (if keep then 10 :: 13 :: cur_ else cur_) :: lines f keep (tl r) []
      else if existsb (Nat.eqb c) [10; 13; 11; 12; 28; 29; 30; 133; 8232; 8233] then
        rev (if keep then c :: cur_ else cur_) :: lines f keep r []
      else lines f keep r (c :: cur_)
    end
  end.

Definition strs_of (vs : list value) : option (list (list nat)) :=
  fold_right (fun v acc => match v, acc with VStr s, Some r => Some (s :: r) | _, _ => None end) (Some []) vs.

Definition digit_val (c : nat) : nat :=
  if andb (Nat.leb 48 c) (Nat.leb c 57) then c - 48
  else if andb (Nat.leb 97 c) (Nat.leb c 122) then c - 87
  else if andb (Nat.leb 65 c) (Nat.leb c 90) then c - 55
  else 99.

Fixpoint digits_val (base : Z) (s : list nat) (acc : Z) (prev_us : bool) : option Z :=
  match s with
  | [] => if prev_us then None else Some acc
  | c :: r =>
    if Nat.eqb c 95 then (if prev_us then None else digits_val base r acc true) else
    let d := Z.of_nat (digit_val c) in
    if Z.ltb d base then digits_val base r (acc * base + d)%Z false else None
  end.

Definition strip_spaces (s : list nat) : list nat := rev (drop_while is_space (rev (drop_while is_space s))).

(** [int(s, base)]. *)
Definition parse_int (s : list nat) (base : Z) : option Z :=
  let t := strip_spaces s in
  let '(neg, t) := match t with
                    | c :: r => if Nat.eqb c 45 then (true, r) else if Nat.eqb c 43 then (false, r) else (false, t)
                    | [] => (false, t)
                    end in
  let pref (b : Z) (t : list nat) :=
      match t with
      | z :: x :: r =>
        if negb (Nat.eqb z 48) then None else
        if andb (Z.eqb b 16%Z) (orb (Nat.eqb x 120) (Nat.eqb x 88)) then Some (16%Z, r)
        else if andb (Z.eqb b 8%Z) (orb (Nat.eqb x 111) (Nat.eqb x 79)) then Some (8%Z, r)
        else if andb (Z.eqb b 2%Z) (orb (Nat.eqb x 98) (Nat.eqb x 66)) then Some (2%Z, r)
        else None
      | _ => None
      end in
  let '(b, prefixed, t) :=
      if Z.eqb base 0 then
        match pref 16%Z t, pref 8%Z t, pref 2%Z t with
        | Some (b, r), _, _ | None, Some (b, r), _ | None, None, Some (b, r) => (b, true, r)
        | None, None, None => (10%Z, false, t)
        end
      else match pref base t with Some (b, r) => (b, true, r) | None => (base, false, t) end in
  (* an underscore may follow a prefix *)
  let t := match t with c :: r => if Nat.eqb c 95 && prefixed then r else t | [] => t end in
  (* base 0: a decimal with a leading zero is zeros only *)
  let zeros_only := match t with
                    | c :: _ => if Z.eqb base 0 && negb prefixed && Nat.eqb c 48
                                then forallb (fun c => Nat.eqb c 48 || Nat.eqb c 95) t else true
                    | [] => true
                    end in
  match t with
  | [] => None
  | _ => if negb zeros_only then None else
         match digits_val b t 0%Z true with  (** no underscore first *)
         | Some n => Some (if neg then Z.opp n else n)
         | None => None
         end
  end.

Fixpoint to_base (fuel : nat) (b : Z) (n : Z) (acc : list nat) : list nat :=
  match fuel with
  | O => acc
  | S f =>
    let d := Z.to_nat (Z.modulo n b) in
    let c := if Nat.ltb d 10 then 48 + d else 87 + d in
    if Z.eqb (Z.div n b) 0 then c :: acc else to_base f b (Z.div n b) (c :: acc)
  end.

Definition show_base (pfx : string) (b : Z) (n : Z) : list nat :=
  let ds := to_base (S (Z.to_nat (Z.log2 (Z.abs n)))) b (Z.abs n) [] in
  (if Z.ltb n 0 then [45] else []) ++ msg pfx ++ ds.

(** ** The operations *)

Definition unsupported_sym {A : Type} (p : program) (h : heap) (sym : string) (a b : value) : outcome A :=
  errm TypeError (msg (String.append "unsupported operand type(s) for " (String.append sym ": '")) ++ type_name p h a ++ msg "' and '" ++
                  type_name p h b ++ msg "'") h.

Definition binop_sym (op : binop) : string :=
  match op with
  | Add => "+"%string | Sub => "-"%string | Mult => "*"%string | FloorDiv => "//"%string | Mod => "%"%string | Pow => "** or pow()"%string
  | LShift => "<<"%string | RShift => ">>"%string | BitAnd => "&"%string | BitOr => "|"%string | BitXor => "^"%string
  end.

(** a str's, a tuple's, a list's, a bytes' or a bytearray's: what its + and * are *)
Definition seqop_name (h : heap) (v : value) : option string :=
  match v with
  | VStr _ => Some "str"%string | VTuple _ => Some "tuple"%string | VBytes _ => Some "bytes"%string
  | VRef l => match oget h l with Some (OList _, _) => Some "list"%string | Some (OBytes, _) => Some "bytearray"%string | _ => None end
  | _ => None
  end.

(** CPython's TypeError for an operator its operands do not have: a sequence's concatenation
    and repetition have their own words *)
Definition unsupported {A : Type} (p : program) (h : heap) (op : binop) (a b : value) : outcome A :=
  match op, seqop_name h a, seqop_name h b with
  | Add, Some k, _ =>
    if orb (String.eqb k "bytes"%string) (String.eqb k "bytearray"%string)
    then errm TypeError (msg "can't concat "%string ++ type_name p h b ++ msg (String.append " to "%string k)) h
    else errm TypeError (msg (String.append "can only concatenate "%string (String.append k " (not """%string)) ++ type_name p h b ++
                         msg (String.append """) to "%string k)) h
  | Mult, Some _, _ => errm TypeError (msg "can't multiply sequence by non-int of type '"%string ++ type_name p h b ++ msg "'"%string) h
  | Mult, None, Some _ => errm TypeError (msg "can't multiply sequence by non-int of type '"%string ++ type_name p h a ++ msg "'"%string) h
  | _, _, _ => unsupported_sym p h (binop_sym op) a b
  end.

(** The error of a float operation that has no result *)
Definition float_error {A : Type} (p : program) (n : nat) (xs : list float) (h : heap) : outcome A :=
  let '(code, m) := float_err (rt p) n xs in
  match code with
  | 1 => errm ValueError m h
  | 2 => errm OverflowError m h
  | 4 => errm ZeroDivisionError m h
  | _ => Stuck
  end.

Definition num_arith (p : program) (h : heap) (op : binop) (a b : value) : outcome (value * heap) :=
  match as_int a, as_int b, is_float a || is_float b with
  | Some x, Some y, false =>
    match eval_arith h op x y with
    | Ok v => Ok (v, h)
    | Exn _ h' =>
      match op with
      | Pow => if Z.eqb x 0 then err ZeroDivisionError "zero to a negative power" h'
               else match float_op (rt p) 2 [float_of_z (rt p) x; float_of_z (rt p) y] with
                    | Some r => Ok (VFloat r, h)
                    | None => err OverflowError "int too large to convert to float" h
                    end
      | LShift | RShift => err ValueError "negative shift count" h'
      | _ => err ZeroDivisionError "division by zero" h'
      end
    | Timeout => Timeout
    | Stuck => Stuck
    end
  | _, _, _ =>
    match tofl p a, tofl p b with
    | Some x, Some y =>
      let f (n : nat) := match float_op (rt p) n [x; y] with
                         | Some r => Ok (VFloat r, h)
                         | None => float_error p n [x; y] h
                         end in
      match op with
      | Add => Ok (VFloat (PrimFloat.add x y), h)
      | Sub => Ok (VFloat (PrimFloat.sub x y), h)
      | Mult => Ok (VFloat (PrimFloat.mul x y), h)
      | FloorDiv => if PrimFloat.eqb y fzero then err ZeroDivisionError "division by zero" h else f 0
      | Mod => if PrimFloat.eqb y fzero then err ZeroDivisionError "division by zero" h else f 1
      (** 0.0 ** -inf is inf (CPython's float_pow takes an infinite exponent first) *)
      | Pow => if andb (PrimFloat.eqb x fzero) (andb (PrimFloat.ltb y fzero) (negb (PrimFloat.eqb y (PrimFloat.opp PrimFloat.infinity))))
               then err ZeroDivisionError "zero to a negative power" h else f 2
      | _ => unsupported p h op a b
      end
    | _, _ => unsupported p h op a b
    end
  end.

Fixpoint repeat_list {A : Type} (xs : list A) (n : nat) : list A :=
  match n with O => [] | S n' => xs ++ repeat_list xs n' end.

Definition times (n : Z) : nat := if Z.ltb n 0 then 0 else Z.to_nat n.

(** [xs] repeated [n] times (an empty sequence at once, whatever [n]) *)
Definition repeat_seq {A : Type} (xs : list A) (n : Z) : list A :=
  match xs with [] => [] | _ => repeat_list xs (times n) end.

(** The sizes of a repetition (SPEC.md 4.3's memory rule, as 64-bit CPython checks them). *)
Definition max_ssize : Z := 9223372036854775807.
Definition mem_cap : Z := 1152921504606846976.   (* 2**60 bytes: past it MemoryError on every machine *)
Definition rep_cap : Z := 16777216.   (* elements the interpreter builds; past it not run *)

Inductive seqk := KStr (width : Z) | KBytes | KByteArray | KItems.

(** The error of repeating [len] elements of kind [k] [n] times, [Some Stuck] where the result
    is too long for the interpreter, [None] where it is built. *)
Definition rep_error {A : Type} (k : seqk) (len : nat) (n : Z) (h : heap) : option (outcome A) :=
  let l := Z.of_nat len in
  if orb (Z.ltb max_ssize n) (Z.ltb n (- max_ssize - 1)) then
    Some (err OverflowError "cannot fit 'int' into an index-sized integer" h)
  else if orb (Z.leb n 0) (Z.eqb l 0) then None
  else
    let unit := match k with KStr w => w | KItems => 8%Z | _ => 1%Z end in
    if andb (match k with KStr _ | KBytes => true | _ => false end) (Z.ltb (Z.div max_ssize l) n) then
      Some (err OverflowError (match k with KBytes => "repeated bytes are too long" | _ => "repeated string is too long" end) h)
    else if Z.ltb mem_cap (l * n * unit) then Some (Exn MemoryError h)
    else if Z.ltb rep_cap (l * n) then Some Stuck
    else None.

(** A [str]'s bytes a code point in CPython (its compact form) *)
Definition str_width (s : list nat) : Z :=
  let m := fold_left Nat.max s 0 in
  if Nat.leb m 255 then 1%Z else if Nat.leb m 65535 then 2%Z else 4%Z.

Definition bin_op (p : program) (h : heap) (op : binop) (a b : value) : outcome (value * heap) :=
  match op, bytes_of h a, bytes_of h b with
  | Add, Some x, Some y =>
    match a with VBytes _ => Ok (VBytes (x ++ y), h) | _ => newv h (OBytes, byte_ints (x ++ y)) end
  | _, _, _ =>
  match op, a, b with
  | Mult, VBytes x, VInt n | Mult, VInt n, VBytes x =>
    match rep_error KBytes (length x) n h with Some r => r | None => Ok (VBytes (repeat_seq x n), h) end
  (** bool's own &, | and ^: a bool *)
  | BitAnd, VBool x, VBool y => Ok (VBool (andb x y), h)
  | BitOr, VBool x, VBool y => Ok (VBool (orb x y), h)
  | BitXor, VBool x, VBool y => Ok (VBool (xorb x y), h)
  | Add, VStr x, VStr y => Ok (VStr (x ++ y), h)
  | Add, VTuple x, VTuple y => Ok (VTuple (x ++ y), h)
  | Mult, VStr x, VInt n | Mult, VInt n, VStr x =>
    match rep_error (KStr (str_width x)) (length x) n h with Some r => r | None => Ok (VStr (repeat_seq x n), h) end
  | Mult, VTuple x, VInt n | Mult, VInt n, VTuple x =>
    match rep_error KItems (length x) n h with Some r => r | None => Ok (VTuple (repeat_seq x n), h) end
  | Add, VRef l, VRef m =>
    match oget h l, oget h m with
    | Some (OList t, xs), Some (OList _, ys) => newv h (OList t, xs ++ ys)
    | _, _ => unsupported p h op a b
    end
  | Mult, VRef l, VInt n | Mult, VInt n, VRef l =>
    match oget h l with
    | Some (OList t, xs) =>
      match rep_error KItems (length xs) n h with Some r => r | None => newv h (OList t, repeat_seq xs n) end
    | Some (OBytes, xs) =>
      match rep_error KByteArray (length xs) n h with Some r => r | None => newv h (OBytes, repeat_seq xs n) end
    | _ => unsupported p h op a b
    end
  | _, VRef l, VRef m =>
    match oget h l, oget h m with
    | Some (OSet, xs), Some (OSet, ys) =>
      let inn x zs := existsb (veqd p h x) zs in
      match op with
      | BitOr => newv h (OSet, dedup p h [] (xs ++ ys))
      | BitAnd => newv h (OSet, filter (fun x => inn x ys) xs)
      | Sub => newv h (OSet, filter (fun x => negb (inn x ys)) xs)
      | BitXor => newv h (OSet, filter (fun x => negb (inn x ys)) xs ++ filter (fun y => negb (inn y xs)) ys)
      | _ => unsupported p h op a b
      end
    | Some (ODict ma, xs), Some (ODict _, ys) =>
      match op with
      | BitOr => let '(m, r) := dict_puts p h (dm_copy ma (length (pairs xs))) xs (pairs ys) in newv h (ODict m, r)
      | _ => unsupported p h op a b
      end
    | _, _ => unsupported p h op a b
    end
  | _, _, _ => num_arith p h op a b
  end
  end.

Definition truth (h : heap) (v : value) : bool :=
  match v with
  | VInt n => negb (Z.eqb n 0)
  | VBool b => b
  | VNone => false
  | VStr s => match s with [] => false | _ => true end
  | VFloat f => negb (PrimFloat.eqb f fzero)
  | VTuple xs => match xs with [] => false | _ => true end
  | VFun _ _ => true
  | VBytes s => match s with [] => false | _ => true end
  | VRef l =>
    match oget h l with
    | Some (OList _, xs) | Some (ODict _, xs) | Some (OSet, xs) | Some (OBytes, xs) => match xs with [] => false | _ => true end
    | _ => true
    end
  end.

Definition len_val (h : heap) (v : value) : option nat :=
  match v with
  | VStr s => Some (length s)
  | VTuple xs => Some (length xs)
  | VBytes s => Some (length s)
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList _, w) | Some (OSet, w) | Some (OBytes, w) => Some (vlen w)
    | Some (ODict _, w) => Some (length (pairs (vlist w)))
    | _ => None
    end
  | _ => None
  end.

Definition not_subscriptable {A : Type} (p : program) (h : heap) (c : value) : outcome A :=
  errm TypeError (msg "'" ++ type_name p h c ++ msg "' object is not subscriptable") h.

Definition get_item (p : program) (h : heap) (c k : value) : outcome (value * heap) :=
  match c with
  | VStr s =>
    match as_int k with
    | Some n => match index_in n (length s) with
                | Some i => Ok (VStr (firstn 1 (skipn i s)), h)
                | None => err IndexError "string index out of range" h
                end
    | None => err TypeError "string indices must be integers, not 'str'" h
    end
  | VTuple xs =>
    match as_int k with
    | Some n => match index_in n (length xs) with
                | Some i => match nth_error xs i with Some v => Ok (v, h) | None => Stuck end
                | None => err IndexError "tuple index out of range" h
                end
    | None => err TypeError "tuple indices must be integers or slices" h
    end
  | VBytes s =>
    match as_int k with
    | Some n => match index_in n (length s) with
                | Some i => match nth_error s i with Some c => Ok (VInt (Z.of_nat c), h) | None => Stuck end
                | None => err IndexError "index out of range" h
                end
    | None => err TypeError "byte indices must be integers or slices, not str" h
    end
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList _, w) =>
      (* a list's element: read from the heap's array *)
      match as_int k with
      | Some n => match index_in n (vlen w) with
                  | Some i => match vget w i with Some v => Ok (v, h) | None => Stuck end
                  | None => err IndexError "list index out of range" h
                  end
      | None => err TypeError "list indices must be integers or slices" h
      end
    | _ =>
    match oget h l with
    | Some (OBytes, xs) =>
      match as_int k with
      | Some n => match index_in n (length xs) with
                  | Some i => match nth_error xs i with Some v => Ok (v, h) | None => Stuck end
                  | None => err IndexError "bytearray index out of range" h
                  end
      | None => err TypeError "bytearray indices must be integers or slices, not str" h
      end
    | Some (OList _, xs) =>
      match as_int k with
      | Some n => match index_in n (length xs) with
                  | Some i => match nth_error xs i with Some v => Ok (v, h) | None => Stuck end
                  | None => err IndexError "list index out of range" h
                  end
      | None => err TypeError "list indices must be integers or slices" h
      end
    | Some (ODict _, kvs) =>
      match dfind p h k kvs 0 with
      | Some i => match nth_error kvs (S i) with Some v => Ok (v, h) | None => Stuck end
      | None => key_error p k h
      end
    | _ => not_subscriptable p h c
    end
    end
  | _ => not_subscriptable p h c
  end.

Definition no_assign {A : Type} (p : program) (h : heap) (c : value) : outcome A :=
  errm TypeError (msg "'" ++ type_name p h c ++ msg "' object does not support item assignment") h.

Definition set_item (p : program) (h : heap) (c k v : value) : outcome (value * heap) :=
  match c with
  | VRef l =>
    match vget (ostore h) l with
    | Some (OList t, w) =>
      (* a list's element: stored in the heap's array *)
      match as_int k with
      | Some n => match index_in n (vlen w) with
                  | Some i => Ok (VNone, mkheap (vset (ostore h) l (OList t, vset w i v)) (out h) (sites h) (gs h) (cur h))
                  | None => err IndexError "list assignment index out of range" h
                  end
      | None => err TypeError "list indices must be integers or slices" h
      end
    | _ =>
    match oget h l with
    | Some (OList t, xs) =>
      match as_int k with
      | Some n => match index_in n (length xs) with
                  | Some i => Ok (VNone, put h l (OList t, set_nth xs i v))
                  | None => err IndexError "list assignment index out of range" h
                  end
      | None => err TypeError "list indices must be integers or slices" h
      end
    | Some (OBytes, xs) =>
      match as_int k, byte_vals [v] with
      | Some n, Some _ => match index_in n (length xs) with
                          | Some i => Ok (VNone, put h l (OBytes, set_nth xs i v))
                          | None => err IndexError "bytearray index out of range" h
                          end
      | Some _, None => err ValueError "byte must be in range(0, 256)" h
      | None, _ => err TypeError "bytearray indices must be integers or slices, not str" h
      end
    | Some (ODict m, kvs) => let '(m', r) := dict_put_m p h m kvs k v in Ok (VNone, put h l (ODict m', r))
    | _ => no_assign p h c
    end
    end
  | _ => no_assign p h c
  end.

Definition del_item (p : program) (h : heap) (c k : value) : outcome (value * heap) :=
  match c with
  | VRef l =>
    match oget h l with
    | Some (OList t, xs) =>
      match as_int k with
      | Some n => match index_in n (length xs) with
                  | Some i => Ok (VNone, put h l (OList t, remove_at xs i))
                  | None => err IndexError "list assignment index out of range" h
                  end
      | None => err TypeError "list indices must be integers or slices" h
      end
    | Some (OBytes, xs) =>
      match as_int k with
      | Some n => match index_in n (length xs) with
                  | Some i => Ok (VNone, put h l (OBytes, remove_at xs i))
                  | None => err IndexError "bytearray index out of range" h
                  end
      | None => err TypeError "bytearray indices must be integers or slices, not str" h
      end
    | Some (ODict m, kvs) =>
      match dfind p h k kvs 0 with
      | Some i => Ok (VNone, put h l (ODict (dm_kill m (Nat.div2 i)), remove_at (remove_at kvs i) i))
      | None => key_error p k h
      end
    | _ => no_assign p h c
    end
  | _ => no_assign p h c
  end.

Definition contains (p : program) (h : heap) (x c : value) : outcome bool :=
  let generic :=
      match items_of h c with
      | Some xs => Ok (existsb (veqd p h x) xs)
      | None => errm TypeError (msg "argument of type '" ++ type_name p h c ++ msg "' is not iterable") h
      end in
  match bytes_of h c with
  | Some s =>
    match bytes_of h x, as_int x with
    | Some t, _ => Ok (match find_from t s 0 with Some _ => true | None => false end)
    | None, Some n => if (Z.leb 0 n && Z.ltb n 256)%bool then Ok (existsb (fun b => Z.eqb (Z.of_nat b) n) s)
                      else err ValueError "byte must be in range(0, 256)" h
    | None, None => errm TypeError (msg "a bytes-like object is required, not '" ++ type_name p h x ++ msg "'") h
    end
  | None =>
  match c with
  | VStr s => match x with
              | VStr t => Ok (match find_from t s 0 with Some _ => true | None => false end)
              | _ => err TypeError "'in <string>' requires string as left operand" h
              end
  | VRef l =>
    match oget h l with
    | Some (ODict _, kvs) => Ok (match dfind p h x kvs 0 with Some _ => true | None => false end)
    | _ => generic
    end
  | _ => generic
  end
  end.

(** A text that failed to parse: when it has a non-ASCII character the parse is not modelled. *)
Definition non_ascii (s : list nat) : bool := existsb (fun c => Nat.leb 128 c) s.

(** CPython reads int() and float() text with each Unicode decimal digit as its ASCII digit and
    each Unicode space as a space (_PyUnicode_TransformDecimalAndSpaceToASCII). The digits' zeros
    (each starts ten digits) and the spaces past ASCII, as Unicode 16.0 has them. *)
Definition decimal_zeros : list Z := [48; 1632; 1776; 1984; 2406; 2534; 2662; 2790; 2918; 3046; 3174; 3302; 3430; 3558; 3664; 3792; 3872; 4160; 4240; 6112; 6160; 6470; 6608; 6784; 6800; 6992; 7088; 7232; 7248; 42528; 43216; 43264; 43472; 43504; 43600; 44016; 65296; 66720; 68912; 68928; 69734; 69872; 69942; 70096; 70384; 70736; 70864; 71248; 71360; 71376; 71386; 71472; 71904; 72016; 72688; 72784; 73040; 73120; 73552; 90416; 92768; 92864; 93008; 93552; 118000; 120782; 120792; 120802; 120812; 120822; 123200; 123632; 124144; 124401; 125264; 130032]%Z.
Definition unicode_spaces : list Z := [133; 160; 5760; 8192; 8193; 8194; 8195; 8196; 8197; 8198; 8199; 8200; 8201; 8202; 8232; 8233; 8239; 8287; 12288]%Z.
Definition ascii_digit (c : nat) : nat :=
  if Nat.ltb c 128 then c
  else
    let z := Z.of_nat c in
    if existsb (Z.eqb z) unicode_spaces then 32
    else match find (fun d => (Z.leb d z && Z.ltb z (d + 10))%Z) decimal_zeros with
         | Some d => Z.to_nat (48 + z - d)%Z
         | None => c
         end.
Definition ascii_digits (s : list nat) : list nat := map ascii_digit s.

Definition int_error {A : Type} (p : program) (s : list nat) (base : Z) (h : heap) : outcome A :=
  if non_ascii s then Stuck else
  errm ValueError (msg "invalid literal for int() with base " ++ show_int base ++ msg ": " ++ str_repr p s) h.

Definition list_obj (h : heap) (v : value) : option (nat * ty * list value) :=
  match v with
  | VRef l => match oget h l with Some (OList t, xs) => Some (l, t, xs) | _ => None end
  | _ => None
  end.

(** A list or a bytearray: its place, its tag and its elements. *)
Definition seq_obj (h : heap) (v : value) : option (nat * otag * list value) :=
  match v with
  | VRef l => match oget h l with
              | Some (OList t, xs) => Some (l, OList t, xs)
              | Some (OBytes, xs) => Some (l, OBytes, xs)
              | _ => None
              end
  | _ => None
  end.

(** A list's or bytearray's new elements stored: a bytearray's must be bytes. *)
Definition put_seq (h : heap) (l : nat) (tg : otag) (xs : list value) (r : value) : outcome (value * heap) :=
  match tg, byte_vals xs with
  | OBytes, None => err ValueError "byte must be in range(0, 256)" h
  | _, _ => Ok (r, put h l (tg, xs))
  end.

Definition seq_name (tg : otag) : string := match tg with OBytes => "bytearray" | _ => "list" end.

Definition dict_obj (h : heap) (v : value) : option (nat * list value) :=
  match v with
  | VRef l => match oget h l with Some (ODict _, xs) => Some (l, xs) | _ => None end
  | _ => None
  end.

Definition dict_meta (h : heap) (v : value) : dmeta :=
  match v with
  | VRef l => match oget h l with Some (ODict m, _) => m | _ => dm_empty end
  | _ => dm_empty
  end.

Definition set_obj (h : heap) (v : value) : option (nat * list value) :=
  match v with
  | VRef l => match oget h l with Some (OSet, xs) => Some (l, xs) | _ => None end
  | _ => None
  end.

(** The classes [isinstance] tests: a user class's own classes. *)
Definition class_ids (p : program) (h : heap) (v : value) : list nat :=
  match obj_at h v with
  | Some (OClass c, _) => match meta_of p c with Some m => m_mro m | None => [c] end
  | _ => []
  end.

Definition exc_mro_of (p : program) (h : heap) (v : value) : list exc :=
  match obj_at h v with
  | Some (OExc b, _) => exc_mro b
  | Some (OClass c, _) => match meta_of p c with
                          | Some m => match m_xbase m with
                                      | Some b => map XUser (m_mro m) ++ exc_mro b
                                      | None => []
                                      end
                          | None => []
                          end
  | _ => []
  end.

(** The kinds [PTypeIs] tests: 0 int (not bool), 1 bool, 2 float, 3 str, 4 None, 5 list, 6 dict,
    7 set, 8 tuple, 9 a function, 10 an object. *)
Definition kind_of (h : heap) (v : value) : nat :=
  match v with
  | VInt _ => 0 | VBool _ => 1 | VFloat _ => 2 | VStr _ => 3 | VNone => 4 | VTuple _ => 8
  | VFun _ _ => 9 | VBytes _ => 11
  | VRef l => match oget h l with
              | Some (OList _, _) => 5 | Some (ODict _, _) => 6 | Some (OSet, _) => 7 | Some (OBytes, _) => 12 | _ => 10
              end
  end.

Definition exc_args (h : heap) (v : value) : option (list value) :=
  match obj_at h v with
  | Some (OExc _, VTuple a :: _) => Some a
  | Some (OClass _, VTuple a :: _) => Some a
  | _ => None
  end.

Definition add_all (p : program) (h : heap) (start : value) (xs : list value) : outcome (value * heap) :=
  fold_left (fun acc x => match acc with Ok (a, h1) => bin_op p h1 Add a x | o => o end) xs (Ok (start, h)).

(** CPython 3.12's float sum: Neumaier's compensated sum [f], [c] over the floats (an int or a
    bool is added to [f] plainly); the compensation joins [f] at the first other item or at the
    end, when it is not zero and finite. The rest of the items, and the sum so far. *)
Fixpoint fsum_part (p : program) (f c : float) (xs : list value) : float * list value :=
  let fin := if (negb (PrimFloat.eqb c fzero) && PrimFloat.eqb (PrimFloat.sub c c) fzero)%bool
             then PrimFloat.add f c else f in
  match xs with
  | [] => (fin, [])
  | VFloat x :: r =>
    let t := PrimFloat.add f x in
    let c := if PrimFloat.leb (PrimFloat.abs x) (PrimFloat.abs f)
             then PrimFloat.add c (PrimFloat.add (PrimFloat.sub f t) x)
             else PrimFloat.add c (PrimFloat.add (PrimFloat.sub x t) f) in
    fsum_part p t c r
  | (VInt _ | VBool _) as v :: r =>
    match tofl p v with Some x => fsum_part p (PrimFloat.add f x) c r | None => (fin, xs) end
  | _ => (fin, xs)
  end.

Definition fsum (p : program) (h : heap) (f : float) (xs : list value) : outcome (value * heap) :=
  let '(v, r) := fsum_part p f fzero xs in add_all p h (VFloat v) r.

(** sum(xs, start) as CPython adds: ints exactly from an int start, then (once the sum is a
    float) the float sum, anything else one by one *)
Fixpoint isum (p : program) (h : heap) (n : Z) (xs : list value) : outcome (value * heap) :=
  match xs with
  | [] => Ok (VInt n, h)
  | VInt m :: r => isum p h (n + m) r
  | VBool b :: r => isum p h (n + if b then 1 else 0) r
  | x :: r => match bin_op p h Add (VInt n) x with
              | Ok (VFloat f, h1) => fsum p h1 f r
              | Ok (a, h1) => add_all p h1 a r
              | o => o
              end
  end.

Definition sum_vals (p : program) (h : heap) (start : value) (xs : list value) : outcome (value * heap) :=
  match start with
  | VInt n => isum p h n xs
  | VFloat f => fsum p h f xs
  | _ => add_all p h start xs
  end.

Definition extreme {A : Type} (p : program) (h : heap) (want : comparison) (key : A -> value) (xs : list A)
  (name : string) : outcome A :=
  match xs with
  | [] => err ValueError (String.append name "() iterable argument is empty") h
  | x :: r =>
    (* CPython's linear scan: [y] replaces the best when [key y < key best] ([key best <
       key y] for max, the same first unequal items); a comparison with a nan float is false *)
    let pick := fold_left (fun acc y => match acc with
                                        | Some best =>
                                          match (match want with
                                                 | Datatypes.Lt => vlt p depth h (key y) (key best)
                                                 | _ => vlt p depth h (key best) (key y)
                                                 end) with
                                          | Some true => Some y
                                          | Some false => Some best
                                          | None => None
                                          end
                                        | None => None
                                        end) r (Some x) in
    match pick with
    | Some v => Ok v
    | None => err TypeError "'<' not supported between instances" h
    end
  end.

(** [x / y] of ints, rounded once as CPython does: the quotient taken to 55 bits and more,
    with a sticky bit, then scaled (runtime float operation 26: [ldexp]). *)
Definition int_truediv (p : program) (x y : Z) : option float :=
  let lim := Z.shiftl 1 53 in
  if Z.ltb (Z.abs x) lim && Z.ltb (Z.abs y) lim then
    Some (PrimFloat.div (float_of_z (rt p) x) (float_of_z (rt p) y))
  else
    let na := Z.abs x in
    let nb := Z.abs y in
    let k := (55 + Z.log2 nb - Z.log2 na)%Z in
    let '(q, r) := if Z.leb 0 k then Z.div_eucl (Z.shiftl na k) nb else Z.div_eucl na (Z.shiftl nb (- k)) in
    let q' := (2 * q + (if Z.eqb r 0 then 0 else 1))%Z in
    let neg := xorb (Z.ltb x 0) (Z.ltb y 0) in
    option_map (fun r => if neg then PrimFloat.opp r else r)
               (float_op (rt p) 26 [float_of_z (rt p) q'; float_of_z (rt p) (- (k + 1))%Z]).

Definition fl (p : program) (n : nat) (xs : list float) (h : heap) : outcome (value * heap) :=
  match float_op (rt p) n xs with
  | Some r => Ok (VFloat r, h)
  | None => float_error p n xs h
  end.

Definition with_h {A : Type} (o : outcome A) (h : heap) (k : A -> value) : outcome (value * heap) :=
  match o with Ok a => Ok (k a, h) | Exn x h' => Exn x h' | Timeout => Timeout | Stuck => Stuck end.

Definition floats_of (p : program) (vs : list value) : option (list float) :=
  fold_right (fun v acc => match tofl p v, acc with Some f, Some r => Some (f :: r) | _, _ => None end) (Some []) vs.

Definition opt_int (v : value) (dflt : Z) : Z := match as_int v with Some n => n | None => dflt end.

Definition eval_prim_raw (p : program) (op : prim) (vs : list value) (h : heap) : outcome (value * heap) :=
  match op, vs with
  | PTuple, _ => Ok (VTuple vs, h)
  | PList, _ => newv h (OList TNone, vs)
  (* a display, dict(), a comprehension...: CPython presizes some past 5 keys *)
  | PDict, _ => let '(m, r) := dict_puts p h dm_empty [] (pairs vs) in
                newv h (ODict (if Nat.ltb 5 (length (pairs vs)) then mkdmeta (dents m) (dsize m) (dcsize m) true (dver m) else m), r)
  | PSet, _ => newv h (OSet, dedup p h [] vs)
  | PGetItem, [c; k] => get_item p h c k
  | PSetItem, [c; k; v] => set_item p h c k v
  | PDelItem, [c; k] => del_item p h c k
  | PLen, [v] => match len_val h v with
                 | Some n => Ok (VInt (Z.of_nat n), h)
                 | None => errm TypeError (msg "object of type '" ++ type_name p h v ++ msg "' has no len()") h
                 end
  | PContains, [x; c] => with_h (contains p h x c) h VBool
  | PSlice, [c; a; b; s] =>
    match c with
    | VStr x => match slice_positions (length x) a b s with
                | Some ps => Ok (VStr (picks x ps), h)
                | None => err ValueError "slice step cannot be zero" h
                end
    | VTuple x => match slice_positions (length x) a b s with
                  | Some ps => Ok (VTuple (picks x ps), h)
                  | None => err ValueError "slice step cannot be zero" h
                  end
    | VBytes x => match slice_positions (length x) a b s with
                  | Some ps => Ok (VBytes (picks x ps), h)
                  | None => err ValueError "slice step cannot be zero" h
                  end
    | _ => match seq_obj h c with
           | Some (_, t, xs) => match slice_positions (length xs) a b s with
                                | Some ps => newv h (t, picks xs ps)
                                | None => err ValueError "slice step cannot be zero" h
                                end
           | None => not_subscriptable p h c
           end
    end
  | PSetSlice, [c; a; b; v] =>
    match seq_obj h c, items_of h v with
    | Some (l, t, xs), Some ys =>
      let n := Z.of_nat (length xs) in
      let pos (v : value) (dflt : Z) := match as_int v with
                                        | Some x => Z.to_nat (Z.max 0 (Z.min n (if Z.ltb x 0 then x + n else x)))%Z
                                        | None => Z.to_nat dflt
                                        end in
      let lo := pos a 0%Z in
      let hi := Nat.max lo (pos b n) in
      put_seq h l t (firstn lo xs ++ ys ++ skipn hi xs) VNone
    | _, _ => err TypeError "can only assign an iterable" h
    end
  (** xs[a:b] = ys (any length) and xs[a:b:s] = ys (as many as the positions) *)
  | PSetSlice, [c; a; b; s; v] =>
    match seq_obj h c, items_of h v with
    | Some (l, t, xs), Some ys =>
      let n := Z.of_nat (length xs) in
      let unit_step := match s with VNone => true | _ => match as_int s with Some 1%Z => true | _ => false end end in
      if unit_step then
        let bound (x : value) (d : Z) :=
            match x with
            | VNone => Some d
            | _ => match as_int x with
                   | Some k => Some (Z.max 0 (Z.min n (if Z.ltb k 0 then k + n else k)))
                   | None => None
                   end
            end in
        match bound a 0%Z, bound b n with
        | Some lo, Some hi =>
          Ok (VNone, put h l (t, firstn (Z.to_nat lo) xs ++ ys ++ skipn (Z.to_nat (Z.max lo hi)) xs))
        | _, _ => Stuck
        end
      else
        match slice_positions (length xs) a b s with
        | Some ps =>
          if Nat.eqb (length ps) (length ys) then
            Ok (VNone, put h l (t, fold_left (fun acc pv => Vec.set_nth acc (fst pv) (snd pv)) (combine ps ys) xs))
          (** a bytearray's extended slice given no bytes is deleted (CPython's bytearray_ass_subscript) *)
          else if andb (match t with OBytes => true | _ => false end) (Nat.eqb (length ys) 0) then
            Ok (VNone, put h l (t, flat_map (fun ix => if existsb (Nat.eqb (fst ix)) ps then [] else [snd ix])
                                            (combine (seq 0 (length xs)) xs)))
          else
            errm ValueError ((match t with OBytes => msg "attempt to assign bytes of size "
                                         | _ => msg "attempt to assign sequence of size " end) ++
                             show_int (Z.of_nat (length ys)) ++ msg " to extended slice of size " ++
                             show_int (Z.of_nat (length ps))) h
        | None => err ValueError "slice step cannot be zero" h
        end
    | None, _ => no_assign p h c
    | _, None => Stuck
    end
  | PDelSlice, [c; a; b; s] =>
    match seq_obj h c with
    | Some (l, t, xs) =>
      match slice_positions (length xs) a b s with
      | Some ps => Ok (VNone, put h l (t, flat_map (fun ix => if existsb (Nat.eqb (fst ix)) ps then [] else [snd ix])
                                                         (combine (seq 0 (length xs)) xs)))
      | None => err ValueError "slice step cannot be zero" h
      end
    | None => no_assign p h c
    end
  | PBin op, [a; b] => bin_op p h op a b
  | PTrueDiv, [a; b] =>
    match a, b, as_int a, as_int b with
    | VFloat _, _, _, _ | _, VFloat _, _, _ | _, _, None, _ | _, _, _, None =>
    match tofl p a, tofl p b with
    | Some x, Some y => if PrimFloat.eqb y fzero then err ZeroDivisionError "division by zero" h
                        else Ok (VFloat (PrimFloat.div x y), h)
    | _, _ => unsupported_sym p h "/" a b
    end
    | _, _, Some x, Some y =>
      if Z.eqb y 0 then err ZeroDivisionError "division by zero" h
      else match int_truediv p x y with
           | Some f => Ok (VFloat f, h)
           | None => err OverflowError "integer division result too large for a float" h
           end
    end
  | PCmp op, [a; b] => with_h (cmp_vals p h op a b) h VBool
  | PNeg, [a] => match a with
                 | VFloat f => Ok (VFloat (PrimFloat.opp f), h)
                 | _ => match as_int a with
                        | Some n => Ok (VInt (Z.opp n), h)
                        | None => errm TypeError (msg "bad operand type for unary -: '" ++ type_name p h a ++ msg "'") h
                        end
                 end
  | PNot, [a] => Ok (VBool (negb (truth h a)), h)
  | PTruth, [a] => Ok (VBool (truth h a), h)
  | PInvert, [a] => match as_int a with
                    | Some n => Ok (VInt (Z.lnot n), h)
                    | None => errm TypeError (msg "bad operand type for unary ~: '" ++ type_name p h a ++ msg "'") h
                    end
  (* a float's identity: not modelled *)
  | PIs, [VFloat _; VFloat _] => Stuck
  | PIs, [a; b] =>
    Ok (VBool (match a, b with
               | VRef l, VRef m => Nat.eqb l m
               | VNone, VNone => true
               | VBool x, VBool y => Bool.eqb x y
               | VInt x, VInt y => Z.eqb x y
               | VStr x, VStr y => str_eqb x y
               | VFun f _, VFun g _ => Nat.eqb f g
               | _, _ => false
               end), h)
  | PToFloat, [a] => match tofl p a with Some f => Ok (VFloat f, h) | None => Stuck end
  | PIntOf, [a] =>
    match a with
    | VFloat f => match float_trunc (rt p) f with
                  | Some n => Ok (VInt n, h)
                  | None => if PrimFloat.eqb f f then err OverflowError "cannot convert float infinity to integer" h
                            else err ValueError "cannot convert float NaN to integer" h
                  end
    | VStr s => match parse_int (ascii_digits s) 10 with Some n => Ok (VInt n, h) | None => int_error p s 10 h end
    | _ => match as_int a with Some n => Ok (VInt n, h) | None => Stuck end
    end
  | PIntOf, [VStr s; b] =>
    match as_int b with
    | Some base =>
      if negb (Z.eqb base 0) && (Z.ltb base 2 || Z.ltb 36 base) then err ValueError "int() base must be >= 2 and <= 36, or 0" h else
      match parse_int (ascii_digits s) base with Some n => Ok (VInt n, h) | None => int_error p s base h end
    | None => Stuck
    end
  | PFloatOf, [a] =>
    match a with
    | VStr s => match float_parse (rt p) (ascii_digits s) with
                | Some f => Ok (VFloat f, h)
                | None => if non_ascii s then Stuck else errm ValueError (msg "could not convert string to float: " ++ str_repr p s) h
                end
    | _ => match tofl p a with Some f => Ok (VFloat f, h) | None => Stuck end
    end
  | PChr, [a] => match as_int a with
                 | Some n => if andb (Z.leb 0 n) (Z.ltb n 1114112) then Ok (VStr [Z.to_nat n], h)
                             else err ValueError "chr() arg not in range(0x110000)" h
                 | None => Stuck
                 end
  | POrd, [VStr s] =>
    match s with
    | [c] => Ok (VInt (Z.of_nat c), h)
    | _ => errm TypeError (msg "ord() expected a character, but string of length " ++
                           show_int (Z.of_nat (length s)) ++ msg " found") h
    end
  | PBoolOf, [a] => Ok (VBool (truth h a), h)
  | PHex, [a] => match as_int a with Some n => Ok (VStr (show_base "0x" 16 n), h) | None => Stuck end
  | PBin2, [a] => match as_int a with Some n => Ok (VStr (show_base "0b" 2 n), h) | None => Stuck end
  | POct, [a] => match as_int a with Some n => Ok (VStr (show_base "0o" 8 n), h) | None => Stuck end
  | PListOf, [a] => match items_of h a with Some xs => newv h (OList TNone, xs) | None => not_iterable p h a end
  | PTupleOf, [a] => match items_of h a with Some xs => Ok (VTuple xs, h) | None => not_iterable p h a end
  | PSetOf, [a] => match items_of h a with Some xs => newv h (OSet, dedup p h [] xs) | None => not_iterable p h a end
  | PSorted, [a; r] =>
    match items_of h a with
    | Some xs =>                  match sort_vals p h id (truth h r) xs with
                 | Some ys => newv h (OList TNone, ys)
                 | None => sort_failed h id xs
                 end
    | None => not_iterable p h a
    end
  | PSortBy, [ks; a; r] =>
    match items_of h ks, items_of h a with
    | Some ks', Some xs =>                            match sort_vals p h fst (truth h r) (combine ks' xs) with
                           | Some ys => newv h (OList TNone, map snd ys)
                           | None => sort_failed h id ks'
                           end
    | _, _ => not_iterable p h a
    end
  | PReversed, [a] => match items_of h a with Some xs => newv h (OList TNone, rev xs) | None => not_iterable p h a end
  | PRange, [a; b; c] =>
    match as_int a, as_int b, as_int c with
    | Some x, Some y, Some z => match range_vals x y z with
                                | Some xs => newv h (OList TInt, xs)
                                | None => err ValueError "range() arg 3 must not be zero" h
                                end
    | _, _, _ => Stuck
    end
  | PEnumerate, [a; s] =>
    match items_of h a, as_int s with
    | Some xs, Some k => newv h (OList TNone, map (fun ix => VTuple [VInt (k + Z.of_nat (fst ix))%Z; snd ix])
                                                  (combine (seq 0 (length xs)) xs))
    | _, _ => not_iterable p h a
    end
  | PZip, _ =>
    match fold_right (fun v acc => match items_of h v, acc with Some xs, Some r => Some (xs :: r) | _, _ => None end) (Some []) vs with
    | Some [] => newv h (OList TNone, [])
    | Some (xs :: rest) =>
      let n := fold_left (fun m ys => Nat.min m (length ys)) rest (length xs) in
      newv h (OList TNone, map (fun i => VTuple (flat_map (fun ys => match nth_error ys i with Some y => [y] | None => [] end) (xs :: rest))) (seq 0 n))
    | None => err TypeError "zip argument is not iterable" h
    end
  | PSum, [a; s] => match items_of h a with Some xs => sum_vals p h s xs | None => not_iterable p h a end
  | PMin, [a] => match items_of h a with Some xs => with_h (extreme p h Datatypes.Lt id xs "min") h id | None => not_iterable p h a end
  | PMax, [a] => match items_of h a with Some xs => with_h (extreme p h Datatypes.Gt id xs "max") h id | None => not_iterable p h a end
  | PMin, _ => with_h (extreme p h Datatypes.Lt id vs "min") h id
  | PMax, _ => with_h (extreme p h Datatypes.Gt id vs "max") h id
  | PMinBy, [ks; a] => match items_of h ks, items_of h a with
                       | Some k, Some xs => with_h (extreme p h Datatypes.Lt fst (combine k xs) "min") h snd
                       | _, _ => not_iterable p h a end
  | PMaxBy, [ks; a] => match items_of h ks, items_of h a with
                       | Some k, Some xs => with_h (extreme p h Datatypes.Gt fst (combine k xs) "max") h snd
                       | _, _ => not_iterable p h a end
  | PAbs, [a] => match a with
                 | VFloat f => Ok (VFloat (PrimFloat.abs f), h)
                 | _ => match as_int a with Some n => Ok (VInt (Z.abs n), h) | None => Stuck end
                 end
  | PAny, [a] => match items_of h a with Some xs => Ok (VBool (existsb (truth h) xs), h) | None => not_iterable p h a end
  | PAll, [a] => match items_of h a with Some xs => Ok (VBool (forallb (truth h) xs), h) | None => not_iterable p h a end
  | PDivmod, [a; b] =>
    match num_arith p h FloorDiv a b with
    | Ok (q, h1) => match num_arith p h1 Mod a b with Ok (r, h2) => Ok (VTuple [q; r], h2) | o => o end
    | o => o
    end
  | PRound, [a] =>
    match a with
    | VFloat f => match float_op (rt p) 3 [f] with
                  | Some r => match float_trunc (rt p) r with
                              | Some n => Ok (VInt n, h)
                              | None => err OverflowError "cannot convert float infinity to integer" h
                              end
                  | None => Stuck
                  end
    | _ => match as_int a with Some n => Ok (VInt n, h) | None => Stuck end
    end
  | PRound, [a; nd] =>
    match a, as_int nd with
    | VFloat f, Some n => match float_op (rt p) 4 [f; float_of_z (rt p) n] with
                          | Some r => Ok (VFloat r, h)
                          | None => Stuck
                          end
    | _, Some n => (* an int rounded to n places: itself for n >= 0 *)
      match as_int a with
      | Some x => if Z.leb 0 n then Ok (VInt x, h)
                  else let m := Z.pow 10 (Z.opp n) in
                       let q := Z.div x m in
                       let r := (x - q * m)%Z in
                       let q' := if Z.ltb (2 * r) m then q else if Z.ltb m (2 * r) then Z.succ q
                                 else if Z.even q then q else Z.succ q in
                       Ok (VInt (q' * m)%Z, h)
      | None => Stuck
      end
    | _, _ => Stuck
    end
  (* lists *)
  | PAppend, [VRef l; x] =>
    (* appended to the heap's array; a bytearray's element must be a byte *)
    match vget (ostore h) l with
    | Some (OList t, w) => Ok (VNone, mkheap (vset (ostore h) l (OList t, vpush w x)) (out h) (sites h) (gs h) (cur h))
    | Some (OBytes, w) =>
      match byte_vals [x] with
      | Some _ => Ok (VNone, mkheap (vset (ostore h) l (OBytes, vpush w x)) (out h) (sites h) (gs h) (cur h))
      | None => err ValueError "byte must be in range(0, 256)" h
      end
    | _ => Stuck
    end
  | PPop, [VRef l] =>
    match vget (ostore h) l with
    | Some (OList t, w) =>
      match vget w (Nat.pred (vlen w)) with
      | Some x => if Nat.ltb 0 (vlen w) then Ok (x, mkheap (vset (ostore h) l (OList t, vpop w)) (out h) (sites h) (gs h) (cur h))
                  else err IndexError "pop from empty list" h
      | None => err IndexError "pop from empty list" h
      end
    | _ =>
    match seq_obj h (VRef l) with
    | Some (l, t, xs) => match rev xs with
                         | x :: r => Ok (x, put h l (t, rev r))
                         | [] => err IndexError ("pop from empty " ++ seq_name t) h
                         end
    | None => match set_obj h (VRef l) with
              | Some (l, x :: r) => Ok (x, put h l (OSet, r))
              | Some (_, []) => err KeyError "'pop from an empty set'" h
              | None => Stuck
              end
    end
    end
  | PPop, [c] =>
    match seq_obj h c with
    | Some (l, t, xs) => match rev xs with
                         | x :: r => Ok (x, put h l (t, rev r))
                         | [] => err IndexError ("pop from empty " ++ seq_name t) h
                         end
    | None => match set_obj h c with
              | Some (l, x :: r) => Ok (x, put h l (OSet, r))
              | Some (_, []) => err KeyError "'pop from an empty set'" h
              | None => Stuck
              end
    end
  | PPop, [c; k] =>
    match seq_obj h c, as_int k with
    | Some (l, t, xs), Some n =>
      match xs with
      | [] => err IndexError ("pop from empty " ++ seq_name t) h
      | _ => match index_in n (length xs) with
             | Some i => match nth_error xs i with Some x => Ok (x, put h l (t, remove_at xs i)) | None => Stuck end
             | None => err IndexError "pop index out of range" h
             end
      end
    | _, _ => Stuck
    end
  | PInsert, [c; k; x] =>
    match seq_obj h c, as_int k with
    | Some (l, t, xs), Some n =>
      let len := Z.of_nat (length xs) in
      let i := if Z.ltb n 0 then Z.max 0 (n + len) else Z.min n len in
      put_seq h l t (insert_at xs (Z.to_nat i) x) VNone
    | _, _ => Stuck
    end
  | PExtend, [c; v] =>
    match seq_obj h c, items_of h v with
    | Some (l, t, xs), Some ys => put_seq h l t (xs ++ ys) VNone
    | Some _, None => not_iterable p h v
    | _, _ => Stuck
    end
  | PRemove, [c; x] =>
    match seq_obj h c with
    | Some (l, t, xs) =>
      match find (fun ix => veqd p h (snd ix) x) (combine (seq 0 (length xs)) xs) with
      | Some (i, _) => Ok (VNone, put h l (t, remove_at xs i))
      | None => match t with
                | OBytes => err ValueError "value not found in bytearray" h
                | _ => err ValueError "list.remove(x): x not in list" h
                end
      end
    | None => Stuck
    end
  | PIndexOf, c :: x :: _ =>
    match c, x with
    | VStr s, VStr t => match find_from t s 0 with Some i => Ok (VInt (Z.of_nat i), h) | None => err ValueError "substring not found" h end
    | _, _ =>
      match bytes_of h c with
      | Some s =>
        let sub := match bytes_of h x, as_int x with Some t, _ => Some t | None, Some n => if (Z.leb 0 n && Z.ltb n 256)%bool then Some [Z.to_nat n] else None | _, _ => None end in
        match sub with
        | Some t => match find_from t s 0 with Some i => Ok (VInt (Z.of_nat i), h) | None => err ValueError "subsection not found" h end
        | None => err ValueError "byte must be in range(0, 256)" h
        end
      | None =>
      match items_of h c with
      | Some xs =>
        match find (fun ix => veqd p h (snd ix) x) (combine (seq 0 (length xs)) xs) with
        | Some (i, _) => Ok (VInt (Z.of_nat i), h)
        | None => match c with
                  | VTuple _ => err ValueError "tuple.index(x): x not in tuple" h
                  | _ => err ValueError "list.index(x): x not in list" h
                  end
        end
      | None => Stuck
      end
      end
    end
  | PCount, [c; x] =>
    match c, x with
    | VStr s, VStr t => Ok (VInt (Z.of_nat (match t with [] => S (length s) | _ => count_sub (S (length s)) t s end)), h)
    | _, _ => match items_of h c with Some xs => Ok (VInt (Z.of_nat (length (filter (veqd p h x) xs))), h) | None => Stuck end
    end
  | PClear, [c] =>
    match c, obj_at h c with
    | VRef l, Some (o, _) => Ok (VNone, put h l (match o with ODict m => ODict (dm_clear m) | _ => o end, []))
    | _, _ => Stuck
    end
  | PCopy, [c] => match obj_at h c with
                  | Some (ODict m, xs) => newv h (ODict (dm_copy m (length (pairs xs))), xs)
                  | Some o => newv h o
                  | None => Stuck
                  end
  (* a dict's table: its entries' count, the count of changes to its keys, whether it may
     differ from CPython's *)
  | PDictMeta, [d] => match dict_obj h d with
                      | Some _ => let m := dict_meta h d in
                                  Ok (VTuple [VInt (Z.of_nat (length (dents m))); VInt (Z.of_nat (dver m)); VBool (dodd m)], h)
                      | None => Stuck
                      end
  (* the live entry at or after position i (at or before it, back): its position and key, or None *)
  | PDictEntry, [d; VInt i; VBool back] =>
    match dict_obj h d with
    | Some (_, kvs) => match near_live (dents (dict_meta h d)) i back with
                       | Some (pos, j) => match nth_error kvs (2 * j) with
                                          | Some k => Ok (VTuple [VInt (Z.of_nat pos); k], h)
                                          | None => Stuck
                                          end
                       | None => Ok (VNone, h)
                       end
    | None => Stuck
    end
  | PReverse, [c] => match seq_obj h c with Some (l, t, xs) => Ok (VNone, put h l (t, rev xs)) | None => Stuck end
  | PSort, [c; r] =>
    match list_obj h c with
    | Some (l, t, xs) =>                          match sort_vals p h id (truth h r) xs with
                         | Some ys => Ok (VNone, put h l (OList t, ys))
                         | None => sort_failed h id xs
                         end
    | None => Stuck
    end
  | PSort, [c; ks; r] =>
    match list_obj h c, items_of h ks with
    | Some (l, t, xs), Some ks' =>                                    match sort_vals p h fst (truth h r) (combine ks' xs) with
                                   | Some ys => Ok (VNone, put h l (OList t, map snd ys))
                                   | None => sort_failed h id ks'
                                   end
    | _, _ => Stuck
    end
  (* dicts *)
  | PKeys, [d] => match dict_obj h d with Some (_, kvs) => newv h (OList TNone, map fst (pairs kvs)) | None => Stuck end
  | PValues, [d] => match dict_obj h d with Some (_, kvs) => newv h (OList TNone, map snd (pairs kvs)) | None => Stuck end
  | PItems, [d] => match dict_obj h d with
                   | Some (_, kvs) => newv h (OList TNone, map (fun kv => VTuple [fst kv; snd kv]) (pairs kvs))
                   | None => Stuck end
  | PDGet, [d; k; dflt] =>
    match dict_obj h d with
    | Some (_, kvs) => match dfind p h k kvs 0 with
                       | Some i => match nth_error kvs (S i) with Some v => Ok (v, h) | None => Stuck end
                       | None => Ok (dflt, h)
                       end
    | None => Stuck
    end
  | PDPop, d :: k :: rest =>
    match dict_obj h d with
    | Some (l, kvs) => match dfind p h k kvs 0 with
                       | Some i => match nth_error kvs (S i) with
                                   | Some v => Ok (v, put h l (ODict (dm_kill (dict_meta h d) (Nat.div2 i)), remove_at (remove_at kvs i) i))
                                   | None => Stuck
                                   end
                       | None => match rest with [dflt] => Ok (dflt, h) | _ => key_error p k h end
                       end
    | None => Stuck
    end
  | PPopItem, [d] =>
    match dict_obj h d with
    | Some (l, kvs) => match rev (pairs kvs) with
                       | (k, v) :: r => Ok (VTuple [k; v], put h l (ODict (dm_popitem (dict_meta h d)), unpairs (rev r)))
                       | [] => err KeyError "'popitem(): dictionary is empty'" h
                       end
    | None => Stuck
    end
  | PSetDefault, [d; k; dflt] =>
    match dict_obj h d with
    | Some (l, kvs) => match dfind p h k kvs 0 with
                       | Some i => match nth_error kvs (S i) with Some v => Ok (v, h) | None => Stuck end
                       | None => Ok (dflt, put h l (ODict (dm_append (dict_meta h d)), kvs ++ [k; dflt]))
                       end
    | None => Stuck
    end
  | PUpdate, [d; e] =>
    match dict_obj h d, dict_obj h e with
    | Some (l, kvs), Some (_, kvs') =>
      let '(m, r) := dict_puts p h (dict_meta h d) kvs (pairs kvs') in Ok (VNone, put h l (ODict m, r))
    | _, _ =>
      match set_obj h d, items_of h e with
      | Some (l, xs), Some ys => Ok (VNone, put h l (OSet, dedup p h [] (xs ++ ys)))
      | _, _ => Stuck
      end
    end
  (* sets *)
  | PAdd, [s; x] => match set_obj h s with
                    | Some (l, xs) => Ok (VNone, if existsb (veqd p h x) xs then h else put h l (OSet, xs ++ [x]))
                    | None => Stuck
                    end
  | PDiscard, [s; x] => match set_obj h s with
                        | Some (l, xs) => Ok (VNone, put h l (OSet, filter (fun y => negb (veqd p h x y)) xs))
                        | None => Stuck
                        end
  | PSRemove, [s; x] => match set_obj h s with
                        | Some (l, xs) => if existsb (veqd p h x) xs then Ok (VNone, put h l (OSet, filter (fun y => negb (veqd p h x y)) xs))
                                          else key_error p x h
                        | None => Stuck
                        end
  | PUnion, [a; b] => bin_op p h BitOr a b
  | PInter, [a; b] => bin_op p h BitAnd a b
  | PDiff, [a; b] => bin_op p h Sub a b
  | PSymDiff, [a; b] => bin_op p h BitXor a b
  | PSubset, [a; b] =>
    match items_of h a, items_of h b with
    | Some xs, Some ys => Ok (VBool (forallb (fun x => existsb (veqd p h x) ys) xs), h)
    | _, _ => Stuck
    end
  | PDisjoint, [a; b] =>
    match items_of h a, items_of h b with
    | Some xs, Some ys => Ok (VBool (forallb (fun x => negb (existsb (veqd p h x) ys)) xs), h)
    | _, _ => Stuck
    end
  (* strs *)
  | PJoin, [VStr sep; a] =>
    match items_of h a with
    | Some xs => match strs_of xs with
                 | Some ss => Ok (VStr (join_with sep ss), h)
                 | None => err TypeError "sequence item: expected str instance" h
                 end
    | None => not_iterable p h a
    end
  | PSplit, [VStr s; sep; m] =>
    match sep with
    | VNone => newv h (OList TStr, map VStr (words (S (length s)) s (opt_int m (-1))))
    | VStr [] => err ValueError "empty separator" h
    | VStr t => newv h (OList TStr, map VStr (split_on (S (length s)) t s (opt_int m (-1))))
    | _ => Stuck
    end
  | PRSplit, [VStr s; sep; m] =>
    match sep with
    | VNone => newv h (OList TStr, rev (map (fun w => VStr (rev w)) (words (S (length s)) (rev s) (opt_int m (-1)))))
    | VStr [] => err ValueError "empty separator" h
    | VStr t => newv h (OList TStr, rev (map (fun w => VStr (rev w)) (split_on (S (length s)) (rev t) (rev s) (opt_int m (-1)))))
    | _ => Stuck
    end
  | PSplitLines, [VStr s] => newv h (OList TStr, map VStr (lines (S (length s)) false s []))
  | PSplitLines, [VStr s; VBool k] => newv h (OList TStr, map VStr (lines (S (length s)) k s []))
  | PStrip, [VStr s; chars; side] =>
    let f := match chars with VStr cs => fun c => existsb (Nat.eqb c) cs | _ => is_space end in
    let k := opt_int side 0 in
    let s1 := if Z.eqb k 2 then s else drop_while f s in
    let s2 := if Z.eqb k 1 then s1 else rev (drop_while f (rev s1)) in
    Ok (VStr s2, h)
  | PReplace, [VStr s; VStr old; VStr new; c] =>
    Ok (VStr (replace_all (S (S (length s))) old new s (opt_int c (-1))), h)
  | PFind, [VStr s; VStr t; r] =>
    Ok (VInt (match (if truth h r then find_last t s 0 None else find_from t s 0) with
              | Some i => Z.of_nat i | None => (-1)%Z end), h)
  | PStartsWith, [VStr s; t] =>
    match t with
    | VStr x => Ok (VBool (prefix x s), h)
    | VTuple xs => match strs_of xs with Some ts => Ok (VBool (existsb (fun x => prefix x s) ts), h) | None => Stuck end
    | _ => Stuck
    end
  | PEndsWith, [VStr s; t] =>
    match t with
    | VStr x => Ok (VBool (prefix (rev x) (rev s)), h)
    | VTuple xs => match strs_of xs with Some ts => Ok (VBool (existsb (fun x => prefix (rev x) (rev s)) ts), h) | None => Stuck end
    | _ => Stuck
    end
  | PStrOp n, _ =>
    match strs_of vs with
    | Some ss => match str_op (rt p) n ss with Some r => Ok (VStr r, h) | None => Stuck end
    | None => Stuck
    end
  | PPartition, [VStr s; VStr t; r] =>
    match (if truth h r then find_last t s 0 None else find_from t s 0) with
    | Some i => Ok (VTuple [VStr (firstn i s); VStr t; VStr (skipn (i + length t) s)], h)
    | None => Ok (if truth h r then VTuple [VStr []; VStr []; VStr s] else VTuple [VStr s; VStr []; VStr []], h)
    end
  | PZfill, [VStr s; w] =>
    match as_int w with
    | Some n => let pad := repeat 48 (Z.to_nat n - length s) in
                Ok (VStr (match s with
                          | c :: r => if Nat.eqb c 45 || Nat.eqb c 43 then c :: pad ++ r else pad ++ s
                          | [] => pad
                          end), h)
    | None => Stuck
    end
  | PJust side, [VStr s; w; VStr [f]] =>
    match as_int w with
    | Some n => let k := Z.to_nat n - length s in
                Ok (VStr (if Nat.eqb side 0 then s ++ repeat f k
                          else if Nat.eqb side 1 then repeat f k ++ s
                          else let left := Nat.div k 2 + (if Nat.odd k && Nat.odd (Z.to_nat n) then 1 else 0) in
                                 repeat f left ++ s ++ repeat f (k - left)), h)
    | None => Stuck
    end
  | PStrMul, [a; b] => bin_op p h Mult a b
  (* exceptions and classes *)
  | PExcArgs, [e] => match exc_args h e with Some a => Ok (VTuple a, h) | None => Stuck end
  | PSetArgs, [e; a] =>
    match e, obj_at h e with
    | VRef l, Some (o, _ :: ws) => Ok (VNone, put h l (o, VTuple (match a with VTuple xs => xs | _ => [a] end) :: ws))
    | _, _ => Stuck
    end
  | PTypeName, [v] => Ok (VStr (type_name p h v), h)
  | PIsInst cs, [v] => Ok (VBool (existsb (fun c => existsb (Nat.eqb c) (class_ids p h v)) cs), h)
  | PIsExc bs, [v] => Ok (VBool (existsb (fun b => existsb (exc_beq b) (exc_mro_of p h v)) bs), h)
  | PTypeIs k, [v] => Ok (VBool (Nat.eqb (kind_of h v) k), h)
  | PFloatOp n, _ =>
    (* a list among the arguments gives its elements (math's vector_norm) *)
    let flat := flat_map (fun v => match v with
                                   | VRef l => match oget h l with Some (OList _, xs) => xs | _ => [v] end
                                   | _ => [v] end) vs in
    match floats_of p flat with Some fs => fl p n fs h | None => Stuck end
  | PBytes, [VStr s] => Ok (VBytes s, h)
  | PBytesOf, [v] =>
    match as_int v, bytes_of h v, items_of h v with
    | Some n, _, _ => if Z.ltb n 0 then err ValueError "negative count" h
                      else if Z.ltb (max_ssize - 33) n then err OverflowError "byte string is too large" h
                      else match rep_error KBytes 1 n h with Some r => r | None => Ok (VBytes (repeat 0 (Z.to_nat n)), h) end
    | None, Some s, _ => Ok (VBytes s, h)
    | None, None, Some xs => match byte_vals xs with
                             | Some s => Ok (VBytes s, h)
                             | None => err ValueError "bytes must be in range(0, 256)" h
                             end
    | None, None, None => not_iterable p h v
    end
  | PByteArrayOf, [v] =>
    match as_int v, bytes_of h v, items_of h v with
    | Some n, _, _ => if Z.ltb n 0 then err ValueError "negative count" h
                      else match rep_error KByteArray 1 n h with Some r => r | None => newv h (OBytes, byte_ints (repeat 0 (Z.to_nat n))) end
    | None, Some s, _ => newv h (OBytes, byte_ints s)
    | None, None, Some xs => match byte_vals xs with
                             | Some s => newv h (OBytes, byte_ints s)
                             | None => err ValueError "byte must be in range(0, 256)" h
                             end
    | None, None, None => not_iterable p h v
    end
  | PCodec n, _ =>
    let texts := fold_right (fun v acc => match acc, v, bytes_of h v with
                                          | Some r, VStr t, _ => Some (t :: r)
                                          | Some r, _, Some t => Some (t :: r)
                                          | _, _, _ => None
                                          end) (Some []) vs in
    match texts with
    | Some ts =>
      let '(code, out) := codec (rt p) n ts in
      match code with
      | 0 => Ok (match n with 1 | 3 => VStr out | _ => VBytes out end, h)
      | 1 => errm UnicodeEncodeError out h
      | 2 => errm UnicodeDecodeError out h
      | 3 => errm LookupError out h
      | 4 => errm ValueError out h
      | _ => Stuck
      end
    | None => Stuck
    end
  | PHash, [v] => match hash_val p depth h v with Some n => Ok (VInt n, h) | None => Stuck end
  | PId, [v] => match v with VRef l => Ok (VInt (Z.of_nat l), h) | _ => Ok (VInt 0, h) end
  | PFormat, [v; VStr spec] =>
    let kind := match v with VStr _ => 0 | VFloat _ => 1 | _ => 2 end in
    let '(code, m) := fmt_check (rt p) spec kind in
    match code with
    | 0 =>
    let r := match v with
             | VStr s => fmt_str (rt p) spec s
             | VFloat f => fmt_float (rt p) spec f
             | _ => match as_int v with
                    | Some n => fmt_int (rt p) spec n
                    | None => None
                    end
             end in
    match r with Some s => Ok (VStr s, h) | None => err ValueError "Invalid format specifier" h end
    | 1 => errm ValueError m h
    | 2 => Exn MemoryError h
    | _ => Stuck
    end
  | _, _ => Stuck
  end.

(** A nan inside containers: CPython compares their items the same object first, so a nan equals
    itself there (and in a set or a dict's keys), which values without identity cannot tell. An
    operation that may compare two nans as items is not modelled: a comparison of two containers
    holding a nan each, a search for an item holding a nan in a collection holding one (a set's
    or a dict's keys included), a sort or min/max over two or more containers holding nans, and
    building a set or dict, or combining two, where two keys hold nans. *)
Fixpoint nan_in (d : nat) (h : heap) (v : value) {struct d} : bool :=
  match d with
  | O => true
  | S d' =>
    match v with
    | VFloat f => negb (PrimFloat.eqb f f)
    | VTuple xs => existsb (nan_in d' h) xs
    | VRef l =>
      match oget h l with
      | Some (OList _, xs) | Some (OSet, xs) | Some (ODict _, xs) | Some (OClass _, xs) => existsb (nan_in d' h) xs
      | _ => false
      end
    | _ => false
    end
  end.

Definition nan_box (h : heap) (v : value) : bool :=
  match v with
  | VTuple _ => nan_in depth h v
  | VRef l => match oget h l with
              | Some (OList _, _) | Some (OSet, _) | Some (ODict _, _) | Some (OClass _, _) => nan_in depth h v
              | _ => false
              end
  | _ => false
  end.

Definition nan_items (h : heap) (c : value) : bool :=
  match items_of h c with Some xs => existsb (nan_in depth h) xs | None => false end.

(** two or more items holding a nan inside a container *)
Definition nan_boxes (h : heap) (c : value) : bool :=
  match items_of h c with Some xs => Nat.leb 2 (length (filter (nan_box h) xs)) | None => false end.

Definition dict_keys_of (h : heap) (v : value) : list value :=
  match v with
  | VRef l => match oget h l with Some (ODict _, xs) => map fst (pairs xs) | _ => match items_of h v with Some xs => xs | None => [] end end
  | _ => match items_of h v with Some xs => xs | None => [] end
  end.

(** [a == b]'s: a dataclass's __eq__ (CPython 3.13 on) is true for the same object and else
    compares the fields with [==], so a nan field is no risk there, only what a field compares
    as items *)
Fixpoint eq_risk (p : program) (d : nat) (h : heap) (a b : value) {struct d} : bool :=
  match d with
  | O => true
  | S d' =>
    match a, b with
    | VRef l, VRef m =>
      match oget h l, oget h m with
      | Some (OClass c, xs), Some (OClass _, ys) =>
        if match meta_of p c with Some k => m_tuple k | None => true end then nan_box h a && nan_box h b else
        negb (Nat.eqb l m) && existsb (fun xy => eq_risk p d' h (fst xy) (snd xy)) (combine xs ys)
      | _, _ => nan_box h a && nan_box h b
      end
    | _, _ => nan_box h a && nan_box h b
    end
  end.

Definition nan_count (h : heap) (xs : list value) : nat := length (filter (nan_in depth h) xs).

Definition is_keyed (h : heap) (v : value) : bool :=
  match v with VRef l => match oget h l with Some (ODict _, _) | Some (OSet, _) => true | _ => false end | _ => false end.

Definition nan_blocked (p : program) (h : heap) (op : prim) (vs : list value) : bool :=
  match op, vs with
  | PCmp (Eq | NotEq), [a; b] => eq_risk p depth h a b
  | PCmp _, [a; b] => nan_box h a && nan_box h b
  | PContains, [x; c] => nan_in depth h x && nan_items h c
  | (PRemove | PIndexOf | PCount), c :: x :: _ => nan_in depth h x && nan_items h c
  | PSort, [_; ks; _] => nan_boxes h ks
  | (PSorted | PMin | PMax | PSort), a :: _ => nan_boxes h a
  | (PMin | PMax), _ => Nat.leb 2 (length (filter (nan_box h) vs))
  | (PSortBy | PMinBy | PMaxBy), ks :: _ => nan_boxes h ks
  (* keys: two holding a nan meet *)
  | PDict, _ => Nat.leb 2 (nan_count h (map fst (pairs vs)))
  | PSet, _ => Nat.leb 2 (nan_count h vs)
  | PSetOf, [a] => match items_of h a with Some xs => Nat.leb 2 (nan_count h xs) | None => false end
  | (PAdd | PSetItem | PSetDefault | PGetItem | PDGet | PDPop | PDelItem | PDiscard | PSRemove), c :: k :: _ =>
    is_keyed h c && nan_in depth h k && nan_items h c
  | (PUpdate | PUnion | PInter | PDiff | PSymDiff | PSubset | PDisjoint), [a; b] =>
    Nat.leb 2 (nan_count h (dict_keys_of h a ++ dict_keys_of h b))
  | PBin _, [a; b] => is_keyed h a && is_keyed h b && Nat.leb 2 (nan_count h (dict_keys_of h a ++ dict_keys_of h b))
  | _, _ => false
  end.

Definition eval_prim (p : program) (op : prim) (vs : list value) (h : heap) : outcome (value * heap) :=
  if nan_blocked p h op vs then Stuck else eval_prim_raw p op vs h.

(** ** What the interpreter's [X] cases use *)

(** The function of method [m] of class [c]. *)
Definition method_of (p : program) (c : nat) (m : nat) : option nat :=
  match meta_of p c with
  | Some k => match find (fun e => Nat.eqb (fst e) m) (m_vt k) with Some (_, f) => Some f | None => None end
  | None => None
  end.

(** The exception a [raise] of the value [v] raises: [None] if it is not an exception object. *)
Definition raise_of (p : program) (h : heap) (v : value) : option exc :=
  match v with
  | VRef l =>
    match oget h l with
    | Some (OExc b, _) => Some (XObj [] b l)
    | Some (OClass c, _) =>
      match meta_of p c with
      | Some m => match m_xbase m with Some b => Some (XObj (m_mro m) b l) | None => None end
      | None => None
      end
    | _ => None
    end
  | _ => None
  end.

(** The exception a handler took, as an object: the one raised, or a new one of its class for
    what the runtime raised. *)
Definition exc_value (x : exc) (h : heap) : value * heap :=
  match x with
  | XObj _ _ l => (VRef l, h)
  | XMsg b m => new_obj h (OExc b, [VTuple (match m with [] => [] | _ => [VStr m] end)])
  | _ => new_obj h (OExc x, [VTuple []])
  end.

(** [str()] / [repr()] of the values that need no method. *)
Definition basic_text (p : program) (r : bool) (v : value) : list nat :=
  match v with
  | VStr s => if r then str_repr p s else s
  | _ => repr_basic p depth v
  end.

Fixpoint kv_texts (ss : list (list nat)) : list (list nat) :=
  match ss with k :: v :: r => (k ++ msg ": " ++ v) :: kv_texts r | _ => [] end.
