# Collecting the shared heap while threads run (proposed)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note for Snakehead 0.3. Nothing of it is in the runtime or the compiler yet; the
collector's side was tried with real threads (section 5). It proposes to change one decided point,
SPEC.md 5.3 T5: 0.3 would stop the threads at safe points instead of waiting for the global idle
point. SPEC.md is not changed by this note; the text it would take is in section 7.

## 1. The question

T5 as decided: in 0.3 the shared heap is collected only when no thread has compiled frames live.
SPEC.md states the limit itself: "a program that keeps a worker alive grows until the worker ends".
In a stand-alone program the main thread is in compiled code from start to end, so there the
global idle point comes only at the program's end: **the shared heap of a stand-alone program is
never collected**, however short its workers live.

What is and is not affected:

- A thread's own objects are not. A thread is a region with a heap of its own (T1), and 0.2's safe
  points collect a heap from the thread that uses it, as they do a job's.
- Every object that was ever stored in a shared holder is: a queue's items, results, a cache's
  replaced entries. It is promoted, its region can no longer free it, and only a shared cycle can.
  Passing objects between threads is what a threaded program does, so this is the common case.

T5 was decided when a stop at safe points needed frames that did not exist. Since 0.2's step 4
they do, on by default, with safe points and a stress mode (docs/memory.md, "The shadow stack"). The
reason to put the stop after 0.3 is mostly gone.

## 2. The choices

| | (a) global idle point (T5 today) | (b) stop at safe points (**recommended**) | (c) each thread marks at its own safe points |
|---|---|---|---|
| Stand-alone program | not collected before its end | collected | collected |
| Pause | none, as there is no collection | all threads, for a mark of everything live | two short stops, and each region's mark in steps |
| Generated code | nothing | a frame and a stopping point where a thread may stop (section 4) | as (b) |
| Collector | as it is | as it is; later the sweeps out of the stop | as it is in outline; its barriers exercised by several threads for the first time |
| Main risk | memory | a thread that does not stop | races in the marking |

(c) is what `shared.hpp` was designed for: a cycle begins and ends at a boundary where nothing
runs, and between the two every region finishes a mark of its own. (b) is the same cycle run
whole inside one stop. So (b) is no detour: (c) is (b) with work moved out of the stop, one piece
at a time, if the pauses are measured to matter, which is what T5 already says of concurrent marking.

## 3. The stop

**A thread's state**, in the runtime's record of it:

- *running*: in compiled code or the runtime;
- *stopped*: at a stopping point, or blocked (`join`, `acquire`, `wait`, a sleep, `input()`) with
  every reference it holds in a root. A blocked thread needs no waking to be collected; when what it
  waits for arrives, it goes on only once the stop is over;
