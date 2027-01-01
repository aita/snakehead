# Rewrites of the HIR

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-31). `presize` was tried and dropped.

The plan, the measurements it rests on, and each rewrite's preconditions, written as lemmas to be
proven later on a formal model of the HIR.

A stage between the analyses and the two back ends rewrites the checked program into a cheaper one
that does the same. Both back ends (the lowering to C++ and the register VM's code generator) take
its result, in the dev profile as in the release profile: what is tested is what ships. `lend.ml`, beside
the rewrites, is none of them: it writes what the lists of dynamic code need where they meet typed code
([dynamic-speed.md](dynamic-speed.md), section 4), when the program is checked and whatever the switches say.

## Where it runs

```
check -> analyses, verdicts -> [snakehead emit hir writes here] -> rewrites -> analyses again -> C++ | VM
```

- **It reads** what the first run of the analyses found: what an expression may raise and whether
  it may fail (`Effects`), side-effect levels (`Levels`).
- **The analyses run again** on the whole program when a rewrite changed any body, so escapes,
  claims, ranges, levels and raise sets are those of the code that is compiled. The second run's
  cost is small (below), and one rule, "every fact is of the program compiled", is simpler to keep
  than a list of the facts each rewrite preserves.
- **HIR JSON** (`snakehead emit hir`) is written before the rewrites. `cpp -X from-hir` and
  `vm -X from-hir` rewrite what they read, as a program just checked.
- **The reports** of `snakehead check` (`--report=effects`, `--report=escapes`, `--report=ranges`, `--report=bounds`) are of the
  program as written; `--report=rewrites` is the rewrites' own.

### Whether a program is accepted

It must not depend on `-X no-opt`, the verdicts of `@noalloc` and `@noraise` included. Two ways:

1. **Judge before the rewrites** (recommended, and built). The first run of the analyses decides:
   its errors and warnings are the program's. The second run decides nothing; an error in it is
   the compiler's (`internal error`), as one of the lowering's assertions is.
2. Let the specified rewrites count: `@noalloc` would accept `sum([x * 2 for x in xs])`. The
   preconditions would then be part of the language: a change of one, or of an analysis one
   reads, could reject a program that compiled, and `-X no-opt` would have to keep the
   verdict of the rewrites it does not run.

With the first, a claim is about the source, stays put when the compiler gets better or worse, and
costs a user of `@noalloc` one loop written by hand. The second can be added later for a
rewrite whose rule is worth specifying, without breaking a program; the reverse is not so.

The first has an obligation: **a rewrite never breaks a claim**. A function found `@noalloc` before
must be so after. The second run checks it, since it judges the claims too.

## The switches

| | |
|---|---|
| `-X no-opt` | no rewrite |
| `-X no-opt=NAME[,NAME]` | all but these; `quick`: no quick copies of loops and no quick ways through functions, which are the lowering's ([quick-loops.md](quick-loops.md), [quick-functions.md](quick-functions.md)); `branch`: an exception object wherever something fails, which the back ends else leave out where the clause cannot tell ([exceptions.md](exceptions.md)) |
| `SNAKEHEAD_NO_OPT=1`, `SNAKEHEAD_NO_OPT=NAME,...` | the same, for a test suite |
| `opt = false` in `[build]`, `opt = ["NAME", ...]` in `[build]` | in `snakehead.toml`: no rewrite, or these alone |
| `snakehead check --report=rewrites FILE` | each rewrite applied, with its line, and each candidate turned down with the first precondition that failed |

The command line is over the environment, which is over the project file. An unknown name is
an error in each.

## What a rewrite may do

- It makes only HIR the checker could have made. No constructor or field is added for one, so
  neither back end knows that the stage exists.
- Its new locals are hidden names, of a function's own (`Context.new_var`).
- Its statements have the source places of the code they replace, so a traceback names the
  same line. After a change, the whole body's statements get fresh ids, in order: the
  placement of declarations compares the ids of siblings.
- A constrained generic function is rewritten in its instances alone. Its own body, theirs one after the
  other, is made of their new statements: the analyses mark statements by id, and what they mark there is asked
  when an instance is lowered. A statement after one instance's `return` is another's, not a dead one.
- It never touches a local the user wrote, except to read it.
- A decision that reads a whole-program fact is recorded for the function it is made in
  (`Facts.note`), with the facts its lowering reads.

## Measurements

Instructions (`valgrind --tool=callgrind`), release profile, clang 18, Linux x86-64.

### Kernels

Each kernel written twice, as a program has it and as a rewrite would leave it, on lists of 200
elements: instructions an element, the program's own set-up taken off.

| kernel | as written | rewritten | |
|---|---|---|---|
| `sum([x * 2 for x in xs])` | 88 | 40 | -55% |
| `sum([...], 0.0)`, compensated | 88 | 37 | -58% |
| `min([x * 2 for x in xs])` | 99 | 38 | -62% |
| `len([x for x in xs if x > 50])` | 52 | 20 | -62% |
| `sorted([x * 2 for x in xs])`, sorted in place | 253 | 249 | -2% |
| `",".join([w for w in ws])`, `+=` in a loop | 149 | 321 | **+115%** |
| `"(" + w + ", " + w + ")"` as one f-string | 1174 | 521 | -56% |
| `len(b"some bytes")`, the literal made once | 158 | 34 | -79% |
| `d[w] = d.get(w, 0) + 1`, as `in` and `+=` | 543 | 552 | +2% |
| `if w in d: t += d[w]`, as `get` | 155 | 161 | +4% |

### Programs

Which of them hold something to rewrite, and how much of their instructions it is:

| program | instructions | |
|---|---|---|
| `compiler/python/print_cpp.py --trees`, 5 trees | 802 M | `str` + `str`: 243,464 calls, 7.3%, most in chains; `bytes` literals: 187,600 objects, 3.1% and their share of the collector; 6 `join` of a comprehension |
| `compiler/python/check_effects.py`, 5 programs | 285 M | `bytes` literals: 111,656 objects, 5.2%; 15 comprehensions given to `any` or `all`, which build no list already |
| `bench/shadow_stack/words.py` | 85 M | dict lookups 15%, two for each `counts[w] = counts.get(w, 0) + 1` |
| `bench/vm_jit/typed.py` | 679 M | dict lookups 10%, the same statement; three comprehensions over a `range` |
| aobench, nbody, bintrees, `interp.py` | 113 M, 178 M, 139 M, 35 M | nothing |

### What follows

- **fuse** pays where it applies, in programs and not in the compiler's own port: built, first.
  `join` is left out: its list is walked twice so that the text is allocated once, which a `str`
  grown in place does not match.
- **Literals**: a `str` literal of 2 to 64 bytes is one object already, found by its address
  (`str::of_literal`), one of 0 or 1 is static, and an `int` past 64 bits is a static constant.
  A `bytes` literal is an object an evaluation: the gap, and the port's largest gain.
- **concat** (a chain of `str` additions as one f-string) was behind the condition "if the gain is
  shown": it is, so it comes before presize.
- **One probe** for a dict's `get` then set needs an operation of the runtime: rewriting it to other
  HIR gains nothing. `if k in d: d[k]` as `get` gains nothing.
- **A builder for `+=`** is not planned: the runtime grows a `str` in place.

Order: the stage with `simplify` and `fuse`; `bytes` literals; `concat`; `presize` (dropped); one probe.

## The rewrites, and their lemmas

Each lemma says that the body after the rewrite has the runs of the body before: the same output,
the same calls of the program's and the host's code in the same order, the same result or
exception, with the same traceback. Allocation, and the points where a collection or an interrupt
may come, are not part of a run. The preconditions are tested in the order given; the report names
the first that fails.

### simplify (built)

- **Constant condition.** `if True: A else: B` runs `A`; `while False: A` nothing; `not`, `and`, `or` and a
  conditional expression of a `bool` constant likewise. A constant reads nothing and raises nothing.
  An operand after a deciding constant is never evaluated; one before it stays.
  *Precondition*: what is dropped holds no `yield` or `await` (a generator's states are made from them) and no nested
  function (the module lists its definition).
- **Dead statement.** After a `return`, `raise`, `break` or `continue` no statement of the same block runs.
  *Precondition*: the same. The statements that build a comprehension are left whole: the last of
  them may be all that declares the local it gives.
- **Copies of hidden locals** were to be here: dropped. The corpus (524 programs) has 37 assignments of
  one hidden local to another. 22 set a value that changes in a loop, so they are no copies to
  remove; the others cost a register move the C++ compiler takes away.

It also drops the test that bytes are there, which the checker writes before a word is read or written
(`struct` with a constant format, `int.from_bytes(b[i : i + 4], "little")`; Semantic.Struct_expand), where the ranges of
both sides, cut by relations, answer it. Only that test: a comparison of the program's own stays.

Of dynamic code it rewrites two loops more:

- **Pairs that are counted.** `for pair in zip(a[:-1], a[1:]): d[pair] += 1` makes two slices, a `zip` and a tuple a round, and the tuple is
  looked at once. It is lent one pair again and again, which reads the lists where they are (`dyn::loop_pairs`).
  *Precondition*: the loop's body is that statement alone, so nothing else sees the pair. Where the runtime is about to keep the key, or to run
  code of the program's (a key's `__eq__`, a `__missing__`), it makes the pair a tuple of its own and the slices copies first
  (`before_own_code`); an argument that is no slice is read as it is at each step, as `zip` does.
  Where the lists have a type (`list[int]`, `list[str]`, `list[bytes]`, `list[float]`) and the key is an `Any` made of the pair, they are lent as they
  are too. Tests: `tests/cases/dynamic_lent_pairs.py`, `dynamic_lent_typed_pairs.py`.
- **An item changed by a value.** `d[k] += v` is a read of the item, an addition and a store: they become one operation (`dyn::aug_item`), which looks
  the key up once. *Precondition*: `d` and `k` are locals or constants, the same in both, and reading `v` runs nothing.

And of a class of the standard library's, a call that asks first whether it has anything to do:

- **A call that may do nothing.** `log.debug("...", x)`, a statement, becomes `if log._snk_debug_on(): log.debug("...", x)`, so that a call that is to do nothing makes no
  tuple of `*args` and no dict of `**kwargs`. *Precondition*: the method's whole body is an `if` of a method of `self` without parameters, the call makes
  a tuple or a dict, and its arguments are locals, constants and displays of those, which run nothing. Not on the VM. Test: `tests/cases/std_logging.py`.

Before the check, `Syntax.Held_ranges` takes a range out of its local in dynamic code: `times = range(n)`, read by nothing but one `for _ in times` of the
same block, is the int `n` and `for _ in range(times)`, which counts on machine ints. What `range(n)` raises of an `n` that is no int is raised where
it stood. Test: `tests/cases/dynamic_held_ranges.py`.

### spread (built)

A loop over a call of a generator of `itertools`, or over a deque, written out as the generator's own loops, with the
caller's body where the `yield` is: no element comes through a call of `next()`. Built for `chain()`, `pairwise()`, `count()`,
`repeat()`, `cycle()`, `takewhile()`, `accumulate()`, `islice()`, a deque's `__iter__` and `__reversed__`; and
`functools.reduce()`, a loop of its own, is written out where it is called. So are loops over `map()` of one source,
`filter()`, `zip()` and `reversed()` of lists, whose iterators are the runtime's, `math.prod()` of ints or floats, and `with contextlib.suppress(E):`, which becomes a `try` with an empty `except E`.

- **Lemma.** The caller's body runs exactly while the generator is suspended at its one `yield`, so in the place
  of the `yield` it keeps the order of all that is taken and seen. A `break`, a `return` or an exception of the body
  leaves the generator suspended for good, and it holds nothing to close.
- *Preconditions*: the body holds no `yield` or `await`; nothing is unpacked (`chain(*xs)`); every
  source is a list, whose iterator closes nothing and reads by index up to the length it has then, as a loop over the
  list does. The source of `takewhile()`, `accumulate()` and `islice()`, and of `reduce()` with an initial value, may be another of
  these generators: the lemma holds of the inner one, whose caller is the outer one.
- `pairwise()` and `accumulate()`: the elements are ints, floats, strs or tuples of those (what a hidden local holds
  before the first); without a function, `accumulate()` adds ints or floats alone.
- `islice()`: the step is a constant, and each other limit is an int or None by its text. Limits that are not constants are tested where
  the call is, and wrong ones go to the call itself, which raises. Of another generator it takes one element more
  than CPython does, so it is written out only where to take one is seen by nothing (no function is called, no deque is read).
- A deque's state is compared before each element and once after the last, as `_deque_items` does; `_deque_items_reversed` sees
  the end first. Its two lists are read anew for each element: `reverse()` exchanges them and is no change of the state. A class of
  the program's that has another `__iter__` leaves all loops over deques as they are.
- A `break` of the body leaves both loops of `chain()` and `cycle()`: it sets a hidden flag, which the outer loop tests.
- A function given as a lambda whose result is an expression that raises nothing is written out too: that it is not called
  is seen by nothing. Any other is called, so that a traceback has it.
- A StopIteration that the function given to one of them raises is that iterator's own end, as in C: where the function may raise
  one, by its raise set, each call is in a `try` whose handler leaves the loop.
- `Spread.given` says that the call is certain to run the library's function. Where a program may put another
  function in its place, it is to say no.

Nanoseconds for each element of a loop over 1000 (clang 18, release), typed or not:

| | before | after | PyPy 3.11 |
|---|---|---|---|
| `chain(d, d)` | 4.3 | 0.8 | 0.8 |
| `pairwise(d)` | 13.9 | 1.3 | 4.8 |
| `accumulate(d)` | 6.0 | 1.3 | 4.7 |
| `islice(d, 10, 1000, 2)` | 14.5 | 0.8 | 54 |
| `takewhile(lambda v: v < 1000, count())` | 8.1 | 1.3 | 3.5 |
| `islice(cycle([1, 2, 3]), 1000)` | 13.0 | 1.3 | 2.3 |
| `reduce(lambda a, b: a + b, d)` | 2.9 | 1.1 | 0.8 |
| a deque | 8.8 | 1.3 | 1.2 |
| `with suppress(KeyError): ...` | 35 | 0.8 | 0.7 |

Tests: `tests/modules/opt_spread`, `tests/modules/opt_spread_own`, and random programs against CPython, `tests/spread_fuzz_test.py`.

### fuse (built)

`C` is `sum`, `min`, `max`, `len` or `sorted`, and its argument a comprehension's list `v`.

- **Fusion.** The statements that build `v` make it empty once, before the loops, append to it in one
  place, and name it nowhere else. Then `C`'s step on an element may run right after the element's
  evaluation, not after the last one's, and `v` need not exist.
  *Preconditions*: `v` is a local of the function's own, not shared with a closure; it is named exactly
  twice; the step raises nothing, runs none of the program's code, and reads and writes only
  hidden locals. The last one holds by the type of the elements: `int`, `float`, `str`, and for `min`
  and `max` tuples of those.
  Where an element's evaluation raises, `C` had not begun, and the step's work is seen by no one.
- **The other arguments** run where the call's order of evaluation has them. Where the elements come from an
  iterator that is before they are taken: an argument that is not settled is then held in a hidden local before the
  loops.
- **sum of ints** is exact, or modulo 2\*\*64 or 2\*\*32 where the program's int wraps (`int`), so a start that is
  not settled (a literal, or a local nothing assigns meanwhile) is evaluated after the loops, as before, and added last.
- **sum of floats** makes the operations of `snakehead::list_fsum` in its order: the compensated sum of
  CPython 3.12. *Precondition*: the start is settled, since it is the first operand.
- **min and max** keep the first element and replace it by one that compares less (greater): the same
  one among equals, and a nan only where it is first. After the loops, where there was no element,
  the consumer itself is called with an empty list, for its error; or the default is
  given. *Preconditions*: no `key=`; the default has the elements' type and is settled.
- **len** counts. An element that does nothing but give its value (level `Pure`, raises nothing, does
  not fail) is not evaluated; any other is.
- **sorted** becomes `list.sort()` on `v`, which nothing else holds. The key function of
  `sorted(..., key=f)` cannot see `v`.

What it left as it was: `any` and `all` (the checker writes them as loops), `str.join` (above), a
`set` or `dict` comprehension (its size is not the count of its elements).

Both back ends met HIR they had not seen: a comprehension whose value is an `int`. The lowering took
the local it gives for read by no one, so that eager freeing could have given a big integer back while
it was held; `Eager` counts that read now. `Ranges` gives such a comprehension its local's range.

### Results of the first step

Instructions an element, on the kernels above, the program's own set-up taken off:

| kernel | without | with | |
|---|---|---|---|
| `sum` of ints | 88 | 26 | -71% |
| `sum` of floats | 88 | 37 | -58% |
| `min` of ints | 99 | 24 | -76% |
| `len` | 52 | 20 | -62% |
| `sorted` | 253 | 246 | -3% |

The programs measured above take the same instructions as before, to within 200: `compiler/python/print_cpp.py`
has one candidate, run once a program, and the others none. `fuse` is worth its place for programs that
use these built-ins on comprehensions; the compiler's own port waits for the next steps.

- **Compile time**: on `compiler/python/print_cpp.py` (11 modules) the stage takes 0.06 s, all but a little of
  it the second run of the analyses, where the front end takes 0.4 s and the C++ compiler 11 s (dev
  profile). A program with nothing to rewrite does not pay the second run.
- **Code size**: `print_cpp.exe` 1,265,056 bytes (1,265,368 without), `check_effects.exe` 1,520,912
  (1,521,016).

### concat (built)

- **Concatenation.** `a + b + c` of strs is `f"{a}{b}{c}"`: both evaluate `a`, `b` and `c` in that order
  and give one text after the other. An operand that is itself a chain, an f-string or the
  `str()` of a number gives its pieces where it stands; literals beside each other become one. It is
  done where two strs or more would be made. *Preconditions*: the text of a piece is made of a value
  that no longer changes and by no code of the program's, which holds by its type (`str`, `int`, `float`,
  `bool`; an f-string holding anything else stays one operand).
  The text of an int past 4300 digits is a ValueError. Where the chain made an `int`'s text before an
  operand that does more than give its value, and nothing shows the int to be small, the piece is
  `snakehead::int_text(n)`, the test the checker puts into such an f-string: the first error wins, and
  nothing after it runs. An int on a later line than the chain's first is tested so too, for the line a
  traceback names; for the same reason a step of `fuse` has the place of its element.
