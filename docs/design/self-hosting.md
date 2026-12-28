# Self-hosting: what is ported, and what the pilot found

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not ported: the parser, the checker but for its leaves and `match`,
the rewrites of the HIR, the lowering, the driver, the formatter, and the relations between values, which are decided for 0.4 (SPEC.md).

Could the compiler be written in Snakehead? This note is a pilot: `compiler/ocaml/src/cpp` (the C++
tree, its printer, the header and module forms, import cycles) ported to Python inside the subset,
in `compiler/python/`. The OCaml compiler stays the reference; nothing in it uses the port. Measured in
December 2026 on Snakehead 0.2, Linux x86-64 (4 cores), clang 18, OCaml 5.3.0, CPython 3.14.6.

**Since the pilot**, the gaps it found costliest are closed or answered ("The gaps", the paragraph "Now"), and more is
ported: the effects pass, the lexer, the passes over the syntax tree, the checker's leaves and the analyses over the
HIR, each in a section below; the VM's generator ([self-hosting-vm.md](self-hosting-vm.md)); and `match` of the checker
([self-hosting-checker.md](self-hosting-checker.md)). The sections on the printer are as they were measured before that,
but for "Speed and memory", which says so.

**The answer in short.** The port works: every file and source map of the corpus is byte for byte
the OCaml printer's, under CPython and compiled. The subset was enough for this part, with
workarounds of a line or a few each. Compiled, the printer takes 2.1 times the OCaml's time and
under half of CPython's; written with `s[i]` on strs, as one would first write it, it was no faster
than CPython. For the rest of the compiler the costly gaps were `==` on unions of classes and `|`
patterns with nested parts, both closed since, as is the recursion limit of 1000; the parser generator
is left.

**How the checker is ported** (decided, 2026-12-28): `check.ml`, and what it uses that has no port yet, is translated by `python_of_ocaml` (`compiler/ocaml/tools/python_of_ocaml/README.md`) and not written again by hand. While
the OCaml is the reference the Python is made anew from it, so a change of `check.ml` costs the port nothing. It becomes the source once it gives the same typed HIR for every program.

Of `syntax`, `hir` and `semantic` 361 places are not translated yet (2026-12-28). They are few in kind, most of them one missing thing and the names that hang on it. How each is to be done (proposed; not built):

| in the OCaml | in the Python |
|---|---|
| `Set.Make`, `Map.Make` | one balanced tree in the runtime, `Node[K, V] \| None`; a function that needs the order takes it as its last argument, made from the functor's |
| `Hashtbl.Make` with `==` (`Phys`, `Bodies`) | a dict by `id()`, which keeps the key too, so that the object lives |
| a `Hashtbl` whose key no dict takes | a dict by the key's bytes, as now, that keeps the key beside, so that it can be walked. A tuple of plain keys is a plain key |
| `include M` | no copy: the names, types and exceptions are M's |
| `let exception`, `let module B = M` in a function | a class of the module; another name for M |
| `C of { .. }` bound whole (`FTry t`) | the constructor's object |
| `try .. with (A _ \| B) as e when ..`; a value and an exception in one case | an `except` with the classes and `if .. raise`; refused where a later case takes the same class. The case is written twice |
| `error l (if c then "..." else "...")` | an `if` with a call in each branch |
| `Ok`, `Error`, `Queue`, `Stack`, files, `Digest`, `Filename` | in the runtime, on `os` and `hashlib`, which Snakehead has |
| Menhir's parser | open: its tables and actions written as Python by a tool, or a parser by hand. Until then the trees come from the OCaml, as for the ports of the passes |

**On Snakehead's runtime** (decided, 2026-12-28; how is proposed). What is translated is Python that Snakehead compiles: no OCaml runtime is under it, and its memory, strings and tables are Snakehead's. What is left of OCaml is
`ocaml_rt.py`, 1,241 lines of Python for its library, and the shapes of its data. Both are to shrink, for speed and for whoever extends the compiler in Python:

