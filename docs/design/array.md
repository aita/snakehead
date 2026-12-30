# array.array: the element's width at run time

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). The last section, the width in the type, is not built.

`snakehead::array<T>` (runtime/include/snakehead/array.hpp) is `array.array`: `array<Int>` for the
typecodes b B h H i I l L q Q, `array<double>` for f d. The typecode, and so the width, is the
object's own: each element access switches on it. The elements lie side by side, for struct,
`bytes()` and a C API.

## Arrays in dynamic code

An `Any` holds the array itself, by reference, so that `self.data = array('d', [0]) * n` of a field whose type is not known, an
array in a list or a dict of mixed values, and one given to a function without hints work as in CPython.
`runtime/src/dynamic_array.cpp` has its operators, methods and constructor for both engines, with CPython's results and errors; what a
value of the program gives (the items of an iterable, `__index__`, `__float__`, `==`) it asks of the engine through `ArrayHost`.
Read back as an `array[int]` or an `array[float]`, the typecode is tested. bytes and bytearray operations take an array's bytes, as they
take any buffer in CPython. Refused where they run: `fromfile`, `tofile`, `buffer_info`, `fromunicode`, `tounicode`.

## Speed

Nanoseconds an element over 64,000 elements, the best of 9 runs on one cloud machine, clang 18,
`-O2` with link-time optimisation. The array figures are a C++ prototype of the access (a switch,
a bounds check); the list figures are Snakehead's release build.

| | fill | sum |
|---|---|---|
| `list[u32]` | 0.65 | 0.72 |
| array `'I'` | 0.95 | 0.63 |
| `list[u8]` | 0.66 | 0.70 |
| array `'B'` | 1.38 | 0.96 |
| a raw pointer | 0.10 to 0.20 | 0.12 to 0.16 |

A store of one byte may alias anything, the object's typecode, length and data pointer included,
so they are read again each time round a loop: that is the `'B'` fill. Copying the three to locals
did not help. Accepted as it is.

The bulk operations (`array(code, xs)`, `extend()`, `frombytes()`, `array(code, b)`) copy in one
go rather than an element at a time: they are what moves pixels and samples.

## Later: the width in the type

Where the typecode is a constant the compiler can see, a variable's type could carry the width
inside the compiler (`array[int]` to the user, as now), and an access through it be a typed load or
store: the raw pointer's figures, about ten times a list's speed, since no switch and no reload
remain and the loop can be vectorised. Across a function's boundary the width would be unknown
again. Not built.
