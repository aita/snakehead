# The Snakehead compiler (OCaml)

The compiler of the specification (`SPEC.md`): Python, with or without type hints, to a header and a source per Python module (or, with `--modules`, one
C++20 module per module), against the runtime in `runtime/`. Experimental, like the rest of
this directory.

This file is the index: each section is a file under `docs/`. A reference such as
`COMPILER.md, "Unions"` names a section of the table below.

## Using the compiler

| Section | File |
|---|---|
| Building and running | [docs/usage.md](docs/usage.md) |
| The formatter | [docs/usage.md](docs/usage.md) |
| The header form (the default) | [docs/build.md](docs/build.md) |
| Build speed: the header form by default | [docs/build.md](docs/build.md) |
| The build cache | [docs/build.md](docs/build.md) |
| Programs of several modules | [docs/modules.md](docs/modules.md) |
| Standard modules | [docs/stdlib.md](docs/stdlib.md) |
| Porting a module of CPython's Lib | [docs/stdlib-port.md](docs/stdlib-port.md) |
| Writing a host | [docs/hosts.md](docs/hosts.md) |
| The host API and the project file | [docs/hosts.md](docs/hosts.md) |
| snakehead.ffi | [docs/hosts.md](docs/hosts.md) |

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
| Warnings | [docs/differences.md](docs/differences.md) |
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
note and the sections above disagree about what is built, the sections above are right.

