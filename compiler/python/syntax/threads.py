# SPDX-License-Identifier: MIT
"""A call Thread(target=f, args=(a, b)) (compiler/ocaml/src/syntax/threads.ml; SPEC.md 5.3), rewritten before a module's
imports are resolved into

    Thread(target=_call2(f, a, b), _target_name="f")

stdlib/threading.py's _call2, imported at the top under a hidden name, is generic in the arguments' types, so that they
are checked against f's parameters. _target_name is what CPython takes from the target's __name__ for the thread's
default name. args= must be a tuple written at the call."""

from __future__ import annotations

from dataclasses import dataclass

from syntax.ast_map import map_block, map_blocks
from syntax.ast_walk import blocks
from syntax.ctxmgr import after_doc, import_at, import_one
from syntax.pyast import (
    Attribute,
    Call,
    ClassDef,
    Constant,
    Expr,
    FunctionDef,
    Import,
    ImportFrom,
    Keyword,
    Lambda,
    Loc,
    Name,
    SourceError,
    Starred,
    Stmt,
    Tuple,
    name_expr,
)

HIDDEN = "$thread_call"
MOST_ARGS = 6


@dataclass(eq=False)
class Bound:
    """The local names of Thread, those of the module threading, and what the other names an import renames are called
    where they are defined, the last first."""

    direct: list[str]
    modules: list[str]
    renamed: list[tuple[str, str]]

    def some(self) -> bool:
        return len(self.direct) > 0 or len(self.modules) > 0


def bindings(ss: list[Stmt]) -> Bound:
    """Of the imports in the statements, those of the functions in them left to them."""
    out = Bound([], [], [])
    bind(ss, out)
    out.renamed.reverse()
    return out


def bind(ss: list[Stmt], out: Bound) -> None:
    for s in ss:
        match s.s:
            case ImportFrom("threading", names, 0):
                for a in names:
                    if a.name == "Thread":
                        out.direct.append(a.name if a.asname is None else a.asname)
                    elif a.name == "*":
                        out.direct.append("Thread")
            case ImportFrom(_, names, _):
                for a in names:
                    if a.asname is not None:
                        out.renamed.append((a.asname, a.name))
            case Import(names):
                for a in names:
                    if a.name == "threading":
                        out.modules.append(a.name if a.asname is None else a.asname)
            case _:
                pass
        for b in blocks(s):
            bind(b, out)


def still(x: Expr) -> bool:
    match x.e:
        case Constant() | Name() | Lambda():
            return True
        case _:
            return False


def before(a: Loc, b: Loc) -> bool:
    return a.line < b.line or (a.line == b.line and a.col < b.col)


REFUSED = {
    "daemon": "Thread's daemon= is not supported yet: a program waits for its threads at its end",
    "kwargs": "Thread's kwargs= is not supported: pass the arguments by args=",
    "context": "Thread's context= is not supported",
}


def keyword(kws: list[Keyword], name: str) -> Keyword | None:
    for k in kws:
        if k.arg == name:
            return k
    return None


def given(a: Keyword | None) -> list[Expr]:
    """The arguments of args=."""
    if a is None:
        return []
    match a.value.e:
        case Tuple(xs):
            for x in xs:
                match x.e:
                    case Starred():
                        raise SourceError(x.loc, "Thread's args= takes its arguments one by one")
                    case _:
                        pass
            return xs
        case _:
            raise SourceError(a.value.loc, "Thread's args= is a tuple written at the call: args=(a, b)")


