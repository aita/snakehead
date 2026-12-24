# SPDX-License-Identifier: MIT
"""Which exceptions each function and method may raise, by class, and whether a call of it may fail:
the first pass of compiler/lib/semantic/effects.ml (Effects.raises_and_fails), a fixed point over the
call graph, with the recursion test and the loops that poll for an interrupt it needs.

The rest of effects.ml (what may allocate, the claims @noalloc and @noraise and their messages, the
report) is not ported: it needs the range analysis."""

from __future__ import annotations

from callgraph import Graph, NFunc, NMeth, Node, NSet, NVirtual, Readers, Worklist, dispatch, func_key, meth_key, on_cycle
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
    Chain,
    Closure,
    Cls,
    CMethod,
    Comp,
    Compare,
    ConstRef,
    CSuper,
    Expr,
    Field,
    FieldRec,
    FloatLit,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    Index,
    IntLit,
    ListLit,
    Local,
    Meth,
    NarrowedAs,
    Neg,
    NotNone,
    Operator,
    Program,
    Raise,
    SetIndex,
    If,
    Stmt,
    Test,
    StrLit,
    TAny,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TInt,
    TIter,
    TList,
    TNone,
    ToFloat,
    TOptional,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    UnionCast,
    UnionGet,
    Unpack,
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    children,
    converts_int,
    ctor_meth,
    exists_expr,
    field_may_be_unset,
    find_method,
    generic_of,
    is_default_text,
    stmt_blocks,
    stmt_exprs,
    str_method,
    sub_blocks,
    subclass,
)

# the built-in exceptions the pass names, each after its base
BUILTIN_BASES = [
    ("BaseException", ""),
    ("Exception", "BaseException"),
    ("StopIteration", "Exception"),
    ("KeyboardInterrupt", "BaseException"),
    ("ArithmeticError", "Exception"),
    ("OverflowError", "ArithmeticError"),
    ("ZeroDivisionError", "ArithmeticError"),
    ("AssertionError", "Exception"),
    ("AttributeError", "Exception"),
    ("LookupError", "Exception"),
    ("IndexError", "LookupError"),
    ("KeyError", "LookupError"),
    ("MemoryError", "Exception"),
    ("NameError", "Exception"),
    ("RuntimeError", "Exception"),
    ("NotImplementedError", "RuntimeError"),
    ("RecursionError", "RuntimeError"),
    ("TypeError", "Exception"),
    ("ValueError", "Exception"),
    ("UnicodeError", "ValueError"),
    ("UnicodeDecodeError", "UnicodeError"),
    ("UnicodeEncodeError", "UnicodeError"),
]

VALUE_ERROR = frozenset(
    [
        "snakehead::parse_int", "snakehead::parse_float", "snakehead::chr", "snakehead::pow_mod", "snakehead::str_maketrans",
        "snakehead::str_translate", "index", "py_index", "snakehead::py_index", "snakehead::py_remove", "split", "slice",
        "set_slice", "erase_slice", "append", "insert", "snakehead::list_min", "snakehead::list_max", "snakehead::list_min_by",
        "snakehead::list_max_by", "snakehead::min_by", "snakehead::max_by", "rsplit", "partition", "rpartition", "rindex",
        "snakehead::sorted_by", "sort_by", "snakehead::frozenset_of", "snakehead::hash_float", "snakehead::hash_tuple",
        "snakehead::hash_frozenset",
    ]
)  # fmt: skip

TEXT_DUNDERS = ["__str__", "__repr__", "__format__"]
KEY_DUNDERS = ["__eq__", "__hash__"]

SHORT_RANGE_STEPS = 4096
FOLD_BITS = 1_000_000
INT_MIN = -(2**63)
INT_MAX = 2**63 - 1

RESUMED_BY_CALL = 0
RESUMED_BY_LOOP = 1
HOST_REENTRY = 2
FIRST_VALUE = 3


def cmp_dunders(op: str) -> list[str]:
    return ["__eq__", "__ne__"] if op == "ne" else ["__eq__"]


def chain_dunders(ops: list[str]) -> list[str]:
    return ["__eq__", "__ne__"] if "ne" in ops else ["__eq__"]


def union(a: list[Cls], b: list[Cls]) -> list[Cls]:
    out = a[:]
    for c in b:
        if not any(c is d for d in out):
            out.append(c)
    return out


# -- constants --------------------------------------------------------------------------------


def fold(op: str, x: int, y: int) -> int | None:
    """x op y of any size; None where a zero divides, a count is negative or the result is too long."""
    match op:
        case "add":
            return x + y
        case "sub":
            return x - y
        case "mult":
            return None if x.bit_length() + y.bit_length() > FOLD_BITS else x * y
        case "floordiv":
            return None if y == 0 else x // y
        case "mod":
            return None if y == 0 else x % y
        case "bitand":
            return x & y
        case "bitor":
            return x | y
        case "bitxor":
            return x ^ y
        case "lshift":
            if y < 0:
                return None
            if x == 0:
                return 0
            return x << y if x.bit_length() + y <= FOLD_BITS else None
        case "rshift":
            return None if y < 0 else x >> min(y, x.bit_length() + 1)
        case "pow":
            if y < 0:
                return None
            if x == 0 or abs(x) == 1:
                return 1 if y % 2 == 0 and (x != 0 or y == 0) else x
            if x.bit_length() * y > FOLD_BITS:
                return None
            out = 1
            for _ in range(y):
                out *= x
            return out
        case _:
            return None


def const_big(x: Expr) -> int | None:
    """A constant int expression's value, of any size."""
    if isinstance(x.ty, TFixed):
        return None
    match x.e:
        case IntLit(n):
            return n
        case ConstRef(k):
            if k.int_value is not None:
                return k.int_value
            match k.value.e:
                case IntLit(n):
                    return n
                case _:
                    return None
        case Neg(y):
            v = const_big(y)
            return None if v is None else -v
        case Arith(op, a, b):
            left = const_big(a)
            right = const_big(b)
            return None if left is None or right is None else fold(op, left, right)
        case _:
            return None


def const_value(x: Expr) -> int | None:
    """The same where the value, and each on the way to it, fits 64 bits."""
    if isinstance(x.ty, TFixed):
        return None
    v: int | None = None
    match x.e:
        case IntLit(n):
            v = n
        case ConstRef(k):
            v = k.int_value
        case Neg(y):
            inner = const_value(y)
            v = None if inner is None else -inner
        case Arith(op, a, b):
            left = const_value(a)
            right = const_value(b)
            if left is not None and right is not None:
                v = fold(op, left, right)
        case _:
            pass
    return v if v is not None and INT_MIN <= v <= INT_MAX else None


def int_folded(x: Expr) -> bool:
    return x.ty == TInt() and const_big(x) is not None


def masked_shift(whole: Expr, op: str, a: Expr, b: Expr) -> Arith | None:
    """(x << n) & mask on ints, the mask a constant that is not negative (either way round) and the
    shift no constant: the shift (Types.masked_shift)."""
    if op != "bitand" or whole.ty != TInt():
        return None
    for s, m in [(a, b), (b, a)]:
        mask = const_value(m)
        match s.e:
            case Arith("lshift", x, n) as shift if mask is not None and mask >= 0 and s.ty == TInt() and x.ty == TInt() and n.ty == TInt():
                if m.ty == TInt() and const_value(s) is None:
                    return shift
            case _:
                pass
    return None


def not_negative(n: Expr | None) -> bool:
    if n is None:
        return False
    v = const_value(n)
    return v is not None and v >= 0


def nonzero(x: Expr) -> bool:
    """A divisor known not to be zero (a constant)."""
    match x.e:
        case FloatLit(zero):
            return not zero
        case IntLit(n):
            return n != 0
        case ConstRef(k):
            return nonzero(k.value)
        case Neg() | Arith() if int_folded(x):   # 2**64
            return const_big(x) != 0
        case Neg(y) | ToFloat(y, _) | Widen(y):
            return nonzero(y)
        case _:
            return False


# -- types ------------------------------------------------------------------------------------


def hashes_float(t: Ty) -> bool:
    """Whether a key of type t may be a nan, which the runtime refuses to hash."""
    match t:
        case TFloat() | TVar():
            return True
        case TTuple(ts) | TUnion(ts):
            return any(hashes_float(x) for x in ts)
        case TTupleOf(x) | TOptional(x):
            return hashes_float(x)
        case _:
            return False


