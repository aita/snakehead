# Records: structs written in Python

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Proposed, for Snakehead 0.4; nothing is built, and nothing of it goes into 0.3.** The facts
about CPython in section 7 were measured with CPython 3.14 and mypy `--strict`.

**Goal.** A type whose values are laid out as a C struct, declared in Python alone, with no C
header: mutable by default, nested inline, in contiguous arrays, read and written in place, given
to C functions, hosts and GPUs as the bytes they are. The same source runs under CPython through the
support package and gives the same result (SPEC.md 3.1).

## 1. The rules

- **R1. A record is a class deriving from `snakehead.records.Record`.** Its fields are fixed-width
  numbers, `bool`, `float` (an `f64`), other records and fixed arrays of these. No reference to a heap
  object is a field, so a record's bytes mean the same to C and are never traced.
- **R2. The layout is a function of the declaration alone**: fields in order, each aligned to its
  size (8 at most), the record to its widest field, little-endian. `pack=` and `align=` change it. It
  is the same on every target, and the compiler asserts it against the C++ compiler.
- **R3. A mutable record is used by reference; nothing copies but a store into storage.**
  Assignment, passing and returning never copy. `ps[3]` and `p.pos` are **views**: the element or
  the field itself. Storing a record into an array's element or into a field of another record
  copies its bytes there. `.copy()` gives a new record.
- **R4. `frozen=True` makes a value.** It cannot be assigned to; reading it out of an element or a
  field gives the value as it was then; it has a hash and can be a dict's key.
- **R5. `==` compares fields.** A mutable record has no hash. `is` and `id()` of a record are
  compile errors (section 4).
- **R6. A view is never an allocation in compiled code**, and `ps[3].pos.x += 1` makes none.
- **R7. An array of records has a fixed length**, so nothing a view or C points into ever moves.

## 2. What a program writes

```python
from typing import Annotated
from snakehead.records import Record, Array
from snakehead.types import f32, u8, u32

class Vec2(Record):
    x: f32
    y: f32

class Particle(Record):
    pos: Vec2
    vel: Vec2
    life: u8 = u8(0)
    id: u32 = u32(0)
    tag: Annotated[Array[u8], 4] = Array.zeros()      # u8 tag[4], inline

class Rgba(Record, frozen=True, pack=1):               # a value of four bytes
    r: u8; g: u8; b: u8; a: u8

ps = Particle.array(1000)          # 28000 bytes side by side, zeros
ps[3].pos.x += 1                   # in place
p = ps[3]                          # a view of the element: no copy
p.vel = Vec2(0.5, 2)               # copied into the element; 0.5 and 2 become f32
q = ps[3].copy()                   # a record of its own
ps[4] = q                          # copied in
for p in ps:
    p.pos.x += p.vel.x * dt        # a float stored into an f32 field is rounded
lib.draw(ffi.from_buffer("particle[]", ps), len(ps))   # C sees the same bytes
f.readinto(ps.buffer())            # and so does a file
```

| | |
|---|---|
| `Particle(...)`, `Particle.zero()`, `p.copy()` | a record of its own; the constructor is a dataclass's (required fields first, keywords, defaults) |
| `Particle.array(n)`, `Particle.array_of([p, q])` | an `Array[Particle]` of fixed length, zeros or copies |
| `ps[i]`, `ps[-1]`, `for p in ps`, `len(ps)`, `ps[a:b]` | views (values, of a frozen record), `IndexError` as a list's; a slice is an `Array` over the same elements |
| `ps[i] = p`, `ps.fill(p)`, `ps.swap(i, j)`, `ps[a:b] = qs` | copies; overlapping ranges as `memmove` |
| `ps.buffer()`, `p.buffer()` | the bytes as a writable `memoryview` of format `"B"`, fixed length |
| `ps.tobytes()`, `Particle.array_frombytes(b)`, `Particle.frombytes(b)` | one copy |
| `Rgba.array_over(b)` of a `bytes` | frozen records only: the bytes themselves, read in place |
| `match p: case Particle(pos=Vec2(x=x)):` | fields by keyword and by position (`__match_args__`) |

