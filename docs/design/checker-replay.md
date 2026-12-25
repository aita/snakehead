# The checker's replay: the form of its files

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25).

What `compiler/ocaml/tests/crossings` writes and
`compiler/python/semantic/check_replay.py` reads, to test the port of a part of the checker of bodies without the others
([self-hosting-checker.md](self-hosting-checker.md) has the plan and what came of it). It is a form between two programs of this repository's tests: it has no version, and
changes with them.

    crossings PART LIST        PART: match, statements, expressions, calls, or none; LIST: lines "SOURCE OUTPUT"

A file is the HIR document of the program ([hir-json.md](hir-json.md)) with four keys more, whose classes, functions, variables and types are indexes of
the document's tables. Of a program with an error the document has no modules, and its tables have what the four keys name.

| Key | What |
|---|---|
| `environment` | for each `module`, its `tree` after the passes over it (the text form of `compiler/python/syntax/ast_text.py`) and its `names`: what each is bound to. `is`: `class`, `function`, `const`, `variable`, `enum`, `alias` (a `type`), `typing` (a name the checker knows itself), `module` (random, sys, array), or `cffi` (what a generated module gives) |
| `checked` | `whole`, or the `error` the program was rejected with |
| `crossings` | the questions the part was asked, in the order they were answered |
| `states` | the states of bodies the crossings name, each once |

**A crossing** is a question from one part to another, as `Crossing.ask` in `check.ml` marks them.

| Key | What |
|---|---|
| `what`, `loc` | `expr`, `cond`, `call`, `block`, `stmt`, `match`, or `fields` (a class's, found from its `__init__`), and where |
| `text` | the syntax asked about, in the text form: a call and a match statement as the whole expression and statement |
| `expected` | the type its place wants, or null |
| `class` | of `fields` |
| `tests` | what the checker recorded with tests it wrote itself: for the `if` of that number in the block, the places it narrows and to what |
| `before`, `after` | the state of the body when it was asked, and when it was answered |
| `gave` | `value` (an expression), `block` (statements), `nothing`, or an `error` with its place and text |
| `asks` | only of a question to the part under test: what the part asked the others meanwhile |

What a part asks itself is not written, nor what the others ask one another. A body asked for in the middle of a neighbour's answer (a
lambda's, say) is a question to the part of its own. Runs of inference are left out.

**A state** has the fields of `BodyState` in `compiler/python/semantic/check_state.py`, which says what each is. `narrowed` names places, not the numbers the
compiler gives them: a local by its id (0: `self`) and the `fields` of the path from it.
