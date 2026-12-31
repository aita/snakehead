# How fast are dicts

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: measured** (2026-12-31, at e5b5c153 of `claude/05-dict-speed`). Nothing was changed.

`dict`'s basic operations, typed, without hints, held in an `Any`, and on the VM, against CPython, PyPy, Node's `Map`
and C++'s `std::unordered_map`. `python bench/dict/run.py` measures it all again.

## Summary

A typed release is slower than CPython in one operation, `copy()` (up to 2.0 times), and ties it in inserting long
strs. What is slow is elsewhere. From the largest to the smallest:

| | What | How slow | Causes, largest first |
|---|---|---|---|
| 1 | VM, tuple keys | 4 to 23 times typed; at 1,000 entries `del` 103 ns to CPython's 35, `insert` 67 to 22, `count` 102 to 61, `keys` 42 to 20, `items` 45 to 34, `get` 55 to 50 | (a) to (d) below |
| 2 | A dict held in an `Any` | up to 11 times typed: `items` 19 ns to 1.8, `count` 21 to 5.5, `get` 8.9 to 3.4; tuple keys `get` 41 to 7.6 | (e) to (g) |
| 3 | Typed, 1,000,000 int keys | `get` 33 ns to C++'s 13 and PyPy's 25; a miss 33 to PyPy's 8 | (h) |
| 4 | VM, int and str keys | 1.3 to 7 times typed: `get` 9.2 ns to 3.4, `count` 24 to 5.6, `keys` 8.6 to 1.5 | (i) |
| 5 | Memory | 66 to 100 bytes an entry (up to 149 on the VM with tuples), CPython 23 to 63, C++ 30 to 156 | (j) |
| 6 | `d[k] = v` of a key that is there | twice `d[k]`: 7.1 ns to 3.4 (C++ 2.1, PyPy 5.7) | (k) |
| 7 | `copy()` | 1.6 to 2 times CPython at 1,000 entries | (l) |
| 8 | Long str keys | `get` 15.6 ns to 8.7 with short ones at 1,000 entries | (m) |

The shares below are of instructions (callgrind, 1,000 entries), not of time.

**VM, tuple keys.** A `get` that finds its key takes 875 instructions, typed code 139.

- (a) Hashing, probing and comparing the tuple as an `Any`, element by element: `plain_hash` 156, `place_of` 81,
  `same_key_plain` 77. A third.
- (b) **Each lookup makes a tuple** to look with: `new_tuple` 95 and `box_as` 182. A third. At 1,000,000 entries the
  time is 594 ns, typed code's 48.
