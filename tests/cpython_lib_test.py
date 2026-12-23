# SPDX-License-Identifier: MIT
"""CPython's own tests (Lib/test) of the standard modules in stdlib/, run by Snakehead.

    python tests/cpython_lib_test.py [MODULE...] [--lib DIR] [--cpp] [-k TEXT] [-v] [--snakehead EXE]

The test files are CPython's, of the version running this script (3.14): from DIR (a source tree's
Lib) or fetched from its repository into build/cpython_lib, never kept in this one. Each test
method becomes a program of dynamic code, which has the test's file less its other test methods
and its imports of what Snakehead lacks, and tests/cpython_lib/unittest.py (the assertions) beside
it. It is run under CPython first (a test the cut made fail there is not counted), then on the
register VM. With --cpp the tests that pass on the VM are built through the C++ path too, those of
a class in one program.

A test that does not pass must be named in NOT_RUN with the reason; one named there that passes is
an error too, so that the list stays true. The last lines count them.
"""
from __future__ import annotations

import argparse
import ast
import concurrent.futures
import io
import os
import platform
import re
import shutil
import subprocess
import sys
import tokenize
import unicodedata
import urllib.request
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "cpython_lib"
SHIM = ROOT / "tests" / "cpython_lib"


@dataclass
class Suite:
    files: list[str]
    # Class.test (or Class.*, or *.test): why it is not run
    not_run: dict[str, str] = field(default_factory=dict)
    # changes of the files' text (a regular expression and what replaces it), and modules of
    # tests/cpython_lib put beside the programs, for what a test package shares
    changes: list[tuple[str, str | Callable[[re.Match[str]], str]]] = field(default_factory=list)
    beside: list[str] = field(default_factory=list)
    # of DROPPED, what the programs keep; decorators to leave out, besides those that say where a
    # test runs; whether the statements that read a bytes literal are left out; files whose text
    # goes before each of [files] (the classes theirs derive from)
    keep: set[str] = field(default_factory=set)
    decorators: tuple[str, ...] = ()
    no_bytes: bool = False
    cpp: bool = True   # (not where most tests call a typed function with *args, or a method of a file, held in an Any: VM alone)
    text: bool = False   # bytes literals and binary files are made of text: what is checked is where the files are
    before: list[str] = field(default_factory=list)
    bases: set[str] = field(default_factory=set)   # (classes of these, whose tests run in those derived from them)


# reasons several tests share
BYTES = "a bytes cannot be an Any yet"
COLLECTIONS = "gives dynamic code an object of collections' generic classes, or a namedtuple (no Any holds one yet)"
RE = "needs re"
PICKLE = "uses the pickle protocol"

# the operator module's functions as values, which its generic functions are not yet
OPERATORS = "class _Operators:\n    pass\n\n\noperator = _Operators()\n" + "".join(
    f"operator.{name} = lambda a, b: a {op} b\n" for name, op in (
        ("add", "+"), ("sub", "-"), ("mul", "*"), ("truediv", "/"), ("floordiv", "//"), ("mod", "%"), ("pow", "**"),
        ("eq", "=="), ("ne", "!="), ("lt", "<"), ("le", "<="), ("gt", ">"), ("ge", ">="))) + "\n\n"

