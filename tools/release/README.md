# Snakehead {version} for {system}

Snakehead compiles Python to C++20 and builds it into a program. It is experimental.
The documentation of this release: https://github.com/aita/snakehead/blob/{version}/docs/index.md

## Installing

Unpack the archive where you like, and put its `bin` directory on the PATH{link}. Keep the files together: `bin/snakehead` finds `runtime` and
`stdlib` beside `bin`, wherever that is. Nothing is written there: what is built is kept in {cache}.

{first}

To check the archive: `{check}`, with `SHA256SUMS` of the same release.

## What it needs

- {needs}
- **A C++20 compiler, for `run` and `build`**: {cxx}
- **None for the register VM**: `snakehead vm FILE --run`, `repl`, `test` and `build --kind=bundle` use `bin/shvm`, which is
  here ready to run. A program that imports `zlib`, `sqlite3`, `bz2`, `lzma` or `zstd`, or calls C++ of its own, needs a VM built for it:
  the first run builds that, with Python 3 and clang++.
- OCaml and Python are not needed otherwise.

## What is here

| | |
|---|---|
| `bin/` | `snakehead`, the compiler, and `shvm`, the register VM |
| `lib/standard.shbc` | the standard modules compiled for the VM, for the modules that a program loads while it runs |
| `runtime/` | the C++ that a program is compiled with |
| `stdlib/` | the standard modules, in Python |
| `cpython-compat/` | the package `snakehead` for CPython, mypy and pyright: put this directory on `PYTHONPATH` to run a program that imports it |
| `LICENSE` | Snakehead's own licence, MIT |
| `THIRD-PARTY-NOTICES.txt` | the licences of what others wrote, in the runtime, the standard modules and the two executables; CPython's is also in `runtime/LICENSE-CPYTHON` and `stdlib/LICENSE-CPYTHON` |

What you build has a `THIRD-PARTY-NOTICES.txt` of its own beside it: pass that one on with your program.
