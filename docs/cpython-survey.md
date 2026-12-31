# CPython's own tests: how far Snakehead is

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

`tests/cpython_survey.py` runs the test methods of CPython 3.14.6's `Lib/test` one by one through
Snakehead, on the register VM and on the C++ path, and compares each with CPython. This page has the
result of its last run, what it found, and what the entries of SPEC.md 8.1 that could go would cost.

```
python tests/cpython_survey.py                                   # every file, both engines
python tests/cpython_survey.py --engine vm --only test_list      # one file, the VM
python tests/cpython_survey.py --show test_list.ListTest.test_sort   # the program made of a method
python tests/cpython_survey.py --list 'wrong|another'            # the reasons that match, by method
python tests/cpython_survey.py --markdown                        # the tables below
```

The test files are fetched from CPython's repository into `build/`, never committed. A run is
long the first time (the C++ path builds a few thousand programs) and short after, since each
program's result is kept until the compiler or the runtime changes.

## How a method is counted

A method becomes a program of its own: the module-level definitions it uses, the helpers and setUp of
its class, and its body with each assertion written as a plain check that prints a line where it
does not hold. assertRaises prints the exception's class and text, so that an error with another
text is seen too. It is checked as a typed module; where it does not type (nearly always: CPython's
tests have no hints), it is run as dynamic code (`# snakehead: dynamic`, SPEC.md 3.2).

CPython runs the same program first. 1835 of the 8918 programs are left out: their program does
not pass there (it needs unittest itself, a subprocess, a file, a warning), or the method is marked as
testing CPython's implementation or needing a resource.

The checker stops at its first error, so the tool notes the reason, drops the statement and goes on
(a nested class is moved to the module instead, so that what the method does with it still runs).
A method is then **same** (all of it runs as in CPython), **part** (what is left after dropping
runs as in CPython), **differs** (something that runs gives another result) or **rejected** (nothing
that checks something is left, or what was dropped is needed by the rest).

The counts say how much of *CPython's tests* runs, not how much of a typed program does: the tests are
untyped and go to the corners of each type on purpose.

The last run is of 09fb895f, of 2026-12-31. The survey has grown since the run before it (ee7a14c9, of
2026-12-23): more files, their doctests and the code they expect a SyntaxError of. The first table is over
the 5518 methods both runs have; the second over everything.

| 5518 methods | VM, first run | VM, 12-23 | VM, now | C++, first run | C++, 12-23 | C++, now |
|---|---:|---:|---:|---:|---:|---:|
| same | 557 | 842 | 2191 | 560 | 829 | 2173 |
| part | 734 | 714 | 466 | 716 | 706 | 477 |
| differs | 77 | 57 | 214 | 73 | 60 | 231 |
| rejected | 2922 | 2679 | 1420 | 2941 | 2697 | 1410 |

| 8918 programs | VM | C++ |
|---|---:|---:|
| same | 4161 | 4140 |
| part | 679 | 689 |
| differs | 289 | 309 |
| rejected | 1954 | 1945 |
| left out | 1835 | 1835 |

"Differs" grew because methods that were rejected now run, and some of them then give another result.
What to do about the reasons, and in what order: [design/compat-measure.md](design/compat-measure.md).

An error at run time where CPython goes on, or raises another, is a wrong result (a), unless its own
text says that Snakehead does not support what was asked. (Earlier versions of this page counted such
errors under (b) and gave 21 wrong methods: that number does not compare with these.) A method can count
under several reasons in the tables that follow, and its later reasons are seen only once the earlier
ones are dropped or fixed: a feature that is added lets methods go on, to a wrong result too.
CPython runs some files' methods once for each of several classes (`test_enum`
for a dozen kinds of Enum, `test_set` for each kind of set), so a reason met there counts many times:
the table by file, last, shows how the methods are spread.

A reason marked * is work of its own that has started. "Differs" also counts the methods whose other
result is an error that says what is not supported, which is under (b).

## (a) Wrong results

### Found and fixed

Each has a regression test: `tests/vm/cases/dynamic_*.py`, which run on both engines, `tests/modules/dyneq`, `tests/rejects`, and in
`tests/cases` `dynamic_genexp_reads.py`, `dynamic_object_identity.py`, `optional_equals_none.py`, `protocol_in_union.py`, `dict_eval_order.py`, `bigint_exception_args.py`, `bigint_ranges_of_values.py`, `math_log_bigint.py` and
`str_find_periodic.py`.

