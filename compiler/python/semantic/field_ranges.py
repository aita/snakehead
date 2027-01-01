# SPDX-License-Identifier: MIT
"""The ranges of the int fields of classes, of parameters and of results, over the whole program (compiler/ocaml/src/semantic/field_ranges.ml, where the
rules are explained; docs/design/program-ranges.md)."""

from __future__ import annotations

from dataclasses import dataclass

from hir.callgraph import func_key, meth_key
from hir.folding import Folding
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugLocal,
    BaseInit,
    BoolOp,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Chain,
    Closure,
    Cls,
    CMethod,
    Compare,
    ConstRef,
    CSuper,
    Expr,
    ExprStmt,
    Field,
    FieldRec,
    FloatLit,
    Func,
    FuncRef,
    GenericRef,
    If,
    IfExp,
    IntLit,
    Items,
    Leaf,
    Local,
    Meth,
    Neg,
    Not,
    Param,
    Program,
    Raise,
    Return,
    SetField,
    Simple,
    Stmt,
    StrLit,
    TBool,
    Test,
    TClass,
    TFixed,
    TFloat,
    TInt,
    TLiteral,
    Ty,
    Unpack,
    Var,
    While,
    Widen,
    add_comp_blocks,
    children,
    generic_of,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from hir.type_ops import field_owner
from semantic.effects import FOLDING, Effects
from semantic.range_walk import (
    MAX_OF,
    MIN_OF,
    OPPOSITE,
    TURNED,
    Analysis,
    Fact,
    Whole,
    cut,
    defined_ids,
    factable,
    has_break,
)
from semantic.ranges import NEG_INF, POS_INF, Bound, Range, Ranges, fin, higher, less, lower, no_range

Key = tuple[str, str, str]  # a field: its class's module, its class, its name; a parameter: its function's module, the function, its name


@dataclass(frozen=True)
class Kept:
    settled: Range  # what a field has wherever other code can look
    held: Range  # every value that is ever stored in it


@dataclass(eq=False)
class Body:
    params: list[Param]
    body: list[Stmt]
    result: Key | None = None  # where it is one of the places


class Places:
    """The variables of the parameters that may be places, by id."""

    def __init__(self) -> None:
        self.owners: dict[int, list[tuple[Var, Key]]] = {}

    def add(self, v: Var, k: Key) -> None:
        self.owners.setdefault(v.id, []).append((v, k))

    def owner(self, v: Var) -> Key | None:
        for w, k in self.owners.get(v.id, []):
            if w is v:
                return k
        return None


def func_place(f: Func, name: str) -> Key:
    return (f.module, func_key(f), name)


def meth_place(m: Meth, name: str) -> Key:
    return (m.cls.module, meth_key(m), name)


RESULT = "return"  # (no parameter has the name)


def written_name(key: str) -> str:
    parts = key.split(":")
    return parts[2] if len(parts) > 2 else key


def init_of(c: Cls) -> Meth | None:
    """The __init__ written that makes an object of c."""
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        for m in g.methods:
            if m.name == "__init__":
                return m
        if g.dataclass:
            return None
        k = g.base
    return None


def called(callee: Callee, count: int) -> list[Key | None]:
    """The parameters that a call's arguments go to (None: the object)."""
    out: list[Key | None] = []
    match callee:
        case CFunc(f) | CGeneric(f):
            if not f.host:
                out.extend([func_place(f, q.name) for q in f.params])
        case CMethod(m) | CGenericMethod(m) | CSuper(m):
            if not m.host:
                out.append(None)
                out.extend([meth_place(m, q.name) for q in m.params])
        case CCtor(c):
            init = None if c.builtin or c.host else init_of(c)
            if init is not None and not init.host:
                out.extend([meth_place(init, q.name) for q in init.params])
        case _:
            pass
    return out[:count]


def result_key(callee: Callee) -> Key | None:
    match callee:
        case CFunc(f) | CGeneric(f):
            return func_place(f, RESULT) if not f.host and f.result == TInt() else None
        case CMethod(m) | CGenericMethod(m) | CSuper(m):
            return meth_place(m, RESULT) if not m.host and m.result == TInt() else None
        case _:
            return None


def key(c: Cls, f: FieldRec) -> Key | None:
    g = field_owner(c, f.name)
    return None if g is None else (g.module, g.name, f.name)


def place_in(known: dict[Key, Kept], c: Cls, f: FieldRec) -> Key | None:
    if f.ty != TInt():
        return None
    k = key(c, f)
    return k if k is not None and k in known else None


def held_at(known: dict[Key, Kept], k: Key | None) -> Range | None:
    return known[k].held if k is not None and k in known else None


def held_in(known: dict[Key, Kept], c: Cls, f: FieldRec) -> Range | None:
    k = place_in(known, c, f)
    return None if k is None else known[k].held


def named_object(o: Expr) -> int | None:
    """What names an object in a body: `self` (-1), or a local's id."""
    match o.e:
        case Leaf("self"):
            return -1
        case Local(v) if not v.boxed and not v.is_global:
            return v.id
        case _:
            return None


def number(t: Ty) -> bool:
    match t:
        case TInt() | TFloat() | TBool():
            return True
        case _:
            return False


def func_bodies(f: Func) -> list[Body]:
    return [Body(f.params, f.body)] + [Body(g.params, g.body) for _, g in f.instances]


def meth_bodies(m: Meth) -> list[Body]:
    return [Body(m.params, m.body)] + [Body(g.params, g.body) for _, g in m.instances]


# -- the fields whose every writer is an assignment --------------------------------------------------------------------------


