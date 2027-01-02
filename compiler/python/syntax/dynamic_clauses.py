# SPDX-License-Identifier: MIT
"""Clauses and lambdas of dynamic code written as what the checker knows: a class pattern's own __match_args__, an except clause of a
computed class or of a name that is bound elsewhere, a lambda with *args (own_match_args, computed_handlers, except_names and
starred_lambdas in compiler/ocaml/src/semantic/dynamic.ml)."""

from __future__ import annotations

from syntax.ast_map import Mapper, map_block, map_blocks
from syntax.ast_names import Names, assigned_names, handler_names
from syntax.ast_walk import blocks, children, own_exprs, present, target_names
from syntax.ctxmgr import after_future, import_at, import_one
from syntax.dynamic_forms import Bound, hidden_builtin
from syntax.pyast import (
    AnnAssign,
    Arguments,
    Assign,
    Attribute,
    AugAssign,
    BinOp,
    Call,
    Case,
    ClassDef,
    Constant,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Handler,
    If,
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
    Pattern,
    Raise,
    Return,
    SetComp,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    With,
    name_expr,
)

UNBOUND = "<unbound>"


# -- getattr(x, "__dict__") ---------------------------------------------------------------------------------------------

DICT_OR = "_snk_object_dict_or"  # stdlib/_dyn_vars.py's object_dict_or


class SpecialGetattrs:
    """getattr(x, "__dict__") and getattr(x, "__class__"): the attribute, which the compiler gives; with a value for where there is
    none, object_dict_or of stdlib/_dyn_vars.py. And x.__class__(...), which no object has as a method: type(x)(...)"""

    def __init__(self) -> None:
        self.used = False

    def called(self, x: Expr) -> Expr:
        match x.e:
            case Call(Expr(e=Attribute(of, "__class__")) as f, args, kws):
                kind = Expr(Call(name_expr(hidden_builtin("type"), f.loc), [of], []), f.loc)
                return Expr(Call(kind, args, kws), x.loc)
            case _:
                return x

    def read(self, x: Expr) -> Expr:
        match x.e:
            case Call(Expr(e=Name("getattr")), [of, Expr(e=Constant("str", b"__dict__" | b"__class__" as n))], []):
                return self.called(Expr(Attribute(of, n.decode("utf-8")), x.loc))
            case Call(Expr(e=Name("getattr")), [of, Expr(e=Constant("str", b"__class__")), Expr(e=Constant())], []):
                return self.called(Expr(Attribute(of, "__class__"), x.loc))
            case Call(Expr(e=Name("getattr")) as f, [of, Expr(e=Constant("str", b"__dict__")), other], []):
                self.used = True
                return Expr(Call(name_expr(DICT_OR, f.loc), [of, other], []), x.loc)
            case _:
                return self.called(x)

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        own = "getattr" in assigned_names(ss)
        body = Mapper(self.called if own else self.read).block(ss)
        if not self.used:
            return body
        return after_future([import_one("_dyn_vars", "object_dict_or", DICT_OR, import_at(body))], body)


# -- case Node(a, b) ----------------------------------------------------------------------------------------------------


class MatchArgs:
    """What a class statement says of its class's __match_args__."""

    def __init__(self, names: list[str] | None, base: str, of_fields: bool) -> None:
        self.names = names
        self.base = base  # the class above, or ""
        self.of_fields = of_fields  # a dataclass's are its fields


def texts(x: Expr | None) -> list[str] | None:
    if x is None:
        return None
    out: list[str] = []
    match x.e:
        case Tuple(xs):
            for y in xs:
                match y.e:
                    case Constant("str", text):
                        out.append(text.decode("utf-8", "replace"))
                    case _:
                        return None
            return out
        case _:
            return None


def match_args(s: Stmt) -> list[str] | None:
    match s.s:
        case Assign([Expr(e=Name("__match_args__"))], v):
            return texts(v)
        case AnnAssign(Expr(e=Name("__match_args__")), _, given, _):
            return texts(given)
        case _:
            return None


def is_dataclass(d: Expr) -> bool:
    """Whether the decorator is dataclass, without match_args=False."""
    match d.e:
        case Call(f, _, kws):
            for k in kws:
                match k.value.e:
                    case Constant("bool", b"0") if k.arg == "match_args":
                        return False
                    case _:
                        pass
            x = f
        case _:
            x = d
    match x.e:
        case Name(n) | Attribute(_, n):
            return n == "dataclass"
        case _:
            return False


