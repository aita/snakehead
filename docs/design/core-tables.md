# The tables of dict and set in the core

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed, not built.** How the tables under `dict`, `set` and `frozenset` move into the runtime's core
([c-core.md](c-core.md)), and what stays above it.

## What there is

- `detail::Table<K, V>` (`dict.hpp`): entries in insertion order and an index of their positions, probed
  one slot after another. The hash is Snakehead's own (`hash_key`): no order shows it.
- CPython's set table, slot for slot, since a set prints in its order. It is written three times: `SetTable<K>`
  for compiled code, `SetObj` in `dynamic.cpp`, and the VM's in `dynamic.inc`.
- Every pair of types compiles its own copy: 2.5 to 4 KB of code for a `dict[K, V]`'s basic methods, 8 to
  10 KB for a `set[T]`'s (gcc 13 and clang 18, `-O2`).

What makes them hard to share is not the probing. It is what happens in the middle of it: comparing two
keys may run the program's `__eq__`, which may raise, change this very table, or, with threads, need the table's lock
let go.

## The division

**The core never sees a key.** It holds hashes and positions, and answers one question: *which position is the next
candidate for this hash?* The caller compares, and asks again. So the core

- compares nothing, calls nothing back, raises nothing and allocates nothing;
- takes no lock, and may be called under one;
- holds no reference, so it has no barrier, no root and nothing to trace.

| In the core | In the C++ layer |
|---|---|
| the index: probing, adding, dropping, rebuilding; the sizes | the entries, typed, and their tracing |
| CPython's set slots: its probes, dummies and growth | hashing and comparing a key |
| the mixing of a hash (`hash_key` of a number, a str, a tuple) | the block an index lives in: allocated, published, traced, freed |
| the counters that say what changed | barriers, locks, exceptions, iteration's errors |

A search is a small value (`snk_probe`): the hash, the slot it has come to and, for a set, the last dummy passed. The
caller holds it between two questions. Nothing of the table is held, so the table may change meanwhile;
the counters below then tell the caller to start again.

An allocation is the caller's: the core says how many slots it wants (0: it has room), the caller makes the
block, and the core fills it from the old one. So neither `SNK_COLLECTS` nor a root is needed.

## A dict's index

A slot is 64 bits: the entry's position in the lower 32, and the lower 32 bits of its hash, the *tag*, in the
upper. The home slot comes from the tag. Two values of the position are kept for an unused slot and for a dropped one.

- **The same memory** as today's slots, which hold a 64-bit position alone.
- **A key is compared only where the tags agree**, so nearly never in vain. Today a str key is compared, or a dead
  entry looked at, at every slot passed.
- **Growing reads no key and hashes none**: the tags place the slots again.
- **The limit** is 2**32 - 2 entries. An entry of an int and an int has 24 bytes, so such a dict has 100 GB, of a heap
  of 256 GB at most: past the limit it is the memory error.

A trial of the search and the insertion alone (nanoseconds, the smallest of 5 to 300 runs, on a machine
that was busy; the trial has no write barrier, so its insertions gain a little too much):

| | gcc 13, int keys | gcc 13, str keys | clang 18, int keys | clang 18, str keys |
|---|---|---|---|---|
| insert, 100 entries | 37.5 → 23.5 | 93.4 → 41.6 | 42.8 → 30.1 | 98.5 → 44.7 |
| insert, 10,000 | 44.4 → 44.2 | 112 → 70.8 | 52.7 → 47.0 | 107 → 65.7 |
| find, there, 100 | 4.8 → 4.7 | 24.5 → 15.2 | 6.1 → 7.4 | 26.7 → 26.6 |
| find, there, 10,000 | 4.8 → 3.8 | 35.3 → 32.0 | 5.6 → 5.4 | 34.0 → 30.3 |
| find, not there, 100 | 2.2 → 2.6 | 12.6 → 11.0 | 5.0 → 5.6 | 20.4 → 11.0 |

**Int keys leave the tags' comparison out.** There it is work the comparison of two keys does already, and
costs up to 1 ns. The question to the core is inline, so it has a second form that gives every position it
passes; keys that compare in an instruction or two (ints, floats, enums) use that.

**A small table has the same form, with 16 slots at first, not 8.** Two other ways were tried for up to 8 entries, with keys asked
for in random order (one core, the smallest of 60 to 400 runs):

| nanoseconds, gcc 13 / clang 18 | today | tags | no tags | a look over 8 tags | a look over the keys |
|---|---|---|---|---|---|
| int, find in 3 | 3.9 / 3.1 | 3.8 / 3.5 | 3.0 / 2.8 | 10.0 / 5.1 | 2.3 / 3.1 |
| int, find in 8 | 3.6 / 3.1 | 4.1 / 3.5 | 3.0 / 2.8 | 11.3 / 5.1 | 7.9 / 7.7 |
| str, find in 3 | 27.4 / 28.2 | 27.7 / 28.1 | 26.7 / 23.7 | 36.0 / 25.4 | 21.4 / 16.7 |
| str, find in 8 | 34.5 / 28.1 | 32.8 / 27.5 | 35.9 / 30.2 | 36.9 / 26.0 | 39.7 / 37.1 |

- Looking over the tags in a row loses to the first probe, which nearly always meets the key.
- Looking over the keys, with no hash, wins for one to three entries and loses at eight. It would be a third form, in the caller, for
  2 ns with ints and 5 to 15 with strs. Left out until a program shows the need.