class Names:
    """The names of the attributes that dynamic code stores, and the classes (by their places) of the objects that it stores to by a
    name known only when the program runs (setattr(o, n, v)); `every`: such an object may be of any class."""

    def __init__(self) -> None:
        self.names: dict[str, bool] = {}
        self.classes: list[int] = []
        self.every = False

    def expr(self, x: Expr) -> None:
        match x.e:
            case Call(CBuiltin(b)):
                if b.op == "reflect":
                    self.every = True
                elif b.op == "dynamic":
                    if b.name.startswith("setattr:"):
                        self.names[b.name[8:]] = True
                    elif b.name == "builtin:setattr" and self.stores_to(x):
                        pass
                    elif any(part in b.name for part in ("setattr", "__dict__", "vars", "exec", "eval")):
                        self.every = True
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def stores_to(self, x: Expr) -> bool:
        """Whether the object of the setattr() [x] is of a class that is known, which is noted."""
        match x.e:
            case Call(_, xs) if len(xs) > 0:
                t = xs[0].ty
                match xs[0].e:
                    case Call(CBuiltin(Builtin("any_box")), [y]):
                        t = y.ty
                    case _:
                        pass
                match t:
                    case TClass(i):
                        if i not in self.classes:
                            self.classes.append(i)
                        return True
                    case _:
                        return False
            case _:
                return False

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)


def above(c: Cls) -> list[Cls]:
    """The classes above, as they are declared: a generic one itself, which has the methods, and not what it is with its arguments."""
    out: list[Cls] = []
    b = c.base
    while b is not None:
        g = generic_of(b)
        out.append(g)
        b = g.base
    return out


def below(c: Cls) -> list[Cls]:
    out: list[Cls] = []
    for d in c.subclasses:
        out.append(d)
        out.extend(below(d))
    return out


def declares(c: Cls, name: str) -> bool:
    g = c if c.origin is None else c.origin
    return any(f.name == name for f in g.fields) or any(f.name == name for f in g.dfields)


# -- what is known at a place of a body --------------------------------------------------------------------------------------


@dataclass(eq=False)
class Env:
    """Of locals, and of the fields of the objects that the body names (one that is not here is settled). Two names may be
    of one object."""

    vars: dict[int, Range]
    mine: dict[tuple[int, Key], Range]

    def with_var(self, v: int, r: Range) -> Env:
        made = dict(self.vars)
        made[v] = r
        return Env(made, self.mine)

    def with_field(self, o: int, k: Key, r: Range) -> Env:
        made = dict(self.mine)
        made[o, k] = r
        return Env(self.vars, made)

    def without(self, ids: list[int]) -> Env:
        return self if len(ids) == 0 else Env({v: r for v, r in self.vars.items() if v not in ids}, self.mine)


@dataclass(eq=False)
class Cuts:
    holds: Env
    fails: Env


class Steps:
    """What an expression is a step from."""

    def __init__(self, folding: Folding, places: Places) -> None:
        self.folding = folding
        self.places = places

    def small_step(self, x: Expr) -> bool:
        n = self.folding.const_big(x)
        return n is not None and abs(n) <= LONGEST_STEP

    def place_of(self, x: Expr) -> Key | None:
        match x.e:
            case Local(v) if v.ty == TInt():
                return self.places.owner(v)
            case Field(_, f, c) if f.ty == TInt():
                return key(c, f)
            case Call(callee) if x.ty == TInt():
                return result_key(callee)
            case _:
                return None

    def step_of(self, x: Expr) -> Key | None:
        """A place's own value, or one a small constant more or less: what a stepped place may be given, with a test."""
        match x.e:
            case Arith("add", a, b) if x.ty == TInt() and self.folding.const_big(a) is not None:
                return self.place_of(b) if self.small_step(a) else None
            case Arith("add" | "sub", a, b) if x.ty == TInt():
                return self.place_of(a) if self.small_step(b) else None
            case _:
                return self.place_of(x)


