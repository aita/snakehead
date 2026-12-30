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

The scan was tried in a second form too: `,weight` sends to the stack what is read least, by loop depth and over the length of its life, and not what lives longest.

**The loops**, the last four made for this: more values than registers, loops in loops, a rare branch. First the instructions of the loop with all its branches and, of these, the ones that read or write memory for a register's sake:

| instructions, memory | scan | scan, weighted | Go's |
|---|---|---|---|
| int_loop | 27, 0 | 27, 0 | **24**, 0 |
| float_loop | 13, 0 | 13, 0 | 13, 0 |
| 16 ints in a ring | 83, 17 | 82, 16 | **69**, 13 |
| 20 floats in a ring | 164, 62 | 133, 29 | **111**, 23 |
| a loop in a loop | 79, 7 | 76, 7 | **71**, 9 |
| a rare branch | 68, 3 | 68, 3 | **58**, 4 |

Milliseconds, the fastest (and the median) of 25 runs in a random order:

| ms | JIT | scan | scan, weighted | Go's |
|---|---|---|---|---|
| int_loop | 18.7 (24.0) | 8.1 (10.7) | 8.2 (10.9) | 9.0 (10.3) |
| float_loop | 25.1 (31.5) | 9.0 (11.6) | 9.0 (11.6) | 9.1 (11.6) |
| 16 ints in a ring | 26.4 (31.4) | 7.7 (10.0) | 7.5 (9.7) | 7.5 (9.4) |
| 20 floats in a ring | 15.8 (21.6) | 8.1 (11.3) | 7.0 (9.5) | **5.9** (7.9) |
| a loop in a loop | 17.3 (22.5) | 6.9 (8.9) | 7.0 (9.1) | 7.2 (9.0) |
| a rare branch | 9.2 (11.7) | 5.5 (7.0) | 5.4 (6.9) | 5.9 (7.0) |

**Its price is the compile**: the whole way, bytecode to bytes, takes 1.4 to 1.7 times as long for these six, and 2 to 4 times for long functions (1,297 words: 0.64 ms against 1.5 to 2.8). What is live is kept for each
block, so time grows with blocks times values. The weight costs nothing that can be measured. Go's is 700 lines; the scan some 150.

- **Shorter code, but only one loop is faster.** Where registers suffice, the moves it saves cost the processor next to nothing. On the 20 floats it is 1.4 times as fast as the scan, and 1.2 times as the weighted one.
- **Why the scan loses there:** it gives a whole life to the stack, and takes the longest. That was the constant 0.5, read 40 times a round. The weight mends that, and a part of the gap stays: a life is still in a register or on the stack as a whole.
- **Each constant had to be one value** first (now done for all three). Before, 0.5 was 40 values, and making them again in the loop cost more than it saved: 181 instructions, 30% slower than the scan.
- **Reloading from the VM's registers** made no difference that could be measured.
- **A register wished for by the loop's next round** (Go's "desired registers") changed no instruction in these six loops.

**Is it right?** With Go's: the two loops 147 ways, 1,271 of 1,300 random programs (29 too slow to compare) and the 1,678 programs of the corpus gave the same as before; 53 of 55 noticed a register left out of an exit.
The weighted scan had the two loops and 116 of 120 random programs, 4 too slow.

**[Proposed]** For the JIT the linear scan stays, with the weight. Go's way is for code compiled ahead of time, or a hot loop compiled a second time. **Where it may win in a JIT is a loop with calls**, which empty the
registers: a scan over whole lives keeps a value that lives across one on the stack for good, Go's only around it. Step 0 has no calls, so step 6 of the MIR note should measure the two again.

## 9. Basic blocks, compiled when they are first reached

Asked for after the report: `backend/step0/bbv.py` (`SNAKEHEAD_VM_MIR=1000,blocks`), lazy basic block versioning, as Ruby's YJIT has it.

- **A branch ends in two edges.** An edge that runs for the first time asks for the block behind it, for what is known there: which VM registers are small ints or floats, and which machine register holds each. The jump is then patched.
- **The same pc with other knowledge is another version**, up to a limit (`,versions=4`). Past it a version that is there is taken, and the values are moved to where it wants them.
- **One walk forward, no SSA and no loop.** Values stay in machine registers from block to block, and are written home on the ways out.
- **An instruction it does not know is the baseline's**: everything goes home, the baseline's code runs it, and a way back in stands behind it.
- **It knows more than the loop compiler here**: `list` items (`int`, `float`, `bool`, objects read; `float` and `bool` stored), `len`, tests of a bool. These took some 150 lines and no change elsewhere.

### What it gives

Milliseconds, the fastest (and the median); `typed.py 3`, 9 runs, and the loops of section 8, 11 runs, in a random order:

| ms | JIT | one loop at once | **blocks** | C++ experiment |
|---|---|---|---|---|
| int_loop | 12.4 (17.9) | 7.5 (7.8) | 6.9 (8.2) | 7.8 (8.4) |
| float_loop | 36.8 (48.6) | 14.1 (17.3) | 13.6 (16.9) | 16.0 (17.4) |
| sieve | 55.3 (66.9) | not taken | **37.8** (40.5) | 35.9 (41.4) |
| matmul | 89.7 (122.1) | not taken | 81.7 (102.5) | **48.8** (57.6) |
| 16 ints in a ring | 29.3 (31.6) | 9.0 (9.9) | 8.5 (10.6) | 10.5 (12.3) |
| 20 floats in a ring | 20.4 (21.2) | 10.5 (11.1) | 7.0 (8.9) | 5.7 (6.8) |
| a loop in a loop | 19.8 (22.2) | 8.5 (8.9) | 9.4 (12.3) | 8.0 (9.1) |
| a rare branch | 9.9 (11.6) | 6.6 (7.0) | 6.0 (7.4) | 6.0 (6.9) |
| dobjects (dynamic) | 11.4 (11.6) | not taken | **14.4** (15.3) | 3.3 (3.5) |

- **On loops of numbers it is as fast as a whole loop compiled at once.** The second version of a loop's head has its values in registers and the tests behind it: a loop peeled once, without asking for it.
- **Nothing moves out of a loop.** `matmul` reads `a[i]` and tests each index in every round, and hardly gains; the C++ experiment, which moves these, is 1.7 times as fast.

### What it costs

| | one loop at once | blocks |
|---|---|---|
| 300 loops of 8 lines, for each | 58 µs | **290 to 350 µs** |
| ... the same, counted | 1 request | 12 requests, 9 blocks |
| a request | | 23 µs: 13 in the compiler, 10 to write the code and fill in places |
| a function's opening | | some 43 µs: what each register is read for, and room for the code |
| code of these loops | 0.28 MB | 0.17 MB hot and 0.30 of ways out |
| memory at the end | 14 MB | 49 MB: 32 KB of room a function, twice, and what the compiler keeps of it |
| lines | 1,000 | 1,200, and the encoder of the other |

- **Writing code is dear a block at a time.** The cache's pages are never writable, so each write makes a page anew (`put`). The same memory mapped twice, once to write, would end that; it was not tried.
- **Two versions are enough here.** With one, `int_loop` takes 16 ms and not 10, for each round tests its ints again; with two, four or eight there is no difference beyond the noise. Two versions made 32 blocks at 21 pcs, four made 37.

### Does going back to the baseline make more loops worth taking?

**No.** All loops can be entered, but that is not a gain:

- Of 371 hot loops in 186 programs of the repository **3 have only instructions that it knows** (the loop compiler: 1). In half of the loops it knows 69% of the instructions or less.
- **A round trip costs more than the instructions between two save.** Before it knew lists, `sieve` and `matmul` went back to the baseline for each item and took about twice the baseline's time; with these few instructions added `sieve` is 1.5 times as fast as the baseline.
  `dobjects`, which still goes back and forth, is 1.3 times as slow. So a loop is worth taking when nearly all of it is known, and the way back is for what is rare.

### Is it right?

| | |
|---|---|
| the two loops, 147 ways, with 1 version and with 4 | the interpreter's output |
| random programs, with lists too, up to 4 versions and with 1 | 2,300 programs, 2,289 the same, 11 too slow to compare; the last 700 after the final change |
| the corpus, two ways of setting it, each in 3 modes | 1,679 and 1,678 the same, the rest differ from themselves or do not compile. 54,000 and 106,000 loops were entered |
| one register left out of each way out | 60 of 60 noticed |

Two errors were found on the way. **A handler reads registers that nothing else does**, found by random programs with lists. **The baseline may let one machine register stand for two VM registers**, of which only one is live: found by the corpus, in some 19 programs with four
versions and more with two, while 1,600 random ones passed. This time the corpus was the better test, as nearly every loop was entered.

### What this says (**[Proposed]**)

1. **Not as the optimising tier.** It gives what a loop compiler gives on plain numbers, at five times the compile, and has no place to move a test or a load out of a loop. Ruby gave the same reason for ZJIT, which compiles whole methods, after YJIT.
2. **Not in the baseline's place** either, as built: the baseline takes 20 to 40 µs a *function*.
3. **What to take from it into MIR:** a loop's head in two versions, the first of which does the tests (peeling); knowing an int to be small along a path; and adding an instruction in one place, which is what `op`s with a body are to give.
4. **Where it could still win is dynamic code**, whose types are not in the bytecode: section 10.

## 10. Blocks and dynamic code

The arithmetic of two `Any`s was added to `bbv.py` (now 1,770 lines): `+ - * /`, `//` and `%`, `& | ^`, comparisons with the branch behind them, `xs[i]` and `len(xs)` of a list of `Any`s, boxing and unboxing.

