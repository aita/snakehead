# SPDX-License-Identifier: MIT
"""Dynamic code (compiler/ocaml/src/semantic/dynamic.ml; docs/design/microcontroller.md, 9.8): a module that says
`# snakehead: mode=python` is rewritten before it is checked, so that every name it leaves unannotated is an Any.

- a parameter without an annotation: `: Any` (a method's self excepted); a function without a return annotation:
  `-> Any`, or the type a dunder's result has;
- each local a function assigns: `x: Any = <unbound>` first thing in its body, so that a read before the assignment
  raises UnboundLocalError; each global of the module's top the same, after the imports (a NameError);
- a for loop's targets: a hidden name each, the variables assigned from them first thing in the body, so that a typed
  iterable (a range) still runs typed;
- in __init__, `self.x = v`, the first for each x the class does not annotate: `self.x: Any = v`;
- a class's attributes: module variables, assigned after the class."""

from __future__ import annotations

from syntax.ast_map import Mapper, map_block, map_blocks
from syntax.ast_names import Names, add_all, handler_names, pattern_names
from syntax.ast_walk import blocks, children, own_exprs, target_names
from syntax.class_given import BuiltinBases, Given
from syntax.ctxmgr import is_doc
from syntax.dynamic_classes import (
    BUILT_INS,
    FIELD_VALUE,
    BuiltIns,
    Defaults,
    Enums,
    any_type,
    class_attr,
    class_scope,
    first_value,
    has_first_value,
    named_tuples,
    own_built_ins,
    special_attr,
    special_def,
)
from syntax.dynamic_clauses import (
    ComputedHandlers,
    ExceptNames,
    OwnMatchArgs,
    SpecialGetattrs,
    StarredLambdas,
)
from syntax.dynamic_forms import CachedProperties, UnionAliases
from syntax.dynamic_methods import DecoratedMethods, SubclassHooks, named_factories
from syntax.early_names import built_ins_first, clause_names
from syntax.pyast import (
    NO_LOC,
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
    ClassDef,
    Compare,
    Constant,
    Delete,
    DictComp,
    Expr,
    ExprStmt,
    For,
    FunctionDef,
    GeneratorExp,
    Global,
    If,
    IfExp,
    Import,
    ImportFrom,
    Lambda,
    List,
    ListComp,
    Loc,
    Match,
    Name,
    NamedExpr,
    Nonlocal,
    Raise,
    Return,
    Set,
    SetComp,
    Simple,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Try,
    Tuple,
    UnaryOp,
    While,
    With,
    Yield,
    YieldFrom,
    name_expr,
)

UNBOUND = "<unbound>"  # a local's first value, a word no Any is
RESULTS = {
    "__init__": "None",
    "__post_init__": "None",
    "__setattr__": "None",
    "__delattr__": "None",
    "__setitem__": "None",
    "__delitem__": "None",
    "__str__": "str",
    "__repr__": "str",
    "__format__": "str",
    "__len__": "int",
    "__hash__": "int",
    "__index__": "int",
    "__int__": "int",
    "__bool__": "bool",
    "__eq__": "bool",
    "__ne__": "bool",
    "__lt__": "bool",
    "__le__": "bool",
    "__gt__": "bool",
    "__ge__": "bool",
    "__contains__": "bool",
    "__float__": "float",
}
EXCEPTIONS = ["Error", "Exception", "Warning", "Exit", "Interrupt", "Iteration"]


def none(loc: Loc) -> Expr:
    return Expr(Constant("None", b""), loc)


def declaration(loc: Loc, name: str, value: Expr) -> Stmt:
    return Stmt(AnnAssign(name_expr(name, loc), any_type(loc), value, True), loc)


# -- which names to declare ------------------------------------------------------------------------------------------


def walrus_names(x: Expr) -> list[str]:
    """The names an expression binds with `:=`, a lambda left out."""
    out: list[str] = []
    match x.e:
        case NamedExpr(t, v):
            return target_names(t) + walrus_names(v)
        case Lambda():
            return []
        case ListComp(elt, gs) | SetComp(elt, gs) | GeneratorExp(elt, gs):
            inside = [elt]
        case DictComp(k, v, gs):
            inside = [k, v]
        case _:
            inside = children(x)
            gs = []
    for g in gs:
        inside.append(g.iter)
        inside.extend(g.ifs)
    for y in inside:
        out.extend(walrus_names(y))
    return out


