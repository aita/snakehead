# Integers

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not built: a bool held in an `int`
(section 1, rule 5; open, for 0.4) and one integer type in the compiler ("After 0.2").
"What C9a, C9c and C9b built" near the end says what is.

An `int` has any size since Snakehead 0.2. In Snakehead 0.1 `int` was a 64-bit integer whose
arithmetic wraps modulo 2**64, as `i64`'s does, with no OverflowError (SPEC.md 3.3, 8.1 item 20;
`snakehead::Int`'s `+ - *` are unsigned 64-bit operations, `<<` keeps the low bits, `//` and
`%` define the most negative int `// -1` as itself and `% -1` as 0; a constant expression folds
the same way, `Types.fold_int`, with a cpython-diff warning where its value is not CPython's);
that is `--int 64` now ([int-size.md](int-size.md)). Below, "today"
predates both: `Int` then checked for overflow and faulted.

Built:
I0 (the comparisons of `Int` with a C++ integer, `int.hpp`), I3
(`compiler/ocaml/src/syntax/bigint.ml`, our own module, not zarith), I1
(`runtime/include/snakehead/bigint.hpp`, `runtime/src/bigint.cpp`; since [c-core.md](c-core.md) the
arithmetic is `runtime/src/core_bigint.cpp`; adapted from CPython's
`longobject.c`), I2 (`compiler/ocaml/src/semantic/ranges.ml`, `snakehead check --report=ranges`), C9a (the
word, the default), C9c (literals and constants past 64 bits, the debugger views) and C9b
(machine integers where I2 proves a range, the host boundary, `-X assert-ranges`). Built and
on by default: I4 and I5, section 7's eager freeing (`compiler/ocaml/src/lower/eager.ml`,
`snakehead::gc::release`, building in place).
Decided since: big integers can be turned off by a build option ("Turning big integers off"
below; SPEC.md 3.3). It is task P2,
for decision 3 ("Integers") as SPEC.md section 3.3 has it (read at
68cfb0b9), with 4.3 (its table's rows 1 to 4, the memory rule), 4.5 (`@noalloc`) and 5. The
tasks I1, I2, C9 and I4 follow it; "What each task takes" at the end says how. An
integer operation that raises reports as the exception mechanism has it (the pending
exception; read at 54ac25a3). Section numbers are SPEC.md's
unless a section of this note is named; `int.hpp` is the file task A0 gives `Int`. Then
`snakehead::Int` was one `std::int64_t` whose `+`, `-`, `*` and `<<` check for overflow and fault.

This is the fourth version, after three rounds of independent review (the pull request has
them). The fourth stopped refining section 7: eager freeing was an open design then, with its
holes and its real measurement written down, and a task of its own (built since). Before that: the
third version, after two rounds. The third restates section 7 as "at most once on every path, by
one owner" (the second
still freed a returned value under a `finally`, and one value twice), measures the `range()`
loop as designed (the body's counter tagged: the headline for `ints` is +37% to +65%, not +43% to
+51%), lists what assumes one mutator thread, and lays out the alternatives for the
cost and for `@noalloc` without choosing. What the second changed: the
choices stood. What changed: section 7's rule for what may be freed (the first freed a value
a `max()` still held) and the interface rules it needs; three rules of section 2 written so
that they read one way (2.4, 2.6); the rules this note adds to 3.3 are no longer written as
settled but left open; the
`range()` loop behind the headline figure is designed (section 8) and both of C9a's bounds
are given; a game-shaped program, code size and what `@noalloc` would accept are measured;
and the task split is set against file ownership. Decided since the first version and
taken in: the containers are Snakehead's (SPEC 5).

The choices, one line each:

| | Question | Choice |
|---|---|---|
| 1 | The tagged word | 64 bits on every target, 32-bit WebAssembly too. Bit 0 clear: a small integer, the value times two, -2**62 to 2**62 - 1. Low bits `01`: the address of a big integer plus one. The words 3 and 7: `False` and `True`. The collector is told by the type's trace function, which tests `(word & 3) == 1` |
| 2 | The range rules | One range per local, from its definitions, found in dependency order (strongly connected components, in rounds), cut where it is read by facts from the conditions in force; a formula per operation (a table, which is the rule); rule 3 as a count over the loops around each `v += e`, stopped by an assignment `v = e` at the top of a loop's body. Much of this fills gaps of 3.3 and is still to be accepted, where section 2 says so |
| 3 | 128 bits | `snakehead::i128`: `__int128` with clang, g++ and Emscripten, two words and intrinsics with MSVC; 128-bit division is the runtime's own on Windows, with clang too. A proven value is an `int64_t` when its range fits, else an `i128` |
| 4 | `list[int]`, `dict[int, V]` | They store the word; their trace tests each element's tag (0.26 to 0.42 ns each natively). A host's API keeps fixed-width integers (option (a)), for a reason that does not expire |
| 5 | Conversions | I1's library behind the slow paths: CPython's hash, the 4300 digits counted exactly, correctly rounded `float()` and `/`; the texts are in a table. `+`, `-`, `*` and the bit operations cannot raise an exception |
| 6 | The host boundary | Converted at the call, after the arguments are evaluated: `OverflowError`, pending. The width comes from the stub; the text is the 64-bit conversion's (section 6) |
| 7 | Eager freeing | **Built, on by default.** Three reviewed versions of a rule each failed; the built rule narrows until the examples they failed on hold (an owned temporary is an int operation's result used as an operand of `+ - * & \| ^`, `-`, `//` or `%`; an exclusive local's old value is given back at its next assignment, never at a `return`, and a returned local needs a function with no `finally` and no `with`; `v = w` moves `w`'s value where `w` is not read again; a local a loop's body declares is declared before the loop), builds `v = v op e` in `v`'s cell where it fits, gives back large objects too, and the loop that grew 510 MB stays at 13 MB, as CPython's does; five programs that grew to 48-627 MB stay at 12 MB. With threads on a shared heap `release` leaves what is shared to the collector |
| 8 | The cost with no range | Against today's code with its comparisons repaired: programs with no integer work in their loops, under 8% (the spread); code whose hot statements are arithmetic on plain `int`s, +37% to +65% natively (`ints`, with the `range()` loop of section 8 as designed) and +33% to +58% (a game-shaped loop: 2.1 to 3.5 ns more per object per frame natively) |

## What was measured

Prototypes, kept outside the tree (their sources, the scripts that build and run them and the
raw results are attached to the pull request that added this section):

- **`rt_tag`**: a copy of the runtime of the time in which `class Int` is replaced by the tagged
  word of section 1 (`int_tagged.hpp`), with the same interface, so that the whole runtime and
  the C++ the compiler writes build against it unchanged; its slow paths (`int_big.cpp`: a big
  integer on the collector's heap; `+`, `-`, `*`, comparison and decimal text, through
  `std::vector`); `trace` of an `Int` tests the tag; a list is indexed by a machine integer
  directly; the collector's copy has the new entry of section 7.
- **`rt_fix`**: the runtime as it is, plus comparison overloads of `Int` against `int` and
  `std::int64_t`. Then those comparisons went through `double` (task I0 below); `rt_tag` has
  the same overloads, so **`rt_fix` is the like-for-like baseline**, called "repaired" below,
  and "today's" is the runtime untouched.
- **`ints.py`**, written for this: the corpus has no program that does integer work long
  enough to time (`paths.py` and `app.py` run for microseconds). Eight parts, each timed:
  `sum_squares` (`total += i * i % 7` under `range(n)`), `sieve` (a `list[int]` read and
  written, an inner `while`), `collatz` (a `while` of `//`, `%`, `3 * x + 1`), `lcg` (masked
  multiply-add), `gcd_sum` (calls with `int` arguments, `%` in a `while`), `matmul`
  (`list[list[int]]`), `histogram` (a `dict[int, int]`), `units` (10,000 objects with three
  `int` fields, a method of three integer statements called 6 million times). Its output is
  the same under CPython 3.14.4 and in every variant. Compiled by `snakehead emit cpp --cxx-modules=off`
  once; every toolchain builds that C++.
- **The corpus**: `aobench.py` (128 x 128, 2 x 2 subsamples)
  and `tests/hosts/reentry` in a one-file form (10,000 objects, 600 frames; its driver
  printing five digits instead of three), each against the three runtimes.
- **`micro.cpp`**, hand-written against the runtime and built against `rt_fix` and `rt_tag`:
  four kernels in the form the compiler writes today and in the form C9b would write once the
  program states its widths ("machine"); 128-bit sums and `(a * b) % m`; a collection of a
  heap that is one list of 4 million ints, and of a million objects; one cell taken and given
  back.
- **`ranges.ml`**: the algorithm of section 2 in a scratch copy of the compiler, which prints
  each `int` operation's range and counts, per program and per function with what it calls.

