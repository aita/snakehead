# The size of `int` as an option

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25).

This note extends
"Turning big integers off" of [integers.md](integers.md); the rules are SPEC.md 3.3 and 8.1 item 20.

`--int big | native | 64 | 32`, and `build(int="big" | "native" | 64 | 32)` in the project file:

| value | `int` is |
|---|---|
| `big` (default) | Python's, of any size |
| `64` | 64 bits that wrap |
| `32` | 32 bits that wrap |
| `native` | 32 on a target whose pointers are 32 bits, 64 elsewhere, and 64 on WebAssembly, whose arithmetic is |

`--no-bigint` and `build(bigint=False)` mean `native`. `--int` and `--no-bigint` together are an error
unless they agree.

**Why.** On the GBA's ARM7TDMI ([consoles.md](consoles.md), section 6), in cycles: an `Int` of any
size takes 76 for `+` and 206 for `*`, 64 bits that wrap 16 and 129, 32 bits 4 and 4. A `list[int]`
halves.

## 1. The rule

**An int of N bits wraps as `iN` does, and raises nothing in arithmetic. A conversion that cannot give
the value raises.** Only N differs between the sizes.

| | with `32` |
|---|---|
| `+ - * // % ** << >> & \| ^ ~`, unary `-`, `abs`, `divmod`, `pow`, `sum`, `round(n, -k)` | modulo 2\*\*32, signed; a shift by 32 or more is 0 or -1 |
| a literal past 2\*\*31 - 1 (`-2147483648` is one that fits), an Enum member's value or its `auto()` | a compile-time error; the hint names `u32(...)` and `i64(...)`, in which it may stand |
| a constant expression that wraps | folded wrapped, with item 20's `cpython-diff` warning |
| `int()` of a float, `round`, `floor`, `ceil`, `trunc` out of range | `OverflowError`, which the program can catch |
| `x in xs`, `d[x]`, `xs.count(x)` of an `i64` or `u32` that does not fit | that of a value that is not there, as with a `u64` |
| `range()` whose span or count does not fit, though its values do | runs as CPython's: counted on 64 unsigned bits |
| `random.randint`, `randrange`, `randbytes` | CPython's values, for spans past an int too |
| `random.getrandbits(k)` | `OverflowError` for `k` above 31 (63 with `64`), whatever the draw: a number of `k` bits has no sign |
| `int(s)` of a str past 32 bits | `ValueError` ("int() result does not fit in 32 bits") |
| `int(x)` of an `i64`, `u64` or `u32` that does not fit | `OverflowError` |
| `i64`, `u64` | 64 bits on every target; an int beside one is widened |
| `str`, `repr`, formatting | of the value; `f"{n:x}"` of a negative one is `-...`, as CPython's |
| `math.factorial`, `comb`, `perm`, `gcd`, `lcm` | CPython's value modulo 2\*\*32, with item 11's reserve on `lcm` |
| `len()`, an index | an int; `len()` past 2\*\*31 - 1, possible on a 64-bit target only, is an `OverflowError` |
| `hash()` | what CPython gives on a 32-bit machine: a number's modulo 2\*\*31 - 1, the low 32 bits of another's |
| `time.perf_counter_ns()` and the other `_ns` clocks | a compile-time error that names `perf_counter()`: they pass 2\*\*31 after 2.1 seconds. One taken as a value (`clock = time.perf_counter_ns`) compiles, and faults when it no longer fits |
| `id()` | a number the runtime gives out in turn: `OverflowError` past 2\*\*31 |
| `fractions.Fraction`, `float.as_integer_ratio()` | an operation whose products may pass an int: `OverflowError`, not what wraps |
| `datetime.timedelta` with `64` | up to 2\*\*63 microseconds, 106 million days: `OverflowError` past that, and `timedelta.max` is less than CPython's |
| `datetime`, `base64`, `binascii`, `snakehead.log` | a compile-time error: they compute past 32 bits (a record's time is in nanoseconds). `statistics` and `ipaddress` are with `64` too: they need ints of any size |

A set's order is CPython's by the hashes a program sees, so with `32` it is what those of a 32-bit
machine give, and a set of strs may have another order than with 64. A `dict` is in order of insertion.

## 2. The compiler

`Syntax.Int_mode` holds the size (`Big | Bits of int | Native`). Whatever folds an int or asks
whether one fits goes through its `wrap` and `fits`: OCaml's own 64-bit wrap is no longer relied on.

- **Machine integers.** The counter of a `range()` is a `std::int64_t`, with `32` a `std::int32_t`
  (`Cnames.raw_int`), without which a 32-bit core would gain little. All other arithmetic is on the runtime's `Int`, which wraps:
  only with `big` does a proven range choose a machine integer (`Lexpr.machine64`, `Cpp_shape.place`), so with a
  fixed size a wrong range could not give a wrong result of an operation.
- **Fixed widths wider than an int** (`i64`, `u64`, and `u32` with `32`: `Hir.past_int`) are read by
  their own value in comparisons, printing, formats, `/`, `hash()` and `float()`, and checked where
  they become an int.
- **HIR JSON** says `"int": "wrap32"`.

## 3. The runtime

- **One macro**, `SNAKEHEAD_INT_BITS`: 0 for `big`, else 64 or 32; `SNAKEHEAD_BIGINT` is
  `SNAKEHEAD_INT_BITS == 0`. The fixed-size `Int` of `int.hpp` stores an integer of that size.
  Its `value()` is `std::int64_t` for each, so code that reads an int is the same. With `32` the
  constructor from `std::int64_t` is explicit, since it would drop bits in silence: code says
  `Int::fit(v)` (`OverflowError`) or `Int::wrapped(v)`.
- **One size a program.** It is part of the build key of every object, the runtime's included, and the
  generated `main` has `static_assert(snakehead::int_bits == N)`. **A runtime or a host library compiled apart,
  for another size, does not link:** the runtime defines a name that says its size
  (`snakehead_int_has_32_bits`), and each object of the header form refers to its own (`int.hpp`; under
  MSVC `detect_mismatch`). A file compiled without `SNAKEHEAD_NO_MODULES` refers to none and is not covered.
  A microcontroller's build compiles everything at once and leaves that out.
- **Hosts** see no difference: an `int` crosses as `std::int64_t`. One that does not fit raises
  `OverflowError` on its way into the program. `snakehead.ffi` does the same for `long long` and `size_t`.
- `snakehead cpp` alone does not know its target: `--native-bits 32` says what `native` is, and a
  board's build gives it (`runtime/mcu/build.py`).

## 4. What has no fixed size

- **The register VM** has `big` only; `snakehead vm` refuses another size. An image does not say
  what it was made for, and the VM's registers are 64 bits, shared with floats, so 32 would save it no
  RAM.
- **`--assert-ranges`** is of `big`. The range rules themselves are verified for every size: the theorem behind them
  (`ranges_sound`, formal/theories/Ranges.v) has the number of bits as a parameter, and `snakehead-formal check --int 32`
  checks each function's ranges by it, as CI does for every test program. The formal interpreter has `big` and 64 only.

## 5. Tests

- `tests/int_size_test.py`: each operation on values around the edges, computed, folded and in place,
  against CPython's result modulo 2\*\*N; the programs of `tests/int_size`, whose values fit and whose spans,
  products and hashes would not, against CPython's own output; the conversions, wide widths, `hash()`; the errors; that sizes do not link together.
- `tests/int_fuzz_test.py --int 32` (and `64`): random programs, against CPython with each operation's result
  taken modulo 2\*\*N.
- `tests/int_word_fuzz_test.py`: the same at the edges of a machine integer, with each size and `big`: sums, counters and
  products that end there, constants folded past it, divisors that wrap to 0, `len()`, conversions to and from the fixed widths and
  what they raise. Built with UBSan's traps, so that a machine integer too small for its range stops the program.
- `tests/formal_test.py --corpus`: every function's int ranges, checked by the verified rules with each size.
- `tests/corpus_test.py --int 32` (and `64`): the corpus with that size. `tests/int32_not_run.txt` and
  `int64_not_run.txt` list the programs whose output needs more than that many bits, each with its reason.
- `tests/mcu_build_test.py`: a GBA and a PlayStation build with an int of 32 bits.
