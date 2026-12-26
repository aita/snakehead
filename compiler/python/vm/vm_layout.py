# SPDX-License-Identifier: MIT
"""Classes as the VM lays them out (vmgen.ml, "fields and methods"; semantic/unset.ml): an object's fields, a
class's virtual methods, the names an image links them by, and which fields may be read before they are set."""

from __future__ import annotations

from base.not_ported import NotPorted
from hir.hir import (
    BaseInit,
    Call,
    Cls,
    CMethod,
    Expr,
    ExprStmt,
    FieldRec,
    Leaf,
    Meth,
    Program,
    SetField,
    Stmt,
    TClass,
    TOptional,
    Ty,
    find_method,
    generic_of,
    stmt_blocks,
)
from hir.private_names import NAMES
from hir.type_ops import field_owner
from syntax.own_member import MARK, MET, meet
from vm.image import Unsupported
from vm.vm_types import Gen, base_of, class_link, generic_class, inst


def script_base(c: Cls) -> Cls | None:
    """The class a class derives from, if it is one of the program's."""
    b = c.base
    return None if b is None or b.builtin or b.host else b


def chain(c: Cls) -> list[Cls]:
    """A class and the program's classes above it, from the bottom up."""
    out: list[Cls] = []
    k: Cls | None = generic_of(c)
    while k is not None:
        out.append(k)
        b = script_base(k)
        k = None if b is None else generic_of(b)
    return out


def all_fields(c: Cls) -> list[FieldRec]:
    """The fields of a class's objects in their layout, its bases' first."""
    out: list[FieldRec] = []
    for k in reversed(chain(c)):
        out.extend(k.fields)
    return out


def field_index(line: int, c: Cls, name: str) -> int:
    for i, f in enumerate(all_fields(c)):
        if f.name == name:
            return i
    raise Unsupported(f"the field {name} of {c.name}", line)


def vtable_names(c: Cls) -> list[str]:
    """Its methods' names, its bases' slots first (a generic method has none: each call names its instance)."""
    out: list[str] = []
    seen: dict[str, bool] = {}
    for k in reversed(chain(c)):
        own = [m.name for m in k.methods if len(m.tparams) == 0 and m.name not in seen]
        for name in own:
            out.append(name)
            seen[name] = True
    return out


def vslot(line: int, m: Meth) -> int:
    for i, name in enumerate(vtable_names(m.cls)):
        if name == m.name:
            return i
    raise Unsupported(f"the method {m.name}", line)


def refuse_hosts(c: Cls) -> None:
    """A host's class, or one below it: its objects are the glue's."""
    k: Cls | None = c
    while k is not None:
        if k.host:
            raise NotPorted("hosts")
        k = k.base


# -- links ----------------------------------------------------------------------------------------------


# The modules of the program that are stdlib/'s
STD: dict[str, bool] = {}


def note_std(p: Program) -> None:
    STD.clear()
    for m in p.modules:
        if m.path.replace("\\", "/").endswith((f"/stdlib/{m.name.replace('.', '/')}.py", f"/stdlib/{m.name.replace('.', '/')}/__init__.py")):
            STD[m.name] = True


def note_own(p: Program) -> None:
    """The members that the program has by the name of a private one of the standard library's."""
    MET.clear()
    for c in p.classes:
        for f in [*c.fields, *c.dfields]:
            meet(f.name)
        for m in c.methods:
            meet(m.name)
        for v in c.class_vars:
            meet(v.name)
        for name, _ in c.class_values:
            meet(name)


def is_ours(c: Cls, name: str) -> bool:
    """Whether a member of the class is a private one of our own standard library's, which CPython's class has not."""
    return name.startswith("_") and c.module in STD and name in NAMES.get(f"{c.module}.{generic_of(c).name}", "").split(" ")