class Written:
    """The values a body gives the fields, when they hold what `known` says before it. `follow`: whether nothing sees a
    value before the body's own next step."""

    def __init__(
        self,
        ranges: Ranges,
        effects: Effects,
        follow: bool,
        known: dict[Key, Kept],
        body: Body,
        places: Places,
        steps: dict[Key, bool],
        gives: list[Given] | None = None,
        awaited: dict[Key, bool] | None = None,
    ) -> None:
        self.places = places
        self.steps = steps
        self.gives = gives
        self.awaited: dict[Key, bool] = {} if awaited is None else awaited
        self.result = body.result
        self.ranges = ranges
        self.folding = Folding(ranges.ints)
        self.finder = Steps(self.folding, places)
        self.effects = effects
        self.follow = follow
        self.known = known
        self.out: dict[Key, Kept] = {}
        params = [q.var for q in body.params]
        whole = Whole(lambda c, f: held_in(known, c, f), lambda v: held_at(known, places.owner(v)), lambda g: held_at(known, result_key(g)))
        found = Analysis(ranges, effects.program.enums, lambda line, col: "", params, body.body, whole)
        self.found = found.walk
        self.locals = {r.var.id: r.info.range for r in found.locals}
        self.whole(Env({}, {}), body.body)

    def place(self, c: Cls, f: FieldRec) -> Key | None:
        return place_in(self.known, c, f)

    # -- what is stepped --

    def stepped_to(self, k: Key, x: Expr, r: Range) -> Range:
        at = self.finder.step_of(x) if k in self.steps else None
        return tested(self.ranges, r) if at is not None and at in self.steps else r

    def give_place(self, k: Key, x: Expr, env: Env) -> None:
        gives = self.gives
        if gives is not None:
            gives.append(Given(k, self.value(env, x), self.finder.step_of(x)))
        if k in self.known or k in self.awaited:
            self.add(k, self.stepped_to(k, x, self.value(env, x)), True)

    def arguments(self, env: Env, s: Stmt) -> None:
        """What the calls in the statement give to parameters, whatever ran before them in it."""
        found: list[tuple[Key, Expr]] = []
        for x in stmt_exprs(s):
            given_in(x, found)
        match s.s:
            case BaseInit(m, args):
                found.extend([(meth_place(m, q.name), a) for q, a in zip(m.params, args)])
            case _:
                pass
        if len(found) == 0:
            return
        at = self.settle(env)
        match s.s:
            case Assign() | AugLocal() | Unpack() | SetField() | AugField() | ExprStmt() | If() | Return() | Raise() | BaseInit():
                pass
            case _:
                at = at.without(defined_ids([s]))
        for k, x in found:
            self.give_place(k, x, at)

    # -- what runs nothing of the program's and cannot raise --

    def whole_op(self, op: str, b: Expr) -> bool:
        if op in ("add", "sub", "mult", "bitand", "bitor", "bitxor"):
            return True
        n = self.folding.const_big(b)
        if n is None:
            return False
        if op == "floordiv" or op == "mod":
            return n != 0
        if op == "pow":
            return 0 <= n < 1 << 6
        return (op == "lshift" or op == "rshift") and 0 <= n < 1 << 15

    def quiet(self, x: Expr) -> bool:
        if self.folding.folds(x):
            return True
        match x.e:
            case IntLit() | FloatLit() | StrLit():
                return True
            case Leaf(kind):
                return kind in ("bool", "none", "self", "enum_member")
            case Local(v):
                return v.forward_flag is None and not v.maybe_unbound
            case ConstRef(k):
                return number(k.ty)
            case Field(o, f, owner):
                return self.quiet_field(o, owner, f)
            case Arith(op, a, b):
                if x.ty == TInt() and a.ty == TInt() and b.ty == TInt():
                    return self.whole_op(op, b) and self.quiet(a) and self.quiet(b)
                if x.ty == TFloat() and op in ("add", "sub", "mult"):
                    return number(a.ty) and number(b.ty) and self.quiet(a) and self.quiet(b)
                return False
            case Neg(a):
                return number(a.ty) and self.quiet(a)
            case Compare(_, a, b):
                return number(a.ty) and number(b.ty) and self.quiet(a) and self.quiet(b)
            case Chain(xs):
                return all(number(y.ty) and self.quiet(y) for y in xs)
            case BoolOp(xs):
                return all(self.quiet(y) for y in xs)
            case Not(y) | Test("is_none", y):
                return self.quiet(y)
            case Test("truth", y):
                return number(y.ty) and self.quiet(y)
            case IfExp(c, a, b):
                return self.quiet(c) and self.quiet(a) and self.quiet(b)
            case Widen(y):
                return self.plain_storage(y.ty) and self.quiet(y)
            case Call(CBuiltin(made), xs):
                known = ("snakehead::abs_int", MIN_OF, MAX_OF, "snakehead::Int")
                if made.op != "runtime" or made.form != "function" or made.cpp not in known:
                    return False
                return all(number(y.ty) and self.quiet(y) for y in xs)
            case _:
                return False

    def plain_storage(self, t: Ty) -> bool:
        match t:
            case TBool():
                return True
            case TFixed(name):
                return name[0] in "iu" and name != "u64"
            case TLiteral(TInt() | TBool()):
                return True
            case _:
                return False

    def quiet_object(self, o: Expr) -> bool:
        match o.ty:
            case TClass(i):
                k = self.effects.program.classes[i]
                g = k if k.origin is None else k.origin
                return g.kind != "protocol" and not k.host and self.quiet(o)
            case _:
                return False

    def quiet_field(self, o: Expr, c: Cls, f: FieldRec) -> bool:
        return self.quiet_object(o) and not self.effects.checked_field(o, f)

    # -- the stores --

    def add(self, k: Key, r: Range, settled: bool) -> None:
        zero = self.ranges.of(0, 0)
        if k in self.out:
            p = self.out[k]
            self.out[k] = Kept(self.ranges.hull(p.settled, r) if settled else p.settled, self.ranges.hull(p.held, r))
        else:
            self.out[k] = Kept(r if settled else zero, r)

    def settle(self, env: Env) -> Env:
        for (_, k), r in env.mine.items():
            self.add(k, r, True)
        return Env(env.vars, {})

    def renamed(self, ids: list[int], env: Env) -> Env:
        """The locals are given other values: what they named is so no more, and its fields are as they are."""
        gone = {at: r for at, r in env.mine.items() if at[0] in ids}
        if len(gone) == 0:
            return env
        self.settle(Env(env.vars, gone))
        return Env(env.vars, {at: r for at, r in env.mine.items() if at not in gone})

    def of_any(self, env: Env, k: Key) -> Range:
        """The field of an object that is not known to be one of those named, which may be any of them."""
        out = self.known[k].settled
        for (_, other), r in env.mine.items():
            if other == k:
                out = self.ranges.hull(out, r)
        return out

    def read(self, env: Env, o: Expr, k: Key) -> Range:
        named = named_object(o)
        if named is not None and (named, k) in env.mine:
            return env.mine[named, k]
        return self.of_any(env, k)

    def store(self, env: Env, o: Expr, k: Key, r: Range) -> Env:
        named = named_object(o) if self.follow else None
        self.add(k, r, named is None)
        mine = {at: self.ranges.hull(m, r) if at[1] == k else m for at, m in env.mine.items()}
        if named is not None:
            mine[named, k] = r
        return Env(env.vars, mine)

    # -- expressions --

    def exponent(self, op: str, x: Expr) -> int | None:
        return self.folding.const_value(x) if op == "pow" and self.folding.exact(x) else None

    def value(self, env: Env, x: Expr) -> Range:
        exprs = self.found.exprs
        r = exprs[id(x)].info.range if id(x) in exprs else no_range("")
        if x.ty != TInt():
            own = self.found.type_range(x.ty)
            return r if own is None else own
        own = self.own(env, x)
        return r if own is None else self.ranges.meet(own, r)

    def own(self, env: Env, x: Expr) -> Range | None:
        q = self.ranges
        match x.e:
            case Local(v) if factable(v):
                return env.vars[v.id] if v.id in env.vars else None
            case Field(o, f, owner):
                k = self.place(owner, f)
                return None if k is None else self.read(env, o, k)
            case Arith(op, a, b) if a.ty == TInt() and b.ty == TInt():
                return q.binop(op, self.value(env, a), self.value(env, b), self.exponent(op, b))
            case Neg(a) if a.ty == TInt():
                return q.neg(self.value(env, a))
            case IfExp(c, a, b):
                # (a call in a branch may store into what the test read)
                t = self.cuts(env, c) if self.quiet(x) else Cuts(env, env)
                return q.hull(self.value(t.holds, a), self.value(t.fails, b))
            case Call(CBuiltin(made), args) if made.op == "runtime" and made.form == "function":
                if made.cpp == "snakehead::abs_int" and len(args) == 1:
                    return q.abs(self.value(env, args[0]))
                if made.cpp == MIN_OF and len(args) == 2:
                    return q.min(self.value(env, args[0]), self.value(env, args[1]))
                if made.cpp == MAX_OF and len(args) == 2:
                    return q.max(self.value(env, args[0]), self.value(env, args[1]))
                return None
            case _:
                return None

    def cut(self, env: Env, x: Expr, op: str, other: Range) -> Env:
        return self.into(env, x, cut([Fact(0, op, other.lo, other.hi, [])], 0, self.value(env, x)))

    def into(self, env: Env, x: Expr, r: Range) -> Env:
        match x.e:
            case Local(v) if factable(v):
                return env.with_var(v.id, r)
            case Field(o, f, owner) if self.follow:
                named = named_object(o)
                k = self.place(owner, f)
                return env if named is None or k is None else env.with_field(named, k, r)
            case _:
                return env

    def pair(self, env: Env, op: str, a: Expr, b: Expr) -> Env:
        if a.ty != TInt() or b.ty != TInt():
            return env
        ra = self.value(env, a)
        rb = self.value(env, b)
        return self.cut(self.cut(env, a, op, rb), b, TURNED[op], ra)

    def apart(self, env: Env, x: Expr, y: Expr) -> Env:
        """x != n: where n is an end of what x may be, the end is the next."""
        n = self.folding.const_big(y)
        if n is None or x.ty != TInt():
            return env
        r = self.value(env, x)
        lo = fin(n + 1) if r.lo == fin(n) else r.lo
        hi = fin(n - 1) if r.hi == fin(n) else r.hi
        if (lo == r.lo and hi == r.hi) or less(hi, lo):
            return env
        return self.into(env, x, self.ranges.make(lo, hi))

    def differ(self, env: Env, a: Expr, b: Expr) -> Env:
        if a.ty != TInt() or b.ty != TInt():
            return env
        return self.apart(self.apart(env, a, b), b, a)

    def cuts(self, env: Env, c: Expr) -> Cuts:
        """What is known where the condition holds, and where it does not."""
        if not self.quiet(c):
            return Cuts(env, env)
        match c.e:
            case Compare("ne", a, b):
                return Cuts(self.differ(env, a, b), self.pair(env, "eq", a, b))
            case Compare("eq", a, b):
                return Cuts(self.pair(env, "eq", a, b), self.differ(env, a, b))
            case Compare(op, a, b) if op in TURNED:
                fails = self.pair(env, OPPOSITE[op], a, b) if op in OPPOSITE else env
                return Cuts(self.pair(env, op, a, b), fails)
            case Chain(xs, ops):
                holds = env
                for i, op in enumerate(ops):
                    if op in TURNED:
                        holds = self.pair(holds, op, xs[i], xs[i + 1])
                return Cuts(holds, env)
            case BoolOp(xs, is_and):
                now = env
                for y in xs:
                    t = self.cuts(now, y)
                    now = t.holds if is_and else t.fails
                return Cuts(now, env) if is_and else Cuts(env, now)
            case Not(y):
                t = self.cuts(env, y)
                return Cuts(t.fails, t.holds)
            case _:
                return Cuts(env, env)

    # -- statements --

    def give(self, env: Env, v: Var, r: Range) -> Env:
        return env.with_var(v.id, r) if factable(v) else env

    def join(self, a: Env | None, b: Env | None) -> Env | None:
        if a is None or b is None:
            return b if a is None else a
        q = self.ranges
        vars = {v: q.hull(r, b.vars[v]) for v, r in a.vars.items() if v in b.vars}
        mine: dict[tuple[int, Key], Range] = {}
        for at in list(a.mine) + [at for at in b.mine if at not in a.mine]:
            ra = a.mine[at] if at in a.mine else self.of_any(a, at[1])
            rb = b.mine[at] if at in b.mine else self.of_any(b, at[1])
            mine[at] = q.hull(ra, rb)
        return Env(vars, mine)

    def block(self, env: Env, body: list[Stmt]) -> Env | None:
        """The state after a block; None: its end is not reached."""
        now: Env | None = env
        for s in body:
            if now is None:
                self.stmt(Env({}, {}), s)  # (code that does not run)
            else:
                now = self.stmt(now, s)
        return now

    def whole(self, env: Env, body: list[Stmt]) -> None:
        end = self.block(env, body)
        if end is not None:
            self.settle(end)

    def after(self, env: Env, quiet: bool) -> Env:
        return env if quiet else self.settle(env)

    def stmt(self, env: Env, s: Stmt) -> Env | None:
        comps: list[list[Stmt]] = []
        for x in stmt_exprs(s):
            add_comp_blocks(x, comps)
        for b in comps:
            env = env.without(defined_ids(b))
        for b in comps:
            self.whole(Env(env.vars, {}), b)
        self.arguments(env, s)
        match s.s:
            case Assign(v, x):
                env = self.after(env, self.quiet(x))
                return self.renamed([v.id], self.give(env, v, self.value(env, x)))
            case AugLocal(v, op, x):
                ints = v.ty == TInt() and x.ty == TInt()
                env = self.after(env, ints and self.whole_op(op, x) and self.quiet(x))
                if not ints:
                    return env.without([v.id])
                old = env.vars[v.id] if factable(v) and v.id in env.vars else self.locals.get(v.id, no_range(""))
                return self.give(env, v, self.ranges.binop(op, old, self.value(env, x), self.exponent(op, x)))
            case Unpack(vs, x):
                match x.e:
                    case Items(xs, False) if len(xs) == len(vs):
                        env = self.after(env, all(self.quiet(y) for y in xs))
                        rs = [self.value(env, y) for y in xs]
                        for v, r in zip(vs, rs):
                            env = self.give(env, v, r)
                        return self.renamed([v.id for v in vs], env)
                    case _:
                        ids = [v.id for v in vs]
                        return self.renamed(ids, self.after(env, self.quiet(x)).without(ids))
            case SetField(o, x, owner, f):
                env = self.after(env, self.quiet(x) and self.quiet_object(o))
                gives = self.gives
                at = key(owner, f) if f.ty == TInt() else None
                if gives is not None and at is not None:
                    gives.append(Given(at, self.value(env, x), self.finder.step_of(x)))
                k = self.place(owner, f)
                return env if k is None else self.store(env, o, k, self.stepped_to(k, x, self.value(env, x)))
            case AugField(o, f, op, x, owner):
                ints = f.ty == TInt() and x.ty == TInt()
                env = self.after(env, ints and self.whole_op(op, x) and self.quiet(x) and self.quiet_field(o, owner, f))
                step = (op == "add" or op == "sub") and self.finder.small_step(x)
                gives = self.gives
                at = key(owner, f) if f.ty == TInt() else None
                if gives is not None and at is not None:
                    gives.append(Given(at, no_range(""), at if step else self.finder.step_of(x)))
                k = self.place(owner, f)
                if k is None:
                    return env
                r = self.ranges.binop(op, self.read(env, o, k), self.value(env, x), self.exponent(op, x))
                if step and k in self.steps:
                    r = tested(self.ranges, r)
                return self.store(env, o, k, r)
            case ExprStmt(x):
                return self.after(env, self.quiet(x))
            case If(c, a, b):
                env = self.after(env, self.quiet(c))
                t = self.cuts(env, c)
                return self.join(self.block(t.holds, a), self.block(t.fails, b))
            case Simple("pass" | "super_init"):
                return env
            case Return(given) if given is not None:
                env = self.after(env, self.quiet(given))
                result = self.result
                if result is not None:
                    self.give_place(result, given, env)
                self.settle(env)
                return None
            case Return() | Raise() | Simple():
                self.settle(env)
                return None
            case While(c, b):
                env = self.settle(env).without(defined_ids([s]))
                t = self.cuts(env, c)
                self.whole(t.holds, b)
                return env if has_break(b) else t.fails
            case _:
                env = self.settle(env).without(defined_ids([s]))
                for b in stmt_blocks(s):
                    self.whole(env, b)
                return env


