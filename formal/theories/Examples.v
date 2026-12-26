(* SPDX-License-Identifier: MIT *)
(** * Examples: the interpreter against CPython, and the checker at work *)

From Stdlib Require Import ZArith List Bool PrimFloat Uint63.
From Snakehead.Formal Require Import Syntax Semantics Typing Soundness Checker Raises Escape.
Import ListNotations.
Open Scope Z_scope.

(** A runtime for the examples, which use none of it. *)
Definition ex_rt : runtime := {|
  float_repr := fun _ => []; float_of_z := fun _ => PrimFloat.of_uint63 0%uint63;
  float_parse := fun _ => None; float_trunc := fun _ => None;
  float_op := fun _ _ => None; str_op := fun _ _ => None; bname := fun _ => [];
  fmt_int := fun _ _ => None; fmt_float := fun _ _ => None; fmt_str := fun _ _ => None; codec := fun _ _ => (5%nat, []);
  float_err := fun _ _ => (3%nat, []); fmt_check := fun _ _ => (0%nat, []) |}.

(** <<
    def fact(n: int) -> int:
        acc = 1
        while n > 0:
            acc = acc * n
            n = n - 1
        return acc

    def main() -> int:
        return fact(5) + (-7 // 2) * 10 + (-7 % 2)   # 120 - 40 + 1 under CPython
    >> *)
Definition fact : func := {|
  fparams := [TInt];
  fextra := [TInt];
  fret := TInt;
  fbody := [
    Assign 1 (Int 1);
    While (Compare Gt (Local 0) (Int 0)) [
      Assign 1 (Arith Mult (Local 1) (Local 0));
      Assign 0 (Arith Sub (Local 0) (Int 1))
    ];
    Return (Some (Local 1))
  ];
|}.

Definition main : func := {|
  fparams := [];
  fextra := [];
  fret := TInt;
  fbody := [
    Return (Some
      (Arith Add
        (Arith Add (Call (Func 0) [Int 5])
                   (Arith Mult (Arith FloorDiv (Int (-7)) (Int 2)) (Int 10)))
        (Arith Mod (Int (-7)) (Int 2))))
  ];
|}.

Definition prog : program := {| classes := []; funcs := [fact; main] ; meta := []; rt := ex_rt |}.

Example run_main : call prog no_opq 100 1 [] empty_heap = Ok (VInt 81, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example floor_div_by_zero :
  eval_expr prog no_opq 10 empty_store empty_heap (Arith FloorDiv (Int 1) (Int 0)) = Exn ZeroDivisionError empty_heap.
Proof. vm_compute. reflexivity. Qed.

Example checked : check_program prog = true.
Proof. vm_compute. reflexivity. Qed.

(** End to end: the checker's verdict and the soundness theorem together. *)
Example main_never_stuck fuel :
  sound (raise_ok prog empty_heap) (val_ok prog empty_heap TInt) (call prog no_opq fuel 1 [] empty_heap).
Proof.
  apply (call_never_stuck prog no_opq (check_program_sound prog checked) (fun _ _ _ _ _ _ _ _ => I) fuel 1 main [] empty_heap);
    [reflexivity | intros l c vs H; destruct l; discriminate | constructor].
Qed.

(** A function declared [-> int] that returns a [bool], and one that may fall off its end. *)
Example rejects_wrong_return :
  check_program {| classes := [];
                   funcs := [{| fparams := []; fextra := []; fret := TInt;
                                fbody := [Return (Some (Bool true))] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

Example rejects_falling_off :
  check_program {| classes := [];
                   funcs := [{| fparams := [TBool]; fextra := []; fret := TInt;
                                fbody := [If (Local 0) [Return (Some (Int 1))] []] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** Objects, [C | None] and narrowing: inside the loop [n] is a [Node].
    <<
    @dataclass
    class Node:
        value: int
        next: Node | None

    def total(n: Node | None) -> int:
        s = 0
        while n is not None:
            s = s + n.value
            n = n.next
        return s

    def main() -> int:
        xs = Node(1, Node(2, Node(3, None)))
        xs.value = 10
        return total(xs)   # 15 under CPython
    >> *)
Definition node : cls := {| cfields := [TInt; TOptional 0] |}.

Definition total : func := {|
  fparams := [TOptional 0];
  fextra := [TInt];
  fret := TInt;
  fbody := [
    Assign 1 (Int 0);
    While (IsNone (Local 0) false) [
      Assign 1 (Arith Add (Local 1) (Field (Local 0) 0 0));
      Assign 0 (Field (Local 0) 0 1)
    ];
    Return (Some (Local 1))
  ];
|}.

Definition main2 : func := {|
  fparams := [];
  fextra := [TClass 0];
  fret := TInt;
  fbody := [
    Assign 0 (Call (Ctor 0 1) [Int 1; Call (Ctor 0 2) [Int 2; Call (Ctor 0 3) [Int 3; None_]]]);
    SetField (Local 0) 0 0 (Int 10);
    Return (Some (Call (Func 0) [Local 0]))
  ];
|}.

Definition prog2 : program := {| classes := [node]; funcs := [total; main2] ; meta := []; rt := ex_rt |}.

Example run_main2 : fst (match call prog2 no_opq 200 1 [] empty_heap with Ok r => (Some (fst r), 0%nat) | _ => (None, 0%nat) end)
                    = Some (VInt 15).
Proof. vm_compute. reflexivity. Qed.

Example checked2 : check_program prog2 = true.
Proof. vm_compute. reflexivity. Qed.

(** [n.value] of a [Node | None] without the test is rejected (mypy: "Item None of
    Node | None has no attribute value"). *)
Example rejects_optional_field :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [Return (Some (Field (Local 0) 0 0))] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** A narrowed value found to be None raises TypeError. *)
Example not_none_raises :
  eval_expr prog2 no_opq 10 empty_store empty_heap (NotNone None_) = Exn TypeError empty_heap.
Proof. vm_compute. reflexivity. Qed.

(** Narrowing after a branch that returns, and inside [and]:
    <<
    def first(n: Node | None) -> int:
        if n is None:
            return 0
        return n.value

    def positive(n: Node | None) -> bool:
        return n is not None and n.value > 0
    >> *)
Example narrows_after_return :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [If (IsNone (Local 0) true) [Return (Some (Int 0))] [];
                                          Return (Some (Field (Local 0) 0 0))] |}] ; meta := []; rt := ex_rt |}
  = true.
Proof. vm_compute. reflexivity. Qed.

Example narrows_in_and :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TBool;
                                fbody := [Return (Some (And (IsNone (Local 0) false)
                                            (Compare Gt (Field (Local 0) 0 0) (Int 0))))] |}] ; meta := []; rt := ex_rt |}
  = true.
Proof. vm_compute. reflexivity. Qed.

(** An assignment ends the narrowing:
    <<
    def broken(n: Node | None) -> int:
        if n is not None:
            n = n.next
            return n.value     # mypy: Item "None" of "Node | None" has no attribute "value"
        return 0
    >> *)
Example assignment_ends_narrowing :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [If (IsNone (Local 0) false)
                                            [Assign 0 (Field (Local 0) 0 1);
                                             Return (Some (Field (Local 0) 0 0))] [];
                                          Return (Some (Int 0))] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** An object of a class with subclasses, their union, is not None either; what may be None still is:
    <<
    def made(n: Node | None) -> int:   # Leaf derives from Node
        n = Node(1, None)
        return n.value
    >> *)
Definition of_family (e : expr) : program :=
  {| classes := [node; node];
     funcs := [{| fparams := [TUnion [TClass 0; TClass 1; TNone]; TUnion [TClass 0; TClass 1]]; fextra := []; fret := TInt;
                  fbody := [Assign 0 e; Return (Some (Field (Local 0) 0 0))] |}] ; meta := []; rt := ex_rt |}.
Example assigned_family : check_program (of_family (Local 1)) = true.
Proof. vm_compute. reflexivity. Qed.
Example assigned_maybe_none : check_program (of_family None_) = false /\ check_program (of_family (Local 0)) = false.
Proof. vm_compute. split; reflexivity. Qed.

(** After a loop that no [break] leaves its test does not hold; and an [int] or an object is not None:
    <<
    def found(n: Node | None) -> int:
        while n is None:
            n = Node(1, None)      # with a break here, n may be None still
        return n.value
    >> *)
Definition of_node (body : list stmt) : program :=
  {| classes := [node];
     funcs := [{| fparams := [TOptional 0; TUnion [TClass 0; TNone; TInt]]; fextra := []; fret := TInt; fbody := body |}] ; meta := []; rt := ex_rt |}.
Definition found (body : list stmt) : list stmt := [While (IsNone (Local 0) true) body; Return (Some (Field (Local 0) 0 0))].
Example loop_ends : check_program (of_node (found [Assign 0 (Call (Ctor 0 0) [Int 1; None_])])) = true.
Proof. vm_compute. reflexivity. Qed.
Example loop_left : check_program (of_node (found [If (Compare Gt (Int 1) (Int 0)) [Break] []; Assign 0 (Call (Ctor 0 0) [Int 1; None_])])) = false.
Proof. vm_compute. reflexivity. Qed.
Definition either (k : kind) : list stmt :=
  [If (Not (Or (X (XIsKind VKRef) [Local 1]) (X (XIsKind k) [Local 1]))) [Return (Some (Int 0))] [];
   If (X (XIsKind VKInt) [Local 1]) [Return (Some (Local 1))] [];
   Return (Some (Field (Local 1) 0 0))].
Example or_is_not_none : check_program (of_node (either VKInt)) = true /\ check_program (of_node (either VKNone)) = false.
Proof. vm_compute. split; reflexivity. Qed.

(** ** Exceptions

    <<
    def safe_div(a: int, b: int) -> int:
        try:
            return a // b
        except ZeroDivisionError:
            return 0

    def seen() -> int:                 # the handler sees what ran before the raise
        x = 1
        try:
            x = 2
            x = x // 0
        except ArithmeticError:        # a base class of ZeroDivisionError
            return x * 10              # 20
        return x

    def uncaught() -> int:
        try:
            return 1 // 0
        except TypeError:
            return 0

    def overrides() -> int:
        try:
            return 1
        finally:
            return 2                   # the finally's return wins

    def swallows() -> int:
        try:
            raise ValueError
        finally:
            return 3                   # and swallows the exception

    def loop() -> int:
        i = 0
        while True:
            try:
                i = i + 1
                if i > 3:
                    break
            finally:
                i = i + 10             # runs on the break too: 22
        return i

    def orelse() -> int:
        try:
            x = 1
        except Exception:
            return 0
        else:
            return x + 1
    >> *)
Definition prog3 : program := {|
  classes := [];
  funcs := [
    {| fparams := [TInt; TInt]; fextra := []; fret := TInt;
       fbody := [Try [Return (Some (Arith FloorDiv (Local 0) (Local 1)))]
                     [([ZeroDivisionError], [Return (Some (Int 0))])] [] []] |};
    {| fparams := []; fextra := [TInt]; fret := TInt;
       fbody := [Assign 0 (Int 1);
                 Try [Assign 0 (Int 2); Assign 0 (Arith FloorDiv (Local 0) (Int 0))]
                     [([ArithmeticError], [Return (Some (Arith Mult (Local 0) (Int 10)))])] [] [];
                 Return (Some (Local 0))] |};
    {| fparams := []; fextra := []; fret := TInt;
       fbody := [Try [Return (Some (Arith FloorDiv (Int 1) (Int 0)))]
                     [([TypeError], [Return (Some (Int 0))])] [] []] |};
    {| fparams := []; fextra := []; fret := TInt;
       fbody := [Try [Return (Some (Int 1))] [] [] [Return (Some (Int 2))]] |};
    {| fparams := []; fextra := []; fret := TInt;
       fbody := [Try [Raise ValueError] [] [] [Return (Some (Int 3))]] |};
    {| fparams := []; fextra := [TInt]; fret := TInt;
       fbody := [Assign 0 (Int 0);
                 While (Bool true) [
                   Try [Assign 0 (Arith Add (Local 0) (Int 1));
                        If (Compare Gt (Local 0) (Int 3)) [Break] []]
                       [] [] [Assign 0 (Arith Add (Local 0) (Int 10))]];
                 Return (Some (Local 0))] |};
    {| fparams := []; fextra := [TInt]; fret := TInt;
       fbody := [Try [Assign 0 (Int 1)] [([Exception], [Return (Some (Int 0))])]
                     [Return (Some (Arith Add (Local 0) (Int 1)))] []] |}
  ];
  meta := []; rt := ex_rt;
|}.

Example checked3 : check_program prog3 = true.
Proof. vm_compute. reflexivity. Qed.

Example run_safe_div : call prog3 no_opq 100 0 [VInt 7; VInt 2] empty_heap = Ok (VInt 3, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_safe_div_zero : call prog3 no_opq 100 0 [VInt 7; VInt 0] empty_heap = Ok (VInt 0, (set_cur empty_heap (ZeroDivisionError))).
Proof. vm_compute. reflexivity. Qed.

Example run_seen : call prog3 no_opq 100 1 [] empty_heap = Ok (VInt 20, (set_cur empty_heap (ZeroDivisionError))).
Proof. vm_compute. reflexivity. Qed.

Example run_uncaught : call prog3 no_opq 100 2 [] empty_heap = Exn ZeroDivisionError empty_heap.
Proof. vm_compute. reflexivity. Qed.

Example run_overrides : call prog3 no_opq 100 3 [] empty_heap = Ok (VInt 2, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_swallows : call prog3 no_opq 100 4 [] empty_heap = Ok (VInt 3, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_loop : call prog3 no_opq 200 5 [] empty_heap = Ok (VInt 22, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_orelse : call prog3 no_opq 100 6 [] empty_heap = Ok (VInt 2, empty_heap).
Proof. vm_compute. reflexivity. Qed.

(** A handler keeps the narrowing of the locals the body does not assign, as mypy's:
    <<
    def g(n: Node | None) -> int:
        if n is not None:
            try:
                return n.value
            except Exception:
                return n.value
        return 0
    >> *)
Definition handler_prog (first : list stmt) : program :=
  {| classes := [node];
     funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                  fbody := [If (IsNone (Local 0) false)
                              [Try (first ++ [Return (Some (Int 1))])
                                   [([Exception], [Return (Some (Field (Local 0) 0 0))])]
                                   [] []] [];
                            Return (Some (Int 0))] |}] ; meta := []; rt := ex_rt |}.

Example handler_keeps_narrowing : check_program (handler_prog []) = true.
Proof. vm_compute. reflexivity. Qed.

(** ... and not of one it assigns ([n = None] first): the handler may find it None. *)
Example handler_forgets_assigned : check_program (handler_prog [Assign 0 None_]) = false.
Proof. vm_compute. reflexivity. Qed.

(** The narrowing a [break] needs survives a [finally] that does not assign the local:
    <<
    def h(n: Node | None) -> int:
        if n is None:
            return 0
        while n.value > 0:             # the body does not assign n: it stays narrowed
            try:
                n.value = n.value - 1
                if n.value == 5:
                    break
            finally:
                pass
        return n.value
    >> *)
Example finally_keeps_loop_narrowing :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [If (IsNone (Local 0) true) [Return (Some (Int 0))] [];
                                          While (Compare Gt (Field (Local 0) 0 0) (Int 0))
                                            [Try [SetField (Local 0) 0 0
                                                    (Arith Sub (Field (Local 0) 0 0) (Int 1));
                                                  If (Compare Eq (Field (Local 0) 0 0) (Int 5))
                                                     [Break] []] [] [] [Pass]];
                                          Return (Some (Field (Local 0) 0 0))] |}] ; meta := []; rt := ex_rt |}
  = true.
Proof. vm_compute. reflexivity. Qed.

(** ... and a [finally] that assigns it loses it:
    <<
            finally:
                n = None
    >> *)
Example finally_assigning_loses_it :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [If (IsNone (Local 0) true) [Return (Some (Int 0))] [];
                                          While (Compare Gt (Field (Local 0) 0 0) (Int 0))
                                            [Try [If (Compare Eq (Field (Local 0) 0 0) (Int 5))
                                                     [Break] []] [] [] [Assign 0 None_]];
                                          Return (Some (Field (Local 0) 0 0))] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** ** [for] over a range, and [print]

    <<
    def sum_to(n: int) -> int:
        s = 0
        for i in range(0, n, 1):
            s += i
            if i == 3:
                continue
            print(i, s)
        print(s, True, None)
        return s

    def last() -> int:
        for i in range(0, 3, 1):
            pass
        return i                       # the loop leaves its last value: 2

    def down() -> int:
        s = 0
        for i in range(3, 0, -1):
            s = s * 10 + i
        return s                       # 321

    def zero_step() -> int:
        for i in range(0, 3, 0):       # ValueError: range() arg 3 must not be zero
            pass
        return 0
    >> *)