**Numbers into fields.** A field's type is what the field holds: reading `p.life` gives a `u8`,
whose arithmetic wraps as everywhere (builtins.md), so `p.life -= 1` needs nothing. For stores:

- a constant that the field's type holds exactly converts (`p.id = 7`, `Vec2(0.5, 2)`); one that
  does not fit is a compile error;
- a `float` stored into an `f32` field is rounded as `f32(x)` rounds it (`OverflowError` past its
  range). Without this every line of arithmetic on `f32` fields would need a conversion, since
  `f32 + f32` is a `float`;
- an `int` that is not a constant is still written `u8(n)`: a silent wrap is not what a store
  should do.

mypy accepts these stores because the support package's stub gives the fixed-width types a
`__set__` that takes the wider type: measured, `Vec2(1.5, 2)`, `v.x = 2.5` and `p.pos.x = 3`
pass `--strict`, and `dataclass_transform` on `Record` gives the constructor, `frozen=`, and the
class patterns. Written out still: a default in the class body (`x: f32 = f32(0.0)`) and an
element of a fixed array (`p.tag[1] = u8(5)`). The same `__set__` makes mypy accept `self.x = 1.5`
in an ordinary class, where CPython would keep the float: the compiler goes on rejecting that.

## 3. Why by reference, and where the idea is weak

**Mutable records cannot be values in Python.** `q = p` binds a second name to one object, and no
library can change that under CPython; a compiled copy there would be a meaning CPython does not
have. So a mutable record is a reference, and R3's rule ("a store into storage copies") is the only
one both sides can keep. It is C's rule for `a[i] = s` and ctypes' (section 7). The price is aliasing.

**Mutable by default is right for the uses named** (particles, vertices, a buffer filled for C)
and wrong as a general small-value type: a `Vec2` that is passed around, kept in dicts and compared
should be `frozen=True` (no aliasing, a hash, kept in registers). The first example of the
documentation should say so.

**The hazards, each with what is done:**