class Rewriter:
    """The calls of one function's body, or of the module, by the names bound there."""

    def __init__(self, names: Bound, used: dict[int, bool]) -> None:
        self.names = names
        self.used = used  # how many arguments the calls written have

    def is_thread(self, f: Expr) -> bool:
        match f.e:
            case Name(n):
                return n in self.names.direct
            case Attribute(Expr(e=Name(m)), "Thread"):
                return m in self.names.modules
            case _:
                return False

    def rewrite(self, x: Expr) -> Expr:
        match x.e:
            case Call(f, args, kws) if self.is_thread(f):
                for k in kws:
                    match k.value.e:
                        case Call(Expr(e=Name(n))) if n.startswith(HIDDEN):
                            return x  # rewritten in its function's turn
                        case _:
                            pass
                return self.thread(x, f, args, kws)
            case _:
                return x

    def thread(self, x: Expr, f: Expr, args: list[Expr], kws: list[Keyword]) -> Expr:
        for k in kws:
            if k.arg is None:
                raise SourceError(k.loc, "Thread's arguments are written at the call")
            if k.arg in REFUSED:
                raise SourceError(k.loc, REFUSED[k.arg])
        if len(args) > 0:
            why = "Thread's arguments are passed by keyword here: Thread(target=f, args=(...))"
            raise SourceError(args[0].loc, why)
        target = keyword(kws, "target")
        a = keyword(kws, "args")
        if target is None:
            if a is not None:
                raise SourceError(a.loc, "Thread's args= without a target=")
            return x
        if a is None:
            match target.value.e:
                case Constant("None"):
                    return x
                case _:
                    pass
        xs = given(a)
        if a is not None:
            check_order(kws, target, a, xs)
        n = len(xs)
        if n > MOST_ARGS:
            why = f"a Thread's target takes at most {MOST_ARGS} arguments here: pass an object"
            raise SourceError(x.loc, why)
        self.used[n] = True
        loc = target.value.loc
        # (_call0 takes a value it drops: a generic function, whose target the checker takes whatever it returns)
        values = xs if n > 0 else [Expr(Constant("bool", b"0"), loc)]
        call = Expr(Call(name_expr(f"{HIDDEN}{n}", loc), [target.value] + values, []), loc)
        out = [Keyword(k.arg, call if k.arg == "target" else k.value, k.loc) for k in kws if k.arg != "args"]
        name = self.target_name(target.value)
        if name != "":
            out.append(Keyword("_target_name", Expr(Constant("str", name.encode("utf-8")), loc), target.loc))
        return Expr(Call(f, args, out), x.loc)

    def target_name(self, x: Expr) -> str:
        match x.e:
            case Name(n):
                for local, defined in self.names.renamed:
                    if local == n:
                        return defined
                return n
            case Attribute(_, n):
                return n
            case Lambda():
                return "<lambda>"
            case _:
                return ""


def check_order(kws: list[Keyword], target: Keyword, a: Keyword, xs: list[Expr]) -> None:
    """The arguments are evaluated with the target: what is written between them would come after them."""
    if before(a.loc, target.loc):
        why = "Thread's target= comes before args= here (they are evaluated in that order)"
        raise SourceError(a.loc, why)
    if all(still(x) for x in xs):
        return
    for k in kws:
        if before(target.loc, k.loc) and before(k.loc, a.loc) and not still(k.value):
            name = "" if k.arg is None else k.arg
            why = f"Thread's args= comes right after target= here, and {name}= after it (they are evaluated in that order)"
            raise SourceError(k.loc, why)


class Functions:
    """Each function's own imports in it, then the module's in all of it (its classes' bodies too)."""

    def __init__(self, renamed: list[tuple[str, str]], used: dict[int, bool]) -> None:
        self.renamed = renamed
        self.used = used

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(s) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case FunctionDef(name, args, body, decorators, returns, type_params, is_async):
                names = bindings(body)
                names.renamed = names.renamed + self.renamed
                inside = Functions(names.renamed, self.used).block(body)
                if names.some():
                    inside = map_block(Rewriter(names, self.used).rewrite, inside)
                return Stmt(FunctionDef(name, args, inside, decorators, returns, type_params, is_async), s.loc)
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                return Stmt(ClassDef(name, bases, keywords, self.block(body), decorators, type_params), s.loc)
            case _:
                return map_blocks(self.block, s)


def module(ss: list[Stmt]) -> list[Stmt]:
    used: dict[int, bool] = {}
    names = bindings(ss)
    body = Functions(names.renamed, used).block(ss)
    if names.some():
        body = map_block(Rewriter(names, used).rewrite, body)
    if len(used) == 0:
        return ss
    at = import_at(body)
    return after_doc([import_one("threading", f"_call{n}", f"{HIDDEN}{n}", at) for n in sorted(used)], body)
