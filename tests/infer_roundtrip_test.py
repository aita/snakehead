# SPDX-License-Identifier: MIT
"""Inference recovers the hints it was given (COMPILER.md, "Inference"): every program of
tests/cases and corpus, with its hints taken out, must get them back.

strip(P, units) is P with the hints of some units taken out, as a text edit that keeps comments
and line numbers (`ast` finds the spans; a span over several lines leaves backslash
continuations). A unit is a function or method (its parameter and return annotations and its
type parameters) or a local or field written inside a function (`x: T = v`, `self.x: T = v`)
whose value is a partial type (None, [], {}, list(), dict(), set()): what inference fills.
Kept: module and class level annotations (globals, dataclass and Protocol fields), the methods
of a Protocol, overloaded functions (their implementation's hints are the overloads' union), and
a local whose value gives its type (`x: float = 0` would be a widening, not an inference).

For each program P whose original passes `snakehead check`:

1. `snakehead check --show-inferred strip(P, all units)` must pass and print every hint taken out,
   each equal to the written one (up to `Optional`/`Union` spelling and union order).
2. Where the hints came back textually equal, `snakehead cpp` writes the same C++ for P and the
   stripped P, comments and place-named temporaries aside (as tests/infer_test.py checks).
   Where they came back equivalent but spelled otherwise (type parameters where the original
   was concrete, `Iterator[Y]` for `Generator[Y, None, None]`), the stripped P, built with --cc
   and run, must print what CPython prints for P. Type parameters renamed only are accepted.
3. If the whole program does not check without its hints, each unit is tried alone (the others
   keep their hints), so that a gap is named by the function or local inference cannot fill;
   the program itself is the gap only when every unit passes alone.

What inference cannot recover yet is listed in KNOWN_GAPS with its reason, keyed by the
program's path (it fails only as a whole) or path::UNIT, UNIT a function or method's qualified
name (it does not check without its hints, or some come back otherwise) or QUAL:target (a local
or field). A new gap fails the test, and so does a listed gap that no longer occurs, so that the
list shrinks. --print-gaps prints every gap met as a KNOWN_GAPS entry (the problem as its
reason), to start an edit of the list from.

    python tests/infer_roundtrip_test.py [--snakehead PATH] [--cc clang] [-j N] [-v] [--print-gaps] [--shard K/N] [FILE ...]
"""
from __future__ import annotations

import argparse
import ast
import os
import re
import subprocess
import sys
import tempfile
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

from corpus_test import PROGRAMS as CORPUS_PROGRAMS
from corpus_test import PY_ENV
from infer_test import code_lines
import shard
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent

# why inference cannot recover a hint yet ("by design": what inference writes on purpose)
BY_DESIGN_ANY = "by design: Any is never inferred, only written (SPEC.md 3.1)"
ANY_LOOKED_FOR = "by design: a hint of Any in dynamic code: inference writes what the name holds (docs/design/flow-types.md, 14)"
BY_DESIGN_NARROWED = "by design: what a comprehension keeps by `is Color.RED` is a list of that Literal, narrower than the hint (as mypy has it)"
BY_DESIGN_LITERAL = "by design: a Literal hint is narrower than the type inference gives the values passed"
BY_DESIGN_ENUM = "by design: an enum member passed where int/str is written (IntEnum/StrEnum): inference writes the enum"
BY_DESIGN_PROTOCOL = "by design: a Protocol parameter or result; inference writes the class the calls pass"
BY_DESIGN_BASE = "by design: a parameter hinted as a base class (BinaryIO, IO[str]) that the calls pass its subclasses for: inference writes the class the calls pass, or finds no one class"
NEXT_UNHINTED = "a class's __next__ without its result's hint: the hint gives the item type of the iteration over the class, which is needed before inference runs (Syntax.Iterclass)"
BY_DESIGN_ONE_INSTANCE = "by design: a generic hint whose function is called with one instance; inference writes that instance's concrete types"
BY_DESIGN_DYNAMIC = "by design: in a dynamic module a name without a hint may stay an Any"
BY_DESIGN_ABSTRACT = "by design: an abstract method's body (`...`, raise) gives no types; its hints declare what the overrides implement"
STORED_AS_ANY = "an unannotated parameter stored where Any is written: the type parameter inference writes for it cannot be stored as Any yet"
WITH_UNHINTED = "`with` on a class whose __enter__/__exit__ have no hints: they are never called directly, so never inferred (D7)"
GENERATOR_KINDS = "generators: send() values, return values, throw()/close() and yield from need a written Generator[Y, S, R] or Iterator[Y]"
POST_INIT = "__post_init__ is not filled before the run as __init__ is (-> None, its InitVar parameters)"
VARARGS = "*args and **kwargs parameters are not inferred"
NEVER_FILLED = "an empty dict nothing fills before it is read (the KeyError is the test): its types are the hint's alone"
RECURSION = "a recursive function whose every return is a recursive call"
DEFAULT_COMPUTED = "a parameter whose default is computed where the def runs (a module variable, a list): it needs a hint, which types the variable that holds it (Semantic.Def_defaults)"
LINKED_POSITIONS = "the calls need type parameters that link positions (tuples, Callables) in a way inference does not write"
GENERIC_CLASSES = "generic classes and bounds: methods written in the class's type parameters, or a bound inference cannot write"
PROTOCOL_CONFORMANCE = "a class checked against a Protocol before its methods' types are inferred"
MODULE_SPELLING = "a class imported both by name and through its module: inference writes module.Class"
NONE_CONDITION = "a T | None parameter tested by its truth: an instance the function is called with None for has a None as the condition"
THREAD_TARGETS = "a function only given to a Thread as its target or to a pool's submit() or map(), or what only it calls or fills: it is not inferred"
FUNCTION_VALUES = "a function passed as a value to a builtin (map, filter, sorted's key) before its parameters are known"
LOG_SINK = "a function, a list's append or a class given to snakehead.log as a sink, a step of pipe() or a stream, and never called: its types are asked for before it is inferred"
FUNCTION_VALUE_ONLY = "a function only passed as a value to a standard module's function (itertools.accumulate), never called: it is not inferred"
CALLED_BY_SORT = "a __lt__ only the runtime calls (sort, min), never the program: it is not inferred"
NEVER_CALLED = "a function the program never calls (its parameters name classes only imported for type checking, which it cannot make, or it is a template left uninstantiated): it is not inferred (D7)"
FORWARD_DEF = "a closure reading a def (or the list of closures) of its enclosing function that comes after it: the def's type must be written, as the later assignment gives the variable its type, so without its hints the read is labelled not supported"
NESTED_FUNCTIONS ="a nested function (a default from the enclosing scope, or a function value) inference does not fill"
MATCH_PATTERNS = "match class patterns on a parameter whose type is not yet known"
NARROWED_UNIONS = "a union, Optional or object hint the body narrows (isinstance, `is None`, match): inference writes the type the calls give, not the union"
PARTIAL_TYPES = "a partial local or field (None, an empty container) that no later use settles as the hint did"
PARTIAL_INTO_BOUND = "an empty list first passed to a generic function with a bound or constraints (heapq, bisect, functools.reduce): the bound is checked while the element type is still partial"
STD_ITERABLE_PARTIAL = "an empty list first passed to a standard module's non-generic Iterable[float] parameter (math.fsum): its element type is still partial where the list becomes an iterator"
PLACEHOLDER_USE = "a use the inference run cannot type yet: a value whose type is still a placeholder (an unannotated parameter or result) at that point"
LATE_FIELD_IN_OVERRIDE = "a late field an override assigns, called from a base's __init__ that a class above skips (item 6): with every hint stripped, the override is checked before its class's __init__ declares the field (each unit recovers alone)"
SKIPPED_INIT_ORDER = "a base whose __init__ a subclass skips or calls late (item 6): with the base __init__'s hints stripped, its fields are not declared when the subclass's __init__ is checked"
INT_FOR_FLOAT = "an int where the hint says float (numeric promotion: a default, argument or return of an int): inference writes int, or cannot join it with a float"
ALIAS_OF_NAMED_TYPE = "a hint written as an alias of a type named by one word (Score: TypeAlias = int, Target = Ship): inference writes the word, so that the alias does not rename every hint of that type"
ALIAS_UNREACHED = "a hint written as an alias the stripped program no longer uses (MaybeShip, Path): only the aliases the program reaches are declared, so inference writes the type, or another alias of it"
SUBCLASS_PARAMETER = "a parameter the calls pass a subclass and its base for, which the body assigns a base to: inference writes the subclass"
UNION_RESULTS = "returns of different types (int, str) where a union is written: inference does not join them into the union"
BASE_CLASS_PARAMETER = "a parameter hinted as a base class (BaseException) that every call passes one subclass for: inference writes the subclass"
BASE_CLASS_RESULT = "a result hinted as a base class (Base | None) where every return gives a subclass (a Sub parameter returned): inference writes the subclass"
FIELD_READ_BY_ROOT = "a field typed by an unannotated __init__ parameter, read in a function whose hints are all written: that function is a root, checked before any call of the constructor types the field, so the checker asks for the hint"
SUPER_UNHINTED = "super().m() of a base method without hints: the checker needs the base method's signature (annotate it), so it is not inferred yet"
CONTEXTMANAGER = "a @contextmanager function: its result annotation (Iterator[T]) gives the yield type, which its rewrite into a generator and a _GeneratorContextManager[T] needs before inference runs (Syntax.Ctxmgr, C7)"
DECORATORS = "a decorator or a function it decorates: a decorator's Callable hints say which form it has (written into the function, or a value) and give the types its function is applied at, which its rewrite needs before inference runs (Syntax.Decorate); an unannotated one is mypy's untyped decorator"
VARIADIC_TUPLE = "by design: a tuple[T, ...] parameter every call passes a tuple of one length for: inference writes that tuple's type"
SHORTER_CALLABLE = "a function with default values passed where a Callable of fewer parameters is written: without its hints it is a function value of a different arity (labelled not supported yet); a nested def's parameters are not inferred from its default, and an empty list it is appended to takes the def's whole type, as mypy's would"
NE_OBJECT = "__ne__'s other: inference writes object (object.__ne__'s), which only __eq__ takes (narrowed to its class); a __ne__ needs its hint"
OVERRIDE_DEFAULTS_UNHINTED = "an override family whose default values differ: its methods' trampolines copy their signatures, so Snakehead needs the hints (rejected without them, labelled not supported yet)"
ALIASED_IMPORT = "a hint naming a type imported `as` another name (Future as F): inference writes the type's own name, which the module does not bind"
DYNAMIC_MODULE = "by design: a module of dynamic code (`# snakehead: dynamic`, SPEC.md 3.2): a name left unannotated there is an Any, so a stripped hint gives an Any, never an inferred type"
BOOL_INT_JOIN = "a bool and an int meeting in a function without its hints (a parameter inferred from call sites that give a bool and an int): inference does not join them as a constrained type parameter does, so the comparison or the operation is rejected"
REFLECTION_ONLY = "a method reached only by name through reflection (reflect.method, getattr, a name list), never called directly: it is not inferred"
BY_DESIGN_RAISE_ONLY = "by design: a body that only raises gives no result type (inference writes None); its hint declares what a caller reads"
BY_DESIGN_TYPE_VALUE = "by design: a type[...] parameter called with one class; inference writes that class, not the base the hint names"

INTO_DYNAMIC = "a value given to a dynamic module's Any parameter: only its hint says that its items are boxed (dict[str, Any], list[Any]), so inference types it by its items, which no Any holds"
LOOPED_FUNCTIONS = "functions called through a loop over a tuple or a list of them: the loop's element type is asked for before their results are inferred"
SELF_HINT = "a Self hint: inference writes the class the method is written in, which a use of a subclass's result (`Circle(1).set_scale(2).set_radius(3)`), or a result of another method with a written Self, does not fit"
PROPERTY_SETTER = "a property with a setter: an assignment to it is no call inference follows, so its setter needs hints, and its getter is not inferred apart from it"
WIDER_OVERRIDE = "a family of overrides of different signatures (Hir.bridges): what a method takes and gives beyond the others' is only in its own hints, and inference types a family as one"
OBJECT_PARAMETER = "by design: a parameter hinted object (__contains__'s): inference writes the type the calls pass"
UNCALLED = "a function the program never calls, or calls only with arguments that do not fit (CPython raises TypeError): it is not inferred (D7)"
INIT_CALLED_LATER = "an __init__ whose field is read, or whose class is passed on, where the checker comes before the first call that would fill its parameters"
HIDDEN_NUMBER = "the C++ differs only in a hidden local's number, which counts the variables declared so far: a module variable that inference writes a hint for is declared before the top is checked"
PARTIAL_BY_WALRUS = "a local that starts as None and gets its value from an assignment expression: only an assignment statement settles its type"

VALUE_STRUCT_INSTANCE = "a parameter the calls pass a class and a frozen dataclass held by value for: inference writes a type parameter, whose instance for the value struct is written with const T& where the template has T, and the C++ does not compile"

OVERRIDDEN_OPERATOR = "an operator applied where its override further down has no hints: the call is checked first"

STAR_ARGUMENT = "a function called with a * argument: how many arguments a call of it gives is known only when it runs, so inference does not follow the call"

ORDER_UNHINTED = "a comparison method without its hints: a class meets Ordered, and total_ordering writes the others, only from methods whose types are known"
POST_INIT = "a __post_init__ whose result is not written: the checker asks for `-> None`"
DUNDER_ANY = "by design: an __eq__ whose other is hinted Any: inference writes object"
TYPE_AS_CALLABLE = "a type (int, float, a class) passed as a function: without the Callable hint the parameter is a type[...] value"
READ_ONLY_PARAMETER = "a parameter hinted Iterable, Sequence or Mapping: inference writes the one container type a call passes, and cannot join two"
SLICE_HINT = "the hint is what names slice in the module: without it no slice object is made for o[a:b]"
BY_DESIGN_CALLABLE = "by design: a Callable parameter that the calls pass an object with a __call__ for: inference writes the object's class"

NEW_TYPE = "by design: a NewType's value read back: inference writes its base"
NEVER_RETURNS = "a function that only raises, whose result is Never: inference gives None, and what calls it needs the hint to know that it ends there"
OLD_NAMES = "by design: a hint in typing's older or wider names (List[int], LiteralString, Generator[int]): inference writes the type's own"
RESULT_INSIDE_EXPRESSION = "a recursive function whose own result is read inside its body (sum() of it, a local it is assigned to): without the hint the type is not known there, and the check says so in its own words"
CALLED_IN_CONDITIONAL = "a recursive function whose one return is a conditional expression with the recursive call: no return settles the result"
FIELD_OF_OWN_CLASS = "a field of the class's own type (a linked list): the calls give None and the class, and without the hint the field's type is unknown"
REPLACE_OF_ANY = "in a dynamic module a parameter without its hint is an Any, and replace() takes no Any: the hint says it is the dataclass"

WRITTEN_ITERABLE = "an Iterable is written, and inference gives the Iterator it is"
WIDER_TUPLES = "the callers give tuples of narrower items than the tuple written"