- `s += a + b` and `s = s + a + b` of a local are left: their text goes into the object `s` holds
  (`Lowering.Eager`). A read of `s` as a piece of an f-string lends it now, as one in a `+` does.

`snakehead::format` of strs, numbers and literals takes their lengths, makes the one str and
copies each piece once; before, it joined copies of them in a `std::string` and read that again. So
f-strings gain as well. The work is in one function of the runtime (`detail::join_parts`); an instance of
the template only lists its parts.

### Literals (built, not a rewrite)

A `bytes` literal is one object in the program's data (`snakehead::bytes_literal<"...">`), outside every
heap, as the one-character strs are. In the VM it is a constant of the image (since version 26), made when the
image is loaded; it was made of hex digits at each evaluation. `str` literals of more than 64 bytes are
still made each time: no program measured evaluates one often.

### Results of the second step

Instructions, each step on top of the one before:

| | without | `bytes` literals | `concat` | |
|---|---|---|---|---|
| `compiler/python/print_cpp.py --trees`, 5 trees | 802.2 M | 769.3 M | 730.7 M | -8.9% |
| `compiler/python/check_effects.py`, 5 programs | 285.5 M | 260.0 M | 258.9 M | -9.3% |
| `print_cpp.exe` | 1,265,056 bytes | 1,266,208 | 1,247,856 | -1.4% |
| `check_effects.exe` | 1,520,912 bytes | 1,520,400 | 1,509,536 | -0.7% |

