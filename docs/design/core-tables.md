# The tables of dict and set in the core

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the division is reviewed and worth building; the rest is proposed, and nothing is built.** How the tables under
`dict`, `set` and `frozenset` move into the runtime's core ([c-core.md](c-core.md)), and what stays above it.

## What there is

- `detail::Table<K, V>` (`dict.hpp`): entries in insertion order and an index of their positions, probed one slot after
  another. The hash is Snakehead's own (`hash_key`): no order shows it.
- For a dict whose keys run the program's `__hash__` or `__eq__`, CPython 3.14's table is being built (`HashedTable`), since
  the calls are results of the program and their order is CPython's (SPEC.md 4.2, decided).
- CPython's set table, slot for slot, for every set: a set prints in its order. It is written three times: `SetTable<K>`
  for compiled code, `SetObj` in `dynamic.cpp`, and the VM's in `dynamic.inc`.
- Every pair of types compiles its own copy: 2.5 to 4 KB of code for a `dict[K, V]`'s basic methods, 8 to 10 KB for a
  `set[T]`'s (gcc 13 and clang 18, `-O2`).

What makes them hard to share is not the probing but what happens in the middle of it: comparing two keys may run
the program's `__eq__`, which may raise, change this very table, or, with threads, need the table's lock let go.

## The division

**The core never sees a key.** It holds hashes and positions, and answers one question: *which position is the next candidate for this
hash?* The caller compares, and asks again. So the core

- compares nothing, calls nothing back, raises nothing and allocates nothing;
- takes no lock, and may be called under one;
- holds no reference, so it has no barrier, no root and nothing to trace.

| In the core | In the C++ layer |
|---|---|
| the indexes: probing, adding, dropping, refilling; their sizes | the entries, typed, and their tracing |
| comparing hashes, which it reads in the entries by an address and a step | hashing and comparing a key |
| the mixing of a hash (`hash_key` of a number, a str, a tuple) | the block an index lives in: allocated, published, traced, freed |
| the counters that say what changed | barriers, locks, exceptions, iteration's errors |

## Which table

| | Plain keys: ints, floats, strs, bools, enums, tuples and unions of them, identities | Keys that run code |
|---|---|---|
| dict | **the short index**, below: Snakehead's | **CPython's dict index** |
| set | CPython's set slots | CPython's set slots |

No program can see how a plain dict probes. Of the others it sees each call. The case that shows it: A, B and C have one hash; A is removed; D, of the
same hash, is added; E is looked up. CPython puts D in A's slot and compares D, B, C. An index that does not take dropped slots again
compares B, C, D.

## The short index: a dict of plain keys

A slot is an entry's position and a part of its hash, the *tag*. Zero is an unused slot, one is a dropped one, and position
`p` is stored as `p + 2`: an index is made by clearing its block, and the allocator's blocks are clear already.

**The tag is the low bits of the mixed hash**, for every kind of plain key: `hash_key`'s result after `key_mix`, a str's and a tuple's
too. The home slot is the tag under the mask. The next slot is the one after.
**The entry keeps the tag too**, in the bytes beside its `live` mark that are padding today: no entry of a key or a value of eight bytes grows. The core reads the tags as a
column, an address and a step, and knows nothing else of an entry.

**Two forms**, by the number of slots:

| | Slot | Position | Tag | Up to |
|---|---|---|---|---|
| short | 32 bits | 16 | 16 | 65,536 slots: 43,690 entries |
| long | 64 bits | 32 | 32 | 2**32 slots: 2,863,311,530 entries |

- **The limit** follows from the tag: homes come from 32 bits, so there are at most 2**32 slots, two thirds of them taken. Dead
  entries count until the next refill. Past it, a dict that is full of live entries stops with 4.3's fatal error, memory exhausted. With an int and an
  int an entry has 24 bytes, so that is a dict of 69 GB.
- **A first index has 32 short slots**, 128 bytes, enough for 21 entries. Today's first has 8 slots of 8 bytes, and grows at the sixth
  entry to 32 of them.
- **Small targets** never leave the short form unless a dict passes 43,690 entries, and nothing in its probes multiplies. There the hash itself is made in
  32 bits (`size_t` is; the tag needs no more), as the 64-bit mixing costs two 64-bit multiplications a key.
- The long form is out of line: one test of the form an operation, and no second copy of the loop in the caller.

**Int keys do not compare tags.** This is a requirement: their own comparison is the same work. The question has two forms, one that
gives a candidate where the tag agrees (strs, tuples, unions) and one that gives every live position it passes (keys that compare in an
instruction or two).

**Removing.** The slot becomes a dropped one at once, so no search meets a dead entry. Dropped slots are not taken again before a refill
(decided): live and dropped slots together count against two thirds. The entry keeps its place and is marked dead, and
`front`, the first live position, serves a dict used as a queue.

**Removing the last entry or the first** (`popitem`, a queue, an LRU cache) must find its slot. The entry's tag gives it, so no key is hashed again.