- **A swap loses an element.** `ps[i], ps[j] = ps[j], ps[i]` makes two views, copies `j` over `i`,
  then copies `i` (now `j`'s bytes) over `j`: both end as `j`. CPython with ctypes does exactly that
  (measured). Compiled code would match it, but nobody means it. A tuple assignment that stores a
  view of an array into the same array is a **compile error** naming `ps.swap(i, j)` or `.copy()`.
- **A view outlives what the program thinks.** `keep.append(ps[3])` keeps the whole array alive and
  still sees later writes, under CPython too. A warning is proposed where a view goes into a list,
  a dict or a field of an ordinary class (`.copy() makes a record of its own`). A `list[Particle]`
  is a list of references, sixteen bytes each: allowed, and not what holds data side by side.
- **Identity.** `ps[3] is ps[3]` is False under CPython (each read is a new object) and would be
  True by address compiled: `is` and `id()` of a record are compile errors; `records.same(p, q)`.

## 4. Decisions, with reasons

**A base class (a `@comptime.base`), not `@record`.** mypy sees what a class decorator adds only through
`dataclass_transform`, which covers the constructor, `==`, order, `frozen` and patterns, and
nothing else: with `@record`, `p.copy()` and `Particle.array(n)` are "has no attribute"
(measured). A base class declares them once, typed with `Self`, and takes the options as class
keywords. A record's other bases can only be Protocols and `ABC` (section 7). A decorator would need `copy(p)` and
`array(Particle, n)` as functions instead.

**The layout is ours, not the platform's.** The usual C ABIs agree on fixed-width fields except
where 8-byte numbers align to 4 (32-bit x86) or everything aligns to 1, and a layout that depended
on the target would make a file or a GPU buffer unreadable elsewhere. So: size-aligned and
little-endian everywhere; the generated C++ struct has `alignas`, explicit padding and a
`static_assert` of its size and offsets; `snakehead records --header` writes it as a C header, and
a record given to a `snakehead.ffi` function is compared with the cdef's struct in the C unit.

**The array owns its memory; a bytearray is not borrowed.** Out of a record nothing is copied:
an array never changes length, so `ps.buffer()` is always valid for files, sockets, C and a GPU.
Into records: over a `bytes` in place, for frozen records (`Rgba.array_over(b)`); from a file or
socket by `readinto(ps.buffer())`; over a **bytearray**, refused for now. CPython forbids resizing
one (`BufferError`) while any view lives and allows it when the last dies, a moment the collector
does not know (memoryview.md, section 1; `ffi.from_buffer`). A later step can take it in a `with`.

**Equality by fields, not by bytes.** Padding is not part of a value, `-0.0 == 0.0`, and a nan
differs from itself, as for a dataclass.

**What a field may be.** `i8`..`i64`, `u8`..`u64`, `f32`, `f64`, `float`, `bool` (one byte, read
as "not zero"), a record, `Annotated[Array[T], n]` of any of these. Not `int` (it has no width:
write `i64`), not `str`, `bytes`, a list, a class or `T | None`: C has no place for them, and
without them the collector never looks inside. An `Enum` of small ints, a C pointer (a cdata) and a
`char[n]` text are open (section 10).

**No inheritance between records, no `__init__` of the program's, no `__eq__` or `__hash__` of
its own; methods and properties are fine.** A record with a subclass has two layouts behind one
static type. `__post_init__` is allowed in a mutable record.

**Optional, `Any`.** `Particle | None` is an ordinary type for a local, a parameter, a result or
a list's element: a view with no owner is None, at no cost. It is not a field of a record. In an
`Any`, a union or dynamic code a view is boxed, as a value struct is; reflection reads a record's
fields by its descriptor (SPEC.md 3.6).

## 5. Compiled: what a view is and what it costs

A mutable record's reference is **two words: the owner and the address.** The owner is the heap
object the bytes are in (an array's storage, a record of its own, a `bytes`, a block C gave); the
collector traces it and nothing else. The address is read directly: `p.pos.x` is one load at a
constant offset, whatever `p` views.

| Written | Compiled |
|---|---|
| `ps[i].pos.x += 1` | a bounds check and one add on the address; no view |
| `p = ps[i]`, then `p`'s fields; `for p in ps` | a pointer in a register; the owner is alive through `ps` (as `Semantic.Cdata_views` does for C structs) |
| a view passed to a function | two words; nothing when the call is inlined |
| a view stored in an object, a list, a closure | two words, sixteen bytes, traced as one reference |
| `Particle(...)` that does not escape | a C++ struct in the frame (SPEC.md 5.1) |
| `Particle(...)` that escapes | one heap object of a header and the bytes |
| a frozen record | a C++ struct by value, as frozen dataclasses of values are now |

So `@noalloc` code may take views freely. Under CPython each view is an object of 128 bytes.

**The collector.** Array storage is one block without references: marked, never scanned. A view's
owner is an ordinary edge, so the heap needs no conservative interior pointer. The moving mini
collector treats the address as a derived pointer (moving_gc.md, 4.2); a view in a C++ local pins
its owner. On a machine of 32 KiB an array sized at start-up makes no garbage per frame.

**Threads.** One field of a word or less is read and written whole. A copy of a whole record
(`ps[i] = p`, `.copy()`, reading a frozen element) is several words: for an array other threads can
reach it is done under the owner's lock in the default mode (SPEC.md 5.3 T7), and is a data race
under `--threads=racy` (T2), as a list's element is. Threads working on different elements need no
lock in either mode. A job (5.3 J1) is sent a copy.

**C, hosts and GPUs.** `ffi.from_buffer("T[]", ps)` and `ffi.from_buffer("T *", p)` give the
address; the array cannot move or shrink, so there is nothing to release. A host function declares
`Array[Particle]` and gets a pointer, a count and the struct of the generated header.

## 6. Refused

- Value semantics for mutable records (a copy at assignment): not Python's meaning (section 3).
- `append`, `pop` and resizing of an array: views and C would point at freed memory, or every
  access would pay a check. A new array (`Particle.array_of(xs)`) or a `list[Particle]` instead.
- A record over a bytearray, for now; a mutable record over `bytes`.
- `is` and `id()`; a mutable record as a dict's key (CPython's `TypeError`, a compile error).
- Big-endian fields and bit fields (`struct` reads such formats); pickling; unknown attributes
  (`p.zz = 1`: a compile error, an `AttributeError` under CPython).

## 7. CPython: the support package, and what the experiments showed

The support package builds each record on `ctypes.Structure` and wraps arrays in its own `Array`
class. ctypes was measured first, because R3 is its rule already:

| ctypes, as it is | What the package does |
|---|---|
| `ps[3]` and `p.pos` are views that keep the array alive; `ps[3].pos.x += 1` writes in place; a store into an element or a field copies | kept: this is R3 |
| `ps[1], ps[2] = ps[2], ps[1]` leaves both as the old `ps[2]` | the same result; the compiler rejects it |
| `==` is identity, so `Vec(1, 2) == Vec(1, 2)` is False; unhashable | `__eq__` by fields; `__hash__` None, or by fields when frozen |
| `ps[3] is ps[3]` is False | `is` refused by the compiler |
| a field read gives a plain `int` or `float` | wrapped in the field's type, so `p.life + 1` wraps as compiled |
| `u8` field given 300 stores 44; a `float` into an integer field is a `TypeError`; an `f32` field given `1e40` stores `inf` | stores go through `u8(...)`, `f32(...)`: the support package's own conversions and errors |
| `Vec(z=1)` and `v.zz = 1` silently add attributes | `__slots__ = ()` and a checked constructor |
| no `__match_args__`; `repr` is an address; a slice of an array is a list of views | generated, as a dataclass's; `Array` slices itself |
| `from_buffer(bytearray)` writes through; any resize raises `BufferError` while the array **or one element view** lives; there is no `release()` | not offered (section 4) |
| `from_buffer(bytes)` is refused (not writable) | frozen arrays over `bytes` read through a `memoryview` instead |
| `memoryview(ps).cast("B")` is writable | `buffer()` returns it |
| cffi's `ffi.from_buffer("float[]", ps)` accepts a ctypes array | so `snakehead.ffi` needs nothing new |
| layout is the platform C compiler's | the package computes R2's offsets and declares padding itself |
| a class deriving from `ctypes.Structure` cannot also name a Protocol or `ABC` (`metaclass conflict`); `_fields_` cannot be set in `__init_subclass__` (`ctypes state is not initialized`) | a record **holds** a ctypes struct, it is not one (below) |

**Storage inside, not a ctypes subclass.** `Record` is a `@comptime.base`
([comptime.md](comptime.md), section 2): its `build` runs before each record class is made, which
gives slots, takes the defaults out of the class body and puts a typed accessor on each field.
A record class keeps a ctypes struct class beside it; an object holds one ctypes object, its own
or a view. Tried: views of elements and nested fields, copies on store, the swap, `copy()`,
patterns, `memoryview` and `readinto` through `__buffer__`, cffi's `from_buffer` of an array and
of a nested view all behave as with a subclass. Only time is lost, one nested `+=` per element: a
plain class with `__slots__` 82 ns, raw ctypes 366 ns, a ctypes subclass with typed accessors
993 ns, storage inside 1509 ns. Frozen records are immutable objects of the package's own.

**Where the names live.** `Record`, `Array`, `sizeof`, `offsetof`, `alignof` and `same` are in
`snakehead.records`; nothing is added to the top of the package. Not `snakehead.types`: those are
the names of annotations everywhere, and a program that only wants `u8` should not import ctypes.

## 8. Steps, in order

| | Step | Rough size |
|---|---|---|
| 1 | The support package: `snakehead.records` (`Record` with a metaclass of its own until comptime's exists, `Array`, the layout rule, typed fields), tests that pin section 7 | 700 lines of Python |
| 2 | The checker: record classes, the field types, layout, constants (`sizeof`...), the conversions of section 2, the refusals | 900 lines of OCaml |
| 3 | Runtime and lowering: the two-word view, arrays, copies, bounds checks, descriptors; frozen records on the value-struct path | 700 lines of C++, 800 of OCaml |
| 4 | No view where none is needed (the table of section 5), escape analysis for records of their own, `@noalloc` | 400 lines, mostly `Cdata_views` made general |
| 5 | `buffer()`, `tobytes`, `frombytes`, `array_over(bytes)`; needs a writable `memoryview` of fixed length | 400 lines |
| 6 | C and hosts: `ffi.from_buffer` of a record, the layout check against a cdef, `records --header`, host parameters | 500 lines |
| 7 | The register VM: a record is bytes and a descriptor, a view a boxed pair; the same results | 500 lines |
| 8 | Threads (the copy under the owner's lock), the moving collector's derived address | 300 lines, after measuring |

Steps 1 to 4 are a usable feature. The generated methods are built into the checker at first, as
a dataclass's are, and move to comptime.md's library form when it exists: records do not wait.

**Columns, later.** `Particle.columns(n)` would hold one array per field: good for loops over one
field and SIMD, not what C or a GPU takes, and its element view would be a third kind of reference.

## 9. After records: the types that go with them

What programs that use records ask for next, in the order planned. Each is typed Python that mypy
reads with no plugin, and a library over records where that is possible, not a new form of the language.

| When | Type | What it is |
|---|---|---|
| 0.4, with records | `Array[T, N]` as a value of its own | a fixed number of elements of a fixed-width type or a record, in one block; `Grid[T]` (two dimensions, row by row) and `Ring[T]` (the oldest is overwritten) are small classes over it |
| 0.4, with records | `Span[T]` | a borrowed part of an array: no copy, bounds checked, `span[a:b]` another span. It is `memoryview` with an element type; it keeps its owner alive, so it is never dangling. Proposed in full in [span.md](span.md) |
| 0.4, after the two | `Pool[T]` and `Handle[T]` | objects kept side by side and named by an index with a generation. `pool.get(h)` is `T \| None`: None when the object is gone, though its place is in use again. For what refers to things that disappear (entities, connections), without a pointer that keeps them |
| Later | `f32x4`, `i32x4`; `Vec2`, `Vec3`, `Vec4`, `Mat4` | SIMD values and the vectors over them, as frozen records. Large, and slow under CPython; a loop over an `Array[f32, N]` that the C++ compiler vectorizes comes first, and is measured before |

Not planned: a `Result` type. It would stand beside exceptions, which the standard library raises.

A pool is also what a small machine wants: its memory is taken once and does not fragment, and it is
freed as a whole. A tagged union needs no type of its own: it is a union of records or dataclasses
with `match` and `assert_never`.

A test of [comptime.md](comptime.md) is a small library of checked models: a base class whose
fields declare limits, and whose `validate` and `from_dict` are written by the compiler for each class.

## 10. Open, for the owner

1. **Base class or decorator**: decided, `class P(Record, frozen=True)`, for typed `copy()` and `array()`.
2. **The `__set__` in the stub of the fixed-width types.** It is what lets mypy accept a
   literal or a float stored into a field, and it also makes mypy quieter about ordinary classes
   (the compiler stays strict). Without it every store is `f32(...)`. Only mypy was tried. With
   it: is a `float` rounded silently into an `f32` field (proposed), or written `f32(...)`?
3. **The swap as a compile error**, and the warning for a stored view: errors, warnings or nothing?
4. **Bytearrays**: is refusing them acceptable for 0.4, with `readinto(ps.buffer())` in their place?
5. **Arrays of fixed length only**, or growable ones with a checked (owner, index) view?
6. **More field types** (an `Enum`, `char[n]`, a C pointer); `Annotated[Array[u8], 4]` as spelling.
7. **Threads**: lock whole-record copies in the default mode, or a new entry in SPEC.md 8.1?
