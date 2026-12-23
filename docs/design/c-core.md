# The runtime's core in C: a first version

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

Big integers, the Unicode tables and the primitives of str and bytes, written in C11 behind a plain
C ABI. The decision since is that the core is written in mini-C++ (docs/design/mini-cpp.md); this
version is kept for its conventions, its scratch buffers and its measurements.

## Conventions

- **Files.** Units are `runtime/src/core/*.c`, headers `runtime/include/snakehead/core/*.h`, read by
  C11 and C++20. Every name is `snk_...`, a macro or constant `SNK_...`.
- **Errors are returned**: a `snk_status`, the results through the last parameters. The core names
  the error; the C++ layer chooses the exception and writes its text (`raise_status`, bigint.cpp).
- **Memory.** The core asks its host for what it does not own, through `snk_rt_...` functions: a
  cell for a big integer, giving one back, the fatal error when memory runs out (an allocation
  never returns null). Scratch is on the stack up to 64 digits, one `malloc` block above.
- **Text results** go into the caller's buffer: of a size asked first, or in pieces with a cursor.
- **C++ over it** is inline where nothing can raise (int.hpp), out of line where a status is raised.
- **Builds.** The toolchain's own driver compiles the units with `-x c -std=c11 -ffp-contract=off`
  (MSVC: `/TC /std:c11 /fp:precise`), with the profile's optimisation, ThinLTO included, in the
  header form and the module form alike. A build of its own that compiles `runtime/src/*.cpp` must
  compile `runtime/src/core/*.c` too.

## Measured

Instructions per operation (callgrind, x86-64, `-O2`), before and after:

| | gcc 13 | clang 18 |
|---|---|---|
| sum of two ints of 3 digits | 471 → 458 | 449 → 408 |
| product, 1,000 by 1,000 digits | 4.73M → 4.26M | 4.01M → 3.88M |
| division, 5,000 by 1,000 digits | 35.7M → 31.0M | 30.7M → 27.6M |
| division, 40 by 10 digits | 5,873 → 5,918 | 5,768 → 5,861 |
| `^` of 10 digits | 1,284 → 517 | 1,193 → 444 |
| `a / b` of 10 digits | 2,326 → 1,267 | 2,231 → 1,173 |
| decimal text of 100 digits | 90.1k → 91.2k | 72.7k → 72.9k |
| `upper()` of 48 characters, not ASCII | 6,635 → 4,726 | 4,928 → 4,365 |
| `repr()` of the same | 6,928 → 3,805 | 5,084 → 3,581 |

The digits are of 30 bits. The costliest changes left are the two of 1 to 2% above. Products and
divisions were measured before the last changes to inlining. Wall-clock times varied by 10 to 40%
between runs on the machine used, so they decide nothing here.

What made the difference: no vectors for scratch, Karatsuba's products written where they belong,
the recursive division over whole digits in place, and conversions through a small buffer instead of
appending each character to a `std::string`. GCC needs the small paths forced inline.

## Not verified

The build with MSVC and Emscripten, the microcontroller builds and the register VM's; the corpus,
the golden files, the notices test and the module form of whole programs.