**Refilling.** The caller moves its live entries together, the barrier before it. The core then places each entry's position by its tag, in a cleared block. No key is read, none is hashed,
and there is no scratch memory for anyone to own.

## CPython's dict index: keys that run code

As `Objects/dictobject.c` of 3.14 has it, so that `__hash__` and `__eq__` are called as often, on the same operands and in the same order:

- the hash is the key's own (`element_hash`), 64 bits and **not mixed**: the probe is `i = 5 * i + perturb + 1`, `perturb` shifted by 5;
- 8 slots at first, two thirds usable, `used * 3` at the next growth, and the sizes that `copy()` and `update()` choose;
- an added entry takes the first slot that is unused or a dummy. Slots used up, not live ones, decide when it grows;
- **a refill places the entries in the order of their positions**.

The entry keeps its whole hash, which the core reads as a column, as it does the tags. So the core itself compares whole hashes, and refills without the keys.
A slot is a position of 32 bits.

## A set's slots

Unchanged: 16 bytes, the 64-bit hash (CPython's order at the next growth depends on all of it) and a position, unused or a dummy. The core
has four steps: the probe, the slot an added element takes (the last dummy passed), the insertion into a clean table, the size to grow to. The three copies become callers of them.

What a union, an intersection or a difference does in which order is CPython's too, and runs `__eq__` between its steps, so it stays above the core, as one
template over the three tables in place of three texts.

## The protocol of an operation

A search is a value the caller holds between two questions: the slot, `perturb` for CPython's tables, the last dummy for a set. With the position that
is more than 16 bytes, which the usual conventions return in memory; so the questions are inline functions, and only
refilling and the long form are called (measured below).

**A search with code between the questions** (keys that run code):

1. `__hash__`, once. If it raised, stop.
2. Ask for the next candidate. None: the key is not there.
3. Copy the candidate's key out of the entry: the copy is a root. The same object: found.
4. `__eq__`. If it raised, stop: the table is as it was.
5. **Is the answer still about this table?** Compare the counter with its value before step 4, and the *key* now at that position with the copy. Whether the position is live
   is not enough: the entry may have been removed and another put in its place. If either differs, start at step 2 with the same hash.
6. Equal: found. Otherwise step 2 from the next slot.

**Adding, after a search that found nothing.** From here to the end nothing runs code, raises or stops:

1. The last comparison's test (step 5 above) held, or no comparison was needed.
2. Is there room? If not: the size (core), the new block (caller), the entries moved (caller, with the barrier before a move), the refill (core), the block published.
3. The key and the value published and shaded. This is done again here though a caller may have done it before: an `__eq__` may have shared the dict since.
4. The entry written, then its slot. **The core finds the free slot itself**, from the hash. The search's own slot is used only where nothing could have come between:
   for a plain key, when step 2 had room.
5. The counters.

An allocation that fails ends the program (4.3), so step 2 leaves no half-made table that anything reads.

**One probe for find-or-insert.** For plain keys, `d[k] = v`, `setdefault` and `d[k] += 1` with a default ask once: the search ends at the slot
an added key takes. For keys that run code, each does what CPython does: `setdefault` hashes once, `d[k] += 1` is two operations.

**Copies.** `copy()` of a dict takes the index's block as it is when no entry is dead, and refills by tags otherwise. `update()` from a dict passes each tag along with
its entry, so no key of the other dict is hashed. The same holds for the unmixed hashes of CPython's tables.

## The counters

| Counter | It counts | Who asks |
|---|---|---|
| `layout` | what moves entries: refills, clears, `popitem` | every search with code between its questions: CPython starts again only then, or where the candidate itself changed. A stricter rule would call `__eq__` more often than CPython |
| `version` | every key added or removed | programs with threads: tables whose slots are taken again, so CPython's dict index and the sets. Another thread may have put this very key in a slot already passed |

A plain dict needs neither: its search is not interrupted, and it does not take a dropped slot again. Without threads `version` is compiled out, and a plain
dict's table has no counter at all.

## Threads

T7 of SPEC.md 5.3 is the rule.

- **Plain keys**: the whole operation, search and change, is under the holder's lock. Nothing in it runs code.
- **Keys that run code**: the lock is held for a question with the copy of the candidate's key, and for the adding steps 1 to 5 as one. It is let go for `__hash__` and `__eq__`. Since the
  core calls nothing back, no code of the program can run under it.
- **Two dicts** (`update`, `|=`): with plain keys both locks are held, in the order of the addresses, and the operation is one. Only with keys that run code
  is the other dict copied first, under its own lock, and its entries added one at a time.
- **Growth allocates under the lock.** An allocation runs no collection and waits for no stop: the only lock inside it is the page space's, which is always
  the innermost. Making the block before taking the lock would need a size that may be wrong by then.
- **The deletion barrier** and the one before entries move stay with the typed entries, before the call into the core. An index has no references: its
  block is published once, and its slots need no barrier.
- **Reads take the lock** too.

## The hash of a dict's key

It moves as it is. Whether a str's should depend on a secret is a question of safety, for the owner (question 2 below).

## Measured

Trials of the tables alone, with the write barrier, in instructions for one operation (callgrind, x86-64, `-O2`; gcc 13, then clang 18). `n` is the size of the
dict. "Today" is `Table`; the trial has the short form with the tag in the entry, tags compared for strs and not for ints. `find` looks up every key in turn; `queue` removes the first entry
and adds one.

| | gcc, today | gcc, trial | clang, today | clang, trial |
|---|---|---|---|---|
| str, find, n = 8 | 227 | 232 | 213 | 221 |
| str, find, n = 1,000 | 258 | 230 | 238 | 215 |
| str, not there, n = 1,000 | 255 | 167 | 240 | 160 |
| str, building a dict of 8 | 618 | 274 | 590 | 247 |
| str, building one of 1,000 | 539 | 286 | 502 | 256 |
| str, `setdefault`, n = 100 | 1,204 | 563 | 1,135 | 506 |
| str, build and `popitem` all, n = 100 | 772 | 367 | 712 | 336 |
| str, `queue`, n = 100 | 504 | 286 | 480 | 260 |
| int, find, n = 8 | 49 | 56 | 65 | 68 |
| int, find, n = 1,000 | 56 | 63 | 69 | 74 |
| int, not there, n = 1,000 | 60 | 66 | 76 | 81 |
| int, `d[k] = v` of a key there, n = 1,000 | 107 | 107 | 112 | 92 |
| int, building a dict of 8 | 338 | 162 | 342 | 152 |
| int, building one of 1,000 | 228 | 183 | 230 | 175 |
| int, `queue`, n = 100 | 232 | 186 | 240 | 182 |

- **An int's find is not settled.** It takes 3 to 7 instructions more here, 4 to 14%, where 3% is the limit. Other ways to write the same loop gave from 2 fewer than today to 14 more, and no
  one of them was best with both compilers. Step 2 of the work is not done before this is within the limit.
- **A dict of one entry** costs more to make than today with gcc and ints (440 to 460) and to change in turn (314 to 419): its first block is twice as large.
- **The tag in the entry** is worth its place: without it `queue` of strs takes 439 and 388 at n = 100, and `popitem` 497 and 445.
- **Testing the form** costs a find 2 to 7 instructions and a store 7 to 12; `setdefault` with clang 45, as the search is no longer in line with the adding.
- **In line or called.** A question to the core as a call costs an int's search 3 to 30 instructions more, a str's 5 to 12.
- **CPython's index** (`HashedTable` against the same in the core, str keys treated as keys that run code): with the question called, a find takes 3% more with gcc and 11% more with clang; in line,
  2% more with both. Storing to a key that is there takes 4 to 16% more in line, not explained yet. This trial kept the hashes beside the slots, not in the entries.

**A look over 8 tags in a row** in place of an index was tried for small dicts: finding an int took 5 to 11 ns against 3 to 4 today, so there is no such form.

## Order of the work

Each step is a commit with figures in instructions, and leaves everything working. It starts when the tables' other changes are in 0.2.

1. The key's hash into the core, values unchanged.
2. The short index under plain dicts. Judges: random operations against CPython, the collector's stress modes, the threads' tests.
3. CPython's dict index under the dicts whose keys run code: the calls counted and logged against CPython's, with `__eq__` and `__hash__` that raise and that
   change the table.
4. The set's slots under `SetTable`, then under the dynamic code's and the VM's sets: the order of random sets after random operations.
5. The set operations as one template.

**No workload may take more than 3% more instructions than today**, or its commit says which and why.

## Decided

- Dropped slots of a plain dict are not taken again before a refill. (CPython's tables do take them.)
- The entries stay typed, in the C++ layer. Whether they follow into the core, moved by their size and traced by a function of their type, is decided when the containers written in
  Python are designed.

## Questions for the owner

1. **The limit**: a dict of plain keys ends at 2.86 billion entries, with the fatal error of exhausted memory. Proposed: accept it. The alternative is a third form with 128-bit
   slots, which nothing else needs.
2. **Keys chosen to collide.** Whoever sends a program its str keys can choose thousands with one hash, and make each lookup as slow as a list's.
   Today nothing prevents it.
   - **(a) Nothing**, as today.
   - **(b) A keyed hash with a secret.** SipHash-1-3 with a random key, which the core has for `hash()`, or a faster hash in which every multiplication takes a part of the secret.
     A secret *starting value* before today's hash is not enough: keys that collide with one start collide with any. The conditions:
     one secret for each process, made at its start; a switch of its own, off in the deterministic modes; a fixed key on microcontrollers and
     WebAssembly, which may have no source of randomness; and no hash of a literal worked out by the compiler in a build with a random secret.
     A set stays open to it, as its order is CPython's under `PYTHONHASHSEED=0`.
   - **(c) `hash()`'s own hash of a str, mixed.** No secret, so no protection. In return one hash of a str serves dicts and sets, a str could keep
     it, and the compiler may work out a literal's.

   Proposed: (b) if programs are to take keys from strangers, (c) otherwise.
