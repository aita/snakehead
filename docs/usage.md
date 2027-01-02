# Commands

`snakehead COMMAND FILE [options]`. `snakehead --help` lists the commands and `snakehead COMMAND --help` a command's
options. Options can also be written in the source or in `snakehead.toml`: [Options](options.md).

| Command | Does |
|---|---|
| `run FILE [-- ARGS]` | runs on the register VM; `--native`: compiles to C++, then runs that. `run --bin NAME`: a program that the [project file](options.md#several-programs) names |
| `build FILE` | compiles to an executable, and prints where it is |
| `check FILE` | reports what would not compile; builds nothing |
| `test FILE [TESTS]` | runs the program's tests ([below](#tests)) |
| `repl [FILE [-- ARGS]]` | the prompt, after FILE if given |
| `fmt FILE` | formats as `ruff format` does (`--diff`, `--check`) |
| `annotate FILE` | writes the inferred type hints into the source (`--diff`, `--check`), and records them in [`snakehead.hints`](no-hints.md#when-a-type-is-found) |
| `emit cpp FILE -o DIR` | writes the C++ to read or to build yourself (`emit hir`: the checked program as JSON) |
| `prebuild [NAME...]` | makes beforehand what the first runs, builds and checks would make ([below](#building-beforehand)) |
| `merge-pgo` | joins the PGO data of several runs ("The register VM and the REPL", below) |
| `stubgen`, `symbolize` | [a C++ host's stubs](hosts.md); the lines of a [WebAssembly](packaging.md) error report |

For CI: `fmt` and `annotate` with `--check` or `--diff` change nothing; `fmt` exits with 1 where a file
would change.

## On the VM, or compiled to C++

`run` and `test` use the register VM, `build` compiles to C++; `--native` and `--vm` say the other.

| | default | the other |
|---|---|---|
| `run`, `test` | the VM: starts at once, needs no C++ compiler | `--native` |
| `build` | an executable compiled from C++ | `--vm`: an image, `FILE.shbc`; `--vm --standalone`: one file of the VM and the image |

- **To measure speed, use `snakehead run --native --release`.** The VM is made to start quickly; an optimised build is
  several times as fast.
- **What the VM cannot run is an error** that says so and names `--native`: a C library called with `snakehead.ffi`, an int of a
  fixed size (`int = 64`), and what it does not support yet. It is never compiled to C++ unasked: write `native = true` in `[run]` of `snakehead.toml` for a program that always needs it (`run --vm` takes that back). A program with a
  [C++ host](hosts.md) runs on a VM that is built with the host, for which it needs clang++.
- The options of compiled C++ (`--release`, `--cc`...) are errors without `--native`; in the source's comment and in
  `snakehead.toml` they are for the C++ build alone.
- A program behaves the same both ways, but for what [Differences](differences.md) lists of the VM.

Options you are likely to use with `build`, and with `run --native`:

| Option | Does |
|---|---|
| `--release` | the optimised build; without it, the `dev` build. `--profile NAME`: [one of your own](options.md#profiles) |
| `-o PATH` | `build` alone: where the result goes, a file, or a directory that is there or ends in `/`; what the program needs is put beside it |
| `--build-dir DIR` | keeps what is compiled under DIR instead of `build/`; without `-o` the result is there too |
| `--cc clang`, `msvc`, `gcc` | the C++ compiler; `--cc clang=PATH` names one |
| `--target=wasm`, `--vm`, `--standalone`, `--pack` | another form ([Packaging and platforms](packaging.md)) |
| `--pgo` | builds, runs the program once and builds it again by what that run did (`build` alone; [below](#a-build-by-a-profile-of-the-program)) |
| `--bolt` | `--pgo`, and the code laid out by one more run (Linux) |
| `--mode=python`, `--pedantic` | [dynamic code](no-hints.md#dynamic-code); [stricter errors](options.md#--pedantic) |

How each build is made is written in [`snakehead.toml`](options.md#the-project-file); `--config KEY=VALUE` gives one of its settings for once:

| In | Setting | Does |
|---|---|---|
| `[build]` | `static-cxx = true` | links the C++ library into the program |
| `[profile.release]` | `opt-level = "s"` | optimises for size |
| `[profile.release]` | `debug = "full"`, `"lines"`, `"none"` | how much debug information; `"lines"` is enough for error reports, and the default of a release build ([build.md](build.md#build-profiles)) |
| `[profile.release]` | `cpu = "NAME"` | uses a processor's instructions (`"native"`: this one's; the program may not run elsewhere) |
| `[profile.release]` | `separate-methods = true` | a faster build where a release has no link-time optimisation (GCC, clang without lld): methods are not inlined into other modules |

`-v` prints each file that is compiled, and `-q` only errors and warnings. A second `build` compiles only what changed.

## Building beforehand

`snakehead prebuild` is for a CI image, an installer or a new checkout. Nothing needs it: what is missing is made at its first use.

- It builds the VM that `run`, `test` and `repl` use, and the standard library for the modules that programs load. (Not with names or `-o`.)
- It makes the C++ of the standard library that [development builds share](build.md#build-speed-the-header-form-by-default), about a minute once for
  each version of Snakehead. With `--objects` it compiles that C++ too, for the toolchain `--cc` names (some minutes): the first build
  of a program then compiles the program's own files alone. Modules that need a C library (`zlib`, `sqlite3`...) are left to the first build that uses them.
- It checks packages and modules whole: `snakehead prebuild NAME...`, or without a name all on the project's paths (`paths` in `[build]` of
  `snakehead.toml`, `SNAKEHEADPATH`). `snakehead check` looks at what a program reaches; this looks at every function with hints, called or not, and prints
  each one that does not compile. Several names are checked at the same time (`-j N`). The exit code is 1 where one has errors.
- `-o DIR` writes the library's C++ to DIR, to ship as `library-cpp` beside the compiler's executable. One of another version is not used.

## The two profiles

`dev`, the default, is quick to build and not optimised, with the runtime's checks for C++ hosts.
`release` (`--release`) is optimised: use it for what you ship and whenever you measure time. A program
behaves the same in both. Each builds in its own directory, so switching keeps both caches.
[The build](build.md#build-profiles) has the compiler flags.

## A build by a profile of the program

```
snakehead build --pgo prog.py -- ARGS
```

makes a release build in three steps: the program is built so that it counts which functions, branches and loops
run how often, it is run once with ARGS, and it is built again with those counts, by which clang chooses what to
inline and how to lay out the code. The last line printed is the path of the result, `build/<toolchain>-release-pgo/prog.exe`;
it does what any build does, faster. Over are-we-fast-yet's 14 programs a run takes 9% less time in the mean (Bounce 21% and Json 20% less, NBody the same, Sieve 3% more), each measured on what it was trained with.

- **The run is the program's own work.** Give it input like that of its real use, and enough of it for a second or so.
  It reads and writes files as any run does, from the current directory; what it prints goes to standard error.
- **It must end by itself, with exit status 0.** A server needs an argument that ends it: a program stopped by a
  signal or by `os._exit()` leaves no counts, and one that fails is not built from.
- **Each `--pgo` build runs the program again** and builds all of it, so it takes about three times a release build. Use it for what you
  ship, not while you edit.
- **A profile is of one program.** Counts of another program, the standard modules' and the runtime's too, were of no
  use or made it slower, so Snakehead has none of its own to give.
- **`--bolt`** (Linux) does all of that and then lets LLVM's BOLT lay out the executable: the program runs a second time, and the blocks
  and functions that ran often are put together, what never ran apart. It is for a program of much code: the compiler's
  checker compiled from Python (30 MB) takes 2 to 4% less time than with `--pgo` alone, a small program the same. It needs `llvm-bolt`
  and `merge-fdata`, in Debian's and Ubuntu's package `bolt-<version>`. Do not `strip` the result: a build with `debug = "none"` has no symbols
  already, and strip may leave a file that does not run.
- clang only, with `llvm-profdata` and clang's profiling library beside it: on Debian and Ubuntu the packages `llvm` and
  `libclang-rt-<version>-dev`.

## The register VM and the REPL

`snakehead run FILE` compiles FILE to an image for a small virtual machine and runs it; `snakehead build --vm FILE` writes the
image, `build/bytecode/FILE.shbc` (`-o PATH` names another), for `shvm FILE.shbc`. It needs no C++ build of your program. It covers less of the
language than the compiler: what it lacks is an error that says `not supported by the VM yet` or names why. Its threads [take turns](concurrency.md).

The VM itself, `shvm`, is built with Python and clang the first time it is needed (`SNAKEHEAD_SHVM`, or `path` in `[vm]` of the project file, names
one you have; `snakehead prebuild` builds it beforehand). On x86-64 Linux it compiles hot functions to machine code as it runs
(`SNAKEHEAD_VM_JIT=off` turns that off).

`snakehead run --pgo-generate=app.pgo app.py` also writes what types came to each place of the source while it ran, and how often: which
classes an attribute was read of, whether a parameter was ever a float. It is text, sorted, and the same for two like runs but for the counts. It
is a sample, for you to read; **the compiler does not use it yet** ([design/bytecode-aot.md](design/bytecode-aot.md), 5.2). `snakehead merge-pgo
a.pgo b.pgo -o app.pgo` joins the files of several runs. `build --pgo` is another thing so far: it measures a program compiled to C++, and uses that at once.

`snakehead repl` is a prompt:

- Each chunk you type is compiled on your machine and run on the VM. A chunk is a line, or more while a
  bracket, a triple-quoted string or a compound statement is open (an empty line ends that).
- A name typed again replaces the old one. `_` is the last value shown.
- Ctrl-C stops what runs; `exit()`, `quit()` and Ctrl-D leave.
- The keys are those of CPython's prompt, with history and Tab completion.
- `import` finds the modules of the current directory; `%reload mod` loads one again.
- The prompt is in python mode: a hint says nothing there. So is a module that the prompt imports itself and that does not say its mode, nor the project file for it; a module has the mode
  it was first imported in until the session ends. `%mode` shows the prompt's mode, `%mode mod` a module's. `snakehead repl --mode=snakehead` checks what is typed as it does a program.
- `snakehead repl FILE -- ARGS` runs the program first and keeps its names, as `python -i` does.

What differs from CPython's prompt is in [Differences](differences.md#the-repl). Running on a board (a
Raspberry Pi Pico, QEMU, a game console in an emulator) is an experiment:
[design/microcontroller.md](design/microcontroller.md) and [build.md](build.md#every-command-and-toolchain).

## Modules loaded while a program runs

A program can load modules that it did not know when it was compiled: plug-ins, a user's scripts
([design/loading.md](design/loading.md), section 3). They are bytecode. A program compiled to C++ holds the register VM to run them; one that
runs on the VM (`snakehead run`, `build --vm`) has it already.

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

```toml
# snakehead.toml, beside app.py: what the modules it loads may import of it

[exports]
modules = ["api"]
```

```bash
snakehead build --lib --vm plugins/greet.py    # plugins/greet.shbc
snakehead run app.py                       # on the VM; or compiled to C++: snakehead run --native app.py
```

CPython runs the same files, from `greet.py`.

- **Its errors before it runs**: `build`, `run` and `vm` write `app.exports` beside the program, the names that it gives and what each takes, without a body and
  without a private name. `snakehead build --lib --vm --against app.exports plugins/greet.py` then refuses a name that the program does not give, a call with
  other arguments than the function or class takes, and a constant for a parameter that never takes one of its type. It looks at names that an import at the module's
  top gives and nothing else in the module binds. The image is the same as without, and the file is the same for an author with another version of Snakehead.
**A program that loads what strangers wrote** (mods, users' scripts) says `native = false` in `[load]` of its project file. Without it the program also loads modules compiled to machine code, `libNAME.so`, which nothing
can check: like CPython's extension modules, they may do whatever the program may. Bytecode is checked before it runs. For the same reason, put no directory on `sys.path` that others can write to.

- **Where it is found**: among the modules imported already, then the program's own, then `NAME.shbc` in the directories of
  `sys.path`, which is empty until the program adds to it. A package is one image: `snakehead build --lib --vm plugins/pack` makes
  `plugins/pack.shbc` of `plugins/pack/__init__.py` and all its modules.
- **Compiled to C++** (Linux, clang or GCC): `snakehead build --lib plugins/greet.py` makes `plugins/libgreet.so`, a shared library, which the program
  loads as it does the `.shbc`, and before one in the same directory. The module does the same in either form, but for what is listed below. One file goes with the program on the VM (`snakehead run`),
  compiled to C++, and compiled with `--release`, whatever profile it has itself.
  - **Before it is opened, the program compares what both were built with**: the version of Snakehead, the C++ compiler and its version, `int`, the garbage collector, threads, the runtime's own
    sources and what the project file or `SNAKEHEAD_CLANG_FLAGS` adds to the compiler's options; that the file is whole and of this system; and that the processor has each instruction set that it was compiled for (`cpu`). A library that does not go with the
    program is left alone, and **the `greet.shbc` beside it, or further on `sys.path`, is loaded instead**; with none, an `ImportError` names each thing with both values, before anything of the module runs. `SNAKEHEAD_LOAD_LOG=1` in the environment
    says on stderr which library was not used and why, as bytecode is slower. A library built with `debug-checks = true` needs a program that has them too.
  - So a module can be shipped with the program, or on its own, for programs made by the **same version of Snakehead with the same C++ compiler**. Any other needs it built again; bytecode needs the same version of Snakehead alone.
  - Where both forms are in one directory, build both again when the source changes: two that were made of different sources are an `ImportError`, as it would matter which of them is used.
    `snakehead run` builds its VM with clang, or with the compiler that `CXX` names: with `CXX=g++` it takes what GCC compiled.
    The VM that a release of Snakehead brings loads bytecode alone. `native = true` in `[load]` of the project file has `run` build one that takes both, once, which needs that compiler and Python 3.
  - **Nothing can check what it does**, as an image is checked: it is machine code, and may do whatever the program may. Load only what you trust as the program itself. A program that loads what others wrote
    refuses such modules with `native = false` in `[load]` of its project file.
  - Keep the libraries in a directory of their own, not beside the executable: a module `ssl` is `libssl.so`, as the system's is. `build --lib` stops where a module `libgreet.py` is beside
    `greet.py`, as CPython would take the library for that one.
  - A module that has a class deriving from one of the program's, of another module's or of the library's does not compile so yet: load that one as bytecode. No class of another
    module derives from one of a compiled module either. Not in a program that imports `threading`, which runs on the VM alone where it loads modules, and takes bytecode. Not with `static-cxx = true`, nor in the file that `build --vm --standalone` makes: such a program loads the `.shbc`, or says why it cannot load the library.
  - A changed module is found by the next run of the program, not by one that is running.
  - What it does otherwise than the same module as bytecode: its functions and classes are there from the start of its top, also for a module that it imports and that imports it back; `memoryview()`
    and what else dynamic code compiled to C++ does not have is a `TypeError`; and the standard modules that it imports, but for the small ones that are copies in it, are the VM's. So a generic method of an object
    of theirs is not found (`random.Random(1).choice(xs)`, an `AttributeError`; `random.choice(xs)` is there); a tuple that one of their functions gives back is a copy (`copy.deepcopy(t) is t` is False);
    a dict with values of one type that they give (`urllib.parse.parse_qs()`) and `pickle` of an object of a class of the module's are a `TypeError`; and `json.dumps()` asks the `__len__` of an object whose class derives from `dict` or `list`.
- **What it gives** is a module whose attributes are read when the program runs: a module of the program that imports
  `importlib` is taken as with `--mode=python`. Its functions, classes and variables are the module's own; an exception
  of a class of its own is caught with `except Exception` and tested with `isinstance(e, m.Error)`.
- **Its classes derive from the program's** (`class Star(api.Shape):`), those of the modules that `modules` in `[exports]` names, and from classes of the standard library that
  programs derive from: `json.JSONEncoder` and `JSONDecoder`, `html.parser.HTMLParser`, `logging`'s handlers, `Formatter` and `Filter`, `argparse.Action` and the formatters,
  `csv.Dialect`, `datetime`'s, `random.Random`, `configparser`'s, `io`'s and every exception. The program calls the methods that such a class has, `super()` works, and an object of it is one of
  the program's class to both sides. What the program's typed code gets of a method or a class attribute (`kind = "star"`) is converted to the type of its
  hint, a `TypeError` where it is of another. Not yet, each a `TypeError` of the class statement that says so, or an error of `build --lib --vm`:
  - a class that is `@final`, generic, a `NamedTuple`, a Protocol, or a frozen dataclass whose objects are values; `__new__`;
  - `@dataclass` with `frozen`, `slots` or `unsafe_hash`, or on a class that derives from a dataclass of the program's with a `__post_init__` or an `InitVar`. Else it is there, and gives
    what CPython's does, the program's fields first;
  - of several bases, two that are the program's or the library's, or one of those written before a loaded module's class (`class Star(Mixin, api.Shape)` is there);
    a class of another loaded module, or one beside another base, that is an `Enum`, a `NamedTuple`, defined in a function or a class, named in a `case C(...):`, or that has a class or a
    decorator other than the usual ones (`@property`, `@staticmethod`, `@classmethod`, `@abstractmethod`) in its body;
  - a method claimed `@noalloc`, one of a type that dynamic code has no form for, or, in a class below a dataclass, the `__repr__` that
    `@dataclass` wrote for that; and another default value for a parameter: the program gives its own where a call leaves the argument out;
  - an `__init__` that does not call `super().__init__()` where the program's class has one, and what the class above has before that call.

  A `__len__` or `__bool__` that the program's class has not is not asked by the program's `if x:`. A program that loads modules calls the methods of its exported classes as those of a
  class with subclasses, which is slower than a direct call. On the VM its dicts with typed values (`dict[str, int]`) are those of dynamic code, about half as fast.
- **What a loaded module is**: dynamic code, in python mode whatever the project file says (`# snakehead: mode=snakehead` in it is a warning that it says nothing yet). Its hints are not read, as CPython does not either, so an argument
  of another type than a hint says is no error of the call; the functions of the program that it calls check theirs.
- **The standard library** is there for it, `open()` too. What the program imports itself it shares, so that a `datetime.date` of the program's is one to the loaded
  module; the rest is a part of the program that is loaded when a module first asks for it, about 2.5 MB. (`typing`, `dataclasses`, `enum`, `collections`, `functools`,
  `itertools`, `math`, `time`, `sys` and the like are copies in the module's own image.)
  - `bz2`, `lzma`, `zlib`, `gzip`, `compression.zstd` and `sqlite3` need a C library: only a program that imports one of them gives it.
  - `threading`, `queue`, `concurrent.futures`, `asyncio`, `array` and `types` are not there yet, nor what Snakehead has not: an error of `build --lib --vm`, or a
    `ModuleNotFoundError`.
  - A program refuses modules by name in its project file: `modules = ["api"]` in `[exports]` and `refuse = ["subprocess", "os"]` in `[load]`. An import of one, or of what is below it, is an
    `ImportError` that says so. Each is refused by its own name alone (`shutil` still opens files), so this keeps a module honest and is no sandbox. `snakehead.ffi`
    is always refused.
  - Not yet: `gc.collect()` gives 0; a slice of an object whose class is the program's or the library's (`element[1:]` of `xml.etree`'s), which is a `TypeError`;
    `pickle` of a `datetime.date` where a program compiled to C++ imports `datetime`.
- **`from M import *`** gives the names that the module itself reads. One that would give a built-in it reads, or a name that it has bound before, another value
  (`from os import *` and `open`) is an `ImportError`. Another module does not find such a name in it.
- **What it may import** of the program: the modules that `modules` in `[exports]` names, with their public names. Another
  module of the program is an `ImportError` that says so.
- **What it gives to the program's functions** is what CPython takes there: a list, a tuple, a set, a `range`, a generator or an object of its own with `__iter__` for an
  `Iterable[T]` or an `Iterator[T]`, whose items are converted one by one as they are asked for. A `dict[str, int]` is one object on both sides, whoever made it: each finds what the
  other puts in. What typed code holds so takes no key and no value of another type than its hint says, a `TypeError`.
- **A list is one object on both sides in dynamic code**, the module that loads others among it: whoever made it, and wherever it was put (`d[k] = xs`, `app.rows = xs`), each finds
  what the other changes. For that a hint of dynamic code that says the items of a list (`dict[int, list[str]]`) counts as none where a loaded module may get at the list, as in CPython
  ([no-hints.md](no-hints.md), "Hints that say nothing"). In a typed module that hint binds: a list that the module gives there is converted, what the program keeps
  is a list of its own, and a later change of the module's list is a `TypeError` that says so. One written where it is put into such a dict (`d[k] = [x]`,
  `d.setdefault(k, []).append(x)`) has no other holder, and both sides go on with it.
- **It may set the variables of the modules it imports** (`api.LIMIT = 5`), and the program's own code finds the new value. A value of another type than
  the variable's is a `TypeError`. What the program declares `Final` keeps its value, and so does a variable whose type cannot be written in its module without
  a hint: setting it is an `AttributeError` that says so. For this a name of an exported module that the program itself never sets is a variable and no
  constant, which is a little slower to read; where the program cannot be compiled so (a `case api.RED:`), such names stay constants, which cannot be set.
- **It is checked before it runs**: its instructions against the types of their operands, its tables, its version. A
  damaged file, one made by another version, or one that is not what `build --lib --vm` writes, is an `ImportError` naming the file and what is wrong; it
  never reads or writes memory that is not its. That is no sandbox: a module that is loaded calls whatever the program exports, may
  run without end, and may take all the memory there is.
- **In a program compiled to C++** the loaded module works on the program's own objects: a list, a dict or an object that goes over is the
  same one on both sides. Hot functions of the module are compiled to machine code as they run, on x86-64 Linux and on arm64 Linux and macOS (`SNAKEHEAD_VM_JIT=off`: not). The executable
  grows by the VM, about 3 MB, and by the standard library's 2.5; a program that loads nothing has none of it. The first build with a
  version of Snakehead compiles the library, which takes a minute. Not yet, each an error that says so:
  - with `import threading`; with `int = 32` (or `native` where that is 32); with `gc = "mini"`; as C++ modules (`cxx-modules = true`); built by MSVC or for the web;
  - what dynamic code in C++ cannot take of an exported module: a coroutine, a type it has no form for. The error names it.
- **What it may put in the program's containers.** What the hint says, or, without a hint, what the program itself puts there: another value is a `TypeError`, where CPython takes it.
  - A module in python mode (`# snakehead: mode=python` at its top, or `mode` in an `[[overrides]]` of the project file: [options.md](options.md)) takes anything, as in CPython: its lists, dicts
    and sets, and its parameters, fields and variables too, whatever their hints say.
- **With `int = 64`** a loaded module's ints have 64 bits too, and wrap as the program's do; the same `.shbc` works in either program. An int literal past them is a `ValueError` when it is
  read, a `u64` above `2**63 - 1` an `OverflowError`. `decimal`, `ipaddress` and `statistics`, which need ints of any size, are not there for it, and the VM only interprets.
- **A function of the module where the program's typed code takes a `Callable`**, a method, a class or a built-in (`len`, `seen.append`) is called with its arguments, and its result is
  converted, a `TypeError` where it is of another type. Read back, it is the module's own function again. In a program compiled to C++ a function of the program's that a
  `Callable` variable holds is another object than the one its module gives (`api.hooks.on is api.default`).
- **A generic function** (`def first[T](xs: list[T]) -> T`) takes values of any type. Not yet: one whose body compares values of its `T`, one with a bound or a constraint, and a
  generic class.
- A loaded module cannot have the name of the program's first file on the VM. A board's firmware loads none.

## Tests

`snakehead test app.py` runs the program's tests; with `--native` what they test is the release build's compiled C++
([design/test-native.md](design/test-native.md)). The test files are Python that CPython and pytest run too:

```python
# tests/test_shop.py
import shop
from shop import _find


def test_total():
    cart = shop.Cart()
    cart.add(shop.Item("a", 3))
    assert cart.total() == 6


def test_no_such_item():
    try:
        _find([], "b")
    except shop.ShopError as e:
        assert e.code == 4
    else:
        raise AssertionError("did not raise")
```

```bash
snakehead test app.py                             # all on the register VM: the fast one, while writing
snakehead test --native app.py                    # the tests on the VM, the program compiled with --release
snakehead test --native app.py tests/test_shop.py # a file, or a directory
```

```
tests/test_shop.py
ok       test_total
FAILED   test_no_such_item
Traceback (most recent call last):
  ...
refused  test_first: module 'shop' has no attribute 'first' that a loaded module can use: it is generic (Snakehead)
1 passed, 1 failed, 1 refused
```

- **The program** is named by its first file, because functions without hints get their types from their callers: what the main
  guard calls is part of the program, and is not run. A module that the tests alone import is added.
- **The tests** are those that pytest collects, in its order: the functions `test*` in the files `test_*.py` and `*_test.py` beside the program and in all
  directories below, but for hidden ones, `build`, `dist`, `node_modules`, `venv` and a virtual environment. `__test__ = False` leaves a file, a class or a function out. A module
  beside a test file that it imports is compiled with it. The exit status is pytest's: 0 if every test passed, 1 if one failed or was refused, 2 if a
  file raised when it was imported, does not parse or has a test with a `yield`, 4 if what is named is not there or the text of `-k` is no expression, 5 if there is no test.
- **One process** imports all the files and then runs all their tests, as pytest does: a test sees what those before it did to the program. If a file raises when it is
  imported, no test runs, but with `continue-on-collection-errors = true` in `[test]` of the project file those of the other files do. `each-file = true` there gives each file
  a process of its own, for tests that must not depend on another file. If a test ends the process, the run says which one and fails.
- **An exception that is expected** is written with `try`, `except` and `else`, as above, or with `pytest.raises`. A failed `assert` of a comparison says its values and where they differ, as
  `assert [1, 2] == [1, 3]` and `At index 1 diff: 2 != 3`, after the test's own message, which is a `str`.
- **`import pytest`** gives a module of Snakehead's own with pytest's core ([design/test-pytest.md](design/test-pytest.md)); CPython finds the real one for the same file:
  - `pytest.raises(E, match=...)`, also with a tuple and as `raises(E, f, *args)`; `pytest.approx` of numbers and of lists, tuples and dicts of them;
  - `pytest.mark.parametrize`, stacked, with `ids=` and `pytest.param`, and with pytest's names (`test_x[1-a]`); `mark.skip`, `skipif`, `xfail`, marks of your own; `skip()`, `fail()`, `xfail()`;
  - classes `Test*`, `setup_module`, `setup_class`, `setup_method`, `setup_function` and their teardowns, `pytestmark`.
  - `pytest.fixture` of function, class, module and session scope, with `yield`, `autouse=`, `name=`, fixtures that take fixtures and override one another, and `mark.usefixtures`;
    those of each `conftest.py` above a test file, up to the program's directory, and the fixtures that a test file imports; `capsys` and `tmp_path`. They are set up and torn down in pytest's order.
  What pytest has and this has not is refused by name: `params=`, `scope="package"`, `request`, `monkeypatch` and the other fixtures of pytest and of plugins, and a `conftest.py` with a hook (`pytest_*`), `pytest_plugins` or `collect_ignore`. The first test file that has `import pytest` builds the program for the tests again with `--native`, once.
- **`-k EXPR`** runs the tests whose names match (`-k "cart and not slow"`), `-x` stops at the first failure, and `tests/test_shop.py::TestCart::test_add` names one. What is
  named runs in the order given, each test once.
- **A class's attribute** that a test sets (`shop.Cart.rate = 5`) is a variable for the program in the build for the tests. The class must be named there, and the attribute be its own.
- **After a change of a test** no C++ is compiled: the next run starts in less than a second. A change of the program compiles its C++ again and links it with the
  VM, which takes most of a minute with `--release`; `--native --profile dev` is faster to build, and tests the dev build's C++. The first build compiles the VM too.
- **`refused`** is a test that did something CPython does and Snakehead does not, with the first such thing; it is neither passed nor failed, also where
  the test caught the exception. The exit status is 1. A refused test
  may end early, and what it would have set for the tests after it is not set then: a failure in the same file says `after a refused test`. These are refused:
  - what is no test yet: `async def`, a class
    of unittest's, and `from ... import *`. pytest's settings (`pytest.ini`, `pyproject.toml`) are not read, which a run that finds one says;
  - a test file that does not compile as a loaded module: it has the standard modules that a loaded module has ("Modules loaded while a program runs"), such as `re`, `json`, `os` and `pathlib`, but not `unittest`;
  - a generic class, and a generic function that compares values of its type parameter or has a bound for it;
  - an argument of another type than a hint says, which CPython does not look at;
  - a list of the test's that a typed function changes: it would change a copy. Give it as `list(...)` where the change does not matter;
  - reading a list of the test's that typed code keeps (`node.names = mine`) after typed code has changed its copy: read `node.names`. The same for a
    list that typed code keeps in two places and changes in one. `is` and `id()` know the list and its copy as one;
  - `is` between two tuples, and with `--native` between two objects of a frozen dataclass or a `NamedTuple` that the program holds by value: compare them with `==`;
  - what CPython's objects, classes, functions and modules have and Snakehead's do not (`setattr()` of a new name, `obj.__dict__["x"] = 1`, `f.calls = 0` of a function,
    `vars(module)`), also where `hasattr()` asks for it. A name with two underscores at each end that is not there is refused whatever it is;
  - setting a new attribute of a class, or a base's through a class derived from it, and a property read from the class;
  - an int that a float cannot hold exactly, given where a hint says `float`;
  - **replacing something of the program** (monkeypatching): its functions, classes, methods, an attribute that the class does not have, and with `--native`
    its variables too. The compiled code calls and reads them directly and would not see it. Let the program take what a test
    replaces as an argument, or set a variable by a function of its own.
- **A number has the type that the program's hint says**, as in all typed code: this is the one way in which a test's verdict may be another than pytest's without the word `refused`.
  With `def twice(x: float) -> float: return x * 2`, `app.twice(2) == 4` holds everywhere, but `repr(app.twice(2))` is `4.0` here and `4` in CPython, where the int stays an int. A
  bool given for an `int` is `1` or `0` from then on. Compare numbers with `==`, not by their text or with `is`.
- **Private names** (`shop._find`) are kept where a test file mentions them. The first mention of one compiles its module again.
- **The build that is tested is not the one that is shipped.** With `--native` it has the same optimiser and options, and these differences:
  - every public function and class is kept, and each private one that a test mentions, where the shipped program leaves out what nothing calls;
  - an ordinary class that the shipped program may hold by value (`snakehead check --report=values`) is held by reference;
  - the VM and the tables that it finds names by are in it;
  - the program's first file is the module `app`, not `__main__`, as under pytest.
- A function or a method that nothing in the program calls needs hints, or the build ends with an error that names all of them.
- Not yet: a program with a host or `threading`, `int = 64`, `32` or `native`; with `--native` what
  "Modules loaded while a program runs" does not have either (MSVC, WebAssembly, `gc = "mini"`).
