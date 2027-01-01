# SPDX-License-Identifier: MIT
"""In place of the OCaml's Pygram (compiler/ocaml/src/syntax/pygram.ml), which is not translated: the parser that polypact
makes in Python of the same grammar (compiler/python/syntax/pygram.py, here polypact_pygram), with the tokens and the tree
of the modules that are. What the translated lexer and parse.py use of Pygram, by the names the translator gives it.

The generated parser's texts are strs: a string's bytes go through it as the characters of the same codes (latin-1). What
the lexer has made already, an f-string's field, goes through as a name that is its number."""

from __future__ import annotations

from dataclasses import dataclass

from ocaml_rt import Cons, Ref, Some
from syntax import ast as A
from syntax import polypact_pygram as G


@dataclass(slots=True, frozen=True)
class Pos:
    offset: int
    line: int
    col: int


@dataclass(slots=True, frozen=True)
class Loc:
    start: Pos
    end_: Pos


@dataclass(slots=True, frozen=True)
class Syntax_error:
    loc: Loc
    message: bytes
    expected: Cons[bytes] | None
    found: bytes


@dataclass(slots=True, frozen=True)
class Parse_error:
    errors: Cons[Syntax_error] | None


class Parse_error_2(Exception):
    def __init__(self, a0: Parse_error) -> None:
        super().__init__()
        self.a0 = a0


type Value = bytes | A.ConstantType | A.Expr | Cons[A.Expr] | A.Binop | None


@dataclass(slots=True, frozen=True)
class Token:
    kind: int
    value: Value
    loc: Loc
    text: bytes


def make_token(kind: int, v: Value, loc: Loc, text: bytes) -> Token:
    return Token(kind, v, loc, text)


# The numbers of the grammar's tokens, in the order of the spec
tok_eof = 0
tok_error = 1
tok_name = 2
tok_number = 3
tok_string = 4
tok_fstring = 5
tok_newline = 6
tok_indent = 7
tok_dedent = 8
tok_augassign = 9
tok_match = 10
tok_case = 11
tok_type = 12
tok_false = 13
tok_none = 14
tok_true = 15
tok_and = 16
tok_as = 17
tok_assert = 18
tok_async = 19
tok_await = 20
tok_break = 21
tok_class = 22
tok_continue = 23
tok_def = 24
tok_del = 25
tok_elif = 26
tok_else = 27
tok_except = 28
tok_finally = 29
tok_for = 30
tok_from = 31
tok_global = 32
tok_if = 33
tok_import = 34
tok_in = 35
tok_is = 36
tok_lambda = 37
tok_nonlocal = 38
tok_not = 39
tok_or = 40
tok_pass = 41
tok_raise = 42
tok_return = 43
tok_try = 44
tok_while = 45
tok_with = 46
tok_yield = 47
tok_lpar = 48
tok_rpar = 49
tok_lsqb = 50
tok_rsqb = 51
tok_lbrace = 52
tok_rbrace = 53
tok_comma = 54
tok_colon = 55
tok_semi = 56
tok_dot = 57
tok_equal = 58
tok_arrow = 59
tok_ellipsis = 60
tok_at = 61
tok_colonequal = 62
tok_plus = 63
tok_minus = 64
tok_star = 65
tok_slash = 66
tok_dslash = 67
tok_percent = 68
tok_dstar = 69
tok_tilde = 70
tok_amper = 71
tok_vbar = 72
tok_circumflex = 73
tok_lshift = 74
tok_rshift = 75
tok_less = 76
tok_greater = 77
tok_lesseq = 78
tok_greatereq = 79
tok_eqeq = 80
tok_noteq = 81

HELD = "\0"
UNPLACED = G.Loc(G.Pos(0, 0, 0), G.Pos(0, 0, 0))


def generated_place(l: Loc) -> G.Loc:
    return G.Loc(G.Pos(l.start.offset, l.start.line, l.start.col), G.Pos(l.end_.offset, l.end_.line, l.end_.col))


def place(l: G.Loc) -> A.Loc:
    return A.Loc(l.start.line, l.start.col, l.end.line, l.end.col)


def text(s: str) -> bytes:
    return s.encode("latin-1")


