# Collecting the shared heap while threads run

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). The bound of SPEC.md 5.3 T5 is not measured on 8 cores yet.

Taken was first (b), the stop at safe points, and then (c), the marking while the threads run; the full stop stays as the
reference (c) is tested against. D2 (b) and D3 (a) were taken with it. SPEC.md 5.3 T5 is the
decision; sections 3 (its "The order" is the full stop's; the built cycle's is in section 8) and 8 to 12 say what was built. Sections 1, 2 and 4 to 7 are the note as proposed, before any of it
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
prevents collection. The steps a host takes between its calls (`collect_step()`, `collect_within()`) step the shared heap too.

**Locks.** T7's locks of objects are never held at a stopping point (no user code, no raise under one), so
a stopped thread holds none. A `threading.Lock` may be held by a stopped thread; the collecting
thread takes none of those.

**A wait for an object's lock is no blocked state.** A thread that waits for one holds references in no root (it is in the
middle of an operation), so a stop cannot count it as stopped; the stop waits for it. That is short: the holder of
such a lock runs no code of the program, passes no stopping point and waits for nothing but the second lock of a
pair, so the wait is as long as one operation of a container.

**T7 still holds.** T7 relies on "no buffer is freed while a thread is in compiled code". It becomes:
no buffer is freed during an operation, as an operation has no stopping point inside it but where it
calls user code, after which T7 already makes it read its state again.

**Interrupts and fatal errors.** Neither wakes a stopped thread. `KeyboardInterrupt` is raised after the stop, at the
main thread's next check.

**Generators.** Bound to their thread and never promoted. A dropped one is closed where 0.2 closes it.

**The two ends of a wait, without the lock.** A wait of the runtime makes its thread *blocked*, and each call of C is to
be one, some of a few nanoseconds. Under the World's lock the two ends took 13 ns alone and 308 ns with a second thread
doing the same; now 18 ns both (a mutex of a process with one thread is cheaper than an atomic operation), and 1.3 ns
where threads were never used. The thread's state is an atomic word of its record: running, stopped, blocked (what it
holds is in roots), unrooted (it is not) or claimed (blocked, and another thread marks its region).

- *Entering:* the state is exchanged for blocked or unrooted; then `stopping` is read. If a stop is under way, the
  lock is taken and the one who waits is told, or the stop withdrawn.
- *Leaving:* a compare-exchange from blocked to running; then `stopping` is read. If the exchange failed (claimed) or a
  stop is under way, the lock is taken, **the state put back to blocked**, and the thread waits until neither is so.
- *Asking for a stop:* `stopping` is written, then each state read. *Claiming:* a compare-exchange from blocked to
  claimed, under the lock.

All of these are sequentially consistent. Of a thread that leaves and one that asks, one sees the other: either the asker
reads running and waits, or it read blocked before the exchange, so that `stopping` was written before that too, and the
leaver finds it. In between the leaver is running by its state and has touched nothing, so the collection that counted
it as blocked is right to go on. What the collection or the claim wrote in the region is seen by the leaver through
`stopping` or the state, which they write last.

`tests/stop_model_test.py` goes through every interleaving of a worker that waits twice, a helper that claims and a
stopper, and through seven protocols with one line left out, each of which it finds wrong.

