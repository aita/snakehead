# SPDX-License-Identifier: MIT
"""The typed HIR (compiler/ocaml/src/hir/hir.ml), as far as the passes ported read it.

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
class TArray:
    item: "Ty"  # int or float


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
    maybe: bool = field(default=False, compare=False)  # a `T | Any`, held as this and named as itself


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
    maybe: bool = field(default=False, compare=False)  # a `T | Any`, held as this and named as itself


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
    TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray
    | TNone
    | TAny
    | TPlain
    | TList
    | TSet
    | TFrozenSet
    | TOptional
    | TIter
    | TTupleOf
    | TTuple
    | TUnion
    | TDict
    | TDictView
    | TClass
    | TEnum
    | TFixed
    | TFunc
    | TGen
    | TCoro
    | TJob
    | TVar
    | TType
    | TLiteral
)

# -- records ----------------------------------------------------------------------------------


@dataclass(eq=False)
class FieldRec:
    name: str
    ty: Ty
    default: "Expr | None" = None
    factory: "Expr | None" = None
    init: bool = True
    init_var: bool = False
    keyword_only: bool = False
    in_repr: bool = True
    in_compare: bool = True
    in_hash: bool | None = None  # None: as in_compare
    tags: list["Tag"] = field(default_factory=list)  # Annotated's extras
    metadata: list["Entry"] = field(default_factory=list)
    loc: tuple[int, int] = (0, 0)


@dataclass(eq=False)
class Var:
    id: int
    ty: Ty
    is_global: bool
    boxed: bool  # shared with a closure and changed
    rebound: bool  # a module variable that a function assigns
    name: str = ""
    cpp_name: str = ""
    module: str = ""  # a module variable's
    raw: bool = False  # a plain 64-bit integer
    maybe_unbound: bool = False
    flag: "Var | None" = None  # whether it is assigned
    forward_flag: str | None = None


@dataclass(eq=False)
class Param:
    name: str
    ty: Ty
    kind: str  # "positional", "positional_only", "keyword_only" or "var_args"
    default: "Expr | None"
    var: Var
    lent: str = "keep"  # what becomes of a list that dynamic code passes for a typed one


@dataclass(eq=False)
class Enum:
    index: int
    name: str
    module: str
    kind: str
    members: list[tuple[str, int | str]]
    aliases: list[tuple[str, int]]  # the member's position
    methods: list["tuple[str, Func]"] = field(default_factory=list)
    statics: list[str] = field(default_factory=list)
    properties: list[str] = field(default_factory=list)
    own_str: "Func | None" = None
    own_repr: "Func | None" = None
    loc: tuple[int, int] = (0, 0)


@dataclass(frozen=True)
class IntTag:
    value: int


@dataclass(frozen=True)
class BoolTag:
    value: bool


@dataclass(frozen=True)
class StrTag:
    value: str


@dataclass(frozen=True)
class NoneTag:
    pass


@dataclass(frozen=True)
class FloatTag:
    bits: str
    text: str


@dataclass(frozen=True)
class EnumTag:
    enum: int
    member: int


@dataclass(eq=False)
class ValueTag:
    cls: "Cls"
    fields: list["Tag"]


# A constant of a field's tags and metadata
Tag = IntTag | BoolTag | StrTag | NoneTag | FloatTag | EnumTag | ValueTag


@dataclass(eq=False)
class Entry:
    name: str
    value: Tag


@dataclass(frozen=True)
class Unsafe:
    """Why code breaks a claim (@noalloc, @noraise): the place, the calls from there down, and what the last one does where."""

    at: tuple[int, int]
    path: list[str]
    root_at: tuple[int, int]
    root: str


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
    tparams: list[str] = field(default_factory=list)
    constrained: list[bool] = field(default_factory=list)  # which of them have constraints, (int, str)
    constraints: dict[str, list[str]] = field(default_factory=dict)  # their names, as written
    skips_base_init: bool = False  # its __init__ may not call a base's that has fields
    printed: bool = False  # printed or formatted somewhere
    two_phase: bool = False  # made by a constructor and its __init__
    init_skipped: bool = False  # a subclass's __init__ may not call its own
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
    loc: tuple[int, int] = (0, 0)
    cpp: str = ""  # a host class's C++ name
    host_module: str | None = None  # and its Python module
    not_required: list[str] = field(default_factory=list)  # a TypedDict's keys that may be missing
    class_vars: list["Const"] = field(default_factory=list)
    frozen: bool = False
    dslots: bool = False
    dorder: bool = False
    compared: bool = False
    ordered: bool = False
    hashed: bool = False
    is_self: bool = False  # typing.Self in the class [origin]
    class_values: list[tuple[str, str]] = field(default_factory=list)  # its other constants, and the module's variable of each
    object_values: list[str] = field(default_factory=list)  # the fields its objects have over a constant of the class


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
    reenters: bool = False  # what it runs may call the program
    must_be_statement: bool = False  # the stub says it reenters: a call of it is a statement of its own
    body: list["Stmt"] = field(default_factory=list)
    raises: list[Cls] = field(default_factory=list)
    fails: bool = False
    params: list[Param] = field(default_factory=list)
    result: Ty = field(default_factory=TNone)
    yields: Ty | None = None
    is_async: bool = False
    cpp: str = ""  # a host function's C++ name
    traceback_name: str | None = None
    exceptions_pass: bool = False  # a @contextmanager function that every exception passes through
    constrained: list[bool] = field(default_factory=list)
    captures: list[Var] = field(default_factory=list)
    captures_self: Cls | None = None
    instances: list["tuple[list[Ty], Func]"] = field(default_factory=list)
    cpp_name: str | None = None  # its C++ name, if not its name's
    allocates: bool = False  # a host's: its stub says @allocates
    noalloc: tuple[int, int] | None = None  # where it is claimed @noalloc
    noraise: tuple[int, int] | None = None
    decorated: bool = False
    constraints: dict[str, list[str]] = field(default_factory=dict)


@dataclass(eq=False)
class Meth:
    index: int
    name: str
    cls: Cls
    host: bool = False
    noraise: bool = False
    overrides: list["Meth"] = field(default_factory=list)
    body: list["Stmt"] = field(default_factory=list)
    raises: list[Cls] = field(default_factory=list)
    fails: bool = False
    loc: tuple[int, int] = (0, 0)
    params: list[Param] = field(default_factory=list)
    result: Ty = field(default_factory=TNone)
    is_async: bool = False
    is_virtual: bool = False
    cpp: str = ""  # a host method's C++ name
    is_property: bool = False  # a host's, read as an attribute
    user_property: bool = False  # the program's: decorated @property
    class_level: bool = False  # the program's: decorated @staticmethod or @classmethod
    static: bool = False  # @staticmethod
    decorated: bool = False  # by anything
    tparams: list[str] = field(default_factory=list)
    constrained: list[bool] = field(default_factory=list)
    setter: "Meth | None" = None
    traceback_name: str | None = None
    instances: list["tuple[list[Ty], Meth]"] = field(default_factory=list)
    allocates: bool = False
    noalloc_at: tuple[int, int] | None = None
    noraise_at: tuple[int, int] | None = None
    constraints: dict[str, list[str]] = field(default_factory=dict)
    allocation: Unsafe | None = None  # of a method the compiler makes, why it allocates


@dataclass(eq=False)
class Const:
    value: "Expr"
    int_value: int | None
    name: str = ""
    module: str = ""
    ty: Ty = field(default_factory=TNone)
    cls: Cls | None = None  # whose ClassVar it is
    runtime: str = ""  # "sys_argv", or a host's C++ name: made by the runtime or the host


@dataclass(eq=False)
class Module:
    name: str
    path: str
    file: str
    python_name: str
    mode: str  # what it is written in: "snakehead" or "python"
    dynamic: bool
    source: str
    main: Func | None
    funcs: list[Func]
    classes: list[Cls]
    init: Func | None
    closures: list[Func]
    closure_outers: list[Func]  # the function each is in
    method_closures: list[Func]
    method_closure_classes: list[Cls]  # the class whose method each is in
    items: list["Func | Cls | Const"]  # the module's definitions in their order, without its Enums
    enums: list[Enum]
    private_names: list[str]  # the definitions its C++ module does not export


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
    ffi: bool  # whether ffi.from_buffer may lend a bytearray, whose resizing raises BufferError meanwhile
    type_arguments: list[Cls]  # the classes given as type arguments
    enums: list[Enum]
    root: int  # the module that runs
    reflects: bool
    int_bits: int = 64  # the int's word, which wraps where `int_big` is False
    int_big: bool = True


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
    flag: bool = False  # print to stderr; a negated contains
    sep_end: bool = False  # print's sep= and end= come first
    ref: int = -1  # the enum or the class an operation is of
    level: int = 0  # its side effects: levels.PURE, ORDERED or HEAP
    args: str = "read"  # what it does with its arguments: "read", "stored" (in the first) or "passed" to code unknown
    stored: str = ""  # "stored in a list"
    allocates: str | None = None  # what it allocates ("allocates a list")
    waits: bool = False  # it may wait, where a thread may stop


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
    targs: list[Ty]


@dataclass(eq=False)
class CSuper:
    meth: Meth


@dataclass(eq=False)
class CCtor:
    cls: Cls
    leading: int  # of a program's exception class: how many arguments are its args too (0: none)
    site: int = -1  # the allocation, numbered in the program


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
    bits: int


@dataclass(eq=False)
class StrLit:
    length: int  # in bytes; a bytes literal's too
    data: bytes
    is_bytes: bool


@dataclass(eq=False)
class Leaf:
    """A bool, None, self, an Enum's member, a type object."""

    kind: str
    number: int = 0  # a bool's value, the Enum
    member: int = 0
    of: Ty | None = None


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
    cls: Cls


