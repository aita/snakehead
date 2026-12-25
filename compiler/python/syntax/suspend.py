# SPDX-License-Identifier: MIT
"""Suspensions inside larger expressions (compiler/ocaml/src/syntax/suspend.ml): `total += yield n`, `print(await fetch(k))`.
The checker and the lowering take a yield, yield from or await only as a statement or as the whole value of an assignment
to a name (or of a return); this pass rewrites the other forms into those, keeping Python's order of evaluation:

    f(self.a, await g(), h())   =>   operand_1 = self.a
                                     awaited_2 = await g()
                                     f(operand_1, awaited_2, h())

What Python evaluates before a suspension goes into a local before it, unless reading it later gives the same. One
evaluated only sometimes is rejected, as is one in an assignment target or a format spec."""

from __future__ import annotations

from syntax.ast_walk import blocks, children, own_exprs, present, walrus_in
from syntax.lexer import LexError, tokenize_expr
from syntax.pyast import (
    AnnAssign,
    Assert,
    Assign,
    Attribute,
    AugAssign,
    Await,
    BinOp,
    BoolOp,
    Call,
    ClassDef,
    Compare,
    Comprehension,
    Constant,
    Delete,
    Dict,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FormattedValue,
    FunctionDef,
    GeneratorExp,
    Global,
    Handler,
    If,
    IfExp,
    JoinedStr,
    Keyword,
    Lambda,
    List,
    ListComp,
    Loc,
    Name,
    NamedExpr,
    Nonlocal,
    Raise,
    Return,
    Set,
    SetComp,
    Simple,
    Slice,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Try,
    Tuple,
    TypeParam,
    UnaryOp,
    While,
    With,
    WithItem,
    Yield,
    YieldFrom,
    name_expr,
)


def is_susp(x: Expr) -> bool:
    match x.e:
        case Yield() | YieldFrom() | Await():
            return True
        case _:
            return False


def has_susp(x: Expr) -> bool:
    """Whether a suspension is in it, not counting lambdas and comprehensions (scopes of their own, which the checker
    rejects a suspension in)."""
    match x.e:
        case Yield() | YieldFrom() | Await():
            return True
        case Lambda() | ListComp() | SetComp() | DictComp() | GeneratorExp() | Constant() | Name():
            return False
        case _:
            return any(has_susp(y) for y in children(x))


def first_susp(x: Expr) -> Expr:
    if not is_susp(x):
        for y in children(x):
            if has_susp(y):
                return first_susp(y)
    return x


def stable(x: Expr, bound: list[str]) -> bool:
    """Reading it after a suspension gives what reading it before gives (`bound`: the names a `:=` evaluated between the
    two binds)."""
    match x.e:
        case Name(n):
            return n not in bound
        case Constant():
            return True
        case Lambda():
            return len(bound) == 0
        case Call(Expr(e=Name("super")), [], []):
            return True
        case UnaryOp("USub" | "UAdd", Expr(e=Constant())):
            return True
        case List(xs) | Tuple(xs) | Set(xs):
            return all(stable(y, bound) for y in xs)
        case Dict(keys, values):
            if any(k is None or not stable(k, bound) for k in keys):
                return False
            return all(stable(y, bound) for y in values)
        case _:
            return False


def sometimes(what: str, x: Expr) -> None:
    if has_susp(x):
        why = "(evaluated only sometimes) is not supported: compute it into a variable first"
        raise SourceError(first_susp(x).loc, f"a yield or await {what} {why}")


def no_susp(what: str, x: Expr) -> None:
    if has_susp(x):
        raise SourceError(x.loc, f"a yield or await {what} is not supported")


def assign(loc: Loc, n: str, v: Expr) -> Stmt:
    return Stmt(Assign([name_expr(n, loc)], v), loc)


