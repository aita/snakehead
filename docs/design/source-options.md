# Compiler options written in the source

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-26, for 0.4). One table of the options, `compiler/ocaml/src/syntax/options.ml`, is what the command line
(`Main.parse_opts`), the comment and the project file's `build(...)` take their names and values from; an option goes through
`Main.take` whether the command line or the comment gives it. `tests/source_options_test.py` holds the two against each other.

```python
# snakehead: dynamic, pedantic
# snakehead: no-bigint, gc=mini

import struct
...
```

`snakehead run game.py` then does what `snakehead run --no-bigint --gc mini game.py` does, and one file carries how it is meant to
be compiled.

## 1. How it is written

- A line that begins with `# snakehead:`, in the place `dynamic` has today: among the first ten lines, before the
  first statement (a docstring may stand above it). There may be several lines.
- Then words with commas between them: the command line's long options without the dashes, `name` or `name=value`:
  `no-bigint`, `int=64`, `cpython-diff-warnings=error`. There is no second set of names. With the dashes it is an error that shows the word without them, as there is one
  spelling (proposed). A list goes on
  over the commas: `kind=native, bytecode, gc=mini` gives two kinds. (`build` makes several; `snakehead run` takes one, so for a file that
  names two it needs `--kind`.)
- A value stands after a `=`, and nothing else on the line: a note goes into a comment of its own.
- **An unknown word is an error**, with the nearest one that exists, and so is a value the option does not take. So are two
  words that contradict each other.
- `# snakehead: ignore[tag]` stays what it is: about its line, anywhere in the file.
- One further down, one after code on its line, and one written `#snakehead:` do not count, and a warning says so.
- Under CPython it is a comment.

## 2. Which options, and what they apply to

| | Options | Where the comment counts |
|---|---|---|
| **Of a module** | `dynamic`, `pedantic`, each tag's `...-warnings=` | in any module, for that module |
| **Of the program, changing what it does** | `no-bigint`, `int=`, `threads=racy` | in the main file; in an imported module a **demand**: an error where the program is compiled otherwise |
| **Of the program, changing only how it is built** | `gc=`, `kind=`, `libs=`, `static-cxx`, `modules`, `no-eager-free`, `assert-ranges`, `hash-seed=`, `host-threads`, `host-shares`, `host-enters` | in the main file; passed over in an imported module, which may be a program itself when it is run alone |
| **Never: the profile** | `release`, `dev`, `size=`, `debug-checks`, `no-debug` | an error that says to give it on the command line or in the project file |
| **Never: the machine** | paths and tools (`cc`, `runtime`, `project`, `shvm`, `-o`, `cpu`), what a command prints (`effects`, `ranges`, `show-inferred`) | an error that says to give it on the command line or in the project file |

- **Why an imported module may demand.** A module written for ints of 64 bits that wrap gives other results with ints of any
  size, and the reverse. Such a mismatch must not pass in silence.
- **Why no profile** (`release` decided, 2026-12-25; the others with it are proposed). The same program is built both ways, for
  development and to be given away: that is chosen at each build and is no property of the source.
- **Why no paths or tools.** They belong to a machine and not to a program, and opening someone's file must not choose
  which program is started.
- Installed packages and `stdlib/`: the rules of an imported module, but that the levels of their warnings stay the default,
  whatever a comment of theirs says ([pedantic.md](pedantic.md), 4.2): their code is not the program's to mend. Where the package is itself
  the program that is compiled, its modules are the program's own, and what they say counts.
- The main file is the one the command names; with a host's own `main` it is the module of the project's entry.

## 3. Which one wins

The command line, then the comment, then the project file (`build(...)`), then the default. So `--int big` tries a
file another way with no edit. For `dynamic`, which only adds modules, all three add up; the opposite is not written, as
today.

`snakehead check --show-options FILE` prints each option that is not the default and where it came from. (Not what the command
prints or of the machine: those are on the command line before you.)

## 4. The register VM, the REPL, `vm --module`

- `vm`, and `build` with `--kind=bytecode` or `bundle`, read the comments alike. An option the VM lacks (`no-bigint`, `int=`) is the
  error it is on the command line. One about how C++ is built (`static-cxx`, `modules`) is passed over there, so that a file built both
  ways may have it.
- A module compiled alone (`vm --module`) needs nothing of its demand in the image, as was proposed: the VM has Python's int alone, so
  another demand is an error when the module is compiled, and a program that loads modules cannot be compiled with another int.
- The REPL reads the comments of the file it is given, not of what is typed. It gives no warnings, so `--pedantic` and the tags' levels
  are an error on its command line, and passed over in the file's comment.

## 5. Tests

Each option by comment gives the same C++, image and build directory as on the command line; each error above; the order of section 3;
an imported module's demand met and not met; the same file run alone and imported; the formatter leaves the lines as they
are; the Python mirror of the lexer or the reader of the marker follows.
