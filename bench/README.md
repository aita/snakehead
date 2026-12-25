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

`bench/awfy/` and `bench/duum/` measure whole programs without hints against PyPy: "Code without hints, against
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

The measure of code without hints is that no program is slower than under PyPy (SPEC.md section 10, 0.4). Two
scripts, for programs that are not ours:

```
python bench/awfy/measure.py       # are-we-fast-yet's 14 programs; --only NAME, --runs, --seconds, --json FILE
python bench/duum/measure.py       # duum, a Doom engine: frames a second; --frames, --runs, --no-check, --json FILE
```

Both need the network at their first run: what they fetch is kept in `SNAKEHEAD_BENCH_CACHE`, or
`snakehead-bench` in the user's cache directory, and is checked by its hash at each run (`bench/fetch.py`).
No test of the CI runs them. PyPy is `PYPY`, or `pypy3` on PATH; CPython is the interpreter that runs the
script; an engine the machine lacks is left out. `--tree DIR` measures another checkout of Snakehead, its
compiler and its runtime.

| what is fetched | pinned at | licence |
|---|---|---|
| [are-we-fast-yet](https://github.com/smarr/are-we-fast-yet) | commit 18be3568b637 | several, by program: its `LICENSE.md` (MIT, a BSD licence and others) |
| [duum](https://github.com/hmofet/duum) | commit 4eac9d5a7214 | MPL-2.0 |
| [Freedoom](https://github.com/freedoom/freedoom) 0.13.0, the levels | the SHA-256 of its archive | a BSD licence, `COPYING.txt` in the archive |

None of it is in this repository. duum's files are built as they are; are-we-fast-yet's get the line
`# snakehead: dynamic`, and `run.py` an import in place of `__import__(name)`. `bench/duum/` holds the
platform duum asks for (no window, no sound), the input of the run and the program that times it. Every engine
must give CPython 3.14's pictures and game state, for 1200 frames and 54 still views, before it is timed.

Figures of 2026-12-25: ef3834834, which is 0.4 at c60000900 with 7cae51806 merged (without it duum's
`hostapi.py` does not build). A virtual machine with Linux and 4 CPUs of a Xeon at 2.3 GHz, whose speed moves by up
to a third between runs; clang 18, PyPy 3.11.15, CPython 3.14.6, node 22.24, ruby 3.3.6.

duum, frames a second at 320x200, three runs in turns:

| engine | the fastest | all runs |
|---|---:|---|
| Snakehead | 181.9 | 124.1, 132.1, 181.9 |
| CPython | 41.0 | 40.1, 25.6, 41.0 |
| PyPy | 124.7 | 91.7, 109.4, 124.7 |

are-we-fast-yet, milliseconds an iteration, the fastest:

| program | inner | Snakehead | PyPy | CPython | node | java | C++ | ruby | Snakehead / PyPy |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Richards | 50 | wrong result | 74.0 | 1152.8 | 45.9 | 38.0 | 26.7 | 1220.8 |  |
| DeltaBlue | 6000 | does not build | 54.5 | 172.4 | 11.5 | 10.4 | 7.8 | 193.5 |  |
| Json | 60 | does not build | 88.4 | 288.4 | 48.9 | 35.2 | 20.7 | 589.8 |  |
| CD | 100 | 85.5 | 163.9 | 552.6 | 30.2 | 11.6 | 10.3 | 672.8 | 0.52 |
| Havlak | 15 | does not build | 680.8 | 3619.1 | 170.5 | 58.2 | 88.0 | 2736.5 |  |
| Bounce | 3000 | wrong result | 56.0 | 1880.1 | 53.6 | 21.2 | 21.3 | 1526.5 |  |
| List | 300 | wrong result | 162.5 | 126.2 | 7.4 | 3.6 | 3.2 | 181.3 |  |
| Permute | 300 | wrong result | 173.0 | 321.4 | 11.6 | 6.2 | 4.2 | 323.1 |  |
| Queens | 600 | wrong result | 105.6 | 428.2 | 17.5 | 9.1 | 8.6 | 504.7 |  |
| Sieve | 2000 | wrong result | 69.6 | 705.9 | 42.8 | 16.3 | 17.4 | 1038.4 |  |
| Storage | 200 | wrong result | 82.5 | 219.0 | 30.4 | 12.6 | 40.8 | 223.1 |  |
| Towers | 150 | wrong result | 155.9 | 172.1 | 8.5 | 4.6 | 5.5 | 230.3 |  |
| Mandelbrot | 500 | 92.8 | 37.5 | 540.9 | 32.9 | 36.8 | 31.7 | 678.4 | 2.47 |
| NBody | 250000 | 243.5 | 109.3 | 918.5 | 14.5 | 12.6 | 10.1 | 1736.1 | 2.23 |

Eight programs give a wrong result because a base method whose body is `pass` gives None where a subclass has
the method; the other three do not build. The script prints the reason for each.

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
