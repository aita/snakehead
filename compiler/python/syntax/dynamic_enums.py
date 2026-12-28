# SPDX-License-Identifier: MIT
"""class S(str, Enum), class N(int, Enum) and class P(enum.Flag) of dynamic code (flags_by_name in
compiler/ocaml/src/semantic/dynamic.ml)."""

from __future__ import annotations

from syntax.ctxmgr import after_future, import_at, import_one
from syntax.dynamic_forms import binds_top, hidden_builtin, shown
from syntax.pyast import (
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
    FunctionDef,
    Import,
    ImportFrom,
    Lambda,
    Loc,
    Name,
    Return,
    SourceError,
    Stmt,
    Tuple,
    UnaryOp,
    name_expr,
)

MADE_FUNCTION = "_snk_function_"  # the function that a decorated method's decorator is given (dynamic_methods.py)
FLAGS = ["Flag", "IntFlag"]


def is_made(x: Expr) -> bool:
    """Whether a class attribute's value is a decorated method's (dynamic_methods.py)."""
    match x.e:
        case Call(Expr(e=Name(n)), [], []):
            return n.startswith(MADE_FUNCTION)
        case Call(_, [y], []):
            return is_made(y)
        case _:
            return False


def is_function(x: Expr) -> bool:
    """The same, or a lambda, also under such a call."""
    match x.e:
        case Call(Expr(e=Name(n)), [], []):
            return n.startswith(MADE_FUNCTION)
        case Call(_, [y], []):
            return is_function(y)
        case Lambda():
            return True
        case _:
            return False


def is_auto(x: Expr) -> bool:
    match x.e:
        case Call(Expr(e=Name("auto") | Attribute(_, "auto")), [], []):
            return True
        case _:
            return False


def small_int(text: bytes) -> int | None:
    n = int(text.decode("ascii"), 0)
    return n if n < 1 << 62 else None


def int_expr(n: int, at: Loc) -> Expr:
    return Expr(Constant("int", str(n).encode("ascii")), at)


class MixedValues:
    """The values of the members of class S(str, Enum) and class N(int, Enum): what str() and int() make of those written."""

    def __init__(self, kind: str) -> None:
        self.kind = kind
        self.last: int | None = 0  # the greatest so far, None where one is no int written out

    def number(self, x: Expr) -> int | None:
        match x.e:
            case Constant("int", text):
                return small_int(text)
            case UnaryOp("USub", Expr(e=Constant("int", text))):
                n = small_int(text)
                return None if n is None else -n
            case Constant("bool", text):
                return 1 if text == b"1" else 0
            case _:
                last = self.last
                return last + 1 if last is not None and is_auto(x) else None

    def note(self, n: int | None) -> None:
        last = self.last
        if last is None or n is None:
            self.last = None
        else:
            self.last = n if last == 0 else max(last, n)

    def value(self, x: Expr) -> Expr:
        n = self.number(x)
        if n is None and is_auto(x):
            what = "auto() after a member whose value is no int written out is not supported in a class with"
            raise SourceError(x.loc, f"{what} {self.kind} and Enum")
        self.note(n)
        of_text = self.kind == "str"
        match x.e:
            case Tuple():
                raise SourceError(x.loc, f"a tuple as a member of a class with {self.kind} and Enum is not supported yet")
            case Constant("bool", text):
                if of_text:
                    return Expr(Constant("str", b"True" if text == b"1" else b"False"), x.loc)
                return int_expr(1 if text == b"1" else 0, x.loc)
            case _ if n is not None:
                return Expr(Constant("str", str(n).encode("ascii")), x.loc) if of_text else x
            case Constant("str", text):
                if of_text:
                    return x
                if 0 < len(text) < 18 and all(48 <= c <= 57 for c in text):
                    return int_expr(int(text.decode("ascii")), x.loc)
            case _:
                pass
        return Expr(Call(name_expr(hidden_builtin(self.kind), x.loc), [x], []), x.loc)

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case Assign([Expr(e=Name(n)) as t], v) if not n.startswith("_") and not is_function(v):
                return Stmt(Assign([t], self.value(v)), s.loc)
            case AnnAssign(Expr(e=Name(n)) as t, a, given, simple) if not n.startswith("_") and given is not None:
                if is_function(given):
                    return s
                return Stmt(AnnAssign(t, a, self.value(given), simple), s.loc)
            case _:
                return s


