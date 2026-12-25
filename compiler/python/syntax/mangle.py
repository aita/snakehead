# SPDX-License-Identifier: MIT
"""Private name mangling, as CPython's compiler does it (compiler/ocaml/src/syntax/mangle.ml): inside a class body, and in the
functions and classes nested in it, an identifier of the form `__x` that does not end in two underscores is `_C__x`,
where C is the innermost enclosing class's name less its leading underscores (no mangling where that leaves nothing).
Strings are not mangled."""

from __future__ import annotations

from syntax.pyast import (
    AnnAssign,
    Arg,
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
    Constant,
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
    Global,
    Handler,
    If,
    IfExp,
    Import,
    ImportFrom,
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
    MatchSingleton,
    MatchStar,
    MatchValue,
    Name,
    NamedExpr,
    Nonlocal,
    Pattern,
    PatternDesc,
    Raise,
    Return,
    Set,
    SetComp,
    Simple,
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


class Mangler:
    """The names of one class's body (`cls`: its name without leading underscores; "": outside any class)."""

    def __init__(self, cls: str) -> None:
        self.cls = cls.lstrip("_")

    def name(self, n: str) -> str:
        if self.cls == "" or len(n) < 3 or not n.startswith("__") or n.endswith("__") or "." in n:
            return n
        return f"_{self.cls}{n}"

    def optional_name(self, n: str | None) -> str | None:
        return None if n is None else self.name(n)

    def names(self, ns: list[str]) -> list[str]:
        return [self.name(n) for n in ns]

    def expr(self, x: Expr) -> Expr:
        return Expr(self.desc(x.e), x.loc)

    def optional(self, x: Expr | None) -> Expr | None:
        return None if x is None else self.expr(x)

    def exprs(self, xs: list[Expr]) -> list[Expr]:
        return [self.expr(x) for x in xs]

    def desc(self, e: ExprDesc) -> ExprDesc:
        match e:
            case BoolOp(op, xs):
                return BoolOp(op, self.exprs(xs))
            case NamedExpr(t, v):
                return NamedExpr(self.expr(t), self.expr(v))
            case BinOp(a, op, b):
                return BinOp(self.expr(a), op, self.expr(b))
            case UnaryOp(op, a):
                return UnaryOp(op, self.expr(a))
            case Lambda(args, body):
                return Lambda(self.arguments(args), self.expr(body))
            case IfExp(a, b, c):
                return IfExp(self.expr(a), self.expr(b), self.expr(c))
            case Dict(keys, values):
                return Dict([self.optional(k) for k in keys], self.exprs(values))
            case Set(xs):
                return Set(self.exprs(xs))
            case ListComp(elt, gs):
                return ListComp(self.expr(elt), self.gens(gs))
            case SetComp(elt, gs):
                return SetComp(self.expr(elt), self.gens(gs))
            case DictComp(k, v, gs):
                return DictComp(self.expr(k), self.expr(v), self.gens(gs))
            case GeneratorExp(elt, gs):
                return GeneratorExp(self.expr(elt), self.gens(gs))
            case Yield(value):
                return Yield(self.optional(value))
            case YieldFrom(v):
                return YieldFrom(self.expr(v))
            case Await(v):
                return Await(self.expr(v))
            case Compare(a, ops, xs):
                return Compare(self.expr(a), ops, self.exprs(xs))
            case Call(f, xs, kws):
                return Call(self.expr(f), self.exprs(xs), self.keywords(kws))
            case FormattedValue(v, conversion, spec):
                return FormattedValue(self.expr(v), conversion, self.optional(spec))
            case JoinedStr(xs):
                return JoinedStr(self.exprs(xs))
            case Constant():
                return e
            case Attribute(v, attr):
                return Attribute(self.expr(v), self.name(attr))
            case Subscript(v, index):
                return Subscript(self.expr(v), self.expr(index))
            case Starred(v):
                return Starred(self.expr(v))
            case Name(n):
                return Name(self.name(n))
            case List(xs):
                return List(self.exprs(xs))
            case Tuple(xs):
                return Tuple(self.exprs(xs))
            case Slice(lower, upper, step):
                return Slice(self.optional(lower), self.optional(upper), self.optional(step))

    def gens(self, gs: list[Comprehension]) -> list[Comprehension]:
        return [Comprehension(self.expr(g.target), self.expr(g.iter), self.exprs(g.ifs)) for g in gs]

    def keywords(self, ks: list[Keyword]) -> list[Keyword]:
        return [Keyword(self.optional_name(k.arg), self.expr(k.value), k.loc) for k in ks]

    def arg(self, a: Arg) -> Arg:
        return Arg(self.name(a.name), self.optional(a.annotation), a.loc)

    def args(self, xs: list[Arg]) -> list[Arg]:
        return [self.arg(a) for a in xs]

    def arguments(self, a: Arguments) -> Arguments:
        return Arguments(
            self.args(a.posonlyargs),
            self.args(a.args),
            None if a.vararg is None else self.arg(a.vararg),
            self.args(a.kwonlyargs),
            [self.optional(d) for d in a.kw_defaults],
            None if a.kwarg is None else self.arg(a.kwarg),
            self.exprs(a.defaults),
        )

    def pattern(self, p: Pattern) -> Pattern:
        return Pattern(self.pattern_desc(p.p), p.loc)

    def patterns(self, ps: list[Pattern]) -> list[Pattern]:
        return [self.pattern(p) for p in ps]

    def pattern_desc(self, p: PatternDesc) -> PatternDesc:
        match p:
            case MatchValue(v):
                return MatchValue(self.expr(v))
            case MatchSingleton():
                return p
            case MatchSequence(ps):
                return MatchSequence(self.patterns(ps))
            case MatchMapping(keys, ps, rest):
                return MatchMapping(self.exprs(keys), self.patterns(ps), self.optional_name(rest))
            case MatchClass(cls, ps, attrs, kwd):
                return MatchClass(self.expr(cls), self.patterns(ps), attrs, self.patterns(kwd))
            case MatchStar(n):
                return MatchStar(self.optional_name(n))
            case MatchAs(q, n):
                return MatchAs(None if q is None else self.pattern(q), self.optional_name(n))
            case MatchOr(ps):
                return MatchOr(self.patterns(ps))

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [Stmt(self.stmt(s.s), s.loc) for s in ss]

    def stmt(self, s: StmtDesc) -> StmtDesc:
        match s:
            case FunctionDef(n, args, body, decorators, returns, type_params, is_async):
                return FunctionDef(
                    self.name(n),
                    self.arguments(args),
                    self.block(body),
                    self.exprs(decorators),
                    self.optional(returns),
                    type_params,
                    is_async,
                )
            case ClassDef(n, bases, keywords, body, decorators, type_params):
                # its bases, keywords and decorators are evaluated in the enclosing scope; its body is the new class's
                inner = Mangler(n).block(body)
                return ClassDef(
                    self.name(n), self.exprs(bases), self.keywords(keywords), inner, self.exprs(decorators), type_params
                )
            case Return(value):
                return Return(self.optional(value))
            case Delete(ts):
                return Delete(self.exprs(ts))
            case Assign(ts, v):
                return Assign(self.exprs(ts), self.expr(v))
            case AugAssign(t, op, v):
                return AugAssign(self.expr(t), op, self.expr(v))
            case AnnAssign(t, a, value, simple):
                return AnnAssign(self.expr(t), self.expr(a), self.optional(value), simple)
            case For(t, it, body, orelse):
                return For(self.expr(t), self.expr(it), self.block(body), self.block(orelse))
            case While(c, body, orelse):
                return While(self.expr(c), self.block(body), self.block(orelse))
            case If(c, body, orelse):
                return If(self.expr(c), self.block(body), self.block(orelse))
            case With(items, body):
                return With([WithItem(self.expr(i.context), self.optional(i.target)) for i in items], self.block(body))
            case Raise(exc, cause):
                return Raise(self.optional(exc), self.optional(cause))
            case Try(body, hs, orelse, final):
                handlers = [Handler(self.optional(h.type), self.optional_name(h.name), self.block(h.body), h.loc) for h in hs]
                return Try(self.block(body), handlers, self.block(orelse), self.block(final))
            case Assert(x, msg):
                return Assert(self.expr(x), self.optional(msg))
            case Import() | ImportFrom() | Simple():
                return s
            case Global(ns):
                return Global(self.names(ns))
            case Nonlocal(ns):
                return Nonlocal(self.names(ns))
            case ExprStmt(v):
                return ExprStmt(self.expr(v))
            case Match(x, cases):
                return Match(
                    self.expr(x), [Case(self.pattern(c.pattern), self.optional(c.guard), self.block(c.body)) for c in cases]
                )


def module(body: list[Stmt]) -> list[Stmt]:
    return Mangler("").block(body)
