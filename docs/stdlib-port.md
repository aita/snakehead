# Porting a module of CPython's Lib

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

How a standard module that is Python in CPython 3.14 and needs no operating system is brought to
Snakehead, what has been done, what comes next, and the traps met. What each module supports is the
table of [stdlib.md](stdlib.md); what dynamic code is, SPEC.md 3.2 and
[microcontroller.md](design/microcontroller.md) 9.8.

## Two tiers

- **Typed**: written for Snakehead, passing `mypy --strict`, for what must be fast: most of `stdlib/`,
  for example `fnmatch`, `html`, `fractions`, and `json`'s scanner and encoder of plain values (`json/_scan.py`, `json/_encode.py`).
- **Dynamic**: CPython's own file with `# snakehead: dynamic` and typeshed's types on the public
  signatures (`Any` where typeshed has a type parameter). `graphlib`, `copy`, `shlex`, `difflib`, `tomllib`, `argparse`,
  `calendar`, `pprint`, `logging`, `hmac`, and the rest of `json` (hooks, `cls=`, `default=`).

A module may have both, as `json` does: the typed part answers for the common case, and gives up
(`_Other`) to CPython's code for the rest.

## What comes next (0.4)

0.3 takes no more modules or ports after `argparse` and the typed `fractions`. What is left:

- **The compiler's gaps the ports met** (each is worked around or documented where it matters):
  - typed code reading a dynamic object: its attributes are a compile error, and `vars()` of it gives
    nothing where `setattr` made the attributes (wrong, not refused): `argparse`'s `Namespace`;
  - a union of two tuple types;
    `math.floor`, `ceil`, `trunc` of an object in typed code; `pow()` of three arguments of a class;
  - a class and its instances in one union (`type[D] | D`): `csv`'s dialects are instances;
  - a class method of a typed class from dynamic code (`Fraction.from_float`);
  - a dynamic override must repeat a typed method's signature (`HTMLParser.handle_starttag`);
  - dynamic code's `delattr()`, two base classes;
  - `from module import Type` of `collections.abc.Iterable` in a program; a tuple from dynamic code
    where a union of tuple types is taken.
- **Not written**: `csv`'s `QUOTE_NONNUMERIC` reading, `configparser`'s converters, `logging` over
  Snakehead's own logging library.

## Not ported, and why

Of the modules that need neither `re` nor files:

| Module | Why not |
|---|---|
| `cmath` | there is no complex type |
| `numbers` | it is abstract classes to register against, which the type system does not take |
| `secrets` | left out on purpose: it promises a cryptographic random source |
| `ipaddress`'s networks and interfaces | objects ordered and compared across classes, reflected operators (the addresses are ported) |
| `reprlib` | it dispatches on the name of a value's type |

Of `posixpath` a program without files has only the functions that read the string, and of `gzip`, `bz2`,
`lzma` and `compression.zstd` what is of bytes alone (`stdlib/nofiles/`).

The modules that CPython writes over a C library (`zlib`, `sqlite3`, `hashlib`, `bz2`, `lzma`,
`compression.zstd`) are no ports: they use that library here too ([native-libs.md](design/native-libs.md)).

`binascii` takes bytes only for now: the parameter that takes a str or a bytearray too (a union, as in `base64`) is not
yet written there.

What else holds back tests of CPython's in the modules here: objects of generic classes of typed code
(`OrderedDict`, `defaultdict`) as Anys, and classes derived from built-in types.

## Adding a module

1. Copy CPython 3.14's file to `stdlib/`. First lines: the SPDX line (`MIT AND PSF-2.0`), then
   `# snakehead: dynamic`. The docstring keeps CPython's text, then says what differs
   ("Snakehead: ..."), where it comes from, the copyright, `LICENSE-CPYTHON`, and "Changes: ...".
2. Name the file and its changes in `runtime/THIRD-PARTY-NOTICES.txt`, and run
   `python tools/notices.py`, which writes its two copies
   (`cpython-compat/snakehead/THIRD-PARTY-NOTICES.txt` and `runtime/src/notices.cpp`).
