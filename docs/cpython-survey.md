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

CPython runs the same program first. 1227 of the 5518 methods are left out: their program does
not pass there (it needs unittest itself, a subprocess, a file, a warning), or the method is marked as
testing CPython's implementation or needing a resource.

The checker stops at its first error, so the tool notes the reason, drops the statement and goes on
(a nested class is moved to the module instead, so that what the method does with it still runs).
A method is then **same** (all of it runs as in CPython), **part** (what is left after dropping
runs as in CPython), **differs** (something that runs gives another result) or **rejected** (nothing
that checks something is left, or what was dropped is needed by the rest).

The counts say how much of *CPython's tests* runs, not how much of a typed program does: the tests are
untyped and go to the corners of each type on purpose.

| | VM, before | VM, now | C++, before | C++, now |
|---|---:|---:|---:|---:|
| same | 557 | 617 | 560 | 614 |
| part | 734 | 735 | 716 | 722 |
| differs | 77 | 47 | 73 | 49 |
| rejected | 2922 | 2892 | 2941 | 2906 |
| methods with a wrong result (a) | 97 | 21 | 68 | 21 |

"Before" is the compiler without the fixes below, measured with the same tool. A method can count
under several reasons in the tables that follow, and its later reasons are seen only once the earlier
ones are dropped or fixed. CPython runs some files' methods once for each of several classes (`test_enum`
for a dozen kinds of Enum, `test_set` for each kind of set), so a reason met there counts many times:
the table by file, last, shows how the methods are spread.

A reason marked * is work of its own that has started. "Differs" also counts the methods whose other
result is an error that says what is not supported, which is under (b).

## (a) Wrong results

### Found and fixed

Each has a regression test: `tests/vm/cases/dynamic_compat_*.py`, which run on both engines, and in
`tests/cases` `dict_eval_order.py`, `bigint_exception_args.py`, `bigint_ranges_of_values.py`, `math_log_bigint.py` and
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
| a built-in as a default value (`def f(cls=float)`): the image did not load, the C++ did not compile; now a compile-time error | both |
| a module with more than 256 globals did not compile | C++ |

### Left

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| another result | 12 | 12 | `test_dataclasses.TestSlots.test_slots_weakref_base_str` |
| another text of an error | 9 | 9 | `test_math.MathTests.testCeil` |

The methods left, each with its cause, on both engines unless said. Those of the text alone raise the right
exception.

| Method | What is wrong | Cause |
|---|---|---|
| `test_math`: `testCeil`, `testFloor`, `test_issue39871` | text | an `Any` given to a typed parameter is converted before the call, by one text for every function (`expected float, got str`); CPython's C function says `must be real number, not str` |
| `test_index` `BaseTestCase.test_error` | text | the same conversion, to `int`: it does not call `__index__`, whose own error CPython gives |
| `test_statistics` `TestFMean.test_error_cases` (VM) | text | the same conversion, to an iterable: `expected this type` |
| `test_bytes` `test_from_ssize` (`bytes`, `bytearray`) | text | the count is made a 64-bit int by the common conversion, before `bytes()` sees it |
| `test_list` `test_reversed` | text | the runtime has one iterator class for the built-in sequences, named `iterator` |
| `test_list` `test_sort` | text | `sort()` counts its arguments by its Python signature, not as the C function |
| `test_scope` `test_multiple_nesting` (C++) | text | a method's table holds its name without its class |
| `test_scope` `testUnboundLocal` | no `NameError` | a captured variable of dynamic code starts as None; it has no "not assigned yet" value |
| `test_exceptions` `test_unicode_change_attributes` | `str()` is the arguments | `UnicodeEncodeError` and `UnicodeDecodeError` made by the program keep `args` alone, without the fields their text is made from (typed code too) |
| `test_augassign` `testCustomMethods1` | `+=` goes on without `__iadd__` | a class constant is not looked up as a method, so `__iadd__ = None` is not seen. Now refused at compile time |
| `test_range` `test_large_range` | no `OverflowError` | a range's length is a saturated 64-bit number, and a bound past 64 bits is refused where the range is made |
| `test_class` `test_rematerialize_object_dict` | `f.__class__ = Bar` does nothing | the assignment added an attribute of that name. Now refused at compile time |
| `test_dataclasses` `test_overwriting_frozen` | the class's `__setattr__` is not called | attributes are set directly; `__setattr__`, `__delattr__`, `__getattr__` and `__getattribute__` were ignored without a word, in typed code too. Now refused at compile time |
| `test_dataclasses` `test_helper_fields_with_class_instance` | two equal tuples of `Field` differ | `fields()` makes new `Field` objects at each call, and they compare by identity |
| `test_dataclasses`: `test_generated_slots_value`, `test_slots_weakref_base_str`, `test_slots_weakref_base_tuple`, `test_dataclass_slot_dict` | `C.__slots__` is the base's | `slots=True` makes no `__slots__` of its own, so the read finds the one written in a base |
| `test_float` `test_float_containment` | `x in [x]` of a nan is False | SPEC.md 8.1 item 13 decided it |

