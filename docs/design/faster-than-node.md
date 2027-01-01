# Faster than PyPy and Node, without hints: what it takes

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed: a study** (checked 2026-12-25). The goal is decided (SPEC.md, section 10): programs without a hint faster than under PyPy and Node, near C++ and Java. What fits 0.4 of the plan at the end is under way.

Marks: **[m]** measured, **[e]** estimated, **[l]** from literature. One machine of 4 shared cores under load: times are
the best of 3 runs of 12 iterations and move by 10-30%; instruction counts (callgrind, an inner iteration) are exact.
0.4 as of 2026-12-25. The programs are those of are-we-fast-yet; the typed ones are copies in one module, the same algorithm.

**The programs with hints here were rewritten, not only hinted**: the typed copies were made by hand for this page and are not kept. Since 2026-12-31 a benchmark's
program with hints is the original and its hints, no more ([bench/ORIGINALS.md](../../bench/ORIGINALS.md)), and its figures are in
[bench/README.md](../../bench/README.md); those below are of the older programs.

## 1. The gap, split

Times, ms an iteration **[m]**. "typed" = the typed copy; "64-bit" = the typed copy
with `int = "native"`, the upper bound of what ranges can give.

| program | hint-free | typed | typed, 64-bit | PyPy | Node | Java | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Permute | 35.9 | 14.2 | 5.9 | 42.1 | 8.6 | 3.4 | 2.8 |
| Queens | 27.6 | 4.9 | 3.8 | 16.6 | 6.3 | 2.5 | 1.3 |
| Towers | 36.5 | 10.4 | 7.4 | 50.7 | 8.1 | 3.5 | 2.7 |
| Sieve | 8.9 | 8.4 | 5.2 | 17.4 | 12.7 | 4.7 | 4.2 |
| Bounce | 13.8 | 7.2 | 4.4 | 4.9 | 6.4 | 2.1 | 2.8 |
| Storage | 40.2 | 41.4 | 42.4 | 24.3 | 10.4 | 4.9 | 16.5 |
| List | 15.2 | 6.9 | 4.6 | 73.0 | 8.6 | 5.6 | 2.9 |
| Richards | 88.1 | 7.2 | 6.7 | 13.7 | 9.6 | 5.0 | 4.3 |

Not typed by hand, hint-free only **[m]**: Mandelbrot 130 (PyPy 67, Node 58, C++ 57; the earlier table had 63),
NBody 431 (Node 34), CD 175 (Node 55), DeltaBlue 25.7 (Node 4.4), Havlak 1922 (Node 284). Json does not build.

Instructions per inner iteration **[m]**, and where the typed program's go (callgrind, by the header the inlined
code comes from):

| program | hint-free | typed | 64-bit | C++ | typed: Int | shadow stack | error flag | lists, bounds | depth, safe point | alloc, collector |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Permute | 3,461k | 1,466k | 571k | 235k | 39% | 16% | 6% | 10% | 3% | 1% |
| Queens | 2,516k | 464k | 336k | 170k | 24% | 5% | 4% | 21% | 6% | 4% |
| Towers | 6,073k | 1,631k | 1,197k | 416k | 24% | 7% | 15% | 9% | 1% | 7% |
| Sieve | 310k | 310k | 220k | 127k | 49% | 2% | 0% | 13% | 10% | 5% |
| Bounce | 793k | 359k | 202k | 129k | 53% | 3% | 8% | 6% | 4% | 3% |
| Storage | 6,828k | 6,061k | 5,954k | 1,712k | 3% | 3% | 1% | 28% | 1% | 41% |
| List | 1,007k | 403k | 315k | 238k | 5% | 10% | 10% | 14% | 15% | 10% |
| Richards | 160,973k | 12,553k | 11,135k | 8,299k | 10% | 10% | 16% | 18% | 3% | 13% |

What follows **[m]**:

- **(a) Types not found are 80-100% of the distance to Node** for seven of eight: types alone pass Node on
  Queens, List, Richards (and Sieve passes it already), and take 79% (Permute), 92% (Towers), 89% (Bounce) of it.
