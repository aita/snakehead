# SPDX-License-Identifier: MIT
"""CPython 3.14's own tests, one method at a time, through Snakehead.

    python tests/cpython_survey.py [-j N] [--engine vm,cpp] [--only test_int,test_str.StrTest.test_x]
                                   [--shard I/N] [--json FILE]
    python tests/cpython_survey.py --markdown | --list REGEX [--json FILE]    (of a run's results)
    python tests/cpython_survey.py --show MODULE.CLASS.METHOD                 (its program)

The test files are fetched from the tag of github.com/python/cpython that TAG names, once, into
build/cpython_survey/ (they are never committed). For each `test_*` method of each TestCase the tool
writes a program of its own:

  - the module-level names the method uses, and the helper methods, class constants and setUp of
    its class; nothing of unittest: an assertion becomes a plain check that prints a line
    where it does not hold (`assertEqual(a, b)` is `if not (a == b): print("CHECK ...")`), and
    assertRaises a try statement that prints the exception's class and text;
  - it is checked as a typed module first and, if it does not type, as dynamic code
    (`# snakehead: mode=python`, SPEC.md 3.2).

CPython 3.14 runs the same program: a method whose program does not pass there (it needs unittest,
a file, a CPython module the rewriting leaves out) is not counted against Snakehead. The rest run on
the register VM and, built, on the C++ path; stdout and the exit status must be CPython's.

The examples of the files' doctests are programs too: `test_extcall.doctest.N` is the examples between
two pieces of text, with the earlier ones that bind the names it uses. The code CPython's tests expect
a SyntaxError of (`test_syntax.invalid.N`) is a program that Snakehead has to reject.

The checker stops at its first error, which would hide what the rest of a method does: the tool
notes the reason, drops the statement the error is in and goes on, at most MAX_DROPS times
(likewise a statement that raises when it runs). So a method is one of

  same      everything of it runs as in CPython
  part      statements were dropped (each with its reason), the rest runs as in CPython
  differs   what runs gives another result
  rejected  nothing of it is left

Reasons are matched against REASONS below: (a) a wrong result, (b) not supported, (c) a difference
SPEC.md 8.1 (or another decided section) keeps. A reason no pattern matches is listed as
"unclassified", so that a new one is seen. docs/cpython-survey.md has the tables of the last run.

Results are cached by the program's text and the engines' files (build/cpython_survey/cache); a
second run after a change of the compiler takes what the change costs.
"""
from __future__ import annotations

import argparse
import ast
import collections
import copy
import doctest
import hashlib
import importlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
TAG = "v3.14.6"
URL = f"https://raw.githubusercontent.com/python/cpython/{TAG}/Lib/test/"
WORK = ROOT / "build" / "cpython_survey"
SUPPORT = ["list_tests", "seq_tests", "string_tests"]  # mixins the modules below derive from
MODULES = [
    "test_grammar", "test_generators", "test_exceptions", "test_int", "test_float", "test_str",
    "test_list", "test_dict", "test_set", "test_tuple", "test_format", "test_dataclasses/__init__",
    "test_enum", "test_contextlib", "test_math", "test_bool", "test_range", "test_slice",
    "test_bytes", "test_long", "test_complex", "test_functools", "test_itertools", "test_operator",
    "test_bisect", "test_heapq", "test_scope", "test_class", "test_augassign", "test_binop",
    "test_compare", "test_richcmp", "test_contains", "test_iter", "test_enumerate", "test_index",
    "test_isinstance", "test_property", "test_keywordonlyarg", "test_positional_only_arg",
    "test_pow", "test_hash", "test_sort", "test_with", "test_raise", "test_fstring",
    "test_string_literals", "test_decorators", "test_dictcomps", "test_setcomps",
    "test_named_expressions", "test_patma", "test_opcodes", "test_string/test_string",
    "test_textwrap", "test_statistics",
    # the rest of the language's own tests
    "test_syntax", "test_descr", "test_super", "test_unpack", "test_unpack_ex", "test_extcall",
    "test_funcattrs", "test_metaclass", "test_subclassinit", "test_type_params", "test_type_aliases",
    "test_type_annotations", "test_coroutines", "test_asyncgen", "test_yield_from", "test_generator_stop",
    "test_except_star", "test_exception_group", "test_exception_hierarchy", "test_exception_variations",
    "test_baseexception", "test_global", "test_genexps", "test_listcomps", "test_unary", "test_typechecks",
    "test_abc", "test_dynamic", "test_dynamicclassattribute", "test_genericclass", "test_genericalias",
    "test_int_literal", "test_tstring", "test_pep646_syntax", "test_builtin", "test_types", "test_call",
    "test_descrtut", "test_print", "test_eof", "test_numeric_tower", "test_abstract_numbers",
]
MAX_DROPS = 25


# ---------------------------------------------------------------- the test files

def fetch(name: str) -> Path:
    path = WORK / TAG / (name.replace("/__init__", "").replace("/", "_") + ".py")
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(URL + name + ".py", timeout=60) as r:
            data = r.read()
        tmp = path.with_suffix(".tmp")
        tmp.write_bytes(data)
        tmp.replace(path)
    return path


def clone(n: object) -> object:
    """A deep copy of a tree (copy.deepcopy, several times faster)."""
    if isinstance(n, list):
        return [clone(x) for x in n]
    if not isinstance(n, ast.AST) or isinstance(n, (ast.expr_context, ast.operator, ast.unaryop, ast.cmpop, ast.boolop)):
        return n
    c = type(n)(**{f: clone(v) for f, v in ast.iter_fields(n)})
    for a in ("lineno", "col_offset", "end_lineno", "end_col_offset"):
        if hasattr(n, a):
            setattr(c, a, getattr(n, a))
    return c


# What a test takes from test.support, written plainly.
SUPPORT_DEFS = {
    "verbose": "verbose = False",
    "gc_collect": "def gc_collect():\n    pass",
    "ALWAYS_EQ": "class EqualToAll:\n    def __eq__(self, x):\n        return True\n"
                 "    def __ne__(self, x):\n        return False\nALWAYS_EQ = EqualToAll()",
    "NEVER_EQ": "class EqualToNone:\n    def __hash__(self):\n        return 0\n    def __eq__(self, x):\n        return False\n"
                "    def __ne__(self, x):\n        return True\nNEVER_EQ = EqualToNone()",
    # an iterator that divides by zero in the methods it is told to
    "BrokenIter": "class BrokenIter:\n"
                  "    def __init__(self, init_raises=False, next_raises=False, iter_raises=False):\n"
                  "        self.at_iter = iter_raises\n        self.at_next = next_raises\n        self.check(init_raises)\n"
                  "    def check(self, fail):\n        return 1 // (0 if fail else 1)\n"
                  "    def __iter__(self):\n        self.check(self.at_iter)\n        return self\n"
                  "    def __next__(self):\n        self.check(self.at_next)",
}


class Module:
    """A test file: its top-level definitions by name (the statement that makes each)."""

    def __init__(self, name: str):
        self.path = fetch(name)
        self.name = self.path.stem
        self.tree = ast.parse(self.path.read_text(encoding="utf-8"))
        self.defs: dict[str, ast.stmt] = {}  # (the first)
        self.binds: dict[str, list[ast.stmt]] = {}  # (all: a table a loop fills)
        self.order: dict[ast.stmt, int] = {}
        self.classes: dict[str, ast.ClassDef] = {}
        self.names: dict[ast.AST, set[str]] = {}  # (free_names of each definition)
        for i, s in enumerate(self.tree.body):  # x = import_helper.import_fresh_module("m", ...): import m as x
            if isinstance(s, ast.Assign) and isinstance(s.value, ast.Call) and isinstance(s.targets[0], ast.Name) \
                    and ast.unparse(s.value.func).endswith("import_fresh_module"):
                self.tree.body[i] = ast.parse(f"import {ast.literal_eval(s.value.args[0])} as {s.targets[0].id}").body[0]
        for i, s in enumerate(self.tree.body):
            if isinstance(s, ast.ImportFrom) and s.names[0].name == "*" and s.module:
                star = importlib.import_module(s.module)
                names = getattr(star, "__all__", None) or [x for x in dir(star) if x[0] != "_"]
                self.tree.body[i] = s = ast.copy_location(
                    ast.ImportFrom(s.module, [ast.alias(x) for x in names], 0), s)
        for i, s in enumerate(self.tree.body):
            self.order[s] = i
            for n in bound_names(s):
                self.defs.setdefault(n, s)
                self.binds.setdefault(n, []).append(s)
            if isinstance(s, ast.ClassDef):
                self.classes[s.name] = s


