# SPDX-License-Identifier: MIT
"""From a source to its syntax tree (compiler/ocaml/src/syntax/parse.ml): the lexer's tokens through the parser that
polypact makes from the grammar (pygram.py, of compiler/polypact/python.polypact), and its tree as pyast's.

The generated parser's texts are strs: a string's bytes go through it as the characters of the same codes (latin-1). What
the lexer has made already, an f-string's field, goes through as a name that is its number."""

from __future__ import annotations

from syntax import pyast as A
from syntax import pygram as G
from syntax.lexer import FieldPart, LexError, Literal, Part, Token, tokenize_expr, tokenize_with_trivia
from syntax.pyast import SourceError

# The numbers of the grammar's tokens, by the names the lexer gives them: in the order of the spec
KINDS = {
    name: i
    for i, name in enumerate(
        (
            "EOF ERROR NAME NUMBER STRING FSTRING NEWLINE INDENT DEDENT AUGASSIGN MATCH CASE TYPE FALSE NONE TRUE AND AS ASSERT "
            "ASYNC AWAIT BREAK CLASS CONTINUE DEF DEL ELIF ELSE EXCEPT FINALLY FOR FROM GLOBAL IF IMPORT IN IS LAMBDA NONLOCAL "
            "NOT OR PASS RAISE RETURN TRY WHILE WITH YIELD LPAR RPAR LSQB RSQB LBRACE RBRACE COMMA COLON SEMI DOT EQUAL ARROW "
            "ELLIPSIS AT COLONEQUAL PLUS MINUS STAR SLASH DSLASH PERCENT DSTAR TILDE AMPER VBAR CIRCUMFLEX LSHIFT RSHIFT LESS "
            "GREATER LESSEQ GREATEREQ EQEQ NOTEQ"
        ).split()
    )
}

# How deep a tree may be: as the OCaml's, what the stack holds
DEPTH = 100_000

# `type X = T` is held as `X: TypeAlias = T`, whose annotation has this place; the grammar gives it this name
TYPE_STATEMENT = A.Loc(-1, 0, 0, 0)
TYPE_STATEMENT_NAME = "type statement"

HELD = "\0"

UNPLACED = G.Loc(G.Pos(0, 0, 0), G.Pos(0, 0, 0))


def place(l: G.Loc) -> A.Loc:
    return A.Loc(l.start.line, l.start.col, l.end.line, l.end.col)


def text_constant(kind: str, text: bytes, loc: G.Loc) -> G.Constant:
    chars = text.decode("latin-1")
    match kind:
        case "int":
            return G.Int(chars, loc)
        case "float":
            return G.Float(float(chars), chars, loc)
        case "imag":
            return G.Imag(float(chars), loc)
        case "str":
            return G.Str(chars, loc)
        case _:
            return G.Bytes(chars, loc)