# key (see the docstring) -> why inference cannot recover it yet
INNER_NAME = "a class defined inside a class, written by its bare name in the body around it: inference writes A.B, the same class"
KNOWN_GAPS: dict[str, str] = {
    "tests/cases/generic_base_override_bare.py::Base.__init__": GENERIC_CLASSES,
    **{f"tests/cases/str_equal.py::{f}": "a parameter given None, an int and a str is of one of them at each call: comparing two such types is refused" for f in ("maybe", "three", "optionals")},
    "tests/cases/dynamic_list_narrowed.py::change": DYNAMIC_MODULE,
    "tests/cases/dynamic_list_narrowed.py::heaps:h": DYNAMIC_MODULE,
    "tests/cases/dynamic_tuples_put.py::main:nested": DYNAMIC_MODULE,
    "tests/cases/generic_base_override_bare.py::Base.__init__:self.xs": GENERIC_CLASSES,
    "tests/cases/generic_base_override_bare.py::Base._put": GENERIC_CLASSES,
    "tests/cases/generic_base_override_bare.py::Pairs.shown": GENERIC_CLASSES,
    "tests/cases/generic_base_override_bare.py::Pairs.text": GENERIC_CLASSES,
    "tests/cases/match_many_tuples.py::which": "a match of a union by tuples: the calls give no one type",
    "tests/cases/dynamic_iterator_any.py::total": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::first": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::some": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::Reader.__init__": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::Reader.line": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::back": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::first_or": BY_DESIGN_ANY,
    "tests/cases/dynamic_iterator_any.py::two": BY_DESIGN_ANY,
    "tests/cases/yield_into_places.py::acc": GENERATOR_KINDS,
    "tests/cases/yield_into_places.py::inner": GENERATOR_KINDS,
    "tests/cases/yield_into_places.py::outer": GENERATOR_KINDS,
    "tests/cases/yield_into_places.py::captured": GENERATOR_KINDS,
    "tests/cases/yield_into_places.py::result": GENERATOR_KINDS,
    "tests/cases/union_numbers.py::Vec.__add__": "a method that an operator of a union reaches: no call gives its operand",
    "tests/cases/union_numbers.py::total": "a list display of ints and floats is no list[int | float] without the hint",
    "tests/cases/union_numbers.py::half": "by design: an int given where a float is written: inference writes the union",
    "tests/cases/dynamic_any_hints.py::Vec.__init__": ANY_LOOKED_FOR,
    "tests/cases/dynamic_any_hints.py::Vec.dot": ANY_LOOKED_FOR,
    "tests/cases/dynamic_any_hints.py::Vec.scaled": ANY_LOOKED_FOR,
    "tests/cases/dynamic_any_hints.py::anything": ANY_LOOKED_FOR,
    "tests/cases/dynamic_any_hints.py::total": ANY_LOOKED_FOR,
    "tests/cases/quick_loops.py": "Loud.__setitem__ overrides a method that the module calls: with every hint stripped its types cannot be inferred there yet (each unit recovers alone)",
    "tests/cases/override_more_forms.py::Node.visit": WIDER_OVERRIDE,
    "tests/cases/override_more_forms.py::Node.size": WIDER_OVERRIDE,
    "tests/cases/override_more_forms.py::Total.visit": WIDER_OVERRIDE,
    "tests/cases/override_more_forms.py::Total.size": WIDER_OVERRIDE,
    "tests/cases/override_more_forms.py::Total.text": WIDER_OVERRIDE,
    "tests/cases/override_more_forms.py::Loud.size": WIDER_OVERRIDE,
    "tests/cases/typing_checker_rules.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/typing_checker_rules.py::stop": NEVER_RETURNS,
    "tests/cases/typing_checker_rules.py::types": NARROWED_UNIONS,
    "tests/cases/module_var_narrowed.py::put": "a call that gives None alone",
    "tests/cases/module_var_declared.py": INIT_CALLED_LATER,
    "tests/cases/module_var_narrowed_steps.py::Putting.__exit__": WITH_UNHINTED,
    "tests/cases/generator_iterable.py::Tree.__init__": PARTIAL_TYPES,
    "tests/cases/generator_iterable.py::Tree.walk": RECURSION,
    "tests/cases/generator_iterable.py::lines": WRITTEN_ITERABLE,
    "tests/cases/generator_iterable.py::pairs": WRITTEN_ITERABLE,
    "tests/cases/generator_iterable.py::total": WRITTEN_ITERABLE,
    "tests/cases/generator_iterable.py::none": WRITTEN_ITERABLE,
    "tests/cases/dataclass_post_init_fields.py::Post.__post_init__": POST_INIT,
    "tests/cases/dataclass_post_init_fields.py::Branches.__post_init__": POST_INIT,
    "tests/cases/dataclass_post_init_fields.py::ByMethod.__post_init__": POST_INIT,
    "tests/cases/dataclass_post_init_fields.py::Base.__post_init__": POST_INIT,
    "tests/cases/dataclass_post_init_fields.py::Order.__post_init__": POST_INIT,
    "tests/cases/dataclass_post_init_fields.py::Ranked.__post_init__": POST_INIT,
    "tests/cases/empty_constructors.py::label": "a default computed where the def runs (`x=str()`) needs the parameter's type",
    "tests/cases/if_covers_every_value.py::lit": "a str without its Literal: the tests of two values do not cover it",
    "tests/cases/if_covers_every_value.py::union": NARROWED_UNIONS,
    "tests/cases/if_covers_every_value.py::never": NEVER_RETURNS,
    "tests/cases/if_covers_every_value.py::with_own_never": NARROWED_UNIONS,
    "tests/cases/if_covers_every_value.py::Node.__init__": NARROWED_UNIONS,
    "tests/cases/if_covers_every_value.py::shared": NARROWED_UNIONS,
    "tests/cases/if_covers_every_value.py::optional": "a result is inferred without the tests that cover every value: the end of the function gives None",
    "tests/cases/if_covers_every_value.py::through": PARTIAL_TYPES,
    "tests/cases/init_fields_in_branches.py::Tag.__init__": "the callers give a str or None apart, and the field is the join of what each stores",
    "tests/cases/init_fields_in_branches.py::Child.__init__": "the callers give a str or None apart, and the field is the join of what each stores",
    "tests/cases/init_fields_in_branches.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/init_fields_in_branches.py::Either.__init__": "a class's type parameter is inferred from the hints of its __init__",
    "tests/cases/init_fields_in_branches.py::Pair.__init__": "a call that gives None alone: what is unpacked where it is not None has no type",
    "tests/cases/isinstance_after_call.py::Node.__init__": NARROWED_UNIONS,
    "tests/cases/isinstance_after_call.py::shared": NARROWED_UNIONS,
    "tests/cases/isinstance_after_call.py::Tree.__init__": FIELD_OF_OWN_CLASS,
    "tests/cases/tuple_wider_items.py::shown": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::total": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::sounds": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::ints": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::some": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::keys": WIDER_TUPLES,
    "tests/cases/tuple_wider_items.py::wide": WIDER_TUPLES,
    "tests/cases/raise_from_order.py::f": "the callers give a KeyError or None: a narrower type than the one written",
    "tests/cases/raise_from_order.py::k": "the callers give a KeyError or None: a narrower type than the one written",
    "tests/cases/dynamic_override_defaults.py::of_a": "every caller gives a B, a narrower class than the one written",
    "tests/cases/log_dynamic_stored.py::keep": DYNAMIC_MODULE,
    "tests/cases/dynamic_tuples_put.py::main:nested": DYNAMIC_MODULE,
    "tests/cases/dynamic_yield_from_iter.py::Tree.__iter__": DYNAMIC_MODULE,
    "tests/cases/dynamic_yield_from_iter.py::Loud.__iter__": DYNAMIC_MODULE,
    "tests/cases/dynamic_yield_from_iter.py::sent": DYNAMIC_MODULE,
    "tests/cases/dynamic_yield_from_iter.py::always": DYNAMIC_MODULE,
    "tests/cases/released_int_shapes.py::anyf": NARROWED_UNIONS,
    "tests/cases/released_int_shapes.py::gen": "without its hint a generator is an Iterator, whose yield has no value",
    "tests/cases/gc_freeze.py::names": NARROWED_UNIONS,
    "tests/cases/gc_freeze_protocol.py::Bag.size": PROTOCOL_CONFORMANCE,
    "tests/cases/gc_freeze_protocol.py::Rope.size": PROTOCOL_CONFORMANCE,
    "tests/cases/dynamic_declined_by_name.py::T.__eq__": DYNAMIC_MODULE,
    "tests/cases/dynamic_declined_by_name.py::T.__lt__": DYNAMIC_MODULE,
    "tests/cases/dynamic_declined_by_name.py::M.__le__": DYNAMIC_MODULE,
    "tests/cases/gc_long_lists.py::total": RESULT_INSIDE_EXPRESSION,
    "tests/cases/generator_closed_at_collect.py::C.__exit__": WITH_UNHINTED,
    "tests/cases/generator_closed_at_collect.py::g": GENERATOR_KINDS,
    "tests/cases/generator_closed_at_collect.py::deep": RESULT_INSIDE_EXPRESSION,
    "tests/cases/nan_containers.py::half": DECORATORS,
    "tests/cases/nan_containers.py::pair": DECORATORS,
    "tests/cases/nan_containers_dynamic.py::half": DYNAMIC_MODULE,
    "tests/cases/nan_containers_dynamic.py::pair": DYNAMIC_MODULE,
    "tests/cases/nan_order.py::less": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/nan_order.py::main:h": PARTIAL_INTO_BOUND,
    "tests/cases/print_before_raise.py::out": UNCALLED,
    "tests/cases/unhashable_below_hashed.py::A.__add__": UNCALLED,
    "tests/cases/value_classes_held.py::Setter.y": PROPERTY_SETTER,
    "tests/cases/value_classes_kept.py::Next.__init__": FIELD_OF_OWN_CLASS,
    "tests/cases/value_classes_kept.py::pick": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/value_classes_kept.py::named": BY_DESIGN_PROTOCOL,
    "tests/cases/value_classes_kept.py::through": OBJECT_PARAMETER,
    "tests/cases/isinstance_generic_below.py::Base.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::Sub.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::Fixed.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::Lst.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::Fn.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::G.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic_below.py::num": FUNCTION_VALUES,
    "tests/cases/isinstance_generic_below.py::kind": NARROWED_UNIONS,
    "tests/cases/abstract_class_methods.py::A.make": BY_DESIGN_ABSTRACT,
    "tests/cases/abstract_class_methods.py::A.p": BY_DESIGN_ABSTRACT,
    "tests/cases/abstract_class_methods.py::A.s": BY_DESIGN_ABSTRACT,
    "tests/cases/dynamic_declined_by_name.py::T.__eq__": BY_DESIGN_DYNAMIC,
    "tests/cases/dynamic_declined_by_name.py::T.__lt__": BY_DESIGN_DYNAMIC,
    "tests/cases/dynamic_declined_by_name.py::M.__le__": BY_DESIGN_DYNAMIC,
    "tests/cases/dyn_eq_object.py::Named.__eq__": BY_DESIGN_DYNAMIC,
    "tests/cases/dyn_eq_object.py::Named.__hash__": BY_DESIGN_DYNAMIC,
    "tests/cases/dyn_eq_object.py::Louder.__eq__": BY_DESIGN_DYNAMIC,
    "tests/cases/dyn_eq_object.py::Louder.__hash__": BY_DESIGN_DYNAMIC,
    "tests/cases/dyn_eq_object.py::Declines.__eq__": BY_DESIGN_DYNAMIC,
    "tests/cases/log_values_raise.py::Leaves.__repr__": BY_DESIGN_RAISE_ONLY,
    "tests/cases/log_values_raise.py::Fails.__repr__": BY_DESIGN_RAISE_ONLY,
    "tests/cases/iterators_after_arguments.py::It.__next__": NEXT_UNHINTED,
    "tests/cases/values_not_read.py::f": NARROWED_UNIONS,
    "tests/cases/element_errors.py::tup": VARIADIC_TUPLE,
    "tests/cases/element_errors.py::one:none": NEVER_FILLED,
    "tests/cases/generator_finally_delegates.py::Log.__exit__": WITH_UNHINTED,
    "tests/cases/generator_finally_delegates.py::outer": GENERATOR_KINDS,
    "tests/cases/exception_args_kinds.py::fail:d": PARTIAL_TYPES,
    "tests/cases/gc_freeze.py::names": PARTIAL_TYPES,
    "tests/cases/gc_freeze_protocol.py::Bag.size": PROTOCOL_CONFORMANCE,
    "tests/cases/gc_freeze_protocol.py::Rope.size": PROTOCOL_CONFORMANCE,
    "tests/cases/jobs_result_kept.py::broken": BY_DESIGN_RAISE_ONLY,
    "tests/cases/log_values.py::held": BY_DESIGN_ANY,
    "tests/cases/thread_pool.py::slow": THREAD_TARGETS,
    "tests/cases/thread_pool.py::boom": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::note": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::six": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::nap": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::item": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::deep": THREAD_TARGETS,
    "tests/cases/thread_pool_calls.py::Pooled.times": THREAD_TARGETS,
    "tests/cases/os_pread.py::shown": UNION_RESULTS,
    "tests/cases/std_compressed_files.py::reading": BY_DESIGN_PROTOCOL,
    "tests/cases/std_csv_sniffer.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/std_lzma.py::chain": NARROWED_UNIONS,
    "tests/cases/std_sqlite3.py::show": BY_DESIGN_ANY,
    "tests/cases/std_sqlite3.py::values_of": BY_DESIGN_ANY,
    "tests/cases/std_sqlite3.py::nothing": FUNCTION_VALUES,
    "tests/cases/std_sqlite3.py::parameters_that_use": BY_DESIGN_ANY,
    "tests/cases/std_sqlite3.py::lengths": FUNCTION_VALUES,
    "tests/cases/std_sqlite3.py::factories:kept": MODULE_SPELLING,
    "tests/cases/std_zstd.py::options": BY_DESIGN_ENUM,
    "tests/cases/nested_classes.py::Tree.__init__:self.root": PARTIAL_TYPES,
    "tests/cases/nested_classes.py::Tree.add": INNER_NAME,
    "tests/cases/nested_classes.py::Tree.single": INNER_NAME,
    "tests/cases/nested_classes.py::Shape.origin": INNER_NAME,
    "tests/cases/nested_classes.py::Shape.Kind.label": PLACEHOLDER_USE,
    "tests/cases/nested_classes.py::Shape.Point.label": PROTOCOL_CONFORMANCE,
    "tests/cases/nested_classes.py::Shape.Box.__init__": GENERIC_CLASSES,
    "tests/cases/nested_classes.py::Shape.__init__": BASE_CLASS_PARAMETER,
    "tests/cases/nested_classes.py::label": BY_DESIGN_PROTOCOL,
    "tests/cases/log_dynamic.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_dynamic.py::keep": LOG_SINK,
    "tests/cases/log_limits.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_limits.py::deep:d": PARTIAL_TYPES,
    "tests/cases/log_limits.py::deep:seen": LOG_SINK,
    "tests/cases/log_limits.py::levels:kept": LOG_SINK,
    "tests/cases/log_limits.py::nested": BY_DESIGN_ANY,
    "tests/cases/log_limits.py::nested:x": BY_DESIGN_ANY,
    "tests/cases/log_limits.py::own": LOG_SINK,
    "tests/cases/log_bind.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_colors.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_inject.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_levels.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_pipe.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_pipe.py::adds": LOG_SINK,
    "tests/cases/log_pipe.py::breaks": LOG_SINK,
    "tests/cases/log_pipe.py::no_peer": LOG_SINK,
    "tests/cases/log_pipe.py::unchanged": LOG_SINK,
    "tests/cases/log_sinks.py::Counter.count": LOG_SINK,
    "tests/cases/log_sinks.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_sinks.py::kinds:kept": LOG_SINK,
    "tests/cases/log_sinks.py::raising.bad": LOG_SINK,
    "tests/cases/log_sinks.py::raising.logs": LOG_SINK,
    "tests/cases/log_sinks.py::standard:kept": LOG_SINK,
    "tests/cases/log_sinks.py::tees:kept": LOG_SINK,
    "tests/cases/log_values.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/log_values.py::either": UNION_RESULTS,
    "tests/cases/callable_objects.py::Add.__call__": FUNCTION_VALUES,
    "tests/cases/callable_objects.py::Holder.__init__": BY_DESIGN_CALLABLE,
    "tests/cases/callable_objects.py::apply": BY_DESIGN_CALLABLE,
    "tests/cases/callable_objects.py::either": NARROWED_UNIONS,
    "tests/cases/callable_objects_kinds.py::Op.__call__": BY_DESIGN_ABSTRACT,
    "tests/cases/callable_objects_kinds.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/callable_objects_kinds.py::Box.__call__": GENERIC_CLASSES,
    "tests/cases/callable_objects_kinds.py::Box.get": GENERIC_CLASSES,
    "tests/cases/callable_objects_kinds.py::each": BY_DESIGN_CALLABLE,
    "tests/cases/callable_objects_kinds.py::Dbl.__call__": FUNCTION_VALUES,
    "tests/cases/class_slots.py::Shape.area": BY_DESIGN_ABSTRACT,
    "tests/cases/class_slots.py::Node.__init__": GENERIC_CLASSES,
    "tests/cases/memoryview_bytes.py::error": OBJECT_PARAMETER,
    "tests/cases/memoryview_cast.py::error": OBJECT_PARAMETER,
    "tests/cases/struct_memoryview.py::error": OBJECT_PARAMETER,
    "tests/cases/std_mmap.py::error": OBJECT_PARAMETER,
    "tests/cases/mmap_unix.py::error": OBJECT_PARAMETER,
    "tests/cases/match_object_sequences.py::shown": OBJECT_PARAMETER,
    "tests/cases/match_object_sequences.py::kind": OBJECT_PARAMETER,
    "tests/cases/match_object_sequences.py::walk": BY_DESIGN_ANY,
    "tests/cases/namedtuple_as_object.py::n": OBJECT_PARAMETER,
    "tests/cases/namedtuple_as_object.py::first": OBJECT_PARAMETER,
    "tests/cases/slice_annotation.py::Row.__getitem__": SLICE_HINT,
    "tests/cases/slice_objects.py::Row.__getitem__": NARROWED_UNIONS,
    "tests/cases/slice_objects.py::Row.__setitem__": NARROWED_UNIONS,
    "tests/cases/union_methods.py::A.show": VARARGS,
    "tests/cases/union_methods.py::B.show": VARARGS,
    "tests/cases/union_methods.py::make": UNION_RESULTS,
    "tests/cases/union_methods.py::kinds": NARROWED_UNIONS,
    "tests/cases/union_methods.py::text": NARROWED_UNIONS,
    "tests/cases/union_methods.py::both": NARROWED_UNIONS,
    "tests/cases/union_methods.py::emptied": NARROWED_UNIONS,
    "tests/cases/union_methods.py::last": NARROWED_UNIONS,
    "tests/cases/union_methods.py::one": NARROWED_UNIONS,
    "tests/cases/union_methods.py::Pair.__init__": NARROWED_UNIONS,
    "tests/cases/io_binary.py::total": BY_DESIGN_BASE,
    "tests/cases/io_in_scope.py::Job.path": PROTOCOL_CONFORMANCE,
    "tests/cases/io_in_scope.py::new_dir": MODULE_SPELLING,
    "tests/cases/io_text.py::shout": BY_DESIGN_BASE,
    "tests/cases/iterator_classes.py::Count.__next__": SUPER_UNHINTED,
    "tests/cases/iterator_classes.py::Doubled.__next__": NEXT_UNHINTED,
    "tests/cases/iterator_classes.py::Lines.__iter__": BY_DESIGN_PROTOCOL,
    "tests/cases/iterator_classes.py::Lines.__next__": NEXT_UNHINTED,
    "tests/cases/iterator_classes.py::Broken.__next__": NEXT_UNHINTED,
    "tests/cases/os_errors.py::name": BY_DESIGN_ANY,
    "tests/cases/os_files.py::Named.__fspath__": PROTOCOL_CONFORMANCE,
    "tests/cases/os_files.py::name_of": MODULE_SPELLING,
    "tests/cases/os_path.py::main:none": PARTIAL_TYPES,
    "tests/cases/std_shutil.py::copy_there": FUNCTION_VALUE_ONLY,
    "tests/cases/std_shutil.py::failed": FUNCTION_VALUE_ONLY,
    "tests/cases/protocol_or_str.py::Here.__fspath__": SUPER_UNHINTED,
    "tests/cases/protocol_or_str.py::path_of": NARROWED_UNIONS,
    "tests/cases/protocol_or_str.py::second": BY_DESIGN_PROTOCOL,
    "tests/cases/heap_figures_threads.py::work": THREAD_TARGETS,
    "tests/cases/heap_figures.py::Node.__init__:self.next": PARTIAL_TYPES,
    "tests/cases/heap_figures.py::total": PARTIAL_TYPES,
    "tests/cases/order_reflected.py::made": "a conditional expression of a class and its base, which only the result's hint joins",
    "tests/cases/order_reflected.py::main:heap": PARTIAL_INTO_BOUND,
    "tests/cases/heapq_raising.py::Job.__init__": INIT_CALLED_LATER,
    "tests/cases/overload_shadowed.py::count.told": NARROWED_UNIONS,
    "tests/cases/eq_declined.py::Draft.__init__": PARTIAL_TYPES,
    "tests/cases/union_family_equal.py::make": UNION_RESULTS,
    "tests/cases/union_family_equal.py::maybe": UNION_RESULTS,
    "tests/cases/int_from_bytes.py::order": BY_DESIGN_LITERAL,
    "tests/cases/ordered_objects.py::Version.__lt__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Version.__le__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Version.__gt__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Version.__ge__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Strict.__lt__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Strict.__le__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Strict.__gt__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::Strict.__ge__": CALLED_BY_SORT,
    "tests/cases/ordered_objects.py::largest": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::largest_by": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::smallest": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::Sorted.add": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::Sorted.top": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::Range.__init__": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::Range.has": GENERIC_CLASSES,
    "tests/cases/ordered_objects.py::same": VALUE_STRUCT_INSTANCE,
    "tests/cases/snakehead_types.py::Quiet.__enter__": WITH_UNHINTED,
    "tests/cases/snakehead_types.py::pick": UNION_RESULTS,
    "tests/cases/snakehead_types.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/heapq_objects_expression.py::H.__init__:self.items": PARTIAL_TYPES,
    "tests/cases/round_default_overridden.py::A.__round__": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/eq_declined_dropped.py::Asking.ask": OBJECT_PARAMETER,
    "tests/cases/eq_declined_dropped.py::Draft.__init__": PARTIAL_TYPES,
    "tests/cases/eq_declined_finally.py": PARTIAL_TYPES,
    "tests/cases/eq_declined_finally.py::Caught.__init__": NARROWED_UNIONS,
    "tests/cases/eq_declined_super.py::Draft.__init__": PARTIAL_TYPES,
    "tests/cases/star_args_derived.py::chorus": STAR_ARGUMENT,
    "tests/cases/star_args_derived.py::kept": STAR_ARGUMENT,
    "tests/cases/star_args_derived.py::passed_on": STAR_ARGUMENT,
    "tests/cases/star_args_derived.py::Zoo.__init__": STAR_ARGUMENT,
    "tests/cases/dict_hash_once.py::main:log": PARTIAL_TYPES,
    "tests/cases/any_bytes.py::row": BY_DESIGN_ANY,
    "tests/cases/any_bytes.py::execute": BY_DESIGN_ANY,
    "tests/cases/any_bytes.py::execute:out": BY_DESIGN_ANY,
    "tests/cases/comprehension_none.py::Box.size": PROTOCOL_CONFORMANCE,
    "tests/cases/comprehension_none.py::make": PARTIAL_TYPES,
    "tests/cases/comprehension_none.py::count": PARTIAL_TYPES,
    "tests/cases/comprehension_none.py::twice": FUNCTION_VALUES,
    "tests/cases/function_values_in_comprehension.py::Task.__init__": INIT_CALLED_LATER,
    "tests/cases/bound_method_of_field.py::Inner.ask": FUNCTION_VALUES,
    "tests/cases/int_constants.py::obj": NARROWED_UNIONS,
    "tests/cases/dict_hash_once.py::main:none": PARTIAL_TYPES,
    "tests/cases/star_args_order.py::join": STAR_ARGUMENT,
    "tests/cases/star_args_order.py::ended": STAR_ARGUMENT,
    "tests/cases/star_args_order.py::only": STAR_ARGUMENT,
    "tests/cases/star_args_order.py::total": STAR_ARGUMENT,
    "tests/cases/star_args_order.py::Row.__init__": STAR_ARGUMENT,
    "tests/cases/star_args_order.py::Row.with_": STAR_ARGUMENT,
    "tests/cases/dynamic_exit_any.py::M.__exit__": DYNAMIC_MODULE,
    "tests/cases/dynamic_exit_any.py::T.__exit__": DYNAMIC_MODULE,
    "tests/cases/exit_returns_int.py::Tries.__exit__": WITH_UNHINTED,
    "tests/cases/exit_returns_int.py::Text.__exit__": WITH_UNHINTED,
    "tests/cases/exit_returns_int.py::Items.__exit__": WITH_UNHINTED,
    "tests/cases/int_text_pieces.py::boom": BY_DESIGN_RAISE_ONLY,
    "tests/cases/int_text_pieces.py::g": NARROWED_UNIONS,
    "tests/cases/eq_of_fields.py::Own.__init__": PLACEHOLDER_USE,
    "tests/cases/eq_of_fields.py::L.__init__:self.head": PARTIAL_TYPES,
    "tests/cases/eq_of_fields.py::go": NARROWED_UNIONS,
    "tests/cases/dynamic_bytes.py::join_typed": DYNAMIC_MODULE,
    "tests/cases/dynamic_bytes.py::opt": DYNAMIC_MODULE,
    "tests/cases/dynamic_bytes.py::either": DYNAMIC_MODULE,
    "tests/cases/dynamic_bytes.py::rest": DYNAMIC_MODULE,
    "tests/cases/dynamic_bytes_basics.py::g": DYNAMIC_MODULE,
    "tests/cases/union_bytes.py::many": NARROWED_UNIONS,
    "tests/cases/union_bytes.py::H.__init__:self.data": PARTIAL_TYPES,
    "tests/cases/declared_types_kept.py::Grid.__init__:self.by": PARTIAL_TYPES,
    "tests/cases/declared_types_kept.py::Grid.__init__:self.opt": PARTIAL_TYPES,
    "tests/cases/declared_types_kept.py::Grid.__init__:self.sets": PARTIAL_TYPES,
    "tests/cases/declared_types_kept.py::loops": NARROWED_UNIONS,
    "tests/cases/or_and_values.py::get": PARTIAL_TYPES,
    "tests/cases/or_and_values.py::both": PARTIAL_TYPES,
    "tests/cases/or_and_values.py::main:d": PARTIAL_TYPES,
    "tests/cases/or_and_values.py::text": NONE_CONDITION,
    "tests/cases/or_and_values.py::num": NONE_CONDITION,
    "tests/cases/or_and_values.py::node": NONE_CONDITION,
    "tests/cases/or_and_values.py::name_len": NONE_CONDITION,
    "tests/cases/closure_default_captures.py::Base.go.num": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Base.texts.show": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Base.made.outer": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Base.made.outer.inner": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Base.cm.h": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Box.get.rep": NESTED_FUNCTIONS,
    "tests/cases/closure_default_captures.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/closure_default_captures.py::Box.get": GENERIC_CLASSES,
    "tests/cases/dynamic_exit.py::Mixed.__exit__": DYNAMIC_MODULE,
    "tests/cases/dynamic_exit.py::Bools.__exit__": DYNAMIC_MODULE,
    "tests/cases/exit_literal.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/exit_literal.py::Loud.__exit__": WITH_UNHINTED,
    "tests/cases/exit_literal.py::narrowed:x": PARTIAL_TYPES,
    "tests/cases/generic_hashed.py::uniq": PLACEHOLDER_USE,
    "tests/cases/generic_hashed.py::inner": PLACEHOLDER_USE,
    "tests/cases/generic_hashed.py::outer": PLACEHOLDER_USE,
    "tests/cases/generic_hashed.py::Repo.put": GENERIC_CLASSES,
    "tests/cases/generic_hashed.py::Bag.add": GENERIC_CLASSES,
    "tests/cases/int_text_limit.py::W.__exit__": WITH_UNHINTED,
    "tests/cases/int_text_order.py::bad": BY_DESIGN_RAISE_ONLY,
    "tests/cases/dataclass_eq_inherited.py::same": BASE_CLASS_PARAMETER,
    "tests/cases/dataclass_eq_false_below.py::same": BASE_CLASS_PARAMETER,
    "tests/cases/exception_in_args_text.py::Wrap.__init__": BASE_CLASS_PARAMETER,
    "tests/cases/genexp_stop_iteration.py::half": INT_FOR_FLOAT,
    "tests/cases/module_var_augmented_unassigned.py::f": LOOPED_FUNCTIONS,
    "tests/cases/module_var_augmented_unassigned.py::g": LOOPED_FUNCTIONS,
    "tests/cases/module_var_augmented_unassigned.py::h": LOOPED_FUNCTIONS,
    "tests/cases/genexp_stop_consumer.py::gen": GENERATOR_KINDS,
    "tests/cases/genexp_stop_consumer.py::swallow": CONTEXTMANAGER,
    "tests/cases/next_genexp_order.py::Box.changing": PARTIAL_TYPES,
    "tests/cases/next_genexp_order.py::items": PARTIAL_TYPES,
    "tests/cases/protocol_name_field.py::Sq.area": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_name_field.py::Holder.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_name_field.py::one": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/protocol_name_field.py::big": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_name_hidden.py::tot": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_name_hidden.py::name": BY_DESIGN_PROTOCOL,
    "tests/cases/with_narrowing_kept.py::f": UNION_RESULTS,
    "tests/cases/with_narrowing_kept.py::tx": CONTEXTMANAGER,
    "tests/cases/with_narrowing_kept.py::use": NARROWED_UNIONS,
    "tests/cases/with_reraising_manager.py::a": NARROWED_UNIONS,
    "tests/cases/with_reraising_manager.py::b": NARROWED_UNIONS,
    "tests/cases/with_reraising_manager.py::logged": CONTEXTMANAGER,
    "tests/cases/with_reraising_manager.py::c": LOOPED_FUNCTIONS,
    "tests/cases/with_reraising_manager.py::d": LOOPED_FUNCTIONS,
    "tests/cases/alias_beside_module_var.py::count": ALIAS_OF_NAMED_TYPE,
    "tests/cases/any_features.py::Node.__init__:self.data": PARTIAL_TYPES,
    "tests/cases/any_features.py::kind_of": NARROWED_UNIONS,
    "tests/cases/std_struct_formats.py::anys": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::H.__init__": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::opt": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::uni": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::oset": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::odict": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::olist": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::anys": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::rebound": NARROWED_UNIONS,
    "tests/cases/aug_narrowed_container.py::main:ds": NARROWED_UNIONS,
    "tests/cases/threads_or_operand.py::flip": THREAD_TARGETS,
    "tests/cases/any_features.py::values": GENERATOR_KINDS,
    "tests/cases/any_features.py::keep": NARROWED_UNIONS,
    "tests/cases/any_features.py::Holder.__init__": PLACEHOLDER_USE,
    "tests/cases/any_features.py::Holder.get": NARROWED_UNIONS,
    "tests/cases/any_features.py::tag": BY_DESIGN_ANY,
    "tests/cases/any_features.py::maybe": NARROWED_UNIONS,
    "tests/cases/any_features.py::main.note": NARROWED_UNIONS,
    "tests/cases/any_features.py::main:m": PARTIAL_TYPES,
    "tests/cases/any_features.py::main:again": BY_DESIGN_ANY,
    "tests/cases/bytes_unions.py::Box.__init__": NARROWED_UNIONS,
    "tests/cases/bytes_unions.py::kind": NARROWED_UNIONS,
    "tests/cases/bytes_unions.py::either": NARROWED_UNIONS,
    "tests/cases/bytes_unions.py::flip": NARROWED_UNIONS,
    "tests/cases/bytes_unions.py::matched": NARROWED_UNIONS,
    "tests/cases/bytes_unions.py::Text.__init__": GENERIC_CLASSES,
    "tests/cases/bytes_unions.py::Text.cut": GENERIC_CLASSES,
    "tests/cases/bytes_unions.py::Text.twice": GENERIC_CLASSES,
    "tests/cases/bytes_unions.py::Text.starts": GENERIC_CLASSES,
    "tests/cases/callable_unions.py::sub": NARROWED_UNIONS,
    "tests/cases/callable_unions.py::opt": NARROWED_UNIONS,
    "tests/cases/callable_unions.py::hexa": FUNCTION_VALUES,
    "tests/cases/callable_unions.py::Adder.text": FUNCTION_VALUES,
    "tests/cases/callable_unions.py::Holder.__init__": GENERIC_CLASSES,
    "tests/cases/callable_unions.py::Holder.put": NARROWED_UNIONS,
    "tests/cases/callable_unions.py::twice": FUNCTION_VALUES,
    "tests/cases/generic_param_unions.py::Pattern.__init__": GENERIC_CLASSES,
    "tests/cases/generic_param_unions.py::Pattern.same": NARROWED_UNIONS,
    "tests/cases/generic_param_unions.py::compiled": NARROWED_UNIONS,
    "tests/cases/generic_param_unions.py::size": LINKED_POSITIONS,
    "tests/cases/generic_param_unions.py::first": NARROWED_UNIONS,
    "tests/cases/generic_param_unions.py::plain": NARROWED_UNIONS,
    "tests/cases/any_bytes_tuples.py::kind": NARROWED_UNIONS,
    "tests/cases/any_bytes_tuples.py::matched": NARROWED_UNIONS,
    "tests/cases/any_bytes_tuples.py::parts": BY_DESIGN_ANY,
    "tests/cases/any_bytes_tuples.py::parts:out": BY_DESIGN_ANY,
    "tests/cases/any_bytes_tuples.py::Box.__init__": NARROWED_UNIONS,
    "tests/cases/generic_constrained_branches.py::Text.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_branches.py::Text.plain": GENERIC_CLASSES,
    "tests/cases/generic_constrained_branches.py::Text.part": GENERIC_CLASSES,
    "tests/cases/generic_constrained_branches.py::Text.code": GENERIC_CLASSES,
    "tests/cases/generic_constrained_branches.py::cut": GENERIC_CLASSES,
    "tests/cases/generic_constrained_branches.py::decoded": NARROWED_UNIONS,
    "tests/cases/generic_constrained_branches.py::encoded": NARROWED_UNIONS,
    "tests/cases/generic_constrained_branches.py::kind": NARROWED_UNIONS,
    "tests/cases/bool_values.py::Named.__init__": PARTIAL_TYPES,
    "tests/cases/bool_values.py::first": NONE_CONDITION,
    "tests/cases/bool_values.py::limit": NONE_CONDITION,
    "tests/cases/bool_values.py::pick": FUNCTION_VALUES,
    "tests/cases/bool_values.py::Tree.__init__": PARTIAL_TYPES,
    "tests/cases/bool_values.py::found": NONE_CONDITION,
    "tests/cases/bool_values.py::main:empty": PARTIAL_TYPES,
    "tests/cases/bool_values.py::main:d": PARTIAL_TYPES,
    "tests/cases/bool_values.py::main:n": PARTIAL_TYPES,
    "tests/cases/maybe_none.py::text": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::number": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::node": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::words": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::length": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::pick": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::twice": BY_DESIGN_ANY,
    "tests/cases/maybe_none.py::shown": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::color": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::val": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::pair": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::fl": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::boolean": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::fn": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::text": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::kwargs": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::run:xs": BY_DESIGN_ANY,
    "tests/cases/maybe_none_kinds.py::many": VARARGS,
    "tests/cases/maybe_none_rewrites.py::ver": BY_DESIGN_ANY,
    "tests/cases/maybe_none_rewrites.py::num": BY_DESIGN_ANY,
    "tests/cases/maybe_none_rewrites.py::text": BY_DESIGN_ANY,
    "tests/cases/maybe_none_rewrites.py::first": BY_DESIGN_ANY,
    "tests/cases/maybe_none_places.py::give": BY_DESIGN_ANY,
    "tests/cases/maybe_none_places.py::Base.get": BY_DESIGN_ANY,
    "tests/cases/exception_args_outlive.py::K.__init__": FIELD_READ_BY_ROOT,
    "tests/cases/exception_args_outlive.py::show": NARROWED_UNIONS,
    "tests/cases/assignment_expr_constrained.py::joined": LINKED_POSITIONS,
    "tests/cases/assignment_expr_constrained.py::pair": LINKED_POSITIONS,
    "tests/cases/assignment_expr_constrained.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/assignment_expr_constrained.py::Box.bump": GENERIC_CLASSES,
    "tests/cases/generic_constrained_collected.py::Node.__init__": PARTIAL_TYPES,
    "tests/cases/generic_constrained_collected.py::Joiner.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_collected.py::Joiner.parts": GENERIC_CLASSES,
    "tests/cases/generic_constrained_collected.py::Joiner.length": GENERIC_CLASSES,
    "tests/cases/std_re.py::callbacks.double": FUNCTION_VALUES,
    "tests/cases/std_re_types.py::shout": BY_DESIGN_ANY,
    "tests/cases/std_re_types.py::parse": BY_DESIGN_ANY,
    "tests/cases/std_re_types.py::number": FUNCTION_VALUE_ONLY,
    "tests/cases/optional_truth.py::Node.__init__": PLACEHOLDER_USE,
    "tests/cases/optional_truth.py::give": NONE_CONDITION,
    "tests/cases/optional_truth.py::names": NONE_CONDITION,
    "tests/cases/optional_truth.py::second": NONE_CONDITION,
    "tests/cases/optional_truth.py::text": NARROWED_UNIONS,
    "tests/cases/optional_truth.py::size": NONE_CONDITION,
    "tests/cases/optional_truth.py::early": NONE_CONDITION,
    "tests/cases/maybe_none_locals.py::lst": BY_DESIGN_ANY,
    "tests/cases/maybe_none_locals.py::dct": BY_DESIGN_ANY,
    "tests/cases/maybe_none_locals.py::tup": BY_DESIGN_ANY,
    "tests/cases/maybe_none_locals.py::num": BY_DESIGN_ANY,
    "tests/cases/maybe_none_locals.py::flo": BY_DESIGN_ANY,
    "tests/cases/std_re_names.py::shown": BY_DESIGN_ANY,
    "tests/cases/std_re_names.py::pattern": GENERIC_CLASSES,
    "tests/cases/std_re_names.py::star": VARARGS,
    "tests/cases/std_re_threads.py::work": FUNCTION_VALUES,
    "tests/cases/std_re_walrus.py::key": BY_DESIGN_ANY,
    "tests/cases/std_re_walrus.py::words:out": BY_DESIGN_ANY,
    "tests/cases/std_re_walrus.py::last": BY_DESIGN_ANY,
    "tests/cases/exception_args_outlive.py::K.__init__": FIELD_READ_BY_ROOT,
    "tests/cases/exception_args_outlive.py::show": NARROWED_UNIONS,
    "tests/cases/any_structural.py::classify": NARROWED_UNIONS,
    "tests/cases/any_structural.py::shape_name": NARROWED_UNIONS,
    "tests/cases/any_structural.py::mode_of": NARROWED_UNIONS,
    "tests/cases/any_structural.py::main:keep": PARTIAL_TYPES,
    "tests/cases/any_values.py::Slot.__init__": NARROWED_UNIONS,
    "tests/cases/any_values.py::describe": PARTIAL_TYPES,
    "tests/cases/any_values.py::first": NARROWED_UNIONS,
    "tests/cases/any_values.py::total": NARROWED_UNIONS,
    "tests/cases/any_values.py::bump": NARROWED_UNIONS,
    "tests/cases/class_features.py::Item.__post_init__": POST_INIT,
    "tests/cases/closure_forward_reference.py::Node.__init__": PLACEHOLDER_USE,
    "tests/cases/closure_forward_reference.py::outer4.b": FORWARD_DEF,
    "tests/cases/closure_forward_reference.py::mutual.is_odd": FORWARD_DEF,
    "tests/cases/closure_forward_reference.py::outer5:fs": FORWARD_DEF,
    "tests/cases/closure_forward_reference.py::outer2:fs": FORWARD_DEF,
    "tests/cases/closure_forward_reference.py::called_in_loop:fs": FORWARD_DEF,
    "tests/cases/closure_cells.py::make_counter.bump": PLACEHOLDER_USE,
    "tests/cases/closure_cells.py::make_counter.peek": PLACEHOLDER_USE,
    "tests/cases/closure_cells.py::fib_memo.fib": PLACEHOLDER_USE,
    "tests/cases/closure_cells.py::greet_all.greet": NESTED_FUNCTIONS,
    "tests/cases/closure_cells.py::Vec.dot": PLACEHOLDER_USE,
    "tests/cases/closure_cells.py::Account.deposit": PLACEHOLDER_USE,
    "tests/cases/closure_defaults.py::computed_defaults.g": NESTED_FUNCTIONS,
    "tests/cases/closure_defaults.py::defaults_per_def.scaled": NESTED_FUNCTIONS,
    "tests/cases/closure_defaults.py::default_read_in_closure.add": NESTED_FUNCTIONS,
    "tests/cases/closure_defaults.py::keywords_in_order_written.three": PLACEHOLDER_USE,
    "tests/cases/closure_shared_targets.py::loop_lambdas:out": PARTIAL_TYPES,
    "tests/cases/closure_shared_targets.py::loop_over_list:out": PARTIAL_TYPES,
    "tests/cases/closure_shared_targets.py::Box.__enter__": PLACEHOLDER_USE,
    "tests/cases/catch_builtin.py::Manager.__exit__": WITH_UNHINTED,
    "tests/cases/closure_shared_targets.py::Box.__exit__": WITH_UNHINTED,
    "tests/cases/closure_varargs.py::outer.f": NESTED_FUNCTIONS,
    "tests/cases/closures.py": PLACEHOLDER_USE,
    "tests/cases/containers.py::main:empty": PARTIAL_TYPES,
    "tests/cases/contextlib_contextmanager.py::tag": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::swallow": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::reraise": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::replace": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::other": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::maybe": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::twice": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::stubborn": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::counted": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::first": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::dotted": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::late_error": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::short": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::nested.plain": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::nested.captured": CONTEXTMANAGER,
    "tests/cases/contextlib_contextmanager.py::Account.transaction": CONTEXTMANAGER,
    "tests/cases/contextlib_suppress.py::Resource.close": PROTOCOL_CONFORMANCE,
    "tests/cases/contextlib_suppress.py::Only.__init__": BASE_CLASS_PARAMETER,
    "tests/cases/contextlib_suppress.py::Only.__exit__": WITH_UNHINTED,
    "tests/cases/contextlib_suppress.py::main:d": PARTIAL_TYPES,
    "tests/cases/dataclass_fields.py::Account.__post_init__": POST_INIT,
    "tests/cases/dataclass_inheritance.py::Shape.__post_init__": POST_INIT,
    "tests/cases/dataclass_inheritance.py::Square.__post_init__": POST_INIT,
    "tests/cases/dataclass_phases.py::Meter.__post_init__": POST_INIT,
    "tests/cases/decided.py::Box.__init__:self.val": PARTIAL_TYPES,
    "tests/cases/decided.py::tested_again": PARTIAL_TYPES,
    "tests/cases/decided.py::sorted_without_key:empty": PARTIAL_TYPES,
    "tests/cases/decided.py::pick": PARTIAL_TYPES,
    "tests/cases/decided.py::table": PARTIAL_TYPES,
    "tests/cases/decided.py::nothing": PARTIAL_TYPES,
    "tests/cases/enum_features.py::Color.parse": PLACEHOLDER_USE,
    "tests/cases/enum_features.py::Color.first": PLACEHOLDER_USE,
    "tests/cases/enum_features.py::Color.count": PLACEHOLDER_USE,
    "tests/cases/enum_features.py::Color.warm": PLACEHOLDER_USE,
    "tests/cases/enum_features.py::Color.mix": PLACEHOLDER_USE,
    "tests/cases/enums.py::Level.doubled": PLACEHOLDER_USE,
    "tests/cases/enums.py::Level.above": PLACEHOLDER_USE,
    "tests/cases/enums.py::Color.shout": PLACEHOLDER_USE,
    "tests/cases/enums.py::Dir.turned": PLACEHOLDER_USE,
    "tests/cases/enums.py::Dir.opposite": PLACEHOLDER_USE,
    "tests/cases/enums.py::Dir.label": PLACEHOLDER_USE,
    "tests/cases/enums.py::weight": BY_DESIGN_ENUM,
    "tests/cases/enums.py::greet": BY_DESIGN_ENUM,
    "tests/cases/enums.py::next_state": NARROWED_UNIONS,
    "tests/cases/eq_any_dunder.py::Key.__eq__": BY_DESIGN_ANY,
    "tests/cases/eq_any_dunder.py::Ne.__ne__": NE_OBJECT,
    "tests/cases/eq_none_container.py::K.__eq__": BY_DESIGN_ANY,
    "tests/cases/eq_raises_checked.py::Strict.__ne__": NE_OBJECT,
    "tests/cases/eq_reflected.py::Base.__eq__": BY_DESIGN_ANY,
    "tests/cases/eq_reflected.py::Left.__eq__": BY_DESIGN_ANY,
    "tests/cases/eq_reflected.py::Ne.__ne__": NE_OBJECT,
    "tests/cases/errors.py::Scope.__enter__": PLACEHOLDER_USE,
    "tests/cases/errors.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_expressions.py::Manager.__enter__": PLACEHOLDER_USE,
    "tests/cases/generator_errors.py::echo": GENERATOR_KINDS,
    "tests/cases/generator_errors.py::words": GENERATOR_KINDS,
    "tests/cases/generator_errors.py::points": GENERATOR_KINDS,
    "tests/cases/generator_errors.py::either": GENERATOR_KINDS,
    "tests/cases/generator_errors.py::Holder.__init__:self.g": PARTIAL_TYPES,
    "tests/cases/generator_errors.py::selfish": GENERATOR_KINDS,
    "tests/cases/generator_errors.py::stubborn": GENERATOR_KINDS,
    "tests/cases/generator_expressions.py::Manager.__exit__": WITH_UNHINTED,
    "tests/cases/hunt_accepts.py::add": SHORTER_CALLABLE,
    "tests/cases/hunt_accepts.py::scaled": SHORTER_CALLABLE,
    "tests/cases/hunt_accepts.py::makers:fs": SHORTER_CALLABLE,
    "tests/cases/hunt_accepts.py::makers.get": SHORTER_CALLABLE,
    "tests/cases/generator_expressions.py::summer": GENERATOR_KINDS,
    "tests/cases/generator_expressions.py::inner": GENERATOR_KINDS,
    "tests/cases/generator_expressions.py::outer": GENERATOR_KINDS,
    "tests/cases/generator_expressions.py::with_raise": GENERATOR_KINDS,
    "tests/cases/generator_expressions.py::calls": GENERATOR_KINDS,
    "tests/cases/generator_fault_inside.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_fault_outside.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_in_method.py::Box.items.g": NESTED_FUNCTIONS,
    "tests/cases/generator_in_method.py::Box.below.g": NESTED_FUNCTIONS,
    "tests/cases/std_copy.py::Node.__init__": PARTIAL_TYPES,
    "tests/cases/std_graphlib.py::order": INTO_DYNAMIC,
    "tests/cases/std_pickle.py::names_of": INTO_DYNAMIC,
    "tests/cases/std_pickle.py::names_of:out": INTO_DYNAMIC,
    "tests/cases/std_csv.py::Out.write": PROTOCOL_CONFORMANCE,
    "tests/cases/std_ipaddress.py::flags": "called with two classes: inference does not write their union",
    "tests/cases/std_logging.py::Out.write": "a method only dynamic code calls (logging writes to it)",
    "tests/cases/std_logging.py::through": "a class of a module the program does not import by name: inference cannot write it",
    "tests/cases/std_json.py::total": BY_DESIGN_ANY,
    "tests/cases/std_json.py::main:loop": INTO_DYNAMIC,
    "tests/cases/generator_generic.py::each": LINKED_POSITIONS,
    "tests/cases/generator_generic.py::last_of": GENERATOR_KINDS,
    "tests/cases/generator_generic.py::tagged": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generator_generic.py::pairs": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generator_generic.py::Bag.__init__": GENERIC_CLASSES,
    "tests/cases/generator_generic.py::Bag.each": PLACEHOLDER_USE,
    "tests/cases/generator_generic.py::Bag.twice": PLACEHOLDER_USE,
    "tests/cases/generator_generic.py::again": GENERATOR_KINDS,
    "tests/cases/generator_generic_close_raises.py::fragile": LINKED_POSITIONS,
    "tests/cases/generator_kinds.py::dogs": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::animals": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::mixed": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::maybe": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::wrapper": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::greeter": GENERATOR_KINDS,
    "tests/cases/generator_kinds.py::dog_greeter": GENERATOR_KINDS,
    "tests/cases/generator_nested.py::scaled.each": NESTED_FUNCTIONS,
    "tests/cases/generator_nested.py::first_two.walk": NESTED_FUNCTIONS,
    "tests/cases/generator_nested.py::make_counter.count": NESTED_FUNCTIONS,
    "tests/cases/generator_nested.py::outer.middle.inner": NESTED_FUNCTIONS,
    "tests/cases/generator_nested.py::averages.avg": NESTED_FUNCTIONS,
    "tests/cases/generator_finally_suspends.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_finally_suspends.py::inner": GENERATOR_KINDS,
    "tests/cases/generator_finally_suspends.py::delegating_finally": GENERATOR_KINDS,
    "tests/cases/generator_finally_suspends.py::finished_after": GENERATOR_KINDS,
    "tests/cases/generator_send_type.py::running_total": GENERATOR_KINDS,
    "tests/cases/generator_send_type.py::adder": GENERATOR_KINDS,
    "tests/cases/generator_send_type.py::maybe": GENERATOR_KINDS,
    "tests/cases/generator_stop_iteration.py::thrown": GENERATOR_KINDS,
    "tests/cases/generator_throw_context.py::in_except": GENERATOR_KINDS,
    "tests/cases/generator_throw_context.py::in_finally": GENERATOR_KINDS,
    "tests/cases/generator_throw_context.py::outer": GENERATOR_KINDS,
    "tests/cases/generator_throw_context.py::plain": GENERATOR_KINDS,
    "tests/cases/generator_dropped.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_dropped.py::outer": GENERATOR_KINDS,
    "tests/cases/generator_dropped_exit.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_dropped_uncaught.py": PLACEHOLDER_USE,
    "tests/cases/generator_regions.py::Scope.__enter__": PLACEHOLDER_USE,
    "tests/cases/generator_regions.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generator_values.py::count": GENERATOR_KINDS,
    "tests/cases/generator_values.py::averager": GENERATOR_KINDS,
    "tests/cases/generator_values.py::guarded": GENERATOR_KINDS,
    "tests/cases/generator_values.py::stubborn": GENERATOR_KINDS,
    "tests/cases/generator_values.py::delegating": GENERATOR_KINDS,
    "tests/cases/generator_values.py::outer_catch": GENERATOR_KINDS,
    "tests/cases/generator_values.py::outer_close": GENERATOR_KINDS,
    "tests/cases/generator_values.py::chain": GENERATOR_KINDS,
    "tests/cases/generator_values.py::countdown": RECURSION,
    "tests/cases/generator_values.py::leaves": RECURSION,
    "tests/cases/generator_values.py::Tree.__init__": PARTIAL_TYPES,
    "tests/cases/generator_values.py::Tree.walk": RECURSION,
    "tests/cases/generator_values.py::Tree.lines": RECURSION,
    "tests/cases/generator_values.py::squares": GENERATOR_KINDS,
    "tests/cases/generators.py::Scope.__enter__": PLACEHOLDER_USE,
    "tests/cases/generators.py::Scope.__exit__": WITH_UNHINTED,
    "tests/cases/generators_mutual.py::ping": GENERATOR_KINDS,
    "tests/cases/generators_mutual.py::pong": GENERATOR_KINDS,
    "tests/cases/generators_mutual.py::Item.__init__": PLACEHOLDER_USE,
    "tests/cases/generators_mutual.py::walk_item": GENERATOR_KINDS,
    "tests/cases/generic_class_bounds.py::Gallery.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_bounds.py::Gallery.add": PLACEHOLDER_USE,
    "tests/cases/generic_class_bounds.py::Gallery.total": PLACEHOLDER_USE,
    "tests/cases/generic_class_bounds.py::Gallery.names": PLACEHOLDER_USE,
    "tests/cases/generic_class_bounds.py::Gallery.biggest": PLACEHOLDER_USE,
    "tests/cases/generic_class_bounds.py::Tally.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_bounds.py::Tally.add": GENERIC_CLASSES,
    "tests/cases/generic_class_bounds.py::Tally.over": NARROWED_UNIONS,
    "tests/cases/generic_class_more.py::Holder.apply": GENERIC_CLASSES,
    "tests/cases/generic_class_more.py::Holder.maker": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_class_more.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_more.py::Box.getter": PLACEHOLDER_USE,
    "tests/cases/generic_class_more.py::Box.pair_with": GENERIC_CLASSES,
    "tests/cases/generic_classes.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_classes.py::Box.get": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::Box.put": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::Box.apply": GENERIC_CLASSES,
    "tests/cases/generic_classes.py::Box.pair_with": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::Box.copy": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::Stack.push": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::Stack.pop": PLACEHOLDER_USE,
    "tests/cases/generic_classes.py::unbox": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_classes.py::fill": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_classes.py::Tagged.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_ops.py::split": LINKED_POSITIONS,
    "tests/cases/generic_constrained_ops.py::sum_ratio": GENERIC_CLASSES,
    "tests/cases/generic_features.py::largest": PLACEHOLDER_USE,
    "tests/cases/generic_features.py::describe": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_features.py::total": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_features.py::pad": GENERIC_CLASSES,
    "tests/cases/generic_features.py::apply": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_features.py::counter_of": GENERIC_CLASSES,
    "tests/cases/generic_features.py::map_with": GENERIC_CLASSES,
    "tests/cases/fault_raise_end_of_if.py::Pair.__init__": GENERIC_CLASSES,
    "tests/cases/fault_raise_end_of_if.py::Pair.first": GENERIC_CLASSES,
    "tests/cases/generic_features.py::Labeler.tag": LINKED_POSITIONS,
    "tests/cases/generic_features.py::main:empty": PARTIAL_TYPES,
    "tests/cases/generic_optional_param.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_optional_param.py::Holder.__init__": GENERIC_CLASSES,
    "tests/cases/generic_optional_param.py::Node.__init__": GENERIC_CLASSES,
    "tests/cases/generic_optional_param.py::Node.total": GENERIC_CLASSES,
    "tests/cases/generic_optional_param.py::get": NARROWED_UNIONS,
    "tests/cases/generic_union_none_param.py::opt": NARROWED_UNIONS,
    "tests/cases/generic_union_none_param.py::lst": NARROWED_UNIONS,
    "tests/cases/generic_union_none_param.py::first": NARROWED_UNIONS,
    "tests/cases/generic_union_none_param.py::later": NARROWED_UNIONS,
    "tests/cases/generic_union_none_param.py::is_or_s": UNION_RESULTS,
    "tests/cases/generic_union_none_param.py::is_s_or_none": UNION_RESULTS,
    "tests/cases/generic_recursion.py::larger": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_recursion.py::never": NEVER_CALLED,
    "tests/cases/generic_recursion.py::apply": GENERIC_CLASSES,
    "tests/cases/generic_recursion.py::Node.__init__": GENERIC_CLASSES,
    "tests/cases/generic_recursion.py::Node.wrap": GENERIC_CLASSES,
    "tests/cases/generic_recursion.py::Node.of": GENERIC_CLASSES,
    "tests/cases/generics.py::map_list": GENERIC_CLASSES,
    "tests/cases/generics.py::keep": GENERIC_CLASSES,
    "tests/cases/generics.py::swap": LINKED_POSITIONS,
    "tests/cases/generics.py::get_or": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generics.py::repeat": GENERIC_CLASSES,
    "tests/cases/generics.py::ends": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generics.py::reversed_copy": GENERIC_CLASSES,
    "tests/cases/generics.py::main:empty": PARTIAL_TYPES,
    "tests/cases/hidden_names.py::inner": GENERATOR_KINDS,
    "tests/cases/hidden_names.py::outer": GENERATOR_KINDS,
    "tests/cases/hunted.py::shade_of": NARROWED_UNIONS,
    "tests/cases/hunted.py::maybe_shade": NARROWED_UNIONS,
    "tests/cases/hunted.py::empty_strs:parts": PARTIAL_TYPES,
    "tests/cases/hunted.py::Tree.__init__:self.kids": PARTIAL_TYPES,
    "tests/cases/hunted.py::Tree.__init__:self.tags": PARTIAL_TYPES,
    "tests/cases/hunted.py::empty_into_unions:xs": PARTIAL_TYPES,
    "tests/cases/hunted.py::accumulate": GENERATOR_KINDS,
    "tests/cases/hunted.py::accumulate_twice": GENERATOR_KINDS,
    "tests/cases/int_eager.py::Manager.__exit__": WITH_UNHINTED,
    "tests/cases/int_to_bytes.py::show": BY_DESIGN_LITERAL,
    "tests/cases/int_to_float.py::Mover.__init__": INT_FOR_FLOAT,
    "tests/cases/int_to_float.py::scale": INT_FOR_FLOAT,
    "tests/cases/int_to_float.py::half": INT_FOR_FLOAT,
    "tests/cases/int_to_float.py::maybe": INT_FOR_FLOAT,
    "tests/cases/jump_cancelled.py::Swallow.__exit__": WITH_UNHINTED,
    "tests/cases/list_starred.py::chain": PARTIAL_TYPES,
    "tests/cases/lists.py::main:zs": PARTIAL_TYPES,
    "tests/cases/literal_in_comprehension.py::reds": BY_DESIGN_NARROWED,
    "tests/cases/literal_in_comprehension.py::repeated": BY_DESIGN_LITERAL,
    "tests/cases/literals.py::speed": NARROWED_UNIONS,
    "tests/cases/literals.py::pick": PLACEHOLDER_USE,
    "tests/cases/literals.py::dice": BY_DESIGN_LITERAL,
    "tests/cases/literals.py::warm": BY_DESIGN_LITERAL,
    "tests/cases/literals.py::flag": BY_DESIGN_LITERAL,
    "tests/cases/literals.py::first_word": BY_DESIGN_LITERAL,
    "tests/cases/locals.py::Node.__init__:self.next": PARTIAL_TYPES,
    "tests/cases/locals.py::total": PARTIAL_TYPES,
    "tests/cases/locals.py::first_value": PLACEHOLDER_USE,
    "tests/cases/loop_else_print.py::main:none": PARTIAL_TYPES,
    "tests/cases/match_classes.py::Circle.__init__": MATCH_PATTERNS,
    "tests/cases/match_classes.py::describe": NARROWED_UNIONS,
    "tests/cases/match_closures.py::describe_all": PLACEHOLDER_USE,
    "tests/cases/match_closures.py::describe_all:fs": PARTIAL_TYPES,
    "tests/cases/match_flow.py::run": PLACEHOLDER_USE,
    "tests/cases/match_flow.py::nested": MATCH_PATTERNS,
    "tests/cases/match_statements.py::Box.__init__": MATCH_PATTERNS,
    "tests/cases/match_statements.py::maybe": MATCH_PATTERNS,
    "tests/cases/mixed.py::Node.__init__:self.next": PARTIAL_TYPES,
    "tests/cases/mixed.py::length": PARTIAL_TYPES,
    "tests/cases/narrow_unions.py::down": NARROWED_UNIONS,
    "tests/cases/narrow_unions.py::pick_a": NARROWED_UNIONS,
    "tests/cases/narrow_unions.py::pick_a3": NARROWED_UNIONS,
    "tests/cases/narrow_unions.py::to_base": NARROWED_UNIONS,
    "tests/cases/narrow_unions.py::widen": NARROWED_UNIONS,
    "tests/cases/ne_default_virtual.py::Sub.__ne__": NE_OBJECT,
    "tests/cases/ne_default_virtual.py::AnyBase.__eq__": BY_DESIGN_ANY,
    "tests/cases/parsing.py::biggest:best": PARTIAL_TYPES,
    "tests/cases/parsing.py::describe": PLACEHOLDER_USE,
    "tests/cases/protocol_in_union.py::A.name": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_in_union.py::B.name": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_in_union.py::f": NARROWED_UNIONS,
    "tests/cases/protocols.py::Square.area": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Square.scale": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Circle.area": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Circle.scale": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Fragile.area": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Fragile.scale": PROTOCOL_CONFORMANCE,
    "tests/cases/protocols.py::Scene.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/protocols.py::grow": BY_DESIGN_PROTOCOL,
    "tests/cases/raising_values.py::Gate.pass_": PLACEHOLDER_USE,
    "tests/cases/reflect_method_values.py::Counter.bump": REFLECTION_ONLY,
    "tests/cases/reflect_methods.py::Shape.scaled": REFLECTION_ONLY,
    "tests/cases/reflect_methods.py::Shape.describe": REFLECTION_ONLY,
    "tests/cases/reflect_properties.py::Rect.broken": BY_DESIGN_RAISE_ONLY,
    "tests/cases/reflect_properties.py::Rect.bad": BY_DESIGN_RAISE_ONLY,
    "tests/cases/type_values.py::make": BY_DESIGN_TYPE_VALUE,
    "tests/cases/reflect_errors.py::Packed.__post_init__": POST_INIT,
    "tests/cases/reflect_errors.py::Plain.__post_init__": POST_INIT,
    "tests/cases/reflect_errors.py::text": BY_DESIGN_ANY,
    "tests/cases/reflect_fields.py::load": PLACEHOLDER_USE,
    "tests/cases/regressions.py::Plain.__exit__": WITH_UNHINTED,
    "tests/cases/regressions.py::narrowed_branch": PARTIAL_TYPES,
    "tests/cases/regressions.py::Link.__init__": PARTIAL_TYPES,
    "tests/cases/regressions.py::Runner.run": PLACEHOLDER_USE,
    "tests/cases/regressions.py::Relay.__init__": PLACEHOLDER_USE,
    "tests/cases/rtti.py::Shape.area": PLACEHOLDER_USE,
    "tests/cases/rtti.py::Circle.__init__": PLACEHOLDER_USE,
    "tests/cases/rtti.py::Cube.__init__": PLACEHOLDER_USE,
    "tests/cases/rtti.py::either": PARTIAL_TYPES,
    "tests/cases/sequences.py::score": FUNCTION_VALUES,
    "tests/cases/sequences.py::by_len": FUNCTION_VALUES,
    "tests/cases/sequences.py::main:empty": PARTIAL_TYPES,
    "tests/cases/sort_key_fault.py::k": FUNCTION_VALUES,
    "tests/cases/sort_key_fault.py::k2": FUNCTION_VALUES,
    "tests/cases/sort_modified_empty.py::add_pop": FUNCTION_VALUES,
    "tests/cases/special_methods_generic.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.__getitem__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.__setitem__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.__contains__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.__iter__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.index": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.count": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Box.same": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Table.__init__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Table.__getitem__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::Table.__setitem__": GENERIC_CLASSES,
    "tests/cases/special_methods_generic.py::first": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/special_methods.py::maybe": NONE_CONDITION,
    "tests/cases/special_methods_truth.py::pick": NONE_CONDITION,
    "tests/cases/special_methods_truth.py::opt": NONE_CONDITION,
    "tests/cases/std_collections.py::total": MODULE_SPELLING,
    "tests/cases/std_collections.py::drain": MODULE_SPELLING,
    "tests/cases/special_methods_aug.py::get": NONE_CONDITION,
    "tests/cases/std_collections_more.py::Tree.__init__": GENERIC_CLASSES,
    "tests/cases/std_abc.py::Shape.area": BY_DESIGN_ABSTRACT,
    "tests/cases/std_abc.py::Shape.name": BY_DESIGN_ABSTRACT,
    "tests/cases/std_abc.py::Named.label": BY_DESIGN_ABSTRACT,
    "tests/cases/std_bisect.py::main:ys": PARTIAL_INTO_BOUND,
    "tests/cases/std_math.py::sums:empty": STD_ITERABLE_PARTIAL,
    "tests/cases/std_traceback.py::Watch.__exit__": WITH_UNHINTED,
    "tests/cases/std_traceback_generators.py::Guard.__exit__": WITH_UNHINTED,
    "tests/cases/std_traceback_generators.py::BadEnter.__enter__": WITH_UNHINTED,
    "tests/cases/std_traceback_generators.py::BadEnter.__exit__": WITH_UNHINTED,
    "tests/cases/std_traceback_text.py::chained:e0": NEVER_FILLED,
    "tests/cases/std_traceback_text.py::main:d": NEVER_FILLED,
    "tests/cases/frame_reuse_shapes.py::Guard.__exit__": WITH_UNHINTED,
    "tests/cases/generic_key_raises.py::holds": LINKED_POSITIONS,
    "tests/cases/generic_key_raises.py::member": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/claims_generic.py::squared": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/frame_reuse_loop.py::larger": NARROWED_UNIONS,
    "tests/cases/frame_reuse_loop.py::Sub.__init__": NARROWED_UNIONS,
    "tests/cases/std_functools_operator.py::main:empty": PARTIAL_INTO_BOUND,
    "tests/cases/std_heapq.py::main:h": PARTIAL_INTO_BOUND,
    "tests/cases/std_heapq.py::main:tasks": PARTIAL_INTO_BOUND,
    "tests/cases/std_heapq.py::main:empty": PARTIAL_INTO_BOUND,
    "tests/cases/std_heapq_max.py::main:empty": PARTIAL_INTO_BOUND,
    "tests/cases/std_heapq_max.py::main:tasks": PARTIAL_INTO_BOUND,
    "tests/cases/std_itertools.py::larger": FUNCTION_VALUE_ONLY,
    "tests/cases/stop_iteration_value.py::counted": GENERATOR_KINDS,
    "tests/cases/stop_iteration_value.py::drain": GENERATOR_KINDS,
    "tests/cases/stop_iteration_value.py::named": GENERATOR_KINDS,
    "tests/cases/stop_iteration_value.py::show": BY_DESIGN_ANY,
    "tests/cases/str_tables.py::translating:empty": PARTIAL_TYPES,
    "tests/cases/super_view_methods.py::A.items": SUPER_UNHINTED,
    "tests/cases/super_view_methods.py::A.keys": SUPER_UNHINTED,
    "tests/cases/super_view_methods.py::A.values": SUPER_UNHINTED,
    "tests/cases/system_exit_alias.py::plus_one": NARROWED_UNIONS,
    "tests/cases/two_phase.py::Grid.__init__": PLACEHOLDER_USE,
    "tests/cases/two_phase.py::Range.__post_init__": POST_INIT,
    "tests/cases/type_aliases.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/type_aliases.py::length": ALIAS_UNREACHED,
    "tests/cases/type_aliases.py::first": ALIAS_OF_NAMED_TYPE,
    "tests/cases/type_aliases.py::describe": ALIAS_UNREACHED,
    "tests/cases/type_aliases.py::show": NARROWED_UNIONS,
    "tests/cases/type_aliases.py::mode_name": BY_DESIGN_LITERAL,
    "tests/cases/type_aliases.py::main:o": PARTIAL_TYPES,
    "tests/cases/type_aliases.py::main:w": PARTIAL_TYPES,
    "tests/cases/typed_dicts.py::make": PLACEHOLDER_USE,
    "tests/cases/typing_cast.py::as_int": BY_DESIGN_ANY,
    "tests/cases/typing_cast.py::as_square": NARROWED_UNIONS,
    "tests/cases/typing_cast.py::main:o": PARTIAL_TYPES,
    "tests/cases/recursion_limit_deep.py::total": MATCH_PATTERNS,
    "tests/cases/recursion_limit_deep.py::count": RECURSION,
    "tests/cases/super_init_late_nested.py::Point.__post_init__": POST_INIT,
    "tests/cases/union_features.py::Node.__init__:self.next": PARTIAL_TYPES,
    "tests/cases/union_features.py::Node.__init__:self.value": PARTIAL_TYPES,
    "tests/cases/union_features.py::show": NARROWED_UNIONS,
    "tests/cases/union_features.py::kind": PARTIAL_TYPES,
    "tests/cases/union_features.py::Holder.__init__": NARROWED_UNIONS,
    "tests/cases/attr_narrowing.py::Top.__init__": PLACEHOLDER_USE,
    "tests/cases/attr_narrowing.py::Body.__init__": NARROWED_UNIONS,
    "tests/cases/attr_narrowing.py::through_union": NARROWED_UNIONS,
    "tests/cases/attr_narrowing.py::land_name": BY_DESIGN_LITERAL,
    "tests/cases/attr_narrowing.py::Node.__init__": PLACEHOLDER_USE,
    "tests/cases/shadow_quiet.py::Node.__init__": PLACEHOLDER_USE,
    "tests/cases/protocol_prototype.py::distance": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_prototype.py::both": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_prototype.py::Trip.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/shadow_super_init.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/shadow_super_init.py::Point.__post_init__": POST_INIT,
    "tests/cases/shadow_super_init.py::main:points": PARTIAL_TYPES,
    "tests/cases/union_operations.py::Node.__init__": PLACEHOLDER_USE,
    "tests/cases/union_operations.py::Counter.__init__:self.count": PARTIAL_TYPES,
    "tests/cases/union_operations.py::Counter.__init__:self.head": PARTIAL_TYPES,
    "tests/cases/union_operations.py::same": NARROWED_UNIONS,
    "tests/cases/list_display_add.py::H.__init__:self.xs": PARTIAL_TYPES,
    "tests/cases/match_or_nested.py::Shape.__init__": MATCH_PATTERNS,
    "tests/cases/match_or_nested.py::shapes": NARROWED_UNIONS,
    "tests/cases/match_or_nested.py::loop": NARROWED_UNIONS,
    "tests/cases/match_or_nested.py::ends": MATCH_PATTERNS,
    "tests/cases/match_or_tested.py::three": NARROWED_UNIONS,
    "tests/cases/tuple_of_unions.py::pair": UNION_RESULTS,
    "tests/cases/tuple_of_unions.py::show": NARROWED_UNIONS,
    "tests/cases/tuple_of_unions.py::maybe": UNION_RESULTS,
    "tests/cases/union_classes.py::eq": ALIAS_UNREACHED,
    "tests/cases/union_classes.py::ne": NARROWED_UNIONS,
    "tests/cases/union_fields.py::f": VALUE_STRUCT_INSTANCE,
    "tests/cases/union_fields.py::Plain.__init__:self.kids": PARTIAL_TYPES,
    "tests/cases/union_fields.py::many": NARROWED_UNIONS,
    "tests/cases/union_fields.py::pick": UNION_RESULTS,
    "tests/cases/union_many.py::same": NARROWED_UNIONS,
    "tests/cases/keyerror_class_key.py::classes:u": PARTIAL_TYPES,
    "tests/cases/keyerror_class_key.py::classes:d": PARTIAL_TYPES,
    "tests/cases/keyerror_class_key.py::classes:t": PARTIAL_TYPES,
    "tests/cases/keyerror_class_key.py::fixed": PARTIAL_TYPES,
    "tests/cases/union_containers_equal.py::dicts": NARROWED_UNIONS,
    "tests/cases/union_containers_equal.py::several": NARROWED_UNIONS,
    "tests/cases/union_containers_equal.py::of_class": NARROWED_UNIONS,
    "tests/cases/union_containers_equal.py::tuples": NARROWED_UNIONS,
    "tests/cases/union_containers_equal.py::nested": NARROWED_UNIONS,
    "tests/cases/union_containers_equal.py::one_shared": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::ints": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::strs": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::objects": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::first": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::by_class": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::two": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::grown": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::set_or_int": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::frozen": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::frozen_or_str": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::either_set": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::same": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::pair": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::pair_or_str": NARROWED_UNIONS,
    "tests/cases/union_containers_narrowed.py::of_dicts": NARROWED_UNIONS,
    "tests/cases/union_nested_fields.py::make": UNION_RESULTS,
    "tests/cases/union_containers_typed.py::d": UNION_RESULTS,
    "tests/cases/union_containers_typed.py::g": UNION_RESULTS,
    "tests/cases/containers_in_any_dict.py::f": UNION_RESULTS,
    "tests/cases/unions.py::describe": NARROWED_UNIONS,
    "tests/cases/unions.py::size": PLACEHOLDER_USE,
    "tests/cases/unions.py::parse": NARROWED_UNIONS,
    "tests/cases/unions.py::Slot.__init__:self.held": PARTIAL_TYPES,
    "tests/cases/star_args_order.py::join": VARARGS,
    "tests/cases/star_args_order.py::ended": VARARGS,
    "tests/cases/star_args_order.py::only": VARARGS,
    "tests/cases/star_args_order.py::total": VARARGS,
    "tests/cases/star_args_order.py::Row.__init__": VARARGS,
    "tests/cases/star_args_order.py::Row.with_": VARARGS,
    "tests/cases/varargs.py::total": VARARGS,
    "tests/cases/varargs.py::describe": VARARGS,
    "tests/cases/varargs.py::show": VARARGS,
    "tests/cases/varargs.py::stats": VARARGS,
    "tests/cases/varargs.py::rest": VARARGS,
    "tests/cases/varargs.py::every_other": VARARGS,
    "tests/cases/varargs.py::forward": VARARGS,
    "tests/cases/varargs.py::counts": VARARGS,
    "tests/cases/varargs.py::pick": GENERIC_CLASSES,
    "tests/cases/varargs.py::Logger.__init__": VARARGS,
    "tests/cases/varargs.py::Logger.log": PLACEHOLDER_USE,
    "tests/cases/varargs.py::Logger.numbers": VARARGS,
    "tests/cases/varargs.py::squares": VARARGS,
    "tests/cases/varargs.py::biggest": VARARGS,
    "tests/cases/varargs.py::count_all": VARARGS,
    "tests/cases/varargs.py::point": VARARGS,
    "tests/cases/varargs.py::head_tail": VARARGS,
    "tests/cases/varargs.py::nested.add": NESTED_FUNCTIONS,
    "tests/cases/varargs_builtins.py::describe": VARARGS,
    "tests/cases/identity_containers.py::pick": NARROWED_UNIONS,
    "tests/cases/identity.py::root_of": SUBCLASS_PARAMETER,
    "tests/cases/identity.py::Node.__init__:self.parent": PARTIAL_TYPES,
    "tests/cases/init_dispatch.py::Shape.__post_init__": POST_INIT,
    "tests/cases/init_dispatch_more.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/init_dispatch_more.py::GBox.__init__": GENERIC_CLASSES,
    "tests/cases/init_late_fields.py::main:seen": PARTIAL_TYPES,
    "tests/cases/jobs_generic.py::Holder.__init__": GENERIC_CLASSES,
    "tests/cases/jobs_generic.py::Holder.get": PLACEHOLDER_USE,
    "tests/cases/jobs_generic.py::gather": ALIASED_IMPORT,
    "tests/cases/jobs_generic.py::one": ALIASED_IMPORT,
    "tests/cases/jobs_result_kept.py::broken": BY_DESIGN_RAISE_ONLY,
    "tests/cases/super_calls.py::Entity.update": SUPER_UNHINTED,
    "tests/cases/super_calls.py::Entity.parts": SUPER_UNHINTED,
    "tests/cases/super_calls.py::Entity.describe": SUPER_UNHINTED,
    "tests/cases/super_init_branches.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/key_collects.py::text_key": FUNCTION_VALUES,
    "tests/cases/key_collects.py::with_capture": FUNCTION_VALUES,
    "tests/cases/key_collects.py::raising": FUNCTION_VALUES,
    "tests/cases/key_collects.py::ordered": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/key_collects.py::adding.key": FUNCTION_VALUES,
    "tests/cases/step_without_alloc.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/step_without_alloc.py::step": FUNCTION_VALUES,
    "tests/cases/step_without_alloc.py::Op.go": PROTOCOL_CONFORMANCE,
    "tests/cases/step_without_alloc.py::Enters.__exit__": WITH_UNHINTED,
    "tests/cases/step_without_alloc.py::by_type": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/step_without_alloc.py::by_protocol": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/step_without_alloc.py::Post.__post_init__": POST_INIT,
    "tests/cases/step_without_alloc.py::Operators.__init__": BASE_CLASS_PARAMETER,
    "tests/cases/step_without_alloc.py::Calls.__init__": BASE_CLASS_PARAMETER,
    "tests/cases/super_init_branches.py::Holder.__init__": GENERIC_CLASSES,
    "tests/cases/super_init_branches.py::C.__init__": SKIPPED_INIT_ORDER,
    "tests/cases/super_init_skipped_pattern.py::of_any": BY_DESIGN_ANY,
    "tests/cases/super_init_skipped_protocol.py::rename": BY_DESIGN_PROTOCOL,
    "tests/cases/super_init_skipped_protocol.py::keep": BY_DESIGN_PROTOCOL,
    "tests/cases/with_field.py::Gate.__enter__": WITH_UNHINTED,
    "tests/cases/with_field.py::Gate.__exit__": WITH_UNHINTED,
    "tests/cases/shadow_roots.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/shadow_roots.py::Mgr.__enter__": WITH_UNHINTED,
    "tests/cases/shadow_roots.py::Mgr.__exit__": WITH_UNHINTED,
    "tests/cases/shadow_roots.py::Named.__enter__": WITH_UNHINTED,
    "tests/cases/shadow_roots.py::Named.__exit__": WITH_UNHINTED,
    "tests/cases/super_init_skipped_class_default.py::Point.__post_init__": POST_INIT,
    "tests/cases/super_init_skipped_class_default_mro.py::y_of": BY_DESIGN_PROTOCOL,
    "tests/cases/super_init_skipped_wide.py::f100_of": BY_DESIGN_PROTOCOL,
    "tests/cases/vars_assignment_order_mixed.py::retag": BY_DESIGN_PROTOCOL,
    "tests/cases/vars_assignment_order_mixed.py": LATE_FIELD_IN_OVERRIDE,
    # endless recursion on purpose (RecursionError caught, C1 part 4)
    "tests/cases/recursion_caught.py::via": RECURSION,
    "tests/cases/recursion_caught.py::cleanup.deep": RECURSION,
    "tests/cases/recursion_caught.py::counting": RECURSION,
    "tests/cases/recursion_caught.py::key": FUNCTION_VALUES,
    "tests/cases/recursion_caught.py::closing": GENERATOR_KINDS,
    "tests/cases/key_raises.py::key": FUNCTION_VALUES,
    "tests/cases/key_raises.py::deep_key": FUNCTION_VALUES,
    "tests/cases/key_raises.py::deep": RECURSION,
    "tests/cases/key_raises.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/exception_chaining.py::Exit.__exit__": WITH_UNHINTED,
    "tests/cases/exit_arguments.py::Manager.__exit__": WITH_UNHINTED,
    "tests/cases/exit_arguments.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/exit_arguments.py::numbers": GENERATOR_KINDS,
    "tests/cases/generic_class_constrained.py::Acc.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Acc.add": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Acc.sum2": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Box.bump": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Box.show": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Box.twice": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Grid.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Grid.total": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Pair.total": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Pair.twice": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Show.__init__": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Show.doubled": GENERIC_CLASSES,
    "tests/cases/generic_class_constrained.py::Show.show": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::Calc.tripled": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::doubled": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::Box.scaled": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::Box.nested": GENERIC_CLASSES,
    "tests/cases/generic_constrained_closure.py::Box.from_self": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::Holder.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::Holder.pair": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::Plain.mix": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::Box.bump": GENERIC_CLASSES,
    "tests/cases/generic_constrained_shapes.py::doubles": GENERIC_CLASSES,
    "tests/cases/generic_constrained_generator.py::Seq.items": GENERIC_CLASSES,
    "tests/cases/generic_constrained_generator.py::chained": GENERATOR_KINDS,
    "tests/cases/generic_constrained_generator.py::doubles": GENERIC_CLASSES,
    "tests/cases/generic_constrained_generator.py::labelled": GENERATOR_KINDS,
    "tests/cases/generic_constrained_generator.py::sums": LINKED_POSITIONS,
    "tests/cases/generic_constrained_methods.py::Calc.last_of": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_partial_constrained.py::append_twice": GENERIC_CLASSES,
    "tests/cases/generic_partial_constrained.py::closed": GENERIC_CLASSES,
    "tests/cases/generic_partial_constrained.py::main:out": PARTIAL_INTO_BOUND,
    "tests/cases/generic_partial_constrained.py::main:out2": PARTIAL_INTO_BOUND,
    "tests/cases/generic_partial_constrained.py::scaled": LINKED_POSITIONS,
    "tests/cases/generic_partial_constrained.py::withargs": GENERIC_CLASSES,
    "tests/cases/generic_protocol_bound.py::_Resource.close": PROTOCOL_CONFORMANCE,
    "tests/cases/generic_protocol_bound.py::closing.__enter__": PROTOCOL_CONFORMANCE,
    "tests/cases/generic_protocol_bound.py::closing.__exit__": PROTOCOL_CONFORMANCE,
    "tests/cases/generic_protocol_bound.py::closing.__init__": PROTOCOL_CONFORMANCE,
    "tests/cases/generic_constrained_bool_int.py::same": BOOL_INT_JOIN,
    "tests/cases/generic_constrained_bool_int.py::both": BOOL_INT_JOIN,
    "tests/cases/generic_protocol_bound.py::keep": PROTOCOL_CONFORMANCE,
    "tests/cases/assert_narrowing.py::f": NARROWED_UNIONS,
    "tests/cases/assert_narrowing.py::g": NARROWED_UNIONS,
    "tests/cases/optional_subclass.py::to_base": BASE_CLASS_RESULT,
    "tests/cases/dict_methods.py::main:ed": PLACEHOLDER_USE,
    "tests/cases/dict_methods.py::main:empty": PLACEHOLDER_USE,
    "tests/cases/dict_views.py::main:empty": PLACEHOLDER_USE,
    "tests/cases/operator_raises.py": OVERRIDDEN_OPERATOR,
    "tests/cases/override_defaults.py::A.f": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/override_defaults.py::A.g": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/override_defaults.py::A.h": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/override_defaults.py::A.show": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/override_default_dropped.py::A.g": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/functools_reduce_initial.py::add": FUNCTION_VALUES,
    "tests/cases/functools_reduce_initial.py::main:ys": PARTIAL_INTO_BOUND,
    "tests/cases/generator_method_later.py::Tagged.__init__": GENERIC_CLASSES,
    "tests/cases/generator_method_later.py::Tagged.tags": GENERIC_CLASSES,
    "tests/cases/std_counted_args.py::add": FUNCTION_VALUES,
    "tests/cases/std_counted_args.py::main:empty": PARTIAL_INTO_BOUND,
    "tests/cases/type_checking_annotations.py::first": NEVER_CALLED,
    "tests/cases/type_checking_reads.py::is_template": NARROWED_UNIONS,
    # the grouped feature cases: the inference gaps of the features they exercise
    "tests/cases/features_params_calls.py::sum_all": VARARGS,
    "tests/cases/features_params_calls.py::tag": VARARGS,
    "tests/cases/features_params_calls.py::fact.go": NESTED_FUNCTIONS,
    "tests/cases/features_params_calls.py::Plain.add": PLACEHOLDER_USE,
    "tests/cases/features_classes_rtti.py::Shape.describe": SUPER_UNHINTED,
    "tests/cases/features_classes_rtti.py::Point.__post_init__": POST_INIT,
    "tests/cases/features_classes_rtti.py::WithInitVar.__post_init__": POST_INIT,
    "tests/cases/features_generics_unions.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/features_generics_unions.py::Box.get": GENERIC_CLASSES,
    "tests/cases/features_generics_unions.py::pair": LINKED_POSITIONS,
    "tests/cases/features_generics_unions.py::describe": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/features_generics_unions.py::show": NARROWED_UNIONS,
    "tests/cases/features_generics_unions.py::maybe_area": NARROWED_UNIONS,
    "tests/cases/features_generics_unions.py::kind": NARROWED_UNIONS,
    "tests/cases/features_generics_unions.py::lookup": ALIAS_UNREACHED,
    "tests/cases/features_match_aliases.py::shape": MATCH_PATTERNS,
    "tests/cases/features_match_aliases.py::seq": PARTIAL_TYPES,
    "tests/cases/features_match_aliases.py::mode": BY_DESIGN_LITERAL,
    "tests/cases/features_structural.py::Square.area": PROTOCOL_CONFORMANCE,
    "tests/cases/features_structural.py::Circle.area": PROTOCOL_CONFORMANCE,
    "tests/cases/features_structural.py::speed": BY_DESIGN_LITERAL,
    "tests/cases/features_exceptions_generators.py::Session.__enter__": PLACEHOLDER_USE,
    "tests/cases/features_exceptions_generators.py::Session.__exit__": WITH_UNHINTED,
    "tests/cases/features_exceptions_generators.py::tag": CONTEXTMANAGER,
    "tests/cases/features_exceptions_generators.py::counter": GENERATOR_KINDS,
    "tests/cases/features_exceptions_generators.py::cleanup": GENERATOR_KINDS,
    "tests/cases/features_exceptions_generators.py::outer": GENERATOR_KINDS,
    "tests/cases/features_exceptions_generators.py::throwing": GENERATOR_KINDS,
    # the cases of private names, `object` hints, with targets, subclass patterns and generator methods
    "tests/cases/eq_reflected.py::Sub.__eq__": BY_DESIGN_ANY,   # `object` written is Any (SPEC 8.1 item 30)
    "tests/cases/object_annotation.py::h": BY_DESIGN_ANY,
    "tests/cases/object_annotation.py::f": NARROWED_UNIONS,
    "tests/cases/object_annotation.py::g": NARROWED_UNIONS,
    "tests/cases/object_annotation.py::N.__enter__": WITH_UNHINTED,
    "tests/cases/object_annotation.py::N.__exit__": WITH_UNHINTED,
    "tests/cases/with_target_after.py::Res.__enter__": WITH_UNHINTED,
    "tests/cases/with_target_after.py::Res.__exit__": WITH_UNHINTED,
    "tests/cases/with_target_after.py::N.__enter__": WITH_UNHINTED,
    "tests/cases/with_target_after.py::N.__exit__": WITH_UNHINTED,
    "tests/cases/list_of_containers.py::among": VARARGS,
    "tests/cases/generator_sources.py::c": GENERATOR_KINDS,
    "tests/cases/generator_sources.py::s": GENERATOR_KINDS,
    "tests/cases/escape_kept_operands.py::Base.__lt__": CALLED_BY_SORT,
    "tests/cases/escape_kept_operands.py::look_up:d": PARTIAL_TYPES,
    "tests/cases/escape_kept_operands.py::look_up_twice:d": PARTIAL_TYPES,
    "tests/cases/exception_args_objects.py::maybe": SUBCLASS_PARAMETER,
    "tests/cases/exception_args_objects.py::main:d": PARTIAL_TYPES,
    "tests/cases/exception_args_outlive.py::K.__init__": FIELD_READ_BY_ROOT,
    "tests/cases/exception_args_outlive.py::show": NARROWED_UNIONS,
    "tests/cases/frame_objects_in_loops.py::Node.bump": PLACEHOLDER_USE,
    "tests/cases/frame_objects_in_loops.py::Keeper.__init__:self.last": PARTIAL_TYPES,
    "tests/cases/frame_objects_in_loops.py::Keeper.__init__:self.all": PARTIAL_TYPES,
    "tests/cases/frame_objects_in_loops.py::f2:prev": PARTIAL_TYPES,
    "tests/cases/frame_objects_in_loops.py::f9": WITH_UNHINTED,
    "tests/cases/frame_objects_in_loops.py::f12:n": PARTIAL_TYPES,
    "tests/cases/frame_objects_in_loops.py::Ctx.__enter__": WITH_UNHINTED,
    "tests/cases/frame_objects_in_loops.py::Ctx.__exit__": WITH_UNHINTED,
    "tests/cases/index_proofs_broken.py::Popper.__enter__": WITH_UNHINTED,
    "tests/cases/index_proofs_broken.py::Popper.__exit__": WITH_UNHINTED,
    "tests/cases/index_proofs_broken.py::Popper.__lt__": CALLED_BY_SORT,
    "tests/cases/int_float_overflow.py::C.__exit__": WITH_UNHINTED,
    "tests/cases/int_float_overflow.py::more:ys": PARTIAL_TYPES,
    "tests/cases/int_huge_positions.py::empty_pops:xs": PARTIAL_TYPES,
    "tests/cases/min_max_empty.py::main:f": PARTIAL_TYPES,
    "tests/cases/min_max_empty.py::main:t": PARTIAL_TYPES,
    "tests/cases/narrowing_after_calls.py::A.__init__:self.next": PARTIAL_TYPES,
    "tests/cases/narrowing_after_calls.py::A.clear": PLACEHOLDER_USE,
    "tests/cases/narrowing_after_calls.py::n3": NARROWED_UNIONS,
    "tests/cases/narrowing_after_calls.py::n5": NARROWED_UNIONS,
    "tests/cases/narrowing_after_calls.py::n9": NARROWED_UNIONS,
    "tests/cases/narrowing_after_calls.py::n10": NARROWED_UNIONS,
    "tests/cases/raising_operand_order.py::show": INT_FOR_FLOAT,
    "tests/cases/text_changes_container.py::World.__init__:self.k": PARTIAL_TYPES,
    "tests/cases/map_stop_iteration.py::inside": GENERATOR_KINDS,
    "tests/cases/next_default_order.py::bad": BY_DESIGN_RAISE_ONLY,
    "tests/cases/except_as_paths.py::Quiet.__exit__": WITH_UNHINTED,
    "tests/cases/except_as_paths.py::Swallow.__exit__": WITH_UNHINTED,
    "tests/cases/except_as_paths.py::quiet": NARROWED_UNIONS,
    "tests/cases/except_as_paths.py::swallowed": NARROWED_UNIONS,
    "tests/cases/callable_module_function.py::Counter.bump": PLACEHOLDER_USE,   # a module function stored as a value before its result is inferred
    "tests/cases/except_name_closure.py::lam:fs": NESTED_FUNCTIONS,
    "tests/cases/generic_constrained_default.py::dflt": GENERIC_CLASSES,
    "tests/cases/generic_constrained_default.py::second": GENERIC_CLASSES,
    "tests/cases/list_display_compare.py::g": SUBCLASS_PARAMETER,
    "tests/cases/match_subclass_patterns.py::n": NARROWED_UNIONS,
    "tests/cases/match_subclass_patterns.py::m": NARROWED_UNIONS,
    "tests/cases/match_subclass_patterns.py::q": NARROWED_UNIONS,
    "tests/cases/match_subclass_patterns.py::m4": NARROWED_UNIONS,
    "tests/cases/match_subclass_patterns.py::m5": NARROWED_UNIONS,
    "tests/cases/match_subclass_patterns.py::k": NARROWED_UNIONS,
    "tests/cases/dict_keys_taken.py::main:empty": PARTIAL_TYPES,
    "tests/cases/id_identity.py::main:d": PARTIAL_TYPES,
    "tests/cases/id_identity.py::main:below": PARTIAL_TYPES,
    "tests/cases/id_identity.py::main:keep": PARTIAL_TYPES,
    "tests/cases/id_numbers.py::main:d": PARTIAL_TYPES,
    "tests/cases/id_numbers.py::main:s": PARTIAL_TYPES,
    "tests/cases/std_itertools_inline.py::add": FUNCTION_VALUE_ONLY,
    "tests/cases/std_itertools_inline.py::label": FUNCTION_VALUE_ONLY,
    "tests/cases/tuple_of_ops.py::collect": VARARGS,
    "tests/cases/shadow_roots.py::Resource.__enter__": PLACEHOLDER_USE,
    "tests/cases/shadow_roots.py::Resource.__exit__": WITH_UNHINTED,
    "tests/cases/int_big_conversions.py::pop_none:xs": PARTIAL_TYPES,
    "tests/cases/isinstance_evaluated.py::made": "a conditional expression of a class and its subclass: inference does not write their common base",
    "tests/cases/none_yielded.py::beats": GENERATOR_KINDS,
    "tests/cases/none_yielded.py::nodes:last": PARTIAL_TYPES,
    "tests/cases/none_yielded.py::outer": GENERATOR_KINDS,
    "tests/cases/none_yielded.py::returned": GENERATOR_KINDS,
    "tests/cases/none_yielded.py::sent": GENERATOR_KINDS,
    "tests/cases/with_swallow_narrowing.py::Guard.__exit__": WITH_UNHINTED,
    "tests/cases/with_swallow_narrowing.py::Node.__init__": PARTIAL_TYPES,
    "tests/cases/with_swallow_narrowing.py::raised": NARROWED_UNIONS,
    "tests/cases/decorated_main.py::show": DECORATORS,
    "tests/cases/decorated_main.py::first": DECORATORS,
    "tests/cases/decorated_main.py::main": DECORATORS,
    "tests/cases/decorated_main.py::other": DECORATORS,
    "tests/cases/decorators_classes.py::register": DECORATORS,
    "tests/cases/decorators_classes.py::tagged": DECORATORS,
    "tests/cases/decorators_classes.py::plain": DECORATORS,
    "tests/cases/decorators_classes.py::named": DECORATORS,
    "tests/cases/decorators_expanded.py::twice": DECORATORS,
    "tests/cases/decorators_expanded.py::twice.wrapper": DECORATORS,
    "tests/cases/decorators_expanded.py::add": DECORATORS,
    "tests/cases/decorators_expanded.py::add.deco": DECORATORS,
    "tests/cases/decorators_expanded.py::add.deco.inner": DECORATORS,
    "tests/cases/decorators_expanded.py::log": DECORATORS,
    "tests/cases/decorators_expanded.py::log.wrapper": DECORATORS,
    "tests/cases/decorators_expanded.py::shout": DECORATORS,
    "tests/cases/decorators_expanded.py::shout.deco": DECORATORS,
    "tests/cases/decorators_expanded.py::shout.deco.wrapper": DECORATORS,
    "tests/cases/decorators_expanded.py::inc": DECORATORS,
    "tests/cases/decorators_expanded.py::dec": DECORATORS,
    "tests/cases/decorators_expanded.py::area": DECORATORS,
    "tests/cases/decorators_expanded.py::greet": DECORATORS,
    "tests/cases/decorators_expanded.py::nothing": DECORATORS,
    "tests/cases/decorators_expanded.py::down": DECORATORS,
    "tests/cases/decorators_raise.py::bad": DECORATORS,
    "tests/cases/decorators_raise.py::f": DECORATORS,
    "tests/cases/decorators_state.py::note": DECORATORS,
    "tests/cases/decorators_state.py::counted": DECORATORS,
    "tests/cases/decorators_state.py::one": DECORATORS,
    "tests/cases/decorators_state.py::two": DECORATORS,
    "tests/cases/decorators_state.py::outer.inner": DECORATORS,
    "tests/cases/decorators_traceback.py::guard": DECORATORS,
    "tests/cases/decorators_traceback.py::guard.checked": DECORATORS,
    "tests/cases/decorators_traceback.py::kept": DECORATORS,
    "tests/cases/decorators_traceback.py::root": DECORATORS,
    "tests/cases/decorators_traceback.py::other": DECORATORS,
    "tests/cases/decorators_values.py::twice": DECORATORS,
    "tests/cases/decorators_values.py::repeat": DECORATORS,
    "tests/cases/decorators_values.py::memo": DECORATORS,
    "tests/cases/decorators_values.py::inc": DECORATORS,
    "tests/cases/decorators_values.py::fib": DECORATORS,
    "tests/cases/decorators_values.py::log": DECORATORS,
    "tests/cases/decorators_values.py::s": DECORATORS,
    "tests/cases/decorators_values.py::main": DECORATORS,
    "tests/cases/isinstance_generic.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic.py::Num.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic.py::Pair.__init__": GENERIC_CLASSES,
    "tests/cases/isinstance_generic.py::opt": NARROWED_UNIONS,
    "tests/cases/isinstance_generic.py::member": NARROWED_UNIONS,
    "tests/cases/isinstance_generic.py::either": NARROWED_UNIONS,
    "tests/cases/isinstance_generic.py::three": NARROWED_UNIONS,
    "tests/cases/isinstance_generic.py::not_box": NARROWED_UNIONS,
    "tests/cases/isinstance_generic.py::total": NARROWED_UNIONS,
    "tests/cases/star_targets.py::others": VARIADIC_TUPLE,
    "tests/cases/star_targets_module.py::summed": VARARGS,
    "tests/cases/decorators_paramspec_state.py::count": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::count.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::register": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::register.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::once": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::once:last": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::once.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::history": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::history.deco": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::history.deco:results": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::history.deco.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::history.deco.wrapper.note": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::add": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::shout": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::compute": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::half": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::name": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::nothing": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::twice_at_most": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::twice_at_most.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::Shape.area": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::Shape.label": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::Shape.scale": DECORATORS,
    "tests/cases/decorators_paramspec_state.py::Cube.area": DECORATORS,
    "tests/cases/decorators_paramspec_threads.py::locked": DECORATORS,
    "tests/cases/decorators_paramspec_threads.py::locked:seen": DECORATORS,
    "tests/cases/decorators_paramspec_threads.py::locked.wrapper": DECORATORS,
    "tests/cases/decorators_paramspec_threads.py::work": DECORATORS,
    "tests/cases/decorators_paramspec_threads.py::other": DECORATORS,
    "tests/cases/decorators_wrappers.py::retry": DECORATORS,
    "tests/cases/decorators_wrappers.py::retry.deco": DECORATORS,
    "tests/cases/decorators_wrappers.py::retry.deco.wrapper": DECORATORS,
    "tests/cases/decorators_wrappers.py::parse": DECORATORS,
    "tests/cases/decorators_wrappers.py::timed": DECORATORS,
    "tests/cases/decorators_wrappers.py::timed.wrapper": DECORATORS,
    "tests/cases/decorators_wrappers.py::total": DECORATORS,
    "tests/cases/decorators_wrappers.py::squares": DECORATORS,
    "tests/cases/decorators_wrappers.py::positive": DECORATORS,
    "tests/cases/decorators_wrappers.py::positive.check": DECORATORS,
    "tests/cases/decorators_wrappers.py::even": DECORATORS,
    "tests/cases/decorators_wrappers.py::clash": DECORATORS,
    "tests/cases/default_values_computed.py::g": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::h": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::C.m": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::C.n": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::D.m": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::late": DEFAULT_COMPUTED,
    "tests/cases/default_values_computed.py::recursive": DEFAULT_COMPUTED,
    "tests/cases/assign_reads_itself.py::bad": BY_DESIGN_RAISE_ONLY,
    "tests/cases/assign_reads_itself.py::reads": NARROWED_UNIONS,
    "tests/cases/decorators_exit.py::log": DECORATORS,
    "tests/cases/decorators_exit.py::log.w": DECORATORS,
    "tests/cases/decorators_exit.py::Plain.__enter__": WITH_UNHINTED,
    "tests/cases/decorators_exit.py::Logged.__enter__": DECORATORS,
    "tests/cases/decorators_exit.py::Logged.__exit__": DECORATORS,
    "tests/cases/decorators_exit.py::Typed.__enter__": DECORATORS,
    "tests/cases/decorators_exit.py::Typed.__exit__": DECORATORS,
    "tests/cases/decorators_exit.py::none": BY_DESIGN_ANY,
    "tests/cases/decorators_exit.py::Plain.__exit__": WITH_UNHINTED,
    "tests/cases/decorators_exit.py::One.__exit__": WITH_UNHINTED,
    "tests/cases/exit_object_parameters.py::show": BY_DESIGN_ANY,
    "tests/cases/exit_object_parameters.py::Base.__exit__": SUPER_UNHINTED,
    "tests/cases/exit_object_parameters.py::First.__exit__": WITH_UNHINTED,
    "tests/cases/exit_object_parameters.py::Assigned.__exit__": WITH_UNHINTED,
    "tests/cases/exit_super.py::A.__exit__": SUPER_UNHINTED,
    "tests/cases/exit_star_args.py::Quiet.__exit__": SUPER_UNHINTED,
    "tests/cases/exit_star_args.py::Swallows.__exit__": BY_DESIGN_ANY,
    "tests/cases/exit_star_args.py::Outer.__exit__": BY_DESIGN_ANY,
    "tests/cases/exit_super.py::C.__exit__": SUPER_UNHINTED,
    "tests/cases/exit_super.py::f": NARROWED_UNIONS,
    "tests/cases/exit_super.py::Typed.__exit__": SUPER_UNHINTED,
    "tests/cases/exit_super.py::made": NARROWED_UNIONS,
    "tests/cases/decorators_methods_overrides.py::A.m": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::Base.m": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::Base.n": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::Impl.n": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::loud": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::loud.w": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::plus": DECORATORS,
    "tests/cases/decorators_methods_overrides.py::plus.w": DECORATORS,
    "tests/cases/functools_cache_full.py::f": DECORATORS,
    "tests/cases/functools_cache_names.py::f": DECORATORS,
    "tests/cases/functools_cache_names.py::h": DECORATORS,
    "tests/cases/identity_keys.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/identity_keys.py::Repo.load": DECORATORS,
    "tests/cases/identity_keys.py::Repo.note": DECORATORS,
    "tests/cases/functools_cache_methods.py::Grid.name": DECORATORS,
    "tests/cases/functools_cache_methods.py::Grid.show": DECORATORS,
    "tests/cases/functools_cache_methods.py::Grid.ways": DECORATORS,
    "tests/cases/functools_cache_methods.py::Node.total": DECORATORS,
    "tests/cases/decorators_closures.py::a": DECORATORS,
    "tests/cases/decorators_closures.py::b": DECORATORS,
    "tests/cases/decorators_closures.py::bad": DECORATORS,
    "tests/cases/decorators_closures.py::down": DECORATORS,
    "tests/cases/decorators_closures.py::four": DECORATORS,
    "tests/cases/decorators_closures.py::kept": DECORATORS,
    "tests/cases/decorators_closures.py::kept.w": DECORATORS,
    "tests/cases/decorators_closures.py::one": DECORATORS,
    "tests/cases/decorators_closures.py::ordered": DECORATORS,
    "tests/cases/decorators_closures.py::ordered.w": DECORATORS,
    "tests/cases/decorators_closures.py::scaled": DECORATORS,
    "tests/cases/decorators_closures.py::scaled.deco": DECORATORS,
    "tests/cases/decorators_closures.py::scaled.deco.w": DECORATORS,
    "tests/cases/decorators_closures.py::three": DECORATORS,
    "tests/cases/decorators_closures.py::two": DECORATORS,
    "tests/cases/decorators_closures.py::up": DECORATORS,
    "tests/cases/decorators_closures.py::wrap": DECORATORS,
    "tests/cases/decorators_closures.py::wrap.w": DECORATORS,
    "tests/cases/functools_cache.py::bad": DECORATORS,
    "tests/cases/functools_cache.py::fib": DECORATORS,
    "tests/cases/functools_cache.py::say": DECORATORS,
    "tests/cases/functools_cache.py::small": DECORATORS,
    "tests/cases/functools_cache.py::zero": DECORATORS,
    "tests/cases/functools_cache_calls.py::again": DECORATORS,
    "tests/cases/functools_cache_calls.py::deep": DECORATORS,
    "tests/cases/functools_cache_depth.py::deep": DECORATORS,
    "tests/cases/optional_equals_none.py::classes": "the first call gives only None, and == of two None is not supported",
    "tests/cases/optional_equals_none.py::f": "the first call gives only None, and == of two None is not supported",
    "tests/cases/functools_cache_calls.py::fail": DECORATORS,
    "tests/cases/functools_cache_calls.py::maybe": DECORATORS,
    "tests/cases/functools_cache_calls.py::now": DECORATORS,
    "tests/cases/functools_cache_calls.py::pick": DECORATORS,
    "tests/cases/functools_cache_objects.py::double": DECORATORS,
    "tests/cases/functools_cache_objects.py::edges": DECORATORS,
    "tests/cases/functools_cache_objects.py::show": DECORATORS,
    "tests/cases/functools_cache_objects.py::words": DECORATORS,
    "tests/cases/decorators_none_result.py::q": DECORATORS,
    "tests/cases/decorators_none_result.py::q.wrapper": DECORATORS,
    "tests/cases/decorators_none_result.py::say": DECORATORS,
    "tests/cases/decorators_methods.py::A.go": DECORATORS,
    "tests/cases/decorators_methods.py::B.go": DECORATORS,
    "tests/cases/decorators_methods.py::C.__str__": DECORATORS,
    "tests/cases/decorators_methods.py::C.add": DECORATORS,
    "tests/cases/decorators_methods.py::C.both": DECORATORS,
    "tests/cases/decorators_methods.py::C.fact": DECORATORS,
    "tests/cases/decorators_methods.py::C.m": DECORATORS,
    "tests/cases/decorators_methods.py::C.more": DECORATORS,
    "tests/cases/decorators_methods.py::C.name": DECORATORS,
    "tests/cases/decorators_methods.py::C.plain": DECORATORS,
    "tests/cases/decorators_methods.py::C.say": DECORATORS,
    "tests/cases/decorators_methods.py::D.add": DECORATORS,
    "tests/cases/decorators_methods.py::log": DECORATORS,
    "tests/cases/decorators_methods.py::log.wrapper": DECORATORS,
    "tests/cases/decorators_methods.py::note": DECORATORS,
    "tests/cases/decorators_methods.py::note.deco": DECORATORS,
    "tests/cases/decorators_methods.py::note.deco.inner": DECORATORS,
    "tests/cases/decorators_methods.py::times": DECORATORS,
    "tests/cases/decorators_methods.py::times.deco": DECORATORS,
    "tests/cases/decorators_methods.py::times.deco.inner": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Base.go": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/decorators_methods_classes.py::Box.get": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Box.put": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Box.val": DECORATORS,
    "tests/cases/decorators_methods_classes.py::E.twice": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Grand.fail": DECORATORS,
    "tests/cases/decorators_methods_classes.py::Grand.go": DECORATORS,
    "tests/cases/decorators_methods_classes.py::P2.__eq__": DECORATORS,
    "tests/cases/decorators_methods_classes.py::P2.dist": DECORATORS,
    "tests/cases/decorators_methods_classes.py::P2.plus": DECORATORS,
    "tests/cases/decorators_methods_classes.py::P2.size": DECORATORS,
    "tests/cases/decorators_methods_classes.py::chk": DECORATORS,
    "tests/cases/decorators_methods_classes.py::chk.wrapper": DECORATORS,
    "tests/cases/decorators_methods_classes.py::swap": DECORATORS,
    "tests/cases/decorators_methods_classes.py::swap.inner": DECORATORS,
    "tests/cases/decorators_shadowing.py::times": DECORATORS,
    "tests/cases/decorators_shadowing.py::lam": DECORATORS,
    "tests/cases/decorators_shadowing.py::comp": DECORATORS,
    "tests/cases/decorators_shadowing.py::caught": DECORATORS,
    "tests/cases/decorators_shadowing.py::shadow": DECORATORS,
    "tests/cases/decorators_shadowing.py::opt": DECORATORS,
    "tests/cases/decorators_shadowing.py::opt.deco": DECORATORS,
    "tests/cases/decorators_shadowing.py::opt.deco.inner": DECORATORS,
    "tests/cases/decorators_shadowing.py::limit": DECORATORS,
    "tests/cases/decorators_shadowing.py::limit.deco": DECORATORS,
    "tests/cases/decorators_shadowing.py::limit.deco.inner": DECORATORS,
    "tests/cases/decorators_shadowing.py::quiet": DECORATORS,
    "tests/cases/decorators_shadowing.py::shown": DECORATORS,
    "tests/cases/decorators_shadowing.py::shown.wrapper": DECORATORS,
    "tests/cases/decorators_shadowing.py::bye": DECORATORS,
    "tests/cases/decorators_shadowing.py::quiet.wrapper": DECORATORS,
    "tests/cases/decorators_shadowing.py::a": DECORATORS,
    "tests/cases/decorators_shadowing.py::b": DECORATORS,
    "tests/cases/decorators_shadowing.py::c": DECORATORS,
    "tests/cases/decorators_shadowing.py::d": DECORATORS,
    "tests/cases/decorators_shadowing.py::caught_one": DECORATORS,
    "tests/cases/decorators_shadowing.py::e": DECORATORS,
    "tests/cases/decorators_shadowing.py::g": DECORATORS,
    "tests/cases/decorators_shadowing.py::h": DECORATORS,
    "tests/cases/decorators_shadowing.py::say": DECORATORS,
    "tests/cases/decorators_shadowing.py::two": DECORATORS,
    "tests/cases/protocol_two_ways.py::Bag.size": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_two_ways.py::Rope.size": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_two_ways.py::measure": "a list of two classes of one Protocol: inference does not write the Protocol",
    "tests/cases/protocol_two_ways.py::units": "a list of two classes of one Protocol: inference does not write the Protocol",
    "tests/cases/protocol_called_early.py::measure": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_called_early.py::both": BY_DESIGN_PROTOCOL,
    "tests/cases/taken_after_arguments.py::bad": BY_DESIGN_RAISE_ONLY,
    "tests/cases/taken_after_arguments.py::down": FUNCTION_VALUES,
    "tests/cases/protocol_bound_method.py::Sq.area": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bound_method.py::area_of": BY_DESIGN_PROTOCOL,
    "tests/cases/class_attribute_defaults.py": HIDDEN_NUMBER,
    "tests/cases/class_attributes.py::Cell.__init__": GENERIC_CLASSES,
    "tests/cases/class_constant_names.py::Box.__init__": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/class_constants.py::Stack.push": GENERIC_CLASSES,
    "tests/cases/class_constants.py::make": BASE_CLASS_RESULT,
    "tests/cases/class_constants_values.py::twice": FUNCTION_VALUES,
    "tests/cases/class_level_final.py::A.__init__": INIT_CALLED_LATER,
    "tests/cases/class_level_final.py::A.copy": SELF_HINT,
    "tests/cases/class_level_final.py::A.own": SELF_HINT,
    "tests/cases/class_level_final.py::Low.low": SELF_HINT,
    "tests/cases/class_level_final.py::Shape.another": SELF_HINT,
    "tests/cases/class_level_final.py::Shape.sides": BY_DESIGN_ABSTRACT,
    "tests/cases/class_level_final.py::Shape.unit": SELF_HINT,
    "tests/cases/class_level_methods.py::Counter.clamp": FUNCTION_VALUES,
    "tests/cases/class_level_methods.py::Shape.build": SELF_HINT,
    "tests/cases/class_level_methods.py::Shape.kind": SUPER_UNHINTED,
    "tests/cases/class_level_methods.py::Strict.__init__": UNCALLED,
    "tests/cases/class_level_methods.py::Temperature.zero": FUNCTION_VALUES,
    "tests/cases/class_make_types.py::Listed.__init__": NARROWED_UNIONS,
    "tests/cases/class_make_types.py::Named.__init__": PLACEHOLDER_USE,
    "tests/cases/class_make_types.py::Number.__init__": SUBCLASS_PARAMETER,
    "tests/cases/class_make_types.py::Tag.__init__": NARROWED_UNIONS,
    "tests/cases/class_make_types.py::Tag.held": NARROWED_UNIONS,
    "tests/cases/class_make_types.py::Text.__init__": NARROWED_UNIONS,
    "tests/cases/fault_class_method.py::Level.n": PROPERTY_SETTER,
    "tests/cases/generic_base.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Box.get": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Box.put": SUPER_UNHINTED,
    "tests/cases/generic_base.py::Box.same": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Box.swap": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Box.with_item": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Fault.__init__": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_base.py::Lists.first": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Pairs.key": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Pairs.value": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Stack.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Stack.all": GENERIC_CLASSES,
    "tests/cases/generic_base.py::Stack.push": GENERIC_CLASSES,
    "tests/cases/generic_base.py::first": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_base_match.py::f": NARROWED_UNIONS,
    "tests/cases/generic_base_members.py::Below.again": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::Below.get": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::Below.set": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::Box.__enter__": SELF_HINT,
    "tests/cases/generic_base_members.py::Box.__exit__": WITH_UNHINTED,
    "tests/cases/generic_base_members.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::Box.me": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::Box.when": SELF_HINT,
    "tests/cases/generic_base_members.py::Pair.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::first": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_base_members.py::swap_in": GENERIC_CLASSES,
    "tests/cases/generic_base_members.py::value_or": NARROWED_UNIONS,
    "tests/cases/generic_base_operators.py::Bag.__add__": GENERIC_CLASSES,
    "tests/cases/generic_base_operators.py::Bag.__contains__": OBJECT_PARAMETER,
    "tests/cases/generic_base_operators.py::Bag.__getitem__": GENERIC_CLASSES,
    "tests/cases/generic_base_operators.py::Bag.__iadd__": GENERIC_CLASSES,
    "tests/cases/generic_base_operators.py::Bag.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base_operators.py::Bag.__iter__": GENERIC_CLASSES,
    "tests/cases/global_narrowed_calls.py::show": UNCALLED,
    "tests/cases/global_narrowed_dunders.py::Bag.__contains__": OBJECT_PARAMETER,
    "tests/cases/global_narrowed_dunders.py::Bag.q": PROPERTY_SETTER,
    "tests/cases/global_narrowed_dunders.py::Clearing.__exit__": WITH_UNHINTED,
    "tests/cases/global_narrowed_dunders.py::Mode.rank": PLACEHOLDER_USE,
    "tests/cases/global_narrowed_loops.py::b": LOOPED_FUNCTIONS,
    "tests/cases/global_narrowed_loops.py::g": LOOPED_FUNCTIONS,
    "tests/cases/global_narrowed_references.py": LOOPED_FUNCTIONS,
    "tests/cases/narrowed_lazily.py::H.__init__:self.c": PARTIAL_TYPES,
    "tests/cases/narrowed_lazily.py::loc": NARROWED_UNIONS,
    "tests/cases/nonlocal_narrowed_lazily.py::f:x": PARTIAL_TYPES,
    "tests/cases/nonlocal_narrowed_lazily.py::g:x": PARTIAL_TYPES,
    "tests/cases/nonlocal_narrowed_lazily.py::outer": NARROWED_UNIONS,
    "tests/cases/nonlocal_narrowed_lazily.py::two": NARROWED_UNIONS,
    "tests/cases/property_setters.py::Account.euros": PROPERTY_SETTER,
    "tests/cases/property_setters.py::Account.tags": PROPERTY_SETTER,
    "tests/cases/property_setters.py::Limited.celsius": PROPERTY_SETTER,
    "tests/cases/property_setters.py::Thermostat.celsius": PROPERTY_SETTER,
    "tests/cases/property_setters.py::Thermostat.fahrenheit": PROPERTY_SETTER,
    "tests/cases/typing_self.py::Circle.grow": SELF_HINT,
    "tests/cases/typing_self.py::Circle.set_radius": SELF_HINT,
    "tests/cases/typing_self.py::Resource.__enter__": SELF_HINT,
    "tests/cases/typing_self.py::Resource.__exit__": WITH_UNHINTED,
    "tests/cases/typing_self.py::Shape.__init__:self.parent": PARTIAL_TYPES,
    "tests/cases/typing_self.py::Shape.bigger": SELF_HINT,
    "tests/cases/typing_self.py::Shape.chain": SELF_HINT,
    "tests/cases/typing_self.py::Shape.find": SELF_HINT,
    "tests/cases/typing_self.py::Shape.make": SELF_HINT,
    "tests/cases/typing_self.py::Shape.me": SELF_HINT,
    "tests/cases/typing_self.py::Shape.renamed": SELF_HINT,
    "tests/cases/typing_self.py::Shape.set_scale": SELF_HINT,
    "tests/cases/typing_self.py::Shape.twins": SELF_HINT,
    "tests/cases/typing_self.py::Shape.under": SELF_HINT,
    "tests/cases/typing_self.py::Tree.copy": SELF_HINT,
    "tests/cases/typing_self.py::Vec.__add__": SELF_HINT,
    "tests/cases/typing_self.py::Vec.times": SELF_HINT,
    "tests/cases/typing_self.py::Vec.unit": SELF_HINT,
    "tests/cases/for_place_bound_again.py::Pile.__init__": GENERIC_CLASSES,
    "tests/cases/for_place_bound_again.py::Pile.walk": GENERIC_CLASSES,
    "tests/cases/noalloc_generic_local.py::pick": LINKED_POSITIONS,
    "tests/cases/noalloc_generic_local.py::both": LINKED_POSITIONS,
    "tests/cases/noalloc_generic_local.py::swapped": LINKED_POSITIONS,
    "tests/cases/traceback_field.py::report": BASE_CLASS_RESULT,
    "tests/cases/unset_field_of_field.py": LATE_FIELD_IN_OVERRIDE,
    "tests/cases/format_conversions.py::base": UNCALLED,
    "tests/cases/format_conversions.py::g": GENERIC_CLASSES,
    "tests/cases/methods_collect.py::Num.__lt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Num.__le__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Num.__gt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Num.__ge__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Box.__enter__": PLACEHOLDER_USE,
    "tests/cases/methods_collect.py::Row.__post_init__": POST_INIT,
    "tests/cases/methods_collect.py::Seen.__post_init__": POST_INIT,
    "tests/cases/methods_collect.py::Loud.said": CALLED_BY_SORT,
    "tests/cases/methods_collect.py::Loud.__lt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Loud.__le__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Loud.__gt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Loud.__ge__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Vague.__lt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Vague.__le__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Vague.__gt__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Vague.__ge__": ORDER_UNHINTED,
    "tests/cases/methods_collect.py::Vague.__eq__": DUNDER_ANY,
    "tests/cases/methods_collect.py::Vague.__ne__": DUNDER_ANY,
    "tests/cases/methods_collect.py::Told.__post_init__": POST_INIT,
    "tests/cases/typing_self_more.py::A.each": SELF_HINT,
    "tests/cases/typing_self_more.py::A.pair": SELF_HINT,
    "tests/cases/typing_self_more.py::A.pick": SELF_HINT,
    "tests/cases/typing_self_more.py::B.go": SELF_HINT,
    "tests/cases/typing_self_more.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/typing_self_more.py::Box.both": GENERIC_CLASSES,
    "tests/cases/typing_self_more.py::Box.put": GENERIC_CLASSES,
    "tests/cases/typing_self_more.py::E.of": SELF_HINT,
    "tests/cases/typing_self_more.py::E.tagged": SELF_HINT,
    "tests/cases/typing_self_more.py::P.swap": SELF_HINT,
    "tests/cases/assignment_expr_idioms.py::attr": NARROWED_UNIONS,
    "tests/cases/assignment_expr_idioms.py::Lexer.__init__:self.cur": PARTIAL_TYPES,
    "tests/cases/assignment_expr_narrowing.py::val": UNION_RESULTS,
    "tests/cases/assignment_expr_narrowing.py::walk": NARROWED_UNIONS,
    "tests/cases/assignment_expr_narrowing.py::main:w": PARTIAL_BY_WALRUS,
    "tests/cases/assignment_expr_reread.py::P.v": PROPERTY_SETTER,
    "tests/cases/assignment_expr_shared.py::cells:seen": PARTIAL_BY_WALRUS,
    "tests/cases/assignment_expr_shared.py::chain": NARROWED_UNIONS,
    "tests/cases/assignment_expr_shared.py::deep": NARROWED_UNIONS,
    "tests/cases/assignment_expr_suspend.py::g": GENERATOR_KINDS,
    "tests/cases/assignment_expr_uses.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/assignment_expr_uses.py::Box.swap": GENERIC_CLASSES,
    "tests/cases/assignment_expr_uses.py::ident": LINKED_POSITIONS,
    "tests/cases/assignment_expr_uses.py::make": BASE_CLASS_RESULT,
    "tests/cases/assignment_expr_uses.py::lit": BY_DESIGN_LITERAL,
    "tests/cases/assignment_expr_uses.py::early": PARTIAL_TYPES,
    "tests/cases/assignment_expr_uses.py::main:h": PARTIAL_BY_WALRUS,
    "tests/cases/assignment_expr_uses.py::main:z": BY_DESIGN_ANY,
    "tests/cases/operators_reflected.py::Delta.__rsub__": NARROWED_UNIONS,
    "tests/cases/operators_reflected.py::Delta.__add__": NARROWED_UNIONS,
    "tests/cases/operators_reflected.py::Delta.__floordiv__": NARROWED_UNIONS,
    "tests/cases/operators_reflected.py::Date.__radd__": UNCALLED,
    "tests/cases/operators_reflected.py::Scale.__radd__": NARROWED_UNIONS,
    "tests/cases/operators_dates.py::timedelta.__radd__": UNCALLED,
    "tests/cases/operators_dates.py::timedelta.__rsub__": UNCALLED,
    "tests/cases/operators_dates.py::timedelta.__mul__": NARROWED_UNIONS,
    "tests/cases/operators_dates.py::date.__add__": UNCALLED,
    "tests/cases/std_heapq_objects.py::Queue.__init__:self.heap": PARTIAL_TYPES,
    "tests/cases/number_methods.py::Span.__round__": NARROWED_UNIONS,
    "tests/cases/override_wider.py::Shape.grown": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Shape.parent": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Shape.label": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Shape.find": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Shape.note": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.grown": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.parent": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.__add__": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.label": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.find": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Square.note": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Tile.find": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Mosaic.grown": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::Mosaic.__add__": WIDER_OVERRIDE,
    "tests/cases/override_wider.py::through_shape": WIDER_OVERRIDE,
    "tests/cases/eq_optional.py::Holder.__init__": NARROWED_UNIONS,
    "tests/cases/protocol_isinstance.py::Square.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::Square.area": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::Dot.area": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::Box.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::side": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::many": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::pattern": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::same": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_isinstance.py::both": BY_DESIGN_PROTOCOL,
    "tests/cases/type_name_union.py::first": NARROWED_UNIONS,
    "tests/cases/type_name_union.py::names": NARROWED_UNIONS,
    "tests/cases/type_name_union.py::Holder.__init__": NARROWED_UNIONS,
    "tests/cases/type_name_union.py::g": NARROWED_UNIONS,
    "tests/cases/type_name_union.py::f": NARROWED_UNIONS,
    "tests/cases/dict_get_union.py::show": NARROWED_UNIONS,
    "tests/cases/eq_optional.py::compare": NARROWED_UNIONS,
    "tests/cases/eq_optional.py::values": NARROWED_UNIONS,
    "tests/cases/overload_methods.py::Delta.__init__": INIT_CALLED_LATER,
    "tests/cases/overload_methods.py::Shelf.__init__": GENERIC_CLASSES,
    "tests/cases/unpack_other_types.py::f": NARROWED_UNIONS,
    "tests/cases/unpack_other_types.py::g": SUBCLASS_PARAMETER,
    "tests/cases/unpack_other_types.py::h": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::after": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::compared": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::conditional": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::displays": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::floats": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::joined": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::operands": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::other_side": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::subclass": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_asked.py::three": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment.py::Node.__init__": PARTIAL_TYPES,
    "tests/cases/narrowed_by_assignment.py::f:node": PARTIAL_TYPES,
    "tests/cases/narrowed_by_assignment.py::g": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment.py::h": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_shared.py::g": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_shared.py::compared": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::truth": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::truth2": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::inst": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::inst2": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::mat": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::eq": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::tr": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::k": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::m": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::n": NARROWED_UNIONS,
    "tests/cases/narrowed_by_assignment_tests.py::loop:best": PARTIAL_TYPES,
    "tests/cases/narrowed_by_assignment_tests.py::loop:last": PARTIAL_TYPES,
    # classes with an order, a hash or arithmetic, and the bounds and parameters that take them
    "tests/cases/eq_asked_more.py::convert": NARROWED_UNIONS,
    "tests/cases/eq_asked_more.py::maybe": NARROWED_UNIONS,
    "tests/cases/eq_asked_more.py::same": NARROWED_UNIONS,
    "tests/cases/generic_base_text.py::Bag.__init__": GENERIC_CLASSES,
    "tests/cases/generic_base_text.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/generic_value_order.py::V.__lt__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::V.__le__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::V.__gt__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::V.__ge__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::Bad.__lt__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::Bad.__le__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::Bad.__gt__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::Bad.__ge__": ORDER_UNHINTED,
    "tests/cases/generic_value_order.py::order": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_value_order.py::least": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/generic_value_order.py::holds": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/hashable_bound.py::V.__lt__": ORDER_UNHINTED,
    "tests/cases/hashable_bound.py::V.__le__": ORDER_UNHINTED,
    "tests/cases/hashable_bound.py::V.__gt__": ORDER_UNHINTED,
    "tests/cases/hashable_bound.py::V.__ge__": ORDER_UNHINTED,
    "tests/cases/hashable_bound.py::unique": GENERIC_CLASSES,
    "tests/cases/hashable_bound.py::ranks": GENERIC_CLASSES,
    "tests/cases/hashable_bound.py::same_hash": GENERIC_CLASSES,
    "tests/cases/hashable_bound.py::names": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/hashable_bound.py::Memo.put": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::poly": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::total": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::dot": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::sign": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::flip": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::scaled": GENERIC_CLASSES,
    "tests/cases/numeric_bound.py::largest": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/numeric_bound.py::Sums.add": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.__init__": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.__add__": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.__sub__": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.__neg__": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.scale": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.dot": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.twice": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.move": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Vec.longer": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::Body.push": GENERIC_CLASSES,
    "tests/cases/numeric_class.py::total": GENERIC_CLASSES,
    "tests/cases/numeric_listed.py::poly": GENERIC_CLASSES,
    "tests/cases/numeric_listed.py::Vec.__init__": GENERIC_CLASSES,
    "tests/cases/numeric_listed.py::Vec.twice": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::V.__lt__": ORDER_UNHINTED,
    "tests/cases/ordered_sorting.py::V.__le__": ORDER_UNHINTED,
    "tests/cases/ordered_sorting.py::V.__gt__": ORDER_UNHINTED,
    "tests/cases/ordered_sorting.py::V.__ge__": ORDER_UNHINTED,
    "tests/cases/ordered_sorting.py::middle": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::ends": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::least": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::Bag.add": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::Bag.take": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::Bag.top": GENERIC_CLASSES,
    "tests/cases/ordered_sorting.py::SubBag.low": GENERIC_CLASSES,
    "tests/cases/ordered_listed.py::V.__le__": ORDER_UNHINTED,
    "tests/cases/ordered_listed.py::V.__ge__": ORDER_UNHINTED,
    "tests/cases/ordered_listed.py::of_bound": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/protocol_bases.py::Text.read": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bases.py::Text.seek": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bases.py::Text.tell": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bases.py::Text.close": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bases.py::Text.flush": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_bases.py::head": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_bases.py::same": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_bases.py::shut": BY_DESIGN_PROTOCOL,
    "tests/cases/read_params.py::total": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::spread": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::mean": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::first": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::pairs": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::middle": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::ends": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::tail": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::swapped": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::price": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::maybe": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::words": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::doubled": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::count": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::Bag.add_all": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::Bag.has_all": READ_ONLY_PARAMETER,
    "tests/cases/read_params.py::Loud.add_all": READ_ONLY_PARAMETER,
    "tests/cases/sum_objects.py::Num.__add__": NARROWED_UNIONS,
    "tests/cases/sum_objects.py::Num.__radd__": NARROWED_UNIONS,
    "tests/cases/sum_objects.py::Strict.__add__": NARROWED_UNIONS,
    "tests/cases/total_ordering.py::ByLe.__le__": ORDER_UNHINTED,
    "tests/cases/total_ordering.py::Version.__lt__": ORDER_UNHINTED,
    "tests/cases/total_ordering.py::Whole.__lt__": ORDER_UNHINTED,
    "tests/cases/total_ordering.py::Raises.__lt__": NARROWED_UNIONS,
    "tests/cases/type_as_function.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/type_as_function.py::Box.of": GENERIC_CLASSES,
    "tests/cases/type_as_function.py::read_all": TYPE_AS_CALLABLE,
    "tests/cases/type_as_function.py::best": TYPE_AS_CALLABLE,
    "tests/cases/type_as_function.py::convert": TYPE_AS_CALLABLE,
    "tests/cases/type_as_function.py::first": TYPE_AS_CALLABLE,
    "tests/cases/type_as_function.py::make": TYPE_AS_CALLABLE,
    "tests/cases/type_as_function.py::maybe": TYPE_AS_CALLABLE,
    "tests/cases/types_closable.py::Door.close": PROTOCOL_CONFORMANCE,
    "tests/cases/types_closable.py::Tape.seek": PROTOCOL_CONFORMANCE,
    "tests/cases/types_closable.py::Tape.tell": PROTOCOL_CONFORMANCE,
    "tests/cases/types_closable.py::Tape.close": PROTOCOL_CONFORMANCE,
    "tests/cases/types_closable.py::Loud.greet": PROTOCOL_CONFORMANCE,
    "tests/cases/types_closable.py::Owner.__init__": BY_DESIGN_PROTOCOL,
    "tests/cases/types_closable.py::size": BY_DESIGN_PROTOCOL,
    "tests/cases/types_closable.py::close_all": BY_DESIGN_PROTOCOL,
    "tests/cases/types_closable.py::finish": BY_DESIGN_PROTOCOL,
    "tests/cases/types_closable_files.py::shut": BY_DESIGN_PROTOCOL,
    "tests/cases/types_closable_files.py::size": BY_DESIGN_PROTOCOL,
    "tests/cases/hashable_listed.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/hashable_listed.py::Two.__init__": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::K.go2": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::K.lo2": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::Later.go4": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::V.__init__": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::V.a": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::V.b": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::g": GENERIC_CLASSES,
    "tests/cases/numeric_called_early.py::K.after": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/numeric_called_early.py::Later.go3": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/ordered_value_classes.py": VALUE_STRUCT_INSTANCE,
    "tests/cases/protocol_defaults.py::A.go": OVERRIDE_DEFAULTS_UNHINTED,
    "tests/cases/protocol_defaults.py::A.named": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_defaults.py::run": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_defaults.py::bound": BY_DESIGN_PROTOCOL,
    "tests/cases/exhausted_cases.py::area": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::keywords": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::values": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::tests": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::either": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::optional": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::colors": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::containers": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::object_first": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::object_tested": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::number_tested": NARROWED_UNIONS,
    "tests/cases/exhausted_cases.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/exhausted_cases.py::Holder.__init__": NARROWED_UNIONS,
    "tests/cases/type_statement.py::area": NARROWED_UNIONS,
    "tests/cases/type_statement.py::total": NARROWED_UNIONS,
    "tests/cases/type_statement.py::speed": BY_DESIGN_LITERAL,
    "tests/cases/type_statement.py::first": NARROWED_UNIONS,
    "tests/cases/type_statement.py::size": NARROWED_UNIONS,
    "tests/cases/type_statement.py::Held.__init__:self.last": PARTIAL_TYPES,
    "tests/cases/type_statement.py::Held.put:out": PARTIAL_TYPES,
    "tests/cases/type_statement_dynamic.py::f": DYNAMIC_MODULE,
    "tests/cases/new_types.py::first": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/new_types.py::find": NEW_TYPE,
    "tests/cases/typing_names.py::stop": NEVER_RETURNS,
    "tests/cases/typing_names.py::again": NEVER_RETURNS,
    "tests/cases/typing_names.py::Parser.fail": NEVER_RETURNS,
    "tests/cases/typing_names.py::old": OLD_NAMES,
    "tests/cases/typing_names.py::literal": OLD_NAMES,
    "tests/cases/typing_names.py::kind": NARROWED_UNIONS,
    "tests/cases/typing_names.py::some": NARROWED_UNIONS,
    "tests/cases/typing_names.py::numbers": OLD_NAMES,
    "tests/cases/typevar_generics.py::swap": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/typevar_generics.py::named": BY_DESIGN_ONE_INSTANCE,
    "tests/cases/typevar_generics.py::Box.__init__": GENERIC_CLASSES,
    "tests/cases/typevar_generics.py::Box.get": GENERIC_CLASSES,
    "tests/cases/typevar_generics.py::Box.both": GENERIC_CLASSES,
    "tests/cases/typevar_generics.py::Pair.__init__": GENERIC_CLASSES,
    "tests/cases/typevar_generics.py::twice": DECORATORS,
    "tests/cases/typevar_generics.py::twice.inner": DECORATORS,
    "tests/cases/typevar_generics.py::show": DECORATORS,
    "tests/cases/typing_forms.py::item": OLD_NAMES,
    "tests/cases/typing_forms.py::size": OLD_NAMES,
    "tests/cases/typing_forms.py::show": PLACEHOLDER_USE,
    "tests/cases/exhausted_bools.py::none_first": NARROWED_UNIONS,
    "tests/cases/exhausted_bools.py::none_last": NARROWED_UNIONS,
    "tests/cases/exhausted_bools.py::among": NARROWED_UNIONS,
    "tests/cases/dynamic_top_lambdas.py::C.go": DYNAMIC_MODULE,
    "tests/cases/hasattr_module_branches.py::tau": "a function defined in both branches of an `if hasattr(module, ...)`: the hints of the one that is compiled are not shown",
    "tests/cases/protocol_property.py::Field.__init__:self.pet": PARTIAL_TYPES,
    "tests/cases/protocol_property.py::Property.name": SUPER_UNHINTED,
    "tests/cases/protocol_property.py::Field.greet": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::Property.pet": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::Property.size": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::Property.greet": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::Data.greet": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::House.animal": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::Cat.greet": PROTOCOL_CONFORMANCE,
    "tests/cases/protocol_property.py::largest": BY_DESIGN_PROTOCOL,
    "tests/cases/protocol_property.py::stored": BY_DESIGN_PROTOCOL,
    "tests/corpus/large_frames.py::Walker.walk": RECURSION,
    "tests/corpus/large_frames.py::attempt": THREAD_TARGETS,
    "tests/corpus/own_private_names.py::Random._next": SUPER_UNHINTED,
    "tests/corpus/own_private_names.py::shape": NARROWED_UNIONS,
    "tests/corpus/own_private_places_dynamic.py::D.__init__": DYNAMIC_MODULE,
    "tests/corpus/own_private_places_dynamic.py::Outer._index.__init__": DYNAMIC_MODULE,
    "tests/corpus/stored_names_std.py::H.handle_starttag": DYNAMIC_MODULE,
    "tests/corpus/own_private_places.py::read": BY_DESIGN_PROTOCOL,
    "tests/corpus/own_private_places.py::write": BY_DESIGN_PROTOCOL,
    "tests/corpus/own_private_names_dynamic.py::Random.__init__": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Random._next": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Random._state": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Random._start": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Below._next": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Annotated.__init__": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Node._start": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Slots.__init__": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::File._packed": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::shape": DYNAMIC_MODULE,
    "tests/corpus/own_private_names_dynamic.py::Zipped.__init__": DYNAMIC_MODULE,
    "tests/corpus/own_private_places_dynamic.py::Outer.make": DYNAMIC_MODULE,
    "tests/corpus/own_private_places_dynamic.py::read": DYNAMIC_MODULE,
    "tests/cases/dynamic_import_dataclasses.py::T.f": DYNAMIC_MODULE,
    "tests/cases/dynamic_protocols.py::f": DYNAMIC_MODULE,
    "tests/cases/dynamic_protocols.py::g": DYNAMIC_MODULE,
    "tests/cases/field_ranges.py::steps": BASE_CLASS_PARAMETER,
    "tests/cases/field_ranges_threads.py::Shared.run": THREAD_TARGETS,
    "tests/cases/std_math_prod.py::total": "called with an empty list alone, which gives no item type",
    "tests/cases/super_init_skipped_word_edges.py::count": BASE_CLASS_PARAMETER,
    "tests/cases/exception_own_attributes.py::outside": BASE_CLASS_PARAMETER,
    'tests/cases/class_declared_fields.py::Box.__init__': GENERIC_CLASSES,
    'tests/cases/module_forms.py::C.__enter__': 'a method called through a Protocol or by a with statement alone needs its result',
    'tests/cases/module_forms.py::C.__exit__': 'a method that only a with statement calls is not inferred',
    'tests/cases/module_forms.py::C.run': 'a method called through a Protocol needs its result',
    'tests/cases/module_forms.py::first': 'xs: inferred list[int], written t.Sequence[T]; result: inferred int, written T',
    'tests/cases/module_forms.py::apply': 'the hints name a type by its module (collections.abc.Callable), and a list is taken for an Iterable',
    'tests/cases/module_forms.py::go': "r: inferred C, written R (a Protocol); m: inferred str, written t.Literal['t.a', 'b']",
    'tests/cases/str_join_tuple.py::listed': VARARGS,
    'tests/cases/str_join_tuple.py::joined': 'a tuple of any length is not inferred',
    "tests/cases/dict_changed_by_runtime.py::grower": GENERATOR_KINDS,
    "tests/cases/dict_changed_in_generators.py::pairs": GENERATOR_KINDS,
    "tests/cases/dyn_typed_dict_reads.py::Shop.__init__": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_reads.py::Shop.__init__:self.empty": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_reads.py::Shop.same": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_steps.py::keep": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_steps.py::grow": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::Names.__init__": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::total": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::order": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::fill": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::drop": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::grow": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::mean": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::maybe": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_dict_taken.py::frozen": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::Zoo.__init__": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::take": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::keep": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::take_o": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::keep_o": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::take_l": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::keep_l": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_sets.py::Shop.__init__:self.none": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_sets.py::order": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_sets.py::grow": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::Bag.__init__": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::Bag.__init__:self.names": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::collect": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::total": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::pick": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::either": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::pairs": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::numbered": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::numbered:out": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::never_called": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints.py::shown": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::Bag.__init__": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::Bag.__init__:self.seen": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::total": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::double": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::count": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py::count:d": DYNAMIC_MODULE,
    "tests/cases/dynamic_bare_hints_inferred.py": DYNAMIC_MODULE,
    "tests/cases/dynamic_bool_in_union.py::after": DYNAMIC_MODULE,
    "tests/cases/dynamic_bool_in_union.py::kind": DYNAMIC_MODULE,
    "tests/cases/dynamic_coroutines_driven.py::fibonacci": DYNAMIC_MODULE,
    "tests/cases/dynamic_generic_class.py::Box.__init__": DYNAMIC_MODULE,
    "tests/cases/dynamic_generic_class.py::Box.get": DYNAMIC_MODULE,
    "tests/cases/dynamic_generic_class.py::second": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_fits.py::P.add": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_fits.py::f": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_fits.py::of": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_fits.py::size": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_fits.py::S.send": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_guarded.py::f": DYNAMIC_MODULE,
    "tests/cases/dynamic_hint_guarded.py::Holder.take": DYNAMIC_MODULE,
    "tests/cases/dynamic_hints_dropped.py::half": DYNAMIC_MODULE,
    "tests/cases/dynamic_hints_dropped.py::Tray.__init__": DYNAMIC_MODULE,
    "tests/cases/dynamic_hints_dropped.py::Tray.any_big": DYNAMIC_MODULE,
    "tests/cases/dynamic_hints_dropped.py::gen": DYNAMIC_MODULE,
    "tests/cases/dynamic_iterator_parameter.py::numbers": DYNAMIC_MODULE,
    "tests/cases/dynamic_iterator_parameter.py::f": DYNAMIC_MODULE,
    "tests/cases/dynamic_packed_arguments.py::total": DYNAMIC_MODULE,
    "tests/cases/dynamic_tuple_boxes.py::rows": DYNAMIC_MODULE,
    "tests/cases/enum_is_optional.py::ways": '`is` is only supported as `is None` / `is not None`, and between two objects, lists, dicts, sets or bytearrays',
    "tests/cases/enum_is_optional.py::sizes": '`is` is only supported as `is None` / `is not None`, and between two objects, lists, dicts, sets or bytearrays',
    "tests/cases/enum_is_optional.py::Edge.__init__:self.way": 'the type of self.way is unknown: annotate it (self.way: T | None = None)',
    "tests/cases/field_counters.py::Tally.step": 'super().step() of a method without hints is not supported yet: annotate Tally.step',
    "tests/cases/field_counters.py::Node.__init__": 'the type of self.left is unknown: annotate it (self.left: T | None = None)',
    "tests/cases/field_counters.py::visit": 'expected Node, got Node | None',
    "tests/cases/generator_as_iterator.py::echo": GENERATOR_KINDS,
    "tests/cases/generator_kept_by.py::cached": 'cached needs a return annotation to be cached',
    "tests/cases/generator_kept_by.py::Q.source": GENERATOR_KINDS,
    "tests/cases/generator_kept_by.py::use": 's: inferred Q, written Source',
    "tests/cases/generator_kept_by.py::captured.step": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::K.__init__:self.kept": 'the type of self.kept is unknown: annotate it (self.kept: T | None = None)',
    "tests/cases/generator_kept_elsewhere.py::K.keeper": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::rest": 'an empty list needs a type: annotate the variable (xs: list[int] = [])',
    "tests/cases/generator_kept_elsewhere.py::by_return": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_exception": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_comprehension": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_any": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_all": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_next": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_next_genexp": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_map": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_zip": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_enumerate": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_generator": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_callable": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_unpack": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::delegate": GENERATOR_KINDS,
    "tests/cases/generator_kept_elsewhere.py::by_yield_from": GENERATOR_KINDS,
    "tests/cases/generator_made_for_loop.py::first": 'first is never called in the program, which a host or another program may call: its callers are not here, so it needs written hints',
    "tests/cases/generator_made_for_loop.py::leave.local": 'function local needs a return annotation',
    "tests/cases/generator_nested_closures.py::outer.g": 'parameter k needs a type annotation',
    "tests/cases/generator_nested_closures.py::outer.h": 'parameter xs needs a type annotation',
    "tests/cases/generic_generator_methods.py::Box.add": 'expected T, got int',
    "tests/cases/generic_generator_methods.py::Box.walk": 'expected Box[T], got Box[T]',
    "tests/cases/generic_generator_methods.py::Box.every": 'a default value for first, whose type has a type parameter, is not supported yet (None is)',
    "tests/cases/generic_generator_methods.py::Box.guarded": 'expected Box[T], got Box[T]',
    "tests/cases/generic_generator_methods.py::Box.twice": 'expected Box[T], got Box[T]',
    "tests/cases/generic_generator_methods.py::Box.repeat": 'T appears in no parameter type, so a call could not infer it',
    "tests/cases/generic_generator_methods.py::Base.__init__": 'the type of T could not be inferred from the arguments',
    "tests/cases/generic_generator_methods.py::Base.walk": 'expected Base[T], got Base[T]',
    "tests/cases/generic_generator_methods.py::Largest.__init__:self.best": 'the type of self.best is unknown: annotate it (self.best: T | None = None)',
    "tests/cases/generic_generator_methods.py::Largest.__init__:self.seen": NARROWED_UNIONS,
    "tests/cases/generic_generator_methods.py::Largest.offer": 'T has no method size',
    "tests/cases/generic_generator_methods.py::lengths": 'b: inferred Box[int], written Box[T]',
    "tests/cases/generic_none_union_nested.py::Box.get": 'this value is never None',
    "tests/cases/generic_none_union_nested.py::Box.first": NARROWED_UNIONS,
    "tests/cases/generic_none_union_nested.py::pair": 'cannot infer one signature for pair: it is called with (int | str, int, tuple[int | str, int]); (Node | None, int, tuple[Node | None, int]), and no type parameters express them; add hints',
    "tests/cases/generic_none_union_nested.py::each": 'a list of None is not supported',
    "tests/cases/generic_none_union_nested.py::u": 'cannot infer one type for the result of u: str here, int before; add a hint',
    "tests/cases/generic_optional.py::Obj.__init__:self.peer": 'the type of self.peer is unknown: annotate it (self.peer: T | None = None)',
    "tests/cases/generic_optional.py::Vector.__init__": 'unknown type T',
    "tests/cases/generic_optional.py::Vector.__init__:self.storage": 'expected T, got None',
    "tests/cases/generic_optional.py::Vector.at": 'T has no attribute peer',
    "tests/cases/generic_optional.py::Vector.append": 'expected T | None, got Obj',
    "tests/cases/generic_optional.py::Vector.remove_first": 'expected Obj | None, got T | None',
    "tests/cases/generic_optional.py::Node.__init__": 'the type of T could not be inferred from the arguments',
    "tests/cases/generic_optional.py::Entry.__init__": NARROWED_UNIONS,
    "tests/cases/generic_optional.py::Map.__init__:self.buckets": 'expected Entry[V], got None',
    "tests/cases/generic_optional.py::Map.get": 'cannot infer one type for the result of Map.get: <unknown> here, V | None before; add a hint: the type of parameter otherwise of Map.get (None where a call leaves it out) could not be determined; add ',
    "tests/cases/generic_optional.py::Map.put": 'expected V | None, got T',
    "tests/cases/generic_optional.py::Map.from_dict": 'expected T | None, got V | None',
    "tests/cases/generic_optional.py::Map.take": 'expected T | None, got V | None',
    "tests/cases/generic_optional.py::first_or": 'the type here is T | None, and this module does not import a class it names: import it, or write the type as a hint (`ms: list[re.Match[str]] = []` with `import re`)',
    "tests/cases/generic_optional.py::through": 'this value is never None',
    "tests/cases/generic_optional.py::pairs": 'unknown type T',
    "tests/cases/generic_optional.py::spaced": 'unknown type T',
    "tests/cases/generic_optional.py::last_seen": 'unknown type T',
    "tests/cases/generic_optional.py::last_seen:seen": 'the type of seen is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_optional.py::same": 'comparing None and int is not supported yet',
    "tests/cases/generic_optional.py::pick": 'unknown type T',
    "tests/cases/generic_optional.py::nested": 'unknown type T',
    "tests/cases/generic_optional.py::text": 'a bound of type str | None is not supported yet (a class, int, float, str, bool, bytes, bytearray or a tuple of those is)',
    "tests/cases/generic_optional.py::drive": 'unknown type T',
    "tests/cases/generic_optional.py::drive:seen": 'expected Callable[[T], None], got Callable[[<unknown>], None]: the type of the elements of seen could not be determined; add a type annotation',
    "tests/cases/generic_optional.py::drive:h": 'the type of h is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_optional_generators.py::Box.__init__:self.items": 'expected Ref, got None',
    "tests/cases/generic_optional_generators.py::Box.walk": 'expected Box[T], got Box[T]',
    "tests/cases/generic_optional_generators.py::latest": 'unknown type T',
    "tests/cases/generic_optional_none.py::f": 'unknown type T',
    "tests/cases/generic_optional_none.py::g": 'unknown type T',
    "tests/cases/generic_optional_none.py::g:o": 'the type of o is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_optional_none.py::h": 'unknown type T',
    "tests/cases/generic_optional_none.py::Cell.__init__:self.v": 'the type of self.v is unknown: annotate it (self.v: T | None = None)',
    "tests/cases/generic_optional_none.py::Cell.put": 'expected T | None, got int',
    "tests/cases/generic_optional_none.py::Cell.get": 'printing a T is not supported yet',
    "tests/cases/generic_optional_none.py::Cell.swap": 'None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)',
    "tests/cases/generic_optional_none.py::Cell.get_or": 'the branches have different types: T and int',
    "tests/cases/generic_optional_none.py::Cell.walrus": 'unknown type T',
    "tests/cases/generic_optional_none.py::through_local": 'unknown type T',
    "tests/cases/generic_optional_none.py::through_local:x": 'the type of x is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_optional_none.py::inner": 'unknown type T',
    "tests/cases/generic_optional_none.py::outer": GENERATOR_KINDS,
    "tests/cases/generic_optional_none.py::Lazy.__init__": 'the type of T could not be inferred from the arguments',
    "tests/cases/generic_optional_none.py::Lazy.__init__:self.got": 'the type of self.got is unknown: annotate it (self.got: T | None = None)',
    "tests/cases/generic_optional_none.py::Lazy.get": 'expected int | None, got T',
    "tests/cases/generic_optional_none.py::read_back": 'None cannot tell the type of T',
    "tests/cases/generic_optional_none.py::main:n": 'the type of n is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_optional_sent.py::apply": GENERATOR_KINDS,
    "tests/cases/generic_optional_sent.py::must": GENERATOR_KINDS,
    "tests/cases/generic_optional_sent.py::echo": 'unknown type T',
    "tests/cases/itertools_of_generators.py::gen": GENERATOR_KINDS,
    "tests/cases/itertools_of_generators.py::echo": GENERATOR_KINDS,
    "tests/cases/local_classes.py::squares.Square.of": 'squares.<locals>.Square$_of needs a return annotation to be cached',
    "tests/cases/min_max_key_changes_list.py::shrink.key": 'key= must be a function of one int (this is <unknown>:def@min_max_key_changes_list:5:4): the type of a value could not be determined; add a type annotation',
    "tests/cases/min_max_key_changes_list.py::texts.key": 'key= must be a function of one str (this is <unknown>:def@min_max_key_changes_list:15:4): the type of a value could not be determined; add a type annotation',
    "tests/cases/min_max_key_changes_list.py::empty:xs": 'unary - on <unknown> is not supported: the type of the elements of xs could not be determined; add a type annotation',
    "tests/cases/min_max_key_changes_list.py::fails.key": 'key= must be a function of one int (this is <unknown>:def@min_max_key_changes_list:34:4): the type of a value could not be determined; add a type annotation',
    "tests/cases/none_only_variable.py::Node.__init__": 'field link is already declared',
    "tests/cases/none_only_variable.py::cut": 'this call returns None, which is not a value: make the call a statement of its own',
    "tests/cases/none_only_variable.py::main:here": 'the type of here is unknown: annotate it (x: T | None = None)',
    "tests/cases/optional_tuple_as_sequence.py::Row.__init__:self.names": DYNAMIC_MODULE,
    "tests/cases/special_methods_raise.py::Differs.__enter__": 'printing a <unknown> is not supported yet: the type of a value could not be determined; add a type annotation',
    "tests/cases/special_methods_raise.py::Differs.__exit__": 'Differs is not a context manager (__enter__ and __exit__)',
    "tests/cases/special_methods_raise.py::main:seen": 'expected list[str], got list[<unknown>]: the type of the elements of seen could not be determined; add a type annotation',
    "tests/cases/super_with_arguments.py::S.name": 'super().name() of a method without hints is not supported yet: annotate S.name',
    "tests/cases/super_with_arguments.py::T.__init__": 'U has no attribute a',
    "tests/cases/yield_from_iterators.py::outer": GENERATOR_KINDS,
    "tests/cases/dict_of_none.py::main:k": 'an empty dict needs a type: annotate the variable (d: dict[str, int] = {})',
    "tests/cases/generic_none_is_none.py::tested": 'unknown type T',
    "tests/cases/generic_none_is_none.py::matched": 'unknown type T',
    "tests/cases/generic_none_is_none.py::first": 'cannot infer one type for the result of first: <unknown> here, T before; add a hint: the type of parameter d of first (None where a call leaves it out) could not be determined; add a type annotation',
    "tests/cases/generic_none_is_none.py::in_list": 'unknown type T',
    "tests/cases/generic_none_is_none.py::in_dict": 'unknown type T',
    "tests/cases/generic_none_is_none.py::in_tuple": 'unknown type T',
    "tests/cases/generic_none_is_none.py::by_next": 'unknown type T',
    "tests/cases/generic_none_is_none.py::in_closure": 'unknown type T',
    "tests/cases/generic_none_is_none.py::in_closure:x": 'the type of x is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_none_is_none.py::none_of": 'the types of the arguments in xs of none_of are not inferred: add a hint to it',
    "tests/cases/generic_none_is_none.py::each": 'unknown type T',
    "tests/cases/generic_none_is_none.py::Box.__init__": 'the type of T could not be inferred from the arguments',
    "tests/cases/generic_none_is_none.py::in_field": 'unknown type T',
    "tests/cases/generic_none_is_none.py::shown": 'a bound of type int | None is not supported yet (a class, int, float, str, bool, bytes, bytearray or a tuple of those is)',
    "tests/cases/generic_none_is_none.py::through_local": 'unknown type T',
    "tests/cases/generic_none_is_none.py::through_local:x": 'the type of x is unknown: annotate it (x: T | None = None)',
    "tests/cases/generic_none_is_none.py::inner": 'unknown type T',
    "tests/cases/generic_none_is_none.py::outer": GENERATOR_KINDS,
    "tests/cases/generic_none_is_none.py::Lazy.__init__": 'the type of T could not be inferred from the arguments',
    "tests/cases/generic_none_is_none.py::Lazy.__init__:self.got": 'the type of self.got is unknown: annotate it (self.got: T | None = None)',
    "tests/cases/generic_none_is_none.py::Lazy.get": 'expected int | None, got T',
    "tests/cases/generic_none_is_none.py::read_back": 'None cannot tell the type of T',
    "tests/cases/none_values.py::Seen.__init__:self.names": 'an empty dict needs a type: annotate the variable (d: dict[str, int] = {})',
    "tests/cases/none_values.py::Seen.__init__:self.last": 'the type of self.last is unknown: annotate it (self.last: T | None = None)',
    "tests/cases/dyn_typed_none.py::Zoo.__init__:self.many": DYNAMIC_MODULE,
    "tests/cases/dyn_typed_none.py::Zoo.__init__:self.ints": DYNAMIC_MODULE,
    "tests/cases/dynamic_import_names.py::_": DYNAMIC_MODULE,
    "tests/cases/dynamic_singledispatch.py::_": DYNAMIC_MODULE,
    "tests/cases/print_starred.py::shown": "the types of the arguments in *values are not inferred",
    "tests/cases/super_two_arguments.py::A.m": "super().m() of a method without hints is not supported yet",
}

