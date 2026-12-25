# utf8_view: a str read as its UTF-8 bytes

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (checked 2026-12-25). Nothing of the type is built; `json` has the one operation of section 7.

The question: a type that reads a `str` as its UTF-8 without a copy, so that scanners
(`re`'s engine, `json`'s) can be written in Python and run as fast as C++. [memoryview.md](memoryview.md) has the first
trial, with `re`; this note takes its place for `str`, and leaves it CPython's `memoryview` of a `bytes`.

**Recommendation: not now.** What a scanner gains most from is one operation, the `str` between two places,
and the standard library has that without a new type (section 7). Build the type when a program outside the
standard library needs it, or when contracts can prove its reads; then as described here.

## 1. What it would be

```python
from snakehead import Utf8, i64, utf8_view

u: Utf8 = utf8_view(s)
```

| | |
|---|---|
| `len(u)` | bytes; constant time |
| `u[i]` | an `int` 0 to 255. Negative `i` as in a `bytes`; `IndexError` outside |
| `for c in u`, `c in u` | the bytes |
| `u.find(part, start, end)`, `rfind`, `startswith(part, start)` | `part` a byte (an `int`) or a `bytes`; a place, or -1 |
| **`u.text(a, b)`** | the `str` of the bytes from `a` to `b`. Both must start a character (or be the end), else `ValueError` |
| `u[a:b]` | a `bytes`, a copy |
| `u.offset(k)`, `u.index(a)` | the byte where character `k` starts; how many characters start before byte `a` |
| `u.source` | the `str` |

**`text()` is the reason for a type of its own.** The bytes are known to be valid, so it tests two bytes and copies. With
`bytes`, or CPython's `memoryview`, the part is decoded and checked whole again.

**Places are bytes.** A scanner keeps byte places and asks for characters only where a program sees them (an error's position,
`Match.start()`). `offset` and `index` use the table that a `str` beyond ASCII has already, an offset for every 64
characters: at most 63 steps after a look-up, and none for ASCII.

**A view has no parts without a copy.** `re` and `json` both hold the whole text and two places, and never a smaller view.
Leaving it out is what makes the value one word.

## 2. The value, and what keeps the str alive

**The value is the reference to the `str`**, with another type to the compiler. There is no object, no offset and no
length beside it.

