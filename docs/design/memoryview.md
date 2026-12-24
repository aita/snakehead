# memoryview: reading text and bytes without a copy

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Proposed, for Snakehead 0.3; nothing is built.** `memoryview` is refused today
([builtins.md](../builtins.md), "Left out"). This note proposes a read-only one, and a function that gives the
UTF-8 of a `str` as one, so that code which reads characters (the engine of `re`, later `str` methods, `int()`
of a text, `json`) can be written in Snakehead. Section 7 has a trial with the engine's loops.

**Writing through a view, a `bytearray`'s, `cast` and `mmap`: [span.md](span.md)**, which also changes what a view owns.

For a `str`, [utf8-view.md](utf8-view.md) takes the place of this note: a type of its own, one word instead of three.

**In short.** The type is worth having for library code. The engine of `re` should keep its few readers in C++
for now: the trial missed its limit of 3% more instructions (without any bounds check +2.7% with clang, +6.0%
with gcc; with checks +15% and +20%), and the proofs of 0.3 remove few of those checks.

## 1. What a program writes

```python
from snakehead import utf8_view

v = utf8_view(s)       # the UTF-8 of a str;  under CPython memoryview(s.encode())
w = memoryview(b)      # of a bytes; CPython's own
```

The name says what is seen and that it is a view; a method of `str` would be one CPython does not have. `s`
stays one object, and nothing is copied. The view is CPython's `memoryview` of format `"B"`, one dimension,
read-only:

| Works, as in CPython 3.14 | |
|---|---|
| `v[i]` | an `int` 0 to 255; negative indexes; `IndexError("index out of bounds on dimension 1")` |
| `v[a:b]` | a view, no copy |
| `len(v)`, `bool(v)`, `for c in v`, `c in v` of an `int` | `in` compares items, so `bytes in v`, always `False` in CPython, is refused |
| `v == w`, `v == b` | by content, also with a `bytes` |
| `hash(v)` | that of the `bytes` of the same content |
| `bytes(v)`, `v.tobytes()`, `v.tolist()`, `v.hex()` | copies |
| `str(v, "utf-8")` | a checked copy |
| `v.index(c)`, `v.count(c)` | CPython 3.14's |
| `v.nbytes`, `itemsize`, `format`, `ndim`, `readonly` | constants, and the length |

**Refused when compiling**, each with an error that says so: a step in a slice, `cast()`, `release()` and `with`,
`shape` and `strides`, a store. And `obj`: for `utf8_view(s)` CPython's twin gives a `bytes`, which does not
exist here.

**A bytearray: not now.** CPython counts the views of a bytearray and raises `BufferError` when it is resized
while one exists; the count goes down when a view dies, at once by its reference count. A collector does not know
that moment, so a program that is right under CPython would raise here. A form that can be right is
`with memoryview(ba) as v:`, where the program names the end. It belongs to the step that lends storage to
snakehead.ffi (`from_buffer`); `ffi.buffer` stays the type it is until then.

## 2. The value

```
owner    the str's or bytes' object (traced)
offset   bytes from the object's start
length   bytes
```

- **A value struct**, three words, never an allocation: a local, a parameter, a field, a list's element. As a
  union's member or an `Any` it is boxed, as other value structs are.
- **An offset, not a pointer.** A raw pointer into an object would keep nothing alive and would be wrong after a
  collector moved the object. The owner is an ordinary reference, which the collector traces and updates; the address
  is made anew at each read. The engine holds its text this way already ([re.md](re.md), section 3).
- **One type for both.** The offset includes the object's header, which differs between `str` and `bytes`,
  so a read is the same code for either, and an engine is compiled once.
- **What the owner is.** A `str` and a `bytes` never change, so no check of the length can go stale. An empty
  `str` may have no object: its view has length 0 and reads nothing.
- **Escapes.** A view holds its owner: the escape analysis must follow a view (and a slice of it) to the owner as it
  follows a field.
