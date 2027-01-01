# SPDX-License-Identifier: MIT
"""The functions and methods that begin no activation (Effects.find_leaves of
compiler/ocaml/src/semantic/effects.ml): they run operations on numbers, strings, fields and elements, and
make objects of their arguments, raise built-in exceptions, and call nothing but one another. They count no depth (SPEC.md 4.3)."""

from __future__ import annotations

from hir.callgraph import func_key, meth_key
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    BoolOp,
    BoundMethod,
    Builtin,
    Call,
    CBuiltin,
    CCtor,
    CFunc,
    Chain,
    Closure,
    Cls,
    CMethod,
    Compare,
    ConstRef,
    Expr,
    ExprStmt,
    Field,
    FloatLit,
    Func,
    FuncRef,
    GenericRef,
    If,
    IfExp,
    Index,
    IntLit,
    Items,
    Leaf,
    Local,
    Meth,
    Neg,
    Not,
    NotNone,
    Param,
    Program,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    StrLit,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TInt,
    TList,
    TLiteral,
    TNone,
    ToFloat,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    UnionGet,
    Unpack,
    Widen,
    children,
    ctor_meth,
    find_method,
    generic_of,
    is_default_text,
    stmt_exprs,
    sub_blocks,
)

COMPARING = ("__eq__", "__ne__", "__lt__", "__le__", "__gt__", "__ge__", "__hash__")
SMALL_FRAME = 64 * 1024  # what the frame of such a function takes at most, in bytes, without optimisation
OPERATION_BYTES = 640  # of it, what an operation keeps beside its value


def plain(t: Ty) -> bool:
    """Whether its comparison, truth and arithmetic call nothing."""
    match t:
        case TInt() | TFloat() | TBool() | TStr() | TBytes() | TNone() | TEnum() | TFixed():
            return True
        case TLiteral(base, _):
            return plain(base)
        case _:
            return False


def sequence(t: Ty) -> bool:
    match t:
        case TList() | TArray() | TTuple() | TTupleOf() | TStr() | TBytes():
            return True
        case _:
            return False


def sized(t: Ty) -> bool:
    match t:
        case TDict() | TSet() | TFrozenSet() | TByteArray():
            return True
        case _:
            return sequence(t)


def own(c: Cls) -> bool:
    kind = generic_of(c).kind
    return not c.host and kind in ("plain", "named_tuple")


def generated_ctor(c: Cls) -> bool:
    """Whether an object of c is made of its arguments alone."""
    if ctor_meth(c) is not None:
        return False
    k: Cls | None = generic_of(c)
    while k is not None:
        if k.dataclass:
            return all(f.init or f.factory is None for f in k.dfields)
        k = None if k.base is None else generic_of(k.base)
    return True


def every_override(m: Meth) -> list[Meth]:
    found: list[Meth] = []
    for o in m.overrides:
        found.append(o)
        found += every_override(o)
    return found


def compared(c: Cls) -> bool:
    """Whether an object of c, or of a class below it, has an __eq__ or an __ne__."""
    if find_method(c, "__eq__") is not None or find_method(c, "__ne__") is not None:
        return True
    return any(compared(d) for d in generic_of(c).subclasses)


def generates(c: Cls) -> bool:
    return c.dataclass or any(generates(d) for d in c.subclasses)


def unboxed(x: Expr) -> Expr:
    """What is boxed as an Any, one of an exception's args."""
    match x.e:
        case Call(CBuiltin(Builtin("any_box")), [y]):
            return y
        case _:
            return x


