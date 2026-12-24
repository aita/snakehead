# Span: views that are written through, and mmap

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Proposed, for Snakehead 0.4; nothing is built.** It joins three plans: the writable `memoryview` with slices and `cast`,
`Span[T]` of [records.md](records.md) (section 9), and `mmap`. [memoryview.md](memoryview.md) is the read-only view of a `bytes`; this
note widens it and takes back its section 1's "A bytearray: not now".

**Goal.** A linker, a codec or a renderer reads and writes files and arrays in place: no copy, no allocation
for a part, one test for an access, none where it is proven, and nothing between the program and C++'s vectorised loop.

## 1. The rules

- **R1. One value, two names.** `memoryview` is CPython's, of bytes or numbers. `Span[T]` is the same value with an element type
  that the program names: a fixed-width number or a record. `memoryview(b).cast("I")` and `Span[u32]` compile to the same code.
- **R2. A view owns the block it looks into**, not the object it was made from. What it reads can never be freed or
  moved away, whatever happens to that object.
- **R3. Its place and length never change**, so a test of an index is one comparison with a value in a register.
- **R4. A view is never an allocation** as a local, a parameter, a result, a field or an element.
- **R5. Whether it can be written is part of its type**: `Span[T]`, and `ReadSpan[T]` (section 7). A store through a read-only
  one is a compile error. Of a `memoryview`, whose type does not say it, the store is CPython's `TypeError`, and a compile error where
  the source is known to be a `bytes`.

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
| `memoryview(x)` | of a `bytes`, `bytearray`, `array.array`, `mmap`, `memoryview`; of an `array` its typecode is the format |
| `v[i]`, `v[i] = n`, `v[a:b]`, `v[a:b] = w`, `len`, `for`, `==`, `tobytes`, `tolist`, `hex`, `index`, `count` | CPython 3.14's results and errors; a slice with a step is refused |
| `v.cast("I")`, any constant native format of one item, and back to `"B"` (one of the two is `"B"`) | the format is part of the type. CPython's cast asks for no alignment, nor does this |
| `v.release()`, `with memoryview(x) as v:` | the view ends: later uses raise CPython's `ValueError` |
| `Span[T].over(v)`, `Span.of(array)` | the elements as `T`; `s.bytes()` the bytes under it |
| `s.split_at(i)`, `s.chunks(n)` | parts that do not overlap, which `parallel.for_each` may write (performance.md, section 7) |

`struct.unpack_from`, `pack_into`, `int.from_bytes`, `f.readinto`, `f.write`, `sock.send` and `ffi.from_buffer` take a view too. The first
three are one load or store already for a `bytes`; over a view the store needs no lock.

## 3. The value

```
block     the heap block, or the mapping's object   (traced)
address   of the first element
length    in elements
```

Three words. The format of a `memoryview` whose type does not say it (one in a `list[memoryview]` of mixed kinds) is refused:
a program keeps views of one format in one variable. `Any` boxes a view with its format.

**Why the block and not the object.** The bytes of a `bytearray` are a block of their own in the collector's heap. When the
bytearray grows, a new block is made and the old one is left to the collector: nothing frees it at once. So a view that holds the
block may keep its address in a register across any call, with no count of views and no test of whether the bytearray changed.

**What differs from CPython.** CPython raises `BufferError` when a bytearray is resized while a view of it lives, and allows it at once when the last
view goes. The collector does not know that moment. There are three ways:

| | A program that is right under CPython | One that resizes under a view |
|---|---|---|
| hold the bytearray until the collector finds no view (what `ffi.from_buffer` does) | **may raise `BufferError`** | raises |
| test the bytearray at each access | runs | raises later, elsewhere |
| **R2** (proposed) | runs | no error: the view stays valid, and shows the bytearray's bytes until that takes a new block |

Only R2 never breaks a right program and costs nothing. A resize where the compiler sees a live view of the same local is a compile-time
warning (`cpython-may-diff`). `ffi.from_buffer` stays as it is: C may keep the address.

## 4. mmap

The module of CPython, on Linux, macOS and Windows: `mmap(fileno, length, access=, offset=, flags=, prot=)`, `-1` for anonymous memory, `len`, index, slice, `find`,
`read` and `seek`, `flush`, `madvise`, `close`, `with`. Written over `snakehead.ffi` in `stdlib/`, as `os` is.

- **`close()` with views alive**: CPython raises `BufferError`. By R2's reason this cannot be told exactly. Here `close()` ends the `mmap`
  object's use, and the memory is unmapped then only if no view was ever made of it, else when the collector finds the mapping unreachable. No view
  can point at memory that is gone. `flush()` is what puts bytes in the file at a moment; it is not affected.
- **A file that becomes shorter** ends the program with SIGBUS on access, as it does CPython's.
- **Addresses** outside the heap: the collector traces the mapping's object and never looks inside.

## 5. Checks, loops and threads

- An index is tested as a `list`'s is: `0 <= i < length`, negative ones from the end. The relations' rules for `len(b)` of a `bytes` hold unchanged, and more often, as
  no call can change a view's length (R3). `@unsafe.unchecked` drops the test (performance.md, section 5).
- **A store**: `v[i] = n` tests the range of the item (CPython's `ValueError`) unless `n` is proven to fit; a `Span[u8]` takes a `u8` and tests nothing.
- **Overlap.** C++ must not be told that two views are apart. clang tests it once before a vectorised loop, which is cheap; the kernels of
  performance.md, section 8, promise it.
- **Threads: no lock, in either mode.** A `bytearray`'s own `b[i] = n` takes one, because another thread may move the block; a view's cannot move. An
  aligned element of up to 8 bytes is read and written whole on the targets with threads. A race on elements gives old or new numbers and never damages memory, since no
  element is a reference. This is a new entry for SPEC.md 5.3 T7: views are outside its promise of one order for all operations.

## 6. Records

- `Array[T]` owns, `Span[T]` borrows. `ps[a:b]` of an `Array` is a `Span`, where records.md, section 2, has it an `Array` over the same elements: only
  an `Array` then has the promise that it is the whole.
- `s[i]` of a mutable record is records.md's two-word view: the owner is the span's block. A frozen record is read as a value.
- **Alignment.** `Span[T].over(v)` tests the address against the record's alignment once, `ValueError` if it is off. A `pack=1` record has alignment 1, and is as fast on x86-64 and
  ARM64. An ELF file's tables in an archive are aligned to 2, so a linker needs `pack=1`.
- **Records over a bytearray** become possible (records.md, section 10, question 4), for the reason of section 3.

## 7. Steps, and what is open

| | Step | Done when |
|---|---|---|
| 1 | `memoryview` of `bytes` and `bytearray`, format `"B"`: read, write, slice, copy; the VM too | the loops of performance.md, section 1, over views: within 1.1 times C++ where proven |
| 2 | `cast`, `array.array`, `struct` and `int.from_bytes` over views, files and sockets | patching words in place is as fast as reading them (1.3 ns now, for the lock) |
| 3 | `mmap` | `readelf -s` in Snakehead reads a 100 MB file without copying it |
| 4 | `Span[T]` of numbers, the support package's `Span` over `memoryview` | mypy `--strict`, the same results under CPython |
| 5 | `Span` of records | with the records |

Open:

1. **R2's difference** (section 3): a resize under a live view gives no `BufferError`. Proposed: accepted, with the warning.
2. **How a read-only span is written.** Proposed: `ReadSpan[T]`, of which `Span[T]` is a subtype. `Span[Final[T]]` is no valid type for mypy.
3. **`mmap.close()`** may leave the memory mapped until a collection. Proposed: accepted.