@dataclass(eq=False)
class Call:
    callee: Callee
    args: list["Expr"]
    order: list[int]


@dataclass(eq=False)
class Arith:
    op: str
    left: "Expr"
    right: "Expr"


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
    is_and: bool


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
    """A tuple, or the values of a *args parameter (packed: which of them are spread)."""

    items: list["Expr"]
    packed: bool
    spread: list[bool]


@dataclass(eq=False)
class Part:
    """A part of a format: text (value None), a value, or a float to a number of digits (-1: not)."""

    text: bytes
    value: "Expr | None"
    digits: int


@dataclass(eq=False)
class Format:
    values: list["Expr"]  # those of its parts that are no text
    parts: list[Part]


@dataclass(eq=False)
class ToFloat:
    value: "Expr"


@dataclass(eq=False)
class Widen:
    value: "Expr"


@dataclass(eq=False)
class UnionCast:
    value: "Expr"


@dataclass(eq=False)
class UnionGet:
    value: "Expr"
    member: int


@dataclass(eq=False)
class Test:
    """A conversion or a test of one value that raises nothing of its own."""

    kind: str
    value: "Expr"
    member: int = 0  # to_union, is_instance
    cls: Cls | None = None  # instance_of
    field: FieldRec | None = None  # has_field
    flag: bool = False  # is_none: is it; has_field: optional


