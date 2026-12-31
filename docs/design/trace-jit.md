# A tracing tier for the VM's JIT: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), on the branch `claude/05-trace-jit` alone, off unless `SNAKEHEAD_VM_OPT` has `trace` in it. It changes nothing
that [jit.md](jit.md) 9.10 decided. It is a tier above today's JIT, which stays as it is, and shares its translation and back end with the loop
tier of [opt-jit.md](opt-jit.md), called "the loop tier" here.

**Result.** A loop is translated along the ways that were seen through it, not whole. **Objects that a loop makes and drops are not made any more:
`objects` takes 1.4 ms, where the JIT and the loop tier take 36 to 37 and C++ 1.1.** `aobench` takes 37% of the JIT's time once it runs for a third of a second. On loops
that the loop tier takes already the two are within 10% of each other. A loop with six even branches is the bad case: 1.3 times the loop tier's time, though half the JIT's.
**The proposal is one upper tier that has both** (section 6).

## 1. What it does

| | |
|---|---|
| **record** | a loop is hot after 1,000 rounds of compiled code. The interpreter then runs one round, and notes each instruction and what came to it: an int, a float, or an object's class |
| **unit** | that way as a line. The other side of a branch is an exit; a call, by a class's table too (`CALLV`), goes into the function, up to 30 deep and 1,500 instructions a way |
| **more ways** | an exit taken often is recorded from there on, and the loop made again with both ways in it: a tree whose branches meet at the loop's head. Values stay in registers, as no way is a piece of code of its own |
| **loops around** | the way out of an inner loop, through the outer one and back to the inner head is one more way, and gives the unit a head for each loop |
| **another class** | at a call or a field, one more way as well, which begins with that instruction again |
| **objects** | `NEW` and small tuples are values, one a field. One is made where it goes anywhere else (a list, a real object's field, a function of the VM's), or by an exit that needs it |
| **carried over a round** | the first round is a copy of its own before the loop; the head then has a parameter for each field |
| **the VM's own functions** | dicts by str and int, strs, `math`, `random`: called from the unit, their operands in VM registers |
| **when it is made again** | an exit counts 50 times, and more the longer the last compile took; other exits that are nearly there are recorded first |

Files: `runtime/vm/jit/trace.inc` (the record, the ways, the objects, leaving), hooks in `opt.inc`, calls and exits in `opt_x86.inc`, five lines in `vm.cpp`.
No dependency was added.

```bash
SNAKEHEAD_VM_OPT=1000,trace shvm prog.shbc     # ,stats ,dump ,fail=N ,lose as in opt-jit.md; ,side=N ,nosides ,noobjects ,nopeel
python bench/vm_jit/measure.py ... --opt 1000,trace --opt 1000 --scale 3
python tests/vm_opt_test.py --shvm SHVM --trace
```

## 2. Speed

`bench/vm_jit/measure.py --opt 1000,trace --opt 1000 --scale 3`, 11 runs in turns, a shared machine with 4 CPUs, clang 18. The fastest run in milliseconds, compiling included;
the medians are within 12% of these. `ways.py` was written for this. It has the last seven rows.

| ms | interpreter | JIT | loop tier | **tracing** | C++ | JIT / tracing |
|---|---|---|---|---|---|---|
| **objects** | 77.5 | 36.2 | 37.2 | 1.4 | 1.1 | 25.9 |
| nbody | 68.5 | 20.2 | 7.0 | 6.2 | 5.1 | 3.3 |
| matmul | 271.9 | 94.3 | 40.6 | 38.7 | 34.5 | 2.4 |
| sieve | 121.7 | 49.2 | 29.3 | 29.4 | 18.8 | 1.7 |
| collatz | 7.2 | 2.2 | 1.1 | 1.0 | 1.0 | 2.2 |
| bubble | 4.8 | 1.4 | 0.7 | 0.9 | 0.5 | 1.6 |
| mandel | 9.0 | 3.0 | 1.6 | 1.8 | 1.2 | 1.7 |
| fib | 35.4 | 10.6 | 10.5 | 10.5 | 7.2 | 1.0 |
| words | 44.9 | 32.5 | 33.8 | 32.0 | 11.4 | 1.0 |
| bintrees | 75.2 | 34.9 | 34.8 | 30.7 | 18.4 | 1.1 |
| dropped: made and dropped in a round | 48.2 | 23.2 | 23.9 | 1.0 | 0.6 | 23.2 |
| carried: into the next round | 72.6 | 36.4 | 36.6 | 2.2 | 1.9 | 16.6 |
| stored: each is kept | 35.7 | 17.0 | 17.6 | 5.9 | 0.3 | 2.9 |
| one_class: a method by the class's table | 14.2 | 4.0 | 4.0 | 1.7 | 1.4 | 2.4 |
| two_classes, mixed | 14.1 | 4.1 | 4.1 | 2.4 | 1.6 | 1.7 |
| tuples: a pair returned | 19.5 | 9.9 | 9.7 | 1.5 | 1.8 | 6.6 |
| six_branches, each even (measured again, see below) | 55.3 | 35.3 | 12.8 | 16.8 | 11.6 | 2.1 |

