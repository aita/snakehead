# The typing conformance suite

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

`tests/typing_suite.py` runs `snakehead check` over the conformance tests of
[python/typing](https://github.com/python/typing/tree/8e4590e7487134ef2bc017906eb4afee26ae3602/conformance),
145 files whose comments mark the lines where a type checker must report.

```
python tests/typing_suite.py                       # every file, held against tests/typing_suite.status
python tests/typing_suite.py --update              # enter what the run gives
python tests/typing_suite.py --show generics_basic # one file: each line and why it was refused
python tests/typing_suite.py --markdown            # the table below
```

The files are fetched into `build/`, never committed. The checker stops at its first error, so the
tool puts `pass` in place of the statement the error is in and checks again, until the file is
accepted. `from typing_extensions` is read as `from typing` and counted as not supported.

## What the columns mean

A marked line is **caught** (reported as a type error), **accepted**, **not supported** (refused for a
thing Snakehead does not have) or **not reached** (inside a statement taken out for another reason, or
using what one declared). A valid line that is refused is a **type error** or **not supported**.

Which refusals are "not supported" is told by their messages (`UNSUPPORTED` in the tool), and a
marked line counts as caught when any error that is not one of those is reported on it. So both
columns are rough where a form is missing and the message does not say so: `caught` holds some lines
refused for the missing form, and `type error` some valid lines that need one.

## Last run (2026-12-26)

1130 marked lines (and groups): 309 caught, 42 accepted, 335 not supported, 444 not reached.
Valid lines refused: 317 with a type error, 1208 as not supported.

### Accepted where the value can then have another type: one hole

A method of a Protocol whose body is `...` (or `pass`), in a class that derives from the Protocol
and does not override it, or reached by `super()`. It returns `None` where its annotation says
otherwise:

```python
from typing import Protocol


class P(Protocol):
    def m(self) -> int: ...


class C(P):
    pass


print(C().m() + 1)
```

CPython raises `TypeError`. The register VM prints `1`; the C++ path writes C++ that clang does not
compile. With `-> list[int]` the VM ends with no message.

### Every accepted line

The 42 lines, each read and, where it says what a run does, run. **hole**: a value can have another
type than the checker says. **run**: no wrong type, but the program runs where CPython raises.
**decided**: a documented rule of Snakehead's ([types.md](types.md): `assert_type` and `ReadOnly`
are a type checker's question, a `LiteralString` is a str). **harmless**: no value of another type,
for the reason given; no rule says it should be accepted. The `mypy` column says whether mypy 2.5.0
`--strict` reports the line (for a group, any line of it): SPEC.md has the compiler never laxer than
that, so each "yes" is a place where it is, whatever the class.

| file: lines | n | class | mypy | what |
|---|--:|---|---|---|
| protocols_explicit: 134 | 1 | hole | yes | the class inherits a Protocol method with a `...` body (above) |
| protocols_definition: 287 | 1 | run | yes | keyword-only parameters pass for positional ones (below) |
| directives_assert_type: 27, 28, 29, 30, 33 | 5 | decided | yes | `assert_type` of another type |
| enums_behaviors: 27, 31 | 2 | decided | yes | `assert_type` |
| generics_scoping: 15, 19 | 2 | decided | yes | `assert_type` |
| tuples_type_compat: 126, 129 | 2 | decided | yes | `assert_type` |
| enums_expansion: 56 | 1 | decided | no | `assert_type` |
| typeddicts_readonly: 24, 36 | 2 | decided | yes | a write to a `ReadOnly` key; no TypedDict passes for one of another value type |
| literals_literalstring: 119, 133 | 2 | decided | no | a `str` where `LiteralString` is wanted |
| generics_base_class: 68 | 1 | harmless | yes | `Generic[T, T]`; CPython raises `TypeError` when the class is made |
| generics_basic: 49 | 1 | harmless | yes | a TypeVar of one constraint; CPython raises |
| generics_paramspec_variance: 100, 101, 102 | 3 | harmless | yes | ParamSpec variance flags that exclude each other; CPython raises |
| generics_syntax_infer_variance: 15, 17 | 2 | harmless | yes | `infer_variance` with a variance; CPython raises |
| generics_upper_bound: 57 | 1 | harmless | yes | constraints and a bound; CPython raises |
| generics_variance: 14 | 1 | harmless | yes | covariant and contravariant; CPython raises |
| namedtuples_define_class: 77 | 1 | harmless | yes | a NamedTuple field `_y`; CPython raises |
| typeddicts_usage: 40 | 1 | harmless | yes | `bound=TypedDict`, on a TypeVar nothing uses |
| overloads_definitions: 15 | 1 | harmless | yes | a single `@overload` that agrees with its function (one that does not is refused) |
| qualifiers_final_annotation: 71, 155 | 2 | harmless | yes | a `Final` name assigned again: the run is CPython's |
| qualifiers_final_annotation: 184 | 1 | harmless | yes | an artifact of the tool: the checker refuses this at the `import *` two lines above, which the tool then takes out |
| typeddicts_inheritance: 54, 65 | 2 | harmless | yes | a field declared again with another type: the two TypedDicts do not pass for each other |
| historical_positional: 18 | 1 | harmless | yes | `__x` (the old positional-only form) passed by keyword: CPython takes it too |
| historical_positional: 26, 54 | 2 | harmless | no | `__x` after an ordinary parameter |
| constructors_call_init: 56, 107 | 2 | harmless | no | `__init__` with a `self` of other type arguments: the fields are checked against the arguments given |
| protocols_definition: 288 | 1 | harmless | no | positional-only parameters: a call by keyword through the Protocol is refused where it is |
| specialtypes_never: 19 | 1 | harmless | yes | a `NoReturn` function that can end: the run stops there with `AssertionError` |

The keyword-only case, which runs where CPython fails, silently:

```python
from typing import Protocol


class P(Protocol):
    def m(self, a: int, b: int) -> int: ...


class C:
    def m(self, *, a: int, b: int) -> int:
        return a - b


def f(p: P) -> int:
    return p.m(1, 2)


print(f(C()))  # CPython: TypeError; Snakehead: -1
```

### Valid lines refused with a type error

The largest groups, by message: a value of one type where another is expected (generic classes and
protocols held invariantly, `Self`, `Any` that must be narrowed first); a name of a type alias or a
TypeVar that is then unknown (implicit and `TypeAlias` aliases of forms not taken); `__new__` and
constructor forms (`takes 0 argument(s)`); a function that can reach its end without returning
(stubs whose body is `pass`); a class that `with` does not take (`is not a context manager`).

### Not supported

Valid lines refused, by what is missing:

| lines | what |
|--:|---|
| 189 | a type annotation of a form not taken (`unsupported type annotation`: specialised generic aliases, `TypeForm`, `TypeGuard`, variadics, nested qualifiers) |
| 144 | a statement in a class body that would run at import time |
| 67 | a Protocol's `__call__` |
| 52 | `Callable[..., R]` |
| 46 | `*args` or `**kwargs` forms |
| 41 | unpacked items in a tuple type |
| 36 | a TypedDict's `total=` beside other keywords |
| 30 | a generic Protocol |
| 27 | `Sequence`, `Mapping` and `Iterable` other than as a parameter's type |
| 21 | `TypeVar(default=...)` |
| 20 | metaclasses and class keywords |
| 17 | `typing_extensions` (17 files) |

A module-level declaration without a value (`x: int`) is also refused; dropping it leaves what follows
not reached, as do a class body's refused statements.

## By file

| file | marked | caught | accepted | not supported | not reached | valid lines: type error | valid lines: not supported |
|---|--:|--:|--:|--:|--:|--:|--:|
| aliases_explicit | 21 | 0 | 0 | 3 | 18 | 0 | 2 |
| aliases_implicit | 22 | 1 | 0 | 2 | 19 | 8 | 14 |
| aliases_newtype | 14 | 6 | 0 | 8 | 0 | 1 | 1 |
| aliases_recursive | 11 | 1 | 0 | 1 | 9 | 0 | 5 |
| aliases_type_statement | 25 | 4 | 0 | 21 | 0 | 0 | 12 |
| aliases_typealiastype | 22 | 0 | 0 | 1 | 21 | 1 | 6 |
| aliases_variance | 4 | 0 | 0 | 3 | 1 | 2 | 5 |
| annotations_coroutines | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| annotations_forward_refs | 22 | 1 | 0 | 2 | 19 | 7 | 6 |
| annotations_future_import | 4 | 0 | 0 | 0 | 4 | 0 | 6 |
| annotations_generators | 10 | 6 | 0 | 4 | 0 | 10 | 19 |
| annotations_methods | 0 | 0 | 0 | 0 | 0 | 10 | 2 |
| annotations_typeexpr | 15 | 0 | 0 | 1 | 14 | 0 | 5 |
| callables_annotation | 16 | 6 | 0 | 9 | 1 | 3 | 23 |
| callables_kwargs | 42 | 0 | 0 | 3 | 39 | 1 | 58 |
| callables_protocol | 17 | 2 | 0 | 7 | 8 | 6 | 34 |
| callables_subtyping | 32 | 32 | 0 | 0 | 0 | 26 | 34 |
| classes_classvar | 19 | 4 | 0 | 12 | 3 | 0 | 20 |
| classes_override | 7 | 5 | 0 | 1 | 1 | 0 | 7 |
| constructors_call_init | 5 | 2 | 2 | 0 | 1 | 8 | 4 |
| constructors_call_metaclass | 2 | 0 | 0 | 0 | 2 | 1 | 8 |
| constructors_call_new | 2 | 1 | 0 | 0 | 1 | 9 | 10 |
| constructors_call_type | 8 | 2 | 0 | 3 | 3 | 1 | 7 |
| constructors_callable | 12 | 0 | 0 | 0 | 12 | 0 | 22 |
| constructors_consistency | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| dataclasses_descriptors | 0 | 0 | 0 | 0 | 0 | 1 | 6 |
| dataclasses_final | 5 | 1 | 0 | 2 | 2 | 1 | 2 |
| dataclasses_frozen | 4 | 4 | 0 | 0 | 0 | 0 | 1 |
| dataclasses_hash | 4 | 2 | 0 | 2 | 0 | 4 | 13 |
| dataclasses_inheritance | 2 | 1 | 0 | 1 | 0 | 0 | 0 |
| dataclasses_kwonly | 3 | 3 | 0 | 0 | 0 | 0 | 0 |
| dataclasses_match_args | 1 | 0 | 0 | 1 | 0 | 0 | 5 |
| dataclasses_order | 1 | 0 | 0 | 1 | 0 | 0 | 2 |
| dataclasses_postinit | 4 | 4 | 0 | 0 | 0 | 4 | 0 |
| dataclasses_slots | 5 | 1 | 0 | 1 | 3 | 2 | 3 |
| dataclasses_transform_class | 6 | 0 | 0 | 0 | 6 | 0 | 9 |
| dataclasses_transform_converter | 9 | 0 | 0 | 0 | 9 | 2 | 6 |
| dataclasses_transform_field | 2 | 0 | 0 | 0 | 2 | 5 | 6 |
| dataclasses_transform_func | 6 | 0 | 0 | 0 | 6 | 0 | 7 |
| dataclasses_transform_meta | 6 | 0 | 0 | 1 | 5 | 0 | 8 |
| dataclasses_usage | 12 | 11 | 0 | 0 | 1 | 14 | 6 |
| directives_assert_type | 7 | 2 | 5 | 0 | 0 | 0 | 0 |
| directives_cast | 3 | 2 | 0 | 1 | 0 | 2 | 1 |
| directives_deprecated | 12 | 8 | 0 | 3 | 1 | 3 | 4 |
| directives_disjoint_base | 8 | 0 | 0 | 7 | 1 | 0 | 8 |
| directives_no_type_check | 1 | 0 | 0 | 0 | 1 | 0 | 2 |
| directives_reveal_type | 2 | 0 | 0 | 0 | 2 | 0 | 1 |
| directives_type_checking | 0 | 0 | 0 | 0 | 0 | 2 | 0 |
| directives_type_ignore | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| directives_type_ignore_file1 | 0 | 0 | 0 | 0 | 0 | 1 | 3 |
| directives_type_ignore_file2 | 1 | 1 | 0 | 0 | 0 | 0 | 3 |
| directives_version_platform | 3 | 1 | 0 | 0 | 2 | 1 | 0 |
| enums_behaviors | 3 | 0 | 2 | 0 | 1 | 0 | 4 |
| enums_definition | 1 | 0 | 0 | 0 | 1 | 0 | 8 |
| enums_expansion | 1 | 0 | 1 | 0 | 0 | 3 | 1 |
| enums_member_names | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| enums_member_values | 2 | 1 | 0 | 0 | 1 | 1 | 9 |
| enums_members | 7 | 0 | 0 | 5 | 2 | 1 | 19 |
| exceptions_context_managers | 0 | 0 | 0 | 0 | 0 | 6 | 0 |
| generics_base_class | 7 | 0 | 1 | 4 | 2 | 1 | 14 |
| generics_basic | 18 | 8 | 1 | 5 | 4 | 4 | 18 |
| generics_defaults | 6 | 0 | 0 | 4 | 2 | 4 | 19 |
| generics_defaults_referential | 7 | 0 | 0 | 7 | 0 | 5 | 17 |
| generics_defaults_specialization | 2 | 0 | 0 | 1 | 1 | 0 | 10 |
| generics_mixed_variance_inference | 3 | 0 | 0 | 3 | 0 | 0 | 4 |
| generics_paramspec_basic | 7 | 5 | 0 | 2 | 0 | 0 | 5 |
| generics_paramspec_components | 16 | 0 | 0 | 1 | 15 | 0 | 8 |
| generics_paramspec_semantics | 9 | 0 | 0 | 3 | 6 | 1 | 10 |
| generics_paramspec_specialization | 5 | 0 | 0 | 0 | 5 | 4 | 7 |
| generics_paramspec_variance | 22 | 10 | 3 | 2 | 7 | 18 | 13 |
| generics_scoping | 14 | 6 | 2 | 4 | 2 | 0 | 5 |
| generics_self_advanced | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| generics_self_attributes | 2 | 0 | 0 | 0 | 2 | 0 | 1 |
| generics_self_basic | 3 | 2 | 0 | 1 | 0 | 3 | 0 |
| generics_self_protocols | 2 | 0 | 0 | 0 | 2 | 1 | 1 |
| generics_self_usage | 11 | 3 | 0 | 5 | 3 | 5 | 4 |
| generics_syntax_compatibility | 2 | 0 | 0 | 2 | 0 | 0 | 2 |
| generics_syntax_declarations | 10 | 5 | 0 | 3 | 2 | 1 | 17 |
| generics_syntax_infer_variance | 18 | 2 | 2 | 14 | 0 | 1 | 11 |
| generics_syntax_scoping | 7 | 0 | 0 | 3 | 4 | 0 | 11 |
| generics_type_erasure | 6 | 2 | 0 | 4 | 0 | 3 | 1 |
| generics_typevartuple_args | 8 | 0 | 0 | 0 | 8 | 0 | 8 |
| generics_typevartuple_basic | 14 | 1 | 0 | 4 | 9 | 0 | 12 |
| generics_typevartuple_callable | 1 | 1 | 0 | 0 | 0 | 1 | 6 |
| generics_typevartuple_concat | 0 | 0 | 0 | 0 | 0 | 0 | 8 |
| generics_typevartuple_overloads | 0 | 0 | 0 | 0 | 0 | 0 | 4 |
| generics_typevartuple_specialization | 6 | 0 | 0 | 3 | 3 | 3 | 27 |
| generics_typevartuple_unpack | 1 | 0 | 0 | 0 | 1 | 0 | 7 |
| generics_typevartuple_variance | 26 | 0 | 0 | 23 | 3 | 0 | 25 |
| generics_upper_bound | 4 | 1 | 1 | 0 | 2 | 0 | 3 |
| generics_variance | 13 | 0 | 1 | 4 | 8 | 3 | 40 |
| generics_variance_inference | 24 | 12 | 0 | 9 | 3 | 8 | 12 |
| historical_positional | 4 | 1 | 3 | 0 | 0 | 0 | 0 |
| literals_interactions | 4 | 4 | 0 | 0 | 0 | 5 | 4 |
| literals_literalstring | 9 | 3 | 2 | 2 | 2 | 0 | 3 |
| literals_parameterizations | 17 | 3 | 0 | 14 | 0 | 1 | 11 |
| literals_semantics | 4 | 3 | 0 | 0 | 1 | 0 | 4 |
| namedtuples_define_class | 15 | 11 | 1 | 2 | 1 | 2 | 11 |
| namedtuples_define_functional | 9 | 4 | 0 | 0 | 5 | 1 | 0 |
| namedtuples_type_compat | 2 | 2 | 0 | 0 | 0 | 2 | 1 |
| namedtuples_usage | 8 | 5 | 0 | 3 | 0 | 0 | 2 |
| narrowing_typeguard | 4 | 0 | 0 | 2 | 2 | 2 | 21 |
| narrowing_typeis | 9 | 5 | 0 | 1 | 3 | 2 | 22 |
| overloads_basic | 1 | 1 | 0 | 0 | 0 | 2 | 4 |
| overloads_consistency | 2 | 2 | 0 | 0 | 0 | 0 | 8 |
| overloads_definitions | 10 | 6 | 1 | 3 | 0 | 0 | 8 |
| overloads_evaluation | 4 | 4 | 0 | 0 | 0 | 20 | 9 |
| protocols_class_objects | 7 | 5 | 0 | 0 | 2 | 2 | 7 |
| protocols_definition | 22 | 6 | 2 | 1 | 13 | 4 | 40 |
| protocols_explicit | 6 | 3 | 1 | 0 | 2 | 0 | 16 |
| protocols_generic | 9 | 0 | 0 | 2 | 7 | 3 | 15 |
| protocols_merging | 6 | 1 | 0 | 0 | 5 | 1 | 3 |
| protocols_modules | 3 | 0 | 0 | 3 | 0 | 0 | 2 |
| protocols_recursive | 0 | 0 | 0 | 0 | 0 | 0 | 4 |
| protocols_runtime_checkable | 6 | 4 | 0 | 2 | 0 | 2 | 8 |
| protocols_self | 0 | 0 | 0 | 0 | 0 | 1 | 13 |
| protocols_subtyping | 7 | 3 | 0 | 0 | 4 | 2 | 7 |
| protocols_variance | 7 | 0 | 0 | 7 | 0 | 0 | 10 |
| qualifiers_annotated | 20 | 1 | 0 | 19 | 0 | 2 | 19 |
| qualifiers_final_annotation | 28 | 9 | 3 | 9 | 7 | 5 | 3 |
| qualifiers_final_decorator | 10 | 6 | 0 | 0 | 4 | 0 | 6 |
| specialtypes_any | 0 | 0 | 0 | 0 | 0 | 11 | 4 |
| specialtypes_never | 3 | 0 | 1 | 1 | 1 | 2 | 9 |
| specialtypes_none | 3 | 1 | 0 | 0 | 2 | 3 | 3 |
| specialtypes_promotions | 1 | 1 | 0 | 0 | 0 | 1 | 1 |
| specialtypes_sentinels | 3 | 0 | 0 | 0 | 3 | 1 | 1 |
| specialtypes_type | 9 | 0 | 0 | 6 | 3 | 3 | 18 |
| tuples_type_compat | 24 | 7 | 2 | 3 | 12 | 6 | 18 |
| tuples_type_form | 11 | 5 | 0 | 6 | 0 | 2 | 1 |
| tuples_unpacked | 5 | 0 | 0 | 4 | 1 | 0 | 10 |
| typeddicts_alt_syntax | 4 | 2 | 0 | 2 | 0 | 0 | 2 |
| typeddicts_class_syntax | 6 | 4 | 0 | 2 | 0 | 1 | 4 |
| typeddicts_extra_items | 27 | 1 | 0 | 8 | 18 | 0 | 36 |
| typeddicts_final | 0 | 0 | 0 | 0 | 0 | 1 | 2 |
| typeddicts_inheritance | 3 | 0 | 2 | 1 | 0 | 1 | 0 |
| typeddicts_operations | 11 | 2 | 0 | 2 | 7 | 1 | 1 |
| typeddicts_readonly | 6 | 0 | 2 | 0 | 4 | 0 | 4 |
| typeddicts_readonly_consistency | 7 | 7 | 0 | 0 | 0 | 5 | 3 |
| typeddicts_readonly_inheritance | 11 | 2 | 0 | 3 | 6 | 0 | 14 |
| typeddicts_readonly_kwargs | 1 | 0 | 0 | 0 | 1 | 0 | 4 |
| typeddicts_readonly_update | 1 | 0 | 0 | 1 | 0 | 0 | 3 |
| typeddicts_required | 4 | 0 | 0 | 4 | 0 | 6 | 2 |
| typeddicts_type_consistency | 9 | 8 | 0 | 1 | 0 | 1 | 5 |
| typeddicts_usage | 5 | 4 | 1 | 0 | 0 | 0 | 0 |
| typeforms_typeform | 16 | 0 | 0 | 4 | 12 | 0 | 19 |
| **total** (145 files) | 1130 | 309 | 42 | 335 | 444 | 317 | 1208 |
