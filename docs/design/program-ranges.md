# Ranges over the whole program

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (checked 2026-12-25). For 0.4; nothing here is built, and the points at the end are open.

The range rules ([integers.md](integers.md) section 2)
stop at a function's border: a parameter, a field, an element and a call's result of plain `int`
have no range, however few places write them. [performance-budget.md](performance-budget.md) ranks a
range found from every place that writes one as the largest change left for programs that count.
This note says what such an analysis may gain, by simulation, what counts as a writer, how the fixed
point ends, and what the ports, the formal gate, the VM and dynamic code see of it.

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
  product of 98 bits: 7%, not 72%. The rule of today, a result past 64 bits is held in 128, is the wrong
  one there. An operation of two machine ints whose result may leave 64 bits should be done in 64
  with an overflow test, and in 128 bits or as a big int only where that fails. This change is inside a
  function, needs no program-wide facts, and should come first.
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

1. Two machine ints whose product may pass 64 bits: 64 bits with an overflow test (inside a function; spectral's 7%
   against 72% is the measure of what is at stake, not a promise). It needs the owner's word on integers.md 2.7, whose
   "held in 128 bits" is also what `@noalloc` reads.
2. The writers and the fixed point, with `--assert-ranges` and the port, and no use of a fact.
3. Parameters, results and fields as assumptions. Kept only if lcg and spectral show what the simulation does.
4. Lists' elements, on their own, by the same measure (tiles, fannkuch).

## Points for the owner

1. The dev profile without the analysis (faster edits), or with it (what is tested is what ships)? Recommended: without.
2. An operation past 64 bits: test and fall back, or 128 bits as today? Recommended: test and fall back.
3. Is step 4, the storage of `list[int]` chosen by the program, wanted at all? It is most of what tiles gains,
   and it touches the most: every place where a list meets generic runtime code.
