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

CPython runs the same program first. 1226 of the 5518 methods are left out: their program does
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
| same | 557 | 842 | 560 | 829 |
| part | 734 | 714 | 716 | 706 |
| differs | 77 | 57 | 73 | 60 |
| rejected | 2922 | 2679 | 2941 | 2697 |
| methods with a wrong result (a) | 238 | 171 | 193 | 120 |

"Now" is ee7a14c9, of 2026-12-23. Nested classes, more of the standard library, bytes and Enums in dynamic code,
`slice` objects, `__slots__`, `re` and `decimal` were built after it, so the rows about them count too much.
"Before" is the compiler when the survey was first run, measured with the same tool,
its results sorted by today's rules. The fixes below brought "same" to 629 (VM) and 627 (C++); most of
the rest is other work of 0.2 on the features the tests use (the standard modules, decorators, class bodies).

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

### Left

176 methods on either engine, by cause. A method is counted once, under the first cause that fits.

| Cause | VM | C++ | Methods |
|---|---:|---:|---|
| a class as a value lacks attributes CPython's has: `C.__doc__` (11 of them), `C.__match_args__`, `C.__dataclass_params__`, `C.__flags__`, a method (`C.f`) | 25 | 24 | `test_dataclasses`, `test_class`, `test_keywordonlyarg`, `test_positional_only_arg` |
| a built-in type as a value lacks methods: `float.fromhex` (8), `bytes.hex`, `bytes.maketrans`, `object.__hash__`, `int.__new__` | 19 | 19 | `test_float`, `test_math`, `test_bytes`, `test_hash`, `test_bool` |
| an `Any` given to a typed parameter is converted by one rule for all: it does not call `__index__`, refuses an iterable of another type (`fmean`, `gcd(*xs)`), and its error is not the C function's text | 17 | 10 | `test_index`, `test_math`, `test_statistics` |
| a function object has no `__doc__`, `__defaults__`, `__kwdefaults__`, `__type_params__`, and keeps no attribute set on it | 13 | 1 | `test_functools`, `test_decorators`, `test_positional_only_arg` |
| an exception in an untyped name: `__cause__`, `__context__`, `add_note`, `name`, `obj`; the fields of `UnicodeEncodeError` | 12 | 3 | `test_exceptions` |
| a dict of dynamic code given to `string.Template` through an untyped name: `expected dict, got dict`, as `substitute()` takes a `dict[str, str]` | 12 | 0 | `test_string` |
| a `Fraction` given to a `float` parameter: CPython calls `__float__`, or compares it as it is | 9 | 9 | `test_statistics`, `test_math` |
| `slots=True`: no `__slots__` of its own, an attribute that is not a slot can be set, the text of that error | 8 | 8 | `test_dataclasses`, `test_class` |
| `A, B = SomeFlag`: a type object of an Enum is not iterable in dynamic code | 8 | 0 | `test_enum` |
| a set looked up in a set (`{1} in s`, `s.remove({1})`): CPython looks for the equal frozenset | 6 | 6 | `test_set` |
| `__setstate__` and `__length_hint__` of iterators | 6 | 6 | `test_range`, `test_set`, `test_iter` |
| `x * 1` of a tuple or a str is a new object, where CPython gives `x` | 3 | 3 | `test_list`, `test_tuple`, `test_str` |
| the codec utf-16, by its name in a test of another error | 4 | 4 | `test_bytes` |
| endless iterables: `filter(f, count())` runs to its end on the VM (out of memory); `cycle`, `repeat`, `chain` and `filterfalse` were not traced | 5 | 4 | `test_itertools` |
| `with` of an object without `__enter__`: `AttributeError`, where CPython 3.14 raises `TypeError` | 3 | 3 | `test_with` |
| a nan in a set or as a key (SPEC.md 8.1 item 13 decided it) | 2 | 2 | `test_float` |
| the repr of a cycle through a class's own `__repr__` does not end (`RecursionError`) | 2 | 2 | `test_set` |
| a range's length past 64 bits | 2 | 1 | `test_range` |
| one method each, below | 15 | 15 | |

The single ones, on both engines unless said:

