(** Extraction of the verified HIR to OCaml: the typed-HIR checker, the interpreter, and the
    analyses of what a function may raise (with definite assignment) and of the objects placed in
    a frame (the escape analysis).

    The compiler runs them on its own HIR (compiler/lib/formal): see formal/README.md. [Z]
    becomes zarith's big integers, as Python's [int] is unbounded; [nat] becomes OCaml's [int]:
    the checker and the interpreter only count and index with it (locals, classes, fields, the
    interpreter's fuel). *)

From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt ExtrOcamlZBigInt.
From Snakehead.Formal Require Import Syntax Semantics Typing Checker Raises Escape.

Extraction Language OCaml.
Set Warnings "-extraction-default-directory".

Extraction "formal_hir.ml" check_program check_func call empty_heap func_raises_ok rss handles func_esc_ok text.