class FlagsByName:
    """class P(enum.Flag): below the Flag that `from enum import Flag` gives; class S(str, Enum), class N(int, Enum): StrEnum's and
    IntEnum's, whose text is Enum's."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.enums: list[str] = []
        self.modules: list[str] = []
        self.used: list[str] = []
        self.plain = [t for t in ["str", "int"] if not any(binds_top(s) == t for s in ss)]
        for s in ss:
            match s.s:
                case ImportFrom("enum", names, 0):
                    self.enums.extend([shown(a) for a in names if a.name == "Enum"])
                case Import(names):
                    self.modules.extend([shown(a) for a in names if a.name == "enum"])
                case _:
                    pass

    def use(self, k: str) -> None:
        if k not in self.used:
            self.used.append(k)

    def base(self, b: Expr) -> Expr:
        match b.e:
            case Attribute(Expr(e=Name(m)), k) if k in FLAGS and m in self.modules:
                self.use(k)
                return name_expr(k, b.loc)
            case _:
                return b

    def is_enum(self, b: Expr) -> bool:
        match b.e:
            case Name(n):
                return n in self.enums
            case Attribute(Expr(e=Name(m)), "Enum"):
                return m in self.modules
            case _:
                return False

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case ClassDef(name, bases, keywords, body, decorators, type_params):
                match bases:
                    case [Expr(e=Name(t)) as first, e] if t in self.plain and self.is_enum(e):
                        k = "StrEnum" if t == "str" else "IntEnum"
                        self.use(k)
                        values = MixedValues(t)
                        inside = [values.stmt(b) for b in body] + self.texts(name, body, s.loc)
                        base = name_expr("_snk_" + k, first.loc)
                        return Stmt(ClassDef(name, [base], keywords, inside, decorators, type_params), s.loc)
                    case _:
                        pass
                given = [self.base(b) for b in bases]
                return Stmt(ClassDef(name, given, keywords, body, decorators, type_params), s.loc)
            case _:
                return s

    def texts(self, name: str, body: list[Stmt], at: Loc) -> list[Stmt]:
        """The __str__ and the __format__ that Enum has, where the class has none."""
        has = [binds_top(b) for b in body]
        out: list[Stmt] = []

        def method(fname: str, params: list[str], value: Expr) -> None:
            args = Arguments([], [Arg(p, None, at) for p in params], None, [], [], None, [])
            out.append(Stmt(FunctionDef(fname, args, [Stmt(Return(value), at)], [], None, [], False), at))

        me = name_expr("self", at)
        if "__str__" not in has:
            own = name.rpartition(".")[2] + "."
            before = Expr(Constant("str", own.encode("utf-8")), at)
            method("__str__", ["self"], Expr(BinOp(before, "Add", Expr(Attribute(me, "_name_"), at)), at))
        if "__format__" not in has:
            text = Expr(Call(name_expr(hidden_builtin("str"), at), [me], []), at)
            call = Call(name_expr(hidden_builtin("format"), at), [text, name_expr("spec", at)], [])
            method("__format__", ["self", "spec"], Expr(call, at))
        return out

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        if len(self.enums) == 0 and len(self.modules) == 0:
            return ss
        out = [self.stmt(s) for s in ss]
        for k in reversed(self.used):
            asname = None if k in FLAGS else "_snk_" + k
            out = after_future([import_one("enum", k, asname, import_at(out))], out)
        return out
