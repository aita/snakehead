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

Figures of 2026-12-25: 0.4 at ea15cdd20. A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--no-bigint`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200, three runs in turns:

| engine | the fastest | all runs |
|---|---:|---|
| Snakehead | 192.2 | 191.9, 183.3, 192.2 |
| VM with JIT | 30.3 | 30.3, 29.9, 25.2 |
| VM | 24.9 | 19.9, 24.9, 18.8 |
| CPython | 40.1 | 39.2, 39.9, 40.1 |
| PyPy | 142.7 | 129.8, 142.7, 142.2 |

(The JIT gained on dynamic code since, 2026-12-26: duum's `VM with JIT` is at 100 frames a second and more, Richards at 400 ms,
CD at 135; [docs/design/jit.md](../docs/design/jit.md), "Dynamic calls". The tables here are the older run.)

`--no-bigint` fails: `struct.unpack_from()` of dynamic code raises OverflowError there, since its test of the offset
is made with `1 << 63`.

What it costs to compile: 7.7 s of the compiler alone, 1,145 KB of C++ and 1,391 KB of machine code for `engine.py`,
and 3,383 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|
| richards | 3.43 | 3.24 | 19.22 | 20.75 | 0.99 | 25.54 | 3.48 |
| nqueens | 58.65 | 53.07 | 60.77 | 62.43 | 31.80 | 53.39 | 1.84 |
| fannkuch | 191.53 | 183.83 | 724.03 | 778.08 | 68.02 | 224.29 | 2.82 |
| nbody | 3.94 | 3.97 | 8.53 | 24.78 | 6.78 | 56.55 | 0.58 |
| chaos | 10.51 | 11.52 | 25.62 | 38.75 | 6.83 | 35.09 | 1.54 |
| deltablue | does not build | does not build | does not build | does not build | 0.28 | 1.71 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.74 of PyPy's time.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 411.6 | 38.2 | 386.4 | 1371.1 | 1717.5 | 60.8 | 1166.1 | 42.4 | 29.1 | 26.3 | 1215.8 | 6.77 | 9.70 | 10.77 | 1.45 |
| DeltaBlue | 6000 | 60.4 |  | 53.9 | 169.5 | 171.3 | 49.4 | 166.8 | 10.6 | 6.3 | 5.6 | 191.4 | 1.22 | 5.70 |  |  |
| Json | 60 | does not build |  | does not build | does not build | does not build | 88.2 | 298.4 | 25.1 | 36.2 | 15.3 | 541.5 |  |  |  |  |
| CD | 100 | 89.4 |  | 82.8 | 338.4 | 504.3 | 152.0 | 544.1 | 25.5 | 11.3 | 10.7 | 664.3 | 0.59 | 3.51 |  |  |
| Havlak | 15 | 948.3 | 773.5 | 895.0 | fails | fails | 791.2 | 3263.0 | 131.4 | 46.3 | 71.9 | 2460.9 | 1.20 | 7.22 | 1.23 | 10.76 |
| Bounce | 3000 | 138.4 | 53.4 | 116.5 | 888.6 | 882.2 | 58.0 | 1945.5 | 53.4 | 21.0 | 21.8 | 1760.2 | 2.39 | 2.59 | 2.59 | 2.45 |
| List | 300 | 14.8 | 6.0 | 14.8 | 47.8 | 115.0 | 145.6 | 129.8 | 7.5 | 3.7 | 3.3 | 179.2 | 0.10 | 1.98 | 2.48 | 1.83 |
| Permute | 300 | 54.0 | 19.9 | 41.9 | 168.3 | 315.2 | 138.9 | 319.9 | 11.5 | 6.3 | 4.2 | 332.6 | 0.39 | 4.68 | 2.71 | 4.78 |
| Queens | 600 | 75.3 | 12.1 | 55.5 | 68.7 | 368.3 | 94.9 | 342.5 | 17.2 | 9.1 | 5.5 | 502.1 | 0.79 | 4.38 | 6.21 | 2.22 |
| Sieve | 2000 | 30.9 | 25.2 | 19.9 | 69.5 | 257.1 | 63.6 | 706.5 | 42.3 | 15.9 | 18.2 | 1040.3 | 0.49 | 0.73 | 1.23 | 1.38 |
| Storage | 200 | 77.9 | 78.2 | 75.3 | 76.6 | 116.5 | 70.2 | 221.1 | 27.0 | 10.9 | 34.1 | 220.5 | 1.11 | 2.88 | 1.00 | 2.30 |
| Towers | 150 | 58.0 | 12.4 | 41.0 | 52.6 | 161.2 | 138.7 | 174.8 | 8.6 | 4.6 | 5.5 | 232.7 | 0.42 | 6.75 | 4.70 | 2.26 |
| Mandelbrot | 500 | 94.6 | 32.3 | 94.3 | 142.9 | 469.6 | 38.0 | 557.9 | 31.3 | 36.3 | 31.7 | 703.2 | 2.49 | 3.02 | 2.93 | 1.02 |
| NBody | 250000 | 152.4 | 12.8 | 121.4 | 246.1 | 708.8 | 105.6 | 939.4 | 15.2 | 12.1 | 9.8 | 1357.2 | 1.44 | 10.03 | 11.89 | 1.31 |

Geometric means: 0.92 of PyPy's time and 3.98 of node's (13 programs), 3.13 of the typed programs' (11); the typed
programs take 2.24 of C++'s. Seven programs are slower than under PyPy. Json does not build: its `json.py` takes `str()`
of an object whose class has no `__str__` ("printing a _JsonValue is not supported yet"). Havlak fails on the VM with a
RecursionError: `sys.setrecursionlimit(1500)` does not raise the VM's limit.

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
