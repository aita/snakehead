# SPDX-License-Identifier: MIT
"""How the VM holds a value of each type (vmgen.ml, "types"): registers' and lists' kinds, and the types'
descriptors in the image. Gen is what the generation of one program knows."""

from __future__ import annotations

from dataclasses import dataclass, replace

from base.not_ported import NotPorted
from hir import type_names
from hir.hir import (
    Cls,
    Enum,
    Func,
    Meth,
    Program,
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
    generic_of,
    or_none,
)
from semantic.defassign import unbound_reads
from semantic.let_go import LetGo
from semantic.qualname import qualnames
from semantic.texts import Texts
from vm.image import Image, Unsupported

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


# While a generic function's, method's or class's instance is compiled, each type parameter's argument (the types
# of a body are the generic's own). Gen.enter() sets it; nothing outside an instance has any.
BOUND: dict[str, Ty] = {}

# The dicts of strs or of ints that dynamic code holds too, by their types: each is a dict of dynamic code, as one of
# other keys, in the whole image, since the words of a typed one have no tags for it to read (vmgen.dicts_shared)
SHARED: dict[Ty, bool] = {}


@dataclass(eq=False)
class FuncInstance:
    link: str
    func: Func
    body: Func  # the combination of its constrained arguments, checked again with them, or func itself
    targs: list[Ty]


@dataclass(eq=False)
class MethInstance:
    link: str
    meth: Meth
    body: Meth
    owner: Cls
    targs: list[Ty]


@dataclass(eq=False)
class ClosureInstance:
    link: str
    func: Func
    bound: dict[str, Ty]
    file: str


@dataclass(eq=False)
class ClassInstance:
    cls: Cls


# An instance something names, compiled after the program's own functions
Pending = FuncInstance | MethInstance | ClosureInstance | ClassInstance


@dataclass(eq=False)
class Saved:
    bound: dict[str, Ty]
    type_ids: dict[Ty, int]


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
        self.dynamic_modules = {m.name: m.dynamic for m in p.modules}
        self.tracked: dict[int, bool] = {}  # vm_layout.family_tracked()'s
        self.tracked_known = False
        self.texts = Texts(p)
        self.let_go = LetGo(p)
        self.closures: dict[int, str] = {}  # each closure's __qualname__, by its index
        for m in p.modules:
            if len(m.closures) > 0 or len(m.method_closures) > 0:
                qualnames(m, self.closures)
        self.unbound = unbound_reads(p)  # dynamic code's reads that may come before an assignment
        self.requested: dict[str, bool] = {}  # the instances asked for, by their links
        self.pending: list[Pending] = []
        self.instances: dict[tuple[int, tuple[Ty, ...]], Cls] = {}  # the generic classes' instances
        for c in p.classes:
            d = c.origin
            if d is not None and not c.is_self:
                self.instances[(d.index, tuple(c.targs))] = c
        self.cur_self: Cls | None = None  # the class of the method being compiled
        self.files: dict[str, str] = {}  # each module's
        self.cur_file = ""

    def enter(self, bound: dict[str, Ty]) -> Saved:
        """What follows is in an instance with these type arguments, until leave(): with its own answers of
        type_index(), whose types name the type parameters."""
        saved = Saved(dict(BOUND), self.type_ids)
        BOUND.clear()
        BOUND.update(bound)
        self.type_ids = {}
        return saved

    def leave(self, saved: Saved) -> None:
        BOUND.clear()
        BOUND.update(saved.bound)
        self.type_ids = saved.type_ids


def bound_type(name: str) -> Ty | None:
    """A type parameter's argument; None: it has none here (or another type parameter)."""
    t = BOUND.get(name, TVar(name))
    match t:
        case TVar():
            return None
        case _:
            return t


def generic_class(c: Cls) -> bool:
    return not c.builtin and len(generic_of(c).tparams) > 0


def has_tvar(g: Gen, t: Ty) -> bool:
    match t:
        case TVar():
            return True
        case TClass(i):
            c = g.program.classes[i]
            return len(c.tparams) > 0 if c.origin is None else any(has_tvar(g, u) for u in c.targs)
        case _:
            return any(has_tvar(g, u) for u in type_parts(t))


