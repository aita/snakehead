# Porting the checker

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Ported: the leaves that [self-hosting.md](self-hosting.md) lists, the contract
below, and `match`. Not ported: parts A, C, D, E and F of "The parts", and the rest of B.

Sizes are lines of code without comments and blanks.

What is to port: from the syntax tree after its passes to the HIR, `compiler/ocaml/src/semantic` without the table of C's
macros. About 28,000 lines in 48 modules when this was planned (67 modules now), of which some 3,300 have a port (the
ranges, the effects' raise sets, `Dynamic`, `Defassign`, `Format_parse`, `Jobs_check`, `Callgraph`, half of `Types`).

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

### What came of it

The contract is there, and the replay holds: B, C and D can be ported apart, once the questions between them that pass by the seven marked functions are marked too (below).

| Piece | What |
|---|---|
| `compiler/python/semantic/check_state.py` | `ProgramState`, `ModuleState`, `BodyState`, `Report`, `Options`, and what a module's name is bound to. Objects given as arguments, no module's variable: two bodies can be checked beside each other |
| `compiler/python/semantic/check_knot.py` | `Knot`: the questions the parts ask one another. A part's functions take it first |
| `compiler/python/semantic/check_replay.py`, `hir_same.py`, `run_replay.py` | the knot that answers as the compiler did; two pieces of HIR but for their numbering; the count of *same*, *not ported* and *differs* |
| `compiler/ocaml/src/semantic/crossing.ml` | where `check.ml` asks: seven of its functions pass through it. Nothing listens in the compiler |
| `compiler/ocaml/tests/crossings` | the test's program that listens and writes the files ([checker-replay.md](checker-replay.md)) |
| `compiler/python/semantic/check_match.py` | the trial: `check_match`, 566 lines of OCaml |

- **On `match`:** `tests/checker_replay_test.py`, 2,852 questions of 188 programs, 57 of them errors with their text and place; 30,242 questions of the part to
  the others. All the same, under CPython and compiled.
- **The state need not be replayed kind by kind.** The whole state is written before and after each question; the port's must be equal before it, and is
  set to the one after. Of the 731 programs of `tests/cases` in which each of the three parts is written in turn, 95% of 159,000 questions leave the state as it was. The rest change
  the two counters of code that may have run (4%), the variables (2.5%), the captures of a closure, and eight more fields rarely.
- **Size and time:** each of B, C and D writes 70 to 120 MB for all of `tests/cases` (a program 2.8 MB at most), beside 98 MB of HIR documents, in 20 seconds.
- **What it does not see:** what an answer changes outside the body: the closures and generators it adds to the module, a class noted as printed, compared or hashed, a
  generic class's new instance, a test put off until every class is known, the numbers of generic calls, warnings. In 92 programs at most 3% of the expressions did. The part whose code writes one of them
  adds it to the state, and to the snapshot in `crossings.ml`, with its first function that does.
- **Which functions are whose.** The knot is 389 functions by the names at the left margin, 9,560 lines without comments: C has 80 (2,100 lines: from `check_expr` to the attributes and the constants of
  classes), D 173 (3,900: from `bind_args` to `TypedDict` and what makes an object), B 100 (3,000: statements, `match`, closures, bodies), F 36 (580: instances of generic and unhinted functions).
- **What is not marked yet.** The parts also call 121 functions of one another directly (counted by the names in the source). 60 of them ask nothing themselves: they are leaves, ported once by the part that has them. 61 lead back into the knot
  (`construct`, `check_attribute`, `desugar_comp`, `method_call`, `with_defaults`, ...): such a function is marked, as the seven are, when a part that calls it is begun, or its answer is asked for
  by one of the seven where that is the same. `match` calls none of the 61.
- **How many at once.** A, C, D, B and E's `cdef` wait for nothing of one another: five. D is the largest and falls in two by its functions (calls and methods; built-ins and
  reflection), so six. F waits for B and D. `check_state.py`, `check_knot.py`, `crossing.ml` and `crossings.ml` are common: a change to them is a commit of its own.
