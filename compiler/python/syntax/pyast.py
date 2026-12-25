# SPDX-License-Identifier: MIT
"""The syntax tree (compiler/ocaml/src/syntax/ast.ml), shaped like CPython's `ast`. Lines count from 1, columns are byte
offsets from the start of the line. An operator is its name in CPython's (Add, NotIn, USub)."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class Loc:
    line: int
    col: int
    end_line: int
    end_col: int


NO_LOC = Loc(0, 0, 0, 0)


class SourceError(Exception):
    """An error of the program (Diag.Error): where, and what."""

    def __init__(self, loc: Loc, text: str) -> None:
        super().__init__(text)
        self.loc = loc
        self.text = text


# -- expressions ------------------------------------------------------------------------------------------


@dataclass(eq=False)
class BoolOp:
    op: str
    values: list[Expr]


@dataclass(eq=False)
class NamedExpr:
    target: Expr
    value: Expr


@dataclass(eq=False)
class BinOp:
    left: Expr
    op: str
    right: Expr


@dataclass(eq=False)
class UnaryOp:
    op: str
    operand: Expr


@dataclass(eq=False)
class Lambda:
    args: Arguments
    body: Expr


@dataclass(eq=False)
class IfExp:
    test: Expr
    body: Expr
    orelse: Expr


@dataclass(eq=False)
class Dict:
    keys: list[Expr | None]  # None: a `**mapping`
    values: list[Expr]


@dataclass(eq=False)
class Set:
    elts: list[Expr]


@dataclass(eq=False)
class ListComp:
    elt: Expr
    gens: list[Comprehension]


@dataclass(eq=False)
class SetComp:
    elt: Expr
    gens: list[Comprehension]


@dataclass(eq=False)
class DictComp:
    key: Expr
    value: Expr
    gens: list[Comprehension]


@dataclass(eq=False)
class GeneratorExp:
    elt: Expr
    gens: list[Comprehension]


@dataclass(eq=False)
class Yield:
    value: Expr | None


@dataclass(eq=False)
class YieldFrom:
    value: Expr


@dataclass(eq=False)
class Await:
    value: Expr


@dataclass(eq=False)
class Compare:
    left: Expr
    ops: list[str]
    comparators: list[Expr]


@dataclass(eq=False)
class Call:
    func: Expr
    args: list[Expr]
    keywords: list[Keyword]


@dataclass(eq=False)
class FormattedValue:
    value: Expr
    conversion: int
    spec: Expr | None


@dataclass(eq=False)
class JoinedStr:
    values: list[Expr]


@dataclass(eq=False)
class Constant:
    """`kind`: int, float, imag, str, bytes, bool, None or ellipsis. `text`: an int's digits, a float's and an
    imaginary's literal, a str in UTF-8, bytes, a bool's 1 or 0."""

    kind: str
    text: bytes


@dataclass(eq=False)
class Attribute:
    value: Expr
    attr: str


@dataclass(eq=False)
class Subscript:
    value: Expr
    index: Expr


@dataclass(eq=False)
class Starred:
    value: Expr


@dataclass(eq=False)
class Name:
    id: str


@dataclass(eq=False)
class List:
    elts: list[Expr]


@dataclass(eq=False)
class Tuple:
    elts: list[Expr]


@dataclass(eq=False)
class Slice:
    lower: Expr | None
    upper: Expr | None
    step: Expr | None


ExprDesc = (
    BoolOp
    | NamedExpr
    | BinOp
    | UnaryOp
    | Lambda
    | IfExp
    | Dict
    | Set
    | ListComp
    | SetComp
    | DictComp
    | GeneratorExp
    | Yield
    | YieldFrom
    | Await
    | Compare
    | Call
    | FormattedValue
    | JoinedStr
    | Constant
    | Attribute
    | Subscript
    | Starred
    | Name
    | List
    | Tuple
    | Slice
)


@dataclass(eq=False)
class Expr:
    e: ExprDesc
    loc: Loc


@dataclass(eq=False)
class Comprehension:
    target: Expr
    iter: Expr
    ifs: list[Expr]


@dataclass(eq=False)
class Keyword:
    arg: str | None  # None: `**value`
    value: Expr
    loc: Loc


@dataclass(eq=False)
class Arg:
    name: str
    annotation: Expr | None
    loc: Loc


@dataclass(eq=False)
class Arguments:
    posonlyargs: list[Arg]
    args: list[Arg]
    vararg: Arg | None
    kwonlyargs: list[Arg]
    kw_defaults: list[Expr | None]
    kwarg: Arg | None
    defaults: list[Expr]

    def all_args(self) -> list[Arg]:
        """All the parameters, *args and **kwargs last."""
        out = self.posonlyargs + self.args + self.kwonlyargs
        for a in (self.vararg, self.kwarg):
            if a is not None:
                out.append(a)
        return out

    def default_values(self) -> list[Expr]:
        out = list(self.defaults)
        for d in self.kw_defaults:
            if d is not None:
                out.append(d)
        return out


# -- statements -------------------------------------------------------------------------------------------


@dataclass(eq=False)
class TypeParam:
    name: str
    bound: Expr | None
    loc: Loc


@dataclass(eq=False)
class FunctionDef:
    name: str
    args: Arguments
    body: list[Stmt]
    decorators: list[Expr]
    returns: Expr | None
    type_params: list[TypeParam]
    is_async: bool


@dataclass(eq=False)
class ClassDef:
    name: str
    bases: list[Expr]
    keywords: list[Keyword]
    body: list[Stmt]
    decorators: list[Expr]
    type_params: list[TypeParam]


@dataclass(eq=False)
class Return:
    value: Expr | None


@dataclass(eq=False)
class Delete:
    targets: list[Expr]


@dataclass(eq=False)
class Assign:
    targets: list[Expr]
    value: Expr


@dataclass(eq=False)
class AugAssign:
    target: Expr
    op: str
    value: Expr


@dataclass(eq=False)
class AnnAssign:
    target: Expr
    annotation: Expr
    value: Expr | None
    simple: bool


@dataclass(eq=False)
class For:
    target: Expr
    iter: Expr
    body: list[Stmt]
    orelse: list[Stmt]


@dataclass(eq=False)
class While:
    test: Expr
    body: list[Stmt]
    orelse: list[Stmt]


@dataclass(eq=False)
class If:
    test: Expr
    body: list[Stmt]
    orelse: list[Stmt]


@dataclass(eq=False)
class WithItem:
    context: Expr
    target: Expr | None


@dataclass(eq=False)
class With:
    items: list[WithItem]
    body: list[Stmt]


@dataclass(eq=False)
class Raise:
    exc: Expr | None
    cause: Expr | None


@dataclass(eq=False)
class Handler:
    type: Expr | None
    name: str | None
    body: list[Stmt]
    loc: Loc


@dataclass(eq=False)
class Try:
    body: list[Stmt]
    handlers: list[Handler]
    orelse: list[Stmt]
    final: list[Stmt]


@dataclass(eq=False)
class Assert:
    test: Expr
    msg: Expr | None


@dataclass(eq=False)
class Alias:
    name: str
    asname: str | None
    loc: Loc


@dataclass(eq=False)
class Import:
    names: list[Alias]


@dataclass(eq=False)
class ImportFrom:
    module: str | None
    names: list[Alias]
    level: int


@dataclass(eq=False)
class Global:
    names: list[str]


@dataclass(eq=False)
class Nonlocal:
    names: list[str]


@dataclass(eq=False)
class ExprStmt:
    value: Expr


@dataclass(eq=False)
class Simple:
    """Pass, Break or Continue."""

    kind: str


@dataclass(eq=False)
class Case:
    pattern: Pattern
    guard: Expr | None
    body: list[Stmt]


@dataclass(eq=False)
class Match:
    subject: Expr
    cases: list[Case]


StmtDesc = (
    FunctionDef
    | ClassDef
    | Return
    | Delete
    | Assign
    | AugAssign
    | AnnAssign
    | For
    | While
    | If
    | With
    | Raise
    | Try
    | Assert
    | Import
    | ImportFrom
    | Global
    | Nonlocal
    | ExprStmt
    | Simple
    | Match
)


@dataclass(eq=False)
class Stmt:
    s: StmtDesc
    loc: Loc


# -- patterns ----------------------------------------------------------------------------------------------


@dataclass(eq=False)
class MatchValue:
    value: Expr


@dataclass(eq=False)
class MatchSingleton:
    value: Constant


@dataclass(eq=False)
class MatchSequence:
    patterns: list[Pattern]


@dataclass(eq=False)
class MatchMapping:
    keys: list[Expr]
    patterns: list[Pattern]
    rest: str | None


@dataclass(eq=False)
class MatchClass:
    cls: Expr
    patterns: list[Pattern]
    kwd_attrs: list[str]
    kwd_patterns: list[Pattern]


@dataclass(eq=False)
class MatchStar:
    name: str | None


@dataclass(eq=False)
class MatchAs:
    pattern: Pattern | None
    name: str | None


@dataclass(eq=False)
class MatchOr:
    patterns: list[Pattern]


PatternDesc = MatchValue | MatchSingleton | MatchSequence | MatchMapping | MatchClass | MatchStar | MatchAs | MatchOr


@dataclass(eq=False)
class Pattern:
    p: PatternDesc
    loc: Loc


def name_expr(n: str, loc: Loc) -> Expr:
    return Expr(Name(n), loc)