| OCaml | the trial | aim | when it can be |
|---|---|---|---|
| `'a option` | `Some[T] \| None` | `T \| None` | `T` holds no None itself; else `Some` stays |
| `'a list` | `Cons[T] \| Nil` | `list[T]`, which the translated code never changes in place | no `x :: l` and no pattern takes its tail, but where a list is gathered and turned round: that is `append`. Else each step would copy it |
| `Hashtbl.t` | a class over two dicts | `dict[K, V]` | nothing uses `add` to hide an entry, or `find_all` |
| `List.map f l`, `iter`, `filter`, `exists` | a function of `ocaml_rt.py` with a lambda | a comprehension, a `for`, `any(..)` | `f` is written there |
| `string` | `bytes` | `bytes`; `str` where a tool or a message has it (open) | |

A type is decided for the whole program: the tool gathers all places a value of it flows through, and takes the plain form where all of them allow it. The data that an extension meets (the tree, the two HIRs) comes first, its lists and options being
mostly of the plain kind. The aim is measured as in the trial, against the OCaml and the hand-written port.

**In what order:** nothing left untranslated; `mypy --strict` and `snakehead check` accept it; the typed HIR of the test programs is the OCaml's, one module of the checker after another; compiled, and measured.

## What was built

| Piece | What |
|---|---|
| `snakehead cpp --dump-cpp-tree FILE` (`compiler/ocaml/src/driver/tree_dump.ml`) | writes the program's trees, before they are split and printed, as JSON, with what `Build.generate` reads beside them (the statements' Python lines, the import closures, the cycles) and the function digests to compare with |
| `compiler/python/cpp/cpp.py`, `emit.py`, `split.py`, `cycle_unit.py` | the port of the four OCaml files |
| `compiler/python/cpp/generate.py` | what `Build.generate` does with the trees after the lowering, and `Decls.source_map` |
| `compiler/python/cpp/tree_json.py`, `md5.py`, `chars.py` | the dump's reader, MD5 for the function digests, the characters the scanners look for |
| `compiler/python/hostio.hpp`, `.pyi`, `.py` | two host functions, `read_text` and `write_text` |
| `compiler/python/print_cpp.py` | the program: a list of trees in, their files out |
| `compiler/ocaml/tests/cpp_tree/replay.ml` | the OCaml side: reads the trees back and prints them |
| `tests/selfhost_test.py`, `bench/selfhost.py` | the comparison and the measurements below |

**Input and output.** 0.2 had no `json`, `open()`, `input()` or `sys.stdin` (`json` and `open()` came since; the port
still reads and writes as follows). The simplest of the ways round it was a host API of two functions: 45 lines of C++,
a stub `snakehead stubgen` writes and a CPython twin of 6 lines. Generating the tree as a Python module would have
compiled C++ for every tree. The reader takes the values in the dump's order straight into the tree's classes, so no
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

**The one known difference is gone:** a sum of 800 terms and an `elif` chain of 600 raised
`RecursionError` in the port, compiled and under CPython. Its programs now begin with
`sys.setrecursionlimit(100_000)`, and `tests/selfhost_test.py` prints the chain
and a sum of 400 terms.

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

**Since then** a literal is compared without making a str of it (it was not only `memcmp`: each
`c == "("` allocated a str for the `"("`), `s[i] == "c"` and `s[i] in "abc"` compare the code point,
and a long str that is not all ASCII keeps an index of its code points (docs/builtins.md, "str").
On another machine of the same kind, `print_cpp.py --trees` over 432 trees, the faster of two passes:

| | decode (s) | print (s) | digests (s) |
|---|---|---|---|
| first version (scanning strs), before | 0.40 | 4.50 | 4.58 |
| first version, now | 0.34 | 1.96 | 0.77 |
| present version (scanning bytes), before | 0.38 | 1.62 | 0.48 |
| present version, now | 0.35 | 1.66 | 0.48 |

So a scanner written the plain way takes 1.2 times one over `bytes`, where it took 2.8 times.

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

## The effects pass

`compiler/python/semantic/effects.py` is `Effects.raises_and_fails`: the exceptions each function and method may raise,
by class, and whether a call of it may fail, a fixed point over the call graph, with the recursion
test and the loops that poll for an interrupt. What may allocate and the claims were ported later
(`allocations.py`, `claims.py`); "The analyses over the HIR" says what of `effects.ml` is not.

