# SPDX-License-Identifier: MIT
"""functools.cache and lru_cache on a function of the module's top (compiler/ocaml/src/syntax/memo.ml), written into the
program. For

    @cache
    def f(x: int, y: int = 2) -> str: ...

the module gets

    def _decorated_f(x: int, y: int = 2) -> str: ...      # the def
    $cache_f: dict[tuple[int, int, int], str] = {}        # and $hits_f, $misses_f
    def $cached_f($how: int, x: int, y: int) -> str: ...  # looks up, or calls _decorated_f
    def $value_f(x: int, y: int) -> str: ...              # f as a function value
    def f(x: int, y: int = 2) -> str: ...                 # the signature calls are checked by
    def $info_f() -> CacheInfo: ...
    def $clear_f() -> None: ...

and the checker makes a call of f one of $cached_f, with how the call gives its arguments."""

from __future__ import annotations

from syntax.ctxmgr import contains_yield
from syntax.made import path
from syntax.pyast import (
    AnnAssign,
    Arg,
    Arguments,
    Assign,
    Attribute,
    AugAssign,
    Call,
    Compare,
    Constant,
    Dict,
    Expr,
    ExprDesc,
    ExprStmt,
    FunctionDef,
    Global,
    If,
    Keyword,
    Loc,
    Name,
    Return,
    SourceError,
    Stmt,
    StmtDesc,
    Subscript,
    Tuple,
    UnaryOp,
    name_expr,
)

KEY = "$key"
HOW = "$how"
RESULT = "$result"
SELF = "$self"
UNLIMITED = -1
LARGEST = (1 << 62) - 1  # an OCaml int


def is_none_type(x: Expr) -> bool:
    match x.e:
        case Constant("None") | Constant("str", b"None"):
            return True
        case _:
            return False


# -- what a decorator says ---------------------------------------------------------------------------------------


def known_as(known: dict[str, str], x: Expr) -> str:
    match x.e:
        case Name(n):
            return known.get(n, "")
        case Attribute(Expr(e=Name(m)), n):
            return known.get(f"{m}.{n}", "")
        case _:
            return ""


def size_of(x: Expr) -> int:
    match x.e:
        case Constant("None"):
            return UNLIMITED
        case Constant("int", text) if int(text.decode("ascii"), 0) <= LARGEST:
            return int(text.decode("ascii"), 0)
        case UnaryOp("USub", Expr(e=Constant("int"))):
            return 0
        case _:
            why = "is an int written here or None: another expression is not supported yet"
            raise SourceError(x.loc, "lru_cache's maxsize " + why)


def check_off(x: Expr) -> None:
    match x.e:
        case Constant("bool", b"0"):
            pass
        case _:
            raise SourceError(x.loc, "lru_cache(typed=True) is not supported yet")


def kind(known: dict[str, str], d: Expr) -> int | None:
    """How many entries the decorator says the cache holds (UNLIMITED: any number); None: it is none of functools'.
    `known`: what the module's names mean ("cache", or "functools.cache")."""
    named = known_as(known, d)
    if named == "cache":
        return UNLIMITED
    if named == "lru_cache":
        return 128
    match d.e:
        case Call(g, args, kws):
            called = known_as(known, g)
            if called == "cache":
                raise SourceError(d.loc, "cache is written without a call: @cache")
            if called != "lru_cache":
                return None
            size = 128
            for i, x in enumerate(args):
                if i == 0:
                    size = size_of(x)
                elif i == 1:
                    check_off(x)
                else:
                    raise SourceError(d.loc, "lru_cache() takes maxsize and typed")
            for k in kws:
                if k.arg == "maxsize" and len(args) == 0:
                    size = size_of(k.value)
                elif k.arg == "typed" and len(args) < 2:
                    check_off(k.value)
                else:
                    raise SourceError(k.loc, "lru_cache() takes maxsize and typed")
            return size
        case _:
            return None


# -- the functions written ------------------------------------------------------------------------------------------


