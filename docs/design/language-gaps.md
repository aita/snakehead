# Language features CPython has and Snakehead lacks

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a list, being worked through** (first measured 2026-12-30, on the register VM; what is built since is in section "Built"). What the language
files of CPython 3.14.6's `Lib/test` need that Snakehead does not have, in untyped programs
(`# snakehead: dynamic`). It comes from `tests/cpython_survey.py` ([cpython-survey.md](../cpython-survey.md)), which since then also
runs the files' doctests and the code they expect a SyntaxError of.

70 files, 4390 programs, 805 of them left out (they do not run in CPython alone):

| | same | part | differs | rejected |
|---|---:|---:|---:|---:|
| first | 2008 | 422 | 80 | 1075 |
| with the first four rows of "Built" | 2051 | 415 | 56 | 1063 |

The tables below are of the first count.

With several bases and the rest of "Built" together, over every file of the survey (8918 programs, 1834 left out; VM):

| | same | part | differs | rejected |
|---|---:|---:|---:|---:|
| several bases alone | 3521 | 775 | 177 | 2611 |
| with "Built" but its last row | 3594 | 769 | 191 | 2530 |
| with all of "Built" as of its first rows on classes | 3732 | 768 | 231 | 2352 |
| with the rows on built-in bases, exception groups and `complex` | 4026 | 765 | 216 | 2076 |

No program that was the same before is another now. Of the ones that differ, most differ in an error's text alone.

"Programs" below is about how many of them the feature stops; one program can stop at several. The size is an estimate of the
work on both engines: small is within a day, medium some days, large more.

## Built

The first four rows are in 0.4.0, the rest is for 0.5. Each in dynamic code, on both engines, with a case in `tests/vm/cases/dynamic_*.py`:

| What | Where |
|---|---|
| a function or a class defined again, which was silently one class | `syntax/redefined.ml` |
| code that CPython refuses after parsing (typed code too) | `syntax/scope_errors.ml` |
| a generator expression's name in its repr and in a traceback | `semantic/check.ml` |
| an exception class in a variable, called with arguments | the runtimes |
| `collections.abc` in `isinstance()`, as values and as bases; names of `types`; `import types` in a function | `syntax/abcs.ml`, `syntax/twins.ml`, `syntax/module_forms.ml` |
| `...` as a value, `property()` called, a property's deleter, `__class__`, `__hash__ = None`, a decorator under `@staticmethod`, `for o.x in xs` | `syntax/small_forms.ml` |
| `__new__` | `syntax/new_method.ml` |
| `del x` at a module's top, `del o.x`, `delattr()`, statements of a class's body | `semantic/before_dynamic.ml` |
| variables that nested generators share | `syntax/cells.ml` |
| classes in functions that depend on the call: variables, computed bodies, stored attributes, decorators, Enums and the like, class statements in blocks; a second run with other values is an error when it happens | `syntax/class_scopes.ml` |
| docstrings as values (`__doc__` of the module in typed code too) | `syntax/docs.ml` |
| `x: int = 1` in a class, where something stores `x` | `semantic/decl.ml`, `semantic/hint_conflicts.ml` |
| iterators that go on after an exception, `generator.close()`'s value, `_order_` of an Enum | `stdlib/_dyn_itertools.py`, the runtimes, `stdlib/_enum.py` |
| a class below `set`, `frozenset`, `int`, `float`, `str`, `bytes` or `tuple`, as below `dict` and `list` before | `semantic/dynamic.ml`, `syntax/new_method.ml`, `stdlib/_dyn_bases.py`, `stdlib/_dyn_values.py` |
| `ExceptionGroup`, `BaseExceptionGroup`, `except*`; `except A, B:` without parentheses (PEP 758) | `syntax/except_star.ml`, `stdlib/snakehead_groups.py` |
| `__mro__`, `mro()`, `__bases__`, `__base__`, `__subclasses__()`, a class's `__dict__`, `dir()` | `syntax/class_facts.ml`, `stdlib/_dyn_classes.py` |
| attributes that a program gives any function: a decorator's, a closure's, a method's; `f.__module__`, `o.m.__func__`, `o.m.__self__` | the runtimes (`function_dict`), `syntax/function_attrs.ml`, `syntax/docs.ml` |
| in a class's body: `...`, a first parameter of any name or none (`*args`), `staticmethod(f)` and `classmethod(f)`, a function that the body calls or decorates with, `m.x = v` of a method; `s = super()` | `syntax/class_forms.ml` |
| descriptors: `__get__`, `__set__`, `__delete__`, `__set_name__`, as a method's decorator too; attributes that a class's decorator or a `__set_name__` stores in the class; a property that `__init__` sets | `syntax/descriptors.ml`, `stdlib/_dyn_descriptors.py`, `semantic/dynamic.ml` (`note_given`) |
| `__setattr__`, `__delattr__`, `__getattribute__`; each of them and `__getattr__` given as a dict's method, a function or a lambda; `object.__setattr__(o, n, v)`; `__post_init__` of a frozen dataclass | `syntax/attribute_hooks.ml`, `stdlib/_dyn_attributes.py` |
| `locals()` in a function; `globals()["x"] = v`; a variable that only functions bind (`global x`) | `syntax/locals_read.ml`, `stdlib/_dyn_vars.py` |
| a call with fewer, more or other arguments than the function takes: a TypeError where it runs | `semantic/check.ml` (`wrong_arguments`) |
| a name that a `def` or a `class` binds and an assignment, a `for`, an `except` too (`f = cached(f)`) | `syntax/redefined.ml` |
| `functools.singledispatchmethod`, `partialmethod`; `wraps()` with a function's attributes | `syntax/method_forms.ml`, `stdlib/_dyn_functools.py` |
| a Decimal, a Fraction, an object with `__float__` or `__index__` as a standard function's number | `semantic/check.ml` (`std_float`), `builtin:real` |
| names of `types`: `MethodType` (called too), `CoroutineType`, `coroutine`, `NoneType`, `EllipsisType`, `NotImplementedType`, `ModuleType`, `UnionType` | `stdlib/_dyn_types.py` |
| `sys` as a value (`getattr(sys, name)`), `sys.version_info` and `sys.version` as values, `exc_info()`, `int_info`, `intern()`, `from sys import maxsize`; `ascii()` and `!a`; `string.Formatter`; `contextlib.ExitStack`; `x.__exit__(...)` and the like by name | `syntax/sys_forms.ml`, `stdlib/_dyn_sys.py`, `_dyn_ascii.py`, `_dyn_string.py`, `_dyn_contextlib.py` |
| async generators, `async for`, `async with`, async comprehensions, `aiter()`, `anext()`, `asynccontextmanager`, in dynamic code that drives its coroutines itself; `with (a as b, c as d):` | `syntax/coroutines.ml`, `stdlib/_dyn_coroutines.py`, `compiler/polypact/python.polypact` |
| the rest of `enum`: `Flag` and `IntFlag` as values of dynamic code with every boundary, `__new__`, `_missing_`, `_generate_next_value_`, `_ignore_`, `nonmember()`, `unique()`, `verify()`, members from any expression, `A = B = 1`, `A, B = 1, 2` | `semantic/dynamic.ml` (`enum_class`), `stdlib/_enum.py`, `stdlib/_flags.py` |
| `complex`, `cmath`, a negative number to a fractional power (typed code has the first two) | `syntax/complex_forms.ml`, `stdlib/snakehead_complex.py` |

| `# type:` comments, and int, float or bool where `complex` is expected | `syntax/type_comments.ml`, `semantic/types.ml` |
| hints that say nothing, in a program of dynamic code alone (the first stage of the language modes): [no-hints.md](../no-hints.md), "Hints in dynamic code" | `syntax/plain_hints.ml`, `semantic/front.ml` (`load_program`) |
| aliases of typing's forms, private names of other modules, imports in an `if`, exception classes whose `__init__` takes `*args` | `syntax/type_aliases.ml`, `syntax/decided_ifs.ml`, `semantic/check.ml` (`init_body`) |
| `@property` and `@abstractmethod` over a decorator of the program's; `assert_never()` of any value | `syntax/small_forms.ml`, `semantic/check.ml` |
| `warnings`, `atexit`, `builtins`, `importlib.metadata`, `unicodedata`, `queue` of any items, `math.sumprod` | `stdlib/`, `syntax/std_names.ml`, `syntax/warn_places.ml` ([stdlib.md](../stdlib.md)) |

There is no event loop (`asyncio`): a program drives its coroutines and async generators by hand, with `send()`.

## Accepted, or run, with another result

| What | Programs | Size |
|---|---:|---|
| code that is no Python: assigning `__debug__`, `return` at the module's top under an `if`, `nonlocal` or `global` after a use or of a parameter, `yield` in an annotation | 26 | small |
| the repr of a generator expression names a function the compiler made, not `<genexpr>` | 15 | small |
| texts: "got multiple values" and "argument after *" without the function's name, "coroutine raised StopIteration", `all()` and `any()` | 10 | small |
| `o.__dict__["run"] = f` where the class has a method `run`: `o.run()` calls the method | 0 | small |
| an import of a standard module in an `if` that the program decides is made whether or not the branch runs | 0 | small |
| `generator.close()` gives no value (3.13), a mapping pattern with one key twice, `bool(NotImplemented)`, a comprehension's name read before it is bound | 5 | small |