### (b) Not supported

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| nested classes | 1423 | 1423 | `test_enum.TestMixedStrClass.test_invalid_names` |
| Enum: members made at run time, `Enum(...)` calls, `auto()` there, mixins, `__new__`, `_generate_next_value_` | 648 | 648 | `test_enum.TestMixedIntFlagFunction.test_overridden_str_format` |
| type objects as values beyond `__name__` and the like: `issubclass` of one held in a variable, `Enum` as a value (3.6, in steps) | 434 | 434 | `test_enum.TestMixedIntFlagClass.test_gnv_is_static` |
| `@staticmethod`, `@classmethod`, `@property` setters, method and function decorators* | 406 | 406 | `test_enum.TestMixedIntFlagFunction.test_gnv_is_static` |
| built-in types and functions as values (`dict`, `set.add`, `operator.add`) | 389 | 389 | `test_set.TestMethodsMutating_Set_List.test_intersection_update_with_mutation` |
| deriving from built-in types (`int`, `str`, `list`, `dict`, `set`, ...) and `object` | 377 | 377 | `test_set.TestBinaryOpsMutating_Subclass_Set.test_and_with_mutation` |
| other rejections | 347 | 347 | `test_itertools.TestBasicOps.test_combinatorics` |
| statements and constants in a class body* | 339 | 339 | `test_enum.TestMixedFloatClass.test_hash` |
| `slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins | 290 | 290 | `test_itertools.TestExamples.test_permutations` |
| `statistics`: names beyond fmean, mode, median and median_low/high | 224 | 224 | `test_statistics.TestMedianGrouped.test_bad_arg_types` |
| an `Any` where a typed value is needed (narrow it), `in` and unpacking by type | 220 | 209 | `test_itertools.TestExamples.test_map` |
| bytes, bytearray, tuples, function lists and typed containers in an `Any` | 213 | 213 | `test_bytes.BytesTest.test_rpartition` |
| a call without a result used as a value | 205 | 205 | `test_set.TestBinaryOpsMutating_Set_Subclass.test_xor_with_mutation` |
| `functools`: partial, reduce, lru_cache, singledispatch, cmp_to_key, ... | 180 | 180 | `test_functools.TestPartialPySubclass.test_deepcopy` |
| `is` between two values that may be ints or strs | 140 | 140 | `test_enum.TestPlainEnumFunction.test_enum_in_enum_out` |
| `random`, `sys`: names not built | 140 | 140 | `test_statistics.TestHarmonicMean.test_floats_exact` |
| a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values | 107 | 105 | `test_iter.TestCase.test_exception_function` |
| `textwrap`, `string`, `operator`, `contextlib`, `itertools`, `heapq`, `bisect`, `math`: names not built | 107 | 107 | `test_string_test_string.ModuleTest.test_override_convert_field` |
| statements and annotations outside the subset | 84 | 84 | `test_generators.FinalizationTest.test_lambda_generator` |
| generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values | 79 | 79 | `test_generators.GeneratorThrowTest.test_exception_context_with_yield` |
| `complex` | 75 | 75 | `test_generators.ModifyUnderlyingIterableTest.test_modify_f_locals` |
| methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ... | 73 | 71 | `test_long.LongTest.test_to_bytes` |
| what the checker asks as mypy does: a result on every path, type arguments, an exception's class | 70 | 70 | `test_generators.GeneratorDeallocTest.test_frame_locals_outlive_generator` |
| patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class | 69 | 69 | `test_patma.TestPatma.test_patma_190` |
| `del x`, `del o.a` | 49 | 49 | `test_itertools.TestGC.test_count` |
| `:=` | 44 | 44 | `test_named_expressions.NamedExpressionScopeTest.test_named_expression_global_scope_no_global_keyword` |
| starred unpacking, `*` in displays and calls* | 41 | 41 | `test_math.MathTests.testGcd` |
| what the VM runs and the C++ path does not yet | 0 | 37 | `test_string_test_string.TestTemplate.test_SafeTemplate` |
| unclassified | 19 | 29 | `test_itertools.TestBasicOps.test_filterfalse` |
| dunder methods of built-in values called by name (`x.__getitem__(0)`) | 28 | 27 | `test_list.ListTest.test_init` |
| `isinstance` with other types than the built-in ones* | 24 | 24 | `test_complex.ComplexTest.test_abs` |
| a TypeError that says what is not built, where the test expects another | 20 | 22 | `test_list.ListTest.test_setslice` |
| attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note` | 12 | 12 | `test_exceptions.ExceptionTests.testNoneClearsTracebackAttr` |
| codecs beyond utf-8, ascii and latin-1 | 10 | 10 | `test_bytes.BytesTest.test_encoding` |
| ranges, counts and sizes past 64 bits | 10 | 10 | `test_range.RangeTest.test_large_operands` |
| a `__eq__` that raises, a comparison with `None` (8.1 item 28) | 4 | 4 | `test_richcmp.ListTest.test_badentry` |
| `slots=True`'s texts and `metadata`'s read-only mapping in dynamic code | 4 | 4 | `test_dataclasses.TestSlots.test_generated_slots` |
| a slice given to a class's `__getitem__`, an untyped list as an `Iterable` of a library function | 3 | 0 | `test_index.NewSeqTestCase.test_slice_bug7532` |
| `_` in a format's fraction (3.14) | 1 | 1 | `test_float.FormatTestCase.test_format` |

