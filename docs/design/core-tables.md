# The tables of dict and set in the core

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the hashes and their secret are built** (2026-12-26, for 0.4: steps 1 and 2 of "Order of the work"). The tables themselves are
proposed: nothing of them is built; the division is reviewed and worth building. What else is settled is under "Decided".

How the tables under
`dict`, `set` and `frozenset` move into the runtime's core ([c-core.md](c-core.md)), and what stays above it.

## What there is

- `detail::Table<K, V>` (`dict.hpp`): entries in insertion order and an index of their positions, probed one slot after
  another. The hash is Snakehead's own (`TableHash`): no order shows it. (Since 2026-12-31 a slot is 4 bytes, with bits of the
  hash above the position, here and in `HashedTable`: [dict-speed.md](dict-speed.md), "The index".)
- A dict whose keys run the program's `__hash__` or `__eq__` has CPython 3.14's table (`HashedTable`), since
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

**A slot is a position and nothing else.** Zero is an unused slot, one a dropped one, and position `p` is stored as `p + 2`: an index is made by clearing its
block, and the allocator's blocks are clear already. The bias goes into the address of the entries, so it costs no instruction.

**The entry keeps the tag**: the low 32 bits of the mixed hash, for every kind of plain key (`hash_key`'s result after `key_mix`, a str's and a tuple's too). On a 64-bit target it lies in the
bytes beside the entry's `live` mark that are padding today, so no entry of a key or a value of eight bytes grows. On a 32-bit one most entries have only three such bytes, and a tag of its own would add 4 bytes to
each: there the mark and a tag of 31 bits are one word (a dict of 2**31 slots does not fit such a target). Then only an entry whose key and value leave less than a word grows, such as a `dict[str, bool]`'s, from 8 to 12 bytes.
The core reads the tags as a column, an address and a step, and knows nothing else of an entry. The home slot is the tag under the mask, and the next slot is the one after.

**Three sizes of an index:**

| | Slot | Up to | Where |
|---|---|---|---|
| first | 16 bits | 8 slots: 5 entries | inside the dict's own object: 16 bytes, no allocation |
| short | 16 bits | 65,536 slots: 43,690 entries | a block, of 32 slots (64 bytes) at first |
| long | 32 bits | 2**32 slots: 2,863,311,530 entries | a block |

- **An empty dict needs no test**: its first index is there and clear.
- The dict holds the address of its slots, which for the first index points into the dict itself (below).
- **After a removal the first index is not filled to the brim again**: with three entries or more left at a refill, the next one has 32 slots. Otherwise a dict that stays at five entries
  would refill at every change.
- **The limit** (accepted): homes come from 32 bits, so there are at most 2**32 slots, two thirds of them taken. Dead entries count until the next refill. Past it a dict full
  of live entries stops with 4.3's fatal error, memory exhausted. With an int and an int an entry has 24 bytes, so that is a dict of 69 GB.
- **Small targets** stay with 16 bits unless a dict passes 43,690 entries, and nothing in a probe multiplies. There the hash is made in 32 bits, as the 64-bit mixing costs two 64-bit
  multiplications a key.
- The long form is out of line: one test of the form an operation.

**The size of a dict's object**, which is all that an empty dict takes, today and then. The index's two addresses, its size and its two counts of 64 bits give way to one address and four numbers of 32 bits (mask, room used, live
entries, `front`), which pays for the 16 bytes:

| | Today | Then | The heap gives | A dict's first entry takes, besides the entries' block |
|---|---|---|---|---|
| 64-bit | 88 bytes | 80 | 96, then 80 (steps of 16) | 80 bytes for an index, then nothing |
| 32-bit | 56 | 56 | 64, then 64 (steps of 16) | the same |
| Cortex-M0+, M4 (the mini collector) | 56 | 56 | 56, then 56 (steps of 8) | the same |

(Measured with cells in steps of 16; they are in steps of 8 now, [short-lived.md](short-lived.md), 14.)

So an empty dict on a board pays nothing for the first index. Without the first index it could be 40 bytes there, and a dict that is not empty would take a block of 32 bytes or more besides: one form for every target is
kept. (These are sizes the compilers give for the layout; the trial's own object had wider counts.)

**The address into the dict itself** has four places where it could go wrong:

- *Moving.* The mini collector's compaction moves an object and rewrites its fields. The trace hands it the address of the slots as a field (`edge_at`), which moves it by as much as the block it points into moves,
  be that the dict or an index's block: no test, and no second field for the block. The other collector moves nothing, and marks the block only where the address is not the dict's own.
- *Copying.* `copy()` makes a new dict, whose address is its own from the start, and copies slots, never the address. The table cannot be copied or assigned as a value: the compiler refuses it.
- *Swapping.* No operation exchanges two dicts' tables, and there is no `swap`. A refill sets the address where it publishes the block; `clear()` sets it back to the first index.
- *Reading.* A host reaches a dict through its handle and sees neither the index nor its address. Another thread reads the address under the dict's lock, as it does the entries, and a dict that becomes shared stays where it is.

**Its cases in the tests**: dicts of 0, 1, 5 and 6 entries, made, copied, emptied, cleared and grown while others are dropped, each looked up again after a collection. The judge is the corpus with `--gc-mini`,
`SNAKEHEAD_GC_MINI_STRESS=1` and `SNAKEHEAD_GC_MINI_MOVE=1`, which compacts at every collection; `--stress` runs them too, but moves nothing and would not find this fault. A small test beside
`runtime/tests/gc_mini/test_tagged.cpp` holds the rule by itself. As a trial, such a test was right after six compactions, in 64 and 32 bits, and failed with the address left out of the trace.

**The comparison depends on the key:**

- strs, tuples, unions: the entry's tag, then the key;
- floats, bools, enums: the key alone;
- **ints: a small int is equal to no word but its own**, so its search compares words, in a loop with no call in it. A big one takes a second loop, out of line. With both in one loop, the call
  that compares two big ints makes the compiler save registers in every search, and that was the whole cost of an int's find in the first trial.

**Removing.** No search may meet a dead entry, so its slot is given up at once. Where the next slot is unused, no search passes this one: it becomes unused too, and so do the dropped slots just before it. Otherwise it
is a dropped one until the next refill. (That dropped slots are not taken again, which is decided, holds: these are not dropped any more.) The entry keeps its place and is marked dead, and `front`, the first live position,
serves a dict used as a queue. `popitem`, a queue and an LRU cache find the slot by the entry's tag, so no key is hashed again.

**One count decides about room**: the slots and the entries used up since the last refill. A removal does not lower it, except `popitem` where its slot became unused again.

**Refilling.** The caller moves its live entries together, the barrier before it. The core clears a block, the same one where the size stays, and places each position by its tag. No key is read, none is hashed,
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

Unchanged: a set keeps CPython's slots and its object as it is, with no first index inside. A slot has 16 bytes, the 64-bit hash (CPython's order at the next growth depends on all of it) and a position, unused or a dummy. The core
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

## The hashes, and their secret

**Decided and built, for 0.4:** the hash of a str and of a bytes takes a random secret, drawn once for a process. 0.3 has the fixed seed (SPEC.md 8.1, item 11). Without it, whoever sends a program its keys can choose thousands with one hash and make each lookup as slow as a
list's. `hash(s)` as a program sees it is seeded too, as CPython's is.

**Two hashes, two parts of the secret:**

| | Function | Secret | Who sees it |
|---|---|---|---|
| `hash()`, sets, dynamic code's dicts, keys that run code | SipHash-1-3 of the code points | 16 bytes, in place of zeros | the program: values, and the order a set prints in |
| a plain dict's str and bytes keys | a folded multiplication (below) in place of FNV-1a | 32 bytes of their own | nobody |

- **The hash that a str keeps** changes with it. On a 64-bit target an all-ASCII str keeps its `hash()` in the word of its length (`StrObject::word_`, `str.hpp`)
  once something asked for it. A kept hash is of one secret, so none may be kept before the secret is drawn, and none may outlive it.
- The parts are independent, so a `hash(s)` that a program prints says nothing about its dicts.
- **A `dict[bytes, V]` is a plain dict** since then: it had CPython's table for keys that run code, though a bytes runs none.
- A set of NamedTuples or StrEnum members takes the dicts' hash (`element_hash`, `builtins.hpp`), so with strs in them its order changes from run to run
  too, as CPython's does. It is not CPython's order under any seed, as before, and such a set cannot be printed.
- A tuple, a frozenset, a union, a dataclass or an Enum's member that holds a str is seeded through it. `hash("")` and `hash(b"")` stay 0, as in CPython.
- **Not covered: ints and floats**, as in CPython. Their mixing is public, so ints that collide can still be chosen.

**The folded multiplication**: two words of the key, each xor'ed with a word of the secret, are multiplied to 128 bits, and the two halves xor'ed. A key of up to 16 bytes takes one such step, a longer one another for every 16 bytes,
whose second word carries the result so far; a last step takes in the length. Every multiplication takes a part of the secret, so nobody who cannot read the process can prepare keys by working the hash out beforehand.

- **It has no proof behind it**, unlike SipHash, which was made for this purpose. As built, nine such families gave 101 to 152 equal tags under 8 secrets. In the first trial it spread nine families of regular keys (counters, few bits changed, halves exchanged, short keys) like random ones: 103 to 158 equal
  tags among 2**20 keys under 20 secrets, where 128 are expected. That shows a good spread, not that it withstands an attack.
- **The known weakness of its family: a zero product.** Where a word of the key equals its word of the secret, one factor is 0, and so is the product, whatever the other word is: all keys with that word then have one hash, and in a long key
  all that came before is forgotten. Two measures deal with it. *Both factors are xor'ed into the result*, so the other word, or the result so far, still tells keys apart. *And each word of the secret has its top bit set*: a key under
  8 bytes, which never fills a word, cannot equal one (so it goes without the first measure), nor can a length. In a trial that puts the secret's own words into 100,000 keys, in each of four places, there were 100,000 hashes; without the first
  measure there was one.
- **To change it later** is to change one function of the core, `snk_hash_key_bytes`: bytes and the secret in, 64 bits out. No order, no printed value, no image and no generated C++ depends on it, and the secret's 32 bytes
  are enough for SipHash too. The loss would be the one below.

**Why not SipHash for the dicts too**: short keys. Instructions for one operation, gcc / clang, a dict of 100 str keys of the length given; "today" is 0.3's table and hash, the others are the short index, which is not built (the built hash is measured with today's table above):