class OwnMatchArgs:
    """case Node(a, b) of a class of the module with a __match_args__ = ("op", "args") of its own, or its base's: Node(op=a, args=b)."""

    def __init__(self) -> None:
        self.classes: dict[str, MatchArgs] = {}

    def note(self, ss: list[Stmt]) -> None:
        for s in ss:
            match s.s:
                case ClassDef(name=name, bases=bases, body=body, decorators=decorators):
                    names: list[str] | None = None
                    for b in body:
                        if names is None:
                            names = match_args(b)
                    base = ""
                    if len(bases) > 0:
                        match bases[0].e:
                            case Name(n):
                                base = n
                            case _:
                                pass
                    of_fields = names is None and any(is_dataclass(d) for d in decorators)
                    self.classes[name] = MatchArgs(names, base, of_fields)
                case _:
                    for block in blocks(s):
                        self.note(block)

    def names_of(self, name: str) -> list[str] | None:
        seen: list[str] = []
        n = name
        while n in self.classes and n not in seen:
            c = self.classes[n]
            if c.names is not None:
                return c.names
            if c.of_fields:
                return None
            seen.append(n)
            n = c.base
        return None

    def own_above(self, name: str) -> bool:
        seen: list[str] = []
        n = name
        while n in self.classes and n not in seen:
            c = self.classes[n]
            if c.names is not None:
                return True
            seen.append(n)
            n = c.base
        return False

    def fields_above(self, name: str) -> bool:
        """Whether the class's are a dataclass's fields, with a class above that has some of its own."""
        seen: list[str] = []
        n = name
        while n in self.classes and n not in seen:
            c = self.classes[n]
            if c.names is not None:
                return False
            if c.of_fields:
                return self.own_above(c.base)
            seen.append(n)
            n = c.base
        return False

    def read(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(Expr(e=Name(n)), "__match_args__") if self.fields_above(n):
                what = "of a dataclass below a class with one of its own is not supported yet"
                raise SourceError(x.loc, f"{n}.__match_args__ {what}")
            case _:
                return x

    def pattern(self, p: Pattern) -> Pattern:
        match p.p:
            case MatchSequence(ps):
                return Pattern(MatchSequence([self.pattern(q) for q in ps]), p.loc)
            case MatchMapping(keys, ps, rest):
                return Pattern(MatchMapping(keys, [self.pattern(q) for q in ps], rest), p.loc)
            case MatchAs(q, name):
                return Pattern(MatchAs(None if q is None else self.pattern(q), name), p.loc)
            case MatchOr(ps):
                return Pattern(MatchOr([self.pattern(q) for q in ps]), p.loc)
            case MatchClass(cls, ps, attrs, kwd):
                given = [self.pattern(q) for q in ps]
                named = [self.pattern(q) for q in kwd]
                names: list[str] | None = None
                match cls.e:
                    case Name(n):
                        names = self.names_of(n)
                    case _:
                        pass
                if names is None or len(given) > len(names):
                    return Pattern(MatchClass(cls, given, attrs, named), p.loc)
                return Pattern(MatchClass(cls, [], names[: len(given)] + attrs, given + named), p.loc)
            case _:
                return p

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(s) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case FunctionDef() as f:
                return with_body(s, f, self.block(f.body))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                return Stmt(ClassDef(name, bases, keywords, self.block(body), decorators, type_params), s.loc)
            case Match(x, cases):
                return Stmt(Match(x, [Case(self.pattern(c.pattern), c.guard, self.block(c.body)) for c in cases]), s.loc)
            case _:
                return map_blocks(self.block, s)

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        self.note(ss)
        map_block(self.read, ss)
        return self.block(ss) if any(c.names is not None for c in self.classes.values()) else ss


def with_body(s: Stmt, f: FunctionDef, body: list[Stmt]) -> Stmt:
    return Stmt(FunctionDef(f.name, f.args, body, f.decorators, f.returns, f.type_params, f.is_async), s.loc)


# -- except clauses -----------------------------------------------------------------------------------------------------


def start_of(h: Handler) -> Loc:
    if len(h.body) == 0:
        return h.loc
    l = h.body[0].loc
    return Loc(l.line, l.col, l.line, l.col)


def clause_name(n: str, own: str, at: Loc, body: list[Stmt]) -> list[Stmt]:
    """The body of a clause whose exception is `own`: n is given it first, and unbound as the clause ends."""

    def given(v: str) -> Stmt:
        return Stmt(Assign([name_expr(n, at)], name_expr(v, at)), at)

    return [given(own), Stmt(Try(body, [], [], [given(UNBOUND)]), at)]


class ComputedHandlers:
    """except E as e, where E is a value that only the run knows (a parameter, a variable, self.errors): such a clause and those after
    it in one that tests the exception:

    except KeyError: a        -->   except KeyError: a
    except errors as e: b           except BaseException as x:
    except OSError: c                   if isinstance(x, errors): e = x; b
                                        elif isinstance(x, OSError): c
                                        else: raise"""

    def __init__(self, ss: list[Stmt]) -> None:
        self.bound = Bound()
        self.bound.block(ss)

    def builtin(self, n: str) -> str:
        """(a definition of the program's own hides neither name)"""
        return hidden_builtin(n) if n in self.bound.times else n

    def computed(self, names: Names, x: Expr) -> bool:
        match x.e:
            case Name(n):
                return n in names
            case Attribute(b, _):
                return self.computed(names, b)
            case Tuple(xs):
                return any(self.computed(names, y) for y in xs)
            case Starred() | Call() | Subscript() | BinOp():
                return True
            case _:
                return False

    def scope(self, around: Names, ss: list[Stmt]) -> list[Stmt]:
        names = dict(around)
        for n in assigned_names(ss):
            names[n] = True
        return self.block(names, ss)

    def block(self, names: Names, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(names, s) for s in ss]

    def stmt(self, names: Names, s: Stmt) -> Stmt:
        match s.s:
            case FunctionDef() as f:
                inside = dict(names)
                for a in f.args.all_args():
                    inside[a.name] = True
                return with_body(s, f, self.scope(inside, f.body))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                return Stmt(ClassDef(name, bases, keywords, self.block(names, body), decorators, type_params), s.loc)
            case Try(body, hs, orelse, final):
                handlers = self.handlers(names, hs)
                other = self.block(names, orelse)
                return Stmt(Try(self.block(names, body), handlers, other, self.block(names, final)), s.loc)
            case _:
                return map_blocks(lambda b: self.block(names, b), s)

    def handlers(self, names: Names, given: list[Handler]) -> list[Handler]:
        hs = [Handler(h.type, h.name, self.block(names, h.body), h.loc) for h in given]
        k = 0
        while k < len(hs):
            t = hs[k].type
            if t is not None and self.computed(names, t):
                break
            k += 1
        if k == len(hs):
            return hs
        first = hs[k]
        own = f"_snk_caught_{first.loc.line}_{first.loc.col}"
        test = [Stmt(Raise(None, None), first.loc)]
        for h in reversed(hs[k:]):
            body = h.body if h.name is None else clause_name(h.name, own, start_of(h), h.body)
            t = h.type
            if t is None:
                test = body
            else:
                asked = Call(name_expr(self.builtin("isinstance"), t.loc), [name_expr(own, t.loc), t], [])
                test = [Stmt(If(Expr(asked, t.loc), body, test), h.loc)]
        every = name_expr(self.builtin("BaseException"), first.loc)
        return hs[:k] + [Handler(every, own, test, first.loc)]


def bound_in(n: str, ss: list[Stmt]) -> bool:
    """Whether the body of a clause binds the name n again, by an assignment or a clause of its own."""
    names = assigned_names(ss)
    handler_names(ss, names)
    return n in names


class ExceptNames:
    """except X as e, where the function (or the module's top) binds e elsewhere too: the clause has a name of its own, which e is
    given first and which unbinds e as it ends."""

    def __init__(self, top: bool, params: list[str], ss: list[Stmt]) -> None:
        self.top = top
        self.bound: dict[str, int] = {n: 0 for n in params}  # each name, by the first line that binds it
        self.inside: list[str] = []  # the names of the clauses around a statement that are given so
        self.binds(ss)

    def targets(self, line: int, x: Expr) -> None:
        for n in target_names(x):
            if n not in self.bound:
                self.bound[n] = line

    def binds(self, ss: list[Stmt]) -> None:
        for s in ss:
            line = s.loc.line
            match s.s:
                case Assign(ts, _):
                    for t in ts:
                        self.targets(line, t)
                case AugAssign(x, _, _) | AnnAssign(x, _, _, _) | For(x, _, _, _):
                    self.targets(line, x)
                case With(items, _):
                    for i in items:
                        if i.target is not None:
                            self.targets(line, i.target)
                case _:
                    pass
            for b in blocks(s):
                self.binds(b)

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(s) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case FunctionDef() as f:
                inner = ExceptNames(False, [a.name for a in f.args.all_args()], f.body)
                return with_body(s, f, inner.block(f.body))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                around = self.inside
                self.inside = []
                own = self.block(body)
                self.inside = around
                return Stmt(ClassDef(name, bases, keywords, own, decorators, type_params), s.loc)
            case Try(body, hs, orelse, final):
                handlers = [self.handler(h) for h in hs]
                return Stmt(Try(self.block(body), handlers, self.block(orelse), self.block(final)), s.loc)
            case _:
                return map_blocks(self.block, s)

    def handler(self, h: Handler) -> Handler:
        n = h.name
        # (in a function, the checker does the same for a name bound before the clause, and not again in it, by a clause there neither)
        if n is None or n not in self.bound or not (self.top or self.bound[n] > h.loc.line or n in self.inside or bound_in(n, h.body)):
            return Handler(h.type, n, self.block(h.body), h.loc)
        self.inside.append(n)
        body = self.block(h.body)
        self.inside.pop()
        own = f"_snk_except_{h.loc.line}_{h.loc.col}"
        return Handler(h.type, own, clause_name(n, own, start_of(h), body), h.loc)


# -- lambda *a, **k: ... ------------------------------------------------------------------------------------------------


def constant(x: Expr) -> bool:
    match x.e:
        case Constant():
            return True
        case UnaryOp(_, y):
            return constant(y)
        case Tuple(xs):
            return all(constant(y) for y in xs)
        case _:
            return False


class StarredLambdas:
    """A lambda with *args, **kwargs or parameters by keyword alone: a def before the statement it is in,

        bus.on("x", lambda who, **k: who)   -->   def _snk_lambda_3_12(who, **k): return who
                                                  bus.on("x", _snk_lambda_3_12)

    but in a comprehension or another lambda, whose names it may read, and in a class body: those stay errors, and so does one with a
    default that is evaluated where the statement evaluates something else before it, or may not come to it, or comes to it again."""

    def __init__(self) -> None:
        self.first: set[Loc] = set()  # those that the statement comes to before it runs anything
        self.kept: set[Loc] = set()  # those in a comprehension, a lambda or a class body
        self.quiet = True
        self.made: list[Stmt] = []
        self.at = Loc(0, 0, 0, 0)

    def evaluated(self, x: Expr) -> None:
        match x.e:
            case Constant() | Name():
                pass
            case Lambda(a, _):
                if self.quiet:
                    self.first.add(x.loc)
                if not all(constant(d) for d in a.default_values()):
                    self.quiet = False
            case Attribute(y, _) | Starred(y):
                self.evaluated(y)
            case List(xs) | Tuple(xs):
                for y in xs:
                    self.evaluated(y)
            case Call(f, args, kws):
                self.evaluated(f)
                for y in args:
                    self.evaluated(y)
                for k in kws:
                    self.evaluated(k.value)
                self.quiet = False
            case _:
                self.quiet = False

    def evaluated_first(self, s: Stmt) -> None:
        x: Expr | None = None
        match s.s:
            case ExprStmt(v) | Assign(_, v) | If(v, _, _) | For(_, v, _, _):
                x = v
            case Return(given) | AnnAssign(_, _, given, _):
                x = given
            case _:
                pass
        if x is not None:
            self.quiet = True
            self.evaluated(x)

    def look(self, within: bool, x: Expr) -> None:
        inside = within
        is_lambda = False
        match x.e:
            case ListComp() | SetComp() | DictComp() | GeneratorExp():
                inside = True
            case Lambda():
                is_lambda = True
            case _:
                pass
        if is_lambda and inside:
            self.kept.add(x.loc)
        for y in children(x):
            self.look(inside or is_lambda, y)

    def hoisted(self, x: Expr, a: Arguments) -> bool:
        if a.vararg is None and a.kwarg is None and len(a.kwonlyargs) == 0:
            return False
        return x.loc not in self.kept and (x.loc in self.first or all(constant(d) for d in a.default_values()))

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Lambda(args, value) if self.hoisted(x, args):
                fname = f"_snk_lambda_{x.loc.line}_{x.loc.col}"
                l = self.at
                at = Loc(l.line, l.col + 3 + len(self.made), l.end_line, l.end_col)
                body = [Stmt(Return(value), value.loc)]
                self.made.append(Stmt(FunctionDef(fname, args, body, [], None, [], False), at))
                return name_expr(fname, x.loc)
            case _:
                return x

    def block(self, in_class: bool, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            out.extend(self.stmt(in_class, s))
        return out

    def stmt(self, in_class: bool, s: Stmt) -> list[Stmt]:
        # the statements in it first: what is left of theirs is kept
        match s.s:
            case FunctionDef() as f:
                new = with_body(s, f, self.block(False, f.body))
                own = f.decorators + f.args.defaults + present(f.args.kw_defaults)
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                new = Stmt(ClassDef(name, bases, keywords, self.block(True, body), decorators, type_params), s.loc)
                own = decorators
            case _:
                new = map_blocks(lambda b: self.block(in_class, b), s)
                own = own_exprs(new)
        for x in own:
            self.look(in_class, x)
        self.evaluated_first(new)
        if in_class:
            return [new]
        self.made = []
        self.at = s.loc
        changed = map_block(self.expr, [new])
        return self.made + changed
