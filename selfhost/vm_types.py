# SPDX-License-Identifier: MIT
"""How the VM holds a value of each type (vmgen.ml, "types"): registers' and lists' kinds, and the types'
descriptors in the image. Gen is what the generation of one program knows."""

from __future__ import annotations

from hir import (
    Cls,
    Enum,
    Program,
    TAny,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    Var,
)
from image import Image, NotPorted, Unsupported
from qualname import qualnames
from texts import Texts

INT_MIN = -(1 << 63)
INT_MAX = (1 << 63) - 1

# How a register holds a value: an int, a float, or a reference (or an Any's word)
KI = 0
KF = 1
KR = 2

# (values of these types are told apart by their class alone)
INT = TInt()
FLOAT = TFloat()
BOOL = TBool()
STR = TStr()
NONE = TNone()
ANY = TAny()


class Gen:
    def __init__(self, p: Program) -> None:
        self.program = p
        self.image = Image()
        self.type_ids: dict[Ty, int] = {}  # type_index()'s answers
        self.own_modules = {m.name: True for m in p.modules}
        self.lines: dict[str, list[str]] = {}  # each file's source
        self.here_mod = ""  # the module whose function is compiled, and whether it is its initialisation
        self.in_init = False
        self.python_names = {m.name: m.python_name for m in p.modules}  # a module's without one: ""
        self.tracked: dict[int, bool] = {}  # vm_layout.family_tracked()'s
        self.tracked_known = False
        self.texts = Texts(p)
        self.closures: dict[int, str] = {}  # each closure's __qualname__, by its index
        for m in p.modules:
            if len(m.closures) > 0 or len(m.method_closures) > 0:
                qualnames(m, self.closures)
        self.requested: dict[str, bool] = {}  # the instances asked for, by their links


def base_ty(t: Ty) -> Ty:
    match t:
        case TInt() | TStr() | TBool() | TFloat() | TList() | TClass():
            return t
        case TLiteral(b, _):
            return base_ty(b)
        case TFixed(name):
            return FLOAT if name in ("f32", "f64") else INT
        case TSet() | TFrozenSet():
            return ANY  # a set of dynamic code (runtime/vm/dynamic.inc), its elements Anys
        case TDict(k, _) if not dict_key_ok(k):
            return ANY  # a dict of dynamic code: its keys and values Anys
        case TEnum():
            return INT
        case TVar():
            raise NotPorted("generic functions")
        case _:
            return t


def dict_key_ok(k: Ty) -> bool:
    """The keys a typed dict holds as they are (strs or ints); a dict of other keys is dynamic code's."""
    match base_ty(k):
        case TStr() | TInt() | TBool():
            return True
        case _:
            return False


def is_adict(t: Ty) -> bool:
    match t:
        case TDict(k, _):
            return not dict_key_ok(k)
        case _:
            return False


def is_typed_dict(t: Ty) -> bool:
    match t:
        case TDict(k, _):
            return dict_key_ok(k)
        case _:
            return False


def is_set(t: Ty) -> bool:
    match t:
        case TSet() | TFrozenSet():
            return True
        case _:
            return False


def kind_of(t: Ty) -> int:
    match base_ty(t):
        case TInt() | TBool():
            return KI
        case TFloat():
            return KF
        case _:
            return KR


def is_int(t: Ty) -> bool:
    match base_ty(t):
        case TInt():
            return True
        case _:
            return False


def is_bool(t: Ty) -> bool:
    match base_ty(t):
        case TBool():
            return True
        case _:
            return False


def is_str(t: Ty) -> bool:
    match base_ty(t):
        case TStr():
            return True
        case _:
            return False


def list_kind(t: Ty) -> int:
    """How a list keeps elements of type t (opcodes.def): 0 W (a word), 1 I, 2 F, 3 B (a byte), 4 R."""
    match base_ty(t):
        case TInt():
            return 1
        case TFloat():
            return 2
        case TBool():
            return 3
        case TStr() | TList() | TTupleOf() | TDict() | TTuple() | TClass() | TDictView() | TIter() | TGen() | TFunc():
            return 4
        case TOptional(e) if kind_of(e) == KR:
            return 4
        case _:
            return 0


def narrow_kind(t: Ty) -> int:
    """How a list keeps elements of a fixed-width type narrower than an int or a float: at its width
    (vm.cpp's ListKind, 5 i8 ... 11 f32), or 0."""
    match t:
        case TLiteral(b, _):
            return narrow_kind(b)
        case TFixed(name):
            match name:
                case "i8":
                    return 5
                case "u8":
                    return 6
                case "i16":
                    return 7
                case "u16":
                    return 8
                case "i32":
                    return 9
                case "u32":
                    return 10
                case "f32":
                    return 11
                case _:
                    return 0
        case _:
            return 0