| | today | SipHash-1-3 | folded multiplication |
|---|---|---|---|
| find, 3 bytes | 169 / 180 | 210 / 197 | 147 / 135 |
| find, 8 bytes | 199 / 181 | 226 / 207 | 138 / 128 |
| find, 12 bytes | 231 / 214 | 229 / 211 | 138 / 128 |
| not there, 3 bytes | 100 / 123 | 147 / 141 | 83 / 78 |
| not there, 8 bytes | 139 / 132 | 163 / 150 | 77 / 72 |
| `d[k] = v` of a key there, 3 bytes | 201 / 222 | 242 / 222 | 179 / 160 |
| build, 8 bytes, for a key | 691 / 626 | 304 / 293 | 219 / 216 |

So SipHash takes up to 47% more than today for the shortest keys, and the folded multiplication less than today at every length tried (3 to 64 bytes). In time, today and folded, gcc / clang: a find of 3 bytes 11.5 / 13.3 and
10.8 / 11.4 ns, of 8 bytes 15.2 / 15.1 and 10.5 / 10.6; not there, 3 bytes 6.5 / 6.8 and 6.5 / 5.8, 8 bytes 9.0 / 9.2 and 6.4 / 6.5. SipHash, timed apart, took 17 to 20 ns for a find of these lengths.

