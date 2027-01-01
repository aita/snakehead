# Span: views that are written through, and mmap

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). `memoryview` of a `bytes`, a `bytearray` and an `mmap` is built (sections 3 and 4); the rest is proposed.
It joins three plans: the writable `memoryview` with slices and `cast`, `Span[T]` of [records.md](records.md) (section 9), and `mmap`. [memoryview.md](memoryview.md) is the read-only view of a `bytes`; this
note widens it and takes back its section 1's "A bytearray: not now".

**Goal.** A linker, a codec or a renderer reads and writes files and arrays in place: no copy, no allocation
for a part, one test for an access, none where it is proven, and nothing between the program and C++'s vectorised loop.

## 1. The rules

- **R1. Two types.** `memoryview` is CPython's: an object, with `release()`, which every name of it sees. `Span[T]` is a value of
  three words with an element type that the program names, a fixed-width number or a record. It is the one for a hot loop.
- **R2. A view of a `bytearray` follows the bytearray** (section 3). A view of a `bytes` or a mapping has a place
  and a length that never change.
- **R3. A view can never read memory that is gone**: it keeps what it looks into alive, and tests each index against the length of now.
- **R4. A `Span` is never an allocation** as a local, a parameter, a result, a field or an element. A `memoryview` is an object of about 60 bytes,
  a slice too, unless it does not leave the function.
- **R5. Whether it can be written**: `Span[T]`, and `ReadSpan[T]` (section 7), where a store is a compile error. A `memoryview`'s type does not
  say it: a store through a read-only one is CPython's `TypeError`.

## 2. What a program writes

```python
import mmap, os
from snakehead.records import Record, Span
from snakehead.types import u8, u16, u32, u64

class Sym(Record, pack=1):                      # pack=1: may lie at any address
    name: u32; info: u8; other: u8; shndx: u16; value: u64; size: u64

with open(path, "rb") as f:
    m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
data = memoryview(m)
syms = Span[Sym].over(data[off : off + size])   # no copy; ValueError where the size is no multiple of 24
for s in syms:
    if s.shndx != 0: ...

out = memoryview(mmap.mmap(fd, total))
out[at : at + len(part)] = part                 # memmove
words = out[a:b].cast("I")                      # CPython's; b - a a multiple of 4
words[3] += 1
```

| | |
|---|---|
| `memoryview(x)` | of a `bytes`, `bytearray`, `memoryview` (built); of an `array.array`, whose typecode is the format, and an `mmap` |
| `v[i]`, `v[i] = n`, `v[a:b]`, `v[a:b] = w`, `len`, `for`, `==`, `tobytes`, `tolist`, `hex`, `index`, `count` | CPython 3.14's results and errors; a slice with a step is refused |
| `v.cast("I")`, any constant native format of one item, and back to `"B"` (one of the two is `"B"`) | the format is part of the type. CPython's cast asks for no alignment, nor does this |
| `v.release()`, `with memoryview(x) as v:` | the view ends: later uses raise CPython's `ValueError` |
| `Span[T].over(v)`, `Span.of(array)` | the elements as `T`; `s.bytes()` the bytes under it |
| `s.split_at(i)`, `s.chunks(n)` | parts that do not overlap, which `parallel.for_each` may write (performance.md, section 7) |

`struct.unpack_from`, `pack_into`, `int.from_bytes`, `f.readinto`, `f.write`, `sock.send` and `ffi.from_buffer` take a view too. The first
three are one load or store already for a `bytes`; over a view the store needs no lock.

## 3. memoryview as it is built, and a bytearray that is resized

`stdlib/snakehead_memoryview.py`, a class that a module gets when it names `memoryview`, as it gets `slice`. The checker writes `v[i]`,
`v[a:b]` and their stores as calls of its methods, and gives the runtime `v`'s bytes where a bytes-like object is taken (`b"".find(v)`,
`ba += v`, `int.from_bytes(v)`); for a view of a bytearray that is a copy. One byte is read or stored by an inline function
(`snakehead::views`). The register VM runs the same class. Written in Snakehead alone, without that function, a read took 5.1 ns.

| ns, release, clang, x86-64 | |
|---|---|
| `v[i]` in a loop, of a `bytes`; of a `bytearray` | 2.4; 2.7 |
| `v[i] = n` (`ba[i] = n`: 1.2) | 3.3 |
| `v.cast("I")[i]`; stored | 4.4; 9 |
| `struct.unpack_from("<I", v, i)` of a view of a `bytes` (of the `bytes`: 0.9); of a `bytearray` | 7.2; 34 |
| `struct.pack_into("<I", v, i, n)` (into the `bytearray`: 1.2) | 6.5 |
| a slice of 8 bytes and one item of it | 33 |
| `a[i]` of an `array.array("B")` | 2.4 |
| `b[i]` of a `bytes`, proven to be inside | 0.15 |

**A bytearray resized while a view of it lives.** CPython counts the views, raises `BufferError`, and allows it at once when the last
view goes. A collector does not know that moment. The choices were:

| | A program that is right under CPython | One that resizes under a view |
|---|---|---|
| hold the bytearray until the collector finds no view (what `ffi.from_buffer` does) | **may raise `BufferError`** | raises |
| the view keeps the old block | runs | what is written through the view is lost, with no error |
| before a resize, collect and look for views | runs | raises; each view is recorded, and a resize may cost a collection |
| **the view follows the bytearray** (built) | runs | runs: the view shows the bytearray as it is |