class Scan:
    """What a block assigns, and what it annotates, declares global or nonlocal or binds otherwise (def, class, import):
    not entering nested functions or classes."""

    def __init__(self, kept: Names) -> None:
        self.assigned: list[str] = []
        self.kept = kept

    def assign(self, names: list[str]) -> None:
        self.assigned.extend([n for n in names if n not in self.assigned])

    def expr(self, x: Expr | None) -> None:
        if x is not None:
            self.assign(walrus_names(x))

    def block(self, ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(s)

    def stmt(self, s: Stmt) -> None:
        match s.s:
            case FunctionDef(name) | ClassDef(name):
                self.kept[name] = True
            case Assign(ts, v):
                for t in ts:
                    self.assign(target_names(t))
                self.expr(v)
            case AugAssign(t, _, v):
                self.assign(target_names(t))
                self.expr(v)
            case AnnAssign(t, _, given):
                add_all(self.kept, target_names(t))
                self.expr(given)
            case For(t, it):
                self.assign(target_names(t))
                self.expr(it)
            case While(c) | If(c) | ExprStmt(c):
                self.expr(c)
            case Match(subject, cases):
                self.expr(subject)
                for k in cases:
                    self.assign(pattern_names(k.pattern))
                    self.expr(k.guard)
                    self.block(k.body)
                return
            case With(items, _):
                for i in items:
                    self.expr(i.context)
                    if i.target is not None:
                        self.assign(target_names(i.target))
            case Try(body, hs, orelse, final):
                self.block(body)
                # an except clause's `as` name is the clause's own; one the function also assigns elsewhere is declared
                # as any other, and unbound where the clause ends; so is one that a clause inside this one binds again
                for h in hs:
                    inner: Names = {}
                    handler_names(h.body, inner)
                    if h.name is not None and h.name in inner:
                        self.assign([h.name])
                    self.block(h.body)
                self.block(orelse)
                self.block(final)
                return
            case Import(names):
                for a in names:
                    self.kept[a.name.split(".")[0] if a.asname is None else a.asname] = True
            case ImportFrom(_, names):
                for a in names:
                    self.kept[a.name if a.asname is None else a.asname] = True
            case Global(ns) | Nonlocal(ns):
                add_all(self.kept, ns)
            case Return(value):
                self.expr(value)
            case Raise(exc, cause):
                self.expr(exc)
                self.expr(cause)
            case Assert(c, msg):
                self.expr(c)
                self.expr(msg)
            case Delete(ts):
                for t in ts:
                    self.assign(target_names(t))
            case _:
                pass
        for b in blocks(s):
            self.block(b)


def to_declare(params: list[str], ss: list[Stmt]) -> list[str]:
    """The variables to declare as Any: assigned, and not kept otherwise."""
    kept: Names = {}
    add_all(kept, params)
    scan = Scan(kept)
    scan.block(ss)
    return [n for n in scan.assigned if n not in scan.kept]


# -- for loops ------------------------------------------------------------------------------------------------------------


class Loops:
    """`for x in it` as `for _dyn_x_L_C in it: x = _dyn_x_L_C; ...`, for the names declared."""

    def __init__(self, declared: list[str]) -> None:
        self.declared: Names = {}
        add_all(self.declared, declared)

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        return [self.stmt(map_blocks(self.block, s)) for s in ss]

    def stmt(self, s: Stmt) -> Stmt:
        match s.s:
            case For(t, it, body, orelse):
                ours = [n for n in target_names(t) if n in self.declared]
                if len(ours) == 0:
                    return s
                sets: list[Stmt] = []
                for n in ours:
                    sets.append(Stmt(Assign([name_expr(n, t.loc)], name_expr(hidden(n, s.loc), t.loc)), t.loc))
                return Stmt(For(self.rename(t, s.loc), it, sets + body, orelse), s.loc)
            case _:
                return s

    def rename(self, x: Expr, at: Loc) -> Expr:
        match x.e:
            case Name(n) if n in self.declared:
                return name_expr(hidden(n, at), x.loc)
            case Tuple(xs):
                return Expr(Tuple([self.rename(y, at) for y in xs]), x.loc)
            case List(xs):
                return Expr(List([self.rename(y, at) for y in xs]), x.loc)
            case Starred(y):
                return Expr(Starred(self.rename(y, at)), x.loc)
            case _:
                return x


def hidden(name: str, at: Loc) -> str:
    return f"_dyn_{name}_{at.line}_{at.col}"


# -- the fields __init__ sets ------------------------------------------------------------------------------------------


def self_field(x: Expr) -> str:
    """x of self.x, or ""."""
    match x.e:
        case Attribute(Expr(e=Name("self")), attr):
            return attr
        case _:
            return ""


def self_targets(t: Expr) -> list[str]:
    """The fields of self a target assigns (self.x, (self.x, y))."""
    match t.e:
        case Attribute():
            field = self_field(t)
            return [] if field == "" else [field]
        case Tuple(xs) | List(xs):
            out: list[str] = []
            for y in xs:
                out.extend(self_targets(y))
            return out
        case Starred(y):
            return self_targets(y)
        case _:
            return []


def both(surely: bool, a: list[str], b: list[str]) -> list[str]:
    return [x for x in a if x in b] if surely else a + b


def assigned_fields(surely: bool, ss: list[Stmt]) -> list[str]:
    """The fields of self a block assigns, in order; with `surely`, only those every path through it assigns."""
    out: list[str] = []
    for s in ss:
        match s.s:
            case Assign(ts, _):
                for t in ts:
                    out.extend(self_targets(t))
            case If(_, a, b):
                out.extend(both(surely, assigned_fields(surely, a), assigned_fields(surely, b)))
            case With(items, a):
                for i in items:
                    if i.target is not None:
                        out.extend(self_targets(i.target))
                out.extend(assigned_fields(surely, a))
            case For(t, _, a, b):
                if not surely:
                    out.extend(self_targets(t) + assigned_fields(surely, a))
                out.extend(assigned_fields(surely, b))
            case While(_, a, b):
                if not surely:
                    out.extend(assigned_fields(surely, a))
                out.extend(assigned_fields(surely, b))
            case Try(a, hs, b, c):
                found = assigned_fields(surely, a) + assigned_fields(surely, b)
                for h in hs:
                    found = both(surely, found, assigned_fields(surely, h.body))
                out.extend(found + assigned_fields(surely, c))
            case Match(_, cases):
                if not surely:
                    for k in cases:
                        out.extend(assigned_fields(surely, k.body))
            case _:
                pass
    return out


def after(orders: list[list[str]], more: list[list[str]]) -> list[list[str]]:
    """Each of `orders` with each of `more` after it, a name where it first comes."""
    out: list[list[str]] = []
    for a in orders:
        for b in more:
            order = list(a)
            for x in b:
                if x not in order:
                    order.append(x)
            if order not in out:
                out.append(order)
    return out


ABOVE_INIT = "<__init__>"
# whether the module at hand asks for the dict of an object's attributes
asks_vars: list[bool] = [False]


def field_orders(ss: list[Stmt], above: bool = False) -> list[list[str]]:
    """The orders in which the paths through a block may first assign the fields of self. `above`: and where they call the
    __init__ of a class above, which assigns that one's, by this name among them."""
    no_field: list[str] = []
    out = [no_field]
    for s in ss:
        if len(out) > 16:
            break
        here = [no_field]
        match s.s:
            case Assign(ts, _):
                here = [[x for t in ts for x in self_targets(t)]]
            case If(_, a, b):
                here = field_orders(a, above) + field_orders(b, above)
            case With(items, a):
                held = [x for i in items if i.target is not None for x in self_targets(i.target)]
                here = after([held], field_orders(a, above))
            case For(t, _, a, b):
                here = after([no_field] + after([self_targets(t)], field_orders(a, above)), field_orders(b, above))
            case While(_, a, b):
                here = after([no_field] + field_orders(a, above), field_orders(b, above))
            case Try(a, hs, b, c):
                body = field_orders(a, above)
                here = after(body, field_orders(b, above)) + [no_field]
                for h in hs:  # (a handler runs after any part of the body)
                    handler = field_orders(h.body, above)
                    here = here + handler + after(body, handler)
                here = after(here, field_orders(c, above))
            case Match(_, cases):
                for k in cases:
                    here = here + field_orders(k.body, above)
            case ExprStmt(Expr(e=Call(Expr(e=Attribute(_, "__init__"))))) if above:
                here = [[ABOVE_INIT]]
            case _:
                pass
        out = after(out, here)
    return out


def in_order(s: Stmt, sure: list[str]) -> list[str]:
    """`sure`, which every path through s assigns, in the order they all do; as it is where they differ."""
    found: list[list[str]] = []
    for order in field_orders([s]):
        mine = [x for x in order if x in sure]
        if len(mine) == len(sure) and mine not in found:
            found.append(mine)
    return found[0] if len(found) == 1 else sure


def moved(s: Stmt, sure: list[str]) -> list[str]:
    """Those of `sure` that one path through s assigns before the __init__ above runs, and another after it."""
    firsts = [order[: order.index(ABOVE_INIT)] for order in field_orders([s], True) if ABOVE_INIT in order]
    return [x for x in sure if any(x in f for f in firsts) and not all(x in f for f in firsts)]


class Held:
    """`self.x, y = v` as `$attribute0, y = v`, for the fields an object may not have, each set after it."""

    def __init__(self, names: list[str]) -> None:
        self.names = names
        self.held: list[tuple[Expr, str]] = []

    def target(self, t: Expr) -> Expr:
        if self_field(t) in self.names:
            n = f"$attribute{len(self.held)}"
            self.held.append((t, n))
            return name_expr(n, t.loc)
        match t.e:
            case Tuple(xs):
                return Expr(Tuple([self.target(x) for x in xs]), t.loc)
            case List(xs):
                return Expr(List([self.target(x) for x in xs]), t.loc)
            case Starred(x):
                return Expr(Starred(self.target(x)), t.loc)
            case _:
                return t


class Lacked:
    """`self.x = v` as `setattr(self, "x", v)`, for the fields an object may not have."""

    def __init__(self, names: list[str]) -> None:
        self.names = names

    def block(self, ss: list[Stmt]) -> list[Stmt]:
        out: list[Stmt] = []
        for s in ss:
            out.extend(self.stmt(s))
        return out

    def stmt(self, s: Stmt) -> list[Stmt]:
        match s.s:
            case Assign([Expr(e=Attribute(Expr(e=Name("self")) as o, x)) as t], v) if x in self.names:
                l = t.loc
                field = Expr(Constant("str", x.encode("utf-8")), l)
                return [Stmt(ExprStmt(Expr(Call(name_expr("setattr", l), [o, field, v], []), l)), s.loc)]
            case Assign(ts, v) if any(any(x in self.names for x in self_targets(t)) for t in ts):
                h = Held(self.names)
                out = [Stmt(Assign([h.target(t) for t in ts], v), s.loc)]
                for t, n in h.held:
                    out.extend(self.stmt(Stmt(Assign([t], name_expr(n, t.loc)), s.loc)))
                return out
            case _:
                return [map_blocks(self.block, s)]


def fields(may_lack: bool, methods: list[str], annotated: list[str], given: list[Stmt]) -> list[Stmt]:
    """The fields __init__ sets, declared Any (those the class annotates excepted): the first `self.x = v` of its own
    statements is `self.x: Any = v`; one that a statement's every path sets (an if's two branches), or that is set again
    later, is declared None before it; one set on some paths only is an attribute the object may not have, as in CPython,
    but an exception's (`may_lack` False), which is None there. One with the name of a method of the class (`methods`) is
    such an attribute too: a class has no field and method of one name."""
    if not may_lack:
        for x in assigned_fields(False, given):
            if x in methods:
                what = f"self.{x} of an exception whose class has a method {x} is not supported yet"
                raise SourceError(given[0].loc, what)
    ss = given if len(methods) == 0 else Lacked(methods).block(given)
    seen: Names = {}
    add_all(seen, methods + annotated)
    out: list[Stmt] = []
    for i, s in enumerate(ss):
        first = ""
        match s.s:
            case Assign([t], v):
                first = self_field(t)
                if first != "" and first not in seen:
                    seen[first] = True
                    out.append(Stmt(AnnAssign(t, any_type(t.loc), v, False), s.loc))
                    continue
            case _:
                pass
        sure = unseen(seen, assigned_fields(True, [s]))
        some = [x for x in unseen(seen, assigned_fields(False, [s])) if x not in sure]
        later: list[str] = []
        if len(some) > 0 and may_lack:
            later = assigned_fields(True, ss[i + 1 :])
        lacked = [x for x in some if may_lack and x not in later]
        around = moved(s, sure) if may_lack and asks_vars[0] else []
        if len(around) > 0:  # (attributes too, which the object has in the order that it gets them)
            sure = [x for x in sure if x not in around]
            some = some + around
            lacked = lacked + around
        for x in in_order(s, sure) + [y for y in some if y not in lacked]:
            seen[x] = True
            field = Expr(Attribute(name_expr("self", s.loc), x), s.loc)
            out.append(Stmt(AnnAssign(field, any_type(s.loc), none(s.loc), False), s.loc))
        out.extend([s] if len(lacked) == 0 else Lacked(lacked).stmt(s))
    return out


def unseen(seen: Names, names: list[str]) -> list[str]:
    left: Names = {}
    add_all(left, [n for n in names if n not in seen])
    return sorted(left)


# -- functions and classes ---------------------------------------------------------------------------------------------


def yields(x: Expr) -> bool:
    match x.e:
        case Yield() | YieldFrom() | Await():
            return True
        case NamedExpr(_, v):
            return yields(v)
        case (
            BinOp()
            | Call()
            | UnaryOp()
            | Attribute()
            | Starred()
            | Tuple()
            | List()
            | BoolOp()
            | Compare()
            | IfExp()
            | Subscript()
        ):
            return any(yields(y) for y in children(x))
        case _:
            return False


def returns_value(only_yield: bool, ss: list[Stmt]) -> bool:
    """Whether a body returns a value or yields (not looking into nested functions and classes)."""
    for s in ss:
        match s.s:
            case Return(value):
                found = value is not None and not only_yield
            case ExprStmt(x) | Assign(_, x) | AugAssign(_, _, x) | While(x) | If(x) | For(_, x):
                found = yields(x)
            case AnnAssign(_, _, given):
                found = given is not None and yields(given)
            case _:
                found = False
        if found or any(returns_value(only_yield, b) for b in blocks(s)):
            return True
    return False


def packed_name(name: str) -> str:
    """The hidden parameter of a `*args` or `**kwargs`."""
    return "_dyn_" + name


def is_overload(d: Expr) -> bool:
    match d.e:
        case Name("overload") | Attribute(_, "overload"):
            return True
        case _:
            return False


class Function:
    """A function's annotations and declarations."""

    def __init__(
        self, f: FunctionDef, is_method: bool, may_lack: bool, methods: list[str], class_fields: list[str]
    ) -> None:
        self.f = f
        self.is_method = is_method
        self.may_lack = may_lack
        self.methods = methods
        self.class_fields = class_fields
        self.falls: list[Stmt] = []

    def arg(self, x: Arg) -> Arg:
        if x.annotation is not None:
            return x
        t = "str" if self.is_method and self.f.name == "__format__" else "Any"
        return Arg(x.name, name_expr(t, x.loc), x.loc)

    def args(self, xs: list[Arg]) -> list[Arg]:
        return [self.arg(x) for x in xs]

    def hidden(self, x: Arg | None) -> Arg | None:
        """*args and **kwargs without annotations are Anys in the body, set from hidden parameters (a tuple[Any, ...]
        and a dict[str, Any])."""
        if x is None or x.annotation is not None:
            return x
        return self.arg(Arg(packed_name(x.name), None, x.loc))

    def returns(self) -> Expr:
        f = self.f
        if f.returns is not None:
            return f.returns
        t = RESULTS.get(f.name, "") if self.is_method else ""
        if t == "":
            t = "None"
            if returns_value(True, f.body):
                t = "Generator"  # (any may be sent to, and delegated to)
            # (a generic function's hints are gone, those of its overloads too, whose bodies say nothing of the result)
            elif returns_value(False, f.body) or any(is_overload(d) for d in f.decorators):
                t = "Any"
        if t == "Any" and len(f.body) > 0:
            # a path past the end of a function that returns values elsewhere returns None
            last = f.body[-1]
            match last.s:
                case Return() | Raise():
                    pass
                case _:
                    self.falls.append(Stmt(Return(none(last.loc)), last.loc))
        match t:
            case "None":
                return none(NO_LOC)
            case "Generator":
                three = Expr(Tuple([any_type(NO_LOC), any_type(NO_LOC), any_type(NO_LOC)]), NO_LOC)
                return Expr(Subscript(name_expr(t, NO_LOC), three), NO_LOC)
            case _:
                return name_expr(t, NO_LOC)

    def rewritten(self) -> FunctionDef:
        f = self.f
        a = f.args
        posonly = self.args(a.posonlyargs)
        args = self.args(a.args)
        if self.is_method and len(posonly) > 0:
            posonly[0] = a.posonlyargs[0]
        elif self.is_method and len(args) > 0:
            args[0] = a.args[0]
        packed = [x for x in (a.vararg, a.kwarg) if x is not None and x.annotation is None]
        more = self.args(a.kwonlyargs)
        given = Arguments(posonly, args, self.hidden(a.vararg), more, a.kw_defaults, self.hidden(a.kwarg), a.defaults)
        returns = self.returns()
        names = [x.name for x in packed]
        declared = to_declare(names + [x.name for x in given.all_args()], f.body)
        declared += [n for n in clause_names(f) if n not in declared]
        body = Loops(names + declared).block(nested(f.body))
        if self.is_method and f.name == "__init__":
            body = fields(self.may_lack, self.methods, self.class_fields, body)
        at = f.body[0].loc if len(f.body) > 0 else NO_LOC
        first = [declaration(x.loc, x.name, name_expr(packed_name(x.name), x.loc)) for x in packed]
        first += [declaration(at, n, name_expr(UNBOUND, at)) for n in declared]
        return FunctionDef(f.name, given, first + body + self.falls, f.decorators, returns, f.type_params, f.is_async)


def nested(ss: list[Stmt]) -> list[Stmt]:
    """The functions and classes inside a block."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case FunctionDef() as f:
                out.append(Stmt(Function(f, False, True, [], []).rewritten(), s.loc))
            case ClassDef() as c:
                out.append(Stmt(class_def(c), s.loc))
            case Match():
                out.append(s)
            case _:
                out.append(map_blocks(nested, s))
    return out


def base_name(x: Expr) -> str:
    match x.e:
        case Name(n) | Attribute(_, n):
            return n
        case _:
            return ""


def is_exception(x: Expr) -> bool:
    name = base_name(x)
    return any(name.endswith(end) for end in EXCEPTIONS)


def named(x: Expr, name: str) -> bool:
    match x.e:
        case Name(n):
            return n == name
        case _:
            return False


def base_init(base: str, ss: list[Stmt]) -> list[Stmt]:
    """Base.__init__(self, ...) as super().__init__(...), where Base is the one base."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case ExprStmt(Expr(e=Call(Expr(e=Attribute(Expr(e=Name(b)) as n, "__init__")) as at, args, kws)) as x) if (
                b == base and len(args) > 0 and named(args[0], "self")
            ):
                above = Expr(Call(name_expr("super", n.loc), [], []), n.loc)
                call = Call(Expr(Attribute(above, "__init__"), at.loc), args[1:], kws)
                out.append(Stmt(ExprStmt(Expr(call, x.loc)), s.loc))
            case If(c, a, orelse):
                out.append(Stmt(If(c, base_init(base, a), base_init(base, orelse)), s.loc))
            case _:
                out.append(s)
    return out


