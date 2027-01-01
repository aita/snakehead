# The quick copy of a loop

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-30): innermost `range()` loops whose body stores floats into arrays. For 0.4. Small functions and
methods of dynamic code have the same in another form: [quick-functions.md](quick-functions.md).

A loop over a grid pays for what nearly never happens. In

```python
for x in range(1, G.width - 1):
    G[x, y] = omega * 0.25 * (G[x, y - 1] + G[x, y + 1] + G[x - 1, y] + G[x + 1, y]) + (1.0 - omega) * G[x, y]
```

each of the six indexes goes through two small methods, which ask whether every int is small, whether a product is a big one,
whether a field is set, what class the object is of, and whether anything was raised. No analysis proves these away: the sizes come from a
parameter. And as each may lead to code that changes anything, the C++ compiler reads the fields again after each.

So `compiler/ocaml/src/lower/quick.ml` writes a copy of the loop in front of it, which **tests everything and does nothing about it**: at the
first test that fails it stops, and the loop itself begins at that round.

```cpp
if (py::quick_int(x_from_1, x_quick_1) && py::quick_int(x_to_1, x_stop_1) && py::quick_room(1)) {
    for (; x_quick_1 < x_stop_1; ) {  SNK_POLL(147);
        ...                                     // once for a block of rounds: the fields, the class, the rows' indexes
        for (; x_quick_1 < x_end_1; x_quick_1++) {
            if (0 > x_quick_1 || x_quick_1 >= width_1)
                break;
            ...
            data_1[n_12] = val_1;               // the last step of a round, and its one effect
        }
        if (x_quick_1 < x_end_1)
            break;
    }
    x_from_1 = Int(x_quick_1);                  // where the loop begins
}
```

## Why it is right

**Lemma (a round is done whole or not at all).** All that a round of the copy does before its last test is to compute ints and floats in
locals of the copy; what it stores, into arrays and into float locals of the function (`total += ...`), it stores after that. So where it stops, nothing of
that round has happened, and the loop does the round from its start: the value, the exception, its text and its traceback are the ordinary
code's. Of several statements, all tests come first, then the loads and stores in the program's order; a value read from where an
earlier statement of the round may have stored is read after that store.

**What is read once for a block** (the fields, the array's address and length, an object's class, the outer locals) cannot change within it:
the copy's one effect is a float stored in an array's items or in a local, which are none of these (nor the arrays that a list holds), and no code of the program's, no collection and no other
thread runs between two safe points. A block is that of a loop's interrupt checks (`range_block_end`). After each safe point all is read again.

**Nothing is left out unseen.** Against the loop itself, a round of the copy lacks:

| Not there | Why it need not be |
|---|---|
| the test for a pending exception after a call | nothing in the copy raises; what would is a `break` |
| the count of the depth of calls | `quick_room(n)` asks before the copy, and after nothing changes the depth, whether the `n` activations that the methods would count may begin |
| roots for the collector | no safe point between two rounds of a block; the outer names are rooted as for the loop around |
| the lock and the test of a shared object | a program with threads has no quick copies |
| the box of a float given as an `Any` | the copy has the float that the box would hold |
| the item that the round before stored, read back | the same double, kept in a local; used only where the index is the one stored to, which is compared at each round |

The last is the longest path of such a loop: a value stored and read again in the next round costs the store's way to the load, some five
cycles in a chain of twenty-one.

## Which loops

- `range()` with a step of 1 and a bound that is an int of any size, in a function (no generator's), whose variable is the loop's own.
- The body is up to a few statements, each of these: `a[i] = v` or `a[i] += v` (`-=`, `*=`) of an `array` of floats, a call of a method that ends in one (`__setitem__`), or
  `total += v` of a float local; and assignments of numbers to locals that the round itself reads.
- What it reads: ints and floats, `+ - *`, items of arrays of floats and of ints (`x[col[i]]`), an array in a list at an index that the loop does not
  change (`m[i][k]` where `k` is the loop's), fields of ordinary classes, and calls of methods whose bodies are such code:
  assignments, `if`s of which one way raises, a `return`. The method of a class that a class below overrides is taken for objects of exactly the class the
  type says.
- An array of C floats (`'f'`), one of unsigned longs, a negative index, an int past 62 bits, a field not set: the loop itself does those rounds.

`-X no-opt=quick` (`SNAKEHEAD_NO_OPT=quick`) is without the copies, as a build for size is.

## Measured

pyperformance's scimark, sor (`SOR(100)`, 10 cycles), a Xeon at 2.8 GHz, clang 18, `--release`, milliseconds a call, the fastest:

| before | with the copy | without the kept item | PyPy 7.3.15 |
|---:|---:|---:|---:|
| 3.00 | 0.50 | 0.64 | 0.64 |

The others, a Xeon at 2.3 GHz: lu (`LU(100)`) 2.12 before, 0.23 with the copy, PyPy 0.59; sparse_mat_mult (1000 rows of 50,000, 10 cycles) 0.21,
0.044 and 0.065.

In dynamic code whose lists and arrays the solver types (2026-12-30, scimark as pyperformance has it, each benchmark called by its name, the fastest
call beside PyPy 7.3.23's): sor 0.28 ms and 0.47, lu 0.24 and 0.70. Called out of a table (`*TABLE[name]`, `f, *args = TABLE[name]`) they have the same types and the same copies ([flow-types.md](flow-types.md), 12).

A round of sor was about 440 instructions and is about 50. The time is the chain of four float operations from one item to the next.

**Tests**: `tests/cases/quick_loops.py`, `tests/cases/dynamic_quick_loops.py`; `tests/quick_loops_random_test.py`, random loops and classes against CPython.

## Not built

Other lists, a list of arrays by the loop's own index, a store of an int, a step other than 1, a loop whose bounds are proven to fit 64 bits,
and functions beside methods. Each needs only its rules in `quick.ml`.
