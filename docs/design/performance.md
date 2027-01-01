# Programs where speed is the point: linkers, ray tracers, kernels, GPUs

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). The direction is decided (section 11). Built are the words in bytes of section 3,
`--cpu` of section 4, and `memoryview` and `mmap` ([span.md](span.md)). The rest is proposed. It is written against the branch `0.3` (e7c603593), whose
notes `docs/design/records.md`, `memoryview.md`, `relations.md` and `threads-owner.md` it uses.

**Goal.** Any program can be written in Snakehead, those included that are written in C++ or Rust
today because of speed. The test case is a linker as fast as mold; the second is a ray tracer, on the
CPU and on a GPU. The compiler and the library give what such a program needs, and every run-time
check Snakehead adds can be left out where the program asks for it, by name.

## 1. What costs what today

Seconds, the median of 5 runs; one cloud machine (Xeon 2.1 GHz with AVX2, 4 cores), clang 18, `--release
--no-debug`, 4096 floats 50,000 times, 1 MiB of bytes 50 times. "Proven" is the same loop after
`if n != len(b): raise ValueError`.

| Loop | Snakehead 0.3 | C++ `-O2` | C++ `-O3 -march=native -ffast-math` |
|---|---|---|---|
| `a[i] = a[i] * k + b[i]` | 0.160 | 0.078 (0.055 to 0.082) | 0.039 |
| the same, proven | **0.049** | | |
| `s += a[i] * b[i]` | 0.157 | 0.135 | 0.037 |
| the same, proven | 0.133 | | |
| `out[x] += 1` over bytes, `list[int]` | 0.071 | 0.019 | 0.020 |

- **A loop whose indexes are proven is C++'s loop.** clang vectorises it through the interrupt check's
  blocks. So the first tool is proof, not `unsafe`: it costs the program one `if`.
- **An unproven index costs a factor of 2 to 3**, since the loop is no longer vectorised.
- **A sum of floats is not vectorised**, in C++ either, without leave to reorder it: a factor of 3.6.
- **A word of bytes was slow in every way to write it** (nanoseconds a 32-bit word, 1 MiB; a linker does this all day):

  | | before | now | C++ `-O2` |
  |---|---|---|---|
  | `data[i] \| data[i + 1] << 8 \| ...` | 0.88 | 0.31 | 0.06 |
  | `struct.unpack_from("<I", data, i)[0]` | 3.9 | 0.32 | 0.06 |
  | `int.from_bytes(data[i : i + 4], "little")` | 28 | 0.32 | 0.06 |
  | `struct.pack_into("<I", out, i, ...)` of a word read there | 14 | 1.3 | 0.08 |

- **The depth count is not where the time is.** Leaving it out where no recursion can reach
  (exceptions.md, question 4) took 8.7% of aobench's instructions and none of its time (0.710 and 0.709 s).

## 2. Rules for all of it

- **P1. Safe by default, unchecked by name.** A check goes away because it is proven, or because the source
  says so for a function. A build option that leaves a check out of the whole program exists, is off unless the
  programmer turns it on, and is then the programmer's to answer for (section 5).
- **P2. The same source runs under CPython** (SPEC.md 3.1). Each name here has a Python twin in the
  support package. The twin checks what compiled code does not.
- **P3. A debug build checks everything**, unchecked places included, and stops at the first broken
  promise with its line. The tests of an unchecked function are run in that build.
- **P4. The reports say what is left.** `snakehead check --checks` lists each check kept in a loop and why;
  it is to say too whether a loop was vectorised, from clang's remarks, at the Python line.

## 3. Data: bytes and structs in place

Records and `Array[T]` of `records.md` are the base: structs side by side, no reference inside, never traced.
Added to it:

- **`Span[T]`**: a borrowed view (pointer, length) of an `Array`, a record array, a `bytearray` or a
  mapped file. `T` is a fixed-width number or a record. Slicing makes no allocation. It lives in
  parameters and locals only, so the compiler knows its owner outlives it.
- **Words in bytes are Python's own** (built): `struct.unpack_from("<I", data, i)[0]`, `struct.pack_into`
  and `int.from_bytes(data[i : i + 4], "little")`. With a constant format or width they are one test that the bytes
  are there and one load or store. Where the range rules and relations answer the test (`for i in range(0,
  len(data) - 3, 4)`), it goes, and the loop is vectorised. No names of Snakehead's own are needed.
- **`data.cast(Elf64Sym)`** views a table of records, checked once for size and alignment.
- **`mmap`**, as CPython's module, giving a `Span[u8]`, read-only or shared for output; `madvise`,
  `ftruncate`, `os.pread` beside it.