class Maker:
    """Expressions and statements at one place."""

    def __init__(self, at: Loc) -> None:
        self.at = at

    def e(self, x: ExprDesc) -> Expr:
        return Expr(x, self.at)

    def s(self, x: StmtDesc) -> Stmt:
        return Stmt(x, self.at)

    def name(self, n: str) -> Expr:
        return name_expr(n, self.at)

    def int(self, n: int) -> Expr:
        return self.e(Constant("int", str(n).encode("ascii")))

    def none(self) -> Expr:
        return self.e(Constant("None", b""))

    def sub(self, t: str, xs: list[Expr]) -> Expr:
        return self.e(Subscript(self.name(t), xs[0] if len(xs) == 1 else self.e(Tuple(xs))))

    def call(self, f: Expr, xs: list[Expr]) -> Expr:
        return self.e(Call(f, xs, []))

    def method(self, on: str, name: str, xs: list[Expr]) -> Expr:
        return self.call(self.e(Attribute(self.name(on), name)), xs)

    def set(self, n: str, v: Expr) -> Stmt:
        return self.s(Assign([self.name(n)], v))

    def declare(self, n: str, t: Expr, v: Expr) -> Stmt:
        return self.s(AnnAssign(self.name(n), t, v, True))

    def add(self, n: str) -> Stmt:
        return self.s(AugAssign(self.name(n), "Add", self.int(1)))

    def do(self, x: Expr) -> Stmt:
        return self.s(ExprStmt(x))

    def give(self, x: Expr | None) -> Stmt:
        return self.s(Return(x))

    def when(self, op: str, a: Expr, b: Expr, then: list[Stmt]) -> Stmt:
        return self.s(If(self.e(Compare(a, [op], [b])), then, []))

    def arguments(self, xs: list[Arg]) -> Arguments:
        return Arguments([], xs, None, [], [], None, [])

    def function(self, name: str, args: list[Arg], returns: Expr, body: list[Stmt]) -> Stmt:
        return self.s(FunctionDef(name, self.arguments(args), body, [], returns, [], False))


def expand(size: int, f: FunctionDef, definition: Stmt, impl: str, cacheinfo: str, at: Loc, on_self: bool) -> list[Stmt]:
    """The statements for f, whose def is `definition` under the name `impl`; `at` is the decorator's place, `cacheinfo`
    the module's name for CacheInfo; `on_self`: impl is a method of the first parameter."""
    a = f.args
    if f.is_async or contains_yield(f.body):
        why = "is not supported: the cache would keep the generator, which runs once"
        raise SourceError(at, "a cached generator or async function " + why)
    if len(f.type_params) > 0:
        raise SourceError(at, "a cached generic function is not supported yet")
    if a.vararg is not None or a.kwarg is not None:
        raise SourceError(at, "a cached function with *args or **kwargs is not supported yet")
    params = a.posonlyargs + a.args + a.kwonlyargs
    if len(params) > 12:
        raise SourceError(at, "a cached function with more than 12 parameters is not supported yet")
    if f.returns is None:
        raise SourceError(at, f"{f.name} needs a return annotation to be cached")
    ret = f.returns
    types: list[Expr] = []
    for x in params:
        if x.annotation is None:
            raise SourceError(at, f"{f.name} needs type hints to be cached")
        types.append(x.annotation)
    m = Maker(at)
    none = is_none_type(ret)
    cache = "$cache_" + f.name
    hits = "$hits_" + f.name
    misses = "$misses_" + f.name
    plain = [Arg(x.name, t, at) for x, t in zip(params, types)]
    given = [m.name(x.name) for x in params]
    # the def called, its keyword-only parameters by keyword
    xs = [m.name(x.name) for x in a.posonlyargs + a.args]
    callee = m.name(impl)
    if on_self:
        callee = m.e(Attribute(xs[0], impl))
        xs = xs[1:]
    real = m.e(Call(callee, xs, [Keyword(x.name, m.name(x.name), at) for x in a.kwonlyargs]))
    value_type = m.name("bool") if none else ret
    # a nan is no key here: such a call is not kept, as CPython finds only the same float object
    uncached = [m.add(misses)] + ([m.do(real), m.give(None)] if none else [m.give(real)])
    counts = m.s(Global([hits, misses]))
    body = [counts]
    if size == 0:
        body.extend(uncached)
    else:
        for x, t in zip(params, types):
            match t.e:
                case Name("float"):
                    body.append(m.when("NotEq", m.name(x.name), m.name(x.name), uncached))
                case _:
                    pass
        body.extend(lookup(m, size, cache, hits, misses, given, value_type, none, real, ret))
    every = m.e(Constant("int", str(len(params) + 1).encode("ascii")))  # all by position
    ask = m.call(m.name("$cached_" + f.name), [every] + given)
    through = [m.do(ask)] if none else [m.give(ask)]
    most = m.none() if size == UNLIMITED else m.int(size)
    info = m.call(m.name(cacheinfo), [m.name(hits), m.name(misses), most, length(m, cache)])
    keys = m.name("int") if len(params) == 0 else m.sub("tuple", [m.name("int")] + types)
    out = [
        definition,
        m.declare(cache, m.sub("$memo", [keys, value_type]), m.e(Dict([], []))),
        m.set(hits, m.int(0)),
        m.set(misses, m.int(0)),
        m.function("$cached_" + f.name, [Arg(HOW, m.name("int"), at)] + plain, ret, body),
        m.function("$value_" + f.name, plain, ret, through),
        m.s(FunctionDef(f.name, f.args, through, [], f.returns, f.type_params, f.is_async)),
        m.function("$info_" + f.name, [], m.name(cacheinfo), [m.give(info)]),
        m.function(
            "$clear_" + f.name,
            [],
            m.none(),
            [counts, m.do(m.method(cache, "clear", [])), m.set(hits, m.int(0)), m.set(misses, m.int(0))],
        ),
    ]
    # each at a place of its own, on the decorator's line: a scope is known by its place
    for i in range(1, len(out)):
        out[i] = Stmt(out[i].s, Loc(at.line, at.col + i, at.line, at.col + i))
    return out