The last was PyPy 7.3.16's way too: a view of the whole grows and shrinks with its bytearray; a part keeps its place and ends where the bytearray
ends; an index past that is `IndexError`. Nothing written is lost, and development and release builds do the same. `tests/expect/memoryview/shorter.py`.

**Looked at again and kept** (2026-12-25). PyPy 8.1.1 raises `BufferError` by a count of the views, without a collection: a view that was
dropped but not yet collected makes it raise too, in each of 10,000 rounds of a program that CPython runs. To collect first is right, but costs a
collection for each resize after a view that was dropped without `release()`: 0.24 µs become 1.45 ms with 100,000 live objects, 18.5 ms with 1,000,000.
A release at the last use, found by the compiler, would take most of that away; slices are made by a method and live on the heap, so it is no small step.

**A `Span` of a bytearray** has to answer the same question, and its three words would be stale. Open (section 7).

## 4. mmap

**Built** ([stdlib.md](../stdlib.md)), `stdlib/mmap.py` over the C functions of the system layer. A view of a mapping holds the address of its bytes, and an
`Export`, which all views made from one `memoryview(m)` share and the system layer counts.

- **`close()` with views alive**: `BufferError`, as CPython's, exactly. Released views are counted. If others are left, `close()` collects, with all
  threads stopped, and the collector's finalizer takes the exports that no view reaches. PyPy closes, and its views are empty then; here another thread
  may be reading at that moment, with no lock, and unmapped memory would end the program.
- **`release()` while another thread reads**: that read gives the byte or raises CPython's `ValueError`, and costs nothing for it. `release()`
  takes a view's bytes from sight by its end alone, so the fields that a read sees always name a place of the view. There is no safe point between
  a read's test and its load; so `close()`, once no view is left, waits until each other thread was at a safe point or in a wait
  (`threading::wait_for_readers`), and unmaps then. A program with one thread does not wait, nor does the `close()` of a map that never had a view. A thread that
  comes to no safe point for long (one long operation; in an `interrupt-checks = false` program, which has no polls, also a loop that neither allocates nor waits)
  makes `close()` wait as long. Ctrl+C ends the wait with `KeyboardInterrupt`: the map is closed then, and its memory goes with a further `close()`
  or with the object. (A shipping program gets no `KeyboardInterrupt`, SPEC.md 4.6.) What copies many bytes holds the mapping by a count.
  A released view keeps its `bytes` or `bytearray` until it is collected itself.
- **Speed**: 100 MB are mapped in 0.02 ms, where `read()` takes 29 ms. An item of a view costs what one of a `bytes` does (section 3).
- **A file that becomes shorter** ends the program with SIGBUS on access, as it does CPython's.

## 5. Checks, loops and threads

- (Of `Span`; a `memoryview` is section 3's.) An index is tested as a `list`'s is: `0 <= i < length`, negative ones from the end. The relations' rules for `len(b)` of a `bytes` hold unchanged, and more often, as
  no call can change a span's length. `@unsafe.unchecked` drops the test (performance.md, section 5).
- **A store**: `v[i] = n` tests the range of the item (CPython's `ValueError`) unless `n` is proven to fit; a `Span[u8]` takes a `u8` and tests nothing.
- **Overlap.** C++ must not be told that two views are apart. clang tests it once before a vectorised loop, which is cheap; the kernels of
  performance.md, section 8, promise it.
- **Threads: no lock, in either mode**, for a `Span` whose memory cannot move. A `memoryview` of a bytearray does what `ba[i]` does. An
  aligned element of up to 8 bytes is read and written whole on the targets with threads. A race on elements gives old or new numbers and never damages memory, since no
  element is a reference. This is a new entry for SPEC.md 5.3 T7: views are outside its promise of one order for all operations.

## 6. Records

- `Array[T]` owns, `Span[T]` borrows. `ps[a:b]` of an `Array` is a `Span`, where records.md, section 2, has it an `Array` over the same elements: only
  an `Array` then has the promise that it is the whole.
- `s[i]` of a mutable record is records.md's two-word view: the owner is the span's block. A frozen record is read as a value.
- **Alignment.** `Span[T].over(v)` tests the address against the record's alignment once, `ValueError` if it is off. A `pack=1` record has alignment 1, and is as fast on x86-64 and
  ARM64. An ELF file's tables in an archive are aligned to 2, so a linker needs `pack=1`.
- **Records over a bytearray** (records.md, section 10, question 4) wait for section 7, question 2.

## 7. Steps, and what is open

| | Step | Done when |
|---|---|---|
| 1 | `memoryview` of `bytes` and `bytearray`, format `"B"`: read, write, slice, copy; the VM too | **built** |
| 2 | `cast` to ints, `struct` and files over views (files copy the bytes once): **built**. Then `array.array` | patching words in place is as fast as reading them (1.3 ns now, for the lock) |
| 3 | `mmap` | **built**; `readelf -s` in Snakehead that reads a 100 MB file without copying it is to be written |
| 4 | `Span[T]` of numbers, the support package's `Span` over `memoryview` | mypy `--strict`, the same results under CPython |
| 5 | `Span` of records | with the records |

Decided: a resize under a live view (section 3) and `mmap.close()` (section 4).

Open:

1. **How a read-only span is written.** Proposed: `ReadSpan[T]`, of which `Span[T]` is a subtype. `Span[Final[T]]` is no valid type for mypy.
2. **A `Span` of a bytearray.** Proposed: none is made directly. A program that wants fixed memory to write takes an anonymous `mmap` or an `Array`;
   both have a place that never changes.
