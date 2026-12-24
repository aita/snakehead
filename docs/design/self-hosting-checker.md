# Porting the checker

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). A plan, December 2026; nothing of it is
ported but the leaves that [self-hosting.md](self-hosting.md) lists. Sizes are lines of code without comments and blanks.

What is to port: from the syntax tree after its passes to the HIR, `compiler/lib/semantic` without the table of C's macros. About
28,000 lines in 48 modules, of which some 3,300 have a port (the ranges, the effects' raise sets, `Dynamic`, `Defassign`, `Format_parse`,
`Jobs_check`, `Callgraph`, half of `Types`).

## What holds it together

- **One knot.** Of `check.ml`'s 10,587 lines 8,057 are 234 functions that call one another: an expression checks calls, a call
  lambdas, a lambda a body, a body statements. No other module has a knot of more than 200 lines. So a part of the knot
  cannot run without the others, and the test of a part must stand in for them (below). The subset takes a cycle of modules, as
  `vm_expr`, `vm_stmt` and `vm_builtin` are one.
- **State.** 222 tables and references at the top of modules (22 of them in `hir.ml`). 101 are used by their own module only; those that cross modules are these, and each gets one owner:

| State | OCaml | Used by | In the port |
|---|---|---|---|
| the program's | `Context.pctx`, `erased`, `mod_inits`, `Hir.all_classes`, `protocol_tvars`, `host_*`, `exception_sites`, `Type_args.*`, `Closed_world.checks` | nearly all | `ProgramState`, made once, given to all |
| a module's | `Context.mctx`, `overloads`, `pending_vars`, `cycle_pending`, `Class_consts.constant_of`, `Decl.*`, `Hir.cur_mod` | declarations, calls | `ModuleState` |
| a body's | `Context.fctx`, `Check`'s `fs`, `Narrow.*` (21), `Hold.temps`, `Guards.temps`, `Defassign.quiet` | the knot | `BodyState`; saved and restored as one, where the OCaml does it table by table |
| an inference run's | `Implicit.*` (28) | the knot, `Decl`, `Infer`, `Types` | `Inference`, absent outside a run |
| the options | `Int_mode`, `Threads.on`, `Dynamic.forced` | many | `Options`, not changed |
| warnings, the file | `Diag.*` | all | `Report`, which a run that is thrown away gives back |

  Hooks that break OCaml's order of modules (`Types.satisfies_hook`, `cdata_*`, `ensure_fields_hook`, `Implicit.*_hook`) become calls.

## The contract, first

By one author, before the parts; small, and everything depends on it.