- What a table without an index does win is the making of one. Most of that is the growth from 8 slots to 32 at the sixth entry, and 16 slots at
  first win it too: 8 entries added take 7.5 to 19 ns each where they took 25 to 65 with ints, 15 to 33 where they took 54 to 112
  with strs. Fewer entries take the same, within the noise, or less than today, twelve up to 10% more with ints. A dict of up to 5 entries is 64 bytes
  larger, one of 6 to 10 is 128 smaller.

**A removed entry.** Its slot is marked dropped at once, by the core, so that no search meets a dead entry. The
entry keeps its place and is marked dead, as today, and `first`, the first live position, is kept for a dict
used as a queue. Removing the last entry (`popitem`) drops its slot too, so no slot names a position that is gone. A dropped
slot is not taken again before a rebuild; the core counts dropped and live slots together against the size.

**A rebuild with dead entries** closes the gaps, which moves positions. The core first reads the tags out by
position into scratch, the caller moves its entries, and the core places the new positions.

## A set's slots

Unchanged: 16 bytes, the whole 64-bit hash (CPython's order at the next growth depends on all of it) and the
position of the element, or unused, or a dummy. The core has CPython's four steps: the probe, the place
an added element takes (the last dummy passed), the insertion into a clean table, and the size to grow to. The
three copies become callers of them.

What a union, an intersection or a difference does in which order (which set is walked, when it grows) is CPython's
too, and runs `__eq__` between its steps, so it stays above the core. It becomes one template over the three tables, in
place of three texts.

## When a comparison changes the table

The caller, for a key whose comparison may run code (`key_runs_code<K>`):

1. asks for the next candidate, and copies its key out of the entry (the copy is a root);
2. compares the whole 64-bit hashes, then identity, then `__eq__`, with no lock held;
3. gives up if an exception is pending;
4. looks at the counters: where they say the answer may be stale, it starts the search again with the same hash.

The core keeps two counters, for the two rules there are:

| Counter | It counts | Who asks |
|---|---|---|
| `layout` | rebuilds and clears | a program without threads: CPython starts again only then, or where the candidate itself is gone. A stricter rule would call `__eq__` more often than CPython does, which a program can see |
| `version` | every key added or removed | a program with threads: another one may have added this very key in a slot already passed |

The entries of such keys keep their 64-bit hash: `__hash__` runs once an operation, as in CPython, and a tag
that agrees by chance (1 in 2**32) must not call `__eq__`. Entries of other keys keep none.

## Threads

- **Locks.** The caller takes the holder's lock around: a question to the core with the copy of the
  candidate's key; and a change with the check of `version` before it. Since the core calls nothing back,
  no code of the program can run under the lock, by construction and not by care.
- **Two locks at once** (a union of two shared sets) never happen: the elements of one are copied out in pieces
  under its lock, then added under the other's.
- **The deletion barrier** (what the marker has not seen of an entry about to be overwritten or dropped) and the one before entries
  move stay with the typed entries, in the C++ layer, before the call into the core.
- **An index has no references.** It needs publishing when its block is new, and no barrier when a slot changes.
- **Reads take the lock** too. Reading without it would need the index and the entries replaced together; not proposed.

## The hash of a dict's key

It moves as it is, with one proposal to measure. A str's is FNV-1a, a byte at a time; words of eight bytes,
multiplied to 128 bits and folded, would take a fraction of it for a long key. Neither resists keys chosen to collide,
nor does a set's, whose key is fixed so that its order is CPython's under `PYTHONHASHSEED=0`. For
a dict a seed for each process would cost nothing and show nowhere. That is a decision about safety, not
about the core: see the questions.

## What it should give

- One text of CPython's set algorithm instead of three, and one of the index.
- Code: the probing, growing and dropping leave each type's copy. A guess is a third to a half of a dict's; to be measured.
- Speed: no workload slower by more than 3% in instructions; growing and str keys faster. Int keys use
  the form without tags, and a table starts with 16 slots.

## Order of the work

Each step is a commit with figures, and leaves everything working.

1. The key's hash into the core, values unchanged.
2. The dict's index, with the counters. Judges: random operations against CPython, keys whose `__eq__` and
   `__hash__` raise, change the table and count their calls, the threads' tests, the collector's stress modes.
3. The set's slots under `SetTable`, then under the dynamic code's and the VM's sets. Judge: the order of random sets
   after random operations, equal to CPython's in all three.
4. The set operations as one template.
5. The str's hash, if question 2 is answered so.

It starts when the tables' other changes are in one branch: kept hashes, `first`, the locks.

## Questions

1. **The limit of 2**32 - 2 entries**: is the memory error above it acceptable? The alternative is a second form of the index with 128-bit
   slots, chosen by size, which nothing else needs. Proposed: accept it.
2. **A seed for a dict's str hash**: (a) none, as today; (b) one for each process. Proposed: (b), off under
   the deterministic modes.
3. **Dropped slots reused before a rebuild**: (a) no, as proposed: simpler, and a dict that adds and removes in turn
   rebuilds its index every so often, as today; (b) yes, as CPython does. Proposed: (a), measured on a queue and an LRU cache.
4. **The entries themselves** could follow into the core later, moved by their size and traced by a function of
   their type. Nothing here needs it. Proposed: decide when the containers written in Python are designed.
