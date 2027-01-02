# SPDX-License-Identifier: MIT
"""Which exceptions each function and method may raise, by class, and whether a call of it may fail:
the first pass of compiler/ocaml/src/semantic/effects.ml (Effects.raises_and_fails), a fixed point over the
call graph, with the recursion test and the loops that poll for an interrupt it needs.

What may allocate is in allocations.py, the claims @noalloc and @noraise in claims.py."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import replace

from hir.callgraph import (
    Graph,
    NFunc,
    NMeth,
    Node,
    NSet,
    NVirtual,
    Readers,
    Worklist,
    dispatch,
    func_id,
    func_key,
    meth_id,
    meth_key,
    on_cycle,
)
from hir.folding import Folding, Ints, masked_shift
from hir.hidden import is_made
from hir.hir import (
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
    Handler,
    If,
    Index,
    IntLit,
    Items,
    Leaf,
    ListLit,
    Local,
    Meth,
    NarrowedAs,
    Neg,
    NotNone,
    Operator,
    Param,
    Program,
    Raise,
    SetIndex,
    Stmt,
    StrLit,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TList,
    TLiteral,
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
    ctor_meth,
    exists_expr,
    find_method,
    generic_of,
    is_default_text,
    is_exception_class,
    ordered_classes,
    own_exprs,
    stmt_blocks,
    stmt_exprs,
    str_method,
    sub_blocks,
    subclass,
)
from hir.type_ops import Types
from semantic.defassign import unbound_reads
from semantic.leaves import Leaves
from semantic.lending import Lending
from semantic.range_walk import Analysis
from semantic.ranges import WORD, Range, Ranges
from semantic.texts import Texts, holds_any, is_log_call
from semantic.unset import ProtocolReads, bit_owner

# the text of an exception, by its args
EXCEPTION_TEXTS = [
    "snakehead::exception_str", "snakehead::exception_repr", "snakehead::exception_str_or_none", "snakehead::exception_repr_or_none",
]

# a dict's views and clear() run no method of its keys
NO_KEY_RUN = ["keys", "values", "items", "keys_view", "values_view", "items_view", "clear", "snakehead::same_object", "snakehead::dyn::own_list"]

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
    ("UnboundLocalError", "NameError"),
    ("RuntimeError", "Exception"),
    ("NotImplementedError", "RuntimeError"),
    ("RecursionError", "RuntimeError"),
    ("TypeError", "Exception"),
    ("ValueError", "Exception"),
    ("UnicodeError", "ValueError"),
    ("UnicodeDecodeError", "UnicodeError"),
    ("UnicodeEncodeError", "UnicodeError"),
]

# (a list's methods of these names too, as in the compiler)
RESIZES = frozenset(["append", "extend", "insert", "pop", "remove", "clear", "erase", "erase_slice", "set_slice"])
VALUE_ERROR = frozenset(
    [
        "snakehead::parse_int", "snakehead::parse_float", "snakehead::chr", "snakehead::pow_mod", "snakehead::str_maketrans",
        "snakehead::str_translate", "snakehead::bytes_maketrans", "translate", "index", "py_index", "snakehead::py_index", "snakehead::py_remove", "split", "slice",
        "set_slice", "erase_slice", "append", "insert", "snakehead::list_min", "snakehead::list_max", "snakehead::list_min_by",
        "snakehead::list_max_by", "snakehead::min_by", "snakehead::max_by", "rsplit", "partition", "rpartition", "rindex",
        "snakehead::sorted_by", "sort_by", "snakehead::sorted_less", "sort_less", "snakehead::list_min_less",
        "snakehead::list_max_less",
    ]
)  # fmt: skip

# (the methods that take a place, a width or a count second)
WORD_SECOND = frozenset(["insert", "pop", "zfill", "center", "ljust", "rjust", "split_whitespace"])

TEXT_DUNDERS = ["__str__", "__repr__", "__format__"]
KEY_DUNDERS = ["__eq__", "__hash__"]

SHORT_RANGE_STEPS = 4096
FOLDING = Folding(Ints())  # with the int of the program that Effects is made for

RESUMED_BY_CALL = 0
RESUMED_BY_LOOP = 1
HOST_REENTRY = 2
FIRST_VALUE = 3


def cmp_dunders(op: str) -> list[str]:
    return ["__eq__", "__ne__"] if op == "ne" else ["__eq__"]


def compare_dunders(op: str, a: Expr) -> list[str]:
    """An order of two values of a type parameter runs the methods of the classes given for it, the left one's or the
    right one's mirrored (__lt__ among them tells classes_for the classes)."""
    if isinstance(a.ty, TVar):
        if op in ("lt", "gt"):
            return ["__lt__", "__gt__"]
        if op in ("le", "ge"):
            return ["__lt__", "__le__", "__ge__"]
    return cmp_dunders(op)


def chain_dunders(ops: list[str]) -> list[str]:
    return ["__eq__", "__ne__"] if "ne" in ops else ["__eq__"]


def is_ordinary(c: Cls) -> bool:
    """Whether c is Exception or a class below it: what `except Exception` catches."""
    k: Cls | None = c
    while k is not None:
        if k.builtin and k.name == "Exception":
            return True
        k = k.base
    return False


def union(a: list[Cls], b: list[Cls]) -> list[Cls]:
    """a and what b adds: a itself where that is nothing, so a set of classes is never changed in place."""
    out = a
    copied = False
    for c in b:
        if not any(c is d for d in out):
            if not copied:
                out = a[:]
                copied = True
            out.append(c)
    return out


# -- constants --------------------------------------------------------------------------------


def not_negative(n: Expr | None) -> bool:
    if n is None:
        return False
    v = FOLDING.const_value(n)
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
        case Neg() | Arith() if FOLDING.folds(x):   # 2**64, which is 0 where an int has 64 bits
            v = FOLDING.const_big(x) if FOLDING.ints.big else FOLDING.const_value(x)
            return v is not None and v != 0
        case Neg(y) | ToFloat(y) | Widen(y):
            return nonzero(y)
        case _:
            return False


# -- types ------------------------------------------------------------------------------------


def repeated_ty(t: Ty) -> bool:
    return isinstance(t, (TStr, TBytes, TByteArray, TArray, TList))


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
        count = FOLDING.const_value(n)
        if length is not None and length <= 0x10000 and count is not None and count <= 0x100000:
            return True
    return False


def int_bits(x: Expr) -> int | None:
    """At most how many bits an int expression's value has, where its form alone says so."""
    match x.e:
        case IntLit(n):
            return 64 if FOLDING.ints.fits(n) else None
        case Leaf("bool") | Widen() | Call(CBuiltin(Builtin("len" | "ord")), _):
            return 64
        case ConstRef(k):
            return int_bits(k.value)
        case Local(v):
            return 64 if v.raw else None
        case Call(CBuiltin(Builtin("runtime", cpp="snakehead::Int")), [Expr(ty=TBool())]):
            return 1
        case Neg(y):
            return int_bits(y)
        case Arith("bitand", a, b) if masks(a) or masks(b):
            return 64
        case Arith("mod", _, b):
            return int_bits(b)
        case Arith("floordiv", a, _):
            m = int_bits(a)
            return None if m is None else m + 1
        case Arith("add" | "sub" | "bitand" | "mult" as op, a, b):
            left = int_bits(a)
            right = int_bits(b)
            if left is None or right is None:
                return None
            return left + right if op == "mult" else max(left, right) + 1
        case _:
            return None


def is_int_result(t: Ty) -> bool:
    match t:
        case TInt() | TLiteral(TInt(), _):
            return True
        case _:
            return False


def takes_key(xs: list[Expr]) -> bool:
    """whether the first of a method's arguments, its receiver, is a dict or a set"""
    if len(xs) == 0:
        return False
    ty = xs[0].ty
    return isinstance(ty, (TDict, TSet))