Flags: the driver's without debug information, `-std=c++20 -O2 -ffp-contract=off
-fno-exceptions -fno-rtti -DSNAKEHEAD_NO_MODULES`; MSVC `/std:c++20 /O2 /fp:precise /EHs-c- /GR-`
(no `/GL`: the driver has none); Emscripten adds `-sSUPPORT_LONGJMP=wasm`.

Toolchains: on Windows 11, clang 18.1.7 and MSVC 19.43; under WSL2 on the same machine, clang
18.1.3, g++ 13.3.0 and Emscripten 7.0.1 run by node 24.4. Each number is the best of 9 runs
(WebAssembly 7; nodes 21, on WebAssembly 11), the variants run in turn, each toolchain alone
on the machine. An earlier session, with other work running beside it, gave totals up to 20%
higher for every variant and the same order between them; percentages below 5% are inside the
spread.

**The variants** of `ints`: *today's* and *repaired* as above; **tagged**: `rt_tag`, with
`range()` counters still machine integers, as the compiler writes them today (under the design
that takes one test of the bound per loop, section 8); **tagged, no machine counters**: the
same with every counter tagged, which is what the rules alone give when the bound is a
parameter; **the other layout**: `rt_tag` with a small integer as the value times two plus one
and a pointer as it is.

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| `ints`, today's code, total | 334 ms | 520 ms | 374 ms | 521 ms | 1024 ms |
| repaired, against today's | -14% | -29% | -14% | -27% | -17% |
| tagged, against today's | +27% | +6% | +27% | +5% | +25% |
| tagged with a machine counter in the body of `range()` loops (not the design: section 8), against repaired: total | +48% | +49% | +47% | +43% | +51% |
| sum_squares | +25% | +86% | +27% | +27% | +33% |
| sieve | +14% | +13% | +14% | +18% | +16% |
| collatz | +116% | +72% | +121% | +75% | +54% |
| lcg | +82% | +41% | +76% | +41% | +805% |
| gcd_sum | +15% | +6% | +12% | +13% | +3% |
| matmul | +71% | +48% | +82% | +68% | +34% |
| histogram | +70% | +141% | +76% | +84% | +64% |
| units | +144% | +63% | +113% | +377% | +63% |
| tagged, no machine counters, against repaired: total | +58% | +65% | +61% | +55% | +73% |
| its matmul | +207% | +125% | +235% | +158% | +99% |
| the other layout, against the chosen one: total | +10% | +2% | +9% | +10% | +5% |
| aobench, tagged against repaired | +1% | 0% | -1% | -7% | -2% |
| nodes, tagged against repaired | +8% | -4% | +3% | +1% | 0% |
| nodes, tagged against today's | +3% | 0% | +2% | -2% | -2% |

Reading it:

- **Today's code is not the baseline it looks like**: repairing the comparisons alone takes
  14% to 29% off `ints`. Against today's code as it is, this table's tagged runtime is +5% to
  +27%, and against the repaired runtime +43% to +51%. **Neither is the design's cost**: this
  table's "tagged" keeps a machine counter inside the body of every `range()` loop, which the
  designed loop does not; with the designed loop `ints` is +37% to +65% natively (the table under
  "The `range()` loop" below, and section 8).
- **Per part, the cost is where integer arithmetic on plain `int`s is all there is**:
  `collatz`, `lcg`, `histogram` and `units` are 1.4 to 2.4 times slower natively (`units` 4.8
  times with g++, `lcg` 9 times on WebAssembly: both below); `sieve` and `gcd_sum`, whose time
  is memory and division, +3% to +18%.
- **`units` is slower by what is no longer inlined**: the method `update()` (three integer
  statements) stops being inlined into its loop when its fast paths grow. With `noinline` on
  both sides (`micro.cpp`), the same method is -2% to +31% natively and +50% on WebAssembly.
- **`lcg` on WebAssembly** is a multiply by a constant inside a mask. In today's code the C++
  compiler sees that it cannot overflow and drops the check; with the tag it cannot see it,
  and a checked 64-bit multiply is a library call there (no instruction gives the high half
  of a product; today's `sum_squares`, whose `i * i` is checked, already pays it: 5.9 ns an
  iteration). A test that both values fit 32 bits before the multiply would avoid the call;
  not tried.
- **The programs with no integer work in their loops stay under 8%**: aobench is -7% to +1%
  against the repaired runtime. It has no
  integer operation in its loops, so 5% to 7% is the spread of this method for programs of
  this size. "Under 8%" is what is shown, not "free".
- **The other layout is slower in total on every toolchain** (+2% to +10%).

**The pieces** (`micro.cpp`):

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| sum_squares: checked / tagged / machine (ms) | 31.4 / 36.4 / 14.5 | 30.6 / 56.7 / 18.8 | 30.2 / 36.4 / 13.8 | 36.5 / 54.0 / 25.8 | 77.6 / 99.3 / 25.9 |
| lcg: checked / tagged / machine | 29.8 / 53.6 / 29.8 | 47.1 / 67.1 / 28.1 | 31.1 / 54.5 / 31.1 | 42.6 / 57.1 / 41.2 | 16.6 / 119.5 / 16.8 |
| collatz: checked / tagged / machine, `i64` stores | 39.4 / 85.8 / 48.6 | 102.6 / 119.9 / 54.2 | 42.9 / 86.2 / 46.6 | 67.0 / 87.4 / 83.5 | 59.8 / 113.9 / 70.7 |
| units, not inlined: checked / tagged / machine, `i32` fields | 8.3 / 10.9 / 11.3 | 12.8 / 16.0 / 10.5 | 9.6 / 9.4 / 10.7 | 12.5 / 14.3 / 12.9 | 16.3 / 24.5 / 11.9 |
| a sum of products: 64 bits / 128 bits (ns per element) | 0.47 / 0.59 | 0.42 / 0.55 | 0.55 / 0.63 | 0.88 / 0.85 | 0.75 / 3.13 |
| `(a * b) % m` through 128 bits (ns) | 3.0 | 4.5 | 3.2 | 4.8 | 17.5 |
| a mark of one `list[int]` of 4 million: today / tagged (ms) | 0.001 / 1.03 | 0.000 / 1.47 | 0.001 / 1.33 | 0.001 / 1.67 | 0.003 / 1.85 |
| a mark of a million objects, tagged build: three `i32` fields / three `int` fields (ms) | 10.2 / 12.5 | 11.9 / 12.7 | 7.6 / 7.6 | 20.4 / 19.5 | 12.3 / 13.9 |
| the same in the checked build, where neither is traced | 12.7 / 11.6 | 12.6 / 12.2 | 7.4 / 7.2 | 18.6 / 18.7 | 14.4 / 13.0 |
| a 32-byte cell: taken and given back / taken / its share of the collection after (ns) | 4.0 / 2.5 / 2.8 | 6.1 / 5.2 / 4.9 | 5.3 / 17.7 / 3.1 | 6.7 / 3.4 / 3.5 | (*) |
| a sum in big integers, 4 million steps, MB allocated: nothing freed / both values freed by hand / under section 7's rule as written (the product freed, the running total not) | 207 / 0 / 111 | 207 / 0 / 111 | 207 / 0 / 111 | 207 / 0 / 111 | (*) |

"Checked" is the kernel as the compiler writes it today, against `rt_fix`; "tagged" the same
source against `rt_tag`; "machine" what C9b would write (the program has `i32` parameters,
`i64` for what the `while` carries, `i32` fields): the same source in both builds, and the
figure is the `rt_fix` build's. (The other build's figure for identical code differs by up to
25% with g++, 65.7 against 83.5 ms for collatz: code placement, which is the size of the
spread for single kernels.) (*) On WebAssembly the sum without giving back ran out of memory:
1.4 GB of garbage in 7 runs with no collection between them (the micro program never reaches
an idle point); the rows after it did not run.

- **A proven operation is faster than today's**, having no check: `sum_squares` in machine
  integers takes 33% to 71% of the checked form's time.
- **A value carried round a `while`, declared `i64` and stored with `i64(...)`**, is computed
  in 128 bits and tested at the store (`collatz`, machine): -47% (MSVC) to +25% against the
  checked form. So stating widths gives back about today's speed, not more, where every step
  is a store.
- **128 bits**: a sum of products in an `i128` costs 1.0 to 1.3 times the 64-bit loop natively,
  with MSVC's two-word struct as with `__int128`, and 4.2 times on 32-bit WebAssembly.
- **The collector**: a `list[int]` costs 0.26 to 0.46 ns per element to mark where it costs
  nothing today (the loop compiles away). A million objects with three `int` fields against
  three `i32` fields: -1 to +2 ms on 8 to 20, and the same two classes differ by as much in
  the build where neither is traced, so nothing is shown either way.
- **Giving a cell back**: 4.0 to 6.7 ns for a cell taken and given back, against 2.5 to 5.2 ns
  to take one (17.7 with clang on Linux, where the 320 MB it takes are fresh pages) and 2.8 to
  4.9 ns more for its share of the collection that frees it later. About the same; what is
  gained is the memory, and how much depends on the rule: 207 MB with nothing freed, 0 with
  everything freed by hand, 111 under the rule section 7 got to (the review's count; the
  prototype itself only has the first two).

**How much the rules prove.** Counted by `ranges.ml` over every program of the corpus and the
tests that `snakehead check` accepts on its own: static sites, every reachable function, the
`stdlib/` modules a program imports included. An operation is an `int`-typed `+ - * // % ** <<
>> & | ^ ~`, unary minus or `abs()`, or an augmented assignment of an `int`.

| | programs | `int` operations | proven: 64 bits | proven: 128 bits | no range | `int` locals with a range | `range()` counters with a bound |
|---|---|---|---|---|---|---|---|
| `corpus` (`reentry.py` is in `tests/hosts`) | 4 | 27 | 13 (48%) | 0 | 14 (52%) | 0 of 12 | 2 of 12 |
| `tests/cases` | 109 | 790 | 400 (51%) | 16 (2%) | 374 (47%) | 57 of 448 | 71 of 114 |
| `tests/hosts` | 14 | 121 | 46 (38%) | 2 (2%) | 73 (60%) | 5 of 36 | 21 of 24 |
| `tests/modules` | 12 | 29 | 7 (24%) | 0 | 22 (76%) | 1 of 7 | 1 of 1 |
| `ints.py` | 1 | 49 | 11 (22%) | 0 | 38 (78%) | 1 of 24 | 0 of 16 |

Why an operation has no range, by its first operand without one (the first four rows
together, 483 operations): a local without a range, 167 (a `while` loop's variable, an
accumulation the rules do not cover, a copy of a parameter); a parameter of plain `int`, 149;
a field of plain `int`, 61; a call's result, 55; a `range()` counter whose bound has no range,
18; an element of a `list[int]` or a dict value, 15; the operation itself (its result leaves
128 bits, or the operation has no rule), 18.

- **About half of the integer operations are proven as the programs stand**, almost all in 64
  bits. What is proven is mostly arithmetic with a constant that narrows (`i % 3`, `x & 1`)
  and on `range()` counters with constant bounds; few locals have a range of their own (57 of
  448 in `tests/cases`).
- **This is not the expected share for a real program.** These are tests, written to exercise the
  compiler, with literal bounds; `tests/hosts`, the nearest to scripts under a host, has
  40%. And it counts sites, not operations executed: in `ints`, 22% of the sites are proven
  and they are not the ones in the inner loops.
- **Of the `range()` counters, 95 of 151 have a bound** by the rules (the bound is a constant
  or has a range). Today all of them are machine integers; under the design the others are
  too, by one run-time test per loop (section 8), which is why the "tagged" row and not the
  "no machine counters" row is the design's cost.

**A game-shaped program** (`game.py`, written for the second version: 10,000 objects with
float positions and five plain `int` fields, hit points, a cooldown, a state, two counters;
one method per object per frame, 600 frames; a tile count indexed from the positions; the
same output under CPython 3.14.4 and in every variant). Milliseconds per frame; two sessions,
the second on a busier machine (its absolute times are higher), each row compared inside its
session:

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| today's code | 0.057 | 0.095 | 0.067 | 0.071 | 0.196 |
| repaired, against today's | -4% | -18% | -3% | -20% | -4% |
| **tagged, against repaired** (first session / second) | **+40% / +36%** | **+45% / +52%** | **+33% / +50%** | **+58% / +52%** | **+43% / +36%** |
| tagged, against today's as it is | +35% | +18% | +28% | +27% | +37% |
| the five fields declared `i32`, today's compiler, repaired runtime, against plain `int` repaired | +7% | +15% | +8% | +10% | +3% |
| the same on the tagged runtime (today's lowering: no C9b) | +41% | +58% | +38% | +45% | +16% |

In absolute terms (first session): 5.5 / 7.7 / 6.5 / 5.7 / 18.8 ns per object per frame
repaired, 7.7 / 11.2 / 8.6 / 9.0 / 26.8 ns tagged: 2.1 to 3.5 ns more per object natively, 8.0
on WebAssembly; for 10,000 objects 0.02 to 0.04 ms of a frame natively. So the shape of a game
script's update loop costs +33% to +58% after C9a. Declaring the
fields `i32` brings it to +3% to +15% of the plain-`int` version (what is left is today's
checked store, a call that is not inlined), but only where the arithmetic is then done in
machine integers, which is C9b: on the tagged runtime with today's lowering the `i32` version
is hardly better than the plain one.

**The `range()` loop** (section 8 has the design and the table). With the designed fast path
(`mk_rloop.py`: the bound read once, the body's `i` a tagged word made by a shift), `ints` is
+65% (clang, Windows), +50% (MSVC), +56% (clang, Linux), +37% (g++) and +44% (wasm) against
the repaired runtime; with a machine counter in the body, +47 / +60 / +41 / +37% / +46% in
the same session; with the counter tagged too, +69 / +88 / +67 / +49% / +65%. The second
version measured a patch that read the bound once but left the body's counter a machine
integer, and called it the design; the review built the designed one and found the
difference.

**Code size**, the `.text` of the program's own object file (bytes; repaired / tagged):
`ints` 19002 / 22705 with clang on Windows (+19%), 16542 / 21288 with clang on Linux (+29%),
16178 / 23354 with g++ (+44%); `game` 8306 / 10568 (+27%), 6951 / 9257 (+33%), 7343 / 9894
(+35%). Before `own` arguments, before a real library, and not measured with MSVC or
Emscripten.

**What `@noalloc` would accept.** The prototype, following direct calls and constructors
(not overrides, not calls through values; without 2.7's conversion sites), over the programs
the compiler accepts on their own; `@realtime` is today's claim:

| | claimed functions | of them reaching an integer operation | of those, rejected | all functions | reaching an integer operation | of those, reaching one without a range |
|---|---|---|---|---|---|---|
| `corpus` | 0 | 0 | 0 | 30 | 10 | 9 |
| `tests/cases` | 7 | 4 | 4 | 1190 | 415 | 339 |
| `tests/hosts` | 0 | 0 | 0 | 116 | 46 | 39 |
| `tests/modules` | 3 | 1 | 1 | 94 | 29 | 25 |

All five claimed functions that do integer work would be rejected (`Body.step`: `self.steps
+= 1` on a plain field; `count_in`, `total`: an element of a `list[int]` summed; `fib`;
`capped`), and 412 of the 500 that reach an integer operation (82%) reach one without a
range. The counts are of (program, function) pairs: a function of a module that several test
programs import, a `stdlib/` one included, is counted once per program. Half of the operations are
proven, but a function is accepted only if all
of its own and its callees' are.

**Found on the way:**

- In the runtime of the time, `Int` against an `int` literal or a `std::int64_t` compares through `double`
  (`operator==(Int, double)`, `compare_exact`): `x != 1`, `x % 2 == 0`, and the bound test of
  every `for i in range(n)`. That is a wrong result above 2**53, not only a slow one: `n ==
  9007199254740993` is true for `n = 2**53`. Task I0 below.
- clang for Windows has `__int128` but links no 128-bit division (section 3).
- MSVC's two-word integer written through a pointer cast is 12 times slower than through a
  local (section 3).

## 1. The tagged word

**Options.**

- **(a) One 64-bit word, a small integer when bit 0 is clear** (the value times two), a
  pointer plus one otherwise. Arithmetic on two small integers needs no untagging for `+`, `-`,
  `&`, `|`, `%` and the comparisons; a zeroed word is the integer 0.
- **(b) The same with the tag the other way round** (small: the value times two plus one; a
  pointer as it is), which is what most Lisp and Ruby systems use. A zeroed word is then a null
  pointer, which is no integer, so every cell the collector hands out zeroed, every `Int()` and
  every `memset` of a new list needs a second step.
- **(c) A wider value** (16 bytes: a 64-bit integer and a tag or a pointer beside it), so that
  every 64-bit integer stays inline. Lists of `int` double in size, an `int` no longer travels
  in one register, and `Any` (16 bytes today) grows to 24.
- **(d) A float-style box** (NaN boxing): nothing to gain, `int` and `float` are told apart by
  the type system already.

**Choice: (a).**

```
bit 0 == 0             a small integer: the word is the value * 2      -2**62 ... 2**62 - 1
(word & 3) == 1        a big integer: the word is its address + 1
word == 3, word == 7   False, True: a bool held where an int is expected (not made yet: rule 5)
```

**Why.**

- (a) against (b), measured with both layouts in the same prototype (`ints`, "the other
  layout" above): (b) is slower in total on every toolchain here, by 2% to 10%, and (a) needs
  no initialisation: `snakehead::gc::allocate` hands out
  zeroed cells, and a zeroed `int` field or list slot is already 0.
- (c) keeps what today's `Int` has (64 bits inline) but pays for it in every list, field and
  argument; the values between 2**62 and 2**63 that (a) sends to the heap are hashes and bit
  masks, which a program holds in `u64` or `i64` fields (fixed-width, never tagged).

**The rules of the representation.**

1. **One form per value.** A big integer is never in the small range: an operation whose
   result fits gives the small word. So equal words are equal integers, two unequal small words
   are unequal integers, and only a comparison with a big integer or a bool on one side
   looks inside. (`True == 1` is the one case of two different words that are equal.)
2. **The range held in the word is -2**62 to 2**62 - 1, on every target.** The word is 64 bits
   on 32-bit WebAssembly too (a wasm `i64`, as today's `Int` is): the address is its low 32 bits
   plus the tag. A word of 32 bits there would send every value above 2**30 to the heap (a
   colour, a time in milliseconds) and would make the points where a program allocates differ
   between targets. Section 2.7 says why this range is more than "the
   implementation's".
3. **The collector tells a pointer by `(word & 3) == 1`**, in the type's trace function, which
   then marks `word - 1`. The layout needs the two low bits of an address to be clear: cells
   from the collector's pages are aligned to 16 bytes (`snakehead::gc::alignment`), large ones come
   from `calloc` (16 bytes on the 64-bit targets, 8 on 32-bit WebAssembly), and a constant
   outside the heap (rule 7) is declared with that alignment. The collector itself learns
   nothing: `Tracer::mark` takes an object pointer as today. The test must be made before `mark`:
   `mark` accepts any
   address inside a page and would take an odd small integer that happens to point into the
   heap for the cell around it.
4. **Every place that holds an `int` and can be reached from the heap is traced and has the
   write barrier**: a field (a class that has only `int` and `float` fields gets a trace
   function, where today it has none to run), a list element, a dict key or value, a tuple
   item, a union's alternative, an `Any`'s payload, a closure's cell, a generator's frame.
   The runtime already calls `trace(Tracer&, const Int&)` for each of these (it does nothing
   today), and `snakehead::shaded(v)` is the barrier of every store of a traced value, so the
   change is that one function's body and that the lowering writes `shaded()` for `int`
   stores into the heap (`self.n = shaded(e)`, `xs.assign(i, shaded(e))`), where today it does
   for references only. A store of a value the compiler holds as a machine integer needs
   neither (it is encoded small or freshly allocated; a new object is grey already).
5. **A bool in an `int`** (4.3's table, row 1). **Not built; open, for 0.4** (SPEC.md 11). As it is, a bool given where
   an `int` is declared is a compile error in typed code, and an `Any` that holds a bool, narrowed to `int`, raises
   TypeError when it is read (`tests/expect/any/bool_narrowed_to_int.py`). The runtime's words 3 and 7 are
   there, and nothing makes them. The design: such an `int` comes from two places only, an `Any` narrowed
   by `isinstance(x, int)` while it holds a bool, and a `bool` assigned or passed where an
   `int` is declared. Arithmetic takes it as 0 or 1 and gives an int, on the slow path (the
   fast path's test `((a | b) & 1) == 0` already fails for it), unary plus included (the
   checker drops `+x` today). `&`, `|` and `^` of two bools give a bool, as in CPython.
   `str()`, `repr()`, `print`, formatting without a number presentation, `type()` and
   `isinstance(x, bool)` read the tag. A value the compiler holds as a machine integer is
   never a bool: see "Held as a machine integer" in section 2.
6. **`Any`** keeps its 16 bytes: its `int` alternative holds the word (and is traced by rule
   4); its `bool` alternative stays, and narrowing it to `int` would give the word 3 or 7 (rule 5; a TypeError
   today).
7. **A constant outside the small range** (a literal, a `Final`, a folded expression such as
   `2**100`) is an object the compiler writes into the program's data: the same header and
   limbs as a heap one, immortal, outside the heap. Reading it is loading a word: no
   allocation at any evaluation, so it is neither of 2.7's two kinds of site, whatever its
   size (a literal beyond 128 bits has no range and still allocates nothing). It needs no
   root: `Tracer::mark` ignores an address that is in no page and no large cell, as it does
   for every pointer outside the heap today. It is never owned (section 7): a constant is not
   an operation's result, and `release` is never reached with one. That holds for a program
   image that stays loaded as long as the heap does. Where a module can be unloaded or
   replaced while the heap lives (hot reload in development), a word in the heap may
   outlive the image's data: such a module's big constants are instead made on the heap when
   the module is loaded and held by a root of the module (one allocation per constant per
   load, none per evaluation). Which modules are of that kind is the reload design's to say.
8. **What a person sees.** A fatal report and every text the runtime prints go through the
   decimal conversion, so they show the number. A debugger shows the raw word unless told
   otherwise: C9a ships a `snakehead.natvis` entry and a gdb / lldb summary for `snakehead::Int`
   (small: the word shifted; `False` / `True`; big: sign, limb count and the first limbs).
   Not designed further than that.

**The operations** (the prototype's `int_tagged.hpp` has them all). The fast path of `a + b`
is `((a | b) & 1) == 0`, the 64-bit add, and its overflow flag; of `a * b`, the same test and
`(a >> 1) * b` with its flag; `a % b` and the comparisons work on the words as they are;
`a // b` shifts both down and the quotient up. Everything else is one call of a function of
`bigint.cpp` that is marked cold, takes the two words and returns a word. An index, a count, a
shift amount and the like are read by `Int::as_index()`: the value of a small word, 0 or 1
for the words of `False` and `True` (`xs[True]` is `xs[1]` in CPython); a big one raises what
CPython raises for it there (`IndexError: cannot fit 'int' into an index-sized
integer`, `OverflowError` of the same text for `[0] * n`, and so on; I1 lists them against
CPython). `Int::value()` goes (counts about 310 uses of `Int` and 490 of `int64_t` in
the runtime to look at).