# -- the fixed point ---------------------------------------------------------------------------------------------------------


# From the third round a bound that grows goes to the next of these, and past the last there is none.
STEPS = [-(1 << 48), -(1 << 32), -(1 << 16), -(1 << 8), (1 << 8) - 1, (1 << 16) - 1, (1 << 32) - 1, (1 << 48) - 1]
MOST_ROUNDS = 24  # fields may still wait for each other, one a round

# The longest step with a test, and the size of what else is stored in a place that is stepped
LONGEST_STEP = 256
MOST_STORED = 1 << 48


def inside(a: Range, b: Range) -> bool:
    """Whether every value of a is one of b."""
    return not less(a.lo, b.lo) and not less(b.hi, a.hi)


def tested(q: Ranges, r: Range) -> Range:
    """What is left of a range after the test of a step."""
    least = fin(-(1 << 61))
    most = fin((1 << 61) - 1)
    return q.make(lower(higher(r.lo, least), most), lower(higher(r.hi, least), most))


@dataclass(eq=False)
class Given:
    """A value given to a place: its range, and the place that it is a step from."""

    to: Key
    range: Range
    step: Key | None


def given_in(x: Expr, out: list[tuple[Key, Expr]]) -> None:
    match x.e:
        case Call(callee, args):
            for k, a in zip(called(callee, len(args)), args):
                if k is not None:
                    out.append((k, a))
        case _:
            pass
    for y in children(x):
        given_in(y, out)