SUITES: dict[str, Suite] = {
    "graphlib": Suite(["test_graphlib.py"], {
        "TestTopologicalSort.test_static_order_does_not_change_with_the_hash_seed": "starts CPython as a process",
    }),
    "fnmatch": Suite(["test_fnmatch.py"], changes=[(r"(?m)^(IGNORECASE|NORMSEP) = .*$", r"\1 = False"),
                                                    (r"\bfn=fnmatch\b", "fn=None"), (r"(?m)^        if should_match:$", "        fn = fn or fnmatch\n        if should_match:")], not_run={
        "*.test_mix_bytes_str": BYTES, "FnmatchTestCase.test_bytes": BYTES,
        "FilterTestCase.test_filter": BYTES, "FilterFalseTestCase.test_filterfalse": BYTES,
        "FnmatchTestCase.test_warnings": "needs warnings", "TranslateTestCase.test_translate": RE,
        "TranslateTestCase.test_star_indices_locations": "imports a private name",
    }),
    "calendar": Suite(["test_calendar.py"], changes=[
        (r"\.format\(\*\*format_\)\.encode\(res\)", ".format(**format_)"),
        (r"\bdatetime\.MAXYEAR\b", "9999"), (r"\bsys\.getdefaultencoding\(\)", "'utf-8'"),
        (r"(?ms)^class CommandLineTestCase.*?(?=^class MiscTestCase)", "")], not_run={
        "OutputTestCase.test_yeardatescalendar": "needs datetime", "OutputTestCase.test_illegal_month_error_bases": "a class of two bases",
        **{f"OutputTestCase.test_{t}": "captures what print() writes" for t in ("prweek", "prmonth", "pryear", "format")},
        "CalendarTestCase.test_deprecation_warning": "the module's __getattr__",
        "CalendarTestCase.test_days": "a module as a value", "CalendarTestCase.test_months": "a module as a value",
        **{f"CalendarTestCase.test_{t}": "needs locale" for t in (
            "locale_text_calendar", "locale_html_calendar", "locale_calendars_reset_locale_properly", "locale_calendar_formatweekday",
            "locale_calendar_formatmonthname", "locale_html_calendar_custom_css_class_month_name", "locale_html_calendar_custom_css_class_weekday")},
        "TimegmTestCase.test_timegm": "needs time.gmtime()", "MiscTestCase.test__all__": "a module as a value",
    }),
    "copy": Suite(["test_copy.py"], changes=[
        (r"(?m)^from operator import .*$", "eq, ne = lambda a, b: a == b, lambda a, b: a != b\nlt, le = lambda a, b: a < b, lambda a, b: a <= b\n"
                                           "gt, ge = lambda a, b: a > b, lambda a, b: a >= b\nattrgetter = lambda name: lambda x: getattr(x, name)")], not_run={
        **{f"TestCopy.test_{t}": PICKLE for t in (
            "copy_registry", "deepcopy_registry", "getstate_exc", "copy_inst_getinitargs", "copy_inst_getstate", "copy_inst_setstate", "copy_inst_getstate_setstate",
            "deepcopy_inst_getinitargs", "deepcopy_inst_getstate", "deepcopy_inst_setstate", "deepcopy_inst_getstate_setstate")},
        **{f"TestCopy.test_{t}": "derives a class from a built-in type" for t in (
            "copy_inst_getnewargs", "copy_inst_getnewargs_ex", "deepcopy_inst_getnewargs", "deepcopy_inst_getnewargs_ex", "reduce_4tuple", "reduce_5tuple",
            "deepcopy_dict_subclass", "copy_list_subclass", "deepcopy_list_subclass", "copy_tuple_subclass", "deepcopy_tuple_subclass")},
        **{f"TestCopy.test_{t}": "weak references" for t in (
            "copy_weakref", "deepcopy_weakref", "copy_weakkeydict", "copy_weakvaluedict", "deepcopy_weakkeydict", "deepcopy_weakvaluedict")},
        **{f"TestCopy.test_{t}": "reads an object's __dict__" for t in ("reconstruct_state", "reconstruct_state_setstate", "reduce_6tuple", "reduce_6tuple_none")},
        **{f"TestCopy.test_{t}": "a class whose methods read a local of the test" for t in ("copy_reduce_ex", "copy_reduce", "deepcopy_reduce_ex", "deepcopy_reduce")},
        **{f"TestCopy.test_{t}": "defines __getattribute__" for t in ("copy_cant", "deepcopy_cant")},
        "TestCopy.test_deepcopy_bound_method": "copies a bound method with its object",
        "TestCopy.test_exceptions": "a module as a value", "MiscTestCase.test__all__": "a module as a value",
        "TestCopy.test_copy_atomic": "needs abc.ABCMeta", "TestCopy.test_deepcopy_atomic": "copies a complex",
        "TestCopy.test_copy_bytearray": BYTES, "TestCopy.test_deepcopy_issubclass": "a metaclass",
        "TestReplace.test_replace_method": "defines __new__",
        "TestReplace.test_namedtuple": COLLECTIONS, "TestReplace.test_dataclass": "imports inside the test",
    }),
    "difflib": Suite(["test_difflib.py"], not_run={
        "TestWithAscii.test_opcode_caching": "get_opcodes() gives typed values, a copy each time",
        **{f"{t}": "a private function of the module" for t in (
            "TestSFbugs.test_mdiff_catch_stop_iteration", "TestOutputFormat.test_range_format_unified", "TestOutputFormat.test_range_format_context")},
        "TestSFpatches.test_html_diff": "reads a file", "TestSFpatches.test_recursion_limit": "reads sys.getrecursionlimit()",
        "TestBytes.*": BYTES, "TestInputTypes.test_mixed_types_content": BYTES, "TestInputTypes.test_mixed_types_filenames": BYTES,
        "TestInputTypes.test_mixed_types_dates": BYTES,
    }),
    "fractions": Suite(["test_fractions.py"], changes=[
        (r"(?m)^(from decimal|from test\.support|import numbers|import functools|import typing|import operator|import pickle|from pickle|import fractions).*$", ""),
        (r"(?m)^from copy import .*$", "from copy import copy, deepcopy\nfrom fractions import Fraction"), (r"\bfractions\.Fraction\b", "Fraction"),
        # (the numeric types of its own, registered as numbers.Rational and the like, and complex numbers)
        (r"(?m)^#locate file.*$|^test_dir = .*$|^format_testfile = .*$", ""),
        (r"(?ms)^class DummyFloat.*?(?=^class Ratio:)", "def _components(r):\n    return (r.numerator, r.denominator)\n\n" + OPERATORS),
        (r"\bexcept exc_type as e:", "except Exception as e:\n            self.assertTrue(isinstance(e, exc_type))"),
        (r"\bsys\.hash_info\.modulus", "(2**61 - 1)"), (r"\bsys\.hash_info\.inf", "314159"), (r"(?m)^    @requires_IEEE_754$", ""),
        (r"(?m)^ +self\.assert\w+\(.*\d\.?j\b.*$", "")], not_run={
        **{f"FractionTest.{t}": "needs decimal" for t in ("testInitFromDecimal", "testFromDecimal", "testMixingWithDecimal")},
        **{f"FractionTest.{t}": "uses the numbers module's classes" for t in (
            "testMixedMultiplication", "testMixedDivision", "testMixedIntegerDivision", "testMixedPower", "testComparisonsDummyRational",
            "testComparisonsDummyFloat")},
        **{f"FractionTest.{t}": "needs complex" for t in ("testArithmetic", "testBigComplexComparisons", "test_complex_handling")},
        **{f"FractionTest.{t}": "derives a class from int, or a Fraction with class methods" for t in (
            "test_int_subclass", "testIntGuaranteesIntReturn", "testBoolGuarateesBoolReturn", "test_copy_deepcopy_pickle", "testFromNumber",
            "testFromNumber_subclass")},
        **{f"FractionTest.{t}": "setattr as a value (and no __slots__)" for t in ("testImmutable", "test_slots")},
        "FractionTest.test_three_argument_pow": "pow as a value", "FractionTest.testInitFromIntegerRatio": "a metaclass",
        "FractionTest.testSupportsInt": "isinstance() with typing.SupportsInt", "FractionTest.test_float_format_testfile": "reads a file",
        "FractionTest.test_limit_int": "sets sys.set_int_max_str_digits()",
    }),
    "html": Suite(["test_html.py"]),
    "pprint": Suite(["test_pprint.py"], changes=[
        (r"\bio\.StringIO\b", "unittest.StringIO"), (r"(?m)^ +self.*\beval\(.*$", ""), (r"(?m)^    @cpython_only$", ""),
        (r" 2j, | -6\.-6\.j,|b\"def\",|bytearray\(b\"ghi\"\), | \.\.\.,", " "), (r"int, pprint, pprint\.isrecursive", "int, pprint.isrecursive"),
        (r'(?s)expected = """\\\n([^"]*)"""\n        o = eval\(expected\)', r'expected = """\\\n\1"""\n        o = (\1)')], not_run={
        **{f"QueryTestCase.test_{t}": COLLECTIONS for t in (
            "ordered_dict", "mapping_proxy", "default_dict", "counter", "chainmap", "deque", "user_dict", "user_list", "user_string")},
        **{f"QueryTestCase.test_{t}": "lays out a dataclass, which is its repr() here" for t in (
            "empty_dataclass", "small_dataclass", "larger_dataclass", "dataclass_with_repr", "dataclass_no_repr", "recursive_dataclass", "cyclic_dataclass")},
        **{f"QueryTestCase.test_{t}": "types.SimpleNamespace" for t in (
            "empty_simple_namespace", "small_simple_namespace", "simple_namespace", "simple_namespace_subclass")},
        **{f"QueryTestCase.test_{t}": "derives a class from a built-in type" for t in (
            "container_repr_override_called", "basic_line_wrap", "integer", "set_reprs", "sort_unorderable_values", "width")},
        "QueryTestCase.test_bytes_wrap": BYTES, "QueryTestCase.test_bytearray_wrap": BYTES,
        "QueryTestCase.test_lazy_import": "starts CPython as a process", "QueryTestCase.test_same_as_repr": "a module as a value",
        "QueryTestCase.test_stdout_is_None": "needs contextlib.redirect_stdout()", "QueryTestCase.test_init": "a call that is an error when compiling",
    }),
    "shlex": Suite(["test_shlex.py"], changes=[(r"\bio\.StringIO\b", "unittest.StringIO"),
                                                (r"(?ms)^if not getattr\(shlex.*(?=^if __name__)", "")], not_run={
        "ShlexTest.testSplitNone": "split() takes a str: the error is Snakehead's TypeError",
        "ShlexTest.test_lazy_imports": "starts CPython as a process",
        "ShlexTest.testQuote": "quote() takes a str: None and an int are the compiler's errors",
    }),
    # (each file's tests are a mixin of a case for the Python code and one for the C code: here the
    # mixin is the case. test_speedups tests the C code, test_tool the command line)
    "json": Suite([f"test_json/test_{t}.py" for t in ("decode", "default", "dump", "encode_basestring_ascii", "enum", "fail", "float", "indent",
                                                      "pass1", "pass2", "pass3", "recursion", "scanstring", "separators", "unicode")],
                  changes=[(r"(?m)^from test\.test_json import .*$", "import json\nimport json.decoder\nimport json.encoder\nfrom json_case import PyTest"),
                           (r"(?m)^class (\w+):(\s*\n(?:.*\n)*?class \w+\(\1, PyTest\))", r"class \1(PyTest):\2"),
                           (r"(?m)^class \w+\(\w+, [PC]y?Test\):( pass)?$(\n    .*$|\n(?=\n+    ))*", ""),
                           (r"\bself\.json\.json\.", "json."), (r"\bself\.json\.", "json."), (r"\bself\.JSONDecodeError\b", "json.JSONDecodeError")],
                  beside=["json_case.py"], not_run={
            "TestDecode.test_decimal": "needs decimal",
            "TestDecode.test_bytes": BYTES, "TestDecode.test_string_with_utf8_bom": BYTES,
            "TestDecode.test_object_pairs_hook": COLLECTIONS,
            "TestDecode.test_invalid_input_type": "loads() takes a str: the TypeError is Snakehead's (expected str, got int)",
            "TestDecode.test_limit_int": "sets sys.set_int_max_str_digits()",
            "TestDefault.test_bad_default": COLLECTIONS, "TestDefault.test_ordereddict": COLLECTIONS,
            "TestDump.test_dump_skipkeys": BYTES, "TestDump.test_dump_skipkeys_indent_empty": BYTES, "TestDump.test_skipkeys_indent": BYTES,
            "TestDump.test_encode_evil_dict": "derives a class from dict",
            "TestEncodeBasestringAscii.test_ordered_dict": COLLECTIONS,
            "TestEnum.*": "Enums of floats, and members whose values are computed",
            "TestFail.test_not_serializable": "takes a module as a value",
            "TestRecursion.test_endless_recursion": "encodes a complex",
            "TestSeparators.test_illegal_separators": BYTES,
            "TestUnicode.test_bytes_encode": BYTES, "TestUnicode.test_bytes_decode": BYTES,
            "TestUnicode.test_object_pairs_hook_with_unicode": COLLECTIONS,
        }),
}

