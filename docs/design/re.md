# The module `re`

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). What a program sees of the module is in [stdlib.md](../stdlib.md).

The design of `stdlib/re/`. The questions of section 8 are answered.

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

- **The code is linked into nodes** at a pattern's first match (many are compiled and never used): an object for each instruction, with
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
- **A repeat knows what may follow it.** A greedy repeat of one character has the first bytes of the
  rest of the pattern, where they are known, and tries only the ends that one of them follows. If
  nothing it repeats is one of them, only the run's end can do: a search for `(\w+)@` that fails
  there goes on after the run, where CPython's tries each letter of the word (`Program.run`).
- **What a match runs in is kept** for the pattern's next call (`Pattern._states`): its contexts, its
  marks. A `Match` copies the marks, two groups' into its own fields and more into a list, and works out
  places when it is asked.
- **An assertion about one character or a text** (`(?<=\()`, `(?!ab)`) is tested in place, without a context;
  where it starts the pattern, the search tests it before it tries the rest.
- **The stack.** `sre_lib.h`'s contexts are objects in a chain, used again when they are left; the
  saved marks are a list of ints. Nothing recurses with the text's length.
- **Interrupts.** The loops of a standard module have no interrupt check (exceptions.md, "Interrupt
  checks"), so the matcher makes one of its own every 4096 instructions, as CPython's does. A
  `KeyboardInterrupt` leaves the engine as any exception does.
- **Speed.** `python bench/re/compare.py` times some fifty uses of the module against CPython, whose
  engine is C: in the release profile 0.6 of its time (geometric mean; clang 18, x86-64). Most ASCII
  ones take 0.2 to 0.9 of it; above it, to about 1.7, are a tokenizer's alternatives and texts beyond
  ASCII whose places are asked (a place in such a str is counted from
  its bytes). The register VM takes 9 times CPython's time.
- **The dev profile** does not optimise, and the engine is a loop over instructions: 8 times CPython's
  time there. So `re/_engine.py` is built with `-O1` in it too, which makes it 2.8 times
  ([stdlib-port.md](../stdlib-port.md), "Engines"; question 5).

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

The language needed, for these signatures (each is there):

1. `bytes` as a constraint of a type parameter, and in a union;
2. a generic class's instance in a union (`str | Pattern[str]`);
3. a `Callable` in a union (`str | Callable[[Match[str]], str]`);
4. overloaded methods (`group`, `groups`, `__getitem__`);
5. `bytes` and tuples stored as `Any` (`findall` of a pattern with two groups or more).

The module does not use overloaded methods, which came after it: the compiler sends `group()`, `group(0)` and `m[0]` to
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

Done, but for `datetime.strptime()`, which waited for `re`:

1. Parser and compiler, their code equal to CPython's over the patterns of `test_re.py` and
   `re_tests.py`. 2. The engine. 3. The module. 4. CPython's `test_re` on both paths, a random
   differential test with a reducer, the benchmark. 5. The modules that wait for `re`.

`tests/re_test.py` compares with CPython, compiled and in the VM: the code of every pattern
`test_re.py` compiles; the matches of every pair of a pattern and a text it uses; and all that the
module's functions and the methods of `Pattern` and `Match` give (`tests/re/module.py`, which CPython
runs too) for those pairs and for the calls it makes with a replacement, a count, a pos or an endpos
(`tests/re/calls.jsonl`, taken by running it: `tests/re/record.py`); then the same of patterns, texts
and replacements made at random, a difference reduced to a short one. `test_re.py` itself is not a
typed program. What of it has no counterpart here: `Scanner`, pickling and copying, subclasses of str
and bytes, memoryviews, weak references, warnings, `\N{...}`, locales other than C's, and its
tests of CPython's own C code.

## 8. Questions

Answered: all as recommended, the first as a rule for every `T | Any` (types.md), the fifth for the
engine alone (section 4).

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
