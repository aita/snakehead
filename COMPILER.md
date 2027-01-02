# The Snakehead compiler (OCaml)

The compiler of the specification (`SPEC.md`): Python, with or without type hints, to a header and a source per Python module (or, with `cxx-modules = true`, one
C++20 module per module), against the runtime in `runtime/`. Experimental, like the rest of
Snakehead.

This file is the index: each section is a file under `docs/`. A reference such as
`COMPILER.md, "Unions"` names a section of the table below.

## Using the compiler

| Section | File |
|---|---|
| Commands | [docs/usage.md](docs/usage.md) |
| Every command, the toolchains | [docs/build.md](docs/build.md) |
| The formatter | [docs/internals.md](docs/internals.md) |
| The header form | [docs/build.md](docs/build.md) |
| Build speed: the header form by default | [docs/build.md](docs/build.md) |
| The build cache | [docs/build.md](docs/build.md) |
| Programs of several modules | [docs/modules.md](docs/modules.md) |
| Standard modules | [docs/stdlib.md](docs/stdlib.md) |
| Porting a module of CPython's Lib | [docs/stdlib-port.md](docs/stdlib-port.md) |
| Writing a host | [docs/hosts.md](docs/hosts.md) |
| The host API and the project file | [docs/hosts.md](docs/hosts.md) |
| snakehead.ffi | [docs/ffi.md](docs/ffi.md), [docs/ffi-internals.md](docs/ffi-internals.md) |

## The language as implemented

| Section | File |
|---|---|
| The collector | [docs/memory.md](docs/memory.md) |
| Objects in their function's frame (escape analysis) | [docs/memory.md](docs/memory.md) |
| Effects and the claims `@noalloc` and `@noraise` | [docs/types.md](docs/types.md) |
| Enums | [docs/types.md](docs/types.md) |
| Parameters and calls | [docs/types.md](docs/types.md) |
| Closures | [docs/types.md](docs/types.md) |
| Decorators | [docs/types.md](docs/types.md) |
| Generics | [docs/types.md](docs/types.md) |
| Unions | [docs/types.md](docs/types.md) |
| Type aliases | [docs/types.md](docs/types.md) |
| match statements | [docs/types.md](docs/types.md) |
| Any | [docs/types.md](docs/types.md) |
| mypy --strict | [docs/types.md](docs/types.md) |
| Inference | [docs/types.md](docs/types.md) |
| Structural types | [docs/types.md](docs/types.md) |
| Operators, assert and comprehensions | [docs/builtins.md](docs/builtins.md) |
| Lists | [docs/builtins.md](docs/builtins.md) |
| str | [docs/builtins.md](docs/builtins.md) |
| bytes and bytearray | [docs/builtins.md](docs/builtins.md) |
| Tuples | [docs/builtins.md](docs/builtins.md) |
| Dicts and sets | [docs/builtins.md](docs/builtins.md) |
| Built-in functions | [docs/builtins.md](docs/builtins.md) |
| Fixed-width types | [docs/builtins.md](docs/builtins.md) |
| Classes | [docs/classes.md](docs/classes.md) |
| Runtime type information | [docs/classes.md](docs/classes.md) |
| Reflection | [docs/classes.md](docs/classes.md) |
| Generators | [docs/concurrency.md](docs/concurrency.md) |
| Coroutines and tasks | [docs/concurrency.md](docs/concurrency.md) |
| Jobs | [docs/concurrency.md](docs/concurrency.md) |
| Releases, tags and branches | [docs/releases.md](docs/releases.md) |
| Differences from CPython (documented) | [docs/differences.md](docs/differences.md) |
| CPython's own tests: how far Snakehead is | [docs/cpython-survey.md](docs/cpython-survey.md) |
| Warnings | [docs/options.md](docs/options.md) |
| Not yet | [docs/differences.md](docs/differences.md) |

## The compiler's source

| Section | File |
|---|---|
| Layout | [docs/internals.md](docs/internals.md) |
| Restrictions | [docs/internals.md](docs/internals.md) |
| Global state | [docs/internals.md](docs/internals.md) |
| Tests | [docs/internals.md](docs/internals.md) |
| The CI | [docs/internals.md](docs/internals.md) |