| Piece | What |
|---|---|
| `compiler/python/hir/hir.py` | the HIR's types, records, expressions and statements, and its walkers |
| `compiler/python/base/json_value.py`, `hir_json.py` | JSON as a union of dataclasses, and the reader of the HIR's (docs/design/hir-json.md) |
| `compiler/python/hir/callgraph.py` | `callgraph.ml`: the graph, Tarjan's components, the worklist |
| `compiler/python/semantic/effects.py` | the pass |
| `compiler/python/semantic/leaves.py` | the functions that begin no activation, which count no depth (`Effects.find_leaves`) |
| `compiler/python/check_effects.py` | the program: each function's result against the OCaml's, which the JSON has |

**The same result.** `tests/selfhost_test.py --compiled` runs it on the HIR of every program of the
corpus (441; 4,203 functions and methods): each raise set, its classes in their order, and each fail
flag are the OCaml's, under CPython and compiled. The first run differed in 5 functions, for one
fact the JSON does not have (which attributes of a Protocol may be unset, found by an earlier pass);
the port computes it.

**Speed**, over 439 programs, the fastest of three: the pass takes 0.16 s in OCaml, 0.40 s compiled
(release) and 1.88 s under CPython; reading the JSON 0.90, 0.72 and 2.84 s.

**Against the OCaml**, without comments, docstrings, blanks and imports: `effects.py` has 1,333 lines
and 41,700 characters where the part of `effects.ml` has 779 and 40,700; `callgraph.py` 163 and 3,400
where `callgraph.ml` has 132 and 4,500. As for the printer: as much text, on more lines. `hir.py` is
552 lines, the walkers included; all the types of `hir.ml`, which have more fields, are 388.

**What it used of the new.** 296 cases, 81 with a `|`, 18 of them with nested parts in an alternative;
types compared with `==` and `in` in nine places: the constant folding (`x.ty == TInt()`), the sets
of the function values, the numbering of function types. Where the OCaml compares a type in a guard,
a nested pattern (`Expr(ty=TDict())`) often says it.

**What it met** (closed as they came, unless said): a union of 29 dataclasses that hold one another
took the checker exponential time in `==`; a tuple with a union's member in an `append`; a `|` over a
`match` of two values, whose captures were read under the wrong tests; a sequence pattern of a
`tuple[T, ...]`; `None if c else x` of an `x` that may be None. Left: gap 10, met seven times, each a
rename; a local that may be None, assigned in `if n is None: n = ...`, is not narrowed after it; `f(x)
in ("a", "b")` wants a local for `f(x)`; a display of a narrowed local, `[p, p]`, has its declared type.

## The lexer

`compiler/python/syntax/lexer.py` is `syntax/lexer.ml` (680 lines; the port has 910 with its tables): the first piece of the front end, needed
whatever makes the parser. One thing is another way: the tokens of an f-string's field stand in the f-string's token,
where the OCaml has them parsed while it reads the string. So a parser on it must report an error in a field before an
error of the lexer further on.

**The same result.** `tests/lexer_test.py` compares each token with its place and its value, the comments, and the
errors with their places: the files of the repository, 150 small cases, and programs damaged at random, which is where the
errors are. With `--stdlib --damaged 20000`, 23,576 programs, 7,819 of them errors: the same under CPython and compiled.
The port found a fault of the OCaml, copied at first: `x if"a"else y` was refused, `if` before a quote read as a name.

**Speed**, over those programs: 5.3 s in OCaml, 2.5 s compiled (release), 23 s under CPython.

## The passes over the syntax tree

What `front.ml` runs on a module's tree right after the parse, before the checker. They need no parser to be ported: the OCaml's
makes the trees, which a small text format hands over (`ast_text.py`).

