# The runtime's core: its first parts

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). Not in the core yet: the tables of dict and set
([core-tables.md](core-tables.md)), the containers and the collector.

Big integers, the Unicode tables, the primitives of str and bytes, the texts of numbers, `hash()`, messages in
a buffer of a fixed size and the output streams ([output.md](output.md)) are written in mini-C++'s system profile
([mini-cpp.md](mini-cpp.md)). This note has the conventions the next parts follow,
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
- **A cell is of its result's size.** An operation writes its digits in a new cell when it knows how
  many there can be. A result under half of that room is copied to a cell of its own size and the
  first one given back (`settle_cell`), since what keeps the value keeps the cell.
- **Text** goes into the caller's buffer: of a size asked first, or in pieces, where a call says how
  much it wrote and where the next one starts.
- **The C++ layer** calls the core inline where nothing can raise (`int.hpp`), out of line where a
  status becomes an exception.

`tests/system_profile_test.py` checks the profile's section 7: the flags, a program with a host in C
linked by the C driver without a C++ library, the undefined symbols, and the refused words. What has
no word (a reference, an overload, a lambda, a default argument, a static local, a C-style cast,
pointer arithmetic, a global initialised as the program starts, member functions) it finds in
clang's syntax tree of the units.

## Where the core ends

The core has what is a function of bytes, digits and numbers. What names an object, an exception or a
type of the C++ layer stays above it, in `bigint.cpp`, `str.cpp` and `bytes.cpp`:

| In the core | In the C++ layer |
|---|---|
| digits: every operation on words and cells | which exception a status is, and its text |
| UTF-8 forward and backward, searches, stripping, words and lines, case, stepped slices, tabs, repeating, `repr`, parsing, hexadecimal: of a pointer and a size | allocating a str or a bytes, its cached length and its hash |
| a float's digits and text, a text's float, `round()`, a format spec read, grouping and padding as numbers | the messages of a wrong spec, and putting fill, sign and body together |
| the hash of a number, of bytes and of a text, and the steps of a tuple's and a frozenset's | which hash a static type has, and a nan's error |
| the bounds of `s[start:end]` as numbers (`snk_adjust_range`) | an omitted bound as an argument (`Bound`), and the wrapper str and bytes share (`runtime/src/bounds.hpp`) |
| | what makes a container or needs a growing buffer: the lists of `split`, `join`, `replace`, codecs |
| | which methods give back the str they were given (`str.hpp`) |

A line moves down when the thing it names does: the right column's fifth and sixth rows with the containers.

## The texts of numbers

`core_number.cpp` (`snakehead/core/number.hpp`) takes the place of `std::to_chars`, `strtod` and `snprintf`. It computes
with integers only, so a rounding mode, a wide intermediate register or the lack of a floating-point
unit changes nothing, and it uses `mul_wide`, never a 128-bit type.

- **The shortest digits** (`repr`) by Schubfach, as Drachennest has it: three products of 64 by 128 bits.
- **A text's double**, as fast_float has it, by one or two such products, which decide for up to 19 digits. A longer text
  whose first 19 leave two doubles is compared with the exact digits of their middle.
- **So many digits** (`format`, `round`): up to 18 by one product whose error is known. More of them,
  or a value too close to a middle for that error, are made exactly, nineteen at a time.
- **One table** serves all three: 10**k to 128 bits for k from -342 to 325, rebuilt from every 27th in
  two more products, a layout after Dragonbox's compact cache. It takes 800 bytes instead of 10,688
  (`tools/number_tables.py`).

## Searching

A needle of up to 31 bytes is found by `find_byte` for its first byte and a comparison. A longer one may match in part at every place of a text, which would cost the product of the two sizes: after 8 comparisons for each
byte it went on the two-way search of Crochemore and Perrin goes on (`core_bytes.cpp`), from the end too. It is linear and needs no memory, so nothing has to be allocated for it.

## Checking UTF-8

`bytes.decode()` has to know whether the bytes are valid and how many code points they are. `snk_utf8_scan` finds both in one pass, a word of 8 bytes at a time: a sequence of two, three or four bytes is a pattern of bits, tested with one mask, and the forms that
are longer than needed, surrogates and code points past the last with another. Runs of ASCII, of four sequences of two bytes and of two of three are taken together. The last word is read so that it ends at the text's end. No vector instruction and no table
is used. What does not fit is left to the loop over bytes, which reports the fault as CPython's decoder does; a microcontroller's build has that loop alone.

The whole operation, for 27.5 MB, in milliseconds (clang 18 / gcc 13; a shared machine, the best of 7):