Definition prog4 : program := {|
  classes := [];
  funcs := [
    {| fparams := [TInt]; fextra := [TInt; TInt]; fret := TInt;
       fbody := [Assign 1 (Int 0);
                 ForRange 2 (Int 0) (Local 0) 1 [
                   Assign 1 (Arith Add (Local 1) (Local 2));
                   If (Compare Eq (Local 2) (Int 3)) [Continue] [];
                   Print [Local 2; Local 1]];
                 Print [Local 1; Bool true; None_];
                 Return (Some (Local 1))] |};
    {| fparams := []; fextra := [TInt]; fret := TInt;
       fbody := [ForRange 0 (Int 0) (Int 3) 1 [Pass]; Return (Some (Local 0))] |};
    {| fparams := []; fextra := [TInt; TInt]; fret := TInt;
       fbody := [Assign 0 (Int 0);
                 ForRange 1 (Int 3) (Int 0) (-1)
                   [Assign 0 (Arith Add (Arith Mult (Local 0) (Int 10)) (Local 1))];
                 Return (Some (Local 0))] |};
    {| fparams := []; fextra := [TInt]; fret := TInt;
       fbody := [ForRange 0 (Int 0) (Int 3) 0 [Pass]; Return (Some (Int 0))] |}
  ];
  meta := []; rt := ex_rt;
|}.