def base_inits(ss: list[Stmt]) -> list[Stmt]:
    """Every class's Base.__init__(self, ...), before BuiltIns, which gives a super() call with *args or **kw what binds
    them."""
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case FunctionDef(name, args, inside, decorators, returns, type_params, is_async):
                f = FunctionDef(name, args, base_inits(inside), decorators, returns, type_params, is_async)
                out.append(Stmt(f, s.loc))
            case ClassDef() as c:
                base = only_base(c)
                body = base_inits(c.body)
                if base != "":
                    body = [above_init(base, t) for t in body]
                out.append(Stmt(ClassDef(c.name, c.bases, c.keywords, body, c.decorators, c.type_params), s.loc))
            case _:
                out.append(map_blocks(base_inits, s))
    return out


def only_base(c: ClassDef) -> str:
    # class C(object): object is every class's base
    bases = [b for b in c.bases if not named(b, "object")]
    if len(bases) == 1:
        match bases[0].e:
            case Name(n):
                return n
            case _:
                pass
    return ""


def above_init(base: str, s: Stmt) -> Stmt:
    match s.s:
        case FunctionDef("__init__" as name, args, inside, decorators, returns, type_params, is_async):
            return Stmt(FunctionDef(name, args, base_init(base, inside), decorators, returns, type_params, is_async), s.loc)
        case _:
            return s