| | before | now | CPython 3.14 |
|---|---|---|---|
| ASCII | 29 / 36 | 11 / 12 | 9 |
| French | 39 / 52 | 37 / 37 | 49 |
| Japanese | 49 / 50 | 23 / 21 | 32 |
| Japanese and ASCII | 39 / 59 | 32 / 32 | 38 |
| emoji | 41 / 48 | 28 / 28 | 30 |

A line of 48 bytes of Japanese takes 28 ns where it took 67 (clang); no kind of text tried, long or short, takes more than before. A form without branches, which tests 8 bytes of mixed sequences at once, was faster for French only, and longer.

## Text of a size worked out first

`upper`, `title`, `center`, `zfill`, `s * n`, `expandtabs`, `s[::-1]` and `replace("", r)` made a
`std::string` and then a str of it. Now the size and the length are worked out first and the core writes into the new
str itself. The lists of `split`, `splitlines` and `rsplit` are filled as the core finds each part.
Instructions, before and after (the strs made are given back at once):

| | gcc 13 | clang 18 |
|---|---|---|
| `split()` into 12 words | 6,130 → 5,215 | 5,787 → 5,129 |
| `split(",", 3)` | 2,412 → 1,533 | 2,401 → 1,578 |
| `splitlines()` of 5 short lines | 2,828 → 2,267 | 2,464 → 2,339 |
| `upper()` of 55 characters | 1,201 → 826 | 1,109 → 393 |
| `center(30)` | 1,530 → 497 | 1,433 → 441 |
| `"-" * 60` | 2,757 → 469 | 2,725 → 446 |
| `s[::-1]` of 55 characters | 1,823 → 728 | 1,720 → 710 |
| `s[::-1]`, not ASCII | 2,887 → 2,165 | 2,876 → 2,724 |

Of 24 workloads the largest increase is `split()` of Japanese text with clang (3,615 → 3,753).

## hash()

`core_hash.cpp` (`snakehead/core/hash.hpp`) has CPython's values, which the C++ path, dynamic code and the VM each had
a copy of. A float's needs no loop: modulo 2**61 - 1 a power of two only turns the mantissa's 61 bits round. A
text is hashed as it is read, its code points put into words of eight bytes, with no buffer; one of
ASCII alone, which is told in the same pass, is hashed as its bytes. The core keeps the secret of these hashes and asks the C++ layer to
draw it (`snk_rt_hash_secret`); it has a plain dict's own hash of a str's or a bytes' bytes too ([core-tables.md](core-tables.md)).

| nanoseconds | gcc 13 | clang 18 |
|---|---|---|
| a float | 10.3 → 5.7 | 12.3 → 5.9 |
| a str of 3 characters | 11.3 → 9.8 | 12.3 → 11.7 |
| a str of 100 characters | 100 → 33 | 67 → 32 |
| 13 characters of Japanese | 167 → 118 | 147 → 88 |
| `(str, int, float)` | 69 → 55 | 46 → 40 |

An int's and a pair of ints' take the same instructions as before.

## Collection

Section 4 of mini-cpp.md marks a function that may collect `SNK_COLLECTS`, and wants every reference
that lives across a call of it in a root. The core has no such mark: the one allocation it asks for
(`snk_rt_big_new`) never makes a root necessary, with either collector.

