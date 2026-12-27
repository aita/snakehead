# SPDX-License-Identifier: MIT
"""Which names a body binds (compiler/ocaml/src/syntax/ast_walk.ml, in part)."""

from __future__ import annotations

from syntax.ast_walk import blocks, children, own_exprs, target_names, walrus_in
from syntax.pyast import (
    AnnAssign,
    Assign,
    AugAssign,
    Call,
    Compare,
    Constant,
    Delete,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Global,
    If,
    Lambda,
    ListComp,
    Match,
    MatchAs,
    MatchClass,
    MatchMapping,
    MatchOr,
    MatchSequence,
    MatchStar,
    Name,
    NamedExpr,
    Nonlocal,
    Pattern,
    SetComp,
    Stmt,
    Try,
    With,
)

Names = dict[str, bool]


def add_all(names: Names, ns: list[str]) -> None:
    for n in ns:
        names[n] = True


def pattern_names(p: Pattern) -> list[str]:
    """The names a pattern binds, in source order."""
    inside: list[Pattern] = []
    last: str | None = None
    match p.p:
        case MatchSequence(ps) | MatchOr(ps):
            inside = ps
        case MatchMapping(_, ps, rest):
            inside = ps
            last = rest
        case MatchClass(_, ps, _, kwd):
            inside = ps + kwd
        case MatchStar(name):
            last = name
        case MatchAs(q, name):
            if q is not None:
                inside.append(q)
            last = name
        case _:
            pass
    out: list[str] = []
    for part in inside:
        out.extend(pattern_names(part))
    if last is not None:
        out.append(last)
    return out


def assigned_names(ss: list[Stmt]) -> Names:
    """The names a body assigns (targets, defs, loop and with variables, `:=` targets) or unbinds (`del n`), its
    blocks included."""
    names: Names = {}
    assigned(ss, names)
    return names


def assigned(ss: list[Stmt], names: Names) -> None:
    for s in ss:
        match s.s:
            case Assign(ts, _):
                for t in ts:
                    add_all(names, target_names(t))
            case AnnAssign(t) | AugAssign(t) | For(t):
                add_all(names, target_names(t))
            case FunctionDef(name):
                names[name] = True
            case Delete(ts):
                for t in ts:
                    add_all(names, target_names(t))
            case With(items, _):
                for i in items:
                    if i.target is not None:
                        add_all(names, target_names(i.target))
            case Match(_, cases):
                for c in cases:
                    add_all(names, pattern_names(c.pattern))
            case _:
                pass
        for x in own_exprs(s):
            add_all(names, walrus_in(x))
        for b in blocks(s):
            assigned(b, names)


def walrus_count(name: str, x: Expr) -> int:
    """How often `:=` binds a name in an expression's own scope: one in a comprehension counts twice."""
    times = 1
    n = 0
    match x.e:
        case NamedExpr(Expr(e=Name(bound)), v):
            return (1 if bound == name else 0) + walrus_count(name, v)
        case Lambda(args, _):
            inside = args.default_values()
        case ListComp() | SetComp() | DictComp() | GeneratorExp():
            times = 2
            inside = children(x)
        case _:
            inside = children(x)
    for y in inside:
        n += walrus_count(name, y)
    return times * n


def binding_sites(ss: list[Stmt], name: str) -> int:
    """How many places of a body bind the name, its blocks included."""
    n = 0
    for s in ss:
        for x in own_exprs(s):
            n += walrus_count(name, x)
        match s.s:
            case Assign(ts, _):
                for t in ts:
                    n += target_names(t).count(name)
            case AnnAssign(t) | AugAssign(t) | For(t):
                n += target_names(t).count(name)
            case FunctionDef(defined):
                n += 1 if defined == name else 0
            case With(items, _):
                for i in items:
                    if i.target is not None:
                        n += target_names(i.target).count(name)
            case Try(_, hs):
                for h in hs:
                    n += 1 if h.name == name else 0
            case Match(_, cases):
                for c in cases:
                    n += 1 if name in pattern_names(c.pattern) else 0
            case _:
                pass
        for b in blocks(s):
            n += binding_sites(b, name)
    return n


def outer_names(ss: list[Stmt], names: Names) -> None:
    """The `nonlocal` and `global` names of a function's own statements."""
    for s in ss:
        match s.s:
            case Nonlocal(ns) | Global(ns):
                add_all(names, ns)
            case _:
                pass
        for b in blocks(s):
            outer_names(b, names)


def handler_names(ss: list[Stmt], names: Names) -> None:
    """The names an except clause binds in a function's own body."""
    for s in ss:
        match s.s:
            case Try(_, hs):
                for h in hs:
                    if h.name is not None:
                        names[h.name] = True
            case _:
                pass
        for b in blocks(s):
            handler_names(b, names)


def scope_bindings(f: FunctionDef) -> list[str]:
    """The names of a function's own scope."""
    names = assigned_names(f.body)
    handler_names(f.body, names)
    for a in f.args.all_args():
        names[a.name] = True
    outer: Names = {}
    outer_names(f.body, outer)
    return [n for n in names if n not in outer]


def main_guard(s: Stmt) -> str:
    """The function `if __name__ == "__main__": main()` calls, or ""."""
    match s.s:
        case If(
            Expr(e=Compare(Expr(e=Name("__name__")), ["Eq"], [Expr(e=Constant("str", b"__main__"))])),
            [Stmt(s=ExprStmt(Expr(e=Call(Expr(e=Name(main)), [], []))))],
            [],
        ):
            return main
        case _:
            return ""
