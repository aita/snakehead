# Self-hosting: a pilot with the C++ printer

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

Could the compiler be written in Snakehead? This note is a pilot: `compiler/lib/cpp` (the C++
tree, its printer, the header and module forms, import cycles) ported to Python inside the subset,
in `selfhost/`. The OCaml compiler stays the reference; nothing in it uses the port. Measured in
December 2026 on Snakehead 0.2, Linux x86-64 (4 cores), clang 18, OCaml 5.3.0, CPython 3.14.6.

**The answer in short.** The port works: every file and source map of the corpus is byte for byte
the OCaml printer's, under CPython and compiled. The subset was enough for this part, with
workarounds of a line or a few each. Compiled, the printer takes 2.1 times the OCaml's time and
under half of CPython's; written with `s[i]` on strs, as one would first write it, it was no faster
than CPython. For the rest of the compiler the costly gaps are `==` on unions of classes, `|`
patterns with nested parts, the recursion limit of 1000, and the parser generator.

## What was built

| Piece | What |
|---|---|
| `snakehead cpp --dump-cpp-tree FILE` (`compiler/lib/driver/tree_dump.ml`) | writes the program's trees, before they are split and printed, as JSON, with what `Build.generate` reads beside them (the statements' Python lines, the import closures, the cycles) and the function digests to compare with |
| `selfhost/cpp.py`, `emit.py`, `split.py`, `cycle_unit.py` | the port of the four OCaml files |
| `selfhost/generate.py` | what `Build.generate` does with the trees after the lowering, and `Decls.source_map` |
| `selfhost/tree_json.py`, `md5.py`, `chars.py` | the dump's reader, MD5 for the function digests, the characters the scanners look for |
| `selfhost/hostio.hpp`, `.pyi`, `.py` | two host functions, `read_text` and `write_text` |
| `selfhost/print_cpp.py` | the program: a list of trees in, their files out |
| `compiler/tests/cpp_tree/replay.ml` | the OCaml side: reads the trees back and prints them |
| `tests/selfhost_test.py`, `bench/selfhost.py` | the comparison and the measurements below |

**Input and output.** 0.2 has no `json`, `open()`, `input()` or `sys.stdin`. The simplest of the
ways round it was a host API of two functions: 45 lines of C++, a stub `snakehead stubgen` writes
and a CPython twin of 6 lines. Generating the tree as a Python module would have compiled C++ for
every tree. The reader takes the values in the dump's order straight into the tree's classes, so no
type for a JSON value is needed (a type alias cannot name itself).

## What the test says

`python tests/selfhost_test.py --compiled`, on 861 trees: all the programs of the corpus
(`tests/cases`, `tests/modules`, `tests/cycles`, `tests/corpus`, the hosts' and the others of
`corpus_test.py`), each in the header form and with `--modules`; 11 are rejected in one of the two
by design.

- The program's files, source map included: 4,134 files, all identical, under CPython and compiled
  (release profile). The interface summaries (`.snki`) are not the printer's and are left out.
- Each module's tree by itself, whole and split in every way (`members` and `templates` true and
  false, which `snakehead cpp` alone never asks for): 10,683 files, all identical to `replay.ml`'s.
- Every function digest is the same.
- A cycle that no order of definitions compiles gives the same error text.
- `mypy --strict` and `snakehead check` accept the port.

With the line width changed from 100 to 99 in the port, the test fails, as it should. The corpus
reaches 93% of the port (coverage.py, lines and branches): 94 to 96% of `emit.py` and `split.py`,
81% of `cycle_unit.py`. What it leaves out is mostly errors and texts the lowering seldom or never
writes, so for those lines the port is only read, not proven, equal.

**One known difference:** a tree nested deeper than the recursion limit. A sum of 400 terms and an
`elif` chain of 300 print the same; a sum of 800 terms and a chain of 600 raise `RecursionError` in
the port, compiled and under CPython, where the OCaml prints them.

## How it reads against the OCaml

Lines without comments, docstrings and blanks, and their characters without indentation:

