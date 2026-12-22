# Backends beyond C++ (planned)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note, not a description of what is built: nothing below is implemented. It plans how
Snakehead gains backends that need no C++ compiler, so that the compiler, once it is written in
Snakehead (self-hosting, a separate piece of work), can be built and bootstrapped without one;
and how the native backend among them earns its place by what it gives besides optimisation,
works with a JIT, and serves other compilers too, GPUs and CPUs that LLVM serves badly among its
targets, with a C compiler of the project's own. The steps are named by track: L (the IRs), W
(WebAssembly), N (native), J (JIT), B (the backend as a library), X (what sets it apart:
readability, extensions, plugins, unusual CPUs), G (GPUs), C (the C compiler), P (mini-C++), R
(the runtime); the decisions are D1 to D16, the questions Q1 to Q24, decided on 2026-12-20 and
2026-12-22 but Q13, which is the kernel design's, and Q24, on hold.

Several of these subjects were decided earlier, in other design work; the next section lists what
this note follows. Where this note and those decisions disagree, the decisions are right.

No number in this note is measured: the sizes and speeds are estimates from comparable projects,
to be replaced by measurements as the steps are built.

## Decisions this note follows

| Design | What was decided | What it means here |
|---|---|---|
| the self-hosting plan | S1 to S3: self-hosting is wanted; the OCaml compiler stays for a while (S2) and is the reference while both exist; the way in is the HIR written as JSON, the back end ported first (S3). **New back ends are written in Snakehead against the HIR JSON**; its schema is generated from `hir.ml`'s types, carries the analyses' results and a version, and is where the HIR is made neutral (no C++ names). Once self-hosted, the compiler is a library and kernels can be built at run time | Every backend of this note is written in Snakehead and reads the HIR JSON (D1, D2); there is no new IR inside the OCaml compiler, and the C++ backend is not rewritten |
| the multiple-backends plan | C++ stays the main backend and runtime; a C backend as the main one stays off. Compatibility per backend: C++ and the VM keep CPython's, the others follow their own characteristics, with a differences table each. `snakehead.target` (`BACKEND`, `HAS_BIGINT`, `INT_BITS`). Order after 0.2: Cython, containers in Snakehead (the containers-in-Snakehead plan), JS, C#, Lua. A native AOT backend for development builds was ranked lower (Cranelift or LLVM IR, only if build speed demanded it) | This note's native backend is a new direction (owner, 2026-12-20, below), not the one the multiple-backends plan ranked; its place in the multiple-backends plan's order is open (Q18). `wasm` and `native` join `snakehead.target`'s `BACKEND` |
| the kernel design | K1 to K5: no exceptions in a kernel; one `@kernel` with `fp=` and `unroll=`, and a build option for whole modules; vectors and matrices are value classes of the support package; shader inputs are `Uniform[T]`, `Attribute[T]`, `Varying[T]` (`Annotated` aliases); `f32`/`f64` keep their type and follow IEEE, under CPython too; GPU columns stay on the device, device memory is a counted resource; outputs in order: C++ without the runtime, GLSL ES 3.0, then CUDA. SPIR-V and graphics stages are proposed (2026-12-09), not decided | The GPU section follows the kernel design and adds only what MIR gives (GPUs) |
| the VM design, the JIT design | The register VM is the dynamic side (V1 to V3); its JIT traces the VM's bytecode; the JIT's LIR has an agreed shape (SSA with block arguments, no undefined behaviour, `ref` and `rawptr`, raise edges, `safepoint`, `guard`/`deopt`), its semantics in Rocq, and a pseudo-assembly below it; subset assemblers for x86-64, AArch64 and RISC-V exist in Snakehead (a draft, `snakehead.jit.asm`). Whether a machine-level IR sits below the LIR is open there | MIR is proposed as that machine-level IR, shared by the JIT and the AOT backends, and the native backend reuses the JIT design's assemblers (Q19) |
| the bare-metal design | M1: 32-bit microcontrollers first with the full runtime, 8-bit AVR later through a profile without the collector; on boards the C++ output is kept, since every board ships a C/C++ toolchain. | Boards are served by the C++ backend; the sample targets here are another thing ("The sample target: AVR") |
| the owner, 2026-12-20 | WebAssembly written directly, first; a native backend whose worth is not optimisation; a JIT; usable by other compilers; readable, extensible, backends as plugins; one sample of the CPUs LLVM serves badly, AVR (D15); GPUs as the kernel design decided; a C compiler; ~~the runtime stays C++~~ (D13, revised the same day: its core in C and Python, with no libstdc++ outside the C++ backend); one IR stack shared with the VM's JIT (D14); the open questions as proposed, the names to be chosen later after a part of the snakehead fish (Q1) | this note |
| the owner, 2026-12-20 (the release plan) | Self-hosting before any new backend. 0.3: threads on the shared heap (every thread stops at the safe points, its frames traced from the shadow stack that 0.2 brings for collection while compiled code runs), a fuller standard library, Snakehead code shipped as shared libraries; the runtime's C core begins (D13). 0.4: self-hosting; **the OCaml compiler is kept for good as the reference compiler**, with no freeze: language features go into both, optimisations need not, and a differential test compares the two. 0.5: MIR and WebAssembly first, then Cython | "The order of the work" follows it; the C++-free bootstrap (goal 1) stays a goal, which is why the runtime's core is C (D13) |

## Goals

1. **Bootstrap without a C++ compiler.** A checked-in seed, `compiler.wasm`, run by a WebAssembly
   engine, builds the compiler; the runtime's core is C (D13), built by the project's own C
   compiler or shipped prebuilt (R1), so no C++ compiler is needed on that path. (Zig bootstraps the same way.)
2. **WebAssembly first.** The first backend besides C++ writes `.wasm` directly, without
   Emscripten.
3. **A native backend that is not about optimisation.** It loses to the C++ backend on the
   speed of the code; it wins on build speed, replacing code in a running program, debugging in
   Python's terms, instrumentation and needing no toolchain.
4. **A JIT.** The native backend writes into memory as well as into object files: hot reload of
   compiled code, typed modules compiled at import under CPython, a REPL.
5. **Other compilers.** The IR the backends read (MIR) is language-neutral, specified, versioned
   and usable from any compiler: as text, as a C API and as a Python API.
6. **Easy to read, extend and target.** Backends are plugins, the project's own included; a new
   CPU, including those LLVM serves badly, takes a short target description.
7. **GPUs.** the kernel design's kernels; MIR adds a SPIR-V output if the kernel design takes it.
8. **A C compiler.** A C front end on the same backends: C everywhere they go, with no outside
   toolchain.

The C++ backend stays: it is the optimising backend and the readable C++20 the project promises.

## What the design starts from

What Snakehead already is decides most of this note:

| Property | Where | What it gives the new backends |
|---|---|---|
| The collector never scans the stack; it runs only at idle points (script depth 0) | `docs/memory.md`, "The collector" | No stack maps, no safepoints, no register-allocator constraints from the GC. WebAssembly, whose stack nobody can scan, fits as is. Code can be replaced at the same idle points without on-stack replacement (J1) |
| Errors are tested after the call that may raise (`SNK_CHECK`) | `docs/design/exceptions.md` | Plain branches: no unwind tables, no WebAssembly exception handling, once the runtime's own `setjmp`/`longjmp` are gone (R0) |
| Generators are state machines (`switch` over states) | `docs/concurrency.md`, "Generators" | No coroutines, no stack switching: a function and a struct |
| Static types, every generic instance known | `docs/types.md`, "Generics" | Monomorphisation in the compiler; plain AOT, no runtime dispatch machinery |
| Stores into the heap are shaded explicitly (`snakehead::shaded`) | `docs/memory.md` | The write barrier is a visible call or a few inlined instructions |

What stands in the way:

