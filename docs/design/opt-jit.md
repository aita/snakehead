# An optimising tier for the VM's JIT: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), on the branch `claude/05-opt-jit` alone, off unless `SNAKEHEAD_VM_OPT` is set. It is for 0.5 or later and
changes nothing that [jit.md](jit.md) 9.10 decided. Point 2 there says that the optimiser waits for MIR's native back end and that the VM gets no
emitter of its own before: the emitter here is to measure with, and to be thrown away.

**Result.** One hot loop, compiled whole with its values in machine registers, takes half the time of today's JIT (typed code 2.0 times as fast,
dynamic code 1.9), and 1.1 to 1.2 times the time of the C++ path, where today's JIT takes 2.2. Code that it does not take is as
fast as before. **Loops that call small functions and methods, these taken in, are 3.5 to 3.8 times as fast as the JIT, at the time of the C++ path** (section 3).
It is 3,100 lines without a dependency, and takes about 80 to 130 µs a loop. What makes objects in every round is not taken yet.

## 1. What it does

| | |
|---|---|
| **unit** | a loop with the loops in it, entered at its head in the middle of a run, when all is in the VM's registers |
| **when** | a second count at each loop's head: after 1,000 rounds of compiled code the record is cleared, after 1,000 more the loop is compiled |
| **types** | from the typed instructions; from what the VM's registers hold at that moment; for two `Any`s from **the record** |
| **the record** | a byte for each dynamic arithmetic operation and comparison: a float came, an int beside a float, something else. Two ints write nothing |
| **middle** | SSA, blocks with parameters, tests with a state: the shape of the MIR note (`mir.md`, on another branch). Equal values made once; what a loop does not change, tests included, goes before it |
| **back end** | a linear scan over 10 integer and 14 float registers, x86-64 |
| **leaving** | always before an instruction. The exit writes back the VM registers that are not up to date, and the interpreter does the instruction. A loop's end goes on in the baseline's code |
| **code that is wrong** | after 200 failed tests it is dropped, and made again of the newer record; after four times never |

An `Any`'s int is held as 65536 times its value, so that the processor's overflow flag is the test for its 48 bits; a typed int stays its word.

No unit makes a real call, allocates or has a safe point. So the collector never sees a VM register that is not up to date, and there are no stack maps.

```bash
SNAKEHEAD_VM_OPT=1000 shvm prog.shbc         # ,stats ,dump (bytecode and SSA) ,fail=N ,nohoist ,norecord ,nocalls ,count ,lose
python bench/vm_jit/measure.py ... --opt 1000 --scale 3
python tests/vm_opt_test.py --shvm SHVM
```

Files: `runtime/vm/jit/opt.inc` (translation, passes), `opt_x86.inc` (registers, code); in the baseline the stencils `HEAD` and `HEAD_HOT`, and `RECORD`.

## 2. Speed: loops without calls

`bench/vm_jit/measure.py --opt 1000 --scale 3`, the fastest of 9 runs, milliseconds, warming up and compiling included. A shared virtual machine
with 4 CPUs, clang 18, CPython 3.14.6. **The machine is noisy**: `fib`, which has no loop, moves by 15% between columns.

| ms | interpreter | JIT | with the tier | C++ | CPython | JIT / tier |
|---|---|---|---|---|---|---|
| float_loop | 60.0 | 37.4 | 15.3 | 34.2 | 193.1 | 2.4 |
| int_loop | 89.9 | 12.5 | 7.0 | 7.4 | 564.6 | 1.8 |
| sieve | 127.0 | 54.7 | 36.5 | 27.8 | 558.6 | 1.5 |
| matmul | 271.4 | 90.1 | 49.4 | 43.1 | 1,271.6 | 1.8 |
| nbody | 76.4 | 22.2 | 9.5 | 5.5 | 307.7 | 2.3 |
| mandel | 10.9 | 3.4 | 1.9 | 1.5 | 41.9 | 1.8 |
| sor | 12.9 | 5.5 | 3.6 | 3.2 | 35.4 | 1.5 |
| dot | 2.1 | 0.9 | 0.3 | 0.2 | 7.1 | 3.0 |
| collatz | 7.9 | 2.8 | 1.2 | 1.3 | 19.8 | 2.3 |
| bubble | 5.1 | 1.6 | 0.8 | 0.6 | 16.9 | 2.0 |
| **without hints:** arith | 37.4 | 12.4 | 6.0 | 6.4 | 155.1 | 2.1 |
| dlist | 42.6 | 20.9 | 20.4 | 12.8 | 161.5 | 1.0 |
| dmandel | 10.5 | 3.2 | 1.8 | 1.4 | 34.8 | 1.8 |
| dsor | 12.8 | 4.7 | 3.4 | 3.1 | 32.0 | 1.4 |
| ddot | 2.2 | 0.9 | 0.4 | 0.2 | 6.4 | 2.3 |
| dcollatz | 8.6 | 2.3 | 1.2 | 1.1 | 18.4 | 1.9 |
| dbubble | 5.4 | 1.3 | 0.8 | 0.4 | 15.7 | 1.6 |
| ditems | 17.5 | 4.3 | 0.9 | 2.4 | 13.2 | 4.8 |

