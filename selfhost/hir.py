# SPDX-License-Identifier: MIT
"""The typed HIR (compiler/lib/hir/hir.ml), as far as the effects pass reads it.

A type is a frozen dataclass, compared by its fields; a class or an Enum in one is its index in the
program's table. A class, a function, a method, a variable is a record with identity."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

# -- types ------------------------------------------------------------------------------------


@dataclass(frozen=True)
class TInt:
    pass


@dataclass(frozen=True)
class TFloat:
    pass


@dataclass(frozen=True)
class TBool:
    pass


@dataclass(frozen=True)
class TStr:
    pass


@dataclass(frozen=True)
class TBytes:
    pass


@dataclass(frozen=True)
class TByteArray:
    pass


@dataclass(frozen=True)
class TNone:
    pass


@dataclass(frozen=True)
class TAny:
    pass


@dataclass(frozen=True)
class TPlain:
    """executor, exception_type, traceback: types the pass only compares."""

    name: str


@dataclass(frozen=True)
class TList:
    item: "Ty"


@dataclass(frozen=True)
class TSet:
    item: "Ty"


@dataclass(frozen=True)
class TFrozenSet:
    item: "Ty"


@dataclass(frozen=True)
class TOptional:
    item: "Ty"


@dataclass(frozen=True)
class TIter:
    item: "Ty"


@dataclass(frozen=True)
class TTupleOf:
    item: "Ty"


@dataclass(frozen=True)
class TTuple:
    items: tuple["Ty", ...]


@dataclass(frozen=True)
class TUnion:
    members: tuple["Ty", ...]


@dataclass(frozen=True)
class TDict:
    key: "Ty"
    value: "Ty"


@dataclass(frozen=True)
class TDictView:
    view: str
    key: "Ty"
    value: "Ty"


@dataclass(frozen=True)
class TClass:
    cls: int


@dataclass(frozen=True)
class TEnum:
    enum: int


@dataclass(frozen=True)
class TFixed:
    name: str


@dataclass(frozen=True)
class TFunc:
    params: tuple["Ty", ...]
    result: "Ty"


@dataclass(frozen=True)
class TGen:
    yields: "Ty"
    sends: "Ty"
    returns: "Ty"


@dataclass(frozen=True)
class TCoro:
    result: "Ty"


@dataclass(frozen=True)
class TJob:
    result: "Ty"


@dataclass(frozen=True)
class TVar:
    name: str


@dataclass(frozen=True)
class TType:
    of: "Ty"


@dataclass(frozen=True)
class TLiteral:
    base: "Ty"
    values: tuple[str, ...]


Ty = (
    TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TAny | TPlain | TList | TSet | TFrozenSet | TOptional
    | TIter | TTupleOf | TTuple | TUnion | TDict | TDictView | TClass | TEnum | TFixed | TFunc | TGen | TCoro | TJob
    | TVar | TType | TLiteral
)

# -- records ----------------------------------------------------------------------------------


@dataclass(eq=False)
class FieldRec:
    name: str
    ty: Ty


@dataclass(eq=False)
class Var:
    id: int
    ty: Ty
    is_global: bool
    boxed: bool  # shared with a closure and changed
    rebound: bool  # a module variable that a function assigns
    raw: bool = False  # a machine integer in the C++


def converts_int(t: "Ty | None") -> bool:
    """Whether a host's parameter of type t takes an int as a std::int64_t."""
    match t:
        case TInt():
            return True
        case TOptional(x):
            return converts_int(x)
        case TUnion(ts):
            return any([converts_int(x) for x in ts])
        case _:
            return False


@dataclass(eq=False)
class Cls:
    index: int
    name: str
    module: str
    kind: str = ""
    erased: "Cls | None" = None  # the Protocol whose values this wraps
    builtin: bool = False
    host: bool = False
    base: "Cls | None" = None
    subclasses: list["Cls"] = field(default_factory=list)
    origin: "Cls | None" = None
    targs: list[Ty] = field(default_factory=list)
    value: bool = False
    fields: list[FieldRec] = field(default_factory=list)
    methods: list["Meth"] = field(default_factory=list)
    dataclass: bool = False
    deq: bool = False
    dhash: bool = False
    drepr: bool = False
    dfields: list[FieldRec] = field(default_factory=list)
    dinit: "Meth | None" = None
    dstr: "Meth | None" = None
    dfmt: "Meth | None" = None
    maybe_unset: list[str] = field(default_factory=list)