FILES: dict[str, Any] = {"beside": ["os_helper.py"], "keep": {"os", "tempfile", "io"}, "no_bytes": True, "cpp": False,
                         "decorators": ("os_helper.", "skip_unless_symlink", "skip_if_ABSTFN", "unittest.expectedFailure", "mock_rename")}

# why the tests of the files' modules that are not run are not: made from their failures
FILES_NOT_RUN: dict[str, dict[str, str]] = {
    "posixpath": {
        **{f"PosixPathTest.test_{t}": BYTES for t in (
            "splitext"
        ).split()},
        **{f"PosixCommonTest.test_{t}": BYTES for t in (
            "normcase"
        ).split()},
        **{f"PosixPathTest.test_{t}": "replaces a function of a module" for t in (
            "ismount_different_device ismount_directory_not_readable relpath"
        ).split()},
        **{f"PosixPathTest.test_{t}": "reads what is private to CPython's module" for t in (
            "fast_paths_in_use"
        ).split()},
        **{f"PosixPathTest.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "expanduser_pwd"
        ).split()},
        **{f"PosixPathTest.test_{t}": "does not run under CPython as cut here" for t in (
            "expanduser_pwd2 realpath_invalid_paths realpath_symlink_loops_strict"
        ).split()},
        **{f"PosixCommonTest.test_{t}": "does not run under CPython as cut here" for t in (
            "import no_argument"
        ).split()},
        **{f"PathLikeTests.test_{t}": "does not run under CPython as cut here" for t in (
            "path_realpath"
        ).split()},
        **{f"PosixPathTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "realpath_curdir realpath_pardir realpath_deep_recursion commonpath"
        ).split()},
        **{f"PosixCommonTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "commonprefix exists_fd"
        ).split()},
        **{f"PathLikeTests.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "path_commonpath"
        ).split()},
        **{f"PosixPathTest.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "realpath_unreadable_symlink realpath_unreadable_symlink_strict"
        ).split()},
        **{f"PosixPathTest.test_{t}": "is skipped here" for t in (
            "realpath_unreadable_directory"
        ).split()},
        **{f"PosixCommonTest.test_{t}": "needs warnings" for t in (
            "abspath realpath nonascii_abspath join_errors relpath_errors exists_bool"
        ).split()},
    },
    "ntpath": {
        **{f"TestNtpath.test_{t}": "does not run under CPython as cut here" for t in (
            "join normpath realpath_strict realpath_invalid_paths realpath_relative realpath_broken_symlinks realpath_symlink_loops "
            "realpath_symlink_loops_strict realpath_symlink_loops_raise realpath_symlink_prefix realpath_nul realpath_permission "
            "expandvars_nonascii abspath sameopenfile con_device"
        ).split()},
        **{f"NtCommonTest.test_{t}": "does not run under CPython as cut here" for t in (
            "import no_argument"
        ).split()},
        **{f"TestNtpath.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "realpath_curdir realpath_curdir_strict realpath_curdir_missing_ok realpath_pardir realpath_pardir_strict "
            "realpath_pardir_missing_ok commonpath isfile_anonymous_pipe"
        ).split()},
        **{f"NtCommonTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "commonprefix exists_fd"
        ).split()},
        **{f"PathLikeTests.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "path_commonpath"
        ).split()},
        **{f"TestNtpath.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "realpath_basic isjunction isfile_named_pipe isdevdrive isdevdrive_fallback"
        ).split()},
        **{f"TestNtpath.test_{t}": "reads what is private to CPython's module" for t in (
            "realpath_cwd nt_helpers fast_paths_in_use"
        ).split()},
        **{f"TestNtpath.test_{t}": "is skipped here" for t in (
            "isfile_driveletter"
        ).split()},
        **{f"NtCommonTest.test_{t}": BYTES for t in (
            "normcase"
        ).split()},
        **{f"NtCommonTest.test_{t}": "needs warnings" for t in (
            "abspath realpath nonascii_abspath join_errors relpath_errors exists_bool"
        ).split()},
    },
    "glob": {
        **{f"GlobTests.test_{t}": BYTES for t in (
            "glob_literal"
        ).split()},
        **{f"GlobTests.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "glob_empty_pattern"
        ).split()},
        **{f"GlobTests.test_{t}": "a form dynamic code does not have" for t in (
            "glob_directory_with_trailing_slash glob_bytes_directory_with_trailing_slash glob_many_open_files"
        ).split()},
        **{f"GlobTests.test_{t}": "does not run under CPython as cut here" for t in (
            "glob_magic_in_drive escape_windows"
        ).split()},
        **{f"GlobTests.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "glob_named_pipe"
        ).split()},
        **{f"GlobTests.test_{t}": "needs warnings" for t in (
            "glob0 glob1"
        ).split()},
        **{f"GlobTests.test_{t}": RE for t in (
            "translate_matching"
        ).split()},
        **{f"GlobTests.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "translate_seps"
        ).split()},
    },
    "pathlib.posix": {
        **{f"PurePosixPathTest.test_{t}": "derives a class from a built-in type" for t in (
            "str_subclass_common"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "compares classes with `is`" for t in (
            "concrete_class"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "a module as a value" for t in (
            "concrete_parser different_parsers_unequal different_parsers_unordered"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "reads what is private to CPython's module" for t in (
            "parse_path_common repr_roundtrips parse_path_posix"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": PICKLE for t in (
            "pickling_common unpicking_3_13"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "eval()" for t in (
            "repr_common"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "fspath_common eq_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "walk_bad_dir walk_many_open_files walk_symlink_location"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "does not run under CPython as cut here" for t in (
            "bytes bytes_exc_message relative_to_common is_relative_to_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "does not run under CPython as cut here" for t in (
            "walk_above_recursion_limit"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "needs warnings" for t in (
            "as_uri_common is_reserved_deprecated as_uri_posix"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "a method whose signature names Self as a value" for t in (
            "with_name_empty with_stem_empty"
        ).split()},
        **{f"PurePosixPathTest.test_{t}": "needs urllib" for t in (
            "as_uri_non_ascii"
        ).split()},
        **{f"PathWalkTest.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "walk_follow_symlinks"
        ).split()},
        **{f"CompatiblePathTest.test_{t}": "a statement in a class's body" for t in (
            "truediv rtruediv"
        ).split()},
    },
    "pathlib.windows": {
        **{f"PureWindowsPathTest.test_{t}": "derives a class from a built-in type" for t in (
            "str_subclass_common str_subclass_windows"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "compares classes with `is`" for t in (
            "concrete_class"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "a module as a value" for t in (
            "concrete_parser different_parsers_unequal different_parsers_unordered"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "constructor_nested_foreign_flavour fspath_common eq_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "walk_bad_dir walk_many_open_files walk_symlink_location"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "reads what is private to CPython's module" for t in (
            "parse_path_common repr_roundtrips parse_path_windows"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": PICKLE for t in (
            "pickling_common unpicking_3_13"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "eval()" for t in (
            "repr_common"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "does not run under CPython as cut here" for t in (
            "bytes bytes_exc_message equivalences_windows relative_to_common is_relative_to_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "does not run under CPython as cut here" for t in (
            "walk_above_recursion_limit"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "needs warnings" for t in (
            "as_uri_common is_reserved_deprecated as_uri_windows"
        ).split()},
        **{f"PureWindowsPathTest.test_{t}": "a method whose signature names Self as a value" for t in (
            "with_name_windows with_name_empty with_stem_windows with_stem_empty"
        ).split()},
        **{f"PathWalkTest.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "walk_follow_symlinks"
        ).split()},
        **{f"CompatiblePathTest.test_{t}": "a statement in a class's body" for t in (
            "truediv rtruediv"
        ).split()},
    },
    "pathlib": {
        **{f"PathTest.test_{t}": "reads what is private to CPython's module" for t in (
            "matches_writablepath_docstrings delete_file delete_dir delete_missing delete_symlink delete_inner_symlink delete_unwritable "
            "parse_path_common repr_roundtrips parse_path_posix"
        ).split()},
        **{f"PathTest.test_{t}": "compares classes with `is`" for t in (
            "concrete_class"
        ).split()},
        **{f"PathTest.test_{t}": "is skipped here" for t in (
            "unsupported_parser"
        ).split()},
        **{f"PathTest.test_{t}": "replaces a function of a module" for t in (
            "absolute_common delete_does_not_choke_on_failing_lstat mkdir_concurrent_parent_creation is_junction_true"
        ).split()},
        **{f"PathTest.test_{t}": "reads the home directory of the users' list" for t in (
            "home"
        ).split()},
        **{f"PathTest.test_{t}": "overrides a method with another signature" for t in (
            "with_segments readlink readlink_unsupported hardlink_to hardlink_to_unsupported rename replace touch_common touch_nochange mkdir "
            "symlink_to symlink_to_unsupported is_dir is_dir_no_follow_symlinks is_file is_file_no_follow_symlinks is_symlink is_junction_false "
            "is_fifo_false is_socket_false is_socket_true is_block_device_false is_char_device_false is_char_device_true is_mount"
        ).split()},
        **{f"PathTest.test_{t}": "does not run under CPython as cut here" for t in (
            "open_common open_unbuffered copy_dir_no_read_permission move_file_other_fs move_file_to_file_other_fs move_file_to_dir_other_fs "
            "move_dir_other_fs move_dir_to_dir_other_fs move_dir_into_itself_other_fs move_file_symlink_other_fs "
            "move_file_symlink_to_itself_other_fs move_dir_symlink_other_fs move_dir_symlink_to_itself_other_fs move_dangling_symlink_other_fs "
            "move_into_other_os move_into_empty_name_other_os owner group mkdir_with_unknown_drive glob_above_recursion_limit "
            "rglob_recurse_symlinks_false expanduser_posix from_uri_posix bytes bytes_exc_message relative_to_common is_relative_to_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "does not run under CPython as cut here" for t in (
            "walk_above_recursion_limit"
        ).split()},
        **{f"PathTest.test_{t}": "a module as a value" for t in (
            "copy_file_preserve_metadata copy_error_handling copy_dir_preserve_metadata complex_symlinks_absolute complex_symlinks_relative "
            "complex_symlinks_relative_dot_dot resolve_common resolve_dot samefile glob_dotdot concrete_parser different_parsers_unequal "
            "different_parsers_unordered"
        ).split()},
        **{f"PathTest.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "copy_file_preserve_metadata_xattrs copy_link_preserve_metadata copy_dir_preserve_metadata_xattrs delete_on_named_pipe is_fifo_true"
        ).split()},
        **{f"PathTest.test_{t}": "reads an OSError's errno held in an Any" for t in (
            "resolve_loop unlink unlink_missing_ok rmdir mkdir_parents mkdir_exist_ok mkdir_exist_ok_with_parent mkdir_with_child_file "
            "mkdir_no_parents_file"
        ).split()},
        **{f"PathTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "resolve_nonexist_relative_issue38671 glob_pathlike glob_dot rglob_pathlike fspath_common eq_common"
        ).split()},
        **{f"PathWalkTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "walk_bad_dir walk_many_open_files walk_symlink_location"
        ).split()},
        **{f"PathTest.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "chmod_follow_symlinks_true owner_no_follow_symlinks group_no_follow_symlinks"
        ).split()},
        **{f"PathWalkTest.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "walk_follow_symlinks"
        ).split()},
        **{f"PathTest.test_{t}": "Path.info" for t in (
            "info_exists_caching info_is_dir_caching info_is_file_caching info_is_symlink_caching glob_posix"
        ).split()},
        **{f"PathTest.test_{t}": "a call that is an error when compiling" for t in (
            "passing_kwargs_errors"
        ).split()},
        **{f"PathTest.test_{t}": "a method of overloads (Path.open) of an Any" for t in (
            "open_mode"
        ).split()},
        **{f"PathTest.test_{t}": "needs urllib" for t in (
            "from_uri_pathname2url_posix as_uri_non_ascii"
        ).split()},
        **{f"PathTest.test_{t}": "derives a class from a built-in type" for t in (
            "str_subclass_common"
        ).split()},
        **{f"PathTest.test_{t}": PICKLE for t in (
            "pickling_common unpicking_3_13"
        ).split()},
        **{f"PathTest.test_{t}": "eval()" for t in (
            "repr_common"
        ).split()},
        **{f"PathTest.test_{t}": "needs warnings" for t in (
            "as_uri_common is_reserved_deprecated as_uri_posix"
        ).split()},
        **{f"PathTest.test_{t}": "a method whose signature names Self as a value" for t in (
            "with_name_empty with_stem_empty"
        ).split()},
        **{f"CompatiblePathTest.test_{t}": "a statement in a class's body" for t in (
            "truediv rtruediv"
        ).split()},
    },
    "shutil": {
        **{f"TestRmTree.test_{t}": BYTES for t in (
            "rmtree_works_on_bytes"
        ).split()},
        **{f"TestRmTree.test_{t}": "dir_fd=, follow_symlinks= or onerror=" for t in (
            "rmtree_fails_on_symlink_onerror rmtree_fails_on_junctions_onerror rmtree_errors rmtree_errors_onerror on_error "
            "both_onerror_and_onexc rmtree_with_dir_fd rmtree_with_dir_fd_unsupported"
        ).split()},
        **{f"TestRmTree.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "rmtree_fails_on_symlink_onexc rmtree_errors_onexc on_exc"
        ).split()},
        **{f"TestCopyTree.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "copytree_with_exclude copytree_arg_types_of_ignore copytree_custom_copy_function copytree_special_func"
        ).split()},
        **{f"TestMove.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "move_file_to_dir_pathlike_src move_file_to_dir_pathlike_dst move_file_special_function move_dir_special_function"
        ).split()},
        **{f"TestRmTree.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "rmtree_fails_on_junctions_onexc rmtree_works_on_junctions rmtree_uses_safe_fd_version_if_available rmtree_on_junction "
            "rmtree_on_named_pipe"
        ).split()},
        **{f"TestCopyTree.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "copytree_winerror copytree_named_pipe copytree_dangling_symlinks"
        ).split()},
        **{f"TestCopy.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "copymode_symlink_to_symlink copystat_handles_harmless_chflags_errors copyxattr copyxattr_symlinks copy2_xattr "
            "dont_copy_file_onto_link_to_itself dont_copy_file_onto_symlink_to_itself copyfile_named_pipe copyfile_same_file"
        ).split()},
        **{f"TestMisc.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "chown"
        ).split()},
        **{f"TestMove.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "existing_file_inside_dest_dir dont_move_dir_in_itself destinsrc_false_negative destinsrc_false_positive destinsrc_symlink_bypass "
            "move_symlink_to_dir_into_dir move_symlink_to_dir_into_symlink_to_dir move_dir_permission_denied"
        ).split()},
        **{f"TestRmTree.test_{t}": "replaces a function of a module" for t in (
            "rmtree_does_not_choke_on_failing_lstat"
        ).split()},
        **{f"TestWhich.test_{t}": "replaces a function of a module" for t in (
            "cwd_win32 cwd_win32_added_before_all_other_path environ_path_empty environ_path_cwd environ_path_missing"
        ).split()},
        **{f"TestCopyFileObj.test_{t}": "replaces a function of a module" for t in (
            "win_impl"
        ).split()},
        **{f"TestGetTerminalSize.test_{t}": "replaces a function of a module" for t in (
            "fallback"
        ).split()},
        **{f"TestRmTree.test_{t}": "a module as a value" for t in (
            "rmtree_fails_on_close"
        ).split()},
        **{f"TestCopyTree.test_{t}": "a module as a value" for t in (
            "copytree_symlinks"
        ).split()},
        **{f"TestCopy.test_{t}": "a module as a value" for t in (
            "copystat_symlinks copy_symlinks copy2 copy2_symlinks"
        ).split()},
        **{f"TestCopyFile.test_{t}": "a module as a value" for t in (
            "w_source_open_fails w_dest_open_fails w_dest_close_fails w_source_close_fails"
        ).split()},
        **{f"TestRmTree.test_{t}": "a form dynamic code does not have" for t in (
            "rmtree_deleted_race_condition"
        ).split()},
        **{f"TestMisc.test_{t}": "reads what is private to CPython's module" for t in (
            "disk_usage"
        ).split()},
        **{f"TestWhich.test_{t}": "reads what is private to CPython's module" for t in (
            "win_path_needs_curdir"
        ).split()},
        **{f"TestWhich.test_{t}": "is skipped here" for t in (
            "non_matching_mode"
        ).split()},
        **{f"TestWhich.test_{t}": "does not run under CPython as cut here" for t in (
            "pathext_checking pathext pathext_with_empty_str pathext_with_multidot_extension pathext_with_null_extension "
            "pathext_extension_ends_with_dot pathext_applied_on_files_in_path same_dir_without_pathext_extension "
            "dir_order_with_pathext_extension dir_order_without_pathext_extension"
        ).split()},
        **{f"TestMove.test_{t}": "does not run under CPython as cut here" for t in (
            "move_file_other_fs move_file_to_dir_other_fs move_dir_other_fs move_dir_to_dir_other_fs move_dir_altsep_to_dir"
        ).split()},
        **{f"TestCopyFileObj.test_{t}": "does not run under CPython as cut here" for t in (
            "content file_not_closed file_offset"
        ).split()},
        **{f"TestGetTerminalSize.test_{t}": "does not run under CPython as cut here" for t in (
            "stty_match"
        ).split()},
        **{f"PublicAPITests.test_{t}": "does not run under CPython as cut here" for t in (
            "module_all_attribute"
        ).split()},
    },
}

