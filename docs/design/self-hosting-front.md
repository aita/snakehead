# Self-hosting: the distributed compiler, translated from its OCaml

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: being built** (2026-12-31).

The `snakehead` that is distributed is to be a program of Snakehead: the compiler's OCaml translated to Python by
[python_of_ocaml](../../compiler/ocaml/tools/python_of_ocaml/README.md), and compiled by Snakehead. The OCaml stays, as the source
that is edited and as what makes the first build.

## The build

```bash
python tools/self_host.py                 # build/self-host/snakehead
python tests/self_host_test.py            # its answers against the OCaml's
```

1. `dune` builds the OCaml compiler and the translator.
2. The translator writes the whole compiler as Python: the front end, the lowering, the C++ and the bytecode generators, the
   formatter, the driver, the terminal and the commands. Nothing of it may be left untranslated.
3. The OCaml compiler builds that Python, as `snakehead build` builds any program: to an executable, or with
   `--kind bundle` to the register VM and the image in one file.

What is generated is in no commit. It is some 100 MB of C++ that would change in most of its files with every change of the
compiler, and it can be made again from the same commit. A machine without OCaml gets the compiler as a release's binary.

## What the compiler's OCaml may use

What the translator takes (its README lists it), and:

- the system through `Host_unix` (`compiler/ocaml/src/host/`), the one module that uses `Unix`, threads and C. The
  translation has `runtime/host_unix.py` in its place, over `os` and the few functions of `runtime/host/snk_os.hpp`;
- `Syntax.Json` for JSON and `Syntax.Find` for what `Str` was used for. `Str`, `Yojson`, `Thread` and `Obj` are not
  translated.

`python tools/self_host.py --translate` lists what it could not translate, each with its place, and then fails.
`--check` has Snakehead check the Python too, which finds what the subset does not take.

## The stack

The compiler's functions call themselves as deep as what they read is nested, and once for each statement of a long body.
OCaml gives its programs a stack of a gigabyte. The translated compiler's `main` runs on a thread whose stack is as large
(`snk_os::run`, named by `build(runner=...)`); only what is used of it is memory.

## What is not done

- **Windows**: `snk_os.cpp` has its half for Windows, which was compiled (MinGW) and not run.
- **Link-time optimisation**: the build turns it off (`SNAKEHEAD_LTO=0`), for its link was not tried.