| Piece | What |
|---|---|
| `compiler/python/syntax/pyast.py`, `ast_walk.py`, `ast_names.py` | the tree's types (`ast.ml`), the walkers the passes use, and which names a body binds |
| `compiler/python/syntax/cpython_warnings.py`, `walrus.py` | what CPython warns of and Snakehead rejects; where `:=` may stand |
| `compiler/python/syntax/suspend.py` | a `yield` or `await` inside a larger expression into statements |
| `compiler/python/syntax/mangle.py` | private names |
| `compiler/python/syntax/ctxmgr.py`, `threads.py`, `ast_map.py` | `@contextmanager` and `nullcontext()`; `Thread(target=..., args=...)`; the map over a tree both use |
| `compiler/python/syntax/decorate.py`, `wrappers.py`, `memo.py` | decorators written in the program: applied, or their wrapper written out; `functools.cache` and `lru_cache` |
| `compiler/python/syntax/dynamic.py` | a module of dynamic code: what it leaves unannotated declared as `Any` (`semantic/dynamic.ml`) |
| `compiler/python/syntax/dynamic_classes.py` | what comes before that: named tuples, Enums, built-in functions as values, defaults held in variables |
| `compiler/python/syntax/made.py` | the names of what is put beside a definition (`syntax/made.ml`) |

**The same result.** `tests/syntax_passes_test.py` compares the tree after each pass, every place included, or the error and its
place: 13,247 programs with `--stdlib --damaged 20000`, 1,299 errors, the same under CPython and compiled. Its own cases put 44 expressions with a
suspension into 38 statements, since few programs have one, and go through what makes a decorator one that only wraps, or not (`tests/decorator_cases.py`),
and what the rewrite of dynamic code looks at (`tests/dynamic_cases.py`). That rewrite is run on every program, as if it said it is dynamic code.

**Speed**, all the passes over those programs: 1.6 s in OCaml, 3.0 s compiled (release), 17 s under CPython.

One thing waits for the parser: `Suspend` makes names a function does not use, and a string that is an annotation uses names. The OCaml parses each string; the port
takes the names among its tokens, so a string that is no expression can cost a temporary its number. And `Ctxmgr` says "not ported" where
a `@contextmanager` function's annotation is a string.

## The checker's leaves

The parts of the checker that depend on nothing else of it, before the checker itself.

| Piece | What |
|---|---|
| `compiler/python/hir/folding.py` | constant int expressions (`types.ml`, "constants"), which the effects pass uses too |
| `compiler/python/semantic/ranges.py`, `range_walk.py` | `ranges.ml`: the bounds and operations (sections 2.1, 2.3 and 2.7 of [integers.md](integers.md)); the facts, the walk over a function and the ranges of its locals (2.2, 2.4 to 2.6) |
| `compiler/python/semantic/format_parse.py` | the languages of `str.format`, `%` and format specs (`format_parse.ml`); the OCaml calls back for each piece it meets, the port is a generator of them |
| `compiler/python/semantic/jobs_check.py` | what a job may reach (`jobs_check.ml`) |
| `compiler/python/hir/type_names.py` | a type as a message writes it (`Hir.ty_name`), from the VM generator |
| `compiler/python/hir/type_ops.py` | operations on types (`types.ml`): instances of generic classes, unions, comparing and hashing, what fits where, Protocols, what an Any holds, matching to infer. What the OCaml reads from the checker's state (the bounds in scope, the class being read) is given |
| not yet | `type_args.ml` is tables the checker fills as it runs, and the rest of `types.ml` reads annotations or makes expressions: they come with it |

The size of the program's int, and whether it grows, is a value both are given (`folding.Ints`), not a constant.

**The same result.** `tests/checker_parts_test.py` asks both sides 222,000 questions (every operation on the edges of a word and
of the 128 tracked bits, format strings, and random ones of each), what the constant expressions of 860 programs fold to, what keeps
each of their functions from being a job, the ranges of their ints, and the operations on their types, alone and in pairs, with ints of any size, of 64 bits
and of 32: 1,066,089 lines, 1,065,186 and 983,316, the same.

The questions found faults of the OCaml: `1 << 4611686018427387903` stopped the compiler with an exception and
`3 ** 4611686018427387903` never ended, as the test of the result's length overflowed; `"{99999999999999999999}".format(1)` and
`"%*.99999999999999999999f" % (3, 1.0)` stopped it too; and a message about a conversion character of several bytes held the first alone.

## The analyses over the HIR

The passes over the whole program after the checker, beside the effects pass above. They read the HIR document and find again what
the compiler found.

