# Relations between values

For Snakehead 0.3; built. The range rules (integers.md, section 2; SPEC.md 3.3) keep one numeric
range per value, so after

```python
if 0 <= lo and lo < hi and hi <= len(xs):
    return xs[lo]
```

nothing connects `lo` with `len(xs)`, and the index is still an operation that may raise
`IndexError`. This note adds relations: linear inequalities between the values of a function, and
a small prover that answers whether one follows from others. It is also the base of contracts
(`pre:`, `post:`, `inv:` in docstrings), which come later and are not designed here.

| Module | |
|---|---|
| `compiler/lib/semantic/linear.ml` | the prover: linear inequalities over integers, certificates, their checker. It knows nothing of Python |
| `compiler/lib/semantic/touches.ml` | what a call of each function may change: lengths, fields, elements |
| `compiler/lib/semantic/relations.ml` | the walk over the HIR that collects the facts and asks the prover |

## 1. Values, not variables

The walk gives numbers to **values**. An *atom* is one integer that never changes: what parameter
`n` was at the call, the length `xs` had at some moment, the quotient of one division. A *term* is
a sum of atoms with constant factors plus a constant. The state at a point of the program is

- for each local the value it holds: a term for an `int`, an object number for a container or an
  instance;
- for each object the term of its length now, where it was asked for, and the value of each of its
  fields and elements that was read or stored;
- the facts: inequalities `term >= 0` between atoms.

**A fact never ends**, since it is about values that do not change. What an assignment, an
`append` or a call ends is the binding: `lo = mid + 1` binds `lo` to another term, and what was
known of the old value stays true of the old value. No rule for dropping facts can be forgotten,
which was the weak point of the rules by variable (integers.md 2.4).

**Equal expressions are one value.** `x // k`, `x % n`, `a * b`, `xs[i]`, `p.f` with equal
operands and nothing between that could change them give the same atom.

Arithmetic is the mathematical one, since a Python `int` does not overflow. A fixed-width type's
result is its mathematical value only where that value is proven to be inside the type; else it is
a new atom inside the type's bounds. With `--no-bigint` an `int` follows the same rule as an `i64`.

## 2. Where facts come from

| Source | Facts |
|---|---|
| a type | `u8`: `0 <= x <= 255`, and so on; a length is `0 <= n <= 2**60` |
| a condition, on the branch taken | `a < b`, `<=`, `>`, `>=`, `==`, chains; `and` where it holds, `or` where it does not, `not`; the truth of a container (`while stack:`: its length is at least 1); `!=` where one side is already known to be at most the other |
| `assert c` | `c` after it |
| an assignment | the local is that term |
| `x // k`, `x >> c`, `k` a constant above 0 | a new `q`: `k*q <= x <= k*q + k - 1` |
| `x % k`, `x & (2**c - 1)` | `x - k*q`, with the same `q` |
| `x // n`, `x % n`, `n` a term proven above 0 | `0 <= x % n < n`; and if `x >= 0`, `x % n <= x`, `0 <= x // n <= x` |
| `min`, `max`, `abs`, `&` with a non-negative operand | the inequalities each gives |
| `a * b` of two values | a new atom; only that it is not negative where neither operand is. Products are not reasoned about |
| `len()` of a new object | a display's number of items, `[x] * n`, `a + b`, `xs[a:b]`, `list(xs)`, `sorted(xs)`: terms of what they are made from; `s.split(sep)`: at least 1 |
| `for i in range(a, b, k)` | `a <= i <= b - 1` and `i = a + k*t`, `t` the number of the pass; the mirror image for `k < 0`; after a loop without `break`, that the range is used up |
| `for x in xs`, `enumerate(xs)` | the number of the pass is below `len(xs)` (`enumerate` is this loop with a counter beside it) |

**What an operation does to a length**: `append` `+1`; `pop`, `remove`, `del xs[i]` `-1`; `insert`
`+1`; `extend`, `xs += ys` `+len(ys)`; `clear` `0`; `d[k] = v` and `s.add(x)` between `+0` and `+1`;
`xs[i] = v` nothing. Any other method that writes its receiver: a new length.

## 3. What ends a binding

- **An assignment** ends the local's. A local a closure assigns (`Hir.var.boxed`) has never one,
  nor has a module variable some function rebinds, after a call.
- **Aliases.** Two object numbers may be the same object, unless one was made in this function
  after the other was already there. So where `xs` grows by one, every other container that may be
  it gets a new length, between the old one and `+1`; where it shrinks, a length nothing is known
  of. A store of `p.f` ends `f` of every object that may be `p`, and a store of an element those of
  every list that may be it. A host class's fields and a TypedDict's keys have no values here:
  the compiler does not see every store of them.
