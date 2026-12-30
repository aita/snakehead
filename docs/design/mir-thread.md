# The optimising JIT compiles on a thread of its own

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: that there is a thread, and that it is built together with the optimiser, is the owner's; the details are [Proposed]** (2026-12-30). 「jit用のスレッドがいりそう」, it looks as if a thread is needed for the JIT, passed on by the session that coordinates the work. Nothing here is built or measured, but where it says so. "Read" is what the code does today (`runtime/vm/jit/jit.inc`).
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
