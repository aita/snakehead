# Collecting the shared heap while threads run

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note for Snakehead 0.3. **Decided and built**: first (b), the stop at safe points, and
then (c), the marking while the threads run, which is a part of 0.3; the full stop stays as the
reference (c) is tested against. D2 (b) and D3 (a) were taken with it. SPEC.md 5.3 T5 is the
decision, section 8 what was built. Sections 1 to 7 are the note as proposed, before any of it
was built.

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
  stopped, so one that waits so puts off every shared cycle until it goes on. An `__enter__`, which
  waits in `with lock:`, is therefore rooted: the function with the statement keeps in slots what is live
  across it, the manager too (`Cpp.mark_enter`, `Shadow.hoist`).
- **a call that may stop the thread** counts for the shadow stack as one that may collect, although it
  allocates nothing: `Effects.find_stops` finds the functions and methods, and `func_steps`,
  `meth_steps` and `virtual_steps` (a method with its overrides, a property, an operator's method, a
  subscript) include them. `tests/cases/threads_roots.py` holds a list by such a call alone, in each form.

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

## 8. What was built

**The cycle** (`snakehead/gc/shared.hpp`, `src/gc/world.inc`, `src/threads.cpp`):

1. *First stop.* The module variables traced, the barriers on. A region's own mark under way is
   dropped: every region owes one begun after this stop.