Again on 0.2 as it was at 731d4c82, whose compiler and programs had moved: with all the rewrites and the
literals `print_cpp.py` goes from 721.3 M to 652.3 M (-9.6%), `check_effects.py` from 308.0 M to 285.3 M
(-7.4%), `words.py` from 84.2 M to 75.6 M (-10.3%), `typed.py` from 590.8 M to 588.7 M (-0.3%).

And on 0.3 at 9218c2ab6: `print_cpp.py` from 841.2 M to 746.6 M (-11.3%), `check_effects.py` from 309.0 M to
275.5 M (-10.9%), `words.py` from 88.5 M to 82.7 M (-6.6%), `typed.py` from 602.5 M to 598.8 M (-0.6%). The loads of
`bench/host_frames` hold nothing to rewrite: their instructions and times are the same (`churn` +0.3%, the
others +0.0%).

A chain of five pieces: 1174 instructions to 494 (-58%). `len(b"some bytes")` 200 times 200 times in the
VM, start included: 59.5 M to 18.3 M.

### literals (built)

A list, a set or a dict of constants, written where it is looked into, is not made: `k in {1, 3, 6}`, `w not in ["a", "b"]`, `{"n": 1, "e": 2}[k]`,
`{...}.get(k)` and `{...}.get(k, x)`. `k` is compared with each constant (`in_literals`, `literal_item` and the others of `dict.hpp`; for a local, `or` of `==`).