| geometric mean, the fastest runs (the medians) | JIT / tier | JIT / C++ | tier / C++ | CPython / tier |
|---|---|---|---|---|
| typed, 10 loops | 2.0 (1.9) | 2.2 (2.4) | 1.1 (1.3) | 22 (20) |
| without hints, 8 loops | 1.9 (2.1) | 2.2 (2.3) | 1.2 (1.1) | 15 (17) |

- **Why faster than C++** at `float_loop` and `ditems` was not looked into.
- **Not taken** then: `fib`, `dfib`, `words`, `objects`, `dobjects` (section 3 takes it), and nearly all of `aobench`: a call or a dict in every round. They take the JIT's time, within the noise.
  `objects` is where C++ is far ahead (1.4 ms against 33), by not making the objects.

**What each part gives:**

| without | |
|---|---|
| the record | `ditems` takes 5 times as long, no faster than the JIT: its values come out of lists that nobody knows the items of. **Everywhere else nothing changed**: the instructions and what the registers hold at the loop's head say it all. The record is for items, attributes and results |
| moving out of loops | `matmul` twice as long; the others 0 to 60% |

## 3. Small functions taken in

`bench/vm_jit/measure.py --opt 1000 --scale 2`, the fastest of 11 runs, milliseconds, the same machine. `calls.py` was written for this; `dobjects` was there before.

| ms | interpreter | JIT | with the tier | the tier without this | C++ | CPython | JIT / tier |
|---|---|---|---|---|---|---|---|
| smooth: a function with two ways out | 11.5 | 4.6 | 1.4 | 5.1 | 2.4 | 39.6 | 3.3 |
| dice: a random generator, a method that calls a method | 30.6 | 8.6 | 1.5 | 9.1 | 1.5 | 130.6 | 5.7 |
| nearest: a method of two objects | 4.6 | 1.6 | 0.5 | 1.8 | 0.2 | 11.7 | 3.2 |
| hail: a function in an inner loop | 11.5 | 3.5 | 1.0 | 3.7 | 1.0 | 26.5 | 3.5 |
| tally: two methods, one that writes fields | 13.5 | 4.2 | 1.2 | 4.2 | 1.1 | 29.8 | 3.5 |
| **without hints:** dsmooth | 13.3 | 4.3 | 1.4 | 4.2 | 2.4 | 36.7 | 3.1 |
| ddice | 34.0 | 7.9 | 1.7 | 7.4 | 1.5 | 112.2 | 4.7 |
| dnearest | 5.2 | 1.5 | 0.5 | 1.5 | 0.2 | 11.0 | 3.0 |
| dhail | 13.0 | 3.1 | 1.0 | 3.2 | 1.0 | 24.8 | 3.1 |
| dtally: objects out of a dict, their class not known | 29.5 | 8.0 | 1.5 | 7.5 | 1.7 | 28.8 | 5.3 |
| dobjects | 32.6 | 9.0 | 3.5 | 11.9 | 3.2 | 83.7 | 2.6 |

| geometric mean, the fastest runs (the medians) | JIT / tier | JIT / C++ | tier / C++ | CPython / tier |
|---|---|---|---|---|
| typed, 5 | 3.8 (3.8) | 4.1 (3.8) | 1.1 (1.0) | 33 (32) |
| without hints, 6 | 3.5 (3.5) | 3.8 (3.5) | 1.1 (1.0) | 28 (28) |

- **What is taken in**: a function of at most 150 words of bytecode and 64 registers, without a loop, a handler or a `yield`, that has compiled code already; four deep, 600 words a loop, no function
  in itself. `CALL`, and dynamic code's method calls. An instruction in it that the tier does not know is an exit, so a rare way may do anything.
- **How**: the callee's registers are where its frame's would be, so arguments need no copy; its bytecode is translated in the place of the call, and its `return`s meet behind it.
- **The classes come from the baseline's cells** (`DCALL`, `DGETATTR`, `DSETATTR`, `method_there`): one class met, one test of it, which goes before the loop where the object does not change. This is the
  record again, and here it is needed: without it `dtally` is not taken. An instruction that has met two classes is an exit.