### (c) Decided

| Reason | methods (vm) | methods (cpp) | for example |
|---|---:|---:|---|
| a module outside the allowlist: files, pickle, copy, inspect, decimal, fractions, ... (3.4) | 757 | 757 | `test_patma.TestPatma.test_patma_133` |
| frames, code objects, `__dict__`, `__annotations__`, `locals()`, `globals()`, `dir()` (8.1 item 5; 3.2; 3.6) | 145 | 144 | `test_enum.TestMixedIntFlagClass.test_dir_on_sub_with_behavior_on_super` |
| `exec`, `eval`, `compile` of source at run time (3.4, out) | 144 | 144 | `test_named_expressions.NamedExpressionInvalidTest.test_named_expression_invalid_set_comprehension_iterable_expression` |
| multiple inheritance (3.4, out) | 115 | 115 | `test_enum.TestMixedIntFlagFunction.test_repr_override` |
| `**kwargs` (3.4, out) | 115 | 115 | `test_generators.ExceptionTest.test_except_throw_bad_exception` |
| `__del__`, `weakref` (5.2 A6) | 33 | 33 | `test_enum.TestSpecial.test_missing_exceptions_reset` |
| metaclasses and class keywords (3.4, out) | 29 | 29 | `test_enum.TestMixedFloatFunction.test_multiple_superclasses_repr` |
| `except*`, `ExceptionGroup`, `ExitStack` (3.4, later) | 19 | 19 | `test_contextlib.TestExitStack.test_exit_exception_explicit_none_context` |
| a CPython `SyntaxWarning`, an error here (7.1) | 6 | 6 | `test_patma.TestPatma.test_patma_197` |

## Entries of SPEC.md 8.1 that could go

What each would cost and gain; nothing here is changed, since the entries marked Decided are the
owner's to change. "Methods" are the ones of this survey it would let go on.

