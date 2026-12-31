# SPDX-License-Identifier: MIT
"""Classes of dynamic code (compiler/ocaml/src/semantic/dynamic.ml): the attributes that a class is given as the program runs
(note_given), and the classes below dict and list (builtin_bases), which derive from classes of stdlib/_dyn_bases.py."""

from __future__ import annotations

from syntax.ast_map import map_block, map_blocks
from syntax.ast_names import assigned_names, handler_names
from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.ctxmgr import after_future, import_at, import_one
from syntax.pyast import (
    AnnAssign,
    Arguments,
    Assign,
    Attribute,
    AugAssign,
    Call,
    ClassDef,
    Constant,
    Dict,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Import,
    ImportFrom,
    Lambda,
    List,
    ListComp,
    Name,
    NamedExpr,
    Set,
    SetComp,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Tuple,
    With,
    name_expr,
)

CLASS_METHODS = ["__init_subclass__", "__new__", "__class_getitem__"]
PLAIN_DECORATORS = ["property", "cached_property", "setter", "getter", "deleter", "override", "final", "abstractmethod"]
# the class of a class below a built-in type, and the name that a module has for it
KINDS = {
    "dict": ("DictObject", "_snk_dict_base"),
    "list": ("ListObject", "_snk_list_base"),
    "set": ("SetObject", "_snk_set_base"),
    "frozenset": ("FrozenSetObject", "_snk_frozenset_base"),
    "int": ("IntObject", "_snk_int_base"),
    "float": ("FloatObject", "_snk_float_base"),
    "str": ("StrObject", "_snk_str_base"),
    "bytes": ("BytesObject", "_snk_bytes_base"),
    "tuple": ("TupleObject", "_snk_tuple_base"),
}
VALUE_KINDS = ["int", "float", "str", "bytes", "tuple"]  # those of stdlib/_dyn_values.py, the others of _dyn_bases.py
MADE_WHOLE = ["frozenset"] + VALUE_KINDS  # whose value __new__ makes of the class's argument, for good


def is_value_base(b: Expr) -> bool:
    match b.e:
        case Name(n):
            return n in VALUE_KINDS
        case Subscript(Expr(e=Name("tuple")), _):
            return True
        case _:
            return False


def takes_self(a: Arguments) -> bool:
    return any(p.name == "self" for p in a.all_args())


def binds_self(x: Expr) -> bool:
    """Whether an expression, or one in it, binds `self` in a scope of its own, or by `:=`."""
    match x.e:
        case Lambda(a, _):
            here = takes_self(a)
        case ListComp(_, cs) | SetComp(_, cs) | GeneratorExp(_, cs) | DictComp(_, _, cs):
            here = any("self" in target_names(c.target) for c in cs)
        case NamedExpr(t, _):
            here = named(t) == "self"
        case _:
            here = False
    return here or any(binds_self(y) for y in children(x))


def rebinds_self(ss: list[Stmt]) -> bool:
    names = assigned_names(ss)
    handler_names(ss, names)
    return "self" in names or any(rebinds_inside(s) for s in ss)


def rebinds_inside(s: Stmt) -> bool:
    if any(binds_self(x) for x in own_exprs(s)):
        return True
    match s.s:
        case FunctionDef() as f:
            return takes_self(f.args) or rebinds_self(f.body)
        case ClassDef() as c:
            return rebinds_self(c.body)
        case _:
            return any(rebinds_inside(t) for b in blocks(s) for t in b)


def own_self(f: FunctionDef) -> bool:
    """Whether `self` is an object of the class in all of the method: its first parameter, not of a static or class method (or one
    under a decorator that may give it another object), which nothing in it binds again."""
    for d in f.decorators:
        match d.e:
            case Name(n) | Attribute(_, n) if n in PLAIN_DECORATORS:
                pass
            case _:
                return False
    args = f.args.posonlyargs + f.args.args
    return len(args) > 0 and args[0].name == "self" and not rebinds_self(f.body)


def slot_names(v: Expr) -> list[str]:
    """The names that a class's __slots__ = v gives."""
    match v.e:
        case Tuple(xs) | List(xs) | Set(xs):
            names = xs
        case Dict(ks, _):
            names = [k for k in ks if k is not None]
        case _:
            names = [v]
    out: list[str] = []
    for x in names:
        match x.e:
            case Constant("str", text):
                out.append(text.decode("utf-8", "replace"))
            case _:
                pass
    return out