| Section | File |
|---|---|
| Exceptions (planned) | [docs/design/exceptions.md](docs/design/exceptions.md) |
| Integers (planned) | [docs/design/integers.md](docs/design/integers.md) |
| Relations between values: the prover behind index checks, ranges and claims (built on its branch) | [docs/design/relations.md](docs/design/relations.md) |
| Integers: where the work stands | [docs/design/integers-status.md](docs/design/integers-status.md) |
| Build speed (planned) | [docs/design/build-speed.md](docs/design/build-speed.md) |
| Threads: collecting the shared heap while they run | [docs/design/threads-gc.md](docs/design/threads-gc.md) |
| Standard modules over C libraries (zlib, sqlite3) | [docs/design/native-libs.md](docs/design/native-libs.md) |
| Threads: an owner for shared objects (proposed) | [docs/design/threads-owner.md](docs/design/threads-owner.md) |
| Self-hosting: a pilot with the C++ printer (built, `selfhost/`) | [docs/design/self-hosting.md](docs/design/self-hosting.md) |
| Self-hosting: porting the VM's generator (planned) | [docs/design/self-hosting-vm.md](docs/design/self-hosting-vm.md) |
| Self-hosting: porting the checker | [docs/design/self-hosting-checker.md](docs/design/self-hosting-checker.md) |
| Self-hosting: the files a part of the checker is tested with | [docs/design/checker-replay.md](docs/design/checker-replay.md) |
| The recursion limit and the native stack | [docs/design/recursion-limit.md](docs/design/recursion-limit.md) |
| The performance budget: what each mechanism costs against C++, and what could go | [docs/design/performance-budget.md](docs/design/performance-budget.md) |
| Ranges of ints over the whole program (a design, for 0.4) | [docs/design/program-ranges.md](docs/design/program-ranges.md) |
| Microcontrollers: FreeRTOS, mini collector, register VM, tethered REPL (prototype built) | [docs/design/microcontroller.md](docs/design/microcontroller.md) |
| The size of `int` as an option: `--int big`, `native`, `64`, `32` | [docs/design/int-size.md](docs/design/int-size.md) |
| Large displays of literals as constant tables, not temporaries in one frame | [docs/design/displays.md](docs/design/displays.md) |
| Game consoles without an operating system: Game Boy Advance, PlayStation (experiment) | [docs/design/consoles.md](docs/design/consoles.md) |
| Decorators | [docs/design/decorators.md](docs/design/decorators.md) |
| `snakehead.log`: a log library, and `logging` over it (its first step built) | [docs/design/log.md](docs/design/log.md) |
| The host API: containers, operators, parameters (built, 0.3) | [docs/design/host-api.md](docs/design/host-api.md) |
| A baseline JIT for the register VM (experiment) | [docs/design/jit.md](docs/design/jit.md) |
| Dynamic code: types where the program gives them (the operations built; the types decided) | [docs/design/dynamic-speed.md](docs/design/dynamic-speed.md) |
| A moving mini collector: mostly-copying compaction (planned) | [docs/design/moving_gc.md](docs/design/moving_gc.md) |
| The runtime's core in mini-C++: its first parts (big integers, Unicode, str and bytes, the texts of numbers, hash()), conventions and measurements | [docs/design/c-core.md](docs/design/c-core.md) |
| The runtime's output without stdio (proposed) | [docs/design/output.md](docs/design/output.md) |
| The tables of dict and set in the core (proposed) | [docs/design/core-tables.md](docs/design/core-tables.md) |
| MIR ahead of the plan: a report (experiment) | [docs/design/backend-experiment.md](docs/design/backend-experiment.md) |
| Programs where speed is the point: spans, unchecked code, parallel loops, SIMD, GPU kernels (proposed) | [docs/design/performance.md](docs/design/performance.md) |
| `Span` and the writable `memoryview`, and `mmap`: files and arrays in place (`memoryview` and `mmap` are built, `Span` is proposed) | [docs/design/span.md](docs/design/span.md) |
| The extent of mini-C++: program and system profiles (the runtime's core in it: decided; the rest proposed) | [docs/design/mini-cpp.md](docs/design/mini-cpp.md) |
| The module `re`: its sources, its engine, its types | [docs/design/re.md](docs/design/re.md) |
| `utf8_view`: a str read as its UTF-8 bytes; measured with `json` and `re` (nothing built; recommended: not now) | [docs/design/utf8-view.md](docs/design/utf8-view.md) |
| `memoryview`, and a str's UTF-8 as one: an earlier proposal with a trial | [docs/design/memoryview.md](docs/design/memoryview.md) |
| The runtime's output without stdio (proposed) | [docs/design/output.md](docs/design/output.md) |
| Loading libraries while a program runs: C libraries, bytecode modules, development DLLs | [docs/design/loading.md](docs/design/loading.md) |
| The kinds of build (native, bytecode, bundle, wasm) and their packing (.AppImage, .app) | [docs/design/build-kinds.md](docs/design/build-kinds.md) |
| The REPL on a desktop: sessions, editing, completion, files, speed | [docs/design/repl.md](docs/design/repl.md) |
| The HIR as JSON: the format for tools in other languages | [docs/design/hir-json.md](docs/design/hir-json.md) |
| Files and the operating system (planned for 0.3) | [docs/design/files.md](docs/design/files.md) |
| subprocess (POSIX built, Windows later) | [docs/design/subprocess.md](docs/design/subprocess.md) |
| Rewrites of the HIR: the stage, `simplify`, `fuse`, `concat` and `probe` (built), what they gain, what comes next | [docs/design/hir-opt.md](docs/design/hir-opt.md) |
| `snakehead.types`: which ready-made types, and what of Rust's traits (decided; `Ordered` built) | [docs/design/types-module.md](docs/design/types-module.md) |
| Protocols of special methods as bounds of type parameters (`Ordered` for classes built, the rest a proposal) | [docs/design/operator-protocols.md](docs/design/operator-protocols.md) |
| Contracts on functions and classes, proven by the compiler (notation and prover decided; not built) | [docs/design/contracts.md](docs/design/contracts.md) |
| Records: C-like structs written in Python alone, views and arrays of them (proposed for 0.4; not built) | [docs/design/records.md](docs/design/records.md) |
| Compile-time decorators and bases, hints that combine, a mypy plugin (proposed for 0.4; not built) | [docs/design/comptime.md](docs/design/comptime.md) |
| array.array: the element's width at run time, its speed, and a width in the type (later) | [docs/design/array.md](docs/design/array.md) |
| snakehead.ffi in the register VM: what it would take (on paper) | [docs/design/ffi.md](docs/design/ffi.md) |

## Titles inside a section

| Title | File |
|---|---|
| Build profiles | [docs/usage.md](docs/usage.md) |
| Timings (`--timings`) | [docs/build.md](docs/build.md) |
| Module variables | [docs/modules.md](docs/modules.md) |
| Threads and jobs | [docs/memory.md](docs/memory.md) |
| Protocols, NamedTuple, TypedDict, Literal, Overloads | [docs/types.md](docs/types.md) |
| Dict views | [docs/builtins.md](docs/builtins.md) |
| Interrupt checks | [docs/design/exceptions.md](docs/design/exceptions.md) |
