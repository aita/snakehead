# SPDX-License-Identifier: MIT
"""Which objects live in the frame of the function that makes them, and which parameters escape
(compiler/ocaml/src/semantic/escape.ml, where the rules are explained)."""

from __future__ import annotations

from dataclasses import dataclass

from hir import type_ops
from hir.callgraph import NFunc, NMeth, Node, NVirtual, Readers, Worklist, dispatch, func_key, key_of, meth_key, nothing
from hir.hir import (
    ORDER_METHODS,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoolOp,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Chain,
    Closure,
    Cls,
    CMethod,
    Comp,
    Compare,
    CSuper,
    Expr,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    IfExp,
    Index,
    Items,
    Leaf,
    ListLit,
    Local,
    Meth,
    NarrowedAs,
    NotNone,
    Operator,
    Raise,
    Return,
    SetField,
    SetIndex,
    Stmt,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TInt,
    TList,
    TNone,
    TOptional,
    Try,
    TSet,
    TStr,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    UnionCast,
    UnionGet,
    Unpack,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    children,
    ctor_meth,
    find_method,
    generic_of,
    is_default_text,
    is_exception_class,
    ordered_classes,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from hir.type_names import ty_name
from semantic.effects import TEXT_DUNDERS, Effects
from semantic.unset import own_init

# A value followed: ("local", its variable), ("self", 0) or ("site", the allocation)
Value = tuple[str, int]
SELF: Value = ("self", 0)

SITE_BUDGET = 512  # bytes of one object in a frame, of a function's objects together, of a recursive one's
FUNCTION_BUDGET = 2048
RECURSIVE_BUDGET = 256


@dataclass(eq=False)
class Site:
    id: int
    line: int
    col: int
    cls: Cls
    in_loop: bool
    made: Expr  # the constructor's call
    guarded: bool  # in a try or a with of the function, which may go on after an exception
    binder: int | None = None  # the local it is directly assigned to


@dataclass(eq=False)
class Report:
    module: str
    line: int
    col: int
    name: str
    where: str  # "frame", or "heap (why)"


@dataclass(eq=False)
class Kept:
    """An operand kept, and why."""

    value: Expr
    why: str


def may_be_object(t: Ty) -> bool:
    """Whether a value of the type may be an object of a class."""
    match t:
        case TClass() | TOptional() | TAny() | TVar():
            return True
        case TUnion(ts):
            return any(may_be_object(u) for u in ts)
        case _:
            return False


def gives_back(x: Expr) -> list[Expr]:
    """The operands whose value x may give back as it is."""
    match x.e:
        case IfExp(_, a, b):
            return [a, b]
        case BoolOp(xs):
            return xs
        case Test("to_union" | "widen_union", y) | UnionCast(y) | UnionGet(y) | NotNone(y) | NarrowedAs(y) | Widen(y):
            return [y]
        case Call(CBuiltin(Builtin("any_box" | "any_get" | "narrow")), [y]):
            return [y]  # an object boxed as Any, or read back from one, is the same object
        case Call(CBuiltin(Builtin(args="read")), xs) if may_be_object(x.ty):
            return [y for y in xs if may_be_object(y.ty)]
        case _:
            return []  # (what another callee gives back it keeps)


def flows(x: Expr) -> list[Value]:
    match x.e:
        case Local(v):
            return [("local", v.id)]
        case Leaf("self"):
            return [SELF]
        case Call(CCtor(c, _, site), _) if not c.value:
            return [("site", site)]
        case Comp(_, r):
            return [("local", r.id)]  # the hidden local its statements build
        case _:
            return [v for y in gives_back(x) for v in flows(y)]


def is_dict(x: Expr) -> bool:
    return isinstance(x.ty, TDict)


def all_kept(why: str, line: int, xs: list[Expr]) -> list[Kept]:
    text = f"{why} at line {line}"
    return [Kept(x, text) for x in xs]


def names_local(id: int, x: Expr) -> bool:
    """Whether an expression names the local, in a comprehension's statements or as captured by a closure too."""
    match x.e:
        case Local(v):
            return v.id == id
        case Closure(f):
            return any(c.id == id for c in f.captures)
        case Comp(b):
            return any(names_inside(id, s) for s in b)
        case _:
            return any(names_local(id, y) for y in children(x))


def names_inside(id: int, s: Stmt) -> bool:
    return any(names_local(id, x) for x in stmt_exprs(s)) or any(names_inside(id, t) for b in stmt_blocks(s) for t in b)


def generated_init(m: Meth) -> bool:
    """Whether m is the __init__ a dataclass generates, which has no body."""
    return m.cls.dinit is m


class Flow:
    """One body: the values that escape, each with why; what flows into each local; the allocations."""

    def __init__(self, escape: Escape, body: list[Stmt]) -> None:
        self.escape = escape
        self.escaped: dict[Value, str] = {}
        self.edges: list[tuple[Value, Value]] = []  # from a value to the local it is assigned to
        self.sites: list[Site] = []
        self.binders: dict[int, int] = {}
        self.guarded = False
        self.block(body, False)
        for s in self.sites:
            s.binder = self.binders.get(s.id)
        # a local that escapes takes every value flowing into it with it
        self.edges.reverse()
        changed = True
        while changed:
            changed = False
            for source, target in self.edges:
                if target in self.escaped and source not in self.escaped:
                    self.escaped[source] = self.escaped[target]
                    changed = True

    def mark(self, v: Value, why: str) -> None:
        if v not in self.escaped:
            self.escaped[v] = why

    def keep(self, kept: list[Kept]) -> None:
        for k in kept:
            for v in flows(k.value):
                self.mark(v, k.why)

    def expr(self, x: Expr, loop: bool) -> None:
        match x.e:
            case Call(CCtor(c, _, site), _) if not c.value:
                self.sites.append(Site(site, x.line, x.col, c, loop, x, self.guarded))
            case Closure(f):
                why = f"captured by a closure at line {x.line}"
                for v in f.captures:
                    self.mark(("local", v.id), why)
                if f.captures_self is not None:
                    self.mark(SELF, why)
            case Comp(b):
                self.block(b, loop)
            case _:
                pass
        self.keep(self.escape.kept_operands(x))
        for y in children(x):
            self.expr(y, loop)

    def base_init(self, m: Meth, line: int) -> None:
        if generated_init(m):
            # it runs __post_init__
            post = find_method(m.cls, "__post_init__")
            if post is not None and self.escape.meth_keeps(post, 0):
                self.mark(SELF, f"kept by the base class's __post_init__ at line {line}")
        elif self.escape.self_escapes(m):
            self.mark(SELF, f"kept by the base class's __init__ at line {line}")

    def stmt(self, s: Stmt, loop: bool) -> None:
        match s.s:
            case Assign(v, x):
                if not v.boxed and not v.is_global:
                    for source in flows(x):
                        self.edges.append((source, ("local", v.id)))
                match x.e:
                    case Call(CCtor(c, _, site), _) if not c.value:
                        self.binders[site] = v.id
                    case _:
                        pass
            case BaseInit(m, _):
                self.base_init(m, s.line)
            case _:
                pass
        self.keep(self.escape.kept_by(s))
        # a while's condition runs at each iteration
        for y in stmt_exprs(s):
            self.expr(y, loop or isinstance(s.s, While))
        inner = loop or isinstance(s.s, (While, ForRange, ForList, ForIter))
        saved = self.guarded
        match s.s:
            case Try(body, handlers, orelse, final):
                # an exception of the body reaches a handler or the finally, one of a handler or of the else the finally
                self.guarded = saved or len(handlers) > 0 or len(final) > 0
                self.block(body, inner)
                self.guarded = saved or len(final) > 0
                for h in handlers:
                    self.block(h.body, inner)
                self.block(orelse, inner)
                self.guarded = saved
                self.block(final, inner)
            case _:
                self.guarded = saved or isinstance(s.s, With)
                for b in stmt_blocks(s):
                    self.block(b, inner)
        self.guarded = saved

    def block(self, body: list[Stmt], loop: bool) -> None:
        for s in body:
            self.stmt(s, loop)

    def reaches(self, v: Value) -> list[Value]:
        """The locals a value flows into, directly or through others."""
        seen: dict[Value, bool] = {}
        todo = [v]
        while len(todo) > 0:
            at = todo.pop()
            for source, target in self.edges:
                if source == at and target not in seen:
                    seen[target] = True
                    todo.append(target)
        return list(seen)


class Escape:
    """`effects` has run: the recursive functions, and what making an object may raise."""

    def __init__(self, effects: Effects) -> None:
        self.effects = effects
        self.p = effects.program
        self.types = type_ops.Types(self.p)
        self.keeps: dict[str, list[bool]] = {}  # by func_key and meth_key: which parameters escape (self first)
        self.frame_sites: dict[int, bool] = {}
        self.heap_reasons: dict[int, str] = {}
        self.reports: list[Report] = []

    # -- what callees keep --

    def summary(self, key: str, i: int) -> bool:
        a = self.keeps.get(key)
        return a is not None and i < len(a) and a[i]

    def func_keeps(self, f: Func, i: int) -> bool:
        return f.host or f.generator or self.summary(func_key(f), i)

    def meth_keeps(self, m: Meth, i: int) -> bool:
        """Whether argument i (the receiver: 0) of a virtual call of m escapes."""
        if is_default_text(m):
            # it has no body: it runs another
            own = any(self.meth_keeps(r, i) for r in self.effects.default_runs(m))
        else:
            own = m.cls.host or self.summary(meth_key(m), i)
        return own or any(self.meth_keeps(o, i) for o in m.overrides)

    def constructor_keeps(self, c: Cls, i: int) -> bool:
        if is_exception_class(c):
            return True  # in its args too
        m = self.init_of(c)
        # (a host class's, or a dataclass's constructor, which stores its arguments in fields)
        return m is None or m.cls.host or self.summary(meth_key(m), i + 1)

    def init_of(self, c: Cls) -> Meth | None:
        """The __init__ written that makes an object of c."""
        k: Cls | None = c
        while k is not None:
            g = generic_of(k)
            m = own_init(g)
            if m is not None or g.dataclass:
                return m
            k = g.base
        return None

    def arg_escapes(self, c: Callee, i: int) -> bool:
        match c:
            case CFunc(f) | CGeneric(f, _):
                return self.func_keeps(f, i)
            case CSuper(m):
                return m.cls.host or self.summary(meth_key(m), i)
            case CMethod(m):
                return self.meth_keeps(m, i)
            case CGenericMethod(m, _):
                return m.cls.host or self.summary(meth_key(m), i) or any(self.meth_keeps(o, i) for o in m.overrides)
            case CCtor(k):
                return self.constructor_keeps(k, i)
            case CBuiltin():
                return True

    def self_escapes(self, m: Meth) -> bool:
        return m.cls.host or self.summary(meth_key(m), 0)

    # -- what the runtime calls --

    def methods_of(self, names: list[str], x: Expr) -> list[Meth]:
        """The methods the runtime calls on the objects x may hold (an Any: of any class of the program)."""
        if self.types.mentions_any(x.ty):
            cs = [c for c in self.p.declared if not c.builtin]
        else:
            cs = self.effects.classes_in(x.ty)
        return [m for c in cs for n in names for m in self.effects.runtime_dunder(c, n)]

    def printing_keeps(self, x: Expr) -> bool:
        return any(self.meth_keeps(m, 0) for m in self.methods_of(TEXT_DUNDERS, x))

    def comparing_keeps(self, x: Expr, y: Expr) -> bool:
        """Whether x == y, or x != y, keeps x: by its own method, or y's."""
        names = ["__eq__", "__ne__"]
        return any(self.meth_keeps(m, 0) for m in self.methods_of(names, x)) or any(
            self.meth_keeps(m, 1) for m in self.methods_of(names, y)
        )

    def order_methods(self, x: Expr) -> list[Meth]:
        """x < y of a type parameter runs an order's method of the class it stands for, on either side."""
        if not isinstance(x.ty, TVar):
            return []
        found = [find_method(c, n) for c in ordered_classes(self.p) for n in ORDER_METHODS]
        return [m for m in found if m is not None]

    def ordering_keeps(self, x: Expr) -> bool:
        return any(self.meth_keeps(m, 0) or self.meth_keeps(m, 1) for m in self.order_methods(x))

    def searching_keeps(self, x: Expr, others: list[Expr]) -> bool:
        """x in c hashes x and compares it with the elements, either on the left."""
        return any(self.meth_keeps(m, 0) for m in self.methods_of(["__hash__"], x)) or any(
            self.comparing_keeps(x, y) for y in others
        )

    # -- the operands kept --

    def passed(self, c: Callee, name: str, line: int, xs: list[Expr]) -> list[Kept]:
        kept = [x for i, x in enumerate(xs) if self.arg_escapes(c, i)]
        return all_kept(f"passed to {name}, which keeps it", line, kept)

    def compared(self, a: Expr, b: Expr, line: int) -> list[Kept]:
        why = "compared by an __eq__ or __ne__ that keeps it"
        first = all_kept(why, line, [a]) if self.comparing_keeps(a, b) else []
        return first + all_kept(why, line, [b]) if self.comparing_keeps(b, a) else first

    def kept_by_builtin(self, b: Builtin, x: Expr, args: list[Expr]) -> list[Kept]:
        if b.op in ("any_box", "any_is", "any_get", "narrow"):
            return []  # the object flows on with the box
        if b.op == "contains":
            why = "looked up by a __hash__ or an __eq__ that keeps it"
            return all_kept(why, x.line, [y for y in args if self.searching_keeps(y, args)])
        if b.args == "read":
            return all_kept("printed by a __str__ that keeps it", x.line, [y for y in args if self.printing_keeps(y)])
        if b.args == "stored":
            # the first is what they are stored in, but where the call makes an exception
            match x.ty:
                case TClass(i) if is_exception_class(self.p.classes[i]):
                    return all_kept(b.stored, x.line, args)
                case _:
                    return all_kept(b.stored, x.line, args[1:])
        return all_kept("passed to a reflective call" if b.op == "reflect" else "passed to a built-in", x.line, args)

    def kept_operands(self, x: Expr) -> list[Kept]:
        """The operands an expression keeps. Any other is only read, or given back."""
        line = x.line
        match x.e:
            case Call(CBuiltin(op), args):
                return self.kept_by_builtin(op, x, args)
            case Call(CFunc(f), args) if f.host:
                return all_kept(f"passed to the host function {f.name}", line, args)
            case Call(callee, args):
                return self.passed(callee, callee_name(callee), line, args)
            case ListLit(xs):
                return all_kept("stored in a literal", line, xs)
            case Items(xs, packed):
                return all_kept("passed as *args" if packed else "stored in a literal", line, xs)
            case CallValue(_, xs):
                return all_kept("passed to a function value", line, xs)
            case BoundMethod(y):
                return all_kept("kept by a bound method", line, [y])
            case Format(xs):
                return all_kept("printed by a __str__ that keeps it", line, [y for y in xs if self.printing_keeps(y)])
            case Index(d, k) if is_dict(d):
                return all_kept("kept by the KeyError of a missing key", line, [k])
            case Compare("eq" | "ne", a, b):
                return self.compared(a, b, line)
            case Compare(_, a, b) if self.ordering_keeps(a):
                return all_kept("compared by an order's method that keeps it", line, [a, b])
            case Chain(xs):
                return [k for i in range(1, len(xs)) for k in self.compared(xs[i - 1], xs[i], line)]
            case Operator(m, a, b):
                return self.passed(CMethod(m), f"{m.cls.name}.{m.name}", line, [a, b])
            case _:
                return []

    def kept_by(self, s: Stmt) -> list[Kept]:
        """The same of a statement's own operands. What is assigned to a plain local flows into it."""
        line = s.line
        match s.s:
            case Assign(v, x) if v.boxed:
                return all_kept("stored in a variable a closure shares", line, [x])
            case Assign(v, x) if v.is_global:
                return all_kept("stored in a module variable", line, [x])
            case Return(r) if r is not None:
                return all_kept("returned", line, [r])
            case Yield(x):
                return all_kept("yielded", line, [x])
            case YieldFrom(x) | Await(x):
                return all_kept("delegated to", line, [x])
            case Raise(e) if e is not None:
                return all_kept("raised", line, [e])
            case SetField(_, x):
                return all_kept("stored in a field", line, [x])
            case SetIndex(d, k, x):
                return all_kept("stored in a container", line, [k, x] if is_dict(d) else [x])
            case AugLocal(_, _, x) | AugField(_, _, _, x):
                return all_kept("stored", line, [x])
            case AugIndex(d, k, _, x):
                return (all_kept("stored in a container", line, [k]) if is_dict(d) else []) + all_kept("stored", line, [x])
            case Unpack(_, x):
                return all_kept("unpacked", line, [x])
            case With(manager, _, enter, leave) if self.meth_keeps(enter, 0) or self.meth_keeps(leave, 0):
                return all_kept("kept by its __enter__ or __exit__", line, [manager])
            case BaseInit(m, xs):
                # a dataclass's generated __init__ stores its arguments in fields
                kept = [x for i, x in enumerate(xs) if generated_init(m) or self.summary(meth_key(m), i + 1)]
                return all_kept("passed to the base class's __init__", line, kept)
            case _:
                return []

    # -- the summaries --

    def add_virtual(self, m: Meth, out: list[Node]) -> None:
        out.append(NVirtual(m))
        if is_default_text(m):
            for r in self.effects.default_runs(m) + m.overrides:
                self.add_virtual(r, out)

    def add_methods(self, names: list[str], x: Expr, out: list[Node]) -> None:
        for m in self.methods_of(names, x):
            self.add_virtual(m, out)

    def expr_reads(self, x: Expr, out: list[Node]) -> None:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                out.append(NFunc(f))
            case Call(CMethod(m) | CGenericMethod(m, _), _) | Operator(m, _, _):
                self.add_virtual(m, out)
            case Call(CSuper(m), _):
                out.append(NMeth(m))
            case Call(CCtor(c), _):
                init = self.init_of(c)
                if init is not None:
                    out.append(NMeth(init))
            case Call(CBuiltin(Builtin("contains")), args):
                for y in args:
                    self.add_methods(["__hash__", "__eq__", "__ne__"], y, out)
            case Call(CBuiltin(Builtin(args="read")), args) | Format(args):
                for y in args:
                    self.add_methods(TEXT_DUNDERS, y, out)
            case Compare("eq" | "ne", a, b):
                self.add_methods(["__eq__", "__ne__"], a, out)
                self.add_methods(["__eq__", "__ne__"], b, out)
            case Compare(_, a, _):
                for m in self.order_methods(a):
                    self.add_virtual(m, out)
            case Chain(xs):
                for y in xs:
                    self.add_methods(["__eq__", "__ne__"], y, out)
            case _:
                pass
        for y in children(x):
            self.expr_reads(y, out)

    def reads_of(self, body: list[Stmt], out: list[Node]) -> None:
        """The summaries Flow reads for a body."""
        for s in body:
            match s.s:
                case With(_, _, enter, leave):
                    self.add_virtual(enter, out)
                    self.add_virtual(leave, out)
                case BaseInit(m, _):
                    out.append(NMeth(m))
                    post = find_method(m.cls, "__post_init__")
                    if post is not None:
                        self.add_virtual(post, out)
                case _:
                    pass
            for x in stmt_exprs(s):
                self.expr_reads(x, out)
            for b in sub_blocks(s):
                self.reads_of(b, out)

    def summarise(self, n: Node) -> list[bool]:
        match n:
            case NFunc(f):
                if f.generator:
                    return [True] * len(f.params)
                of_func = Flow(self, f.body).escaped
                return [("local", q.var.id) in of_func for q in f.params]
            case NMeth(m):
                of_meth = Flow(self, m.body).escaped
                return [SELF in of_meth] + [("local", q.var.id) in of_meth for q in m.params]
            case _:
                return []

    def summaries(self) -> None:
        """A fixed point from "borrowed", evaluating again only what read one that changed."""
        roots: list[Node] = []
        for f in self.effects.funcs:
            roots.append(NFunc(f))
            self.keeps[func_key(f)] = [False] * len(f.params)
        for m in self.effects.meths:
            roots.append(NMeth(m))
            self.keeps[meth_key(m)] = [False] * (1 + len(m.params))
        reads: list[list[Node]] = []
        for n in roots:
            out: list[Node] = []
            match n:
                case NFunc(g) if not g.generator:
                    self.reads_of(g.body, out)
                case NMeth(k):
                    self.reads_of(k.body, out)
                case _:
                    pass
            reads.append(out)
        readers = Readers(dispatch(roots, reads))
        work = Worklist(len(roots))

        def evaluate(i: int) -> None:
            key = key_of(roots[i])
            found = self.summarise(roots[i])
            if found != self.keeps[key]:
                self.keeps[key] = found
                for r in readers.of(i):
                    work.dirty(r)

        work.run(nothing, evaluate)

    # -- the frame's budget --

    def field_size(self, t: Ty) -> int:
        match t:
            case TClass(i) if self.p.classes[i].value:
                return self.fields_size(self.p.classes[i])
            case _:
                return 8

    def fields_size(self, c: Cls) -> int:
        above = 0 if c.base is None else self.fields_size(c.base)
        return above + sum([self.field_size(self.types.member_type(c, f.ty)) for f in generic_of(c).fields])

    def object_size(self, c: Cls) -> int:
        return (16 if has_virtual(c) else 8) + self.fields_size(c)

    def frame_field(self, t: Ty) -> bool:
        """A field type the frame can hold: its C++ type has no destructor."""
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TArray() | TNone() | TEnum() | TFixed():
                return True
            case TList() | TTupleOf() | TDict() | TDictView() | TSet() | TFrozenSet() | TFunc() | TOptional() | TAny():
                return True
            case TClass(i):
                c = self.p.classes[i]
                return not c.value or all(self.frame_field(f.ty) for f in c.fields)
            case _:
                return False

    def class_problem(self, c: Cls) -> str | None:
        chain: list[Cls] = []
        k: Cls | None = c
        while k is not None:
            chain.append(k)
            k = k.base
        if any(d.host for d in chain):
            return "a host class, or derived from one"
        if any(d.builtin for d in chain):
            return "an exception"
        for d in chain:
            # (an instance of a generic class: its fields in its type arguments)
            for f in generic_of(d).fields:
                t = self.types.member_type(d, f.ty)
                if not self.frame_field(t):
                    return f"its field {f.name} is a {ty_name(self.p, t)}"
        m = ctor_meth(c)
        return f"its {m.name} keeps self" if m is not None and self.self_escapes(m) else None

    # -- the sites --

    def problem(self, flow: Flow, s: Site, generator: bool) -> str | None:
        """Why a site's object cannot live in the frame, its size apart."""
        if generator:
            return "in a generator"
        of_class = self.class_problem(s.cls)
        if of_class is not None:
            return of_class
        value: Value = ("site", s.id)
        if value in flow.escaped:
            return "it escapes: " + flow.escaped[value]
        if not s.in_loop:
            return None
        holders = flow.reaches(value)
        b = s.binder
        if len(holders) > 0 and (b is None or holders != [("local", b)]):
            return "in a loop, another local holds it too"
        if b is None:
            return None
        if any(names_local(b, y) for y in children(s.made)):
            return "in a loop, its constructor's arguments name the local it replaces the object of"
        if s.guarded and len(self.effects.expr_raises(s.made)) > 0:
            return "in a loop, making it may raise where the exception is caught"
        return None

    def place(self, module: str, key: str, body: list[Stmt], generator: bool) -> None:
        flow = Flow(self, body)
        budget = RECURSIVE_BUDGET if key in self.effects.recursive else FUNCTION_BUDGET
        used = 0
        for s in flow.sites:
            reason = self.problem(flow, s, generator)
            if reason is None:
                size = self.object_size(s.cls)
                if size > SITE_BUDGET or used + size > budget:
                    reason = "beyond the frame's size budget"
                else:
                    used += size
            if reason is None:
                self.frame_sites[s.id] = True
            else:
                self.heap_reasons[s.id] = reason
            self.reports.append(Report(module, s.line, s.col, s.cls.name, "frame" if reason is None else f"heap ({reason})"))

    def run(self) -> None:
        self.summaries()
        for f in self.effects.funcs:
            self.place(f.module, func_key(f), f.body, f.generator)
        for m in self.effects.meths:
            self.place(m.cls.module, meth_key(m), m.body, False)


def has_virtual(c: Cls) -> bool:
    return any(m.is_virtual for m in generic_of(c).methods) or (c.base is not None and has_virtual(c.base))


def callee_name(c: Callee) -> str:
    match c:
        case CFunc(f) | CGeneric(f, _):
            return f.name
        case CMethod(m) | CGenericMethod(m, _) | CSuper(m):
            return f"{m.cls.name}.{m.name}"
        case CCtor(k):
            return k.name + "()"
        case CBuiltin():
            return ""
