# SPDX-License-Identifier: MIT
"""Which reads of dynamic code's locals may come before their first assignment (semantic/defassign.ml): the VM checks
those. Typed code's are errors, which the checker reported; the messages are not ported.

A match statement's flag ($matched_...: whether a case that is no `elif` has matched) is followed through the paths, so
that a match whose every case assigns a name is seen to. The flag of a loop with an else ($broke...) likewise: after the
loop what every break's path has assigned is, where the flag says that a break ended it."""

from __future__ import annotations

from dataclasses import dataclass

from hir.hir import (
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoolOp,
    Builtin,
    Call,
    CallValue,
    CBuiltin,
    CFunc,
    CGeneric,
    Chain,
    Closure,
    Comp,
    Expr,
    ExprStmt,
    ForIter,
    ForList,
    ForRange,
    If,
    IfExp,
    Leaf,
    Local,
    Meth,
    Not,
    Param,
    Program,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    TAny,
    TBool,
    Test,
    Try,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
    children,
    exit_returns_truth,
    stmt_blocks,
    stmt_exprs,
)


@dataclass(frozen=True)
class Flag:
    var: int
    value: bool


@dataclass
class Path:
    """The paths reaching a point with these flags known: the locals assigned on all of them, a bit each."""

    assigned: int
    flags: list[Flag]


# The paths reaching a point, one for each valuation of the flags; none: it is unreachable
State = list[Path]


def normalise(st: State) -> State:
    out: State = []
    for p in st:
        same = [q for q in out if q.flags == p.flags]
        if len(same) > 0:
            same[0].assigned &= p.assigned
        else:
            out.append(Path(p.assigned, p.flags))
    return out


def everywhere(st: State) -> int:
    """What every path has assigned."""
    if len(st) == 0:
        return 0
    out = st[0].assigned
    for p in st:
        out &= p.assigned
    return out


def without(st: State, bits: int) -> State:
    return [Path(p.assigned & ~bits, p.flags) for p in st]


def plus(st: State, bits: int) -> State:
    return [Path(p.assigned | bits, p.flags) for p in st]


def is_broke(v: Var) -> bool:
    return v.name.startswith("$broke") and v.name[6:7].isdigit()


def is_flag(v: Var) -> bool:
    return v.name.startswith("$matched_") or is_broke(v)


def flag_value(p: Path, v: Var) -> bool | None:
    for f in p.flags:
        if f.var == v.id:
            return f.value
    return None


def drop_flag(flags: list[Flag], v: Var) -> list[Flag]:
    return [f for f in flags if f.var != v.id]


def flag_test(x: Expr) -> tuple[Var, bool] | None:
    """`if matched:` or `if not matched:` of a flag: the flag, and whether it is tested as it is."""
    match x.e:
        case Local(v) if is_flag(v):
            return (v, True)
        case Not(Expr(e=Local(v))) if is_flag(v):
            return (v, False)
        case _:
            return None


def breaks(body: list[Stmt]) -> bool:
    """A break that leaves this loop (not one of a nested loop)."""
    for s in body:
        match s.s:
            case Simple("break"):
                return True
            case While() | ForRange() | ForList() | ForIter():
                pass
            case _:
                if any(breaks(b) for b in stmt_blocks(s)):
                    return True
    return False


def jumps(s: Stmt) -> bool:
    match s.s:
        case Simple("break" | "continue") | Return():
            return True
        case _:
            return any(jumps(t) for b in stmt_blocks(s) for t in b)


def leaves_only(breaking: bool, body: list[Stmt]) -> bool:
    """Whether a clause only leaves the function or the loop."""
    if len(body) == 0 or any(jumps(s) for s in body[:-1]):
        return False
    match body[-1].s:
        case Return() | Raise():
            return True
        case Simple("break"):
            return not breaking
        case _:
            return False


