# The compiler in Python

Parts of the Snakehead compiler, written in the Python that Snakehead itself compiles. The compiler that you run is the
OCaml one in [`compiler/ocaml/`](../ocaml/); nothing in it uses this directory. The aim is a compiler that compiles itself
and gives the same output as the OCaml one, byte for byte.

Each part here is a port of a part of `compiler/ocaml/src/`, and is held to it by tests: both are given the same input, and
their output must be the same. So a change of a ported part of the OCaml needs the same change here.

The OCaml compiler stays as the reference. Its lowering to C++ stays too, at least until this one compiles itself whole
([SPEC.md](../../SPEC.md), section 10). The structure of the code here is free, as long as the output is the same.

## What is ported

The directories are named as those of `compiler/ocaml/src/`. Each uses only itself and those above it, but for `cpp/`, which uses `base/` alone:

| Directory | What | In OCaml |
|---|---|---|
| `base/` | characters, MD5, JSON, files (host functions, `hostio.hpp`) | |
| `syntax/` | the lexer; the parser (`parse.py`, over the one that polypact makes); the syntax tree and the passes over it, right after the parse | `syntax/`, `semantic/dynamic.ml` |
| `hir/` | the HIR and its reader, types, constant folding, the call graph | `hir/`, `hirjson/`, `semantic/` |
| `semantic/` | of the checker, `match` statements and ranges; exceptions and allocations of each function (`effects.py`, `allocations.py`, `claims.py`); the analyses over the whole program | `semantic/` |
| `vm/` | the code of the register VM | `vm/vmgen.ml` |
| `cpp/` | the C++ tree's printer, and its files | `cpp/` |

The programs are beside them, since CPython and Snakehead look for modules from the first program's directory: each runs some of the
ports for a test. `run_vmgen.py` makes the VM's images, `print_cpp.py` the C++, `print_passes.py`, `print_tokens.py` and `print_trees.py` run what is in `syntax/`,
`check_effects.py`, `print_analyses.py`, `print_checker_parts.py` and `run_replay.py` what is in `hir/` and `semantic/`.

Not ported: the rest of the checker, the relations between values, the rewrites of the HIR (`opt/`), the
lowering of the HIR to the C++ tree (`lower/`), the VM's glue for hosts, the formatter and the driver.

`vm/vm_native_table.py` and `semantic/c_macros.py` are written by `tools/natives.py` and `tools/gen_c_macros.sh`, `syntax/pygram.py` by
`compiler/polypact/generate.py`. Do not edit them, and do
not run `snakehead fmt` on this directory.

## Tests

They need the compiler built (`dune build`) and CPython 3.14. With `--compiled` the ports are compiled by Snakehead
first, and otherwise they run under CPython.

```bash
python tests/selfhost_test.py          # the printer, the effects and the VM's code
python tests/lexer_test.py
python tests/parser_port_test.py
python tests/syntax_passes_test.py
python tests/checker_parts_test.py
python tests/checker_replay_test.py    # match statements
python tests/analyses_test.py
```

What was learned, the measurements and the gaps: [self-hosting.md](../../docs/design/self-hosting.md),
[self-hosting-checker.md](../../docs/design/self-hosting-checker.md) and [self-hosting-vm.md](../../docs/design/self-hosting-vm.md).
