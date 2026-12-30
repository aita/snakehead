# An optimising tier for the VM's JIT: an experiment

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), on the branch `claude/05-opt-jit` alone, off unless `SNAKEHEAD_VM_OPT` is set. It is for 0.5 or later and
changes nothing that [jit.md](jit.md) 9.10 decided. Point 2 there says that the optimiser waits for MIR's native back end and that the VM gets no
emitter of its own before: the emitter here is to measure with, and to be thrown away.

**Result.** One hot loop, compiled whole with its values in machine registers, takes half the time of today's JIT (typed code 2.0 times as fast,
dynamic code 1.9), and 1.1 to 1.2 times the time of the C++ path, where today's JIT takes 2.2. Code that it does not take is as
fast as before. It is 2,700 lines without a dependency, and takes about 80 µs a loop. It takes no loop that calls a function: that is the next step.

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

No unit calls, allocates or has a safe point. So the collector never sees a VM register that is not up to date, and there are no stack maps.

```bash
SNAKEHEAD_VM_OPT=1000 shvm prog.shbc         # ,stats ,dump (bytecode and SSA) ,fail=N ,nohoist ,norecord ,count ,lose
python bench/vm_jit/measure.py ... --opt 1000 --scale 3
python tests/vm_opt_test.py --shvm SHVM
```

Files: `runtime/vm/jit/opt.inc` (translation, passes), `opt_x86.inc` (registers, code); in the baseline the stencils `HEAD` and `HEAD_HOT`, and `RECORD`.

## 2. Speed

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
- **Not taken**: `fib`, `dfib`, `words`, `objects`, `dobjects`, and nearly all of `aobench`: a call or a dict in every round. They take the JIT's time, within the noise.
  `objects` is where C++ is far ahead (1.4 ms against 33), by not making the objects.

**What each part gives:**

| without | |
|---|---|
| the record | `ditems` takes 5 times as long, no faster than the JIT: its values come out of lists that nobody knows the items of. **Everywhere else nothing changed**: the instructions and what the registers hold at the loop's head say it all. The record is for items, attributes and results |
| moving out of loops | `matmul` twice as long; the others 0 to 60% |

## 3. What it costs

| | |
|---|---|
| a compile | 75 to 90 µs a loop, refused ones included; the baseline's is 20 to 40 µs a function. Nothing was done to make it fast |
| its code | 350 to 750 bytes a loop |
| the count and the record, the tier on but compiling nothing | 4 to 5% (60 runs of 11 programs, geometric mean) |
| **the tier off** | no time that can be measured, but **the baseline's code of dynamic operations is larger**, 0 to 6% of a program's (`RECORD` is in the stencils either way), and the VM's text 154 KB, or 5% |

For that last reason **one check of `tests/vm_jit_test.py` fails** on this branch, with the tier off too: "functions defined anew, stats,30" allows the cache 512 bytes of growth, which was 491 and
is 539. Nothing leaks: the freed places are used again as before. The check was left as it is. Stencils with and without `RECORD` would end it.

## 4. Is it right?

| what | result |
|---|---|
| `tests/vm_opt_test.py`: random loops in loops over ints, floats, lists and `Any`s at their limits, in 7 ways (at once, late, tests failing on purpose, without passes) against the interpreter | 988 programs the same, 12 too slow to compare |
| the same with one register left out of each exit, on purpose | 60 of 60 programs noticed |
| 1,685 programs of `tests/corpus`, `tests/cases` and `tests/vm/cases`, 4 ways, two of them with failing tests, against the JIT without the tier | all the same; 106 do not compile for the VM, 3 differ from themselves |
| `tests/vm_jit_test.py` with the tier on at once | the one check above |

**Not tested**: AddressSanitizer; the stress collector, under which the tier never runs, as every loop's head has a safe point due; the VM inside a compiled program; threads, for which the
second count and the record are written without care; other processors.

## 5. What this says for the plan (**[Proposed]**)

1. **Step 4 of jit.md 9.9 is worth its place**: about a factor of 2 on loops over numbers, for dynamic code as for typed, and little is left to C++ after it. Moving values into registers gave that, with two passes.
2. **Leaving was the easy part here.** "Before an instruction, all in VM registers" made exits less than 100 lines, and failing tests on purpose with random programs is a good check of them. Inlined frames will make it harder.
3. **The record can be small**: arithmetic, comparisons. It matters where values come out of lists and objects, so attributes and results come next (the cells have the classes already).
4. **Calls come first now**, before better code: 5 of the 11 parts of `typed.py` and `dyn.py` are not taken, all for calls. Either small functions inlined (step 3), or a unit that can call and go on.
5. **What moves to MIR**: the translation, the types, states and exits, and the test. What does not: `opt_x86.inc` (1,150 lines), and the data structure. A back end of MIR in Python would have to compile a loop in some
   100 µs to 1 ms, compiled itself; that is the number to measure first.

**Another way to a back end**, if MIR's is long in coming: this one kept (x86-64 alone; arm64 again by hand), or a library. None was added or measured, and each needs the owner's word.
