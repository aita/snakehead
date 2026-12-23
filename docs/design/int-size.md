# The size of `int` as an option (proposal, nothing built)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). It extends
"Turning big integers off" of [integers.md](integers.md); section 6 is the text it would put in SPEC.md.

`--int big | native | 64 | 32`, and `build(int="big" | "native" | 64 | 32)` in the project file:

| value | `int` is |
|---|---|
| `big` (default) | Python's, of any size: nothing changes |
| `64` | 64 bits that wrap: today's `--no-bigint` |
| `32` | 32 bits that wrap |
| `native` | 32 on a target whose pointers are 32 bits, 64 elsewhere, and 64 on WebAssembly, whose arithmetic is |

`--no-bigint` and `build(bigint=False)` mean `native`: on every target they are supported on today that
is 64, as now. Both options together are an error unless they agree.

**Why.** On the GBA's ARM7TDMI ([consoles.md](consoles.md), section 6), in cycles: an `Int` of any
size takes 76 for `+` and 206 for `*`, 64 bits that wrap 16 and 129, 32 bits 4 and 4. A `list[int]`
halves.

## 1. The rule

**An int of N bits wraps as `iN` does, and raises nothing in arithmetic. A conversion that cannot give
the value raises, as today.** Only N changes: SPEC.md 3.3's item on `--no-bigint` is written for 64 and
becomes one for N.

| | with `32` |
|---|---|
| `+ - * // % ** << >> & \| ^ ~`, unary `-`, `abs`, `divmod`, `pow`, `sum`, `round(n, -k)` | modulo 2\*\*32, signed; a shift by 32 or more is 0 or -1 |
| a literal past 2\*\*31 - 1 | a compile-time error, as one past 64 bits is now; the hint names `u32(0x...)` and `i64(...)` |
| a constant expression that wraps | folded wrapped, with item 20's `cpython-diff` warning |
| `int()` of a float, `round`, `floor`, `ceil`, `trunc` out of range | `OverflowError` |
| `int(s)` of a str past 32 bits | `ValueError` ("int() result does not fit in 32 bits") |
| `int(x)` of an `i64`, `u64` or `u32` that does not fit | `OverflowError`, as `int(u64)` above 2\*\*63 - 1 is now |
| `i64`, `u64` | unchanged: 64 bits on every target; an int beside one is widened |
| `str`, `repr`, formatting | of the value; `f"{n:x}"` of a negative one is `-...`, as CPython's |
| `math.factorial`, `comb`, `perm`, `gcd`, `lcm` | CPython's value modulo 2\*\*32, with item 11's reserve on `lcm` |
| `len()`, `range()`, an index | an int; a container of 2\*\*31 elements cannot exist where pointers are 32 bits, and on a 64-bit target `len()` past it raises `OverflowError` |
| `range()` counters | counted in 64 bits, so that `stop + step` cannot wrap; each value fits |

Three have no obvious answer:

- **`hash()`** is an int, and CPython's is 61 bits. Proposed: what CPython itself gives on a 32-bit
  machine, the value modulo 2\*\*31 - 1 for numbers, and the low 32 bits of a str's. Dicts and sets keep
  their 64-bit hashes, which no program sees, so their order does not change.
- **`time.perf_counter_ns()`** and the other `_ns` clocks pass 2\*\*31 after 2.1 seconds. Proposed:
  a compile-time error with `32`, naming `perf_counter()`. Wrapping would be silent, and an
  `OverflowError` two seconds into a program is worse than an error when it is built.
- **`id()`** is a number the runtime gives out in turn: it raises `OverflowError` past 2\*\*31,
  which takes that many objects asked for it.

## 2. The compiler

`Syntax.Int_mode.bigint`, a bool, becomes `Int_mode.size : Big | Bits of int`. It is read in 57 places:

| kind | places | with 32 |
|---|---|---|
| the option carried: command line, project file, defines, build key, HIR JSON | 7 | carry the size |
| literals, folding, their warnings | 13 | fold modulo 2\*\*N; the error and the warning say N |
| ranges: what does not fit is no longer known | 4 | `within` N bits, not 64 |
| conversions into int that can fail | 10 | `i64` and `u32` join `u64` |
| the formal interpreter's wrap | 1 | `wrap_fixed` of N |
| "only a big int does this" (allocation, tags, barriers, eager freeing) | 22 | nothing: true of any fixed size |

**What a search for the flag does not find** is the larger risk: 24 lines in the checker, the
lowering and the VM's generator write the 64-bit limits themselves, and every `Int64` that holds an
int's value relies on OCaml's own wrap at 64. One function, `Int_mode.wrap : int64 -> int64`,
applied where an int operation is folded, makes the second kind visible.

**Machine integers.** Where a range is proven the lowering writes `std::int64_t`. On a 32-bit core
that would lose the gain, so with `32` it writes `std::int32_t`; the proofs are the same.

