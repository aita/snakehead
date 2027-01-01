# Build speed

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not built: S4, S5, S7, and of S6b the cache on disk and
inference by component. Of S6a, a function does not keep its key: the call graph compares unformatted ones (`Callgraph.key`). What is built is described in [build.md](../build.md) and in
[build.md](../build.md#build-profiles); where this note differs, they are right.

The goal
is **a snakehead build that is faster than Rust's** on the same
code. This note measures where Snakehead stands, says where the time goes, and proposes the steps
B0 to B8 with the questions Q1 to Q5, answered since
("Decisions" at the end); SPEC.md 7.6 changes with the tasks that build them.

## What "faster than Rust" is measured on

Two generated programs of the same shape, one in Snakehead and one in Rust, written for the
comparison (the generators of these measurements were kept outside the tree; task B0 wrote
them again as `tools/buildbench.py`, see its docstring for how its programs differ in detail).
Each module has about 95 lines: two classes deriving from a
common `Entity` base and overriding `update` and `score`, a frozen `Vec` value type with
operators, a `dict[str, int]`, `list` fields, and five functions. `core.py` holds `Vec` and
`Entity`, and `game.py` imports every module and runs them. In Rust these are a `Copy` struct,
a trait with `Box<dyn Entity>`, `HashMap` and `Vec`, in one crate with one `mod` per module.

- **chain:** `mod_i` also imports `helper_{i-1}` from `mod_{i-1}`, so the import graph is a
  chain as deep as the program is long. This is the worst case for an incremental build and
  for the critical path of a parallel one.
- **wide:** every module imports only `core`. This is closer to a game: shallow and broad.

The edits are those a game programmer makes all day: the body of a free function in `mod_0`,
the body of a method in `mod_0` (`Walker0.score`), and the body of a method of the base class
in `core` (`Entity.score` in the drafts; in `tools/buildbench.py`, `Entity.base_score`, which
`Entity.score` and the overrides call, since Snakehead takes `super()` only as
`super().__init__()`). Every edit adds `+ 0` or the like, so the program's output does not
change.

## Where Snakehead stands

Measured on Linux (a 4-core cloud container), clang 18.1.3, Snakehead of the time, Rust
1.97.0. The times are wall-clock seconds of a single run each. A Snakehead clean build includes the
runtime module (about 13 s, once per build directory). This is the state before the plan, and so is
"today" in the rest of the note.

| chain program | Snakehead before the plan | Rust debug | Rust release |
|---|---|---|---|
| 100 modules, 9.5k lines: clean | 77 | 2.8 | 4.7 |
| 100: function body edit | 1.2 | 0.50 | 4.9 |
| 100: method body edit, `mod_0` | 62 (102 files) | 0.88 | 4.5 |
| 100: method body edit, `core` | 68 | 0.46 | 4.6 |
| 400 modules, 38k lines: clean | 480 | 9.4 | 19.5 |
| 400: function body edit | 6.2 | 2.2 | 18.8 |
| 400: method body edit, `mod_0` | 485 (402 files) | 3.5 | 19.7 |
| 400: method body edit, `core` | 451 | 2.1 | 19.0 |
| 400: nothing changed | 0.05 | 0.07 | 0.07 |
| 400: check only (`snakehead check`, `cargo check`) | 4.2 | 4.6 | |

The other sizes, Snakehead (chain): 10 modules clean 19 s and method edit 6 s; 50 modules 42 s
and 31 s; 200 modules 173 s and 153 s; 400 modules, as above.

The front end of the chain and wide programs, `check` / `cpp` (`cpp` adds lowering and writing
the C++), in seconds:

| modules | wide | chain |
|---|---|---|
| 100 | 0.43 / 0.54 | 0.46 / 0.54 |
| 200 | 1.17 / 1.26 | 1.49 / 1.51 |
| 400 | 3.18 / 3.89 | 3.88 / 4.52 |

Read together:

- **snakehead's own front end is as fast as `cargo check` today** (4.2 s against 4.6 s at 400
  modules), but it grows about as the square of the program: 2.7 times for twice the modules,
  in the wide program too.
- **All of the remaining difference is the C++ build**: about 50 times Rust's debug build on a
  clean build, and more than 100 times on a method edit.
- The cache works where it should: an unchanged program is as fast as cargo, and a function
  body edit compiles one module.

## Where the time goes

**1. One clang process at a time.** `Toolchain.run` waits (`waitpid`) on each compile, so a
clean build is the sum of every module's compile. Three of the container's four cores are idle.

**2. A method edit recompiles every importer, directly or not.** The interface unit holds the
member functions, because MSVC compiles copies of them into importers (see "The build cache").
So a method body is part of `cpp-interface`, and an object's key holds the summaries of its
whole import closure. In the chain program, one method edit recompiled all 402 files. Game code
is mostly methods.

**3. One module, `mod_50.cppm` (203 lines), compiled alone** (seconds, median of three; the
imported BMIs already built):

| flags | time |
|---|---|
| `-O2 -g -DSNAKEHEAD_DEBUG` (what the driver passes today, always) | 0.70 |
| `-O2` | 0.66 |
| `-O0 -g -DSNAKEHEAD_DEBUG` | 0.43 |
| `-O0` | 0.30 |
| `-fsyntax-only` | 0.10 to 0.15 |
| a module of one function that imports `snakehead`: `-fsyntax-only` / `-O0 -c` | 0.026 / 0.10 |

- The optimiser is more than half of a compile, and the driver has no build without it.
- **Loading `snakehead.pcm` (9.8 MB) is cheap** (0.026 s; clang reads a BMI lazily). The fixed cost
  of a compile is the process and the code it generates.
- `-ftime-trace` of the `-O0 -g` compile: front end 90 ms, function code generation 110 ms,
  back end 103 ms (39 ms of it debug types). **Of the 180 functions defined in `mod_50.o`, 122
  are weak instances of `snakehead::` templates.** Every translation unit generates code again for
  the runtime's containers and helpers at the types it uses.
