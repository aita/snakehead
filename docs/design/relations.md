# Relations between values

For Snakehead 0.3; built on its branch. The range rules (integers.md, section 2; SPEC.md 3.3) keep one numeric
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
| `compiler/lib/semantic/certificates.ml` | the proofs written as JSON, for a checker outside the compiler (section 8) |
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
a new atom inside the type's bounds, one for each value and type: two `i + 1` of the same `i` are the
same value, wrapped or not. With `--int 64` an `int` follows the same rule as an `i64`, with `--int 32` as an `i32` (and a
`len()` that gave a value is below `2**31`), and so does
`abs()`, whose result for `-2**63` is `-2**63`.

## 2. Where facts come from

| Source | Facts |
|---|---|
| a type | `u8`: `0 <= x <= 255`, and so on; a length is `0 <= n <= 2**48` |
| a built-in's result | a byte read from a `bytes` or a `bytearray` (`b[i]`, `for c in b`, `ba.pop()`): `0 <= c <= 255`; `ord()`: `0` to `0x10FFFF`; `find`, `rfind`: at least -1; `index`, `rindex`, `count`, `bit_length()`: at least 0 |
| a condition, on the branch taken | `a < b`, `<=`, `>`, `>=`, `==`, chains; `and` where it holds, `or` where it does not, `not`; the truth of a container (`while stack:`: its length is at least 1); `!=` where one side is already known to be at most the other |
| `assert c` | `c` after it |
| an assignment | the local is that term |
| `x // k`, `x >> c`, `k` a constant above 0 | a new `q`: `k*q <= x <= k*q + k - 1` |
| `x % k`, `x & (2**c - 1)` | `x - k*q`, with the same `q` |
| `x // n`, `x % n`, `n` a term proven above 0 | `0 <= x % n < n`; and if `x >= 0`, `x % n <= x`, `0 <= x // n <= x` |
| `min`, `max`, `abs`, `&` with a non-negative operand | the inequalities each gives |
| `a \| b`, `a ^ b` of two values not negative | at least 0, at most `a + b`; an `\|` at least each; and below `2**k` where both are, `k` the least there is by their constant bounds, up to 60 |
| `a * b` of two values | a new atom; only that it is not negative where neither operand is. Products are not reasoned about |
| `len()` of a new object | a display's number of items, `[x] * n`, `a + b`, `xs[a:b]`, `list(xs)`, `sorted(xs)`: terms of what they are made from; `s.split(sep)`: at least 1 |
| `for i in range(a, b, k)` | `a <= i <= b - 1` and `i = a + k*t`, `t` the number of the pass; the mirror image for `k < 0`; after a loop without `break`, that the range is used up |
| `for x in xs`, `enumerate(xs)` | the number of the pass is below `len(xs)` (`enumerate` is this loop with a counter beside it) |

**What an operation does to a length**: `append` `+1`; `pop`, `remove`, `del xs[i]` `-1`; `insert`
`+1`; `extend`, `xs += ys` `+len(ys)`; `clear` `0`; `d[k] = v` and `s.add(x)` between `+0` and `+1`;
`xs[i] = v` nothing. Any other method that writes its receiver: a new length.

## 3. What ends a binding

- **An assignment**, `x := e` inside an expression too, ends the local's. A local a closure assigns (`Hir.var.boxed`) has never one,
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
- **Threads.** Another thread may change a shared object at any moment
  (SPEC.md 5.3, T7), not only at a call. In a program with threads a length, a field or an element
  of an object is a value only where the object was made in the function and never let out of it, or
  cannot change (`str`, `bytes`, `tuple`); a module variable has none; each other read is a new
  atom. The locals, the counters and what is known of them stay.

**What may run between** a test and the index it is to prove, `if i < len(self.xs): ...; self.xs[i]`. The
check goes only if nothing between can have ended the field's binding or the list's length; a field's
list has no weaker rule than a local's.

| Between | The field and the length |
|---|---|
| a call of a function or method of the program, an operator or a property that is one | stand unless `Touches` says it, an override of it, or anything it calls may store a field of that name in any object, or change the length of any list |
| a call of a function value, of a host function (whatever its stub says of `reenters`), an operation that prints, compares or hashes objects with methods of their own | end |
| `await`, `yield`, `yield from` | end |
| a step of a generator (`for x in g()`), a `with`'s entry and exit | as a call of the generator's body, of `__enter__`, of `__exit__` |
| `other.xs = ...`, `ys.pop()` | end, unless `other` is known to be another object, `ys` another list; `ys.append()` leaves the length at least what it was |
| a safe point: a loop's back edge, a recursive function's entry | stand. A collection there runs no code of the program (a stand-alone program closes dropped generators at its end, a host between two entries: SPEC.md 5.2, A8), and a host's poll callback must run none (SPEC.md 4.6). A `KeyboardInterrupt` raised there leaves the code; its handler starts from what the whole `try` may end |
| another thread | end at once, in a program with threads (above) |

