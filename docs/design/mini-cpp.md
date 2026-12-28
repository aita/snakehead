# The extent of mini-C++

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Built are the system profile's operations (`snakehead/low.hpp`),
the core's first parts ([c-core.md](c-core.md)) and section 7's test. Not built are the reader, the interpreter,
the translation to C, `SNK_COLLECTS` and `store_ref` (section 4), and the port layer.

Mini-C++ is the closed, typed subset of C++ that the C++ backend writes. The backend's design
note (a draft that is not in this tree) decides what it is for and when its tools are built: a reader with a checking interpreter,
lowering to MIR, translation to C, the first of them in 0.5. This note fixes only **what is in the
language**, so that code can be written in it before those tools exist. Mini-C++ is C++20: until
then clang, GCC, MSVC and Emscripten compile it as they compile everything else.

**Decided (2026-12-23):** the runtime's core is written in mini-C++, not in C (section 6). What is not
built is proposed.

## 1. Two profiles

| | **Program** | **System** |
|---|---|---|
| Written by | the C++ backend | the backend, for the low-level Python of containers; by hand, for the runtime's core |
| Memory | through references and the runtime's types | also raw memory, by section 3's operations |
| Collector | roots, safe points, barriers are its constructs | none inside, unless a function is marked (section 4) |
| Where | any module | a fixed list of the runtime's and `stdlib/`'s files |

One core of types, expressions and statements serves both, so one reader, one interpreter and one
translation to C do. The system profile adds operations, not syntax. How Python asks for it is proposed in [dialects.md](dialects.md).

Outside both, and so never read, checked or translated:

