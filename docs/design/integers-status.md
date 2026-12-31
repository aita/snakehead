# Integers: where the work stands

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25).

A note for
whoever picks up big integers next: what is built, what is left, three choices that were
accepted, and how the work was checked. The design and its record are
[integers.md](integers.md); this note only points into it.

## Built

C9a, C9b, C9c and eager freeing, since 0.2.0: integers.md "What C9a, C9c and C9b
built" and section 7. The last steps were:

- `// % << >>` on machine integers where I2 proves the range, raw locals' `//= %= <<= >>=`,
  `ord()`'s range and rule 3's `%=`, `//=`, `>>=` (`tests/cases/int_machine_ops.py`).
- `range()` past 64 bits: a raw counter only where its values stay 64-bit, a large step
  counted by steps (since replaced by `RangeLoop`, below), a constant-expression step
  (`tests/cases/int_big.py`).
- The host boundary: a virtual method's `std::int64_t` is `i64` in its stub
  (`tests/hosts/tables`, `Shelf::grow`).
- A dict key's hash no longer makes an `Int` (it allocated past the small range, which broke a
  host lookup's no-allocation contract), and clang 18's lost vtable of a module's host class
  (`docs/hosts.md`).
- `**` with a constant exponent on machine integers (`snakehead::pow64`,
  `tests/cases/int_machine_ops.py`).
- `range()` past the 64-bit edge: a counter that is not raw counts from its base, exact; a raw
  one whose bound is past 64 bits when its loop starts runs as a `RangeLoop`, its body lowered
  twice, exact too (`tests/cases/int_range_edge.py`)
  (`tests/runtime/int_release.cpp`, `int_word.cpp`).
- `super().m()` of a host class's method, a host call to the host's own (`tests/hosts/tables/ledger.py`,
  SPEC.md 5.2 B18).
- `snakehead::RangeLoop` (section 8): a `range()` whose bound may be big, exact past 64 bits
  through one body. In a generator a raw counter ends with an OverflowError at the 64-bit
  edge, by decision, measured
  (integers.md, the `range()` item).
- WebAssembly and arm64 (integers.md, "Not measured, not verified"): a constant past 64 bits
  keeps its sign on 32-bit targets, a Python `HUGE` is escaped (`tests/cases/int_bits.py`).
- `int.bit_length()` (native and VM), which `math.isqrt` now uses (3.9 s to 46 ms at 256k bits).
- With clang 19 and 20 a host header that includes the runtime's headers builds in the module form
  (not where the host has its own `main`):
  the runtime module is attached to the global module (`runtime/modules/snakehead.cppm`), the
  standard headers in the same linkage specification (in the global module fragment, an
  importer's instantiation lost their operators: clang 19, measured); clang 18 keeps the
  header-form fallback (it fails to merge a class with inline virtual members).
- Division past CPython's threshold is its recursive division, and `math.gcd` is Lehmer's
  algorithm in the runtime: both now at or below CPython's time
  (`tests/modules/int_divide_big`).
- Parallel assignments give back old values (`a, b = b, a + b`: 1.66 s to 0.58 s for 200000
  rounds, section 7; `tests/cases/int_eager.py`).
- A `u64` dict key at or above 2**63 hashes as the int it is, not as the negative `int64` its
  bits read as (`tests/runtime/int_release.cpp`).

- What a program pays by default, on loads a host drives (integers.md section 9): masked arithmetic in 64 bits that
  wrap, the slow paths out of line, small functions inlined; random programs against CPython
  (`tests/int_fuzz_test.py`).

## Left, smallest first

1. **Not measured**: the speed with MSVC (CI builds and tests with it), several heaps. Clang 19.1 was measured: it emits a module host class's vtable, so the key
   function that clang 18 cannot link builds with it (`docs/hosts.md`); the whole corpus in
   the module form gives CPython's output with clang 19.1 (`tests/corpus_test.py --modules`). arm64, 32-bit WebAssembly and
   numbers of tens of thousands of digits were measured (integers.md, "Not measured, not
   verified"): three faults found there are fixed.
2. **A loop growing a large int** by `x = (x << k) | y` takes 1.45 times CPython's time
   (53 ms against 36 at 400k bits; 195 ms before): what is left is the collector zeroing each
   new cell, which a big int's digits do not need.

Found while merging the VM work, outside big integers, each with a test that holds it:

- **A `@property` getter's result was not inferred** (a getter is read, never called): fixed, a
  read of one without hints is inferred as a call of it with no arguments.
- **A host header that includes the runtime builds in the header form only**, but with clang 19 and 20
  (above): `snakehead build
  --cxx-modules` builds such a program in the header form, with a note, and `snakehead emit cpp
  --modules` says why it cannot (`docs/hosts.md`; `tests/corpus_test.py`, RUNTIME_HEADER_HOSTS).
  A module form of it would mean writing the host as a C++ module.

## Building and checking here

The compiler needs OCaml 5 (`List.find_index`): `PATH=/opt/ocaml5/bin:$PATH
OCAMLPATH=/opt/ocaml5/lib/site dune build`. `runtime/tests/gc/build.py` needs setuptools, which
the Python 3.14 used for the suites lacks: run it with a Python that has it.

## Accepted

Each was written in integers.md as settled or proposed; all three were accepted as written
(December 2026).

- **Rule 3's two widenings** (2.6, the paragraph after "This is wider than 3.3's sentence";
  point 7): `ord()` is `[0, 0x10FFFF]`; an augmented assignment whose value has a range
  whatever `v` is counts as a base definition, and `//=` by at least 1 and `>>=` by at least 0
  add 0 to the hull instead of being counted. They make `h = (h * 31 + ord(c)) % M` and
  `k //= 3` in a loop machine integers. Rejecting them leaves those tagged; nothing else
  depends on them.
- **Point 9, the host conversion's text** (section 6): one text,
  `OverflowError: int too big to convert`, since a host's `int` is always `std::int64_t`. The
  alternative is the text of a C `long` (`Python int too large to convert to C long`), which
  CPython's binding gives for 11 of its 29 conversions.
- **Parameters and fields stay tagged; no `i128` local** ("What C9a, C9c and C9b built",
  the machine-integer item): a machine parameter would need whole-program ranges and change the
  C++ signature overrides and host calls share; a program declares `i64` where it wants one.

## How it was checked

Every change was merged after the whole set below passed (about an hour; with CPython 3.14
first on `PATH`). CI runs the suites now ([internals.md](../internals.md), "The CI"):

```bash
for t in golden runtime checks warnings escapes notices reuse cycles debug ffi vm gc_mini cli rejects expect infer_roundtrip ranges spdx; do python3 tests/${t}_test.py; done
```

```bash
for f in "" --modules --assert-ranges --poison-freed --release; do python3 tests/corpus_test.py $f; done
```

```bash
python3 runtime/tests/gc/build.py
```

and `tests/mypy_test.py` with mypy for 3.14. Don't rebuild the compiler while a corpus run is
going: the run reads `_build/default/compiler/ocaml/src/cli/main.exe` and fails on a half-written one.
