# Benchmarks

Reproducible measurements behind the tagline "Python at native speed.": the compiler's output
against hand-written C++ and CPython, on programs whose output is the same, to the bit, in
every implementation ("build it now, small"; the comparison with hand-written
C++ and runs that include the collector were the two requirements).

```
python bench/bench.py              # build, check outputs, measure (5 runs per cell), print Markdown
python bench/bench.py --quick      # the small sizes only
python bench/bench.py --runs 3
```

Needs dune (the compiler is built first), clang++ (the hand-written C++ and Snakehead's
release build), and CPython 3.13 or later. Builds go to `build/bench/`.

## What is compared

| program | source CPython runs and Snakehead compiles | hand-written C++ | what it exercises |
|---|---|---|---|
| aobench | `tests/corpus/aobench.py` | `tools/bench_drafts/langs/cpp/aobench.cpp` | value types (a frozen dataclass with operators), `math`, random |
| nbody | `tools/bench_drafts/langs/snakehead/nbody.py` | `.../cpp/nbody.cpp` | float fields, a pairwise loop |
| bintrees | `tools/bench_drafts/langs/snakehead/bintrees.py` | `.../cpp/bintrees.cpp` | allocation; a stand-alone program, which collects at the safe points of its compiled code |
| bintrees, collector | `bench/bintrees_gc/` (`bintrees.py`, the driver `bintrees_run.cpp`, its CPython twin `run.py`) | `.../cpp/bintrees.cpp` | the same work driven by a host that takes `snakehead::collect_step()` after every tree, at script depth 0, as an engine does between frames |

- **C++:** `clang++ -std=c++20 -ffp-contract=off` at `-O2` and at `-O3`, the level of the release profile. The C and Rust versions in
  `tools/bench_drafts/langs` are not run here.
- **Snakehead:** `snakehead build --cc clang --release --no-debug` (the release profile: `-O3`,
  ThinLTO with lld).
- **CPython:** the same `.py` file.
- **Times** are the program's own, printed on its stderr (the work, not process start).
- **Two sizes.** Small: every implementation, CPython included, and every output must equal
  CPython's. Large: CPython is left out, and the compiled outputs must equal each other.