@dataclass(eq=False)
class NarrowedAs:
    value: "Expr"
    cls: Cls
    attribute: str | None
    use: str
    name: str


@dataclass(eq=False)
class NotNone:
    value: "Expr"
    use: str
    name: str


@dataclass(eq=False)
class Closure:
    func: Func


@dataclass(eq=False)
class FuncRef:
    func: Func


@dataclass(eq=False)
class GenericRef:
    func: Func
    targs: list[Ty]


@dataclass(eq=False)
class BoundMethod:
    obj: "Expr"
    meth: Meth


@dataclass(eq=False)
class CallValue:
    func: "Expr"
    args: list["Expr"]
    order: list[int]


@dataclass(eq=False)
class Operator:
    meth: Meth
    left: "Expr"
    right: "Expr"


@dataclass(eq=False)
class Comp:
    body: list["Stmt"]
    result: Var


Desc = (
    IntLit
    | FloatLit
    | StrLit
    | Leaf
    | Local
    | ConstRef
    | Field
    | Call
    | Arith
    | Neg
    | Not
    | Compare
    | Chain
    | BoolOp
    | IfExp
    | Index
    | ListLit
    | Items
    | Format
    | ToFloat
    | Widen
    | UnionCast
    | UnionGet
    | Test
    | NarrowedAs
    | NotNone
    | Closure
    | FuncRef
    | GenericRef
    | BoundMethod
    | CallValue
    | Operator
    | Comp
)