# the calls that leave a local's type partial, settled by its first use (COMPILER.md, Inference)
PARTIAL_CALLS = {"list", "dict", "set"}


# programs whose hints are what they test, or whose functions only the runtime calls: no inference is asked of them
NOT_ASKED = {
    "tests/cases/type_is.py": "a result TypeIs[T] is only written, and what it narrows needs the hints of the unions",
    "tests/cases/type_is_dynamic.py": "as type_is.py",
    "tests/cases/protocol_generic.py": "a Protocol's argument is only written, and its classes are checked against it before their methods' types are inferred",
    "tests/cases/protocol_generic_forms.py": "as protocol_generic.py",
    "tests/cases/protocol_among_bases.py": "as protocol_generic.py",
    "tests/cases/narrowing_after_while.py": "what a loop narrows is a union that is only written",
    "tests/cases/isinstance_members_below.py": "as type_is.py",
    "tests/cases/break_in_loop_else.py": "as narrowing_after_while.py",
    "tests/cases/protocol_values_equal.py": "as protocol_generic.py",
    "tests/cases/protocol_either.py": "as protocol_generic.py",
    "tests/cases/protocol_left_out.py": "as protocol_generic.py",
    "tests/corpus/dunder_raises.py": "special methods that raise, each called by an operator or by the runtime alone",
}