- **The type is what is there when the block is first reached.** It is tested once; from there on the value is held unpacked, an int as 65536 times itself, a float as it is, and is packed only on a way out.
- **A test that fails is an edge like any other**: what comes there gets a version of its own. After an int and a float, the operation is the baseline's.
- **A value made in the block has no type yet** (an item of a list), so the block ends there and goes on once it has run.
- **A comparison's answer is a constant on each side of its branch**, so `a < b and c < d` needs no register for it.

### What it gives

`bench/vm_jit/anys.py 20`, written for this: functions that are called with ints and with floats, so that inference finds nothing. Milliseconds, the fastest (and the median) of 5 runs. The columns 1 to 8 are the limit of versions:

| ms | JIT | 1 | 2 | 4 | 8 | C++ experiment |
|---|---|---|---|---|---|---|
| poly, of ints | 21.8 (27.7) | 17.0 | 8.5 | 9.9 (11.1) | 10.7 | 6.1 (6.3) |
| poly, of floats | 30.2 (39.0) | 23.5 | 10.5 | 12.4 (13.4) | 13.2 | 5.8 (6.3) |
| collatz | 55.2 (61.9) | 33.6 | 22.3 | 25.9 (27.5) | 26.4 | 30.2 (31.8) |
| mandel: ints that become floats | 19.9 (25.1) | 7.9 | 4.3 | **4.6** (4.8) | 4.3 | 26.7 (28.6) |
| turns: an int that becomes a float half way | 40.7 (41.5) | 32.6 | 21.8 | **7.9** (8.4) | 7.8 | 7.3 (7.9) |
| a list's sum, ints and floats | 31.9 (40.4) | 40.5 | 20.7 | 20.8 (22.4) | 20.8 | 35.9 (38.1) |
| a list's sum, ints, after the mixed one | 27.5 (33.8) | 37.6 | 29.6 | **36.4** (38.5) | 19.0 | 26.6 (28.0) |

(The C++ experiment's column is of another run of the same program.) Its own loops without hints, `loops_dyn.py 12`, where inference has found most types:

| ms | JIT | blocks | C++ experiment |
|---|---|---|---|
| dmandel | 52.2 (54.2) | 24.6 (29.1) | 21.9 (25.4) |
| dsor | 83.8 (87.8) | 57.1 (58.2) | 45.4 (56.3) |
| ddot | 3.0 (3.2) | 1.9 (2.3) | 1.0 (1.2) |
| dcollatz | 12.3 (13.0) | 5.3 (6.7) | 4.6 (5.8) |
| dbubble | 23.7 (24.7) | 21.6 (27.6) | 9.5 (12.2) |
| ditems | 15.4 (16.6) | 13.3 (16.2) | 2.6 (3.3) |

- **Where a type changes on the way, versions win**, and clearly: `mandel` starts with `zr = 0` and is six times as fast as the C++ experiment, which was not looked into; that one makes one version of a loop.
- **Here four versions are more than two**, unlike with typed code.
- **The limit makes speed depend on what came before.** The last row of the first table is slower than the baseline with four versions, because the calls before it had used them up; with eight it is not.
- **Where the types stay, a loop compiled at once is as good or better**: `poly`, `ddot`, `ditems`.
- Objects are as before: `dobjects` takes 21.0 ms, the baseline 16.0, the C++ experiment 5.2.

### What it costs

As in section 9: for these six functions 82 requests, 3.1 ms in all and 0.4 to open them, 5.9 KB of code and 14.3 of ways out. The figures for 300 typed loops did not change. shvm's text is 4.72 MB with all that this page tried.

**Loops that it knows whole are still few**: 4 of the 371 of section 9 (3 before). What is missing most is not arithmetic: fields (`GETF`, `SETF`), calls (`CALL`, `CALLN`) and `NOT`, `IS`. 65 of the loops lack one instruction at most.

### Is it right?

2,300 random programs without hints, ints, floats, lists and errors mixed, with 1, 4 and 8 versions: 2,288 the same, 9 too slow to compare, 3 do not compile. 300 typed ones with lists: 297 the same, 3 too slow. The corpus, both ways as in section 9: no difference. 59 of 59 programs noticed a
register left out of a way out. No error was found in this part.

### What this says (**[Proposed]**)

1. **Take versions by type into the optimiser, not blocks as its unit.** `mandel` and `turns` gain from a loop being there once for each set of types, with a test that leads from one to the other. In MIR's words: where a `spec::guard` fails often, its exit goes to a second version of the loop, compiled for what came, and not to the
   baseline. The MIR note has the place for it ("one taken often becomes a tail call to a side trace").
2. **Types are best seen when the code runs.** No record was kept here, and none was needed for arithmetic.
3. **A limit has to be for each entry of a function, or forget**, so that an early call does not cost a later one its speed.
4. **Fields and calls come before more arithmetic**, whichever compiler it is.
