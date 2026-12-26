# Building and running

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## Building and running

Needs OCaml 5.1 or later, dune and yojson (opam), and clang++, MSVC, Emscripten or (Linux,
the header form) g++ 13 or later for `build`.

```
dune build                                          # _build/default/compiler/ocaml/src/cli/main.exe is `snakehead`
snakehead check app.py                        # parse, check (every restriction; no lowering), compare the tree with CPython's ast
snakehead cpp app.py -o out                   # app.hpp, app.cpp, app_main.cpp, app.snkmap
snakehead cpp app.py -o out --modules         # the module form: app.cppm, app.impl.cpp, ...
snakehead hir app.py -o app.hir.json          # the checked program as JSON, for other tools (docs/design/hir-json.md)
snakehead cpp --from-hir app.hir.json -o out  # the C++ from that JSON
snakehead build app.py --cc msvc              # build/msvc-dev/app.exe (clang++ by default)
snakehead build app.py --kind=native,bytecode  # and build/bytecode/app.shbc, for the register VM (below)
snakehead build app.py --release              # build/clang-18-linux-release/app.exe (Windows: clang-18-release): optimised (below)
snakehead stubgen tests/hosts/reentry/host.snkstub         # host.pyi from host.cppm
snakehead build tests/hosts/reentry/reentry.py              # as tests/hosts/reentry/snakehead.build says
snakehead stubgen --check --project tests/hosts/counter/snakehead.build
snakehead run tests/corpus/paths.py --cc wasm                 # Emscripten (after emsdk_env.sh), run by node
node build/wasm-dev/paths.js 2>&1 | snakehead symbolize build/wasm-dev/paths.js   # the same report, run elsewhere
snakehead run tests/modules/zoo/zoo.py                  # a program of several modules: a .hpp and a .cpp each
snakehead run tests/modules/zoo/zoo.py --modules        # ... or a .cppm and a .impl.cpp each
snakehead run tests/modules/arcade/arcade               # a whole package, as `python -m arcade` runs it
snakehead run tests/modules/zoo/zoo.py --no-modules     # the header form explicitly (the default; below)
snakehead run app.py --cc gcc                 # g++ on PATH (Linux): always the header form
snakehead run app.py --int 64                 # int as 64 bits that wrap: no big integers (below); 32, native
snakehead run app.py --dynamic                # every module of the program as dynamic code (below)
snakehead run app.py --assert-ranges          # check every proven int range where it runs (a test mode)
snakehead run app.py --no-eager-free          # leave every big int to the collector (none given back at once)
snakehead run app.py --no-opt                 # without the rewrites of the checked program (below)
snakehead check --pedantic app.py             # code that is likely broken is an error (differences.md, "Warnings")
snakehead check --opts app.py                 # what they rewrite, and what they leave and why
snakehead check --values app.py               # the ordinary classes held by value, and why the others are not
```

Before it writes C++ or bytecode, the compiler rewrites the checked program where that is cheaper and
does the same ([design/hir-opt.md](design/hir-opt.md)), in every profile: `sum([x * x for x in xs])`
builds no list, a branch no constant condition reaches is dropped. `--no-opt` turns the rewrites off,
`--no-opt=NAME,...` the named ones (`simplify`, `fuse`, `concat`, `probe`); `SNAKEHEAD_NO_OPT=1` (or `=NAME,...`) does the
same in the environment, and `build(opt=False)`, or `build(opt=["simplify"])` for some alone, in
`snakehead.build`. The command line is over the environment, which is over the project file.
Neither the output of a program nor whether it is accepted (`@noalloc` and `@noraise` judge it as
written) depends on them. `snakehead check` reports each with `--opts`; its other reports are of the program
as written. The tethered REPL rewrites nothing.

`--int 64` or `--int 32` (`build(int=64)` in `snakehead.build`) builds the whole program, its
modules and the runtime, with `int` as an integer of that many bits that wraps
(`SNAKEHEAD_INT_BITS`): no tag test, no promotion and no allocation, so `@noalloc` accepts
int arithmetic it would otherwise reject; results past that size are not CPython's (SPEC.md 3.3,
8.1 item 20). `--int native` is the target's: 32 where pointers have 32 bits, 64 elsewhere and on
WebAssembly; `--no-bigint` and `build(bigint=False)` say the same. With 32, a literal past
2**31 - 1 is a compile-time error (`u32(...)` and `i64(...)` hold it), as are `time.time_ns()` and
the other clocks in nanoseconds, and the modules `datetime`, `base64` and `binascii`; `statistics` and
`ipaddress` are with 64 too. The register
VM has `big` only, the default (docs/design/integers.md, docs/design/int-size.md).

A file can carry its options itself, in a comment among its first ten lines and before its first statement
([design/source-options.md](design/source-options.md)):

```python
# snakehead: dynamic, pedantic
# snakehead: no-bigint, gc=mini
```

The words are the command line's options without the dashes. `dynamic`, `pedantic` and the warnings' levels are of the module that
has them. `int=`, `no-bigint` and `threads=racy` are of the program: the main file says them, and an imported module that has one
is an error in a program compiled otherwise. How the program is built (`gc=`, `kind=`, `libs=`, `static-cxx`, `modules`...) counts in the main
file alone. The profile (`release`), paths and tools are given on the command line or in the project file. The command line wins
over the comment, and the comment over `snakehead.build`; `check --show-options` prints what holds and where it is from.

`--dynamic` (`check`, `build`, `run`, `vm`, `cpp`, `hir`, `annotate`; or `build(dynamic=True)` in
`snakehead.build`) takes every module of the program as dynamic code (SPEC.md 3.2), as if each had the
line `# snakehead: dynamic`, so that a program written for CPython need not be changed. A module that would
compile without the option is the same program with it, its types inferred. One that would be refused keeps the types
of what does have one, and the names that do not (a variable that holds an int here and a str there, and what is
computed from it) are `Any`s, which hold any value and are looked at when the program runs. The standard
library's modules and those of installed packages (in a `site-packages` or `dist-packages` directory) are
left as they are. `--dynamic=NAME[,NAME]` (`build(dynamic=["NAME", ...])`) takes those modules alone, named as
Python imports them; the option replaces the project file's.

