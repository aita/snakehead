# Ranges over the whole program

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-26): step 1 of "Order of work", the int fields of classes, and parameters and results
("as built", below). Not built: module variables, the elements of lists, and any of it for a program with a host; the points at the end are open for them. For 0.4.

The range rules ([integers.md](integers.md) section 2)
stop at a function's border: a parameter, a field, an element and a call's result of plain `int`
have no range, however few places write them. [performance-budget.md](performance-budget.md) ranks a
range found from every place that writes one as the largest change left for programs that count.
This note says what such an analysis may gain, by simulation, what counts as a writer, how the fixed
point ends, and what the ports, the formal gate, the VM and dynamic code see of it.

## Fields, as built

A field of plain `int` whose every value is proven to be a small int (-2**62 to 2**62 - 1) is a `std::int64_t` member of the C++ class, read and stored as a
machine integer (a value past 62 bits would be made a big int at each read that wants an `int`, where the field as it was is read without an allocation): a program without hints that only counts within bounds computes as one with fixed widths, and prints the same.
`compiler/ocaml/src/semantic/field_ranges.ml`; the port is `compiler/python/semantic/field_ranges.py`.

```python
self.x += self.vx          # x is in [-150, 650] here ...
if self.x > 500:
    self.x = 500
if self.x < 0:
    self.x = 0             # ... and in [0, 500] for whoever calls next
```

**Two ranges.** The hull of the stores alone has no end here: each sum starts from the last one. So a field has the range it is *held* in,
of every value ever stored, which the C++ type must fit, and the range it is *settled* in, where other code can look. A body
is walked statement by statement, with the values that the fields of `self` and of the objects its locals name have at that place (two
names may be of one object: a store through one joins what is known through the others). They are settled, that is joined to the settled range, before
anything that may see them: a call, a loop's turn, a `try`, an operation that may raise, a return. After it they are in the settled range again.

**What counts as a store**: an assignment, an augmented one, a class's default; and zero, which the member holds before. It is a store of the class that
declares the field, whichever class below makes it. A field that something else may write has no range:

| Writer | What has no range |
|---|---|
| the `__init__` that a dataclass or a NamedTuple generates, and so `replace()` | their fields |
| `o.f = v` with `o` an `Any` | every field named `f` |
| `setattr()` in dynamic code, of a name written out too; `vars()`, reflection, `exec` | every field of the program |
| code that is not there yet: `importlib.import_module`, the REPL; a host, `register=` | every field of the program |
| a Protocol with the attribute, through which another class's field may be meant | every field of that name |
| a generic class, a class held by value, one below a host's or a built-in one, one of `stdlib/` | their fields |

The class's table for dynamic code reads such a field and has no way to store into it: were a writer missed there, the program stops with an error instead of
holding a wrong value. A value that reaches a member from an int of any size is converted with a test as well (`Int::value`).

**The end.** Each round takes every body's stores with the ranges of the round before. From the third on a bound that grows goes to the next of 2**8, 2**16, 2**32 and 2**48
(or its negative), and past the last the field is out: what is read of it has no range. Then one round down, which finds a clamp's own bound again. Fields that wait for each other take a round
each: after 24 rounds what still grows is out, with all that is stored beside a read of it. What is used has been checked against every store once more, so neither the widening
nor the order is trusted. `tests/field_ranges_cost_test.py` has the programs that need the most rounds.

**Counters.** `self.n += 1` has no bound, and a proof would need one of the steps a program takes. So a field that has no range is held as a machine integer all the
same where every store into it is a constant below 2**48, or `+=` or `-=` of a constant of at most 256: each step is `snakehead::counted(n, 1, "C.n")`, one comparison
with the end of the small ints, and past it the program stops with a fatal error ([differences.md](../differences.md)). The limit is that of the other fields, 62 bits and not the
64 of an overflow test: so a read is that of any proven small int, with no case of a big one that it would have to make. It is an error that no
`try` catches rather than an exception, because an exception would give each method that counts something to raise, and its callers a test. A counter is no
proof, so nothing is proven by it: the ranges above are found first, and a field that takes a counter's value has none. A field that steps one way alone keeps its other bound: from 0 up it is never negative.