def unbinds(leaving: bool, breaking: bool, body: list[Stmt], out: list[Var]) -> None:
    """The locals the except clauses of a body unbind at their ends, for the paths that do not run through the body once
    from its start to its end. `leaving`: a clause that only leaves the function or the loop counts too; `breaking`:
    one that breaks the loop does."""
    for s in body:
        match s.s:
            case Try(b, hs, o, f):
                # a clause that ends in a return may still raise, to a handler or a with around it
                unbinds(leaving or len(hs) > 0, breaking, b, out)
                for h in hs:
                    v = h.unbind
                    if v is not None and (leaving or not leaves_only(breaking, h.body)):
                        out.append(v)
                    unbinds(leaving, breaking, h.body, out)
                unbinds(leaving, breaking, o, out)
                unbinds(leaving, breaking, f, out)
            case With(_, _, _, _, b):
                unbinds(True, False, b, out)
            case Assign(v, x) if is_unbound_value(x):  # `del v`
                out.append(v)
            case While() | ForRange() | ForList() | ForIter():
                # a break in a nested loop leaves that one
                for b in stmt_blocks(s):
                    unbinds(leaving, True, b, out)
            case _:
                for b in stmt_blocks(s):
                    unbinds(leaving, breaking, b, out)


def ordered(xs: list[Expr], order: list[int]) -> list[Expr]:
    first = [i for i in order if 0 <= i < len(xs)]
    return [xs[i] for i in first] + [x for i, x in enumerate(xs) if i not in first]


def operands(x: Expr) -> list[Expr]:
    """An expression's, in the order they run (Hir.evaluated)."""
    match x.e:
        case Call(_, xs, order):
            return ordered(xs, order)
        case CallValue(called, xs, order):
            return [called] + ordered(xs, order)
        case _:
            return children(x)


def is_unbound_value(x: Expr) -> bool:
    """Dynamic code's first value of a local, which is no assignment."""
    match x.e:
        case Call(CBuiltin(Builtin("dynamic", "builtin:unbound")), []):
            return True
        case _:
            return False


def is_bool_type(x: Expr) -> bool:
    return x.ty == TBool()