- `test_grammar` `test_comprehension_specials`: a generator expression kept the value a variable had when it
  was made. Fixed since these counts: it reads the variable when it runs.
- `test_generators` `test_send_non_none_to_new_gen`: a generator in an untyped name had no `send`.
  Fixed since these counts.
- `test_dataclasses` `test_helper_fields_with_class_instance` (`fields()` makes new `Field` objects at each call, compared by
  identity), `test_field_metadata_default` (`metadata` can be written), `test_frozen_hash` (C++: the error's text),
  `test_classvar` (C++: `c.y` of a `ClassVar` with a value is an `AttributeError`).
- `test_dict` `test_setdefault_atomic` (`__hash__` is called more than once), `test_copy_fuzz` (VM: timed out; not looked into).
- `test_set` `test_new_or_init` (VM: `frozenset([], 2)` does not raise).
- `test_enumerate`: `type(enumerate(x))` is not `enumerate` (VM); `enumerate(iterable=x)`; `type(reversed(range(1)))` is not
  `type(iter(range(1)))` (C++); the text of `reversed()` of an object without `__len__`.
- `test_class` `testPredefinedAttrs`: `getattr(object, "__init__")` and the other methods of `object` as values.
- `test_compare` `test_objects` (VM: two `object()`s were equal). Fixed since these counts.
- `test_isinstance` `test_isinstance_with_or_union`: `int | str` of types as values.
- texts alone: `test_list` `test_reversed` (one iterator class for the built-in sequences) and `test_sort`, `test_range` `test_index`.

By the kind of reason, as the tool prints it:

| Reason | VM | C++ | for example |
|---|---:|---:|---|
| an error where CPython goes on: dunder methods of built-in values called by name (`x.__getitem__(0)`) | 41 | 31 | `test_decorators.TestDecorators.test_memoize` |
| another result | 24 | 23 | `test_dict.DictTest.test_copy_fuzz` |
| an error where CPython goes on: methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ... | 24 | 19 | `test_float.HexFloatTestCase.test_roundtrip` |
| an error where CPython goes on: an `Any` where a typed value is needed (narrow it), `in` and unpacking by type | 23 | 12 | `test_statistics.ApproxEqualUnequalTest.test_exactly_unequal_fractions` |
| an error where CPython goes on: other rejections | 20 | 9 | `test_float.GeneralFloatCases.test_hash_nan` |
| another text of an error | 18 | 14 | `test_list.ListTest.test_sort` |
| an error where CPython goes on: attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note` | 12 | 2 | `test_exceptions.ExceptionTests.test_invalid_setstate` |
| an error where CPython goes on | 9 | 6 | `test_itertools.TestGC.test_chain` |
| an error where CPython goes on: patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class | 3 | 3 | `test_dataclasses.TestMatchArgs.test_match_args` |
| an error where CPython goes on: a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values | 3 | 1 | `test_string_test_string.TestTemplate.test_keyword_arguments` |
| an error where CPython goes on: a slice given to a class's `__getitem__`, an untyped list as an `Iterable` of a library function | 3 | 0 | `test_index.NewSeqTestCase.test_slice_bug7532` |
| an error where CPython goes on: generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values | 1 | 1 | `test_generators.GeneratorTest.test_send_non_none_to_new_gen` |
| an error where CPython goes on: ranges, counts and sizes past 64 bits | 1 | 1 | `test_range.RangeTest.test_large_range` |
| an error where CPython goes on: statements and annotations outside the subset | 1 | 1 | `test_isinstance.TestIsInstanceIsSubclass.test_isinstance_with_or_union` |
| an error where CPython goes on: `slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins | 1 | 1 | `test_statistics.TestFMean.test_weights` |

### (b) Not supported

| Reason | VM | C++ | for example |
|---|---:|---:|---|
| nested classes | 1428 | 1428 | `test_enum.TestMixedStrClass.test_multiple_superclasses_repr` |
| type objects as values beyond `__name__` and the like: `issubclass` of one held in a variable, `Enum` as a value (3.6, in steps) | 401 | 401 | `test_enum.TestMixedIntFlagFunction.test_hash` |
| statements and constants in a class body* | 399 | 399 | `test_enum.TestMixedIntClass.test_attribute_deletion` |
| other rejections | 392 | 392 | `test_itertools.TestBasicOps.test_combinatorics` |
| Enum: members made at run time, `Enum(...)` calls, `auto()` there, mixins, `__new__`, `_generate_next_value_` | 381 | 381 | `test_enum.TestMixedIntFlagFunction.test_multiple_superclasses_repr` |
| deriving from built-in types (`int`, `str`, `list`, `dict`, `set`, ...) and `object` | 304 | 304 | `test_set.TestFrozenSet.test_do_not_rehash_dict_keys` |
| bytes, bytearray, tuples, function lists and typed containers in an `Any` | 242 | 242 | `test_enum.TestIntFlagClass.test_contains_same_name_diff_enum_diff_values` |
| `statistics`: names beyond fmean, mode, median and median_low/high | 224 | 224 | `test_statistics.TestMedianGrouped.test_bad_arg_types` |
| a call without a result used as a value | 207 | 207 | `test_set.TestBinaryOpsMutating_Set_Subclass.test_ne_with_mutation` |
| `slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins | 172 | 172 | `test_exceptions.ImportErrorTests.test_reset_attributes` |
| `functools`: partial, reduce, lru_cache, singledispatch, cmp_to_key, ... | 172 | 172 | `test_functools.TestPartialPySubclass.test_kw_combinations` |
| built-in types and functions as values (`dict`, `set.add`, `operator.add`) | 160 | 160 | `test_set.TestBasicOpsTriple.test_intersection_empty` |
| `random`, `sys`: names not built | 149 | 149 | `test_statistics.TestMean.test_decimals` |
| an `Any` where a typed value is needed (narrow it), `in` and unpacking by type | 135 | 135 | `test_heapq.TestHeapPython.test_heappushpop_max` |
| `textwrap`, `string`, `operator`, `contextlib`, `itertools`, `heapq`, `bisect`, `math`: names not built | 130 | 130 | `test_sort.TestBase.test_small_stability` |
| a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values | 110 | 107 | `test_iter.TestCase.test_iter_function_stop` |
| statements and annotations outside the subset | 103 | 103 | `test_grammar.GrammarTests.test_global` |
| what the checker asks as mypy does: a result on every path, type arguments, an exception's class | 88 | 88 | `test_set.TestSet.test_cyclical_repr` |
| unclassified | 55 | 76 | `test_functools.TestCmpToKeyPy.test_bad_cmp` |
| patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class | 67 | 67 | `test_patma.TestPatma.test_patma_191` |
| `del x`, `del o.a` | 64 | 64 | `test_itertools.TestGC.test_accumulate` |
| `complex` | 59 | 59 | `test_complex.ComplexTest.test_truediv_zero_division` |
| what the VM runs and the C++ path does not yet | 0 | 56 | `test_iter.TestCase.test_iter_function_stop` |
| `@staticmethod`, `@classmethod`, `@property` setters, method and function decorators* | 56 | 56 | `test_enum.TestVerify.test_unique_dirty` |
| methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ... | 47 | 45 | `test_pow.PowTest.test_big_exp` |
| generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values | 43 | 43 | `test_generators.GeneratorCloseTest.test_close_exhausted` |
| a TypeError that says what is not built, where the test expects another | 18 | 27 | `test_math.MathTests.testGcd` |
| `is` between two values that may be ints or strs | 22 | 22 | `test_enum.TestIntFlagFunction.test_closed_invert_expectations` |
| starred unpacking, `*` in displays and calls* | 20 | 20 | `test_patma.TestPatma.test_patma_125` |
| dunder methods of built-in values called by name (`x.__getitem__(0)`) | 16 | 16 | `test_index.RangeTestCase.test_range` |
| attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note` | 0 | 12 | `test_exceptions.ExceptionTests.testNoneClearsTracebackAttr` |
| codecs beyond utf-8, ascii and latin-1 | 10 | 10 | `test_bytes.BytesTest.test_encoding` |
| `isinstance` with other types than the built-in ones* | 4 | 4 | `test_hash.HashInheritanceTestCase.test_hashable` |

### (c) Decided

| Reason | VM | C++ | for example |
|---|---:|---:|---|
| a module Snakehead does not have: files, `pickle`, `inspect`, `re`, `struct`, `decimal`, ... (3.4) | 982 | 982 | `test_enum.TestSpecial.test_missing_value_error` |
| frames, code objects, `__dict__`, `__annotations__`, `locals()`, `globals()`, `dir()` (8.1 item 5; 3.2; 3.6) | 154 | 142 | `test_enum.TestMixedIntFlagClass.test_dir_with_added_behavior` |
| `exec`, `eval`, `compile` of source at run time (3.4, out) | 145 | 145 | `test_named_expressions.NamedExpressionInvalidTest.test_named_expression_invalid_set_comprehension_iterable_expression` |
| multiple inheritance (3.4, out) | 110 | 110 | `test_enum.TestMixedIntFlagFunction.test_inherited_repr` |
| `__del__`, `weakref` (5.2 A6) | 33 | 33 | `test_enum.TestSpecial.test_missing_exceptions_reset` |
| metaclasses and class keywords (3.4, out) | 29 | 29 | `test_enum.TestMixedFloatFunction.test_multiple_superclasses_repr` |
| `except*`, `ExceptionGroup`, `ExitStack` (3.4, later) | 19 | 19 | `test_contextlib.TestExitStack.test_exit_exception_explicit_none_context` |
| a CPython `SyntaxWarning`, an error here (7.1) | 6 | 6 | `test_patma.TestPatma.test_patma_197` |
| `**kwargs` (3.4, out) | 1 | 1 | `test_itertools.TestBasicOps.test_ziplongest` |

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

Two things seen on the way: 8.1 has two entries numbered 30, and item 13's nan is not warned about in
dynamic code.

## By file

| File | methods | excluded | VM: same | part | differs | rejected | C++: same | part | differs | rejected |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| test_grammar | 75 | 21 | 22 | 16 | 1 | 15 | 22 | 16 | 1 | 15 |
| test_generators | 50 | 8 | 4 | 8 | 0 | 30 | 4 | 8 | 0 | 30 |
| test_exceptions | 107 | 35 | 6 | 11 | 1 | 54 | 6 | 11 | 2 | 53 |
| test_int | 52 | 23 | 6 | 11 | 0 | 12 | 6 | 11 | 0 | 12 |
| test_float | 54 | 22 | 9 | 7 | 1 | 15 | 9 | 7 | 1 | 15 |
| test_str | 138 | 44 | 37 | 28 | 4 | 25 | 37 | 28 | 4 | 25 |
| test_list | 68 | 13 | 26 | 10 | 9 | 10 | 26 | 10 | 9 | 10 |
| test_dict | 92 | 14 | 24 | 25 | 4 | 25 | 23 | 25 | 6 | 24 |
| test_set | 628 | 29 | 288 | 30 | 5 | 276 | 286 | 30 | 5 | 278 |
| test_tuple | 38 | 14 | 10 | 4 | 3 | 7 | 10 | 4 | 3 | 7 |
| test_format | 18 | 6 | 1 | 4 | 0 | 7 | 1 | 4 | 0 | 7 |
| test_dataclasses | 276 | 25 | 0 | 80 | 8 | 163 | 0 | 77 | 9 | 165 |
| test_enum | 1077 | 362 | 0 | 85 | 0 | 630 | 0 | 85 | 0 | 630 |
| test_contextlib | 91 | 19 | 4 | 22 | 0 | 46 | 4 | 23 | 0 | 45 |
| test_math | 88 | 25 | 18 | 23 | 6 | 16 | 18 | 23 | 5 | 17 |
| test_bool | 31 | 3 | 5 | 8 | 0 | 15 | 5 | 8 | 0 | 15 |
| test_range | 29 | 0 | 7 | 8 | 2 | 12 | 7 | 8 | 2 | 12 |
| test_slice | 11 | 1 | 0 | 0 | 0 | 10 | 0 | 0 | 0 | 10 |
| test_bytes | 224 | 28 | 31 | 14 | 2 | 149 | 31 | 14 | 2 | 149 |
| test_long | 47 | 11 | 16 | 4 | 0 | 16 | 16 | 4 | 0 | 16 |
| test_complex | 37 | 9 | 0 | 0 | 0 | 28 | 0 | 0 | 0 | 28 |
| test_functools | 326 | 150 | 0 | 8 | 0 | 168 | 0 | 8 | 0 | 168 |
| test_itertools | 136 | 33 | 18 | 47 | 0 | 38 | 14 | 43 | 0 | 46 |
| test_operator | 110 | 64 | 0 | 4 | 0 | 42 | 0 | 4 | 0 | 42 |
| test_bisect | 46 | 0 | 4 | 4 | 0 | 38 | 4 | 4 | 0 | 38 |
| test_heapq | 68 | 35 | 1 | 7 | 0 | 25 | 1 | 7 | 0 | 25 |
| test_scope | 41 | 7 | 13 | 9 | 0 | 12 | 13 | 9 | 0 | 12 |
| test_class | 37 | 10 | 0 | 10 | 3 | 14 | 0 | 11 | 2 | 14 |
| test_augassign | 7 | 0 | 4 | 1 | 0 | 2 | 4 | 1 | 0 | 2 |
| test_binop | 12 | 1 | 1 | 4 | 0 | 6 | 1 | 4 | 0 | 6 |
| test_compare | 16 | 0 | 4 | 7 | 1 | 4 | 5 | 7 | 0 | 4 |
| test_richcmp | 11 | 1 | 0 | 1 | 0 | 9 | 0 | 1 | 0 | 9 |
| test_contains | 4 | 0 | 0 | 3 | 0 | 1 | 0 | 3 | 0 | 1 |
| test_iter | 57 | 16 | 14 | 19 | 0 | 8 | 12 | 18 | 1 | 10 |
| test_enumerate | 92 | 15 | 7 | 9 | 3 | 58 | 6 | 10 | 3 | 58 |
| test_index | 55 | 8 | 13 | 7 | 1 | 26 | 13 | 6 | 1 | 27 |
| test_isinstance | 23 | 4 | 0 | 4 | 1 | 14 | 0 | 4 | 1 | 14 |
| test_property | 31 | 16 | 0 | 1 | 0 | 14 | 0 | 1 | 0 | 14 |
| test_keywordonlyarg | 11 | 0 | 1 | 7 | 0 | 3 | 1 | 7 | 0 | 3 |
| test_positional_only_arg | 28 | 3 | 1 | 9 | 0 | 15 | 1 | 9 | 0 | 15 |
| test_pow | 7 | 2 | 3 | 2 | 0 | 0 | 2 | 2 | 0 | 1 |
| test_hash | 30 | 19 | 1 | 4 | 0 | 6 | 1 | 4 | 0 | 6 |
| test_sort | 21 | 7 | 4 | 2 | 0 | 8 | 4 | 2 | 0 | 8 |
| test_with | 54 | 1 | 1 | 18 | 0 | 34 | 1 | 18 | 0 | 34 |
| test_raise | 37 | 1 | 17 | 2 | 0 | 17 | 17 | 2 | 0 | 17 |
| test_fstring | 90 | 33 | 24 | 10 | 0 | 23 | 24 | 10 | 0 | 23 |
| test_string_literals | 20 | 4 | 1 | 6 | 0 | 9 | 1 | 6 | 0 | 9 |
| test_decorators | 16 | 0 | 1 | 4 | 1 | 10 | 1 | 4 | 1 | 10 |
| test_dictcomps | 10 | 1 | 8 | 0 | 0 | 1 | 8 | 0 | 0 | 1 |
| test_setcomps | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| test_named_expressions | 74 | 0 | 34 | 1 | 0 | 39 | 33 | 1 | 0 | 40 |
| test_patma | 328 | 12 | 123 | 74 | 0 | 119 | 121 | 73 | 0 | 122 |
| test_opcodes | 8 | 2 | 1 | 2 | 0 | 3 | 1 | 2 | 0 | 3 |
| test_string_test_string | 41 | 1 | 2 | 3 | 0 | 35 | 2 | 2 | 1 | 35 |
| test_textwrap | 68 | 0 | 14 | 4 | 0 | 50 | 14 | 4 | 0 | 50 |
| test_statistics | 371 | 67 | 13 | 23 | 1 | 267 | 13 | 23 | 1 | 267 |
