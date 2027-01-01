# SPDX-License-Identifier: MIT
"""class S(str, Enum), class N(int, Enum) and class P(enum.Flag) of dynamic code (flags_by_name in
compiler/ocaml/src/semantic/dynamic.ml)."""

from __future__ import annotations

from syntax.ast_map import map_block
from syntax.ast_names import Names
from syntax.ctxmgr import after_future, import_at, import_one
from syntax.dynamic_forms import binds_top, hidden_builtin, shown
from syntax.pyast import (
    Arg,
    Arguments,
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
    Stmt,
    name_expr,
)

MADE_FUNCTION = "_snk_function_"  # the function that a decorated method's decorator is given (dynamic_methods.py)
# what stdlib/_flags.py has
OF_FLAGS = (
    "Flag IntFlag FlagBoundary STRICT CONFORM EJECT KEEP EnumCheck CONTINUOUS NAMED_FLAGS UNIQUE verify show_flag_values"
).split(" ")


def is_made(x: Expr) -> bool:
    """Whether a class attribute's value is a decorated method's (dynamic_methods.py)."""
    match x.e:
        case Call(Expr(e=Name(n)), [], []):
            return n.startswith(MADE_FUNCTION)
        case Call(_, [y], []):
            return is_made(y)
        case _:
            return False


def small_int(text: bytes) -> int | None:
    n = int(text.decode("ascii"), 0)
    return n if n < 1 << 62 else None


def is_method(x: Expr, functions: Names, marks: list[Expr]) -> bool:
    """Whether a name of an Enum's body is a method by its value: a lambda, a function of the module, a decorated method's, but one
    under a mark (member(), nonmember())."""
    match x.e:
        case Lambda():
            return True
        case Name(n):
            return n in functions
        case Call(Expr(e=Name("property" | "staticmethod" | "classmethod")), _, _):
            return True
        case Call(Expr(e=Name() | Attribute() | Call()) as f, _, []):
            return is_made(x) and not any(f is m for m in marks)
        case _:
            return False


class FlagsByName:
    """enum.Flag and what else is stdlib/_flags.py's: the name that `from enum import Flag` gives; class S(str, Enum), class N(int, Enum):
    StrEnum's and IntEnum's, whose text is Enum's."""

    def __init__(self, ss: list[Stmt]) -> None:
        self.enums: list[str] = []
        self.modules: list[str] = []
        self.used: list[str] = []
        self.mixed: dict[str, str] = {}  # the classes of the latter, each with its type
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
            case Attribute(Expr(e=Name(m)), k) if k in ["Flag", "IntFlag"] and m in self.modules:
                self.use(k)
                return name_expr("_snk_" + k, b.loc)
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
                        self.mixed[name] = t
                        inside = body + self.texts(body, s.loc)
                        base = name_expr("_snk_" + k, first.loc)
                        return Stmt(ClassDef(name, [base], keywords, inside, decorators, type_params), s.loc)
                    case _:
                        pass
                given = [self.base(b) for b in bases]
                return Stmt(ClassDef(name, given, keywords, body, decorators, type_params), s.loc)
            case _:
                return s

    def texts(self, body: list[Stmt], at: Loc) -> list[Stmt]:
        """The __str__ and the __format__ that Enum has, where the class has none."""
        has = [binds_top(b) for b in body]
        out: list[Stmt] = []

        def method(fname: str, params: list[str], value: Expr) -> None:
            args = Arguments([], [Arg(p, None, at) for p in params], None, [], [], None, [])
            out.append(Stmt(FunctionDef(fname, args, [Stmt(Return(value), at)], [], None, [], False), at))

        me = name_expr("self", at)
        if "__str__" not in has:
            own = Expr(Attribute(Expr(Attribute(me, "__class__"), at), "__name__"), at)
            after = Expr(BinOp(Expr(Constant("str", b"."), at), "Add", Expr(Attribute(me, "_name_"), at)), at)
            method("__str__", ["self"], Expr(BinOp(own, "Add", after), at))
        if "__format__" not in has:
            text = Expr(Call(name_expr(hidden_builtin("str"), at), [me], []), at)
            call = Call(name_expr(hidden_builtin("format"), at), [text, name_expr("spec", at)], [])
            method("__format__", ["self", "spec"], Expr(call, at))
        return out

    def named(self, x: Expr) -> Expr:
        match x.e:
            case Attribute(Expr(e=Name(m)), k) if k in OF_FLAGS and m in self.modules:
                self.use(k)
                return name_expr("_snk_" + k, x.loc)
            case _:
                return x

    def module(self, ss: list[Stmt]) -> list[Stmt]:
        if len(self.enums) == 0 and len(self.modules) == 0:
            return ss
        out = [self.stmt(s) for s in ss]
        if len(self.modules) > 0:
            out = map_block(self.named, out)
        for k in reversed(self.used):
            out = after_future([import_one("enum", k, "_snk_" + k, import_at(out))], out)
        return out
