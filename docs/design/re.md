# The module `re`

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

The design of `stdlib/re/`, for Snakehead 0.3. **Decided** marks what the owner decided;
the rest was proposed, with the questions of section 8. What a program sees of the module is in
[stdlib.md](../stdlib.md).

## 1. Sources

- **Decided:** the parser and the compiler are CPython 3.14's (`Lib/re/_parser.py`, `_compiler.py`,
  `_casefix.py`, `_constants.py`), ported; the code they make equals CPython's, word for word.
- **The engine** is a port of CPython's `Modules/_sre/sre_lib.h` (3.14.6), with one idea of PyPy's
  `rsre` (`rsre_utf8.py`): positions are opaque to the matcher, so it can walk UTF-8. Why not rsre
  as the whole:
  - what a group holds after a failed alternative or a repeat is decided by the order in which
    marks are saved and restored. rsre does this another way (marks are an immutable list, a repeat
    enumerates its results), so its groups can differ from CPython's in such patterns. A port of
    the same steps gives CPython's answers, the odd ones included.
  - rsre makes an object for each repeat, branch and mark it meets, which its JIT removes and a
    compiled engine would pay for. `sre_lib.h` pushes a context on one stack and pops it.
  - on the C stack both are safe for a long text: rsre calls itself as deep as the pattern is
    nested, `sre_lib.h` not at all.

  Both sources were read (CPython at v3.14.6, PyPy at ebc4205d51a6). The licence is CPython's, with
  Secret Labs' notice.

## 2. Files

| File | What |
|---|---|
| `stdlib/re/__init__.py` | the module's functions, `Pattern`, `Match`, `RegexFlag`, the cache |
| `stdlib/re/_constants.py` | `PatternError`, the opcodes and flags |
| `stdlib/re/_parser.py`, `_compiler.py`, `_casefix.py` | a pattern to code, a template to its parts |
| `stdlib/re/_engine.py` | the code made ready to run, the matcher, the search |
| `runtime/include/snakehead/re.hpp`, `runtime/src/re.cpp` | what reads a text's bytes and the Unicode tables |

The parser's tree is `(op, av)` pairs in CPython, `av` of seven shapes. Here it is one class,
`Item`, with a field for each part; `SubPattern` is as CPython's.

## 3. How a text is read

A str is UTF-8 and its positions are code points (builtins.md, "str"). The engine never uses a
code point index:

- A position inside the engine is a **byte offset**. Reading at one is a load and a test of
  `c < 0x80`; only a byte above that is decoded, and only where the text is a str. Stepping back
  (a repeat giving back a character, a lookbehind) walks over continuation bytes.
- So one engine, compiled once, serves ASCII strs, other strs and bytes; the test above is the one
  branch that differs, and it is predictable. (CPython compiles its engine three times.)
- `pos` and `endpos` become byte offsets when a match starts. A `Match` keeps byte offsets: `group()`
  copies the bytes between two of them, and `start()`, `end()` and `span()` count code points when
  they are asked, through the str's index (at most 63 characters and a binary search; nothing for
  an ASCII str).
- The checks of a length (`the text is shorter than the pattern`) compare a number of characters
  with a number of bytes. They only reject early, and a character has at least one byte, so they
  stay right.

The bytes are read by inline C++ of the runtime (`@cpp`), without a bounds check, each after the
engine's own test of the end. A text is held as a reference to its object and an offset, never as a
raw pointer, so a collector that moves objects may run between two reads.

## 4. How a pattern runs

- **The code is linked into nodes** when a pattern is compiled: an object for each instruction, with
  its operand, its limits and the node after it as fields. A step is then a load of a field. A list
  of code words costs a bounds check and three loads for each word. Measured (release, clang 18,
  30 literals and sets one after the other, in a prototype of the loop): nodes 3.9 ns an
  instruction, a list of code words 5.9 ns. (CPython's engine: 6.5 ns, but its call and its `Match`
  are in that number, so it only shows the order.)
- **Linking may join.** Literals in a row are one node, compared as bytes. A set is a table
  of 256 bytes, and its code is read only for a character that is not a byte of its own. What a
  repeat of one character runs is a loop for its kind (a literal, a set, any). A pattern with a
  literal prefix is searched for with the runtime's byte search, one with a first set by a loop
  over its table; the first bytes are found for more patterns than CPython's compiler does it for
  (`(?i)abc`, alternatives), and an alternative whose first byte does not fit is not entered.
- **The stack.** `sre_lib.h`'s contexts are objects in a chain, used again when they are left; the
  saved marks are a list of ints. Nothing recurses with the text's length.