def programs() -> list[Path]:
    files = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted((ROOT / "tests" / "corpus").glob("*.py"))
    return [f for f in files if f.relative_to(ROOT).as_posix() not in NOT_ASKED]


# -- stripping ------------------------------------------------------------------------------


@dataclass
class Slot:
    key: str          # QUAL(param), QUAL->, QUAL:target
    target: str       # the parameter's name, "->", or the local's target text
    original: str     # the hint as written


@dataclass
class Unit:
    """What one strip takes out together: a function's signature, or a local's annotation."""
    key: str                                   # QUAL, or QUAL:target
    line: int                                  # the def's line, or the statement's
    function: bool
    slots: list[Slot] = field(default_factory=list)
    type_params: list[ast.type_param] = field(default_factory=list)
    spans: list[tuple[int, int]] = field(default_factory=list)


def is_partial(value: ast.expr | None) -> bool:
    if isinstance(value, ast.Constant) and value.value is None:
        return True
    if isinstance(value, ast.List) and not value.elts:
        return True
    if isinstance(value, ast.Dict) and not value.keys:
        return True
    return (isinstance(value, ast.Call) and isinstance(value.func, ast.Name)
            and value.func.id in PARTIAL_CALLS and not value.args and not value.keywords)


def decorator_names(node: ast.FunctionDef | ast.AsyncFunctionDef) -> set[str]:
    out = set()
    for d in node.decorator_list:
        d = d.func if isinstance(d, ast.Call) else d
        out.add(d.attr if isinstance(d, ast.Attribute) else d.id if isinstance(d, ast.Name) else "")
    return out


