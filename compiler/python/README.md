# The compiler in Python

Parts of the Snakehead compiler, written in the Python that Snakehead itself compiles. The compiler that you run is the
OCaml one in [`compiler/ocaml/`](../ocaml/); nothing in it uses this directory. The aim is a compiler that compiles itself
and gives the same output as the OCaml one, byte for byte.

Each part here is a port of a part of `compiler/ocaml/src/`, and is held to it by tests: both are given the same input, and
their output must be the same. So a change of a ported part of the OCaml needs the same change here.

The OCaml compiler stays as the reference. Its lowering to C++ stays too, at least until this one compiles itself whole
([SPEC.md](../../SPEC.md), section 10). The structure of the code here is free, as long as the output is the same.

## What is ported

| Part | Main files | In OCaml |
|---|---|---|
| The lexer | `lexer.py` | `syntax/lexer.ml` |
| The passes over the syntax tree, right after the parse | `print_passes.py` runs them | `syntax/`, `semantic/` |
| Of the checker: constant folding, ranges, operations on types, `match` | `folding.py`, `ranges.py`, `range_walk.py`, `type_ops.py`, `check_match.py` | `semantic/` |
| Exceptions and allocations of each function | `effects.py`, `allocations.py`, `claims.py` | `semantic/effects.ml` |
| The analyses over the whole program | `print_analyses.py` runs them | `semantic/` |
| The code of the register VM | `vmgen.py`, `vm_*.py` | `vm/vmgen.ml` |
| The C++ tree's printer, and its files | `cpp.py`, `emit.py`, `split.py`, `cycle_unit.py`, `generate.py` | `cpp/` |

Not ported: the parser, the rest of the checker, the relations between values, the rewrites of the HIR (`opt/`), the
lowering of the HIR to the C++ tree (`lower/`), the VM's glue for hosts, the formatter and the driver.

`vm_native_table.py` and `c_macros.py` are written by `tools/natives.py` and `tools/gen_c_macros.sh`. Do not edit them, and do
not run `snakehead fmt` on this directory.

## Tests

They need the compiler built (`dune build`) and CPython 3.14. With `--compiled` the ports are compiled by Snakehead
first, and otherwise they run under CPython.

```bash
python tests/selfhost_test.py          # the printer, the effects and the VM's code
python tests/lexer_test.py
python tests/syntax_passes_test.py
python tests/checker_parts_test.py
python tests/checker_replay_test.py    # match statements
python tests/analyses_test.py
```

What was learned, the measurements and the gaps: [self-hosting.md](../../docs/design/self-hosting.md),
[self-hosting-checker.md](../../docs/design/self-hosting-checker.md) and [self-hosting-vm.md](../../docs/design/self-hosting-vm.md).