**Threads.** Such a field is loaded and stored as an `int`'s word is, which has 64 bits on every target too: no value is torn. Another thread sees each value, and two sums can both run before a clamp: in a program that starts threads each store settles at
once. A field that is masked in one store has its range there too, one that a clamp brings back has none.

**Who reads it**: the lowering alone. `@noalloc`, `@noraise`, `--effects` and `--ranges` are as they were, and so is the VM. With an int of a fixed size nothing changes.

**For a checker.** `Field_ranges.proven` is one table, final from the end of `Field_ranges.program` (after the rewrites, before the lowering), by the class that declares the
field; an int field that is neither in it nor a counter (`Field_ranges.counters`, small ints by the test at each step) may hold any int. The lowering asks it for nothing but *held*, and that holds of every object at every moment. `evidence` gives what
each field of the table holds before the first store and every store of the program into one, with the range of the value stored: each is inside the field's range, given the table for what the program reads, so the table is one step of an
induction over the program's stores. The range of a stored value may be smaller than that of its expression alone: it may use what the same body stored or tested before (`if self.x > 500: self.x = 500`), which
is what *settled* is for. A checker without that second fact accepts the fields whose every store is inside by its expression alone (a mask, a remainder, constants). `left_out` says of each other int field why it has no range.
`snakehead-formal fields` checks the table, *settled* too, by rules proven for locals ([formal/README.md](../../formal/README.md)), at each run of `tests/formal_test.py --corpus`.
Two controls, `narrowed` and `overlooked`, give a table that is wrong by one at one end, and one whose walk missed a store; `tests/field_ranges_random_test.py --stores` asks both.

**Measured** (are-we-fast-yet, no hints, clang 18, `--release`; instructions of an iteration, and milliseconds, the fastest of 30):

| | Int fields that are machine integers | Before | After |
|---|---|---|---|
| Bounce | the ball's four, the generator's seed: all it counts with | 48.5M (100 inner), 99.0 ms | 26.4M (-46%), 60.4 ms (-39%) |
| Storage | the seed | 53.68M (10 inner) | 53.71M |
| Permute, Queens, Towers | the counter alone; the checksum is an `Any` | 36.87M (10), 45.37M (20), 26.08M (5) | 36.74M, 45.33M, 25.97M (-0.1% to -0.4%) |
| Richards, List | counters | 125.6M (1), 880,180 (1) | 125.2M (-0.3%), 872,451 (-0.9%) |
| a loop that calls a method with two `+= 1` and `-= 2` | three counters | 23.9 a turn, 40 ms | 13.1 a turn (-45%), 26 ms |

What is left as an int in the suite: sums (`_total`, `_leaf_sum`), and what a parameter gives (`size`, `_val`, `priority`, `_num_iterations`). Of the 1533 programs
of the tests 60 get other C++. The analysis takes no time that shows in `compiler/python/print_cpp.py` (2.5 s of the front end before and after).

**Tests**: `tests/cases/field_ranges*.py`; `tests/field_ranges_random_test.py`, random classes against CPython, built with `--assert-ranges`
(each store tested) and without, and, unbuilt, thousands more whose every store under CPython must be inside the ranges found.

**Not built**: a field kept in a local over a body, one load and one store for many (measured: slower).

## Parameters and results, as built

An int parameter whose every call is known, and an int result, are `std::int64_t` in the C++ signature where every value is proven to be a small int:

```cpp
void Permute::_permute(std::int64_t n)          // def _permute(self, n: int) -> None: [1, 7]
Int fact(std::int64_t n);                       // the result has no bound
```

They are places in the same fixed point as the fields (`Field_ranges.calls`), since each feeds the other: `self.size = size` gives the field what the calls give the parameter. A call stores
each argument into its parameter, `super().__init__(...)` too; a `return` stores into the result; both settle at once. Three things are theirs alone:

- **Nothing before a call.** A parameter starts with no value at all, not with zero, and a function that no call is seen of stores nothing. So what is only called with 3 to 7 is in [3, 7].
- **Where a recursion ends.** `if n != 1: f(n - 1)`: past a test by `==` or `!=` with a constant at an end of the range that end is one further in, and a bound that grows stops at the first 16 constants that
  the program compares a local with so, and at 0 and 1.
