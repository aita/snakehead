<!-- SPDX-License-Identifier: MIT -->
# python_of_ocaml

Translates the compiler's OCaml to Python in Snakehead's subset, from the typed trees that `ocamlc` leaves
(`.cmt` files, of OCaml 5.3). It is a trial of a way to the self-hosted compiler (SPEC.md, section 10): while
the OCaml is the source of truth the Python is made again from it, and is not edited; once all of it agrees with the
OCaml it can become the source, and be made better by hand.

```bash
dune build ./compiler/ocaml/tools ./compiler/ocaml/tests/tokens ./compiler/ocaml/src/cli/main.exe
```

```bash
python tests/python_of_ocaml_test.py --compiled
```

`main.exe -I LIBRARY=DIRECTORY ... --runtime ocaml_rt.py -o OUT MODULE ...` writes the modules and all that they use,
or `all`; it lists what it could not translate (`# not translated` in the Python) and then exits with 1.

| OCaml | Python |
|---|---|
| `int`, `char`, `int64` | `int`, a character as its code with the character in a comment |
| `string`, `Buffer.t` | `bytes`, `bytearray` |
| `'a list`, `'a option` | `Cons[T] \| Nil`, `Some[T] \| None` |
| a record, a constructor | a dataclass, frozen where nothing in it changes; `X_` is a constant constructor's one object |
| a type of constant constructors | an `Enum` |
| a polymorphic variant | a class of `poly.py` for each tag |
| `ref` | a variable where it is only read and written, else `Ref` |
| a function that calls itself last | a loop; any other recursion stays (`sys.setrecursionlimit` at the entry) |
| a small local function that is only called | its body where it is called |
| `match` | `match`, with a last `case _` that raises where Python's checkers do not see that nothing is left |
| a format | bytes joined where the format is written; `msg: bytes` for a function that takes one |
| `=`, `compare`, a key of a `Hashtbl` | `==`; a function made for the type |
| `Set.Make (M)`, `Map.Make (M)` | sorted lists, ordered by the comparison of the element or key type (`M.compare` is not translated: the type's order is its own) |
| `Hashtbl.Make (M)` | `Ht`, a table of `M.hash` and `M.equal` |

`names.ml` finds the modules and names them, `mono.ml` gives a function of any type its one type, `inline.ml` writes small
local functions where they are called, `trans.ml` translates,
`out.ml` writes, and `ocaml_rt.py` is what is used of OCaml's library (functions come last among the arguments, so that
a lambda's parameters have types). The arguments of a call are worked out from the last to the first, as OCaml does: a
value that would come too late is kept in a variable first.

A local function is written where it is called (`inline.ml`) where it is bound by a `let` of its own, is not recursive,
is only called, with all its arguments (not in a `when`), has parameters that are plain names, `_` or `()`, writes no
function inside it, and is small: 100 expressions of the typed tree at most, and at most 400 more of them in all the
places it is written. A function written out as an argument of such a function, which calls it, is written at those
calls too. Else it stays a function of Python, whose object and shared variables are made at every call.

## What it does not do

- Other functors than `Set.Make`, `Map.Make` and `Hashtbl.Make`; GADTs, first-class modules, `Format`, and some of the
  library; Menhir's parser (the harness has a `parse.py` in its place).
- `int` does not wrap at 63 bits (`lsl`, `+`), and an index of -1 reads from the end where OCaml raises.
- A `Hashtbl` is walked in the order of its keys' first insertion, not in that of OCaml's buckets; a table of
  `Hashtbl.Make` in the order its buckets were first made.
- A key of a `Hashtbl` that is no string, number or `Enum` is given as bytes that say it, so such a table is not walked.
- A set or map orders its elements by the comparison of their type, not by `M.compare`: an argument module's comparison
  that is not the type's own order (a reversed one, say) would be lost.

## Where the trial stands

`format_parse.ml`, `bigint.ml`, `lexer.ml` and what they use give the OCaml's answers, under CPython and compiled.
`questions/stdlib_q.ml`, a program that uses lists, arrays, strings, buffers, options, `Result`, `Either`, `Printf`,
`Int64`, `Int32`, `Float`, `Digest`, `Filename`, `Queue`, `Stack`, `Hashtbl`, and the modules `Set.Make`, `Map.Make`
and `Hashtbl.Make` give, prints the same lines as the OCaml, under CPython and compiled too; its translation names
nothing that is not translated.

The time when compiled (release), against the OCaml and against the port written by hand in `compiler/python/`; the aim
was 1.5 times the port:

| | to the OCaml | to the port |
|---|---|---|
| `format_parse`: templates, percent formats, specs | 0.88, 0.97, 1.78 | 1.11, 1.37, 1.33 |
| `lexer` | 1.0 | 2.8 |
| `bigint` | 2.1 | (none: Python's `int`) |

The lexer misses the aim: it keeps the OCaml's algorithm (operators and keywords looked for along a list, a list turned
round at the end), which the port does not. Of all of `syntax`, `hir` and `semantic`, 19 places are not translated yet:
`Format`, `Lexing`, Menhir's parser and channels, a format written in a variable, a function of a unit, and one key or
record of a type the translator does not know. The rest of it has not been checked or run.

The table is from before small local functions were written where they are called. On another machine that took specs
from 1.67 to 0.95 to the OCaml and `bigint` from 1.97 to 1.79; templates, percent formats and the lexer are no slower.
