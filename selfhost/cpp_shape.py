# SPDX-License-Identifier: MIT
"""How the lowering will write an expression's C++, where a restriction depends on it (compiler/lib/semantic/cpp_shape.ml,
where the rules are explained): what is a table of literals, what evaluating something else cannot change, and whether
statements come before it. The locals, the generators and the order of definitions are in cpp_place.py.

`effects` and `levels` have run."""

from __future__ import annotations

from dataclasses import dataclass

from defassign import unbound_reads
from effects import FOLDING, Effects
from hir import (
    Arith,
    BoolOp,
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
    Chain,
    Closure,
    CMethod,
    Comp,
    Compare,
    ConstRef,
    CSuper,
    Expr,
    Field,
    FieldRec,
    FloatLit,
    Format,
    FuncRef,
    GenericRef,
    IfExp,
    Index,
    IntLit,
    Items,
    Leaf,
    ListLit,
    Local,
    NarrowedAs,
    Neg,
    Not,
    NotNone,
    Operator,
    Param,
    Program,
    StrLit,
    TBool,
    TClass,
    TDict,
    Test,
    TFixed,
    TFloat,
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
    Ty,
    UnionCast,
    UnionGet,
    Widen,
    children,
    find_method,
    own_exprs,
)
from levels import HEAP, PURE, Levels
from unset import bit_owner

TABLE_FROM = 8  # items of a display of literals that is a table
CHAIN_PART = 100  # operators of an int's chain in one C++ expression
SPECIAL = ("inf", "-inf", "nan")  # float()'s of which Python has no literal
CHECKED_FORMS = ("enum_of", "enum_named", "store_fixed")


# -- displays of literals ---------------------------------------------------------------------


def with_literals_alone(x: Expr) -> bool:
    match x.e:
        case IntLit(n):
            return FOLDING.ints.fits(n)
        case Neg(a):
            return with_literals_alone(a)
        case Arith(_, a, b):
            return with_literals_alone(a) and with_literals_alone(b)
        case _:
            return False


def literal_int(x: Expr) -> int | None:
    """An int written with literals alone, whose value fits a machine integer and is CPython's."""
    return FOLDING.const_value(x) if x.ty == TInt() and with_literals_alone(x) and FOLDING.exact(x) else None


def literal_special(x: Expr) -> str:
    """The text of float("inf") and the like, or ""."""
    match x.e:
        case Call(CBuiltin(Builtin("parse_float")), [Expr(e=StrLit(_, data, False))]):
            text = data.decode("utf-8", "replace")
            return text if text in SPECIAL else ""
        case _:
            return ""


def literal_item(x: Expr) -> bool:
    """Whether an item of a display is a literal the rows of a constant table can hold."""
    t = x.ty
    match t:
        case TLiteral(base, _):
            t = base
        case _:
            pass
    match x.e:
        case StrLit(_, data, False):
            return t == TStr() and 0 not in data
        case Leaf("bool"):
            return t == TBool()
        case FloatLit():
            return t == TFloat()
        case ToFloat(Expr(e=IntLit(n))):
            return t == TFloat() and FOLDING.ints.fits(n)
        case Call(CBuiltin(Builtin("wrap_fixed")), [a]) if isinstance(t, TFixed):
            return literal_int(a) is not None
        case Call():
            return t == TFloat() and literal_special(x) != ""
        case Neg(Expr(e=FloatLit() | ToFloat()) as y) if t == TFloat():
            return literal_item(y)
        case IntLit() | Neg() | Arith():
            return t == TInt() and literal_int(x) is not None
        case Items(xs, False):
            match t:
                case TTuple(ts):
                    return len(xs) == len(ts) and all(literal_item(y) for y in xs)
                case _:
                    return False
        case _:
            return False


def is_table(x: Expr) -> bool:
    """Whether a list, set or dict display is made from a constant table in a loop."""
    match x.e:
        case ListLit(xs) if isinstance(x.ty, TList):
            return len(xs) >= TABLE_FROM and all(literal_item(y) for y in xs)
        case Call(CBuiltin(Builtin("set")), xs) if isinstance(x.ty, TSet):
            return len(xs) >= TABLE_FROM and all(literal_item(y) for y in xs)
        case Call(CBuiltin(Builtin("dict")), xs) if isinstance(x.ty, TDict):
            return len(xs) >= 2 * TABLE_FROM and all(literal_item(y) for y in xs)
        case _:
            return False


# -- a host's span parameters (host_spans.ml) --------------------------------------------------


def span_item(q: Param) -> Ty | None:
    """The type of the items of a host's `T | list[T]` or *args parameter, a std::span in its C++."""
    match q.ty:
        case TTupleOf(t) if q.kind == "var_args":
            return t
        case TUnion((TList(t), u)) if t == u:
            return t
        case TUnion((u, TList(t))) if t == u:
            return t
        case _:
            return None


