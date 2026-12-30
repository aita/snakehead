# SPDX-License-Identifier: MIT
"""Which __str__ and __repr__ of the program the runtime calls for an exception's text (effects.ml,
exception_texts)."""

from __future__ import annotations

from hir.hir import (
    BaseInit,
    Builtin,
    Call,
    CBuiltin,
    CCtor,
    Cls,
    Enum,
    Expr,
    FieldRec,
    Func,
    Meth,
    Program,
    Stmt,
    TAny,
    TClass,
    TDict,
    TDictView,
    TEnum,
    TFrozenSet,
    TList,
    TOptional,
    TSet,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    children,
    generic_of,
    is_exception_class,
    stmt_exprs,
    sub_blocks,
    subclass,
)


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


def is_log_call(b: Builtin) -> bool:
    """A record's values given to the runtime (snakehead.log): what their __repr__ raises stays in the record."""
    return b.cpp.startswith("snakehead::log::")



def generated_fields(c: Cls) -> list[FieldRec]:
    """The fields that the methods @dataclass generates read of an object of c: a dataclass's, or, in a class that only derives
    from one and inherits those methods, the nearest dataclass's above it."""
    k: Cls | None = c
    while k is not None:
        if k.dataclass:
            return k.dfields
        k = None if k.base is None else generic_of(k.base)
    return []


