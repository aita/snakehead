# SPDX-License-Identifier: MIT
"""A syntax tree as text, to compare the passes over it with the OCaml's (compiler/ocaml/tests/syntax_passes/passes.ml writes
the same): words between blanks, each statement on a line of its own. A node is its place (four numbers), its name and
its parts; a list its length and its items; what may be missing `-`, or `+` and the thing; a text `h` and its bytes in hex."""

from __future__ import annotations

from syntax.pyast import (
    Alias,
    AnnAssign,
    Arg,
    Arguments,
    Assert,
    Assign,
    Attribute,
    AugAssign,
    Await,
    BinOp,
    BoolOp,
    Call,
    Case,
    ClassDef,
    Compare,
    Comprehension,
    Constant,
    Delete,
    Dict,
    DictComp,
    Expr,
    ExprDesc,
    ExprStmt,
    For,
    FormattedValue,
    FunctionDef,
    GeneratorExp,
    Global,
    Handler,
    If,
    IfExp,
    Import,
    ImportFrom,
    JoinedStr,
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
    MatchSingleton,
    MatchStar,
    MatchValue,
    Name,
    NamedExpr,
    Nonlocal,
    Pattern,
    PatternDesc,
    Raise,
    Return,
    Set,
    SetComp,
    Simple,
    Slice,
    Starred,
    Stmt,
    StmtDesc,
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
)


