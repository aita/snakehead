# Lists of `Any` that hold one kind

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (2026-12-30), for 0.5: the built-ins, the VM's step of a `for`, and the quick rounds of a loop in C++ (parts 1 and 2 of "Order of work"). The rest is a study. The figures of
the study are from prototypes, of which the first one of the quick ways is not in the tree (commit 127d8dd3 has it).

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

### The kinds kept as a set

Another form of the summary: each list keeps the set of the kinds that were ever put in, a bit each (a small int, a big one, a float, a bool, None, a str, an object). A loop asks once; where
the set is one kind that fits a word, it takes the items without a test. Built on the C++ runtime (`bench/any_lists/kinds.patch`, not applied here), every way in noted
in `HeapVec`, whose `begin()` gives no place to write any more, so that a forgotten way does not compile.

| ns an item, 1,000 items | test at each item | kinds kept |
|---|---:|---:|
| sum of small ints | 1.06; 0.77 with the int left as its tagged word | 0.37 |
| the same, the body calls what may write (asked again at each round) | 1.25 | 1.30 |
| sum of floats | 0.67 | 0.65 (the summary's loop) |
| `xs[i] = v` in code that knows nothing | 0.95 | **1.67** |
| `append(v)`, the same | 1.38 | **1.94** |
| the program's `xs[i] = xs[i] + 1`; `append` in a loop | 2.73; 4.14 | **3.46; 4.66** |

- **What a loop's body calls** may put anything in, so the set, the length and the place are read again after each such call. Nothing is gained there.
- **A removal** takes no bit away: it is safe, and costs only the quick loop. `clear()` begins anew. In 300,000 random operations on 400 lists the set was wider than the
  truth in 283 of 75,497 lists that a collection met, and never narrower (that is what the test looks for).
- **A float in an `Any`** is a plain double in C++ (16 bytes, the kind in the first eight), so a cast is a load, as for an int. Its loop waits for the addition, not for the test: no gain. On the VM a
  float is its bits plus 2\*\*49, so the subtraction stays, and an int has 48 bits to be extended: only one compare and one jump would go.
- **The list's object** has 48 bytes for 40. **Threads**: the bit has to be seen before the item is, by a reader without the lock.

It gains 0.4 to 0.7 ns an item for small ints alone, in loops that call nothing, and costs 0.6 to 0.7 ns at every write of every list. A list has to be read whole by such loops
more often than it is written.

## What real programs have

- Eleven programs of pyperformance 1.14.0 with `--dynamic` (richards, nqueens, fannkuch, nbody, chaos, deltablue, spectral_norm, go, hexiom, scimark's FFT,
  barnes_hut): inference gives most lists an element type. In three (hexiom, go, nqueens) the collector met `list[Any]`s, and **each that had items held one kind** (ints, strs,
  or objects of one class; short-lived lists that no collection met are not counted). None of the eleven got faster or slower with the prototype beyond the noise (5%).
- The Doom engine of [dynamic-speed.md](dynamic-speed.md), section 5: its lists typed by hand gained 5% of the whole (measured then, not again).

So the premise holds (the lists are of one kind), and the gain is in programs whose time is loops over numbers of unknown origin (parsed files, JSON), and in the built-ins.

## Loaded modules

A container that a loaded module shows to others is to be an `Any` where it has no hint, as anyone may put anything in. Does that make it slower? **No, as all is an `Any` there
already**: `Syntax.Loaded` takes the hints off, and even a local that nothing else sees has no type. The same module four times (no hints, `Any`, exact hints, locals first) runs at the
same speed, at the tip of `claude/05-loading` (4d054c66) too. What it costs against the same code in the program (VM with the JIT, ns an item):

| | loaded, before | loaded, prototype | in the program, `Any` | in the program, typed |
|---|---:|---:|---:|---:|
| `for x in TABLE: t += x` | 13.3 | 3.0 | 3.0 | 2.6 |
| the same, floats | 14.2 | 3.8 | 3.5 | 2.8 |
| `t += (x*x + 3*x) % 7` | 17.8 | 8.8 | 8.8 | 5.0 |
| a list of lists | 17.5 | 4.1 | 16.5 | 2.6 |
| `if s == "ab3"` | 20.1 | 7.9 | 7.3 | 5.9 |
| `t += COUNTS[k]` | 33.9 | 20.4 | 30.9 | 17.5 |
| by index, two reads | 7.9 | 7.8 | 9.6 | 2.8 |
| `sum() + max()` | 39 | 2.2 | 40 | 2.8 |
| `append` to a local list | 6.3 | 6.3 | 5.0 | 3.2 |
| a loop over a local list, by index | 10.4 | 10.4 | | 4.9 |

Two thirds and more of the difference was one thing: `for` over a value of no known type called the VM for each step. The step over a list is in the compiled code now (`RESUME_FOR` in
`stencils.cpp`): the list's type, its length and the item as they are at that step, as in CPython, so a list that grows, shrinks or is cleared in the loop is walked as there.

What keeps CPython's behaviour and gains more, in this order:

1. The step above, and the built-ins. Nothing about the program has to be known.
2. **Only what is shown is an `Any`**: a local that is not returned, stored or passed on keeps the type that inference finds. That is half the time of a loop over a local list.
   (A module's variable, a class's attribute, a parameter and a result can be reached from outside, whatever their name: `_x` is a custom, not a wall.)
3. A loop written twice, the test before it, for lists that are shown: at most what "typed" gains over "`Any`" in the table, 1.2 to 1.8 times, and less by the tests.
4. Another form of storage: nothing for the VM, whose `Any` has 8 bytes.

## The first prototype

1. `twin.ml`: a local declared `unbound` had kept each function with `t = 0; for x in xs: t += x` from having a quick way at all. It has one now; the local has
   no value until the loop is known to have given it one.
2. `twin.ml`: a third way, for ints alone, beside those for floats and for any numbers. Text of the program of 19 kernels: 0.3% more.
3. `sum()` of ints or of floats alone, in both engines; `min()` and `max()` in the VM (the C++ runtime had it).
4. `%` and `//` of floats, and `==` of two strs, at the place.
5. The JIT's step of a `for` over a list that has no known type ("Loaded modules").

Compared with CPython 3.14: 320 random loops over 18 lists and 6 arguments each, on both engines, no difference; `quick_random_test.py` (4 seeds) and
`typed_loops_random_test.py` (12) agree, and so do `vm_jit_test.py`, `loading_test.py` (`--corpus 40 --fuzz 200`) and lists that change while a loop walks
them (`bench/any_lists/loading/changing.py`, the JIT off and from 1, 30 and 1,000 calls). The whole test suite and the goldens were not run, and the goldens of loops that have a quick way now will differ.

**What is wrong with it.** A way that leaves begins again from the function's start. A list of 999 ints and a float costs 3.1 ns an item where it was 1.7, one with a big int at
its end 5.5 where it was 1.9. The ordinary loop has to go on at the round where the way stopped, as [quick-loops.md](quick-loops.md)'s does. And a long `sum()` asks for no interrupt.

## The built-ins, as built

Items of one kind are gone through at once, and what another value's `==` or `<` has to answer goes the general way from that item on. So there is one rule for each, and no
test of the whole list first: `same_plain` (1, 0, or not told), `first_like` (the first item that is x, or not told) and `first_apart` (of two lists), in `runtime/src/dynamic.cpp`
and `runtime/vm/dynamic.inc`. `in`, `index`, `count`, `remove` and `==` are loops over them, which read the list's length again after each `==` of the program's. The VM's
`sorted` and `sort` read the keys out where they are ints, strs or floats alone, as the C++ runtime did (`detail::sort_plain`, `listsort.hpp`).

Nanoseconds an item, lists of 1,000:

| | C++ before | C++ | VM+JIT before | VM+JIT | CPython 3.14 |
|---|---:|---:|---:|---:|---:|
| `sum`, ints | 14.2 | 0.9 | 21.6 | 0.9 | 4.1 |
| `max`, floats | 11.8 | 1.4 | 21 | 1.1 | 9.9 |
| `max`, strs | 15.8 | 4.5 | 24 | 7.3 | 13.7 |
| `sorted`, ints | 9.1 | 9.4 | 172 | 23 | 39 |
| `sorted`, floats | 27 | 26 | 164 | 38 | 39 |
| `sorted`, strs | 81 | 59 | 331 | 133 | 84 |
| `x in xs`, ints | 0.7 | 0.7 | 11.2 | 0.6 | 7.7 |
| `x in xs`, strs | 17.9 | 0.8 | 18.4 | 5.3 | 7.1 |
| `count`, ints | 3.2 | 0.7 | 12.6 | 0.6 | 7.4 |
| `index`, strs | 18.1 | 3.6 | 22.8 | 7.7 | 9.4 |
| `xs == ys`, ints | 5.3 | 3.8 | 27.8 | 2.8 | 2.9 |
| `",".join(xs)` | 12.6 | 8.3 | 16.7 | 13.8 | 9.6 |

Still slower than CPython: `list(map(abs, xs))` (50 in C++ and 85 in the VM, CPython 14), `zip` (29 and 50, CPython 25), `list(reversed(xs))` (7.7 and 11, CPython 3.6),
`join` and `sorted` of strs in the VM.

`tests/list_builtins_random_test.py` compares both engines with CPython: lists of one kind, and nearly, with nan, big ints, bools, enums' members, objects whose `==` answers anything,
raises, or takes items out of the list. It found three differences that were there before: `sum()` is in three stages, ints, floats and others, and never goes back to one; `index(x, a, b)`
finds its end once; `join`'s error names the type of the item itself.

## The quick rounds of a loop, as built

In front of an innermost loop, as [quick-loops.md](quick-loops.md)'s copy, and with the evaluator of [quick-functions.md](quick-functions.md): `rounds` in `twin.ml`,
called from `quick_rounds` in `lstmt.ml`.

```cpp
std::int64_t at_1 = 0;
while (at_1 < py::dyn::quick_size(xs)) {  SNK_GC_POLL(7);
    bool more_1 = false;
    while (!more_1) {                      // ints; the same again for floats, and for any numbers
        const std::int64_t end_1 = py::range_block_end(at_1, py::dyn::quick_size(xs), 1);
        std::int64_t t_1 = 0;
        if (!py::dyn::quick_small(t, t_1))
            break;
        std::int64_t i_1 = at_1;
        for (; i_1 < end_1; i_1++) {
            const Any x_1 = py::dyn::quick_item(xs, i_1);
            ...                            // a test that fails: break
            t_1 = n_2;                     // the last step of a round
        }
        t = py::box(Int(t_1));
        at_1 = i_1;
        more_1 = i_1 == end_1;
        break;
    }
    t = Any(t);  SNK_KEEP(t);
    if (!more_1)
        break;
}
for (; at_1 < py::dyn::quick_size(xs); at_1++) { Any x = py::dyn::quick_item(xs, at_1); ... }     // the loop as it is, from the round where that stopped
```

1. **A round is done whole or not at all.** What a round gives the function's names, fields and lists is given after its last test, so where it leaves the ordinary loop does that round from its
   start. A `break`, a `return` and what has no rule are where it leaves, too: a loop goes there once.
2. **Where.** An innermost loop of a function that has no quick way as a whole (`Twin.expressions`), and that has safe points: a `for` over a list, over an `Any` (`dyn::Loop`, which says how many
   items it has by their places: none, where it is no list or tuple), and `range()` by 1. Innermost alone, as an outer one that has left does not come back.
3. **Names that a round changes** are carried in locals: in the ints' way as an int, by a test at the block's start, and as an `Any` in the others. A name that each round gives a value before it is
   read needs no value before; it is written only where a round was done, as after no round it has none. A read of one that may have none (`Defassign.maybe_unbound`) asks.
4. **What a round puts in lists** (`xs[i] = v`, `xs[i] += v`, `xs.append(v)`, of `Any`s, typed ones, and an `Any` that is a list) and in fields waits for the round's end, in the program's order. After it, in the same round, no
   item is read (No), as two names may be one list, and no length after an append. Before the loop moves only what no round changes: no item where one is put, no length where one is appended, nothing where a field is set.
   Whether a list may be changed (`quick_changing`: neither lent nor watched) does not change in a round.
5. **An object** that a round gives a name is in a register until the block ends. `t = Any(t)` is there for `Shadow`, which does not see the quick code (`Twin.codes`): it puts it in its root before the next safe point.
6. **An int** of a round may be past 62 bits and within 64: it is written as `Int`, which makes a big one of it, never as `small`.
7. **Not** in a program with threads, a build for size, or with ints that wrap, as the other quick ways.

Nanoseconds an item, lists of 1,000, C++, the least of four runs of each build in turn:

| | before | with the rounds | typed |
|---|---:|---:|---:|
| `for x in xs: t += x`, ints | 1.54 | 0.82 | 0.90 |
| the same, floats | 2.21 | 0.67 | 0.68 |
| `t += xs[i]`, ints | 1.66 | 0.83 | |
| the same, floats | 2.25 | 0.67 | |
| `t += xs[i] * ys[i]`, ints | 2.86 | 1.62 | 1.43 |
| the same, floats | 2.91 | 1.15 | 0.67 |
| `xs[i] = xs[i] + 1` | 2.44 | 1.14 | 0.77 |
| `xs.append(i)` | 4.33 | 4.08 | 2.06 |
| `t += x`, 999 ints and a float | 1.58 | 0.83 | |
| the same, 999 floats and an int | 2.24 | 0.67 | |
| the same, 999 ints and a big one | 1.63 | 0.87 | |
| the same, ints and floats in turn | 2.22 | 0.88 | |
| a call with a list of 3 ints | 43.4 | 42.2 | |
| a call with a list of 1 float | 40.8 | 42.5 | |

("typed" is of an earlier run, "Where the time goes".) `append` gains little here. `%` of floats has no quick way: a loop with one is as it was (14).

`tests/any_loops_random_test.py` compares random loops with CPython 3.14: lists of one kind but for an item at any place, `break`, `continue`, `return`, stores through two names of one list, a list that the loop itself
appends to, names that no round gave a value, a method that sets fields, and lists longer than a block; with `--stress`, a collection at each safe point. It found the 62 bits of point 6.

## Order of work

1. **Built**: the built-ins, and the JIT's step of a `for` over a list that has no known type.
2. **Built**: the quick rounds above, for loops that add up, stores and `append`.
3. The VM's loops, if anything is left to gain there.

No summary, as a set of kinds neither, and no packed form for now: worth another look for programs with lists of millions of numbers, where it halves the memory and a loop is some 3 times as fast.
