# One grammar for two parsers: polypact

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). Decided for 0.4 (December 2026): the parser of both compilers is
made by polypact from one grammar, in menhir's place. The compiler in Python has it. The OCaml one is still menhir's: what it waits for is below.

[polypact](https://github.com/aita/polypact) (called polyacc before; MIT, written in Rust without dependencies) makes parsers in eight languages,
OCaml and Python among them, from one spec whose actions are written in a small language of its own, Pact. For the self-hosting
([self-hosting.md](self-hosting.md)) that is the piece that was missing: one grammar from which come the OCaml compiler's parser
and the one Snakehead compiles. There is no release yet: `generate.py` names the commit.

## What is there

| | |
|---|---|
| `compiler/polypact/python.polypact` | `parser.mly` as a spec: the types of `ast.ml`, the header's functions, the rules |
| `compiler/python/syntax/pygram.py` | the parser polypact writes of it for Python (`--opt style=plain`); `parse.py` beside it gives it the lexer's tokens and makes our tree of its |
| `compiler/polypact/pygram.ml` | the same for OCaml; not used by the compiler yet |
| `compiler/polypact/generate.py` | writes the two with `--polypact PATH`, and `generated.txt`, the digests of the spec and of what was made of it |
| `compiler/polypact/trial.ml`, `compare.py` | the OCaml one against menhir's: `python compiler/polypact/compare.py [--time] [--stdlib]` |

The two parsers are checked in, so nobody needs polypact or Rust to build Snakehead. The CI runs `generate.py --check`, which needs neither: a spec changed
without its parsers, or a parser changed by hand, does not have the recorded digest. With `--polypact` it compares what the program writes.

A change of the grammar is made in `parser.mly` and in the spec, until menhir goes. `tests/parser_port_test.py` finds a difference.

## The hard points

- **The lexer stays ours.** The generated parser takes a list of tokens made elsewhere: a kind, a value, a place, a text. So
  indentation, brackets, f-strings, soft keywords and the formatter's trivia are as they are. The
  lexer is ported by hand (`compiler/python/syntax/lexer.py`).
- **Places** are what our lexer gives, lines from 1 and columns in bytes from 0; a node runs from its first to its last
  symbol, as with menhir. Pact cannot make a place: the one place of no text, that of a `type` statement's annotation, is given by `parse.py` and `trial.ml`.
- **The grammar**: 609 states, 385 productions, no conflicts, the same precedences.
- **The header's functions** (`join_strings`, `build_arguments`, `check_target`, ...) are all in the spec, and nothing is written in the target
  language: `fail` takes the place of an error, and `same_start` compares two places.
- **Messages** are ours: made from the token of the error, as now. The parser can go on after an error; here it is told to stop at the first.

## The Python parser

A module in simple Python for compilers like ours: no `Any`, plain dataclasses, a class for each type of value, tables
as lists; 4,590 lines, mypy --strict passes. Snakehead compiles it as it is. What it lacked for that, an ordinary program meets as well:

- `import typing as t`, and so for `dataclasses`, `enum`, `types` and `collections.abc` ([modules.md](../modules.md));
- a class that declares a field without a value, `loc: Loc`, the base of each variant's dataclasses ([classes.md](../classes.md));
- a local declared before it is assigned, `t: Seen`;
- `"".join((a, b))`, of a tuple.

Its trees and errors are those of the OCaml compiler: [self-hosting.md](self-hosting.md), "The parser".

## The OCaml parser against menhir's

The whole tree with each place, or the error's text and place, over the repository's files and a Python's library (4,494 files with `--stdlib`): the
same for all.

Its tokens and its tree have types of their own, `{ kind; loc }` with a place of two positions. Turning ours into its and copying the tree
into `Ast` cost more than the parse. So it was measured as it would be in the compiler, in a version made by hand: the lexer makes polypact's tokens at
once, and the actions build `Ast`.

| 487 thousand tokens, 60 files, seconds | menhir | polypact |
|---|---|---|
| the parser alone, from tokens made before | 0.030 | 0.033 |
| the lexer alone, making the parser's tokens | 0.092 | 0.086 |
| both, as `Parse.module_` runs them | 0.120 | 0.122 |
| both, with the tokens turned and the tree copied | | 0.17 and more |

So the two are level, if polypact writes a parser whose tree is in the types of an existing module (request E). Without it the switch would make
parsing slower.

The lexer took nine tenths of the time before: it looked for each word in a list of the keywords, and for each operator in a list of them all. Both are
matches now: over these files it takes 0.084 s where it took 0.258 s.

## What was asked of polypact

| | Request | |
|---|---|---|
| A | an output for Python in simple typed form | done (`style=plain`) |
| B | a state that can only reduce does so without reading the next token | done |
| C | `fail` with a place | done |
| D | `same_start` | done |
| E | OCaml: the tree in the types of an existing module | asked for again, with the form: a list of the types, records of two named fields or no place, a flat place made of four ints |
| F | OCaml: a faster loop | done, twice |

## What is left for the OCaml compiler

1. Request E.
2. The lexer makes polypact's tokens at once; the formatter reads their kinds in place of menhir's constructors.
3. `parse.ml` runs the generated parser; `parser.mly`, menhir, `trial.ml` and `compare.py` go.