@dataclass(eq=False)
class Func:
    index: int
    name: str
    module: str
    line: int
    col: int
    tparams: list[str]
    generator: bool = False
    host: bool = False
    reenters: bool = False
    body: list["Stmt"] = field(default_factory=list)
    raises: list[Cls] = field(default_factory=list)
    fails: bool = False


@dataclass(eq=False)
class Meth:
    index: int
    name: str
    cls: Cls
    ret: Ty | None = None
    host: bool = False
    noraise: bool = False
    converts: bool = False  # a host's claimed @noraise whose call converts an int, which may be past 64 bits
    overrides: list["Meth"] = field(default_factory=list)
    body: list["Stmt"] = field(default_factory=list)
    raises: list[Cls] = field(default_factory=list)
    fails: bool = False


@dataclass(eq=False)
class Const:
    value: "Expr"
    int_value: int | None


@dataclass(eq=False)
class Module:
    name: str
    path: str
    funcs: list[Func]
    classes: list[Cls]
    init: Func | None
    closures: list[Func]
    method_closures: list[Func]


@dataclass(eq=False)
class Program:
    name: str
    modules: list[Module]
    classes: list[Cls]
    declared: list[Cls]
    protocols: dict[str, Cls]  # by the type parameter the compiler made for a parameter of one
    functions: list[Func]
    methods: list[Meth]
    called_by_c: list[Func]  # snakehead.ffi's extern "Python" functions
    type_arguments: list[Cls]  # the classes given as type arguments


# -- callees ----------------------------------------------------------------------------------


@dataclass(frozen=True)
class Builtin:
    op: str
    name: str  # the operation's own ("next" of generator_op), or ""
    of: Ty | None
    form: str  # "function", "method" or "form"
    cpp: str
    fails: bool
    writes_receiver: bool


@dataclass(eq=False)
class CFunc:
    func: Func


@dataclass(eq=False)
class CGeneric:
    func: Func
    targs: list[Ty]


@dataclass(eq=False)
class CMethod:
    meth: Meth


@dataclass(eq=False)
class CGenericMethod:
    meth: Meth


@dataclass(eq=False)
class CSuper:
    meth: Meth


@dataclass(eq=False)
class CCtor:
    cls: Cls


@dataclass(eq=False)
class CBuiltin:
    builtin: Builtin


Callee = CFunc | CGeneric | CMethod | CGenericMethod | CSuper | CCtor | CBuiltin

# -- expressions ------------------------------------------------------------------------------


@dataclass(eq=False)
class IntLit:
    value: int  # a big one too


@dataclass(eq=False)
class FloatLit:
    zero: bool


@dataclass(eq=False)
class StrLit:
    length: int  # in bytes; a bytes literal's too


@dataclass(eq=False)
class Leaf:
    """A bool, None, self, an Enum's member, a type object: nothing in it the pass reads."""

    kind: str


@dataclass(eq=False)
class Local:
    var: Var


@dataclass(eq=False)
class ConstRef:
    const: Const


@dataclass(eq=False)
class Field:
    obj: "Expr"
    field: FieldRec


@dataclass(eq=False)
class Call:
    callee: Callee
    args: list["Expr"]


@dataclass(eq=False)
class Arith:
    op: str
    left: "Expr"
    right: "Expr"
    overflows: bool


@dataclass(eq=False)
class Neg:
    value: "Expr"


@dataclass(eq=False)
class Not:
    value: "Expr"


@dataclass(eq=False)
class Compare:
    op: str
    left: "Expr"
    right: "Expr"


@dataclass(eq=False)
class Chain:
    operands: list["Expr"]
    ops: list[str]


@dataclass(eq=False)
class BoolOp:
    """and, or."""

    operands: list["Expr"]


@dataclass(eq=False)
class IfExp:
    test: "Expr"
    then: "Expr"
    orelse: "Expr"


@dataclass(eq=False)
class Index:
    obj: "Expr"
    index: "Expr"


@dataclass(eq=False)
class ListLit:
    items: list["Expr"]


@dataclass(eq=False)
class Items:
    """A tuple, or the values of a *args parameter."""

    items: list["Expr"]


@dataclass(eq=False)
class Format:
    values: list["Expr"]  # those of its parts that are no text


@dataclass(eq=False)
class ToFloat:
    value: "Expr"
    overflows: bool


@dataclass(eq=False)
class Widen:
    value: "Expr"


@dataclass(eq=False)
class UnionCast:
    value: "Expr"


@dataclass(eq=False)
class UnionGet:
    value: "Expr"


