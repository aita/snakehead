# SPDX-License-Identifier: MIT
"""Decorators written in the program (compiler/ocaml/src/syntax/decorate.ml; docs/design/decorators.md), rewritten on each
module right after it is parsed, before its imports are resolved:

    @a(1)                          def _decorated_f(x: int) -> int:
    @b                                 ...
    def f(x: int) -> int:          f = a(1)(b(_decorated_f))
        ...

which is what CPython runs: f is a module variable (a local, in a function's body) holding the function value the
decorators give. Where every decorator of f only wraps (wrappers.py), f is the wrapper itself, and the application is
only checked (CHECKED); a ParamSpec decorator has this form only. The decorators the compiler knows (@noalloc,
@overload, @dataclass, @property...) stay on the definition. functools.wraps(f) on a def of a function's body is
dropped: what it copies cannot be read from a function value."""

from __future__ import annotations

from syntax import memo
from syntax.ast_map import Mapper, map_block, map_blocks
from syntax.ast_names import assigned_names, binding_sites, main_guard, scope_bindings
from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.ctxmgr import Facts, Used, after_doc, contains_yield, import_at, import_one
from syntax.made import DECORATED, made
from syntax.pyast import (
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    Call,
    ClassDef,
    Constant,
    DictComp,
    Expr,
    ExprStmt,
    FunctionDef,
    GeneratorExp,
    If,
    Import,
    ImportFrom,
    Keyword,
    Lambda,
    ListComp,
    Loc,
    Name,
    SetComp,
    Simple,
    SourceError,
    Stmt,
    StmtDesc,
    name_expr,
)
from syntax.wrappers import (
    Expansion,
    Functions,
    NotWritten,
    Shape,
    Wrapping,
    alias_name,
    expand_method,
    functions,
    is_paramspec,
    is_wraps,
    kept,
    root,
    state_names,
    transparent,
    uses,
    with_body,
    with_decorators,
    with_name,
)

CHECKED = "$decorated"  # the statement `$decorated(d(f))`: an application checked and not run
ANY = "$any"  # the annotation of a variable of dynamic code
CLASS = "$decorated_class"  # `$decorated_class(d(C), d)`: d called with the class, which it must give back

KNOWN_MODULES = [
    "snakehead",
    "snakehead.pragma",
    "snakehead.types",
    "snakehead.runtime",
    "typing",
    "abc",
    "dataclasses",
    "contextlib",
    "functools",
    "enum",
    "warnings",
]
# those modules' decorators, which stay known where the module does not import them (the checker asks for the import)
KNOWN_NAMES = [
    "noalloc",
    "noraise",
    "final",
    "override",
    "overload",
    "cpp",
    "contextmanager",
    "dataclass",
    "abstractmethod",
    "staticmethod",
    "classmethod",
    "property",
]
CACHES = ["cache", "lru_cache"]
DOCS = "(docs/design/decorators.md)"
NOT_HERE = "it is not a function of this module"

Names = dict[str, bool]


def is_def_extern(d: Expr) -> bool:
    """`@ffi.def_extern()`, on a function C calls: the compiler's own, where `ffi` comes from a module cffi made."""
    match d.e:
        case Attribute(Expr(e=Name()), "def_extern") | Call(Expr(e=Attribute(Expr(e=Name()), "def_extern"))):
            return True
        case _:
            return False


def top_names(ss: list[Stmt]) -> Names:
    """The names the module's top binds: True for the program's, False for a known module's."""
    out: Names = {}
    bind_top(ss, out)
    for n in assigned_names(ss):
        out[n] = True
    return out


def bind_top(ss: list[Stmt], out: Names) -> None:
    for s in ss:
        match s.s:
            case FunctionDef(name) | ClassDef(name):
                out[name] = True
            case ImportFrom(m, names, level):
                own = level > 0 or ("" if m is None else m) not in KNOWN_MODULES
                for a in names:
                    out[a.name if a.asname is None else a.asname] = own
            case Import(names):
                for a in names:
                    out[alias_name(a.name, a.asname)] = a.name not in KNOWN_MODULES
            case _:
                pass
        for b in blocks(s):
            bind_top(b, out)


def any_decorator(ss: list[Stmt]) -> bool:
    for s in ss:
        match s.s:
            case FunctionDef(body=body, decorators=marks) | ClassDef(body=body, decorators=marks):
                if len(marks) > 0 or any_decorator(body):
                    return True
            case _:
                pass
        if any(any_decorator(b) for b in blocks(s)):
            return True
    return False


def functools_wraps(ss: list[Stmt], out: Names) -> None:
    """functools.wraps, as the module names it: in any scope."""
    for s in ss:
        match s.s:
            case ImportFrom("functools", names, 0):
                for a in names:
                    if a.name == "wraps":
                        out["wraps" if a.asname is None else a.asname] = True
            case Import(names):
                for a in names:
                    if a.name == "functools":
                        out[("functools" if a.asname is None else a.asname) + ".wraps"] = True
            case FunctionDef(body=body) | ClassDef(body=body):
                functools_wraps(body, out)
            case _:
                pass
        for b in blocks(s):
            functools_wraps(b, out)