def storage_kind(t: Ty) -> int:
    """The kind a new list of elements of type t is made with (NEWLIST)."""
    k = narrow_kind(t)
    return k if k != 0 else list_kind(t)


def elt_of(line: int, t: Ty) -> Ty:
    match base_ty(t):
        case TList(e) | TTupleOf(e):
            return e
        case TDictView("keys", k, _):
            return k
        case TDictView("values", _, v):
            return v
        case TDictView(_, k, v):
            return TTuple((k, v))
        case _:
            raise Unsupported("elements of this type in the VM", line)


def dict_kind(line: int, keys: bool, t: Ty) -> int:
    match base_ty(t):
        case TDict(k, v):
            return list_kind(k if keys else v)
        case _:
            raise Unsupported("the keys or values of this in the VM", line)


def is_flag(e: Enum) -> bool:
    return e.kind in ("flag", "int_flag")


def enum_of(g: Gen, t: Ty) -> Enum | None:
    """An enum the VM shows by its members (Enum, IntEnum, StrEnum: not a Flag, an int)."""
    match t:
        case TEnum(i):
            e = g.program.enums[i]
            return None if is_flag(e) else e
        case TLiteral(b, _):
            return enum_of(g, b)
        case _:
            return None


def flag_of(g: Gen, t: Ty) -> Enum | None:
    """A Flag (an int in registers, its bits): shown by its members' names."""
    match t:
        case TEnum(i):
            e = g.program.enums[i]
            return e if is_flag(e) else None
        case TLiteral(b, _):
            return flag_of(g, b)
        case _:
            return None


def fixed_width(t: Ty) -> int:
    """A fixed-width integer's code for the native fixed.op (0 i8 ... 7 u64), or -1."""
    match t:
        case TFixed(name):
            match name:
                case "i8":
                    return 0
                case "i16":
                    return 1
                case "i32":
                    return 2
                case "i64":
                    return 3
                case "u8":
                    return 4
                case "u16":
                    return 5
                case "u32":
                    return 6
                case "u64":
                    return 7
                case _:
                    return -1
        case _:
            return -1


def py_name(g: Gen, t: Ty) -> str:
    """A type's name as CPython names it."""
    match base_ty(t):
        case TInt():
            return "int"
        case TFloat():
            return "float"
        case TBool():
            return "bool"
        case TStr():
            return "str"
        case TNone():
            return "NoneType"
        case TList():
            return "list"
        case TDict():
            return "dict"
        case TTuple() | TTupleOf():
            return "tuple"
        case TFunc():
            return "function"
        case TClass(c):
            return g.program.classes[c].name
        case TOptional(e):
            return py_name(g, e) + " | NoneType"
        case _:
            raise NotPorted("this type's name")


# -- unions -------------------------------------------------------------------------------------


def union_member_ok(g: Gen, t: Ty) -> bool:
    """Whether an Any tells a union's member from the others (docs/design/microcontroller.md, 4.4)."""
    match t:
        case TInt() | TFloat() | TBool() | TNone() | TStr() | TList() | TDict() | TAny() | TSet() | TFrozenSet():
            return True
        case TUnion(ts) | TTuple(ts):
            return all(union_member_ok(g, u) for u in ts)
        case TOptional(e):
            return kind_of(e) == KR and union_member_ok(g, e)
        case TClass(c):
            return not g.program.classes[c].host
        case TEnum(i):
            return not is_flag(g.program.enums[i])
        case TTupleOf(e):
            return union_member_ok(g, e)
        case TVar():
            raise NotPorted("generic functions")
        case _:
            return False


def union_ok(g: Gen, t: Ty) -> bool:
    match t:
        case TUnion(ts):
            return all(union_member_ok(g, u) for u in ts)
        case _:
            return False


def typed_inside(g: Gen, t: Ty) -> bool:
    """Whether a value of type t, held as an Any, holds words that only their type explains."""
    match t:
        case TDict(_, v) if is_adict(t):
            return typed_inside(g, v)
        case TDict():
            return True
        case TList(e):
            return typed_word(g, e) or typed_inside(g, e)
        case TTupleOf(e) | TOptional(e):
            return typed_inside(g, e)
        case TTuple(ts) | TUnion(ts):
            return any(typed_inside(g, u) for u in ts)
        case _:
            return False


def typed_word(g: Gen, t: Ty) -> bool:
    """Whether an element of type t is such a word itself."""
    if enum_of(g, t) is not None or flag_of(g, t) is not None:
        return True
    match base_ty(t):
        case TTuple() | TTupleOf():
            return True
        case TOptional(e):
            return typed_word(g, e)
        case _:
            return False


