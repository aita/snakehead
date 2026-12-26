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
| `annotate FILE` | writes the inferred type hints into the source (`--diff`, `--check`) |
| `fmt FILE` | formats as `ruff format` does (`--diff`, `--check`) |
| `cpp FILE -o DIR` | writes the C++ to read or to build yourself |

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

## Kinds of build

`snakehead build --kind=KIND` (and `run`), or `build(kind="KIND")` in `snakehead.build`, says what the program is
built into; the command line replaces the project's. Why, and what is planned, is in
[design/build-kinds.md](design/build-kinds.md).

| kind | what it is | where |
|---|---|---|
| `native` (the default) | an executable compiled from the C++ | `build/<toolchain>-<profile>/` |
| `bytecode` | an image for the register VM, run by `shvm app.shbc` of the same image version | `build/bytecode/app.shbc` |
| `bundle` | one executable file: the register VM, `shvm`, with the image attached | `build/bundle-<system>/app` (`.exe` for Windows) |
| `wasm` | WebAssembly compiled from the C++; the same as `--cc wasm` | `build/wasm-<profile>/` |

`build` takes several at once, and prints a path for each: `--kind=native,bytecode`, or `kind=["native", "bytecode"]`.

- **What the register VM does not have** (`threading`, `snakehead.ffi`, a host, a construct it does not support yet)
  is an error of the build with `bytecode` or `bundle`, before any kind of the list writes a file:
  `app.py:1:1: error: import of threading: bytecode runs on the register VM, which has one thread, build it with --kind=native`.
- **`--cc`** names `native`'s compiler. It is an error where no `native` is built, and so are the options of compiled C++
  (`--release`, `--gc`, `--threads=racy`...) where no kind compiles any; in the project file they are for the kinds they concern.
- **A bundle needs no C++ compiler where there is a shvm**, and it is for the system its shvm is for:
  `snakehead build app.py --kind=bundle --shvm shvm.exe` on Linux makes `build/bundle-windows-x86_64/app.exe`. Without `--shvm`
  (or `SNAKEHEAD_SHVM`) the build makes one for this system, once, and keeps it in the cache; `python runtime/vm/build.py --ship -o DIR`
  makes one to give to `--shvm` (for Windows, there and with MSVC's libraries: MinGW is not supported for a program to distribute). It must run the images of this Snakehead (`shvm --version` names their version).
- **Standard modules over a C library** (`zlib`, `sqlite3`, `hashlib`...): the build makes a shvm that has them, with the library linked in,
  as in what `--pack` packs (`--libs=` says otherwise), and its licence in the notices. A shvm given with `--shvm` must have them
  (`runtime/vm/build.py --ship --native zlib`), or the build refuses it. So must the shvm that runs a `.shbc`.
- A bundle takes every argument as the program's, and checks its image at each start: a file that was cut, stripped (`strip`
  drops the image) or changed says that it is damaged and ends with status 2.
- **A bundle for macOS has not been run on a Mac**, nor has shvm been built there. The build signs it ad hoc with `codesign`;
  made on another system it is not signed, and the build says the command to run on a Mac.
- Every kind has `THIRD-PARTY-NOTICES.txt` beside it ([stdlib.md](stdlib.md)): keep it with the program.

## Packing a program

`snakehead build --pack=PACK`, or `build(pack="PACK")`, packs the executable of `native` or `bundle`: `file` (the default) is
the executable as it is, `appimage` an `.AppImage` for Linux, `app` an `.app` for macOS, both in `build/pack/<kind>/`. Several with commas or in a list, as with `--kind`.
What a program says of itself is in the project file (all of it optional for `appimage`):

```python
application(name="Star Chart", identifier="org.example.starchart", version="1.2.0",
            icon="icon.png",       # a PNG of 512 x 512 or 1024 x 1024 pixels
            terminal=False)        # True: a desktop starts it in a terminal
```

