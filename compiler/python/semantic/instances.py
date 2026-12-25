# SPDX-License-Identifier: MIT
"""Generic functions and methods whose instances have no end (compiler/ocaml/src/semantic/instances.ml): one that, on a cycle
of calls the program reaches, passes on a type made from its own type parameter (def f[T](x: T): f([x]))."""

from __future__ import annotations

from dataclasses import dataclass

from hir import type_ops
from hir.hir import (
    Call,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Closure,
    Cls,
    CMethod,
    Expr,
    Func,
    FuncRef,
    GenericRef,
    Meth,
    Program,
    Stmt,
    TClass,
    TDict,
    TDictView,
    TFunc,
    TGen,
    TVar,
    Ty,
    children,
    generic_of,
    stmt_exprs,
    sub_blocks,
)
from semantic.unset import own_init
from syntax.pyast import Loc, SourceError

# A function or a method: its key ("f" or "m", its index)
Owner = tuple[str, int]


@dataclass(eq=False)
class Edge:
    """From a type parameter to the callee's whose type argument names it; it grows when that is more than it."""

    source: Owner
    source_name: str
    target: Owner
    target_name: str
    grows: bool
    file: str
    loc: Loc


@dataclass(frozen=True)
class Scoped:
    """A type parameter in sight, and what it is of."""

    name: str
    owner: Owner


def of_func(f: Func) -> Owner:
    return ("f", f.index)


def of_meth(m: Meth) -> Owner:
    return ("m", m.index)


def generic_method(m: Meth) -> Meth:
    """The method of the generic class that m is an instance's of."""
    for k in generic_of(m.cls).methods:
        if k.name == m.name:
            return k
    return m


def bind(names: list[str], ts: list[Ty]) -> list[tuple[str, Ty]]:
    return list(zip(names, ts)) if len(names) == len(ts) else []


