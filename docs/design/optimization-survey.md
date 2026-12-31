# What other compilers optimise, and what of it is left for Snakehead

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: measured** (2026-12-31, commit 79397b74e with `bench/instructions.py` of `claude/05-perf-base`). A survey: the compiler was not changed.

The optimisations of OCaml (Closure, flambda, flambda2), the JVM (HotSpot's C2, Graal) and a few others (V8, PyPy, GHC, MLton, Swift, Go, CPython 3.11+),
each with where Snakehead stands. What nobody works on and might pay was measured by hand: sources or the runtime were edited, and the edits are not
kept. The limits set beforehand hold: the collector stays exact, the benchmarks are not rewritten, and results stay CPython's.

## What to do, in order

"At most" is the figure of the edit, which a compiler reaches in part. Instructions and time are changes against today.

| | Optimisation | From | Helps | At most | Work |
|---|---|---|---|---|---|
| 1 | **The short case of a function that calls itself, in the caller** (partial inlining) | Graal, GCC, GHC's worker/wrapper | Permute, Towers | Permute **-46%** time with hints, **-38%** without; Towers **-17%** | small to middle, after the inliner |
| 2 | **A copy of a function for each function it is given** (`for_each(lambda ...)`) | flambda2, MLton, GHC, Graal | callbacks: DeltaBlue, Havlak, CD | without hints DeltaBlue **-22%**, Havlak **-18%**, CD -7%; with hints Havlak -3%, CD none | middle, with the inliner |
| 3 | **A loop without tests behind one test** (loop predication, range check elimination), for lists | C2, Graal | Sieve, loops over lists | Sieve **-52%** | middle; the ranges first |
| 4 | **Constant displays made once** (lifted constants): `{"n": 1}[k]`, `k in {1, 3}`, `f(x) in [1, 3]` | flambda, CPython's peephole | tables written where they are read | kernels: 991 instructions to 34, 1401 to 15, 71 to 15; none in are-we-fast-yet | **small** |
| 5 | **An exception caught in the function that raises it, as a jump** | OCaml's static exceptions, C2, Graal | `try: d[k] except KeyError`, `raise` under a `try` | kernels: 495 to 16, 635 to 54; across a call 577 to 16 | small for the local case, middle for calls |
| 6 | **Fewer tests in the write barrier** | C2 and G1 (barrier elision), Go | programs that store references | Richards -4 to -15%, Towers -8% | flag: small; the rest middle |
| 7 | **Builds from a recorded run**: the calls' targets for our own passes | C2, Graal, V8, PyPy | calls whose target is a value, code layout | `--pgo` as it is today: Json -18%, Richards -15 to -20%, Havlak -17% | large, after 1 and 2 |
| 8 | **The place of a constant key kept at the read** (`row["x"]`) | V8, PyPy, CPython 3.11 | dicts used as records | kernel: 569 to 26 as a class; a kept place perhaps a third of 569 (estimated) | middle |

**Not worth it**: virtual calls made direct over the whole program. That is built already, and what is left is nothing (below).

## How it was measured

clang 18, `--release`, a shared cloud machine of 4 cores. Instructions are callgrind's, of one iteration. Time is the fastest of 9 runs in turns, start of the program included;
under 5% it says nothing. are-we-fast-yet's programs check their own results, and each was right in every edit. The kernels are small loops, in instructions a round
with what the loop itself takes (about 10 to 30).

### 1. The short case in the caller

perf-experiments.md (on `claude/05-perf-base`) found in a C++ model that Permute's time is in the registers its shortest calls save. Here the
edit went through the compiler: `n == 2` in `_permute` does the two calls with `n == 1` itself, and `disks == 2` in `_move_disks` likewise.

| | instructions | time |
|---|---:|---:|
| Permute, hints | -46.8% | -46.2% |
| Permute, no hints | -44.6% | -37.8% |
| Towers, hints | -12.7% | -17.2% |

By hand the test is on the caller's own argument; a compiler writes the callee's test at each call, which is one comparison more. Permute was 4.6 times C++ with hints, so this
alone would bring it to about 2.5 (reckoned, not measured beside C++).

A pass: a function on a cycle of calls whose body begins with a test, one side of which calls nothing on the cycle. That side goes into each caller, the rest stays a function. The depth
is still to be tested there, so that `RecursionError` comes where it did, and a traceback names the function. It is the inliner with half a body, so it belongs to
`claude/05-inline-aot` as its next step.

### 2. Functions given to functions

The loops of `for_each` were written where they are called, with the callback's body in them.

| | instructions | time | indirect calls |
|---|---:|---:|---:|
| DeltaBlue, no hints | -24.1% | -22.3% | -57% |
| Havlak, no hints | -9.6% | -17.9% | -24% |
| CD, no hints | -11.2% | -7.4% | -31% |
| Havlak, hints | -7.4% | -2.6% | -12% |
| CD, hints | -3.0% | +2.8% | -7% |

`for_each` itself is small and could be put into its callers whole; what has to be new is that the parameter `fn` is then known to be that closure, and its body goes in too, with the names it captured as plain locals.
Copies of the container for each type of its elements gave DeltaBlue 1.7%, so the callbacks are what was in the way. `claude/05-faster-than-node` works on DeltaBlue: to be agreed with it.

### 3. Loops without tests

A test before Sieve's loops that `size` is the length of `flags` and small, which the relations then use: -60.7% instructions, -52.4% time. By hand it raises, and so is not the program; the compiler would keep the loop as it is behind
the test, as `quick.ml` does for arrays of floats and `bounds.ml` for ints. What is missing is that form for a `list`: the length, the address and the kind of the items read once for a block of rounds. Taking every bounds
test away without copying loops gives Sieve -32% and the mean of the suite 5 to 6% (perf-experiments.md), so few programs gain, and those a lot. `claude/05-typed-speed` has the ranges that decide which loops still need it.

Two kernels say the same of nested loops: writing `out[y * g.w + x] = g.cells[y * g.w + x] + 1` with the fields and the lengths read once takes 63 instructions to 31; a product of matrices as lists of lists, with the row
read once, 13.1 to 9.1.

### 4 and 5. Constants and exceptions

| kernel | as written | by hand | |
|---|---:|---:|---|
| `{"n": 1, "e": 2, "s": 3, "w": 4}["s"]` | 991 | 34 | the dict in a module's name |
| `k in {1, 3, 6}` | 1401 | 15 | `k == 1 or ...` |
| `i & 7 in [1, 3, 6]` | 71 | 15 | the same |
| `k in (1, 3, 6)`, `w in ("if", "for")` of a name | 15, 29 | 15, 29 | built already |
| `p = (2, 3, 5, 7)` | 40 | 34 | |
| `raise ValueError` caught in the same function, every other round | 495 | 16 | an `if` |
| `d[k]` with `except KeyError`, every other round missing | 635 | 54 | `d.get(k)` |
| `raise` in a function called, every other round | 577 | 16 | |
| `int(s)` with `except ValueError`, every other round failing | 1117 | 151 | `s.isdigit()` first |
| `next(it)` with `except StopIteration` | 64 | 28 | `for` |

The set and the dict are safe to make once where nothing but a look-up sees them: `in` or a subscript directly on the display, with constants in it. `x in {...}` is what linters
ask people to write, and it is the slowest form here. A dict that is only read could also become comparisons.

A raise that a handler of the same function catches needs no exception object where the handler has no name for it (`except KeyError:` without `as`, and no bare `raise` or `sys.exc_info()` in it), and the handler raises nothing itself, whose `__context__` would be the first. A look-up in a dict under such a handler is `find`, and a jump where there is nothing.
The VM's exceptions are another session's; this is C++ alone.

### 6. The write barrier

Each store of a reference asks whether a mark is under way: the heap of the thread is loaded, then its flag. The runtime was built with that answer always no, against one without collections.

| | without the test, instructions | time | one plain global flag, and none for `None`: instructions | time |
|---|---:|---:|---:|---:|
| Richards, hints | -14.0% | -4 to -7% | -2.9% | -2.5% |
| Richards, no hints | -13.2% | -13 to -15% | -3.0% | -2.2% |
| Towers, hints | -8.1% | -8 to -9% | -4.1% | -1.8% |
| Json, no hints | -3.4% | -5% | | |
| Havlak, CD, Storage, hints | -2 to -4% | none | | |

The flag is one edit of `gc.hpp`, right only in a program with one heap and one thread. The larger part needs the compiler: a mark begins and ends only where a collection may step, so of several stores between two such places one
test serves all, or two copies of a short stretch, one of them plain. The barrier stays as exact as it is.

### 7. A recorded run

`--pgo` exists and hands clang's counts to clang. Trained on the program itself:

| | instructions | time | indirect calls |
|---|---:|---:|---:|
| Json, no hints | -15.1% | -17.5% | none fewer |
| Richards, no hints | -16.9% | -20.4% | -81% |
| Richards, hints | -18.4% | -14.8% | -93% |
| Havlak, hints | -6.7% | -17.1% | -55% |
| Towers, hints | -20.3% | -9.0% | |
| Permute, hints | -2.3% | -8.7% | |
| CD, hints | -7.8% | -7.4% | -69% |
| DeltaBlue, no hints | -7.0% | -1.8% | -52% |

So part of what a record gives can be had today. What clang cannot do with it is take out our tests, frames and boxes in what it inlines, which is why DeltaBlue gains 2% here and 22% by hand. The types a record would tell are mostly found
without one now: code without hints takes 0 to 39% more instructions than the same with hints (Richards 33%, CD 39%, Havlak 19%, the small programs 0 to 11%; Storage takes fewer). The record is worth building for the choice of what to
copy in 1 to 3, and for programs whose data come from outside (rows of JSON), of which the suite has none.

### Virtual calls

A method is `virtual` in the C++ only where a class below overrides it, so the analysis of the class hierarchy that C2 does is built. Clang's own for the whole program (`-fwhole-program-vtables`) changes Richards by 0.0%, DeltaBlue by
0.2% and CD by 0.7% in instructions, and no time. Of the indirect calls that remain (3 to 10 in 1000 instructions) most are function values, which 2 and 7 are for.

## The whole list

### Built

| Optimisation | In other compilers | Here |
|---|---|---|
| Class hierarchy analysis, direct calls | C2, Graal, Swift | `virtual` only where overridden; `known_classes.ml` for an `Any` of up to 3 classes |
| Inline caches | V8, HotSpot, PyPy | the records of places in dynamic code; `known_classes.ml` before them |
| Escape analysis, objects in the frame | C2, Graal, Go | `escape.ml` |
| Objects made and used in one function as values (partial escape analysis) | Graal, flambda2 | `twin.ml`, for small functions of dynamic code; not in general |
| Unboxed numbers, several results in registers | flambda2, GHC | typed C++; a tuple as a result costs nothing (kernel: 18 instructions, 19 by hand) |
| Copies of a function for each type | MLton, .NET, Rust | the instances of inference and of generics |
| Copies for a constant argument | flambda, GCC | `const_params.ml`, for formats and names of attributes |
| Deforestation, fusion | GHC | `fuse` |
| Strings added in one step | C2, javac | `concat`; `+=` in place |
| One look-up for two (`d[k] = d.get(k) + 1`) | | `probe` |
| Loops versioned by a test | C2, Graal | `quick.ml`, `bounds.ml`, `typed_loops.ml`: arrays of floats, ints, dynamic loops |
| Polls once in a block of rounds (loop strip mining) | C2 | counted loops (`range_block_end`) |
| Matching by size before comparing | OCaml's string match | a chain of `==` on strs: 42 instructions for 12 words, and splitting by length by hand is no better |
| Dead code by constant conditions | all | `simplify` |

### Being worked on

| Optimisation | In other compilers | Where |
|---|---|---|
| Inlining before the analyses | flambda, C2 | `claude/05-inline-aot` |
| Ranges over the whole program, bounds tests proven away | C2, Graal, GCC | `claude/05-typed-speed` |
| Fewer allocations, objects inside their owners, regions | flambda2, Graal | `claude/05-havlak-cd` |
| Types without hints, containers for each type of element | V8, PyPy | `claude/05-faster-than-node` |
| Generators as loops | Graal, Rust | `claude/05-gen-for` |
| Machine code while running | all JITs | `claude/05-mir-objects` |
| Cost of an allocation, when to collect, generations | OCaml, JVM | `claude/05-gc-speed`, `claude/05-gc-experiment` |
| Outlining, equal functions merged | Swift, LLVM | `claude/05-codesize` |

### Not begun, and small

| Optimisation | In other compilers | At most | Verdict |
|---|---|---|---|
| A call of itself in `return`, as a loop | OCaml, flambda's loopify, GCC | List -6% instructions, -12% time | later: the depth has to be counted still, for `RecursionError` |
| A jump by the class for `match` over many classes | OCaml, Scala | kernel of 12 classes: 60 to 38 instructions | later: compilers and interpreters written in Python would gain; not measured on one |
| The key `(x, y)` of a look-up without making the tuple | flambda2, Graal | kernel: 123 to 74 with an int as the key | after `claude/05-havlak-cd` |
| Facts told to clang (a list's length and address do not change in the loop) | GHC, Rust's `noalias` | in [performance-budget.md](performance-budget.md), item 6, estimated | with 3, which gives most of it |
| One test for several allocations in a row | OCaml | the experiment with runs of free cells gave 0 to 7% | not alone |
| The pending exception in a register | Swift | no test at all: -3 to -4% in the mean | no: every call's convention for little |
| Uninitialised or unused fields and parameters removed | flambda, GraalVM's native images | not measured | no: clang removes the parameters, and `vars()` sees the fields |

### Left out, as clang does it

Each works on what the C++ says, and needs nothing that clang does not see.

| Optimisation | Why it is not ours |
|---|---|
| Register allocation, instruction selection and scheduling | the back end's work alone |
| Common subexpressions, constant folding, copies, dead stores, on locals | clang has SSA of all locals; the tests we write are what blocks it, and those are above |
| Loop unrolling, peeling, vectors (superword) | done once the tests are gone; tried by hand in [faster-than-node.md](faster-than-node.md) |
| Division by a constant, `x * 2` as a shift, `sqrt` and `abs` as instructions | clang's own patterns |
| Tail calls between C++ functions | done where no destructor waits; the others are the frame's, above |
| Layout of cold blocks | from `[[unlikely]]` and, with `--pgo`, the counts |
| Unused parameters and functions, across modules | ThinLTO |

### Left out, as they do not fit

| Optimisation | Why |
|---|---|
| Leaving compiled code for the interpreter (deoptimisation) | the C++ has no such way out; the general copy behind a test takes its place. The JIT has its own |
| Locks removed or joined | programs hold few; the tests of shared objects are off without threads |
| Fused multiply-add, sums of floats in another order | other results than CPython's |
| References of 32 bits | not measured; it would touch every host's and extension's pointers |