# -- the descriptors --------------------------------------------------------------------------------


def commas(ns: list[int]) -> str:
    return ",".join([str(n) for n in ns])


def tuple_desc(g: Gen, ts: list[int]) -> int:
    return g.image.add_type("t" + commas(ts), [9, len(ts)] + ts)


def enum_desc(g: Gen, e: Enum, line: int) -> int:
    im = g.image
    strs = any(isinstance(v, str) for _, v in e.members)
    if is_flag(e):
        kind = 32 | (64 if e.kind == "int_flag" else 0)
    else:
        if strs and any(isinstance(v, int) for _, v in e.members):
            raise Unsupported("an enum of int and str values in the VM", line)
        kind = (1 if e.kind == "int_enum" else 2 if e.kind == "str_enum" else 0) | (16 if strs else 0)
    # (in the OCaml's order of evaluation, from the last part to the first)
    own_repr = 0 if e.own_repr is None else im.funcrefs.intern(f"{e.own_repr.module}.{e.own_repr.name}") + 1
    own_str = 0 if e.own_str is None else im.funcrefs.intern(f"{e.own_str.module}.{e.own_str.name}") + 1
    members: list[int] = []
    for name, value in e.members:
        v = im.int_const(value) if isinstance(value, int) else im.str_const(value.encode("utf-8"))
        members.append(im.str_const(name.encode("utf-8")))
        members.append(v)
    n = im.str_const(e.name.encode("utf-8"))
    key = f"E{n},{kind},{own_str},{own_repr}:{commas(members)}"
    return im.add_type(key, [15, n, kind, len(e.members)] + members + [own_str, own_repr])


def type_index(g: Gen, t: Ty, line: int) -> int:
    known = g.type_ids.get(t)
    if known is not None:
        return known
    i = describe(g, t, line)
    g.type_ids[t] = i
    return i


def describe(g: Gen, raw: Ty, line: int) -> int:
    im = g.image
    t = base_ty(raw)
    if is_adict(raw) and typed_inside(g, raw):
        return any_of(g, [raw], line)
    enum = flag_of(g, raw)
    if enum is None:
        enum = enum_of(g, raw)
    if enum is not None:
        return enum_desc(g, enum, line)
    match t:
        case TInt():
            return im.add_type("i", [0])
        case TFloat():
            return im.add_type("f", [1])
        case TBool():
            return im.add_type("b", [2])
        case TNone():
            return im.add_type("n", [3])
        case TStr():
            return im.add_type("s", [4])
        case TList(e):
            narrow = narrow_kind(e)
            i = type_index(g, e, line)
            return im.add_type(f"l{i}" if narrow == 0 else f"l{i}/{narrow}", [5, i], narrow)
        case TTupleOf(e):
            i = type_index(g, e, line)
            return im.add_type(f"T{i}", [14, i])
        case TDict(k, v):
            # (the OCaml's order of evaluation: the values' type first)
            vi = type_index(g, v, line)
            ki = type_index(g, k, line)
            return im.add_type(f"d{ki},{vi}", [6, ki, vi])
        case TTuple(ts):
            return tuple_desc(g, [type_index(g, u, line) for u in ts])
        case TOptional(e):
            i = type_index(g, e, line)
            return im.add_type(f"o{i}", [8, i])
        case TClass(c):
            return class_desc(g, g.program.classes[c])
        case TType() | TPlain("exception_type"):
            return im.add_type("y", [17])
        case TDictView(m, k, v) if not is_adict(TDict(k, v)):
            i = type_index(g, TDict(k, v), line)
            mode = 0 if m == "keys" else 1 if m == "values" else 2
            return im.add_type(f"v{i},{mode}", [16, i, mode])
        case TDictView("keys", k, _):
            i = type_index(g, k, line)
            return im.add_type(f"l{i}", [5, i], 0)
        case TDictView("values", _, v):
            i = type_index(g, v, line)
            return im.add_type(f"l{i}", [5, i], 0)
        case TDictView(_, k, v):
            i = type_index(g, TTuple((k, v)), line)
            return im.add_type(f"l{i}", [5, i], 0)
        case TIter() | TGen() | TCoro():
            return im.add_type("g", [11])
        case TFunc():
            return im.add_type("F", [12])
        case TAny() | TJob() | TBytes() | TByteArray() | TPlain("executor" | "traceback"):
            return im.add_type("a", [13])
        case TUnion(ts) if union_ok(g, t):
            return any_of(g, list(ts), line)
        case _:
            raise Unsupported("values of this type in the VM", line)