- **Interrupts.** The loops of a standard module have no interrupt check (exceptions.md, "Interrupt
  checks"), so the matcher makes one of its own every 4096 instructions, as CPython's does. A
  `KeyboardInterrupt` leaves the engine as any exception does.
- The dev profile does not optimise, and the engine is a loop over instructions: it will be many times
  slower there. If the measurement of step 4 confirms it, the module should be built with `-O1` in
  the dev profile too, as the runtime could be (question 5).

## 5. What a typed program sees

`Pattern[S: (str, bytes)]` and `Match[S: (str, bytes)]`, with typeshed's signatures:

| typeshed | here |
|---|---|
| `compile(str) -> Pattern[str]`, `compile(bytes) -> Pattern[bytes]`; a `Pattern` is given back | the same |
| `search`, `match`, `fullmatch` `-> Match[S] \| None` | the same |
| `group()`, `group(0)`, `m[0]` `-> S` | the same |
| `group(n)`, `m[n]` `-> S \| Any` (`MaybeNone`: a group that took no part is None) | question 1 |
| `group(a, b, ...)`, `groups()` `-> tuple[S \| Any, ...]`, `groupdict() -> dict[str, S \| Any]` | the same type inside |
| `findall -> list[Any]` | question 2 |
| `split -> list[S \| Any]` | as `group(n)` |
| `sub(repl: S \| Callable[[Match[S]], S], ...)` | the same |

The language needed, for these signatures (each done, but for the overloads):

1. `bytes` as a constraint of a type parameter, and in a union;
2. a generic class's instance in a union (`str | Pattern[str]`);
3. a `Callable` in a union (`str | Callable[[Match[str]], str]`);
4. overloaded methods (`group`, `groups`, `__getitem__`);
5. `bytes` and tuples stored as `Any` (`findall` of a pattern with two groups or more).

Until methods can be overloaded, the compiler sends `group()`, `group(0)` and `m[0]` to
`Match._whole`, `group(a, b, ...)` to `Match._several` (`Check.match_group`), and `findall()` and
`split()` of a pattern whose groups it knows to `Pattern._findall_texts`, `_findall_groups` and
`_split_texts` (`Check.re_find`): each has its result's own type.

## 6. Smaller points

- **Errors**: `PatternError` (`error`) with `msg`, `pattern`, `pos`, `lineno`, `colno`, CPython's texts.
- **`re.LOCALE`** (bytes only): a program's locale is C's, whose letters are ASCII's.
- **`\N{NAME}`** needs `unicodedata`, which is not supported: a `PatternError` that says so.
- **`FutureWarning`** ("Possible nested set") is not given: there is no `warnings` module. **`re.DEBUG`**
  prints the tree and the code as CPython does.
- **The cache** is a dict of 512 entries for str patterns and one for bytes, the oldest dropped, as
  CPython's larger one does. (CPython's second, of 256, saves it moving an entry to the end.)
- **A constant pattern compiled with the program**: later, and optional. The parser and the compiler
  run once for each pattern (step 4 measures them). Snakehead's compiler is in OCaml and these
  modules are in Snakehead, so it would need a second port or the VM inside the build.

## 7. Steps

1. Parser and compiler, their code equal to CPython's over the patterns of `test_re.py` and
   `re_tests.py`. 2. The engine. 3. The module. 4. CPython's `test_re` on both paths, a random
   differential test with a reducer, the benchmark. 5. The modules that wait for `re`.

## 8. Questions

Answered: all five as recommended; the first is a rule for every `T | Any` (types.md).

1. **`group(n)`'s type.** mypy lets a program write `m.group(1).upper()` and `m.group(1) is None`
   alike.
   (a) *Recommended:* the type `S | MaybeNone`, held as `S | None`; where an `S` is needed it is read
   as one with a check, as a narrowed field is read today (SPEC.md 4.3 rows 10 and 11), so a None
   there is CPython's `AttributeError` or a `TypeError`. It is a compiler change (a mark on an optional
   type), and typeshed has other such results. (b) `S | None`: no change, but
   `m.group(1).upper()`, the usual way to write it, is then a compile-time error.
2. **`findall`'s type.** (a) *Recommended:* `list[Any]`, and where the pattern is a literal in the call
   the compiler counts its groups and gives `list[str]` or `list[tuple[str, ...]]`, which is narrower
   than typeshed's and never wrong. (b) `list[Any]` alone: each item must be narrowed, and
   `print(re.findall(r"\d+", s))` is an error.
3. **The five gaps of section 5**: done on this branch, a commit each, or by whoever works on the
   checker? *Recommended:* here, at the start of step 3.
4. **The engine from `sre_lib.h`** rather than from rsre (section 1).
5. **Optimising the module in the dev profile** (section 4): decided after step 4's numbers.