def ty_float_repr(f: float) -> bytes:
    """The text of a float as a constant's"""
    return text(repr(f))


def optional_text(s: str | None) -> Some[bytes] | None:
    return None if s is None else Some(text(s))


def texts(xs: list[str]) -> Cons[bytes] | None:
    r: Cons[bytes] | None = None
    for x in reversed(xs):
        r = Cons(text(x), r)
    return r


def generated_constant(c: A.ConstantType, loc: G.Loc) -> G.Constant:
    match c:
        case A.Int(s):
            return G.Int(s.decode("latin-1"), loc)
        case A.Float(f, s):
            return G.Float(f, s.decode("latin-1"), loc)
        case A.Imag(f):
            return G.Imag(f, loc)
        case A.Str(s):
            return G.Str(s.decode("latin-1"), loc)
        case A.Bytes(s):
            return G.Bytes(s.decode("latin-1"), loc)
        case A.Bool(b):
            return G.Bool(b, loc)
        case A.None_():
            return G.None_(loc)
        case A.Ellipsis():
            return G.Ellipsis(loc)


def constant(c: G.Constant) -> A.ConstantType:
    match c:
        case G.Int(s):
            return A.Int(text(s))
        case G.Float(f, s):
            return A.Float(f, text(s))
        case G.Imag(f):
            return A.Imag(f)
        case G.Str(s):
            return A.Str(text(s))
        case G.Bytes(s):
            return A.Bytes(text(s))
        case G.Bool(b):
            return A.Bool(b)
        case G.None_():
            return A.None__
        case _:
            return A.Ellipsis_


# The enumerations have the same names in both
BINOPS = {o.name: o for o in A.Binop}
CMPOPS = {o.name: o for o in A.Cmpop}
UNARYOPS = {o.name: o for o in A.Unaryop}
BOOLOPS = {o.name: o for o in A.Boolop}
GENERATED_BINOPS = {o.name: o for o in G.Binop}


