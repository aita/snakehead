# SPDX-License-Identifier: MIT
"""The claims @noalloc and @noraise (compiler/lib/semantic/effects.ml, SPEC.md 4.5), and the rules on what generators and
overrides of a host's methods may raise. `allocations` has run.

Not here: the rule on objects whose text the runtime makes for a union (runtime_text), which reads what the checker noted."""

from __future__ import annotations

from dataclasses import replace

from allocations import Allocations, all_overrides, describe, is_int_result, meth_name, place, site, via
from callgraph import NFunc, NMeth, Node, NSet, NVirtual, func_id, func_key, key_of, meth_id, meth_key
from effects import FIRST_VALUE, FOLDING, RESUMED_BY_CALL, RESUMED_BY_LOOP, Effects, fits_host, generated_by, holds_none
from hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Closure,
    Cls,
    CMethod,
    Comp,
    CSuper,
    Expr,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    Handler,
    If,
    IntLit,
    Items,
    Local,
    Meth,
    Operator,
    Param,
    Raise,
    Stmt,
    StrLit,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TFixed,
    TFrozenSet,
    TInt,
    TList,
    TNone,
    TOptional,
    Try,
    TSet,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    Unpack,
    Unsafe,
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    children,
    ctor_meth,
    exit_returns_truth,
    find_method,
    generic_of,
    is_default_text,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
    subclass,
)
from pyast import Loc, SourceError
from ranges import WORD
from type_names import ty_name
from type_ops import Types

LENGTHS = ("count", "index", "find", "rfind", "rindex")  # the methods whose int is a length's


def error(at: tuple[int, int], text: str) -> SourceError:
    return SourceError(Loc(at[0], at[1], at[0], at[1]), text)


def handles(h: Handler, c: Cls) -> bool:
    return any(subclass(c, d) for d in h.classes)


def among(cs: list[Cls], want: list[Cls]) -> list[Cls]:
    return [c for c in cs if any(c is d for d in want)]


def names(cs: list[Cls]) -> str:
    return ", ".join([c.name for c in cs])


def has_no_limit(spec: list[Expr]) -> bool:
    """A format in base 2, 8 or 16."""
    if len(spec) != 1:
        return False
    match spec[0].e:
        case StrLit(n, data, is_bytes):
            return not is_bytes and n > 0 and data[n - 1] in b"bBoOxX"
        case _:
            return False