3. Compile it (`snakehead run FILE`) and change the forms below. Prefer a fix in the compiler
   or the runtime where other library code would need it too, and then in both engines.
4. Add a `Suite` to `tests/cpython_lib_test.py`. It makes one program of each test method. A test
   that does not pass is named there with its reason, and a named one that passes is an error.
   The programs it makes are left in `build/cpython_lib`.
5. Write `tests/cases/std_<module>.py`: typed code that calls it, since CPython's tests run as
   dynamic code and never cross the typed border. Its goldens: `tests/golden_test.py --update`.
6. Run, besides those: `corpus_test`, `vm_test` and `vm_test --corpus`, `mypy_test`,
   `infer_roundtrip_test` (a hint only a dynamic module's `Any` explains is a known gap,
   `INTO_DYNAMIC`), `dynamic_tables_test`, and `spdx_test` after `git add`.
7. Run `python tools/private_names.py`: it lists the private methods and fields that CPython's classes have not, so that a program's of the same name is another member. In a dynamic module such a name is spelled `_snk_x`.
8. Add its row to the table in stdlib.md: the tests that pass, what differs, what is left out.

## Forms of CPython's code that need a change

- `namedtuple()` whose names are not written in the call: a small class, which is then no tuple.
- `__class_getitem__`: left out. (`__slots__` may stay: dynamic code has it as a class attribute and does not check it.)
- A class deriving from `dict` or `list`, from two classes, or a metaclass.
- A module as a value, `sys.modules`, `__getattr__` of a module, imports inside a function that
  only avoid a cycle.
- A lambda or nested function in a comprehension that reads the comprehension's variable.
- `_x = some_function` tables of defaults (`def f(x, _len=len)`): direct names.
- Operators made by a function (`fractions._operator_fallbacks`): written out.
- `copyreg`, pickling, weak references, `locale`: left out.

## Traps

- **Two engines.** An operation of dynamic code is written twice, `runtime/vm/dynamic.inc` and
  `runtime/src/dynamic.cpp`. Compare each case on CPython, the VM and the C++ path.
- **The border.** Dynamic code holds a typed list by reference, and a value that its hint does not take is a
  TypeError; a list of dynamic code given to typed code becomes a new one, and a list in a typed
  dict or given to a callback refuses every change ([differences.md](differences.md)).
  Test a typed class passed to the module.
- **Typed classes get tables.** Importing one dynamic module gives every plain class of the program
  a C++ table: a type the conversions do not know must give no function, not C++ that fails.
- **CPython's C twin.** `json`, `copy` and others have tests, error texts and positions that follow
  the C code, not the Python file ported here. The oracle is what CPython prints.
- **Text past its end.** `pattern.match(s, end + 1).end()` stops at the end of `s`; an index computed
  by hand does not. `"" in "abc"` is true.
- **Recursion.** Every function call counts towards the limit: one call a level lets `json.loads`
  nest as deep as CPython's.
- **Long displays.** A VM function has 256 registers; displays of more than 64 items are filled in
  item by item.
- **In-class functions** of the runtime's headers are written `inline` (the module form;
  `runtime_test` checks it), and the runtime also builds with `SNAKEHEAD_BIGINT=0`.

## How a module is built

Which parts of CPython's standard library Snakehead supports is decided. A
supported module is Snakehead source shipped with the compiler in `stdlib/` (`Stdmods`):