class Leaves:
    """The keys (func_key, meth_key) of the functions and methods that begin no activation."""

    def __init__(self, p: Program, funcs: list[Func], meths: list[Meth]) -> None:
        self.program = p
        self.largest = 0  # the largest value struct, which a type parameter may stand for
        self.keys: dict[str, bool] = {}
        self.bodies: dict[str, list[tuple[list[Param], list[Stmt]]]] = {}
        # the bytes of each one's frame and of those of all that it calls: None where it counts, or is being asked about
        self.rooms: dict[str, int | None] = {}
        self.below = 0  # those of what the body asked about calls
        # what a loop of the runtime may call each round (sorted()'s key, a comparison): it counts where it calls a function,
        # since only a caller that counts has a safe point after a call that allocates, and that loop has none of its own
        self.given: dict[str, bool] = {}
        self.got: dict[str, bool] = {}  # the names of the attributes that dynamic code reads
        self.asked = ""  # whose body is asked about
        for m in p.modules:
            for c in m.classes:
                if c.value:
                    self.largest = max(self.largest, self.fields_bytes(c))
        for f in funcs:
            for g in [f] + [g for _, g in f.instances]:
                self.values_of(g.params, g.body)
        for me in meths:
            for h in [me] + [h for _, h in me.instances]:
                self.values_of(h.params, h.body)
        for me in meths:
            if me.name in self.got or me.name in COMPARING:
                self.given[meth_key(me)] = True
        for f in funcs:
            if not f.host and not f.generator:
                self.bodies[func_key(f)] = [(f.params, f.body)] + [(g.params, g.body) for _, g in f.instances]
        for me in meths:
            if not me.host and not is_default_text(me):
                self.bodies[meth_key(me)] = [(me.params, me.body)] + [(g.params, g.body) for _, g in me.instances]
        for key in list(self.bodies):
            if self.room(key) is not None:
                self.keys[key] = True

    def room(self, key: str) -> int | None:
        if key in self.rooms:
            return self.rooms[key]
        self.rooms[key] = None
        if key not in self.bodies:
            return None
        most = 0
        outer = self.below
        before = self.asked
        self.asked = key
        ok = True
        for params, body in self.bodies[key]:
            self.below = 0
            quiet = len(body) > 0 and self.quiet_body(body)
            taken = self.below
            self.below = outer
            if quiet:
                taken += sum(self.value_bytes(q.ty) for q in params) + self.body_bytes(body)
            if not quiet or taken > SMALL_FRAME:
                ok = False
                break
            most = max(most, taken)
        self.asked = before
        if not ok:
            return None
        self.rooms[key] = most
        return most

    def values_of(self, params: list[Param], body: list[Stmt]) -> None:
        """The functions that params' defaults and a body take as values."""
        for p in params:
            if p.default is not None:
                self.value(p.default)
        for s in body:
            for x in stmt_exprs(s):
                self.value(x)
            for inner in sub_blocks(s):
                self.values_of([], inner)

    def value(self, x: Expr) -> None:
        match x.e:
            case Closure(f) | FuncRef(f) | GenericRef(f, _):
                self.given[func_key(f)] = True
            case BoundMethod(_, m):
                self.given[meth_key(m)] = True
            case Call(CBuiltin(Builtin("dynamic", name)), _) if name.startswith("getattr:"):
                self.got[name[8:]] = True
            case _:
                pass
        for y in children(x):
            self.value(y)

    def calls(self, keys: list[str]) -> bool:
        """Whether a call of one of them begins no activation."""
        if self.asked in self.given:
            return False
        most = 0
        known = True
        for key in keys:
            n = self.room(key)
            if n is None:
                known = False
            else:
                most = max(most, n)
        if not known:
            return False
        self.below += most
        return True

    def by_identity(self, t: Ty) -> bool:
        """Whether == of two such objects asks which they are."""
        match t:
            case TOptional(of):
                return self.by_identity(of)
            case TNone():
                return True
            case TClass(i):
                c = self.program.classes[i]
                k: Cls | None = c
                while k is not None:
                    if k.kind != "plain" or k.value or k.host or k.builtin or k.dataclass:
                        return False
                    k = k.base
                return not generates(c) and not compared(generic_of(c))
            case _:
                return False

    def quiet_all(self, xs: list[Expr]) -> bool:
        return all(self.quiet(x) for x in xs)

    def quiet(self, x: Expr) -> bool:
        """Whether evaluating x calls nothing: the kinds known to, and no other."""
        match x.e:
            case IntLit() | FloatLit() | StrLit() | Local():
                return True
            case Leaf(kind):
                return kind != "type_ref"
            case ConstRef(const):
                return const.runtime == "" and plain(const.ty)
            case Field(o, _, k):
                return own(k) and self.quiet(o)
            case Compare("eq" | "ne", a, b) if not (plain(a.ty) and plain(b.ty)):
                return self.by_identity(a.ty) and self.by_identity(b.ty) and self.quiet(a) and self.quiet(b)
            case Arith(_, a, b) | Compare(_, a, b):
                return plain(a.ty) and plain(b.ty) and self.quiet(a) and self.quiet(b)
            case Neg(a) | ToFloat(a) | Widen(a):
                return plain(a.ty) and self.quiet(a)
            case Not(a) | NotNone(a) | UnionGet(a):
                return self.quiet(a)
            case Test("is_none" | "is_instance" | "instance_of" | "to_union", a):
                return self.quiet(a)
            case Test("truth", a):
                return (plain(a.ty) or sized(a.ty)) and self.quiet(a)
            case Chain(xs, _):
                return all(plain(a.ty) for a in xs) and self.quiet_all(xs)
            case BoolOp(xs) | Items(xs, False):
                return self.quiet_all(xs)
            case IfExp(test, a, b):
                return self.quiet(test) and self.quiet(a) and self.quiet(b)
            case Index(a, i):
                return sequence(a.ty) and self.quiet(a) and self.quiet(i)
            case Call(CCtor(k), xs):
                return own(k) and generated_ctor(k) and self.quiet_all(xs)
            case Call(CFunc(f), xs):
                return self.calls([func_key(f)]) and self.quiet_all(xs)
            case Call(CMethod(m), xs):
                every = [m] + every_override(m)  # (a virtual one: whichever of them it comes to)
                return not any(o.host for o in every) and self.calls([meth_key(o) for o in every]) and self.quiet_all(xs)
            case Call(CBuiltin(Builtin("len")), [a]):
                return sized(a.ty) and self.quiet(a)
            case Call(CBuiltin(Builtin("abs")), [a]):
                return plain(a.ty) and self.quiet(a)
            case Call(CBuiltin(Builtin("append")), xs):
                return self.quiet_all(xs)
            case Call(CBuiltin(Builtin("any_get", of=t)), [a]):
                return t is not None and plain(t) and self.quiet(a)
            case Call(CBuiltin(Builtin("runtime", cpp="snakehead::abs_int")), [a]):  # (abs() of an int)
                return self.quiet(a)
            case Call(CBuiltin(Builtin("runtime", cpp="snakehead::same_object" | "snakehead::dyn::own_list")), xs):
                return self.quiet_all(xs)
            case _:
                return False

    def raised(self, x: Expr) -> bool:
        """Whether x makes a built-in exception, of no arguments or of numbers and strings."""
        match x.e:
            case Call(CBuiltin(Builtin("runtime", form="function", cpp=name)), xs):
                given = [unboxed(a) for a in xs]
                return name.startswith("snakehead::exception_with<") and all(plain(a.ty) for a in given) and self.quiet_all(given)
            case _:
                return False

    def list_place(self, a: Expr, i: Expr) -> bool:
        return isinstance(a.ty, (TList, TArray)) and self.quiet(a) and self.quiet(i)

    def quiet_stmt(self, s: Stmt) -> bool:
        match s.s:
            case Assign(_, a) | Unpack(_, a) | ExprStmt(a):
                return self.quiet(a)
            case Raise(x, _):
                return x is not None and self.raised(x)
            case SetField(o, a, k):
                return own(k) and self.quiet(o) and self.quiet(a)
            case AugField(o, f, _, a, k):
                return own(k) and plain(f.ty) and plain(a.ty) and self.quiet(o) and self.quiet(a)
            case SetIndex(a, i, v):
                return self.list_place(a, i) and self.quiet(v)
            case AugIndex(a, i, _, v):
                match a.ty:
                    case TList(t) | TArray(t):
                        return plain(t) and plain(v.ty) and self.list_place(a, i) and self.quiet(v)
                    case _:
                        return False
            case AugLocal(target, _, a):
                return plain(target.ty) and plain(a.ty) and self.quiet(a)
            case If(test, then, orelse):
                return self.quiet(test) and self.quiet_body(then) and self.quiet_body(orelse)
            case Return(value):
                return value is None or self.quiet(value)
            case Simple(kind):
                return kind in ("pass", "super_init")
            case _:
                return False

    def quiet_body(self, body: list[Stmt]) -> bool:
        return all(self.quiet_stmt(s) for s in body)

    def fields_bytes(self, c: Cls) -> int:
        return sum(self.value_bytes(f.ty) for f in generic_of(c).fields)

    def value_bytes(self, t: Ty) -> int:
        """What a value of type t takes in a frame."""
        match t:
            case TClass(k):
                c = self.program.classes[k]
                return self.fields_bytes(c) if c.value else 8
            case TTuple(ts):
                return sum(self.value_bytes(x) for x in ts)
            case TUnion(ts):
                largest = 0
                for x in ts:
                    largest = max(largest, self.value_bytes(x))
                return largest + 8
            case TOptional(x) | TLiteral(x, _):
                return self.value_bytes(x)
            case TVar():
                return max(64, self.largest)
            case TAny() | TFunc() | TTupleOf():
                return 32
            case _:
                return 8

    def expr_bytes(self, x: Expr) -> int:
        n = self.value_bytes(x.ty)
        match x.e:
            case IntLit() | FloatLit() | StrLit() | Local() | Leaf() | ConstRef():
                pass
            case _:
                n = OPERATION_BYTES + 3 * n
        return n + sum(self.expr_bytes(y) for y in children(x))

    def body_bytes(self, body: list[Stmt]) -> int:
        n = 0
        for s in body:
            match s.s:
                case Assign(v):
                    n += self.value_bytes(v.ty)
                case AugLocal(v):
                    n += OPERATION_BYTES + self.value_bytes(v.ty)
                case SetField() | AugField() | SetIndex() | AugIndex():
                    n += OPERATION_BYTES
                case _:
                    pass
            n += sum(self.expr_bytes(x) for x in stmt_exprs(s))
            n += sum(self.body_bytes(b) for b in sub_blocks(s))
        return n
