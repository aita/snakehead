# SPDX-License-Identifier: MIT
"""Methods of dynamic code that the compiler makes another of: those under a decorator, __init_subclass__, a dataclass's
default_factory (decorated_methods, subclass_hooks and named_factories in compiler/ocaml/src/semantic/dynamic.ml)."""

from __future__ import annotations

from syntax.ast_map import map_blocks
from syntax.ast_names import Names, assigned_names
from syntax.ast_walk import blocks
from syntax.ctxmgr import is_doc
from syntax.dynamic_enums import MADE_FUNCTION
from syntax.dynamic_forms import Places, binds_top, hidden_builtin, shown
from syntax.pyast import (
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    BinOp,
    Call,
    ClassDef,
    Constant,
    Dict,
    DictComp,
    Expr,
    ExprStmt,
    FunctionDef,
    If,
    Import,
    ImportFrom,
    Keyword,
    Lambda,
    List,
    ListComp,
    Loc,
    Name,
    Raise,
    Return,
    Set,
    SetComp,
    Simple,
    Starred,
    Stmt,
    Subscript,
    name_expr,
)

KNOWN = (
    "property staticmethod classmethod abstractmethod abstractproperty setter getter deleter override final overload cache "
    "lru_cache cached_property contextmanager asynccontextmanager no_type_check deprecated noraise noalloc tag"
).split(" ")
HOOK = "__init_subclass__"


def word(s: str) -> str:
    """A class's or a module's name as a part of one that the compiler makes."""
    return "".join([chr(c) if chr(c).isalnum() and c < 128 else "_" for c in s.encode("utf-8")])


def last_part(m: str) -> str:
    return m.rpartition(".")[2]


# -- a method under a decorator of the program's -----------------------------------------------------------------------