`check --show-inferred` prints the types found, and for each module how many of its names without hints are `Any`s;
`SNAKEHEAD_DYNAMIC_WHY=1` prints each error that made names `Any`s, and which. A hint on such a name, a parameter above all,
often gives the code after it its types back. `check --untyped-warnings=warn` names them, one for each cause, with the
hint to write (differences.md, "Warnings"); `--pedantic` makes them errors. Five small programs without hints (`bench/dynamic`), in seconds; every
name of them has a type:

| | fib | loop | lists | floats | attrs |
|---|---:|---:|---:|---:|---:|
| CPython 3.14 | 0.0132 | 0.0618 | 0.0173 | 0.0710 | 0.0526 |
| `snakehead vm --run` | 0.0099 | 0.0193 | 0.0075 | 0.0298 | 0.0228 |
| `snakehead build --release --no-debug` | 0.0020 | 0.0095 | 0.0011 | 0.0033 | 0.0014 |
| the same with every name an `Any` | 0.0031 | 0.0087 | 0.0085 | 0.0100 | 0.0186 |

Where the range rules prove an `int` fits 64 bits, the compiler computes it as a machine integer
(docs/design/integers.md, C9b); `--assert-ranges` instead computes each such value as an int of
any size and checks it against the proven range when the program runs, a fatal error naming the
line where a proof is wrong. A big integer the compiler shows nothing holds any more (the
result of an int operation used as an operand of `+ - * & | ^ // %`, the old value of a local
only int operations and comparisons read or that `v = w` moves on) is given back to the
collector at once (docs/design/integers.md
section 7); `--no-eager-free` turns that off. gdb, lldb and Visual Studio show an `int`'s value with the views in
`runtime/debug/` (`source runtime/debug/snakehead_gdb.py`, `command script import
runtime/debug/snakehead_lldb.py`, `snakehead.natvis`).