- **Lemma.** Nothing but the look-up has the container, and what comes out of it is a constant: neither its identity nor its order is to be seen. `==` of
  ints, strs and floats is what their hashes and `__eq__` say, and runs none of the program's code. `k` is evaluated where it was, once. A key that is
  missing raises the `KeyError` of `k`.
- *Preconditions*: at most 64 elements, each an int, a str without a NUL or (in a list or a set) a float; a dict's keys differ, and its values are ints, strs, bools or floats
  (in dynamic code `None` too); `k` is of the elements' type.
- **Dynamic code**: a `k` that is a str, a small int or `None` when it runs is compared (`dyn::in_literal_set` and the others). For any other the container is made and
  looked into as before: its `__hash__` and `__eq__` run in CPython's order, and an unhashable one's `TypeError` is the same.
- Not a static object made once: it would be a root of the collector, published to the threads, and one for each heap of a job. No object at all is faster too.
- A container that has a name, is looped over, or holds something that is no constant (`{"+": add}[op]`) is left. The VM has `in` with a local alone; the rest it makes.

Instructions a round, with the loop's own (callgrind, `--release`):

| | before | now |
|---|---:|---:|
| `(i & 7) in {1, 3, 6}` | 1357 | 14 |
| `i & 7 in [1, 3, 6]` | 71 | 14 |
| `{"n": 1, "e": 2, "s": 3, "w": 4}[w]` | 880 | 34 |
| the same with `.get(w, 0)` | 1079 | 31 |
| dynamic: `x in {"n", "s", 3}` | 1637 | 46 |
| dynamic: `{"n": 1, "e": 2, "s": 3, 5: 4}[x]` | 1732 | 62 |

