# SPDX-License-Identifier: MIT
"""Forms of dynamic code that are written out before anything else is done to its module (compiler/ocaml/src/semantic/dynamic.ml):
functools.cached_property, and a module's names of unions of types."""

from __future__ import annotations

from syntax.ast_map import map_block, map_blocks
from syntax.ast_names import pattern_names
from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.pyast import (
    NO_LOC,
    Alias,
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    AugAssign,
    BinOp,
    Call,
    ClassDef,
    Constant,
    DictComp,
    Expr,
    ExprDesc,
    For,
    FunctionDef,
    GeneratorExp,
    If,
    Import,
    ImportFrom,
    Lambda,
    ListComp,
    Loc,
    Match,
    Name,
    NamedExpr,
    Return,
    SetComp,
    Simple,
    Stmt,
    StmtDesc,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    With,
    name_expr,
)

TYPES = "int str float bool bytes bytearray list dict tuple set frozenset range".split(" ")


def hidden_builtin(n: str) -> str:
    """The built-in of the name, whatever the program calls so."""
    return "$builtin_" + n


def binds_top(s: Stmt) -> str:
    """The one name that a def, a class or an assignment binds (Ast_walk.def_name), or ""."""
    match s.s:
        case FunctionDef(name) | ClassDef(name):
            return name
        case AnnAssign(Expr(e=Name(n))) | Assign([Expr(e=Name(n))], _):
            return n
        case _:
            return ""


def shown(a: Alias) -> str:
    return a.name if a.asname is None else a.asname


# -- functools.cached_property ------------------------------------------------------------------------------------------


class Places:
    """Makes the nodes of one place, each group some columns after it."""

    def __init__(self, loc: Loc) -> None:
        self.loc = loc

    def at(self, k: int) -> Loc:
        l = self.loc
        return Loc(l.line, l.col + k, l.end_line, l.end_col)

    def e(self, k: int, d: ExprDesc) -> Expr:
        return Expr(d, self.at(k))

    def s(self, k: int, d: StmtDesc) -> Stmt:
        return Stmt(d, self.at(k))


