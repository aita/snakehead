# SPDX-License-Identifier: MIT
"""The C++-shaped tree the lowering produces and the emitter prints (compiler/ocaml/src/cpp/cpp.ml).
Statements carry the HIR node id they come from, for the source map.

A variant of the OCaml is a union of dataclasses, one for each constructor; a constructor
without arguments is a dataclass without fields."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Final, TypeAlias

# -- expressions ------------------------------------------------------------------------------


# The marks of the lowering's that say what the types do (cpp.ml): on a None (a null pointer, or the number of the member in a
# test of a union's index()), and on the read of the value of an Optional.
MARK_NONE: Final = -9
MARK_OPTIONAL: Final = -10


@dataclass
class Id:
    """A name or a literal."""

    text: str


@dataclass
class Line:
    """A Python source line the generated code passes only so that an error is reported there.
    Printed as the number; the function digests print 0 instead."""

    line: int


@dataclass
class Call:
    func: Expr
    args: list[Expr]


@dataclass
class Bin:
    op: str
    left: Expr
    right: Expr


@dataclass
class Un:
    op: str
    operand: Expr


@dataclass
class Dot:
    base: Expr
    member: str


@dataclass
class Arrow:
    base: Expr
    member: str


@dataclass
class Index:
    base: Expr
    index: Expr


@dataclass
class Cond:
    cond: Expr
    then: Expr
    otherwise: Expr


@dataclass
class Braced:
    """T{a, b} or {a, b}."""

    type_name: str | None
    items: list[Expr]


@dataclass
class Rows:
    """A container of literals, made from a constant table in a loop: the function of the runtime's
    that makes it, the C++ type of a row, the rows. Printed as a lambda that holds the table and is
    called at once."""

    make: str
    row: str
    rows: list[Expr]


@dataclass
class Post:
    """i++."""

    op: str
    operand: Expr


@dataclass
class Lined:
    """An operand on a later Python line of its statement (a continuation line), with the id the
    source map gives that line: printed from a C++ line of its own."""

    id: int
    operand: Expr


Expr: TypeAlias = Id | Line | Call | Bin | Un | Dot | Arrow | Index | Cond | Braced | Rows | Post | Lined

# -- initialisers -----------------------------------------------------------------------------


@dataclass
class NoInit:
    pass


@dataclass
class Eq:
    value: Expr


@dataclass
class Brace:
    items: list[Expr]


Init: TypeAlias = NoInit | Eq | Brace

# -- the tests of the pending exception (snakehead/check.hpp), each with its Python line --------


@dataclass
class TCheck:
    """SNK_CHECK(line): after a call, or an operation only the flag reports."""

    line: int


@dataclass
class TRequire:
    """SNK_REQUIRE(ok, line): after an operation whose result says it failed."""

    ok: Expr
    line: int


@dataclass
class TMissed:
    """SNK_MISSED(ok, flag): the same, in a try's body whose clause cannot tell: its flag, and no exception."""

    ok: Expr
    flag: str


@dataclass
class TPass:
    """SNK_PASS: after a guard, or a bare raise; no entry."""


@dataclass
class TSafepoint:
    """SNK_SAFEPOINT(line): a loop's back edge."""

    line: int


@dataclass
class TRaise:
    """SNK_RAISE(object, line): raise X."""

    value: Expr
    line: int


Test: TypeAlias = TCheck | TRequire | TMissed | TPass | TSafepoint | TRaise

# -- statements -------------------------------------------------------------------------------


@dataclass
class Comment:
    lines: list[str]


@dataclass
class DeclS:
    """cpp.ml's Decl: type, name, initialiser."""

    type_name: str
    name: str
    init: Init


@dataclass
class ExprS:
    value: Expr


@dataclass
class Return:
    value: Expr | None


@dataclass
class If:
    cond: Expr
    then: list[Stmt]
    otherwise: list[Stmt]


@dataclass
class Check:
    """if (c) one statement, without braces."""

    cond: Expr
    body: Stmt


@dataclass
class TestS:
    """A test of the pending exception, one macro line of snakehead/check.hpp."""

    test: Test


@dataclass
class While:
    cond: Expr
    body: list[Stmt]


@dataclass
class For:
    """for (type var = start; cond; step): the type is absent when the variable exists already."""

    type_name: str | None
    var: str
    start: Expr
    cond: Expr
    step: Expr
    body: list[Stmt]


@dataclass
class ForEach:
    type_name: str
    name: str
    items: Expr
    body: list[Stmt]


@dataclass
class Block:
    body: list[Stmt]


@dataclass
class Break:
    pass


@dataclass
class Continue:
    pass


@dataclass
class Switch:
    value: Expr
    body: list[Stmt]


@dataclass
class Case:
    """A case label, `case 1:;`."""

    label: str


@dataclass
class ExceptClause:
    """The classes ([T], or the `as` name's class then a tuple's, [C; A; B]), the name,
    the body."""

    classes: list[str]
    name: str | None
    body: list[Stmt]


@dataclass
class TryGuard:
    body: list[Stmt]
    excepts: list[ExceptClause]
    otherwise: list[Stmt] | None
    finally_: list[Stmt] | None


@dataclass
class WithGuard:
    """Manager, value type, value name, body, what to do when __exit__ suppressed an exception."""

    manager: Expr
    type_name: str
    name: str | None
    body: list[Stmt]
    suppressed: list[Stmt]
    line: int


@dataclass
class Blank:
    pass


StmtDesc: TypeAlias = (
    Comment
    | DeclS
    | ExprS
    | Return
    | If
    | Check
    | TestS
    | While
    | For
    | ForEach
    | Block
    | Break
    | Continue
    | Switch
    | Case
    | TryGuard
    | WithGuard
    | Blank
)


@dataclass
class Stmt:
    st: StmtDesc
    src: int | None


# -- declarations -----------------------------------------------------------------------------


@dataclass
class MemberInit:
    """A constructor's member initialiser."""

    name: str
    value: Expr


@dataclass
class Func:
    comment: list[str]
    ret: str  # empty for a constructor
    name: str
    params: list[str]  # "type name"
    qual: str  # " const"
    inits: list[MemberInit]
    body: list[Stmt]
    src: int | None
    prefix: str  # "explicit "
    fields: list[str]  # a method's: the fields of its object that the body names alone, printed this->x


@dataclass
class MField:
    type_name: str
    name: str
    init: Init


@dataclass
class MText:
    text: str


@dataclass
class MFunc:
    func: Func


@dataclass
class MBlank:
    pass


Member: TypeAlias = MField | MText | MFunc | MBlank


@dataclass
class DComment:
    lines: list[str]


@dataclass
class DText:
    text: str


@dataclass
class DStruct:
    comment: list[str]
    name: str
    base: str | None
    members: list[Member]
    src: int | None


@dataclass
class DFunc:
    func: Func


@dataclass
class DNamespace:
    name: str
    exported: bool
    decls: list[Decl]


@dataclass
class DBlank:
    pass


Decl: TypeAlias = DComment | DText | DStruct | DFunc | DNamespace | DBlank


@dataclass
class Names:
    """The short names a file may use in a namespace (spelling.py)."""

    ns: str
    alias: bool  # py for snakehead
    bare: set[str]  # the runtime's types that stand alone
    own: bool  # a name of the module's own with the last part of its namespace alone


@dataclass
class File:
    header: list[str]  # comment lines at the top
    pragma_once: bool  # a header (the header form: split.py)
    includes: list[str]
    local_includes: list[str]  # #include "..." (host headers)
    module_name: str | None
    imports: list[str]
    decls: list[Decl]
    names: list[Names]
