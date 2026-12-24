# SPDX-License-Identifier: MIT
"""What the subset does not support yet, decided on the checked HIR so that the lowering never has to reject a program the
checker accepted (compiler/lib/semantic/restrictions.ml), and a call that returns None used as a value (none_values in
passes.ml). `shape` has the analyses' answers.

Not ported: what compares C++ names (private_names, two definitions of one C++ name), which comes with names.ml."""

from __future__ import annotations

from dataclasses import dataclass

from cpp_place import ClassOrder, collect_vars, direct_gen, exit_takes_anys, gen_closes, has_yield
from cpp_shape import Shape
from hir import (
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    Builtin,
    Call,
    CallValue,
    CBuiltin,
    CFunc,
    Cls,
    Comp,
    Const,
    CSuper,
    Expr,
    ExprStmt,
    Field,
    ForIter,
    ForList,
    ForRange,
    Func,
    If,
    Leaf,
    Local,
    Meth,
    Module,
    Param,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    TAny,
    TBool,
    TClass,
    TCoro,
    TDict,
    TEnum,
    TFixed,
    TFloat,
    TFunc,
    TInt,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    Try,
    TSet,
    TStr,
    TType,
    Ty,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
    add_comp_blocks,
    children,
    find_method,
    generic_of,
    is_exception_class,
    stmt_exprs,
    sub_blocks,
)
from pyast import Loc, SourceError
from type_names import ty_name
from type_ops import Types

GENERATOR_MEMBERS = ("next", "state", "sent", "returned", "type")
RAISES_NOTHING_BACK = "a call that can raise and returns nothing must be a statement"


@dataclass(frozen=True)
class Where:
    """Where a statement is lowered: in a generator's state machine (not a finally clause run without suspending, when a
    jump unwinds a try); inside a guard's lambda (the body of a try or a with, a loop over a generator that closes)."""

    gen: bool
    in_lambda: bool


def at(x: Expr) -> Loc:
    return Loc(x.line, x.col, x.line, x.col)


def is_call(x: Expr) -> bool:
    return isinstance(x.e, Call)


def exit_truth_known(t: Ty) -> bool:
    match t:
        case TNone() | TBool() | TInt() | TFloat() | TStr() | TList() | TDict() | TSet() | TAny():
            return True
        case TLiteral(TBool() | TInt() | TStr(), _):
            return True
        case _:
            return False


def assigns(body: list[Stmt], v: Var) -> bool:
    """Whether a body assigns the variable."""
    for s in body:
        bound: list[Var | None] = []
        match s.s:
            case Assign(w, _) | AugLocal(w, _, _) | ForRange(w) | ForList(w) | ForIter(w):
                bound = [w]
            case Unpack(ws, _):
                for u in ws:
                    bound.append(u)
            case Yield(_, t) | YieldFrom(_, t) | Await(_, t) | With(_, t):
                bound = [t]
            case Try(_, hs):
                bound = [h.var for h in hs]
            case _:
                pass
        if any(b is not None and b.id == v.id for b in bound) or any(assigns(b, v) for b in sub_blocks(s)):
            return True
    return False