## Design notes

Each is the note a piece of work was planned in, kept with its measurements and decisions. Where a
note and the sections above disagree about what is built, the sections above are right. The status
is one of: built; built in part (the note's first lines say what is not); decided, for 0.4; proposed;
experiment (made to measure, not a part of a release); dropped.

| Section | Status | File |
|---|---|---|
| Exceptions | built in part | [docs/design/exceptions.md](docs/design/exceptions.md) |
| Integers | built in part | [docs/design/integers.md](docs/design/integers.md) |
| Integers: where the work stands | built | [docs/design/integers-status.md](docs/design/integers-status.md) |
| The size of `int` as an option: `int = "big"`, `native`, `64`, `32` | built | [docs/design/int-size.md](docs/design/int-size.md) |
| Relations between values: the prover behind index checks, ranges and claims | built | [docs/design/relations.md](docs/design/relations.md) |
| Ranges of ints over the whole program | built in part | [docs/design/program-ranges.md](docs/design/program-ranges.md) |
| Build speed | built in part | [docs/design/build-speed.md](docs/design/build-speed.md) |
| Separate compilation by package: what is kept, what later code can undo, dev and release | proposed, for 0.5; the library's C++ in dev built | [docs/design/separate-compilation.md](docs/design/separate-compilation.md) |
| Keeping the checker's results, libraries built beforehand, and when the C++ is made | decided, for 0.5; built in part | [docs/design/check-cache.md](docs/design/check-cache.md) |
| Hints: what they bind, an option that ignores them, and unhinted code compiled faster | proposed, for 0.5 | [docs/design/trust-hints.md](docs/design/trust-hints.md) |
| The kinds of build (native, bytecode, bundle, wasm) and their packing (.AppImage, .app) | built | [docs/design/build-kinds.md](docs/design/build-kinds.md) |
| The performance budget: what each mechanism costs against C++, and what could go | built in part | [docs/design/performance-budget.md](docs/design/performance-budget.md) |
| Inlining, lists inside their owners, containers copied by element type, no shadow stack: tried by hand, with the bound of each | measured | [docs/design/perf-experiments.md](docs/design/perf-experiments.md) |
| Large displays of literals as constant tables, not temporaries in one frame | built | [docs/design/displays.md](docs/design/displays.md) |
| Rewrites of the HIR: the stage, `simplify`, `fuse`, `concat` and `probe` | built | [docs/design/hir-opt.md](docs/design/hir-opt.md) |
| The quick copy of a loop over arrays of floats: every test, and no more | built | [docs/design/quick-loops.md](docs/design/quick-loops.md) |
| The quick way through a small function of dynamic code: numbers in registers, calls in place, objects that are never made | built | [docs/design/quick-functions.md](docs/design/quick-functions.md) |
| The HIR as JSON: the format for tools in other languages | built | [docs/design/hir-json.md](docs/design/hir-json.md) |
| The recursion limit and the native stack | built | [docs/design/recursion-limit.md](docs/design/recursion-limit.md) |
| Threads: collecting the shared heap while they run | built | [docs/design/threads-gc.md](docs/design/threads-gc.md) |
| Threads: an owner for shared objects | dropped | [docs/design/threads-owner.md](docs/design/threads-owner.md) |
| A moving mini collector: mostly-copying compaction | built in part | [docs/design/moving_gc.md](docs/design/moving_gc.md) |
| The mini collector in short steps: a mark and a sweep beside the program | a trial | [docs/design/mini-steps.md](docs/design/mini-steps.md) |
| `gc.freeze()`: a scene that no collection looks at | a trial | [docs/design/freeze.md](docs/design/freeze.md) |
| Arenas: memory given back at one moment, and what a precise collection does for a scene already | proposed | [docs/design/arenas.md](docs/design/arenas.md) |
| Microcontrollers: FreeRTOS, mini collector, register VM, tethered REPL | built in part | [docs/design/microcontroller.md](docs/design/microcontroller.md) |
| Game consoles without an operating system: Game Boy Advance, PlayStation | experiment | [docs/design/consoles.md](docs/design/consoles.md) |
| Language features CPython has and Snakehead lacks, by what they stop in CPython's own tests | a list | [docs/design/language-gaps.md](docs/design/language-gaps.md) |
| Compatibility with CPython: where the work stands, the language modes, what to do first | stopped at a good place | [docs/design/language-compat-state.md](docs/design/language-compat-state.md) |
| Several base classes (0.5) | built in part | [docs/design/multiple-inheritance.md](docs/design/multiple-inheritance.md) |
| mypy compiled with Snakehead: what is missing, what speed to expect | a study | [docs/design/mypy-study.md](docs/design/mypy-study.md) |
| A baseline JIT for the register VM (on by default on x86-64 Linux, arm64 Linux and arm64 macOS) | built | [docs/design/jit.md](docs/design/jit.md) |
| An optimising tier for hot loops, built to measure what it gives | experiment, its code not taken in | [docs/design/opt-jit.md](docs/design/opt-jit.md) |
| Units of recorded ways above the JIT (tracing), and objects that a loop need not make | experiment, its code not taken in | [docs/design/trace-jit.md](docs/design/trace-jit.md) |
| Item kinds and int ranges noted in the bytecode for the JIT, built to measure what they give | experiment, its code not taken in | [docs/design/typed-bytecode.md](docs/design/typed-bytecode.md) |
| Types in the bytecode: classes, fields, typed instructions, built to measure what they give | experiment, off by default | [docs/design/typed-ops.md](docs/design/typed-ops.md) |
| The JIT after 0.4: an optimising tier, deoptimisation, what the bytecode carries, compiled code beside it | decided in part, not built | [docs/design/jit.md](docs/design/jit.md#9-after-04-tiers-and-a-jit-beside-compiled-code) |
| Small functions and objects taken out of the register VM's bytecode, measured with a prototype | experiment | [docs/design/bytecode-opt.md](docs/design/bytecode-opt.md) |
| Lists of `Any` that hold one kind (0.5): the built-ins, and loops | built in part | [docs/design/any-lists.md](docs/design/any-lists.md) |
| Types, hints and their options as one form: two language modes | decided, not built | [docs/design/types-and-options.md](docs/design/types-and-options.md) |
| One bytecode for both language modes | not taken | [docs/design/shared-bytecode.md](docs/design/shared-bytecode.md) |
| The runtime: C++ with a border in C; in Snakehead's own languages, weighed | decided, not built | [docs/design/own-runtime.md](docs/design/own-runtime.md) |
| The standard library in the runtime: what it costs in programs and in builds, measured | experiment | [docs/design/no-std-experiment.md](docs/design/no-std-experiment.md) |
| The compiler's forms of a program, from the syntax tree to MIR, looked at together | decided, not built | [docs/design/ir-layers.md](docs/design/ir-layers.md) |
| Bytecode as the way into MIR ahead of time: weighed against the HIR; the JIT's record written out for both | not taken; the record built | [docs/design/bytecode-aot.md](docs/design/bytecode-aot.md) |
| The REPL on a desktop: sessions, editing, completion, files, speed | built in part | [docs/design/repl.md](docs/design/repl.md) |
| Faster than PyPy and Node, without hints: what it takes | proposed | [docs/design/faster-than-node.md](docs/design/faster-than-node.md) |
| Dynamic code: types where the program gives them | built in part | [docs/design/dynamic-speed.md](docs/design/dynamic-speed.md) |
| The flow of types over the whole program: a set for every name, its types the first hints of dynamic code | built in part | [docs/design/flow-types.md](docs/design/flow-types.md) |
| The runtime's core in mini-C++: its first parts, conventions and measurements | built | [docs/design/c-core.md](docs/design/c-core.md) |
| The extent of mini-C++: program and system profiles | built in part | [docs/design/mini-cpp.md](docs/design/mini-cpp.md) |
| Generated C++ that reads like the program | built in part | [docs/design/readable-cpp.md](docs/design/readable-cpp.md) |
| The tables of dict and set in the core | proposed | [docs/design/core-tables.md](docs/design/core-tables.md) |
| How fast dicts are: every basic operation against CPython, PyPy, Node and C++, and what made them faster | built | [docs/design/dict-speed.md](docs/design/dict-speed.md) |
| The runtime's output without stdio | built | [docs/design/output.md](docs/design/output.md) |
| Compiler options written in the source | built | [docs/design/source-options.md](docs/design/source-options.md) |
| A C compiler that lowers to MIR | planned | [docs/design/c-compiler.md](docs/design/c-compiler.md) |
| MIR ahead of the plan: a report | experiment | [docs/design/backend-experiment.md](docs/design/backend-experiment.md) |
| MIR, step 1: ops and types defined in MIR | experiment | [docs/design/mir-step1.md](docs/design/mir-step1.md) |
| MIR, step 2: the natives' signatures | experiment | [docs/design/mir-step2.md](docs/design/mir-step2.md) |
| MIR, step 3: Python's operations as an extension, from bytecode | experiment | [docs/design/mir-step3.md](docs/design/mir-step3.md) |
| MIR, step 4: guards, as calls of the general form | experiment | [docs/design/mir-step4.md](docs/design/mir-step4.md) |
| MIR: `Any` with guards, a trial | experiment | [docs/design/mir-any.md](docs/design/mir-any.md) |
| MIR to x86-64, a small trial | experiment | [docs/design/mir-x64.md](docs/design/mir-x64.md) |
| MIR's routes: ahead of time beside C++, and a VM and a JIT in Snakehead | direction decided, details proposed | [docs/design/mir-routes.md](docs/design/mir-routes.md) |
| MIR for a JIT: held in numbers, compiling 15 to 54 times as fast | experiment | [docs/design/mir-fast.md](docs/design/mir-fast.md) |
| MIR's JIT in the VM, a trial | experiment | [docs/design/mir-vm.md](docs/design/mir-vm.md), [calls](docs/design/mir-calls.md), [functions](docs/design/mir-functions.md), [benchmarks](docs/design/mir-bench.md) |
| The optimising JIT on a thread of its own | direction decided, details proposed | [docs/design/mir-thread.md](docs/design/mir-thread.md) |
| Self-hosting: what is ported, and what the pilot found | built in part | [docs/design/self-hosting.md](docs/design/self-hosting.md) |
| Self-hosting: porting the VM's generator | built in part | [docs/design/self-hosting-vm.md](docs/design/self-hosting-vm.md) |
| Self-hosting: porting the checker | built in part | [docs/design/self-hosting-checker.md](docs/design/self-hosting-checker.md) |
| The speed of the checker translated from the OCaml: where the time goes, and what is next (in Japanese) | in progress | [docs/design/checker-speed.md](docs/design/checker-speed.md) |
| Self-hosting: the distributed compiler, translated from its OCaml | being built | [docs/design/self-hosting-front.md](docs/design/self-hosting-front.md) |
| Self-hosting: the files a part of the checker is tested with | built | [docs/design/checker-replay.md](docs/design/checker-replay.md) |
| Checking types on the HIR in place of the syntax tree | the checker of bodies reads it, for 0.5 | [docs/design/hir-check.md](docs/design/hir-check.md) |
| One grammar for two parsers: polypact | built | [docs/design/parser-generator.md](docs/design/parser-generator.md) |
| The host API: containers, operators, parameters | built | [docs/design/host-api.md](docs/design/host-api.md) |
| snakehead.ffi in the register VM: what it would take | proposed | [docs/design/ffi.md](docs/design/ffi.md) |
| C++ libraries bound with nanobind or pybind11, without CPython | planned | [docs/design/cpp-bindings.md](docs/design/cpp-bindings.md) |
| CPython's libraries, through a linked CPython | planned, an experiment for 0.5 | [docs/design/cpython-bridge.md](docs/design/cpython-bridge.md) |
| Loading libraries while a program runs: C libraries, bytecode modules, modules compiled to C++ (Linux) | built | [docs/design/loading.md](docs/design/loading.md) |
| Standard modules that the register VM has compiled to C++ (`libsnakehead_std.so`, Linux) | built | [docs/design/stdlib-so.md](docs/design/stdlib-so.md) |
| Threads on the register VM, which take turns | built | [docs/design/vm-threads.md](docs/design/vm-threads.md) |
| A compiled program that holds the VM: the border between the two, the VM on the incremental collector | built in part | [docs/design/vm-in-programs.md](docs/design/vm-in-programs.md) |
| One list for typed code and dynamic code | built | [docs/design/list-item-types.md](docs/design/list-item-types.md) |
| Typed dicts and sets in dynamic code, by reference | built in part (not the VM's dicts) | [docs/design/typed-tables.md](docs/design/typed-tables.md) |
| `snakehead test`: tests on the register VM, against the release build's C++ with `--native` | built in part | [docs/design/test-native.md](docs/design/test-native.md) |
| Standard modules over C libraries: zlib, sqlite3, hashlib, bz2, lzma, zstd | built in part | [docs/design/native-libs.md](docs/design/native-libs.md) |
| Sockets, TLS and HTTP: `socket`, `ssl`, `http`, `wsgiref` | built (Windows and macOS: not tested) | [docs/design/socket.md](docs/design/socket.md) |
| Files and the operating system | built | [docs/design/files.md](docs/design/files.md) |
| subprocess (Windows: not built) | built in part | [docs/design/subprocess.md](docs/design/subprocess.md) |
| The module `re`: its sources, its engine, its types | built | [docs/design/re.md](docs/design/re.md) |
| array.array: the element's width at run time, its speed | built | [docs/design/array.md](docs/design/array.md) |
| `snakehead.log`: a log library, and `logging` over it | built in part | [docs/design/log.md](docs/design/log.md) |
| Decorators: the design | built in part | [docs/design/decorators.md](docs/design/decorators.md) |
| Compile-time decorators and bases, hints that combine, a mypy plugin | proposed | [docs/design/comptime.md](docs/design/comptime.md) |
| iOS and Android: a library for apps, whole apps | decided in part, not built | [docs/design/mobile.md](docs/design/mobile.md) |
| Plugins of the compiler: checks and rewrites of a project's own | proposed | [docs/design/plugins.md](docs/design/plugins.md) |
| Contracts on functions and classes, proven by the compiler | proposed | [docs/design/contracts.md](docs/design/contracts.md) |
| Records: C-like structs written in Python alone, views and arrays of them | proposed | [docs/design/records.md](docs/design/records.md) |
| `snakehead.types`: which ready-made types, and what of Rust's traits | built in part | [docs/design/types-module.md](docs/design/types-module.md) |
| Protocols of special methods as bounds of type parameters | built in part | [docs/design/operator-protocols.md](docs/design/operator-protocols.md) |
| `memoryview` and `mmap`: files and arrays in place (built); `Span` (proposed) | built in part | [docs/design/span.md](docs/design/span.md) |
| Programs where speed is the point: spans, unchecked code, parallel loops, SIMD, GPU kernels | built in part | [docs/design/performance.md](docs/design/performance.md) |
| A str's UTF-8 as a `memoryview`: an earlier proposal with a trial | proposed | [docs/design/memoryview.md](docs/design/memoryview.md) |
| `utf8_view`: a str read as its UTF-8 bytes (recommended: not now) | proposed | [docs/design/utf8-view.md](docs/design/utf8-view.md) |
| Speed of str indexing and of small lists: measured, with causes and fixes | built | [docs/design/str-list-speed.md](docs/design/str-list-speed.md) |

## Titles inside a section

| Title | File |
|---|---|
| Build profiles | [docs/build.md](docs/build.md) |
| Timings | [docs/build.md](docs/build.md) |
| Import cycles | [docs/modules.md](docs/modules.md) |
| Module variables | [docs/modules.md](docs/modules.md) |
| Threads and jobs | [docs/memory.md](docs/memory.md) |
| Protocols, NamedTuple, TypedDict, Literal | [docs/types.md](docs/types.md) |
| Overloads | [docs/types.md](docs/types.md) |
| Dict views | [docs/builtins.md](docs/builtins.md) |
| Interrupt checks | [docs/design/exceptions.md](docs/design/exceptions.md) |