Example checked4 : check_program prog4 = true.
Proof. vm_compute. reflexivity. Qed.

Example run_sum_to :
  call prog4 no_opq 200 0 [VInt 5] empty_heap =
  Ok (VInt 10, mkheap vempty [[VInt 10; VBool true; VNone]; [VInt 4; VInt 10]; [VInt 2; VInt 3];
                          [VInt 1; VInt 1]; [VInt 0; VInt 0]] vempty Trie.empty None).
Proof. vm_compute. reflexivity. Qed.

Example run_last : call prog4 no_opq 100 1 [] empty_heap = Ok (VInt 2, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_down : call prog4 no_opq 100 2 [] empty_heap = Ok (VInt 321, empty_heap).
Proof. vm_compute. reflexivity. Qed.

Example run_zero_step : call prog4 no_opq 100 3 [] empty_heap = Exn ValueError empty_heap.
Proof. vm_compute. reflexivity. Qed.

(** A [print] of an object is outside this slice:
    <<
    def show(n: Node) -> None:
        print(n)
    >> *)
Example rejects_print_object :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TClass 0]; fextra := []; fret := TNone;
                                fbody := [Print [Local 0]] |}] ; meta := []; rt := ex_rt |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** ** What a function may raise, and definite assignment ([Raises.v])

    Claims for [prog3], one raise set per function, as the compiler's effects analysis gives
    them: [uncaught] lets a [ZeroDivisionError] through (a [TypeError] handler does not catch
    it); [swallows] raises a [ValueError] its [finally] then overrides, which the analysis, like
    the compiler's, does not follow. Every other function catches what it raises. *)