def type_parts(t: Ty) -> list[Ty]:
    """The types directly inside a type (not a class's arguments)."""
    match t:
        case TList(e) | TSet(e) | TFrozenSet(e) | TOptional(e) | TIter(e) | TTupleOf(e) | TCoro(e) | TJob(e) | TType(e):
            return [e]
        case TTuple(ts) | TUnion(ts):
            return list(ts)
        case TDict(a, b) | TDictView(_, a, b):
            return [a, b]
        case TFunc(ps, r):
            parts = list(ps)
            parts.append(r)
            return parts
        case TGen(a, b, last):
            return [a, b, last]
        case _:
            return []


def type_depth(g: Gen, t: Ty) -> int:
    """How deep the types in t nest (list[list[int]]: 2), a class's type arguments too."""
    match t:
        case TClass(i):
            inner = g.program.classes[i].targs
        case _:
            inner = type_parts(t)
    depth = 0
    for u in inner:
        depth = max(depth, 1 + type_depth(g, u))
    return depth


def resolve(g: Gen, t: Ty, ask: bool = True) -> Ty:
    """A type with the type parameters in it replaced, a generic class's instance by its instance for the
    arguments. (Where a type has several parts, in the OCaml's order of evaluation: an instance is asked for as
    it is met; ask=False only names it.)"""
    match t:
        case TInt() | TStr() | TBool() | TFloat() | TNone() | TAny():
            return t
        case TVar(name):
            return BOUND.get(name, t)
        case TClass(i):
            c = g.program.classes[i]
            if not generic_class(c):
                return t
            if ask:
                return TClass(inst(g, c).index)
            d = c.origin
            return t if d is None or c.is_self else TClass(instantiate(g, d, [resolve(g, u, ask) for u in c.targs]).index)
        case TList(e):
            return TList(resolve(g, e, ask))
        case TSet(e):
            return TSet(resolve(g, e, ask))
        case TFrozenSet(e):
            return TFrozenSet(resolve(g, e, ask))
        case TOptional(e, maybe):
            return TOptional(resolve(g, e, ask), maybe)
        case TIter(e):
            return TIter(resolve(g, e, ask))
        case TTupleOf(e):
            return TTupleOf(resolve(g, e, ask))
        case TCoro(e):
            return TCoro(resolve(g, e, ask))
        case TJob(e):
            return TJob(resolve(g, e, ask))
        case TType(e):
            return TType(resolve(g, e, ask))
        case TTuple(ts):
            return TTuple(tuple([resolve(g, u, ask) for u in ts]))
        case TUnion(ts, maybe) if len(ts) == 2 and ts[1] == TNone():
            u = resolve(g, ts[0], ask)
            return t if u == ts[0] else or_none(u, isinstance(u, TClass) and g.program.classes[u.cls].value, maybe)
        case TUnion(ts, maybe):
            return TUnion(tuple([resolve(g, u, ask) for u in ts]), maybe)
        case TDict(k, v):
            value = resolve(g, v, ask)
            return TDict(resolve(g, k, ask), value)
        case TDictView(view, k, v):
            value = resolve(g, v, ask)
            return TDictView(view, resolve(g, k, ask), value)
        case TFunc(ps, r):
            result = resolve(g, r, ask)
            return TFunc(tuple([resolve(g, u, ask) for u in ps]), result)
        case TGen(y, s, r):
            result = resolve(g, r, ask)
            sends = resolve(g, s, ask)
            return TGen(resolve(g, y, ask), sends, result)
        case _:
            return t


def inst(g: Gen, c: Cls) -> Cls:
    """The instance a class (or the generic class itself, in its own methods) names here: its type arguments
    resolved. The image has a class for each, compiled when something first names it."""
    if not generic_class(c):
        return c
    d = generic_of(c)
    args = [resolve(g, TVar(n)) for n in d.tparams] if c.origin is None or c.is_self else [resolve(g, t) for t in c.targs]
    line = c.loc[0]
    if any(has_tvar(g, t) for t in args):
        raise Unsupported(f"objects of the generic class {d.name} outside its instances", line)
    # every method of an instance is compiled, called or not: one that names a larger instance (def
    # wrap(self) -> Box[list[T]]) asks for them with no end
    if any(type_depth(g, t) > 10 for t in args):
        raise Unsupported(f"the generic class {d.name}, a method of which names an instance of a larger type", line)
    i = instantiate(g, d, args)
    link = class_link(g, i)
    if link not in g.requested:
        g.requested[link] = True
        g.pending.append(ClassInstance(i))
    return i


