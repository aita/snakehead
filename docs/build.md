# The build

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## Every command and toolchain

Needs OCaml 5.1 or later, dune and yojson (opam), and clang++, MSVC, Emscripten or (Linux,
the header form) g++ 13 or later for `build`.

```
dune build                                                        # _build/default/compiler/ocaml/src/cli/main.exe is `snakehead`
snakehead check app.py                                            # parse, check (every restriction; no lowering)
snakehead emit cpp app.py -o out                                    # app.hpp, app.cpp, app_main.cpp, app.snkmap
snakehead emit cpp app.py -o out --config build.cxx-modules=true    # the module form: app.cppm, app.impl.cpp, ...
snakehead emit hir app.py -o app.hir.json                           # the checked program as JSON, for other tools (docs/design/hir-json.md)
snakehead emit cpp -X from-hir app.hir.json -o out                  # the C++ from that JSON
snakehead build app.py --cc msvc                                  # build/msvc-dev/app.exe (clang++ by default)
snakehead build --vm app.py                                       # build/bytecode/app.shbc, for the register VM (below)
snakehead build app.py -o app                                     # ./app, with what it needs beside it
snakehead build app.py --release                                  # build/clang-18-linux-release/app.exe (Windows: clang-18-release): optimised (below)
snakehead stubgen tests/hosts/reentry/host.stubgen.py                  # host.pyi from host.cppm
snakehead build tests/hosts/reentry/reentry.py                    # as tests/hosts/reentry/snakehead.toml says
snakehead stubgen --check --manifest-path tests/hosts/counter/snakehead.toml
snakehead run app.py                                                # on the register VM; all below are compiled to C++
snakehead run tests/corpus/paths.py --target=wasm                   # Emscripten (after emsdk_env.sh), run by node
node build/wasm-dev/paths.js 2>&1 | snakehead symbolize build/wasm-dev/paths.js   # the same report, run elsewhere
snakehead run --native tests/modules/zoo/zoo.py                     # a program of several modules: a .hpp and a .cpp each
snakehead run --native tests/modules/zoo/zoo.py --config build.cxx-modules=true # ... or a .cppm and a .impl.cpp each
snakehead run --native tests/modules/arcade/arcade                  # a whole package, as `python -m arcade` runs it
snakehead run --native tests/modules/zoo/zoo.py --config build.cxx-modules=false # the header form explicitly (the default; below)
snakehead run --native app.py --cc gcc                              # g++ on PATH (Linux): always the header form
snakehead run --native app.py --config build.int=64                 # int as 64 bits that wrap: no big integers (below); 32, native
snakehead run --native app.py --mode=python                         # every module of the program as dynamic code (below)
snakehead run --native app.py -X assert-ranges                      # check every proven int range where it runs (a test mode)
snakehead run --native app.py -X no-eager-free                      # leave every big int and large text to the collector (none given back at once)
snakehead run --native app.py -X no-opt                             # without the rewrites of the checked program (below)
snakehead check --pedantic app.py                                 # code that is likely broken is an error (differences.md, "Warnings")
snakehead check --report=rewrites app.py                          # what they rewrite, and what they leave and why
snakehead check --report=values app.py                            # the ordinary classes held by value, and why the others are not
```

Before it writes C++ or bytecode, the compiler rewrites the checked program where that is cheaper and
does the same ([design/hir-opt.md](design/hir-opt.md)), in every profile: `sum([x * x for x in xs])`
builds no list, a branch no constant condition reaches is dropped. `-X no-opt` turns the rewrites off,
`-X no-opt=NAME,...` the named ones (`inline`, `simplify`, `literals`, `spread`, `fuse`, `concat`, `probe`, `branch`); `SNAKEHEAD_NO_OPT=1` (or `=NAME,...`) does the
same in the environment, and `opt = false` in `[build]`, or `opt = ["simplify"]` in `[build]` for some alone, in
`snakehead.toml`. The command line is over the environment, which is over the project file.
`quick` names the quick copies of loops ([design/quick-loops.md](design/quick-loops.md)) and the quick ways through small functions ([design/quick-functions.md](design/quick-functions.md)), which the lowering to C++ makes.
In an image for the VM small functions stand in the place of their calls ([design/bytecode-opt.md](design/bytecode-opt.md), 7);
`SNAKEHEAD_VM_INLINE=0` leaves them out.
Neither the output of a program nor whether it is accepted (`@noalloc` and `@noraise` judge it as
written) depends on them. `snakehead check` reports each with `--report=rewrites`; its other reports are of the program
as written. The tethered REPL rewrites nothing.

