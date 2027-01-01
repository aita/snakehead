# The performance budget

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Of the ranked list at the end, 2 is built, and of 4 the part for functions
that call nothing ([recursion-limit.md](recursion-limit.md)); the others are for choosing, 1 with a design of its own.

Where the instructions of a release build go that the same program written in C++ does not spend,
mechanism by mechanism, and what could take each away. The goal is C++'s and Rust's speed with
CPython's semantics. The tables are from before 2 was built.

## The programs

Nine programs, each also written by hand in C++ (`std::vector`, `std::unique_ptr`, `int64_t`, no
tests) and in Rust (bounds tests, as Rust has them; wrapping ints in release): four of `bench/`
(aobench, nbody, bintrees, words), three script loads of `bench/host_frames/` (lcg, entities, tiles)
and two written for this page (spectral, fannkuch). Every version prints the same.

clang 18 on Linux x86-64, `--release` (`-O3`, ThinLTO), arbitrary-precision ints, against clang
`-O3` and `rustc -C opt-level=3`. Instructions counted with cachegrind, a script load's per frame;
times are the median of 11 interleaved runs of whole programs of 0.2 to 2 s, their start included.

| | aobench | nbody | spectral | fannkuch | bintrees | words | lcg | entities | tiles |
|---|---|---|---|---|---|---|---|---|---|
| instructions, C++ | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| Rust | 1.06 | 0.68 | 1.41 | 1.01 | 0.98 | 2.12 | 1.00 | 1.10 | 1.53 |
| **Snakehead** | **1.28** | **1.55** | **4.37** | **5.16** | **0.99** | **3.25** | **3.68** | **1.97** | **4.08** |
| `int = "native"` | 1.23 | 1.53 | 2.41 | 1.74 | 0.91 | 3.10 | 2.72 | 1.71 | 3.28 |
| time, C++ | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| Rust | 1.0 | 0.8 | 1.2 | 1.1 | 1.0 | 1.5 | 1.0 | 0.9 | 1.6 |
| **Snakehead** | **1.1** | **1.4** | **3.2** | **2.4** | **1.4** | **2.5** | **1.8** | **1.7** | **4.3** |
| `int = "native"` | 1.0 | 1.4 | 1.7 | 1.2 | 1.4 | 2.2 | 1.4 | 1.4 | 5.3 |

The times are of a shared machine: the runs of one program spread by 10 to 70% of their median, so
they show the size of a difference and not its percents, and the page reasons with the instructions.

