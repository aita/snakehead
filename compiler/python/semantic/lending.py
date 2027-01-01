# SPDX-License-Identifier: MIT
"""The parameters that only ever lend a function value to the call they are of (find_lending of
compiler/ocaml/src/semantic/closure_frames.ml): every use of one is a call of it, a function of the program it is given to in turn,
or a capture by a closure of which the same is true. So whoever made the value, or was given it, is below on the stack while it is
called through the parameter."""

from __future__ import annotations

from hir.hir import (
    Assign,
    Call,
    CallValue,
    CFunc,
    CGeneric,
    Closure,
    Comp,
    Expr,
    Func,
    Local,
    Meth,
    Program,
    Stmt,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TInt,
    TList,
    TNone,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    Ty,
    Var,
    Widen,
    children,
    stmt_blocks,
    stmt_exprs,
)


def frame_field(p: Program, t: Ty) -> bool:
    """A field type that a frame can hold: its C++ type has no destructor."""
    match t:
        case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TArray() | TNone() | TEnum() | TFixed():
            return True
        case TList() | TTupleOf() | TDict() | TDictView() | TSet() | TFrozenSet() | TFunc() | TOptional() | TAny():
            return True
        case TClass(i):
            c = p.classes[i]
            return not c.value or all(frame_field(p, f.ty) for f in c.fields)
        case _:
            return False


def borrows(f: Func) -> bool:
    """A function whose parameters may hold a closure: one with a body here, that runs before the call of it ends."""
    return not f.host and not f.generator and len(f.instances) == 0


class Lending:
    """What holds a function value is a variable by its id, or a closure by the complement of its number."""

    def __init__(self, program: Program, funcs: list[Func], meths: list[Meth]) -> None:
        self.program = program
        self.known = {f.index for f in funcs}
        self.closures = 0
        self.held_by: dict[int, list[int]] = {}  # what flows into a holder: it escapes where the holder does
        self.escaped: set[int] = set()
        self.params: list[int] = []
        self.ids: set[int] = set()
        for f in funcs:
            self.function(f)
        for f in funcs:
            for _, g in f.instances:
                self.function(g)
        for m in meths:
            for q in m.params:
                self.params.append(q.var.id)
                self.escaped.add(q.var.id)
            self.block(m.body, False)
        work = sorted(self.escaped)
        while len(work) > 0:
            for h in self.held_by.get(work.pop(), []):
                if h not in self.escaped:
                    self.escaped.add(h)
                    work.append(h)
        self.ids = {v for v in self.params if v not in self.escaped}

    def function(self, f: Func) -> None:
        for q in f.params:
            self.params.append(q.var.id)
            if not borrows(f):
                self.escaped.add(q.var.id)
        self.block(f.body, f.generator)

    def plain(self, t: Ty) -> bool:
        match t:
            case TTuple(ts) | TUnion(ts):
                return all(self.plain(u) for u in ts)
            case _:
                return frame_field(self.program, t)

    def flow(self, held: int, holder: int) -> None:
        self.held_by.setdefault(holder, []).append(held)

    def closure(self, f: Func, heap: bool) -> int:
        c = ~self.closures
        self.closures += 1
        if heap or f.index not in self.known or not all(v.boxed or self.plain(v.ty) for v in f.captures):
            self.escaped.add(c)
        for v in f.captures:
            self.flow(v.id, c)
        return c

    def held(self, x: Expr, heap: bool) -> int | None:
        """A value that may be a closure, where what then holds it is known."""
        match x.e:
            case Local(v) if own(v):
                return v.id
            case Closure(f):
                return self.closure(f, heap)
            case Widen(y) if isinstance(y.ty, TFunc):
                return self.held(y, heap)
            case _:
                return None

    def expr(self, x: Expr, heap: bool) -> None:
        match x.e:
            case Local(v):
                self.escaped.add(v.id)
            case Closure(f):
                self.escaped.add(self.closure(f, heap))
            case CallValue(called, args):
                if not isinstance(called.e, Local):
                    self.expr(called, heap)
                for y in args:
                    self.expr(y, heap)
            case Call(CFunc(f) | CGeneric(f, _), args) if borrows(f) and len(args) == len(f.params):
                for y, q in zip(args, f.params):
                    h = self.held(y, heap) if function_value(y.ty) else None
                    if h is None:
                        self.expr(y, heap)
                    else:
                        self.flow(h, q.var.id)
            case Comp(body, v):
                self.escaped.add(v.id)
                self.block(body, heap)
            case Test("is_none", Expr(e=Local())):
                pass
            case _:
                for y in children(x):
                    self.expr(y, heap)

    def block(self, body: list[Stmt], heap: bool) -> None:
        for s in body:
            match s.s:
                case Assign(v, Expr(e=Closure(f))) if own(v):
                    self.flow(self.closure(f, heap), v.id)
                case Assign(v, Expr(e=Local(w))) if own(v) and own(w):
                    self.flow(w.id, v.id)
                case _:
                    for x in stmt_exprs(s):
                        self.expr(x, heap)
            for b in stmt_blocks(s):
                self.block(b, heap)


def own(v: Var) -> bool:
    return not v.boxed and not v.is_global


def function_value(t: Ty) -> bool:
    return isinstance(t, TFunc) or (isinstance(t, TOptional) and isinstance(t.item, TFunc))