- **The cost of a module grows with the depth of its imports.** `-fsyntax-only` takes 0.12 to
  0.15 s for `mod_50` in the 100-module chain, and 0.24 to 0.29 s for `mod_200` in the
  400-module chain. Its BMI grows the same way (`mod_200.pcm` 251 kB, `mod_399.pcm` 464 kB),
  since a BMI that has bodies carries what they reach. Emitting a BMI (`--precompile`, 0.44 to
  0.49 s for `mod_200`) costs about another 0.2 s.

**4. The link** of the 400-module program's 406 objects: GNU ld 0.48 to 0.58 s, lld 0.21 s
(warm file cache both).

**5. The front end's quadratic part.** `perf` on `snakehead check` of the wide 400-module program
puts the top samples in `Effects` (`e`, `st`: `callees_of`'s walk), `Hir.children`, `compare_val`,
string building (`Buffer.add_string`, `CamlinternalFormat`: the keys `meth_key` and `func_key`
are made with `Printf`), and hashing them. The cause was in `Effects.raises_and_faults`, now `raises_and_fails`
(`compiler/ocaml/src/semantic/effects.ml`, the recursion test before "the function values the program makes").
For every function and method, it walks the call graph again from that node with a fresh
table. It also walks the body again (`callees_of (body_of x)`) at every node it visits. That is
O(N × (N + total body size)) for N functions. The fixed points after it walk every body again
on every round, and the number of rounds grows with the depth of the call chains.

## The design

Each step stands alone and is measured on B0's programs before the next one starts. The
estimates come from the measurements above and are marked as estimates. Steps S1 to S6 keep
the C++ path. Step S7 is a direction, decided only if S1 to S6 fall short.

**S1. Profiles: `dev` and `release`.**

- `dev` compiles with `-O0 -g -DSNAKEHEAD_DEBUG` (the debug flags as today), and links with lld
  when it is found (`ld.lld` on Linux, `lld-link` with clang on Windows).
- `release` is `-O2` (`-O3` since, with clang and GCC), with the link-time optimisation SPEC.md 7.6
  says release builds use (ThinLTO with clang, `/GL /LTCG` with MSVC).
- The profile is one of the build's options, so it is part of every key and of
  `<program>.inputs`. The two profiles use separate directories (`<toolchain>-dev`,
  `<toolchain>-release`), so switching profiles does not throw either cache away.
- `dev` is the default, and `--release` asks for the optimised build (decision 1).
- A traceback's lines do not depend on optimisation: they are constants the compiler writes, not read
  from return addresses. corpus_test checks them in both profiles. Run times are measured on `release`.
- Estimate: a module compile drops from 0.70 to 0.43 s, and a link from 0.5 to 0.21 s.
- **Built (B1).** As above, with a ThinLTO cache, now in the shared cache (a release
  link after an edit generated the whole runtime's code again, about 40% longer than
  with the cache). Measured in WSL2 (16 threads), clang 21.1.8 with ld.lld 21, median of three,
  seconds; "before" is the earlier build (`-O2 -g`, GNU ld):

  | program | build | clean, runtime included | program alone | function-body edit |
  |---|---|---|---|---|
  | | dev | 5.08 | 0.38 | 0.37 |
  | | release | 7.52 | 0.58 | 0.74 |
  | `tests/cache/farm` (4 modules) | before | 9.33 | 0.74 | 0.30 |
  | | dev | 5.13 | 0.60 | 0.28 |
  | | release | 7.43 | 0.77 | 0.53 |

  Run time (best of five, `--debug=none`): aobench 128x128 0.123 s before, 0.397 s dev, 0.121 s
  release. Release is as fast as before, dev
  about three times slower, as expected of `-O0`.

  On Windows (the same machine, outside WSL; clang 18.1.7 with lld-link, MSVC 14.43), same
  columns:

  | program | build | clang | MSVC |
  |---|---|---|---|
  | | dev | 7.28 / 1.07 / 1.05 | 7.51 / 0.49 / 0.37 |
  | | release | 9.43 / 1.10 / 1.28 | 8.83 / 1.92 / 1.80 |
  | `farm` | before | 11.95 / 1.42 / 0.44 | 9.33 / 0.90 / 0.30 |
  | | dev | 7.28 / 1.64 / 0.87 | 7.81 / 0.78 / 0.27 |
  | | release | 9.77 / 1.79 / 0.97 | 9.09 / 2.11 / 1.69 |

  **lld-link is slower than link.exe here when it writes a PDB**: linking a program's five
  objects with `-g` takes lld-link 0.57 s, link.exe 0.23 s (0.12 s incremental, its default
  with `/DEBUG`); without debug information lld-link takes 0.19 s. So a Windows clang dev edit
  is slower than before (1.05 s against 0.78 s) although its compile is faster.
  Then link.exe (incremental) was chosen for Windows clang's dev link, lld-link for its
  release link (decision 3 below). Measured again with it (Windows clang, same columns):
  `farm` dev 5.57 / 1.15 / 0.37
  and release 8.24 / 1.54 / 0.87. A dev edit is now faster than before (0.45 s against 0.78 s).

**S2. Interface and implementation units (both profiles, decision 2).**

- Each Python module becomes two C++ files:
  - `m.cppm` (`export module m;`): the declarations. Classes with their members declared, not
    defined. Enums, constants, inline and constexpr functions, templates (generic functions
    and classes, and their descriptors), and the declaration of every other function.
  - `m.impl.cpp` (`module m;`, its object `m-impl.o`): the definitions. Every member function out of line, the bodies
    of the namespace-scope functions, and the heap classes' `gc_type`s and `descriptor`s.
- `Cppgen.Split` already makes this split for the header form, and the header form keeps
  member functions inside classes only to make them inline. In this form they move out like
  any other body: the split is `Split.split` with one more rule.
- A generic class's members are defined after the class, in the same file, since an importer instantiates them.
- **The key.**
  - The interface unit is keyed by its text and the interface units of its import closure. A
    method edit does not change it, so its BMI is not rebuilt.
  - The implementation unit is keyed by its text and the same interface units.
  - **The summaries' facts leave the object keys.** Every build regenerates every module's C++
    (in memory) from the whole program. So a fact that changes an importer's code (a callee
    that may now raise, a method that is now virtual) already changes that importer's text,
    and a fact that does not change it does not change its object either. An object is a
    function of its own text and the BMIs it reads, and only those go into its key.
  - The summaries stay. `snakehead` reads them, and S6 builds on them.
