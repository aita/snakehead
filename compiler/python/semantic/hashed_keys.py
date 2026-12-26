# SPDX-License-Identifier: MIT
"""The types a program hashes, over all its modules (compiler/ocaml/src/semantic/passes.ml): what generic code that makes a dict
key or a set element of its type parameter is given for it (hashed_type_args), and the dataclasses hashed by their fields
(check_hashed), whose generated __eq__ and __repr__ are written too."""

from __future__ import annotations

from dataclasses import dataclass

from hir.hir import (
    Builtin,
    Call,
    CBuiltin,
    CGeneric,
    CGenericMethod,
    Cls,
    Const,
    Expr,
    FieldRec,
    Func,
    GenericRef,
    Meth,
    Param,
    Program,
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
    TFixed,
    TFloat,
    TFrozenSet,
    TInt,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    children,
    find_method,
    generic_of,
    is_exception_class,
    stmt_exprs,
    sub_blocks,
)
from hir.type_names import ty_name
from hir.type_ops import Types, eq_root, generated_eq, generates_eq, hashed_by_fields, is_instance, is_kind, subtree
from semantic.cpp_place import collect_vars
from syntax.pyast import Loc, SourceError


@dataclass(frozen=True)
class Scoped:
    """A generic function or class, and its type parameters."""

    key: str
    names: list[str]


@dataclass(eq=False)
class Given:
    """What a type parameter stands for at a place: the type, the generic code it is written in, the module's file."""

    ty: Ty
    scope: list[Scoped]
    loc: Loc
    file: str


def func_name(f: Func) -> str:
    return f"function {f.module} {f.name} {f.line}"


def meth_name(m: Meth) -> str:
    return f"function {m.cls.module} {m.cls.name}.{m.name} {m.loc[0]}"


def cls_name(c: Cls) -> str:
    return f"class {generic_of(c).module} {generic_of(c).name}"


def has_var(t: Ty) -> bool:
    match t:
        case TVar():
            return True
        case TOptional(_, True) | TUnion(_, True):  # a `T | Any`, asked for whole
            return False
        case TTuple(ts) | TUnion(ts):
            return any(has_var(u) for u in ts)
        case TTupleOf(u) | TOptional(u) | TFrozenSet(u):
            return has_var(u)
        case _:
            return False


