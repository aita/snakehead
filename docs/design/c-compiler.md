# A C compiler that lowers to MIR

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: planned; nothing is built** (checked 2026-12-25). **Decided** (2026-12-20, and again 2026-12-25): the project has a C
compiler of its own, a front end for C that writes MIR, and its scope (section 3). When C1 and C2 are done is decided too (section 4); so is how `goto` is taken (section 3).

```
C source → polycparser: preprocessor, AST, types ─→ MIR ─→ WebAssembly, C, SPIR-V
Python   → AST → HIR ────────────────────────────→ MIR ─→ LIR → machine code
```

**The levels.** HIR is Python with its types, nested. **MIR is the middle level**: values with one definition each (SSA) in
blocks, types of a machine's sizes, no registers and nothing of Python or of one CPU; about what LLVM's IR is. **LIR is the machine's
level**: one CPU's instructions, or the abstract CPU's, with registers. (The experiment's report speaks of an earlier draft
that had a level named LIR above MIR; the order here is SPEC.md's, section 10.)

MIR exists as an experiment ([backend-experiment.md](backend-experiment.md)): its core, a verifier, an interpreter that checks, a WebAssembly
writer and MIR to C. Every backend that MIR gets serves C as well.

## The parser is polycparser

**Decided (2026-12-26): C is read by [polycparser](https://github.com/aita/polycparser)**, a parser made by polypact from a grammar, as Snakehead's
own is. What is written here is the lowering of its tree to MIR and what is around it.

| It has (0.1.0) | To be added there, or here |
|---|---|
| A preprocessor that gives `gcc -E`'s tokens, `#embed` and `__VA_OPT__` too; the system's headers as they are | Predefined macros and include paths of a target, without asking a C compiler that is installed |
| C89 to C23 and GNU C; the scopes of `typedef` names; a typed tree with source locations through macros | Microsoft's `__declspec`, `__int64`, `__forceinline` (none today) |
| GCC's errors beyond syntax; types of expressions, `sizeof`, layouts of structs | **Targets**: its types are GCC's on x86-64 Linux alone. wasm32, arm64 and Windows (where `long` has 32 bits, and bit-fields lie otherwise) are needed |
| Limits for sources that are not trusted | |

Tried: a file with `#include <Python.h>` takes 0.9 s to read, 1.0 s with its types (CPython 3.13, with the package's extension
modules). MIT licence, no dependency.

**It has to be compiled by Snakehead itself**, for a compiler that needs no CPython. Not yet possible: `# type: ignore` in its source is
refused, and `os` handed on as a value; what comes after those two has not been looked at. Until then the C compiler runs under CPython.

## 1. What it is for

- **No outside toolchain.** The C code a program uses, through `snakehead.ffi` and in hosts, is compiled by the
  project's own compiler, for every target it has.
- **Real headers for `snakehead.ffi`.** Today `cdef()` takes declarations written by hand, as cffi does, and clang or GCC
  compiles the C code of `set_source`. With a preprocessor and a front end the library's own header is read.
- **Code made while a program runs.** With MIR's native backend, C source can be compiled into memory. C helpers
  known as MIR can also be inlined by a JIT, where today a call is made.
- **A test of MIR.** It is the first front end that is not Python's. Structs by value, bit-fields, unions and variadic calls are
  driven by real C programs, and C to MIR to C can be compared with the interpreter.
- **A checking interpreter for C.** On MIR's interpreter an access out of bounds, a read of what was never written, a use
  after free or an overflow of a signed integer is reported with its line in C.

**What it does not replace.** The C++ that Snakehead writes, and the runtime's templates, are C++ and still need clang, GCC
or MSVC. Optimised C is clang's work too: the aim here is to compile fast, not to make the fastest code.

## 2. Beside mini-C++

The runtime's core is written in mini-C++ ([mini-cpp.md](mini-cpp.md)), a small closed subset with a reader of its own,
and not in C. The two can share the types' layouts and the lowering of expressions to MIR. C has what mini-C++ leaves out: pointer arithmetic, `goto`, unions, bit-fields, variadic functions.

## 3. Scope (decided)

- **C17** without its optional parts: no variable-length arrays, `_Complex` or `_Atomic`, with `__STDC_NO_VLA__` and
  the others defined. Then of C23: `bool`, `true`, `false`, `nullptr`, `typeof`, `static_assert` without a message,
  `[[attributes]]` and digit separators; `#embed` later.
- **Of GNU C** what system headers need: the common `__attribute__`s and `__builtin_*`s, statement expressions, `__typeof__`,
  `__extension__`, `asm` labels on declarations. **Of Microsoft C**: `__declspec`, `__int64`, `__forceinline`; SAL is ignored.
- **Not:** nested functions, computed `goto`, inline assembly.
- An extension is added when a header or a program fails without it.

The parser accepts more than this scope: what the lowering does not take is an error with its place, never passed over. The lowering is written in Python
within Snakehead's subset. The earlier estimate of 15,000 to 25,000 lines was for a front end written whole; most of that is polycparser's now.

### `goto`, and jumps in MIR

C programs use `goto`, so the front end reads it. **Decided (2026-12-26): MIR stays the graph of blocks it is in
the experiment**, and a `goto` is a branch like any other.

The other way was control flow that is nested, with named labels that are only ever left, as Lisp's `block` and `return-from` or
WebAssembly's `block`, `loop` and `br`:

| | A graph of blocks | Nested, left by name |
|---|---|---|
| WebAssembly, SPIR-V, shaders | the nesting is found again: a walk of 150 lines, which exists | written down directly |
| Native code; threading jumps, merging equal tails | as it is | flattened first; those two are harder |
| Interpreter, verifier, proofs | over a graph | by recursion over a tree, simpler |
| C's `goto`, a generator that goes on inside a loop | a branch | the front end finds a nesting; a jump into a loop costs a variable and a test |

What nesting gains is mostly had already: HIR above MIR is nested, and so is mini-C++, which is where readable output, the analyses
and the proofs are today. For the rest one walk does it, once for all back ends that need it.

**One rule keeps that walk simple:** a back end that needs nesting asks for a graph whose loops have one entry. The pass that makes one
exists too (100 lines: a variable holds the place to go to); only a jump into the middle of a loop needs it.

If proofs over MIR are begun and the graph turns out to be what makes them hard, the question is opened again.

## 4. Steps

| | Content | Needs | Measure |
|---|---|---|---|
| **C1** | polycparser's tree and types to MIR, for one target, run on MIR's interpreter, and by MIR to C and WebAssembly | MIR's core | c-testsuite |
| **C2** | Real headers for `snakehead.ffi`: declarations, constants, struct layouts read from them | polycparser alone; no MIR | the headers of SQLite, SDL3 |
| **C3** | Systems' headers, and a command line like `cc`'s, with `-target` | a native or WebAssembly backend | SQLite and Lua run |
| **C4** | A project's C code built by it; C compiled into memory | the native backend | the ffi tests without clang |
| **C5** | The checking interpreter as a tool; checked builds | C1 | programs with known faults |

**Order: C1 and C2 come right after self-hosting** (decided, 2026-12-26). The earlier plan put all of it last, after the native backend. C2 needs no MIR at all, so it could come first. C1 and C2 need no backend beyond the experiment's,
so they follow as soon as MIR's core is settled; they also try MIR's design before it is fixed. C3
and C4 stay after the native backend. 0.4 has none of it.

## 5. Open

1. Where the headers of the C library come from for a target when nothing is installed, and their licences.
2. Whether today's `cdef()` reader is then replaced by this front end, or stays for cffi's `...` forms.
