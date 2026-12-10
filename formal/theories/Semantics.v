(** * The HIR interpreter

    A definitional interpreter with fuel: it is the dynamic semantics the proofs are about.
    [Timeout] means the fuel ran out; [Stuck] means the program did something no Python
    program of these types can do (adding a [bool] to [None], reading a field of [None],
    calling a missing function): the type-soundness theorem says a well-typed program never
    gets [Stuck].

    Integer arithmetic follows CPython: [//] rounds toward minus infinity and [%] takes the
    divisor's sign, which is what [Z.div] and [Z.modulo] do.

    Objects live in a heap that only grows (the collector is not modelled: an unreachable
    object simply stays).

    An exception carries the heap as it was raised: what ran before it stays done. A statement
    that raises ends with [RRaise], keeping the frame too, which is what a handler and a
    [finally] start from. *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax.
Import ListNotations.

Inductive value : Type :=
| VInt (n : Z)
| VBool (b : bool)
| VNone
| VStr (s : list nat)  (** a [str]: its code points *)
| VRef (l : nat).  (** an object: its place in the heap *)

(** A function's frame: each local's value, or [None] while it is unassigned. *)
Definition store : Type := nat -> option value.

Definition empty_store : store := fun _ => None.

Definition update (st : store) (x : nat) (v : value) : store :=
  fun y => if Nat.eqb y x then Some v else st y.

(** An object: its class and its fields' values. *)
Definition obj : Type := (nat * list value)%type.

(** The objects, what [print] wrote (each call's values, the newest first), and the site each
    object was made at (the escape analysis's key: [Escape.v]). *)
Record heap : Type := mkheap {
  objs : list obj;
  out : list (list value);
  sites : list nat;
}.

Definition empty_heap : heap := mkheap [] [] [].

Definition alloc (h : heap) (o : obj) (s : nat) : heap := mkheap (objs h ++ [o]) (out h) (sites h ++ [s]).

Definition emit (h : heap) (vs : list value) : heap := mkheap (objs h) (vs :: out h) (sites h).

(** How an evaluation ends: a result, an exception (with the heap it left), fuel run out, or
    stuck. *)
Inductive outcome (A : Type) : Type :=
| Ok (a : A)
| Exn (x : exc) (h : heap)
| Timeout
| Stuck.

Arguments Ok {A}.
Arguments Exn {A}.
Arguments Timeout {A}.
Arguments Stuck {A}.

Fixpoint set_nth {A : Type} (l : list A) (i : nat) (a : A) : list A :=
  match l, i with
  | [], _ => []
  | _ :: l', O => a :: l'
  | x :: l', S i' => x :: set_nth l' i' a
  end.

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
  | Timeout => Timeout
  | Stuck => Stuck
  end.

(** In a statement: an expression's exception ends the statement with [RRaise], in frame [st]. *)
Definition bind_s {A : Type} (st : store) (o : outcome A) (k : A -> outcome result)
  : outcome result :=
  match o with
  | Ok a => k a
  | Exn x h => Ok (RRaise x st h)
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
  | VRef _ => None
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
    match nth_error (objs h) l with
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
    match nth_error (objs h) l with
    | Some (c, vs) =>
      if Nat.ltb i (length vs) then Ok (mkheap (set_nth (objs h) l (c, set_nth vs i v)) (out h) (sites h))
      else Stuck
    | None => Stuck
    end
  | _ => Stuck
  end.

Section Interp.

Variable p : program.

Fixpoint eval_expr (fuel : nat) (st : store) (h : heap) (e : expr) {struct fuel}
  : outcome (value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match e with
    | Int n => Ok (VInt n, h)
    | Bool b => Ok (VBool b, h)
    | None_ => Ok (VNone, h)
    | Local x =>
      match st x with
      | Some v => Ok (v, h)
      | None => Exn UnboundLocalError h
      end
    | Arith op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VInt na, VInt nb => let* v := eval_arith h2 op na nb in Ok (v, h2)
      | _, _ => Stuck
      end
    | Neg a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VInt n => Ok (VInt (- n), h1)
      | _ => Stuck
      end
    | Not a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool b => Ok (VBool (negb b), h1)
      | _ => Stuck
      end
    | Compare op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VInt na, VInt nb => Ok (VBool (eval_compare op na nb), h2)
      | _, _ => Stuck
      end
    | And a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool true => eval_expr fuel' st h1 b
      | VBool false => Ok (VBool false, h1)
      | _ => Stuck
      end
    | Or a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VBool true => Ok (VBool true, h1)
      | VBool false => eval_expr fuel' st h1 b
      | _ => Stuck
      end
    | IfExp c a b =>
      let* (vc, h1) := eval_expr fuel' st h c in
      match vc with
      | VBool true => eval_expr fuel' st h1 a
      | VBool false => eval_expr fuel' st h1 b
      | _ => Stuck
      end
    | Call (Func f) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      call fuel' f vs h1
    | Call (Ctor c s) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      match nth_error (classes p) c with
      | Some k =>
        if Nat.eqb (length vs) (length (cfields k)) then Ok (VRef (length (objs h1)), alloc h1 (c, vs) s)
        else Stuck
      | None => Stuck
      end
    | Field o _ i =>
      let* (vo, h1) := eval_expr fuel' st h o in
      let* v := read_field h1 vo i in
      Ok (v, h1)
    | IsNone a is_ =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VNone => Ok (VBool is_, h1)
      | VRef _ => Ok (VBool (negb is_), h1)
      | _ => Stuck
      end
    | NotNone a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VNone => Exn TypeError h1
      | VRef _ => Ok (va, h1)
      | _ => Stuck
      end
    | Str s => Ok (VStr s, h)
    | Concat a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VStr x, VStr y => Ok (VStr (x ++ y), h2)
      | _, _ => Stuck
      end
    | StrCompare op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VStr x, VStr y => Ok (VBool (eval_str_compare op x y), h2)
      | _, _ => Stuck
      end
    | Len a =>
      let* (va, h1) := eval_expr fuel' st h a in
      match va with
      | VStr x => Ok (VInt (Z.of_nat (length x)), h1)
      | _ => Stuck
      end
    | Format parts =>
      let* (vs, h1) := eval_args fuel' st h parts in
      match texts vs with
      | Some ss => Ok (VStr (concat ss), h1)
      | None => Stuck
      end
    end
  end

with eval_args (fuel : nat) (st : store) (h : heap) (es : list expr) {struct fuel}
  : outcome (list value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match es with
    | [] => Ok ([], h)
    | e :: es' =>
      let* (v, h1) := eval_expr fuel' st h e in
      let* (vs, h2) := eval_args fuel' st h1 es' in
      Ok (v :: vs, h2)
    end
  end

with exec_stmt (fuel : nat) (st : store) (h : heap) (s : stmt) {struct fuel} : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match s with
    | Assign x e =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) =>
      Ok (RNormal (update st x v) h1))
    | SetField o _ i e =>
      bind_s st (eval_expr fuel' st h o) (fun '(vo, h1) =>
      bind_s st (eval_expr fuel' st h1 e) (fun '(v, h2) =>
      let* h3 := write_field h2 vo i v in
      Ok (RNormal st h3)))
    | ExprStmt e =>
      bind_s st (eval_expr fuel' st h e) (fun '(_, h1) =>
      Ok (RNormal st h1))
    | If c s1 s2 =>
      bind_s st (eval_expr fuel' st h c) (fun '(vc, h1) =>
      match vc with
      | VBool true => exec_stmts fuel' st h1 s1
      | VBool false => exec_stmts fuel' st h1 s2
      | _ => Stuck
      end)
    | While c body =>
      bind_s st (eval_expr fuel' st h c) (fun '(vc, h1) =>
      match vc with
      | VBool false => Ok (RNormal st h1)
      | VBool true =>
        let* r := exec_stmts fuel' st h1 body in
        match r with
        | RNormal st' h' | RContinue st' h' => exec_stmt fuel' st' h' (While c body)
        | RBreak st' h' => Ok (RNormal st' h')
        | RReturn v st' h' => Ok (RReturn v st' h')
        | RRaise x st' h' => Ok (RRaise x st' h')
        end
      | _ => Stuck
      end)
    | ForRange x a b step body =>
      bind_s st (eval_expr fuel' st h a) (fun '(va, h1) =>
      bind_s st (eval_expr fuel' st h1 b) (fun '(vb, h2) =>
      match va, vb with
      | VInt i, VInt j =>
        if Z.eqb step 0 then Ok (RRaise ValueError st h2)  (** range() arg 3 must not be zero *)
        else if (if Z.ltb 0 step then Z.ltb i j else Z.ltb j i) then
          let* r := exec_stmts fuel' (update st x (VInt i)) h2 body in
          match r with
          | RNormal st' h' | RContinue st' h' =>
            (** the next value: the bounds are values now, so evaluating them again is idle *)
            exec_stmt fuel' st' h' (ForRange x (Int (i + step)) (Int j) step body)
          | RBreak st' h' => Ok (RNormal st' h')
          | RReturn v st' h' => Ok (RReturn v st' h')
          | RRaise x' st' h' => Ok (RRaise x' st' h')
          end
        else Ok (RNormal st h2)
      | _, _ => Stuck
      end))
    | Print args =>
      bind_s st (eval_args fuel' st h args) (fun '(vs, h1) =>
      Ok (RNormal st (emit h1 vs)))
    | Return None => Ok (RReturn VNone st h)
    | Return (Some e) =>
      bind_s st (eval_expr fuel' st h e) (fun '(v, h1) =>
      Ok (RReturn v st h1))
    | Raise x => Ok (RRaise x st h)
    | Try body hs orelse fin =>
      let* r :=
        (let* r0 := exec_stmts fuel' st h body in
         match r0 with
         | RNormal st1 h1 => exec_stmts fuel' st1 h1 orelse
         | RRaise x st1 h1 =>
           match find_handler x hs with
           | Some hb => exec_stmts fuel' st1 h1 hb
           | None => Ok r0
           end
         | _ => Ok r0
         end) in
      let '(st1, h1) := res_state r in
      let* rf := exec_stmts fuel' st1 h1 fin in
      match rf with
      | RNormal st2 h2 => Ok (with_state r st2 h2)  (** the [try]'s own ending goes on *)
      | _ => Ok rf  (** a [finally] that returns, breaks or raises overrides it *)
      end
    | Break => Ok (RBreak st h)
    | Continue => Ok (RContinue st h)
    | Pass => Ok (RNormal st h)
    end
  end

with exec_stmts (fuel : nat) (st : store) (h : heap) (ss : list stmt) {struct fuel}
  : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match ss with
    | [] => Ok (RNormal st h)
    | s :: ss' =>
      let* r := exec_stmt fuel' st h s in
      match r with
      | RNormal st' h' => exec_stmts fuel' st' h' ss'
      | _ => Ok r
      end
    end
  end

with call (fuel : nat) (f : nat) (vs : list value) (h : heap) {struct fuel}
  : outcome (value * heap) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match nth_error (funcs p) f with
    | None => Stuck
    | Some fn =>
      if Nat.eqb (length vs) (length (fparams fn)) then
        let* r := exec_stmts fuel' (bind_args 0 vs empty_store) h (fbody fn) in
        match r with
        | RReturn v _ h' => Ok (v, h')
        | RNormal _ h' => Ok (VNone, h')  (** falling off the end returns None *)
        | RRaise x _ h' => Exn x h'
        | RBreak _ _ | RContinue _ _ => Stuck
        end
      else Stuck
    end
  end.

End Interp.