- **Found as the program's own modules are.** `stdlib/` is the last directory of the search
  path (after the program's directory, `paths` in `[build]` of snakehead.toml and `SNAKEHEADPATH`), found upward
  from the executable (or the current directory) as the runtime is, or given by
  `SNAKEHEAD_STDLIB`. A module of the program named like a standard module comes first, as it does
  for CPython (its script directory is first on `sys.path`). Its C++ is generated and compiled
  with the program's, only what the program reaches; the build cache keys it as any module's
  (its file is among the inputs, its directory among the search path's).
- **Typed for mypy --strict** (`tests/mypy_test.py` checks `stdlib/` as a package of its own:
  mypy refuses a top-level `abc`), and the same signatures as CPython's or narrower, never
  `Any`. They raise CPython's C code's exceptions and messages as any module may (Raising a
  built-in fault, below). A standard module may write one thing user code may not yet
  (`Stdmods.in_std_module`): `Iterable[T]` parameters, which are iterators: a call passes a
  list's, a tuple's or a str's iterator, as CPython's C code calls `iter()` on what it is given.
  A call of a standard module's function also passes an int (or a bool) where it takes a
  float, and a bool where it takes an int, converted (`math.sqrt(2)`, `math.floor(True)`,
  `math.nextafter(1, 2, steps=True)`), as CPython's C code converts it, and without a warning:
  CPython converts there too, so nothing differs. A user function's float parameter takes an
  int too since (mypy's promotion), but with a cpython-diff warning (CPython keeps the int,
  which prints as `2`, not `2.0`; `tests/warnings/std_float.py`). A list literal for an
  `Iterable[T]` parameter of ints or floats has each item converted as above
  (`math.fsum([1, 2.5])`, `math.fsum([True, 2])`, `math.dist([1, 2], [4, 6])`), a list of ints
  or bools (`math.fsum(ints)`) is passed as a copy of its items as floats, and a fixed tuple (a
  literal or a local: `math.dist((0.0, 1.0), p)`) as a list of its items, each converted. Still
  compile-time errors, where CPython iterates: a set or a frozenset for an `Iterable` parameter
  (`math.fsum({1.0, 2.0})`: a set's order is CPython's hash order, which compiled code does not
  reproduce), a dict, and a generator expression. Known gap: a standard function
  called through a value (`f = math.sqrt; f(2)`) converts its int with the warning a user
  function's gets, as the value no longer says where the function is from.
  **Overloads are tried in order** (as mypy does) and an int is accepted where a float is, so
  an overloaded standard function (`floor`, `ceil`, `trunc`, `log`) declares its
  int overload before the float one (`stdlib/math.py` says so where the first is): the other
  way round every int would take the float one.
- **Functions of the runtime's** (`Stdmods.externs`). A standard module declares a function
  whose body is C++ of the runtime's with `@cpp` (`from snakehead.pragma import cpp`, the decorator of
  host stubs) and a body of `...` (mypy's `empty-body` is disabled in such a module):

  ```python
  @cpp("snakehead::math::erf", raises=False, pure=True)
  def erf(x: float, /) -> float: ...
  ```

  Its signature is checked as any function's; a call of it is the C++ function's call itself,
  with the arguments in parameter order (a `Builtin Runtime` with the facts the decorator gives:
  `raises`, default True: whether it may raise; `pure`, default False, otherwise its calls keep their order among
  themselves, as the clocks' do), and the function as a value is a function whose body is that
  call. It is neither generic, a generator nor async, and takes no `*args`. A runtime function
  that can fault is inline (`SNAKEHEAD_INLINE`, in `runtime/include/snakehead/modules.hpp`), so
  the fault is reported at the caller's line as for a built-in; the others are in
  `runtime/src/math.cpp` and `modules.cpp`. Only a standard module may write `@cpp` on a
  function; user code meets C++ through host APIs.
- **`@contextmanager`** (C7, `Syntax.Ctxmgr`) is rewritten right after the module is
  parsed, before its imports are resolved: the decorated function (found by the module's own
  `from contextlib import contextmanager` or `import contextlib`) becomes its generator
  `_contextmanager_f` (with a number after it where the module spells that name already), with
  the same parameters and no defaults, annotated `Generator[Y, None, None]` for `Iterator[Y]`
  or `Generator[Y]`, placed first and at the decorator's place (the generator of a nested
  function is a closure the wrapper calls; warnings are keyed by place), and a function `f` of
  the same parameters that returns `_GeneratorContextManager[Y](_contextmanager_f(...))` (a
  method: `self._contextmanager_f(...)`), the class imported under a hidden name (`$...`) and
  `Generator` under its own. A `Generator[Y, S, R]` whose S or R is not None is a compile-time
  error naming it (typeshed takes any `Iterator[T]`; CPython sends None and drops the return
  value, but the class takes a `Generator[T, None, None]` until None can be a class's type
  argument). `Iterator[None]` gives
  `_GeneratorContextManagerNone`, a copy of the class for None (None as a type argument is not
  supported yet), and `nullcontext()` with no argument is `_NullContext()` for the same reason.
  stdlib/contextlib.py's `__exit__` is CPython's: the body's exception is thrown into the
  generator (`throw()`) and what comes back is compared by identity. Those classes are in its
  `__all__`, which CPython's does not list, since only names in `__all__` are exported from a
  C++ module. `contextmanager` used otherwise than as a decorator, on an async def, with other
  decorators, on a function without a yield (CPython fails when it is entered) or without its
  result annotated (inference would need the yield type before the rewrite) is a compile-time
  error. The generator is never dropped unfinished once entered (its `__exit__` finishes or
  closes it), so the warning of 8.1 item 1 is not given for it (the rewrite records it,
  `Ctxmgr.is_generated`). An exception class used as a
  value (`suppress(KeyError)`) is its type object, a `type[BaseException]`, and `issubclass()`
  of such values compares them at run time (`snakehead::is_subtype`).
- **Module constants** may be `float("inf")`, `float("-inf")`, `float("nan")` (`math.inf`,
  `math.nan`), in any module (`INF: Final = float("inf")`).
- **A module's namespace** is its dotted C++ module name under the program's root namespace
  `snk` (`Hir.namespace_of`: `::snk::geometry::vec::Vec`), so that a namespace at global
  scope cannot meet the C library's names (`dup2` in `<unistd.h>`, a macro such as `errno`).
  `snk` holds no `__` (C++ reserves those names) and is not the runtime's `snakehead` (a module
  named `str` would be `snakehead::str`, the runtime's class). The standard module `time`
  (`::snk::time`) and a module of the program named `time_.py` (`::snk::time_`) are two
  namespaces. The C++ module and its files keep the module's Python name (`dup2.cppm`,
  `export module dup2;`), but for `main.py`, the C++ module is `snk_u_main` (the entry point's
  file), and for `snakehead_impl.py`, `snk_u_snakehead_impl` (the runtime's implementation unit
  is built to `snakehead_impl.o`, and the module's object was the same file before); their
  namespaces are `snk::snk_u_main` and `snk::snk_u_snakehead_impl` (`Names.escape`, which
  reserves nothing since; before, the module name was `__snk_u_main`). clang keeps
  `-Wno-reserved-module-identifier` for a module named `std` and digits (`std2.py`), which clang
  reserves for the standard library's modules and Snakehead does not rename.
- **A fault inside a standard module** is reported at its line in `stdlib/` (CPython's heapq,
  bisect, itertools and functools are C, so its traceback names the caller's line instead);
  the exception type is CPython's (`tests/expect/stdlib`). This is a
  documented difference.
- **Licence notices**. The default is Snakehead's own code that
  follows CPython's documented behaviour; CPython's code may be taken where it fits the subset.
  A module that takes or closely adapts it says so at the end of its docstring: the CPython file
  and version, the copyright lines of that file, "Copyright (c) 2001 Python Software Foundation;
  All Rights Reserved", the licence by its repository path (`snakehead/stdlib/LICENSE-CPYTHON`,
  CPython's whole LICENSE) and a short list of the changes. The docstring travels into the
  generated C++, so the notice does too (hence a path, not "beside this file"). The runtime
  does the same in comments (`runtime/LICENSE-CPYTHON`, and `runtime/LICENSE-UNICODE` for the
  Unicode tables, which `tools/unicode_tables.py` writes with the notice); code CPython itself
  carries under another licence (MT19937, csiphash, unicodeobject.c's Secret Labs notice) keeps
  that notice verbatim. `runtime/THIRD-PARTY-NOTICES.txt` lists the modules
  and the runtime's files that do (below). The public functions and classes of every standard module
  carry CPython 3.14's docstrings (with a "Snakehead:" line where the module is narrower than
  the text says), so abc, operator, statistics and time carry the notice for those alone.
- **C functions of the system.** `stdlib/` has one cffi build file of its own,
  `snakehead_system_build.py` ([ffi.md](ffi.md)), which only its modules can
  import: no project names it, and a module of the program with that name is another one. A result
  below zero is an error (`-errno`). The functions of `stdlib/` have no safe point of their own, so one
  that calls the system again after a signal interrupted it takes one first
  (`snakehead::check_signals`). On the register VM the same C is built into a desktop's `shvm`
  (`runtime/vm/system.py`; `compiler/ocaml/src/driver/vm_system.ml` in a program compiled to C++), a native per function.
- **Engines.** The dev profile does not optimise, which a module that is a loop over a program of its own
  pays many times over: those listed in `Stdmods.engines` (today `re._engine`) are built with `-O1`
  there (in the header form), without the precompiled header, which clang takes
  only at the optimisation it was made with: `re` is then 2.8 times CPython's time instead of 8, and a
  program's first build takes about 4 seconds more.
- **The dynamic tier.** A module whose speed does not matter is CPython's own `Lib/*.py`, nearly
  unchanged, as dynamic code (`# snakehead: dynamic`, SPEC.md 3.2;
  docs/design/microcontroller.md 9.8, "What library code asked for"). Its public signatures carry
  typeshed's types where Snakehead can write them, so a typed caller stays typed; where typeshed
  has a type parameter the signature says `Any`, which the caller narrows (`snakehead.types.narrow`).
  An `Any` parameter of such a module takes from a typed caller what dynamic code boxes: a tuple,
  a function or a lambda, and a typed list, besides what every `Any` takes.
  A typed list, an argument or one in a field of an object, is held by reference: a change made
  there is one of the list itself, and a value that its hint does not take is a TypeError
  (docs/differences.md). In dynamic code a slice (`x[a:b]`, its assignment, its `del`) of a dict or of an
  object with `__getitem__`, `__setitem__` or `__delitem__` is a TypeError that says so: there are no slice
  objects.
  `tests/mypy_test.py` leaves these modules out, as it does every module of dynamic code.
- **CPython's own tests** of the modules ported run with
  `python tests/cpython_lib_test.py [MODULE...] [--cpp]`. It fetches the test files of the CPython
  running it (or takes them from `--lib DIR`), makes a program of dynamic code of each test
  method, with the assertions of `tests/cpython_lib/unittest.py`, and runs it on the register VM
  and, with `--cpp`, through the C++ path. A test that is not run is named there with its reason.
- **CPython's own tests of the files' modules** (`posixpath`, `ntpath`, `glob`, `pathlib`, `pathlib.posix`,
  `pathlib.windows` and `shutil` of that script) run on the register VM alone, and leave out the checks of
  bytes; the files that `pathlib`'s and `shutil`'s tests write are made of text. Those of `io`, `os`, `stat`
  and `tempfile` are not taken: they are mostly of bytes, mocks and modules as values.

## Gaps in the compiler met while porting

Programs CPython runs and the compiler refuses, which narrow a module above.

`+` of a union of classes with an `__add__`, as `ip_address()` gives (`isinstance` narrows it; `==`, hashes and dict
keys of such a union work where the classes share a base's `__eq__`):

```python
class Base:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, k: int) -> int:
        return self.n + k


class A(Base):
    pass


class B(Base):
    pass


def make(n: int) -> A | B:
    return A(n) if n else B(n)


print(make(0) + 1)  # error: unsupported operand types A | B and int
```