Example raises3 : raises_ok prog3 [[]; []; [ZeroDivisionError]; []; [ValueError]; []; []] = true.
Proof. vm_compute. reflexivity. Qed.

(** A superclass covers it. *)
Example raises3_base : raises_ok prog3 [[]; []; [ArithmeticError]; []; [Exception]; []; []] = true.
Proof. vm_compute. reflexivity. Qed.

(** A claim that leaves the [ZeroDivisionError] out is refused. *)
Example raises3_short : raises_ok prog3 [[]; []; []; []; [ValueError]; []; []] = false.
Proof. vm_compute. reflexivity. Qed.

(** <<
    def maybe(c: bool) -> int:
        if c:
            x = 1
        return x               # UnboundLocalError when c is False

    def both(c: bool) -> int:
        if c:
            x = 1
        else:
            x = 2
        return x

    def calls() -> int:
        return both(True) + maybe(True)
    >>
    The compiler's definite-assignment pass rejects [maybe]; the analysis gives it
    [UnboundLocalError], and a caller inherits it. *)
Definition prog5 : program := {|
  classes := [];
  funcs := [
    {| fparams := [TBool]; fextra := [TInt]; fret := TInt;
       fbody := [If (Local 0) [Assign 1 (Int 1)] []; Return (Some (Local 1))] |};
    {| fparams := [TBool]; fextra := [TInt]; fret := TInt;
       fbody := [If (Local 0) [Assign 1 (Int 1)] [Assign 1 (Int 2)]; Return (Some (Local 1))] |};
    {| fparams := []; fextra := []; fret := TInt;
       fbody := [Return (Some (Arith Add (Call (Func 1) [Bool true]) (Call (Func 0) [Bool true])))] |}
  ];
  meta := []; rt := ex_rt;
|}.

