# Formal verification (Rocq)

Machine-checked proofs about Snakehead's front end, in [Rocq](https://rocq-prover.org)
(formerly Coq). The scope is the compiler up to the typed HIR and the analysis passes on the
HIR; the C++ lowering is out of scope. Not part of the compiler's build.

## What is here

A slice of the HIR (`compiler/lib/hir/hir.ml`): `int`, `bool` and `None`, locals,
arithmetic and comparisons, `and` / `or`, conditional expressions, calls of module functions,
`if`, `while`, `break`, `continue` and `return`; classes as records of fields (a dataclass's
constructor), field reads and writes, `C | None` with `is None` / `is not None` and the HIR's
checked read of a narrowed value (`NotNone`), and the subtyping `C`, `None` <: `C | None`.
Objects live in a heap that only grows; soundness keeps it well typed.

Locals of type `C | None` are narrowed as the checker narrows them: by `is None` /
`is not None` tests in `if`, `while`, `and`, `or`, `not` and conditional expressions, after a
branch that returns or breaks, and until the local is assigned. A loop keeps the narrowing of
the locals its body does not assign.

| File | |
|---|---|
| `theories/Syntax.v` | the core HIR |
| `theories/Semantics.v` | the HIR interpreter: a function with fuel, the dynamic semantics the proofs are about |
| `theories/Typing.v` | the typing rules, as relations |
| `theories/Soundness.v` | type soundness: a well-typed program never gets stuck, and its values have their types |
| `theories/Checker.v` | an executable typed-HIR checker, proved to accept only well-typed programs |
| `theories/Examples.v` | the interpreter against CPython's results; the checker accepting and rejecting programs |

The checker is what makes inference safe to leave unverified: whatever filled in the types,
a program the checker accepts is sound.

## Plan

1. HIR semantics and type soundness, grown from this core: classes and fields, `T | None`
   and narrowing, exceptions and `finally`, fixed-width wrapping, evaluation order.
2. The typed-HIR checker, extracted to OCaml and run on the compiler's HIR.
3. Escape-analysis safety, with a checker for the placements `--escapes` reports.
4. The other HIR passes: definite assignment and unset fields, effects, realtime / `@noalloc`.
5. Soundness of type inference: when inference succeeds, the program it annotates is well typed.
6. The checker itself written in Rocq.
7. The parser through Menhir's Rocq backend.

## Building

Needs Rocq 9 (`opam install rocq-prover`) and dune 3.21 or later:

```
dune build --root formal
```