- **Alive:** wherever the view is, in a frame, a field, a list, a closure, the collector sees an ordinary reference to a
  `str` and keeps, marks or moves it as one. Nothing new for the shadow stack, a moving collector or threads: a
  `str` never changes, and one word is never torn. (memoryview.md's three words could be.)
- **The forms of a str:** there is one. The text follows the header in the same object, whole; there are no ropes, and a
  slice is a copy. Literals and one-character strs lie outside the heap in the same form, and an empty `str` may
  have no object, which reads as length 0. If a rope is ever added, `utf8_view` is where it becomes flat.
- **Surrogates:** a `str` may hold one (`chr(0xD800)`), in the three-byte form `ED A0 80`. The view shows those bytes, and
  `text()` gives the character back.

## 3. Under CPython, and mypy

`cpython-compat` has `class Utf8(bytes)`, made by `s.encode("utf-8", "surrogatepass")`, once for a view, with the methods
above. As a subclass of `bytes` its `u[i]` costs what that of a `bytes` does (24 ns in a loop, measured; 43 ns for a class that
wraps one). `utf8_view` of one `str` twice encodes twice. For mypy `Utf8` is a final class that is no `bytes`, so that a program
does not pass one where a `bytes` is expected, which the compiled code would refuse.

## 4. What can be proven

The relations of 0.3 ([relations.md](relations.md)) know these things of a `bytes`, and would of a view:

- A byte read is 0 to 255, so `table[u[i]]` of a table of 256 needs no check.
- The length never changes, so a fact about it outlives calls, `yield` and other threads.
- `u[i]` loses its check where the function itself shows `0 <= i < len(u)`: in a scan after a test of its two ends.

They do not prove a place that came from a field, a call or a saved frame, which most of the places of `re`'s engine are
(memoryview.md, section 3), nor that the bytes after a first one are there, which is valid UTF-8 and no
inequality. Contracts would help with the first.

## 5. The VM, its JIT, and boards

- **The VM** holds the `str`'s word in a register: no allocation. Today `b[i]` of a `bytes` is a call of a native, about 130
  machine instructions with the index made an `int`; a list's item has an opcode. A view worth having needs one too, `UGET d, u, i`.
- **The JIT** (an experiment) needs a stencil for it: a load of the size, a comparison, a load of the byte, and leaving to the
  interpreter outside the range.
- **Boards:** nothing for a program that does not use it. What one gains is RAM: `encode()` holds a second copy of the text, which
  counts for a document of 20 KB where there are 264 KB in all.

## 6. What it would change: measured

**`json`** (0.2's scanner) calls `text.encode()` once and walks the bytes. Its C++ was changed by hand to do what the view would.
`loads()` of 20,000 small objects or lists, `--release`, clang 18; instructions (of 2,000 of them) against
the scanner as it was before step 1 of section 8, and the time of the best of five runs with other work on the machine:

| | ASCII objects | Japanese objects | lists of ints |
|---|---|---|---|
| `text()` in place of slice and decode | 0% | **-44%** | 0% |
| and no check on any `u[i]` (the most that proofs can give) | -10% | -50% | -19% |
| the reads as before, places as `i64` in place of `int` | -6% | -4% | -13% |
| all three | -22% | -58% | -48% |
| time, ms: before | 57 | 88 | 25 |
| time, ms: with `text()` | 54 | 60 | 24 |
| time, ms: all three | 54 | 56 | 26 |
| time, ms: CPython (its scanner is C) | 24 | 32 | 16 |

- `text()` is nearly all of what shows in the time. The other two save instructions, but not time beyond the spread of the runs.
- What is left to CPython is not in reading bytes: ASCII objects take over twice its time with every check gone. An object of 142
  characters takes 24,900 instructions, CPython's scanner 13,200. Of ours the scanner's own code is 43%, allocation and
  the collector 28%, dicts and the memo of keys (CPython has the same one) 12%, making strs 10%, floats 4%. Making the
  scanner's code cheaper hardly showed in the time; an allocation less for each string did: a list made only at the first
  escape gave 55 to 46 ms with 1% fewer instructions. So most of what is left is allocation, which a view does not change.
- The copy that `encode()` makes hardly shows as time; it doubles the memory of the document while it is scanned.

**`re`** reads the `str` in place already, by C++ helpers without checks, and has `text()` as one of them (`part_of`). Its readers
written in Snakehead cost 3% (clang) and 6% (gcc) more instructions without checks, 15% and 20% with them (memoryview.md, section
7). So it would gain nothing in speed. It would lose some 60 lines of C++ and be checked where it is not now.

## 7. What else was considered

| | |
|---|---|
| **The one operation alone**, for the standard library: `re`'s `part_of(s, a, b)` given to `json` | built: the -44% above, for a few lines. `json` keeps its `encode()` |
| CPython's `memoryview` | no `find`; parts have to be decoded again; three words. Right for a `bytes`, and for programs that want CPython's own type |
| `s.encode()` sharing the `str`'s storage | no copy and no new type, but a `bytes` has its bytes behind its own header, so every `bytes` would need a second form, and each of its reads a test. Parts are decoded again as before |
| Fusing `b[a:b].decode()` in the compiler | saves the copy between, not the check. The operation stays hidden in a pattern |
| PyPy's way | its `str` is UTF-8 too, and RPython code reads the bytes below the language, with unchecked reads: what `re.hpp` does here. A program cannot do it |

## 8. Recommendation

1. **For 0.3, done** (`stdlib/json/_scan.py`: 49% fewer instructions for Japanese text, 9% for ASCII): give `json` the operation `re` has, and take out the allocations its scanner does not need. No new type, no
   new word of the language.
2. **The type: not in 0.3.** Its one use today would be the standard library, which does not need it. Its reads would be checked,
   and the proofs reach few of them.
3. **Build it when** a program outside the standard library scans text and `encode()` shows in its time or memory, or when
   contracts prove the reads of `re`'s engine, which could then leave C++. In the form of sections 1 and 2: one word,
   no parts, `text()`.