| geometric mean, the fastest runs (the medians) | JIT / tracing | loop tier / tracing | tracing / C++ |
|---|---|---|---|
| typed loops, 10 | 2.0 (2.0) | 0.96 (0.94) | 1.2 (1.2) |
| loops without hints, 8 | 1.9 (1.9) | 0.91 (0.91) | 1.2 (1.2) |
| loops that call, typed, 5 | 3.5 (3.6) | 0.96 (0.98) | 1.0 (1.0) |
| the same without hints, 6 | 3.9 (3.9) | 0.96 (0.99) | 0.9 (0.9) |
| `objects`, `dropped`, `carried`, `tuples` | 16 (16) | 16 (16) | 1.2 (1.2) |
| 21 short parts (`mixed.py`, `exits.py`, `excs.py`) | 1.0 (1.0) | 0.98 (0.98) | 2.1 (2.0) |

- **Below 1 the loop tier is faster**: by 4 to 9% on what it takes. Some of these run for 1 ms, where a second and third compile show.
- **`six_branches` was unfair at first**: the loop tier did not know `TRUTH` of an int. With that added it takes 12.8 ms and tracing 16.8, in a second measurement (9 runs), whose numbers the table has.
- **The worst for tracing against the JIT** are short parts: `factorials` 0.82, `exceptions` 0.83, `here` 0.87. They run for 2 to 5 ms, and a compile is never paid back.
- **aobench** has to run long enough, as its units are large:

| ms, the fastest of 9 (48: of 11) | JIT | loop tier | tracing | C++ |
|---|---|---|---|---|
| 48 × 48 | 20.5 | 21.4 | 21.9 | 4.2 |
| 96 × 96 | 80.3 | 83.3 | 40.0 | |
| 192 × 192 | 320.9 | 326.6 | 118.3 | 67.8 |

- **CPython 3.14** was run on `ways.py` alone: 129 ms for `dropped`, 194 for `carried`, 42 for `tuples`.

**What each part gives** (the fastest of 9, ms):

| | tracing | objects always made | no copy of the first round | the first way alone |
|---|---|---|---|---|
| dropped | 0.9 | 11.0 | 0.9 | 0.9 |
| carried | 2.2 | 23.8 | 11.3 | 2.2 |
| tuples | 1.5 | 10.2 | 1.6 | 1.5 |
| two_classes | 2.3 | 2.4 | 2.3 | 4.8 |
| six_branches | 16.8 | 16.9 | 16.6 | 30.7 |
| aobench 192 | 118 | 185 | 117 | 203 |

So on `dropped` and `carried` going through the calls gives a factor of 1.5 to 2, and not making the objects one of 11 more. `tuples` gains from the second alone. `aobench` needs the further ways most.

## 3. What it costs

| | |
|---|---|
| **the tier off** | 0.3 to 0.6% against the branch it began from (31 runs of 6 programs), which is within the noise. The interpreter tests for a record only where it enters or leaves compiled code |
| on, but compiling nothing | 1.5% |
| **recording** | 45 to 70 ns an instruction in the larger records, 20 to 460 µs a program. A round is recorded once a way |
| **compiling** | 60 to 120 µs a unit for small loops; 0.6 to 2.7 ms a program, 1.5 to 6 times the loop tier's. **aobench: 21 ms in 21 compiles**, 13 times |
| **code** | 750 to 1,000 bytes a compile for small loops, 1.6 to 2.4 times the loop tier's a program. nbody 27 KB, against 2. aobench 605 KB made in all, of which each new unit takes the place of the last |
| size | 1,160 lines, and some 600 in the loop tier's files; the VM's text 94 KB larger than the loop tier's |

Making the whole loop again for each way is what costs: the time grows with the square of the ways. Recording several before each compile took `aobench` at 48 from 29 ms to 22.

## 4. Is it right?

| what | result |
|---|---|
| `tests/vm_opt_test.py --trace`: random programs in 9 ways, half of them with objects dropped, kept, shared by two names, stored, compared, linked, in tuples, of two classes | with the last build 295 the same, 7 too slow to compare; about 750 with the builds before it |
| the same on the mini collector with an arena of 1 MB | 461 the same, 100 of them with the last build |
| each exit made wrong on purpose (`,lose`) | 62 of 62 noticed |
| 1,673 programs of the corpora, 2 ways, both collectors | 1 differs, 3 differ from themselves |
| `tests/vm_jit_test.py` | off, and with `1000,trace`: the one failure of the branch it began from. With `1,trace,side=1`: 5 checks of how often code is left and of the cache's size |
| the loop tier's own random programs | 99 the same, 3 too slow |

**The one that differs** is `gc_module`, which makes garbage and waits for the collector. The garbage is not made any more, so no collection comes.