| | OCaml lines | Python lines | OCaml characters | Python characters |
|---|---|---|---|---|
| the tree (`cpp`) | 74 | 250 | 1,800 | 3,440 |
| the printer (`emit`) | 474 | 747 | 18,305 | 17,954 |
| `split` | 164 | 239 | 8,777 | 7,367 |
| `cycle_unit` | 189 | 286 | 8,650 | 7,781 |

- **As much text, on more lines.** One statement to a line makes 1.5 times the lines, not more to
  read. The scanners read better: a `while` over an index, where the OCaml has refs or a recursive
  function with its state in arguments.
- **Types cost the most.** A constructor of one line is a dataclass of four or more, and a union
  lists its classes again. `hir.ml` and `ast.ml` would grow the same way, three to four times.
- **`match` carries over well.** Nested patterns, guards, a literal inside a pattern and a `match`
  of two values work, and a function whose `match` covers the union needs no last `return`, for
  mypy and for Snakehead. A constructor added to a union is then an error wherever it is missed.
- **Better than the OCaml in places.** A frame record is a class of its own (`FuncRecord`), where
  the OCaml passes negative ids through a global table. A module variable (`src_lines`) does what
  the OCaml's ref does.
- **Worse in places.** Names must be imported one by one (55 lines at the top of `emit.py`), and a
  capture of an option must be tested for None again.

## Speed and memory

`python bench/selfhost.py`: 427 programs' trees in the header form (17.5 MB of JSON), the same work
in each (`--trees`), the fastest of two passes for each step. Peak: resident memory in MiB.

| | decode (s) | print (s) | digests (s) | peak, corpus | peak, largest tree | peak, no tree |
|---|---|---|---|---|---|---|
| OCaml | 0.30 | 0.97 | 0.19 | 22.1 | 16.7 | 4.1 |
| Snakehead, release | 0.45 | 2.03 | 0.55 | 33.1 | 20.4 | 4.6 |
| CPython | 1.09 | 4.31 | 4.98 | 23.5 | 22.3 | 16.6 |
| Snakehead, first version (scanning strs) | 0.44 | 5.18 | 4.71 | 30.8 | 21.5 | 4.8 |

The digests compare less than they seem to: OCaml's MD5 is C, the port's is `md5.py`.

**The first version** scanned with `c = text[i]` and `c == "("`. It is the first commit of the
port; the present one scans `bytes` (and masks one shift in `md5.py`, which changed little). Two causes, by `perf`:

- `s[i]` makes a str and `c == "("` compares two strs through `memcmp`. Keeping the 128 ASCII
  one-character strs ready in the runtime (an experiment, not committed) saved only about 5% of the
  printing, so the comparison matters more than the allocation.
- `s[i]` of a str that is not all ASCII counts code points from its start, so a scan is quadratic:
  27% of the time over the corpus, from the few programs with such text.