class Compared:
    """The constants that a parameter or a field is compared with, and their neighbours: `if n != 1: f(n - 1)` ends at 1, which
    no round down finds, as the test takes away one value and not all that are past it. The first few."""

    def __init__(self, places: Places) -> None:
        self.steps = Steps(FOLDING, places)
        self.found: dict[Key, list[int]] = {}

    def note(self, x: Expr, y: Expr) -> None:
        n = FOLDING.const_big(y)
        k = self.steps.step_of(x)
        if n is not None and k is not None and abs(n) < 1 << 48:
            ns = self.found.setdefault(k, [])
            if len(ns) < 8 and n not in ns:
                ns.insert(0, n)

    def along(self, xs: list[Expr]) -> None:
        for i in range(len(xs) - 1):
            self.note(xs[i], xs[i + 1])
            self.note(xs[i + 1], xs[i])

    def expr(self, x: Expr) -> None:
        match x.e:
            case Compare(_, a, b) if a.ty == TInt() and b.ty == TInt():
                self.along([a, b])
            case Chain(xs):
                self.along(xs)
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)

    def bounds(self) -> dict[Key, list[int]]:
        return {k: sorted(set([m for n in ns for m in (n - 1, n, n + 1)] + STEPS)) for k, ns in self.found.items()}


