# SPDX-License-Identifier: MIT
"""contextlib's names the compiler knows (compiler/ocaml/src/syntax/ctxmgr.ml; SPEC.md 4.2), rewritten before a module's
imports are resolved: a function decorated @contextmanager becomes its generator and a function of its name that makes
the context manager from it,

    @contextmanager                         def opened(name: str) -> _GeneratorContextManager[int]:
    def opened(name: str) -> Iterator[int]:     return _GeneratorContextManager[int](_contextmanager_opened(name))
        ...                                 def _contextmanager_opened(name: str) -> Generator[int, None, None]:
                                                ...

and nullcontext() contextlib's _NullContext(). The names are found by the module's own imports, as written. Other uses
of contextmanager are errors."""

from __future__ import annotations

from dataclasses import dataclass, field

from syntax.ast_map import map_block, map_blocks
from syntax.ast_walk import blocks
from syntax.parse import parse_annotation
from syntax.pyast import (
    NO_LOC,
    Alias,
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    BinOp,
    Call,
    ClassDef,
    Constant,
    Expr,
    ExprStmt,
    FunctionDef,
    Global,
    Import,
    ImportFrom,
    Keyword,
    List,
    Loc,
    Name,
    Nonlocal,
    Raise,
    Return,
    Simple,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Try,
    Tuple,
    With,
    Yield,
    YieldFrom,
    name_expr,
)

GCM = "$GeneratorContextManager"
GCM_NONE = "$GeneratorContextManagerNone"
NULL = "$NullContext"


@dataclass(eq=False)
class Facts:
    """What later passes ask of the rewrites (decorate.py's too), by place: the generators made (closed by their
    __exit__, so never dropped unfinished once entered); the decorated functions through whose yield every exception
    passes on; by a made function's name and line the name a traceback shows; and the ParamSpec decorators left out of the
    modules, for the error of a module that imports one."""

    generated: list[Loc] = field(default_factory=list)
    passes_on: list[Loc] = field(default_factory=list)
    source_names: dict[tuple[str, int], str] = field(default_factory=dict)
    left_out: dict[str, bool] = field(default_factory=dict)
    # the first @contextmanager function without a result's annotation, and the error it is but in dynamic code
    unannotated: tuple[Loc, str] | None = None


@dataclass(eq=False)
class Bound:
    """The names a module binds to contextlib's name, and those it binds to contextlib itself."""

    direct: list[str]
    modules: list[str]

    def some(self) -> bool:
        return len(self.direct) > 0 or len(self.modules) > 0

    def names(self, x: Expr, name: str) -> bool:
        match x.e:
            case Name(n):
                return n in self.direct
            case Attribute(Expr(e=Name(m)), attr):
                return attr == name and m in self.modules
            case _:
                return False


def bindings(ss: list[Stmt], name: str) -> Bound:
    """In any of the module's blocks."""
    out = Bound([], [])
    bind(ss, name, out)
    return out


def bind(ss: list[Stmt], name: str, out: Bound) -> None:
    for s in ss:
        match s.s:
            case ImportFrom("contextlib", names, 0):
                for a in names:
                    if a.name == name:
                        out.direct.append(a.name if a.asname is None else a.asname)
            case Import(names):
                for a in names:
                    if a.name == "contextlib":
                        out.modules.append(a.name if a.asname is None else a.asname)
            case FunctionDef(body=body) | ClassDef(body=body):
                bind(body, name, out)
            case _:
                pass
        for b in blocks(s):
            bind(b, name, out)


# -- what a body does ----------------------------------------------------------------------------------------


def contains_yield(ss: list[Stmt]) -> bool:
    """Whether a body yields, not counting nested definitions (after suspend.py: a yield is a statement, or a value)."""
    for s in ss:
        match s.s:
            case (
                ExprStmt(Expr(e=Yield() | YieldFrom()))
                | Assign(_, Expr(e=Yield() | YieldFrom()))
                | AnnAssign(_, _, Expr(e=Yield() | YieldFrom()), _)
                | Return(Expr(e=YieldFrom()))
            ):
                return True
            case _:
                if any(contains_yield(b) for b in blocks(s)):
                    return True
    return False


def leaves(ss: list[Stmt]) -> bool:
    """Whether a return, break or continue is in the statements."""
    for s in ss:
        match s.s:
            case Return() | Simple("Break" | "Continue"):
                return True
            case _:
                if any(leaves(b) for b in blocks(s)):
                    return True
    return False


def always_raises(ss: list[Stmt]) -> bool:
    if len(ss) == 0:
        return False
    match ss[-1].s:
        case Raise():
            return not leaves(ss)
        case _:
            return False


