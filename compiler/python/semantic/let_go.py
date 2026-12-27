# SPDX-License-Identifier: MIT
"""What a for loop lets go of when it is left (compiler/ocaml/src/semantic/let_go.ml): it closes a generator that the program shows was
made for the loop and is held by nothing else. Any other, which something may go on with, stays open."""

from __future__ import annotations

from hir.hir import (
    Assign,
    AugLocal,
    Await,
    Builtin,
    Call,
    CallValue,
    CBuiltin,
    CFunc,
    CGeneric,
    CGenericMethod,
    Closure,
    CMethod,
    CSuper,
    Expr,
    ForIter,
    ForList,
    ForRange,
    Func,
    IfExp,
    Leaf,
    Local,
    Meth,
    NarrowedAs,
    NotNone,
    Param,
    Program,
    Return,
    Stmt,
    Try,
    Unpack,
    Var,
    With,
    Yield,
    YieldFrom,
    children,
    generic_of,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)


def bound(s: Stmt) -> list[Var]:
    """The variables a statement assigns or deletes itself (Hir.binds)."""
    match s.s:
        case Assign(v, _) | AugLocal(v, _, _) | ForRange(v, _, _, _, _) | ForList(v, _, _) | ForIter(v, _, _):
            return [v]
        case Unpack(vs, _):
            return vs
        case With(_, w, _, _, _) | Yield(_, w) | YieldFrom(_, w) | Await(_, w):
            return [] if w is None else [w]
        case Try(_, hs, _, _):
            return [v for h in hs for v in (h.var, h.unbind) if v is not None]
        case _:
            return []


def add_stmts(body: list[Stmt], comps: bool, out: list[Stmt]) -> None:
    """A block's statements and those nested in them (comps: those of comprehensions too)."""
    for s in body:
        out.append(s)
        for b in sub_blocks(s) if comps else stmt_blocks(s):
            add_stmts(b, comps, out)


def stmts_of(body: list[Stmt], comps: bool) -> list[Stmt]:
    out: list[Stmt] = []
    add_stmts(body, comps, out)
    return out


def add_exprs(x: Expr, out: list[Expr]) -> None:
    out.append(x)
    for y in children(x):
        add_exprs(y, out)


def exprs_of(body: list[Stmt]) -> list[Expr]:
    """Every expression in a block, those inside others and in comprehensions included."""
    out: list[Expr] = []
    for s in stmts_of(body, True):
        for x in stmt_exprs(s):
            add_exprs(x, out)
    return out


def reads(x: Expr, v: Var) -> bool:
    match x.e:
        case Local(w):
            return w.id == v.id
        case _:
            return False


def captured(v: Var, body: list[Stmt]) -> bool:
    """Whether a local def or a lambda in the block names the variable."""
    for x in exprs_of(body):
        match x.e:
            case Closure(f):
                if captured(v, f.body) or any(reads(y, v) for y in exprs_of(f.body)):
                    return True
            case _:
                pass
    return False


class LetGo:
    def __init__(self, p: Program) -> None:
        self.defs: dict[int, Func | None] = {}  # a variable given one local def and nothing else, and that def
        for f in p.functions:
            self.body(f.params, f.body)
        for m in p.methods:
            self.body(m.params, m.body)

    def note(self, v: Var, f: Func | None) -> None:
        self.defs[v.id] = None if v.id in self.defs else f

    def body(self, params: list[Param], body: list[Stmt]) -> None:
        for q in params:
            self.note(q.var, None)
        for s in stmts_of(body, True):
            f: Func | None = None
            match s.s:
                case Assign(_, x):
                    match x.e:
                        case Closure(g):
                            f = g
                        case _:
                            pass
                case _:
                    pass
            for v in bound(s):
                self.note(v, f)

    def made(self, x: Expr) -> bool:
        """Does evaluating x make the iterator it gives, held by nothing else?"""
        return self.expr([], x)

    def expr(self, seen: list[str], x: Expr) -> bool:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                return self.func(seen, f)
            case CallValue(c, _):
                match c.e:
                    case Closure(g):
                        return self.func(seen, g)
                    case Local(v):
                        d = self.defs.get(v.id)
                        return d is not None and self.func(seen, d)
                    case _:
                        return False
            case Call(CMethod(m) | CGenericMethod(m, _), _):
                return self.meths(seen, m)
            case Call(CSuper(m), _):
                return self.meth(seen, m)
            case Call(CBuiltin(Builtin("iterator_op", name)), _):
                return name != "borrow"
            case IfExp(_, a, b):
                return self.expr(seen, a) and self.expr(seen, b)
            case NotNone(y, _) | NarrowedAs(y):
                return self.expr(seen, y)
            case Leaf("none"):
                return True
            case _:
                return False

    def func(self, seen: list[str], f: Func) -> bool:
        key = f"f{f.index}"
        return f.generator or key in seen or self.returned([key, *seen], f.params, f.body)

    def meth(self, seen: list[str], m: Meth) -> bool:
        key = f"m{m.index}"
        return generic_of(m.cls).kind != "protocol" and (key in seen or self.returned([key, *seen], m.params, m.body))

    def meths(self, seen: list[str], m: Meth) -> bool:
        return self.meth(seen, m) and all(self.meths(seen, o) for o in m.overrides)

    def returned(self, seen: list[str], params: list[Param], body: list[Stmt]) -> bool:
        """Every return gives one made here: at the return, or into a local that is only returned, or resumed."""
        for s in stmts_of(body, False):
            match s.s:
                case Return(x) if x is not None:
                    match x.e:
                        case Local(v):
                            if not self.kept_only_by(seen, params, body, v):
                                return False
                        case _:
                            if not self.expr(seen, x):
                                return False
                case _:
                    pass
        return len(body) > 0

    def kept_only_by(self, seen: list[str], params: list[Param], body: list[Stmt], v: Var) -> bool:
        if v.is_global or v.boxed or any(q.var.id == v.id for q in params) or captured(v, body):
            return False
        given = False
        uses = 0
        for s in stmts_of(body, True):
            match s.s:
                case Assign(w, x) if w.id == v.id:
                    given = True
                    if not self.expr(seen, x):
                        return False
                case Return(r) if r is not None and reads(r, v):
                    uses -= 1
                case _:
                    if any(w.id == v.id for w in bound(s)):
                        return False
        for y in exprs_of(body):
            if reads(y, v):
                uses += 1
            else:
                match y.e:
                    case Call(CBuiltin(Builtin("generator_op")), args) if len(args) > 0 and reads(args[0], v):
                        uses -= 1
                    case _:
                        pass
        return given and uses == 0