Tests: `tests/opts/literals.py`, `tests/cases/literals_looked_into.py`, `tests/cases/dynamic_literals_looked_into.py`.

### probe (built)

- **One lookup.** `d[k] = d.get(k, c) + x` becomes `d.add_or(k, c, x)`, an operation of the runtime's dict, and so
  does `if k in d: d[k] += x` with `else: d[k] = x` (and `not in`, the other way round), with `c` 0. Between
  the lookup of the read and that of the store nothing changes the dict, so both find one entry, or both
  none. *Preconditions*: `d` and `k` are the same expressions both times (locals, `self`, fields, constants, tuples of
  those); looking the key up runs none of the program's code (`int`, `str`, `bool`, Enums, tuples of those); the
  values are `int`, `float` or `str`, and in the second form `int`, for which 0 + x is x; `d`, `k`, `c` and `x` do
  nothing but give their values.
- The VM writes the store it stands for.

| | without | with | |
|---|---|---|---|
| `counts[w] = counts.get(w, 0) + 1`, a new dict for each 200 words | 543 | 372 | -31% |
| `if w in d: d[w] += 1`, `else: d[w] = 1` | 552 | 372 | -33% |
| `bench/shadow_stack/words.py` | 84.6 M | 76.0 M | -10.2% |
| `bench/vm_jit/typed.py` | 678.9 M | 677.4 M | -0.2% |

### bounds (built)

- **A loop for ints within a bound.** An innermost loop whose ints have no range (a parameter, a field's value, a sum under a
  `while`) is written a second time, for ints within a power of two, where the range pass (integers.md, section 2) proves its
  arithmetic in 64 bits:

  ```python
  rest = True
  if within(i) and within(n) and within(total) and within(k):      # -2**B <= x <= 2**B, B of each name's own
      rest = False
      i2 = i; n2 = n; total2 = total; k2 = k                       # std::int64_t in C++
      while i2 < n2:
          if not within(total2): rest = True; break
          total2 += i2 * k2
          i2 += 1
      i = i2; total = total2
  if rest:
      while i < n: ...                                             # the loop as it is written
  ```

  Every condition is one the range pass reads anyway, so nothing is assumed and it has no rule for this. A test at the
  entry is not enough for a sum under a `while`, which has no count: the guard at the head of the body gives its range
  for the round, and the loop as it is written goes on from where the copy stopped.

  *Preconditions*: the loop holds no other, no `try`, `with`, `yield` or nested function, calls no function of the
  program's (beside a call its ints are little), and is in no `try` or `with` (a handler would see the names as they
  were before the copy); it is not `while True:`; a name the loop reads before it sets it has a value before it; where
  there is a guard, the condition has no effect, as the loop asks it again (`while xs.pop() > 0:` has none).

  **A round done again.** An int that a round makes of something else (`int(x)` of a float, an item of a `list[int]`)
  is tested where it is made, and past the bound the loop does that round again from its head. Nothing sees it: up to
  there the round has only evaluated expressions of level `Pure`, which store and call nothing, and set names that no
  round reads before it sets them. An exception on the way leaves the copy as it would leave the loop, once. Another
  thread may store between the two reads of an item: the first value is dropped, so the run is one in which the item
  was read later.