def bound_names(s: ast.stmt) -> set[str]:
    if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
        return {s.name}
    if isinstance(s, (ast.Import, ast.ImportFrom)):
        return {(a.asname or a.name).split(".")[0] for a in s.names}
    return {n.id for n in ast.walk(s) if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Store)}


MODS: dict[str, Module] = {}


def find_class(mod: Module, node: ast.expr) -> tuple[Module, ast.ClassDef] | None:
    if isinstance(node, ast.Name):
        if node.id in mod.classes:
            return mod, mod.classes[node.id]
        d = mod.defs.get(node.id)
        if isinstance(d, ast.ImportFrom) and d.module and d.module.split(".")[-1] in MODS:
            other = MODS[d.module.split(".")[-1]]
            if node.id in other.classes:
                return other, other.classes[node.id]
    if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name) and node.value.id in MODS:
        other = MODS[node.value.id]
        if node.attr in other.classes:
            return other, other.classes[node.attr]
    return None


def mro(mod: Module, cls: ast.ClassDef) -> tuple[list[tuple[Module, ast.ClassDef]], bool]:
    """The class and its bases, nearest first, and whether it is a TestCase."""
    seen, is_test = [(mod, cls)], False
    for b in cls.bases:
        if ast.unparse(b) in ("unittest.TestCase", "TestCase", "ComplexesAreIdenticalMixin", "ExtraAssertions"):
            is_test = is_test or "TestCase" in ast.unparse(b)
            continue
        found = find_class(mod, b)
        if found:
            up, t = mro(*found)
            is_test = is_test or t
            for u in up:
                if u in seen:
                    seen.remove(u)
                seen.append(u)
    return seen, is_test


# ---------------------------------------------------------------- unittest, rewritten

class NotRewritten(Exception):
    """The method uses something of unittest or test.support this tool has no plain form of."""


COMPARE = {"assertEqual": "==", "assertNotEqual": "!=", "assertIs": "is", "assertIsNot": "is not",
           "assertIn": "in", "assertNotIn": "not in", "assertGreater": ">", "assertGreaterEqual": ">=",
           "assertLess": "<", "assertLessEqual": "<=", "assertListEqual": "==", "assertTupleEqual": "==",
           "assertDictEqual": "==", "assertSetEqual": "==", "assertSequenceEqual": "==",
           "assertMultiLineEqual": "=="}


def stmts(text: str, **parts: ast.expr | list[ast.stmt]) -> list[ast.stmt]:
    """Statements from [text], its names __x replaced by [parts] (a statement list for `__x` alone)."""
    class Put(ast.NodeTransformer):
        def visit_Name(self, n: ast.Name) -> ast.AST:
            p = parts.get(n.id[2:]) if n.id.startswith("__") else None
            return clone(p) if p is not None else n  # type: ignore[return-value]

        def visit_Expr(self, n: ast.Expr) -> object:
            if isinstance(n.value, ast.Name) and n.value.id.startswith("__"):
                p = parts.get(n.value.id[2:])
                if isinstance(p, list):
                    return p
            return self.generic_visit(n)
    out: list[ast.stmt] = []
    for s in ast.parse(text).body:
        r = Put().visit(s)
        out += r if isinstance(r, list) else [r]
    return out