**`hash()` and sets** pay for reading the secret. Two things keep that small: the first hash of a process asks for the secret in a function of its own, called last, and so does a text that is not
ASCII, so that no other hash saves registers for a call. Instructions of `hash()` of a str that has none kept, 0.3's and then (`-O3`):

| | 3 bytes | 8 | 12 | 30 |
|---|---|---|---|---|
| gcc 13 | 123 → 131 | 137 → 139 | 163 → 165 | 215 → 217 |
| clang 18 | 145 → 144 | 136 → 134 | 161 → 158 | 224 → 222 |

**Whole programs**, `--release`, a random secret against the fixed seed before it, in instructions and, for the best of 30 runs, milliseconds:

| millions of instructions (ms) | gcc 13 | clang 18 |
|---|---|---|
| 60 dicts of 2,000 strs built | 73.6 → 58.8 (6.39 → 5.45) | 58.0 → 47.5 (5.45 → 4.86) |
| 200,000 finds, strs of 8 bytes | 53.0 → 43.2 (5.31 → 4.68) | 42.4 → 35.2 (4.87 → 3.67) |
| 100,000 finds, strs of 50 bytes | 57.2 → 24.7 (6.39 → 2.96) | 37.4 → 21.5 (6.32 → 2.96) |
| words counted | 30.4 → 29.1 (3.94 → 3.76) | 28.6 → 27.2 (3.16 → 3.08) |
| 100,000 finds, bytes | 30.7 → 22.0 (3.30 → 2.81) | 29.8 → 19.2 (3.21 → 2.93) |
| `dict[tuple[str, int], int]` | 24.4 → 24.1 (3.32 → 3.54) | 19.2 → 17.7 (2.98 → 2.76) |
| sets of strs filled | 103.4 → 103.8 (11.42 → 11.73) | 92.6 → 92.5 (7.11 → 7.21) |
| dynamic code: dicts and sets of strs | 63.5 → 62.8 (6.53 → 6.06) | 56.4 → 53.2 (5.03 → 5.02) |
| a dict of ints | 34.2 → 34.2 (3.26 → 3.19) | 20.9 → 20.9 (2.78 → 2.78) |
| `print("hello")` | 2.1 → 2.2 (1.59 → 1.55) | 2.1 → 2.1 (1.57 → 1.63) |

