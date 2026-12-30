(* SPDX-License-Identifier: MIT *)
(** * The core HIR

    A slice of the compiler's HIR ([compiler/ocaml/src/hir/hir.ml]): the constructors keep the HIR's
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

From Stdlib Require Import ZArith List Bool PrimFloat.
Import ListNotations.

#[local] Set Warnings "-register-all".

(** Types: [TInt] is Python's [int] (unbounded), [TBool], [TNone], [TStr], an instance of a class,
    and [C | None] ([TOptional]: as in the HIR, only of a class). *)
Inductive ty : Type :=
| TInt
| TBool
| TNone
| TStr  (** [str]: a sequence of code points *)
| TFloat  (** [float]: an IEEE 754 binary64 *)
| TClass (c : nat)
| TOptional (c : nat)
| TList (t : ty)  (** [list[t]]: a mutable object of the heap *)
| TTuple (ts : list ty)  (** [tuple[t1, ..., tn]]: a value *)
| TUnion (ts : list ty)  (** [t1 | ... | tn]: a value of one of them *)
| TAny  (** [Any]: a value of any type, read as one only after a test *)
| TDict (kt vt : ty)  (** [dict[kt, vt]]: a mutable object of the heap *)
| TParam (i : nat).  (** a type parameter (a generic function's, or a [Protocol] parameter's): any value, used only as itself *)

(** An exception's class. [XB n]: the built-in class [n] (CPython 3.14's hierarchy without the
    groups, numbered as the compiler's [Exceptions.classes]: [builtin_bases] gives each one's
    bases, nearest first). [XUser c]: the user class [c], as an [except] clause names it.
    [XObj ms b l]: an exception object at [l] of a user class whose own classes (itself first)
    are [ms] and whose nearest built-in base is [b], or of a built-in one ([ms] empty).
    [XMsg b m]: a built-in exception the runtime raised with the message [m].
    [XClass ms b]: any object of the user class whose own classes (itself first) are [ms] and whose
    built-in base is [b], or of one below it: what a raise set says of a user class. *)
Inductive exc : Type :=
| XB (b : nat)
| XUser (c : nat)
| XObj (ms : list nat) (b : exc) (l : nat)
| XMsg (b : exc) (m : list nat)
| XClass (ms : list nat) (b : exc).