bintrees takes as many instructions as `malloc` and `free` and 1.4 times the time, probably because
marking walks memory that is not in the caches. A test that is always right is cheap in time
(fannkuch: 5.2 times the instructions, 2.4 times the time). words is first the runtime's `str` and
`dict`, which are algorithms and no mechanism of this page: a third of its instructions build
strings (the f-strings' text and `join`), and 17% are the allocations of strings and buffers.

## What each mechanism costs

Each row is a throwaway build with that mechanism alone taken out: the change in instructions, in
percent. The rows do not add up: a test that goes also lets clang do more (or, for a plus, choose
worse; without the depth count clang no longer inlines two functions of aobench's inner loop). The
programs' results did not change, so none of them meets what the mechanism is there for.

| Without | aobench | nbody | spectral | fannkuch | bintrees | words | lcg | entities | tiles |
|---|---|---|---|---|---|---|---|---|---|
| the pending-exception test after a call | 0 | -5.5 | -3.3 | 0 | -0.3 | 0 | -4.3 | -9.8 | +3.7 |
| the depth count and the stack test | +7.2 | -0.5 | 0 | 0 | -3.7 | 0 | 0 | -14.0 | -8.4 |
| the interrupt test in loops | -1.5 | -5.4 | 0 | -5.3 | 0 | 0 | 0 | -3.5 | 0 |
| collections and the safe points' tests | 0 | 0 | -3.3 | -4.0 | -43.6 | -19 | -4.3 | -3.5 | -2.6 |
| the same and the shadow stack's frames | 0 | 0 | -3.3 | -17.5 | -50.4 | -21 | -4.3 | -4.7 | -4.5 |
| the write barrier | 0 | 0 | 0 | -6.7 | -14.0 | -1 | -8.7 | -0.2 | 0 |
| a list's bounds test and negative index | 0 | 0 | 0 | -5.4 | 0 | 0 | -15.2 | -0.6 | -21.5 |
| tag and overflow tests of ints (the tag stays) | -3.8 | -1.4 | -59.3 | -25.8 | -2.9 | 0 | -8.7 | -6.2 | -15.4 |
| arbitrary precision (`int = "native"`) | -4.0 | -1.4 | -44.7 | -66.2 | -8.5 | -5 | -26.1 | -13.2 | -19.7 |
| `int = "native"` and the list's bounds test | -4.0 | -1.4 | -44.8 | -71.5 | -8.5 | -5 | -41.3 | -14.7 | -41.7 |
| all of them, `int = "native"` | -12.7 | -12.6 | -48.0 | -76.9 | -65.9 | -28 | -52.1 | -37.7 | -54.9 |

words varies by 2% and more from run to run, as the collector's steps are cut by the clock. spectral
gains more with the tests alone out than with `int = "native"`, which keeps its overflow test (it
raises).

- **Ints are the first cost** wherever a program counts with them, then the list's index where no
  relation proves it (lcg, tiles); in spectral and fannkuch the relations of 0.3 took nearly all of it.
- **The collector is the first cost of a program that allocates**, and it is the marking: of
  bintrees' instructions 22% are `Tracer::mark`, 9% the log of the objects stored or made while a
  mark is under way, 6% the slices' own, against 21% for the allocations.
- **The shadow stack alone** (the difference of the two rows) is 14% in fannkuch, 7% in bintrees and 2% or
  less elsewhere. In fannkuch, slots of ints are 5% (a count without a range is written to its
  slot on each step, as it could be a big one).
- **Pending tests, depth and interrupts** are 0 to 14% each, and matter where functions of a few
  instructions are called: entities.

### What stays with all of them out

lcg, whose loop is short enough to read, spends 46 instructions a draw; C++ spends 12.5, and with
every mechanism out 22 are left:

| Instructions | of the 46 |
|---|---|
| the draw itself | 14 |
| tag tests, untagging and tagging again of the field, the result and the index | 9 |
| the index: the negative case and the bounds | 6 |
| the divisor: zero and negative, though it is `len(items)` | 3 |
| the write barrier of `w.last = ...` | 3 |
| the interrupt test and the pending test | 4 |
| the list's length and storage read again on each round, the fields written back on each | 7 |

The last line is in no row of the table. In C++ the generator lies inside the world and the
elements' storage is known not to change; here each is an object of its own, any store of an `int`
may be to another object's `int` field, and clang is told nothing of what the compiler knows. The
same is probably much of what is left in tiles (1.8 times C++) and spectral; their loops were not
read instruction by instruction.

### The ints

Of the int operations each program executes, how many are done on machine ints by a proven range,
and where the operand of the others comes from (`snakehead check --report=ranges`, weighted with the runs
of each line under CPython):

| | Machine | Tagged, from |
|---|---|---|
| nbody | 100% | |
| tiles | 76% | elements 17%, fields 5% |
| words | 71% | parameters 24% |
| fannkuch | 62% | unbounded loops 28%, elements 7% |
| lcg | 25% | fields 50%, parameters 25% |
| entities | 24% | fields 54%, parameters 21% |
| aobench | 20% | elements 60%, parameters 20% |
| bintrees | 0% | call results 50%, parameters 49% |
| spectral | 0% | parameters 100% |

Inside a function the ranges do their work; what is lost is lost at its border. A parameter, a field
and a result have no range today, however few places write them.

### Two mechanisms these programs do not show

Calls through function values, protocols and virtual methods are nowhere in the nine programs' hot
loops, so this page has no figure for them. Nor for an access to a dict, which words does with
strings only.

## What is kept on purpose

- **CPython's float results**: no contraction to fused multiply-adds, no reordering of sums, no
  approximate `sqrt`; C++ at `-O3` has the same rules. The error tests of `math`'s functions
  (`ValueError`, `OverflowError`) are about 12 of the 75 million instructions aobench spends beyond
  C++'s.
- **A list that changes while a loop walks it** is seen, so its length is read on each round unless
  the compiler shows that nothing changes it.
- **Ctrl-C and a host's stop** end any loop.

## What could go, ranked

The gain is the most the measurements above allow, over the programs it concerns; a real change gets
a part of it. "Semantics" is what of CPython's behaviour or of the safety it touches.

| | Change | Gain at most | Effort | Semantics |
|---|---|---|---|---|
| 1 | **Ranges across functions**: a parameter's, a field's (built since) and a result's range from every place in the program that writes it (designed in [program-ranges.md](program-ranges.md), where a simulation gives less: spectral 7% while its products took 128 bits, 40% since, entities 0, tiles only by its lists' elements) | ints: spectral 45%, lcg 26%, tiles 20%, entities 13%; part of fannkuch's 66% | large: a fixed point over the program, its ports, and what an extension or a host may call stays without | none |
| 2 | **A frame of the shadow stack only where a collection steps** (built since: `without_frame` in [memory.md](../memory.md); fannkuch 13.6%, pool 3%, tiles 2%): in a function whose only steps are its own safe points, the slots are filled in the safe point's cold branch | fannkuch 14%, tiles 2% | small: `shadow.ml` | none |
| 3 | **More bounds from relations**: `x % len(xs)` through a function's result, `y * W + x` under a field's length, a list's element read under a test in another function | tiles 22%, lcg 15%, fannkuch 5% | middle: on the relations there are; most of it after 1 | none |
| 4 | **Only functions on a cycle of calls count the depth** (now all count but those that call nothing) | entities 14%, tiles 8% | small to middle: the graph of calls, a reserve of stack for the longest chain that does not count | the depth at which RecursionError comes |
| 5 | **Objects made while a mark is under way are marked at once**, instead of logged and traced | not measured: a part of the log's 9% and the marking's 22% of bintrees (the stores' share of the barrier is 14%) | middle: the collector and its model | none; memory freed one collection later |
| 6 | **What the compiler knows of memory told to clang**: a list's length and storage held in locals over a loop that cannot change them, a field over one that writes it alone, alias scopes for the rest | the last 7 of lcg's 46 instructions, much of what is left in tiles and spectral (an estimate) | middle to large | none with one thread; a shared object's fields must still be read |
| 7 | **One flag for the interrupt and the collector's step**, tested once a round, and in counted loops once in some rounds | one flag: entities 3.6% and at most 1 to 2% elsewhere (below); once in some rounds: nbody 5%, and loops clang can then vectorise | middle: a signal or another thread must raise the program's flag, and none may be lost as it is lowered; then middle | Ctrl-C comes up to that many rounds later |
| 8 | **A small int's store into a slot left out**: slots written only where the value is big | fannkuch 5% | small, and less after 1 and 2 | none |
| 9 | **The pending exception in a register** instead of memory | entities 10% | large: every call's convention | none |

Other ideas for the shadow stack, which the figures do not favour now: one frame for a chain of
inlined functions and callee frames merged into the caller's (clang inlines after the frames are
written, and what is inlined and hot is mostly without a frame already); slots shared by locals that
are not live together (fewer slots, the same writes); no slot for a reference that a rooted object
holds unchanged (right where nothing can write the field in between, which needs 1's knowledge of
who writes what).

For 4 the depth row of the table is the figure, not only a bound: of the nine programs bintrees
alone has functions on a cycle (`make`, `check`), which would go on counting. The reserve of stack
costs no instruction: the longest chain of functions that do not count, times the 64 KiB a frame may
have, is known when the program is built, and a chain past a set length counts at one function on
it. aobench would need clang told to inline the two functions it then leaves out.

One flag (7's first half) saves a test only in a loop that has both. After 2 was built the loops were
counted: nbody's and the inner loops of fannkuch test the interrupt alone (5% and 8% of their
instructions), lcg's, spectral's and tiles' inner loops the step alone (3 to 4%), as a counted loop
asks for an interrupt once a block already. Both are in the loop over a list of entities, and in
outer loops. So it is not worth a flag that signals, other threads and the collector write.

**Recommended order**: 2 (built), as it is small and touches nothing; 4, if the owner
accepts another depth for RecursionError; then 1 with 3 on top of it, the largest gain and the only
way to C++'s speed for programs that count; 6 after them, since it needs the same facts. 5 is on its
own and can be done at any time.