**What is left** in the present version: making strs (19% of the samples in `new_str` alone, which
also counts each new str's code points) and the collector (20%, in steps at the safe points).

**The dev profile** is about eight times slower than release here, and slower than CPython: 4.7 s
to decode and 3.5 s to print the programs' files, against 0.54 s and 0.48 s in release and 1.3 s
and 1.0 s under CPython. A self-hosted compiler would be developed in release builds or under
CPython.

**Building.** `snakehead check` of the port takes 0.15 s; a clean release build 23 s, the runtime
included; the program is 17.5 MB with debug information.

## The cost of the JSON step

- **Writing:** `snakehead cpp` takes 22.9 ms a program, 24.7 ms with the dump: 8% more. The JSON is
  1.5 times the size of the C++ it stands for.
- **Reading:** for a program's own files the port spends as long decoding the tree as printing it
  (compiled: 0.54 s and 0.48 s over the 427 programs; CPython: 1.3 s and 1.0 s).

So JSON serves to test a part against the OCaml, and would double the cost of a part put in its
place. A port that replaces the compiler needs no such step inside: it should go from one end in
order (the lexer and the parser first, whose output the tests can already compare with `ast`), or
be switched over whole.

## The gaps

Found in the port ("met") or by small programs run for this note ("probed"). The counts are of the
OCaml outside `compiler/lib/cpp` and the generated `c_macros.ml` (50,700 lines with comments), by
regular expression, so they give the size of a gap, not an exact number. Ordered by what each would
cost in porting the rest.

| | Gap | Here | In the rest of the compiler | Without a change of the language |
|---|---|---|---|---|
| 1 | `==` of a union of classes, and such a union as a dict key (probed). One dataclass compares by its fields, and `in` on a list of the union works | not needed | the heart of the checker: some 550 comparisons with a type's constructor, 490 `List.mem`/`assoc`, 100 tables with composite keys | an `equal(a, b)` for each union, a str key for each table |
| 2 | A `\|` pattern whose alternatives take parts out: `case TList(TInt()) \| TFun(_, TInt())` (probed) | not needed; alternatives of plain captures work | some 490 arms | the arm written once for each alternative, its body a function |
| 3 | The parser: no parser generator (no library here) | not needed | `parser.mly`, 714 lines of Menhir | a parser by hand, or a table generator written in the subset |
| 4 | The recursion limit is 1000 calls, and nothing raises it (met: the known difference above) | trees of some hundreds of levels fail | every walker of the tree: the parser, the checker, the lowering | none short of explicit stacks; or accept that such programs are refused |
| 5 | No files, directories, processes, threads, `re`, `json`, `hashlib`, `argparse` (met) | two host functions, a reader (470 lines of code) and MD5 (52) | some 100 uses of `Unix`, 130 of files, 19 of `Str`, 8 of `Digest`, in `driver/`, `front.ml`, `project.ml` | a host API of a dozen functions with its CPython twin |
| 6 | Scanning a str is slow (met: above) | scanners read `bytes` | 300 places in 35 files, first of all the lexer | the same: `bytes` and named constants. It also counts as OCaml counts: line widths are in bytes |
| 7 | Assigning another module's variable, `m.x = v` (probed) | not needed | 77 stores in 10 files (`Diag.file := ...`) | a function in the module that holds it, or an object of state passed on |
| 8 | None in a tuple: `("a", None)` as a `tuple[str, int \| None]` (probed) | dataclasses instead | the OCaml's tuples with options; not counted | a dataclass for each |
| 9 | A field all members of a union have, `r.line` (met) | `record_line`, a `match` of one arm | wherever a union's members share fields | the same, or a base class |
| 10 | A name has one type in a function, a capture in a pattern and `_` included, where mypy accepts another (met twice) | renamed | long `match` functions: often, each a rename | rename |
| 11 | `xs + [Id("0")]` where `xs` is a list of a union (met) | a copy and a store | list building everywhere | an annotated local |
| 12 | `replace(a.b, ...)` of anything but a variable (met) | a local first | 530 record updates | a local first |
| 13 | A type alias naming itself (probed), a set iterated without `sorted()`, `Sequence`, `functools.partial`, the `type` statement (probed) | read without JSON values | few | a class, `sorted()`, `list`, a lambda, `TypeAlias` |
| 14 | `assert_never(x)` after an `if isinstance(...)` that took the last member and returned (probed) | not needed | little: `match` checks that every case is covered | a `match` |
| 15 | An element of `bytes`, `bytearray` or a list has no range, so shifts of one are not machine integers (met) | `& 31` in `md5.py` | `bigint.ml`, hashes | a mask |

Not gaps, though they might have been: closures that call themselves or each other, generic
functions over function values, `dict[tuple[str, str], T]`, module variables with `global`,
exceptions with a payload, `try`/`finally` around a global, `sorted(set(xs))`, f-strings with
calls and conditions in their fields, sorting by a key of tuples.

One nuisance: every function on a cycle of calls gives a `cpython-may-diff` warning about the depth
of `RecursionError`, 26 for this port; a compiler is made of such functions. The test passes
`--no-cpython-may-diff-warnings`.

## What it suggests

- **Before porting more**, the first two gaps are worth closing in the language: both are plain
  Python and mypy accepts them, and together they touch about a thousand places. Then a way to set
  the recursion limit, without which the port is a compiler that refuses programs the present one
  takes.
- **In the runtime**, `s[i] == "c"` compiled as a comparison of code points, and a non-ASCII str
  that can be indexed without a scan from its start, would make the plain way to write a scanner
  the fast one.
- **The next part to try** would be one that uses gaps 1 and 2, which this one does not: a pass over
  the HIR such as `effects.ml`. The printer was the easy end: it only reads its tree.