class Unbound:
    def __init__(self) -> None:
        self.reads: dict[tuple[int, int, int], bool] = {}  # by the variable and the place; true: a free variable
        self.maybe_free: dict[int, bool] = {}  # the locals a closure may read while they are unbound
        self.bits: dict[int, int] = {}  # the function's locals
        self.captured = 0
        self.unbound_first: dict[int, bool] = {}  # the module variables that a module's top declares unbound, while it is read
        self.at_breaks: State = []

    def bit(self, v: Var) -> int:
        known = self.bits.get(v.id)
        if known is not None:
            return known
        b = 1 << len(self.bits)
        self.bits[v.id] = b
        return b

    def read(self, assigned: int, v: Var, x: Expr) -> None:
        if not v.is_global:
            # (one with a hint has a flag beside it, which its reads test: semantic/unset_locals.ml)
            if v.ty == TAny() and assigned & self.bit(v) == 0:
                self.reads[(v.id, x.line, x.col)] = self.captured & self.bit(v) != 0
        elif v.id in self.unbound_first and v.ty == TAny() and assigned & self.bit(v) == 0:
            self.reads[(v.id, x.line, x.col)] = True

    # -- expressions: the locals assigned after one, given those before it --

    def expr(self, assigned: int, x: Expr) -> int:
        match x.e:
            case Local(v):
                self.read(assigned, v, x)
                return assigned
            case Closure(f):
                for v in f.captures:
                    if not v.is_global and v.ty == TAny() and assigned & self.bit(v) == 0:
                        self.maybe_free[v.id] = True
                for v in f.captures:
                    own = v.boxed and (v.name == f.name or v.forward_flag is not None)
                    if not own and v.id not in self.maybe_free:
                        self.read(assigned, v, x)
                return assigned
            case Comp(body):
                return self.assigned_or(assigned, self.block([Path(assigned, [])], body))
            case BoolOp() | Not():
                yes, no = self.cond(assigned, x)
                return yes & no
            case IfExp(c, a, b):
                yes, no = self.cond(assigned, c)
                then = self.expr(yes, a)
                return then & self.expr(no, b)
            case Chain(xs):
                # a later operand runs only where the comparisons before it hold
                two = self.expr(self.expr(assigned, xs[0]), xs[1])
                self.exprs(two, xs[2:])
                return two
            case _:
                return self.exprs(assigned, operands(x))

    def exprs(self, assigned: int, xs: list[Expr]) -> int:
        out = assigned
        for x in xs:
            out = self.expr(out, x)
        return out

    def cond(self, assigned: int, x: Expr) -> tuple[int, int]:
        """The same for a condition: after it where it holds, and where it does not."""
        match x.e:
            case Not(y):
                yes, no = self.cond(assigned, y)
                return (no, yes)
            case Test("truth", y) if is_bool_type(y):
                return self.cond(assigned, y)
            case BoolOp(xs, is_and):
                yes, no = self.cond(assigned, xs[0])
                for y in xs[1:]:
                    if is_and:
                        yes, left = self.cond(yes, y)
                        no &= left
                    else:
                        left, no = self.cond(no, y)
                        yes &= left
                return (yes, no)
            case Chain(xs):
                two = self.expr(self.expr(assigned, xs[0]), xs[1])
                return (self.exprs(two, xs[2:]), two)
            case Comp(body, result) if len(body) > 0:
                # a test held in a local
                match body[-1].s:
                    case Assign(v, y) if v is result and is_bool_type(y):
                        before = self.assigned_or(assigned, self.block([Path(assigned, [])], body[:-1]))
                        yes, no = self.cond(before, y)
                        return (yes | self.bit(v), no | self.bit(v))
                    case _:
                        pass
            case _:
                pass
        after = self.expr(assigned, x)
        return (after, after)

    def assigned_or(self, assigned: int, st: State) -> int:
        return assigned if len(st) == 0 else assigned | everywhere(st)

    # -- statements --

    def block(self, st: State, body: list[Stmt]) -> State:
        for s in body:
            if len(st) == 0:
                return st
            st = self.stmt(st, s)
        return st

    def after(self, st: State, xs: list[Expr]) -> State:
        """After expressions: what they assign (`:=`) is, on every path."""
        assigned = everywhere(st)
        out = self.exprs(assigned, xs)
        return st if out == assigned else plus(st, out)

    def add(self, st: State, v: Var | None) -> State:
        return st if v is None else plus(st, self.bit(v))

    def forget(self, st: State, leaving: bool, breaking: bool, body: list[Stmt]) -> State:
        gone: list[Var] = []
        unbinds(leaving, breaking, body, gone)
        if len(gone) == 0:
            return st
        bits = 0
        for v in gone:
            bits |= self.bit(v)
        return without(st, bits)

    def stmt(self, st: State, s: Stmt) -> State:
        match s.s:
            case Assign(v, Expr(e=Leaf("bool", bit))) if is_flag(v):
                return normalise(
                    [
                        Path(
                            p.assigned | self.bit(v),
                            sorted(drop_flag(p.flags, v) + [Flag(v.id, bit == 1)], key=lambda f: f.var),
                        )
                        for p in st
                    ]
                )
            case Assign(v, x):
                if is_unbound_value(x):
                    return [Path(p.assigned & ~self.bit(v), p.flags) for p in st]
                return self.add(self.after(st, [x]), v)
            case ExprStmt(Expr(e=Call(CBuiltin(Builtin("assert_fail")), xs))):
                self.after(st, xs)
                return []
            case SetField(o, x):
                return self.after(st, [x, o])
            case SetIndex(c, i, x):
                return self.after(st, [x, c, i])
            case BaseInit(_, args, order):
                return self.after(st, ordered(args, order))
            case AugField() | AugIndex() | ExprStmt():
                return self.after(st, stmt_exprs(s))
            case AugLocal(v, _, x):
                return self.after(st, [Expr(Local(v), v.ty, s.line, s.col), x])
            case Unpack(vs, x):
                out = self.after(st, [x])
                for v in vs:
                    out = self.add(out, v)
                return out
            case Yield(x, to) | YieldFrom(x, to) | Await(x, to):
                return self.add(self.after(st, [x]), to)
            case If(c, then, orelse):
                return self.branch(st, c, then, orelse)
            case While(c, body):
                return self.while_(st, c, body)
            case ForRange(v, a, b, _, body):
                return self.each(self.after(st, [a, b]), v, body)
            case ForList(v, x, body) | ForIter(v, x, body):
                return self.each(self.after(st, [x]), v, body)
            case Return(value):
                if value is not None:
                    self.after(st, [value])
                return []
            case Raise(exc, _):
                if exc is not None:
                    self.after(st, [exc])
                return []
            case Simple("break"):
                self.at_breaks = normalise(self.at_breaks + st)
                return []
            case Simple("continue"):
                return []
            case Simple():
                return st
            case Try(body, _, orelse, final):
                # (what the finally unbinds, an except clause's name of dynamic code, is so on every way out)
                gone: list[Var] = []
                for t in final:
                    match t.s:
                        case Assign(v, x) if is_unbound_value(x):
                            gone.append(v)
                        case _:
                            pass
                if len(gone) == 0:
                    return self.try_(st, s, self.block(self.block(st, body), orelse))
                bits = 0
                for v in gone:
                    bits |= self.bit(v)
                before = self.at_breaks
                self.at_breaks = []
                out = self.try_(st, s, self.block(self.block(st, body), orelse))
                self.at_breaks = normalise(before + without(self.at_breaks, bits))
                return without(out, bits)
            case With(manager, to, _, leave, body):
                start = self.add(self.after(st, [manager]), to)
                end = self.block(start, body)
                if exit_may_swallow(manager, leave):
                    # an exception anywhere in the body may be swallowed
                    return normalise(end + self.forget(start, True, False, body))
                return end

    def branch(self, st: State, c: Expr, then: list[Stmt], orelse: list[Stmt]) -> State:
        tested = flag_test(c)
        if tested is None:
            yes, no = self.cond(everywhere(st), c)
            taken = self.block(plus(st, yes), then)
            return normalise(taken + self.block(plus(st, no), orelse))
        # the paths where the flag may be as tested run it, the others skip it
        v, value = tested
        runs = self.block([p for p in st if flag_value(p, v) != (not value)], then)
        out = normalise(runs + self.block([p for p in st if flag_value(p, v) != value], orelse))
        # (`if matched_alt:`, the last test of a | pattern's flag: its value is not kept after it)
        # (the else of a loop is the one place that asks its flag)
        return normalise([Path(p.assigned, drop_flag(p.flags, v)) for p in out]) if value or is_broke(v) else out

    def while_(self, st: State, c: Expr, body: list[Stmt]) -> State:
        head = self.forget(st, False, False, body)
        match c.e:
            case Leaf("bool", 1):
                # left by a break only
                ends = self.loop(head, body)
                return self.forget(ends, False, True, body) if breaks(body) else []
            case _:
                pass
        yes, no = self.cond(everywhere(head), c)
        ends = self.loop(plus(head, yes), body)
        # left where the test fails, or by a break of the body, which runs where it held
        return self.forget(normalise(plus(st, no) + ends), False, True, body)

    def each(self, st: State, v: Var, body: list[Stmt]) -> State:
        ends = self.loop(self.add(self.forget(st, False, False, body), v), body)
        return self.forget(normalise(st + ends), False, True, body)

    def loop(self, st: State, body: list[Stmt]) -> State:
        """A loop's body; the states at its breaks."""
        outer = self.at_breaks
        self.at_breaks = []
        self.block(st, body)
        ends = self.at_breaks
        self.at_breaks = outer
        return ends

    def try_(self, st: State, s: Stmt, normal: State) -> State:
        match s.s:
            case Try(body, hs, _, final):
                # a handler may start anywhere in the body
                caught = self.forget(st, True, False, body)
                ends = normal
                for h in hs:
                    before = self.at_breaks
                    self.at_breaks = []
                    out = self.block(self.add(caught, h.var), h.body)
                    left = self.at_breaks
                    gone = h.unbind
                    if gone is not None:
                        # the clause's end deletes its `as` name, a break out of it too
                        left = without(left, self.bit(gone))
                        out = without(out, self.bit(gone))
                    self.at_breaks = normalise(before + left)
                    ends = normalise(ends + out)
                # the finally runs on every path; it may assume only what held before the try
                last = self.block(self.forget(st, True, False, [s]), final)
                return [] if len(ends) == 0 or len(last) == 0 else plus(ends, everywhere(last))
            case _:
                return st

    # -- functions --

    def function(self, params: list[Param], captures: list[Var], body: list[Stmt]) -> None:
        self.bits = {}
        self.at_breaks = []
        gone: list[Var] = []
        unbinds(True, False, without_declarations(params, body), gone)
        assigned = 0
        self.captured = 0
        for p in params:
            assigned |= self.bit(p.var)
        # a closure's captures were assigned when it was made
        for v in captures:
            self.captured |= self.bit(v)
            if v.id not in self.maybe_free:
                assigned |= self.bit(v)
        for v in gone:
            if not v.is_global and v.ty == TAny():
                self.maybe_free[v.id] = True
        self.block([Path(assigned, [])], body)