**`.AppImage`** (Linux, x86-64 and AArch64): one file that runs where it is put, `Star_Chart-1.2.0-x86_64.AppImage`.

- **To make one**: `mksquashfs` (the package `squashfs-tools`), and once the network: the build fetches AppImage's runtime
  (type2-runtime, release 20251108), checks its SHA-256 and keeps it in the cache. `SNAKEHEAD_APPIMAGE_RUNTIME=FILE` names that file on
  a machine without a network.
- **To run one**: nothing but FUSE; without it (in a container) `app.AppImage --appimage-extract-and-run`, or
  `APPIMAGE_EXTRACT_AND_RUN=1`. Arguments that begin with `--appimage-` are the runtime's.
- **glibc**: an AppImage does not carry it. The program needs that of the machine it, or its shvm, was built on, or a later one; the build
  prints which. To serve older systems, build on the oldest of them, in a container say.
- **The C++ library** is linked in, in a `native` program as with `--static-cxx`; a `bundle` always has it.
- **Libraries of `snakehead.ffi`** that are files are in it. Another library that one of them needs is not found there.
  A shared library file of `build(libraries=...)` is an error, in an `.app` too: link the static one. One that the linker found by
  its name must be where the program runs, and the build names it.
- **Licences: whoever distributes the AppImage passes on `THIRD-PARTY-NOTICES.txt`**, which is beside it and inside it
  (`usr/share/doc/`). AppImage's runtime is a program of its own at the front of the file, and has libfuse linked in, under the
  LGPL 2.1: the notices have that licence's text and say where the sources of the runtime and of libfuse are.

**`.app`** (macOS): the directory `Star Chart.app`. **No Mac has run one**: there is none where Snakehead is developed or in its CI, and
the tests check only its files and its `Info.plist`. A native build on macOS is as untested.

- It needs `name`, `identifier` and `version` (one to three numbers with dots) of `application(...)`; the icon becomes an `.icns` file.
- `terminal=True` is an error: a program that the Finder starts has no terminal. Ship the executable itself.
- The libraries of `snakehead.ffi` that are files are beside the executable, in `Contents/MacOS`. A `native` program's reports have no Python lines.
- **Signing.** On a Mac the build signs it ad hoc, without a certificate, which an arm64 Mac needs to start it at all; another
  Mac still warns of an unknown developer. On another system (a `bundle` with a macOS `shvm`) it is left unsigned, and the build prints
  the command to run on a Mac. The build never asks for a certificate or a password. With a Developer ID of your own, sign the
  libraries first in the same way, then:

```bash
codesign --force --options runtime --timestamp --sign "Developer ID Application: NAME (TEAM)" "Star Chart.app"
ditto -c -k --keepParent "Star Chart.app" chart.zip
xcrun notarytool submit chart.zip --keychain-profile PROFILE --wait
xcrun stapler staple "Star Chart.app"
```

**Data files.** `application(data=["images", "levels/first.txt"])` names files and directories, from the project file's
directory. The program finds them as under CPython, `Path(__file__).parent / "images"`, by what `__file__` is:

- `snakehead run` and a dev build of `native` or `wasm`: the source's own path, absolute, as CPython gives it. Nothing is
  copied, and such a build is not one to move.
- A build to be moved (`--release`, `bytecode`, `bundle`, and what is packed): the place where the source would be beside the data,
  which the build lays beside the executable (or the `.shbc`, or the `.js`), in an `.AppImage`'s `usr/share/<program>` or in an `.app`'s
  `Contents/Resources`. The program finds it from its own file, wherever that was moved. Ship the data with it: without
  it, opening a file is a FileNotFoundError that names the place. An executable in a `bin/` looks in `../share/<program>` first, where
  there is one, as an installed program does.
- The path on the build machine is not in what is built to be moved, but for a `native` build's debug information: `--no-debug` leaves
  that out.
- `wasm` in a browser: `__file__` is in the root of Emscripten's own file system, and the build puts no data there.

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
