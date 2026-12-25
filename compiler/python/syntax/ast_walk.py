# SPDX-License-Identifier: MIT
"""Walking the syntax tree (compiler/ocaml/src/syntax/ast_walk.ml, in part): the children of every node, the names."""

from __future__ import annotations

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
    Compare,
    Comprehension,
    Constant,
    Dict,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FormattedValue,
    GeneratorExp,
    If,
    IfExp,
    JoinedStr,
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
    Name,
    NamedExpr,
    Pattern,
    Raise,
    Return,
    Set,
    SetComp,
    Slice,
    Starred,
    Stmt,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    While,
    With,
    Yield,
    YieldFrom,
)


def present(xs: list[Expr | None]) -> list[Expr]:
    return [x for x in xs if x is not None]


def gen_exprs(gs: list[Comprehension]) -> list[Expr]:
    out: list[Expr] = []
    for g in gs:
        out.append(g.target)
        out.append(g.iter)
        out.extend(g.ifs)
    return out


def children(x: Expr) -> list[Expr]:
    """The expressions directly inside an expression: all of them (a lambda's body and defaults, a comprehension's
    targets, iterables and conditions too), in source order."""
    match x.e:
        case Constant() | Name():
            return []
        case BoolOp(_, xs) | List(xs) | Tuple(xs) | Set(xs) | JoinedStr(xs):
            return xs
        case BinOp(a, _, b) | NamedExpr(a, b) | Subscript(a, b):
            return [a, b]
        case UnaryOp(_, a) | Attribute(a, _) | Starred(a) | YieldFrom(a) | Await(a):
            return [a]
        case IfExp(a, b, c):
            return [a, b, c]
        case Compare(a, _, cs):
            return [a] + cs
        case Call(f, xs, kws):
            return [f] + xs + [k.value for k in kws]
        case FormattedValue(v, _, spec):
            return [v] if spec is None else [v, spec]
        case Yield(value):
            return [] if value is None else [value]
        case Slice(lower, upper, step):
            return present([lower, upper, step])
        case Dict(keys, values):
            return present(keys) + values
        case ListComp(elt, gs) | SetComp(elt, gs) | GeneratorExp(elt, gs):
            return [elt] + gen_exprs(gs)
        case DictComp(k, v, gs):
            return [k, v] + gen_exprs(gs)
        case Lambda(args, body):
            return args.default_values() + [body]


def walrus_in(x: Expr) -> list[str]:
    """The names `:=` binds in an expression, in its own scope: one in a comprehension binds in the scope around it
    (PEP 572), one in a lambda's body does not."""
    match x.e:
        case NamedExpr(Expr(e=Name(n)), v):
            return [n] + walrus_in(v)
        case Lambda(args, _):
            inside = args.default_values()
        case _:
            inside = children(x)
    out: list[str] = []
    for y in inside:
        out.extend(walrus_in(y))
    return out


def pattern_exprs(p: Pattern) -> list[Expr]:
    """The expressions in a pattern: the values compared, mapping keys and the classes of class patterns."""
    out: list[Expr] = []
    inside: list[Pattern] = []
    match p.p:
        case MatchValue(v):
            out.append(v)
        case MatchSequence(ps) | MatchOr(ps):
            inside = ps
        case MatchMapping(keys, ps, _):
            out.extend(keys)
            inside = ps
        case MatchClass(cls, ps, _, kwd):
            out.append(cls)
            inside = ps + kwd
        case MatchAs(q, _):
            if q is not None:
                inside.append(q)
        case _:
            pass
    for part in inside:
        out.extend(pattern_exprs(part))
    return out


def blocks(s: Stmt) -> list[list[Stmt]]:
    """The blocks of a compound statement that run as part of it, in source order; not a nested def's or class's body,
    which is a scope of its own."""
    match s.s:
        case If(_, b, o) | While(_, b, o) | For(_, _, b, o):
            return [b, o]
        case With(_, b):
            return [b]
        case Try(b, hs, o, f):
            return [b] + [h.body for h in hs] + [o, f]
        case Match(_, cases):
            return [c.body for c in cases]
        case _:
            return []


def is_yield(x: Expr | None) -> bool:
    return x is not None and isinstance(x.e, (Yield, YieldFrom))


def contains_yield(body: list[Stmt]) -> bool:
    """Whether a body yields (a generator's), not counting nested definitions."""
    for s in body:
        match s.s:
            case ExprStmt(x) | Assign(_, x) if is_yield(x):
                return True
            case AnnAssign(_, _, v) if is_yield(v):
                return True
            case Return(v) if v is not None and isinstance(v.e, YieldFrom):
                return True
            case _:
                if any(contains_yield(b) for b in blocks(s)):
                    return True
    return False


def yield_in_cleanup(body: list[Stmt]) -> bool:
    """A yield inside a try with a finally block, or inside a with: what dropping the generator unfinished leaves to run."""
    for s in body:
        match s.s:
            case With(_, b):
                if contains_yield(b):
                    return True
            case Try(b, hs, o, final):
                if len(final) > 0 and any(contains_yield(part) for part in [b, o] + [h.body for h in hs]):
                    return True
                if any(yield_in_cleanup(part) for part in blocks(s)):
                    return True
            case _:
                if any(yield_in_cleanup(part) for part in blocks(s)):
                    return True
    return False


def own_exprs(s: Stmt) -> list[Expr]:
    """Every expression a statement evaluates when it runs, not those of its blocks (nor a nested def's or class's, nor
    annotations or del targets); an assignment's value before its targets."""
    match s.s:
        case ExprStmt(x):
            return [x]
        case Assign(ts, v):
            return [v] + ts
        case AugAssign(t, _, v):
            return [t, v]
        case AnnAssign(t, _, value, _):
            return present([value, t])
        case Return(value):
            return present([value])
        case Raise(exc, cause):
            return present([exc, cause])
        case If(c, _, _) | While(c, _, _):
            return [c]
        case For(t, it, _, _):
            return [t, it]
        case With(items, _):
            out: list[Expr] = []
            for i in items:
                out.append(i.context)
                if i.target is not None:
                    out.append(i.target)
            return out
        case Assert(x, msg):
            return present([x, msg])
        case Match(x, cases):
            read = [x]
            for case in cases:
                read.extend(pattern_exprs(case.pattern))
                if case.guard is not None:
                    read.append(case.guard)
            return read
        case _:
            return []


def dotted_name(x: Expr) -> str | None:
    """a.b.c as "a.b.c"."""
    match x.e:
        case Name(n):
            return n
        case Attribute(b, attr):
            before = dotted_name(b)
            return None if before is None else f"{before}.{attr}"
        case _:
            return None


def target_names(x: Expr) -> list[str]:
    """The names an assignment target binds."""
    match x.e:
        case Name(n):
            return [n]
        case Tuple(xs) | List(xs):
            out: list[str] = []
            for y in xs:
                out.extend(target_names(y))
            return out
        case Starred(y):
            return target_names(y)
        case _:
            return []


def annotations_of(a: Arguments) -> list[Expr]:
    return present([x.annotation for x in a.all_args()])
