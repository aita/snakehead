(** Extraction of the typed-HIR checker to OCaml.

    The compiler runs the extracted checker on its own HIR (compiler/lib/formal): see
    formal/README.md. [nat] and [Z] become OCaml's [int]: the checker only compares and
    indexes with them, and the compiler's locals, classes and fields are far below its range. *)

From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt ExtrOcamlZInt.
From Snakehead.Formal Require Import Syntax Semantics Typing Checker.

Extraction Language OCaml.
Set Warnings "-extraction-default-directory".

Extraction "formal_checker.ml" check_program check_func.
