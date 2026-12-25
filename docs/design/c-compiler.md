# A C compiler that lowers to MIR

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: planned; nothing is built** (checked 2026-12-25). **Decided** (2026-12-20, and again 2026-12-25): the project has a C
compiler of its own, a front end for C that writes MIR, and its scope (section 3). When each step is done is proposed.

```
C source → preprocessor → parser and types → MIR → the backends: WebAssembly, native code, C
Python   → AST → HIR → LIR ──────────────→ MIR
```

MIR exists as an experiment ([backend-experiment.md](backend-experiment.md)): its core, a verifier, an interpreter that checks, a WebAssembly
writer and MIR to C. Every backend that MIR gets serves C as well.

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
and not in C. The two readers can share the lexer and preprocessor, the types with their layout, and the lowering of
expressions to MIR. C has what mini-C++ leaves out: pointer arithmetic, `goto`, unions, bit-fields, variadic functions.

## 3. Scope (decided)

- **C17** without its optional parts: no variable-length arrays, `_Complex` or `_Atomic`, with `__STDC_NO_VLA__` and
  the others defined. Then of C23: `bool`, `true`, `false`, `nullptr`, `typeof`, `static_assert` without a message,
  `[[attributes]]` and digit separators; `#embed` later.
- **Of GNU C** what system headers need: the common `__attribute__`s and `__builtin_*`s, statement expressions, `__typeof__`,
  `__extension__`, `asm` labels on declarations. **Of Microsoft C**: `__declspec`, `__int64`, `__forceinline`; SAL is ignored.
- **Not:** nested functions, computed `goto`, inline assembly.
- An extension is added when a header or a program fails without it.

It is written in Python within Snakehead's subset, so it runs under CPython too, where its parser and preprocessor serve
other tools. In size about 15,000 to 25,000 lines (an estimate; chibicc, a small C11 compiler, has about ten thousand).

## 4. Steps

| | Content | Needs | Measure |
|---|---|---|---|
| **C1** | The preprocessor, the C17 front end to MIR, run on MIR's interpreter, and by MIR to C and WebAssembly | MIR's core | c-testsuite |
| **C2** | Real headers for `snakehead.ffi`: declarations, constants, struct layouts read from them | C1's front end; no backend | the headers of SQLite, SDL3 |
| **C3** | Systems' headers, and a command line like `cc`'s, with `-target` | a native or WebAssembly backend | SQLite and Lua run |
| **C4** | A project's C code built by it; C compiled into memory | the native backend | the ffi tests without clang |
| **C5** | The checking interpreter as a tool; checked builds | C1 | programs with known faults |

**Order (proposed).** The earlier plan put all of it last, after the native backend. C1 and C2 need no backend beyond the experiment's,
so they can follow as soon as MIR's core is settled, after self-hosting; they also try MIR's design before it is fixed. C3
and C4 stay after the native backend. 0.4 has none of it.

## 5. Open

1. Whether C1 and C2 move forward as section 4 proposes.
2. Where the headers of the C library come from for a target when nothing is installed, and their licences.
3. Whether today's `cdef()` reader is then replaced by this front end, or stays for cffi's `...` forms.
