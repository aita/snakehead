# One grammar for two parsers: polypact

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). Built in 0.4 (December 2026): the parsers of the compiler in
OCaml and of the one in Python are made by polypact from one grammar. It took the place of menhir, which made the first.

[polypact](https://github.com/aita/polypact) (called polyacc before; MIT, written in Rust without dependencies) makes parsers in eight languages,
OCaml and Python among them, from one spec whose actions are written in a small language of its own, Pact. For the self-hosting
([self-hosting.md](self-hosting.md)) that is the piece that was missing.

## What is there

| | |
|---|---|
| `compiler/polypact/python.polypact` | the grammar: the types of the tree, the rules with their actions, the functions these use |
| `compiler/polypact/ast.types` | which of the types `ast.ml` has, and what is called otherwise there |
| `compiler/ocaml/src/syntax/pygram.ml` | the parser polypact writes for OCaml, whose tree is of the types of `ast.ml`; `parse.ml` gives it the lexer's tokens |
| `compiler/python/syntax/pygram.py` | the one for Python (`--opt style=plain`); `parse.py` gives it the lexer's tokens and makes our tree of its |
| `compiler/polypact/generate.py` | writes the two, and `generated.txt`, the digests of the spec, the table and what was made of them |

## Changing the grammar

Change `python.polypact`, build polypact at the commit `generate.py` names (`cargo build --release`), and run

    python compiler/polypact/generate.py --polypact PATH

The two parsers are checked in, so building Snakehead needs neither polypact nor Rust. The CI runs `generate.py --check`, which needs neither: a
spec changed without its parsers, or a parser changed by hand, does not have the recorded digest. With `--polypact` it compares what the program
writes. A new token needs a name in `token.ml`, in `parse.py`'s `KINDS` and in the lexers.

`tests/parser/` holds the parser against CPython's `ast`, `tests/parser_port_test.py` the port against the OCaml.

## The hard points

- **The lexer stays ours.** The generated parser takes a list of tokens made elsewhere: a kind, a value, a place, a text. So
  indentation, brackets, f-strings, soft keywords and the formatter's trivia are as they were. The OCaml lexer makes the parser's tokens at
  once (`token.ml`); the formatter reads them by name.
- **Places** are what our lexer gives, lines from 1 and columns in bytes from 0; a node runs from its first to its last
  symbol. Pact cannot make a place: that of a `type` statement's annotation, which has no text, comes with the token.
- **The grammar**: 609 states, 385 productions, no conflicts.
- **The functions** (`join_strings`, `build_arguments`, `check_assign`, ...) are all in the spec, and nothing is written in the target
  language: `fail` makes an error, and `same_start` compares two places.
- **Messages** are ours: made from the token of the error. The parser can go on after an error; here it is told to stop at the first.
- **Depth**: a tree of more than 100,000 levels is an error ("nested too deeply").

## The Python parser

A module in simple Python for compilers like ours: no `Any`, plain dataclasses, a class for each type of value, tables
as lists; 4,590 lines, mypy --strict passes. Snakehead compiles it as it is. What it lacked for that, an ordinary program meets as well:

- `import typing as t`, and so for `dataclasses`, `enum`, `types` and `collections.abc` ([modules.md](../modules.md));
- a class that declares a field without a value, `loc: Loc`, the base of each variant's dataclasses ([classes.md](../classes.md));
- a local declared before it is assigned, `t: Seen`;
- `"".join((a, b))`, of a tuple.

Its trees and errors are those of the OCaml compiler: [self-hosting.md](self-hosting.md), "The parser".

## Against menhir

At the switch the two were compared over 24,870 programs: the repository's files, a Python's library, small cases, and 20,000 programs damaged at
random; 13,825 of them do not parse. Every tree was the same, with each place, and so was every error but two: "invalid parameter list" is now
placed from the `def` on, where it began at the end of the line before when the `def` is the first statement of a block.

| The lexer and the parser, seconds, the fastest of several runs | menhir | polypact |
|---|---|---|
| 60 files, 487 thousand tokens | 0.186 | 0.183 |
| the repository's 3,864 files | 0.66 | 0.63 |

That took the tree in the types of `ast.ml`, which polypact learned for this (`--types`), and the tokens made at once. With tokens turned and the tree
copied it took over a third longer.