class Rewrite(ast.NodeTransformer):
    """The body of a method of a TestCase without unittest. [consts]: class attributes put in place
    of `self.x` (type2test = list), [members]: the class's other methods and attributes; those used
    are collected in [used]."""

    def __init__(self, me: str, consts: dict[str, ast.expr], members: set[str], where: str):
        self.me, self.consts, self.members, self.where = me, consts, members, where
        self.used: set[str] = set()
        self.put: set[str] = set()  # (the constants used)
        self.is_self = True
        self.cms: dict[str, str] = {}
        self.alias: dict[str, str] = {}  # eq = self.assertEqual
        self.n = 0

    def fresh(self, base: str) -> str:
        self.n += 1
        return f"{base}_{self.n}"

    def visit_Assign(self, n: ast.Assign) -> object:
        a = self.me_attr(n.value)
        if a and a.startswith("assert") and a not in self.members and isinstance(n.targets[0], ast.Name):
            self.alias[n.targets[0].id] = a
            return []
        return self.generic_visit(n)

    def me_attr(self, n: ast.AST) -> str | None:
        if isinstance(n, ast.Name) and n.id in self.alias:
            return self.alias[n.id]
        if self.is_self and isinstance(n, ast.Attribute) and isinstance(n.value, ast.Name) and n.value.id == self.me:
            return n.attr
        return None

    def visit_FunctionDef(self, n: ast.FunctionDef) -> ast.AST:
        params = {a.arg for a in [*n.args.posonlyargs, *n.args.args, *n.args.kwonlyargs]}
        was = self.is_self
        if self.me in params:
            self.is_self = False
        self.generic_visit(n)
        self.is_self = was
        return n

    def visit_Lambda(self, n: ast.Lambda) -> ast.AST:
        return self.visit_FunctionDef(n)  # type: ignore[arg-type, return-value]

    def visit_Attribute(self, n: ast.Attribute) -> ast.AST:
        # cm.exception of `with self.assertRaises(E) as cm`
        if isinstance(n.value, ast.Name) and n.value.id in self.cms and n.attr == "exception":
            return ast.Name(self.cms[n.value.id], n.ctx)
        a = self.me_attr(n)
        if a is not None:
            if a in self.consts and isinstance(n.ctx, ast.Load):
                self.put.add(a)
                return clone(self.consts[a])
            if a in self.members or not a.startswith(("assert", "subTest", "fail", "skipTest", "add")):
                self.used.add(a)
                return n
            raise NotRewritten(f"self.{a} as a value")
        self.generic_visit(n)
        return n

    def visit_Call(self, n: ast.Call) -> ast.AST:
        # self.fixtype(x) of a test of str itself is x
        a = self.me_attr(n.func)
        if a == "fixtype" and len(n.args) == 1 and ast.unparse(self.consts.get("type2test", ast.Constant(0))) == "str":
            return self.visit(n.args[0])
        self.generic_visit(n)
        return n

    def visit_With(self, n: ast.With) -> object:
        if len(n.items) == 1 and isinstance(n.items[0].context_expr, ast.Call):
            c, bound = n.items[0].context_expr, n.items[0].optional_vars
            a = self.me_attr(c.func)
            name = ast.unparse(c.func)
            if a == "subTest" or name.endswith(("adjust_int_max_str_digits", "infinite_recursion")):
                return self.block(n.body)
            if a in ("assertRaises", "assertRaisesRegex"):
                var = None
                if bound is not None:
                    if not isinstance(bound, ast.Name):
                        raise NotRewritten("assertRaises bound to a target")
                    var = self.cms[bound.id] = self.fresh(bound.id + "_exc")
                return self.raises(self.visit(c.args[0]), self.block(n.body), n.lineno, var)
            if a in ("assertWarns", "assertWarnsRegex", "assertLogs", "assertNoLogs"):
                raise NotRewritten(f"self.{a}")
        self.generic_visit(n)
        return n

    def block(self, body: list[ast.stmt]) -> list[ast.stmt]:
        out: list[ast.stmt] = []
        for s in body:
            r = self.visit(s)
            out += r if isinstance(r, list) else [r] if r is not None else []
        return out or [ast.Pass()]

    def raises(self, exc: ast.expr, body: list[ast.stmt], line: int, var: str | None) -> list[ast.stmt]:
        e = self.fresh("_e")
        keep = [ast.parse(f"{var} = {e}").body[0]] if var else []
        return stmts(f"try:\n    __body\nexcept __exc as {e}:\n    print('RAISED', {line}, type({e}).__name__, str({e}))\n"
                     f"    __keep\nelse:\n    print('CHECK', {line}, 'did not raise')",
                     body=body, exc=exc, keep=keep or [ast.Pass()])

    def visit_Expr(self, n: ast.Expr) -> object:
        c = n.value
        if not isinstance(c, ast.Call):
            return self.generic_visit(n)
        a, line = self.me_attr(c.func), n.lineno
        if a is None:
            return self.generic_visit(n)
        def fail(cond: str, **parts: ast.expr) -> list[ast.stmt]:
            return stmts(f"if not ({cond}):\n    print('CHECK', {line}, '{a}')", **parts)
        raw = c.args
        if a in ("assertRaises", "assertRaisesRegex"):
            k = 1 if a == "assertRaises" else 2
            if len(raw) <= k or any(isinstance(x, ast.Starred) for x in raw[:k + 1]):
                raise NotRewritten(f"self.{a} with starred arguments")
            args = [self.visit(x) for x in raw]
            kws = [ast.keyword(x.arg, self.visit(x.value)) for x in c.keywords]
            return self.raises(args[0], [ast.Expr(ast.Call(args[k], args[k + 1:], kws))], line, None)
        if a in ("checkequal", "checkraises") and a in self.members and self.is_str():
            r = self.check_method(a, c, line)
            if r is not None:
                return r
        if a in self.members:
            return self.generic_visit(n)
        if any(isinstance(x, ast.Starred) for x in raw):
            raise NotRewritten(f"self.{a} with starred arguments")
        args = [self.visit(x) for x in raw]
        kw = {x.arg: self.visit(x.value) for x in c.keywords if x.arg}
        if a in COMPARE and len(args) >= 2:
            op = COMPARE[a]
            if a == "assertNotEqual":  # (unittest's own spelling)
                return fail("__a != __b", a=args[0], b=args[1])
            return fail(f"__a {op} __b", a=args[0], b=args[1])
        if a == "assertTrue":
            return fail("__a", a=args[0])
        if a == "assertFalse":
            return stmts(f"if __a:\n    print('CHECK', {line}, '{a}')", a=args[0])
        if a == "assertIsNone":
            return fail("__a is None", a=args[0])
        if a == "assertIsNotNone":
            return fail("__a is not None", a=args[0])
        if a == "assertIsInstance":
            return fail("isinstance(__a, __b)", a=args[0], b=args[1])
        if a == "assertNotIsInstance":
            return fail("not isinstance(__a, __b)", a=args[0], b=args[1])
        if a in ("assertHasAttr", "assertNotHasAttr"):
            return fail(("not " if "Not" in a else "") + "hasattr(__a, __b)", a=args[0], b=args[1])
        if a == "assertIsSubclass":
            return fail("issubclass(__a, __b)", a=args[0], b=args[1])
        if a in ("assertFloatsAreIdentical", "assertComplexesAreIdentical", "assertFloatIdentical"):
            return fail("repr(__a) == repr(__b)", a=args[0], b=args[1])
        if a in ("assertStartsWith", "assertEndsWith"):
            return fail(f"__a.{a[6:].lower()}(__b)", a=args[0], b=args[1])
        if a in ("assertAlmostEqual", "assertNotAlmostEqual"):
            no = "not " if "Not" in a else ""
            if "delta" in kw or len(args) > 4:
                return fail(f"{no}abs(__a - __b) <= __d", a=args[0], b=args[1], d=kw.get("delta", args[-1]))
            places = kw.get("places") or (args[2] if len(args) > 2 else ast.Constant(7))
            return fail(f"{no}round(abs(__a - __b), __p) == 0", a=args[0], b=args[1], p=places)
        if a in ("assertRegex", "assertNotRegex"):
            return stmts(f"print('TEXT', {line}, __a)", a=args[0])
        if a == "assertCountEqual":
            x, y = self.fresh("_x"), self.fresh("_y")
            return stmts(f"{x} = list(__a)\n{y} = list(__b)\n"
                         f"if not (len({x}) == len({y})):\n    print('CHECK', {line}, '{a}')\n"
                         f"for _item in {x}:\n    if not ({x}.count(_item) == {y}.count(_item)):\n"
                         f"        print('CHECK', {line}, '{a}')", a=args[0], b=args[1])
        if a == "fail":
            return stmts(f"print('CHECK', {line}, 'fail')")
        if a == "check_syntax_error" or a.startswith(("assert", "skip", "add", "enter", "do", "id")):
            raise NotRewritten(f"self.{a}")
        return self.generic_visit(n)

    def is_str(self) -> bool:
        t = self.consts.get("type2test")
        return t is not None and ast.unparse(t) in ("str", "bytes", "bytearray")

    def check_method(self, a: str, c: ast.Call, line: int) -> list[ast.stmt] | None:
        """string_tests' checkequal(result, obj, "method", *args) and checkraises(E, obj, ...),
        which call by name: the call written out."""
        if len(c.args) < 3 or any(isinstance(x, ast.Starred) for x in c.args):
            return None
        name = c.args[2]
        if not (isinstance(name, ast.Constant) and isinstance(name.value, str)):
            return None
        t = ast.unparse(self.consts["type2test"])
        if t != "str":
            return None
        args = [self.visit(x) for x in c.args]
        call = ast.Call(ast.Attribute(args[1], name.value, ast.Load()), args[3:],
                        [ast.keyword(k.arg, self.visit(k.value)) for k in c.keywords if k.arg != "expected_msg"])
        if name.value == "__contains__" and len(args) == 4:
            call = ast.Compare(args[3], [ast.In()], [args[1]])  # type: ignore[assignment]
        if name.value == "__getitem__" and len(args) == 4:
            call = ast.Subscript(args[1], args[3], ast.Load())  # type: ignore[assignment]
        if name.value == "__mod__" and len(args) == 4:
            call = ast.BinOp(args[1], ast.Mod(), args[3])  # type: ignore[assignment]
        if a == "checkequal":
            return stmts(f"if not (__a == __b):\n    print('CHECK', {line}, '{a} {name.value}')", a=args[0], b=call)
        return self.raises(args[0], [ast.Expr(call)], line, None)


def free_names(nodes: list[ast.AST]) -> set[str]:
    out = {n.id for root in nodes for n in ast.walk(root) if isinstance(n, ast.Name)}
    return out


class Unit:
    """One test method as a program."""

    def __init__(self, module: str, cls: str, method: str):
        self.id = f"{module}.{cls}.{method}"
        self.module = module
        self.excluded = ""
        self.invalid = ""  # (a source text that is no Python)
        self.body: list[ast.stmt] = []

    def text(self, dynamic: bool, body: list[ast.stmt] | None = None) -> str:
        head = "# snakehead: mode=python\n" if dynamic else ""
        if self.invalid:
            return head + self.invalid.rstrip("\n") + "\n"
        m = ast.Module(self.body if body is None else body, [])
        return head + ast.unparse(ast.fix_missing_locations(m)) + "\n"


def decorators_exclude(node: ast.FunctionDef | ast.ClassDef) -> str:
    for d in node.decorator_list:
        t = ast.unparse(d)
        if "cpython_only" in t or "impl_detail" in t:
            return "CPython implementation detail"
        if "skip" in t or "requires" in t or "bigmemtest" in t or "run_with_locale" in t or "refcount" in t:
            return "needs a resource or is skipped"
        if "threading" in t or "patch" in t or "force_not_colorized" in t:
            return "needs test.support"
    return ""


