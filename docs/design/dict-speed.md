# How fast are dicts

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-31): what the measurement of e5b5c153 found slow is changed, but for what "Still slower" names.

`dict`'s basic operations, typed, held in an `Any`, and on the VM, against CPython, PyPy, Node's `Map` and C++'s
`std::unordered_map`. `python bench/dict/run.py` measures it all again, and `python bench/dict/table.py` writes the tables.

## Summary

156 measurements in each column: 13 operations, 4 kinds of keys, 8, 1,000 and 1,000,000 entries.

| | Time, now to before (geometric mean) | Slower than CPython | Slower than PyPy |
|---|---:|---:|---:|
| Typed | 0.69 | 13 → 0 | 32 → 10 |
| VM | 0.61 | 48 → 15 | 112 → 64 |
| Held in an `Any` | 0.73 | 33 → 15 | 89 → 69 |
| VM, held in an `Any` | 0.73 | 50 → 24 | 118 → 88 |

("Slower": by more than 5%.)

## What was slow, and what is done

| | Was slow | Now |
|---|---|---|
| (a), (b) | VM, tuple keys: each lookup made a tuple of `Any`s to look with, and hashed and compared it item by item | The natives `dict.tuple_*` take typed code's tuple as it is. `get` of a tuple 881 → 422 instructions |
| (c) | VM, `del` and `pop()` compared through the general `==` | They look the key up as `get` does: 1,999 → 415 |
| (d) | VM, a step of a loop over a dict was two or three calls, and a tuple key was converted by the general way | One call, `dict.walk`, gives the key and the value; a tuple of ints, floats, bools and strs is converted at once. `keys` of tuples 1,010 → 472, `items` of ints 302 → 163 |
| (e) | `for k, v in d.items()` of an `Any` made a tuple at each step | One tuple for the whole loop where the loop takes it apart at once and nothing else reads it (`loop_apart`, `RESUME`'s bit 0x200): 419 → 276 |
| (f) | `d.get(k)` of an `Any` | Asks the table first: 215 → 182 |
| (g) | Tuple keys in an `Any` | Small ints and strs that have their hash are hashed and compared in the loop: 584 → 344 |
| (h), (j) | The index: 8 bytes a slot, and each slot taken was followed to its entry | 4 bytes a slot, with bits of the hash above the position ("The index", below) |
| (k) | `d[k] = v` of a key that is there | The store is inlined after the lookup, and the lookup of a small int compares words: 131 → 67 |
| (l) | `copy()` filled the index and then wrote it again | The blocks are copied whole into memory that is not cleared before, and entry by entry only while the collector marks: 134 → 47. A dict of up to 15 entries is copied into one cell |
| (m) | A long str was hashed at each lookup | One of 32 bytes or more, all ASCII, takes `hash()`, which the str keeps: `get` 216 → 142, a miss 184 → 85 |

`count` of an `Any` is still two lookups, `get` and the store.

### The index

`Table` (keys that run no code of the program) and `HashedTable` (CPython's probes, for all others) have the same slots, in
[dict.hpp](../../runtime/include/snakehead/dict.hpp): 32 bits, 0 for an empty one, 1 for one whose entry was removed; else the top bit,
the position + 1 in as many bits as the index has, and bits of the hash between. An entry of another key is hardly ever
looked at. An empty index is zeroed memory.

- An entry whose key costs more to hash than an int keeps 32 bits of the hash, in what was padding: a growing table asks no
  key for its hash.
- `Table`'s index has twice CPython's slots after every growth, where it had them after every other one: at most a third of
  the slots are taken, not two thirds.
- An int's hash in `Table` is one multiplication, its halves folded, and one more for each int more of a tuple. It was two
  for an int and seven for a pair. (Without 128-bit products, as on 32-bit targets, WebAssembly and MSVC: as before.)
- An index has at most 2**31 slots, so **a dict holds at most 1.4 thousand million entries**; more is the out-of-memory error.

## Still slower

- **Than CPython: `insert`** on the VM and in an `Any`, 1.1 to 2.3 times (tuple keys on the VM the most: 46 ns to 20 at 1,000
  entries). CPython puts the key's object into the dict; the VM makes a tuple of `Any`s of the typed one. A part is the
  collector's: with `SNAKEHEAD_GC_PACE=16`, marks that are further apart, `insert` of 1,000 tuples takes 44 ns to 64 without
  it, measured side by side. `claude/05-next`, which is not in this, waits longer between the marks of a small heap.
- **Than CPython: `copy()`** in an `Any`, up to 1.7 times, on the VM in an `Any` up to 2.6 (1,000 entries of strs or tuples, 7.4 to 7.8 ns to 3), and
  of 8 tuples on the VM (11 to 9).
- Than CPython, on the VM in an `Any`, by up to 1.6 times: `del` of str keys, and with 8 entries or long strs also `write`, `keys` and `items`.
- **Than CPython: `keys` of a dict of 1,000,000 tuples on the VM** (68 ns to 27): a typed tuple is made at each step.
- **Than PyPy, typed**, all at 1,000,000 entries: int keys that are not there (17 ns to 10), `in` (26 to 21), `del` (58 to 47),
  `copy()` (13 to 8 for ints), and walks over long strs and tuples. PyPy hashes an int by itself, and these keys then never meet.
- **Than PyPy, on the VM and in an `Any`**: a step of a loop (5 to 12 ns to 2 at 1,000 entries) and small lookups of ints. The
  dict is no longer most of it: of the 195 instructions of the VM's `get` 84 are the JIT's code around it.
- `del` of an `Any` takes 10 to 15% more instructions than before with int and str keys (134 → 152), and lookups on the VM of a dict held in an `Any`
  up to 5% more: the slot's tag is computed for the few keys that a small table holds as well.

**No hints is typed.** A module without hints, marked `# snakehead: dynamic`, gives the same types and the same
times: inference finds them all. To measure the `Any` paths, the dicts and lists had to go through a function that
returns `Any`.

## How it was measured

- A 4-vCPU cloud VM (Xeon, 2.3 GHz), each process pinned to one CPU, one at a time. No hardware counters.
- clang 18.1.3 (`--release`, ThinLTO; C++ at `-O3`), CPython 3.14.6, PyPy 7.3.23, Node 22.24.0. The VM with its JIT.
- **The least of 3 runs, of 2 at 1,000,000 entries.** Those of 8 and 1,000 entries ran three at a time, each on a CPU of its own.
  In the first measurement the slowest run was 1.07 times the fastest in the median, 1.6 times at the 90th percentile and 4.6 times
  at worst: read no difference under about 1.5 times as one, and see the instructions.
- About 4,000,000 items a measurement (at 1,000,000 entries `insert`, `copy` and `del` one pass), after a fifth as many
  to warm up (none for those three at 1,000,000).
- Every result goes into a checksum that is printed and is the same in every implementation; C++ also passes each
  dict through an empty `asm`. Node's tuple keys are strs `"a,b"` made before, and their `keys` and `items` sum
  another number.
- Keys: ints spread below 2**30; `"k17"`; 57 characters with a common start; `(i % 1000, i // 1000)`. They are
  looked up in a shuffled order with objects equal to the dict's but not the same.
- `get_hit`/`get_miss` are `d.get(k, x)`; `read` is `d[k]`; `write` is `d[k] = v` of a key that is there; `insert`
  fills an empty dict; `del` removes every key from a copy, less the copy's time; `count` is
  `c[k] = c.get(k, 0) + 1` over each key four times.
- Instructions: cachegrind (`--smc-check=all` for the VM), less a run that does no operation; warm-up passes counted
  as items. Not for PyPy and Node.
- "Before" and "now" are of the same machine on the same day; CPython, PyPy, Node and C++ were measured with "before", and CPython and PyPy
  again with "now" (4% faster on average), whose times the tables have. The instructions of before are the first measurement's.
- At 1,000,000 entries `insert`, `copy` and `del` are one pass: the VM's 240 ns for `insert` of long strs was 75 in another run.
- Not measured: memory of dicts held in an `Any`.

## Time: nanoseconds per item

Before → now. In bold: slower than CPython or PyPy by more than 5%.

### int keys, 8 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 3.3 → 2.3 | 10.3 → 7.6 | 8.6 → 7.2 | 9.8 → 9.6 | 38.6 | 15.5 | 5.0 | 1.9 |
| get_miss | 2.7 → 2.1 | 10.6 → 7.6 | 8.1 → 6.7 | 9.6 → 9.3 | 31.8 | 9.9 | 5.1 | 2.5 |
| read | 3.3 → 2.3 | 8.1 → 6.8 | 7.9 → 7.9 | **12.1 → 12.2** | 33.3 | 10.5 | 4.8 | 1.9 |
| write | 7.8 → 3.7 | 9.5 → 6.4 | 9.6 → 9.7 | 12.5 → 12.3 | 19.6 | 11.8 | 4.7 | 1.8 |
| in_hit | 2.8 → 2.2 | 9.2 → 6.9 | 6.4 → 6.5 | **12.5 → 12.6** | 26.7 | 10.2 | 4.0 | 1.9 |
| in_miss | 2.9 → 2.2 | 9.3 → 6.5 | 5.8 → 6.3 | **12.6 → 12.8** | 21.3 | 9.8 | 4.4 | 2.5 |
| insert | 19.5 → 12.4 | **19.9 → 17.0** | **24.2 → 23.1** | **31.2 → 30.9** | 23.8 | 15.4 | 13.9 | 18.8 |
| copy | 11.3 → 3.7 | 10.2 → 4.9 | **13.8 → 9.0** | **16.1 → 11.0** | 8.4 | 4.7 | 27.8 | 16.6 |
| del | 6.5 → 5.2 | 9.1 → 8.9 | 5.6 → 6.4 | **25.0 → 20.0** | 24.0 | 10.8 | 14.7 | 3.2 |
| count | 7.4 → 5.3 | **17.9 → 15.2** | **20.0 → 17.5** | **22.2 → 22.4** | 38.3 | 13.0 | 10.2 | 6.3 |
| keys | 1.9 → 1.5 | 9.0 → 7.9 | 9.1 → 9.0 | **11.3 → 11.0** | 21.7 | 9.2 | 2.1 | 0.4 |
| values | 1.7 → 1.3 | **9.2 → 8.0** | **12.4 → 12.5** | **18.9 → 18.5** | 25.8 | 7.5 | 4.2 | 0.4 |
| items | 2.4 → 1.9 | 12.6 → 8.3 | **26.7 → 18.0** | **36.0 → 31.7** | 46.0 | 11.5 | 7.8 | 0.6 |

### int keys, 1,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 3.3 → 3.0 | **8.9 → 7.9** | **8.0 → 8.7** | **7.2 → 7.1** | 44.3 | 4.0 | 7.1 | 2.5 |
| get_miss | 2.9 → 2.1 | **8.8 → 7.5** | **7.4 → 7.6** | **6.9 → 6.7** | 27.1 | 3.2 | 7.6 | 2.5 |
| read | 3.1 → 2.7 | **7.9 → 6.3** | **7.1 → 9.9** | **9.6 → 9.5** | 38.0 | 4.0 | 5.4 | 2.5 |
| write | 6.5 → 3.6 | **10.1 → 6.7** | **9.7 → 11.7** | **10.0 → 9.8** | 22.6 | 5.2 | 6.2 | 2.5 |
| in_hit | 2.8 → 2.6 | **7.2 → 6.2** | **6.1 → 8.2** | **10.2 → 9.9** | 31.9 | 3.8 | 4.4 | 2.5 |
| in_miss | 3.5 → 2.3 | **8.1 → 6.2** | **5.3 → 6.5** | **12.7 → 11.9** | 22.2 | 3.4 | 4.7 | 2.5 |
| insert | 12.9 → 12.2 | 17.1 → 17.1 | **24.5 → 23.8** | **30.7 → 26.7** | 21.0 | 25.7 | 15.0 | 42.0 |
| copy | 5.0 → 2.1 | 5.7 → 2.2 | **9.8 → 3.4** | **7.9 → 3.4** | 3.5 | 3.0 | 35.1 | 27.0 |
| del | 5.6 → 4.7 | **8.9 → 8.8** | **6.9 → 9.1** | **18.6 → 20.0** | 27.9 | 7.0 | 11.1 | 6.7 |
| count | 5.5 → 6.6 | 22.9 → 17.7 | **21.1 → 22.1** | **21.7 → 26.8** | 48.1 | 19.8 | 20.3 | 15.2 |
| keys | 1.4 → 1.4 | **8.0 → 5.6** | **6.4 → 8.2** | **8.8 → 10.3** | 22.8 | 1.7 | 2.0 | 1.6 |
| values | 1.2 → 1.2 | **7.8 → 5.4** | **6.5 → 8.0** | **8.5 → 8.3** | 22.9 | 1.9 | 3.3 | 1.6 |
| items | 1.7 → 1.7 | **11.3 → 6.1** | **19.0 → 13.8** | **25.3 → 18.8** | 41.9 | 2.2 | 6.8 | 1.6 |

### int keys, 1,000,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 50.5 → 30.9 | **75.2 → 56.7** | **62.8 → 45.1** | 48.2 → 36.4 | 533 | 36.5 | 98.8 | 16.4 |
| get_miss | **48.8 → 17.4** | **58.2 → 30.0** | **25.6 → 17.3** | **24.2 → 17.0** | 72.0 | 10.3 | 91.8 | 28.9 |
| read | 52.1 → 32.0 | **70.7 → 46.4** | **49.2 → 45.9** | **70.0 → 51.0** | 502 | 36.9 | 99.2 | 16.4 |
| write | 70.0 → 31.7 | **99.0 → 57.8** | **50.2 → 44.0** | **94.4 → 55.8** | 234 | 35.3 | 124 | 21.6 |
| in_hit | **45.9 → 26.4** | **78.4 → 47.1** | **40.8 → 43.7** | **100 → 56.2** | 493 | 21.2 | 120 | 15.4 |
| in_miss | **46.0 → 17.0** | **72.8 → 26.0** | **17.7 → 17.0** | **32.9 → 23.1** | 50.6 | 10.0 | 114 | 26.8 |
| insert | 81.0 → 62.0 | 120 → 76.0 | 96.3 → 87.0 | 79.2 → 57.3 | 87.6 | 83.8 | 152 | 205 |
| copy | **23.1 → 12.5** | **23.0 → 11.3** | **33.2 → 14.2** | **23.5 → 10.3** | 20.8 | 8.4 | 190 | 49.8 |
| del | **76.9 → 57.7** | **100 → 80.2** | **63.1 → 66.6** | **247 → 124** | 265 | 46.5 | 126 | 128 |
| count | 59.5 → 50.1 | 150 → 101 | 145 → 106 | 182 → 100 | 394 | 114 | 144 | 61.8 |
| keys | 4.0 → 3.9 | **12.4 → 10.0** | **18.1 → 18.8** | **19.1 → 11.2** | 19.8 | 4.0 | 10.3 | 8.4 |
| values | 2.0 → 2.0 | **11.4 → 6.0** | **16.3 → 15.5** | **18.0 → 10.7** | 15.2 | 2.6 | 8.3 | 6.1 |
| items | 2.7 → 2.7 | **14.8 → 6.6** | **40.6 → 13.5** | **47.7 → 19.7** | 26.2 | 3.0 | 13.1 | 7.2 |

### short str keys, 8 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 7.4 → 7.5 | 14.4 → 13.7 | 10.6 → 9.7 | 13.1 → 15.5 | 33.8 | 17.7 | 8.9 | 10.3 |
| get_miss | 5.0 → 6.1 | 11.5 → 12.3 | 9.4 → 7.5 | 10.5 → 13.1 | 29.1 | 12.8 | 7.9 | 8.4 |
| read | 7.7 → 7.4 | 10.7 → 12.6 | 9.4 → 9.7 | **14.8 → 17.3** | 25.4 | 13.3 | 8.6 | 9.9 |
| write | 7.8 → 7.4 | 12.6 → 13.5 | 10.0 → 9.5 | **15.6 → 17.9** | 16.4 | 14.4 | 9.5 | 6.6 |
| in_hit | 7.0 → 6.8 | 11.1 → 12.7 | 7.9 → 9.6 | **15.7 → 19.8** | 23.5 | 13.8 | 8.0 | 10.6 |
| in_miss | 5.1 → 8.1 | 11.0 → 11.0 | 7.3 → 8.6 | **13.4 → 15.7** | 19.7 | 12.8 | 7.5 | 10.3 |
| insert | 18.3 → 19.5 | **21.8 → 27.1** | **26.3 → 30.9** | **32.3 → 30.8** | 20.6 | 20.5 | 20.2 | 23.9 |
| copy | 11.8 → 4.7 | **9.7 → 5.9** | **15.2 → 11.7** | **16.8 → 11.1** | 7.6 | 5.6 | 35.8 | 18.6 |
| del | 11.3 → 11.1 | **12.7 → 20.0** | 7.1 → 8.9 | **39.4 → 22.7** | 18.2 | 14.2 | 11.1 | 9.7 |
| count | 10.9 → 11.3 | 26.2 → 29.2 | 21.3 → 21.8 | 31.1 → 25.7 | 31.3 | 30.9 | 14.7 | 12.1 |
| keys | 2.3 → 2.2 | **10.4 → 10.2** | **10.4 → 10.4** | **20.7 → 19.1** | 21.4 | 7.7 | 2.1 | 0.4 |
| values | 1.8 → 1.8 | **8.1 → 9.3** | **12.5 → 12.8** | **23.6 → 18.4** | 24.1 | 7.7 | 4.3 | 0.4 |
| items | 2.6 → 2.4 | **13.3 → 11.0** | **27.4 → 24.3** | **56.0 → 40.4** | 43.5 | 8.4 | 8.0 | 0.6 |

### short str keys, 1,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 9.9 → 8.7 | 16.2 → 17.0 | 18.1 → 10.6 | 15.4 → 15.3 | 44.3 | 17.9 | 9.6 | 9.1 |
| get_miss | 5.9 → 5.5 | **10.8 → 12.6** | 13.7 → 6.9 | 9.8 → 10.3 | 31.1 | 10.9 | 6.9 | 8.9 |
| read | 8.5 → 8.7 | 12.5 → 13.0 | 15.4 → 11.9 | **19.8 → 16.7** | 37.5 | 14.7 | 9.5 | 9.0 |
| write | 8.5 → 9.0 | 15.6 → 13.3 | 13.3 → 10.3 | **21.4 → 16.1** | 23.8 | 14.9 | 10.3 | 9.1 |
| in_hit | 7.8 → 8.1 | 13.2 → 12.6 | 11.6 → 9.1 | **22.1 → 15.7** | 34.6 | 12.5 | 8.9 | 9.0 |
| in_miss | 4.9 → 5.6 | **14.3 → 10.1** | 8.5 → 7.2 | **19.3 → 14.7** | 27.8 | 9.4 | 6.6 | 8.2 |
| insert | 14.2 → 16.1 | 27.7 → 22.1 | **37.2 → 26.5** | **59.1 → 37.1** | 24.1 | 39.4 | 18.2 | 44.2 |
| copy | 6.7 → 2.7 | 9.5 → 3.0 | **15.3 → 4.3** | **19.0 → 7.5** | 3.5 | 4.2 | 33.9 | 26.4 |
| del | 9.9 → 10.4 | 18.2 → 15.2 | 12.5 → 11.0 | **34.6 → 21.4** | 27.1 | 16.6 | 14.1 | 16.4 |
| count | 13.1 → 12.9 | 43.5 → 28.4 | 35.0 → 25.9 | 34.9 → 35.7 | 41.9 | 34.3 | 27.4 | 24.9 |
| keys | 1.5 → 1.5 | **11.5 → 7.3** | **10.2 → 8.0** | **16.2 → 19.9** | 23.3 | 2.0 | 1.9 | 4.2 |
| values | 1.2 → 1.3 | **9.1 → 5.1** | **8.1 → 6.3** | **8.3 → 10.4** | 23.3 | 2.0 | 3.5 | 3.8 |
| items | 2.1 → 1.8 | **15.7 → 7.7** | **27.5 → 11.9** | **34.9 → 29.3** | 33.2 | 2.4 | 6.9 | 4.0 |

### short str keys, 1,000,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 155 → 84.9 | 244 → 136 | 189 → 132 | 155 → 140 | 716 | 207 | 257 | 106 |
| get_miss | 96.7 → 30.5 | 131 → 37.4 | 104 → 42.2 | 70.6 → 48.5 | 266 | 53.5 | 147 | 89.6 |
| read | 241 → 93.3 | 209 → 111 | 181 → 139 | **214 → 234** | 621 | 195 | 221 | 106 |
| write | 178 → 89.8 | 263 → 149 | 149 → 123 | **294 → 273** | 291 | 197 | 223 | 103 |
| in_hit | 127 → 73.7 | 211 → 110 | 150 → 154 | **327 → 256** | 324 | 165 | 196 | 100 |
| in_miss | 86.4 → 24.6 | 117 → 36.1 | 67.5 → 52.6 | 119 → 62.4 | 176 | 65.6 | 127 | 89.3 |
| insert | 123 → 67.4 | 295 → 76.5 | 126 → 103 | 150 → 89.3 | 131 | 190 | 201 | 435 |
| copy | 25.3 → 11.1 | 21.3 → 10.7 | **33.6 → 15.5** | 26.1 → 10.1 | 15.4 | 11.5 | 232 | 140 |
| del | 162 → 115 | **235 → 254** | 150 → 158 | **912 → 238** | 241 | 216 | 260 | 288 |
| count | 208 → 101 | 373 → 237 | 288 → 284 | 514 → 352 | 478 | 390 | 298 | 230 |
| keys | 5.1 → 4.7 | **18.8 → 14.2** | **12.7 → 13.5** | **24.3 → 19.1** | 19.2 | 5.5 | 9.3 | 95.5 |
| values | 2.1 → 1.7 | **10.4 → 8.6** | **10.5 → 12.7** | **12.3 → 9.6** | 13.2 | 2.7 | 7.2 | 82.4 |
| items | 3.7 → 2.5 | **24.8 → 12.9** | **43.8 → 15.5** | **46.7 → 28.9** | 32.7 | 3.0 | 12.7 | 81.5 |

### long str keys, 8 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 9.9 → 5.4 | 21.8 → 14.0 | 14.7 → 9.7 | 12.4 → 16.3 | 26.6 | 42.3 | 14.4 | 10.5 |
| get_miss | 6.9 → 3.4 | 15.4 → 11.1 | 11.7 → 6.7 | 10.1 → 12.9 | 23.0 | 12.8 | 13.9 | 25.2 |
| read | 9.9 → 5.6 | 18.0 → 12.7 | 14.8 → 9.1 | 13.6 → 17.9 | 21.2 | 37.7 | 11.3 | 12.1 |
| write | 9.3 → 5.5 | 17.7 → 12.8 | 12.1 → 10.1 | **14.6 → 18.9** | 16.8 | 41.2 | 12.1 | 11.6 |
| in_hit | 9.6 → 5.2 | 15.8 → 12.8 | 10.8 → 8.4 | 15.6 → 19.5 | 22.8 | 38.0 | 10.7 | 12.3 |
| in_miss | 9.7 → 3.2 | 13.4 → 10.3 | 8.2 → 6.3 | **13.5 → 17.4** | 19.3 | 13.9 | 13.1 | 25.8 |
| insert | 17.6 → 13.9 | **30.0 → 26.0** | **31.9 → 24.4** | **32.8 → 39.7** | 21.5 | 21.2 | 21.0 | 31.3 |
| copy | 8.7 → 3.8 | 10.0 → 5.9 | **18.3 → 9.9** | **16.1 → 14.8** | 7.7 | 5.8 | 39.8 | 24.2 |
| del | 13.2 → 7.6 | 17.3 → 14.8 | 11.2 → 8.3 | **39.6 → 29.5** | 18.7 | 39.6 | 18.1 | 10.5 |
| count | 12.4 → 8.2 | 31.4 → 27.4 | 27.7 → 21.0 | 26.7 → 31.7 | 32.8 | 71.6 | 18.8 | 17.1 |
| keys | 1.8 → 1.7 | **12.6 → 9.1** | **13.6 → 11.2** | **19.3 → 23.2** | 21.5 | 6.6 | 2.1 | 0.4 |
| values | 1.4 → 1.4 | **9.8 → 7.3** | **15.6 → 13.1** | **20.3 → 24.1** | 24.3 | 6.2 | 4.3 | 0.3 |
| items | 2.1 → 1.9 | **13.6 → 8.6** | **34.8 → 19.1** | **44.5 → 51.7** | 43.7 | 6.8 | 8.0 | 0.5 |

### long str keys, 1,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 15.7 → 7.6 | 22.5 → 12.8 | 19.4 → 15.1 | 17.9 → 13.4 | 36.9 | 69.5 | 17.8 | 18.6 |
| get_miss | 12.5 → 4.2 | 18.5 → 9.3 | 13.8 → 8.8 | 10.0 → 7.9 | 24.5 | 10.2 | 16.7 | 15.2 |
| read | 15.3 → 7.9 | 20.8 → 11.6 | 18.0 → 14.8 | 20.8 → 15.9 | 31.5 | 59.7 | 24.1 | 18.5 |
| write | 18.0 → 7.9 | 23.9 → 12.6 | 15.3 → 13.7 | 24.2 → 16.3 | 20.3 | 52.2 | 24.0 | 19.0 |
| in_hit | 17.7 → 7.1 | 21.4 → 11.9 | 13.9 → 12.9 | 22.6 → 16.6 | 29.3 | 48.2 | 26.8 | 19.1 |
| in_miss | 14.2 → 3.8 | 17.3 → 8.6 | 9.0 → 8.4 | **21.0 → 15.1** | 22.0 | 9.1 | 25.2 | 13.6 |
| insert | 25.8 → 14.4 | **29.6 → 21.1** | **42.6 → 31.0** | **65.1 → 36.5** | 19.0 | 39.2 | 29.8 | 95.8 |
| copy | 9.4 → 2.9 | **7.9 → 3.7** | **17.2 → 4.8** | **22.7 → 7.8** | 3.0 | 4.0 | 47.2 | 60.2 |
| del | 14.5 → 9.4 | 22.5 → 14.1 | 15.0 → 11.4 | **46.9 → 26.7** | 22.1 | 61.7 | 23.7 | 34.5 |
| count | 21.0 → 11.0 | 45.7 → 31.9 | 38.6 → 27.4 | 46.3 → 34.2 | 39.8 | 86.3 | 46.8 | 47.5 |
| keys | 1.5 → 1.5 | **9.5 → 9.1** | **10.8 → 8.9** | **19.5 → 16.1** | 18.2 | 2.2 | 2.7 | 5.3 |
| values | 1.2 → 1.7 | **7.2 → 5.4** | **8.2 → 6.5** | **11.0 → 8.3** | 17.9 | 2.1 | 4.2 | 5.2 |
| items | 2.0 → 1.9 | **12.2 → 7.9** | **29.0 → 11.8** | **45.7 → 26.7** | 33.3 | 2.4 | 7.9 | 5.4 |

### long str keys, 1,000,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 218 → 116 | 335 → 169 | 313 → 173 | 396 → 180 | 761 | 875 | 381 | 247 |
| get_miss | 157 → 28.6 | 185 → 39.1 | 197 → 57.1 | 157 → 69.4 | 278 | 69.9 | 347 | 226 |
| read | 244 → 93.1 | 318 → 159 | 406 → 171 | 495 → 265 | 688 | 856 | 375 | 223 |
| write | 233 → 97.8 | 308 → 159 | 411 → 158 | 542 → 275 | 343 | 814 | 301 | 200 |
| in_hit | 236 → 87.9 | 306 → 159 | 402 → 180 | 390 → 257 | 397 | 843 | 264 | 201 |
| in_miss | 160 → 23.5 | 181 → 40.6 | 108 → 50.0 | 122 → 77.7 | 200 | 86.1 | 208 | 224 |
| insert | 157 → 79.4 | **193 → 240** | 146 → 94.4 | 206 → 105 | 176 | 179 | 210 | 898 |
| copy | 24.4 → 11.4 | **23.9 → 24.0** | 38.4 → 13.7 | 29.4 → 10.8 | 20.1 | 44.2 | 334 | 256 |
| del | 205 → 164 | 316 → 218 | 181 → 175 | 721 → 301 | 320 | 771 | 330 | 686 |
| count | 204 → 114 | 617 → 218 | 328 → 240 | 418 → 282 | 568 | 851 | 436 | 368 |
| keys | **9.7 → 12.1** | **19.5 → 15.6** | **14.7 → 14.4** | **24.7 → 23.1** | 21.3 | 5.6 | 16.5 | 135 |
| values | 1.7 → 2.6 | **11.6 → 6.4** | **14.9 → 13.2** | **13.3 → 12.1** | 13.6 | 3.2 | 10.0 | 122 |
| items | **5.4 → 10.0** | **20.5 → 13.5** | **51.0 → 16.1** | **54.5 → 37.9** | 28.3 | 3.8 | 21.6 | 127 |

### tuple keys, 8 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 7.1 → 6.5 | 42.9 → 21.0 | 26.0 → 16.9 | 34.7 → 14.7 | 31.6 | 34.1 | 9.7 | 3.0 |
| get_miss | 5.0 → 5.2 | 37.9 → 16.3 | 19.7 → 13.8 | 22.9 → 12.8 | 23.8 | 19.7 | 8.3 | 3.3 |
| read | 7.0 → 6.4 | 39.8 → 19.8 | 30.6 → 17.2 | 35.5 → 16.1 | 26.5 | 27.5 | 9.6 | 3.0 |
| write | 6.8 → 6.7 | 43.2 → 17.3 | 29.7 → 16.3 | 36.3 → 16.8 | 20.6 | 31.6 | 10.2 | 3.0 |
| in_hit | 6.8 → 6.3 | 50.3 → 18.1 | 29.7 → 15.8 | 36.4 → 19.9 | 28.5 | 30.1 | 8.7 | 3.1 |
| in_miss | 5.2 → 4.7 | 43.0 → 14.6 | 21.7 → 13.3 | 21.5 → 16.2 | 20.5 | 18.4 | 8.2 | 3.3 |
| insert | 26.7 → 19.6 | **65.2 → 37.6** | **41.6 → 32.4** | **41.0 → 34.6** | 23.3 | 25.5 | 19.6 | 15.5 |
| copy | 12.0 → 5.1 | **21.0 → 11.3** | **14.7 → 12.1** | **16.0 → 11.7** | 8.6 | 6.8 | 38.9 | 11.9 |
| del | 10.5 → 8.3 | 118 → 18.5 | 22.4 → 16.5 | 93.2 → 25.9 | 25.0 | 30.4 | 21.6 | 3.3 |
| count | 9.8 → 9.1 | 76.2 → 35.8 | 48.2 → 36.4 | 49.7 → 31.3 | 39.5 | 54.6 | 19.7 | 6.3 |
| keys | 1.8 → 2.3 | **40.6 → 21.8** | **10.9 → 14.2** | **11.5 → 11.4** | 18.2 | 7.9 | 4.8 | 0.3 |
| values | 1.5 → 1.9 | **9.0 → 8.8** | **12.8 → 16.0** | **19.5 → 19.2** | 25.8 | 7.6 | 5.5 | 0.3 |
| items | 2.3 → 2.7 | **58.5 → 21.8** | **28.9 → 25.0** | **37.2 → 31.6** | 40.2 | 8.3 | 10.4 | 0.5 |

### tuple keys, 1,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 9.2 → 5.0 | 50.9 → 27.7 | 37.5 → 18.9 | 32.4 → 16.4 | 46.0 | 32.7 | 12.1 | 3.9 |
| get_miss | 8.5 → 4.9 | **40.8 → 21.8** | **27.2 → 14.6** | **24.5 → 12.7** | 27.7 | 11.9 | 12.5 | 4.7 |
| read | 9.1 → 6.1 | 55.5 → 27.1 | 38.0 → 19.9 | 43.7 → 20.6 | 41.0 | 28.9 | 11.7 | 3.8 |
| write | 8.8 → 6.5 | 55.2 → 21.2 | 35.6 → 17.9 | 45.9 → 21.0 | 28.7 | 29.7 | 12.8 | 3.9 |
| in_hit | 7.8 → 6.1 | 62.7 → 24.1 | 35.0 → 18.4 | 46.2 → 21.9 | 39.7 | 28.1 | 10.9 | 3.8 |
| in_miss | 6.6 → 5.4 | **44.6 → 18.4** | **24.0 → 14.6** | **31.9 → 20.0** | 24.2 | 11.5 | 12.1 | 4.7 |
| insert | 16.6 → 17.9 | **73.2 → 46.4** | **48.7 → 31.9** | **73.1 → 42.3** | 20.3 | 42.1 | 21.8 | 36.2 |
| copy | 8.4 → 2.6 | **11.0 → 4.0** | **14.6 → 5.0** | **24.0 → 7.4** | 2.9 | 4.0 | 41.0 | 23.4 |
| del | 11.7 → 9.2 | 96.2 → 22.3 | 39.8 → 18.6 | 97.9 → 27.7 | 32.5 | 31.7 | 17.8 | 7.5 |
| count | 21.8 → 9.5 | 94.9 → 48.5 | 83.7 → 41.5 | 81.9 → 55.4 | 57.1 | 58.8 | 27.4 | 14.8 |
| keys | 2.2 → 1.8 | **39.5 → 18.4** | **10.8 → 9.0** | **11.7 → 11.6** | 18.2 | 2.0 | 2.4 | 1.4 |
| values | 1.5 → 1.5 | **7.9 → 6.2** | **8.1 → 6.4** | **11.5 → 10.1** | 18.0 | 2.0 | 3.6 | 1.4 |
| items | 2.1 → 2.3 | **43.2 → 19.3** | **30.0 → 12.2** | **35.4 → 19.5** | 30.9 | 2.4 | 7.3 | 1.4 |

### tuple keys, 1,000,000 entries

| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 85.4 → 41.4 | 650 → 206 | 628 → 268 | 309 → 199 | 674 | 284 | 253 | 37.0 |
| get_miss | 80.2 → 23.9 | 283 → 78.2 | 110 → 80.4 | 111 → 78.3 | 135 | 91.0 | 156 | 44.8 |
| read | 93.0 → 46.5 | 635 → 216 | 452 → 263 | 442 → 231 | 625 | 277 | 251 | 35.6 |
| write | 94.1 → 46.6 | 622 → 222 | 424 → 260 | 592 → 230 | 689 | 300 | 233 | 48.0 |
| in_hit | 95.0 → 42.8 | 665 → 214 | **505 → 258** | 563 → 241 | 866 | 238 | 199 | 38.8 |
| in_miss | 78.8 → 23.0 | 264 → 79.1 | 113 → 75.8 | 143 → 87.8 | 107 | 100 | 143 | 49.8 |
| insert | 134 → 75.5 | **242 → 154** | **213 → 124** | 195 → 124 | 118 | 199 | 199 | 391 |
| copy | **26.8 → 14.7** | 23.3 → 11.0 | **36.9 → 16.3** | 27.4 → 11.1 | 19.7 | 12.1 | 248 | 116 |
| del | 126 → 76.2 | 822 → 244 | **380 → 300** | **1013 → 472** | 787 | 267 | 187 | 199 |
| count | 111 → 66.3 | 610 → 385 | 613 → 478 | **603 → 514** | 680 | 460 | 333 | 118 |
| keys | **5.7 → 5.8** | **53.3 → 68.0** | **15.4 → 15.1** | **17.3 → 14.4** | 27.1 | 4.4 | 10.1 | 77.8 |
| values | 3.1 → 2.4 | **12.1 → 9.2** | **19.7 → 17.1** | **12.4 → 9.8** | 17.6 | 2.9 | 6.7 | 61.8 |
| items | **3.4 → 3.4** | **58.1 → 36.0** | **101 → 27.8** | **36.4 → 23.4** | 40.4 | 2.9 | 10.7 | 60.5 |

## Instructions per item, 1,000 entries

Before → now.

### int keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 74 → 65 | 215 → 182 | 212 → 195 | 174 → 182 | 687 | 27 |
| get_miss | 77 → 59 | 201 → 169 | 219 → 191 | 169 → 176 | 533 | 25 |
| read | 74 → 65 | 193 → 200 | 194 → 154 | 255 → 263 | 531 | 25 |
| write | 131 → 67 | 145 → 158 | 221 → 158 | 259 → 267 | 403 | 27 |
| in_hit | 70 → 62 | 158 → 165 | 192 → 153 | 262 → 270 | 570 | 25 |
| in_miss | 75 → 59 | 147 → 157 | 206 → 160 | 266 → 273 | 422 | 23 |
| insert | 297 → 219 | 499 → 340 | 392 → 341 | 558 → 429 | 423 | 510 |
| copy | 134 → 47 | 219 → 65 | 141 → 51 | 175 → 61 | 79 | 436 |
| del | 103 → 97 | 134 → 152 | 205 → 207 | 444 → 374 | 485 | 49 |
| count | 118 → 103 | 431 → 374 | 430 → 356 | 466 → 452 | 885 | 147 |
| keys | 41 → 41 | 174 → 180 | 215 → 150 | 232 → 234 | 406 | 7 |
| values | 36 → 37 | 164 → 170 | 211 → 144 | 221 → 223 | 306 | 4 |
| items | 51 → 52 | 419 → 276 | 302 → 163 | 597 → 470 | 624 | 8 |

### short str keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 165 → 167 | 268 → 237 | 302 → 281 | 237 → 249 | 598 | 127 |
| get_miss | 107 → 108 | 216 → 180 | 260 → 229 | 188 → 194 | 531 | 107 |
| read | 159 → 170 | 222 → 229 | 272 → 250 | 295 → 308 | 442 | 127 |
| write | 156 → 169 | 192 → 205 | 304 → 262 | 310 → 323 | 320 | 126 |
| in_hit | 160 → 164 | 202 → 211 | 283 → 264 | 325 → 337 | 489 | 125 |
| in_miss | 107 → 108 | 158 → 167 | 250 → 216 | 287 → 291 | 426 | 104 |
| insert | 308 → 301 | 608 → 438 | 479 → 435 | 816 → 665 | 394 | 624 |
| copy | 187 → 87 | 306 → 132 | 197 → 102 | 296 → 130 | 69 | 469 |
| del | 174 → 193 | 170 → 194 | 275 → 287 | 760 → 449 | 401 | 197 |
| count | 196 → 201 | 533 → 475 | 596 → 536 | 627 → 600 | 748 | 253 |
| keys | 44 → 45 | 214 → 220 | 231 → 180 | 399 → 401 | 418 | 5 |
| values | 38 → 39 | 164 → 170 | 188 → 135 | 221 → 223 | 307 | 4 |
| items | 58 → 54 | 505 → 301 | 303 → 191 | 897 → 638 | 629 | 6 |

### long str keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 216 → 142 | 265 → 233 | 360 → 269 | 233 → 246 | 594 | 205 |
| get_miss | 184 → 85 | 216 → 179 | 335 → 219 | 189 → 195 | 530 | 181 |
| read | 215 → 144 | 219 → 226 | 325 → 238 | 291 → 304 | 439 | 205 |
| write | 211 → 144 | 188 → 201 | 357 → 250 | 307 → 319 | 317 | 204 |
| in_hit | 210 → 138 | 200 → 208 | 340 → 251 | 321 → 334 | 486 | 203 |
| in_miss | 174 → 85 | 157 → 168 | 320 → 206 | 286 → 292 | 425 | 178 |
| insert | 387 → 275 | 583 → 419 | 560 → 413 | 771 → 644 | 394 | 1080 |
| copy | 176 → 86 | 282 → 116 | 184 → 95 | 274 → 128 | 69 | 866 |
| del | 228 → 165 | 172 → 194 | 333 → 274 | 757 → 443 | 397 | 272 |
| count | 253 → 176 | 522 → 471 | 709 → 512 | 594 → 599 | 742 | 424 |
| keys | 44 → 45 | 214 → 220 | 231 → 180 | 399 → 401 | 419 | 5 |
| values | 38 → 39 | 163 → 169 | 188 → 135 | 221 → 223 | 307 | 4 |
| items | 58 → 54 | 485 → 302 | 303 → 191 | 872 → 638 | 632 | 6 |

### tuple keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 139 → 108 | 584 → 344 | 881 → 422 | 463 → 307 | 814 | 45 |
| get_miss | 143 → 96 | 473 → 289 | 770 → 379 | 352 → 267 | 564 | 42 |
| read | 141 → 105 | 539 → 342 | 941 → 418 | 521 → 365 | 659 | 42 |
| write | 139 → 109 | 512 → 317 | 964 → 411 | 536 → 380 | 537 | 44 |
| in_hit | 136 → 104 | 518 → 322 | 962 → 396 | 551 → 395 | 698 | 43 |
| in_miss | 139 → 96 | 407 → 267 | 860 → 359 | 449 → 364 | 454 | 41 |
| insert | 338 → 251 | 908 → 595 | 1333 → 934 | 1018 → 763 | 479 | 522 |
| copy | 157 → 57 | 317 → 133 | 253 → 108 | 308 → 136 | 79 | 439 |
| del | 167 → 147 | 499 → 310 | 1999 → 415 | 1570 → 508 | 620 | 70 |
| count | 200 → 146 | 1149 → 712 | 1875 → 916 | 1058 → 732 | 1101 | 168 |
| keys | 46 → 46 | 209 → 215 | 1010 → 472 | 249 → 251 | 360 | 4 |
| values | 40 → 39 | 164 → 170 | 220 → 138 | 221 → 223 | 306 | 4 |
| items | 59 → 58 | 522 → 303 | 1104 → 494 | 747 → 483 | 584 | 5 |

## Memory: bytes per entry

Peak resident size with the dicts, less the same program without them, over the number of entries.
The keys are made before and shared by the dicts, but for C++, whose map holds a copy of each.
Every value is 1. A collector's headroom and blocks already outgrown are in it.

| keys, entries a dict | typed | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|
| int keys, 8 | 72 → 52 | 75 → 55 | 42 | 69 | 84 | 39 |
| int keys, 1,000 | 68 → 62 | 69 → 64 | 34 | 154 | 61 | 30 |
| int keys, 1,000,000 | 70 → 79 | 70 → 79 | 63 | 173 | 40 | 41 |
| short str keys, 8 | 72 → 51 | 74 → 54 | 32 | 95 | 83 | 71 |
| short str keys, 1,000 | 68 → 64 | 70 → 66 | 23 | 254 | 62 | 62 |
| short str keys, 1,000,000 | 66 → 75 | 73 → 74 | 46 | 283 | 36 | 74 |
| long str keys, 8 | 72 → 51 | 74 → 54 | 32 | 95 | 84 | 151 |
| long str keys, 1,000 | 70 → 65 | 71 → 67 | 23 | 254 | 61 | 143 |
| long str keys, 1,000,000 | 66 → 75 | 66 → 74 | 46 | 283 | 69 | 156 |
| tuple keys, 8 | 84 → 62 | 120 → 109 | 42 | 63 | 83 | 55 |
| tuple keys, 1,000 | 100 → 85 | 149 → 117 | 34 | 222 | 62 | 47 |
| tuple keys, 1,000,000 | 76 → 83 | 136 → 119 | 63 | 251 | 59 | 59 |