- **A call** of a function of the program ends what `Touches` says it may change: the lengths of
  lists, the fields of some names, computed as a fixed point over the call graph (a virtual call
  is its overrides). A call of a function value, a host function, a method the runtime calls on an
  object it prints or compares ends everything. Objects made in the function and never let out of
  it keep their bindings.
- **`yield`, `await`**, a `with`'s entry and exit are such calls of anything. A suspended
  generator's locals keep theirs: nothing else reaches them.
- **Threads.** With 0.3's threads another thread may change a shared object at any moment
  (SPEC.md 5.3, T7), not only at a call. In a program that starts threads
  (`Relations.shared_heap`) a length, a field or an element of an object is a value only where the
  object was made in the function and never let out of it, or cannot change (`str`, `bytes`,
  `tuple`); each other read is a new atom. The locals, the counters and what is known of them stay.

## 4. The prover

**Question**: do the hypotheses `t1 >= 0, ..., tn >= 0` give `g >= 0`? Over integers the negation is
`-g - 1 >= 0`, so: is `t1 >= 0, ..., tn >= 0, -g - 1 >= 0` impossible?

**Procedure**: Fourier-Motzkin elimination. An atom that occurs with both signs is eliminated by
adding each pair of inequalities in which it has opposite signs, with the smallest factors that
cancel it. After each addition the factors are divided by their common divisor and the constant
rounded down (`2x - 2y + 1 >= 0` becomes `x - y >= 0`), which is right for integers only and is
what makes it more than the rational procedure. A constant below 0 ends it: proven.

**It is sound and not complete.** What it leaves out: products, disjunctions (a goal that needs a
case split), and integer puzzles that one rounding per step does not reach.