@dataclass(eq=False)
class Given:
    """A call's arguments and the order they are evaluated in."""

    args: list[Expr]
    order: list[int]


def host_params(c: Callee) -> tuple[int, list[Param]]:
    """The parameters of a host's callee, after how many arguments that are none of them (the object)."""
    none: list[Param] = []
    match c:
        case CFunc(f) if f.host:
            return (0, f.params)
        case CMethod(m) | CSuper(m) if m.host:
            return (1, m.params)
        case CCtor(k):
            init = find_method(k, "__init__")
            return (0, init.params) if init is not None and init.host else (0, none)
        case _:
            return (0, none)


def flattened(c: Callee, args: list[Expr], order: list[int]) -> Given:
    """The arguments with those of a span parameter in the place of what they write out."""
    before, params = host_params(c)
    if not any(span_item(q) is not None for q in params):
        return Given(args, order)
    flat: list[Expr] = []
    places: list[list[int]] = []
    for i, x in enumerate(args):
        items = [x]
        if i >= before and span_item(params[i - before]) is not None:
            match x.e:
                case Items(xs, True):
                    items = xs
                case Test("to_union", Expr(e=ListLit(ys))):
                    items = ys
                case Test("to_union", y):
                    items = [y]
                case _:
                    pass
        places.append(list(range(len(flat), len(flat) + len(items))))
        flat = flat + items
    return Given(flat, [k for i in order for k in places[i]])


# -- evaluation order --------------------------------------------------------------------------


def u64_unread(x: Expr) -> Expr | None:
    """The u64 that x reads as an int, which a comparison or a print takes as itself."""
    match x.e:
        case Widen(Expr(ty=TFixed("u64")) as y):
            return y
        case _:
            return None


def without_u64(x: Expr) -> Expr:
    y = u64_unread(x)
    return x if y is None else y


def has_field_static(p: Program, x: Expr, f: FieldRec) -> bool:
    """HasField's answer needs no test: the field is never unset."""
    t = x.ty
    if isinstance(t, TOptional):
        t = t.item
    match t:
        case TClass(i):
            c = p.classes[i]
            return c.value or bit_owner(c, f.name) is None
        case _:
            return True


def receiver_late(order: list[int]) -> bool:
    return len(order) > 0 and order[0] != 0 and 0 in order


