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
compiler and its runtime; `--before DIR` a second one in the same turns, which tells a change from the machine's noise.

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

Figures of 2026-12-26: 0.4 at 056dfbb70. A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--no-bigint`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200, three runs in turns:

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 225.5 | 219.8, 223.5, 225.5 |
| no-bigint | 278.8 | 272.4, 278.8, 277.4 |
| VM with JIT | 32.3 | 30.4, 31.9, 32.3 |
| VM | 27.3 | 26.9, 27.3, 26.8 |
| CPython | 42.0 | 40.4, 42.0, 41.8 |
| PyPy | 168.3 | 168.3, 166.8, 167.8 |

(The JIT gained on dynamic code since, 2026-12-26: duum's `VM with JIT` is at 100 to 160 frames a second, Richards at 347 ms,
CD at 130; [docs/design/jit.md](../docs/design/jit.md), "Dynamic calls". The tables here are the older run.)

What it costs to compile: 6.5 s of the compiler alone, 1,145 KB of C++ and 1,395 KB of machine code for `engine.py`,
and 3,397 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|
| richards | 3.36 | 3.03 | 19.02 | 20.53 | 0.91 | 24.72 | 3.69 |
| nqueens | 49.07 | 48.54 | 55.27 | 58.17 | 28.94 | 52.50 | 1.70 |
| fannkuch | 185.86 | 171.83 | 705.68 | 764.81 | 61.24 | 216.68 | 3.03 |
| nbody | 3.75 | 3.78 | 8.13 | 24.01 | 6.39 | 54.34 | 0.59 |
| chaos | 9.77 | 10.05 | 25.00 | 37.34 | 6.12 | 34.10 | 1.60 |
| deltablue | does not build | does not build | does not build | does not build | 0.26 | 1.67 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.78 of PyPy's time.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 407.5 | 38.4 | 397.4 | 1326.8 | 1672.7 | 60.2 | 1139.9 | 41.8 | 29.0 | 26.2 | 1219.8 | 6.77 | 9.75 | 10.60 | 1.47 |
| DeltaBlue | 6000 | 52.4 |  | 46.6 | 151.1 | 152.0 | 40.2 | 163.5 | 7.4 | 5.8 | 5.7 | 181.3 | 1.30 | 7.13 |  |  |
| Json | 60 | does not build |  | does not build | does not build | does not build | 63.0 | 300.0 | 26.4 | 31.6 | 15.2 | 506.7 |  |  |  |  |
| CD | 100 | 88.1 | 45.9 | 82.1 | 327.8 | 483.7 | 108.4 | 538.9 | 23.4 | 10.8 | 10.7 | 666.6 | 0.81 | 3.77 | 1.92 | 4.30 |
| Havlak | 15 | 676.9 | 529.0 | 651.0 | fails | fails | 446.1 | 2159.9 | 101.6 | 39.5 | 70.5 | 2164.1 | 1.52 | 6.66 | 1.28 | 7.51 |
| Bounce | 3000 | 137.6 | 52.0 | 107.9 | 850.5 | 857.6 | 48.9 | 1896.0 | 49.2 | 20.5 | 21.3 | 1588.4 | 2.82 | 2.80 | 2.65 | 2.44 |
| List | 300 | 14.4 | 6.0 | 14.5 | 44.8 | 115.4 | 112.6 | 128.9 | 7.3 | 5.0 | 3.2 | 174.0 | 0.13 | 1.97 | 2.39 | 1.87 |
| Permute | 300 | 51.1 | 19.4 | 39.3 | 163.3 | 313.4 | 109.9 | 319.0 | 11.4 | 6.3 | 4.2 | 325.9 | 0.46 | 4.47 | 2.63 | 4.67 |
| Queens | 600 | 73.4 | 11.5 | 55.4 | 66.4 | 367.7 | 74.7 | 339.4 | 17.0 | 8.7 | 5.4 | 489.6 | 0.98 | 4.31 | 6.38 | 2.13 |
| Sieve | 2000 | 31.5 | 24.8 | 18.9 | 66.2 | 256.4 | 56.2 | 694.2 | 40.3 | 15.4 | 18.0 | 1021.6 | 0.56 | 0.78 | 1.27 | 1.38 |
| Storage | 200 | 60.6 | 61.8 | 60.5 | 76.0 | 115.9 | 53.9 | 218.5 | 16.8 | 8.9 | 34.3 | 219.7 | 1.12 | 3.61 | 0.98 | 1.80 |
| Towers | 150 | 57.7 | 12.3 | 38.9 | 51.8 | 162.4 | 108.7 | 170.9 | 8.6 | 4.6 | 5.6 | 231.2 | 0.53 | 6.73 | 4.68 | 2.20 |
| Mandelbrot | 500 | 94.5 | 31.8 | 90.3 | 139.0 | 463.4 | 36.7 | 536.0 | 30.0 | 34.8 | 30.9 | 671.3 | 2.58 | 3.15 | 2.97 | 1.03 |
| NBody | 250000 | 153.8 | 12.4 | 117.0 | 246.2 | 711.5 | 92.6 | 820.8 | 14.4 | 11.9 | 9.6 | 1320.4 | 1.66 | 10.65 | 12.42 | 1.30 |

Geometric means: 1.07 of PyPy's time and 4.18 of node's (13 programs), 3.03 of the typed programs' (12); the typed
programs take 2.24 of C++'s. Seven programs are slower than under PyPy. Json does not build: its `json.py` takes `str()`
of an object whose class has no `__str__` ("printing a _JsonValue is not supported yet"). Havlak fails on the VM with a
RecursionError: `sys.setrecursionlimit(1500)` does not raise the VM's limit.

The most memory a process of five iterations holds, MB:

| program | Snakehead | typed | no-bigint | VM with JIT | PyPy | node | java | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 6.3 | 5.1 | 6.2 | 8.0 | 315.6 | 46.1 | 48.1 | 3.8 |
| DeltaBlue | 27.4 |  | 31.1 | 36.9 | 337.0 | 87.0 | 77.7 | 6.7 |
| Json |  |  |  |  | 330.4 | 51.3 | 188.0 | 4.2 |
| CD | 8.4 | 7.5 | 8.2 | 10.4 | 334.3 | 61.5 | 156.4 | 4.2 |
| Havlak | 48.0 | 44.0 | 47.9 |  | 586.4 | 94.6 | 325.9 | 7.5 |
| Bounce | 7.0 | 6.6 | 7.2 | 8.7 | 314.8 | 47.9 | 88.5 | 3.8 |
| List | 6.8 | 5.5 | 6.7 | 8.6 | 314.9 | 44.4 | 46.1 | 3.7 |
| Permute | 4.9 | 4.2 | 4.8 | 6.5 | 315.5 | 43.5 | 45.1 | 3.8 |
| Queens | 7.1 | 6.5 | 7.1 | 9.2 | 314.9 | 46.0 | 50.3 | 3.7 |
| Sieve | 7.1 | 6.4 | 7.0 | 8.7 | 314.2 | 44.4 | 83.9 | 3.7 |
| Storage | 7.8 | 7.4 | 7.9 | 9.7 | 317.8 | 75.1 | 174.4 | 4.1 |
| Towers | 5.3 | 4.5 | 5.2 | 6.8 | 314.3 | 44.4 | 48.8 | 3.8 |
| Mandelbrot | 4.8 | 4.1 | 4.7 | 6.4 | 192.2 | 44.3 | 44.5 | 3.8 |
| NBody | 7.1 | 4.1 | 6.9 | 8.8 | 314.8 | 44.7 | 45.7 | 3.9 |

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