| What was wrong | Engine |
|---|---|
| `s.find(x, None)`, `s.split(None, 1)`: a None read as a str, which could end the VM (a crash); on the C++ path "no attribute" | both |
| `repr` of a list or a dict that holds itself: a crash, or 100 levels of it, for `[[...]]` | both |
| `x \|= y`, `x *= y`, `x -= y`... of a list, a set or a dict made a new one, so another name of it did not see the change; `__isub__` and the rest were not called; `x[f()] += 1` called `f` twice | both |
| a `with` whose manager has an untyped `__exit__` that returns True did not suppress the exception | VM (C++: did not compile) |
| `print` of an exception held in an untyped name: a crash on the VM, its repr or `True` on the C++ path | both |
| a negative float compared with an int in untyped code (`-1.0 == -1` was False) | C++; the VM past 48 bits |
| a dict comprehension evaluated its value before its key (typed code) | VM |
| dataclasses in untyped code: no `==`, `repr`, order or hash by their fields (equal frozen objects were two keys); on the VM no order | C++, VM |
| a class's `__format__` was not called | both |
| `d.update(x)` of an object with `keys()` | both |
| the key read back from `KeyError.args` was not equal to it when it was a tuple, and printing such an error could crash | VM |
| a class with `__getitem__` alone was not iterable; on the VM one with `__iter__` or `__next__` was not either; `iter(f, sentinel)` | both |
| `__index__` was not asked for an index, a slice, a repeat, a `range`; `__int__`, `__float__`, `__round__`, `__reversed__` | both |
| an iterator that ended went on when its list was appended to | both |
| a dict or a set changed inside its own loop: no `RuntimeError` | both |
| `hasattr([], "append")` was False, and an attribute not built yet raised CPython's `AttributeError`, as if CPython had none (now a TypeError that says it is not supported) | both |
| `isinstance(d, dict)` made a dict with keys that are no strs unusable (`expected dict, got dict`); `case dict(d)` too | both |
| methods called with a wrong number of arguments: ignored (`[1].clear(1)`), or "no attribute" | both |
| `d.update([(1, 2, 3)])`, `sorted(x, 1)`, `list(a=1)`, `enumerate(a, 1, 2)` and more: another text | both |
| ints past 64 bits in `%d`, `pow(a, b, m)`, `round`, `hex`, slices and `find()`'s bounds, `math.log` | both |
| an int past 64 bits as an exception's argument or inside a tuple of dynamic code: `OverflowError` when printed (typed code too) | C++ |
| `%.5d`, `%#o`, `%a`, `%(name)s`, a width too large | both |
| `math.floor(x)`, `math.log(x)` of an untyped float took the int overload: `TypeError` | both |
| `f"{x:d}"` of an untyped str printed it | both |
| ranges: `==`, `hash`, slices, `index`, `count`, `start` | both |
| dict views as sets (`d.keys() & e`, `<=`, `isdisjoint`), `d \| e` | both |
| the exception a generator sees (`sys.exception()`, a bare `raise`) when dynamic code resumes it | VM |
| an object equal to None or to a number by its own `__eq__`, inside a container | VM |
| `list.sort(key=...)` whose key changes the list did not end | both |
| `str.find` and the rest took the product of the lengths on a periodic text (typed code too) | both |
| a built-in as a default value (`def f(cls=float)`): the image did not load, the C++ did not compile; then a compile-time error; built since | both |
| a module with more than 256 globals did not compile | C++ |
| `i64(n)` of an int past 64 bits gave it back unchanged (typed code) | VM |
| `x == None` of a `C \| None` did not compile (typed code) | C++ |
| `x != y` of a `C \| None` did not call an `__ne__` of a class without an `__eq__` (typed code): refused now | both |
| `x == 3`, where the class's `__eq__` takes `other: object`: a `TypeError` | both |
| the `__eq__` or the order of a subclass on the right was not asked first | C++ |
| `args` of an exception, and `errno`, `strerror` and `filename` of an `OSError`, in an untyped name | both |
| a function or an iterator in an untyped name given to a typed `Callable[[int], int]` or `Iterator[int]`: wrong numbers without an error; refused now | VM |
| `isinstance(x, C)` was False for a value held as a Protocol and then as a union with `C` (typed code): refused now | C++ |
| `"{99999999999999999999}".format(x)` ended the process | both |
| a generator expression read a variable as it was when the expression was made, not as it is when it runs | both |
| two `object()`s were equal | VM |