## 2. The range rules as an algorithm

3.3 gives four rules. This section makes them an algorithm over the HIR (`Hir.stmt`,
`Hir.expr`: one `var` per Python variable, structured statements, no SSA), with every choice
the four rules leave open written down, so that two implementations give each expression the
same range. `ranges.ml` of the prototype implements it (with doubles for bounds, which I2
replaces: 2.1).

**What the rules are for, and what they are not.** They define, for every `int` expression of
a function, a *range* or none. The claims of 4.5 and the report of `--report=effects` and `--report=ranges`
read exactly that. The code generator reads it too, and may also do what no program can see
(keep the counter of `for i in range(n)` in a machine integer after one test that `n` is
small, test a tag once for a whole expression): that is not a range, changes no report and
makes nothing acceptable under `@noalloc`.

Snakehead 0.3 adds relations between values (relations.md): the constant bounds they give an
operation, an operand or an augmented assignment are intersected with the range these rules give,
wherever it is computed; and `a, b = x, y` defines each target with its own item's range.

### 2.1 Bounds

A range is a pair of bounds `[lo, hi]`, `lo <= hi`, each a mathematical integer. While it is
computed, a bound may also be missing (`-inf` for `lo`, `+inf` for `hi`): `min(x, 100)` of an
`x` without a range is `[-inf, 100]`, and `max(0, min(x, 100))` is `[0, 100]`. **An expression
has a range when both bounds are present.** A bound below -2**127 becomes `-inf` and one
above 2**127 - 1 becomes `+inf`, as soon as it is computed: nothing is tracked beyond 128
bits (so `(a * b * c) % m` has the range `%` gives it, and the product in it has none; and
`(a * b) // c` has no range when the product leaves 128 bits, though the quotient may
fit). The
compiler computes bounds exactly: products of two 128-bit bounds need 256 bits before they are
cut, so I2 brings a small exact integer type of its own.

### 2.2 What has a range by itself (rule 1)

3.3's rule 1 names a constant, a fixed-width type, `range()`, `len()` and the narrowing
operations. The rows on `IntEnum` and `Literal`, on a `bool`, and (in 2.3) on a conditional
expression and `pow(a, n, m)`, and 2.5's row on a `for` over a container of fixed-width
elements, are this note's additions: each follows from a type or from another row, and each is
still to be accepted.

| Expression | Range |
|---|---|
| an integer literal; a module constant (`Final`) folded to an int; an `IntEnum` member; a value of a `Literal[...]` of ints | the value; for a `Literal` type, from its smallest to its largest value |
| a read of anything whose type is fixed-width: a field, an element, a parameter, a local, a call's result, a host function's result (`Widen`) | the type's: `i8` ... `i64`, `u8` ... `u64` (`u64`: 0 to 2**64 - 1) |
| a `bool` used as an int | `[0, 1]` |
| `len(x)` of a list, tuple, str, bytes, dict, set or frozenset | `[0, 2**48]`: an element takes a byte of the heap at least, and a heap reserves less (`core.hpp` checks it), so that `i * 8` of an index is a small int. These are the only things `len()` takes today; `len(range(...))` (up to 2**63 - 1 in CPython) and a user `__len__` are not in the subset and would need rows of their own |
| the variable of `for v in range(a, b, s)`, `s` a constant | for `s > 0`: `[lo(a), hi(b) - 1]`; for `s < 0`: `[lo(b) + 1, hi(a)]` |
| a local | its range (2.5), cut by the facts in force (2.4) |
| a parameter, a field, an element, a dict value, a call's result of plain `int`; an `int` out of an `Any` or a union; `int()`, `round()`, `sum()`, `hash()`, `divmod()`, `list.index()` and every other built-in not in this table | none (rule 4) |
| `ord(c)` | `[0, 0x10FFFF]` |
| `b[i]` of a `bytes` or a `bytearray` | `[0, 255]` (held tagged: the read gives an `Int`) |

### 2.3 Operations (rule 2)

3.3 says an operation gives "the exact interval of its result". For `+`, `-`, `*`, `//`,
`<<`, `>>`, unary minus, `abs` and `**` that is what the table below computes. For `%`, `&`,
`|` and `^` the exact interval of two intervals has no closed form (the smallest `x % y` over
two intervals is a number-theory question), so **the formulas here are the rule**, not their
exactness. `a`, `b` are the operands' bounds; arithmetic with a missing bound gives
a missing bound, except that 0 times anything is 0.

| Operation | Result |
|---|---|
| `a + b`, `a - b` | `[lo(a) + lo(b), hi(a) + hi(b)]`, `[lo(a) - hi(b), hi(a) - lo(b)]` |
| `a * b` | the smallest and the largest of the four products of bounds |
| `-a`, `abs(a)` | `[-hi(a), -lo(a)]`; `a` when `lo(a) >= 0`, `-a` when `hi(a) <= 0`, else `[0, max(-lo(a), hi(a))]` |
| `a // b` | `b` is split into its part below 0 and its part above 0 (0 itself raises); for each part, the smallest and largest of the four floor quotients of bounds (a quotient by a missing bound is 0, or -1 when the signs differ); the hull of the parts. No part: none |
| `a % b`, `b` one constant `m != 0`, `a` with a range and `lo(a) // m == hi(a) // m` | `[lo(a) % m, hi(a) % m]` |
| `a % b`, `lo(b) > 0` otherwise | `a` itself when `lo(a) >= 0` and `hi(a) < lo(b)`; else `[0, hi(b) - 1]`, and `[0, min(hi(a), hi(b) - 1)]` when `lo(a) >= 0` |
| `a % b`, `hi(b) < 0` | the mirror image: `a` itself when `hi(a) <= 0` and `lo(a) > hi(b)`; else `[lo(b) + 1, 0]`, and `[max(lo(a), lo(b) + 1), 0]` when `hi(a) <= 0` |
| `a % b`, `b` of either sign | `[min(0, lo(b) + 1), max(0, hi(b) - 1)]` |
| `a & b` | both `lo >= 0`: `[0, min(hi(a), hi(b))]`; one `lo >= 0`: `[0, that operand's hi]`, whatever the other is (a range for an operand that has none: this is `x & 0xFF`); else, both with ranges, `[-P, P - 1]` |
| `a \| b`, `a ^ b` | both `lo >= 0`: `[max(lo(a), lo(b)), P - 1]` for `\|`, `[0, P - 1]` for `^`; else, both with ranges, `[-P, P - 1]`. `~a` is `a ^ -1` in the HIR and comes out as `[-P, P - 1]` |
| `a << n` | with `k = max(lo(n), 0)`: the smallest and largest of `lo(a) * 2**k`, `lo(a) * 2**hi(n)`, `hi(a) * 2**k`, `hi(a) * 2**hi(n)` |
| `a >> n` | the same four with floor division by the power; by a missing `hi(n)` a bound becomes 0, or -1 if negative |
| `a ** n`, `n` one constant `>= 0` | `n` odd: `[lo(a)**n, hi(a)**n]`; `n` even: `[0, max(...)]` when `a` spans 0, else the smaller and the larger of the two powers; `n == 0`: `[1, 1]`. Any other exponent: none |
| `min(a, b, ...)`, `max(a, b, ...)` | `[min of the los, min of the his]`, `[max of the los, max of the his]` |
| `x if c else y` | the hull of `x` under the facts of `c` and `y` under those of `not c` |
| `pow(a, n, m)` | as `a % m` of an `a` without a range |

`P` is the smallest power of two with `-P <= min(lo(a), lo(b), 0)` and `max(hi(a), hi(b), 0)
<= P - 1`. A division or shift that would raise (`ZeroDivisionError`, a negative count) has
the range of the cases that do not.

Without big integers (`--int=native`) an int wraps modulo 2**64, so a result of `+ - * // << **`, unary
minus, `abs` or rule 3's sum that is not proven inside 64 bits has no range there, nor one bound of one:
`x + 1` of an `x` that is at least 0 may be -2**63. Nothing the compiler does hangs on a range in that
mode; `--report=ranges` prints them.

### 2.4 Facts: a comparison on the branch taken

A *fact* is `v op e`: a local `v` of type `int` that no closure assigns, one of `<`, `<=`,
`>`, `>=`, `==`, and an `int` expression `e`. It cuts the range of each read of `v` where it
is in force, by the bounds of `e` computed where the comparison stands (`v < e` gives `hi(v)
<= hi(e) - 1`, `v >= e` gives `lo(v) >= lo(e)`, `v == e` both). Facts are about locals only: a
field compared and read again may have changed in between; read it into a local.

Where facts come from, with `c` a condition:

- `v op e` and `e op v` (turned round) give that fact where `c` holds, and the opposite one
  (`<` for `>=`; none for `==`) where it does not; `!=` gives `==` where it does not hold.
- `a < v < b` (a chain) and `c1 and c2` give the facts of each part where they hold, and
  nothing where they do not; `c1 or c2` gives the opposite facts of both where it does not
  hold; `not c` swaps the two.
- `if c: A else: B`: `A` has the facts of `c` holding, `B` those of it not holding. After the
  statement: if `A` always leaves (its last statement is `return`, `raise`, `break`,
  `continue`, a failed `assert`, or an `if` both of whose blocks do), what holds at the end of
  `B`; the same the other way round; otherwise what held before, less the facts dropped below.
  `assert c` is an `if not c` whose block always leaves.
- `while c: B`: `B` has the facts of `c` holding; after the loop, if `B` has no `break` of
  this loop, those of `c` not holding.
- the second operand of `and` / `or` and the branches of a conditional expression, likewise.

**When a fact is dropped.** A fact `v op e` is dropped where `v`, or any local that occurs in
`e`, is *defined*: by any row of 2.5's table, not by `=` alone. So it is dropped at an
assignment and an augmented assignment, at a `for` whose target it is, at an unpacking, at
`with ... as v`, at `v = yield`, from there on. And because a loop's body may run before what
stands above it runs again, at the head of a `while` or a `for` every fact on a local that
the loop defines anywhere in its body (its own target included) is dropped, for the body and
for what follows the loop.

**What holds after a statement.**

- After an `if`: as above (the end of the block that does not leave, or what held before
  less the facts on what either block defines).
- After a `while`: what held at its head (after the drops above), plus `c` not holding when
  the body has no `break` of this loop.
- After a `for`: what held at its head after the drops above. Nothing gained in the body.
- After a `try` or a `with`: what held before the statement, less the facts on every local
  the statement defines anywhere in it. **Nothing gained inside it survives**: a fact from an
  early exit in the `try` body is not true on the path through a handler. The handlers, the
  `else` and the `finally` start from the same state.

Three programs that pin these down (the prototype prints the ranges on the right; the literal
reading of "an assignment to `v`" or of "any definition is a reset" would print the wrong
ones):

```python
def f(k: int) -> int:                # f(0) returns 10000
    s = 0
    for i in range(1000):
        for s in range(min(k, 5)):   # defines s, but may run zero times: it stops no count (2.6)
            pass
        for j in range(10):
            s += 1                   # [1, 10004]; not [0, 14]
    return s

def g() -> int:                      # returns 198
    i = 0
    if i < 1:
        for i in range(100):         # a for target is a definition: the fact i < 1 is dropped
            pass
        return i * 2                 # [0, 198]; not [0, 0]
    return 0

def h(n: int) -> int:
    try:
        if n > 100:
            raise Bad()              # an early exit: n <= 100 holds in the rest of the try body
        check(n)                     # may raise too
    except Bad:
        pass
    return n * 2                     # no range: h(500) gets here with n == 500
```

All of 2.4 is this note's reading of five words of 3.3 ("a comparison on the branch taken").

### 2.5 The range of a local

A local has **one range for the whole function**: the hull of what its definitions give.
(3.3 does not say whether a range belongs to a variable or to a point of the program; a range
per point needs a fixed point over loops, whose widening would have to be part of the
language.) Facts are what makes a read narrower than that.

The definitions of an `int` local `v`:

| Definition | Gives |
|---|---|
| `v = e`; `v: T = e` | the range of `e` under the facts in force there |
| `for v in range(a, b, s)` | 2.2's row |
| `for v in xs`, over a list, tuple, set, dict or str | the element type's range (2.2: fixed-width, `bool`, `Literal`), else none |
| the variable of a comprehension's `for` (`[e for v in ...]`): a local of the comprehension's own scope, in the HIR a hidden loop | as the `for` rows above; the comprehension's loop counts as a loop for 2.6 |
| `v += e`, `v -= e`, `v *= e` and every other augmented assignment | the operation on `v`'s own range and `e` (so it depends on `v`) |
| a parameter; a target of an unpacking; `x = yield`; `with ... as v`; a `for` over a generator; a local shared with a closure that assigns it or reads it after it changes (`Hir.var.boxed`) | none for plain `int`, the type's for a fixed-width type |

A local's range is found from the ranges of the locals its definitions mention, so the locals
are taken in dependency order:

1. **The graph.** `v` depends on `w` when `w` occurs in an expression of a definition of `v`
   (for a `range()` loop its bounds), in the `e` of a fact in force at a definition of `v` or
   as that fact's variable, or, for `v += e` / `v -= e`, in the bounds of a `range()` loop
   around it; and `v` depends on itself when it has an augmented assignment.
2. **Components.** The strongly connected components of that graph are taken dependencies
   first. A local alone in its component and not depending on itself gets the hull of its
   definitions. The others are settled by rounds:
3. **A round.** Every local of the component not settled yet is evaluated with the unsettled
   locals of the component having no range (all at once, from the state at the start of the
   round). Those whose definitions all have a range are settled with the hull. (This is `x =
   (x * 1103515245 + 12345) & 0x7FFFFFFF`: the `&` has a range whatever `x` is.) If a round
   settles none, rule 3 is tried on each unsettled local (2.6) and those it gives a range are
   settled. Rounds repeat until one settles nothing; what is left has no range (rule 4: the
   variable of a `while` loop, `v *= e` in a loop, `a, b = b, a + b`).
4. **One bound.** A local that has no range may still have one bound: every local, settled
   or left, keeps the hull of its definitions (a local left by the rounds, as the last round
   evaluates them, with it and the other unsettled locals having none). So `y = min(n, 100)`
   is `[-inf, 100]` and `max(y, 0)` is `[0, 100]`; `k = 0; while k < 10: k += 1` leaves `k` at
   most 10, and after the loop the fact `k >= 10` makes a read of it `[10, 10]`. A bound only
   ever narrows what an expression gives; it is not a range, and nothing is held as a machine
   integer by it.

The rounds only ever settle, never revise, and each depends on the state at its start alone,
so the result does not depend on the order locals are visited in.

### 2.6 Rule 3: `v += e` and `v -= e` under bounded loops

It applies to an unsettled local `v` when:

- every definition of `v` is either a *base* definition (any row of 2.5's table but an
  augmented assignment) that has a range with `v` and the other unsettled locals having none,
  or `v += e` / `v -= e` (the augmented statements, not `v = v + e`) whose `e` has a
  range under the same condition; and there is at least one base definition;
