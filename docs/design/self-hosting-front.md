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

## The files of the standard modules

The compiler keeps what it made of the standard modules (check-cache.md, 13). The OCaml writes those values by `Marshal`, which
knows no types. `Driver.Tree_bytes` is the one module that does so, and the translator writes, in the place of a call of it, the
functions that write and read a value of just that type (python_of_ocaml's README, "A value as bytes"). The files of the two
compilers are in directories of different names.

## Time and memory

Measured 2027-01-01 on four processors, three commands at once, nothing else running; the CPU time of whole processes over the 2,923
programs of `tests/cases` and `tests/rejects`, against the OCaml compiler's, without the files of the standard modules
(`SNAKEHEAD_NO_CACHE=1`):

| `SNAKEHEAD_GC_PACE` | `check` | `emit cpp` | the largest peak |
|---|---:|---:|---:|
| OCaml | 200 s | 329 s | 252 MB |
| the default | 1.31 | 1.41 | 727 MB |
| 4 | 1.26 | 1.33 | 963 MB |
| 8 | 1.18 | 1.25 | 1396 MB |

Programs that take the OCaml less than 20 ms take the translated compiler 0.84 of its time; those that take it more than half a second,
1.56. With ints of any size (`--int big`) it is 4 to 8% slower, and OCaml's ints have 63 bits: so it is built with `--int 64`.

A mark of the collector waits for twice what is live, and while little is live for eight times that but no more than 64 MiB. A compiler gains by a
larger bound (every second of the 174 programs that take the OCaml more than 0.35 s):

| the bound | `check` | `emit cpp` | the largest peak |
|---|---:|---:|---:|
| 64 MiB | 1.53 | 1.55 | 726 MB |
| 256 MiB, what it has (`snk_os.cpp`) | 1.38 | 1.38 | 760 MB |
| 512 MiB | 1.33 | 1.31 | 982 MB |
| 1024 MiB | 1.30 | 1.29 | 1437 MB |

(Decided, 2027-01-01: no program of these is to take a gigabyte.) All 2,954 of them, with what it has: at most 585 MiB for `check`, 756 for
`emit cpp`; the median 57 and 63. Where the rest of the time goes: [checker-speed.md](checker-speed.md).

With the files of the standard modules there (the 493 programs that every sixth of those is, the OCaml without the files being 1):

| | `check` | `emit cpp` | `check`, the programs that take the OCaml 0.1 to 0.5 s |
|---|---:|---:|---:|
| OCaml with them | 0.94 | 0.96 | 0.85 |
| translated, without | 1.24 | 1.31 | 1.31 |
| translated, with them | 1.14 | 1.23 | 1.08 |

Where they are not there yet they are made on the spot, which costs the first program that imports such modules twice to three times its
time, by either compiler: so a release brings them.

### The moving collector

It is built with `gc = "generational"` ([memory.md](../memory.md); `tools/self_host.py --gc incremental` has the other, which the tables above are of).
Measured 2027-01-02: every sixth program (496, then 499), two at once, the OCaml being 1; the peaks are of all of them (2,974, then 2,993). The
first two rows are of the night before 0.5 froze, whose inference took more; the third is after the inference and the translator were made faster:

| | `check` | `emit cpp` | peak, `check` | peak, `emit cpp` |
|---|---:|---:|---:|---:|
| incremental, before | 1.21 | 1.31 | 847 MiB | 1053 MiB |
| generational, before | 1.18 | 1.21 | 672 MiB | 848 MiB |
| generational | 1.17 | 1.20 | 564 MiB | 680 MiB |

So the other collector took one program, `std_urllib_request`, past the gigabyte. The largest is now `dynamic_paths_files`. Small
programs are a little slower with the moving one (those below 0.1 s, at the state before: 1.00 for 0.93 of the OCaml's time in `check`, 1.07 for 1.02 in `emit cpp`).

A function that `Moves` (`lower/shadow.ml`) finds a reference in that no slot holds runs without collections, with all that it calls: one that wrote
every module's C++ took the peak from 345 to 1470 MiB. `SNAKEHEAD_MOVE_AUDIT=1` and `emit cpp` of the translated compiler list them: look there first
when a peak has grown.

The build (four processors, 16 GB): 12 to 20 minutes; 68 MB by clang 18. The OCaml compiler is 32 MB.

## What is not done

- **Link-time optimisation**: the build turns it off (`SNAKEHEAD_LTO=0`), for its link was not tried.
- **Profile-guided optimisation**: the build by a run of `emit cpp` gives the same output and takes 1.13 for 1.23 of the OCaml's time in `check`, 1.07 for
  1.20 in `emit cpp` (247 programs, the moving collector). A release does not do it yet: the build takes twice as long.
