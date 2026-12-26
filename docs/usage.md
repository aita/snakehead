# Commands

`snakehead COMMAND FILE [options]`. `snakehead --help` lists every command and option. Options can also be
written in the source or in `snakehead.build`: [Options](options.md).

| Command | Does |
|---|---|
| `check FILE` | reports what would not compile; builds nothing |
| `run FILE [-- ARGS]` | builds, then runs with ARGS |
| `build FILE` | builds, and prints where the program is |
| `vm FILE --run [-- ARGS]` | runs on the register VM |
| `repl [FILE]` | the prompt, after FILE if given |
| `annotate FILE` | writes the inferred type hints into the source (`--diff`, `--check`), and records them in [`snakehead.hints`](no-hints.md#when-a-type-is-found) |
| `fmt FILE` | formats as `ruff format` does (`--diff`, `--check`) |
| `cpp FILE -o DIR` | writes the C++ to read or to build yourself |

For CI: `fmt` and `annotate` with `--check` or `--diff` change nothing; `fmt` exits with 1 where a file
would change.

Options you are likely to use with `build` and `run`:

| Option | Does |
|---|---|
| `--release` | the optimised build; without it, the `dev` build |
| `-o DIR` | builds under DIR instead of `build/` |
| `--cc clang`, `msvc`, `gcc`, `wasm` | the C++ compiler; `--cc clang=PATH` names one |
| `--kind=KIND` | what to make (below) |
| `--static-cxx` | links the C++ library into the program |
| `--size=small` | optimises for size |
| `--cpu NAME` | uses a processor's instructions (`native`: this one's; the program may not run elsewhere) |
| `--dynamic`, `--pedantic` | [dynamic code](no-hints.md#dynamic-code); [stricter errors](options.md#--pedantic) |

A second `build` compiles only what changed.

## The two profiles

`dev`, the default, is quick to build and not optimised, with the runtime's checks for C++ hosts.
`release` (`--release`) is optimised: use it for what you ship and whenever you measure time. A program
behaves the same in both. Each builds in its own directory, so switching keeps both caches.
[The build](build.md#build-profiles) has the compiler flags.

## Kinds of build and packing

`--kind=native` (the default), `bytecode`, `bundle` or `wasm` says what `build` makes, and `--pack` puts the
result into an AppImage or an `.app`: [Packaging and platforms](packaging.md).

## The register VM and the REPL

`snakehead vm FILE` compiles FILE to an image for a small virtual machine, `FILE.shbc` (`-o PATH` names
another); `--run` runs it. It starts quickly and needs no C++ build of your program. It is made for
microcontrollers first and covers less of the language than the compiler: what it lacks is an error that
says `not supported by the VM yet` or names why. It has no `threading`, no C libraries and no C++ hosts.

The VM itself, `shvm`, is built with Python and clang the first time it is needed (`SNAKEHEAD_SHVM` names
one you have). On x86-64 Linux it compiles hot functions to machine code as it runs
(`SNAKEHEAD_VM_JIT=off` turns that off).

`snakehead repl` is a prompt:

- Each chunk you type is compiled on your machine and run on the VM. A chunk is a line, or more while a
  bracket, a triple-quoted string or a compound statement is open (an empty line ends that).
- A name typed again replaces the old one. `_` is the last value shown.
- Ctrl-C stops what runs; `exit()`, `quit()` and Ctrl-D leave.
- The keys are those of CPython's prompt, with history and Tab completion.
- `import` finds the modules of the current directory; `%reload mod` loads one again.
- `snakehead repl FILE ARGS` runs the program first and keeps its names, as `python -i` does.

What differs from CPython's prompt is in [Differences](differences.md#the-repl). Running on a board (a
Raspberry Pi Pico, QEMU, a game console in an emulator) is an experiment:
[design/microcontroller.md](design/microcontroller.md) and [build.md](build.md#every-command-and-toolchain).

## Modules loaded while a program runs

A program can load modules that it did not know when it was compiled: plug-ins, a user's scripts
([design/loading.md](design/loading.md), section 3). They are bytecode. A program compiled to C++ holds the register VM to run them; one that
runs on the VM (`snakehead vm --run`, `--kind=bytecode`, `--kind=bundle`) has it already.

```python
# app.py
import importlib
import sys

import api

sys.path.insert(0, "plugins")
for name in ["greet"]:
    importlib.import_module(name).register(api.App())
```

```python
# plugins/greet.py
import api


def register(app: api.App) -> None:
    app.add("greet", lambda who: f"hello {who}")
```

```python
# snakehead.build, beside app.py: what the modules it loads may import of it
build(register=["api"])
```

```bash
snakehead vm --module plugins/greet.py    # plugins/greet.shbc
snakehead run app.py                      # compiled to C++; or: snakehead vm app.py --run
```

CPython runs the same files, from `greet.py`.

- **Where it is found**: among the modules imported already, then the program's own, then `NAME.shbc` in the directories of
  `sys.path`, which is empty until the program adds to it. A package is one image: `snakehead vm --module plugins/pack` makes
  `plugins/pack.shbc` of `plugins/pack/__init__.py` and all its modules.
- **What it gives** is a module whose attributes are read when the program runs: a module of the program that imports
  `importlib` is taken as with `--dynamic`. Its functions, classes and variables are the module's own; an exception
  of a class of its own is caught with `except Exception` and tested with `isinstance(e, m.Error)`. A class of its own derives from another of
  its own or a built-in exception, not from one of the program's yet.
- **What a loaded module is**: dynamic code. Its hints are not read, as CPython does not either, so an argument
  of another type than a hint says is no error of the call; the functions of the program that it calls check theirs. It has of the
  standard library `typing`, `dataclasses`, `enum`, `abc`, `collections`, `functools`, `itertools`, `operator`, `bisect`, `heapq`,
  `math`, `time`, `sys`, `string`, `textwrap`, `pprint`, `graphlib` and `colorsys`, each a copy of its own
  in the image; an import of another is an error of `vm --module`. The program gives it files and the rest, by functions in a module it exports.
- **What it may import** of the program: the modules that `build(register=[...])` names, with their public names. Another
  module of the program is an `ImportError` that says so.
- **It is checked before it runs**: its instructions against the types of their operands, its tables, its version. A
  damaged file, one made by another version, or one that is not what `vm --module` writes, is an `ImportError` naming the file and what is wrong; it
  never reads or writes memory that is not its. That is no sandbox: a module that is loaded calls whatever the program exports, may
  run without end, and may take all the memory there is.
- **In a program compiled to C++** the loaded module works on the program's own objects: a list, a dict or an object that goes over is the
  same one on both sides. Hot functions of the module are compiled to machine code as they run, on x86-64 Linux (`SNAKEHEAD_VM_JIT=off`: not). The executable
  grows by the VM, about 3 MB; a program that loads nothing has none of it. Not yet, each an error that says so:
  - with `import threading`; with `--int 64`, `32` or `native`; with `--gc mini`; as C++ modules (`--modules`); built by MSVC or for the web;
  - setting a variable of the program's module from the loaded one (`api.LIMIT = 5`): give it a function that does;
  - what dynamic code in C++ cannot take of an exported module: a generic function, a coroutine, a type it has no form for. The error names it.
  - `itertools.islice`, `tee` and `compress` in a loaded module (an error of `vm --module`, on the VM too).
- **A function of the module where the program's typed code takes a `Callable`** is called with its arguments, and its result is converted, a
  `TypeError` where it is of another type. On the VM typed code cannot give one to a function that calls it itself, such as `sort(key=...)`.
- A loaded module cannot have the name of the program's first file on the VM. A board's firmware loads none.
