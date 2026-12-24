# SPDX-License-Identifier: MIT
"""What the subset does not support yet, decided on the checked HIR so that the lowering never has to reject a program the
checker accepted (compiler/lib/semantic/restrictions.ml), and a call that returns None used as a value (none_values in
passes.ml). `shape` has the analyses' answers."""

from __future__ import annotations

from dataclasses import dataclass

from cpp_place import ClassOrder, collect_vars, direct_gen, exit_takes_anys, gen_closes, has_yield, member_clash, name_clash
from cpp_shape import Shape
from hir import (
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoundMethod,
    Builtin,
    Call,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    Cls,
    Comp,
    Const,
    ConstRef,
    CSuper,
    Expr,
    ExprStmt,
    Field,
    ForIter,
    ForList,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    If,
    Leaf,
    Local,
    Meth,
    Module,
    NarrowedAs,
    Param,
    Program,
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
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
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

    def names(self, m: Module) -> None:
        """Two definitions of one C++ name."""
        order = ClassOrder(m.classes, self.p.classes)
        found = name_clash(m, order.order) if order.cycle is None else None
        if found is not None:
            raise SourceError(found[1], f"two definitions have the C++ name {found[0]}: rename one")

    def module(self, m: Module) -> None:
        self.names(m)
        PrivateNames(self.p, m).check()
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


class PrivateNames:
    """Another module's private definition (_x, or one not in __all__) is not exported from its C++ module, so the C++ of
    the module `m` cannot name it."""

    def __init__(self, p: Program, m: Module) -> None:
        self.p = p
        self.m = m
        self.private = {(k.name, n): True for k in p.modules for n in k.private_names}
        self.python_names = {k.name: k.python_name for k in p.modules if k.python_name != ""}
        # the statement or the definition looked at
        self.line = 0
        self.col = 0

    def at(self, line: int, col: int) -> None:
        self.line = line
        self.col = col

    def shown(self, module: str) -> str:
        known = self.python_names.get(module)
        if known is not None:
            return known
        if module != self.m.name:
            return module
        stem, dot, _ = self.m.file.split("/")[-1].rpartition(".")
        return stem if dot != "" else self.m.file.split("/")[-1]

    def name(self, module: str, n: str) -> None:
        if module != "" and module != self.m.name and (module, n) in self.private:
            why = "which is private there (it starts with _ or is not in __all__) and so not exported from its C++ module"
            text = f"module {self.shown(self.m.name)} uses {n} of module {self.shown(module)}, {why}"
            raise SourceError(Loc(self.line, self.col, self.line, self.col), text)

    def cls(self, c: Cls) -> None:
        g = generic_of(c)
        self.name(g.module, g.name)

    def enum(self, i: int) -> None:
        self.name(self.p.enums[i].module, self.p.enums[i].name)

    def func(self, f: Func) -> None:
        if not f.host:
            self.name(f.module, f.name)

    def ty(self, t: Ty) -> None:
        match t:
            case TClass(i):
                self.cls(self.p.classes[i])
                for u in self.p.classes[i].targs:
                    self.ty(u)
            case TEnum(i):
                self.enum(i)
            case TList(u) | TTupleOf(u) | TOptional(u) | TIter(u) | TSet(u) | TFrozenSet(u) | TCoro(u) | TJob(u):
                self.ty(u)
            case TType(u) | TLiteral(u):
                self.ty(u)
            case TGen(a, b, r):
                self.ty(a)
                self.ty(b)
                self.ty(r)
            case TDict(a, b) | TDictView(_, a, b):
                self.ty(a)
                self.ty(b)
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.ty(u)
            case TFunc(ps, r):
                for u in ps:
                    self.ty(u)
                self.ty(r)
            case _:
                pass

    def constant(self, k: Const) -> None:
        # (one that is private there, which its module's own code may put into this one's, is written as its value)
        by_value = k.cls is None and isinstance(k.ty, (TInt, TFloat, TBool, TStr))
        if k.runtime == "" and not by_value:
            self.name(k.module, k.name)

    def expr(self, x: Expr) -> None:
        self.ty(x.ty)
        match x.e:
            case Call(CFunc(f) | CGeneric(f), _) | FuncRef(f) | GenericRef(f):
                self.func(f)
            case Call(CCtor(c), _) | NarrowedAs(_, c):
                self.cls(c)
            case Test("instance_of", _, _, tested) if tested is not None:
                self.cls(tested)
            case BoundMethod(_, m):
                self.cls(m.cls)
            case ConstRef(k):
                self.constant(k)
            case Leaf("enum_member", i):
                self.enum(i)
            case Local(v) if v.is_global:
                self.name(v.module, v.name)
            case _:
                pass
        for y in children(x):
            self.expr(y)

    def stmt(self, s: Stmt) -> None:
        self.at(s.line, s.col)
        match s.s:
            case Try(_, handlers):
                for h in handlers:
                    for c in h.classes:
                        self.cls(c)
            case With(_, _, enter):
                self.ty(enter.result)
            case BaseInit(m):
                self.cls(m.cls)
            case _:
                pass
        for x in stmt_exprs(s):
            self.expr(x)
        for b in sub_blocks(s):
            for t in b:
                self.stmt(t)

    def body(self, line: int, col: int, params: list[Param], result: Ty, body: list[Stmt]) -> None:
        self.at(line, col)
        for q in params:
            self.ty(q.ty)
            if q.default is not None:
                self.expr(q.default)
        self.ty(result)
        for s in body:
            self.stmt(s)
        for v in collect_vars(body):
            self.ty(v.ty)

    def function(self, f: Func) -> None:
        self.body(f.line, f.col, f.params, f.result, f.body)
        for v in f.captures:
            self.ty(v.ty)

    def class_(self, c: Cls) -> None:
        self.at(c.loc[0], c.loc[1])
        if c.base is not None:
            self.cls(c.base)
        for f in c.fields:
            self.ty(f.ty)
            if f.default is not None:
                self.expr(f.default)
        for m in c.methods:
            self.body(m.loc[0], m.loc[1], m.params, m.result, m.body)

    def check(self) -> None:
        for item in self.m.items:
            match item:
                case Func():
                    self.function(item)
                case Cls():
                    self.class_(item)
                case Const():
                    self.expr(item.value)
        for f in self.m.closures + self.m.method_closures:
            self.function(f)