- a thread is **unrooted** while a frame of the runtime or of a host above it holds references in
  no root (`snakehead::Unrooted`, a host's entry: `unrooted_frames() != rooted_depth`). It cannot be
  stopped.

**The order.**

1. A thread at a stopping point finds a shared cycle due. It asks for the stop (one thread at a
   time; a second one that asks stops for the first).
2. It waits until every other thread is stopped.
3. On that thread, with each heap made current in turn (`Heap::Scope`): `shared_boundary_begin()`,
   each region's mark, the trace, `shared_boundary_end()`. T6's release queue is drained here too.
4. The threads go on. The sweeps are lazy: each region's by its own thread, the shared space's in
   steps.

**The stop is withdrawn, never waited out,** when an unrooted thread blocks or reaches a stopping
point. Otherwise it can deadlock: `sorted(xs, key=f)` where `f` takes a `Lock` that a stopped thread
holds. The key function waits for the lock, the lock's owner for the stop to end, and the stop for
the key function. A withdrawn stop is asked for again after a further part of the live size was
allocated. A thread that is always unrooted (one that never leaves a host's entry) therefore still
prevents collection: a host keeps T5's idle point, as 0.2 left hosts.

**Locks.** T7's byte locks are never held at a stopping point (no user code, no raise under one), so
a stopped thread holds none. A `threading.Lock` may be held by a stopped thread; the collecting
thread takes none of those.

**T7 still holds.** T7 relies on "no buffer is freed while a thread is in compiled code". It becomes:
no buffer is freed during an operation, as an operation has no stopping point inside it but where it
calls user code, after which T7 already makes it read its state again.

**Interrupts and fatal errors.** Both wake a stopped thread as they wake one that waits for a lock
(T4). `KeyboardInterrupt` is raised after the stop, at the thread's next check.

**Generators.** Bound to their thread and never promoted. A dropped one is closed where 0.2 closes it.

## 4. Where a thread can stop

0.2's safe points are only in functions that may allocate. A long loop that allocates nothing would
hold every other thread up for as long as it runs; a `while` that spins on a flag, for ever.

The loop checks of interrupts (4.6) are in such loops already, one relaxed load a turn or per 4096
steps, and one more bit of `interrupt_state` asks for the stop **at no cost while there is none**.
What is missing is the roots: a function that allocates nothing has no frame. So, **in a program
that imports `threading`** (the compiler sees the whole program):

- a loop's interrupt check is a stopping point;
- the effects pass computes *may stop* (a stopping point, or a call of a function that may stop)
  beside *may allocate*. A function that may stop gets a frame, and the liveness counts a loop's
  check as a call. A `threading` primitive that blocks may stop, in a `@noalloc` function too;
- **not at a function's entry check**: the caller's arguments may be in no slot there. A recursion
  without a loop that allocates nothing (bintrees' `check`) therefore has no frame and does not
  stop until it returns. That recursion is the case where a frame cost most;
- not in a function of `stdlib/` that counts no depth: it may be called inside an expression, beside a
  temporary in no slot (`compiler/lib/lower/shadow.ml`).

A program without `threading` is compiled as in 0.2.

**What it should cost.** Not measured in this form. The bound is mode `all` of docs/memory.md, a
frame in every function: time +3.1% on aobench, -0.4% on nbody, +2.9% on interp, and +19.4% on
bintrees, whose `check` the rule above leaves out. To be measured when built.

## 5. What was tried

`runtime/tests/gc/test_gc_stop.cpp` drives the collector, **unchanged**, with real threads, a region
each. The stop is the test's own model of section 3. Threads build chains of 20 objects, publish
them over each other's in four module slots with `promote_graph`, and read what the others published;
one more thread is blocked throughout with a shared object as its root.

- What a thread holds across a stop is intact, the blocked thread's object included, and no shared
  object refers to an unshared one (`SharedStats::violations`).
- 20 runs under ThreadSanitizer (GCC 15) reported no race. GCC warns that ThreadSanitizer does not
  model `atomic_thread_fence`, which `promote()` uses, so that is not a proof for `promote()`.
- A stop asked for while a thread is blocked unrooted is withdrawn, and works afterwards.

It shows that the shared cycle works across the heaps of stopped threads. It does not cover the
runtime's side: real frames, thread start and end, T7's locks, jumps.

Measured with the same code (clang, `-O2`, WSL 2 on a 16-thread desktop, 40000 chains a thread,
two runs, the ranges covering both; the timing harness is not in the tree). A pause runs from the request to the end, sweep included:

| Threads | Regions' pages at the end, no stop | with stops | Pause, median | longest |
|---|---|---|---|---|
| 1 | 34.6 MB | 2.2 MB | 0.08–0.09 ms | 0.11–0.14 ms |
| 2 | 69.2 MB | 2.9–4.4 MB | 0.19–0.20 ms | 0.35–1.8 ms |
| 4 | 138.4 MB | 3.3–3.4 MB | 0.35 ms | 0.77–0.90 ms |
| 8 | 276.8 MB | 4.1–5.3 MB | 0.62–0.66 ms | 1.4–1.5 ms |

"No stop" is (a), and grows with the run. Little is live there. **The pause follows everything
live, the regions' own objects included**: with 10 thousand, 100 thousand and 1 million 48-byte
objects live in one region it was 0.1, 1.3–1.4 and 10 ms. A program with a large heap will notice;
that is what (c) is for.

## 6. The work

1. The threads' records: a `Context` and a heap each, the three states, start and end. The root
   tracers of the pending exception, the handled ones and the frames read `ctx()`, the calling
   thread's; each heap's take its own thread's `Context` instead, so that another thread can run
   them.
2. The collector: an entry that finishes a region's mark without its sweep. `collect()` sweeps
   first and last, which would be inside the stop.
3. The request, the wait, the withdrawal; the stopping points of functions that allocate; the
   blocking primitives.
4. A stress mode: a stop at every stopping point. Then the corpus's threaded programs, with
   ThreadSanitizer.
5. *May stop* and the loops of section 4, with their cost measured.
6. The pauses measured on the benchmarks, and (c) decided by them.

It comes after "regions per thread" in SPEC.md 10's order for 0.3, in the place of "the collection
and T6".

## 7. To decide

**D1. When 0.3 collects the shared heap.** (a) the global idle point, as decided; (b) a stop at safe
points; (c) marking at each thread's safe points from the start. *Recommended: (b).* With (a), a
stand-alone threaded program never frees what its threads shared, which is what 0.2 ended for
programs of one thread. (c) first would debug the threads and concurrent marking together.

**D2. Loops that allocate nothing.** (a) no stopping point, so such a loop holds up the others;
(b) section 4's rule, only in programs with `threading`. *Recommended: (b)*, as step 5, after the
stop itself works.

**D3. A thread that cannot be stopped.** (a) the stop is withdrawn and asked for again later, so the
heap may grow meanwhile; (b) the runtime's calls into script code are all rooted, so that only a
host's entry is left. *Recommended: (a)* now, and (b) call by call where a program shows it matters.
Waiting for the thread is not a choice: it can deadlock.

If D1 (b) is taken, T5's paragraph in SPEC.md 5.3 "Collectors" would begin:

> **T5. Collecting the shared heap.** The shared heap is collected with every thread stopped: at a
> stopping point of compiled code (a safe point of the shadow stack; in a program with `threading`,
> also a loop's interrupt check), or blocked at a synchronisation point with its references in
> roots. A stop is withdrawn when a thread is blocked, or arrives, under a frame that holds
> references in no root. Under a host's entry the shared heap waits for the global idle point. A
> thread's own region is collected at that thread's safe points.

"The limit of the idle point" would then go, and "the collection and T6" in section 10 would name the
stop.
