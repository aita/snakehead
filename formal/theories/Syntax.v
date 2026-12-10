(** * The core HIR

    A first slice of the compiler's HIR ([compiler/lib/hir/hir.ml]): the constructors keep the
    HIR's names where they exist. Locals are numbered (the HIR's [vid]); a function's locals are
    its parameters followed by its other locals; functions are numbered in the program.

    Not yet modelled: floats, strings, fixed-width types, classes and fields, [T | None] and
    narrowing, unions, exceptions raised and caught by the program, generators, closures. *)

From Stdlib Require Import ZArith List.
Import ListNotations.

#[local] Set Warnings "-register-all".

(** Types: [TInt] is Python's [int] (unbounded), [TBool], [TNone]. *)
Inductive ty : Type :=
| TInt
| TBool
| TNone.

(** [Syntax.Ast.binop], the operators an [int] takes here. *)
Inductive binop : Type :=
| Add
| Sub
| Mult
| FloorDiv
| Mod.

(** [Syntax.Ast.cmpop] on two [int]s. *)
Inductive cmpop : Type :=
| Eq
| NotEq
| Lt
| LtE
| Gt
| GtE.

Inductive expr : Type :=
| Int (n : Z)
| Bool (b : bool)
| None_
| Local (x : nat)
| Arith (op : binop) (a b : expr)  (** [int] operands *)
| Neg (a : expr)
| Not (a : expr)  (** a [bool] operand: the checker made other conditions explicit (Truth) *)
| Compare (op : cmpop) (a b : expr)  (** [int] operands *)
| And (a b : expr)  (** [bool] operands, short-circuit *)
| Or (a b : expr)
| IfExp (c a b : expr)
| Call (f : nat) (args : list expr).  (** a module function, arguments in parameter order *)

Inductive stmt : Type :=
| Assign (x : nat) (e : expr)
| ExprStmt (e : expr)
| If (c : expr) (s1 s2 : list stmt)
| While (c : expr) (body : list stmt)
| Return (e : option expr)
| Break
| Continue
| Pass.

Record func : Type := {
  fparams : list ty;
  fextra : list ty;  (** the locals after the parameters *)
  fret : ty;
  fbody : list stmt;
}.

Definition flocals (f : func) : list ty := fparams f ++ fextra f.

Definition program : Type := list func.