class DecoratedMethods:
    """An attribute of the class, the decorator's result, and the method under a name of its own that the function given to the
    decorator calls:

    @log                                def _snk_function_m_C_snk_as_go():
    def go(self, x): ...    -->             def go(self, *a, **k): return C._snk_plain_m_C_snk_as_go(self, *a, **k)
                                            return go
                                        class C:
                                            def _snk_plain_m_C_snk_as_go(self, x): ...
                                            go = log(_snk_function_m_C_snk_as_go())"""

    def __init__(self, stem: str, ss: list[Stmt]) -> None:
        self.file = word(stem)
        self.imported: dict[str, str] = {}
        self.modules: dict[str, bool] = {}
        self.assigned: Names = assigned_names(ss)
        self.defined: dict[str, bool] = {}
        for s in ss:
            self.defined[binds_top(s)] = True
        self.imports(ss)

    def imports(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case ImportFrom(_, names, _):
                    for a in names:
                        self.imported[shown(a)] = a.name
                case Import(names):
                    for a in names:
                        self.modules[a.name.partition(".")[0] if a.asname is None else a.asname] = True
                case _:
                    pass
            for b in blocks(s):
                self.imports(b)

    def known(self, d: Expr) -> bool:
        """What the compiler knows, by the names that the module has for it."""
        match d.e:
            case Call(f, _, _):
                x = f
            case _:
                x = d
        match x.e:
            case Name(n):
                if n in self.imported:
                    return self.imported[n] in KNOWN
                return n in KNOWN and n not in self.defined and n not in self.assigned
            case Attribute(Expr(e=Name(m)), n) if m in self.modules:
                return n in KNOWN
            case Attribute(_, n):
                return n in ["setter", "getter", "deleter"]
            case _:
                return False

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case ClassDef(name, bases, keywords, body, decorators, type_params):
                    made: list[Stmt] = []
                    times: dict[str, int] = {}
                    inside: list[Stmt] = []
                    for b in body:
                        inside.extend(self.member(name, b, made, times))
                    out.extend(made)
                    out.append(Stmt(ClassDef(name, bases, keywords, inside, decorators, type_params), s.loc))
                case _:
                    out.append(map_blocks(self.block, s))
        return out

    def member(self, cname: str, s: Stmt, made: list[Stmt], times: dict[str, int]) -> list[Stmt]:
        match s.s:
            case FunctionDef() as f:
                ds = f.decorators
                bare = f.is_async or f.name == "__init__" or len(f.args.posonlyargs) + len(f.args.args) == 0
                if bare or len(ds) == 0 or any(self.known(d) for d in ds):
                    return [s]
                nth = times.get(f.name, 0)  # (a name defined again: another method)
                times[f.name] = nth + 1
                again = "" if nth == 0 else str(nth)
                whose = f"{self.file}_{word(cname)}{again}_snk_as_{f.name}"
                plain, make = "_snk_plain_" + whose, MADE_FUNCTION + whose
                m = Places(ds[0].loc)
                made.append(self.function(m, cname, f, plain, make))
                value = m.e(0, Call(m.e(0, Name(make)), [], []))
                for d in reversed(ds):
                    value = Expr(Call(d, [value], []), d.loc)
                own = FunctionDef(plain, f.args, f.body, [], f.returns, f.type_params, f.is_async)
                return [Stmt(own, s.loc), m.s(4, Assign([m.e(4, Name(f.name))], value))]
            case _:
                return [s]

    def function(self, m: Places, cname: str, f: FunctionDef, plain: str, make: str) -> Stmt:
        at = m.at(0)
        rest = [m.e(1, Name("self")), m.e(2, Starred(m.e(2, Name("a"))))]
        kws = [Keyword(None, m.e(3, Name("k")), at)]
        call = m.e(1, Call(m.e(1, Attribute(m.e(1, Name(cname)), plain)), rest, kws))
        doc = [f.body[0]] if is_doc(f.body[0]) else []
        args = Arguments([], [Arg("self", None, at)], Arg("a", None, at), [], [], Arg("k", None, at), [])
        inner = FunctionDef(f.name, args, doc + [m.s(2, Return(call))], [], None, [], False)
        body = [m.s(1, inner), m.s(3, Return(m.e(3, Name(f.name))))]
        return m.s(0, FunctionDef(make, Arguments([], [], None, [], [], None, []), body, [], None, [], False))


# -- __init_subclass__ ------------------------------------------------------------------------------------------------


class SubclassHooks:
    """A class's __init_subclass__ as a class method under a name of its own, which a statement after each class below calls. The
    compiler knows the classes of all the program's modules; here those of the module itself."""

    def __init__(self, stem: str) -> None:
        self.here = stem
        self.imported: dict[str, tuple[str, str]] = {}
        self.modules: dict[str, str] = {}
        self.local: dict[str, bool] = {}
        self.above: dict[str, str] = {}  # a class: the class whose hook it is given; itself where it has its own

    def names(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case ImportFrom(m, names, _):
                    for a in names:
                        if a.name != "*":
                            if m is not None:
                                self.imported[shown(a)] = (last_part(m), a.name)
                            self.modules[shown(a)] = a.name
                case Import(names):
                    for a in names:
                        if a.asname is not None:
                            self.modules[a.asname] = last_part(a.name)
                case ClassDef(name=name, body=body):
                    self.local[name] = True
                    self.names(body)
                case _:
                    for b in blocks(s):
                        self.names(b)

    def base_of(self, name: str, b: Expr) -> str:
        """The class of the module that a base of the class is, or ""."""
        match b.e:
            case Name(n):
                if n != name and n in self.local:
                    return n
                if n in self.imported and self.imported[n][0] == self.here:
                    return self.imported[n][1]
                return ""
            case Attribute(Expr(e=Name(m) | Attribute(_, m)), n):
                return n if self.modules.get(m, m) == self.here else ""
            case _:
                return ""

    def hook(self, name: str, bases: list[Expr]) -> str:
        """The class above whose hook runs for a class of these bases, or ""."""
        for b in bases:
            n = self.base_of(name, b)
            if n in self.above:
                return self.above[n]
        return ""

    def find(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case ClassDef(name=name, bases=bases, body=body):
                    if name not in self.above:
                        if any(is_hook(b) for b in body):
                            self.above[name] = name
                        else:
                            up = self.hook(name, bases)
                            if up != "":
                                self.above[name] = up
                    self.find(body)
                case _:
                    for b in blocks(s):
                        self.find(b)

    def hook_name(self, name: str) -> str:
        return f"_snk_init_subclass_{word(self.here)}_of_{word(name)}"

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case ClassDef(name, bases, keywords, body, decorators, type_params):
                    up = self.hook(name, bases)
                    inside = self.block([self.method(name, up, b) for b in body])
                    kept = keywords if up == "" else [k for k in keywords if k.arg == "metaclass"]
                    out.append(Stmt(ClassDef(name, bases, kept, inside, decorators, type_params), s.loc))
                    if up != "":
                        m = Places(s.loc)  # (the class statement's line, and no other statement's place)
                        called = m.e(1, Attribute(m.e(1, Name(name)), self.hook_name(up)))
                        out.append(m.s(1, ExprStmt(m.e(1, Call(called, [], keywords)))))
                case _:
                    out.append(map_blocks(self.block, s))
        return out

    def method(self, name: str, up: str, s: Stmt) -> Stmt:
        match s.s:
            case FunctionDef() as f if f.name == HOOK:
                marks = [name_expr("classmethod", s.loc)] + [d for d in f.decorators if not is_name(d, "classmethod")]
                body = self.super_calls(up, f.body)
                own = FunctionDef(self.hook_name(name), f.args, body, marks, f.returns, f.type_params, f.is_async)
                return Stmt(own, s.loc)
            case _:
                return s

    def super_calls(self, up: str, ss: list[Stmt]) -> list[Stmt]:
        return [self.super_call(up, map_blocks(lambda b: self.super_calls(up, b), s)) for s in ss]

    def super_call(self, up: str, s: Stmt) -> Stmt:
        match s.s:
            case ExprStmt(
                Expr(e=Call(Expr(e=Attribute(Expr(e=Call(Expr(e=Name("super")), [], [])), "__init_subclass__")), args, kws)) as x
            ):
                at = x.loc
                if up != "":
                    above = Expr(Call(name_expr("super", at), [], []), at)
                    called = Expr(Attribute(above, self.hook_name(up)), at)
                    return Stmt(ExprStmt(Expr(Call(called, args, kws), at)), s.loc)
                if len(args) == 0 and len(kws) == 0:
                    return Stmt(Simple("Pass"), s.loc)
                keys: list[Expr | None] = []
                for k in kws:
                    arg = k.arg
                    keys.append(None if arg is None else Expr(Constant("str", arg.encode("utf-8")), k.value.loc))
                given = Expr(Dict(keys, [k.value for k in kws]), at)
                says = Expr(Constant("str", b".__init_subclass__() takes no keyword arguments"), at)
                text = Expr(BinOp(Expr(Attribute(name_expr("cls", at), "__name__"), at), "Add", says), at)
                error = Expr(Call(name_expr(hidden_builtin("TypeError"), at), [text], []), at)
                return Stmt(If(given, [Stmt(Raise(error, None), s.loc)], []), s.loc)
            case _:
                return s

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        self.names(ss)
        self.find(ss)
        return ss if len(self.above) == 0 else self.block(ss)


def is_hook(s: Stmt) -> bool:
    match s.s:
        case FunctionDef(name):
            return name == HOOK
        case _:
            return False


def is_name(x: Expr, name: str) -> bool:
    match x.e:
        case Name(n):
            return n == name
        case _:
            return False


# -- field(default_factory=lambda: ...) -------------------------------------------------------------------------------


def of_field(hint: Expr, x: Expr) -> Expr | None:
    """The result's hint of a factory that writes out a list, a dict or a set: one of the field's items."""
    match hint.e:
        case Subscript(b, _):
            of = b
        case _:
            of = hint
    if is_name(of, "object") or is_name(of, "Any"):
        return name_expr("Any", x.loc)  # (what a field of any value is given is an Any at once)
    match x.e:
        case List() | ListComp():
            return hint if is_name(of, "list") else None
        case Dict() | DictComp():
            return hint if is_name(of, "dict") else None
        case Set() | SetComp():
            return hint if is_name(of, "set") else None
        case _:
            return None


def named_factories(ss: list[Stmt]) -> list[Stmt]:
    """field(default_factory=lambda: e) in a class: a function of the module before the class."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                made: list[Stmt] = []
                inside = [field_factory(name, s.loc, b, made) for b in body]
                out.extend(made)
                out.append(Stmt(ClassDef(name, bases, keywords, inside, decorators, type_params), s.loc))
            case _:
                out.append(s)
    return out


def field_factory(cname: str, loc: Loc, s: Stmt, made: list[Stmt]) -> Stmt:
    match s.s:
        case AnnAssign(Expr(e=Name(n)) as t, a, Expr(e=Call(f, args, kws)) as v, simple):
            given: list[Keyword] = []
            for k in kws:
                body = factory_of(k)
                if body is None:
                    given.append(k)
                    continue
                fname = f"_snk_factory_{word(cname)}_{n}"
                # (before the class for who asks by line; what is in the class is not in it)
                col = loc.col + 2 + len(made)
                at = Loc(loc.line, col, loc.line, col)
                params = Arguments([], [], None, [], [], None, [])
                ret = Stmt(Return(body), body.loc)
                made.append(Stmt(FunctionDef(fname, params, [ret], [], of_field(a, body), [], False), at))
                given.append(Keyword(k.arg, name_expr(fname, k.value.loc), k.loc))
            return Stmt(AnnAssign(t, a, Expr(Call(f, args, given), v.loc), simple), s.loc)
        case _:
            return s


def factory_of(k: Keyword) -> Expr | None:
    """The body of a lambda without parameters that is a default_factory."""
    match k.value.e:
        case Lambda(args, body) if k.arg == "default_factory" and len(args.all_args()) == 0:
            return body
        case _:
            return None