2. *Marking*, at the threads' safe points, about 100 µs each time: chunks of grey objects from a
   shared pool, any number of threads at once; each region's mark by its own thread, or by
   another while that one is blocked (its wait's end then waits for the piece to end). A thread
   steps every 32 KiB it allocates, and every 8 KiB once a quarter of the room is used.
3. *Last stop*, once no object is grey and no region owes its mark: finalizers of what was not
   reached, the inbound sets, the sweep's start. Objects shaded since then are traced in it, up to
   a limit; past it the threads go on and it is tried again.
4. *After it*, in pieces: the promoted pages' mark bits are turned into "unreached" bits, then the
   sweeps. A promotion in a page not done yet does that page first.

**Why it is enough.** Take a shared object alive at the last stop. If a chain from a module
variable reached it at the first stop, the trace finds it, or finds that some link was
overwritten or removed, which shaded what the link led to. If only a thread's own objects or
frames led to it, that region's mark, begun later, shades it, unless the thread put it into a
shared object and let go of it first, and that store shaded it. What a thread takes out of a
shared object after its region's mark comes from a marked object, whose trace shades it, or whose
change did. A new object is unshared, and is shaded when it is promoted.

**The barriers' cost** is a test of one flag, in a pointer's store and in a container's operation;
the flag changes only while all threads are stopped, so one test covers one operation.

**Forced ends.** When the shared heap has doubled since the first stop, the last one is taken as
things are and marks the rest itself. This is a full pause; it bounds memory. It was not seen in
the measurements after the marking was made parallel.

**Tests.** `runtime/tests/gc/test_gc_concurrent.cpp` has a script for each barrier and 4000 random
interleavings of three regions, and checks that a collector with a barrier left out fails. Under the stress
mode every cycle of a real program is marked twice, and an object the full stop reaches and the
other mark missed is a fatal error.

**What the building showed.**

- The pause was not in the marking alone. In a cycle with 1 million objects the last stop was still
  2 to 4 ms with nothing left to trace: it went through the bits of every promoted page. Growing one
  array of grey objects took 4 ms, and a region's first step was sized by all that was allocated
  before its mark was due (11 ms).
- One thread tracing at a time did not keep up with three that allocate.
- A thread blocked with a large region (a main thread in `join()`) needs its region marked by
  the others, or each cycle ends in a long last stop.
- T7's rule for a lock (nothing raised, no user code, no safe point under it) is what lets the
  collector take it. Under `--threads=racy` there is no such point, so the full stop is used.

**Whether a program starts threads** is one flag for the whole compiler, `Syntax.Threads.on`
(`compiler/lib/syntax/threads.ml`): the program imports `threading`, in any of its modules. It is
set once the modules are loaded (`Front.load_program`), and from the module list when a program is
read as HIR (`hirjson/read.ml`), before anything is checked or proven. An analysis that proves
something of an object by what the code between does (a length, a bound, a field not None) asks it:
when it is on, that holds for an object only while no other thread can reach it. `atomic ()` says
that it is on and `--threads=racy` was not given, so that single operations are atomic (T7); racy
turns no proof back on.

**An object's identity** (`id()`, a dict keyed by objects with no `__hash__`) is its address in a program
with threads: no table, no lock, and the same through promotion and the end of its thread. This holds
only while nothing moves. With a collector that moves objects (the mini collector's moving mode, a
compaction of this one) the address is no identity, and the shared space needs a table of numbers. So
`snakehead::object_identity` (`core.hpp`) is the only door: nothing else takes an address, or asks
`gc::identity()`, for an object's identity.

**Open.** The bound on 8 cores (SPEC.md 5.3 T5). A handle to an unpromoted object used on another
thread (T6). Threads under a host. A thread in a long call into
C is neither running compiled code nor blocked, and holds a stop up until it returns.

## 9. What T7 costs, and what lowers it

What importing `threading` costs one thread is in docs/memory.md ("The pauses of threads"): 3% to 42%, and 160%
for nbody. `--threads=racy` is the bound of what can be won: 9% there, 8% for the containers.
Almost all of the difference is the test for a shared object at each operation of a container, and what
the C++ compiler can no longer do around it; the atomic load of a field costs nothing that was
measured.

The fact to use is T7's own: **an object that is not promoted is its thread's alone, and only its own
thread promotes it**, at a store into a shared holder or by starting a thread. So the answer "not
shared" holds until this thread next runs code that may publish the object.

1. **One test a loop. Built, for lists and dicts** (`Analysis.find_asks`). Where a loop publishes nothing
   (`first_publish`: no store of anything a list can be reached from into a field, a container, a
   module variable or a closure's cell, and no call that may, the program's functions looked into),
   each local list or dict it does not assign is asked of once, before the outermost such loop
   (`xs.unshared()`), and `xs[i]`, `xs[i] = v`, `len(xs)` and `for x in xs` take the answer
   (`at_asked`, `set_asked`, `size_asked`, `each_asked`); so do `append` and `pop`, and a dict's `d[k]`,
   `d[k] = v`, `d[k] op= v`, `get` and `in` (a last argument, `Asked`). The proposal wrote the loop twice; one local
   is as good, as the test of it costs next to nothing, and no code is doubled. An index proven in
   range needs no bounds check behind a yes: the length the proof read was the same unshared list's.
   Instructions, before, after, and with racy: nbody (20,000 steps) 52.2 M, 30.9 M, 23.8 M; the containers' loop
   62.8 M, 47.0 M, 45.7 M. Time of nbody with the lists alone: 0.353 s, 0.168 s, 0.140 s.
   `tests/cases/threads_asked.py` has the loops that share the list on the way.
2. **Objects that never escape.** What the escape analysis keeps in a frame, and a container a function
   makes and hands to nobody, is unshared for its whole life: no test, no second copy. Little code, on
   top of an analysis that is there. Expected: 5 to 10 points on programs that build local lists.
   (What contention costs is another matter. Every operation on one object that all threads use takes
   its lock, a read too, and the lock's cache line goes from core to core: 3 writers and 2 readers of
   one object's list, dict and set take 1.0 to 1.6 s for 23 million operations on 4 cores; CPython, whose one
   lock changes hands every 5 ms, 0.7 to 0.8 s. Reads without the lock, checked against a version, would
   take the readers out of it: a freed buffer is the collector's and stays readable until the next
   stop. Not built.)
3. **A field read once between two safe points.** Two reads of `p.x` with no stopping point, no lock and
   no store to an `x` between them may give one value: the lowering keeps it in a local. Small by itself
   (nbody has none), more with 1, where it lets a loop's fields stay in registers.
4. **Not proposed: plain loads everywhere.** Without the atomics a race is undefined behaviour in C++; and
   it won nothing when measured.

2 comes next. Both leave the guarantee of T7 as it is. What a loop reads from a field (`self.xs[i]`), a set, and
a range-for over a dict still ask each time.

## 10. Reads without the lock (a trial, off by default)

**The question.** Each operation of a shared container takes its lock, a read too. The lock's cache line
then goes from core to core at each one, so threads that only read slow each other down. What does a read
cost that takes no lock and checks a version instead, and what does the version cost one thread?

**Measured on a model**, not on the runtime: one array of 1000 words that all threads read and write at
random places, best of three runs, 4 cores (x86-64), clang 18. Nanoseconds an operation in each thread;
with 4 threads a figure below four times that of one is a gain over one thread's rate.

| writes | threads | no protection | lock (as now) | version | buffer with its capacity |
|---|---|---|---|---|---|
| 0% | 1 | 1.9 | 12.1 | 2.1 | 2.0 |
| 0% | 4 | 3.2 | 299 | 2.0 | 2.8 |
| 1% | 1 | 2.1 | 12.2 | 2.4 | 2.2 |
| 1% | 4 | 6.5 | 214 | 21 | 16 |
| 10% | 1 | 3.4 | 14.8 | 3.7 | 4.5 |
| 10% | 2 | 10.7 | 70 | 30 | 30 |
| 10% | 4 | 14.4 | 226 | 84 | 93 |
| 50% | 4 | 23.7 | 246 | 227 | 196 |

- **Reads only** scale: 4 threads read as fast as one each, where the lock makes each 150 times slower.
- **90% reads**: 2.7 times faster with 4 threads, 2.3 with 2. What is left is the writers' traffic.
- **Half writes**: nothing to speak of. The version does not help threads that all write.
- **One thread on a shared object** gains as well, 12 ns to 2: a lock is two locked instructions, a
  version check is none. An object that is not shared pays nothing either way: it takes no lock now
  and would read no version.

**Version.** The lock byte of a cell becomes a word of 32 bits: its lowest bits the lock's state as now, the
rest a count that each change raises. A read takes the word (with acquire), goes to the lock if it is
held, reads what it needs with atomic loads, and takes the word again after a fence; if it changed, it
reads again, and after a few times takes the lock. Changes keep the lock as they are.

**Why the memory a late reader touches is still there.** A list's or a table's storage is a cell of the
collector's. One that a change replaced is freed only by a sweep, after a stop of all threads, and no
thread stops inside an operation (T7's rule). So a reader with an old pointer reads old elements of a
live block, never freed memory, and the second look at the word tells it to throw them away. This is
what other runtimes need epochs or hazard pointers for.

**What has to hold, and is new:**

1. The pointer to the storage and the length are read apart, so a new length may meet an old, shorter
   block. The index is therefore compared with the block's own capacity, kept at its start, or the word is
   looked at again before the element is read. A read past the block's end is wrong even if it is
   thrown away after.
2. Every word that a reader may see while it changes is written with atomic stores: elements moved by an
   insertion, a table made anew, `memmove` in the storage. Otherwise it is a race in C++, and
   ThreadSanitizer says so.
3. A key that is compared is dereferenced, so the word is looked at once more between loading the key and
   following it. A key whose `__eq__` runs the program's code takes the path there is now.
4. The mark of the shared heap: a value read without the lock may be overwritten just after. The change
   shades what it overwrites (`dropping()`) already, so it is found; `shifting()` likewise.

**The memory order**, written out, as x86-64 hides a mistake in it and ARM does not:

- *A change*: takes the lock (compare and exchange, acquire), raises the count with a relaxed store, then a
  release fence, so that whoever sees one of its writes sees the raised count too; stores numbers relaxed
  and references with release; lets go with a release store of the word.
- *A read*: loads the word with acquire; if the lock is free, loads the storage's pointer, the length
  and the element, each relaxed; then an acquire fence, which pairs with the change's fence and with the
  release store of the element, so that the object it refers to is seen whole; then loads the word again,
  relaxed. Only if it is the same is anything followed or given back.

**What it costs.** 12 KiB more for each page of 64 KiB with a promoted object in it (4 bytes for each 16,
instead of one). A count of 30 bits comes round after a thousand million changes during one read:
not guarded against. The work: the five reads that matter (`xs[i]`, `len`, `d[k]`, `d.get`, `in`), each with its
retry; what walks a whole container keeps its copy under the lock.

**The other way, no version.** The last column is a list whose elements are one word: the block's capacity and
an atomic load are enough, as in CPython without its global lock. It is as fast, needs no wider word, and does for
a list only: a dict's lookup reads several words that belong together.

**The trial**, in the runtime and off unless it is built with
`SNAKEHEAD_CLANG_FLAGS=-DSNAKEHEAD_READS_UNLOCKED`: `xs[i]` of elements of one word, and `len(xs)`, with the lock's word as above; compiled
code, 4 cores (x86-64), clang 18, `--release --no-debug`, a list of 1000 ints that all threads read and write at random
places. Nanoseconds an operation in each thread, the loop around it taken off, best of three, the range
of two passes or more; the machine's noise is 20 to 30% with 4 threads.

| | threads | lock | version |
|---|---|---|---|
| `xs[i]`, no writes | 1 | 19-22 | 4-6 |
| | 2 | 95-112 | 5-7 |
| | 4 | 237-280 | 8 |
| 1% writes | 1 | 18-19 | 7-8 |
| | 4 | 242-280 | 37-43 |
| 10% writes | 1 | 17-19 | 6-7 |
| | 2 | 99-114 | 15-69 |
| | 4 | 286-309 | 210-217 |
| 50% writes | 4 | 325-359 | 419-448 |
| `len(xs)`, 4 threads | 4 | 236-264 | 5 |

- The model was right for reads alone and for one thread, and too kind once there are writes: at 1% it said 10
  times, it is 6 to 7; at 10% it said 2.7, it is 1.4. At 50% the version is a fifth slower.
- A read that meets a change must wait and look again, with pauses that grow, not take the lock after a few tries:
  that is a change to the word too, and made the other readers fail (1% writes: 63-85 ns).
- `len` needs the count as well: an assignment to the list writes its length twice, 0 in between.
- **Memory** is less than feared: a million promoted objects in a list take 48 MB, 45 with a byte for each lock; five
  million 282 and 270 MB. The array of words is 16 KiB a page, of which cells of 32 bytes
  touch half.
- **Right**: a thread that grows, shrinks and assigns the list while three read it: no wrong value in release, under
  ThreadSanitizer, and with a collection at every safe point under AddressSanitizer.
- **Not done in the trial**: `reverse()` and `sort()` write their elements plainly; elements of several words (a
  union, a tuple) take the lock.

**Next**: it is to be built, lists first, then dicts: it is worth it for tables that are read and seldom written,
and for one thread that works on a shared object (3 to 4 times). Before it is on by itself:

1. data that all threads change must not lose the fifth: readers of a list that is often written take the
   lock (a small count of failed reads in the word), or it is shown that this cannot be had;
2. `reverse()` and `sort()` write under the count as the others do;
3. elements of several words keep the lock;
4. the threaded programs under ThreadSanitizer and AddressSanitizer with it on, and random readers against
   each kind of write;
5. the argument for a late read of a replaced block (above, "Why the memory a late reader touches is still
   there") held against each place that frees or reuses a block.