**Its limits are numbers in the source, not times**, so a program has the same answer on every
machine: the hypotheses are those connected to the goal through shared atoms, nearest first, at most
8 and, where those do not do, 24 (a fact is taken only for an atom it has with the sign that
cancels; of one atom's, those with fewer atoms first); at most 100 additions and 60 inequalities
alive; factors below `2**30`, constants up to `2**62 - 2` (an inequality
beyond is dropped, never rounded). Atoms are eliminated in a fixed order (the fewest pairs, then the
oldest atom), and the search ends when no inequality is left that the negated goal is part of. Past
a limit the answer is "not proven". The limits are measured: hypotheses and candidates doubled and
additions six times as many proved 0.2% more, in 2.6 times the time.

SPEC.md 3.3 makes the range rules part of the language, because `@noalloc` accepts or rejects by them.
The same holds of these: sections 1 to 5 and the limits are the rule, and a change of a limit is a
change of the language.

**Certificates.** Each answer "proven" comes with the list of additions that led to it:

```
hypotheses   h0 ... hn      (each a term >= 0; the last is the negated goal)
steps        s1 ... sm      (each: factors > 0 for earlier lines, and a divisor)
```

The value of a step is the sum of the lines it names times their factors, divided by the divisor
and rounded down. The last one is a constant below 0. `Linear.check` computes this again, in some
thirty lines that share nothing with the search but the arithmetic of terms, for every proof the
compiler makes: a mistake in the elimination is a missing proof, not a wrong program.

## 5. Joins and loops

**A join.** A local with the same term on both sides keeps it. One with different terms gets a new
atom `p`, `p = t1` on one side and `p = t2` on the other. The facts kept are those of before the
branch and, of a list of candidates, those the prover shows on both sides with `p` replaced:
each side's facts about the values that were replaced, written with `p`, and `p` against each side's
term (`if n > 0: n -= 1` gives `n0 - 1 <= p <= n0`). A side that has left (`return`, `raise`,
`break`, `continue`) takes no part. A local nothing mentions after the join is dropped first.

**A loop.** Every binding the loop may end gets a new atom at the loop's head. Candidates for what
holds of the new atoms at every pass are

- each against its value before the loop, both ways; against 0; against each other;
- the facts from before the loop about the old value;
- the two sides of each comparison written in the loop, in either order and with one to spare, and
  each index written in it against its container's length;
- its distance from its value before the loop against the number of passes
  (`k <= i`, `len(ys) == i`), and the distances of two of them against each other, or of one
  against the sum of two others (a merge's `k == i + j`).

Those that hold before the loop are assumed at its head, the body is walked, those that do not hold
at its end and at each `continue` are thrown away, and the body is walked again until none is thrown
away. What is left holds at every pass, by induction. An end of the body whose facts cannot all hold
is not reached while the candidates do, and asks nothing of them. For

```python
lo, hi = 0, len(xs)
while lo < hi:
    mid = (lo + hi) // 2
    if xs[mid] < x: lo = mid + 1
    else: hi = mid
```

what is left is `0 <= lo <= hi <= len(xs)`: with `lo < hi` the prover has `0 <= mid < len(xs)`.

A binding the body turns out to end, which nothing said before the loop (a length changed through an
alias, a field), is opened in the next round; so the walk itself finds what the loop changes, and the
last round is the check that nothing else did.

**Only what a question depends on** is followed: the locals and fields in an index, a divisor, a
count, a comparison of two values that are no constants, a `range()`'s bounds, a counter of a
`while` loop, and whatever is assigned to one of those (`Relations.asked_about`). Any other binding
that changes in a loop or a branch gets a new value there with no candidates, and a function
without such a question is not walked.

**Limits**: 32 candidates for a join or a loop, 6 rounds (past them no candidate is kept), and for a
function 4000 statements walked and 400,000 additions: past those a loop is walked once, with no
candidates, every binding it may end being ended by what is written in it.

**`try`**: a handler and the `finally` start from the state before the `try`, less every binding the
statement may end.

## 6. What uses it

- **Bounds checks.** For `xs[i]` of a list, a str, a bytes or a bytearray, and a store into a list:
  `0 <= i < len(xs)` proven compiles to `xs.unchecked(i)`. `-len(xs) <= i < len(xs)` proven keeps the
  checked form, which cannot fail. This replaces the proofs of the lowering, which knew `range()`
  counters and `n = len(xs)`. They kept the check of a list in a field, for the threads to come;
  here a field is as good as a local until a program starts threads (section 3).
- **The raise sets**, and with them `@noraise`: a proven index raises no `IndexError`, a `//`,
  `/` or `%` by a value proven not to be 0 no `ZeroDivisionError`, a shift by a count proven not
  negative no `ValueError`, `xs.pop()` of a list proven not empty no `IndexError`. The walk therefore
  runs before `Effects.raises_and_fails`.
- **Ranges**, and with them `@noalloc` and machine integers: an `int` operation, or an operand of
  one, whose atoms have constant bounds by the facts has that range. `lo`, `hi` and `mid` above get
  `[0, 2**60]`, where rule 4 of SPEC.md 3.3 gave them none. The bound is intersected with the range
  the rules give (`Ranges.related`), so a range is never lost.
- **Messages**: `--checks` says which inequality is not proven and what last changed the length;
  so does the error of a broken `@noraise`.
- `snakehead check --relations` prints each proof: the goal, the facts used and the factors.
- The register VM keeps its checks.

**A wrong proof reads outside an object**, so the proofs are tested where they are used:
`--assert-ranges` compiles each proven index, divisor, count and `pop()` to a check that ends the
program with a fatal error naming the line, beside the checks of the ranges it already makes. And
`tests/relations_test.py` runs random programs under CPython with every answer of the compiler
tested where it is used, which needs no C++ and so covers thousands of them: loops of every kind,
aliases, calls that change a list or a field, generators, closures, `try`.

## 7. For contracts, later

A `pre:` is a fact at the function's entry and a goal at each call; a `post:` a goal at each return
and a fact after each call; an `inv:` of a class both. `Relations` has the two entries they need,
*assume* (`cond` gives the states where a condition holds and where it does not) and *prove*
(`holds` of a term at a state), and the certificate is per goal. What contracts add is the reading of
docstrings, the messages, and what to do with a contract that is not proven.

## 8. For the formal proofs

The verified checker takes the compiler's decision and checks it, so the search is outside of what has
to be trusted. A proof here divides the same way:

1. **The certificate.** One lemma: a sum of true inequalities with factors above 0, divided and rounded
   down, is true over `Z`; so a certificate that ends in a constant below 0 has a false hypothesis. The
   checker is a fold over the steps, with no search and no fuel.
2. **The facts.** The semantics of an atom is an integer fixed when the walk makes it. What has to be shown
   is that each statement's rule keeps "every fact holds of the values, and every binding is the value the
   program has": one case for each row of sections 2 and 3. The frame lemmas they need (what a call leaves
   as it was) are those of the effects' proofs: `Touches` is one more summary of that shape, checked as the
   raise sets are, by one pass that finds it closed under calls.
3. **Joins and loops** need no search either. The checker is given, for each join and loop head, the
   facts that were kept, and checks one certificate per fact and incoming edge (or, for an edge that is
   not reached, one that its facts cannot all hold); the rounds that found them are not repeated.

So what the compiler has to hand over for a function is: the kept facts at each join and loop head, and for
each of them and each goal its certificate. Today every certificate is made and checked, and those of the
goals are kept (`Relations.proofs`, on request); those of the joins, the loops and the constant bounds are
dropped once checked, and keeping them is a list more in `join_with`, `loop` and `bounds_at`.

What it does not cover: that the lowering writes `unchecked` only where the goal was proven.

## 9. Measurements

Linux, 4 cores, clang 18.1.3, CPython 3.14.6; against the compiler before this work.

**Checks that go** (`snakehead check --checks`: the list indexes that keep their bounds check):

| | list indexes | kept before | kept now |
|---|---|---|---|
| `tests/corpus` | 16 | 14 | 4 |
| `tests/cases` (332 programs) | 560 | 530 | 309 |
| `selfhost/` (3,500 lines) | 65 | 65 | 31 |
| `bench/shadow_stack/interp.py` | 6 | 6 | 3 |
| `tools/bench_drafts/langs/snakehead/nbody.py` | 6 | 2 | 1 |
| `bench/relations/index.py` | 52 | 48 | 5 |

What stays, in `tests/cases`: a list that came from a call or was changed by one, a list a function
value may have changed, a generator's after its `yield`, an index that is an element of another list.

**Speed**, release build, medians of 9 runs of `bench/relations/index.py 4` (`measure.py`), whose loops
are indexes and comparisons. An index loses its check, and a counter becomes a machine integer:

| part | before, ms | now, ms | now / before |
|---|---|---|---|
| merge_sort | 38.3 | 36.6 | 0.96 |
| heap_sort | 20.3 | 10.1 | 0.50 |
| bisect | 13.4 | 8.8 | 0.66 |
| insertion_sort | 7.9 | 1.8 | 0.23 |
| sieve | 6.3 | 5.6 | 0.89 |
| knapsack | 3.4 | 2.8 | 0.82 |
| lcs | 14.5 | 8.0 | 0.55 |
| histogram | 4.1 | 3.3 | 0.80 |
| two_pointers | 78.1 | 32.0 | 0.41 |
| total | 186.3 | 109.0 | 0.59 |

aobench, n-body, `interp.py` and `words.py` do not change beyond the spread of their runs (their time is
not in list indexes).

**Compile time.** `snakehead check`, medians of 9:

| | before, ms | now, ms |
|---|---|---|
| `selfhost/print_cpp.py` (11 modules, 3,500 lines) | 155 | 209 |
| `tests/cases/std_itertools.py` | 39 | 54 |
| `bench/relations/index.py` | 19 | 33 |
| `tests/corpus/aobench.py` | 26 | 29 |

A whole build of `selfhost/print_cpp.py` from nothing takes 8.6 to 9.0 s before and 8.7 to 9.6 s now: the
C++ compiler's time hides the difference. The worst made on purpose: 6,000 statements of `if`s over 20
ints, 238 ms before and 326 ms now; eight `while` loops inside each other, 16 ms and 523 ms, which the
limits of section 5 bound.

**The tests of the answers.** `tests/relations_test.py --fuzz` on 3,000 random programs (17,000 goals proven,
3.2 million answers tested as they ran): no wrong answer. On the way it found two, both of a loop's
variable after its loop. Of 23 faults put into the analysis on purpose (an alias forgotten, a
`continue` not looked at, a handler that starts from the wrong state) it finds 21; of the other two one
changes no answer it can show (candidates about atoms that change with a pass), and one needs
`xs[i] += f(xs)`, which it does not write. `--build`: 140 random functions compiled with
`--assert-ranges` and with AddressSanitizer print what CPython prints.

## 10. Points for the owner

1. **Lists in fields** lose their check today, where they kept it for the threads to come. The threads'
   work has to set `Relations.shared_heap` for a program that starts one (`--as-threaded` shows what is
   then proven: `tests/relations/threads.threads.txt`).
2. **The limits are part of the language** by SPEC.md 3.3's rule, since `@noalloc` and `@noraise` accept
   by them. Until 0.3 is out they are free to move.
3. **An ordinary function that is accepted under `@noraise` may stop being so** when a call in it starts to
   change more (the callee now shortens a list): the claim's error names that call.