def functools_caches(ss: list[Stmt], out: dict[str, str]) -> None:
    """functools.cache and lru_cache, the same, at the module's top."""
    for s in ss:
        match s.s:
            case ImportFrom("functools", names, 0):
                for a in names:
                    if a.name in CACHES:
                        out[a.name if a.asname is None else a.asname] = a.name
            case Import(names):
                for a in names:
                    if a.name == "functools":
                        for n in CACHES:
                            out[("functools" if a.asname is None else a.asname) + "." + n] = n
            case _:
                pass
        for b in blocks(s):
            functools_caches(b, out)


def named(names: list[str], d: Expr) -> bool:
    match d.e:
        case Name(n) | Attribute(Expr(e=Name()), n):
            return n in names
        case _:
            return False


def bodyless(ss: list[Stmt]) -> bool:
    for s in ss:
        match s.s:
            case Simple("Pass") | ExprStmt(Expr(e=Constant("ellipsis" | "str"))):
                pass
            case _:
                return False
    return True


def call_one(f: Expr, x: Expr) -> Expr:
    return Expr(Call(f, [x], []), f.loc)


def assign(n: str, v: Expr) -> Stmt:
    return Stmt(Assign([name_expr(n, v.loc)], v), v.loc)


def checked(applied: Expr) -> Stmt:
    return Stmt(ExprStmt(Expr(Call(name_expr(CHECKED, applied.loc), [applied], []), applied.loc)), applied.loc)


def mark_place(s: Stmt, first: Loc) -> Loc:
    """The place of a decorated definition: its first decorator's `@`. A wrapper's is its decorator's name: each has a
    place of its own (the uses in a scope and the warnings go by it), none after the statement that applies them."""
    return Loc(first.line, max(0, first.col - 1), s.loc.end_line, s.loc.end_col)


class InClass:
    """The class whose body is being read: its name, "" for a class of a function's or of a block, whose methods'
    decorators the checker rejects; and the names its body binds, which hide the module's there."""

    def __init__(self, name: str, names: Names) -> None:
        self.name = name
        self.names = names


class Local:
    """A decorator's argument read into a local of the wrapper."""

    def __init__(self, name: str, held: str, annotation: Expr) -> None:
        self.name = name
        self.held = held
        self.annotation = annotation


class Held:
    """The arguments of a decorator that its wrapper uses, each a module variable of the parameter's type (written in as
    constants, a test of one, `if n == 0`, would be decided when compiling): the statements that set them, their names by
    the parameters', and the locals that the wrapper reads at its start. Also the decorator's variables, each a module
    variable of this application's, by their names, and the wrapping with them in its wrapper."""

    def __init__(self, wrapping: Wrapping, after: Loc) -> None:
        self.wrapping = wrapping
        self.after = after
        self.vars: dict[str, str] = {}
        self.sets: list[Stmt] = []
        self.names: dict[str, str] = {}
        self.locals: list[Local] = []

    def with_locals(self, g: FunctionDef, d: Loc) -> FunctionDef:
        at = d
        if len(g.body) > 0:
            l = g.body[0].loc
            at = Loc(l.line, l.col, l.line, l.col)
        first: list[Stmt] = []
        for x in self.locals:
            first.append(Stmt(AnnAssign(name_expr(x.name, at), x.annotation, name_expr(x.held, at), True), at))
        return with_body(g, g.args, first + g.body)

    def keep(self, name: str, to: str) -> None:
        w = self.wrapping
        body = kept(name, to, w.wrapper.body)
        if body is None:
            raise ValueError("a wrapper with another variable of the name")
        f = with_body(w.wrapper, w.wrapper.args, body)
        self.vars[name] = to
        self.wrapping = Wrapping(w.param, f, w.loc, w.wrapped, w.spec, w.result, w.state)

    def before(self, target: str, shown: str, returns: Expr | None) -> list[Stmt]:
        """What sets the decorator's variables, once it is known what the wrapper calls (`target`, whose __name__ is
        `shown`) and gives."""
        return [Stmt(Setting(self, target, shown, returns).stmt(s.s), self.after) for s in self.wrapping.state]