class Uses:
    """The functions that are used as values, and the names by which dynamic code asks for one."""

    def __init__(self) -> None:
        self.values: dict[str, bool] = {}
        self.names: dict[str, bool] = {}
        self.every = False

    def expr(self, x: Expr) -> None:
        match x.e:
            case Closure(f) | FuncRef(f) | GenericRef(f):
                self.values[func_key(f)] = True
            case BoundMethod(_, m):
                self.values[meth_key(m)] = True
            case Call(CBuiltin(b)):
                if b.op == "reflect":
                    self.every = True
                elif b.op == "dynamic":
                    at = b.name.find(":")
                    if at >= 0:
                        self.names[b.name[at + 1 :].split("/")[0]] = True
                    elif any(part in b.name for part in ("getattr", "__dict__", "vars", "exec", "eval")):
                        self.every = True
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)


@dataclass(eq=False)
class Writer:
    body: Body
    names: list[Key]  # the fields that it stores into or reads
    own: list[Key]  # its own parameters that wait for a call
    given: list[Kept | None] | None = None  # what they were when `out` was found
    waited: list[bool] | None = None
    out: dict[Key, Kept] | None = None


class FieldRanges:
    """The fields, parameters and results proven to hold small ints alone, with their ranges."""

    def __init__(self, effects: Effects) -> None:
        self.p: Program = effects.program
        self.effects = effects
        self.ranges = Ranges(FOLDING.ints)
        self.follow = all(m.name != "threading" for m in self.p.modules)
        self.proven: dict[Key, Kept] = {}
        # the fields that only count, whose ranges the program tests where it runs
        self.counters: dict[Key, Range] = {}
        # the parameters and results; those that are stepped are tested where they are given
        self.params: dict[Key, Range] = {}
        self.stepped: dict[Key, bool] = {}
        self.places = Places()
        self.steps: dict[Key, bool] = {}
        self.fields: dict[Key, bool] = {}
        self.writers: list[Writer] = []
        self.first: dict[Key, Kept] = {}
        # the parameters that have no value before a call gives them one, and those that still wait for it
        self.awaited: dict[Key, bool] = {}
        self.shared: dict[int, list[Var]] = {}  # the parameters of generators, by id
        self.waiting: dict[Key, bool] = {}
        self.zeros: dict[Key, Kept] = {}  # what is given to those that no call that runs gives one
        self.limits: dict[Key, list[int]] = {}
        if self.ranges.ints.big and not self.p.reflects:
            self.solve()

    def range(self, c: Cls, f: FieldRec) -> Range | None:
        k = key(c, f) if f.ty == TInt() else None
        if k is None:
            return None
        return self.proven[k].held if k in self.proven else self.counters.get(k)

    def param(self, v: Var) -> Range | None:
        k = self.places.owner(v)
        return None if k is None else self.params.get(k)

    def result(self, callee: Callee) -> Range | None:
        k = result_key(callee)
        return None if k is None else self.params.get(k)

    def whole(self) -> Whole:
        return Whole(self.range, self.param, self.result)

    def bodies(self) -> list[Body]:
        out: list[Body] = []
        for f in self.effects.funcs:
            out.extend(func_bodies(f))
        for m in self.effects.meths:
            out.extend(meth_bodies(m))
        for mod in self.p.modules:
            if mod.main is not None and mod.main not in self.effects.funcs:
                out.extend(func_bodies(mod.main))
        return [b for b in out if len(b.body) > 0]

    def plain(self, c: Cls, library: dict[str, bool]) -> bool:
        if c.kind != "plain" or c.dataclass or c.value or c.builtin or c.host or c.module in library:
            return False
        return all(not b.host and not b.builtin for b in above(c))

    def candidates(self, bodies: list[Body]) -> None:
        named = Names()
        for b in bodies:
            named.block(b.body)
        if named.every:
            return
        q = self.ranges
        library = {m.name: True for m in self.p.modules if "stdlib/" in m.path}
        classes = [c for m in self.p.modules for c in m.classes]
        stored: list[Cls] = []  # (an object of one may be given any attribute)
        for i in named.classes:
            d = self.p.classes[i]
            stored.append(d if d.origin is None else d.origin)
        for c in classes:
            if c.kind == "protocol":
                for f in c.fields:
                    named.names[f.name] = True
        for c in classes:
            if self.plain(c, library):
                kin = above(c) + below(c)
                if any(d is k for d in stored for k in [c] + kin):
                    continue
                for f in c.fields:
                    first = q.of(0, 0)
                    if f.default is not None:
                        n = FOLDING.const_big(f.default)
                        if n is None:
                            continue
                        first = q.hull(first, q.of(n, n))
                    if f.ty != TInt() or f.name in named.names or f.name in c.object_values:
                        continue
                    if not any(declares(d, f.name) for d in kin):
                        # (zero: what the member holds before anything is stored)
                        self.first[(c.module, c.name, f.name)] = Kept(first, first)

    def given_body(self, b: Body, module: str, func: str, result: Ty, out: list[tuple[Key, Range | None, Var | None, Body]]) -> None:
        q = self.ranges
        if result == TInt():
            out.append(((module, func, RESULT), q.of(0, 0), None, b))
        assigned = defined_ids(b.body)
        for p in b.params:
            v = p.var
            first: Range | None = None
            if p.default is not None:
                n = FOLDING.const_big(p.default)
                if n is None or abs(n) >= 1 << 31:
                    continue
                first = q.of(n, n)
            if p.ty != TInt() or v.ty != TInt() or v.boxed or v.is_global or v.forward_flag is not None or v.id in assigned:
                continue
            if any(w is v for w in self.shared.get(v.id, [])):
                continue
            if p.kind != "var_args" and p.kind != "kw_args":
                out.append(((module, func, p.name), first, v, b))

    def parameters(self, bodies: list[Body]) -> None:
        """Each parameter of plain int that has no writer but the calls that name its function, with its default (none: it has a value
        once a call of it is met, and its function is not looked at before); and the results of these functions, with zero."""
        uses = Uses()
        for b in bodies:
            for p in b.params:
                if p.default is not None:
                    uses.expr(p.default)
            uses.block(b.body)
        if uses.every:
            return
        library = {m.name: True for m in self.p.modules if "stdlib/" in m.path}
        dynamic = {m.name: True for m in self.p.modules if m.dynamic}
        classes = [c for m in self.p.modules for c in m.classes]
        for c in classes:
            if c.kind == "protocol":
                for m in c.methods:
                    uses.names[m.name] = True
        # (a nested generator is a function of its own that has the variables it reads as parameters: one variable, in two bodies)
        for mod in self.p.modules:
            for f in mod.funcs:
                if f.generator:
                    for p in f.params:
                        self.shared.setdefault(p.var.id, []).append(p.var)
        by_body = {id(b.body): b for b in bodies}
        out: list[tuple[Key, Range | None, Var | None, Body]] = []
        for mod in self.p.modules:
            if mod.name in library or mod.name in dynamic:
                continue
            for f in mod.funcs:
                plain = not f.host and not f.generator and not f.decorated and f is not mod.main
                if plain and len(f.instances) == 0 and len(f.captures) == 0 and len(f.tparams) == 0:
                    if func_key(f) not in uses.values and f.name not in uses.names and id(f.body) in by_body:
                        self.given_body(by_body[id(f.body)], f.module, func_key(f), f.result, out)
        for c in classes:
            if c.module in library or len(dynamic) > 0 or c.builtin or c.host or c.value or c.kind == "protocol":
                continue
            kin = above(c)
            if any(b.host or b.builtin for b in kin):
                continue
            for m in c.methods:
                special = m.name.startswith("__") and m.name.endswith("__")
                if m.name != "__init__" and (special or any(n.name == m.name for b in kin for n in b.methods)):
                    continue
                plain = not m.host and not m.is_virtual and len(m.overrides) == 0 and (not m.decorated or m.static)
                if plain and len(m.instances) == 0 and len(m.tparams) == 0:
                    if meth_key(m) not in uses.values and m.name not in uses.names and id(m.body) in by_body:
                        self.given_body(by_body[id(m.body)], m.cls.module, meth_key(m), m.result, out)
        count: dict[Key, int] = {}
        for k, _, _, _ in out:
            count[k] = count.get(k, 0) + 1
        for k, first, v, b in out:
            if count[k] == 1:  # (functions made at one place have one key)
                if first is None:
                    self.awaited[k] = True
                else:
                    self.first[k] = Kept(first, first)
                if v is None:
                    b.result = k
                else:
                    self.places.add(v, k)

    def note(self, k: Key | None, out: list[Key]) -> None:
        if k is not None and (k in self.first or k in self.awaited) and k not in out:
            out.append(k)

    def touched(self, body: list[Stmt], stores: list[Key], reads: list[Key]) -> None:
        for s in body:
            match s.s:
                case SetField(_, _, c, f) if f.ty == TInt():
                    self.note(key(c, f), stores)
                case AugField(_, f, _, _, c) if f.ty == TInt():
                    self.note(key(c, f), stores)
                case BaseInit(m):
                    for q in m.params:
                        self.note(meth_place(m, q.name), stores)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.touched_by(x, stores, reads)
            for b in sub_blocks(s):
                self.touched(b, stores, reads)

    def touched_by(self, x: Expr, stores: list[Key], reads: list[Key]) -> None:
        match x.e:
            case Field(_, f, c) if f.ty == TInt():
                self.note(key(c, f), reads)
            case Call(callee, args):
                for k in called(callee, len(args)):
                    self.note(k, stores)
                self.note(result_key(callee), reads)
            case _:
                pass
        for y in children(x):
            self.touched_by(y, stores, reads)

    def collect(self, known: dict[Key, Kept]) -> dict[Key, Kept]:
        q = self.ranges
        acc = {k: p for k, p in list(self.first.items()) + list(self.zeros.items()) if k in known}
        for w in self.writers:
            if any(k in self.waiting and k not in known for k in w.own):
                continue
            given = [known.get(k) for k in w.names]
            waited = [k in self.waiting for k in w.names]
            out = w.out
            if out is None or w.given != given or w.waited != waited:
                out = Written(q, self.effects, self.follow, known, w.body, self.places, self.steps, None, self.waiting).out
                w.given = given
                w.waited = waited
                w.out = out
            for k, p in out.items():
                acc[k] = Kept(q.hull(acc[k].settled, p.settled), q.hull(acc[k].held, p.held)) if k in acc else p
        return acc

    def holds(self, known: dict[Key, Kept]) -> bool:
        return all(
            k in known and inside(p.settled, known[k].settled) and inside(p.held, known[k].held) for k, p in self.collect(known).items()
        )

    def up(self, b: Bound, steps: list[int]) -> Bound:
        """The next step from a bound that grew."""
        for n in steps:
            if not less(fin(n), b):
                return fin(n)
        return POS_INF

    def down(self, b: Bound, steps: list[int]) -> Bound:
        for n in reversed(steps):
            if not less(b, fin(n)):
                return fin(n)
        return NEG_INF

    def grown(self, turn: int, a: Range, b: Range, steps: list[int]) -> Range:
        if inside(b, a):
            return a
        r = self.ranges.hull(a, b)
        if turn < 2:
            return r
        lo = self.down(r.lo, steps) if less(r.lo, a.lo) else a.lo
        return self.ranges.make(lo, self.up(r.hi, steps) if less(a.hi, r.hi) else a.hi)

    def without_growing(self, known: dict[Key, Kept], next: dict[Key, Kept]) -> dict[Key, Kept]:
        """What still grows is out, with all that is stored beside a read of it."""
        out = {k: True for k, p in known.items() if k not in next or next[k] != p}
        before = -1
        while len(out) > before:
            before = len(out)
            for w in self.writers:
                if any(k in out or k not in next for k in w.names):
                    for k in w.names:
                        out[k] = True
        return {k: p for k, p in next.items() if k not in out}

    def solve(self) -> None:
        bodies = self.bodies()
        self.candidates(bodies)
        self.fields = {k: True for k in self.first}
        self.parameters(bodies)
        if len(self.first) == 0 and len(self.awaited) == 0:
            return
        compared = Compared(self.places)
        for b in bodies:
            compared.block(b.body)
        self.limits = compared.bounds()
        for b in bodies:
            stores: list[Key] = []
            reads: list[Key] = []
            self.note(b.result, stores)
            for p in b.params:
                self.note(self.places.owner(p.var), reads)
            self.touched(b.body, stores, reads)
            if len(stores) > 0:
                own = [k for p in b.params if (k := self.places.owner(p.var)) is not None and k in self.awaited]
                self.writers.append(Writer(b, stores + reads, own))
        known = self.solved()
        # (a place that is stepped gives others a range, and those may let another be stepped)
        for _ in range(3):
            before = self.steps
            steps = dict(before)
            steps.update(self.stepping(bodies, known))
            if len(steps) == len(before):
                break
            self.steps = steps
            for w in self.writers:
                w.out = None
            more = self.solved()
            if len(more) <= len(known):
                self.steps = before
                break
            known = more
        self.proven = {k: r for k, r in known.items() if k in self.fields and k not in self.steps}
        self.counters = {k: r.held for k, r in known.items() if k in self.fields and k in self.steps}
        self.params = {k: r.held for k, r in known.items() if k not in self.fields}
        self.stepped = {k: True for k in self.steps if k in self.params}
        for owned in self.places.owners.values():
            for v, k in owned:
                v.raw = k in self.params

    def solved(self) -> dict[Key, Kept]:
        q = self.ranges
        known = self.first
        self.waiting = dict(self.awaited)
        self.zeros = {}
        turn = 0
        while True:
            found = self.collect(known)
            grown: dict[Key, Kept] = {}
            for k, p in known.items():
                steps = self.limits.get(k, STEPS)
                settled = self.grown(turn, p.settled, found[k].settled, steps)
                held = q.hull(settled, self.grown(turn, p.held, found[k].held, steps))
                # (the widening may pass the end, which no step does)
                grown[k] = Kept(tested(q, settled), tested(q, held)) if k in self.steps else Kept(settled, held)
            for k, p in found.items():
                if k not in known and k in self.waiting:
                    grown[k] = p
            # (one past the small ints is an int as any other, and what is read of it has no range; not yet in the first
            # rounds, where a place has too few of its values: 100 // n while n is zero alone)
            early = turn < 2 and any(not q.small(r.held) for r in grown.values())
            next: dict[Key, Kept] = {}
            for k, r in grown.items():
                if q.small(r.held):
                    next[k] = r
                elif early and k in known:
                    next[k] = known[k]
            # (a place that is out is not waited for: its function runs)
            self.waiting = {k: True for k in self.waiting if k in next or (k not in known and k not in found)}
            left = [k for k in self.waiting if k not in next]
            if not early and next == known:
                if len(left) == 0:
                    break
                # what no call that runs gives one is of a function that does not run, and is as if it were given zero
                self.waiting = {}
                for k in left:
                    self.zeros[k] = Kept(q.of(0, 0), q.of(0, 0))
                    next[k] = self.zeros[k]
                known = next
                turn += 1
                continue
            if turn >= MOST_ROUNDS:
                known = self.without_growing(known, next)
                break
            known = next
            turn += 1
        self.waiting = {}
        # once down: what the widening gave too much, where the smaller ranges hold too
        less_ = {k: Kept(p.settled, q.hull(p.settled, p.held)) for k, p in self.collect(known).items()}
        if self.holds(less_):
            return less_
        return known if self.holds(known) else {}

    def stepping(self, bodies: list[Body], known: dict[Key, Kept]) -> dict[Key, bool]:
        """The places that may be stepped, given the ranges known: each value stored is within 2**48, or a step from one of
        them. (Not one that is only a small int, which may be near the end: the program would stop where nothing counted.)"""
        near = self.ranges.of(-MOST_STORED, MOST_STORED)
        every: list[Given] = []
        for b in bodies:
            Written(self.ranges, self.effects, True, known, b, self.places, {}, every)
        gives = [g for g in every if (g.to in self.first or g.to in self.awaited) and g.to not in known]
        out = {g.to: True for g in gives if g.to in self.awaited or inside(self.first[g.to].held, near)}
        before = -1
        while len(out) != before:
            before = len(out)
            for g in gives:
                if g.to in out and not inside(g.range, near) and (g.step is None or g.step not in out):
                    del out[g.to]
        return out
