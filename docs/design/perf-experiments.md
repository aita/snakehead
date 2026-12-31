# Five ideas for speed, measured before they are built

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: measured** (2026-12-31, commit 79397b74e). A measure that commits can be compared by is built
(`bench/instructions.py`). Of four ideas tried by hand with it, one is worth building: inlining in the compiler.

The programs edited for this page are not kept. The compiler was not changed.

## The verdicts

| Idea | At most, instructions | Verdict |
|---|---|---|
| Inline small methods in the compiler, before its analyses | typed: Towers -25%, Queens -20%, Permute -7%; without hints -15%, -16%, -7% | **build it**, callees that call nothing first |
| A list held inside its owner (Havlak's `Vector`) | about -5% | not for this |
| A container class copied for each type of its elements (DeltaBlue's `Vector`) | -2% | not in this form: the callbacks are first |
| The native stack scanned conservatively, no shadow stack | -8.3%, the mean of the 14 programs without hints | not now: under the 10% set beforehand |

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
| big ints (`--int native`) | -16.5% | -18.9% | Permute -60%, Sieve -29%, Queens -29% |

The suite's programs check their own results, and each was right in every one of these builds. Ints stay the first cost by far, as
[performance-budget.md](performance-budget.md) found for typed programs; code without hints is no different. CD without hints
takes 7% more with `--int native`, and Bounce 5 to 7%: not looked into.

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
Five programs are over 10%, and part of that can go without it: inlining removes frames, and so do
types in place of `Any`. If those two leave the five where they are, this is worth asking again.