# what the tests of files import
HELPERS = [(r"(?m)^@(support|unittest)\..*$", ""), (r"(?m)\bskip_unless_symlink,\s*", ""), (r"(?m)^from test\.support\.os_helper import", "from os_helper import"),
           (r"(?m)^from test\.support import os_helper$", "import os_helper"),
           (r"(?m)^(from test\.support import (?!os_helper).*|from test\.support\.script_helper.*|from unittest import mock|from test import test_\w+"
            r"|import (warnings|genericpath|inspect|string|subprocess)|from tempfile import TemporaryFile|from functools import partial)$", ""),
           (r"(?m)^try:\n    import posix\nexcept ImportError:\n    posix = None$", "")]
# test_genericpath's classes, which the tests of posixpath and ntpath derive theirs from
GENERIC = [(r"(?m)^class GenericTest:$", "class GenericTest(unittest.TestCase):"),
           (r"(?ms)^class TestGenericTest\(.*?(?=^class CommonTest)", ""), (r"(?ms)^class PathLikeTests\(unittest\.TestCase\):\n\n    def setUp.*?(?=^if __name__)", ""),
           (r"test_genericpath\.CommonTest, unittest\.TestCase", "CommonTest"), (r"(?m)^if __name__ == .*\n    unittest\.main\(\)$", ""),
           (r"(?ms)^def create_file\(.*?(?=^class )", "def create_file(filename, data='foo'):\n    with open(filename, 'x') as fp:\n        fp.write(data)\n\n\n"),
           (r"\bcreate_file\(([\w.]+), b", r"create_file(\1, ")]
