# SPDX-License-Identifier: MIT
"""A map over the expressions of a tree (Ctxmgr.map_expr, map_stmt): each expression with its parts mapped is given to
`f`, whose result stands in its place; annotations are left as they are. The parts of a node are mapped from the last to
the first, the order OCaml evaluates them in: which of two errors f finds is reported depends on it."""

from __future__ import annotations

from collections.abc import Callable

from syntax.pyast import (
    AnnAssign,
    Arguments,
    Assert,
    Assign,
    Attribute,
    AugAssign,
    Await,
    BinOp,
    BoolOp,
    Call,
    Case,
    ClassDef,
    Compare,
    Comprehension,
    Delete,
    Dict,
    DictComp,
    Expr,
    ExprDesc,
    ExprStmt,
    For,
    FormattedValue,
    FunctionDef,
    GeneratorExp,
    Handler,
    If,
    IfExp,
    JoinedStr,
    Keyword,
    Lambda,
    List,
    ListComp,
    Match,
    MatchAs,
    MatchClass,
    MatchMapping,
    MatchOr,
    MatchSequence,
    MatchValue,
    NamedExpr,
    Pattern,
    PatternDesc,
    Raise,
    Return,
    Set,
    SetComp,
    Slice,
    Starred,
    Stmt,
    StmtDesc,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    While,
    With,
    WithItem,
    Yield,
    YieldFrom,
)


