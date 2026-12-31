# Speed of str indexing and of small lists

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (fixes 1 to 5 of section 3, on 812dbb70). Sections 1 to 3 are the measurements before
them, section 4 what they changed. Programs: `bench/str_list/`.
x86-64 Linux, 4 cores, clang 18 release build, the VM with its JIT, CPython 3.14.6, PyPy 7.3.23.
Times are ns per operation, the least of 15 timings on one core. PyPy removes some of these loops'
work (`rand` ascii at 0.9 ns), so its column is a bound, not a like-for-like figure.

## 1. str (length 1000; ja: Japanese with emoji)

| operation | C++ ascii | C++ ja | VM ascii | VM ja | CPython ascii / ja | PyPy ascii / ja |
|---|---|---|---|---|---|---|
| `ord(s[i])`, in order | 3.7 | 37.9 | 10.7 | 34.2 | 27 / 52 | 7.8 / 17 |
| `s[i] == "a"`, in order (no str made) | 1.0 | 26.5 | 9.2 | 30.8 | 19 / 32 | 5.8 / 11 |
| `ord(s[i])`, random | 5.4 | 46.5 | 11.3 | 42.5 | 28 / 54 | 0.9 / 21 |
| `ord(s[i])`, reversed | 3.7 | 37.5 | 10.7 | 34.2 | 27 / 52 | 8.9 / 19 |
| `for c in s` | 5.0 | 14.8 | 12.0 | 22.2 | 22 / 41 | 8.5 / 14 |
| `s[i:i+8]` | 16.5 | 87.4 | 26.4 | 69.7 | 62 / 80 | 4.2 / 18 |
| `len(s)` | 1.1 | 1.1 | 4.3 | 4.3 | 34 / 34 | 0.8 / 9.5 |

By length (C++, ja): `ord(s[i])` in order is 23 at 16 characters and 35 to 38 from 64 to 100,000; a slice
grows from 41 (16) to 97 (100,000). The offset table (from 128 characters) makes no step in these figures:
below it the walk is from the nearer end, at most 64 characters, as long as with it. ascii does not vary.

Allocation: `ord(s[i])` of a character past ascii makes a str (28 bytes), of ascii none. `for c in s` first
builds a list of all the characters: 26 bytes each for ascii (52 on the VM), 41 for ja (80).

## 2. Small lists and tuples (ints)

| operation | items | C++ | VM | CPython | PyPy |
|---|---|---|---|---|---|
| list literal | 0 / 1 / 4 / 8 | 5.8 / 6.7 / 10.3 / 15.0 | 11 / 26 / 38 / 75 | 25 / 40 / 68 / 119 | 7 / 14 / 17 / 22 |
| `[]` and appends | 1 / 4 / 5 / 8 | 16 / 22 / 36 / 42 | 27 / 30 / 50 / 54 | 50 / 89 / 110 / 156 | 17 / 17 / 21 / 22 |
| walk | 1 / 4 / 8 | 1.7 / 3.9 / 8.4 | 4.7 / 12 / 22 | 54 / 94 / 147 | 2 / 28 / 41 |
| tuple made | 1 / 4 / 8 | 0.8 / 2.3 / 4.5 | 5.1 / 7.4 / 20 | 32 / 61 / 114 | 11 / 23 / 37 |

| bytes (allocations) | 0 | 1 | 2 | 4 | 5 | 8 |
|---|---|---|---|---|---|---|
| C++ literal | 40 (1) | 48 (1) | 56 (1) | 72 (1) | 80 (1) | 104 (1) |
| C++ `[]` and appends | 40 (1) | 88 (2) | 88 (2) | 88 (2) | 168 (3) | 168 (3) |
| VM literal | 40 (1) | 88 (2) | 88 (2) | 88 (2) | 168 (2) | 168 (2) |
| VM `[]` and appends | 40 (1) | 88 (2) | 88 (2) | 88 (2) | 168 (3) | 168 (3) |
| CPython literal | 56 | 64 | 72 | 88 | 104 | 120 |
| CPython tuple | 48 | 56 | 64 | 80 | 88 | 112 |

The VM's literals of 1 to 8 leave 2 objects. A compiled tuple of a fixed shape is a C++ value: no allocation
and no collector. A VM tuple is one object with its items in it.

**The elements are already in the list's own cell** for literals in a compiled program with one thread
(`SNAKEHEAD_ITEMS_INSIDE`, `list<T>::with_room`). Not so on the VM, in a program with threads, on boards, or
for `[]` that is appended to (only dynamic code's `[]` has room, `to_fill`).

The collector's share of the instructions (callgrind, 200,000 lists; startup included; its share of the time
was not measured):

