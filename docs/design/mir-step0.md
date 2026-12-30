# Step 0 of MIR: one thin path to the end

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment, done** (2026-12-30), on the branch `claude/05-mir-step0` alone, off unless `SNAKEHEAD_VM_MIR` is set. It is step 0 of the MIR
note (`mir.md`, section 8, on another branch). Its code is thrown away; this page is what stays. Nothing decided in SPEC.md or [jit.md](jit.md) 9.10 changes.

**Result.** The whole way was built for loops over ints and floats: bytecode, MIR, x86-64, run in `shvm`, 1,700 lines of typed Python and 200 of C++.

| question | answer |
|---|---|
| **O1** What runs the compiler in the VM? | The Python, compiled by Snakehead and **linked into shvm**, with a runtime and a heap of its own. No process beside it is needed |
| **O2** Is it fast enough? | **Yes.** 51 µs a loop where 300 are compiled, against 54 for the C++ experiment. The first one takes 0.2 to 0.3 ms |
| Is its code fast? | `int_loop` 1.7 times as fast as today's JIT, `float_loop` 2.8 times: the C++ experiment's speed, within the noise |
| Is it right? | The interpreter's results, with every guard failing in turn, on 1,466 random programs and 1,678 of the repository's |

So a back end in Python is fit for a JIT, as far as this path shows. What it does not show is in section 6.

## 1. What was built

| step | what it does | lines |
|---|---|---|
| bytecode to MIR | the loop at a pc (or all that is reached from there), blocks, how each register is read next, SSA with block parameters | 580 |
| lowering | `py.int.add` and its like to machine integers behind guards; which ints are known to be small; dead code | 200 |
| x86-64 | immediates, a linear scan with spills, exits, bytes | 740 |
| the data structure, its text | one for MIR and LIR | 170 |
| the C++ at the border | numbers in, bytes and relocations out; the way in is a stencil at the loop's head, as in the C++ experiment | 200 |

- **Taken:** loops over `int` and `float` with `+ - *`, `& | ^`, `%` by a power of two, `float(i)`, comparisons, loops in loops. Any other instruction is an exit; a
  loop that cannot get round without one is refused.
- **An exit is before an instruction**, writes the VM registers that are not up to date, and answers the pc. The interpreter goes on. After 200 failed guards the code is dropped for good.
- **No call, no allocation in a unit**, and a poll at each way back.

## 2. In the VM (O1)

**How.** Snakehead writes the compiler's C++. That, a small shim and the runtime's own sources are compiled again, joined by `ld -r`, and `objcopy` hides
every symbol but one function. So shvm has two copies of the runtime that know nothing of each other, and the compiler's objects are never on the program's heap:
in a program that had 300 loops compiled, `heap_info()` was the same to the byte with and without.

| | |
|---|---|
| shvm's text | 3.19 MB without, **4.45 MB with** (4.07 with `-Oz`: 26.9 ms for 300 loops where `-O3` took 26.7, both before the collection below was added) |
| of it, the compiler | 0.23 MB. The rest is its runtime: 0.5 MB of that is operations on `Any`, which the compiler never uses. Why the linker keeps them was not looked into |
| memory | its heap has to be told to collect (`collect_step()` after each compile). Without, 300 loops left 23 MB and took 26.7 ms; with it, no growth was seen and they took 15.4, as the pages are used again |
| calls | lists of numbers are copied in and out: the function's code and the image's **whole** table of constants. Fine here; a large image needs a view of them |

*Not tried:* the compiler on shvm's own runtime. It would add 0.2 MB in place of 1.25, but put its objects on the program's heap. Nor macOS and Windows, whose linkers do this another way,
nor a compile on another thread.

## 3. Time to compile (O2)

Compiled by Snakehead with `--release`, clang 18, a shared virtual machine with 4 CPUs (2.1 GHz), microseconds. Medians of 1,000 runs in one process:

| unit | values | bytecode to MIR | lowering | x86-64 | all | the first run |
|---|---|---|---|---|---|---|
| `float_loop` | 19 | 4.7 | 1.6 | 4.4 | **11** | 29 |
| `int_loop` | 30 | 6.9 | 2.1 | 5.9 | **15** | 105 |
| made, 64 lines in the loop | 336 | 62 | 17 | 45 | 132 | 198 |
| made, 256 lines | 1,296 | 274 | 69 | 261 | 664 | 639 |

- **About 0.4 to 0.6 µs a value, and nearly linear.** One run in a hundred takes 75 µs and more for the small ones: a collection of its own, or the machine.
- **In shvm it is colder.** The two loops of `two.shbc` take 245 to 370 µs together, the first 180 to 270 of it, in which the runtime starts. The C++ experiment takes 90 to 120 for the same two.
  Over 300 loops, one after the other, both take the same: 15.4 ms and 16.1 ms.
- `int` of any size in the compiler (`--int big`, the default) costs 20 to 45% more than `--int 64`.
- CPython takes 140 to 270 µs for these two loops, after warming up.