def raises_through(ss: list[Stmt]) -> bool:
    """Whether every exception at a yield passes on: no handler around it runs to its end or jumps."""
    for s in ss:
        match s.s:
            case Try(body, hs, orelse, final):
                if contains_yield(body) and not all(always_raises(h.body) for h in hs):
                    return False
                # (a jump that leaves the finally would drop the exception)
                if leaves(final) or not raises_through(body) or not raises_through(orelse):
                    return False
                if not all(raises_through(h.body) for h in hs):
                    return False
            case With(_, body):
                if contains_yield(body):
                    return False
            case _:
                if not all(raises_through(b) for b in blocks(s)):
                    return False
    return True


# -- @contextmanager --------------------------------------------------------------------------------------------


def annotation_text(x: Expr) -> str:
    """An annotation as written, for a message."""
    match x.e:
        case Name(n):
            return n
        case Attribute(b, n):
            return f"{annotation_text(b)}.{n}"
        case Subscript(b, i):
            return f"{annotation_text(b)}[{annotation_text(i)}]"
        case Tuple(xs) | List(xs):
            return ", ".join([annotation_text(y) for y in xs])
        case Constant("None"):
            return "None"
        case Constant("str", text):
            return '"' + text.decode("utf-8", "replace") + '"'
        case BinOp(b, "BitOr", i):
            return f"{annotation_text(b)} | {annotation_text(i)}"
        case _:
            return "..."


def is_none(x: Expr) -> bool:
    match x.e:
        case Constant("None"):
            return True
        case _:
            return False


def unquote(x: Expr) -> Expr:
    match x.e:
        case Constant("str", text):
            return parse_annotation(text, x.loc)
        case _:
            return x


def generator_type(base: Expr, y: Expr, at: Loc, loc: Loc) -> Expr:
    none = Expr(Constant("None", b""), at)
    return Expr(Subscript(name_expr("Generator", base.loc), Expr(Tuple([y, none, none]), at)), loc)


def unannotated_text(f: FunctionDef) -> str:
    why = "a @contextmanager function needs its result annotated -> Iterator[T] or -> Generator[T, None, None]"
    return f"{why} ({f.name})"


def yield_type(f: FunctionDef, loc: Loc) -> tuple[Expr, Expr]:
    """The yield type of the function's annotation, and its generator's annotation: Iterator[Y] becomes
    Generator[Y, None, None]; Generator[Y, S, R] stays."""
    needed = SourceError(loc, unannotated_text(f))
    if f.returns is None:
        raise needed
    ret = unquote(f.returns)
    match ret.e:
        case Subscript(base, index):
            match last_part(base):
                case "Iterator":
                    y = unquote(index)
                    return (y, generator_type(base, y, index.loc, ret.loc))
                case "Generator":
                    match index.e:
                        case Tuple([first, sent, result]):
                            if is_none(sent) and is_none(result):
                                return (unquote(first), ret)
                            # typeshed takes any Iterator[T]; CPython sends None and drops the return value
                            what = f"a @contextmanager function annotated {annotation_text(ret)} is not supported yet"
                            how = "annotate it -> Iterator[T] or -> Generator[T, None, None]"
                            raise SourceError(ret.loc, f"{what}: {how} (it is sent None, and its return value is dropped)")
                        case Tuple():
                            raise needed
                        case _:
                            # Generator[Y]: the defaults (PEP 696) are None
                            y = unquote(index)
                            return (y, generator_type(base, y, index.loc, ret.loc))
                case _:
                    raise needed
        case _:
            raise needed


def last_part(x: Expr) -> str:
    """The last name of a dotted name, or ""."""
    match x.e:
        case Name(n):
            return n
        case Attribute(b, attr):
            return "" if last_part(b) == "" else attr
        case _:
            return ""


def arg_name(a: Arg) -> Expr:
    return name_expr(a.name, a.loc)


def is_doc(s: Stmt) -> bool:
    match s.s:
        case ExprStmt(Expr(e=Constant("str"))):
            return True
        case _:
            return False