- **Threads.** The bytes are immutable and need no lock. The view itself is three words: in a field another thread
  stores to, it must be read and stored whole, which SPEC.md 5.3 T7 asks of every field. Under `--threads=racy` a torn
  view could read outside its owner. That is T2's rule for any value of several words, and no new one.

## 3. Bounds checks

The index is an `i64`. **`v[i]` counts from the end where `i` is negative**, so the check is: add the length where
`i < 0`, then one unsigned comparison.

The relations of 0.3 (`docs/design/relations.md`, on their branch until it is merged) remove a check where `0 <= i` and `i < len(v)` follow from the facts of the same function. They know
`bytes` already, so its loops were tried with a `bytes` in place of the view:

| Loop | Read | Proven |
|---|---|---|
| `while at < end and b[at] ...`, `at` and `end` parameters or a field | the byte | no |
| the same after `if at < 0 or end > len(b): raise` | the byte | **yes** |
| the same, decoding | the first byte of each character | **yes** |
| | its continuation bytes | no |
| `table[c]`, `c` a byte read, `len(table) == 256` known | the table | no; yes after `0 <= c <= 255` is tested |
| `after(v, at)`, `code_at(v, at)` as functions of their own | all | no: `at` is a parameter |

In the engine (`stdlib/re/_engine.py`, 1,654 lines) the places that read a character are:

| Reader | Places | What a proof would need |
|---|---|---|
| `_load`, one byte | 16 | 8 come after a test against the end in the same function. The other 8 take a place from a parameter, a call's result or a group's mark |
| `_after`, the next character | 13 | the same, of its one byte |
| `_code_at`, a character's code | 8 | the first byte the same; bytes 2 to 4 need that the text is valid UTF-8 |
| `_before`, the character before | 3 | that a first byte comes before the place: valid UTF-8 again |

**As the engine is written, none of them is proven**: the end is a field (`st.end`), and nothing in a function says
`st.end <= len(text)` or `0 <= ptr`. What would help, in order of use:

1. **Contracts** ([contracts.md](contracts.md)): `inv: 0 <= self.begin and self.end <= len(self.text)` of the state, and a
   `pre:` on the helpers. Then the 8 reads after a test need only the lower bound of a place that is itself read from
   a field or a saved frame, which is one more invariant.
2. **A small rule**: a byte read from a `bytes` or a view is 0 to 255. The relations have no such fact today; with
   it the tables' reads are proven where the table's length is known.
3. **Valid UTF-8 is no inequality.** No proof of this kind reaches the continuation bytes. They keep their checks, or
   decoding stays in the runtime.

## 4. What stays in C++

| Now in `re.hpp` | With the view |
|---|---|
| the search for a byte (`memchr`), from the left and the right | `v.index(c, a, b)` raises where there is none, and the exception costs more than the search: a function of `snakehead` that gives -1, or the C++ one |
| the search for a part (`find_part`) | CPython's `memoryview` has none, and `b.find(v)` searches a `bytes`: C++ |
| comparing two ranges | `v[a:b] == v[c:d]`: a method of the view, `memcmp` inside |
| Unicode tables: categories, one-character cases | C++, as for `str` |
| code point index to byte offset and back | C++: the str's index is the runtime's |
| decoding one character | C++, by section 3 (3) |

## 5. Building a str

Reading is half of what such code does. `replace`, `join` or an escaper also need a **writer**: something that takes
ranges of a view and single characters and gives a `str` without a copy at its end or a second check that the UTF-8 is
valid. Only the need is named here. Until then `str(v[a:b], "utf-8")` copies and checks.

## 6. The register VM and boards

- A view is an object there, as every value struct is: one allocation for `utf8_view(s)` and one for each slice.
  A loop that indexes one view allocates nothing.