- **An exit inside** writes the registers of all frames, then makes the frames as the calls would have pushed them. A frame made so has every register written, 0 where the value is not needed: the collector
  reads a variable's register by its type.
- **Room** for the frames, and so `RecursionError`, is asked for once, at the loop's entry.
- **A function defined anew, or a method that an object hides**, drops the code of the loops that have it in them. None runs at that moment, as a unit calls nothing; jit.md 9.5's change of return addresses is not needed.
- **Not taken**: calls by a vtable slot (`CALLV` keeps no record of the classes), of function values, natives but for `math.sqrt`, and `NEW`.

## 4. What it costs

| | |
|---|---|
| a compile | 60 to 130 µs a loop, the functions in it and refused ones included; the baseline's is 20 to 40 µs a function. Nothing was done to make it fast |
| its code | 350 to 930 bytes a loop |
| the count and the record, the tier on but compiling nothing | 4 to 5% (60 runs of 11 programs, geometric mean) |
| **the tier off** | no time that can be measured, but **the baseline's code of dynamic operations is larger**, 0 to 6% of a program's (`RECORD` is in the stencils either way), and the VM's text 179 KB, or 6% |

For that last reason **one check of `tests/vm_jit_test.py` fails** on this branch, with the tier off too: "functions defined anew, stats,30" allows the cache 512 bytes of growth, which was 491 and
is 539. Nothing leaks: the freed places are used again as before. The check was left as it is. Stencils with and without `RECORD` would end it.

## 5. Is it right?

| what | result |
|---|---|
| `tests/vm_opt_test.py`: random loops in loops over ints, floats, lists and `Any`s at their limits, half of the programs with functions and methods, in 8 ways (at once, late, tests failing on purpose, without each part) against the interpreter | 980 programs the same, 20 too slow to compare; some 2,000 more with earlier builds |
| its two fixed programs: tracebacks through four functions taken in, the recursion limit, a method hidden or of another class between two runs, objects made right after an exit, a big int inside | the same |
| the same with one register left out of each exit, on purpose | 60 of 60 programs noticed |
| 1,685 programs of `tests/corpus`, `tests/cases` and `tests/vm/cases`, 4 ways, two of them with failing tests, against the JIT without the tier | all the same; 106 do not compile for the VM, 3 differ from themselves |
| `tests/vm_jit_test.py` with the tier on at once | the one check above |

**One error was found by the corpus alone**: a cell noted under the wrong instruction, which crashed 8 programs with unions while the random ones all passed. Both kinds of test are needed.

**One was found by reading**, in the tracing experiment that began from this one: the loop's end goes on in the baseline's code, which may hold a value by the name of a register that nobody reads any more while another
has it too. The exit did not write such a register, so the baseline could take an old value. Programs of the corpus come to that place, though none gave a wrong result. `state_on` writes it now, and 1,685 programs of the corpora and 591 random ones were run again.

**Not tested**: AddressSanitizer; the stress collector, under which the tier never runs, as every loop's head has a safe point due; the VM inside a compiled program; threads, for which the
second count and the record are written without care; other processors.

## 6. What this says for the plan (**[Proposed]**)

1. **Step 4 of jit.md 9.9 is worth its place**: about a factor of 2 on loops over numbers, for dynamic code as for typed, and little is left to C++ after it. Moving values into registers gave that, with two passes.
2. **Leaving was the easy part here.** "Before an instruction, all in VM registers" made exits less than 100 lines, and failing tests on purpose with random programs is a good check of them. Frames of functions taken in added some 60.
3. **The record can be small**: arithmetic, comparisons, and the cells that are there. It matters where values come out of lists and objects.
4. **Steps 3 and 4 belong together**: on a loop that calls, step 4 alone gives nothing, and with both it is at C++'s time. A record of classes at `CALLV` would come next, being small.
5. **After that, objects not made** (`objects`: C++ 1.4 ms, the JIT 33; `aobench`), which needs an exit that makes them. It is the largest gap left, and the hardest part so far. Allocation as a call within a unit
   would be a smaller step, but brings the collector into it.
6. **What moves to MIR**: the translation, the types, states and exits, and the test. What does not: `opt_x86.inc` (1,200 lines), and the data structure. A back end of MIR in Python would have to compile a loop in some
   100 µs to 1 ms, compiled itself; that is the number to measure first.

**Another way to a back end**, if MIR's is long in coming: this one kept (x86-64 alone; arm64 again by hand), or a library. None was added or measured, and each needs the owner's word.