class Rewriter:
    """One function's statements. `used`: the names it uses, and the temporaries made."""

    def __init__(self, used: dict[str, bool]) -> None:
        self.used = used
        self.count: dict[str, int] = {}  # the last number of each kind of temporary
        self.pre: list[Stmt] = []  # the statements before the one being rewritten

    def fresh(self, base: str) -> str:
        while True:
            k = self.count.get(base, 0) + 1
            self.count[base] = k
            n = f"{base}_{k}"
            if n not in self.used:
                self.used[n] = True
                return n

    def hoist(self, x: Expr, bound: list[str]) -> Expr:
        """It into a local, unless it is stable."""
        if stable(x, bound):
            return x
        n = self.fresh("operand")
        self.pre.append(assign(x.loc, n, x))
        return name_expr(n, x.loc)

    def optional(self, x: Expr | None) -> Expr | None:
        return None if x is None else self.anf(x)

    def anf(self, x: Expr) -> Expr:
        """The statements evaluating its suspensions (and what Python evaluates before them) emitted, an expression
        without suspensions returned."""
        if not has_susp(x):
            return x
        loc = x.loc
        match x.e:
            case Yield() | YieldFrom() | Await():
                inner = self.operand(x)
                match x.e:
                    case Yield():
                        n = self.fresh("sent")
                    case Await():
                        n = self.fresh("awaited")
                    case _:
                        n = self.fresh("returned")
                self.pre.append(assign(loc, n, inner))
                return name_expr(n, loc)
            case BoolOp(op, xs):
                for y in xs[1:]:
                    sometimes("in a later operand of `and`" if op == "And" else "in a later operand of `or`", y)
                return Expr(BoolOp(op, [self.anf(xs[0])] + xs[1:]), loc)
            case IfExp(test, body, orelse):
                sometimes("in a branch of a conditional expression", body)
                sometimes("in a branch of a conditional expression", orelse)
                return Expr(IfExp(self.anf(test), body, orelse), loc)
            case Compare(a, ops, cs):
                for y in cs[1:]:
                    sometimes("in a later operand of a comparison chain", y)
                two = self.seq([a, cs[0]])
                return Expr(Compare(two[0], ops, [two[1]] + cs[1:]), loc)
            case BinOp(a, op, b):
                two = self.seq([a, b])
                return Expr(BinOp(two[0], op, two[1]), loc)
            case UnaryOp(op, a):
                return Expr(UnaryOp(op, self.anf(a)), loc)
            case NamedExpr(t, a):
                return Expr(NamedExpr(t, self.anf(a)), loc)
            case Attribute(a, attr):
                return Expr(Attribute(self.anf(a), attr), loc)
            case Starred(a):
                return Expr(Starred(self.anf(a)), loc)
            case Subscript(a, Expr(Slice(lower, upper, step), at)):
                rest = self.seq([a] + present([lower, upper, step]))
                k = 1
                bounds: list[Expr | None] = []
                for given in (lower, upper, step):
                    if given is None:
                        bounds.append(None)
                    else:
                        bounds.append(rest[k])
                        k += 1
                return Expr(Subscript(rest[0], Expr(Slice(bounds[0], bounds[1], bounds[2]), at)), loc)
            case Subscript(a, b):
                two = self.seq([a, b])
                return Expr(Subscript(two[0], two[1]), loc)
            case List(xs):
                return Expr(List(self.seq(xs)), loc)
            case Tuple(xs):
                return Expr(Tuple(self.seq(xs)), loc)
            case Set(xs):
                return Expr(Set(self.seq(xs)), loc)
            case Dict(keys, values):
                return self.dict_display(keys, values, loc)
            case Call(f, args, kws):
                return self.call(f, args, kws, loc)
            case JoinedStr(xs):
                return self.fstring(xs, loc)
            case _:
                raise SourceError(loc, "a yield or await here is not supported: compute it into a variable first")

    def dict_display(self, keys: list[Expr | None], values: list[Expr], loc: Loc) -> Expr:
        pairs: list[Expr] = []
        if any(k is None for k in keys):
            raise SourceError(loc, "** in a dict display is not supported")
        for k, v in zip(keys, values):
            if k is not None:
                pairs.append(k)
                pairs.append(v)
        done = self.seq(pairs)
        new_keys: list[Expr | None] = []
        for i in range(0, len(done), 2):
            new_keys.append(done[i])
        return Expr(Dict(new_keys, [done[i] for i in range(1, len(done), 2)]), loc)

    def call(self, f: Expr, args: list[Expr], kws: list[Keyword], loc: Loc) -> Expr:
        # a method's receiver is evaluated before the arguments; the method itself is looked up then too, which reads
        # nothing that may change
        values = [k.value for k in kws]
        match f.e:
            case Attribute(receiver, attr):
                done = self.seq([receiver] + args + values)
                callee = Expr(Attribute(done[0], attr), f.loc)
            case _:
                done = self.seq([f] + args + values)
                callee = done[0]
        n = 1 + len(args)
        return Expr(Call(callee, done[1:n], [Keyword(k.arg, v, k.loc) for k, v in zip(kws, done[n:])]), loc)

    def fstring(self, parts: list[Expr], loc: Loc) -> Expr:
        values: list[Expr] = []
        for p in parts:
            match p.e:
                case FormattedValue(v, _, spec):
                    if spec is not None and has_susp(spec):
                        raise SourceError(spec.loc, "a yield or await in a format spec is not supported")
                    values.append(v)
                case _:
                    pass
        done = self.seq(values)
        out: list[Expr] = []
        i = 0
        for p in parts:
            match p.e:
                case FormattedValue(_, conversion, spec):
                    out.append(Expr(FormattedValue(done[i], conversion, spec), p.loc))
                    i += 1
                case _:
                    out.append(p)
        return Expr(JoinedStr(out), loc)

    def seq(self, xs: list[Expr]) -> list[Expr]:
        """Operands evaluated in order: those before the last one holding a suspension are evaluated into locals first
        (their suspensions too), that one's suspensions next, the rest stay."""
        last = -1
        for i, x in enumerate(xs):
            if has_susp(x):
                last = i
        out: list[Expr] = []
        for i, x in enumerate(xs):
            if i < last:
                bound: list[str] = []
                for y in xs[i + 1 : last + 1]:
                    bound.extend(walrus_in(y))
                out.append(self.hoist(self.anf(x), bound))
            elif i == last:
                out.append(self.anf(x))
            else:
                out.append(x)
        return out

    def operand(self, x: Expr) -> Expr:
        """A suspension that is the statement itself: only what it is given is rewritten."""
        match x.e:
            case Yield(given):
                return Expr(Yield(self.optional(given)), x.loc)
            case YieldFrom(v):
                return Expr(YieldFrom(self.anf(v)), x.loc)
            case Await(v):
                return Expr(Await(self.anf(v)), x.loc)
            case _:
                return self.anf(x)

    def take(self) -> list[Stmt]:
        """The statements emitted, which are now the caller's."""
        pre = self.pre
        self.pre = []
        return pre

    # -- statements --

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        saved = self.take()
        out: list[Stmt] = []
        for s in ss:
            out.extend(self.stmt(s))
        self.pre = saved
        return out

    def stmt(self, s: Stmt) -> list[Stmt]:
        loc = s.loc
        match s.s:
            case FunctionDef() as f:
                return [Stmt(function(f), loc)]
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                members: list[Stmt] = []
                for d in body:
                    match d.s:
                        case FunctionDef() as m:
                            members.append(Stmt(function(m), d.loc))
                        case _:
                            members.append(d)
                return [Stmt(ClassDef(name, bases, keywords, members, decorators, type_params), loc)]
            case ExprStmt(x):
                done = self.operand(x)
                return self.take() + [Stmt(ExprStmt(done), loc)]
            case Assign([Expr(e=Name())] as ts, v) if is_susp(v):
                done = self.operand(v)
                return self.take() + [Stmt(Assign(ts, done), loc)]
            case Assign(ts, v):
                for t in ts:
                    no_susp("in an assignment target", t)
                done = self.anf(v)
                return self.take() + [Stmt(Assign(ts, done), loc)]
            case AnnAssign(t, a, value, simple):
                if value is None:
                    return [s]
                done = self.annotated(t, value)
                return self.take() + [Stmt(AnnAssign(t, a, done, simple), loc)]
            case AugAssign(t, op, v) if has_susp(v):
                return self.augmented(s, t, op, v)
            case Return(value):
                if value is None:
                    return [s]
                match value.e:
                    case Await() | YieldFrom():
                        done = self.operand(value)
                    case _:
                        done = self.anf(value)
                return self.take() + [Stmt(Return(done), loc)]
            case If(c, body, orelse):
                test = self.anf(c)
                pre = self.take()
                # (the else first: the order the OCaml numbers the temporaries in)
                other = self.block(orelse)
                return pre + [Stmt(If(test, self.block(body), other), loc)]
            case While(c, body, orelse):
                return [Stmt(self.loop(c, body, orelse), loc)]
            case For(t, it, body, orelse):
                no_susp("in a for loop's target", t)
                over = self.anf(it)
                pre = self.take()
                other = self.block(orelse)
                return pre + [Stmt(For(t, over, self.block(body), other), loc)]
            case With(items, body):
                return self.with_(s, items, body)
            case Raise(exc, cause):
                raised = self.seq(present([exc, cause]))
                made: list[Expr | None] = []
                for x in raised:
                    made.append(x)
                while len(made) < 2:
                    made.append(None)
                return self.take() + [Stmt(Raise(made[0], made[1]), loc)]
            case Assert(x, msg):
                if msg is not None:
                    sometimes("in an assert's message", msg)
                done = self.anf(x)
                return self.take() + [Stmt(Assert(done, msg), loc)]
            case Try(body, hs, orelse, final):
                last = self.block(final)
                other = self.block(orelse)
                handlers = [Handler(h.type, h.name, self.block(h.body), h.loc) for h in hs]
                return [Stmt(Try(self.block(body), handlers, other, last), loc)]
            case Delete(ts):
                for t in ts:
                    no_susp("in a del", t)
                return [s]
            case _:
                return [s]

    def annotated(self, t: Expr, v: Expr) -> Expr:
        match t.e:
            case Name() if is_susp(v):
                return self.operand(v)
            case _:
                no_susp("in an assignment target", t)
                return self.anf(v)

    def augmented(self, s: Stmt, t: Expr, op: str, v: Expr) -> list[Stmt]:
        """Python reads the target before it evaluates the value: an item's or a field's current value is read into a
        local, updated there (in place, as += on a list does) and stored."""
        no_susp("in an assignment target", t)
        bound = walrus_in(v)
        match t.e:
            case Name(n):
                if n not in bound:
                    done = self.anf(v)
                    return self.take() + [Stmt(AugAssign(t, op, done), s.loc)]
                target = t
            case Attribute(o, attr):
                target = Expr(Attribute(self.hoist(o, bound), attr), t.loc)
            case Subscript(o, i):
                two = self.seq([o, i])
                held = self.hoist(two[0], bound)
                target = Expr(Subscript(held, self.hoist(two[1], bound)), t.loc)
            case _:
                return [s]
        cur = self.fresh("current")
        self.pre.append(assign(t.loc, cur, target))
        done = self.anf(v)
        self.pre.append(Stmt(AugAssign(name_expr(cur, t.loc), op, done), s.loc))
        return self.take() + [Stmt(Assign([target], name_expr(cur, t.loc)), s.loc)]

    def loop(self, c: Expr, body: list[Stmt], orelse: list[Stmt]) -> While:
        if not has_susp(c):
            other = self.block(orelse)
            return While(c, self.block(body), other)
        # the condition's statements run before each test: while True, and a break
        if len(orelse) > 0:
            why = "a yield or await in the condition of a while with an else clause is not supported"
            raise SourceError(c.loc, why)
        test = self.anf(c)
        pre = self.take()
        leave = Stmt(If(test, [Stmt(Simple("Pass"), c.loc)], [Stmt(Simple("Break"), c.loc)]), c.loc)
        return While(Expr(Constant("bool", b"1"), c.loc), pre + [leave] + self.block(body), [])

    def with_(self, s: Stmt, items: list[WithItem], body: list[Stmt]) -> list[Stmt]:
        if any(has_susp(i.context) for i in items[1:]):
            # with a, b: is with a: with b: (b is evaluated after a's __enter__)
            return self.stmt(Stmt(With(items[:1], [Stmt(With(items[1:], body), s.loc)]), s.loc))
        for i in items:
            if i.target is not None:
                no_susp("in a with target", i.target)
        first = WithItem(self.anf(items[0].context), items[0].target)
        pre = self.take()
        return pre + [Stmt(With([first] + items[1:], self.block(body)), s.loc)]