def make_unit(mod: Module, cls: ast.ClassDef, order: list[tuple[Module, ast.ClassDef]], owner: Module,
              fn: ast.FunctionDef) -> Unit:
    u = Unit(mod.name, cls.name, fn.name)
    u.excluded = decorators_exclude(fn) or decorators_exclude(cls)
    if u.excluded:
        return u
    methods: dict[str, tuple[Module, ast.FunctionDef]] = {}
    attrs: dict[str, tuple[Module, ast.expr]] = {}
    others: dict[str, tuple[Module, ast.stmt]] = {}  # (a nested class, `a, b = 1, 2`)
    for m, c in order:
        for s in c.body:
            if isinstance(s, ast.FunctionDef):
                methods.setdefault(s.name, (m, s))
            elif isinstance(s, ast.Assign) and len(s.targets) == 1 and isinstance(s.targets[0], ast.Name):
                attrs.setdefault(s.targets[0].id, (m, s.value))
            elif isinstance(s, (ast.Assign, ast.ClassDef)):
                for x in bound_names(s):
                    others.setdefault(x, (m, s))
    consts = {k: v for k, (m, v) in attrs.items()
              if isinstance(v, (ast.Name, ast.Constant)) and k not in methods}
    members = set(methods) | set(attrs) | set(others)
    body_names = set(attrs) | set(others)
    try:
        done: dict[str, ast.stmt] = {}
        used: set[str] = set()
        sources: list[tuple[Module, ast.AST]] = []

        def rewrite(m: Module, f: ast.FunctionDef) -> set[str]:
            f = clone(f)
            args = f.args.args
            if any(ast.unparse(d) != "staticmethod" and "subTests" not in ast.unparse(d)
                   and "no_tracing" not in ast.unparse(d) and "tag" not in ast.unparse(d)
                   for d in f.decorator_list):
                raise NotRewritten("a decorated test method")
            f.decorator_list = []
            me = args[0].arg if args else "self"
            r = Rewrite(me, consts, members, fn.name)
            body = f.body
            if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant):
                body = body[1:]
            f.body = r.block(body) if body else [ast.Pass()]
            f.name = f.name
            done[f.name] = f
            sources.append((m, f))
            sources.extend(attrs[k] for k in r.put)
            return r.used

        todo = [fn.name]
        while True:
            if not todo and "setUp" in methods and "setUp" not in done and used - members:
                todo.append("setUp")  # (the method reads what only setUp sets)
            if not todo:
                break
            name = todo.pop()
            if name in done:
                continue
            if name in methods:
                m, f = methods[name]
                if name != fn.name and decorators_exclude(f):
                    raise NotRewritten("a helper of test.support")
                more = rewrite(m, f)
                used |= more
                todo += [x for x in more if x in members and x not in done]
            elif name in attrs:
                m, v = attrs[name]
                done[name] = ast.Assign([ast.Name(name, ast.Store())], clone(v), lineno=v.lineno)
                sources.append((m, v))
                todo += [x for x in free_names([v]) if x in body_names and x not in done]
            elif name in others:
                m, o = others[name]
                for x in bound_names(o):
                    done[x] = o
                sources.append((m, o))
                todo += [x for x in free_names([o]) if x in body_names and x not in done]
        own = done[fn.name]
        assert isinstance(own, ast.FunctionDef)
        me = methods[fn.name][1].args.args[0].arg
        tail: list[ast.stmt]
        if len(done) == 1 and me not in {n.id for s in own.body for n in ast.walk(s) if isinstance(n, ast.Name)}:
            own.args.args = own.args.args[1:]
            main: list[ast.stmt] = [own, *ast.parse(f"{fn.name}()\nprint('done')").body]
        else:
            once = list({id(s): s for s in done.values()}.values())
            body = [clone(s) for s in once if not isinstance(s, ast.FunctionDef)]
            body.sort(key=lambda s: getattr(s, "lineno", 0))
            body += [s for s in once if isinstance(s, ast.FunctionDef)]
            c2 = ast.ClassDef(cls.name, [], [], body, [], type_params=[])
            tail = ast.parse(f"_case = {cls.name}()\n" + ("_case.setUp()\n" if "setUp" in done else "")
                             + f"_case.{fn.name}()\nprint('done')").body
            main = [c2, *tail]
        # what the module defines and the program uses, in the module's order
        need: dict[tuple[str, int], tuple[Module, ast.stmt]] = {}
        work = list(sources)
        seen: set[tuple[str, str]] = set()
        while work:
            m, node = work.pop()
            if node not in m.names:
                m.names[node] = free_names([node])
            for name in m.names[node]:
                if (m.name, name) in seen or (name not in m.defs):
                    continue
                seen.add((m.name, name))
                d = m.defs[name]
                if isinstance(d, ast.ClassDef) and mro(m, d)[1]:
                    raise NotRewritten("uses a TestCase class")
                if isinstance(d, (ast.Import, ast.ImportFrom)):
                    top = (d.module or "") if isinstance(d, ast.ImportFrom) else ""
                    if name in SUPPORT_DEFS and top.startswith("test"):
                        for j, x in enumerate(ast.parse(SUPPORT_DEFS[name]).body):
                            need[(m.name, m.order[d] * 1000 + len(need) + j)] = (m, x)
                        continue
                    if top.startswith("test"):
                        raise NotRewritten(f"{top}: {name}")
                    d2 = copy.copy(d)
                    d2.names = [a for a in d.names if (a.asname or a.name).split(".")[0] == name]
                    if isinstance(d, ast.Import) and d2.names[0].name.startswith("test"):
                        raise NotRewritten("test.support")
                    need[(m.name, m.order[d] * 1000 + len(need))] = (m, d2)
                    continue
                for b in m.binds[name]:
                    if isinstance(b, ast.ClassDef) and mro(m, b)[1] or isinstance(b, (ast.Import, ast.ImportFrom)):
                        continue
                    need[(m.name, m.order[b] * 1000)] = (m, b)
                    work.append((m, b))
        names = [m.name for m in {id(m): m for m, _ in need.values()}.values()]
        names.sort(key=lambda x: x == mod.name)
        pre = [need[k][1] for n in names for k in sorted(k for k in need if k[0] == n)]
        u.body = [*clone(pre), *main]
    except NotRewritten as e:
        u.excluded = f"not rewritten: {e}"
    return u


# ---------------------------------------------------------------- doctests, and code that is no Python

# (test.support's: a dict's repr in the order of its keys)
SORTDICT = "def sortdict(d):\n    return '{' + ', '.join(['%r: %r' % p for p in sorted(d.items())]) + '}'\n"


def compiles(text: str) -> bool:
    import warnings
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        try:
            compile(text, "<survey>", "exec", dont_inherit=True)
        except (SyntaxError, ValueError):
            return False
    return True


def example(source: str, want_raises: bool, line: int) -> list[ast.stmt]:
    """A doctest's example as statements: the value of an expression is printed, an exception
    expected is printed by its class and text."""
    body: list[ast.stmt] = ast.parse(source).body
    if len(body) == 1 and isinstance(body[0], ast.Expr):
        e = body[0].value
        if isinstance(e, ast.Call) and ast.unparse(e.func) == "print":
            body = [ast.Expr(e)]
        else:
            body = stmts(f"_v = __e\nif _v is not None:\n    print('VALUE', {line}, repr(_v))", e=e)
    if want_raises:
        body = stmts(f"try:\n    __body\nexcept Exception as _e:\n    print('RAISED', {line}, type(_e).__name__, str(_e))",
                     body=body)
    return body