class Instances:
    def __init__(self, p: Program) -> None:
        self.p = p
        self.types = type_ops.Types(p)
        self.edges: list[Edge] = []
        self.calls: dict[Owner, list[Owner]] = {}
        self.roots: list[Owner] = []
        self.file = ""

    def add_params(self, t: Ty, out: list[str]) -> None:
        """The type parameters a type names (in the order the OCaml meets them, which chooses the error given)."""
        match t:
            case TVar(n):
                if n not in out:
                    out.append(n)
            case TDict() | TDictView() | TGen():
                for u in reversed(self.types.inside_types(t)):
                    self.add_params(u, out)
            case TFunc(params, r):
                self.add_params(r, out)
                for u in params:
                    self.add_params(u, out)
            case TClass(i) if self.p.classes[i].is_self or self.p.classes[i].origin is None:
                pass
            case _:
                for u in self.types.inside_types(t):
                    self.add_params(u, out)

    def call(self, who: Owner, scope: list[Scoped], x: Expr, callee: Owner, args: list[tuple[str, Ty]]) -> None:
        self.calls.setdefault(who, []).append(callee)
        for name, t in args:
            named: list[str] = []
            self.add_params(t, named)
            for v in reversed(named):
                for s in scope:
                    if s.name == v:
                        at = Loc(x.line, x.col, x.line, x.col)
                        self.edges.append(Edge(s.owner, v, callee, name, not isinstance(t, TVar), self.file, at))
                        break

    def of_class(self, m: Meth, args: list[Expr]) -> list[tuple[str, Ty]]:
        """The class's own type parameters, as the object's type gives them (in the class itself, they are its own)."""
        g = generic_of(m.cls)
        if len(args) == 0:
            return []
        match args[0].ty:
            case TClass(i) if generic_of(self.p.classes[i]) is g:
                c = self.p.classes[i]
                if c.origin is None:
                    own: list[tuple[str, Ty]] = []
                    for n in g.tparams:
                        own.append((n, TVar(n)))
                    return own
                return bind(g.tparams, c.targs)
            case _:
                return []

    def made(self, c: Cls, t: Ty) -> list[tuple[str, Ty]]:
        match t:
            case TClass(i) if self.p.classes[i].origin is not None:
                return bind(generic_of(c).tparams, self.p.classes[i].targs)
            case _:
                return []

    def expr(self, who: Owner, scope: list[Scoped], x: Expr) -> None:
        match x.e:
            case Call(CFunc(f), _) | FuncRef(f):
                self.call(who, scope, x, of_func(f), [])
            case Call(CGeneric(f, ts), _) | GenericRef(f, ts):
                self.call(who, scope, x, of_func(f), bind(f.tparams, ts))
            case Call(CMethod(m), args):
                self.call(who, scope, x, of_meth(generic_method(m)), self.of_class(m, args))
            case Call(CGenericMethod(m, ts), args):
                self.call(who, scope, x, of_meth(generic_method(m)), self.of_class(m, args) + bind(m.tparams, ts))
            case Call(CCtor(c), _):
                init = own_init(c)
                if init is not None:
                    self.call(who, scope, x, of_meth(init), self.made(c, x.ty))
            case Closure(f):
                # its body reads the type parameters around it, and runs for the same instance
                self.body(who, [Scoped(n, of_func(f)) for n in f.tparams] + scope, f.body)
            case _:
                pass
        for y in children(x):
            self.expr(who, scope, y)

    def body(self, who: Owner, scope: list[Scoped], b: list[Stmt]) -> None:
        for s in b:
            for x in stmt_exprs(s):
                self.expr(who, scope, x)
            for c in sub_blocks(s):
                self.body(who, scope, c)

    def start(self, o: Owner, scope: list[Scoped], b: list[Stmt]) -> None:
        if len(scope) == 0:
            self.roots.append(o)
        self.body(o, scope, b)

    def reached(self) -> dict[Owner, bool]:
        out: dict[Owner, bool] = {}
        work = self.roots[:]
        while len(work) > 0:
            o = work.pop()
            if o not in out:
                out[o] = True
                work.extend(self.calls.get(o, []))
        return out

    def leads(self, start: Edge, target: Edge) -> bool:
        """Whether the parameter an edge ends at leads to the one the other starts from."""
        work = [(start.target, start.target_name)]
        seen: dict[tuple[Owner, str], bool] = {}
        while len(work) > 0:
            at = work.pop()
            if at == (target.source, target.source_name):
                return True
            if at not in seen:
                seen[at] = True
                work.extend([(e.target, e.target_name) for e in self.edges if at == (e.source, e.source_name)])
        return False

    def name(self, o: Owner) -> str:
        kind, i = o
        if kind == "f":
            return self.p.functions[i].name
        m = self.p.methods[i]
        return f"{generic_of(m.cls).name}.{m.name}"

    def check(self) -> None:
        """Raises the error of the first such call; `file` is then its module's."""
        for mod in self.p.modules:
            self.file = mod.file
            for item in mod.items:
                match item:
                    case Func():
                        self.start(of_func(item), [Scoped(n, of_func(item)) for n in item.tparams], item.body)
                    case Cls():
                        for m in item.methods:
                            self.start(of_meth(m), [Scoped(n, of_meth(m)) for n in m.tparams + item.tparams], m.body)
                    case _:
                        pass
            # a nested function called by its name: its own type parameters, then those around it
            for f, o in zip(mod.closures, mod.closure_outers):
                around = [Scoped(n, of_func(o)) for n in o.tparams]
                self.body(of_func(f), [Scoped(n, of_func(f)) for n in f.tparams] + around, f.body)
        if not any(e.grows for e in self.edges):
            return
        reached = self.reached()
        for e in self.edges:
            if e.grows and e.source in reached and self.leads(e, e):
                self.file = e.file
                what = f"this call, on a cycle of calls, passes {self.name(e.target)} a type made from its own type parameter {e.source_name}"
                raise SourceError(
                    e.loc, f"{what}: each type is a function of its own when compiled, and there is no end of them"
                )