# realpath()'s tests, each with strict= of several values: here strict is their parameter
STRICT = [(r"(?ms)^def _parameterize.*?(?=^class )", ""), (r"(?m)^    @_parameterize\(.*?\)\n(    (?:@.*\n    )*def )(\w+)\(self, kwargs\):", r"\1\2(self, strict=False):"),
          (r"\*\*kwargs", "strict=strict")]
METHOD = r"(?ms)^    def \w+\(self.*?(?=^    (?:def |@|#)|^class |^\w|\Z)"


def path_class(name: str) -> Callable[[re.Match[str]], str]:
    """For test_pathlib, whose tests name the class they are for self.cls, and often P: its name"""
    def change(m: re.Match[str]) -> str:
        text = m[0]
        if re.search(r"(?m)^ +P = self\.cls$", text):
            text = re.sub(r"\bP\b", f"pathlib.{name}", re.sub(r"(?m)^ +P = self\.cls$", "", text))
        return re.sub(r"\bself\.cls\b", f"pathlib.{name}", text)
    return change


def pathlib_suite(name: str, other: str, parser: str, bases: set[str], not_run: dict[str, str]) -> Suite:
    return Suite(["test_pathlib/test_pathlib.py"], bases=bases, not_run=not_run, text=True, changes=HELPERS + [
        (r"(?ms)^try:\n    import fcntl\n.*?(?=^#\n# Tests for the pure classes)", ""), (r"(?m)^(import (pickle|socket|contextlib|collections)|from urllib.*)$", ""),
        (r"(?m)^    cls = pathlib\.\w+$", "    pass"), (r"(?m)^        name = self\.id\(\).*$", ""), (r"(?m)^        if name in _tests.*\n.*$", ""),
        (r"(?m)^    @" + other + r"\n((?:    @.*\n)*)    def test_", r"\1    def other_"), (METHOD, path_class(name)),
        (r"(?m)^        self\.parser = p\.parser$", ""), (r"\bself\.parser\b", parser), (r"\b(p|pathlib\.\w+)\.parser\b", parser),
        (r"(?ms)^class PurePathSubclassTest.*?(?=^#\n# Tests for the concrete)", ""), 
        (r"(?m)^    (test_\w+|can_symlink) = .*$", ""), (r"\bself\.can_symlink\b", "True"), (r"(?m)^    _check_resolve_relative = .*$", ""), (r"\b_check_resolve_(relative|absolute)\b", "_check_resolve"), (r"\bos_helper\._longpath\b", ""),
        (r"\bpathlib\._os\.\w+\b", "support.absent"), (r"(?ms)^class PosixPathTest.*?(?=^class CompatiblePathTest)", ""),
    ], **(FILES | {"decorators": (*FILES["decorators"], "needs_", "patch_replace", "cpython_only")}))


