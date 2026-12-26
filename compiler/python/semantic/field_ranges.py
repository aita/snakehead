# SPDX-License-Identifier: MIT
"""The ranges of the int fields of classes, over the whole program (compiler/ocaml/src/semantic/field_ranges.ml, where the
rules are explained; docs/design/program-ranges.md)."""

from __future__ import annotations

from dataclasses import dataclass

from hir.folding import Folding
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugLocal,
    BaseInit,
    BoolOp,
    BoundMethod,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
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
    find_method,
    generic_of,
    is_bridge,
    is_exception_class,
    shown_own,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from hir.callgraph import func_key
from hir.type_ops import field_owner
from semantic.effects import FOLDING, Effects
from semantic.range_walk import (
    MAX_OF,
    MIN_OF,
    OPPOSITE,
    TURNED,
    Analysis,
    Fact,
    FieldRange,
    GivenRange,
    ResultRange,
    cut,
    defined_ids,
    factable,
    has_break,
)
from semantic.ranges import NEG_INF, POS_INF, Bound, Range, Ranges, fin, higher, less, lower, no_range

# What the program stores ints into. A field: its class's module, its class, its name. A parameter: PARAM, its function's key,
# its place among the parameters. A result: RESULT, its function's key, "". (No module has such a name.)
Key = tuple[str, str, str]
PARAM = "parameter"
RESULT = "result"


@dataclass(frozen=True)
class Kept:
    settled: Range  # what a field has wherever other code can look
    held: Range  # every value that is ever stored in it


@dataclass(eq=False)
class Body:
    params: list[Param]
    body: list[Stmt]
    owner: str | None = None  # the key of its function, where every call of that is known


def param_key(k: str, i: int) -> Key:
    return (PARAM, k, str(i))


def result_key(k: str) -> Key:
    return (RESULT, k, "")


# What a parameter holds before a call of its function is seen: nothing
NOTHING = Range(POS_INF, NEG_INF, "")


def is_nothing(r: Range) -> bool:
    return less(r.hi, r.lo)


def key(c: Cls, f: FieldRec) -> Key | None:
    g = field_owner(c, f.name)
    return None if g is None else (g.module, g.name, f.name)


def place_in(known: dict[Key, Kept], c: Cls, f: FieldRec) -> Key | None:
    if f.ty != TInt():
        return None
    k = key(c, f)
    return k if k is not None and k in known else None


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


def is_int_local(x: Expr) -> bool:
    match x.e:
        case Local():
            return x.ty == TInt()
        case _:
            return False


def is_class_object(x: Expr) -> bool:
    match x.e:
        case Call(CBuiltin(b)):
            return b.op == "class_object"
        case _:
            return False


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
    """The names of the attributes that dynamic code stores; `every`: a name is known only when the program runs."""

    def __init__(self) -> None:
        self.names: dict[str, bool] = {}
        self.every = False

    def expr(self, x: Expr) -> None:
        match x.e:
            case Call(CBuiltin(b)):
                if b.op == "reflect":
                    self.every = True
                elif b.op == "dynamic":
                    if b.name.startswith("setattr:"):
                        self.names[b.name[8:]] = True
                    elif any(part in b.name for part in ("setattr", "__dict__", "vars", "exec", "eval")):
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


def above(c: Cls) -> list[Cls]:
    out: list[Cls] = []
    b = c.base
    while b is not None:
        out.append(b)
        b = b.base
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


# -- the functions whose every call is known ---------------------------------------------------------------------------------


@dataclass(eq=False)
class Called:
    key: str
    params: list[Param]
    skip: int  # how many arguments come before the parameters' (the receiver)


@dataclass(eq=False)
class Asked:
    """What the program does with functions beside calling them by name: the keys of those it mentions as values, the
    names by which dynamic code asks for a method, and whether it asks for any."""

    values: dict[str, bool]
    classes: dict[str, bool]
    names: dict[str, bool]
    any_method: bool = False
    any_function: bool = False
    any_init: bool = False
    typed: bool = False  # type(o)
    called: bool = False  # and a call of a value: type(o)(3)


ANY = ("getattr", "method_held", "vars", "globals", "locals", "dir", "module_attribute", "delegates")