| Entry | What it does now | What removing it takes | What it gives |
|---|---|---|---|
| **13**, a negative float to a fractional power (4.3 row 5) | a nan, with a warning in typed code and none in dynamic code | **Large.** A `complex` type: a runtime value of two doubles (a heap object in the VM, whose words have no room for it), its literals, arithmetic, `repr`, `format`, `hash`, a kind of `Any`. The type stays a question: typeshed gives `float ** float` as `Any`, which 3.2 does not let the compiler write, so typed code would still have to answer otherwise. **Small instead:** raise `ValueError` where the result is no float: still a difference, but never a silent nan | `complex` itself stops about 75 methods here (its row above), most of them tests of `complex`. The power alone: none |
| **18**, `int ** int`, the exponent's sign unknown | an int, and `ValueError` for a negative exponent; not warned | **Small.** The range analysis already knows the common cases (`for i in range(n)`, after `if n >= 0:` or `assert n >= 0`: `snakehead check --ranges` shows "at least 0"), which the entry's text still waits for. What is left is 3.1's open question: option (b), an error that asks for the test, needs a check after the range pass, and rewording this entry | No method here (dynamic code already gives the float). It turns a late `ValueError` into a compile-time error, and rejects programs that compile today |
| **23**, arithmetic on `int \| float` | rejected | **Medium.** The type of the result is mypy's (`int \| float`). The VM holds such a union as an `Any` word, so its dynamic operations do it as they are; the C++ path needs the union boxed for them and read back, or a `std::visit` over the four pairs, and the effects (it can raise, it can allocate) | No method here, as the tests have no hints. Typed numeric code that mypy accepts compiles |
| **28**, `None` and an `__eq__` that takes `object` | in a container the `__eq__` is not called; `x == None` is rejected | **Medium.** `other` is a pointer to the class today. Making it a pointer that may be null lets containers and `x == None` pass None, but `isinstance(other, C)` is folded to true in such a method, so it has to become a test. Making it an `Any`, as `__ne__`'s already is (item 30), also covers ints and strs, and costs a box and a test for each comparison | No method here: in dynamic code, where `other` has no hint, it is right already (since these fixes, inside containers too) |
| **A bool where an `int` or `int \| None` is expected** (a compile-time error, not in 8.1) | rejected: "a compiled int cannot hold a bool" | **Small** to accept as item 14 accepts an int for a float: converted, with a `cpython-diff` warning, and an entry of its own in 8.1 since it prints `1`. **Large** to keep the bool: a third form of the int word, tested by every operation. For `int \| None` alone the VM's word could keep it; the C++ type could not | No method here. Programs mypy accepts (`f(flag)` for `def f(n: int \| None)`) compile. In dynamic code an untyped value into an `int \| None` parameter is refused whatever it holds, which is a missing conversion |

Two things seen on the way: 8.1 has two entries numbered 30, and item 13's nan is not warned about in
dynamic code.

## By file