class Texts:
    """The first conversion in a body that may make the text of an int past 4300 digits, CPython's ValueError, which the
    runtime sends to the innermost guard at once, so that it is in no raise set: not one inside a try that catches it."""

    def __init__(self, claims: Claims, params: list[Var], body: list[Stmt]) -> None:
        self.claims = claims
        self.types = claims.types
        # what each local that only assignments and unpackings of tuples written out set is given; None: set otherwise too
        self.given: dict[int, list[Expr] | None] = {}
        self.collect(body)
        for v in params:
            self.given[v.id] = None

    def give(self, v: Var, x: Expr | None) -> None:
        if v.id not in self.given:
            self.given[v.id] = None if x is None else [x]
            return
        known = self.given[v.id]
        self.given[v.id] = None if x is None or known is None else [x] + known

    def collect(self, body: list[Stmt]) -> None:
        for s in body:
            match s.s:
                case Assign(v, x):
                    self.give(v, x)
                case Unpack(vs, x):
                    items: list[Expr] = []
                    match x.e:
                        case Items(xs, packed) if not packed:
                            items = xs
                        case _:
                            pass
                    for i, v in enumerate(vs):
                        self.give(v, items[i] if len(items) == len(vs) else None)
                case AugLocal(v) | ForRange(v) | ForList(v) | ForIter(v):
                    self.give(v, None)
                case With(_, bound) if bound is not None:
                    self.give(bound, None)
                case _:
                    pass
            for b in sub_blocks(s):
                self.collect(b)

    # -- whether an int is known to fit in 64 bits --

    def in_range(self, x: Expr) -> bool:
        ranges = self.claims.allocations.ranges
        return is_int_result(x.ty) and ranges.held(self.claims.allocations.range_of(x)) == WORD

    def fits(self, x: Expr) -> bool:
        match x.e:
            case Call(CBuiltin(Builtin("hash" | "ord" | "enum_value" | "len")), _) | Widen(Expr(ty=TFixed())):
                return True
            case Call(CBuiltin(b), _) if b.form == "method" and b.cpp in LENGTHS:
                return True
            case Call(CBuiltin(b), [y]) if b.form == "function" and b.cpp == "snakehead::int_text":
                return self.fits(y)
            case Arith("add" | "sub", a, b2):  # a digit more at most
                return (self.fits(a) and self.fits(b2)) or self.in_range(x)
            case IntLit(n) if FOLDING.ints.fits(n):
                return True
            case Local(v) if not v.is_global and not v.boxed:
                known = self.given.get(v.id)
                if known is None:
                    return self.in_range(x)
                self.given[v.id] = None  # (one given itself: not known)
                fit = all(self.fits(y) for y in known) or self.in_range(x)
                self.given[v.id] = known
                return fit
            case _:
                return self.in_range(x)

    # -- the types whose text may hold one --

    def holds_int(self, t: Ty) -> bool:
        return self.holds(t, True, [])

    def holds(self, t: Ty, printed: bool, seen: list[Cls]) -> bool:
        """`printed`: the value itself, where its __str__ goes first."""
        match t:
            case TInt() | TVar():
                return True
            case TList(u) | TTupleOf(u) | TOptional(u) | TSet(u) | TFrozenSet(u):
                return self.holds(u, False, seen)
            case TDict(k, v) | TDictView(_, k, v):
                return self.holds(k, False, seen) or self.holds(v, False, seen)
            case TTuple(ts) | TUnion(ts):
                return any(self.holds(u, False, seen) for u in ts)
            case TClass(i):
                c = self.types.cls(i)
                if any(generic_of(c) is d for d in seen):
                    return False
                seen.append(generic_of(c))
                g = generated_by(c, "__repr__")
                own = find_method(c, "__str__")
                if g is not None and not (printed and own is not None and not is_default_text(own)):
                    for f in g.dfields:
                        if f.in_repr and self.holds(self.types.member_type(c, f.ty), False, seen):
                            return True
                return any(self.holds(TClass(k.index), printed, seen) for k in generic_of(c).subclasses)
            case _:
                return False

    # -- the search --

    def of(self, x: Expr, xs: list[Expr]) -> Unsafe | None:
        for y in xs:
            if self.holds_int(y.ty) and not self.fits(y):
                what = f"a {ty_name(self.types.p, y.ty)}, which may hold an int of any size"
                if is_int_result(y.ty):
                    what = "an int of any size"
                why = (
                    "which raises ValueError past 4300 digits: test its range before (`if -2**63 <= n < 2**63:`), or use an i64"
                )
                return site(place(y if y.line > 0 else x), f"makes the text of {what}, {why}")
        return None

    def expr(self, x: Expr) -> Unsafe | None:
        match x.e:
            case Comp(body):
                return self.block(body)
            case _:
                pass
        for y in children(x):
            u = self.expr(y)
            if u is not None:
                return u
        match x.e:
            case Call(CBuiltin(Builtin("print" | "str" | "repr")), xs):
                return self.of(x, xs)
            case Call(CBuiltin(b), xs) if b.form == "function" and b.cpp == "snakehead::format_int" and len(xs) > 0:
                return None if has_no_limit(xs[1:]) else self.of(x, xs[:1])
            case Call(CMethod(m), xs) if len(xs) > 0 and is_default_text(m):
                return self.of(x, xs[:1])  # print(x) of a dataclass
            case Format(_, parts):
                return self.of(x, [q.value for q in parts if q.value is not None and q.digits < 0])
            case _:
                return None

    def block(self, body: list[Stmt]) -> Unsafe | None:
        for s in body:
            u = self.stmt(s)
            if u is not None:
                return u
        return None

    def stmt(self, s: Stmt) -> Unsafe | None:
        blocks = stmt_blocks(s)
        match s.s:
            case Try(_, hs, o, final) if self.claims.catches_value_error(hs):
                blocks = [h.body for h in hs] + [o, final]
            case _:
                pass
        for x in stmt_exprs(s):
            u = self.expr(x)
            if u is not None:
                return u
        for b in blocks:
            u = self.block(b)
            if u is not None:
                return u
        return None