def class_key(c: Cls) -> str:
    g = generic_of(c)
    return f"{g.module}.{g.name}"


def own_key(m: Meth) -> str:
    g = generic_of(m.cls)
    return f"m:{g.module}:{g.name}.{m.name}"


class Functions:
    """The functions whose every call is known, by their keys; a method and those that override it share theirs."""

    def __init__(self, effects: Effects, bodies: list[Body]) -> None:
        p = effects.program
        self.p = p
        self.known: dict[str, list[Param]] = {}
        self.result: dict[str, Ty] = {}
        self.families: dict[str, str] = {}
        self.bodies: dict[str, list[Body]] = {}
        self.asked = Asked({}, {}, {})
        self.library = {m.name: True for m in p.modules if "stdlib/" in m.path}
        self.joined: dict[str, str] = {}
        self.methods = effects.meths
        self.functions = effects.funcs
        self.find_families()
        for b in bodies:
            self.block(b.body)
        self.find()

    def top(self, k: str) -> str:
        while k in self.joined:
            k = self.joined[k]
        return k

    def join(self, a: str, b: str) -> None:
        x = self.top(a)
        y = self.top(b)
        if x != y:
            self.joined[x] = y

    def find_families(self) -> None:
        by_class = {(class_key(m.cls), m.name): own_key(m) for m in self.methods}
        for m in self.methods:
            if m.name == "__init__":
                continue  # (each is one alone: a class's own runs, and the one above by super())
            for c in above(m.cls):
                at = (class_key(c), m.name)
                if at in by_class:
                    self.join(own_key(m), by_class[at])
            for o in m.overrides:
                self.join(own_key(m), own_key(o))
        for m in self.methods:
            self.families[own_key(m)] = self.top(own_key(m))

    def family(self, m: Meth) -> str:
        k = own_key(m)
        return self.families.get(k, k)

    # -- what is asked --

    def value(self, k: str) -> None:
        self.asked.values[k] = True

    def expr(self, x: Expr) -> None:
        match x.e:
            case Call(CMethod(made), args) if made.static and is_class_object(args[0]):
                for y in args[1:]:  # (C.f(3) of a static method makes no C)
                    self.expr(y)
                return
            case Closure(f) | FuncRef(f) | GenericRef(f):
                self.value(func_key(f))
                for _, g in f.instances:
                    self.value(func_key(g))
            case BoundMethod(_, m):
                self.value(self.family(m))
            case Leaf("type_ref", _, _, TClass(i)):
                self.asked.classes[class_key(self.p.classes[i])] = True
            case Test("type_of"):
                self.asked.typed = True
            case CallValue():
                self.asked.called = True
            case Call(CMethod(m)) if m.name == "__init__":
                self.asked.any_init = True  # (o.__init__(3) runs that of o's class)
            case Call(CBuiltin(b)):
                if b.op == "class_object":
                    self.asked.classes[class_key(self.p.classes[b.ref])] = True
                elif b.op == "dynamic":
                    self.dynamic(b.name)
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def dynamic(self, spec: str) -> None:
        op, _, rest = spec.partition(":")
        name = rest.split(",")[0].split("/")[0]
        if op == "getattr" or op == "callmethod":
            if name == "":
                self.asked.any_method = True
            else:
                self.asked.names[name] = True
        elif op == "call":
            self.asked.called = True
        elif op == "builtin" and name in ANY:
            self.asked.any_method = True
            self.asked.any_function = True
        elif op == "builtin" and name.startswith("type"):
            self.asked.typed = True

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)

    # -- which are known --

    def plain_params(self, ps: list[Param], body: list[Stmt], captured: dict[int, bool]) -> bool:
        return len(body) > 0 and all(p.kind != "var_args" and p.kind != "kw_args" and p.var.id not in captured for p in ps)

    def func_ok(self, f: Func, captured: dict[int, bool]) -> bool:
        if f.host or f.generator or f.is_async or len(f.instances) > 0 or len(f.captures) > 0 or f.captures_self is not None:
            return False
        if len(f.tparams) > 0 or self.asked.any_function or f.module in self.library or func_key(f) in self.asked.values:
            return False
        return self.plain_params(f.params, f.body, captured)

    def class_ok(self, c: Cls) -> bool:
        if c.kind != "plain" or c.value or c.dataclass or c.builtin or c.host or c.module in self.library:
            return False
        if len(c.tparams) > 0 or len(c.targs) > 0 or c.origin is not None or is_exception_class(c):
            return False
        return all(not b.host and not b.builtin for b in above(c))

    def init_ok(self, c: Cls) -> bool:
        if self.asked.any_init or self.asked.typed and self.asked.called:
            return False
        return all(class_key(d) not in self.asked.classes for d in [c] + above(c) + below(c))

    def meth_ok(self, m: Meth, captured: dict[int, bool], setters: list[int], protocol: dict[str, bool]) -> bool:
        if m.host or m.is_async or len(m.instances) > 0 or len(m.tparams) > 0 or m.user_property or m.index in setters:
            return False
        if not self.class_ok(m.cls) or is_bridge(m) or shown_own(m.name) != m.name:
            return False
        if self.family(m) in self.asked.values or m.name in protocol:
            return False
        if m.name == "__init__":
            if not self.init_ok(m.cls):
                return False
        elif m.name.startswith("__") or self.asked.any_method or m.name in self.asked.names:
            return False
        return self.plain_params(m.params, m.body, captured)

    def find(self) -> None:
        captured: dict[int, bool] = {}
        for f in self.functions:
            for v in f.captures:
                captured[v.id] = True
        setters = [m.setter.index for m in self.methods if m.setter is not None]
        protocol = {m.name: True for c in self.p.classes if c.kind == "protocol" for m in c.methods}
        for f in self.functions:
            if self.func_ok(f, captured):
                k = func_key(f)
                self.known[k] = f.params
                self.result[k] = f.result
                self.bodies.setdefault(k, []).append(Body(f.params, f.body))
        groups: dict[str, list[Meth]] = {}
        for m in self.methods:
            groups.setdefault(self.family(m), []).append(m)
        for k, ms in groups.items():
            first = ms[0]
            if all(self.meth_ok(m, captured, setters, protocol) and self.same_shape(m, first) for m in ms):
                self.known[k] = first.params
                self.result[k] = first.result
                self.bodies[k] = [Body(m.params, m.body) for m in ms]

    def same_shape(self, a: Meth, b: Meth) -> bool:
        """Which are ints."""
        if (a.result == TInt()) != (b.result == TInt()) or len(a.params) != len(b.params):
            return False
        return all((p.ty == TInt()) == (q.ty == TInt()) for p, q in zip(a.params, b.params))

    def callee(self, c: Callee) -> Called | None:
        match c:
            case CFunc(f):
                return self.called(func_key(f), 0)
            case CMethod(m) | CSuper(m):
                return self.called(self.family(m), 1)
            case CCtor(k):
                init = find_method(k, "__init__")
                return None if init is None else self.called(self.family(init), 0)
            case _:
                return None

    def called(self, k: str, skip: int) -> Called | None:
        return Called(k, self.known[k], skip) if k in self.known else None

    def slots(self) -> list[Key]:
        """The parameters that may be held as machine integers, plain ints that no body of the family assigns; the results."""
        out: list[Key] = []
        for k, bodies in self.bodies.items():
            assigned = [defined_ids(b.body) for b in bodies]
            for i, p in enumerate(self.known[k]):
                if p.ty == TInt() and all(self.free(b.params[i].var, ids) for b, ids in zip(bodies, assigned)):
                    out.append(param_key(k, i))
            if self.result[k] == TInt():
                out.append(result_key(k))
        return out

    def free(self, v: Var, assigned: list[int]) -> bool:
        return v.ty == TInt() and not v.boxed and v.forward_flag is None and v.id not in assigned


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