class Shape:
    def __init__(self, effects: Effects, levels: Levels) -> None:
        self.effects = effects
        self.levels = levels
        self.unbound = unbound_reads(effects.program)
        # the answers, by id()
        self.stables: dict[int, bool] = {}
        self.pres: dict[int, bool] = {}
        self.depths: dict[int, int] = {}

    def stable(self, x: Expr) -> bool:
        """Whether evaluating something else cannot change the value."""
        if id(x) not in self.stables:
            self.stables[id(x)] = self.is_stable(x)
        return self.stables[id(x)]

    def all_stable(self, xs: list[Expr]) -> bool:
        return all(self.stable(x) for x in xs)

    def is_stable(self, x: Expr) -> bool:
        match x.e:
            case Local(v):
                return not v.boxed and not (v.is_global and v.rebound)  # a call may write either
            case IntLit() | FloatLit() | ConstRef():
                return True
            case StrLit(_, _, is_bytes):
                return not is_bytes
            case Leaf(kind):
                return kind != "enum_member"
            case Test("has_field", y, _, _, f, optional) if f is not None:
                return has_field_static(self.effects.program, y, f) and (not optional or self.stable(y))
            case Field(y, _, k):
                return k.value and self.stable(y)
            case Neg() | Not() | ToFloat() | Widen() | Test() | UnionCast() | UnionGet():
                return self.all_stable(children(x))
            case Arith() | Compare() | BoolOp() | Chain() | IfExp():
                return self.all_stable(children(x))
            case Operator(m, a, b):
                return self.levels.virtual(m) == PURE and self.stable(a) and self.stable(b)
            case Call(c, xs):
                return of_value(c) and self.levels.callee(c) == PURE and self.all_stable(xs)
            case _:
                return False

    def has_raising_call(self, x: Expr) -> bool:
        match x.e:
            case Call(c, xs):
                return len(self.effects.callee_raises(c)) > 0 or any(self.has_raising_call(y) for y in xs)
            case CallValue(f, _):
                return len(self.effects.value_raises(f.ty)) > 0 or any(self.has_raising_call(y) for y in children(x))
            case Comp(b):
                return any(self.has_raising_call(y) for y in own_exprs(b))
            case _:
                return any(self.has_raising_call(y) for y in children(x))

    def static_true(self, x: Expr) -> bool:
        """A HasField that needs no test: left out of the C++."""
        match x.e:
            case Test("has_field", y, _, _, f, False) if f is not None:
                return has_field_static(self.effects.program, y, f)
            case _:
                return False

    def chain_depth(self, x: Expr) -> int:
        if id(x) not in self.depths:
            match x.e:
                case Arith(_, a, _) if x.ty == TInt() and a.ty == TInt():
                    self.depths[id(x)] = 1 + self.chain_depth(a)
                case _:
                    self.depths[id(x)] = 0
        return self.depths[id(x)]

    def chain_cut(self, x: Expr) -> bool:
        """Whether the value goes into a temporary for the length of its chain alone."""
        return x.ty == TInt() and isinstance(x.e, Arith) and self.chain_depth(x) % CHAIN_PART == 0

    def seq(self, xs: list[Expr]) -> bool:
        """Whether operands evaluated in Python's order need statements: theirs, or a temporary for one that evaluating
        another could be reordered against."""
        if any(self.needs_pre(x) for x in xs):
            return True
        levels = [self.levels.expr(x) for x in xs]
        fails = [self.effects.expr_fails(x) for x in xs]
        checked = [self.effects.has_checked_read(x) for x in xs]
        acting = sum([1 for k in levels if k != PURE])
        busy = sum([1 for k, f in zip(levels, fails) if k != PURE or f])
        unstable = sum([1 for x in xs if not self.stable(x)])
        later = False
        checked_after = False
        for i in reversed(range(len(xs))):
            x = xs[i]
            pure = levels[i] == PURE
            stable = self.stable(x)
            hoist = not pure and busy > 1
            hoist = hoist or (fails[i] and acting > (0 if pure else 1))
            hoist = hoist or (levels[i] == HEAP and unstable > (0 if stable else 1))
            hoist = hoist or (checked[i] and checked_after) or (later and not stable)
            if hoist:
                if x.ty != TNone():
                    return True
                later = True
            checked_after = checked_after or checked[i]
        return False

    def receiver_ordered(self, r: Expr, rest: list[Expr]) -> bool:
        """A receiver read through a check, before arguments that read through one too."""
        checked = self.effects.has_checked_read
        return not self.stable(r) and checked(r) and any(checked(x) for x in rest)

    def args(self, c: Callee, given: list[Expr], order_given: list[int]) -> bool:
        g = flattened(c, given, order_given)
        xs = g.args
        match c:
            case CMethod() if receiver_late(g.order):
                return self.seq([xs[i] for i in g.order])
            case CMethod() | CGenericMethod() | CSuper():
                rest = [xs[i] for i in g.order if i != 0]
                return self.seq(rest) or self.needs_pre(xs[0]) or self.receiver_ordered(xs[0], rest)
            case _:
                return self.seq([xs[i] for i in g.order])

    def store(self, kind: str, x: Expr) -> bool:
        """The stores into a fixed-width type: checked in statements unless the value is known to fit."""
        if kind == "f64" or kind == "i64":
            return self.needs_pre(x)
        if kind == "f32":
            match x.e:
                case FloatLit() | Neg(Expr(e=FloatLit())):
                    return self.needs_pre(x)
                case _:
                    return True
        return FOLDING.const_value(x) is None

    def needs_pre(self, x: Expr) -> bool:
        """Whether the C++ of an expression inside another needs statements before it."""
        if id(x) not in self.pres:
            self.pres[id(x)] = self.asks_pre(x)
        return self.pres[id(x)]

    def call(self, x: Expr, c: Callee, args: list[Expr], order: list[int]) -> bool:
        raises = not self.effects.cannot_raise(c, args) and len(self.effects.callee_raises(c)) > 0
        return self.args(c, args, order) or (x.ty != TNone() and (self.acts(c) or raises))

    def acts(self, c: Callee) -> bool:
        """Whether a call of a function of the program's changes something: a statement of its own, for Python's order."""
        match c:
            case CFunc(f) | CGeneric(f):
                return not f.host and not f.generator and self.levels.callee(c) == HEAP
            case CMethod(m) | CGenericMethod(m) | CSuper(m):
                return not m.host and self.levels.callee(c) == HEAP
            case _:
                return False

    def asks_pre(self, x: Expr) -> bool:
        if isinstance(x.e, Comp):
            return True
        if is_table(x):
            return False
        match x.e:
            case Local(v) if (v.id, x.line, x.col) in self.unbound:
                return True  # read through a checked call
            case Compare(_, a, b) if u64_unread(a) is not None or u64_unread(b) is not None:
                return self.seq([without_u64(a), without_u64(b)])
            case Call(CBuiltin(Builtin("print" | "str" | "repr")) as c, args, order) if any(
                u64_unread(y) is not None for y in args
            ):
                return self.call(x, c, [without_u64(y) for y in args], order)
            case ToFloat(y) if u64_unread(y) is not None:
                return self.needs_pre(without_u64(y))  # rounded once
            case Index(Expr(ty=TDict()) as d, Expr(ty=TInt()) as k) if u64_unread(k) is not None:
                return self.seq([d, without_u64(k)])
            case _:
                return self.effects.op_tested(x) or self.untested(x)

    def untested(self, x: Expr) -> bool:
        match x.e:
            case IntLit() | FloatLit() | StrLit() | Local() | ConstRef() | FuncRef() | GenericRef() | Closure() | Comp():
                return False
            case Leaf() | ToFloat(Expr(e=IntLit())):
                return False
            case Call(CBuiltin(Builtin("enum_of" | "enum_named")), [_]):
                return True
            case Call(CBuiltin(Builtin("store_fixed", kind)), [a]):
                return self.store(kind, a)
            case Call(CBuiltin(Builtin("wrap_fixed")), [a]):
                return self.needs_pre(a)
            case CallValue(f, _):
                return len(self.effects.value_raises(f.ty)) > 0 or self.seq(children(x))
            case Call(CCtor(_, leading), args) if any(held_twice(y) for y in args[:leading]):
                return True  # an exception's leading arguments, each read twice
            case Call(c, args, order):
                return self.call(x, c, args, order)
            case Arith():
                return not FOLDING.folds(x) and (self.chain_cut(x) or self.seq(children(x)))
            case Compare(op, a, _):
                return len(self.effects.compare_raises(op, a)) > 0 or self.seq(children(x))
            case Index() | Operator() | ListLit() | Items() | Format():
                return self.seq(children(x))
            case Chain(xs):
                # the middle operands, read twice, become temporaries unless they are stable
                return any(self.needs_pre(y) for y in xs) or not self.all_stable(xs[1:-1])
            case BoolOp(xs):
                return any(self.needs_pre(y) for y in xs if not self.static_true(y))
            case IfExp(test, a, _) if self.static_true(test):
                return self.needs_pre(a)
            case IfExp() | Test() | Field() | BoundMethod() | UnionCast() | UnionGet() | NotNone() | NarrowedAs():
                return any(self.needs_pre(y) for y in children(x))
            case Widen() | Neg() | Not() | ToFloat():
                return any(self.needs_pre(y) for y in children(x))

    def value_needs_pre(self, x: Expr) -> bool:
        """The same for a declaration's or an assignment's whole value: a call there is checked by the statement."""
        match x.e:
            case ListLit([]) | Call(CBuiltin(Builtin("dict" | "set")), []):
                return False
            case Call(CBuiltin(Builtin("enum_of" | "enum_named" | "store_fixed" | "wrap_fixed")), _):
                return self.needs_pre(x)
            case Call(c, args, order):
                return not is_table(x) and self.args(c, args, order)
            case _:
                return self.needs_pre(x)