- **(b) With full types, three still lose to Node**: Permute (14.2 against 8.6), Towers (10.4 against 8.1),
  Bounce (7.2 against 6.4). With 64-bit ints all three win. Storage does not move with types at all.
- **The shadow stack costs nothing once ints are machine words**: built without it, the typed programs take 3-18%
  fewer instructions with tagged ints and 0% with 64-bit ints (Permute 571,217 against 571,219; Richards is the
  exception, 12%). Its cost in typed code is the ints kept as roots, because an int may be a pointer.
- **Storage is the collector and the allocation path**: without collections it takes 3,223k instead of 6,061k (47%).
  One small object costs 54 instructions to allocate (bump or free list, the page's bitmap with a division, the
  pacing counter, the marking test, memset), against about 10 for a bump in a nursery **[l]**; `[None] * n` makes
  two lists of two blocks each.
- A function on a cycle of calls pays 29 instructions at its entry and exit (depth count, error flag, poll, roots):
  Permute 732k to 484k with them removed.

## 2. (a) Finding the types

**What the programs need.** A recorded run under CPython (every parameter, local, result, field, and the
element types of lists) **[m]**:

| | names | one type | `T \| None` | several |
|---|---:|---:|---:|---:|
| Permute, Queens, Towers, Sieve, Bounce, Storage, List, NBody, Mandelbrot | 382 | 368 | 14 | 0 |
| Richards | 261 | 234 | 23 | 4 (subclasses of one base) |
| Havlak | 521 | 499 | 18 | 4 (the `Vector`, `Set` of several element classes) |
| DeltaBlue | 541 | 507 | 8 | 25 (`Vector`, `Dictionary` used with several types; one `int \| float`) |
| Json | 271 | 262 | 3 | 6 (a base class's subclasses) |

So 90-100% of names are monomorphic; the rest are `T | None`, a nominal base, or a container class used with
several element types (a class specialised by use). No program needs another union than `T | None` and one `int | float`.

**Why today's engine misses them** (`SNAKEHEAD_DYNAMIC_WHY=1`, the first causes) **[m]**, ranked
by the programs they take down:

| # | cause | programs | names lost |
|---|---|---|---|
| 1 | an abstract base's method (`return 0`, or a body that only raises) overridden with another result type | all 14 (the harness); alone it makes Mandelbrot 24 of 24 `Any` | whole modules |
| 2 | a field `None` in `__init__`, a list or an object later, used without a test (`indexing a list[int] \| None`) | Permute, Queens, List, Richards, CD, Havlak, DeltaBlue | 10/11, 21/22, 21/22, 141/141 |
| 3 | a procedure on a cycle with no `return` value ("every return waits on a recursive call"); the same for a conditional expression | Permute, Towers, Havlak | 2-15 |
| 4 | `[None] * n` filled after | Towers, Bounce, Storage, Richards | the list, and what is read from it |
| 5 | "called by nothing seen": a method reached only through an `Any` receiver, so 1-4 spread | Richards, NBody, CD | most of the rest |
| 6 | a closure kept in a field, a local bound again with another type, a dict used as a record, a list of two unrelated classes | Richards, Havlak, DeltaBlue; duum | few in are-we-fast-yet |

Proof that these are all: Permute with `self._v = []` and the `else` branch first has 0 `Any` and takes 1,395k
(typed: 1,466k); Queens with `[]` fields and the base's `return False` has 0 `Any` and 464k (typed: 464k) **[m]**.
So **code written so that the types follow is as fast as typed code** today; the engine's gaps are few and local.

**A solver over the whole program, against the forward run.** Unknowns for every parameter, result, local web,
field, and the element of every list group; three kinds of constraint:

- *lower bounds* from what flows in (a call's argument, a store, a `return`, a display): **evidence**, sound in a
  closed program. Solved to a least fixed point over sets of at most two or three members; recursion is a cycle
  that starts empty, so `1 if n == 0 else n * fact(n - 1)` gives `int`, `queens(n, row + 1, cols + [c])` gives
  `list[int]`, and a procedure gives `None`;
- *equalities* for layout only: every place one object can be held agrees on the element and field types of its
  group (union-find, as `program-ranges.md` has for lists);
- *upper bounds* from uses (`x + 1`, `r["name"].strip()`): **never evidence** (any class may define `__add__`),
  only a hint which guarded copy to make where the lower bound is empty or `Any` (JSON rows, a host's values).

Defaults last: an unknown nothing flows into is unreached code and is left out, not `Any`. This removes causes
1, 3 and 5 by construction (an unreached body does not vote; a cycle is not an error) and makes 2 and 4 a union
with None. 
*Errors stay CPython's*: a solved type is never a conversion. `T | None` used without a test gets a None test that
raises CPython's `AttributeError`/`TypeError` text at that place; a type the checker then rejects becomes `Any`
and counts as a fault of the solver (a counter the tests hold at zero). *It feeds the forward engine, it does not
replace it*: the checker stays the judge and the template instances (one per tuple of argument types) stay; what
goes is `Anys.widen` and its reloads. Compile time: the reloads are the cost today, 2.5 s for Richards (400 lines)
**[m]** and 6-10 s for duum (3,665 lines; earlier studies); a worklist over sets of bounded width is near-linear,
well under a second for duum **[e]**. Shed Skin's CPA with class splitting takes minutes past some ten thousand
lines; RPython's annotator, one type a variable with nominal joins, annotates hundreds of thousands **[l]**: keep
the width bounded and split classes only by element type.

*What stays sound when code is dynamic.* A computed `setattr`/`getattr`, `__dict__`, `exec`, a loaded module, the
REPL, a host: the classes they can reach are open; their fields and their methods' parameters lose lower-bound
facts (the rule of `program-ranges.md`'s writers table), and typed copies survive only behind tests. In the REPL
nothing is closed.

**Tests and copies: three units today, and block versions.** Hand-edited generated C++ **[m]**:

| edit | before | after | typed |
|---|---:|---:|---:|
| Bounce: `ball.bounce()` on an `Any` behind `ball.type() == &Ball::descriptor`, direct call | 789k | 484k | 359k |
| Towers: `_move_disks` with an entry test (three small ints), then versions of the three callees after a list test and a class test, the general code behind each | 6,073k | 1,365k (10.4 ms, the typed time) | 1,631k |

Code grew by 3.5 KB for Towers. Clang does not do this alone (read in `dynamic.hpp`): the inline cache compares with a value loaded from
the site's record, so two tests never fold and the callee is never inlined; a test against a constant
descriptor does both. So versions after a test (basic block versioning ahead of time, Chevalier-Boisvert and
Feeley; its static form by Melancon, Feeley and Serrano **[l]**) is the right fourth unit, and it covers what a
loop's head cannot decide (an item read inside the loop). Place: a HIR pass after inference, so the VM gets it
too; a version is ordinary typed HIR, the general block is today's. Limits: versions a block (2-4), a size cap,
only where a later operation uses the fact. Order of evaluation and errors are kept because a test only reads a
tag; a name bound again ends its fact; the failing side is the general code, which raises as today.

**A recorded run** names the constant to test for where no static candidate exists (rows of JSON), and orders the
tests. It needs no new mechanism beyond versions; it is an input to the same pass. Never a proof.

## 3. (b) Typed code's own cost

Hand edits of the typed C++ **[m]**:

| step | instructions | time |
|---|---:|---:|
| Permute typed | 1,466k | 14.2 ms |
| + `n`, `i`, `j` as machine ints (the range of a parameter through the recursion) | 885k | 8.9 |
| + indexes proven in range, `_swap` cannot raise | 732k | 6.3 |
| + no depth count, poll, error test, roots in `_permute` (not allowed in general) | 484k | 4.9 |
| Sieve typed | 310k | 8.4 ms |
| + a copy of the loops without tests behind one test (`size <= len(flags)`), the present loops behind it | 83k | 3.5 (Java 4.7, C++ 4.2) |

- **Ranges and types: one graph of places, two passes.** The places are the same (parameters, results, fields,
  element groups), so the worklist and the groups are written once; types are solved first, as ranges need to know
  which places are ints. What 64-bit ints give is the bound: -61% Permute, -28% Queens, -27% Towers, -29% Sieve,
  -44% Bounce, -22% List, -11% Richards, -2% Storage **[m]**. Found by intervals: `range(n)` variables, lengths,
  parameters fed by constants (Sieve's `size`, Permute's `n` from above), elements of lists written only from
  bounded values (Permute's `_v`, Queens' rows). Not found: counters (`_count += 1`), Towers' piles
  (`3 - a - b` grows without a relation), Bounce's `_x` (clamped by branches after the store: it needs the field
  held in a local across the call-free body). For those: a 64-bit untagged value with an overflow test that
  leaves for the general copy; it is not a root, which is most of the gain.
- **Loops.** A test-free copy behind one test keeps errors at CPython's place (the test fails: the present loop
  runs). Sieve: -73%. Vectorising then follows for unit-stride float loops, 2-4x on those **[l]**; none of the
  are-we-fast-yet loops is one. Unrolling by us: nothing over clang's once the tests are gone **[e]**.
- **Calls.** Small methods are inlined by clang already where the class is known. The entry of a recursive
  function (29 instructions) should be one compare of the stack pointer with a limit that the interrupt also
  moves, as V8 does **[l]**; the depth limit is then by stack size; the compiler already warns that the depth differs on cycles.
  The error flag after a call that cannot raise (4-16%) goes with the bounds proofs, by the effects analysis.
- **Allocation.** Shorten the inline path (bitmap at sweep, no division): 54 to about 20 **[e]**. `[None] * n`
  built in one block. Then a nursery with a bump pointer, copied at collection (the precise shadow stack makes
  moving possible): the 47% of Storage, and what Havlak, CD, Json and DeltaBlue allocate. Escape analysis exists
  (5.1) and finds none of Storage's lists.

## 4. Is "always faster than Node" reachable?

For closed programs of the are-we-fast-yet kind: yes for seven of the eight small ones with types and ranges
**[m]**, Storage only with a nursery **[e]**. Not as a rule without exceptions:

- **Short-lived objects**: V8's scavenger pays only for survivors; parity is the realistic aim (Storage, Json).
- **Mandelbrot**: Node, Java and C++ tie within 10%; the aim can only be "not slower".
- **Code loaded at run time, `exec`, the REPL** runs on the VM; **megamorphic places** without a recorded run.
- **Python's own costs that JavaScript lacks**: ints of any size (an overflow test where V8 has the same Smi test,
  but also roots and no silent float), floor division, bounds and negative indexes, `RecursionError` at a depth,
  strs indexed by code point, attribute protocols (`__getattr__`, descriptors) wherever a class is open.

## 5. Plan

| step | gain | cost, risk | when |
|---|---|---|---|
| 1. Repair causes 1-4 in the present checker (unreached and raising bodies do not vote; `T \| None` with a None test; procedures on cycles; `[None] * n`) | Queens 5.4x, Richards 12.8x, Towers 3.7x, Permute 2.4x, List 2.5x in instructions **[m]** | days each, local | 0.4 |
| 2. Tests against constants at calls and attribute reads, versions after them (a HIR pass) | Bounce -39%, Towers -78% **[m]** | weeks; code size | 0.4 for calls, the pass in 0.5 |
| 3. Untagged 64-bit ints that are not roots, where a range or a test gives them; test-free loop copies | up to the 64-bit column; Sieve -73% **[m]** | medium; the rules of 3.3 are part of the language | 0.4 where there is room, else 0.5 |
| 4. The allocation path and `[None] * n` | Storage about -20% **[e]** | small | 0.4 |
| 5. The solver (types, then ranges, on one graph of places), the version pass, the reader of a recorded run: **written once, in Python** | removes the reloads; the remaining 5-7% of names; duum | 2,000-3,000 lines **[e]** | 0.5; in 0.4 only as a tool run by CPython, checked against a recorded run |
| 6. A nursery | Storage 2x, the large four **[e]** | large; hosts' pointers | after 0.5 |
| 7. A JIT beside compiled code | unknown | large | last, if 2 and 5 leave a case |

**The first experiment is done** (2026-12-26, another machine, one run at a time): with full types CD takes 45 ms against Node's 24 and Havlak
601 against 89-110; 64-bit ints change that by 0 and 5%. Allocation and the collector are 56% of CD's instructions and, with the barriers,
65% of Havlak's. With the collector off both take longer, although they run fewer instructions: fresh memory costs more than
collecting, so what is missing is a small area that is used again while it is in the cache. By the rule below **step 6 moves before step 5**
(proposed); for Havlak it may not be enough by itself, as a third of its instructions is elsewhere.

**The first experiment**: Havlak and CD typed by hand and measured against Node. The small programs prove that
types and ranges suffice where little is allocated; if the two large ones lose with full types, the nursery moves
before the solver. Second: the solver as a Python tool over the 14 programs and duum, its types a superset of the
recorded run's at every name.

**Not to do**: take a use as proof of a type; let one failure widen a function or a module; one class instance a
tuple of constructor types; write the solver in OCaml and again in Python; hoist or merge tests instead of
copying the loop; unroll in the compiler; prove 64-bit ranges that remove no test or root; a JIT before the
recorded run is measured; judge by PyPy alone (typed Bounce still loses to it: 7.2 against 4.9).

## 6. Where it stands

The suite as it is measured now (`bench/awfy/measure.py`: its harness, larger inner counts, the fastest iteration in ms) on another machine
(4 cores, Xeon 2.1 GHz), times that move by about 10%. "before" is the tree before this work (2026-12-31); "together" has beside it the calls put in
place, the machine integers over the whole program and the value classes, each a work of its own.

| program | before | now | together | together, with hints | Node | together / Node |
|---|---:|---:|---:|---:|---:|---:|
| Richards | 52.1 | 49.9 | 49.6 | 40.9 | 53.2 | 0.93 |
| DeltaBlue | 33.6 | 11.0 | 10.8 | - | 7.7 | 1.40 |
| Json | 27.1 | 28.3 | 25.3 | - | 32.3 | 0.78 |
| CD | 39.3 | 21.7 | 20.6 | 15.7 | 28.7 | 0.72 |
| Havlak | 383.8 | 253.6 | 221.9 | 172.5 | 110.8 | 2.00 |
| Bounce | 31.2 | 34.4 | 26.0 | 29.4 | 53.5 | 0.49 |
| List | 7.2 | 7.0 | 7.0 | 5.9 | 8.7 | 0.80 |
| Permute | 23.2 | 24.2 | 8.0 | 7.0 | 12.6 | 0.63 |
| Queens | 15.0 | 15.1 | 9.2 | 5.9 | 19.7 | 0.47 |
| Sieve | 29.6 | 31.4 | 15.4 | 18.7 | 45.4 | 0.34 |
| Storage | 34.2 | 23.8 | 24.4 | 23.7 | 20.3 | 1.20 |
| Towers | 13.2 | 11.3 | 8.7 | 8.1 | 9.5 | 0.92 |
| Mandelbrot | 41.1 | 41.1 | 41.3 | 40.9 | 39.3 | 1.05 |
| NBody | 15.2 | 15.1 | 15.2 | 15.1 | 17.7 | 0.86 |
| geometric mean against Node | 1.26 | 0.98 | 0.81 | | | |

What did it here, without hints: a copy of a container's class for each kind of contents (DeltaBlue, CD, Havlak, Json: [flow-types.md](flow-types.md), 19); quick ways that store into lists
([quick-functions.md](quick-functions.md)); functions given as they are to methods that only call them; no root for the receiver of a last call, and no frame where nothing is used after a call
(`Lower.Shadow`); no depth counted where only such functions are called; 8 MiB before a small heap's first mark ([memory.md](../memory.md)).

What is left is the collector and the allocation path: Havlak and Storage, and half of what DeltaBlue still loses.
