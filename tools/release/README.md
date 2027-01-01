# Snakehead {version} for {system}

Snakehead compiles Python to C++20 and builds it into a program. It is experimental.
The documentation of this release: https://github.com/aita/snakehead/blob/{version}/docs/index.md

## Installing

{install} Nothing is written there: what is built is kept in {cache}.

{first}

To check the file: `{check}`, with `SHA256SUMS` of the same release.

## What it needs

- {needs}
- **A C++20 compiler, for `build`, and for `run` and `test` with `--native`**: {cxx}
- **None for the register VM**: `run`, `test`, `repl` and `build --vm --standalone` use the one that is
  in `bin/snakehead`. A program that imports `zlib`, `sqlite3`, `bz2`, `lzma` or `zstd`, or calls C++ of its own, needs a VM built for it,
  and so does one that loads modules compiled to C++ (`native = true` in `[load]` in its `snakehead.toml`):
  the first run builds that, with Python 3 and clang++.
- OCaml and Python are not needed otherwise.

## What is here

| | |
|---|---|
| `bin/` | `snakehead`, the compiler with the register VM in it |
| `lib/shvm` | the VM alone, which `build --vm --standalone` puts your program into; it also runs an image (`shvm FILE.shbc`) |
| `lib/standard.shbc` | the standard modules compiled for the VM, for the modules that a program loads while it runs |
| `runtime/` | the C++ that a program is compiled with |
| `stdlib/` | the standard modules, in Python |
| `cpython-compat/` | the package `snakehead` for CPython, mypy and pyright: put this directory on `PYTHONPATH` to run a program that imports it |
| `LICENSE` | Snakehead's own licence, MIT |
| `THIRD-PARTY-NOTICES.txt` | the licences of what others wrote, in the runtime, the standard modules and the two executables; CPython's is also in `runtime/LICENSE-CPYTHON` and `stdlib/LICENSE-CPYTHON` |

What you build has a `THIRD-PARTY-NOTICES.txt` of its own beside it: pass that one on with your program.