def word_arguments(b: Builtin, xs: list[Expr]) -> list[Expr]:
    """The arguments of a built-in that it takes as a machine integer (a place, a width, a count): an int past 64 bits is
    CPython's OverflowError. (A dict's pop() and a set's add() take a key, an int of any size.)"""
    at: list[int] = []
    if b.form == "method":
        if b.cpp in WORD_SECOND:
            at = [] if (b.cpp == "insert" or b.cpp == "pop") and takes_key(xs) else [1]
        elif b.cpp == "split" or b.cpp == "rsplit":
            at = [2]
        elif b.cpp == "replace":
            at = [3]
    elif b.form == "function":
        if b.cpp.endswith("::of_count"):
            at = [0]
        elif b.cpp == "snakehead::percent_spec":
            at = [3, 5]
    return [xs[i] for i in at if i < len(xs) and is_int_result(xs[i].ty)]


def has_surrogate(text: bytes) -> bool:
    return any(c == 0xED and i + 1 < len(text) and text[i + 1] >= 0xA0 for i, c in enumerate(text))


def plain(t: Ty) -> bool:
    return isinstance(t, (TInt, TFloat, TBool, TFixed))


def encodes(x: Expr) -> bool:
    """Whether what print() writes of x holds no lone surrogate for certain, which stdout does not take."""
    match x.e, x.ty:
        case StrLit(_, data, False), _:
            return not has_surrogate(data)
        case Format(_, parts), _:
            return all(
                not has_surrogate(q.text) if q.value is None else q.digits >= 0 or encodes(q.value) for q in parts
            )
        case Call(CBuiltin(Builtin("str" | "repr")), [y]), _:
            return encodes(y)
        case _, (TInt() | TFloat() | TBool() | TNone() | TFixed() | TBytes() | TByteArray() | TEnum()):
            return True
        case _, (TList(t) | TTupleOf(t)):
            return plain(t)
        case _, TSet(t):
            return isinstance(t, TInt)
        case _, TDict(k, v):
            return isinstance(k, TInt) and isinstance(v, (TInt, TFloat, TBool))
        case _, TTuple(ts):
            return all(plain(t) or isinstance(t, TNone) for t in ts)
        case _:
            return False


def masks(x: Expr) -> bool:
    v = FOLDING.const_value(x)
    return v is not None and v >= 0


def iterates_dict(x: Expr) -> bool:
    match x.ty, x.e:
        case (TDict() | TDictView()), _:
            return True
        case _, Call(CBuiltin(Builtin("dict_view")), [Expr(ty=TDict())]):
            return True
        case _:
            return False


def holds_code(t: Ty) -> bool:
    """Whether a value of type t holds, or may be, a generator or a function."""
    match t:
        case TGen() | TIter() | TFunc() | TAny() | TVar():
            return True
        case TList(x) | TTupleOf(x) | TOptional(x) | TSet(x) | TFrozenSet(x):
            return holds_code(x)
        case TDict(k, v) | TDictView(_, k, v):
            return holds_code(k) or holds_code(v)
        case TTuple(xs) | TUnion(xs):
            return any(holds_code(x) for x in xs)
        case _:
            return False


def special_method(m: Meth) -> bool:
    """One that the runtime may call, which the program wrote."""
    return m.name.startswith("__") and m.name != "__init__" and not is_default_text(m)


def special_below(c: Cls) -> bool:
    return any(special_method(m) for m in c.methods) or any(special_below(s) for s in c.subclasses)


def special_above(c: Cls) -> bool:
    return any(special_method(m) for m in c.methods) or (c.base is not None and special_above(generic_of(c.base)))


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
    a = FOLDING.const_value(start)
    z = FOLDING.const_value(stop)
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


def below(c: Cls) -> Cls:
    """A class of its own below c, by which a claim tells it from others of c."""
    return Cls(c.index, c.name, c.module, builtin=True, base=c)