def keyed_by_float(t: Ty) -> bool:
    match t:
        case TDict(k, _) | TSet(k) | TFrozenSet(k):
            return hashes_float(k)
        case _:
            return False


def repeated_ty(t: Ty) -> bool:
    return isinstance(t, (TStr, TBytes, TByteArray, TList))


def literal_length(x: Expr) -> int | None:
    match x.e:
        case ListLit(xs):
            return len(xs)
        case StrLit(n):
            return n
        case _:
            return None


def small_repeat(a: Expr, b: Expr) -> bool:
    """xs * n of a literal and a constant count, both small."""
    for x, n in [(a, b), (b, a)]:
        length = literal_length(x)
        count = const_value(n)
        if length is not None and length <= 0x10000 and count is not None and count <= 0x100000:
            return True
    return False


def iterates_dict(x: Expr) -> bool:
    match x.ty, x.e:
        case (TDict() | TDictView()), _:
            return True
        case _, Call(CBuiltin(Builtin("dict_view")), [Expr(ty=TDict())]):
            return True
        case _:
            return False


def writes_dict(x: Expr) -> bool:
    match x.e:
        case Call(CBuiltin(Builtin("dict_set" | "del_item")), _):
            return True
        case Call(CBuiltin(Builtin(writes_receiver=True)), [Expr(ty=TDict()), *_]):
            return True
        case Call(CFunc() | CGeneric() | CMethod() | CGenericMethod() | CSuper() | CCtor(), _) | Operator() | CallValue():
            return True
        case _:
            return any(writes_dict(y) for y in children(x))


def may_write_dict(body: list[Stmt]) -> bool:
    for s in body:
        if isinstance(s.s, With) or any(writes_dict(x) for x in stmt_exprs(s)) or any(may_write_dict(b) for b in sub_blocks(s)):
            return True
    return False


def holds_any(t: Ty) -> bool:
    match t:
        case TAny():
            return True
        case TList(x) | TTupleOf(x) | TOptional(x) | TSet(x) | TFrozenSet(x):
            return holds_any(x)
        case TDict(k, v) | TDictView(_, k, v):
            return holds_any(k) or holds_any(v)
        case TTuple(xs) | TUnion(xs):
            return any(holds_any(x) for x in xs)
        case _:
            return False


def own_attribute_read(x: Expr) -> bool:
    """The read of an attribute both a class and its objects have (Hir.own_attribute_read)."""
    match x.e:
        case Comp(body) if len(body) > 0:
            match body[-1].s:
                case If(Expr(e=Test("has_field")), [Stmt(s=Assign(_, Expr(e=Field())))], _):
                    return True
                case _:
                    return False
        case _:
            return False


def may_change(x: Expr) -> bool:
    """A place a call may change between a test of it and a read (Hir.may_change)."""
    match x.e:
        case Field():
            return True
        case Local(v):
            return v.boxed or v.rebound
        case _:
            return own_attribute_read(x)


def holds_none(t: Ty) -> bool:
    match t:
        case TNone() | TOptional() | TAny() | TVar():
            return True
        case TUnion(ts):
            return TNone() in ts
        case _:
            return False


def direct_generator(g: Expr) -> bool:
    """A generator made by this very call."""
    match g.e:
        case Call(CFunc(f) | CGeneric(f, _), _):
            return f.generator
        case _:
            return False


def leaf_body(body: list[Stmt]) -> bool:
    """Whether a body runs no loop and calls none of the program's functions or methods."""

    def calls(x: Expr) -> bool:
        match x.e:
            case Call(CBuiltin(), _):
                return False
            case Call() | CallValue() | Comp():
                return True
            case _:
                return False

    for s in body:
        if isinstance(s.s, (While, ForRange, ForList, ForIter)) or any(exists_expr(calls, x) for x in stmt_exprs(s)):
            return False
        if not all(leaf_body(b) for b in sub_blocks(s)):
            return False
    return True


def short_range(start: Expr, stop: Expr, step: int) -> bool:
    a = const_value(start)
    z = const_value(stop)
    if a is None or z is None:
        return False
    span = z - a if step > 0 else a - z
    return span <= 0 or (span + abs(step) - 1) // abs(step) <= SHORT_RANGE_STEPS


class Sites:
    """What the bodies hold that the whole-program sets are made of."""

    def __init__(self) -> None:
        # the function values the program makes: their types, and what a call of one may run
        self.values: list[tuple[Ty, Node]] = []
        # the function types map() and filter() iterators call when they are resumed
        self.iterator_fns: list[Ty] = []
        self.job_fns: list[Func] = []
        # the types of the function values passed to the host
        self.host_fns: list[Ty] = []
        # the locals that only ever hold one nested function: its def, and how often each is assigned
        self.defs: dict[int, Func] = {}
        self.assigned: dict[int, int] = {}