## Not supported, and nothing decided against it

| Feature | Programs | Size |
|---|---:|---|
| a class in a function that reads the function's variables, computes a value in its body, has an attribute stored on it, a class inside or a decorator | 130 | large |
| names of `types`: `TracebackType`, `CodeType`, `FrameType`, `GenericAlias`, `new_class` | 60 | small each |
| `def f` twice in a module or a block of it | 34 | small |
| `from typing import` and `import types` inside a function; `import collections.abc`, its classes as values | 40 | small |
| `del x` of a variable, `del o.a`, `delattr()` | 36 | medium |
| a nested generator that shares a variable assigned again, or has `nonlocal`; a closure that reads a nested generator defined later | 44 | medium |
| deriving from `int`, `str`, `tuple`, `float` | 40 | large |
| `__new__` | 25 | medium |
| a traceback, a coroutine, as an untyped value | 30 | medium |
| `isinstance()` with a union or a type held in a variable | 22 | small |
| `property(f, g)` called | 16 | small |
| `Generic`, `TypeVarTuple`, `ParamSpec`, `type` statements in functions and with parameters, `TypeAliasType` | 50 | medium |
| slices given to a class's own `__getitem__`; `a, *b = obj` of such a class | 15 | small |
| `...` as a value | 11 | small |
| `sys.exc_info()`, `__hash__ = None`, `operator.__lt__`, keyword arguments to a function value | 25 | small |
| loops and `if` in a class body | 28 | medium |
| `__annotations__`, `__defaults__`, `__code__` of a function | 30 | medium |
| template strings (3.14) | 3 | medium |

## Packages from PyPI

30 packages of pure Python, as they are, each with a small program that uses it, run as dynamic code on the register VM against CPython (2027-01-01):
**4 give CPython's output** (`inflection`, `mdurl`, `termcolor`, `tomli_w`), where 2 did before hints said nothing. The others, by what stops each first now;
most have more behind it:

| Stops at | Packages | Size |
|---|---|---|
| `inspect` (`signature`, `isfunction`, `getattr_static`, `cleandoc`), `annotationlib`, `importlib.resources` | `blinker`, `attrs`, `certifi` | large, small, medium |
| names: `contextlib.AbstractContextManager`, `pickle.load`, `threading.local`, `types.ClassType` in an `if` that is never taken | `click`, `jinja2`, `humanize`, `six` | small each |
| a name that only hints read, imported from a module that has lost it with its hints (a `TypeVar`; `Plain_hints.without_unread`) | `itsdangerous`, `semver` | small |
| `import msvcrt` in a `try`: a module of Windows alone, which CPython has not here either | `colorama` | small |
| `\N{...}`; names with letters beyond ASCII | `iniconfig`, `pyparsing` | small, medium |
| `__package__`; `next = __next__` in a class; a module as a value (`dataclasses is not None`); `startswith()` of a tuple; `suppress(x)` of a variable | `wcwidth`, `parse`, `tabulate`, `markdown_it`, `more_itertools` | small each |
| a module's `__dir__` and `__getattr__` (PEP 562); a submodule of the name of a module's own name | `packaging`, `toolz` | medium |
| a TypedDict as a value; a base `module.Class` among several; a tuple's subclass with `__init__`; a method given another value in the class's body | `pluggy`, `zipp`, `pygments`, `sortedcontainers` | medium each |
| a function of more than 256 registers (the register VM) | `idna` | medium |
| its output differs | `slugify` | not looked at |
| the test program's own `\S` in a text, a SyntaxWarning of CPython's | `docopt` | none |

## To be supported later

SPEC.md 3.4 has these as out of scope or for later. The aim is to support all of them in the end; when is not decided.

| Feature | Programs | Size |
|---|---:|---|
| `exec`, `eval`, `compile` of a text made at run time | 240 | large |
| metaclasses, `type(name, bases, dict)`, `__prepare__` | 90 | large |
| multiple inheritance: begun for 0.5 ([multiple-inheritance.md](multiple-inheritance.md)) | 46 | large |
| `weakref`, `__del__` | 13 | large |
| `inspect`, frames, code objects | 100 | large |

## Small differences reported

- `csv.excel().strict` is False; CPython raises AttributeError.
- `f = A.f` in the body of another class: the method is not bound to the object when it is called.