def ours_at(c: Cls, owner: Cls, name: str) -> bool:
    """The same of a member that c has from the class owner: that says so, or a class between them (GzipFile has no _fp in CPython, LZMAFile has)."""
    c = generic_of(c)
    return is_ours(c, name) or (c is not generic_of(owner) and c.base is not None and ours_at(c.base, owner, name))


def beside(c: Cls, name: str) -> bool:
    """Whether what the class has by this name is not found by it: such a member, or one that the program has one of its own beside."""
    for own in (name + MARK, name):
        k = field_owner(c, own)
        if k is None:
            m = find_method(c, own)
            k = None if m is None else m.cls
        if k is not None:
            return own != name or ours_at(c, k, name)
    return False


def link_name(m: Meth) -> str:
    """A method's name in its link: one of our own is found by no text that a program has."""
    return f"<{m.name}>" if is_ours(m.cls, m.name) else m.name


def meth_link(m: Meth) -> str:
    g = generic_of(m.cls)
    return f"{m.cls.module}.{g.name}.{link_name(m)}"


def instance_above(g: Gen, c: Cls, generic: Cls) -> Cls:
    """The instance of a generic class in c's chain."""
    k: Cls | None = inst(g, c)
    while k is not None:
        if generic_of(k) is generic:
            return k
        k = base_of(g, k)
    return inst(g, generic)


def mlink(g: Gen, receiver: Cls, m: Meth) -> str:
    """The link of a method called on an object of class `receiver`: of a generic class's method, its instance's in
    the receiver's chain."""
    if not generic_class(m.cls):
        return meth_link(m)
    return f"{class_link(g, instance_above(g, receiver, generic_of(m.cls)))}.{link_name(m)}"


def link_on(g: Gen, x: Expr, m: Meth) -> str:
    c = class_of(g, x.ty)
    return meth_link(m) if c is None else mlink(g, c, m)


def dc_link(g: Gen, c: Cls, d: Cls) -> str:
    """The __init__ a dataclass d (in c's chain) generates, on an object of class c."""
    of = instance_above(g, c, generic_of(d)) if generic_class(d) else d
    return class_link(g, of) + ".__init__"


# -- fields that may not be set -----------------------------------------------------------------------------


def tracked(c: Cls) -> bool:
    """Whether its objects record which of their fields are set, and in which order: they have two more fields,
    "<set>" (ints of 60 bits, by the field's index) and "<order>" (a list of indices, as first set)."""
    return any(len(k.maybe_unset) > 0 for k in chain(c))


def family_tracked(g: Gen, c: Cls) -> bool:
    """Whether a write of a field of a c may be of such an object: a c, or of a class below it."""
    if not g.tracked_known:
        g.tracked_known = True
        for m in g.program.modules:
            for d in m.classes:
                if not d.host and tracked(d):
                    for k in chain(d):
                        g.tracked[k.index] = True
    return generic_of(c).index in g.tracked


def own_init(c: Cls) -> Meth | None:
    for m in generic_of(c).methods:
        if m.name == "__init__":
            return m
    return None


def is_self(x: Expr) -> bool:
    match x.e:
        case Leaf("self"):
            return True
        case _:
            return False


def is_base_init(s: Stmt) -> bool:
    """super().__init__(...), or a call of a base's __init__ on self."""
    match s.s:
        case BaseInit():
            return True
        case ExprStmt(Expr(e=Call(CMethod(m), args))):
            return m.name == "__init__" and len(args) > 0 and is_self(args[0])
        case _:
            return False


def has_table(c: Cls) -> bool:
    if any(f.name in c.object_values for f in c.fields):
        return False
    return not c.builtin and not c.host and len(c.tparams) == 0 and c.origin is None and c.kind in ("plain", "named_tuple")


def closed(c: Cls) -> bool:
    """Whether every attribute CPython would find is known: an absent name is its answer."""
    k: Cls | None = c
    while k is not None:
        if not has_table(k) or k.kind != "plain":
            return False
        k = k.base
    return True


