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

These programs are not originals but were written here after others' ([ORIGINALS.md](ORIGINALS.md)); the script marks them ‡.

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

`bench/descriptors/` (`measure.py`) times one read or write of a plain attribute, a property and each kind of descriptor, against CPython
and PyPy.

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
collector stops threads (docs/memory.md, "The pauses of threads"); `bench/loading/` calls of a loaded module's functions; `bench/vm_jit/` the VM's JIT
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

None of it is in this repository. **Every program is run as its author wrote it, or with type hints added and nothing else
changed**: [ORIGINALS.md](ORIGINALS.md) has the rule, what was put back to follow it, and what remains. duum's files and pyperformance's
are built byte for byte (`bench/pyperformance/pyperf.py` stands in for pyperf, for every engine); are-we-fast-yet's too, but for two
lines of its harness, for which Snakehead's columns bear the mark †. The hints are `bench/awfy/hints.json`. `bench/duum/` holds the
platform duum asks for (no window, no sound), the input of the run and the program that times it. Every engine
must give CPython 3.14's pictures and game state, for 1200 frames and 54 still views, before it is timed.

Figures of 2026-12-31: `claude/05-next` at 4d79e83ae. A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz; clang 18,
PyPy 3.11 (7.3.23), CPython 3.14.6, node 22, ruby 3.3.6.

The ways of running Snakehead: as built from the code without hints; `typed`, the same program with type hints
(`bench/awfy/typed.py`); `no-bigint`, without hints and with `--int=native`, so ints are 64 bits and wrap; the register
VM with and without its JIT.

duum, frames a second at 320x200, three runs in turns:

| engine | frames a second, the fastest run | all runs |
|---|---:|---|
| Snakehead | 734.4 | 734.4, 716.8, 717.7 |
| no-bigint | 867.1 | 847.5, 864.6, 867.1 |
| VM with JIT | 331.9 | 330.6, 331.9, 330.9 |
| VM | 109.3 | 109.3, 108.4, 107.2 |
| CPython | 41.8 | 40.9, 41.1, 41.8 |
| PyPy | 172.5 | 168.1, 167.3, 172.5 |

What it costs to compile: 33.6 s of the compiler alone, 1,101 KB of C++ and 1,295 KB of machine code for `engine.py`,
and 3,485 KB for the whole program.

pyperformance, milliseconds a call, the fastest of three runs in turns (2027-01-01, `claude/05-originals-speed` at 521b0b883; a machine with 4 CPUs of a Xeon
at 2.1 GHz):

| program | Snakehead | no-bigint | VM with JIT | VM | PyPy | CPython | Snakehead / PyPy | VM with JIT / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| richards | 1.00 | 0.99 | 2.68 | 12.10 | 1.20 | 31.13 | 0.84 | 2.24 |
| nqueens | 24.88 | 22.57 | 41.85 | 62.52 | 38.35 | 65.26 | 0.65 | 1.09 |
| fannkuch | 49.52 | 46.24 | 142.92 | 191.04 | 80.16 | 268.21 | 0.62 | 1.78 |
| nbody | 5.17 | 5.38 | 11.79 | 32.58 | 8.00 | 68.45 | 0.65 | 1.47 |
| chaos | 3.82 | 4.75 | 9.55 | 27.25 | 8.60 | 42.71 | 0.44 | 1.11 |
| deltablue | 0.20 | 0.20 | 0.49 | 1.93 | 0.32 | 2.06 | 0.63 | 1.52 |

