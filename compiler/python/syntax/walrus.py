# SPDX-License-Identifier: MIT
"""Where an assignment expression (`x := e`, PEP 572) may stand (compiler/ocaml/src/syntax/walrus.ml): CPython's symbol table
rejects those that rebind a comprehension's iteration variable, stand in a comprehension's iterable or in a
comprehension of a class body; Snakehead also those in the places it does not support yet (a class body, a default value
and the other expressions of a def's or a class's own line)."""

from __future__ import annotations

from dataclasses import dataclass

from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.pyast import (
    ClassDef,
    Comprehension,
    DictComp,
    Expr,
    FunctionDef,
    GeneratorExp,
    Lambda,
    ListComp,
    Loc,
    Name,
    NamedExpr,
    SetComp,
    SourceError,
    Stmt,
)


@dataclass(eq=False)
class Comp:
    """A comprehension around the expression walked: the names its loops bind, and those a := in it bound, so far."""

    loops: list[str]
    bound: list[str]


@dataclass(eq=False)
class Context:
    comps: list[Comp]  # the innermost last
    in_iter: bool  # inside a comprehension's iterable
    in_class: bool  # a class body's own expression
    refused: str  # a place where Snakehead does not support it yet ("": none)


def syntax_error(loc: Loc, text: str) -> SourceError:
    return SourceError(loc, text + " (CPython's SyntaxError)")


def expr(c: Context, x: Expr) -> None:
    match x.e:
        case NamedExpr(t, v):
            named(c, x.loc, t)
            expr(c, v)
        case Lambda(args, body):
            exprs(Context(c.comps, c.in_iter, c.in_class, "a default value"), args.default_values())
            expr(Context([], c.in_iter, False, ""), body)
        case ListComp(elt, gs) | SetComp(elt, gs) | GeneratorExp(elt, gs):
            comprehension(c, [elt], gs)
        case DictComp(k, v, gs):
            comprehension(c, [k, v], gs)
        case _:
            exprs(c, children(x))


def exprs(c: Context, xs: list[Expr]) -> None:
    for x in xs:
        expr(c, x)


def named(c: Context, loc: Loc, target: Expr) -> None:
    if c.in_iter:
        raise syntax_error(loc, "assignment expression cannot be used in a comprehension iterable expression")
    match target.e:
        case Name("__debug__"):
            raise syntax_error(target.loc, "cannot assign to __debug__")
        case Name(n):
            if any(n in comp.loops for comp in c.comps):
                raise syntax_error(loc, f"assignment expression cannot rebind comprehension iteration variable '{n}'")
            if len(c.comps) > 0:
                c.comps[-1].bound.append(n)
        case _:
            pass
    if c.in_class and len(c.comps) > 0:
        raise syntax_error(loc, "assignment expression within a comprehension cannot be used in a class body")
    if c.refused != "":
        why = "is not supported yet: assign the name in a statement before it"
        raise SourceError(loc, f"an assignment expression (:=) in {c.refused} {why}")


def comprehension(c: Context, elts: list[Expr], gens: list[Comprehension]) -> None:
    """The first iterable is evaluated in the scope around the comprehension; then, in order, each loop's names, its
    conditions and the next loop's iterable; the element last."""
    comp = Comp([], [])
    comps = c.comps + [comp]
    inside = Context(comps, c.in_iter, c.in_class, c.refused)
    for i, g in enumerate(gens):
        expr(Context(c.comps if i == 0 else comps, True, c.in_class, c.refused), g.iter)
        for n in target_names(g.target):
            if n in comp.bound:
                raise syntax_error(g.target.loc, f"comprehension inner loop cannot rebind assignment expression target '{n}'")
            comp.loops.append(n)
        exprs(inside, g.ifs)
    exprs(inside, elts)


def stmt(c: Context, s: Stmt) -> None:
    match s.s:
        case FunctionDef(_, args, body, decorators):
            exprs(refusing(c, "a decorator"), decorators)
            exprs(refusing(c, "a default value"), args.default_values())
            block(Context([], False, False, ""), body)
        case ClassDef(_, bases, keywords, body, decorators):
            exprs(refusing(c, "a decorator"), decorators)
            exprs(refusing(c, "a class's bases"), bases + [k.value for k in keywords])
            block(Context([], False, True, "a class body"), body)
        case _:
            exprs(c, own_exprs(s))
            for b in blocks(s):
                block(c, b)


def refusing(c: Context, where: str) -> Context:
    return Context(c.comps, c.in_iter, c.in_class, where)


def block(c: Context, ss: list[Stmt]) -> None:
    for s in ss:
        stmt(c, s)


def check(body: list[Stmt]) -> None:
    block(Context([], False, False, ""), body)
