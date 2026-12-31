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

`bench/instructions.py` counts the instructions and simulated cache misses of are-we-fast-yet and the small programs here
under callgrind, to compare commits (`--json`, `--against`) and to see what one mechanism of the runtime costs at most
(`--switch`: the shadow stack, the depth count, the exception tests, the bounds tests, big ints). Its first results are in
[docs/design/perf-experiments.md](../docs/design/perf-experiments.md).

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
`bench/threads/operations.py` times single operations on shared containers;
`bench/threads/measure.py` measures a machine's threads in one command: how they scale and how long the collector stops them.
`bench/relations/` measures what proofs about indexes save (docs/design/relations.md); `bench/threads/` how long the
collector stops threads (docs/memory.md, "The pauses of threads"); `bench/loading/` calls of a loaded module's functions, and lists of a program that loads modules; `bench/vm_jit/` the VM's JIT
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

Figures of 2026-12-26: 0.4 at ad910818d. A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz, whose speed
moves by up to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--int=native`, so ints are 64 bits and wrap; the register
VM with and without its JIT. What `typed` gains over the code without hints is what inference can still find; what it
lacks to C++ is the runtime's own cost.

duum, frames a second at 320x200, three runs in turns:

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 214.8 | 208.7, 214.8, 168.9 |
| no-bigint | 266.7 | 262.4, 266.7, 245.1 |
| VM with JIT | 174.8 | 172.8, 174.8, 162.6 |
| VM | 26.0 | 25.9, 26.0, 25.5 |
| CPython | 39.3 | 38.5, 39.0, 39.3 |
| PyPy | 161.3 | 161.3, 150.7, 153.5 |

What it costs to compile: 7.1 s of the compiler alone, 1,145 KB of C++ and 1,396 KB of machine code for `engine.py`,
and 3,403 KB for the whole program.

pyperformance, milliseconds a call, the fastest:

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|
| richards | 3.51 | 3.20 | 14.65 | 21.39 | 0.99 | 25.83 | 3.53 |
| nqueens | 53.61 | 51.31 | 56.97 | 62.76 | 30.43 | 53.72 | 1.76 |
| fannkuch | 198.80 | 177.47 | 727.95 | 783.99 | 65.23 | 225.32 | 3.05 |
| nbody | 3.94 | 3.97 | 8.47 | 24.98 | 6.72 | 56.54 | 0.59 |
| chaos | 10.45 | 10.36 | 16.78 | 39.75 | 6.29 | 34.99 | 1.66 |
| deltablue | does not build | does not build | does not build | does not build | 0.26 | 1.72 |  |

deltablue does not build: it has a class whose base is `list` ("unknown base class list"). The geometric mean of the
other five is 1.79 of PyPy's time.

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 411.4 | 38.1 | 406.7 | 355.4 | 1750.3 | 61.3 | 1152.4 | 41.9 | 29.1 | 27.4 | 1215.8 | 6.71 | 9.82 | 10.80 | 1.39 |
| DeltaBlue | 6000 | 54.7 |  | 49.4 | 77.4 | 161.6 | 42.9 | 165.0 | 11.0 | 6.3 | 5.7 | 185.7 | 1.28 | 4.98 |  |  |
| Json | 60 | does not build |  | does not build | does not build | does not build | 65.4 | 302.0 | 27.1 | 32.2 | 15.3 | 504.4 |  |  |  |  |
| CD | 100 | 89.3 | 46.4 | 82.8 | 131.5 | 511.4 | 114.8 | 546.1 | 25.1 | 11.1 | 10.8 | 666.4 | 0.78 | 3.55 | 1.92 | 4.30 |
| Havlak | 15 | 766.5 | 617.1 | 722.4 | fails | fails | 504.1 | 2180.4 | 93.5 | 42.0 | 71.7 | 2276.0 | 1.52 | 8.20 | 1.24 | 8.60 |
| Bounce | 3000 | 129.1 | 53.2 | 112.0 | 195.8 | 865.8 | 52.2 | 1903.4 | 51.9 | 20.8 | 21.9 | 1579.2 | 2.47 | 2.49 | 2.43 | 2.43 |
| List | 300 | 14.7 | 6.0 | 14.6 | 24.9 | 115.0 | 120.4 | 129.5 | 7.4 | 5.2 | 3.2 | 178.4 | 0.12 | 1.99 | 2.44 | 1.88 |
| Permute | 300 | 52.1 | 20.0 | 40.3 | 50.3 | 328.0 | 119.1 | 320.1 | 11.6 | 6.3 | 4.2 | 327.0 | 0.44 | 4.51 | 2.61 | 4.77 |
| Queens | 600 | 77.0 | 12.0 | 54.5 | 67.8 | 374.2 | 81.4 | 348.0 | 17.2 | 8.9 | 5.5 | 507.0 | 0.95 | 4.48 | 6.39 | 2.20 |
| Sieve | 2000 | 32.2 | 25.4 | 19.0 | 66.4 | 254.1 | 60.8 | 717.0 | 42.4 | 15.6 | 18.2 | 1042.2 | 0.53 | 0.76 | 1.27 | 1.39 |
| Storage | 200 | 62.5 | 63.1 | 61.9 | 77.7 | 116.6 | 58.4 | 223.8 | 23.5 | 9.0 | 36.6 | 220.9 | 1.07 | 2.66 | 0.99 | 1.72 |
| Towers | 150 | 58.7 | 12.3 | 40.6 | 53.0 | 168.7 | 121.1 | 176.6 | 8.6 | 4.6 | 5.4 | 232.0 | 0.48 | 6.82 | 4.75 | 2.29 |
| Mandelbrot | 500 | 94.6 | 32.3 | 94.4 | 142.8 | 505.3 | 37.7 | 543.5 | 31.4 | 36.3 | 31.6 | 690.0 | 2.51 | 3.02 | 2.93 | 1.02 |
| NBody | 250000 | 157.0 | 12.8 | 126.2 | 228.2 | 757.2 | 97.5 | 839.5 | 15.2 | 12.1 | 9.8 | 1345.4 | 1.61 | 10.33 | 12.26 | 1.31 |

Geometric means: 1.03 of PyPy's time and 3.97 of node's (13 programs), 3.01 of the typed programs' (12); the typed
programs take 2.26 of C++'s. The VM with its JIT takes 1.28 of the compiled programs' time, 1.27 of PyPy's, and 0.27 of
its own without it (12). Seven programs are slower than under PyPy. Json does not build: its `json.py` takes `str()` of an
object whose class has no `__str__` ("printing a _JsonValue is not supported yet"). Havlak failed on the VM with a
RecursionError, since `sys.setrecursionlimit(1500)` did not raise the VM's limit; it does now.

The most memory a process of five iterations holds, MB:

| program | Snakehead | typed | no-bigint | VM with JIT | PyPy | node | java | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 6.3 | 5.1 | 6.3 | 8.1 | 315.8 | 45.9 | 48.4 | 3.8 |
| DeltaBlue | 30.1 |  | 30.7 | 34.0 | 337.3 | 87.3 | 81.1 | 6.8 |
| Json |  |  |  |  | 330.9 | 52.1 | 203.5 | 4.1 |
| CD | 8.3 | 7.5 | 8.2 | 10.3 | 334.5 | 60.1 | 153.4 | 4.3 |
| Havlak | 48.2 | 44.8 | 48.2 |  | 586.5 | 94.1 | 327.8 | 7.5 |
| Bounce | 7.3 | 6.8 | 7.0 | 8.8 | 315.2 | 46.7 | 88.4 | 3.7 |
| List | 6.7 | 5.5 | 6.7 | 8.9 | 315.2 | 44.2 | 45.9 | 3.7 |
| Permute | 5.1 | 4.2 | 5.0 | 6.6 | 315.7 | 43.5 | 45.2 | 3.7 |
| Queens | 7.2 | 6.7 | 7.2 | 8.9 | 315.2 | 46.0 | 50.6 | 3.8 |
| Sieve | 7.1 | 6.4 | 7.0 | 8.8 | 314.6 | 44.5 | 84.1 | 3.7 |
| Storage | 8.1 | 7.5 | 8.1 | 9.7 | 318.1 | 75.0 | 174.5 | 4.1 |
| Towers | 5.3 | 4.5 | 5.1 | 7.0 | 314.6 | 44.3 | 47.3 | 3.7 |
| Mandelbrot | 4.8 | 4.1 | 4.7 | 6.4 | 192.5 | 44.1 | 45.0 | 4.0 |
| NBody | 7.1 | 4.1 | 6.9 | 8.6 | 315.0 | 44.8 | 45.7 | 3.9 |

## The standard library, against CPython 3.14 and PyPy

```
python bench/stdlib/measure.py                    # every file; or some: measure.py csv datetime
```

`bench/stdlib/b_*.py` time one operation of a module at a time (`datetime`, `csv`, `collections`, `itertools`, `functools`,
`heapq`, `bisect`, `math`, `random`, `statistics`, str and bytes, files, `os.path`, `struct`, `hashlib`, `copy`); `d_only.py` has what
only dynamic code takes. The table gives nanoseconds under CPython, PyPy and Snakehead, typed and as dynamic code,
and Snakehead's ratios to the faster of the two others. Each case also prints what a run of three steps answers, and the script says
where that is not CPython's. The results of CPython and PyPy are kept (`BENCH_OUT`, default `bench/stdlib/build`) until the
benchmark's text changes. PyPy's few nanoseconds for a case whose arguments never change (`os.path.join` of
constants) are a call it takes out of the loop.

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