Example checked5 : check_program prog5 = true.
Proof. vm_compute. reflexivity. Qed.

Example run_maybe : call prog5 no_opq 100 0 [VBool false] empty_heap = Exn UnboundLocalError empty_heap.
Proof. vm_compute. reflexivity. Qed.

Example raises5 : raises_ok prog5 [[UnboundLocalError]; []; [UnboundLocalError]] = true.
Proof. vm_compute. reflexivity. Qed.

Example raises5_maybe : raises_ok prog5 [[]; []; [UnboundLocalError]] = false.
Proof. vm_compute. reflexivity. Qed.

Example raises5_caller : raises_ok prog5 [[UnboundLocalError]; []; []] = false.
Proof. vm_compute. reflexivity. Qed.

(** [for] may run no time: its variable is not assigned after it ([prog4]'s [last]). *)
Example raises4_last : raises_ok prog4 [[]; []; []; [ValueError]] = false.
Proof. vm_compute. reflexivity. Qed.

Example raises4 : raises_ok prog4 [[]; [UnboundLocalError]; []; [ValueError]] = true.
Proof. vm_compute. reflexivity. Qed.

(** ** Objects in the frame ([Escape.v])

    In [prog2]'s [main], the outer [Node] (site 1) can live in [main]'s frame: [total] borrows
    its parameter (it only reads it). The inner two (sites 2, 3) are stored in the outer one's
    field, so they must be on the heap. *)
Example escape2 : esc_ok prog2 [1%nat] [[true]; []] [] = true.
Proof. vm_compute. reflexivity. Qed.

Example escape2_field : esc_ok prog2 [1%nat; 2%nat] [[true]; []] [] = false.
Proof. vm_compute. reflexivity. Qed.

(** A frame object passed to a parameter its callee does not borrow. *)
Example escape2_param : esc_ok prog2 [1%nat] [[false]; []] [] = false.
Proof. vm_compute. reflexivity. Qed.

(** <<
    def make() -> Node:
        n = Node(1, None)
        return n                    # returned: it outlives make
    >> *)
Definition prog6 : program := {|
  classes := [node];
  funcs := [{| fparams := []; fextra := [TClass 0]; fret := TClass 0;
               fbody := [Assign 0 (Call (Ctor 0 1) [Int 1; None_]); Return (Some (Local 0))] |}];
  meta := []; rt := ex_rt;
|}.

Example escape6 : esc_ok prog6 [] [[]] [] = true.
Proof. vm_compute. reflexivity. Qed.

Example escape6_returned : esc_ok prog6 [1%nat] [[]] [] = false.
Proof. vm_compute. reflexivity. Qed.

(** ** Strings

    <<
    def main() -> None:
        s = "ab" + "c"
        print(f"{s}-{len(s)}", s < "abd", str(-120), "" == s)
    >> *)
Local Open Scope nat_scope.

Definition prog7 : program := {|
  classes := [];
  funcs := [{| fparams := []; fextra := [TStr]; fret := TNone;
               fbody := [
                 Assign 0 (Concat (Str [97; 98]) (Str [99]));
                 Print [Format [Local 0; Str [45]; Len (Local 0)];
                        StrCompare Lt (Local 0) (Str [97; 98; 100]);
                        Format [Int (-120)%Z];
                        StrCompare Eq (Str []) (Local 0)]] |}];
  meta := []; rt := ex_rt;
|}.

Example checked7 : check_program prog7 = true.
Proof. vm_compute. reflexivity. Qed.

(** It prints [abc-3 True -120 False]. *)
Example run_main7 :
  match call prog7 no_opq 100 0 [] empty_heap with
  | Ok (_, h) => map (map text) (out h)
  | _ => []
  end = [[Some [97; 98; 99; 45; 51]; Some [84; 114; 117; 101]; Some [45; 49; 50; 48];
          Some [70; 97; 108; 115; 101]]].
Proof. vm_compute. reflexivity. Qed.

Example show_int_zero : show_int 0%Z = [48].
Proof. reflexivity. Qed.

(** ** Lists *)

(** [xs = [1, 2]; xs.append(3); xs[-1] = 30; s = 0; for x in xs: s += x;
    print(s, len(xs), xs[-3])], the loop as the bridge makes it: the list and the next position
    in the hidden locals 2 and 3. *)
Definition prog8 : program := {|
  classes := [];
  funcs := [{| fparams := []; fextra := [TList TInt; TInt; TList TInt; TInt; TInt]; fret := TNone;
               fbody := [
                 Assign 0 (ListLit TInt [Int 1; Int 2]);
                 ExprStmt (Append (Local 0) (Int 3));
                 SetIndex (Local 0) (Int (-1)) (Int 30);
                 Assign 4 (Int 0);
                 Assign 2 (Local 0); Assign 3 (Int 0);
                 ListLoop 1 2 3 [Assign 4 (Arith Add (Local 4) (Local 1))];
                 Print [Local 4; Len (Local 0); Index (Local 0) (Int (-3))]] |}];
  meta := []; rt := ex_rt;
|}.

Example checked8 : check_program prog8 = true.
Proof. vm_compute. reflexivity. Qed.

(** It prints [33 3 1]. *)
Example run_main8 :
  match call prog8 no_opq 100 0 [] empty_heap with
  | Ok (_, h) => out h
  | _ => []
  end = [[VInt 33; VInt 3; VInt 1]].
Proof. vm_compute. reflexivity. Qed.

(** An index out of range raises [IndexError]. *)
Definition prog9 : program := {|
  classes := [];
  funcs := [{| fparams := []; fextra := []; fret := TNone;
               fbody := [Print [Index (ListLit TInt [Int 1]) (Int 1)]] |}];
  meta := []; rt := ex_rt;
|}.

Example run_main9 :
  match call prog9 no_opq 100 0 [] empty_heap with Exn IndexError _ => True | _ => False end.
Proof. vm_compute. exact I. Qed.

(** Subtyping: a tuple's items one by one (it never changes), a list's never (it may be written),
    each member of a union. *)
Example tuple_items : subb (TTuple [TInt; TClass 0]) (TTuple [TUnion [TInt; TNone]; TOptional 0]) = true.
Proof. vm_compute. reflexivity. Qed.

Example list_invariant : subb (TList TInt) (TList (TUnion [TInt; TNone])) = false.
Proof. vm_compute. reflexivity. Qed.

Example union_members : subb (TUnion [TClass 0; TNone]) (TOptional 0) = true.
Proof. vm_compute. reflexivity. Qed.

(** [while True: x = n; if n < 5: break; n //= 2], then [return x]: only the [break] leaves the
    loop, and [x] is assigned there ([n] is local 0, [x] 1). With [break] before the assignment
    [x] may be unassigned after it; and without a [break] nothing comes after the loop. *)
Definition halve (body : list stmt) : func :=
  {| fparams := [TInt]; fextra := [TInt]; fret := TInt; fbody := [While (Bool true) body; Return (Some (Local 1))] |}.
Definition leave : stmt := If (Compare Lt (Local 0) (Int 5)) [Break] [].
Definition half : stmt := Assign 0 (Arith FloorDiv (Local 0) (Int 2)).

Example break_after : Raises.func_raises_ok [[]] 0 (halve [Assign 1 (Local 0); leave; half]) = true.
Proof. reflexivity. Qed.
Example break_before : Raises.func_raises_ok [[]] 0 (halve [leave; Assign 1 (Local 0); half]) = false.
Proof. reflexivity. Qed.
Example no_way_out : Raises.func_raises_ok [[]] 0 (halve [half]) = true.
Proof. reflexivity. Qed.

(** User classes 7 (a [ValueError]) and 8, below it, as a raise set says them: a clause that names 7
    or a built-in base of it catches what is of 7, one that names 8 does not catch all of it; and a
    claim of 7 covers what is of 8, an object of either among them. *)
Definition c7 : exc := XClass [7] ValueError.
Definition c8 : exc := XClass [8; 7] ValueError.

Example caught_by_itself : handles [c7] c7 && handles [ValueError] c7 && handles [c7] c8 = true.
Proof. vm_compute. reflexivity. Qed.
Example not_by_one_below : handles [c8] c7 || handles [TypeError] c8 = false.
Proof. vm_compute. reflexivity. Qed.
Example objects_of_it : handles [c7] (XObj [8; 7] ValueError 3) && negb (handles [c8] (XObj [7] ValueError 3)) = true.
Proof. vm_compute. reflexivity. Qed.

(** [x: int | None]. [x = 5; if x is None: return x else: return x]: an [int] after the assignment, and
    None in the branch that never runs. After [if x is None: x = 5] an [int]: 5 there, not None where
    the test says no. And without the assignment it is no [int]. *)
Definition opt (body : list stmt) (ret : ty) : func :=
  {| fparams := [TUnion [TInt; TNone]]; fextra := []; fret := ret; fbody := body |}.
Definition is_none : expr := X (XIsKind VKNone) [Local 0].

Example by_assignment :
  check_func [] [] (opt [Assign 0 (Int 5); If is_none [Return (Some (Arith Add (Int 1) (Int 1)))] [Return (Some (Local 0))]] TInt) = true.
Proof. vm_compute. reflexivity. Qed.
Example never_runs :
  check_func [] [] (opt [Assign 0 (Int 5); If is_none [ExprStmt (IsNone (Local 0) true)] [Pass]; Return (Some (Local 0))] TInt) = true.
Proof. vm_compute. reflexivity. Qed.
Example both_ways :
  check_func [] [] (opt [If is_none [Assign 0 (Int 5)] [Pass]; Return (Some (Local 0))] TInt) = true.
Proof. vm_compute. reflexivity. Qed.
Example not_known :
  check_func [] [] (opt [If (Compare Lt (Int 1) (Int 2)) [Assign 0 (Int 5)] [Pass]; Return (Some (Local 0))] TInt) = false.
Proof. vm_compute. reflexivity. Qed.

(** A handler that catches nothing the body raises adds nothing to the raise set; one that may, does. *)
Definition tried (body : stmt) : func :=
  {| fparams := []; fextra := []; fret := TNone;
     fbody := [Try [body] [([StopIteration], [Raise RuntimeError])] [] []] |}.

Example handler_never : Raises.func_raises_ok [[ValueError]] 0 (tried (Raise ValueError)) = true.
Proof. vm_compute. reflexivity. Qed.
Example handler_of_class : Raises.func_raises_ok [[c7]] 0 (tried (Raise c7)) = true.
Proof. vm_compute. reflexivity. Qed.
Example handler_runs : Raises.func_raises_ok [[Exception]] 0 (tried (Raise Exception)) = true.
Proof. vm_compute. reflexivity. Qed.
Example handler_seen : Raises.func_raises_ok [[StopIteration]] 0 (tried (Raise StopIteration)) = false.
Proof. vm_compute. reflexivity. Qed.