**A host's threads.** Between two outermost entries a host's thread runs no script code, and may draw or wait for the screen for as long as it
likes. (Its record stayed running at first, so a stop that a worker asked for held every worker until the host's next call.)

- *The first thread* may make and store objects there, so it cannot count as stopped. Its state is unrooted: whoever wants a stop finds that before
  it asks, and goes on. The shared heap is then collected by the host's `collect_step()`, or while the host says by
  `snakehead::HostWaits` that it touches nothing, which is the blocked state.
  A stop that a worker gave up put off the next attempt of every thread, the host's too, and with a worker that makes garbage all the time the
  host's step never found its turn: 1.9 GB in 4 seconds of frames. A host's step asks whatever the workers tried before (`may_ask`), and
  gets a cycle every two frames: 35 to 88 MB for the same, with entries of 0 to 30 ms.
- *A thread that the host made* gets a record and a heap at its first entry or first Handle (`open_other`), and hands the heap over when it
  ends (a destructor of a thread's variable). Outside its entries it is blocked, as it may touch no object there but by a Handle: one made there
  leaves the state for the moment, and one let go of there takes the queue of T6. It takes a step of the collector when it enters.
  (At first it used the first thread's heap beside that one: `tests/hosts/own_threads` ended in a crash each time.)
- *Inside an entry* the host's frames above the script's are unrooted, as they always were, so a stop is withdrawn there.

`tests/hosts/waits` and `own_threads`.

**A thread that a fatal error stopped** under a host left its entry by a jump, and what it held of the program's locks stays held. A `Lock`'s word
has the number of the thread that holds it, and the thread a new number after such a stop: who waits for a lock of an old number takes it
over (`holder_stopped`). So do the claims of files, and the import of a module that the stopped thread was running, which runs again. What such a
thread was in the middle of changing is as it left it; a thread that waits for it to *do* something (an Event, a Condition) waits on.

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
  temporary in no slot (`compiler/ocaml/src/lower/shadow.ml`).

A program without `threading` is compiled as in 0.2.

**What it should cost.** Not measured in this form. The bound is mode `all` of docs/memory.md, a
frame in every function: time +3.1% on aobench, -0.4% on nbody, +2.9% on interp, and +19.4% on
bintrees, whose `check` the rule above leaves out. What threads cost as built is in section 9.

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
runtime's side: real frames, thread start and end, T7's locks, fatal errors.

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
  collector take it. Under `threads = "racy"` an operation takes it while a cycle marks, for the collector alone (section 12).

**Whether a program starts threads** is one flag for the whole compiler, `Syntax.Threads.on`
(`compiler/ocaml/src/syntax/threads.ml`): the program imports `threading`, in any of its modules. It is
set once the modules are loaded (`Front.load_program`), and from the module list when a program is
read as HIR (`hirjson/read.ml`), before anything is checked or proven. An analysis that proves
something of an object by what the code between does (a length, a bound, a field not None) asks it:
when it is on, that holds for an object only while no other thread can reach it. `atomic ()` says
that it is on and `threads = "racy"` was not given, so that single operations are atomic (T7); racy
turns no proof back on.

**A program that never makes a thread** but imports `threading`, for a `Lock` or by way of a library, is built as under
`threads = "racy"` (`Threads.alone`): it has nobody to race with. `Thread_vars.find_alone` asks the checked program,
all of it, reached or not. Any of these makes it an ordinary one: a constructor of `Thread` or of a class below it, or such a
class as a value; reflection or dynamic code; an executor; a host's function or class, or a C library's, which may call back from a thread
of its own. And only `snakehead build` and `run` of a stand-alone program do it: under a host, and in what `snakehead emit cpp`
writes, nothing is left out. A thread started all the same is a fatal error, in every build. `snakehead check --report=rewrites` says which it is.

**An object's identity** (`id()`, a dict keyed by objects with no `__hash__`) is its address in a program
with threads: no table, no lock, and the same through promotion and the end of its thread. This holds
only while nothing moves. With a collector that moves objects (the mini collector's moving mode, a
compaction of this one) the address is no identity, and the shared space needs a table of numbers. So
`snakehead::object_identity` (`core.hpp`) is the only door: nothing else takes an address, or asks
`gc::identity()`, for an object's identity.

**Open.** The bound (SPEC.md 5.3 T5, decided) is not measured on 8 cores. A call of C from inside a function
that C called: its thread's frames of C hold references in no root, so a stop asked for meanwhile is withdrawn.

**A call of C** (`snakehead.ffi`) is a wait like the runtime's own: `Blocked` around it, with the cdata it is given (and
the one a struct result goes into) in a frame, since C has only addresses. A function of the program's that C
calls runs `Unblocked`: running again, once no stop is under way, and in the wait again when it returns. It costs a
call of C 20 ns in a program with a second thread (1 ns without: clang 18, release, `abs` 5 * 10^7 times), as an
atomic exchange at each end; every function pays it, as none says how long it takes.

## 9. What T7 costs, and what lowers it

What threads cost one thread now is in docs/memory.md ("The pauses of threads"). When this section was begun importing
`threading` cost 3% to 42%, and 160% for nbody; `threads = "racy"` was the bound of what could be won: 9% there, 8% for the containers.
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
   **By type, since then** (`Analysis.carries`): the loop asks once also when it stores or passes on objects, as long
   as no list or dict of the asked one's type can be reached from them, by the fields of their classes, of the bases
   and of every class below (what may hold anything counts as holding it). `w.last = items[i]` shares an
   item, never the list. `tests/cases/threads_asked_types.py` has the stores that do reach the list; with a part of
   the rule left out ThreadSanitizer finds the race there. The gain is small now that a question is a test of a bit:
   entities 3%, churn 6% of the time.
2. **Objects that never escape.** What the escape analysis keeps in a frame, and a container a function
   makes and hands to nobody, is unshared for its whole life: no test, no second copy. Little code, on
   top of an analysis that is there. Expected: 5 to 10 points on programs that build local lists.
   (What contention costs is another matter. Every operation on one object that all threads use took
   its lock, a read too, and the lock's cache line went from core to core: 3 writers and 2 readers of
   one object's list, dict and set take 1.0 to 1.6 s for 23 million operations on 4 cores; CPython, whose one
   lock changes hands every 5 ms, 0.7 to 0.8 s. Reads without the lock, checked against a version,
   take the readers out of it: section 10, built.)
3. **A field read once between two safe points. Built** (`lower/keep.ml`, below). Two reads of `p.x` with no stopping point, no lock and
   no store to an `x` between them may give one value: the lowering keeps it in a local. Small by itself
   (nbody has none), more with 1, where it lets a loop's fields stay in registers.
4. **Not proposed: plain loads everywhere.** Without the atomics a race is undefined behaviour in C++; and
   it won nothing when measured.

2 is not built. Both leave the guarantee of T7 as it is. What a loop reads from a field (`self.xs[i]`), a set, and
a range-for over a dict still ask each time.

**What runs the program's code in the middle.** An operation on a whole set (`a | b`, `a == b`) whose elements have an
`__eq__` of the program's works on copies in a program with threads, shared or not: that `__eq__` may give the
set to another thread in the middle of it. A list in the same place is read an element at a time (`list::at_now`).

**The answer in the header. Built.** The test for a shared object asked the page, and one promoted object on
a page sent each question about its neighbours to the page's bitmap, some 35 instructions. Every program that
imports `threading` has such an object (the lock, a module variable's list), so its hot objects often had one
beside them. Now the lowest bit of an object's header word (`gc::TypeWord`) says "may be shared":

- It is set where the object is promoted, by the thread whose region it is in, before the store that lets
  another thread reach the object. That store is a release and the load that finds the object an acquire, so a
  thread that has the object reads the bit set, with no order of the bit's own.
- It is never cleared. An object that a shared cycle gives back to its region keeps it; `lock_byte()` asks the
  page then and finds no lock, and a store publishes more than it had to.
- What knows only an address inside an object (a container's storage) asks the page as before. So a store of a
  field names its object: `store(holder, field, value)`, which with the bit clear is a plain store, with no
  test of the marking either.

A small int stored asks nothing. The stop's request raises the flag that each thread's safe points test anyway
(`gc::ask_to_stop`). What a loop over a list hands to the functions on the way to a lock is a copy, so that the loop's
own state stays in registers.

Instructions a frame of `bench/host_frames`, each load given one unused `Lock`, against the same load without
threads:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| before | 3.57 | 1.86 | 3.63 | 1.82 | 3.73 |
| after | 1.37 | 1.37 | 1.21 | 1.29 | 1.65 |
| their time, after | 1.22 | 1.19 | 1.28 | 1.13 | 1.51 |

(The time is the least of nine runs, on a machine that did other work as well: to be measured again on a quiet one.)

What is left: the questions of a loop that publishes (each two or three instructions, and a reload), fields read
again because an atomic load may not be merged with the one before, and in `pool` a loop so short (11
instructions for a bullet that is not in flight) that the question and the safe point double it.

**Nothing is shared before the first `start()`. Built.** The table above is of programs whose data no module variable
reaches. With the same data in a module variable each operation took the shared path, one thread or not, and a load
took 2.4 to 8.3 times its instructions. But until a second thread is there, no other can read the variable. So:

- Until then a store into a module variable publishes nothing, and the variables are roots of the main thread's
  region, as in a program without threads (`add_module_roots`). No header says shared, so no operation
  locks, and nothing else has to know.
- The first `start()` publishes all that the module variables reach, makes them roots of the shared heap instead, and
  only then the thread's arguments, before the thread exists (`begin_sharing`, core.cpp). `Handle::share()` does the
  same, and a host does by `snakehead::begin_sharing()` before a thread of its own runs script code; one that enters
  without it is a fatal error.
- It is one pause of the starting thread: 40 ms for a million objects. A program that minds starts a thread, or calls
  it, while it loads.
- `corpus_test --all-threads` builds with `SNAKEHEAD_THREADS_MET`, which shares from the beginning, so that the stores are
  still tested in every program; with `--one-thread` it is as described here.

What this rests on:

- **Who runs when the first publication happens.** One thread of the program: threads come into being only by `start()`,
  which publishes before it makes one, so the first is called while there is no second. `share()` and `begin_sharing()`
  are for the thread that has run the program until then, and a host's other thread that comes in without them stops the
  program. A job's thread (`InterpreterPoolExecutor`) may be running, but it has a heap of its own, reads no module
  variable but constants, and is given copies: making an executor or a Future, and a job's end, share nothing and
  publish nothing.
- **An answer "not shared" held higher in the stack.** The first `start()` may be called below a loop or an operation that
  already asked. A loop asks once only if it can publish nothing, its calls included, so none with a `start()` below it
  does; a list's iterator asks at every step. An operation that runs user code in the middle (`__eq__`, `__hash__`,
  `__repr__`, a key function) asks again after each such call, as it had to before: that code could always store the
  object where others reach it. No generated code keeps the header's bit across a call.
- **A value on its way into a variable.** `stored_global(v)` is evaluated after everything `v` needed, so a `start()`
  among that has happened, and the store publishes.
- **A mark under way.** The region's mark may have begun with the module variables as its roots. What it has not traced yet
  is then shared, and its trace stops there; the shared heap's next cycle begins after this and has the variables as
  roots. No shared cycle can be under way, as nothing was shared.
- **The host's edge.** `begin_sharing()` stops the program where it cannot be right: on another thread than the one that
  has run the program, in a job, in a finalizer, and in an interrupt poll's callback, which runs inside a loop that may hold an
  answer. A Thread made in a job is an error of the
  compiler. *Tests:* `tests/runtime/threads_sharing.cpp`;
  `corpus_test --all-threads --share-at-call` shares the data in the middle of every program, at a construction or a
  call of a function value whose number differs from program to program: where a `start()` may be, and only there.
- **After the last thread has ended** the program stays as it is: the objects are shared, handles and ended regions may
  refer to them, and nothing would tell when it is safe to go back.

**For a game:** start the threads while loading, before the frames count. The pause then falls there. (After it the costs are
those of the last form of the table below, for whatever the module variables reach.)

**What no started thread's code touches stays the main thread's. Built** (`semantic/thread_vars.ml`). After the first
`start()` the variables that a started thread may come to are shared, and the others are not. The compiler walks the
whole program from what threads run: the functions given to a `Thread`, `run()` of the classes below it, all that
they call, and the dunder methods of the classes whose values they may hold. Each module variable met on the way is shared.
What the walk cannot see through widens it: a function value from elsewhere may be any that the program makes, an `Any`
may run any dunder method, a Protocol's method is that name in any class, and dynamic code, reflection and the host's API
may do anything, so that every variable is shared. `snakehead check --report=rewrites` says of each variable whether it is
shared and which function on the walk names it, or what shares them all ("every module variable is shared at the first
start(): load runs dynamic code").

- *A variable left to the main thread* is a root of its region for good, and a store into it publishes nothing
  (`stored_own_global`).
- *What both reach.* An object in such a variable that a shared one refers to as well is published through that one,
  by the header as every object is. The walk is about variables, not objects.
- *A host* whose own threads run script code calls `begin_sharing()`, which shares every variable: the walk does not know
  what a host's thread enters.
- *Checked.* In a debug build and with a collection at every safe point each access of such a variable by another thread than
  the first is the fatal error, so a hole in the walk shows as one wherever a test runs the code
  (`corpus_test threads`, each configuration). `tests/cases/threads_vars.py` has a case for each rule of
  the walk; with a rule left out it stops. The rules for a Protocol's method and for `with` were not seen to matter
  alone: another rule finds the same variables.

With the World of a load in a module variable, one thread having been started and ended, the loads of
`bench/host_frames` take the instructions of the table's first case again, but for
`churn` (1.30 for 1.19; why was not looked into).

**The uncontended shared operation. Built.** After the first `start()` a container's operation needs its lock's word, for
a read without the lock too. The word was in a table of the object's page: some ten instructions to find it, in a
function apart. A list, a dict, a set and a bytearray now have it in the object, right after the header
(`ContainerObject`, core.hpp). `gc::Type::own_lock` tells the collector, and `lock_byte()` gives the same word whichever
way it is asked, so there is still one lock an object. The other objects keep the page's. With that a list's length,
its element at an index and its iterator's step read in place: the word, the block, the length, the word again, the
element, the word again. Only a read that meets a change goes to the function apart.

Instructions a frame of `bench/host_frames`, one thread at work after another was started and has ended, the World in a
module variable that is shared (as if the started thread's code named it: the compiler leaves it to the main thread
otherwise), against the same load without threads:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| the lock's word in the page's table | 3.20 | 1.91 | 3.83 | 3.59 | 3.36 |
| in the container, read in place | 1.79 | 1.54 | 1.76 | 3.44 | 2.20 |

`churn` is promotion: each object it makes goes into a shared list. `bench/host_frames/speed.py` counts the
loads with nothing shared, before the first `start()` and after it.

- *The order of the read in place, on ARM64 as well.* It is the read of section 10, written out in the caller: the word
  (acquire), the block and the length (acquire each), the word again (acquire, as the element is read after it), the element
  (acquire), the word (relaxed: nothing is read after it). Each acquire load comes before all that follow it, and
  a change stores everything it writes with release after it took the word, so a read that saw any of it
  sees the word taken or raised. x86-64 orders all of these by itself and would hide a mistake.
- *A block that a change replaced* may still be in the hands of a read in place, as of one apart: it holds the pointer between two looks
  at the word, with no safe point between. The collector alone frees blocks, in a sweep that begins at a stop, so not
  before the read is over (section 10).
- *Elements of more than one word* (a tuple, a union) are not read in place. They go to the function apart and take the lock, as before.
- *A dict's and a set's lookup* stays in a function of its own: the probe is long, and may compare strings. It finds the word with
  no look at the page, and that is all it gains.
- *The marking* takes the same word: `shared_mark_some()` asks the object's type where its lock is, and
  `lock_byte()`, for an address inside an object of any type, does too.
- *The room.* 8 bytes with the alignment, in a program with threads alone. A list and a bytearray have 48 bytes for 40, in the
  same cell of 48. A dict and a set have 104 for 96, a cell of 112 for 96. A small list made, stored and dropped takes 486
  instructions (498 before), a dict of one entry 750 (742). The word of the cell in the page's table is there still, unused.

**What an object costs that no other thread reaches. Built.** With all of the above the loads with nothing shared still took 1.18 to
1.57 times the instructions. Little of it was atomic accesses as such; most was work around them:

- *A change of a list or a bytearray* (`xs[i] = v`, `append`, `pop`, `b[i] = v`) tested at each call for the lock's two ends and for a
  mark under way, shared or not. Unshared it is now the plain change, in place, after one test, and the shared one is a function apart.
- *A field read again* right after it was read or stored is not read: the compiler keeps the value (`lower/keep.ml`; the rule
  is SPEC.md 5.3 T7's), up to a safe point, a call, the read of a reference, or a store into that field of any object. The
  C++ compiler does so with plain fields and may not with atomic ones.
- *`b.life -= 1`, then `if b.life <= 0`* is one operation, as in a program without threads (`shadow::update_test_at`).
- *`len(xs)`* had lost that its answer is a small int, where the shared read's path met the other.

Against the same load without threads, clang 18, `--release --config 'profile.release.debug="none"'`, nothing shared; time is the median of four rounds in turn:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| instructions, before | 1.45 | 1.43 | 1.23 | 1.18 | 1.57 |
| instructions | 1.31 | 1.33 | 1.12 | 1.01 | 1.28 |
| time | 1.18 | 1.14 | 1.11 | 1.0 | 1.19 |

**A shared list shows itself empty. Built, for lists and bytearrays** (`HeapVec`, `Hides`). Every operation tests something of the
container anyway: an index against the length, a loop's step against its end, `append` against the capacity. So where the
collector promotes a list (`gc::Type::on_share`, called by the thread that promotes it, before the store that lets another reach
it) the length and the capacity that these tests read become 0, for good. They fail then, and the way for a failed test is
right of every list, shared or not. An operation of a list that is not shared asks nothing.

- The length is in `behind_` then, which is 0 before, and the capacity in the block's header. `size()` and `capacity()` give the true ones of
  both kinds, so an operation that knows nothing of this is slower and not wrong. Five read the raw length, `shown_size()`:
  `len`, `xs[i]`, `xs[i] = v`, `append` and `pop`, and the loop's step.
- Nobody writes the two after the promotion, so other threads may read them with no order.
- A list that a cycle gives back to its thread stays hidden until it takes another block.
- *Not for dicts:* one that no other thread reaches costs 1 to 3% an operation as it is.

**Numbers in the fields of any object.** A small int stored over a small int brings no reference and takes none away, so
nobody is asked whether the object is shared or a cycle marks (`snakehead::store`, `update_test_at`): both words are looked at and
one is written, whole. If another thread stored a big int between the look and the store, that store is lost, as either
of two may be; while a cycle marks it was shaded when it was stored.

**An object that refers to nothing** (floats, bools and enums in its fields) has a type without a trace function
(`Decls.refers_to_nothing`), and is published with no walk. In `churn`, all of it shared, each frame publishes some 1,900 such.

**A function that calls nothing** no longer looks whether another thread moved the recursion limit (recursion-limit.md).

Instructions a frame against no threads. `+held`: a second thread was given the World and has read it, so that all is shared.

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| nothing shared, before | 1.31 | 1.36 | 1.12 | 1.02 | 1.28 |
| nothing shared | 1.22 | 1.34 | 0.96 | 1.04 | 1.13 |
| `+held`, before | 1.73 | 1.55 | 1.98 | 3.39 | 2.33 |
| `+held` | 1.75 | 1.53 | 2.01 | 2.85 | 1.75 |

What is left with nothing shared: a test of the header at the store of a reference, and fields that the C++ compiler handles in one
vector operation when they are plain (`x` and `y` in `entities` and `pool`). With all shared: a list's element read without
the lock takes 18 instructions for 3, and a new object is published when it is stored.

**Measured again (2026-12-25)**, after 0.3's other work made the loads without threads faster too, so that the ratios rose though
the instructions with threads fell:

| nothing shared | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| instructions | 1.26 | 1.41 | 1.06 | 1.03 | 1.23 |
| time | 1.07 | 1.10 | 0.90 | 1.05 | 1.12 |

*entities* (236,000 instructions a frame for 167,000), taken apart: some 46,000 of the 69,000 are `x` and `y`, `vx` and `vy`, which are
two scalar operations each where the plain fields are one of a vector (LLVM joins no atomic accesses); the rest is the list's
length and items read again at each step, and the generator's state looked at again when it is stored. The scalar operations run side by
side, so the time says 10%. *lcg* (47 instructions a step for 57 with threads): the state looked at again, 3; the test of the length for 0,
2; the holder's header at `w.last = ...`, 2; the interrupt flag read as an atomic, 2; and one more. None is big enough to be worth a step of its own.

**A field of several words** (a frozen class's, a tuple, held by value) had the lock's two ends in place at each access, which kept
the C++ compiler from inlining the functions around it; they are apart now, behind the question. And a loop over a list of such
values asks the list's header at its end before it takes the lock to see whether there is more. `random.random()` took a mutex for
the program's one generator, and takes a lock word. aobench, time against no threads: 1.37 to 1.31, and 1.22 to 1.16 with a generator of its own for each row (what
is left of the first is two atomic operations a number, as every thread draws from one generator, whose numbers are in order as CPython's are).

**Classes that no other thread reaches. Built** (`Semantic.Thread_types`). An object is shared when it is
promoted, and that begins at three places: a module variable that a started thread may touch (`Thread_vars`), what a Thread is given,
and what a C++ function keeps. The types of these lead to every class of which an object may be promoted: by the elements of
containers, the fields of a class, its bases and every class below it, and what the program's function values hold.
The fields of every other class are plain ones, and a store into one asks nothing.

- What the walk cannot follow leaves no class out: an Any, a Protocol, an iterator, an exception, a type parameter
  that is not its class's own, dynamic code, reflection, a C library, a job. `snakehead check --report=rewrites` says which it was, or the classes.
- A field counts as its declaring class's, so that each access of it, through whichever class, is of one kind.
- **A hole in the proof ends the program**, in a release build too: the type of such a class has an `on_share` that is a fatal error
  naming the class (`snakehead::never_shared`), called before another thread can reach the object. It costs nothing otherwise.
- **Under a host** that says `shares = true` in `[host]` nothing is left out: `Handle::share()` and `begin_sharing()` may share anything.
  One that does not say it is refused both where they could (`tests/host_shares_test.py`), and the walk decides as in a stand-alone program.

`tests/cases/threads_unshared.py` has an object for each way to another thread, and `threads_unshared_bound.py` one more; with a rule of the
walk left out the program ends with the fatal error (each of eight was tried).

Under `threads = "racy"` the proof holds as well, and takes away the two questions that racy keeps: the holder's header at the store of a
reference, and whether a cycle marks before a list's change, where the list's elements are of such a class (`kept_apart`,
core.hpp: a list that leads to an unshared class is itself reached by no other thread, or the walk had met the class). The second is asked
all the same in a debug build and with a collection at every safe point, where a hole in the proof ends the program.

**One thread left. Built** (`gc::one_thread_left`). A thread that reads the program's data while it loads leaves all of it shared for good,
and each later store into a list took and let go its lock: two atomic read-modify-writes, which take longer than everything
else the store does. While one thread alone is there nobody looks at a lock, so none is taken, and the bits that a promotion
sets are set in two plain steps.

- *Who says it.* The World's list of threads (`link`, `unlink`): with one in it, it is so.
- *It becomes false* in `Thread.start()`, on the one thread, before the second exists. A lock is held inside one
  operation, with no program code under it, so no operation that found it true is under way.
- *It becomes true* when the last thread but one left the list, as the last thing it does: its region was handed over. The
  thread that is left may be between a lock's two ends then. It took the lock with an atomic operation and lets it go as it took it
  (`HeldLock` says whether there is one to let go). The flag is read with acquire, so the thread sees all that the other changed.
- *A host's own threads* are in no list. `Handle::share()` and `begin_sharing()` say that there may be some, for good. One that enters
  script code without either is the fatal error, now also in a program that has started a thread itself.
- A read without the lock looks at the lock's word three times to see that nobody changed the list meanwhile. It looks at none then.

`tests/cases/threads_one_left.py` goes from one thread to several and back; half of the random interleavings of
`test_gc_concurrent.cpp` run so too.

**What refers to nothing is published by a way of its own** (`promote_alone`): its page's bits, the header's bit and two counts, with no
walk and no list. A cycle that marks has nothing to trace in it, so it is marked and not put with the grey ones. And while a cycle marks, each
promotion added to the counts that all threads share and asked for a step of the collector at the next safe point; now each KiB
promoted does.

Against no threads, time of a frame (instructions in brackets), clang 18, `--release --config 'profile.release.debug="none"'`:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| nothing shared, before | 1.07 (1.26) | 1.10 (1.41) | 0.90 (1.06) | 1.05 (1.03) | 1.12 (1.23) |
| nothing shared | 1.01 (1.06) | 1.01 (1.02) | 0.96 (1.02) | 0.95 (0.96) | 1.04 (1.01) |
| nothing shared, racy | 1.02 (1.00) | 1.01 (1.02) | 1.02 (1.07) | 1.04 (1.07) | 1.04 (1.04) |
| `+held`, before | 1.55 | 1.10 | 4.12 | 5.18 | 1.92 |
| `+held` | 1.42 (1.70) | 1.20 (1.53) | 1.58 (1.84) | 3.12 (3.48) | 1.70 (1.79) |
| `+held`, racy | 1.17 (1.32) | 1.03 (1.09) | 1.02 (1.07) | 2.95 (3.50) | 1.20 (1.17) |

(Before: 81d1ad664; the times move by some 5% from run to run, those of entities and pool by more. The memory of `churn` is part of its gain:
under a host the shared heap was not collected at all.) `churn` stays the dear one: every object it makes goes into a shared list, so only a
cycle of the shared heap frees it, and each frame writes to memory that the last one did not leave in the cache. Racy costs as much there.

## 10. Reads without the lock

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
rest a count that each change raises as it lets go. A read takes the word (with acquire), goes to the lock if it is
held, reads what it needs with atomic loads, and takes the word again; if it changed, it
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
   shades what it overwrites (`dropping()`) already, so it is found; what moves elements likewise (section 11).

**The memory order**, written out, as x86-64 hides a mistake in it and ARM does not:

- *A change*: takes the lock (compare and exchange, acquire); stores every word that a read may look at with
  release, so that whoever sees one of them sees the lock's word taken too; and lets go with a release exchange that
  raises the count.
- *A read*: loads the word; if the lock is free, loads the storage's pointer, the length and the element, then the word
  again. All the loads but the last are acquire: each comes before the next, and the object an element refers to is
  seen whole. Only if the word is the same is the value given back. (No fences: ThreadSanitizer does not know them.)

**What it costs.** 12 KiB more for each page of 64 KiB with a promoted object in it (4 bytes for each 16,
instead of one), of which a page of cells of 32 bytes touches half: a million promoted objects in a list take 48 MB, 45 with
a byte for each lock. A count of 30 bits comes round after a thousand million changes during one read:
not guarded against.

**The other way, no version.** The last column is a list whose elements are one word: the block's capacity and
an atomic load are enough, as in CPython without its global lock. It is as fast, needs no wider word, and does for
a list only: a dict's lookup reads several words that belong together.

**Built.** `xs[i]`, `len(xs)` and each step of a loop over a list, where its elements are one word (a number, a
str, an object, an `int` of any size, another container); `d[k]`, `d.get(k)` and `k in d` where the keys are one word and
compared without the program's code (ints, strs, enums) and, but for `in`, the values are one word; `len(d)` of any dict.
Everything else takes the lock: elements of several words (a union, a tuple), a key with the program's `__eq__`, sets,
`bytearray`, and what walks a whole container at once.

- `HeapVec::write_item`, `write_size`, `write_data` and `detail::write_whole` are how the words of a container
  are written; a dict's entry writes itself word by word (`Table::Entry::write_whole`).
- `reverse()` and `sort()` work on a copy and store each element where it goes; so does `sort(key=)` on the block it set
  aside, which a late read may still look at.
- An operation that only reads and takes the lock all the same (`copy()`, a slice, `count`) leaves the count as it is
  (`LockedRead`), so it makes no other read fail.
- **A read that meets a change** waits, a little longer each time, and looks again, up to twelve times, then takes the
  lock. **Of an object that is written all the time** most reads fail. Each thread notes how its reads of the last object it
  failed on go (`detail::FailedReads`): when 32 more failed than went well, it makes the next 256 with the
  lock. The note is the thread's own: one beside the lock would be another write to the line that they all ask for.

**A late read of a replaced block**, place by place. A read holds a pointer to a block only inside `read_unlocked`, which has no
stopping point and does not block: it spins, and when it gives up it drops the pointer before it takes the lock.

- *The collector frees a block* only in a sweep, and a sweep begins at a stop, in which every thread is at a stopping
  point or blocked, so in no read. What a cycle found dead was unreachable at that stop; a read that begins later
  starts from the object and finds the block it has now. With the full stop the same holds.
- *A thread that ends* hands its pages on whole and frees nothing. *A region's own sweep* frees cells that are
  not promoted, and the block of a shared object is promoted before the object refers to it (`publish_block`).
- *A container gives a block to another* in one place, `sort(key=)`, whose elements change places there: stored word by word.
- *A container writes again into the block it has* after `clear()`, an assignment or a removal: by the functions
  above, so each word a read sees is one that was stored there, never half of one, and the count tells.
- *Inside a block*: the pointer and the length are taken at one moment (the word is looked at after the two), and an
  element is stored before the length that takes it in, so a read is within the block and of a word that was written.
- *A key met on the way* may have left the dict. It is an object that was reachable when the read began, so it is
  there until this thread stops, and following it is safe before the count is looked at.

**Measured**: compiled code, `--release --config 'profile.release.debug="none"'`, clang 18, 4 cores (x86-64), 1000 elements read and
written at random places; nanoseconds an operation in each thread with the loop around it (about 10), the median of nine
runs in turn. The noise with 4 threads and writes is 10 to 20%.

| | 1 thread | 1, half writes | 2, 10% writes | 4, reads | 4, 1% | 4, 10% | 4, 30% | 4, 50% | 4, 90% |
|---|---|---|---|---|---|---|---|---|---|
| list, lock | 24 | 29 | 129 | 318 | 300 | 341 | 385 | 404 | 386 |
| list, now | 14 | 22 | 82 | 19 | 49 | 220 | 404 | 449 | 362 |
| `dict[int, int]`, lock | 28 | 42 | 184 | 295 | 344 | 504 | 626 | 730 | 866 |
| now | 31 | 44 | 113 | 38 | 78 | 284 | 706 | 806 | 838 |
| `dict[str, int]`, lock | 56 | 85 | 322 | 456 | 555 | 799 | 994 | 1100 | 1292 |
| now | 56 | 76 | 164 | 61 | 110 | 692 | 1003 | 1169 | 1345 |

- Reads alone go 8 to 17 times faster with 4 threads, one write in a hundred 4 to 6 times, one in ten 1.2 to 1.8 times.
- With a third of writes and more it is the lock's speed: between 6% faster and 13% slower. (Without the note of the
  failed reads a list with half writes was a fifth slower.)

**Tested**: `tests/cases/threads_reads.py` and `threads_reads_dicts.py`: three threads read at random while one changes the
containers in each way there is, with every program of the corpus that has threads under ThreadSanitizer and, with a collection at every
safe point, AddressSanitizer. The first found that `sort(key=)` sorted a block a read could still see.

**Several threads that write one object.** Measured on 4 cores, 2 million operations shared out among the threads, nanoseconds for each by the clock:

| | 1 thread | 2 | 4 |
|---|---|---|---|
| `xs[i] = v`, one list | 23 | 49 | 69 |
| `d[k] = v`, one dict | 24 | 61 | 87 |
| `xs[i] = v`, a list for each thread, all of them shared | 23 | 13 | 7 |
| `with lock: c.n += 1` | 21 | 63 | 79, now 53 |
| a microsecond under a `Lock` and one outside of it, a hundredth of the two | 19 | 40, now 12 | 37, now 17 |

- *The containers' lock* costs what the machine asks. A model of it (a lock word, a length and a pointer in one cache line, a store under it) takes as
  long with the waiting that is built, and mostly longer with each of three others: looking all the time, with and without a pause, and one atomic
  operation in place of a look and a compare and exchange. What is left is two cache lines that go from core to core for each write.
  Fewer would take another container.
- *A `threading.Lock`* went to sleep as soon as it found itself held. It looks again for some four microseconds first now (`detail::acquire`), also where
  others sleep already: the one who is running takes it without the system's help. A stop asked for ends the looking.

## 11. A change of a long container while a cycle marks

A shared list of a million elements, changed by one thread while another allocates: single changes took 45 to
91 ms, and stops 16 to 27, as a stop waits for the thread in the middle of its change. The trace of the list by
the collector is cut in pieces of 256 references, with the lock let go between them, and was not the cause. The
changes were: each `del xs[i]` or `xs.pop(i)` shaded everything the list refers to, whole, and did so again
each time, and an assignment to a slice copied the list three times.

What a change owes the mark is less. The trace goes from the first element up, so at any time those before some place are
shaded and those after it are not. (A tracer writes the place down as it lets the lock go; the changing thread, which
holds the lock then, reads it: `shared_mark_reached()`.)

- **Elements move down** (a removal, a shorter slice): the ones that pass over the place would be missed. They are as
  many as the gap is wide, and are shaded.
- **Elements move up** (an insertion): traced twice at worst.
- **Elements go out**: shaded, as another thread may hold one, but only those the trace has not come to. More than 1024 of them
  (`clear()`, a long slice) go into a list made for them, which is shared as it stands, with no look at what it
  refers to, since all of that is shared already (`publish_whole()`); the tracers then have it in pieces. `clear()` hands its
  block over.
- **The order changes** (`reverse()`, `sort()`, a table made anew without its dead entries): the trace begins again. After four times in one
  cycle it is finished by the changing thread instead, so that a program that does nothing else still has its cycles end.
- **The rest** (`sort(key=)`, `xs *= n`, a dict's or a set's `clear()` and `update()`) shades all the object refers to before the first
  change in a cycle, as every change did before.

The heap of a thread by itself has the same rule for its own marking (docs/memory.md), without the elements that go
out, which its barrier does not need.

**Tested**: `test_gc_concurrent.cpp` tries 4000 random interleavings of these changes with the pieces of the trace, each
checked against a full stop's mark, and finds each rule left out (mutants 55 and 56);
`tests/cases/threads_long_list.py` does the same operations in a program, where leaving out the first rule or the fourth is
found with a collection at every safe point, and leaving out the third is not.

## 12. Short stops under `threads = "racy"`

**Built.** `threads = "racy"` had the full stop: 218 to 234 ms with a million nodes, where the default has 0.08 to
0.12 ms. A program that has a frame to finish every 16.7 ms could not use it. The reason was that racy's containers take no
lock, so a tracer could look at one in the middle of a change.

**The lock while a cycle marks, and only then.** Whether a shared cycle marks changes in a stop, and no thread stops inside an
operation. So an operation asks once, at its beginning (`apart_now()`, lock.hpp), and the answer holds to its end:

- *No cycle marks* (nearly always): the operation is the plain change, in place. What is stored is published if the container is shared.
- *A cycle marks:* an operation that changes a container goes to the function that the default mode has for a shared one
  (`list::set_shared` and the like). It takes the object's lock, which the tracer holds while it looks, and shades what goes out.
- *An operation that only reads* takes no lock and asks nothing. The tracer only reads as well.
- *A field that may refer to an object* (an int too, which may be a big one) is stored through `snakehead::store`, as in the default
  mode (`Syntax.Threads.marked_stores`), but for a small int over a small one: the store shades the value it overwrites while a cycle marks, and is a release store
  into a shared object, so that a tracer that finds an object through it finds the object's header written. A field of several words is
  written under the lock then. A field that is a float or a bool is a plain store always, and each field a plain read.

A program without races stays right: its threads never change a container that another uses, and the tracer, the one party
that its own locks know nothing of, is kept out by this one.

**What a race can still do.** Nothing here makes a race safe. Two threads that change one list, dict, set or bytearray at the same
time may lose a change, and also write past the end of its block or into a block that was given up, with a cycle or
without: that is the container's own memory, and from there any other object's, so the collector may stop with a fatal error or crash
later. A check in each operation that would exclude it is the default mode's lock. Two threads that store one
field of one word lose one of the two stores and nothing else. The full stop had the same limits.

**Not enough by themselves:** marking each container by its owner's thread at a safe point (a thread that comes to none for long
holds the cycle up, and a shared container has no owner to name); a length and a block that are read as one, with old
blocks kept to the cycle's end (a table made anew in place and elements that move are seen half done).

**What it costs.** Instructions a frame of `bench/host_frames` with nothing shared, against the same load without threads:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| racy with the full stop | 1.16 | 1.04 | 1.00 | 0.99 | 0.98 |
| racy | 1.20 | 1.08 | 0.97 | 1.07 | 1.07 |
| the default | 1.22 | 1.34 | 0.96 | 1.04 | 1.13 |

It is the question before each change of a list, and the store of a reference. A small int over a small int asks nothing here
either, nor does a bytearray's `b[i] = v`: a cycle has no use for them.

**The pauses.** `bench/threads/pauses.py 3 1000000 3000000 locked` (three threads, a million nodes, each part of the table under a lock of the
program's), twice, on 4 cores, in ms by the clock:

| | all threads held, longest | a thread stopped, longest | a safe point, p99.9 | longest |
|---|---|---|---|---|
| racy with the full stop | 218 to 234 | | | |
| racy | 0.06 | 0.17 and 0.22 | 0.38 and 0.31 | 1.4 and 1.8 |
| the default | 0.04 | 0.13 and 0.46 | 0.31 and 0.33 | 3.5 and 1.5 |

Under a C++ host at 60 frames a second, three threads at work on the same table all the while and `collect_within()` of 2 ms after each
frame (`bench/threads/frames.py`), 600 frames: `frame()` took 3.1 ms in the middle and 6.2 at the longest, 3.4 and 6.7 in the
default mode; `collect_within()` 0.8 ms at the longest, and 0.3.

**Again on 2026-12-25**, with sections 9 and 10 as they are now, the same program with 4 threads on 4 cores, 35 runs of each mode in turn (each has 16 stops):
all threads were held for longer than SPEC.md 5.3 T5's 0.1 ms in 2 runs of racy (0.11 and 0.16 ms) and in 1 of the default (0.19), and for 0.04 to
0.05 ms as the longest of a run on average, in both. So racy is no worse, and with a thread for every core the bound holds for nearly every stop, not for each. With 3 threads
no run of either (2 each) passed 0.05. Of the safe points 99.9% were over within 0.24 to 0.6 ms in most runs; 3 of the 70 took 1.0 to 2.1.

**Tested:** `tests/cases/threads_racefree_marks.py` changes each kind of container and of field under the program's own locks
while cycles mark. `corpus_test --racy` runs it and the other programs without races under ThreadSanitizer and
AddressSanitizer, with a cycle at every safe point too, where the concurrent mark is compared with a full stop's;
`--racy --all-threads` runs the programs of one thread as well. With the lock left out the test fails. With the shading of what goes
out left out it does **not**; the rule is the default mode's code, which `test_gc_concurrent.cpp` tests (mutants).

## 13. What T8 would still win

SPEC.md 5.3 T8 (proposed) lets a program give up a part of T7 for single objects. With sections 9 and 10 built:

- **Confined** has little speed left to win: `Thread_types` proves most such classes by itself, and data that no other thread reaches costs 0 to 4% of
  the time. Its worth is the promise that the program checks, and the classes that the walk cannot follow.
- **Sealed** is for safety mostly: reads of a list or a dict take no lock and scale already. Elements of several words and sets still take it, and would gain.
- **Racy** for single objects is the one with a measured gain: threads that each fill a shared list of their own pay 23 ns a store, and 2 under `threads = "racy"`.

## 14. A lock lent to the thread that keeps using it

**The question.** With a second thread alive each change of a shared container took its lock: two atomic read-modify-writes, 15 to 20 ns
for an operation that takes 2 to 5 without them. `tiles` of `bench/host_frames`, which stores into a list for each tile, took 4.5
times the time of a program without threads then, and 2.1 once the second thread had ended. Most containers are changed by one
thread for a long time, others now and then only.

**Built** (`runtime/include/snakehead/lock.hpp`, "Lent"; `lend` and `take_back` in `runtime/src/threads.cpp`), for the locks that containers have in
themselves (a list, a dict, a set, a bytearray):

- *Lending.* Beside the lock's word is a second one, the note: which thread took the lock last, and how often it is still to take it in a row. After 64 times
  the thread lets the lock go by lending it to itself: the word then has the fourth state and the thread's number, and the note keeps the count.
- *Use.* A thread that finds its own number in the word writes the object's address into a place of its own (`LockOwner::in`), looks at
  the word again, does the operation, and clears the place. None of it is a read-modify-write.
- *Taking back.* Another thread that wants the lock changes the word to held, has the system order the memory of all threads
  (`membarrier` on Linux, `FlushProcessWriteBuffers` on Windows), waits until the first thread's places do not name the object, and has the lock. Of the
  first thread's look at the word and the other's at the places, one sees what the other wrote.
- *Reading without the lock* (section 10) works for the thread it is lent to, as its word does not change. Another thread's read goes to the
  lock and so takes it back; the count it then gets is one that no read has seen.
- *While a cycle marks* nobody uses what was lent, and a tracer takes the lock with no more ado. A cycle begins and ends its marking
  in a stop, so within no operation, as for racy's containers (section 12).
- *What it may cost.* One call of `membarrier` took 0.3 microseconds here, and may take some more with more cores. Each time an object is taken back it is lent only after four
  times as many uses (up to 65536), and a thread is lent another only if it took 512 locks for each that was taken back from it.
- *Where the system has no such call* (macOS, or a Linux that refuses it) nothing is lent, and all is as before.

**Nothing of T7 changes.** Who uses an object lent to it holds its lock, for every purpose: the same rule of what may be done meanwhile, and the same waiting of
others, so also no new deadlock (what `threads-owner.md` ran into: there the owner let go only at a safe point). Nor does the order that threads see change. Of two
threads that each change a container and then read the other's, one sees the change, since the second to look has to take something back.
Letting a lock go with a plain store instead of an exchange would give half the gain on every system, but not keep that; it was tried and not taken.

**Measured** (`bench/threads/operations.py`: one thread at work, a second alive; clang 18, `--release`, nanoseconds):

| | `xs[i] = int` | `xs[i] = obj` | `append`, `pop` | `d[int] =` | `d[str] =` | `in` a set | `b[i] =` | `pairs[i][1]` |
|---|---|---|---|---|---|---|---|---|
| before | 19.4 | 19.5 | 20.6 | 18.4 | 21.2 | 16.5 | 16.8 | 16.2 |
| lent | 3.7 | 4.0 | 5.4 | 7.0 | 15.3 | 5.3 | 5.2 | 5.0 |
| racy | 2.7 | 3.3 | 1.2 | 8.3 | 20.0 | 7.4 | 2.8 | 2.8 |

**A promotion without read-modify-writes.** `churn` publishes each object it makes, and three tenths of its time were the atomic operations on the page's bits. Which of a
region's objects are promoted and scanned is written by its own thread alone, where every store publishes, so two plain steps do it (`put_own_bits`).

**A cycle of the shared heap after 2 MiB, not 1.** While a cycle marks, each store into a shared object shades what it overwrites and what it stores, and in `churn` a cycle marked in a third
of the frames. With 2 MiB promoted between two cycles (or as much as is live, if that is more) a frame of `churn` takes a quarter less time in the middle and a tenth less on average;
4 MiB gave no more to speak of for more memory, and with 8 the caches hold less of it and it is slower again. What did not help: shorter waits between the marking's steps, and more steps in a host's one.

**All together.** Time of a frame of `bench/host_frames` against no threads, all data shared, before and after (clang 18, `--release --config 'profile.release.debug="none"'`, 4 cores, the
quarter from below of 24 runs taken in turn):

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| `+alive` (a second thread is there), before | 1.56 | 1.16 | 4.45 | 4.20 | 1.85 |
| `+alive` | 1.6 to 1.7 | 1.18 | 2.6 | 3.0 | 1.7 |
| `+held` (it has ended), before | 1.41 | 1.18 | 1.82 | 3.28 | 1.66 |
| `+held` | 1.42 | 1.17 | 2.0 to 2.2 | 2.75 | 1.70 |

Nothing shared (`+threads`): 0.96 to 1.05, before and after. The same instructions at other addresses move `lcg` and `tiles` by a tenth to a quarter, so their smaller differences say nothing.

**The reads** of section 10 were what `lcg` and `pool` still paid. Another layout of their branches, one test in place of two, and leaving out the question whether one thread is left
gained no more than the placement of the code moves. Section 15 is what did.

**Tested.**

- `tests/lend_model_test.py` goes through every interleaving of the lending with the stores' buffers of x86-64 in it, and finds each line left out.
- `tests/runtime/threads_lent.cpp` has four threads take and let go of a few such locks as often as they can. Without the system's barrier, or without the wait for the
  operation under way, it fails; without the second look at the word, or where a sleeper is forgotten (below), it does not: those two are the model's alone.
- `tests/cases/threads_lent.py` has three threads change the same containers for long, and one look at them.
- Under ThreadSanitizer and AddressSanitizer a lock is lent after two uses, so that every program with threads lends and takes back all the time. That found one
  mistake that the model had no word for then: a thread that was woken in the place of all who sleep for a lock, and took it back from one that had been lent it
  meanwhile, did not say that others still sleep.
- Not tested: ARM64, whose looser order the model leaves out.

## 15. What a loop notes of a shared list

**The question.** A read in place (section 10) loads the lock's word, the block, the length, the word, the element and the word. In a loop over one list all but the element are the same each time.

**Built, for lists whose elements are one word.** A loop notes the block and the length, with a stamp: the lock's word and its note (section 14), which lie side by side and are read as one
(`detail::Stamp`, `ListNote`). As long as the stamp is the same nobody changed the list, but for an element, so a read is the stamp, the element, the stamp. The notes are:

- in the iterator of `for x in xs` over a shared list;
- in the local that a loop asks before it about a list (section 9, `find_asks`), in place of a bool: `xs.look()` for `xs.unshared()`. A list that no other thread reaches is read as before.

*Why it holds.*

- *Another thread's change* takes the lock, so the word changes, before the first of what it writes can be seen (section 10).
- *This thread's own change* leaves the word as it is where the lock is lent to it, or where one thread is left. Then the operation adds one to the count: in the note of a lent lock, in the word
  otherwise. So the compiler has nothing to prove of what a loop calls. The store of an element, `xs[i] = v`, adds none in these two cases, as it moves nothing.
- *A block that is gone.* A safe point may let a sweep free a block that the list had. The stamp is therefore looked at before the element too: if it is the same, the list has the block still, and keeps it
  until the thread's next safe point. The note is no root.
- *A read that finds another stamp* goes the way of section 10, or takes the lock, and the loop notes anew.

**Measured** as in section 14 (all data shared; before is with section 14):

| | lcg | entities | tiles | pool |
|---|---|---|---|---|
| `+alive`, before | 1.74 | 1.18 | 2.58 | 1.70 |
| `+alive` | 1.33 | 1.17 | 2.46 | 1.54 |
| `+held`, before | 1.41 | 1.17 | 2.17 | 1.69 |
| `+held` | 1.33 | 1.17 | 2.17 | 1.51 |

With nothing shared the times are the same. `tiles` gains little: five of its seven reads for each tile are of lists in fields, or in a method that the loop calls, where no local has a note.

**Tested:** `tests/cases/threads_noted.py` changes a list under a loop that reads it: by a call, through another name, by another thread, alone and beside others, and with collections in between. Without either
count of this thread's own changes it fails, and without the first look at the stamp. Without the second it does not: a slot is written once in an operation, so what is read too early is there at its end;
the look stays, as for every read of section 10.

## 16. A field of several words

**The question.** A tuple, a union or a class held by value in a field of a shared object was read and written under the object's lock, two atomic read-modify-writes each time. `churn` with
its `Vec` as a frozen dataclass took 335 us a frame for the 82 of an object, though without threads it takes 13 for 26.

**Built** (`core.hpp`, "a field of several words"):

- *Two words side by side* at an address that 16 divides are read and written whole by one `movaps` on x86-64 with AVX, as Intel's and AMD's manuals promise. Such a field takes no lock, and nobody asks whether the
  object is shared. `field_align` puts it at such an address, in the classes whose objects may be shared. While a cycle marks, a store takes the lock as before, to shade what goes out, and
  writes with the same instruction, as readers take no lock.
- *Any other number of words*, and two where the processor or the compiler has no such instruction: written under the lock, word by word, and read as in section 10, by the count beside the lock.
- *Module variables and closures' cells* of several words, and elements of containers, are as they were.

*What a program may see.* As before, never a part of one store and a part of another. In what order two threads see each other's stores to different fields is now that of a field of one word (release and
acquire); the lock's operations gave more on x86-64. In CPython these values are references, and so fields of one word.

**Classes held by value in a program with threads** (value-classes.md) were none. Now those are whose objects are nowhere but in locals and parameters, and of the others those of one word, or of two that are held
by fields, locals, parameters and results alone: not by a container, a module variable or a cell, nor as one of several types.

**Measured.** `churn` as a program of its own, all its data shared and a second thread alive, microseconds a frame, in the middle and on average (clang 18, `--release`):

| | one thread | shared, a second thread |
|---|---|---|
| `Vec` an object | 21.6, 33 | 59.5, 93 |
| `Vec` a value | 10.2, 12.5 | 29.5, 42 |

(A program with a host, as those of `bench/host_frames`, has no ordinary class held by value; there a frozen dataclass takes 38 us.)

**Tested:** `tests/cases/threads_values.py`: two threads that write fields of two, three and four words, at odd and even places, and two that read them. With the pair written in two stores, or without the second look at the
count, each run fails. ThreadSanitizer does not look into the instruction, so under it a pair goes the other way.

## 17. An open list

**The question.** Sections 10, 14 and 15 made a shared list's elements cheap to read and to store, and still a stand-alone `tiles` took three times as long as without threads: each read looks at the lock before
and after, each store says that it is under way. Most of such lists are made once and never change their length again. If one knew that, nothing would be left to ask.

**Built, for lists whose elements are one word, in stand-alone programs and under a host that says `enters = true` in `[host]`.** After every 1024 elements that a thread read or stored one by one the long way, it *opens* the list it is at (`open_sometimes`,
`begin_opening`):

- *Open*, a shared list shows its length again (`HeapVec`, `size_`), so that an element is read, and a small int, a float or a bool stored, on the way of a list that nobody else reaches. The two are one load with
  acquire and one store with release, as before.
- *Whatever wants more closes it first:* another length, all elements at one moment (a copy, a slice, `in`, `==`, a sort), a store of what is an object. To them the lock's word says that it is lent
  (`lock_open`, the number of no thread), so each comes to `take_back`: it takes the word, hides the length, and waits until every other thread has been at a safe point or is in a wait (`wait_for_uses`, the steps of
  `wait_for_readers`). Compiled code has no safe point between the test of an index and the element's use, so after that nobody is at an element that it found while the list was open. Then the lock is
  held as any other, and the list is as section 14 has it.
- *Who waits is not waited for.* A thread in the middle of an operation that waits for a lock, for another's stop, or for the end of such a wait as this uses no element. It says so (`WaitsHere`), or two threads
  that each close a list would wait for each other.
- *A tracer* looks at an open list with no lock: its thread is at a safe point, so nobody closes the list to the end before the tracer is through. The stores that go on meanwhile put a small int in the place of one.

*How often.* Closing takes some 20 microseconds, and as long as the slowest thread needs to its next safe point. So a list is opened again after five times no more, and no list is once more than one in 256 of those that
threads asked for were closed (and eight).

*What a program may see.* Nothing else than before: each element is read and stored in one piece, in the order of release and acquire, and an operation on the whole list is of one moment.

**Under a host only if it says so** (decided, 2026-12-30). The host's main thread may use the program's objects outside its entries (docs/hosts.md), where it comes to no safe point: whether it is at an element
nobody could know. With `enters = true` in `[host]` the host promises that it does not, and lists are opened. Its steps of the collector between two entries look at open lists all the same, so
who closes one waits for the end of such a step (`Record::collects`). A host that opens or closes a list outside its entries is stopped with a fatal error; a mere read or store there nobody sees.
Times of `bench/host_frames`, whose host says it, a second thread there, us a frame before and after: `tiles` 69 and 30, `pool` 6.2 and 5.2, `lcg` 60 and 49, `entities` 20 and 18.

**And the store of an element whose lock is lent** is made in place now, not in a call: `tiles+alive` of `bench/host_frames` takes 69 us a frame for 74.

**Measured:** the loads of `bench/host_frames` as stand-alone programs, all data shared, against no threads, before and after (clang 18, `--release`):

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| a second thread is there, before | 1.03 | 1.28 | 3.05 | 2.92 | 1.60 |
| after | 1.00 | 1.13 | 1.14 | 2.90 | 1.64 |
| it has ended, before | 1.03 | 1.28 | 2.47 | 2.86 | 1.54 |
| after | 1.00 | 1.14 | 1.14 | 2.84 | 1.24 |

With nothing shared the times are the same. `churn` and `pool` make some of their lists longer and shorter all the time. (These runs have 300 frames, 2 ms of `pool`, so that its figures say how it starts: section 19 has longer ones.)

**Tested.**

- `tests/open_model_test.py` goes through every interleaving of closing a list, with the stores' buffers of x86-64, and finds each line left out.
- `tests/cases/threads_open.py`: five threads store and read elements while others copy, sort, lengthen and shorten the same lists and close two of them crosswise. Under the sanitizers a list is opened after three
  elements, and as often as one likes, so that every program with threads opens and closes lists all the time. Seven lines left out one by one were each found: the wait and `pop`'s test by ThreadSanitizer in
  every run, an int that is an object by the stress mode in one of three, a list that one thread alone closes and leaves open by the release build in one run of six, who waits by the hang.
- `tests/hosts/enters`: a host's frames and a worker that closes the lists they use, also while the host collects; `tests/host_shares_test.py` has the host break its word. Without the wait for a host's collecting
  thread no run fails: that line is the model's alone.
- Not tested: ARM64.

## 18. A list made anew of shared objects

**The question.** `churn` still took three times as long as without threads. Each frame it makes a new list of the particles that live on and stores it where the last one was, `self.particles = kept`. All 2,400 particles
but a hundred are shared already, and the store that publishes the list looked each of them up in its page's bits: a third of the frame.

**Built.**

- *A trace that publishes passes over what is shared by the object's header* (`Tracer::promotes`, `ListObject::unshared_ones`): one load and one test for each element of a list of objects. The header says so of every
  shared object that anything refers to (`published_before`, core.hpp). Other containers and fields come to the same test in `Tracer::other`.
- *One word of a field of several is read by itself* (`Lexpr.loaded_part`): `self.pos.x`, where `pos` is a value of two floats, is one atomic load of `x`, where it was a load of both, with the questions of section 16.
  An item of a tuple in a field too.

**Measured,** `churn` as a program of its own with the class `Vec` a value, all data shared, a second thread there, us a frame, in the middle and on average (clang 18, `--release`):

| | one thread | before | after |
|---|---|---|---|
| in the middle | 10.5 | 28.8 | 19.7 |
| on average | 13.0 | 36 | 26.5 |

**What is left.** In the middle, the loop over the particles, which lie further apart than in a heap that only one thread uses, as the shared one gives cells back once in some 30 frames. On average, that cycle: it marks an object in
about 80 ns, half of which are the two ends of the object's lock (section 20).

**Tested:** `tests/cases/threads_republish.py`: lists of shared objects, new ones and None by turns, stored where another thread walks all that is below them; also with a whole collection at every safe point and freed cells poisoned. With new
elements passed over as well each run fails.

## 19. One more at the end of a list, and one less

**The question.** `pool` keeps the free places of its bullets in a list, `free.append(i)` and `free.pop()`. Of what sharing still cost it, three quarters were these two: an append of a shared list went through four functions, which
asked for the length and the room again and again.

**Built.**

- *Where the lock is lent to this thread* (section 14), and there is room, `append` and `pop` of a list whose elements are one word are done in the first function that is called (`append_full`, `pop_shared`, `HeapVec::append_room`). They raise the count as
  before, by which a loop's note of the list holds no more.
- *A list that is only walked,* `for x in xs`, is opened too (section 17): the first step of a loop counts the elements to come.

**Measured** (clang 18, `--release`, all data shared, a second thread there):

| | no threads | section 16 | section 18 | now |
|---|---|---|---|---|
| `pool` as a program of its own, us a frame of 300,000 | 3.91 | 6.05 | 5.04 | 4.72 |
| `for x in xs` over 1,000 ints, us | | | 1.39 | 0.80 |

**Tested:** by the programs of sections 14 to 17. Without the count of either operation `tests/cases/threads_noted.py` fails in each run.

## 20. An object traced with no lock

**The question.** A tracer takes the lock of each object that it traces, so that it sees no change half done, and says afterwards that the object was traced: three atomic read-modify-writes, beside the one that marks what it
finds.

**Built.** An object whose references are a word each needs none of the three (`Type::by_words`, `Lower.Decls.by_words`). A store into such a field while a cycle marks is one exchange, which gives back what was there, to be shaded
(`store_marking`); a tracer that reads the field before it or after it is right, and no other operation changes the object under its lock. An object comes onto a tracer's stack once, from who marked it, so nobody asks
whether it was traced; were two at it, they would find the same.

The compiler says so of a class whose fields, and those of the classes above it, are numbers, `str`, lists, dicts, objects of the program's classes or None, and values with no reference in them. Not of a class with a tuple or
a union that may refer to something, nor of one below a host's class or an exception. Containers keep their locks.

**Measured** (clang 18, `--release`, a second thread there): 3 million objects made and stored into a shared list of chains, 400,000 objects live: 375 ms for 418. `churn` on average 25.3 us a frame for 26.5; in the middle, where no cycle marks, the same.
The half of section 18's 80 ns was a guess from samples and too high: most of what is left is waiting for the objects' memory.

**Tested:** `runtime/tests/gc/test_gc_concurrent.cpp` makes half of its data objects such ones: 4,000 random interleavings miss none, and each barrier left out is found. `tests/cases/threads_marked_words.py` has four threads move references from object to
object while cycles mark, under ThreadSanitizer and with a collection at every safe point as well; a barrier left out it does not find, that is the first one's.