class HashedTypes:
    """A type parameter that is a dict key or a set element in a generic function or class must stand for a hashable type
    wherever it is given one. A generic body is checked once, whatever its parameters stand for, so that is followed over
    the whole program, through generic code that gives its own type parameter on, and through the bases of classes. The
    file of the module looked at is in `file`, an error's too."""

    def __init__(self, p: Program) -> None:
        self.p = p
        self.types = Types(p)
        self.file = ""
        self.hashed: dict[tuple[str, str], bool] = {}  # the type parameters hashed
        self.work: list[tuple[str, str]] = []
        self.given: dict[tuple[str, str], list[Given]] = {}
        self.seen: dict[str, list[Ty]] = {}  # the types looked at in each scope

    def key(self, scope: list[Scoped], at: Loc, t: Ty, check: bool) -> None:
        """A key of the type: its type parameters are hashed; a part without one, where the generic code is given it, must
        be hashable."""
        if not has_var(t):
            if check:
                self.types.require_hashable("", at, t)
            return
        match t:
            case TVar(n):
                for s in scope:
                    if n in s.names:
                        if (s.key, n) not in self.hashed:
                            self.hashed[(s.key, n)] = True
                            self.work.append((s.key, n))
                        break
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.key(scope, at, u, check)
            case TTupleOf(u) | TOptional(u) | TFrozenSet(u):
                self.key(scope, at, u, check)
            case _:
                pass

    def give(self, target: str, names: list[str], tys: list[Ty], scope: list[Scoped], at: Loc) -> None:
        if len(names) == len(tys):
            for n, t in zip(names, tys):
                self.given.setdefault((target, n), []).append(Given(t, scope, at, self.file))

    def ty(self, scope: list[Scoped], at: Loc, t: Ty) -> None:
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TNone() | TVar() | TAny():
                return
            case _:
                pass
        met = self.seen.setdefault("|".join([s.key for s in scope]), [])
        if any(u == t for u in met):
            return
        met.append(t)
        match t:
            case TDict(k, _) | TDictView(_, k, _) | TSet(k) | TFrozenSet(k):
                self.key(scope, at, k, False)
            case TClass(i):
                c = self.p.classes[i]
                if c.origin is not None and not c.is_self:
                    self.give(cls_name(c), c.origin.tparams, c.targs, scope, at)
                    if c.base is not None:
                        self.ty(scope, at, TClass(c.base.index))
            case _:
                pass
        for u in self.types.inside_types(t):
            self.ty(scope, at, u)

    def expr(self, scope: list[Scoped], x: Expr) -> None:
        at = Loc(x.line, x.col, x.line, x.col)
        self.ty(scope, at, x.ty)
        match x.e:
            case Call(CGeneric(f, tys), _) | GenericRef(f, tys):
                self.give(func_name(f), f.tparams, tys, scope, at)
            case Call(CGenericMethod(m, tys), _):
                self.give(meth_name(m), m.tparams, tys, scope, at)
            case Call(CBuiltin(Builtin("hash")), [y]):
                self.key(scope, at, y.ty, False)
            case _:
                pass
        for y in children(x):
            self.expr(scope, y)

    def block(self, scope: list[Scoped], body: list[Stmt]) -> None:
        for s in body:
            for x in stmt_exprs(s):
                self.expr(scope, x)
            for b in sub_blocks(s):
                self.block(scope, b)

    def code(self, scope: list[Scoped], at: Loc, params: list[Param], result: Ty, body: list[Stmt]) -> None:
        for q in params:
            self.ty(scope, at, q.ty)
        self.ty(scope, at, result)
        self.block(scope, body)
        for v in collect_vars(body):
            self.ty(scope, Loc(0, 0, 0, 0), v.ty)

    def func(self, scope: list[Scoped], f: Func) -> None:
        self.code(scope, Loc(f.line, f.col, f.line, f.col), f.params, f.result, f.body)

    def cls(self, c: Cls) -> None:
        scope = self.scope_of(c)
        if c.base is not None:
            self.ty(scope, Loc(c.loc[0], c.loc[1], c.loc[0], c.loc[1]), TClass(c.base.index))
        for f in c.fields:
            self.ty(scope, Loc(f.loc[0], f.loc[1], f.loc[0], f.loc[1]), f.ty)
        for m in c.methods:
            own = [Scoped(meth_name(m), m.tparams)] if len(m.tparams) > 0 else []
            self.code(own + scope, Loc(m.loc[0], m.loc[1], m.loc[0], m.loc[1]), m.params, m.result, m.body)

    def scope_of(self, c: Cls) -> list[Scoped]:
        return [Scoped(cls_name(c), c.tparams)] if len(c.tparams) > 0 else []

    def check(self) -> None:
        for m in self.p.modules:
            self.file = m.file
            for item in m.items:
                match item:
                    case Func():
                        self.func([Scoped(func_name(item), item.tparams)] if len(item.tparams) > 0 else [], item)
                    case Cls():
                        self.cls(item)
                    case Const():
                        pass
            for f, outer in zip(m.closures, m.closure_outers):
                self.func([Scoped(func_name(outer), outer.tparams)], f)
            for f, owner in zip(m.method_closures, m.method_closure_classes):
                self.func(self.scope_of(owner), f)
        done = 0
        while done < len(self.work):
            for g in reversed(self.given.get(self.work[done], [])):
                self.file = g.file
                self.key(g.scope, g.loc, g.ty, True)
            done += 1


def hashed_as_cpython(t: Ty) -> bool:
    """Whether the runtime hashes a set's element of the type as CPython does, so that the set's order is CPython's: not a
    plain Enum's member, an IntEnum's or an object."""
    match t:
        case TInt() | TFloat() | TBool() | TStr() | TBytes() | TFixed() | TNone():
            return True
        case TLiteral(u) | TFrozenSet(u):
            return hashed_as_cpython(u)
        case TTuple(ts) | TUnion(ts):
            return all(hashed_as_cpython(u) for u in ts)
        case _:
            return False


class Text:
    """Whether values of a type have a text once every module is checked (Builtins.printable_check), where no type parameter's
    value is asked for; `shown`: the dataclasses whose generated __repr__ it needs."""

    def __init__(self, types: Types) -> None:
        self.types = types
        self.shown: list[Cls] = []

    def field(self, c: Cls, f: FieldRec) -> bool:
        t = self.types.member_type(c, f.ty)
        if isinstance(t, TFixed) or isinstance(t, TVar):
            return True
        # (an Any inside is reported at the class's field; a type parameter is known where the arguments are)
        return self.types.mentions_any(t) or self.types.has_type_var(t) or self.has(t)

    def generated(self, c: Cls) -> bool:
        """The text of the __repr__ a dataclass generates, and of those of the classes below it, which override it."""
        g = generic_of(c)
        if any(k is g for k in self.shown):
            return True  # met on the way: printable if the rest is
        self.shown.append(g)
        for k in subtree(g):
            if k.dataclass and k.drepr and find_method(k, "__repr__") is None:
                for f in generic_of(k).dfields:
                    if f.in_repr and not f.init_var and not self.field(c, f):
                        return False
        return True

    def has(self, t: Ty) -> bool:
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TArray() | TEnum() | TFixed() | TType():
                return True
            case TPlain("exception_type"):
                return True
            case TClass(i):
                c = self.types.cls(i)
                if find_method(c, "__repr__") is not None:
                    return True
                if not c.dataclass:
                    # an ordinary class below a dataclass is printed by the dataclass's __repr__
                    b = c.base
                    return not c.builtin and b is not None and (b.dataclass or not b.builtin) and self.has(TClass(b.index))
                return any(k is generic_of(c) for k in self.shown) or (c.drepr and self.generated(c))
            case TLiteral(u) | TOptional(u) | TList(u) | TTupleOf(u):
                return self.has(u)
            case TTuple(ts):
                return all(self.has(u) for u in ts)
            case TUnion(ts):
                return all(u == TNone() or self.has(u) for u in ts)
            case TDict(k, v) | TDictView(_, k, v):
                return self.has(k) and self.has(v)
            case TSet(u) | TFrozenSet(u):
                return hashed_as_cpython(u)
            case _:
                return False

    def repr_of(self, c: Cls) -> bool:
        return is_exception_class(c) or self.has(TClass(c.index))