| Piece | What |
|---|---|
| `compiler/python/semantic/instances.py` | generic functions whose instances have no end (`instances.ml`) |
| `compiler/python/semantic/unset.py` | the fields that may be read before they are set, the order `vars()` lists fields in, which reads through a Protocol are checked (`unset.ml`) |
| `compiler/python/semantic/escape.py` | which objects live in the frame of the function that makes them, and which parameters escape (`escape.ml`) |
| `compiler/python/semantic/levels.py` | the side-effect levels the order of evaluation is written by (`levels.ml`) |
| `compiler/python/semantic/small.py` | the functions the C++ compiler is told to inline (`small.ml`) |
| `compiler/python/semantic/cpp_shape.py` | how an expression's C++ is written: tables of literals, what is stable, whether statements come before it (`cpp_shape.ml`) |
| `compiler/python/semantic/cpp_place.py` | where each local is declared, the locals that are machine integers, what a generator closes, the order of generators and classes, which C++ names meet (`cpp_shape.ml`) |
| `compiler/python/semantic/names.py`, `c_macros.py`, `hidden.py` | the C++ name of a Python name (`names.ml`); the 22,490 macros it escapes, written by `tools/gen_c_macros.sh` with the compiler's; the compiler's own names |
| `compiler/python/semantic/restrictions.py` | what the lowering cannot write (`restrictions.ml`), and a call of None used as a value (`passes.ml`) |
| `compiler/python/semantic/hashed_keys.py` | what generic code is given for a type parameter it hashes, and the dataclasses hashed by their fields (`passes.ml`) |
| `compiler/python/semantic/allocations.py` | what allocates, where a collection may run and where a thread may stop (`effects.ml`) |
| `compiler/python/semantic/claims.py` | the claims `@noalloc` and `@noraise`, with the calls that lead to what breaks one, and what a generator or an override of a host's method may raise (`effects.ml`) |
| `compiler/python/semantic/may_differ.py` | the warnings of code that may differ from CPython (`passes.ml`) |
| not yet | of `effects.ml`, the rule on objects whose text the runtime makes for a union, which reads what the checker noted, the report of `--effects`, and what the lowering alone asks; `cdata_views.ml`; of `passes.ml`, what generic code does with the classes it is given (`check_type_args`), which reads what the checker noted, and the order of the passes; the test of class patterns in `unset.ml` (`pattern_reads`), whose places are not in the document; the relations between values (`relations.ml`, [relations.md](relations.md)) |

Without the relations a port cannot know that an index is inside or a divisor is not 0, so the tests make the documents, and ask the
compiler, with nothing proven (`--no-relations`). Porting `relations.ml`, with `linear.ml` and `touches.ml`, is on 0.4's list (SPEC.md).

**The same result.** `tests/analyses_test.py` compares 505,456 lines of 982 programs, under CPython and compiled: each class's fields; each
function's level, size, escaping parameters and locals; where each of 10,146 objects lives and why; and eight answers about every expression. No program that compiles
has instances without an end, so `instances.py` is also asked about 5,165 documents whose generic calls are changed at random; 154 have none, and the
error and its place are the same. The same documents give generic code other types as keys, 223 of them some that cannot be one.

What the lowering cannot write is asked of each definition: of those programs, of the 137 of `tests/rejects` that the analyses reject (as
they were then), and of 2,026 documents with statements and expressions moved. Another document of each
program but the largest has some definitions made private or given the C++ name of another, and each generator's locals get their C++ names again.

`names.py` is asked about 95,000 names: every macro and keyword with underscores around it, and names made at random of what the rules look
at. No two of them have one C++ name.

Each function (at most about 60 functions and 60 methods of a program) is claimed `@noalloc` and `@noraise` in turn: 95,181
answers, 48,678 of them errors with the calls that lead to what breaks the claim, the same.

Every warning of a difference from CPython is the same, and what hashing each dataclass by its fields marks or rejects. One warning reads
the syntax tree, which the HIR does not have: a generator that yields where dropping it leaves something to run. `may_differ.py` is given those
generators, and `tests/syntax_passes_test.py` compares which they are (`ast_walk.py`).

The port found a fault of the compiler: a method of an object in a field as a value (`ask = self.inner.ask`) gave C++ that does not
compile (`tests/cases/bound_method_of_field.py`). And three of its warnings (`tests/warnings/same_place`): a recursive function at the place
of another module's had none; a constant power beyond an int counted as one with a fraction; a yield inside a match statement was not seen.