def last_name(n: str) -> str:
    return n.rpartition(".")[2]


def defined(s: Stmt) -> str:
    """The name a def or a class statement binds, or ""."""
    match s.s:
        case FunctionDef(name) | ClassDef(name):
            return name
        case _:
            return ""


class Given:
    """The attributes that the module's classes are given: cls.n = v and type(self).n = v in a method of C, which are of C or of any
    class below it (`below_it`), and C.n = v of a name that C's body does not bind (`own`). Not of a special name, nor of one of the
    class's __slots__."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.below_it: dict[str, list[str]] = {}
        self.own: dict[str, list[str]] = {}
        self.parents: dict[str, list[str]] = {}
        self.bound: dict[str, list[str]] = {}
        self.slots: dict[str, list[str]] = {}
        # what a function stores in its first parameter, one inside it too: as a class's decorator, in the class
        self.first: dict[str, list[str]] = {}
        self.brought: dict[str, str] = {}  # from m import C as D: C's own name
        for s in ss:
            self.imports(s)
        for s in ss:
            self.firsts([], s)
        self.classes(ss)
        for s in ss:
            self.stmt(None, None, None, s)

    def add(self, table: dict[str, list[str]], key: str, value: str) -> None:
        held = table.setdefault(key, [])
        if value not in held:
            held.append(value)

    def imports(self, s: Stmt) -> None:
        match s.s:
            case ImportFrom(_, als, _):
                for a in als:
                    if a.asname is not None:
                        self.brought[a.asname] = a.name
            case FunctionDef() as f:
                for t in f.body:
                    self.imports(t)
            case _:
                for block in blocks(s):
                    for t in block:
                        self.imports(t)

    def own_name(self, k: str) -> str:
        return last_name(self.brought.get(k, k))

    def firsts(self, outer: list[str], s: Stmt) -> None:
        match s.s:
            case FunctionDef() as f:
                names = [f.name] + outer
                args = f.args.posonlyargs + f.args.args
                if len(args) > 0:
                    for t in f.body:
                        self.stored(names, args[0].name, t)
                for t in f.body:
                    self.firsts(names, t)
            case ClassDef():
                pass
            case _:
                for block in blocks(s):
                    for t in block:
                        self.firsts(outer, t)

    def stored(self, names: list[str], param: str, s: Stmt) -> None:
        targets: list[Expr] = []
        match s.s:
            case Assign(ts, _):
                targets = ts
            case AugAssign(changed, _, _):
                targets = [changed]
            case _:
                pass
        for t in targets:
            self.stored_target(names, param, t)
        for block in blocks(s):
            for u in block:
                self.stored(names, param, u)

    def stored_target(self, names: list[str], param: str, t: Expr) -> None:
        match t.e:
            case Attribute(o, n) if named(o) == param and param != "" and not (n.startswith("__") and n.endswith("__")):
                for f in names:
                    self.add(self.first, f, n)
            case Tuple(ts) | List(ts):
                for x in ts:
                    self.stored_target(names, param, x)
            case _:
                pass

    def decorated(self, f: Expr, k: str) -> None:
        """f(C) or f(...)(C), as a class's decorator is by now (decorate.py)"""
        match f.e:
            case Call(g, _, _):
                f = g
            case _:
                pass
        match f.e:
            case Name(n) | Attribute(_, n):
                for x in self.first.get(n, []):
                    self.add(self.own, k, x)
            case _:
                pass

    def base(self, own: str, b: Expr) -> None:
        match b.e:
            case Name(n) | Attribute(_, n):
                self.add(self.parents, own, last_name(n))
            case Subscript(inner, _):
                self.base(own, inner)
            case _:
                pass

    def classes(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case ClassDef() as c:
                    own = last_name(c.name)
                    for b in c.bases:
                        self.base(own, b)
                    for t in c.body:
                        self.body_name(own, t)
                    if len(c.body) > 0 and own not in self.bound:
                        self.add(self.bound, own, "")
                    self.classes(c.body)
                case _:
                    for block in blocks(s):
                        self.classes(block)

    def body_name(self, own: str, s: Stmt) -> None:
        if defined(s) != "":
            self.add(self.bound, own, defined(s))
        names: list[str] = []
        slots: Expr | None = None
        match s.s:
            case Assign(ts, v):
                for t in ts:
                    names.extend(target_names(t))
                if len(ts) == 1:
                    slots = v
            case AnnAssign(t, _, given, _):
                names = target_names(t)
                slots = given
            case _:
                pass
        if names == ["__slots__"] and slots is not None:
            for n in slot_names(slots):
                self.add(self.slots, own, n)
        for n in names:
            self.add(self.bound, own, n)

    # own: the class whose method is read; cls, me: its first parameter's name, a class method's or another's
    def give(self, own: str | None, cls: str | None, me: str | None, o: Expr, n: str) -> None:
        if n.startswith("__") and n.endswith("__"):
            return
        match o.e:
            case Name(k):
                if own is not None and cls == k:
                    self.add(self.below_it, own, n)
                elif self.own_name(k) in self.bound:  # (by its own name: a class of another or of a function too)
                    self.add(self.own, self.own_name(k), n)
            case Call(Expr(e=Name("type")), [Expr(e=Name(k))], []) | Attribute(Expr(e=Name(k)), "__class__"):
                if own is not None and me == k:
                    self.add(self.below_it, own, n)
            case Attribute(_, k):
                if self.own_name(k) in self.bound:
                    self.add(self.own, self.own_name(k), n)
            case _:
                pass

    def target(self, own: str | None, cls: str | None, me: str | None, t: Expr) -> None:
        match t.e:
            case Attribute(o, n):
                self.give(own, cls, me, o, n)
            case Tuple(ts) | List(ts):
                for x in ts:
                    self.target(own, cls, me, x)
            case Starred(x):
                self.target(own, cls, me, x)
            case _:
                pass

    def expr(self, own: str | None, cls: str | None, me: str | None, x: Expr) -> None:
        match x.e:
            case Call(Expr(e=Name("setattr")), [o, Expr(e=Constant("str", text)), _], []):
                self.give(own, cls, me, o, text.decode("utf-8", "replace"))
            case Call(f, [Expr(e=Name(k))], []) if self.own_name(k) in self.bound:
                self.decorated(f, self.own_name(k))
            case _:
                pass
        for y in children(x):
            self.expr(own, cls, me, y)

    def stmt(self, own: str | None, cls: str | None, me: str | None, s: Stmt) -> None:
        for x in own_exprs(s):
            self.expr(own, cls, me, x)
        match s.s:
            case ClassDef(name=name, body=body):
                for t in body:
                    self.method(last_name(name), t)
            case FunctionDef() as f:
                for t in f.body:
                    self.stmt(own, cls, me, t)
            case Assign(ts, _):
                for x in ts:
                    self.target(own, cls, me, x)
            case AugAssign(changed, _, _):
                self.target(own, cls, me, changed)
            case _:
                for block in blocks(s):
                    for u in block:
                        self.stmt(own, cls, me, u)

    def method(self, own: str, s: Stmt) -> None:
        match s.s:
            case FunctionDef() as f:
                args = f.args.posonlyargs + f.args.args
                first = args[0].name if len(args) > 0 else None
                decorators = [named(d) for d in f.decorators]
                cls: str | None = None
                me: str | None = None
                if "staticmethod" not in decorators:
                    if "classmethod" in decorators or f.name in CLASS_METHODS:
                        cls = first
                    else:
                        me = first
                for t in f.body:
                    self.stmt(own, cls, me, t)
            case _:
                self.stmt(None, None, None, s)

    def below(self, d: str, c: str) -> bool:
        return self.derives(d, c, [])

    def derives(self, d: str, c: str, seen: list[str]) -> bool:
        for b in self.parents.get(d, []):
            if b == c:
                return True
            if b not in seen:
                seen.append(b)
                if self.derives(b, c, seen):
                    return True
        return False

    def binds(self, c: str, n: str) -> bool:
        return n in self.bound.get(c, [])

    def has_slot(self, c: str, n: str) -> bool:
        return any(n in ns and (d == c or self.below(c, d)) for d, ns in self.slots.items())

    def as_it_runs(self, c: str, n: str) -> bool:
        """Whether C's attribute n is one of those: with no class below C, a name its body binds is C's variable."""
        return not self.has_slot(c, n) and (not self.binds(c, n) or any(self.below(d, c) for d in self.parents))

    def is_given(self, n: str) -> bool:
        return any(n in ns and self.as_it_runs(c, n) for c, ns in self.below_it.items()) or any(
            n in ns and not self.binds(c, n) and not self.has_slot(c, n) for c, ns in self.own.items()
        )

    def names(self, name: str) -> list[str]:
        c = last_name(name)
        out = [n for n in self.own.get(c, []) if not self.binds(c, n) and not self.has_slot(c, n)]
        for k, ns in self.below_it.items():
            if k == c or self.below(c, k):
                out.extend([n for n in ns if n not in out and self.as_it_runs(k, n) and not self.binds(c, n)])
        return sorted(out)


def named(x: Expr) -> str:
    match x.e:
        case Name(n):
            return n
        case _:
            return ""


def dotted(x: Expr) -> str:
    """a.b.c as it is written, or ""."""
    match x.e:
        case Name(n):
            return n
        case Attribute(o, n):
            above = dotted(o)
            return "" if above == "" else f"{above}.{n}"
        case _:
            return ""


class Meanings:
    """What the names of the module are, as far as it says so: a class's bases, what `from m import n as k` brings and what k = n
    gives, by which a class is known to be below a built-in type. The compiler has all the program's modules in one table; here the
    module itself is "", and what is another's is not known."""

    def __init__(self, kinds: list[str], ss: list[Stmt]) -> None:
        self.kinds = kinds
        self.kind_of: dict[str, list[str]] = {}
        self.members: dict[str, list[tuple[str, str]]] = {}   # a name, each (module, name in it) that it is
        self.modules: dict[str, list[str]] = {}   # import m as k
        self.stars: list[str] = []
        self.block(ss)

    def mean(self, n: str, x: Expr) -> None:
        match x.e:
            case Subscript(inner, _):
                self.mean(n, inner)
            case Name(k) if k in self.kinds:
                self.kind_of.setdefault(n, []).append(k)
            case _:
                path = dotted(x)
                if path != "":
                    self.members.setdefault(n, []).append(("", path))

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(s)

    def stmt(self, s: Stmt) -> None:
        match s.s:
            case ClassDef() as c:
                for b in c.bases:
                    if len(c.bases) == 1 or not is_value_base(b):  # (class C(str, Enum) is an Enum)
                        self.mean(c.name, b)
                self.block(c.body)
            case Assign([Expr(e=Name(n))], v):
                if dotted(v) != "":
                    self.mean(n, v)
            case Import(names):
                for a in names:
                    if a.asname is not None:
                        self.modules.setdefault(a.asname, []).append(a.name)
                    else:
                        parts = a.name.split(".")
                        for i in range(len(parts)):
                            m = ".".join(parts[: i + 1])
                            self.modules.setdefault(m, []).append(m)
            case ImportFrom(package, brought, level):
                module = package if package is not None else ""
                if level == 1 and package is not None:   # (the module is no package's here)
                    module = "." + module
                for a in brought:
                    if a.name == "*":
                        self.stars.append(module)
                    else:
                        self.members.setdefault(a.name if a.asname is None else a.asname, []).append((module, a.name))
            case _:
                for block in blocks(s):
                    self.block(block)

    def above(self, n: str) -> list[str]:
        """Which of KINDS the class n of the module is below."""
        found: list[str] = []
        self.up("", n, [], found)
        return sorted(found)

    def up(self, m: str, n: str, seen: list[tuple[str, str]], found: list[str]) -> None:
        if m != "" or (m, n) in seen:
            return
        seen.append((m, n))
        if n in self.kind_of or n in self.members:
            for k in self.kind_of.get(n, []):
                if k not in found:
                    found.append(k)
            for of, x in self.members.get(n, []):
                self.up(of, x, seen, found)
            return
        o, _, x = n.rpartition(".")
        if o != "":
            for module in self.modules.get(o, []):
                self.up(module, x, seen, found)
            for of, k in self.members.get(o, []):
                self.up(k if of == "" else f"{of}.{k}", x, seen, found)
                self.up(of, f"{k}.{x}", seen, found)
        for module in self.stars:
            self.up(module, n, seen, found)


class BuiltinBases:
    """class D(dict) as class D(_snk_dict_base), which holds a dict; D's __init__ makes it first, as dict.__new__ does.
    Of int and the others whose value never changes, that is made of the __init__'s argument."""

    def __init__(self, noted: list[Stmt], ss: list[Stmt]) -> None:
        """noted: the module as it is before the passes, whose names Meanings reads"""
        self.kinds = [n for n in KINDS if not any(binds(n, s) for s in ss)]
        self.meanings = Meanings([n for n in KINDS if not any(binds(n, s) for s in noted)], noted)
        self.used: list[str] = []

    def base(self, b: Expr) -> Expr:
        match b.e:
            case Name(n) if n in self.kinds:
                if n not in self.used:
                    self.used.append(n)
                return name_expr(KINDS[n][1], b.loc)
            case Subscript(Expr(e=Name(n)) as inner, _) if n in self.kinds:
                return self.base(inner)
            case _:
                return b

    def held(self, mine: list[str], x: Expr) -> Expr:
        match x.e:
            case Call(Expr(e=Attribute(Expr(e=Name(n)) as b, m), loc=loc), args, kws) if n in mine and n in self.kinds:
                if m == "fromkeys" or len(args) == 0 or named(args[0]) != "self":
                    return x
                return Expr(Call(Expr(Attribute(self.base(b), m), loc), args, kws), x.loc)
            case _:
                return x

    def method(self, cname: str, mine: list[str], s: Stmt) -> Stmt:
        """A method of a class below `mine`: dict.m(self, ...) is the base class's, and __init__ begins with _snk_start()."""
        match s.s:
            case FunctionDef() as f:
                own = started(cname, mine, s)
                return map_block(lambda x: self.held(mine, x), [own])[0] if own_self(f) else own
            case _:
                return s

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(s) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case ClassDef() as c:
                mine = self.meanings.above(c.name)
                if len(mine) == 0:
                    return Stmt(ClassDef(c.name, c.bases, c.keywords, self.block(c.body), c.decorators, c.type_params), s.loc)
                for t in c.body:
                    if defined(t) == "__iter__":
                        what = "with an __iter__ of its own is not supported yet"
                        raise SourceError(t.loc, f"a class below {mine[0]} {what}")
                body = self.block([self.method(c.name, mine, t) for t in c.body])
                bases = [b if len(c.bases) > 1 and is_value_base(b) else self.base(b) for b in c.bases]
                return Stmt(ClassDef(c.name, bases, c.keywords, body, c.decorators, c.type_params), s.loc)
            case _:
                return map_blocks(self.block, s)

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        out = self.block(ss)
        for n in reversed(self.used):
            cls, name = KINDS[n]
            home = "_dyn_values" if n in VALUE_KINDS else "_dyn_bases"
            out = after_future([import_one(home, cls, name, import_at(out))], out)
        return out


def started(cname: str, mine: list[str], s: Stmt) -> Stmt:
    match s.s:
        case FunctionDef(name="__init__") as f:
            args = f.args.posonlyargs + f.args.args
            if len(args) == 0:
                return s
            given: list[Expr] = []
            if any(k in MADE_WHOLE for k in mine):
                a = f.args
                if a.vararg is not None or a.kwarg is not None or len(a.kwonlyargs) > 0 or len(args) > 2:
                    what = f"takes more than the value of the {mine[0]}, which CPython's {mine[0]}.__new__ refuses unless"
                    more = "the class has a __new__ of its own: not supported yet"
                    raise SourceError(s.loc, f"{cname}.__init__ {what} {more}")
                given = [name_expr(x.name, s.loc) for x in args[1:]]
            start = Expr(Call(Expr(Attribute(name_expr(args[0].name, s.loc), "_snk_start"), s.loc), given, []), s.loc)
            body = [Stmt(ExprStmt(start), s.loc)] + f.body
            return Stmt(FunctionDef(f.name, f.args, body, f.decorators, f.returns, f.type_params, f.is_async), s.loc)
        case _:
            return s


def binds(n: str, s: Stmt) -> bool:
    """Whether a statement of the module's top binds the name (compiler/ocaml/src/syntax/implicit_import.ml)."""
    names: list[str] = []
    match s.s:
        case FunctionDef(name) | ClassDef(name):
            return name == n
        case Import(als):
            names = [a.name.partition(".")[0] if a.asname is None else a.asname for a in als]
        case ImportFrom(_, als, _):
            names = [a.name if a.asname is None else a.asname for a in als]
        case Assign(ts, _):
            for t in ts:
                names.extend(target_names(t))
        case AnnAssign(t, _, _, _) | AugAssign(t, _, _) | For(t, _, _, _):
            names = target_names(t)
        case With(items, _):
            for i in items:
                if i.target is not None:
                    names.extend(target_names(i.target))
        case _:
            pass
    return n in names or any(binds(n, t) for b in blocks(s) for t in b)