# -- the names a function uses -----------------------------------------------------------------------------------


TEMPORARIES = [b"operand_", b"awaited_", b"sent_", b"returned_", b"current_"]


class Names:
    def __init__(self) -> None:
        self.used: dict[str, bool] = {}

    def add(self, n: str | None) -> None:
        if n is not None:
            self.used[n] = True

    def optional(self, x: Expr | None) -> None:
        if x is not None:
            self.expr(x)

    def exprs(self, xs: list[Expr]) -> None:
        for x in xs:
            self.expr(x)

    def expr(self, x: Expr) -> None:
        match x.e:
            case Name(n):
                self.used[n] = True
            case Constant("str", text):
                self.string(text)
            case ListComp(elt, gs) | SetComp(elt, gs) | GeneratorExp(elt, gs):
                self.expr(elt)
                self.gens(gs)
            case DictComp(k, v, gs):
                self.expr(k)
                self.expr(v)
                self.gens(gs)
            case Lambda(_, body):
                self.expr(body)
            case _:
                self.exprs(children(x))

    def gens(self, gs: list[Comprehension]) -> None:
        for g in gs:
            self.expr(g.iter)
            self.exprs(g.ifs)

    def string(self, text: bytes) -> None:
        """A string may be an annotation, whose names are used. The OCaml parses it; until there is a parser here, its
        names are those among its tokens: only one that looks like a temporary matters."""
        if not any(t in text for t in TEMPORARIES):
            return
        try:
            after_dot = False
            for t in tokenize_expr(text, 0, len(text), 1, 0):
                if t.kind == "NAME" and not after_dot:
                    self.used[t.text.decode("ascii")] = True
                after_dot = t.kind == "DOT"
        except LexError:
            pass

    def bounds(self, ps: list[TypeParam]) -> None:
        for p in ps:
            self.optional(p.bound)

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(s)

    def stmt(self, s: Stmt) -> None:
        match s.s:
            case FunctionDef() as f:
                self.function(f)
            case ClassDef(_, bases, _, body, decorators, type_params):
                self.bounds(type_params)
                self.exprs(bases)
                self.exprs(decorators)
                self.block(body)
            case Delete(ts):
                self.exprs(ts)
            case AnnAssign(t, a, value, _):
                self.expr(t)
                self.expr(a)
                self.optional(value)
            case Try(_, hs):
                for h in hs:
                    self.optional(h.type)
            case _:
                self.exprs(own_exprs(s))
        for b in blocks(s):
            self.block(b)

    def function(self, f: FunctionDef) -> None:
        self.bounds(f.type_params)
        for a in f.args.posonlyargs + f.args.args + f.args.kwonlyargs:
            self.optional(a.annotation)
        self.exprs(f.args.defaults)
        self.optional(f.returns)
        self.exprs(f.decorators)
        self.block(f.body)

    def bound(self, ss: list[Stmt]) -> None:
        """The other names of a function's own statements: an except clause's, a global's, a definition's."""
        for s in ss:
            match s.s:
                case Try(_, hs):
                    for h in hs:
                        self.add(h.name)
                case Nonlocal(ns) | Global(ns):
                    for n in ns:
                        self.add(n)
                case FunctionDef(name) | ClassDef(name):
                    self.add(name)
                case _:
                    pass
            for b in blocks(s):
                self.bound(b)


