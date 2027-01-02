# The programs the benchmarks run, and their originals

**The rule**: a program is run as its author wrote it. A form with type hints has the hints more, and nothing else. One that does
not compile so is not edited: the table says "does not build". An edit that a whole suite cannot do without is listed below with its
reason, and its figures bear a mark.

**What holds it**: `bench/originals.py` compares the syntax trees without their hints. The measuring scripts call it on each program they build, at every
run, and stop where it finds more. `tests/bench_originals_test.py` checks this repository's programs, in the CI too, and with `--fetch`
the fetched ones. A program of our own is held to the text it was reviewed with (`bench/own.json`): who edits one runs
`python bench/originals.py --offline --review` and says in the commit why.

## Where they come from

| program | origin | commit | licence, read in the checkout |
|---|---|---|---|
| are-we-fast-yet, 14 programs in Python, JavaScript, Java, C++ and Ruby | <https://github.com/smarr/are-we-fast-yet> | 18be3568b637 | several, by program (`LICENSE.md`); a file's own is in its head |
| pyperformance, 6 programs | <https://github.com/python/pyperformance> | 2ab96f98f982 | MIT (`COPYING`) |
| duum | <https://github.com/hmofet/duum> | 4eac9d5a7214 | MPL-2.0 (`LICENSE`) |
| Freedoom's levels, for duum | release 0.13.0, by SHA-256 | 3f9b264f3e3c | BSD, `COPYING.txt` in the archive |
| aobench's `ao.c` | <https://github.com/syoyo/aobench> | 590a98d00a72 | BSD-3-Clause (`COPYING`) |

They are fetched, and not in this repository. `bench/awfy/hints.json` holds names and types, no text of the suite's.

## What differed, and what was done (2026-12-31)

| program | more than hints | now |
|---|---|---|
| are-we-fast-yet without hints | the line `# snakehead: mode=python` on top of each file | gone: the option `--mode=python` |
| | `run.py`: `__import__(name)` and `getattr` became an import | **stays, marked †**: the compiler has no `__import__`, so none of the 14 would build. Two lines, run once before the timed loop |
| ... with hints, all 12 | `run.py` made the benchmark itself; `pass` became `raise NotImplementedError` in `benchmark.py` | the originals and hints |
| Richards | `== _NO_TASK` became `is None`; locals and asserts in place of `self._current_task`; two tests taken out | the same |
| CD | the red-black tree's `put`, `remove` and rotations written again; a base class `_Ordered`; `Vector` written again, half of it left out | the same |
| Havlak | `Vector`, `Dictionary` and `IdentitySet` written again; `_type` and `_nodes` filled with objects and not None; `Set.has_some` made to return its answer, which the original does not, so sets held no second copy: another amount of work | the same |
| Storage | a class `Tree` in place of lists in lists | the same |
| Bounce | the list of balls made by a comprehension | the same |
| Permute, Queens | fields that begin as None began as `[]` | the same |
| List | two asserts | the same |
| Towers | the field `_piles` began as `[]`; a local in `verify_result` | the same |
| Sieve, Mandelbrot, NBody | the harness alone | the same |
| Havlak under `bench/instructions.py`, C++ too | 50 searches for loops became 1 | 50 again: its counts are 23 times the older ones |
| pyperformance, every engine | the lines after `if __name__ == "__main__":` were a loop of ours; nqueens, nbody and chaos were called by other functions than their own | byte for byte, beside a `pyperf.py` of ours. The answers of the three that print none are checked by an untimed program (`check.py`) |
| duum | nothing | |
| node, Java, C++ and Ruby programs | nothing | |

Three did not build with their hints at first (the hints are the right ones; weaker ones only moved the error). They do since 2027-01-01, by the
compiler alone. What it lacked, in the order the programs met it (`docs/no-hints.md`, "Hints that say nothing"):

| what dynamic code did not take | where | now |
|---|---|---|
| `[None] * n` where a hint says `list[T \| None] \| None`, or `[None] * n * 2` | `Vector.__init__`, `Dictionary._resize` | the hint reaches the display |
| a `T \| None` given where a hint says `T` | Richards' packets, the tree of CD, `Vector.for_each` | the hint is read as `T \| None`, and a None passes as in CPython |
| a local that is a `T` first and a `T \| None` later, of a generic class | `y` in CD's `remove` | a `T \| None` from the start |
| a nested function with hints held as an `Any`; functions whose hints name different classes in one field | `fn` and `function` in Richards | one function type, of the classes' base, each function behind a test of its own class |
| a method of a value of a type parameter: `key.compare_to(...)` | CD's tree | looked up by what the parameter stands for |
| `==` of two values of a type parameter | `Set.contains` | as the items of a list are compared |
| a method that returns something given for a `Callable[[T], None]` | `to_remove.for_each(self._state.remove)` | what it returns is dropped |
| `class IdentitySet(Set)` of a `class Set[T]` | Havlak | the same type parameter |
| an override that takes `Any` where the base takes `T` | `IdentitySet.contains` | a bridge, as between other types |
| `return f()` of a call that gives None, in a function with `-> None` | `Set.contains` | compiles to C++ too |

