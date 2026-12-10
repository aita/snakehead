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
        (Arith Add (Call 0 [Int 5]) (Arith Mult (Arith FloorDiv (Int (-7)) (Int 2)) (Int 10)))
        (Arith Mod (Int (-7)) (Int 2))))
  ];
|}.

Definition prog : program := [fact; main].

Example run_main : call prog 100 1 [] = Ok (VInt 81).
Proof. vm_compute. reflexivity. Qed.

Example floor_div_by_zero :
  eval_expr prog 10 empty_store (Arith FloorDiv (Int 1) (Int 0)) = Raise ZeroDivisionError.
Proof. vm_compute. reflexivity. Qed.

Example checked : check_program prog = true.
Proof. vm_compute. reflexivity. Qed.

(** End to end: the checker's verdict and the soundness theorem together. *)
Example main_never_stuck fuel :
  sound (fun v => has_type v TInt) (call prog fuel 1 []).
Proof.
  apply (call_never_stuck prog (check_program_sound prog checked) fuel 1 main []);
    [reflexivity | constructor].
Qed.

(** A function declared [-> int] that returns a [bool], and one that may fall off its end. *)
Example rejects_wrong_return :
  check_program [{| fparams := []; fextra := []; fret := TInt; fbody := [Return (Some (Bool true))] |}]
  = false.
Proof. vm_compute. reflexivity. Qed.

Example rejects_falling_off :
  check_program [{| fparams := [TBool]; fextra := []; fret := TInt;
                    fbody := [If (Local 0) [Return (Some (Int 1))] []] |}]
  = false.
Proof. vm_compute. reflexivity. Qed.