**Names or numbers.** Here a value is a number. The library in `backend/snkbe` names values by strings; compiled the same way it takes 0.16 µs to build an instruction, 0.5 to verify one, 1.6 to parse one
(97 instructions of `kernels.mir`, `int` of any size). Building with names is affordable, then. Verifying costs as much for an instruction as this whole path does for a value.

## 4. Speed of the code

`bench/vm_jit/typed.py 3`, the fastest (and the median) of 9 runs, milliseconds, compiling included:

| ms | interpreter | JIT | **MIR** | C++ experiment | C++ | JIT / MIR |
|---|---|---|---|---|---|---|
| int_loop | 88.5 (114.6) | 14.5 (16.6) | **8.5** (10.9) | 7.4 (8.0) | 7.4 (11.2) | 1.7 (1.5) |
| float_loop | 61.7 (82.4) | 37.5 (47.5) | **13.5** (17.1) | 16.3 (17.1) | 38.6 (41.1) | 2.8 (2.8) |

The other five parts are not taken and run at the JIT's speed, within the noise (up to 20% here).

**What made `int_loop`'s code short.** The first code that worked had about 40 instructions a round, it has 27 now (what that gave in time was not measured by itself). Nearly all of it was in what an exit keeps alive:

- **An add done in place is undone by its exit** (`sub` in the cold code), so the old value needs no register of its own.
- **What is dead behind the loop** has to be known. The first version took it that an exit reads every register, so dead temporaries went round the loop.
- **An exit block belongs right behind its branch** for the register allocator, though its code comes last. At the end of the order it kept values alive through the whole loop.
- A test for a bit without a register for the result.

## 5. Is it right?

| what | result |
|---|---|
| the two loops, on 24 inputs each (NaN, 2^40, 2^90, no round at all): each guard failing in turn, always or every 2nd, 8th or 64th time, with 1, 3 and all registers | 147 ways, all the interpreter's output |
| 1,500 random programs, after the error below was mended, of loops in loops, ints at their limits, 10 ways each | 1,466 the same, 34 too slow to compare |
| 1,794 programs of `tests/corpus`, `tests/cases` and `tests/vm/cases`, 3 ways, one with failing guards, against the JIT | 1,678 the same, 10 differ from themselves, 106 do not compile for the VM. **It covers little**: most of their loops hold a list or a call and are refused (1,109 of 1,128 in a sample of 56 programs) |
| one register left out of each exit, on purpose | 53 of 55 programs noticed |

**One error was found, by 1 of the first 1,000 random programs**, after the two loops and the corpus had passed: a constant's register was used again within a loop. The allocator took it that a loop's blocks all come before
its last edge back. In reverse postorder a loop *within* may come after it. The abstract CPU with few registers (`lir.md`, section 5) would have shown it sooner.

**Not tested:** AddressSanitizer, the stress collector, a unit entered at a function's start (the front end can, the VM never asks), another processor.

## 6. What this says for the plan (**[Proposed]**)

1. **O1: link the library in.** The other way, C++ written from a table, is not needed for speed. The table stays free to serve people who write back ends.
2. **O2: numbers in memory, names in a side table**, as the MIR note proposes for step 1; and a verifier that is off in the JIT, but for tests. A budget to hold each step to: **1 µs a value for everything**. This path
   used half. Verified, named and with more passes it would be about 2 to 3 (*an estimate*), still under a millisecond for a loop of 300 values.
3. **The time to watch is the first compile**, not the later ones: 0.2 to 0.3 ms, mostly the second runtime's start and cold caches. Compiling on another thread (jit.md 9.9, step 7) hides it.
4. **A guard on a flag is one instruction** in MIR's lowering. The note writes `r, over = add_ovf(a, b); spec::guard(eq(over, 0))`. Here the two were fused from the start, since x86 has the flag only right behind the add. As two,
   selection has to find the pair again, and nothing may come between them. Proposed: `add_ovf` with a state is an op of its own.
5. **States need "undo".** An exit that computes an old value back is worth a register in each such add. The table of a target should say which instructions can be undone.
6. **Liveness needs every opcode's reads**, also of those that are not translated. The C++ experiment has that table; the bytecode's own definition (`opcodes.def`) should.
7. **`LOADK`'s missing tag did no harm**: how the register is read next says whether the constant is a float. The constants' tag of the note's step 2 is then wanted for checks, not for this.
8. **The order of blocks is a property**: "a loop's blocks are together". Reverse postorder does not give it, so it is the pass manager's to require.
9. **Random programs come before the corpus** in each step. For loops over numbers the corpus says little.

### What it does not show

- **Objects, lists, `Any`, calls.** The C++ experiment has them, in 3,100 lines against 1,700. What they cost to compile here is not known.
- **Whether the layers cost more**: extensions as macros, a general form, `spec::choose`, a verifier. This path had none, and point 2 is a guess until step 3 or 4 is measured.
- **What 1.25 MB means where size counts.** The VM's JIT is for desktops alone, and a program that holds the VM grows by 3 MB already ([vm-in-programs.md](vm-in-programs.md)).

## 7. Is it worth taking in? (**[Proposed]**)

The owner's measure: taken in if it is much faster for what it costs. Beside it the C++ experiment (`opt-jit.md`, on the branch `claude/05-opt-jit`; its figures are that page's):

