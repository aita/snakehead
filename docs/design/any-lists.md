# Lists of `Any` that hold one kind

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a study with a prototype, for 0.5** (2026-12-30). Nothing here is decided. The prototype is on the branch `claude/05-any-lists` alone.

A `list[Any]` often holds ints alone, or floats, or strs. What does it cost that nobody says so, and which way of knowing it is worth its price?
Measured on a shared 4-CPU virtual machine (clang 18, `--release`): figures move by some 10% between runs. Sources: `bench/any_lists/`.

## Where the time goes

Nanoseconds an item, lists of 1,000. "typed" is the same loop with `list[int]`, `list[float]`, `list[str]`.

| | C++ before | C++ prototype | C++ typed | VM+JIT before | VM+JIT prototype | VM+JIT typed |
|---|---:|---:|---:|---:|---:|---:|
| `for x in xs: t += x`, ints | 2.19 | 1.10 | 0.90 | 3.3 | (the same) | 2.5 |
| the same, floats | 2.49 | 0.74 | 0.68 | 3.9 | (the same) | 2.8 |
| `t += xs[i] * ys[i]`, ints | 3.23 | 2.02 | 1.43 | 4.6 | (the same) | 3.2 |
| the same, floats | 3.31 | 1.26 | 0.67 | 5.5 | (the same) | 2.8 |
| `t += (x*x + 3*x) % 7`, floats | 24.7 | 16.4 | 7.3 | 41 | (the same) | 13.5 |
| `xs[i] = xs[i] + 1` | 2.72 | 2.77 | 0.77 | 3.8 | (the same) | 2.8 |
| `xs.append(i)` | 4.06 | 4.10 | 2.06 | 5.6 | (the same) | 3.4 |
| `if x == s`, strs | 7.7 | 6.8 | 1.6 | 8.1 | (the same) | 6.0 |
| `sum(xs)`, ints | 14.2 | 1.0 | 0.71 | 21.6 | 1.3 | 0.7 |
| `sum(xs)`, floats | 6.3 | 1.8 | 1.7 | 10.5 | 2.2 | 1.8 |
| `max(xs)`, ints | 1.2 | 1.3 | 0.8 | 21.6 | 2.6 | 2.1 |
| `t += d[k]`, `dict[str, Any]` | 9.8 | 9.8 | 9.4 | 28 | (the same) | 27 |
| `d[k] = d[k] + 1` | 34 | 34 | 22 | 54 | (the same) | 37 |

- The test of an item's kind is cheap. What costs is the operation on boxes around it: the total goes through its root in memory, an exception is asked for, the kinds are tested twice.
- **In the VM an `Any` is 8 bytes already** (a NaN box), and compiled code tests its kind in a few instructions. Element types would gain
  it 1.3 to 1.9 times in most loops (3 with `%` of floats); its built-ins gain 5 to 17.
- **A dict's values** are 5% of a read: the time is the hash and the look-up. A value changed in place (`d[k] = d[k] + 1`) is
  a third faster with a typed dict; how much of that is the value's kind was not looked into. Kinds of values are not worth keeping.

## The three designs

Written by hand on the runtime's lists: nanoseconds an item, lists of 1,000 and (in brackets) of 4,000,000.

| | test at each item | summary kept at each write | packed: 8 bytes an item |
|---|---:|---:|---:|
| sum of ints | 1.04 (1.2 to 2.7) | 0.36 (0.7 to 2.3) | 0.37 (0.4) |
| sum of floats | 0.65 (2.1) | 0.62 (1.4) | 0.64 (0.7) |
| count of `x < k` | 0.70 (2.6) | 0.27 (1.8) | 0.51 (0.6 to 1.3) |
| `xs[i] = v` in code that knows nothing | 0.95 (3.3) | **2.03** (3.6) | 0.73 (2.7) |
| `append(v)`, the same | 1.4 to 2.4 (3.9) | 2.2 to 2.7 (4.1) | 1.7 to 2.1 (3.5) |
| a read by code that knows nothing (`t += x`) | 1.05 (2.9) | the same | 1.07 (1.8) |
| one scan before the loop | 0.31 (0.7 to 2.1) | none | none |