- each `v += e` has a finite *count*: walk outward from the statement through the loops around
  it. At each loop, first look at that loop's body: if an **assignment statement `v = e`**
  stands there as a statement of the body itself (not inside an `if`, a `try`, a `with` or an
  inner loop) before the statement that holds the `v += e`, stop: the count is the product so
  far. Only `v = e` stops a count: it always runs when control passes it. A `for` whose target
  is `v` is a base definition and stops nothing, because it may run zero times (the first
  program of 2.4). Otherwise
  multiply by the loop's bound and go on. Past the outermost loop, stop. The bound of `for x
  in range(a, b, s)` is `max(0, ceil((hi(b) - lo(a)) / s))` for `s > 0` and `max(0,
  ceil((hi(a) - lo(b)) / -s))` for `s < 0`, when those bounds are present; of a `for` over a
  list, tuple, set, dict or str, `2**48` (2.2's bound for `len`); a `while` and a `for` over a
  generator have none, and the count is then not finite.

Then the range of `v` is the hull of its base definitions, widened at each end by the sum, over its
augmented assignments, of `count * e` (for `-=`, of `-e`), each term taken as `[min(0, count *
lo), max(0, count * hi)]` (a statement under an `if` may run fewer times, down to none).

The count is right because between two runs of an assignment that stands at the top of a
loop's body, the statement runs at most the product of the bounds of the loops inside that
one; and a base definition that is not such an assignment only adds its range to the hull.

This is wider than 3.3's sentence in three ways, each still to be accepted: it
applies outside any loop (count 1), with several base definitions, and to an `e` that reads
`v` under a fact.

C9b widened it twice more (accepted, with `ord()`'s range, in December 2026). An augmented assignment whose value
has a range with `v` having none (`v %= 97`, `v &= 0xFF`, by the table of 2.3) counts as a
base definition. And `v //= e` with `lo(e) >= 1` and `v >>= e` with `lo(e) >= 0` move `v`
toward 0 and never past it, so they are not counted: 0 joins the hull of the base definitions
instead. Both keep the argument above: every value `v` takes lies between the hull's ends
(with 0) and those ends widened by the `+=` and `-=` that ran before it.

**One way, without a count.** Where every `+=` and `-=` of `v` moves it up (`e` not negative, for `-=` not positive), `v` is never below
the hull of its other definitions, however often they run; its upper end is that of the hull of all its definitions as the last
walk gives them, where `v` had no range and the facts in force at each step cut it. So `i = 0; while i < n: i += 1` has the
range `[0, hi(n)]`, and `j = 1000; while j > 0: j -= 7`, the other way round, `[-6, 1000]`. Where rule 3 gives a range as well, `v` is in both.

### 2.7 Held as a machine integer; the small range

For the generated code, an `int` expression with a range is held in a machine integer:
`std::int64_t` when the range fits it; one whose range is wider is computed in 64 bits with an overflow
test and in more only where that fails, and made an `Int` at once (section 3, "Past 64 bits");
without a range it is the tagged word. Three refinements:

- **A selection keeps what it selects.** `min`, `max`, a conditional expression, a plain
  read and a `bool` passed where an `int` is declared give one of their operands back. They
  have the range of 2.2 and 2.3 (the claims read it), but they are held as a machine integer
  only if every operand they can give back is. Otherwise the result is the tagged word it
  selected, which could be a bool if an `int` held one (section 1, rule 5, not built): `max(0, min(x, 1))` of `x == True`
  prints `True` in CPython. A local is held as a machine integer
  when it has a range and every one of its definitions is; this is settled after the ranges,
  by clearing locals until nothing changes. A definition that only copies a tagged int of the small range (a read of
  another local, an item of a `bytes`) does not decide it, where another definition is one: `y = x; y += 1` in a loop
  holds `y` in a register, for one shift at the copy.
- **An operation is done in the width of its result**: operands are widened to it (a tagged
  operand of `x & 0xFF` or `x % 10` goes to a runtime function that takes the word and returns
  a machine integer; neither allocates).
- **A machine integer that goes where a plain `int` is** (an assignment to a local without a
  range, a store into a field or an element, an argument of a plain `int` parameter, a result,
  an `Any`, a `print`) is encoded: shifted, when its range is inside the small range; else by
  a test and, outside the small range, an allocation. **That conversion is an allocation
  site**, which 4.5 does not name: `self.n = h & 0xFFFFFFFFFFFFFFFF` on a plain `int` field
  allocates for half of the possible values. So the small range, -2**62 to 2**62 - 1, has to
  be part of the rules, and the same on every target.

What `@noalloc` then rejects in the `int` domain: (1) an operation of 2.3's table, or an
`int()`, `round()`, `sum()`, `divmod()`, that has no range (not `min`, `max`, a conditional
expression, a copy or a comparison: they make no new integer); (2) a machine integer whose
range is not inside the small range, converted to a plain `int`. `--report=effects` lists each with
its line, and `--report=ranges` prints one line per `int` expression: the range, or the operand that
has none (as the prototype does: "a parameter of plain int", "a field of plain int", ...).

### 2.8 Worked examples

Run through the prototype (`bench/examples.py`, `SNAKEHEAD_RANGES=lines`); ranges as it prints
them.

```python
total = 0
for i in range(100):
    total += i                # 3.3's own: i is [0, 99]; total has a reset [0, 0] and one
                              # `+=` with count 100 and e in [0, 99]: [0, 9900]. 64 bits.

self.score += 1               # 3.3's own: a field of plain int has no range: none.
                              # With `score: i32`: self.score = i32(self.score + 1), whose
                              # sum is [-2**31 + 1, 2**31], and the store checks the width.

def bounded(xs: list[int], n: int, m: i32) -> int:
    count = 0
    for x in xs:
        if x > 0:
            count += 1        # count 2**48 (a loop over a list), under an if: [0, 2**48]
    low = n & 0xFF            # [0, 255] whatever n is
    k = n % 10                # [0, 9]
    c = max(0, min(n, 100))   # [0, 100]; held tagged: it gives n back
    area = m * m              # [-2**62, 2**62]: 64 bits
    cube = area * m * m * 2   # [-2**125, 2**125]: 128 bits
    seventh = cube * cube     # leaves 128 bits: none

def narrowed(n: int) -> int:
    if n < 0 or n > 1000:
        return 0              # the if always leaves: after it n >= 0 and n <= 1000
    total = 0
    for i in range(n):        # i is [0, 999], the loop's bound 1000
        total += i * 3        # [0, 2997000]

x = n                         # no range (n is a parameter)
while x != 1:
    x = x // 2 if x % 2 == 0 else 3 * x + 1    # x depends on itself through `=`: none.
    steps += 1                                 # `+=` under a while: no count: none.
                                               # x % 2 alone is [0, 1].
for i in range(1, 20):
    f *= i                    # accumulation by multiplying: none, though the loop is bounded

for row in rows:              # rows: list[list[i32]]
    s = 0                     # a reset at the top of the outer loop's body
    for v in row:
        s += v                # the count stops at the outer loop: 2**48 times an i32,
                              # [-2**91, 2**91]: 128 bits
    if s > best:
        best = s              # best: the hull of 0 and s: 128 bits

x = 12345
for _ in range(n):
    x = (x * 1103515245 + 12345) & 0x7FFFFFFF  # round 1 settles x at [0, 2**31 - 1]; the
                                               # product is then [0, 2**61.04]: 64 bits
    acc ^= x                                   # `^=` is no rule: none
```

## 3. 128-bit machine integers

**Options for a value proven to fit 128 bits but not 64.** (a) `__int128` where the compiler
has it and a struct of two words elsewhere; (b) the struct everywhere; (c) proofs up to 64
bits on MSVC and 128 elsewhere; (d) such values tagged after all, with the allocation left
out of `@noalloc`'s count.

**Choice: (a)**, behind one type `snakehead::i128` in `int.hpp`, with no operation that checks
for overflow (the proof is the check). (c) and (d) are not open: the rules are the language's
and a program accepted on one toolchain is accepted on all (3.3).

- **clang, g++, em++:** `__int128` (Emscripten has it on 32-bit WebAssembly, with its
  library's division).
- **MSVC:** `struct { std::uint64_t lo; std::int64_t hi; }` with `_addcarry_u64`,
  `_subborrow_u64`, `_mul128`, `_umul128` and `_udiv128` on x64; on arm64 `__mulh` /
  `__umulh` and plain carries. Measured on x64: a sum of 64 by 64 products is as fast as
  clang's (the sum of products above); written through a pointer cast into the struct instead of
  a local it was 12 times slower, so the form matters. Without intrinsics the same sum is 4
  times slower and the division 40 times: the portable form is for a toolchain nobody has
  tried, not a fallback to accept.
- **Division on Windows is the runtime's own on every toolchain.** clang for Windows compiles
  `__int128` division into a call of `__modti3` / `__divti3`, which live in compiler-rt, and a
  link against the MSVC libraries does not have them (the prototype's first build failed
  there). So `floordiv`, `mod` and `divmod` of `i128` are functions of the runtime: by a
  64-bit divisor two machine divisions (`_udiv128`; a `divq` for clang), by a 128-bit divisor
  a shift-subtract loop (rare: the divisor has to be proven above 64 bits).
- **What uses it:** a product of two 64-bit values, sums under long loops, `u64` (0 to 2**64
  - 1 does not fit `int64_t`: a read of a `u64` field is an `i128`, or the machine `uint64_t`
  where it is only compared, masked or stored back), and the store into a fixed-width type,
  which is a range test of the wide value (`i64(3 * x + 1)`: the product in 128 bits, then
  the test; measured as collatz's machine form).
- A temporary may be an `i128` (16 bytes); a local is not (decided, "What C9a, C9c and C9b built"); a
  field, an element and a host value never are (they are plain `int`, tagged, or fixed-width).

**Past 64 bits (0.4).** A range is a bound, and the values are nearly always far inside it: `i * j` of two indexes has 96
bits by the rules and 20 in the program. Until 0.4 such an operation was done in 128 bits. Now `+`, `-` and `*` of two
machine integers whose result may leave 64 bits are done in 64 with an overflow test, and in more only where that fails:

- **One operation** of small ints is the tagged word's own (`py::small(a) * py::small(b)`), whose one test is of the
  small word; of wider ones `py::add64(a, b)`, `sub64` and `mul64`, which fall back to `i128`.
- **An expression of several**, `//` and `%` by a positive constant among them, is a `py::Wide` until its end:
  `Int(py::Wide(a) * b + 1)`. A `Wide` is a machine integer, or from the first result that leaves 64 bits on any int, and
  a flag says which. On the way that stays in 64 bits the flag is a constant, so no operation asks what the one before it
  gave; with tagged words the tag was tested again after each. `float()` and a remainder read it without making an `Int`.
- A `Wide` may hold a big int that no root knows, so its operands only read (locals, fields, `len()`, arithmetic): a call
  among them leaves the expression to the operations above, one by one.
- The rules of section 2 and the claims are as they were: they judge the range, not how the operation is done.
  `-X assert-ranges` computes no `Wide`.

spectral with its indexes in the loops' own expression, `1.0 / ((i + j) * (i + j + 1) // 2 + i + 1)`: 36% fewer
instructions and 45% less time than in 128 bits. The tagged operations alone, without `Wide`, gave 12%.

## 4. `list[int]`, `dict[int, V]` and the collector

**What they store.** The word: 8 bytes per element or key, as today. `list[i32]`, `list[u8]`
and the other fixed-width lists store the machine integer and are not traced.

**Options for the trace of a `list[int]`.** (a) Test every element's tag at every mark. (b) A
flag in the list, set by any store of a pointer word (`flag |= word & 1`, no branch), so that
a list that never held a big integer is skipped; it costs every store one OR and the
array a field that only Snakehead's integer uses. (c) Two list types, switched when the first big
integer arrives.

**Choice: (a) now.** Measured: 0.26 to 0.46 ns per element (1.0 to 1.9 ms for 4 million
elements, against nothing today, where the loop compiles away); an object with three `int`
fields costs nothing measurable more to mark than one with three `i32` fields (the difference
is inside the spread of the 7 to 20 ms that marking a million objects takes). A list
of 10 million plain ints takes 2.6 to 4.6 ms; its trace is cut in pieces over several steps (built
since: `gc::Type::trace_range`), as that of a list of references is. (b) is the way out if it shows in a game; `list[i64]` is the
program's own way out.

**A `dict[int, V]` or `set[int]`** stores the word as the key. Its hash is CPython's (section
5): for a small word the value itself reduced modulo 2**61 - 1, with -1 becoming -2; equality
is equality of words unless one side is a big integer or a bool. A comparison of such keys
cannot fail, so the table pays nothing for the mechanism of user keys. The trace tests each
key's tag (and each value's, for `dict[K, int]`).