@dataclass(eq=False)
class Expr:
    e: Desc
    ty: Ty
    line: int = 0
    col: int = 0


# -- statements -------------------------------------------------------------------------------


@dataclass(eq=False)
class Assign:
    target: Var
    value: Expr


@dataclass(eq=False)
class SetField:
    obj: Expr
    value: Expr
    cls: Cls
    field: FieldRec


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
    cls: Cls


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
    unbind: Var | None = None  # the `as` name its end deletes
    line: int = 0
    col: int = 0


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
    target: Var | None


@dataclass(eq=False)
class Await:
    value: Expr
    target: Var | None


@dataclass(eq=False)
class Simple:
    """break, continue, pass, super_init."""

    kind: str


@dataclass(eq=False)
class BaseInit:
    meth: Meth
    args: list[Expr]
    order: list[int]


StmtDesc = (
    Assign
    | SetField
    | SetIndex
    | AugLocal
    | AugField
    | AugIndex
    | Unpack
    | ExprStmt
    | If
    | While
    | ForRange
    | ForList
    | ForIter
    | Return
    | Raise
    | Try
    | With
    | Yield
    | YieldFrom
    | Await
    | Simple
    | BaseInit
)


@dataclass(eq=False)
class Stmt:
    s: StmtDesc
    id: int
    line: int = 0
    col: int = 0


# -- walking ----------------------------------------------------------------------------------


NO_EXPRS: list[Expr] = []  # (what the walkers give is only read)


def children(x: Expr) -> list[Expr]:
    """The expressions directly inside an expression (Hir.children)."""
    match x.e:
        case Call(_, xs) | BoolOp(xs) | ListLit(xs) | Items(xs) | Chain(xs, _) | Format(xs):
            return xs
        case Field(y, _) | Neg(y) | Not(y) | ToFloat(y) | Widen(y) | UnionCast(y) | UnionGet(y) | Test(_, y) | NarrowedAs(y):
            return [y]
        case NotNone(y, _) | BoundMethod(y, _):
            return [y]
        case Arith(_, a, b) | Compare(_, a, b) | Index(a, b) | Operator(_, a, b):
            return [a, b]
        case IfExp(a, b, c):
            return [a, b, c]
        case CallValue(f, args):
            return [f] + args
        case IntLit() | FloatLit() | StrLit() | Leaf() | Local() | ConstRef() | Closure() | FuncRef() | GenericRef() | Comp():
            return NO_EXPRS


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
            return NO_EXPRS if v is None else [v]
        case BaseInit(_, args):
            return args
        case Try() | Simple():
            return NO_EXPRS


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


def add_comp_blocks(x: Expr, out: list[list[Stmt]]) -> None:
    """The statements of the comprehensions in an expression. (A walk of its own: children() would
    make a list for each node.)"""
    match x.e:
        case Comp(body):
            out.append(body)
        case IntLit() | FloatLit() | StrLit() | Leaf() | Local() | ConstRef() | Closure() | FuncRef() | GenericRef():
            pass
        case Field(y, _) | Neg(y) | Not(y) | ToFloat(y) | Widen(y) | UnionCast(y) | UnionGet(y) | Test(_, y) | NarrowedAs(y):
            add_comp_blocks(y, out)
        case NotNone(y, _) | BoundMethod(y, _):
            add_comp_blocks(y, out)
        case Arith(_, a, b) | Compare(_, a, b) | Index(a, b) | Operator(_, a, b):
            add_comp_blocks(a, out)
            add_comp_blocks(b, out)
        case _:
            for y in children(x):
                add_comp_blocks(y, out)


def sub_blocks(s: Stmt) -> list[list[Stmt]]:
    """A statement's blocks, then those of the comprehensions in its expressions."""
    out = stmt_blocks(s)
    for x in stmt_exprs(s):
        add_comp_blocks(x, out)
    return out


def own_exprs(body: list[Stmt]) -> list[Expr]:
    """The expressions of a block's own statements, not those of the comprehensions' in them."""
    out: list[Expr] = []
    for s in body:
        out += stmt_exprs(s)
        for b in stmt_blocks(s):
            out += own_exprs(b)
    return out