class Effects:
    def __init__(self, p: Program) -> None:
        self.program = p
        self.dynamic = any(m.dynamic for m in p.modules)
        self.unbound = unbound_reads(p)  # dynamic code's reads that may come before an assignment
        FOLDING.ints = Ints(p.int_bits, p.int_big)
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
        # two errors of texts, each a class of its own below CPython's, by which a claim tells them from others of that
        # class: what print() raises for a str that stdout does not take, a lone surrogate, and the ValueError of an int
        # past 4300 digits, for which claims.py's Texts looks
        self.unwritten = below(self.builtin["UnicodeEncodeError"])
        self.too_long = below(self.builtin["ValueError"])
        self.unordered = below(self.builtin["TypeError"])  # a set among the values of a log call
        self.funcs: list[Func] = []
        for m in p.modules:
            self.funcs.extend(m.funcs)
        for m in p.modules:
            self.funcs.extend(m.closures)
        for m in p.modules:
            self.funcs.extend(m.method_closures)
        self.meths = [me for m in p.modules for c in m.classes for me in c.methods]
        # the C++ names of the methods that give a host container's items: an index is tested against the length
        self.items = {m.cpp for m in p.methods if m.host and m.name == "__getitem__" and not m.cpp.endswith("::__getitem__")}
        self.inits: dict[int, bool] = {}
        self.library: dict[str, bool] = {}
        for m in p.modules:
            self.library[m.name] = "stdlib/" in m.path
            if m.init is not None:
                self.inits[m.init.index] = True
        # a program with threads (Syntax.Threads; not threads = "racy", which the document does not tell)
        self.threads = "threading" in self.library
        self.generated_nodes: dict[str, int] = {}
        self.generated_of: list[tuple[Cls, str]] = []
        self.leaves = Leaves(p, self.funcs, self.meths).keys
        self.lending = Lending(p, self.funcs, self.meths).ids
        self.given_out = True  # calls_of finds what a function value given to a function runs where it is given (lent)
        self.recursive: dict[str, bool] = {}
        self.script_recursive: dict[str, bool] = {}  # not only by what a host may call back
        self.polling: dict[int, bool] = {}
        self.checked_reads: dict[int, bool] = {}  # has_checked_read's, by the expression's id()
        self.module = ""  # of the function whose raise set is looked at
        self.in_generator = False
        self.by_form = False  # once find() is done: float_overflows as the passes after this one and the lowering ask
        # While the raise sets are found the OverflowError of an int given to a host's method claimed @noraise is a class
        # of its own below OverflowError, by which the check of a claim knows it (Claims.body); settle() ends that.
        overflow = self.builtin["OverflowError"]
        self.converted: Cls = replace(overflow, base=overflow)
        self.converting = False
        self.unlogged = False  # calls_of leaves out what a log call runs: what a __repr__ raises there stays in the record
        self.looked = ""
        self.params: list[Param] = []
        self.body: list[Stmt] = []
        self.analysed: dict[str, Analysis] = {}
        self.protocols = ProtocolReads(p)  # (Unset, a pass before this one)
        self.generator_raises: list[Cls] = []
        self.job_raises: list[Cls] = []
        self.fn_raises: list[tuple[Ty, list[Cls]]] = []
        self.sites = Sites()
        self.texts = Texts(p)
        self.types = Types(p)
        self.value_types: list[Ty] = []

    def written(self, rs: list[Cls]) -> list[Cls]:
        """A raise set without the texts' own classes."""
        out = rs
        for mark in [self.unwritten, self.too_long, self.unordered]:
            own = mark.base
            if own is None:
                continue
            if any(c is own for c in out):
                out = [c for c in out if c is not mark]
            else:
                out = [own if c is mark else c for c in out]
        return out

    def err(self, *names: str) -> list[Cls]:
        return [self.builtin[n] for n in names]

    def cls(self, t: TClass) -> Cls:
        return self.program.classes[t.cls]

    # -- what the runtime calls on objects --

    def classes_in(self, t: Ty) -> list[Cls]:
        return self.texts.classes_in(t)

    def classes_for(self, names: list[str], t: Ty) -> list[Cls]:
        """The classes whose methods `names` an operation on a value of type t may run: of a type parameter's order,
        those that Ordered admits."""
        if isinstance(t, TVar) and "__lt__" in names:
            return [generic_of(c) for c in ordered_classes(self.program)]
        return self.classes_in(t)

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
            if name == "__repr__":
                out.extend([NFunc(g) for g in self.texts.enum_texts(f.ty, True)])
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
        if f.host or (is_made(f.name) and f.index not in self.inits):
            return False
        return (not self.is_library(f.module) or func_key(f) in self.recursive) and func_key(f) not in self.leaves

    def counts_meth(self, m: Meth) -> bool:
        return not m.host and (not self.is_library(m.cls.module) or meth_key(m) in self.recursive) and meth_key(m) not in self.leaves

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

    def resumption_errors(self) -> list[Cls]:
        """What the runtime raises for a resumption of any generator (Effects.resumption_errors)."""
        return self.err("ValueError", "RuntimeError") if self.threads else self.err("ValueError")

    def optional_global(self, x: Expr) -> bool:
        """An optional module variable read as not None, which another thread may have changed."""
        match x.e:
            case Local(Var(ty=TOptional(), is_global=True)) if self.threads:
                return not isinstance(x.ty, (TOptional, TNone))
            case _:
                return False

    def resumed_raises(self, g: Expr) -> list[Cls]:
        match g.e:
            case Call(CFunc(f) | CGeneric(f, _), _) if f.generator:
                return f.raises
            case _:
                return union(self.generator_raises, self.resumption_errors())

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
        # (one that dynamic code gave may be any callable, and what it gives back has to be of the type)
        out: list[Cls] = self.err("BaseException") if self.dynamic else []
        for u, rs in self.fn_raises:
            if self.ty_match(t, u):
                out = union(out, rs)
        return out

    def runtime_raises(self, b: Builtin) -> list[Cls]:
        """The classes the runtime's own functions raise, by their C++ name."""
        name = b.cpp
        if self.program.ffi and name in RESIZES:
            return self.err("BufferError") + self.function_raises(b, name)
        return self.function_raises(b, name)

    def function_raises(self, b: Builtin, name: str) -> list[Cls]:
        if name in VALUE_ERROR:
            return self.err("ValueError")
        match name:
            case "snakehead::time::sleep" | "snakehead::to_int" | "snakehead::round_float" | "snakehead::floor_bits" | "snakehead::ceil_bits" | "snakehead::trunc_bits" | "snakehead::round_bits":
                return self.err("ValueError", "OverflowError")
            case "ljust" | "rjust" | "center" | "snakehead::ord" | "snakehead::overload_not_none" | "snakehead::exception_code" | "snakehead::dyn::own_list":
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
            case "snakehead::len_result":  # a negative __len__, one past 64 bits
                return self.err("ValueError", "OverflowError")
            case "snakehead::delitem_u64" | "popitem" | "snakehead::key_check" | "snakehead::del_key" | "snakehead::literal_item":
                return self.err("KeyError")
            case "snakehead::free_var":
                return self.err("NameError")
            case "pop" | "erase":
                return self.err("IndexError", "KeyError")
            case "remove":
                return self.err("ValueError", "KeyError")
            case "clear" | "snakehead::list_fsum" | "snakehead::sorted" | "sort" | "snakehead::py_contains" | "snakehead::py_count":
                return []
            case "snakehead::threading::lock_acquire" | "snakehead::threading::thread_join" | "snakehead::collect_for" | "snakehead::heap::collect" | "snakehead::heap::freeze":
                return self.err("KeyboardInterrupt")
            case "snakehead::threading::lock_release" | "snakehead::threading::thread_start":
                return self.err("RuntimeError")
            case "snakehead::sys::setrecursionlimit":
                return self.err("ValueError", "OverflowError", "RecursionError")
            case "snakehead::int_to_bytes":
                return self.err("ValueError", "OverflowError", "MemoryError")
            case "snakehead::int_from_bytes":
                return self.err("ValueError")
            case "decode_named":
                return self.err("UnicodeDecodeError", "UnicodeEncodeError", "LookupError", "ValueError")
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
        if name.startswith("snakehead::ffi::dlopen"):
            return self.err("OSError", "TypeError", "UnicodeEncodeError", "MemoryError")
        if name == "snakehead::ffi::dlclose":
            return self.err("Exception")
        if name.startswith("snakehead::ffi::library_function"):
            return self.err("Exception", "MemoryError")
        if name.startswith("snakehead::ffi::"):
            return self.err("IndexError", "RuntimeError", "OverflowError", "TypeError", "ValueError", "MemoryError")
        if name.startswith("snakehead::array_"):
            found = self.err("IndexError", "OverflowError", "ValueError", "TypeError", "MemoryError")
            return found + self.err("BufferError") if self.program.ffi else found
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
            case Builtin("enum_of" | "executor_new" | "parse_int" | "parse_int_base" | "parse_float" | "chr" | "pow_mod"):
                return self.err("ValueError")
            case Builtin("enum_named"):
                return self.err("KeyError")
            case Builtin("store_fixed") | Builtin("round_digits", _, TFloat()):
                return self.err("OverflowError")
            case Builtin("generator_op" | "job_op" | "hash" | "frozenset"):  # (what the __hash__ of a class given for a T raises: runtime_calls_raise)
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
                return self.err("IndexError", "KeyError")
            case Builtin("any_get"):
                return self.err("TypeError", "AttributeError")
            case Builtin("dynamic", "builtin:unbound"):
                return []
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
        return union(own, self.dynamic_raises()) if isinstance(m.result, TAny) else own

    def own_raises(self, m: Meth) -> list[Cls]:
        """What m itself raises: a host's method what the host reports, unless its stub claims @noraise."""
        if m.host and not m.noraise:
            return union(m.raises, self.host_raised())
        if not self.claimed_overflow(m):
            return m.raises
        return union(m.raises, [self.converted] if self.converting else self.err("OverflowError"))

    def claimed_overflow(self, m: Meth) -> bool:
        """Whether a call of m, a host's claimed @noraise, converts an int, which may be past 64 bits."""
        if not m.host or not m.noraise or m.is_virtual or m.cpp in self.items:
            return False
        return any(converts_int(p.ty) for p in m.params)

    def cannot_raise(self, c: Callee, xs: list[Expr]) -> bool:
        """A call whose arguments show that what the callee may raise it does not."""
        match c:
            case CMethod(m) | CSuper(m) if m.host:
                return self.claimed_overflow(m) and len(m.raises) == 0 and all(fits_host(x, not_known) for x in xs[1:])
            case CCtor(k):
                made = ctor_meth(k)
                if made is None or not made.host:
                    return False
                return self.claimed_overflow(made) and len(made.raises) == 0 and all(fits_host(x, not_known) for x in xs)
            case _:
                return cannot_raise(c, xs)

    def meth_raises(self, m: Meth) -> list[Cls]:
        """What a virtual call of m raises."""
        own = self.own_raises(m)
        for o in m.overrides:
            own = union(own, self.meth_raises(o))
        if is_default_text(m):
            own = union(own, self.generated_text_raises(m.cls))
            for g in self.texts.enum_texts(TClass(m.cls.index), True):
                own = union(own, self.callee_raises(CFunc(g)))
            for held in self.generated_text_runs(m.cls):
                if held is not m:
                    own = union(own, self.meth_raises(held))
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
                return union(self.generator_raises, union(self.err("StopIteration", "TypeError"), self.resumption_errors()))
            case CBuiltin(Builtin("generator_op", "next" | "throw")):
                return union(self.generator_raises, union(self.err("StopIteration"), self.resumption_errors()))
            case CBuiltin(Builtin("generator_op", "close")):
                return union(self.generator_raises, self.err("RuntimeError", "ValueError"))
            case CBuiltin(Builtin("generator_op")):
                return union(self.generator_raises, self.resumption_errors())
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

    # -- expressions --

    def checked(self, x: Expr) -> str:
        """The name of the field x reads through a check (it may not be set yet), or ""."""
        match x.e:
            case Field(o, f):
                return f.name if self.protocols.reads_unset(o.ty, f.name) else ""
            case _:
                return ""

    def checked_field(self, o: Expr, f: FieldRec) -> bool:
        return self.protocols.reads_unset(o.ty, f.name)

    def arith_raises(self, op: str, t: Ty, b: Expr | None, overflows: bool = True) -> list[Cls]:
        """What the arithmetic op on operands of type t raises of itself; b: the right operand;
        overflows: whether the quotient of two ints may be past a float's range."""
        match op, t:
            case "mult", (TStr() | TBytes()):
                return self.err("MemoryError", "OverflowError")
            case "mult", (TByteArray() | TArray()) if self.program.ffi:
                return self.err("MemoryError", "BufferError")
            case "add", TArray():
                return self.err("TypeError", "BufferError") if self.program.ffi else self.err("TypeError")
            case "add", TByteArray() if self.program.ffi:
                return self.err("BufferError")
            case "mult", (TByteArray() | TArray() | TList()):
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

    def look(self, id: str, module: str, generator: bool, params: list[Param], body: list[Stmt]) -> None:
        """The function whose raise set is looked at."""
        self.looked = id
        self.module = module
        self.in_generator = generator
        self.params = params
        self.body = body

    def ranges(self) -> Analysis:
        """The ranges of its ints, found once."""
        known = self.analysed.get(self.looked)
        if known is not None:
            return known
        made = Analysis(Ranges(FOLDING.ints), self.program.enums, lambda line, col: "", [q.var for q in self.params], self.body)
        self.analysed[self.looked] = made
        return made

    def float_overflows(self, x: Expr) -> bool:
        """float(n) and n / m of an int that may be past a float's range. The raise sets are found with the ranges of the
        function's ints; what is asked later, by the int's form alone."""
        n = int_bits(x)
        if not FOLDING.ints.big:
            return False
        if not isinstance(x.ty, (TInt, TVar)) or (n is not None and n <= 1000):
            return False
        return x.ty != TInt() or not self.in_ranges(x)

    def in_ranges(self, x: Expr) -> bool:
        """Whether the ranges of the function being looked at bound an int on both sides."""
        if self.by_form:
            return False
        found = self.ranges().walk.exprs.get(id(x))
        return found is not None and found.info.range.full()

    # -- ints past the machine's, and texts of ints past 4300 digits --

    def int_in_text(self, t: Ty, printed: bool = True, seen: list[Cls] | None = None) -> bool:
        """Whether the text of a value of type t may hold an int past 4300 digits, whose text is CPython's ValueError.
        `printed`: the value itself, where its __str__ goes first."""
        met: list[Cls] = [] if seen is None else seen
        match t:
            case TInt() | TVar():
                return True
            case TList(u) | TTupleOf(u) | TOptional(u) | TSet(u) | TFrozenSet(u):
                return self.int_in_text(u, False, met)
            case TDict(k, v) | TDictView(_, k, v):
                return self.int_in_text(k, False, met) or self.int_in_text(v, False, met)
            case TTuple(ts) | TUnion(ts):
                return any(self.int_in_text(u, False, met) for u in ts)
            case TClass() as named:
                c = self.cls(named)
                if any(generic_of(c) is d for d in met):
                    return False
                met.append(generic_of(c))
                g = generated_by(c, "__repr__")
                own = find_method(c, "__str__")
                if g is not None and not (printed and own is not None and not is_default_text(own)):
                    for f in g.dfields:
                        if f.in_repr and self.int_in_text(self.types.member_type(c, f.ty), False, met):
                            return True
                return any(self.int_in_text(TClass(k.index), printed, met) for k in generic_of(c).subclasses)
            case _:
                return False

    def exception_in_text(self, t: Ty, printed: bool = True, seen: list[Cls] | None = None) -> bool:
        """Whether it may show an exception, whose args may hold such an int, or one another too deep (RecursionError)."""
        met: list[Cls] = [] if seen is None else seen
        match t:
            case TList(u) | TTupleOf(u) | TOptional(u) | TSet(u) | TFrozenSet(u):
                return self.exception_in_text(u, False, met)
            case TDict(k, v) | TDictView(_, k, v):
                return self.exception_in_text(k, False, met) or self.exception_in_text(v, False, met)
            case TTuple(ts) | TUnion(ts):
                return any(self.exception_in_text(u, False, met) for u in ts)
            case TClass() as named:
                c = self.cls(named)
                if is_exception_class(c):
                    return True
                if any(generic_of(c) is d for d in met):
                    return False
                met.append(generic_of(c))
                g = generated_by(c, "__repr__")
                own = find_method(c, "__str__")
                if g is not None and not (printed and own is not None and not is_default_text(own)):
                    for f in g.dfields:
                        if f.in_repr and self.exception_in_text(self.types.member_type(c, f.ty), False, met):
                            return True
                return any(self.exception_in_text(TClass(k.index), printed, met) for k in generic_of(c).subclasses)
            case _:
                return False

    def args_text(self) -> list[Cls]:
        """What the text of an exception raises for its args."""
        return [self.too_long] + self.err("RecursionError")

    def int_range(self, x: Expr) -> Range | None:
        """The range of an int, where the function's are looked at."""
        if self.by_form or not is_int_result(x.ty):
            return None
        found = self.ranges().walk.exprs.get(id(x))
        return None if found is None else found.info.range

    def fits_word(self, x: Expr) -> bool:
        """Whether an int fits 64 bits for certain: by its form, or by the ranges of the function being looked at (the
        lowering, which asks without them, tests more, never less)."""
        match x.e:
            case Widen(Expr(ty=TFixed("u64"))):
                return False
            case _:
                return self.int_known_word(x)

    def short_text(self, x: Expr) -> bool:
        """Whether its text has fewer than 4300 digits, likewise."""
        n = int_bits(x)
        if FOLDING.const_value(x) is not None or (n is not None and n <= 14000):
            return True
        r = self.int_range(x)
        return r is not None and r.full()

    def long_text(self, x: Expr) -> bool:
        return self.int_in_text(x.ty) and not (is_int_result(x.ty) and self.short_text(x))

    def argument_raises(self, x: Expr, b: Builtin, xs: list[Expr]) -> list[Cls]:
        """What a built-in raises for its arguments' values, its own table apart: the text of an int past 4300 digits, an
        int past the machine's."""
        shown = b.form == "function" and b.cpp in EXCEPTION_TEXTS
        if b.op in ("print", "str", "repr"):
            shown = shown or any(self.exception_in_text(y.ty) for y in xs)
        before = self.args_text() if shown else []
        out: list[Cls] = []
        text = b.op in ("print", "str", "repr") or (b.form == "function" and b.cpp == "snakehead::int_text")
        if text and any(self.long_text(y) for y in xs):
            out = [self.too_long]
        elif b.op == "print" and not b.flag and not all(encodes(y) for y in xs):
            out = [self.unwritten]
        elif is_log_call(b) and any(holds_any(y.ty) for y in (xs[1:] if b.cpp == "snakehead::log::emit_bound" else xs)):
            out = [self.unordered]  # (a Logger's own values, emit_bound's first, are converted ones)
        if b.form == "function" and b.cpp == "snakehead::format_int" and len(xs) > 0 and not self.fits_word(xs[0]):
            out = union(out, self.format_raises(xs[1:]))
        if any(not self.fits_word(y) for y in word_arguments(b, xs)):
            out = union(out, self.err("OverflowError"))
        return union(before, out)

    def format_raises(self, spec: list[Expr]) -> list[Cls]:
        """What the format of an int past 64 bits raises, by its type's letter: base 2, 8 or 16 has no limit."""
        if len(spec) > 0:
            match spec[0].e:
                case StrLit(n, data, False) if n > 0:
                    if data[n - 1] in b"bBoOxX":
                        return []
                    return self.err("OverflowError") if data[n - 1] in b"eEfFgG%c" else [self.too_long]
                case _:
                    pass
        return self.err("ValueError", "OverflowError")

    def unassigned(self, v: Var) -> list[Cls]:
        """A module variable its module's top may leave unassigned, whose flag each read tests."""
        if not (v.is_global and v.maybe_unbound):
            return []
        return self.err("NameError") if v.module == self.module else self.err("AttributeError")

    def range_may_cut(self, v: Var, start: Expr, stop: Expr) -> bool:
        """Whether a range() loop of a generator, whose counter is a machine integer, may end with an OverflowError, where
        its values pass 64 bits."""
        if not self.in_generator or not v.raw:
            return False
        return not (self.int_known_word(start) and self.int_known_word(stop))

    def int_known_word(self, x: Expr) -> bool:
        n = int_bits(x)
        if FOLDING.const_value(x) is not None or (n is not None and n <= 64):
            return True
        r = self.int_range(x)
        return r is not None and self.ranges().ranges.held(r) == WORD

    def op_raises(self, x: Expr) -> list[Cls]:
        """What an expression's own operation raises (not its operands')."""
        match x.e:
            case Arith(op, a, b):
                if FOLDING.folds(x):
                    return []
                shift = masked_shift(FOLDING, x, op, a, b)
                if shift is not None:
                    return [] if not_negative(shift.right) else self.err("ValueError")
                if op == "mult" and repeated_ty(x.ty):
                    return [] if small_repeat(a, b) else self.arith_raises(op, x.ty, b)
                return self.arith_raises(op, a.ty, b, op == "div" and self.float_overflows(a))
            case ToFloat(y):
                return self.err("OverflowError") if self.float_overflows(y) else []
            case Index(a, _):
                match a.ty:
                    case TDict():
                        return self.err("KeyError")
                    case TList() | TStr() | TTuple() | TTupleOf() | TBytes() | TByteArray() | TArray():
                        return self.err("IndexError")
                    case _:
                        return self.err("IndexError", "KeyError")
            case Local(v) if (v.id, x.line, x.col) in self.unbound:
                return self.err("NameError" if self.unbound[(v.id, x.line, x.col)] else "UnboundLocalError")
            case UnionCast(Expr(e=Call(CFunc() | CMethod() | CSuper(), _) | Operator())):
                return self.err("TypeError")
            case (UnionGet(y) | UnionCast(y)) if may_change(y):
                return self.err("TypeError")
            case Local(v):  # (None again: Lexpr's still_object)
                return union(self.err("TypeError") if self.optional_global(x) else [], self.unassigned(v))
            case NotNone(_, use):
                match use:
                    case "passed" | "raises":
                        return self.err("TypeError")
                    case "key":
                        return self.err("KeyError")
                    case _:
                        return self.err("AttributeError")
            case Field():
                return self.err("AttributeError") if self.checked(x) != "" else []
            case NarrowedAs():
                return self.err("TypeError", "AttributeError")
            case Call(CBuiltin(called), xs):
                return self.argument_raises(x, called, xs)
            case Format(_, parts):
                shown = [q.value for q in parts if q.value is not None and q.digits < 0]
                before = self.args_text() if any(self.exception_in_text(y.ty) for y in shown) else []
                return union(before, [self.too_long] if any(self.long_text(y) for y in shown) else [])
            case _:
                return []

    def arith_tested(self, x: Expr) -> bool:
        """An arithmetic operation that may raise, whose own result says whether it did: tested where it is."""
        match x.e:
            case Arith(op, a, b):
                if FOLDING.folds(x):
                    return False
                shift = masked_shift(FOLDING, x, op, a, b)
                if shift is not None:
                    return not not_negative(shift.right)
                tested = op in ("div", "floordiv", "mod", "pow", "lshift", "rshift")
                return tested and len(self.op_raises(x)) > 0
            case _:
                return False

    def op_tested(self, x: Expr) -> bool:
        """An operation whose failure the lowering tests before its value is read."""
        match x.e:
            case Arith():
                return self.arith_tested(x)
            case UnionCast(Expr(e=Call(CFunc(), _))) | NotNone() | NarrowedAs():
                return True
            case UnionGet(y) | UnionCast(y):
                return may_change(y)
            case Field(o, f):
                return self.checked_field(o, f)
            case Index(Expr(ty=TList() | TStr() | TTupleOf() | TBytes() | TByteArray() | TArray() | TDict()), _):
                return True
            case Local(v):
                return self.optional_global(x) or len(self.unassigned(v)) > 0
            case _:
                return False

    def loop_may_change(self, x: Expr, body: list[Stmt]) -> bool:
        """Whether a loop over x may find its dict changed: by its body, or by another thread."""
        return iterates_dict(x) and (self.threads or self.may_write_dict(body))

    def runs_code(self, t: Ty) -> bool:
        """Whether what the runtime does with a value of type t may run code of the program: a generator resumed, a function
        called, a method of an object's (its text, a comparison, a hash, its length)."""
        if holds_code(t) or len(self.texts.enum_texts(t)) > 0:
            return True
        return any(not c.builtin and (special_below(c) or special_above(c)) for c in self.classes_in(t))

    def writes_dict(self, x: Expr) -> bool:
        match x.e:
            case Call(CBuiltin(Builtin("dict_set" | "del_item")), _):
                return True
            case Call(CBuiltin(Builtin(writes_receiver=True)), [Expr(ty=TDict()), *_]):
                return True
            case Call(CFunc() | CGeneric() | CMethod() | CGenericMethod() | CSuper() | CCtor(), _) | Operator() | CallValue():
                return True
            case Call(CBuiltin(Builtin(cpp="snakehead::heap::collect" | "snakehead::heap::freeze")), _):
                return True  # (dropped generators' cleanups)
            case Call(CBuiltin(Builtin("len")), [Expr(ty=TList() | TDict() | TSet() | TTuple() | TTupleOf() | TFrozenSet())]):
                pass
            case Call(CBuiltin(), _) | Format() | Compare() | Chain() | Index() | Test("truth") | Arith():
                if any(self.runs_code(y.ty) for y in children(x)):
                    return True
            case _:
                pass
        return any(self.writes_dict(y) for y in children(x))

    def may_write_dict(self, body: list[Stmt]) -> bool:
        for s in body:
            if any(self.writes_dict(x) for x in stmt_exprs(s)) or any(self.may_write_dict(b) for b in sub_blocks(s)):
                return True
            match s.s:
                case With() | Yield() | YieldFrom() | Await() | ForIter():
                    return True  # (a yield lets the consumer run, and a loop over a generator its body)
                case Unpack() | AugLocal() | AugField() | AugIndex() | SetIndex():
                    if any(self.runs_code(x.ty) for x in stmt_exprs(s)):
                        return True
                case _:
                    pass
        return False

    def has_checked_read(self, x: Expr) -> bool:
        if id(x) not in self.checked_reads:
            match x.e:
                case Field(o, f) if self.checked_field(o, f):
                    found = True
                case Comp(b):
                    found = any(self.has_checked_read(y) for y in own_exprs(b))
                case _:
                    found = any(self.has_checked_read(y) for y in children(x))
            self.checked_reads[id(x)] = found
        return self.checked_reads[id(x)]

    def compare_raises(self, op: str, a: Expr) -> list[Cls]:
        """What a == b or a != b of objects that calls their methods raises of them."""
        match a.ty:
            case TClass() as t:
                g = self.cls(t)
                own = generated_by(g, "__eq__") is not None or find_method(g, "__eq__") is not None
                if own or (op == "ne" and find_method(g, "__ne__") is not None):
                    return self.dunders_raise(cmp_dunders(op), a)
                return []
            case TVar() if param_methods(self.program, op):
                return self.dunders_raise(compare_dunders(op, a), a)
            case _:
                return []

    def generated_reads_unset(self, c: Cls, name: str) -> bool:
        """Whether the method a dataclass generates, c's or a subclass's, reads a field that may be unset."""
        g = generated_by(c, name)
        if g is not None:
            for f in g.dfields:
                read = f.in_repr if name == "__repr__" else f.in_compare
                if read and bit_owner(c, f.name) is not None:
                    return True
        return any(self.generated_reads_unset(s, name) for s in generic_of(c).subclasses)

    def generated_text_raises(self, c: Cls) -> list[Cls]:
        """What the __repr__ a dataclass generates raises, c's or a subclass's, behind the default __str__ or
        __format__ of c: a field not set, the text of a long int, the depth of a recursive one."""
        t = TClass(c.index)
        out = self.err("AttributeError") if self.generated_reads_unset(c, "__repr__") else []
        for k in self.classes_in(t):
            if self.generates(k, "__repr__") and generated_key(k, "__repr__") in self.recursive:
                out = union(out, self.err("RecursionError"))
        if self.int_in_text(t):
            out = union(out, [self.too_long])
        return union(out, self.args_text()) if self.exception_in_text(t) else out

    def generated_text_runs(self, c: Cls) -> list[Meth]:
        """The __repr__ methods it runs of the objects that the fields it shows may hold."""
        found: list[Meth] = []
        self.shown_fields(c, [], found)
        return found

    def shown_fields(self, k: Cls, seen: list[Cls], found: list[Meth]) -> None:
        c = generic_of(k)
        if any(c is s for s in seen):
            return
        seen.append(c)
        g = generated_by(c, "__repr__")
        if g is not None:
            for f in g.dfields:
                if f.in_repr:
                    for held in self.classes_in(f.ty):
                        for m in self.runtime_dunder(held, "__repr__"):
                            if not any(m is o for o in found):
                                found.append(m)
                        self.shown_fields(held, seen, found)
        for s in c.subclasses:
            self.shown_fields(s, seen, found)

    def dunders_raise(self, names: list[str], x: Expr, by_repr: bool = False) -> list[Cls]:
        """What the methods the runtime calls on the objects x may hold raise."""
        return self.dunders_raise_of(names, x.ty, by_repr)

    def dunders_raise_of(self, names: list[str], t: Ty, by_repr: bool = False) -> list[Cls]:
        out: list[Cls] = []
        if "__repr__" in names:
            for f in self.texts.enum_texts(t, by_repr):
                out = union(out, self.callee_raises(CFunc(f)))
        for c in self.classes_for(names, t):
            for n in names:
                made = generated_name(n)
                if self.generated_reads_unset(c, made):
                    out = union(out, self.err("AttributeError"))
                if self.generates(c, made) and generated_key(c, made) in self.recursive:
                    out = union(out, self.err("RecursionError"))
                for m in self.runtime_dunder(c, n):
                    out = union(out, self.meth_raises(m))
        return out

    def runtime_calls_raise(self, x: Expr) -> list[Cls]:
        """What the runtime runs of the program's code inside the operation x itself raises."""
        out: list[Cls] = []
        texts = self.texts.of(x)
        if len(texts) > 0:
            for m in texts:
                out = union(out, self.meth_raises(m))
            return out
        match x.e:
            case Call(CBuiltin(Builtin("repr")), xs):
                for y in xs:
                    out = union(out, self.dunders_raise(TEXT_DUNDERS, y, True))
            case Call(CBuiltin(Builtin("print" | "str")), xs) | Format(xs):
                for y in xs:
                    out = union(out, self.dunders_raise(TEXT_DUNDERS, y))
            case Call(CBuiltin(Builtin(cpp=form)), _) if form in NO_KEY_RUN:
                pass
            case Call(CBuiltin(b), xs) if is_log_call(b):
                # what its texts raise stays in the record, but for what is no Exception (sys.exit()'s)
                for y in xs:
                    out = union(out, self.dunders_raise(TEXT_DUNDERS, y))
                for m in self.texts.logged(x):
                    out = union(out, self.meth_raises(m))
                return [c for c in out if not is_ordinary(c)]
            case Call(CBuiltin(), xs):
                for y in xs:
                    out = union(out, self.dunders_raise(KEY_DUNDERS, y))
                    if isinstance(y.ty, TFunc):
                        out = union(out, self.value_raises(y.ty))
            case Compare(op, a, _):
                return self.dunders_raise(compare_dunders(op, a), a)
            case Chain(xs, ops):
                for y in xs:
                    out = union(out, self.dunders_raise(chain_dunders(ops), y))
            case Index(Expr(ty=TDict()), k):
                return self.dunders_raise(KEY_DUNDERS, k)
            case Arith(_, Expr(ty=TSet() | TFrozenSet() | TDict()) as a, _):
                return self.dunders_raise(KEY_DUNDERS, a)
            case _:
                pass
        return out

    def result_tested(self, x: Expr) -> bool:
        """An operation tested after it, its value in a temporary: one that may leave an exception pending and has no form that
        says so in its result."""
        match x.e:
            case ToFloat(y):
                return self.float_overflows(y)
            case Arith():
                if FOLDING.folds(x) or self.arith_tested(x):
                    return False
                return len(self.op_raises(x)) > 0 or len(self.runtime_calls_raise(x)) > 0
            case Compare(op, a, _):
                return len(self.compare_raises(op, a)) == 0 and len(self.runtime_calls_raise(x)) > 0
            case Chain() | Format():
                return len(self.op_raises(x)) > 0 or len(self.runtime_calls_raise(x)) > 0
            case _:
                return False

    def call_raises(self, x: Expr) -> list[Cls]:
        """What a call leaves pending: what its callee raises, what its arguments' values do, and what the runtime runs of the
        program's code in it."""
        match x.e:
            case Call(CBuiltin(Builtin(writes_receiver=True)) as change, [r, *_]) if len(self.change_raises(r.ty)) > 0:
                return union(self.change_raises(r.ty), union(self.callee_raises(change), union(self.op_raises(x), self.runtime_calls_raise(x))))
            case Call(c, xs) if not self.cannot_raise(c, xs):
                return union(self.callee_raises(c), union(self.op_raises(x), self.runtime_calls_raise(x)))
            case _:
                return []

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
            case Call(CBuiltin(Builtin(writes_receiver=True)) as change, [r, *_] as xs) if len(self.change_raises(r.ty)) > 0:
                rest = union(self.exprs_raise(xs), union(self.change_raises(r.ty), self.callee_raises(change)))
            case Call(c, xs):
                rest = union(self.exprs_raise(xs), [] if self.cannot_raise(c, xs) else self.callee_raises(c))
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
            case Neg() | Arith() if FOLDING.folds(x):
                return False
            case Arith("mult", a, b) if repeated_ty(x.ty):
                return not small_repeat(a, b) or self.expr_fails(a) or self.expr_fails(b)
            case Arith(op, a, b):
                return (op == "div" and self.float_overflows(a)) or self.arith_fails(x, op, a, b)
            case ToFloat(y):
                return self.float_overflows(y) or self.expr_fails(y)
            case Call(c, xs):
                return (self.callee_fails(c) and not self.cannot_raise(c, xs)) or self.any_fails(xs)
            case Compare("eq" | "ne" as op, Expr(ty=TClass(k)) as a, b):
                g = self.program.classes[k]
                own = generated_by(g, "__eq__") is not None or find_method(g, "__eq__") is not None or (op == "ne" and find_method(g, "__ne__") is not None)
                return (own and len(self.dunders_raise(cmp_dunders(op), a)) > 0) or self.any_fails([a, b])
            case Compare(op, Expr(ty=TVar()) as a, _) if len(self.compare_raises(op, a)) > 0:
                return True
            case Compare("eq" | "ne", Expr(ty=TUnion() | TOptional()), _):
                return len(self.runtime_calls_raise(x)) > 0 or self.any_fails(children(x))
            case Index() | CallValue() | NotNone() | NarrowedAs():
                return True
            case UnionCast(Expr(e=Call(CFunc() | CMethod() | CSuper(), _) | Operator())):
                return True
            case (UnionGet(y) | UnionCast(y)) if may_change(y):
                return True
            case Local(v) if self.optional_global(x) or len(self.unassigned(v)) > 0:  # (None again: Lexpr's still_object)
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
        shift = masked_shift(FOLDING, x, op, a, b)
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

    def change_raises(self, t: Ty) -> list[Cls]:
        """A change of a list of Anys: a TypeError where typed code holds a copy of it."""
        match t:
            case TList(TAny() | TVar()) if self.dynamic:  # (a generic function's T may be Any)
                return self.err("TypeError")
            case _:
                return []

    def stmt_op_raises(self, s: Stmt) -> list[Cls]:
        """What a statement's own operation raises (not its expressions')."""
        changed: list[Cls] = []
        match s.s:
            case AugLocal(v):
                changed = self.change_raises(v.ty)
            case AugField(_, f):
                changed = self.change_raises(f.ty)
            case AugIndex(xs) | SetIndex(xs):
                changed = self.change_raises(xs.ty)
            case _:
                pass
        key = combined_key(s)
        if key is not None:
            changed = union(changed, self.dunders_raise_of(KEY_DUNDERS, key))
        return union(changed, self.own_raises_of(s))

    def own_raises_of(self, s: Stmt) -> list[Cls]:
        match s.s:
            case AugLocal(v, op, x):
                return union(self.unassigned(v), self.arith_raises(op, v.ty, x))
            case ForRange(v, start, stop) if self.range_may_cut(v, start, stop):
                return self.err("OverflowError")
            case AugField(o, f, op, x):
                unset = self.err("AttributeError") if self.checked_field(o, f) else []
                return union(unset, self.arith_raises(op, f.ty, x))
            case AugIndex(Expr(ty=TDict(_, vt)), k, op, x):
                return union(union(self.err("KeyError"), self.arith_raises(op, vt, x)), self.dunders_raise(KEY_DUNDERS, k))
            case AugIndex(Expr(ty=TList(t)), _, op, x):
                return union(self.err("IndexError"), self.arith_raises(op, t, x))
            case AugIndex(Expr(ty=TByteArray()), _, op, x):
                return union(self.err("IndexError", "ValueError"), self.arith_raises(op, TInt(), x))
            case AugIndex(Expr(ty=TArray(t)), _, op, x):
                return union(self.err("IndexError", "OverflowError"), self.arith_raises(op, t, x))
            case AugIndex(_, _, op, x):
                return union(self.err("IndexError", "KeyError"), self.arith_raises(op, TAny(), x))
            case SetIndex(Expr(ty=TDict()), k, _):
                return self.dunders_raise(KEY_DUNDERS, k)
            case SetIndex(Expr(ty=TList()), _, _):
                return self.err("IndexError")
            case SetIndex(Expr(ty=TByteArray()), _, _):
                return self.err("IndexError", "ValueError")
            case SetIndex(Expr(ty=TArray()), _, _):
                return self.err("IndexError", "OverflowError")
            case SetIndex():
                return self.err("IndexError", "KeyError")
            case Unpack(_, Expr(ty=TList())):
                return self.err("ValueError")
            case ForList(_, x, b) if self.loop_may_change(x, b):
                return self.err("RuntimeError")
            case _:
                return []

    def idle_handler(self, raised: list[Cls], h: Handler) -> bool:
        """Whether it never runs: the compiler's own around a generator expression, over a body that
        raises no StopIteration."""
        if h.var is None or not h.var.name.startswith("$part_stop_"):
            return False
        stop = self.err("StopIteration")[0]
        return not any(subclass(c, stop) or subclass(stop, c) for c in raised)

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
                raised = self.block_raises(b)
                out = [c for c in raised if not any(subclass(c, d) for h in hs for d in h.classes)]
                for h in hs:
                    if not self.idle_handler(raised, h):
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
            case ForList(_, x, b) if self.loop_may_change(x, b):
                return True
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
                return enter.fails or leave.fails or isinstance(leave.result, TAny) or self.block_fails(b)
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
            key = combined_key(s)
            if key is not None:
                self.runs_on_type(KEY_DUNDERS, key, out)
            for x in stmt_exprs(s):
                self.expr_calls(x, out)
            for b in sub_blocks(s):
                self.calls_of(b, out)

    def runs_on(self, names: list[str], x: Expr, out: list[Node], by_repr: bool = False) -> None:
        self.runs_on_type(names, x.ty, out, by_repr)

    def runs_on_type(self, names: list[str], t: Ty, out: list[Node], by_repr: bool = False) -> None:
        if "__repr__" in names:
            out.extend([NFunc(f) for f in self.texts.enum_texts(t, by_repr)])
        for c in self.classes_for(names, t):
            for n in names:
                out.extend(self.runtime_runs(c, n))

    def expr_calls(self, x: Expr, out: list[Node]) -> None:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                if not f.host:
                    out.append(NFunc(f))
                    for y in children(x):
                        self.lent(y, out)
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
            case Call(CBuiltin(Builtin(cpp="snakehead::heap::collect" | "snakehead::heap::freeze")), _):
                # gc.collect() and gc.freeze(): the cleanups of the generators that it finds dropped
                out.append(NSet(RESUMED_BY_CALL))
            case Call(CBuiltin(Builtin(cpp="snakehead::ffi::release")), _):
                # ffi.release: a destructor, which may call the program as any C function
                if len(self.program.called_by_c) > 0:
                    out.append(NSet(HOST_REENTRY))
            case Call(CBuiltin(Builtin("repr")), xs):
                for y in xs:
                    self.runs_on(TEXT_DUNDERS, y, out, True)
            case Call(CBuiltin(Builtin("print" | "str")), xs) | Format(xs):
                for y in xs:
                    self.runs_on(TEXT_DUNDERS, y, out)
            case Call(CBuiltin(b), xs) if is_log_call(b):
                if self.unlogged:
                    xs = []
                for y in xs:
                    self.runs_on(TEXT_DUNDERS, y, out)
                if not self.unlogged:
                    for m in self.texts.logged(x):
                        out.append(NVirtual(m))
            case Call(CBuiltin(Builtin(cpp="snakehead::free_var")), _):
                pass
            case Call(CBuiltin(), _) if len(self.texts.of(x)) > 0:
                for m in self.texts.of(x):
                    out.append(NVirtual(m))
            case Call(CBuiltin(), xs):
                for y in xs:
                    if isinstance(y.ty, TFunc):
                        out.append(self.value(y.ty))
                for y in xs:
                    self.runs_on(KEY_DUNDERS, y, out)
            case Compare(op, a, _):
                self.runs_on(compare_dunders(op, a), a, out)
            case Chain(xs, ops):
                for y in xs:
                    self.runs_on(chain_dunders(ops), y, out)
            case Index(Expr(ty=TDict()), k):
                self.runs_on(KEY_DUNDERS, k, out)
            case Arith(_, Expr(ty=TSet() | TFrozenSet() | TDict()) as a, _):
                self.runs_on(KEY_DUNDERS, a, out)
            case CallValue(value, args):
                named = self.direct(value)
                if named is not None:
                    out.append(NFunc(named))
                elif not (isinstance(value.e, Local) and self.lends(value.e.var)):
                    out.append(self.value(value.ty))
                for y in args:
                    self.lent(y, out)
            case _:
                pass
        for y in children(x):
            self.expr_calls(y, out)

    def lends(self, v: Var) -> bool:
        """Whether a call of the parameter v is one of whoever gave it. (A function value the host has may come back as an
        argument of a function's, from no call of the program's.)"""
        return self.given_out and len(self.sites.host_fns) == 0 and v.id in self.lending and not v.boxed and v.id not in self.sites.assigned

    def lent(self, x: Expr, out: list[Node]) -> None:
        """A function value given to a function that calls it through its parameter: what that call runs, as an edge from here,
        where a call of the parameter adds none."""
        if not self.given_out:
            return
        if isinstance(x.e, Widen):
            self.lent(x.e.value, out)
            return
        t = x.ty.item if isinstance(x.ty, TOptional) else x.ty
        if not isinstance(t, TFunc):
            return
        match x.e:
            case Closure(f) | FuncRef(f) | GenericRef(f, _):
                out.append(NFunc(f))
            case BoundMethod(_, m):
                out.append(NVirtual(m))
            case Local(v):
                if not self.lends(v):
                    named = self.direct(x)
                    out.append(self.value(t) if named is None else NFunc(named))
            case Leaf("none") if isinstance(x.ty, TOptional):
                pass
            case _:
                out.append(self.value(t))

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

    def dunder_reads(self, names: list[str], x: Expr, out: list[Node], by_repr: bool = False) -> None:
        self.dunder_reads_of(names, x.ty, out, by_repr)

    def dunder_reads_of(self, names: list[str], t: Ty, out: list[Node], by_repr: bool = False) -> None:
        if "__repr__" in names:
            out.extend([NFunc(f) for f in self.texts.enum_texts(t, by_repr)])
        for c in self.classes_for(names, t):
            for n in names:
                for m in self.runtime_dunder(c, n):
                    out.append(NVirtual(m))

    def meth_reads(self, m: Meth, out: list[Node]) -> None:
        """m, and what a default text method runs: __format__ a __str__, that one a __repr__, and those of its fields."""
        out.append(NVirtual(m))
        for r in self.default_runs(m):
            if r is not m:
                self.meth_reads(r, out)
        if is_default_text(m):
            for held in self.generated_text_runs(m.cls):
                out.append(NVirtual(held))
            out.extend([NFunc(f) for f in self.texts.enum_texts(TClass(m.cls.index), True)])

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
            key = combined_key(s)
            if key is not None:
                self.dunder_reads_of(KEY_DUNDERS, key, out)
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
            case Call(CBuiltin(Builtin("repr")), xs):
                for y in xs:
                    self.dunder_reads(TEXT_DUNDERS, y, out, True)
            case Call(CBuiltin(Builtin("print" | "str")), xs) | Format(xs):
                for y in xs:
                    self.dunder_reads(TEXT_DUNDERS, y, out)
            case Call(CBuiltin(b), xs) if is_log_call(b):
                for y in xs:
                    self.dunder_reads(TEXT_DUNDERS, y, out)
                for m in self.texts.logged(x):
                    self.meth_reads(m, out)
            case Call(CBuiltin(), _) if len(self.texts.of(x)) > 0:
                for m in self.texts.of(x):
                    self.meth_reads(m, out)
            case Call(CBuiltin(), xs):
                for y in xs:
                    self.dunder_reads(KEY_DUNDERS, y, out)
                    shared = shared or isinstance(y.ty, TFunc)
            case Compare(op, a, _):
                self.dunder_reads(compare_dunders(op, a), a, out)
            case Chain(xs, ops):
                for y in xs:
                    self.dunder_reads(chain_dunders(ops), y, out)
            case Index(Expr(ty=TDict()), k):
                self.dunder_reads(KEY_DUNDERS, k, out)
            case Arith(_, Expr(ty=TSet() | TFrozenSet() | TDict()) as a, _):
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
                    self.texts.note_args(m.cls, xs)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.collect_expr(x)
            for b in stmt_blocks(s):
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
            case Call(CCtor() | CBuiltin()):
                self.texts.note_call(x)
            case Comp(b):  # (where it is: the order of the values is the raise sets')
                self.collect(b)
            case _:
                pass
        for y in children(x):
            self.collect_expr(y)

    # -- the fixed point --

    def find_recursive(self, roots: list[Node]) -> None:
        calls = Graph(roots, lambda i, n: self.callees(n))
        inits = [isinstance(n, NFunc) and n.func.index in self.inits for n in calls.nodes]
        succ = [[j for j in targets if not inits[j]] for targets in calls.succ]
        cycle = on_cycle(succ)
        for i in range(calls.roots):
            if cycle[i]:
                self.recursive[key_text(calls.nodes[i])] = True
        for key, n in self.generated_nodes.items():
            if any(cycle[i] for i in calls.find(NSet(n))):
                self.recursive[key] = True
        reentry = calls.find(NSet(HOST_REENTRY))
        if len(reentry) > 0:
            for i in reentry:
                succ[i] = []
            cycle = on_cycle(succ)
        self.script_recursive = {key_text(calls.nodes[i]): True for i in range(calls.roots) if cycle[i]}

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
        self.find()
        self.settle()

    def settled(self, rs: list[Cls]) -> list[Cls]:
        overflow = self.builtin["OverflowError"]
        if any(c is overflow for c in rs):
            return [c for c in rs if c is not self.converted]
        return [overflow if c is self.converted else c for c in rs]

    def settle(self) -> None:
        """OverflowError itself from here on, once the claims are checked."""
        for f in self.funcs:
            f.raises = self.settled(f.raises)
        for m in self.meths:
            m.raises = self.settled(m.raises)
        self.generator_raises = self.settled(self.generator_raises)
        self.job_raises = self.settled(self.job_raises)
        self.fn_raises = [(t, self.settled(rs)) for t, rs in self.fn_raises]
        self.converting = False

    def find(self) -> None:
        """The raise sets and fail flags."""
        self.converting = True
        roots: list[Node] = []
        for f in self.funcs:
            roots.append(NFunc(f))
        for m in self.meths:
            roots.append(NMeth(m))
        bodies = [f.body for f in self.funcs] + [m.body for m in self.meths]
        for b in bodies:
            self.collect(b)
        self.texts.note_held()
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
        self.by_form = True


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
            if [len(rs) for _, rs in before] != [len(rs) for _, rs in e.fn_raises]:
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
                e.look(func_id(f), f.module, f.generator, f.params, f.body)
                r = self.counted_raises(e.block_raises(f.body), counts, func_key(f))
                fails = e.block_fails(f.body) or counts
                if f.generator:
                    r = e.pep479(r)
                if len(r) != len(f.raises) or fails != f.fails:
                    f.raises = r
                    f.fails = fails
                    self.changed(i)
            case NMeth(m):
                e.look(meth_id(m), m.cls.module, False, m.params, m.body)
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