`int = 64` or `int = 32` in `[build]` of `snakehead.toml` builds the whole program, its
modules and the runtime, with `int` as an integer of that many bits that wraps
(`SNAKEHEAD_INT_BITS`): no tag test, no promotion and no allocation, so `@noalloc` accepts
int arithmetic it would otherwise reject; results past that size are not CPython's (SPEC.md 3.3,
8.1 item 20). `int = "native"` is the target's: 32 where pointers have 32 bits, 64 elsewhere and on
WebAssembly; `int = "native"` in `[build]` of the project file is the same. With 32, a literal past
2**31 - 1 is a compile-time error (`u32(...)` and `i64(...)` hold it), as are `time.time_ns()` and
the other clocks in nanoseconds, and the modules `datetime`, `base64` and `binascii`; `statistics` and
`ipaddress` are with 64 too. The register
VM has `big` only, the default (docs/design/integers.md, docs/design/int-size.md).

A file can carry its options itself, in a comment among its first ten lines and before its first statement
([design/source-options.md](design/source-options.md)):

```python
# snakehead: mode=python, pedantic
# snakehead: int=native, gc=mini
```

The words are the command line's options without the dashes. `dynamic`, `pedantic` and the warnings' levels are of the module that
has them. `int=` and `threads=racy` are of the program: the main file says them, and an imported module that has one
is an error in a program compiled otherwise. How the program is built (`gc=`, `vm`, `target=`, `c-libs=`, `static-cxx`, `cxx-modules`...) counts in the main
file alone. The profile (`release`), paths and tools are given on the command line or in the project file. The command line wins
over the comment, and the comment over `snakehead.toml`; `check --report=options` prints what holds and where it is from.