class Writer:
    def __init__(self) -> None:
        self.out: list[str] = []

    def text(self) -> str:
        return " ".join(self.out)

    def loc(self, l: Loc) -> None:
        self.out.append(f"{l.line} {l.col} {l.end_line} {l.end_col}")

    def optional(self, x: Expr | None) -> None:
        if x is None:
            self.out.append("-")
        else:
            self.out.append("+")
            self.expr(x)

    def name(self, n: str | None) -> None:
        self.out.append("-" if n is None else "+ " + n)

    def names(self, ns: list[str]) -> None:
        self.out.append(str(len(ns)))
        self.out.extend(ns)

    def exprs(self, xs: list[Expr]) -> None:
        self.out.append(str(len(xs)))
        for x in xs:
            self.expr(x)

    def gens(self, gs: list[Comprehension]) -> None:
        self.out.append(str(len(gs)))
        for g in gs:
            self.expr(g.target)
            self.expr(g.iter)
            self.exprs(g.ifs)

    def keywords(self, ks: list[Keyword]) -> None:
        self.out.append(str(len(ks)))
        for k in ks:
            self.loc(k.loc)
            self.name(k.arg)
            self.expr(k.value)

    def constant(self, c: Constant) -> None:
        self.out.append(f"{c.kind} h{c.text.hex()}")

    def arg(self, a: Arg) -> None:
        self.loc(a.loc)
        self.out.append(a.name)
        self.optional(a.annotation)

    def arg_list(self, xs: list[Arg]) -> None:
        self.out.append(str(len(xs)))
        for a in xs:
            self.arg(a)

    def optional_arg(self, a: Arg | None) -> None:
        self.out.append("-" if a is None else "+")
        if a is not None:
            self.arg(a)

    def arguments(self, a: Arguments) -> None:
        self.arg_list(a.posonlyargs)
        self.arg_list(a.args)
        self.optional_arg(a.vararg)
        self.arg_list(a.kwonlyargs)
        self.out.append(str(len(a.kw_defaults)))
        for d in a.kw_defaults:
            self.optional(d)
        self.optional_arg(a.kwarg)
        self.exprs(a.defaults)

    def expr(self, x: Expr) -> None:
        self.loc(x.loc)
        out = self.out
        match x.e:
            case BoolOp(op, values):
                out.append("BoolOp " + op)
                self.exprs(values)
            case NamedExpr(target, value):
                out.append("NamedExpr")
                self.expr(target)
                self.expr(value)
            case BinOp(left, op, right):
                out.append("BinOp " + op)
                self.expr(left)
                self.expr(right)
            case UnaryOp(op, operand):
                out.append("UnaryOp " + op)
                self.expr(operand)
            case Lambda(args, body):
                out.append("Lambda")
                self.arguments(args)
                self.expr(body)
            case IfExp(a, b, c):
                out.append("IfExp")
                self.expr(a)
                self.expr(b)
                self.expr(c)
            case Dict(keys, values):
                out.append(f"Dict {len(keys)}")
                for k in keys:
                    self.optional(k)
                self.exprs(values)
            case Set(elts):
                out.append("Set")
                self.exprs(elts)
            case ListComp(elt, gens):
                out.append("ListComp")
                self.expr(elt)
                self.gens(gens)
            case SetComp(elt, gens):
                out.append("SetComp")
                self.expr(elt)
                self.gens(gens)
            case DictComp(key, value, gens):
                out.append("DictComp")
                self.expr(key)
                self.expr(value)
                self.gens(gens)
            case GeneratorExp(elt, gens):
                out.append("GeneratorExp")
                self.expr(elt)
                self.gens(gens)
            case Yield(v):
                out.append("Yield")
                self.optional(v)
            case YieldFrom(value):
                out.append("YieldFrom")
                self.expr(value)
            case Await(value):
                out.append("Await")
                self.expr(value)
            case Compare(left, ops, comparators):
                out.append("Compare")
                self.expr(left)
                self.names(ops)
                self.exprs(comparators)
            case Call(func, xs, keywords):
                out.append("Call")
                self.expr(func)
                self.exprs(xs)
                self.keywords(keywords)
            case FormattedValue(value, conversion, spec):
                out.append(f"FormattedValue {conversion}")
                self.expr(value)
                self.optional(spec)
            case JoinedStr(values):
                out.append("JoinedStr")
                self.exprs(values)
            case Constant() as constant:
                out.append("Constant")
                self.constant(constant)
            case Attribute(value, attr):
                out.append("Attribute " + attr)
                self.expr(value)
            case Subscript(value, index):
                out.append("Subscript")
                self.expr(value)
                self.expr(index)
            case Starred(value):
                out.append("Starred")
                self.expr(value)
            case Name(n):
                out.append("Name " + n)
            case List(elts):
                out.append("List")
                self.exprs(elts)
            case Tuple(elts):
                out.append("Tuple")
                self.exprs(elts)
            case Slice(lower, upper, step):
                out.append("Slice")
                self.optional(lower)
                self.optional(upper)
                self.optional(step)

    def type_params(self, ps: list[TypeParam]) -> None:
        self.out.append(str(len(ps)))
        for p in ps:
            self.loc(p.loc)
            self.out.append(p.name)
            self.optional(p.bound)

    def aliases(self, xs: list[Alias]) -> None:
        self.out.append(str(len(xs)))
        for a in xs:
            self.loc(a.loc)
            self.out.append(a.name)
            self.name(a.asname)

    def block(self, ss: list[Stmt]) -> None:
        self.out.append(str(len(ss)))
        for s in ss:
            self.stmt(s)

    def stmt(self, s: Stmt) -> None:
        out = self.out
        out.append("\n")
        self.loc(s.loc)
        match s.s:
            case FunctionDef(name, args, body, decorators, returns, type_params, is_async):
                out.append(f"FunctionDef {name} {int(is_async)}")
                self.exprs(decorators)
                self.type_params(type_params)
                self.arguments(args)
                self.optional(returns)
                self.block(body)
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                out.append("ClassDef " + name)
                self.exprs(decorators)
                self.type_params(type_params)
                self.exprs(bases)
                self.keywords(keywords)
                self.block(body)
            case Return(v):
                out.append("Return")
                self.optional(v)
            case Delete(targets):
                out.append("Delete")
                self.exprs(targets)
            case Assign(targets, value):
                out.append("Assign")
                self.exprs(targets)
                self.expr(value)
            case AugAssign(target, op, value):
                out.append("AugAssign " + op)
                self.expr(target)
                self.expr(value)
            case AnnAssign(target, annotation, v, simple):
                out.append(f"AnnAssign {int(simple)}")
                self.expr(target)
                self.expr(annotation)
                self.optional(v)
            case For(target, it, body, orelse):
                out.append("For")
                self.expr(target)
                self.expr(it)
                self.block(body)
                self.block(orelse)
            case While(test, body, orelse):
                out.append("While")
                self.expr(test)
                self.block(body)
                self.block(orelse)
            case If(test, body, orelse):
                out.append("If")
                self.expr(test)
                self.block(body)
                self.block(orelse)
            case With(items, body):
                out.append(f"With {len(items)}")
                for i in items:
                    self.expr(i.context)
                    self.optional(i.target)
                self.block(body)
            case Raise(exc, cause):
                out.append("Raise")
                self.optional(exc)
                self.optional(cause)
            case Try(body, handlers, orelse, final):
                out.append("Try")
                self.block(body)
                out.append(str(len(handlers)))
                for h in handlers:
                    self.loc(h.loc)
                    self.optional(h.type)
                    self.name(h.name)
                    self.block(h.body)
                self.block(orelse)
                self.block(final)
            case Assert(test, msg):
                out.append("Assert")
                self.expr(test)
                self.optional(msg)
            case Import(names):
                out.append("Import")
                self.aliases(names)
            case ImportFrom(module, names, level):
                out.append(f"ImportFrom {level}")
                self.name(module)
                self.aliases(names)
            case Global(ns):
                out.append("Global")
                self.names(ns)
            case Nonlocal(ns):
                out.append("Nonlocal")
                self.names(ns)
            case ExprStmt(value):
                out.append("Expr")
                self.expr(value)
            case Simple(kind):
                out.append(kind)
            case Match(subject, cases):
                out.append("Match")
                self.expr(subject)
                out.append(str(len(cases)))
                for c in cases:
                    self.pattern(c.pattern)
                    self.optional(c.guard)
                    self.block(c.body)

    def patterns(self, ps: list[Pattern]) -> None:
        self.out.append(str(len(ps)))
        for p in ps:
            self.pattern(p)

    def pattern(self, p: Pattern) -> None:
        self.loc(p.loc)
        out = self.out
        match p.p:
            case MatchValue(value):
                out.append("MatchValue")
                self.expr(value)
            case MatchSingleton(c):
                out.append("MatchSingleton")
                self.constant(c)
            case MatchSequence(ps):
                out.append("MatchSequence")
                self.patterns(ps)
            case MatchMapping(keys, ps, rest):
                out.append("MatchMapping")
                self.exprs(keys)
                self.patterns(ps)
                self.name(rest)
            case MatchClass(cls, ps, attrs, kwd):
                out.append("MatchClass")
                self.expr(cls)
                self.patterns(ps)
                self.names(attrs)
                self.patterns(kwd)
            case MatchStar(name):
                out.append("MatchStar")
                self.name(name)
            case MatchAs(q, name):
                out.append("MatchAs -" if q is None else "MatchAs +")
                if q is not None:
                    self.pattern(q)
                self.name(name)
            case MatchOr(ps):
                out.append("MatchOr")
                self.patterns(ps)