**Host C++ and `int`** (option (a): a host's API takes fixed-width integers). This design supports it and gives it a reason that does not expire:

- Containers are templates over what they store, and their trace calls a trait of the
  stored type. Snakehead instantiates them for `snakehead::Int` with its own trait (the tag test);
  a host's sources never name `snakehead::Int`.
- Host C++ never sees a tagged word (3.3, proposed there): a host function takes
  `snakehead::list<std::int32_t>`, `snakehead::dict<snakehead::str, std::int64_t>` and the like, which
  a script writes `list[i32]`, `dict[str, i64]`. A script's `list[int]` is another type and
  does not pass: the tagged
  word is not a type host code should read, because every read would need the test and the
  big-integer library behind it.
- Option (b) (a 64-bit integer slot now, tagged later) would put a type into a
  host's API whose meaning changes under it. Not needed.
- Option (c) (copy at the call) remains possible per function, in the binding, where an API
  wants to accept a script's `list[int]`: it allocates and raises `OverflowError` for a big
  element, as section 6 has it for one argument.

## 5. `hash()`, `str()`, `int()`, formatting, `float` and the 4300 digits

All of it is I1's library (`bigint.hpp`), called by the slow paths; a small word takes
today's code. The behaviours below were read off CPython 3.14.4 (`probe.py`).

| | Rule |
|---|---|
| `hash(n)` | the value modulo 2**61 - 1 with the sign of `n`, and -1 becomes -2 (`hash(2**61 - 1) == 0`, `hash(-(2**61)) == -2`, `hash(2**200 + 5) == 131077`); `hash(True) == 1`. Computed limb by limb |
| `str(n)`, `repr(n)`, `print`, `f"{n}"`, `format(n, "d")`, `"%d" % n`, the `,` and `_` groupings | `ValueError: Exceeds the limit (4300 digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit` above 4300 digits (the sign not counted). The digits are counted, not estimated: 10**4299 converts and 10**4300 does not |
| `hex`, `oct`, `bin`, `format(n, "x")` and the other power-of-two bases | no limit |
| `format(n, "e")`, `"f"`, `"g"`, `"%"` | through `float(n)`: its `OverflowError` |
| `int(s)`, `int(s, base)` | bases that are powers of two: no limit; else `ValueError: Exceeds the limit (4300 digits) for integer string conversion: value has N digits; use sys.set_int_max_str_digits() to increase the limit`, `N` counting digits only (not the sign, underscores or blanks), checked before the digits are converted |
| `float(n)`, and an `int` operand of float arithmetic (`n * 1.5`, `n + 1.5`, `math.sqrt(n)`) | correctly rounded, ties to even (`float(2**53 + 1) == 9007199254740992.0`); `OverflowError: int too large to convert to float` from 2**1024 - 2**970 on |
| `a / b` | the quotient correctly rounded, also when `float(a)` alone would overflow (`10**400 / 10**399 == 10.0`); `OverflowError: integer division result too large for a float` |
| `int(x)`, `round(x)`, `math.floor`, `math.ceil`, `math.trunc` of a float | exact for every finite float (`int(1e300)` has 301 digits); `OverflowError: cannot convert float infinity to integer`, `ValueError: cannot convert float NaN to integer` |
| `n < x`, `n == x` with a float | exact, as today (`compare_exact`), extended to big integers: `10**400 < 1e308` is false and `10**400 == inf` is false |
| `a // b`, `a % b`, `divmod` | floor rule; `ZeroDivisionError: division by zero` (CPython 3.14's text for all three) |
| `a << n`, `a >> n` | `ValueError: negative shift count`; `a << n` whose result cannot exist is the memory rule of 4.3 (I1 probes CPython's own `OverflowError: too many digits in integer`, raised for `1 << 2**70`) |
| `a ** n`, `pow(a, n, m)` | `n >= 0`: exact; `pow` with a modulus: `ValueError: pow() 3rd argument cannot be 0`; a negative exponent with a modulus is the modular inverse (3.8 and later) or `ValueError: base is not invertible for the given modulus` |
| an index, a repeat count, a slice bound, `range()`'s arguments, `chr()` | a big integer where CPython wants a machine size: `IndexError: cannot fit 'int' into an index-sized integer` for `xs[n]`, `OverflowError` of the same text for `[0] * n` and `"a" * n`; a slice bound is clamped (`"abc"[:2**70]` is `"abc"`); `chr(2**70)` is `ValueError: chr() arg not in range(0x110000)`; `range(2**70)` iterates |

**The limit is not configurable.** `sys.set_int_max_str_digits` is not in the subset, so the
limit is always 4300 (CPython's default, which 3.1 names as the reference configuration).

**How an operation that raises reports**: by the pending exception. Every function of
`bigint.hpp` that can raise is marked `SNAKEHEAD_RAISES`, makes the exception object, leaves it
pending and returns a value nobody reads (a zero word); generated code tests after it, as
after any operation that can raise (question 1; one such operation per C++ statement,
question 6). Which integer operations can raise: `//`, `%`, `divmod` (`ZeroDivisionError`),
the shifts (`ValueError`; the memory rule), `pow` with a modulus, `**` (the memory rule; a
negative exponent is a float by type, 3.1), the conversions of the table, an index or count
too big, a store into a fixed-width type (`OverflowError`). **`+`, `-`, `*`, the bit
operations, unary minus, `abs` and the comparisons cannot raise an exception**: their one way
to fail is the heap running out while a big integer is made, which is the fatal error (4.4), a
`longjmp` from inside the allocation, not a pending exception. So they stay operators with no
test after them, and the expression `a * b + c` stays one C++ expression. A proven operation
on machine integers raises nothing except by a zero divisor, a negative shift, or its store.

## 6. The host boundary

A host function's `int` parameters and results and a host class's integer fields are machine
integers of a declared width (3.3). The stub declares it: `def scale(n: i32) -> i64`. A
stub's plain `int` crosses as 64 bits (below). As built, a host result declared `-> int` (19 of them in
the stubs under `tests/hosts`) has no range by the rules, so the call itself is an allocation site that
`@noalloc` rejects.

- **Into the host:** the call's argument is converted where the call stands, after all the
  arguments are evaluated and before the host function is entered, in parameter order: an
  argument held as a machine integer by its range test (none, when the range fits the width);
  a tagged one by its tag and then the range. Outside the width, big integer or not:
  `OverflowError`, pending, with this call's traceback entry. It is one of the
  ordered checks ([exceptions.md](exceptions.md), question 6).
- **Out of the host:** a result or a field read has the type's range (2.2) and no check. A
  `u64` above 2**63 - 1 is that integer (4.3's row 4).
- **The message** cannot be "the one the desktop CPython binding gives" as 3.3 words it,
  because the binding gives several: its hand-written C++ converts with `PyLong_AsLong` (11
  of its 29 `PyLong_As...` calls; `Python int too large to convert to C long`, and a C `long`
  is 32 bits on Windows and 64 on Linux), `PyLong_AsLongLong` (`int too big to convert`),
  `PyLong_AsSsize_t` and the `"i"`, `"n"`, `"K"` formats of `PyArg_ParseTuple`, each with its
  own text and width. Settled with C9b and accepted: a host's plain `int` crosses as
  `std::int64_t` alone (a narrower host type is a fixed-width type in the stub, which script
  code converts itself, with `i32()` and the like), so there is one width and one text, the
  64-bit one's: `OverflowError: int too big to convert` (`PyLong_AsLongLong`'s), on every
  target.
- **A callback into script code** (a virtual a script overrides, an entry) passes machine
  integers the other way. Built for a virtual method (C9b): the stub spells a virtual's
  `std::int64_t` as `i64` (`snakehead stubgen`), so the override's C++ signature is the
  host's, and an override keeps its base's signature (it declares `i64` too, and converts
  with `int()` where it wants a plain `int`; `tests/hosts/tables`). The encoding the first
  version of this note gave, a plain `int` parameter taking an `i64` argument, would make the
  override's signature differ from its base's, which no override may; not built.

## 7. Eager freeing

**Built, on by default** (`-X no-eager-free` turns it off): the rule below, in
`compiler/ocaml/src/lower/eager.ml`, the lowering's uses of it, the runtime's helpers in `int.hpp`
(`drop`, `replace`, `own::add` and the others), building in place (`bigint::add_into`,
`sub_into`, `mul_into`) and the collector's entry `snakehead::gc::release` (I5). It runs the
examples the three reviewed versions failed on (`tests/cases/int_eager.py`, and in jobs
`tests/cases/int_eager_jobs.py`, against CPython, also with freed cells filled with a
pattern), and it removes the heap growth of the loop it is for. The earlier versions, their
holes and the review's measurement follow the rule, since the rule is shaped by them.

**The rule as built.** Two kinds of value, and nothing else, are given back:

- **An owned temporary**: the result of an int operation (`+ - * // % ** << >> & | ^` or
  unary `-`; none keeps an operand or returns an operand's own cell: `bigint.cpp`'s functions
  all end in `make` or a small word, and `int.hpp`'s fast paths return small words only),
  standing directly as an operand of `+ - * & | ^`, unary `-`, `//` or `%`. That operation is
  `snakehead::own::add<M>(a, b)` (and `sub`, `mul`, `and_`, `or_`, `xor_`, `neg`, and
  `floordiv` and `mod` in both the form that can raise and the value form), M naming the owned
  operands; it gives them back once its result is made, and `//` and `%` where they raised
  too (nothing reads a temporary again, and the result is then untouched). A comparison, an
  index key, a call's argument, `divmod`, `**` and the shifts own nothing (their operands are
  the collector's).
- **The old value of an exclusive local**, given back where the local is assigned again,
  after the new value is stored (`snakehead::replace(v, x)`; `v = v op x` and `v op= x` with
  `op` one of `+ - * & | ^` are `v = own::op<1 or 3>(v, x)`; `v //= x`, `%=`, `**=`, `<<=`
  and `>>=` keep the old value, store the new one and then `drop` the old, which a failure
  in between leaves in `v`). A local is exclusive when it is a tagged `int` local of an
  ordinary function (not a generator, not read by a closure, not boxed, not a parameter or a
  module variable, not a `range()` counter), every definition is `=` of an owned
  temporary's kind of expression or of a literal (a small word, or a constant outside the
  heap, which `release` leaves alone), `v op= x` of an int operation, or a move from an
  exclusive local (below), and every read is an operand of an int operation (or of `/`, or of
  one whose result is a float), of a comparison or of a truth test (an `if` or `while`
  condition), the source of a move, or `return v` in a function with no `finally` and no
  `with`.

**Moves.** `v = w`, where no path reads `w` again before `w` is assigned anew, moves `w`'s
value into `v`: the assignment, then `w = snakehead::Int()`, the small word 0, so that `w`'s
next assignment gives back nothing. The value is then `v`'s alone, as if an operation had made
it, so `v` may be exclusive where `w` is (fixed point: a target whose source is not exclusive
is not). Whether `w` is read again is a liveness pass over the function's structured
statements (`Eager.liveness`: backwards through each block, loops to a fixed point, `break`
and `continue` to the loop's exit and head); a function with a `try` or a `with` has no moves,
since a handler or a clean-up could read `w` after the move, where it is 0. So
`t = a + b; a = b; b = t`, the loop of Fibonacci numbers, gives back every old value.

**Parallel assignments.** `a, b = b, a + b` of int locals, each item a new integer (as an
assignment's) or another target's value: every item is evaluated first, then each target
stored, and a target's old value is given back unless an item moves it to another target
(`Eager.parallels`; the old `b` goes to `a`, the old `a` back). The targets are exclusive
together or not at all (one that a list also holds makes none of them so). An item that
raises leaves every target as it was (`tests/cases/int_eager.py`: rotations, a swap, a
literal item, a raising one, a target held elsewhere; the corpus with `--poison-freed`).

**Declared in a loop.** An exclusive local that an assignment in a loop's body declares (it is
used only after that assignment, in each round) is declared before the innermost loop instead
(`Eager.hoist`, `Cpp_shape.Before`), so that each round's assignment is `replace` and gives
back the last round's value; a C++ declaration in the body would make a fresh variable each
round and drop the earlier value untouched. Its value after the loop stays until the function
ends.

**Building in place.** Where the first operand of `own::add`, `sub` or `mul` is owned and
big, the result is written into its cell when the cell has the capacity and is of the current
heap (`bigint::add_into`: the result is computed into a separate buffer first, so an operand
that is the same cell, `s = s + s`, is read whole); the result is then the operand's own word,
which `drop` keeps. So `s = s + p * i` in a loop takes no cell at all once `s`'s cell is
large enough: the product's cell is the only one taken and it is given back.
A result under half of the cell's room is copied to a cell of its own size instead, there and
where a sum was written in a new cell: a list of small differences of large ints would hold
every operand-sized cell otherwise (20,000 of `(b + i) - c` at 3,170 digits: 261 MB, now 13 MB).
The cost is where a local goes up and down by much more than what stays in it (`x + big`, then
`x - big`, at 317 digits): 13% more instructions.

Nothing is given back at a `return`, nor where the local is declared (a fresh C++ variable
holds nothing), nor for a value whose word is the result's own (`drop(old, now)` compares the
words). `release` gives a small cell (2048 bytes or less) of the current heap back to its size
class's free list, its bits in the page cleared and the pacing count lowered (never below
what the last step or the last mark's end recorded); a large object's cell goes straight back
to the blocks (a medium cell, up to 15,984 bytes, to its class's free list, which the next
large object of that class takes; a run's pages to the range), out of the large-object table,
and not to the spares, which only a sweep trims: a program that never collects (8.1) would
keep every one past their cap. A promoted page, a cell of another heap or of none, and every
cell while a mark or a sweep is under way, are left to the collector. The caller's whole promise is that nothing reads the object again; giving back
is never needed for correctness.

**What still has the address.** The program does not read a value given back, but the collector may
meet its address: in the slot of the function's frame that held an operand across a call (`tmp` of
`a * a * f(a) * f(a)`), in a copy's slot, in a generator's field, each until it is written again. By then the cell may
hold an object with a vtable, whose header is not at the cell's start, or its page may be laid out for cells of another
size, the address in the middle of an object. So an `int`'s reference is marked by its type
(`Tracer::mark_as`): only where the address is the start of an allocated cell whose header says a big
integer. What passes is a big integer, the old one's or another, which a mark may keep. This is why
the slots need not be emptied, and why only a value whose slot says `int` may be given back this way (a `str` that
grows in place has no second slot: every read that could make one ends its growing, `own::share`).
`released_int_slots.py`, `released_int_shapes.py`.

**The holes of the earlier versions, closed by narrowing:**

- *The free at a `return` before the clean-up* (`try: return x` / `finally: x = x + 1`): no
  free happens at a `return`; and a local read by `return` is exclusive only in a function
  with no `finally` and no `with`, so no clean-up can give back the returned value by
  assigning the local. Both functions are in `int_eager.py`.
- *A temporary with two uses* (`0 < a * b < 10`, `d[a * b] += 1`, `divmod`): only an operand
  of `+ - * & | ^` or unary `-` is owned; the middle of a chain, an index key and a call's
  argument are not, so each is the collector's.
- *The accumulator from a literal* (`s = 0`): a literal is a definition like an operation's
  result (releasing a small word or a constant does nothing), so `s` is exclusive.
- *The unassigned slot*: a declared `snakehead::Int` holds the word 0 (its member's default,
  `w_ = 0`), on every path and for a fresh variable in each iteration of a loop; `drop` of 0
  does nothing.

**Threads.** A job runs on a heap of its own and a thread allocates in a region of its own (S1, T1), and `release`
acts only on a cell of the calling thread's current heap (`gc::contains`), so a big integer
made by another thread, or promoted to the shared heap, is never given back by this one; a
job's arguments and its result cross heaps by copy (`send`, which copies a big integer's
digits into the receiving heap: before this, a job's big result pointed into the job's freed
heap, which `int_eager_jobs.py` found). With the collector as it is, the rule is complete.

**What it does not free** (each the collector's, which is correct): a local that is printed,
passed to a function, stored or indexed with; a temporary operand of `**` or a shift; a value
copied between locals where the source is read again, or in a function with a `try` or a
`with`; anything in a generator; anything during a mark or a sweep.

**What was measured** (release profile, clang 18, on a shared machine; peak resident memory of
the whole process, and processor time, least and median of seven runs; the loop of 4 million
steps that adds a product of a 64-digit big integer and the counter to a running total, run
twice (`s = s + p * (i + 1)` and `s += p * (i + 1); s -= p`), then `3000!`):

| | peak memory | time (least / median) |
|---|---|---|
| `-X no-eager-free` | 510.6 MB | 0.82 / 0.94 s |
| eager freeing, building in place | 12.5 MB | 0.61 / 0.66 s |
| CPython 3.14 | 13.0 MB | 0.47 / 0.52 s |

Every product and every old total is given back (the total is built in its own cell), so the
heap does not grow inside the call, where the collector cannot run (8.1's difference), and it
is a quarter faster than leaving them to the collector. (CPython's lead is its arithmetic, not
its memory.) The prototype without building in place measured 13.0 MB, and 0.88 / 1.15 s
against 1.10 / 1.23 s on a busier machine.

Five programs of big-integer arithmetic, before and after the moves, the declarations hoisted
out of loops, `//` and `%` of owned operands, large objects given back, and sums, differences
and `&` with a small int computed without a `std::vector` (release profile, clang 18, Linux
x86-64; least of three runs, peak resident memory of the process):

| | before | after | CPython 3.14 |
|---|---|---|---|
| `3000!` twenty times (`r *= i`) | 0.050 s, 48 MB | 0.029 s, 12 MB | 0.037 s, 12 MB |
| Fibonacci to 20,000, thirty times (`t = a + b; a = b; b = t`) | 0.420 s, 627 MB | 0.162 s, 12 MB | 0.144 s, 12 MB |
| 2,000 digits of pi (the spigot: `*`, `+`, `//` on growing integers) | 0.198 s, 196 MB | 0.116 s, 12 MB | 0.117 s, 12 MB |
| `y = x + i; total += y & 255`, `x` of 71 bits, 3 million times | 0.275 s, 97 MB | 0.069 s, 12 MB | 0.127 s, 12 MB |
| `len(str(7 ** n))`, 200 times | 0.025 s, 12 MB | 0.021 s, 12 MB | 0.027 s, 12 MB |

Before, the time of the first four was mostly the kernel's (page faults of a heap that grew
by every value, since a program that does not return to depth 0 never collects); counted in
instructions (callgrind), Fibonacci's arithmetic was CPython's within 2%. What is left of the
difference in Fibonacci is the copy of each sum from its buffer into its cell.

**With threads on a shared heap** (0.3), `release` still needs no synchronisation: it gives back only a cell of
the thread's own region that was never promoted, and nothing while a mark or a sweep is under way.
Nothing of the rule changed: which values nothing holds is decided
when compiling.

**Before the prototype.** Three versions of this section each gave a rule, and three rounds
of review each found a program on which it freed a value that was still held, or freed
nothing where it mattered. What follows is that record.

**What asks** (3.3): a big integer that escape analysis shows is kept nowhere (an
intermediate result, the old value of a local that is overwritten) is freed at once; and it
already lists the limit as a difference (8.1): the collector does not run inside a call, so a
long calculation whose big integers are stored and dropped can exhaust the heap where
CPython would not.

**The rule as far as it got before the prototype** (the third version's): each value has one owner, decided when
compiling. A temporary (the result of an operation that makes a new integer, standing
directly as an operand of another such operation, a comparison or a conversion that keeps
nothing) is owned by the operation that takes it. An *exclusive* local (tagged, in an
ordinary function, not shared with a closure, every definition an operation's result, every
use a consuming one or a `return`) owns its value, which is freed at the local's next
definition and where the function returns; a statement that is exactly `v = v op e` may
build the result in `v`'s cell. Each operation is told by a constant which operands it owns,
read on its slow path only. Four interface rules for the library: a function never returns
an operand's own cell unless it owns it; two owned operands may be one cell; an operation
that raises has consumed nothing; the object carries its allocated size, which is what
`release` is given.

**What was wrong with it** (closed by the prototype's narrowing, above, except the last item):

- **The free at a `return` is placed before the clean-up.** `try: return 0` / `finally: x =
  x + 1; print(x)`: `x` is dropped at the `return`, then the `finally` builds in place in the
  cell just dropped. The free belongs where control leaves the function, after every
  `finally` and `__exit__`; and "at a `return`" must mean after its result is evaluated
  (`return v + w`).
- **A temporary can have two uses.** The middle operand of a chained comparison (`0 < a * b
  < 10`) is read twice, so "owned by the one operation that takes it" frees it once too
  often or leaves it undefined; the key of `d[a * b] += 1` (a read and a store of one value)
  is not covered by either list. `divmod`'s result is a tuple, and its two integers are not
  owned by anything.
- **It does not free in the loop it is for.** An accumulator starts from a literal (`s = 0`,
  `f = 1`), which is not an operation's result, so the local is not exclusive and nothing of
  it is freed. Also given up without being said: a definition by a conditional expression, a
  truth test of a local (`if x:`), a local used as `range(x)`.
- **One statement the third version added was not verified:** that an unassigned slot holds
  the word 0 on every path, when a local declared inside a loop's body is a fresh C++
  variable in each iteration. (The other one is verified: a generator's frame is a
  rescanned object, `compiler/ocaml/src/lower/decls.ml`, so the `range()`
  loop's `next()` / `more()` need no barrier there, as section 8 says.)
- **Everything about `release` assumes one mutator thread**: it tests `marking` and then
  frees; it rewrites a page's bitmaps and a size class's free list with no synchronisation;
  it assumes no sweep runs beside it; the pacing count is a plain subtraction of globals.
  More of the note assumes the same, and waits on the collector plan where that changes: no
  stack is scanned, which is why a tagged word in a local, in a `RangeLoop` on the stack or
  inside one of I1's functions needs no root; the `shaded()` of an `int` store is priced at
  today's barrier; and the trace reads a 64-bit word whose write is two stores on a 32-bit
  target, which a concurrent marker could see torn.

**What the review measured** (the micro program and the review's rerun of it; a sum over 4 million
steps, each step a product that is a big integer added to a running big total):

| | allocated per run |
|---|---|
| nothing freed eagerly (C9a without this section) | 206.9 MB |
| both the product and the old total freed by hand at each step (the best any rule could do) | 0 MB |
| **the rule as written**: the product is a temporary and is freed, the total starts from the literal 0 and is not | **111 MB** |

So in the simplest loop the rule halves the growth and does not remove it. In time, a cell of
32 bytes taken and given back costs 4.0 to 6.7 ns natively, against 2.5 to 5.2 ns to take one
and 2.8 to 4.9 ns more for its share of the collection that frees it later: giving back buys
memory, not time. On WebAssembly the loop with nothing freed ran out of memory after 1.4 GB,
with no idle point in between: 8.1's difference at work. What freeing does to the time of
big-integer arithmetic was not measured (the prototype's arithmetic hides it).

**The collector's entry as the review prototyped it** (in a copy of `gc.cpp`): `void
release(void *cell, std::size_t bytes) noexcept`, which also freed large objects. The one
built is `void release(const void *p) noexcept`: the object's size is its cell's (or the
large-object table's), so no size is passed; it frees large objects too, into the blocks.

**What follows for the tasks.** I4 (the compiler's rule: `eager.ml` and the lowering) and I5
(`release`) are built; I1's functions take no `own` argument (the helpers in `int.hpp` wrap
them), and building in place uses the capacity field through `add_into`, `sub_into` and
`mul_into`.

### Large texts

A `str` or a `bytes` of 2 KiB or more that an expression makes and that stands as an argument of a
built-in is given back once that is done with it: `len(s.encode())`, `s.encode().decode()`
(`Eager.fresh_text`, `Eager.spends`, `snakehead::own::spent`). Only an unnamed temporary, and only
where both functions are on two closed lists: those whose result is an object of its own
(`encode` and `decode` of the codecs known when compiling), and those that neither keep nor give
their argument (the same and `len`). With an exception pending nothing is given back, so that
an error may hold its argument. Each such text was memory not in the cache yet: an
`encode` and a `decode` of 11 KB took 2170 ns, and 530 now (CPython: 1260). Other built-ins are
added to the lists only when read for this. `-X no-eager-free` turns it off with the rest;
`tests/modules/spent_texts`.

## 8. The cost where no range is proven

The numbers are in "What was measured". Against today's `Int` with its comparison overloads
repaired (the like-for-like baseline), for the state after C9a (everything tagged but
`range()` counters):

- **Programs with no integer work in their loops stay under 8%**: aobench is -7% to +1%,
  with no integer operation in its loops, so 5% to 7% is the spread of the method; that is
  not a claim that it is free.
- **Code whose hot statements are integer arithmetic on plain `int`s is 1.3 to 1.7 times
  slower**: `ints` +37% to +65% in total with the loop below, and the game-shaped loop `game` +33%
  to
  +58% (2.1 to 3.5 ns more per object per frame natively, on 5.5 to 7.7; 0.02 to 0.04 ms a
  frame for 10,000 objects). `game`
  is the evidence for game scripts, and it is not "near the corpus": objects with plain `int`
  fields and a method per object per frame are exactly what the tag costs most (`units`, the
  same shape with nothing else in it: +63% to +377%, of which most is a method that is no
  longer inlined).
- **Where it comes from**: two more branches per operation (the tag test and the overflow
  flag; today's code has the flag alone), the tag test repeated for each use of a value
  because the slow path's result joins the fast path's, and more code per operation: the
  programs' own code is 19% to 44% larger, which is what pushes small methods over the C++
  compiler's inlining limit. On WebAssembly a checked multiply that the C++ compiler can no
  longer prove safe is a library call (lcg: 9 times slower).

**The `range()` loop when the bound has no range.** The counter of `for i in range(a, b, s)`
can stay a machine integer although `i` has no range by the rules. The design, which 3.3
neither asks for nor forbids:

```cpp
snakehead::RangeLoop r(a, b, s);      // reads the bounds once: one test of each tag
snakehead::Int i;
while (r.next(i)) {               // the body is written once
    ...
}

SNAKEHEAD_INLINE bool RangeLoop::next(Int& i)
{
    if (cur < stop) [[likely]] {  // both machine integers; s > 0 shown
        i = Int::small(cur);      // a shift: cur is inside the small range
        cur += step;
        return true;
    }
    return more(i);               // cold, not inlined
}
```

`stop` is the loop's stop cut to the small range, and when the start is not small it is set
so that the fast test fails at once. `more()` ends the loop when the true stop is reached;
otherwise (a bound that is a big integer, or the counter leaving the small range) it makes
the next value with big-integer arithmetic and hands it to the same body. So there is one
body, no second copy and nothing out of line but `more()`; `range(2**70, 2**70 + 3)` runs
three times through `more()`. **The body gets `i` as a tagged word**: by the rules it has no
range, so what the body does with it (an index, `i * j`) is tagged.

What the first two versions left out:

- **The bounds are read once and kept.** `range(a, b)` evaluates its arguments once, so the
  loop holds copies of the two words (and of a big current value on the cold path); the loop
  itself keeps them alive, whatever the body assigns.
- **In a generator or a coroutine the `RangeLoop` is part of the frame**, a heap object: its
  words are traced with the frame. A frame is a rescanned type (traced again at the end of
  each mark), so a write to them by `next()` or `more()` needs no barrier; a counter shared
  with a closure is a store into a cell and takes `shaded()`, like any `int` store.
- **The step is a constant** in today's HIR (`ForRange`), so its sign selects the loop's form
  when compiling. If a variable step enters the subset, `next()` gains one branch on the
  sign, and a zero step raises `ValueError: range() arg 3 must not be zero` where the loop is
  set up, tested before the first iteration like any operation that can raise.

**Measured** (`mk_rloop.py`: the designed fast path, the bound read once and the body's `i`
made by a shift; `more()` does not exist). `ints` against the repaired runtime, one session on
a busier machine than the first (absolute times 20% to 40% higher; rows compare inside it):

| | clang 18 (Windows) | MSVC | clang 18 (Linux) | g++ 13 | wasm |
|---|---|---|---|---|---|
| tagged, the body's counter a machine integer (the first version's "tagged" row) | +47% | +60% | +41% | +37% | +46% |
| **tagged, the designed loop** | **+65%** | **+50%** | **+56%** | **+37%** | **+44%** |
| tagged, the counter tagged too | +69% | +88% | +67% | +49% | +65% |
| matmul alone, the three forms | +83 / +197 / +247% | +51 / +62 / +169% | +42 / +204 / +242% | +49 / +87 / +132% | +20 / +25 / +65% |

**So C9a's cost on `ints` is the middle row, +37% to +65% natively, not the first version's +43% to
+51%.** That figure was the cost of a loop whose body keeps a machine counter, which the
design does not give: a machine `i` in the body needs either a range for `i` (the bound is
an `i32`, or the function tests it: `if n > LIMIT: return`), or a second copy of the body
for the cold path, which a later optimisation may make and which is not
designed here. Where the counter indexes lists (matmul) the designed loop is close to the
fully tagged one; where it is only a counter it is close to the machine one.

**What takes the cost back**, in the order of what it costs to build:

1. **The range rules as they are.** About half of the static integer operations of the corpus
   and the tests are proven, and a proven operation is faster than today's, having no check
   at all (`sum_squares` in machine integers takes 33% to 71% of the checked form's time). But
   the operations that are proven are not the ones this cost is about: fields and parameters
   of plain `int` are never proven.
2. **The program states widths**, and C9b uses them. `game` with its five fields declared
   `i32`, compiled by today's compiler against the repaired runtime, is +3% to +15% against
   the plain-`int` version on the same runtime (a checked store per update, which today's
   lowering does not inline); that is close to what C9b would emit. **Without C9b, declaring
   widths does not help**: the same program on the tagged runtime, with today's lowering, is
   +16% to +58%, because the arithmetic between the read and the store still goes through the
   word. For a value carried round a `while`, declared `i64`: -47% to +25% against today's
   checked code (collatz, hand-written).
3. **Later, in the code generator alone**: one tag test per expression instead of per
   operation, and a 32-bit test before a multiply on WebAssembly. Neither built.

**Not the expected case, and no claim about what is.** `ints` is the worst case by
construction (every hot statement is integer arithmetic on plain `int`s, with bounds that are
parameters, so the rules prove 22% of its operations and none of its loop counters). aobench
is the best case: no integer work. Which of the two a game script is nearer to
depends on how much of a frame is integer bookkeeping on fields; `game`, written to look like
one, is nearer `ints`. No game script exists to measure, and this note does not predict one.
What can be said: after C9a and before C9b a script pays for every operation on a plain `int`
field; after C9b it pays where fields are left plain, and a claimed function may not leave
them plain at all.
## 9. What a program pays by default

Measured on five loads a C++ host drives frame by frame (`bench/host_frames`: draws of a linear
congruential generator, entities with int and float fields, a tile map in lists, object churn, a
pool), clang 18, release, module form. The core of most is
`self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF; return self.state % n`, whose product leaves the small
range and is masked back at once. 0.2 as it stood ran 1.3 to 3.6 times 0.1's instructions a frame;
the figures now are at the end of the section.

- **Low bits** (`Lexpr.low_mask`, `llow`). `E & m` with a constant `m` from 0 to 2**64 - 1, and `E % 2**k`, which is
  `E & (2**k - 1)` for a negative `E` too, need only the low 64 bits of `E`; so does a conversion to a
  fixed width (`u32(E)`). They are computed as a `std::uint64_t` that wraps. *Why it is exact*: the map
  from an integer to its residue modulo 2**64 (its low 64 bits in two's complement) keeps `+`, `-`,
  `*`, negation, `~`, `&`, `|`, `^` and `<<` by a constant: the residue of the result is the operation on the
  residues, as addition and multiplication are defined modulo 2**64 and each result bit of a bitwise
  operation comes from the operands' bits of the same place. `m` has no bit from the 64th on, so `E & m` reads the
  residue alone. Nothing is asked of the operands' size: a small one gives its own bits, a big one's are
  read out of line (`Int::low_bits`). `>>`, `//` and `%` need the bits above and are not passed through:
  such an operand is computed whole, then its low bits read. The result, in `[0, m]`, is a machine integer
  where `m` is below 2**63. Under `-X assert-ranges` nothing is computed so. What the claims and
  `--report=effects` say does not change: section 2's rules are the language's, this is the code
  generator's. (Before, `u8(x)` of an `x` past 64 bits raised OverflowError instead of wrapping.)
- **Slow paths out of line, one call each.** Link-time optimisation had put `from_i64`, an allocation and
  its digits into every loop that makes an int of a machine integer. Every function of the library behind an
  `Int` is now cold and never inlined, and takes the words themselves, so that no value needs an address.
  A comparison's slow path is one call, not two; an owned operand's (`snakehead::own`, section 7) is `detail::own_op`,
  where the fast path used to test each intermediate again for one to give back.
- **Values known to be small** go into an `Int` with no test (`snakehead::small`, `Lexpr.int_value`, by section 2's
  ranges), comparisons with one compare words, `len()` is always one, and the write barrier tests a value for
  smallness before it asks for a mark. A list takes a machine integer as an index as it is. `// 2**k` is a shift.
- **Small functions are inlined** (`compiler/ocaml/src/semantic/small.ml`, `SNK_SMALL`): the C++ compiler's inliner counts the
  slow paths, which nearly never run, and refused `below` (285 against a limit of 225) and a tile's `at` (510) for
  them. A function of at most 48 expressions and statements, those of the small functions it calls counted in it,
  with no loop, guard or recursion, is marked always inline in an optimised build with clang (not on
  WebAssembly, whose tracebacks read the engine's stack of functions). The programs
  came out smaller than before all the same.
- **Tried and left out: clang's `preserve_most`** on the slow paths, which would keep the hot code's
  registers. It was worth 2% of the instructions at most, and clang 18.1.3 miscompiles it (x86-64, from `-O1`): 9 of 10 random
  programs gave wrong results (`tests/int_fuzz_test.py --release`). A function that saves no register but makes a
  call pads the stack with a `push`, and undoes it with `pop %rcx`, the shortest way to drop 8 bytes, as if `rcx`
  were free: under `preserve_most` it is the caller's. Here `floordiv`, which only calls `divmod`, lost `a` of
  `(a * 12345) & (a // k)`. Reduced (right at `-O0`; from `-O1` it prints what the stack held, not 10):

  ```cpp
  __attribute__((preserve_most, noinline)) long f(long a, long b) { __asm__ volatile(""); return a + b; }
  __attribute__((preserve_most, noinline)) long g(long a, long b) { long r = f(a, b); __asm__ volatile(""); return r; }
  __attribute__((noinline)) long caller(long a, long b, long c, long d) { return g(a, b) + d; }   // d is in rcx
  int main() { printf("%ld (10 expected)\n", caller(1, 2, 3, 7)); }
  ```

- **A constant added** (`n += 1`): the sum's own low bit is asked, not the operand's (`detail::small_add`,
  `small_sub`). With a small word as the other operand both say the same, so the C++ compiler need not keep the operand
  and the overflow flag beside the sum: 5 instructions fewer on a field.
- **A field counted and tested** (`b.life -= 1`, then `if b.life <= 0 or ...`) is one operation,
  `snakehead::shadow::update_test` (`compiler/ocaml/src/lower/fuse.ml`), with one slow path, which holds the safe point for a big
  result too (docs/memory.md). As two statements the test asks again whether the value is small, since the paths of the update
  have met before it: 6 instructions of the 15. The update stays a statement at its own line.
- **Ranges of fields over the whole program** (`self.state` is always 0 to 2**31 - 1): judged here and not built, as a field would have stayed a
  word. Built since for 0.4, with the field a machine integer: [program-ranges.md](program-ranges.md), "Fields, as built". Parameters
  and results have none yet.
- **Judged and not built: one test for a whole expression**, its slow path computing it again. Each operation's tag test
  and overflow test are two predicted branches; what cost was the code behind them.

**Tested** by `tests/cases/int_low_bits.py` and by random programs against CPython (`tests/int_fuzz_test.py`: values around
0, 2**31, 2**32, 2**61 to 2**64 and 2**90, in both profiles).

Instructions a frame (valgrind; `bench/host_frames/speed.py`) and the median frame's time, both as ratios to 0.1
(37f125d0), clang 18, a shared 4-CPU Linux machine. The times of the two "now" columns are medians over positions of the stack
(`speed.py --time`): where it starts, which the environment's length moves, changes a loop's time by a quarter, 0.1's too. Those
of the other two are the best of 7 runs at one position:

| load | before (instructions, time) | now | now, no frames or safe points | before, `--int=native`, no frames |
|---|---|---|---|---|
| lcg | 3.57, 3.56 | 1.35, 1.16 | 1.27, 1.11 | 1.00, 1.00 |
| entities | 2.80, 2.30 | 1.20, 1.10 | 1.60, 1.07 | 1.47, 1.04 |
| tiles | 2.59, 1.99 | 1.07, 0.98 | 1.02, 0.94 | 1.00, 0.97 |
| churn | 1.22, 1.15 | 1.08, 0.96 | 1.07, 0.98 | 0.99, 1.05 |
| pool (a frame of 4 us) | 2.10, 1.43 | 1.27, 1.18 | 1.36, 1.39 | 1.00, 0.89 |

The programs' text is 2 to 4% smaller than before, and they compile in the same time. `pool`'s loop adds two floats and counts an
int field down, 22 instructions in all, and showed what a step costs: 14 more at first (1.62), of which 8 were the int's (its
tag, tested again after the operation, and an overflow flag kept in a register) and 6 the safe point's and the slot's. Without
frames it counts more than with them, as a field counted and tested is joined only where the lowering marks int operators, which
it does for the frames. (`entities` without
frames counts more than with them: the C++ compiler then leaves three methods out of line that it inlines
otherwise, being at its limit either way, as in the last column.) Nothing else 0.2 added showed: with ints of 64 bits and no
frames, the field stores, list reads and calls of these loads count what 0.1's do, but for that inlining.

## What each task takes

The tasks the work was cut into, all done: two small ones in front (I0, I3), one that
waited (I5),
C9 cut in two, and I4 reduced; "The split" below says what moved and why.

- **I0, new: the comparison overloads of today's `Int`** (S; a bug fix, which deserves an
  issue of its own). In the runtime of the time, `x == 0`, `x != 1` and the bound test of every `for i in
  range(n)` (`i < n`, a `std::int64_t` against an `Int`) compile to the `(Int, double)`
  overloads and `compare_exact`, because an `int` or `std::int64_t` converts to `double` by a
  standard conversion and to `Int` only by a user-defined one. **It gave wrong results**,
  not only slow ones: `n == 9007199254740993` was true for `n = 2**53` (CPython:
  false), and a `range()` loop that counts `i < n` near 2**53 counted one too many (the
  review of this note ran both). Twenty-four one-line overloads (six comparisons, `int` and
  `std::int64_t`, either side) repair it and make `ints` 14% to 29% faster in total. `Int` is
  in `core.hpp` today and in `int.hpp` once A0 is merged; A0 moves text without editing it,
  so I0 does not wait: it edits whichever file holds the class when it starts, and the one of
  A0 and I0 that lands second rebases a move. Every number of this note that says "repaired"
  has these overloads.
- **I3, new: exact integers for the compiler** (S; one new file, `compiler/ocaml/src/syntax/bigint.ml`, and
  its tests; nothing else; can start now). Sign and magnitude; add, subtract, multiply,
  floor-divide, compare, shifts, powers, decimal text in and out. I2 needs it for bounds (128
  bits, and their 256-bit products), C9a for literals and constant folding.
  **Built**: ours (no new opam dependency: the module needs the
  standard library alone), limbs of 30 bits; besides the
  list above it has Python's bit operations on negative values, `hex`/`oct`/`bin` text, the
  literals with their prefixes and underscores, the nearest float (ties to even) and the
  int64 views, exact and wrapped. Division is Knuth's algorithm D. Tested against CPython by
  `compiler/ocaml/tests/bigint` (cases written by its `gen_cases.py`, and division checked by
  `q * b + r` over divisors made to hit the rare correction step).
- **I5, new: the collector's entry** (S; `gc/gc.hpp`, `gc.cpp` and the collector's
  tests). **Built** (section 7): `snakehead::gc::release(p)` gives a small cell
  back (`tests/runtime/int_release.cpp`). A task of its own, so that I4 stays out of `gc/`,
  where G1 works; the collector plan decides what it becomes with several mutator threads.
- **I1** (`bigint.hpp`, `bigint.cpp`, their unit tests; parallel with everything). It defines the word's layout as constants (section 1), so that it can be tested
  before `Int` changes: its functions take and return `std::int64_t` words. One function per
  operation of section 5 (`add`, `sub`, `mul`, `floordiv`, `mod`, `divmod`, `pow`, `pow_mod`,
  `lshift`, `rshift`, `and_`, `or_`, `xor_`, `neg`, `abs`, `compare` with a word and with a
  double, `hash`, `to_double`, `truediv`, `from_double`, `to_str` with a base, `parse`,
  `bit_length`, `from_i128`, `to_i64` and `to_i128` saying whether it fits, `as_index`), each
  one written **without an `own` argument**: eager freeing (section 7) was an open design then,
  and wraps these functions in `int.hpp` now. Every big integer I1 makes is the collector's. The object: header,
  capacity, signed limb count, limbs; the limb width is I1's to choose and measure. The
  functions that can raise are marked `SNAKEHEAD_RAISES`: written returning form if E1
  is merged when I1 starts; otherwise with today's `fault()`, and then `bigint.cpp` joins the
  list of conversion task R1. The 4300 digits bound the decimal conversions, so the
  quadratic algorithms are enough there; multiplication and division are not bounded. Tested
  against CPython 3.14 with generated cases: bools, the boundaries of the small range, the
  results that equal an operand (`a + 0`, `a * 1`, `abs`, `a << 0`: a new object each time).
  **Built** (`runtime/include/snakehead/bigint.hpp`, `runtime/src/bigint.cpp`; tested by
  `tests/runtime/int_big.cpp` against 27,453 results CPython wrote, `int_big_cases.py`). The
  algorithms are CPython 3.14's `longobject.c`, ported to C++ (THIRD-PARTY-NOTICES lists
  them): 30-bit digits, Karatsuba above 70 digits, Knuth's division, CPython's hash, correctly
  rounded `float()` and `/`, the 4300-digit checks with CPython's texts, `pow` with a
  modulus and the inverse. The object is `bigint::Big`: the collector's header, `capacity`, a
  signed digit count, the digits; the functions take and return words (`std::int64_t`), and
  the ones that raise use the returning form (E1 was merged). Not in it: `from_i128` and
  `to_i128` (they wait for C9b's `snakehead::i128`), `own` (section 7), interrupt checks
  inside long operations (CPython's SIGCHECK), CPython's sub-quadratic decimal conversion
  (the 4300 digits bound it) and its windowed `pow`; the string syntax (sign, prefix,
  underscores, spaces) stays the callers' (`str.cpp`), which hand `from_digits` the digits. A
  result is computed into a `std::vector` and then copied into its `Big`, except a sum or a
  difference of operands under 64 digits (a buffer on the stack) and `&` of a big int with a
  small one not negative (its low bits); measured in section 7 on five programs.
- **I2** (`ranges.ml`, `snakehead check --report=ranges`, `compiler/ocaml/src/cli/main.ml` for the flag; after I3): section
  2 as written, with exact bounds. The prototype's `ranges.ml` is its starting point; what it
  lacks: exact integers (it uses doubles), 2.7's "held as a machine integer", the conversion
  sites, and more built-ins if they are added. It offers the compiler
  `Ranges.of_expr` (the range or none, with the reason), `Ranges.held` (64 bits, 128 bits or
  tagged) and `Ranges.conversions` (the sites of 2.7 that may allocate). Tests: the worked
  examples, the three programs of 2.4, and a directory of cases with their expected
  `--report=ranges` output.
  **Built** (`compiler/ocaml/src/semantic/ranges.ml`; `snakehead check --report=ranges`; tested by
  `compiler/ocaml/tests/ranges`, every operation of 2.3 against every pair of values of the ranges
  of [-7, 7] and of ranges missing a bound, exact where 2.3 says the result is, sound for `%`,
  `&`, `|`, `^`, and by `tests/ranges_test.py`, four programs with their expected output: 2.8's
  examples and 2.4's three programs (`examples.py`), facts, locals and operations). The
  prototype was not at hand, so it is written from this section alone; 2.8's ranges come out as
  printed there, except where the note rounds (`area` is `[-2**62 + 2**31, 2**62]`, and the
  example reads `m` through `int(m)`, since an `i32` times an `i32` is an `i32` that wraps).
  What it had to choose, where the section is silent:
  - a lower bound that leaves 128 bits upwards goes missing as `-inf`, an upper one leaving
    downwards as `+inf`: the range has none either way, and a missing bound is then always
    the side it bounds;
  - every local keeps the hull of its definitions even with one bound missing, those the
    rounds leave included (2.5's step 4, added after review: `y = min(n, 100)` is
    `[-inf, 100]`, so `max(y, 0)` is `[0, 100]`); a local that rounds settle still needs
    both bounds of every definition;
  - a cut by facts that leaves nothing (the read cannot run) leaves the range as it was;
    a `range()` loop that cannot run gives its variable its lower bound;
  - the value `--report=ranges` prints for `v += e` is the operation's range within `v`'s own (2.4's
    `s += 1` prints `[1, 10004]`, as the prototype did);
  - an `IntEnum` value that is not a member named has none (2.2 names the member only);
    a module variable (`vglobal`) has none, as a field has; `u64` is `[0, 2**64 - 1]`
    exactly (`Hir.fixed_range` stops at what an `int64_t` holds);
  - one walk of the function serves every component whose dependencies were finished before
    it, which gives the same ranges as one walk per component;
  - in a chain (`a < v < b`) every operand is read under the facts in force before it, not
    under those of the comparisons to its left; facts apply to parameters too (2.8's
    `narrowed` needs them); `--report=ranges` prints every int expression but literals, constants,
    `int()` of a fixed-width value and reads that no fact cuts.
  The review after it found that the statements of a loop's body each started from the facts
  at the loop's head, so a fact one statement's definition dropped still held in the next
  (unsound: `while i < 10: i = i + 5` then read `i` as at most 9); fixed, with a case in
  `tests/ranges/facts.py`.
  Built after it: `ord()`'s range, and the readers: `effects.ml`'s `@noalloc` rule (C9a) and
  the lowering's kinds by `held` (C9b). Its cost is not measured on large programs (the largest
  files of the corpus and `tests/cases` check in about the same time with `--report=ranges`); it
  runs over all of them without failing.
- **C9a, the word** (after I1, **I2**, V1, K5 and the end of track C, which includes
  conversion R1 and R2: `Int`'s operators are then already in the returning form, and
  C9a rewrites them once). C9's files, **plus** `compiler/ocaml/src/hir/hir.ml` (`Int of int64`
  becomes an exact integer), the literal's path through `compiler/ocaml/src/syntax` and `check.ml`
  (constant folding of any size), and `effects.ml`. `check.ml`, `hir.ml` and `effects.ml`
  are the chain's files and C9a is the chain's last task, so it owns them in its turn. What
  it does: `Int` becomes the word, with I1 behind its slow paths; `value()` becomes
  `as_index()` through the runtime; `trace` and `shaded` of an `Int`, and the lowering's
  `shaded()` on `int` stores into the heap; the bool tag in `any.hpp`; the key operations and the
  element trait for the containers; `str`, `repr`, formatting, `hash`, `int()`,
  `float()` through I1; big constants in the program's data (section 1, rule 7); the
  `range()` loop of section 8; `fault_overflow` and its expect tests go; rows 1 to 4 of 4.3's
  table; the debugger views. **And the `@noalloc` rule of 2.7 in `effects.ml`, from I2's
  ranges**: that check has to arrive with C9a, or between C9a and a later task
  `@noalloc` would accept functions that allocate. Everything else in the lowering is
  unchanged: what is not a `range()` counter is tagged. After C9a every program has CPython's
  results; it is the slowest state (the "tagged" rows). Measure the corpus, `ints`, `game`
  and nodes before and after, on the toolchains of this note.
- **C9b, machine integers** (the same files, after C9a): `snakehead::i128` (section 3); the
  lowering's kinds by I2's `held` (`cpp_shape.ml`, `lexpr.ml`: today's `KRaw` becomes two
  widths); operations in the width of their result; the conversions of 2.7; a store into a
  fixed-width type as a range test of the wide value; the host call's conversions (section
  6); `--report=ranges` in the build's header comment. And a build mode for the tests that asserts
  every proven range at run time (`lo <= value <= hi` after each proven operation): the
  soundness test of I2's rules, run over the corpus and the cases.
- **I4, eager freeing in the compiler** (`compiler/ocaml/src/lower/eager.ml`, the lowering).
  **Built** (section 7), with the helpers in `int.hpp` in place of an `own` argument for
  I1's functions, and building in place; `-X no-eager-free` turns it off.

**The split.**

| | Here | Why |
|---|---|---|
| I4 owns `gc/` (give one cell back) | **I5**, a task of its own (not "G0": that name is the collector plan's), which waited for the eager-freeing design (built) | G1 owns those files later; nothing needs the entry before that design exists |
| I4 owns `effects.ml` (the promotion counts as an allocation) | in **C9a** | no window in which `@noalloc` accepts what allocates |
| I1 "nothing else" than its two files | unchanged; written without `own`, keeping the capacity field | nothing in I1 depends on eager freeing |
| C9 after I1, I2, C5 and every other C task | **C9a** (needs I1, I2, I3) then **C9b** | C9a alone makes Snakehead correct; C9b makes it fast and can slip |
| C9's file list | plus `hir.ml`, the literal's path in `compiler/ocaml/src/syntax`, `check.ml`, `effects.ml` | literals and constants of any size; the claim |
| (no task) | **I3** | I2 and C9a both need exact integers; neither should own the other's dependency |
| (no task) | **I0** | a wrong result in the runtime of the time |
| R1 converts `Int`'s raising operators | before C9a (R1 is in track C) | C9a rewrites converted code once; I1's sites join R1's list unless E1 is merged first |

```
done: I0   I3   I1 (without `own`)   I2
C9a after I1, I2, V1, K5 and the end of track C (R1, R2 included)
C9a ─ C9c ─ C9b ─ I4
built (section 7): I5, I4 (the helpers in int.hpp in place of `own` in I1)
```

**Eager freeing came last**, built from a prototype that runs section 7's examples: I5 (the
`release` entry) and I4 (the analysis), with I1 left without an `own` argument (the helpers
in `int.hpp` give operands back around I1's calls, and build in place through the capacity
field). I0, I3, I1, I2, C9a, C9c and C9b depend on none of it, and
`-X no-eager-free` builds without it.

**C9a is larger than L**, by what the reviews added to it (literals and
constants of any size, the claim's rule, the `range()` loop, the debugger views). Cut in two,
both in C9's place in the chain: **C9a** as described but without big literals and constants
(a literal outside 64 bits stays a compile error, as today) and without the debugger views:
the runtime, the trace, the containers' trait, the conversions, the `range()` loop, the
claim's rule. That is the part that must land whole. **C9c** (M, after C9a): `hir.ml`'s exact
literals, constant folding of any size, big constants in the program's data (and on the heap
for reloadable modules), the debugger views. It needs I3; C9a then needs I3 only through I2.

## Turning big integers off

(Now one choice of `--int`, which also has 32 bits: [int-size.md](int-size.md).)

Decided after this note (SPEC.md 3.3): a build option keeps Snakehead 0.1's `int`, 64 bits that
wrap, for a program that wants no tag test and no allocation in its integer arithmetic. Its
name is `--int=native`, and `int = "native"` in `[build]` of the project file. What it means for the
tasks:

- **The runtime** chooses `Int` by a macro (`SNAKEHEAD_INT_BITS`, 0 by default): 0 is the word
  of section 1 with I1 behind its slow paths, 64 or 32 the `Int` of that size. `bigint.hpp` and
  `bigint.cpp` build either way (I1 does not read the macro), so the runtime's sources stay one
  list; with a fixed size nothing calls them. The driver builds the runtime with the program's setting,
  and the build cache keys it, so the two never mix in one program.
- **The compiler** keeps both lowerings: with the option, `int` is lowered as today (no
  `shaded()` on `int` stores, no `range()` loop of section 8, literals limited to 64 bits,
  constants folded wrapped with their warnings), and `effects.ml` does not count an `int`
  operation as an allocation. The range rules (I2) still run for `--report=ranges`, and C9b's machine
  integers are the only form there is.
- **Tests**: the corpus runs both ways; a program whose output differs between them is one
  that overflows 64 bits, and the `cpython-diff` warning of 8.1 item 20 is what says so.
- **Who does it**: C9a, which made the word, added the macro and the flag. The tests whose
  expected output is the wrapped one live in `tests/expect/no_bigint/` (its `snakehead.toml`
  turns the option off); `tests/warnings_test.py` and `tests/runtime_test.py` take a
  `no-bigint` mark in a test's docstring.

## What C9a, C9c and C9b built

- **The word** (section 1) is `snakehead::Int` with `SNAKEHEAD_BIGINT` 1: a small int held
  as twice its value (±2**62), a big one as the address of its `Big` plus one; I1's functions
  behind the slow paths; `hash`, `str`, `format`, `float`, `int()` of text and of a float, and
  `math`'s int functions (`factorial`, `comb`, `perm`, `gcd`, `lcm`, `isqrt`) exact. A `Big`
  is a collector object; `shaded()` guards an `int` store as any reference's, and the
  collector ignores an address outside its heaps, so a constant's `Big` in the program's
  data needs no root.
- **Literals and constants** (C9c): a literal past 64 bits is the HIR's `BigInt`; a
  constant expression is folded exactly (`Types.const_big`, up to a million bits) and written
  into the program's data (`bigint::Constant<N>`, `bigint::constant_int`), as is a `Final` or
  `ClassVar` whose value passes 64 bits. A decimal literal over 4300 digits is CPython's
  error at compile time. A folded constant cannot raise, so it is not tested
  (`Types.int_folded`).
- **`@noalloc`** (`effects.ml`): an `int` operation whose result I2 does not prove to be in
  the small range breaks the claim, with the reason (the range found, or why there is none).
- **`range()` loops** (section 8, as designed): where a bound may be big and the variable is
  an int the body holds tagged, the loop is a `snakehead::RangeLoop<Up>` (`builtins.hpp`): the
  bounds read once and kept, a machine counter while the values are in the small range, each
  value made by a shift, and a cold `more()` that goes on with big-integer arithmetic past it,
  through the one body, to the true stop (a step past 2**61 runs on big integers throughout); in
  a generator's frame it is a field, its words traced. `tests/cases/int_big.py` (`edges`,
  `wide`, `down`) compares crossing the small range and 64 bits both ways, a big start, empty
  ranges and a break on the big path with CPython.
  A raw counter (the variable itself a `std::int64_t`, so that the body's arithmetic on it is
  machine arithmetic) needs a start that I2 proves 64-bit and a stop that keeps the values
  64-bit: one I2 proves so, or one that only 2**46 steps or more can pass; a stop past 64 bits
  that a short loop reaches (`range(2**63 - 2, 2**63 + 2)`) makes it a `RangeLoop`. Where a
  bound is past 64 bits when the loop starts (`snakehead::range_bounds` sets the cut flag), a
  raw counter's loop runs as a `RangeLoop` over the same bounds, its body lowered a second time
  with the variable an int of its own; the raw loop is unchanged, so `range(n)` keeps its
  machine arithmetic (measured: a nested loop of `(i ^ j) & 3`, 3.16 ms raw against 6.53 ms as
  a `RangeLoop`), and the values past the edge are CPython's (`tests/cases/int_range_edge.py`).
  In a generator, whose body cannot be lowered twice (its resumption points), a counter is
  raw too, and ends with an OverflowError where its values pass 64 bits (`range_cut`).
- **The debugger views** (section 1, item 8; C9c): `runtime/debug/snakehead.natvis` for
  Visual Studio, `snakehead_gdb.py` (a pretty-printer) and `snakehead_lldb.py` (a summary),
  which show a big int's whole value, read from its digits; `tests/debug_test.py` runs gdb and
  lldb on `tests/debug/ints.py`.
- **Machine integers** (2.7, C9b): a local that I2 holds as a 64-bit machine integer (a range
  inside int64, every definition held), assigned only by `=` and updated only by `+= -= *= &=
  |= ^=` and `//= %= <<= >>=`, is a `std::int64_t` (`Cpp_shape.place`, `Hir.var.raw`, as a
  `range()` counter is); `+ - * & | ^ // % << >>` and unary minus whose result and operands I2
  proves 64-bit are the machine operations on `std::int64_t` (`//`, `%` and the shifts as
  `snakehead::floordiv64`, `mod64`, `lshift64`, `rshift64`: Python's floor, the divisor's sign,
  counts past 63; a divisor that may be zero or a count that may be negative takes the form
  that raises, tested as `floordiv`'s is); `v //= x` and the rest of such a local take `x` as a
  machine integer where it is proven one, else compute on `snakehead::Int` (`h %= 10**30`);
  `+ - *` of two 64-bit values whose result I2 proves to fit 128
  bits are computed on `snakehead::i128` (section 3: `__int128`, or a struct of two words where
  the compiler lacks it, `SNAKEHEAD_I128_STRUCT`) and made an int once (`Int::from_i128`).
  Two rules give these locals a range beyond 2.6 (accepted): `ord()` is
  `[0, 0x10FFFF]`, and in rule 3 an augmented assignment whose value has a range whatever `v`
  is (`v %= 97`, `v &= 0xFF`) counts as a base definition, and `v //= e` with `e` at least 1
  and `v >>= e` with `e` not negative (which move `v` toward 0) put 0 into the hull of the
  rest. `tests/cases/int_machine_ops.py` compares them with CPython.
  `**` with a constant exponent that is not negative (the only one I2 ranges) is
  `snakehead::pow64` where its result is proven 64-bit: squares on unsigned words, exact
  because a square is taken only while a higher bit needs it. Left tagged by
  decision (C9b, accepted): a parameter and a field of plain `int`, as 2.7 says, since their ranges would
  come from every caller and every store (a whole-program rule 3.3 does not have) and a machine
  parameter would change the C++ signature that overrides, host calls and function values
  share; a program that wants one declares `i64` or `i32`. An `i128` local is not built: the
  tagged word holds its values while they stay in the small range, as fast as a machine
  integer but for the tag test, and its operations of 128 bits already are machine ones
  (`Int::from_i128`).
  Measured once (clang 18, `--release`, Linux x86-64): a loop of `a = i * 3 + 1`,
  `b = a ^ (i & 255)`, `c = b - i`, `total += c & 1023` over `range(n)` with `n` bounded by a
  fact, 5e7 iterations, took 0.16 s with every local tagged (C9a) and 0.024 s with C9b, whose
  loop body is `std::int64_t` arithmetic alone.
- **`-X assert-ranges`** (C9b's test mode): each machine operation and each store into such a
  local is computed on `snakehead::Int` and checked against the range I2 proved
  (`snakehead::proven`, a fatal error naming the line where one does not hold).
  `tests/corpus_test.py --assert-ranges` runs the corpus and `tests/cases` so.
- **The host boundary** (section 6): a host function's `int` argument is converted where the
  call stands, before the function is entered (`snakehead::host_int`): one past 64 bits is the
  binding's `OverflowError: int too big to convert`, as a host's own error, and the function is
  not called (`host_call`). A generated FFI wrapper's `int` arguments are made into `Int`
  before the call and converted with `fits<T>` (cffi's messages), and its unsigned 64-bit
  result above `2**63 - 1` is that int, made after the call (`ffi::int_result`), so no `Big` is
  made inside a host call.

Eager freeing (section 7) is built after these: an owned temporary and the old value of an
exclusive local are given back at once, `v = v op e` built in `v`'s cell where it fits, so the loop that adds
products to a total no longer grows the heap inside a call; other dropped big integers stay
until the next collection (SPEC.md 8.1 item 2). The host boundary's message is one, the
64-bit conversion's (section 6), and a host class's virtual method taking or giving
`std::int64_t` is in its stub with `i64` (section 6).

## After 0.2: one integer type in the compiler

Decided, for 0.4 or later; not built. The compiler holds an integer constant as an `Int64` or, past 64 bits, as a
`Bigint` (two constructors of the HIR, `Int` and `BigInt`, and two folding functions,
`const_value` and `const_big`), left from the time when `int` was 64 bits. One abstract type
takes their place: a native OCaml `int` where the value fits (63 bits, exactly the small
integers of the runtime's tagged word), limbs otherwise, one form per value, with Python's
operations. Folding, ranges and the HIR then have one path, and the port of the compiler to
Snakehead writes plain `int`. A width is applied only where a type has one: `i64`, `u64` and the
others, and `--int=native`, wrap by a function that names the width; `Int64` stays inside the
code that writes 64-bit words (the VM's image, C++ literals). The HIR JSON does not change.

## Not measured, not verified

- **Big-integer arithmetic** (I1, built): measured on five programs (section 7), against
  CPython, natively with clang 18 on Linux; not with MSVC. **Checked since** (clang 18,
  December 2026): the runtime's int tests (`tests/runtime/int_big.cpp`, `int_i128.cpp`,
  `int_release.cpp`, `int_word.cpp`, `int_wrap.cpp` without big integers) and ten int programs
  of `tests/cases` give CPython's output on **arm64** (cross-built, run under qemu-user) and on
  **32-bit WebAssembly** (Emscripten 4, node 22). WebAssembly found two faults, fixed: a
  constant past 64 bits lost its sign (`bigint::Constant` was not laid out as a `Big` where the
  header's padding holds the fields), and a Python name `HUGE` met Emscripten's `<math.h>`
  macro (`tools/gen_c_macros.sh` now reads Emscripten's headers too); `tests/cases/int_bits.py`
  holds both. **Numbers of tens of thousands of digits** (20000!, the 200000th Fibonacci
  number, 3**200000, their quotient, square root, gcd, shifts and bit operations, compared by
  `hex()`) give CPython's values; release profile, against CPython 3.14: a factorial 86 ms
  (78), a product of two 300k-bit numbers 11 ms (11), a division of 256k bits by 128k 25 ms
  (27), `math.isqrt` 14 ms (17), gcd 51 ms (63), the Fibonacci loop 0.57 s (0.48). Faults
  found there, fixed: `math.isqrt` found the bit length one shift at a time (3.9 s;
  `int.bit_length()` is now built); `a, b = b, a + b` gave nothing back (1.66 s, most of it
  page faults: section 7's parallel assignments); division was schoolbook at every size (137
  ms): past CPython's threshold (a divisor of more than 300 digits, a quotient of more than
  150) it is now CPython's recursive division (`Lib/_pylong.py`, Burnikel and Ziegler's, on
  magnitudes outside the heap), 13 ms against CPython's 33 at 256k by 128k bits; `math.gcd`
  was Euclid in Python (100 ms), now the runtime's Lehmer algorithm, CPython's `_PyLong_GCD`
  (`tests/modules/int_divide_big`). A loop growing an int by `x = (x << 61) | y` to 400k bits
  took 195 ms (CPython 36): x was not exclusive (a read by `x.bit_length()`, and `(x << k) | c`
  taken for section 4's masked shift, which is `&` only), so no old value went back before a
  collection (95,000 page faults); a shift and a `|` went through `std::vector`s. Now x is
  given back, the shift writes its cell, and `|` of an owned big int writes into it
  (`or_into`): 53 ms, the rest the collector's zeroing of each new cell. The decimal
  conversion past 4300 digits is CPython's limit.
- **Scratch memory of products and divisions**: a product, a quotient and a remainder went
  through `std::vector`s at every size, and `%` made a quotient object nobody read; past 64
  digits a sum was computed in one and copied. Now under 64 digits a product and a division
  compute on the stack, as sums did; past them a sum and a schoolbook product are written in
  the result's cell; a division reads its operands where they are, answers `|a| < |b|` at once,
  and makes only what is asked for. `x = (x * c + i) % m` at 90 bits, a million rounds: 504 ms
  to 254 (CPython 3.14: 308); Fibonacci to 41,654 bits 60 to 51 (62); `6000!` 7.5 to 6.0 (9.4)
  (release, clang 18, the least of seven runs). Not improved: a spigot of pi's digits, whose
  numbers reach some kilobytes, 61 ms against CPython's 27: callgrind gives 31% of the
  instructions of a longer run to `memset`, at that time the product's own zeroing (since taken
  out) and the collector's of each new cell.
- **Eager freeing** (section 7): measured on those programs and on one loop (peak memory and
  time, release profile); not with several heaps. Run on WebAssembly by the int programs above.
- **The `range()` loop of section 8**: built as designed (`snakehead::RangeLoop`), its cost
  measured against a raw counter (the `range()` item of "What C9a, C9c and C9b built"); a
  loop with a big bound runs on big integers past the small range, exact
  (`tests/cases/int_big.py`).
- **Several threads, a concurrent mark** (0.3): nothing here was designed or measured
  for them; [threads-gc.md](threads-gc.md) has what they cost, and section 7 what `release` does with them.
- **The design's own lowering**, in "What was measured": no compiler emitted machine integers by range
  then (C9b does). The "machine"
  rows are hand-written C++ of what C9b would emit, for four kernels, and `game_i32` is
  today's compiler on `i32` fields (64-bit checked arithmetic and a checked store, which is
  close to, not the same as, C9b's code). The prototype's runtime keeps `Int::value()` (it
  stops on a big integer where the design raises) and has no `shaded()` on `int` stores into
  fields; the review added that barrier to every such store of `ints` and measured +47%
  against +48%.
- **The counts** (operations proven, claimed functions rejected) are of static sites, in
  programs that are tests and not games; the prototype's bounds are doubles (a bound within
  one part in 2**52 of 2**63 or 2**127 may be put on the wrong side); it has neither "held as
  a machine integer" nor the conversion sites of 2.7 (so the claims count misses that kind of
  rejection), follows direct calls and constructors only (not overrides, not calls through
  values), and no soundness test was run on it (C9b's assertion mode is that test).
- **Code size** was measured for two programs' own object files with clang and g++, not for
  a runtime with a real library, not with `own` arguments, not with MSVC or Emscripten.
- **Toolchains** of "What was measured": Windows 11 on x64 and WSL2 on the same machine; node for WebAssembly. No
  arm64 (checked since, not timed: above), no Android, no browser, no MSVC for arm64 (section 3's `__mulh` form is unbuilt). The
  MSVC builds are without `/GL`, as the driver builds.
- **The collector's entry** is tested by `tests/runtime/int_release.cpp`: given back outside a
  mark and a sweep, a small cell and a large object's (a medium cell and a run), and nothing
  given back during a mark. "Works during the lazy sweep" is read from `gc.cpp`, not tested
  (it gives back nothing then).
- **No game script exists to measure.** `game.py` is this note's guess at one (60 lines).
- **CPython's own limits for integers too big to exist** (`1 << 2**70` is `OverflowError: too
  many digits in integer`; where that turns into `MemoryError`) were probed at one point
  only. I1 probes the boundary.
- **`n: int = flag`**, a bool assigned to an `int`, is a compile error (section 1, rule 5).
