(** * The HIR interpreter

    A definitional interpreter with fuel: it is the dynamic semantics the proofs are about.
    [Timeout] means the fuel ran out; [Stuck] means the program did something no Python
    program of these types can do (adding a [bool] to [None], calling a missing function):
    the type-soundness theorem says a well-typed program never gets [Stuck].

    Integer arithmetic follows CPython: [//] rounds toward minus infinity and [%] takes the
    divisor's sign, which is what [Z.div] and [Z.modulo] do. *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax.
Import ListNotations.

Inductive value : Type :=
| VInt (n : Z)
| VBool (b : bool)
| VNone.

(** The exceptions this slice can raise. *)
Inductive exc : Type :=
| ZeroDivisionError
| UnboundLocalError.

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

(** How a statement ends. *)
Inductive result : Type :=
| RNormal (st : store)
| RBreak (st : store)
| RContinue (st : store)
| RReturn (v : value).

Definition bind {A B : Type} (o : outcome A) (k : A -> outcome B) : outcome B :=
  match o with
  | Ok a => k a
  | Raise e => Raise e
  | Timeout => Timeout
  | Stuck => Stuck
  end.

Notation "'let*' x := o 'in' k" := (bind o (fun x => k))
  (at level 10, x name, o at level 100, k at level 200).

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

Section Interp.

Variable p : program.

Fixpoint eval_expr (fuel : nat) (st : store) (e : expr) {struct fuel} : outcome value :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match e with
    | Int n => Ok (VInt n)
    | Bool b => Ok (VBool b)
    | None_ => Ok VNone
    | Local x =>
      match st x with
      | Some v => Ok v
      | None => Raise UnboundLocalError
      end
    | Arith op a b =>
      let* va := eval_expr fuel' st a in
      let* vb := eval_expr fuel' st b in
      match va, vb with
      | VInt na, VInt nb => eval_arith op na nb
      | _, _ => Stuck
      end
    | Neg a =>
      let* va := eval_expr fuel' st a in
      match va with
      | VInt n => Ok (VInt (- n))
      | _ => Stuck
      end
    | Not a =>
      let* va := eval_expr fuel' st a in
      match va with
      | VBool b => Ok (VBool (negb b))
      | _ => Stuck
      end
    | Compare op a b =>
      let* va := eval_expr fuel' st a in
      let* vb := eval_expr fuel' st b in
      match va, vb with
      | VInt na, VInt nb => Ok (VBool (eval_compare op na nb))
      | _, _ => Stuck
      end
    | And a b =>
      let* va := eval_expr fuel' st a in
      match va with
      | VBool true => eval_expr fuel' st b
      | VBool false => Ok (VBool false)
      | _ => Stuck
      end
    | Or a b =>
      let* va := eval_expr fuel' st a in
      match va with
      | VBool true => Ok (VBool true)
      | VBool false => eval_expr fuel' st b
      | _ => Stuck
      end
    | IfExp c a b =>
      let* vc := eval_expr fuel' st c in
      match vc with
      | VBool true => eval_expr fuel' st a
      | VBool false => eval_expr fuel' st b
      | _ => Stuck
      end
    | Call f args =>
      let* vs := eval_args fuel' st args in
      call fuel' f vs
    end
  end

with eval_args (fuel : nat) (st : store) (es : list expr) {struct fuel} : outcome (list value) :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match es with
    | [] => Ok []
    | e :: es' =>
      let* v := eval_expr fuel' st e in
      let* vs := eval_args fuel' st es' in
      Ok (v :: vs)
    end
  end

with exec_stmt (fuel : nat) (st : store) (s : stmt) {struct fuel} : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match s with
    | Assign x e =>
      let* v := eval_expr fuel' st e in
      Ok (RNormal (update st x v))
    | ExprStmt e =>
      let* _ := eval_expr fuel' st e in
      Ok (RNormal st)
    | If c s1 s2 =>
      let* vc := eval_expr fuel' st c in
      match vc with
      | VBool true => exec_stmts fuel' st s1
      | VBool false => exec_stmts fuel' st s2
      | _ => Stuck
      end
    | While c body =>
      let* vc := eval_expr fuel' st c in
      match vc with
      | VBool false => Ok (RNormal st)
      | VBool true =>
        let* r := exec_stmts fuel' st body in
        match r with
        | RNormal st' | RContinue st' => exec_stmt fuel' st' (While c body)
        | RBreak st' => Ok (RNormal st')
        | RReturn v => Ok (RReturn v)
        end
      | _ => Stuck
      end
    | Return None => Ok (RReturn VNone)
    | Return (Some e) =>
      let* v := eval_expr fuel' st e in
      Ok (RReturn v)
    | Break => Ok (RBreak st)
    | Continue => Ok (RContinue st)
    | Pass => Ok (RNormal st)
    end
  end

with exec_stmts (fuel : nat) (st : store) (ss : list stmt) {struct fuel} : outcome result :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match ss with
    | [] => Ok (RNormal st)
    | s :: ss' =>
      let* r := exec_stmt fuel' st s in
      match r with
      | RNormal st' => exec_stmts fuel' st' ss'
      | _ => Ok r
      end
    end
  end

with call (fuel : nat) (f : nat) (vs : list value) {struct fuel} : outcome value :=
  match fuel with
  | O => Timeout
  | S fuel' =>
    match nth_error p f with
    | None => Stuck
    | Some fn =>
      if Nat.eqb (length vs) (length (fparams fn)) then
        let* r := exec_stmts fuel' (bind_args 0 vs empty_store) (fbody fn) in
        match r with
        | RReturn v => Ok v
        | RNormal _ => Ok VNone  (** falling off the end returns None *)
        | RBreak _ | RContinue _ => Stuck
        end
      else Stuck
    end
  end.

End Interp.
