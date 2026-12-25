# SPDX-License-Identifier: MIT
"""Decorators that only wrap (compiler/ocaml/src/syntax/decorate.ml, "transparent decorators" and "the expansion"): a function
of the module's that defines a wrapper and returns it. The wrapper is written out as a function of its own, with the
decorated function and the decorator's arguments in it."""

from __future__ import annotations

from collections.abc import Callable

from syntax.ast_map import Mapper, map_block, map_blocks
from syntax.ast_names import assigned_names, binding_sites, pattern_names
from syntax.ast_text import Writer
from syntax.ast_walk import blocks, target_names
from syntax.ctxmgr import contains_yield, is_doc
from syntax.memo import is_none_type
from syntax.pyast import (
    NO_LOC,
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    AugAssign,
    Await,
    Call,
    Case,
    ClassDef,
    Constant,
    DictComp,
    Expr,
    ExprDesc,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Global,
    Handler,
    If,
    Import,
    ImportFrom,
    Keyword,
    Lambda,
    List,
    ListComp,
    Loc,
    Match,
    MatchAs,
    MatchClass,
    MatchMapping,
    MatchOr,
    MatchSequence,
    Name,
    NamedExpr,
    Nonlocal,
    Pattern,
    PatternDesc,
    Return,
    SetComp,
    SourceError,
    Starred,
    Stmt,
    StmtDesc,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    While,
    With,
    WithItem,
    Yield,
    YieldFrom,
    name_expr,
)

COPY_COLUMNS = 100_000


class NotWritten(Exception):
    """Why a decorator is not one that only wraps."""

    def __init__(self, why: str) -> None:
        super().__init__(why)
        self.why = why


class Wrapping:
    """The parameter of a decorator that only wraps (the decorated function), its wrapper, whether that is under
    functools.wraps, whether the decorator has a ParamSpec, its result's type parameter, or "", and its state: what the
    decorator does before it defines the wrapper, once for each function it decorates. It sets variables that the
    wrapper uses, or calls something; each application's are written after the function, with a module variable for each
    of the decorator's (kept)."""

    def __init__(
        self, param: str, wrapper: FunctionDef, loc: Loc, wrapped: bool, spec: bool, result: str, state: list[Stmt]
    ) -> None:
        self.param = param
        self.wrapper = wrapper
        self.loc = loc
        self.wrapped = wrapped
        self.spec = spec
        self.result = result
        self.state = state


class Given:
    """What a parameter of a decorator's factory holds: a constant."""

    def __init__(self, name: str, annotation: Expr, value: Expr) -> None:
        self.name = name
        self.annotation = annotation
        self.value = value


class Shape:
    def __init__(self, wrapping: Wrapping, given: list[Given]) -> None:
        self.wrapping = wrapping
        self.given = given


# -- questions ---------------------------------------------------------------------------------------------------------


def root(d: Expr) -> str:
    """The name a decorator starts with: d of @d, @d(1), @d.m; or ""."""
    match d.e:
        case Name(n):
            return n
        case Attribute(a, _) | Call(a, _, _) | Subscript(a, _):
            return root(a)
        case _:
            return ""


def with_body(f: FunctionDef, args: Arguments, body: list[Stmt]) -> FunctionDef:
    return FunctionDef(f.name, args, body, f.decorators, f.returns, f.type_params, f.is_async)


def with_name(f: FunctionDef, name: str) -> FunctionDef:
    return FunctionDef(name, f.args, f.body, f.decorators, f.returns, f.type_params, f.is_async)


def with_decorators(f: FunctionDef, decorators: list[Expr]) -> FunctionDef:
    return FunctionDef(f.name, f.args, f.body, decorators, f.returns, f.type_params, f.is_async)


def with_positional(a: Arguments, posonlyargs: list[Arg], args: list[Arg]) -> Arguments:
    return Arguments(posonlyargs, args, a.vararg, a.kwonlyargs, a.kw_defaults, a.kwarg, a.defaults)


def alias_name(name: str, asname: str | None) -> str:
    """What an import binds: `a` of `import a.b`."""
    return name.split(".")[0] if asname is None else asname


def written(x: Expr) -> str:
    """An expression as text, without its places."""
    w = Writer()
    w.expr(Mapper(lambda y: Expr(y.e, NO_LOC)).expr(x))
    return w.text()


def same(a: Expr, b: Expr) -> bool:
    """Two annotations written alike, whatever their places."""
    match a.e:
        case Constant("str", text):
            match b.e:
                case Constant("str", other):
                    return text == other
                case Name(n):
                    return text == n.encode("utf-8")
                case _:
                    return False
        case _:
            match b.e:
                case Constant("str"):
                    return same(b, a)
                case _:
                    return written(a) == written(b)


class Callee:
    """Callable[[A, B], R] or Callable[P, R]: its parameters (`spec`: P, or "") and its result."""

    def __init__(self, types: list[Expr], spec: str, result: Expr) -> None:
        self.types = types
        self.spec = spec
        self.result = result


def callable_type(x: Expr | None) -> Callee | None:
    if x is None:
        return None
    match x.e:
        case Subscript(Expr(e=Name("Callable") | Attribute(_, "Callable")), Expr(e=Tuple([ps, r]))):
            match ps.e:
                case List(types):
                    return Callee(types, "", r)
                case Name(p):
                    return Callee([], p, r)
                case _:
                    return None
        case _:
            return None