The geometric means are 0.63 of PyPy's time, and 1.49 for the VM with its JIT. What the same machine gave before is in
[ORIGINALS.md](ORIGINALS.md).

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead† | typed† | no-bigint† | VM with JIT† | VM† | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy | Snakehead / node | Snakehead / typed | typed / C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | 40.6 | does not build | 38.5 | 172.2 | 618.8 | 57.2 | 1105.7 | 40.2 | 27.4 | 24.8 | 1159.6 | 0.71 | 1.01 |  |  |
| DeltaBlue | 6000 | 25.3 |  | 23.4 | 49.2 | 135.0 | 38.7 | 158.2 | 8.3 | 5.4 | 5.4 | 175.9 | 0.65 | 3.03 |  |  |
| Json | 60 | 22.7 |  | 21.4 | 93.3 | 305.1 | 62.6 | 283.8 | 24.1 | 31.3 | 14.6 | 501.4 | 0.36 | 0.94 |  |  |
| CD | 100 | 32.6 | does not build | 36.0 | 112.2 | 411.9 | 105.6 | 517.5 | 22.2 | 10.3 | 10.2 | 623.6 | 0.31 | 1.47 |  |  |
| Havlak | 15 | 286.7 | does not build | 266.2 | 519.3 | 1279.1 | 449.8 | 2055.6 | 84.9 | 40.5 | 69.0 | 2121.7 | 0.64 | 3.38 |  |  |
| Bounce | 3000 | 21.8 | 22.1 | 24.8 | 102.2 | 508.6 | 49.4 | 1868.5 | 48.0 | 19.5 | 20.8 | 1528.9 | 0.44 | 0.46 | 0.99 | 1.06 |
| List | 300 | 5.8 | 5.8 | 5.2 | 20.8 | 84.2 | 116.5 | 125.4 | 7.3 | 4.9 | 3.2 | 169.2 | 0.05 | 0.81 | 1.00 | 1.85 |
| Permute | 300 | 15.7 | 15.5 | 7.2 | 39.6 | 177.3 | 109.8 | 305.0 | 11.0 | 6.0 | 4.0 | 311.6 | 0.14 | 1.43 | 1.02 | 3.88 |
| Queens | 600 | 10.3 | 10.3 | 8.3 | 29.3 | 183.0 | 73.6 | 325.2 | 16.1 | 8.5 | 5.2 | 476.1 | 0.14 | 0.64 | 0.99 | 2.00 |
| Sieve | 2000 | 26.6 | 26.3 | 19.2 | 59.2 | 245.9 | 57.5 | 678.4 | 41.9 | 15.1 | 17.4 | 997.6 | 0.46 | 0.64 | 1.01 | 1.51 |
| Storage | 200 | 25.3 | 25.3 | 24.9 | 45.3 | 70.1 | 53.9 | 208.2 | 16.1 | 8.7 | 32.8 | 212.8 | 0.47 | 1.58 | 1.00 | 0.77 |
| Towers | 150 | 7.3 | 7.0 | 4.9 | 19.6 | 83.9 | 106.2 | 169.7 | 8.2 | 4.4 | 5.3 | 223.9 | 0.07 | 0.89 | 1.04 | 1.32 |
| Mandelbrot | 500 | 30.7 | 30.8 | 30.2 | 62.6 | 139.9 | 35.8 | 521.9 | 29.7 | 34.5 | 30.1 | 660.6 | 0.86 | 1.03 | 1.00 | 1.02 |
| NBody | 250000 | 12.2 | 12.1 | 11.9 | 45.3 | 197.4 | 91.3 | 807.9 | 14.4 | 11.6 | 9.3 | 1270.2 | 0.13 | 0.85 | 1.01 | 1.30 |

† Two lines of `run.py`, outside the timed loop, are not the original's: Snakehead has no `__import__(name)`.

Geometric means: 0.29 of PyPy's time and 1.10 of node's (14 programs). The nine typed programs that build take the time of those
without hints, and 1.47 of C++'s. Richards, CD and Havlak do not build with hints alone (ORIGINALS.md). The VM with its JIT takes 2.82
of the compiled programs' time.

The most memory a process of five iterations holds, MB:

| program | Snakehead | typed | no-bigint | VM with JIT | VM | PyPy | CPython | node | java | C++ | ruby |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 5.9 |  | 5.7 | 8.1 | 7.8 | 316.2 | 13.0 | 45.5 | 48.1 | 4.0 | 20.0 |
| DeltaBlue | 46.7 |  | 54.2 | 46.3 | 46.6 | 335.0 | 41.8 | 87.0 | 80.7 | 6.9 | 31.8 |
| Json | 9.6 |  | 9.6 | 16.7 | 16.2 | 330.3 | 13.9 | 51.8 | 189.9 | 4.3 | 21.6 |
| CD | 8.5 |  | 8.7 | 10.8 | 10.3 | 334.2 | 17.8 | 60.3 | 153.2 | 4.2 | 21.4 |
| Havlak | 93.1 |  | 91.4 | 99.4 | 98.8 | 586.7 | 31.9 | 95.2 | 314.1 | 7.5 | 36.6 |
| Bounce | 6.5 | 6.5 | 6.6 | 9.4 | 9.2 | 315.5 | 12.2 | 46.6 | 88.4 | 3.8 | 20.1 |
| List | 5.4 | 5.6 | 5.5 | 8.3 | 8.0 | 315.5 | 12.3 | 44.3 | 46.2 | 3.7 | 19.7 |
| Permute | 4.3 | 4.3 | 4.2 | 6.8 | 6.7 | 317.5 | 12.3 | 43.6 | 45.1 | 3.8 | 19.4 |
| Queens | 6.4 | 6.5 | 6.3 | 9.4 | 9.4 | 315.4 | 12.2 | 45.7 | 50.5 | 3.7 | 19.9 |
| Sieve | 6.4 | 6.4 | 6.4 | 9.5 | 9.2 | 314.7 | 12.3 | 44.2 | 84.1 | 3.9 | 79.0 |
| Storage | 11.5 | 11.4 | 11.4 | 13.5 | 13.5 | 318.4 | 12.7 | 75.3 | 174.3 | 4.1 | 20.1 |
| Towers | 4.4 | 4.5 | 4.5 | 7.3 | 7.0 | 314.7 | 12.2 | 44.4 | 49.1 | 3.7 | 19.7 |
| Mandelbrot | 4.1 | 4.0 | 4.2 | 7.0 | 6.7 | 216.9 | 12.2 | 44.3 | 44.9 | 3.9 | 19.7 |
| NBody | 4.0 | 4.1 | 4.1 | 6.8 | 6.6 | 315.4 | 12.6 | 44.7 | 45.9 | 3.9 | 19.7 |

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