No program takes more than 0.4% more instructions; the times vary by some percent between runs.

**Drawing it.** At the first hash of a str or a bytes in the process, not at the start: a program that hashes none pays nothing, and a host that fills a dict before `main` is served too. The core tests whether its first word is there (it is never zero when it is) and
asks the C++ layer for it if not (an upcall); that test is in the figures above. The layer (`snk_rt_hash_secret`, `builtins.cpp`) draws 48 bytes under a lock, stores the first word last, with release, and every reader loads it with acquire. The secret belongs to the runtime, so every module of a program and its host share it, reloaded ones too. The
source is the system's (`getrandom` without waiting, `getentropy`, `BCryptGenRandom`): 1.1 to 1.7 microseconds here, once. If it has nothing yet, as early in a system's boot, the clock and the addresses of the process give a weaker secret, and the program goes on. A forked child has its parent's secret, as CPython's has; a child that runs a program of its own draws one, or reads the variable it was given.

**The switch:**

| | |
|---|---|
| `SNAKEHEAD_HASH_SEED=random`, empty, or not set | a secret drawn |
| `SNAKEHEAD_HASH_SEED=N`, 0 to 4294967295 | the secret CPython makes of `PYTHONHASHSEED=N` (its generator's first 16 bytes; the dicts take the next 32; for 0 CPython's are zeros, and the dicts' are constants), so `hash(s)` and the order of sets are CPython's with that seed. A trial gave CPython's values for the seeds 0, 1, 42 and 4294967295, in ASCII, Latin-1 and wider text. Another value stops the program at the first hash with a message (below) |
| `--hash-seed N`, `hash-seed` in `[build]` of the project file, `# snakehead: hash-seed=N` at the main file's top | the macro of the same name, `SNAKEHEAD_HASH_SEED=N`: the seed is a constant of the program and the variable is not read, for a build whose runs must be the same (a replay, a lockstep simulation). Of a program compiled to C++: the register VM reads the variable |
| microcontrollers, WebAssembly | built with the seed 0, or the option's. A dict keeps 0.3's hash of a str there (FNV-1a), which needs no wide multiplication, and has it for a bytes too, so nothing gets slower |

What the building settled (2026-12-26):

- **The number is read as CPython reads it**, by `strtoul`: `" 7"` and `"+5"` are seeds, `"1 "`, `"-1"` and `"4294967296"` are not (on Windows, whose `long` has 32 bits, CPython takes `"-1"` for 4294967295). The message is CPython's with this variable's name, `Fatal error: SNAKEHEAD_HASH_SEED must be "random" or an
  integer in range [0; 4294967295]`, and the program ends with status 1 as CPython's does. CPython reads its variable as it starts, so there a program that hashes no str is
  stopped as well.
- **On macOS nobody has compiled it** (accepted, 2026-12-26): the secret comes from `getentropy` there, and neither the CI nor a developer has a Mac.
- **`PYTHONHASHSEED` is not read**: it is CPython's, and a program that starts a Python may have it for that one.
- **Under a host the variable is read** too, unlike `SNAKEHEAD_LOG`: the first hash may come before the runtime knows whether it has one. But a bad value never ends a host's process:
  the message goes once to the host's sink of lines (`set_stream_sink`), or to stderr where there is none, and a secret is drawn. A host that wants a seed whatever the environment says builds with the option.

**Hashes known before the program runs.** There are none today: neither the compiler nor the VM's image holds the hash of a str, and a literal used as a key of a plain dict is hashed at each use, like any str (what a str keeps once it is asked for is its `hash()`, above, and no image and no frozen block of another process holds that). It stays so, and costs nothing at start-up. If one is wanted later (a table laid out
by the compiler, a kept hash):