## The tables of the last run

As `--markdown` prints them. The labels come from the patterns in `REASONS` (in the tool), which are older
than many of today's messages: most of "other rejections" is a class defined in a function that reads the
function's variables (557 programs) and `enum` (521, all in `test_enum`); the causes are counted by their messages in
[design/compat-measure.md](design/compat-measure.md). Seven programs end with `shvm: this image loads modules
while it runs`: the tool builds `shvm` without `--loading`, so those count against Snakehead though they need
only another build.

### (a) Wrong results

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| another text of an error | 159 | 161 | `test_math.MathTests.testAtanh` |
| an error where CPython goes on: other rejections | 103 | 92 | `test_functools.TestTotalOrdering.test_pickle` |
| another result | 94 | 93 | `test_funcattrs.FunctionPropertiesTest.test_dir_includes_correct_attrs` |
| an error where CPython goes on: dunder methods of built-in values called by name (`x.__getitem__(0)`) | 74 | 50 | `test_functools.TestPartialPySubclass.test_recursive_repr` |
| an error where CPython goes on: methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ... | 54 | 54 | `test_funcattrs.BuiltinFunctionPropertiesTest.test_builtin__qualname__` |
| an error where CPython goes on | 51 | 39 | `test_functools.TestSingleDispatch.test_signatures` |
| an error where CPython goes on: an `Any` where a typed value is needed (narrow it), `in` and unpacking by type | 30 | 32 | `test_statistics.ApproxEqualInexactTest.test_approx_equal_relative_fractions` |
| an error where CPython goes on: `slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins | 14 | 14 | `test_math.IsCloseTests.test_identical_infinite` |
| an error where CPython goes on: a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values | 9 | 11 | `test_genericalias.BaseTest.test_instantiate` |
| an error where CPython goes on: codecs beyond utf-8, ascii and latin-1 | 8 | 9 | `test_str.StrTest.test_codecs` |
| an error where CPython goes on: `complex` | 9 | 9 | `test_complex.ComplexTest.test_richcompare_boundaries` |
| an error where CPython goes on: attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note` | 8 | 6 | `test_exceptions.AttributeErrorTests.test_getattr_has_name_and_obj_for_method` |
| an error where CPython goes on: generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values | 3 | 3 | `test_itertools.TestBasicOps.test_pairwise_reenter` |
| an error where CPython goes on: patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class | 3 | 3 | `test_dataclasses.TestMatchArgs.test_match_args` |
| an error where CPython goes on: statements and annotations outside the subset | 2 | 2 | `test_types.UnionTests.test_or_type_operator_with_forward` |
| an error where CPython goes on: Enum: members made at run time, `Enum(...)` calls, `auto()` there, mixins, `__new__`, `_generate_next_value_` | 1 | 1 | `test_enum.OldTestIntFlag.test_boundary` |
| an error where CPython goes on: deriving from built-in types (`int`, `str`, `list`, `dict`, `set`, ...) and `object` | 1 | 1 | `test_contextlib.ContextManagerTestCase.test_contextmanager_non_normalised` |
| an error where CPython goes on: ranges, counts and sizes past 64 bits | 1 | 1 | `test_range.RangeTest.test_large_range` |
| an error where CPython goes on: a slice given to a class's `__getitem__`, an untyped list as an `Iterable` of a library function | 1 | 0 | `test_statistics.TestNormalDistPython.test_alternative_constructor` |
| an error where CPython goes on: `random`, `sys`: names not built | 1 | 1 | `test_descr.ClassPropertiesAndMethods.test_file_fault` |