def instantiate(g: Gen, d: Cls, args: list[Ty]) -> Cls:
    key = (d.index, tuple(args))
    known = g.instances.get(key)
    if known is not None:
        return known
    made = replace(d, index=len(g.program.classes), targs=args, origin=d, fields=[], methods=[], tparams=[])
    g.program.classes.append(made)
    g.instances[key] = made
    b = d.base
    if b is not None and b.origin is not None:
        saved = g.enter({n: t for n, t in zip(d.tparams, args)})
        made.base = instantiate(g, b.origin, [resolve(g, t, False) for t in b.targs])
        g.leave(saved)
    return made


def in_instance(g: Gen, i: Cls) -> Saved:
    """The type parameters of instance i's generic class bound to its arguments, until leave()."""
    d = i.origin
    return g.enter(BOUND if d is None else {n: t for n, t in zip(d.tparams, i.targs)})


def base_of(g: Gen, c: Cls) -> Cls | None:
    """A class's base: of an instance, the base its generic class names, in the instance's arguments."""
    b = c.base
    if b is None or not generic_class(b):
        return b
    if c.origin is None:
        return inst(g, b)
    saved = in_instance(g, c)
    try:
        return inst(g, b)
    finally:
        g.leave(saved)


def request_func(g: Gen, line: int, f: Func, targs: list[Ty], link: str) -> str:
    """The link of a generic function's instance for these arguments."""
    name = instance_link(g, link, targs)
    if name not in g.requested:
        g.requested[name] = True
        body = f if len(f.instances) == 0 else combination(line, f.instances, constrained_args(f.constrained, targs))
        g.pending.append(FuncInstance(name, f, body, targs))
    return name


def request_meth(g: Gen, line: int, owner: Cls | None, m: Meth, targs: list[Ty], link: str) -> str:
    """And of a generic method's, on an object of the instance `owner` (None: its class is not generic)."""
    name = instance_link(g, link if owner is None else f"{class_link(g, owner)}.{m.name}", targs)
    if name not in g.requested:
        g.requested[name] = True
        body = m
        if len(m.instances) > 0:
            # (the key: a constrained class's arguments, then the method's own constrained ones)
            key: list[Ty] = []
            if owner is not None:
                key = constrained_args(generic_of(owner).constrained, owner.targs)
            body = combination(line, m.instances, key + constrained_args(m.constrained, targs))
        g.pending.append(MethInstance(name, m, body, m.cls if owner is None else owner, targs))
    return name


def request_closure(g: Gen, f: Func, link: str) -> str:
    """And of a closure of a generic function's instance, for the same arguments."""
    name = instance_link(g, link, list(BOUND.values()))
    if name not in g.requested:
        g.requested[name] = True
        g.pending.append(ClosureInstance(name, f, dict(BOUND), g.cur_file))
    return name


def instance_link(g: Gen, base: str, targs: list[Ty]) -> str:
    return f"{base}[{ty_names(g, tuple(targs))}]"


def constrained_args(constrained: list[bool], targs: list[Ty]) -> list[Ty]:
    return [t for t, c in zip(targs, constrained) if c]


def combination[T](line: int, instances: list[tuple[list[Ty], T]], key: list[Ty]) -> T:
    for targs, body in instances:
        if targs == key:
            return body
    raise Unsupported("this combination of a constrained generic's type arguments in the VM", line)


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
        case TDict(k, v) if not dict_typed(k, v):
            return ANY  # a dict of dynamic code: its keys and values Anys
        case TEnum():
            return INT
        case TVar(name):
            u = bound_type(name)
            return t if u is None else base_ty(u)
        case _:
            return t


def dict_key_ok(k: Ty) -> bool:
    """The keys a typed dict holds as they are (strs or ints); a dict of other keys is dynamic code's."""
    match base_ty(k):
        case TStr() | TInt() | TBool():
            return True
        case _:
            return False


def bound_in(t: Ty) -> Ty:
    """A type with the type parameters in it replaced, as far as a dict's in SHARED may have any."""
    match t:
        case TVar(name):
            return BOUND.get(name, t)
        case TList(e):
            return TList(bound_in(e))
        case TOptional(e, maybe):
            return TOptional(bound_in(e), maybe)
        case TTuple(ts):
            return TTuple(tuple([bound_in(u) for u in ts]))
        case TDict(k, v):
            return TDict(bound_in(k), bound_in(v))
        case _:
            return t