| loop | C++ | VM |
|---|---|---|
| literal of 2, 64 kept alive | 10% | 15% |
| literal of 2, 100,000 kept alive | 48% | 21% |
| 5 appends, 64 kept | 22% | 10% |
| 5 appends, 100,000 kept | 42% | 24% |
| `for c in s`, ja | 16% | 16% |
| `ord(s[i])`, ja | 2% | 2% |

## 3. Causes and fixes, the largest first

Measured trials were made in a copy of the tree with the one line changed; "estimate" has no trial.

1. **Past ascii, every index walks up to 63 characters.** 5 to 26 times ascii's time at 1000 characters.
   - `index_step` 64 to 16 (measured): in order 38 to 23, compared 26.5 to 12, random 46 to 31, slice 87 to
     57. The table takes 4 bytes per 16 characters, not per 64, and would start at 32.
   - A slice finds its end by walking on from its start where the two are near (estimate: a third to a half
     of a ja slice's time beyond ascii's).
   - A cursor for loops over `range(len(s))`, or the last (index, byte) kept: in order near ascii's time
     (estimate). A larger change; do the step first.
2. **VM lists are two objects.** 3 to 5 times the C++ times for literals of 1 to 8, of which dispatch is a part too.
   - `NEWLIST` and the natives that know the length use `with_room`. In the C++ build, turning it off costs
     5 to 8 ns a literal of 1 to 8 and one more object, so about that is to gain (estimate for the VM);
     bytes of a literal of 1: 88 to 48.
3. **`[]` then `append` allocates the items apart** (C++ and VM).
   - `to_fill` for every list type (measured, C++): 1 to 4 appends 16..22 ns to 8..11 ns and 88 to 72 bytes;
     5 to 8 appends 36..42 to 27..30 and 168 to 152. A list that stays empty: 40 to 72 bytes, 5.8 to 7.1 ns.
4. **`for c in s` builds a list of the characters first** (`str::chars()`).
   - Walk the text with a byte offset instead: no list, O(1) memory, and ascii near the compared loop's 1 ns
     from 5 (estimate). A str never changes, so nothing is seen to differ.
5. **`ord(s[i])` makes a str.** The compiler reads the code point alone only for a comparison
   (`code_of_index`, `lower/lexpr.ml`).
   - The same for `ord`. The compared loop shows the gain: ascii 3.7 to about 1; ja about 11 ns and 28 bytes
     a character less (estimate).

Not worth changing: `len`, ascii indexing, compiled tuples. Unexplained: a VM tuple of 5 or more takes 18 ns
where 4 take 7.

## 4. What was built

ns per operation, before → after; strs of 1000 characters.

| operation | C++ | VM |
|---|---|---|
| `ord(s[i])` in order, ja / ascii | 37.9 → 12.6 / 3.7 → 1.1 | 34.7 → 26.5 / 10.7 → 10.7 |
| `ord(s[i])` random, ja / ascii | 46.4 → 13.8 / 5.5 → 2.2 | 43.7 → 35.0 / 11.4 → 11.3 |
| `s[i] == "a"`, ja | 26.4 → 12.0 | 32.3 → 24.0 |
| `for c in s`, ja / ascii | 15.2 → 13.0 / 5.0 → 1.9 | unchanged |
| `s[i:i+8]`, ja | 86.8 → 45.9 | 69.2 → 48.9 |
| list literal of 1 / 5 / 8 | unchanged | 26 → 19 / 56 → 35 / 75 → 44 |
| `[]` and 1 / 4 / 8 appends | 17 → 8 / 22 → 10 / 42 → 32 | 28 → 16 / 31 → 24 / 56 → 47 |
| `[]` left empty, or a literal `[]` | 6 → 7 | 12 → 15 |

Memory:

- A str past ascii: the offsets are 4 bytes per 16 characters, from 32. A str of 1000 of 2 and 3 bytes takes
  2776 bytes for 2588 (7% more); of 64, 204 for 185. A board keeps 64.
- `for c in s` makes no list (26 bytes a character before), and `ord(s[i])` no str (28 bytes).
- A list from `[]`: 1 to 4 appends 88 → 72 bytes in one object, 5 to 8 168 → 152. **One that stays empty: 40 → 72
  bytes**, which a program with many empty lists (a field `[]` of many objects) pays. Items past 16 bytes
  get no room.
- A VM list literal of 1 to 8 items is one object (88 bytes for 1 item → 48).

Not done: `ord(s[i])` and `for c in s` on the VM, which has no instruction that reads a code point, and whose
`for` walks a list; a generator's `for c in s`, which keeps the list; a cursor for `s[i]` in a loop.