A list the function made and never let out of it stands across all of these but its own statements.
`tests/relations/between.py` has a function for each row a program can show.

**A program is taken to have threads unless it is seen that it has none.** `Relations.alone` is false until
`Relations.program` has looked, and it is set only for a program in which

1. no module is `threading` or `_thread`, whoever imports it, a standard module too: the front end loads
   what is imported, so the program's modules say it (and `--threads=always` says it of any program); and
2. the host has not declared that threads of its own run the program's code: `build(host_threads=True)`
   in the project file, or `--host-threads`. The program's HIR as JSON carries the declaration.

`--threads=racy` (SPEC.md 5.3, T2) changes nothing in these proofs: a list other code may reach keeps no
relation there either. In a program with threads the lowering has a second proof beside them, for a loop's
counter below the length of a list that nothing in the loop resizes (`Analysis.prove_indices`): by default
the loop asks once, before it starts, whether the list is unshared, and reads without a check only then;
under `--threads=racy` it does not ask, as T2 allows. A job has a heap of its own, which no other thread changes. A host that lets a second thread in without
the declaration breaks SPEC.md 9.3 rule 1, today as before.

**The declaration is for the proofs only.** It does not make the runtime safe for threads: neither the
containers, nor the collector, nor the module variables. `import threading` does that (SPEC.md 5.3).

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
machine. Past a limit the answer is "not proven".

| Limit | Value | Name | Past it |
|---|---|---|---|
| hypotheses for a goal, first try | 8 | `Relations.few_hyps` | the second try |
| hypotheses for a goal, second try | 24 | `max_hyps` | the farther ones are left out |
| additions for a goal | 100 | `Linear.max_additions` | not proven |
| inequalities alive at once | 60 | `max_live` | not proven |
| a factor | below `2**30` | `max_factor` | the inequality is dropped, never rounded |
| a constant | up to `2**62 - 2` | `max_const` | the same |
| candidates of a join or a loop | 32 | `Relations.max_candidates` | the later ones are left out |
| changed ints compared with each other at a join or a loop | 6 | (`join_with`, `loop`) | no such pairs |
| facts of one side tried at a join | 8 | (`join_with`) | the later ones are left out |
| rounds of a loop | 6 | `max_rounds` | the loop has no candidates |
| statements walked, a function | 4000 | `max_walked` | each loop is walked once, with no candidates |
| additions, a function | 400,000 | `max_spent` | nothing more is proven by additions |
| additions, a module | 1,000,000 | `max_module` | the same, for the functions after it in the module |
| the length of a container | `2**48` | `len_max` | (no list is longer) |

The hypotheses are those connected to the goal through shared atoms, nearest first (a fact is taken
only for an atom it has with the sign that cancels; of one atom's, those with fewer atoms first).
Atoms are eliminated in a fixed order (the fewest pairs, then the oldest atom), and the search ends
when no inequality is left that the negated goal is part of. The values are measured: hypotheses and
candidates doubled and additions six times as many proved 0.2% more, in 2.6 times the time.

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
  each index written in it against its container's length (of `h ^ b` and `h | b` also `h` and `b`:
  `h = table[h ^ b]`);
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

**Limits**: section 4's table. A loop past its rounds, or in a function past its statements or additions,
is walked once with no candidates, every binding it may end being ended by what is written in it.

**`try`**: a handler and the `finally` start from the state before the `try`, less every binding the
statement may end.

## 6. What uses it

- **Bounds checks.** For `xs[i]` of a list, a str, a bytes or a bytearray, and a store into a list:
  `0 <= i < len(xs)` proven compiles to `xs.unchecked(i)`. `-len(xs) <= i < len(xs)` proven keeps the
  checked form, which cannot fail. This replaces the proofs of the lowering, which knew `range()`
  counters and `n = len(xs)`. They kept the check of a list in a field, for the threads;
  here a field is as good as a local, in a program without threads (section 3).
- **The raise sets**, and with them `@noraise`: a proven index raises no `IndexError`, a `//`,
  `/` or `%` by a value proven not to be 0 no `ZeroDivisionError`, a shift by a count proven not
  negative no `ValueError`, `xs.pop()` of a list proven not empty no `IndexError`. The walk therefore
  runs before `Effects.raises_and_fails`.
