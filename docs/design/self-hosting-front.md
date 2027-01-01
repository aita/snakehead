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
3. `runtime/vm/build.py --embed` compiles the register VM as a library (the next section).
4. The OCaml compiler builds the Python with it, as `snakehead build` builds any program: an executable.

The compiler is not made as bytecode that the VM interprets (decided, 2027-01-01): its start alone took 4 s.

What is generated is in no commit. It is some 100 MB of C++ that would change in most of its files with every change of the
compiler, and it can be made again from the same commit. A machine without OCaml gets the compiler as a release's binary.

## The VM in the executable

`run`, `test` and `repl` run programs on the register VM. The translated compiler has it in itself: it starts itself again as
`snakehead --as-vm IMAGE ARGS`, which `snk_os::run` hands to shvm's own main before the compiler's starts. So a program runs in
a process that has nothing of the compiler but its file.

The VM's runtime and the compiler's differ in how they are compiled (the collector, the dynamic code), so both are there:
`--embed` compiles shvm's in the namespace `snakehead_vm`, and the C names with `vm_` before them, by macros alone. It is the same
VM otherwise, JIT included. `hashlib` is the one C library it has. A program that needs another, or a VM of other options (`gc`,
`[vm]`), gets one built for it as before, and `path` in `[vm]` or `SNAKEHEAD_SHVM` names one. A bundle (`--vm --standalone`) is not made of
this executable but of a small shvm: a release's `lib/shvm`, or one that is built.

The OCaml compiler has no VM in it: `Host_unix.vm_inside` says which it is.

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
(`snk_os::run`, named by `runner` in `[host]`); only what is used of it is memory.

## What is not done

- **Windows**: `snk_os.cpp` has its half for Windows, which was compiled (MinGW) and not run.
- **Link-time optimisation**: the build turns it off (`SNAKEHEAD_LTO=0`), for its link was not tried.