@dataclass(eq=False)
class Test:
    """A conversion or a test of one value that raises nothing of its own."""

    kind: str
    value: "Expr"


@dataclass(eq=False)
class NarrowedAs:
    value: "Expr"


@dataclass(eq=False)
class NotNone:
    value: "Expr"
    use: str


@dataclass(eq=False)
class Closure:
    func: Func


@dataclass(eq=False)
class FuncRef:
    func: Func


@dataclass(eq=False)
class GenericRef:
    func: Func


@dataclass(eq=False)
class BoundMethod:
    obj: "Expr"
    meth: Meth


@dataclass(eq=False)
class CallValue:
    func: "Expr"
    args: list["Expr"]


@dataclass(eq=False)
class Operator:
    meth: Meth
    left: "Expr"
    right: "Expr"


@dataclass(eq=False)
class Comp:
    body: list["Stmt"]


Desc = (
    IntLit | FloatLit | StrLit | Leaf | Local | ConstRef | Field | Call | Arith | Neg | Not | Compare | Chain | BoolOp | IfExp
    | Index | ListLit | Items | Format | ToFloat | Widen | UnionCast | UnionGet | Test | NarrowedAs | NotNone | Closure
    | FuncRef | GenericRef | BoundMethod | CallValue | Operator | Comp
)


@dataclass(eq=False)
class Expr:
    e: Desc
    ty: Ty


# -- statements -------------------------------------------------------------------------------


@dataclass(eq=False)
class Assign:
    target: Var
    value: Expr


@dataclass(eq=False)
class SetField:
    obj: Expr
    value: Expr


@dataclass(eq=False)
class SetIndex:
    obj: Expr
    index: Expr
    value: Expr


@dataclass(eq=False)
class AugLocal:
    target: Var
    op: str
    value: Expr


@dataclass(eq=False)
class AugField:
    obj: Expr
    field: FieldRec
    op: str
    value: Expr


@dataclass(eq=False)
class AugIndex:
    obj: Expr
    index: Expr
    op: str
    value: Expr


@dataclass(eq=False)
class Unpack:
    targets: list[Var]
    value: Expr


@dataclass(eq=False)
class ExprStmt:
    value: Expr


@dataclass(eq=False)
class If:
    test: Expr
    then: list["Stmt"]
    orelse: list["Stmt"]


@dataclass(eq=False)
class While:
    test: Expr
    body: list["Stmt"]


@dataclass(eq=False)
class ForRange:
    target: Var
    start: Expr
    stop: Expr
    step: int
    body: list["Stmt"]


@dataclass(eq=False)
class ForList:
    target: Var
    iterable: Expr
    body: list["Stmt"]


@dataclass(eq=False)
class ForIter:
    target: Var
    iterable: Expr
    body: list["Stmt"]


@dataclass(eq=False)
class Return:
    value: Expr | None


@dataclass(eq=False)
class Raise:
    exc: Expr | None
    caught: Var | None


@dataclass(eq=False)
class Handler:
    classes: list[Cls]
    var: Var | None
    body: list["Stmt"]


@dataclass(eq=False)
class Try:
    body: list["Stmt"]
    handlers: list[Handler]
    orelse: list["Stmt"]
    final: list["Stmt"]


@dataclass(eq=False)
class With:
    manager: Expr
    target: Var | None
    enter: Meth
    exit: Meth
    body: list["Stmt"]


@dataclass(eq=False)
class Yield:
    value: Expr
    target: Var | None


@dataclass(eq=False)
class YieldFrom:
    value: Expr


@dataclass(eq=False)
class Await:
    value: Expr


@dataclass(eq=False)
class Simple:
    """break, continue, pass, super_init."""

    kind: str


@dataclass(eq=False)
class BaseInit:
    meth: Meth
    args: list[Expr]


StmtDesc = (
    Assign | SetField | SetIndex | AugLocal | AugField | AugIndex | Unpack | ExprStmt | If | While | ForRange | ForList | ForIter
    | Return | Raise | Try | With | Yield | YieldFrom | Await | Simple | BaseInit
)


@dataclass(eq=False)
class Stmt:
    s: StmtDesc
    id: int


# -- walking ----------------------------------------------------------------------------------


