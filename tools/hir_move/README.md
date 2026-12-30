# Moving the checker of bodies to the HIR without types

Scripts of the move that [hir-check.md](../../docs/design/hir-check.md) plans, for the branch `claude/05-hir-check`. `check.ml` changes on 0.4 meanwhile, so the move is
made to be done again: the text comes from `direct()` and a list of edits, never from a change by hand that is kept only in the result.

| File | What |
|---|---|
| `gen.py` | `direct(line)`: the substitutions; `build()`: the trial's `hir_check.ml` before the edits, with shims for what is not ported |
| `edits_trial.py` | the edits of the trial, as (old text, new text, how often); `edit.py` applies them and says which no longer fit. A few more were made in place (the trial's `(*T*)` lines) |
| `extract.py` | the functions of a file by their names |
| `interfaces.sh` | the inferred interfaces that the shims are made from |
| `typecheck.sh` | the first type error of `uhir.ml` and `hir_check.ml` in some seconds, without the rest of the build |
| `header.txt`, `handshims.txt`, `ported.txt` | the trial's: its beginning, the shims by hand, the functions it has |

## What to do next (stages 1 and 2)

1. `Uhir`: `Try`, `Match` and its patterns, `FunctionDef`, `ClassDef` as nodes of their own (the trial keeps the syntax tree's there), and types where values stand. Remove `id`, which only the trial's tables need.
2. A script `move.py`: all of `check.ml` and `narrow.ml` from 0.4 through `direct()`, then the edits, into the branch's files. An edit whose old text is not there exactly as often as it says is an error, so that what
   0.4 changed is seen. Taking 0.4 in: merge, take 0.4's side of the two files, run `move.py` again.
3. `Ast_walk`'s functions that they use, for `Uhir`: by `direct()` too.
4. The bridge at `decl.ml` and `front.ml`: a body is lowered once a load (nodes are compared with `==`).
5. The test: today's checker is gone from the branch then, so `tests/hir_trial_test.py` has to compare with a compiler built from 0.4 (`hir_trial.exe tree` of the trial's branch, or `snakehead hir`).

What went wrong in the trial: a table keyed by a node's place grew without end, since the checker writes many nodes at one place; `hear` runs on every question, so what it does has to be cheap.