- **Ranges**, and with them `@noalloc` and machine integers: an `int` operation, or an operand of
  one, whose atoms have constant bounds by the facts has that range. `lo`, `hi` and `mid` above get
  `[0, 2**48]`, where rule 4 of SPEC.md 3.3 gave them none. The bound is intersected with the range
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

So what the compiler hands over for a function is: the kept facts at each join and loop head, and for each of
them and each goal its certificate. `snakehead check --certificates FILE` writes it ("The document", below);
a check without it keeps none of this and takes no longer.

What it does not cover: that the lowering writes `unchecked` only where the goal was proven. `--assert-ranges` checks
that where the program runs (`tests/corpus_test.py --assert-ranges`; `tests/runtime/proven_checks.cpp`: that a wrong
proof stops there).

**What is proved so far.** `snakehead-formal relations` does not read these certificates: a walk of its own, proved sound
(`formal/theories/Relations.v`), follows each function's int locals and lengths and proves the answers of section 6 again,
with proofs an unverified search finds. Which functions leave every length as it was it finds itself, as a table checked to be
closed under calls, and does not read `Touches`. It knows nothing of fields and elements, and takes no program with threads; `formal/README.md` has how much it proves, `tests/formal/relations_left.txt` what it does not. The other checks of
`snakehead-formal` take the program as it is analysed without relations: the raise sets and the ranges they verify are the wider
ones, not those a build uses. An answer the walk does not prove is checked by `tests/certificates.py` and `tests/relations_test.py`
alone, neither of which is proved. (`interp` and `build` run the program with relations.)

### The certificate's format

One format for each use: an index, a divisor, a kept fact, an edge not reached. It is `Linear.cert`, whose
fields a checker in Rocq has as

```
Record term := { k : Z; cs : list (nat * Z) }.       (* k + sum of c * atom *)
Record step := { parts : list (nat * Z); div : Z }.
Record cert := { hyps : list term; steps : list step }.
```

- **A term**: `cs` in increasing order of the atoms, each atom once, no factor 0. An atom is a number, which
  means something only within one function; a hypothesis `t` says `0 <= t`.
- **The lines** are the hypotheses, numbered from 0, then the steps in order. A step's `parts` are pairs of
  the number of an earlier line and a factor above 0. Its value is the sum of those lines times their
  factors, then every atom's factor divided by `div`, exactly, and `k` divided and rounded down
  (`Z.div`). `div` is above 0; 1 where nothing is divided.
- **Accepted** if there is a step, every step keeps these rules, and the last line has no atom and `k < 0`.
  Anything else is refused, never repaired.
