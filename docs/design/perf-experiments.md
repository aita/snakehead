# Five ideas for speed, measured before they are built

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: measured** (2026-12-31, commit 79397b74e). A measure that commits can be compared by is built
(`bench/instructions.py`). Of four ideas tried by hand with it, one is worth building: inlining in the compiler. The last sections are the distance to C++ with hints, and a region for Havlak, and why Permute is slow.

The programs edited for this page are not kept. The compiler was not changed.

**The programs with hints here were rewritten, not only hinted**: `bench/awfy` then had asserts, other tests of None and in CD and Havlak other containers beside the hints, and `bench/instructions.py` ran Havlak's search once more and not 50 times. Since 2026-12-31 a benchmark's
program with hints is the original and its hints, no more ([bench/ORIGINALS.md](../../bench/ORIGINALS.md)), and its figures are in
[bench/README.md](../../bench/README.md); those below are of the older programs.

## The verdicts

| Idea | At most, instructions | Verdict |
|---|---|---|
| Inline small methods in the compiler, before its analyses | typed: Towers -25%, Queens -20%, Permute -7%; without hints -15%, -16%, -7% | **build it**, callees that call nothing first |
| A list held inside its owner (Havlak's `Vector`) | about -5% | not for this |
| A container class copied for each type of its elements (DeltaBlue's `Vector`) | -2% | not in this form: the callbacks are first |
| The native stack scanned conservatively, no shadow stack | -8.3%, the mean of the 14 programs without hints | dropped: under the 10% set beforehand, and the collector stays exact (decided 2026-12-31) |

## The measure

`python bench/instructions.py` runs are-we-fast-yet without hints and with them, and ten small programs of `bench/`,
under callgrind at small sizes: instructions, and the misses of two simulated caches (32 KB, 1 MB) that are the same on every
machine. `--json` keeps the figures, `--against` compares with them, `--tree` measures another checkout. Counted twice,
the 14 programs without hints gave the same instructions within 0.3%, and the same cache misses within 1%. Havlak moves by
up to 2% when the machine is busy, as the collector's steps are cut by the clock.

Two things to know when reading it:

- Instructions are not time. Permute with hints, inlined by hand, takes 7% fewer instructions and 13% more time.
- A program that collects is counted from one iteration to the next, and where the marks fall moves with any change.
  Havlak's edits below are 19% or 34% apart by which iteration is counted.

`--switch` takes one mechanism out of a copy of the runtime. The change in instructions, the geometric mean, and the
programs it matters most to:

| Without | 14 without hints | 12 with hints | the most |
|---|---:|---:|---|
| collections (`no-gc`) | -5.8% | -10.2% | with hints: Havlak -42%, Storage -39%, CD -22% |
| the shadow stack's frames, against `no-gc` (`no-frames`) | -8.9% | -6.6% | without hints: DeltaBlue -20%, List -19%, CD -16%, Permute -15% |
| the depth count and the stack test (`no-depth`) | -3.8% | -4.4% | Towers -14%, Richards -14% with hints |
| the pending-exception test after a call (`no-raised`) | -3.5% | -3.1% | Queens -14% |
| a list's bounds test (`no-bounds`) | -5.3% | -5.8% | Sieve -32%, Queens -16% |
| big ints (`int = "native"`) | -16.5% | -18.9% | Permute -60%, Sieve -29%, Queens -29% |

The suite's programs check their own results, and each was right in every one of these builds. Ints stay the first cost by far, as
[performance-budget.md](performance-budget.md) found for typed programs; code without hints is no different. CD without hints
takes 7% more with `int = "native"`, and Bounce 5 to 7%: not looked into.

## Inlining by hand

`_swap` of Permute, `get_row_column` and `set_row_column` of Queens, and `_move_top_disk` of Towers with the two methods it
calls were written into their callers. Nothing else was changed. Times are the fastest of nine runs in turns, on a shared machine.

| | instructions, no hints | with hints | time, no hints | with hints |
|---|---:|---:|---:|---:|
| Permute | -7.1% | -6.8% | -2% | +13% |
| Queens | -15.8% | -20.3% | -23% | -22% |
| Towers | -14.9% | -24.6% | -18% | -31% |

Clang inlines small functions already. What it cannot do is take out the exception test, the depth count and the frame that
the lowering wrote before it, which is what the edit removes. This is a gain of a pass that only inlines: with it, later
analyses (ranges, claims of no exception) see more, which is not in these figures.

To build: start with a callee that calls nothing of the program's. Such a function counts no depth today, so
`RecursionError` stays where it is; in these programs only `_move_top_disk` is not one. The traceback must still name
the inlined function and its line. Permute's time is to be understood first, and is a reason to leave a function that calls itself more than
once as it is until then.

## A list inside its owner

Havlak with hints. Three edits, in instructions of one iteration, its start included:

| | instructions | without collections |
|---|---:|---:|
| as it is | 157.6M | 108.9M |
| A: `Set` and `IdentitySet` hold the `Vector`'s fields themselves | -2.4% | -2.6% |
| D: `Vector` as it would be written in Python: no slots of `None` made ahead, `append` and `len` | -29.9% | -28.5% |
| B: as D, and each `Vector` is a list, its methods functions | -42.9% | -43.4% |

A takes away one object of the same algorithm, for each of some 10,400 sets: 370 instructions an object. A list held inside
its `Vector` would take away about 20,800, so about 5% (an estimate from A's figure; the layout itself was not built). The 15 to 30%
that was hoped for is not there.

D and B are large, and no compiler's to take: they change what the program does. They say that Havlak's distance to
C++ is first the suite's own `Vector`, and that a list used directly is cheap here. In time: A -2%, D -36%, B -51%.

## A copy of the container for each type of element

DeltaBlue without hints. `Vector` was copied by hand for the constraints, the variables and the dictionary's keys.

| | instructions |
|---|---:|
| three copies, in modules of their own | -1.7% |
| the same, 100 inner iterations with the start | -1.3% |
| the same, the classes' names made public but for `_Strength` | -1.8% |
| the copies inside deltablue.py | +10.4% |

The time did not change. The copies' elements stay `Any`, for three reasons `SNAKEHEAD_DYNAMIC_WHY=1` gives:

- `for_each` and `has_some` take closures of several signatures, and the callback's parameter has no type
  ("cannot infer one signature for Vector.for_each"). for_each is 12% of the program and its closures 8% and more.
- `[None] * size` is a list of `Any` ("a list of None is not supported").
- `som.vector` may not name `_Variable`, which is private to `deltablue`. With public names this went, and
  the count did not change.

A version with every type given, for the bound had inference succeeded, did not compile: a generic class's instance cannot pass
through an `Any`. By the profile, the code that handles `Any` (`dynamic.hpp`, `any.hpp`, `dynamic.cpp`) is 19% of the
instructions, about 23% without the program's start. So the 1.5 to 2 times that was hoped for is not there from this alone.
The callbacks' types and `[None] * n` are the things to look at before copies of classes.

**A bug met on the way**: with `_Strength` renamed `Strength` and nothing else, compiled DeltaBlue fails with
`AttributeError: 'int' object has no attribute 'weaker'`, where CPython runs it. Not looked into.

## No shadow stack

`no-frames` keeps the safe points, as a conservative scan needs them, and links and fills no frame. Both sides run without
collections, so what tracing the frames costs is not counted, nor what a scan of the stack would.

| without hints | against `no-gc` | of the whole program, collections included |
|---|---:|---:|
| DeltaBlue | -19.8% | -19.8% |
| List | -19.0% | -19.0% |
| Permute | -14.7% | -14.7% |
| CD | -15.8% | -12.4% |
| Richards | -12.0% | -12.0% |
| Havlak | -11.6% | -9.2% |
| Json | -8.0% | -8.0% |
| Towers | -6.6% | -6.6% |
| Storage | -8.6% | -6.0% |
| Bounce, Queens | -2.8% | -2.8% |
| Sieve, Mandelbrot, NBody | 0 | 0 |
| **geometric mean of the 14** | **-8.9%** | **-8.3%** |

The rule set beforehand was to drop it under 10%. It would also cost a second way for WebAssembly, whose stack cannot be scanned.
Five programs are over 10%, and part of that can go with exact roots: inlining removes frames, and so do types in place of `Any`.

## Against C++, with hints

The goal for programs with hints is 1.2 to 1.5 times C++ (decided 2026-12-31), without a change to the programs. `--cpp` counts the
suite's own C++ (clang -O3 -flto, no `-march`), whose ints have 32 bits and whose arrays, reached by `at()`, are tested too.
Time is the fastest of nine runs in turns.

| | time | instructions | collector | ints | bounds | exception | depth | frames | polls | left |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Permute | **4.6x** | 6.0x | 0 | 3.60 | 0.48 | 0.16 | 0.25 | 0 | -0.09 | 1.61 |
| Havlak | **2.7x** | 2.2x | 0.91 | 0.18 | 0.03 | 0.02 | 0.09 | 0.12 | 0.02 | 0.84 |
| Queens | **2.5x** | 2.5x | 0 | 0.73 | 0.55 | 0.26 | 0.07 | 0 | -0.14 | 1.07 |
| CD | **2.3x** | 3.6x | 0.81 | 0.09 | 0 | 0.10 | 0.25 | 0.11 | 0.02 | 2.22 |
| Towers | **2.1x** | 3.9x | 0 | 1.00 | 0.20 | 0.15 | 0.82 | 0 | 0.07 | 1.63 |
| Sieve | **1.7x** | 2.4x | 0 | 0.71 | 0.81 | 0 | 0 | 0 | 0.26 | 0.66 |
| List | **1.55x** | 1.7x | 0 | 0.34 | 0 | 0.07 | 0.18 | 0 | 0.16 | 0.91 |
| Richards | 1.3x | 1.6x | 0 | 0.14 | 0.02 | 0.06 | 0.25 | 0.15 | 0.09 | 0.86 |
| NBody | 1.25x | 1.6x | 0 | 0.15 | 0 | 0.07 | 0.02 | 0.03 | 0.06 | 1.28 |
| Storage | 1.2x | 2.1x | 0.83 | 0.15 | 0.01 | 0.01 | 0.04 | 0.11 | 0.02 | 0.97 |
| Bounce | 1.0x | 1.3x | 0 | -0.09 | 0 | 0 | 0 | 0 | 0.12 | 1.24 |
| Mandelbrot | 1.0x | 1.25x | 0 | 0.09 | 0 | 0 | 0 | 0 | 0.17 | 1.00 |

The columns after the instructions say how much of that ratio goes as each mechanism is taken out after those on its left, so
they add up, and another order would give other shares: a frame that only keeps an int is counted under ints. "Left" is what
no switch takes away: allocation, indirections and the shape of the code.

With every switch at once the time is 0.8 to 1.25 times C++ for Sieve, Richards, List, Mandelbrot, Towers, NBody, Queens and Bounce, so
nothing else stands between them and the goal. Permute stays at 2.7x (2.25x with 64-bit ints alone; why is below), and CD and Havlak are below.

**Fixed-width hints** (`i32` for counters, parameters and elements), as a user could write them, with no change of the compiler:

| | instructions | time |
|---|---:|---:|
| Permute | 6.0x to 2.4x | 4.6x to 2.3x |
| Queens | 2.5x to 1.9x | 2.5x to 1.7x |
| Towers | 3.9x to 2.9x | 2.1x, no change |
| Sieve | 2.4x to 2.2x | 1.7x, no change |
| List | 1.7x to 1.3x | 1.55x, no change |

So hints alone bring none of the five under 1.5x in time.

What stands for Python's meaning: an int that grows past a word, an index error, `RecursionError` at its depth, Ctrl-C in a
loop. Each can go where it is proved not to matter, and none of these programs needs it. No program was shown to be out of reach for
the sake of CPython's results.

## Why Permute stays at twice C++'s time

With 64-bit ints Permute takes 2.4 times the instructions of C++ and 2.25 times the time; with every test out its loop is
nearly C++'s, and the time is no better. The time is in the registers that `_permute` saves, not in the tests. It calls
itself 8,660 times a run, 5,040 of them with `n == 1`, which does four things and returns, and each call saves and restores every
register the loop needs. The suite's C++ needs three. The same C++ with nothing changed but the registers it must save:

| registers saved | 3 (as it is) | 4 | 5 | 6 |
|---|---:|---:|---:|---:|
| ms | 4.8 | 7.7 | 8.3 | 9.1 |

So C++ stands just before a step of 60%, and any fourth register takes it: C++ with `int64_t` for `int32_t` takes 7.5 ms, 1.6 times
itself. Our function saves five with 64-bit ints, and six with every test out, as the loop there is cut into blocks for
the interrupt test: that is why taking more out made it slower. Why the fourth costs so much was not found (the machine has no
performance counters). A never-taken branch added to the C++, at the entry or before the loop, costs nothing.

**What helps** is to do the short case before anything is saved, in the caller. By hand, in C++:

| | as written | the case `n == 1` in the caller |
|---|---:|---:|
| the suite's C++ | 4.8 ms | 4.2 ms |
| with 64-bit ints and the list read again at each element, as ours | 8.0 ms | 4.6 ms |
| a model of our code, with all its tests | 10.2 ms | 8.3 ms |
| the model without the bounds and exception tests | 10.3 ms | 7.1 ms |

The model is a small C++ program with the tests our function makes; it was not built through the compiler. The last figure is 1.5 times C++,
and needs three things: ints proved to fit a word, the bounds and exception tests of `_swap` proved away, and the short case in the caller. The second
alone gains nothing. For the compiler: a function
that calls itself and begins with a test, one side of which calls nothing, is given in two parts. The test and the short side go into each caller,
the rest stays a function. Towers (`disks == 1`) and List (`next is None`, `length == 0`) have the same shape; they were not tried. The depth is to be
tested in the short side too, so that `RecursionError` comes where it did, and a traceback must name the function as before.

## Havlak: storage given back as a whole

`_find_loops` makes a `_HavlakLoopFinder`, whose objects are useless when it returns. Counted under CPython in the run above:

- 85% of the objects the program makes are made in `find_loops`: nodes, sets, vectors, their lists and dictionary entries.
- About 9 of 10 of those die with the finder. The others, the loops found, go into the graph that outlives it.

**The bound.** Without collections, instructions go down 42%, from 2.2 to 1.3 times C++. Processor time outside the kernel goes from 17.3 to
13.8 ms, 20% (C++: 7.0). The build without collections pays 7.7 ms more in the kernel for fresh pages, which a region
that is used again would not. So a region alone brings Havlak from about 2.5 to about 2.0 times C++ at the
best, and to 1.1 with every other mechanism out too.

**Whether a compiler can see it.** Not with the escape analysis there is: `check --escapes` finds the frame for one `Vector`
(`node_list`) and calls the finder and everything it holds escaping, as each is stored in a field or passed to a method that keeps it. It would need:

1. An analysis that follows who holds an object, over calls and closures, and shows that nothing that outlives `_find_loops` refers to the finder.
2. The same class told apart by its owner. `Vector` and its lists are made at the same lines for a set of the finder, which
   dies, and for a loop's `IdentitySet`, which stays. By the line alone about 3 of 10 objects could go to a region
   (nodes, sets, dictionary entries, `back_preds`). The rest need the region handed to constructors, or copies of the classes.
3. A region the exact collector reads as roots while it lives, as its objects refer to the heap.

This is a large change for one program of the twelve, and its safety rests on the analysis. Not before inlining and the
ints. CD and Storage have the same share of collection and were not looked at for this.