- only a build with a fixed seed may compute it at compile time;
- otherwise it has a word in the module's *writable* data, never in the image (which may be in flash or shared by processes), zero until it is first used, then filled with one relaxed store. Two threads store the same value. The start-up pays only for the zeroed words.

Keeping a literal's hash beside its object was tried. A find of 8 bytes then takes 122 instructions with gcc and 113 with clang, against the 138 and 128 above, but every other str pays for the question whether it has one. Not worth it now.

**Tests and goldens.** Dicts keep insertion order, so only a printed set of strs or a printed `hash()` can show the seed. Under five runs of CPython, with four seeds, 5 of the corpus's 511 programs change their output: `builtins_more`, `hashes`, `set_text`,
`set_constants_shared` and `dynamic_set_strs`. The compiler's own warnings, over the 1,045 programs under `tests`, name the same ones (but the last, which is dynamic code) and two tests of these warnings, which print nothing at run time. Generated C++ holds no hash, so no golden changes.

- The suites set `SNAKEHEAD_HASH_SEED=0` where they set `PYTHONHASHSEED=0`, and so do the stress runs.
- One existing job of the corpus, `corpus-gcc`, gives both sides another seed (`--hash-seed`), which shows that nothing else depends on it. No job is added.
- `tests/hash_seed_test.py`: two processes without the variable print different hashes, a seed gives CPython's, a bad value its message; children, the option, and threads that hash first at the same moment.
  `tests/cases/hash_secret.py` and `dynamic_hash_secret.py` have what no seed may change.

## Measured

Trials of the tables alone, with the write barrier and without a lock, in instructions for one operation (callgrind, x86-64, `-O2`; gcc 13 / clang 18). `n` is the size of the dict. `find` looks up every
key in turn, the strs are hashed by today's FNV-1a in both columns, `make and empty` builds a dict and deletes each key, `queue` removes the first entry and adds one.

