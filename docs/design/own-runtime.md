# The runtime in Snakehead's own languages, and no libstdc++

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided, K1** (the owner, 2026-12-30, as passed on by the session that coordinates the work: 「K1 にする」). The runtime stays C++, and the border that MIR and other languages call is C. **Section 13 is what holds, with its versions; section 11 says what is left to decide.**
Sections 4 to 10 describe the way that was not taken as a whole, K3; they stay for its parts that may come one by one, and for their measurements. Nothing is built; the trials of section 8 were not kept.
SPEC.md and the notes that are decided are not changed here. Section 11 lists where this page would change them.

What the owner said, as passed on by the session that coordinates the work:

- 「libstdc++なしにしたい、mini c++は生成コードとランタイムのコードのサブセットにする」: no libstdc++, and mini-C++ is the subset that both the generated code and the runtime's code are written in.
- 「ランタイムがmini c++かpythonでか書かれて、snakeheadがコンパイルするかたちにしたい」: the runtime is written in mini-C++ or in Python, and Snakehead compiles it.

Pages on other branches: `ir-layers.md` (`claude/05-bytecode-design`), `mir-routes.md` (`claude/05-mir-step1` and later). "Counted" and "measured" are of `827bbb5d0` (0.4), Linux x86-64, clang 18.1.3 and GCC 13.3. *Est.* is a guess.

The owner later, passed on in the same way: 「ABIが理由でc++をランタイムに入れるのを避けようとしてるが諦めるも選択肢」: C++ is kept out of the runtime because of its ABI, but giving that up is an option too. Section 13 weighs it, and changed what is recommended.

## 1. In short

- **The ABI alone is no reason to leave C++** (section 13). Where it hurts is narrow, and a C border at those places mends it. **Decided: K1**, C++ inside and C at the border; the runtime moves to our own languages part by part, where that part gains by it, and not as a goal with a date.
  Sections 3 to 9 say what the whole way (K3) is and costs, and the points below are of it.
- **To link without libstdc++ is near.** A program calls 23 functions of it. With those written in one file, three programs were linked by the C driver and gave the same output (**measured**).
- **To need no C++ library's headers is the real work**, and it is nearly all in the runtime, not in the generated code. That uses `std::variant`, `std::pair`, `std::tuple` and fixed-width integers, and hardly anything else.
- **The runtime is far from mini-C++ in one respect above all: templates.** 61% of the lines of its headers are in one. Lists, dicts and sets are among them.
- **Templates stay out of mini-C++. The compiler makes the instances**, from containers written once in the Python of the dialect `system`. It makes one for each *representation* of the elements, not for each type.
- **Which language for what**: what is C++ today and is near the subset is narrowed to mini-C++ (the collector, the core). What has to be rewritten anyway is written in Python: containers and the VM in `system`; dynamic code's operations and messages in ordinary typed Python.
- **Snakehead compiles both, by one way in**: a reader of mini-C++ gives the same tree as Python of the dialect `system`. Out come C++ for clang, GCC and MSVC now, and MIR later.
- **Hosts keep a C++ API**, headers alone, outside the subset. It is the one place where full C++ stays.
- **What it gives**, by the trials: unions and tuples compile 4 to 13 times as fast, a list type 7 to 20 times. The speed of programs should not change; it is a condition, not a gain. The size falls little.
- **Order**: the runtime's `.cpp` files first (0.5; no compiler needed), the generated code after the compiler compiles itself, containers in 0.6, the collector and dynamic code after that.

## 2. What "without libstdc++" can mean

| | | today | who gains |
|---|---|---|---|
| **N1** | no C++ library is **linked** | boards without FreeRTOS only ([consoles.md](consoles.md), section 8) | an executable that runs on older systems without `static-cxx = true`; the C heap's end is a fatal error of ours |
| **N2** | no C++ library's **header** is read by the program and the runtime | the core alone | compile time; the same code with libstdc++, libc++ and MSVC's library |
| **N3** | no **C++** but the subset | the core alone | the runtime can be read by Snakehead, checked by its interpreter, translated to C or MIR |

The owner's two sentences together are N3. N1 and N2 are stations on the way, each useful alone. The step from N2 to N3 is the largest.

**Beside the library there is the language's own support** (`libsupc++`, `libgcc`): guards of local statics, destructors of `thread_local`s, `__cxa_pure_virtual`, and `_Unwind_Backtrace`, by which `report.cpp` finds a frame's address. The subset has none of the first three. The last is a function of the port layer; it is C's
interface, and stays.

## 3. What depends on it today

### By the linker

A release build of `print("hi")` needs **23 symbols** of libstdc++ (**measured**): `operator new` and `delete` (3), what headers call where they would throw (7), `std::map`'s tree (5), a guard's two, two clocks, and one each of `std::string`, `std::unordered_map`, `nothrow` and `thread_local`'s destructors.
The objects before linking name 34 different ones, with `std::condition_variable` and `std::thread`.

Of 38 object files 22 name one. The **16 that name none** are the core's ten and six small ones: the core's rules hold.

### By the source

Uses counted in the text, without comments and strings:

| | headers | `src/` | collector | core | `native/` | VM |
|---|---:|---:|---:|---:|---:|---:|
| lines of code | 23,858 | 28,866 | 9,692 | 6,371 | 3,001 | 24,121 |
| `std::` in all | 4,771 | 5,480 | 2,530 | 14 | 397 | 4,110 |
| ... `std::string`, `to_string` | 211 | 986 | 0 | 0 | 39 | 574 |
| ... `std::string_view` | 229 | 776 | 0 | 0 | 31 | 298 |
| ... `std::vector` | 23 | 152 | 53 | 0 | 10 | 145 |
| ... maps, sets, deques | 0 | 22 | 9 | 0 | 2 | 5 |
| ... threads, mutexes, conditions | 1 | 159 | 83 | 0 | 24 | 12 |
| ... atomics and their orders | 132 | 297 | 472 | 14 | 9 | 4 |
| ... `variant`, `tuple`, `pair`, `optional`, `span` | 501 | 107 | 9 | 0 | 6 | 53 |
| ... type traits | 594 | 40 | 20 | 0 | 9 | 119 |
| `template <` | 1,297 | 47 | 55 | 29 | 11 | 121 |
| `if constexpr` | 526 | 8 | 11 | 0 | 4 | 77 |
| lambdas | 196 | 346 | 34 | 0 | 31 | 358 |
| `operator` | 280 | 21 | 52 | 0 | 6 | 10 |
| `virtual`, `override` | 43 | 12 | 0 | 0 | 0 | 4 |
| `reinterpret_cast` | 112 | 132 | 221 | 6 | 17 | 341 |
| `#if` and the like | 284 | 399 | 230 | 23 | 21 | 223 |

Most of what is left of `std::` are names of C's integers and functions (`std::int64_t`, `std::size_t`, `std::memcpy`): another spelling, no dependency. The core's 14 and its 29 templates are `low.hpp`'s operations. The bodies of HACL* and of C libraries are C and not counted.

**By lines, templates are the headers' matter**: 14,560 of 23,998 lines of the headers beside the collector's stand in one, 570 of 34,209 in `src/`. (`list.hpp` 1,850 of 1,906, `dict.hpp` 3,006 of 3,124, `listsort.hpp` 539 of 553; `str.hpp` 544 of 1,140, `int.hpp` 390 of 1,666.)

**C++ exceptions: one.** All is compiled with `-fno-exceptions -fno-rtti`, but for `runtime/vm/verify.cpp`, which refuses an image by a `throw` and also catches `std::bad_alloc`. (Other `try`s in the sources are JavaScript, for the web.)

### By part

| part | what it takes from C++ and its library | how far from mini-C++ |
|---|---|---|
| **generated code** | next table | near in its library, far in its form: templates of the runtime by name, operators, lambdas |
| **core** | nothing | is mini-C++ |
| **`src/`** | text building (`std::string`), growing arrays, locks | middle: no templates of its own, much text |
| **containers, `Any`, `Int`, `str`** (headers) | templates and traits | far; written anew |
| **collector** | atomics, locks, 53 vectors, casts | middle: narrowed file by file ([mini-cpp.md](mini-cpp.md), section 7) |
| **VM** | `std::string` and `string_view`, the runtime's templates at every step | far; `mir-routes.md` has its own plan |
| **host API** | `string_view`, `span`, `optional`, `pair` in signatures; `snakehead.hpp`'s templates | not to be moved (section 7) |
| **port layer** | does not exist as a layer: `<mutex>`, `<condition_variable>`, `<thread>`, `<chrono>`, `<csetjmp>` and system calls stand where they are used | to be made, in C |

### The generated code

3,316 golden files without the standard library's, 541,000 lines (**counted**):

| what | uses | in files | |
|---|---:|---:|---|
| `std::variant`, `in_place_index`, `get_if`, `visit`, `monostate` | 15,319 | | unions, `Optional` |
| `std::pair`, `std::tuple`, `std::get` | 9,335 | | tuples |
| `std::int64_t` and its like | 8,496 | | C's |
| `std::string_view` | 143 | 28 | hosts' strs |
| `std::string` | 13 | 2 | |
| `vector`, `map`, `function`, locks, atomics, algorithms, `new`, `throw` | 0 | 0 | |
| lambdas | 11,293 | 701 | closures, thunks of dynamic code, big constants |
| range `for` | 4,663 | | loops over the runtime's iterators |
| `template` of its own | 138 | 16 | generic functions and classes |
| `virtual`, `override` | 11 | 5 | |

So **its dependency on the library is five names**. Its dependency on C++ is larger: with the standard library's goldens it names some 130 different templates of the runtime (`list<T>` with 577 different arguments, `dict<K, V>` with 316, `make<T>` with 2,142), overloads, operators and constructors.
[mini-cpp.md](mini-cpp.md) says that the program profile *is* what the backend writes. That is not so today, in these points.

## 4. What mini-C++ has to gain

No new idea is needed. Most rows are something that the compiler writes out and C++ did for it.