- **What the hypotheses are** is the other half, and the checker's own to see: each is one of the facts that
  hold at the place of the goal (or an atom's own bound, `a - lo` or `hi - a`), or the negated goal, which for
  the goal `g >= 0` is `-g - 1`. Hypotheses no step needs are left out, the negated goal too where the facts
  alone cannot hold (that place is not reached); so the checker compares terms and does not count on
  positions. For an edge that is not reached all are facts.
- **A constant bound** (`lo <= t <= hi`, for a range) is two goals, `t - lo` and `hi - t`, each with a
  certificate of this format.
- **No limit is part of it.** The numbers written fit in 63 bits; those of the lines between may not, beside a
  bound near `2**61`. A checker over `Z` needs no bound of its own and accepts all that `Linear.check` does.

As text it is JSON in the style of hir-json.md, constants, factors and divisors as decimal strings (as that
format's numbers a program computes with), the rest as numbers. This is `mid < len(xs)` of section 5's search,
with the atoms 0 `lo`, 1 `hi`, 2 `len(xs)`, 3 `(lo + hi) // 2`:

```json
{"hyps": [{"k": "0",  "cs": [[1, "-1"], [2, "1"]]},
          {"k": "0",  "cs": [[0, "1"], [1, "1"], [3, "-2"]]},
          {"k": "-1", "cs": [[0, "-1"], [1, "1"]]},
          {"k": "0",  "cs": [[2, "-1"], [3, "1"]]}],
 "steps": [{"parts": [[3, "2"], [1, "1"]], "div": "1"},
           {"parts": [[4, "1"], [2, "1"]], "div": "2"},
           {"parts": [[0, "1"], [5, "1"]], "div": "1"}]}
```

The lines are `hi <= len(xs)`, `2*mid <= lo + hi`, `lo < hi`, the negated goal `len(xs) <= mid`; then
`2*len(xs) <= lo + hi`, `len(xs) + 1 <= hi` (rounded: half of `2*hi - 2*len(xs) - 1`), and `0 <= -1`.

What has to be proved of the checker, with `eval v t` the value of a term for the integers `v` of its atoms:

```
derive c = Some t -> (forall h, In h (hyps c) -> 0 <= eval v h) -> 0 <= eval v t
check c = true    -> ~ (forall h, In h (hyps c) -> 0 <= eval v h)
```

The second follows from the first; and with the hypotheses facts that hold and `-g - 1`, it gives `0 <= g`.
### The document

`snakehead check --certificates FILE` writes `{"format": "snakehead-relations", "version": 3, "modules": [...], "answers": [...]}`, a
module being `{"module", "file", "functions"}`. A change of what a document may hold is a new version. A function is

| Key | Value |
|---|---|
| `name` | as `--relations` names it; one for each instance of a function checked once per type |
| `complete` | whether every proof the walk relied on is here. `false` where the last walk of a loop's body met a limit that the one before did not: then some proof is `null`, and a checker takes nothing of the function as proven |
| `atoms` | `{n, name, lo, hi, defs}`, named by their place in this list, `n` their age (below): the bounds every value of it has (`null`: none), and the inequalities that define it (a quotient's two) |
| `facts` | `{n, t, at, meet, rule}`, named by their place, older ones first, `n` their age: `t >= 0`, found at the statement `at` (`[line, column]`); `meet`: the join or loop that kept it, or `null` where a rule of section 2 gives it; `rule`: below, or `null` |
| `meets` | the joins and loops, below |
| `goals` | `{k, at, text, used, node, of, value, proof}`: `k` is `index_low` (`0 <= i`), `index_wrap` (`-len <= i`), `index_high`, `nonzero`, `count`, `nonempty` (an answer of section 6), `low` or `high` (a constant bound), or `side` (what a rule of the walk asked before it used it: that an operand is not negative, say). `used` is `false` where the operation was asked about twice and the other answer is weaker |

`node` is the number of the operation the goal is about, by which an answer names it (`null`: a `side`, or a bound
nothing goes by); for a constant bound `of` is the term and `value` the bound: the goal is `of - value` or
`value - of`. (Version 3 added these three and the answers.)

**The answers** are what the compiled code goes by: `{k, node, at, lo, hi}`, `k` being `inside` (an index read without a
check), `wraps` (one that cannot raise), `nonzero`, `count`, `nonempty`, or `range`, whose `lo` and `hi` are the bounds
a range was cut by. They are read from the answers the back ends ask, of the program after the rewrites of the
HIR ([hir-opt.md](hir-opt.md)), and not from the proofs: a checker refuses an answer that has no proof of each of
its parts in a function it accepts. `python tests/certificates.py --programs` does so for every program of the corpus test
and prints how many there are; CI runs it at every push.

**A proof** is a certificate with two keys more: `goal`, the term proven not negative (`null`: that the facts cannot
all hold), and `why`, one entry for each hypothesis: `["fact", n]`, `["lo", a]` (`a - lo`), `["hi", a]` (`hi - a`),
`["def", a, i]`, or `["goal"]`, the negated goal.

**A rule** is what a fact needs beside the program's text: `{k, bits, value, of, proofs}`, `k` being `or` or `xor`. The fact
is `2**bits - 1 - value`; `of` are the operands `a` and `b`, and `proofs` those of `a`, `2**bits - 1 - a`, `b` and
`2**bits - 1 - b`, from older facts only. The lemma is that of two numbers of `bits` bits. That `value` is the
operation of these operands is of the kind of the next section's second point. (Version 2 added it.)

**A meet** is `{k, age, at, atoms, unreached, facts}`, `k` being `join` (its edges are the two sides) or `loop` (the first edge
is the entry, the others the ends of a pass: the end of the body, each `continue`).

- `atoms`: `{atom, values}`, the new atoms with the term each is on each edge. A loop's counter of passes is 0 at the
  entry and itself plus 1 at the end of a pass.
- `unreached`: for each edge `null`, or the proof that its facts cannot all hold.
- `facts`: `{t, fact, edges}`: what was kept, its number in the function's `facts`, and for each edge the proof of `t`
  with the new atoms replaced by their values there (`null` only on an edge with a proof in `unreached`).
  `fact` is `null` where `t` is a bound of a join's new atom (its `lo` or `hi`, which rest on these proofs), or
  where it became no fact, others saying as much. Each bound of a join's new atom is here. The atoms of a loop have the bounds of their types only.

**Age** keeps the proofs from resting on themselves. Atoms and facts are numbered by one counter (`n`) in the order the
walk made them, and `age` is where it stood before the meet: what the meet made has a greater number (but for a loop's
counter of passes, which may be older). The proofs of a join's edges and of a loop's entry, and the values there, speak
of no atom the meet makes and use only atoms (with their bounds) and facts whose number is at most `age`; a rule's proofs,
only what is older than its fact. An atom is new in one meet and once in it. So what holds before cannot rest on what is kept. At the end of a pass they may be the loop's own: that is
the induction. The proofs of a pass's end are those of the last walk, whose facts are the ones the goals inside use.

`tests/certificates.py` is such a checker, a file of Python that shares nothing with the compiler.
`tests/relations_test.py` runs it on the programs of its tests, and on every random one; of 12,000 of these it
refused none, and 3 functions were not complete. The test also alters documents in 20 ways, and forges 22 more, that a checker has
to refuse.

### What a checker finds from the HIR

The document proves each inequality from others. Three things it does not hold, and a checker of a whole function has
to find from the program's HIR, by the walk's rules (point 2 above):

1. **Whether a fact is there to use.** The document names the statement that found a fact (`at`) or the meet that
   kept it, not that a rule of section 2 gives it there, nor that the place of a goal is reached only past
   it: a fact of one branch does not serve the other, in a goal or in a
   proof that an edge is not reached.
2. **Which term an expression is.** The goal of `xs[i]` is a term; that it speaks of the value `i` has there, and
   of the length `xs` has there, follows from the bindings and from what ends them (section 3).

3. **What the walk gives without a proof**: a fact with neither `meet` nor `rule` (a rule of section 2 gives it), an
   atom's `defs`, and the bounds of an atom no join made (its type's).

A table of each expression's term would spare a checker part of the second. It is not written: it is one more table
if a checker turns out to need it.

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

**Why the others stay.** Counted with 0.2 at `731d4c82` merged, over `selfhost/`, `tests/corpus`, `bench/` and the drafts of `tools/`, with the
parts of `stdlib/` that they and `tests/cases` use, each index once: 244 of 422 keep their check. The reasons were
given by hand from `--checks` and the source, one for each index, the first where several hold:

| Reason | programs | `selfhost/` | `stdlib/` | all |
|---|---|---|---|---|
| the index was read from a list or a field, or is a call's result (`values[h[0]]`, a number of a JSON file) | 11 | 65 | 24 | 100 |
| something between may change the list: a comparison of a type parameter's values, a `yield`, a call | 0 | 3 | 44 | 47 |
| the length is not known: of a list a call returned, of one of two lists that go together, of a list in a list | 13 | 20 | 5 | 38 |
| the index is a parameter, also of a closure: only the callers know it is inside | 5 | 11 | 17 | 33 |
| it is inside, but may count from the end: the check stays and cannot raise | 1 | 17 | 2 | 20 |
| a product, or a sum of counters the candidates do not have | 4 | 0 | 1 | 5 |
| the index may be outside, and the program catches the `IndexError` | 1 | 0 | 0 | 1 |
| **kept, of the indexes** | 35 of 116 | 116 of 171 | 93 of 135 | 244 of 422 |

39 of `selfhost/`'s are the reader of the HIR's JSON, whose indexes are data; 64 of `stdlib/`'s are `heapq`, where
each `<` of two elements may run code that holds the list.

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
variable after its loop. Reviews found four more, which its programs could not show then: a factor times a
constant near `2**60` that wrapped in the compiler's own ints, a module variable rebound as the target of a
`for` over an iterator, a `with` or a `yield`, and `abs()` with `--int 64` twice
(for `-2**63`, and taken for the same value as `-a`); each has its test now
(`tests/relations/wraps.py`, `rebound.py`), and the random programs have such
constants, and a run of their own with ints of 64 bits that wrap. Of 23 faults put into the analysis on purpose (an alias forgotten, a
`continue` not looked at, a handler that starts from the wrong state) it finds 21; of the other two one
changes no answer it can show (candidates about atoms that change with a pass), and one needs
`xs[i] += f(xs)`, which it does not write. `--build`: 140 random functions compiled with
`--assert-ranges` and with AddressSanitizer print what CPython prints.

## 10. Points for the owner

1. **Lists in fields** lose their check where the program has no threads (section 3, which also says how that is
   known). `build(host_threads=True)` is a new word of the project file, for the proofs only.
2. **The limits are part of the language** by SPEC.md 3.3's rule, since `@noalloc` and `@noraise` accept
   by them. Until 0.3 is out they are free to move.
3. **An ordinary function that is accepted under `@noraise` may stop being so** when a call in it starts to
   change more (the callee now shortens a list): the claim's error names that call.