| | this path | the C++ experiment |
|---|---|---|
| gain over today's JIT | 1.7 and 2.8 times, on two loops | 2.0 on typed loops, 1.9 on dynamic ones, 3.5 to 3.8 on loops that call small functions |
| what it takes | ints and floats alone: 19 of 1,128 loops in a sample of the corpus | lists, `Any`, fields, small functions and methods too; not what makes objects |
| lines | 1,700 of Python, 200 of C++ | 3,100 of C++ |
| VM's text | + 1.25 MB (0.88 with `-Oz`) | + 0.18 MB |
| a compile | 51 µs over 300 loops, 0.2 to 0.3 ms the first | 54 µs over the same 300 |
| to keep up | the VM's build needs Snakehead's compiler, and a second copy of the runtime; Linux's linker so far | a second set of passes and an x86-64 emitter that only the JIT uses |
| not checked | lists, calls, `Any`; AddressSanitizer, the stress collector, other processors | the last three |

- **This code: no.** It is fast on too few loops, and was made to be thrown away.
- **MIR as the way to the optimiser: yes, but its gain comes late.** Nothing here speaks against it in speed or compile time. The gain on real programs begins when lists, calls and `Any` are in it, steps 3 to 6 of the note.
- **If 0.5 is to have the gain, the C++ experiment is the nearer one.** It has the breadth now. But it is the emitter of the VM's own that [jit.md](jit.md) 9.10, point 2, rules out before MIR's back end, so that is the owner's to decide.

## 8. Registers as Go gives them

Asked for after the report: a second allocator, `backend/step0/goralloc.py` (`SNAKEHEAD_VM_MIR=1000,go`), beside the linear scan. It follows Go's `regalloc.go`, written from what is known of it,
not from its source: one walk forward over SSA, block by block; the value whose next use is farthest gives its register up; a value is stored at most once, where that dominates its reloads and in no deeper loop than
it is made in; a constant is made again and not stored; the edges into a block get the moves that make their registers the same.

| not as in Go | |
|---|---|
| left out | a value in two registers at once; places on the stack shared by values that do not meet |
| added | what the unit found in a VM register is reloaded from there and never stored; an exit's state counts as a far use, and reads its value where it is |

**The loops** (`press.py` was made for this: more values than registers, loops in loops, a rare branch). Instructions of the loop with all its branches, and reads and writes of the stack or the VM's registers among them;
milliseconds, the fastest (and the median) of 25 runs in a random order:

| | scan: instructions, memory | Go's: instructions, memory | JIT | scan | Go's |
|---|---|---|---|---|---|
| int_loop | 27, 0 | **24**, 0 | 18.5 (26.8) | 8.1 (13.0) | 9.2 (11.7) |
| float_loop | 13, 0 | 13, 0 | 25.0 (32.2) | 9.0 (12.3) | 9.1 (11.7) |
| 16 ints in a ring | 83, 17 | **69**, 13 | 25.4 (31.7) | 7.9 (11.3) | 8.0 (11.2) |
| 20 floats in a ring | 164, 62 | **111**, 23 | 16.1 (21.8) | 8.3 (12.2) | **6.1** (8.7) |
| a loop in a loop | 79, 7 | **71**, 9 | 17.3 (23.5) | 7.0 (9.9) | 7.3 (9.8) |
| a rare branch | 68, 3 | **58**, 4 | 9.2 (12.1) | 5.6 (7.3) | 5.5 (7.4) |

**Its price** is the compile: the whole way takes 1.4 to 2 times as long (`int_loop` 17 to 25 µs with the scan, 34 to 43 with this), and more in long functions (1,297 words: 0.7 to 1.0 ms against 1.8 to 2.8). What is
live is kept for each block, so time grows with blocks times values. It is 660 lines, the scan 110.

- **Shorter code, but only one loop is faster.** Where registers suffice, the moves it saves cost the processor next to nothing. Where they do not, it wins: 1.4 times on the floats.
- **Why the scan loses there:** it gives a whole life to the stack, and takes the longest. That was the constant 0.5, read 40 times a round.
  A weight (`,weight`: reads by loop depth, over the length of the life) brings the 20 floats from 164 instructions to 133, half of the way to Go's 111; the other loops hardly change. Its time is not measured yet.
- **Constants had to be one value each** first (now done for both). Before, 0.5 was 40 values, and making them again in the loop cost more than it saved: 181 instructions, 30% slower than the scan.
- **Reloading from the VM's registers** made no difference that could be measured. It saves a store before the loop.
- **A register wished for by the loop's next round** (Go's "desired registers") changed no instruction in these six loops. It stayed in.

**Is it right?** The tests are under way; the first 100 random programs and the two loops, each guard failing in turn, gave the interpreter's results.

**[Proposed]** For the JIT the linear scan stays, with a weight by loop depth. Go's way is worth its time in code that is compiled ahead, or in a loop that runs very long. Where it would show in a JIT is a loop with **calls**, which empty the registers: a scan
over whole lives puts each value that lives across one on the stack for good, and this one only around it. Step 0 has no calls, so that is to be measured in step 6 of the MIR note.