class Restrictions:
    """Each function raises the first error of what it is given."""

    def __init__(self, shape: Shape) -> None:
        self.shape = shape
        self.effects = shape.effects
        self.p = shape.effects.program
        self.types = Types(self.p)
        self.dynamic = {m.name: True for m in self.p.modules if m.dynamic}
        # the parameters of the __exit__ whose body is read, if one is; None: one it assigns
        self.exit_params: list[Var | None] = []

    # -- a module, before the analyses --

    def value_classes(self, classes: list[Cls]) -> None:
        c = ClassOrder(classes, self.p.classes).cycle
        if c is not None:
            raise SourceError(
                Loc(c.loc[0], c.loc[1], c.loc[0], c.loc[1]), "value classes that contain each other are not supported"
            )

    def constant_type(self, k: Const) -> None:
        if not isinstance(k.ty, (TInt, TFloat, TBool, TEnum, TFixed)):
            raise SourceError(at(k.value), "only int, float, bool, Enum and fixed-width constants are supported yet")

    # -- expressions --

    def is_pointer(self, i: int, t: Ty) -> bool:
        """Whether an object made of a value of the type has the pointer that exit_ takes for its argument i."""
        match t:
            case TOptional(u):
                return self.is_pointer(i, u)
            case TPlain(name):
                return (i == 0 and name == "exception_type") or (i == 2 and name == "traceback")
            case TType(TClass(c)):
                return i == 0 and is_exception_class(self.p.classes[c])
            case TClass(c):
                return i == 1 and is_exception_class(self.p.classes[c])
            case _:
                return False

    def exit_argument(self, i: int, x: Expr) -> bool:
        """Whether the C++ exit_ can be given x, for a parameter hinted object: None, an object made of the exception, its
        class or its traceback, or that parameter of the __exit__ the call is in."""
        match x.e:
            case Leaf("none") | Call(CBuiltin(Builtin("any_box")), [Expr(e=Leaf("none"))]):
                return True
            case Call(CBuiltin(Builtin("any_box")), [y]):
                return self.is_pointer(i, y.ty)
            case Local(v) if v.ty == TAny() and i < len(self.exit_params):
                given = self.exit_params[i]
                return given is not None and given.id == v.id
            case _:
                return False

    def super_exit(self, m: Meth, args: list[Expr]) -> None:
        if len(args) != len(m.params):
            return
        for i, x in enumerate(args):
            q = m.params[i]
            if q.ty == TAny() and not self.exit_argument(i, x):
                kind = ["an exception's class", "an exception", "a traceback"][i]
                own = f"give None, {kind}, or that parameter of the __exit__ the call is in, not assigned"
                what = f"super().__exit__() giving an object to {q.name}, hinted object, is not supported yet: {own}"
                raise SourceError(at(x), what)

    def expr(self, x: Expr, top: bool) -> None:
        """An expression the lowering writes; `top`: its outermost call is a statement of its own, which may re-enter script
        code, or raise and return nothing."""
        match x.e:
            case Call(CSuper(m), args) if m.name == "__exit__" and len(args) > 0 and not exit_takes_anys(m, self.dynamic):
                self.super_exit(m, args[1:])
            case _:
                pass
        if not top:
            match x.e:
                case Call(c, _):
                    match c:
                        case CFunc(f) if f.must_be_statement:
                            raise SourceError(at(x), "a host call that can re-enter script code must be a statement of its own")
                        case _:
                            pass
                    if x.ty == TNone() and len(self.effects.callee_raises(c)) > 0:
                        raise SourceError(at(x), RAISES_NOTHING_BACK)
                case CallValue(g, _) if x.ty == TNone() and len(self.effects.value_raises(g.ty)) > 0:
                    raise SourceError(at(x), RAISES_NOTHING_BACK)
                case _:
                    pass
        for y in children(x):
            self.expr(y, False)

    def value(self, w: Where, x: Expr, top: bool = False) -> None:
        """An expression a statement holds, and the statements of the comprehensions in it."""
        self.expr(x, top)
        self.comprehensions(w, x)

    def comprehensions(self, w: Where, x: Expr) -> None:
        inside: list[list[Stmt]] = []
        add_comp_blocks(x, inside)
        for b in inside:
            self.block(w, b)

    # -- statements --

    def block(self, w: Where, body: list[Stmt]) -> None:
        for s in body:
            self.stmt(w, s)

    def raising_call(self, x: Expr) -> bool:
        match x.e:
            case Call(c, _):
                return len(self.effects.callee_raises(c)) > 0
            case _:
                return False

    def stmt(self, w: Where, s: Stmt) -> None:
        guarded = Where(w.gen, True)
        match s.s:
            case Assign(v, x):
                self.value(w, x, not v.boxed and is_call(x))
            case SetField(o, x):
                self.value(w, x)
                self.value(w, o)
            case SetIndex(o, i, x):
                self.value(w, x)
                self.value(w, o)
                self.value(w, i)
            case AugLocal(_, _, x):
                self.value(w, x, self.raising_call(x))
            case AugField(o, _, _, x):
                self.value(w, o)
                self.value(w, x, self.raising_call(x))
            case AugIndex(o, i, _, x):
                self.value(w, o)
                self.value(w, i)
                self.value(w, x, self.raising_call(x))
            case Unpack(_, x):
                self.value(w, x, is_call(x))
            case ExprStmt(x):
                match x.e:
                    case CallValue(g, _):
                        self.value(w, x, len(self.effects.value_raises(g.ty)) > 0)
                    case _:
                        self.value(w, x, is_call(x))
            case ForIter(_, g, b):
                self.for_iter(w, g, b)
            case Return(r):
                if r is not None:
                    self.value(w, r, not w.gen and not w.in_lambda and is_call(r))
            case Yield(x):
                if x.ty != TNone():
                    self.value(w, x)
            case YieldFrom(x):
                self.delegate(w, s, x, "yield from or await")
            case Await(x):
                if isinstance(x.ty, TCoro):
                    self.delegate(w, s, x, "yield from or await")
                else:
                    self.check_finally(w, s, "await")
                    self.value(w, x)
            case Try():
                self.try_(w, s.s)
            case With(m, _, _, _, b):
                self.value(w, m)
                self.block(Where(w.gen, False) if w.gen and has_yield(b) else guarded, b)
            case If(c, a, b):
                self.value(w, c)
                self.block(w, a)
                self.block(w, b)
            case While(c, b) | ForList(_, c, b):
                self.value(w, c)
                self.block(w, b)
            case ForRange(_, start, stop, _, b):
                self.value(w, start)
                self.value(w, stop)
                self.block(w, b)
            case Raise() | BaseInit() | Simple():
                for y in stmt_exprs(s):
                    self.value(w, y)

    def for_iter(self, w: Where, g: Expr, body: list[Stmt]) -> None:
        region = Where(w.gen, False)
        suspends = w.gen and has_yield(body)
        made = direct_gen(g)
        if made is None:
            # a generator value: a region in a generator, closed by a guard unless it is held
            self.value(w, g)
            held = isinstance(g.e, (Local, Field)) or (isinstance(g.e, Leaf) and g.e.kind == "self")
            self.block(region if suspends else w if held else Where(w.gen, True), body)
            return
        self.made(w, made.args)
        closes = gen_closes(made.func)
        self.block(w if not closes else region if suspends else Where(w.gen, True), body)

    def made(self, w: Where, args: list[Expr]) -> None:
        """The call that makes a generator of a known function, a statement of its own."""
        for y in args:
            self.expr(y, False)
        for y in args:
            self.comprehensions(w, y)

    def check_finally(self, w: Where, s: Stmt, what: str) -> None:
        # in a finally a jump's cleanup runs, it stops there: inside a guard's lambda it cannot
        if not w.gen and w.in_lambda:
            text = f"{what} inside a try or a with in a finally clause is not supported yet"
            raise SourceError(Loc(s.line, s.col, s.line, s.col), text)

    def delegate(self, w: Where, s: Stmt, x: Expr, what: str) -> None:
        self.check_finally(w, s, what)
        made = direct_gen(x)
        if made is None:
            self.value(w, x, is_call(x))
        else:
            self.made(w, made.args)

    def try_(self, w: Where, t: Try) -> None:
        bodies = [h.body for h in t.handlers]
        if not w.gen or not any(has_yield(b) for b in [t.body, t.orelse, t.final] + bodies):
            for b in [t.body] + bodies + [t.orelse, t.final]:
                self.block(Where(w.gen, True), b)
            return
        # a region of the generator's: the clauses are code of the enclosing machine
        region = Where(w.gen, False)
        if len(t.final) == 0 or (len(t.handlers) == 0 and len(t.orelse) == 0):
            self.block(region, t.body)
        else:
            self.try_(region, Try(t.body, t.handlers, t.orelse, []))
        if len(t.final) == 0:
            for b in bodies:
                self.block(w, b)
            self.block(w, t.orelse)
            return
        # the finally: run without suspending when a jump unwinds the try, and by the machine
        self.block(Where(False, False), t.final)
        if has_yield(t.final):
            self.block(w, t.final)

    # -- definitions --

    def outside(self, x: Expr) -> None:
        """An expression outside a function's body: a constant, a default."""
        self.value(Where(False, False), x)

    def defaults(self, ps: list[Param]) -> None:
        for q in ps:
            if q.default is not None:
                self.outside(q.default)

    def func(self, f: Func) -> None:
        self.defaults(f.params)
        self.block(Where(f.generator, False), f.body)
        if f.generator:
            v = member_clash(f)
            if v is not None:
                what = f"a local of generator {f.name} named {v.name} is not supported yet"
                raise SourceError(Loc(f.line, f.col, f.line, f.col), what)

    def closure(self, f: Func) -> None:
        self.block(Where(False, False), f.body)

    def meth(self, m: Meth) -> None:
        self.defaults(m.params)
        untyped = m.cls.module in self.dynamic and all(q.ty == TAny() or q.kind == "var_args" for q in m.params)
        typed_exit = m.name == "__exit__" and not untyped
        if typed_exit:
            self.exit_params = [None if assigns(m.body, q.var) else q.var for q in m.params]
        try:
            self.block(Where(False, False), m.body)
        finally:
            self.exit_params = []
        place = Loc(m.loc[0], m.loc[1], m.loc[0], m.loc[1])
        if typed_exit and len(m.params) != 3:
            raise SourceError(place, "__exit__ must take (exc_type, exc, tb)")
        # its truth says whether it swallowed the exception: the with tests it
        if m.name == "__exit__" and not exit_truth_known(m.result):
            hint = "write -> bool (or -> None when it swallows nothing)"
            raise SourceError(place, f"__exit__ returning a {ty_name(self.p, m.result)} is not supported yet: {hint}")

    def cls(self, c: Cls) -> None:
        # the __repr__ the compiler generates has no text for an Any
        shown = c.printed and c.dataclass and c.drepr and find_method(c, "__repr__") is None
        if shown and generic_of(c).kind != "typed_dict":
            for f in c.dfields:
                if isinstance(f.ty, TFunc) or not self.types.mentions_any(f.ty):
                    continue
                kind = "Any" if f.ty == TAny() else f"Any (a {ty_name(self.p, f.ty)})"
                how = "narrow the field before printing the class (its generated __repr__ has no text for an Any)"
                place = Loc(f.loc[0], f.loc[1], f.loc[0], f.loc[1])
                raise SourceError(place, f"{c.name}, printed, has a field of {kind}: {how}")
        for f in c.fields:
            if f.default is not None:
                self.outside(f.default)
        # (a value struct's __init__ is none of its own)
        for m in c.methods:
            if m.name != "__init__" or c.two_phase:
                self.meth(m)

    def const(self, k: Const) -> None:
        self.outside(k.value)
        if self.shape.needs_pre(k.value):
            raise SourceError(at(k.value), "this constant is not supported yet: it needs a check when it is made")

    # -- a call that returns None, used as a value --

    def operand(self, x: Expr) -> None:
        if returns_none(x):
            text = "this call returns None, which is not a value: make the call a statement of its own"
            raise SourceError(at(x), text)
        for y in children(x):
            self.operand(y)

    def none_values(self, body: list[Stmt]) -> None:
        for s in body:
            match s.s:
                case ExprStmt(x) if returns_none(x):
                    for y in children(x):
                        self.operand(y)
                case Return(r) if r is not None and returns_none(r):
                    for y in children(r):
                        self.operand(y)
                case _:
                    for y in stmt_exprs(s):
                        self.operand(y)
            for b in sub_blocks(s):
                self.none_values(b)

    # -- the program --

    def module(self, m: Module) -> None:
        for item in m.items:
            match item:
                case Const():
                    self.const(item)
                case Cls():
                    for f, owner in zip(m.method_closures, m.method_closure_classes):
                        if owner is item:
                            self.closure(f)
                    self.cls(item)
                case Func():
                    for g, outer in zip(m.closures, m.closure_outers):
                        if outer is item:
                            self.closure(g)
                    self.func(item)

    def none_values_of(self, m: Module) -> None:
        for item in m.items:
            match item:
                case Func():
                    self.none_values(item.body)
                case Cls():
                    for me in item.methods:
                        self.none_values(me.body)
                case Const():
                    pass
        for f in m.closures + m.method_closures:
            self.none_values(f.body)


def returns_none(x: Expr) -> bool:
    return x.ty == TNone() and isinstance(x.e, (Call, CallValue, Comp))


def member_clash(f: Func) -> Var | None:
    """The first local of a generator with the C++ name of a member of its struct, or of the struct: by their ids, then the
    parameters. (Names.cpp gives two names one C++ name nowhere, so a local has the generator's where it has its name.)"""
    params = [q.var for q in f.params]
    given = {v.id: True for v in params}
    found = [v for v in collect_vars(f.body) if v.id not in given]
    own = "" if f.name in ("sent", "returned", "close_dropped") else f.name
    for v in sorted(found, key=lambda v: v.id) + params:
        if v.cpp_name in GENERATOR_MEMBERS or (v.name == own and not v.cpp_name.startswith("snk_h_")):
            return v
    return None