def method_name(s: Stmt) -> str:
    """The name of a def in a class, but a property's; or ""."""
    match s.s:
        case FunctionDef() as f:
            for d in f.decorators:
                match d.e:
                    case Name("property" | "cached_property") | Attribute():
                        return ""
                    case _:
                        pass
            return f.name
        case _:
            return ""


def class_def(c: ClassDef) -> ClassDef:
    # class C(object): object is every class's base
    bases = [b for b in c.bases if not named(b, "object")]
    annotated: list[str] = []
    for s in c.body:
        match s.s:
            case AnnAssign(Expr(e=Name(n))):
                annotated.append(n)
            case _:
                pass
    may_lack = not any(is_exception(b) for b in bases)
    methods = [n for n in [method_name(s) for s in c.body] if n != ""]
    body: list[Stmt] = []
    for s in c.body:
        match s.s:
            case FunctionDef(name, args, inside, decorators, returns, type_params, is_async):
                static = any(named(d, "staticmethod") for d in decorators)
                f = FunctionDef(name, args, inside, decorators, returns, type_params, is_async)
                body.append(Stmt(Function(f, not static, may_lack, methods, annotated).rewritten(), s.loc))
            case ClassDef() as k:
                body.append(Stmt(class_def(k), s.loc))
            case _:
                body.append(s)
    return ClassDef(c.name, bases, c.keywords, body, c.decorators, c.type_params)


