(** * Examples: the interpreter against CPython, and the checker at work *)

From Stdlib Require Import ZArith List Bool.
From Snakehead.Formal Require Import Syntax Semantics Typing Soundness Checker.
Import ListNotations.
Open Scope Z_scope.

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

Definition prog : program := {| classes := []; funcs := [fact; main] |}.

Example run_main : call prog 100 1 [] [] = Ok (VInt 81, []).
Proof. vm_compute. reflexivity. Qed.

Example floor_div_by_zero :
  eval_expr prog 10 empty_store [] (Arith FloorDiv (Int 1) (Int 0)) = Raise ZeroDivisionError.
Proof. vm_compute. reflexivity. Qed.

Example checked : check_program prog = true.
Proof. vm_compute. reflexivity. Qed.

(** End to end: the checker's verdict and the soundness theorem together. *)
Example main_never_stuck fuel :
  sound (val_ok prog [] TInt) (call prog fuel 1 [] []).
Proof.
  apply (call_never_stuck prog (check_program_sound prog checked) fuel 1 main [] []);
    [reflexivity | intros l c vs H; destruct l; discriminate | constructor].
Qed.

(** A function declared [-> int] that returns a [bool], and one that may fall off its end. *)
Example rejects_wrong_return :
  check_program {| classes := [];
                   funcs := [{| fparams := []; fextra := []; fret := TInt;
                                fbody := [Return (Some (Bool true))] |}] |}
  = false.
Proof. vm_compute. reflexivity. Qed.

Example rejects_falling_off :
  check_program {| classes := [];
                   funcs := [{| fparams := [TBool]; fextra := []; fret := TInt;
                                fbody := [If (Local 0) [Return (Some (Int 1))] []] |}] |}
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
    Assign 0 (Call (Ctor 0) [Int 1; Call (Ctor 0) [Int 2; Call (Ctor 0) [Int 3; None_]]]);
    SetField (Local 0) 0 0 (Int 10);
    Return (Some (Call (Func 0) [Local 0]))
  ];
|}.

Definition prog2 : program := {| classes := [node]; funcs := [total; main2] |}.

Example run_main2 : fst (match call prog2 200 1 [] [] with Ok r => (Some (fst r), 0%nat) | _ => (None, 0%nat) end)
                    = Some (VInt 15).
Proof. vm_compute. reflexivity. Qed.

Example checked2 : check_program prog2 = true.
Proof. vm_compute. reflexivity. Qed.

(** [n.value] of a [Node | None] without the test is rejected (mypy: "Item None of
    Node | None has no attribute value"). *)
Example rejects_optional_field :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TInt;
                                fbody := [Return (Some (Field (Local 0) 0 0))] |}] |}
  = false.
Proof. vm_compute. reflexivity. Qed.

(** A narrowed value found to be None raises TypeError. *)
Example not_none_raises :
  eval_expr prog2 10 empty_store [] (NotNone None_) = Raise TypeError.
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
                                          Return (Some (Field (Local 0) 0 0))] |}] |}
  = true.
Proof. vm_compute. reflexivity. Qed.

Example narrows_in_and :
  check_program {| classes := [node];
                   funcs := [{| fparams := [TOptional 0]; fextra := []; fret := TBool;
                                fbody := [Return (Some (And (IsNone (Local 0) false)
                                            (Compare Gt (Field (Local 0) 0 0) (Int 0))))] |}] |}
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
                                          Return (Some (Int 0))] |}] |}
  = false.
Proof. vm_compute. reflexivity. Qed.