- the header-only C++ layer (`gc::Ref<T>`, the containers' templates, `Generator`): full C++, for the
  C++ backend and hosts alone;
- the **port layer**: what only an operating system or a compiler gives (section 5).

## 2. The core

**Types.** `bool`; `int8_t` to `int64_t` and `uint8_t` to `uint64_t`; `size_t`, `uintptr_t`; `float`, `double`;
enumerations with a fixed underlying type; plain structs (standard layout, trivially copyable, no
base) with fields, fixed arrays of these and pointers; pointers to functions. In the program profile
also the runtime's types as opaque ones, and classes derived from `Object` or `Generator<...>`.

**Statements.** `if`, `while`, C's `for`, `break`, `continue`, `return`, blocks, and `switch` over an integer or an
enumeration in which every case ends in `break` or `return` (the generator's state machine is a construct
of its own).

**Expressions.** Arithmetic, comparisons, `&&`, `||`, `!`, `?:`, field access, calls. An assignment is a statement.
Two operands that both have an effect, or of which one reads what the other writes, are split into
statements, so that no result depends on an order C++ leaves open.

**Functions.** Free functions in namespaces, `static` and `inline` ones, `extern "C"` ones. `constexpr` variables whose
initialisers are constants.

**Meaning.** As in C++, but defined where C++ is not:

- signed arithmetic that may overflow is written with an operation (`add_overflow`, or unsigned and
  back); a plain `+` that overflows is an error the interpreter reports;
- shifts by the width or more, division by zero, reads of what was never written, falling off the
  end of a function that returns a value: errors it reports.

**Left out of both**, as decided before: user templates, overloads and operators, pointer arithmetic, `goto`,
exceptions, RTTI, virtual functions in the system profile, destructors and RAII, `new` and `delete`, function-local
`static`s, `setjmp` and `longjmp` (an error is a tested return), the C++ standard library. In the system
profile also lambdas.

## 3. Raw memory

Pointer arithmetic stays out of the language. In its place there is a closed set of named operations,
given by one header (`snakehead/low.hpp`), each with one meaning, one C++ form, one C form and one
sequence of MIR. A container cannot be written without them; the collector needs little more.

| Operation | Meaning |
|---|---|
| `load<T>(p, i)`, `store<T>(p, i, v)` | the `i`th `T` from `p`; `T` a scalar or a pointer |
| `load_at<T>(p, n)`, `store_at<T>(p, n, v)` | the same at a byte offset; no alignment is assumed |
| `at(p, n)` | the address `n` bytes on, inside the same block or one past its end |
| `copy(d, s, n)`, `move(d, s, n)`, `fill(d, b, n)`, `equal(a, b, n)` | bytes; only `move` may overlap |
| `as<S>(p)` | the plain struct `S` that lies at `p`: a header, a block's descriptor |
| `address(p)`, `pointer(a)` | a pointer as an integer and back, for tagged words and for finding a block by masking |
| `atomic_load`, `atomic_store`, `exchange`, `compare_exchange`, `fetch_add`, `fetch_or`, `fetch_and`, `fence` | on 8 to 64 bits and pointers, the memory order always written |
| `add_overflow`, `sub_overflow`, `mul_overflow`, `mul_wide`, `count_zeros`, `count_ones`, `byte_swap` | what C has no portable word for |

**What they mean.** Memory is blocks of bytes, as in Clight. A pointer is a block and an offset, and a byte
remembers whether it was written and whether it holds part of a pointer. So the interpreter reports an
access outside its block, after the block was freed, of a byte never written, or of misaligned data by
`load`. `load` and `store` move bytes (in C++ an access through a type that
may alias any other, and `memcpy` for `load_at` and `store_at`: [c-core.md](c-core.md)), so a block has no "effective type" and
strict aliasing cannot be broken. `pointer(a)` is defined for an address that came from
`address()`, with arithmetic that stays in that block's alignment; anything else is reported.

**What they cost.** Nothing, in a trial: a list of 64-bit integers written with `load` and `store` over
`memcpy` sums with the same vector loop as a plain array (clang 18, `-O2`; GCC vectorises neither at
`-O2`). Its object file needs `realloc` alone, and the C driver links it without the C++ standard
library, with both compilers. MSVC and Emscripten were not tried.

**Generic code.** The system profile has no templates. A container is monomorphised by its
representation before it is mini-C++; the core takes sizes, descriptors and function pointers. `load<T>`
and its like are operations written with C++'s syntax, not templates of the language.

## 4. The collector's side

**What every compiler of Python needs**, in either profile, as constructs with a meaning (the
backend note's layer 2), never as an open-coded sequence: allocation with a type's descriptor;
the root frame and its stores; the safe point; the write barrier; the pending-exception test;
the object header's fields by name.

**What runs inside the collector** must have none of them. A function of the system profile therefore
does not allocate from the collected heap, reach a safe point or run user code, and may call only
functions that do not either. One that does will be marked `SNK_COLLECTS` in its declaration; there every
reference live across the call must be a root, as in a program. A container's `append` that may grow
is marked; its element access is not.

"May collect" means a collection that reads roots only. An allocation of today's collectors is not one:
the incremental collector never collects in an allocation, and the mini collector, which may, also
reads the stacks and the registers conservatively and moves nothing they point into. A function that
only allocates therefore has no mark, and holds what it made in plain locals ([c-core.md](c-core.md),
"Collection", names the places that would need roots if this changed).

The barrier is the same: a system function that stores a reference into a heap object will use
`store_ref(owner, p, i, v)`, which has the barrier; a plain `store` of a reference is for memory that
is not visible to the collector yet, and for the collector itself (`SNK_UNBARRIERED`).

## 5. The port layer

In C, small, with one implementation per system, and outside mini-C++. Mini-C++ sees declarations
with stated pre- and postconditions:

- memory from the system: reserve, commit, release;
- threads, mutexes, condition variables, the thread's own `Context`;
- clocks, signals and the console's interrupt, output;
- loading a library and calling a function whose signature is known only at run time;
- the registers and bounds of a stack, for a collector that reads one (the mini collector's
  `setjmp(regs)` today).

`#if` is allowed only around whole declarations and only on a fixed list of build switches
(pointer width, threads on or off, debug), so that the reader sees one program per configuration. What
differs by system goes into the port layer. The collector has some 90 `#if`s now.

## 6. What it changes

- **Decided: "pointer arithmetic is left out".** Stays; section 3's operations are added.
- **The runtime's core is written in mini-C++** (decided 2026-12-23), in place of the earlier decision
  for C; the rest stays in Python, the port layer in C. The reasons given against C++ there were its ABI runtime
  (`operator new`, guards of local statics, pure virtual calls) and the need for a C++ compiler. The
  first are not in the subset. The second holds until the translation to C exists.

| | The core in C | The core in mini-C++ |
|---|---|---|
| Built with only a C compiler | at once | when mini-C++ is translated to C |
| Checked by the interpreter | no | from 0.5 |
| Languages in the runtime | C, Python, the C++ layer | mini-C++, Python, the C++ layer; C in the port layer |
| Today's code | rewritten | narrowed file by file, each step tested |
| Compiled into the program with the C++ layer | through a C ABI, or link-time optimisation | directly |

  Why mini-C++: the collector is the code that gains most from an
  interpreter that reports every use after free and every missing root, and because today's
  sources can be moved step by step. The cost is that a C-only distribution waits for the
  translation, which now needs a fixed place in the order of the work; until now it was "any time
  after the reader".

**Later: the VM and its JIT in Python** (the direction, 2026-12-23; after the compiler compiles
itself). The register VM, C++ today, and a JIT would be written in the Python subset like the
compiler. What that needs beyond the subset is this note's system profile: raw words, a frame's
registers, atomic operations, and the port layer for executable memory. The hot loop is the
risk: a `match` on the opcode becomes a `switch`, where the VM now uses computed `goto`. Proposed
way: each instruction's meaning is written once, in Python, and the interpreter's loop, the JIT's
templates and the instruction table are generated from it, so that no fast path has a second copy.

## 7. Until the reader exists

The rules are kept by the build, as far as a compiler can:

- system files are compiled with `-fno-exceptions -fno-rtti -fno-threadsafe-statics` and linked, in a
  test, by the C driver without a C++ library;
- a test reads their undefined symbols: only the port layer's, the core's own and a short list
  of C's (`memcpy`, `memmove`, `memset`, `memcmp`, `memchr`, `malloc`, `free`, and `bcmp`, which clang makes of
  some `memcmp`);
- a test refuses the words that have no place there (`template`, `new`, `reinterpret_cast`, `goto`, `std::`, `[&]`)
  outside `low.hpp`.

The rest (order of evaluation, marks of section 4, blocks' bounds) is found only by review and the
sanitizers until 0.5. Code written before then may need corrections when the reader first sees it.

How far today's sources are from it, by lines that match (0.2):

| | collector | `list.hpp`, `dict.hpp` | `bigint.cpp` |
|---|---|---|---|
| `reinterpret_cast` | 123 | 0 | 0 |
| atomics | 64 | 1 | 0 |
| `std::vector` | 50 | 5 | 1 |
| `std::mutex` and guards | 43 | 0 | 0 |
| templates | 20 | 139 | 0 |
| lambdas | 11 | 32 | 4 |
| destructors | 11 | 0 | 0 |

The big-integer library is nearly inside. The two container headers stay in the C++ layer; their
counterparts are the Python ones. The collector was rebuilt for threads in 0.3 in C++,
not in the system profile.

## 8. To decide

1. ~~The system profile and its closed set of operations~~ (sections 1 and 3): in use, for the core.
2. ~~The core in mini-C++ or in C~~: mini-C++ (2026-12-23).
3. The place of the translation to C in the order of the work. Proposed: directly
   after the reader and the interpreter.
4. Whether the header-only C++ layer may include system-profile functions as `inline` ones (proposed:
   yes, for allocation's fast path and the barrier).