# -- class attributes ---------------------------------------------------------------------------------------------------


class Attributes:
    """A value may read the attributes before it (b = a)."""

    def __init__(self, cname: str) -> None:
        self.cname = cname
        self.seen: Names = {}
        self.scope: list[Loc] = []

    def value(self, x: Expr) -> Expr:
        self.scope = class_scope(x)
        return Mapper(self.expr).expr(x)

    def expr(self, x: Expr) -> Expr:
        match x.e:
            case Name(n) if n in self.seen and x.loc in self.scope:
                return name_expr(class_attr(self.cname, n), x.loc)
            case _:
                return x

    def own(self, x: Expr) -> bool:
        """The class's own name in a value (outside a function in it, which runs later)."""
        match x.e:
            case Lambda() | GeneratorExp():
                return False
            case Name(n):
                return n == self.cname and n not in self.seen
            case _:
                return any(self.own(y) for y in children(x))


def is_none(x: Expr) -> bool:
    match x.e:
        case Constant("None"):
            return True
        case _:
            return False


def binds(name: str, s: Stmt) -> bool:
    """Whether a statement of the module's top binds the name."""
    match s.s:
        case FunctionDef() as f:
            return f.name == name
        case ClassDef() as c:
            return c.name == name
        case AnnAssign(Expr(e=Name(n)), _, _, _) if n == name:
            return True
        case Assign([Expr(e=Name(n))], _) if n == name:
            return True
        case Import(names) | ImportFrom(_, names, _):
            return any(a.name == "*" or (a.name if a.asname is None else a.asname) == name for a in names)
        case _:
            return any(any(binds(name, t) for t in b) for b in blocks(s))