def function(f: FunctionDef) -> FunctionDef:
    if not block_susp(f.body):
        return f
    names = Names()
    names.function(f)
    for a in f.args.all_args():
        names.add(a.name)
    names.bound(f.body)
    body = Rewriter(names.used).block(f.body)
    return FunctionDef(f.name, f.args, body, f.decorators, f.returns, f.type_params, f.is_async)


def block_susp(ss: list[Stmt]) -> bool:
    """Whether a suspension is anywhere in the statements, nested definitions included: without one the pass changes
    nothing."""
    for s in ss:
        match s.s:
            case FunctionDef(body=body) | ClassDef(body=body):
                if block_susp(body):
                    return True
            case Delete(ts):
                if any(has_susp(t) for t in ts):
                    return True
            case _:
                if any(has_susp(x) for x in own_exprs(s)) or any(block_susp(b) for b in blocks(s)):
                    return True
    return False


def module(ss: list[Stmt]) -> list[Stmt]:
    """The functions and methods of a module (a suspension outside a function is the checker's error, left as it is)."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case FunctionDef() as f:
                out.append(Stmt(function(f), s.loc))
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                out.append(Stmt(ClassDef(name, bases, keywords, module(body), decorators, type_params), s.loc))
            case If(c, body, orelse):
                other = module(orelse)
                out.append(Stmt(If(c, module(body), other), s.loc))
            case _:
                out.append(s)
    return out
