# SPDX-License-Identifier: MIT
"""The classes' records in the image, and the __init__ a dataclass generates (vmgen.ml, "classes")."""

from __future__ import annotations

from dataclasses import dataclass

from hir.hir import (
    BoolTag,
    Call,
    CBuiltin,
    Cls,
    EnumTag,
    Expr,
    FieldRec,
    FloatLit,
    FloatTag,
    IntLit,
    IntTag,
    Leaf,
    Meth,
    NoneTag,
    Param,
    StrLit,
    StrTag,
    Tag,
    TClass,
    TDict,
    TEnum,
    Test,
    TFixed,
    TList,
    TNone,
    ToFloat,
    TOptional,
    TUnion,
    Ty,
    ValueTag,
    Var,
    Widen,
    find_method,
    generic_of,
    is_default_text,
)
from semantic.unset import vars_order
from syntax.made import written_name
from syntax.own_member import MARK
from vm.image import Unsupported, float_bits, text, u8, u32, ztext
from vm.vm_code import Code, Frame, emit_func
from vm.vm_expr import expr
from vm.vm_layout import (
    beside,
    chain,
    class_default_of,
    closed,
    dc_fields,
    dc_init_fields,
    dc_link,
    family_tracked,
    field_index,
    mlink,
    nearest_dataclass,
    refuse_hosts,
    tracked,
    vtable_names,
)
from vm.vm_ops import CALL, MOV, RET, RET0, SETF, SETFS
from vm.vm_types import (
    ANY,
    BOOL,
    FLOAT,
    INT,
    INT_MAX,
    INT_MIN,
    NONE,
    STR,
    Gen,
    base_of,
    base_ty,
    class_link,
    classref,
    in_instance,
    is_flag,
    reflect_kind,
    resolve,
    ty_name,
    type_index,
)

NO_TYPE = 0xFFFFFFFF


def compile_dc_init(g: Gen, file: str, c: Cls) -> None:
    """Its fields from the parameters, the others from their defaults, then __post_init__."""
    code = Code()
    line = c.loc[0]
    code.temp(line)
    inits = dc_init_fields(c)
    for _ in inits:
        code.temp(line)
    setf = SETFS if family_tracked(g, c) else SETF
    for i, f in enumerate(inits):
        if not f.init_var:
            code.abc(setf, 0, field_index(line, c, f.name), 1 + i)
    for f in generic_of(c).dfields:
        if not f.init:
            if f.factory is not None:
                r = expr(g, code, f.factory)
                code.abc(setf, 0, field_index(line, c, f.name), r)
            elif f.default is not None:
                # a default without init: CPython's class attribute, which __init__ leaves; stored, but
                # not recorded as set where the object records it (a read finds it as the default)
                r = expr(g, code, f.default)
                code.abc(SETF, 0, field_index(line, c, f.name), r)
    post = find_method(c, "__post_init__")
    if post is not None:
        # __post_init__(self, *the InitVars)
        given = [i for i, f in enumerate(inits) if f.init_var]
        base = code.temps(1 + len(given), line)
        code.abc(MOV, base, 0, 0)
        for j, i in enumerate(given):
            code.abc(MOV, base + 1 + j, 1 + i, 0)
        code.abc(CALL, base, 1 + len(given), 0)
        code.word(g.image.funcrefs.intern(mlink(g, c, post)))
    code.abc(RET0, 0, 0, 0)
    name = written_name(generic_of(c).name) + ".__init__"
    # its parameters' names and defaults, for dynamic code's calls of the class (a default_factory's value is none of
    # the image's constants: such a call must pass it)
    params: list[Param] = []
    if any(m.dynamic for m in g.program.modules):
        for f in inits:
            kind = "keyword_only" if f.keyword_only else "positional"
            var = Var(-1, f.ty, False, False, False, f.name)
            params.append(Param(f.name.removesuffix(MARK), f.ty, kind, f.default if f.factory is None else f.factory, var))
        # (... which this function of the image makes, a new one each call)
        for f in inits:
            if f.factory is not None:
                make = Code()
                make.abc(RET, expr(g, make, f.factory), 0, 0)
                emit_func(g, Frame(f"{class_link(g, c)}.__init__.$make_{f.name}", "$make", "$make", file, line, 0, [], f.ty), make)
    frame = Frame(class_link(g, c) + ".__init__", "__init__", name, file, line, 1 + len(inits), params, NONE)
    frame.types = [f.ty for f in inits]
    emit_func(g, frame, code)


# -- constants --------------------------------------------------------------------------------------------