def is_protocol(node: ast.ClassDef) -> bool:
    for b in node.bases:
        b = b.value if isinstance(b, ast.Subscript) else b
        if (isinstance(b, ast.Name) and b.id == "Protocol") or (isinstance(b, ast.Attribute) and b.attr == "Protocol"):
            return True
    return False


def arguments(a: ast.arguments) -> list[ast.arg]:
    return [*a.posonlyargs, *a.args, *([a.vararg] if a.vararg else []), *a.kwonlyargs, *([a.kwarg] if a.kwarg else [])]


def children(s: ast.stmt) -> Iterator[list[ast.stmt]]:
    """The statement lists inside a compound statement (not a def or class)."""
    for name in ("body", "orelse", "finalbody"):
        block = getattr(s, name, None)
        if isinstance(block, list) and block and isinstance(block[0], ast.stmt):
            yield block
    for h in getattr(s, "handlers", []):
        yield h.body
    for c in getattr(s, "cases", []):
        yield c.body


class Stripper:
    """The units of a source, found with `ast`, and the source with some of them taken out."""

    def __init__(self, source: str) -> None:
        self.data = source.encode("utf-8")
        self.starts = [0]
        for ln in self.data.splitlines(keepends=True):
            self.starts.append(self.starts[-1] + len(ln))
        self.units: list[Unit] = []
        self.walk(ast.parse(source).body, [], in_function=False)

    def offset(self, line: int | None, col: int | None) -> int:
        """ast's (line, UTF-8 column) as an offset into the source's bytes."""
        assert line is not None and col is not None
        return self.starts[line - 1] + col

    def end(self, node: ast.expr) -> int:
        return self.offset(node.end_lineno, node.end_col_offset)

    def walk(self, body: list[ast.stmt], qual: list[str], in_function: bool) -> None:
        overloaded = {s.name for s in body if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef))
                      and "overload" in decorator_names(s)}
        for s in body:
            if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef)):
                if s.name not in overloaded:
                    self.function(s, qual)
                self.walk(s.body, [*qual, s.name], in_function=True)
            elif isinstance(s, ast.ClassDef):
                if not is_protocol(s):
                    self.walk(s.body, [*qual, s.name], in_function=False)
            else:
                if in_function and isinstance(s, ast.AnnAssign) and is_partial(s.value):
                    self.local(s, qual)
                for block in children(s):
                    self.walk(block, qual, in_function)

    def function(self, f: ast.FunctionDef | ast.AsyncFunctionDef, qual: list[str]) -> None:
        name = ".".join([*qual, f.name])
        u = Unit(name, f.lineno, True, type_params=list(f.type_params))
        for arg in arguments(f.args):
            if arg.annotation is not None:
                start = self.offset(arg.lineno, arg.col_offset) + len(arg.arg.encode("utf-8"))
                u.spans.append((start, self.end(arg.annotation)))
                u.slots.append(Slot(f"{name}({arg.arg})", arg.arg, ast.unparse(arg.annotation)))
        if f.returns is not None:
            arrow = self.data.rindex(b"->", 0, self.offset(f.returns.lineno, f.returns.col_offset))
            u.spans.append((arrow, self.end(f.returns)))
            u.slots.append(Slot(f"{name}->", "->", ast.unparse(f.returns)))
        if f.type_params:
            first = self.offset(f.type_params[0].lineno, f.type_params[0].col_offset)
            last = self.offset(f.type_params[-1].end_lineno, f.type_params[-1].end_col_offset)
            u.spans.append((self.data.rindex(b"[", 0, first), self.data.index(b"]", last) + 1))
        if u.spans:
            self.units.append(u)

    def local(self, s: ast.AnnAssign, qual: list[str]) -> None:
        target = ast.unparse(s.target)
        u = Unit(f"{'.'.join(qual)}:{target}", s.lineno, False)
        u.spans.append((self.end(s.target), self.end(s.annotation)))
        u.slots.append(Slot(u.key, target, ast.unparse(s.annotation)))
        self.units.append(u)

    def stripped(self, units: list[Unit]) -> str:
        """The source with the units' spans taken out; a span over several lines leaves a
        backslash continuation per line, so that every other line keeps its number."""
        out = bytearray()
        pos = 0
        for start, end in sorted(s for u in units for s in u.spans):
            out += self.data[pos:start]
            out += b" \\\n" * self.data[start:end].count(b"\n")
            pos = end
        out += self.data[pos:]
        return out.decode("utf-8")


