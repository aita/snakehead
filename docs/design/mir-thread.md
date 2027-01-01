# The optimising JIT compiles on a thread of its own

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2027-01-01, section 6, which says where it differs from what sections 2 to 4 propose). That there is a thread, and that it is built together with the optimiser, was the owner's decision; the details were **[Proposed]** (2026-12-30). 「jit用のスレッドがいりそう」, it looks as if a thread is needed for the JIT, passed on by the session that coordinates the work. Sections 1 to 5 are as they were written before. "Read" is what the code does today (`runtime/vm/jit/jit.inc`).
It is about the optimiser made of MIR ([mir-routes.md](mir-routes.md), section 2). The baseline compiles where it does now: 20 to 40 µs a function ([jit.md](jit.md), 4).

## 1. Why, and what it does not give

| | time |
|---|---|
| a function, from bytecode to machine code ([mir-fast.md](mir-fast.md)) | 0.04 to 0.27 ms, the first 0.1 to 0.7. It was 0.6 to 11 ms when this page was begun |
| a loop by step 0's path (`mir-step0.md`, on `claude/05-mir-step0`) | 11 and 15 µs; in shvm 51 on average, the first 0.2 to 0.3 ms |
| the aim, 1 µs a value | about 0.3 ms for a loop of 300 values |
| a frame of a game at 60 a second | 16.7 ms |

- **It hides the pause.** One compile of 0.3 ms is no longer seen in a frame; several that come at once, larger functions and the first one are.
- **It does not make the compiler cheaper.** The code comes as late as before, and the baseline runs meanwhile. Where there is only one core the compile still takes the program's time, if in pieces. So the budget of 1 µs a value stays, and so does the work on it.
- **It is not the item "threads in the VM"** (SPEC.md 10). This thread runs no code of the program and has no frames. It need not wait for that item, and must not be in its way.

## 2. How

```text
 the program's thread                               the compiler's thread
 second count ends, at a call or a way back
   copies what the compile needs --- request --->   compiles; its own heap, no lock held
   goes on in the baseline                          places the code (pages, under cache_lock)
 count ends again: is there an answer? <-- answer --
   still true? then makes the code known, enters
```

**The thread takes numbers and gives numbers.** It never follows a pointer into the program's heap, the frames or the record. Most of what follows comes of that one rule.

## 3. What it needs

### The record is written while it is read

- **The request has a copy**, made by the program's thread: the function's instructions and types, the record's words, the same for functions to be inlined. Constants that are ints and floats go as values, others by their index; a class as a number, with the places of the fields that are used.
- **A copy is needed for right code, not only for safety.** If the compiler read a cell twice and it had changed between, one part of the code would believe the first kind and one the second. A copy that is old costs a guard that fails, and nothing else: the record is never a proof.
- **It also settles lifetimes**: the cells belong to the baseline's code, and are deleted with it (read: `FnCode`, `free_retired`).
- With several threads of the program others write while one copies. Each entry is one word (jit.md 9.11), so the copy has whole words, if not all of one moment.
- What the copy costs is on the program's thread, and is the first thing to measure. Today step 0's way in copies the image's whole table of constants, which will not do.

### The code is made known

- **There today** (read): new pages take the old ones' place in one step, so code can be added to a page that another thread runs; a function's address is stored after its code. Not tested with two threads.
- **`cache_lock` is held for the whole of a compile today** (read: `compile`). The optimiser may hold it only while it places the code, or a baseline compile of 30 µs waits for one ten times as long.
- **The compiler's thread places the code, the program's thread makes it known.** What the code took for true may have ended meanwhile: a function defined anew, a class that hides a method, a new image. All of that happens on the program's thread. So a count of such changes goes with the request, and the thread that raises it is
  the one that compares it: no race. If it differs, the code is dropped. One count for the whole VM is enough, as changes are rare but at a prompt.
- Entering a processor's new code may need a step on the thread that enters (`isb` on arm64), which then has its place too.
- **Loops**: the way in at a loop's head is looked for where the count ends, in cold code. No code that runs is patched.
- **Freeing stays with the program's thread**: it looks through the frames for who may return into the code (read: `free_retired`), and another thread cannot. The compiler's thread, if it finds no room, gives up and says so.
- **With several threads of the program**, making code known and raising the count are done under one lock, and dropping code that is no longer true while the others are stopped (jit.md 9.11).

### The collector

- **The program's collector knows nothing of this thread.** It has no roots there, does not stop it and does not wait for it. So a compile delays no collection.
- That holds as long as requests and answers are plain memory, of neither heap. In the code there is no address of an object, as in the baseline's: constants are read from the image's table.
- **The compiler has a heap of its own**, and collects it on its own thread after each answer. Step 0 found this to be needed: without, 300 loops left 23 MB.

### The compiler, in Snakehead, on another thread