def constant(g: Gen, x: Expr) -> tuple[int, Ty] | None:
    """A constant (1 + its index; 0: None) and its type, or None."""
    im = g.image
    match x.e:
        case Test("to_union", y) | Widen(y):
            return constant(g, y)
        case Call(CBuiltin(built), [y]) if built.op == "any_box":
            return constant(g, y)
        case ToFloat(Expr(e=IntLit(n))) if INT_MIN <= n <= INT_MAX:
            return (1 + im.float_const(float_bits(n)), FLOAT)
        case IntLit(n) if INT_MIN <= n <= INT_MAX:
            if base_ty(x.ty) == FLOAT:
                return (1 + im.float_const(float_bits(n)), FLOAT)
            return (1 + im.int_const(n), INT)
        case FloatLit(_, bits):
            return (1 + im.float_const(bits), FLOAT)
        case StrLit(_, data, False):
            return (1 + im.str_const(data), STR)
        case Leaf("bool", v):
            return (1 + im.int_const(v), BOOL)
        case Leaf("none"):
            return (0, NONE)
        case _:
            return None


def tag_value(g: Gen, b: bytearray, line: int, t: Tag) -> None:
    """A tag's or a metadata's value: 0, its constant and its type; or 1, a value struct's class, its type and its
    fields' values."""
    im = g.image
    k = 0
    ty: Ty = NONE
    match t:
        case IntTag(n):
            k = 1 + im.int_const(n)
            ty = INT
        case FloatTag(bits):
            k = 1 + im.float_const(int(bits, 16))
            ty = FLOAT
        case BoolTag(yes):
            k = 1 + im.int_const(1 if yes else 0)
            ty = BOOL
        case StrTag(s):
            k = 1 + im.str_const(s.encode("utf-8"))
            ty = STR
        case NoneTag():
            pass
        case EnumTag(i, member):
            e = g.program.enums[i]
            value: int | str = e.members[member][1] if is_flag(e) else member
            if isinstance(value, str):
                raise Unsupported("a Flag of str values in the VM", line)
            k = 1 + im.int_const(value)
            ty = TEnum(i)
        case ValueTag(c, values):
            u8(b, 1)
            u32(b, classref(g, c))
            u32(b, type_index(g, TClass(c.index), line))
            u32(b, len(values))
            for v in values:
                tag_value(g, b, line, v)
            return
    u8(b, 0)
    u32(b, k)
    u32(b, type_index(g, ty, line))


# -- a class's record ----------------------------------------------------------------------------------------


@dataclass
class Fact:
    """What reflect.set() asks of a field: its fixed width (0 i8 ... 7 u64, 8 f32, 9 f64; 255 none), whether its
    class body annotates it, its kind, whether it may be None (1) or is opaque (2), its type's text."""

    width: int
    annotated: bool
    kind: int
    options: int
    text: int


def typed_fields(g: Gen, c: Cls) -> list[tuple[str, int]]:
    # (in the OCaml's order of evaluation: the class's own, then its base's)
    saved = in_instance(g, c)
    try:
        own = [(f.name, type_index(g, resolve(g, f.ty), 0)) for f in generic_of(c).fields]
    finally:
        g.leave(saved)
    b = base_of(g, c)
    return own if b is None or b.builtin or b.host else typed_fields(g, b) + own


def carries_attrs(g: Gen, c: Cls) -> bool:
    """Whether its objects carry the attributes set after __init__, as those of a plain class of dynamic code do, in
    one more field: an Any, a dict of them once one is set."""
    k: Cls | None = c
    while k is not None and not k.builtin:
        o = generic_of(k)
        if g.dynamic_modules.get(k.module, False) and not (o.dataclass and (o.frozen or o.dslots)) and is_plain(k) and has_dict(k):
            return True
        k = k.base
    return False


def has_dict(c: Cls) -> bool:
    """Whether an object of c has a __dict__: a class above it, or it, says no slots (a Protocol and abc's ABC do)."""
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        bare = g.kind == "protocol" or (g.name == "ABC" and g.module == "abc")
        if g.host or g.builtin or not (g.dslots or bare):
            return True
        k = g.base
    return False


def is_plain(c: Cls) -> bool:
    """A class with none of the built-in ones above it but the exceptions."""
    k: Cls | None = c
    while k is not None:
        if k.builtin:
            return is_exception(k)
        k = k.base
    return True


def is_exception(c: Cls) -> bool:
    k: Cls | None = c
    while k is not None:
        if k.builtin and k.name == "BaseException":
            return True
        k = k.base
    return False