- **A family.** A method and those that override it have one range for each parameter and one for the result: a call may reach any of them. An `__init__` is alone: a class's own runs, and the one above by `super()`.

**What keeps an int of any size**: a parameter that its function assigns, one a closure takes, `*args` and `**kwargs`; and all of a function that something but a call by its name may call:

| | |
|---|---|
| a function, a lambda, a bound method that is also a value (stored, passed, a decorator's argument, a thread's target) | that function |
| `o.f(...)` or `o.f` with `o` an `Any` | every method named `f` |
| `getattr()` in dynamic code, `vars()`, `globals()`, `dir()`, a module as a value | every method and function |
| a class named as a value (`k = C`, a class method of it; a static method is none); `type(o)` where values are called | its `__init__` and its family's; every `__init__` |
| a Protocol with the method | every method of that name |
| `__add__`, `__len__` and the other special methods, properties, generators, `async`, generic functions, `stdlib/` | that function |
| classes that are generic, dataclasses, held by value, exceptions, below a host's; a host, `register=`, reflection, `exec`, modules loaded later | as for fields |

The class tables of dynamic code have no entry for a method with such a parameter, and none that makes an object of a class whose `__init__` has one: were a way to call missed there, the call raises. A C++ call that was missed does not compile where it gives an `Int`,
which no `std::int64_t` is made of. With `--assert-ranges` each such parameter is tested where the function starts, and each result where it returns.

**Measured** (instructions of an iteration, `--release`; the two programs with hints written in): Permute 14.2M to 8.8M (-38%; 6.8M with ints of 64 bits everywhere), Queens 9.2M to 7.6M (-18%; 6.7M).
Without hints Permute's `n` is an `Any` and gains nothing before its type is found. The analysis takes 0.1 s of the 3 s of `compiler/python/print_cpp.py`.

**Tests**: `tests/cases/call_ranges.py`, `tests/call_ranges_random_test.py` (random functions and classes against CPython, with `--assert-ranges` and without), `tests/field_ranges_cost_test.py`.

## A host: the next step, not built

A program with a host has no range for any field, parameter or result, which shuts out the programs with a loop to make fast. Most of such a program is not in the host's reach. What is, and what would have to be left out:

| A host reaches | Left out |
|---|---|
| the record of `register=`: the public functions and classes of the modules it names, their methods, constructors, and properties that store | those functions; of those classes, and those above and below, every field, method and `__init__` |
| a method that overrides one of a host's class | nothing more: classes below a host's have no ranges now |
| a function given to it (a callback) | nothing more: it is a value |
| an object given to it as its host class | nothing more: a host's class has none of the script's fields |
| an object given to it as an `Any`, a `list[Any]`, or as a script's class that a stub names | the fields, methods and `__init__` of the classes that may be in it: all that the program boxes, as dynamic code can store and call by name |
| the generated headers: a host built with the program may include them and call `m::f(...)`, or store into `o->x`, without a word to the compiler | nothing can be left out by looking |

The last is the one that a rule has to settle. Either the project file says so (`register=`, or a list of its own, names all that a host touches, and the rest is not the host's), or a host that includes the headers keeps today's state. Under the first a wrong host would not always be
stopped by the C++ compiler: an `Int` does not become a `std::int64_t`, but a `std::int64_t` of any value does, and a store into a member is one too. So what the project file does not name would have to be out of the host's sight:
not in the header it includes, which the split of a module's private part into its source can do.

Beyond the program's own names a host can: run several threads (`build(host_threads=True)` says so: each store settles at once, as with threads now); call back into the script from a host function (every call settles already); return any `std::int64_t` (a host function's result
has the range of 64 bits, which is no small int); interrupt at a safe point, which runs no code of the program; and read anything, which costs nothing. It cannot change an int in place, as an int is a value.

## What it could gain, simulated

A fixed-width type at a parameter, a field, a result or a list's elements gives today's compiler the
range such an analysis would find, with the arithmetic done on plain ints (`int(i)`) as before. The
programs of the budget page, changed so by hand; instructions, clang 18, `--release`:

| Program | Known | Instructions |
|---|---|---|
| spectral, 98.5M | `i`, `j` below 2**16: every product fits 64 bits | 27.3M (-72%) |
| | below 2**32: the product takes 128 bits | 91.3M (-7%) |
| lcg, 920,671 a frame | the generator's field alone | 920,671 (0) |
| | the field, and the parameter and the result of `below()` within 32 bits | 680,665 (-26%) |
| | the same as any 64-bit value | 980,665 (+7%) |
| tiles, 738,227 | the same three within 32 bits | 738,425 (0) |
| | the map's coordinates | 732,236 (-1%) |
| | the coordinates, and the elements of its two lists | 590,911 (-20%) |
| entities, 167,092 | the generator's three | 169,660 (+2%) |

So the budget page's bounds (45, 26, 20 and 13%) are not what ranges of parameters and fields give:

- **The width decides.** A length is below 2**48, so the indexes of a loop over `len(v)` give spectral a
  product of 98 bits: 7%, not 72%, while a result past 64 bits was held in 128. **Built since**: an operation of two
  machine ints whose result may leave 64 bits is done in 64 with an overflow test, and in more only where that fails
  ([integers.md](integers.md), section 3, "Past 64 bits"). With `i`, `j` below 2**32 spectral now takes 40% fewer
  instructions than with no range, and 68% fewer below 2**16.
- **A 64-bit range is worth nothing, and can cost.** A fact is used only where it takes a test away.
- **A list's elements matter more than fields** (tiles, and fannkuch and aobench by their census).
- **entities gains nothing**: its counters (`cooldown`, `score`, `hp`) are read and written once a frame.

Not simulated: fannkuch, whose counters run in `while` loops, bintrees and words.

## The places that have a fact

An abstract place, with one range for the whole program and every moment of it:

- a **parameter** of a function, a method (with its overrides, as one) or a closure;
- a **result** of one;
- a **field** of a class (a subclass's objects are the class's; a generic class's instances are one place);
- a **module variable**;
- the **elements** of the lists that a field, a module variable or a local holds. Lists are values that
  move: a list's place is the set of lists that may be the same one, by unification over
  assignments, arguments and results. A list that reaches a place outside the analysis has no fact.

One range for a place whatever the caller: `TileMap.at(x, y)` has none, as one of its three callers gives it
coordinates that only a test bounds, though the two in the hot loop are bounded. Copies of a function by its callers'
ranges are out of this note; clang inlines the small ones and sees their arguments.

## Writers

A fact holds when every writer is known and within it. A place loses its fact, before the fixed
point begins, where one is not:

| Writer | Rule |
|---|---|
| an assignment, an augmented assignment, an argument (a default too), a `return`, an unpacking, a `for` over a list, a generated `__init__`, `replace()` | an expression with a range: the ordinary case |
| a call of a function value, a bound method, a virtual method of a host class | the parameters of every function that is used as a value have none; so do the results of a call of one |
| a host: an exported function's parameters, a host class's fields and methods, a field a `@cpp` function takes by reference | none, for what the host's glue names; the results of host functions too, but a fixed-width one's |
| an extension module, or a program that is built as a library | every public name of its modules has none |
| dynamic code (`Any`, `setattr`, `getattr`, a class registered for it) | the fields of a class with a dynamic table, and the parameters and results of its methods, have none. In a program that evaluates code (`exec`, the REPL), nothing has |
| the runtime: `sort`, `sum`, a `dict`'s values, `input`, JSON, `struct` | as today: the built-ins' own rows, else none |
| `cdata`, a buffer | none |
| threads | no more: a fact is of every value ever stored, in no order, and a field is read and written whole (SPEC.md 5.3 T7) |
| a field read before it is set | raises; a class whose fields begin as zero in C++ adds nothing, as no program reads that zero |

`stdlib/` stays outside: its functions' parameters have no facts, and its fields and results only
those its own module's code gives. Its objects are in a cache shared by all programs, which a fact
from one program would split.

## The fixed point

Intervals with bounds of 128 bits, as in integers.md 2.1, and the rules of its section 2 for expressions, given the
facts of the places they read.

1. Each place starts with no value (nothing was ever written).
2. A worklist of functions, in program order: a function's body is evaluated with the facts of the places it
   reads; each write joins its range to the place's. A place that grew puts its readers back on the list.
3. **Widening.** The third time a place grows, each bound that grew goes to the next of a fixed list: 0, the
   constants of the program (and each less and plus 1), 2**8, 2**16, 2**31, 2**32, 2**48, 2**62, 2**63, and their negatives;
   past the last, no bound. Each place then grows at most as often as that list is long.
4. **One pass down**: every place is computed once more from its writers with the facts found, and the
   smaller range is kept. (`x = (x + 1) & 0xFF` is not left at 2**48.)

`self.n += 1` has no upper bound, by rule 3 of integers.md too: a counter kept in a field stays
tagged. Bounds that depend on another place (`x < self.width`) are the relations' matter, not this note's.

The order and the list are part of the definition, so that the compiler and its port find the same.

## What reads a fact

**Only the code generator.** The verdict on `@noalloc` and `@noraise`, `--effects`, `--ranges`, the warnings and the
raise sets are as they are now: a line in one module must not make a claim in another fail
(hir-opt.md, "Whether a program is accepted", has the same rule). So a fact removes tests inside
an operation: the tag, the overflow, the bounds of an index. It does not remove an operation's
exception (a divisor known not to be zero), as the callers' tests follow the raise sets; that would be a second step.

Two ways to use one, to be measured in this order:

- **The word stays a tagged word** where it is passed and stored, and the function tells clang what is
  known at the read (an assumption: small, and between the bounds). No type in C++ changes: not a field's, so not
  the reflection tables, the collector's tracing or a host's header.
- **A machine int in the C++ signature or the list's storage.** The simulation is of this one. For lists it is a
  32-bit or 64-bit storage chosen for the program, as `list[u32]` has today, with a conversion wherever the list goes
  to code that knows `list[int]` alone; so only for lists whose place never leaves the analysis.

`--assert-ranges` tests each fact where it is read (`snakehead::proven`), as it tests an operation's range, and the
random programs of `tests/ranges_random_test.py` get functions, fields and lists. That is the test of
the list of writers, which no proof covers.

## The ports, the formal gate, the VM

- **The port** (`compiler/python/semantic/ranges.py`) gets the fixed point with the same order and thresholds, compared
  place by place as the analyses are now. `leaves`, `Effects` and the rest read nothing of it.
- **The gate** need not know how a fact was found. The facts are a certificate, a range for each place; the checker
  goes once over every write and shows its range, by the rules already proved and given the facts, to be
  within the place's. That is induction over the steps of a run; the widening, the order and the pass down need no trust.
  To be proved: the frame lemma, that a step writes no place but those the walk lists. It is the table of writers above,
  for the slice of the language the model has; the rest stays the compiler's word, and is reported so.
- **The register VM** computes with tagged words and reads no range: nothing changes in an image. Code
  it runs beside compiled code is dynamic code, above.
- **The JSON** (`snakehead hir`) carries no facts; they are computed again from the document, as ranges are.

## Cost

One more walk of the ranges for each function, and again for those whose places grew; to be measured on
`compiler/python/print_cpp.py`, with 1.05 times today's analyses as the bound to stay under. An edit in one
module can change a fact, and so the code, of another, which is then compiled again: with the first way
above only its bodies, not its interface. In the dev profile, where nothing is gained, the analysis is not run,
so that an edit there recompiles what it does today. "What is tested is what ships" is then kept by the release
runs of the corpus and `--assert-ranges`.

## Order of work

1. **Built.** Two machine ints whose product may pass 64 bits: 64 bits with an overflow test (inside a function). What `@noalloc`
   reads, the range, is as it was. The table's rows for 2**32 are from before it.
2. **Built for fields.** The writers and the fixed point, with `--assert-ranges` and the port. (Fields went first, as machine integers: the second of the two ways above.)
3. Parameters and results. Kept only if lcg and spectral show what the simulation does.
4. Lists' elements, on their own, by the same measure (tiles, fannkuch).

## Points for the owner

1. The dev profile without the analysis (faster edits), or with it (what is tested is what ships)? Recommended: without.
2. An operation past 64 bits: test and fall back (decided, and built).
3. Is step 4, the storage of `list[int]` chosen by the program, wanted at all? It is most of what tiles gains,
   and it touches the most: every place where a list meets generic runtime code.