| Obstacle | Where | Answer |
|---|---|---|
| The lowering goes from the HIR straight to the C++ tree; the HIR still carries C++ names; `semantic/cpp_shape.ml` makes the restrictions depend on how C++ is written | `compiler/lib/lower/`, `compiler/lib/semantic/cpp_shape.ml` | L1: the HIR JSON of the self-hosting plan, made neutral; the new backends read it, and their restrictions are their own (each backend's differences table, the multiple-backends plan). The C++ backend is left as it is |
| The runtime is about 30,000 lines of C++ whose containers and generators are templates (`core.hpp`, `dict.hpp`, `builtins.hpp`, `Generator<Y, S, R>`): the C++ compiler instantiates them | `runtime/include/snakehead/` | R1: a type-erased C ABI, the runtime shipped prebuilt; R2: containers in Snakehead (the containers-in-Snakehead plan). The runtime stays C++ (D13) |
| The runtime still jumps (`std::longjmp` in `errors.cpp`); the wasm build needs `-sSUPPORT_LONGJMP=wasm` | `runtime/src/errors.cpp`, `compiler/lib/driver/toolchain.ml` | R0: finish the conversion to tested errors (exceptions C3) |
| Hosts bind as C++ (a host given as a C++ module) | `docs/hosts.md` | C++ hosts stay with the C++ backend; the new backends call hosts through the C ABI (`host.h`, `snakehead.ffi`) |
| The wasm build's error reports read V8's stack and Emscripten's DWARF | `compiler/lib/driver/wasm.ml` | W3: the backend writes its own offset-to-line table |

## The architecture

```
Python source
  → syntax, semantic (checker, effects, escapes, levels) → HIR           OCaml, as today
      → lower, cpp → C++20                                                the C++ backend, as today
      → HIR JSON (the self-hosting plan: generated schema, analyses included, neutral)
  ─────────────────────────────────── written in Snakehead from here ───────────────────
  HIR JSON → the JIT's LIR (the JIT design: object level: ref, raise edges, barriers;
                            safepoints and guards only for the VM's JIT)
           → kernel outputs printed from the HIR (the kernel design: GLSL ES, CUDA, C++ without the runtime)
  LIR → MIR   machine level, language-neutral SSA: machine types, monomorphised, layouts
C source → preprocessor, C front end ──→ MIR                               (C)
other front ends ─────────────────────→ MIR (text, binary, C or Python API) (B)
  MIR → interpreter (reference semantics, tests, checking C)
      → WebAssembly (module, or in memory for the browser)
      → pseudo-assembly (the JIT design, Rocq) → the JIT design's assemblers → object file | image | memory (JIT)
      → SPIR-V, WGSL (GPUs, logical addressing)
      → C (the portable backend)
      → plugin targets (AVR, the sample; others' own)
```

**Where MIR sits.** The C++ backend keeps its own path inside the OCaml compiler (S2), unchanged.
The new backends start from the HIR JSON (the self-hosting plan) and lower through the JIT's LIR (the JIT design): the VM's
JIT and the AOT backends share the whole stack below it (D14). MIR is the machine-level IR below the
LIR that the JIT design left open, and the only one other front ends see. LIR to MIR is Snakehead's own step
(monomorphisation, layouts, runtime calls); MIR knows nothing of Python.

### Decisions

- **D1. The new backends start from the HIR JSON (the self-hosting plan), and the C++ backend is left alone.** The
  export comes first (the self-hosting plan's stage 1, made neutral as the kernel design's point 8 asks); `cpp_shape.ml` and the
  restrictions stay the C++ backend's; each new backend states what it does not support in its
  differences table (the multiple-backends plan).
- **D2. Written in Snakehead, and MIR is language-neutral** (the self-hosting plan's decision for new back ends).
  MIR and the backends are a package of their own (`backend/`, name open: Q1) that imports nothing
  of Snakehead's front end or lowering; a CI check enforces it. Snakehead-specific needs enter MIR
  only as extensions (below).
- **D3. Linear memory and Snakehead's collector on WebAssembly, not WasmGC.** One runtime and one
  collector for every target; finalizers and the collector's other rules stay the same as native.
- **D4. wasm32 first.** The pointer size is a parameter of LIR to MIR, never a constant; memory64
  later if a program needs it.
- **D5. Errors are branches everywhere.** No backend emits unwind tables or WebAssembly exception
  handling for Snakehead's code. Unwinding stays an extension for other languages (B4).
- **D6. The interpreter is the reference.** MIR's meaning is the interpreter's; every backend is
  tested against it.
- **D7. The native backend's default is the development mode** (below): what it is for is
  builds, reloads and debugging; the release mode is the same backend with direct calls and more
  passes, and the C++ backend stays the choice for the fastest code.
- **D8. Readable, extensible and easy to target come before optimisation** ("What sets it
  apart"): a change that makes code faster at the cost of a new target's work is refused.
- **D9. MIR assumes neither 8-bit addressable bytes nor one address space** ("CPUs that LLVM
  serves badly").
- **D10. Every backend is a plugin**, the project's own included: WebAssembly, x86-64 and MIR to C
  use only the public backend API ("Backends as plugins"), so the API is proved by them.

- **D11. MIR has a logical addressing mode from the start.** Typed aggregates and access chains are
  in the core, and a target says whether raw pointer arithmetic is allowed; GPUs ("GPUs") forbid
  it, and adding it after B1 would redesign MIR.
- **D12. The project's front ends are Snakehead and C, plus mini-C++; no C++ in general.** C++'s
  front end is too large for what it would give; C++ code meets these backends through the C ABI.
  Mini-C++, the closed language of the C++ backend's output, is the one exception (owner,
  2026-12-22; D16).
- **D13. The runtime's core is C and Python; generated code stays C++** (owner, 2026-12-20;
  Q16, revising the same day's "the runtime stays C++"). The runtime has three layers:
  - **RC1. A core in C** (C11; no C++ standard library, exceptions or RTTI): the collector with
    its safe points, the object header, descriptors and type registry, the pending exception
    and fatal errors, interrupts and per-thread state, the release queue, the jobs' heaps, the
    ffi loader, Unicode tables, `str`/`bytes` primitives, the inner big-integer primitives,
    output and reports. Its boundary is the C ABI alone (plain functions and plain structs),
    so the only ABI the runtime asks anyone to keep is C's.
  - **RC2. The rest in Python**, Snakehead's low-level subset: containers, the methods of `str`
    and `bytes`, the builtins' logic, formatting, the big-integer slow path. Every backend
    compiles it itself.
  - **RC3. A thin, header-only C++ layer** for the C++ backend alone: `gc::Ref<T>`,
    `Generator<Y, S, R>`, the containers' templates, over RC1. Only this layer may use the C++
    standard library; generated C++ changes little.
  - **RC4. No libstdc++ outside the C++ backend**: the outputs of WebAssembly, native, C and MIR
    are checked in CI to link without the C++ standard library and to hold no C++ symbol.
  - Why C and not C++ without its standard library: C++ code still needs parts of the C++ ABI
    runtime (`operator new`, static-local guards, `__cxa_pure_virtual`) and a C++ compiler to
    build, which would stop goal 1 at the runtime. With a C core, the C compiler (C) and MIR's C
    backend build the whole runtime.
  - When: 0.3 writes in C the parts it rebuilds anyway (the collector and its safe points,
    threads, interrupts, jobs, the ffi loader, the type registry) and splits the layers; 0.4
    leaves the runtime alone; 0.5 moves the rest to C or Python and adds RC4 before MIR's
    backends need them.
- **D14. One IR stack for the VM's JIT and the AOT backends** (owner, 2026-12-20: shared unless
  separating has a merit; Q19). HIR JSON → LIR (the JIT design's shape) → MIR → pseudo-assembly (the JIT design, Rocq)
  → the JIT design's assemblers, for the tracing tier of the VM's JIT and for every AOT backend alike. The
  merits separating could have were weighed and none outweighs sharing:
  - *JIT compile time.* The first tier (copy-and-patch, the multiple-backends plan) does not use this stack; the tracing
    tier goes through MIR, and if a measurement shows MIR's step past the tier's budget, a direct
    LIR-to-pseudo-assembly lowering is added inside the same stack, not a second one.
  - *MIR's stability promise (B) against the JIT's changing needs.* Instructions only the JIT uses
    (guards and deopt, safepoint stack maps) are extensions outside MIR's stable specification.
  - *AOT does not need safepoints or guards.* They are LIR instructions the AOT lowering never
    emits.

  What sharing gives: one set of passes, one interpreter, one set of assemblers, and the JIT design's Rocq
  work (the LIR's semantics, the pseudo-assembly, register allocation checked by a validator)
  covering the AOT backends too.
- **D15. One sample target: AVR** (owner, 2026-12-20; Q9). No other unusual CPU is a sample.
- **D16. The project compiles mini-C++** (owner, 2026-12-22): the C++ backend's output, made a
  closed, typed language ("Mini-C++"). In order of purpose: a checking reference for testing (an
  interpreter first), builds with no outside C++ compiler, the collector as a build option, and
  translation to C.
## MIR

A sketch, to be settled in its own specification (B1).

- **Types:** `i8 i16 i32 i64 f16 f32 f64 ptr<space>`, vectors (`v4f32`) and opaque handles
  (`image`, `sampler`, for GPUs). A target's data layout says each address space's pointer size
  and the address unit (not always an 8-bit byte; "CPUs that LLVM serves badly"). Aggregates live
  in memory (stack slots, globals, the heap), described by **typed layouts** (structs, arrays) so
  that an address can be an access chain (field 2 of element `%i`) as well as a byte offset: GPUs
  allow no other kind ("GPUs", D11). A signature can name an aggregate by value for the C ABI (B4).
- **Functions:** blocks with block parameters (SSA without phi nodes), a linkage and visibility,
  a calling convention (`c`, `fast` (the backend's own), `wasm`), attributes (`patchable`,
  `noinline`, `cold`).
- **Instructions:** integer and float arithmetic; integer add, subtract and multiply that also
  give the overflow flag (the tagged word of `docs/design/integers.md`); comparisons; conversions
  (extend, truncate, saturating float to int, bit casts); `load` and `store` with type and
  alignment; stack slots; `br`, `brif`, `switch` (a generator's states become a jump table), `ret`,
  `unreachable`, `trap`; `call`, `call_indirect`; `memcpy`, `memset`. Later: atomics with orders,
  thread-locals, tail calls, SIMD.
- **Extensions:** named intrinsics with a stated meaning and a default lowering to a call, so a
  backend that does not know one still compiles it. Snakehead uses `gc.shade` (the write
  barrier). Others need `eh.*` (landing-pad unwinding) and `gc.statepoint` (stack maps); Snakehead
  uses neither.
- **Formats:** text (`.mir`), a binary form (LEB128 numbers, like WebAssembly: Q6) and the
  in-memory form the builder API makes. Text and binary convert both ways without loss.

```
fn $sum_to(i64 %n) -> i64 fast {
@entry:
    br @loop(0, 0)
@loop(i64 %i, i64 %acc):
    %done = icmp sge %i, %n
    brif %done, @exit(%acc), @body
@body:
    %acc2, %ovf = add.ovf %acc, %i
    brif %ovf, @overflow, @next
@next:
    %i2 = add %i, 1
    br @loop(%i2, %acc2)
@overflow:
    %r = call $snk_int_add_big(%acc, %i)      ; the runtime's slow path
    ret %r
@exit(i64 %r2):
    ret %r2
}
```

## The runtime

| Step | What | Who needs a C++ compiler |
|---|---|---|
| **R0** | No `setjmp`/`longjmp`: every error of the runtime is a tested return (exceptions C3) | everyone, as today |
| **R1** | The core in C behind a C ABI (RC1): what is a template today is type-erased there (a list or dict takes its element's size, hash, equality and trace functions; a generator's step is a function pointer); the C++ backend keeps its templates on top (RC3). The core is built once per target and shipped: `runtime.wasm`, `libsnakehead.a` / `.lib`, and as a shared library | no one: the C compiler (C) or any C compiler builds it |
| **R2** | Containers, `str` and the rest written in Snakehead (RC2), compiled by every backend; no libstdc++ outside the C++ backend (RC4) | no one |

The collector's contract is the one Snakehead 0.2 sets and 0.3 extends to threads: compiled
frames keep their references in a shadow stack, the collector runs at safe points of generated
code, and every thread stops at them in 0.3. The collector stays exact (no conservative scan of a
stack), which every backend here keeps: a backend writes the same shadow frames, or exact stack
maps where it owns the frame layout (the native backend and the JIT). For bare metal the runtime's own
port layer and split collector are the bare-metal design's and the split collector's work.

## WebAssembly first (W)

| Step | What |
|---|---|
| **W0** | L1 (the HIR JSON export, the self-hosting plan's stage 1), R0, R1 for what the corpus uses; HIR JSON to LIR to MIR in Snakehead; MIR's verifier and interpreter (B1) |
| **W1** | The module writer (types, imports, functions, memory, globals, data, elements, the name section); MIR's control flow to WebAssembly's structured blocks (the "Beyond Relooper" algorithm); SSA values to locals, sharing a local between values whose lives do not overlap |
| **W2** | Two modules: the program imports `runtime.wasm`'s functions, memory and table (no `wasm-ld`). `corpus_test.py --cc wasm-direct` under node, against CPython and against the Emscripten build |
| **W3** | Error reports as today: the backend writes the table from wasm offsets to Python lines itself (no DWARF, no emsymbolizer); `tests/wasm` and `expect_test.py` pass |
| **W4** | The seed: the self-hosted compiler built to `compiler.wasm`, which builds itself, and that build builds itself again: the second and third outputs must be the same bytes. The seed is committed with its bootstrap (`wasmtime`, or `node bootstrap.mjs`). Under WASI there are no subprocesses, so the seed builds `--backend wasm` programs only; the C++ path needs a native compiler as before |
| **W5** | One module: the compiler links the runtime's object into the program itself (sections merged, indices renumbered: much smaller than a native linker) |

The seed is an addition to the self-hosting plan, not a change of it: the OCaml compiler stays the reference (S2);
the seed is for a machine with neither OCaml nor a C++ compiler. the multiple-backends plan also proposes WASI as a
profile of the C++ backend (wasi-sdk); that and this backend do not exclude each other.

Hosts in the browser are the module's imports, given by a small JavaScript loader the build
writes (in place of Emscripten's).

## The native backend (N)

### What it is for

| Strength | What | Why the C++ backend cannot |
|---|---|---|
| **Build speed** | Only the changed functions are compiled again; the aim is under a second from save to running | A C++ compiler works on whole translation units and parses headers |
| **Replacing code in a running program** | Functions are swapped without stopping the program (J1) | C++ needs a restart or a reloaded DLL, which loses the state |
| **Debugging in Python's terms** | Every local in a fixed stack slot, lines one to one with Python's, values shown as Python shows them (through the runtime's `Descriptor`) | Even at -O0 the debugger sees C++ names and temporaries |
| **Instrumentation** | Profiling, coverage, checks of the collector's barrier, record and replay: inserted by the backend, per build | In C++ it has to be written into the source |
| **No toolchain** | The compiler's one executable makes the program; no MSVC or clang to install; cross-compiling to any target; the same bytes for the same input | The C++ backend needs the user's C++ compiler |

Speed of the code: with linear-scan allocation and basic passes, an estimate of 1.5 to 3 times
the time of clang -O2's code (the range of Go's compiler and of baseline backends); not measured.

### Modes

- **Development (the default):** every call to a `patchable` function goes through its slot in an
  indirection table; no inlining across functions; locals kept in their slots; full line tables.
- **Release:** direct calls, inlining, more passes. The C++ backend remains faster.

### Targets, in order

1. x86-64 Windows (Win64 calling convention, COFF), linked by `lld-link` or `link.exe` (a linker
   is not a C++ compiler); the benchmarks are on Windows first.
2. x86-64 Linux (System V, ELF): CI and containers.
3. arm64 (Apple silicon, Android).
4. Its own linker, if wanted: static PE and ELF only.

The encoders are the JIT design's assemblers (x86-64, AArch64, RISC-V, written in Snakehead and checked
against GNU as and llvm-mc), and register allocation and frames go through the JIT design's pseudo-assembly,
so the JIT and this backend share the bottom half.

Sizes, estimated: MIR with its verifier and passes, 8,000 to 12,000 lines; x86-64 selection and
allocation, 6,000 to 8,000 (encoding is the JIT design's); each object format, 1,500 to 3,000; debug information
(DWARF lines, CodeView), 3,000 to 6,000, PDB left to the linker.

### Steps

| Step | What |
|---|---|
| **N1** | x86-64 Windows, AOT, development mode: integers, floats, calls, branches, runtime calls; then the whole corpus (generators, errors, closures, hosts through the C ABI). `corpus_test.py --cc native` against CPython and the C++ backend |
| **N2** | The memory sink and swapping at idle points: J1 |
| **N3** | J2, J3; migrating objects when a class's layout changes; debugger and profiler registration |
| **N4** | Optional: tiering (re-optimising hot functions with a profile) |

## The JIT (J)

| Form | What | For |
|---|---|---|
| **J1. Hot reload in the process** | The compiler, linked into the program, compiles the changed functions into memory and swaps their slots at an idle point | a host's live editing (a game engine's watch mode) for compiled code |
| **J2. Under CPython** | A typed module compiled to native code at import and called from CPython (as numba does), through the host API and `snakehead.ffi` | The same `.py`, faster under CPython, with no C++ toolchain |
| **J3. REPL and eval** | Run on the VM (the VM design's V3; with the front end in Snakehead, the self-hosting plan's stage 5); this backend gives them a compiled tier | Debug consoles, tuning scripts, MODs |

The VM's own JIT (the VM design, the JIT design) traces dynamic code; it and this backend share the LIR, MIR, the
pseudo-assembly and the assemblers (D14).

**Decided (owner, 2026-12-20): the VM's second tier is MIR's native backend, not Cranelift** (Q20). the VM design recommended
Cranelift before the shared stack was agreed. With D14:

| | MIR's native backend | Cranelift |
|---|---|---|
| Exists | not yet (N1 builds it for AOT anyway) | yes, mature |
| Code quality | below Cranelift at first (linear scan, few passes) | good at low compile cost |
| the JIT design's Rocq work (LIR, pseudo-assembly, the register allocation validator) | covers the tier | stops at Cranelift's input: the tier's code generation is outside the proofs |
| Guards, deopt, side exits, patching bridges | in the shared stack, with the frame state mapped at the pseudo-assembly level as the JIT design agreed | through Cranelift's own mechanisms, mapped back by a shim |
| Toolchain | Snakehead only | a Rust toolchain in desktop VM builds and a Rust shim (no official C API) |
| Targets | every target of the stack, WebAssembly included | x86-64, AArch64, RISC-V, s390x |
| Maintained backends | one, for AOT and JIT | two: MIR's for AOT, Cranelift for the JIT |

Cranelift stays the fallback, taken only if, when the second tier starts, MIR's native backend is
not ready, or a measurement on the VM's benchmarks shows a gap in code quality that matters to a
program (the threshold set when the tier starts). J2 is not the VM design's CPython bridge (on hold until the
VM exists): it calls compiled code from CPython, not CPython from compiled code.

### Tiers, and one loader (owner, 2026-12-20)

**The VM's tiers:**

| Tier | How it makes code | Where |
|---|---|---|
| 0. Interpreter | the VM | everywhere |
| 1. **Baseline: copy-and-patch** | stencils, one per VM instruction (and per helper), compiled from C by clang when the VM is built, shipped per target; at run time copied into the code cache and their holes (constants, jump targets, operands) patched | wherever native code may be made at run time (not iOS, consoles or the browser) |
| 2. **Optimising** | a trace → LIR → MIR → **a selected backend**: MIR's native backend by default, Cranelift as the fallback (Q20), or a plugin backend (X) | the same |

**The optimising tier never goes through a C or C++ compiler.** A stencil's holes are relocations against
marker symbols, as CPython 3.13's JIT makes them, so patching is the loader's relocation code. Clang is
needed only by whoever builds the stencils; MIR's own backend may later write them, which keeps goal 1.

**The external compiler: live recompilation in development.**
- The program is compiled ahead of time by the C++ backend, as usual.
- While it is changed from the REPL, modules (existing ones and the ones being written) are
  compiled again at run time: the C++ backend, then the project's C++ toolchain with `-c`.
- The object file is **placed by the in-process loader** into the code cache, not loaded as a
  `.so`/`.dll`.
- This is development only: a shipped product contains no compiler.

**One loader** places every relocatable blob: the native backend's objects, the stencils, and
the external compiler's objects.
- It applies the relocations of x86-64 and AArch64 in ELF, COFF and Mach-O, with stubs for far
  calls.
- It resolves COMDAT and weak symbols to the executable's own instances, through a symbol table
  made when the executable is built.
- It resolves TLS relocations against the runtime's thread-local block.
- It registers unwind information (`.eh_frame`, `.pdata`/`.xdata`; required on Windows, whose
  `longjmp` unwinds), GDB's and LLDB's JIT interface, perf maps and ETW.
- It keeps write xor execute.
- It checks the toolchain key of the VM-modules note (section 7).

**Compared with loading DLLs (the VM-modules note, section 8)**, the loader:
- needs no dynamic C runtime (that note's decision 8);
- needs no per-thread state reached through the TEB (decision 1), since the loader resolves TLS
  relocations;
- needs no exports from the executable;
- does not lock files;
- unloads when 8.4's conditions hold, which `dlclose` does not promise;
- can place code near the runtime;
- can redirect an old function's entry to a new one: 8.4's "replacing code while keeping
  state".

Decisions 2 and 3 of that note (descriptors redirected at load; public methods called
virtually) stay as they are. **Decided (owner, 2026-12-20):** the DLL path stays as a switch for debugging in
Visual Studio, which reads symbols only from a loaded module's PDB; that note's decision 8 (the dynamic C runtime)
applies to that switch only.

What the design gives J1 from the start:

1. **Sinks.** The backend writes relocatable code blobs; an object file, memory, and (for the
   browser JIT) a WebAssembly module are three sinks of the same output.
2. **Indirection slots** for `patchable` functions (development mode).
3. **Per-function dependencies.** The analyses are whole-program today (effects, escapes,
   levels). For a reload the compiler must say which functions to compile again when one
   changes: a function that was `@noraise` and now raises changes its callers' tests; built on
   `semantic/callgraph.ml`. No inlining across functions in development mode keeps this small.
4. **Versions of code tied to the collector.** A suspended generator holds the state numbers of
   the code that made it; that version of the code stays until the collector finds no generator
   of it (generators are heap objects with a `gc_type`).
5. **The systems' rules:** write xor execute pages, the instruction cache flush on arm64,
   `MAP_JIT` on macOS, `RtlAddFunctionTable` on Windows (profilers, crash dumps); GDB's and
   LLDB's JIT interface, perf's map files, ETW on Windows.

Swapping at idle points needs no on-stack replacement: no compiled frame is live there, as the
collector already relies on, and a host that runs a frame loop returns to depth 0 every frame.

Hard parts: a class whose fields changed needs its live objects migrated (the collector does not
move objects; at an idle point, new objects can be made from the old through the reflection tables
and the trace functions, and the references rewritten: Q4); platforms without a JIT (iOS,
consoles) fall back to AOT or WebAssembly; J2 needs CPython's objects at the boundary (Q5).

## The backend as a library (B)

```
front ends (Snakehead, other languages, DSLs)
        │  MIR as text, binary, C API or Python API
 ┌──────┴──────────────────────────────────────────────┐
 │ MIR core: SSA, types, memory, calls, the C ABI       │  language-neutral
 │ extensions: gc.shade, gc.statepoint, eh.*, patchable │  for the languages that use them
 │ sinks: object file | memory (JIT) | wasm | interpreter│
 └─────────────────────────────────────────────────────┘
```

### Ways in

| Way in | For | When |
|---|---|---|
| Text (`.mir`) and a command line tool | Any compiler, the way QBE is used | B1, before self-hosting |
| Binary form | Speed, build caches | B1 |
| C API (stable ABI): a builder, and the JIT | Rust, Go, OCaml, C | B3, once the backend is compiled to a `.dll` / `.so` |
| Python API | Compilers and DSLs written in Python | B3 |

The Python API is Snakehead's own advantage: a backend written in Snakehead runs unchanged under
CPython (slowly, with no dependency) and compiled as an extension module (fast).

### What other languages need in the core

| Feature | Priority | Note |
|---|---|---|
| Aggregates by value and the full C calling conventions | high | System V's classification of structs; needed for any FFI |
| Atomics with memory orders, thread-locals | high | |
| Linkage: visibility, weak, COMDAT | high | |
| Tail calls | medium | functional languages |
| General debug information (types, variables, scopes; to DWARF and CodeView) | medium | the native backend's debugging, made general |
| Variadic calls | medium | C interop |
| Unwinding (landing pads) | extension | Snakehead does not use it |
| Stack maps (statepoints) | extension | for collectors that scan stacks precisely |
| SIMD | later | |
| Inline assembly | no | |

### Keeping it right

- The interpreter is the reference (D6); the same MIR runs on the interpreter, native and
  WebAssembly, and the results are compared, for any front end's MIR. MIR is fuzzed through the
  verifier and that comparison.
- A conformance suite: `.mir` files with their expected output, published with the specification.
- MIR's specification is versioned apart from Snakehead's (which promises nothing): from 1.0 the
  text form and the C API stay backward compatible.
- MIT, as the rest; in this repository until the specification settles, then a repository and a
  package of its own.

| Step | What |
|---|---|
| **B0** | With W0: MIR designed language-neutral; `backend/` and its dune dependency rule |
| **B1** | The text form, its verifier, the interpreter, the command line tool: other compilers can start here |
| **B2** | With W1 to W3 and N1: both backends from text MIR as well |
| **B3** | After W4: the C API and the Python API; the JIT API (N2) through the C API |
| **B4** | Aggregates by value, general debug information, the extensions (unwinding, stack maps); MIR 1.0 |

What sets it apart is the next section.

## What sets it apart (X)

LLVM optimises best; MLIR is the most general; Cranelift is the JIT of Rust's world; QBE is the
smallest. This backend does not try to beat them there. It aims to be the one that is **easiest
to read, to extend and to give a new backend**, including for CPUs that LLVM serves badly or
not at all; besides AOT code, JIT code and WebAssembly from one IR, hot reload built in, a
Python API and no toolchain (above).

The targets below are goals to hold the work to, not measurements.

### Readable

- **Written in Snakehead (the self-hosting plan), so in Python's syntax, and it runs under CPython.** A reader needs
  no C++ or Rust; a contributor steps through a pass in pdb, profiles it with Python's tools,
  and changes it without a build. Compiled, the same code is the fast backend.
- **No language of its own for descriptions.** Instructions, targets and passes are Snakehead
  code, checked by the same checker and by `mypy --strict`; nothing like LLVM's TableGen, whose
  output nobody reads.
- **One pass, one file**, opening with what it requires of its input and what it guarantees of
  its output (as properties, below); a budget of about 1,000 lines a pass.
- **Text at every step.** Every pass's output prints as text MIR and parses back to the same
  thing; `--print-after=PASS`; an HTML view of a function through the pipeline (as Go's
  `ssa.html`). The output is the same bytes for the same input.
- **Reasons, not only results.** `--explain` says why: why a value was spilled, a call not
  inlined, a branch made long; in the manner of the compiler's `--escapes` and `--checks`
  reports.

### Extensible

- **One table of instructions.** Each MIR instruction is defined once: operands and types, the
  verifier's rule, its meaning (an interpreter function), its text syntax. The parser, printer,
  verifier, interpreter and builder APIs read the table; only the C API's header is generated.
- **An extension is three things:** a verifier rule, its meaning for the interpreter, and a
  default lowering into core MIR. So it runs on every backend the day it is written, and a target
  that wants it fast lowers it natively. (`gc.shade`, `eh.*`, `gc.statepoint` are extensions.)
- **Passes declare properties.** A pass states what it requires and provides (`ssa`,
  `no-extensions`, `legal-for-target`, `allocated`, ...); the pass manager orders and checks them,
  and debug builds run the verifier between passes.
- **Plugins in Python.** An outside pass, extension or target is a Snakehead module: under
  CPython it loads with no build step; compiled, it is as fast as the built-in ones.
- **Data, not class hierarchies.** A target's registers, calling conventions, data layout and
  address spaces are data; hooks are plain functions.

### Easy to give a new backend

A **ladder**, where each rung works on its own:

| Rung | What the target provides | What it gets |
|---|---|---|
| 0 | nothing | the interpreter |
| 1 | nothing | the portable backend: MIR to C, for any CPU with a C compiler; also the example backend, about 1,000 lines |
| 2 | registers, a calling convention, encodings of a **minimal set** (load, store, add, subtract, and, or, xor, shift by one, compare and branch, call, return, at the CPU's own width) | everything works: generic legalisation breaks wider and missing operations down to that set (an `i64` add becomes a carry chain of `i8` adds; multiply, divide and floats become calls into a library written in MIR), generic register allocation, frame layout, branch relaxation, object and image writers |
| 3 | patterns that select better instructions | speed, rule by rule |
| 4 | the optional features (atomics, SIMD, tail calls) in its capability manifest | front ends and the legaliser ask the manifest; what is missing is an error that says so |

- **Goal: rung 2 in 1,500 to 3,000 lines of target description.** LLVM's smallest in-tree targets
  run to the order of ten thousand lines, besides TableGen.
- **An executable target description.** Each instruction's encoding comes with its meaning, so the
  same description is also an **emulator**: a new backend is tested with no hardware and no
  outside simulator, by running its output in that emulator against the interpreter.
- **A conformance kit.** Tests are generated from the instruction table (every instruction,
  every type, edge values) and run through the differential test above; a new backend gets a
  report of what passes from its first day ("N of M operations, these fail").
- **Sinks are pluggable too:** object files, memory, and raw images (binary, Intel HEX, a
  console's ROM format) are each a small writer.

### Backends as plugins

A new backend is a package of its own, written and shipped without touching this repository,
and the backends of this repository are written the same way (D10).

- **A plugin is a Snakehead package** with a manifest and an entry point:

  ```python
  # snkbe_avr/__init__.py
  from snkbe.target import Target, Manifest

  MANIFEST = Manifest(
      name="avr",
      api=">=1.0,<2",                 # the backend API it is written against
      mir=">=1.0,<2",                 # the MIR versions it reads
      triples=["avr-atmega328p-none"],
      capabilities={"atomics": False, "float": "library", "tail_calls": False},
      sinks=["ihex", "elf"],
  )

  def target(triple: str) -> Target:
      ...                             # registers, calling convention, data layout, encodings
  ```

- **The backend API** is what a plugin may use, versioned on its own (semantic versions, apart
  from MIR's and Snakehead's): the target description types, and the generic pieces as a library:
  legalisation, register allocation, frame layout (stack or static frames), branch relaxation,
  object and image writers, debug-information writers, the emulator harness and the conformance
  kit. Nothing else is importable: a check in CI fails a backend of this repository that reaches
  past the API.
- **Finding plugins.** Under CPython: installed packages that declare the entry-point group
  `snkbe.backends` (so `pip install snkbe-avr` is all it takes), and `--backend-path DIR`. In a
  compiled compiler: a shared library exporting one C function, `snkbe_backend_v1`, that returns
  the manifest and the entry points through the C API (Q11). A project file can name the plugins
  a build needs and their versions (`snakehead.build`).
- **Checked before it runs.** The manifest is read first: a plugin whose `api` or `mir` range does
  not include the running versions, or that lacks a capability the program needs, is refused with
  a message naming the plugin, the range and the version; an error inside a plugin names the
  plugin and the pass.
- **Tools for authors:** `snkbe new-target NAME` writes a rung-2 skeleton with its emulator stub,
  its conformance configuration and a CI workflow; `snkbe conformance --target NAME` prints the
  report (operations, types, edge values that pass); `snkbe explain` and the HTML view work on a
  plugin as on a built-in backend.
- **Passes, extensions and sinks are plugins by the same mechanism** (entry-point groups
  `snkbe.passes`, `snkbe.extensions`, `snkbe.sinks`): a ROM format or a peephole pass for one CPU
  is a small package.
- **The bootstrap uses none.** The seed (`compiler.wasm`, WASI) loads no plugins; it carries the
  WebAssembly backend linked in, which is all a bootstrap needs.

### CPUs that LLVM serves badly

LLVM assumes 8-bit addressable bytes, one flat address space, many registers and a hardware stack;
targets outside that (6502, Z80, 8051, PIC, SuperH, word-addressed DSPs, FPGA soft cores and
home-made CPUs) are absent, experimental or kept as forks (llvm-mos for the 6502). MIR makes
none of those assumptions:

| What the CPU is like | MIR's answer |
|---|---|
| Bytes are not the address unit (word-addressed DSPs, 16-bit `char`) | The data layout names the address unit; offsets and sizes are counted in it |
| Several memories: zero page, ROM or flash (Harvard), I/O, banks | Address spaces are part of the type, `ptr<space>`, each with its own size; loads and stores name theirs |
| 8- or 16-bit, no multiply or divide, no floats | Generic legalisation to the minimal set; the rest as calls into the MIR library (soft float included) |
| An accumulator and a few special registers (6502's A, X, Y) | Register classes of one register; memory locations a target declares as registers (the zero page, as llvm-mos does) |
| A tiny hardware stack (6502: 256 bytes) | Static frames: a function that cannot recurse gets its frame at a fixed address (the "compiled stack" of cc65, SDCC and XC8); a software stack for the rest. Snakehead's front end already knows which functions are recursive (`Effects.recursive`) |
| Code in banks, overlays | Functions placed per bank by the memory map; far calls through trampolines the backend makes |
| Size matters more than speed | Size is the default cost on such targets; relaxation picks the short forms |
| An odd output (cartridge ROM, raw image) | A sink of its own (above) |

Snakehead's own programs on such CPUs need a **freestanding profile**: no collector, no heap,
`@noalloc` and `@noraise` everywhere, the fixed-width types, objects in frames by escape analysis
(Q10; the bare-metal design's stage 2 and its open point 6). On the AVR sample this is the profile its Snakehead
demonstration uses. Other front ends (a small C-like language, a DSL) need
nothing of the kind.

### The sample target: AVR

Unusual CPUs are represented by **one sample, AVR** (owner, 2026-12-20; D15), not supported as
targets: a plugin kept in `examples/targets/avr/`, built and tested in CI against its emulator, with
no promise beyond that. Boards that ship a toolchain are the bare-metal design's and use the C++ backend; the sample
is about the backend, not about supporting a board.

| | |
|---|---|
| CPU | ATmega328P (Arduino Uno R3, Nano) |
| What it proves | 8-bit legalisation (an `i32` add as a carry chain of four); **Harvard memory as address spaces** (flash read by its own instructions, `PROGMEM`); size before speed; a plugin written only against the backend API (D10); the guide "a backend in a week" written from it |
| Why AVR | the two things MIR adds for small CPUs, without the register starvation of a 6502 (32 registers keep allocation ordinary); cheap hardware; the bare-metal design's 8-bit plan (stage 2) runs there with no avr-gcc; LLVM's AVR backend exists but is little used (the bare-metal design), so the output can be compared with avr-gcc's and LLVM's |
| Output | Intel HEX, ELF |
| Tests | its emulator, made from its description; simavr; an ATmega328P board by hand |
| Demonstration | one program in each front end (Snakehead in the 8-bit profile, and C) that blinks and prints on the emulator and a board |

The rest of "CPUs that LLVM serves badly" (static frames, memory locations as registers, banks,
other address units) stays in MIR's design so that an outside plugin can use it; no sample of the
project's proves it.

### Candidates for a second sample

Kept as candidates (owner, 2026-12-20); none is taken for now (Q22: AVR alone, revisited after X5): CPUs in production today, each proving something AVR
does not. A CPU that GCC supports is easier to test: the same C program built by GCC and by this
backend, run on the same simulator, gives a differential test, and many GCC targets have a
simulator inside GDB (`sim/`), so CI needs no hardware.

| CPU | GCC | LLVM | What it proves beyond AVR | Tests |
|---|---|---|---|---|
| **Renesas RL78** (recommended) | yes | none upstream | 8-bit registers paired as 16-bit ones; register banks; **near and far pointers of different sizes** (a 20-bit space reached through a segment register), which tests `ptr<space>` with sizes per space | GDB's simulator (`sim/rl78`); evaluation boards |
| **Xtensa** (ESP32) | yes | partly upstream (Espressif moving its fork in) | **the windowed calling convention** (registers rotate at each call) | Espressif's QEMU; ESP32 boards |
| **TI PRU** (in TI Sitara: BeagleBone) | yes | none upstream | Harvard memory, **no hardware stack**, sub-registers addressed by byte | GDB's simulator (to confirm); a BeagleBone |
| 8051 family (WCH CH552, Silicon Labs EFM8, Nuvoton N76E003) | no (SDCC, Keil) | none upstream | an accumulator, **static frames** (the stack in 256 bytes of internal RAM), **many address spaces** (data, idata, xdata, code, bit) | ucsim (with SDCC); boards |
| STM8 | no (SDCC) | none upstream | an accumulator and index registers, simpler than the 8051 | ucsim; boards |
| PIC16 / PIC18 | no (XC8) | none | one working register, banked RAM, **a return stack that is not data** (static frames required) | gpsim (old) |
| WDC 65C02 (W65C02S) | no (cc65) | a fork (llvm-mos) | the zero page as registers, a 256-byte stack | the public 6502 functional test suite |
| WCH CH32V003 (RV32EC) | base ISA yes; WCH's XW extension only in WCH's GCC | base ISA yes; XW not upstream (to confirm) | **a vendor's own instruction extension added by a plugin** | boards; QEMU for the base ISA |
| TI C2000 (C28x) | no | none | **16-bit address unit** (`char` of 16 bits) | no open simulator |

The Z80 is left out: the original Z84C00 went out of production in 2024 (the eZ80 continues).

### Steps

| Step | What |
|---|---|
| **X1** | With B1: the instruction table as the one definition; text round-trip after every pass; the pass manager with properties |
| **X2** | The portable MIR-to-C backend (rung 1) and the conformance kit |
| **X3** | Generic legalisation to a minimal set and address spaces, proved on the AVR sample through rung 2, with its emulator from its description |
| **X4** | `--explain`, the HTML view, plugins under CPython; the guide "a backend in a week" written from X3 |
| **X5** | The backend API 1.0: the project's backends moved onto it (D10), the CI check that they use nothing else, loading from shared libraries, `snkbe new-target`; the AVR sample published as the first outside plugin |

## GPUs (G)

GPUs are the kernel design's: what a kernel is, its spelling, its floats and its outputs are decided there
(the table at the top). This section adds only what MIR can give those outputs, and it is a
proposal.

A host that draws through a modern GPU API (SDL_GPU, Vulkan, Direct3D 12, Metal) takes SPIR-V,
DXIL or MSL; shaders written in Snakehead for such a host need a SPIR-V output, which the kernel
design proposes (2026-12-09) and has not decided.

### What MIR adds

| Output | How, under the kernel design | What MIR would add |
|---|---|---|
| C++ without the runtime | printed from the HIR JSON (decided) | nothing |
| GLSL ES 3.0 | printed from the HIR JSON in Snakehead (decided; the first) | nothing |
| CUDA | printed (decided, after GLSL) | nothing |
| **SPIR-V** (proposed) | | a MIR sink: SPIR-V is a binary SSA form with structured control flow, typed pointers and storage classes, which MIR has for other reasons: the structuriser of WebAssembly (W1), `ptr<space>` (D9), logical addressing (D11), vectors; checked by `spirv-val`, run on lavapipe in CI with no GPU |
| WGSL (the kernel design's point 6, open) | | the same, as a text sink, beside the WebAssembly target in the browser |
| the CPU, by this note's backends | | a kernel compiled to native code or WebAssembly where no C++ compiler is (the seed's machines, J1) |

What a GPU asks of MIR is there for other reasons as well: no recursion (static frames,
`Effects.recursive`), address spaces with their layout rules (std140, std430), no pointer
arithmetic (D11), the `gpu.*` extension (built-ins, barriers, images) with its meaning in the
interpreter, and a uniformity analysis for barriers.

Running kernels at run time (the self-hosting plan's decision for after self-hosting) gets a path that needs nothing
installed: SPIR-V from MIR for the GPU, and this backend for the CPU (the self-hosting plan's open point 2 lists C++
needing a shipped compiler or a JIT).

### Steps

| Step | What |
|---|---|
| **G0** | With B0 and B1: D11, vectors, `f16`, handles and the GPU address spaces in MIR's design, so that SPIR-V needs no redesign later |
| **G1** | If SPIR-V is decided (the kernel design): the SPIR-V sink for compute kernels (`spirv-val`, lavapipe), then vertex and fragment stages |
| **G2** | WGSL, if the kernel design's point 6 takes it |

## A C compiler (C)

The project ships a C compiler: a C front end that writes MIR, so every backend and plugin target
compiles C as well. It is the first front end that is not Snakehead, and so the proof that MIR and
the backend API serve other languages (B).

### Why

- **No outside toolchain at all.** The C libraries a program uses (through `snakehead.ffi` and
  hosts) are built by the project's own compiler; with the runtime's core in C (R1, D13), it builds the runtime too, and a bootstrap
  needs only a WebAssembly engine.
- **Real headers for `snakehead.ffi`.** `compiler/lib/semantic/cdef.ml` reads cffi's cdef subset
  without a preprocessor; a full preprocessor and C front end read the library's own header
  instead, and stubs can be made from it.
- **The CPUs nobody else serves.** On the targets of "CPUs that LLVM serves badly" and on plugin
  targets, C is what their users write first; a rung-2 target gets a C compiler with it. (Boards
  that ship a C/C++ toolchain keep the C++ backend, the bare-metal design.)
- **The C ABI is tested from both sides.** Structs by value, bit-fields, variadic calls, unions
  (B4) are driven and checked by real C code.
- **Round trips for testing.** C to MIR to C (the portable backend, X2) and back, compared with the
  interpreter: three implementations checking each other.

### What sets it apart

- **A cross compiler from one executable.** It ships its own freestanding headers, and for hosted
  targets the libc headers it needs; `-target` works with nothing installed (as `zig cc` does). Its
  command line takes the usual `cc` options (`-c -o -I -D -U -g -O -std=`), so it can be a build's
  `CC`.
- **Fast to compile, not to run**, as the native backend (D7): the aim is tcc's speed of compiling,
  with the backends' code.
- **A checking interpreter for C.** Under the MIR interpreter, a C program runs with every
  undefined behaviour reported where it happens: out-of-bounds and dangling accesses,
  uninitialised reads, signed overflow, misaligned and wrongly typed accesses (what Miri does for
  Rust), with the C line and the values. A **checked build** (`--checks`) puts the cheaper of these
  into native code.
- **Errors in the style of Snakehead's**: one place, one message that says what to write instead;
  `--explain` as for the backend.
- **A Python API.** Written in Snakehead, it runs under CPython: a preprocessor and a C parser with
  types (what pycparser gives, with a real preprocessor), for tools and for cffi.

### What it covers

- **C17 first**, the parts of C23 that programs use next (`bool`, `nullptr`, `typeof`,
  `[[attributes]]`, `#embed`); no C++ but mini-C++ (D12, "Mini-C++").
- **The extensions system headers need:** of GNU C, `__attribute__` (the common ones),
  `__builtin_*` (the common ones), statement expressions, `__typeof__`; of Microsoft C,
  `__declspec`, `__int64`, the SAL annotations ignored. Inline assembly: not in the core; a target
  plugin may take it in its own syntax.
- **libc:** the platform's on Windows (UCRT), Linux (glibc, musl) and macOS through their headers;
  wasi-libc for WebAssembly, built by this compiler; a small libc in C of the project's own for
  targets with none (8-bit CPUs, GPUs have none).
- **The measure of done:** the public C test suites (c-testsuite, the GCC torture tests that need
  no extension it lacks), then programs: SQLite (one file, the usual test of a C compiler), Lua,
  the stb libraries, then SDL3 as the large one.

For scale: chibicc, a small C11 compiler that builds such programs, is about ten thousand lines;
the front end here is estimated at 15,000 to 25,000 (the preprocessor, the extensions, the
checking and the diagnostics included). Not measured.

### Steps

| Step | What |
|---|---|
| **C1** | The preprocessor and a C17 front end to MIR, freestanding, run on the interpreter; c-testsuite |
| **C2** | Hosted on Linux and Windows: system headers with the extensions, the `cc` command line, `-target`; SQLite and Lua on the native and WebAssembly backends |
| **C3** | `snakehead.ffi` and hosts from real headers; the C libraries of a project built by it |
| **C4** | The checking interpreter and checked builds |
| **C5** | The small libc; C on the AVR sample; SDL3 |

## Mini-C++ (P)

**Decided (owner, 2026-12-22; D16):** the project compiles mini-C++, the closed, typed language
the C++ backend's output is written in. It does not take C++ in general (D12).

### What mini-C++ is

The language of the C++ backend's output tree (`compiler/lib/cpp/cpp.ml`), made closed and typed.
The printed C++ stays byte-identical, and so stays as readable as today. The language has three
layers:

1. **A core close to Clight** (CompCert's structured C):
   - Types:
     - `bool` and `double`;
     - fixed-width ints, which wrap through unsigned arithmetic;
     - GC references `T*`;
     - the runtime's templates (`list<T>`, `dict<K,V>`, `str`, `Int`, `fn<Sig>`) as opaque types.
   - Statements: structured only (`if`, `while`, C-style `for`, `break`, `continue`, `return`,
     blocks).
   - Declarations:
     - `namespace`;
     - `struct` whose base is only the runtime's `Object` or `Generator<...>`;
     - member functions;
     - constructors with member initialisers.
2. **Snakehead's constructs as nodes**, each with its own meaning:
   - the frame (`SNK_FRAME`/`SNK_ENTER`);
   - the pending-exception test (`SNK_CHECK`);
   - the safe point;
   - `Try` and `With` (`snakehead::try_`);
   - `Raise`;
   - generator bodies with `Yield` points (the printer writes the `switch` state machine);
   - closures.
3. **The runtime's functions as specified externals**: pre- and postconditions only, for example
   `unchecked(i)` requires `0 <= i < len`.

Left out:
- templates the runtime does not provide;
- user overloads;
- pointer arithmetic;
- casts beyond a fixed few;
- `goto`;
- C++ `throw`;
- general RAII.

Decided earlier (2026-12-11): the C++ backend's lowering is covered by differential testing and
fuzzing, not by proof. Typing the output tree is worth doing on its own: names, literals,
operators and types become typed nodes instead of strings, and generators and closures become
nodes.

### What compiling it is for, in order

1. **A reference implementation for testing** (first).
   - Printed `.cpp` is read back into the tree:
     - the reader recognises layer 2's fixed forms, and reads the generator's `switch` back as
       a body with `Yield`;
     - text outside the subset is an error.
   - The tree runs by mini-C++'s meaning, and every undefined behaviour stops with a report:
     - an `unchecked` index out of range;
     - use after free;
     - a missing `SNK_CHECK`;
     - an uninitialised read.
   - It is a fourth implementation beside clang, GCC and MSVC for the same text, with the HIR
     interpreter and CPython as the oracles.
   - Print, read back, compare: the round trip takes the printer out of what must be trusted.
2. **Builds with no outside C++ compiler.**
   - The tree is lowered to MIR and shares the WebAssembly and native backends.
   - The runtime's C++ layer (RC3) is not read as headers. Its templates are built-in generic
     types of the compiler, whose operations are linked to the C core (RC1) and the Python layer
     (RC2) compiled through MIR.
   - Hosts written in full C++ still need clang or MSVC. This path serves stand-alone programs
     and hosts that meet Snakehead through the C ABI.
3. **Other collectors.**
   - With an outside C++ compiler, the shadow stack is the only way the collector finds
     references (no LLVM).
   - Through this compiler every reference's place is known, so the collector becomes a build
     option:
     - **Roots:** the shadow stack, or exact stack maps on MIR's native path, where the compiler
       lays out the frame.
     - **Barriers:** incremental, generational (card marking) or concurrent marking, inserted to
       suit the collector.
     - **Moving:** every reference exact, so a fully moving collector instead of the mostly
       moving one of the boards.
   - The C++ backend through clang keeps the shadow stack and today's collector.
4. **Translation to C.**
   - Readable, structured C straight from the tree:
     - templates monomorphised;
     - single inheritance and virtual calls as written-out vtables;
     - `try_`'s `[&]` lambdas and closures as an environment struct and a function;
     - generators keep their `switch`.
   - What it reaches:
     - targets with only a C compiler (SDCC for 8051 and STM8);
     - work that requires a certified C compiler.
   - The core is close to Clight, so the C can be Clight. Should Rocq work on mini-C++ ever be
     taken up, mini-C++ to Clight could be validated and CompCert used past it. Not planned.
   - This agrees with "no C backend as the main one": it is one more output, not the main path.

### Roots: what must be rooted, apart from how

**Decided (owner, 2026-12-22):** mini-C++ says which references the collector must see; how
they are made visible is a separate pass.

- **In the language.**
  - Layer 2's `Safepoint` means a collection may run there.
  - Every reference live across a safe point must be a root.
  - After a safe point, a reference's value may change, so the meaning allows a moving collector.
- **The shadow stack is a pass from mini-C++ to mini-C++** (today's `compiler/lib/lower/shadow.ml`).
  - It adds explicit `RootFrame` and `RootStore` nodes, printed as today's `SNK_ROOTS` and
    `root<k>`.
  - It also adds the temporaries that split calls into statements, `Erased` slots, the frames of
    `stack<T>` objects and generator bodies, and the slot stores after calls that may write a
    local.
- **The checking interpreter checks the roots.**
  - The reader reads `SNK_ROOTS` and `root<k>` back as nodes.
  - At every safe point, the interpreter collects with the slots as the only roots, and marks
    what it frees as dead. Reading a dead object later is reported where it happens.
  - So a slot the pass forgot, or a reference held only inside a C++ expression, is found every
    time, not only when `--stress` happens to collect there.
- **Each backend chooses how roots are kept.**
  - Lowering to MIR (P2) takes the tree before the shadow-stack pass.
  - WebAssembly keeps the shadow stack, since it has no stack to read (WasmGC, where the engine
    keeps the roots, is a later choice).
  - The native backend uses stack maps (P3).
  - The C++ backend through clang keeps today's output: its collector moves nothing, so slots
    are not read back.
- **The runtime's side is layer 3**: `step_wanted`, the head put back by `Recovery`, `Unrooted`,
  a job's `shadow_base`, and threads stopping at safe points (SPEC.md 5.3 T5 (c)), all given by
  pre- and postconditions.
- **A moving mode: on hold** (owner, 2026-12-22; Q24). At each safe point the interpreter would
  move every live object and make the old places dead, so a stale pointer used after a safe
  point, or a reference whose new place is never written back, is reported. Today's printed C++
  does not read slots back (its collector moves nothing), so the mode checks only trees with the
  reloads in them: P2's lowering and P3's fully moving collector. When it is built (with P1, or
  with P3) is decided later.

### Containers and the standard library in C

**Decided (owner, 2026-12-22)**, for the translation to C (P4):

- **No RC3.** The C++ layer's templates serve the C++ backend alone (D13). Layer 3's opaque
  `list<T>`, `dict<K,V>` and the rest need another implementation in C.
- **Containers come from RC2, by the same path, monomorphised by representation.**
  - The Python layer's containers are translated with the program, through mini-C++ to C.
  - Each instantiation becomes a C struct with its own functions: `snk_list_i64`,
    `snk_list_i64_append`.
  - Instantiations whose elements share a representation (their size, and whether they are
    references) share one: every `list` of references is `snk_list_ref`, as Go shares code
    across GC shapes.
  - Typed, readable and fast. The other backends compile the same RC2 code, so there is nothing
    more to keep up.
- **RC1, the C core, is linked as it is**: the collector, the inner big-integer primitives, the
  `str` and `bytes` primitives, the Unicode tables and the ffi loader.
- **S1, the typed standard library**, is Snakehead, so it takes the program's path: a `.c` and a
  `.h` per module.
- **S2, CPython's library run as dynamic code**, needs the VM. It is not available in the
  translation to C until the VM is part of the C core. A program that uses it is rejected when it
  is translated, with the reason.
- **Names**: `snk_` names that read well; small functions are `static inline`.
- **8-bit CPUs (SDCC and the like)**: with the bare-metal design's profile without the collector.
  If sharing by representation is still too large, a type-erased container (one implementation,
  called with the element's size and descriptor) may be added later as an option
  (`--c-containers=erased`). Not planned.
- **Rejected**:
  - type-erased containers as the default: slower, weaker types, and a second implementation
    beside RC2;
  - translating RC3: it lies outside mini-C++ and uses the C++ standard library.

### The reference runs as an interpreter

**Decided (owner, 2026-12-22):** the reference of 1 is an interpreter of the tree first.
- It is the quickest to build, and undefined behaviour is easiest to check there. It plays the
  part Cerberus plays for C and CompCert's Clight interpreter for Clight.
- Lowering to MIR (2) is checked against it when it is built.
- A checked output (checks compiled into the code, for fuzzing large programs) is added once 2
  exists.

### Steps

| Step | What |
|---|---|
| **P0** | Type the output tree; printed C++ unchanged (byte-identical) |
| **P1** | The reader of printed mini-C++ and the checking interpreter; the round trip and the differential tests in CI |
| **P2** | Mini-C++ to MIR, checked against P1; builds with no outside C++ compiler |
| **P3** | The collector as a build option: stack maps, barriers, the fully moving collector |
| **P4** | Translation to C |
| **P5** | A checked output, after P2 |

Placement (owner, 2026-12-22; Q23), in "The order of the work":
- **P0 in 0.4**, while the C++ backend is ported to Snakehead. The Snakehead tree is typed from
  the start; the OCaml compiler's tree is left as it is and is the reference the printed C++ is
  compared with, byte for byte.
- **P1 in 0.5**, written in Snakehead beside MIR's foundation. It needs no MIR, and written in
  OCaml before self-hosting it would be thrown away.
- **P2 after WebAssembly (5)**: it needs a backend to lower into.
- **P3 with the native backend (8)**, which lays out frames and so gives the stack maps.
- **P4 any time after P1**, when a program asks: it does not depend on MIR.
- **P5 after P2.**

## The order of the work

**Decided (owner, 2026-12-20)** (Q18), then re-placed the same day by the release plan:
**self-hosting comes before any new backend.** The order is serial.

| # | Work | Release |
|---|---|---|
| 1 | Threads on the shared heap (the collector's safe points); a fuller standard library; Snakehead code shipped as shared libraries; the runtime's layers split and the parts rebuilt written in C (D13) | 0.3 |
| 2 | Self-hosting, from the HIR JSON (the self-hosting plan's stage 1, L1) to self-compiling, with the OCaml compiler kept as the reference compiler; the ported C++ backend's output tree typed (P0) | 0.4 |
| 3 | The rest of the runtime's core in C or Python, RC4 (D13); R0 | 0.5 |
| 4 | **MIR's foundation**: HIR JSON → LIR → MIR in Snakehead; the instruction table, interpreter, text form and pass manager (B0, B1, X1, G0); MIR to C and the conformance kit (X2); beside it, mini-C++'s reader and checking interpreter (P1) | 0.5 |
| 5 | **WebAssembly, written directly** (W1 to W3), then the seed (W4): self-hosting is done by then; then mini-C++ to MIR (P2, then P5) | 0.5 and on |
| 6 | Cython (the multiple-backends plan) | after 5 |
| 7 | JS (the multiple-backends plan) | after 6 |
| 8 | **The native backend**, x86-64 Windows, development mode (N1); hot reload (N2, J1); the C and Python APIs (B3); the collector as a build option (P3) | after 7 |
| 9 | C# (the multiple-backends plan) | after 8 |
| 10 | Lua (the multiple-backends plan) | after 9 |
| 11 | **The C compiler** (C1 to C3); **the AVR sample** and the backend API 1.0 (X3 to X5); MIR 1.0 (B4); SPIR-V if the kernel design takes it (G1) | after 10 |

Why so:
- **Self-hosting first (2).** Every new backend is written in Snakehead against the HIR JSON; once
  the compiler itself is in Snakehead, a backend is written once, in one language, and the seed
  (W4) can follow WebAssembly directly.
- **MIR and WebAssembly before Cython (4, 5 before 6).** They make the C++-free bootstrap real
  (goal 1) right after self-hosting. This moves Cython, which the multiple-backends plan put
  first after 0.2, after them.
- **The runtime's core before MIR (3).** MIR's backends link the C core and compile the Python
  layer; they must not meet the C++ standard library.
- **Containers in Snakehead** come with the 0.2 release, so the new backends monomorphise
  containers written in Snakehead from the start.
- **The native backend before C# (8)** and **the C compiler and the sample last (11)**, as before.

The kernel design's outputs (C++ without the runtime, then GLSL) come **after self-hosting**
(owner, 2026-12-20), written in Snakehead like every other backend; their place among 3 to 11 is
not decided.

Waiting on other work, not placed: the VM's second tier (Q20) when the VM's JIT reaches it; J2, N3, N4, C4, C5, G2,
and P4 (after P1) when a program asks.

## Questions

- ~~**Q1.** The name of MIR and of the backend~~ **Decided (owner, 2026-12-20): named later, after a
  part of the snakehead fish.** Until then the working names stay: MIR for the IR, `snkbe` for the
  backend's package and command (Q12). "MIR" will not be the final name: it is the name of Rust's IR
  and of an existing JIT infrastructure (Vladimir Makarov's MIR).
- ~~**Q2.** Write the backend in Snakehead or in OCaml~~ **Decided (owner, 2026-12-04, the self-hosting plan):** new
  back ends are written in Snakehead against the HIR JSON (D1, D2).
- **Q3.** Where containers and generics are monomorphised for the new backends: in HIR JSON to LIR,
  or in LIR to MIR (the multiple-backends plan says the compiler monomorphises containers, one instance per memory shape
  where possible). **Decided (owner, 2026-12-20): as proposed.** In HIR JSON to LIR, one instance per memory shape. the JIT design's LIR has no
  type parameters, so its Rocq semantics stays first-order, and the VM's JIT sees the same
  concrete code as the AOT backends; MIR never sees a generic.
- **Q4.** How far a reload goes when a class's layout changes: migrate live objects, or restart
  the host's scene and keep only what reflection can carry. **Decided (owner, 2026-12-20): as proposed.** In stages. J1 first swaps
  function bodies only; a change of a class's fields restarts the scene, carrying over what
  reflection can (the fields that kept their name and type).
  Migrating live objects in place comes only if a program shows the restart is not enough.
- **Q5.** J2's boundary: which CPython objects a JIT-compiled module takes and returns, and
  whether through the host API, `snakehead.ffi` or a new layer. **Decided (owner, 2026-12-20): as proposed.** Through the host API, no new
  layer; at first numbers, `bool`, `str` and `bytes` (copied), and arrays through the buffer
  protocol (not copied); compiled objects go to CPython as opaque handles. Anything more waits for a
  program that fails, the rule of `snakehead.ffi` tier 1 and the VM design; containers follow the VM design's point 9 (a `TypeError` by
  default).
- **Q6.** MIR's binary form: its own, or WebAssembly's encodings (LEB128, sections) reused.
  **Decided (owner, 2026-12-20): as proposed.** WebAssembly's conventions (LEB128 numbers, sections with an id and a size, custom sections
  for what a reader may skip) with MIR's own sections: the reader and writer share code with the
  WebAssembly backend, and an unknown section is skipped by size.
- **Q7.** Whether the seed is run by `wasmtime`, by node, or by a small WebAssembly interpreter of
  the project's own (written in what?), which decides what a bootstrap needs installed.
  **Decided (owner, 2026-12-20): as proposed.** `wasmtime` as the documented way (one executable, WASI as it is), node as the second (the
  tests use it already), no interpreter of the project's own; CPython running the compiler's source
  stays the slow road with no binary at all (the self-hosting plan).
- **Q8.** Jobs (threads) on WebAssembly: shared memory and atomics (the browser then needs
  cross-origin isolation), or jobs run on one thread there. **Decided (owner, 2026-12-20): as proposed.** On one thread at first, as the
  runtime already runs a job on the caller's thread; shared memory and atomics when a program needs
  the speed, and then only where the page is cross-origin isolated, falling back to one thread
  elsewhere.
- ~~**Q9.** The sample targets~~ **Decided (owner, 2026-12-20): AVR only** (D15).
- **Q10.** Whether the 8-bit profile Snakehead's programs use on the samples is the bare-metal design's stage 2
  profile, itself perhaps the kernel design's kernel subset on a CPU (the bare-metal design's open point 6). **Decided (owner, 2026-12-20): as proposed.** Yes, one
  subset: the kernel design's kernel subset on a CPU target, plus what firmware needs and a kernel does not
  (module-level state in static memory, the bare-metal design's `snakehead.mmio`, interrupt handlers under kernel
  rules). To be carried to the bare-metal design, where the profile is designed.
- **Q11.** How a compiled compiler loads a plugin: a shared library through the C API (as this note
  assumes), or the compiler rebuilt with the plugin linked in (simpler, no ABI to keep, but a
  plugin then needs a build of the compiler). **Decided (owner, 2026-12-20): as proposed.** Rebuilt with the plugin linked in, until the C
  API exists (B3); shared libraries after that. Under CPython plugins load from entry points either
  way, which is where a plugin is written and tested.
- ~~**Q12.** The package and command's name~~ Working name `snkbe` until Q1's name is chosen.
- **Q13.** Whether SPIR-V (proposed on the kernel design and the multiple-backends plan) is taken, and if so whether it is a MIR sink
  as this note proposes or printed from the HIR as the kernel design's other outputs are. Decided on the kernel design.
- ~~**Q14.** `int` and `float` in a kernel~~ Decided on the kernel design: fixed-width types, `f32`/`f64`
  following IEEE.
- ~~**Q15.** What a kernel may call~~ the kernel design's subset ("calls only to other kernels and built-ins every
  output has", proposed there).
- ~~**Q16.** The runtime in C or in C++~~ **Decided (owner, 2026-12-20): it stays C++**, then
  revised the same day: **its core in C and Python, generated code in C++, and no libstdc++
  outside the C++ backend** (D13), to keep the C++-free bootstrap (goal 1) and an ABI that is C's
  alone.
- **Q17.** C's scope beyond C17: which C23 features, and how much of GNU C (statement expressions
  and `__attribute__` are needed by system headers; nested functions and computed goto are not).
  **Decided (owner, 2026-12-20): as proposed.** C17 without its optional parts at first (no variable-length arrays, `_Complex` or
  `_Atomic`; `__STDC_NO_VLA__` and the others defined), then C23's `bool`, `true`/`false`,
  `nullptr`, `typeof`, `static_assert` without a message, `[[attributes]]` and digit separators;
  `#embed` later. GNU C: the common `__attribute__`s, the common `__builtin_*`, statement
  expressions, `__typeof__`, `__extension__`, `asm` labels on declarations. Microsoft C:
  `__declspec`, `__int64`, `__forceinline`, SAL ignored. Not: nested functions, computed goto, inline
  assembly in the core. Each addition is driven by a header or a program that fails (SQLite, Lua,
  stb, SDL3 in that order).
- **Q18.** Where this note's work falls among the multiple-backends plan's and the kernel design's orders. **Decided (owner,
  2026-12-20): as proposed** in "The order of the work".
- ~~**Q19.** One IR stack for the VM's JIT and the AOT backends~~ **Decided (owner, 2026-12-20):
  shared, since separating has no merit that outweighs it** (D14). MIR sits before register
  allocation, the pseudo-assembly after.
- **Q20.** The VM's second tier. **Decided (owner, 2026-12-20): as proposed**, MIR's native backend,
  with Cranelift as the fallback (the JIT section).
- **Q21.** Whether MIR's semantics is also written in Rocq, with the interpreter extracted from it
  (through the plan to keep the Rocq work through self-hosting's λbox route) as the reference of D6, as the JIT design does for the LIR. **Decided (owner, 2026-12-20): as proposed.** Yes,
  because of D14: the JIT design's proofs run from the LIR to the pseudo-assembly, and MIR now sits between
  them, so without MIR's semantics the chain has a gap. In stages: the hand-written interpreter is
  the reference first (D6); MIR's semantics is written when the JIT design's work reaches the
  pseudo-assembly; then LIR to MIR and MIR to pseudo-assembly are checked by translation
  validation, and the extracted interpreter replaces the hand-written one as the reference.
- **Q22.** A second sample after AVR, from "Candidates for a second sample" (RL78 recommended), or
  AVR alone (D15). **Decided (owner, 2026-12-20): as proposed.** AVR alone for now. AVR already covers pointers of different sizes per
  space (avr-gcc's `__flash` and the 24-bit `__memx`), which was RL78's main addition, so a second
  sample would prove little more for its cost (an emulator and its tests). Revisit after the AVR
  sample and the backend API 1.0 (X5), with RL78 first, if an outside plugin's author needs an
  example of register banks or segments.
- ~~**Q23.** Where mini-C++'s steps fall in "The order of the work", and P1's language~~
  **Decided (owner, 2026-12-22): as proposed** ("Mini-C++"): P0 in 0.4 with the port, P1 in 0.5
  in Snakehead, P2 after WebAssembly, P3 with the native backend, P4 when asked after P1, P5
  after P2.
- **Q24.** When the checking interpreter's moving mode ("Roots: what must be rooted, apart from
  how") is built: with P1 (little work beside the collecting mode) or with P3 (when it is first
  used). **On hold (owner, 2026-12-22):** decided later.