def combined_key(s: Stmt) -> Ty | None:
    """What x op= y combines in place that runs the methods of its keys: a set's element, a dict's key."""
    match s.s:
        case AugLocal(v):
            return key_type(v.ty)
        case AugField(_, f):
            return key_type(f.ty)
        case AugIndex(Expr(ty=TList(t) | TDict(_, t))):
            return key_type(t)
        case _:
            return None


def key_type(t: Ty) -> Ty | None:
    match t:
        case TSet(k) | TFrozenSet(k) | TDict(k, _):
            return k
        case _:
            return None


def generated_name(name: str) -> str:
    return "__repr__" if name in ("__str__", "__format__") else name


def param_methods(p: Program, op: str) -> bool:
    """Whether an operator of two values of a type parameter may run a method of a class that is given for it."""
    if len(ordered_classes(p)) > 0:
        return True
    if op not in ("eq", "ne"):
        return False
    return any(generated_by(c, "__eq__") is not None or find_method(c, "__eq__") is not None or find_method(c, "__ne__") is not None for c in p.type_arguments)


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


def converts_int(t: Ty) -> bool:
    """Whether a host's parameter of type t takes an int as a std::int64_t."""
    match t:
        case TInt():
            return True
        case TOptional(x) | TList(x) | TTupleOf(x):
            return converts_int(x)
        case TUnion(ts):
            return any(converts_int(x) for x in ts)
        case _:
            return False