class Parser:
    """One source's: `held` are the expressions that go through the generated parser as names."""

    def __init__(self) -> None:
        self.held: list[A.Expr] = []

    # -- the tokens --

    def given(self, x: A.Expr) -> G.Expr:
        """An expression that a token holds: a text as the text it is, which the grammar joins; another is held."""
        d = x.desc
        if isinstance(d, A.Constant):
            loc = G.Loc(G.Pos(0, x.loc.line, x.loc.col), G.Pos(0, x.loc.end_line, x.loc.end_col))
            return G.Constant_(generated_constant(d.a0, loc), loc)
        self.held.append(x)
        return G.Name(f"{HELD}{len(self.held) - 1}", UNPLACED)

    def token(self, t: Token) -> G.Token:
        loc = generated_place(t.loc)
        v = t.value
        value: G.Value
        if isinstance(v, bytes):
            value = G.V_str(v.decode("latin-1"))
        elif t.kind == tok_fstring:
            parts: list[G.Expr] = []
            items = v if isinstance(v, Cons) else None
            while items is not None:
                parts.append(self.given(items.head))
                items = items.tail
            value = G.V_list_Expr(parts)
        elif t.kind == tok_type:
            # `type X = T` is held as `X: TypeAlias = T`, whose annotation has a place of its own (Ast.type_statement)
            at = A.type_statement
            value = G.V_Expr(G.Name("TypeAlias", G.Loc(G.Pos(0, at.line, at.col), G.Pos(0, at.end_line, at.end_col))))
        elif isinstance(v, A.Expr):
            value = G.V_Expr(self.given(v))
        elif isinstance(v, A.Binop):
            value = G.V_Binop(GENERATED_BINOPS[v.name])
        elif isinstance(v, (A.Int, A.Float, A.Imag, A.Str, A.Bytes, A.Bool, A.None_, A.Ellipsis)):
            value = G.V_Constant(generated_constant(v, loc))
        else:
            value = G.Value()
        return G.Token(t.kind, value, loc, "")

    def tokens(self, ts: Cons[Token] | None) -> list[G.Token]:
        out: list[G.Token] = []
        while isinstance(ts, Cons):
            out.append(self.token(ts.head))
            ts = ts.tail
        return out

    # -- the tree --

    def expr(self, x: G.Expr) -> A.Expr:
        if isinstance(x, G.Name) and x._0.startswith(HELD):
            return self.held[int(x._0[1:])]
        return A.Expr(self.expr_desc(x), place(x.loc))

    def optional(self, x: G.Expr | None) -> Some[A.Expr] | None:
        return None if x is None else Some(self.expr(x))

    def exprs(self, xs: list[G.Expr]) -> Cons[A.Expr] | None:
        r: Cons[A.Expr] | None = None
        for x in reversed(xs):
            r = Cons(self.expr(x), r)
        return r

    def options(self, xs: list[G.Expr | None]) -> Cons[Some[A.Expr] | None] | None:
        r: Cons[Some[A.Expr] | None] | None = None
        for x in reversed(xs):
            r = Cons[Some[A.Expr] | None](self.optional(x), r)
        return r

    def expr_desc(self, x: G.Expr) -> A.Expr_desc:
        match x:
            case G.Name(n):
                return A.Name(text(n))
            case G.Attribute(v, n):
                return A.Attribute(self.expr(v), text(n))
            case G.Call(f, args, kws):
                return A.Call(self.expr(f), self.exprs(args), self.keywords(kws))
            case G.Constant_(k):
                return A.Constant(constant(k))
            case G.Subscript(a, b):
                return A.Subscript(self.expr(a), self.expr(b))
            case G.Tuple(xs):
                return A.Tuple(self.exprs(xs))
            case G.List(xs):
                return A.List(self.exprs(xs))
            case G.BinOp(a, op, b):
                return A.BinOp(self.expr(a), BINOPS[op.name], self.expr(b))
            case G.Compare(a, ops, bs):
                cmpops: Cons[A.Cmpop] | None = None
                for o in reversed(ops):
                    cmpops = Cons(CMPOPS[o.name], cmpops)
                return A.Compare(self.expr(a), cmpops, self.exprs(bs))
            case G.BoolOp(bool_op, xs):
                return A.BoolOp(BOOLOPS[bool_op.name], self.exprs(xs))
            case G.UnaryOp(unary_op, a):
                return A.UnaryOp(UNARYOPS[unary_op.name], self.expr(a))
            case G.JoinedStr(xs):
                return A.JoinedStr(self.exprs(xs))
            case G.Slice(lower, upper, step):
                return A.Slice(self.optional(lower), self.optional(upper), self.optional(step))
            case G.IfExp(a, b, c):
                return A.IfExp(self.expr(a), self.expr(b), self.expr(c))
            case G.Starred(a):
                return A.Starred(self.expr(a))
            case G.Dict(keys, xs):
                return A.Dict(self.options(keys), self.exprs(xs))
            case G.Set(xs):
                return A.Set(self.exprs(xs))
            case G.ListComp(a, gens):
                return A.ListComp(self.expr(a), self.gens(gens))
            case G.SetComp(a, gens):
                return A.SetComp(self.expr(a), self.gens(gens))
            case G.DictComp(a, b, gens):
                return A.DictComp(self.expr(a), self.expr(b), self.gens(gens))
            case G.GeneratorExp(a, gens):
                return A.GeneratorExp(self.expr(a), self.gens(gens))
            case G.Lambda(params, a):
                return A.Lambda(self.arguments(params), self.expr(a))
            case G.NamedExpr(a, b):
                return A.NamedExpr(self.expr(a), self.expr(b))
            case G.Yield(given):
                return A.Yield(self.optional(given))
            case G.YieldFrom(a):
                return A.YieldFrom(self.expr(a))
            case G.Await(a):
                return A.Await(self.expr(a))
            case G.FormattedValue(a, conversion, spec):
                return A.FormattedValue(self.expr(a), conversion, self.optional(spec))
            case _:
                raise ValueError("an expression of no kind")

    def gens(self, gs: list[G.Comprehension]) -> Cons[A.Comprehension] | None:
        r: Cons[A.Comprehension] | None = None
        for g in reversed(gs):
            r = Cons(A.Comprehension(self.expr(g.target), self.expr(g.iter), self.exprs(g.ifs)), r)
        return r

    def keywords(self, ks: list[G.Keyword]) -> Cons[A.Keyword] | None:
        r: Cons[A.Keyword] | None = None
        for k in reversed(ks):
            r = Cons(A.Keyword(optional_text(k.arg), self.expr(k.value), place(k.kloc)), r)
        return r

    def arg(self, a: G.Arg) -> A.Arg:
        return A.Arg(text(a.name), self.optional(a.annotation), place(a.aloc))

    def optional_arg(self, a: G.Arg | None) -> Some[A.Arg] | None:
        return None if a is None else Some(self.arg(a))

    def args(self, xs: list[G.Arg]) -> Cons[A.Arg] | None:
        r: Cons[A.Arg] | None = None
        for x in reversed(xs):
            r = Cons(self.arg(x), r)
        return r

    def arguments(self, a: G.Arguments) -> A.Arguments:
        return A.Arguments(
            self.args(a.posonlyargs),
            self.args(a.args),
            self.optional_arg(a.vararg),
            self.args(a.kwonlyargs),
            self.options(a.kw_defaults),
            self.optional_arg(a.kwarg),
            self.exprs(a.defaults),
        )

    def type_params(self, ps: list[G.TypeParam]) -> Cons[A.Type_param] | None:
        r: Cons[A.Type_param] | None = None
        for p in reversed(ps):
            r = Cons(A.Type_param(text(p.tname), self.optional(p.tbound), place(p.tloc)), r)
        return r

    def aliases(self, xs: list[G.Alias]) -> Cons[A.Alias] | None:
        r: Cons[A.Alias] | None = None
        for x in reversed(xs):
            r = Cons(A.Alias(text(x.aname), optional_text(x.asname), place(x.alias_loc)), r)
        return r

    def patterns(self, ps: list[G.Pattern]) -> Cons[A.Pattern] | None:
        r: Cons[A.Pattern] | None = None
        for p in reversed(ps):
            r = Cons(self.pattern(p), r)
        return r

    def pattern(self, p: G.Pattern) -> A.Pattern:
        return A.Pattern(self.pattern_desc(p), place(p.loc))

    def pattern_desc(self, p: G.Pattern) -> A.Pattern_desc:
        match p:
            case G.MatchValue(e):
                return A.MatchValue(self.expr(e))
            case G.MatchSingleton(c):
                return A.MatchSingleton(constant(c))
            case G.MatchSequence(ps):
                return A.MatchSequence(self.patterns(ps))
            case G.MatchMapping(keys, ps, rest):
                return A.MatchMapping(self.exprs(keys), self.patterns(ps), optional_text(rest))
            case G.MatchClass(e, ps, names, named):
                return A.MatchClass(self.expr(e), self.patterns(ps), texts(names), self.patterns(named))
            case G.MatchStar(n):
                return A.MatchStar(optional_text(n))
            case G.MatchAs(inner, n):
                return A.MatchAs(None if inner is None else Some(self.pattern(inner)), optional_text(n))
            case G.MatchOr(ps):
                return A.MatchOr(self.patterns(ps))
            case _:
                raise ValueError("a pattern of no kind")

    def stmts(self, xs: list[G.Stmt]) -> Cons[A.Stmt] | None:
        r: Cons[A.Stmt] | None = None
        for x in reversed(xs):
            r = Cons(A.Stmt(self.stmt_desc(x), place(x.loc)), r)
        return r

    def items(self, xs: list[G.Withitem]) -> Cons[A.Withitem] | None:
        r: Cons[A.Withitem] | None = None
        for x in reversed(xs):
            r = Cons(A.Withitem(self.expr(x.context_expr), self.optional(x.optional_vars)), r)
        return r

    def handlers(self, hs: list[G.Handler]) -> Cons[A.Handler] | None:
        r: Cons[A.Handler] | None = None
        for h in reversed(hs):
            r = Cons(A.Handler(self.optional(h.htype), optional_text(h.hname), self.stmts(h.hbody), place(h.hloc)), r)
        return r

    def cases(self, cs: list[G.Case]) -> Cons[A.Match_case] | None:
        r: Cons[A.Match_case] | None = None
        for c in reversed(cs):
            r = Cons(A.Match_case(self.pattern(c.pattern), self.optional(c.guard), self.stmts(c.mbody)), r)
        return r

    def stmt_desc(self, x: G.Stmt) -> A.Stmt_desc:
        match x:
            case G.Expr_(e):
                return A.Expr_2(self.expr(e))
            case G.Assign(targets, e):
                return A.Assign(self.exprs(targets), self.expr(e))
            case G.If(e, body, orelse):
                return A.If(self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.Return(v):
                return A.Return(self.optional(v))
            case G.FunctionDef(f):
                return A.FunctionDef(
                    A.Funcdef(
                        text(f.fname),
                        self.arguments(f.fargs),
                        self.stmts(f.body),
                        self.exprs(f.decorators),
                        self.optional(f.returns),
                        self.type_params(f.type_params),
                        f.is_async,
                    )
                )
            case G.ClassDef(k):
                return A.ClassDef(
                    A.Classdef(
                        text(k.cname),
                        self.exprs(k.bases),
                        self.keywords(k.keywords),
                        self.stmts(k.cbody),
                        self.exprs(k.cdecorators),
                        self.type_params(k.ctype_params),
                    )
                )
            case G.AnnAssign(target, hint, v, simple):
                return A.AnnAssign(self.expr(target), self.expr(hint), self.optional(v), simple)
            case G.AugAssign(target, op, e):
                return A.AugAssign(self.expr(target), BINOPS[op.name], self.expr(e))
            case G.For(target, e, body, orelse):
                return A.For(self.expr(target), self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.While(e, body, orelse):
                return A.While(self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.With(items, body):
                return A.With(self.items(items), self.stmts(body))
            case G.Raise(v, cause):
                return A.Raise(self.optional(v), self.optional(cause))
            case G.Try(body, handlers, orelse, final):
                return A.Try(self.stmts(body), self.handlers(handlers), self.stmts(orelse), self.stmts(final))
            case G.Assert(e, v):
                return A.Assert(self.expr(e), self.optional(v))
            case G.Import(names):
                return A.Import(self.aliases(names))
            case G.ImportFrom(module, names, level):
                return A.ImportFrom(optional_text(module), self.aliases(names), level)
            case G.Global(ns):
                return A.Global(texts(ns))
            case G.Nonlocal(ns):
                return A.Nonlocal(texts(ns))
            case G.Delete(targets):
                return A.Delete(self.exprs(targets))
            case G.Pass():
                return A.Pass_
            case G.Break():
                return A.Break_
            case G.Continue():
                return A.Continue_
            case G.Match(e, cases):
                return A.Match(self.expr(e), self.cases(cases))
            case _:
                raise ValueError("a statement of no kind")


def refused(e: G.SyntaxErrorInfo) -> Parse_error_2:
    at = Loc(Pos(e.loc.start.offset, e.loc.start.line, e.loc.start.col), Pos(e.loc.end.offset, e.loc.end.line, e.loc.end.col))
    return Parse_error_2(Parse_error(Cons(Syntax_error(at, e.message.encode(), None, e.found.encode()), None)))


# [reports] and more errors than the first are not asked for by parse.py
def parse_file_input_tokens(
    max_errors: Some[int] | None,
    max_depth: Some[int] | None,
    reports: Some[Ref[Cons[Syntax_error] | None]] | None,
    tokens: Cons[Token] | None,
) -> Cons[A.Stmt] | None:
    p = Parser()
    try:
        return p.stmts(G.file_input_of(p.tokens(tokens), 1000 if max_depth is None else max_depth.v))
    except G.ParseError as e:
        raise refused(e.error) from None


def parse_expr_input_tokens(
    max_errors: Some[int] | None,
    max_depth: Some[int] | None,
    reports: Some[Ref[Cons[Syntax_error] | None]] | None,
    tokens: Cons[Token] | None,
) -> A.Expr:
    p = Parser()
    try:
        return p.expr(G.expr_input_of(p.tokens(tokens), 1000 if max_depth is None else max_depth.v))
    except G.ParseError as e:
        raise refused(e.error) from None