| C++ today | in the subset | who writes it out |
|---|---|---|
| `std::variant`, `Optional` | **a tagged union**: a struct of a tag and a `union`, whose members are read only behind a test of the tag, as one construct that the interpreter checks. The one real addition: section 2 of mini-cpp.md has no unions | compiler, one for each representation |
| `std::tuple`, `std::pair` | a plain struct with fields `i0`, `i1`, ... | compiler |
| `Int`, `str`, `list<T>` as classes with operators | plain structs of one word or two, or pointers to a struct; `a + b` is `int_add(a, b)` | compiler: it knows the types |
| a call of a template (`make<T>`, `list<T>::append`) | a call of a function with a name of its own, an *instance* | compiler (section 5) |
| overloads, default arguments | a name for each; every argument written | compiler. One table of names is step 2 of `ir-layers.md` |
| lambdas | a function, and a struct of what it captures | compiler; dynamic code's thunks capture nothing |
| references `T&` | pointers, and small structs returned | compiler |
| range `for` | `while` with the iterator's state in locals | compiler |
| base classes, `virtual` | the base as the first member; a table of function pointers in the type's descriptor | compiler |
| local `static` | a file's variable and a test; no guard | compiler |
| the pending exception, roots, safe points, handlers (`SNK_CHECK`, `SNK_KEEP`, `SNK_TRY`, ...) | constructs, as mini-cpp.md section 4 has them. Their C++ stays macros; what they mean is said once | is so |
| `std::string` that is built | a **text builder** and a **growing array** in the core: one type each, no template ([consoles.md](consoles.md), section 8) | by hand |
| `std::atomic`, `mutex`, `thread` | `low::atomic_...`; the port layer's functions | by hand |
| `thread_local` | the thread's `Context`, asked of the port layer once and handed on | by hand; its cost is to be measured |
| `noinline`, `cold`, `always_inline`, a section, later `musttail` | attributes on functions, a closed list | |

Then what [c-core.md](c-core.md) found ("Where the profile was not enough", points 2 to 6 and 8) becomes part of the language: it is in use.

**What stays out**: user templates, overloads, operators, destructors, exceptions, pointer arithmetic, `goto`, as decided.

**What is lost**: the generated C++ reads less like the program. `a + b` of two ints becomes a call, `d[k]` too. [readable-cpp.md](readable-cpp.md) worked for the opposite, so its test's floor (44.2% of windows) will fall. Section 11 asks.

## 5. Templates: the compiler makes the instances

| | T1: templates in mini-C++ | **T2: the compiler's instances** | T3: one body, elements moved by size | T4: the C++ templates stay, outside the subset |
|---|---|---|---|---|
| the reader, the interpreter, C, MIR | each has to do deduction, `if constexpr`, specialisation: C++'s largest part | see plain functions | see plain functions | never see a container |
| speed | as today | as today | a call and a copy by size for each access | as today |
| code | as today | by representation | the least | as today |
| compile time | as today | the least but T3 | the least | as today |
| N3 | in name | **yes** | yes | no |

**Recommended: T2, with T3 for its slow paths.** The decision that templates are left out stays.

**How it looks.** A container is a generic class in Python of the dialect `system`, once: `class List[T]`. The compiler knows every `list[...]` of the program and writes for each representation the functions that are used:

- the **fast paths** (`len`, an element, a store, `append` with room, a loop's step), a few lines each, `static inline` in the unit that uses them;
- the **slow paths** (`grow`, `insert`, a slice, `extend`, a sort's merges) as calls of one precompiled body in the runtime, which takes a *shape*: size, alignment, and functions to trace, to compare and to hash.

**By representation.** All pointers are one, `list[Node]` as `list[list[int]]`; `int | None` is one word. In the goldens 577 list types become 201, 316 dicts 154, 286 unions 97 (**counted**, with a rough rule for what is alike). In one program it matters less: the median has 2 list types and 2 representations, the largest 39 and 23.
A type of its own at run time (a list's `ListKind`, a class's descriptor) stays for each *type*: it is data, not code.

**What exists for it.** The checker has the instances already: `Hir.func.mono` for constrained type parameters, and `instances.ml` proves that there is an end to them. The rest (an unconstrained `def f[T]`) is left to C++'s templates today and moves to the compiler too. SPEC.md 3.2 says "generics as templates": the meaning
stays, the words change.

**What becomes harder.** With separate compilation, the module that uses `Box[int]` needs the body of `Box`: the interface file has to carry the HIR of generic code. And equal instances of two units have to be one: by a name made of the representation, and a definition that the linker merges.

## 6. The runtime's parts: mini-C++ or Python

There are three languages, since "Python" is two here:

| | heap | may use | example |
|---|---|---|---|
| **mini-C++**, system profile | no | raw memory, atomics | the core |
| **Python, `system`** | no, but where it is said | the same operations by the same table | the VM's loop; containers |
| **Python, typed** | yes | all of the above through the runtime, exceptions, str, list | `stdlib/`, 70,900 lines today |

The first two mean the same and are two spellings. **The rule**, proposed:

1. What is C++ and near the subset is **narrowed, not rewritten**. A rewrite of working collector code for its spelling alone buys nothing.
2. What is rewritten anyway is written **in Python**.
3. What may allocate and is no part of allocation itself is **typed Python**, not `system`. It is the shortest and the safest.
4. No part may need what is above it. The order is: port layer, core, collector, containers and str, errors, dynamic operations, standard library.

| part | lines today | language | why, and what is hard |
|---|---:|---|---|
| core: digits, texts of numbers, UTF-8, hashes, output | 7,800 | **mini-C++**, as it is | done, fast, tested |
| collector (both) | 12,900 | **mini-C++**, narrowed | the 53 vectors, 83 locks and the port layer; the interpreter's largest gain. The last part to move to Python, if ever |
| list, set, dict, array, sort | 7,600 | **Python, `system`**, generic | section 5; threads (lock words, `Hides`) and dynamic code's lent lists are the hard parts |
| `Int`, `str`, `bytes` | 9,100 with `src/` | fast paths by the compiler from `system`; the rest **typed Python** over the core | `str.split` and `format` allocate; today they build text in `std::string` |
| exceptions, tracebacks, reports | 6,600 | text builder in **mini-C++** first; what is formatted when nothing is broken in **typed Python** later | a fatal error's report may not allocate, so that part never leaves the core |
| the log | 2,700 | **typed Python**, but for the record's fast path | |
| operations on `Any` (`dynamic*.cpp`, `dynamic.hpp`, `any.hpp`) | 17,500 | **typed Python**, by a `match` on the kind | the largest gain in lines, and the worst risk to speed (section 8, trial 5, shows the kind of cost). The standard library's `_dyn_*.py` show the form |
| `reflect`, `modules`, `jobs`, `threads` | 6,500 | tables: written by the compiler; threads: port layer and **mini-C++** | |
| VM: loop, frames, calls | 17,500 with natives | **Python, `system`** | decided: `mir-routes.md`, V1 and V2 |
| the VM's natives | in it | typed Python, **the same source as the operations on `Any`** | one meaning for compiled dynamic code and the VM: today it is written twice |
| `native/`: zlib, zstd, sqlite3, hashlib | 3,100 | typed Python over `snakehead.ffi` | not urgent; C libraries behind them |
| port layer | new, 1,500 *est.* | **C** | as decided; one file for each system |

(Lines here are the files' whole length, comments too, rounded; section 3 counts lines of code.)

## 7. How Snakehead compiles it

```text
 runtime/*.py (system, typed) --> parser --> H1 --> H2 --+                     +--> C++ (the subset) --> clang, GCC, MSVC, Emscripten    now
                                                         +--> the same passes --+
 runtime/*.cpp (mini-C++) ------> reader ---------> H2 --+                     +--> flat form --> MIR --> C, native, WebAssembly          later
```

- **Mini-C++'s reader gives H2 of the dialect `system`.** Then there is one checker of the rules (what may collect, no heap, bounds), one interpreter and one way to MIR. The alternative, a lowering from mini-C++ to MIR of its own, would be a third front end beside bytecode and H2.
- **Until the reader exists, clang compiles mini-C++ as it is**, by the rules of mini-cpp.md section 7. So nothing below waits for it.
- **When.** The runtime is compiled in the build, by the snakehead that builds the program, and kept in the cache, as its objects are now. The switches (`SNAKEHEAD_INT_BITS`, threads, which collector, a board) are constants for that, and not `#if`s in the output: there are 913 outside the core and the VM's.
- **The start.** A compiler that is written in Python and compiled with this runtime needs it to exist. A release carries the generated C++ of the compiler and of the runtime in its default configuration. The C++ compiler alone builds the first snakehead from it, and that one the rest. A test makes it again and compares it, byte for byte.
- **With MIR**: what is `system` or typed Python goes by H2 like a program does, with no C++ at all. Runtime and program then have to agree on names, layouts and the calling convention with what is still compiled by clang (`mir-routes.md`, section 1). So a layout is said once, in `system`, and the C++ has `static_assert`s made from it.

### Hosts, and exceptions

- **The host API stays C++**, header-only, and is the "C++ layer" that mini-cpp.md section 1 leaves outside. `std::string_view`, `std::span` and `std::optional` stay in it: they are the host's language, are headers alone, and need the host's own library, not one that we link. A program without a host never includes it.
- **The border is C.** For each host function and class, stubgen writes beside the tables of `..._trace.cpp` a thunk of C linkage over plain structs, compiled with the host. Generated code calls the thunk and knows no host's header. A call of a host's small function is then inlined only by link-time optimisation, where today it is always.
  An operator of a host's vector in a hot loop is the case to measure; without LTO it will cost a call.
- **`gc::Ref<T>`, `make<T>` and `list<T>` for hosts** become thin templates over the same shapes and functions. They hold no logic of their own.
- **C++ exceptions**: none cross, as today. Host functions are `noexcept`; one that throws ends the program in the host's own library. A script's exception stays pending in the context, and a host sees it by `snakehead::enter`. `verify.cpp` gets a tested return in place of its `throw`; what a full C heap does there is the fatal error, as everywhere.
- **A host in C** becomes possible, since the border is C. 0.6's libraries for phones want such an interface anyway ([mobile.md](mobile.md)).

## 8. What was measured

On a shared machine with 4 cores, the fastest of 3 to 7 runs, but where it is said; single times vary, some by half.

**1. Linked by the C driver**, with the board's `libstdcxx.cpp` and some 60 lines beside it (a tree's deletion, threads' conditions, guards for one thread), against the usual link. Release profile, stripped:

| | libstdc++ shared | libstdc++ static | none | all static | all static, none |
|---|---:|---:|---:|---:|---:|
| `print("hi")`, bytes | 330,600 | 453,992 | 328,688 | 1,245,152 | 1,162,592 |
| from start to end, median of 400, ms | 2.21 | 1.53 | 1.61 | 1.29 | 1.26 |

A program with `difflib` and `json` (2,077,200 to 2,077,000 bytes) and `bench/vm_jit/mixed.py` print the same with and without, the second in the same times. So **size is no reason** on a PC, and what a start gains `static-cxx = true` gives too.

**2. Headers**, a unit that includes them and nothing else (`-fsyntax-only`, seconds):

| | lines after the preprocessor | clang | GCC |
|---|---:|---:|---:|
| `snakehead.hpp` | 85,181 | 1.31 | 1.05 |
| ... the 45 standard headers it reaches | 63,830 | 0.71 | 0.54 |
| `<cstdint>`, `<variant>`, `<tuple>`, `<utility>` | 13,260 | 0.13 | 0.10 |
| `low.hpp` with C's headers | 1,207 | 0.03 | 0.02 |

**The build uses a precompiled header, so most of this is not saved.** With it, for one unit, in seconds (a single run, two at a time):

| | in all | templates instantiated | code generated |
|---|---:|---:|---:|
| `mixed.cpp`, 792 lines, `-O0` | 1.17 | 0.57 | 0.24 |
| `mixed.cpp`, `-O3` | 2.26 | 0.39 | 1.57 |
| `difflib.cpp`, 8,805 lines, `-O0` | 2.67 | 0.58 | 0.96 |
| `difflib.cpp`, `-O3` | 9.92 | 0.72 | 7.47 |

So the bound for a **dev build** is about half of a small unit's time and a quarter of a large one's. A **release build** gains mostly by code that is not made twice, and that is not known yet.
The runtime itself: the core's units take 0.44 s of compiling for 1,000 lines at `-O2`, nine others of `src/` 2.30 s.

**3. Unions and tuples**: a hundred of each, made and read; one file with `std::variant` and `std::tuple`, one with structs and a tag:

| | seconds, `std::` | seconds, structs | text, `std::` | text, structs |
|---|---:|---:|---:|---:|
| clang `-O0` | 1.87 | 0.14 | 324,446 | 42,868 |
| clang `-O2` | 2.80 | 0.47 | 16,583 | 16,535 |
| GCC `-O0` | 3.04 | 0.22 | 398,462 | 43,900 |
| GCC `-O2` | 2.43 | 0.60 | 26,763 | 23,723 |

**4. Lists**: what one more element type costs, for eight functions (`append`, element, store, `pop`, `insert`, `len`, a walk, a new list). Section 5's form against `snakehead::list<T>`, 31 types of records:

| | `list<T>` | instance with a shape |
|---|---:|---:|
| clang `-O0` | 47 ms, 12.0 KB | 2.3 ms, 1.1 KB |
| clang `-O3` | 104 ms, 2.3 KB | 13.7 ms, 0.7 KB |

The second form is a **lower bound**: no barrier, no tests for threads, no lent lists, no exception; and its slow paths are called, not compiled.

**5. Python against the core's C++**: SipHash-1-3 and the insertion into an index of open addressing, nanoseconds, the best of three runs. "As `system`" is the Python's own steps written by hand over `low.hpp`:

| | typed Python today | as `system` | the core |
|---|---:|---:|---:|
| SipHash of 1,024 bytes | 484 | 261 | 244 |
| SipHash of 13 bytes | 18.5 | 9.2 | 9.1 |
| an insertion, 600,000 ints in 1M places | 7.8 | 4.6 | |

**So `system` can carry the hot parts, and typed Python cannot yet: it takes about twice the time**, for bytes read one at a time, tests for exceptions and polls. That is the measure for what may become typed Python: what is dominated by allocation or by calls, not a loop over memory.

**Not measured**: MSVC, libc++, Emscripten; dynamic code's operations in Python, which matter most; a program's speed with instances in place of templates; the cost of thunks for hosts.

## 9. Steps

Each can be the last and leaves something of use. The condition that holds for all of them: the whole corpus and golden outputs, stress modes and threads' tests pass; **no workload takes more than 3% more instructions**, or its commit says which and why (the rule of [core-tables.md](core-tables.md)).

| | step | done when | needs | lines *est.* |
|---|---|---|---|---:|
| **S0** | **A count that only falls**: a test with section 3's figures for each file, and the list of libstdc++'s symbols that the runtime's objects name | the test is in the CI; a new use fails with its place | nothing | 200 |
| **S1** | **`src/` and the collector without the library's containers**: the text builder and the growing array in the core; maps and sets by them or by the core's tables; locks, threads and clocks by the port layer; no guard, no `thread_local` with a destructor | on Linux the C driver links the corpus, and no object but the VM's names a symbol of libstdc++; `print("hi")` is no larger; error texts are the same to the byte | nothing | 4,000 to 7,000 changed |
| **S2** | **Unions and tuples of the compiler's own**, structs in the generated code. The runtime's templates take them by a small header of ours meanwhile | the generated code names nothing of `std::` but in units of hosts; time to compile the corpus at `-O0` falls, by how much is written down | the lowering in Python | 1,500 to 2,500 |
| **S3** | **`system` from Python** | `mir-routes.md`, step 1 | the compiler compiles itself | there |
| **S4** | **A trial: one container.** `List[T]` in `system`, for floats, for references and for a record, beside `list<T>`, with barrier, threads and slices | speed within 3% of the template's on `bench/`, with clang and GCC; compile time and size measured. **T2 is settled here**; if it fails, T4 | S3 | 1,500 |
| **S5** | **All containers, generics and closures by instances** | the generated code has no `template <`, no lambda and no operator; the reader of S6 could read it | S2, S4 | 8,000 to 12,000 |
| **S6** | **The reader of mini-C++**, to H2, with the rules' check and the interpreter | the core and every golden file are read; the core's tests pass on the interpreter; planted faults (a missing root, a read past the end) are found | S3; S5 for the goldens | 2,500 to 4,000 |
| **S7** | **The collector in the subset** | the reader takes it; stress and threads' tests; pauses as before | S1, S6 | 12,900 narrowed |
| **S8** | **Dynamic operations in typed Python**: a trial first, `add`, `getitem` and an attribute's read | `bench/dynamic` within 3%; then the VM's natives from the same source | S5 | 10,000 to 15,000 |
| **S9** | **`snakehead.hpp` is for hosts alone**; thunks of C linkage | no program without a host includes it; `bench/host_frames` within 3% with LTO | S5 | 2,000 |
| **S10** | **The runtime by MIR** | a program built with no C++ compiler | S5 to S9, MIR's native back end | not known |

**N1 is reached by S1**, for all but a program that holds the VM; **N2 by S9; N3 by S7 and S8.**

**S1 does not ship the board's `libstdcxx.cpp`** to PCs, though it would give N1 at once: it writes members of libstdc++'s own classes (`std::_Rb_tree_...`), so it is bound to one library's insides, and it is for one thread.

**What can go wrong**

- **S4's 3%.** `list<T>` is tuned by hand (2,200 lines), with clang and GCC looked at apart. That a generated form is as good is not known. This is the main risk of the whole plan, so it comes before the large steps.
- **Two of everything while it lasts.** From S4 to S9 there are containers in two forms, with one layout. The shapes are said once and the C++ side checks them by `static_assert`.
- **S8 meets itself**: an operation on `Any` that is written in Python must not be compiled into a call of itself. Its arms have to be typed, and the compiler has to refuse an `Any` operation there.

## 10. Versions

**Not in force**: this is for the whole way, K3. K1 was decided, and the table near the end of section 13 holds.

| | proposed | why |
|---|---|---|
| **0.5**, at any time | S0, S1 | the runtime alone: nothing that the port of the compiler waits for or that changes the generated code |
| **0.5**, after the compiler compiles itself | S3 (decided: V5) | |
| **0.6** | S2, S4 | S2 changes every golden file, so not while the port is compared byte for byte with the OCaml's output. S4 is the same work that the VM's loop asks of `system` (`mir-routes.md`, step 3) and shares its answers |
| **0.7** | S5, S6, S9 | |
| **after it** | S7, S8 | S8 with the VM's natives (`mir-routes.md`, step 7), which have no version either |
| **open** | S10 | it needs all the rest |

**0.6 is full already** (the optimising JIT with all that comes before it, the VM's loop). S2 and S4 are the least that keeps the direction; either can move to 0.7 without holding up the JIT.

**This moves one thing back.** mini-cpp.md has the reader and the interpreter in 0.5. Here the reader comes when `system` exists, since it writes that dialect's tree.

## 11. Decided, and left to decide

**W0. K1: decided** (「K1 にする」), of K0 to K3 in section 13. What that makes of the questions that were asked for K3:

| | question | with K1 |
|---|---|---|
| **W1** | What is "without libstdc++"? | **settled**: libstdc++ stays in the runtime, and is linked statically where a program is shipped (macOS has only the shared one). No type of `std::` crosses the border |
| **W2** | Templates: in the language, or instances made by the compiler? | **not needed now**. Containers and user generics stay C++ templates, and SPEC.md 3.2 stays as it is. It comes back only if S4's trial succeeds |
| **W3** | Which language for what? | **not needed as a rule for the whole runtime**. What was decided apart stays: the core in mini-C++, the VM and later its natives in Python |
| **W4** | Does mini-C++ stay a language that people write? | **settled**: yes, for the core, which clang, GCC and MSVC compile. Whether it gets its reader is L1 below |
| **W5** | Generated C++ that reads less like Python? | **not needed**: operators, lambdas and `list<T>` stay. S2 changes unions and tuples alone |
| **W6** | Versions | **settled**: section 13's for K1 |

**Left to decide**, none of it in the way of 0.5's step:

| | question | recommended | by when |
|---|---|---|---|
| **L1** | mini-cpp.md has the reader of mini-C++ and its checking interpreter in 0.5. K1 needs neither | **not in 0.5**; again when S4 is known, or if the collector is to be checked by it | before 0.5's plan is fixed |
| **L2** | Is the static libstdc++ the default of a release build on Linux, or stays it `static-cxx = true`? | **the option stays**; the default for what is packed to be shipped (`--pack`, and 0.6's library for Android, which [mobile.md](mobile.md) has so already) | 0.6 |
| **L3** | Hosts in other languages or with another compiler: when do they get the thunks of C linkage? | with 0.6's C interface for phones, by the same generator; not for C++ hosts of the same build, which lose nothing today | 0.6 |
| **L4** | Runtimes compiled beforehand, so that a user needs no C++ compiler | not before a program can go by MIR as a whole | after MIR's native back end |

**What changes in decided texts**: SPEC.md nothing, and `ir-layers.md` and `mir-routes.md` nothing. In mini-cpp.md the reader's version, if L1 is taken as recommended; and its sentence that mini-C++ is what the backend writes is not so, and K1 does not aim at it (section 3).

## 12. What is not known

- Whether the figures of section 8 hold with MSVC, libc++ and Emscripten. On macOS libc++ is a part of the system, so N1 gives nothing there.
- Whether the estimates of section 9 are right. Only what exists was counted.
- How much a release build's time falls, and whether instances by representation make programs smaller: S4 and S5 measure it.
- What a debugger shows of a container that is plain functions; today's pretty printers know the templates' names.
- What the lock-free reads of shared lists and dicts need of `system` beyond the atomics.

## 13. Or keep C++: what the ABI really stands in the way of

Four ways, each with all of the one before it:

| | |
|---|---|
| **K0** | as today: the runtime is C++, and what calls it is C++ compiled in the same build |
| **K1** | C++ inside, **C at the border**: what is called from anything but our own C++ has C linkage, plain structs and no type of `std::`. libstdc++ stays, linked statically where a program is shipped |
| **K2** | K1, and libstdc++ is not linked and not named in the generated code: S1 and S2 |
| **K3** | the runtime in mini-C++ and Python: this page's sections 4 to 9 |

### What was looked at

**How values are passed**, from the object code of `T f(const T*)` with the runtime's own types, x86-64 Linux, clang and GCC (**measured**):

| | |
|---|---|
| `Int`, `str`, `bytes`, `list<T>`, `dict<K, V>`, `fn<...>` | in one register, as a C struct of one word |
| `Any`, `Optional<Int>`, `Optional<double>`, `std::variant<Int, str>`, `std::pair<str, Int>` | in two registers, as a C struct of the same fields |
| **`std::tuple<...>`**, even of one float | **in memory**, by a hidden pointer; and `tuple<bool, i64, double>` lies backwards, the float at 0 and the bool at 16 |

So **on Linux all of the runtime's own types are C structs already**, as far as a caller can tell. With other targets, by clang's code for a struct with constructors and the same without (**measured**, on models of `Int` and `Any`; MSVC itself was not tried):

| target | a one-word class with constructors, returned | a C struct of one word |
|---|---|---|
| Linux and macOS on x86-64 and arm64, WebAssembly, Cortex-M, MIPS | as the C struct | |
| **Windows**, x64 and arm64 | **by a hidden pointer** | in a register |

There the class differs from its C struct. It also costs: on Windows each function that is not inlined and returns an `Int`, a `str` or a list does so through memory.

**Names.** The runtime's objects export 1,468 functions, 1,320 with C++ names. 187 of these have a type of `std::` in them, 158 times a `string_view`.

### Where the ABI is met

| place | is it a problem today | what exactly |
|---|---|---|
| **hosts**, compiled in the same build | no | one compiler, one library |
| **hosts** with a compiler or library of their own | yes | clang with GCC on Linux works. libc++ against libstdc++ does not link (`std::__1::string_view` is another name). On Windows MSVC and MinGW do not mix, nor MSVC's debug and release libraries. A host in C, Rust, Swift or Kotlin has only `host.h` |
| **plug-ins as bytecode** | no | an image has no ABI; that is the way that was decided |
| **plug-ins as compiled code** | does not arise | [loading.md](loading.md), sections 4 and 5: none are shipped, and a development build's use the same toolchain, checked by a key. If they were shipped, K1 would not do: layouts of objects would have to stay the same between versions, in any language |
| **the VM's JIT** | no | it calls helpers `uint64_t (*)(Word*, ...)` by address, and `runtime/vm/jit/abi.hpp` has the layouts as plain structs, held to the C++ by `static_assert`. This *is* K1, and it works |
| **MIR, ahead of time and in the JIT** | will be | see below |
| **several compilers** for one program's parts | no | the build uses one. Between clang and GCC the types above are passed alike |
| **boards** | no | one toolchain compiles all. Their trouble is the library, not the ABI, and `bare/libstdcxx.cpp` mended it |
| **an older system** | yes, small | the shared libstdc++ has to be as new as the build's: `print("hi")` asks for `GLIBCXX_3.4.31`, which GCC 13 brought. `static-cxx = true` mends it, for 123 KB |
| **CPython's bridge, `snakehead.ffi`** | no | C on both sides |

**MIR is the only place where it will hurt**, in five points:

1. **Names**: a mangled name can be written down, but by two schemes (Itanium's, MSVC's), and those with `std::` differ between libraries. *C linkage mends it.*
2. **Values**: `std::tuple` everywhere, and one-word classes on Windows. *Plain structs mend it.*
3. **Layouts of `std::variant` and `std::tuple`** in lists and fields belong to the library, and another library may choose otherwise. *Our own structs mend it (S2), or a rule that MIR leaves such functions to C++.*
4. **Virtual calls** (iterators, function values): the place of the table's entries is the ABI's. *A C function for each (`next`, `call`) mends it.*
5. **Templates have no code to call.** MIR needs `list<Node*>::append`, and unless C++ made that instance there is nothing. **This is no question of the ABI, and no border mends it.** Either instances are made beforehand for the common representations (words, floats, references, `Any`, bools), or C++ writes for each program those that MIR asks for, or a container is
   written once in `system` (sections 5 and 6).
   In the goldens' list types, `Int`, `str`, `Any`, references, floats and bools are the bulk (counted by program); records and tuples are the tail.

MIR has a sixth wish that is about speed: the bodies of small operations, to take them in. It has them by its own `py::..` ops, whatever the runtime is written in.

### What each way solves

| | K0 | K1 | K2 | K3 |
|---|---|---|---|---|
| hosts with another compiler or language | no | **yes**, by thunks | yes | yes |
| MIR's calls of what is not a template | only on one platform at a time | **yes** | yes | yes |
| MIR and unions, tuples | no | functions with them go by C++ | **yes** | yes |
| MIR and containers | no | made beforehand, the tail by C++ | the same | **yes** |
| older systems | by `static-cxx = true` | the same | **yes** | yes |
| boards | done | done | without the board's own file | the same |
| the user needs **no C++ compiler** | no | **yes, with runtimes compiled beforehand** for each target, for programs that MIR can take whole | the same | yes, for any target MIR has |
| time to compile the generated C++ | | | **unions and tuples** | containers too |
| Snakehead's own checker over the collector | no | no | no | **yes** |
| dynamic operations written once, for the VM and compiled code | no | no | no | **yes** |
| shipped compiled plug-ins | no | no | no | no: they need layouts that are frozen |

**What it takes** (lines, *est.*):

| | |
|---|---|
| K1 | 2,000 to 4,000: C entries for the functions that MIR calls (585 natives have names today, a part is enough at first), made from the one table of `ir-layers.md` (its step 2) and not by hand; layouts as in `jit/abi.hpp` |
| K2 | 5,500 to 9,500 more (S1, S2) |
| K3 | 35,000 to 50,000 more, with the collector and dynamic operations |

**What stays with K1**: a C++ compiler builds the runtime, on our side or the user's; full C++ in it, read by clang alone; the pending question of the containers' tail; containers and dynamic operations written twice, for C++ and the VM.

### Decided: K1, and parts of K3 where they pay

- **The ABI's problems are few and are solved by K1** at about a tenth of K3's work or less. The JIT shows the form. So "because of the ABI" should not be the reason for K3.
- **What K3 alone gives** is other things: one source for the VM's operations and compiled ones, the checking interpreter over the collector, containers that MIR can make for any type. Each is worth its own decision, and each has its own trial (S4, S8).
- **What is decided already fits K1**: the VM in Snakehead (V1, V2), `system` (V5), the core in mini-C++. The core is a C border already.
- **S2 is worth doing in any case**: it mends points 2 and 3, and its trial gave the clearest gain in compile time.
- **S1 loses its hurry.** A static libstdc++ costs 123 KB, and nothing else depends on it. Its text builder is still worth having for boards.

**The versions with K1** hold:

| | with K1 (decided) | with K3 (section 10), for comparison |
|---|---|---|
| **0.5** | S0, as a list of what the border may name; the one table of built-ins (`ir-layers.md`, step 2, decided) carries the C names | S0, S1, S3 |
| **0.6** | C entries for what the optimising JIT calls; S2; S4's trial, as the VM's loop wants `system` measured anyway | S2, S4 |
| **0.7 and later** | what S4 and then S8 say | S5 to S9 |

**If S4 fails**, K1 is where it stays: C++ containers with instances made beforehand. **If it succeeds**, containers go to `system` for MIR's sake, and the rest of K3 is open as before.

**What would open the question again**: a wish to compile for targets for which no runtime can be compiled beforehand and no C++ compiler is at hand, or that all of the runtime be read by Snakehead for its own sake.
