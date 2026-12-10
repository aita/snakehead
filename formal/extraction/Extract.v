(** Extraction of the verified HIR to OCaml: the typed-HIR checker, the interpreter, and the
    analyses of what a function may raise (with definite assignment) and of the objects placed in
    a frame (the escape analysis).

    The compiler runs them on its own HIR (compiler/lib/formal): see formal/README.md. [Z]
    becomes zarith's big integers, as Python's [int] is unbounded; [nat] becomes OCaml's [int]:
    the checker and the interpreter only count and index with it (locals, classes, fields, the
    interpreter's fuel). [PrimFloat.float] becomes OCaml's [float], an IEEE binary64 as Rocq's
    primitive floats are: its operations map to OCaml's (a trusted part, as the runtime's
    operations the bridge supplies are). *)

From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt ExtrOcamlZBigInt.
From Snakehead.Formal Require Import Syntax Semantics Typing Checker Raises Escape Prims.

Extraction Language OCaml.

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
Set Warnings "-extraction-default-directory".

Extraction "formal_hir.ml" check_program check_func call empty_heap func_raises_ok rss handles func_esc_ok text show exc_value exc_args type_name.
