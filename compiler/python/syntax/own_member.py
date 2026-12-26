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
    Call,
    Case,
    ClassDef,
    Constant,
    Expr,
    FunctionDef,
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
    Pattern,
    PatternDesc,
    Stmt,
)

MARK = "$own\ue000"
BY_TEXT = ["getattr", "setattr", "hasattr", "delattr"]


def is_own(name: str) -> bool:
    return name.endswith(MARK)


def written(s: str, stands: str = "") -> str:
    """The text with each such name in it as the program writes it; stands: what stands for the mark."""
    return s.replace(MARK, stands)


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

    def name(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.names:
                return Expr(Name(self.own(n)), x.loc)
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

    def member(self, s: Stmt) -> Stmt:
        """A statement of a class's body: its names are members."""
        names = Mapper(self.name)
        match s.s:
            case FunctionDef() as f:
                d = FunctionDef(self.own(f.name), f.args, f.body, names.exprs(f.decorators), f.returns, f.type_params, f.is_async)
                return Stmt(d, s.loc)
            case Assign([Expr(e=Name("__slots__" | "__match_args__"))] as ts, v):
                return Stmt(Assign(ts, Mapper(self.text).expr(v)), s.loc)
            case Assign(ts, v):
                return Stmt(Assign(names.exprs(ts), names.expr(v)), s.loc)
            case AnnAssign(t, a, value, simple):
                return Stmt(AnnAssign(self.name(t), a, names.optional(value), simple), s.loc)
            case _:
                return map_blocks(self.members, s)

    def members(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.member(s) for s in ss]

    def classes(self, ss: list[Stmt]) -> list[Stmt]:
        """The classes in the statements, and the names in their class patterns."""
        return [self.in_classes(s) for s in ss]

    def in_classes(self, s: Stmt) -> Stmt:
        match s.s:
            case ClassDef() as c:
                body = self.members(self.classes(c.body))
                return Stmt(ClassDef(c.name, c.bases, c.keywords, body, c.decorators, c.type_params), s.loc)
            case FunctionDef() as f:
                d = FunctionDef(f.name, f.args, self.classes(f.body), f.decorators, f.returns, f.type_params, f.is_async)
                return Stmt(d, s.loc)
            case Match(x, cases):
                return Stmt(Match(x, [Case(self.pattern(c.pattern), c.guard, self.classes(c.body)) for c in cases]), s.loc)
            case _:
                return map_blocks(self.classes, s)


def module(body: list[Stmt], names: list[str]) -> list[Stmt]:
    if len(names) == 0:
        return body
    o = Own(names)
    return o.classes(Mapper(o.expr).block(body))