SUITES |= {
    "posixpath": Suite(["test_posixpath.py"], not_run=FILES_NOT_RUN["posixpath"], before=["test_genericpath.py"], bases={"GenericTest", "CommonTest"}, changes=HELPERS + GENERIC + STRICT + [
        (r"(?ms)^def skip_if_ABSTFN.*?(?=^class )", ""), (r"\bself\.(path|pathmodule)\.", "posixpath."), (r"(?m)^    (path|pathmodule) = posixpath$", "")], **FILES),
    "ntpath": Suite(["test_ntpath.py"], not_run=FILES_NOT_RUN["ntpath"], before=["test_genericpath.py"], bases={"GenericTest", "CommonTest"}, changes=HELPERS + GENERIC + STRICT + [
        (r"(?ms)^try:\n    import nt\n.*?(?=^def _norm)", "HAVE_GETFINALPATHNAME = False\nHAVE_GETSHORTPATHNAME = False\n\n"),
        (r"(?ms)^def _norm\(.*?(?=^class NtpathTestCase)", "def _norm(path):\n    return path\n\n\ndef tester(got, want):\n    if got != want:\n"
         "        raise AssertionError(repr(got) + ' != ' + repr(want))\n\n\n"),
        (r"\bself\.(path|pathmodule)\.", "ntpath."), (r"(?m)^    (path|pathmodule) = ntpath$", "")], **FILES),
    "glob": Suite(["test_glob.py"], not_run=FILES_NOT_RUN["glob"], changes=HELPERS + [(r"(?ms)^    def open_dirfd.*?(?=^    def )", "    def open_dirfd(self):\n        pass\n\n")], **FILES),
    "pathlib.posix": pathlib_suite("PurePosixPath", "needs_windows", "posixpath", {"PurePathTest", "PureWindowsPathTest", "PathTest"}, FILES_NOT_RUN["pathlib.posix"]),
    "pathlib.windows": pathlib_suite("PureWindowsPath", "needs_posix", "ntpath", {"PurePathTest", "PurePosixPathTest", "PathTest"}, FILES_NOT_RUN["pathlib.windows"]),
    "pathlib": pathlib_suite("Path", "needs_windows", "posixpath", {"PurePathTest", "PurePosixPathTest", "PureWindowsPathTest"}, FILES_NOT_RUN["pathlib"]),
    "shutil": Suite(["test_shutil.py"], not_run=FILES_NOT_RUN["shutil"], text=True, changes=HELPERS + [
        (r"(?ms)^from shutil import \(make_archive.*?(?=^from test)", "from shutil import Error, SameFileError\n\n"),
        (r"(?m)^import (unittest\.mock|functools|random|string|contextlib)$", ""), (r"\bos\.(lchmod|chflags|lchflags|mkfifo|getxattr|setxattr)\(", r"support.absent("),
        (r"(?ms)^    @(os_helper|unittest)\.\w*(xattr|mock)\w*\n", ""), (r"\bshutil\._destinsrc\b", "support.absent"),
        (r"(?m)^    to_text_type = .*$", ""), (r"\bself\.to_text_type\b", ""), (r"(?ms)^class TestWhichBytes.*?(?=^class )", ""), (r"(?ms)^try:\n    import grp\n.*?(?=^def create_file)", "UID_GID_SUPPORT = False\n_winapi = None\n\n"),
        (r"(?ms)^def supports_file2file.*?(?=^class BaseTest)", ""), (r"class BaseTest:", "class BaseTest(unittest.TestCase):"), (r"\(BaseTest, unittest\.TestCase\)", "(BaseTest)"),
        (r"(?ms)^class (TestArchives|_?\w*ZeroCopy\w+)\(.*?(?=^class (?!Test\w*ZeroCopy|_))", ""),
        (r"(?ms)^def create_file\(.*?(?=^def rlistdir)", "def create_file(path, content=''):\n    if isinstance(path, tuple):\n        path = os.path.join(*path)\n"
         "    with open(path, 'x', newline='') as fp:\n        fp.write(content)\n\n\ndef read_file(path, binary=False):\n    if isinstance(path, tuple):\n"
         "        path = os.path.join(*path)\n    with open(path, encoding='utf-8') as fp:\n        return fp.read()\n\n\n")], **FILES),
}

# what a test file imports that its programs do without: the names are left undefined, so a test
# that uses one does not compile and needs its reason in NOT_RUN
DROPPED = {"os", "io", "test", "pickle", "doctest", "copyreg", "locale", "weakref", "tempfile", "subprocess", "types", "random",
           "warnings", "datetime", "gc"}


def lib_file(lib: Path | None, name: str) -> Path:
    if lib is not None:
        return lib / "test" / name
    path = WORK / "Lib" / name
    if not path.is_file():
        url = f"https://raw.githubusercontent.com/python/cpython/v{platform.python_version()}/Lib/test/{name}"
        path.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(url) as r:
            path.write_bytes(r.read())
    return path


def test_source(lib: Path | None, suite: Suite, name: str) -> str:
    text = "\n".join(lib_file(lib, n).read_text(encoding="utf-8") for n in [*suite.before, name])
    text = re.sub(r"(?m)^from io import StringIO$", "from unittest import StringIO", text)
    text = re.sub(r"(?m)^from test import support$", "import support", text)
    text = re.sub(r"\\N\{([A-Z0-9 -]+)\}", lambda m: f"\\U{ord(unicodedata.lookup(m[1])):08x}", text)
    if suite.text:
        text = bytes_as_text(text)
    for pattern, new in suite.changes:
        text = re.sub(pattern, new, text)
    text = evaluated(text)
    if suite.no_bytes:
        text = without_bytes(text)
    return hoisted(text)


def bytes_as_text(text: str) -> str:
    """The text with str literals for its bytes literals, and files opened as text."""
    lines = text.splitlines(keepends=True)
    for t in reversed([t for t in tokenize.generate_tokens(io.StringIO(text).readline) if t.type == tokenize.STRING]):
        new = re.sub(r"^[bB]([rR]?)|^([rR])[bB]", lambda m: m[1] or m[2] or "", t.string)
        new = re.sub(r"""^(['"])([rwax]\+?)b(\+?)\1$""", r"\1\2\3\1", new)
        if new != t.string and t.start[0] == t.end[0]:
            line = lines[t.start[0] - 1]
            lines[t.start[0] - 1] = line[:t.start[1]] + new + line[t.end[1]:]
    return re.sub(r"\b(read|write)_bytes\b", r"\1_text", "".join(lines))


def evaluated(text: str) -> str:
    """The text with tester('f(x)', want), which evaluates its first argument, as tester(f(x), want)."""
    lines = text.splitlines()
    for n in ast.walk(ast.parse(text)):
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "tester" and isinstance(n.args[0], ast.Constant):
            a = n.args[0]
            assert isinstance(a.value, str) and a.end_lineno is not None
            if a.end_lineno == a.lineno:
                line = lines[a.lineno - 1]
                lines[a.lineno - 1] = line[:a.col_offset] + a.value.replace("\\", "\\\\") + line[a.end_col_offset:]
    return "\n".join(lines) + "\n"