- **MSVC's copies of member functions** are no longer a reason to key on bodies, since the
  interface unit has none.
- **The source map** gets a `file` section for the implementation unit, as for the header
  form's `.cpp`.
- **Faults** in a member function are reported at its line in `m.impl.cpp`.
- Estimate for a method edit in the 400-module chain: one implementation unit (about 0.4 s at
  `-O0`), plus the link (0.21 s), plus the front end (4.5 s today; S6), against 485 s today.
- **Built (B4).** As above ("The build cache" says how), with these details:
  - The implementation unit is `m.impl.cpp` and its object `m-impl.o`: a module's name has no
    `-`, so neither can be another module's file. It repeats the interface's headers and
    imports, and exists for every module, empty or not.
  - The header form (`--cxx-modules=off`, and so GCC) makes the same split since B4b (
    compilers without C++20 modules get the build-speed gains too): `m.hpp` holds
    the declarations, `m.cpp` the bodies, member functions among them, and an object is keyed by
    the headers it includes (comments blanked), not by the summaries. A release build without
    link-time optimisation keeps the member functions in the header (below).
  - The interface unit's own key is its text with its comments, so a change of its comments
    alone (an inferred signature, the file's new place) compiles that unit again, not its
    importers, whose keys hold the interface with its comments blanked.
  - **Decision 2's check.** `reentry` (tests/hosts/reentry) and `aobench`, `--release
    --debug=none`, in WSL2 with clang 21.1.8 and ld.lld (a load of about 8 from other work), 15
    alternating runs each, new time over old (best runs), in two rounds:
    reentry 0.983 and 1.024 (10000 x 3000), aobench 0.989 and 1.098 (256,
    2): noise. The executables agree: `aobench` has `.text` sections of the same
    size as before, and its disassembly differs in the order of functions and an empty
    module initializer. Each is one module (reentry with its host's), so its bodies are in one
    translation unit as before, and ThinLTO inlines across units. So `release` keeps the split.
  - **Across modules, without link-time optimisation** (the review of B4b): those
    three are one module each, so they did not see what the split costs a call into another
    module. `tests/modules/vecbench` calls `vec.Vec`'s `dot` and `getx` from another module in
    a loop (`vecbench.py 200000000`, `--release --debug=none`, WSL2, best of 5 runs, seconds;
    "before" is the code before the split, "split" the split before the rule below,
    "now" with it; "no lld" is clang with `ld.lld` hidden, so `Toolchain.lto` is false):

    | toolchain, form | link-time optimisation | before | split | now |
    |---|---|---|---|---|
    | GCC 15, headers | none | 0.15 | 0.66 | 0.17 |
    | clang 21, headers, no lld | none | 0.16 | 2.10 | 0.16 |
    | clang 21, headers, ld.lld | ThinLTO | 0.16 | 0.16 | 0.15 |
    | clang 21, modules, ld.lld | ThinLTO | 0.15 | 0.15 | 0.15 |
    | clang 21, modules, no lld | none | 2.08 | 2.05 | 2.04 |

    - In the header form a method defined in its class is inline, so before B4b every
      includer could inline it; out of line in `m.cpp` only a link-time optimiser can. So a
      release build without link-time optimisation (GCC, Emscripten, clang without lld)
      keeps the methods in their classes (decision, release must not get
      slower at run time; edit speed matters in dev): "The header form". With ThinLTO the
      split costs nothing.
    - **The module form had already paid this** without link-time optimisation, before B4: a
      member function defined in its class in a named module is not implicitly inline (C++20
      [dcl.inline]), and clang compiles no other module's non-inline bodies, so `vecbench`
      takes 2.1 s with clang without lld whether the bodies are in the interface or the
      implementation unit. Emscripten's release (no LTO) is such a build: it pays that for
      every call into another module, as before B4. Asking for LTO there is a later task.
    - GCC could link with `-flto=auto` instead; not done here, since the rule holds without
      it.
  - **MSVC's dev profile** (`/Od /Ob1`) inlines only functions marked inline or defined in
    their class, and the split takes the methods out of their classes, so in dev a method is
    no longer inlined even within its module. clang's and GCC's dev (`-O0`) inline nothing at
    all, so this puts MSVC's dev where theirs already was, and it is dev only: release is
    `/O2 /GL` with `/LTCG`. `/Ob2` in dev would inline them again at the cost of stepping
    through inlined code in the debugger and of some compile time; marking the moved bodies
    `inline` would need them in every unit calling them, which is what the split removes.
    Neither is done.
  - **Measured** with `tools/buildbench.py --no-rust --jobs 3 --repeat 3` in the dev profile,
    in WSL2 (16 threads, clang 21.1.8 with ld.lld 21, a load of 8 to 10 from other work),
    seconds; "before" is the code before the split. Clean builds are one run each, so their noise is
    large:

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 18.7 | 1.44 | 18.9 (102 files) | 18.1 (103) |
    | | B4 | 25.2 | 1.40 | 1.21 (1) | 1.11 (1) |
    | wide, 100 modules | before | 25.7 | 1.89 | 2.05 (3) | 20.3 (103) |
    | | B4 | 20.8 | 1.30 | 1.35 (1) | 0.99 (1) |
    | chain, 400 modules | before | 272 | 5.85 | 256 (402) | 271 (403) |
    | | B4 | 218 | 6.86 | 8.17 (1) | 8.57 (1) |
    | wide, 400 modules | before | 84.6 | 4.79 | 8.53 (3) | 72.8 (403) |
    | | B4 | 70.8 | 4.09 | 3.91 (1) | 3.40 (1) |

    - A method edit compiles one implementation unit, as a function body edit does, also in
      the base class every module derives from: 256 s to 8 s on the 400-module chain.
    - What is left of an edit is the front end (`check` alone is 2.2 to 2.8 s at 400 modules
      under this load), the lowering and the link: S6b's.
    - A clean build compiles twice the units (805 at 400 modules), each smaller. The chain's
      critical path is still the 400 `--precompile` jobs, of smaller BMIs.
  - **Measured in the header form** (B4b) with `tools/buildbench.py --no-rust --jobs 2 --repeat
    3 --snakehead-flag=--cxx-modules=off`, the same machine (a load of 4 to 8 from other work),
    seconds; "before" is the code before the split, "B4b" the change.
    The chain of 400 modules did not build in the header form, before or then: each module's
    header includes the one before it, past clang's include depth (`#include nested too
    deeply`, 200). Since the sources include their import closure first ("The header form")
    it builds; its row is of the branch at 84034ad7.

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 115 | 2.84 | 89.9 (102 files) | 131 (103) |
    | | B4b | 81.7 | 2.20 | 1.96 (1) | 1.88 (1) |
    | chain, 400 modules | before | does not build | | | |
    | | B4b | 275 | 5.09 | 5.25 (1) | 5.18 (1) |
    | wide, 100 modules | before | 66.7 | 1.87 | 3.03 (3) | 64.1 (103) |
    | | B4b | 75.5 | 2.07 | 2.13 (1) | 2.01 (1) |
    | wide, 400 modules | before | 250 | 3.17 | 9.30 (3) | 352 (403) |
    | | B4b | 319 | 5.00 | 5.37 (1) | 5.20 (1) |

    - A method edit compiles its module's source alone, as in the module form: 352 s to 5 s
      on the 400-module wide program.
    - A clean build compiles as many units as before (one source a module), each with its
      member functions out of line; its rows are one run each under a changing load, too few
      to tell whether the wide program's clean builds (+13% and +28%) are slower.

**S3. A parallel build.**

- The build becomes a graph of jobs, run by `-j N` workers (default: the number of cores; a
  worker is a system thread blocked in `waitpid`, which works with OCaml's `Unix` on Windows
  too). The jobs:
  - `precompile m.cppm -> m.pcm`, after the BMIs it imports;
  - `m.pcm -> m.o` (clang) and `m.impl.cpp -> m-impl.o`, after the BMIs they read;
  - the link, after every object.
- With clang this is the two-phase compile (`--precompile`, then `-c m.pcm`). MSVC writes the
  IFC and the object in one compile, and still runs in parallel once the IFCs it imports exist.
- Each job's output is kept and printed whole, in the order the jobs were listed, so the
  output of a parallel build reads like that of a serial one. `--explain` prints in that order
  too.
- The critical path is the deepest chain of `precompile` jobs. A BMI without bodies (S2) is
  smaller, and so is its import chain. In the chain program that path is 400 deep, which is the
  case that needs S5 or S7 to beat Rust's clean build.
- **Built (B3).** As above (`compiler/ocaml/src/driver/jobs.ml`), with these details:
  - **The jobs.** A unit's compile is one job, or with clang a module interface's two:
    `--precompile` (the BMI, which importers wait for) and `-c` from the BMI (the object).
    The runtime's units are jobs of the same graph, so the program's modules start once
    `snakehead.pcm` is written, while the runtime's objects are still being generated. A module
    waits for the BMIs of its whole import closure (a BMI it reads names the ones it imports),
    the host's interfaces for the ones listed before them, the host's other sources and the
    entry point for every BMI; in the header form nothing waits. MSVC (one compile writes the
    IFC and the object) and Emscripten keep one job a unit.
  - **`-j N`** (`--jobs N`), default `SNAKEHEAD_JOBS`, else the number of cores
    (`Domain.recommended_domain_count`). A job that others wait for goes first, the longest
    chain of waiting jobs first, then the list's order. On a machine that others share, or in CI,
    the default is a lot of compiles at once: a clang takes about 230 MB for a small module and
    more for a large one, and a 16-thread machine runs 16 of them. Set `SNAKEHEAD_JOBS` (or
    pass `-j`) there; the default is not capped.
  - **The output** of each job (stdout and stderr, in one file) is printed whole when the jobs
    listed before it have been printed, with its `--explain` line; MSVC's only when it fails,
    as before. When a job fails, no job listed after it starts, the ones before it still run,
    and the build stops with the first failure in the list's order: what a serial build
    prints. `tests/cache_test.py` checks that `-j 1` and `-j 3` print the same `--explain`
    lines, and that a build in which every compile fails prints the first failure alone.
  - **The cache under parallel and concurrent builds.** An object's `.key` is removed before
    its compile and written after it succeeded, whole (written beside and renamed), so a build
    stopped between the two compiles it again. The runtime's `.key` holds a stamp of its
    compile, which the program's keys read instead of the runtime objects' times (those are
    not known before the jobs run). A build holds the build directory's lock
    (`<dir>/snakehead.lock`, released when the process ends) from its first look at the cache to
    its link: two builds into one directory, as a build with and one without `--debug=none`
    are, run one after the other (`note: waiting for another build in DIR`), so neither
    compiles an object the other is writing or keys it (cache_test runs two at once). Where the
    file system has no locks (`lockf` fails with ENOLCK, EINVAL, EOPNOTSUPP or ENOSYS) the build
    goes on without one and prints `note: DIR cannot be locked`: two builds into one directory
    are then not serialised, and a debug object can be paired with a no-debug key as before B3.
    On NFS a hung lock daemon can make the wait for the lock last as long as it hangs. `snakehead
    stubgen` holds the lock too, to the end, since clang reads the runtime's module (`snakehead.pcm`)
    in it. A job's `on_success` that raises (a file it reads is gone) fails that job: no later
    job starts, the running ones are waited for, and the exception is raised after them.
    Builds into different directories meet only in the shared cache: each file written
    there goes through `Toolchain.write_file_atomic`, a temporary of its own (process id and a
    random part) renamed over the target; a rename that is refused (Windows, the target open in
    another process) is success when the target already holds the same text. The cached MSVC
    environment is written so too. `cache_test` runs four cold builds into one fresh cache.
  - **The link's key** names the whole link command (`Toolchain.link_flags_key`: the driver, the
    toolchain, every flag, the libraries as named, the symbols pulled), not only the stack
    reserve, and the build's inputs record names it too, so a changed link flag (the Emscripten
    `-sSTACK_SIZE`, `SNAKEHEAD_LINK_FLAGS`, a new Snakehead's) links again, compiling nothing.
  - **Measured** in WSL2 (16 threads, with other work on the machine: a load of about 3),
    clang 21.1.8 with ld.lld 21, `tools/buildbench.py --no-rust` in the dev profile, one run
    each, seconds. "before" is the serial build, "-j 1" and "-j 3" this build (3 jobs, as the
    machine was shared; the default is the cores):

    | program | build | clean | function body edit | method edit, `mod_0` | method edit, `core` |
    |---|---|---|---|---|---|
    | chain, 100 modules | before | 28.2 | 0.71 | 22.5 | 22.8 |
    | | -j 1 | 28.3 | 0.74 | 24.1 | 22.5 |
    | | -j 3 | 10.3 | 0.74 | 8.39 | 8.25 |
    | wide, 100 modules | before | 28.9 | 0.74 | 1.06 | 23.2 |
    | | -j 1 | 27.6 | 0.73 | 1.04 | 22.7 |
    | | -j 3 | 10.1 | 0.68 | 0.85 | 8.29 |
    | chain, 400 modules | before | 194 | 2.55 | 192 | 195 |
    | | -j 3 | 125 | 2.42 | 125 | 117 |
    | wide, 400 modules | before | 95.0 | 1.89 | 3.74 | 90.5 |
    | | -j 3 | 31.5 | 1.77 | 3.23 | 30.1 |

    - The two steps of a clang module cost nothing beyond the noise of these runs serially
      (`-j 1` against before), and three jobs build the wide program three times as fast.
    - The chain gains less at 400 modules (1.6 times): its critical path is the chain of 400
      `--precompile` jobs, about 0.3 s each, as S3 above expected. S2's smaller BMIs, then S5
      or S7, are what shorten it.
    - An edit that compiles one module is not faster: what is left of it is the front end and
      the link (S6b).

**S4. The runtime's template instances, once per program (prototype first).**

- 122 of `mod_50.o`'s 180 functions are instances of runtime templates that every module
  generates again (`snakehead::list<T>` at the module's `T`, and so on).
- The front end knows every instantiation the program makes. It can write one more
  translation unit, `<program>_instances.cpp`, that instantiates them explicitly, and an
  explicit instantiation declaration (`extern template`) of each in the interfaces that use
  them.
- Only `dev` does this: `release` keeps them inline.
- The prototype measures the gain on `mod_50` first (estimate: code generation and back end
  from 213 ms to about 90 ms) and checks clang's and MSVC's support for `extern template`
  across a named module's interface.

**S5. Batches (only if S1 to S4 fall short of the clean-build target).**

- Several Python modules in one C++ named module, each still its own namespace, so that a
  clean build pays the fixed costs once per batch instead of once per module.
- A module edited since the last clean build leaves its batch and is compiled alone, so an edit
  never compiles a whole batch.
- This complicates the cache, the source map and the BMI graph, so it is prototyped only after
  S1 to S4 are measured.

**S6. A front end that grows with the program, then with the edit.**

- **S6a, algorithmic: no change of form.**
  - The recursion test becomes one pass of Tarjan's strongly connected components over a call
    graph whose edges are collected once.
  - The fixed points of `raises_and_faults` and `realtime_and_rules` work on per-function
    local facts collected once (what a body raises itself, its call edges), with a worklist
    over the reverse edges, instead of walking every body on every round.
  - `func_key` and `meth_key` are made once per function and kept in it, not formatted with
    `Printf` at every lookup.
  - Then `perf` again, until `check` of the 400-module programs grows linearly. Target: 1 s or
    less at 400 modules.
- **S6b, per module.**
  - Lowering runs only for the modules whose C++ may change: a module's own HIR changed, or
    one of the facts it read did. Lowering records the facts it reads, as inference records the
    records it reads ("Instances reused across runs" under Inference).
  - Checking runs again only for the modules whose source or imported interfaces changed. The
    whole-program analyses then run on per-function summaries, not on bodies.
  - The state lives in a cache on disk (decision 4), so that separate `snakehead build` runs, CI
    and the editor share it:
    - **Where:** `<build dir>/<toolchain>-<profile>/front/<module>.hir`, one file per module.
    - **The key:** the Snakehead executable's digest, the module's source digest, the interface
      summaries of the modules it imports (the same closure as an object's key), the project's
      options and the record of written hints (`snakehead.hints`).
    - **What:** the module's checked HIR, its interface summary, its per-function local facts
      (the inputs of the whole-program analyses), and the inference records it read and wrote,
      written with OCaml's `Marshal`. Since `Marshal` is not type-safe across versions, the
      executable's digest in the key is what makes reading safe. A file that does not read back
      is ignored and the module is checked again.
    - **Cross-module references:** a module's HIR points at other modules' functions, classes
      and fields. On disk such a reference is its key (`func_key`, `meth_key`, the class's
      qualified name), and loading links it to the entity of the module that defines it, which
      is loaded or checked first (the import order). This relinking is the main new code.
    - A resident `snakehead watch` can come later on top of the same cache, keeping it in memory.
  - **Built (B6, part 1).** The per-function digest that the cache's keys need is
    independent of where a function is: a line moved above `tests/cases/closures.py` used to
    change 16 functions' digests and rename 30 closure entries, and now changes none. The
    change is described under "Timings". The cache itself (the disk state, cross-module
    relinking, inference per component) is not built.
  - **Built (B6, part 2).** The key plan (the "plan" stage: the keys and what is up
    to date) recomputed each unit's *whole* import closure, and each interface unit's digest
    for every (unit, imported unit) pair, on every build, and re-read the runtime's newest
    time twice. In the chain program that is O(N^2) (the closure is as deep as the program),
    and at 400 modules it is the largest stage of an edit after the compile. Now each unit's
    closure and each interface digest are computed once per build, the runtime's newest time
    once, and a file's digest once (the runtime's, the collector's and Class's headers are
    read once, not once per unit). The values are unchanged — the unit import graph is acyclic
    (import cycles are merged into one unit), so the memoized closure is the same set, and
    `deps_of` still sorts — so no object key changes and no object is left stale; the closure
    and interface caches are per build and the file digests reset at its start. A back edge,
    which no unit graph has, keeps the node itself (a superset of the deps). Measured on
    Windows (clang 18.1.7, `build --timings`, `-j 4`, one function body edit, the plan stage;
    the median of three edits, after one clean build):

    | program | before | after |
    |---|---|---|
    | chain, 100 modules | 0.24 s | 0.11 s |
    | chain, 200 modules | 0.82 s | 0.19 s |
    | wide, 100 modules | 0.12 s | 0.11 s |

    The wide program barely moves (its closure is shallow); the chain, whose closure is as deep
    as the program, falls about 2 times at 100 and about 4 times at 200 modules, and the gap
    grows with N. `tools/buildbench.py --no-rust --repeat 3 -j 4 -n 100 --shape chain` agrees on
    the whole edit: 1.52 → 1.36 s (a function's body), 1.75 → 1.60 s (a method's body, `mod_0`),
    1.40 → 1.25 s (`core`). The before figure grows with the square of the modules (0.24, 0.82:
    about 3 s at 400 by that growth); the after figure grows with the modules it checks (0.11,
    0.19), so the saving is the largest exactly where the 0.3 s criterion is judged. 400 modules
    was not measured on this machine.

    The rest of B6 — the per-module disk cache of checked state, and lowering/emission
    skipped when a module's own HIR and the facts its lowering reads are unchanged — is not
    built. Keying a lowering cache on the interface summaries alone would be unsound: the
    summaries leave out the recursion and safe-point facts (`counts_func`, `polls_at_entry_*`)
    and the unset facts that lowering reads, so a change there would not invalidate the
    module. It needs the facts-read record (part 3, below) before it can be safe.
  - **Built (B6, part 3).** The facts-read record itself: `Semantic.Facts` records,
    per function, method and class, each whole-program fact its lowering read and the value it
    read (the recursion/counts/safe-point facts, raises and fails of callees, a loop's poll, a
    value's raises through its type, the global raise tables, unset and escape-frame facts). The
    `--timings` JSON's `facts` holds each module's records by owner: the record's size and a
    digest of it. The owners and the ids are stable names (a function's module and C++ name, a
    method's `meth_key`, a class's qualified name, a closure's ordinal), so a line moved above a
    function changes no record; a fact that changes (a callee now raises) changes the records of
    the lowerings that read it. `tests/cache_test.py` checks both on a copy of `tests/cache/farm`.
    The details are under "Timings".

    Measured on `tools/buildbench.py --generate`'s wide 100-module program (Windows 11, clang
    18.1.7, `build --timings -j 4`, four edits, medians, the record on and then off on the same
    program): `lower` 0.111 → 0.128 s and `digests` 0.014 → 0.017 s with the record on, so about
    0.02 s more per edit on 1311 owner-records; an ordinary build (recording off) pays a flag
    test per accessor. The cache
    is not enabled: its key also needs a resolver that re-derives each recorded value from the
    freshly checked program without lowering, and the record does not yet cover
    `Cpp_shape`'s rebound-variable facts, constants, `Effects.runtime_text` or reflection.
    Those and the cache's format are not built.
  - **Where an edit's time goes now** (Windows, clang 18.1.7, `tools/buildbench.py --generate`
    wide 100 modules, default jobs, `build --timings`; one run): an edit that compiles one
    implementation unit takes 1.35 s. The front end is 0.52 s (parse 0.16, check 0.05,
    analyses 0.08, lower 0.09, emit 0.03, program 0.12), the key plan 0.13 s (every unit's
    import closure), the compile 0.29 s and the link 0.21 s. So skipping `lower` and `emit`
    alone saves 0.12 s; the rest of the front end (parse, check, analyses, program) is what
    S6b's cache must remove. After B6 part 2 the plan is no longer the second cost (above); the
    front end's stages (parse, check, analyses, program, lower and emit) are what remains for
    the disk cache of checked state.
- **Inference without a fixed cap of runs.** A program whose inference needs more than 500 runs
  stops with "type inference did not settle". The generated program of "Inference" stops there
  at 160 groups (6.7k lines), and its time grows with the square of the records. The restarts
  become local to a strongly connected component of the unannotated functions, and the cap
  counts per component.
- Estimate for a method edit at 400 modules after S1 to S3 and S6: front end 0.2 to 0.3 s, one
  implementation unit 0.4 s, link 0.21 s, so about 0.9 s against Rust's 2.1 to 3.5 s. A
  function body edit gets the same.

**S7. A direction, not a plan: a code generator of Snakehead's own for `dev`.**

- After S1 to S6, what is left of a compile is mostly clang parsing C++ that Snakehead wrote: the
  90 ms front end of a 200-line module, and the process.
- Emitting LLVM IR directly (or using a fast code generator in the manner of Cranelift), and
  caching objects per function rather than per module, removes that cost. The C++ path stays
  the reference and the `release` path.
- It means two back ends with the same semantics, so it is decided only on S1 to S6's numbers,
  if the clean build still loses to Rust.

**Also: the fastest loop needs no compiler.** The same source runs on CPython with the same
results (SPEC.md 3.1). On the desktop, a program runs under CPython while it is
being written, with hot reload, and is compiled only to ship it. Snakehead's build speed matters
for shipping and for testing the compiled build, and S1 to S6 are for those.

## Targets

For the 400-module programs, chain and wide, in the `dev` profile, against Rust's debug build
on the same machine:

| | Rust debug (chain) | target | steps |
|---|---|---|---|
| function body edit | 2.2 s | under 1 s | S1, S6 |
| method body edit (`mod_0`, `core`) | 3.5 s, 2.1 s | under 1 s | S1, S2, S3, S6 |
| nothing changed | 0.07 s | as today (0.05 s) | |
| clean build | 9.4 s | 9.4 s or less | S1 to S4; then S5 or S7 |

Estimate for the clean build after S1 to S4, wide program, 4 cores: 400 modules × about 0.2 s
÷ 4, plus the `precompile` jobs, plus the runtime. That is 30 s or more: still about 3 times
Rust's. **The edit targets are within reach of S1 to S6. The clean-build target is not without
S5 or S7**, and that is why they come last, decided on the measured numbers.

## A large program

**Status: built** (2026-12-31), but for what "Not done" names. Everything before this section is about modules of a hundred lines. This is about a program with modules of ten thousand:
the checker that `python_of_ocaml` makes from the compiler's OCaml, 149 modules, 180 C++ sources and 65 MB of C++. Its aim is a clean build in a few
minutes on four processors, and one after an edit in some tens of seconds.

Clang 18, a Linux container of 4 processors; **one run a number, and the machine's own speed varied by a tenth or two**, so read them so.

| seconds | before | now | OCaml's own (dune, the whole compiler) |
|---|---:|---:|---:|
| release, clean | about 1,200 (the sum of its stages) | 541 | 42 |
| dev, clean | not measured | 375 | |
| release, the body of one function edited | not measured | 106 | 17 (one module) |
| dev, the same | not measured | 99 | |
| nothing changed | the front end again, as the program has warnings | 0.1 | |

| stage of the release build | before | now |
|---|---:|---:|
| the front end, up to the C++ (one processor before) | 445 | 92 |
| compiling, seconds of processor | 1,675 | 997 |
| the link (ThinLTO), seconds of processor | 1,103 | 566 |
| the bitcode it reads | 1.69 GB | 0.39 GB |
| the executable | 792 MB | 274 MB |

**What the time was**, and what was done:

- **The headers, 180 times.** The sources read 271 MB of generated headers between them, and instantiated what these use. They are precompiled once
  (`Build.program_pch`), with `-fpch-instantiate-templates`: compiling took 1,176 s for 1,675. It gained nothing at first: an empty `bytes`, `str` or
  `list` was no constant, so each `inline` variable of a header had an initialiser that every source which read the header made again. They are `constexpr` now.
- **The debug information was three quarters of the bitcode.** With the lines alone (`--debug=lines`, the default of a release build):
  997 s for 1,176, and the link 566 s for 923. What an error's report reads is the same.
- **LLVM checked its own work in the link** (`--disable-verify` now): 1,103 s to 923, with the constants above.
- **The front end searched lists** whose length is the program's: private names, the instances of a generic class, function values by type, closures by the function
  that holds them; and a line of two megabytes was copied for each of the lines it was broken into. Some fifteen places, each a table now. The C++ is the same to the byte.
- **Lowering and printing by several processes** (`Workers`).
- **A program with warnings was built again each time**, to give the warnings again. They are kept.

**Tried, and left:**

- **No link-time optimisation:** the link takes 5 s, but each source is optimised in full: 1,441 s of processor for 1,563, and the checker runs 5% slower.
- **`-O2` for `-O3`:** the same time to compile.
- **Fewer template instantiations in the shadow stack's headers:** no difference.
- **`-fpch-codegen`** (what the precompiled header instantiates is compiled once, for dev): 22.6 s for 20.6 of one source. Its functions are 1,100 of the 15,600 such that the source has.
- **Names for the unions:** most were there already ([readable-cpp.md](readable-cpp.md)); 27,000 are written out, 4.5 MB.

**The whole compiler** (2027-01-01): since then `python_of_ocaml` translates all of the compiler, 385,000 statements, and with that program the front end was
most of what a build after an edit took. Clang 18, the same kind of machine, `--release --debug=none --separate-methods` without link-time optimisation,
as `tools/self_host.py` builds it; one run a number:

| seconds | before | now |
|---|---:|---:|
| clean | 766 | 599 |
| one function of `lower/analysis` edited (33 sources compiled) | 349 | 182 |
| the front end alone, up to the C++ (`emit cpp`) | 254 | 96 |
| dev, clean | not measured | 464 |
| dev, a line more in `lower/analysis` (28 sources compiled before, 2 now) | 165, with most of the front end's gain in it | 106 |

What the time was, and what was done; the C++ is the same but for the order of a few declarations:

- **The second run of the analyses.** The rewrites of the HIR change few bodies (92 of 34,732 functions), and the raise sets were worked out from
  nothing again. `Effects.raises_and_fails ~again` goes on from the solution before, with the changed bodies alone; where a cycle of calls is another, anew.
- **Inference checked every body in each of its runs** once one function of the program had no hint. A typed body that names nothing that waits for a record
  is left for the last run (`Infer.complete`, `Unchanged.is_complete`).
- **Definite assignment compared every pair of the flags' states** of a function with many matches; they are sorted now: 15 s to 1.
- **Tables whose keys all met.** The hash of a type was the same for every instance of a generic class, and this program is made of one list type. The key of
  a function was a string made at each question.
- **Sets and lists of classes** are joined by marks, the locals of definite assignment are Patricia tries (`Id_set`), and what the runtime may run for a type is one
  node of the call graph and not an edge for each caller.

A function so small that its body stands in its module's header has its Python lines there, so a line more in the module compiled every importer again. A dev build leaves
these bodies in the source (`Decls.bodies_in_headers`). A release build has them, and pays that.

**Programs of many modules** (2027-01-01). The compiler is one program, and not one like most: it has few classes that derive from others. Of the generated programs of `tools/buildbench.py`
(`wide`: a class in each module that derives from one of `core`; `chain`: each module imports the one before it), dev, the same machine, one run a number:

| seconds | lines | before | now |
|---|---:|---:|---:|
| `wide`, 400 modules, one function's body edited, the whole build | 29,000 | 15.0 | 5.2 |
| `wide`, 1,000 modules, the front end alone | 73,000 | 96 | 12 |
| `wide`, 1,000 modules, one function's body edited, the whole build | 73,000 | more than 96 | 11 |
| `chain`, 1,000 modules, the front end alone | 73,000 | 24.5 | 14 |

- **A virtual call asked each override** at each call of it: in what it may change (`Touches`), in what it keeps (`Escape.arg_escapes`) and in what it raises
  (`Effects.callee_raises`). With a class in each module and a call in each, that is their product. It has one answer now, kept until what it rests on is another.
- **One table of `Field_ranges` was made anew for each function**, and a worklist's order was kept in a tree.
- **What an import reaches** was walked at each import (`Front`, for an Enum's twin), and a module's headers were looked for in lists.
- The order of the modules' tops is followed in each run of the inference, which looks at every body that they come to. In a program of 2 MB and more (`Unchanged.large_from`)
  it is left to the check that counts: 35 s to 3 for the compiler. Where such a program has two errors, the one that is told may be another than in a small one.

### Keeping what was found of modules that did not change

Looked at with these figures (2027-01-01), and **not built**. What was considered:

| way | an edit of the compiler (front end, 100 to 120 s) | why not now |
|---|---|---|
| A. units with open borders ([separate-compilation.md](separate-compilation.md)) | the edited unit alone | it changes what is inferred and refused at a border, and what dev code costs; its step 1 is to be measured first |
| B. a process that stays, forked at each edit, with the changed bodies put in | *est.* 25 s | the distributed compiler, which is the translated one, has no fork, and Windows none at all |
| C. the C++ of a module kept by its HIR and the facts that its lowering read | saves at most the lowering and printing, a quarter | a fact that the record lacks is wrong code: what the lowering reads is in part of some 630 global tables of the compiler, and `Facts` has 37 kinds |

- **The time was not where reuse would save it.** For a program of the usual kind the front end was quadratic, and a cache of it would have hidden that, while a clean build kept it. It takes about 0.16 s for a thousand lines now.
- So an edit of a program of 30,000 lines takes 5 s, and one of 73,000 lines 11.
- **When to look again:** where programs past 100,000 lines are common. Then A, whose first step says what it refuses. B would serve the compiler's own developers alone, who have the OCaml build (17 s).

## The tasks

| task | what | needs |
|---|---|---|
| B1 | S1: profiles, lld, `release` with LTO | |
| B2 | S6a: SCCs, local facts and worklists in `Effects`, keys made once; `check` linear | |
| B3 | S3: the job graph, `-j`, two-phase clang compiles | |
| B4 | S2: interface and implementation units, the new keys, the source map; `cache_test.py`'s table again; the `release` measurement of decision 2 | B3 |
| B5 | S4: prototype of the instances unit, then the implementation if it pays | B4 |
| B6 | S6b: per-module checking and lowering on the disk cache, inference per component | B2 |
| B7 | S5 prototype, or the S7 decision | B1 to B6 measured |

B0, B1 and B2 are small and independent of each other, and come first. B2 helps every build,
in every profile.

## Decisions

The questions this note asked, answered one by one:

1. **The default profile: `dev`.** `snakehead build` and `snakehead run` build `dev`, and `--release`
   (and `profile = "release"` in `[build]` of snakehead.toml) is the optimised build, as with cargo. The timing
   tools pass `--release`.
2. **The `release` form: S2's split in both profiles, with link-time optimisation in
   `release`** (ThinLTO with clang, `/GL /LTCG` with MSVC) to inline across modules. The cache,
   the source map and the tests have one form. B4 measures aobench and the reentry test with
   ThinLTO against today's form first. If the split is slower than noise, `release` keeps
   today's form and this decision is taken again.
3. **The linker: lld when it is found** (`ld.lld` on Linux, `lld-link` with clang on Windows),
   falling back to the platform's linker with a one-line note. MSVC builds keep `link.exe`, with
   `/INCREMENTAL` in `dev`. Amended after B1's measurement: clang's `dev` builds
   on Windows link with `link.exe`, incremental (lld-link writing a PDB was slower), and lld-link
   links its `release` builds, for ThinLTO; Linux uses lld in both profiles.
4. **S6b keeps its state in a cache on disk**, not first in a resident process: separate
   `snakehead build` runs share it. S6b above says what the cache holds and how it is keyed. A
   resident `snakehead watch` may come later on top of it.
5. **What "faster than Rust" is held to:** the edit rows of the targets (a function body edit
   and a method body edit under 1 s on the 400-module chain and wide programs, `dev` profile,
   faster than Rust's debug build on the same machine) are a release criterion of the compiled
   export. The clean build is a goal, not a criterion, until S5 or S7 is
   decided. The last measurement of the 400-module programs (B4b, under S2) has about 5 s for an edit:
   not met then.

## Limits of this note

- One machine (a 4-core Linux container), clang 18 only, and one run per number in the size
  tables (medians of three only in the per-module table). MSVC, Windows clang and WebAssembly
  were not measured.
- The two programs are generated and regular. A real game has bigger modules, more generic
  code and a shallower import graph than the chain.
- The Rust twin is close to the Python program, not equal: it prints 3740 where the 10-module
  Snakehead program prints 3742, from a detail of the update step. That does not matter for
  build time.
- The estimates for S2 to S6 are sums of measured parts, not measurements of the steps. Each
  step's task measures it.
