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

The parser is not translated: the one that polypact makes in Python of the same grammar (`compiler/python/syntax/pygram.py`,
the port's) stands in its place. `runtime/pygram.py` gives it the tokens and the tree of the translated modules
(`--given Pygram=runtime/pygram.py --copy syntax/polypact_pygram.py=...`), and `runtime/pygram_loop.py`, written after the
copy, is its loop with fewer lists made.

`src/main.exe -I LIBRARY=DIRECTORY ... --runtime runtime/ocaml_rt.py -o OUT MODULE ...` writes the modules and all that they use,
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
| a format | bytes joined where the format is written, or read at run time where it is written in a variable; `msg: bytes` for a function that takes one |
| `=`, `compare`, a key of a `Hashtbl` | `==`; a function made for the type |
| `Set.Make (M)`, `Map.Make (M)` | sorted lists, ordered by `M.compare`, which is translated |
| `Hashtbl.Make (M)` | `Ht`, a table of `M.hash` and `M.equal` |
| `Hashtbl.t` | `Hashtbl`, a table of OCaml's bucket array and `Hashtbl.hash`; a key is kept as it is, and its text says whether a key is the one looked for |
| `'a result`, `('a, 'b) Either.t` | `Ok[T] \| Error[E]`, `Left[T] \| Right[E]` |
| `Queue.t`, `Stack.t` | `Queue[T]`, `Stack[T]` |
| `in_channel`, `out_channel` | `In_channel`, `Out_channel` (the whole file, in memory) |
| `Lexing.position`, `Lexing.lexbuf` | `Position`, `Lexbuf` (the fields a parser reads) |
| `Format.formatter` | `Formatter`, OCaml's queue, boxes and break decisions |

The translator is in `src/`: `names.ml` finds the modules and names them, `mono.ml` gives a function of any type its one
type, `inline.ml` writes small local functions where they are called, `trans.ml` translates (with its parts `trans_types.ml`,
`trans_trees.ml` and `trans_made.ml`, which it includes) and `out.ml` writes.
`runtime/ocaml_rt.py` is what is used of OCaml's library (functions come last among the arguments, so that
a lambda's parameters have types). The arguments of a call are worked out from the last to the first, as OCaml does: a
value that would come too late is kept in a variable first.

A local function is written where it is called (`inline.ml`) where it is bound by a `let` of its own, is not recursive,
is only called, with all its arguments (not in a `when`), has parameters that are plain names, `_` or `()`, writes no
function inside it, and is small: 100 expressions of the typed tree at most, and at most 400 more of them in all the
places it is written. A function written out as an argument of such a function, which calls it, is written at those
calls too. Else it stays a function of Python, whose object and shared variables are made at every call.

A library function that is given such a function, one by name, or some of a function's arguments (`List.iter (walk env) l`),
is the loop that it is, with the function's body in it: `List.iter`, `iteri`, `exists`, `for_all`, `map`, `mapi`, `filter`,
`filteri`, `filter_map`, `concat_map`, `fold_left`, `find_opt`, `find_map`, `find_index`, `partition`, `init`, `iter2` and `map2`,
`Hashtbl.iter` and `fold`, and `Option.iter`, `map` and `bind`. The arguments given are worked out once, before the first turn.
It stays a call where a function made in the body is kept and uses what a turn binds, in a case's condition, and at a
module's level.

What is translated may be compiled with ints of 64 bits that wrap (`--int 64`), which is faster: nothing in `ocaml_rt.py` needs more.

## The whole compiler

`tools/self_host.py` translates all of the compiler, its driver and commands too, and builds it with Snakehead; the result is
to be the distributed `snakehead` ([the note](../../../../docs/design/self-hosting-front.md)).

| In `runtime/` | What |
|---|---|
| `snakehead.py`, `snakehead.toml` | the program's entry, and how it is built |
| `host_unix.py` | what stands in place of `Host_unix`, the one module of the compiler that asks things of the system |
| `host/snk_os.hpp`, `.cpp`, `snk_os.stubgen.py` | what `os` has not: processes, signals, locks, the terminal, the stack; `snk_os.py` is the same under CPython |
| `kept_same.py` | in place of `Kept_same`, what the compiler checks of the values it keeps between modules |

## A value as bytes

`Marshal` writes a value of any type, by what it finds in memory; Python has no such look. A call of `Tree_bytes.to_bytes`, `of_bytes` or `digest`
(a module of the compiler's, `driver/tree_bytes.ml`, which the OCaml has over `Marshal`) is translated to one of functions written for the
type that the value has there, which must be known: two for each type below it. A record that may be below itself, as a statement or an expression may, is written once, as a
node with a number, and what several values share they share again when it is read. Integers are of seven bits a byte, and strings are in a table of their own.
Functions, lazy values and types of a library other than the lists, options, arrays and hash tables are refused.

## What it does not do

- Other functors than `Set.Make`, `Map.Make` and `Hashtbl.Make`; user-defined functors, module types and
  first-class modules; recursive modules; GADTs; OCaml objects and classes; let-operators (`let*`); extensible
  variant types (`type t = ..`); `external` declarations.
- A format conversion that calls a printer (`%a`, `%t`, `%T`) is not run, in a format written at run time or out: the
  runtime cannot call a value of any type. Every other conversion is, `%F` and `%H` too, and `Format`'s
  layout (hov, hv and v boxes, breaks, indentation, the margin, `@[` `@]` `@,` `@ ` `@.` `@?`) is OCaml's, byte for
  byte against 45 layout cases and 34 format strings. `Format.printf` and `printf` flush the standard formatter at the
  end of the call, where OCaml leaves the queue until `@.`, `@?` or exit (Snakehead has no `at_exit`): a program that
  relies on output left pending across calls differs, one whose formats end in `@.` or `@?` does not. A magic size
  `@<n>` is read and ignored, as tags are.
- A channel holds its file's bytes in memory (no streaming of a file that changes while it is read); everything the
  `In_channel` and `Out_channel` API does — seeking, `input_line`, `input_byte`, `really_input_string` — is there.
  `Lexing`'s buffer is refilled from a string, a channel or a function, as OCaml's is.
- An index of -1 reads from the end where OCaml raises.
- A function of any type that compares, orders or looks up its values, or that is given one that returns `unit`, is written
  once for each type the program uses it with, up to 16. Beyond those a table asks the runtime for its key's text
  (`any_key`), under CPython alone: Snakehead takes no generic class out of an Any. The checker has none.
- A key of a union some of whose constructors hold what no key is made of (a function, what can change) raises
  `Invalid_argument` for those, where OCaml may hash them.
- A function that takes a format and puts its values in itself, and a function whose result is a function given where any
  type may be (`List.map (fun x y -> ..)`), are refused.
- A `Seq.t` is the list of its items, all worked out at once.
- A `Hashtbl`'s bucket order is OCaml's: the hash of every type the translator models (numbers, strings, booleans,
  records, unions, tuples, lists, options, results, eithers, enums, nested) is written as `caml_hash` walks it. Only
  a value of a type it does not model (a function, a polymorphic variant, an abstract one) is hashed by its text.
  A table of `Hashtbl.Make` keeps OCaml's bucket array, and is walked in the order `Hashtbl.iter` walks it.

## Where the trial stands

`format_parse.ml`, `bigint.ml`, `lexer.ml` and what they use give the OCaml's answers, under CPython and compiled.
`tests/questions/stdlib_q.ml`, a program that uses lists, arrays, strings, buffers, options, `Result`, `Either`, `Printf`,
`Int64`, `Int32`, `Float`, `Digest`, `Filename`, `Queue`, `Stack`, `Hashtbl`, `Format`'s boxes, `Lexing.position`,
channels and the modules `Set.Make`, `Map.Make` and `Hashtbl.Make` give, prints the same lines as the OCaml, under
CPython and compiled too; its 612 lines include a set of another order, 63-bit wraparound, a channel read a line at a
time and from the start, four `Format` boxes, `Hashtbl` keys of a union, a list and an option in OCaml's bucket order,
a format written in a variable, a partly applied `Hashtbl.replace`, and exceptions whose `when` does not hold.

Of all of `syntax`, `hir` and `semantic`, nothing is listed as not translated and every module is written. The whole
checker also runs, under CPython: `tests/questions/check_q.ml`, translated with it, writes what the checker says of a
program (each function's result and exceptions, the place and type of every expression, or the error), and the test asks it
of programs of `tests/cases` and `tests/rejects`, where the answer and the warnings are the OCaml's. It is some hundred
times slower than the OCaml there, so a program that takes standard modules of many lines may not be done in the test's
time; those are counted, not compared. The whole
checker also compiles by Snakehead: optimised (`-O2`), it gives the OCaml's answer for every program of `tests/cases` and
`tests/rejects` (2,923), in 1.26 times the OCaml's time with `--int 64` and `SNAKEHEAD_GC_PACE=8` ([where the rest goes, and what is next](../../../../docs/design/checker-speed.md)). Fewer collections (`SNAKEHEAD_GC_PACE`) take less, for more memory. The test does not
build it, for that takes some nine minutes on four processors (docs/design/build-speed.md, "A large program").

The time when compiled (release), against the OCaml and against the port written by hand in `compiler/python/`; the aim
was 1.5 times the port:

| | to the OCaml | to the port |
|---|---|---|
| `format_parse`: templates, percent formats, specs | 0.88, 0.97, 1.78 | 1.11, 1.37, 1.33 |
| `lexer` | 1.0 | 2.8 |
| `bigint` | 2.1 | (none: Python's `int`) |

The lexer misses the aim: it keeps the OCaml's algorithm (operators and keywords looked for along a list, a list turned
round at the end), which the port does not.

The table is from before small local functions were written where they are called. On another machine that took specs
from 1.67 to 0.95 to the OCaml and `bigint` from 1.97 to 1.79; templates, percent formats and the lexer are no slower.

### How the checker's time was brought down, and where it is

From 2.8 times the OCaml's to about 1.3 in all (`SNAKEHEAD_GC_PACE=8`), most of it by what the compiler writes for any program:
closures that take values for cells, slots of the shadow stack only where a collection may run under them and only in the branch
that fills them, bodies of small functions in the headers, one loop for a `range()` with a small bound, frames of closures and
`Some`s; and by the collector: large pages, runs of free cells, marks that look ahead. Here: no text of a table's key, integers
known to stay in 63 bits with Python's operators, constants `Final`, sorts and searches of integers and strings without a function.

- **To measure**: callgrind's instructions, function by function against the OCaml's (`tests/questions/check_q_main.exe` asks the
  same questions); the times of a shared machine move by a fifth. In instructions a large program is at 1.4 times the OCaml's; the runtime functions and the
  collector are then level with OCaml's `List`, `Hashtbl`, `compare` and collector. What is left is in the modules' own
  code (a function's entry tests the stack, 4.3; a call is followed by a test for an exception) and in
  allocation (20 instructions an object to OCaml's 4).
- **Tried, and no gain**: a `dict` beside the buckets of a table of strings (small programs a tenth slower); the thread's state read by
  its segment, not a register; the depth put back by a store; the places of a tree's nodes (`Loc`) shared, not held whole (memory -5%); the order of functions; `-O3` with LTO (1 to 2%).
- **Adopted since**: clang's profile-guided optimisation (7 to 9%), LLVM's BOLT (2 to 4%), no count of the depth (4 to 6%), no interrupt checks (3%).