The same machine, the compiler before (ceb9b8469) and after (5591a1a04). Time: with hints over without them on the compiler before, the median of the
ratios of 70, 70 and 25 pairs of processes in turns on one CPU, and the quartiles. The machine's speed moved between two levels while it was measured, so a
single time says little: milliseconds are the fastest of four turns. Instructions are of one iteration of 5, 10 and 1, with the program's start.

| program | no hints before, ms | hints before | hints now, ms | PyPy, ms | C++, ms | hints / no hints, time | instructions, no hints | with hints |
|---|---:|---|---:|---:|---:|---:|---:|---:|
| Richards | 47.6 | does not build | 46.7 | 67.3 | 30.2 | 0.96 (0.94 to 0.98) | 82.2M | 73.3M (-11%) |
| CD | 36.6 | does not build | 25.6 | 126.5 | 9.9 | 0.79 (0.78 to 0.81) | 45.9M | 35.0M (-24%) |
| Havlak | 357.1 | does not build | 300.1 | 635.5 | 87.8 | 0.85 (0.82 to 0.89) | 4,088.8M | 2,548.1M (-38%) |

At first a None was a `TypeError` where it came to such a hint. That it passes now costs the three little (the same machine, in turns on one CPU, medians of the ratios and the quartiles; 40, 36 and 15
rounds; `SNAKEHEAD_WIDER_HINTS=0` is the compiler without it):

| program | the None passes / a `TypeError` | with hints / without |
|---|---:|---:|
| Richards | 1.02 (1.00 to 1.03) | 0.98 (0.96 to 0.99) |
| CD | 1.01 (0.97 to 1.05) | 0.79 (0.76 to 0.82) |
| Havlak | 0.96 (0.91 to 1.03) | 0.80 (0.77 to 0.86) |

The tables below are of 4d79e83ae, before this.

## What it changed in the figures

The same compiler (4d79e83ae) and machine, the older programs before and after the new ones. are-we-fast-yet with hints:

| program | rewritten, ms | hints alone, ms | change | rewritten, instructions | hints alone | change |
|---|---:|---:|---:|---:|---:|---:|
| Richards | 33.7 | does not build |  | 11,863,017 | does not build |  |
| CD | 15.5 | does not build |  | 17,852,340 | does not build |  |
| Havlak | 183.7 | does not build |  | 83,846,666 | does not build |  |
| Bounce | 25.8 | 22.1 | -14% | 1,644,715 | 1,769,457 | +7.6% |
| List | 5.7 | 5.8 | +2% | 794,811 | 817,324 | +2.8% |
| Permute | 14.6 | 15.5 | +6% | 2,219,421 | 2,380,039 | +7.2% |
| Queens | 8.9 | 10.3 | +16% | 1,865,319 | 2,082,924 | +11.7% |
| Sieve | 26.7 | 26.3 | -1% | 3,427,574 | 3,427,575 | +0.0% |
| Storage | 27.2 | 25.3 | -7% | 3,384,111 | 2,139,104 | -36.8% |
| Towers | 6.9 | 7.0 | +1% | 1,116,189 | 1,173,636 | +5.1% |
| Mandelbrot | 30.7 | 30.8 | +0% | 681,974 | 681,974 | +0.0% |
| NBody | 12.2 | 12.1 | -1% | 934,992 | 934,992 | +0.0% |

Geometric mean of the nine that build: -0.1% of the time, -1.4% of the instructions.

The new programs with hints take the instructions of those without: where they build, inference had found every type that the hints
say. **What `typed` had gained over the code without hints, 1.13 times in the mean and 2.2 in CD, came from the rewriting.**

pyperformance, without hints (three runs in turns; the older programs two):

