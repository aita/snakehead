# SPDX-License-Identifier: MIT
"""Classes of dynamic code (compiler/ocaml/src/semantic/dynamic.ml): the attributes that a class is given as the program runs
(note_given), and the classes below dict and list (builtin_bases), which derive from classes of stdlib/_dyn_bases.py."""

from __future__ import annotations

from syntax.ast_map import map_block, map_blocks
from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.ctxmgr import after_future, import_at, import_one
from syntax.pyast import (
    AnnAssign,
    Assign,
    Attribute,
    AugAssign,
    Call,
    ClassDef,
    Constant,
    Expr,
    ExprStmt,
    For,
    FunctionDef,
    Import,
    ImportFrom,
    List,
    Name,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Tuple,
    With,
    name_expr,
)

CLASS_METHODS = ["__init_subclass__", "__new__", "__class_getitem__"]
KINDS = {"dict": ("DictObject", "_snk_dict_base"), "list": ("ListObject", "_snk_list_base")}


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
    class below it (`below_it`), and C.n = v of a name that C's body does not bind (`own`)."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.below_it: dict[str, list[str]] = {}
        self.own: dict[str, list[str]] = {}
        self.parents: dict[str, list[str]] = {}
        self.bound: dict[str, list[str]] = {}
        self.classes(ss)
        for s in ss:
            self.stmt(None, None, None, s)

    def add(self, table: dict[str, list[str]], key: str, value: str) -> None:
        held = table.setdefault(key, [])
        if value not in held:
            held.append(value)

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
        match s.s:
            case Assign(ts, _):
                for t in ts:
                    names.extend(target_names(t))
            case AnnAssign(t, _, _, _):
                names = target_names(t)
            case _:
                pass
        for n in names:
            self.add(self.bound, own, n)

    # own: the class whose method is read; cls, me: its first parameter's name, a class method's or another's
    def give(self, own: str | None, cls: str | None, me: str | None, o: Expr, n: str) -> None:
        match o.e:
            case Name(k):
                if own is not None and cls == k:
                    self.add(self.below_it, own, n)
                elif k in self.bound:
                    self.add(self.own, k, n)
            case Call(Expr(e=Name("type")), [Expr(e=Name(k))], []) | Attribute(Expr(e=Name(k)), "__class__"):
                if own is not None and me == k:
                    self.add(self.below_it, own, n)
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
            case Assign(ts, _):
                for x in ts:
                    self.target(own, cls, me, x)
            case AugAssign(t, _, _):
                self.target(own, cls, me, t)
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

    def as_it_runs(self, c: str, n: str) -> bool:
        """Whether C's attribute n is one of those: with no class below C, a name its body binds is C's variable."""
        return not self.binds(c, n) or any(self.below(d, c) for d in self.parents)

    def is_given(self, n: str) -> bool:
        return any(n in ns and self.as_it_runs(c, n) for c, ns in self.below_it.items()) or any(
            n in ns and not self.binds(c, n) for c, ns in self.own.items()
        )

    def names(self, name: str) -> list[str]:
        c = last_name(name)
        out = [n for n in self.own.get(c, []) if not self.binds(c, n)]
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


class BuiltinBases:
    """class D(dict) as class D(_snk_dict_base), which holds a dict; D's __init__ makes it first, as dict.__new__ does."""

    def __init__(self, given: Given, ss: list[Stmt]) -> None:
        self.given = given
        self.kinds = [n for n in ["dict", "list"] if not any(binds(n, s) for s in ss)]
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
            case Call(Expr(e=Attribute(Expr(e=Name(n)) as b, m), loc=loc), args, kws) if n in mine and len(args) > 0:
                return Expr(Call(Expr(Attribute(self.base(b), m), loc), args, kws), x.loc)
            case _:
                return x

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(s) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case ClassDef() as c:
                own = last_name(c.name)
                mine = [n for n in self.kinds if self.given.below(own, n)]
                if len(mine) == 0:
                    return Stmt(ClassDef(c.name, c.bases, c.keywords, self.block(c.body), c.decorators, c.type_params), s.loc)
                for t in c.body:
                    if defined(t) == "__iter__":
                        what = "with an __iter__ of its own is not supported yet"
                        raise SourceError(t.loc, f"a class below {mine[0]} {what}")
                body = self.block(map_block(lambda x: self.held(mine, x), [started(t) for t in c.body]))
                bases = [self.base(b) for b in c.bases]
                return Stmt(ClassDef(c.name, bases, c.keywords, body, c.decorators, c.type_params), s.loc)
            case _:
                return map_blocks(self.block, s)

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        out = self.block(ss)
        for n in reversed(self.used):
            cls, name = KINDS[n]
            out = after_future([import_one("_dyn_bases", cls, name, import_at(out))], out)
        return out


def started(s: Stmt) -> Stmt:
    match s.s:
        case FunctionDef(name="__init__") as f:
            args = f.args.posonlyargs + f.args.args
            if len(args) == 0:
                return s
            start = Expr(Call(Expr(Attribute(name_expr(args[0].name, s.loc), "_snk_start"), s.loc), [], []), s.loc)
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
