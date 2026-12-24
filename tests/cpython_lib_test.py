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
import textwrap
import tokenize
import unicodedata
import urllib.request
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from native_vm import shvm_with
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "cpython_lib"
SHIM = ROOT / "tests" / "cpython_lib"


@dataclass
class Suite:
    files: list[str]
    # Class.test (or Class.*, or *.test): why it is not run
    not_run: dict[str, str] = field(default_factory=dict)
    # changes of the files' text (a regular expression, what replaces it and how often), and modules of
    # tests/cpython_lib put beside the programs, for what a test package shares
    changes: list[tuple[str, str | Callable[[re.Match[str]], str]] | tuple[str, str | Callable[[re.Match[str]], str], int]] = field(default_factory=list)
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
    # a change the patterns cannot say, made after them
    rewrite: Callable[[str], str] | None = None


# reasons several tests share
SLOW = "too slow on the VM"
BYTES = "needs more of bytes than the module, or dynamic code, takes yet"
COLLECTIONS = "gives dynamic code an object of collections' generic classes, or a namedtuple (no Any holds one yet)"
RE = "needs re"
PICKLE = "uses the pickle protocol"
# of the files of gzip, bz2, lzma and compression.zstd
PATH_ANY = "an object with __fspath__ held as an Any: no Any becomes a Protocol"
BYTES_NAME = "a file's name given as bytes"
FD_NAME = "a file opened by its descriptor, whose name is an int"
WRONG_TYPE = "an argument of a wrong type is an error of the compiler's"
NOT_VALUE_ERROR = "io.UnsupportedOperation is an OSError alone, not a ValueError too"
PRIVATE_READER = "the private reader of CPython's file class"
SET_METHOD = "sets a method of an object"
ARRAYS = "an array or a memoryview where bytes are expected"
LINES_ANY = "writelines() of a list held as an Any"
UTF16 = "an encoding Snakehead does not have yet (utf-16)"

# the operator module's functions as values, which its generic functions are not yet
OPERATORS = "class _Operators:\n    pass\n\n\noperator = _Operators()\n" + "".join(
    f"operator.{name} = lambda a, b: a {op} b\n" for name, op in (
        ("add", "+"), ("sub", "-"), ("mul", "*"), ("truediv", "/"), ("floordiv", "//"), ("mod", "%"), ("pow", "**"),
        ("eq", "=="), ("ne", "!="), ("lt", "<"), ("le", "<="), ("gt", ">"), ("ge", ">="))) + "\n\n"

# test_sqlite3/util.py's
MEMORY_DATABASE = """import time


class memory_database:
    def __init__(self, **kwargs):
        self.con = sqlite.connect(":memory:", **kwargs)

    def __enter__(self):
        return self.con

    def __exit__(self, kind, e, tb):
        self.con.close()
        return False


class cx_limit:
    def __init__(self, cx, category=sqlite.SQLITE_LIMIT_SQL_LENGTH, limit=128):
        self.cx = cx
        self.category = category
        self.limit = limit

    def __enter__(self):
        self.before = self.cx.setlimit(self.category, self.limit)
        return self.limit

    def __exit__(self, kind, e, tb):
        self.cx.setlimit(self.category, self.before)
        return False


class MemoryDatabaseMixin(unittest.TestCase):
    def setUp(self):
        self.con = sqlite.connect(":memory:")
        self.cur = self.con.cursor()
        self.cx = self.con
        self.cu = self.cur

    def tearDown(self):
        self.cur.close()
        self.con.close()


"""


class _Typed(ast.NodeTransformer):
    """The assertions of bytes as statements of the subset (a bytes cannot be an Any, which
    assertEqual takes); a statement that hands a module an array, a memoryview, a bytearray or a
    str where it takes bytes, or that expects a TypeError, is left out (Snakehead's takes bytes
    only and says so when compiling); a module's function is called by its name, not an alias, and
    subTest() is not used (they would make a bytes an Any)."""

    def __init__(self) -> None:
        self.equal = {"self.assertEqual"}
        self.aliases: dict[str, ast.expr] = {}

    def visit_FunctionDef(self, node: ast.FunctionDef) -> ast.stmt:
        self.equal, self.aliases = {"self.assertEqual"}, {}
        if node.name.startswith("check_"):
            return ast.Pass()
        self.generic_visit(node)
        return node

    def visit_Name(self, node: ast.Name) -> ast.expr:
        return self.aliases.get(node.id, node)

    def visit_With(self, node: ast.With) -> ast.stmt | list[ast.stmt]:
        head = ast.unparse(node.items[0].context_expr)
        if head.startswith("self.assertRaises(TypeError"):
            return ast.Pass()
        self.generic_visit(node)
        return node.body if head.startswith("self.subTest(") else node

    def visit_Assign(self, node: ast.Assign) -> ast.stmt:
        if ast.unparse(node.value) == "self.assertEqual":
            self.equal.add(ast.unparse(node.targets[0]))
            return ast.Pass()
        value = node.value
        if isinstance(value, ast.Attribute) and ast.unparse(value.value) in ("base64", "binascii") and \
                isinstance(node.targets[0], ast.Name):
            self.aliases[node.targets[0].id] = value
            return ast.Pass()
        self.generic_visit(node)
        return node

    def visit_Expr(self, node: ast.Expr) -> ast.stmt:
        call = node.value
        if not isinstance(call, ast.Call):
            return node
        self.generic_visit(node)
        if _other_inputs(call) or ast.unparse(call.func).startswith("self.check_"):
            return ast.Pass()
        name, args = ast.unparse(call.func), call.args
        if name in self.equal:
            return ast.Assert(ast.Compare(args[0], [ast.Eq()], [args[1]]))
        if name == "self.assertRaises" and args and ast.unparse(args[0]) == "TypeError":
            return ast.Pass()
        if name == "self.assertRaises" and len(args) > 1:
            raises = ast.Call(call.func, args[:1], [])
            return ast.With([ast.withitem(raises)], [ast.Expr(ast.Call(args[1], args[2:], call.keywords))])
        return node


def _other_inputs(node: ast.AST) -> bool:
    for n in ast.walk(node):
        if isinstance(n, ast.Name) and n.id in ("array", "memoryview", "bytearray"):
            return True
        if isinstance(n, ast.Call) and "decode" in ast.unparse(n.func).split(".")[-1].split("(")[0]:
            if any(isinstance(a, ast.Constant) and isinstance(a.value, str) for a in n.args[:1]):
                return True
    return False


def typed_asserts(text: str) -> str:
    return ast.unparse(ast.fix_missing_locations(_Typed().visit(ast.parse(text))))


def set_up_at_top(text: str) -> str:
    """test_zstd.py's setUpModule() as the module's top, with no file read and no random"""
    text = re.sub(r"(?m)^[A-Z_0-9]+ = None$", "", text)
    for old, new in (("random.randint(0, 127)", "_ * _ * 31 % 8191 % 128"), ("random.choice(words)", "words[(i * 7 + j * j) % len(words)]"),
                     ("random.randrange(100)", "i * j % 100")):
        text = text.replace(old, new)
    text = text.replace("b'%s = %d' % (", "b' = '.join((").replace("i * j % 100)", "str(i * j % 100).encode()))")
    a, b = text.index("def setUpModule():"), text.index("class FunctionsTestCase")
    body = re.sub(r"(?ms)^    with io\.open.*?^$", '    THIS_FILE_BYTES = "".join([f"line {i * i % 977} of the text" for i in range(4000)]).encode()\n    THIS_FILE_STR = THIS_FILE_BYTES.decode("utf-8")\n', text[a:b].split("\n", 1)[1])
    return text[:a] + textwrap.dedent(re.sub(r"(?m)^    global .*$", "", body)) + "\n\n" + text[b:]


def of_floats(text: str) -> str:
    """test_statistics' classes of the functions that are there, which need no Fraction and no
    Decimal, and NormalDist's; the file's other classes test private helpers or number types."""
    tree = ast.parse(text)
    kept = {"TestFMean", "TestGeometricMean", "TestQuantiles", "TestCorrelationAndCovariance", "TestLinearRegression"}
    head = [ast.parse(line).body[0] for line in ("import math", "import random", "import unittest", "import statistics")]
    body = [n for n in tree.body if isinstance(n, ast.ClassDef) and n.name in kept]
    # NormalDist's tests are a mixin for the Python and the C module: one class of them, of ours
    normal = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == "TestNormalDist")
    normal.bases = [ast.parse("unittest.TestCase").body[0].value]
    main = ast.parse('if __name__ == "__main__":\n    unittest.main()').body
    return ast.unparse(ast.Module([*head, *body, normal, *main], [])).replace("self.module.", "statistics.")


def of_argparse(text: str) -> str:
    """test_argparse without its parser and help tests, which a metaclass makes, and without the
    classes of two bases and the colour tests."""
    tree = ast.parse(text)
    dropped = {"ParserTestCase", "HelpTestCase", "bases", "eq_stdin", "eq_stdout", "eq_stderr", "eq_bstdin", "eq_bstdout", "eq_bstderr"}
    kept: list[ast.stmt] = []
    for s in tree.body:
        if isinstance(s, ast.Assign) and any(isinstance(t, ast.Name) and t.id in dropped for t in s.targets):
            continue
        if isinstance(s, ast.ClassDef):
            bases = [b.id for b in s.bases if isinstance(b, ast.Name)]
            if (len(s.bases) > 1 or dropped & set(bases) or s.name in (
                    "ParserTesterMetaclass", "TestHelpFormattingMetaclass", "StdIOBuffer", "StdStreamTest", "TestColorized",
                    "StdStreamComparer")):
                continue
        if isinstance(s, ast.FunctionDef) and s.name == "stderr_to_parser_error":
            s.body = ast.parse(PARSER_ERRORS).body
        if isinstance(s, ast.ClassDef) and s.name == "NS":
            s.body = [b for b in s.body if not (isinstance(b, ast.FunctionDef) and b.name in ("__eq__", "__repr__"))]
        kept.append(s)
    return ast.unparse(ast.Module(kept, []))


# stderr_to_parser_error() without the streams it takes over: a SystemExit is the tests' error
PARSER_ERRORS = """
try:
    return parse_args(*args, **kwargs)
except SystemExit as e:
    raise ArgumentParserError("SystemExit", "", "", e.code)
"""


def of_decimal(text: str) -> str:
    """test_decimal's mixin classes, which CPython runs once for its C module and once for the
    Python one, made TestCases of this module: self.decimal.name is decimal.name. The classes of
    the decTest files, threads and CPython's own modules are left out."""
    tree = ast.parse(text)
    kept = {"ExplicitConstructionTest", "ImplicitConstructionTest", "FormatTest", "ArithmeticOperatorsTest",
            "UsabilityTest", "ContextAPITests", "ContextWithStatement", "ContextFlags", "SpecialContexts",
            "ContextInputValidation", "ContextSubclassing", "Coverage", "PythonAPItests"}
    head = [ast.parse(line).body[0] for line in (
        "import math", "import operator", "import random", "import unittest", "import decimal",
        "from decimal import (Clamped, Context, Decimal, DivisionByZero, Inexact, InvalidOperation, Overflow, "
        "ROUND_05UP, ROUND_CEILING, ROUND_DOWN, ROUND_FLOOR, ROUND_HALF_DOWN, ROUND_HALF_EVEN, ROUND_HALF_UP, "
        "ROUND_UP, Rounded, Subnormal, Underflow, FloatOperation, DecimalException, getcontext, localcontext)")]
    body = []
    for n in tree.body:
        if isinstance(n, ast.FunctionDef) and n.name == "assert_signals":
            body.append(n)
        elif isinstance(n, ast.ClassDef) and n.name in kept:
            n.bases = [ast.parse("unittest.TestCase").body[0].value]
            body.append(n)
    main = ast.parse('if __name__ == "__main__":\n    unittest.main()').body
    return ast.unparse(ast.Module([*head, *body, *main], [])).replace("self.decimal", "decimal")