def class_desc(g: Gen, c: Cls) -> int:
    if c.builtin:
        return g.image.add_type("e", [10])
    k = classref(g, c)
    return g.image.add_type(f"c{k}", [7, k])


def flat_union(t: Ty, out: list[Ty]) -> None:
    match t:
        case TUnion(ts):
            for u in ts:
                flat_union(u, out)
        case TOptional(u):
            flat_union(u, out)
        case _:
            out.append(t)


def any_of(g: Gen, members: list[Ty], line: int) -> int:
    """An Any that holds one of `members`: the types of its lists, dicts and tuples (held as ones of
    Anys) where one has something typed inside, else any Any."""
    ts: list[Ty] = []
    for m in members:
        flat_union(m, ts)
    im = g.image
    if not any(typed_inside(g, t) for t in ts):
        return im.add_type("a", [13])
    out: list[int] = []
    for t in ts:
        match t:
            case TTuple(us):
                out.append(tuple_desc(g, [any_of(g, [u], line) for u in us]))
            case TTupleOf(u):
                i = any_of(g, [u], line)
                out.append(im.add_type(f"T{i}", [14, i]))
            case TDict(key, value) if is_adict(t):
                ki = any_of(g, [key], line)
                vi = any_of(g, [value], line)
                out.append(im.add_type(f"d{ki},{vi}", [6, ki, vi]))
            case TList() | TDict():
                out.append(type_index(g, t, line))
            case _:
                pass
    return im.add_type("A" + commas(out), [18, len(out)] + out)


def member_kind(g: Gen, m: Ty, line: int) -> int:
    """The type that ANYIS tests for a union's member m: a dict and a set held as Anys by their kind."""
    match m:
        case TDict() if is_adict(m):
            return g.image.add_type("k0", [19], 0)
        case TSet():
            return g.image.add_type("k1", [19], 1)
        case TFrozenSet():
            return g.image.add_type("k2", [19], 2)
        case _:
            return type_index(g, m, line)


def tuple_type(g: Gen, t: Ty, line: int) -> int:
    """A tuple's type, for the collector (NEWTUP, DITEMS): all ones for one the table cannot hold."""
    try:
        return type_index(g, t, line)
    except Unsupported:
        return 0xFFFFFFFF


def items_type(g: Gen, t: Ty, line: int) -> int:
    match base_ty(t):
        case TDict(k, v):
            return tuple_type(g, TTuple((k, v)), line)
        case _:
            raise Unsupported("the items of this in the VM", line)


def global_index(g: Gen, v: Var, line: int) -> int:
    if v.module not in g.own_modules:
        raise Unsupported(f"{v.name} of the module {v.module} in the VM", line)
    ty = type_index(g, v.ty, line)
    return g.image.add_global(f"{v.module}.{v.name}", ty)


def class_link(g: Gen, c: Cls) -> str:
    if c.builtin:
        return c.name
    if c.host:
        raise NotPorted("hosts")
    d = c.origin
    if d is not None and len(c.targs) == 0:
        return f"{d.module}.{d.name}"  # a class's Self
    if d is not None or len(c.tparams) > 0:
        raise NotPorted("generic classes")
    return f"{c.module}.{c.name}"


def classref(g: Gen, c: Cls) -> int:
    return g.image.classrefs.intern(class_link(g, c))


# -- types as text, and as reflection has them ------------------------------------------------------------


