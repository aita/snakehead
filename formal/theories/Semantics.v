(** * The HIR interpreter

    A definitional interpreter with fuel: it is the dynamic semantics the proofs are about.
    [Timeout] means the fuel ran out; [Stuck] means the program did something no Python
    program of these types can do (adding a [bool] to [None], reading a field of [None],
    calling a missing function): the type-soundness theorem says a well-typed program never
    gets [Stuck].

    Integer arithmetic follows CPython: [//] rounds toward minus infinity and [%] takes the
    divisor's sign, which is what [Z.div] and [Z.modulo] do.

    Objects live in a heap that only grows (the collector is not modelled: an unreachable
    object simply stays). *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax.
Import ListNotations.

Inductive value : Type :=
| VInt (n : Z)
| VBool (b : bool)
| VNone
| VRef (l : nat).  (** an object: its place in the heap *)

(** The exceptions this slice can raise. *)
Inductive exc : Type :=
| ZeroDivisionError
| UnboundLocalError
| TypeError.  (** a narrowed value found to be None (the HIR's [NotNone]) *)

Inductive outcome (A : Type) : Type :=
| Ok (a : A)
| Raise (e : exc)
| Timeout
| Stuck.

Arguments Ok {A}.
Arguments Raise {A}.
Arguments Timeout {A}.
Arguments Stuck {A}.

(** A function's frame: each local's value, or [None] while it is unassigned. *)
Definition store : Type := nat -> option value.

Definition empty_store : store := fun _ => None.

Definition update (st : store) (x : nat) (v : value) : store :=
  fun y => if Nat.eqb y x then Some v else st y.

(** An object: its class and its fields' values. *)
Definition obj : Type := (nat * list value)%type.

Definition heap : Type := list obj.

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
| RReturn (v : value) (h : heap).

Definition bind {A B : Type} (o : outcome A) (k : A -> outcome B) : outcome B :=
  match o with
  | Ok a => k a
  | Raise e => Raise e
  | Timeout => Timeout
  | Stuck => Stuck
  end.

Notation "'let*' x := o 'in' k" := (bind o (fun x => k))
  (at level 10, x pattern, o at level 100, k at level 200).

Definition eval_arith (op : binop) (a b : Z) : outcome value :=
  match op with
  | Add => Ok (VInt (a + b))
  | Sub => Ok (VInt (a - b))
  | Mult => Ok (VInt (a * b))
  | FloorDiv => if Z.eqb b 0 then Raise ZeroDivisionError else Ok (VInt (Z.div a b))
  | Mod => if Z.eqb b 0 then Raise ZeroDivisionError else Ok (VInt (Z.modulo a b))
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

(** A new frame: the arguments bound to the parameters [0 .. n-1]. *)
Fixpoint bind_args (i : nat) (vs : list value) (st : store) : store :=
  match vs with
  | [] => st
  | v :: vs' => bind_args (S i) vs' (update st i v)
  end.

Definition read_field (h : heap) (o : value) (i : nat) : outcome value :=
  match o with
  | VRef l =>
    match nth_error h l with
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
    match nth_error h l with
    | Some (c, vs) =>
      if Nat.ltb i (length vs) then Ok (set_nth h l (c, set_nth vs i v)) else Stuck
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
      | None => Raise UnboundLocalError
      end
    | Arith op a b =>
      let* (va, h1) := eval_expr fuel' st h a in
      let* (vb, h2) := eval_expr fuel' st h1 b in
      match va, vb with
      | VInt na, VInt nb => let* v := eval_arith op na nb in Ok (v, h2)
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
    | Call (Ctor c) args =>
      let* (vs, h1) := eval_args fuel' st h args in
      match nth_error (classes p) c with
      | Some k =>
        if Nat.eqb (length vs) (length (cfields k)) then Ok (VRef (length h1), h1 ++ [(c, vs)])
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
      | VNone => Raise TypeError
      | VRef _ => Ok (va, h1)
      | _ => Stuck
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
      let* (v, h1) := eval_expr fuel' st h e in
      Ok (RNormal (update st x v) h1)
    | SetField o _ i e =>
      let* (vo, h1) := eval_expr fuel' st h o in
      let* (v, h2) := eval_expr fuel' st h1 e in
      let* h3 := write_field h2 vo i v in
      Ok (RNormal st h3)
    | ExprStmt e =>
      let* (_, h1) := eval_expr fuel' st h e in
      Ok (RNormal st h1)
    | If c s1 s2 =>
      let* (vc, h1) := eval_expr fuel' st h c in
      match vc with
      | VBool true => exec_stmts fuel' st h1 s1
      | VBool false => exec_stmts fuel' st h1 s2
      | _ => Stuck
      end
    | While c body =>
      let* (vc, h1) := eval_expr fuel' st h c in
      match vc with
      | VBool false => Ok (RNormal st h1)
      | VBool true =>
        let* r := exec_stmts fuel' st h1 body in
        match r with
        | RNormal st' h' | RContinue st' h' => exec_stmt fuel' st' h' (While c body)
        | RBreak st' h' => Ok (RNormal st' h')
        | RReturn v h' => Ok (RReturn v h')
        end
      | _ => Stuck
      end
    | Return None => Ok (RReturn VNone h)
    | Return (Some e) =>
      let* (v, h1) := eval_expr fuel' st h e in
      Ok (RReturn v h1)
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
        | RReturn v h' => Ok (v, h')
        | RNormal _ h' => Ok (VNone, h')  (** falling off the end returns None *)
        | RBreak _ _ | RContinue _ _ => Stuck
        end
      else Stuck
    end
  end.

End Interp.
