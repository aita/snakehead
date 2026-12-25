# One grammar for two parsers: a trial of polypact

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). **A trial** (December 2026): nothing of the build uses it;
menhir makes the compiler's parser.

[polypact](https://github.com/aita/polypact) (called polyacc before; MIT, written in Rust without dependencies) makes parsers in eight languages,
OCaml and Python among them, from one spec whose actions are written in a small language of its own, Pact. For the self-hosting
([self-hosting.md](self-hosting.md)) that is the piece missing: one grammar from which come the OCaml compiler's parser
and the one Snakehead compiles. Tried: commit `4b6cfebd8917b5b3c509c95f01cc262d257a63ab`. There is no release yet.

## What is there

| `compiler/polypact/` | |
|---|---|
| `python.polypact` | `parser.mly` as a spec: the types of `ast.ml`, the header's functions, the rules |
| `pygram.ml` | what `polypact build --target ocaml` writes of it, checked in, so that nobody needs Rust; the parts that come from polypact may be used without restriction (its LICENSE-GENERATED.md) |
| `trial.ml`, `compare.py` | the comparison with menhir's parser: `python compiler/polypact/compare.py [--time] [--stdlib] [--polypact PATH]` (the last: `pygram.ml` is what the pinned commit writes) |

No test of CI runs it, so a change of `parser.mly` does not reach the spec by itself: `compare.py` shows what differs.

## The hard points

- **The lexer stays ours.** The generated parser takes a list of tokens made elsewhere: a kind, a value, a place, a text. So
  indentation, brackets, f-strings, soft keywords and the formatter's trivia are as they are. The
  lexer is ported by hand (`selfhost/lexer.py`).
- **Places** are what our lexer gives, lines from 1 and columns in bytes from 0; a node runs from its first to its last
  symbol, as with menhir. Pact cannot make a place: the one place of no text, that of a `type` statement's annotation, is given in `trial.ml`.
- **The grammar**: 609 states, 385 productions, no conflicts, the same precedences.
- **The header's functions** (`join_strings`, `build_arguments`, `check_target`, ...) are all in the spec, and nothing is written in the target
  language: `fail` takes the place of an error, and `same_start` compares two places.
- **Messages** are ours: made from the token of the error, as now. The parser can go on after an error; here it is told to stop at the first.

## The OCaml parser against menhir's

The whole tree with each place, or the error's text and place, over the repository's files and a Python's library (4,494 files with `--stdlib`): the
same for all.

| 2.28 million tokens of the repository's files, the fastest of eight | |
|---|---|
| menhir | 0.165 s |
| menhir, with a comparison of ints in `Syntax.Parse.run` | 0.145 s |
| the trial's, from its tokens | 0.135 s |
| our tokens turned into its | 0.22 s (the lexer could make them at once) |
| its tree copied into `Ast` | 0.09 s |

So it is faster than menhir, by a fifth as things are and by a little when `Syntax.Parse.run` does not use the polymorphic `min` for each token.
(The commit tried before, `c66bf61af`, took 1.6 times menhir's time.) What turning the tokens and copying the tree cost comes on top until the
lexer makes its tokens and the compiler uses its tree. The object file's code and data are 449 KB against menhir's 529 KB.

Its tree has types of its own, `{ kind; loc }`; `trial.ml` copies it into `Ast` in about 100 lines.

## The Python parser

`--opt style=plain` writes a module in simple Python for compilers like ours: no `Any`, plain dataclasses, a class for each type of value, tables
as lists. For this grammar it is 4,580 lines and passes mypy --strict. Snakehead does not compile it yet. In the order met:

- `import collections.abc as`, `import dataclasses as` and `import enum as`: the subset has `from ... import` of them;
- with those rewritten by hand, a class that only declares `loc: Loc`, the base of each variant's dataclasses: "class-level fields are
  supported only in dataclasses yet". What comes after it was not looked at.

## What was asked of polypact

| | Request | |
|---|---|---|
| A | an output for Python in simple typed form | done (`style=plain`); the two points above are left |
| B | a state that can only reduce does so without reading the next token | done |
| C | `fail` with a place | done |
| D | `same_start` | done |
| E | OCaml: the tree in the types of an existing module | on hold |
| F | OCaml: a faster loop | done, twice |

## What the switch waits for

It is planned for 0.4, polypact in menhir's place. Left are the tokens and the tree in the forms above, which now cost more than the parser itself
(request E would take the copy away), and a Python side that Snakehead compiles.
