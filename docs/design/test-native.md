# Tests against the release build

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built, the first step** (2026-12-26): `snakehead test` and `snakehead test --native` for functions `test_*`. What it does is in
[usage.md](../usage.md), "Tests"; this page says how, and what is left.

The tests run on the register VM, and what they call is the program's C++ as `--release` compiles it: a changed test needs no C++ build, and what is tested is
the optimised code. It is built of what loading modules has already ([loading.md](loading.md), [vm-in-programs.md](vm-in-programs.md)): a test file is a loaded module, dynamic code
compiled alone, and the program is a compiled one that holds the VM.

## How

- **The runner** (`compiler/ocaml/src/driver/tests.ml`) is one more module, written by the compiler and in no file: it imports the program's modules, loads each
  test file with `importlib.import_module` and calls its tests, whose names the compiler has read from the file. Without `--native` the same runner is compiled to bytecode.
- **What the VM may call** is what `build(register=True)` exports: the public names of all the program's modules. The type of a function without hints comes from its
  callers, so the program's first file is always in it, and its main guard becomes a function that the runner has a call of and never makes.
- **A private name** that a test file has, as a name of an import, an attribute or a text, is taken as a public one (`Context.kept_for_tests`). One that none has is exported with the
  reason why it cannot be used. The names are those of all the test files that are found, whichever are run, so that the build stays the same.
- **A refusal is recorded where it is raised** (`snakehead::loading::note_refused`), and the runner asks for it after each test (`importlib._refused`). A test that catches the
  exception, or asks `hasattr()`, would else pass or fail for a reason that CPython does not have. What notes one: a name or a value that cannot cross, an operation that dynamic code
  does not have yet, a list that typed code would change in a copy, a value of another type than a hint says, and setting what is in a fixed place.
  A class with `__slots__` refuses a new attribute under CPython too, and is reported as refused all the same.
- **What the compiler finds in a test file that would not run** is reported as refused, never left out: `Tests.function_kind` and `Tests.read`.

## Why a build of its own

The shipped program leaves out what nothing calls and holds some classes by value, which it may do only as it sees every use of them. Tests are uses that it does not see.
So the build for the tests is another one, in `build/test/`, and the command's last lines say so. The generated C++ of every other build is as before.

## What is left

In this order, none of it in the first step:

1. Typed dicts without `--native`, on the VM ([typed-tables.md](typed-tables.md); with `--native` they are built).
2. Generic functions and classes, callable for the types that the build holds.
3. More of the standard library in a loaded module, then pytest's `raises`, `parametrize` and fixtures.
4. Replacing a function or a variable of the program in a build for tests, where every call would go through a table.