- **The bound** is not a constant of the compiler. The copy is analysed with a small bound (2**24) for every name: if
  that puts fewer than 4 operations of a round more in 64 bits (on the way through it that has the most) than the loop
  has now, there is no copy. Then the largest bound, up to 2**61, with which as many are, by halves; then the guards
  that change nothing are taken away; then each name's own bound is raised as far as it goes. In `(y * w + x) * 3` `y`
  may be 2**30, `w` 2**31 and `x` 2**47.
- In dynamic code the loop is the typed copy of one written twice already (dynamic-speed.md, "Loops written twice"): it takes the
  copy's place, and what is beyond a bound goes to the loop of `Any`s, so there is no third version.
- Not on the VM, whose ints are tagged words either way, nor with ints of a fixed size.

| columns of textured, shaded pixels (12.8 million), release | as it was | with | ints that wrap (`int = "native"`) |
|---|---|---|---|
| with hints: instructions | 2,102 M | 1,090 M | 931 M |
| the same, ms | 90 | 46 | 46 |
| without: instructions | 3,676 M | 1,976 M | |
| the same, ms | 163 | 86 | |
| a sum over a `list[int]` with hints (10 million items): instructions | 622 M | 392 M | 222 M |
| the same, ms | 30 | 13 | 14 |

Of 3,002 innermost loops of the test programs and benchmarks 5 have a copy (and those written for it); the C++ of all golden files
grows by 167 lines of 505,000, the engine of dynamic-speed.md section 9 by 0.1% of its machine code. A build for size
(`--size=small`) has none. `tests/ranges_random_test.py` (typed) and `tests/typed_loops_random_test.py --cpp` (dynamic) have every
loop that can be written twice so, with values at the bounds; `-X assert-ranges` checks each proof as the program runs.

### Functions given by their type (built, not a rewrite)

`xs.for_each(lambda x: ...)`. A function value is an object on the heap that holds the closure's captures and is called through a pointer. A function that only calls
its parameter needs neither. In an optimised native build it is a C++ template of the parameter's type (`lower/by_type.ml`):

    template <class F_fn> void for_each(F_fn fn)

A call gives it the closure's struct as it is, and Clang sees the code that is called. Anything else is given as the `snakehead::fn` it was.

*Which*: a parameter of a function's type, with no default, that the body only calls or passes on to such a parameter. It is not assigned, and no closure captures it.
The function or method overrides nothing and is not overridden, is no generator, is never a value itself, has at most 150
expressions, and is not of the standard library. The program is seen whole and has no dynamic code. Both functions are still there, so tracebacks and the depth of
`RecursionError` stay. A local def that is only called or given so is its struct too.

*What a closure captures* (`Escape.through_closures`, in the same builds). An object captured by a closure, or whose bound method is given, used to escape for that. Now it
escapes only where the function value does, or inside the closure's body. So `node_pool` of Havlak's `find_loops` is in the frame. `check` and `hir`, and the verified
analysis, keep the old rule: more is on the heap for them, never less.

`SNAKEHEAD_BY_TYPE=1` has both in every native build, for the tests, and `=0` in none.

are-we-fast-yet's Havlak with hints at the size the suite runs it at, one iteration, with integers and collections as on `claude/05-typed-speed` and `claude/05-gc-speed`:

| | instructions | misses of a 2 MB cache |
|---|---:|---:|
| before | 1.92G | 14.7M |
| functions by type | 1.62G | 13.1M |
| and captures | 1.55G | 12.2M |
| the suite's C++ | 1.13G | |

`bench/instructions.py` looks for the loops 2 times and not 51, and Havlak is nearer to C++ there than at the size the suite runs it at.

### presize (tried, dropped; in another form built)

As a rewrite it was not worth it, as the rest of this section says. Since 0.4 the lowering does it (`Lexpr.walked`), because a list whose size is
known has its items in its own cell: one allocation, where the request cost a second one before. It asks where a round of the loop
appends exactly once, by a comprehension or written out, and the list walked is a local or a field. `[]` of dynamic values has room for four in its cell
for the same reason (`list::to_fill`). In pyperformance's raytrace, whose lists of nine tuples are made for each ray, that took 5% of the time.

A list comprehension with one `for` and no `if` over something of a known length asked for its room before
its loop. Correct everywhere it was tried, and no gain where it counts:

| | without | with | |
|---|---|---|---|
| a list of 200 `x * 2`, a new one each round, set-up included | 5.2 M | 4.3 M | -18% |
| the same, of 8 | 5.0 M | 4.7 M | -7% |
| `compiler/python/print_cpp.py --trees`, the collector's instructions apart | 657.2 M | 659.1 M | +0.3% |
| `compiler/python/check_effects.py`, the same | 220.4 M | 220.3 M | -0.05% |

The lists programs make this way are short: up to four elements take one block either way, and the
request costs what a longer one's second block does. For a dict, room for a key a round costs up to 68%
more where the keys are few; a set's order is CPython's, which comes from the size of its table, so a set
may not be given room at all.