def split(s: Stmt, f: FunctionDef, in_class: bool, made_name: str, facts: Facts) -> list[Stmt]:
    """The two functions of one decorated @contextmanager (a method in a class)."""
    loc = s.loc
    if f.is_async:
        why = "is not supported (asynccontextmanager comes with async with)"
        raise SourceError(loc, "@contextmanager of an async def " + why)
    if not contains_yield(f.body):
        why = "must be a generator (a yield in its body); CPython fails when it is entered"
        raise SourceError(loc, "a @contextmanager function " + why)
    if len(f.decorators) > 1:
        raise SourceError(loc, "a @contextmanager function takes no other decorator here")
    y, result = yield_type(f, loc)
    a = f.args
    positional = a.posonlyargs + a.args
    callee = name_expr(made_name, loc)
    if in_class:
        if len(positional) == 0:
            raise SourceError(loc, "a method needs self")
        callee = Expr(Attribute(arg_name(positional[0]), made_name), loc)
        positional = positional[1:]
    args = [arg_name(x) for x in positional]
    if a.vararg is not None:
        args.append(Expr(Starred(arg_name(a.vararg)), a.vararg.loc))
    kws = [Keyword(x.name, arg_name(x), x.loc) for x in a.kwonlyargs]
    if a.kwarg is not None:
        kws.append(Keyword(None, arg_name(a.kwarg), a.kwarg.loc))
    # of None: a class of its own, as None as a type argument is not supported yet
    manager = name_expr(GCM_NONE, loc) if is_none(y) else Expr(Subscript(name_expr(GCM, loc), y), loc)
    made = Expr(Call(manager, [Expr(Call(callee, args, kws), loc)], []), loc)
    doc = f.body[:1] if is_doc(f.body[0]) else []
    wrapper = FunctionDef(f.name, a, doc + [Stmt(Return(made), loc)], [], manager, f.type_params, f.is_async)
    # the wrapper passes every argument, so the generator takes no defaults
    none: list[Expr | None] = []
    for _ in a.kwonlyargs:
        none.append(None)
    bare = Arguments(a.posonlyargs, a.args, a.vararg, a.kwonlyargs, none, a.kwarg, [])
    generator = FunctionDef(made_name, bare, f.body, [], result, f.type_params, f.is_async)
    # the generator at the decorator's place, so that it and the wrapper have places of their own; first, since a nested
    # wrapper's closure calls it
    at = loc
    if len(f.decorators) > 0:
        d = f.decorators[0].loc
        at = Loc(d.line, d.col, loc.end_line, loc.end_col)
    facts.generated.append(at)
    if raises_through(f.body):
        facts.passes_on.append(loc)
    facts.source_names[(made_name, at.line)] = f.name
    return [Stmt(generator, at), Stmt(wrapper, loc)]


# -- the module ----------------------------------------------------------------------------------------------------


class Used:
    """Every name a module spells, in any scope."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.names: dict[str, bool] = {}
        self.block(ss)
        map_block(self.note, ss)

    def note(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) | Attribute(_, n):
                self.names[n] = True
            case _:
                pass
        return x

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case FunctionDef(name, args, body):
                    self.names[name] = True
                    for x in args.all_args():
                        self.names[x.name] = True
                    self.block(body)
                case ClassDef(name, _, _, body):
                    self.names[name] = True
                    self.block(body)
                case Import(names) | ImportFrom(_, names):
                    for a in names:
                        self.names[a.name if a.asname is None else a.asname] = True
                case Global(ns) | Nonlocal(ns):
                    for n in ns:
                        self.names[n] = True
                case _:
                    pass
            for b in blocks(s):
                self.block(b)

    def generator_of(self, name: str) -> str:
        """The name of a decorated function's generator: _contextmanager_f, or with a number after it."""
        base = "_contextmanager_" + name
        n = base
        k = 1
        while n in self.names:
            k += 1
            n = f"{base}_{k}"
        self.names[n] = True
        return n


class Rewriter:
    def __init__(self, managers: Bound, nulls: Bound, facts: Facts) -> None:
        self.managers = managers
        self.nulls = nulls
        self.facts = facts
        self.names: Used | None = None  # (asked once a decorated function is found)
        self.used = False
        self.method_used = False
        self.whole: list[Stmt] = []
        self.null_used = False

    def decorated(self, f: FunctionDef) -> bool:
        return any(self.managers.names(d, "contextmanager") for d in f.decorators)

    def block(self, ss: list[Stmt], in_class: bool) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case FunctionDef(returns=None, is_async=False) as f if self.decorated(f):
                    out.extend(self.unannotated(s, f, in_class))
                case FunctionDef() as f if self.decorated(f):
                    self.used = True
                    for made in split(s, f, in_class, self.generator_of(f.name), self.facts):
                        out.append(self.inner(made, in_class))
                case _:
                    out.append(self.inner(s, in_class))
        return out

    def generator_of(self, name: str) -> str:
        names = Used(self.whole) if self.names is None else self.names
        self.names = names
        return names.generator_of(name)

    def unannotated(self, s: Stmt, f: FunctionDef, in_class: bool) -> list[Stmt]:
        """A function without a result's annotation stays, for dynamic code's contextmanager; a method is written out: the
        function that the decorator would make of it."""
        if self.facts.unannotated is None:
            self.facts.unannotated = (s.loc, unannotated_text(f))
        if not in_class or len(f.decorators) != 1 or len(f.args.args) == 0:
            return [self.inner(s, in_class)]
        self.method_used = True
        loc = s.loc
        made_name = self.generator_of(f.name)
        me = f.args.args[0]
        given = [Expr(Attribute(name_expr(me.name, loc), made_name), loc), name_expr("args", loc), name_expr("kwds", loc)]
        made = Expr(Call(name_expr(GCM, loc), given, []), loc)
        params = Arguments([me], [], Arg("args", None, loc), [], [], Arg("kwds", None, loc), [])
        d = f.decorators[0].loc
        generator = FunctionDef(made_name, f.args, f.body, [], f.returns, f.type_params, f.is_async)
        wrapper = FunctionDef(f.name, params, [Stmt(Return(made), loc)], [], f.returns, f.type_params, f.is_async)
        return [
            self.inner(Stmt(generator, Loc(d.line, d.col, loc.end_line, loc.end_col)), in_class),
            Stmt(wrapper, loc),
        ]

    def in_class(self, ss: list[Stmt]) -> list[Stmt]:
        return self.block(ss, True)

    def outside(self, ss: list[Stmt]) -> list[Stmt]:
        return self.block(ss, False)

    def inner(self, s: Stmt, in_class: bool) -> Stmt:
        match s.s:
            case FunctionDef(name, args, body, decorators, returns, type_params, is_async):
                inside = self.block(body, False)
                return Stmt(FunctionDef(name, args, inside, decorators, returns, type_params, is_async), s.loc)
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                inside = self.block(body, True)
                return Stmt(ClassDef(name, bases, keywords, inside, decorators, type_params), s.loc)
            case _:
                return map_blocks(self.in_class if in_class else self.outside, s)

    def check(self, x: Expr) -> Expr:
        """What is left of contextmanager: a use other than as a decorator."""
        if self.managers.names(x, "contextmanager"):
            raise SourceError(x.loc, "contextmanager is supported only as a decorator (@contextmanager)")
        return x

    def null(self, x: Expr) -> Expr:
        match x.e:
            case Call(f, [], []) if self.nulls.names(f, "nullcontext"):
                self.null_used = True
                return Expr(Call(name_expr(NULL, f.loc), [], []), x.loc)
            case _:
                return x