class Reader:
    def __init__(self, text: str) -> None:
        self.words = text.split()
        self.i = 0

    def word(self) -> str:
        w = self.words[self.i]
        self.i += 1
        return w

    def number(self) -> int:
        return int(self.word())

    def there(self) -> bool:
        return self.word() == "+"

    def loc(self) -> Loc:
        line = self.number()
        col = self.number()
        end_line = self.number()
        return Loc(line, col, end_line, self.number())

    def optional(self) -> Expr | None:
        return self.expr() if self.there() else None

    def name(self) -> str | None:
        return self.word() if self.there() else None

    def names(self) -> list[str]:
        return [self.word() for _ in range(self.number())]

    def exprs(self) -> list[Expr]:
        return [self.expr() for _ in range(self.number())]

    def gens(self) -> list[Comprehension]:
        out: list[Comprehension] = []
        for _ in range(self.number()):
            target = self.expr()
            it = self.expr()
            out.append(Comprehension(target, it, self.exprs()))
        return out

    def keywords(self) -> list[Keyword]:
        out: list[Keyword] = []
        for _ in range(self.number()):
            loc = self.loc()
            arg = self.name()
            out.append(Keyword(arg, self.expr(), loc))
        return out

    def constant(self) -> Constant:
        kind = self.word()
        return Constant(kind, bytes.fromhex(self.word()[1:]))

    def arg(self) -> Arg:
        loc = self.loc()
        name = self.word()
        return Arg(name, self.optional(), loc)

    def arg_list(self) -> list[Arg]:
        return [self.arg() for _ in range(self.number())]

    def optional_arg(self) -> Arg | None:
        return self.arg() if self.there() else None

    def arguments(self) -> Arguments:
        posonly = self.arg_list()
        args = self.arg_list()
        vararg = self.optional_arg()
        kwonly = self.arg_list()
        kw_defaults = [self.optional() for _ in range(self.number())]
        kwarg = self.optional_arg()
        return Arguments(posonly, args, vararg, kwonly, kw_defaults, kwarg, self.exprs())

    def expr(self) -> Expr:
        loc = self.loc()
        return Expr(self.desc(self.word()), loc)

    def desc(self, tag: str) -> ExprDesc:
        match tag:
            case "BoolOp":
                op = self.word()
                return BoolOp(op, self.exprs())
            case "NamedExpr":
                a = self.expr()
                return NamedExpr(a, self.expr())
            case "BinOp":
                op = self.word()
                a = self.expr()
                return BinOp(a, op, self.expr())
            case "UnaryOp":
                op = self.word()
                return UnaryOp(op, self.expr())
            case "Lambda":
                args = self.arguments()
                return Lambda(args, self.expr())
            case "IfExp":
                a = self.expr()
                b = self.expr()
                return IfExp(a, b, self.expr())
            case "Dict":
                keys = [self.optional() for _ in range(self.number())]
                return Dict(keys, self.exprs())
            case "Set":
                return Set(self.exprs())
            case "ListComp":
                a = self.expr()
                return ListComp(a, self.gens())
            case "SetComp":
                a = self.expr()
                return SetComp(a, self.gens())
            case "DictComp":
                a = self.expr()
                b = self.expr()
                return DictComp(a, b, self.gens())
            case "GeneratorExp":
                a = self.expr()
                return GeneratorExp(a, self.gens())
            case "Yield":
                return Yield(self.optional())
            case "YieldFrom":
                return YieldFrom(self.expr())
            case "Await":
                return Await(self.expr())
            case "Compare":
                a = self.expr()
                ops = self.names()
                return Compare(a, ops, self.exprs())
            case "Call":
                a = self.expr()
                xs = self.exprs()
                return Call(a, xs, self.keywords())
            case "FormattedValue":
                conversion = self.number()
                a = self.expr()
                return FormattedValue(a, conversion, self.optional())
            case "JoinedStr":
                return JoinedStr(self.exprs())
            case "Constant":
                return self.constant()
            case "Attribute":
                attr = self.word()
                return Attribute(self.expr(), attr)
            case "Subscript":
                a = self.expr()
                return Subscript(a, self.expr())
            case "Starred":
                return Starred(self.expr())
            case "Name":
                return Name(self.word())
            case "List":
                return List(self.exprs())
            case "Tuple":
                return Tuple(self.exprs())
            case "Slice":
                lower = self.optional()
                upper = self.optional()
                return Slice(lower, upper, self.optional())
            case _:
                raise ValueError("no expression: " + tag)

    def type_params(self) -> list[TypeParam]:
        out: list[TypeParam] = []
        for _ in range(self.number()):
            loc = self.loc()
            name = self.word()
            out.append(TypeParam(name, self.optional(), loc))
        return out

    def aliases(self) -> list[Alias]:
        out: list[Alias] = []
        for _ in range(self.number()):
            loc = self.loc()
            name = self.word()
            out.append(Alias(name, self.name(), loc))
        return out

    def block(self) -> list[Stmt]:
        return [self.stmt() for _ in range(self.number())]

    def stmt(self) -> Stmt:
        loc = self.loc()
        return Stmt(self.stmt_desc(self.word()), loc)

    def stmt_desc(self, tag: str) -> StmtDesc:
        match tag:
            case "FunctionDef":
                name = self.word()
                is_async = self.number() == 1
                decorators = self.exprs()
                type_params = self.type_params()
                args = self.arguments()
                returns = self.optional()
                return FunctionDef(name, args, self.block(), decorators, returns, type_params, is_async)
            case "ClassDef":
                name = self.word()
                decorators = self.exprs()
                type_params = self.type_params()
                bases = self.exprs()
                keywords = self.keywords()
                return ClassDef(name, bases, keywords, self.block(), decorators, type_params)
            case "Return":
                return Return(self.optional())
            case "Delete":
                return Delete(self.exprs())
            case "Assign":
                targets = self.exprs()
                return Assign(targets, self.expr())
            case "AugAssign":
                op = self.word()
                a = self.expr()
                return AugAssign(a, op, self.expr())
            case "AnnAssign":
                simple = self.number() == 1
                a = self.expr()
                b = self.expr()
                return AnnAssign(a, b, self.optional(), simple)
            case "For":
                a = self.expr()
                b = self.expr()
                body = self.block()
                return For(a, b, body, self.block())
            case "While":
                a = self.expr()
                body = self.block()
                return While(a, body, self.block())
            case "If":
                a = self.expr()
                body = self.block()
                return If(a, body, self.block())
            case "With":
                items: list[WithItem] = []
                for _ in range(self.number()):
                    a = self.expr()
                    items.append(WithItem(a, self.optional()))
                return With(items, self.block())
            case "Raise":
                exc = self.optional()
                return Raise(exc, self.optional())
            case "Try":
                body = self.block()
                handlers: list[Handler] = []
                for _ in range(self.number()):
                    loc = self.loc()
                    kind = self.optional()
                    bound = self.name()
                    handlers.append(Handler(kind, bound, self.block(), loc))
                orelse = self.block()
                return Try(body, handlers, orelse, self.block())
            case "Assert":
                a = self.expr()
                return Assert(a, self.optional())
            case "Import":
                return Import(self.aliases())
            case "ImportFrom":
                level = self.number()
                module = self.name()
                return ImportFrom(module, self.aliases(), level)
            case "Global":
                return Global(self.names())
            case "Nonlocal":
                return Nonlocal(self.names())
            case "Expr":
                return ExprStmt(self.expr())
            case "Pass" | "Break" | "Continue":
                return Simple(tag)
            case "Match":
                a = self.expr()
                cases: list[Case] = []
                for _ in range(self.number()):
                    p = self.pattern()
                    guard = self.optional()
                    cases.append(Case(p, guard, self.block()))
                return Match(a, cases)
            case _:
                raise ValueError("no statement: " + tag)

    def patterns(self) -> list[Pattern]:
        return [self.pattern() for _ in range(self.number())]

    def pattern(self) -> Pattern:
        loc = self.loc()
        return Pattern(self.pattern_desc(self.word()), loc)

    def pattern_desc(self, tag: str) -> PatternDesc:
        match tag:
            case "MatchValue":
                return MatchValue(self.expr())
            case "MatchSingleton":
                return MatchSingleton(self.constant())
            case "MatchSequence":
                return MatchSequence(self.patterns())
            case "MatchMapping":
                keys = self.exprs()
                ps = self.patterns()
                return MatchMapping(keys, ps, self.name())
            case "MatchClass":
                cls = self.expr()
                ps = self.patterns()
                attrs = self.names()
                return MatchClass(cls, ps, attrs, self.patterns())
            case "MatchStar":
                return MatchStar(self.name())
            case "MatchAs":
                q = self.pattern() if self.there() else None
                return MatchAs(q, self.name())
            case "MatchOr":
                return MatchOr(self.patterns())
            case _:
                raise ValueError("no pattern: " + tag)


def write_module(body: list[Stmt]) -> str:
    w = Writer()
    w.block(body)
    return w.text()


def read_module(text: str) -> list[Stmt]:
    return Reader(text).block()