def result_in(ranges: Ranges, functions: Functions, known: dict[Key, Kept], c: Callee) -> Range | None:
    at = functions.callee(c)
    if at is None or result_key(at.key) not in known:
        return None
    # (no return is seen yet: what follows the call does not run, whatever its value)
    r = known[result_key(at.key)].held
    return ranges.of(0, 0) if is_nothing(r) else r


class Written:
    """The values a body gives the fields, when they hold what `known` says before it. `follow`: whether nothing sees a
    value before the body's own next step."""

    def __init__(
        self, ranges: Ranges, effects: Effects, functions: Functions, follow: bool, known: dict[Key, Kept], body: Body
    ) -> None:
        self.functions = functions
        self.owner = body.owner
        self.ranges = ranges
        self.folding = Folding(ranges.ints)
        self.effects = effects
        self.follow = follow
        self.known = known
        self.out: dict[Key, Kept] = {}
        params = [q.var for q in body.params]
        held: FieldRange = lambda c, f: held_in(known, c, f)
        start: dict[int, Range] = {}
        owner = body.owner
        if owner is not None:
            for i, v in enumerate(params):
                if param_key(owner, i) in known:
                    start[v.id] = known[param_key(owner, i)].held
        given: GivenRange = lambda v: start.get(v.id)
        gives: ResultRange = lambda c: result_in(ranges, functions, known, c)
        found = Analysis(ranges, effects.program.enums, lambda line, col: "", params, body.body, held, given, gives)
        self.found = found.walk
        self.locals = {r.var.id: r.info.range for r in found.locals}
        self.whole(Env({v.id: start[v.id] for v in params if v.id in start and factable(v)}, {}), body.body)

    def place(self, c: Cls, f: FieldRec) -> Key | None:
        return place_in(self.known, c, f)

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
            self.out[k] = Kept(self.hull(p.settled, r) if settled else p.settled, self.hull(p.held, r))
        else:
            self.out[k] = Kept(r if settled else zero, r)

    def hull(self, a: Range, b: Range) -> Range:
        return hull_of(self.ranges, a, b)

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
        r = cut([Fact(0, op, other.lo, other.hi, [])], 0, self.value(env, x))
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

    def others(self, env: Env, a: Expr, b: Expr) -> Env:
        """Where a and b are not equal."""
        rb = self.value(env, b)
        ra = self.value(env, a)
        return self.other_than(self.other_than(env, a, rb), b, ra)

    def other_than(self, env: Env, x: Expr, other: Range) -> Env:
        """A local that is not the one value of `other`: past it, where it is an end of the local's range."""
        match x.e:
            case Local(v) if x.ty == TInt() and factable(v) and other.full() and other.lo == other.hi:
                n = other.lo.n
                r = self.value(env, x)
                lo = fin(n + 1) if r.lo == other.lo else r.lo
                hi = fin(n - 1) if r.hi == other.lo else r.hi
                # (n alone: the code does not run, and any range does)
                return env.with_var(v.id, r if less(hi, lo) else self.ranges.make(lo, hi))
            case _:
                return env

    def cuts(self, env: Env, c: Expr) -> Cuts:
        """What is known where the condition holds, and where it does not."""
        if not self.quiet(c):
            return Cuts(env, env)
        match c.e:
            case Compare("ne", a, b):
                return Cuts(self.others(env, a, b), self.pair(env, "eq", a, b))
            case Compare("eq", a, b):
                return Cuts(self.pair(env, "eq", a, b), self.others(env, a, b))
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

    def passed(self, env: Env, s: Stmt) -> None:
        """What the statement's calls store into the parameters, and a return into its function's result."""
        before = Env(env.vars, {}).without(defined_ids([s]))
        for x in stmt_exprs(s):
            self.calls_in(before, x)
        match s.s:
            case BaseInit(m, args):
                self.call(before, CSuper(m), args, 0)
            case Return(y) if y is not None:
                owner = self.owner
                if owner is not None and result_key(owner) in self.known:
                    self.add(result_key(owner), self.passed_value(before, y), True)
            case _:
                pass

    def passed_value(self, env: Env, x: Expr) -> Range:
        return self.value(env, x) if x.ty == TInt() or self.found.type_range(x.ty) is not None else no_range("")

    def calls_in(self, env: Env, x: Expr) -> None:
        """`env`: what is known of the locals there, in a branch of a conditional expression, after an `and`."""
        match x.e:
            case IfExp(c, a, b):
                self.calls_in(env, c)
                t = self.cuts(env, c)
                self.calls_in(Env(t.holds.vars, {}), a)
                self.calls_in(Env(t.fails.vars, {}), b)
                return
            case BoolOp(xs, is_and):
                now = env
                for y in xs:
                    self.calls_in(now, y)
                    t = self.cuts(now, y)
                    now = Env(t.holds.vars if is_and else t.fails.vars, {})
                return
            case Call(callee, args):
                self.call(env, callee, args, None)
            case _:
                pass
        for z in children(x):
            self.calls_in(env, z)

    def call(self, env: Env, c: Callee, args: list[Expr], receivers: int | None) -> None:
        at = self.functions.callee(c)
        if at is None:
            return
        skip = at.skip if receivers is None else receivers
        complete = len(args) == len(at.params) + skip
        for i in range(len(at.params)):
            if param_key(at.key, i) in self.known:
                r = self.passed_value(env, args[i + skip]) if complete else no_range("")
                self.add(param_key(at.key, i), r, True)

    def stmt(self, env: Env, s: Stmt) -> Env | None:
        comps: list[list[Stmt]] = []
        for x in stmt_exprs(s):
            add_comp_blocks(x, comps)
        for b in comps:
            env = env.without(defined_ids(b))
        for b in comps:
            self.whole(Env(env.vars, {}), b)
        self.passed(env, s)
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
                k = self.place(owner, f)
                return env if k is None else self.store(env, o, k, self.value(env, x))
            case AugField(o, f, op, x, owner):
                ints = f.ty == TInt() and x.ty == TInt()
                env = self.after(env, ints and self.whole_op(op, x) and self.quiet(x) and self.quiet_field(o, owner, f))
                k = self.place(owner, f)
                if k is None:
                    return env
                r = self.ranges.binop(op, self.read(env, o, k), self.value(env, x), self.exponent(op, x))
                return self.store(env, o, k, r)
            case ExprStmt(x):
                return self.after(env, self.quiet(x))
            case If(c, a, b):
                env = self.after(env, self.quiet(c))
                t = self.cuts(env, c)
                return self.join(self.block(t.holds, a), self.block(t.fails, b))
            case Simple("pass" | "super_init"):
                return env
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


