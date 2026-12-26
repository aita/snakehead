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

Figures of 2026-12-26: 0.4 at a879d0893. A virtual machine with Linux and 4 CPUs of a Xeon at 2.1 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--no-bigint`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200, three runs in turns:

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 241.3 | 241.3, 240.6, 205.9 |
| no-bigint | 333.3 | 256.6, 333.3, 262.2 |
| VM with JIT | 66.6 | 65.1, 66.6, 64.1 |
| VM | 50.2 | 49.3, 50.2, 39.4 |
| CPython | 28.8 | 28.8, 28.1, 19.0 |
| PyPy | 104.0 | 99.4, 97.6, 104.0 |

The JIT does not compile a comparison of an int with a float (`CMPIF`), which duum's typed copies of loops make: at
ad910818d, before there were such copies, the VM with its JIT was faster than PyPy here.

What it costs to compile: 11.6 s of the compiler alone, 1,163 KB of C++ and 1,475 KB of machine code for `engine.py`,
and 3,622 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|
| richards | 2.91 | 2.09 | 18.03 | 25.45 | 1.17 | 32.76 | 2.48 |
| nqueens | 69.11 | 65.06 | 116.09 | 117.13 | 35.54 | 73.11 | 1.94 |
| fannkuch | 170.64 | 147.06 | 978.45 | 1052.76 | 74.55 | 296.77 | 2.29 |
| nbody | 4.55 | 4.61 | 9.86 | 30.29 | 7.92 | 68.92 | 0.57 |
| chaos | 10.39 | 9.41 | 17.92 | 45.29 | 6.91 | 41.89 | 1.50 |
| deltablue | does not build | does not build | does not build | does not build | 0.31 | 2.20 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.57 of PyPy's time.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 519.2 | 50.1 | 518.3 | 485.1 | 4211.5 | 79.2 | 1616.8 | 55.0 | 34.6 | 37.4 | 2009.4 | 6.56 | 9.44 | 10.37 | 1.34 |
| DeltaBlue | 6000 | 58.8 |  | 50.7 | 81.5 | 192.1 | 49.5 | 215.9 | 8.9 | 7.0 | 7.3 | 248.9 | 1.19 | 6.60 |  |  |
| Json | 60 | does not build |  | does not build | does not build | does not build | 75.6 | 434.8 | 31.6 | 35.4 | 18.2 | 699.6 |  |  |  |  |
| CD | 100 | 102.2 | 60.2 | 102.3 | 179.7 | 696.8 | 137.0 | 723.5 | 29.9 | 14.5 | 14.7 | 933.0 | 0.75 | 3.42 | 1.70 | 4.10 |
| Havlak | 15 | 800.6 | 697.8 | 668.7 | fails | fails | 556.6 | 2904.6 | 129.0 | 50.1 | 97.7 | 3962.5 | 1.44 | 6.20 | 1.15 | 7.14 |
| Bounce | 3000 | 97.6 | 57.2 | 55.9 | 259.0 | 1137.5 | 60.2 | 2572.2 | 56.2 | 24.5 | 24.3 | 2077.9 | 1.62 | 1.74 | 1.71 | 2.35 |
| List | 300 | 16.9 | 7.6 | 16.9 | 30.7 | 161.4 | 135.1 | 159.8 | 10.1 | 7.3 | 4.2 | 218.6 | 0.13 | 1.68 | 2.22 | 1.82 |
| Permute | 300 | 65.3 | 22.5 | 47.2 | 67.4 | 432.8 | 139.6 | 439.7 | 14.1 | 7.1 | 5.5 | 452.3 | 0.47 | 4.63 | 2.90 | 4.07 |
| Queens | 600 | 96.8 | 13.9 | 65.1 | 85.8 | 472.9 | 88.7 | 461.6 | 23.3 | 11.2 | 7.4 | 681.0 | 1.09 | 4.16 | 6.95 | 1.88 |
| Sieve | 2000 | 44.3 | 34.4 | 25.0 | 86.2 | 326.1 | 66.8 | 1136.1 | 50.1 | 19.3 | 22.0 | 1283.6 | 0.66 | 0.88 | 1.29 | 1.56 |
| Storage | 200 | 79.4 | 86.4 | 84.0 | 105.3 | 152.7 | 68.5 | 299.0 | 22.6 | 11.8 | 49.0 | 344.2 | 1.16 | 3.51 | 0.92 | 1.76 |
| Towers | 150 | 61.0 | 13.5 | 41.3 | 66.1 | 220.2 | 137.4 | 233.0 | 11.2 | 6.1 | 7.5 | 320.2 | 0.44 | 5.45 | 4.51 | 1.79 |
| Mandelbrot | 500 | 48.3 | 43.6 | 44.7 | 114.3 | 254.8 | 56.7 | 996.2 | 46.0 | 53.9 | 43.7 | 1025.8 | 0.85 | 1.05 | 1.11 | 1.00 |
| NBody | 250000 | 142.2 | 15.7 | 110.7 | 194.0 | 777.3 | 110.7 | 1047.7 | 20.3 | 15.7 | 13.0 | 2104.9 | 1.29 | 7.01 | 9.04 | 1.22 |

Geometric means: 0.92 of PyPy's time and 3.43 of node's (13 programs), 2.57 of the typed programs' (12); the typed
programs take 2.11 of C++'s. The VM with its JIT takes 1.46 of the compiled programs' time, 1.29 of PyPy's, and 0.26 of
its own without it (12). Seven programs are slower than under PyPy. Json does not build: its `json.py` takes `str()` of an
object whose class has no `__str__` ("printing a _JsonValue is not supported yet"). Havlak failed on the VM with a
RecursionError, since `sys.setrecursionlimit(1500)` did not raise the VM's limit; it does now.

The most memory a process of five iterations holds, MB:

| program | Snakehead | typed | no-bigint | VM with JIT | PyPy | node | java | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 6.4 | 5.0 | 6.2 | 8.0 | 190.6 | 45.4 | 48.2 | 3.7 |
| DeltaBlue | 29.5 |  | 28.4 | 42.6 | 222.3 | 87.5 | 84.4 | 6.8 |
| Json |  |  |  |  | 209.9 | 52.0 | 187.8 | 4.2 |
| CD | 8.5 | 7.6 | 8.3 | 10.1 | 202.9 | 60.6 | 155.5 | 4.2 |
| Havlak | 49.0 | 45.7 | 48.0 |  | 688.9 | 94.5 | 361.0 | 7.5 |
| Bounce | 7.2 | 6.7 | 7.0 | 8.8 | 189.9 | 47.1 | 88.4 | 3.8 |
| List | 6.9 | 5.5 | 6.7 | 8.7 | 190.3 | 44.5 | 46.1 | 3.9 |
| Permute | 5.0 | 4.3 | 5.0 | 6.4 | 190.4 | 43.3 | 45.2 | 3.7 |
| Queens | 7.2 | 6.7 | 7.1 | 8.9 | 190.0 | 45.8 | 50.5 | 3.7 |
| Sieve | 7.2 | 6.4 | 7.1 | 8.7 | 189.4 | 44.7 | 84.2 | 3.8 |
| Storage | 8.0 | 7.3 | 8.0 | 9.5 | 196.2 | 75.1 | 174.3 | 4.2 |
| Towers | 5.3 | 4.5 | 5.2 | 7.1 | 189.4 | 44.6 | 48.7 | 3.8 |
| Mandelbrot | 4.7 | 4.1 | 4.7 | 6.7 | 189.0 | 44.5 | 44.9 | 3.8 |
| NBody | 4.9 | 4.1 | 4.7 | 6.5 | 189.9 | 44.9 | 45.8 | 4.0 |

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
