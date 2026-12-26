# pytest's core in `snakehead test`

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: steps 1 and 2 of the order below are built** (2026-12-26); step 3 is to be built in 0.4. What `snakehead test` does already is in [usage.md](../usage.md), "Tests", and [test-native.md](test-native.md).

One test file runs three ways: by pytest on CPython, on the register VM, and against the compiled C++. It writes `import pytest`. CPython finds pytest; `snakehead test` gives a module of its own of
that name, plain Python compiled like a test file and run on the VM, so the program's C++ does not change by it. None of pytest's code is in it.

## What is there

- **`raises`** `(E or a tuple, match=)`, with `.value`, `.type` and `.match()`, and `raises(E, f, *args)`. `match` is `re.search`.
- **`approx`** `(x, rel=, abs=)` for numbers, and lists, tuples and dicts of them, with pytest's rule for nan, infinities and the tolerances that are not given.
- **`mark.parametrize`**, stacked, with `ids=` and `param(..., id=, marks=)`. A test's name is pytest's: `test_x[1-a]`.
- **`mark.skip`, `skipif`, `xfail(raises=, strict=)`**; `skip()`, `fail()` and `xfail()`.
- **`fixture`**: function, class, module and session scope, `yield`, `autouse`, fixtures that take fixtures; `tmp_path` and `capsys`. Those of a `conftest.py` too, which is read for its fixtures. `mark.usefixtures`.
- **Classes `Test*`**, a new object for each test, and the functions around tests: `setup_method`, `setup_function`, `setup_module`, and their teardowns.
- **`-k EXPR`** (`and`, `or`, `not`, brackets), **`-x`**, and `file.py::test` as an argument.
- **Exit codes** as pytest's: 0, 1, 2 where a file raised when it was imported, 5 for no tests.

**Refused by name**: `request` and with it `params=`, `monkeypatch`, a `pytest_*` hook, plugins, `importorskip`, `warns`, doctests. A name of pytest's that is not there is a refusal that is
noted, never an `AttributeError` that a test can catch. The first to come after this is `monkeypatch` (`setattr`, `setenv`), which real suites use most.

## The message of an assert

Test files are compiled with an option that keeps the value of each side: `assert 3 == 4`, then the first index, key or character that differs. pytest's wording is not promised.

## How

- **The module** is `stdlib/snakehead_test/pytest.py`, dynamic code that is compiled as a test file is. The runner is in it too: the module that is compiled with the program (`Driver.Tests.runner`) only
  loads it and gives it what a loaded module cannot have: the import of a file, the traceback, what was refused, `re.search`.
- **What the compiler reads from a test file** (`Tests.read`): its tests and their parameters, its classes with their bases, the functions around tests, in pytest's order. The values of the marks are known
  when the file has run, so the names of parametrized tests are made there.
- **A fixture's function** gets a second decorator from the compiler (`Tests.rewrite`), with what the VM cannot ask a function: the names that it takes, whether it is a generator,
  and why it cannot be a fixture here. A method that is one becomes a call after its class, as a mark does. A test that calls such a method, which pytest does not allow, is found by
  the compiler and refused.
- **The functions around tests are fixtures too**, as pytest has them: `setup_module`, `setup_class` and their like are set up for every test that they are around, in one order with the other
  fixtures. So `setup_method` of a class is called on the object of a class in it as well, which has none or one of its own, as under pytest.
- **A `conftest.py`** is compiled as a test file is, under a name of its own for each directory, and imported when pytest would import it: those of what is asked for before all, the others
  before the first file below them. One that raises then ends the run with status 4, or is an error of those files.
- **A mark on a method or a class** becomes a call after the class (`Tests.rewrite`): dynamic code has no decorators of methods.
- **A class's attribute that a test sets** is assigned in a function that nothing calls, added to the program's module (`Tests.with_sets`), so that the compiler holds it as a variable.
- **An Enum of the program** is known to dynamic code where that imports it, so the runner does.

## What needs work below the module

1. **`match=`** needs `re`, which a loaded module cannot import. The runner has it as soon as one test file has `import pytest`. That first mention builds the runner again, and the output says why; later
   changes of a test do not.
2. **`capsys`** (built): the runtime keeps the output of the VM and of the C++ alike (`detail::capture`, text.cpp). It stands as a host's sink does, so that a print costs nothing more where
   no test uses it. What a log writes is not known to be what capsys sees under pytest, whose own handlers are there: the build for tests that take capsys has a call in `logging` that notes it
   (`Tests.with_aside`), and capsys is refused then. A report of the runtime's (an exception that nobody can be told of) is noted too.
3. **`tmp_path`** (built) is a `pathlib.Path` of the program's side, whose methods a loaded module calls. The runner has `pathlib` where a test takes it.

## How it is proved

`tests/pytested/` is run by the real pytest, on the VM and against the C++ (`tests/pytested_test.py`): the same names, order and outcomes, which are in `outcomes.txt` for a machine without pytest. Each claim has its negation beside it, a test that must fail. A test may be refused, never
judged wrongly.

The order in which fixtures are set up and left was compared with pytest's on 700 made-up suites (fixtures of all scopes in three `conftest.py`, two or three files and classes in classes, that take
and replace one another, raise, skip or yield twice): every event and every outcome was the same, or the file was refused.

## Order

1. (Built.) Classes, the functions around tests, `parametrize`, marks, `raises`, `approx`, `-k`; static and class methods called on the class (`app.Shop.open()`), and an attribute of a class set by a test.
2. (Built.) Fixtures, `conftest.py`, `capsys`, `tmp_path`, `usefixtures`.
3. The message of an assert.