- **Both forms of bintrees include the collector's work** since Snakehead 0.2: a stand-alone
  program collects at the safe points of its compiled code (docs/memory.md, "The shadow
  stack"), the plain row's as it runs, the collector row's also at its host's steps after each
  tree. Under Snakehead 0.1 a stand-alone program never collected, and the plain row was
  allocation only.

`bench/re/` (`python bench/re/compare.py`) times the module `re` on common patterns against
CPython's.

`bench/host_frames/` is the speed check: loads a C++ host drives frame by frame, as an engine does (`lcg`:
draws of a generator as list indexes; `entities`: objects with int and float fields that pick, chase and strike;
`tiles`: a tile map in lists; `churn`: objects made and dropped; `pool`: objects used again through a free list), a step of
the collector after each frame. `speed.py` builds them in the release profile, compares their output with CPython's and
counts the instructions a frame under valgrind, against `figures.json`, which also holds the figures of the release
before. The CI's job `speed` fails when one is over by more than 3%; `--update` stores the new figures, for a change
whose commit says why.

`bench/dynamic/` measures code without type hints (`# snakehead: dynamic`): five small programs on the C++
path and the VM against CPython and Cython, with the instructions of a step under valgrind, and with
`--ops` those of each operation on values of no known type (`measure.py`; docs/design/dynamic-speed.md
has the figures).

`bench/awfy/`, `bench/pyperformance/` and `bench/duum/` measure whole programs without hints against PyPy: "Code without hints, against
PyPy" below.

`bench/compile_time/` times the compilers of Snakehead, Go and Rust on one program of a chosen size: "Compile time,
against Go and Rust" below.

`bench/shadow_stack/` measures something else: the cost of a shadow stack in generated code
(docs/memory.md, "A shadow stack, measured"), each program built with and without frames
(`measure.py`), and Snakehead 0.2 against 0.1 on the same programs (`versus.py`).

The other directories: `bench/collections/` and `bench/files/` time `deque` and files, to compare with CPython;
`bench/log/` counts the instructions of a log call against stored figures (the CI's job `speed` too);
`bench/threads/measure.py` measures a machine's threads in one command: how they scale and how long the collector stops them.
`bench/relations/` measures what proofs about indexes save (docs/design/relations.md); `bench/threads/` how long the
collector stops threads (docs/memory.md, "The pauses of threads"); `bench/vm_jit/` the VM's JIT
(docs/design/jit.md); `bench/selfhost.py` the port of the C++ printer (docs/design/self-hosting.md).

## Code without hints, against PyPy

The measure of code without hints is that no program is slower than under PyPy (SPEC.md section 10, 0.4). Three
scripts, for programs that are not ours:

```
python bench/awfy/measure.py       # are-we-fast-yet's 14 programs; --only NAME, --runs, --seconds, --json FILE
python bench/pyperformance/measure.py   # 43 programs of pyperformance, 70 figures; the same, --build
python bench/duum/measure.py       # duum, a Doom engine: frames a second; --frames, --runs, --no-check, --json FILE
```

All need the network at their first run: what they fetch is kept in `SNAKEHEAD_BENCH_CACHE`, or
`snakehead-bench` in the user's cache directory, and is checked by its hash at each run (`bench/fetch.py`).
No test of the CI runs them. PyPy is `PYPY`, or `pypy3` on PATH; CPython is the interpreter that runs the
script; an engine the machine lacks is left out. `--tree DIR` measures another checkout of Snakehead, its
compiler and its runtime; `--before DIR` a second one in the same turns, which tells a change from the machine's noise
(`before`, and `before, VM with JIT`).

| what is fetched | pinned at | licence |
|---|---|---|
| [are-we-fast-yet](https://github.com/smarr/are-we-fast-yet) | commit 18be3568b637 | several, by program: its `LICENSE.md` (MIT, a BSD licence and others); an edited copy keeps its file's |
| [pyperformance](https://github.com/python/pyperformance) 1.14.0 | commit 2ab96f98f982 | MIT |
| [duum](https://github.com/hmofet/duum) | commit 4eac9d5a7214 | MPL-2.0 |
| [Freedoom](https://github.com/freedoom/freedoom) 0.13.0, the levels | the SHA-256 of its archive | a BSD licence, `COPYING.txt` in the archive |

None of it is in this repository. duum's files are built as they are; are-we-fast-yet's get the line
`# snakehead: dynamic`, and `run.py` an import in place of `__import__(name)`,
or the hints of `bench/awfy/typed.json`, which holds the edits alone and not the text around them;
in pyperformance's a loop that times the calls stands in place of pyperf, for every engine: the benchmarks that need
the standard library alone, without asyncio, sockets, processes and sqlite3 (`bench/pyperformance/programs.py`).
`--build` tells which build and give CPython's results, without times. `bench/duum/` holds the
platform duum asks for (no window, no sound), the input of the run and the program that times it. Every engine
must give CPython 3.14's pictures and game state, for 1200 frames and 54 still views, before it is timed.

Figures of 2026-12-26: 0.4 at 11efba424. A virtual machine with Linux and 4 CPUs of a Xeon at 2.1 GHz, whose speed
moves by up to a third between runs, so a ratio within a tenth of 1 is no difference; clang 18, PyPy 3.11.15,
CPython 3.14.6, node 22.24. The fastest of five runs, the engines in turns.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--no-bigint`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200 (0.3.2 does not build it):

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 242.1 | 239.3, 230.7, 232.2, 242.1, 139.3 |
| VM with JIT | 180.0 | 165.5, 180.0, 91.6, 178.1, 104.0 |
| PyPy | 110.1 | 93.9, 108.9, 108.0, 110.1, 92.4 |
| CPython | 29.4 | 29.1, 27.7, 29.4, 26.1, 18.3 |

What it costs to compile: 13.0 s of the compiler alone, 1,119 KB of C++ and 1,450 KB of machine code for `engine.py`,
and 3,613 KB for the whole program.

pyperformance, milliseconds a call, the slowest against PyPy first:

| program | Snakehead | VM with JIT | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|
| unpack_sequence | 0.036 | 0.050 | 0.0000 | 0.014 | 808.84 |
| logging_silent | 0.0006 | 0.0020 | 0.0000 | 0.0006 | 68.89 |
| richards_super | 5.31 | 19.98 | 1.22 | 39.43 | 4.34 |
| pprint_pformat | 2170 | 2715 | 536 | 1215 | 4.05 |
| json_loads | 0.531 | 1.10 | 0.135 | 0.405 | 3.94 |
| pprint_safe_repr | 1034 | 1214 | 269 | 608 | 3.85 |
| meteor_contest | 197 | 203 | 55.45 | 94.56 | 3.56 |
| regex_dna | 195 | 1023 | 88.86 | 171 | 2.20 |
| richards | 2.54 | 16.95 | 1.17 | 30.30 | 2.16 |
| fannkuch | 165 | 289 | 79.29 | 287 | 2.08 |
| nqueens | 51.50 | 50.44 | 36.81 | 68.86 | 1.40 |
| go | 104 | 260 | 79.30 | 93.78 | 1.31 |
| json_dumps | 7.93 | 19.55 | 6.50 | 6.99 | 1.22 |
| regex_v8 | 22.78 | 167 | 18.70 | 17.34 | 1.22 |
| pathlib | 7.48 | 12.60 | 6.58 | 11.49 | 1.14 |
| telco | 13.37 | 47.98 | 13.07 | 5.12 | 1.02 |
| spectral_norm | 6.44 | 23.53 | 6.52 | 66.67 | 0.99 |
| chaos | 6.41 | 14.63 | 7.14 | 42.01 | 0.90 |
| barnes_hut | 170 | 279 | 268 | 709 | 0.63 |
| decimal_pi | 824 | 2800 | 1384 | 251 | 0.60 |
| float | 2.84 | 6.64 | 4.93 | 49.57 | 0.58 |
| logging_format | 0.016 | 0.033 | 0.032 | 0.050 | 0.50 |
| logging_simple | 0.013 | 0.029 | 0.027 | 0.046 | 0.49 |

The geometric mean of these 23 is 2.20 of PyPy's time, and 1.41 without unpack_sequence and logging_silent, of
which PyPy leaves out most of the work. Unfinished: nbody and gc_traversal, whose loops here have changed since,
are still to be timed again. Not in the table either: regex_effbot builds and fails (an AttributeError), and
19 programs do not build:
argparse, base64, bpe_tokeniser, comprehensions, coroutines, deepcopy, deltablue, gc_collect, generators, hexiom, mdp, pickle, pidigits, pyflate, raytrace, regex_compile, scimark, typing_runtime_protocols, xml_etree. decimal_factorial is not measured: it takes more than five minutes, as the product
of large decimals is quadratic.

are-we-fast-yet, milliseconds an iteration:

| program | inner | Snakehead | 0.3.2 | typed | VM with JIT | PyPy | CPython | node | C++ | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ | Snakehead / 0.3.2 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 498.1 | 1240.7 | 45.1 | 494.3 | 76.4 | 1522.2 | 52.4 | 33.0 | 6.52 | 9.51 | 11.04 | 1.37 | 0.40 |
| DeltaBlue | 6000 | 54.5 | 78.5 |  | 86.7 | 45.9 | 200.2 | 8.1 | 6.6 | 1.19 | 6.69 |  |  | 0.69 |
| Json | 60 | does not build | does not build |  | 364.5 | 72.8 | 395.3 | 36.2 | 18.3 |  |  |  |  |  |
| CD | 100 | 100.0 | 112.8 | 58.7 | 242.7 | 126.9 | 719.9 | 29.3 | 14.4 | 0.79 | 3.41 | 1.70 | 4.08 | 0.89 |
| Havlak | 15 | 712.4 | 1567.3 | 666.6 | 1022.7 | 533.8 | 2801.4 | 124.4 | 91.8 | 1.33 | 5.73 | 1.07 | 7.26 | 0.45 |
| Bounce | 3000 | 28.6 | 141.8 | 28.0 | 200.6 | 59.0 | 2636.1 | 57.5 | 25.9 | 0.49 | 0.50 | 1.02 | 1.08 | 0.20 |
| List | 300 | 7.8 | 18.6 | 7.7 | 25.1 | 121.8 | 164.1 | 8.8 | 4.2 | 0.06 | 0.89 | 1.02 | 1.84 | 0.42 |
| Permute | 300 | 24.0 | 61.5 | 21.5 | 164.9 | 135.5 | 418.3 | 13.1 | 5.4 | 0.18 | 1.84 | 1.12 | 3.96 | 0.39 |
| Queens | 600 | 16.6 | 90.2 | 14.5 | 205.2 | 86.9 | 438.4 | 21.2 | 6.3 | 0.19 | 0.78 | 1.15 | 2.29 | 0.18 |
| Sieve | 2000 | 31.2 | 39.0 | 30.4 | 74.5 | 63.5 | 928.3 | 48.8 | 21.8 | 0.49 | 0.64 | 1.03 | 1.39 | 0.80 |
| Storage | 200 | 78.8 | 93.5 | 78.8 | 94.1 | 65.4 | 267.3 | 20.1 | 43.8 | 1.20 | 3.92 | 1.00 | 1.80 | 0.84 |
| Towers | 150 | 13.7 | 72.7 | 13.4 | 71.7 | 130.6 | 216.0 | 9.6 | 6.6 | 0.10 | 1.42 | 1.02 | 2.04 | 0.19 |
| Mandelbrot | 500 | 42.6 | 115.6 | 42.8 | 83.8 | 48.6 | 690.2 | 40.2 | 40.8 | 0.88 | 1.06 | 0.99 | 1.05 | 0.37 |
| NBody | 250000 | 15.2 | 384.0 | 15.2 | 59.3 | 108.9 | 1082.1 | 19.4 | 12.2 | 0.14 | 0.78 | 1.00 | 1.25 | 0.04 |

Geometric means: 0.48 of PyPy's time, 1.82 of node's and 0.35 of 0.3.2's (13 programs), 1.32 of the typed programs'
(12); the typed programs take 2.03 of C++'s. Four programs are slower than under PyPy. Json does not build: the
compiler compares two types that hold themselves and runs out of its stack ("Out of memory").

The most memory a process of five iterations holds, MB:

| program | Snakehead | 0.3.2 | typed | VM with JIT | PyPy | CPython | node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 6.2 | 6.2 | 5.1 | 12.6 | 191.0 | 12.8 | 45.9 | 3.8 |
| DeltaBlue | 29.7 | 22.7 |  | 44.4 | 223.1 | 41.6 | 87.2 | 6.8 |
| Json |  |  |  | 15.3 | 210.3 | 13.7 | 51.9 | 4.1 |
| CD | 8.6 | 7.0 | 7.5 | 14.8 | 210.6 | 17.6 | 60.3 | 4.3 |
| Havlak | 48.3 | 38.3 | 45.9 | 53.6 | 688.0 | 32.0 | 93.8 | 7.4 |
| Bounce | 6.6 | 6.0 | 6.7 | 12.9 | 190.2 | 12.0 | 47.4 | 3.7 |
| List | 6.4 | 5.8 | 5.6 | 13.4 | 190.6 | 12.1 | 44.4 | 3.8 |
| Permute | 4.2 | 5.0 | 4.2 | 11.1 | 190.8 | 11.9 | 43.6 | 4.0 |
| Queens | 6.5 | 6.0 | 6.7 | 13.5 | 190.3 | 12.1 | 46.0 | 3.8 |
| Sieve | 6.4 | 5.9 | 6.4 | 13.3 | 189.9 | 12.1 | 44.5 | 3.8 |
| Storage | 7.6 | 7.0 | 7.4 | 14.1 | 196.7 | 12.5 | 74.9 | 4.2 |
| Towers | 4.5 | 5.2 | 4.6 | 11.0 | 189.9 | 12.1 | 44.2 | 3.8 |
| Mandelbrot | 4.2 | 4.8 | 4.1 | 11.0 | 189.5 | 12.1 | 44.1 | 3.7 |
| NBody | 4.4 | 6.0 | 4.1 | 11.1 | 190.0 | 12.5 | 44.7 | 3.7 |

### With the types of the whole program solved first

0.4 at 81f040db1, 2026-12-27, the same machine, the fastest of three runs. are-we-fast-yet, milliseconds an iteration: none is
slower than under PyPy, and all 14 build; 0.33 of its time on (geometric) average.

| program | Snakehead | PyPy | Snakehead / PyPy |
|---|---:|---:|---:|
| Mandelbrot | 30.13 | 35.46 | 0.85 |
| Richards | 54.86 | 68.83 | 0.80 |
| Havlak | 451 | 627 | 0.72 |
| Bounce | 35.81 | 58.02 | 0.62 |
| DeltaBlue | 30.71 | 52.45 | 0.59 |
| Json | 42.80 | 79.76 | 0.54 |
| Storage | 33.76 | 67.40 | 0.50 |
| Sieve | 30.36 | 61.54 | 0.49 |
| CD | 62.69 | 134 | 0.47 |
| Permute | 25.62 | 135 | 0.19 |
| Queens | 13.39 | 87.60 | 0.15 |
| Towers | 14.78 | 139 | 0.11 |
| NBody | 11.95 | 113 | 0.11 |
| List | 8.10 | 134 | 0.06 |

pyperformance, milliseconds a call; 0.91 of PyPy's time without unpack_sequence, logging_silent and gc_traversal, whose
ratios say little (PyPy leaves out the work of the first two, and the third times one call of the collector):

| program | Snakehead | PyPy | Snakehead / PyPy |
|---|---:|---:|---:|
| unpack_sequence | 0.041 | 0.00004 | 925.95 |
| logging_silent | 0.00059 | 0.00001 | 84.43 |
| pprint_pformat | 1784 | 498 | 3.58 |
| json_loads | 0.430 | 0.128 | 3.35 |
| pprint_safe_repr | 761 | 259 | 2.94 |
| meteor_contest | 129 | 54.53 | 2.37 |
| regex_dna | 147 | 81.71 | 1.79 |
| json_dumps | 8.28 | 6.05 | 1.37 |
| pathlib | 7.64 | 5.72 | 1.34 |
| richards_super | 1.07 | 1.01 | 1.06 |
| richards | 1.20 | 1.18 | 1.02 |
| nqueens | 33.39 | 35.95 | 0.93 |
| telco | 11.56 | 12.91 | 0.90 |
| regex_v8 | 17.51 | 20.43 | 0.86 |
| chaos | 5.42 | 7.38 | 0.73 |
| fannkuch | 51.66 | 75.36 | 0.69 |
| nbody | 4.89 | 7.71 | 0.63 |
| float | 3.08 | 5.18 | 0.60 |
| barnes_hut | 146 | 285 | 0.51 |
| spectral_norm | 3.47 | 7.09 | 0.49 |
| decimal_pi | 669 | 1459 | 0.46 |
| logging_simple | 0.011 | 0.027 | 0.40 |
| logging_format | 0.014 | 0.038 | 0.37 |
| go | 21.57 | 115 | 0.19 |
| gc_traversal | 0.013 | 1.66 | 0.01 |

## Compile time, against Go and Rust

```
python bench/compile_time/measure.py    # --sizes, --only, --limit, --tree DIR, --json FILE
```

`generate.py` writes one program of a chosen size in Python with and without hints, in Go and in Rust: modules of 750 lines
with classes, a method that is overridden, lists, dicts, and calls into earlier modules. Lines are those of the Python;
Go's text has a third more, Rust's a half more. `edit` is the build again after one line has changed. Go's `check` is `go vet`,
Rust's `cargo check`.

0.4 at 81f040db1, 2026-12-27; a Xeon at 2.1 GHz with 4 CPUs, clang 18, Go 1.27.5, Rust 1.97.0. Seconds of the clock, one
run each, so a tenth or two is noise; the memory is that of the largest process.

| | lines | check | image for the VM | build | build, edit | release | release, edit | MB, build |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Snakehead, hints | 1,000 | 0.15 | 0.07 | 2.37 | 2.75 | 8.18 | 8.38 | 205 |
| Snakehead, hints | 10,000 | 0.78 | 0.36 | 8.20 | 4.87 | 25.2 | 9.74 | 205 |
| Snakehead, hints | 50,000 | 3.89 | 2.60 | 39.9 | 9.58 | 127.4 | 17.1 | 438 |
| Snakehead, hints | 100,000 | 7.44 | 6.20 | 77.9 | 20.4 | 275.9 | 26.4 | 856 |
| Snakehead, no hints | 1,000 | 0.18 | 0.11 | 2.43 | 2.58 | 8.28 | 8.58 | 205 |
| Snakehead, no hints | 5,000 | 2.68 | 2.61 | 11.8 | 7.23 | 33.3 | 19.4 | 342 |
| Snakehead, no hints | 10,000 | 8.86 | 7.86 | 29.7 | 15.3 | 86.3 | 47.0 | 456 |
| Go | 1,000 | 0.16 |  | 0.29 | 0.29 |  |  | 63 |
| Go | 10,000 | 0.82 |  | 0.99 | 0.45 |  |  | 69 |
| Go | 50,000 | 3.99 |  | 4.05 | 0.76 |  |  | 109 |
| Go | 100,000 | 8.15 |  | 8.83 | 1.00 |  |  | 156 |
| Rust | 1,000 | 0.22 |  | 0.51 | 0.26 | 0.96 | 0.95 | 145 |
| Rust | 10,000 | 1.08 |  | 1.98 | 0.43 | 3.42 | 3.24 | 249 |
| Rust | 50,000 | 5.45 |  | 9.76 | 1.65 | 15.8 | 15.4 | 773 |
| Rust | 100,000 | 10.8 |  | 24.4 | 3.75 | 41.5 | 39.2 | 1396 |

Without hints `check` alone takes 45 s at 20,000 lines and 237 s at 50,000.

## Results (one run of the script)

(Measured with the C++ and the release profile at `-O2`: the C++ column is the script's `-O2` one. The plain
bintrees is from before stand-alone programs collected; what it takes since is in docs/memory.md, "The cost of 0.2's
collection".)

Windows 11, Ryzen 9 8945HS (16 logical CPUs), clang 18.1.7, CPython 3.14.4. Five runs per cell:
median (fastest). Seconds.

| program | size | C++ | Snakehead | Snakehead / C++ |
|---|---|---|---|---|
| aobench | 256×256, 2×2 | 0.612 (0.559) | 0.608 (0.573) | 0.99 |
| nbody | 5,000,000 steps | 0.309 (0.299) | 0.393 (0.384) | 1.27 |
| bintrees (collector never runs) | depth 18 | 4.60 (4.16) | 1.82 (1.38) | 0.39 |
| **bintrees, collector** | depth 18 | 3.16 (2.60) | 3.18 (2.87) | **1.01** |

The collector run of depth 18: 349,521 collector steps, 10 collections, about 20 MB live at
the end (791 pages of 64 KiB).

At the small sizes (one CPython run), CPython took 0.23 s for aobench 32×32, 0.14 s for
20,000 n-body steps and 0.25 s for bintrees depth 12 with
the driver; the compiled programs took 0.001 to 0.045 s, so CPython was about 50 to 150 times
slower (the small sizes are short, so these ratios are rough).

What the numbers say, and what they do not:

- On these programs Snakehead's output runs at the speed of hand-written C++ with clang:
  within 1% on aobench and on bintrees with the collector, 27% slower
  on n-body (list index checks the compiler cannot yet prove away).
- The hand-written bintrees uses `std::unique_ptr`, so its time is largely the Windows heap's
  `malloc`/`free`; on Linux glibc's allocator would change that row.
- One machine, one run of the script, Windows only; no MSVC, Linux or WebAssembly column yet.
  The numbers move by about 10% between runs (the bracketed fastest runs show it).
- Four programs are not a suite. Programs with strings, dicts and deep call graphs (the kind
  a compiler written in Snakehead would be) are not measured.