def without_declarations(params: list[Param], body: list[Stmt]) -> list[Stmt]:
    """A body without the first "unbound" of each local that is no parameter: its declaration, which is no `del`."""
    seen = [p.var.id for p in params]
    out: list[Stmt] = []
    for s in body:
        match s.s:
            case Assign(v, x) if is_unbound_value(x) and v.id not in seen:
                seen.append(v.id)
            case _:
                out.append(s)
    return out


def declared_unbound(top: list[Stmt]) -> dict[int, bool]:
    """The module variables that dynamic code's top begins with as unbound."""
    out: dict[int, bool] = {}
    for s in top:
        match s.s:
            case Assign(v, x) if v.is_global and is_unbound_value(x):
                out[v.id] = True
            case _:
                pass
    return out


def exit_may_swallow(manager: Expr, leave: Meth) -> bool:
    if not exit_returns_truth(leave):
        return False
    match manager.e:
        case Call(CFunc(f) | CGeneric(f, _)):
            return not f.exceptions_pass
        case _:
            return True


def unbound_reads(p: Program) -> dict[tuple[int, int, int], bool]:
    """The reads to check, and whether each is of a variable the function captured."""
    out = Unbound()
    known = -1
    # again while a function shows one more local its closures may read unbound
    while len(out.maybe_free) > known:
        known = len(out.maybe_free)
        for m in p.modules:
            if m.dynamic:
                # (each of a generic function's instances: its body has them one after the other)
                for f in m.funcs:
                    if f is m.init:
                        out.unbound_first = declared_unbound(f.body)
                    for g in [i for _, i in f.instances] or [f]:
                        out.function(g.params, g.captures, g.body)
                    out.unbound_first = {}
                for c in m.classes:
                    if c.kind != "protocol":
                        for me in c.methods:
                            for one in [i for _, i in me.instances] or [me]:
                                out.function(one.params, [], one.body)
                for f in m.closures + m.method_closures:
                    out.function(f.params, f.captures, f.body)
    return out.reads


def completes(body: list[Stmt]) -> bool:
    """Whether a body can run on past its end."""
    return len(Unbound().block([Path(0, [])], body)) > 0