class Effects:
    def __init__(self, p: Program) -> None:
        self.program = p
        self.builtin: dict[str, Cls] = {}
        for c in p.classes:
            if c.builtin and c.name not in self.builtin:
                self.builtin[c.name] = c
        for name, base in BUILTIN_BASES:
            if name not in self.builtin:
                made = Cls(-1, name, "", builtin=True)
                if base != "":
                    made.base = self.builtin[base]
                self.builtin[name] = made
        self.funcs: list[Func] = []
        for m in p.modules:
            self.funcs.extend(m.funcs)
        for m in p.modules:
            self.funcs.extend(m.closures)
        for m in p.modules:
            self.funcs.extend(m.method_closures)
        self.meths = [me for m in p.modules for c in m.classes for me in c.methods]
        self.inits: dict[int, bool] = {}
        self.library: dict[str, bool] = {}
        for m in p.modules:
            self.library[m.name] = "stdlib/" in m.path
            if m.init is not None:
                self.inits[m.init.index] = True
        self.generated_nodes: dict[str, int] = {}
        self.generated_of: list[tuple[Cls, str]] = []
        self.recursive: dict[str, bool] = {}
        self.polling: dict[int, bool] = {}
        self.unset_attributes: dict[tuple[str, str, str], bool] = {}
        self.generator_raises: list[Cls] = []
        self.job_raises: list[Cls] = []
        self.fn_raises: list[tuple[Ty, list[Cls]]] = []
        self.sites = Sites()
        # the __str__ and __repr__ methods of the program's exception classes, when the program
        # makes an exception whose args may hold another (`raise B(e)`), whose text is part of
        # the first one's
        self.held_texts: list[Meth] = []
        self.held: list[Cls] = []  # the classes of what the args of exceptions hold
        self.holds_anything = False  # an Any among them
        self.value_types: list[Ty] = []

    def err(self, *names: str) -> list[Cls]:
        return [self.builtin[n] for n in names]

    def cls(self, t: TClass) -> Cls:
        return self.program.classes[t.cls]

    # -- what the runtime calls on objects --

    def classes_in(self, t: Ty) -> list[Cls]:
        """The classes whose objects a value of type t may hold, itself or inside."""
        out: list[Cls] = []
        self.add_classes(t, out)
        return out

    def add_class(self, c: Cls, out: list[Cls]) -> None:
        for a in c.targs:
            self.add_classes(a, out)
        g = generic_of(c)
        if not any(g is d for d in out):
            out.append(g)
            if g.dataclass:
                for f in g.dfields:
                    self.add_classes(f.ty, out)

    def add_classes(self, t: Ty, out: list[Cls]) -> None:
        match t:
            case TClass():
                self.add_class(self.cls(t), out)
            case TVar():  # any class the program gives a type parameter
                for c in self.program.type_arguments:
                    self.add_class(c, out)
            case TList(x) | TTupleOf(x) | TOptional(x) | TSet(x) | TFrozenSet(x):
                self.add_classes(x, out)
            case TDict(k, v) | TDictView(_, k, v):
                self.add_classes(k, out)
                self.add_classes(v, out)
            case TTuple(xs) | TUnion(xs):
                for y in xs:
                    self.add_classes(y, out)
            case _:
                pass

    def hashed_in(self, t: Ty) -> list[Cls]:
        """The classes of the keys and elements comparing a value of type t hashes."""
        match t:
            case TDict(k, v) | TDictView(_, k, v):
                return self.classes_in(k) + self.hashed_in(v)
            case TSet(x) | TFrozenSet(x):
                return self.classes_in(x)
            case TList(x) | TTupleOf(x) | TOptional(x):
                return self.hashed_in(x)
            case TTuple(xs) | TUnion(xs):
                return [c for y in xs for c in self.hashed_in(y)]
            case _:
                return []

    def runtime_dunder(self, c: Cls, name: str) -> list[Meth]:
        """The method an object of c has, or where it has none its subclasses' (virtual calls)."""
        m = find_method(c, name)
        if m is not None:
            return [m]
        return [x for s in generic_of(c).subclasses for x in self.runtime_dunder(s, name)]

    def default_runs(self, m: Meth) -> list[Meth]:
        """What a default __format__ or __str__ runs."""
        if not is_default_text(m):
            return []
        if m.cls.dstr is m:
            return self.runtime_dunder(m.cls, "__repr__")
        s = str_method(m.cls)
        return [] if s is None or s is m else [s]

    def generates(self, c: Cls, name: str) -> bool:
        return generated_by(c, name) is not None

    def generated_node(self, c: Cls, method: str) -> list[Node]:
        """The node of the method the dataclass c generates, numbered below 0."""
        name = generated_name(method)
        if not self.generates(c, name):
            return []
        key = generated_key(c, name)
        if key not in self.generated_nodes:
            self.generated_nodes[key] = -1 - len(self.generated_nodes)
            maker = generated_by(c, name)
            self.generated_of.append((generic_of(c) if maker is None else maker, name))
        return [NSet(self.generated_nodes[key])]

    def runtime_runs(self, c: Cls, name: str) -> list[Node]:
        out: list[Node] = []
        for m in self.runtime_dunder(c, name):
            out.append(NVirtual(m))
        self.add_generated(c, name, out)
        return out

    def add_generated(self, c: Cls, name: str, out: list[Node]) -> None:
        out.extend(self.generated_node(c, name))
        for s in generic_of(c).subclasses:
            self.add_generated(s, name, out)

    def generated_callees(self, n: int) -> list[Node]:
        c, name = self.generated_of[-1 - n]
        out: list[Node] = []
        for f in c.dfields:
            for k in self.classes_in(f.ty):
                out.extend(self.runtime_runs(k, name))
            if name == "__eq__":
                for k in self.hashed_in(f.ty):
                    out.extend(self.runtime_runs(k, "__hash__"))
        return out

    def base_init_runs(self, m: Meth) -> Meth | None:
        return find_method(m.cls, "__post_init__") if m.cls.dinit is m else m

    # -- counting and polling --

    def is_library(self, module: str) -> bool:
        return self.library.get(module, False)

    def counts_func(self, f: Func) -> bool:
        if f.host or (f.name.startswith("$") and f.index not in self.inits):
            return False
        return not self.is_library(f.module) or func_key(f) in self.recursive

    def counts_meth(self, m: Meth) -> bool:
        return not m.host and (not self.is_library(m.cls.module) or meth_key(m) in self.recursive)

    def mark_polling(self, body: list[Stmt]) -> None:
        for s in body:
            match s.s:
                case ForRange(_, start, stop, step, b) if short_range(start, stop, step) and leaf_body(b):
                    pass
                case While() | ForRange() | ForList() | ForIter():
                    self.polling[s.id] = True
                case _:
                    pass
            for b in sub_blocks(s):
                self.mark_polling(b)

    # -- what callees raise --

    def host_raised(self) -> list[Cls]:
        exc = self.builtin["Exception"]
        base = self.builtin["BaseException"]
        return [exc] + [c for c in self.program.declared if c.host and subclass(c, base) and not subclass(c, exc)]

    def host_exceptions(self) -> list[Cls]:
        base = self.builtin["BaseException"]
        return [c for c in self.program.declared if c.host and subclass(c, base)]

    def pep479(self, r: list[Cls]) -> list[Cls]:
        stop = self.builtin["StopIteration"]
        if any(subclass(c, stop) for c in r):
            return union([c for c in r if not subclass(c, stop)], self.err("RuntimeError"))
        return r

    def resumed_raises(self, g: Expr) -> list[Cls]:
        match g.e:
            case Call(CFunc(f) | CGeneric(f, _), _) if f.generator:
                return f.raises
            case _:
                return union(self.generator_raises, self.err("ValueError"))

    def ty_match(self, a: Ty, b: Ty) -> bool:
        """Whether a value of type a may be one of type b, as a call of a function value sees it."""
        match a, b:
            case (TVar(), _) | (_, TVar()):
                return True
            case (TList(x), TList(y)) | (TTupleOf(x), TTupleOf(y)) | (TOptional(x), TOptional(y)):
                return self.ty_match(x, y)
            case (TIter(x), TIter(y)) | (TSet(x), TSet(y)) | (TFrozenSet(x), TFrozenSet(y)):
                return self.ty_match(x, y)
            case TDict(k, v), TDict(l, w):
                return self.ty_match(k, l) and self.ty_match(v, w)
            case TDictView(i, k, v), TDictView(j, l, w):
                return i == j and self.ty_match(k, l) and self.ty_match(v, w)
            case (TTuple(xs), TTuple(ys)) | (TUnion(xs), TUnion(ys)):
                return self.all_match(xs, ys)
            case TFunc(xs, x), TFunc(ys, y):
                return self.all_match(xs, ys) and self.ty_match(x, y)
            case TClass(), TClass():
                c = self.cls(a)
                d = self.cls(b)
                if generic_of(c) is not generic_of(d):
                    return False
                return len(c.targs) == 0 or len(d.targs) == 0 or all(self.ty_match(t, u) for t, u in zip(c.targs, d.targs))
            case _:
                return a == b

    def all_match(self, xs: tuple[Ty, ...], ys: tuple[Ty, ...]) -> bool:
        return len(xs) == len(ys) and all(self.ty_match(x, y) for x, y in zip(xs, ys))

    def value_raises(self, t: Ty) -> list[Cls]:
        out: list[Cls] = []
        for u, rs in self.fn_raises:
            if self.ty_match(t, u):
                out = union(out, rs)
        return out

    def runtime_raises(self, b: Builtin) -> list[Cls]:
        """The classes the runtime's own functions raise, by their C++ name."""
        name = b.cpp
        if name in VALUE_ERROR:
            return self.err("ValueError")
        match name:
            case "snakehead::time::sleep" | "snakehead::to_int" | "snakehead::round_float":
                return self.err("ValueError", "OverflowError")
            case "ljust" | "rjust" | "center" | "snakehead::ord" | "snakehead::overload_not_none" | "snakehead::exception_code":
                return self.err("TypeError")
            case "find" | "count" | "contains" | "extend":
                return self.err("ValueError", "TypeError")
            case "snakehead::truediv_u64_int" | "snakehead::divmod_float" | "snakehead::divmod_int":
                return self.err("ZeroDivisionError")
            case "snakehead::round_float_digits" | "expandtabs" | "snakehead::percent_chr":
                return self.err("OverflowError")
            case "snakehead::tuple_index":
                return self.err("IndexError")
            case "snakehead::exception_notes":
                return self.err("AttributeError")
            case "snakehead::int_text":  # past 4300 digits it leaves at once
                return []
            case "snakehead::len_result":  # a negative __len__
                return self.err("ValueError")
            case "snakehead::delitem_u64" | "popitem":
                return self.err("KeyError")
            case "snakehead::key_check" | "snakehead::del_key":
                return self.err("KeyError", "ValueError")
            case "snakehead::free_var":
                return self.err("NameError")
            case "pop" | "erase":
                return self.err("IndexError", "KeyError", "ValueError")
            case "remove":
                return self.err("ValueError", "KeyError")
            case "snakehead::list_fsum" | "snakehead::sorted" | "sort" | "snakehead::py_contains" | "snakehead::py_count":
                return []
            case "decode_named":
                return self.err("UnicodeDecodeError", "LookupError", "ValueError")
            case "snakehead::encode_named":
                return self.err("UnicodeEncodeError", "LookupError", "ValueError")
            case "snakehead::bytes::of_count":
                return self.err("ValueError", "MemoryError", "OverflowError")
            case _:
                pass
        if name.startswith("snakehead::overload_member"):
            return self.err("TypeError")
        if name.startswith("snakehead::format_"):
            return self.err("ValueError")
        if name.startswith("snakehead::ffi::"):
            return self.err("IndexError", "RuntimeError", "OverflowError", "TypeError", "ValueError", "MemoryError")
        if name.startswith("snakehead::math::"):
            return self.err("ValueError", "OverflowError")
        if name.startswith("decode_"):
            return self.err("UnicodeDecodeError")
        if name.startswith("snakehead::encode_"):
            return self.err("UnicodeEncodeError")
        if name.endswith("::of_count"):
            return self.err("ValueError", "MemoryError")
        if name.endswith("::of_ints") or name.endswith("::fromhex"):
            return self.err("ValueError")
        if name.endswith("_u64"):
            return self.err("ValueError", "KeyError")
        return self.err("Exception")

    def builtin_raises(self, b: Builtin) -> list[Cls]:
        if not b.fails:
            return []
        match b:
            case Builtin("assert_fail"):
                return self.err("AssertionError")
            case Builtin("enum_of" | "executor_new" | "parse_int" | "parse_int_base" | "parse_float" | "chr" | "pow_mod" | "hash" | "frozenset"):
                return self.err("ValueError")
            case Builtin("enum_named"):
                return self.err("KeyError")
            case Builtin("store_fixed") | Builtin("round_digits", _, TFloat()):
                return self.err("OverflowError")
            case Builtin("generator_op" | "job_op"):
                return []
            case Builtin("job_submit"):
                return self.err("RuntimeError")
            case Builtin("float_to_int" | "round"):
                return self.err("ValueError", "OverflowError")
            case Builtin("ord" | "dynamic_to" | "narrow"):
                return self.err("TypeError")
            case Builtin("divmod"):
                return self.err("ZeroDivisionError")
            case Builtin("del_item"):
                return self.err("IndexError", "KeyError", "ValueError")
            case Builtin("any_get"):
                return self.err("TypeError", "AttributeError")
            case Builtin("dynamic"):
                return self.dynamic_raises()
            case Builtin("reflect", "setattr" | "set" | "getattr" | "getattr_or" | "get" | "get_optional"):
                return self.err("AttributeError", "TypeError", "OverflowError")
            case Builtin("reflect", "vars"):
                return self.err("TypeError", "OverflowError")
            case Builtin("reflect"):
                return self.err("AttributeError", "TypeError")
            case _:
                return self.runtime_raises(b)

    def dynamic_raises(self) -> list[Cls]:
        """What an operation of dynamic code raises: CPython's exceptions, and the program's own."""
        base = self.builtin["BaseException"]
        own = [c for c in self.program.declared if not c.host and not c.builtin and subclass(c, base)]
        every = self.err(
            "TypeError", "AttributeError", "ValueError", "IndexError", "KeyError", "ZeroDivisionError", "OverflowError",
            "StopIteration", "RuntimeError", "RecursionError", "AssertionError", "NameError", "NotImplementedError",
        )  # fmt: skip
        return union(every, own)

    def exit_raises(self, m: Meth) -> list[Cls]:
        """What a with's __exit__ raises, and the truth of what it returned (an Any's)."""
        own = self.meth_raises(m)
        return union(own, self.dynamic_raises()) if isinstance(m.ret, TAny) else own

    def own_raises(self, m: Meth) -> list[Cls]:
        """What m itself raises: a host's method what the host reports, unless its stub claims @noraise."""
        if m.host and not m.noraise:
            return union(m.raises, self.host_raised())
        return union(m.raises, self.err("OverflowError")) if m.converts else m.raises

    def meth_raises(self, m: Meth) -> list[Cls]:
        """What a virtual call of m raises."""
        own = self.own_raises(m)
        for o in m.overrides:
            own = union(own, self.meth_raises(o))
        for r in self.default_runs(m):
            if r is not m:
                own = union(own, self.meth_raises(r))
        return own

    def callee_raises(self, c: Callee) -> list[Cls]:
        match c:
            case CFunc(f) | CGeneric(f, _):
                if f.generator:
                    return []
                return self.host_raised() if f.host else f.raises
            case CMethod(m):
                return self.meth_raises(m)
            case CGenericMethod(m) | CSuper(m):
                return self.own_raises(m)
            case CCtor(k):
                made = ctor_meth(k)
                return [] if made is None else self.own_raises(made)
            case CBuiltin(Builtin("generator_op", "send")):
                return union(self.generator_raises, self.err("StopIteration", "TypeError", "ValueError"))
            case CBuiltin(Builtin("generator_op", "next" | "throw")):
                return union(self.generator_raises, self.err("StopIteration", "ValueError"))
            case CBuiltin(Builtin("generator_op", "close")):
                return union(self.generator_raises, self.err("RuntimeError", "ValueError"))
            case CBuiltin(Builtin("generator_op")):
                return union(self.generator_raises, self.err("ValueError"))
            case CBuiltin(Builtin("job_op", "result")):
                return union(self.job_raises, self.err("RuntimeError"))
            case CBuiltin(b):
                return self.builtin_raises(b)

    def callee_fails(self, c: Callee) -> bool:
        match c:
            case CBuiltin(b):
                return b.fails
            case CFunc(f) | CGeneric(f, _):
                return f.fails or f.host
            case CMethod(m):
                return m.fails or any(o.fails for o in m.overrides)
            case CGenericMethod(m) | CSuper(m):
                return m.fails
            case CCtor(k):
                made = ctor_meth(k)
                return made is not None and made.fails

    # -- fields that may not be set --

    def protocol_of(self, t: Ty) -> Cls | None:
        """The Protocol a value of type t is read through."""
        match t:
            case TClass():
                c = self.cls(t)
                return c if c.kind == "protocol" else None
            case TVar(n):
                return self.program.protocols.get(n)
            case _:
                return None

    def reads_unset(self, t: Ty, name: str) -> bool:
        """Whether a read of the field of a value of type t is checked."""
        p = self.protocol_of(t)
        if p is not None:
            return (p.module, p.name, name) in self.unset_attributes
        match t:
            case TClass():
                c = self.cls(t)
                return not c.value and field_may_be_unset(c, name)
            case _:
                return False

    def bind(self, x: Expr, out: list[tuple[Cls, Ty]]) -> None:
        """The Protocols a value is bound to in an expression, each with the value's type."""
        match x.e:
            case Call(CCtor(c), _):
                proto = generic_of(c).erased
                if proto is not None and len(c.targs) == 1:
                    out.append((generic_of(proto), c.targs[0]))
            case Call(CGeneric(f, ts), _):
                for name, t in zip(f.tparams, ts):
                    param = self.program.protocols.get(name)
                    if param is not None:
                        out.append((generic_of(param), t))
            case _:
                pass
        for y in children(x):
            self.bind(y, out)

    def bind_block(self, body: list[Stmt], out: list[tuple[Cls, Ty]]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.bind(x, out)
            for b in sub_blocks(s):
                self.bind_block(b, out)

    def protocol_bindings(self) -> None:
        """The attributes of Protocols that a class bound to one may leave unset (Unset, a pass before
        this one whose result the document does not have)."""
        bindings: list[tuple[Cls, Ty]] = []
        for f in self.funcs:
            self.bind_block(f.body, bindings)
        for m in self.meths:
            self.bind_block(m.body, bindings)
        changed = True
        while changed:
            changed = False
            for proto, t in bindings:
                for a in proto.fields:
                    key = (proto.module, proto.name, a.name)
                    if key not in self.unset_attributes and self.reads_unset(t, a.name):
                        self.unset_attributes[key] = True
                        changed = True

    # -- expressions --

    def checked(self, x: Expr) -> str:
        """The name of the field x reads through a check (it may not be set yet), or ""."""
        match x.e:
            case Field(o, f):
                return f.name if self.reads_unset(o.ty, f.name) else ""
            case _:
                return ""

    def checked_field(self, o: Expr, f: FieldRec) -> bool:
        return self.checked(Expr(Field(o, f), f.ty)) != ""

    def arith_raises(self, op: str, t: Ty, b: Expr | None, overflows: bool = True) -> list[Cls]:
        """What the arithmetic op on operands of type t raises of itself; b: the right operand;
        overflows: whether the quotient of two ints may be past a float's range."""
        match op, t:
            case "mult", (TStr() | TBytes()):
                return self.err("MemoryError", "OverflowError")
            case "mult", (TByteArray() | TList()):
                return self.err("MemoryError")
            case ("add" | "sub" | "mult"), (TInt() | TVar()):
                return []
            case ("lshift" | "rshift"), (TInt() | TFixed()):
                return [] if not_negative(b) else self.err("ValueError")
            case "pow", TInt() if not_negative(b):
                return []
            case "pow", (TInt() | TVar()):
                return self.err("ZeroDivisionError", "ValueError")
            case "pow", TFloat():
                return self.err("OverflowError", "ZeroDivisionError")
            case "div", (TInt() | TVar()) if overflows:
                return self.err("OverflowError") if b is not None and nonzero(b) else self.err("OverflowError", "ZeroDivisionError")
            case ("div" | "floordiv" | "mod"), _:
                return [] if b is not None and nonzero(b) else self.err("ZeroDivisionError")
            case _:
                return []

    def op_raises(self, x: Expr) -> list[Cls]:
        """What an expression's own operation raises (not its operands')."""
        match x.e:
            case Arith(op, a, b, over):
                if int_folded(x):
                    return []
                shift = masked_shift(x, op, a, b)
                if shift is not None:
                    return [] if not_negative(shift.right) else self.err("ValueError")
                if op == "mult" and repeated_ty(x.ty):
                    return [] if small_repeat(a, b) else self.arith_raises(op, x.ty, b)
                return self.arith_raises(op, a.ty, b, over)
            case ToFloat(_, True):
                return self.err("OverflowError")
            case Index(a, _):
                match a.ty:
                    case TDict(k, _):
                        return self.err("KeyError", "ValueError") if hashes_float(k) else self.err("KeyError")
                    case TList() | TStr() | TTuple() | TTupleOf() | TBytes() | TByteArray():
                        return self.err("IndexError")
                    case _:
                        return self.err("IndexError", "KeyError")
            case UnionCast(Expr(e=Call(CFunc(), _))):
                return self.err("TypeError")
            case (UnionGet(y) | UnionCast(y)) if may_change(y):
                return self.err("TypeError")
            case NotNone(_, use):
                return self.err("TypeError") if use == "passed" else self.err("AttributeError")
            case Field():
                return self.err("AttributeError") if self.checked(x) != "" else []
            case NarrowedAs():
                return self.err("TypeError", "AttributeError")
            case Call(CBuiltin(), [Expr(ty=t), _, *_]) if keyed_by_float(t):
                return self.err("ValueError")
            case Call(CBuiltin(), [_, *_]) if keyed_by_float(x.ty):
                return self.err("ValueError")
            case _:
                return []

    def dunders_raise(self, names: list[str], x: Expr) -> list[Cls]:
        """What the methods the runtime calls on the objects x may hold raise."""
        out: list[Cls] = []
        for c in self.classes_in(x.ty):
            for n in names:
                made = generated_name(n)
                if self.generates(c, made) and generated_key(c, made) in self.recursive:
                    out = union(out, self.err("RecursionError"))
                for m in self.runtime_dunder(c, n):
                    out = union(out, self.meth_raises(m))
        return out

    def exception_texts(self, x: Expr) -> list[Meth]:
        """str(e) or repr(e) of an exception by its args, where a class of the program below the
        static one has its own __str__ or __repr__: the methods the runtime finds by the object's
        class; and those of the exceptions its args may hold."""
        match x.e:
            case Call(CBuiltin(Builtin(cpp="snakehead::exception_str" | "snakehead::exception_str_or_none")), [y]):
                name = "__str__"
            case Call(CBuiltin(Builtin(cpp="snakehead::exception_repr" | "snakehead::exception_repr_or_none")), [y]):
                name = "__repr__"
            case _:
                return []
        t = y.ty
        if isinstance(t, TOptional):
            t = t.item
        if not isinstance(t, TClass):
            return []
        c = self.cls(t)
        below = [
            m
            for k in reversed(self.program.declared)
            if not k.builtin and k is not c and subclass(k, c)
            for m in k.methods
            if m.name == name
        ]
        return below + [m for m in self.held_texts if not any(m is o for o in below)]

    def is_exception(self, c: Cls) -> bool:
        return subclass(c, self.builtin["BaseException"])

    def hold(self, xs: list[Expr]) -> None:
        """xs are kept in an exception's args."""
        for x in xs:
            match x.e:
                case Call(CBuiltin(Builtin("any_box")), [y]):
                    t = y.ty
                case _:
                    t = x.ty
            if holds_any(t):
                self.holds_anything = True
            else:
                self.add_classes(t, self.held)

    def note_held_texts(self) -> None:
        self.held_texts = [
            m
            for k in reversed(self.program.declared)
            if not k.builtin and (self.holds_anything or any(subclass(k, c) for c in self.held))
            for m in k.methods
            if m.name == "__str__" or m.name == "__repr__"
        ]

    def runtime_calls_raise(self, x: Expr) -> list[Cls]:
        """What the runtime runs of the program's code inside the operation x itself raises."""
        out: list[Cls] = []
        texts = self.exception_texts(x)
        if len(texts) > 0:
            for m in texts:
                out = union(out, self.meth_raises(m))
            return out
        match x.e:
            case Call(CBuiltin(Builtin("print" | "str" | "repr")), xs) | Format(xs):
                for y in xs:
                    out = union(out, self.dunders_raise(TEXT_DUNDERS, y))
            case Call(CBuiltin(), xs):
                for y in xs:
                    out = union(out, self.dunders_raise(KEY_DUNDERS, y))
                    if isinstance(y.ty, TFunc):
                        out = union(out, self.value_raises(y.ty))
            case Compare(op, a, _):
                return self.dunders_raise(cmp_dunders(op), a)
            case Chain(xs, ops):
                for y in xs:
                    out = union(out, self.dunders_raise(chain_dunders(ops), y))
            case Index(Expr(ty=TDict()), k):
                return self.dunders_raise(KEY_DUNDERS, k)
            case Arith(_, Expr(ty=TSet() | TFrozenSet()) as a, _):
                return self.dunders_raise(KEY_DUNDERS, a)
            case _:
                pass
        return out

    def exprs_raise(self, xs: list[Expr]) -> list[Cls]:
        out: list[Cls] = []
        for x in xs:
            out = union(out, self.expr_raises(x))
        return out

    def expr_raises(self, x: Expr) -> list[Cls]:
        own = union(self.op_raises(x), self.runtime_calls_raise(x))
        match x.e:
            case Call(CBuiltin(Builtin("generator_op", "throw")) as throw, [_, Expr(ty=TClass() as t)] as xs):
                # (the exception thrown may come back)
                rest = union(self.exprs_raise(xs), union(self.callee_raises(throw), [self.cls(t)]))
            case Call(c, xs):
                rest = union(self.exprs_raise(xs), [] if cannot_raise(c, xs) else self.callee_raises(c))
            case Operator(m, a, b):
                rest = union(self.exprs_raise([a, b]), self.meth_raises(m))
            case CallValue(value, xs):
                rest = union(self.exprs_raise([value] + xs), self.value_raises(value.ty))
            case Comp(body):
                rest = self.block_raises(body)
            case _:
                rest = self.exprs_raise(children(x))
        return union(own, rest)

    def expr_fails(self, x: Expr) -> bool:
        match x.e:
            case Neg() | Arith() if int_folded(x):
                return False
            case Arith("mult", a, b) if repeated_ty(x.ty):
                return not small_repeat(a, b) or self.expr_fails(a) or self.expr_fails(b)
            case Arith(op, a, b, over):
                return over or self.arith_fails(x, op, a, b)
            case ToFloat(_, True):
                return True
            case Call(c, xs):
                return (self.callee_fails(c) and not cannot_raise(c, xs)) or self.any_fails(xs)
            case Compare("eq" | "ne" as op, Expr(ty=TClass(k)) as a, b):
                g = self.program.classes[k]
                own = generated_by(g, "__eq__") is not None or find_method(g, "__eq__") is not None or (op == "ne" and find_method(g, "__ne__") is not None)
                return (own and len(self.dunders_raise(cmp_dunders(op), a)) > 0) or self.any_fails([a, b])
            case Compare("eq" | "ne", Expr(ty=TUnion() | TOptional()), _):
                return len(self.runtime_calls_raise(x)) > 0 or self.any_fails(children(x))
            case Index() | CallValue() | NotNone() | NarrowedAs():
                return True
            case UnionCast(Expr(e=Call(CFunc(), _))):
                return True
            case (UnionGet(y) | UnionCast(y)) if may_change(y):
                return True
            case Operator(m, a, b):
                return m.fails or self.any_fails([a, b])
            case Field() if self.checked(x) != "":
                return True
            case Comp(body):
                return self.block_fails(body)
            case _:
                return self.any_fails(children(x))

    def arith_fails(self, x: Expr, op: str, a: Expr, b: Expr) -> bool:
        shift = masked_shift(x, op, a, b)
        if shift is not None:
            return self.any_fails([shift.left, shift.right]) or not not_negative(shift.right)
        both = self.expr_fails(a) or self.expr_fails(b)
        match op, a.ty:
            case ("add" | "sub" | "mult"), (TInt() | TVar()):
                return both
            case ("lshift" | "rshift"), (TInt() | TFixed()):
                return both or not not_negative(b)
            case "pow", TInt() if not_negative(b):
                return both
            case ("div" | "mod" | "floordiv"), _:
                return self.expr_fails(a) or not nonzero(b)
            case "pow", _:
                return True
            case _:
                return both

    def any_fails(self, xs: list[Expr]) -> bool:
        return any(self.expr_fails(x) for x in xs)

    # -- statements --

    def stmt_op_raises(self, s: Stmt) -> list[Cls]:
        """What a statement's own operation raises (not its expressions')."""
        match s.s:
            case AugLocal(v, op, x):
                return self.arith_raises(op, v.ty, x)
            case AugField(o, f, op, x):
                unset = self.err("AttributeError") if self.checked_field(o, f) else []
                return union(unset, self.arith_raises(op, f.ty, x))
            case AugIndex(Expr(ty=TDict(kt, vt)), k, op, x):
                read = self.err("KeyError", "ValueError") if hashes_float(kt) else self.err("KeyError")
                return union(union(read, self.arith_raises(op, vt, x)), self.dunders_raise(KEY_DUNDERS, k))
            case AugIndex(Expr(ty=TList(t)), _, op, x):
                return union(self.err("IndexError"), self.arith_raises(op, t, x))
            case AugIndex(Expr(ty=TByteArray()), _, op, x):
                return union(self.err("IndexError", "ValueError"), self.arith_raises(op, TInt(), x))
            case AugIndex(_, _, op, x):
                return union(self.err("IndexError", "KeyError"), self.arith_raises(op, TAny(), x))
            case SetIndex(Expr(ty=TDict(kt, _)), k, _):
                return union(self.dunders_raise(KEY_DUNDERS, k), self.err("ValueError") if hashes_float(kt) else [])
            case SetIndex(Expr(ty=TList()), _, _):
                return self.err("IndexError")
            case SetIndex(Expr(ty=TByteArray()), _, _):
                return self.err("IndexError", "ValueError")
            case SetIndex():
                return self.err("IndexError", "KeyError")
            case Unpack(_, Expr(ty=TList())):
                return self.err("ValueError")
            case ForList(_, x, b) if iterates_dict(x) and may_write_dict(b):
                return self.err("RuntimeError")
            case _:
                return []

    def block_raises(self, body: list[Stmt]) -> list[Cls]:
        out: list[Cls] = []
        for s in body:
            out = union(out, self.stmt_raises(s))
        return out

    def stmt_raises(self, s: Stmt) -> list[Cls]:
        r = self.raises_of(s)
        return union(r, self.err("KeyboardInterrupt")) if s.id in self.polling else r

    def raises_of(self, s: Stmt) -> list[Cls]:
        own = self.stmt_op_raises(s)
        for x in stmt_exprs(s):
            own = union(own, self.expr_raises(x))
        match s.s:
            case Raise(Expr(ty=TClass() as t), _):
                return union(own, [self.cls(t)])
            case Raise(None, Var(ty=TClass() as t)):
                return [self.cls(t)]
            case Raise(None, None):
                return self.err("BaseException")
            case ForIter(_, g, b):
                return union(own, union(self.resumed_raises(g), self.block_raises(b)))
            case YieldFrom(g):
                return union(own, self.resumed_raises(g))
            case Yield(_, Var(ty=sent)) if not holds_none(sent):
                return union(own, self.err("TypeError"))
            case Await(w):
                if isinstance(w.ty, TCoro):
                    return union(own, self.resumed_raises(w))
                return union(own, union(self.generator_raises, self.host_exceptions()))
            case Try(b, hs, o, f):
                out = [c for c in self.block_raises(b) if not any(subclass(c, d) for h in hs for d in h.classes)]
                for h in hs:
                    out = union(out, self.block_raises(h.body))
                return union(union(out, self.block_raises(o)), self.block_raises(f))
            case With(_, _, enter, leave, b):
                return union(own, union(self.meth_raises(enter), union(self.exit_raises(leave), self.block_raises(b))))
            case BaseInit(m, _):
                run = self.base_init_runs(m)
                return union(own, [] if run is None else run.raises)
            case _:
                for b in stmt_blocks(s):
                    own = union(own, self.block_raises(b))
                return own

    def block_fails(self, body: list[Stmt]) -> bool:
        return any(self.stmt_fails(s) for s in body)

    def stmt_fails(self, s: Stmt) -> bool:
        if s.id in self.polling or self.any_fails(stmt_exprs(s)):
            return True
        match s.s:
            case ForList(_, x, b) if iterates_dict(x):
                return self.block_fails(b) or may_write_dict(b)
            case ForIter(_, g, b):
                match g.e:
                    case Call(CFunc(f), _):
                        return self.block_fails(b) or f.fails
                    case _:
                        return True
            case YieldFrom(g) | Await(g):
                match g.e:
                    case Call(CFunc(f), _):
                        return f.fails
                    case _:
                        return True
            case Yield(_, Var(ty=t)):
                return not holds_none(t)
            case With(_, _, enter, leave, b):
                return enter.fails or leave.fails or isinstance(leave.ret, TAny) or self.block_fails(b)
            case BaseInit(m, _):
                run = self.base_init_runs(m)
                return run is not None and run.fails
            case AugField(o, fld, _, _) if self.checked_field(o, fld):
                return True
            case _:
                return any(self.block_fails(b) for b in stmt_blocks(s))

    # -- the call graph's edges --

    def value(self, t: Ty) -> Node:
        """The node of what a call of a function value of type t may run."""
        if t not in self.value_types:
            self.value_types.append(t)
        return NSet(FIRST_VALUE + self.value_types.index(t))

    def direct(self, f: Expr) -> Func | None:
        """The nested function a local holds that is assigned once, by its def (maybe read through
        the test of a forward reference)."""
        match f.e:
            case Local(v) | Call(CBuiltin(Builtin(cpp="snakehead::free_var")), [Expr(e=Local(v)), *_]):
                if not v.is_global and self.sites.assigned.get(v.id) == 1:
                    return self.sites.defs.get(v.id)
                return None
            case _:
                return None

    def calls_of(self, body: list[Stmt], out: list[Node]) -> None:
        """What a body calls, for the recursion test."""
        for s in body:
            match s.s:
                case BaseInit(m, _):
                    run = self.base_init_runs(m)
                    if run is not None:
                        out.append(NMeth(run))
                case With(_, _, enter, leave, _):
                    out.append(NVirtual(enter))
                    out.append(NVirtual(leave))
                case ForIter(_, g, _) | YieldFrom(g) if not direct_generator(g):
                    out.append(NSet(RESUMED_BY_LOOP))
                case SetIndex(Expr(ty=TDict()), k, _) | AugIndex(Expr(ty=TDict()), k, _, _):
                    self.runs_on(KEY_DUNDERS, k, out)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.expr_calls(x, out)
            for b in sub_blocks(s):
                self.calls_of(b, out)

    def runs_on(self, names: list[str], x: Expr, out: list[Node]) -> None:
        for c in self.classes_in(x.ty):
            for n in names:
                out.extend(self.runtime_runs(c, n))

    def expr_calls(self, x: Expr, out: list[Node]) -> None:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                if not f.host:
                    out.append(NFunc(f))
                elif f.reenters:
                    out.append(NSet(HOST_REENTRY))
            case Call(CMethod(m) | CGenericMethod(m), _) | Operator(m, _, _):
                out.append(NVirtual(m))
            case Call(CSuper(m), _):
                out.append(NMeth(m))
            case Call(CCtor(c), _):
                made = ctor_meth(c)
                if made is not None:
                    out.append(NMeth(made))
            case Call(CBuiltin(Builtin("generator_op")), _):
                out.append(NSet(RESUMED_BY_CALL))
            case Call(CBuiltin(Builtin("print" | "str" | "repr")), xs) | Format(xs):
                for y in xs:
                    self.runs_on(TEXT_DUNDERS, y, out)
            case Call(CBuiltin(Builtin(cpp="snakehead::free_var")), _):
                pass
            case Call(CBuiltin(), _) if len(self.exception_texts(x)) > 0:
                for m in self.exception_texts(x):
                    out.append(NVirtual(m))
            case Call(CBuiltin(), xs):
                for y in xs:
                    if isinstance(y.ty, TFunc):
                        out.append(self.value(y.ty))
                    self.runs_on(KEY_DUNDERS, y, out)
            case Compare(op, a, _):
                self.runs_on(cmp_dunders(op), a, out)
            case Chain(xs, ops):
                for y in xs:
                    self.runs_on(chain_dunders(ops), y, out)
            case Index(Expr(ty=TDict()), k):
                self.runs_on(KEY_DUNDERS, k, out)
            case Arith(_, Expr(ty=TSet() | TFrozenSet()) as a, _):
                self.runs_on(KEY_DUNDERS, a, out)
            case CallValue(value, _):
                named = self.direct(value)
                out.append(self.value(value.ty) if named is None else NFunc(named))
            case _:
                pass
        for y in children(x):
            self.expr_calls(y, out)

    def callees(self, n: Node) -> list[Node]:
        out: list[Node] = []
        match n:
            case NVirtual(m):
                out.append(NMeth(m))
                for o in m.overrides:
                    out.append(NVirtual(o))
            case NMeth(m) if is_default_text(m):
                if m.cls.dstr is m:
                    return self.runtime_runs(m.cls, "__repr__")
                s = str_method(m.cls)
                if s is not None:
                    out.append(NVirtual(s))
            case NFunc(f):
                self.calls_of(f.body, out)
            case NMeth(m):
                self.calls_of(m.body, out)
            case NSet(k) if k < 0:
                return self.generated_callees(k)
            case NSet(0 | 1 as k):
                if k == RESUMED_BY_CALL:
                    for f in self.funcs:
                        if f.generator:
                            out.append(NFunc(f))
                for t in self.sites.iterator_fns:
                    out.append(self.value(t))
            case NSet(2):
                for m in self.meths:
                    above = None if m.cls.base is None else find_method(m.cls.base, m.name)
                    if above is not None and above.cls.host:
                        out.append(NVirtual(m))
                for t in self.sites.host_fns:
                    out.append(self.value(t))
                for f in self.program.called_by_c:
                    out.append(NFunc(f))
            case NSet(k):
                t = self.value_types[k - FIRST_VALUE]
                for u, target in self.sites.values:
                    if self.ty_match(t, u):
                        out.append(target)
        return out

    # -- what a body reads of other functions --

    def dunder_reads(self, names: list[str], x: Expr, out: list[Node]) -> None:
        for c in self.classes_in(x.ty):
            for n in names:
                for m in self.runtime_dunder(c, n):
                    out.append(NVirtual(m))

    def meth_reads(self, m: Meth, out: list[Node]) -> None:
        """m, and what a default text method runs: __format__ a __str__, that one a __repr__."""
        out.append(NVirtual(m))
        for r in self.default_runs(m):
            if r is not m:
                self.meth_reads(r, out)

    def reads_of(self, body: list[Stmt], out: list[Node]) -> bool:
        """Every function and method whose raise set or fail flag the effects of a body look at; the
        result: whether they read the program's shared sets."""
        shared = False
        for s in body:
            match s.s:
                case ForIter() | YieldFrom() | Await():
                    shared = True
                case With(_, _, enter, leave, _):
                    self.meth_reads(enter, out)
                    self.meth_reads(leave, out)
                case BaseInit(m, _):
                    self.meth_reads(m, out)
                    run = self.base_init_runs(m)
                    if run is not None:
                        self.meth_reads(run, out)
                case SetIndex(Expr(ty=TDict()), k, _) | AugIndex(Expr(ty=TDict()), k, _, _):
                    self.dunder_reads(KEY_DUNDERS, k, out)
                case _:
                    pass
            for x in stmt_exprs(s):
                shared = self.expr_reads(x, out) or shared
            for b in sub_blocks(s):
                shared = self.reads_of(b, out) or shared
        return shared

    def expr_reads(self, x: Expr, out: list[Node]) -> bool:
        shared = False
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                out.append(NFunc(f))
            case Call(CMethod(m) | CGenericMethod(m), _) | Operator(m, _, _):
                self.meth_reads(m, out)
            case Call(CSuper(m), _):
                out.append(NMeth(m))
            case Call(CCtor(c), _):
                made = ctor_meth(c)
                if made is not None:
                    self.meth_reads(made, out)
            case Call(CBuiltin(Builtin("generator_op" | "job_op")), _) | CallValue():
                shared = True
            case Call(CBuiltin(Builtin("print" | "str" | "repr")), xs) | Format(xs):
                for y in xs:
                    self.dunder_reads(TEXT_DUNDERS, y, out)
            case Call(CBuiltin(), _) if len(self.exception_texts(x)) > 0:
                for m in self.exception_texts(x):
                    self.meth_reads(m, out)
            case Call(CBuiltin(), xs):
                for y in xs:
                    self.dunder_reads(KEY_DUNDERS, y, out)
                    shared = shared or isinstance(y.ty, TFunc)
            case Compare(op, a, _):
                self.dunder_reads(cmp_dunders(op), a, out)
            case Chain(xs, ops):
                for y in xs:
                    self.dunder_reads(chain_dunders(ops), y, out)
            case Index(Expr(ty=TDict()), k):
                self.dunder_reads(KEY_DUNDERS, k, out)
            case Arith(_, Expr(ty=TSet() | TFrozenSet()) as a, _):
                self.dunder_reads(KEY_DUNDERS, a, out)
            case _:
                pass
        for y in children(x):
            shared = self.expr_reads(y, out) or shared
        return shared

    # -- the sites the whole-program sets are made of --

    def assign(self, v: Var, times: int = 2) -> None:
        self.sites.assigned[v.id] = self.sites.assigned.get(v.id, 0) + times

    def collect(self, body: list[Stmt]) -> None:
        for s in body:
            match s.s:
                case Assign(v, Expr(e=Closure(f))):
                    self.sites.defs[v.id] = f
                    self.assign(v, 1)
                case Assign(v, _) | AugLocal(v, _, _) | ForRange(v, _, _, _, _) | ForList(v, _, _) | ForIter(v, _, _):
                    self.assign(v)
                case Unpack(vs, _):
                    for v in vs:
                        self.assign(v)
                case With(_, Var() as v, _, _, _):
                    self.assign(v)
                case Try(_, hs, _, _):
                    for h in hs:
                        if h.var is not None:
                            self.assign(h.var)
                case BaseInit(m, xs):
                    if self.is_exception(m.cls):
                        self.hold(xs)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.collect_expr(x)
            for b in sub_blocks(s):
                self.collect(b)

    def collect_expr(self, x: Expr) -> None:
        match x.e:
            case Call(CBuiltin(Builtin("iterator_op", "map" | "filter")), [f, *_]):
                self.sites.iterator_fns.append(f.ty)
            case Call(CBuiltin(Builtin("job_submit")), [_, Expr(e=FuncRef(job)), *_]):
                if not any(job is g for g in self.sites.job_fns):
                    self.sites.job_fns.append(job)
            case Call(CFunc(Func(host=True)) | CGeneric(Func(host=True), _) | CMethod(Meth(host=True)), xs):
                for a in xs:
                    if isinstance(a.ty, TFunc):
                        self.sites.host_fns.append(a.ty)
            case Closure(made) | FuncRef(made) | GenericRef(made):
                self.sites.values.append((x.ty, NFunc(made)))
            case BoundMethod(_, m):
                self.sites.values.append((x.ty, NVirtual(m)))
            case Call(CCtor(c), xs):
                if self.is_exception(generic_of(c)):
                    self.hold(xs)
            case Call(CBuiltin(Builtin(cpp="snakehead::set_exception_args")), [_, *xs]):
                self.hold(xs)
            case Call(CBuiltin(Builtin(cpp=cpp)), xs) if cpp.startswith("snakehead::exception_with<") or cpp == "snakehead::system_exit":
                self.hold(xs)
            case _:
                pass
        for y in children(x):
            self.collect_expr(y)

    # -- the fixed point --

    def find_recursive(self, roots: list[Node]) -> None:
        calls = Graph(roots, lambda i, n: self.callees(n))
        inits = [isinstance(n, NFunc) and n.func.index in self.inits for n in calls.nodes]
        cycle = on_cycle([[j for j in targets if not inits[j]] for targets in calls.succ])
        for i in range(calls.roots):
            if cycle[i]:
                self.recursive[key_text(calls.nodes[i])] = True
        for key, n in self.generated_nodes.items():
            if any(cycle[i] for i in calls.find(NSet(n))):
                self.recursive[key] = True

    def value_sets(self) -> list[tuple[Ty, list[Cls]]]:
        """What the function values of each type raise, the latest type first."""
        out: list[tuple[Ty, list[Cls]]] = []
        for t, target in reversed(self.sites.values):
            match target:
                case NFunc(f):
                    rs = f.raises
                case NVirtual(m):
                    rs = self.meth_raises(m)
                case _:
                    rs = []
            if len(rs) == 0:
                continue
            for u, old in out:
                if t == u:
                    rs = union(old, rs)
            kept = [(u, old) for u, old in out if t != u]
            out = [(t, rs)]
            out.extend(kept)
        return out

    def run(self) -> None:
        roots: list[Node] = []
        for f in self.funcs:
            roots.append(NFunc(f))
        for m in self.meths:
            roots.append(NMeth(m))
        bodies = [f.body for f in self.funcs] + [m.body for m in self.meths]
        for b in bodies:
            self.collect(b)
        self.note_held_texts()
        self.protocol_bindings()
        self.find_recursive(roots)
        counted = [self.counts_func(f) for f in self.funcs] + [self.counts_meth(m) for m in self.meths]
        reads: list[list[Node]] = []
        shared: list[int] = []
        for i, b in enumerate(bodies):
            if counted[i]:
                self.mark_polling(b)
            out: list[Node] = []
            if self.reads_of(b, out):
                shared.append(i)
            reads.append(out)
        FixedPoint(self, dispatch(roots, reads), shared, counted).run()


class FixedPoint:
    """The raise sets and fail flags, the program's generators' raise set and the function values'."""

    def __init__(self, effects: Effects, graph: Graph, shared: list[int], counted: list[bool]) -> None:
        self.effects = effects
        self.graph = graph
        self.shared = shared
        self.counted = counted
        self.readers = Readers(graph)
        self.work = Worklist(graph.roots)
        self.stale = True
        # the nodes the shared sets are made of
        self.feeds = [False] * len(graph.nodes)

    def run(self) -> None:
        e = self.effects
        makers: list[Node] = []
        for f in e.funcs:
            if f.generator:
                makers.append(NFunc(f))
        for f in e.sites.job_fns:
            makers.append(NFunc(f))
        for _, n in e.sites.values:
            makers.append(n)
            match n:
                case NVirtual(m):
                    self.add_overrides(m, makers)
                case _:
                    pass
        for n in makers:
            for i in self.graph.find(n):
                self.feeds[i] = True
        self.work.run(self.start, self.evaluate)

    def add_overrides(self, m: Meth, out: list[Node]) -> None:
        out.append(NMeth(m))
        for o in m.overrides:
            self.add_overrides(o, out)

    def start(self) -> None:
        """A round's start: the shared sets again, if what they are made of changed."""
        if not self.stale:
            return
        self.stale = False
        e = self.effects
        resumed: list[Cls] = []
        for f in e.funcs:
            if f.generator:
                resumed = union(resumed, f.raises)
        for t in reversed(e.sites.iterator_fns):
            resumed = union(resumed, e.value_raises(t))
        changed = len(resumed) != len(e.generator_raises)
        if changed:
            e.generator_raises = resumed
        jobs: list[Cls] = []
        for f in reversed(e.sites.job_fns):
            jobs = union(jobs, f.raises)
        if len(jobs) != len(e.job_raises):
            e.job_raises = jobs
            changed = True
        before = e.fn_raises
        e.fn_raises = e.value_sets()
        if not same_sets(before, e.fn_raises):
            # (the next round's generators' set reads the function values')
            self.stale = True
            self.work.again()
            changed = True
        if changed:
            for i in self.shared:
                self.work.dirty(i)

    def evaluate(self, i: int) -> None:
        e = self.effects
        counts = self.counted[i]
        match self.graph.nodes[i]:
            case NFunc(f):
                r = self.counted_raises(e.block_raises(f.body), counts, func_key(f))
                fails = e.block_fails(f.body) or counts
                if f.generator:
                    r = e.pep479(r)
                if len(r) != len(f.raises) or fails != f.fails:
                    f.raises = r
                    f.fails = fails
                    self.changed(i)
            case NMeth(m):
                r = self.counted_raises(e.block_raises(m.body), counts, meth_key(m))
                fails = e.block_fails(m.body) or counts
                if len(r) != len(m.raises) or fails != m.fails:
                    m.raises = r
                    m.fails = fails
                    self.changed(i)
            case _:
                pass

    def counted_raises(self, r: list[Cls], counts: bool, key: str) -> list[Cls]:
        """r, with what counting the depth and polling at the entry raise."""
        if not counts:
            return r
        r = union(r, self.effects.err("RecursionError"))
        return union(r, self.effects.err("KeyboardInterrupt")) if key in self.effects.recursive else r

    def changed(self, i: int) -> None:
        for j in self.readers.of(i):
            self.work.dirty(j)
        if self.feeds[i]:
            self.stale = True
            self.work.again()


def same_sets(a: list[tuple[Ty, list[Cls]]], b: list[tuple[Ty, list[Cls]]]) -> bool:
    if len(a) != len(b):
        return False
    for (t, rs), (u, ss) in zip(a, b):
        if t != u or len(rs) != len(ss) or not all(c is d for c, d in zip(rs, ss)):
            return False
    return True


def key_text(n: Node) -> str:
    match n:
        case NFunc(f):
            return func_key(f)
        case NMeth(m):
            return meth_key(m)
        case _:
            return ""


def generated_name(name: str) -> str:
    return "__repr__" if name in ("__str__", "__format__") else name


def generated_by(c: Cls, name: str) -> Cls | None:
    """The class whose generated method an object of c has: c, or the nearest class above it that
    generates one, with none written on the way."""
    g = generic_of(c)
    if any(m.name == name for m in g.methods):
        return None
    if g.dataclass and (g.deq if name == "__eq__" else g.dhash if name == "__hash__" else g.drepr if name == "__repr__" else False):
        return g
    b = g.base
    if b is None or b.builtin or b.host:
        return None
    return generated_by(b, name)


def generated_key(c: Cls, name: str) -> str:
    maker = generated_by(c, name)
    g = generic_of(c) if maker is None else maker
    return f"g:{g.module}:{g.name}.{name}"


def fits_host(x: Expr) -> bool:
    """Whether the form alone of a host call's argument shows that its int fits 64 bits."""
    if not converts_int(x.ty):
        return True
    match x.e:
        case IntLit(n):
            return -(2**63) <= n < 2**63
        case Call(CBuiltin(Builtin("len" | "ord")), _):
            return True
        case Local(v):
            return v.raw
        case ConstRef(k):
            return fits_host(k.value)
        case Neg(Expr(e=IntLit(n))):
            return -(2**63) < n < 2**63
        case Widen(Expr(ty=TFixed(name))):
            return name != "u64"
        case Test("to_union", y):
            return fits_host(y)
        case _:
            return False


def cannot_raise(c: Callee, xs: list[Expr]) -> bool:
    """str.expandtabs(n) of a constant n within a C int; a host's method claimed @noraise given ints that fit."""
    match c:
        case (CMethod(m) | CSuper(m)) if m.converts:
            return len(m.raises) == 0 and all([fits_host(x) for x in xs[1:]])
        case CCtor(k):
            made = ctor_meth(k)
            return made is not None and made.converts and len(made.raises) == 0 and all([fits_host(x) for x in xs])
        case CBuiltin(Builtin(form="method", cpp="expandtabs")) if len(xs) == 2:
            v = const_value(xs[1])
            return v is not None and -(2**31) <= v < 2**31
        case _:
            return False