class CachedProperties:
    """A property that computes its value at the first read and keeps it in an attribute of its own:

    @cached_property              def _snk_compute_total(self): ...
    def total(self): ...    -->   @property
                                  def total(self):
                                      if not hasattr(self, "_snk_cached_total"):
                                          self._snk_cached_total = self._snk_compute_total()
                                      return self._snk_cached_total
                                  @total.setter
                                  def total(self, value): self._snk_cached_total = value"""

    def __init__(self) -> None:
        self.named: list[str] = []
        self.modules: list[str] = []

    def imports(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case Import(names):
                    self.modules.extend([shown(a) for a in names if a.name == "functools"])
                    out.append(s)
                case ImportFrom("functools", names, 0):
                    ours = [shown(a) for a in names if a.name == "cached_property"]
                    rest = [a for a in names if a.name != "cached_property"]
                    self.named.extend(ours)
                    if len(ours) == 0:
                        out.append(s)
                    else:
                        out.append(Stmt(Simple("Pass") if len(rest) == 0 else ImportFrom("functools", rest, 0), s.loc))
                case _:
                    out.append(map_blocks(self.imports, s))
        return out

    def is_cached(self, d: Expr) -> bool:
        match d.e:
            case Name(n):
                return n in self.named
            case Attribute(Expr(e=Name(m)), "cached_property"):
                return m in self.modules
            case _:
                return False

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case ClassDef(name, bases, keywords, body, decorators, type_params):
                    inside: list[Stmt] = []
                    for t in body:
                        inside.extend(self.member(t))
                    out.append(Stmt(ClassDef(name, bases, keywords, inside, decorators, type_params), s.loc))
                case _:
                    out.append(map_blocks(self.block, s))
        return out

    def member(self, s: Stmt) -> list[Stmt]:
        match s.s:
            case FunctionDef() as f if len(f.decorators) == 1 and len(f.args.args) == 1 and self.is_cached(f.decorators[0]):
                return written_out(s, f, f.decorators[0].loc)
            case _:
                return self.block([s])

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        body = self.imports(ss)
        return body if len(self.named) == 0 and len(self.modules) == 0 else self.block(body)


def written_out(s: Stmt, f: FunctionDef, loc: Loc) -> list[Stmt]:
    m = Places(loc)
    a = f.args
    me = a.args[0]
    held = "_snk_cached_" + f.name

    def kept(k: int) -> Expr:
        return m.e(k, Attribute(m.e(k, Name(me.name)), held))

    compute = FunctionDef("_snk_compute_" + f.name, a, f.body, [], f.returns, f.type_params, f.is_async)
    has = m.e(1, Call(m.e(1, Name(hidden_builtin("hasattr"))), [m.e(1, Name(me.name)), m.e(1, Constant("str", held.encode("utf-8")))], []))
    made = m.e(2, Call(m.e(2, Attribute(m.e(2, Name(me.name)), compute.name)), [], []))
    first = m.s(1, If(m.e(1, UnaryOp("Not", has)), [m.s(2, Assign([kept(2)], made))], []))
    body = [first, m.s(3, Return(kept(3)))]
    get = FunctionDef(f.name, a, body, [m.e(0, Name("property"))], f.returns, f.type_params, f.is_async)
    two = [me, Arg("value", me.annotation, me.loc)]
    params = Arguments(a.posonlyargs, two, a.vararg, a.kwonlyargs, a.kw_defaults, a.kwarg, a.defaults)
    setter = m.e(4, Attribute(m.e(4, Name(f.name)), "setter"))
    store = m.s(5, Assign([kept(5)], m.e(5, Name("value"))))
    put = FunctionDef(f.name, params, [store], [setter], None, f.type_params, f.is_async)
    return [Stmt(compute, s.loc), m.s(0, get), m.s(4, put)]


# -- the names a module binds -----------------------------------------------------------------------------------------


class Bound:
    """The names a module binds anywhere, a parameter's among them: how many times each."""

    def __init__(self) -> None:
        self.times: dict[str, int] = {}

    def add(self, names: list[str]) -> None:
        for n in names:
            self.times[n] = self.times.get(n, 0) + 1

    def once(self, name: str) -> bool:
        return self.times.get(name, 0) == 1

    def params(self, a: Arguments) -> None:
        self.add([x.name for x in a.all_args()])

    def expr(self, x: Expr) -> None:
        match x.e:
            case Lambda(a, _):
                self.params(a)
            case NamedExpr(t, _):
                self.add(target_names(t))
            case ListComp(_, gs) | SetComp(_, gs) | GeneratorExp(_, gs) | DictComp(_, _, gs):
                for g in gs:
                    self.add(target_names(g.target))
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(s)

    def stmt(self, s: Stmt) -> None:
        for x in own_exprs(s):
            self.expr(x)
        match s.s:
            case FunctionDef(name, args, body):
                self.add([name])
                self.params(args)
                self.block(body)
            case ClassDef(name, _, _, body):
                self.add([name])
                self.block(body)
            case Import(names):
                self.add([a.name.split(".")[0] if a.asname is None else a.asname for a in names])
            case ImportFrom(_, names):
                self.add([shown(a) for a in names])
            case Assign(ts, _):
                for t in ts:
                    self.add(target_names(t))
            case AnnAssign(t) | AugAssign(t) | For(t):
                self.add(target_names(t))
            case With(items, _):
                for i in items:
                    if i.target is not None:
                        self.add(target_names(i.target))
            case Try(_, hs):
                self.add([h.name for h in hs if h.name is not None])
            case Match(_, cases):
                for k in cases:
                    self.add(pattern_names(k.pattern))
            case _:
                pass
        for b in blocks(s):
            self.block(b)


# -- T = int | str --------------------------------------------------------------------------------------------------------


def is_typing(x: Expr, name: str) -> bool:
    match x.e:
        case Name(n) | Attribute(Expr(e=Name("typing")), n):
            return n == name
        case _:
            return False


class UnionAliases:
    """A module's `T = int | str` (or Union[int, str], Optional[A]), bound once, is the alias it is meant as: isinstance(x, T)
    asks for its members, and where no other expression reads T the assignment is `T: TypeAlias = int | str`."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.bound = Bound()
        self.bound.block(ss)
        self.classes: dict[str, bool] = {}
        self.aliases: dict[str, Expr] = {}
        self.read: dict[str, bool] = {}
        for s in ss:
            match s.s:
                case ClassDef(name) if self.bound.once(name):
                    self.classes[name] = True
                case _:
                    pass

    def either(self, a: Expr | None, b: Expr | None, loc: Loc) -> Expr | None:
        return None if a is None or b is None else Expr(BinOp(a, "BitOr", b), loc)

    def union(self, x: Expr) -> Expr | None:
        """The union x is, its typing forms and aliases written out; None where a member may be no type."""
        match x.e:
            case BinOp(a, "BitOr", b):
                return self.either(self.member(a), self.member(b), x.loc)
            case Subscript(u, Expr(e=Tuple(xs))) if len(xs) > 0 and is_typing(u, "Union"):
                all_of = self.member(xs[0])
                for y in xs[1:]:
                    all_of = self.either(all_of, self.member(y), x.loc)
                return all_of
            case Subscript(o, y) if is_typing(o, "Optional"):
                return self.either(self.member(y), Expr(Constant("None", b""), y.loc), x.loc)
            case _:
                return None

    def member(self, x: Expr) -> Expr | None:
        match x.e:
            case Constant("None"):
                return x
            case Name(n) if n in self.aliases:
                return self.aliases[n]
            case Name(n) if n in self.classes or (n in TYPES and n not in self.bound.times):
                return x
            case _:
                return self.union(x)

    def types(self, t: Expr) -> Expr:
        match t.e:
            case Name(n) if n in self.aliases:
                return Expr(self.aliases[n].e, t.loc)
            case Tuple(xs):
                return Expr(Tuple([self.types(x) for x in xs]), t.loc)
            case BinOp(a, "BitOr", b):
                return Expr(BinOp(self.types(a), "BitOr", self.types(b)), t.loc)
            case _:
                return t

    def asked(self, x: Expr) -> Expr:
        match x.e:
            case Call(Expr(e=Name("isinstance" | "issubclass")) as f, [y, t], []):
                return Expr(Call(f, [y, self.types(t)], []), x.loc)
            case _:
                return x

    def see(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.aliases:
                self.read[n] = True
            case _:
                pass
        return x

    def alias_of(self, s: Stmt) -> str:
        match s.s:
            case Assign([Expr(e=Name(n))], _) if n in self.aliases:
                return n
            case _:
                return ""

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        for s in ss:
            match s.s:
                case Assign([Expr(e=Name(n))], Expr(e=BinOp(_, "BitOr", _) | Subscript()) as v):
                    u = self.union(v)
                    if u is not None and self.bound.once(n):
                        self.aliases[n] = u
                case _:
                    pass
        if len(self.aliases) == 0:
            return ss
        body = map_block(self.asked, ss)
        # (the expressions, not the hints: a map leaves those)
        map_block(self.see, [s for s in body if self.alias_of(s) == ""])
        out: list[Stmt] = []
        for s in body:
            n = self.alias_of(s)
            if n == "" or n in self.read:
                out.append(s)
            else:
                match s.s:
                    case Assign([t], _):
                        out.append(Stmt(AnnAssign(t, name_expr("TypeAlias", NO_LOC), self.aliases[n], True), s.loc))
                    case _:
                        pass
        return out
