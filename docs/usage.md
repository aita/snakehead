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
| `--separate-methods` | a faster build where a release has no link-time optimisation (GCC, clang without lld): methods are not inlined into other modules |
| `--cpu NAME` | uses a processor's instructions (`native`: this one's; the program may not run elsewhere) |
| `--pgo` | builds, runs the program once and builds it again by what that run did (`build` alone; [below](#a-build-by-a-profile-of-the-program)) |
| `--dynamic`, `--pedantic` | [dynamic code](no-hints.md#dynamic-code); [stricter errors](options.md#--pedantic) |

A second `build` compiles only what changed.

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
- clang only, with `llvm-profdata` and clang's profiling library beside it: on Debian and Ubuntu the packages `llvm` and
  `libclang-rt-<version>-dev`.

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
  `TypeError` where it is of another type. On the VM typed code cannot give one to a function that calls it itself, such as `sort(key=...)` or `map()`.
- **An iterator given to the program's typed code** on the VM has to yield what the hint says: `Iterator[int]` takes a generator of the program's own, and
  one written in dynamic code, whose values can be of any type, is a `TypeError` (give a `list[int]`, whose items are converted).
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
  imported, no test runs, but with `--continue-on-collection-errors` those of the other files do. `--each-file` gives each file
  a process of its own, for tests that must not depend on another file. If a test ends the process, the run says which one and fails.
- **An exception that is expected** is written with `try`, `except` and `else`, as above, or with `pytest.raises`. `assert`'s message is a `str`.
- **`import pytest`** gives a module of Snakehead's own with pytest's core ([design/test-pytest.md](design/test-pytest.md)); CPython finds the real one for the same file:
  - `pytest.raises(E, match=...)`, also with a tuple and as `raises(E, f, *args)`; `pytest.approx` of numbers and of lists, tuples and dicts of them;
  - `pytest.mark.parametrize`, stacked, with `ids=` and `pytest.param`, and with pytest's names (`test_x[1-a]`); `mark.skip`, `skipif`, `xfail`, marks of your own; `skip()`, `fail()`, `xfail()`;
  - classes `Test*`, `setup_module`, `setup_class`, `setup_method`, `setup_function` and their teardowns, `pytestmark`.
  There are no fixtures yet. What pytest has and this has not is refused by name. The first test file that has `import pytest` builds the program for the tests again with `--native`, once.
- **`-k EXPR`** runs the tests whose names match (`-k "cart and not slow"`), `-x` stops at the first failure, and `tests/test_shop.py::TestCart::test_add` names one. What is
  named runs in the order given, each test once.
- **A class's attribute** that a test sets (`shop.Cart.rate = 5`) is a variable for the program in the build for the tests. The class must be named there, and the attribute be its own.
- **After a change of a test** no C++ is compiled: the next run starts in less than a second. A change of the program compiles its C++ again and links it with the
  VM, which takes most of a minute with `--release`; `--native --dev` is faster to build, and tests the dev build's C++. The first build compiles the VM too.
- **`refused`** is a test that did something CPython does and Snakehead does not, with the first such thing; it is neither passed nor failed, also where
  the test caught the exception. The exit status is 1. A refused test
  may end early, and what it would have set for the tests after it is not set then: a failure in the same file says `after a refused test`. These are refused:
  - what is no test yet: a function with parameters that no `parametrize` gives (there are no fixtures), `async def`, a class
    of unittest's, and `from ... import *`. `conftest.py` and pytest's settings (`pytest.ini`, `pyproject.toml`) are not read, which a run that finds one says;
  - a test file that does not compile as a loaded module: it has the few standard modules listed above, so no `unittest`, `json`, `os` or `re`;
  - a generic function or class; without `--native`, a dict with a hint of its types (`dict[str, int]`) that a test reads or gives;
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
  - an ordinary class that the shipped program may hold by value (`snakehead check --values`) is held by reference;
  - the VM and the tables that it finds names by are in it;
  - the program's first file is the module `app`, not `__main__`, as under pytest.
- A function or a method that nothing in the program calls needs hints, or the build ends with an error that names all of them.
- Not yet: a program with a host or `threading`, `--int 64`, `32` or `native`; with `--native` what
  "Modules loaded while a program runs" does not have either (MSVC, WebAssembly, `--gc mini`).