| program | edited, ms | original, ms | original / edited | Snakehead / PyPy, edited | original |
|---|---:|---:|---:|---:|---:|
| richards | 0.78 | 2.86 | 3.67 | 0.85 | 2.95 |
| nqueens | 16.67 | 17.28 | 1.04 | 0.58 | 0.61 |
| fannkuch | 40.07 | 39.85 | 0.99 | 0.66 | 0.64 |
| nbody | 4.12 | 13.97 | 3.39 | 0.65 | 2.19 |
| chaos | 2.13 | 4.40 | 2.06 | 0.36 | 0.67 |
| deltablue | 0.15 | 0.34 | 2.25 | 0.59 | 1.32 |

Geometric means of Snakehead / PyPy: 0.59 with the edited programs, 1.14 with the originals.

PyPy and CPython moved by 10% at most. This is what a user of these programs got.

**Why, and since 2027-01-01**: importing `argparse` made an `Any` of every field and every method's parameter, as its code stores attributes by names that
it computes; `pyperf.perf_counter`, a name that pyperf only imports, kept the solver of types from running at all; and `BODIES[reference]`, with a key from the
command line, made an `Any` of nbody's data. The compiler follows all three now ([flow-types.md](../docs/design/flow-types.md), 19); the programs and our `pyperf.py` are
as they were. Milliseconds a call, before and after on one machine (a Xeon at 2.1 GHz):

| program | before | now | before / PyPy | now / PyPy | VM with JIT, before | now |
|---|---:|---:|---:|---:|---:|---:|
| richards | 3.59 | 1.00 | 2.94 | 0.84 | 5.55 | 2.68 |
| nqueens | 22.71 | 24.88 | 0.60 | 0.65 | 41.70 | 41.85 |
| fannkuch | 50.25 | 49.52 | 0.65 | 0.62 | 142.58 | 142.92 |
| nbody | 17.50 | 5.17 | 2.16 | 0.65 | 55.09 | 11.79 |
| chaos | 5.62 | 3.82 | 0.67 | 0.44 | 10.49 | 9.55 |
| deltablue | 0.43 | 0.20 | 1.39 | 0.63 | 0.66 | 0.49 |

Geometric means: 1.15 of PyPy's time before, 0.63 now. (nqueens took 22.8 to 24.9 from run to run: its change is noise.) The VM with its JIT is slower than PyPy in all six, 1.49 times in the mean.

are-we-fast-yet without hints and duum run the same code as before: no change but the machine's.

## Programs of this repository that follow another's

| program | what differs |
|---|---|
| aobench (`tests/corpus/aobench.py`, `tools/bench_drafts/langs`) ‡ | a port of `ao.c`, which has no Python original: vectors are objects with operators, CPython's random numbers and not `drand48()`, one grey value a pixel and not three, a checksum and not a picture. `bench/bench.py` times `ao.c` too: 0.441 s, where our C++ takes 0.420 and Snakehead 0.476 |
| nbody (`tools/bench_drafts/langs`) ‡ | after the Benchmarks Game's; beside pyperformance's program, which was made from that one: objects and not tuples of lists, index loops and not a list of pairs, `math.sqrt` and not `** -1.5`. `bench/pyperformance` measures that program as it is |
| bintrees (`tools/bench_drafts/langs`, `bench/bintrees_gc`) ‡ | after the Benchmarks Game's. **Not compared**: its repository (salsa.debian.org) was out of reach |

‡ `bench/bench.py` marks them. The same three are in `bench/shadow_stack/`, `bench/vm_jit/` and `bench/instructions.py`.

## Our own programs

The versions of all 109 files were compared, each with the one before, and read for edits after the first. No program was rewritten to be faster. What was edited: SPDX lines
and comments; string hints to plain ones (`bintrees`, `aobench`); namespaces (`bintrees_run.cpp`); more operations (`dynamic/ops.py`); files removed at the end
(`files/text.py`, `binary.py`); two more cases of pickle (`stdlib/b_codec.py`); line breaks (`threads/large.py`, `pauses.py`); two loops tried and taken
out of a study's C++ (`any_lists/designs_kinds.inc`); the host's guard (`host_frames/drive.inc`). One case had been exchanged: `stdlib/b_more.py` measured
`dataclasses.asdict` for one commit and then `astuple`, as typed code refuses `asdict()` of fields with two types. It is measured again, in `d_only.py`:
540 ns, where CPython takes 623 and PyPy 356.

`bench/dynamic/` and `bench/dynamic/typed/` differ in hints alone (checked). `bench/any_lists/typed.py` is no such pair of `kernels.py`: its functions
are written out for each type.

Figures of older documents for programs "with hints" are of the rewritten ones; the pages that rest on them say so.
The figure of 0.4.0's release notes for 69 programs of pyperformance was made by a script that is not here, so it could not be checked.