def not_known(x: Expr) -> bool:
    return False


def fits_host(x: Expr, known: Callable[[Expr], bool]) -> bool:
    """Whether the ints of a host call's argument fit 64 bits, by its form, or by `known` of an int in it."""
    if not converts_int(x.ty):
        return True
    match x.e:
        case IntLit(n) if FOLDING.ints.fits(n):
            return True
        case Call(CBuiltin(Builtin("len" | "ord")), _):
            return True
        case Local(v) if v.raw:
            return True
        case ConstRef(k) if fits_host(k.value, known):
            return True
        case Neg(Expr(e=IntLit(n))) if FOLDING.ints.fits(n) and n != -(2**63):
            return True
        case Widen(Expr(ty=TFixed(name))) if name != "u64":
            return True
        case Test("to_union", y):
            return fits_host(y, known)
        case Items(xs, True, spread):
            return not any(spread) and all(fits_host(y, known) for y in xs)
        case ListLit(xs):
            return all(fits_host(y, known) for y in xs)
        case _:
            return known(x)


def cannot_raise(c: Callee, xs: list[Expr]) -> bool:
    """str.expandtabs(n) of a constant n within a C int."""
    match c:
        case CBuiltin(Builtin(form="method", cpp="expandtabs")) if len(xs) == 2:
            v = FOLDING.const_value(xs[1])
            return v is not None and -(2**31) <= v < 2**31
        case _:
            return False