def ty_name(g: Gen, t: Ty) -> str:
    """A type as the compiler's messages write it (Hir.ty_name)."""
    match t:
        case TInt():
            return "int"
        case TFloat():
            return "float"
        case TBool():
            return "bool"
        case TStr():
            return "str"
        case TBytes():
            return "bytes"
        case TByteArray():
            return "bytearray"
        case TNone():
            return "None"
        case TAny():
            return "Any"
        case TPlain(name):
            return {"executor": "InterpreterPoolExecutor", "exception_type": "type[BaseException]"}.get(name, "TracebackType")
        case TList(e):
            return f"list[{ty_name(g, e)}]"
        case TSet(e):
            return f"set[{ty_name(g, e)}]"
        case TFrozenSet(e):
            return f"frozenset[{ty_name(g, e)}]"
        case TOptional(e):
            return f"{ty_name(g, e)} | None"
        case TIter(e):
            return f"Iterator[{ty_name(g, e)}]"
        case TTupleOf(e):
            return f"tuple[{ty_name(g, e)}, ...]"
        case TTuple(ts):
            return f"tuple[{ty_names(g, ts)}]"
        case TUnion(ts):
            return " | ".join([ty_name(g, u) for u in ts])
        case TDict(key, value):
            return f"dict[{ty_name(g, key)}, {ty_name(g, value)}]"
        case TDictView(view, key, value):
            return f"dict_{view}[{ty_name(g, key)}, {ty_name(g, value)}]"
        case TClass(i):
            c = g.program.classes[i]
            d = c.origin
            if c.is_self:
                return "Self"
            if d is not None:
                return f"{d.name}[{ty_names(g, tuple(c.targs))}]"
            return c.name if len(c.tparams) == 0 else f"{c.name}[{', '.join(c.tparams)}]"
        case TEnum(i):
            return g.program.enums[i].name
        case TFixed(name):
            return name
        case TFunc(ps, r):
            return f"Callable[[{ty_names(g, ps)}], {ty_name(g, r)}]"
        case TGen(y, s, r):
            return f"Generator[{ty_name(g, y)}, {ty_name(g, s)}, {ty_name(g, r)}]"
        case TCoro(r):
            return f"Coroutine[None, None, {ty_name(g, r)}]"
        case TJob(r):
            return f"Future[{ty_name(g, r)}]"
        case TVar(name):
            proto = g.program.protocols.get(name)
            return name.split("'")[0] if proto is None else proto.name
        case TType(e):
            return f"type[{ty_name(g, e)}]"
        case TLiteral(_, ()):
            return "Never"
        case TLiteral(b, values):
            return f"Literal[{', '.join([literal_name(g, b, v) for v in values])}]"


def ty_names(g: Gen, ts: tuple[Ty, ...]) -> str:
    return ", ".join([ty_name(g, t) for t in ts])


def literal_name(g: Gen, b: Ty, value: str) -> str:
    kind, _, text = value.partition(" ")
    if kind == "str":
        return "'" + "".join([escaped(ch) for ch in text]) + "'"
    match b:
        case TEnum(i) if kind == "enum":
            e = g.program.enums[i]
            return f"{e.name}.{e.members[int(text)][0]}"
        case _:
            return text


def escaped(ch: str) -> str:
    """As OCaml's String.escaped writes it, a byte at a time."""
    if ch in '\\"':
        return "\\" + ch
    if ch == "\n":
        return "\\n"
    if ch == "\t":
        return "\\t"
    if ch == "\r":
        return "\\r"
    if ch == "\b":
        return "\\b"
    if " " <= ch <= "~":
        return ch
    return "".join([f"\\{x:03d}" for x in ch.encode("utf-8")])


KINDS = [
    "NONE",
    "BOOL",
    "INT",
    "FLOAT",
    "STR",
    "FIXED",
    "ENUM",
    "CLASS",
    "VALUE",
    "LIST",
    "DICT",
    "SET",
    "TUPLE",
    "TYPE",
    "FUNCTION",
    "ANY",
]


def reflect_kind(g: Gen, t: Ty) -> tuple[int, bool, bool]:
    """reflect.Kind's position of a field's type, whether it may be None, and whether it is opaque (a field that
    reflection reads by name)."""
    name = "ANY"
    opaque = False
    match t:
        case TOptional(e):
            kind, _, hidden = reflect_kind(g, e)
            return (kind, True, hidden)
        case TUnion((e, TNone())) | TUnion((TNone(), e)):
            return (reflect_kind(g, e)[0], True, True)
        case TLiteral(b, _):
            return reflect_kind(g, b)
        case TNone():
            name = "NONE"
        case TBool():
            name = "BOOL"
        case TInt():
            name = "INT"
        case TFloat():
            name = "FLOAT"
        case TStr():
            name = "STR"
        case TFixed():
            name = "FIXED"
        case TEnum():
            name = "ENUM"
        case TClass(i):
            c = g.program.classes[i]
            d = c if c.origin is None else c.origin
            if c.value:
                name = "VALUE"
            elif d.kind == "typed_dict":
                name = "DICT"
            else:
                name = "CLASS"
            opaque = name != "CLASS" or d.kind == "protocol" or c.host or c.builtin or (c.origin is not None and not c.is_self)
        case TList(e):
            name = "LIST"
            opaque = e != ANY
        case TDict(k, v):
            name = "DICT"
            opaque = k != STR or v != ANY
        case TSet() | TFrozenSet():
            name = "SET"
            opaque = True
        case TTuple() | TTupleOf():
            name = "TUPLE"
            opaque = True
        case TFunc():
            name = "FUNCTION"
            opaque = True
        case TType():
            name = "TYPE"
            opaque = True
        case TAny():
            pass
        case _:
            opaque = True
    return (KINDS.index(name), False, opaque)