# -- comparing hints ------------------------------------------------------------------------


class Normal(ast.NodeTransformer):
    """Optional[X] and Union[X, Y] as X | Y, union members in order, typing.X as X, and (with
    [rename]) type parameters renamed by order of first use, their bound or constraints kept."""

    def __init__(self, params: dict[str, str], rename: bool) -> None:
        self.params = params          # a declared type parameter -> its bound, as text ("" if none)
        self.rename = rename
        self.names: dict[str, str] = {}

    def visit_Constant(self, node: ast.Constant) -> ast.AST:
        if isinstance(node.value, str):   # a forward reference, 'C'
            return self.visit(ast.parse(node.value, mode="eval").body)
        return node

    def visit_Attribute(self, node: ast.Attribute) -> ast.AST:
        if isinstance(node.value, ast.Name) and node.value.id == "typing":
            return self.visit(ast.Name(node.attr))
        return self.generic_visit(node)

    def visit_Name(self, node: ast.Name) -> ast.AST:
        if node.id in self.params:
            name = self.names.setdefault(node.id, f"T{len(self.names)}") if self.rename else node.id
            bound = self.params[node.id]
            return ast.Name(f"{name}<{bound}>" if bound else name)
        return node

    def visit_Subscript(self, node: ast.Subscript) -> ast.AST:
        if isinstance(node.value, ast.Name) and node.value.id in ("Optional", "Union"):
            elts = node.slice.elts if isinstance(node.slice, ast.Tuple) else [node.slice]
            if node.value.id == "Optional":
                elts = [*elts, ast.Constant(None)]
            u = elts[0]
            for e in elts[1:]:
                u = ast.BinOp(u, ast.BitOr(), e)
            return self.visit(u)
        return self.generic_visit(node)

    def visit_BinOp(self, node: ast.BinOp) -> ast.AST:
        if isinstance(node.op, ast.BitOr):
            return ast.Name(" | ".join(sorted({ast.unparse(self.visit(m)) for m in union_members(node)})))
        return self.generic_visit(node)


