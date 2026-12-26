# SPDX-License-Identifier: MIT
"""The functions and methods that begin no activation (Effects.find_leaves of
compiler/ocaml/src/semantic/effects.ml): they run operations on numbers, strings, fields and elements, and
make objects of their arguments, and call nothing. They count no depth (SPEC.md 4.3)."""

from __future__ import annotations

from hir.callgraph import func_key, meth_key
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    BoolOp,
    Builtin,
    Call,
    CBuiltin,
    CCtor,
    Chain,
    Cls,
    Compare,
    ConstRef,
    Expr,
    ExprStmt,
    Field,
    FloatLit,
    Func,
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
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    StrLit,
    TAny,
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
    Widen,
    children,
    ctor_meth,
    generic_of,
    is_default_text,
    stmt_exprs,
    sub_blocks,
)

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
        case TList() | TTuple() | TTupleOf() | TStr() | TBytes():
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


def quiet_all(xs: list[Expr]) -> bool:
    return all(quiet(x) for x in xs)


def quiet(x: Expr) -> bool:
    """Whether evaluating x calls nothing: the kinds known to, and no other."""
    match x.e:
        case IntLit() | FloatLit() | StrLit() | Local():
            return True
        case Leaf(kind):
            return kind != "type_ref"
        case ConstRef(const):
            return const.runtime == "" and plain(const.ty)
        case Field(o, _, k):
            return own(k) and quiet(o)
        case Arith(_, a, b) | Compare(_, a, b):
            return plain(a.ty) and plain(b.ty) and quiet(a) and quiet(b)
        case Neg(a) | ToFloat(a) | Widen(a):
            return plain(a.ty) and quiet(a)
        case Not(a) | NotNone(a) | UnionGet(a):
            return quiet(a)
        case Test("is_none" | "is_instance" | "instance_of" | "to_union", a):
            return quiet(a)
        case Test("truth", a):
            return (plain(a.ty) or sized(a.ty)) and quiet(a)
        case Chain(xs, _):
            return all(plain(a.ty) for a in xs) and quiet_all(xs)
        case BoolOp(xs) | Items(xs, False):
            return quiet_all(xs)
        case IfExp(test, a, b):
            return quiet(test) and quiet(a) and quiet(b)
        case Index(a, i):
            return sequence(a.ty) and quiet(a) and quiet(i)
        case Call(CCtor(k), xs):
            return own(k) and generated_ctor(k) and quiet_all(xs)
        case Call(CBuiltin(Builtin("len")), [a]):
            return sized(a.ty) and quiet(a)
        case Call(CBuiltin(Builtin("abs")), [a]):
            return plain(a.ty) and quiet(a)
        case Call(CBuiltin(Builtin("append")), xs):
            return quiet_all(xs)
        case Call(CBuiltin(Builtin("runtime", cpp="snakehead::abs_int")), [a]):  # (abs() of an int)
            return quiet(a)
        case _:
            return False


def list_place(a: Expr, i: Expr) -> bool:
    return isinstance(a.ty, TList) and quiet(a) and quiet(i)


def quiet_stmt(s: Stmt) -> bool:
    match s.s:
        case Assign(_, a) | ExprStmt(a):
            return quiet(a)
        case SetField(o, a, k):
            return own(k) and quiet(o) and quiet(a)
        case AugField(o, f, _, a, k):
            return own(k) and plain(f.ty) and plain(a.ty) and quiet(o) and quiet(a)
        case SetIndex(a, i, v):
            return list_place(a, i) and quiet(v)
        case AugIndex(a, i, _, v):
            match a.ty:
                case TList(t):
                    return plain(t) and plain(v.ty) and list_place(a, i) and quiet(v)
                case _:
                    return False
        case AugLocal(target, _, a):
            return plain(target.ty) and plain(a.ty) and quiet(a)
        case If(test, then, orelse):
            return quiet(test) and quiet_body(then) and quiet_body(orelse)
        case Return(value):
            return value is None or quiet(value)
        case Simple(kind):
            return kind in ("pass", "super_init")
        case _:
            return False


def quiet_body(body: list[Stmt]) -> bool:
    return all(quiet_stmt(s) for s in body)


class Leaves:
    """The keys (func_key, meth_key) of the functions and methods that begin no activation."""

    def __init__(self, p: Program, funcs: list[Func], meths: list[Meth]) -> None:
        self.program = p
        self.largest = 0  # the largest value struct, which a type parameter may stand for
        self.keys: dict[str, bool] = {}
        for m in p.modules:
            for c in m.classes:
                if c.value:
                    self.largest = max(self.largest, self.fields_bytes(c))
        for f in funcs:
            if not f.host and not f.generator:
                if self.begins_nothing(f.params, f.body) and all(self.begins_nothing(g.params, g.body) for _, g in f.instances):
                    self.keys[func_key(f)] = True
        for me in meths:
            if not me.host and not is_default_text(me):
                if self.begins_nothing(me.params, me.body) and all(self.begins_nothing(g.params, g.body) for _, g in me.instances):
                    self.keys[meth_key(me)] = True

    def begins_nothing(self, params: list[Param], body: list[Stmt]) -> bool:
        return len(body) > 0 and quiet_body(body) and self.small_frame(params, body)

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

    def small_frame(self, params: list[Param], body: list[Stmt]) -> bool:
        return sum(self.value_bytes(p.ty) for p in params) + self.body_bytes(body) <= SMALL_FRAME
