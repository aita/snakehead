# SPDX-License-Identifier: MIT
"""snakehead.plugin: checks of a project's own, written in Python (docs/design/plugins.md).

    from snakehead import plugin

    @plugin.check(tag="game.float-equal")
    def float_equal(module: plugin.Module, report: plugin.Report) -> None:
        for e in module.walk(plugin.Compare):
            if e.op == "==" and e.left.type == "float":
                report(e, "compare floats with math.isclose()")

The project file names the file: build(checks=["tools/rules.py"]). The compiler runs its checks on each module of the
program's own once the program is checked, in a process beside itself: under CPython, or on Snakehead's register VM.

The tree is the module as it is written. Its classes and their attributes have the names of CPython's ast, but for what
their comments say here; a place is a line from 1 and a column from 0, in bytes of UTF-8, as there.

The VM compiles this file too, so it keeps to what Snakehead has (tests/plugins_test.py runs both).
"""
from __future__ import annotations

import json
import sys
from collections.abc import Callable, Iterator
from typing import Any, TypeVar

N = TypeVar("N", bound="Node")

VERSION = 1  # of the tree and of what the compiler and this file write each other


class Place:
    """Where something is in a module; line 0 is the module as a whole."""

    def __init__(self, line: int, column: int = 0, end_line: int = 0, end_column: int = 0) -> None:
        self.line: int = line
        self.column: int = column
        self.end_line: int = end_line if end_line > 0 else line
        self.end_column: int = end_column if end_line > 0 else column


class _Reader:
    """A node as the compiler wrote it. A node's parts are named by their numbers, and stand before it."""

    def __init__(self, value: dict[str, Any], made: list[Node]) -> None:
        self.value: dict[str, Any] = value
        self.made: list[Node] = made
        self.parts: list[Node] = []

    def text(self, key: str) -> str:
        return str(self.value[key])

    def maybe_text(self, key: str) -> str | None:
        found = self.value[key]
        return None if found is None else str(found)

    def number(self, key: str) -> int:
        return int(self.value[key])

    def flag(self, key: str) -> bool:
        return bool(self.value[key])

    def texts(self, key: str) -> list[str]:
        return [str(x) for x in self.value[key]]

    def node(self, number: Any) -> Any:
        found = self.made[int(number)]
        self.parts.append(found)
        return found

    def one(self, key: str) -> Any:
        return self.node(self.value[key])

    def maybe(self, key: str) -> Any:
        found = self.value[key]
        return None if found is None else self.node(found)

    def several(self, key: str, kind: type[N]) -> list[N]:
        found: list[N] = []
        for x in self.value[key]:
            n = self.node(x)
            if isinstance(n, kind):
                found.append(n)
        return found

    def keys(self) -> list[Expression | None]:
        found: list[Expression | None] = []
        for x in self.value["keys"]:
            found.append(None if x is None else self.node(x))
        return found


class Node(Place):
    """A part of the program's text. `parent` is None at the module's top."""

    def __init__(self, r: _Reader) -> None:
        at = r.value["at"]
        super().__init__(int(at[0]), int(at[1]), int(at[2]), int(at[3]))
        self.parent: Node | None = None
        self._parts: list[Node] = r.parts

    def children(self) -> list[Node]:
        """The nodes directly inside this one, in the order of its attributes."""
        return list(self._parts)

    def walk(self, kind: type[N]) -> Iterator[N]:
        """This node and those inside it that are of the class `kind`, a node before its parts."""
        for n in _inside([self]):
            if isinstance(n, kind):
                yield n


def _inside(roots: list[Node]) -> list[Node]:
    found: list[Node] = []
    todo: list[Node] = roots[::-1]
    while todo:
        n = todo.pop()
        found.append(n)
        todo.extend(n._parts[::-1])
    return found


class Module(Place):
    """A module of the program. `name` is as an import has it, "__main__" for the program's first; `path` its file."""

    def __init__(self, name: str, path: str, source: str, body: list[Statement]) -> None:
        super().__init__(0)
        self.name: str = name
        self.path: str = path
        self.source: str = source
        self.body: list[Statement] = body

    def walk(self, kind: type[N]) -> Iterator[N]:
        """The nodes of the class `kind`, or of one below it, a node before its parts."""
        roots: list[Node] = []
        for s in self.body:
            roots.append(s)
        for n in _inside(roots):
            if isinstance(n, kind):
                yield n