- **The collector.** The incremental one never runs inside an allocation, so a unit that allocates asks at each round whether a step is due, and leaves. The mini one may run there: what lives in registers is on the stack
  meanwhile, which it scans. A unit that stores into the heap does not begin while the collector marks.
- **The corpora found what random programs did not**, again: 13 programs crashed over one table read by a function called instead of the loop's own.
- **An error that the loop tier may have too** (`05-opt-jit`): the baseline's code may take a value from a register that nobody reads any more, as another has it too. An exit that skips dead registers then gives it an
  old value. It showed here at exits in the middle of a loop; `state_on` writes such a register. It was not seen to happen there.

**Not tested**: AddressSanitizer (its headers are not on this machine; the containers' own checks were on), the stress collector, threads, a VM inside a compiled program.

## 5. What it does not do

- **Recursion**: `fib` has no loop, so nothing is recorded.
- **Ways do not join** before the head. Six branches make 64 ways, of which 24 are taken.
- **A number of another type** at one place makes the whole unit be recorded anew, not a way of its own.
- **Loops in functions called**: up to 200 rounds are unrolled. A loop beside the inner one is a unit of its own, reached through the VM's registers.
- **Function values, generators, dicts by other keys**, and classes that record which fields are set: the way ends there.
- `words` gains nothing, as its time is in the dict. `stored` is far from C++, as each allocation is a call.

## 6. Loops, ways, or both? (**[Proposed]**)

| | whole loops | recorded ways |
|---|---|---|
| loops over numbers | the same, 4 to 9% ahead | the same |
| many even branches | **1.3 times as fast** | the same code many times |
| objects, tuples, large functions, methods by class | refused as built | **up to 26 times the JIT's speed** |
| compile time and code | **small** | 1.5 to 6 times as much, more for large loops |
| what it needs to know | the baseline's record of types, its cells | the record of one round has it all, but for the cells |

**Both, as one tier: a loop's unit made of the ways that were seen, joined where they meet.**

1. **The gain is not from the line as such.** It is from what a record says: which sides are never taken (they become exits, so nothing escapes there), which function a call reaches, which classes come. Leaving a
   side out is what lets an object stay unmade.
2. **The loss is from the line**: ways that part and never meet again. The loop tier has the join already. An object not made would have to be the same on both sides there, or be made, as at a loop's head today.
3. **There is no need for two translators.** The two drivers here share the translation, the passes, the registers and the exits, as `mir.md` 4 plans. Tracing added 1,160 lines of its own.
4. **Order**: the loop unit first, with the record of a round as its guide; then objects; then joins of ways.
5. **What to measure first**: the join, on `six_branches` and `aobench`. It should end most of the compile time and the code size too, but that is a guess: it was not built.
6. **For MIR**: an exit's state has to list objects to make, with fields that may be such objects themselves. The record needs no change to the bytecode, and the baseline's `RECORD` is not needed with it.

The first compile matters for short programs: 1,000 rounds and then 1,000 more is what the loop tier waits, tracing waits 1,000. Neither number was tuned.

## 7. Is it worth taking in? (**[Proposed]**)

The owner's measure: taken in if it is much faster for what it costs; 0.5 has promised no more than a middle tier.

| | loop tier alone | with tracing on top |
|---|---|---|
| loops over numbers, against the JIT | 1.9 to 2.1 times | the same |
| loops that call small functions | 3.7 to 4.0 times | the same |
| objects dropped, tuples | nothing | 16 times |
| aobench, 0.3 s of it | nothing | 2.7 times |
| short programs, recursion, strs, dicts, generators | nothing | nothing, and up to 18% slower |
| lines, tests left out | 3,200 | about 1,800 more |
| the VM's text | 179 KB | 94 KB more |
| compiling, a program | 0.4 to 1.6 ms | 0.6 to 2.7 ms, aobench 21 ms |
| upkeep | a translation of each instruction beside the stencils and the interpreter; x86-64 by hand | the same translation; exits that make objects, and what the collector may see |
| not tested | AddressSanitizer, the stress collector, threads, a VM within a program | the same |

- **For 0.5: the loop tier's way first**, on the back end that is chosen. It gives most of the speed for the least, on the most programs.
- **Tracing as it is: not to be taken in.** Its gain is large but for programs that make small objects in hot loops, and compiling has no bound that suits a short program.
- **What to keep of it**: the record of a round, exits that make objects, objects as values. They fit the loop unit of section 6, and are worth a second look there, after 0.5 if the time is short.
- The benchmarks above are small and chosen for this. **On 32 public programs** (are-we-fast-yet and pyperformance, measured later for `bytecode-opt.md` on `claude/05-bytecode-opt`; the fastest of 5) tracing is 1.24 times as
  fast as the JIT without hints and 1.64 times with, the loop tier 1.17 and 1.32. Tracing ranges from 0.77 (Richards and Storage with hints) to 4.2 times, the loop tier from 0.94 to 3.0. So its gain on whole
  programs is real, and so is what it can cost; why those two get slower was not looked into.
