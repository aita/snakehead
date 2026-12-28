# SPDX-License-Identifier: MIT
"""What dynamic code's names are where CPython decides by a whole text, and not by what ran (compiler/ocaml/src/syntax/early_names.ml):
an except clause's `as` name that something outside the clause says, and a built-in's name that the module's top gives another
value."""

from __future__ import annotations

from collections.abc import Callable

from syntax.ast_names import assigned_names, handler_names, outer_names
from syntax.ast_walk import blocks, children, own_exprs, present
from syntax.pyast import (
    Arguments,
    ClassDef,
    Delete,
    Expr,
    FunctionDef,
    Global,
    Import,
    ImportFrom,
    Name,
    Stmt,
    Try,
)


def add_names(x: Expr, names: set[str]) -> None:
    match x.e:
        case Name(n):
            names.add(n)
        case _:
            pass
    for y in children(x):
        add_names(y, names)


def evaluated(s: Stmt) -> set[str]:
    """The names in what a statement of its own evaluates or takes apart, without its blocks; a def's or class's body is not among it."""
    xs = own_exprs(s)
    match s.s:
        case Delete(ts):
            xs = xs + ts
        case FunctionDef() as f:
            xs = xs + f.decorators + f.args.defaults + present(f.args.kw_defaults)
        case ClassDef() as c:
            xs = xs + c.decorators + c.bases + [k.value for k in c.keywords]
        case Try(_, hs, _, _):
            xs = xs + present([h.type for h in hs])
        case _:
            pass
    names: set[str] = set()
    for x in xs:
        add_names(x, names)
    return names


def said(clauses: bool, ss: list[Stmt]) -> set[str]:
    """Every name that a body says, those of the defs and classes in it too; `clauses`: leaves an except clause's own name out."""
    names: set[str] = set()
    for s in ss:
        names |= evaluated(s)
        match s.s:
            case FunctionDef() as f:
                names |= said(clauses, f.body)
            case ClassDef() as c:
                names |= said(clauses, c.body)
            case Try(body, hs, orelse, final):
                names |= said(clauses, body + orelse + final)
                for h in hs:
                    inner = said(clauses, h.body)
                    if clauses and h.name is not None and not binds_clause(h.body, h.name):
                        # (a clause inside this one that has the name too unbinds it for the rest of this one)
                        inner.discard(h.name)
                    names |= inner
            case _:
                for b in blocks(s):
                    names |= said(clauses, b)
    return names


def binds_clause(ss: list[Stmt], n: str) -> bool:
    names: dict[str, bool] = {}
    handler_names(ss, names)
    return n in names


def parameters(a: Arguments) -> set[str]:
    return {p.name for p in a.all_args()}


def clause_names(f: FunctionDef) -> list[str]:
    """The except clauses' `as` names of a function that something outside the clause says: its own, and no parameter's."""
    clauses: dict[str, bool] = {}
    handler_names(f.body, clauses)
    if len(clauses) == 0:
        return []
    outer: dict[str, bool] = {}
    outer_names(f.body, outer)
    names = said(True, f.body)
    params = parameters(f.args)
    return sorted([n for n in clauses if n in names and n not in outer and n not in params])


def global_names(ss: list[Stmt], names: set[str]) -> None:
    for s in ss:
        match s.s:
            case Global(ns):
                names |= set(ns)
            case _:
                for b in blocks(s):
                    global_names(b, names)


def free(ss: list[Stmt]) -> set[str]:
    """The names that the defs and classes among these say and do not bind themselves."""
    names: set[str] = set()
    for s in ss:
        match s.s:
            case FunctionDef() as f:
                outer: set[str] = set()
                global_names(f.body, outer)
                own = ({n for n in assigned_names(f.body)} | parameters(f.args)) - outer
                names |= evaluated(s) | (said(False, f.body) - own)
            case ClassDef() as c:
                names |= evaluated(s) | free(c.body)
            case _:
                names |= said(False, [s])
    return names


def import_names(s: Stmt) -> list[str]:
    match s.s:
        case Import(als):
            return [a.name.partition(".")[0] if a.asname is None else a.asname for a in als]
        case ImportFrom(_, als, _):
            return [a.name if a.asname is None else a.asname for a in als if a.name != "*"]
        case _:
            return []


def def_name(s: Stmt) -> str:
    """The name of a def or a class, or ""."""
    match s.s:
        case FunctionDef(name) | ClassDef(name):
            return name
        case _:
            return ""


def built_ins_first(known: Callable[[str], bool], ss: list[Stmt]) -> list[str]:
    """The built-ins that a module's top gives another value (`tuple = int`) after it may have run a function of the module that
    names them, or has named them itself: until then CPython finds the built-in. `known`: those that can be asked for."""
    assigned: list[list[str]] = []
    for s in ss:
        plain = def_name(s) == "" and len(import_names(s)) == 0
        assigned.append([n for n in assigned_names([s]) if known(n)] if plain else [])
    if all(len(ns) == 0 for ns in assigned):
        return []
    defs = [s for s in ss if def_name(s) != ""]
    own = {def_name(s) for s in defs}
    in_defs = free(defs)
    elsewhere: set[str] = set(own)   # (a def or an import of the name: as it is)
    for s in ss:
        elsewhere |= set(import_names(s))
    ran: set[str] = set()
    out: set[str] = set()
    for s, ns in zip(ss, assigned):
        ran |= evaluated(s) if def_name(s) != "" else said(False, [s])
        may_run = len(own & ran) > 0
        for n in ns:
            if n not in elsewhere and (n in ran or (may_run and n in in_defs)):
                out.add(n)
    return sorted(out)