- **What it costs the compiler:** nothing that shows. With nothing listening a marked function tests one reference: `snakehead check` of `compiler/python/vm/vmgen.py` took 1.52 s before and 1.49 s after, of
  `run_replay.py` 1.02 s and 1.00 s (the best of 12 runs, user time).
- **Texts of errors:** each is written once, in the function of the rule. A part that needs a rule of another asks the knot or calls the leaf (`type_ops`), and so has no wording of it.

## The parts

| Part | From | Lines | Gives | Compared with | On |
|---|---|---|---|---|---|
| **A. Declarations** | `front`'s loading, cycles and initialisation order; `project`, `stdmods`, `stubs`, `host_spans`, `class_consts`, `def_defaults`, `decl`, annotations in `types`, `names` | 5,000 | the environment | the environment document, without the bodies | `tests/cases`, `modules`, `cycles`, `hosts`; the rejects that stop before a body |
| **B. Statements** | `check`: assignment, loops, `with`, `try`, `match`, closures, generators, bodies; `narrow`, `guards`, `hold` | 4,800 | a body's HIR | each body | the same, and every reject whose place is in a body |
| **C. Expressions** | `check`: names, attributes, operators, comparisons, displays, conditions; `dunders`; `types`' `expect_ty` and dynamic code | 2,800 | an expression's HIR and type | each expression of the replay | the same |
| **D. Calls** | `check`: calls, generic calls, built-ins, methods of built-in types, iterators, jobs, reflection, `TypedDict`; `builtins`, `bytes_check`, `array_check` | 4,500 | a call's HIR | each call of the replay | the same |
| **E. C** | `cdef`, `ffi`, `cdata_check`, `cdata_views` | 1,800 | the types of a cdef; cdata's calls and conversions | the parsed types as text (as `compiler/ocaml/tests/cdef`); then as C and D | `tests/ffi`, damaged cdefs |
| **F. Inference and the whole** | `implicit`, `infer`, `type_args`; `check`: inference runs, a module, its initialisation; `front`: the program | 2,300 | the hints; the program | `--show-inferred`; then the whole document, byte for byte | `tests/infer`, the programs of `infer_roundtrip_test` without their hints |

The programs that A to E are compared on have every hint: one that leaves some out is taken as `--emit-annotated` writes it, so none of
them waits for F. A class's fields found in `__init__`, which the OCaml finds in the middle of another body, are in the
environment; the finding itself is B's.

An error is compared too, its place and text. `tests/rejects` has 1,033; which part an error is of is where the OCaml raised it.

The passes over the HIR after the checker (`effects`' claims, `escape`, `unset`, `cpp_shape`, `restrictions`, `levels`,
`instances`, `small`, `passes`; 3,000 lines) are no part of this: the HIR document is all they need. `escape`, `unset`,
`levels`, `instances`, `small`, `cpp_shape`, `restrictions`, the claims and parts of `passes` are ported
([self-hosting.md](self-hosting.md), "The analyses over the HIR", which says what is left).

## The order

The contract; then A, C, D and E's `cdef` at the same time; B when C's and D's share of the replay is small, or at once with
all of it replayed; F last, but for the half of `infer` that writes hints into a tree. Each file of the port has one author at a time; a change of the
contract is a commit of its own that all take.

What was still changing in 0.3 when this was planned is ported after it lands, since each change is otherwise ported twice.
Of the table, regular expressions, files and C libraries, the int's size and the relations between ints have landed:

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

- **The replay was the risk**; it holds on `match` ("What came of it"). `match` asks only `expr`, `stmt`, `block` and `fields` and writes little of the state itself: assignment and
  the loops of B write much more, so they come first there.
- **The order of evaluation**: which of two errors comes first, and the numbers of variables, follow OCaml's order (arguments
  from the last to the first). It is read out of each arm, as in the ports so far.
- **Physical equality**: classes and variables are compared by identity (`==`) in the OCaml; by their index in the document in the port.
- **Speed**: the ports so far take 1.3 to 3 times the OCaml's time. Not looked at before F.