class Texts:
    def __init__(self, p: Program) -> None:
        self.program = p
        self.texted = [en for m in p.modules for en in m.enums if en.own_str is not None or en.own_repr is not None]
        self.held: list[Meth] = []  # those of the objects an exception's args may hold (`raise B(e)`)
        self.held_classes: list[Cls] = []  # what the args of the program's exceptions hold
        self.holds_anything = False  # an Any among them
        self.boxed: list[Expr] = []  # what the program makes Anys of
        self.logs = False  # it writes log records, which show what an Any holds by its class's text
        self.noted = False  # note_program() ran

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
            if g.kind == "protocol":  # the objects its values are made from: type arguments of the wrapper
                self.add_given(out)
            for f in generated_fields(g):
                self.add_classes(f.ty, out)

    def add_given(self, out: list[Cls]) -> None:
        """Any class the program gives a type parameter."""
        for c in self.program.type_arguments:
            if not any(generic_of(c) is d for d in out):
                self.add_class(c, out)

    def add_classes(self, t: Ty, out: list[Cls]) -> None:
        match t:
            case TClass():
                self.add_class(self.program.classes[t.cls], out)
            case TVar():
                self.add_given(out)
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

    def enum_texts(self, t: Ty, by_repr: bool = False) -> list[Func]:
        """The __str__ and __repr__ of the Enums (a function each, no method of a class) that the text of a value of type t
        runs besides the classes' methods: the __str__ of a member by itself, or its __repr__ for repr(); the __repr__ of one
        inside. A type parameter's value may be a member of any."""
        out: list[Func] = []
        self.add_enum_texts(by_repr, t, out)
        seen: list[Cls] = []
        for c in self.classes_in(t):
            for u in c.targs:
                self.add_enum_texts(True, u, out)
            self.add_field_texts(c, seen, out)
        return out

    def add_enum_texts(self, inside: bool, t: Ty, out: list[Func]) -> None:
        match t:
            case TEnum(i):
                self.add_enum(inside, self.program.enums[i], out)
            case TOptional(x):
                self.add_enum_texts(inside, x, out)
            case TUnion(xs):
                for x in xs:
                    self.add_enum_texts(inside, x, out)
            case TVar():
                for en in self.texted:
                    self.add_enum(inside, en, out)
            case TList(x) | TTupleOf(x) | TSet(x) | TFrozenSet(x):
                self.add_enum_texts(True, x, out)
            case TDict(k, v) | TDictView(_, k, v):
                self.add_enum_texts(True, k, out)
                self.add_enum_texts(True, v, out)
            case TTuple(xs):
                for x in xs:
                    self.add_enum_texts(True, x, out)
            case _:
                pass

    def add_enum(self, inside: bool, en: Enum, out: list[Func]) -> None:
        f = en.own_repr if inside else en.own_str
        if f is not None and not any(f is g for g in out):
            out.append(f)

    def add_field_texts(self, c: Cls, seen: list[Cls], out: list[Func]) -> None:
        g = generic_of(c)
        if any(g is s for s in seen):
            return
        seen.append(g)
        for f in generated_fields(g):
            if f.in_repr:
                self.add_enum_texts(True, f.ty, out)
        for s in g.subclasses:
            self.add_field_texts(s, seen, out)

    def of(self, x: Expr) -> list[Meth]:
        """str(e) or repr(e) of an exception by its args, where a class of the program below the
        static one has its own __str__ or __repr__: the methods the runtime finds by the object's
        class; and those of the objects its args may hold."""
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
        c = self.program.classes[t.cls]
        below = [
            m
            for k in reversed(self.program.declared)
            if not k.builtin and k is not c and subclass(k, c)
            for m in k.methods
            if m.name == name
        ]
        return below + [m for m in self.held if not any(m is o for o in below)]

    def logged(self, x: Expr) -> list[Meth]:
        """What a log call runs for the objects its Anys may hold."""
        match x.e:
            case Call(CBuiltin(b), xs) if is_log_call(b) and any(holds_any(y.ty) for y in xs):
                return self.held
            case _:
                return []

    def note_held(self) -> None:
        if self.logs:
            self.hold(self.boxed)
        # (a held class's bases too: it may have its text from one of them)
        self.held = [
            m
            for k in reversed(self.program.declared)
            if not k.builtin and (self.holds_anything or any(subclass(k, c) or subclass(c, k) for c in self.held_classes))
            for m in k.methods
            if m.name == "__str__" or m.name == "__repr__"
        ]

    def note_call(self, x: Expr) -> None:
        """A call that makes an exception, or gives one its args."""
        match x.e:
            case Call(CCtor(c), args):
                self.note_args(generic_of(c), args)
            case Call(CBuiltin(Builtin(cpp="snakehead::set_exception_args" | "snakehead::exception_set_value")), args):
                self.hold(args[1:])
            case Call(CBuiltin(Builtin("any_box")), [y]):
                self.boxed.append(y)
            case Call(CBuiltin(b), _) if is_log_call(b):
                self.logs = True
            case Call(CBuiltin(Builtin(cpp=name)), args):
                if name.startswith("snakehead::exception_with<") or name == "snakehead::system_exit":
                    self.hold(args)
            case _:
                pass

    def note_args(self, c: Cls, args: list[Expr]) -> None:
        """A c made with these arguments."""
        if is_exception_class(c):
            self.hold(args)

    def hold(self, xs: list[Expr]) -> None:
        for x in xs:
            t = x.ty
            match x.e:
                case Call(CBuiltin(Builtin("any_box")), [y]):
                    t = y.ty
                case _:
                    pass
            if holds_any(t):
                self.holds_anything = True
            else:
                self.add_classes(t, self.held_classes)

    def note_program(self) -> None:
        """What a pass without a walk of its own asks first."""
        if self.noted:
            return
        self.noted = True
        if any(m.name in ("__str__", "__repr__") for c in self.program.declared for m in c.methods):
            for mod in self.program.modules:
                for f in mod.funcs + mod.closures + mod.method_closures:
                    self.note_block(f.body)
                for c in mod.classes:
                    for me in c.methods:
                        self.note_block(me.body)
            self.note_held()

    def note_block(self, body: list[Stmt]) -> None:
        for s in body:
            match s.s:
                case BaseInit(m, args):
                    self.note_args(m.cls, args)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.note_expr(x)
            for b in sub_blocks(s):
                self.note_block(b)

    def note_expr(self, x: Expr) -> None:
        self.note_call(x)
        for y in children(x):
            self.note_expr(y)