def inlined(text: str) -> str:
    """Each class with a mixin of the file (a base that is no TestCase) among two bases given the
    mixin's methods itself: one base a class."""
    tree = ast.parse(text)
    lines = text.splitlines()
    classes = {n.name: n for n in tree.body if isinstance(n, ast.ClassDef)}
    for c in sorted(classes.values(), key=lambda c: -c.lineno):
        mixins = [classes[b.id] for b in c.bases if isinstance(b, ast.Name) and b.id in classes and not classes[b.id].bases]
        if len(c.bases) < 2 or not mixins:
            continue
        have = {f.name for f in c.body if isinstance(f, ast.FunctionDef)}
        body = lines[c.body[0].lineno - 1:c.end_lineno]
        for m in mixins:
            for f in m.body:
                if isinstance(f, ast.FunctionDef) and f.name not in have:
                    have.add(f.name)
                    first = min([f.lineno, *(d.lineno for d in f.decorator_list)])
                    body += ["", *lines[first - 1:f.end_lineno]]
        rest = [ast.unparse(b) for b in c.bases if not (isinstance(b, ast.Name) and b.id in {m.name for m in mixins})]
        first = min([c.lineno, *(d.lineno for d in c.decorator_list)])
        lines[first - 1:c.end_lineno] = [f"class {c.name}({', '.join(rest)}):", *body]
    return "\n".join(lines) + "\n"


def flattened(text: str) -> str:
    """test/datetimetester.py's TestCase classes, each with the methods it inherits written into it
    and `self.theclass` written out as the class it names: a dynamic class holds no class as a
    value yet, and a test method inherited runs with the subclass's theclass."""
    tree = ast.parse(text)
    lines = text.splitlines()
    classes = {n.name: n for n in tree.body if isinstance(n, ast.ClassDef)}

    def chain(c: ast.ClassDef) -> list[ast.ClassDef]:
        out = [c]
        for b in c.bases:
            if isinstance(b, ast.Name) and b.id in classes:
                out += chain(classes[b.id])
        return out

    def theclass(c: ast.ClassDef) -> str | None:
        for k in chain(c):
            for f in k.body:
                if isinstance(f, ast.Assign) and ast.unparse(f.targets[0]) == "theclass":
                    return ast.unparse(f.value)
        return None

    def segment(n: ast.stmt) -> list[str]:
        first = min([n.lineno, *(d.lineno for d in getattr(n, "decorator_list", []))])
        return lines[first - 1:n.end_lineno]

    new: dict[str, list[str]] = {}
    for c in classes.values():
        named = theclass(c)
        if named is None:
            continue
        body: list[str] = []
        have: set[str] = set()
        for k in chain(c):
            for f in k.body:
                key = f.name if isinstance(f, (ast.FunctionDef, ast.ClassDef)) else ast.unparse(f)
                if key in have or (isinstance(f, ast.Assign) and ast.unparse(f.targets[0]) == "theclass"):
                    continue
                have.add(key)
                body += [*segment(f), ""]
        text_of = "\n".join(body)
        text_of = re.sub(r"\bself\.theclass\b", named, text_of)
        new[c.name] = [f"class {c.name}(unittest.TestCase):", *text_of.splitlines()]
    for c in sorted((c for c in classes.values() if c.name in new), key=lambda c: -c.lineno):
        first = min([c.lineno, *(d.lineno for d in c.decorator_list)])
        lines[first - 1:c.end_lineno] = new[c.name]
    return "\n".join(lines) + "\n"