def length(m: Maker, cache: str) -> Expr:
    return m.call(m.name("$builtin_len"), [m.name(cache)])  # (whatever `len` is in the program)


def lookup(
    m: Maker,
    size: int,
    cache: str,
    hits: str,
    misses: str,
    given: list[Expr],
    value_type: Expr,
    none: bool,
    real: Expr,
    ret: Expr,
) -> list[Stmt]:
    item = m.e(Subscript(m.name(cache), m.name(KEY)))
    store = m.s(Assign([item], m.name(RESULT)))
    give = m.give(None if none else m.name(RESULT))
    out = [m.set(KEY, m.name(HOW) if len(given) == 0 else m.e(Tuple([m.name(HOW)] + given)))]
    if size == UNLIMITED:
        found = [m.add(hits), m.give(None if none else item)]
    else:
        # used last: to the end of the dict
        found = [m.add(hits), m.declare(RESULT, value_type, m.method(cache, "pop", [m.name(KEY)])), store, give]
    out.append(m.when("In", m.name(KEY), m.name(cache), found))
    out.append(m.add(misses))
    if none:
        out.append(m.do(real))
        out.append(m.declare(RESULT, m.name("bool"), m.e(Constant("bool", b"1"))))
    else:
        out.append(m.declare(RESULT, ret, real))
    if size == UNLIMITED:
        out.append(store)
    else:
        # (a call inside this one may have stored the key already: it stays)
        drop = m.when("GtE", length(m, cache), m.int(size), [m.do(m.method(cache, "drop_first", []))])
        out.append(m.when("NotIn", m.name(KEY), m.name(cache), [drop, store]))
    out.append(give)
    return out


# -- methods -------------------------------------------------------------------------------------------------------------


def method_key(c: str, name: str) -> str:
    """The name $cached_ and the others are given for a method of a class."""
    return path([c, name])


def expand_method(
    size: int, f: FunctionDef, cname: str, impl: str, place: Loc, cacheinfo: str, at: Loc
) -> tuple[list[Stmt], list[Stmt]]:
    """What stands in the class for the method f (its def under a name of its own, and a method that asks the lookup), and
    what follows the class: a function's statements, for one whose first parameter is self."""
    a = f.args
    key = method_key(cname, f.name)
    if len(a.posonlyargs) > 0:
        first = a.posonlyargs[0]
        posonly = a.posonlyargs[1:]
        rest = a.args
    elif len(a.args) > 0:
        first = a.args[0]
        posonly = []
        rest = a.args[1:]
    else:
        raise SourceError(at, "a method takes self")
    m = Maker(at)
    definition = Stmt(FunctionDef(impl, a, f.body, [], f.returns, f.type_params, f.is_async), place)
    # self is the first of the lookup's parameters, whatever the kinds of the others
    shown = Arg(SELF, m.name(cname), first.loc)
    args = Arguments([shown] + posonly, rest, a.vararg, a.kwonlyargs, a.kw_defaults, a.kwarg, a.defaults)
    as_function = FunctionDef(key, args, f.body, [], f.returns, f.type_params, f.is_async)
    after: list[Stmt] = []
    for s in expand(size, as_function, definition, impl, cacheinfo, at, True)[1:]:
        match s.s:
            case FunctionDef(name) if name == key:
                pass
            case _:
                after.append(s)
    given = [m.name(x.name) for x in posonly + rest + a.kwonlyargs]
    every = m.e(Constant("int", str(len(given) + 2).encode("ascii")))
    ask = m.call(m.name("$cached_" + key), [every, m.name(first.name)] + given)
    none = f.returns is not None and is_none_type(f.returns)
    body = [m.do(ask) if none else m.give(ask)]
    return ([definition, m.s(FunctionDef(f.name, a, body, [], f.returns, f.type_params, f.is_async))], after)
