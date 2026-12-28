# SPDX-License-Identifier: MIT
"""The functions the C++ compiler is told to inline (compiler/ocaml/src/semantic/small.ml): those of at most LIMIT expressions
and statements, the small functions they call counted in, without a loop, a guard or a call of themselves."""

from __future__ import annotations

from hir.callgraph import func_key, meth_key
from hir.hidden import is_hidden
from hir.hir import (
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
    Comp,
    CSuper,
    Expr,
    ForIter,
    ForList,
    ForRange,
    Func,
    Meth,
    Operator,
    Raise,
    Stmt,
    Try,
    While,
    With,
    Yield,
    YieldFrom,
    children,
    stmt_blocks,
    stmt_exprs,
)

LIMIT = 48
CALL_SIZE = 4  # of a call that stays one: its arguments, the test after it


class Large(Exception):
    pass


class Count:
    def __init__(self, generic: bool) -> None:
        self.size = 0
        self.generic = generic  # of a generic function or method

    def add(self, k: int) -> None:
        self.size += k
        if self.size > LIMIT:
            raise Large()


def generic_func(f: Func) -> bool:
    return len(f.tparams) > 0


def generic_meth(m: Meth) -> bool:
    return len(m.tparams) > 0 or len(m.cls.tparams) > 0


class Small:
    def __init__(self, recursive: dict[str, bool]) -> None:
        self.recursive = recursive  # the functions and methods on a cycle of calls (effects.py)
        self.sizes: dict[str, int | None] = {}

    def func(self, f: Func) -> int | None:
        """The function's size, where it is small."""
        if f.host or is_hidden(f.name) or f.generator:
            return None
        return self.body(func_key(f), f.body, generic_func(f))

    def meth(self, m: Meth) -> int | None:
        if m.host or m.is_virtual:
            return None
        return self.body(meth_key(m), m.body, generic_meth(m))

    def body(self, key: str, body: list[Stmt], generic: bool) -> int | None:
        if key in self.sizes:
            return self.sizes[key]
        self.sizes[key] = None
        if key not in self.recursive:
            count = Count(generic)
            try:
                for s in body:
                    self.stmt(s, count)
                self.sizes[key] = count.size
            except Large:
                pass
        return self.sizes[key]

    def called(self, size: int | None, generic: bool, count: Count) -> None:
        # (in code that is not generic a call of generic code counts as a call: whether it is small does not depend on that)
        count.add(CALL_SIZE if size is None or (generic and not count.generic) else size)

    def expr(self, x: Expr, count: Count) -> None:
        count.add(1)
        match x.e:
            case Comp() | Closure():
                raise Large()
            case Call(CFunc(f) | CGeneric(f, _), _):
                self.called(self.func(f), generic_func(f), count)
            case Call(CMethod(m) | CGenericMethod(m, _) | CSuper(m), _) | Operator(m, _, _):
                self.called(self.meth(m), generic_meth(m), count)
            case Call() | CallValue():
                count.add(CALL_SIZE)
            case _:
                pass
        for y in children(x):
            self.expr(y, count)

    def stmt(self, s: Stmt, count: Count) -> None:
        count.add(1)
        match s.s:
            case Raise(Expr(Call(CBuiltin(Builtin("runtime")), []))):
                count.add(CALL_SIZE)
            case While() | ForRange() | ForList() | ForIter() | Try() | With() | Yield() | YieldFrom() | Await() | Raise():
                raise Large()
            case _:
                pass
        for x in stmt_exprs(s):
            self.expr(x, count)
        for b in stmt_blocks(s):
            for t in b:
                self.stmt(t, count)