def is_wraps(wraps: dict[str, bool], d: Expr) -> bool:
    match d.e:
        case Call(Expr(e=Name(w)), [Expr(e=Name())], []):
            return w in wraps
        case Call(Expr(e=Attribute(Expr(e=Name(m)), "wraps")), [Expr(e=Name())], []):
            return m + ".wraps" in wraps
        case _:
            return False


def declares(ss: list[Stmt], name: str) -> bool:
    """Whether a `global` or `nonlocal` of a def's body, or of a def in it, names it."""
    for s in ss:
        match s.s:
            case Nonlocal(ns) | Global(ns):
                if name in ns:
                    return True
            case FunctionDef(body=body):
                if declares(body, name):
                    return True
            case _:
                pass
        if any(declares(b, name) for b in blocks(s)):
            return True
    return False


class NameSearch:
    """Whether a name is read or written, in any scope of the statements given."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.found = False

    def see(self, x: Expr) -> Expr:
        match x.e:
            case Name(n):
                if n == self.name:
                    self.found = True
            case _:
                pass
        return x


def uses(name: str, ss: list[Stmt]) -> bool:
    """Whether a def's body uses the name, in any scope inside it."""
    look = NameSearch(name)
    map_block(look.see, ss)
    return look.found or declares(ss, name)


def rebinds(own: list[str], ss: list[Stmt]) -> bool:
    """Whether a def of the wrapper's, or itself, assigns a variable that is not the wrapper's own."""
    known = assigned_names(ss)
    for n in own:
        known[n] = True
    return names_others(known, ss)


def names_others(known: dict[str, bool], ss: list[Stmt]) -> bool:
    for s in ss:
        match s.s:
            case Nonlocal(ns):
                if any(n not in known for n in ns):
                    return True
            case FunctionDef(body=body):
                if names_others(known, body):
                    return True
            case _:
                pass
        if any(names_others(known, b) for b in blocks(s)):
            return True
    return False


class BindingSearch:
    """Whether a scope of the statements binds a name (a def, a lambda, a comprehension, a clause, a pattern)."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.found = False

    def note(self, names: list[str]) -> None:
        if self.name in names:
            self.found = True

    def args(self, a: Arguments) -> None:
        self.note([x.name for x in a.all_args()])

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Lambda(args, _):
                self.args(args)
            case ListComp(_, gs) | SetComp(_, gs) | DictComp(_, _, gs) | GeneratorExp(_, gs):
                for g in gs:
                    self.note(target_names(g.target))
            case NamedExpr(t, _):
                self.note(target_names(t))
            case _:
                pass
        return x

    def body(self, ss: list[Stmt]) -> None:
        if self.name in assigned_names(ss):
            self.found = True
        self.inside(ss)

    def inside(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case FunctionDef(_, args, body):
                    self.args(args)
                    self.body(body)
                case ClassDef(name, _, _, body):
                    self.note([name])
                    self.body(body)
                case Global(ns) | Nonlocal(ns):
                    self.note(ns)
                case Try(_, hs):
                    for h in hs:
                        if h.name is not None:
                            self.note([h.name])
                case Import(names) | ImportFrom(_, names):
                    self.note([alias_name(a.name, a.asname) for a in names])
                case _:
                    pass
            for b in blocks(s):
                self.inside(b)


def binds(name: str, ss: list[Stmt], own: bool = True) -> bool:
    """Whether the statements or a scope inside them bind a name: one the expansion replaces must mean the decorator's
    everywhere. `own` False: not counting the assignments of their own scope."""
    look = BindingSearch(name)
    if own:
        look.body(ss)
    else:
        look.inside(ss)
    map_block(look.expr, ss)
    return look.found


# -- what a decorator keeps for each function -------------------------------------------------------------------------


def state_names(state: list[Stmt]) -> list[str]:
    names: list[str] = []
    for s in state:
        match s.s:
            case Assign([Expr(e=Name(n))], _) | AnnAssign(Expr(e=Name(n)), _, _):
                if n not in names:
                    names.append(n)
            case _:
                pass
    return sorted(names)


class PlainSearch:
    """Whether a statement has nothing with a scope or a place of its own (a lambda, a comprehension)."""

    def __init__(self) -> None:
        self.plain = True

    def see(self, x: Expr) -> Expr:
        match x.e:
            case Lambda() | ListComp() | SetComp() | DictComp() | GeneratorExp():
                self.plain = False
            case NamedExpr() | Await() | Yield() | YieldFrom():
                self.plain = False
            case _:
                pass
        return x


def is_state(s: Stmt) -> bool:
    look = PlainSearch()
    map_block(look.see, [s])
    match s.s:
        case Assign([Expr(e=Name())], _) | ExprStmt():
            return look.plain
        case AnnAssign(Expr(e=Name()), _, v):
            return look.plain and v is not None
        case _:
            return False


def declares_nonlocal(name: str, ss: list[Stmt]) -> bool:
    """Whether a `nonlocal` of this scope names it."""
    for s in ss:
        match s.s:
            case Nonlocal(ns):
                if name in ns:
                    return True
            case _:
                pass
        if any(declares_nonlocal(name, b) for b in blocks(s)):
            return True
    return False


def has_other(name: str, ss: list[Stmt]) -> bool:
    """Whether a scope, the wrapper's or one inside it, assigns a variable of its own of the name."""
    return (name in assigned_names(ss) and not declares_nonlocal(name, ss)) or other_inside(name, ss)