def without_bytes(text: str) -> str:
    """The text less each simple statement of a function that makes a bytes, or reads a local that
    only such a statement sets: it is most often the bytes twin of the check before it."""
    text = re.sub(r"(?m)^( +for .*)$", lambda m: re.sub(r""", b(["'])[^"']*\\1""", "", m[1]), text)
    lines = text.splitlines()

    def blocks(n: ast.AST) -> list[list[ast.stmt]]:
        return [b for b in (getattr(n, f, None) for f in ("body", "orelse", "finalbody")) if isinstance(b, list)] \
            + [h.body for h in getattr(n, "handlers", [])]

    def simple(body: list[ast.stmt]) -> list[ast.stmt]:
        return [x for s in body for x in ([y for b in blocks(s) for y in simple(b)] if blocks(s) else [s])]

    def makes(s: ast.stmt, names: set[str]) -> bool:
        return any(isinstance(x, ast.Constant) and isinstance(x.value, bytes) or isinstance(x, ast.Attribute) and x.attr in ("fsencode", "encode", "getcwdb")
                   or isinstance(x, ast.Name) and x.id in names for x in ast.walk(s))

    def cut(body: list[ast.stmt], names: set[str]) -> None:
        kept = len(body)
        for s in body:
            if blocks(s):
                for b in blocks(s):
                    cut(b, names)
            elif makes(s, names):
                kept -= 1
                for i in range(s.lineno - 1, s.end_lineno or s.lineno):
                    lines[i] = ""
                if kept == 0:
                    lines[s.lineno - 1] = " " * s.col_offset + "pass"

    for f in [n for n in ast.walk(ast.parse(text)) if isinstance(n, ast.FunctionDef)]:
        names: set[str] = set()
        sets = [(x.id, s) for s in simple(f.body) if isinstance(s, ast.Assign) for t in s.targets for x in ast.walk(t) if isinstance(x, ast.Name)]
        others = {a.arg for a in f.args.args} | {x.id for n in ast.walk(f) if isinstance(n, ast.For) for x in ast.walk(n.target) if isinstance(x, ast.Name)}
        while True:
            more = {n for n, _ in sets if n not in others and all(makes(s, names) for m, s in sets if m == n)}
            if more == names:
                break
            names = more
        cut(f.body, names)
    return "\n".join(lines) + "\n"


def hoisted(text: str) -> str:
    """The text with each class a test method defines, which Snakehead does not take there, at the
    module's top, where the class reads no local of the method."""
    tree = ast.parse(text)
    lines = text.splitlines()
    top: list[str] = []
    taken = {n.name for n in tree.body if isinstance(n, (ast.ClassDef, ast.FunctionDef))}
    for f in [f for c in tree.body if isinstance(c, ast.ClassDef) for f in c.body if isinstance(f, ast.FunctionDef)]:
        local = {x.id for x in ast.walk(f) if isinstance(x, ast.Name) and isinstance(x.ctx, ast.Store)} | {a.arg for a in f.args.args} \
            | {x.name for x in f.body if isinstance(x, ast.FunctionDef)}
        nested = [n for n in f.body if isinstance(n, ast.ClassDef)]
        for n in nested:
            read = {x.id for x in ast.walk(n) if isinstance(x, ast.Name)}
            own = {x.id for x in ast.walk(n) if isinstance(x, ast.Name) and isinstance(x.ctx, ast.Store)} \
                | {a.arg for m in ast.walk(n) if isinstance(m, (ast.FunctionDef, ast.Lambda)) for a in m.args.args}
            if read & (local - own):
                continue
            first = min([n.lineno, *(d.lineno for d in n.decorator_list)]) - 1
            if n.name in taken:   # another method's: a name of its own in this method
                name = next(f"{n.name}{i}" for i in range(2, 1000) if f"{n.name}{i}" not in taken)
                for i in range(first, f.end_lineno or f.lineno):
                    lines[i] = re.sub(rf"\b{n.name}\b(?!')", name, lines[i])
                taken.add(name)
            taken.add(n.name)
            top += ["", ""] + [line[n.col_offset:] for line in lines[first:n.end_lineno]]
            for i in range(first, n.end_lineno or n.lineno):
                lines[i] = ""
            if len(f.body) == 1:
                lines[first] = " " * n.col_offset + "pass"
    if not top:
        return text
    # after the imports at the top
    at = max([0, *(n.end_lineno or 0 for n in tree.body if isinstance(n, (ast.Import, ast.ImportFrom)))])
    return "\n".join(lines[:at] + top + lines[at:]) + "\n"


def kept_import(node: ast.stmt, keep: set[str]) -> bool:
    if isinstance(node, ast.Import):
        return all(a.name.split(".")[0] not in DROPPED - keep for a in node.names)
    if isinstance(node, ast.ImportFrom):
        return (node.module or "").split(".")[0] not in DROPPED - keep
    return True


@dataclass
class Case:
    cls: str
    test: str

    @property
    def name(self) -> str:
        return f"{self.cls}.{self.test}"


def cases_of(tree: ast.Module) -> list[Case]:
    """Each TestCase class's tests, its own and those of its bases in the file."""
    classes = {n.name: n for n in tree.body if isinstance(n, ast.ClassDef)}

    def tests(c: ast.ClassDef) -> list[str]:
        own = [f.name for f in c.body if isinstance(f, ast.FunctionDef) and f.name.startswith("test")]
        for b in c.bases:
            if isinstance(b, ast.Name) and b.id in classes:
                own += [t for t in tests(classes[b.id]) if t not in own]
        return own

    def is_case(c: ast.ClassDef) -> bool:
        return any(ast.unparse(b).split(".")[-1] in ("TestCase", "PyTest") or (isinstance(b, ast.Name) and b.id in classes and is_case(classes[b.id]))
                   for b in c.bases)

    return [Case(n, t) for n, c in classes.items() if is_case(c) for t in tests(c)]


def reached(tree: ast.Module, cases: list[Case]) -> set[str]:
    """The names the tests use, directly or through the functions and classes of the file: a
    helper no test names is left out of its program."""
    defs: dict[str, list[ast.AST]] = {}
    fixed: list[ast.AST] = []   # the statements every program keeps
    tests = {c.test for c in cases}
    for n in tree.body:
        if isinstance(n, ast.FunctionDef):
            defs.setdefault(n.name, []).append(n)
        elif isinstance(n, ast.ClassDef):
            kept: list[ast.AST] = [*n.bases, *n.decorator_list]
            for f in n.body:
                if isinstance(f, ast.FunctionDef) and not f.name.startswith("__") and any(c.cls == n.name for c in cases_of(tree)):
                    defs.setdefault(f.name, []).append(f)
                else:
                    kept.append(f)
            defs.setdefault(n.name, []).extend(kept)
        elif not (isinstance(n, ast.If) and ast.unparse(n.test).startswith("__name__")):
            fixed.append(n)
    seen: set[str] = set()
    todo = [*tests, *(c.cls for c in cases), "setUp", "tearDown"]
    while todo or fixed:
        name = todo.pop() if todo else ""
        if name in seen:
            continue
        seen.add(name)
        for root in defs.get(name, []) if name else [fixed.pop()]:
            for x in ast.walk(root):
                found = x.id if isinstance(x, ast.Name) else x.attr if isinstance(x, ast.Attribute) else None
                if found is not None and (not found.startswith("test") or found in tests or found == "tester"):
                    todo.append(found)
        if name == "":
            seen.discard("")
    return seen