Definition builtin_bases : list (list nat) := [
  []  (* 0 BaseException *);
  [0]  (* 1 Exception *);
  [0]  (* 2 GeneratorExit *);
  [1; 0]  (* 3 StopIteration *);
  [0]  (* 4 KeyboardInterrupt *);
  [0]  (* 5 SystemExit *);
  [1; 0]  (* 6 ArithmeticError *);
  [6; 1; 0]  (* 7 FloatingPointError *);
  [6; 1; 0]  (* 8 OverflowError *);
  [6; 1; 0]  (* 9 ZeroDivisionError *);
  [1; 0]  (* 10 AssertionError *);
  [1; 0]  (* 11 AttributeError *);
  [1; 0]  (* 12 BufferError *);
  [1; 0]  (* 13 EOFError *);
  [1; 0]  (* 14 ImportError *);
  [14; 1; 0]  (* 15 ModuleNotFoundError *);
  [1; 0]  (* 16 LookupError *);
  [16; 1; 0]  (* 17 IndexError *);
  [16; 1; 0]  (* 18 KeyError *);
  [1; 0]  (* 19 MemoryError *);
  [1; 0]  (* 20 NameError *);
  [20; 1; 0]  (* 21 UnboundLocalError *);
  [1; 0]  (* 22 OSError *);
  [22; 1; 0]  (* 23 BlockingIOError *);
  [22; 1; 0]  (* 24 ChildProcessError *);
  [22; 1; 0]  (* 25 ConnectionError *);
  [25; 22; 1; 0]  (* 26 BrokenPipeError *);
  [25; 22; 1; 0]  (* 27 ConnectionAbortedError *);
  [25; 22; 1; 0]  (* 28 ConnectionRefusedError *);
  [25; 22; 1; 0]  (* 29 ConnectionResetError *);
  [22; 1; 0]  (* 30 FileExistsError *);
  [22; 1; 0]  (* 31 FileNotFoundError *);
  [22; 1; 0]  (* 32 InterruptedError *);
  [22; 1; 0]  (* 33 IsADirectoryError *);
  [22; 1; 0]  (* 34 NotADirectoryError *);
  [22; 1; 0]  (* 35 PermissionError *);
  [22; 1; 0]  (* 36 ProcessLookupError *);
  [22; 1; 0]  (* 37 TimeoutError *);
  [1; 0]  (* 38 ReferenceError *);
  [1; 0]  (* 39 RuntimeError *);
  [39; 1; 0]  (* 40 NotImplementedError *);
  [39; 1; 0]  (* 41 PythonFinalizationError *);
  [39; 1; 0]  (* 42 RecursionError *);
  [1; 0]  (* 43 StopAsyncIteration *);
  [1; 0]  (* 44 SyntaxError *);
  [44; 1; 0]  (* 45 IndentationError *);
  [45; 44; 1; 0]  (* 46 TabError *);
  [1; 0]  (* 47 SystemError *);
  [1; 0]  (* 48 TypeError *);
  [1; 0]  (* 49 ValueError *);
  [49; 1; 0]  (* 50 UnicodeError *);
  [50; 49; 1; 0]  (* 51 UnicodeDecodeError *);
  [50; 49; 1; 0]  (* 52 UnicodeEncodeError *);
  [50; 49; 1; 0]  (* 53 UnicodeTranslateError *);
  [1; 0]  (* 54 Warning *);
  [54; 1; 0]  (* 55 BytesWarning *);
  [54; 1; 0]  (* 56 DeprecationWarning *);
  [54; 1; 0]  (* 57 EncodingWarning *);
  [54; 1; 0]  (* 58 FutureWarning *);
  [54; 1; 0]  (* 59 ImportWarning *);
  [54; 1; 0]  (* 60 PendingDeprecationWarning *);
  [54; 1; 0]  (* 61 ResourceWarning *);
  [54; 1; 0]  (* 62 RuntimeWarning *);
  [54; 1; 0]  (* 63 SyntaxWarning *);
  [54; 1; 0]  (* 64 UnicodeWarning *);
  [54; 1; 0]  (* 65 UserWarning *);
  [11; 1; 0]  (* 66 FrozenInstanceError (dataclasses') *)
].
Abbreviation BaseException := (XB 0).
Abbreviation Exception := (XB 1).
Abbreviation GeneratorExit := (XB 2).
Abbreviation StopIteration := (XB 3).
Abbreviation KeyboardInterrupt := (XB 4).
Abbreviation SystemExit := (XB 5).
Abbreviation ArithmeticError := (XB 6).
Abbreviation FloatingPointError := (XB 7).
Abbreviation OverflowError := (XB 8).
Abbreviation ZeroDivisionError := (XB 9).
Abbreviation AssertionError := (XB 10).
Abbreviation AttributeError := (XB 11).
Abbreviation BufferError := (XB 12).
Abbreviation EOFError := (XB 13).
Abbreviation ImportError := (XB 14).
Abbreviation ModuleNotFoundError := (XB 15).
Abbreviation LookupError := (XB 16).
Abbreviation IndexError := (XB 17).
Abbreviation KeyError := (XB 18).
Abbreviation MemoryError := (XB 19).
Abbreviation NameError := (XB 20).
Abbreviation UnboundLocalError := (XB 21).
Abbreviation OSError := (XB 22).
Abbreviation BlockingIOError := (XB 23).
Abbreviation ChildProcessError := (XB 24).
Abbreviation ConnectionError := (XB 25).
Abbreviation BrokenPipeError := (XB 26).
Abbreviation ConnectionAbortedError := (XB 27).
Abbreviation ConnectionRefusedError := (XB 28).
Abbreviation ConnectionResetError := (XB 29).
Abbreviation FileExistsError := (XB 30).
Abbreviation FileNotFoundError := (XB 31).
Abbreviation InterruptedError := (XB 32).
Abbreviation IsADirectoryError := (XB 33).
Abbreviation NotADirectoryError := (XB 34).
Abbreviation PermissionError := (XB 35).
Abbreviation ProcessLookupError := (XB 36).
Abbreviation TimeoutError := (XB 37).
Abbreviation ReferenceError := (XB 38).
Abbreviation RuntimeError := (XB 39).
Abbreviation NotImplementedError := (XB 40).
Abbreviation PythonFinalizationError := (XB 41).
Abbreviation RecursionError := (XB 42).
Abbreviation StopAsyncIteration := (XB 43).
Abbreviation SyntaxError := (XB 44).
Abbreviation IndentationError := (XB 45).
Abbreviation TabError := (XB 46).
Abbreviation SystemError := (XB 47).
Abbreviation TypeError := (XB 48).
Abbreviation ValueError := (XB 49).
Abbreviation UnicodeError := (XB 50).
Abbreviation UnicodeDecodeError := (XB 51).
Abbreviation UnicodeEncodeError := (XB 52).
Abbreviation UnicodeTranslateError := (XB 53).
Abbreviation Warning := (XB 54).
Abbreviation BytesWarning := (XB 55).
Abbreviation DeprecationWarning := (XB 56).
Abbreviation EncodingWarning := (XB 57).
Abbreviation FutureWarning := (XB 58).
Abbreviation ImportWarning := (XB 59).
Abbreviation PendingDeprecationWarning := (XB 60).
Abbreviation ResourceWarning := (XB 61).
Abbreviation RuntimeWarning := (XB 62).
Abbreviation SyntaxWarning := (XB 63).
Abbreviation UnicodeWarning := (XB 64).
Abbreviation UserWarning := (XB 65).


Fixpoint nats_beq (a b : list nat) : bool :=
  match a, b with
  | [], [] => true
  | x :: a', y :: b' => Nat.eqb x y && nats_beq a' b'
  | _, _ => false
  end.

Fixpoint exc_beq (x y : exc) : bool :=
  match x, y with
  | XB a, XB b => Nat.eqb a b
  | XUser a, XUser b => Nat.eqb a b
  | XObj ms b l, XObj ms' b' l' => nats_beq ms ms' && exc_beq b b' && Nat.eqb l l'
  | XMsg b m, XMsg b' m' => exc_beq b b' && nats_beq m m'
  | XClass ms b, XClass ms' b' => nats_beq ms ms' && exc_beq b b'
  | _, _ => false
  end.

(** A built-in class and its bases. *)
Definition builtin_mro (n : nat) : list exc :=
  match nth_error builtin_bases n with
  | Some bs => XB n :: map XB bs
  | None => [XB n; BaseException]
  end.

(** The user classes [ms], each as a raise set and as a clause names it, then [l]. *)
Fixpoint user_mro (ms : list nat) (b : exc) (l : list exc) : list exc :=
  match ms with
  | [] => l
  | c :: ms' => XClass ms b :: XUser c :: user_mro ms' b l
  end.

(** A class and its bases, as CPython's [__mro__]. *)
Fixpoint exc_mro (x : exc) : list exc :=
  match x with
  | XB n => builtin_mro n
  | XUser c => [XUser c; BaseException]
  | XObj ms b l => XObj ms b l :: user_mro ms b (exc_mro b)
  | XMsg b m => XMsg b m :: exc_mro b
  | XClass ms b => XClass ms b :: user_mro ms b (exc_mro b)
  end.

(** What a call calls: a module function, or a class's constructor. *)
Inductive callee : Type :=
| Func (f : nat)
| Ctor (c : nat) (site : nat)  (** the allocation site ([Hir.Ctor]'s id): the escape analysis's key *)
| Virt (tbl : list (nat * nat)) (ret : ty).
    (** a virtual call: the function [tbl] gives the class of the first argument's object (the
        receiver's); [ret] the type the call gives (the overridden method's) *)

(** The function a virtual call's table gives class [c]. *)
Definition vlookup (tbl : list (nat * nat)) (c : nat) : option nat :=
  option_map snd (find (fun p => Nat.eqb (fst p) c) tbl).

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

(** The runtime's operations on values only the interpreter takes (see [Prims]). *)
Inductive prim : Type :=
(* making values *)
| PTuple | PList | PDict | PSet
(* items *)
| PGetItem | PSetItem | PDelItem | PLen | PContains | PSlice | PSetSlice | PDelSlice
(* operators: on ints, floats, strs, lists and tuples, as CPython's *)
| PBin (op : binop) | PTrueDiv | PCmp (op : cmpop) | PNeg | PNot | PTruth | PInvert | PIs
(* conversions *)
| PToFloat | PIntOf | PFloatOf | PChr | POrd | PBoolOf | PHex | PBin2 | POct
(* iteration and reductions *)
| PListOf | PTupleOf | PSetOf | PSorted | PSortBy | PReversed | PRange | PEnumerate | PZip
| PSum | PMin | PMax | PMinBy | PMaxBy | PAbs | PAny | PAll | PDivmod | PRound
(* list methods *)
| PAppend | PPop | PInsert | PExtend | PRemove | PIndexOf | PCount | PClear | PCopy
| PReverse | PSort
(* dict and set methods *)
| PKeys | PValues | PItems | PDGet | PDPop | PSetDefault | PUpdate | PPopItem | PDictMeta | PDictEntry
| PAdd | PDiscard | PSRemove | PUnion | PInter | PDiff | PSymDiff | PSubset | PDisjoint
(* str methods: those that need Unicode's tables go to the runtime ([PStrOp]) *)
| PJoin | PSplit | PRSplit | PStrip | PReplace | PFind | PStartsWith | PEndsWith | PSplitLines
| PStrOp (n : nat) | PPartition | PZfill | PJust (side : nat) | PStrMul
(* exceptions and classes *)
| PExcArgs | PTypeName | PFatal | PIsInst (cs : list nat) | PIsExc (bs : list exc) | PTypeIs (k : nat)
| PSetArgs
(* floats: the runtime's operations by number *)
| PFloatOp (n : nat)
| PHash | PId | PFormat
(* bytes: a literal (a str of code points below 256), bytes(x), bytearray(x), and the runtime's
   codecs by number (0 encode, 1 decode, 2 fromhex, 3 hex) *)
| PBytes | PBytesOf | PByteArrayOf | PCodec (n : nat).

(** A value's kind: what a run-time test of it (`is None`, [isinstance]) can tell apart. *)
Inductive kind : Type := VKInt | VKBool | VKNone | VKStr | VKFloat | VKTuple | VKRef | VKOther.

Definition kind_eqb (a b : kind) : bool :=
  match a, b with
  | VKInt, VKInt | VKBool, VKBool | VKNone, VKNone | VKStr, VKStr | VKFloat, VKFloat | VKTuple, VKTuple
  | VKRef, VKRef | VKOther, VKOther => true
  | _, _ => false
  end.

Lemma kind_eqb_eq a b : kind_eqb a b = true <-> a = b.
Proof. destruct a, b; simpl; split; congruence. Qed.

(** What only the interpreter runs ([X]): each takes its arguments' values. *)
Inductive xop : Type :=
| XFloat (f : float)  (** a float literal *)
| XTuple  (** a tuple of the arguments: the typed slice's tuple literal *)
| XTupleGet (i : nat)  (** item [i] of a tuple of more than [i] items *)
| XIsKind (k : kind)  (** whether the argument is of kind [k]: an [isinstance] of a union *)
| XAnyGet (k : kind)  (** an [Any] read as the type of kind [k]: TypeError when it holds another *)
| XDictNew (kt vt : ty)  (** a dict display: its keys and values, alternating *)
| XDictGet  (** [d[k]]: KeyError when [k] is not a key *)
| XDictSet  (** [d[k] = v] *)
| XDictHas  (** [k in d] *)
| XDictLen  (** [len(d)] *)
| XDictKeys  (** [list(d)]: a new list of the keys, in order *)
| XPrim (op : prim)  (** a runtime operation (Prims) *)
| XInvoke (m : nat)  (** method [m] of the first argument's class: virtual dispatch *)
| XCurExc  (** the exception the handler entered took, as an object *)
| XFn (f : nat)  (** a function value: function [f] with the arguments' values captured first *)
| XCallV  (** a call of the first argument, a function value, with the others *)
| XShow (repr : bool)  (** [str()] / [repr()] of a value, a class's [__str__] / [__repr__] included *)
| XRaise  (** raise the argument, an exception object: its class's [exc] *)
| XExc (b : exc)  (** a new exception object of the built-in class [b], the arguments its [args] *)
| XOpaque (t : ty) (ts : list ty) (rs : list exc) (bs : list bool).
    (** a construct the checker does not look into (a generator call, a built-in, a method that
        may be overridden): its arguments (of types [ts]) evaluated, then any value of type [t]
        or any exception [rs] covers; argument [i] lent ([nth i bs]) or free to escape. What it
        does is the semantics' parameter [opq], which the theorems take with only these
        constraints. *)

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
| Global (g : nat)  (** a module variable: [NameError] before it is assigned *)
| X (op : xop) (args : list expr).  (** what only the interpreter runs (Prims) *)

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

(** The runtime's operations the interpreter takes as given: the bridge supplies OCaml ones.
    The theorems hold whatever they do. *)
Record runtime : Type := {
  float_repr : float -> list nat;  (** [repr()] of a float, as CPython writes it *)
  float_of_z : Z -> float;  (** an [int] as a float, rounded to the nearest *)
  float_parse : list nat -> option float;  (** [float(s)]: [None] for a [ValueError] *)
  float_trunc : float -> option Z;  (** [int(f)]: [None] for an infinity or a nan *)
  float_op : nat -> list float -> option float;
      (** the other float operations and [math] functions, by number (the bridge's table):
          [None] for the error CPython raises *)
  str_op : nat -> list (list nat) -> option (list nat);
      (** operations on [str]s that need Unicode's tables ([upper], [lower], ...), by number;
          0 is [repr()] of a [str] *)
  bname : nat -> list nat;  (** the name of a built-in exception class *)
  fmt_int : list nat -> Z -> option (list nat);  (** [format(n, spec)]: [None] for a bad spec *)
  fmt_float : list nat -> float -> option (list nat);
  fmt_str : list nat -> list nat -> option (list nat);
  codec : nat -> list (list nat) -> nat * list nat;
      (** [str.encode], [bytes.decode] and [bytes.fromhex] by number, with the encoding's name and
          the error handler's: 0 and the result, or 1 [UnicodeEncodeError], 2 [UnicodeDecodeError],
          3 [LookupError], 4 [ValueError] with the message; another number where it is not modelled *)
  float_err : nat -> list float -> nat * list nat;
      (** the error a [float_op]'s [None] stands for: 1 [ValueError], 2 [OverflowError], 4
          [ZeroDivisionError] with the message; another number where it is not modelled *)
  fmt_check : list nat -> nat -> nat * list nat;
      (** a format spec's limits for a [str] (0), a [float] (1) or an [int] (2): 0 where it is
          within them, 1 [ValueError] with the message, 2 [MemoryError]; another number where it is
          not modelled (a result too long for the interpreter) *)
}.

(** What the interpreter knows of a class beyond its fields' types. *)
Record cmeta : Type := {
  m_name : list nat;
  m_fields : list (list nat);  (** the fields' names *)
  m_data : bool;  (** a dataclass's [repr()]: from its fields *)
  m_eq : bool;  (** a dataclass's generated [==]: its fields, all of them, compared *)
  m_tuple : bool;  (** a NamedTuple, or a dataclass held by value: its [==] compares the fields as a tuple's items *)
  m_mro : list nat;  (** its user classes, itself first *)
  m_xbase : option exc;  (** an exception class: its nearest built-in base ([args]: field 0) *)
  m_vt : list (nat * nat);  (** each method's name (a number) and function, inherited ones included *)
}.

(** The method names the interpreter calls itself. *)
Definition m_str := 0.
Definition m_repr := 1.

Record program : Type := {
  classes : list cls;
  funcs : list func;
  meta : list cmeta;
  rt : runtime;
}.