### (b) Not supported

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| other rejections | 1043 | 1032 | `test_enum.TestPlainEnumClass.test_hash` |
| `textwrap`, `string`, `operator`, `contextlib`, `itertools`, `heapq`, `bisect`, `math`: names not built | 596 | 596 | `test_enum.TestMixedIntClass.test_overridden_format` |
| Enum: members made at run time, `Enum(...)` calls, `auto()` there, mixins, `__new__`, `_generate_next_value_` | 532 | 532 | `test_enum.TestMixedIntFlagClass.test_closed_invert_expectations` |
| statements and annotations outside the subset | 158 | 158 | `test_enum.TestMixedIntFlagFunction.test_dir_on_item` |
| what the VM runs and the C++ path does not yet | 0 | 76 | `test_funcattrs.FunctionPropertiesTest.test_empty_cell` |
| `slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins | 73 | 73 | `test_exceptions.ImportErrorTests.test_copy_pickle` |
| `random`, `sys`: names not built | 73 | 73 | `test_int.IntSubclassStrDigitLimitsTests.test_max_str_digits` |
| an `Any` where a typed value is needed (narrow it), `in` and unpacking by type | 67 | 72 | `test_genexps.doctest.22` |
| `functools`: partial, reduce, lru_cache, singledispatch, cmp_to_key, ... | 66 | 66 | `test_functools.TestPartialPySubclass.test_placeholders_kw_restriction` |
| what the checker asks as mypy does: a result on every path, type arguments, an exception's class | 64 | 64 | `test_type_params.TypeParamsPickleTest.test_pickling_functions` |
| `@staticmethod`, `@classmethod`, `@property` setters, method and function decorators* | 60 | 62 | `test_genericclass.TestClassGetitem.test_class_getitem_classmethod` |
| a TypeError that says what is not built, where the test expects another | 40 | 59 | `test_list.ListTest.test_getitem` |
| generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values | 48 | 56 | `test_coroutines.CoroutineTest.test_comp_6` |
| deriving from built-in types (`int`, `str`, `list`, `dict`, `set`, ...) and `object` | 53 | 53 | `test_dataclasses.TestSlots.test_derived_added_field` |
| `statistics`: names beyond fmean, mode, median and median_low/high | 52 | 52 | `test_statistics.ExactRatioTest.test_int` |
| methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ... | 47 | 45 | `test_enum.TestPlainFlagFunction.test_attribute_deletion` |
| dunder methods of built-in values called by name (`x.__getitem__(0)`) | 37 | 37 | `test_index.ListTestCase.test_wrappers` |
| a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values | 35 | 35 | `test_dataclasses.TestFieldNoAnnotation.test_field_without_annotation_but_annotation_in_base` |
| unclassified | 32 | 29 | `test_enum.TestIntFlagClass.test_invalid_names` |
| type objects as values beyond `__name__` and the like: `issubclass` of one held in a variable, `Enum` as a value (3.6, in steps) | 18 | 18 | `test_isinstance.TestIsInstanceIsSubclass.test_subclass_normal` |
| starred unpacking, `*` in displays and calls* | 17 | 18 | `test_patma.TestPatma.test_patma_020` |
| bytes, bytearray, tuples, function lists and typed containers in an `Any` | 13 | 13 | `test_coroutines.CoroutineTest.test_func_3` |
| `isinstance` with other types than the built-in ones* | 13 | 13 | `test_raise.TestTracebackType.test_attrs` |
| built-in types and functions as values (`dict`, `set.add`, `operator.add`) | 10 | 10 | `test_functools.TestSingleDispatch.test_mro_conflicts` |
| patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class | 10 | 10 | `test_patma.TestTypeErrors.test_got_multiple_subpatterns_for_attribute_1` |
| `is` between two values that may be ints or strs | 7 | 7 | `test_enum.TestStrEnumClass.test_programmatic_function_string_list` |
| `del x`, `del o.a` | 7 | 7 | `test_descr.ClassPropertiesAndMethods.test_mutable_bases` |
| codecs beyond utf-8, ascii and latin-1 | 5 | 5 | `test_str.StrTest.test_codecs` |
| nested classes | 4 | 4 | `test_metaclass.doctest.15` |
| attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note` | 1 | 3 | `test_exceptions.ExceptionTests.test_notes` |