**The verified range rules.** `ranges_ok (big : bool)` (formal/theories/Ranges.v) states its theorem
for an int of any size and for one that wraps at 64. `big` becomes the size, and the proof has to be
done for the N bits. Until it is, the check of the ranges can only be left out with `32`, and the
gate has to count that.

## 3. The runtime

- **One macro**, `SNAKEHEAD_INT_BITS`: 0 for `big`, else 64 or 32; `SNAKEHEAD_BIGINT` stays, as
  `SNAKEHEAD_INT_BITS == 0`. The class of `int.hpp`'s second branch takes its storage type from it.
  Its `value()` stays `std::int64_t`, so that the callers that read an int need no change; those
  that make one from a 64-bit value (`Int(std::int64_t)`, implicit today) do, since it would drop
  bits in silence: with `32` that constructor becomes explicit, and the C++ compiler lists them.
- **Agreement.** The generated header has `static_assert(snakehead::int_bits == N)`, which catches a
  program compiled for another size than its runtime's headers. For a runtime or a host library
  compiled apart, `run_main` refers to a symbol named after the size, so a mismatch does not link.
- **Hosts** see no difference: an `int` crosses as `std::int64_t`. Into the program one that does
  not fit raises `OverflowError`. `snakehead.ffi` does the same for `long long` and `size_t`.

## 4. The VM

**Today it does not refuse `--no-bigint`, and gives another answer:** `snakehead vm --no-bigint --run` of
`n * n` for 2\*\*40 prints 1208925819614629174706176 where the C++ path prints 0, because the image does
not say what it was made for. And `runtime/vm/vm.cpp` built with `SNAKEHEAD_BIGINT` 0 has an `iv()` that
calls itself. So the first step is a bug fix, whatever is decided here.

- The image's header says the int's size, and a VM built for another refuses it.
- One VM has one size: a second in the same binary would double its int instructions.
- Its registers stay 64 bits, which they share with floats, so `32` saves it no RAM and little time.
  Proposed: the VM does `big` and `64`; `32` is an error of `snakehead vm` until someone wants it.

## 5. Modules, tests, order of work

**One size a program.** It is part of the build key of every object, the runtime's included.
`snakehead cpp` alone does not know its target: `--int native` needs a number there, which a board's
build gives (`runtime/mcu/build.py`).

**HIR JSON** has `"int": "big" | "wrap64"`; `"wrap32"` is a new value, and the format's version goes up.

**Tests.** The programs of `tests/expect/no_bigint` with `32` on the 64-bit host, each with its own
expected output; the corpus with `32`, where a program that differs from CPython must have a warning
or be listed with its reason (29 of the 592 programs of `tests/cases` write `2**31`, 4 write
2147483648); `runtime/mcu/check.py --int 32` on the GBA.

**In this order,** each its own commit:

1. The VM refuses an image of another size, and its recursion fixed.
2. The option with `big`, `64` and `native`, `SNAKEHEAD_INT_BITS`, the assertions: no program changes.
3. `Int_mode.wrap` through the folding and the ranges, still at 64: golden files unchanged.
4. `32` in the runtime, then in the compiler, with the tests above.
5. The proof of the range rules for N bits.

## 6. SPEC.md

**3.3, the item "With big integers off"**, its first sentence and what follows from it:

> - **[Proposed]** **With a fixed size (`--int 64`, `--int 32`, `--int native`), `int` is an integer
>   of N bits whose arithmetic wraps modulo 2\*\*N**, as `iN`'s does, and never raises
>   `OverflowError` (8.1 item 20). `native` is 32 where the target's pointers have 32 bits and 64
>   elsewhere, WebAssembly included. A shift's count of N or more gives the wrapped value. A literal
>   that does not fit in N bits is a compile-time error. A conversion that cannot give the value
>   raises: `int()` of a float, a str or a fixed-width integer, `round()`, `math.floor`,
>   `math.ceil`, `math.trunc`, and an int a host gives. With 32 bits `hash()` is what CPython gives
>   on a 32-bit machine, and the clocks in nanoseconds are a compile-time error.

**3.3, "Big integers can be turned off by a build option"**: "(`--int`, and `build(int=...)`;
`--no-bigint` and `build(bigint=False)` are `--int native`)" in place of "(`--no-bigint`, and
`build(bigint=False)` in the project file)".

**8.1 items 11 and 20, and the warnings' item 20**: "64" becomes "N" and "2\*\*64" becomes "2\*\*N",
with 64 in the examples.

## 7. To decide

1. `hash()` as a 32-bit CPython's, or the 61-bit value's low 32 bits?
2. The `_ns` clocks: a compile-time error, or an `OverflowError` when the value no longer fits?
3. Is the VM without `32` enough?
4. May `32` be used before its range rules are proven?
