# Threads on the register VM

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-30), for `snakehead vm --run`, bytecode and bundles (`runtime/vm/threads.inc`). Not built: threads in a compiled program that
loads modules (section 5), and at the prompt.

`threading`, `queue` and `concurrent.futures` run on the VM with the program unchanged.

## 1. One at a time

Threads are the system's, and one of them runs the program: the one that has the **turn**. It gives it up around every wait of the runtime's
(`threading::Blocked`: a lock, a join, a sleep, a read, a write, a process, a call of a C library that takes long) and, where another thread has waited 5 ms
for it, at a safe point. That is CPython's global lock, with its interval.

| | a turn (taken) | a state of its own for each thread, all at once |
|---|---|---|
| the program without threads | as before: no code of the interpreter or the JIT changed | every access of the registers and frames goes through a pointer |
| the VM's containers, caches and tables | as they are | a lock, or a form that two threads may read and write |
| the heap | one | one for each thread, and the rules for what they share ([threads-gc.md](threads-gc.md)) |
| several cores | the waits and the C libraries' work alone | all |

A program that needs several cores is compiled to C++.

## 2. The state

The registers, the frames and a few counters are globals, whose addresses compiled code has in it. They hold the state of the thread that ran last. Another
one that takes the turn **copies that aside and its own in its place** (`put_aside`, `put_in_place`). What is copied is the registers in use, some
hundreds of words. A thread that waits and goes on with nobody between copies nothing.

What the runtime keeps for each thread (the `Context`: the exceptions, the depth) is thread-local as it was. The heap is the program's one: a new thread's
current heap is the default one, and it uses it only with the turn.

## 3. The collector

It runs on the thread that has the turn, and traces for each other one:

- the registers and frames put aside, by the functions' types as the thread's own;
- its C stack, from where it gave up the turn to the VM's outermost loop, and a copy of the processor's registers from then
  ([vm-in-programs.md](vm-in-programs.md), section 4, has why a stack is scanned);
- its `Context`'s exceptions, what it is to run, and its `Thread`.

A thread that gave up its turn beneath a host's entry, whose frames say nothing of what they hold, puts every collection off until it goes on.

The flag that says that a step is due is thread-local: whoever takes the turn raises its own.

## 4. Waits

A `Lock`'s state, a `Thread`'s end and a file's claim are fields of their objects, read and written with the turn alone, so without atomic operations. Who
waits for one stands in a list by the field's address, on a condition variable of its own. The main thread looks for a Ctrl+C every 50 ms.

An import that several threads make: one runs the module's top and the others wait, unless that closed a circle, as in CPython.

The program's end waits for the threads. A Ctrl+C then ends it with CPython's note, under the threads that run yet.

## 5. In a compiled program

Not built. There each thread has a heap of its own, and what another one may reach is shared by that program's rules. Beside the turn, what crosses the border
has to be made shared, and a store of the VM's into a shared object has to share what it stores.

## 6. Tests

`tests/vm_test.py --corpus` runs the threaded programs of `tests/cases` against CPython. In a VM built with `--gc-stress` a turn is 50 µs, so that it changes
at nearly every safe point, and each such point collects. `threads_check` there has the turns themselves and Ctrl+C in each wait.