def defines_before(s: Stmt, name: str, at: Loc) -> bool:
    match s.s:
        case FunctionDef() as f:
            return f.name == name and (s.loc.line, s.loc.col) < (at.line, at.col)
        case _:
            return False


def inner_classes(ss: list[Stmt], c: ClassDef, l: Loc) -> list[Stmt]:
    """The classes defined inside c (compiler/ocaml/src/syntax/nested.ml), each an attribute too, set after c's statement."""
    end = Loc(l.end_line, l.end_col, l.end_line, l.end_col)
    out: list[Stmt] = []
    for s in ss:
        match s.s:
            case ClassDef(name) if name.rpartition(".")[0] == c.name:
                target = name_expr(class_attr(c.name, name.rpartition(".")[2]), end)
                out.append(Stmt(Assign([target], name_expr(name, end)), end))
            case _:
                pass
    return out


def slots_of(c: ClassDef) -> list[Stmt]:
    """A class's __slots__, which is an attribute, as a statement of its own too: without the names that say nothing of a
    store, and none at all where one is a __dict__. A slot that no method of the class sets is a field that is not set yet."""
    stored: Names = {}
    for s in c.body:
        match s.s:
            case FunctionDef() as f:
                add_all(stored, assigned_fields(False, f.body))
            case AnnAssign(Expr(e=Name(n))):   # a field that the body declares
                stored[n] = True
            case _:
                pass
    out: list[Stmt] = []
    for s in c.body:
        match s.s:
            case Assign([Expr(e=Name("__slots__")) as t], v):
                out.extend(slot_statements(s, t, v, stored))
            case AnnAssign(Expr(e=Name("__slots__")) as t, _, value, _) if value is not None:
                out.extend(slot_statements(s, t, value, stored))
            case _:
                pass
    return out