def other_inside(name: str, ss: list[Stmt]) -> bool:
    for s in ss:
        match s.s:
            case FunctionDef(_, _, body):
                if has_other(name, body):
                    return True
            case _:
                pass
        if any(other_inside(name, b) for b in blocks(s)):
            return True
    return False


def as_global(name: str, to: str, ss: list[Stmt]) -> list[Stmt]:
    """`nonlocal name` as `global to`."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case Nonlocal(ns) if name in ns:
                rest = [n for n in ns if n != name]
                if len(rest) > 0:
                    out.append(Stmt(Nonlocal(rest), s.loc))
                out.append(Stmt(Global([to]), s.loc))
            case FunctionDef() as f:
                out.append(Stmt(with_body(f, f.args, as_global(name, to, f.body)), s.loc))
            case _:
                out.append(map_blocks(lambda b: as_global(name, to, b), s))
    return out


def renamed(name: str, to: str, x: Expr) -> Expr:
    match x.e:
        case Name(n) if n == name:
            return name_expr(to, x.loc)
        case _:
            return x


def kept(name: str, to: str, ss: list[Stmt]) -> list[Stmt] | None:
    """The wrapper's body with the decorator's variable `name`, which it reads and, where it declares it `nonlocal`,
    assigns, as the module variable `to`; None where a scope in it has another variable of the name."""
    if has_other(name, ss):
        return None
    body = map_block(lambda x: renamed(name, to, x), as_global(name, to, ss))
    # (what is left of the name: a parameter, a def, an `except ... as`, a pattern)
    return None if binds(name, body) else body


# -- what a decorator is ---------------------------------------------------------------------------------------------


def without_doc(ss: list[Stmt]) -> list[Stmt]:
    return ss[1:] if len(ss) > 0 and is_doc(ss[0]) else ss


def returned(ss: list[Stmt]) -> FunctionDef | None:
    """The def of a body that defines one function and returns it."""
    return last_two(without_doc(ss))


def last_two(ss: list[Stmt]) -> FunctionDef | None:
    match ss:
        case [Stmt(s=FunctionDef() as f), Stmt(s=Return(Expr(e=Name(r))))]:
            return f if r == f.name else None
        case _:
            return None


def annotated(x: Expr | None, t: Expr) -> bool:
    return x is not None and same(x, t)


def is_part(x: Arg | None, spec: str, part: str) -> bool:
    """`*args: P.args`."""
    if x is None or x.annotation is None:
        return False
    match x.annotation.e:
        case Attribute(Expr(e=Name(s)), attr):
            return s == spec and attr == part
        case _:
            return False


def wraps_param(d: Expr, name: str) -> bool:
    match d.e:
        case Call(_, [Expr(e=Name(x))], _):
            return x == name
        case _:
            return False


def wrapping(wraps: dict[str, bool], f: FunctionDef, more: FunctionDef | None) -> Wrapping:
    """A decorator as a wrapper and its return; `more`: the factory around it, whose type parameters it may use."""
    more_than = "it does more than set variables, define a function and return it"
    p = f.args
    state: list[Stmt] = []
    after = without_doc(f.body)
    while len(after) > 0 and is_state(after[0]):
        state.append(after[0])
        after = after[1:]
    names = state_names(state)
    w = last_two(after)
    if len(p.posonlyargs) > 0 or len(p.args) != 1 or len(p.kwonlyargs) + len(p.defaults) > 0 or w is None:
        raise NotWritten(more_than)
    if p.vararg is not None or p.kwarg is not None:
        raise NotWritten(more_than)
    fp = p.args[0]
    loc = after[0].loc
    a = w.args
    own = [x.name for x in a.all_args()]
    marks = [d for d in w.decorators if is_wraps(wraps, d)]
    if len(marks) < len(w.decorators) or not all(wraps_param(d, fp.name) for d in marks):
        raise NotWritten("its wrapper is decorated")
    if w.is_async or contains_yield(w.body):
        raise NotWritten("its wrapper is a generator or an async function")
    if len(w.type_params) > 0:
        raise NotWritten("its wrapper is generic")
    if rebinds(names + own, w.body):
        raise NotWritten("its wrapper assigns a variable of the decorator (nonlocal)")
    if uses(w.name, w.body):
        raise NotWritten(f"its wrapper names itself ({w.name})")
    if fp.name in names or fp.name in own or binds(fp.name, w.body):
        raise NotWritten(f"its wrapper binds {fp.name} again")
    for n in names:
        if n in own or kept(n, "$kept", w.body) is None:
            raise NotWritten(f"its wrapper has another variable named {n}, as the decorator's")
    params = f.type_params if more is None else more.type_params + f.type_params
    specs = [t for t in params if t.name.startswith("**")]
    tvars = [t for t in params if not t.name.startswith("**")]
    takes = callable_type(fp.annotation)
    gives = callable_type(f.returns)
    wrapped = len(marks) > 0
    if len(specs) == 0:
        if takes is None or gives is None or takes.spec != "" or gives.spec != "" or len(tvars) > 0:
            raise NotWritten("its types are not Callable[[A, B], R] of known types")
        given = a.posonlyargs + a.args
        if a.vararg is not None or a.kwarg is not None or len(a.kwonlyargs) + len(a.defaults) > 0:
            raise NotWritten("its wrapper has other parameters than the Callable it gives")
        fits = len(given) == len(gives.types) and all(annotated(x.annotation, t) for x, t in zip(given, gives.types))
        if not fits or not annotated(w.returns, gives.result):
            raise NotWritten("its wrapper is not annotated as the Callable it gives")
        return Wrapping(fp.name, w, loc, wrapped, False, "", state)
    if len(specs) > 1 or takes is None or gives is None or takes.spec == "" or gives.spec == "":
        raise NotWritten("its annotations are not Callable[P, R]")
    name = specs[0].name[2:]
    if takes.spec != name or gives.spec != name:
        raise NotWritten("its Callables take other parameters than its ParamSpec's")
    result = ""
    if len(tvars) > 0:
        match takes.result.e:
            case Name(n):
                if len(tvars) == 1 and tvars[0].name == n and tvars[0].bound is None:
                    result = n
            case _:
                pass
        if result == "":
            raise NotWritten("it has type parameters besides its ParamSpec and its function's result")
    fixed = len(a.posonlyargs) + len(a.args) + len(a.kwonlyargs)
    if fixed > 0 or not is_part(a.vararg, name, "args") or not is_part(a.kwarg, name, "kwargs"):
        raise NotWritten(f"its wrapper's parameters are not *args: {name}.args, **kwargs: {name}.kwargs")
    if any(binds(n, w.body) for n in own):
        raise NotWritten("its wrapper binds the name of its *args or **kwargs again")
    if not annotated(w.returns, gives.result):
        raise NotWritten("its wrapper is not annotated as the Callable it gives")
    return Wrapping(fp.name, w, loc, wrapped, True, result, state)


Functions = dict[str, FunctionDef]


def functions(ss: list[Stmt]) -> Functions:
    """The module's functions by name: those defined once, which a decorator may be."""
    out: Functions = {}
    for s in ss:
        match s.s:
            case FunctionDef(name) as f:
                if binding_sites(ss, name) == 1:
                    out[name] = f
            case _:
                pass
    return out


