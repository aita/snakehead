# An owner for shared objects

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: dropped** (checked 2026-12-25). Nothing of it was built.

This was a proposal, set aside after a review. A lock word in the
container and reads in place (`threads-gc.md`, section 9) come as near, without a third state of every container:

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| this proposal's bound (safe or not, and with no disowning counted) | 1.55 | 1.55 | 1.72 | 3.46 | 2.21 |
| the word in the container, built | 1.79 | 1.54 | 1.76 | 3.44 | 2.20 |

What the review found, and an attempt at it again would have to answer:

1. An operation that holds one lock and needs another object's (`index`, `count` and `remove` on a list of lists compare the inner
   ones under the outer one's lock) would disown the inner one with a lock held, against section 5's rule: a deadlock.
2. A tracer that marks an owned object without its lock (for a blocked owner) runs against a thread that disowns the object,
   takes the lock and has the container grow.
3. A request put on a region's list just as the region gives up owning, or its thread ends, is served by nobody.
4. A host that was given a container's storage holds it with no lock and no word of whose it is.
5. The wait for the owner's next safe point is as long as the owner's longest call into C.

Kept for the reasons, should the figures change. Terms as in `threads-gc.md`: a region is a
thread's heap; an object is shared once it was promoted; T7 is SPEC.md 5.3's guarantee (each operation of a
container is atomic, and a race never corrupts memory).

## 1. Why

After the first `start()` every object a module variable reaches is shared, and each operation of such a container
takes its lock or reads against its version. A program whose main thread works on its own world, with workers busy
on other data, pays that for nothing. Instructions a frame against the same load without threads, one thread
at work (`bench/host_frames`, the forms `+started`):

| | lcg | entities | tiles | churn | pool |
|---|---|---|---|---|---|
| now | 3.20 | 1.91 | 3.83 | 3.59 | 3.36 |
| bound: no lock for the region's own objects | 1.55 | 1.55 | 1.72 | 3.46 | 2.21 |

The bound is a runtime with the test "is the object's page my region's" and none of the rest below: it is not safe, and
it leaves out what a disowning costs. `churn` is the cost of promoting, which this does not touch.

## 2. The idea

A promoted object starts **owned** by the thread whose region it is in. The owner reads and changes it without the lock.
The first other thread that wants to operate on it has it **disowned**: the owner lets go of it at a point where
it is in no operation. From then on the object is shared as today, for good.

Only containers and fields of several words are concerned. A field of one word is one atomic access for every
thread already, and stays so: it needs no owner, and reading one disowns nothing.

## 3. State

- **Header word**, bit 0: may be shared (as built). **Bit 1: owned**, set with bit 0 by the promotion, cleared once.
- **Whose:** the region of the object's page (the side table's entry). Nothing is stored in the object.
- **Per region** (its Record): `owns`, true until the region gives up owning at all (section 6); a list of objects that
  others ask for, under a lock of its own.
- **Per thread:** `own_id`, its region's id while `owns` holds, else an id no page has.

## 4. Who may do what

| Header (bit 0, bit 1) | the page's region is | the operation |
|---|---|---|
| 0, - | mine (it cannot be another's) | plain, as today |
| 1, 1 | `own_id` | plain, but what is stored is published, and the shared mark's barriers apply |
| 1, 1 | another | disown (section 5), then as the next row |
| 1, 0 | any | the lock, or the versioned read, as today |

The owner's plain operation still writes references with a release store, since one-word fields and elements may be
read by a thread that holds the object from before.

**The collector.** Today any thread traces a grey shared object under its lock. The owner takes no lock, so an owned
object is traced by its owner alone, at a safe point, or by another thread while the owner is blocked and claimed, or
in a stop: as each region's own mark is done today. Grey owned objects therefore go to a queue of their region.

**Hoisted questions.** A loop that asks once before it (`Analysis.find_asks`) may keep only the answer "bit 0 is
clear". "I am the owner" may end at any safe point in the loop, so there it is asked at each operation.

**User code inside an operation** (`__eq__`, `__hash__`, a key function) may pass a safe point. The rule is there already:
after such a call the operation asks again and looks whether the table is still the one it knew.

## 5. Disowning

Thread A wants an operation on object O, owned by thread B. A is at the operation's beginning: it holds no byte lock
and has changed nothing.

1. A puts O on B's list and raises B's flag for safe points (`ask_to_stop`).
2. **B runs:** at its next safe point it clears bit 1 of each object on its list, with a release operation, and
   wakes who waits.
   **B is blocked:** A clears the bit itself, holding the World's lock, which B needs to leave its blocked state.
   **B has ended:** its pages are the shared space's, no thread has that `own_id`; whoever finds bit 1 clears it.
3. A waits meanwhile, and **serves its own list while it waits**: it is in no operation, so two threads that ask each other
   both go on. It counts as blocked for a stop, with its references in roots or not, as in any runtime wait.
4. A goes on with an acquire fence, then the lock.

**Order, on ARM64 too.** B's plain writes come before its release clearing of bit 1. A thread that reads bit 1 clear with a
relaxed load has seen neither those writes nor, on ARM64, an up-to-date lock word: two words, no order between
them. So the path of row 4 runs an **acquire fence** after the header's load and before the lock word is read. A
reader that still sees bit 1 set goes to the list, whose lock orders it, and finds the bit clear. B reads its own
clearing, being the one that did it, or, where A did it, through the World's lock.

**No deadlock.** The holder of a byte lock never disowns: an operation on two objects disowns both before it takes the
first lock. A thread that waits for a byte lock is not at a safe point, but whoever holds that lock finishes its
operation without waiting for anyone. A thread blocked in a `Lock` is the blocked case of step 2.

## 6. When it does not pay

One disowning costs a round to the owner's next safe point, some microseconds, or as long as the owner's longest
stretch without one (a call into C). A table of 100,000 lists that workers walk would pay it 100,000 times. So a region
counts, and after some number (64 to begin with, to be measured) it **gives up owning**: at its own safe point B sets
`own_id` to none, then `owns` to false with release. A thread that finds bit 1 set first loads the region's `owns` with
acquire, and if it is false takes row 4 and asks nobody. Objects promoted later in that region are not owned.

The cost of a program where the main thread builds the data and workers use it is then at most 64 rounds, once.

## 7. To decide

1. Whether it is worth a third state of every container. The alternative is to do nothing here: 3.2 to 3.8 on `lcg`,
   `tiles` and `pool` after the first `start()`.
2. The number of section 6, and whether giving up is by region or by type.
3. Whether the thread that made an object is the right owner. A worker's result that only main uses afterwards is owned by
   the worker until its region is handed over at its end, then by nobody.

## 8. How it would be tested

- `corpus_test --threads` under ThreadSanitizer, which sees the owner's plain accesses against a missing order.
- A stress mode that disowns at random, and one in which every safe point gives up.
- A model of section 5 with two and three threads (as `tests/stop_model_test.py` is for the stop): each order of the ask, the safe point,
  a block, an end of the thread, and a stop for a shared cycle.
- The lines that keep it right left out one at a time (the fence, the World's lock in step 2, serving while waiting),
  each of which a test has to notice.