def class_fields(g: Gen, c: Cls) -> list[tuple[str, int]]:
    """The fields of its objects, then the hidden ones, each with its type."""
    line = c.loc[0]
    hidden: list[tuple[str, int]] = []
    if generic_of(c).kind == "typed_dict":
        hidden.append(("<keys>", type_index(g, TList(INT), line)))
    if tracked(c):
        hidden = [("<order>", type_index(g, TList(INT), line))] + hidden
    if carries_attrs(g, c):
        hidden = [("<attrs>", type_index(g, ANY, line))] + hidden
    fields = typed_fields(g, c) + hidden
    if tracked(c):
        for _ in range((len(fields) + 59) // 60):
            fields.append(("<set>", type_index(g, INT, line)))
    return fields


def without_none(t: Ty) -> Ty:
    match t:
        case TOptional(a):
            return a
        case TUnion((a, TNone())) | TUnion((TNone(), a)):
            return a
        case _:
            return t


def fact(g: Gen, c: Cls, f: FieldRec, ty: Ty) -> Fact:
    width = 255
    match ty:
        case TFixed(name):
            width = ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64"].index(name)
        case _:
            pass
    kind, may_be_none, opaque = reflect_kind(g, ty)
    shown = NO_TYPE
    decl = without_none(ty)
    match decl:
        case TList() | TDict():
            shown = g.image.str_const(ty_name(g, decl).encode("utf-8"))
        case _:
            pass
    annotated = c.dataclass and any(d.name == f.name for d in c.dfields)
    return Fact(width, annotated, kind, (1 if may_be_none else 0) | (2 if opaque else 0), shown)


def field_facts(g: Gen, c: Cls) -> list[Fact]:
    saved = in_instance(g, c)
    try:
        own = [fact(g, generic_of(c), f, resolve(g, f.ty)) for f in generic_of(c).fields]
    finally:
        g.leave(saved)
    b = base_of(g, c)
    return own if b is None or b.builtin or b.host else field_facts(g, b) + own


def image_method(c: Cls, name: str) -> Meth | None:
    """A method in the image: not a host's, a default text's (the VM finds it itself) or a generic one."""
    m = find_method(c, name)
    if m is None or m.host or is_default_text(m) or len(m.tparams) > 0:
        return None
    return m


def generated(c: Cls, name: str) -> Cls | None:
    """The dataclass whose generated __repr__, __eq__ or __hash__ objects of c have, unless a class below it has
    its own; one made with repr=False or eq=False inherits what the dataclass above it generated."""
    k: Cls | None = c
    while k is not None and not k.builtin:
        d = generic_of(k)
        if any(m.name == name for m in d.methods) and image_method(k, name) is not None:
            return None
        if d.dataclass and (d.drepr if name == "__repr__" else d.deq):
            return k
        k = k.base
    return None


def nearest_named_tuple(c: Cls) -> Cls | None:
    k: Cls | None = c
    while k is not None and not k.builtin:
        if generic_of(k).kind == "named_tuple":
            return k
        k = k.base
    return None


@dataclass
class Member:
    name: str
    kind: int  # 1 a method, 2 a ClassVar, 3 an InitVar or a field with a class default, 4 one without, 5 a property, 6 a static or class method, 9 a field that an object may lack
    value: tuple[int, Ty | None] | None  # (no type: the name of the __init__ that has it as its parameter's default)


def members_of(g: Gen, c: Cls) -> list[Member]:
    """Its other members' names, its bases' after its own."""
    out: list[Member] = []
    seen: dict[str, bool] = {}
    for k in chain(c):
        own: list[tuple[str, int, Expr | None]] = []
        for m in k.methods:
            if not m.name.startswith("__") and not m.name.startswith("$"):
                own.append((m.name, 5 if m.user_property else 6 if m.class_level else 1, None))
        for f in k.dfields:
            if f.init_var:
                own.append((f.name, 4 if f.default is None else 3, f.default))
        for v in k.class_vars:
            own.append((v.name, 2, v.value))
        for name, _ in k.class_values:
            moved = [v.value for v in k.class_vars if v.name == name]
            own.append((name, 2, moved[0] if len(moved) > 0 else None))
        for name, kind, x in own:
            value: tuple[int, Ty | None] | None = None
            found = None if x is None else constant(g, x)
            if found is not None:
                value = (found[0], found[1])
            if name not in seen:
                seen[name] = True
                out.append(Member(name, kind, value))
    return out


def class_value_of(g: Gen, c: Cls, f: FieldRec) -> tuple[int, Ty | None] | None:
    """What the class has of a field, its default: a constant, or the name of the __init__ that has it as its parameter's."""
    k = None if f.default is None else constant(g, f.default)
    if k is not None:
        return (k[0], k[1])
    for base in chain(c):
        d = generic_of(base)
        if d.dataclass and d.dinit is not None and any(x is f for x in dc_init_fields(d)):
            return (1 + g.image.str_const(dc_link(g, c, base).encode("utf-8")), None)
    return None


def default_constant(g: Gen, c: Cls, f: FieldRec) -> tuple[int, Ty | None]:
    """The constant, and its type where the field holds an Any, whose box is made of it."""
    d = f.default
    if d is not None:
        match d.e:
            case IntLit(n) | ToFloat(Expr(e=IntLit(n))) if base_ty(f.ty) == FLOAT:
                return (1 + g.image.float_const(float_bits(n)), None)
            case IntLit() | FloatLit() | StrLit(_, _, False) | Leaf("bool" | "none"):
                k = constant(g, d)
                if k is not None:
                    return (k[0], None)
            case Call(CBuiltin(built), [Expr(e=IntLit() | FloatLit() | StrLit(_, _, False) | Leaf("bool"))]) if built.op == "any_box":
                k = constant(g, d)
                if k is not None:
                    return (k[0], k[1])
            case _:
                pass
    raise Unsupported(f"the class default of {c.name}.{f.name} (not a constant) in the VM", c.loc[0])


def put_indices(b: bytearray, flags: int, ns: list[int]) -> None:
    u32(b, len(ns) | flags)
    for n in ns:
        u32(b, n)


def emit_class(g: Gen, c: Cls) -> None:
    refuse_hosts(c)
    line = c.loc[0]
    d = generic_of(c)
    if tracked(c) and any(not k.dataclass and any(f.default is not None for f in k.fields) for k in chain(c)):
        raise Unsupported("a class attribute of a class whose fields may not be set in the VM", line)
    b = bytearray()
    module = g.python_names.get(c.module, "")
    if module == "re._constants":
        module = "re"  # re.PatternError's own __module__
    text(b, class_link(g, c).encode("utf-8"))
    text(b, written_name(d.name).encode("utf-8"))
    text(b, ("__main__" if module == "" else module).encode("utf-8"))
    shown = written_name(c.name)
    text(b, (shown if module == "" else f"{module}.{shown}").encode("utf-8"))
    above = base_of(g, c)
    base_link = "" if above is None else class_link(g, above)
    text(b, base_link.encode("utf-8"))
    fields = class_fields(g, c)
    u32(b, len(fields))
    for name, ty in fields:
        ztext(b, (f"<{name}>" if beside(c, name) else name).encode("utf-8"))
        u32(b, ty)
    index: dict[str, int] = {}
    for i, (name, _) in enumerate(fields):
        if name not in index:
            index[name] = i

    def index_of(name: str) -> int:
        i = index.get(name)
        if i is None:
            raise Unsupported(f"the field {name} of {c.name}", line)
        return i

    repr_of = generated(c, "__repr__")
    eq_of = generated(c, "__eq__")
    # a NamedTuple with an __eq__ of its own, or one below it: a tuple of its fields all the same
    own_eq = nearest_named_tuple(c) if eq_of is None else None
    hashed = False
    if eq_of is not None:
        e = generic_of(eq_of)
        hashed = (e.dhash or e.kind == "named_tuple") and generated(c, "__hash__") is not None
    facts = field_facts(g, c)
    listing = nearest_dataclass(c)
    facts_needed = (listing is not None and g.dynamic_modules.get("_dyn_dataclasses", False)) or (
        g.program.reflects and (listing is not None or any(f.width != 255 or f.annotated for f in facts))
    )
    names = vars_order(d)
    ordered = sorted(names) == sorted([name for name, _ in fields if not name.startswith("<")])
    u8(
        b,
        (1 if repr_of is not None else 0)
        | (2 if eq_of is not None or own_eq is not None else 0)
        | (4 if closed(d) else 0)
        | (8 if any(k.dslots for k in chain(c)) else 0)
        | (16 if ordered else 0)
        | (32 if hashed else 0)
        | (64 if any(k.dataclass and k.frozen for k in chain(c)) else 0)
        | (128 if facts_needed else 0),
    )
    # the fields the generated __repr__ and __eq__ show and compare
    if repr_of is not None:
        put_indices(b, 0, [index_of(f.name) for f in dc_fields(repr_of) if f.in_repr])
    if eq_of is not None:
        order_flag = (1 << 30 if generic_of(eq_of).dorder else 0) | (1 << 29 if generic_of(eq_of).kind == "named_tuple" else 0)  # (for a comparison of dynamic code)
        put_indices(b, order_flag, [index_of(f.name) for f in dc_fields(eq_of) if f.in_compare])
    if own_eq is not None:
        put_indices(b, 3 << 28, [index_of(f.name) for f in dc_fields(own_eq)])
    if ordered:
        put_indices(b, 0, [index_of(name) for name in names])
    if facts_needed:
        put_facts(g, b, c, listing, facts, len(fields), index)
    members = [m for m in members_of(g, c) if not beside(c, m.name)]
    if any(m.dynamic for m in g.program.modules):
        # each field that the class itself has a default of
        named = {m.name for m in members}
        for name, _ in fields:
            f = None if name.startswith("<") or name in named or beside(c, name) else class_default_of(c, name, True)
            if f is not None:
                members.append(Member(name, 3, class_value_of(g, c, f)))
    if g.dynamic_modules.get("pickle", False):
        # ... and each that an object may lack
        lacking = {name for k in chain(c) for name in k.maybe_unset}
        for name, _ in fields:
            if name in lacking:
                members.append(Member(name, 9, None))
    u32(b, len(members))
    for m in members:
        text(b, m.name.encode("utf-8"))
        u8(b, m.kind)
        if m.kind == 2 or m.kind == 3:
            value = m.value
            if value is None:
                u32(b, 0)
                u32(b, NO_TYPE)
            else:
                u32(b, value[0])
                of = value[1]
                u32(b, NO_TYPE if of is None else type_index(g, of, line))
    # the class defaults a read of a field not set finds
    defaults: list[tuple[int, int, Ty | None]] = []
    if tracked(c):
        for name, _ in fields:
            f = None if name.startswith("<") else class_default_of(c, name)
            if f is not None:
                const, typed = default_constant(g, c, f)
                defaults.append((index_of(name), const, typed))
    u32(b, len(defaults))
    for i, k, of in defaults:
        u32(b, i)
        u32(b, k)
        u32(b, NO_TYPE if of is None else type_index(g, of, line))
    slots = vtable_names(c)
    u32(b, len(slots))
    for name in slots + ["__repr__", "__str__"]:
        meth = image_method(c, name)
        text(b, b"" if meth is None else mlink(g, c, meth).encode("utf-8"))
    g.image.classes.append((class_link(g, c), base_link, b))


def put_facts(
    g: Gen, b: bytearray, c: Cls, listing: Cls | None, facts: list[Fact], nfields: int, index: dict[str, int]
) -> None:
    """Reflection's facts: each field's, then fields()' list, the nearest dataclass's."""
    line = c.loc[0]
    u32(b, nfields)
    for i in range(nfields):
        f = facts[i] if i < len(facts) else Fact(255, False, reflect_kind(g, ANY)[0], 0, NO_TYPE)
        u8(b, f.width)
        u8(b, 1 if f.annotated else 0)
        u8(b, f.kind)
        u8(b, f.options)
        u32(b, f.text)
    listed = [] if listing is None else dc_fields(listing)
    u8(b, 0 if listing is None else 1)
    u32(b, len(listed))
    for x in listed:
        r = field_record(c, x.name)
        if r is None or x.name not in index:
            raise Unsupported(f"the field {x.name} of {c.name}", line)
        u32(b, index[x.name])
        u8(
            b,
            (1 if r.init else 0)
            | (2 if r.in_repr else 0)
            | (4 if r.in_compare else 0)
            | (16 if r.in_hash is None else 8 if r.in_hash else 0)
            | (32 if r.keyword_only else 0),
        )
        u32(b, len(r.tags))
        for t in r.tags:
            tag_value(g, b, line, t)
        u32(b, len(r.metadata))
        for entry in r.metadata:
            text(b, entry.name.encode("utf-8"))
            tag_value(g, b, line, entry.value)


def field_record(c: Cls, name: str) -> FieldRec | None:
    k: Cls | None = c
    while k is not None and not k.builtin:
        d = generic_of(k)
        for f in d.dfields + d.fields:
            if f.name == name and not f.init_var:
                return f
        k = k.base
    return None


def ordered_classes(cs: list[Cls]) -> list[Cls]:
    """Each class after its base."""
    known = {c.index: True for c in cs}
    seen: dict[int, bool] = {}
    out: list[Cls] = []

    def visit(c: Cls) -> None:
        if c.index not in seen:
            b = c.base
            if b is not None and b.index in known:
                visit(b)
            seen[c.index] = True
            out.append(c)

    for c in cs:
        visit(c)
    return out