class Mapper:
    def __init__(self, f: Callable[[Expr], Expr]) -> None:
        self.f = f

    def expr(self, x: Expr) -> Expr:
        f = self.f
        return f(Expr(self.desc(x.e), x.loc))

    def optional(self, x: Expr | None) -> Expr | None:
        return None if x is None else self.expr(x)

    def exprs(self, xs: list[Expr]) -> list[Expr]:
        return [self.expr(x) for x in xs]

    def gens(self, gs: list[Comprehension]) -> list[Comprehension]:
        out: list[Comprehension] = []
        for g in gs:
            ifs = self.exprs(g.ifs)
            over = self.expr(g.iter)
            out.append(Comprehension(self.expr(g.target), over, ifs))
        return out

    def keywords(self, ks: list[Keyword]) -> list[Keyword]:
        return [Keyword(k.arg, self.expr(k.value), k.loc) for k in ks]

    def arguments(self, a: Arguments) -> Arguments:
        defaults = self.exprs(a.defaults)
        kw_defaults = [self.optional(d) for d in a.kw_defaults]
        return Arguments(a.posonlyargs, a.args, a.vararg, a.kwonlyargs, kw_defaults, a.kwarg, defaults)

    def desc(self, e: ExprDesc) -> ExprDesc:
        match e:
            case BoolOp(op, xs):
                return BoolOp(op, self.exprs(xs))
            case NamedExpr(a, b):
                last = self.expr(b)
                return NamedExpr(self.expr(a), last)
            case BinOp(a, op, b):
                last = self.expr(b)
                return BinOp(self.expr(a), op, last)
            case UnaryOp(op, a):
                return UnaryOp(op, self.expr(a))
            case Lambda(args, a):
                last = self.expr(a)
                return Lambda(self.arguments(args), last)
            case IfExp(a, b, c):
                last = self.expr(c)
                middle = self.expr(b)
                return IfExp(self.expr(a), middle, last)
            case Dict(keys, xs):
                values = self.exprs(xs)
                return Dict([self.optional(k) for k in keys], values)
            case Set(xs):
                return Set(self.exprs(xs))
            case ListComp(a, gs):
                gens = self.gens(gs)
                return ListComp(self.expr(a), gens)
            case SetComp(a, gs):
                gens = self.gens(gs)
                return SetComp(self.expr(a), gens)
            case DictComp(a, b, gs):
                gens = self.gens(gs)
                last = self.expr(b)
                return DictComp(self.expr(a), last, gens)
            case GeneratorExp(a, gs):
                gens = self.gens(gs)
                return GeneratorExp(self.expr(a), gens)
            case Yield(given):
                return Yield(self.optional(given))
            case YieldFrom(a):
                return YieldFrom(self.expr(a))
            case Await(a):
                return Await(self.expr(a))
            case Compare(a, ops, xs):
                values = self.exprs(xs)
                return Compare(self.expr(a), ops, values)
            case Call(a, xs, kws):
                keywords = self.keywords(kws)
                values = self.exprs(xs)
                return Call(self.expr(a), values, keywords)
            case FormattedValue(a, conversion, spec):
                shown = self.optional(spec)
                return FormattedValue(self.expr(a), conversion, shown)
            case JoinedStr(xs):
                return JoinedStr(self.exprs(xs))
            case Attribute(a, attr):
                return Attribute(self.expr(a), attr)
            case Subscript(a, b):
                last = self.expr(b)
                return Subscript(self.expr(a), last)
            case Starred(a):
                return Starred(self.expr(a))
            case List(xs):
                return List(self.exprs(xs))
            case Tuple(xs):
                return Tuple(self.exprs(xs))
            case Slice(lower, upper, step):
                by = self.optional(step)
                end = self.optional(upper)
                return Slice(self.optional(lower), end, by)
            case _:
                return e

    # -- statements --

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [Stmt(self.stmt(s.s), s.loc) for s in ss]

    def stmt(self, s: StmtDesc) -> StmtDesc:
        match s:
            case FunctionDef(name, args, body, decorators, returns, type_params, is_async):
                marks = self.exprs(decorators)
                inside = self.block(body)
                return FunctionDef(name, self.arguments(args), inside, marks, returns, type_params, is_async)
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                marks = self.exprs(decorators)
                inside = self.block(body)
                given = self.keywords(keywords)
                return ClassDef(name, self.exprs(bases), given, inside, marks, type_params)
            case Return(value):
                return Return(self.optional(value))
            case Delete(ts):
                return Delete(self.exprs(ts))
            case Assign(ts, v):
                new = self.expr(v)
                return Assign(self.exprs(ts), new)
            case AugAssign(t, op, v):
                new = self.expr(v)
                return AugAssign(self.expr(t), op, new)
            case AnnAssign(t, a, value, simple):
                held = self.optional(value)
                return AnnAssign(self.expr(t), a, held, simple)
            case For(t, v, body, orelse):
                other = self.block(orelse)
                inside = self.block(body)
                new = self.expr(v)
                return For(self.expr(t), new, inside, other)
            case While(v, body, orelse):
                other = self.block(orelse)
                inside = self.block(body)
                return While(self.expr(v), inside, other)
            case If(v, body, orelse):
                other = self.block(orelse)
                inside = self.block(body)
                return If(self.expr(v), inside, other)
            case With(items, body):
                inside = self.block(body)
                managers: list[WithItem] = []
                for i in items:
                    held = self.optional(i.target)
                    managers.append(WithItem(self.expr(i.context), held))
                return With(managers, inside)
            case Raise(exc, cause):
                held = self.optional(cause)
                return Raise(self.optional(exc), held)
            case Try(body, hs, orelse, final):
                end = self.block(final)
                other = self.block(orelse)
                handlers: list[Handler] = []
                for h in hs:
                    inside = self.block(h.body)
                    handlers.append(Handler(self.optional(h.type), h.name, inside, h.loc))
                return Try(self.block(body), handlers, other, end)
            case Assert(v, msg):
                held = self.optional(msg)
                return Assert(self.expr(v), held)
            case ExprStmt(v):
                return ExprStmt(self.expr(v))
            case Match(v, cases):
                arms: list[Case] = []
                for c in cases:
                    inside = self.block(c.body)
                    held = self.optional(c.guard)
                    arms.append(Case(self.pattern(c.pattern), held, inside))
                return Match(self.expr(v), arms)
            case _:
                return s

    def patterns(self, ps: list[Pattern]) -> list[Pattern]:
        return [self.pattern(p) for p in ps]

    def pattern(self, p: Pattern) -> Pattern:
        return Pattern(self.pattern_desc(p.p), p.loc)

    def pattern_desc(self, p: PatternDesc) -> PatternDesc:
        match p:
            case MatchValue(v):
                return MatchValue(self.expr(v))
            case MatchSequence(ps):
                return MatchSequence(self.patterns(ps))
            case MatchMapping(keys, ps, rest):
                values = self.patterns(ps)
                return MatchMapping(self.exprs(keys), values, rest)
            case MatchClass(cls, ps, attrs, kwd):
                named = self.patterns(kwd)
                values = self.patterns(ps)
                return MatchClass(self.expr(cls), values, attrs, named)
            case MatchAs(q, name):
                return MatchAs(None if q is None else self.pattern(q), name)
            case MatchOr(ps):
                return MatchOr(self.patterns(ps))
            case _:
                return p


def map_block(f: Callable[[Expr], Expr], ss: list[Stmt]) -> list[Stmt]:
    return Mapper(f).block(ss)


def map_blocks(f: Callable[[list[Stmt]], list[Stmt]], s: Stmt) -> Stmt:
    """The statement with each of the blocks that run as part of it changed, the last first."""
    match s.s:
        case If(c, body, orelse):
            other = f(orelse)
            return Stmt(If(c, f(body), other), s.loc)
        case While(c, body, orelse):
            other = f(orelse)
            return Stmt(While(c, f(body), other), s.loc)
        case For(t, c, body, orelse):
            other = f(orelse)
            return Stmt(For(t, c, f(body), other), s.loc)
        case With(items, body):
            return Stmt(With(items, f(body)), s.loc)
        case Try(body, hs, orelse, final):
            end = f(final)
            other = f(orelse)
            handlers = [Handler(h.type, h.name, f(h.body), h.loc) for h in hs]
            return Stmt(Try(f(body), handlers, other, end), s.loc)
        case Match(c, cases):
            return Stmt(Match(c, [Case(k.pattern, k.guard, f(k.body)) for k in cases]), s.loc)
        case _:
            return s