def program(source: str, tree: ast.Module, suite: Suite, cases: list[Case]) -> str:
    """The test file with the methods of [cases] alone, and a main program that calls them."""
    lines = source.splitlines()
    cut: set[int] = set()

    def drop(n: ast.stmt) -> None:
        first = min([n.lineno, *(d.lineno for d in getattr(n, "decorator_list", []))])
        cut.update(range(first, (n.end_lineno or n.lineno) + 1))

    wanted = {c.test for c in cases}
    used = reached(tree, cases)
    for n in tree.body:
        if isinstance(n, (ast.Import, ast.ImportFrom)) and (
                not kept_import(n, suite.keep) or not used & {(a.asname or a.name).split(".")[0] for a in n.names}):
            drop(n)
        elif isinstance(n, ast.If) and ast.unparse(n.test).startswith("__name__"):
            drop(n)
        elif isinstance(n, (ast.FunctionDef, ast.ClassDef)) and n.name not in used:
            drop(n)
        elif isinstance(n, ast.ClassDef):
            kept = 0
            tests = any(c.cls == n.name for c in cases_of(tree))   # (all of another class's methods are kept)
            for f in n.body:
                for d in getattr(f, "decorator_list", []):   # test.support's say where a test runs
                    if ast.unparse(d).startswith(("support.", "unittest.skip", *suite.decorators)):
                        cut.update(range(d.lineno, (d.end_lineno or d.lineno) + 1))
                if isinstance(f, ast.FunctionDef) and (f.name not in wanted if f.name.startswith("test")
                                                       else tests and f.name not in used and not f.name.startswith("__")):
                    drop(f)
                else:
                    kept += 1
            if kept == 0:   # a class of tests alone: a body
                cut.discard(n.body[0].lineno)
                lines[n.body[0].lineno - 1] = " " * n.body[0].col_offset + "pass"
    out = ["# snakehead: dynamic"] + ([] if re.search(r"(?m)^import unittest$", source) else ["import unittest"])
    out += ["" if i + 1 in cut else line for i, line in enumerate(lines)]
    out += ["", "", 'if __name__ == "__main__":']
    for i, c in enumerate(cases):
        out += [f"    case{i} = {c.cls}()",
                "    try:",
                f"        case{i}.setUp()",
                f"        case{i}.{c.test}()",
                f"        case{i}.tearDown()",
                f"        case{i}.doCleanups()",
                f"        print('ok {c.name}')",
                f"    except unittest.SkipTest as e{i}:",
                f"        print('skip {c.name}:', str(e{i}))",
                f"    except Exception as e{i}:",
                f"        print('FAIL {c.name}:', type(e{i}).__name__, str(e{i}))"]
    return "\n".join(out) + "\n"


def run(cmd: list[str], cwd: Path) -> tuple[int, str, str]:
    env = dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat"))
    try:
        r = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return -1, "", "timed out"
    return r.returncode, r.stdout, r.stderr


def fresh(d: Path) -> Path:
    """An empty directory for a program to run in"""
    shutil.rmtree(d, ignore_errors=True)
    d.mkdir()
    return d


def outcome(rc: int, out: str, err: str, name: str) -> str:
    """"ok", or what happened"""
    for line in out.splitlines():
        if line == f"ok {name}":
            return "ok"
        if line.startswith((f"skip {name}:", f"FAIL {name}:")):
            return line
    text = [line for line in (err or out).splitlines() if line.strip()]
    first = next((line for line in text if "error: " in line), text[-1] if text else "no output")
    return f"exit {rc}: {first}"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("modules", nargs="*", help=f"of {', '.join(SUITES)} (default: all)")
    ap.add_argument("--lib", type=Path, help="CPython's Lib directory (default: fetched)")
    ap.add_argument("--cpp", action="store_true", help="build the tests through the C++ path too")
    ap.add_argument("-k", default="", help="only the tests whose Class.test holds this text")
    ap.add_argument("-v", action="store_true", help="name each test")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    args = ap.parse_args()
    require_oracle("tests/cpython_lib_test.py")
    exe = str(args.snakehead.resolve())
    failures = 0
    subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], check=True, stdout=subprocess.DEVNULL)
    shvm = str(ROOT / "build" / "vm" / "shvm")
    for module in args.modules or list(SUITES):
        suite = SUITES[module]
        jobs: list[tuple[Case, Path, str]] = []
        for name in suite.files:
            path = lib_file(args.lib, name)
            source = test_source(args.lib, suite, name)
            tree = ast.parse(source)
            cases = [c for c in cases_of(tree) if args.k in c.name and c.cls not in suite.bases]
            for c in cases:
                d = WORK / module / path.stem / c.name
                d.mkdir(parents=True, exist_ok=True)
                for shim in ["unittest.py", "support.py", *suite.beside]:
                    shutil.copy(SHIM / shim, d / shim)
                (d / "t.py").write_text(program(source, tree, suite, [c]), encoding="utf-8")
                jobs.append((c, d, name))

        if not jobs and not args.k:   # (a change of the text that cut too much)
            failures += 1
            print(f"FAIL {module}: no tests found")

        def one(job: tuple[Case, Path, str]) -> tuple[str, str]:
            c, d, _ = job
            py = outcome(*run([sys.executable, "../t.py"], fresh(d / "run")), c.name)
            made = run([exe, "vm", "t.py"], d)
            return py, outcome(*(run([shvm, "../t.shbc"], fresh(d / "run")) if made[0] == 0 else made), c.name)

        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            results = list(pool.map(one, jobs))
        passed: list[tuple[Case, str]] = []
        listed = 0
        for (c, _, name), (py, vm) in zip(jobs, results):
            why = next((suite.not_run[k] for k in (c.name, f"{c.cls}.*", f"*.{c.test}") if k in suite.not_run), None)
            if vm == "ok":
                passed.append((c, name))
                if why is not None:
                    failures += 1
                    print(f"FAIL {module} {c.name}: passes, drop it from the list of tests not run")
                elif args.v:
                    print(f"ok   {module} {c.name}")
            elif why is not None:
                listed += 1
                if args.v:
                    print(f"note {module} {c.name}: not run ({why})")
            else:
                failures += 1
                print(f"FAIL {module} {c.name}: {vm}" + ("" if py == "ok" else f"  [CPython: {py}]"))
        text = f"{module}: {len(passed)} of {len(jobs)} tests pass on the VM, {listed} not run for a reason listed"
        if args.cpp and suite.cpp:
            built = 0
            groups: dict[tuple[str, str], list[Case]] = {}
            for c, name in passed:
                groups.setdefault((name, c.cls), []).append(c)
            for (name, cls), cases in groups.items():
                source = test_source(args.lib, suite, name)
                d = WORK / module / Path(name).stem / f"{cls}.cpp"
                d.mkdir(parents=True, exist_ok=True)
                for shim in ["unittest.py", "support.py", *suite.beside]:
                    shutil.copy(SHIM / shim, d / shim)
                (d / "t.py").write_text(program(source, ast.parse(source), suite, cases), encoding="utf-8")
                rc, out, err = run([exe, "run", "t.py"], d)
                for c in cases:
                    got = outcome(rc, out, err, c.name)
                    if got == "ok":
                        built += 1
                    else:
                        failures += 1
                        print(f"FAIL {module} {c.name} (C++): {got}")
            text += f", {built} of those {len(passed)} through C++"
        print(text)
    print("ALL OK" if failures == 0 else f"{failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