def hull_of(q: Ranges, a: Range, b: Range) -> Range:
    return b if is_nothing(a) else a if is_nothing(b) else q.hull(a, b)


# From the third round a bound that grows goes to the next of these, and past the last there is none.
STEPS = [0, 1, -(1 << 48), -(1 << 32), -(1 << 16), -(1 << 8), (1 << 8) - 1, (1 << 16) - 1, (1 << 32) - 1, (1 << 48) - 1]
MOST_ENDS = 16  # ... and to the first few constants that a local is compared with by == or !=, where a recursion ends
MOST_ROUNDS = 24  # fields may still wait for each other, one a round

# A counter's longest step, and the size of a constant stored in it
LONGEST_STEP = 256
MOST_STORED = 1 << 48


def inside(a: Range, b: Range) -> bool:
    """Whether every value of a is one of b."""
    return not less(a.lo, b.lo) and not less(b.hi, a.hi)


@dataclass(eq=False)
class Writer:
    body: Body
    names: list[Key]  # the fields that it stores into or reads
    given: list[Kept | None] | None = None  # what they were when `out` was found
    out: dict[Key, Kept] | None = None


class FieldRanges:
    """The fields proven to hold small ints alone, with their ranges."""

    def __init__(self, effects: Effects) -> None:
        self.p: Program = effects.program
        self.effects = effects
        self.ranges = Ranges(FOLDING.ints)
        self.follow = all(m.name != "threading" for m in self.p.modules)
        self.proven: dict[Key, Kept] = {}
        # the fields that only count, whose ranges the program tests where it runs
        self.counters: dict[Key, Range] = {}
        self.writers: list[Writer] = []
        # the parameters and the results of functions
        self.calls: dict[Key, Kept] = {}
        self.given_ranges: dict[int, Range] = {}
        self.functions: Functions | None = None
        self.steps = sorted(STEPS)
        self.first: dict[Key, Kept] = {}
        if self.ranges.ints.big and not self.p.reflects:
            self.solve()

    def range(self, c: Cls, f: FieldRec) -> Range | None:
        k = key(c, f) if f.ty == TInt() else None
        if k is None:
            return None
        return self.proven[k].held if k in self.proven else self.counters.get(k)

    def given(self, v: Var) -> Range | None:
        return self.given_ranges.get(v.id)

    def gives(self, c: Callee) -> Range | None:
        functions = self.functions
        at = None if functions is None or len(self.calls) == 0 else functions.callee(c)
        if at is None or result_key(at.key) not in self.calls:
            return None
        return self.calls[result_key(at.key)].held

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
        if len(c.tparams) > 0 or len(c.targs) > 0 or c.origin is not None:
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
        for c in classes:
            if c.kind == "protocol":
                for f in c.fields:
                    named.names[f.name] = True
        for c in classes:
            if self.plain(c, library):
                kin = above(c) + below(c)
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

    def note(self, k: Key | None, out: list[Key]) -> None:
        if k is not None and k in self.first and k not in out:
            out.append(k)

    def touched(self, body: list[Stmt], stores: list[Key], reads: list[Key]) -> None:
        for s in body:
            match s.s:
                case SetField(_, _, c, f) if f.ty == TInt():
                    self.note(key(c, f), stores)
                case AugField(_, f, _, _, c) if f.ty == TInt():
                    self.note(key(c, f), stores)
                case BaseInit(m):
                    self.touched_call(CSuper(m), stores, reads)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.touched_by(x, stores, reads)
            for b in sub_blocks(s):
                self.touched(b, stores, reads)

    def touched_call(self, c: Callee, stores: list[Key], reads: list[Key]) -> None:
        functions = self.functions
        at = None if functions is None else functions.callee(c)
        if at is not None:
            for i in range(len(at.params)):
                self.note(param_key(at.key, i), stores)
            self.note(result_key(at.key), reads)

    def touched_by(self, x: Expr, stores: list[Key], reads: list[Key]) -> None:
        match x.e:
            case Field(_, f, c) if f.ty == TInt():
                self.note(key(c, f), reads)
            case Call(callee):
                self.touched_call(callee, stores, reads)
            case _:
                pass
        for y in children(x):
            self.touched_by(y, stores, reads)

    def collect(self, known: dict[Key, Kept]) -> dict[Key, Kept]:
        q = self.ranges
        functions = self.functions
        acc = {k: p for k, p in self.first.items() if k in known}
        if functions is None:
            return acc
        for w in self.writers:
            given = [known.get(k) for k in w.names]
            out = w.out
            owner = w.body.owner
            # (a function that no call is seen of does nothing)
            if owner is not None and any(
                param_key(owner, i) in known and is_nothing(known[param_key(owner, i)].held) for i in range(len(w.body.params))
            ):
                out = {}
            elif out is None or w.given != given:
                out = Written(q, self.effects, functions, self.follow, known, w.body).out
                w.given = given
                w.out = out
            for k, p in out.items():
                acc[k] = Kept(hull_of(q, acc[k].settled, p.settled), hull_of(q, acc[k].held, p.held))
        return acc

    def holds(self, known: dict[Key, Kept]) -> bool:
        return all(
            inside(p.settled, known[k].settled) and inside(p.held, known[k].held) for k, p in self.collect(known).items()
        )

    def up(self, b: Bound) -> Bound:
        """The next step from a bound that grew."""
        for n in self.steps:
            if not less(fin(n), b):
                return fin(n)
        return POS_INF

    def down(self, b: Bound) -> Bound:
        for n in reversed(self.steps):
            if not less(b, fin(n)):
                return fin(n)
        return NEG_INF

    def grown(self, turn: int, a: Range, b: Range) -> Range:
        if inside(b, a):
            return a
        r = hull_of(self.ranges, a, b)
        if turn < 2:
            return r
        return self.ranges.make(self.down(r.lo) if less(r.lo, a.lo) else a.lo, self.up(r.hi) if less(a.hi, r.hi) else a.hi)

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
        functions = Functions(self.effects, bodies)
        self.functions = functions
        fields = [k for k in self.first]
        for k in functions.slots():
            self.first[k] = Kept(NOTHING, NOTHING)
        owners = {id(b.body): k for k, bs in functions.bodies.items() for b in bs}
        for b in bodies:
            b.owner = owners.get(id(b.body))
        if len(self.first) == 0:
            return
        self.steps = sorted(STEPS + [n for n in self.ends(bodies) if n not in STEPS])
        for b in bodies:
            stores: list[Key] = []
            reads: list[Key] = []
            owner = b.owner
            if owner is not None:
                for i in range(len(b.params)):
                    self.note(param_key(owner, i), reads)
                self.note(result_key(owner), stores)
            self.touched(b.body, stores, reads)
            if len(stores) > 0:
                self.writers.append(Writer(b, stores + reads))
        q = self.ranges
        known = self.first
        turn = 0
        while True:
            found = self.collect(known)
            next: dict[Key, Kept] = {}
            for k, p in known.items():
                settled = self.grown(turn, p.settled, found[k].settled)
                held = hull_of(q, settled, self.grown(turn, p.held, found[k].held))
                # (one past the small ints is an int as any other, and what is read of it has no range)
                if is_nothing(held) or q.small(held):
                    next[k] = Kept(settled, held)
            if next == known:
                break
            if turn == MOST_ROUNDS:
                known = self.without_growing(known, next)
                break
            known = next
            turn += 1
        # once down: what the widening gave too much, where the smaller ranges hold too
        less_ = {k: Kept(p.settled, hull_of(q, p.settled, p.held)) for k, p in self.collect(known).items()}
        found_ = less_ if self.holds(less_) else known if self.holds(known) else {}
        self.proven = {k: found_[k] for k in fields if k in found_}
        self.calls = {k: p for k, p in found_.items() if k not in self.proven and not is_nothing(p.held)}
        for b in bodies:
            owner = b.owner
            if owner is not None:
                for i, param in enumerate(b.params):
                    if param_key(owner, i) in self.calls:
                        self.given_ranges[param.var.id] = self.calls[param_key(owner, i)].held
                        param.var.raw = True
        self.first = {k: self.first[k] for k in fields}
        self.counting(bodies)

    def ends(self, bodies: list[Body]) -> list[int]:
        """The constants that a local is compared with by == or !=, the first few of the program."""
        out: list[int] = []
        for b in bodies:
            self.ends_in(b.body, out)
        return out

    def ends_in(self, body: list[Stmt], out: list[int]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.ends_of(x, out)
            for b in sub_blocks(s):
                self.ends_in(b, out)

    def ends_of(self, x: Expr, out: list[int]) -> None:
        match x.e:
            case Compare("eq" | "ne", a, b):
                y = b if is_int_local(a) else a if is_int_local(b) else None
                n = None if y is None else FOLDING.const_big(y)
                if n is not None and len(out) < MOST_ENDS and n not in out:
                    out.append(n)
            case _:
                pass
        for z in children(x):
            self.ends_of(z, out)

    def counting(self, bodies: list[Body]) -> None:
        """The fields into which constants are stored, and which += and -= of small constants change."""
        for k, p in self.first.items():
            if k not in self.proven and inside(p.held, self.ranges.of(-MOST_STORED, MOST_STORED)):
                self.counters[k] = p.held
        for b in bodies:
            self.counted(b.body)

    def counted(self, body: list[Stmt]) -> None:
        q = self.ranges
        for s in body:
            match s.s:
                case SetField(_, x, c, f):
                    k = key(c, f) if f.ty == TInt() else None
                    if k is not None and k in self.counters:
                        n = FOLDING.const_big(x)
                        if n is None or abs(n) >= MOST_STORED:
                            del self.counters[k]
                        else:
                            self.counters[k] = q.hull(self.counters[k], q.of(n, n))
                case AugField(_, f, op, x, c):
                    k = key(c, f) if f.ty == TInt() else None
                    if k is not None and k in self.counters:
                        n = FOLDING.const_big(x)
                        r = self.counters[k]
                        if n is None or abs(n) > LONGEST_STEP or op not in ("add", "sub"):
                            del self.counters[k]
                        elif (n >= 0) == (op == "add"):
                            self.counters[k] = q.make(r.lo, fin((1 << 62) - 1))
                        else:
                            self.counters[k] = q.make(fin(-(1 << 62)), r.hi)
                case _:
                    pass
            for inner in sub_blocks(s):
                self.counted(inner)
