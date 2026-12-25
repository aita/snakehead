(* SPDX-License-Identifier: MIT *)
(** Extraction of the verified HIR to OCaml: the typed-HIR checker, type inference of locals
    (Inference.v, checked against the compiler's), the interpreter, and the
    analyses of what a function may raise (with definite assignment) and of the objects placed in
    a frame (the escape analysis), and of the ranges of ints; and the check of proofs of
    inequalities between ints and lengths (Linear.v), in a function (Relations.v).

    snakehead-formal (compiler/ocaml/formal) runs them on the compiler's HIR: see formal/README.md. [Z]
    becomes zarith's big integers, as Python's [int] is unbounded; [nat] becomes OCaml's [int]:
    the checker and the interpreter only count and index with it (locals, classes, fields, the
    interpreter's fuel). [PrimFloat.float] becomes OCaml's [float], an IEEE binary64 as Rocq's
    primitive floats are: its operations map to OCaml's (a trusted part, as the runtime's
    operations the bridge supplies are). What is written by hand below is trusted: no proof
    relates it to the definition it replaces. *)

From Stdlib Require Import ZArith Extraction ExtrOcamlBasic ExtrOcamlNatInt ExtrOcamlZBigInt.
From Snakehead.Formal Require Import Vec Syntax Semantics Typing Checker Raises Escape Reuse Effects Unset Owner Prims Inference Bounds Ranges Generic Linear Relations.

Extraction Language OCaml.
Extract Inlined Constant Nat.leb => "(<=)".
Extract Inlined Constant Nat.ltb => "(<)".
Extract Constant Nat.div2 => "fun n -> n/2".

Extract Constant PrimFloat.float => "Stdlib.Float.t".
Extract Constant PrimFloat.add => "( +. )".
Extract Constant PrimFloat.sub => "( -. )".
Extract Constant PrimFloat.mul => "( *. )".
Extract Constant PrimFloat.div => "( /. )".
Extract Constant PrimFloat.opp => "( ~-. )".
Extract Constant PrimFloat.abs => "Float.abs".
Extract Constant PrimFloat.sqrt => "Float.sqrt".
Extract Constant PrimFloat.eqb => "( fun (a : float) b -> a = b )".
Extract Constant PrimFloat.ltb => "( fun (a : float) b -> a < b )".
Extract Constant PrimFloat.leb => "( fun (a : float) b -> a <= b )".
Extract Constant fzero => "0.0".
Extract Constant PrimFloat.infinity => "Stdlib.Float.infinity".
(* The trie's insertion and [nth_error], transcribed: the extracted [match] on a [nat]
   allocates two closures a step (OCaml without flambda does not inline them), and these run at
   every store of a local, global or element. *)
Extract Constant Vec.Trie.add_f =>
  "(let rec go fuel k a m =
      if fuel = 0 then m else
      let (l, o, r) = (match m with Leaf -> (Leaf, None, Leaf) | Node (l, o, r) -> (l, o, r)) in
      if k <= 1 then Node (l, Some a, r)
      else if k land 1 = 0 then Node (go (fuel - 1) (k / 2) a l, o, r)
      else Node (l, o, go (fuel - 1) (k / 2) a r) in go)".
Extract Constant List.nth_error => "(fun l n -> List.nth_opt l n)".
(* The trie's walk: [Nat.even] (the definition counts down by 2) *)
Extract Inlined Constant Nat.even => "(fun n -> n land 1 = 0)".
(* The conversions between [nat] (OCaml's [int]) and the binary numbers (big ints): their
   definitions count one at a time (time linear in the number); these are the same functions.
   A number past OCaml's [int] gives [max_int] (the definitions' [nat] would not fit either). *)
Extract Constant Pos.of_succ_nat => "(fun n -> Big_int_Z.big_int_of_int (n + 1))".
Extract Constant BinPosDef.Pos.of_succ_nat => "(fun n -> Big_int_Z.big_int_of_int (n + 1))".
Extract Constant Pos.to_nat => "(fun p -> if Big_int_Z.is_int_big_int p then Big_int_Z.int_of_big_int p else Stdlib.max_int)".
Extract Constant BinPosDef.Pos.to_nat => "(fun p -> if Big_int_Z.is_int_big_int p then Big_int_Z.int_of_big_int p else Stdlib.max_int)".
Extract Constant Z.of_nat => "Big_int_Z.big_int_of_int".
Extract Constant BinIntDef.Z.of_nat => "Big_int_Z.big_int_of_int".
Extract Constant Z.to_nat => "(fun z -> if Big_int_Z.sign_big_int z <= 0 then 0 else if Big_int_Z.is_int_big_int z then Big_int_Z.int_of_big_int z else Stdlib.max_int)".
Extract Constant BinIntDef.Z.to_nat => "(fun z -> if Big_int_Z.sign_big_int z <= 0 then 0 else if Big_int_Z.is_int_big_int z then Big_int_Z.int_of_big_int z else Stdlib.max_int)".
Set Warnings "-extraction-default-directory".

Extraction "formal_hir.ml" check_program check_func call no_opq empty_heap func_raises_ok rss handles func_esc_ok reuse_ok reuse_stmt pure_ok ordered_ok noalloc_ok eff_s allow_pure allow_ordered allow_noalloc unset_ok owner_ok ranges_ok gen_ok insts_closed closed_ok expanded rows_ok cnum apply_to look kept makes assigns flocals text show exc_value exc_args type_name vlist infer_check_func infer_program call_sigs infer_classes of_ty proof_ok edge_ok proofs_ok bits_goals bits_fact changed cchanged program_unproven.