### (c) Decided

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| `exec`, `eval`, `compile` of source at run time (3.4, out) | 244 | 244 | `test_opcodes.OpcodeTest.test_use_existing_annotations` |
| a module Snakehead does not have: files, `pickle`, `inspect`, `re`, `struct`, `decimal`, ... (3.4) | 186 | 186 | `test_eof.EOFTestCase.test_line_continuation_EOF` |
| frames, code objects, `__dict__`, `__annotations__`, `locals()`, `globals()`, `dir()` (8.1 item 5; 3.2; 3.6) | 108 | 79 | `test_generators.GeneratorStackTraceTest.test_send_with_yield_from` |
| metaclasses and class keywords (3.4, out) | 101 | 101 | `test_enum.TestStrEnumFunction.test_multiple_superclasses_repr` |
| `__del__`, `weakref` (5.2 A6) | 45 | 45 | `test_dynamic.TestTracing.test_after_specialization` |
| `except*`, `ExceptionGroup`, `ExitStack` (3.4, later) | 23 | 23 | `test_contextlib.TestExitStack.test_exit_exception_with_correct_context` |
| multiple inheritance (3.4, out) | 16 | 16 | `test_metaclass.doctest.11` |
| a CPython `SyntaxWarning`, an error here (7.1) | 6 | 6 | `test_patma.TestPatma.test_patma_197` |

## For later

Differences seen on the way that no method above counts:

- A typed class's own `__ne__` compared with None (refused), and its `__eq__` where that is not known to
  decline None (`tests/rejects/optional_eq_none_own_eq.py`).
- `isinstance(x, C)` that sees through a value held as a Protocol, which a union with `C` refuses now.
- A function or an iterator of dynamic code given to a typed `Callable` or `Iterator`, converted at each call
  (refused now; `textwrap.indent(text, prefix, f)` is one).
- An object with `__fspath__` for a `str | PathLike` parameter, and a list of dynamic code for `Iterable[str]`.
- `%d` of an object with `__int__` or `__index__`; the methods of a set with an iterable that raises;
  `for k, v in d.items()` where the loop sets `d[k]`; the text of `hash()` of a frozen dataclass with a list field.
- `math.log2` and `log10` of a typed float go through a variant: 11% slower than before.

## Entries of SPEC.md 8.1 that could go

What each would cost and gain; nothing here is changed, since the entries marked Decided are the
owner's to change. "Methods" are the ones of this survey it would let go on.

| Entry | What it does now | What removing it takes | What it gives |
|---|---|---|---|
| **13**, a negative float to a fractional power (4.3 row 5) | a nan, with a warning in typed code and none in dynamic code | **Large.** A `complex` type: a runtime value of two doubles (a heap object in the VM, whose words have no room for it), its literals, arithmetic, `repr`, `format`, `hash`, a kind of `Any`. The type stays a question: typeshed gives `float ** float` as `Any`, which 3.2 does not let the compiler write, so typed code would still have to answer otherwise. **Small instead:** raise `ValueError` where the result is no float: still a difference, but never a silent nan | `complex` itself stops about 75 methods here (its row above), most of them tests of `complex`. The power alone: none |
| **18**, `int ** int`, the exponent's sign unknown | an int, and `ValueError` for a negative exponent; not warned | **Small.** The range analysis already knows the common cases (`for i in range(n)`, after `if n >= 0:` or `assert n >= 0`: `snakehead check --ranges` shows "at least 0"), which the entry's text still waits for. What is left is 3.1's open question: option (b), an error that asks for the test, needs a check after the range pass, and rewording this entry | No method here (dynamic code already gives the float). It turns a late `ValueError` into a compile-time error, and rejects programs that compile today |
| **23**, arithmetic on `int \| float` | rejected | **Medium.** The type of the result is mypy's (`int \| float`). The VM holds such a union as an `Any` word, so its dynamic operations do it as they are; the C++ path needs the union boxed for them and read back, or a `std::visit` over the four pairs, and the effects (it can raise, it can allocate) | No method here, as the tests have no hints. Typed numeric code that mypy accepts compiles |
| **28**, `None` and an `__eq__` that takes `object` | in a container the `__eq__` is not called; `x == None` is rejected where the `__eq__` is not known to decline None | **Medium.** `other` is a pointer to the class today. Making it a pointer that may be null lets containers and `x == None` pass None, but `isinstance(other, C)` is folded to true in such a method, so it has to become a test. Making it an `Any`, as `__ne__`'s already is (item 30), also covers ints and strs, and costs a box and a test for each comparison | No method here: in dynamic code, where `other` has no hint, it is right already (since these fixes, inside containers too) |
| **A bool where an `int` or `int \| None` is expected** (a compile-time error, not in 8.1) | rejected: "a compiled int cannot hold a bool" | **Small** to accept as item 14 accepts an int for a float: converted, with a `cpython-diff` warning, and an entry of its own in 8.1 since it prints `1`. **Large** to keep the bool: a third form of the int word, tested by every operation. For `int \| None` alone the VM's word could keep it; the C++ type could not | No method here. Programs mypy accepts (`f(flag)` for `def f(n: int \| None)`) compile. In dynamic code an untyped value into an `int \| None` parameter is refused whatever it holds, which is a missing conversion |