## 4. Loops: proofs, vectors, the CPU

- **More proofs.** `zip` of spans and `for i in range(len(a))` over spans of one length need no check.
  `refine.Len` ties two parameters' lengths. A check that cannot be proven but does not change in the loop is
  tested once before it, in two versions of the loop.
- **`fastmath.sum(xs)`, `fastmath.dot(a, b)`, `@fastmath("reassoc", "contract")`**: leave to
  reorder and to fuse, for one function. The result may differ from CPython's in the last bits, so it is a listed
  difference (SPEC.md 8.1). The default stays `-ffp-contract=off`.
- **`simd[T, N]`**: a value of N lanes, over the vector types of clang and GCC: arithmetic, comparisons
  to masks, `select`, shuffles, `load`/`store` of a `Span`, gathers, reductions, `movemask`. Lanes the
  CPU lacks are split. Under CPython a tuple of N.
- **`--cpu x86-64-v3 | native | ...`**, `build(cpu=...)` (built; docs/usage.md): the first loop of section 1, proven, goes
  from 0.050 to 0.036 s. Proposed beside it: `@target("avx2", "avx512f", default)` for one function, compiled once
  per CPU and chosen at start.

## 5. `snakehead.unsafe`: which check, where

A function gives up named checks; everything it does not name stays.

```python
from snakehead import unsafe

@unsafe.unchecked("bounds", "overflow")
def apply_rel32(out: Span[u8], rels: Span[Rela], base: u64) -> None: ...
```

