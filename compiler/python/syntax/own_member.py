# SPDX-License-Identifier: MIT
"""A program's member by the name of a private one that only our own standard library has (compiler/ocaml/src/syntax/own_member.ml):
in the program's own modules the name is spelled with a mark that no source can hold, right after mangle.py. What is shown, or
found by text while the program runs, is the name as written; the C++ has `_index_`."""

from __future__ import annotations

from syntax.ast_map import Mapper, map_blocks
from syntax.pyast import (
    AnnAssign,
    Assign,
    Attribute,
    AugAssign,
    Await,
    Call,
    Case,
    ClassDef,
    Constant,
    DictComp,
    Expr,
    ExprDesc,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    If,
    Lambda,
    List,
    ListComp,
    Match,
    MatchAs,
    MatchClass,
    MatchMapping,
    MatchOr,
    MatchSequence,
    MatchSingleton,
    MatchStar,
    MatchValue,
    Name,
    NamedExpr,
    Pattern,
    PatternDesc,
    SetComp,
    Starred,
    Stmt,
    Tuple,
    Yield,
    YieldFrom,
)

MARK = "$own\ue000"
MARK_BYTES = MARK.encode("utf-8")
BY_TEXT = ["getattr", "setattr", "hasattr", "delattr"]


def is_own(name: str) -> bool:
    return name.endswith(MARK)


def shown(message: str) -> str:
    """An error's message with each such name in it as the program writes it."""
    return message.replace(MARK, "")


# The names that the program being compiled has with the mark, each with it
MET: dict[bytes, bytes] = {}


def meet(name: str) -> None:
    if is_own(name):
        s = name.encode("utf-8")
        MET[s] = s[: len(s) - len(MARK_BYTES)]


# ... and those that only an operation of dynamic code names in its text (`getattr:_state` with the mark), as the program was read
IN_TEXTS: dict[bytes, bytes] = {}


def note_text(text: str) -> None:
    if MARK not in text:
        return
    parts = text.split(MARK)
    for part in parts[:-1]:
        i = len(part)
        while i > 0 and (part[i - 1] == "_" or part[i - 1].isalnum()):
            i -= 1
        if i < len(part):
            name = part[i:].encode("utf-8")
            IN_TEXTS[name + MARK_BYTES] = name


def written(s: bytes) -> bytes:
    """The text with each name met in it as the program writes it. The mark after anything else is the program's own text."""
    if len(MET) > 0 and MARK_BYTES in s:
        for marked, name in MET.items():
            s = s.replace(marked, name)
    return s


class Own:
    """The names met."""

    def __init__(self, names: list[str]) -> None:
        self.names = names

    def own(self, n: str) -> str:
        return n + MARK if n in self.names else n

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(b, n) if n in self.names:
                return Expr(Attribute(b, self.own(n)), x.loc)
            case Call(Expr(e=Name(f)) as g, xs, kws) if f in BY_TEXT and len(xs) >= 2:
                y = self.text(xs[1])
                return x if y is xs[1] else Expr(Call(g, [xs[0], y, *xs[2:]], kws), x.loc)
            case _:
                return x

    def text(self, x: Expr) -> Expr:
        match x.e:
            case Constant("str", t) if t.decode("utf-8", "replace") in self.names:
                return Expr(Constant("str", t + MARK.encode("utf-8")), x.loc)
            case _:
                return x

    def pattern(self, p: Pattern) -> Pattern:
        return Pattern(self.pattern_desc(p.p), p.loc)

    def patterns(self, ps: list[Pattern]) -> list[Pattern]:
        return [self.pattern(p) for p in ps]

    def pattern_desc(self, p: PatternDesc) -> PatternDesc:
        match p:
            case MatchClass(c, ps, attrs, kps):
                return MatchClass(c, self.patterns(ps), [self.own(k) for k in attrs], self.patterns(kps))
            case MatchSequence(ps):
                return MatchSequence(self.patterns(ps))
            case MatchMapping(ks, ps, rest):
                return MatchMapping(ks, self.patterns(ps), rest)
            case MatchAs(q, n):
                return MatchAs(None if q is None else self.pattern(q), n)
            case MatchOr(ps):
                return MatchOr(self.patterns(ps))
            case MatchValue() | MatchSingleton() | MatchStar():
                return p

    def classes(self, ss: list[Stmt]) -> list[Stmt]:
        """The classes in the statements, and the names in their class patterns."""
        return [self.in_classes(s) for s in ss]

    def in_classes(self, s: Stmt) -> Stmt:
        match s.s:
            case ClassDef() as c:
                body = Body(self).members(self.classes(c.body))
                return Stmt(ClassDef(c.name, c.bases, c.keywords, body, c.decorators, c.type_params), s.loc)
            case FunctionDef() as f:
                d = FunctionDef(f.name, f.args, self.classes(f.body), f.decorators, f.returns, f.type_params, f.is_async)
                return Stmt(d, s.loc)
            case Match(x, cases):
                return Stmt(Match(x, [Case(self.pattern(c.pattern), c.guard, self.classes(c.body)) for c in cases]), s.loc)
            case _:
                return map_blocks(self.classes, s)