class Parser:
    """One source's: `held` are the expressions that go through the generated parser as names."""

    def __init__(self) -> None:
        self.held: list[A.Expr] = []

    # -- the tokens --

    def hold(self, x: A.Expr) -> G.Expr:
        self.held.append(x)
        return G.Name(f"{HELD}{len(self.held) - 1}", UNPLACED)

    def part(self, p: Part) -> G.Expr:
        match p:
            case Literal(text):
                return G.Constant_(text_constant("str", text, UNPLACED), UNPLACED)
            case FieldPart():
                return self.hold(self.formatted(p))

    def formatted(self, f: FieldPart) -> A.Expr:
        value = f.value
        if value is None:
            raise ValueError("a field that was not parsed")
        spec: A.Expr | None = None
        if f.spec is not None:
            spec = A.Expr(A.JoinedStr([self.spec_part(p) for p in f.spec]), A.NO_LOC)
        return A.Expr(A.FormattedValue(value, f.conversion, spec), A.NO_LOC)

    def spec_part(self, p: Part) -> A.Expr:
        match p:
            case Literal(text):
                return A.Expr(A.Constant("str", text), A.NO_LOC)
            case FieldPart():
                return self.formatted(p)

    def token(self, t: Token) -> G.Token:
        loc = G.Loc(G.Pos(0, t.line, t.col), G.Pos(0, t.end_line, t.end_col))
        value: G.Value
        match t.kind:
            case "NAME":
                value = G.V_str(t.text.decode("ascii"))
            case "NUMBER":
                value = G.V_Constant(text_constant(t.what, t.text, loc))
            case "STRING":
                value = G.V_Expr(G.Constant_(text_constant(t.what, t.text, UNPLACED), UNPLACED))
            case "FSTRING":
                value = G.V_list_Expr([self.part(p) for p in t.parts])
            case "AUGASSIGN":
                value = G.V_Binop(G.Binop(t.what))
            case _:
                value = G.Value()
        return G.Token(KINDS[t.kind], value, loc, "")

    # -- the tree --

    def optional(self, x: G.Expr | None) -> A.Expr | None:
        return None if x is None else self.expr(x)

    def exprs(self, xs: list[G.Expr]) -> list[A.Expr]:
        return [self.expr(x) for x in xs]

    def options(self, xs: list[G.Expr | None]) -> list[A.Expr | None]:
        return [self.optional(x) for x in xs]

    def expr(self, x: G.Expr) -> A.Expr:
        if isinstance(x, G.Name):
            if x._0.startswith(HELD):
                return self.held[int(x._0[1:])]
            if x._0 == TYPE_STATEMENT_NAME:
                return A.Expr(A.Name("TypeAlias"), TYPE_STATEMENT)
        return A.Expr(self.expr_desc(x), place(x.loc))

    def expr_desc(self, x: G.Expr) -> A.ExprDesc:
        match x:
            case G.Name(n):
                return A.Name(n)
            case G.Attribute(v, n):
                return A.Attribute(self.expr(v), n)
            case G.Call(f, args, kws):
                return A.Call(self.expr(f), self.exprs(args), self.keywords(kws))
            case G.Constant_(k):
                return self.constant(k)
            case G.Subscript(a, b):
                return A.Subscript(self.expr(a), self.expr(b))
            case G.Tuple(xs):
                return A.Tuple(self.exprs(xs))
            case G.List(xs):
                return A.List(self.exprs(xs))
            case G.BinOp(a, op, b):
                return A.BinOp(self.expr(a), op.value, self.expr(b))
            case G.Compare(a, ops, bs):
                return A.Compare(self.expr(a), [o.value for o in ops], self.exprs(bs))
            case G.BoolOp(bool_op, xs):
                return A.BoolOp(bool_op.value, self.exprs(xs))
            case G.UnaryOp(unary_op, a):
                return A.UnaryOp(unary_op.value, self.expr(a))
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

    def constant(self, c: G.Constant) -> A.Constant:
        match c:
            case G.Int(s):
                return A.Constant("int", s.encode("latin-1"))
            case G.Float(_, s):
                return A.Constant("float", s.encode("latin-1"))
            case G.Imag(f):
                return A.Constant("imag", f"{f:.17e}".encode("ascii"))
            case G.Str(s):
                return A.Constant("str", s.encode("latin-1"))
            case G.Bytes(s):
                return A.Constant("bytes", s.encode("latin-1"))
            case G.Bool(b):
                return A.Constant("bool", b"1" if b else b"0")
            case G.None_():
                return A.Constant("None", b"")
            case _:
                return A.Constant("ellipsis", b"")

    def gens(self, gs: list[G.Comprehension]) -> list[A.Comprehension]:
        return [A.Comprehension(self.expr(g.target), self.expr(g.iter), self.exprs(g.ifs)) for g in gs]

    def keywords(self, ks: list[G.Keyword]) -> list[A.Keyword]:
        return [A.Keyword(k.arg, self.expr(k.value), place(k.kloc)) for k in ks]

    def arg(self, a: G.Arg) -> A.Arg:
        return A.Arg(a.name, self.optional(a.annotation), place(a.aloc))

    def arguments(self, a: G.Arguments) -> A.Arguments:
        return A.Arguments(
            [self.arg(x) for x in a.posonlyargs],
            [self.arg(x) for x in a.args],
            None if a.vararg is None else self.arg(a.vararg),
            [self.arg(x) for x in a.kwonlyargs],
            self.options(a.kw_defaults),
            None if a.kwarg is None else self.arg(a.kwarg),
            self.exprs(a.defaults),
        )

    def type_params(self, ps: list[G.TypeParam]) -> list[A.TypeParam]:
        return [A.TypeParam(p.tname, self.optional(p.tbound), place(p.tloc)) for p in ps]

    def aliases(self, xs: list[G.Alias]) -> list[A.Alias]:
        return [A.Alias(x.aname, x.asname, place(x.alias_loc)) for x in xs]

    def patterns(self, ps: list[G.Pattern]) -> list[A.Pattern]:
        return [self.pattern(p) for p in ps]

    def pattern(self, p: G.Pattern) -> A.Pattern:
        return A.Pattern(self.pattern_desc(p), place(p.loc))

    def pattern_desc(self, p: G.Pattern) -> A.PatternDesc:
        match p:
            case G.MatchValue(e):
                return A.MatchValue(self.expr(e))
            case G.MatchSingleton(c):
                return A.MatchSingleton(self.constant(c))
            case G.MatchSequence(ps):
                return A.MatchSequence(self.patterns(ps))
            case G.MatchMapping(keys, ps, rest):
                return A.MatchMapping(self.exprs(keys), self.patterns(ps), rest)
            case G.MatchClass(e, ps, names, named):
                return A.MatchClass(self.expr(e), self.patterns(ps), names, self.patterns(named))
            case G.MatchStar(n):
                return A.MatchStar(n)
            case G.MatchAs(inner, n):
                return A.MatchAs(None if inner is None else self.pattern(inner), n)
            case G.MatchOr(ps):
                return A.MatchOr(self.patterns(ps))
            case _:
                raise ValueError("a pattern of no kind")

    def stmts(self, xs: list[G.Stmt]) -> list[A.Stmt]:
        return [A.Stmt(self.stmt_desc(x), place(x.loc)) for x in xs]

    def stmt_desc(self, x: G.Stmt) -> A.StmtDesc:
        match x:
            case G.Expr_(e):
                return A.ExprStmt(self.expr(e))
            case G.Assign(targets, e):
                return A.Assign(self.exprs(targets), self.expr(e))
            case G.If(e, body, orelse):
                return A.If(self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.Return(v):
                return A.Return(self.optional(v))
            case G.FunctionDef(f):
                return A.FunctionDef(
                    f.fname,
                    self.arguments(f.fargs),
                    self.stmts(f.body),
                    self.exprs(f.decorators),
                    self.optional(f.returns),
                    self.type_params(f.type_params),
                    f.is_async,
                )
            case G.ClassDef(k):
                return A.ClassDef(
                    k.cname,
                    self.exprs(k.bases),
                    self.keywords(k.keywords),
                    self.stmts(k.cbody),
                    self.exprs(k.cdecorators),
                    self.type_params(k.ctype_params),
                )
            case G.AnnAssign(target, hint, v, simple):
                return A.AnnAssign(self.expr(target), self.expr(hint), self.optional(v), simple)
            case G.AugAssign(target, op, e):
                return A.AugAssign(self.expr(target), op.value, self.expr(e))
            case G.For(target, e, body, orelse):
                return A.For(self.expr(target), self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.While(e, body, orelse):
                return A.While(self.expr(e), self.stmts(body), self.stmts(orelse))
            case G.With(items, body):
                return A.With(
                    [A.WithItem(self.expr(i.context_expr), self.optional(i.optional_vars)) for i in items], self.stmts(body)
                )
            case G.Raise(v, cause):
                return A.Raise(self.optional(v), self.optional(cause))
            case G.Try(body, handlers, orelse, final):
                return A.Try(
                    self.stmts(body),
                    [A.Handler(self.optional(h.htype), h.hname, self.stmts(h.hbody), place(h.hloc)) for h in handlers],
                    self.stmts(orelse),
                    self.stmts(final),
                )
            case G.Assert(e, v):
                return A.Assert(self.expr(e), self.optional(v))
            case G.Import(names):
                return A.Import(self.aliases(names))
            case G.ImportFrom(module, names, level):
                return A.ImportFrom(module, self.aliases(names), level)
            case G.Global(ns):
                return A.Global(ns)
            case G.Nonlocal(ns):
                return A.Nonlocal(ns)
            case G.Delete(targets):
                return A.Delete(self.exprs(targets))
            case G.Pass():
                return A.Simple("Pass")
            case G.Break():
                return A.Simple("Break")
            case G.Continue():
                return A.Simple("Continue")
            case G.Match(e, cases):
                return A.Match(
                    self.expr(e), [A.Case(self.pattern(c.pattern), self.optional(c.guard), self.stmts(c.mbody)) for c in cases]
                )
            case _:
                raise ValueError("a statement of no kind")

    # -- the parse --

    def field(self, toks: list[Token]) -> A.Expr:
        """The tokens of an expression alone: an f-string's field, a string annotation."""
        try:
            return self.expr(G.parse_expr_input_tokens([self.token(t) for t in toks], DEPTH))
        except G.ParseError as e:
            raise refused(e.error) from None

    def module(self, toks: list[Token]) -> list[A.Stmt]:
        try:
            return self.stmts(G.parse_file_input_tokens([self.token(t) for t in toks], DEPTH))
        except G.ParseError as e:
            raise refused(e.error) from None


def refused(e: G.SyntaxErrorInfo) -> SourceError:
    """The parser's error in our words: an action's own, or of the token it cannot take."""
    match e.found:
        case "":
            text = e.message
        case "INDENT":
            text = "unexpected indent"
        case "end of input":
            text = "unexpected end of file"
        case _:
            text = "invalid syntax (or syntax outside the subset)"
    return SourceError(place(e.loc), text)


def misread(e: LexError) -> SourceError:
    return SourceError(A.Loc(e.line, e.col, e.end_line, e.end_col), e.text)


def parse_module(src: bytes) -> list[A.Stmt]:
    """The statements of a module."""
    parser = Parser()
    try:
        toks, _ = tokenize_with_trivia(src, parser.field)
    except LexError as e:
        raise misread(e) from None
    return parser.module(toks)


def quoted(text: bytes) -> str:
    """A text in quotes, as OCaml's %S writes it."""
    out = ['"']
    for c in text:
        if c in b'"\\':
            out.append("\\" + chr(c))
        elif c == 10:
            out.append("\\n")
        elif c == 9:
            out.append("\\t")
        elif c == 13:
            out.append("\\r")
        elif c == 8:
            out.append("\\b")
        elif 32 <= c < 127:
            out.append(chr(c))
        else:
            out.append(f"\\{c:03d}")
    out.append('"')
    return "".join(out)


def parse_annotation(text: bytes, loc: A.Loc) -> A.Expr:
    """A string that is an annotation, as the expression it holds; its error is one of the string's place."""
    try:
        return parse_expr(text, 0, len(text), 1, 0)
    except SourceError as e:
        raise SourceError(loc, f"invalid annotation {quoted(text)}: {e.text}") from None


def parse_expr(src: bytes, start: int, stop: int, line: int, bol: int) -> A.Expr:
    """src[start:stop] as an expression (a string annotation); line and bol locate start."""
    parser = Parser()
    try:
        toks = tokenize_expr(src, start, stop, line, bol, parser.field)
    except LexError as e:
        raise misread(e) from None
    return parser.field(toks)