# -- expressions ---------------------------------------------------------------------


class Expression(Node):
    """`type`: the type that was found, as the compiler's messages write it ("int", "list[str]", "Player | None"), a
    narrowed name's as it is there. Where a function is compiled for several types, all of them with " | " between.
    None: the compiler gives it none, as the code is not reached, or it is no value by itself (a function called by its
    name, a target that is assigned)."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.type: str | None = r.maybe_text("type")


class BoolOp(Expression):
    """`op`: "and" or "or"."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.op: str = r.text("op")
        self.values: list[Expression] = r.several("values", Expression)


class NamedExpr(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.target: Expression = r.one("target")
        self.value: Expression = r.one("value")


class BinOp(Expression):
    """`op`: as it is written, "+" or "//"."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.left: Expression = r.one("left")
        self.op: str = r.text("op")
        self.right: Expression = r.one("right")


class UnaryOp(Expression):
    """`op`: "-", "+", "~" or "not"."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.op: str = r.text("op")
        self.operand: Expression = r.one("operand")


class Lambda(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.parameters: list[Parameter] = r.several("parameters", Parameter)
        self.body: Expression = r.one("body")


class IfExp(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.test: Expression = r.one("test")
        self.body: Expression = r.one("body")
        self.orelse: Expression = r.one("orelse")


class Dict(Expression):
    """A key is None where a dict is spread out (`**d`)."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.keys: list[Expression | None] = r.keys()
        self.values: list[Expression] = r.several("values", Expression)


class Set(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elts: list[Expression] = r.several("elts", Expression)


class List(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elts: list[Expression] = r.several("elts", Expression)


class Tuple(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elts: list[Expression] = r.several("elts", Expression)


class Comprehension(Node):
    """A `for target in iter if ...` of a comprehension."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.target: Expression = r.one("target")
        self.iter: Expression = r.one("iter")
        self.ifs: list[Expression] = r.several("ifs", Expression)


class ListComp(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elt: Expression = r.one("elt")
        self.generators: list[Comprehension] = r.several("generators", Comprehension)


class SetComp(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elt: Expression = r.one("elt")
        self.generators: list[Comprehension] = r.several("generators", Comprehension)


class GeneratorExp(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.elt: Expression = r.one("elt")
        self.generators: list[Comprehension] = r.several("generators", Comprehension)


class DictComp(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.key: Expression = r.one("key")
        self.value: Expression = r.one("value")
        self.generators: list[Comprehension] = r.several("generators", Comprehension)


class Yield(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression | None = r.maybe("value")


class YieldFrom(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")


class Await(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")


class Compare(Expression):
    """One comparison: `op` is "==", "!=", "<", "<=", ">", ">=", "is", "is not", "in" or "not in". `a < b < c` is a Chain."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.left: Expression = r.one("left")
        self.op: str = r.text("op")
        self.right: Expression = r.one("right")


class Chain(Expression):
    """`a < b < c`: the operands, and the operators between them."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.operands: list[Expression] = r.several("operands", Expression)
        self.ops: list[str] = r.texts("ops")


class Keyword(Node):
    """`arg` is None where a dict is spread out (`**d`)."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.arg: str | None = r.maybe_text("arg")
        self.value: Expression = r.one("value")


class Call(Expression):
    """`callee`: what is called, where the compiler knows it, by its full name whatever the import calls it: "shop.Cart.add"
    (the class that defines the method), "shop.Cart" (an object made), "json.loads", "len"; None where it does not."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.func: Expression = r.one("func")
        self.args: list[Expression] = r.several("args", Expression)
        self.keywords: list[Keyword] = r.several("keywords", Keyword)
        self.callee: str | None = r.maybe_text("callee")


class JoinedStr(Expression):
    """An f-string: Constants and FormattedValues."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.values: list[Expression] = r.several("values", Expression)


class FormattedValue(Expression):
    """`conversion`: "s", "r", "a" or ""."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")
        self.conversion: str = r.text("conversion")
        self.format_spec: Expression | None = r.maybe("format_spec")


class Constant(Expression):
    """`kind`: "int", "float", "complex", "str", "bytes", "bool", "None" or "...", with `value` the value: of a complex one
    its imaginary part, of `...` None."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.kind: str = r.text("kind")
        self.value: Any = _constant(self.kind, r.value["value"])


def _constant(kind: str, value: Any) -> Any:
    if kind == "int":
        return int(str(value), 0)
    if kind == "float" or kind == "complex":
        return float(str(value))
    if kind == "bytes":
        return bytes.fromhex(str(value))
    if isinstance(value, dict):  # (a str with a lone surrogate, which is no UTF-8)
        return bytes.fromhex(str(value["hex"])).decode("utf-8", "surrogatepass")
    return value


class Attribute(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")
        self.attr: str = r.text("attr")


class Subscript(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")
        self.slice: Expression = r.one("slice")


class Slice(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.lower: Expression | None = r.maybe("lower")
        self.upper: Expression | None = r.maybe("upper")
        self.step: Expression | None = r.maybe("step")


class Starred(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")


class Name(Expression):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.id: str = r.text("id")


# -- statements ----------------------------------------------------------------------


class Statement(Node):
    pass


class Parameter(Node):
    """A parameter of a function or a lambda. `kind`: "positional" (before a `/`), "any", "*" (`*args`), "keyword" (after a
    `*`) or "**" (`**kwargs`). `type`: its type, found or written; None as an Expression's."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.name: str = r.text("name")
        self.kind: str = r.text("kind")
        self.annotation: Expression | None = r.maybe("annotation")
        self.default: Expression | None = r.maybe("default")
        self.type: str | None = r.maybe_text("type")


class FunctionDef(Statement):
    """A def, or with `is_async` an async def. `returns` is the hint, `returns_type` the type of the result, found or
    written."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.decorators: list[Expression] = r.several("decorators", Expression)
        self.name: str = r.text("name")
        self.parameters: list[Parameter] = r.several("parameters", Parameter)
        self.returns: Expression | None = r.maybe("returns")
        self.returns_type: str | None = r.maybe_text("returns_type")
        self.body: list[Statement] = r.several("body", Statement)
        self.is_async: bool = r.flag("is_async")


class ClassDef(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.decorators: list[Expression] = r.several("decorators", Expression)
        self.name: str = r.text("name")
        self.bases: list[Expression] = r.several("bases", Expression)
        self.keywords: list[Keyword] = r.several("keywords", Keyword)
        self.body: list[Statement] = r.several("body", Statement)


class Return(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression | None = r.maybe("value")


class Delete(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.targets: list[Expression] = r.several("targets", Expression)


class Assign(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.targets: list[Expression] = r.several("targets", Expression)
        self.value: Expression = r.one("value")


class AugAssign(Statement):
    """`op`: without the "=", as a BinOp's."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.target: Expression = r.one("target")
        self.op: str = r.text("op")
        self.value: Expression = r.one("value")


class AnnAssign(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.target: Expression = r.one("target")
        self.annotation: Expression = r.one("annotation")
        self.value: Expression | None = r.maybe("value")


class TypeAlias(Statement):
    """`type name = value`."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.name: Expression = r.one("name")
        self.value: Expression = r.one("value")


class For(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.target: Expression = r.one("target")
        self.iter: Expression = r.one("iter")
        self.body: list[Statement] = r.several("body", Statement)
        self.orelse: list[Statement] = r.several("orelse", Statement)


class While(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.test: Expression = r.one("test")
        self.body: list[Statement] = r.several("body", Statement)
        self.orelse: list[Statement] = r.several("orelse", Statement)


class If(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.test: Expression = r.one("test")
        self.body: list[Statement] = r.several("body", Statement)
        self.orelse: list[Statement] = r.several("orelse", Statement)


class WithItem(Node):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.context_expr: Expression = r.one("context_expr")
        self.optional_vars: Expression | None = r.maybe("optional_vars")


class With(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.items: list[WithItem] = r.several("items", WithItem)
        self.body: list[Statement] = r.several("body", Statement)


class Raise(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.exc: Expression | None = r.maybe("exc")
        self.cause: Expression | None = r.maybe("cause")


class ExceptHandler(Node):
    """`exception`: the class, or the tuple of them (ast's `type`); None: a bare except."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.exception: Expression | None = r.maybe("exception")
        self.name: str | None = r.maybe_text("name")
        self.body: list[Statement] = r.several("body", Statement)


class Try(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.body: list[Statement] = r.several("body", Statement)
        self.handlers: list[ExceptHandler] = r.several("handlers", ExceptHandler)
        self.orelse: list[Statement] = r.several("orelse", Statement)
        self.finalbody: list[Statement] = r.several("finalbody", Statement)


class Assert(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.test: Expression = r.one("test")
        self.msg: Expression | None = r.maybe("msg")


class Alias(Node):
    """`name as asname` in an import."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.name: str = r.text("name")
        self.asname: str | None = r.maybe_text("asname")


class Import(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.names: list[Alias] = r.several("names", Alias)


class ImportFrom(Statement):
    """`module` is None in `from . import x`; `level`: the dots."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.module: str | None = r.maybe_text("module")
        self.names: list[Alias] = r.several("names", Alias)
        self.level: int = r.number("level")


class Global(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.names: list[str] = r.texts("names")


class Nonlocal(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.names: list[str] = r.texts("names")


class ExprStatement(Statement):
    """An expression as a statement (ast's Expr)."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")


class Pass(Statement):
    pass


class Break(Statement):
    pass


class Continue(Statement):
    pass


class Pattern(Node):
    pass


class MatchCase(Node):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.pattern: Pattern = r.one("pattern")
        self.guard: Expression | None = r.maybe("guard")
        self.body: list[Statement] = r.several("body", Statement)


class Match(Statement):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.subject: Expression = r.one("subject")
        self.cases: list[MatchCase] = r.several("cases", MatchCase)


class MatchValue(Pattern):
    """A literal, None, True and False too (ast's MatchSingleton), or a dotted name."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.value: Expression = r.one("value")


class MatchSequence(Pattern):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.patterns: list[Pattern] = r.several("patterns", Pattern)


class MatchMapping(Pattern):
    """`rest`: the name after `**`."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.keys: list[Expression] = r.several("keys", Expression)
        self.patterns: list[Pattern] = r.several("patterns", Pattern)
        self.rest: str | None = r.maybe_text("rest")


class MatchClass(Pattern):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.cls: Expression = r.one("cls")
        self.patterns: list[Pattern] = r.several("patterns", Pattern)
        self.kwd_attrs: list[str] = r.texts("kwd_attrs")
        self.kwd_patterns: list[Pattern] = r.several("kwd_patterns", Pattern)


class MatchStar(Pattern):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.name: str | None = r.maybe_text("name")


class MatchAs(Pattern):
    """`pattern as name`; a name alone has no pattern, and `_` neither."""

    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.pattern: Pattern | None = r.maybe("pattern")
        self.name: str | None = r.maybe_text("name")


class MatchOr(Pattern):
    def __init__(self, r: _Reader) -> None:
        super().__init__(r)
        self.patterns: list[Pattern] = r.several("patterns", Pattern)


_CLASSES: dict[str, Callable[[_Reader], Node]] = {
    "BoolOp": BoolOp, "NamedExpr": NamedExpr, "BinOp": BinOp, "UnaryOp": UnaryOp, "Lambda": Lambda, "IfExp": IfExp, "Dict": Dict,
    "Set": Set, "List": List, "Tuple": Tuple, "Comprehension": Comprehension, "ListComp": ListComp, "SetComp": SetComp,
    "GeneratorExp": GeneratorExp, "DictComp": DictComp, "Yield": Yield, "YieldFrom": YieldFrom, "Await": Await, "Compare": Compare,
    "Chain": Chain, "Keyword": Keyword, "Call": Call, "JoinedStr": JoinedStr, "FormattedValue": FormattedValue, "Constant": Constant,
    "Attribute": Attribute, "Subscript": Subscript, "Slice": Slice, "Starred": Starred, "Name": Name, "Parameter": Parameter,
    "FunctionDef": FunctionDef, "ClassDef": ClassDef, "Return": Return, "Delete": Delete, "Assign": Assign, "AugAssign": AugAssign,
    "AnnAssign": AnnAssign, "TypeAlias": TypeAlias, "For": For, "While": While, "If": If, "WithItem": WithItem, "With": With,
    "Raise": Raise, "ExceptHandler": ExceptHandler, "Try": Try, "Assert": Assert, "Alias": Alias, "Import": Import,
    "ImportFrom": ImportFrom, "Global": Global, "Nonlocal": Nonlocal, "ExprStatement": ExprStatement, "Pass": Pass, "Break": Break,
    "Continue": Continue, "MatchCase": MatchCase, "Match": Match, "MatchValue": MatchValue, "MatchSequence": MatchSequence,
    "MatchMapping": MatchMapping, "MatchClass": MatchClass, "MatchStar": MatchStar, "MatchAs": MatchAs, "MatchOr": MatchOr,
}


# -- checks --------------------------------------------------------------------------


class Report:
    """What a check calls for each thing that it finds."""

    def __init__(self, tag: str) -> None:
        self._tag: str = tag
        self.found: list[Any] = []

    def __call__(self, place: Place, text: str, *, error: bool = False, hint: str = "") -> None:
        """Reports `text` at `place`: a node, Place(line), or the module for its file as a whole. A warning, or an error,
        which stops the build. `hint`: what to write instead, on a line of its own."""
        at = [place.line, place.column, place.end_line, place.end_column]
        self.found.append({"tag": self._tag, "at": at, "text": text, "error": error, "hint": hint})


Check = Callable[[Module, Report], None]

_checks: list[tuple[str, Check]] = []
_read: list[str] = []


def _is_tag(tag: str) -> bool:
    parts = tag.split(".")
    letters = "abcdefghijklmnopqrstuvwxyz0123456789-"
    return len(parts) > 1 and all(p != "" and all(c in letters for c in p) for p in parts)


def check(*, tag: str) -> Callable[[Check], Check]:
    """Makes a function a check. It is called once for each module, and what it reports is kept while the module, its
    types and the plugin's files are the same: it must not depend on the modules it was called for before.
    `tag` names it in the reports and in `# snakehead: ignore[TAG]`: names of a-z, 0-9 and -, with a dot between."""
    if not _is_tag(tag):
        raise ValueError(f"a check's tag is two or more names of a-z, 0-9 and - with dots between, as game.float-equal, not {tag!r}")
    if any(t == tag for t, _ in _checks):
        raise ValueError(f"two checks have the tag {tag}")

    def add(f: Check) -> Check:
        _checks.append((tag, f))
        return f

    return add


def read(path: str) -> str:
    """The text of a file, by its path from the project file's directory. The checks run again when it changes, which
    they do not for a file that is opened otherwise."""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if path not in _read:
        _read.append(path)
    return text


def _module(value: dict[str, Any]) -> Module:
    made: list[Node] = []
    for v in value["nodes"]:
        r = _Reader(v, made)
        n = _CLASSES[str(v["k"])](r)
        for part in r.parts:
            part.parent = n
        made.append(n)
    body: list[Statement] = []
    for i in value["body"]:
        s = made[int(i)]
        if isinstance(s, Statement):
            body.append(s)
    return Module(str(value["name"]), str(value["path"]), str(value["source"]), body)


def serve(request: str, response: str) -> None:
    """The compiler's side of it: the modules in one file, their reports into another."""
    with open(request, encoding="utf-8") as f:
        asked = json.loads(f.read())
    if asked["version"] != VERSION:
        raise ValueError(f"snakehead.plugin is of version {VERSION}, and the compiler asks for {asked['version']}")
    results: list[list[Any]] = []
    for value in asked["modules"]:
        off: list[str] = [str(t) for t in value["off"]]
        module = _module(value)
        found: list[Any] = []
        for tag, f_ in _checks:
            if tag in off:
                continue
            report = Report(tag)
            try:
                f_(module, report)
            except Exception:
                print(f"the check {tag} failed on {module.path}:", file=sys.stderr)
                raise
            found.extend(report.found)
        results.append(found)
    answer = {"version": VERSION, "tags": [t for t, _ in _checks], "read": _read, "results": results}
    with open(response, "w", encoding="utf-8") as f:
        f.write(json.dumps(answer))