Seen on the way: item 13's nan is not warned about in
dynamic code.

## By file

| File | methods | excluded | vm: same | part | differs | rejected | cpp: same | part | differs | rejected |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| test_grammar | 173 | 21 | 127 | 13 | 0 | 12 | 126 | 15 | 0 | 11 |
| test_generators | 118 | 21 | 65 | 13 | 1 | 18 | 64 | 13 | 1 | 19 |
| test_exceptions | 175 | 35 | 95 | 22 | 4 | 19 | 95 | 22 | 5 | 18 |
| test_int | 80 | 24 | 34 | 13 | 2 | 7 | 34 | 13 | 2 | 7 |
| test_float | 93 | 23 | 52 | 6 | 1 | 11 | 52 | 6 | 1 | 11 |
| test_str | 171 | 46 | 90 | 17 | 8 | 10 | 90 | 17 | 8 | 10 |
| test_list | 69 | 13 | 41 | 2 | 9 | 4 | 41 | 2 | 9 | 4 |
| test_dict | 92 | 14 | 46 | 13 | 6 | 13 | 46 | 13 | 6 | 13 |
| test_set | 628 | 29 | 552 | 11 | 17 | 19 | 552 | 11 | 17 | 19 |
| test_tuple | 40 | 15 | 20 | 0 | 2 | 3 | 20 | 0 | 2 | 3 |
| test_format | 19 | 6 | 4 | 3 | 1 | 5 | 4 | 3 | 1 | 5 |
| test_dataclasses | 331 | 25 | 124 | 53 | 11 | 118 | 121 | 55 | 12 | 118 |
| test_enum | 1116 | 362 | 118 | 53 | 19 | 564 | 118 | 53 | 19 | 564 |
| test_contextlib | 93 | 19 | 23 | 17 | 1 | 33 | 23 | 20 | 1 | 30 |
| test_math | 89 | 25 | 11 | 7 | 31 | 15 | 11 | 7 | 31 | 15 |
| test_bool | 32 | 3 | 19 | 5 | 1 | 4 | 19 | 5 | 1 | 4 |
| test_range | 31 | 0 | 10 | 11 | 1 | 9 | 10 | 11 | 1 | 9 |
| test_slice | 11 | 1 | 5 | 1 | 3 | 1 | 5 | 1 | 3 | 1 |
| test_bytes | 241 | 28 | 147 | 21 | 13 | 32 | 147 | 21 | 13 | 32 |
| test_long | 59 | 11 | 31 | 3 | 0 | 14 | 31 | 3 | 0 | 14 |
| test_complex | 60 | 9 | 41 | 8 | 0 | 2 | 41 | 9 | 0 | 1 |
| test_functools | 334 | 150 | 63 | 19 | 13 | 89 | 63 | 17 | 15 | 89 |
| test_itertools | 136 | 33 | 66 | 12 | 16 | 9 | 66 | 12 | 16 | 9 |
| test_operator | 112 | 64 | 2 | 1 | 27 | 18 | 2 | 1 | 27 | 18 |
| test_bisect | 46 | 0 | 32 | 2 | 8 | 4 | 32 | 2 | 8 | 4 |
| test_heapq | 68 | 35 | 24 | 0 | 5 | 4 | 24 | 0 | 5 | 4 |
| test_scope | 45 | 7 | 25 | 9 | 0 | 4 | 25 | 9 | 0 | 4 |
| test_class | 42 | 10 | 8 | 9 | 4 | 11 | 8 | 8 | 5 | 11 |
| test_augassign | 8 | 0 | 6 | 1 | 0 | 1 | 6 | 1 | 0 | 1 |
| test_binop | 12 | 1 | 7 | 4 | 0 | 0 | 7 | 4 | 0 | 0 |
| test_compare | 16 | 0 | 14 | 1 | 1 | 0 | 14 | 1 | 1 | 0 |
| test_richcmp | 11 | 1 | 8 | 0 | 0 | 2 | 8 | 0 | 0 | 2 |
| test_contains | 5 | 0 | 2 | 3 | 0 | 0 | 2 | 3 | 0 | 0 |
| test_iter | 57 | 16 | 26 | 3 | 0 | 12 | 24 | 3 | 2 | 12 |
| test_enumerate | 92 | 15 | 55 | 4 | 1 | 17 | 55 | 4 | 1 | 17 |
| test_index | 55 | 8 | 37 | 8 | 0 | 2 | 37 | 8 | 0 | 2 |
| test_isinstance | 23 | 4 | 2 | 5 | 0 | 12 | 2 | 5 | 0 | 12 |
| test_property | 32 | 16 | 2 | 1 | 2 | 11 | 2 | 1 | 2 | 11 |
| test_keywordonlyarg | 22 | 0 | 16 | 5 | 0 | 1 | 16 | 5 | 0 | 1 |
| test_positional_only_arg | 112 | 3 | 99 | 4 | 1 | 5 | 98 | 4 | 1 | 6 |
| test_pow | 7 | 2 | 5 | 0 | 0 | 0 | 5 | 0 | 0 | 0 |
| test_hash | 30 | 19 | 9 | 0 | 0 | 2 | 9 | 0 | 0 | 2 |
| test_sort | 25 | 7 | 16 | 2 | 0 | 0 | 16 | 2 | 0 | 0 |
| test_with | 60 | 1 | 22 | 9 | 0 | 28 | 22 | 9 | 0 | 28 |
| test_raise | 38 | 1 | 29 | 0 | 1 | 7 | 29 | 0 | 1 | 7 |
| test_fstring | 134 | 33 | 74 | 8 | 0 | 19 | 74 | 8 | 0 | 19 |
| test_string_literals | 98 | 4 | 79 | 0 | 0 | 15 | 79 | 6 | 0 | 9 |
| test_decorators | 16 | 0 | 9 | 3 | 1 | 3 | 9 | 3 | 0 | 4 |
| test_dictcomps | 15 | 1 | 13 | 0 | 0 | 1 | 13 | 0 | 0 | 1 |
| test_setcomps | 19 | 1 | 14 | 4 | 0 | 0 | 14 | 4 | 0 | 0 |
| test_named_expressions | 100 | 0 | 66 | 1 | 0 | 33 | 66 | 1 | 0 | 33 |
| test_patma | 330 | 12 | 218 | 31 | 1 | 68 | 218 | 31 | 1 | 68 |
| test_opcodes | 8 | 2 | 3 | 1 | 0 | 2 | 3 | 1 | 0 | 2 |
| test_string_test_string | 46 | 1 | 20 | 2 | 0 | 23 | 20 | 2 | 0 | 23 |
| test_textwrap | 72 | 0 | 66 | 1 | 0 | 5 | 66 | 1 | 0 | 5 |
| test_statistics | 378 | 74 | 162 | 33 | 3 | 106 | 151 | 33 | 14 | 106 |
| test_syntax | 670 | 9 | 623 | 3 | 1 | 34 | 623 | 3 | 1 | 34 |
| test_descr | 169 | 40 | 28 | 35 | 15 | 51 | 27 | 35 | 17 | 50 |
| test_super | 47 | 5 | 16 | 8 | 0 | 18 | 16 | 8 | 0 | 18 |
| test_unpack | 23 | 0 | 22 | 0 | 0 | 1 | 22 | 0 | 0 | 1 |
| test_unpack_ex | 43 | 0 | 26 | 12 | 2 | 3 | 26 | 12 | 2 | 3 |
| test_extcall | 17 | 0 | 8 | 3 | 5 | 1 | 8 | 3 | 5 | 1 |
| test_funcattrs | 35 | 3 | 6 | 12 | 3 | 11 | 7 | 11 | 3 | 11 |
| test_metaclass | 17 | 0 | 1 | 8 | 0 | 8 | 1 | 8 | 0 | 8 |
| test_subclassinit | 17 | 0 | 7 | 1 | 3 | 6 | 6 | 1 | 4 | 6 |
| test_type_params | 152 | 74 | 44 | 5 | 1 | 28 | 45 | 5 | 0 | 28 |
| test_type_aliases | 39 | 9 | 9 | 0 | 0 | 21 | 9 | 0 | 0 | 21 |
| test_type_annotations | 67 | 34 | 19 | 3 | 1 | 10 | 19 | 3 | 1 | 10 |
| test_coroutines | 123 | 20 | 28 | 50 | 3 | 22 | 28 | 50 | 3 | 22 |
| test_asyncgen | 105 | 53 | 20 | 2 | 0 | 30 | 20 | 2 | 0 | 30 |
| test_yield_from | 44 | 6 | 28 | 4 | 0 | 6 | 26 | 4 | 0 | 8 |
| test_generator_stop | 3 | 0 | 3 | 0 | 0 | 0 | 3 | 0 | 0 | 0 |
| test_except_star | 61 | 49 | 7 | 0 | 0 | 5 | 7 | 0 | 0 | 5 |
| test_exception_group | 60 | 6 | 44 | 4 | 2 | 4 | 44 | 4 | 2 | 4 |
| test_exception_hierarchy | 16 | 2 | 7 | 1 | 0 | 6 | 7 | 1 | 0 | 6 |
| test_exception_variations | 30 | 0 | 30 | 0 | 0 | 0 | 30 | 0 | 0 | 0 |
| test_baseexception | 11 | 1 | 7 | 2 | 1 | 0 | 7 | 2 | 1 | 0 |
| test_global | 24 | 4 | 4 | 0 | 0 | 16 | 4 | 0 | 0 | 16 |
| test_genexps | 30 | 1 | 14 | 0 | 15 | 0 | 14 | 0 | 15 | 0 |
| test_listcomps | 77 | 1 | 14 | 0 | 1 | 61 | 14 | 0 | 1 | 61 |
| test_unary | 6 | 0 | 4 | 0 | 0 | 2 | 4 | 0 | 0 | 2 |
| test_typechecks | 6 | 0 | 0 | 0 | 0 | 6 | 0 | 0 | 0 | 6 |
| test_abc | 7 | 0 | 7 | 0 | 0 | 0 | 7 | 0 | 0 | 0 |
| test_dynamic | 11 | 7 | 0 | 1 | 0 | 3 | 0 | 1 | 0 | 3 |
| test_dynamicclassattribute | 12 | 7 | 0 | 0 | 0 | 5 | 0 | 0 | 0 | 5 |
| test_genericclass | 23 | 1 | 1 | 2 | 1 | 18 | 1 | 2 | 1 | 18 |
| test_genericalias | 37 | 1 | 5 | 3 | 2 | 26 | 4 | 3 | 3 | 26 |
| test_int_literal | 6 | 0 | 6 | 0 | 0 | 0 | 6 | 0 | 0 | 0 |
| test_tstring | 15 | 9 | 3 | 0 | 0 | 3 | 3 | 0 | 0 | 3 |
| test_pep646_syntax | 8 | 6 | 1 | 1 | 0 | 0 | 1 | 1 | 0 | 0 |
| test_builtin | 149 | 33 | 51 | 22 | 6 | 37 | 51 | 22 | 6 | 37 |
| test_types | 142 | 9 | 41 | 13 | 10 | 69 | 41 | 13 | 11 | 68 |
| test_call | 232 | 182 | 48 | 1 | 0 | 1 | 48 | 1 | 0 | 1 |
| test_descrtut | 17 | 5 | 8 | 3 | 0 | 1 | 8 | 3 | 0 | 1 |
| test_print | 15 | 2 | 6 | 1 | 0 | 6 | 6 | 1 | 0 | 6 |
| test_eof | 11 | 3 | 4 | 0 | 1 | 3 | 5 | 0 | 0 | 3 |
| test_numeric_tower | 9 | 0 | 7 | 0 | 1 | 1 | 7 | 0 | 1 | 1 |
| test_abstract_numbers | 7 | 2 | 0 | 1 | 0 | 4 | 0 | 1 | 0 | 4 |