def held_twice(x: Expr) -> bool:
    """Whether an argument read twice is held in a temporary: all but a literal and a constant."""
    match x.e:
        case StrLit(_, data, is_bytes):
            return is_bytes or 0 in data
        case ConstRef(c):
            match c.value.e:
                case StrLit(_, data, False):
                    return 0 in data
                case _:
                    return False
        case IntLit() | FloatLit():
            return False
        case Leaf(kind):
            return kind == "type_ref"
        case _:
            return True


def of_value(c: Callee) -> bool:
    """What a value class makes, or a method of one."""
    match c:
        case CCtor(k):
            return k.value
        case CMethod(m) | CGenericMethod(m, _) | CSuper(m):
            return m.cls.value
        case _:
            return False


# -- constructors ------------------------------------------------------------------------------


def constant_init(x: Expr) -> bool:
    match x.e:
        case IntLit() | FloatLit() | ConstRef() | Leaf("bool" | "none"):
            return True
        case StrLit(_, _, is_bytes):
            return not is_bytes
        case Neg(a):
            return constant_init(a)
        case ListLit(xs):
            return all(constant_init(y) for y in xs)
        case Call(CCtor(c), xs):
            return c.value and all(constant_init(y) for y in xs)
        case _:
            return False


def reads_self(x: Expr) -> bool:
    match x.e:
        case Leaf(kind):
            return kind == "self"
        case Comp(b):
            return any(reads_self(y) for y in own_exprs(b))
        case _:
            return any(reads_self(y) for y in children(x))


def checked_in_place(x: Expr) -> bool:
    """A check lowered as statements before the value (i32(x), Color(v)): not in a member initialiser."""
    match x.e:
        case Comp():
            return True
        case Call(CBuiltin(b), _) if b.op in CHECKED_FORMS:
            return True
        case _:
            return any(checked_in_place(y) for y in children(x))