| File | methods | excluded | vm: same | part | differs | rejected | cpp: same | part | differs | rejected |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| test_grammar | 75 | 21 | 22 | 18 | 0 | 14 | 22 | 18 | 0 | 14 |
| test_generators | 50 | 8 | 3 | 7 | 0 | 32 | 3 | 7 | 0 | 32 |
| test_exceptions | 107 | 35 | 5 | 11 | 1 | 55 | 5 | 11 | 2 | 54 |
| test_int | 52 | 23 | 6 | 10 | 0 | 13 | 6 | 10 | 0 | 13 |
| test_float | 54 | 22 | 8 | 5 | 1 | 18 | 8 | 5 | 1 | 18 |
| test_str | 138 | 44 | 33 | 29 | 0 | 32 | 33 | 29 | 0 | 32 |
| test_list | 68 | 13 | 24 | 9 | 10 | 12 | 24 | 9 | 10 | 12 |
| test_dict | 92 | 14 | 19 | 28 | 3 | 28 | 19 | 28 | 3 | 28 |
| test_set | 628 | 29 | 206 | 51 | 5 | 337 | 206 | 51 | 5 | 337 |
| test_tuple | 38 | 15 | 10 | 3 | 3 | 7 | 10 | 3 | 3 | 7 |
| test_format | 18 | 6 | 1 | 4 | 0 | 7 | 1 | 4 | 0 | 7 |
| test_dataclasses | 276 | 25 | 0 | 77 | 9 | 165 | 0 | 74 | 9 | 168 |
| test_enum | 1077 | 362 | 0 | 43 | 0 | 672 | 0 | 43 | 0 | 672 |
| test_contextlib | 91 | 19 | 4 | 22 | 0 | 46 | 4 | 22 | 0 | 46 |
| test_math | 88 | 25 | 6 | 25 | 3 | 29 | 6 | 25 | 3 | 29 |
| test_bool | 31 | 3 | 2 | 7 | 0 | 19 | 2 | 7 | 0 | 19 |
| test_range | 29 | 0 | 7 | 7 | 1 | 14 | 7 | 7 | 1 | 14 |
| test_slice | 11 | 1 | 0 | 0 | 0 | 10 | 0 | 0 | 0 | 10 |
| test_bytes | 224 | 28 | 24 | 14 | 4 | 154 | 24 | 14 | 4 | 154 |
| test_long | 47 | 11 | 14 | 4 | 0 | 18 | 14 | 4 | 0 | 18 |
| test_complex | 37 | 9 | 0 | 0 | 0 | 28 | 0 | 0 | 0 | 28 |
| test_functools | 326 | 150 | 0 | 8 | 0 | 168 | 0 | 6 | 0 | 170 |
| test_itertools | 136 | 33 | 12 | 38 | 0 | 53 | 10 | 34 | 0 | 59 |
| test_operator | 110 | 64 | 0 | 3 | 0 | 43 | 0 | 3 | 0 | 43 |
| test_bisect | 46 | 0 | 4 | 2 | 0 | 40 | 4 | 2 | 0 | 40 |
| test_heapq | 68 | 35 | 1 | 7 | 0 | 25 | 1 | 7 | 0 | 25 |
| test_scope | 41 | 7 | 11 | 10 | 1 | 12 | 11 | 9 | 2 | 12 |
| test_class | 37 | 10 | 0 | 8 | 3 | 16 | 0 | 9 | 2 | 16 |
| test_augassign | 7 | 0 | 3 | 1 | 1 | 2 | 3 | 1 | 1 | 2 |
| test_binop | 12 | 1 | 1 | 0 | 0 | 10 | 1 | 0 | 0 | 10 |
| test_compare | 16 | 0 | 1 | 10 | 0 | 5 | 1 | 10 | 0 | 5 |
| test_richcmp | 11 | 1 | 0 | 0 | 0 | 10 | 0 | 0 | 0 | 10 |
| test_contains | 4 | 0 | 0 | 2 | 0 | 2 | 0 | 2 | 0 | 2 |
| test_iter | 57 | 16 | 11 | 18 | 0 | 12 | 11 | 18 | 0 | 12 |
| test_enumerate | 92 | 15 | 3 | 9 | 0 | 65 | 3 | 9 | 0 | 65 |
| test_index | 55 | 8 | 10 | 5 | 1 | 31 | 10 | 5 | 1 | 31 |
| test_isinstance | 23 | 4 | 0 | 3 | 0 | 16 | 0 | 3 | 0 | 16 |
| test_property | 31 | 16 | 0 | 1 | 0 | 14 | 0 | 1 | 0 | 14 |
| test_keywordonlyarg | 11 | 0 | 0 | 8 | 0 | 3 | 0 | 8 | 0 | 3 |
| test_positional_only_arg | 28 | 3 | 1 | 8 | 0 | 16 | 1 | 8 | 0 | 16 |
| test_pow | 7 | 2 | 3 | 2 | 0 | 0 | 2 | 2 | 0 | 1 |
| test_hash | 30 | 19 | 1 | 3 | 0 | 7 | 1 | 3 | 0 | 7 |
| test_sort | 21 | 7 | 3 | 2 | 0 | 9 | 3 | 2 | 0 | 9 |
| test_with | 54 | 1 | 0 | 17 | 0 | 36 | 0 | 17 | 0 | 36 |
| test_raise | 37 | 1 | 17 | 2 | 0 | 17 | 17 | 2 | 0 | 17 |
| test_fstring | 90 | 33 | 22 | 11 | 0 | 24 | 22 | 11 | 0 | 24 |
| test_string_literals | 20 | 4 | 1 | 6 | 0 | 9 | 1 | 6 | 0 | 9 |
| test_decorators | 16 | 0 | 0 | 4 | 0 | 12 | 0 | 4 | 0 | 12 |
| test_dictcomps | 10 | 1 | 5 | 0 | 0 | 4 | 5 | 0 | 0 | 4 |
| test_setcomps | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| test_named_expressions | 74 | 0 | 0 | 7 | 0 | 67 | 0 | 7 | 0 | 67 |
| test_patma | 328 | 12 | 90 | 96 | 0 | 130 | 90 | 95 | 0 | 131 |
| test_opcodes | 8 | 2 | 1 | 2 | 0 | 3 | 1 | 2 | 0 | 3 |
| test_string_test_string | 41 | 1 | 2 | 3 | 0 | 35 | 2 | 0 | 1 | 37 |
| test_textwrap | 68 | 0 | 10 | 39 | 0 | 19 | 10 | 39 | 0 | 19 |
| test_statistics | 371 | 67 | 10 | 26 | 1 | 267 | 10 | 26 | 1 | 267 |