class Names:
    """Names in the order they were first added."""

    def __init__(self) -> None:
        self.names: list[str] = []

    def add(self, name: str) -> None:
        if name not in self.names:
            self.names.append(name)

    def add_all(self, names: list[str]) -> None:
        for name in names:
            self.add(name)


class InitOrder:
    """The order in which making an object of a class first assigns its fields (Unset.vars_order)."""

    def __init__(self, c: Cls, nested: bool) -> None:
        self.cls = c
        self.nested = nested
        self.out = Names()

    def base_order(self) -> None:
        b = self.cls.base
        if b is not None:
            self.out.add_all(vars_order(b, self.nested))

    def inner(self, s: Stmt) -> None:
        """A statement below the top level: its base __init__ call and its writes of base fields."""
        match s.s:
            case SetField(o, _, _, f) if is_self(o) and all(x.name != f.name for x in self.cls.fields):
                self.out.add(f.name)
            case _:
                if is_base_init(s):
                    self.base_order()
                else:
                    self.blocks(s)

    def blocks(self, s: Stmt) -> None:
        for block in stmt_blocks(s):
            for t in block:
                self.inner(t)

    def body(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case SetField(o, _, _, f) if is_self(o):
                    self.out.add(f.name)
                case _:
                    if is_base_init(s):
                        self.base_order()
                    elif self.nested:
                        self.blocks(s)


def tabled_fields(c: Cls) -> list[str]:
    b = c.base
    above = tabled_fields(b) if b is not None and has_table(b) else []
    return above + [f.name for f in c.fields]


def vars_order(c: Cls, nested: bool = False) -> list[str]:
    m = own_init(c)
    if m is not None:
        order = InitOrder(c, nested)
        order.body(m.body)
        names = order.out.names
        if not nested and (c.skips_base_init or len(c.maybe_unset) > 0):
            # (a field no path of the construction sets comes last)
            every = tabled_fields(c)
            if len(names) < len(every):
                full = Names()
                full.add_all(vars_order(c, True))
                full.add_all(every)
                return full.names
        return names
    if c.dataclass:
        return [f.name for f in dc_fields(c)]
    b = c.base
    return vars_order(b, nested) if b is not None and has_table(b) else []


# -- dataclasses ------------------------------------------------------------------------------------------


def dc_fields(c: Cls) -> list[FieldRec]:
    return [f for f in generic_of(c).dfields if not f.init_var]


def dc_init_fields(c: Cls) -> list[FieldRec]:
    """The parameters of the __init__ a dataclass generates: the keyword-only ones last."""
    inits = [f for f in generic_of(c).dfields if f.init]
    return [f for f in inits if not f.keyword_only] + [f for f in inits if f.keyword_only]


def nearest_dataclass(c: Cls) -> Cls | None:
    k: Cls | None = c
    while k is not None and not k.builtin:
        if generic_of(k).dataclass:
            return k
        k = k.base
    return None


def ordered_by_fields(c: Cls) -> bool:
    """Whether its < is its fields' compared in order: an ordered dataclass's own, or a NamedTuple's."""
    if generic_of(c).kind == "named_tuple":
        return True
    d = nearest_dataclass(c)
    if d is None or not generic_of(d).dorder or not generic_of(d).deq:
        return False
    for name in ("__lt__", "__le__", "__gt__", "__ge__", "__eq__"):
        if find_method(c, name) is not None:
            return False
    return True


def class_default_of(c: Cls, name: str) -> FieldRec | None:
    """The class attribute a read of a field not set finds: the field record that holds the default."""
    for k in chain(c):
        for f in k.dfields:
            if f.name == name and not f.init_var:
                if not k.dataclass:
                    break
                if k.dslots:
                    return None
                b = k.base
                inherited = b is not None and any(h is f for h in generic_of(b).dfields)
                if not inherited and f.default is not None and f.factory is None:
                    return f
                break
    return None


def class_of(g: Gen, t: Ty) -> Cls | None:
    match t:
        case TClass(i) | TOptional(TClass(i)):
            return g.program.classes[i]
        case _:
            return None