def doctest_units(mod: Module) -> tuple[list[Unit], list[str]]:
    """A unit for each run of examples between two pieces of text, and the examples no Python takes."""
    out: list[Unit] = []
    invalid: list[str] = []
    texts = [n.value for n in ast.walk(mod.tree) if isinstance(n, ast.Constant) and isinstance(n.value, str) and ">>>" in n.value]
    for text in texts:
        try:
            parts = doctest.DocTestParser().parse(text)
        except ValueError:
            continue
        runs: list[list[doctest.Example]] = [[]]
        for p in parts:
            if isinstance(p, doctest.Example):
                if p.source == "from test import support\n":
                    p.source = SORTDICT
                p.source = p.source.replace("support.sortdict", "sortdict")
                runs[-1].append(p)
            elif p.strip():
                runs.append([])
        before: list[tuple[set[str], list[ast.stmt]]] = []  # (the names an example binds)
        for r in runs:
            main: list[ast.stmt] = []
            for x in r:
                if not compiles(x.source):
                    invalid.append(x.source)
                    continue
                body = example(x.source, x.exc_msg is not None, x.lineno)
                before.append((set(all_names(body)) | {t.value.id for n in body for t in ast.walk(n) if isinstance(t, ast.Attribute)
                                                       and isinstance(t.ctx, ast.Store) and isinstance(t.value, ast.Name)}, body))
                main += body
            if not main:
                continue
            need = free_names(main)  # type: ignore[arg-type]
            pre: list[ast.stmt] = []
            for names, body in reversed(before[:len(before) - sum(compiles(x.source) for x in r)]):
                if names & (need - {"_v", "_e"}):
                    need |= free_names(body)  # type: ignore[arg-type]
                    pre[:0] = body
            u = Unit(mod.name, "doctest", str(len(out) + 1))
            u.body = [*clone(pre), *clone(main), *ast.parse("print('done')").body]
            out.append(u)
    return out, invalid


def invalid_code(mod: Module) -> list[str]:
    """The constant source texts a method of the file expects a SyntaxError of."""
    out: list[str] = []
    for fn in ast.walk(mod.tree):
        if not isinstance(fn, ast.FunctionDef) or not fn.name.startswith("test"):
            continue
        bound: dict[str, str] = {}

        def text_of(e: ast.expr) -> str | None:
            if isinstance(e, ast.Name):
                return bound.get(e.id)
            if isinstance(e, ast.Call) and ast.unparse(e.func) in ("dedent", "textwrap.dedent") and e.args:
                t = text_of(e.args[0])
                import textwrap
                return None if t is None else textwrap.dedent(t)
            return e.value if isinstance(e, ast.Constant) and isinstance(e.value, str) else None
        for n in ast.walk(fn):
            if isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name):
                t = text_of(n.value)
                if t is not None:
                    bound[n.targets[0].id] = t
        for n in ast.walk(fn):
            if isinstance(n, ast.Call):
                for a in n.args[:3]:
                    t = text_of(a)
                    if t is not None and ast.unparse(n.func).split(".")[-1] in (
                            "_check_error", "check_syntax_error", "exec", "eval", "compile", "assertRaises", "assertRaisesSyntaxError",
                            "assertRaisesRegex", "check", "checkraises", "assertAllRaise") and not compiles(t):
                        out.append(t)
    return out


def text_units(mod: Module) -> list[Unit]:
    out, bad = doctest_units(mod)
    bad += invalid_code(mod)
    for i, t in enumerate(dict.fromkeys(bad), 1):
        u = Unit(mod.name, "invalid", str(i))
        u.invalid = t
        out.append(u)
    return out


def units(only: list[str]) -> list[Unit]:
    with ThreadPoolExecutor(8) as ex:
        list(ex.map(fetch, SUPPORT + MODULES))
    for n in SUPPORT + MODULES:
        m = Module(n)
        MODS[m.name] = m
    out = []
    for n in MODULES:
        mod = MODS[fetch(n).stem]
        out += [u for u in text_units(mod) if not only or any(u.id == o or u.id.startswith(o + ".") for o in only)]
        for cls in mod.classes.values():
            order, is_test = mro(mod, cls)
            if not is_test:
                continue
            seen: set[str] = set()
            for m, c in order:
                for s in c.body:
                    if isinstance(s, ast.FunctionDef) and s.name.startswith("test") and s.name not in seen:
                        seen.add(s.name)
                        x = f"{mod.name}.{cls.name}.{s.name}"
                        if only and not any(x == o or x.startswith(o + ".") for o in only):
                            continue
                        out.append(make_unit(mod, cls, order, m, s))
    return out


# ---------------------------------------------------------------- running

SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
SHVM = ROOT / "build" / "vm" / "shvm"
Result = tuple[object, str, str]  # exit status, stdout, stderr


def run(cmd: list[str], cwd: Path, timeout: int = 10) -> Result:
    env = dict(os.environ, PYTHONHASHSEED="0", SNAKEHEAD_HASH_SEED="0", PYTHONPATH=str(ROOT / "cpython-compat"))
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    # (a dropped statement may leave a loop that never ends and takes memory: the program is
    # stopped past MAX_RSS, where the system tells it)
    with open(cwd / "stdout", "w+b") as out, open(cwd / "stderr", "w+b") as err:
        p = subprocess.Popen(cmd, stdout=out, stderr=err, cwd=cwd, env=env, stdin=subprocess.DEVNULL)
        end, stopped = time.time() + timeout, ""
        while True:
            try:
                p.wait(0.2)
                break
            except subprocess.TimeoutExpired:
                stopped = "timed out" if time.time() > end else "used too much memory" if resident(p.pid) > MAX_RSS else ""
                if stopped:
                    p.kill()
                    p.wait()
                    break
        if stopped:
            return "timeout", "", stopped
        out.seek(0)
        err.seek(0)
        return p.returncode, out.read(200000).decode("utf-8", "replace"), err.read()[-6000:].decode("utf-8", "replace")


MAX_RSS = 1500 * 2**20


def resident(pid: int) -> int:
    """The memory a process holds, in bytes (0 where /proc does not say)."""
    try:
        return int(Path(f"/proc/{pid}/statm").read_text().split()[1]) * os.sysconf("SC_PAGE_SIZE")
    except (OSError, ValueError, IndexError):
        return 0


class Engine:
    def __init__(self, name: str):
        self.name = name
        h = hashlib.sha256(b"2" + name.encode())
        if name == "vm":
            files = [SNAKEHEAD, SHVM]
        elif name == "cpp":
            files = [SNAKEHEAD, *sorted((ROOT / "runtime" / "src").rglob("*.cpp")),
                     *sorted((ROOT / "runtime" / "include").rglob("*.hpp")), *sorted((ROOT / "stdlib").glob("*.py"))]
        else:
            files = [Path(sys.executable)]
        for f in files:
            h.update(f.read_bytes())
        self.key = h.hexdigest()

    def run(self, text: str, worker: Path) -> Result:
        key = hashlib.sha256((self.key + text).encode()).hexdigest()
        hit = WORK / "cache" / key[:2] / key
        if hit.exists():
            return tuple(json.loads(hit.read_text()))  # type: ignore[return-value]
        src = worker / "survey_case.py"
        src.write_text(text, encoding="utf-8")
        if self.name == "vm":
            image = worker / "survey_case.shbc"
            r = run([str(SNAKEHEAD), "build", "--vm", src.name, "-o", str(image)], worker)
            r = ("compile", "", r[2]) if r[0] != 0 else run([str(SHVM), str(image)], worker)
        elif self.name == "cpp":
            r = run([str(SNAKEHEAD), "build", src.name, "--build-dir", "cpp", "-j", "1"], worker, 180)
            if r[0] != 0:
                r = ("compile", "", r[2])
            else:
                exe = next(p for p in (worker / "cpp").rglob("survey_case*") if p.is_file()
                           and os.access(p, os.X_OK) and p.suffix in ("", ".exe"))
                r = run([str(exe)], worker)
        else:
            r = run([sys.executable, src.name], worker)
        hit.parent.mkdir(parents=True, exist_ok=True)
        tmp = hit.with_suffix(f".{os.getpid()}.{worker.name}")
        tmp.write_text(json.dumps(r))
        tmp.replace(hit)
        return r


