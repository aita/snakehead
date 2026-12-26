# The build

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## The header form (the default)

`snakehead cpp`, `build` and `run` build the header form by default; `--modules` chooses the C++20
module form instead, and snakehead.build `build(modules=True)` makes that a project's default
 (SPEC.md 7.3).
Each Python module becomes an ordinary header and source. `Cppgen.Split` makes the two files
from the module's C++ tree:

- **`m.hpp`** (`#pragma once`): the standard headers, `snakehead/snakehead.hpp`, the host headers and
  the headers of the program's modules it imports or names, then `namespace m` with the
  classes (their member functions declared, as in the module form's interface unit; a
  generic class's are defined after it, in the header:), Enums, constants as `inline
  constexpr` variables, inline functions, templates (generic functions and classes, and their
  descriptors), and a declaration of every other function with its comment and its default
  arguments.
- **`m.cpp`**: the headers of the module's whole import closure, each after the ones it
  includes, then `#include "m.hpp"`, then what must be defined once: the bodies of the
  namespace-scope functions that are not inline, constexpr or templates (their defaults left
  out), the member functions of the classes that are not templates (out of line, as in the
  module form's implementation unit: "The build cache"), and the heap classes' `gc_type`s and
  `descriptor`s.
- **A release build without link-time optimisation** (GCC, Emscripten, clang without lld:
  `Toolchain.lto` false) keeps the member functions inside their classes, in the header,
  implicitly inline, as before B4b: there no link inlines a method into another module, and
  release must not get slower at run time. Such a build compiles a module's includers
  again for a method edit, which matters in dev, not in release.
- **The includes do not nest with the chain of imports.** A header includes the headers of the
  modules it imports, so a chain of modules nested its includes as deep as the chain, and clang
  stops at 200 (`#include nested too deeply`, with no flag to raise it): the 400-module chain of
  `tools/buildbench.py` did not build. Each source includes the headers of its import closure
  first, in dependency order, so when a header's own includes come, `#pragma once` finds them
  included already: the generated headers are opened one level below the source, whatever the
  length of the chain (`tests/header_depth_test.py`, a chain of 250, measures it and asserts
  that depth; with `--cc` it builds the chain). The same test checks, with `--cc`, that each
  generated header compiles on its own (`-fsyntax-only`, first in an otherwise empty source),
  since a source includes the whole closure first and would not notice a header that lacks one
  of its own includes. `--layout gcc` checks the layout above (members in the header in a
  release build without link-time optimisation, out of line otherwise).
- **Hand-written code is not flattened.** A hand-written main or host source that includes the
  root module's header (`tests/hosts/regions/regions_run.cpp`) gets the nesting of the chain
  again: clang's include depth of 200 applies to it. Such a source includes the headers of the
  closure first, in dependency order, as a generated one does, if its program has a chain that
  long.
- **The order** inside a header is the module's own (`module_order`): a function's definition
  is replaced by its declaration where it stood, so what an inline function or a class sees is
  unchanged. Headers include each other without a cycle: modules that import each other in a
  cycle share one merged header ("The build cache").
- **Linkage:** the generated code has no entity with internal linkage (no `static` at namespace
  scope, no unnamed namespace), so nothing local to a translation unit lands in a header; a
  private name (`_x`) is in the header too, but its module's namespace keeps it from others'
  names.
- **The entry point** `<program>_main.cpp` includes the first module's header, after the
  headers of its import closure, as a source does. A module named
  `<program>_main` would share its file and is rejected in this form.
- **The runtime** is included as headers and built from `runtime/src/*.cpp` as ordinary
  translation units (`snakehead_rt_*.o`, once per toolchain), so each of its objects is defined
  once. Every translation unit is compiled with `SNAKEHEAD_NO_MODULES` defined and the build
  directory on the include path, so a hand-written main can include the generated header
  (`tests/hosts/regions/regions_run.cpp` builds either way).
- **Hosts:** a host API given as a header (`__cpp_header__`) works as with modules. One given as
  a C++ module (`__cpp_module__`, or a module interface in `sources(...)`) is rejected: "the
  host API host that reentry.py imports is a C++ module: a build without C++ modules
  (the default, build(modules=False), or --cc gcc) needs its host API as a header
  (__cpp_header__)".
  Mixing an imported host module with the runtime included as headers would give two
  `snakehead`s, one attached to the module and one not.
- **The source map** has a `file` section for each `.hpp` and each `.cpp`: a fault in an inline
  function or a template is reported at its line in the header (`(generated C++:
  arcade.board.hpp, line 38)`), one in a function body or a member function at its line in the
  source. An import cycle's merged header (or interface unit) holds several modules' code, so
  it has one section per member, each with that member's lines; the runtime looks in every
  section of the file (`report.cpp`, `in_program`).
- **Continuation lines in the source map:** a statement's records give its first line; an
  operation that can fault in its own frame on a later line of the statement (a subscript, a
  field read, a division or power that may fault, a built-in that faults: `Lexpr.lexpr_k`) is a
  `Cpp.Lined` operand, which the emitter starts on a C++ line of its own with a record of its
  line. The report of a fatal error reads that line from the debug information: DWARF gives the
  operand's own (Linux, WebAssembly); CodeView (Windows: MSVC, and clang there) gives the
  statement's first line. A traceback does not read it: its lines are constants that the
  compiler writes at each test. On Windows `tests/corpus_test.py` still accepts the first line
  for `fault_continuation_line` and `fault_continuation_arg`, and in what `lines_of_operations`
  prints. GCC (13 and 14) records the line of
  an inlined call whose class result is passed by value as another call's argument at the line
  where that call starts (its `DW_AT_call_line`). So the emitter writes a call's argument that
  is a `Cpp.Lined` operand through `snakehead::line_arg` (`core.hpp`), which binds it to a
  reference first: the operand keeps its own line, at the cost of a move into the parameter
  (`fault_continuation_arg`). The runtime's own calls the lowering writes around operands
  (`snakehead::own::add` and the rest, `int.hpp`) take their operands by reference anyway.
- **The build cache:** a module's object is keyed by its header and source and the headers
  (comments blanked) of the modules it includes, directly or not; a summary's C++ interface is
  then the header too. It holds every line an includer compiles and no body only the source
  compiles. The same edits recompile the same modules' sources (`tests/cache_test.py
  --no-modules`): a method's body, as a function's, its module's source alone (since B4b; until
  then the member functions were in the header, inline, and such an edit compiled every module
  including it). The generated headers' directory is on the
  include path but not part of the host key.

The header form costs build time: every translation unit parses the runtime's headers, which
the module form reads once as a BMI. Measured (seconds, the median of three; the
runtime already built; zoo's edits are in `geometry/vec.py`, which the other modules import:
`dot`'s body, then `Vec.scaled`'s, a member function, then in the header; spells' are `main`'s
body, then `Mage.combo`'s; before B4 and B4b, so the method rows compiled every importer):

| program | toolchain | form | clean build | function body edit | method body edit |
|---|---|---|---|---|---|
| zoo | clang 18 (Windows) | modules | 2.63 | 0.36 | 1.65 |
| zoo | clang 18 (Windows) | headers | 4.35 | 0.78 | 3.67 |
| zoo | MSVC | modules | 3.52 | 0.22 | 0.87 |
| zoo | MSVC | headers | 6.01 | 0.68 | 3.12 |
| zoo | clang 18 (WSL) | modules | 1.81 | 0.20 | 1.13 |
| zoo | clang 18 (WSL) | headers | 3.58 | 0.56 | 3.04 |

## Build speed: the header form by default

The header form is the default ("The header form", above). Three changes came with it.

- **A shared runtime cache** (`SNAKEHEAD_CACHE_DIR`, or `%LOCALAPPDATA%\snakehead\cache` /
  `$XDG_CACHE_HOME/snakehead`, off with `SNAKEHEAD_NO_CACHE`). The runtime's objects (header form:
  `runtime/src/*.cpp` and the collector's `gc.cpp`; module form: the runtime module) are compiled
  once per toolchain, profile, debug information and `SNAKEHEAD_CLANG_FLAGS`, keyed also by the
  runtime's path and newest file and by this Snakehead executable's digest, and copied into a
  build directory that has none (`Build.runtime_cache_dir`; not with MSVC). Every file is written beside and
  renamed into place, so a build that stops halfway publishes nothing the next one trusts; a
  cache entry is used only when every file is there and its `<object>.key` holds this key. The
  build directory's lock still serialises builds into it; two builds that miss the cache at once
  simply compile twice and publish equal files.
- **Standard modules' objects in the shared cache** (`Build.std_cache_root`; the header form with
  clang or GCC): `std/<module>-<key>/` holds a module's C++, the headers it includes and its object, which
  is compiled from there, so that its debug information does not name one program's build directory. The
  C++ of most standard modules is the same in every program, so a second program compiles its own
  files alone; the key holds all of the C++ and every option an object is keyed by.
- **ThinLTO's cache in the shared cache** (`thinlto/`, the release profile; beside the executable without a
  shared cache): lld names each entry by all it is made from, and prunes it itself, at most every 20 minutes:
  14 days unused, 1 GB.
- **The limits of the shared cache** (`Build.prune_cache`): in each of `runtime/`, `pch/` and `std/`, when
  something is put in, at most once a day, entries no build used for 14 days go, then the least recently used
  past 1 GB; none used within a day goes. A build that finds its entry gone makes it again, the
  precompiled header too, which clang refuses once the header it was made from is another file.
- **To clear the shared cache, delete its directory.** The next build makes what it needs; one already
  built stays up to date.
- **A precompiled header of the runtime's headers** (`Build.runtime_pch`): the header form's
  units each include `snakehead/snakehead.hpp`, `snakehead/check.hpp` and
  `snakehead/class/class.hpp`, about 9,000 lines; one clang `-include-pch` of them, cached by the
  same key as the runtime plus the project's defines (`SNAKEHEAD_DEBUG`,
  `SNAKEHEAD_NO_MODULES`, the project's, shipping's), is loaded by every unit instead. The PCH
  is built with exactly the flags and include directories of the units, so the preprocessed
  state matches; the generated headers still include those headers, and `#pragma once` in the
  PCH turns the includes into no-ops. The runtime's own sources that read those headers are compiled with
  it too (`Build.reads_headers`; not on Windows, nor with defines of the project's): with an empty cache some 25 of
  them parsed the headers each, and `tests/corpus/aobench.py` took 44 s of processor time in dev and 76 s in release;
  30 s and 61 s since. `snakehead-pch.pch.headers` beside it has the size and the
  time of each header it read, the system's too: clang refuses it once one has changed, after a system
  update for instance, so it is then made again.
- **Interfaces import only what their declarations name** (the module form, `--modules`): every
  name from another module is written fully qualified (`Cnames.qualify`), so an import whose
  namespace an interface's text does not name is one only its bodies use, and it is left to the
  implementation unit (which imports it as before). The interface still waits for the BMIs it
  names, and at most those (`Build.generate`'s `interface_imports`, `Build.interfaces_closure`),
  so a chain of modules no longer serialises its interfaces: only the modules a declaration
  reads do. A module's initialization is unaffected: the generated code calls each imported
  module's `snk_h_init` itself, and C++ import declarations only carry names. An importer's
  object is still keyed by its whole Python import closure when it is an implementation unit,
  whose bodies can call anything imported; an interface's key holds the interfaces it names.

Measured on Windows 11, 16 logical cores, clang 18.1.7, Rust 1.99.1, on the 100-module chain
and wide programs of `tools/buildbench.py`. The machine was shared with other work, so the
absolute numbers are higher than on an idle one, and both Snakehead and Rust were slowed alike;
the clean rows are the best of three interleaved runs, the edit rows the median of three.

| 100 modules | header form (the default) | module form (`--modules`) | Rust debug | Rust release |
|---|---|---|---|---|
| chain, clean (warm cache) | 12.4 s | 24.2 s | 7.4 s | 2.9 s |
| chain, clean (cold cache: runtime and PCH compiled too) | 17.5 s | — | — | — |
| wide, clean (warm cache) | 12.4 s | 23.3 s | 4.8 s | 2.9 s |
| wide, clean (cold cache) | 15.0 s | — | — | — |
| chain, function body edit (`helper_0`) | 2.5 s | — | 1.35 s | |
| chain, method body edit (`Walker0.score`) | 3.4 s | — | 1.46 s | |
| wide, function body edit (`helper_0`) | 1.7 s | — | 1.21 s | |
| wide, method body edit (`Walker0.score`) | 2.2 s | — | 1.26 s | |
| nothing changed | 0.15–0.28 s | — | 0.11 s | |
| check only (`snakehead check` / `cargo check`) | 0.39 s | — | 0.92–1.06 s | |

The same generated programs, on the same machine, before and after the three changes (the base
is the tree at 7a742bab; both rows are the header form, built into a fresh directory, best of two
interleaved runs):

| header form, 100 modules | before | after |
|---|---|---|
| chain, clean | 22.9 s | 10.4 s |
| chain, one function body edit | 3.30 s | 2.42 s |
| wide, clean | 20.6 s | 12.6 s |
| wide, one function body edit | 3.09 s | 2.40 s |
| a small program (`tests/cache/farm`, clean) | 6.5 s | 1.24 s |

The runtime cache removes the runtime's compile from every program after the first for a
toolchain (header form: a compile for each `runtime/src/*.cpp`, and the collector's; module form:
the module interface and implementation unit), and the PCH removes the runtime headers' parse from every unit; the
small program shows the runtime's share of a build (it has four sources of its own). A generated
source of the chain, whose header includes its whole closure, compiles in about half the time
with the PCH; in the wide program (a header of its own only) the runtime headers are most of what
it parses.

**Shared runtime library (DLL/.so): not built, and why.** The runtime keeps per-thread state in
headers as `inline constinit thread_local`: `snakehead::context` (the exception and fault state,
errors.hpp) and `snakehead::gc::detail::current` (the calling thread's heap, gc.hpp). Header-inline
functions compiled into every generated translation unit read them directly (the recursion
guard and the allocator's fast path), and the runtime's sources do too. A DLL holds its own copy
of both, so the script code in the executable and the runtime in the DLL would use different
exception and heap state. And a thread-local cannot be exported from a DLL at all: clang rejects
`__declspec(dllexport) thread_local` with "cannot be thread local when declared 'dllexport'"
(MSVC's rule is the same). Moving every access behind exported functions would add a call to the allocation
fast path and the recursion guard, which the no-frame-impact requirement (SPEC.md 4.3) does not
allow. What is built instead is the shared **cache** of the runtime's objects above: the runtime
is compiled once per toolchain and profile, not once per program, which is the build-time part
of the DLL's benefit; each program still links its own copy of the runtime's code, so there is
nothing to bundle beside an executable. (On Linux, ELF's unique symbols would let the two
copies be one, so a shared library there is possible later; it does not help the Windows build
that was measured.)

## A program without libstdc++.so (`--static-cxx`)

A program built on Linux needs the C++ standard library's shared object, `libstdc++.so.6`, of at
least the version it was linked with, and `libgcc_s.so.1`: a system without them, or with
older ones, does not start it. `snakehead build app.py --static-cxx`, or `build(static_cxx=True)` in
snakehead.build, links both into the program, which then needs the C library alone (`ldd` lists
`libc.so.6` and `libm.so.6`). Output and faults are the same; only the link differs, so
switching it links again and compiles nothing.

| toolchain | what the option does |
|---|---|
| clang, GCC (Linux) | `-static-libstdc++ -static-libgcc` in the link. It needs `libstdc++.a`: Debian and Ubuntu install it with `g++` (`libstdc++-*-dev`), Fedora as `libstdc++-static` |
| MSVC | `/MT` for every object. It is `cl`'s default, so a program is built so without the option too; the option says it whatever the `CL` environment variable asks |
| clang (Windows) | nothing: it links the static C and C++ runtime by default |
| GCC (Windows, MinGW) | as on Linux |
| Emscripten | nothing: a WebAssembly program always holds its libraries |
| macOS | an error: the system has no static C++ standard library to link, and none is needed, since libc++ is a part of every macOS |

The C library stays shared: a program linked on a newer glibc does not run on an older one, with
the option or without it. A C++ shared library the program uses (`libraries=`, or one that
`snakehead.ffi` loads) still brings its own need of `libstdc++.so.6`. `tests/cli_test.py` builds a
program both ways with clang and GCC, looks at what `ldd` lists and runs it.

## The build cache

`snakehead build` compiles again only what an edit concerns (SPEC.md 7.2, 7.6). Beside each
module's `.cppm` in the build directory it writes the module's **interface summary**,
`<module>.snki` (`snakehead cpp` too, for a program of several modules; tests/golden holds them):

```
snakehead-interface 1
module animals (animals.py)
imports
class Animal: heap
  field name: str
  def __init__(name: str) -> None: noalloc; escapes name
  def speak() -> str: virtual; may allocate; overridden in farm.Dog
def count_legs(xs: list[Animal]) -> int: noalloc
cpp-interface 44234468420188e9d9ad0631289eec43
```

- The facts are what the checker and the whole-program analyses left: signatures, effects,
  which parameters escape, class layouts and which methods are virtual and overridden where.
  They are not part of an object's key (below): they are the record of a module's interface,
  on which a front end per module (S6b, not built) would build.
- **Two units a module** (S2 of "Build speed"): `m.cppm`, the **interface unit** (`export module
  m;`), holds the declarations: classes with their member functions declared, Enums, constants,
  inline and constexpr functions, templates (generic functions and classes, whose member
  functions are defined after their class, beside it, since an importer instantiates them:
  an explicit specialisation of a generic class's member function, a constrained
  generic class's combination, is declared there and defined in the implementation unit:),
  and the declaration of every other function. `m.impl.cpp`, the **implementation unit**
  (`module m;`, with the interface's headers and imports), holds the bodies: every other member
  function, defined out of line (`Vec Vec::scaled(double k) const`), the namespace-scope
  functions and the heap classes' `gc_type`s and `descriptor`s. `Cppgen.Split.split_module`
  makes the two from the module's C++; no importer reads the implementation unit. The source map
  has a `file` section for each, and a fault in a body is reported at its line in `m.impl.cpp`.
- `cpp-interface` is a digest of the interface unit with its comments blanked (they carry Python
  lines, not code; a blanked comment keeps its line, so the code keeps its lines). It holds
  every line an importer compiles and no body only the implementation unit compiles, so the
  caveat that MSVC compiles copies of a class's member functions into importers (checked: a
  stale importer ran the old body) is covered by construction: they are not in the interface.
- **The key** of an object is its unit's digest with the C++ interfaces (above) of every module
  it imports, directly or not; an implementation unit's has its own module's too. An object is
  a function of its own text and the BMIs it reads, so the summaries' facts are not in the key:
  every build generates every module's C++ again from the whole program, so a fact that changes
  an importer's code changes that importer's text, and a fact that does not change it does not
  change its object either. The key also holds the toolchain and its options (the profile among
  them, "Build profiles"), the runtime objects (the stamp of their compile) and the host's C++
  (sources, the headers beside them, a hand-written main); the entry point's holds the first
  module's interface and those it imports. It is kept in `<object>.key`, removed before the
  compile and written (renamed into place) after the compiler succeeded, so an object is never
  taken for one its key does not describe; the executable is linked again when an object
  changed. Host sources are keyed the same way. A build holds its directory's lock
  (`snakehead.lock`), so two builds into one directory run one after the other ("Build speed",
  S3). The interface unit's object is `m.o`, the implementation unit's `m-impl.o` (a module's
  name has no `-`, so no module's object has that name).
- **Whole-program effects stay right**: every build checks the whole program and regenerates
  every module's C++ (in memory; a file is written only when its text changed), so an override
  in an importing module that makes a base method virtual, or a callee that may now raise,
  changes the C++ of the modules concerned, and so their keys and those of what imports a
  changed interface.
- **No change**: `<program>.inputs` records the files the build read (modules, project, stubs,
  host sources), the listings of the directories modules are found in (a new file may shadow a
  module) and the options (the runtime's directory among them); when all are as recorded and the
  executable is there, the build skips the front end too. A build that had a warning to show
  records nothing, so that the next one shows it again.
- `snakehead build --explain` prints each file compiled and the link. `tests/cache_test.py` builds
  a copy of `tests/cache/farm`, edits it step by step and checks exactly which files each build
  compiles, and that the program still prints what CPython prints:

| edit | compiled again |
|---|---|
| none | nothing (no front end either) |
| a function's body, even adding lines (`util.scale`) | `util.impl.cpp` |
| a function's body in the first module | `farm.impl.cpp` |
| a method's body (`Animal.speak`) | `animals.impl.cpp` |
| a subclass in the first module overriding `Animal.speak` | `animals`, `chorus`, `farm` (each both units), `farm_main.cpp` |
| `util.scale` may now raise | `util`, `farm` (each both units), `farm_main.cpp` (`chorus` does not import util) |
| `util.scale` written without hints, inferred as written | `util` (both units: the interface's comment shows the Python signature) |
| `util.py` moved to a `SNAKEHEADPATH` directory | `util` (both units: the file is named in the comment at the top) |
| the first `--release` build | everything (its own directory, `<toolchain>-release`) |
| none, then back to dev | nothing (each profile keeps its cache) |
| a function's body, built in dev and then in release | `util.impl.cpp` in each |

An import cycle (4b) is one interface unit with an implementation unit per member, so its
keys are per unit: the cycle unit's key holds its text and the closure of its imports, and each
member's implementation unit keys on the cycle unit. A body edit in one member
compiles that member's `.impl.cpp`; an edit of any member's interface compiles the cycle unit,
every member's implementation unit and the importers (the price of one unit per cycle). A build
removes the files a previous build of the program wrote and this one does not (a cycle unit
once the cycle is broken), from the list in `<program>.generated`. cache_test checks these on
`tests/cache/cycle`.

The header form compiles the same modules, each as its one source (`util.cpp` for `util.cppm`
and `util.impl.cpp`; "The header form").

### Timings (`--timings`)

`snakehead build --timings` (and `run`) says where a build's time goes (step 0 of its
plan; a permanent tool, not a test). `Syntax.Timing` records wall-clock seconds where each stage
runs, and `Driver.Timings` reports them at the end of the build:

- **On stderr**, a table: `inputs` (whether anything changed: the previous build's inputs read
  and hashed), `parse` (every module parsed and its imports resolved), `infer` (type
  inference, with the checker runs it makes), `check`, `analyses`, `lower` and `emit` (each
  module's files; with the number of modules and the slowest), `digests` (below), `program`
  (the whole program's part: main, the source map, the interface summaries), `write` (the
  generated files), `plan` (the keys: what is up to date, the jobs), `compile` (the jobs, in
  parallel: their count, their total and the longest), `link`, `record` (the inputs of the next
  build), `other` (the rest: the runtime found, the lock, the notices; the rows add up to the
  total), and the total from the build's start. stdout is unchanged (`--explain`'s lines, the
  executable).
- **In `<program>.timings.json`** beside the executable (`"version": 1`, written whole or not
  at all, and removed when a timed build begins, so a failed build leaves none): the
  `program`'s name, whether the build found it `unchanged`, the `total` seconds, the build's
  `context` (toolchain, compiler, profile, debug, lto, form: `modules` or `headers`), the same
  stages, the seconds of `lower` and `emit` per module, each compile job (its `--explain`
  line, `(object)` for clang's second step of a module interface, its start after the build's
  start, its seconds, its exit status), and **each function's digest**: per module, every
  namespace-scope and member function by its qualified C++ name with a digest of its C++ text,
  comment lines dropped (`Cppgen.Emit.function_digests`; the `// file.py:N` lines go, so
  re-wrapping a Python statement changes no digest of a function whose code holds no Python
  line, although it moves the lines of what follows; see the next point). Two builds' files
  say which functions an edit changed: the grain that a cache per function
  (B6, not built) would keep. `tests/cache_test.py` checks that a method's body edit changes that function's
  digest alone, and that a line moved above a module's functions changes no digest at all.
- **The digest is independent of where the function is (B6, part 1).** Lowering
  puts Python lines and columns into the generated code, not only into comments: every
  function's `fn_` (its def line) and each test's line since C1 part 4, closure and lambda
  structs (`lambda_closure_76_15`), comprehension temporaries (`snk_h_comp_72_13`), and the
  line constants the assert, enum lookup and overflow helpers take (`lexpr.ml`, `lctx.ml`).
  The digests now drop the positions:
  - a Python line the code carries only for an error is a `Cpp.Line` (or a test's line, or the
    `fn_`'s) and `Cppgen.Emit.src_lines` prints it as 0 for a digest;
  - a closure's struct is named by an ordinal within the module (`Cnames.closure_struct`,
    `lambda_closure_0`) instead of its line and column, so the generated C++ is stable too;
  - the locals the compiler makes (`snk_h_...`) are named by their first appearance in the
    function's code (`Cppgen.Emit.canonical_hidden`), not by their line;
  - a class template's member gets one key whether defined in the class (`Tagged::trace_fields`)
    or outside it (`Tagged<T>::init_`).

  Measured: one blank line above `tests/cases/closures.py` changed 16 functions' digests and
  renamed 30 closure entries (46 of its 50 entries) before; now 0. A copy of
  `tests/cache/digests` (a closure, a comprehension, a for/else and a generic class) also
  changes no digest when a line is added above it, and `cache_test` checks both.
- **The facts a lowering reads are recorded (B6, part 3).** Lowering is not a
  function of a module's own checked HIR: it also reads whole-program facts — whether a callee
  may raise and what, whether it counts its depth or its entry is a safe point, whether a loop
  polls, whether a class's fields may be read before they are set, whether a heap object's frame
  escapes — that live in other modules and in global tables. `Semantic.Facts` records, per
  function, method and class, each such fact its lowering read, with the fact's
  value. The record is the second half of a lower+emit cache's key (the first is the module's
  own digest).
  - **What is recorded:** `Effects`' `recursive`, `counts`, `polls-at-entry`, `polls`,
    `generated-recursive`, `raises`, `resumed-raises`, `fails`, `value-raises`, `steps`,
    `virtual-steps`, `allocates` and `may-stop`, the global raise tables it
    reads through a value's type (`fn-raises`, `generator-raises`, `job-raises`), `Unset`'s
    `init`, `class-attribute-only`, and `unset-` with `fields`, `complete`, `chain`,
    `order-root`, `order-cap`, `order-index`, `layout-index` and `above-root-order`,
    `Escape`'s `escape-frame`, `small`, the lowering's `relations` and `carries`, and of threads
    `publishes-nothing`, `own-variable` and `unshared-class`. The notes are calls inside
    those accessors, so a fact read by a path nobody
    enumerated is still recorded if it goes through one of them.
  - **The owners and ids are names, not positions.** A function's owner is its module and
    C++ name, a method's `meth_key`, a class's qualified name, a closure's ordinal within the
    module (part 1's `Cnames.closure_struct`); a fact's id is likewise stable, so moving a
    line changes no record. A fact's value is the lowering's own rendering, with exception
    lists sorted, so two records compare as text.
  - **Observable with `--timings`:** the JSON's `facts` holds, per module and owner, the size of
    the record and a digest of it (sorted, so independent of read order). Recording is off in
    an ordinary build (a flag test per accessor); a `--timings` build pays for the notes and the
    digest. `tests/cache_test.py` checks that a line added above `tests/cache/farm`'s functions
    changes no record, and that an edit making `util.scale` raise changes `util.scale`'s record
    and its caller `farm.main`'s, and no unrelated method's.
- **What B6 has still to build.** The disk cache itself — rechecking only the modules an edit
  concerns, and skipping a module's lowering and emission when its HIR and the facts its
  lowering read are unchanged — is not built, and a lowering cache is not enabled on the record
  above. Three things remain, and the first two are the design to settle:
  1. **A resolver.** The cache entry stores the record; on the next build each recorded value
     must be re-derived from the freshly checked program *without lowering* (find the entity by
     its stable id and call the same accessor; recompute the global-table digests). Every
     recorded kind needs such a lookup; `value-raises` is the exception (it is implied by
     `fn-raises`, recorded beside it, since a type is not reconstructible from its name).
  2. **Coverage.** Some facts lowering reads are not yet recorded: `Cpp_shape`'s
     `is_rebound`/`stable` (a module variable another body rebinds), constants'
     values, `Effects.runtime_text`, and reflection's type facts. They must be recorded (or
     proved irrelevant) before any key is trusted.
  3. **The format and relinking.** OCaml's `Marshal` of each module's emitted files and record
     under `<build dir>/<toolchain>-<profile>/front/`, keyed by the executable's digest, the
     module's source digest, the generation options and the record; a file that does not read
     back is a miss; an import cycle's modules and the root (whose lowering makes `main`) are
     not cached. The conservative fallback is to lower whenever anything is in doubt.
- A build that finds nothing changed reports `inputs`, `other` and the total, and overwrites
  the JSON with empty `functions` (compare files from two builds that did generate).
- Off, a stage is a call of its function. On, the functions' digests emit each function a
  second time (the `digests` row shows the cost). Measured on buildbench's 400-module programs
  (WSL2, clang 21, dev, 2 jobs, 8 alternating runs each): `digests` is 0.02 to 0.04 s, and the
  median build with `--timings` was within the run-to-run noise of the median without it
  (-0.6 to -7.6 %, both edits, wide and chain).

## The register VM's options

The register VM (docs/design/microcontroller.md) is built with options that choose between RAM
and speed; they change no answer of a program. runtime/vm/profiles.py defines them for both of
its builds: `runtime/vm/build.py` (shvm, on this machine) and `runtime/mcu/build.py --vm` (a
board's firmware; the Pico's CMake takes `-DSNAKEHEAD_VM_PROFILE` and `-DSNAKEHEAD_VM_OPTIONS`).

| option | values | what it does |
|---|---|---|
| `--profile` | `desktop`, `mcu`, `mcu-fast` | the defaults of the options below |
| `--image` | `ram`, `flash` | the image copied into RAM when it is loaded, or read where it is (in flash, on a board) |
| `--quicken` | `on`, `off` | a dynamic instruction that reads a name rewritten in place, at its first run, into one with a slot of its own (needs `--image ram`) |
| `--caches` | `on`, `off` | tables of what such instructions learnt, by instruction and class (10 KiB on the RP2040) |
| `--hot-sram` | `on`, `off` | the dispatch loop and its helpers in SRAM (a board's build only) |
| `--dispatch` | `goto`, `switch` | computed goto, or a `switch` (a compiler without labels as values) |
| `--gc` | `mini`, `incremental` | the collector (runtime/vm/build.py alone; the default is `DEFAULT_GC` in profiles.py): [memory.md](memory.md), "The two collectors" |
| `--narrow-lists` | `on`, `off` | a list of a fixed-width type at its width (a `list[u8]` one byte an element), or as a list of ints or floats: 45 KB less code on the Cortex-M3 |

| profile | image | quicken | caches | hot-sram | narrow-lists |
|---|---|---|---|---|---|
| `desktop` (runtime/vm/build.py's default) | `ram` | `on` | `on` | `off` | `on` |
| `mcu` (runtime/mcu/build.py's default) | `flash` | `off` | `off` | `on` | `on` |
| `mcu-fast` | `ram` | `on` | `off` | `on` | `on` |

An option given overrides its profile's:

```bash
python runtime/vm/build.py --profile mcu --caches on
```

```bash
python runtime/mcu/build.py --vm prog.py --board qemu-mps2 --profile mcu-fast --run
```

On x86-64 Linux `runtime/vm/build.py` builds a JIT into shvm, whose code a clang compiles; without one shvm
only interprets, and the build says so once. `--no-jit` leaves it out, `SNAKEHEAD_VM_JIT=off` turns it off in a
run: [design/jit.md](design/jit.md), section 1.

With a PROGRAM, `runtime/mcu/build.py --vm` links the program's image into the firmware as a
constant (in flash), and the VM runs it: in place with `--image flash`, from a copy in RAM with
`--image ram`. The firmware has only the instructions and natives that image uses, as
`snakehead vm --uses HEADER` lists them; `--whole-vm` keeps them all.

In a project file, `build(vm_profile="mcu", vm_options=["caches=on"])` chooses them for
`snakehead vm --run` and `snakehead repl` (each option NAME=VALUE: `image`, `quicken`, `caches`,
`hot_sram`, `dispatch`, `gc`); shvm is then built into `build/vm-PROFILE-...`. The figures of each
profile are in docs/design/microcontroller.md, section 9.8.