- (c) `del` does not take the plain-key path: `dyn_delitem` compares through `dyn_compare`, `rich_compare` and
  `any_equal`, some 700 of 2,230 instructions (which include the copy's share).
- (d) `keys` and `items`: the tuple key is converted back from an `Any` each time (of 999 instructions for
  `for k in d: s += k[0]`, `dyn_to` 289, `lend_word` 170, `new_tuple` 95).

**`Any`.**

- (e) `items()` makes each pair a list object (`make_larger` of a `ListObject<Any>`, 99 of 430 instructions), besides
  `TableIter::next` (106), `Loop::step` (39) and `as_pair` (30). CPython uses its pair again.
- (f) `d.get(k)` goes through the call of a method by its name (`callmethod_of`, 67 of 212; the lookup itself,
  `dict_find`, is 82). `d[k] = d.get(k, 0) + 1` is two lookups (typed code has one, `add_or`): 427 instructions to 116.
- (g) Tuple keys: `plain_hash` 212 and `plain_same` 102 of 580, over the elements as `Any`s.

**Typed.**

- (h) The index is 8 bytes a slot, with two slots for each the table counts, and holds a position alone: every slot
  taken is followed to its entry to compare the key. [core-tables.md](core-tables.md) proposes 4 bytes and a tag in
  the entry. A simulated 8 MB last-level cache misses 2.4 times a `get`, C++ 2.8: **the number of misses does not
  explain the gap to C++**, and what does was not established.
- (k) `d[k] = v` calls `Table::insert`, `find` and `put`, none inlined: 130 instructions, `d[k]` 74.
- (l) `copy()` fills the new index with "unused" (`memset`, 74 of 133 instructions) and then writes the old one over it
  slot by slot (`clone`, 37). Filling also takes 84 of the 293 instructions of an insertion into a growing dict.
- (m) `hash_key(const str&)` ([str.cpp](../../runtime/src/str.cpp)) hashes the text each time, and does not use the
  hash a str keeps: 77 of 216 instructions for 57 characters, 21 of 162 for short ones. At 1,000,000 entries long
  keys are still as fast as C++ (233 ns to 236) and faster than CPython (744).

**VM.**

- (i) Each lookup is a helper call, then `Table::find`, not inlined: 208 instructions for an int's `get`, typed code
  74. It is still 4 times as fast as CPython.

**Memory.**

- (j) The index is about half: 32 to 34 bytes an entry. An entry is 24 bytes (int or str key, int value; the `live`
  mark takes 8 with its padding) or 32 (a pair of ints). The VM keeps a boxed tuple besides.

**No hints is typed.** A module without hints, marked `# snakehead: dynamic`, gives the same types and the same
times: inference finds them all. To measure the `Any` paths, the dicts and lists had to go through a function that
returns `Any`.

## How it was measured

- A 4-vCPU cloud VM (Xeon, 2.3 GHz), each process pinned to one CPU, one at a time. No hardware counters.
- clang 18.1.3 (`--release`, ThinLTO; C++ at `-O3`), CPython 3.14.6, PyPy 7.3.23, Node 22.24.0. The VM with its JIT.
- **The least of 3 runs.** Between runs the slowest was 1.07 times the fastest in the median, 1.6 times at the 90th
  percentile and 4.6 times at worst: read no difference under about 1.5 times as one.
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
- Not measured: memory of dicts held in an `Any`. Not looked into: with 1,000,000 entries, `copy()` of an `Any` dict
  of short strs takes 190 ns an entry (typed 19), and `del` on the VM with `Any`s up to 890.

## Time: nanoseconds per item

### int keys, 8 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 2.5 | 2.5 | 8.7 | 32.4 | 13.0 | 5.4 | 1.6 |
| get_miss | 2.2 | 2.2 | 8.7 | 26.8 | 10.0 | 5.2 | 2.2 |
| read | 2.6 | 2.6 | 7.9 | 27.5 | 8.0 | 5.1 | 1.6 |
| write | 6.6 | 6.6 | 9.5 | 20.9 | 10.8 | 5.0 | 1.6 |
| in_hit | 2.3 | 2.3 | 7.8 | 28.7 | 7.8 | 4.3 | 1.6 |
| in_miss | 2.6 | 2.6 | 7.7 | 22.9 | 7.7 | 4.7 | 2.2 |
| insert | 15.3 | 14.9 | 18.7 | 23.3 | 12.9 | 14.7 | 15.9 |
| copy | 9.2 | 8.9 | 9.8 | 9.1 | 4.0 | 28.9 | 14.0 |
| del | 4.8 | 5.0 | 9.2 | 24.7 | 9.8 | 16.4 | 2.8 |
| count | 5.9 | 6.0 | 19.0 | 39.2 | 11.2 | 10.8 | 5.3 |
| keys | 1.5 | 1.5 | 9.7 | 22.2 | 6.7 | 2.2 | 0.3 |
| values | 1.5 | 1.5 | 9.4 | 27.5 | 6.0 | 4.5 | 0.4 |
| items | 1.9 | 1.9 | 13.5 | 45.8 | 7.7 | 7.8 | 0.5 |

### int keys, 1,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 3.4 | 3.3 | 9.2 | 37.3 | 4.4 | 7.2 | 2.1 |
| get_miss | 3.1 | 3.1 | 9.5 | 23.0 | 3.5 | 8.3 | 2.2 |
| read | 3.4 | 3.4 | 8.5 | 32.4 | 4.4 | 5.9 | 2.1 |
| write | 7.1 | 7.1 | 10.8 | 19.0 | 5.7 | 6.5 | 2.1 |
| in_hit | 2.9 | 3.0 | 8.1 | 26.8 | 4.1 | 4.8 | 2.1 |
| in_miss | 3.8 | 3.8 | 8.9 | 18.9 | 3.6 | 5.0 | 2.1 |
| insert | 13.1 | 13.1 | 17.6 | 17.5 | 27.3 | 14.6 | 35.4 |
| copy | 4.7 | 4.8 | 5.3 | 2.9 | 3.0 | 34.7 | 22.7 |
| del | 5.7 | 5.9 | 9.7 | 23.1 | 7.2 | 10.8 | 5.5 |
| count | 5.6 | 5.7 | 23.9 | 40.6 | 19.3 | 21.1 | 12.8 |
| keys | 1.5 | 1.5 | 8.6 | 19.3 | 1.8 | 2.0 | 1.3 |
| values | 1.3 | 1.3 | 8.4 | 19.3 | 2.0 | 3.2 | 1.3 |
| items | 1.8 | 1.8 | 12.1 | 35.3 | 2.4 | 6.7 | 1.3 |

### int keys, 1,000,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 32.5 | 31.6 | 69.7 | 404 | 24.8 | 73.2 | 13.0 |
| get_miss | 33.0 | 33.4 | 54.7 | 49.2 | 8.0 | 69.1 | 21.3 |
| read | 32.7 | 33.5 | 70.2 | 469 | 25.2 | 65.8 | 12.7 |
| write | 47.6 | 45.7 | 69.0 | 239 | 24.7 | 72.6 | 17.4 |
| in_hit | 30.4 | 31.3 | 56.1 | 434 | 14.7 | 68.4 | 12.6 |
| in_miss | 33.7 | 32.4 | 52.6 | 36.2 | 8.1 | 64.5 | 20.8 |
| insert | 65.6 | 66.5 | 90.2 | 69.5 | 74.1 | 107 | 168 |
| copy | 18.3 | 17.7 | 17.6 | 17.2 | 7.8 | 123 | 46.2 |
| del | 75.9 | 65.0 | 83.6 | 273 | 34.1 | 100 | 107 |
| count | 38.6 | 38.9 | 109 | 411 | 104 | 97.7 | 48.3 |
| keys | 2.0 | 2.1 | 9.3 | 20.4 | 3.8 | 9.4 | 5.4 |
| values | 1.4 | 1.4 | 9.0 | 14.3 | 2.5 | 7.7 | 4.9 |
| items | 2.1 | 1.9 | 12.5 | 27.5 | 2.8 | 11.5 | 5.4 |

### short str keys, 8 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 6.4 | 6.2 | 12.5 | 27.1 | 19.2 | 7.2 | 11.4 |
| get_miss | 4.1 | 4.4 | 10.6 | 24.4 | 10.4 | 7.0 | 7.5 |
| read | 6.7 | 6.4 | 10.0 | 21.4 | 11.4 | 7.2 | 8.4 |
| write | 6.4 | 6.2 | 12.3 | 17.2 | 14.6 | 7.9 | 5.5 |
| in_hit | 6.2 | 6.3 | 10.3 | 23.3 | 11.3 | 6.7 | 8.9 |
| in_miss | 4.5 | 4.4 | 9.4 | 20.3 | 10.6 | 6.3 | 8.6 |
| insert | 15.0 | 15.1 | 22.1 | 23.3 | 18.5 | 15.7 | 21.3 |
| copy | 9.1 | 9.3 | 9.8 | 8.2 | 4.7 | 30.9 | 15.5 |
| del | 8.4 | 8.0 | 12.9 | 19.1 | 13.2 | 17.5 | 8.2 |
| count | 8.9 | 8.9 | 24.8 | 33.5 | 25.0 | 15.4 | 10.2 |
| keys | 1.9 | 1.9 | 10.5 | 22.6 | 6.1 | 2.2 | 0.3 |
| values | 1.5 | 1.5 | 8.5 | 26.0 | 6.1 | 4.6 | 0.3 |
| items | 2.3 | 2.2 | 14.3 | 46.2 | 6.6 | 7.9 | 0.5 |

### short str keys, 1,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 8.7 | 8.6 | 14.7 | 36.8 | 16.2 | 10.3 | 9.9 |
| get_miss | 6.0 | 5.8 | 11.5 | 26.0 | 11.5 | 7.4 | 9.6 |
| read | 8.9 | 8.9 | 13.4 | 31.4 | 12.4 | 10.0 | 9.8 |
| write | 8.9 | 9.0 | 16.7 | 20.0 | 14.3 | 10.9 | 9.4 |
| in_hit | 8.4 | 8.6 | 14.1 | 28.8 | 11.8 | 9.6 | 9.6 |
| in_miss | 5.4 | 5.3 | 12.0 | 22.9 | 9.2 | 7.1 | 8.9 |
| insert | 13.8 | 14.0 | 21.8 | 20.0 | 37.5 | 17.5 | 46.4 |
| copy | 6.2 | 6.2 | 6.8 | 3.0 | 3.9 | 32.6 | 28.4 |
| del | 10.4 | 10.4 | 15.4 | 22.5 | 16.8 | 15.2 | 17.1 |
| count | 13.6 | 13.9 | 36.6 | 40.1 | 33.7 | 28.0 | 26.4 |
| keys | 1.6 | 1.6 | 9.9 | 19.5 | 2.1 | 2.0 | 4.4 |
| values | 1.3 | 1.3 | 7.6 | 19.5 | 2.1 | 3.1 | 3.9 |
| items | 2.2 | 2.2 | 13.2 | 35.5 | 2.7 | 6.2 | 4.0 |

### short str keys, 1,000,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 114 | 129 | 261 | 674 | 174 | 217 | 123 |
| get_miss | 71.4 | 71.6 | 123 | 248 | 54.7 | 133 | 98.4 |
| read | 119 | 118 | 194 | 608 | 174 | 207 | 119 |
| write | 124 | 136 | 268 | 267 | 172 | 259 | 100 |
| in_hit | 113 | 125 | 235 | 354 | 143 | 308 | 108 |
| in_miss | 71.1 | 75.5 | 115 | 180 | 51.5 | 178 | 89.4 |
| insert | 97.2 | 88.6 | 155 | 130 | 144 | 184 | 448 |
| copy | 19.5 | 19.3 | 19.7 | 13.7 | 11.1 | 198 | 138 |
| del | 134 | 131 | 267 | 255 | 188 | 258 | 280 |
| count | 154 | 175 | 369 | 488 | 353 | 290 | 155 |
| keys | 3.6 | 3.8 | 12.6 | 20.2 | 4.6 | 9.4 | 86.3 |
| values | 1.5 | 1.5 | 8.3 | 13.9 | 2.4 | 9.1 | 89.0 |
| items | 3.1 | 3.1 | 18.5 | 28.3 | 3.5 | 15.0 | 88.3 |

### long str keys, 8 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 10.1 | 10.1 | 20.3 | 28.0 | 47.7 | 13.1 | 11.3 |
| get_miss | 6.7 | 6.7 | 13.9 | 25.0 | 10.8 | 11.9 | 26.6 |
| read | 10.4 | 10.4 | 17.9 | 23.0 | 40.5 | 10.2 | 12.9 |
| write | 9.9 | 9.9 | 17.6 | 17.6 | 42.7 | 10.8 | 12.3 |
| in_hit | 9.8 | 9.8 | 15.4 | 24.7 | 40.4 | 9.5 | 13.4 |
| in_miss | 6.7 | 6.7 | 12.5 | 21.2 | 10.7 | 11.5 | 27.5 |
| insert | 17.4 | 17.3 | 25.5 | 24.2 | 18.8 | 18.5 | 34.4 |
| copy | 8.7 | 8.9 | 9.9 | 8.4 | 4.7 | 34.4 | 25.6 |
| del | 13.4 | 13.5 | 18.3 | 20.3 | 42.6 | 19.4 | 10.9 |
| count | 13.4 | 13.4 | 32.5 | 33.0 | 62.1 | 22.7 | 18.0 |
| keys | 1.8 | 1.8 | 10.6 | 22.7 | 6.1 | 2.2 | 0.5 |
| values | 1.5 | 1.4 | 8.7 | 25.9 | 6.1 | 4.5 | 0.3 |
| items | 2.2 | 2.2 | 14.3 | 47.3 | 6.6 | 7.9 | 0.5 |

### long str keys, 1,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 15.6 | 15.9 | 23.9 | 39.9 | 58.7 | 19.2 | 20.4 |
| get_miss | 11.8 | 12.0 | 19.4 | 26.2 | 11.2 | 17.6 | 16.0 |
| read | 16.2 | 16.0 | 22.0 | 33.8 | 50.7 | 24.7 | 20.2 |
| write | 17.4 | 16.5 | 24.8 | 21.9 | 52.4 | 19.9 | 19.9 |
| in_hit | 14.7 | 14.9 | 22.8 | 31.1 | 48.6 | 22.5 | 20.3 |
| in_miss | 11.4 | 11.7 | 19.3 | 23.3 | 8.8 | 21.2 | 14.7 |
| insert | 20.3 | 20.2 | 29.3 | 20.0 | 38.7 | 23.8 | 80.6 |
| copy | 6.7 | 6.9 | 7.0 | 3.3 | 4.1 | 37.0 | 50.8 |
| del | 16.0 | 16.2 | 22.4 | 23.8 | 52.4 | 21.8 | 29.0 |
| count | 21.6 | 21.9 | 48.6 | 42.0 | 88.7 | 39.7 | 39.5 |
| keys | 1.6 | 1.6 | 9.6 | 19.6 | 2.1 | 2.2 | 4.4 |
| values | 1.3 | 1.3 | 7.6 | 19.3 | 2.1 | 3.1 | 4.9 |
| items | 2.1 | 2.1 | 13.1 | 35.0 | 2.5 | 6.0 | 5.1 |

### long str keys, 1,000,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 233 | 250 | 384 | 744 | 774 | 269 | 236 |
| get_miss | 137 | 174 | 229 | 298 | 57.9 | 180 | 223 |
| read | 239 | 271 | 362 | 700 | 790 | 293 | 255 |
| write | 237 | 247 | 390 | 403 | 774 | 305 | 241 |
| in_hit | 236 | 247 | 399 | 467 | 774 | 275 | 267 |
| in_miss | 148 | 145 | 241 | 241 | 55.9 | 221 | 216 |
| insert | 150 | 143 | 177 | 178 | 141 | 203 | 990 |
| copy | 20.3 | 20.1 | 20.4 | 18.1 | 11.0 | 356 | 233 |
| del | 244 | 239 | 335 | 358 | 670 | 176 | 557 |
| count | 247 | 245 | 581 | 668 | 736 | 405 | 349 |
| keys | 10.2 | 9.9 | 12.7 | 21.9 | 4.7 | 12.6 | 119 |
| values | 2.6 | 2.4 | 9.1 | 13.9 | 2.5 | 8.7 | 118 |
| items | 9.6 | 9.5 | 15.8 | 30.4 | 3.7 | 19.2 | 123 |

### tuple keys, 8 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 7.1 | 7.1 | 39.1 | 34.1 | 28.5 | 8.6 | 3.3 |
| get_miss | 5.2 | 5.2 | 33.0 | 25.6 | 18.0 | 6.8 | 3.6 |
| read | 7.2 | 7.2 | 42.6 | 28.3 | 28.3 | 8.3 | 3.3 |
| write | 6.8 | 6.8 | 42.1 | 21.9 | 26.3 | 9.0 | 3.3 |
| in_hit | 6.6 | 6.5 | 43.4 | 30.0 | 25.4 | 7.7 | 3.3 |
| in_miss | 5.1 | 5.1 | 35.3 | 22.0 | 15.3 | 5.9 | 3.6 |
| insert | 18.1 | 18.3 | 51.2 | 24.8 | 21.2 | 16.8 | 16.4 |
| copy | 8.8 | 8.7 | 16.3 | 9.2 | 4.9 | 31.4 | 12.9 |
| del | 10.3 | 10.0 | 100 | 25.6 | 26.5 | 19.2 | 3.3 |
| count | 10.3 | 10.3 | 79.0 | 41.4 | 45.5 | 17.9 | 6.7 |
| keys | 2.0 | 1.9 | 42.7 | 19.4 | 6.1 | 4.0 | 0.3 |
| values | 1.6 | 1.6 | 9.6 | 27.0 | 6.0 | 4.4 | 0.4 |
| items | 2.4 | 2.4 | 46.1 | 42.0 | 6.7 | 7.8 | 0.5 |

### tuple keys, 1,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 7.6 | 7.7 | 54.8 | 49.5 | 30.9 | 10.2 | 4.2 |
| get_miss | 7.2 | 7.2 | 43.0 | 29.7 | 12.4 | 10.9 | 5.1 |
| read | 7.5 | 7.7 | 58.2 | 44.3 | 30.9 | 9.7 | 4.1 |
| write | 7.2 | 7.3 | 58.5 | 30.4 | 31.8 | 10.7 | 4.1 |
| in_hit | 7.0 | 7.0 | 59.2 | 42.1 | 29.8 | 9.3 | 4.1 |
| in_miss | 7.1 | 7.1 | 47.8 | 26.1 | 12.5 | 10.8 | 5.1 |
| insert | 15.8 | 15.9 | 66.8 | 21.7 | 43.6 | 17.5 | 39.1 |
| copy | 5.7 | 5.8 | 10.5 | 3.1 | 4.0 | 32.5 | 25.0 |
| del | 9.6 | 9.7 | 103 | 35.0 | 31.7 | 14.5 | 8.2 |
| count | 17.9 | 17.6 | 102 | 61.3 | 59.5 | 26.5 | 16.0 |
| keys | 1.8 | 1.9 | 41.6 | 19.5 | 2.1 | 2.5 | 1.6 |
| values | 1.6 | 1.6 | 8.5 | 19.5 | 2.1 | 3.2 | 1.5 |
| items | 2.2 | 2.3 | 45.3 | 33.6 | 2.6 | 7.1 | 1.5 |

### tuple keys, 1,000,000 entries

| op | typed | no hints | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|---:|
| get_hit | 47.6 | 51.4 | 594 | 599 | 249 | 207 | 34.4 |
| get_miss | 49.6 | 52.0 | 179 | 113 | 78.8 | 129 | 45.6 |
| read | 50.7 | 60.9 | 548 | 594 | 236 | 198 | 31.9 |
| write | 59.5 | 57.7 | 514 | 594 | 226 | 210 | 43.9 |
| in_hit | 52.3 | 56.7 | 501 | 640 | 192 | 182 | 29.9 |
| in_miss | 48.1 | 54.4 | 163 | 82.9 | 60.1 | 118 | 43.6 |
| insert | 82.8 | 86.5 | 196 | 106 | 151 | 181 | 277 |
| copy | 21.7 | 22.4 | 22.1 | 18.4 | 11.0 | 193 | 97.4 |
| del | 93.6 | 96.1 | 492 | 549 | 238 | 245 | 157 |
| count | 66.4 | 70.1 | 530 | 550 | 410 | 254 | 83.0 |
| keys | 2.4 | 3.0 | 51.8 | 22.9 | 3.8 | 10.0 | 63.1 |
| values | 1.7 | 1.6 | 9.7 | 14.0 | 2.5 | 8.6 | 49.8 |
| items | 2.5 | 2.6 | 80.2 | 34.1 | 2.9 | 13.7 | 61.7 |

## Dicts held in an Any

Each cell is typed / Any / VM with Any, in nanoseconds; from a second set of runs, so typed differs a little from above.

### 8 entries

| op | int keys | short str keys | long str keys | tuple keys |
|---|---:|---:|---:|---:|
| get_hit | 2.5 / 9.3 / 10.3 | 6.2 / 10.9 / 12.0 | 10.3 / 12.0 / 12.9 | 7.2 / 26.5 / 27.1 |
| get_miss | 2.2 / 8.3 / 10.0 | 4.0 / 9.2 / 10.3 | 7.4 / 9.2 / 10.3 | 5.2 / 19.6 / 17.9 |
| read | 2.6 / 8.4 / 12.9 | 6.4 / 9.7 / 13.9 | 10.7 / 11.1 / 14.5 | 7.2 / 25.4 / 28.8 |
| write | 6.6 / 10.4 / 13.3 | 6.2 / 10.4 / 14.3 | 10.0 / 10.5 / 15.5 | 6.8 / 23.3 / 29.3 |
| in_hit | 2.3 / 7.0 / 13.2 | 6.0 / 8.1 / 15.7 | 10.0 / 8.4 / 16.0 | 6.4 / 23.6 / 28.8 |
| in_miss | 2.5 / 6.1 / 13.5 | 4.2 / 6.7 / 14.3 | 5.8 / 6.8 / 14.1 | 5.0 / 17.4 / 21.2 |
| insert | 15.2 / 25.6 / 32.0 | 14.7 / 25.9 / 33.3 | 16.7 / 25.4 / 33.0 | 18.1 / 33.6 / 43.3 |
| copy | 8.7 / 14.9 / 16.3 | 9.0 / 15.0 / 16.7 | 8.5 / 14.6 / 16.8 | 8.8 / 14.7 / 16.5 |
| del | 5.2 / 6.1 / 26.0 | 8.0 / 7.8 / 41.7 | 12.6 / 7.9 / 40.3 | 9.9 / 22.9 / 87.5 |
| count | 5.9 / 20.4 / 23.6 | 9.0 / 22.1 / 26.6 | 13.0 / 22.7 / 26.0 | 10.3 / 49.3 / 50.6 |
| keys | 1.5 / 9.6 / 12.0 | 1.9 / 10.6 / 20.5 | 1.8 / 10.7 / 20.3 | 1.9 / 11.4 / 11.9 |
| values | 1.4 / 13.1 / 18.9 | 1.5 / 12.6 / 19.2 | 1.4 / 12.5 / 20.2 | 1.6 / 13.0 / 20.4 |
| items | 1.9 / 27.7 / 36.8 | 2.2 / 27.4 / 45.4 | 2.1 / 28.5 / 44.9 | 2.4 / 28.3 / 38.0 |

### 1,000 entries

| op | int keys | short str keys | long str keys | tuple keys |
|---|---:|---:|---:|---:|
| get_hit | 3.4 / 8.9 / 7.6 | 8.8 / 14.0 / 12.7 | 15.8 / 14.5 / 13.8 | 7.4 / 40.6 / 32.9 |
| get_miss | 3.1 / 7.8 / 7.3 | 5.9 / 10.9 / 8.0 | 11.7 / 9.8 / 8.3 | 7.1 / 31.3 / 20.2 |
| read | 3.4 / 7.8 / 10.1 | 8.9 / 12.7 / 16.0 | 15.9 / 13.8 / 17.2 | 7.5 / 39.9 / 36.9 |
| write | 7.1 / 10.2 / 10.5 | 8.9 / 11.4 / 16.7 | 16.7 / 11.6 / 17.4 | 7.3 / 37.4 / 37.4 |
| in_hit | 2.9 / 6.7 / 10.5 | 8.5 / 9.4 / 17.8 | 15.0 / 10.2 / 17.6 | 6.9 / 37.3 / 37.9 |
| in_miss | 3.8 / 5.7 / 10.5 | 5.1 / 6.8 / 16.2 | 11.4 / 6.3 / 15.7 | 6.9 / 26.0 / 26.3 |
| insert | 13.1 / 24.9 / 23.9 | 13.5 / 29.3 / 42.7 | 19.9 / 31.0 / 42.9 | 15.5 / 50.3 / 55.4 |
| copy | 4.7 / 9.2 / 7.7 | 6.0 / 11.7 / 16.5 | 6.8 / 12.8 / 17.3 | 5.6 / 14.9 / 16.8 |
| del | 5.8 / 7.4 / 19.5 | 10.0 / 9.6 / 37.3 | 16.0 / 9.9 / 38.9 | 9.3 / 32.6 / 84.5 |
| count | 5.5 / 20.8 / 23.1 | 13.2 / 27.9 / 35.9 | 21.9 / 30.3 / 36.8 | 17.9 / 70.1 / 67.7 |
| keys | 1.5 / 6.9 / 9.2 | 1.5 / 8.7 / 16.4 | 1.6 / 8.4 / 15.8 | 1.8 / 8.9 / 9.7 |
| values | 1.3 / 6.8 / 8.8 | 1.3 / 6.8 / 8.6 | 1.3 / 6.5 / 9.0 | 1.5 / 6.8 / 9.4 |
| items | 1.8 / 19.4 / 25.2 | 2.2 / 22.2 / 35.5 | 2.1 / 21.8 / 34.7 | 2.2 / 24.3 / 28.4 |

### 1,000,000 entries

| op | int keys | short str keys | long str keys | tuple keys |
|---|---:|---:|---:|---:|
| get_hit | 27.7 / 41.7 / 27.9 | 96.5 / 238 / 184 | 185 / 244 / 217 | 56.9 / 569 / 264 |
| get_miss | 30.3 / 17.0 / 14.2 | 69.2 / 89.0 / 64.7 | 124 / 111 / 72.3 | 52.9 / 134 / 108 |
| read | 30.0 / 41.1 / 40.5 | 122 / 199 / 244 | 203 / 249 / 258 | 56.7 / 408 / 350 |
| write | 39.3 / 44.7 / 40.9 | 116 / 165 / 224 | 186 / 176 / 322 | 58.4 / 363 / 531 |
| in_hit | 27.1 / 34.9 / 39.8 | 97.1 / 190 / 288 | 189 / 208 / 329 | 56.3 / 346 / 539 |
| in_miss | 28.6 / 13.8 / 20.1 | 61.8 / 78.7 / 79.8 | 125 / 74.7 / 111 | 58.3 / 97.2 / 111 |
| insert | 59.4 / 71.0 / 61.8 | 93.9 / 148 / 391 | 128 / 122 / 122 | 85.9 / 160 / 504 |
| copy | 17.6 / 56.6 / 19.7 | 18.9 / 190 / 30.5 | 20.0 / 31.0 / 22.2 | 21.2 / 30.5 / 20.2 |
| del | 60.2 / 25.5 / 131 | 125 / 27.7 / 507 | 182 / 160 / 893 | 110 / 312 / 545 |
| count | 36.6 / 81.5 / 79.9 | 137 / 330 / 294 | 188 / 309 / 293 | 69.2 / 606 / 523 |
| keys | 1.8 / 12.7 / 10.1 | 3.3 / 11.5 / 18.6 | 7.2 / 12.7 / 18.9 | 3.2 / 11.2 / 14.3 |
| values | 1.4 / 7.1 / 8.6 | 1.5 / 16.4 / 9.7 | 1.7 / 15.9 / 10.0 | 1.7 / 8.6 / 10.2 |
| items | 2.1 / 37.3 / 32.3 | 2.5 / 45.4 / 48.2 | 4.8 / 42.9 / 42.9 | 2.5 / 42.5 / 41.8 |

## Instructions per item, 1,000 entries

### int keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 74 | 215 | 212 | 174 | 687 | 27 |
| get_miss | 77 | 201 | 219 | 169 | 533 | 25 |
| read | 74 | 193 | 194 | 255 | 531 | 25 |
| write | 131 | 145 | 221 | 259 | 403 | 27 |
| in_hit | 70 | 158 | 192 | 262 | 570 | 25 |
| in_miss | 75 | 147 | 206 | 266 | 422 | 23 |
| insert | 297 | 499 | 392 | 558 | 423 | 510 |
| copy | 134 | 219 | 141 | 175 | 79 | 436 |
| del | 103 | 134 | 205 | 444 | 485 | 49 |
| count | 118 | 431 | 430 | 466 | 885 | 147 |
| keys | 41 | 174 | 215 | 232 | 406 | 7 |
| values | 36 | 164 | 211 | 221 | 306 | 4 |
| items | 51 | 419 | 302 | 597 | 624 | 8 |

### short str keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 165 | 268 | 302 | 237 | 598 | 127 |
| get_miss | 107 | 216 | 260 | 188 | 531 | 107 |
| read | 159 | 222 | 272 | 295 | 442 | 127 |
| write | 156 | 192 | 304 | 310 | 320 | 126 |
| in_hit | 160 | 202 | 283 | 325 | 489 | 125 |
| in_miss | 107 | 158 | 250 | 287 | 426 | 104 |
| insert | 308 | 608 | 479 | 816 | 394 | 624 |
| copy | 187 | 306 | 197 | 296 | 69 | 469 |
| del | 174 | 170 | 275 | 760 | 401 | 197 |
| count | 196 | 533 | 596 | 627 | 748 | 253 |
| keys | 44 | 214 | 231 | 399 | 418 | 5 |
| values | 38 | 164 | 188 | 221 | 307 | 4 |
| items | 58 | 505 | 303 | 897 | 629 | 6 |

### long str keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 216 | 265 | 360 | 233 | 594 | 205 |
| get_miss | 184 | 216 | 335 | 189 | 530 | 181 |
| read | 215 | 219 | 325 | 291 | 439 | 205 |
| write | 211 | 188 | 357 | 307 | 317 | 204 |
| in_hit | 210 | 200 | 340 | 321 | 486 | 203 |
| in_miss | 174 | 157 | 320 | 286 | 425 | 178 |
| insert | 387 | 583 | 560 | 771 | 394 | 1080 |
| copy | 176 | 282 | 184 | 274 | 69 | 866 |
| del | 228 | 172 | 333 | 757 | 397 | 272 |
| count | 253 | 522 | 709 | 594 | 742 | 424 |
| keys | 44 | 214 | 231 | 399 | 419 | 5 |
| values | 38 | 163 | 188 | 221 | 307 | 4 |
| items | 58 | 485 | 303 | 872 | 632 | 6 |

### tuple keys

| op | typed | Any | VM | VM with Any | CPython | C++ |
|---|---:|---:|---:|---:|---:|---:|
| get_hit | 139 | 584 | 881 | 463 | 814 | 45 |
| get_miss | 143 | 473 | 770 | 352 | 564 | 42 |
| read | 141 | 539 | 941 | 521 | 659 | 42 |
| write | 139 | 512 | 964 | 536 | 537 | 44 |
| in_hit | 136 | 518 | 962 | 551 | 698 | 43 |
| in_miss | 139 | 407 | 860 | 449 | 454 | 41 |
| insert | 338 | 908 | 1333 | 1018 | 479 | 522 |
| copy | 157 | 317 | 253 | 308 | 79 | 439 |
| del | 167 | 499 | 1999 | 1570 | 620 | 70 |
| count | 200 | 1149 | 1875 | 1058 | 1101 | 168 |
| keys | 46 | 209 | 1010 | 249 | 360 | 4 |
| values | 40 | 164 | 220 | 221 | 306 | 4 |
| items | 59 | 522 | 1104 | 747 | 584 | 5 |

## Memory: bytes per entry

Peak resident size with the dicts, less the same program without them, over the number of entries.
The keys are made before and shared by the dicts, but for C++, whose map holds a copy of each.
Every value is 1. A collector's headroom and blocks already outgrown are in it.

| keys, entries a dict | typed | VM | CPython | PyPy | Node | C++ |
|---|---:|---:|---:|---:|---:|---:|
| int keys, 8 | 72 | 75 | 42 | 69 | 84 | 39 |
| int keys, 1,000 | 68 | 69 | 34 | 154 | 61 | 30 |
| int keys, 1,000,000 | 70 | 70 | 63 | 173 | 40 | 41 |
| short str keys, 8 | 72 | 74 | 32 | 95 | 83 | 71 |
| short str keys, 1,000 | 68 | 70 | 23 | 254 | 62 | 62 |
| short str keys, 1,000,000 | 66 | 73 | 46 | 283 | 36 | 74 |
| long str keys, 8 | 72 | 74 | 32 | 95 | 84 | 151 |
| long str keys, 1,000 | 70 | 71 | 23 | 254 | 61 | 143 |
| long str keys, 1,000,000 | 66 | 66 | 46 | 283 | 69 | 156 |
| tuple keys, 8 | 84 | 120 | 42 | 63 | 83 | 55 |
| tuple keys, 1,000 | 100 | 149 | 34 | 222 | 62 | 47 |
| tuple keys, 1,000,000 | 76 | 136 | 63 | 251 | 59 | 59 |
