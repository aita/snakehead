# Memory

## In short

You do not free memory: a garbage collector does. Three things differ from CPython, which counts
references:

- **Objects are not freed the moment you let go of them.** Close files and other resources with `with`, not
  by dropping them ([Differences](differences.md#what-you-will-notice)).
- **There is no `__del__`:**

  <!-- from: examples/err_del.err -->
  ```
  err_del.py:2:5: error: __del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)
  ```

- **Pauses are short, not zero.** The default collector works in small steps beside the program.
  `gc.collect()` and `gc.disable()` are there ([Standard modules](stdlib.md#the-collector-gc-and-the-log)).

Running out of memory is a [fatal error](debugging.md#fatal-errors): `except MemoryError` does not see it.

**The rest of this page is how the collector works**, for authors of C++ hosts and of Snakehead.

## The collector

A non-moving, incremental mark-and-sweep collector (SPEC.md 5; finalizers, SPEC.md 5.2 A3 and A4). A stand-alone program
and a job run it in steps at the safe points of their compiled code, whose references are in a shadow stack
("The shadow stack", below). Under a host it runs only when the host calls `snakehead::collect_step()` (or
`snakehead::collect_within(ns)`, a step of a given time, or `snakehead::collect()`, a whole collection) at script depth
0: an idle point, where no compiled frame is live. The C++ stack is never scanned.

A second implementation of the same API, the mini collector, is selected with
`-DSNAKEHEAD_GC_MINI` (`snakehead run --native --gc mini`). It is for microcontrollers. At a safe point of compiled
code it scans no memory for roots, unless it compacts or the port has other tasks (FreeRTOS); elsewhere (inside
an allocation, in a host's entry) it scans the stacks, static data and the C heap. It is described in [design/microcontroller.md](design/microcontroller.md) section 2;
the rest of this section, but for the comparison that follows, describes the default collector, a compiled program's.

### The two collectors

A program compiled to C++ has the default one, `incremental`, unless `--gc mini` is given; so has the register VM on this machine (`snakehead run`,
`repl`, a bundle) ([usage.md](usage.md), "The register VM and the REPL"). A board's VM has `mini`. The answers of a program are the same with both.

`gc.disable()` holds the automatic collections off with both. The mini collector's memory has an end: an allocation that finds no room takes more where there is some, and where there
is none it collects all the same, as the program would end for want of memory otherwise.

A tree program on the VM, with its JIT, on x86-64 Linux (2026-12-25): it drops 200 trees of 8,191 objects beside a live set; the range of three runs.
The pause is what `heap_info().longest_pause_us` says, the memory the process's peak:

| live objects | longest pause: mini | incremental | memory: mini | incremental | ns an object: mini | incremental |
|---|---|---|---|---|---|---|
| none | 1.3 to 1.6 ms | 0.1 ms | 59 MB | 13 MB | 28 to 39 | 19 to 31 |
| 262,000 | 8 to 9 ms | 0.2 to 0.3 ms | 67 MB | 27 MB | 39 to 42 | 45 to 60 |
| 1 million | 29 to 34 ms | 0.1 to 0.2 ms | 70 MB | 67 to 72 MB | 39 to 44 | 42 to 58 |
| 2 million | 66 to 83 ms | 0.1 to 1.1 ms | 124 MB | 120 MB | 38 to 51 | 49 to 66 |

So `incremental` is for a program that must not stop: a game's frame, a prompt. `mini` takes less time for a large live set, and its shvm has 164 KB less code. Over
the seven programs of the VM's benchmarks `incremental` is 1.1 times as fast (0.97 to 1.56 times, by program: [design/vm-in-programs.md](design/vm-in-programs.md), section 4).

### The default collector

The collector is Snakehead's `snakehead::gc`, in the runtime's tree:
`runtime/include/snakehead/gc/gc.hpp`, `ref.hpp` and `shared.hpp`,
and `runtime/src/gc/gc.cpp` (with `space.inc`, `shared.inc` and `world.inc`; namespace `snakehead::gc`, plain
C++20 on the standard library, including nothing else of the runtime; the driver compiles `gc.cpp`
beside the runtime, and a host that does not take the runtime builds it alone). Its contract (no
stack scanning, idle points, roots) is the comment at the top of `gc.hpp`; its own tests are
`runtime/tests/gc` (`python runtime/tests/gc/build.py`), its benchmarks `runtime/bench/gc`. It is written for C++ built without exceptions (no exceptions, every function `noexcept`): what
fails returns a `snakehead::gc::Status`, which the runtime turns into its own error. The runtime's parts:

- `snakehead::Object` derives from `snakehead::gc::Object` (the header: the type; a class of Snakehead's, so that
  generated code finds the runtime's functions by argument-dependent lookup), `snakehead::Tracer` is `snakehead::gc::Tracer`,
  `snakehead::member<T>` is `snakehead::gc::Ref<T>`, and `snakehead::GcType` is `snakehead::gc::Type` (size, trace,
  finalize, rescan, id: what the collector reads, and the extension pointer it never reads).
- **The collector's type and the descriptor are two objects**:
every heap class
  has `static const snakehead::GcType gc_type`, which an object's header points to, and `static const
  snakehead::Descriptor descriptor`, Snakehead's runtime type information (the names, the module, the
  type id, the depth and display, the reserved members table). `snakehead::Descriptor` does not derive
  from `snakehead::gc::Type`: it sits behind the type's extension pointer (`gc_type.extension ==
  &descriptor`), and points back (`descriptor.type == &gc_type`). `snakehead::descriptor_of(o)` reads
  `o->type->extension`; no downcast. A type whose extension pointer is null is one script code
  cannot see (a host type no binding exposes): debug builds stop the program when
  `descriptor_of` meets one, or a descriptor that names another type than the object's.
  `make<T>` writes `&T::gc_type` into the cell. Snakehead leaves the `GcType`'s own `id` at 0: the type
  id is the descriptor's.
- A finalizer stays on the collector's type: a host class names its `finalize` (which takes a
  `snakehead::Object*`) as `snakehead::heap_type<T, &T::finalize>()`, and the type's `finalize` is the
  trampoline `snakehead::finalize_with<&T::finalize>`. A script class deriving from a host class
  takes its base's (`gc_type{..., Base::gc_type.finalize, ...}`).
- `snakehead::allocate` and `make<T>` call `snakehead::gc::allocate` and `snakehead::gc::adopt` (an
  out-of-memory status is the fatal error "out of memory" (SPEC.md 4.3, M1); a finalizer's allocation, a header out of place
  and a mark test mode found incomplete stop the program, as before); `Handle<T>` is a
  `snakehead::gc::Root`; the pending exception is a root tracer of the runtime's.
- `id()` is `snakehead::gc::identity`: a number given at the first ask and kept in a table of
  the object's heap, keyed by its address, not the address itself, so that a collector that moves
  objects keeps it (it rewrites the entry's key). The table is the heap's own, used by its thread
  with no lock; the numbers come from a counter of the process, one atomic add per block of 4096;
  a mark's end drops the entries of what it did not reach (before the sweep frees it), and
  `adopt_heap` takes a job heap's entries. An object in its function's frame, outside every heap,
  gives its address: even, where a number is odd. The mini collector's table is an array, with a
  hash index from 17 entries on: on a small target, an object used as a dict key or in a set by its
  identity costs 24 to 48 bytes there (`id()` of a few objects, no index).
  A dict's table alone places an object by its address, mixed (`detail::place_hash`): its order is that of its insertions,
  so no program sees it, and a lookup asks no table of numbers. A set's order comes of the hash, and `hash()` prints it:
  they keep the number, which is the same in each run. The mini collector moves objects, and has the number in dicts too.
- Script depth is the collector's unrooted frames (`snakehead::gc::unrooted_frames()`): host entries
  count them, and a fatal error puts the count back.
- The debug checks of the collector's inline code (`SNAKEHEAD_GC_DEBUG`) are on with `SNAKEHEAD_DEBUG`
  (the dev profile, and `--release --debug-checks`).

- A mark starts once twice as much was allocated as is live, and at least 8 MiB ("When a mark starts", below), and advances a part
  per step, paced by what was allocated since the last one. Meanwhile the script runs between
  steps: a reference stored into the heap is shaded (Dijkstra's insertion barrier: generated
  stores write `snakehead::shaded(x)`, `member<T>` fields and the containers' own stores shade
  inside), and new objects start grey. A store asks one word first, how many heaps of the process have a mark under way
  (`heaps_marking`, which `set_marking()` alone changes): 0 nearly always, and then nothing is left to do. A count for the process, and no flag for each
  thread, as another thread may begin or end the mark of a heap: a stopped region's, a job's, or that of a host whose threads take turns. A store of a
  literal `None` asks nothing. (Against a test of the heap's own flag: Richards -14% time without hints and -8% with them, -6% and -5% instructions; Towers
  -3 to -4% time; without any test it would be -22%, -13% and -7%.) At the mark's end the roots and the generators still
  alive (their fields change without the barrier) are traced again and the finalizers run;
  what was made during the mark waits for the next one.
- The sweep is lazy: large objects at once, then the pages a few per step (about one per 4 KiB
  allocated since the last step, at least 16). A cell taken from a page the sweep has not
  reached is marked, so that page's sweep keeps it; pages made meanwhile count as swept. With
  2,000,000 live objects (9,000 pages) the longest step went from 28 ms to 0.3-0.4 ms.
- Dropped generators (SPEC.md 5.2 A8, G1): a generator that closes has a keep test in its
  `gc_type` (`snakehead::keep_suspended<G>`: suspended, not before its start, finished or
  running). At a mark's finish, after the rescans, the collector takes one reachability snapshot
  (its rescan record is every generator, in the order they were made) and then hands over, in
  turn, each unreached one the test answers true for and no earlier one reaches, marked grey
  (`snakehead::gc::take_kept()`: a root until taken). What a handed-over one reaches is traced
  within the finish's budget (what is left of the step's, or a slice's in `collect_until`) before
  the next is considered, so a finish hands over every one whose graph fits (one a finish
  kept the mark open a step per dropped generator, 10k steps for a host dropping 10k of
  them at once); the rest is traced by the collector's steps, not the finish's pause (a dropped
  generator over a large dropped structure does not grow the pause by that structure's size), and the next
  finish goes on. A step runs at most one pass over the roots and the rescans. One that another
  dropped generator holds waits for a later mark, after its holder was closed. When the candidates are used up a
  final pass traces the roots and the rescans again (they change without the barrier while the
  mark is open) and ends the mark. The runtime
  then closes them, the last made first, each under a host entry
  (`snakehead::close_dropped_generators()`, which `collect_step()` and `collect()` call after the
  collector returns; a host that calls `snakehead::gc::collect_until` itself calls it). After a
  close the generator is finished and the next mark frees it. At a stand-alone program's end
  `run_main` calls `snakehead::close_suspended_generators()` (after the report of an uncaught
  exception, and on SystemExit; not after a fatal error, which exits at once): when any generator
  is suspended in a cleanup (`snakehead::gc::next_keeper()`), whole collections close the dropped
  ones until one finds none, then the ones still reached are closed in the order they were made,
  at most twice as many closes as there were suspended generators then; a fatal error in a close
  makes the status 1. An operation's error in a close's cleanup lands in the close's host entry,
  which reports it as ignored, as close_generator reports a raise (`generator_dropped_fault.py`).
  `tests/cases/generator_dropped*.py` check it against CPython; `tests/hosts/regions` drops two
  generators (closed after a whole collection, and by the step that finishes a mark while its
  sweep is under way) whose finally clauses save payloads only they held; `tests/hosts/churn`
  drops one per step, holding a host Resource, and counts closes and finalizers.
- Test mode (`snakehead::gc_test_mode(true)`): one object marked per step, and each mark checked
  against a stop-the-world mark before the sweep. `tests/hosts/churn` runs in it while its
  script moves references between long-lived objects, `tests/hosts/tree` while its script
  re-links host nodes (traced host fields), and `tests/hosts/regions` while generators are
  suspended inside try, finally and with regions.

- Pages of one cell size, aligned to their size, start with bitmaps: allocated cells, cells the
  mark reached, and cells whose object keeps its `Object` part after a vtable pointer
  (`make<T>` notes it). The sweep only writes the bitmaps: it touches no dead cell. Allocation is in a run of free cells next to
  each other, 4 KiB at most: their bits are set and their bytes counted as the run is taken, so that the inline allocation is a
  comparison and an addition, and a step comes due by a run too early at most. Runs of fewer than four cells go to a free list,
  which the call out of line looks at. A page left with no object serves any class, and what the program will not fill before the
  next mark goes back to the system, a few pages a slice. Large objects (over 2048 bytes) come from pages of a
  medium size class, or from runs of pages of their own.
- An object has its type before its constructor runs (SPEC.md 5.2 A1): cells come zeroed,
  `make<T>` writes the type (`&T::gc_type`) into the cell and records the
  object before placement-new, and `Object`'s constructor takes the type from the
  collector (`snakehead::gc::constructing()`) rather than clearing it. A constructor that faults part-way
  leaves a typed object with zero in its unset fields; `tests/hosts/churn` makes such objects
  while a mark is under way and checks they are traced and finalized.
- No member may rely on that zeroing, nor on the zeroing value-initialisation (`T()`) itself
  requires: storage before a constructor runs is not the object's value in C++, and GCC
  (`-flifetime-dse`) takes it as indeterminate once a constructor starts. GCC 15 dropped both
  for a frame object (`snakehead::stack`) whose class has no user-provided constructor of its own
  but a base with one (a class giving a class default), and read a default bit no class had set.
  On the heap the cell has escaped into `adopt()` (which may call out-of-line code)
  before placement new, so the compiler keeps its zeroing today, not by C++'s rules. So every
  member the program or the collector reads zeroes itself with its own initializer (`{}`): a
  class's set and default bits (`fields_set_`), the order of first assignments (`FieldOrder`),
  and every field of a script class (a pointer to a builtin object included, which
  `trace_fields` reads even where an `__init__` that raised left it unset).
  `corpus_test.py --poison-frames` (SNAKEHEAD_POISON_FRAMES) builds frame objects
  default-initialised in storage of ones, so that clang and GCC show such a read.
- Every heap type's `gc_type` has a trace function: generated classes, closures, value
  structs and generators get a `trace_fields` that passes each field to `snakehead::trace`
  (handles mark the object they point to; numbers and enums nothing). A finalizer frees what an
  object owns outside the heap (only host classes need one).
- Roots: a `snakehead::Handle<T>` in the host's own memory, root tracers
  (`snakehead::add_root_tracer`), `sys.argv`, and a pending exception. A host program that collects
  starts through `snakehead::run_host` (script depth 0), not `run_main`.
- `tests/hosts/churn`: 300 steps of garbage with some kept, a collection after each; the report
  must match CPython's and the live objects stay bounded.
- The runtime's objects keep their storage in the heap: list, dict and set hold their elements
  in blocks that are heap objects of their own (`detail::HeapVec`; growing allocates the new
  block first, so a failed allocation leaves the container as it was), and a str is one
  object, its UTF-8 bytes and a NUL after the header, then, where it was grown in place, room to
  spare, and in a long str that is not all ASCII the offsets of every 16th character (on a board, every 64th), filled when
  first needed. Its text never changes while two places hold it. The empty str, those of one ASCII
  character and a program's literals are made once and lie outside the heap (with the mini collector a literal is
  made in the heap each time), as an int constant past the small ints does. The collector counts it
  all for pacing, and none of them needs a finalizer: only host classes may have one.
- Finalizers (host classes only: their `gc_type`'s `finalize`). An object whose type has one
  is recorded when made; after a mark, at depth 0 and before the sweep, the unreached ones are
  finalized once and dropped from the record, so the sweep never visits a dead object's type.
  A script class deriving from a host class inherits its finalizer. A
  finalizer may only free what its object owns outside the heap: in debug builds
  (`SNAKEHEAD_DEBUG`: the dev profile, and `--debug-checks`) allocating, faulting, making a Handle or
  running script code there stops the program (`tests/expect/finalizer`). `tests/hosts/churn`
  counts the releases of its host's `pool::Resource` and of a script subclass.

### Threads and jobs (SPEC.md 5.3)

SPEC.md 5.3 specifies two models side by side: threads on one shared heap,
with no GIL-like lock (T1, T2, T7), and jobs on private heaps that behave
like sub-interpreters (J1 to J3; concurrency.md). Both are built, but for J3. A program that imports
`threading` is built with `SNAKEHEAD_THREADS`, its runtime included; in any other the generated
code and the runtime have nothing of what follows. How the threads' side works:

- **Where it is.** `runtime/src/threads.cpp` (the threads' records, the stop, the waits, the
  parking lot, the steps of a cycle), `runtime/src/gc/world.inc` (the cycle and a region's end, no
  thread started, stopped or waited for there), `runtime/include/snakehead/lock.hpp` (T7's locks),
  `core.hpp` ("the fields of a shared object"), `stdlib/threading.py`, and in the compiler
  `syntax/threads.ml` (the mode; `Thread(target=f, args=(...))` typed) and `Effects.find_stops`.
- **May stop.** A loop's interrupt check is a stopping point, so the effects pass computes which
  functions reach one, and gives those that hold references a frame, also where nothing allocates.
  A function's entry check is not one: its arguments may be in no slot there.
- **Synchronisation points for the analyses** (SPEC.md 5.3 T3; under `--threads=racy`
  only, T7's rule below holds otherwise). The compiler may
  assume a race-free program, so between two synchronisation points no other thread changes an
  object this thread uses. A call that may synchronise (a `threading` primitive, a host call not
  known to do none, and under CPython every call into Python) is treated as a call that may
  re-enter script code is today: `Semantic.Relations` (Lists, builtins.md) already ends what is known of a length at any call
  but pure builtins in a loop's body, so the counter bounds it proves need nothing new. Any other
  fact kept across a call (a length alias, a narrowing) is kept no further than a
  synchronisation point, for objects other threads may reach.
- **Proofs about objects that have not escaped stand across those calls.** An object made in
  the frame that escape analysis (SPEC.md 5.1) shows has not escaped is reachable by no other
  thread, so a range proof about a list the function made and still owns alone survives a
  synchronisation point. `Semantic.Relations` finds such a list by itself (`owned_vars`;
  design/relations.md, section 3), as the escape analysis of 5.1 places objects of user classes only.
- **The collector on the shared heap** (SPEC.md 5.3 T5; `gc/shared.hpp`, "the same cycle, marked
  while the threads run"; docs/design/threads-gc.md): two short stops, and between them pieces of
  the marking at the threads' safe points. A shared object's trace holds its lock. A field's
  store shades the value it overwrites; an operation that replaces or removes a value shades it
  (`detail::dropping`), one that moves an array's elements down shades those that pass the place its trace
  has come to (`list::moving_down`), one that changes their order has the trace start anew
  (`detail::rearranging`), and any other change (`LockedWrite`) first shades all the object
  refers to, once a cycle.
- **The release queue** (SPEC.md 5.3 T6; `RootCell` in `gc/shared.hpp`). A `Handle<T>` in a
  program with threads is a pointer to its root, a cell of its own: its destructor on the heap's
  own thread unlinks and frees the cell; on any other it pushes the cell onto the queue of the
  region it is linked in (one compare-and-swap, repeated while others push). The queue is emptied as
  that region's mark starts, all of them at a shared cycle's first stop. A thread's end promotes what
  its handles hold and moves their cells to the shared space's roots. A handle notes the thread that
  made it, and `get()` compares: on another it is a RuntimeError, pending beside an empty value,
  until `share()` promoted what it holds. (A host that calls it says `shares = true` in `[host]`: SPEC.md 9.3 rule 1.)
  `tests/runtime/threads_handles.cpp`.
- **A mode where each operation is atomic** (SPEC.md 5.3 T7, decided: the default for a program
  that starts threads). A thread is a region of `shared.hpp` (T1), and a program with threads
  promotes transitively at a store into a shared holder, so an unpromoted object is one no other
  thread can reach and takes no lock. Promoted objects lock: a word of 32 bits with a
  count of the changes, right after the header in a container and beside the page's promotion bits otherwise; under it no user code, no raise and no other lock
  but the second of a two-object operation, in address order. `xs[i]`, `len`, a loop's step and a dict's lookup read
  without it where they can, and while one thread is left nobody takes it (design/threads-gc.md, sections 9 and 10). The
  containers and iterators give values instead of references into their storage (built: Lists,
  builtins.md; host code still has `dict::find()`'s pointer, 5.2 B15), and every store of a
  reference goes through the store entry (built, below), so no load needs the load check. A bounds proof holds only for an object that has not escaped, or that is unpromoted
  when the loop starts and not published by it; a narrowed field is read again at each use and tested there (SPEC.md 5.3 T7).
  Generators stay on the thread that made them: one that another thread took out of a shared object is
  in its region's inbound set while anything refers to it, on whichever thread.
- **What holds a collection up.** A thread that waits (a `Lock`, `join`, `result()`) under a frame of
  the runtime that holds references in no root (a `sort` key, a host's callback) withdraws every stop for
  as long as it waits: no shared cycle starts or ends meanwhile, and the shared heap grows by what the
  other threads make. The same wait in the program's own code holds nothing up. So a key function or a
  callback should not wait for long.
- **The store entry** (built for T7; on in a program with threads, and in a build with
  `SNAKEHEAD_GC_STORE_ENTRY`). `snakehead::stored(holder, v)` (`core.hpp`) is the write barrier and,
  when the holder is shared (`snakehead::gc::shared_at`, which takes any address inside the
  object: a field's, a container's member), publishes each object `v` refers to with
  `snakehead::gc::promote_graph`: that object and every unpromoted data object it reaches are
  promoted and marked scanned, a generator it reaches goes into the inbound set, and an
  object marked local, which no program has today, is refused (the fatal error). `stored_global(v)` is for a module variable, which every
  thread can read. Generated code stores fields, globals and closure cells through them
  (`Lexpr.stored`, naming the target's type, so that a conversion that makes an object, a
  function to a `snakehead::fn`, runs before the publication and not after); the containers' own stores (`list::set`, `Table::insert`, `dict::update`,
  `HeapVec`'s insertions and new blocks), `member<T>` (`gc::Ref`, `publish_at`) and the
  runtime's field stores do too. A store that passes the entry by leaves a shared object
  referring to an unshared one, which its region's collection does not trace through: freed
  under it. So a program built with the macro runs a whole shared cycle at its end and stops
  with the fatal error if the cycle counted one (`SharedStats::violations`); the corpus is run
  that way (`tests/corpus_test.py --store-entry`), and
  `tests/runtime_test.py --store-entry` builds the runtime's tests with it
  (`tests/runtime/store_entry.cpp`: the containers, and a raw store the cycle counts).
- **Several collectors** (SPEC.md 5.3 C1, decided): the shared heap's, the job heaps' (today's
  collector) and the bare-metal one, behind a common API where that helps. The API and
  the code they share are SPEC.md 5.3 C2 and C3.

#### The pauses of threads

`bench/threads/pauses.py THREADS LIVE ROUNDS`: threads replace nodes of a shared table of `LIVE`
nodes (48 bytes each, in 64 lists) and keep 2000 each to themselves. `large.py` is one list and one
dict of `LIVE` entries that every thread changes, `region.py LIVE ROUNDS` one thread with all of it its
own. Built with `SNAKEHEAD_CLANG_FLAGS=-DSNAKEHEAD_PAUSE_REPORT` (add `-DSNAKEHEAD_GC_FULL_STOP` for the
full stop), `--release` (with the debug checks freed memory is filled, which is a pause
of its own), clang 18, a Linux virtual machine with 4 cores. The program then prints, by cause, how
long the collector held a thread up: the median, the 99th and 99.9th percentiles and the longest, of
the clock and of the thread's own CPU time (`runtime/src/pauses.hpp`).

**What the machine adds.** `noise.cpp` runs threads that only read the clock, for 0.1 ms at a time. On this
machine, three of them, 5 seconds: 99.9% are over within 0.12 to 0.15 ms, the longest takes 0.8 to 6.3 ms
of the clock and 0.3 to 0.7 ms of CPU time. So a longest time of the clock says nothing about
the collector here; the percentiles, and the longest of CPU time down to about 0.5 ms, do.

A safe point, in milliseconds (one that did anything: a step of the thread's region, a piece of the shared
heap's marking or sweep, a stop), and the stops, from the request to the threads let go; the
range of three runs (two of `region.py`):

| program, threads, live nodes | p99 | p99.9 | longest, clock | longest, CPU | a stop, longest | of it, all stopped |
|---|---|---|---|---|---|---|
| `pauses`, 3, 100 thousand | 0.16–0.17 | 0.25–0.34 | 0.7–2.2 | 0.25–1.9 | 0.12–0.18 | 0.02–0.07 |
| `pauses`, 3, 1 million | 0.16 | 0.23–0.25 | 1.4–2.7 | 0.39–0.69 | 0.08–0.12 | 0.03 |
| `pauses`, 3, 10 million | 0.15 | 0.24–0.25 | 1.5–2.9 | 0.63–0.90 | 0.07–0.10 | 0.01–0.02 |
| `large`, 3, 1 million | 0.25 | 0.46 | 0.6 | 0.40 | 0.08 | 0.01 |
| `region`, 1, 1 million | 0.14 | 0.16–0.18 | 1.1–1.9 | 0.17–0.18 | | |
| `region`, 1, 2 million | 0.13–0.14 | 0.16 | 0.18–0.28 | 0.17–0.18 | | |
| `region`, 1, 10 million | 0.14 | 0.16 | 0.5–1.4 | 0.41–0.47 | | |
| `pauses`, 8 on the 4 cores, 1 million | 2.4 | 3.8 | 6.2 | 0.49 | 0.69 | 0.01 |

The same program with each part of the table under a lock of its own (`locked`), 1 million nodes, two runs each, by the clock:

| | threads | a safe point, p99 | p99.9 | a thread stopped, longest | all stopped, longest |
|---|---|---|---|---|---|
| default | 1 | 0.16 | 0.21–0.23 | | 0.05 |
| default | 3 | 0.21–0.23 | 0.56–0.59 | 0.13–0.29 | 0.04–0.05 |
| default | 4 | 0.23–0.24 | 0.59–0.75 | 0.19–0.58 | 0.05 |
| racy | 1 | 0.15–0.16 | 0.33–0.62 | | 0.04–0.06 |
| racy | 3 | 0.20–0.21 | 0.36–0.46 | 0.14 | 0.04–0.06 |
| racy | 4 | 0.21–0.24 | 0.59–0.72 | 0.16–0.20 | 0.04–0.05 |

The full stop takes 218 to 234 ms with 1 million nodes. `--threads=racy` marks beside the threads too, with stops as
short (design/threads-gc.md section 12). Not measured: 8 threads on 8 cores.

What makes them so:

- **A step has a time, not a part of the work**: a safe point gives the collector 0.1 ms, shared by the
  thread's region (`snakehead::gc::collect_paced`) and the shared heap, in slices of 64 objects or 256
  references, one page, or half a megabyte given back to the system; a list or a dict is traced in
  pieces too. A mark that falls behind is stepped more often, down to every 2 KiB allocated, not longer.
  A program without threads has the same steps ("How long a step is", below).
- **What a thread makes at once it pays for**: a step after a large allocation is longer by the
  part of its region's room that it used ("The bound on the heap", below), and, once the threads promoted a
  quarter of what a cycle has room for, one for each byte it promoted. Without it a cycle falls
  behind such a thread and ends in a stop of tens of milliseconds, or hundreds.
- **A stop ends the steps under way** at their next slice, and is waited for awake for 50 µs, about what
  the system takes to put a thread to sleep and to wake it.

What still takes longer, and why:

- **One operation is one step.** No stop is taken inside an operation of the runtime, so all threads wait
  for the one in it: up to 3 ms for a copy of a list of a million ints, 33 ms for a sort of it, 10 ms for
  `"".join` of a million strs. To stop there an operation would have to be reviewed for what it holds.
- **A structure stored where others reach it** is promoted whole before the store ends (T7): 40 to 85 ms
  for a million nodes, for the thread that stores it and for a stop asked for meanwhile. The last
  stop of a cycle took up to 3.5 ms in a program that does nothing else.
- **A change of all of a large shared container** (`clear`, `sort`) while the shared heap is marked first
  shades what it holds, under its lock.
- **More threads than cores**: a stop waits for a thread that is not scheduled.
- A recursion without a loop that allocates nothing stops nowhere until it returns.

A loop that allocates nothing stops at its interrupt check: with one thread in a loop of ints or of floats, the
longest of 184 stops took 0.14 and 0.16 ms. The check's cost is below what can be measured: nbody's
inner loop without its safe points takes the same time.

**What threads cost the work of one thread** (clang 18, Linux, 4 cores; the least of several runs, which move by several per cent). A
stand-alone program that imports `threading` and makes no `Thread` is built as one of one thread. Here a thread that
does nothing was started and ended first, and shares nothing (`--release --debug=none`):

| program | default (T7) | `--threads=racy` |
|---|---|---|
| nbody, 3 million steps | +6% | +1% |
| aobench, 256 by 2 | +35 to +41% | +14 to +16% |
| bintrees, 16 | +11% | +13% |

The five loads of `bench/host_frames`, time of a frame against the same load without threads, in the default mode:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| nothing shared | 1.01 | 1.01 | 0.96 | 0.95 | 1.04 |
| `+held`: a second thread was given all the data, has read it and has ended | 1.42 | 1.20 | 1.58 | 3.12 | 1.70 |

So data that no other thread reaches costs next to nothing. Shared data costs its lookups, and an object made in each frame that goes into
a shared container costs most (churn). While a second thread is alive each change of a shared container takes its lock as well: some 20 ns, or 4 to 7 where one thread keeps changing it (design/threads-gc.md, section 14). Counted in instructions: docs/design/threads-gc.md, section 9.

#### A shadow stack, measured

Exact roots for compiled frames, so that a collection may run while they are live (at a safe
point, or with other threads stopped; SPEC.md 5.3 T5's later step), as Kotlin/Native finds
its roots. Each function that holds a reference across a point where a collection may run
links a frame of slots into a per-thread list on entry and unlinks it on return, and writes
each such reference into its slot before that point. The collector does not move objects, so
nothing is read back from a slot after the point: the value stays in its register.

First, a prototype, not committed: the generated C++ of two programs edited by hand (release
profile, ThinLTO, clang 18 on Linux x86-64). Each version, the one without frames too, had
the same test at each point where a collection could run (a flag; when set, a function that
walks every frame's slots), so that the slots' stores could not be optimised away (the
disassembly shows them). Instructions counted with valgrind (lackey); times are medians of 7
to 9 interleaved runs on a shared machine whose noise is about 5%, so the instruction counts
are the firmer figure.

| Program | Version | Instructions | Time |
|---|---|---|---|
| a tree walked again and again (`check` of bintrees on one tree, no allocation; depth 16 five times / depth 20 thirty times) | no frames | 35.7M | 0.740 s |
| | a frame of one slot in `check` | 45.9M (+28%) | 0.790 s (+6.7%) |
| bintrees (depth 12 / 18) | no frames | 94.6M | 1.691 s |
| | V1, a poll may collect: frames in `make`, `check`, `main` | 115.8M (+22%) | 1.785 s (+5.5%) |
| | V2, only an allocation collects: no frame in `check` | 105.3M (+11%) | 1.797 s (+6.2%) |

- **About 15 instructions per call** with a frame: the thread-local base, the list's head
  read, the frame's link, count and head written, the slot written, and the head restored on
  return, with one more callee-saved register. Zeroing the slots costs nothing: clang drops it
  when each slot is written before the first collection point.
- **Time grows less than the instruction count** (+5 to 7% here): both programs wait on
  memory. They are the worst case, functions of a few instructions called millions of times;
  a function that holds no reference across a call needs no frame, so loops over value types
  (nbody, aobench) should cost nothing. Not measured.
- **What would lower it.** (1) The list's head in the thread's runtime context, which
  `snakehead::activation` already reaches in every function: two or three instructions
  fewer. (2) A collection only at an allocation and at the safe points chosen for it (V2):
  a function that allocates nothing has no frame; here that halved the added instructions.
  (3) A frame only where liveness needs a slot, from the effects pass (which functions may
  reach an allocation or a safe point) and the lowering's temporaries (`seq`), which already
  name a value that lives across a call.

**Measured in the compiler**, before the collector read the slots (what is built now is in the next section). The compiler
then made the frames only where its environment set `SNAKEHEAD_SHADOW_STACK`
(`compiler/ocaml/src/lower/shadow.ml`, `runtime/include/snakehead/gc/shadow.hpp`). A slot was one word,
written where its local is declared or assigned. Three modes, and
a fourth, `ctx`, below:

- **all**: a frame in every function that has a reference to keep;
- **alloc**: (2), a frame only in a function that may allocate, by the effects pass's
  allocation site (the one `@noalloc` reads: an allocation, a call of a function that may
  allocate, a call of a function value). A function that allocates nothing, and calls nothing
  that does, has none: no collection can run while it is the innermost frame, and a reference
  it holds is held by no frame above it across a collection;
- **live**: (2) and (3), a slot only for a local used after a call made while it holds its
  value (any call counts as one that may allocate), no frame without a slot, and the frame
  pushed at the first statement of the body that needs it, so that a path returning before it
  (the leaf of `make`) pushes none.

`bench/shadow_stack/measure.py`, clang 18 on Linux x86-64, release profile with ThinLTO; the
three benchmarks of `bench/`, `pixels` of the corpus, and two programs written for it:
`words.py` (strings and a dict: split, count, f-strings, sort) and `interp.py` (an expression
parser that allocates a tree of objects, and an evaluator that calls through virtual methods
and allocates nothing). Instructions counted with valgrind (cachegrind) at a small size; times
the median of 11 interleaved runs at a large size, on a shared machine (noise about 2 to 3%).
The corpus gives the same results in every mode (`tests/corpus_test.py`, "All equal").

| Program | Functions with a frame (live / alloc / all) | Instructions, live | alloc | all | Time, live | alloc | all |
|---|---|---|---|---|---|---|---|
| aobench | 2 / 2 / 7 | +0.0% | +0.0% | +8.5% | -0.4% | +0.3% | +3.1% |
| nbody | 1 / 1 / 5 | +0.0% | +0.1% | +3.0% | -0.4% | 0.0% | -0.4% |
| bintrees | 2 / 2 / 4 | **+5.7%** | +12.8% | +48.2% | **+2.3%** | +7.1% | +19.4% |
| pixels | 3 / 3 / 5 | +0.0% | +0.0% | +1.8% | -1.1% | -2.2% | -3.5% |
| words | 5 / 5 / 5 | +0.2% | +0.7% | +0.7% | +2.1% | -0.6% | -0.5% |
| interp | 6 / 6 / 15 | +0.7% | +0.9% | +4.7% | +2.2% | +3.0% | +2.9% |

- **A function that allocates nothing needs no frame**, and that is most of the gain: the hot
  functions of aobench, nbody, pixels and `interp`'s evaluator have none, and their programs
  cost nothing. bintrees' `check` loses its frame the same way.
- **What is left is an allocating function called millions of times.** bintrees' `make`
  allocates a node and calls itself twice: +5.7% instructions with (2) and (3), against +48%
  with a frame everywhere. Half its calls are leaves, which push no frame once it is pushed
  where needed.
- **Times move within the noise** except bintrees; `words` and `interp`, which allocate
  strings and objects everywhere, add under 1% of instructions, as their hot loops run in a
  function whose frame is pushed once.
- **What it leaves out**, so the cost is a little under the real one: a value held in a C++
  expression across a call (`f(g(), h())`), a local assigned through a compound operator, and
  a structured binding.
- **(1), the head in the runtime context** (`ctx`, measured after the others: off, live and ctx
  only, 15 runs). The head is a field of the thread's `Context` (`shadow_frames`), reached
  through the `snakehead::activation` that a function counting its depth already holds
  (`SNK_ROOTS(N, depth_.context())`), and the frame's link is kept in a local whose address
  does not escape, so unlinking is one store. bintrees' `make` then keeps one callee-saved
  register fewer, and a frame costs 13 instructions instead of 16, its two slot stores
  included (334,510 frames at depth 12: +5.36M instructions live, +4.36M ctx). Instructions
  +4.6% instead of +5.7%; the time does not move (+2.7% against +2.8% in that run): the
  program waits on memory, not on these instructions. The other programs stay at +0.6% or
  less. A fatal error's jump puts the head back: the frames it jumps past
  run no destructor, so each host entry's record (`Recovery`) keeps the head, as it keeps
  the depth (`runtime/src/errors.cpp`; `tests/runtime/exceptions.cpp`, `shadow_frames`).
- **The price of (2)**: a thread stops for a collection only where it allocates (or at a point
  with its frame pushed). A long loop that allocates nothing, in a function with no frame,
  delays a stop-the-world collection by its length, as Go's loops without calls did before Go
  1.14. In a program with threads a loop therefore stops at its interrupt check too
  ("The pauses of threads", above).

So exact roots by a shadow stack cost a few per cent in the worst case measured (about 2.5%
time, 4.6% instructions with (1) to (3)) and nothing elsewhere. They are the way taken (SPEC.md 5.3 T5): exact
roots, no conservative scan, no LLVM.

**Why not the others.** A conservative scan of the stacks with a precise heap (as JavaScriptCore
and Blink's Oilpan do) costs generated code nothing, and Snakehead moves no object, so nothing
would need pinning; but it does not work on WebAssembly, which has no stack to read, and a stale
word keeps an object alive. LLVM IR with `gc.statepoint` gives stack maps with the references
kept in registers, but clang offers them to no C++ source, so the compiler would emit IR: a
second backend. WasmGC, where the engine keeps the roots, is left as a later choice for
WebAssembly alone, since the object model would change with it.

#### The shadow stack

SPEC.md 10 puts collection while compiled code runs in Snakehead 0.2, with the frames measured
above. Built (the four steps of its order), and on by default: the compiler builds `live` (which
`ctx` names too) unless its environment sets `SNAKEHEAD_SHADOW_STACK` to another mode (`off`:
none, Snakehead 0.1's code; `alloc`, `all`: measured above):

- **Typed slots** (`runtime/include/snakehead/gc/shadow.hpp`; the words, `roots.hpp`). `SNK_ROOTS(this, p, (T) x)`
  declares a frame with a slot for each local, by its name: `p`, a parameter or a local declared above, is stored at once,
  and x, of the type T, is declared later. A slot holds its local's bytes: a reference is one
  word, a tuple, a union, an `Any` or a value class's value is copied whole, and nothing is
  constructed (a `list` made by its default constructor would allocate). The compiler spells
  each slot's type from the local's declaration, `decltype(p)` for a parameter and
  `decltype(this)`; a local declared `auto`, or a name declared with two types, has an `Erased`
  slot (up to 24 bytes and the function that traces them; 64 for a value the pass bound itself,
  below). `SNK_KEEP(x)` stores x and `SNK_DROP(x)` empties its slot (`root<k>` and `unroot<k>`, k the slot's number). The words
  are macros of `check.hpp`, which a module of the module form then includes, as a macro does not cross a module boundary.
  The passes write calls of `root<k>`; the printer writes the words and the names ([readable-cpp.md](design/readable-cpp.md)).
- **Objects in their function's frame** (`snakehead::stack<T>`, 5.1): the storage is a slot from
  its declaration, whatever the liveness of the pointers to it, and the declaration clears its
  type, so a collection before `make()` traces nothing there; then the object's fields are
  traced through its type, since the tracer's `mark()` passes by memory outside the heap.
- **The roots.** `core.cpp` registers `snakehead::shadow::trace_frames`, which traces every frame
  of the collecting thread's list. A job's heap traces only the frames above the job's start
  (`JobState::shadow_base`): below it, on the caller's thread, they are the caller's heap's.
- **Safe points** (`compiler/ocaml/src/lower/shadow.ml`, `with_safe_points`), in a function that may
  allocate and counts its depth (below): `snakehead::shadow::safe_point()`, written `SNK_GC()`, at the head of each
  loop's body that calls anything, before its statements (step 4), and outside loops after the
  first statement on each path that makes a call which may come back to the function (a call of
  the program's code), which covers a recursion with no loop. A function on no cycle of calls has none for that reason
  alone, unless a loop of the runtime may call it (sorted()'s, of its key: `Effects.called_by_name`): it runs a bounded number of times between two. A later one follows only a statement
  that calls something of the runtime which may allocate any amount (a list built, a string
  formatted). None follows a statement that only makes an object of a fixed size or does int
  arithmetic, so a leaf that makes one node has none: what calls it does. It goes after the
  tests that follow the call (an exception the call left pending is tested first), and none
  after a return or a raise. They are put in before the liveness,
  so that a reference live across one is in a slot, or given to it (below). A safe point tests
  one thread-local flag, `snakehead::gc::step_wanted()`. The heap keeps how far the bytes allocated are from
  the mark the last step set (`State::due_at`: 16 KiB on while a mark, a sweep or the walk is
  under way, down to 2 KiB when that falls behind, otherwise the allocation that makes a mark due) as one number, negative
  until then, so that the allocator's addition says by its sign that a step is due, and raises the flag: one
  instruction more an allocation, two fewer a safe point, and the steps come at the same byte as with the compare a
  safe point made before. (Not raised by the allocator's slow path, which a class with a long list of freed cells may
  not take for megabytes.) When it answers true, `shadow::step()`
  (`core.cpp`) takes the step if every frame under way is rooted: the unrooted frames are those
  up to the program's main entry (`Context::rooted_depth`, which `enter_as` sets for
  `run_main`'s and puts back after it), or up to a job's entry (`run_job_here` sets it
  there: step 4), whose safe points then take steps of the job's heap. Under a host's entry, or
  outside any entry, it lowers the flag alone (`decline_step()`): the next
  allocation raises it again, and so does the end of an unrooted frame, where the step may be taken. Where
  no frame under way is rooted (a host's entry) no safe point can take it, and it is not due for 16 KiB more. It closes no dropped generator and calls no low-memory callback, which run
  script or host code: those wait for an idle point or the program's end.
- **Where no collection can run there is no frame** (`Effects.func_steps`, `Shadow.reach_of`). A function
  *steps* when a collection may run while it does: it allocates something other than an int, has a loop that
  allocates anything, resumes a generator, runs a with statement, calls what is not known (a function value, a
  virtual method of a host's) or calls a function that steps; a fixed point over the program, a
  method with its overrides. One that does not has no frame and no safe point, and a call of it
  is, for its caller, no place a collection can run: no safe point after it, and nothing kept across it. So int
  arithmetic, which may in principle make a big int, no longer gives a method that draws a number a frame, nor each
  of its callers a slot and a safe point. The lowering marks each call's target with what it knows
  (`Cpp.mark_pure`, `mark_quiet`, `mark_steps`; the marks print as nothing). The runtime's functions that
  reach no safe point are listed in `Shadow` by name, none guessed.
  In a function on a cycle of calls a call that may make a big int does count, and such a function steps when it
  allocates anything: a recursion is a loop.
- **A loop's step has its safe point on the paths that allocate** (`Shadow.step_safe_points`). A step has none only where
  everything in it is known to allocate nothing: a call of `len`, a float's function, a field read or stored
  (`Shadow.no_room`, `allocates_any`). What is not on that list allocates, a display and a closure as well, and so
  does a statement of which `Effects` says so (`Effects.stmt_makes`), a dict's store whose `__hash__` does; so
  does a try with except clauses, whatever is in it, since `Effects` does not count what a raise makes, and a with.
  Where only an `if`'s branch allocates, the safe point is at that branch's head. Where a statement is one int operator
  (`b.n -= 1`), which allocates only when its result is a big int, it follows the statement, for a big one
  (`safe_point_big(x)`). Otherwise it is at the step's head. So every allocation of a step has a safe point of that step
  before it, or right after it, which is what bounds the bytes allocated between two (`tests/memory_test.py`:
  garbage made in fifty-one ways). An int operator is no call in the C++, so the lowering marks it (`Cpp.mark_int`).
  A function with such a try steps, for its callers too. What `Effects` says rests on what each built-in is registered
  with: `Builtin_facts.fact` has no default for what it allocates, nor has a standard module's `@cpp`
  (`allocates=`), and an int it gives may be a big one unless `Effects.int_held_or_small` lists it.
  Two ints are made where there is no operator: one past 2**62 of a machine integer, where a store or a call takes it
  (`Effects.boxed_local`), and those of a loop over a range past 2**62 (`Effects.range_makes`).
  A runtime function that may wait while other threads run says so too (`waits=True` of `@cpp`, `~waits` of `Builtin_facts.fact`),
  as another thread may then collect what the caller holds; one that waits without having said so ends the program in the
  stress mode (`shadow::NoStep::none_here`, asked wherever a thread blocks).
  The claim is tested: in the code `SNAKEHEAD_SHADOW_STACK=check` makes, each statement said to allocate nothing is put
  between two readings of the count of allocations (`Shadow.quiet_checks`, `shadow::said_quiet`), and the stress mode
  ends the program where it moved with no exception pending. It covers what the corpus runs: not a generator's body, nor what
  a `return` gives or a loop's own condition evaluates.
  The same code looks for an exception after each statement that no test follows, and first in a branch or a loop's body
  (`Shadow.tested_checks`, `snakehead::expect_tested`): what the effects said cannot raise and did ends the program there.
  Not seen: what a `return` gives and a function's last statement, which the caller's test sees; and in a generator's body the
  statements from where it goes on after a `yield` to its next test, as `throw()` and `close()` deliver theirs there.
- **No reference only in a C++ expression across a safe point.** A function with safe points
  counts its depth, so every call of it may raise RecursionError: the lowering makes each such
  call its own statement, with its test after it, and binds what the expression evaluated
  before it to a temporary of its own (`f_1`, `tmp_1`), which the liveness then puts in a slot
  (`g(f(), h())`). A function of `stdlib/` that is not on a cycle counts nothing and may be
  called inside an expression; it gets no safe point (what it calls of the program's code is a
  call that may raise, its own statement in its body). An audit of the generated C++ of every
  case and corpus program found no call of the program's code inside a larger expression but
  those.
- **A safe point is given what has no slot** (`points_given`): a local has a slot only where it is used after a call under
  which a collection may run (a function of the program that steps, a function value, a host; the runtime's functions that
  run no code of the program's are listed). A safe point of the function's own, and a loop's interrupt check in a program with
  threads, is given the other references that are used after it: `safe_point_with(xs, ys)`, `SNK_POLLED_WITH`. Only a step
  puts them into a frame (`shadow::step_with`), so a loop stores nothing on its way round, `return f(x)` keeps nothing, and
  a function with no such call has no frame. A local without a slot is mentioned after no such call, so at every safe point
  since it got its value it was given: it never names an object that is gone.
- **A frame where it is needed, with what is needed there** (`place`, in `Shadow.frame_`): before the first statement of a
  block that makes a call under which a collection may run, with the locals of that part of the block alone. Where that
  statement is an `if` and nothing after it makes such a call (or the branches that do leave the function), each branch
  has its own frame or none: the arms of a `match` that return at once push nothing, and share no slots with the others.
  The storage of an object in the function's frame goes into the one branch that names it, if that branch leaves. The
  locals declared by then are stored as the frame is pushed. A collection runs only at a safe point, never at an allocation, so making an object
  whose `__init__` allocates nothing and int arithmetic (`bounded`) count as no call here and in
  the liveness: a local used after them alone needs no slot.
- **Stores that no collection sees are left out** (`unobserved`): backwards through the frame's block, a store of a local is
  dropped where no collection may run before the slot is written again or the frame ends, and where the local is not used
  after the next one. Without such a store the slot has null, or what it has kept alive since: but a local whose old value is
  freed by hand (an exclusive int) is stored all the same, as its slot would name a cell that is gone.
- **One slot type for every reference** (`shadow::OneObject`): a `T*`, a str, a list, a dict are one pointer to an object, and
  a slot holds that, whatever the class. Frames of as many of them are one C++ type with one function that traces them.
- **What a loop runs over, and a with's manager**, are held by C++ alone while the body runs. The
  pass binds one to a local of its own, with a slot, when an expression makes it, and also when
  the body may let go of it: a local the body assigns (`for e in q: q = [...]`), and anything
  that is no local (a field, a module variable, a closure's cell), as what the body calls may
  store another there. Before, such a list was in no slot once replaced, and a collection in the
  body freed it under the loop.
- **A with's `as` value finds its slot by the statement**, not by its place in the walk: a with
  before the frame is pushed is never walked, and shifted the slots of those after it.
- **A slot is emptied once its local is not used again** (`unroot<k>(frame)`, after the statement
  that last uses it, in the block that declares it), where a collection may still run after it: in
  the rest of the function, or in the loop's next iteration. A slot is a root for as long as its
  frame lives, so what a long-running function made, used and left would be marked by every
  collection until it returns ("The cost of 0.2's collection", below). Not for an `int`'s slot (a
  `Big` is small, and eager freeing has its own rule), an object's storage, a value the pass bound, a
  local that another is a reference to, nor in a generator's machine, whose labels enter its
  blocks anywhere.
- **A step of a stand-alone program is a time, not an amount** (`gc::collect_paced`): 0.1 ms
  (`step_ns`, `core.cpp`), however much is live. "How long a step is", below, has the figures and
  what is not cut. The next two points are of `collect_step()`, which a host may still call and
  whose budget is an amount.
- **A mark ends.** A step traces about one object per 16 bytes allocated since the last; a
  program that allocates at every statement (bintrees) makes new grey objects and barrier
  entries faster than that, and the first mark never ended (one collection in 540 MB). The
  budget now doubles every 16 steps of one mark (`Records::mark_steps`), up to the whole heap at
  once: bintrees at depth 17 finishes 18 marks and peaks at 77 MB instead of 941 MB.
- **A sweep ends** (step 4). The lazy sweep passed a fixed 16 pages or large objects per 64 KiB
  allocated, and counted against that the large objects made during the sweep, which it only
  passes over: a loop that builds a list of a thousand ints at a time (three large buffers a
  list) kept its first sweep open for 1.3 GB and peaked at 3.6 GB with 3.8 MB live. Those are
  passed over without counting, and the budget doubles every 16 steps of one sweep
  (`Records::sweep_steps`), as the mark's does: 12 MB, and the loop runs twice as fast. Four
  jobs doing the same on workers, which before step 4 never collected: 7.3 GB to 29 MB, 4.0 s
  to 0.7 s.
- **Where the frames hold what C++ alone held.** The pass also stores a slot where a local
  changes without an assignment the pass sees: a local declared with no initialiser (a default
  `list` is a new one; a raw pointer is left null), one passed by name to a call that may write
  it (a generator's `next(out)`: stored again after the call, at a loop's head and after it), a
  compound assignment (`s += t` may make a new `str`). A range-for over an expression that makes
  the range, a `with` whose manager a call makes, and a structured binding's whole are bound to
  a local of the pass's own first (`snk_held_N`), which always has a slot. A with's `as` value,
  the parameter of its body's lambda, has a slot of its own (`snk_as_N`), stored first in the
  body. A name an except clause's or a with's lambda binds shadows the local of the same name
  inside it.
- **A generator's body** (its machine, `snk_h_step`) has a frame of its own, pushed before its
  switch: `this` (its locals are its fields, traced through it, rescanned at a mark's end),
  `out` (the yield's value: the caller's slot keeps it only once the call has returned, and a
  safe point follows the yield's assignment) and the C++ locals of the body. `snk_h_next`, which
  compiled code calls from a loop that holds the generator in its frame, runs the body rooted;
  `next()`, the runtime's way in (`list(g)`, `sum(...)`, `yield from`), counts as an unrooted
  frame, as a frame of the runtime may hold what it made in no root.
- **A key function runs rooted** (`sort(key=)`, `sorted(key=)`, `min` and `max(key=)`, `list.hpp`): the runtime's frame there
  is one of slots, so a safe point in the key collects. Before, what 3000 calls of a key made (100 KB each) was all freed after
  the last: 661 MB. The elements set aside and the keys are in a heap object (`SortScratch`), traced in pieces; a key is
  shaded as it goes in, and every element as it goes back into the list, since the mark under way may have traced
  either already (`tests/runtime/key_steps.cpp`). A million elements sort in the time they did. A host's
  C++ lambda with captures, which nothing can trace, still counts as an unrooted frame.
- **A built-in that uses a generator up in dynamic code** (`list`, `tuple`, `set`, `sorted`, `sum`, `min`, `max`, `in`, `list.extend`, `set.update`;
  `walked()` and `drained()` in `dynamic.cpp`) takes a safe point after each value, as what the runtime holds there is in roots. Before, nothing that the
  generator dropped was freed until the call ended: 227 MB for the 80,000 permutations of a queens program that needs 19 MB, and half its time.
  Not of these: a built-in that is called as a value (`f = list; f(gen)`), `xs += gen`, `dict(gen)` and `frozenset(gen)`, which free nothing until they end.
- **The runtime's calls into script code** (`snakehead::Unrooted`, `errors.hpp`): a frame that
  runs script code while it holds references in no root counts as an unrooted frame while it
  lives, so the safe points under it do nothing; a fatal error past it puts the count back, as for a
  host entry. On: the iterators of `map`,
  `zip` and `filter`, a generator's close and `yield from`'s close, a generator resumed by
  `next()`; and, written by the compiler, a method the
  runtime calls by name that may allocate (`__eq__`, `__hash__`, `__repr__`, `__str__`,
  `__format__`, `__lt__`, the arithmetic operators, `__enter__`, `__exit__`; in a program with
  threads `__enter__` is rooted instead, design/threads-gc.md section 3). A generator now
  traces `caller_exc_`, the caller's handled exception, which nothing else holds while it runs.
  `snakehead::init_rooted` keeps a new object in a slot while an `__init__` that may allocate
  runs (only `init`'s frame holds it, and returns it). The guards that set the handled exception
  aside while an except clause's body, a cleanup or an `__exit__` runs keep it in a frame of
  the runtime's own on the shadow stack (`shadow::HeldException`, `errors.hpp`) instead of
  counting as unrooted: their bodies collect. (An exception raised there has the set-aside one
  as its `__context__` too, so the frame is seldom the only root.)
- **The stress mode**: `SNAKEHEAD_GC_STRESS` makes a safe point take a whole collection, at
  every one while less than 4 MiB is live and, past that, once a quarter of what is live was
  allocated since the last (a program that builds a chain of a million objects stays linear);
  the default profile poisons freed cells. `tests/corpus_test.py --stress` and
  `tests/expect_test.py --stress` build with it and `SNAKEHEAD_SHADOW_STACK=check`: the frames of "live", and in each
  function that has none, because no collection can run in it, a mark in the list of frames (`shadow::NoStep`) whose tracing is
  a fatal error that names the function. So each collection of the stress mode tests what `Effects.func_steps`
  and the list of quiet runtime functions claim. Its programs are compiled with
  `-ftrivial-auto-var-init=pattern`, and a slot refuses a local that holds that pattern, naming the
  C++ function and line (`shadow::refuse_unset`): a declaration that left a pointer unset. A local that a call of the runtime's is given is
  stored again after it only where the call writes it (`Shadow.written` lists those): in this mode the others are given as `std::as_const(x)`,
  so that the C++ compiler refuses a call that would write one. A new
  object's storage is filled with it too, and its fields are looked at once its constructor has run. What it
  found, in this order, and what fixed each: the locals above (a default `list`, a generator's
  `out`, `+=`), a range-for over a list display, a structured binding's tuple (`auto [a, b] =
  f()`), a new object during its `__init__`, an except clause's name shadowing a local of
  another type (a compile error). The corpus, the cases and the modules then gave CPython's
  results. Step 3, with generators' bodies and the guards rooted: a with's `as` value, a yield's
  value between its assignment and the caller's store, and, with 0.2's big integers merged, an
  `int` local: a `snakehead::Int` past 64 bits refers to its `Big` on the heap, so it has a slot
  like a reference (a local proven 64-bit is a `std::int64_t` and has none)
  (`tests/cases/shadow_roots.py` has each, and fails without its fix). With 0.2's dynamic code
  merged: an unpacking's temporary of a tuple of `Any` (`a, b, c = t`), wider than an erased
  slot, now declared with its type and kept in a slot of it; and the runtime's dynamic code,
  which holds its operands and a sort's lists in no root while an operator's method or a key
  function runs (`call_bound`, `call_function`, `runtime/src/dynamic.cpp`), counts as unrooted
  there (the `dynamic_cpp*` cases and the VM's dynamic cases built as C++). A method or a function
  value that compiled code itself calls on an `Any` is not under such a frame: its caller's
  frame and its own keep what they need, and the runtime keeps the function value while it
  runs, so collections run below it (`tests/cases/dynamic_callee_keeps.py`, `tests/memory_test.py`).
- **Eager freeing** (0.2's big integers, `docs/design/integers.md` section 7) gives a `Big` back
  to the heap where the compiler shows nothing holds it any more. A slot is not a holder of its
  own: a local's slot is stored again in the statement that replaces the local
  (`snakehead::replace`, `v = own::op<1>(v, ...)`), before any safe point; the local that holds
  an old value until `snakehead::drop` has a slot (a collection before the drop would free it
  first), and the pass clears that slot after the drop (`root<k>(..., snakehead::Int())`). A
  slot left holding a given-back cell would not break the mark, which passes over a cell that is
  not allocated, but would keep the object later made in it.
- **Tested** by `tests/cases/shadow_roots.py` under the stress mode (a generator's body, a with's
  `as` value, nested except clauses and a finally, calls' arguments) and by
  `tests/runtime/shadow_frames.cpp`: each kind of slot alone keeps an 800 KB list
  across a whole collection, and the list goes once the frame has returned; inside the main
  entry, safe points' steps finish marks that keep what a slot holds and free it after; under
  `Unrooted`, a host entry or outside any entry they do nothing. With the tracer not
  registered every slot check fails, and without the slot's store the safe point's does.
- **Cost** (`bench/shadow_stack/measure.py`, `live` against `off`, clang 18, release, time the
  median of 7 runs; noise here is several per cent). Since the safe points, `live` collects while
  the program runs and `off` never does, so the time and the instructions include the
  collector's work, and the peak resident memory shows what it frees:

  | program | instructions (step 2 → 3) | time (step 3) | peak, off → live |
  |---|---|---|---|
  | aobench | +0.3% → +0.4% | (noise) | 12 → 12 MB |
  | nbody | +0.8% → +0.6% | (noise) | 12 → 12 MB |
  | bintrees | +74.9% → +84.5% | +24.3% | 2141 → 204 MB |
  | pixels | +10.5% → +14.9% | −17.0% | 1472 → 222 MB |
  | words | +9.0% → +9.5% | +4.1% | 466 → 466 MB |
  | interp | +12.2% → +16.3% | −38.1% | 1957 → 12 MB |

  Step 3 (merged with 0.2's big integers, against `off` of the same build) adds the slots of
  `int` locals, which a big int needs, and the generators' frames; the times of this run are
  less steady than step 2's (aobench's `off` ran slower than its `live`).

  A program that makes garbage runs in a small heap, and where it reuses that heap's cells it is
  faster than one that keeps taking new pages (interp, pixels). bintrees pays for its marks of
  the long-lived tree, and for the frames and safe points themselves: a build whose safe points
  never take a step counts +18% instructions at depth 14 against `off` (444 M), and
  about +6% time at depth 18. Step 4's one safe point a loop iteration (against one a
  statement) took instructions from +13.4% to +10.8% on pixels and from +10.1% to +8.3% on
  words, and left bintrees (+85%, most of it the collector's marks) where it was.

Stress-tested (step 3): the corpus, the cases and the modules under clang and GCC in the header
form and under clang in the module form, the expect cases under clang: CPython's results, but
for `ledger`, whose host is a C++ module that clang 18 does not link in the module form, with
the shadow stack off too and on main as well (`vtable for tables::Shelf` undefined).

Step 4: fewer safe points, jobs collecting and the sweep's pacing (above); the stress mode on
WebAssembly (`tests/corpus_test.py --cc wasm --stress`, Emscripten 7.0.5): no program differs
from the same run without the stress mode or with the shadow stack off. Where those runs differ
from CPython, they do so with the shadow stack on or off: the module hosts are refused there, as
before, and four tracebacks named other lines (`std_traceback`, `rep_tb_reread`, `rep_tb_shared`,
`rep_traceback_module`), until the runtime gave LLVM 23's symboliser the offsets it takes. On by
default, with the benchmarks against Snakehead 0.1:

(`bench/shadow_stack/versus.py`: each program built by the 0.1 tag's compiler and by this one,
each from its own checkout, clang 18, release; the time the median of 7 runs, interleaved; the
instructions counted at the small size, where the collector does less of the work)

| program | time, 0.1 → 0.2 | instructions | peak, 0.1 → 0.2 |
|---|---|---|---|
| aobench | 0.139 → 0.139 s (+0.4%) | +1.9% | 13 → 13 MB |
| nbody | 0.284 → 0.283 s (−0.2%) | +2.2% | 13 → 13 MB |
| bintrees | 1.626 → 1.984 s (+22.0%) | +106.8% | 2141 → 138 MB |
| pixels | 1.218 → 1.128 s (−7.4%) | +75.0% | 1472 → 222 MB |
| words | 0.368 → 0.311 s (−15.3%) | +47.7% | 429 → 16 MB |
| interp | 1.862 → 1.255 s (−32.6%) | +22.9% | 1957 → 13 MB |

The two versions differ in more than the shadow stack: 0.2's `int` is of any size, and its
programs collect, so the instructions include the collector's marks and sweeps, which 0.1 never
ran. Code that does not allocate (aobench, nbody) pays about 2%. A program that makes garbage
now runs in a heap the size of what it keeps, 12 to 150 times smaller, and is faster where it
reuses that heap's cells rather than taking new pages (interp, words, pixels). bintrees, whose
long-lived tree each mark traces again, is 22% slower for 16 times less memory; the host form of
bench/bintrees_gc already paid that under 0.1. (That table is step 4's; what came of it is next.)

#### How long a step is

A step of the program's safe points was an amount of work, paced by what was allocated and doubled
every 16 steps of one mark, so its longest grew with the heap: 143 ms with a million objects
live. It is now a time box of 0.1 ms in finer slices than
`collect_until()`'s (64 objects, 256 references, one page, eight large objects between two reads
of the clock). A mark that falls behind the program is stepped more often, not for longer:
every 16 KiB allocated, and every 8, 4 and 2 KiB as a quarter, a half and all of its room (below) is
used. The roots (the frames, the globals) are scanned at
the mark's start and again at its end, and what is stored between is the barrier's.

What had to be cut for it: the trace of a dict and a set (`trace_from`, as a list's was already;
what moves entries down in a table has its trace start anew,
`gc::mark_again`), a long list of ints (its elements are looked at though few are
references), and the pages of a large freed buffer, given back to the system 512 KiB at a time.

**The rule for a container traced in pieces.** The program runs between two pieces. An operation that
moves elements without the write barrier (closes a gap, drops dead entries, sorts, makes the table
anew, takes another's storage) first calls `gc::before_move(object)`, or `gc::before_move_inside(this)`
from a member of the object, which traces the rest as it stands: an element moved from the part not
traced yet to the part that is would be freed while the container holds it. Two kinds of operation need less
than the rest of the trace, which takes some 50 ms for a million objects: one that closes a gap asks where the
trace goes on (`gc::mark_goes_on_from`) and shades the elements that move down over that place, no more than
the gap is wide (`list::moving_down`); and one that changes the order alone has the trace begin again
(`gc::mark_again`), up to four times in a mark, and finished at once after that, or a program that sorts one
list over and over would have no mark end. One that adds or replaces
an element stores it through the barrier and needs nothing else, wherever the element goes; nor does
one that marks an entry dead or drops the last ones. `trace_from`'s position counts places of the array,
not live entries, and may be past the end of an array that became shorter.
Taking another's storage needs more than finishing the receiver's trace: the receiver may have been
traced already, so the block taken and every reference in it are shaded as they come in, unless
all of it was built under the barrier in the same operation, with no step between. A new block
put in after the first piece was traced is no different.
`tests/runtime/steps_in_pieces.cpp` changes each container during its trace; a new table, or a new
operation that moves entries, is added there. A container may also leave `trace_from` out: then it is
traced whole, 10 to 20 ns an element, which with a few thousand elements is well within a step.

**The bound on the heap** (`gc::collect_paced`, which the safe points call). Steps of a fixed time
alone would let a program outrun its collector: `ys = xs[:]` in a loop allocates 800 KB a step, whose
trace takes as long as the step, and the first mark never ended (3 GB with 5 MB live). So a
mark, and then its sweep, each have a room: half of what was live (at least 512 KiB; what the last
cycle let through does not count as live here; after an allocation much larger than what is live,
half of that). A step after a large allocation is longer than 0.1 ms, by the part of the room it used:
that part of half a nanosecond for each byte in use. When the room is used up the step
ends the mark or the sweep, however long that is. So the program allocates at most about four times
what is live from one collection's end to the next, whatever the clock says
(`tests/runtime/steps_in_pieces.cpp`); in practice the peak is two to two and a half times what is live
(`tests/memory_rounds_test.py`).

Measured on a virtual machine of 4 cores, clang 18, `--release --debug=none`: a list of N nodes of which one
after another is replaced (three runs or more), then other programs (one run). Longest step in ms
of CPU time, before and after:

| program | longest step | 99.9% of steps, after | time | peak memory |
|---|---|---|---|---|
| 100,000 nodes | 11, 0.2-0.6 | 0.17 | 0.46 s, 0.51 s | 24 MB, 29 MB |
| 1,000,000 nodes | 140, 0.2-0.5 | 0.17 | 1.90 s, 1.95 s | 192 MB, 241-248 MB |
| 10,000,000 nodes | 1125, 0.3-1.3 | 0.16 | 4.90 s, 5.38 s | 1108 MB, 1100 MB |
| bintrees, depth 17 | 4.0, 0.1-0.4 | 0.16 | 0.77 s, 0.79 s | 52 MB, 34 MB |
| bintrees, depth 20 | 37, 0.33 | 0.13 | 8.8 s, 9.1 s | 300 MB, 315 MB |
| a dict of 1,000,000 strings to nodes | 23, 0.20 | 0.20 | 0.49 s, 0.48 s | 185 MB, 186 MB |
| `ys = xs[:]`, 100,000 objects, 4000 times | 0.9, 1.5 | 1.5 | 0.88 s, 1.04 s | 13 MB, 14 MB |
| `ys = xs[:]`, 2,000,000 objects, 400 times | 21, 31 | 31 | 3.1 s, 3.4 s | 158 MB, 189 MB |
| `d.copy()`, 500,000 entries, 60 times | 7.9, 16 | 16 | 2.9 s, 3.1 s | 270 MB, 228 MB |

The peak of a program that replaces small objects is up to 30% above what it was: what dies while a
mark or a sweep is under way waits for the next one, and both now take longer. A variant of the
node list measured elsewhere gave 38%, with 10% more time.

The price in time (`bench/bench.py`, large sizes, two passes of three runs before and after): bintrees at
depth 18 takes about 5% longer (1.90 and 1.94 s, then 1.99 and 2.03 s); aobench, nbody and bintrees under a
host that calls `collect_step()` are the same within the noise.

**When a mark starts.** The incremental collector starts one once twice as much was allocated as was live after the last: the
heap grows to three times what lives, and a program that keeps much has fewer marks of it. While little is live in the program's own
heap it waits longer, for eight times what is live but no more than 64 MiB (from 32 MiB live on that is the twice above): so the wait
adds less than 64 MiB, whatever the program. (`snakehead::gc::Settings::small_heap_wait`: a host may say
more before the program runs, as the compiler compiled by itself does.) A heap with next to nothing in it waits for 8 MiB (2 MiB until 0.4:
are-we-fast-yet's Storage takes 13% less time with 8, its DeltaBlue 7%, and a process a few MB more); a
thread's or a job's own for twice what is live and at least 1 MiB, as there may be many. (The threads' shared heap has a pace of its own, design/threads-gc.md.)
`SNAKEHEAD_GC_PACE=1`, an environment variable the program reads when it starts, gives the pace of 0.3 back: a mark after as
much as is live, at least 1 MiB. It takes any number from 0.25 to 16, the times what is live and the MiB of a small heap; less
is less memory and more marks. The mini collector has another way (a full arena) and does not read it.

| release, clang, x86-64; time and peak memory | `SNAKEHEAD_GC_PACE=1` | 2 (without the longer wait of a small heap) |
|---|---|---|
| a graph's loops found, much of it kept | 2.91 s, 58 MB | 2.34 s, 90 MB |
| the same without hints | 137 ms, 34 MB | 128 ms, 48 MB |
| `bintrees.py` 16; 18 | 345 ms, 25 MB; 1.71 s, 88 MB | 298 ms, 36 MB; 1.54 s, 123 MB |
| frames that replace 40,000 objects each | 122 ms, 21 MB | 108 ms, 29 MB |
| frames that replace 2,000 | 75 ms, 14 MB | 71 ms, 14 MB |
| strings and a small dict | 28 ms, 14 MB | 28 ms, 14 MB |
| nothing but short-lived objects | 28 ms, 14 MB | 31 ms, 14 MB |
| 32 threads; 400 jobs, each with garbage of its own | 36 ms; 63 ms, 14 MB | 37 ms; 62 ms, 14 MB |
| the register VM: the graph; `bintrees.py` 14 | 5.65 s, 58 MB; 143 ms | 5.24 s, 87 MB; 117 ms |

The pauses stay what they were: at a safe point of `bench/threads/pauses.py` 0.11 ms in the middle and 0.16 to 0.18 at the 99th
percentile with both, and 2.07 ms at the longest of `collect_within(2 ms)`. The longer wait of a small heap, measured beside the twice of before (2026-12-31, x86-64, 4 cores; the graph and the constraints are
are-we-fast-yet's Havlak and DeltaBlue without hints, the nodes 20 million replaced in a list of so many):

| time and peak memory | twice | up to 32 MiB | up to 64 MiB, the default | eight times, no bound |
|---|---|---|---|---|
| the graph | 525 ms, 41 MB | 477 ms, 55 MB | 459 ms, 90 MB | 454 ms, 102 MB |
| the graph, the register VM | 1357 ms, 49 MB | 1073 ms, 59 MB | 1000 ms, 94 MB | |
| the constraints | 45 ms, 24 MB | 42 ms, 49 MB | 42 ms, 55 MB | |
| 100,000 nodes | 0.50 s, 24 MB | 0.37 s, 55 MB | 0.36 s, 60 MB | |
| 400,000 nodes | 0.67 s, 84 MB | 0.71 s, 85 MB | 0.56 s, 121 MB | |

The longest pause of the nodes was 0.14 to 0.20 ms with twice and 0.16 to 0.21 ms with 64 MiB. A floor alone was worse: with 16 MiB and once what is live, the small
programs no longer fit the processor's cache and took up to a quarter longer.

A host that has a part of a frame to give calls `snakehead::collect_within(ns)` between frames: the same
slices, and never longer than its time but by a slice, whatever was allocated. So it has no bound on
the heap: a host that gives less than its scripts need sees the heap grow, and calls
`collect_step()` or `collect()` at a moment that suits it (`gc::over_heap_limit()` tells). Of a million nodes,
200 replaced a frame: at most 0.53 ms with 500 us to give, 0.24 ms with 200. `collect_step()` is as it was.

What is not cut, and how long it is:

- the scan of the roots: the frames of a recursion 900 deep took less than 0.07 ms with the step. What
  the scan at a mark's end reaches is traced in slices and the roots are scanned again, up to
  eight times; the ninth traces it whole (a program that keeps moving a structure between the heap
  and its locals);
- the generators that are suspended, which are traced again at a mark's end: 1 to 1.5 ms for
  100,000 of them, 0.2 ms for 10,000;
- the step after a large allocation (above): a few milliseconds for a list of ten million ints
  (80 MB), beside about 100 for making it;
- memory outside the heap that objects own (`ffi.new`'s) is counted neither in the room nor in what is
  live: a program that makes such blocks and drops them may have as many outstanding as it makes while
  a mark and its sweep run;
- the operating system: these are CPU times, and a step may be interrupted as any code.

Not explained: a rare step of a few milliseconds. With a million nodes live and 12 million replaced one by one (about 4,000 steps
a run), 2 runs of 5 had a step over 1 ms once (4.2 and 7.5 ms), and later 1 of 24 (2.3 ms), always one step of the run and
never the same one. The one recorded in detail had as much CPU time as wall time, no page fault and no switch to another
thread, so it was not the scheduler's or the memory's doing as the program sees it. The machine is a virtual one: 40 runs of plain arithmetic cut in pieces of the
same length had pieces up to 0.3 ms too long, but none of milliseconds.

#### Generations

`snakehead build --gc generational` (native builds; the program's own heap, where it has no threads) collects mostly what was made last. Nothing is
moved and the roots stay exact. It is for a program that keeps much and makes much that dies at once: a compiler, a checker.

- **A mark stays** set after its collection: the object is old. A collection of the young marks from the roots and from the old
  objects that were stored into since the last one, and sweeps the pages that cells were taken of since. It is due every 8 MiB
  (`SNAKEHEAD_GC_NURSERY`, in MiB; 0 turns generations off).
- **The barrier** notes the holder of each store, one word in a buffer, whatever it is (`snakehead::gc::changed`); the collection
  looks at which of them are old. It is paid by every store of a reference, so a program that stores much and keeps little is slower with it.
- **With less than 8 MiB live** (`SNAKEHEAD_GC_OLD_FROM`) every collection is of the whole heap, as without generations: such a
  heap is young as a whole. One of the whole heap also comes once what lives is three times what it was after the last.
- **It is in steps too**, of 0.1 ms. What is made while a mark is under way is not marked, or it would be old before its time: it
  comes from pages the sweep passes by, and is traced once it is built. An old object that refers to such a one is noted for the next collection.
- **A page less than half free** waits for a collection of the whole heap: its runs are short.
- `SNAKEHEAD_GC_REPORT=1` prints what it did at the program's end; `SNAKEHEAD_GC_VERIFY=1` holds each mark against one of the whole heap,
  and ends the program where one missed an object (`tests/corpus_test.py --gc-generational`).
- A program with threads, a job's heap and the register VM have the incremental collector.

Measurements, and the ways it was compared with: [design/short-lived.md](design/short-lived.md).

#### Moving the young

`snakehead build --gc moving` (native builds; the program's own heap, where it has no threads) is the collector above, but that it copies what lives of the
objects made last into pages of old ones, so that the next ones are made in empty pages again. The roots are exact as ever. A checker that keeps much took 0.7 times the
default collector's time and memory; small programs that keep little took 1.3 times its time: it is for the first kind alone.

- **What a root refers to stays where it is**: a slot of the shadow stack is a copy that the program never reads back. So do large objects, those with a
  finalizer, generators, closures and tracebacks. Everything else that is young and reached is copied, and the field it was reached through is changed
  (`Tracer::edge`, as for the mini collector's compaction).
- **A collection of the young is done at once**, some milliseconds; one of the whole heap is in steps and moves nothing. For short pauses take the default.
- **Every function's C++ is checked** as it is made (`Moves` in `compiler/ocaml/src/lower/shadow.ml`): no local is read after a collection may have run that it was in no
  slot over, and no collection runs while a reference read from an object stands beside a call in one expression. `tests/moves_test.py` runs the check over all of `tests/cases` and the
  library it uses. The runtime's own C++ has no such check: what holds a reference over a safe point there has to keep it in a slot itself, or read it again.
- **An object whose address C has** (what a cdata points to, a bytearray or an array that is lent) stays where it is. So does one that a table of the runtime
  knows by its address; a new such table has to call `gc::keep_still()`.
- The settings are those above; `SNAKEHEAD_GC_MOVE=0` leaves the moving out. `tests/corpus_test.py --gc-moving` collects every 2 KiB or so.

Measurements, what had to change and what is left: [design/moving_young.md](design/moving_young.md).

#### The cost of 0.2's collection

Where bintrees' time went, and what was taken out of it. Another machine than the table above
(4 virtual CPUs of a shared Xeon at 2.1 GHz, Linux, clang 18.1, release): times are the minimum
of 9 interleaved runs at depth 18, whose noise is several per cent from one series to the next;
instructions are callgrind's at depth 14, which repeat from run to run.

| build | time | against 0.1 | instructions | peak |
|---|---|---|---|---|
| 0.1 | 1.832 s | | 444.0 M | 2142 MB |
| 0.2 before, `off` (no frames, no safe points) | 1.840 s | +0.4% | 497.1 M | 2142 MB |
| 0.2 before, safe points that never take a step | 2.188 s | +19.4% | 658.1 M | 2141 MB |
| 0.2 before | 2.315 s | +26.3% | 994.2 M | 157 MB |
| now, safe points that never take a step | 1.945 s | +6.2% | 561.3 M | 2142 MB |
| **now** | 1.872 s | **+2.2%** | 845.6 M | 80 MB |

(another series the same day: 0.1 1.875 s, before 2.375 s, +26.7%, now 1.985 s, +5.9%.)

- **Frames and safe points were the larger part of the time**: 161 M instructions, of them
  now 64 M. `make` pushed a frame in its leaf calls too, had five slots in it, stored two
  of them again after the call that takes them, and had three safe points a call; `check`,
  whose `int` result may be a big one and so "may allocate", had a frame in its leaves and two
  safe points. Now each has two slots, one safe point, and no frame in a leaf (the rules are
  above: "Safe points", "The frame is pushed where a collection may first run"). An argument of
  a program's function or of an object's construction is no longer stored again after the call:
  the callee takes it by value.
- **Collection was 336 M instructions, now 284 M.** Timed inside the steps at depth 18: before,
  0.56 s of marks and 0.31 s of sweeps, 33 collections with up to 57 MB live; now about 0.52 s
  and 0.03 s, 90 collections with up to 28 MB live.
  - *A dead local's slot.* `check(make(stretch))` in `main` left the stretch tree, a million nodes, in
    `main`'s slot, and every mark of the run traced it. The temporary has no slot now (only the
    call that takes it uses it, and the callee keeps it), and a slot whose local is not
    used again is emptied (`unroot`). The peak halves. Marks do not get cheaper in total, as the
    pacing starts one for each live size allocated: less live, more of them.
  - *Sweeping.* A page the mark reached nothing in was freed cell by cell, a write to each. Now
    it is set aside whole (`Records::vacant`), and the allocator bumps a pointer through it before
    it takes a new page: 48 M instructions of sweep to 13 M, 0.21 s to 0.03 s (some of that time
    is not saved but moves to the allocation, which now touches the cells first: over the whole
    program the times moved within the noise, -4% to +1%; instructions -3% on bintrees, -2.5% on
    interp, -1.3% on words).
  - *Marking.* The cell's index in its page is a multiplication by the inverse kept in the page's
    header, not a division: 4% of the marks' time (0.522 s to 0.499 s).
- **The allocation path costs what it did under 0.1** (about 56 instructions an object, a few more while a
  sweep is under way).
- **Runs of free cells.** The sweep of a page of small cells only writes its bitmaps: no dead cell is touched. Allocation takes
  the free cells that stand next to each other as one run, whose bits it sets at once, and moves a cursor over it; runs of fewer than
  4 cells go to the class's free list, as every cell did. The measurements are in
  the branch claude/05-gc-experiment (docs/design/gc-experiment.md there): are-we-fast-yet's Storage -7%, Havlak -1%, DeltaBlue the same; the
  checker compiled from Python (python_of_ocaml), whose heap is in the hundreds of MB, -3 to -14%, its sweeps a tenth.
- **Small cells in steps of 8 bytes** (`alignment`; the least is `least_cell`, 16), not 16: an object of 24 bytes (a list's link of a value and the next) has a cell
  of 24, where it had one of 32. The checker compiled from Python: 427 to 372 MB and 385 to 336 MB, the time within the noise.
- **The grey objects are asked of memory 8 ahead** (`Ahead`). In 0.2 a queue of 8 cost bintrees 28% and was
  rejected: the stack visits a tree in the order it was allocated. A heap of many kinds of object, most of them in no cache, is
  different: the checker's marks take 20 to 40% less.
- **Large objects: fewer system calls, hardly any time.** Each run of pages past the range's
  frontier was made writable by an `mprotect` of its own. It is now done 4 MiB at a time
  (`commit_frontier`, POSIX). A program that keeps 12,000 strs of
  up to 96 KB (591 MB): 10,033 calls to 231, the time within the noise (1.680 s to 1.651 s; system
  0.29 to 0.32 s), as here the system's time is the first touch of each page, 150,000 faults, which
  memory that is kept must pay.
- **Large pages.** Past the heap's first 4 MiB the range is committed in pieces of 2 MiB, for which Linux is asked for
  large pages (`MADV_HUGEPAGE`; where the system's setting refuses them nothing changes). The checker compiled from
  Python (python_of_ocaml), whose heap reaches 440 MB: 3.44 s to 3.20 s and 2.68 s to 2.39 s, 41,500 page faults to 2,300, and
  as much memory. A heap that stays small keeps to small pages, which take memory only as they are touched: 73 ms before and after.
- **Rejected: a longer released run cut to serve a shorter object.** Up to twice as long as what is
  asked, the rest kept for another: pixels' peak went from 222 to 240 MB, as the pieces fit no later
  run and are not joined while they are kept. A released run serves its own length only, as before.
- **Rejected: a cell whose payload is not zeroed**, for an object that ends in bytes the collector
  never reads (a big int's digits, a str's bytes): an entry that zeroes the header alone. A spigot
  of pi's digits: -9.6% instructions, but 0.549 s to 0.556 s; 12,000 strs of up to 96 KB, -1 to
  -3%, within the noise; short strs, +1% instructions. The zeroing is of memory the program writes
  next, which it brings into the cache.
- **A later mark** (not taken in 0.2, taken in 0.4: "When a mark starts", above). What is left
  is mostly the marks of what lives. Starting one at 1.5
  times what is live instead of once gave 1.902 s against 1.985 s in one series (1.4% over 0.1;
  2.4% under it in another) with a peak of 102 MB instead of 80; at 2 times, 1.805 s (3.7% under 0.1) and
  121 MB, still less than the 157 MB of before. It is a trade of every program's and every host's
  memory for time (`Settings::heap_limit`'s default is 4 times what is live since, as at 2 times a mark begins at 3).
- **0.1's time has a cost of its own**: it never frees, and 0.8 to 0.9 s of its 1.95 s is the system
  giving it 2.1 GB of new pages (0.04 s now). In its own code it is still well ahead: 1.1 s
  against 1.9 s.

The other programs, the same way (minimum of 9 runs; the host form, 5; instructions at the small size):

| program | 0.1 | 0.2 before | now | instructions, before → now | peak, 0.1 / before / now |
|---|---|---|---|---|---|
| aobench | 0.190 s | 0.189 s | 0.190 s | 29.14 → 29.13 M | 13 / 13 / 13 MB |
| nbody | 0.389 s | 0.402 s | 0.399 s | 89.93 → 89.83 M | 13 / 13 / 13 MB |
| pixels | 1.438 s | 1.383 s | 1.227 s | 141.2 → 138.2 M | 1472 / 222 / 222 MB |
| words | 0.475 s | 0.410 s | 0.392 s | 202.2 → 198.0 M | 430 / 16 / 16 MB |
| interp | 2.328 s | 1.634 s | 1.536 s | 396.6 → 380.0 M | 1957 / 13 / 13 MB |
| bintrees, collector (`bench/bintrees_gc`) | 3.185 s | 2.507 s | 2.212 s | | 1981 / 403 / 404 MB |

**Under a host** (`bench/host_frames`: five loads a C++ host drives frame by frame, clang 18, release; a host's
entry is not rooted, so there every safe point does nothing and every slot is written for nobody): the frames and
safe points were 3 to 26% of the instructions a frame; with the first of the rules above ("Where no collection can run there is no
frame") they were 5 to 6%, and 15% on the
pool's frame of 4 us; with a safe point that tests one flag, on the paths that allocate, the pool's loop only writes its slot. **Not built: an option of the build
for a program that runs only under a host**, without frames or safe points: what is left does not pay for
a second kind of build, which would have to refuse a main entry, jobs and threads, and which a
later release's steps inside long host calls would take away again.

A vacant page may still wait to be taken when a later sweep starts, whose turn has not come to it:
its first cell is then marked like any cell taken from such a page (the first version did not, and
the sweep freed a live node; `gc_a_vacant_page_taken_before_the_next_sweep_reaches_it`).

## Objects in their function's frame (escape analysis)

The rules are SPEC.md 5.1. The pass is `compiler/ocaml/src/semantic/escape.ml`; it runs after the effects pass
and before the @noalloc classification, which uses its result. Generated code declares the
storage first in the body, `snakehead::stack<Hit> hit_obj;`, and builds it in place,
`Hit* h = hit_obj.make(...)` where it would write `snakehead::make<Hit>(...)`; locals stay pointers.
A local that escapes takes every value assigned to it along.

- `snakehead check --report=escapes FILE` prints every site with its placement and the reason; a `@noalloc`
  rejection names the escaping use ("allocates a Vec object (it escapes: returned at line 14)").
- `SNAKEHEAD_CLANG_FLAGS="-fsanitize=address"` builds with AddressSanitizer; every case and corpus
  program runs clean with `detect_stack_use_after_return=1` (Linux clang).