class HashedClasses:
    """A dataclass hashed by its fields hashes them as CPython's tuple of them would, which the runtime can do for ints,
    strs, bools, Enums and objects hashed so themselves (a float's nan CPython finds only as the same object)."""

    def __init__(self, p: Program) -> None:
        self.p = p
        self.types = Types(p)
        self.file = ""
        self.seen: dict[int, bool] = {}

    def mark_compared(self, t: Ty) -> None:
        """The generated __eq__s that == on the type runs."""
        match t:
            case TClass(i):
                k = self.types.cls(i)
                if generates_eq(k) and is_instance(k) and not k.compared:
                    k.compared = True
                    for f in generic_of(k).dfields:
                        if not f.init_var:
                            self.mark_compared(self.types.member_type(k, f.ty))
                    self.mark_compared(TClass(generic_of(k).index))
                elif generated_eq(k) is not None:
                    for d in subtree(eq_root(k)):
                        if generates_eq(d) and not d.compared:
                            d.compared = True
                            for f in generic_of(d).dfields:
                                if not f.init_var:
                                    self.mark_compared(f.ty)
            case TList(u) | TTupleOf(u) | TOptional(u) | TDict(_, u) | TSet(u):
                self.mark_compared(u)
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.mark_compared(u)
            case _:
                pass

    def field(self, t: Ty) -> bool:
        """Whether a field of the type can be hashed; the dataclasses it holds are hashed too."""
        match t:
            case TInt() | TStr() | TBool() | TEnum():
                return True
            case TClass(i):
                k = self.types.cls(i)
                if find_method(k, "__hash__") is not None:
                    return True
                if is_kind(k, "named_tuple"):
                    return self.types.hashable(t)
                if generic_of(k).dhash:
                    self.hashed(generic_of(k))
                    return True
                return False
            case TTuple() | TTupleOf() | TUnion() | TOptional():
                if self.types.hashable(t):
                    self.parts(t)
                    return True
                return False
            case _:
                return False

    def parts(self, t: Ty) -> None:
        match t:
            case TClass(i) if hashed_by_fields(self.types.cls(i)):
                self.hashed(generic_of(self.types.cls(i)))
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.parts(u)
            case TTupleOf(u) | TOptional(u):
                self.parts(u)
            case _:
                pass

    def hashed(self, c: Cls) -> None:
        if c.index in self.seen:
            return
        self.seen[c.index] = True
        at = Loc(c.loc[0], c.loc[1], c.loc[0], c.loc[1])
        how = "as a dict key or set element (hashed by its fields) is not supported yet"
        if len(c.subclasses) > 0:
            raise SourceError(at, f"{c.name}, a class with subclasses, {how}")
        if len(c.tparams) > 0:
            raise SourceError(at, f"a generic dataclass {how}")
        c.hashed = True
        for f in generic_of(c).dfields:
            takes_part = f.in_compare if f.in_hash is None else f.in_hash
            if takes_part and not f.init_var and not self.field(f.ty):
                what = f"{c.name} is a dict key or set element, hashed by its fields, but its field {f.name}"
                why = "not supported yet (int, str, bool, Enum and hashable objects are)"
                place = Loc(f.loc[0], f.loc[1], f.loc[0], f.loc[1])
                raise SourceError(place, f"{what} is a {ty_name(self.p, f.ty)}: {why}")
        self.mark_compared(TClass(c.index))
        # a missing key's KeyError shows its repr: generated where it can be
        text = Text(self.types)
        if text.repr_of(c):
            for g in text.shown:
                for k in subtree(g):
                    k.printed = True

    def check(self) -> None:
        for m in self.p.modules:
            for c in m.classes:
                if c.hashed and c.dhash:
                    self.file = m.file
                    self.hashed(c)