def dict_typed(k: Ty, v: Ty) -> bool:
    """Whether a dict of these is a typed one here."""
    return dict_key_ok(k) and (len(SHARED) == 0 or bound_in(TDict(k, v)) not in SHARED)


def is_adict(t: Ty) -> bool:
    match t:
        case TDict(k, v):
            return not dict_typed(k, v)
        case _:
            return False


def is_typed_dict(t: Ty) -> bool:
    match base_ty(t):
        case TDict():
            return not is_adict(t)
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
        case TVar(var):
            u = bound_type(var)
            return 0 if u is None else narrow_kind(u)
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
        case TVar(name):
            u = bound_type(name)
            return None if u is None else enum_of(g, u)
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
        case TVar(name):
            u = bound_type(name)
            return None if u is None else flag_of(g, u)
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
            return ty_name(g, base_ty(t))


# -- unions -------------------------------------------------------------------------------------


def union_member_ok(g: Gen, t: Ty) -> bool:
    """Whether an Any tells a union's member from the others (docs/design/microcontroller.md, 4.4)."""
    match t:
        case TInt() | TFloat() | TBool() | TNone() | TStr() | TList() | TDict() | TAny() | TSet() | TFrozenSet():
            return True
        case TBytes() | TByteArray() | TFunc():
            return True
        case TUnion(ts) | TTuple(ts):
            return all(union_member_ok(g, u) for u in ts)
        case TOptional(e):
            return kind_of(e) == KR and union_member_ok(g, e)
        case TClass(c):
            return not g.program.classes[c].host
        case TEnum(i):
            return not is_flag(g.program.enums[i])
        case TTupleOf(e) | TLiteral(e, _):
            return union_member_ok(g, e)
        case TVar(name):
            u = bound_type(name)
            return u is not None and union_member_ok(g, u)
        case _:
            return False


def union_ok(g: Gen, t: Ty) -> bool:
    match t:
        case TUnion(ts):
            return all(union_member_ok(g, u) for u in ts)
        case TVar(name):
            u = bound_type(name)
            return u is not None and union_ok(g, u)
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
        case TVar(name) if name in BOUND:
            r = resolve(g, t)
            return r != t and typed_inside(g, r)
        case _:
            return False


def untagged_dict(g: Gen, t: Ty) -> bool:
    """Whether a value of type t has a dict whose words have no tags, which dynamic code cannot read in the VM yet."""
    match t:
        case TDict(TStr(), TAny()):
            return False
        case TDict(_, v) if is_adict(t):
            return typed_inside(g, v) or typed_word(g, v)
        case TDict():
            return True
        case TList(e) | TTupleOf(e) | TOptional(e) | TSet(e) | TFrozenSet(e):
            return untagged_dict(g, e)
        case TTuple(ts) | TUnion(ts):
            return any(untagged_dict(g, u) for u in ts)
        case _:
            return False


def union_boxes(t: Ty) -> bool:
    """Whether a union holds its member t as another word than a t's own: a scalar's Any, a tuple of Anys."""
    match base_ty(t):
        case TTuple() | TTupleOf():
            return True
        case _:
            return kind_of(t) != KR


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


def twin_name(module: str) -> str:
    """The module that has the Enums of this one for dynamic code (Enum_twins.twin_cname)."""
    package, dot, last = module.rpartition(".")
    name = f"{package}{dot}_dyn_enums_{last}"
    while "__" in name:
        name = name.replace("__", "_")
    return name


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
    twin = 0
    if not is_flag(e) and any(m.name == twin_name(e.module) for m in g.program.modules):
        # what dynamic code's members of a typed module's Enum are known by (Enum_twins)
        twin = im.str_const(f"{e.module}.{e.name}".encode("utf-8")) + 1
    own_repr = 0 if e.own_repr is None else im.funcrefs.intern(f"{e.own_repr.module}.{e.own_repr.name}") + 1
    own_str = 0 if e.own_str is None else im.funcrefs.intern(f"{e.own_str.module}.{e.own_str.name}") + 1
    members: list[int] = []
    for name, value in e.members:
        v = im.int_const(value) if isinstance(value, int) else im.str_const(value.encode("utf-8"))
        members.append(im.str_const(name.encode("utf-8")))
        members.append(v)
    n = im.str_const(e.name.encode("utf-8"))
    key = f"E{n},{kind},{own_str},{own_repr},{twin}:{commas(members)}"
    return im.add_type(key, [15, n, kind, len(e.members)] + members + [own_str, own_repr, twin])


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
        case TBytes():
            return im.add_type("B1", [20], 1)
        case TByteArray():
            return im.add_type("B2", [20], 2)
        case TArray(item):
            return im.add_type("B3" if item == TInt() else "B4", [20], 3 if item == TInt() else 4)
        case TAny() | TJob() | TPlain("executor" | "traceback"):
            return im.add_type("a", [13])
        case TUnion(ts) if union_ok(g, t):
            return any_of(g, list(ts), line)
        case _:
            raise Unsupported("values of this type in the VM", line)


