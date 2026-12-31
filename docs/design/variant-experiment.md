# A type of the runtime's own for unions: what std::variant costs, measured

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-31). Clang 18, Linux x86-64, four processors.

**The answer: worth it for the time to compile, and for the memory of objects that hold unions of classes. Other
programs do not run faster, and machine code does not get smaller.**

## What std::variant costs

The checker of python_of_ocaml, 180 units and 92.5 MB of C++:

| | |
|---|---:|
| `std::variant<...>` written out | 49,004 times, 26.8 MB (29%) |
| different ones | 232, of up to 81 members |
| its instantiations, of one unit (`semantic.untyped`, `-O2`, no precompiled header) | 1.4 of 19.4 s |
| the header `<variant>` | 13 ms, once in the precompiled header |

- **The text is a matter of names.** 232 names do away with it, whatever the type is; that is another branch's work (`claude/05-codesize`).
- **The code that reads a union was good already**: `index()` is a load of one byte, and `get_if` after a test costs nothing.

## What was tried: `snakehead::Union` (`runtime/include/snakehead/union.hpp`)

1. **The member's index beside its bytes**, one class with nothing below it.
2. **The same, but in one word where it can be**: every member an object's address or a type without fields (None, an empty
   value class), eight at most. The index is in the address's low three bits, which a field's offset takes in, so a read costs
   what it did. The collector's trace is one test and one mark, whichever member is held; it stays exact.

`SNAKEHEAD_UNION_WORD=0` gives the first alone.

| | `std::variant` | 1 | 2 |
|---|---:|---:|---:|
| five units of the checker, `-O2`, precompiled header: seconds of processor, best of 2 to 4 | 39.9 | | 34.5 (0.87) |
| two small units, `-O0`, no precompiled header | 7.3 | 6.4 | 6.3 |
| release build (`-O3`, ThinLTO) of `format_parse`, once | 167 | 168 | 188 |
| machine code of the checker's units | 42.38 MB | | 42.32 MB |
| a tree of unions: evaluate, ms (median of 5) | 394 | 406 | 369 |
| ... build and drop | 143 | 136 | 126 |
| ... in lists | 572 | 552 | 417 |
| ... memory, MB | 270 | 263 | 183 |
| the lexer, ms (best of 3) | 377 | 382 | 387 |
| the whole checker, 63 programs, s (best of 3) | 4.25 | | 4.25 |

- The gain in compiling is of the front end. A release build with ThinLTO spends its time in the optimiser, and did not gain; these
  builds were timed once, with others running.
- In the checker, 40% of the places that name a union have it in one word, and it is no faster for it: its large unions have more
  than eight members, or a value among them.

The checker was measured with the runtime of its own branch (PR #14) and the same type. The tree of unions on this branch: evaluate 367 to 343 ms,
build 126 to 113, lists 511 to 332 (median of 5).

## Tests

- The compiled checker gives the OCaml's answer for all 2,734 programs of `tests/cases` and `tests/rejects`.
- 447 programs of `tests/cases` whose C++ has a union: 446 as CPython; `io_read_left` does not compile, before the change either.
- 72 of them about unions, `--stress`, and `--all-threads --stress`: as CPython. With the mini collector, moving: `generic_optional` crashes, before the
  change too; one that uses threads is not run there.
- `tests/runtime_test.py` passes. The rest of the tests was not run.

## Found on the way

- A class with virtual functions has the collector's header after its vtable, not at its address: the trace adds the offset of the member's class.
- A constructor by type must refuse a type the union does not hold: the runtime asks so whether an `int` is a member.
- With threads the word is read once, or the index and the address may be of two stores.

## Not worth going on with

- **Smaller machine code**, and **speed of unions of values** (`int | str | None`, `float | int`): the same within the noise.
- **Dropping `<variant>`**: 13 ms.

## Not done

- **Unions of more than eight classes in one word** (a further 14% of the checker's places): an object is 16-aligned in the collected heap, but one in a
  function's frame, or static, is not promised to be.
- The golden files are not written again (some 2,400 name `std::variant`), and `tests/golden_test.py` fails on this branch; nor is the port of the
  printer (`compiler/python/cpp/spelling.py`) changed.
- MSVC, GCC and WebAssembly were not built. `__type_pack_element` is clang's (GCC and MSVC need another spelling), and with 32-bit addresses every
  union is the first kind.