| | today | short index |
|---|---|---|
| int, find, n = 1 | 77 / 107 | 71 / 88 |
| int, find, n = 8 | 49 / 65 | 43 / 47 |
| int, find, n = 1,000 | 55 / 69 | 43 / 46 |
| int, not there, n = 8 | 52 / 70 | 44 / 53 |
| int, not there, n = 100 | 36 / 53 | 35 / 42 |
| int, `d[k] = v` of a key there, n = 8 | 101 / 111 | 90 / 85 |
| int, build, n = 1 | 441 / 474 | 251 / 275 |
| int, build, n = 1,000 | 226 / 230 | 160 / 154 |
| int, make and empty, n = 1 | 644 / 566 | 452 / 369 |
| int, make and empty, n = 2 | 441 / 408 | 323 / 282 |
| int, queue, n = 100 | 228 / 241 | 176 / 172 |
| str, find, n = 8 | 227 / 214 | 227 / 201 |
| str, find, n = 1,000 | 257 / 238 | 224 / 196 |
| str, not there, n = 1 | 167 / 177 | 176 / 166 |
| str, not there, n = 1,000 | 255 / 240 | 169 / 149 |
| str, build, n = 8 | 618 / 592 | 275 / 260 |
| str, `setdefault`, n = 100 | 1,204 / 1,133 | 520 / 477 |
| str, make and empty, n = 1 | 1,040 / 941 | 759 / 633 |
| str, `popitem` after building, n = 100 | 773 / 712 | 345 / 319 |
| str, queue, n = 100 | 504 / 481 | 277 / 259 |

- **The limit of 3% holds** for the sizes tried, 1 to 1,000, but in one place: a str that is not in a dict of one or two entries, 5 to 6% with gcc (clang 6% less), since 8 slots are fuller than today's first index with so few
  bits of the hash.
- **The first index in the object** is what makes a dict of one or two cheap: without it, making and emptying one takes 629 and 549 with an int. The object does not grow by it (above).
- **The tag in the entry, not in the slot**, costs a look at an entry where a slot is taken by another key. In time (ns, gcc / clang) for 300,000 entries: int, find: today 33 / 47, tag in the slot 29 / 31, position
  alone 25 / 25; str, find: 117 / 119, 83 / 96, 98 / 87; str, not there: 168 / 183, 84 / 95, 98 / 103. At 30,000 and below the position alone is the best or equal, in a quarter of the memory.
- **CPython's index**, with the hash in the entry, against `HashedTable` (str keys treated as keys that run code): a store to a key that is there takes 3 to 4% more with gcc and 8 to 9% less with clang; a find 5 to 6% and 1% more; a
  key not there 6 to 8% more and 2% less; building 5 to 13% and 13 to 19% less. The 16% that a store seemed to cost was gcc making two calls of the search and the store: they must be in line. Such an operation also runs
  the program's `__eq__`, which none of these figures has.
- **A look over 8 tags in a row** in place of an index was tried for small dicts: finding an int took 5 to 11 ns against 3 to 4 today, so there is no such form.
- The trial agrees with a plain list of pairs after 800,000 random operations (small and big ints, and strs).

## Order of the work

Each step is a commit with figures in instructions, and leaves everything working. Steps 1 and 2 are built, in one commit.

1. The key's hash into the core.
2. The secret: its drawing, the switch, `hash()` and sets seeded, the dicts' new hash; the tests set the seed.
3. The short index under plain dicts. Judges: random operations against CPython, the collector's stress modes, the threads' tests.
4. CPython's dict index under the dicts whose keys run code: the calls counted and logged against CPython's, with `__eq__` and `__hash__` that raise and that
   change the table.
5. The set's slots under `SetTable`, then under the dynamic code's and the VM's sets: the order of random sets after random operations.
6. The set operations as one template.

**No workload may take more than 3% more instructions than today**, or its commit says which and why.

## Decided

- The limit of 2.86 billion entries in a dict of plain keys, with the fatal error of exhausted memory past it.
- Dropped slots of a plain dict are not taken again before a refill. (CPython's tables do take them.)
- A str's and a bytes' hash is seeded for each process from 0.4 on (0.3 has the fixed seed), the hash that a str keeps with it, with a switch for a fixed seed, and fixed on microcontrollers and WebAssembly (above). `hash()` and sets take SipHash-1-3, a plain dict's own
  hash is the folded multiplication, the secret is drawn at the first hash, and ints and floats stay as they are. Built.
- The entries stay typed, in the C++ layer. Whether they follow into the core, moved by their size and traced by a function of their type, is decided when the containers written in
  Python are designed.