def has_spec(f: FunctionDef) -> bool:
    return any(t.name.startswith("**") for t in f.type_params)


def is_paramspec(f: FunctionDef) -> bool:
    if has_spec(f):
        return True
    for s in f.body:
        match s.s:
            case FunctionDef() as g:
                if has_spec(g):
                    return True
            case _:
                pass
    return False


def constant(x: Expr) -> bool:
    match x.e:
        case Constant():
            return True
        case UnaryOp(_, y):
            return constant(y)
        case _:
            return False


def plain(f: FunctionDef | None) -> FunctionDef:
    if f is None or len(f.decorators) > 0 or f.is_async:
        raise NotWritten("it is not a function of this module")
    return f


def value_of(i: int, x: Arg, a: Arguments, args: list[Expr], kws: list[Keyword]) -> Expr:
    """What a call of a factory gives its i-th parameter."""
    positional = len(a.posonlyargs) + len(a.args)
    if i < positional and i < len(args):
        return args[i]
    for k in kws:
        if k.arg == x.name:
            return k.value
    value: Expr | None = None
    if i >= positional:
        value = a.kw_defaults[i - positional]
    elif i >= positional - len(a.defaults):
        value = a.defaults[i - (positional - len(a.defaults))]
    if value is None:
        raise NotWritten("its arguments do not fit")
    return value


def transparent(wraps: dict[str, bool], funcs: Functions, d: Expr) -> Shape:
    """What a decorator is: a wrapping and what its factory's parameters hold."""
    match d.e:
        case Name(n):
            return Shape(wrapping(wraps, plain(funcs.get(n)), None), [])
        case Call(Expr(e=Name(n)), args, kws):
            f = plain(funcs.get(n))
            g = returned(f.body)
            if g is None or len(g.decorators) > 0 or g.is_async:
                raise NotWritten("it does more than define a decorator and return it")
            a = f.args
            if a.vararg is not None or a.kwarg is not None:
                raise NotWritten("it takes *args or **kwargs")
            params = a.posonlyargs + a.args + a.kwonlyargs
            names = [x.name for x in params]
            if len(args) > len(params) - len(a.kwonlyargs) or not all(k.arg is not None and k.arg in names for k in kws):
                raise NotWritten("its arguments do not fit")
            values = [value_of(i, x, a, args, kws) for i, x in enumerate(params)]
            if not all(constant(v) for v in values):
                raise NotWritten("its arguments are not constants")
            w = wrapping(wraps, g, f)
            wa = w.wrapper.args
            own = [x.name for x in wa.all_args()]
            for n in names:
                if n == w.param or n in own or binds(n, w.wrapper.body):
                    raise NotWritten("its wrapper binds the name of an argument of the decorator again")
            given: list[Given] = []
            for x, v in zip(params, values):
                if x.annotation is None:
                    raise NotWritten("its parameters are not annotated")
                given.append(Given(x.name, x.annotation, v))
            return Shape(w, given)
        case _:
            raise NotWritten("it is not a function of this module")