def slot_statements(s: Stmt, t: Expr, v: Expr, stored: Names) -> list[Stmt]:
    match v.e:
        case Tuple(xs) | List(xs) | Set(xs):
            names = xs
        case _:
            names = [v]
    if any(text_is(x, "__dict__") for x in names):
        return []
    names = [x for x in names if not text_is(x, "__weakref__")]
    out = [Stmt(Assign([t], Expr(Tuple(names), v.loc)), s.loc)]
    for x in names:
        match x.e:
            case Constant("str", text):
                n = text.decode("utf-8", "replace")
                if n not in stored and not n.startswith("__"):
                    out.append(Stmt(AnnAssign(name_expr(n, x.loc), any_type(x.loc), None, True), s.loc))
            case _:
                pass
    return out


def text_is(x: Expr, name: str) -> bool:
    match x.e:
        case Constant("str", text):
            return text == name.encode("utf-8")
        case _:
            return False


def class_attrs(ss: list[Stmt], given: Given) -> list[Stmt]:
    out: list[Stmt] = []
    for i, s in enumerate(ss):
        match s.s:
            # (a Flag's assignments are its members)
            case ClassDef() as c:
                rest: list[Stmt] = []
                after: list[Stmt] = []
                attrs: list[tuple[str, Expr, Loc]] = []
                for t in c.body:
                    match t.s:
                        case Assign([Expr(e=Name(n))], v):
                            if len(n) > 4 and n.startswith("__") and n.endswith("__") and n != "__doc__" and is_none(v):
                                # (looked up as a method it would not be found, and the operation go on without it)
                                what = "in a class (the operation taken away) is not supported yet"
                                raise SourceError(t.loc, f"{n} = None {what}")
                            attrs.append((n, v, t.loc))
                        case _:
                            rest.append(t)
                doc = 1 if len(rest) > 0 and is_doc(rest[0]) else 0   # (a docstring stays the first statement)
                rest = rest[:doc] + slots_of(c) + rest[doc:]
                end = Loc(s.loc.end_line, s.loc.end_col, s.loc.end_line, s.loc.end_col)
                attrs.extend([(n, name_expr(UNBOUND, s.loc), end) for n in given.names(c.name)])
                for n, _, loc in attrs:
                    for t in rest:
                        if defines_before(t, n, loc):
                            what = "a method of the class, given another value in its body is not supported yet"
                            raise SourceError(loc, f"{n}, {what}")
                special: dict[str, bool] = {}
                for n, _, loc in attrs:
                    d = special_def(loc, n)
                    if d is not None:
                        special[n] = True
                        rest.append(d)
                values = Attributes(c.name)
                for n, v, loc in attrs:
                    if values.own(v) and not any(binds(c.name, t) for t in ss[:i]):
                        when = "is bound only when its class statement ends: CPython raises NameError here"
                        raise SourceError(loc, f"{c.name} {when} (set {c.name}.{n} after the class)")
                    after.append(set_attr(given, c.name, n, values.value(v), loc))
                    if n in special:
                        after.append(set_attr(given, c.name, special_attr(n), name_expr(class_attr(c.name, n), loc), loc))
                    values.seen[n] = True
                inner = inner_classes(ss, c, s.loc)
                if len(after) == 0:
                    out.append(s)
                    out.extend(inner)
                    continue
                if len(rest) == 0:
                    rest.append(Stmt(Simple("Pass"), s.loc))
                out.append(Stmt(ClassDef(c.name, c.bases, c.keywords, rest, c.decorators, c.type_params), s.loc))
                out.extend(after)
                out.extend(inner)
            case _:
                out.append(s)
    return out


def set_attr(given: Given, cls: str, n: str, value: Expr, loc: Loc) -> Stmt:
    var = name_expr(class_attr(cls, n), loc)
    if given.is_given(n):
        return Stmt(AnnAssign(var, any_type(loc), value, True), loc)
    return Stmt(Assign([var], value), loc)


# -- the module -----------------------------------------------------------------------------------------------------------