- The incremental collector never collects in an allocation. It runs at idle points and safe
  points (`snakehead/gc/gc.hpp`, the contract's rule 2), and the core has neither.
- The mini collector may collect inside one, but it scans the stacks and registers conservatively. A pointer
  into a cell keeps that cell, and pins it where the collection compacts.

The core relies on it in three places: `divide_large` holds the quotient's cell while it makes the
remainder's, `settle_cell` holds the wide cell while it makes the exact one, and an operation's views
point into its operands' cells while it makes the result's. A collector that collected inside an
allocation and read only roots would need the mark on `snk_rt_big_new` and all that reaches it, and
roots in those three places.

## Where the profile was not enough

What the core needed beyond the first text of mini-cpp.md. All of it is in use; the operations that the
note's table lacks are in `snakehead/low.hpp`, marked "proposed".

1. **`load` and `store` must not be `memcpy`.** The note said they are, and that it costs nothing.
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
   Its opposite is `SNK_OUT` (`core/base.hpp`): never inlined, and rarely called. Every operation on big integers has it, as a loop over small ones pays for a call that is not marked.
9. **Section 7's list of C's functions** needs `memchr`, `malloc` and `free`, and `bcmp`, which clang
   makes of some `memcmp`. A distribution's hardening (`_FORTIFY_SOURCE`, the stack protector) adds
   symbols of its own, so the test turns it off.

Awkward, with no change proposed: an address is `n` bytes on, so an array of digits needs its own
`from(d, i)` and `onto(d, i)`; a view that holds a small word's digits cannot point into itself, so
its reader passes them (`view_span`); structs are filled field by field.

## Measured

Instructions per operation (callgrind, x86-64, `-O2`), the runtime before these parts (deaa50b)
against them. Most of 77 workloads are equal or lower; the digits are of 30 bits.

| | gcc 13 | clang 18 |
|---|---|---|
| sum of two ints of 3 digits | 471 → 468 | 446 → 431 |
| product, 1,000 by 1,000 digits | 4.73M → 4.57M | 4.01M → 3.71M |
| division, 40 by 10 digits | 5,871 → 5,808 | 5,769 → 5,597 |
| division, 5,000 by 1,000 digits | 35.7M → 32.7M | 30.7M → 26.7M |
| `^` of 10 digits | 1,285 → 500 | 1,193 → 500 |
| `a / b` of 10 digits | 2,326 → 1,117 | 2,228 → 1,160 |
| `upper()` of 48 characters, not ASCII | 6,417 → 3,835 | 4,698 → 3,605 |
| `repr()` of the same | 6,712 → 3,220 | 4,857 → 2,978 |
| a new str of 71 bytes | 600 → 427 | 343 → 343 |
| `s[i]` in 960 characters, not ASCII | 605 → 462 | 497 → 418 |
| `s += t`, 50 times in place | 22,991 → 23,032 | 23,490 → 23,495 |
| `split(" ")` into 13 | 3,700 → 3,691 | 3,982 → 4,091 |
| `replace`, 7 matches | 1,366 → 1,358 | 1,344 → 1,402 |
| gcd of 40 digits | 53,691 → 49,964 | 54,964 → 51,600 |
| gcd of 100 digits | 230,834 → 216,192 | 220,439 → 210,157 |
| `find` in bytes | 140 → 150 | 153 → 160 |

The largest increases left are `find` in bytes, and `replace` and `split` with clang (the integers'
rows are of the same code, measured against 7a1c012). Wall-clock times vary by 10 to 30% between runs
on the machine used; in alternated runs `find` in bytes took 0.5 ns more with GCC and the same with
clang.

The texts of numbers, nanoseconds per operation (the smallest of 20 runs, alternated with the runtime
before them), and the size of a program linked statically:

| | gcc 13 | clang 18 |
|---|---|---|
| `repr` of a random double | 292 → 108 | 329 → 94 |
| `repr` of an amount with cents | 129 → 81 | 151 → 60 |
| `format(x, ".2f")` | 193 → 97 | 180 → 123 |
| `format(n, ",")` | 192 → 79 | 147 → 86 |
| `float()` of 17 digits | 201 → 51 | 285 → 55 |
| `round(x, 2)` | 1,801 → 28 | 1,776 → 35 |
| `f"{x:.30f}"` | 100 → 101 | 102 → 115 |
| `f"{x:.2f}"`, x to 1e308 | 181 → 165 | 113 → 215 |
| static program, bytes | 1,620,406 → 1,467,162 | 1,617,946 → 1,456,278 |

What got slower is the printing of integers of hundreds of digits (`.2f` of 1e200), which
`std::to_chars` reads from 100 KB of tables. For a Cortex-M4 at `-Os` the unit and its tables take 9 KB.

## Tested

`tests/runtime_test.py` passes with clang and gcc, with `--sanitize` and with `--gc-mini`; so do the
golden files and `tests/system_profile_test.py` (clang, gcc). With gcc `tests/notices_test.py` failed
then, as it did before these parts, on a warning of `snprintf` in code that has been replaced since. The corpus
gives CPython 3.14's results with clang and gcc in the header form and with clang 18 in the module
form.

The CI's full set passes on 259cbaa but for a test of the compiler's own that the branch merged there
had: so MSVC in both forms, Emscripten (the corpus, and `tests/system_profile_test.py`), the
sanitizers and the stress modes. The boards of
[consoles.md](consoles.md) are built with the core (`tests/mcu_build_test.py`).

The texts of numbers agree with `std::to_chars` and `strtod` on millions of random doubles and on every power
of two and ten (clang, gcc, 32-bit x86, and without a 128-bit type), and with CPython 3.14 on
250,000 random calls of `format`, `round` and `float`. `tests/runtime/number_text.cpp` and
`tests/cases/number_text.py` keep a part of both.

The hashes agree with CPython 3.14's on 337,000 random numbers, texts, bytes, tuples and frozensets (clang under
the sanitizers, and 32-bit x86); `tests/cases/hashes.py` keeps a part.
