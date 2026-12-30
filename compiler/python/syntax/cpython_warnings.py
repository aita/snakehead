# SPDX-License-Identifier: MIT
"""What CPython 3.14's compiler reports as a SyntaxWarning, which Snakehead always rejects (compiler/ocaml/src/syntax/
cpython_warnings.ml; SPEC.md 7.1): `is` with a literal, an assert of a tuple that is not empty, `return`, `break` and
`continue` leaving a `finally`, a call of a literal, and a literal subscripted, or indexed by a literal of another type,
where it cannot be. Two SyntaxErrors CPython gives once it
has the tree are found here too: a parameter's name given twice, and a bare except clause before another one."""

from __future__ import annotations

from syntax.ast_walk import annotations_of, children, pattern_exprs, present
from syntax.pyast import (
    AnnAssign,
    Arguments,
    Assert,
    Assign,
    AugAssign,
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
    Handler,
    If,
    JoinedStr,
    Lambda,
    List,
    ListComp,
    Loc,
    Match,
    NamedExpr,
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
    While,
    With,
)

CONSTANTS = {
    "int": "int",
    "float": "float",
    "imag": "complex",
    "str": "str",
    "bytes": "bytes",
    "bool": "bool",
    "None": "NoneType",
    "ellipsis": "ellipsis",
}


def warning(loc: Loc, text: str) -> SourceError:
    return SourceError(loc, text + " (a SyntaxWarning in CPython)")


def literal_type(x: Expr) -> str:
    """The type of a literal, by the name CPython prints; "" for an expression that is not one."""
    match x.e:
        case Tuple():
            return "tuple"
        case List() | ListComp():
            return "list"
        case Dict() | DictComp():
            return "dict"
        case Set() | SetComp():
            return "set"
        case GeneratorExp():
            return "generator"
        case Lambda():
            return "function"
        case JoinedStr() | FormattedValue():
            return "str"
        case Constant(kind):
            return CONSTANTS[kind]
        case _:
            return ""


def is_constant(x: Expr) -> bool:
    match x.e:
        case Constant():
            return True
        case _:
            return False


def is_arg(x: Expr) -> bool:
    """False for a constant other than None, True, False and ..., and for a tuple of constants."""
    match x.e:
        case Tuple(xs):
            return not all(is_constant(y) for y in xs)
        case Constant(kind):
            return kind in ("None", "bool", "ellipsis")
        case _:
            return True


def check_compare(loc: Loc, first: Expr, ops: list[str], comparators: list[Expr]) -> None:
    left = first
    for op, right in zip(ops, comparators):
        if op == "Is" or op == "IsNot":
            literal: Expr | None = None
            if not is_arg(left):
                literal = left
            elif not is_arg(right):
                literal = right
            if literal is not None:
                kind = literal_type(literal)
                if op == "Is":
                    raise warning(loc, f'"is" with \'{kind}\' literal. Did you mean "=="?')
                raise warning(loc, f'"is not" with \'{kind}\' literal. Did you mean "!="?')
        left = right


def check_caller(f: Expr) -> None:
    match f.e:
        case Lambda():
            pass
        case _:
            kind = literal_type(f)
            if kind != "":
                raise warning(f.loc, f"'{kind}' object is not callable; perhaps you missed a comma?")


def check_subscripter(v: Expr) -> None:
    match v.e:
        case Constant(kind):
            bad = kind != "str" and kind != "bytes"
        case Set() | SetComp() | GeneratorExp() | Lambda():
            bad = True
        case _:
            bad = False
    if bad:
        raise warning(v.loc, f"'{literal_type(v)}' object is not subscriptable; perhaps you missed a comma?")


def check_index(v: Expr, index: Expr) -> None:
    """An int (a bool is one) or a slice is a good index, and so is what has no literal type."""
    match index.e:
        case Slice():
            return
        case _:
            pass
    kind = literal_type(index)
    if kind == "" or kind == "int" or kind == "bool":
        return
    match v.e:
        case Constant(held):
            bad = held == "str" or held == "bytes"
        case Tuple() | List() | ListComp() | JoinedStr() | FormattedValue():
            bad = True
        case _:
            bad = False
    if bad:
        raise warning(v.loc, f"{literal_type(v)} indices must be integers or slices, not {kind}; perhaps you missed a comma?")


def distinct_parameters(a: Arguments) -> None:
    seen: dict[str, bool] = {}
    for x in a.all_args():
        if x.name in seen:
            raise SourceError(x.loc, f"duplicate argument '{x.name}' in function definition")
        seen[x.name] = True