class Scoped(Mapper):
    """A map over what is evaluated in the scope itself: not into a lambda or a comprehension (Nested.expr)."""

    def desc(self, e: ExprDesc) -> ExprDesc:
        match e:
            case Lambda() | ListComp() | SetComp() | DictComp() | GeneratorExp() | NamedExpr() | Yield() | YieldFrom() | Await():
                return e
            case _:
                return super().desc(e)


class Body:
    """A class's body: the names it binds are members, and one read there is the member once a statement before has bound it."""

    def __init__(self, own: Own) -> None:
        self.own = own
        self.bound: list[str] = []
        self.texts = Mapper(own.text)

    def reads(self) -> Scoped:
        return Scoped(self.name)

    def name(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.bound:
                return Expr(Name(self.own.own(n)), x.loc)
            case _:
                return x

    def bind(self, n: str) -> None:
        if n in self.own.names and n not in self.bound:
            self.bound.append(n)

    def target(self, x: Expr) -> Expr:
        match x.e:
            case Name(n):
                self.bind(n)
                return Expr(Name(self.own.own(n)), x.loc)
            case Tuple(xs):
                return Expr(Tuple([self.target(t) for t in xs]), x.loc)
            case List(xs):
                return Expr(List([self.target(t) for t in xs]), x.loc)
            case Starred(t):
                return Expr(Starred(self.target(t)), x.loc)
            case _:
                return self.reads().expr(x)

    def members(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.member(s) for s in ss]

    def member(self, s: Stmt) -> Stmt:
        read = self.reads()
        match s.s:
            case FunctionDef() as f:
                decorators = read.exprs(f.decorators)
                args = read.arguments(f.args)
                self.bind(f.name)
                return Stmt(FunctionDef(self.own.own(f.name), args, f.body, decorators, f.returns, f.type_params, f.is_async), s.loc)
            case Assign([Expr(e=Name("__slots__" | "__match_args__"))] as ts, v):
                return Stmt(Assign(ts, self.texts.expr(v)), s.loc)
            case Assign(ts, v):
                value = read.expr(v)
                return Stmt(Assign([self.target(t) for t in ts], value), s.loc)
            case AugAssign(t, op, v):
                value = read.expr(v)
                return Stmt(AugAssign(self.target(t), op, value), s.loc)
            case AnnAssign(Expr(e=Name(n)) as t, a, None, simple):
                return Stmt(AnnAssign(Expr(Name(self.own.own(n)), t.loc), a, None, simple), s.loc)
            case AnnAssign(t, a, Expr() as v, simple):
                value = read.expr(v)
                return Stmt(AnnAssign(self.target(t), a, value, simple), s.loc)
            case ExprStmt(x):
                return Stmt(ExprStmt(read.expr(x)), s.loc)
            case If(c, body, orelse):
                test = read.expr(c)
                body = self.members(body)
                return Stmt(If(test, body, self.members(orelse)), s.loc)
            case For(t, over, body, orelse):
                over = read.expr(over)
                t = self.target(t)
                body = self.members(body)
                return Stmt(For(t, over, body, self.members(orelse)), s.loc)
            case _:
                return map_blocks(self.members, s)


def module(body: list[Stmt], names: list[str]) -> list[Stmt]:
    if len(names) == 0:
        return body
    o = Own(names)
    return o.classes(Mapper(o.expr).block(body))
