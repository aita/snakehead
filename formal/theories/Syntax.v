(** * The core HIR

    A slice of the compiler's HIR ([compiler/lib/hir/hir.ml]): the constructors keep the HIR's
    names where they exist. Locals are numbered (the HIR's [vid]); a function's locals are its
    parameters followed by its other locals; functions and classes are numbered in the program.

    Classes here are plain records of fields, built by a constructor that takes the fields in
    order (a dataclass's generated [__init__]); no inheritance or methods yet.

    Not yet modelled: floats, strings, fixed-width types, inheritance and methods, narrowing of
    locals, unions, exceptions raised and caught by the program, generators, closures. *)

From Stdlib Require Import ZArith List.
Import ListNotations.

#[local] Set Warnings "-register-all".

(** Types: [TInt] is Python's [int] (unbounded), [TBool], [TNone], an instance of a class,
    and [C | None] ([TOptional]: as in the HIR, only of a class). *)
Inductive ty : Type :=
| TInt
| TBool
| TNone
| TClass (c : nat)
| TOptional (c : nat).

(** What a call calls: a module function, or a class's constructor. *)
Inductive callee : Type :=
| Func (f : nat)
| Ctor (c : nat).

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
| Call (f : callee) (args : list expr)  (** arguments in parameter order *)
| Field (o : expr) (c : nat) (i : nat)  (** field [i] of an object of class [c] *)
| IsNone (a : expr) (is_ : bool)  (** [a is None] ([true]) / [a is not None] ([false]) *)
| NotNone (a : expr).  (** a [C | None] read as a [C]: None raises (TypeError) *)

Inductive stmt : Type :=
| Assign (x : nat) (e : expr)
| SetField (o : expr) (c : nat) (i : nat) (e : expr)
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

Record cls : Type := {
  cfields : list ty;
}.

Record program : Type := {
  classes : list cls;
  funcs : list func;
}.
