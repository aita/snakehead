# SPDX-License-Identifier: MIT
"""The fields that may be read before they are set, and the order vars() lists a class's fields in
(compiler/ocaml/src/semantic/unset.ml, where the rules are explained).

Not ported: the test of class patterns on such a field (pattern_reads), whose places are a table of the checker's
that the document does not have."""

from __future__ import annotations

from hir.hir import (
    AugField,
    BaseInit,
    Call,
    CCtor,
    CGeneric,
    Closure,
    Cls,
    CMethod,
    CSuper,
    Comp,
    Expr,
    ExprStmt,
    Field,
    FieldRec,
    If,
    Leaf,
    Meth,
    Program,
    Raise,
    Return,
    SetField,
    Stmt,
    TClass,
    TVar,
    Ty,
    With,
    children,
    find_method,
    generic_of,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from hir.type_ops import is_property
from syntax.pyast import Loc, SourceError

BITS = 64  # of a word of a class's set bits


def is_self(x: Expr) -> bool:
    match x.e:
        case Leaf("self"):
            return True
        case _:
            return False


def script_base(c: Cls) -> Cls | None:
    """The base of c that the program (or its library) has the source of."""
    b = generic_of(c).base
    return None if b is None or b.builtin or b.host else b


def own_init(c: Cls) -> Meth | None:
    for m in generic_of(c).methods:
        if m.name == "__init__":
            return m
    return None


def is_base_init(s: Stmt) -> bool:
    """The base's __init__ called from a class's: super().__init__(...), or on self."""
    match s.s:
        case BaseInit():
            return True
        case ExprStmt(Expr(Call(CMethod(m), args))) if m.name == "__init__" and len(args) > 0:
            return is_self(args[0])
        case _:
            return False


def runs_base_init(s: Stmt) -> bool:
    return is_base_init(s) or any(runs_base_init(t) for b in stmt_blocks(s) for t in b)


def has_return(s: Stmt) -> bool:
    return isinstance(s.s, Return) or any(has_return(t) for b in stmt_blocks(s) for t in b)


def field_set_on_self(s: Stmt) -> FieldRec | None:
    match s.s:
        case SetField(o, _, _, f) if is_self(o):
            return f
        case _:
            return None


def fields_set(s: Stmt) -> list[str]:
    """The fields of self that a statement assigns, in its blocks too, where they first come."""
    f = field_set_on_self(s)
    out: list[str] = []
    if f is not None:
        out.append(f.name)
    else:
        for b in stmt_blocks(s):
            for n in fields_set_in(b):
                add_name(out, n)
    return out


def fields_set_in(body: list[Stmt]) -> list[str]:
    out: list[str] = []
    for s in body:
        for n in fields_set(s):
            add_name(out, n)
    return out


def one_order(fresh: list[str], s: Stmt) -> bool:
    """Whether the paths through a statement that end in it assign the fields `fresh` in one order."""

    def set_in(b: list[Stmt]) -> list[str]:
        return [n for n in fields_set_in(b) if n in fresh]

    match s.s:
        case If(_, then, orelse):
            if not all(one_order(fresh, t) for t in then + orelse):
                return False
            raises = any(isinstance(t.s, Raise) for t in then + orelse)
            return raises or set_in(then) == set_in(orelse)
        case With(body=body):
            return all(one_order(fresh, t) for t in body)
        case _:
            return all(len(set_in(b)) == 0 for b in stmt_blocks(s))


def add_assigned(body: list[Stmt], out: dict[str, bool]) -> None:
    """The fields of self a body assigns anywhere."""
    for s in body:
        match s.s:
            case SetField(o, _, _, f) if is_self(o):
                out[f.name] = True
            case AugField(o, g) if is_self(o):
                out[g.name] = True
            case _:
                pass
        for b in sub_blocks(s):
            add_assigned(b, out)


def own_field(g: Cls, name: str) -> FieldRec | None:
    for f in g.fields:
        if f.name == name:
            return f
    return None


def dataclass_field(g: Cls, name: str) -> FieldRec | None:
    for f in g.dfields:
        if f.name == name and not f.init_var:
            return f
    return None


def field_owner(c: Cls, name: str) -> Cls | None:
    """The class that declares the field (one of a base is its base's)."""
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        if own_field(g, name) is not None:
            return g
        k = script_base(g)
    return None


def bit_owner(c: Cls, name: str) -> Cls | None:
    """The class that declares the field, where it has a set bit."""
    g = field_owner(c, name)
    return g if g is not None and name in g.maybe_unset else None


def constant_default(f: FieldRec) -> bool:
    return f.default is not None and f.factory is None


def class_default(c: Cls, name: str) -> FieldRec | None:
    """The class attribute a read of the field finds on an object whose class is c: the record that has the default."""
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        f = dataclass_field(g, name)
        if f is not None and g.dataclass:
            if g.dslots:
                return None
            inherited = g.base is not None and any(h is f for h in generic_of(g.base).dfields)
            if not inherited and constant_default(f):
                return f
        k = script_base(g)
    return None


def class_attribute_only(c: Cls, name: str) -> bool:
    """A dataclass's field(init=False) with a constant default, which is in an object's __dict__ only once assigned."""
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        f = dataclass_field(g, name)
        if f is not None and g.dataclass:
            return not f.init and constant_default(f)
        k = script_base(g)
    return False


def chain(c: Cls) -> list[Cls]:
    """c and the classes above it, each the generic class, bottom up."""
    out: list[Cls] = []
    k: Cls | None = c
    while k is not None:
        g = generic_of(k)
        out.append(g)
        k = script_base(g)
    return out


def layout_size(c: Cls) -> int:
    return sum([len(k.fields) for k in chain(c)])


def layout_index(c: Cls, name: str) -> int | None:
    """The field's place in the record of the order of assignment: after those of the classes above its own."""
    g = field_owner(c, name)
    if g is None:
        return None
    names = [f.name for f in g.fields]
    return layout_size(g) - len(names) + names.index(name)


def add_name(out: list[str], name: str) -> None:
    if name not in out:
        out.append(name)


def by_post_init(f: FieldRec) -> bool:
    """A field(init=False) with no default, which __post_init__ assigns."""
    return not f.init and f.default is None and f.factory is None and not f.init_var


def base_post_init(s: Stmt) -> tuple[Meth, list[Expr]] | None:
    """super().__post_init__(...) as a statement: the method it calls, and its arguments."""
    match s.s:
        case ExprStmt(Expr(Call(CSuper(m), args))) if m.name == "__post_init__" and len(args) > 0 and is_self(args[0]):
            return m, args[1:]
        case _:
            return None


def assigned_by_post_init(c: Cls) -> list[str]:
    return [f.name for f in generic_of(c).dfields if by_post_init(f)]


def post_order(c: Cls) -> list[str]:
    """The fields that a dataclass's __post_init__ assigns, in its order."""
    out: list[str] = []
    m = find_method(c, "__post_init__")
    if m is not None:
        mine = assigned_by_post_init(c)
        for s in m.body:
            base = base_post_init(s)
            for n in fields_set(s) if base is None else post_order(generic_of(base[0].cls)):
                if n in mine:
                    add_name(out, n)
    return out


def dc_order(c: Cls) -> list[str]:
    """The fields of an object of the dataclass c in the order that making it assigns them."""
    given = [f.name for f in generic_of(c).dfields if not f.init_var and not by_post_init(f)]
    return given + post_order(c)


def add_init_order(c: Cls, out: list[str]) -> None:
    """The fields in the order making a c first assigns them."""
    g = generic_of(c)
    base = script_base(g)
    init = own_init(g)
    if init is not None:
        for s in init.body:
            f = field_set_on_self(s)
            if f is not None:
                add_name(out, f.name)
            elif is_base_init(s) and base is not None:
                above: list[str] = []
                add_init_order(base, above)
                for n in above:
                    add_name(out, n)
            else:
                for n in fields_set(s):
                    if own_field(g, n) is not None:
                        add_name(out, n)
        return
    if base is not None and not (g.dataclass and len(post_order(g)) > 0):
        add_init_order(base, out)
    if g.dataclass:
        # (not one the generated __init__ leaves to the class)
        for n in dc_order(g):
            if not class_attribute_only(g, n):
                add_name(out, n)


def init_order(c: Cls) -> list[str]:
    """That order for an object whose construction leaves no field out; one no write there names comes last."""
    known = [f.name for k in reversed(chain(c)) for f in k.fields if not class_attribute_only(c, f.name)]
    out: list[str] = []
    add_init_order(c, out)
    for n in known:
        add_name(out, n)
    return [n for n in out if n in known]


def above_root_order(c: Cls) -> list[int]:
    """The indexes of the fields of the classes above the order root c, in the order they are assigned."""
    b = script_base(c)
    if b is None:
        return []
    out: list[int] = []
    for n in init_order(b):
        i = layout_index(b, n)
        if i is not None:
            out.append(i)
    return out


def has_table(c: Cls) -> bool:
    """Whether the objects carry a descriptor with a table of members."""
    if any(f.name in c.object_values for f in c.fields) or c.builtin or c.host:
        return False
    return len(c.tparams) == 0 and c.origin is None and c.kind in ("plain", "named_tuple")


def closed(c: Cls) -> bool:
    """Whether the table lists every attribute CPython would find that is no dunder."""
    return has_table(c) and c.kind == "plain" and (c.base is None or closed(c.base))


def table_fields(c: Cls) -> list[str]:
    above = table_fields(c.base) if c.base is not None and has_table(c.base) else []
    return above + [f.name for f in c.fields]


class VarsOrder:
    """The fields in the order CPython's __dict__ holds them; `nested`: those set below the top level of __init__ too."""

    def __init__(self, nested: bool) -> None:
        self.nested = nested

    def base(self, c: Cls, out: list[str]) -> None:
        if c.base is not None:
            for n in self.of(c.base):
                add_name(out, n)

    def inner(self, c: Cls, s: Stmt, out: list[str]) -> None:
        """A statement below the top level: its call of the base's __init__, its writes of the base's fields."""
        f = field_set_on_self(s)
        if f is not None and own_field(c, f.name) is None:
            add_name(out, f.name)
        elif is_base_init(s):
            self.base(c, out)
        else:
            for b in stmt_blocks(s):
                for t in b:
                    self.inner(c, t, out)

    def of(self, c: Cls) -> list[str]:
        out: list[str] = []
        init = own_init(c)
        if init is None:
            if c.dataclass:
                return dc_order(c)
            return self.of(c.base) if c.base is not None and has_table(c.base) else out
        for s in init.body:
            f = field_set_on_self(s)
            if f is not None:
                add_name(out, f.name)
            elif is_base_init(s):
                self.base(c, out)
            elif self.nested:
                for b in stmt_blocks(s):
                    for t in b:
                        self.inner(c, t, out)
            else:
                for n in fields_set(s):
                    if own_field(c, n) is not None:
                        add_name(out, n)
        # a field no path of the construction sets comes last
        if not self.nested and (c.skips_base_init or len(c.maybe_unset) > 0):
            every = table_fields(c)
            if len(out) < len(every):
                out = VarsOrder(True).of(c)
                for n in every:
                    add_name(out, n)
        return out


def vars_order(c: Cls) -> list[str]:
    return VarsOrder(False).of(c)


class ProtocolReads:
    """The attributes of Protocols that a class bound to one may leave unset, whose reads are checked."""

    def __init__(self, p: Program) -> None:
        self.p = p
        self.bindings: list[tuple[Cls, Ty]] = []
        self.places: list[Loc] = []  # of each binding
        self.checked: dict[tuple[str, str, str], bool] = {}  # by the Protocol's module and name
        self.exposed: dict[tuple[int, str], bool] = {}  # the fields that give such a one their set bit, by their class
        for m in p.modules:
            for f in m.funcs + m.closures + m.method_closures:
                self.block(f.body)
            for c in m.classes:
                for me in c.methods:
                    self.block(me.body)
        for (proto, t), loc in reversed(list(zip(self.bindings, self.places))):
            self.properties(proto, t, loc)
        changed = True
        while changed:
            changed = False
            for proto, t in self.bindings:
                for a in proto.fields:
                    key = (proto.module, proto.name, a.name)
                    if key not in self.checked and self.reads_unset(t, a.name):
                        self.checked[key] = True
                        changed = True
        for proto, t in self.bindings:
            match t:
                case TClass(i) if self.protocol_of(t) is None and not p.classes[i].value:
                    for a in proto.fields:
                        g = bit_owner(p.classes[i], a.name)
                        if g is not None:
                            self.exposed[(g.index, a.name)] = True
                case _:
                    pass

    def properties(self, proto: Cls, t: Ty, loc: Loc) -> None:
        """A property of the Protocol that a field gives, which has no set bit to read."""
        match t:
            case TClass(i) if self.protocol_of(t) is None and not self.p.classes[i].value:
                c = self.p.classes[i]
                for m in proto.methods:
                    if is_property(m) and find_method(c, m.name) is None and bit_owner(c, m.name) is not None:
                        raise SourceError(
                            loc,
                            f"{c.name}'s attribute {m.name}, which may not be set, as the property of the Protocol {proto.name} is not "
                            "supported yet: set it on every path of __init__, or give the class a property of that name",
                        )
            case _:
                pass

    def protocol_of(self, t: Ty) -> Cls | None:
        """The Protocol a value of type t is read through."""
        match t:
            case TClass(i):
                c = self.p.classes[i]
                return c if c.kind == "protocol" else None
            case TVar(n):
                return self.p.protocols.get(n)
            case _:
                return None

    def reads_unset(self, t: Ty, name: str) -> bool:
        """Whether a read of the field of a value of type t is checked."""
        q = self.protocol_of(t)
        if q is not None:
            return (q.module, q.name, name) in self.checked
        match t:
            case TClass(i):
                c = self.p.classes[i]
                return not c.value and bit_owner(c, name) is not None
            case _:
                return False

    def expr(self, x: Expr) -> None:
        match x.e:
            case Call(CCtor(c), _):
                proto = generic_of(c).erased
                if proto is not None and len(c.targs) == 1:
                    self.bindings.append((generic_of(proto), c.targs[0]))
                    self.places.append(Loc(x.line, x.col, x.line, x.col))
            case Call(CGeneric(f, ts), _):
                for name, t in zip(f.tparams, ts):
                    param = self.p.protocols.get(name)
                    if param is not None:
                        self.bindings.append((generic_of(param), t))
                        self.places.append(Loc(x.line, x.col, x.line, x.col))
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def block(self, body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(x)
            for b in sub_blocks(s):
                self.block(b)


class Unset:
    def __init__(self, p: Program) -> None:
        self.p = p
        # the C++ names of the hosts' properties' setters
        self.setters = {m.setter.cpp for m in p.methods if m.setter is not None}
        self.classes = [c for m in p.modules for c in m.classes if not c.builtin and not c.host and c.origin is None]
        self.defaultable: dict[tuple[int, str], bool] = {}  # the fields with a set bit that some class has a default for
        self.order_caps: dict[int, int] = {}  # by order root: the largest layout among it and the classes below

    # -- whether self is seen --

    def reads_alone(self, m: Meth) -> bool:
        """A method that lets no code of the program see self: a host's property, a static or class method."""
        return m.is_property or (m.host and m.cpp in self.setters) or m.class_level

    def sees_self(self, x: Expr) -> bool:
        """Whether an expression lets self be seen: anything but reading or writing a field of it."""
        match x.e:
            case Leaf(kind):
                return kind == "self"
            case Field(o, _) if is_self(o):
                return False
            case Call(CMethod(m), args) if len(args) > 0 and is_self(args[0]) and self.reads_alone(m):
                return any(self.sees_self(y) for y in args[1:])
            case Closure(f):
                return f.captures_self is not None
            case Comp(b, _):
                return any(self.stmt_sees_self(s) for s in b)
            case _:
                return any(self.sees_self(y) for y in children(x))

    def stmt_sees_self(self, s: Stmt) -> bool:
        match s.s:
            case SetField(o, v) if is_self(o):
                seen = self.sees_self(v)
            case AugField(o, _, _, v) if is_self(o):
                seen = self.sees_self(v)
            case ExprStmt(Expr(Call(CMethod(m), args))) if m.name == "__init__" and len(args) > 0 and is_self(args[0]):
                seen = any(self.sees_self(x) for x in args[1:])
            case _:
                seen = any(self.sees_self(x) for x in stmt_exprs(s))
        return seen or any(self.stmt_sees_self(t) for b in stmt_blocks(s) for t in b)

    def construction_sees_self(self, c: Cls) -> bool:
        """Whether making an object of c lets self be seen before it returns."""
        g = generic_of(c)
        init = own_init(g)
        base = script_base(g)
        above = base is not None and self.construction_sees_self(base)
        if init is not None:
            return any(self.stmt_sees_self(s) for s in init.body) or above
        if g.dataclass:
            return find_method(g, "__post_init__") is not None
        return above or (g.base is not None and g.base.host)

    def post_sees(self, s: Stmt) -> bool:
        """Whether a statement of a __post_init__ lets self be seen, the base's that it calls looked into."""
        base = base_post_init(s)
        if base is None:
            return self.stmt_sees_self(s)
        return any(self.sees_self(x) for x in base[1]) or any(self.post_sees(t) for t in base[0].body)

    def late_in(self, body: list[Stmt], name: str) -> bool:
        """Whether self may be seen in the body of a __post_init__ before it assigns the field."""
        for s in body:
            base = base_post_init(s)
            if base is not None:
                if any(f.name == name for f in generic_of(base[0].cls).dfields if not f.init_var):
                    return self.late_in(base[0].body, name) or self.unordered(s)
            elif name in fields_set(s):
                match s.s:
                    case SetField(o, v) if is_self(o):
                        return self.sees_self(v)
                    case _:
                        return self.stmt_sees_self(s) or self.unordered(s)
            if self.post_sees(s):
                return True
        return False

    def unordered(self, s: Stmt) -> bool:
        return self.p.reflects and len(stmt_blocks(s)) > 0 and not one_order(fields_set(s), s)

    def post_late(self, c: Cls, name: str) -> bool:
        """Whether a field that __post_init__ assigns may be read before that, also in a class below with its own."""
        g = generic_of(c)
        own = [m for m in g.methods if m.name == "__post_init__"]
        return any(self.late_in(m.body, name) for m in own) or any(self.post_late(d, name) for d in g.subclasses)

    # -- the fields --

    def late_fields(self, c: Cls) -> list[str]:
        """The fields of c's own that may be read before they are set, or that its __init__ never sets."""
        init = own_init(c)
        if init is None:
            # (the fields an ordinary class without an __init__ declares, `x: T` in its body)
            declared = not c.dataclass and c.kind == "plain"
            post = assigned_by_post_init(c) if c.dataclass else []
            return [
                f.name
                for f in c.fields
                if declared or f.name in c.object_values or (f.name in post and self.post_late(c, f.name))
            ]
        base = script_base(c)
        b = c.base
        base_sees = self.construction_sees_self(base) if base is not None else b is not None and b.host
        after_super = False
        returned = False
        late: dict[str, bool] = {}
        seen: dict[str, bool] = {}
        for s in init.body:
            block = len(stmt_blocks(s)) > 0
            fresh = [n for n in fields_set(s) if n not in seen and own_field(c, n) is not None]
            is_late = ((after_super or (block and runs_base_init(s))) and base_sees) or returned or (block and has_return(s))
            if is_late or (block and self.p.reflects and not one_order(fresh, s)):
                for n in fresh:
                    late[n] = True
            for n in fresh:
                seen[n] = True
            # under an if, a loop or a try too: it may have run
            after_super = after_super or runs_base_init(s)
            returned = returned or has_return(s)
        assigned: dict[str, bool] = {}
        add_assigned(init.body, assigned)
        out: list[str] = []
        for d in c.fields:
            never = not d.init_var and d.name not in assigned
            if d.name in late or never or d.name in c.object_values:
                out.append(d.name)
        return out

    def fields(self, c: Cls) -> list[str]:
        return [f.name for f in c.fields] if c.init_skipped else self.late_fields(c)

    def complete(self, c: Cls) -> bool:
        """Whether every object of c has each of its fields once it is made."""
        skipped = False
        k: Cls | None = c
        while k is not None:
            if skipped and len(k.fields) > 0:
                return False
            if not skipped and (len(self.late_fields(k)) > 0 or any(class_attribute_only(k, n) for n in k.maybe_unset)):
                return False
            b = k.base
            skipped = skipped or k.skips_base_init
            k = None if b is None or b.builtin or b.host else generic_of(b)
        return True

    def order_root(self, c: Cls) -> Cls | None:
        """The topmost class of the chain that has set bits, whose objects record the order of assignment."""
        root: Cls | None = None
        if self.p.reflects:
            for k in chain(c):
                if len(k.maybe_unset) > 0:
                    root = k
        return root

    def order_cap(self, c: Cls) -> int:
        return self.order_caps.get(generic_of(c).index, 0)

    def order_index(self, c: Cls, name: str) -> int | None:
        return None if self.order_root(c) is None else layout_index(c, name)

    def add_class_attributes(self) -> None:
        """The fields left to the class, in a chain that keeps a record, get set bits too."""
        has_bits = {c.index: True for m in self.p.modules for c in m.classes if len(c.maybe_unset) > 0}

        def below(k: Cls) -> bool:
            return any(d.index in has_bits or below(d) for d in generic_of(k).subclasses)

        for c in self.classes:
            if c.dataclass:
                extra = [f.name for f in c.fields if f.name not in c.maybe_unset and class_attribute_only(c, f.name)]
                if len(extra) > 0 and (any(k.index in has_bits for k in chain(c)) or below(c)):
                    c.maybe_unset = [f.name for f in c.fields if f.name in c.maybe_unset or f.name in extra]

    def run(self) -> ProtocolReads:
        """Sets each class's maybe_unset, and gives what the Protocols read of such fields."""
        for c in self.classes:
            c.maybe_unset = self.fields(c)
        if self.p.reflects:
            self.add_class_attributes()
        for c in self.classes:
            for g in chain(c):
                for n in g.maybe_unset:
                    if class_default(c, n) is not None:
                        self.defaultable[(g.index, n)] = True
        self.check_words()
        for c in self.classes:
            root = self.order_root(c)
            if root is not None:
                n_fields = layout_size(c)
                if n_fields > 65534:
                    raise SourceError(
                        place(c), f"{c.name} has {n_fields} fields, more than the 65534 vars() can record the order of"
                    )
                self.order_caps[root.index] = max(self.order_caps.get(root.index, 0), n_fields)
        return ProtocolReads(self.p)

    def check_words(self) -> None:
        for i, _ in self.defaultable:
            g = self.p.classes[i]
            count = len(g.maybe_unset)
            if (count + BITS - 1) // BITS > 255:
                what = f"{g.name} has {count} fields that may be read before they are set, some with a class default"
                raise SourceError(place(g), f"{what}: more than the 16320 such a class can have")


def place(c: Cls) -> Loc:
    return Loc(c.loc[0], c.loc[1], c.loc[0], c.loc[1])