def error_line(r: Result) -> tuple[int, str]:
    """The line of the program an error is at, and the reason."""
    status, _, err = r
    if status == "compile":
        m = re.search(r"survey_case\.py:(\d+):\d+: error: (.*)", err)
        if m:
            return int(m[1]), m[2]
        m = re.search(r"(?:error|Error|exception)[: ](.*)", err)
        return 0, "build: " + (m[1] if m else err.strip()[-200:])
    if status == "timeout":
        return 0, err
    lines = [l for l in err.splitlines() if l.strip()]
    nums = re.findall(r'File ".*?survey_case\.py", line (\d+)', err)
    last = next((l for l in reversed(lines) if re.match(r"[\w.]+(Error|Exception|Interrupt|Exit|Iteration|Warning|Group)\b", l)),
                lines[-1] if lines else "")
    return (int(nums[-1]) if nums else 0), last


def drop_at(body: list[ast.stmt], text: str, line: int) -> list[ast.stmt] | None:
    """The program without the innermost statement at [line] of [text] (its unparsed form); None
    where there is none to drop."""
    tree = ast.parse(text)
    best: list[tuple[ast.AST, str, int]] = []

    def walk(node: ast.AST) -> None:
        for field in ("body", "orelse", "finalbody", "handlers"):
            for i, s in enumerate(getattr(node, field, None) or []):
                if isinstance(s, ast.AST) and s.lineno <= line <= (s.end_lineno or s.lineno):  # type: ignore[attr-defined]
                    if isinstance(s, ast.stmt):
                        best.append((node, field, i))
                    walk(s)
    walk(tree)
    # (the check that prints a failure goes with its statement: a try made of an assertRaises
    # goes whole)
    while len(best) > 1 and isinstance(best[-1][0], (ast.Try, ast.ExceptHandler)):
        best.pop()
    if not best:
        return None
    node, field, i = best[-1]
    s = getattr(node, field)[i]
    if isinstance(node, ast.Module) and (ast.unparse(s) == "print('done')" or ast.unparse(s).startswith("_case")):
        return None
    if isinstance(s, (ast.FunctionDef, ast.ClassDef)) and (s.name.startswith("test") or "_case =" in text and f"_case = {s.name}()" in text):
        return None
    del getattr(node, field)[i]
    if field == "body" and not node.body:  # type: ignore[attr-defined]
        node.body.append(ast.Pass())  # type: ignore[attr-defined]
    return tree.body


def hoist(body: list[ast.stmt], line: int) -> list[ast.stmt] | None:
    """The program with the class at [line] of its text moved from its function to the module, where
    it reads nothing of the function's (else None): a nested class is one reason, and what the
    method does with the class is worth running."""
    tree = ast.parse(ast.unparse(ast.fix_missing_locations(ast.Module(body, []))))
    line -= 1  # (the text's first line is the dynamic marker)
    for i, top in enumerate(tree.body):
        if not top.lineno <= line <= (top.end_lineno or 0):
            continue
        for parent in ast.walk(top):
            for field in ("body", "orelse", "finalbody"):
                xs = getattr(parent, field, None)
                for k, c in enumerate(xs if isinstance(xs, list) else []):
                    if not isinstance(c, ast.ClassDef) or c.lineno - len(c.decorator_list) > line or c.lineno < line \
                            or parent is tree:
                        continue
                    others = all_names([x for j, x in enumerate(tree.body) if j != i])
                    del xs[k]
                    inner = set(all_names([top])) | {a.arg for n in ast.walk(top) if isinstance(n, ast.arguments)
                                               for a in [*n.args, *n.kwonlyargs, *n.posonlyargs]}
                    own: set[str] = {a.arg for n in ast.walk(c) if isinstance(n, ast.arguments)
                           for a in [*n.args, *n.kwonlyargs, *n.posonlyargs]} | set(all_names([c]))
                    if c.name in others or c.name in inner or (free_names([c]) - own) & inner:
                        return None
                    if not xs:
                        xs.append(ast.Pass())
                    tree.body.insert(i, c)
                    return tree.body
    return None


def all_names(body: list[ast.stmt]) -> collections.Counter[str]:
    """The names the program's statements bind (x.name = too), and how many times each."""
    out: collections.Counter[str] = collections.Counter()
    for root in body:
        for n in ast.walk(root):
            if isinstance(n, (ast.FunctionDef, ast.ClassDef)):
                out[n.name] += 1
            elif isinstance(n, ast.Name) and isinstance(n.ctx, ast.Store):
                out[n.id] += 1
            elif isinstance(n, ast.Attribute) and isinstance(n.ctx, ast.Store):
                out[n.attr] += 1
            elif isinstance(n, ast.alias):
                out[(n.asname or n.name).split(".")[0]] += 1
    return out


def left(body: list[ast.stmt]) -> int:
    """The statements that check something."""
    t = ast.unparse(ast.Module(body, []))
    return len(re.findall(r"print\('(CHECK|TEXT|RAISED|VALUE)", t))


def survey(u: Unit, engines: list[Engine], cpython: Engine, worker: Path) -> dict[str, object]:
    out: dict[str, object] = {"id": u.id, "module": u.module}
    if u.excluded:
        return {**out, "status": "excluded", "why": u.excluded}
    if re.search("[\ud800-\udfff]", u.text(True)):
        return {**out, "status": "excluded", "why": "its program is no UTF-8 text: a lone surrogate"}
    if u.invalid:
        for e in engines:
            r = e.run(u.text(True), worker)
            ok = r[0] == "compile"
            out[e.name] = {"status": "same" if ok else "differs", "mode": "dynamic", "typed": "", "kept": 1,
                           "reasons": [] if ok else [{"kind": "result", "line": 0, "why": "accepted: CPython raises SyntaxError",
                                                      "src": u.invalid[:200]}]}
        return out
    whole = u.text(False)
    py = cpython.run(whole, worker)
    if py[0] != 0 or "CHECK" in py[1]:
        return {**out, "status": "excluded", "why": "fails in CPython once rewritten: " + error_line(py)[1][:160]}
    total = left(u.body)
    out["checks"] = total
    for e in engines:
        reasons: list[dict[str, object]] = []
        dynamic, body, status = False, u.body, ""
        dropped: set[str] = set()  # the names whose definition was dropped: errors about them are not reasons
        r = e.run(u.text(False), worker)
        typed_ok = r[0] == 0 and same(r, py)
        if not typed_ok:
            typed_reason = error_line(r)[1] if r[0] == "compile" else ""
            typed_result = r
            dynamic = True
            if typed_reason == "" and not (r[0] == "compile"):
                # it types and gives another result: that is the finding, dynamic or not
                reasons.append({"kind": "typed", **difference(typed_result, py)})
            for _ in range(MAX_DROPS + 1):
                text = u.text(True, body)
                r = e.run(text, worker)
                want = py if body is u.body or r[0] == "compile" else cpython.run(text, worker)
                if want[0] != 0:
                    status = "stopped"  # (what was dropped is needed by the rest)
                    break
                if r[0] == 0 or (r[0] != "compile" and r[0] == want[0]):
                    if not same(r, want):
                        d = difference(r, want)
                        reasons.append({"kind": "result", **d})
                        status = "differs"
                    break
                line, why = error_line(r)
                if r[0] == "timeout":
                    if want[0] == 0:   # (CPython ends)
                        reasons.append({"kind": "result", "why": why, "line": 0, "all": [[why, ""]]})
                    status = "stopped"
                    break
                gone = re.match(r"(?:.* has no (?:method|name|attribute)|module|unknown (?:name|function|base class|decorator|type|exception class|class)|.* is not a variable of this module|local variable|"
                                r"NameError: name) '?(\w+)", why)
                reasons.append({"kind": "cascade" if gone and gone[1] in dropped else
                                "compile" if r[0] == "compile" else "run", "line": line, "why": why,
                                "src": text.splitlines()[line - 1].strip()[:200] if line else ""})
                nb = hoist(body, line) if why.startswith("nested classes") else None
                if nb is None and line:
                    nb = drop_at(body, text, line)
                if nb is None:
                    status = "stopped"
                    break
                dropped |= set(all_names(body) - all_names(nb))
                body = nb
            else:
                status = "stopped"
        first = next((x for x in reasons if x["kind"] == "typed"), None)
        if first is not None and any(x["kind"] == "result" for x in reasons):
            reasons.remove(first)  # (the dynamic module gives another result too)
        kept = left(body)
        wrong = [x for x in reasons if x["kind"] in ("result", "typed")]
        if not reasons:
            status = "same"
        elif status == "stopped" or (total and not kept):
            status = "rejected"
        elif wrong or status == "differs":
            status = "differs"
        else:
            status = "part"
        out[e.name] = {"status": status, "mode": "dynamic" if dynamic else "typed", "reasons": reasons,
                       "typed": "" if typed_ok else typed_reason, "kept": kept}
    return out