- **Reading** (instructions of the desktop VM for one pass, more than the empty loop's):

  | | |
  |---|---|
  | `b[int(i)]` of a `bytes` | 128 |
  | `_load`, a C++ helper | 229 |
  | `_after`, a C++ helper | 241 |
  | `_after` written in Snakehead over `b[i]` | 613 |

  So one byte is cheaper as an instruction of the VM than as a call of a helper, and a character's step is
  2.5 times as dear once written in Snakehead. The VM keeps its checks.
- **A board** pays for the class and its methods in flash only where a program uses them, and for the bytecode of
  whatever moves out of C++. For the engine it would be slower and not clearly smaller; neither size was measured.

## 7. The trial

`_code_at`, `_after`, `_before`, `_span` and `_skip` of the engine written in Snakehead over one read of a
byte, against the inline C++ of `re.hpp`. Ten patterns (words, an address, a date, alternatives, `(?i)`, a quoted
string, `\b\w{5}\b`, a lookbehind, a tokenizer, spaces), each over an ASCII text and one with Japanese; `finditer`,
`--release`, x86-64; instructions counted by callgrind, 20 cases a row:

| | clang 18, mean | range | within 3% | gcc 13, mean | range | within 3% |
|---|---|---|---|---|---|---|
| no check at all | +2.7% | -0.4 to +9.4 | 11 of 20 | +6.0% | 0 to +14.8 | 7 of 20 |
| each read checked | +15.4% | 0 to +36.7 | 1 of 20 | +20.2% | 0 to +35.5 | 1 of 20 |

The checked row is an upper bound of a good implementation: the size is loaded from the object at each read, where a
view in a local has it in a register. It is also far below what `b[i]` of a `bytes` costs today. In a plain loop
an index that keeps its check takes 24 to 33 instructions more than one that is proven:

| Instructions a pass (the text's making taken off) | clang, checked | proven | gcc, checked | proven |
|---|---|---|---|---|
| `while at < end and b[at] == byte` | 40 | 13 | 39 | 15 |
| a table's test of each byte (the table's own check stays in both) | 56 | 29 | 55 | 27 |
| a step over a 3-byte character | 52 | 26 | 52 | 26 |
| a 3-byte character decoded (2 of its 3 checks stay) | 133 | 100 | 113 | 86 |

**The condition** was no more than about 3% on these patterns. It holds for clang's mean with no check at all, and not
for gcc, nor for either with checks. **So: the engine's readers stay in C++.** To look at it again:

1. the view is built, its check one comparison with a length in a register, and raising out of line;
2. contracts prove the reads after a test;
3. decoding a character stays a helper of the runtime, whatever is decided of the rest.

## 8. The two slow cases of `re`: what was fixed cost

When this was written two uses were slower than CPython's: `match()` once for each short line (1.5 times its time) and
`(?<=\()\w+` (1.29). A view would have changed neither, and both are repaired in the engine: 0.88 and 0.84 (of a text
with Japanese; 0.63 in ASCII). Instructions a call, `--release`, clang, on a line of 55 ASCII characters:

| | before | now |
|---|---|---|
| `(\w+) (\w+)`, `match()` | 2,093 | 1,697 |
| the same and `m.group()` | 2,333 | 1,946 |
| a `match()` that finds nothing | 782 | 734 |
| `\w+`, `match()` | 1,232 | 1,182 |
| `(?<=\()\w+`, `search()` | 5,700 | 3,955 |

- **A short match**: of the 2,093, 808 were the matching. The rest was the `Match` and its list of marks (559), the state
  taken up again (335) and given back (about 125), and the caller's loop with the collector's steps. Now the marks of up to
  two groups are fields of the `Match`, and no list is made. Taking up the state and giving it back stay about as
  they were: the `try` around the list's `pop()`, for other threads, is the larger part of it, and a dict's `pop()` with a
  default, which needs none, costs as much.
- **The lookbehind** made a context at each of the 16 letters before the match. An assertion about one character
  or a text is now tested in place, and before the matcher is entered where the pattern starts with it.

## 9. Questions

1. The name `utf8_view`, in the module `snakehead`.
2. A `bytearray`'s view only with the ffi step, and only in a `with` (section 1).
3. Whether to build the type in 0.3 with no user in the standard library yet. Proposed: yes if a library planned for 0.3
   (`json`'s reader, `tomllib`) is to be written over it, else after the contracts.
