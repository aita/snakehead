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
python bench/pyperformance/measure.py   # six programs of pyperformance; the same options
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
in pyperformance's a loop that times the calls stands in place of pyperf, for every engine. `bench/duum/` holds the
platform duum asks for (no window, no sound), the input of the run and the program that times it. Every engine
must give CPython 3.14's pictures and game state, for 1200 frames and 54 still views, before it is timed.

Figures of 2026-12-26: 0.4 at a17fbee9f. A virtual machine with Linux and 4 CPUs of a Xeon at 2.1 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--no-bigint`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200, three runs in turns:

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 239.6 | 205.7, 239.6, 238.2 |
| no-bigint | 316.1 | 311.9, 313.5, 316.1 |
| VM with JIT | 176.3 | 163.3, 176.3, 148.8 |
| VM | 50.1 | 47.5, 50.1, 49.1 |
| CPython | 29.8 | 29.8, 29.5, 29.1 |
| PyPy | 131.2 | 131.2, 127.6, 126.9 |

What it costs to compile: 9.7 s of the compiler alone, 1,166 KB of C++ and 1,475 KB of machine code for `engine.py`,
and 3,627 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|
| richards | 2.52 | 2.09 | 16.17 | 27.35 | 1.17 | 31.43 | 2.16 |
| nqueens | 67.20 | 64.83 | 78.26 | 102.67 | 36.87 | 70.04 | 1.82 |
| fannkuch | 167.73 | 147.76 | 1012.93 | 1057.03 | 78.43 | 289.98 | 2.14 |
| nbody | 4.61 | 4.60 | 10.31 | 32.35 | 7.95 | 73.69 | 0.58 |
| chaos | 10.43 | 9.49 | 16.92 | 49.87 | 7.27 | 45.32 | 1.43 |
| deltablue | does not build | does not build | does not build | does not build | 0.31 | 2.05 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.48 of PyPy's time.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 540.9 | 47.9 | 500.9 | 488.4 | 2291.7 | 79.4 | 1521.5 | 55.4 | 39.4 | 38.1 | 1914.8 | 6.81 | 9.77 | 11.29 | 1.26 |
| DeltaBlue | 6000 | 60.0 |  | 48.8 | 79.9 | 184.1 | 49.0 | 218.7 | 11.0 | 7.4 | 7.5 | 255.5 | 1.22 | 5.47 |  |  |
| Json | 60 | does not build |  | does not build | does not build | does not build | 78.5 | 383.4 | 31.9 | 35.3 | 18.4 | 679.3 |  |  |  |  |
| CD | 100 | 107.7 | 58.6 | 102.8 | 173.2 | 645.2 | 128.3 | 681.7 | 29.3 | 13.9 | 13.9 | 878.5 | 0.84 | 3.67 | 1.84 | 4.23 |
| Havlak | 15 | 776.6 | 723.6 | 692.1 | 980.5 | 1894.3 | 596.1 | 2803.3 | 119.2 | 49.4 | 93.0 | 3052.6 | 1.30 | 6.52 | 1.07 | 7.78 |
| Bounce | 3000 | 89.5 | 51.3 | 48.6 | 256.8 | 1152.8 | 60.2 | 2423.1 | 57.0 | 28.1 | 26.9 | 2079.8 | 1.48 | 1.57 | 1.75 | 1.91 |
| List | 300 | 17.4 | 8.2 | 17.7 | 30.6 | 163.0 | 134.4 | 164.4 | 10.5 | 7.2 | 4.6 | 223.1 | 0.13 | 1.66 | 2.11 | 1.78 |
| Permute | 300 | 64.7 | 23.8 | 46.9 | 63.5 | 418.6 | 144.3 | 419.9 | 14.1 | 6.9 | 5.2 | 423.6 | 0.45 | 4.58 | 2.72 | 4.58 |
| Queens | 600 | 94.5 | 16.0 | 69.0 | 86.1 | 498.6 | 85.3 | 433.6 | 23.4 | 11.6 | 7.2 | 639.8 | 1.11 | 4.04 | 5.91 | 2.21 |
| Sieve | 2000 | 42.3 | 32.8 | 23.8 | 80.0 | 315.7 | 68.1 | 938.1 | 53.5 | 21.5 | 23.3 | 1373.2 | 0.62 | 0.79 | 1.29 | 1.41 |
| Storage | 200 | 77.4 | 85.5 | 73.1 | 99.3 | 141.9 | 65.4 | 274.2 | 19.1 | 11.5 | 45.1 | 318.4 | 1.18 | 4.06 | 0.90 | 1.90 |
| Towers | 150 | 62.0 | 14.0 | 42.3 | 66.2 | 218.8 | 143.3 | 228.5 | 10.6 | 5.8 | 6.8 | 306.2 | 0.43 | 5.85 | 4.42 | 2.07 |
| Mandelbrot | 500 | 45.0 | 47.9 | 49.5 | 96.0 | 203.4 | 53.8 | 702.8 | 40.9 | 47.4 | 45.1 | 1072.4 | 0.84 | 1.10 | 0.94 | 1.06 |
| NBody | 250000 | 152.6 | 16.2 | 111.3 | 190.0 | 832.9 | 110.7 | 1089.9 | 20.8 | 16.2 | 13.4 | 2061.8 | 1.38 | 7.35 | 9.40 | 1.21 |

Geometric means: 0.92 of PyPy's time and 3.44 of node's (13 programs), 2.50 of the typed programs' (12); the typed
programs take 2.16 of C++'s. The VM with its JIT takes 1.40 of the compiled programs' time, 1.28 of PyPy's, and 0.28 of
its own without it (13). Seven programs are slower than under PyPy. Json does not build: its `json.py` takes `str()` of an
object whose class has no `__str__` ("printing a _JsonValue is not supported yet").

The most memory a process of five iterations holds, MB:

| program | Snakehead | typed | no-bigint | VM with JIT | PyPy | node | java | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 6.3 | 5.1 | 6.3 | 12.6 | 190.8 | 45.9 | 48.5 | 3.8 |
| DeltaBlue | 29.5 |  | 29.4 | 44.5 | 223.0 | 86.9 | 77.1 | 6.8 |
| Json |  |  |  |  | 210.3 | 51.7 | 187.9 | 4.3 |
| CD | 8.5 | 7.5 | 8.4 | 14.9 | 210.6 | 60.4 | 167.0 | 4.3 |
| Havlak | 48.3 | 44.5 | 49.6 | 57.0 | 687.9 | 94.0 | 307.3 | 7.5 |
| Bounce | 7.2 | 6.7 | 7.1 | 13.6 | 190.2 | 47.4 | 88.4 | 3.9 |
| List | 6.9 | 5.5 | 6.7 | 13.3 | 190.5 | 44.3 | 46.4 | 3.7 |
| Permute | 5.0 | 4.2 | 4.9 | 11.3 | 190.6 | 43.5 | 45.0 | 4.0 |
| Queens | 7.3 | 6.7 | 7.3 | 13.6 | 190.2 | 46.2 | 50.2 | 3.9 |
| Sieve | 7.0 | 6.5 | 7.0 | 13.4 | 189.6 | 44.7 | 84.2 | 3.9 |
| Storage | 8.1 | 7.4 | 7.8 | 14.0 | 196.7 | 75.0 | 174.2 | 4.1 |
| Towers | 5.4 | 4.5 | 5.2 | 11.6 | 189.6 | 43.9 | 47.7 | 3.8 |
| Mandelbrot | 4.7 | 4.1 | 4.6 | 11.1 | 189.3 | 44.5 | 45.0 | 4.0 |
| NBody | 4.8 | 4.1 | 4.6 | 11.1 | 189.9 | 44.8 | 45.9 | 3.8 |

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