| Name | What is left out | What a broken promise does |
|---|---|---|
| `bounds` | index and slice checks | reads or writes other memory |
| `overflow` | the promotion of `int` past 64 bits, and fixed-width conversions' checks | a wrapped value |
| `depth` | the recursion count | native stack runs out |
| `interrupt` | the poll in loops | Ctrl+C waits |
| `none` | tests of `None` and of unset fields | reads address 0 |
| `atomic` | the lock of a shared container (SPEC.md 5.3 T8's `racy`) | a data race |

- **`unsafe.assume(cond)`** gives the prover a fact; `unsafe.get(xs, i)` is one unchecked read. Raw
  pointers stay in `snakehead.ffi`.
- **For a module or the program** (decided: possible, off by default): `build(unchecked=["bounds", "overflow"])`, or
  `unchecked={"linker.relocate": ["bounds"]}` for some modules, and `--unchecked bounds`. The build prints what it leaves out,
  and `--checks` lists it. `--checked` puts all of it back.
- **It does not spread.** A callee keeps its checks unless it is inlined from the same function or marked.
- **Not offered:** tracing and rooting. A reference the collector cannot see is not a check left out but a
  broken heap. What takes the collector's place is section 6.

## 6. The collector out of the way

The collector is one for the process, so how it runs is a setting of the build and not of a function (decided):
`build(gc="auto" | "manual" | "off")`. `manual` collects only at `gc.collect()`; `off` never does, and memory grows until the
program ends. A function can still promise to allocate nothing (`@noalloc`).

1. **Nothing to collect:** records, spans and `@noalloc`, which is built. A hot path has no safe point in it.
2. **`gc.disable()`, `gc.enable()`, `gc.freeze()`**, as CPython's: a linker runs once and exits.
   With them an exit that frees nothing.
3. **`with Arena() as a:`** `a.array(T, n)`, `a.new(Record, ...)`: a bump allocator for each thread, all freed at
   the end. Only records and arrays live in one; a view that would outlive the `with` is a compile error.
   It is what an embedded target uses too, over a fixed buffer.

## 7. Threads and data parallelism

0.3's threads and shared heap are the base. A linker needs the level above:

- **`parallel.for_each(items, body, grain=)`, `parallel.reduce`, `parallel.sort`, `parallel.scope`** on one
  pool that steals work. An exception in a body stops the others and is raised in the caller.
- **A body may take**: spans split so that no two bodies write the same element, frozen values, and
  atomics. Other shared objects keep T7's lock. This is OpenMP's `parallel for`, `reduction` and
  `schedule` with the sharing checked when compiling.
- **`atomic[u32]`, `atomic[u64]`** and spans of them (`load`, `store`, `fetch_add`, `compare_exchange`, with an order), and a
  **`ConcurrentMap[bytes, T]`** of fixed capacity, for symbols and merged strings.
- **Not OpenMP itself** (but for the body of a kernel, which has neither safe points nor exceptions: decided, 2027-01-01, [kernel.md](kernel.md) section 3). Its runtime owns the threads, and knows neither the collector's safe points
  nor exceptions; and MSVC, clang and WebAssembly differ in what they have of it. A C++ host may use it.

## 8. Kernels, and the GPU

**Replaced by [kernel.md](kernel.md)** (decided, 2027-01-01), which says how kernels are written (`@pragma.kernel` or `mode=kernel`, `kernel.run`),
what they are compiled to, and in what order. What follows is the earlier sketch.

`@kernel` marks a function a device can run. The compiler rejects in it: allocation, references to heap objects,
exceptions, recursion, calls of functions that are no kernels. Its parameters are spans, records and numbers.

```python
@kernel
def shade(i: Index2, out: Span[Rgba], tris: Span[Tri], cam: Camera) -> None: ...

gpu.dispatch(shade, (w, h), out, tris, cam)        # or parallel.dispatch(...): the same function on the CPU
```

- **Under CPython** it is a plain loop over the index space, which is the test oracle.
- **On the CPU the model is SPMD**, as ispc's: the body runs for N items at once in the lanes of a vector, a condition
  becomes a mask, and threads take blocks of items. The first form is a loop clang vectorises on the kernel's
  promise that items do not depend on one another; the second writes the vector code itself.
- **On a GPU, OpenCL first** (decided: Vulkan or OpenCL): the checked HIR of a kernel written as **OpenCL C**. A trial with a
  saxpy written by hand: it ran on PoCL (OpenCL on the CPU) with the right results in a container that has no GPU, so
  the tests need none; and clang 18 with `llvm-spirv` made SPIR-V of the same text that `spirv-val` accepts. PoCL 5 did not take that SPIR-V,
  so the text is what is shipped first. OpenCL has 64-bit integers, pointers and a memory model near C's, which a
  Vulkan shader has not all of; Vulkan follows from the same text or from MIR.
- **LLVM is the common ground**: clang compiles the C++, and OpenCL C, to it, and it has back ends for NVIDIA and AMD
  GPUs. LLVM IR written by the compiler itself is a later step of [backend-experiment.md](backend-experiment.md).
- **Beside it:** `gpu.Buffer[T]`, copies, and barriers between dispatches written by the library.
- **Differences are listed:** a GPU's float division and `sin` are not the CPU's to the last bit.

## 9. The two programs

| mold's step | needs |
|---|---|
| read thousands of files | `mmap`, `Span`, records over bytes (3) |
| resolve symbols | `parallel.for_each`, `ConcurrentMap`, `atomic` (7) |
| split and merge strings | `simd` for the terminator's search, a fast hash, `ConcurrentMap` |
| assign addresses | nothing new |
| copy sections, apply relocations | output `mmap`, `Span` split by section, `@unsafe.unchecked` (5) |
| build id | a hash in C or `simd`, in parallel over blocks |
| exit | `gc.disable()`, exit without freeing (6) |

A ray tracer needs records and `Array`, `simd`, `parallel.for_each` over tiles, and `@kernel`.

## 10. Order

Each step ends with a program that is measured, not with an API.

| | Step | Done when |
|---|---|---|
| 1 | words in bytes and `--cpu` (built), `Span`, `mmap`, `int.bit_count` | an ELF reader lists symbols as fast as the C++ one |
| 2 | records and `Array` (0.4's proposal) | n-body and aobench over arrays within 1.05 times C++ |
| 3 | `snakehead.unsafe`, `fastmath`, one test before a loop, vectorising in `--checks` | the unproven loops of section 1 within 1.1 times C++ |
| 4 | `parallel`, `atomic`, `ConcurrentMap`, `gc.disable`, `Arena` | a static x86-64 linker that links clang; its time against mold's, by step |
| 5 | `simd`, `@target` | the linker's string merging and a CPU ray tracer against C++ with intrinsics |
| 6 | `@kernel` on the CPU, then on a GPU | the same ray tracer on both, its picture within a stated tolerance |

Whether a linker can beat mold is not known before step 4 is measured. mold is already parallel and spends
much of its time in the kernel and in memory; the aim of step 4 is to equal it.

## 11. Decided

1. **Checks: for a function, as Rust's `unsafe`, wherever that is possible.** What is the process's, as the collector
   is, is set for the compiled unit. An option for the whole program exists, off by default: the programmer
   turns it on and answers for it.
2. **The GPU: Vulkan or OpenCL first**, and kernels run on the CPU too. The back end is SPMD or LLVM.
3. **Step 1 is begun**, on 0.3.

`Span`, a writable `memoryview` and `mmap` are one design: [span.md](span.md).