def class_desc(g: Gen, c: Cls) -> int:
    if c.builtin:
        return g.image.add_type("e", [10])
    if c.host and c.cpp.startswith("snakehead::ffi::"):
        return g.image.add_type("a", [13])  # (a host's object, which an Any word holds as it is)
    k = classref(g, c)
    return g.image.add_type(f"c{k}", [7, k])


def flat_union(g: Gen, t: Ty, out: list[Ty]) -> None:
    match t:
        case TUnion(ts):
            for u in ts:
                flat_union(g, u, out)
        case TOptional(u):
            flat_union(g, u, out)
        case TVar(name) if name in BOUND and resolve(g, t) != t:
            flat_union(g, resolve(g, t), out)
        case _:
            out.append(t)


def is_typed_list(t: Ty) -> bool:
    match t:
        case TList(e):
            return base_ty(e) != ANY
        case _:
            return False


def any_of(g: Gen, members: list[Ty], line: int) -> int:
    """An Any that holds one of `members`: the types of its lists, dicts and tuples (held as ones of
    Anys) where one has something typed inside or is a typed list, else any Any."""
    ts: list[Ty] = []
    for m in members:
        flat_union(g, m, ts)
    im = g.image
    if not any(typed_inside(g, t) or is_typed_list(t) for t in ts):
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


def member_kind(g: Gen, named: Ty, line: int) -> int:
    """The type that ANYIS tests for a union's member: a dict and a set held as Anys by their kind."""
    m = named
    match named:
        case TVar(name):
            m = BOUND.get(name, named)
        case _:
            pass
    match m:
        case TDict() if is_adict(m):
            return g.image.add_type("k0", [19], 0)
        case TSet():
            return g.image.add_type("k1", [19], 1)
        case TFrozenSet():
            return g.image.add_type("k2", [19], 2)
        case _:
            return type_index(g, m, line)


def told(t: Ty) -> bool:
    """Whether the type in the image's table says all of t."""
    match t:
        case TList(e) | TTupleOf(e) | TOptional(e):
            return told(e)
        case TTuple(ts):
            return all(told(u) for u in ts)
        case TDict() | TSet() | TFrozenSet() | TUnion():
            return False
        case _:
            return True


def test_type(g: Gen, named: Ty, line: int) -> int:
    """The type that is_type(x, T) asks for (ANYIS's third form): a dict and a set are a tuple of their kind and the types in them."""
    t = named
    match named:
        case TVar(name):
            t = BOUND.get(name, named)
        case _:
            pass
    im = g.image
    if told(t):
        return type_index(g, t, line)
    match t:
        case TDict(k, v):
            d = im.add_type("k0", [19], 0)
            ki = test_type(g, k, line)
            return tuple_desc(g, [d, ki, test_type(g, v, line)])
        case TSet(e):
            d = im.add_type("k1", [19], 1)
            return tuple_desc(g, [d, test_type(g, e, line)])
        case TFrozenSet(e):
            d = im.add_type("k2", [19], 2)
            return tuple_desc(g, [d, test_type(g, e, line)])
        case TList(e):
            i = test_type(g, e, line)
            return im.add_type(f"l{i}", [5, i], 0)
        case TTupleOf(e):
            i = test_type(g, e, line)
            return im.add_type(f"T{i}", [14, i])
        case TTuple(ts):
            return tuple_desc(g, [test_type(g, u, line) for u in ts])
        case TOptional(e):
            i = test_type(g, e, line)
            return union_desc(g, [i, type_index(g, TNone(), line)])
        case TUnion(ts):
            return union_desc(g, [test_type(g, u, line) for u in ts])
        case _:
            return type_index(g, t, line)


def union_desc(g: Gen, ms: list[int]) -> int:
    return g.image.add_type("U" + commas(ms), [21, len(ms)] + ms)