def has_generator(ss: list[Stmt]) -> bool:
    """Whether a function of the module (a method, a nested one) is a generator the rewrite annotates ->
    Generator[Any, Any, Any]."""
    for s in ss:
        match s.s:
            case FunctionDef(body=body, returns=returns):
                if (returns is None and returns_value(True, body)) or has_generator(body):
                    return True
            case ClassDef(body=body):
                if has_generator(body):
                    return True
            case Match():
                pass
            case _:
                if any(has_generator(b) for b in blocks(s)):
                    return True
    return False


def genexp_in(x: Expr) -> bool:
    match x.e:
        case GeneratorExp():
            return True
        case _:
            return any(genexp_in(y) for y in children(x))


def has_genexp(ss: list[Stmt]) -> bool:
    """Whether a generator expression is anywhere in the module: its generator is annotated -> Iterator[Any] too."""
    for s in ss:
        if any(genexp_in(x) for x in own_exprs(s)):
            return True
        match s.s:
            case FunctionDef(body=body) | ClassDef(body=body):
                if has_genexp(body):
                    return True
            case _:
                if any(has_genexp(b) for b in blocks(s)):
                    return True
    return False


def imports(module_name: str, name: str, ss: list[Stmt]) -> bool:
    for s in ss:
        match s.s:
            case ImportFrom(m, names, 0) if m == module_name:
                if any(a.name == name and a.asname is None for a in names):
                    return True
            case _:
                pass
    return False


def written(stem: str, ss: list[Stmt], first: list[Stmt]) -> list[Stmt]:
    """The module's forms that the checker knows by others, before its classes are read."""
    plain = SpecialGetattrs().module(first)
    body = ComputedHandlers(plain).scope({}, OwnMatchArgs().module(plain))
    body = ExceptNames(True, [], body).block(body)
    body = StarredLambdas().block(False, named_factories(body))
    return SubclassHooks(stem).module(BuiltinBases(ss, body).module(body))


def reads_dict(ss: list[Stmt]) -> bool:
    """Whether a module asks for the dict of an object's attributes."""
    found = [False]

    def look(x: Expr) -> Expr:
        match x.e:
            case Name("vars") | Attribute(_, "__dict__") | Constant("str", b"__dict__"):
                found[0] = True
            case _:
                pass
        return x

    map_block(look, ss)
    return found[0]


def module(given_body: list[Stmt], known: list[str], std: bool = False, stem: str = ".") -> list[Stmt]:
    """`known`: the variables a REPL's program has beside those it assigns; `std`: BuiltIns; `stem`: the name of the module's file."""
    asks_vars[0] = reads_dict(given_body)
    ss = DecoratedMethods(stem, given_body).block(given_body)  # (first: such a method is an attribute that the class is given)
    given = Given([] if std else ss)
    first, tuples = named_tuples(ss)
    built_ins = BuiltIns(known, std)
    plain = CachedProperties().module(first if std else written(stem, ss, first))
    plain = UnionAliases(plain).module(plain)
    body = built_ins.module(base_inits(Enums().module(own_built_ins(plain))))
    defaults = Defaults()
    whole = class_attrs(defaults.block([], body, False), given)
    declared = known + [n for n in to_declare([], whole) if n not in known]
    first_values = [] if std else [n for n in built_ins_first(has_first_value, whole) if n in declared]
    if any(n in BUILT_INS for n in first_values) and built_ins.used == 0:
        built_ins.named_late = True
    body = Loops(declared).block(nested(whole))
    # the declarations after the docstring and the imports at the top
    top = 1 if len(body) > 0 and is_doc(body[0]) else 0
    while top < len(body) and is_import(body[top]):
        top += 1
    # at line 0: the REPL compiles a chunk's lines only, and must not set a global again
    at = Loc(0, body[top].loc.col, 0, body[top].loc.end_col) if top < len(body) else NO_LOC
    genexp = has_genexp(whole)
    wanted = [("typing", "Any")]
    if genexp or has_generator(whole):
        wanted.append(("collections.abc", "Iterator"))
        wanted.append(("collections.abc", "Generator"))
    if genexp:
        wanted.append(("collections.abc", "Callable"))
    if defaults.needs_field:
        wanted.append(("dataclasses", "field"))
    out = body[:top]
    out.extend(imported(wanted, whole, at))
    if defaults.needs_field:
        out.append(Stmt(ImportFrom("_dyn_cell", [Alias("field_value", FIELD_VALUE, at)], 0), at))
    out.extend(built_ins.imports())
    if tuples:
        out.extend(imported([("typing", "NamedTuple")], whole, at))
    for n in declared:
        out.append(declaration(at, n, first_value(at, n) if n in first_values else name_expr(UNBOUND, at)))
    return out + body[top:]


def imported(wanted: list[tuple[str, str]], ss: list[Stmt], at: Loc) -> list[Stmt]:
    """The imports of these names the module has not."""
    return [Stmt(ImportFrom(m, [Alias(n, None, at)], 0), at) for m, n in wanted if not imports(m, n, ss)]


def is_import(s: Stmt) -> bool:
    match s.s:
        case Import() | ImportFrom():
            return True
        case _:
            return False