| | a runtime of its own, hidden (step 0) | a job (SPEC.md 5.3, J1) on the VM's runtime |
|---|---|---|
| size | 1.25 MB (**measured**) | 0.23 MB of it is the compiler (**measured**), the rest is shared |
| the heap | all of it is this thread's | a job's own; so the compiler's objects are not on the program's heap, which was step 0's reason against sharing the runtime. Not with the mini collector, which has one heap for the process (read: `gc.hpp`) |
| what is made once (the table of operations, the macros' bodies) | globals, as in any program | a job may read no global but constants (J3 is not built), so one long job would have to hold them and wait for requests; there is no way to wait for one yet |
| tried | on the program's thread | no |

**Proposed: the first, now; the second when the language has what it needs.** For the first:

- **Every call into it is made on this one thread**, its start included, since a heap is used by one thread. That hides the 0.2 to 0.3 ms of the first compile as well.
- It is started at the first request, not with the program: most programs never have one.
- Its stack has a size that is chosen (some of the passes recurse), and signals are blocked in it, so that Ctrl-C goes to the program.
- **An exception in the compiler, or its memory at an end, is an answer**: this function stays in the baseline. Nothing of it reaches the program.
- **At the program's end** it is not waited for: between passes it looks at a flag. After a `fork` the child has no such thread and starts one if it wants it.

### Tests that can be repeated

- **`wait`**: whoever asks waits for the answer. The same code at the same moment in each run; what the tests of guards, of leaving and of random programs use.
- **`late`**: the answer is taken after n rounds, and with changes made on purpose between request and answer, so that the count is tested.
- ThreadSanitizer on the C++ part. It does not see into the code that is made.

## 4. The order

| | step | right when |
|---|---|---|
| 1 | requests and answers as plain memory, still on the program's thread | the results as before; the copy's cost is known |
| 2 | the count of changes, the lock held briefly | a change on purpose between request and answer drops the code |
| 3 | the thread, with `wait` and `late` | the longest pause is the copy's; the time of short programs is no worse |

- **1 and 2 are the form the optimiser should have from its first day**, also if it runs without a thread; to bring them in later means to look for each pointer that is followed.
- **Decided by the owner** (2026-12-30, passed on by the session that coordinates the work): 「同時に作る」, it is built together with the optimiser, step 4 of [jit.md](jit.md) 9.9. That page still has it as step 7; it is changed after 0.4.0, with what else there is to change.
- Where there are no threads, or one core, the same code runs with `wait`.

## 5. What is not known

- What the copy costs, for a function with others to be inlined.
- How many requests may wait, and which goes first. To begin with: a few, the oldest first, and one that does not fit is asked for again when its count ends.
- Whether the second runtime runs as it is on a thread that is not the first. Its state is a thread's own in most places (read), but nobody has tried.
- What the compiler's thread takes from the program's: the memory's bandwidth, the caches, a phone's battery.

## 6. As built (2027-01-01, on `claude/05-mir-objects`)

`runtime/vm/jit/mir.inc` (`MirAsk` in `jit.inc`, `MirWorker`, `mir_optimise`, `mir_take`), `backend/vm/shim.cpp`. It is on whenever MIR's JIT is, but with one processor.

- **A request and its answer are one piece of plain memory** (`MirAsk`), which both threads hold: what a loop holds, what was met there, the function's name; an image's bytes go with the first request that wants it. The compiler's thread has no pointer of the VM's. A loop that is let go of meanwhile leaves an answer that nobody reads.
- **The program's thread puts the code in place**, not the compiler's: the addresses that the code names are the VM's state (cells, free cells of a size, the count of changes), and it is short. So whatever is looked up is as it is then.
- **The count of changes is `mir_epoch`**, which was there. If it is another than at the request, the answer is dropped and asked for again. None was in the programs below.
- **Whether an answer is there is asked at the loop's head or the function's entry**, after 16 rounds and then each time twice as many, to 4,096.
- **A function that calls one whose unit is being made** does not count that as waiting in vain.
- **At the program's end nothing waits**: the compiler's runtime registers nothing for the end (`shim.cpp` has an `atexit` of its own, which does nothing), so its thread may go on until the process is gone. 600 programs ended at any moment: none failed.
- The thread has 16 MiB of stack and no signals but those of its own faults. A process that C code forks has no such thread: what it has goes on, and no more is made.
- `SNAKEHEAD_VM_MIR=1000,wait`: each answer is waited for, which is as before. `,late=N` is a test: an answer is taken at the N-th question after it came, and each third is dropped as if something had changed. `,stats` says how long the program's thread was held, and the longest.

**What it gives**, ms, medians of three runs by turns, 4 processors ("before": without the thread):

| | first round | | first ten | | longest after the fifth | |
|---|---:|---:|---:|---:|---:|---:|
| | before | thread | before | thread | before | thread |
| `DeltaBlue` | 523.5 | 63.7 | 797 | 549 | 26.9 | 59.6 |
| `Json` | 179.9 | 111.2 | 597 | 537 | 59.2 | 47.2 |
| `CD` | 242.8 | 140.2 | 625 | 558 | 55.5 | 41.3 |
| `Havlak` (four rounds) | 798 | 533 | 2,152 | 1,857 | – | – |
| `Richards` | 76.7 | 73.3 | 487 | 485 | 45.4 | 46.1 |
| `Towers` | 27.4 | 20.6 | 86.1 | 73.9 | 10.0 | 5.9 |
| `deltablue` | 21.3 | 2.5 | 154.2 | 10.8 | 31.8 | 1.1 |
| `chaos` | 36.9 | 10.1 | 56.0 | 66.1 | 2.0 | 6.2 |
| `nqueens` | 70.9 | 31.4 | 204.1 | 170.6 | 15.2 | 14.8 |
| `richards` | 35.7 | 3.9 | 41.6 | 25.6 | 1.4 | 2.5 |

- **In the mean the first round takes 0.35 of the time, the first ten 0.67**, and whole runs of half a second to two 0.91. With `wait` all is as before (1.00).
- **The longest time that a compile holds the program**: 30 ms before, under 0.3 now (`DeltaBlue`, 30 rounds). The compiler itself is not faster; it makes more units, as loops and functions around them get hot while it works (143 against 89 there).
- **A single later round may take longer** (`DeltaBlue`, `chaos`): a unit that is to be made again is given up at once, and the baseline runs until the new one is there.

- **Once it is warm a program is as fast as before**: of 32 programs 31 are at most 5% slower, and some faster (one measurement of three runs). **One is not: `Havlak` with hints, 530 ms a round where it was 400**, in each of twelve runs; with `wait` it is 390. Its units are nearly the same; what grows is the collector's part (about 25 to 39% of the time) and the memory (200 to 450 or 560 MB).
  That is no matter of the thread alone: **MIR's JIT takes two to six times the memory of the baseline in `Havlak`** (without hints 97 MB against 420 to 630, thread or not). With a mark twice or four times as often the difference stays, so more is held for alive than is; why is not known. It is the first thing to look at now.

**An error from before, found by the way**: with `,why` a program with threads of its own crashed or gave wrong values. The line that `why` writes was written by the runtime, whose writes give up the turn: another thread of the program came into the middle of the compile. It is written without that now (`mir_say`). Without `why` nothing was seen in some 280 runs.

**[Proposed] next**: the old unit goes on while the new one is made, until it has failed as often once more. It matters for the 29% of units that are made again ([mir-functions.md](mir-functions.md), 21).

**Not done, not measured**: ThreadSanitizer on the C++ part; a program with threads of its own and much to compile (the one tried has three units), nor the stress collector with one; what the thread takes from the program where all processors are busy; which request goes first.

## 7. Why `Havlak` held so much memory (2027-01-01, on `claude/05-mir-objects`)

Two things held it, none of them the thread. The peak of a process, 15 inner iterations, six rounds, MB:

| | the baseline | MIR before | MIR now | of it the program's heap | the compiler's |
|---|---:|---:|---:|---:|---:|
| without hints | 99 | 433 to 519 | 205 to 214 | 107 | 93 |
| with hints | 100 | 328 to 453 | 176 to 180 | 104 | 58 |

1. **VM registers of frames that had ended.** All that were ever used are looked at by the collector, above the top frame too. The baseline writes over them all the time. A unit keeps its values in the processor's registers, so what lay there stayed, and a node of an old
   graph keeps the whole graph: a mark of a heap with 10 MB in use found 40 to 90. Now a unit says with each step where its registers end (`mir_step_gc`, `step_end` in `vm.cpp`), and what is above becomes 0 when the roots are looked at. The registers of units further out stay roots: a way out does not write
   what did not change, so a VM register may be the only one that has a value.
2. **The compiler's own heap.** It was given one step of the collector after each unit, which never caught up: 76 to 174 MB, of which 5 were in use. Once an answer was given the compiler's thread now collects all of it, each 24 MB (`snkmir_tidy`, 3 ms; nobody waits for it).
   What is left is much the garbage of one large unit (up to 35 MB), and pages that are kept for reuse.

`Havlak` is faster for it: 502 to 353 ms without hints (by turns, the fastest of four runs); with hints and the thread 598 to 428. So what section 6 says of it is no more. `CD` has 100 MB where it had 148, `DeltaBlue` 217 and 284. The other programs are as fast as before, within the noise.

**An error found on the way, from section 20 of [mir-functions.md](mir-functions.md)**: where `s += t` made a larger object, the one before is free at once, but the register of a loop's frame still named it. The next mark ended the program: "a register of the VM holds a value of another type than its variable's".
Any loop that made a long str and much else could meet it. The register is written now, and the generator's. The stress collector had shown it (`test.py cases`, 30 of 158 ways), and nobody had run that.

**Tests**: `test.py memory` is new (a program of graphs: 118 to 128 MB, 267 to 361 before); `entries` has two functions more, of which 113 of 158 ways failed before. The stress collector on `makes`, `generators`, `mixed`, `cases` and `entries`: none differs.

**Left**: what a unit's frame on the C stack did not write yet may name old objects (with hints up to twice what is in use; the heap's size hardly changes by it).