def protocol_of(g: Gen, t: Ty) -> Cls | None:
    match base_ty(t):
        case TClass(i):
            c = g.program.classes[i]
            return c if generic_of(c).kind == "protocol" else None
        case _:
            return None


def param_flat(g: Gen, t: Ty, out: list[Ty]) -> None:
    """A union's members, with the None of its Optional ones."""
    match t:
        case TUnion(ts):
            for u in ts:
                param_flat(g, u, out)
        case TOptional(u):
            param_flat(g, u, out)
            out.append(TNone())
        case TVar(name) if name in BOUND and resolve(g, t) != t:
            param_flat(g, resolve(g, t), out)
        case _:
            out.append(t)


def is_opaque(g: Gen, t: Ty) -> bool:
    """A host's object, or any value: nothing to check."""
    match base_ty(t):
        case TAny() | TJob() | TArray() | TPlain("executor" | "traceback"):
            return True
        case TClass(i):
            c = g.program.classes[i]
            return c.host and not c.builtin
        case _:
            return False


def special_param(g: Gen, t: Ty) -> bool:
    match base_ty(t):
        case TUnion():
            return True
        case _:
            return protocol_of(g, t) is not None


def param_word(g: Gen, t: Ty, line: int) -> int:
    """1 + a parameter's type's index; 0: one dynamic code cannot pass."""
    try:
        return 1 + param_type(g, t, line)
    except Unsupported:
        return 0


def param_type(g: Gen, t: Ty, line: int) -> int:
    """The type of a function's parameter, which a call from dynamic code checks its argument against:
    of a union every member, and of a Protocol its members."""
    im = g.image
    p = protocol_of(g, t)
    if p is not None:
        return protocol_type(g, inst(g, p), line)
    match base_ty(t):
        case TUnion() if union_ok(g, t):
            ts: list[Ty] = []
            param_flat(g, base_ty(t), ts)
            if any(is_opaque(g, u) for u in ts):
                return type_index(g, t, line)
            ms = [param_type(g, u, line) if protocol_of(g, u) is not None else member_kind(g, u, line) for u in ts]
            return im.add_type("U" + commas(ms), [21, len(ms)] + ms)
        case TOptional(e) if special_param(g, e):
            i = param_type(g, e, line)
            return im.add_type(f"o{i}", [8, i])
        case TTupleOf(e) if special_param(g, e):
            i = param_type(g, e, line)
            return im.add_type(f"T{i}", [14, i])
        case _:
            return type_index(g, t, line)


def protocol_type(g: Gen, c: Cls, line: int) -> int:
    """A Protocol: its name, then a field's name, 0 and its type, a method's name, how many parameters
    and 1 (2^31 for a property, which a field gives too), its result's type and theirs."""
    im = g.image
    n = im.str_const(c.name.encode("utf-8"))
    ms: list[int] = []
    for f in c.fields:
        ms += [im.str_const(f.name.encode("utf-8")), 0]
        ms.append(result_word(g, f.ty, line))
    for m in c.methods:
        ms += [im.str_const(m.name.encode("utf-8")), 1 << 31 if m.user_property else len(m.params) + 1]
        ms.append(result_word(g, m.result, line))
        for q in m.params:
            ms.append(param_word(g, q.var.ty, line))
    return im.add_type(f"P{n}:{commas(ms)}", [22, n, len(ms)] + ms)


def result_word(g: Gen, t: Ty, line: int) -> int:
    try:
        return 1 + type_index(g, t, line)
    except Unsupported:
        return 0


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
    if c.host and c.cpp.startswith("snakehead::ffi::"):
        return "host:" + c.cpp  # a cdata of stdlib/'s own C functions
    if c.host:
        raise NotPorted("hosts")
    d = c.origin
    if d is not None and len(c.targs) == 0:
        return f"{d.module}.{d.name}"  # a class's Self
    if d is not None:
        return f"{d.module}.{d.name}[{ty_names(g, tuple(c.targs))}]"
    return f"{c.module}.{c.name}"


def classref(g: Gen, c: Cls) -> int:
    return g.image.classrefs.intern(class_link(g, inst(g, c)))


# -- types as text, and as reflection has them ------------------------------------------------------------


def ty_name(g: Gen, t: Ty) -> str:
    return type_names.ty_name(g.program, t)


def ty_names(g: Gen, ts: tuple[Ty, ...]) -> str:
    return type_names.ty_names(g.program, ts)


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