The collector's instructions are apart because what a collection marks depends on when it runs: a change of
a few allocations moves the total of `check_effects.py` by 1.7% with no change in the program's own work.

## On the VM

Instructions of `shvm` for the kernels above (an element, the program's own set-up taken off), clang 18,
Linux x86-64:

| kernel | without | with | |
|---|---|---|---|
| `sum` of ints | 292 | 236 | -19% |
| `min` of ints | 306 | 272 | -11% |
| `len` | 236 | 223 | -5% |
| `sorted` | 552 | 548 | -1% |
| `concat`, a chain of five pieces | 2174 | 1040 | -52% |
| `d[w] = d.get(w, 0) + 1` | 908 | 909 | 0 |
| `if w in d: d[w] += 1`, `else: d[w] = 1` | 919 | 908 | -1% |

The sum of floats is left as it is for the VM: its steps written out took 23% more instructions than the
native that adds a list. This is the one place where the two back ends are given different HIR, and
`snakehead check --report=rewrites` reports the C++ path's.

A function there has 256 registers, one for each local. A body that rewritten would need more than 200, by a
count of its locals and of the operands an expression holds, is left as it is written, so that `snakehead build --vm`
takes the programs it takes with `-X no-opt`.

`concat` makes f-strings of at most 32 pieces, since the VM holds each piece in a register; a longer
chain is the sum of several.

## What "does nothing but give its value" means

Several preconditions ask it of an expression (`Rewrite.quiet`): side-effect level `Pure`, an empty raise set,
no fault. An `int` made a `float` past a double's range (OverflowError) is in the raise sets, by the ranges of
the function's ints. The text of an `int` past 4300 digits (ValueError) is in none, since it leaves at once
(`Effects.int_text_site`): it is asked for apart. A comprehension, and so an assignment expression (`:=`), is
never quiet: its level is `Heap`.

## Threads

In a program that imports `threading` another thread may store between any two operations, so two reads of a
field, an item or a module variable may differ, and so may the order in which two are read. Each rewrite
gives one of the runs the program had:

- **simplify** drops what never ran.
- **fuse** keeps every read of the comprehension, once and in its order, but for an element that `len()` does not
  need. The list it does without was this thread's alone, as the consumer's locals are.
- **concat** evaluates each operand once and in its order. Only texts are made later, of values read already.
- **probe** makes one operation of two, atomic as `d[k] += x` is: the run in which no other thread came between.
  `d` and `k` are read once, not twice. `x` is read before the lookup, not after it, so a store into `d`
  could be seen without an earlier one into what `x` reads: *precondition* with threads, `x` reads
  only the function's own locals and constants.

## Left

- `str` literals of more than 64 bytes are made at each evaluation.
- The port of the VM's generator (`compiler/python/vm/vmgen.py`) is compared with `snakehead build --vm -X no-opt`: the stage itself
  is not ported.

### inline (built)

- **A small function that calls nothing, in the place of a call of it.** `if self.get(r, c):` becomes the statements of `get`, with
  `return e` as an assignment to a name that the condition reads. Clang inlined such functions already (`SNK_SMALL`), but could not
  take out what the lowering had written for the call: the exception test after it, the caller's frame, and what the analyses did
  not know past it (a range, a list's index tested before, a value that needs no root).

  *Which*: a function or method that begins no activation (`Effects.leaves`: the rule by which it counts no depth), with at most
  as many expressions and statements as `SNK_SMALL` allows (48), those of what goes into it counted in it; of the same module;
  called by its name (no virtual method, function value or operator); not generic, no class or static method, no method of a value
  class. In an `__init__`, no method of the object being made. Under a loop over a range, none that reads or writes an array's
  items: such a loop has a quick copy with the method in it (quick-loops.md).

  *Where*: optimised native builds with clang, GCC or MSVC (`--release`, `--pgo`, `test --native`). Not the dev profile, where a
  debugger steps into functions as they are written; not `opt-level = "s"`; not WebAssembly, where a fatal error reads the functions
  from the engine's stack. The VM's code has a pass of its own (bytecode-opt.md, 7). `-X no-opt=inline` leaves it out,
  `SNAKEHEAD_INLINE=1` has it in every build and `=0` in none, for a test.

  *Order of evaluation*: each argument is evaluated once, in the call's order, into a new name. A constant, `self` and a local that
  the function does not assign, and no other argument either, are read where they are used.

  *RecursionError* comes where it did: what goes away counted no depth, and the caller counts, or does not, as it did before
  (`Effects.leaf_as_written`).

  *Tracebacks* have both entries. A line of the code put in is a number no file reaches, which stands for the function, the line in it
  and the call's line, which may be such a number itself (`Ast.take_in`). The C++ writes it as `SNK_IN(17, {{"get", snk_file_, 9}, 10})`,
  a constant of which only the failing path reads the address. So no analysis or lowering had to learn of it but where it prints a line.

- **The short way of a function that calls itself, in its own calls.** Where the body begins with a test of the parameters and one
  side of it calls nothing, that side goes into each call the function makes of itself, and the call stays for the other:

  ```python
  if n - 1 == 1 and room(1):       # snakehead::quick_room: one more activation would not be past the limit
      ...                          # what _permute(1) does
  else:
      self._permute(n - 1)
  ```

  Permute calls itself 8,660 times a run, 5,040 of them with `n == 1`, and each such call saved every register the loop needs
  (perf-experiments.md). Where there is no room the call is made, and raises `RecursionError` with the traceback it had, so the depth is
  exactly what it was; `tests/inline_test.py` compares it at each depth around the limit. *Preconditions*: the test reads parameters and constants
  (fields too, where nothing stands before it) and cannot raise; what stands before it calls nothing and assigns nothing it reads; the
  side is as small as any function put in. Only the function's own calls, not those of functions that call each other.

**An exception with a text** (`raise ValueError("...")`) is now one of no arguments, numbers or strings for `Effects.leaves`, as its
comment said: the text was boxed for the exception's `args`, and so every function with such a `raise` counted its depth. This is
in every profile.

| instructions, `bench/instructions.py` | without hints | with |
|---|---:|---:|
| Queens | -16.0% | -17.0% |
| Towers | -19.3% | -20.0% |
| Permute | -7.3% | -7.4% |
| Richards | -0.4% | -4.4% |
| `bench/dynamic/attrs.py` | -7.4% | |
| the others of are-we-fast-yet | within 0.5% | within 0.5% |

| time, the fastest of five runs in turns | without hints | with |
|---|---:|---:|
| Queens | -18% | -21% |
| Towers | -23% | -24% |
| Permute | -21% | -23% |

Without the short ways Towers was at -16% and -18%, Permute at 0% and -6%. By hand Permute's went to -38% and -46% (optimization-survey.md): one test there stands before two calls.

What was found on the way:

- **Permute written out by hand took 11 to 13% more time**, and the pass's does not. By hand the two copies share the caller's name `tmp`, which
  lives across the recursive call and so has a place in the frame, stored to at each swap; the pass gives each copy a
  name of its own, which has none. With names of their own the hand's version is nearer (+7%); the rest was not looked into.
- **CD first took 3% more.** Two analyses took every `Comp` for a loop that allocates (so callers got safe points and frames), and the quick ways through
  functions (quick-functions.md) and loops knew calls, not their bodies. All four now know the code put in by its names (`Hir.taken_in`).
- **Another module's functions** were tried: Bounce -0.2%, Storage 0 and -1.4%, the others 0. Not built: it would need the names private to a module, its file
  in the traceback, and rebuilding importers when a body changes.

**The VM's pass and this one** (`vm/inline.ml`) cannot share the code of the decision: that one judges instructions, this one
the HIR. The rules agree. Of the names that stand for one function each, on the 11 programs of are-we-fast-yet with calls to compare, 137 functions called are
taken by both rules, 529 by neither, 68 by the VM's alone and none by this one alone. Most of the 68 make an object whose `__init__` is the program's, format a
text, or call `math`. The first is the next thing to widen `Effects.leaves` by, if anything (`Vector3D.minus` of CD).

Left for later: a function with a `return` on one of several ways through a branch.

**The checker that python_of_ocaml makes** (measured 2026-12-31 on `worktree-purrfect-sleeping-breeze` with this pass put on it) gains nothing from it:

| in the whole checker, by the source | as written | with the pass |
|---|---:|---:|
| calls of its functions | 67,820 | 66,603 |
| closures in a frame, on the heap | 8,981, 6,114 | the same |
| `Some` in a frame, on the heap | 1,043, 3,392 | 1,068, 3,442 |
| `Cons` in a frame, on the heap | 651, 7,203 | 661, 7,223 |

Its lexer takes 1% more instructions. What such code needs is how long its objects live, counted under CPython while the checker checks two programs of `tests/cases`:

| gone before this returns | the function that makes it | its caller too | and that one's |
|---|---:|---:|---:|
| `Some` (8,225 and 35,317 made) | 16%, 14% | 49%, 39% | 84%, 85% |
| `Cons` (41,132 and 126,904 made) | 13%, 5% | 39%, 37% | 57%, 66% |

So the frame alone, without inlining, has little left to take. Results that are an option and are tested at once (`hashtbl_find_opt`, `map_find_opt`, `option_map`) are the
clear case. Most `Cons` are made by `children`, `list_map`, `stmt_exprs` and `of_array`: lists of any length, or made by functions too large to go into their callers; these need
the loop over them written into one, not a frame.

**An option that is tested at once**: three ways to write a function that looks a key up in a generic table and gives an option, and a loop that calls it, by hand
(clang 18, `--release`; ns are the fastest of nine runs):

| | instructions a call | ns a call |
|---|---:|---:|
| `Some[V] \| None`, as python_of_ocaml writes it | 120 | 7.6 |
| the function written into its caller, whose `Some` is then in the frame | 95 | 5.5 |
| `tuple[V] \| None`, a value | 71 | 3.8 |
| `V \| None`, for comparison: not the same where V may be None | 62 | 3.3 |

So putting such calls in place gains about half of what the value does, and only where they are put in place. To put them there the pass would have to take generic functions, those of
other modules with their private names, and those that call others, whose depth is then to be counted in the caller. A tuple needs none of it, and holds an option in a field or a list as a value too.
python_of_ocaml's `run_format` with every `Some` written as a tuple gives the same answers under CPython and compiled, for 1.4% fewer instructions and no less time: it makes few options.
In the checker `Some` is one in five or six of the `Some` and `Cons` made; the whole checker was not built this way.
