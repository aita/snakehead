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
| [are-we-fast-yet](https://github.com/smarr/are-we-fast-yet) | commit 18be3568b637 | several, by program: its `LICENSE.md` (MIT, a BSD licence and others) |
| [pyperformance](https://github.com/python/pyperformance) 1.14.0 | commit 2ab96f98f982 | MIT |
| [duum](https://github.com/hmofet/duum) | commit 4eac9d5a7214 | MPL-2.0 |
| [Freedoom](https://github.com/freedoom/freedoom) 0.13.0, the levels | the SHA-256 of its archive | a BSD licence, `COPYING.txt` in the archive |

None of it is in this repository. duum's files are built as they are; are-we-fast-yet's get the line
`# snakehead: dynamic`, and `run.py` an import in place of `__import__(name)`;
in pyperformance's a loop that times the calls stands in place of pyperf, for every engine. `bench/duum/` holds the
platform duum asks for (no window, no sound), the input of the run and the program that times it. Every engine
must give CPython 3.14's pictures and game state, for 1200 frames and 54 still views, before it is timed.

Figures of 2026-12-25: 0.4 at ea15cdd20. A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

duum, frames a second at 320x200, three runs in turns:

| engine | the fastest | all runs |
|---|---:|---|
| Snakehead | 186.6 | 184.2, 186.6, 184.8 |
| CPython | 37.3 | 35.2, 37.3, 37.1 |
| PyPy | 144.0 | 138.6, 144.0, 133.4 |

What it costs to compile: 7.2 s of the compiler alone, 1,145 KB of C++ and 1,391 KB of machine code for `engine.py`,
and 3,383 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|
| richards | 3.53 | 1.04 | 25.79 | 3.41 |
| nqueens | 57.44 | 35.86 | 53.54 | 1.60 |
| fannkuch | 190.40 | 63.75 | 224.58 | 2.99 |
| nbody | 3.94 | 6.79 | 56.63 | 0.58 |
| chaos | 10.60 | 7.09 | 33.63 | 1.49 |
| deltablue | does not build | 0.28 | 1.73 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.70.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 415.2 | 61.3 | 1158.6 | 43.7 | 28.7 | 26.1 | 1228.2 | 6.77 |
| DeltaBlue | 6000 | 59.6 | 47.5 | 164.9 | 10.9 | 6.2 | 5.6 | 188.6 | 1.26 |
| Json | 60 | does not build | 87.5 | 304.9 | 25.6 | 33.5 | 15.3 | 543.7 |  |
| CD | 100 | 88.3 | 133.5 | 553.1 | 25.6 | 11.2 | 10.7 | 675.7 | 0.66 |
| Havlak | 15 | 904.2 | 559.6 | 2461.2 | 105.8 | 44.1 | 71.0 | 2596.5 | 1.62 |
| Bounce | 3000 | 136.9 | 59.8 | 1999.3 | 53.1 | 20.8 | 24.9 | 1584.1 | 2.29 |
| List | 300 | 14.7 | 135.8 | 129.0 | 7.4 | 5.2 | 3.2 | 177.5 | 0.11 |
| Permute | 300 | 51.4 | 147.2 | 319.7 | 11.5 | 6.3 | 4.2 | 327.2 | 0.35 |
| Queens | 600 | 74.4 | 94.4 | 341.4 | 17.1 | 8.9 | 5.5 | 501.3 | 0.79 |
| Sieve | 2000 | 30.8 | 60.2 | 731.1 | 42.3 | 15.9 | 18.2 | 1039.7 | 0.51 |
| Storage | 200 | 75.8 | 63.9 | 224.1 | 25.1 | 9.7 | 36.4 | 221.5 | 1.19 |
| Towers | 150 | 58.0 | 131.0 | 174.0 | 8.6 | 4.6 | 5.5 | 231.3 | 0.44 |
| Mandelbrot | 500 | 94.6 | 38.0 | 545.1 | 31.3 | 36.3 | 31.6 | 692.8 | 2.49 |
| NBody | 250000 | 154.8 | 108.1 | 862.3 | 15.2 | 12.1 | 9.8 | 1349.7 | 1.43 |

The geometric mean of the 13 programs that run is 0.96 of PyPy's time; seven of them are slower than under PyPy.
Json does not build: its `json.py` takes `str()` of an object whose class has no `__str__` ("printing a _JsonValue is
not supported yet").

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