# -- the expansion ------------------------------------------------------------------------------------------------------


def set_name(s: StmtDesc) -> str:
    """The name of `n = v` and `n: T = v`, or ""."""
    match s:
        case Assign([Expr(e=Name(n))], _):
            return n
        case AnnAssign(Expr(e=Name(n)), _, v):
            return "" if v is None else n
        case _:
            return ""


def set_value(s: StmtDesc) -> Expr:
    match s:
        case Assign(_, v):
            return v
        case AnnAssign(_, _, given) if given is not None:
            return given
        case _:
            raise ValueError("no assignment")


class WithoutResult:
    """A wrapper's body where the function it calls, `target`, returns None, which is no value of the subset's: its
    calls are statements, and a variable that holds only their result is None; one that is bound otherwise too (by a def,
    a pattern, in a scope inside, `global`) is in `refused`. The variable stays, True once it is assigned, and a statement
    that reads it reads that first: so a read before the assignment is found as any variable's is."""

    def __init__(self, target: str, body: list[Stmt]) -> None:
        self.target = target
        self.held: dict[str, bool] = {}
        self.read: list[str] = []
        self.parts: list[Expr] = []
        self.refused: list[str] = []
        known = -1
        while len(self.held) > known:
            known = len(self.held)
            self.find(body)
        known += 1
        while len(self.held) < known:
            known = len(self.held)
            self.other(body)
        results: dict[str, int] = {}
        self.count(body, results)
        self.refused = [n for n in self.held if binding_sites(body, n) > results.get(n, 0) or binds(n, body, False)]

    def is_call(self, x: Expr) -> bool:
        match x.e:
            case Call(Expr(e=Name(n))):
                return n == self.target
            case _:
                return False

    def is_none(self, x: Expr) -> bool:
        """The result, or a variable that holds it (`out: R = r`)."""
        match x.e:
            case Name(n):
                return n in self.held
            case Constant("None"):
                return True
            case _:
                return self.is_call(x)

    def sets_none(self, s: Stmt) -> bool:
        return set_name(s.s) != "" and self.is_none(set_value(s.s))

    def find(self, ss: list[Stmt]) -> None:
        for s in ss:
            if self.sets_none(s):
                match set_value(s.s).e:
                    case Constant():
                        pass
                    case _:
                        self.held[set_name(s.s)] = True
            for b in blocks(s):
                self.find(b)

    def other(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case Assign() | AnnAssign() | AugAssign():
                    if not self.sets_none(s):
                        self.release(s)
                case For(t, i):
                    self.release(Stmt(For(t, i, [], []), s.loc))
                case With(items, _):
                    self.release(Stmt(With(items, []), s.loc))
                case _:
                    pass
            for b in blocks(s):
                self.other(b)

    def release(self, s: Stmt) -> None:
        for n in assigned_names([s]):
            if n in self.held:
                del self.held[n]

    def count(self, ss: list[Stmt], results: dict[str, int]) -> None:
        for s in ss:
            if self.sets_none(s):
                n = set_name(s.s)
                results[n] = results.get(n, 0) + 1
            for b in blocks(s):
                self.count(b, results)

    def none(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.held:
                return Expr(Constant("None", b""), x.loc)
            case _:
                return x

    def see(self, x: Expr) -> Expr:
        match x.e:
            case Name(n):
                if n in self.held and n not in self.read:
                    self.read.append(n)
            case _:
                pass
        return x

    def part(self, x: Expr) -> Expr:
        self.parts.append(x)
        return x

    def reads(self, xs: list[Expr], s: Stmt) -> list[Stmt]:
        self.read = []
        look = Mapper(self.see)
        for x in xs:
            look.expr(x)
        return [Stmt(ExprStmt(name_expr(n, s.loc)), s.loc) for n in self.read]

    def replaced(self, x: Expr) -> Expr:
        return Mapper(self.none).expr(x)

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            out.extend(self.stmt(s))
        return out

    def stmt(self, s: Stmt) -> list[Stmt]:
        n = set_name(s.s)
        if n in self.held and self.sets_none(s):
            v = set_value(s.s)
            out = self.reads([v], s)
            if self.is_call(v):
                out.append(Stmt(ExprStmt(self.replaced(v)), s.loc))
            out.append(Stmt(Assign([name_expr(n, s.loc)], Expr(Constant("bool", b"1"), s.loc)), s.loc))
            return out
        match s.s:
            case Return(given) if given is not None and self.is_call(given):
                out = self.reads([given], s)
                return out + [Stmt(ExprStmt(self.replaced(given)), s.loc), Stmt(Return(None), s.loc)]
            case If(c, _, _) | While(c, _, _):
                return self.reads([c], s) + [map_blocks(self.block, self.head(s))]
            case For(_, it, _, _):
                return self.reads([it], s) + [map_blocks(self.block, self.head(s))]
            case With(items, _):
                return self.reads([i.context for i in items], s) + [map_blocks(self.block, self.head(s))]
            case Try():
                return [map_blocks(self.block, s)]
            case Match(x, cases):
                # (the subject and the guards, then the bodies)
                asked = [x]
                for k in cases:
                    if k.guard is not None:
                        asked.append(k.guard)
                heads = map_block(self.none, [Stmt(Match(x, [Case(k.pattern, k.guard, []) for k in cases]), s.loc)])[0]
                match heads.s:
                    case Match(y, arms):
                        full = [Case(h.pattern, h.guard, self.block(k.body)) for h, k in zip(arms, cases)]
                        return self.reads(asked, s) + [Stmt(Match(y, full), s.loc)]
                    case _:
                        return [s]
            case _:
                # without blocks: what it reads, in any part of it
                self.parts = []
                map_block(self.part, [s])
                self.parts.reverse()
                return self.reads(self.parts, s) + map_block(self.none, [s])

    def head(self, s: Stmt) -> Stmt:
        """The statement with what it evaluates replaced, its blocks as they are."""
        match s.s:
            case If(c, body, orelse):
                return Stmt(If(self.replaced(c), body, orelse), s.loc)
            case While(c, body, orelse):
                return Stmt(While(self.replaced(c), body, orelse), s.loc)
            case For(t, it, body, orelse):
                return Stmt(For(t, self.replaced(it), body, orelse), s.loc)
            case With(items, body):
                return Stmt(With([WithItem(self.replaced(i.context), i.target) for i in items], body), s.loc)
            case _:
                return s


class Renamer:
    """The wrapper's own variable `name` (a local, a comprehension's, a lambda's parameter) under the name `to`, as the
    decorated function has a parameter of that name."""

    def __init__(self, name: str, to: str) -> None:
        self.name = name
        self.to = to
        self.bound = False
        self.other = False

    def arg(self, x: Arg) -> Arg:
        if x.name != self.name:
            return x
        self.bound = True
        return Arg(self.to, x.annotation, x.loc)

    def args(self, xs: list[Arg]) -> list[Arg]:
        return [self.arg(x) for x in xs]

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Name(n):
                return name_expr(self.to, x.loc) if n == self.name else x
            case ListComp(_, gs) | SetComp(_, gs) | DictComp(_, _, gs) | GeneratorExp(_, gs):
                if any(self.name in target_names(g.target) for g in gs):
                    self.bound = True
                return x
            case Lambda(a, body):
                vararg = None if a.vararg is None else self.arg(a.vararg)
                pos = self.args(a.posonlyargs)
                args = Arguments(pos, self.args(a.args), vararg, self.args(a.kwonlyargs), a.kw_defaults, a.kwarg, a.defaults)
                return Expr(Lambda(args, body), x.loc)
            case _:
                return x

    def look(self, x: Expr) -> Expr:
        self.expr(x)
        return x

    def odd(self, ss: list[Stmt]) -> None:
        """Whether the name is bound otherwise: by a def, an `except ... as`, a pattern."""
        for s in ss:
            match s.s:
                case FunctionDef(name, args, body):
                    if name == self.name or any(x.name == self.name for x in args.all_args()):
                        self.other = True
                    self.odd(body)
                case Try(_, hs):
                    if any(h.name == self.name for h in hs):
                        self.other = True
                case Match(_, cases):
                    if any(self.name in pattern_names(c.pattern) for c in cases):
                        self.other = True
                case Nonlocal(ns) | Global(ns):
                    if self.name in ns:
                        self.other = True
                case _:
                    pass
            for b in blocks(s):
                self.odd(b)

    def body(self, ss: list[Stmt]) -> list[Stmt] | None:
        """None where the name is none of the wrapper's own: a name of the module's, or bound otherwise."""
        self.bound = self.name in assigned_names(ss)
        self.odd(ss)
        # (looked at first: the map gives a comprehension with its targets renamed already)
        map_block(self.look, ss)
        if self.other or not self.bound:
            return None
        return map_block(self.expr, ss)


class Copier:
    """A body with every place in it the k-th copy's (Ast.copied)."""

    def __init__(self, k: int) -> None:
        self.shift = k * COPY_COLUMNS

    def at(self, l: Loc) -> Loc:
        return l if l == NO_LOC else Loc(l.line, l.col + self.shift, l.end_line, l.end_col + self.shift)

    def args(self, xs: list[Arg]) -> list[Arg]:
        return [Arg(x.name, x.annotation, self.at(x.loc)) for x in xs]

    def optional(self, x: Arg | None) -> Arg | None:
        return None if x is None else Arg(x.name, x.annotation, self.at(x.loc))

    def arguments(self, a: Arguments) -> Arguments:
        pos = self.args(a.posonlyargs)
        more = self.args(a.kwonlyargs)
        return Arguments(
            pos, self.args(a.args), self.optional(a.vararg), more, a.kw_defaults, self.optional(a.kwarg), a.defaults
        )

    def desc(self, e: ExprDesc) -> ExprDesc:
        match e:
            case Lambda(a, body):
                return Lambda(self.arguments(a), body)
            case Call(f, xs, kws):
                return Call(f, xs, [Keyword(k.arg, k.value, self.at(k.loc)) for k in kws])
            case _:
                return e

    def expr(self, x: Expr) -> Expr:
        return Expr(self.desc(x.e), self.at(x.loc))

    def patterns(self, ps: list[Pattern]) -> list[Pattern]:
        return [self.pattern(p) for p in ps]

    def pattern(self, p: Pattern) -> Pattern:
        return Pattern(self.pattern_desc(p.p), self.at(p.loc))

    def pattern_desc(self, p: PatternDesc) -> PatternDesc:
        match p:
            case MatchSequence(ps):
                return MatchSequence(self.patterns(ps))
            case MatchMapping(keys, ps, rest):
                return MatchMapping(keys, self.patterns(ps), rest)
            case MatchClass(cls, ps, attrs, kwd):
                return MatchClass(cls, self.patterns(ps), attrs, self.patterns(kwd))
            case MatchAs(q, name):
                return MatchAs(None if q is None else self.pattern(q), name)
            case MatchOr(ps):
                return MatchOr(self.patterns(ps))
            case _:
                return p

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [Stmt(self.stmt(s), self.at(s.loc)) for s in ss]

    def stmt(self, s: Stmt) -> StmtDesc:
        match s.s:
            case FunctionDef() as f:
                return with_body(f, self.arguments(f.args), self.block(f.body))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                return ClassDef(name, bases, keywords, self.block(body), decorators, type_params)
            case Try(body, hs, orelse, final):
                handlers = [Handler(h.type, h.name, self.block(h.body), self.at(h.loc)) for h in hs]
                return Try(self.block(body), handlers, self.block(orelse), self.block(final))
            case Match(x, cases):
                return Match(x, [Case(self.pattern(c.pattern), c.guard, self.block(c.body)) for c in cases])
            case _:
                return map_blocks(self.block, s).s

    def body(self, ss: list[Stmt]) -> list[Stmt]:
        return self.block(map_block(self.expr, ss))


ARGS = "$args"
KWARGS = "$kwargs"


class Expansion:
    """A wrapper as a function of its own, calling `target` (the decorated function's def `f`, or the wrapper below in a
    stack), whose __name__ is `shown`; `held`: the variables that hold the decorator's arguments, by its parameters."""

    def __init__(self, w: Wrapping, held: dict[str, str], target: str, shown: str, f: FunctionDef) -> None:
        self.w = w
        self.held = held
        self.target = target
        self.shown = shown
        self.f = f
        a = w.wrapper.args
        self.vararg = "" if a.vararg is None or not w.spec else a.vararg.name
        self.kwarg = "" if a.kwarg is None or not w.spec else a.kwarg.name
        self.ret = f.returns

    def base(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(Expr(e=Name(n)), "__name__") if n == self.target:
                return Expr(Constant("str", self.shown.encode("utf-8")), x.loc)
            case Name(n):
                # the wrapper's *args and **kwargs, under names no parameter of the function has
                if self.w.spec and n == self.vararg:
                    return name_expr(ARGS, x.loc)
                if self.w.spec and n == self.kwarg:
                    return name_expr(KWARGS, x.loc)
                if n == self.w.param:
                    return name_expr(self.target, x.loc)
                return name_expr(self.held[n], x.loc) if n in self.held else x
            case _:
                return x

    def call(self, x: Expr) -> Expr:
        match x.e:
            case Call(f, [Expr(e=Starred(Expr(e=Name("$args"))))], [Keyword(None, Expr(e=Name("$kwargs")))]):
                a = self.f.args
                xs = [name_expr(p.name, x.loc) for p in a.posonlyargs + a.args]
                if a.vararg is not None:
                    xs.append(Expr(Starred(name_expr(a.vararg.name, x.loc)), x.loc))
                return Expr(Call(f, xs, [Keyword(p.name, name_expr(p.name, x.loc), x.loc) for p in a.kwonlyargs]), x.loc)
            case _:
                return x

    def typed(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n == self.w.result and self.ret is not None:
                return Expr(self.ret.e, x.loc)
            case _:
                return x

    def annotation(self, x: Expr) -> Expr:
        match x.e:
            case Constant("str", text) if self.w.result != "" and text == self.w.result.encode("utf-8"):
                return Mapper(self.typed).expr(name_expr(self.w.result, x.loc))
            case _:
                return Mapper(self.typed).expr(x)

    def optional(self, x: Expr | None) -> Expr | None:
        return None if x is None else self.annotation(x)

    def arg(self, x: Arg) -> Arg:
        return Arg(x.name, self.optional(x.annotation), x.loc)

    def args(self, xs: list[Arg]) -> list[Arg]:
        return [self.arg(x) for x in xs]

    def retype(self, ss: list[Stmt]) -> list[Stmt]:
        """The annotations of the wrapper's body, which a map over the expressions leaves as they are."""
        out: list[Stmt] = []
        for s in ss:
            match s.s:
                case AnnAssign(t, x, v, simple):
                    out.append(Stmt(AnnAssign(t, self.annotation(x), v, simple), s.loc))
                case FunctionDef(name, a, body, decorators, returns, type_params, is_async):
                    vararg = None if a.vararg is None else self.arg(a.vararg)
                    more = self.args(a.kwonlyargs)
                    pos = self.args(a.posonlyargs)
                    args = Arguments(pos, self.args(a.args), vararg, more, a.kw_defaults, a.kwarg, a.defaults)
                    made = FunctionDef(name, args, self.retype(body), decorators, self.optional(returns), type_params, is_async)
                    out.append(Stmt(made, s.loc))
                case _:
                    out.append(map_blocks(self.retype, s))
        return out

    def function(self, name: str, loc: Loc, fresh: Callable[[str], str], copy: int) -> FunctionDef:
        w = self.w
        wd = w.wrapper
        f = self.f
        # (the first copy too: a decorator that is no ParamSpec's stays in the module as it is written)
        body = map_block(self.base, Copier(copy).body(wd.body))
        if not w.spec:
            args = with_positional(wd.args, wd.args.posonlyargs + wd.args.args, [])
            return FunctionDef(name, args, body, [], wd.returns, wd.type_params, wd.is_async)
        a = f.args
        if self.ret is None:
            raise SourceError(loc, f"{f.name} needs a return annotation to be decorated")
        if a.kwarg is not None:
            raise SourceError(a.kwarg.loc, f"**{a.kwarg.name} of a decorated function is not supported")
        # the decorated function's parameters, under names the wrapper does not use
        for x in a.all_args():
            if uses(x.name, body):
                renamed = Renamer(x.name, fresh(x.name)).body(body)
                if renamed is None:
                    what = f"the parameter {x.name} of {f.name} has a name its decorator's wrapper ({wd.name}) uses"
                    raise SourceError(x.loc, what + " for something else: not supported yet, rename one")
                body = renamed
        body = self.retype(map_block(self.call, body))
        if is_none_type(self.ret):
            without = WithoutResult(self.target, body)
            for n in without.refused:
                what = f"{n} holds what {f.name} gives, None, and is bound to something else in {wd.name} too"
                raise SourceError(w.loc, what + ": not supported yet, rename one")
            body = without.block(body)
        if uses(ARGS, body) or uses(KWARGS, body):
            what = f"this wrapper uses *{self.vararg} or **{self.kwarg} otherwise than as"
            how = f"{w.param}(*{self.vararg}, **{self.kwarg}): a ParamSpec decorator is written into the function it decorates"
            raise SourceError(w.loc, f"{what} {how} (docs/design/decorators.md)")
        return FunctionDef(name, a, body, [], self.optional(wd.returns), wd.type_params, wd.is_async)


class SelfCalls:
    """`target(self, ...)` as `self.target(...)`."""

    def __init__(self, target: str) -> None:
        self.target = target

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Call(Expr(e=Name(n)) as f, args, kws) if n == self.target and len(args) > 0:
                match args[0].e:
                    case Starred():
                        return x
                    case _:
                        return Expr(Call(Expr(Attribute(args[0], n), f.loc), args[1:], kws), x.loc)
            case _:
                return x


def as_self(w: Wrapping, cname: str, method: str, loc: Loc) -> Wrapping:
    """The wrapping with its wrapper's first parameter named self."""
    wd = w.wrapper
    params = wd.args.posonlyargs + wd.args.args
    if len(params) == 0:
        raise SourceError(loc, f"{wd.name} wraps a function without parameters: a method has self")
    first = params[0].name
    body = wd.body
    if first != "self":
        if uses("self", body) or any(x.name == "self" for x in params[1:]) or binds(first, body):
            what = f"the first parameter of {wd.name}, {first}, is self in the method {cname}.{method}"
            raise SourceError(w.loc, what + ", and has another meaning there: not supported yet, name it self")
        body = map_block(lambda x: renamed_to_self(first, x), body)
    args = with_positional(wd.args, [], [Arg("self", None, params[0].loc)] + params[1:])
    return Wrapping(w.param, with_body(wd, args, body), w.loc, w.wrapped, w.spec, w.result, w.state)


def renamed_to_self(name: str, x: Expr) -> Expr:
    match x.e:
        case Name(n) if n == name:
            return name_expr("self", x.loc)
        case _:
            return x


def expand_method(
    w: Wrapping,
    held: dict[str, str],
    cname: str,
    target: str,
    shown: str,
    f: FunctionDef,
    name: str,
    loc: Loc,
    fresh: Callable[[str], str],
    copy: int,
) -> FunctionDef:
    """The wrapper of the method f of a class, whose own def is now the method `target` beside it: a method that calls
    it as `self.target(...)`. (The name is the class's own, so no subclass's method takes its place there.)"""
    own = w if w.spec else as_self(w, cname, f.name, loc)
    g = Expansion(own, held, target, shown, f).function(name, loc, fresh, copy)
    body = map_block(SelfCalls(target).expr, g.body)
    if uses(target, body):
        how = f"otherwise than by calling it: on a method ({cname}.{f.name}) that is not supported yet"
        raise SourceError(w.loc, f"{w.wrapper.name} uses {w.param} {how}")
    a = g.args
    if len(a.posonlyargs) == 1 and len(a.args) == 0:
        # (a property's getter is written with self alone)
        a = with_positional(a, [], a.posonlyargs)
    return with_body(g, a, body)