`--mode=python` (`check`, `build`, `run`, `test`, `repl`, `emit`, `annotate`; or `mode = "python"` in `[build]` of
`snakehead.toml`) takes every module of the program that does not say its mode as dynamic code (SPEC.md 3.2), as if each had the
line `# snakehead: mode=python`, so that a program written for CPython need not be changed. A module that would
compile without the option is the same program with it, its types inferred. One that would be refused keeps the types
of what does have one, and the names that do not (a variable that holds an int here and a str there, and what is
computed from it) are `Any`s, which hold any value and are looked at when the program runs. The standard
library's modules are left as they are, and those of installed packages (in a `site-packages` or `dist-packages` directory) are
dynamic code without it. For some modules alone, write `[[overrides]]` in the project file; which place wins is in
[Options](options.md#the-language-mode).

`check --report=types` prints the types found, and for each module how many of its names without hints are `Any`s;
its first lines say where most types are lost, the worst place first
(`most types are lost here, 25 of the 62 Anys: run_benchmark.py:35: ...`), which is the place to give a hint to first;
where the program computes a name of an attribute (`getattr(o, n)`, `setattr(o, n, v)`) it says which classes that reaches, and where `vars()`, `globals()` and the like keep
the types from being followed from place to place it says so, with the place;
`SNAKEHEAD_DYNAMIC_WHY=1` prints each error that made names `Any`s, and which. A hint on such a name, a parameter above all (in a program with typed code),
often gives the code after it its types back. `check --config 'lints.untyped="warn"'` names them, one for each cause, with the
hint to write (differences.md, "Warnings"); `--pedantic` makes them errors. Five small programs without hints (`bench/dynamic`), in seconds; every
name of them has a type:

| | fib | loop | lists | floats | attrs |
|---|---:|---:|---:|---:|---:|
| CPython 3.14 | 0.0132 | 0.0618 | 0.0173 | 0.0710 | 0.0526 |
| `snakehead run` | 0.0099 | 0.0193 | 0.0075 | 0.0298 | 0.0228 |
| `snakehead build --release --config 'profile.release.debug="none"'` | 0.0020 | 0.0095 | 0.0011 | 0.0033 | 0.0014 |
| the same with every name an `Any` | 0.0031 | 0.0087 | 0.0085 | 0.0100 | 0.0186 |

Where the range rules prove an `int` fits 64 bits, the compiler computes it as a machine integer
(docs/design/integers.md, C9b); `-X assert-ranges` instead computes each such value as an int of
any size and checks it against the proven range when the program runs, a fatal error naming the
line where a proof is wrong. A big integer the compiler shows nothing holds any more (the
result of an int operation used as an operand of `+ - * & | ^ // %`, the old value of a local
only int operations and comparisons read or that `v = w` moves on) is given back to the
collector at once (docs/design/integers.md
section 7); `-X no-eager-free` turns that off. gdb, lldb and Visual Studio show an `int`'s value with the views in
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

`--target=wasm` builds with em++ (WebAssembly's own setjmp/longjmp) into
`build/wasm-<profile>/<program>.js` and `.wasm`, which node runs (`-O0` or `-O2`, without
link-time optimisation). A traceback's lines are constants the compiler wrote, as on the native
toolchains, with their source text from the `.snkmap` beside the `.js`. A fatal error's report, which
names the frames of the stack, takes them from V8's JavaScript stack under node (their wasm offsets)
and turns them into lines with `llvm-symbolizer` (emsdk's, under `EMSDK`, else the first on the PATH;
what an address counts from differs between its versions, so the runtime checks it with a line of its
own); where that cannot run (a browser, no symboliser) it names none. Under
node the runtime writes its output with `fs.writeSync`: Emscripten's own stdout would end a
line at a NUL byte.

## The register VM and the REPL, in detail

A prototype, for microcontrollers first: [design/microcontroller.md](design/microcontroller.md).

- `snakehead build --vm FILE` compiles FILE to an image for the register VM (`build/bytecode/FILE.shbc`, or `-o PATH`);
  `snakehead run FILE` runs it with `shvm`, the VM on this machine. The VM covers a subset;
  anything else is an error saying "not supported by the VM yet".
- The VM on this machine has the collector of programs compiled to C++, which works in small steps beside the program. `gc = "mini"` gives it
  the boards' instead, which stops the program for each collection, to try what a board will do:
  `snakehead run --config 'build.gc="mini"' FILE`, `snakehead repl --config 'build.gc="mini"'`,
  `snakehead build --vm --standalone --config 'build.gc="mini"' FILE`, or `gc = "mini"` in `[build]` of the project file (`"default"` goes back to the
  other). [memory.md](memory.md), "The two collectors", compares them. It is another `shvm`, built when it is first asked for (about 45 seconds on four
  cores) and kept beside the first. A board has the mini collector alone, so
  `gc = "incremental"` is an error with `--device` and with a board's `vm_profile`; so is `gc` where the VM is given (`SNAKEHEAD_SHVM`, or `path` in `[vm]`).
- `snakehead build --lib --vm FILE.py` (or a package's directory) compiles a module alone, for a program to load while it
  runs: [usage.md](usage.md#modules-loaded-while-a-program-runs).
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
- `snakehead repl FILE -- ARGS` runs the program and then prompts, with its names, as `python -i` does.
- In a terminal the REPL's prompt is an editor with the keys of CPython's (Emacs's): a block is edited
  as a whole, Up and Down go through its lines and then through the history, Ctrl-R searches it, a
  pasted block stays as it is, empty lines too, and shows its last statement's value. Tab completes
  names, a value's attributes, modules after `import`; a second Tab lists the choices. The history is
  in `$XDG_STATE_HOME/snakehead/repl_history` (`~/.local/state/...` without it, `%LOCALAPPDATA%` on
  Windows); `SNAKEHEAD_HISTORY` names another file, or none when it is empty. `TERM=dumb` turns the
  editor off.
- `shvm` is found through `SNAKEHEAD_SHVM` or `path` in `[vm]` of snakehead.toml; otherwise `runtime/vm/build.py` builds it into
  `build/vm/shvm` (`shvm.exe` on Windows, with clang++; for a program that imports `zlib` or `sqlite3` with the C library, into
  `build/vm-native-zlib`; a shvm without it refuses such an image). The VM's options (where the image lives, quickening, caches) have profiles
  for a desktop and for a microcontroller: `preset = "mcu"` in `[vm]` of `snakehead.toml`, and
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
  message. `--libstdcxx` links the library instead. `int = 32` or `64` makes `int` that many bits that wrap (`native`: 32).
- `python tests/vm_test.py` compares the VM with CPython (tests/vm/cases), replays a REPL
  transcript, and types sessions at the REPL and at CPython's prompt (tests/vm/repl_sessions.txt).
  `--device CMD` runs the transcript and the sessions against another device.

## Build profiles

`snakehead build` and `snakehead run` build one of two profiles. **`dev`**, the default, is the build to edit and test with;
**`release`** (`--release`, or `profile = "release"` in `[build]` of snakehead.toml, which `--profile dev` overrides) is
the optimised build, the one to ship and to time:

| toolchain | dev | release |
|---|---|---|
| clang (Linux) | `-O0` (the standard modules that are engines, `re`'s and `json`'s, `-O1`: [stdlib-port.md](stdlib-port.md)); linked by ld.lld (`-fuse-ld=lld`) when found | `-O3 -flto=thin`, linked by lld with ThinLTO (`-O3`, a ThinLTO cache in the shared cache) |
| clang (Windows) | `-O0`; linked by link.exe, incremental (`-Wl,/INCREMENTAL`) | as on Linux, with lld-link |
| clang, no lld | `-O0`; the platform's linker, with a note (not on Windows, where dev does not use lld) | `-O3` without link-time optimisation, with a note |
| MSVC | `/Od /Ob1`; `link.exe /INCREMENTAL` | `/O2 /GL`; `link.exe /LTCG` |
| GCC | `-O0`; lld when found | `-O3`; lld when found (no link-time optimisation) |
| Emscripten | `-O0` | `-O2`, and `-O1` in the link (no link-time optimisation); with `debug = "none"` `-O2` in the link (wasm-opt, which would lose the debug information's inlined functions) |

MSVC compiles generated C++ with its standard preprocessor, `/Zc:preprocessor` (`snakehead/roots.hpp` stops with an error without it):
a host with a build of its own that includes a generated header needs the option too.

- **`opt-level = "s"`** in `[profile.release]` of snakehead.toml is a
  release build for size before speed: `-Oz` with clang and Emscripten, `-Os` with GCC, `/O1` with
  MSVC, in a directory of its own (`<toolchain>-release-small`). The program does the same, its error
  texts and tracebacks included. On x86-64 Linux `print("hi")`, stripped, is 228 KB instead of 279; aobench
  takes 24% longer, and `str()` of an int nearly twice as long. The dev profile stays as it is. Objects are made by one
  function of the runtime's and not in the place, as also in any release build of more than 8 MB of C++ (`Build.is_large`),
  which some 200 bytes at each place make slow to compile and no faster. With lld and without debug information a release links with `--icf=safe`: functions of the same
  code are one where nothing takes their address. For
  the microcontroller boards see [design/consoles.md](design/consoles.md), section 4. What is smaller still changes results,
  so it is asked for by itself: `int = 64` or `32` (SPEC.md 3.3).
- **`cpu = "NAME"`** in `[profile.release]` of snakehead.toml (`"baseline"` goes back) is a release
  build that may use every instruction of the processor NAME, in a directory of its own
  (`<toolchain>-release-<NAME>`), the runtime too. NAME is the C++ compiler's (`-march`): `x86-64-v3` has AVX2,
  `x86-64-v4` AVX-512, `native` is the machine that builds; MSVC takes the three levels `x86-64-v2` to
  `-v4`. Without it a build runs on every machine of its target, and loops are vectorised for that
  one's instructions (SSE2 on x86-64). The results are the same, floats included (no `a * b + c` becomes one operation).
  On a processor without those instructions the program is stopped by the system: `cpu = "native"` is for a
  program that stays where it was built. The dev profile does not change.
- **`--pgo`** (clang) builds a release from a profile of the program itself: `snakehead build --pgo FILE -- ARGS`
  ([usage.md](usage.md#a-build-by-a-profile-of-the-program)). The first build, in `<toolchain>-release-pgo-train`, has
  `-fprofile-generate` (counts of LLVM's IR, before ThinLTO; atomic ones in a program with threads), the second, in
  `<toolchain>-release-pgo`, `-fprofile-use`, the runtime and the standard modules too. The merged profile is in
  `<toolchain>-release-pgo-train-counts`, named by its contents, which the objects' keys so hold. Objects made with a
  profile are not put into the shared cache: no other program can use them. **`--bolt`** links with `--emit-relocs` and its
  symbols, has `llvm-bolt -instrument` make an executable that counts, runs it with the same ARGS, and lays the linked one
  out by the counts (`-reorder-blocks=ext-tsp`, functions by hfsort+, cold parts apart), which takes its place.
- **A Windows executable reserves 8 MiB of stack** in both profiles and with every toolchain
  (`/STACK:8388608`; `-Wl,/STACK:8388608` with clang; `-Wl,--stack,8388608` with MinGW's GCC),
  Linux's default, instead of the linkers' 1 MiB: 4.3's depth limit of 1000 activations
  needs more than 1 KiB each in an MSVC dev build through a runtime call such as
  `sorted(key=f)`. The reserve is address space; pages are committed as the stack grows. A thread
  created with a stack size of 0 (`std::thread`, `CreateThread(..., 0, ...)`) takes the same
  8 MiB reserve, from the executable's header. The link options are part of the executable's cache key, so one
  linked without them is linked again.
- `static-cxx = true` in `[build]` of snakehead.toml links the C++ standard library
  into the program, in both profiles: "A program without libstdc++.so" in [build.md](build.md).
- **`-O3` and not `-O2`** with clang and GCC, for what it inlines: a function called in one or two places goes into
  the loop that calls it. It takes 10% of the instructions of `tests/corpus/aobench.py` and 15% of the load churn of
  `bench/host_frames` away, nothing of most programs', for 7 to 10% more code (GCC: 12%) and a build that takes as long
  for a small program and a quarter longer for one of 7,000 lines. Emscripten keeps `-O2`, as its code is downloaded.
- **Debug information is a separate choice**, `debug = "full"`, `"lines"` or `"none"` in `[profile.NAME]` of snakehead.toml: `-g` (and on Windows
  `-gcodeview`; `/Zi` with MSVC) by default, and in a release build with clang or GCC on other systems that of the lines, `-g1`: the lines and
  the calls expanded in place, without the types and the variables. A release build after an edit takes 20 to
  33% less time with it than with `-g`, and its executable is a third as large; the instructions are the same but for
  three functions of the runtime. `debug = "full"` asks for all of it, for a debugger. It is what gives a fatal error's report its line
  numbers, in the release profile as in dev (a traceback has its own without it); it costs no instruction a program runs, but the size of the executable.
  A release build without it is linked for size too on Linux: the symbol table is left out, and with
  lld what nothing refers to: `print("hello")` is 306 KB instead of 438, `tests/corpus/aobench.py` 434
  instead of 546, at the same speed. A profiler or a debugger then has no names: profile a build with
  debug information, whose code is the same but for tail merging.
- **`debug = "lines"`** leaves out the types and the variables (`-g1`): the report of an error reads
  nothing else, but a debugger shows no variables. **It is what a release build has unless `debug = "full"` is
  given** (not on Windows): in a large program they were three quarters of the bitcode that its link reads
  ([design/build-speed.md](design/build-speed.md#a-large-program)). MSVC has no such kind: there `lines` is `full`.
- **The runtime's debug checks** (`SNAKEHEAD_DEBUG`) are the dev profile's. `--release` leaves them
  out; **`--release --config profile.release.debug-checks=true`** has the optimiser and the checks together, for a host's own
  tests of an optimised build. (`debug = "none"` leaves them out of a dev build too, unless
  `debug-checks = true` is given.) They look for mistakes of a host, of the runtime and of the compiler,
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
  So test a host in the dev profile, or with `debug-checks = true`, before it is shipped.
- `SNAKEHEAD_GC_PACE=1` in a built program's environment: the collector works more often, for less memory (up to a third less
  where much is kept, and up to a quarter more time; memory.md, "When a mark starts").
- `gc = "generational"` with `build` or `run --native` builds a program without threads with a collector that looks mostly at what was made last, and moves together what
  lives of it: less time and less memory for a program that keeps much and drops most of what it makes (a checker, a compiler), and more of both for one that keeps
  little. It stops the program for some milliseconds at a time (14 ms at most in what was
  measured), where the default works in short steps ([memory.md](memory.md), "Generations").
- `gc = "mini"` with `build` or `run --native` builds with the mini collector, the microcontroller's, instead of the incremental one, which is the
  default (`-DSNAKEHEAD_GC_MINI`; `gc = "incremental"` or `gc = "default"` goes back). It is for testing that collector
  on a desktop: see [design/microcontroller.md](design/microcontroller.md). With `run` on the VM and with `--vm --standalone` it is
  the VM's collector: "The register VM and the REPL", below.
- `c-libs` in `[build]` of snakehead.toml, `"auto"`, `"system"`, `"static"` or `"source"`, says where the C
  library of a standard module comes from, in a program that imports one (`zlib`, `sqlite3`, `bz2`, `lzma`, `compression.zstd`): `auto`, the
  default, takes the system's (Debian and Ubuntu: `zlib1g-dev`, `libsqlite3-dev`, `libbz2-dev`, `liblzma-dev`, `libzstd-dev`) where a small test program links with it, else
  sources of a pinned version, which it fetches (with one line that says so), checks by their SHA-256,
  compiles and keeps in the cache; `system` takes only the system's; `static` the system's static one,
  else the sources; `source` always the sources. `SNAKEHEAD_NATIVE_SOURCES=DIR` names a directory that
  has the archives: nothing is fetched then. With `--target=wasm` zlib is Emscripten's port, SQLite the pinned sources. `snakehead run` takes
  the option too. [design/native-libs.md](design/native-libs.md).
- `threads = "racy"` builds a program that imports `threading` without the lock and the atomic
  reads of its shared objects (SPEC.md 5.3 T2): for a program that synchronises its shared use
  itself. A data race in it may corrupt memory. The collector's stops are as short as the default's. `threads = "atomic"` is the default (T7). Other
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
  flags (`<object>.key` beside each, with the runtime's contents): a runtime built as LLVM
  bitcode is not linked by GNU ld once lld is gone, nor one built without the debug checks with a
  program built with them. `-v` prints their compiles as `compile (runtime) NAME`.
- Run times are measured on `release`: the build commands of `tools/bench_drafts` pass `--release`
  (with `debug = "none"`).

Only what is reachable from the roots (`main`, or for a module a host drives its public names)
is checked and compiled. `tests/hosts/reentry` is a script against a
host module (a script class deriving from `host::Node`, a host call that re-enters script code,
a hand-written driver as `main`); `tests/hosts/counter` is a program against a host header.

## The header form (the default)

`snakehead emit cpp`, `build` and `run` build the header form by default; `cxx-modules = true` chooses the C++20
module form instead, and snakehead.toml `cxx-modules = true` in `[build]` makes that a project's default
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
  A module whose C++ is long (some 2.5 million characters, its names in full: about 4,000 lines of Python that uses long unions) is several
  sources, `m.cpp`, `m.2.cpp` and so on, each compiled by itself: a compiler holds a whole source in memory. There a union of
  more than 8 classes of other modules also has a name, `snk_union_1`, in place of its members at every use.
- **A release build without link-time optimisation** (GCC, Emscripten, clang without lld:
  `Toolchain.lto` false) keeps the member functions inside their classes, in the header,
  implicitly inline, as before B4b: there no link inlines a method into another module, and
  release must not get slower at run time. Such a build compiles a module's includers
  again for a method edit, and each module compiles the methods of all it imports.
  **`separate-methods = true`** in `[profile.release]` moves them to the source there too, in a build directory of its own
  (`gcc-13-linux-release-separate`); with link-time optimisation, and in dev, it changes nothing. A generated program of
  10,000 lines with hints (`bench/compile_time`), seconds, one build each, and three programs of two or more modules, median of 5 runs, on 4 CPUs:

  | | GCC 13 | with the option | clang 18 without lld | with the option |
  |---|---:|---:|---:|---:|
  | build | 62.5 | 24.5 | 27.3 | 17.8 |
  | build after an edit of one line | 42.6 | 8.4 | 17.3 | 7.2 |
  | run: `vecbench`, nothing but calls of another module's small methods | 0.98 | 1.14 | 0.34 | 0.94 |
  | run: bodies that pull each other, a method of 7 lines | 0.37 | 0.40 | 0.42 | 0.43 |
  | run: a heap of tasks, whose own module has the inner calls | 0.17 | 0.17 | 0.08 | 0.09 |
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
  a C++ module (`__cpp_module__`, or a module interface in `sources` in `[host]`) is rejected: "the
  host API host that reentry.py imports is a C++ module: a build without C++ modules
  (the default, cxx-modules = false in [build], or --cc gcc) needs its host API as a header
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
  --cxx-modules=off`): a method's body, as a function's, its module's source alone (since B4b; until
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
  runtime's path and contents and by the commands that compile it, and copied into a
  build directory that has none (`Build.runtime_cache_dir`; with MSVC the header form alone). Every file is written beside and
  renamed into place, so a build that stops halfway publishes nothing the next one trusts; a
  cache entry is used only when every file is there and its `<object>.key` holds this key. The
  build directory's lock still serialises builds into it; of several builds that miss the cache at once in the
  header form the first compiles the runtime, and the others wait for it (`Build.wait_for_runtime`). Neither another compiler that
  gives the same commands nor another time of the runtime's files makes it again, nor the objects of the standard modules; a
  program's own objects are made again with another compiler. The module form, whose objects are of one compile of the runtime's
  module, is keyed by the newest file's time and the compiler's digest, and compiled by each.
- **What the compiler made of the standard modules** (`library/<key>/<module>.unit`; every command but the REPL takes them): their trees
  and which of their bodies pass, so that a program that imports them neither parses nor rewrites them. Made at the first use of a module, by a process
  of its own, once for each compiler, `stdlib/` and set of the options that they go by. `snakehead library-units` makes all of them beside the compiler, in
  `library-checked/`, for a package of Snakehead, which may have them in `lib/` beside `bin/` too (half a minute on 4 cores; 19 MB, 9 MB compressed), or in DIR with `-o DIR`; that directory is only read, and is
  looked into first. `SNAKEHEAD_LIBRARY_STORE=0`: without them.
- **Standard modules' objects in the shared cache** (`Build.std_cache_root`; the header form): `std/<module>-<key>/` holds a module's C++, the headers it includes and its object, which
  is compiled from there, so that its debug information does not name one program's build directory. The
  C++ of most standard modules is the same in every program, so a second program compiles its own
  files alone; the key holds all of the C++ and every option an object is keyed by.
- **The library of a development build** (`Library_files`, `Shared_library`; [check-cache.md](design/check-cache.md), section 7): the C++ of the standard modules is one text for
  all programs, made once from the library alone, all of it, its users unseen (`Semantic.Library_apart`). There are four texts: for a program with dynamic code or
  without, with `threading` or without. A build makes the program's C++ as ever, and then takes the shared text of each standard module whose header declares all that
  the module's header for this program does (`Cppgen.Declared`). One that does not, as where a class of the program's overrides a method, keeps the C++ of this program, and
  so do the modules that import it; `-v` says which and why. A release build, one with a host, and one with ints of a fixed size have all of
  their own. The texts are in the cache, `library/`, or in `library-cpp` beside the compiler (`snakehead prebuild -o`), or where `SNAKEHEAD_LIBRARY_CPP` says.
  `SNAKEHEAD_LIBRARY_SHARED=0` is without them.
- **What `check` said** (`Check_cache`, `check/` in the cache): `snakehead check` of a program that has not changed says again what it said, errors and warnings
  too, in some 20 ms. An entry holds every file that the check read or looked for, with what it found, and counts only while all of that is so. It is for the same
  command line, directory, `SNAKEHEAD...` environment and compiler. With the comparison with CPython's `ast`, and with options that write a file, nothing is kept.
- **ThinLTO's cache in the shared cache** (`thinlto/`, the release profile; beside the executable without a
  shared cache): lld names each entry by all it is made from, and prunes it itself, at most every 20 minutes:
  14 days unused, 1 GB.
- **The limits of the shared cache** (`Build.prune_cache`): in each of `runtime/`, `pch/` and `std/`, when
  something is put in, at most once a day, entries no build used for 14 days go, then the least recently used
  past 1 GB; none used within a day goes. A build that finds its entry gone makes it again, the
  precompiled header too, which clang refuses once the header it was made from is another file.
- **MSVC's precompiled header** is a pair, the header and an object that holds its debug information, and each program is
  linked with the object. The linker takes a unit's debug information only from the object of the very compile whose
  header the unit used. So each pair has a signature (`snakehead-pch.pch.made`), which is in the keys of the units that used it; a
  pair is put into the cache and taken from it under a lock; and a standard module's object, which other programs
  link, is compiled without it. The header form's debug information is in the objects (`/Z7`), as units compiled at once cannot
  write the header's PDB, and an object of the cache would name another directory's.
- **To clear the shared cache, delete its directory.** The next build makes what it needs; one already
  built stays up to date.
- **A precompiled header of the program's own headers** (`Build.program_pch`; clang, the header form): where the units to
  compile would read more than 10 MB of generated headers between them (`SNAKEHEAD_PROGRAM_PCH_FROM`), these are precompiled
  first, going on from the runtime's, as `<program>-pch.pch`. Each source includes the headers of all the modules it reaches, so
  a program of many modules had them parsed, and what they use of the templates instantiated, once for each. The objects are
  the same with it, and no key holds it. A module's header that
  reaches a host's is not among them, as its macros would be seen by other modules.
- **The longest compiles begin first** (`Jobs`: by the size of the source), as one begun last runs alone.
- **The C++ of a large program is made by several processes** (`Driver.Workers`; more than 1 MB of Python,
  `SNAKEHEAD_WORKERS_FROM`; not on Windows, in the module form, with an import cycle or with `--timings`): after the analyses
  Snakehead forks as many as there are jobs, or fewer where the memory free would not hold them (Linux), and each lowers and
  prints some of the modules. The files are the same.
  `--timings` records facts of the program that take long to write down for a large one: its total is not that of an
  ordinary build.
- **A precompiled header of the runtime's headers** (`Build.runtime_pch`): the header form's
  units each include `snakehead/snakehead.hpp`, `snakehead/check.hpp` and
  `snakehead/class/class.hpp`, about 9,000 lines; one precompiled header of them (clang's `-include-pch`, MSVC's `/Yu`), cached by the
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
- **Interfaces import only what their declarations name** (the module form, `cxx-modules = true`): every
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

| 100 modules | header form (the default) | module form (`cxx-modules = true`) | Rust debug | Rust release |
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

## A program without libstdc++.so (`static-cxx`)

A program built on Linux needs the C++ standard library's shared object, `libstdc++.so.6`, of at
least the version it was linked with, and `libgcc_s.so.1`: a system without them, or with
older ones, does not start it. `snakehead build app.py --config build.static-cxx=true`, or `static-cxx = true` in `[build]` of
snakehead.toml, links both into the program, which then needs the C library alone (`ldd` lists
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
`<module>.snki` (`snakehead emit cpp` too, for a program of several modules; tests/golden holds them):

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
- `snakehead build -v` prints each file compiled and the link. `tests/cache_test.py` builds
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
  total), and the total from the build's start. stdout is unchanged (`-v`'s lines, the
  executable).
- **In `<program>.timings.json`** beside the executable (`"version": 1`, written whole or not
  at all, and removed when a timed build begins, so a failed build leaves none): the
  `program`'s name, whether the build found it `unchanged`, the `total` seconds, the build's
  `context` (toolchain, compiler, profile, debug, lto, form: `modules` or `headers`), the same
  stages, the seconds of `lower` and `emit` per module, each compile job (its `-v`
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
    `Escape`'s `escape-frame`, `Closure_frames`' `closure-frame`, `small`, the lowering's `relations` and `carries`, and of threads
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
| `gc` | `mini`, `incremental` | the collector (runtime/vm/build.py alone; the default is `DEFAULT_GC` in profiles.py): [memory.md](memory.md), "The two collectors" |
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

On x86-64 Linux, and on arm64 Linux and macOS, `runtime/vm/build.py` builds a JIT into shvm, whose code a clang compiles; without one shvm
only interprets, and the build says so once. `--no-jit` leaves it out, `SNAKEHEAD_VM_JIT=off` turns it off in a
run: [design/jit.md](design/jit.md), section 1.

With a PROGRAM, `runtime/mcu/build.py --vm` links the program's image into the firmware as a
constant (in flash), and the VM runs it: in place with `--image flash`, from a copy in RAM with
`--image ram`. The firmware has only the instructions and natives that image uses, as
`snakehead build --vm -X uses=HEADER` lists them; `--whole-vm` keeps them all.

In a project file, `preset = "mcu"` in `[vm]` chooses them for
`snakehead run` and `snakehead repl` (each option NAME=VALUE: `image`, `quicken`, `caches`,
`hot_sram`, `dispatch`, `gc`); shvm is then built into `build/vm-PROFILE-...`. The figures of each
profile are in docs/design/microcontroller.md, section 9.8.

