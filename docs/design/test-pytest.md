# pytest's core in `snakehead test`

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (the order below). What `snakehead test` does already is in [usage.md](../usage.md), "Tests", and [test-native.md](test-native.md).

One test file runs three ways: by pytest on CPython, on the register VM, and against the compiled C++. It writes `import pytest`. CPython finds pytest; `snakehead test` gives a module of its own of
that name, plain Python compiled like a test file and run on the VM, so the program's C++ does not change by it. None of pytest's code is in it.

## What is there

- **`raises`** `(E or a tuple, match=)`, with `.value`, `.type` and `.match()`, and `raises(E, f, *args)`. `match` is `re.search`.
- **`approx`** `(x, rel=, abs=)` for numbers, and lists, tuples and dicts of them, with pytest's rule for nan, infinities and the tolerances that are not given.
- **`mark.parametrize`**, stacked, with `ids=` and `param(..., id=, marks=)`. A test's name is pytest's: `test_x[1-a]`.
- **`mark.skip`, `skipif`, `xfail(raises=, strict=)`**; `skip()`, `fail()` and `xfail()`.
- **`fixture`**: function scope, module and session scope, `yield`, `autouse`, fixtures that take fixtures; `tmp_path` and `capsys`. Those of a `conftest.py` too, which is read for its fixtures.
- **Classes `Test*`**, a new object for each test, and the functions around tests: `setup_method`, `setup_function`, `setup_module`, and their teardowns.
- **`-k EXPR`** (`and`, `or`, `not`, brackets), **`-x`**, and `file.py::test` as an argument.
- **Exit codes** as pytest's: 0, 1, 2 where a file raised when it was imported, 5 for no tests.

**Refused by name**: `request`, `monkeypatch`, fixtures' `params=` and package scope, a `pytest_*` hook, plugins, `importorskip`, `warns`, doctests. A name of pytest's that is not there is a refusal that is
noted, never an `AttributeError` that a test can catch. The first to come after this is `monkeypatch` (`setattr`, `setenv`), which real suites use most.

## The message of an assert

`Tests.rewrite` keeps the value of each side of a test file's comparison in a variable, so that the message is `assert 3 == 4`, then the first index, key or character that differs, after the test's own
message. Each side is evaluated once and in order, the message only where the assert fails, as in CPython. pytest's wording is not promised. Asserts with `and`, `or`, `is`, a chain of comparisons or
an `isinstance()`, and those in a class's body, are left as they are.

## How

- **Fixtures** are set up as pytest does it: the autouse ones (the outermost holder first, a module's in the order of its names, the functions around tests among them), then `usefixtures`, then the test's parameters,
  each with those that it takes, depth first; and then by their scopes, the widest first. A scope's values are kept where it is, and torn down when it is left, the last set up first.
- **A fixture's parameters** cannot be asked of a function of dynamic code: `Tests.rewrite` writes them into the test file's module, as a decorator above the fixture's.
  What a module has is found by the names that its top binds (`Tests.read`).
- **A `conftest.py`** is a module like a test file, under a name of its own (`conftest`, then `_snk_conftest2`, ...). One that pytest reads before it collects (in the directories of what is asked
  for and above) stops the run with status 4 where it raises; another one is an error of the files below it.
- **`capsys`** puts streams of its own in `sys.stdout` and `sys.stderr`, which the compiled code's `print` takes too, so the runtime needs no hook. **`tmp_path`** is a new directory in `build/test/tmp`, cleared before a run.
- **The module** is `stdlib/snakehead_test/pytest.py`, dynamic code that is compiled as a test file is. The runner is in it too: the module that is compiled with the program (`Driver.Tests.runner`) only
  loads it and gives it what a loaded module cannot have: the import of a file, the traceback, what was refused, `re.search`.
- **What the compiler reads from a test file** (`Tests.read`): its tests and their parameters, its classes with their bases, the functions around tests, in pytest's order. The values of the marks are known
  when the file has run, so the names of parametrized tests are made there.
- **A mark on a method or a class** becomes a call after the class (`Tests.rewrite`): dynamic code has no decorators of methods.
- **A class's attribute that a test sets** is assigned in a function that nothing calls, added to the program's module (`Tests.with_sets`), so that the compiler holds it as a variable.
- **An Enum of the program** is known to dynamic code where that imports it, so the runner does.

## What needs work below the module

1. **`match=`** needs `re`, which a loaded module cannot import. The runner has it as soon as one test file has `import pytest`. That first mention builds the runner again, and the output says why; later
   changes of a test do not.
(`capsys` and `tmp_path` needed nothing below it: see above.)

## How it is proved

`tests/pytested/` is run by the real pytest, on the VM and against the C++ (`tests/pytested_test.py`): the same names, order and outcomes, which are in `outcomes.txt` for a machine without pytest. Each claim has its negation beside it, a test that must fail. A test may be refused, never
judged wrongly.

## Order

1. (Built.) Classes, the functions around tests, `parametrize`, marks, `raises`, `approx`, `-k`; static and class methods called on the class (`app.Shop.open()`), and an attribute of a class set by a test.
(From here on in 0.5: decided, 2026-12-26.)

2. (Built.) Fixtures, `conftest.py`, `capsys`, `tmp_path`.
3. (Built.) The message of an assert.