## The gaps

Found in the port ("met") or by small programs run for this note ("probed"). The counts are of the
OCaml outside `compiler/ocaml/src/cpp` and the generated `c_macros.ml` (50,700 lines with comments), by
regular expression, so they give the size of a gap, not an exact number. Ordered by what each would
cost in porting the rest.

**Now:** 1, 2, 6, 8, 9, 11 and 12 are closed, in C++ and in the VM, and 4 in C++
([recursion-limit.md](recursion-limit.md): `sys.setrecursionlimit`, with a test of the stack pointer, which cost nothing
measurable; the VM has 1001 frames). 5 and 14 are closed too: the standard library has files, processes, threads, `re`,
`json`, `hashlib` and `argparse`, and `assert_never(x)` is taken after `isinstance()` tests. Of 13 the `type` statement
and a parameter of type `Sequence` are built. 3, 7, 10, 15 and the rest of 13 are as they were. The table is the
pilot's.

- 1: a member whose class has an `__eq__` of its own is rejected; a key's members are frozen
  dataclasses, ints, strs, bools, None and plain Enums (docs/types.md, "Unions").
- 7: not small. A module's variables belong to its own unit: another module's store would need the
  variable marked as rebound before the module that reads it is checked (its reads are taken as
  stable otherwise), the order of initialisation and the C++ export to follow.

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

- **The passes over the HIR carry over**, the printer and the effects pass say, at twice to two and a
  half times the OCaml's time. They can be ported and compared one by one, through the HIR's JSON.
- **The VM's generator came next**: "The next pass", below. The lexer is ported too; the parser (gap 3) waits for
  its own way. The checker comes after them, where names of one type (gap 10) and stores into
  another module (gap 7) will cost most.

## The next pass: the VM's generator

It is ported since ([self-hosting-vm.md](self-hosting-vm.md)); this is why it was chosen. Written after the gaps above
were closed (December 2026). The port run on itself first: its two programs (`print_cpp.py` and `check_effects.py`,
6,731 lines with their modules), as HIR and as C++ trees.

| | Compiled (release) | CPython |
|---|---|---|
| the effects pass over both: 349 functions, 0 differ | 0.21 s | 2.0 s |
| reading their HIR (3.0 MB of JSON) | 0.17 s | 0.55 s |
| printing both in both forms: every file the same | 0.15 s | not measured |

**Why `vmgen.ml`** (4,354 lines, 229 functions):

- Its input exists: the HIR's JSON. Its output is bytes, `snakehead vm -o`'s image, so a comparison is
  exact and says where the first difference is; every program of the corpus the VM takes is a test.
- It needs little of the checker: `Unset` (430 lines), `Reflect_types`, the constant folding of `Types`
  (ported with the effects pass) and small lookups of `Decl`, `Dynamic` and `Exceptions`.
- `Ranges` (1,155 lines) or `Escape` (379) would be smaller, but nothing outside the compiler shows
  their results: each would first need a dump to compare with.

**What it needs, tried in small programs** on both paths. These work: a table keyed by types (a union of
frozen dataclasses), a code buffer patched in place, closures that emit into it, an exception with a
place, a generic table class, functions held in a dict.

| Missing | Without it |
|---|---|
| a host function that writes bytes | one function in `hostio`, with its CPython twin |
| a dict keyed by an object compared by identity (`@dataclass(eq=False)`) | the object's index in the HIR's tables, which each has |
| a value from `x and y`, `sorted()` of tuples that hold a `tuple[T, ...]` | an `if`, a key |

`int.to_bytes`, `[a, *xs]`, `next(... for ...)` and the keys of the records that `hir_json.py` did not
read were in this table, and are done. None of the rest blocks. The work is in the size: 210 arms with a
`when`, and 92 C++ names of runtime functions matched as strings (hir-json.md, "To decide" 1).

**In what order.** First the image's writer and the types' table, tested on programs of a few functions;
then statements and scalar expressions; then the built-ins, by the count of corpus programs each one
opens. Dynamic code and hosts come last. The test counts the programs whose image is the same, and
fails when one is lost.
