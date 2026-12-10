(** * The core HIR

    A slice of the compiler's HIR ([compiler/lib/hir/hir.ml]): the constructors keep the HIR's
    names where they exist. Locals are numbered (the HIR's [vid]); a function's locals are its
    parameters followed by its other locals; functions and classes are numbered in the program.

    Classes here are plain records of fields, built by a constructor that takes the fields in
    order (a dataclass's generated [__init__]); no inheritance or methods yet.

    Exceptions are the built-in classes below, raised by [raise] and by the operations that fail,
    and caught by [try] (its handlers, [else] and [finally], as the HIR's [Try]). A handler does
    not bind the exception ([except E as e]) and there is no bare re-raise yet.

    Strings are values (Python's [str] is immutable): literals, [+], comparisons, [len()] and
    f-strings of the values above. Lists are objects of the heap: literals, reading and storing
    an element, [append], [len()] and [for] over one.

    Not yet modelled: floats, methods of [str], fixed-width types, inheritance and methods, unions,
    user-defined exception classes, generators, closures. *)

From Stdlib Require Import ZArith List.
Import ListNotations.

#[local] Set Warnings "-register-all".

(** Types: [TInt] is Python's [int] (unbounded), [TBool], [TNone], [TStr], an instance of a class,
    and [C | None] ([TOptional]: as in the HIR, only of a class). *)
Inductive ty : Type :=
| TInt
| TBool
| TNone
| TStr  (** [str]: a sequence of code points *)
| TClass (c : nat)
| TOptional (c : nat)
| TList (t : ty).  (** [list[t]]: a mutable object of the heap *)

(** The built-in exception classes this slice raises and catches. *)
Inductive exc : Type :=
| BaseException
| Exception
| ArithmeticError
| ZeroDivisionError
| NameError
| UnboundLocalError
| TypeError
| ValueError
| LookupError
| IndexError.

Scheme Equality for exc.

(** A class and its bases, as CPython's [__mro__]. *)
Definition exc_mro (x : exc) : list exc :=
  match x with
  | BaseException => [BaseException]
  | Exception => [Exception; BaseException]
  | ArithmeticError => [ArithmeticError; Exception; BaseException]
  | ZeroDivisionError => [ZeroDivisionError; ArithmeticError; Exception; BaseException]
  | NameError => [NameError; Exception; BaseException]
  | UnboundLocalError => [UnboundLocalError; NameError; Exception; BaseException]
  | TypeError => [TypeError; Exception; BaseException]
  | ValueError => [ValueError; Exception; BaseException]
  | LookupError => [LookupError; Exception; BaseException]
  | IndexError => [IndexError; LookupError; Exception; BaseException]
  end.

(** What a call calls: a module function, or a class's constructor. *)
Inductive callee : Type :=
| Func (f : nat)
| Ctor (c : nat) (site : nat).  (** the allocation site ([Hir.Ctor]'s id): the escape analysis's key *)

(** [Syntax.Ast.binop], the operators an [int] takes here. *)
Inductive binop : Type :=
| Add
| Sub
| Mult
| FloorDiv
| Mod
| Pow  (** a negative exponent: [ValueError] ([ZeroDivisionError] for 0), as the runtime does *)
| LShift
| RShift  (** a negative count: [ValueError] *)
| BitAnd
| BitOr
| BitXor.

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
| NotNone (a : expr)  (** a [C | None] read as a [C]: None raises (TypeError) *)
| Str (s : list nat)  (** a [str] literal: its code points *)
| Concat (a b : expr)  (** [str + str] *)
| StrCompare (op : cmpop) (a b : expr)  (** two [str]s, by code point *)
| Len (a : expr)  (** [len()] of a [str] or a list *)
| Format (parts : list expr)
    (** an f-string (and [str(x)]): the parts' texts joined, each an [int], a [bool], [None]
        or a [str] (a literal part is a [Str]) *)
| ListLit (t : ty) (es : list expr)  (** a new [list[t]] of the values *)
| Index (l i : expr)  (** [l[i]] of a list: a negative [i] counts from the end *)
| Append (l x : expr)  (** [l.append(x)]: [None] *)
| Global (g : nat).  (** a module variable: [NameError] before it is assigned *)

Inductive stmt : Type :=
| Assign (x : nat) (e : expr)
| SetField (o : expr) (c : nat) (i : nat) (e : expr)
| ExprStmt (e : expr)
| If (c : expr) (s1 s2 : list stmt)
| While (c : expr) (body : list stmt)
| ForRange (x : nat) (a b : expr) (step : Z) (body : list stmt)
    (** [for x in range(a, b, step)]: [a] and [b] evaluated once, [x] assigned each value *)
| SetIndex (l i e : expr)  (** [l[i] = e]: [e] evaluated first, as CPython does *)
| ListLoop (x tmp k : nat) (body : list stmt)
    (** the loop of [for x in l]: the list in the local [tmp], the next position in the local
        [k] (the bridge assigns both first). Each iteration, while [k] is a position of the list
        as it is now, [x] is assigned its element and [k] the next position: CPython's list
        iterator *)
| SetGlobal (g : nat) (e : expr)  (** a module variable assigned *)
| Print (args : list expr)  (** [print(args)] of [int], [bool], [None] and [str] values *)
| Return (e : option expr)
| Raise (x : exc)  (** a new exception of a built-in class *)
| Try (body : list stmt) (handlers : list (list exc * list stmt)) (orelse fin : list stmt)
    (** a handler: the classes it catches (a bare [except] catches [BaseException]), its body *)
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