def children(x: Expr) -> list[Expr]:
    """The expressions directly inside an expression (Hir.children)."""
    match x.e:
        case Call(_, xs) | BoolOp(xs) | ListLit(xs) | Items(xs) | Chain(xs, _) | Format(xs):
            return xs
        case Field(y, _) | Neg(y) | Not(y) | ToFloat(y, _) | Widen(y) | UnionCast(y) | UnionGet(y) | Test(_, y) | NarrowedAs(y):
            return [y]
        case NotNone(y, _) | BoundMethod(y, _):
            return [y]
        case Arith(_, a, b, _) | Compare(_, a, b) | Index(a, b) | Operator(_, a, b):
            return [a, b]
        case IfExp(a, b, c):
            return [a, b, c]
        case CallValue(f, args):
            return [f] + args
        case IntLit() | FloatLit() | StrLit() | Leaf() | Local() | ConstRef() | Closure() | FuncRef() | GenericRef() | Comp():
            return []


def exists_expr(p: Callable[[Expr], bool], x: Expr) -> bool:
    return p(x) or any(exists_expr(p, y) for y in children(x))


def stmt_exprs(s: Stmt) -> list[Expr]:
    """The expressions a statement holds directly."""
    match s.s:
        case Assign(_, x) | AugLocal(_, _, x) | Unpack(_, x) | ExprStmt(x) | Yield(x, _) | YieldFrom(x) | Await(x):
            return [x]
        case SetField(o, x) | AugField(o, _, _, x):
            return [o, x]
        case SetIndex(o, i, x) | AugIndex(o, i, _, x):
            return [o, i, x]
        case If(x, _, _) | While(x, _) | ForList(_, x, _) | ForIter(_, x, _) | With(x, _, _, _, _):
            return [x]
        case ForRange(_, a, b, _, _):
            return [a, b]
        case Return(v) | Raise(v, _):
            return [] if v is None else [v]
        case BaseInit(_, args):
            return args
        case Try() | Simple():
            return []


def stmt_blocks(s: Stmt) -> list[list[Stmt]]:
    """The blocks a statement holds itself."""
    match s.s:
        case If(_, a, b):
            return [a, b]
        case While(_, b) | ForRange(_, _, _, _, b) | ForList(_, _, b) | ForIter(_, _, b) | With(_, _, _, _, b):
            return [b]
        case Try(b, hs, o, f):
            return [b] + [h.body for h in hs] + [o, f]
        case _:
            return []


def comp_blocks(x: Expr) -> list[list[Stmt]]:
    """The statements of the comprehensions in an expression."""
    match x.e:
        case Comp(b):
            return [b]
        case _:
            return [b for y in children(x) for b in comp_blocks(y)]


def sub_blocks(s: Stmt) -> list[list[Stmt]]:
    """A statement's blocks, then those of the comprehensions in its expressions."""
    return stmt_blocks(s) + [b for x in stmt_exprs(s) for b in comp_blocks(x)]


# -- classes ----------------------------------------------------------------------------------


def generic_of(c: Cls) -> Cls:
    return c if c.origin is None else c.origin


def subclass(c: Cls, d: Cls) -> bool:
    k: Cls | None = c
    while k is not None:
        if k is d:
            return True
        k = k.base
    return False


def find_method(c: Cls, name: str) -> Meth | None:
    k: Cls | None = generic_of(c)
    while k is not None:
        for m in k.methods:
            if m.name == name:
                return m
        k = None if k.base is None else generic_of(k.base)
    return None


def is_default_text(m: Meth) -> bool:
    return m.cls.dstr is m or m.cls.dfmt is m


def str_method(c: Cls) -> Meth | None:
    """The __str__ str() calls on an object of c: its own, an inherited one, or the default."""
    m = find_method(c, "__str__")
    if m is not None:
        return m
    k: Cls | None = generic_of(c)
    while k is not None:
        if k.dstr is not None:
            return k.dstr
        k = None if k.base is None else generic_of(k.base)
    return None


def ctor_meth(c: Cls) -> Meth | None:
    """What runs when an object of c is made: its __init__, or a dataclass's __post_init__."""
    k: Cls | None = generic_of(c)
    while k is not None:
        for m in k.methods:
            if m.name == "__init__":
                return m
        if k.dataclass:
            return find_method(k, "__post_init__")
        k = None if k.base is None else generic_of(k.base)
    return None


def field_may_be_unset(c: Cls, name: str) -> bool:
    """Whether a read of the field is checked: the class that declares it lists it as maybe unset."""
    g = generic_of(c)
    while True:
        if any(f.name == name for f in g.fields):
            return name in g.maybe_unset
        b = g.base
        if b is None or b.builtin or b.host:
            return False
        g = generic_of(b)
