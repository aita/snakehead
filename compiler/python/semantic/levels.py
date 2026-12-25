# SPDX-License-Identifier: MIT
"""The side-effect levels of calls, expressions and bodies, which the lowering's evaluation order reads
(compiler/ocaml/src/semantic/levels.ml): a fixed point over the program's functions and methods."""

from __future__ import annotations

from hir.callgraph import Worklist, components, func_key, meth_key, nothing
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Chain,
    Closure,
    Cls,
    CMethod,
    Comp,
    Compare,
    CSuper,
    Expr,
    ExprStmt,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    If,
    Index,
    Meth,
    Operator,
    Raise,
    Return,
    SetField,
    SetIndex,
    Stmt,
    TArray,
    TByteArray,
    TDict,
    TFrozenSet,
    TFunc,
    TList,
    Try,
    TSet,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
    children,
    ctor_meth,
    is_default_text,
    stmt_exprs,
    str_method,
    sub_blocks,
)
from semantic.effects import KEY_DUNDERS, TEXT_DUNDERS, Effects, chain_dunders, compare_dunders
from semantic.texts import is_log_call
from semantic.unset import is_self

PURE = 0
ORDERED = 1  # output, the random stream: their order among themselves matters
HEAP = 2  # writes state other code can see, or runs code that might


def key_post_init(m: Meth) -> str:
    """A __post_init__ run by the generated __init__, on the object under construction."""
    return meth_key(m) + "#init"


def rebinds(v: Var) -> bool:
    """A module variable some function rebinds: a call of what writes it can change a read of it."""
    return v.is_global and v.rebound


class Body:
    """A body that raises a level, and whether it is an __init__'s (whose writes to the new object do not count)."""

    def __init__(self, body: list[Stmt], init: bool) -> None:
        self.body = body
        self.init = init