def union_members(node: ast.expr) -> list[ast.expr]:
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.BitOr):
        return union_members(node.left) + union_members(node.right)
    return [node]


def bounds(type_params: list[ast.type_param]) -> dict[str, str]:
    return {tp.name: (ast.unparse(tp.bound) if tp.bound is not None else "")
            for tp in type_params if isinstance(tp, ast.TypeVar)}


def normal(hints: list[str], type_params: dict[str, str], rename: bool = True) -> list[str]:
    """The hints normalised together (type parameters renamed by first use across them all)."""
    n = Normal(type_params, rename)
    return [ast.unparse(n.visit(ast.parse(h, mode="eval").body)) for h in hints]


def as_iterator(hint: str) -> str:
    """Generator[Y, None, None] spelled Iterator[Y] (what inference writes for a generator that
    is neither sent values nor returns one)."""
    e = ast.parse(hint, mode="eval").body
    if (isinstance(e, ast.Subscript) and isinstance(e.value, ast.Name) and e.value.id == "Generator"
            and isinstance(e.slice, ast.Tuple) and len(e.slice.elts) == 3
            and all(isinstance(x, ast.Constant) and x.value is None for x in e.slice.elts[1:])):
        return f"Iterator[{ast.unparse(e.slice.elts[0])}]"
    return hint