class Setting:
    """A statement of a decorator's state as one of the module's."""

    def __init__(self, held: Held, target: str, shown: str, returns: Expr | None) -> None:
        self.held = held
        self.target = target
        self.shown = shown
        self.returns = returns

    def place(self, x: Expr) -> Expr:
        """At the place of the decorator's end, the result's type parameter written in a str replaced."""
        return Mapper(self.placed).expr(Mapper(lambda y: Expr(y.e, self.held.after)).expr(x))

    def placed(self, x: Expr) -> Expr:
        match x.e:
            case Call(f, xs, kws):
                return Expr(Call(f, xs, [Keyword(k.arg, k.value, self.held.after) for k in kws]), x.loc)
            case Constant("str", text):
                if self.is_result(text.decode("utf-8")):
                    return self.place(x if self.returns is None else self.returns)
                return x
            case _:
                return x

    def is_result(self, name: str) -> bool:
        return name != "" and name == self.held.wrapping.result

    def typed(self, x: Expr) -> Expr:
        match x.e:
            case Name(n):
                r = self.returns
                return Expr(r.e, x.loc) if r is not None and self.is_result(n) else x
            case _:
                return x

    def value(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(Expr(e=Name(n)), "__name__") if n == self.target:
                return Expr(Constant("str", self.shown.encode("utf-8")), x.loc)
            case Name(n):
                if n == self.held.wrapping.param:
                    return name_expr(self.target, x.loc)
                if n in self.held.vars:
                    return name_expr(self.held.vars[n], x.loc)
                return name_expr(self.held.names[n], x.loc) if n in self.held.names else x
            case _:
                return x

    def final(self, x: Expr) -> Expr:
        return self.place(Mapper(self.value).expr(x))

    def stmt(self, s: StmtDesc) -> StmtDesc:
        match s:
            case AnnAssign(t, a, v, simple):
                annotation = Mapper(self.typed).expr(self.place(a))
                return AnnAssign(self.final(t), annotation, None if v is None else self.final(v), simple)
            case Assign(ts, v):
                return Assign([self.final(t) for t in ts], self.final(v))
            case ExprStmt(x):
                return ExprStmt(self.final(x))
            case _:
                return s


class Decorated:
    """What stands for a definition, and what follows its class."""

    def __init__(self, here: list[Stmt], after: list[Stmt]) -> None:
        self.here = here
        self.after = after


class Applied:
    """A decorator of a class as it is called, and as it is written."""

    def __init__(self, d: Expr, as_written: Expr) -> None:
        self.d = d
        self.as_written = as_written


class Rewriter:
    def __init__(self, ss: list[Stmt], wraps: Names, caches: dict[str, str], facts: Facts, file: str, dynamic: bool) -> None:
        self.whole = ss
        self.wraps = wraps
        self.caches = caches
        self.facts = facts
        self.dynamic = dynamic
        base = file.split("/")[-1]
        dot = base.rfind(".")
        self.stem = base[:dot] if dot > 0 else base  # (of the file's name)
        self.top = top_names(ss)
        self.used: Used | None = None  # (asked once a name is made)
        self.funcs: Functions = functions(ss)
        self.values: Names = {}  # the functions of the module's top that are variables now
        self.overloaded: Names = {}
        for s in ss:
            match s.s:
                case FunctionDef(name, _, _, marks):
                    if any(root(d) == "overload" or root(d) == "typing" for d in marks):
                        self.overloaded[name] = True
                case _:
                    pass
        self.copies = 0  # the wrappers written out so far
        self.cacheinfo = ""
        self.after_class: list[Stmt] = []  # what the decorated methods of the class being read leave for after it

    def fresh(self, name: str) -> str:
        return self.fresh_part([name])

    def fresh_part(self, parts: list[str]) -> str:
        """A name made of a function, or of parts of it."""
        used = Used(self.whole) if self.used is None else self.used
        self.used = used
        n = made(DECORATED, parts)
        k = 1
        while n in used.names:
            k += 1
            n = made(DECORATED, parts + [str(k)])
        used.names[n] = True
        return n

    def copy(self) -> int:
        self.copies += 1
        return self.copies

    def source(self, made: str, line: int, name: str) -> None:
        self.facts.source_names[(made, line)] = name

    # -- questions of a decorator --

    def later(self, d: Expr) -> bool:
        n = root(d)
        for s in self.whole:
            match s.s:
                case FunctionDef(name):
                    if name == n and s.loc.line > d.loc.line:
                        return True
                case _:
                    pass
        return False

    def shadowed(self, scopes: list[Names], d: Expr) -> bool:
        n = root(d)
        return n == "" or any(n in t for t in scopes)

    def user(self, scopes: list[Names], d: Expr) -> bool:
        """Whether the program wrote the decorator, in a scope inside those given."""
        if is_def_extern(d):
            return False
        n = root(d)
        if self.shadowed(scopes, d):
            return True
        return self.top[n] if n in self.top else n not in KNOWN_NAMES

    def function(self, d: Expr) -> FunctionDef | None:
        return self.funcs.get(root(d))

    def check_typed(self, d: Expr, name: str) -> None:
        """An unannotated decorator is mypy's untyped decorator."""
        g = self.function(d)
        if g is None:
            return
        a = g.args
        if g.returns is None or any(x.annotation is None for x in a.posonlyargs + a.args + a.kwonlyargs):
            what = f"an untyped decorator makes {name} untyped (mypy --strict: disallow_untyped_decorators)"
            raise SourceError(d.loc, f"{what}: annotate {root(d)}")

    def shape(self, scopes: list[Names], d: Expr) -> Shape:
        if self.shadowed(scopes, d):
            raise NotWritten(NOT_HERE)
        if self.later(d):
            # CPython raises NameError there, as the value form's check of the initialisation's order says
            raise NotWritten("it is defined only later in the module (CPython raises NameError here)")
        return transparent(self.wraps, self.funcs, d)

    # -- a decorated function --

    def arguments(self, of: list[str], d: Expr, shape: Shape) -> Held:
        # (their place is the decorator's end, its start being the wrapper's; after the wrapper, whose uses are else
        # taken for theirs)
        after = Loc(d.loc.end_line, d.loc.end_col, d.loc.end_line, d.loc.end_col)
        w = shape.wrapping
        out = Held(w, after)
        used = [g for g in shape.given if uses(g.name, w.wrapper.body) or uses(g.name, w.state)]
        for g in used:
            x = self.fresh_part(of + [g.name])
            out.names[g.name] = x
            out.sets.append(Stmt(AnnAssign(name_expr(x, after), g.annotation, g.value, True), after))
        # (one of another type than a number, a str or a bool, `str | None`: read into a local of the wrapper first,
        # which its tests narrow, as they do the closure's variable)
        for g in used:
            match g.annotation.e:
                case Name("int" | "float" | "str" | "bool"):
                    pass
                case _:
                    l = self.fresh_part(of + [g.name])
                    out.locals.append(Local(l, out.names[g.name], g.annotation))
                    out.names[g.name] = l
        for n in state_names(w.state):
            out.keep(n, self.fresh_part(of + [n]))
        return out

    def decorated(
        self, at_top: bool, scopes: list[Names], s: Stmt, f: FunctionDef, ds: list[Expr], kept: list[Expr]
    ) -> list[Stmt]:
        first = f.decorators[0].loc
        at = mark_place(s, first)
        if (f.is_async or contains_yield(f.body)) and not self.dynamic:
            what = "a decorator on a generator or an async function is not supported yet"
            raise SourceError(first, what + ": such a one is not a function value here")
        if at_top and f.name in self.overloaded:
            raise SourceError(first, "a decorator on an overloaded function is not supported")
        for k in kept:
            if is_def_extern(k):
                what = "def_extern() on a decorated function is not supported"
                raise SourceError(k.loc, what + ": put it on a function of its own that calls this one")
        if len(kept) > 0 and kept[0].loc.line < ds[-1].loc.line:
            what = "this decorator is on the function other decorators give"
            raise SourceError(kept[0].loc, what + ": put it below them, next to the def")
        if not self.dynamic:
            for d in ds:
                if not self.shadowed(scopes, d):
                    self.check_typed(d, f.name)
        shapes: list[Shape] = []
        failed: list[tuple[Expr, str]] = []
        for d in ds:
            try:
                shapes.append(self.shape(scopes, d))
            except NotWritten as e:
                failed.append((d, e.why))
        for d, why in failed:
            g = self.function(d)
            if g is not None and not self.shadowed(scopes, d) and is_paramspec(g):
                raise SourceError(d.loc, f"the ParamSpec decorator {g.name} is not supported: {why} {DOCS}")
        spec = any(x.wrapping.spec for x in shapes)
        expanded = at_top and len(f.type_params) == 0 and len(failed) == 0
        # (one that keeps something is a value where it can be: its variables live in its closure)
        if not spec and any(len(x.wrapping.state) > 0 for x in shapes):
            expanded = False
        if not expanded and spec:
            if not at_top:
                where = "on a nested function"
            elif len(f.type_params) > 0:
                where = "on a generic function"
            else:
                where = "with a decorator that is not written into the function"
            raise SourceError(first, f"a ParamSpec decorator {where} is not supported yet {DOCS}")
        impl = self.fresh(f.name)
        self.source(impl, at.line, f.name)
        definition = Stmt(with_decorators(with_name(f, impl), kept), at)
        if expanded:
            return [definition] + self.expanded(f, impl, ds, shapes)
        if at_top:
            self.values[f.name] = True
        return [definition] + self.applied(at_top, f.name, impl, ds)

    def bind(self, at_top: bool, name: str, v: Expr) -> Stmt:
        """f's own name, in dynamic code an Any from the start: its body may call it, and is read before what the
        decorators give."""
        if self.dynamic and at_top:
            return Stmt(AnnAssign(name_expr(name, v.loc), name_expr(ANY, v.loc), v, True), v.loc)
        return assign(name, v)

    def applied(self, at_top: bool, name: str, impl: str, ds: list[Expr]) -> list[Stmt]:
        """The decorators evaluated from the top down, then applied from the bottom up, each at its own line; one alone
        in one statement."""
        if len(ds) == 1:
            return [self.bind(at_top, name, call_one(ds[0], name_expr(impl, ds[0].loc)))]
        out: list[Stmt] = []
        held: list[Expr] = []
        for d in ds:
            held.append(self.hold(name, d, out))
        target = impl
        for i in range(len(held) - 1, 0, -1):
            d = held[i]
            n = self.fresh(name)
            out.append(assign(n, call_one(d, name_expr(target, d.loc))))
            target = n
        out.append(self.bind(at_top, name, call_one(held[0], name_expr(target, held[0].loc))))
        return out

    def hold(self, name: str, d: Expr, out: list[Stmt]) -> Expr:
        """A decorator by a name: its own, or a variable's that a statement sets."""
        match d.e:
            case Name() | Attribute():
                return d
            case _:
                n = self.fresh(name)
                out.append(assign(n, d))
                return name_expr(n, d.loc)

    def expanded(self, f: FunctionDef, impl: str, ds: list[Expr], shapes: list[Shape]) -> list[Stmt]:
        """From the one next to the def up: each wrapper calls the function below it."""
        out: list[Stmt] = []
        target = impl
        shown = f.name
        below = f
        for i in range(len(ds) - 1, -1, -1):
            d = ds[i]
            name = f.name if i == 0 else self.fresh(f.name)
            held = self.arguments([f.name], d, shapes[i])
            w = held.wrapping
            g = Expansion(w, held.names, target, shown, below).function(name, d.loc, self.fresh, self.copy())
            self.source(name, d.loc.line, w.wrapper.name)
            if not w.spec:
                out.append(checked(call_one(d, name_expr(target, d.loc))))
            g = held.with_locals(g, d.loc)
            out.append(Stmt(g, d.loc))
            out.extend(held.sets)
            out.extend(held.before(target, shown, below.returns))
            target = name
            if not w.wrapped:
                shown = w.wrapper.name
            below = with_name(g, f.name)
        return out

    # -- a decorated method --

    def own(self, cname: str, name: str) -> str:
        """(The class's own name: a subclass's of the same name is in another module.)"""
        return self.fresh(f"{self.stem}_{len(cname.encode('utf-8'))}_{cname}_{name}")

    def decorated_method(self, cname: str, s: Stmt, f: FunctionDef, ds: list[Expr], kept: list[Expr]) -> Decorated:
        """A method, written into the class as its own def and a method for each wrapper; and what comes after the class:
        the decorators' arguments, and each application checked, of a lambda that calls the method (a method is no value
        of its own here)."""
        first = f.decorators[0].loc
        at = mark_place(s, first)
        if f.is_async or contains_yield(f.body):
            what = "a decorator on a generator or an async method is not supported yet"
            raise SourceError(first, what + ": such a one is not a function value here")
        if f.name in ("__init__", "__new__", "__del__", "__post_init__"):
            what = f"a decorator on {f.name} is not supported yet"
            raise SourceError(first, what + ": what it assigns to self is read from its own code")
        if len(f.type_params) > 0:
            raise SourceError(first, "a decorator on a generic method is not supported yet")
        # those above go to what the decorators give; those next to the def that say something of the method as a whole
        # do too
        last = ds[-1].loc.line
        above = [d for d in kept if d.loc.line < last]
        of_all = [d for d in kept if d.loc.line >= last and named(["override", "final"], d)]
        below = [d for d in kept if d.loc.line >= last and not named(["override", "final"], d)]
        for d in above + below:
            if named(["staticmethod", "classmethod"], d):
                raise SourceError(d.loc, "a static or class method with a decorator is not supported yet")
        for d in below:
            if named(["property", "abstractmethod"], d):
                what = "put this decorator above the others: here they are given what it makes, not a function"
                raise SourceError(d.loc, what)
        for d in ds:
            self.check_typed(d, f.name)
        shapes: list[Shape] = []
        for d in ds:
            try:
                shapes.append(self.shape([], d))
            except NotWritten as e:
                raise SourceError(d.loc, f"this decorator on a method is not supported yet: {e.why} {DOCS}")
        # an abstract method without a body of its own: no call runs it, or what is around it; but one that returns None
        # is a method as another, which super().m() may call
        empty = bodyless(f.body)
        none = f.returns is not None and memo.is_none_type(f.returns)
        if empty and not none and any(named(["abstractmethod"], d) for d in above):
            return Decorated([Stmt(with_decorators(f, above + of_all), at)], [])
        impl = self.own(cname, f.name)
        self.source(impl, at.line, f.name)
        body = [Stmt(Simple("Pass"), at)] if empty else f.body
        out = [Stmt(with_decorators(with_body(with_name(f, impl), f.args, body), below), at)]
        after: list[Stmt] = []
        target = impl
        shown = f.name
        under = f
        for i in range(len(ds) - 1, -1, -1):
            d = ds[i]
            w = shapes[i].wrapping
            name = f.name if i == 0 else self.own(cname, f.name)
            self.check_count(w, d, under.args, f"{cname}.{f.name}")
            self.check_state(w, d, f"{cname}.{f.name}")
            held = self.arguments([cname, f.name], d, shapes[i])
            w = held.wrapping
            made = expand_method(w, held.names, cname, target, shown, under, name, d.loc, self.fresh, self.copy())
            g = held.with_locals(made, d.loc)
            self.source(name, d.loc.line, w.wrapper.name)
            if i == 0:
                g = with_decorators(g, above + of_all)
            out.append(Stmt(g, d.loc))
            if not w.spec:
                after.append(checked(call_one(d, calling(w.wrapper.args, target, d.loc))))
            after.extend(held.sets)
            after.extend(held.before(target, shown, under.returns))
            target = name
            if not w.wrapped:
                shown = w.wrapper.name
            under = with_name(g, f.name)
        return Decorated(out, after)

    def check_count(self, w: Wrapping, d: Expr, own: Arguments, method: str) -> None:
        if w.spec:
            return
        given = len(w.wrapper.args.posonlyargs) + len(w.wrapper.args.args)
        takes = len(own.posonlyargs) + len(own.args)
        few = given < takes - len(own.defaults) or any(x is None for x in own.kw_defaults)
        if few or (given > takes and own.vararg is None):
            what = f"{root(d)} takes a function of {given} parameters"
            raise SourceError(d.loc, f"{what}, and {method} has others (self is one)")

    def check_state(self, w: Wrapping, d: Expr, method: str) -> None:
        """The function's __name__ is all that a decorator of a method may ask of it before the wrapper."""
        if uses(w.param, map_block(lambda x: without_name(w.param, x), w.state)):
            what = f"{root(d)} uses the function itself before it defines its wrapper"
            raise SourceError(d.loc, f"{what}: on a method ({method}) that is not supported yet")

    # -- a decorated class --

    def decorated_class(self, s: Stmt, cname: str, ds: list[Expr], kept: list[Expr], after: list[Stmt]) -> list[Stmt]:
        """The class, then each decorator called with it, from the bottom up, at the class statement's place in the
        module's top (an error is the decorator's line's)."""
        for d in ds:
            if not self.dynamic:
                self.check_typed(d, cname)
            g = self.function(d)
            if g is not None and is_paramspec(g):
                raise SourceError(d.loc, "a ParamSpec decorator on a class is not supported")
        if len(kept) > 0 and kept[0].loc.line < ds[-1].loc.line:
            what = "this decorator is on the class other decorators give"
            raise SourceError(kept[0].loc, what + ": put it below them, next to the class")
        # (the class statement at its first decorator's line, before what calls them)
        out = [Stmt(s.s, mark_place(s, ds[0].loc))] + after
        held: list[Applied] = []
        for d in ds:
            held.append(Applied(d if len(ds) == 1 else self.hold(cname, d, out), d))
        held.reverse()
        for x in held:
            l = x.d.loc
            applied = Call(name_expr(CLASS, l), [call_one(x.d, name_expr(cname, l)), x.as_written], [])
            out.append(Stmt(ExprStmt(Expr(applied, l)), l))
        return out

    # -- functools.cache --

    def memo_kind(self, scopes: list[Names], d: Expr) -> int | None:
        return None if self.shadowed(scopes, d) else memo.kind(self.caches, d)

    def cached(self, size: int, d: Loc, at_top: bool, within: InClass | None, s: Stmt, f: FunctionDef) -> list[Stmt]:
        if self.dynamic:
            raise SourceError(d, "functools.cache is not supported in dynamic code yet")
        if within is None and not at_top:
            what = "functools.cache on a nested function is not supported yet"
            raise SourceError(d, what + ": put the function at the module's top")
        if len(f.decorators) > 1:
            raise SourceError(d, "functools.cache with another decorator is not supported yet")
        at = mark_place(s, d)
        if within is None:
            if binding_sites(self.whole, f.name) > 1:
                raise SourceError(d, f"{f.name} is cached and defined more than once: not supported")
            impl = self.fresh(f.name)
            self.source(impl, at.line, f.name)
            definition = Stmt(with_decorators(with_name(f, impl), []), at)
            return memo.expand(size, f, definition, impl, self.cache_info(), d, False)
        if within.name == "":
            what = "functools.cache on a method of a class inside a function is not supported yet"
            raise SourceError(d, what + ": put the class at the module's top")
        if f.name.startswith("__"):
            raise SourceError(d, f"functools.cache on {f.name} is not supported yet")
        impl = f"_cached_{self.stem}_{len(within.name.encode('utf-8'))}_{within.name}_{f.name}"
        self.source(impl, at.line, f.name)
        here, after = memo.expand_method(size, f, within.name, impl, at, self.cache_info(), d)
        self.after_class.extend(after)
        return here

    def cache_info(self) -> str:
        """The module's name for CacheInfo."""
        if self.cacheinfo == "":
            self.cacheinfo = self.fresh("CacheInfo")
        return self.cacheinfo

    # -- the statements --

    def block(self, at_top: bool, within: InClass | None, scopes: list[Names], ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case FunctionDef() as f:
                    out.extend(self.function_def(at_top, within, scopes, s, f))
                case ClassDef() as c:
                    out.extend(self.class_def(at_top, scopes, s, c))
                case _:
                    out.append(map_blocks(lambda b: self.block(False, None, scopes, b), s))
        return out

    def function_def(
        self, at_top: bool, within: InClass | None, scopes: list[Names], s: Stmt, given: FunctionDef
    ) -> list[Stmt]:
        own = assigned_names(given.body)
        for a in given.args.all_args():
            own[a.name] = True
        body = self.block(False, None, [own] + scopes, given.body)
        f = with_body(given, given.args, body)
        if not at_top and within is None:
            f = with_decorators(f, [d for d in f.decorators if not is_wraps(self.wraps, d)])
        memos: list[tuple[int, Loc]] = []
        for d in f.decorators:
            size = self.memo_kind(scopes, d)
            if size is not None:
                memos.append((size, d.loc))
        if len(memos) > 0:
            size, loc = memos[0]
            return self.cached(size, loc, at_top, within, s, f)
        ds = [d for d in f.decorators if self.user(scopes, d)]
        kept = [d for d in f.decorators if not self.user(scopes, d)]
        if len(ds) == 0:
            return [Stmt(f, s.loc)]
        if within is None:
            return self.decorated(at_top, scopes, s, f, ds, kept)
        # `@x.setter`, or a function of the class body: the checker's to reject
        if within.name == "" or not all(root(d) in self.top and root(d) not in within.names for d in ds):
            return [Stmt(f, s.loc)]
        made = self.decorated_method(within.name, s, f, ds, kept)
        self.after_class.extend(made.after)
        return made.here

    def class_def(self, at_top: bool, scopes: list[Names], s: Stmt, c: ClassDef) -> list[Stmt]:
        ds: list[Expr] = []
        kept = c.decorators
        if at_top:
            ds = [d for d in c.decorators if self.user(scopes, d)]
            kept = [d for d in c.decorators if not self.user(scopes, d)]
        saved = self.after_class
        self.after_class = []
        within = InClass(c.name if at_top and not self.dynamic else "", assigned_names(c.body))
        body = self.block(False, within, scopes, c.body)
        made = Stmt(ClassDef(c.name, c.bases, c.keywords, body, kept, c.type_params), s.loc)
        after = self.after_class
        self.after_class = saved
        if len(ds) == 0:
            return [made] + after
        return self.decorated_class(made, c.name, ds, kept, after)

    def guard(self, s: Stmt) -> Stmt:
        """`if __name__ == "__main__": main()` of a main that is a variable now: a block of the module's top, not the
        call of a def."""
        match s.s:
            case If(c, body, orelse) if main_guard(s) in self.values:
                return Stmt(If(c, body + [Stmt(Simple("Pass"), s.loc)], orelse), s.loc)
            case _:
                return s


def without_name(param: str, x: Expr) -> Expr:
    match x.e:
        case Attribute(Expr(e=Name(n)), "__name__") if n == param:
            return Expr(Constant("None", b""), x.loc)
        case _:
            return x


def calling(a: Arguments, target: str, l: Loc) -> Expr:
    """`lambda a0, a1: a0.target(a1)`, with the wrapper's parameters."""
    ps = [Arg(f"a{i}", None, x.loc) for i, x in enumerate(a.posonlyargs + a.args)]
    args = [name_expr(x.name, l) for x in ps]
    call = Expr(Call(Expr(Attribute(args[0], target), l), args[1:], []), l)
    return Expr(Lambda(Arguments([], ps, a.vararg, a.kwonlyargs, a.kw_defaults, a.kwarg, []), call), l)


class Left:
    """The ParamSpec decorators, of which nothing is left: they are written into the functions they decorate."""

    def __init__(self, names: Names) -> None:
        self.names = names

    def check(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.names:
                what = f"{n} takes a ParamSpec's Callable: it is supported only as a decorator of this module's functions"
                raise SourceError(x.loc, f"{what}, and of the methods of its classes at the top {DOCS}")
            case _:
                return x


class WrappedNames:
    """functools.wraps(f) is dropped, so a wrapper of dynamic code has its own __name__, where CPython's has f's: an error
    where the module reads it, its __qualname__ or its __wrapped__ of what a decorator of the module with @wraps gave: a def
    under it, a variable set to a call of it, that call; or of the function given to one, where a def has two of them."""

    def __init__(self, wraps: Names, ss: list[Stmt]) -> None:
        self.wraps = wraps
        self.wrapping: Names = {}
        self.names: Names = {}
        self.given: Names = {}
        self.stacked = False
        for s in ss:
            match s.s:
                case FunctionDef() as f:
                    if self.inside(f.body):
                        self.wrapping[f.name] = True
                case _:
                    pass
        self.notes(ss)

    def inside(self, ss: list[Stmt]) -> bool:
        for s in ss:
            match s.s:
                case FunctionDef() as f:
                    if any(is_wraps(self.wraps, d) for d in f.decorators) or self.inside(f.body):
                        return True
                case _:
                    if any(self.inside(b) for b in blocks(s)):
                        return True
        return False

    def is_call(self, x: Expr) -> bool:
        match x.e:
            case Call():
                return root(x) in self.wrapping
            case _:
                return False

    def notes(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case FunctionDef() as f:
                    own = [d for d in f.decorators if root(d) in self.wrapping]
                    if len(own) > 0:
                        self.names[f.name] = True
                    if len(own) > 1:
                        self.stacked = True
                    for d in f.decorators:
                        match d.e:
                            case Call(_, [Expr(e=Name(n))], []) if is_wraps(self.wraps, d):
                                self.given[n] = True
                            case _:
                                pass
                    self.notes(f.body)
                case ClassDef() as c:
                    self.notes(c.body)
                case Assign(targets, v) if self.is_call(v):
                    for t in targets:
                        for n in target_names(t):
                            self.names[n] = True
                case _:
                    pass
            for b in blocks(s):
                self.notes(b)

    def read(self, x: Expr, n: str, loc: Loc) -> None:
        match x.e:
            case Name(v):
                wrong = v in self.names or (self.stacked and v in self.given)
            case _:
                wrong = self.is_call(x)
        if wrong and n in ("__name__", "__qualname__", "__wrapped__"):
            what = f"{n} of a function under functools.wraps() is not supported in dynamic code: wraps() does nothing here"
            why = "so it would be the wrapper's own, not that of the function it wraps (Snakehead 0.4 has it)"
            raise SourceError(loc, f"{what}, {why}")

    def check(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(a, n):
                self.read(a, n, x.loc)
            case Call(Expr(e=Name("getattr")), [a, Expr(e=Constant("str", text)), *_], []):
                self.read(a, text.decode(), x.loc)
            case _:
                pass
        return x


class Misuses:
    """What is left of functools.wraps and of the caches, whose import is gone: in each scope but where a local of the
    name hides it."""

    def __init__(self, wraps: Names, caches: dict[str, str]) -> None:
        self.wraps = wraps
        self.caches = caches

    def check(self, hidden: list[str], x: Expr) -> None:
        match x.e:
            case Name(n):
                free = n not in hidden
                name = n
                last = n
            case Attribute(Expr(e=Name(m)), attr):
                free = m not in hidden
                name = f"{m}.{attr}"
                last = attr
            case _:
                return
        if free and name in self.wraps:
            raise SourceError(x.loc, "functools.wraps is supported only as @wraps(f) on a def of a function's body")
        if free and name in self.caches:
            what = f"functools.{last} is supported only as a decorator of a function at the module's top"
            raise SourceError(x.loc, what)

    def exprs(self, hidden: list[str], xs: list[Expr]) -> None:
        for x in xs:
            self.expr(hidden, x)

    def expr(self, hidden: list[str], x: Expr) -> None:
        self.check(hidden, x)
        match x.e:
            case Lambda(a, body):
                self.exprs(hidden, a.default_values())
                self.expr([p.name for p in a.all_args()] + hidden, body)
            case ListComp(_, gs) | SetComp(_, gs) | DictComp(_, _, gs) | GeneratorExp(_, gs):
                inside = list(hidden)
                for g in gs:
                    inside.extend(target_names(g.target))
                self.exprs(inside, children(x))
            case _:
                self.exprs(hidden, children(x))

    def own(self, hidden: list[str], s: Stmt) -> None:
        """The expressions of a statement, those of its blocks included."""
        self.exprs(hidden, own_exprs(s))
        for b in blocks(s):
            for t in b:
                self.own(hidden, t)

    def block(self, hidden: list[str], ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(hidden, s)

    def stmt(self, hidden: list[str], s: Stmt) -> None:
        match s.s:
            case FunctionDef() as f:
                self.exprs(hidden, f.decorators)
                self.exprs(hidden, f.args.default_values())
                self.block(scope_bindings(f) + hidden, f.body)
            case ClassDef() as c:
                self.exprs(hidden, c.decorators)
                self.exprs(hidden, c.bases)
                # (its body's names are no names of its methods)
                inside = list(assigned_names(c.body)) + hidden
                for t in c.body:
                    match t.s:
                        case FunctionDef():
                            self.stmt(hidden, t)
                        case _:
                            self.stmt(inside, t)
            case _:
                self.own(hidden, s)
                for b in blocks(s):
                    self.block(hidden, b)


def drop(ss: list[Stmt]) -> list[Stmt]:
    """Without the imports of functools' decorators."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case ImportFrom("functools", names, 0):
                kept = [a for a in names if a.name != "wraps" and a.name not in CACHES]
                out.append(Stmt(Simple("Pass") if len(kept) == 0 else ImportFrom("functools", kept, 0), s.loc))
            case FunctionDef() as f:
                out.append(Stmt(with_body(f, f.args, drop(f.body)), s.loc))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                out.append(Stmt(ClassDef(name, bases, keywords, drop(body), decorators, type_params), s.loc))
            case _:
                out.append(s)
    return out


def module(ss: list[Stmt], facts: Facts, file: str, dynamic: bool) -> list[Stmt]:
    """`file`: the module's path, whose name the methods' defs carry; `dynamic`: it is dynamic code."""
    wraps: Names = {}
    functools_wraps(ss, wraps)
    if dynamic and len(wraps) > 0:
        map_block(WrappedNames(wraps, ss).check, ss)
    caches: dict[str, str] = {}
    functools_caches(ss, caches)
    # (a name the module binds again itself is no longer functools')
    for n in list(caches):
        if binding_sites(ss, n) > 0:
            del caches[n]
    if not any_decorator(ss) and len(wraps) == 0 and len(caches) == 0:
        return ss
    r = Rewriter(ss, wraps, caches, facts, file, dynamic)
    body = [r.guard(s) for s in r.block(True, None, [], ss)]
    specs: Names = {}
    for s in ss:
        match s.s:
            case FunctionDef(name) as f:
                if is_paramspec(f):
                    specs[name] = True
                    facts.left_out[name] = True
            case _:
                pass
    if len(specs) > 0:
        body = map_block(Left(specs).check, without(specs, body))
    if r.cacheinfo != "":
        # the class of cache_info()'s results, imported before anything else
        body = after_doc([import_one("functools", "CacheInfo", r.cacheinfo, import_at(ss))], body)
    if len(wraps) == 0 and len(caches) == 0:
        return body
    Misuses(wraps, caches).block([], body)
    return drop(body)


def without(names: Names, ss: list[Stmt]) -> list[Stmt]:
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case FunctionDef(name) if name in names:
                pass
            case _:
                out.append(s)
    return out
