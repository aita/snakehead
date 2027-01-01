# The standard library in the runtime: what it costs, measured

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-31). The question was whether programs get faster when the runtime stops using
`std::vector` and `std::string`. Clang 18, Linux x86-64, the release profile unless a line says otherwise.

**The answer: not programs as a whole.** `list`, `dict` and `str` are the runtime's own already. Small operations on
`bytes` and the text of containers did gain, and were changed. For the time of builds, a flag of the
precompiled header gave more than any removal here.

## Time: how much is the library's

Shares of samples (perf), and calls of `malloc` counted by a preloaded library. Library code that was inlined is not in the shares.

| | `malloc`, `free`, `new` | functions in `libstdc++.so` | calls of `malloc` |
|---|---:|---:|---|
| are-we-fast-yet (10), pyperformance (5) | 0.00% | 0 to 1.9% | 37 to 7,500 in a whole run |
| `str`: split, join, find, slices, f-strings | 0 to 4% | 0 to 5% | mostly 0 an operation |
| `list`, `dict`, `set`, slices, calls of dynamic code | 0% | 0 to 3% | 0 |
| `sort` of 1,000 items | 1 to 3% | 0 to 4% | 4 to 14 |
| `str()` of a list or a dict | 3 to 9% | 0% | 4 to 7 |
| ... of a list of objects with a `__repr__` | 17 to 19% | 0% | 15 |
| short `bytes`: `join`, `upper`, `hex`, `split` | 28 to 47% | 0% | 1 to 3 |
| `sha256` of 11 bytes | 34% | 0% | 3, of the C library HACL* |

## What was changed

- **`bytes`**: `upper`, `lower`, `replace`, `join`, `hex`, base64 and decoding latin-1 write into the new object, with no `std::string`
  between. `split` walks the pieces (`ByteSplit`) and keeps no vector of them. A `bytearray`'s methods are as before, but for `split`.
- **The text of containers**: an item's text is written at the end of the container's (`detail::put_repr`), not made and copied.

Instructions of one operation (callgrind):

| | before | after | |
|---|---:|---:|---:|
| `bytes.join`, 3 parts | 795 | 322 | 0.41 |
| `bytes.upper`, 18 bytes | 428 | 192 | 0.45 |
| `bytes.split`, 3 parts | 1,605 | 928 | 0.58 |
| `bytes.hex`, 18 bytes | 507 | 298 | 0.59 |
| `bytes.replace`, 11 KB | 148,381 | 128,068 | 0.86 |
| base64, both ways, 18 bytes | 1,300 | 881 | 0.68 |
| `str()` of 20 strs | 13,575 | 7,612 | 0.56 |
| ... of a dict of 20 | 16,072 | 9,119 | 0.57 |
| ... of 100 ints | 20,967 | 16,964 | 0.81 |
| ... of 10 objects | 14,934 | 12,271 | 0.82 |
| `repr()` of a mixed list, dynamic code | 18,032 | 12,490 | 0.69 |

Of the other cases counted (`str`, `sort`, slices) none moved by more than 1%.

## Time of builds

`-ftime-trace`, seconds of the compiler, one unit at a time:

| | in all | the library's headers | its templates | optimising and code |
|---|---:|---:|---:|---:|
| 37 units: the runtime, the precompiled header, a small program | 48.5 | 2.9 | 8.6 | 24.7 |
| 15 units of generated code | 56.3 | 0 (precompiled) | 6.1 | 33.4 |

Much of the templates' time was the same work again: what the precompiled header's own code instantiates was
instantiated anew by every unit, 0.2 to 0.4 seconds each. **`-fpch-instantiate-templates`** makes it once, with the
header, which takes 0.2 to 0.3 seconds longer and is 7% larger. The size of the units' code did not change in the release profile.

With the changes to the runtime above, the best of three runs:

| | before | after |
|---|---:|---:|
| `print("hi")`, dev, nothing in the cache: seconds of processors | 34.0 | 24.6 |
| `b_sort` (80 lines, with `random`), dev, nothing in the cache | 38.5 | 32.5 |
| ... release, nothing in the cache | 93.2 | 97.7 |
| a small dynamic program, dev, the runtime in the cache: seconds | 1.24 | 0.86 |

The release build is not faster within the noise (93 to 117 before, 98 to 104 after): its time is the optimiser's.
The executable of `b_sort` in the release profile went from 10,583,000 to 10,580,152 bytes, with its symbols.

## Given up

- **`std::vector` in `sort`** (the merge's area, the places): at most 1 to 3%.
- **`str`, slices, `dict`, `set`, calls of dynamic code**: they do not allocate by the library.
- **`std::string` in messages of errors**: it runs only where something is raised.
- **The library's headers**: they are in the precompiled header, about 0.7 of its 1.4 to 1.9 seconds, once for each configuration.
- **`std::variant` and `std::tuple` in generated code**: [own-runtime.md](own-runtime.md) has their figures; not tried here.

To link without libstdc++ is another question, with other reasons ([own-runtime.md](own-runtime.md)).