def or_none(t: Ty, by_value: bool, maybe: bool = False) -> Ty:
    """`t | None` as an annotation of it is held, for a t put in place of a type parameter (hir.ml's); by_value: t is a class
    held by value."""
    match t:
        case TAny() | TNone():
            return t
        case TOptional(u):
            return TOptional(u)
        case TUnion(ts):
            members: list[Ty] = [*ts, TNone()]
            return TUnion(ts if TNone() in ts else tuple(members))
        case TClass() if not by_value:
            return TOptional(t, maybe)
        case TIter() | TGen() | TCoro() | TJob() | TFunc() | TType() | TPlain():
            return TOptional(t, maybe)
        case _:
            return TUnion((t, TNone()), maybe)


# -- classes ----------------------------------------------------------------------------------


def generic_of(c: Cls) -> Cls:
    return c if c.origin is None else c.origin


def is_group(c: Cls) -> bool:
    """The built-in ExceptionGroup, a class of stdlib/snakehead_groups.py, which is an Exception too."""
    return c.module == "snakehead_groups" and c.name == "ExceptionGroup"


def subclass(c: Cls, d: Cls) -> bool:
    k: Cls | None = c
    while k is not None:
        if k is d or (is_group(k) and d.builtin and d.name == "Exception"):
            return True
        k = k.base
    return False


def is_exception_class(c: Cls) -> bool:
    k: Cls | None = c
    while k is not None:
        if k.builtin and k.name == "BaseException":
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


ORDER_METHODS = ["__lt__", "__le__", "__gt__", "__ge__"]


def ordered_class(p: Program, c: Cls) -> bool:
    """Whether snakehead.types.Ordered admits the class's objects: one with the four order methods, each of an object
    of its own class or of one above it, or the order of @dataclass(order=True) or of a NamedTuple."""
    if c.builtin or c.host or c.kind in ("protocol", "typed_dict") or len(c.targs) > 0 or len(c.tparams) > 0:
        return False
    return c.kind == "named_tuple" or c.dorder or all(orders(p, c, n) for n in ORDER_METHODS)


def orders(p: Program, c: Cls, name: str) -> bool:
    m = find_method(c, name)
    if m is None or m.host or m.result != TBool() or len(m.params) != 1:
        return False
    match m.params[0].ty:
        case TClass(i):
            return subclass(c, p.classes[i])
        case _:
            return False


def ordered_classes(p: Program) -> list[Cls]:
    """Those the program gives a type parameter."""
    return [c for c in p.type_arguments if ordered_class(p, c)]


def shown_own(name: str) -> str:
    """The name of a method behind a bridge as the program has it: plus of `$own_4_plus_B` (Hir.shown_own)."""
    if not name.startswith("$own_"):
        return name
    end = name.index("_", 5)
    return name[end + 1 : end + 1 + int(name[5:end])]


def is_bridge(m: Meth) -> bool:
    """Whether m is a bridge to a method of a wider signature (Decl.is_bridge): its body calls that one."""
    if len(m.body) != 1:
        return False
    match m.body[0].s:
        case Return(x) if x is not None:
            return calls_own(x, m.name)
        case ExprStmt(x):
            return calls_own(x, m.name)
        case _:
            return False


def is_self(x: Expr) -> bool:
    match x.e:
        case Leaf("self"):
            return True
        case _:
            return False


def calls_own(x: Expr, name: str) -> bool:
    match x.e:
        case Call(CMethod(w), args) if len(args) > 0 and is_self(args[0]):
            if w.name.startswith("$dflt_"):
                # (through the trampoline of defaults the overrides disagree on)
                if shown_own("$" + w.name[6:]) == shown_own(name):
                    return True
            elif w.name.startswith("$own_") and w.name != name and shown_own(w.name) == shown_own(name):
                return True
        case _:
            pass
    return any(calls_own(y, name) for y in children(x))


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


def exit_returns_truth(leave: Meth) -> bool:
    """Whether what an __exit__ returns may be true: not None's nor Literal[False]'s."""
    match leave.result:
        case TNone():
            return False
        case TLiteral(TBool(), values):
            return "bool True" in values
        case _:
            return True