def expr(x: Expr, store: bool) -> None:
    """`store`: an assignment's or a loop's target, or a del's, where CPython does not check a subscript (its parts are
    read, and checked)."""
    match x.e:
        case Compare(left, ops, comparators):
            check_compare(x.loc, left, ops, comparators)
        case Call(f):
            check_caller(f)
        case Lambda(a):
            distinct_parameters(a)
        case Subscript(v, index) if not store:
            check_subscripter(v)
            check_index(v, index)
        case _:
            pass
    match x.e:
        case Tuple(xs) | List(xs) if store:
            for y in xs:
                expr(y, True)
        case Starred(y) if store:
            expr(y, True)
        case NamedExpr(t, v):
            expr(t, True)
            expr(v, False)
        case ListComp(elt, gs) | SetComp(elt, gs) | GeneratorExp(elt, gs):
            comprehensions(gs)
            expr(elt, False)
        case DictComp(k, v, gs):
            comprehensions(gs)
            expr(k, False)
            expr(v, False)
        case _:
            exprs(children(x))


def exprs(xs: list[Expr]) -> None:
    for x in xs:
        expr(x, False)


def optional(x: Expr | None) -> None:
    if x is not None:
        expr(x, False)


def comprehensions(gs: list[Comprehension]) -> None:
    for g in gs:
        expr(g.iter, False)
        expr(g.target, True)
        exprs(g.ifs)


def bounds(ps: list[TypeParam]) -> None:
    for p in ps:
        optional(p.bound)


def last_bare(hs: list[Handler]) -> None:
    for h in hs[:-1]:
        if h.type is None:
            raise SourceError(h.loc, "default 'except:' must be last")


def block(ss: list[Stmt], final: bool) -> None:
    for s in ss:
        stmt(s, final)


def leaves(s: Stmt, final: bool, what: str) -> None:
    if final:
        raise warning(s.loc, f"'{what}' in a 'finally' block")


def stmt(s: Stmt, final: bool) -> None:
    """`final`: the statement is in a finally clause, and in no function or loop inside that clause."""
    match s.s:
        case FunctionDef(_, args, body, decorators, returns, type_params):
            exprs(decorators)
            distinct_parameters(args)
            exprs(annotations_of(args))
            exprs(args.default_values())
            optional(returns)
            bounds(type_params)
            block(body, False)
        case ClassDef(_, bases, keywords, body, decorators, type_params):
            exprs(decorators)
            exprs(bases)
            for k in keywords:
                expr(k.value, False)
            bounds(type_params)
            block(body, final)
        case Return(value):
            leaves(s, final, "return")
            optional(value)
        case Simple("Break"):
            leaves(s, final, "break")
        case Simple("Continue"):
            leaves(s, final, "continue")
        case Delete(ts):
            for t in ts:
                expr(t, True)
        case Assign(ts, v):
            expr(v, False)
            for t in ts:
                expr(t, True)
        case AugAssign(t, _, v):
            expr(t, True)
            expr(v, False)
        case AnnAssign(t, a, value, _):
            expr(a, False)
            optional(value)
            expr(t, True)
        case For(t, it, body, orelse):
            expr(it, False)
            expr(t, True)
            block(body, False)
            block(orelse, final)
        case While(c, body, orelse):
            expr(c, False)
            block(body, False)
            block(orelse, final)
        case If(c, body, orelse):
            expr(c, False)
            block(body, final)
            block(orelse, final)
        case With(items, body):
            for i in items:
                expr(i.context, False)
                if i.target is not None:
                    expr(i.target, True)
            block(body, final)
        case Raise(exc, cause):
            exprs(present([exc, cause]))
        case Try(body, hs, orelse, last):
            last_bare(hs)
            block(body, final)
            for h in hs:
                optional(h.type)
                block(h.body, final)
            block(orelse, final)
            block(last, True)
        case Assert(x, msg):
            match x.e:
                case Tuple(xs) if len(xs) > 0:
                    raise warning(s.loc, "assertion is always true, perhaps remove parentheses?")
                case _:
                    pass
            expr(x, False)
            optional(msg)
        case ExprStmt(x):
            expr(x, False)
        case Match(x, cases):
            expr(x, False)
            for case in cases:
                exprs(pattern_exprs(case.pattern))
                optional(case.guard)
                block(case.body, final)
        case _:
            pass


def check(body: list[Stmt]) -> None:
    """Every statement of a module's tree, in source order: the first such construct is the error."""
    block(body, False)