def drop(ss: list[Stmt]) -> list[Stmt]:
    """Without the imports of contextmanager itself: the decorator is gone."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case ImportFrom("contextlib", names, 0):
                kept = [a for a in names if a.name != "contextmanager"]
                out.append(Stmt(Simple("Pass") if len(kept) == 0 else ImportFrom("contextlib", kept, 0), s.loc))
            case FunctionDef(name, args, body, decorators, returns, type_params, is_async):
                out.append(Stmt(FunctionDef(name, args, drop(body), decorators, returns, type_params, is_async), s.loc))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                out.append(Stmt(ClassDef(name, bases, keywords, drop(body), decorators, type_params), s.loc))
            case _:
                out.append(s)
    return out


def import_at(ss: list[Stmt]) -> Loc:
    """The place of an import the compiler writes at the module's top."""
    if len(ss) == 0:
        return NO_LOC
    first = ss[0].loc
    return Loc(first.line, first.col, first.line, first.col)


def import_one(module: str, name: str, asname: str | None, at: Loc) -> Stmt:
    return Stmt(ImportFrom(module, [Alias(name, asname, at)], 0), at)


def after_doc(imports: list[Stmt], ss: list[Stmt]) -> list[Stmt]:
    """The imports after the docstring, which stays the module's."""
    n = 1 if len(ss) > 0 and is_doc(ss[0]) else 0
    return ss[:n] + imports + ss[n:]


def after_future(imports: list[Stmt], ss: list[Stmt]) -> list[Stmt]:
    """The same after the docstring and the __future__ imports."""
    n = 1 if len(ss) > 0 and is_doc(ss[0]) else 0
    while n < len(ss) and is_future(ss[n]):
        n += 1
    return ss[:n] + imports + ss[n:]


def is_future(s: Stmt) -> bool:
    match s.s:
        case ImportFrom("__future__", _, _):
            return True
        case _:
            return False


def module(ss: list[Stmt], facts: Facts) -> list[Stmt]:
    managers = bindings(ss, "contextmanager")
    nulls = bindings(ss, "nullcontext")
    if not managers.some() and not nulls.some():
        return ss
    r = Rewriter(managers, nulls, facts)
    r.whole = ss
    body = ss
    if managers.some():
        body = r.block(ss, False)
        if facts.unannotated is None:
            body = drop(map_block(r.check, body))
    if nulls.some():
        body = map_block(r.null, body)
    imports: list[Stmt] = []
    at = import_at(body)
    if r.method_used:
        imports.append(import_one("contextlib", "GeneratorContextManager", GCM, at))
    if r.used:
        imports.append(import_one("contextlib", "_GeneratorContextManager", GCM, at))
        imports.append(import_one("contextlib", "_GeneratorContextManagerNone", GCM_NONE, at))
        imports.append(import_one("collections.abc", "Generator", None, at))
    if r.null_used:
        imports.append(import_one("contextlib", "_NullContext", NULL, at))
    return after_doc(imports, body)