(The large lists' figures depend on the machine's neighbours: ranges are of separate runs.)

| | test at each item | summary | packed |
|---|---|---|---|
| memory | none | a byte in each list's object | half for ints and floats; a list that changes kind is copied once |
| who changes | the compiler, and a few built-ins | every write: 38 places in list.hpp, and what writes `items` elsewhere | every read and write too: some 60 places of dynamic.cpp, 80 of the VM, the stencils, the collector's trace, lists lent to typed code |
| a list that changes in the loop | seen at the item | asked again after whatever may write | asked again, and the address too |
| threads | none: no quick ways there | the summary and the item are two words: only under the list's lock | as the summary, and the change of form is a new state of a shared list (T7: an item is read without the lock) |
| the same results as CPython | the loop itself does the round that does not fit | a write that forgets the summary gives wrong values, silently | the same, and `is` of a float that was read twice is as today (a float has no identity here) |

PyPy and V8 pack because their boxes are objects on the heap: a list of floats is a list of pointers there, and packing saves an allocation an item. An
`Any` here holds its number in itself, so what packing leaves to gain is memory and cache misses, for lists beyond the cache.

## What real programs have

- Eleven programs of pyperformance 1.14.0 with `--dynamic` (richards, nqueens, fannkuch, nbody, chaos, deltablue, spectral_norm, go, hexiom, scimark's FFT,
  barnes_hut): inference gives most lists an element type. In three (hexiom, go, nqueens) the collector met `list[Any]`s, and **each that had items held one kind** (ints, strs,
  or objects of one class; short-lived lists that no collection met are not counted). None of the eleven got faster or slower with the prototype beyond the noise (5%).
- The Doom engine of [dynamic-speed.md](dynamic-speed.md), section 5: its lists typed by hand gained 5% of the whole (measured then, not again).

So the premise holds (the lists are of one kind), and the gain is in programs whose time is loops over numbers of unknown origin (parsed files, JSON), and in the built-ins.

## The prototype

1. `twin.ml`: a local declared `unbound` had kept each function with `t = 0; for x in xs: t += x` from having a quick way at all. It has one now; the local has
   no value until the loop is known to have given it one.
2. `twin.ml`: a third way, for ints alone, beside those for floats and for any numbers. Text of the program of 19 kernels: 0.3% more.
3. `sum()` of ints or of floats alone, in both engines; `min()` and `max()` in the VM (the C++ runtime had it).
4. `%` and `//` of floats, and `==` of two strs, at the place.

Compared with CPython 3.14: 320 random loops over 18 lists and 6 arguments each, on both engines, no difference; `quick_random_test.py` (4 seeds) and
`typed_loops_random_test.py` (12) agree. The whole test suite and the goldens were not run, and the goldens of loops that have a quick way now will differ.

**What is wrong with it.** A way that leaves begins again from the function's start. A list of 999 ints and a float costs 3.1 ns an item where it was 1.7, one with a big int at
its end 5.5 where it was 1.9. The ordinary loop has to go on at the round where the way stopped, as [quick-loops.md](quick-loops.md)'s does. And a long `sum()` asks for no interrupt.

## Proposed

The test at each item, further: no write costs more, no memory, no new state for threads, and nothing to forget.

1. The built-ins (3 and 4 above): small, both engines, up to 17 times. `sorted`, `index`, `count`, `in` and `join` are to be measured next.
2. Quick ways as in the prototype, that hand over at the round where they stop; then stores into the list (`xs[i] = v`, `append`), which have none yet
   and are the largest gap left (3.5 and 2 times).
3. The same tests in `typed_loops.ml` for the VM only if 1 leaves something to gain there.
4. No summary. No packed form now: worth another look for programs with lists of millions of numbers, where it halves the memory and a loop is some 3 times as fast.