1. The state classes above, the makers of HIR nodes (`mk`, `Builtin_facts`' `call_rt`, `call_`), the scope and the types of a binding.
2. **The environment document**, written by the OCaml: of a finished program, the HIR as JSON with, for each module, its syntax tree
   (the text form there is) and what each name of it is bound to. The classes have their fields and signatures: a body is
   then checked on its own, whoever declared it.
3. **The replay.** The OCaml writes, for each body, the results that cross from one part of the knot to another in the order
   they are asked: `expr`, `cond`, `call`, `block`, each with its place, what was expected, the HIR it gave, and what it changed of the
   body's state (narrowings, new variables, warnings). A part under test takes its neighbours' answers from there, and fails if it asks for another
   place than the OCaml did. As a neighbour is ported, its answers are no longer replayed: at the end none are.
4. The count, as for the VM's generator: per body *same*, *not ported* (never a guess) and *differs*, which is always a
   failure; the programs that are the same are listed, and the list only grows. Variables, statements and sites are
   numbered by their first use before the comparison.

## The parts

| Part | From | Lines | Gives | Compared with | On |
|---|---|---|---|---|---|
| **A. Declarations** | `front`'s loading, cycles and initialisation order; `project`, `stdmods`, `stubs`, `host_spans`, `class_consts`, `def_defaults`, `decl`, annotations in `types`, `names` | 5,000 | the environment | the environment document, without the bodies | `tests/cases`, `modules`, `cycles`, `hosts`; the rejects that stop before a body |
| **B. Statements** | `check`: assignment, loops, `with`, `try`, `match`, closures, generators, bodies; `narrow`, `guards`, `hold` | 4,800 | a body's HIR | each body | the same, and every reject whose place is in a body |
| **C. Expressions** | `check`: names, attributes, operators, comparisons, displays, conditions; `dunders`; `types`' `expect_ty` and dynamic code | 2,800 | an expression's HIR and type | each expression of the replay | the same |
| **D. Calls** | `check`: calls, generic calls, built-ins, methods of built-in types, iterators, jobs, reflection, `TypedDict`; `builtins`, `bytes_check`, `array_check` | 4,500 | a call's HIR | each call of the replay | the same |
| **E. C** | `cdef`, `ffi`, `cdata_check`, `cdata_views` | 1,800 | the types of a cdef; cdata's calls and conversions | the parsed types as text (as `compiler/tests/cdef`); then as C and D | `tests/ffi`, damaged cdefs |
| **F. Inference and the whole** | `implicit`, `infer`, `type_args`; `check`: inference runs, a module, its initialisation; `front`: the program | 2,300 | the hints; the program | `--show-inferred`; then the whole document, byte for byte | `tests/infer`, the programs of `infer_roundtrip_test` without their hints |

The programs that A to E are compared on have every hint: one that leaves some out is taken as `--emit-annotated` writes it, so none of
them waits for F. A class's fields found in `__init__`, which the OCaml finds in the middle of another body, are in the
environment; the finding itself is B's.

An error is compared too, its place and text. `tests/rejects` has 1,033; which part an error is of is where the OCaml raised it.

The passes over the HIR after the checker (`effects`' claims, `escape`, `unset`, `cpp_shape`, `restrictions`, `levels`, `instances`,
`small`, `passes`; 3,000 lines) are no part of this: the HIR document is all they need. `escape`, `unset`, `levels`, `instances`,
`small` and most of `cpp_shape` are ported ([self-hosting.md](self-hosting.md), "The analyses over the HIR"), the others can be meanwhile.

## The order

The contract; then A, C, D and E's `cdef` at the same time; B when C's and D's share of the replay is small, or at once with
all of it replayed; F last, but for the half of `infer` that writes hints into a tree. Each file of the port has one author at a time; a change of the
contract is a commit of its own that all take.

What still changes in 0.3 is ported after it lands, since each change is otherwise ported twice:

| Work | Changes | So |
|---|---|---|
| class features | `decl` (345 lines), `check`'s calls and class constants, `dunders` | A's `decl` and `dunders` after it |
| dynamic code's speed | `check`'s statements and expressions, `infer`, `implicit`, `types`' dynamic half, `front` | the dynamic arms last in C and B; F after it |
| regular expressions | `narrow`, `types`, `check`'s expressions and calls | `narrow` after it |
| files, C libraries | `cdata_check`, `ffi`, `check`'s calls, `stdmods` | E: `cdef` now, the rest after it |
| the int's size as an option | `types`, `ranges`, a few lines of `check` | already a value in the port |
| relations between ints | new modules after the checker, `ranges` | not here |

Not or hardly touched by any of it, so good to begin with: `cdef`, `class_consts`, `def_defaults`, `guards`, `builtins`, `bytes_check`, and `match` and closures in `check`.

## What may go wrong

- **The replay is the risk.** If what a call changes of the body's state cannot be written down in a few kinds, B cannot be tested alone.
  The contract tries it first on `match`, which asks `cond`, `expr` and `block`, before any part starts. If it fails: B, C and D are
  one part, done arm by arm and counted by whole bodies.
- **The order of evaluation**: which of two errors comes first, and the numbers of variables, follow OCaml's order (arguments
  from the last to the first). It is read out of each arm, as in the ports so far.
- **Physical equality**: classes and variables are compared by identity (`==`) in the OCaml; by their index in the document in the port.
- **Speed**: the ports so far take 1.3 to 3 times the OCaml's time. Not looked at before F.