TYPE_PARAM = re.compile(r"\bT\d+\b")
SIG_LINE = re.compile(r"^.*?:(\d+): def ([\w.<>]+)(.*)$")
LOCAL_LINE = re.compile(r"^.*?:(\d+): ([\w.]+): (.*)$")


@dataclass
class Inferred:
    signatures: dict[int, ast.FunctionDef]    # by the def's line
    locals: dict[tuple[int, str], str]        # by (line, target)


def parse_inferred(stdout: str) -> Inferred:
    out = Inferred({}, {})
    for ln in stdout.splitlines():
        if m := SIG_LINE.match(ln):
            # (a class defined in a function, `f.<locals>.C`, by its own name, as its hints write it)
            f = ast.parse(f"def _f{re.sub(r'[\w.]+\.<locals>\.', '', m.group(3))}: ...").body[0]
            assert isinstance(f, ast.FunctionDef)
            out.signatures[int(m.group(1))] = f
        elif (m := LOCAL_LINE.match(ln)) and not ln.endswith(": ok"):
            out.locals[(int(m.group(1)), m.group(2))] = m.group(3)
    return out


def inferred_hint(f: ast.FunctionDef, target: str) -> str | None:
    if target == "->":
        return ast.unparse(f.returns) if f.returns is not None else None
    arg = next((a for a in arguments(f.args) if a.arg == target), None)
    return ast.unparse(arg.annotation) if arg is not None and arg.annotation is not None else None


# -- running ---------------------------------------------------------------------------------


def run(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd, env=env)


@dataclass
class Attempt:
    error: str | None = None                                  # the check's errors, if it failed
    problems: dict[str, str] = field(default_factory=dict)    # unit key -> what came back instead
    equivalent: list[str] = field(default_factory=list)       # hints equivalent but spelled otherwise
    renamed: bool = False                                     # type parameters renamed only
    slots: int = 0

    def add(self, unit: Unit, slot: Slot, text: str) -> None:
        what = "result" if slot.target == "->" else slot.target if unit.function else ""
        text = f"{what}: {text}" if what else text
        self.problems[unit.key] = f"{self.problems[unit.key]}; {text}" if unit.key in self.problems else text


@dataclass
class Result:
    name: str
    problems: dict[str, str] = field(default_factory=dict)    # gap key -> what went wrong
    notes: list[str] = field(default_factory=list)
    slots: int = 0
    skipped: str = ""


class Program:
    def __init__(self, path: Path, snakehead: str, cc: str, tmp: Path) -> None:
        self.path = path
        self.name = path.relative_to(ROOT).as_posix()
        self.snakehead = snakehead
        self.cc = cc
        self.work = tmp / path.parent.name / path.stem
        self.st = Stripper(path.read_text(encoding="utf-8"))
        self.count = 0
        self._cpp: list[str] | None = None
        self._python: tuple[str, int] | None = None

    def place(self, units: list[Unit]) -> Path:
        """strip(P, units), written under a directory of its own with P's file name."""
        self.count += 1
        d = self.work / str(self.count)
        d.mkdir(parents=True)
        f = d / self.path.name
        f.write_text(self.st.stripped(units), encoding="utf-8", newline="\n")
        return f

    def attempt(self, units: list[Unit]) -> tuple[Attempt, Path]:
        stripped = self.place(units)
        a = Attempt()
        r = run([self.snakehead, "check", "--no-ast-compare", "--show-inferred", stripped.name], cwd=stripped.parent)
        if r.returncode != 0:
            a.error = r.stderr.strip()
            return a, stripped
        inferred = parse_inferred(r.stdout)
        for u in units:
            a.slots += len(u.slots)
            if u.function:
                self.compare_signature(u, inferred.signatures.get(u.line), a)
            else:
                slot = u.slots[0]
                got = inferred.locals.get((u.line, slot.target))
                if got is None:
                    a.add(u, slot, f"not inferred (written: {slot.original})")
                elif normal([got], {}) != normal([slot.original], {}):
                    a.add(u, slot, f"inferred {got}, written {slot.original}")
        return a, stripped

    def compare_signature(self, u: Unit, f: ast.FunctionDef | None, a: Attempt) -> None:
        if f is None:
            for slot in u.slots:
                a.add(u, slot, f"not inferred (written: {slot.original})")
            return
        got_raw = [inferred_hint(f, s.target) for s in u.slots]
        present = [(s, g) for s, g in zip(u.slots, got_raw) if g is not None]
        for s, g in zip(u.slots, got_raw):
            if g is None:
                a.add(u, s, f"not inferred (written: {s.original})")
        written_b, got_b = bounds(u.type_params), bounds(f.type_params)
        written = normal([s.original for s, _ in present], written_b)
        got = normal([g for _, g in present], got_b)
        exact_w = normal([s.original for s, _ in present], written_b, rename=False)
        exact_g = normal([g for _, g in present], got_b, rename=False)
        for (s, g_raw), w, g, ew, eg in zip(present, written, got, exact_w, exact_g):
            if ew == eg:
                continue
            if w == g:
                a.renamed = True
            elif (TYPE_PARAM.search(g) and not TYPE_PARAM.search(w)) or as_iterator(s.original) == g_raw:
                # generalised (type parameters where the original was concrete), or the
                # Iterator spelling of a Generator that is neither sent nor returns a value
                a.equivalent.append(f"{s.key}: {s.original} -> {g_raw}")
            else:
                a.add(u, s, f"inferred {g_raw}, written {s.original}")

    def verify(self, a: Attempt, stripped: Path) -> str | None:
        """Step 2: the same C++, or (equivalent hints) the same output as CPython's."""
        if a.equivalent:
            args = next((x for _, py, _, x in CORPUS_PROGRAMS if py == self.name), [])
            b = run([self.snakehead, "build", str(stripped), "--cc", self.cc, "-o", str(stripped.parent / "build")])
            if b.returncode != 0:
                return f"equivalent hints ({'; '.join(a.equivalent)}), and the build failed:\n{b.stdout}{b.stderr}"
            out = run([b.stdout.strip().splitlines()[-1], *args])
            if (out.stdout, out.returncode) != self.python(args):
                return f"equivalent hints ({'; '.join(a.equivalent)}), and a different output from CPython's"
            return None
        if a.renamed:
            return None
        cpp = stripped.parent / "cpp"
        cpp.mkdir()
        r = run([self.snakehead, "cpp", str(stripped), "-o", str(cpp)])
        if r.returncode != 0:
            return f"snakehead cpp failed:\n{r.stderr}"
        mine, theirs = code_lines(cpp), self.original_cpp()
        if mine != theirs:
            i = next((k for k in range(min(len(mine), len(theirs))) if mine[k] != theirs[k]), min(len(mine), len(theirs)))
            return f"the C++ differs from P's at line {i}:\n    {theirs[i:i + 3]}\n    {mine[i:i + 3]}"
        return None

    def original_cpp(self) -> list[str]:
        if self._cpp is None:
            d = self.work / "original"
            d.mkdir(parents=True)
            run([self.snakehead, "cpp", str(self.path), "-o", str(d)])
            self._cpp = code_lines(d)
        return self._cpp

    def python(self, args: list[str]) -> tuple[str, int]:
        if self._python is None:
            r = run([sys.executable, str(self.path), *args], cwd=ROOT, env=PY_ENV)
            self._python = (r.stdout, r.returncode)
        return self._python

    def check(self) -> Result:
        res = Result(self.name)
        orig = run([self.snakehead, "check", "--no-ast-compare", str(self.path)])
        if orig.returncode != 0:
            res.skipped = "the original does not pass snakehead check"
            return res
        units = self.st.units
        res.slots = sum(len(u.slots) for u in units)
        whole, stripped = self.attempt(units)
        if whole.error is None:
            self.collect(res, whole, stripped)
            return res
        explained = False
        for u in units:
            a, stripped = self.attempt([u])
            if a.error is not None:
                explained = True
                res.problems[f"{self.name}::{u.key}"] = "does not check without its hints:\n    " + a.error.replace("\n", "\n    ")
            else:
                self.collect(res, a, stripped, unit=u.key)
        if not explained:
            res.problems[self.name] = "each unit recovers alone, not all together:\n    " + whole.error.replace("\n", "\n    ")
        return res

    def collect(self, res: Result, a: Attempt, stripped: Path, unit: str | None = None) -> None:
        for key, problem in a.problems.items():
            res.problems[f"{self.name}::{key}"] = problem
        if a.problems:
            return
        problem = self.verify(a, stripped)
        if problem is not None:
            res.problems[f"{self.name}::{unit}" if unit else self.name] = problem
        elif a.equivalent:
            res.notes.append("equivalent, same output: " + "; ".join(a.equivalent))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--cc", default="clang", help="the toolchain that builds a program whose hints came back equivalent")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("-v", "--verbose", action="store_true", help="print the known gaps met and the notes")
    ap.add_argument("--print-gaps", action="store_true", help="print every gap met as a KNOWN_GAPS entry")
    ap.add_argument("files", nargs="*", type=Path)
    shard.add_option(ap)
    args = ap.parse_args()
    require_oracle("tests/infer_roundtrip_test.py")
    files = [f.resolve() for f in args.files] or args.shard.of(programs())
    snakehead = str(args.snakehead.resolve())
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(args.jobs) as pool:
        results = list(pool.map(lambda p: Program(p, snakehead, args.cc, Path(d)).check(), files))
    failed = gaps = slots = 0
    seen: set[str] = set()
    for res in results:
        if res.skipped:
            print(f"skip {res.name}: {res.skipped}")
            continue
        slots += res.slots
        for key, problem in res.problems.items():
            seen.add(key)
            if (gap := KNOWN_GAPS.get(key, THREAD_TARGETS if key.startswith("tests/cases/threads_") else None)) is not None:
                gaps += 1
                if args.verbose:
                    print(f"gap  {key}: {gap}")
            else:
                failed += 1
                print(f"FAIL {key}: {problem}")
        if args.verbose:
            for n in res.notes:
                print(f"note {res.name}: {n}")
    if args.print_gaps:
        for res in results:
            for key, problem in res.problems.items():
                reason = next(ln.strip() for ln in problem.splitlines()[1:] + [problem] if "error:" in ln or ln is problem)
                print(f"    {key!r}: {reason!r},")
    names = {r.name for r in results if not r.skipped}
    for key in sorted(KNOWN_GAPS):
        if key.split("::")[0] in names and key not in seen:
            failed += 1
            print(f"FAIL {key}: a known gap no longer met (remove it from KNOWN_GAPS)")
    tested = [r for r in results if not r.skipped]
    clean = sum(1 for r in tested if not r.problems)
    print(f"{clean} of {len(tested)} programs recover all their hints ({slots} hints;"
          f" {gaps} known gaps, {failed} failures)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