def same(a: Result, b: Result) -> bool:
    return a[0] == b[0] and a[1] == b[1]


def difference(got: Result, want: Result) -> dict[str, object]:
    g, w = got[1].splitlines(), want[1].splitlines()
    i = next((i for i, (x, y) in enumerate(zip(g, w)) if x != y), min(len(g), len(w)))
    x, y = (g[i] if i < len(g) else "<end>"), (w[i] if i < len(w) else "<end>")
    m = re.match(r"(?:CHECK|RAISED|TEXT) (\d+)", x) or re.match(r"(?:CHECK|RAISED|TEXT) (\d+)", y)
    why = f"got {x[:160]!r}, CPython {y[:160]!r}"
    if got[0] != want[0]:
        why += f" (exit {got[0]}: {error_line(got)[1][:160]})"
    text_only = [l for l in g if not l.startswith("RAISED")] == [l for l in w if not l.startswith("RAISED")] and \
        [l.split()[:3] for l in g] == [l.split()[:3] for l in w]
    return {"line": int(m[1]) if m else 0, "why": why, "text_only": text_only, "all": diffs(g, w)}


def diffs(g: list[str], w: list[str]) -> list[list[str]]:
    import difflib
    out = []
    for tag, a, b, c, d in difflib.SequenceMatcher(None, g, w, autojunk=False).get_opcodes():
        if tag != "equal":
            for k in range(max(b - a, d - c)):
                out.append([g[a + k][:200] if a + k < b else "", w[c + k][:200] if c + k < d else ""])
    return out[:12]


# ---------------------------------------------------------------- reasons

# (kind, what the document calls it, the messages): the first that matches counts. "a" a wrong result,
# "b" not supported, "c" decided by SPEC.md (the section is in the label). A label ending in * is
# work of its own that has started.
CODECS = "codecs beyond utf-8, ascii and latin-1"
REASONS: list[tuple[str, str, str]] = [
    ("b", CODECS, r"unknown encoding|with an encoding takes a str"),
    ("c", "`exec`, `eval`, `compile` of source at run time (3.4, out)", r"^(exec|eval|compile)\(\) is not supported"),
    ("c", "multiple inheritance (3.4, out)", r"multiple inheritance"),
    ("c", "metaclasses and class keywords (3.4, out)", r"metaclass|unknown base class type"),
    ("c", "`**kwargs` (3.4, out)", r"^\*\*\w+ is not supported|\*\* arguments are not"),
    ("c", "`__del__`, `weakref` (5.2 A6)", r"__del__|weakref"),
    ("c", "frames, code objects, `__dict__`, `__annotations__`, `locals()`, `globals()`, `dir()` (8.1 item 5; 3.2; 3.6)",
     r"__dict__|__annotations__|__code__|__globals__|__closure__|tb_frame|_getframe|settrace|recursionlimit|^(locals|globals|vars|dir)\(\)|gi_frame|gi_code|setattr of a name"),
    ("c", "a module Snakehead does not have: files, `pickle`, `inspect`, `re`, `struct`, `decimal`, ... (3.4)",
     r"^import of |^import (?!enum)[\w.]+: only|^import [\w.]+: there is no such module|no module [\w.]+ beside|\(a host API needs its stub|open\(\) is not supported|unknown name (pickle|copy|warnings|io|os|gc|inspect|types|re|struct)\b"),
    ("c", "a CPython `SyntaxWarning`, an error here (7.1)", r"SyntaxWarning"),
    ("c", "`except*`, `ExceptionGroup`, `ExitStack` (3.4, later)", r"ExceptionGroup|except\*|ExitStack"),
    ("b", "type objects as values beyond `__name__` and the like: `issubclass` of one held in a variable, `Enum` as a value (3.6, in steps)",
     r"a type object's|is used as a value: only|issubclass\(\) takes classes|is a typing name"),
    ("b", "`is` between two values that may be ints or strs", r"^`is` "),
    ("b", "a `__eq__` that raises, a comparison with `None` (8.1 item 28)", r"__eq__ may not raise|compar\w+ .*with None|comparing .*None"),
    ("b", "nested classes", r"nested classes"),
    ("b", "`@staticmethod`, `@classmethod`, `@property` setters, method and function decorators*", r"decorator|decorated|staticmethod|classmethod|setter"),
    ("b", "statements and constants in a class body*", r"class body would run|class-level fields|a field default must"),
    ("b", "Enum: members made at run time, `Enum(...)` calls, `auto()` there, mixins, `__new__`, `_generate_next_value_`",
     r"\bEnum\b|(Enum|Flag|auto) is not callable|import enum|from enum import|an Enum|IntFlag|StrEnum"),
    ("b", "starred unpacking, `*` in displays and calls*", r"starred|\* unpacking|\*args"),
    ("b", "deriving from built-in types (`int`, `str`, `list`, `dict`, `set`, ...) and `object`", r"unknown base class|deriving from|base class"),
    ("b", "built-in types and functions as values (`dict`, `set.add`, `operator.add`)", r"^unknown name (bytes|bytearray|object|complex|slice|frozenset|memoryview|type)\b|as a value|needs a function type here|Callable\[.*has no (method|attribute)|takes no keyword arguments$"),
    ("b", "bytes, bytearray, tuples, function lists and typed containers in an `Any`", r"where Any is expected|bytes(array)?\(\) of a list\[Any\]|takes a str here, not Any|where bytes"),
    ("b", "`functools`: partial, reduce, lru_cache, singledispatch, cmp_to_key, ...", r"module functools|functools\."),
    ("b", "`statistics`: names beyond fmean, mode, median and median_low/high", r"module statistics|statistics\."),
    ("b", "`textwrap`, `string`, `operator`, `contextlib`, `itertools`, `heapq`, `bisect`, `math`: names not built", r"^module \w+( \(\w+\))? has no name|from \w+ import \w+ is not supported"),
    ("b", "`random`, `sys`: names not built", r"^(random|sys)\.\w+(\(\))? is not supported|module sys can only|sys\."),
    ("b", "`:=`", r"assignment expressions"),
    ("b", "`complex`", r"complex|unsupported literal"),
    ("b", "`slice()`, `memoryview()`, `object()`, `id()`, `type()` of an `Any`, other built-ins", r"^(slice|memoryview|object|super|input|ascii|format|callable)\(\)|before type\(\) of it|passing it to|takes? \d+ argument|\w+\(\) (takes|needs)|^\w+\(\) is not supported"),
    ("b", "`del x`, `del o.a`", r"^del is supported"),
    ("b", "a slice given to a class's `__getitem__`, an untyped list as an `Iterable` of a library function",
     r"object is not subscriptable|expected this type, got list"),
    ("b", "patterns on an `Any`: sequence and mapping patterns, `C(x)` of a plain class", r"pattern|__match_args__"),
    ("b", "generators and `async` in methods and lambdas, a bare `yield`, generator expressions as values", r"generator|async|bare yield|this yield"),
    ("b", "a call without a result used as a value", r"returns nothing must be a statement"),
    ("b", "`isinstance` with other types than the built-in ones*", r"^isinstance\(\)"),
    ("b", "an `Any` where a typed value is needed (narrow it), `in` and unpacking by type", r"must be narrowed|expected .*, got Any|iterating a|`in` on|cannot be stored|range\(\) takes|takes ints|expected \S+, got|items have no one type|None in a tuple|is not a context manager"),
    ("b", "attributes of exceptions in dynamic code: `__context__`, `__cause__`, `args`, `name`, `add_note`", r"(Exception|Error|Interrupt|Exit|Iteration|Group)' object has no attribute|(an attribute|a method|hasattr\(\)|getattr\(\)) of a '\w*(Exception|Error)'"),
    ("b", "dunder methods of built-in values called by name (`x.__getitem__(0)`)", r"has no attribute '__\w+__'|'__\w+__' of a"),
    ("b", "methods of built-in values: `str.format`, `str.encode`, `int.bit_count`, ...", r"^(int|float|str|bool|bytes|bytearray|list|dict|set|tuple|range|type|None)\b\S* has no method|is not supported in dynamic code yet|object has no attribute|has no attribute|\.\w+\(\) with \d+ argument|\.\w+\(\) is not supported"),
    ("b", "ranges, counts and sizes past 64 bits", r"too large to convert|cannot fit 'int'|range object index"),
    ("b", "what the VM runs and the C++ path does not yet", r"does not (run on|compile to) (the )?C\+\+"),
    ("b", "`_` in a format's fraction (3.14)", r"Format specifier missing precision|Invalid format specifier"),
    ("b", "a function's shape: defaults that are no constants, nested `def` with cells, keyword calls of values", r"default|closure|nonlocal|lambda with|keyword|missing argument|too many arguments|got an unexpected|positional argument"),
    ("b", "statements and annotations outside the subset", r"invalid syntax|unsupported|a declaration needs|global |assert message|non-ASCII|from .* import|statement|raise needs"),
    ("b", "what the checker asks as mypy does: a result on every path, type arguments, an exception's class",
     r"can reach its end|type arguments|needs a type|needs its result|except needs|used before it is assigned|final class"),
    ("b", "other rejections", r"not supported|supported on|only|must|cannot|never|unknown|no overload|has no method|would|takes|overrides|may be None|"
     r"used before|without an encoding|format spec|not callable|does not|must|expected|needs"),
]