class Levels:
    """The levels, by func_key, meth_key and key_post_init. `effects` has run."""

    def __init__(self, effects: Effects) -> None:
        self.effects = effects
        self.of: dict[str, int] = {}
        self.settled: dict[int, int] = {}  # the expressions' once run() is done, by id()
        self.done = False

    # -- what the runtime calls --

    def methods_of(self, names: list[str], cs: list[Cls]) -> list[Meth]:
        return [m for c in cs for n in names for m in self.effects.runtime_dunder(c, n)]

    def of_value(self, names: list[str], x: Expr) -> list[Meth]:
        return self.methods_of(names, self.effects.classes_for(names, x.ty))

    def compared(self, names: list[str], x: Expr) -> list[Meth]:
        return self.of_value(names, x) + self.methods_of(["__hash__"], self.effects.hashed_in(x.ty))

    def runtime_methods(self, x: Expr) -> list[Meth]:
        """The program's methods that the runtime itself calls to evaluate x, its parts apart."""
        match x.e:
            case Compare("in" | "not_in", a, b):
                return self.of_value(KEY_DUNDERS, a) + self.compared(["__eq__"], b)
            case Compare("is" | "is_not", _, _):
                return []
            case Compare(op, a, b):
                return self.compared(compare_dunders(op, a), a) + self.compared(compare_dunders(op, b), b)
            case Chain(xs, ops):
                return [m for y in xs for m in self.compared(chain_dunders(ops), y)]
            case Index(Expr(ty=TDict()), k):
                return self.of_value(KEY_DUNDERS, k)
            case Arith(_, Expr(ty=TSet() | TFrozenSet() | TDict()) as a, _):
                return self.methods_of(KEY_DUNDERS, self.effects.hashed_in(a.ty))
            case Call(CBuiltin(Builtin("print" | "str" | "repr")), xs) | Format(xs):
                return [m for y in xs for m in self.of_value(TEXT_DUNDERS, y)]
            case Call(CBuiltin(log), xs) if is_log_call(log):
                return [m for y in xs for m in self.of_value(TEXT_DUNDERS, y)] + self.effects.texts.logged(x)
            case Call(CBuiltin(), xs):  # (its result too: a set it makes)
                return [m for y in [x] + xs for m in self.of_value(KEY_DUNDERS, y)]
            case _:
                return []

    # -- the levels --

    def func(self, f: Func) -> int:
        return HEAP if f.host else self.of.get(func_key(f), HEAP)

    def meth(self, m: Meth) -> int:
        return self.of.get(meth_key(m), HEAP)

    def virtual(self, m: Meth) -> int:
        if len(m.overrides) > 0:
            return HEAP  # any override may run
        if is_default_text(m):
            # a default __str__: what repr() is; a default __format__: its class's __str__
            s = None if m.cls.dstr is m else str_method(m.cls)
            return PURE if s is None else self.virtual(s)
        return self.meth(m)

    def constructor(self, c: Cls) -> int:
        m = ctor_meth(c)
        if m is None:
            return PURE
        return self.of.get(key_post_init(m), HEAP) if m.name == "__post_init__" else self.meth(m)

    def callee(self, c: Callee) -> int:
        match c:
            case CBuiltin(b):
                return b.level
            case CFunc(f) | CGeneric(f, _):
                return self.func(f)
            case CMethod(m):
                return self.virtual(m)
            case CGenericMethod(m, _) | CSuper(m):
                return self.meth(m)
            case CCtor(k):
                return self.constructor(k)

    def exprs(self, xs: list[Expr]) -> int:
        level = PURE
        for x in xs:
            if level == HEAP:
                break
            level = max(level, self.expr(x))
        return level

    def expr(self, x: Expr) -> int:
        if self.done and id(x) in self.settled:
            return self.settled[id(x)]
        level = self.written(x)
        for m in self.runtime_methods(x) if level < HEAP else []:
            level = max(level, self.virtual(m))
        if self.done:
            self.settled[id(x)] = level
        return level

    def written(self, x: Expr) -> int:
        match x.e:
            case Call(CBuiltin(), xs) if any(isinstance(y.ty, TFunc) for y in xs):
                return HEAP  # a key function: whatever it does
            case Call(CBuiltin(), _) if len(self.effects.texts.of(x)) > 0:
                return HEAP  # a __str__ of the program's
            case Call(c, xs):
                return max(self.callee(c), self.exprs(xs))
            case Operator(m, a, b):
                return max(self.virtual(m), self.exprs([a, b]))
            case CallValue() | Closure() | Comp():
                return HEAP
            case _:
                return self.exprs(children(x))

    def body(self, b: list[Stmt], init: bool) -> int:
        level = PURE
        for s in b:
            if level == HEAP:
                break
            level = max(level, self.stmt(s, init))
        return level

    def stmt(self, s: Stmt, init: bool) -> int:
        match s.s:
            case AugLocal(v, _, _) if isinstance(v.ty, (TList, TDict, TSet, TByteArray, TArray)):
                return HEAP  # the container itself, which other names may hold
            case Assign(v, _) | AugLocal(v, _, _) | ForRange(v) | ForList(v) | ForIter(v) if rebinds(v):
                return HEAP
            case Unpack(vs, _) if any(rebinds(v) for v in vs):
                return HEAP
            case SetField(o, x) if init and is_self(o):
                return self.expr(x)
            case SetField() | AugField() | SetIndex() | AugIndex() | YieldFrom() | Await() | Raise() | Try() | With():
                return HEAP
            case If(c, a, b):
                return max(self.expr(c), self.body(a, init), self.body(b, init))
            case While(c, b):
                return max(self.expr(c), self.body(b, init))
            case ForRange(_, x, y, _, b):
                return max(self.expr(x), self.expr(y), self.body(b, init))
            case ForList(_, x, b) | ForIter(_, x, b):
                return max(self.expr(x), self.body(b, init))
            case BaseInit(m, xs):
                return max(self.virtual(m), self.exprs(xs))
            case Assign() | AugLocal() | Unpack() | ExprStmt() | Yield() | Return():
                return self.exprs(stmt_exprs(s))
            case _:
                return PURE

    # -- the fixed point --

    def meth_reads(self, m: Meth, out: dict[str, bool]) -> None:
        out[meth_key(m)] = True
        if is_default_text(m):
            s = str_method(m.cls)
            if s is not None:
                out[meth_key(s)] = True

    def expr_reads(self, x: Expr, out: dict[str, bool]) -> None:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                out[func_key(f)] = True
            case Call(CMethod(m) | CGenericMethod(m, _) | CSuper(m), _) | Operator(m, _, _):
                self.meth_reads(m, out)
            case Call(CCtor(c), _):
                made = ctor_meth(c)
                if made is not None and made.name == "__post_init__":
                    out[key_post_init(made)] = True
                elif made is not None:
                    self.meth_reads(made, out)
            case _:
                pass
        for r in self.runtime_methods(x):
            self.meth_reads(r, out)
        for y in children(x):
            self.expr_reads(y, out)

    def reads(self, body: list[Stmt], out: dict[str, bool]) -> None:
        """The keys of the levels a body's level reads (more do no harm: it is only evaluated again)."""
        for s in body:
            match s.s:
                case BaseInit(m, _):
                    self.meth_reads(m, out)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.expr_reads(x, out)
            for b in sub_blocks(s):
                self.reads(b, out)

    def run(self) -> None:
        """The least levels from PURE (a generator: HEAP), each raised to its bodies', callees first."""
        ids: dict[str, int] = {}
        keys: list[str] = []
        bodies: list[list[Body]] = []

        def add(key: str, start: int, body: Body | None) -> None:
            if key not in ids:
                ids[key] = len(keys)
                keys.append(key)
                bodies.append([])
                self.of[key] = start
            if body is not None:
                bodies[ids[key]].append(body)

        for m in self.effects.program.modules:
            for f in m.funcs:
                add(func_key(f), HEAP if f.generator else PURE, None if f.generator else Body(f.body, False))
        for me in self.effects.meths:
            add(meth_key(me), PURE, Body(me.body, me.name == "__init__"))
        for me in self.effects.meths:
            if me.name == "__post_init__":
                add(key_post_init(me), PURE, Body(me.body, True))
        succ: list[list[int]] = []
        for bs in bodies:
            read: dict[str, bool] = {}
            for b in bs:
                self.reads(b.body, read)
            succ.append(sorted([ids[k] for k in read if k in ids]))
        order = [i for part in components(succ) for i in part]
        position = [0] * len(keys)
        for p, i in enumerate(order):
            position[i] = p
        readers: list[list[int]] = [[] for _ in keys]
        for i, js in enumerate(succ):
            for j in js:
                readers[position[j]].append(position[i])
        work = Worklist(len(keys))

        def evaluate(p: int) -> None:
            key = keys[order[p]]
            level = PURE
            for b in bodies[order[p]]:
                level = max(level, self.body(b.body, b.init))
            if level > self.of[key]:
                self.of[key] = level
                for r in readers[p]:
                    work.dirty(r)

        work.run(nothing, evaluate)
        self.done = True