SUITES: dict[str, Suite] = {
    "graphlib": Suite(["test_graphlib.py"], {
        "TestTopologicalSort.test_static_order_does_not_change_with_the_hash_seed": "starts CPython as a process",
    }),
    "fnmatch": Suite(["test_fnmatch.py"], changes=[(r"(?m)^(IGNORECASE|NORMSEP) = .*$", r"\1 = False"),
                                                    (r"\bfn=fnmatch\b", "fn=None"), (r"(?m)^        if should_match:$", "        fn = fn or fnmatch\n        if should_match:")], not_run={
        "FnmatchTestCase.test_bytes": BYTES,
        "FilterTestCase.test_filter": BYTES, "FilterFalseTestCase.test_filterfalse": BYTES,
        "FnmatchTestCase.test_warnings": "needs warnings", "TranslateTestCase.test_translate": RE,
        "TranslateTestCase.test_star_indices_locations": "imports a private name",
    }),
    "calendar": Suite(["test_calendar.py"], changes=[
        (r"\.format\(\*\*format_\)\.encode\(res\)", ".format(**format_)"),
        (r"\bdatetime\.MAXYEAR\b", "9999"), (r"\bsys\.getdefaultencoding\(\)", "'utf-8'"),
        (r"(?ms)^class CommandLineTestCase.*?(?=^class MiscTestCase)", "")], not_run={
        "OutputTestCase.test_illegal_month_error_bases": "a class of two bases",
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
        "TestCopy.test_deepcopy_issubclass": "a metaclass",
        "TestReplace.test_replace_method": "defines __new__",
        "TestReplace.test_namedtuple": COLLECTIONS, "TestReplace.test_dataclass": "imports inside the test",
    }),
    "difflib": Suite(["test_difflib.py"], not_run={
        "TestWithAscii.test_opcode_caching": "get_opcodes() gives typed values, a copy each time",
        **{f"{t}": "a private function of the module" for t in (
            "TestSFbugs.test_mdiff_catch_stop_iteration", "TestOutputFormat.test_range_format_unified", "TestOutputFormat.test_range_format_context")},
        "TestSFpatches.test_html_diff": "reads a file",
        "TestInputTypes.test_mixed_types_filenames": BYTES,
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
        "FractionTest.testFromFloat": "a class method of a typed class in dynamic code",
        "FractionTest.test_three_argument_pow": "pow() of three arguments says another message",
        **{f"FractionTest.{t}": "needs decimal" for t in ("testInitFromDecimal", "testFromDecimal", "testMixingWithDecimal")},
        **{f"FractionTest.{t}": "uses the numbers module's classes" for t in (
            "testMixedMultiplication", "testMixedDivision", "testMixedIntegerDivision", "testMixedPower", "testComparisonsDummyRational",
            "testComparisonsDummyFloat")},
        **{f"FractionTest.{t}": "needs complex" for t in ("testArithmetic", "testBigComplexComparisons", "test_complex_handling")},
        **{f"FractionTest.{t}": "derives a class from int, or a Fraction with class methods" for t in (
            "test_int_subclass", "testIntGuaranteesIntReturn", "testBoolGuarateesBoolReturn", "test_copy_deepcopy_pickle", "testFromNumber",
            "testFromNumber_subclass")},
        **{f"FractionTest.{t}": "setattr as a value (and no __slots__)" for t in ("testImmutable",)},
        "FractionTest.testInitFromIntegerRatio": "a metaclass",
        "FractionTest.testSupportsInt": "isinstance() with typing.SupportsInt", "FractionTest.test_float_format_testfile": "reads a file",
        "FractionTest.test_limit_int": "sets sys.set_int_max_str_digits()",
    }),
    "html": Suite(["test_html.py"]),
    # (bigmemtest gives a test its size: 5147 where no memory limit is set, as here)
    "zlib": Suite(["test_zlib.py"], keep={"random"}, changes=[
        (r"(?m)^zlib = import_helper\..*$", "import zlib\n\n_1G = 1 << 30\n_4G = 4 << 30"),
        (r"(?ms)^requires_\w+ = .*?(?=^\S)", ""), (r"(?m)^HW_ACCELERATED = .*$", "HW_ACCELERATED = False"),
        (r"(?m)^    @bigmemtest\(.*\)\n(    def \w+\(self, size)\)", r"\1=5147)"),
        (r"(?m)^    @(requires_\w+|support\.\w+|unittest\.skipUnless\(.*\n?.*\))$", ""),
        # (randbytes() makes one int of them all: 10 MiB take it minutes)
        (r"randbytes\(_1M \* 10\)", "randbytes(_1M // 16)"),
        (r"(?m)^class BaseCompressTestCase\(object\)", "class BaseCompressTestCase"),
        # (two tests call another with other arguments: that one's body as a method they share)
        (r"def test_(decompinc|decompressmaxlen)\(self, (.*)\):", r"def test_\1(self):\n        self.\1()\n\n    def \1(self, \2):"),
        (r"\bself\.test_(decompinc|decompressmaxlen)\(", r"self.\1("), (r"(?m)^        del data$", "        data = None")], rewrite=inlined, not_run={
        "ChecksumBigBufferTestCase.test_big_buffer": "makes a bytes of 4 GiB",
        **{f"ExceptionTestCase.{t}": "calls a function as a value without zdict, whose default is a bytes" for t in (
            "test_badcompressobj", "test_baddecompressobj")},
        "CompressTestCase.test_keywords": "a call that is an error when compiling",
        **{f"{t}": "takes a bytearray as data (bytes only)" for t in ("CompressTestCase.test_speech128", "CompressObjectTestCase.test_pair")},
        **{f"{t}": "an object with __index__ as an int" for t in (
            "CompressTestCase.test_custom_bufsize", "CompressObjectTestCase.test_maxlen_custom", "CompressObjectTestCase.test_flush_custom_length")},
        "CompressObjectTestCase.test_flushes": "a module as a value",
        "CompressObjectTestCase.test_dictionary": "random.shuffle() from dynamic code",
        **{f"{t}": PICKLE for t in (
            "CompressObjectTestCase.test_compresspickle", "CompressObjectTestCase.test_decompresspickle", "ZlibDecompressorTest.testPickle")},
        "ExceptionTestCase.test_disallow_instantiation": "the classes are Python's here",
        "ZlibDecompressorTest.test_refleaks_in___init__": "counts references",
    }),
    "sqlite3": Suite([f"test_sqlite3/test_{name}.py" for name in ("dbapi", "transactions", "types", "regression", "factory")], changes=[
        (r"(?m)^from \.util import .*\n", ""), (r"(?m)^try:\n    import zlib\n.*\n    zlib = None$", ""), (r"(?m)^class ", MEMORY_DATABASE + "class ", 1),
        (r"(?m)^    @threading_helper\..*\n|^@.*(?:\n    .*)*\n(?=class )", ""),
        (r"\(MemoryDatabaseMixin, unittest\.TestCase\)", "(MemoryDatabaseMixin)"), (r"\bis sqlite\.PrepareProtocol", "is None"),
        (r"self\.assertIsSubclass\((.*)\)", r"self.assertTrue(issubclass(\1))"),
        (r",?\s*\bdetect_types=sqlite\.PARSE_\w+", ""),
        # (the setUp()s that register one; the tests of converters are not run)
        (r"(?m)^( +)(del )?sqlite\.(converters|adapters|register_adapter|register_converter)\b.*$", r"\1pass"),
        # (a file of its own for each test, which the runner removes)
        (r"(?m)^from test\.support\.os_helper import .*$", ""), (r"\bTESTFN\b", "self.path"), (r"(?m)^( +)self\.con1 = ", r'\1self.path = f"{time.time_ns()}.db"\n\1self.con1 = '),
        (r"(?m)^( +)unlink\(self\.path\)$", r"\1pass")], not_run={
        **{f"{t}": "needs what has SQLite call Python: functions, collations, hooks, a trace" for t in (
            "ConnectionTests.test_use_after_close", "ClosedConTests.test_closed_create_function", "ClosedConTests.test_closed_create_aggregate",
            "ClosedConTests.test_closed_set_authorizer", "ClosedConTests.test_closed_set_progress_callback", "RegressionTests.test_collation",
            "RegressionTests.test_executescript_step_through_select", "IsolationLevelFromInit.*", "IsolationLevelPostInit.*")},
        **{f"{t}": "needs adapters, converters or detect_types" for t in (
            "DeclTypesTests.*", "ColNamesTests.test_col_name", "ColNamesTests.test_case_in_converter_name", "ObjectAdaptationTests.*",
            "BinaryConverterTests.*", "DateTimeTests.*", "ConstructorTests.*", "RegressionTests.test_type_map_usage",
            "RegressionTests.test_register_adapter", "RegressionTests.test_convert_timestamp_microsecond_padding", "RecursiveUseOfCursors.*")},
        "RowTests.test_row_is_a_sequence": "collections.abc.Sequence", "RowFactoryTests.test_sqlite_row_as_sequence": "collections.abc.Sequence",
        "RowFactoryTests.test_sqlite_row_slice": "a slice of an object of a class", "RowFactoryTests.test_sqlite_row_index": "complex",
        **{f"{t}": "needs text_factory" for t in (
            "TextFactoryTests.test_string", "TextFactoryTests.test_custom", "TextFactoryTestsWithEmbeddedZeroBytes.test_bytes",
            "TextFactoryTestsWithEmbeddedZeroBytes.test_bytearray", "TextFactoryTestsWithEmbeddedZeroBytes.test_custom", "ConnectionTests.test_connection_reinit")},
        **{f"{t}": "needs factory=, or a class of the test's derived from Connection or Cursor" for t in (
            "ConnectionFactoryTests.*", "CursorFactoryTests.test_is_instance", "RowFactoryTestsBackwardsCompat.*", "RowFactoryTests.test_fake_cursor_class")},
        "BlobTests.*": "needs blobopen()", "SerializeTests.*": "needs serialize()",
        **{f"AutocommitAttribute.test_autocommit_{t}": "needs autocommit=" for t in (
            "setget", "setget_invalid", "disabled", "disabled_implicit_rollback", "enabled", "enabled_txn_ctl", "disabled_then_enabled",
            "enabled_then_disabled", "explicit_then_disabled", "enabled_ctx_mgr", "disabled_ctx_mgr", "compat_ctx_mgr",
            "enabled_executescript", "disabled_executescript", "compat_executescript", "disabled_implicit_shutdown")},
        "ConnectionTests.test_connection_config": "needs setconfig()",
        **{f"{t}": "a connection as a function, or the exceptions as its attributes" for t in (
            "ConnectionTests.test_exceptions", "ClosedConTests.test_closed_call", "RegressionTests.test_surrogates", "RegressionTests.test_large_sql")},
        **{f"{t}": "a module as a value" for t in ("ModuleTests.test_module_constants", "ConnectionTests.test_connection_exceptions")},
        "ModuleTests.test_disallow_instantiation": "the classes are Python's here",
        **{f"{t}": "a class made without its __init__()" for t in (
            "UninitialisedConnectionTests.*", "RegressionTests.test_cursor_constructor_call_check", "RegressionTests.test_connection_constructor_call_check")},
        **{f"{t}": "a database's path that is no str, or files of os" for t in (
            "ModuleTests.test_error_code_on_exception", "ConnectionTests.test_connection_bad_reinit", "OpenTests.test_open_with_bytes_path",
            "OpenTests.test_open_with_path_like_object", "OpenTests.test_open_with_undecodable_path", "OpenTests.test_open_uri",
            "OpenTests.test_open_unquoted_uri", "OpenTests.test_open_uri_readonly", "OpenTests.test_open_undecodable_uri",
            "OpenTests.test_factory_database_arg")},
        **{f"{t}": "expects a warning" for t in (
            "ConnectionTests.test_connect_positional_arguments", "ConnectionTests.test_connection_resource_warning",
            "CursorTests.test_execute_indexed_nameless_params")},
        "ConnectionTests.test_connection_signature": "needs inspect", "MultiprocessTests.*": "needs subprocess",
        "ThreadTests.*": "Thread's kwargs= (tests/cases/threads_sqlite3.py has these)",
        **{f"{t}": "parameters of a class of its own" for t in (
            "CursorTests.test_execute_param_sequence", "CursorTests.test_execute_param_sequence_bad_len", "CursorTests.test_execute_dict_mapping_mapping")},
        "CursorTests.test_execute_named_param_and_sequence": RE,
        **{f"{t}": "functools.partial" for t in ("CursorTests.test_invalid_array_size", "RegressionTests.test_bpo37347")},
        **{f"{t}": "del of a name or an attribute" for t in (
            "RowFactoryTests.test_delete_connection_row_factory", "RowFactoryTests.test_delete_connection_text_factory",
            "RollbackTests.test_no_duplicate_rows_after_rollback_del_cursor", "RegressionTests.test_del_isolation_level_segfault",
            "RegressionTests.test_table_lock_cursor_dealloc", "RegressionTests.test_table_lock_cursor_non_readonly_select")},
        **{f"SqliteTypeTests.{t}": "makes a str or a bytes of 2 GiB" for t in ("test_too_large_string", "test_too_large_blob")},
        "SqliteTypeTests.test_blob": "memoryview",
        **{f"RegressionTests.{t}": "a form of the test's own code: a nested class, a class of str, a weak reference" for t in (
            "test_bind_mutating_list", "test_set_isolation_level", "test_str_subclass", "test_recursive_cursor_use",
            "test_invalid_isolation_level_type", "test_bpo31770")},
    }),
    "gzip": Suite(["test_gzip.py"], keep={"io", "os", "tempfile"}, decorators=("os_helper.",), beside=["os_helper.py"], changes=[
        (r"(?m)^(gzip|zlib) = import_helper\..*$", r"import \1"), (r"(?m)^TEMPDIR = .*$", ""),
        (r"\bgzip\.READ\b", '"rb"'), (r"\bgzip\.WRITE\b", '"wb"'), (r"self\.assertHasAttr\(([\w.]+), (.*?)\)", r"self.assertTrue(hasattr(\1, \2))"),
        (r"\bself\.test_write\(\)", 'with gzip.GzipFile(self.filename, "wb") as written: written.write(data1 * 50)'),
        (r"(?m)^from test\.support import os_helper$", "import os_helper"), (r"(?m)^from test\.support.*$", ""), (r"(?m)^    @(requires_subprocess|bigmemtest|create_and_remove).*\n", "")], not_run={
        **{f"TestGzip.test_{t}": ARRAYS for t in (
            "write_memoryview write_bytearray write_array readinto1 issue44439").split()},
        **{f"TestGzip.test_{t}": PRIVATE_READER for t in (
            "mode peek decompress_limited prepend_error flush_flushes_compressor flush_modes").split()},
        **{f"TestGzip.test_{t}": "an assertion the tests' unittest does not have" for t in (
            "gzip_BadGzipFile_exception fileobj_mode refloop_unraisable").split()},
        "TestGzip.test_write": "a module as a value",
        "TestGzip.test_write_read_with_pathlike_file": PATH_ANY,
        "TestGzip.test_read_large": "asks for 4 GiB of a test decorator's",
        "TestGzip.test_buffered_reader": "io.BufferedReader of a file that is no FileIO",
        "TestGzip.test_metadata_ascii_name": "os_helper's names of files",
        "TestGzip.test_non_seekable_file": "a class whose seek(*args) overrides BytesIO's",
        "TestGzip.test_fileobj_from_fdopen": FD_NAME,
        "TestGzip.test_bytes_filename": BYTES_NAME,
        "TestGzip.test_fileobj_and_filename": "a with statement in parentheses",
        "TestGzip.test_compress_mtime": "an int where a float or None is expected, in a call with *args: the VM does not convert it",
        "TestOpen.test_pathlike_file": PATH_ANY,
        "TestOpen.test_bad_params": WRONG_TYPE,
        "TestOpen.test_encoding": UTF16,
        "TestCommandLine.*": "the command line",
    }),
    "bz2": Suite(["test_bz2.py"], keep={"io", "os", "tempfile"}, decorators=("os_helper.",), beside=["os_helper.py"], changes=[
        (r"(?m)^bz2 = import_helper\..*$", "import bz2"), (r"(?m)^from bz2 import .*$", "from bz2 import BZ2File, BZ2Compressor, BZ2Decompressor"),
        (r"(?m)^from test\.support\.os_helper import .*$", "from os_helper import unlink, FakePath"),
        (r"(?m)^(from test|import glob|import shutil|from compression).*$", ""), (r"\(len\(bomb\), _streams\.BUFFER_SIZE\)", "(len(bomb), DEFAULT_BUFFER_SIZE)"),
        (r"(?ms)^has_cmdline_bunzip2 = .*?(?=^class )", "def ext_decompress(data):\n    return bz2.decompress(data)\n\n\n", 1), (r"(?m)^    @(bigmemtest|support)\b.*\n", ""),
        (r"(?m)^    def open\(self, \*args.*\n.*\n", ""), (r"\bself\.open\b", "bz2.open"), (r"\bbz2\.name\b", "bz2f.name"), (r"\bfloat\(\)", "1.5"),
        (r"(self\.assertRaises\(OSError), BZ2File, (.*)\)", r"with \1): BZ2File(\2)"),
        # (more than two blocks of text, which the file gathers from the tests' own files)
        (r"(?ms)^    test_size = .*?(?=^    def setUp)", '    BIG_TEXT = "".join([f"line {i * i} of the text|" for i in range(20000)]).encode()\n    BIG_DATA = bz2.compress(BIG_TEXT, 1)\n\n', 1)], not_run={
        **{f"BZ2FileTest.test{t}": PRIVATE_READER for t in (
            "ReadMonkeyMultiStream DecompressLimited").split()},
        **{f"BZ2FileTest.test{t}": LINES_ANY for t in (
            "WriteLines WriteMethodsOnReadOnlyFile").split()},
        "BZ2FileTest.testBadArgs": "a wrong argument of a class made through a value, where a union is expected: the VM does not check it",
        "BZ2FileTest.testSeekable": SET_METHOD, "BZ2FileTest.testOpenDel": "del of a name", "BZ2FileTest.testThreading": "threads in dynamic code",
        "BZ2FileTest.testOpenFileWithIntName": FD_NAME, "BZ2FileTest.testOpenBytesFilename": BYTES_NAME,
        "BZ2FileTest.testOpenPathLikeFilename": PATH_ANY, "BZ2FileTest.test_issue44439": ARRAYS, "OpenTest.test_encoding": UTF16,
        "BZ2CompressorTest.testPickle": PICKLE, "BZ2DecompressorTest.testPickle": PICKLE,
        "BZ2CompressorTest.testCompress4G": "makes a bytes of 4 GiB", "BZ2DecompressorTest.testDecompress4G": "makes a bytes of 4 GiB",
        "BZ2DecompressorTest.test_refleaks_in___init__": "counts references",
        "BZ2DecompressorTest.test_uninitialized_BZ2Decompressor_crash": "a class made without its __init__()"}),
    "lzma": Suite(["test_lzma.py"], keep={"io", "os", "tempfile"}, decorators=("os_helper.",), beside=["os_helper.py"], changes=[
        (r"(?ms)^from test\.support\.os_helper import \(.*?\)$", "from os_helper import FakePath, TESTFN, unlink"), (r"(?m)^lzma = import_module\(.*$", "import lzma"),
        (r"(?m)^from lzma import .*$", "from lzma import LZMACompressor, LZMADecompressor, LZMAError, LZMAFile"),
        (r"\(len\(bomb\), _streams\.BUFFER_SIZE\)", "(len(bomb), DEFAULT_BUFFER_SIZE)"), (r"\bfloat\(\)", "1.5"),
        (r"(?m)^(from test|from compression).*$", ""), (r"(?m)^    @(bigmemtest|support)\b.*\n", "")], not_run={
        **{f"FileTestCase.test_{t}": WRONG_TYPE for t in (
            "init_bad_mode init_bad_check init_bad_preset").split()},
        **{f"FileTestCase.test_{t}": NOT_VALUE_ERROR for t in (
            "read_bad_args read1_bad_args peek_bad_args write_bad_args seek_bad_args").split()},
        **{f"FileTestCase.test_{t}": PRIVATE_READER for t in (
            "read_multistream_buffer_size_aligned decompress_limited").split()},
        **{f"FileTestCase.test_{t}": BYTES_NAME for t in (
            "read_from_file_with_bytes_filename write_to_file_with_bytes_filename").split()},
        **{f"FileTestCase.test_{t}": FD_NAME for t in (
            "read_from_fileobj_with_int_name write_to_fileobj_with_int_name").split()},
        **{f"FileTestCase.test_{t}": "b\"\".join() of an Any" for t in (
            "write_append write_append_to_file").split()},
        "FileTestCase.test_init_with_PathLike_filename": PATH_ANY,
        "FileTestCase.test_seekable": SET_METHOD,
        "FileTestCase.test_write": "needs more memory than the VM's test build has (each stream keeps 100 MB)",
        "FileTestCase.test_writelines": LINES_ANY,
        "FileTestCase.test_issue44439": ARRAYS,
        "OpenTestCase.test_with_pathlike_filename": PATH_ANY,
        "OpenTestCase.test_format_and_filters": "**kwargs of a call of an overloaded function",
        "OpenTestCase.test_encoding": UTF16,
        "CompressorDecompressorTestCase.test_simple_bad_args": "an argument of a wrong type is an error of the compiler's",
        "CompressDecompressFunctionTestCase.test_bad_args": "an argument of a wrong type is an error of the compiler's",
        "CompressorDecompressorTestCase.test_compressor_bigmem": "makes a bytes of 4 GiB",
        "CompressorDecompressorTestCase.test_decompressor_bigmem": "makes a bytes of 4 GiB",
        "CompressorDecompressorTestCase.test_pickle": PICKLE,
        "CompressorDecompressorTestCase.test_refleaks_in_decompressor___init__": "counts references",
        "CompressorDecompressorTestCase.test_uninitialized_LZMADecompressor_crash": "a class made without its __init__()",
        **{"MiscellaneousTestCase." + n: "private functions of CPython's module" for n in (
            "test__encode_filter_properties", "test__decode_filter_properties", "test_filter_properties_roundtrip")}}),
    "zstd": Suite(["test_zstd.py"], keep={"io", "os", "random", "tempfile"}, decorators=("os_helper.",), beside=["os_helper.py"], rewrite=set_up_at_top, changes=[
        (r"(?m)^import (array|gc|pathlib|re|threading)$", ""), (r"(?m)^from test\..*$", ""),
        (r'(?m)^_zstd = import_module.*$', ""), (r'(?m)^zstd = import_module.*$', "from compression import zstd"),
        (r"\b_1M\b", "1048576"), (r"\bfloat\(\)", "1.5"), (r"\bpathlib\.Path\((tmp_f\.name)\)", r"\1"),
        (r"(?m)^_1K = 1024$", """_1K = 1024


class Pieces:
    def __init__(self, data):
        self.rest = data

    def read(self, n=-1):
        end = len(self.rest) if n < 0 else n
        piece = self.rest[:end]
        self.rest = self.rest[end:]
        return piece

"""), (r"io\.BytesIO\(DAT\)", "Pieces(DAT)"),
        (r"(?m)^    @classmethod\n    def setUpClass", "    def setUp"), (r"\bcls\b", "self"),
        (r"\bSAMPLES, ", "[bytes(s) for s in SAMPLES], "),
        (r"options = \{CompressionParameter.checksum_flag:1\}\n        c = ZstdCompressor\(options=options\)", "c = ZstdCompressor(options={201: 1})")], not_run={
        **{f"FileTestCase.test_{t}": WRONG_TYPE for t in (
            "init_bad_mode init_bad_check").split()},
        **{f"FileTestCase.test_{t}": "a class of the test's own as the file, which is no file of io's" for t in (
            "init_close_fp fileno name read_exception UnsupportedOperation zstdfile_flush").split()},
        **{f"FileTestCase.test_{t}": NOT_VALUE_ERROR for t in (
            "read_bad_args read1_bad_args peek_bad_args write_bad_args seek_bad_args").split()},
        **{f"FileTestCase.test_{t}": "a member of an Enum as a dynamic value" for t in (
            "write").split()},
        "FileTestCase.test_seekable": SET_METHOD,
        "FileTestCase.test_readinto": ARRAYS,
        "FileTestCase.test_decompress_limited": PRIVATE_READER,
        "FileTestCase.test_write_append": "b\"\".join() of an Any",
        "FileTestCase.test_writelines": LINES_ANY,
        "FileTestCase.test_zstdfile_flush_mode": "a regular expression",
        "OpenTestCase.test_option": "a member of an Enum as a dynamic value",
        "OpenTestCase.test_encoding": UTF16,
        "OpenTestCase.test_buffer_protocol": ARRAYS,
        "FreeThreadingMethodTests.*": "threads in dynamic code",
        "FunctionsTestCase.test_version": "iterates a tuple of typed code",
        **{"CompressorTestCase.test_" + n: "a member of an Enum as a dynamic value, or a regular expression" for n in (
            "simple_compress_bad_args", "compress_parameters", "unknown_compression_parameter", "zstd_multithread_compress",
            "set_pledged_input_size")},
        **{"DecompressorTestCase.test_" + n: "a member of an Enum as a dynamic value" for n in (
            "decompress_parameters", "unknown_decompression_parameter", "decompressor_arg")},
        **{"ZstdDictTestCase.test_" + n: "an argument of a wrong type is an error of the compiler's" for n in (
            "is_raw", "finalize_dict_arguments")},
        **{"ZstdDictTestCase.test_" + n: "a regular expression" for n in ("invalid_dict", "train_dict")},
        **{"ZstdDictTestCase.test_" + n: "functions of _zstd" for n in ("train_dict_c", "finalize_dict_c")},
        "ZstdDictTestCase.test_train_buffer_protocol_samples": "arrays and memoryviews as samples",
        "ZstdDictTestCase.test_advanced_compression_parameters": "a member of an Enum as a dynamic value"}),
    "colorsys": Suite(["test_colorsys.py"]),
    # a dynamic class that overrides a typed class's method takes its signature
    "htmlparser": Suite(["test_htmlparser.py"], not_run={
        **{f"HTMLParserTestCase.test_{t}": "a test decorator of CPython's test support" for t in (
            "script_content style_content rcdata_content rawtext_content script_closing_tag closing_tag invalid_closing_tag "
            "invalid_nonascii_closing_tag eof_in_script eof_in_title eof_in_cdata cdata_section_content").split()},
        "HTMLParserTestCase.test_convert_charrefs": "str.join of a list of Any in dynamic code",
        "TestInheritance.test_base_class_methods_called": "unittest.mock",
    }, changes=[
        (r"html\.parser\.HTMLParser\.__init__\(self, ", "super().__init__("),
        (r"self\.fail\('This should never be called with convert_charrefs=True'\)", "raise AssertionError()"),
        (r"def (handle_starttag|handle_startendtag)\(self, tag, attrs\):",
         r"def \1(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:"),
        (r"def (handle_endtag|handle_comment|handle_charref|handle_data|handle_decl|handle_entityref|handle_pi|unknown_decl)"
         r"\(self, (\w+)\):", r"def \1(self, \2: str) -> None:")]),
    "tomllib": Suite(["test_tomllib/test_misc.py", "test_tomllib/test_error.py"], not_run={
        "TestMiscellaneous.test_load": "the file's import of tempfile",
        "TestMiscellaneous.test_incorrect_load": "the file's import of tempfile",
        "TestMiscellaneous.test_deepcopy": "the file's import of datetime",
        "TestMiscellaneous.test_inline_array_recursion_limit": "support.get_recursion_available",
        "TestMiscellaneous.test_inline_table_recursion_limit": "support.get_recursion_available",
        "TestMiscellaneous.test_key_recursion_limit": "a private module",
        "TestMiscellaneous.test_types_import": "importlib",
        "TestError.test_type_error": "passes bytes where a str is expected",
        "TestError.test_module_name": "__module__ of a class",
        "TestError.test_invalid_parse_float": "a bare dict annotation",
        "TestError.test_deprecated_tomldecodeerror": "assertWarns",
    }, changes=[
        (r"(?m)^from \. import tomllib$", "import tomllib"), (r"  # type: ignore\S*", "")]),
    "mimetypes": Suite(["test_mimetypes.py"], not_run={
        "MimeTypesTestCase.test_file_parsing": "the file's import of io",
        "MimeTypesTestCase.test_filename_with_url_delimiters": "the file's import of os",
        "MimeTypesTestCase.test_path_like_ob": "the file's import of os_helper",
        "MimeTypesTestCase.test_read_mime_types": "the module as a value",
        "MiscTestCase.test__all__": "the module as a value",
        "MimeTypesTestCase.test_encoding": "support.findfile",
        "MimeTypesTestCase.test_guess_known_extensions": "a from-import of a global the module assigns again",
        "MimeTypesTestCase.test_init_stability": "a dict[str, str] stored as Any",
        "MimeTypesTestCase.test_bytes_path": "bytes paths",
        "MimeTypesTestCase.test_add_type_with_undotted_extension_deprecated": "assertWarns",
        "MiscTestCase.test_lazy_import": "a method decorator",
    }, changes=[
        # the classes of the registry and of the command line are not taken: there is neither
        (r"(?m)^import unittest\.mock$", ""), (r"(?ms)^@unittest\.skipUnless.*?(?=^class MiscTestCase)", ""),
        (r"(?ms)^class CommandLineTest.*(?=^if __name__)", "")]),
    "argparse": Suite(["test_argparse.py"], keep={"os"}, rewrite=of_argparse, not_run={
        "TestArgumentParserPickleable.test_pickle_roundtrip": "pickle",
        **dict.fromkeys([
            "TestFileTypeDeprecation.test",
            "TestGroupConstructor.test_group_prefix_chars",
            "TestGroupConstructor.test_group_prefix_chars_default",
        ], "assertWarns"),
        **dict.fromkeys([
            "TestFileTypeRepr.test_r",
            "TestFileTypeRepr.test_wb_1",
            "TestFileTypeRepr.test_r_latin",
            "TestFileTypeRepr.test_w_big5_ignore",
            "TestFileTypeRepr.test_r_1_replace",
            "TestFileTypeOpenArgs.test_invalid_file_type",
            "TestFileTypeMissingInitialization.test",
            "TestTypeRegistration.test",
            "TestActionRegistration.test",
        ], "the file's import of warnings"),
        "TestFileTypeOpenArgs.test_open_args": "unittest.mock",
        **dict.fromkeys([
            "TestArgumentAndSubparserSuggestions.test_wrong_argument_error_with_suggestions",
            "TestArgumentAndSubparserSuggestions.test_wrong_argument_error_no_suggestions",
            "TestArgumentAndSubparserSuggestions.test_wrong_argument_subparsers_with_suggestions",
            "TestArgumentAndSubparserSuggestions.test_wrong_argument_subparsers_no_suggestions",
            "TestArgumentAndSubparserSuggestions.test_wrong_argument_no_suggestion_implicit",
            "TestArgumentAndSubparserSuggestions.test_suggestions_choices_empty",
            "TestArgumentAndSubparserSuggestions.test_suggestions_choices_int",
            "TestArgumentAndSubparserSuggestions.test_suggestions_choices_mixed_types",
        ], "reads what argparse writes to stderr"),
        **dict.fromkeys([
            "TestAddSubparsers.test_parse_args_failures",
            "TestAddSubparsers.test_parse_args_failures_details",
            "TestAddSubparsers.test_parse_args_failures_details_custom_usage",
            "TestAddSubparsers.test_parse_args",
            "TestAddSubparsers.test_parse_known_args",
            "TestAddSubparsers.test_parse_known_args_to_class_namespace",
            "TestAddSubparsers.test_abbreviation",
            "TestAddSubparsers.test_parse_known_args_with_single_dash_option",
            "TestAddSubparsers.test_dest",
            "TestAddSubparsers.test_required_subparsers_via_attribute",
            "TestAddSubparsers.test_required_subparsers_via_kwarg",
            "TestAddSubparsers.test_required_subparsers_default",
            "TestAddSubparsers.test_required_subparsers_no_destination_error",
            "TestAddSubparsers.test_optional_subparsers",
            "TestAddSubparsers.test_help",
            "TestAddSubparsers.test_help_extra_prefix_chars",
            "TestAddSubparsers.test_help_non_breaking_spaces",
            "TestAddSubparsers.test_help_blank",
            "TestAddSubparsers.test_help_alternate_prefix_chars",
            "TestAddSubparsers.test_parser_command_help",
            "TestAddSubparsers.test_invalid_subparsers_help",
            "TestAddSubparsers.test_invalid_subparser_help",
            "TestAddSubparsers.test_subparser_title_help",
            "TestAddSubparsers.test_subparser1_help",
            "TestAddSubparsers.test_subparser2_help",
            "TestAddSubparsers.test_alias_invocation",
            "TestAddSubparsers.test_error_alias_invocation",
            "TestAddSubparsers.test_alias_help",
        ], "complex numbers"),
        **dict.fromkeys([
            "TestPositionalsGroups.test_nongroup_first",
            "TestPositionalsGroups.test_group_first",
            "TestPositionalsGroups.test_interleaved_groups",
            "TestParentParsers.test_single_parent",
            "TestParentParsers.test_single_parent_mutex",
            "TestParentParsers.test_single_grandparent_mutex",
            "TestParentParsers.test_multiple_parents",
            "TestParentParsers.test_multiple_parents_mutex",
            "TestParentParsers.test_same_argument_name_parents",
            "TestParentParsers.test_subparser_parents",
            "TestParentParsers.test_subparser_parents_mutex",
            "TestSetDefaults.test_set_defaults_no_args",
            "TestSetDefaults.test_set_defaults_with_args",
            "TestSetDefaults.test_set_defaults_subparsers",
            "TestSetDefaults.test_set_defaults_parents",
            "TestSetDefaults.test_set_defaults_on_parent_and_subparser",
            "TestSetDefaults.test_set_defaults_same_as_add_argument",
            "TestSetDefaults.test_set_defaults_same_as_add_argument_group",
            "TestTypeFunctionCallOnlyOnce.test_type_function_call_only_once",
            "TestTypeFunctionCalledOnDefault.test_type_function_call_with_non_string_default",
            "TestTypeFunctionCalledOnDefault.test_type_function_call_with_string_default",
            "TestTypeFunctionCalledOnDefault.test_no_double_type_conversion_of_default",
            "TestParseKnownArgs.test_optionals",
            "TestParseKnownArgs.test_mixed",
            "TestParseKnownArgs.test_zero_or_more_optional",
            "TestDoubleDash.test_single_argument_option",
            "TestDoubleDash.test_multiple_argument_option",
            "TestDoubleDash.test_multiple_double_dashes",
            "TestDoubleDash.test_remainder",
            "TestDoubleDash.test_subparser",
            "TestDoubleDash.test_subparser_after_multiple_argument_option",
            "TestIntermixedArgs.test_basic",
            "TestIntermixedArgs.test_required_exclusive",
            "TestIntermixedArgs.test_required_exclusive_with_positional",
        ], "an object's __dict__"),
        **dict.fromkeys([
            "TestInvalidArgumentConstructors.test_invalid_keyword_arguments",
            "TestInvalidArgumentConstructors.test_missing_destination",
            "TestInvalidArgumentConstructors.test_no_argument_actions",
            "TestInvalidArgumentConstructors.test_no_argument_no_const_actions",
            "TestInvalidArgumentConstructors.test_more_than_one_argument_actions",
            "TestInvalidArgumentConstructors.test_required_const_actions",
            "TestInvalidArgumentConstructors.test_parsers_action_missing_params",
            "TestInvalidArgumentConstructors.test_version_missing_params",
            "TestInvalidArgumentConstructors.test_required_positional",
        ], "the file's helper for a TypeError"),
        **dict.fromkeys([
            "TestOptionalsHelpVersionActions.test_version",
            "TestOptionalsHelpVersionActions.test_version_format",
            "TestOptionalsHelpVersionActions.test_version_action",
            "TestOptionalsHelpVersionActions.test_alternate_help_version",
            "TestOptionalsHelpVersionActions.test_help_version_extra_arguments",
            "TestArgumentTypeError.test_argument_type_error",
        ], "reads what argparse writes to stdout"),
        "TestNamespace.test_equality_returns_notimplemented": "__eq__ called by name",
        "TestEncoding.test_argparse_module_encoding": "__file__",
        **dict.fromkeys([
            "TestMessageContentError.test_missing_argument_name_in_message",
            "TestMessageContentError.test_optional_optional_not_in_message",
            "TestMessageContentError.test_optional_positional_not_in_message",
            "TestIntermixedArgs.test_remainder",
            "TestIntermixedMessageContentError.test_missing_argument_name_in_message",
        ], "assertRegex"),
        **dict.fromkeys([
            "TestDeprecatedArguments.test_deprecated_option",
            "TestDeprecatedArguments.test_deprecated_boolean_option",
            "TestDeprecatedArguments.test_deprecated_arguments",
            "TestDeprecatedArguments.test_deprecated_varargument",
            "TestDeprecatedArguments.test_deprecated_subparser",
        ], "test.support's captured_stderr"),
        **dict.fromkeys([
            "TestImportStar.test",
            "TestImportStar.test_all_exports_everything_but_modules",
        ], "the module as a value"),
        **dict.fromkeys([
            "TestExitOnError.test_required_args_one_or_more_with_metavar",
            "TestExitOnError.test_conflicting_mutually_exclusive_args_zero_or_more_with_metavar2",
        ], "a regular expression of the test's message"),
        **dict.fromkeys([
            "TestProgName.test_script",
            "TestProgName.test_script_compiled",
            "TestProgName.test_directory",
            "TestProgName.test_directory_compiled",
            "TestProgName.test_module",
            "TestProgName.test_module_compiled",
            "TestProgName.test_package",
            "TestProgName.test_package_compiled",
            "TestProgName.test_zipfile",
            "TestProgName.test_zipfile_compiled",
            "TestProgName.test_directory_in_zipfile",
            "TestProgName.test_directory_in_zipfile_compiled",
        ], "the file's import of os_helper"),
    }, changes=[
        (r"(?m)^(import _colorize|import py_compile|from unittest import mock|from test\.support\.i18n_helper import .*)$", ""),
        (r"(?m)^ *@(force_not_colorized\w*|os_helper\.\w+)$", ""), (r"\bsys\.executable\b", "'python'"),
        (r"env = self\.enterContext\(os_helper\.EnvironmentVarGuard\(\)\)\n        env\['COLUMNS'\]", "os.environ['COLUMNS']"),
        # (an override takes the method's signature, and super().m is no value)
        (r"(?ms)^(class ErrorRaisingArgumentParser\(argparse\.ArgumentParser\):\n).*?(?=^class )",
         r"""\1
    def parse_args(self, args=None, namespace=None):
        return stderr_to_parser_error(self._parse, args, namespace)

    def _parse(self, args, namespace):
        return super().parse_args(args, namespace)

    def exit(self, status=0, message=None):
        return stderr_to_parser_error(self._exit, status, message)

    def _exit(self, status, message):
        super().exit(status, message)

    def error(self, message):
        return stderr_to_parser_error(self._error, message)

    def _error(self, message):
        super().error(message)


""")]),
    "decimal": Suite(["test_decimal.py"], rewrite=of_decimal, not_run={
        "ExplicitConstructionTest.test_explicit_from_tuples": "dynamic code's tuple is not taken for a union of tuple types",
        "FormatTest.test_decimal_from_float_argument_type": "from_float() of a subclass gives a Decimal",
        "UsabilityTest.test_as_integer_ratio": "a method of a class as a value",
        "PythonAPItests.test_create_decimal_from_float": "dynamic code cannot pass a signal class to a typed parameter",
        "ExplicitConstructionTest.test_explicit_from_string": "the str of a test",
        **dict.fromkeys(["ExplicitConstructionTest.test_explicit_from_list", "Coverage.test_create_decimal"], "Decimal() of a list"),
        "ExplicitConstructionTest.test_explicit_from_bool": "Decimal(True) in dynamic code",
        **dict.fromkeys(["ExplicitConstructionTest.test_explicit_from_float", "FormatTest.test_wide_char_separator_decimal_point", "PythonAPItests.test_small_ints", "ContextFlags.test_float_operation"], "a test decorator of CPython's test support"),
        **dict.fromkeys(["ExplicitConstructionTest.test_explicit_context_create_decimal", "ExplicitConstructionTest.test_explicit_context_create_from_float", "UsabilityTest.test_comparison_operators", "UsabilityTest.test_copy_and_deepcopy_methods"], "the file's imports of copy and random"),
        **dict.fromkeys(["ExplicitConstructionTest.test_from_number", "ExplicitConstructionTest.test_from_number_subclass", "UsabilityTest.test_decimal_complex_comparison", "PythonAPItests.test_complex"], "complex numbers"),
        **dict.fromkeys(["ImplicitConstructionTest.test_implicit_from_None", "ImplicitConstructionTest.test_implicit_from_string", "ImplicitConstructionTest.test_implicit_from_float", "UsabilityTest.test_eval_round_trip"], "eval()"),
        **dict.fromkeys(["ImplicitConstructionTest.test_implicit_from_int", "UsabilityTest.test_nan_to_float"], "dynamic code's == of a Decimal and another type"),
        **dict.fromkeys(["ImplicitConstructionTest.test_rop", "Coverage.test_rop"], "assertTrue of a str"),
        **dict.fromkeys(["FormatTest.test_formatting", "FormatTest.test_negative_zero_bad_format"], "format(), __format__"),
        "FormatTest.test_n_format": "an import inside a with",
        **dict.fromkeys(["FormatTest.test_deprecated_N_format", "UsabilityTest.test_decimal_fraction_comparison", "PythonAPItests.test_pickle", "ContextFlags.test_flags_irrelevant", "Coverage.test_context_repr", "Coverage.test_implicit_context"], "the module as a value"),
        "ArithmeticOperatorsTest.test_nan_comparisons": "a generic function of operator as a value",
        **dict.fromkeys(["UsabilityTest.test_hash_method", "UsabilityTest.test_none_args", "ContextFlags.test_flag_comparisons", "ContextFlags.test_float_comparison", "ContextFlags.test_float_operation_default", "Coverage.test_divmod", "Coverage.test_power", "Coverage.test_quantize"], "dynamic code cannot pass a signal class to a typed parameter"),
        **dict.fromkeys(["UsabilityTest.test_hash_method_nan", "UsabilityTest.test_subclassing", "PythonAPItests.test_from_float", "ContextSubclassing.test_context_subclassing"], "a class made in a method"),
        "UsabilityTest.test_tonum_methods": "math.floor as a value",
        **dict.fromkeys(["PythonAPItests.test_abc", "PythonAPItests.test_exception_hierarchy"], "assertIsSubclass"),
        "PythonAPItests.test_trunc": "math.trunc",
        **dict.fromkeys(["PythonAPItests.test_named_parameters"], "dynamic code cannot set a typed property (ctx.prec)"),
        **dict.fromkeys(["ContextWithStatement.test_nested_with_statements", "ContextWithStatement.test_with_statements_gc1", "ContextWithStatement.test_with_statements_gc2", "ContextWithStatement.test_with_statements_gc3"], "del of a name"),
        **dict.fromkeys(["SpecialContexts.test_context_templates", "SpecialContexts.test_default_context"], "a context attribute set to a signal dict"),
        "ContextInputValidation.test_invalid_context": "setattr()",
    }),
    "statistics": Suite(["test_statistics.py"], rewrite=of_floats, not_run={
        **{name: "dynamic code cannot pass an Any to a typed parameter of list[float] | None (weights)" for name in (
            "TestFMean.test_error_cases", "TestFMean.test_special_values", "TestFMean.test_weights")},
        **{name: "Decimal or Fraction data" for name in (
            "TestFMean.test_basics", "TestGeometricMean.test_various_input_types",
            "TestLinearRegression.test_float_output")},
        "TestGeometricMean.test_basics": "math.prod",
        **{f"TestQuantiles.test_{name}": "uses random in the file's way" for name in (
            "specific_cases", "specific_cases_inclusive", "equal_sized_groups")},
        **{f"TestCorrelationAndCovariance.test_sqrtprod_helper_function_{name}": "a private function" for name in (
            "fundamentals", "improved_accuracy")},
        "TestNormalDist.test_slots": "vars() of an object",
        "TestNormalDist.test_alternative_constructor": "a class made in a method",
        "TestNormalDist.test_sample_generation": "a str as a seed",
        "TestNormalDist.test_translation_and_scaling": "an int right of a NormalDist in dynamic code",
        "TestNormalDist.test_equality": "NormalDist's __eq__ is given no other class that answers it",
        "TestNormalDist.test_copy": "copy of a typed object",
        "TestNormalDist.test_pickle": "no pickle"}),
    "textwrap": Suite(["test_textwrap.py"], not_run={
        "LongWordTestCase.test_nobreak_long": "passes an int where a bool is expected",
        "DedentTestCase.test_type_error": "expects a TypeError of a str parameter, which Snakehead says when compiling",
        **{f"IndentTestCase.test_indent_{name}": "a predicate held in an untyped name of dynamic code" for name in (
            "nomargin_all_lines", "no_lines", "all_lines", "empty_lines")}}),
    "urllib": Suite(["test_urlparse.py"], not_run={
        **dict.fromkeys([
            "UrlParseTestCase.test_qsl",
            "UrlParseTestCase.test_unparse_parse",
            "UrlParseTestCase.test_RFC2732",
            "UrlParseTestCase.test_RFC2732_invalid",
            "UrlParseTestCase.test_urldefrag",
            "UrlParseTestCase.test_attributes_bad_port",
            "UrlParseTestCase.test_attributes_bad_scheme",
            "UrlParseTestCase.test_default_scheme",
            "UrlParseTestCase.test_result_pairs",
            "Utility_Tests.test_unwrap",
        ], "a helper that takes arguments, named as a test"),
        **dict.fromkeys([
            "UrlParseTestCase.test_qs",
            "UrlParseTestCase.test_roundtrips",
            "UrlParseTestCase.test_roundtrips_normalization",
            "UrlParseTestCase.test_http_roundtrips",
            "UrlParseTestCase.test_urlsplit_strip_url",
            "UrlParseTestCase.test_usingsys",
            "UrlParseTestCase.test_parse_qs_encoding",
            "UrlParseTestCase.test_parse_qsl_max_num_fields",
            "UrlParseTestCase.test_parse_qs_separator",
            "UrlParseTestCase.test_urlencode_sequences",
            "UrlParseTestCase.test_urlencode_quote_via",
        ], "dynamic code cannot pass or take a type of the module's typed signature"),
        **dict.fromkeys([
            "UrlParseTestCase.test_RFC1808",
            "UrlParseTestCase.test_RFC2396",
            "UrlParseTestCase.test_RFC3986",
            "UrlParseTestCase.test_urljoins",
            "UrlParseTestCase.test_urljoins_relative_base",
            "UrlParseTestCase.test_urlsplit_scoped_IPv6",
            "UrlParseTestCase.test_urlsplit_attributes",
            "UrlParseTestCase.test_urlsplit_remove_unsafe_bytes",
            "UrlParseTestCase.test_attributes_without_netloc",
            "UrlParseTestCase.test_noslash",
            "UrlParseTestCase.test_withoutscheme",
            "UrlParseTestCase.test_portseparator",
            "UrlParseTestCase.test_anyscheme",
            "UrlParseTestCase.test_mixed_types_rejected",
            "UrlParseTestCase.test_parse_qsl_separator",
            "UrlParseTestCase.test_parse_qsl_bytes",
            "UrlParseTestCase.test_parse_qsl_false_value",
            "UrlParseTestCase.test_parse_qsl_errors",
        ], "passes bytes to a parsing function, which takes str"),
        **dict.fromkeys([
            "UrlParseTestCase.test_parse_fragments",
        ], "the unittest of these tests has no such assertion"),
        **dict.fromkeys([
            "UrlParseTestCase.test_Quoter_repr",
            "UrlParseTestCase.test_clear_cache_for_code_coverage",
            "UrlParseTestCase.test_urllib_parse_getattr_failure",
            "Utility_Tests.test_splittype",
            "Utility_Tests.test_splithost",
            "Utility_Tests.test_splituser",
            "Utility_Tests.test_splitpasswd",
            "Utility_Tests.test_splitport",
            "Utility_Tests.test_splitnport",
            "Utility_Tests.test_splitquery",
            "Utility_Tests.test_splittag",
            "Utility_Tests.test_splitattr",
            "Utility_Tests.test_splitvalue",
            "Utility_Tests.test_to_bytes",
            "DeprecationTest.test_splittype_deprecation",
            "DeprecationTest.test_splithost_deprecation",
            "DeprecationTest.test_splituser_deprecation",
            "DeprecationTest.test_splitpasswd_deprecation",
            "DeprecationTest.test_splitport_deprecation",
            "DeprecationTest.test_splitnport_deprecation",
            "DeprecationTest.test_splitquery_deprecation",
            "DeprecationTest.test_splittag_deprecation",
            "DeprecationTest.test_splitattr_deprecation",
            "DeprecationTest.test_splitvalue_deprecation",
            "DeprecationTest.test_to_bytes_deprecation",
        ], "a private or deprecated function the module does not have"),
        **dict.fromkeys([
            "UrlParseTestCase.test_all",
        ], "a private function"),
        **dict.fromkeys([
            "UrlParseTestCase.test_urlsplit_normalization",
        ], "needs unicodedata"),
    }),
    "csv": Suite(["test_csv.py"], changes=[
        (r"(?m)^from tempfile import TemporaryFile$", ""), (r"\bTemporaryFile\([^)]*\)", "StringIO()"),
        (r"(?m)^import (copy|gc|pickle)$", "")], not_run={
        **dict.fromkeys([
            "Test_Csv.test_reader_arg_valid",
            "Test_Csv.test_writer_arg_valid",
            "Test_Csv.test_read_bigfield",
            "TestDialectRegistry.test_incomplete_dialect",
        ], "a check of a setting's type, or of the field size, that typed code has when compiling"),
        **dict.fromkeys([
            "Test_Csv.test_reader_attrs",
            "Test_Csv.test_writer_attrs",
        ], "delattr()"),
        "Test_Csv.test_writer_kw_attrs": "Writer has no dialect attribute",
        **dict.fromkeys([
            "Test_Csv.test_reader_dialect_attrs",
            "Test_Csv.test_writer_dialect_attrs",
            "TestDialectRegistry.test_registry",
            "TestDialectRegistry.test_register_kwargs_override",
        ], "a Dialect class given as the dialect: an instance is taken"),
        **dict.fromkeys([
            "Test_Csv.test_write_arg_valid",
            "Test_Csv.test_write_bigfield",
            "Test_Csv.test_write_quoting",
            "Test_Csv.test_write_escape",
            "Test_Csv.test_write_lineterminator",
            "Test_Csv.test_write_iterable",
            "Test_Csv.test_writerows",
            "Test_Csv.test_writerows_with_none",
            "Test_Csv.test_write_empty_fields",
            "Test_Csv.test_write_empty_fields_space_delimiter",
            "Test_Csv.test_writerows_errors",
            "Test_Csv.test_roundtrip_quoteed_newlines",
            "Test_Csv.test_roundtrip_escaped_unquoted_newlines",
            "TestDialectRegistry.test_space_dialect",
            "TestDialectRegistry.test_dialect_apply",
            "TestDialectExcel.test_single",
            "TestDialectExcel.test_simple",
            "TestDialectExcel.test_blankline",
            "TestDialectExcel.test_empty_fields",
            "TestDialectExcel.test_singlequoted",
            "TestDialectExcel.test_singlequoted_left_empty",
            "TestDialectExcel.test_singlequoted_right_empty",
            "TestDialectExcel.test_single_quoted_quote",
            "TestDialectExcel.test_quoted_quotes",
            "TestDialectExcel.test_inline_quote",
            "TestDialectExcel.test_inline_quotes",
            "TestDialectExcel.test_quotes_and_more",
            "TestDialectExcel.test_lone_quote",
            "TestDialectExcel.test_quote_and_quote",
            "TestDialectExcel.test_space_and_quote",
            "TestDialectExcel.test_quoted",
            "TestDialectExcel.test_quoted_quote",
            "TestDialectExcel.test_quoted_nl",
            "TestDialectExcel.test_dubious_quote",
            "TestDialectExcel.test_null",
            "TestDialectExcel.test_single_writer",
            "TestDialectExcel.test_simple_writer",
            "TestDialectExcel.test_quotes",
            "TestDialectExcel.test_quote_fieldsep",
            "TestDialectExcel.test_newlines",
            "TestEscapedExcel.test_escape_fieldsep",
            "TestEscapedExcel.test_read_escape_fieldsep",
            "TestDialectUnix.test_simple_writer",
            "TestDialectUnix.test_simple_reader",
            "TestQuotedEscapedExcel.test_write_escape_fieldsep",
            "TestQuotedEscapedExcel.test_read_escape_fieldsep",
            "TestDictFields.test_writeheader_return_value",
            "TestDictFields.test_write_simple_dict",
            "TestDictFields.test_write_fields_not_in_fieldnames",
            "TestDictFields.test_read_dict_fields",
            "TestDictFields.test_read_dict_no_fieldnames",
            "TestDictFields.test_read_dict_fieldnames_from_file",
            "TestDictFields.test_read_dict_fieldnames_chain",
            "TestDictFields.test_read_long",
            "TestDictFields.test_read_long_with_rest",
            "TestDictFields.test_read_long_with_rest_no_fieldnames",
            "TestDictFields.test_read_short",
            "TestUnicode.test_unicode_read",
            "TestUnicode.test_unicode_write",
            "KeyOrderingTest.test_ordering_for_the_dict_reader_and_writer",
        ], "the file's TemporaryFile, a StringIO here that is no context manager"),
        "Test_Csv.test_read_oddinputs": "an int for a bool setting",
        **dict.fromkeys([
            "Test_Csv.test_read_quoting",
            "Test_Csv.test_read_skipinitialspace",
        ], "reading gives strs alone"),
        "Test_Csv.test_reader_reentrant_iterator": "a reader over an object that is its own iterable",
        "TestDialectRegistry.test_registry_badargs": "None where a str is expected",
        "TestDialectRegistry.test_copy": "the file's import of copy",
        "TestDialectRegistry.test_pickle": "the file's import of pickle",
        **dict.fromkeys([
            "TestDictFields.test_write_multiple_dict_rows",
            "TestDictFields.test_typo_in_extrasaction_raises_error",
            "TestDictFields.test_write_field_not_in_field_names_raise",
            "TestDictFields.test_write_field_not_in_field_names_ignore",
            "TestDictFields.test_dict_writer_fieldnames_rejects_iter",
            "TestDictFields.test_dict_writer_fieldnames_accepts_list",
        ], "dynamic code cannot pass a writer's file to DictWriter"),
        **dict.fromkeys([
            "TestDictFields.test_dict_reader_fieldnames_accepts_iter",
            "TestDictFields.test_dict_reader_fieldnames_accepts_list",
            "TestDictFields.test_dict_reader_set_fieldnames",
            "TestDictFields.test_dict_reader_fieldnames_is_optional",
            "TestDictFields.test_read_multi",
            "KeyOrderingTest.test_ordered_dict_reader",
        ], "dynamic code cannot iterate or pass what a typed signature gives"),
        **dict.fromkeys([
            "TestArrayWrites.test_int_write",
            "TestArrayWrites.test_double_write",
            "TestArrayWrites.test_float_write",
            "TestArrayWrites.test_char_write",
        ], "an import inside a method"),
        "TestDialectValidity.test_quoting": "sets an attribute a class gives an instance",
        **dict.fromkeys([
            "TestDialectValidity.test_delimiter",
            "TestDialectValidity.test_escapechar",
            "TestDialectValidity.test_lineterminator",
        ], "Dialect's placeholders are '' and -1, not None"),
        "TestDialectValidity.test_invalid_chars": "a class in a class",
        **dict.fromkeys([
            "TestSniffer.test_issue43625",
            "TestSniffer.test_has_header_strings",
            "TestSniffer.test_has_header",
            "TestSniffer.test_has_header_regex_special_delimiter",
            "TestSniffer.test_has_header_checks_20_rows",
            "TestSniffer.test_guess_quote_and_delimiter",
            "TestSniffer.test_sniff",
            "TestSniffer.test_delimiters",
            "TestSniffer.test_doublequote",
        ], "a class body with more than definitions"),
        **dict.fromkeys([
            "TestLeaks.test_create_read",
            "TestLeaks.test_create_write",
            "TestLeaks.test_read",
            "TestLeaks.test_write",
        ], "unittest.skipUnless"),
        "MiscTestCase.test__all__": "the module as a value",
        "MiscTestCase.test_lazy_import": "a method decorator",
        "MiscTestCase.test_disallow_instantiation": "test.support",
    }),
    "quopri": Suite(["test_quopri.py"], changes=[
        # (the decorator runs each test a second time with CPython's Python functions)
        (r"(?ms)^def withpythonimplementation.*?(?=^class )", ""), (r"(?m)^\s*@withpythonimplementation\n", ""),
        (r"(?m)^import sys, io, subprocess$", "")], not_run={
        **dict.fromkeys(["QuopriTestCase.test_encode", "QuopriTestCase.test_decode"], "needs io (files)"),
        **dict.fromkeys(["QuopriTestCase.test_scriptencode", "QuopriTestCase.test_scriptdecode"], "runs the script")}),
    "getopt": Suite(["test_getopt.py"], changes=[
        # a program has no environment, and no option string of the module begins with '-'
        (r"(?ms)^    def setUp\(self\):.*?(?=^    def assertError)", ""),
        (r"(?ms)^        # Return positional arguments intermixed.*?(?=^        # Posix style via \+)", ""),
        (r"(?ms)^        # Posix style via POSIXLY_CORRECT.*?(?=^    def test_issue4629)", ""),
        (r"(?ms)^def test_libref_examples.*?(?=^if __name__)", ""),
        (r"(?m)^from (test\.support\.os_helper|test\.support\.i18n_helper|test\.support\.\w+) import .*$", ""),
        (r"(?m)^import doctest$", "")], not_run={
        **{f"GetoptTests.test_{name}": "a function the module does not export" for name in (
            "short_has_arg", "long_has_args", "do_shorts", "do_longs")}}),
    "base64": Suite(["test_base64.py"], changes=[
        (r"(?m)^from array import array$", "")], rewrite=typed_asserts, not_run={
        "LazyImportTest.*": "uses CPython's own test helpers",
        "TestMain.*": "needs os and the command line",
        **dict.fromkeys(["LegacyBase64TestCase.test_encode", "LegacyBase64TestCase.test_decode"], "needs io (files)"),
        **{f"BaseXYTestCase.test_{name}": BYTES for name in (
            "b64decode_altchars", "b64decode_invalid_chars", "b32decode_casefold", "b32decode_map01", "b32decode_error",
            "b32hexdecode_error")},
        **{f"BaseXYTestCase.test_{name}": "passes a str where the module takes bytes only" for name in (
            "b64decode_padding_error", "b16decode")},
        **{f"BaseXYTestCase.test_{name}": "a85 and z85 are not in the module" for name in (
            "a85encode", "a85decode", "a85_padding", "a85decode_errors", "z85encode", "z85decode",
            "z85decode_errors", "decode_nonascii_str")},
        "BaseXYTestCase.test_ErrorHeritage": "the unittest of these tests has no assertIsSubclass"}),
    "binascii": Suite(["test_binascii.py"], changes=[
        (r"(?m)^import array$", ""), (r"(?ms)^class ArrayBinASCIITest.*?(?=^class ChecksumBigBufferTestCase)", ""),
        (r"self\.type2test\(", "bytes("), (r"(?m)^    type2test = bytes$", ""),
        (r"(?m)^        type2test = self\.type2test$", ""), (r"\btype2test\(", "bytes("),
        (r"\n    rawdata \+= ", " + ")], rewrite=typed_asserts, not_run={
        **{f"BinASCIITest.test_{name}": RE for name in ("base64_strict_mode", "base64_excess_data", "base64errors")},
        **{f"BinASCIITest.test_{name}": "uses the module as a value" for name in (
            "functions", "returned_value", "unicode_a2b")},
        **{f"BinASCIITest.test_{name}": "needs hypothesis" for name in ("hex_roundtrip", "base64_roundtrip")},
        "BinASCIITest.test_exceptions": "the unittest of these tests has no assertIsSubclass",
        "BinASCIITest.test_c_contiguity": "memoryview",
        "ChecksumBigBufferTestCase.test_big_buffer": "needs gigabytes",
        "BinASCIITest.test_b2a_qp_a2b_qp_round_trip": "needs hypothesis",
        **{f"BinASCIITest.test_{name}": "uu and crc_hqx are not in the module" for name in (
            "uu", "b2a_roundtrip", "crc_hqx", "empty_string")}}),
    "keyword": Suite(["test_keyword.py"], {
        "Test_iskeyword.test_none_value_is_not_a_keyword": "a call that is an error when compiling (a str is taken)",
        **dict.fromkeys(("Test_iskeyword.test_changing_the_kwlist_does_not_affect_iskeyword",
                         "Test_iskeyword.test_changing_the_softkwlist_does_not_affect_issoftkeyword"), "a module as a value"),
        **dict.fromkeys(("Test_iskeyword.test_all_keywords_fail_to_be_used_as_names",
                         "Test_iskeyword.test_all_soft_keywords_can_be_used_as_names"), "exec()"),
    }),
    "random": Suite(["test_random.py"], changes=[
        (r"(?m)^(import (unittest\.mock|os|time|pickle|shlex|warnings|test\.support)|from functools import partial|from fractions.*|from collections import .*|from test import support)$", ""),
        (r"(?ms)^try:\n    random\.SystemRandom\(\).*?(?=^class TestRawMersenneTwister)", ""),
        (r"(?ms)^class CommandLineTest.*?(?=^if __name__)", ""),
    ], rewrite=inlined, not_run={
        **dict.fromkeys((
            "TestRawMersenneTwister.test_bug_41052", "TestRawMersenneTwister.test_bug_42008", "MersenneTwister_TestBasicOps.test_guaranteed_stable",
            "MersenneTwister_TestBasicOps.test_bug_27706", "MersenneTwister_TestBasicOps.test_setstate_middle_arg",
            "MersenneTwister_TestBasicOps.test_saverestore", "MersenneTwister_TestBasicOps.test_randrange_index",
            "MersenneTwister_TestBasicOps.test_randint",
        ), "tests _random, getstate(), seed()'s version or __index__"),
        **dict.fromkeys((
            "MersenneTwister_TestBasicOps.test_bug_31478", "MersenneTwister_TestBasicOps.test_bug_31482",
            "MersenneTwister_TestBasicOps.test_getrandbits_4G_bits", "MersenneTwister_TestBasicOps.test_randbytes_256M",
            "MersenneTwister_TestBasicOps.test_autoseed", "MersenneTwister_TestBasicOps.test_seedargs",
            "MersenneTwister_TestBasicOps.test_seed_no_mutate_bug_44018", "MersenneTwister_TestBasicOps.test_choice_with_numpy",
            "MersenneTwister_TestBasicOps.test_sample_on_seqsets",
            "MersenneTwister_TestBasicOps.test_pickling", "TestRandomSubclassing.test_subclasses_overriding_methods", "TestModule.test__all__",
        ), "a form of the test's own code Snakehead does not take"),
        **dict.fromkeys((
            "MersenneTwister_TestBasicOps.test_getrandbits_2G_bits",
        ), SLOW),
        **dict.fromkeys((
            "MersenneTwister_TestBasicOps.test_randbelow_without_getrandbits", "TestDistributions.test_von_mises_range",
            "TestDistributions.test_gammavariate_alpha_between_zero_and_one", "TestModule.testMagicConstants",
        ), "reads the module's private constants"),
        **dict.fromkeys((
            "MersenneTwister_TestBasicOps.test_choices_algorithms", "MersenneTwister_TestBasicOps.test_sample_counts_equivalence",
            "MersenneTwister_TestBasicOps.test_sample_on_dicts",
            "MersenneTwister_TestBasicOps.test_sample_on_sets", "MersenneTwister_TestBasicOps.test_sample_with_counts",
            "MersenneTwister_TestBasicOps.test_choices",
            "MersenneTwister_TestBasicOps.test_choices_with_all_zero_weights", "MersenneTwister_TestBasicOps.test_choices_negative_total",
            "MersenneTwister_TestBasicOps.test_choices_infinite_total", "MersenneTwister_TestBasicOps.test_randrange_errors",
            "TestDistributions.test_binomialvariate",
        ), 'gives choices() a str or a range, or sample() counts, a set or a dict, from dynamic code; or needs partial, Fraction or Counter'),
        **dict.fromkeys((
            "MersenneTwister_TestBasicOps.test_seed_when_randomness_source_not_found", "MersenneTwister_TestBasicOps.test_bug_1727780",
            "TestDistributions.test_zeroinputs", "TestDistributions.test_avg_std", "TestDistributions.test_gammavariate_alpha_greater_one",
            "TestDistributions.test_gammavariate_alpha_equal_one", "TestDistributions.test_gammavariate_alpha_equal_one_equals_expovariate",
            "TestDistributions.test_betavariate_return_zero", "TestModule.test_after_fork",
        ), 'needs unittest.mock or a part of test.support'),
        "MersenneTwister_TestBasicOps.test_setstate_first_arg": "tests setstate()",
        **dict.fromkeys(("MersenneTwister_TestBasicOps.test_getrandbits", "MersenneTwister_TestBasicOps.test_randbytes"),
                        "calls the mixin's method through super(), which the cut writes into the class"),
    }),
    "datetime": Suite(["datetimetester.py"], changes=[
        (r"(?m)^(import (contextlib|copy|decimal|io|os|pickle|random|re|struct|textwrap|warnings|datetime as datetime_module|time as _time)"
         r"|import _strptime|from array .*|from operator .*|from test\.support.*|from test import support)$", ""),
        (r"(?ms)^try:\n    import _\w+\n.*?(?=^[^ \ne])", ""),
        (r"(?ms)^pickle_loads = .*?(?=^EPOCH_NAIVE)", ""),
        # (an f-string's literal NUL is lost on the C++ path: the same str written as a sum)
        (r"f'\\0\{s1\}\\0\{s2\}'", r"'\\0' + s1 + '\\0' + s2"),
        (r"f'\{s1\}\\0\{s2\}\\0'", r"s1 + '\\0' + s2 + '\\0'"),
        # (the tests of zone files, of the C API and of the extension module)
        (r"(?ms)^def pairs\(iterable\):.*?(?=^def load_tests)", ""),
        (r"(?ms)^def load_tests.*?(?=^if __name__)", ""),
        # (the US and European zones written as tzinfo subclasses, made at the module's top: a
        # program with one does not compile, datetime's __eq__ calling its utcoffset())
        (r"(?ms)^def first_sunday_on_or_after\(dt\):.*?(?=^class Oddballs)", ""),
        (r"(?ms)^class tzinfo2\(tzinfo\):.*?(?=^class TestLocalTimeDisambiguation)", ""),
        # (one base a class: the mixins' tests of TZInfoBase are not run)
        (r"(?m)^class HarmlessMixedComparison:$", "class HarmlessMixedComparison(unittest.TestCase):"),
        (r"\(HarmlessMixedComparison, unittest\.TestCase\)", "(HarmlessMixedComparison)"),
        (r"\((TestTime|TestDateTime), TZInfoBase, unittest\.TestCase\)", r"(\1)"),
        (r"(?m)^@unittest\.skipIf\(\n?(.*\n)??.*\)\n", ""),
        # (a tzinfo's methods as the typed base declares them: an override keeps its signature)
        (r"def (utcoffset|dst)\(self, (\w+)\):", r"def \1(self, \2: datetime | None, /) -> timedelta | None:"),
        (r"def tzname\(self, (\w+)\):", r"def tzname(self, \1: datetime | None, /) -> str | None:"),
        (r"def fromutc\(self, (\w+)\):", r"def fromutc(self, \1: datetime, /) -> datetime:"),
    ], rewrite=flattened, not_run={
        **dict.fromkeys((
            "TestModule.test_constants", "TestModule.test_all", "TestModule.test_name_cleanup", "TestModule.test_divide_and_round",
            "TestTZInfo.test_refcnt_crash_bug_22044", "TestTimeZone.test_repr", "TestTimeDelta.test_roundtrip", "TestTimeDelta.test_division",
            "TestTimeDelta.test_remainder", "TestTimeDelta.test_divmod", "TestTimeDelta.test_issue31752", "TestDate.test_roundtrip",
            "TestDate.test_fromtimestamp", "*.test_strftime_trailing_percent", "TestDateTime.test_roundtrip", "*.test_more_ctime",
            "TestDateTime.test_fromtimestamp", "*.test_utcfromtimestamp", "TestSubclassDateTime.test_fromtimestamp", "TestTime.test_roundtrip",
            "TestTimeTZ.test_roundtrip", "TestDateTimeTZ.test_tz_aware_arithmetic", "TestDateTimeTZ.test_roundtrip",
            "TestDateTimeTZ.test_fromtimestamp", "Oddballs.test_check_arg_types", "TestLocalTimeDisambiguation.test_fromtimestamp_lord_howe",
            "TestLocalTimeDisambiguation.test_timestamp_lord_howe",
        ), "needs a module, a built-in or a base class Snakehead does not have"),
        **dict.fromkeys((
            "TestTZInfo.test_subclass_must_override", "TestTimeDelta.test_harmless_mixed_comparison", "TestDate.test_harmless_mixed_comparison",
            "TestDateTime.test_microsecond_rounding", "*.test_utcfromtimestamp_limits", "*.test_insane_utcfromtimestamp",
            "*.test_negative_float_utcfromtimestamp", "*.test_utcnow", "TestDateTime.test_harmless_mixed_comparison",
            "TestSubclassDateTime.test_microsecond_rounding", "TestSubclassDateTime.test_harmless_mixed_comparison",
            "TestTime.test_harmless_mixed_comparison", "TestTimeTZ.test_harmless_mixed_comparison", "TestDateTimeTZ.test_tzinfo_now",
            "TestDateTimeTZ.test_tzinfo_fromtimestamp", "TestDateTimeTZ.test_tzinfo_utcnow", "TestDateTimeTZ.test_tzinfo_utcfromtimestamp",
            "TestDateTimeTZ.test_microsecond_rounding", "TestDateTimeTZ.test_harmless_mixed_comparison", "Oddballs.test_extra_attributes",
        ), "needs a part of unittest or test.support the tests' own does not have"),
        **dict.fromkeys((
            "TestDateTimeTZ.test_more_astimezone",
        ), "a tzinfo subclass of dynamic code whose method gives another type than the base's"),
        **dict.fromkeys((
            "TestTZInfo.test_pickling_base", "TestTZInfo.test_pickling_subclass", "TestTimeZone.test_pickle", "*.test_pickling",
            "*.test_isocalendar_pickling", "*.test_compat_unpickle", "*.test_pickling_subclass_date", "*.test_more_pickling",
            "*.test_pickling_subclass_datetime", "*.test_pickling_subclass_time", "TestLocalTimeDisambiguation.test_pickle_fold",
        ), "uses the pickle protocol"),
        **dict.fromkeys((
            "TestTZInfo.test_issue23600", "TestTimeZone.test_cannot_subclass", "TestTimeDelta.test_issue31293", "TestDate.test_subclass_date",
            "*.test_subclass_alternate_constructors", "*.test_strftime_with_bad_tzname_replace", "TestDateTime.test_subclass_datetime",
            "*.test_subclass_alternate_constructors_datetime", "*.test_subclass_now", "TestDateTime.test_subclass_date",
            "TestSubclassDateTime.test_subclass_datetime", "TestSubclassDateTime.test_subclass_date", "*.test_subclass_time", "TestTimeTZ.test_zones",
            "TestTimeTZ.test_subclass_timetz", "TestDateTimeTZ.test_subclass_datetimetz", "TestDateTimeTZ.test_subclass_datetime",
            "TestDateTimeTZ.test_subclass_date",
        ), "defines a class in the method that reads its locals"),
        **dict.fromkeys((
            "TestTimeZone.test_class_members", "*.test_utcoffset", "TestTimeZone.test_tzname", "TestTimeZone.test_comparison",
            "HarmlessMixedComparison.test_harmless_mixed_comparison", "HarmlessMixedComparison.test_harmful_mixed_comparison", "*.test_format",
            "*.test_subclass_replace", "*.test_fromisoformat_subclass", "TestDateTime.test_fromisoformat_timezone",
            "TestSubclassDateTime.test_fromisoformat_timezone", "TestDateTimeTZ.test_fromisoformat_timezone",
            "TestLocalTimeDisambiguation.test_vilnius_1941_fromutc", "TestLocalTimeDisambiguation.test_vilnius_1941_toutc",
            "TestLocalTimeDisambiguation.test_replace", "TestLocalTimeDisambiguation.test_dst", "TestLocalTimeDisambiguation.test_fromutc",
            "TestLocalTimeDisambiguation.test_mixed_compare_regular", "TestLocalTimeDisambiguation.test_mixed_compare_fold",
            "TestLocalTimeDisambiguation.test_mixed_compare_gap", "TestLocalTimeDisambiguation.test_hash_aware",
        ), "a form of the test's own code Snakehead does not take"),
        **dict.fromkeys((
            "TestTimeZone.test_constructor", "TestTimeZone.test_fromutc", "*.test_fromtimestamp_with_none_arg", "*.test_today", "*.test_astimezone",
            "TestDateTimeTZ.test_aware_subtract", "TestLocalTimeDisambiguation.test_constructors",
        ), "a call that is an error when compiling (a wrong type on purpose, or an argument left out here)"),
        **dict.fromkeys((
            "TestTimeZone.test_copy", "TestTimeZone.test_deepcopy", "TestDate.test_replace", "TestDateTime.test_replace",
            "*.test_subclass_replace_fold", "TestSubclassDateTime.test_replace", "TestTime.test_replace", "TestTimeTZ.test_replace",
            "TestDateTimeTZ.test_replace",
        ), "needs copy of an object"),
        **dict.fromkeys((
            "*.test_computations", "TestDateOnly.test_delta_non_days_ignored", "*.test_extreme_ordinals", "TestDate.test_overflow",
            "TestDate.test_extreme_timedelta", "*.test_fromtimestamp_limits", "TestDateTime.test_overflow", "TestSubclassDateTime.test_overflow",
            "TestDateTimeTZ.test_overflow", "Oddballs.test_date_datetime_comparison",
            "TestDateTime.test_combine", "TestSubclassDateTime.test_combine",
        ), "d - delta, or a date and a datetime mixed: methods cannot be overloaded yet, and datetime is no date"),
        **dict.fromkeys((
            "TestTimeDelta.test_disallowed_computations", "TestTimeDelta.test_disallowed_special", "TestTimeDelta.test_overflow",
            "TestTimeDelta.test_microsecond_rounding", "*.test_isoformat_timezone", "TestTimeTZ.test_fromisoformat_timezone",
        ), "an operator of one type only, and no reflected operators"),
        **dict.fromkeys((
            "TestTimeDelta.test_subclass_date", "TestTimeDelta.test_subclass_datetime",
        ), "a date and a timedelta give a date, not the subclass"),
        **dict.fromkeys((
            "*.test_strptime", "*.test_strptime_single_digit", "*.test_strptime_leap_year", "*.test_valuerror_messages",
            "*.test_fromisoformat_fails_datetime_valueerror", "*.test_fromisoformat_fails_surrogate", "*.test_strptime_tz", "*.test_strptime_errors",
        ), "needs strptime() or re"),
        **dict.fromkeys((
            "*.test_timetuple", "*.test_more_timetuple", "TestDateTimeTZ.test_tzinfo_timetuple", "TestDateTimeTZ.test_utctimetuple",
        ), "needs timetuple() (there is no struct_time)"),
        **dict.fromkeys((
            "*.test_backdoor_resistance", "*.test_fromisoformat_fails_typeerror",
        ), "a bytes cannot be an Any yet"),
        **dict.fromkeys((
            "*.test_timestamp_naive", "TestDateTimeTZ.test_astimezone_default_eastern", "TestLocalTimeDisambiguation.test_fromtimestamp",
            "TestLocalTimeDisambiguation.test_timestamp",
        ), "fails under CPython too: the cut takes out what it needs (run_with_tz, an import)"),
        **dict.fromkeys((
            "TestDateTime.test_extreme_timedelta", "TestSubclassDateTime.test_extreme_timedelta", "TestDateTimeTZ.test_extreme_timedelta",
        ), "dynamic code gives an int | float parameter a float: an int past 2**53 is rounded"),
    }),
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
            "TestDecode.test_bytes": BYTES, "TestDecode.test_string_with_utf8_bom": BYTES,
            "TestDecode.test_object_pairs_hook": COLLECTIONS,
            "TestDecode.test_invalid_input_type": "loads() takes a str: the TypeError is Snakehead's (expected str, got int)",
            "TestDecode.test_limit_int": "sets sys.set_int_max_str_digits()",
            "TestDefault.test_bad_default": COLLECTIONS,
            "TestDump.test_encode_evil_dict": "derives a class from dict",
            **{f"TestEnum.test_{name}": "Enums of floats, and members whose values are computed" for name in ("floats", "weird_floats", "dict_keys", "dict_values", "list")},
            "TestFail.test_not_serializable": "takes a module as a value",
            "TestRecursion.test_endless_recursion": "encodes a complex",
            "TestUnicode.test_bytes_decode": BYTES,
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
            "realpath_curdir realpath_pardir realpath_deep_recursion"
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
            "realpath_pardir_missing_ok commonpath"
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
        **{f"GlobTests.test_{t}": "does not run under CPython as cut here" for t in (
            "glob_magic_in_drive escape_windows"
        ).split()},
        **{f"GlobTests.test_{t}": "needs a function Snakehead's module does not have" for t in (
            "glob_named_pipe"
        ).split()},
        **{f"GlobTests.test_{t}": "needs warnings" for t in (
            "glob0 glob1"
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
            "fspath_common"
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
            "fspath_common"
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
        **{f"PathTest.test_{t}": "passes an Any to a parameter of a union, a function or an iterable" for t in (
            "glob_pathlike glob_dot rglob_pathlike fspath_common"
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
            "from_uri_pathname2url_posix"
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


# the modules over a C library, and the library a shvm of their own has (native_vm.py)
NATIVE = {"bz2": "bz2", "gzip": "zlib", "lzma": "lzma", "sqlite3": "sqlite3", "zlib": "zlib", "zstd": "zstd"}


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
    for pattern, new, *times in suite.changes:
        text = re.sub(pattern, new, text, count=times[0] if times else 0)
    text = evaluated(text)
    if suite.rewrite is not None:
        text = suite.rewrite(text)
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


def kept_import(node: ast.stmt, keep: set[str], module: str) -> bool:
    dropped = DROPPED - keep - {module}   # (the module under test stays, though others' tests drop it)
    if isinstance(node, ast.Import):
        return all(a.name.split(".")[0] not in dropped for a in node.names)
    if isinstance(node, ast.ImportFrom):
        return (node.module or "").split(".")[0] not in dropped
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


def program(source: str, tree: ast.Module, suite: Suite, module: str, cases: list[Case]) -> str:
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
                not kept_import(n, suite.keep, module) or not used & {(a.asname or a.name).split(".")[0] for a in n.names}):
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
    for at, dirs, _ in os.walk(d):   # (a test that failed may leave a directory nobody may list or change)
        for name in dirs:
            if not os.path.islink(os.path.join(at, name)):
                os.chmod(os.path.join(at, name), 0o700)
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
    for module in args.modules or list(SUITES):
        suite = SUITES[module]
        # (shvm: with the C library that the module is written over)
        if module in NATIVE:
            shvm = str(shvm_with(args.snakehead.resolve(), NATIVE[module]))
        else:
            out = ROOT / "build" / "vm"
            subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(out)], check=True, stdout=subprocess.DEVNULL)
            shvm = str(out / "shvm")
        jobs: list[tuple[Case, Path, str]] = []
        for name in suite.files:
            path = lib_file(args.lib, name)
            source = test_source(args.lib, suite, name)
            tree = ast.parse(source)
            # (what is too slow is not tried either: the others not run are, as one that passes now is told)
            cases = [c for c in cases_of(tree) if args.k in c.name and c.cls not in suite.bases and suite.not_run.get(c.name) != SLOW]
            for c in cases:
                d = WORK / module / path.stem / c.name
                d.mkdir(parents=True, exist_ok=True)
                for shim in ["unittest.py", "support.py", *suite.beside]:
                    shutil.copy(SHIM / shim, d / shim)
                (d / "t.py").write_text(program(source, tree, suite, module, [c]), encoding="utf-8")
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
                (d / "t.py").write_text(program(source, ast.parse(source), suite, module, cases), encoding="utf-8")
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