# An error at run time that says itself that Snakehead has not built what was asked. Any other one,
# where CPython goes on or raises another, is a wrong result, whatever words are in its text.
NOT_BUILT = re.compile(r"is not supported in dynamic code|not supported by Snakehead|does not run on the C\+\+ path|, which Snakehead passes")


def classify(x: dict[str, object]) -> tuple[str, str]:
    why = str(x["why"])
    if x["kind"] in ("result", "typed"):
        if NOT_BUILT.search(why):
            return "b", "a TypeError that says what is not built, where the test expects another"
        return "a", ("another text of an error" if x.get("text_only") else "another result")
    for kind, label, pattern in REASONS:
        if re.search(pattern, why):
            if x["kind"] == "run" and kind == "b" and not NOT_BUILT.search(why):
                return "a", f"an error where CPython goes on: {label}"
            return kind, label
    return ("a", "an error where CPython goes on") if x["kind"] == "run" else ("b", "unclassified")


def tables(results: list[dict[str, object]], engines: list[str]) -> str:
    """The document's tables: for each reason the methods it stops or changes, on each engine."""
    counts: dict[tuple[str, str], dict[str, set[str]]] = collections.defaultdict(lambda: collections.defaultdict(set))
    for r in results:
        for e in engines:
            for x in r.get(e, {}).get("reasons", []):  # type: ignore[attr-defined]
                if x["kind"] != "cascade":
                    counts[classify(x)][e].add(str(r["id"]))
    out = []
    for kind, title in (("a", "(a) Wrong results"), ("b", "(b) Not supported"), ("c", "(c) Decided")):
        rows = sorted((k for k in counts if k[0] == kind), key=lambda k: -max(len(v) for v in counts[k].values()))
        out.append(f"### {title}\n\n| Reason | " + " | ".join(f"methods ({e})" for e in engines) + " | for example |\n|---|" + "---:|" * len(engines) + "---|")
        for k in rows:
            some = sorted(set().union(*counts[k].values()))
            out.append(f"| {k[1]} | " + " | ".join(str(len(counts[k][e])) for e in engines) + f" | `{some[len(some) // 2]}` |")
        out.append("")
    per: dict[str, dict[str, collections.Counter[str]]] = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    for r in results:
        for e in engines:
            per[str(r["module"])][e][r[e]["status"] if e in r else "excluded"] += 1  # type: ignore[index]
    out.append("| File | methods | excluded | " + " | ".join(f"{e}: same | part | differs | rejected" for e in engines) + " |\n|---|---:|---:|" + "---:|" * 4 * len(engines))
    for m, c in per.items():
        n = sum(c[engines[0]].values())
        out.append(f"| {m} | {n} | {c[engines[0]]['excluded']} | " + " | ".join(
            " | ".join(str(c[e][k]) for k in ("same", "part", "differs", "rejected")) for e in engines) + " |")
    return "\n".join(out)


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--engine", default="vm,cpp")
    ap.add_argument("--only", default="", help="modules, classes or methods, by the start of their dotted name")
    ap.add_argument("--shard", default="1/1")
    ap.add_argument("--json", type=Path, default=WORK / "results.json")
    ap.add_argument("--markdown", action="store_true", help="print the tables of the results --json names, and stop")
    ap.add_argument("--list", default="", help="print the reasons whose label or text matches this, of the results --json names")
    ap.add_argument("--show", help="print the program of one method and stop")
    args = ap.parse_args()
    require_oracle("tests/cpython_survey.py")
    if args.markdown or args.list:
        results = json.loads(args.json.read_text())
        if args.markdown:
            print(tables(results, args.engine.split(",")))
        for r in results if args.list else []:
            for e in args.engine.split(","):
                for x in r.get(e, {}).get("reasons", []):
                    kind, label = classify(x)
                    if x["kind"] != "cascade" and re.search(args.list, f"({kind}) {label} {x['why']}"):
                        print(f"{e} {r['id']}:{x['line']} ({kind}) {x['why']}" + (f"   <- {x['src']}" if x.get("src") else ""))
        return 0
    only = [args.show] if args.show else [x for x in args.only.split(",") if x]
    todo = units(only)
    if args.show:
        for u in todo:
            if u.id == args.show:
                print(u.excluded or u.text(True))
        return 0
    i, n = map(int, args.shard.split("/"))
    todo = todo[i - 1::n]
    built = SNAKEHEAD.stat().st_mtime
    if any(f.stat().st_mtime > built for f in (ROOT / "compiler").rglob("*.ml")):
        raise SystemExit(f"{SNAKEHEAD} is older than the compiler's sources: run dune build first")
    # (only what changed is compiled)
    subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], check=True, stdout=subprocess.DEVNULL)
    engines = [Engine(x) for x in args.engine.split(",")]
    cpython = Engine("cpython")
    import queue
    workers: queue.Queue[Path] = queue.Queue()
    for k in range(args.j):
        w = WORK / "work" / f"{i}-{k}"
        w.mkdir(parents=True, exist_ok=True)
        workers.put(w)

    def one(u: Unit) -> dict[str, object]:
        w = workers.get()
        try:
            return survey(u, engines, cpython, w)
        finally:
            workers.put(w)

    t0 = time.time()
    with ThreadPoolExecutor(args.j) as ex:
        results = list(ex.map(one, todo))
    args.json.write_text(json.dumps(results, indent=0))
    print(f"{len(todo)} methods in {time.time() - t0:.0f} s -> {args.json}")
    for e in engines:
        print(e.name, dict(collections.Counter(
            r[e.name]["status"] if e.name in r else "excluded" for r in results)))  # type: ignore[index]
    return 0


if __name__ == "__main__":
    sys.exit(main())