class Reached:
    """A function the search for a text has come to, and the calls that lead there."""

    def __init__(self, node: Node, path: list[str]) -> None:
        self.node = node
        self.path = path


class Claims:
    """The file of an error is in `file`: the module's where it is."""

    def __init__(self, allocations: Allocations) -> None:
        self.allocations = allocations
        self.module = ""  # the function's that is searched, for a place's text
        self.effects: Effects = allocations.effects
        self.p = self.effects.program
        self.types = Types(self.p)
        self.files = {m.name: m.file for m in self.p.modules}
        self.file = ""
        # the first site found in a function's body for some of its classes, and the functions being searched
        self.found: dict[str, Unsafe | None] = {}
        self.busy: dict[str, bool] = {}
        self.values: list[tuple[Ty, Node]] | None = None

    def enter(self, module: str) -> None:
        self.file = self.files.get(module, "")
        self.module = module

    # -- @noalloc --

    def noalloc(self, funcs: list[Func], meths: list[Meth]) -> None:
        sites = self.allocations.sites
        for f in funcs:
            self.enter(f.module)
            if f.noalloc is not None:
                if f.generator:
                    raise error(f.noalloc, "a generator cannot be @noalloc: calling it allocates its frame")
                u = sites.get(func_id(f))
                if u is not None:
                    raise error(u.at, f"{f.name} is claimed @noalloc (line {f.noalloc[0]}), but this {describe(u)}")
        for m in meths:
            self.enter(m.cls.module)
            if m.noalloc_at is not None:
                line = m.noalloc_at[0]
                u = sites.get(meth_id(m))
                if u is not None:
                    raise error(u.at, f"{meth_name(m)} is claimed @noalloc (line {line}), but this {describe(u)}")
                for o in all_overrides(m):
                    self.enter(o.cls.module)
                    u = sites.get(meth_id(o))
                    if u is not None:
                        claim = f"{meth_name(o)} overrides {meth_name(m)}, which is claimed @noalloc (line {line})"
                        raise error(u.at, f"{claim}, but this {describe(u)}")

    # -- where an exception comes from --

    def claimed(self, rs: list[Cls]) -> list[Cls]:
        """What a claim covers of a raise set: not what every call of the program's code may raise."""
        left = self.effects.err("RecursionError", "KeyboardInterrupt")
        return [c for c in rs if not any(c is d for d in left)]

    def own_raises(self, s: Stmt) -> list[Cls]:
        """What a statement's own operation raises, not its expressions' or its blocks'."""
        e = self.effects
        own = e.stmt_op_raises(s)
        more: list[Cls] = []
        match s.s:
            case Raise(x, v):
                if x is None and v is None:
                    more = e.err("BaseException")
                else:
                    thrown: Ty = TNone()
                    if x is not None:
                        thrown = x.ty
                    elif v is not None:
                        thrown = v.ty
                    if isinstance(thrown, TClass):
                        more = [e.cls(thrown)]
            case ForIter(_, g) | YieldFrom(g):
                more = e.resumed_raises(g)
            case Yield(_, target) if target is not None and not holds_none(target.ty):
                more = e.err("TypeError")
            case Await(w):
                if isinstance(w.ty, TCoro):
                    more = e.resumed_raises(w)
                else:
                    more = e.generator_raises
                    for c in e.host_exceptions():
                        if not any(c is d for d in more):
                            more = more + [c]
            case With(_, _, enter, leave):
                more = e.meth_raises(enter)
                for c in e.exit_raises(leave):
                    if not any(c is d for d in more):
                        more = more + [c]
            case BaseInit(m):
                run = e.base_init_runs(m)
                more = [] if run is None else run.raises
            case _:
                pass
        return own + [c for c in more if not any(c is d for d in own)]

    def block(self, want: list[Cls], body: list[Stmt]) -> Unsafe | None:
        """The first site of the body, in source order, that one of the classes may leave it from, with the calls down to
        what raises it."""
        if len(want) > 0:
            for s in body:
                u = self.stmt(want, s)
                if u is not None:
                    return u
        return None

    def stmt(self, want: list[Cls], s: Stmt) -> Unsafe | None:
        match s.s:
            case Try(b, hs, o, final):
                u = self.block([c for c in want if not any(handles(h, c) for h in hs)], b)
                if u is not None:
                    return u
                raised = self.effects.block_raises(b)
                for part in [h.body for h in hs if not self.effects.idle_handler(raised, h)] + [o, final]:
                    u = self.block(want, part)
                    if u is not None:
                        return u
                return None
            case _:
                pass
        for x in stmt_exprs(s):
            u = self.expr(want, x)
            if u is not None:
                return u
        cs = among(self.own_raises(s), want)
        if len(cs) == 0:
            for part in stmt_blocks(s):
                u = self.block(want, part)
                if u is not None:
                    return u
            return None
        missing = ""
        match s.s:
            case AugLocal(_, op, x) | AugField(_, _, op, x) | AugIndex(_, _, op, x):
                missing = self.not_proven(op, x, cs)
            case _:
                pass
        match s.s:
            case Raise():
                what = "raises"
            case ForIter() | YieldFrom():
                what = "resumes a generator, which may raise"
            case _:
                what = "may raise"
        return site((s.line, s.col), f"{what} {names(cs)}{missing}")

    def not_proven(self, op: str, b: Expr, cs: list[Cls]) -> str:
        """What relations would have to prove for the operation not to raise one of cs (Relations): that a divisor is
        not 0, a count not negative. An index is said nothing of: without a prover it was not looked at."""
        e = self.effects
        text = self.allocations.text(self.module, b.line, b.col)
        if (op == "div" or op == "floordiv" or op == "mod") and len(among(cs, e.err("ZeroDivisionError"))) > 0:
            return f": `{text} != 0` is not proven"
        if (op == "lshift" or op == "rshift") and len(among(cs, e.err("ValueError"))) > 0:
            return f": `{text} >= 0` is not proven"
        return ""

    def expr(self, want: list[Cls], x: Expr) -> Unsafe | None:
        match x.e:
            case Comp(body):
                return self.block(want, body)
            case _:
                pass
        for y in children(x):
            u = self.expr(want, y)
            if u is not None:
                return u
        at = place(x)
        own = self.effects.op_raises(x)
        cs = among(own + [c for c in self.effects.runtime_calls_raise(x) if not any(c is d for d in own)], want)
        if len(cs) > 0:
            missing = ""
            match x.e:
                case Arith(op, _, b):
                    missing = self.not_proven(op, b, among(own, want))
                case _:
                    pass
            return site(at, f"may raise {names(cs)}{missing}")
        match x.e:
            case Call(CBuiltin(Builtin("generator_op", "throw")) as throw, [_, Expr(ty=TClass() as t)]):
                rs = self.effects.callee_raises(throw)
                thrown = self.effects.cls(t)
                cs = among(rs if any(c is thrown for c in rs) else rs + [thrown], want)
                return None if len(cs) == 0 else site(at, f"may raise {names(cs)}")
            case Call(CMethod(m) | CSuper(m), xs) if m.host and self.effects.claimed_overflow(m):
                return self.given(want, at, m, xs[1:])
            case Call(CCtor(Cls() as k), xs) if self.claimed_init(k) is not None:
                made = self.claimed_init(k)
                return None if made is None else self.given(want, at, made, xs)
            case Call(c, xs):
                return None if self.effects.cannot_raise(c, xs) else self.callee(want, at, c)
            case Operator(m):
                return self.method(want, at, m)
            case CallValue(f):
                cs = among(self.effects.value_raises(f.ty), want)
                return None if len(cs) == 0 else site(at, f"calls a function value, which may raise {names(cs)}")
            case _:
                return None

    def claimed_init(self, k: Cls) -> Meth | None:
        """The host's __init__ claimed @noraise that a call of k runs, where it converts an int."""
        m = ctor_meth(k)
        return m if m is not None and m.host and self.effects.claimed_overflow(m) else None

    def given(self, want: list[Cls], at: tuple[int, int], m: Meth, xs: list[Expr]) -> Unsafe | None:
        """A call of m, a host's method claimed @noraise that converts an int: the argument that may not fit, asked of
        the ranges of this function's ints too."""
        cs = among(self.effects.own_raises(m), want)
        if len(cs) > 0:
            for q, x in zip(m.params, xs):
                if not fits_host(x, self.effects.fits_word):
                    what = f"gives {q.name} of the host method {meth_name(m)} an int that may be past 64 bits"
                    return site(at, f"{what}, which raises {names(cs)}")
        return None

    def within(self, want: list[Cls], id: str, params: list[Param], body: list[Stmt]) -> Unsafe | None:
        """`block` of a function's whole body, with the ranges of its ints."""
        e = self.effects
        looked, before, around, by_form = e.looked, e.params, e.body, e.by_form
        e.look(id, params, body)
        e.by_form = not FOLDING.ints.big
        u = self.block(want, body)
        e.look(looked, before, around)
        e.by_form = by_form
        return u

    def only_converted(self, cs: list[Cls]) -> bool:
        return all(c is self.effects.converted for c in cs)

    def body(self, want: list[Cls], at: tuple[int, int], name: str, n: Func | Meth) -> Unsafe | None:
        """A call of the name, which is n's. Of an int given to a host's method alone (Effects.converted), None where the
        ranges of n's ints show that each fits."""
        rs, body, params = n.raises, n.body, n.params
        key = func_key(n) if isinstance(n, Func) else meth_key(n)
        id = func_id(n) if isinstance(n, Func) else meth_id(n)
        cs = among(rs, want)
        if len(cs) == 0:
            return None
        k = f"{key}:{names(cs)}"
        if k in self.found:
            inner = self.found[k]
        elif k in self.busy:
            inner = None
        else:
            self.busy[k] = True
            module = self.module
            self.module = n.module if isinstance(n, Func) else n.cls.module
            inner = self.within(cs, id, params, body)
            self.module = module
            del self.busy[k]
            # (None inside a cycle may be another's still being searched)
            if inner is not None or len(self.busy) == 0:
                self.found[k] = inner
        if inner is None and self.only_converted(cs):
            return None
        return site(at, f"calls {name}, which may raise {names(cs)}") if inner is None else via(at, name, inner)

    def meth(self, want: list[Cls], at: tuple[int, int], m: Meth) -> Unsafe | None:
        if m.host:
            cs = among(self.effects.own_raises(m), want)
            return None if len(cs) == 0 else site(at, f"calls the host method {meth_name(m)}, which may raise {names(cs)}")
        return self.body(want, at, meth_name(m), m)

    def method(self, want: list[Cls], at: tuple[int, int], m: Meth) -> Unsafe | None:
        """A virtual call: the method, its overrides, and what a default __format__ or __str__ runs."""
        for o in [m] + all_overrides(m):
            u = self.meth(want, at, o)
            if u is not None:
                return u
        for r in self.effects.default_runs(m):
            if r is not m:
                u = self.method(want, at, r)
                if u is not None:
                    return u
        return None

    def callee(self, want: list[Cls], at: tuple[int, int], c: Callee) -> Unsafe | None:
        match c:
            case CFunc(f) | CGeneric(f, _) if f.host:
                cs = among(self.effects.callee_raises(c), want)
                return None if len(cs) == 0 else site(at, f"calls the host function {f.name}, which may raise {names(cs)}")
            case CFunc(f) | CGeneric(f, _) if not f.generator:
                return self.body(want, at, f.name, f)
            case CMethod(m):
                return self.method(want, at, m)
            case CGenericMethod(m) | CSuper(m):
                return self.meth(want, at, m)
            case CCtor(k):
                made = ctor_meth(k)
                return None if made is None else self.meth(want, at, made)
            case _:
                cs = among(self.effects.callee_raises(c), want)
                return None if len(cs) == 0 else site(at, f"may raise {names(cs)}")

    # -- @noraise --

    def broken(self, at: tuple[int, int], n: Func | Meth) -> Unsafe | None:
        """What breaks a claim @noraise of n, if anything does."""
        every = self.claimed(n.raises)
        cs = [c for c in every if c is not self.effects.converted]
        if len(cs) == 0:
            id = func_id(n) if isinstance(n, Func) else meth_id(n)
            return None if len(every) == 0 else self.within(every, id, n.params, n.body)
        u = self.block(cs, n.body)
        return site(at, f"may raise {names(cs)}") if u is None else u

    def check(self, what: str, line: int, at: tuple[int, int], n: Func | Meth) -> None:
        u = self.broken(at, n)
        if u is not None:
            raise error(u.at, f"{what} (line {line}), but this {describe(u)}")

    def noraise(self, funcs: list[Func], meths: list[Meth]) -> None:
        for f in funcs:
            self.enter(f.module)
            if f.noraise is not None:
                self.check(f"{f.name} is claimed @noraise", f.noraise[0], (f.line, f.col), f)
        for m in meths:
            self.enter(m.cls.module)
            if m.noraise_at is not None:
                line = m.noraise_at[0]
                self.check(f"{meth_name(m)} is claimed @noraise", line, m.loc, m)
                for o in all_overrides(m):
                    self.enter(o.cls.module)
                    what = f"{meth_name(o)} overrides {meth_name(m)}, which is claimed @noraise"
                    self.check(what, line, o.loc, o)

    # -- @noraise, and the texts of ints --

    def catches_value_error(self, hs: list[Handler]) -> bool:
        return any(handles(h, self.effects.err("ValueError")[0]) for h in hs)

    def uncaught(self, body: list[Stmt]) -> list[Stmt]:
        """The body without those of the tries that catch a ValueError."""
        return [self.uncaught_stmt(s) for s in body]

    def uncaught_stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case Try(b, hs, o, final):
                kept: list[Stmt] = [] if self.catches_value_error(hs) else self.uncaught(b)
                handlers = [replace(h, body=self.uncaught(h.body)) for h in hs]
                return replace(s, s=Try(kept, handlers, self.uncaught(o), self.uncaught(final)))
            case If(c, a, b):
                return replace(s, s=If(c, self.uncaught(a), self.uncaught(b)))
            case While(c, b):
                return replace(s, s=While(c, self.uncaught(b)))
            case ForRange(v, start, stop, step, b):
                return replace(s, s=ForRange(v, start, stop, step, self.uncaught(b)))
            case ForList(v, x, b):
                return replace(s, s=ForList(v, x, self.uncaught(b)))
            case ForIter(v, x, b):
                return replace(s, s=ForIter(v, x, self.uncaught(b)))
            case With(x, bound, enter, leave, b):
                return replace(s, s=With(x, bound, enter, leave, self.uncaught(b)))
            case _:
                return s

    def add_values(self, body: list[Stmt], out: list[tuple[Ty, Node]]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.add_value(x, out)
            for b in sub_blocks(s):
                self.add_values(b, out)

    def add_value(self, x: Expr, out: list[tuple[Ty, Node]]) -> None:
        match x.e:
            case Closure(f) | FuncRef(f) | GenericRef(f):
                out.append((x.ty, NFunc(f)))
            case BoundMethod(_, m):
                out.append((x.ty, NVirtual(m)))
            case Comp(body):
                self.add_values(body, out)
            case _:
                pass
        for y in children(x):
            self.add_value(y, out)

    def function_values(self) -> list[tuple[Ty, Node]]:
        """The function values the program makes, the last first."""
        known = self.values
        if known is None:
            known = []
            for f in self.effects.funcs:
                self.add_values(f.body, known)
            for m in self.effects.meths:
                self.add_values(m.body, known)
            known.reverse()
            self.values = known
        return known

    def look(self, n: Node) -> str:
        """The key of the function or method the node is, which the allocations then look at; "" for another node."""
        match n:
            case NFunc(f) if not f.host:
                self.allocations.look_func(f)
                self.enter(f.module)
                return key_of(n)
            case NMeth(m) if not m.host:
                self.allocations.look_meth(m)
                self.enter(m.cls.module)
                return key_of(n)
            case _:
                return ""

    def called(self, body: list[Stmt]) -> list[Node]:
        """What a body calls where a ValueError is not caught, a function value as every one of its type."""
        e = self.effects
        out: list[Node] = []
        assigned = e.sites.assigned
        e.sites.assigned = {}  # (a nested function called by its name too)
        e.unlogged = True
        e.calls_of(self.uncaught(body), out)
        e.unlogged = False
        e.sites.assigned = assigned
        types: list[Ty] = []
        generators = False
        direct: list[Node] = []
        for n in out:
            match n:
                case NSet(k):
                    if k == RESUMED_BY_CALL or k == RESUMED_BY_LOOP:
                        generators = True
                    elif k >= FIRST_VALUE:
                        types.append(e.value_types[k - FIRST_VALUE])
                case _:
                    direct.append(n)
        if len(types) > 0:
            direct += [n for t, n in self.function_values() if any(e.ty_match(t, u) for u in types)]
        if generators:
            for f in e.funcs:
                if f.generator:
                    direct.append(NFunc(f))
        return direct

    def text_from(self, start: Node) -> tuple[Unsafe, list[str]] | None:
        """The nearest conversion that what the node calls may come to, with the calls that lead to it."""
        seen: dict[str, bool] = {}
        todo = [Reached(start, [])]
        at = 0
        while at < len(todo):
            r = todo[at]
            at += 1
            match r.node:
                case NVirtual(m):
                    nodes: list[Node] = [NMeth(m)]
                    for o in all_overrides(m):
                        nodes.append(NMeth(o))
                case _:
                    nodes = [r.node]
            # (a virtual call's methods where it stands)
            for n in nodes:
                key = self.look(n)
                if key == "" or key in seen:
                    continue
                seen[key] = True
                a = self.allocations
                body = a.body
                u = Texts(self, [q.var for q in a.params], body).block(body)
                if u is not None:
                    return (u, r.path)
                for target in self.called(body):
                    todo.append(Reached(target, r.path + [node_name(target)]))
        return None

    def check_text(self, what: str, line: int, module: str, start: Node) -> None:
        found = self.text_from(start)
        if found is None:
            return
        u, path = found
        if len(path) == 0:
            self.enter(module)
            raise error(u.at, f"{what} (line {line}), but this {describe(u)}")
        # at the place in the function that makes the text
        raise error(u.at, f"{what} (line {line}), and calls {', which calls '.join(path)}, but this {describe(u)}")

    def noraise_texts(self, funcs: list[Func], meths: list[Meth]) -> None:
        for f in funcs:
            if f.noraise is not None:
                self.check_text(f"{f.name} is claimed @noraise", f.noraise[0], f.module, NFunc(f))
        for m in meths:
            if m.noraise_at is not None:
                self.check_text(f"{meth_name(m)} is claimed @noraise", m.noraise_at[0], m.cls.module, NVirtual(m))
            host = self.host_claim(m)
            if host is not None and host.noraise_at is not None and not m.host:
                what = f"{meth_name(m)} overrides the host's {host.cls.name}.{m.name}, which its stub claims @noraise"
                self.check_text(what, host.noraise_at[0], m.cls.module, NMeth(m))

    def host_claim(self, m: Meth) -> Meth | None:
        """The nearest host's method that m overrides whose stub claims @noraise."""
        k = None if m.name == "__init__" else m.cls.base
        while k is not None:
            for o in k.methods:
                if o.name == m.name:
                    if o.host and o.noraise_at is not None:
                        return o
                    break
            k = k.base
        return None

    # -- the rules --

    def host_overrides(self, meths: list[Meth]) -> None:
        for m in meths:
            self.enter(m.cls.module)
            host = self.host_claim(m)
            u = None if host is None else self.broken(m.loc, m)
            if host is not None and host.noraise_at is not None and u is not None:
                stub = "its stub" if host.cls.host_module is None else f"{host.cls.host_module}.pyi"
                claim = f"which its stub claims @noraise ({stub}, line {host.noraise_at[0]})"
                raise error(u.at, f"{meth_name(m)} overrides the host's {meth_name(host)}, {claim}, but this {describe(u)}")

    def generators(self, funcs: list[Func]) -> None:
        """PEP 479, where the generator's own body shows the escape."""
        for f in funcs:
            self.enter(f.module)
            if f.generator:
                at = StopEscape(self.effects.err("StopIteration")[0]).block(f.body, False)
                if at is not None:
                    why = "which CPython turns into a RuntimeError: catch it inside, or use next(g, default)"
                    raise error(at, f"generator {f.name} may let StopIteration out from this next() or send(), {why}")

    def run(self) -> None:
        """Raises the first error."""
        funcs = self.effects.funcs
        meths = self.effects.meths
        self.noalloc(funcs, meths)
        self.noraise(funcs, meths)
        self.noraise_texts(funcs, meths)
        self.host_overrides(meths)
        self.generators(funcs)
        self.effects.settle()


class StopEscape:
    """A next(g) or g.send(v) of a generator's own body where no try around it catches StopIteration and no with around it
    may suppress it."""

    def __init__(self, stop: Cls) -> None:
        self.stop = stop

    def expr(self, x: Expr) -> tuple[int, int] | None:
        match x.e:
            case Call(CBuiltin(Builtin("generator_op", "next" | "send")), _):
                return place(x)
            case _:
                pass
        for y in children(x):
            at = self.expr(y)
            if at is not None:
                return at
        return None

    def block(self, body: list[Stmt], guarded: bool) -> tuple[int, int] | None:
        for s in body:
            if not guarded:
                for x in stmt_exprs(s):
                    at = self.expr(x)
                    if at is not None:
                        return at
            inside = guarded
            blocks = sub_blocks(s)
            match s.s:
                case Try(b, hs, o, final):
                    at = self.block(b, guarded or any(subclass(self.stop, d) for h in hs for d in h.classes))
                    if at is not None:
                        return at
                    blocks = [h.body for h in hs] + [o, final]
                case With(_, _, _, leave, b):
                    inside = guarded or exit_returns_truth(leave)
                    blocks = [b]
                case _:
                    pass
            for part in blocks:
                at = self.block(part, inside)
                if at is not None:
                    return at
        return None


def node_name(n: Node) -> str:
    match n:
        case NFunc(f):
            return f.name
        case NMeth(m) | NVirtual(m):
            return meth_name(m)
        case _:
            return ""