`--cc gcc` builds with g++ on PATH (`--cc gcc=PATH` another, such as a GCC 14
beside the system's) into `build/gcc-<major>-linux-dev/`. GCC builds only the header form:
`--cc gcc` chooses it (Snakehead's module build passes Clang's and MSVC's
module flags, and GCC 13 crashed on the runtime module). Its flags are clang's (`-std=c++20
-ffp-contract=off -fno-exceptions -fno-rtti` and the profile's `-O0` or `-O3`, without
link-time optimisation); with debug information it adds
`-fno-tree-tail-merge -fno-crossjumping`, GCC's tail merging, which as clang's would merge the
fault calls of several lines into one call and report them all at one line (clang's
`-mllvm -enable-tail-merge=false`). The runtime checks that a fault is located by are
`SNAKEHEAD_INLINE` (always inline): GCC inlines less than clang on its own, and a check left out of
line has only the runtime's own lines (`list.pop()` was one). Faults are reported through
llvm-symbolizer, or addr2line, as with clang on Linux. `snakehead stubgen` still needs clang.
MinGW-w64 GCC on Windows builds too (the fault report's inline-frame walk is MSVC's DbgHelp
API; GCC links dbghelp and uses `SymGetLineFromAddr64`). Its fault reports have no C++ line,
though: DbgHelp reads PDB, not GCC's DWARF, so the Python frames are missing, and some libm
results differ from CPython's (`std_math`). The supported GCC target is Linux (the CI job).

`--cc wasm` builds with em++ (WebAssembly's own setjmp/longjmp) into
`build/wasm-<profile>/<program>.js` and `.wasm`, which node runs (`-O0` or `-O2`, without
link-time optimisation). A traceback's lines are constants the compiler wrote, as on the native
toolchains, with their source text from the `.snkmap` beside the `.js`. A fatal error's report, which
names the frames of the stack, takes them from V8's JavaScript stack under node (their wasm offsets)
and turns them into lines with `llvm-symbolizer` (emsdk's, under `EMSDK`, else the first on the PATH;
what an address counts from differs between its versions, so the runtime checks it with a line of its
own); where that cannot run (a browser, no symboliser) it names none. Under
node the runtime writes its output with `fs.writeSync`: Emscripten's own stdout would end a
line at a NUL byte.

### Kinds of build

`snakehead build --kind=KIND` (and `run`), or `build(kind="KIND")` in `snakehead.build`, says what the program is
built into; the command line replaces the project's. Why, and what is planned, is in
[design/build-kinds.md](design/build-kinds.md).

| kind | what it is | where |
|---|---|---|
| `native` (the default) | an executable compiled from the C++ | `build/<toolchain>-<profile>/` |
| `bytecode` | an image for the register VM, run by `shvm app.shbc` of the same image version | `build/bytecode/app.shbc` |
| `bundle` | one executable file: the register VM, `shvm`, with the image attached | `build/bundle-<system>/app` (`.exe` for Windows) |
| `wasm` | WebAssembly compiled from the C++; the same as `--cc wasm` | `build/wasm-<profile>/` |

`build` takes several at once, and prints a path for each: `--kind=native,bytecode`, or `kind=["native", "bytecode"]`.

- **What the register VM does not have** (`threading`, `snakehead.ffi`, a host, a construct it does not support yet)
  is an error of the build with `bytecode` or `bundle`, before any kind of the list writes a file:
  `app.py:1:1: error: import of threading: bytecode runs on the register VM, which has one thread, build it with --kind=native`.
- **`--cc`** names `native`'s compiler. It is an error where no `native` is built, and so are the options of compiled C++
  (`--release`, `--gc`, `--threads=racy`...) where no kind compiles any; in the project file they are for the kinds they concern.
- **A bundle needs no C++ compiler where there is a shvm**, and it is for the system its shvm is for:
  `snakehead build app.py --kind=bundle --shvm shvm.exe` on Linux makes `build/bundle-windows-x86_64/app.exe`. Without `--shvm`
  (or `SNAKEHEAD_SHVM`) the build makes one for this system, once, and keeps it in the cache; `python runtime/vm/build.py --ship -o DIR`
  makes one to give to `--shvm` (for Windows, there and with MSVC's libraries: MinGW is not supported for a program to distribute). It must run the images of this Snakehead (`shvm --version` names their version).
- **Standard modules over a C library** (`zlib`, `sqlite3`, `hashlib`...): the build makes a shvm that has them, with the library linked in,
  as in what `--pack` packs (`--libs=` says otherwise), and its licence in the notices. A shvm given with `--shvm` must have them
  (`runtime/vm/build.py --ship --native zlib`), or the build refuses it. So must the shvm that runs a `.shbc`.
- A bundle takes every argument as the program's, and checks its image at each start: a file that was cut, stripped (`strip`
  drops the image) or changed says that it is damaged and ends with status 2.
- **A bundle for macOS has not been run on a Mac**, nor has shvm been built there. The build signs it ad hoc with `codesign`;
  made on another system it is not signed, and the build says the command to run on a Mac.
- Every kind has `THIRD-PARTY-NOTICES.txt` beside it ([stdlib.md](stdlib.md)): keep it with the program.

### Packing a program

`snakehead build --pack=PACK`, or `build(pack="PACK")`, packs the executable of `native` or `bundle`: `file` (the default) is
the executable as it is, `appimage` an `.AppImage` for Linux, `app` an `.app` for macOS, both in `build/pack/<kind>/`. Several with commas or in a list, as with `--kind`.
What a program says of itself is in the project file (all of it optional for `appimage`):

```python
application(name="Star Chart", identifier="org.example.starchart", version="1.2.0",
            icon="icon.png",       # a PNG of 512 x 512 or 1024 x 1024 pixels
            terminal=False)        # True: a desktop starts it in a terminal
```

**`.AppImage`** (Linux, x86-64 and AArch64): one file that runs where it is put, `Star_Chart-1.2.0-x86_64.AppImage`.

- **To make one**: `mksquashfs` (the package `squashfs-tools`), and once the network: the build fetches AppImage's runtime
  (type2-runtime, release 20251108), checks its SHA-256 and keeps it in the cache. `SNAKEHEAD_APPIMAGE_RUNTIME=FILE` names that file on
  a machine without a network.
- **To run one**: nothing but FUSE; without it (in a container) `app.AppImage --appimage-extract-and-run`, or
  `APPIMAGE_EXTRACT_AND_RUN=1`. Arguments that begin with `--appimage-` are the runtime's.
- **glibc**: an AppImage does not carry it. The program needs that of the machine it, or its shvm, was built on, or a later one; the build
  prints which. To serve older systems, build on the oldest of them, in a container say.
- **The C++ library** is linked in, in a `native` program as with `--static-cxx`; a `bundle` always has it.
- **Libraries of `snakehead.ffi`** that are files are in it. Another library that one of them needs is not found there.
  A shared library file of `build(libraries=...)` is an error, in an `.app` too: link the static one. One that the linker found by
  its name must be where the program runs, and the build names it.
- **Licences: whoever distributes the AppImage passes on `THIRD-PARTY-NOTICES.txt`**, which is beside it and inside it
  (`usr/share/doc/`). AppImage's runtime is a program of its own at the front of the file, and has libfuse linked in, under the
  LGPL 2.1: the notices have that licence's text and say where the sources of the runtime and of libfuse are.

**`.app`** (macOS): the directory `Star Chart.app`. **No Mac has run one**: there is none where Snakehead is developed or in its CI, and
the tests check only its files and its `Info.plist`. A native build on macOS is as untested.

- It needs `name`, `identifier` and `version` (one to three numbers with dots) of `application(...)`; the icon becomes an `.icns` file.
- `terminal=True` is an error: a program that the Finder starts has no terminal. Ship the executable itself.
- The libraries of `snakehead.ffi` that are files are beside the executable, in `Contents/MacOS`. A `native` program's reports have no Python lines.
- **Signing.** On a Mac the build signs it ad hoc, without a certificate, which an arm64 Mac needs to start it at all; another
  Mac still warns of an unknown developer. On another system (a `bundle` with a macOS `shvm`) it is left unsigned, and the build prints
  the command to run on a Mac. The build never asks for a certificate or a password. With a Developer ID of your own, sign the
  libraries first in the same way, then:

```bash
codesign --force --options runtime --timestamp --sign "Developer ID Application: NAME (TEAM)" "Star Chart.app"
ditto -c -k --keepParent "Star Chart.app" chart.zip
xcrun notarytool submit chart.zip --keychain-profile PROFILE --wait
xcrun stapler staple "Star Chart.app"
```

**Data files.** `application(data=["images", "levels/first.txt"])` names files and directories, from the project file's
directory. The program finds them as under CPython, `Path(__file__).parent / "images"`, by what `__file__` is:

- `snakehead run` and a dev build of `native` or `wasm`: the source's own path, absolute, as CPython gives it. Nothing is
  copied, and such a build is not one to move.
- A build to be moved (`--release`, `bytecode`, `bundle`, and what is packed): the place where the source would be beside the data,
  which the build lays beside the executable (or the `.shbc`, or the `.js`), in an `.AppImage`'s `usr/share/<program>` or in an `.app`'s
  `Contents/Resources`. The program finds it from its own file, wherever that was moved. Ship the data with it: without
  it, opening a file is a FileNotFoundError that names the place. An executable in a `bin/` looks in `../share/<program>` first, where
  there is one, as an installed program does.
- The path on the build machine is not in what is built to be moved, but for a `native` build's debug information: `--no-debug` leaves
  that out.
- `wasm` in a browser: `__file__` is in the root of Emscripten's own file system, and the build puts no data there.

### Build profiles

`snakehead build` and `snakehead run` build one of two profiles. **`dev`**, the default, is the build to edit and test with;
**`release`** (`--release`, or `build(release=True)` in snakehead.build, which `--dev` overrides) is
the optimised build, the one to ship and to time:

| toolchain | dev | release |
|---|---|---|
| clang (Linux) | `-O0` (a standard module that is an engine `-O1`: stdlib.md); linked by ld.lld (`-fuse-ld=lld`) when found | `-O3 -flto=thin`, linked by lld with ThinLTO (`-O3`, a ThinLTO cache in the shared cache) |
| clang (Windows) | `-O0`; linked by link.exe, incremental (`-Wl,/INCREMENTAL`) | as on Linux, with lld-link |
| clang, no lld | `-O0`; the platform's linker, with a note (not on Windows, where dev does not use lld) | `-O3` without link-time optimisation, with a note |
| MSVC | `/Od /Ob1`; `link.exe /INCREMENTAL` | `/O2 /GL`; `link.exe /LTCG` |
| GCC | `-O0`; lld when found | `-O3`; lld when found (no link-time optimisation) |
| Emscripten | `-O0` | `-O2`, and `-O1` in the link (no link-time optimisation); with `--no-debug` `-O2` in the link (wasm-opt, which would lose the debug information's inlined functions) |

MSVC compiles generated C++ with its standard preprocessor, `/Zc:preprocessor` (`snakehead/roots.hpp` stops with an error without it):
a host with a build of its own that includes a generated header needs the option too.

- **`--size=small`** (or `build(size="small")` in snakehead.build, which `--size=normal` overrides) is a
  release build for size before speed: `-Oz` with clang and Emscripten, `-Os` with GCC, `/O1` with
  MSVC, in a directory of its own (`<toolchain>-release-small`). The program does the same, its error
  texts and tracebacks included. On x86-64 Linux `print("hi")`, stripped, is 228 KB instead of 279; aobench
  takes 24% longer, and `str()` of an int nearly twice as long. The dev profile stays as it is. For
  the microcontroller boards see [design/consoles.md](design/consoles.md), section 4. What is smaller still changes results,
  so it is asked for by itself: `--int 64` or `32` (SPEC.md 3.3).
- **`--cpu NAME`** (or `build(cpu="NAME")` in snakehead.build, which `--cpu baseline` overrides) is a release
  build that may use every instruction of the processor NAME, in a directory of its own
  (`<toolchain>-release-<NAME>`), the runtime too. NAME is the C++ compiler's (`-march`): `x86-64-v3` has AVX2,
  `x86-64-v4` AVX-512, `native` is the machine that builds; MSVC takes the three levels `x86-64-v2` to
  `-v4`. Without it a build runs on every machine of its target, and loops are vectorised for that
  one's instructions (SSE2 on x86-64). The results are the same, floats included (no `a * b + c` becomes one operation).
  On a processor without those instructions the program is stopped by the system: `--cpu native` is for a
  program that stays where it was built. The dev profile does not change.
- **A Windows executable reserves 8 MiB of stack** in both profiles and with every toolchain
  (`/STACK:8388608`; `-Wl,/STACK:8388608` with clang; `-Wl,--stack,8388608` with MinGW's GCC),
  Linux's default, instead of the linkers' 1 MiB: 4.3's depth limit of 1000 activations
  needs more than 1 KiB each in an MSVC dev build through a runtime call such as
  `sorted(key=f)`. The reserve is address space; pages are committed as the stack grows. A thread
  created with a stack size of 0 (`std::thread`, `CreateThread(..., 0, ...)`) takes the same
  8 MiB reserve, from the executable's header. The link options are part of the executable's cache key, so one
  linked without them is linked again.
- `--static-cxx` (or `build(static_cxx=True)` in snakehead.build) links the C++ standard library
  into the program, in both profiles: "A program without libstdc++.so" in [build.md](build.md).
- **`-O3` and not `-O2`** with clang and GCC, for what it inlines: a function called in one or two places goes into
  the loop that calls it. It takes 10% of the instructions of `tests/corpus/aobench.py` and 15% of the load churn of
  `bench/host_frames` away, nothing of most programs', for 7 to 10% more code (GCC: 12%) and a build that takes as long
  for a small program and a quarter longer for one of 7,000 lines. Emscripten keeps `-O2`, as its code is downloaded.
- **Debug information is a separate choice**, `--no-debug`, in both profiles: `-g` (and on Windows
  `-gcodeview`; `/Zi` with MSVC) by default. It is what gives a fatal error's report its line
  numbers, in the release profile as in dev (a traceback has its own without it); it costs no instruction a program runs, but the size of the executable.
  A release build without it is linked for size too on Linux: the symbol table is left out, and with
  lld what nothing refers to: `print("hello")` is 306 KB instead of 438, `tests/corpus/aobench.py` 434
  instead of 546, at the same speed. A profiler or a debugger then has no names: profile a build with
  debug information, whose code is the same but for tail merging.
- **The runtime's debug checks** (`SNAKEHEAD_DEBUG`) are the dev profile's. `--release` leaves them
  out; **`--release --debug-checks`** has the optimiser and the checks together, for a host's own
  tests of an optimised build. (`--no-debug` leaves them out of a dev build too, unless
  `--debug-checks` is given.) They look for mistakes of a host, of the runtime and of the compiler,
  never of a script, and stop the program with the fatal error "a host broke its contract" or the
  like:

  | only with the debug checks | in every build |
  |---|---|
  | an exception still pending at a function's entry, before an operation that can raise, or where a host function raises (its caller did not test for it) | what CPython raises: an index past the end, a missing key, a division by zero, an attribute not set, recursion too deep, ... |
  | a host function that raises twice before it returns | a `@noraise` host function that raises |
  | a finalizer that allocates, raises, makes a handle or runs script code | a host function that allocates although its stub does not say so (`allocates=True`) |
  | an object whose type the runtime was not told of, a descriptor without its base classes | |
  | a heap destroyed while it is the current one | |
  | freed objects filled with 0xdb, so that a pointer kept with no root reads the pattern | |

  A release build that breaks one of the left column goes on, and what it does then is undefined.
  So test a host in the dev profile, or with `--debug-checks`, before it is shipped.
- `SNAKEHEAD_GC_PACE=1` in a built program's environment: the collector works more often, for less memory (up to a third less
  where much is kept, and up to a quarter more time; docs/memory.md, "When a mark starts").
- `--gc mini` builds with the mini collector, the microcontroller's, instead of the incremental one, which is the
  default (`-DSNAKEHEAD_GC_MINI`; `--gc incremental` or `--gc default` goes back). It is for testing that collector
  on a desktop: see [design/microcontroller.md](design/microcontroller.md). With `--kind=bytecode` (in `run`) and `--kind=bundle` it is
  the VM's collector: "The register VM and the REPL", below.
- `--libs=auto|system|static|source` (or `build(libs="source")` in snakehead.build) says where the C
  library of a standard module comes from, in a program that imports one (`zlib`, `sqlite3`, `bz2`, `lzma`, `compression.zstd`): `auto`, the
  default, takes the system's (Debian and Ubuntu: `zlib1g-dev`, `libsqlite3-dev`, `libbz2-dev`, `liblzma-dev`, `libzstd-dev`) where a small test program links with it, else
  sources of a pinned version, which it fetches (with one line that says so), checks by their SHA-256,
  compiles and keeps in the cache; `system` takes only the system's; `static` the system's static one,
  else the sources; `source` always the sources. `SNAKEHEAD_NATIVE_SOURCES=DIR` names a directory that
  has the archives: nothing is fetched then. With `--cc wasm` zlib is Emscripten's port, SQLite the pinned sources. `snakehead vm --run` takes
  the option too. [design/native-libs.md](design/native-libs.md).
- `--threads=racy` builds a program that imports `threading` without the lock and the atomic
  reads of its shared objects (SPEC.md 5.3 T2): for a program that synchronises its shared use
  itself. A data race in it may corrupt memory. The collector's stops are as short as the default's. `--threads=atomic` is the default (T7). Other
  programs are the same in both.
- **The runtime's fault checks stay inlined at `-O0`**: they are `SNAKEHEAD_INLINE`, which clang
  honours without optimisation; MSVC's `/Od` alone ignores `__forceinline`, so dev adds `/Ob1`
  (without it every fault was reported at a line of `list.hpp`, not the program's).
- **A traceback's lines are constants the compiler wrote**, in every profile. Only a fatal error's report
  starts from return addresses, so only its lines depend on what the C++ compiler inlined.
- **MSVC's dev build must not inline generated code**. `/Od` writes no inline-frame
  records (`/Zo` does not change it), so a fatal error's report would give code that `/Ob1` inlined the line of
  its call. Tracebacks were once read so too: until B4 a generator's methods were defined in its class, so implicitly
  inline, and `/Ob1` inlined `finally_1` into `next()`: `tests/cases/generator_close_raises.py`'s
  `raise Oops()` in the generator's `finally` (line 21) was reported at its `try:` (line 16),
  in both forms. A dev build now defines member functions outside their classes in both forms
  (B4, B4b: `split_members`), and `/Ob1` inlines none of them. A generic class's stayed inside
  it at first, and so did a generic generator's `finally_1`, reported at its `try:` the same
  way; they are now defined after the class, beside it (`template <class T> R C<T>::f(...)`, in
  the header or the interface, which an importer instantiates), wherever a class that is not a
  template is split. The MSVC corpus checks both lines (`generator_close_raises.py`,
  `generator_generic_close_raises.py`). Putting generated bodies back in their classes in
  MSVC's dev profile would bring the difference back in a fatal error's report; inline and constexpr functions, and
  member templates (a generic method), still stay in their classes.
- **Windows clang's dev link is link.exe** (after B1's measurement): lld-link
  writing a PDB took 0.57 s for a program's five objects, link.exe 0.23 s and 0.12 s incremental,
  so lld-link made a dev edit slower than before. lld-link links Windows release builds, for
  ThinLTO.
- **lld is found** as the compiler driver finds it for `-fuse-ld=lld`: beside the compiler (an
  LLVM install has its own; beside its real path too, as `/usr/bin/clang++` is a link into
  `/usr/lib/llvm-N/bin`), then on PATH; `ld.lld` on Linux, `lld-link` with clang on Windows.
  Without it the build links with the platform's linker (GNU ld, or `link.exe` through clang on
  Windows) and prints one line, `note: ld.lld not found: linking with the platform's linker`
  (in release with clang: `, without link-time optimisation`, as those linkers do not read LLVM
  bitcode). The note is printed at each link, not when nothing is linked.
- **ThinLTO generates the code in the link**, so the options that keep a fault's line apart from
  another's go to lld as well: with debug information, `-enable-tail-merge=false`
  (`-Wl,-mllvm,...`, or `/mllvm:` for lld-link; clang's driver does not pass `-mllvm` on to
  lld-link). `tests/corpus_test.py --release` checks the lines of every program's traceback in the
  release profile, as the plain run checks them in dev. The ThinLTO cache (in the shared cache,
  [build.md](build.md)) keeps a link from generating again the code of what did not change, the runtime's most of all.
- **Each profile builds in its own directory**, `<toolchain>-dev` or `<toolchain>-release` under
  `-o` (`build/clang-18-linux-dev`, `build/msvc-release`), with its own runtime objects and cache, so
  switching profiles throws neither cache away. The profile, its optimisation flags, whether the
  build uses link-time optimisation and the lld found are also among the options every object's key and
  `<program>.inputs` hold ("The build cache"). The runtime's objects are keyed by the same
  flags (`<object>.key` beside each, with the runtime's newest file): a runtime built as LLVM
  bitcode is not linked by GNU ld once lld is gone, nor one built without the debug checks with a
  program built with them. `--explain` prints their compiles as `compile (runtime) NAME`.
- Run times are measured on `release`: the build commands of `tools/bench_drafts` pass `--release`
  (with `--no-debug`).

Only what is reachable from the roots (`main`, or for a module a host drives its public names)
is checked and compiled. `tests/hosts/reentry` is a script against a
host module (a script class deriving from `host::Node`, a host call that re-enters script code,
a hand-written driver as `main`); `tests/hosts/counter` is a program against a host header.

## The register VM and the REPL

A prototype, for microcontrollers first: [design/microcontroller.md](design/microcontroller.md).

- `snakehead vm FILE` compiles FILE to an image for the register VM (FILE.shbc, or `-o PATH`).
  With `--run` it also runs it with `shvm`, the VM on this machine. The VM covers a subset;
  anything else is an error saying "not supported by the VM yet".
- The VM on this machine has the collector of programs compiled to C++, which works in small steps beside the program. `--gc mini` gives it
  the boards' instead, which stops the program for each collection, to try what a board will do:
  `snakehead vm FILE --run --gc mini`, `snakehead repl --gc mini`, `snakehead run --kind=bytecode --gc mini FILE`,
  `snakehead build --kind=bundle --gc mini FILE`, or `build(vm_options=["gc=mini"])` in the project file (`--gc default` goes back to the
  other). [memory.md](memory.md), "The two collectors", compares them. It is another `shvm`, built when it is first asked for (about 45 seconds on four
  cores) and kept beside the first. A board has the mini collector alone, so
  `--gc incremental` is an error with `--device` and with a board's `vm_profile`; so is `--gc` where the VM is given (`SNAKEHEAD_SHVM`, `--shvm`).
- `snakehead vm --module FILE.py` (or a package's directory) compiles a module alone, for a program to load while it
  runs: "Modules loaded while a program runs", below.
- `snakehead repl` is the REPL. Each chunk you type is compiled on the host, with what is defined so
  far as context, and runs on the device, which keeps the definitions and the globals. A chunk is a
  line, more of them while a bracket or a triple-quoted string is open or the line ends with a
  backslash, or a compound statement, ended by an empty line. The device is `shvm --repl` by
  default. `--device CMD` names another: any command that speaks the protocol on its stdin and
  stdout, such as a board's serial line. A name typed again (`def f` a second time) means the new
  definition in the functions typed before too, as in CPython; what differs from CPython's prompt is
  in [differences.md](differences.md), "The REPL". `_` is the last value shown; Ctrl-C stops what
  runs; `exit()`, `quit()` and Ctrl-D leave, `sys.exit(n)` with the status n. An `import` finds the
  modules of the current directory; `%reload mod` loads one again after its file changed.
- `snakehead repl FILE ARGS` runs the program and then prompts, with its names, as `python -i` does.
- In a terminal the REPL's prompt is an editor with the keys of CPython's (Emacs's): a block is edited
  as a whole, Up and Down go through its lines and then through the history, Ctrl-R searches it, a
  pasted block stays as it is, empty lines too, and shows its last statement's value. Tab completes
  names, a value's attributes, modules after `import`; a second Tab lists the choices. The history is
  in `$XDG_STATE_HOME/snakehead/repl_history` (`~/.local/state/...` without it, `%LOCALAPPDATA%` on
  Windows); `SNAKEHEAD_HISTORY` names another file, or none when it is empty. `TERM=dumb` turns the
  editor off.
- `shvm` is found through `SNAKEHEAD_SHVM`; otherwise `runtime/vm/build.py` builds it into
  `build/vm/shvm` (`shvm.exe` on Windows, with clang++; for a program that imports `zlib` or `sqlite3` with the C library, into
  `build/vm-native-zlib`; a shvm without it refuses such an image). The VM's options (where the image lives, quickening, caches) have profiles
  for a desktop and for a microcontroller: `build(vm_profile="mcu")` in `snakehead.build`, and
  [build.md](build.md), "The register VM's options". On x86-64 Linux shvm compiles hot functions to machine
  code as it runs (`SNAKEHEAD_VM_JIT=off`: it interprets); that needs a clang when shvm is built.
- On QEMU's Cortex-M3 under FreeRTOS:

  ```bash
  python runtime/mcu/build.py --vm --board qemu-mps2 -o build/mcu-vm-qemu
  ```

  ```bash
  snakehead repl --device "qemu-system-arm -M mps2-an385 -nographic -monitor none -serial stdio -kernel build/mcu-vm-qemu/program.elf"
  ```

  A program instead of the REPL: its image linked into the firmware, in flash, and run by the VM
  (`--profile mcu-fast` copies it into RAM and quickens it):

  ```bash
  python runtime/mcu/build.py --vm prog.py --board qemu-mps2 --run
  ```

- On a Raspberry Pi Pico: [runtime/mcu/boards/pico/README.md](../runtime/mcu/boards/pico/README.md).
- On a Game Boy Advance or a PlayStation, in an emulator (an experiment):
  [design/consoles.md](design/consoles.md).

  ```bash
  python runtime/mcu/build.py prog.py --board gba --run
  ```

  These builds are for small memories and link no libstdc++, only its headers are used: the few
  functions they need are the runtime's own, and the end of the C heap is a fatal error with a
  message. `--libstdcxx` links the library instead. `--int 32` or `64` makes `int` that many bits that wrap (`native`: 32).
- `python tests/vm_test.py` compares the VM with CPython (tests/vm/cases), replays a REPL
  transcript, and types sessions at the REPL and at CPython's prompt (tests/vm/repl_sessions.txt).
  `--device CMD` runs the transcript and the sessions against another device.

## Modules loaded while a program runs

A program can load modules that it did not know when it was compiled: plug-ins, a user's scripts
([design/loading.md](design/loading.md), section 3). They are bytecode. A program compiled to C++ holds the register VM to run them; one that
runs on the VM (`snakehead vm --run`, `--kind=bytecode`, `--kind=bundle`) has it already.

```python
# app.py
import importlib
import sys

import api

sys.path.insert(0, "plugins")
for name in ["greet"]:
    importlib.import_module(name).register(api.App())
```

```python
# plugins/greet.py
import api


def register(app: api.App) -> None:
    app.add("greet", lambda who: f"hello {who}")
```

```python
# snakehead.build, beside app.py: what the modules it loads may import of it
build(register=["api"])
```

```bash
snakehead vm --module plugins/greet.py    # plugins/greet.shbc
snakehead run app.py                      # compiled to C++; or: snakehead vm app.py --run
```

CPython runs the same files, from `greet.py`.

- **Where it is found**: among the modules imported already, then the program's own, then `NAME.shbc` in the directories of
  `sys.path`, which is empty until the program adds to it. A package is one image: `snakehead vm --module plugins/pack` makes
  `plugins/pack.shbc` of `plugins/pack/__init__.py` and all its modules.
- **What it gives** is a module whose attributes are read when the program runs: a module of the program that imports
  `importlib` is taken as with `--dynamic`. Its functions, classes and variables are the module's own; an exception
  of a class of its own is caught with `except Exception` and tested with `isinstance(e, m.Error)`. A class of its own derives from another of
  its own or a built-in exception, not from one of the program's yet.
- **What a loaded module is**: dynamic code. Its hints are not read, as CPython does not either, so an argument
  of another type than a hint says is no error of the call; the functions of the program that it calls check theirs. It has of the
  standard library `typing`, `dataclasses`, `enum`, `abc`, `collections`, `functools`, `itertools`, `operator`, `bisect`, `heapq`,
  `math`, `time`, `sys`, `string`, `textwrap`, `pprint`, `graphlib` and `colorsys`, each a copy of its own
  in the image; an import of another is an error of `vm --module`. The program gives it files and the rest, by functions in a module it exports.
- **What it may import** of the program: the modules that `build(register=[...])` names, with their public names. Another
  module of the program is an `ImportError` that says so.
- **It is checked before it runs**: its instructions against the types of their operands, its tables, its version. A
  damaged file, one made by another version, or one that is not what `vm --module` writes, is an `ImportError` naming the file and what is wrong; it
  never reads or writes memory that is not its. That is no sandbox: a module that is loaded calls whatever the program exports, may
  run without end, and may take all the memory there is.
- **In a program compiled to C++** the loaded module works on the program's own objects: a list, a dict or an object that goes over is the
  same one on both sides. Hot functions of the module are compiled to machine code as they run, on x86-64 Linux (`SNAKEHEAD_VM_JIT=off`: not). The executable
  grows by the VM, about 3 MB; a program that loads nothing has none of it. Not yet, each an error that says so:
  - with `import threading`; with `--int 64`, `32` or `native`; with `--gc mini`; as C++ modules (`--modules`); built by MSVC or for the web;
  - setting a variable of the program's module from the loaded one (`api.LIMIT = 5`): give it a function that does;
  - what dynamic code in C++ cannot take of an exported module: a generic function, a coroutine, a type it has no form for. The error names it.
  - `itertools.islice`, `tee` and `compress` in a loaded module (an error of `vm --module`, on the VM too).
- **A function of the module where the program's typed code takes a `Callable`** is called with its arguments, and its result is converted, a
  `TypeError` where it is of another type. On the VM typed code cannot give one to a function that calls it itself, such as `sort(key=...)`.
- A loaded module cannot have the name of the program's first file on the VM. A board's firmware loads none.

## Tests

`snakehead test app.py` runs the program's tests; with `--native` what they test is the release build's compiled C++
([design/test-native.md](design/test-native.md)). The test files are Python that CPython and pytest run too:

```python
# tests/test_shop.py
import shop
from shop import _find


def test_total():
    cart = shop.Cart()
    cart.add(shop.Item("a", 3))
    assert cart.total() == 6


def test_no_such_item():
    try:
        _find([], "b")
    except shop.ShopError as e:
        assert e.code == 4
    else:
        raise AssertionError("did not raise")
```

```bash
snakehead test app.py                             # all on the register VM: the fast one, while writing
snakehead test --native app.py                    # the tests on the VM, the program compiled with --release
snakehead test --native app.py tests/test_shop.py # a file, or a directory
```

```
tests/test_shop.py
ok       test_total
FAILED   test_no_such_item
Traceback (most recent call last):
  ...
refused  test_counts: module 'shop' has no attribute 'counts' that a loaded module can use: its result is of type dict[str, int] (Snakehead)
1 passed, 1 failed, 1 refused
```

- **The program** is named by its first file, because functions without hints get their types from their callers: what the main
  guard calls is part of the program, and is not run. A module that the tests alone import is added.
- **The tests** are those that pytest collects, in its order: the functions `test*` in the files `test_*.py` and `*_test.py` beside the program and in all
  directories below, but for hidden ones, `build`, `dist`, `node_modules`, `venv` and a virtual environment. `__test__ = False` leaves a file, a class or a function out. A module
  beside a test file that it imports is compiled with it. The exit status is 0 if there are tests and every one passed, else 1.
- **One process** imports all the files and then runs all their tests, as pytest does: a test sees what those before it did to the program. `--each-file` gives each file
  a process of its own, for tests that must not depend on another file. If a test ends the process, the run says which one and fails.
- **An exception that is expected** is written with `try`, `except` and `else`, as above. `assert`'s message is a `str`.
- **After a change of a test** no C++ is compiled: the next run starts in less than a second. A change of the program compiles its C++ again and links it with the
  VM, which takes most of a minute with `--release`; `--native --dev` is faster to build, and tests the dev build's C++. The first build compiles the VM too.
- **`refused`** is a test that did something CPython does and Snakehead does not, with the first such thing; it is neither passed nor failed, also where
  the test caught the exception. The exit status is 1. These are refused:
  - what is no test yet: a function with parameters (there are no fixtures), a class of tests, `async def`, a generator, a file with `setup_module()`,
    `setup_function()` or their like, and `from ... import *`. `conftest.py` and pytest's settings (`pytest.ini`, `pyproject.toml`) are not read, which a run that finds one says;
  - a test file that does not compile as a loaded module: it has the few standard modules listed above, so no `pytest`, `unittest`, `json`, `os` or `re`;
  - a function or method with a type that dynamic code has no form for (`dict[str, int]`, `set[str]`), a generic function or class;
  - an argument of another type than a hint says, which CPython does not look at;
  - a list of the test's that a typed function changes: it would change a copy. Give it as `list(...)` where the change does not matter;
  - reading a list of the test's that typed code keeps (`node.names = mine`) after typed code has changed its copy: read `node.names`. The same for a
    list that typed code keeps in two places and changes in one. `is` and `id()` know the list and its copy as one;
  - `is` between two tuples, and with `--native` between two objects of a frozen dataclass or a `NamedTuple` that the program holds by value: compare them with `==`;
  - setting an attribute of a class, calling a static or class method on the class itself (`app.Shop.open()`; on an object it runs), and a property read from the class;
  - an int that a float cannot hold exactly, given where a hint says `float`;
  - **replacing something of the program** (monkeypatching): its functions, classes, methods, an attribute that the class does not have, and with `--native`
    its variables too. The compiled code calls and reads them directly and would not see it. Let the program take what a test
    replaces as an argument, or set a variable by a function of its own.
- **A number has the type that the program's hint says**, as in all typed code: this is the one way in which a test's verdict may be another than pytest's without the word `refused`.
  With `def twice(x: float) -> float: return x * 2`, `app.twice(2) == 4` holds everywhere, but `repr(app.twice(2))` is `4.0` here and `4` in CPython, where the int stays an int. A
  bool given for an `int` is `1` or `0` from then on. Compare numbers with `==`, not by their text or with `is`.
- **Private names** (`shop._find`) are kept where a test file mentions them. The first mention of one compiles its module again.
- **The build that is tested is not the one that is shipped.** With `--native` it has the same optimiser and options, and these differences:
  - every public function and class is kept, and each private one that a test mentions, where the shipped program leaves out what nothing calls;
  - an ordinary class that the shipped program may hold by value (`snakehead check --values`) is held by reference;
  - the VM and the tables that it finds names by are in it;
  - the program's first file is the module `app`, not `__main__`, as under pytest.
- A function or a method that nothing in the program calls needs hints, or the build ends with an error that names all of them.
- Not yet: a program with a host or `threading`, `--int 64`, `32` or `native`; with `--native` what
  "Modules loaded while a program runs" does not have either (MSVC, WebAssembly, `--gc mini`).

## The formatter

`snakehead fmt FILE...` (`compiler/ocaml/src/fmt/`) formats each file in place as `ruff format` does:
black's style, line length 88, double quotes, magic trailing commas, two blank lines around
top-level definitions and one around nested ones. `--check` lists the files that would change
and exits 1; `--diff` prints the change as a unified diff (and exits 1 when there is one);
neither writes. A file that does not parse is reported as any user error is and left as it is,
and the command exits 1. `--no-infer` only formats, as `snakehead fmt` always does: `snakehead annotate` writes the
hints.

How it works:

- The lexer keeps the comments as trivia (`Lexer.tokenize_with_trivia`,
  `Parse.module_with_trivia`); the parser never sees them, so what it accepts and every
  compiler output stay as they were.
- `Src` holds what the tree drops: the text (blank lines, literals as written), the tokens (the
  parentheses written around an expression, trailing commas, the second colon of `a[::]`) and
  the comments, each marked when printed. An f-string's fields are lexed again when printed,
  for the parentheses inside them.
- `Doc` is the layout IR and printer of ruff's formatter (itself Prettier's): text, soft and hard
  line breaks, groups printed flat when they fit on the rest of the line (measured up to the next
  possible break after them), `if_breaks` on a group's mode, line suffixes for trailing comments
  (their width counted), best-fitting variants, and `fits_expanded` (brackets measured broken
  while the optional parentheses around them stay flat).
- `Pyfmt` prints the tree: `Pyfmt.format_module ?source m` takes the tree (an API on the tree,
  not text, so a pass can fill in annotations first). A node with no location, as a pass makes
  them, is printed from the tree alone; the source only adds comments, blank lines and the
  literals' spelling. It follows ruff's rules: optional parentheses at a statement (added only
  when the expression breaks, omitted when it can split at its own last or first brackets,
  best-fitting for names and strings), binary chains split at the lowest precedence first, call
  arguments in a group of their own inside the brackets (`f(\n    a, b\n)`) but collections
  one item per line, fluent call chains, docstrings (quotes, first line stripped, re-indented),
  implicit concatenations joined when they fit, quotes chosen by the number of escapes, numbers
  normalised, comments kept as leading, trailing or dangling ones by ruff's placement (own line
  or end of line, indentation after a block, before `else`/`except`/`case`).
- A comment the printer finds no place for is an error: the file is left as it is rather than
  written without it.

`tests/fmt_test.py` compares `snakehead fmt --no-infer` with `ruff format` on every test case, every
corpus program and the formatter's own inputs (`tests/fmt/`: spacing, long calls, comments in
odd places, nested brackets, decorators, strings and f-strings, match statements, PEP 695 type
parameters), checks that formatting the output again changes nothing, and checks the command's
`--check`, `--diff` and parse-error behaviour. Known differences from ruff (v1):

- A split PEP 695 type parameter list gets no trailing comma: the subset's grammar has none
  there, and the output must parse again (`tests/fmt/generics.py`, the test's one known gap).
- A long `for` target with a long iterable: ruff splits the target
  (`for (\n    a,\n    b,\n) in f(x):`), snakehead fmt the iterable.
- A comment inside an expression outside brackets, a parenthesized operand or a parenthesized
  expression's first line (`(a +  # c` inside a subscript, say) moves to the end of its
  statement.
