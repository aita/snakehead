# The runtime's core: its first parts

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

Big integers, the Unicode tables and the primitives of str and bytes are written in mini-C++'s
system profile ([mini-cpp.md](mini-cpp.md)). This note has the conventions the next parts follow,
what was measured, and where the profile's operations were not enough. A first version of the same
parts was in C11; it is in the history (3a74480) and not maintained.

## Conventions

- **Files.** Units are `runtime/src/core_*.cpp`, beside the runtime's other sources, so a build that
  compiles `runtime/src/*.cpp` takes them with no change; the module form includes them in
  `snakehead_impl.cpp`. Headers are `runtime/include/snakehead/core/*.hpp`. A header that generated
  code sees (`core/bigint.hpp`) defines no macro and does not include `low.hpp`.
- **Names.** What a unit offers has C linkage and is named `snk_...`; the rest is `static`, in a
  namespace of the unit's own (`snakehead::core::bigint`), since the module form has them all in one
  translation unit.
- **Results.** More than one value is returned as a small struct (`snk_int_result {value, status}`),
  which most ABIs return in registers. Nothing is written through a pointer to a caller's variable.
- **Errors** are returned: a `snk_status` beside the value. The core names the error; the C++ layer
  chooses the exception and writes its text (`raise_status`, `runtime/src/bigint.cpp`).
- **Memory.** What the core does not own it asks for through `snk_rt_...` functions, which the C++
  runtime defines: a cell for a big integer, giving one back, the fatal error when memory runs out.
  An allocation never returns null. Scratch is on the stack up to 64 digits, one block above that,
  whose size is worked out first (`mul_scratch`, `divide_scratch`).
- **Text** goes into the caller's buffer: of a size asked first, or in pieces, where a call says how
  much it wrote and where the next one starts.
- **The C++ layer** calls the core inline where nothing can raise (`int.hpp`), out of line where a
  status becomes an exception.

`tests/system_profile_test.py` checks the profile's section 7: the flags, a program with a host in C
linked by the C driver without a C++ library, the undefined symbols, and the refused words.

## Where the profile was not enough

Proposed changes to mini-cpp.md. The operations marked "proposed" are in `snakehead/low.hpp`, marked so.

1. **`load` and `store` must not be `memcpy`.** The note says they are, and that it costs nothing.
   GCC 13 with `memcpy` and `__builtin_assume_aligned` took 3 times the instructions in the inner
   loop of a division (5,871 to 17,588 for 40 by 10 digits). An access through a type that may
   alias any other (`may_alias`) means the same and costs nothing with both compilers. `load_at` and
   `store_at` stay `memcpy`: they assume no alignment.
2. **`as<S>` for scalars.** A block from an allocation becomes a `digit*`; the note allows a plain
   struct only.
3. **The address of a local.** Section 2 lists no `&x`. Returning structs removes most uses. Left are
   local arrays passed to a function (their decay to a pointer) and `mag`, a growing buffer several
   functions change. Proposed: allowed for a local struct or array, for the time of a call.
4. **A block from the system.** `malloc` and `free` as `acquire` and `release`: the port layer's
   "reserve, commit, release" is for a collector's pages, not for scratch.
5. **`find_byte`** (`memchr`). A loop over bytes is many times slower; with it searches are as fast as
   `std::string_view`'s.
6. **`bits_of` and `double_of`**: a double as its bits. With them the core needs nothing of the C
   mathematics library.
7. **`count_ones` has two forms.** Clang makes a vector of its built-in; GCC calls its own library for
   it where the instruction was not asked for, which the undefined symbols then show.
8. **A mark for forced inlining.** GCC does not inline the small paths of an operation by itself.
   `SNK_FORCE_INLINE` is a macro of `low.hpp`; the language has no word for it.
9. **Section 7's list of C's functions** needs `memchr`, `malloc` and `free`, and `bcmp`, which clang
   makes of some `memcmp`. A distribution's hardening (`_FORTIFY_SOURCE`, the stack protector) adds
   symbols of its own, so the test turns it off.

Awkward, with no change proposed: an address is `n` bytes on, so an array of digits needs its own
`from(d, i)` and `onto(d, i)`; a view that holds a small word's digits cannot point into itself, so
its reader passes them (`view_span`); structs are filled field by field.

## Measured

Instructions per operation (callgrind, x86-64, `-O2`), the runtime before these parts against them.
Of 71 workloads most are equal or lower; the digits are of 30 bits.

| | gcc 13 | clang 18 |
|---|---|---|
| sum of two ints of 3 digits | 471 → 468 | 446 → 431 |
| product, 1,000 by 1,000 digits | 4.73M → 4.57M | 4.01M → 3.71M |
| division, 40 by 10 digits | 5,871 → 5,808 | 5,769 → 5,597 |
| division, 5,000 by 1,000 digits | 35.7M → 32.7M | 30.7M → 26.7M |
| `^` of 10 digits | 1,285 → 500 | 1,193 → 500 |
| `a / b` of 10 digits | 2,326 → 1,117 | 2,228 → 1,160 |
| `upper()` of 48 characters, not ASCII | 6,377 → 3,794 | 4,662 → 3,567 |
| `repr()` of the same | 6,659 → 3,176 | 4,820 → 2,941 |
| a new str of 71 bytes | 562 → 395 | 309 → 309 |
| gcd of 40 digits | 53,691 → 51,065 | 54,964 → 57,119 |
| `find` in bytes | 140 → 151 | 152 → 159 |

The last two are the largest increases left. Wall-clock times vary by 10 to 30% between runs on the
machine used; in alternated runs gcd took the same time with both compilers, `find` in bytes 0.7 ns
more with GCC and the same with clang.

## Not verified

With these parts in mini-C++, `tests/runtime_test.py` (in all its forms), the golden files, the
notices test and the corpus have not been run, nor has a build in the module form. MSVC, Emscripten,
the microcontroller builds and the register VM's have not been tried. What was run: comparisons with
CPython 3.14 on random operands and texts under AddressSanitizer and UBSan (3,000 of integers, 6,000
of texts), and `tests/system_profile_test.py` with clang and gcc. Both ran before `load` and `store`
took their present form, and before the last changes to gcd, to counting code points and to searches.
