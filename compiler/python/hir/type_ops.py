# SPDX-License-Identifier: MIT
"""Operations on types (compiler/ocaml/src/semantic/types.ml, in part): instances of generic classes, unions, how values of a type
compare and hash, what fits where, Protocols, what an Any holds, and matching types with type parameters to infer. Two
types are equal (Hir.equal_ty) where the values are: a Literal's are in one order.

What the checker's state is in the OCaml is given here: `bounds`, the type parameters in scope, and `inside`, the class
whose body is read. An answer that a class declared later may change (the family of a class hashed by its identity) is of
the classes known: the checker asks again once every module is read."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, replace

from hir.hir import (
    Cls,
    FieldRec,
    Meth,
    Program,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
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
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    find_method,
    generic_of,
    or_none,
    ordered_class,
    subclass,
)
from hir.type_names import is_new_type, ty_name
from syntax.pyast import Loc, SourceError

NONE = TNone()
ANY = TAny()

HASHABLE_KINDS = (
    "int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object by its __hash__ or its "
    "identity, or a union of int, str, bool, None, plain Enums and frozen dataclasses, or of classes that share a base's __eq__"
)


@dataclass(frozen=True)
class Upper:
    """T: Shape."""

    ty: Ty


@dataclass(frozen=True)
class OneOf:
    """T: (int, str)."""

    types: tuple[Ty, ...]


@dataclass(frozen=True)
class Ordered:
    """T: snakehead.types.Ordered, the types sorted() orders."""


TypeBound = Upper | OneOf | Ordered


# -- questions of a class -------------------------------------------------------------------------------------------------


def is_instance(c: Cls) -> bool:
    """An instance of a generic class (not a class's Self)."""
    return c.origin is not None and not c.is_self


def is_kind(c: Cls, kind: str) -> bool:
    return generic_of(c).kind == kind


def writes(c: Cls, name: str) -> bool:
    """Whether the class's own body has the method."""
    return any(m.name == name for m in c.methods)


def of_program(c: Cls | None) -> Cls | None:
    """A base that the program wrote."""
    return None if c is None or c.builtin or c.host else c


def generated_eq(c: Cls) -> Cls | None:
    """The class whose generated __eq__ an object of c has: c, or the nearest class above it that generates one with none
    written on the way (a dataclass made with eq=False, a plain subclass: it inherits it)."""
    g = generic_of(c)
    if writes(g, "__eq__"):
        return None
    if g.dataclass and g.deq:
        return g
    b = of_program(c.base)
    return None if b is None else generated_eq(b)


def generates_eq(c: Cls) -> bool:
    """Whether the class itself has the __eq__ @dataclass generates."""
    g = generic_of(c)
    return g.dataclass and g.deq and not writes(g, "__eq__")


def eq_root(c: Cls) -> Cls:
    """The topmost class above c (or c) with a generated __eq__: the one whose objects it takes."""
    best = generic_of(c)
    k = of_program(best.base)
    while k is not None:
        if generates_eq(k):
            best = k
        k = of_program(k.base)
    return best


def subtree(c: Cls) -> list[Cls]:
    """c and the classes below it."""
    out = [c]
    for d in generic_of(c).subclasses:
        out.extend(subtree(d))
    return out


def eq_dispatches(c: Cls) -> bool:
    """Whether == on a dataclass's static type compares as CPython: no class below it has an __eq__ written there, which the
    generated one would not dispatch to."""
    return all(s is generic_of(c) or not writes(s, "__eq__") for s in subtree(c))


def eq_family(c: Cls) -> Cls | None:
    """The class at the top of c's bases with an __eq__ of its own, which takes an object of that class: what two objects of
    classes below it are compared as, whichever each is of."""
    g = generic_of(c)
    if g.builtin or g.value or g.host or g.kind != "plain" or g.tparams:
        return None
    above = None if g.base is None else eq_family(g.base)
    if above is not None:
        return above
    for m in g.methods:
        if m.name == "__eq__" and len(m.params) == 1 and m.params[0].ty == TClass(g.index):
            return g
    return None


def hashed_by_fields(c: Cls) -> bool:
    """An object hashed and compared by its fields, as @dataclass generates both."""
    written = find_method(c, "__hash__") is not None or find_method(c, "__eq__") is not None
    return generic_of(c).dhash and not written and not is_kind(c, "named_tuple")


def identity_root(c: Cls) -> Cls | None:
    """Of an object hashed and compared by its identity, as CPython does where no class of it has a __hash__ or an __eq__:
    the class at the top of its bases, which has the hash of them all."""
    g = generic_of(c)
    if g.dataclass or g.value or g.builtin or g.host or g.kind != "plain" or writes(g, "__eq__") or writes(g, "__hash__"):
        return None
    return g if g.base is None else identity_root(g.base)


def hash_or_eq_below(c: Cls) -> bool:
    for k in generic_of(c).subclasses:
        if k.dataclass or hash_or_eq_below(k) or writes(k, "__eq__") or writes(k, "__hash__"):
            return True
    return False


def is_host_special(m: Meth) -> bool:
    """A host's operator or conversion, under another name in C++."""
    return m.host and m.name.startswith("__") and m.cpp.split(":")[-1] != m.name


def field_owner(c: Cls, name: str) -> Cls | None:
    """The class that declares a field of c."""
    g = generic_of(c)
    if any(f.name == name for f in g.fields):
        return g
    b = of_program(g.base)
    return None if b is None else field_owner(b, name)


def find_field(c: Cls, name: str) -> FieldRec | None:
    g = generic_of(c)
    for f in g.fields:
        if f.name == name:
            return f
    return None if g.base is None else find_field(g.base, name)


def taken_as(wanted: str, kind: str) -> bool:
    """Whether a parameter of the kind takes what a caller may give one of the kind wanted (their names apart)."""
    if wanted in ("var_args", "var_keywords") or kind in ("var_args", "var_keywords"):
        return wanted == kind
    return kind != "positional_only" if wanted == "keyword_only" else kind != "keyword_only"


def how_taken(kind: str) -> str:
    match kind:
        case "keyword_only":
            return "taken by keyword alone"
        case "positional_only":
            return "taken by position alone"
        case "positional":
            return "taken by position too"
        case _:
            return "one of any number"


def is_property(m: Meth) -> bool:
    return m.is_property or m.user_property


def has_class_value(c: Cls, name: str) -> bool:
    """Whether the class binds the name of a field of its objects too."""
    owner = field_owner(c, name)
    return owner is not None and name in owner.object_values


def seen_from(c: Cls, g: Cls) -> Cls:
    """The class of c's chain that is g or an instance of it: Box[int] for Box, seen from `class IntBox(Box[int])`; g
    itself where there is none."""
    k: Cls | None = c
    while k is not None:
        if generic_of(k) is generic_of(g):
            return k
        k = k.base
    return generic_of(g)


# -- unions -----------------------------------------------------------------------------------------------------------------


def at_most_one(p: Callable[[Ty], bool], ts: tuple[Ty, ...]) -> bool:
    return len([t for t in ts if p(t)]) <= 1


def is_plain(p: Program, t: Ty) -> bool:
    """An int, a str, a bool, None or a plain Enum's member."""
    match t:
        case TInt() | TStr() | TBool() | TNone():
            return True
        case TEnum(i):
            return p.enums[i].kind == "enum"
        case _:
            return False


def literal_key(value: str) -> tuple[int, int, str]:
    """The order of a Literal's values: ints, strs, bools, Enum members (by position)."""
    kind, _, text = value.partition(" ")
    match kind:
        case "int":
            return (0, int(text), "")
        case "str":
            return (1, 0, text)
        case "bool":
            return (2, 1 if text == "True" else 0, "")
        case _:
            return (3, int(text), "")


def base_type(t: Ty) -> Ty:
    match t:
        case TLiteral(b, _):
            return b
        case _:
            return t


def literal_type(base: Ty, values: list[str]) -> Ty:
    """Literal[...] of these values: each once, in one order."""
    once: list[str] = []
    for v in sorted(values, key=literal_key):
        if len(once) == 0 or once[-1] != v:
            once.append(v)
    return TLiteral(base, tuple(once))


def container_kind(t: Ty) -> str:
    match t:
        case TList():
            return "list"
        case TDict():
            return "dict"
        case TSet():
            return "set"
        case TFrozenSet():
            return "frozenset"
        case TTuple() | TTupleOf():
            return "tuple"
        case TFunc():
            return "Callable"
        case _:
            return ""


def maybe_item(t: Ty) -> Ty | None:
    """The T of a `T | Any` (what may be None but seldom is); None: another type."""
    match t:
        case TOptional(u, True):
            return u
        case TUnion(ts, True):
            return ts[0]
        case _:
            return None


def as_held(t: Ty) -> Ty:
    """A `T | Any` as the `T | None` it is held as; another type as it is."""
    match t:
        case TOptional(u, True):
            return TOptional(u)
        case TUnion(ts, True):
            return TUnion(ts)
        case _:
            return t


# -- the operations ----------------------------------------------------------------------------------------------------------


class Types:
    """The operations that make instances of generic classes or read the scope."""

    def __init__(self, p: Program) -> None:
        self.p = p
        self.bounds: dict[str, TypeBound] = {}
        self.inside: Cls | None = None
        self.open_ended = False  # the REPL's program, which has no end: an instance of a generic class is an Any too
        self.instances = [c for c in p.classes if is_instance(c)]
        self.selves: dict[int, Cls] = {generic_of(c).index: c for c in p.classes if c.is_self}

    def cls(self, i: int) -> Cls:
        return self.p.classes[i]

    def bound_of(self, name: str) -> TypeBound | None:
        """The bound or constraints of a type parameter, when it has some."""
        return self.bounds[name] if name in self.bounds else None

    # -- instances of generic classes --

    def add(self, c: Cls) -> Cls:
        self.p.classes.append(c)
        return c

    def instantiate(self, g: Cls, args: list[Ty]) -> Cls:
        """The instance of a generic class at type arguments (Box[int]): one record each. Its base is g's, in the
        instance's arguments (`class Pair[T](Box[list[T]])`: Pair[int]'s is Box[list[int]])."""
        own: list[Ty] = [TVar(n) for n in g.tparams]
        if self.inside is g and own == args:
            return g  # Box[T] in Box itself
        for i in self.instances:
            if i.origin is g and i.targs == args:
                return i
        base = g.base
        if base is not None and base.origin is not None:
            sub = dict(zip(g.tparams, args))
            base = self.instantiate(base.origin, [self.substituted(t, sub) for t in base.targs])
        made = replace(g, index=len(self.p.classes), targs=args, origin=g, base=base, fields=[], methods=[], tparams=[])
        self.instances.append(made)
        return self.add(made)

    def map_type(self, f: Callable[[Ty], Ty], t: Ty) -> Ty:
        """The type with f applied to the types directly inside it."""
        item = maybe_item(t)
        if item is not None:
            return self.maybe(f(item))
        match t:
            case TClass(i):
                c = self.cls(i)
                if c.is_self or c.origin is None:
                    return t
                return TClass(self.instantiate(c.origin, [f(u) for u in c.targs]).index)
            case TList(u):
                return TList(f(u))
            case TArray(u):
                return TArray(f(u))
            case TTupleOf(u):
                return TTupleOf(f(u))
            case TSet(u):
                return TSet(f(u))
            case TFrozenSet(u):
                return TFrozenSet(f(u))
            case TOptional(u):
                return TOptional(f(u))
            case TIter(u):
                return TIter(f(u))
            case TCoro(u):
                return TCoro(f(u))
            case TJob(u):
                return TJob(f(u))
            case TType(u):
                return TType(f(u))
            case TGen(y, s, r):
                return TGen(f(y), f(s), f(r))
            case TDict(k, v):
                return TDict(f(k), f(v))
            case TDictView(w, k, v):
                return TDictView(w, f(k), f(v))
            case TTuple(ts):
                return TTuple(tuple([f(u) for u in ts]))
            case TUnion(ts) if len(ts) == 2 and ts[1] == NONE:
                u = f(ts[0])
                return t if u == ts[0] else or_none(u, not self.is_reference(u))  # (of a type parameter: one flat union)
            case TUnion(ts):
                return TUnion(tuple([f(u) for u in ts]))
            case TFunc(params, r):
                return TFunc(tuple([f(u) for u in params]), f(r))
            case _:
                return t

    def substituted(self, t: Ty, sub: dict[str, Ty]) -> Ty:
        match t:
            case TVar(n):
                return sub.get(n, t)
            case _:
                return self.map_type(lambda u: self.substituted(u, sub), t)

    def self_class(self, c: Cls) -> Cls:
        """typing.Self in c's body: one record, an instance of c deriving from it (so that a Self is a c, and a c is no
        Self), whose fields and methods are c's."""
        g = generic_of(c)
        known = self.selves.get(g.index)
        if known is not None:
            return known
        own: list[Ty] = [TVar(n) for n in g.tparams]
        made = replace(
            g, index=len(self.p.classes), targs=own, origin=g, is_self=True, base=g, fields=[], methods=[], tparams=[]
        )
        self.selves[g.index] = made
        return self.add(made)

    def member_type(self, c: Cls, t: Ty) -> Ty:
        """A type of a generic class's member (a field's, a parameter's) as an instance c has it: its type parameters
        replaced by the instance's type arguments."""
        chain: list[Cls] = []  # c itself, and the generic classes it derives from
        k: Cls | None = c
        while k is not None:
            if is_instance(k):
                chain.append(k)
            k = k.base
        if len(chain) == 0 and not self.mentions_self(t):
            return t
        sub: dict[str, Ty] = {}
        for i in chain:
            for n, a in zip(generic_of(i).tparams, i.targs):
                if n not in sub:
                    sub[n] = a
        return self.as_member(c, chain, sub, t)

    def as_member(self, c: Cls, chain: list[Cls], sub: dict[str, Ty], t: Ty) -> Ty:
        match t:
            case TVar(n):
                return sub.get(n, t)
            case TClass(i):
                d = self.cls(i)
                if d.is_self:
                    return TClass(c.index)  # the class of the object
                if len(d.tparams) > 0:
                    for k in chain:
                        if generic_of(k) is d:
                            return TClass(k.index)  # Box[T] in Box's own members
            case _:
                pass
        return self.map_type(lambda u: self.as_member(c, chain, sub, u), t)

    def inside_types(self, t: Ty) -> list[Ty]:
        match t:
            case TClass(i):
                return self.cls(i).targs
            case TList(u) | TTupleOf(u) | TSet(u) | TFrozenSet(u) | TOptional(u) | TIter(u) | TCoro(u) | TJob(u) | TType(u):
                return [u]
            case TGen(y, s, r):
                return [y, s, r]
            case TDict(k, v) | TDictView(_, k, v):
                return [k, v]
            case TTuple(ts) | TUnion(ts):
                return list(ts)
            case TFunc(params, r):
                return list(params) + [r]
            case _:
                return []

    def mentions_self(self, t: Ty) -> bool:
        match t:
            case TClass(i) if self.cls(i).is_self:
                return True
            case _:
                return any(self.mentions_self(u) for u in self.inside_types(t))

    def has_type_var(self, t: Ty) -> bool:
        match t:
            case TVar():
                return True
            case _:
                return any(self.has_type_var(u) for u in self.inside_types(t))

    def mentions_any(self, t: Ty) -> bool:
        """A list[Any], a tuple holding one."""
        match t:
            case TAny():
                return True
            case TTupleOf() | TFrozenSet() | TDictView() | TType():
                return False
            case _:
                return any(self.mentions_any(u) for u in self.inside_types(t))

    # -- unions --

    def is_reference(self, t: Ty) -> bool:
        """A type whose values are pointers (an object, a generator, a function...): `T | None` of it is a null pointer."""
        match t:
            case TClass(i):
                return not self.cls(i).value
            case TPlain() | TIter() | TGen() | TCoro() | TJob() | TFunc() | TType():
                return True
            case _:
                return False

    def maybe(self, t: Ty) -> Ty:
        """`t | Any`; of a type that is None or may be, that type."""
        match t:
            case TOptional() | TNone():
                return t
            case TUnion(ts):
                members: list[Ty] = [*ts, NONE]
                return t if NONE in ts else TUnion(tuple(members))
            case _:
                return TOptional(t, True) if self.is_reference(t) else TUnion((t, NONE), True)

    def is_cdata(self, t: Ty) -> bool:
        match t:
            case TClass(i):
                return self.cls(i).host and self.cls(i).cpp.startswith("snakehead::ffi::")
            case _:
                return False

    def union(self, at: Loc, members: list[tuple[Loc, Ty]]) -> Ty:
        """A written union: `T | None` of an object type is a TOptional; any other a TUnion of its members in one order.
        Members isinstance could not tell apart are rejected."""
        literals = self.literal_union(members)
        if literals is not None:
            return literals
        self.check_new_types(at, members)
        flat: list[tuple[Loc, Ty]] = []
        for l, t in members:
            match t:
                case TUnion(us):
                    flat.extend([(l, u) for u in us])
                case TOptional(u):
                    flat.append((l, u))
                    flat.append((l, NONE))
                case _:
                    flat.append((l, t))
        ts: list[Ty] = []
        for _, t in flat:
            if t not in ts:
                ts.append(t)
        # Any holds None too: `Any | None` is Any; Any with other members would say nothing more
        if ANY in ts:
            if any(t != ANY and t != NONE for t in ts):
                why = "write Any (it holds any of the members), or the union without Any"
                raise SourceError(at, "a union with Any is not supported: " + why)
            return ANY
        if len(ts) == 1:
            return ts[0]
        if len(ts) == 2 and NONE in ts:
            t = ts[1] if ts[0] == NONE else ts[0]
            if self.is_reference(t):
                return TOptional(t)
            match t:
                case TVar():
                    return TUnion((t, NONE))
                case _:
                    pass
        for l, t in flat:
            match t:
                case TVar(n) if len(self.constraints_of(n)) > 0:
                    pass
                case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TNone() | TClass() | TEnum():
                    pass
                case TLiteral():  # (a NewType's: the others are refused above)
                    pass
                case _ if container_kind(t) != "":
                    pass
                case _:
                    raise SourceError(l, f"a {ty_name(self.p, t)} in a union is not supported yet")
        for i, a in enumerate(ts):
            for j, b in enumerate(ts):
                if i != j:
                    self.check_apart(at, a, b)
        for t in ts:
            match t:
                case TVar(n) if len(self.constraints_of(n)) > 0:
                    return self.constrained_union(at, ts, n, self.constraints_of(n))
                case _:
                    pass
        named = [(1 if t == NONE else 0, ty_name(self.p, t), i) for i, t in enumerate(ts)]
        return TUnion(tuple([ts[x[2]] for x in sorted(named)]))

    def constraints_of(self, name: str) -> list[Ty]:
        match self.bound_of(name):
            case OneOf(ts):
                return list(ts)
            case _:
                return []

    def constrained_union(self, at: Loc, ts: list[Ty], name: str, constraints: list[Ty]) -> Ty:
        """A constrained type parameter beside other members (`S | Pattern[S]`): its place among them is that of its
        constraints, the same for each. Each constraint must be a member the others can be told from."""
        first: list[Ty] = []
        for c in constraints:
            placed: list[Ty] = []
            u = self.union(at, [(at, self.substituted(t, {name: c})) for t in ts])
            match u:
                case TUnion(us) if len(us) == len(ts):
                    for m in us:
                        placed.append([t for t in ts if self.substituted(t, {name: c}) == m][0])
                case _:
                    others = ", ".join([ty_name(self.p, t) for t in ts if t != TVar(name)])
                    what = f"{name} in a union with {others}: for {name} = {ty_name(self.p, c)} it is {ty_name(self.p, u)}"
                    raise SourceError(at, what + ", a union of fewer members, which is not supported yet")
            if len(first) == 0:
                first = placed
            elif first != placed:
                what = f"a union of {name} with these members is not supported yet"
                raise SourceError(at, what + f": its members' order differs with the constraint {name} stands for")
        return TUnion(tuple(first))

    def literal_union(self, members: list[tuple[Loc, Ty]]) -> Ty | None:
        """Literal['a'] | Literal['b'] is Literal['a', 'b']; a typing.NewType's stands beside other types."""
        values: list[str] = []
        base: Ty = NONE
        n = 0
        same = True
        for _, t in members:
            match t:
                case TLiteral(b, vs):
                    if n == 0:
                        base = b
                    same = same and b == base
                    values.extend(list(vs))
                    n += 1
                case _:
                    pass
        if n > 0 and n == len(members) and same:
            return literal_type(base, values)
        for l, t in members:
            match t:
                case TLiteral(_, vs) if not all(is_new_type(v) for v in vs):
                    what = "a Literal in a union with other types is not supported yet (a union of Literals of one type is)"
                    raise SourceError(l, what)
                case _:
                    pass
        return None

    def check_new_types(self, at: Loc, members: list[tuple[Loc, Ty]]) -> None:
        """A typing.NewType beside its base, or beside another of that base: one type when the program runs."""
        bases = [base_type(t) for _, t in members]
        for _, t in members:
            match t:
                case TLiteral(b, _) if bases.count(b) > 1:
                    what = "a union of a NewType with its base, or with another of that base beside other types, is not supported yet"
                    raise SourceError(at, what + ": they are one type when the program runs")
                case _:
                    pass

    def check_apart(self, at: Loc, a: Ty, b: Ty) -> None:
        match a, b:
            case TClass(i), TClass(j) if subclass(self.cls(i), self.cls(j)):
                what = f"{self.cls(i).name} derives from {self.cls(j).name}"
                raise SourceError(at, what + ": isinstance could not tell them apart in a union")
            case TBool(), TInt():
                raise SourceError(at, "bool derives from int: isinstance could not tell them apart in a union")
            case _:
                pass
        if self.is_cdata(a) and self.is_cdata(b):
            what = f"{ty_name(self.p, a)} and {ty_name(self.p, b)} in a union"
            raise SourceError(at, what + ': isinstance could not tell two cdata apart (a "void *" takes any pointer)')
        kind = container_kind(a)
        if kind != "" and kind == container_kind(b):
            raise SourceError(at, f"two {kind} types in a union: isinstance could not tell them apart")

    # -- comparing and hashing --

    def may_be_object(self, name: str) -> bool:
        """Whether a type parameter may stand for a class: one without a bound, or bounded by a class."""
        match self.bound_of(name):
            case None:
                return True
            case Upper(t):
                return is_class(t)
            case OneOf(ts):
                return any(is_class(t) for t in ts)
            case Ordered():
                return False

    def compared_by_eq(self, t: Ty) -> bool:
        """A type whose == CPython takes from an __eq__ (a dataclass's or a class's own), where the generated code would
        compare objects by identity; and a container, compared item by item."""
        match t:
            case TClass(i):
                c = self.cls(i)
                # (a Protocol's value: the object it was made from, which may have one)
                return c.kind == "protocol" or c.dataclass or generated_eq(c) is not None or find_method(c, "__eq__") is not None
            case TVar(n):
                return self.may_be_object(n)
            case TTuple(ts):
                return any(self.compared_by_eq(u) for u in ts)
            case TUnion(ts):
                return not self.members_apart(ts) or any(self.compared_by_eq(u) for u in ts)
            case TOptional(u):
                return self.compared_by_eq(u)
            case TList() | TTupleOf() | TDict() | TSet() | TFrozenSet():
                return True
            case _:
                return False

    def own_eq(self, t: Ty) -> bool:
        """Whether comparing it may call a class's own __eq__, which may do anything."""
        match t:
            case TClass(i):
                return self.cls(i).kind == "protocol" or find_method(self.cls(i), "__eq__") is not None
            case TVar(n):
                return self.may_be_object(n)
            case TTuple() | TUnion() | TOptional() | TList() | TTupleOf() | TSet() | TFrozenSet() | TDict():
                return any(self.own_eq(u) for u in self.inside_types(t))
            case _:
                return False

    def union_eq_ok(self, ts: tuple[Ty, ...]) -> bool:
        """A union == compares as CPython does: members apart, or those that the runtime's py_eq compares (a float beside
        an int or a bool, a bytearray beside bytes)."""
        number = TInt() in ts or TBool() in ts
        text = TBytes() in ts
        return self.members_apart(tuple([t for t in ts if not (t == TFloat() and number or t == TByteArray() and text)]))

    def members_apart(self, ts: tuple[Ty, ...]) -> bool:
        """Whether no value of one member of a union equals a value of another (1 == 1.0, True == 1, an IntEnum member
        equals its int, a StrEnum member its str), so that == compares the member held."""
        return (
            at_most_one(self.is_number, ts)
            and at_most_one(self.is_text, ts)
            and at_most_one(self.is_tuple, ts)
            and at_most_one(lambda t: container_kind(t) == "set" or container_kind(t) == "frozenset", ts)
            and at_most_one(lambda t: t == TBytes() or t == TByteArray(), ts)
        )

    def is_number(self, t: Ty) -> bool:
        match t:
            case TInt() | TFloat() | TBool() | TFixed():
                return True
            case TEnum(i):
                kind = self.p.enums[i].kind
                return kind == "int_enum" or kind == "int_flag"
            case _:
                return False

    def is_text(self, t: Ty) -> bool:
        match t:
            case TStr():
                return True
            case TEnum(i):
                return self.p.enums[i].kind == "str_enum"
            case _:
                return False

    def is_tuple(self, t: Ty) -> bool:
        """(A NamedTuple equals the tuple of its fields, and another NamedTuple of equal ones.)"""
        match t:
            case TTuple() | TTupleOf():
                return True
            case TClass(i):
                return is_kind(self.cls(i), "named_tuple")
            case _:
                return False

    def hashable(self, t: Ty) -> bool:
        """What can be a dict key or a set element yet: values whose CPython equality is what the runtime compares; a tuple
        of them too, nested or not; an object by its own __hash__ (and __eq__); a union of members no value of one compares
        equal to a value of another."""
        match t:
            case TInt() | TFloat() | TStr() | TBytes() | TBool() | TEnum() | TFixed():
                return True
            case TLiteral(b, _):
                return self.hashable(b)
            case TTuple(ts):
                return all(self.hashable_item(u) for u in ts)
            case TTupleOf(u):
                return self.hashable_item(u)
            case TFrozenSet():
                return True  # its elements are hashable already
            case TClass(i):
                c = self.cls(i)
                if is_kind(c, "named_tuple"):  # by its fields, as a tuple
                    return all(self.hashable_field(self.member_type(c, f.ty)) for f in generic_of(c).fields)
                return find_method(c, "__hash__") is not None or identity_root(c) is not None or generic_of(c).dhash
            case TUnion(ts):  # of plain values and of frozen dataclasses, each hashed by its fields; or of one family's classes
                return all(self.by_fields(u) or is_plain(self.p, u) for u in ts) or self.of_family(ts)
            case TOptional(u):
                return self.by_fields(u)
            case _:
                return False

    def of_family(self, ts: tuple[Ty, ...]) -> bool:
        """Members that are all classes below one with an __eq__, each with a __hash__."""
        family: Cls | None = None
        for t in ts:
            match t:
                case TClass(i):
                    c = self.cls(i)
                    k = eq_family(c)
                    if k is None or (family is not None and family is not k) or find_method(c, "__hash__") is None:
                        return False
                    family = k
                case _:
                    return False
        return family is not None

    def by_fields(self, t: Ty) -> bool:
        match t:
            case TClass(i):
                return hashed_by_fields(self.cls(i))
            case _:
                return False

    def hashable_item(self, t: Ty) -> bool:
        match t:
            case TTuple() | TTupleOf() | TUnion() | TOptional():
                return self.hashable(t)
            case TInt() | TFloat() | TStr() | TBool() | TEnum() | TFixed():
                return True
            case _:
                return self.by_fields(t)

    def hashable_field(self, t: Ty) -> bool:
        match t:
            case TInt() | TFloat() | TStr() | TBool() | TEnum():
                return True
            case TLiteral(b, _):
                return self.hashable_field(b)
            case _:
                return False

    def require_hashable(self, what: str, at: Loc, t: Ty) -> None:
        """The type as a dict key ("key"), a set element ("element") or either (""): an error where it cannot be one yet.
        (A type parameter can be one in a generic function: it is checked where that is called.)"""
        self.mark_hashed(at, t)
        match t:
            case TVar():
                return
            case TClass(i):
                c = self.cls(i)
                eq = find_method(c, "__eq__")
                if eq is not None and is_host_special(eq) and find_method(c, "__hash__") is None:
                    why = "the host class has an __eq__ and no __hash__"
                    raise SourceError(at, f"a {c.name} is unhashable (CPython: TypeError: unhashable type: '{c.name}'): {why}")
            case _:
                pass
        if self.hashable(t):
            return
        match what:
            case "key":
                raise SourceError(at, f"dict keys must be {HASHABLE_KINDS} yet")
            case "element":
                raise SourceError(at, f"set elements must be {HASHABLE_KINDS} yet")
            case _:
                here = f"(here {ty_name(self.p, t)})"
                raise SourceError(at, f"dict keys and set elements must be {HASHABLE_KINDS} yet {here}")

    def mark_hashed(self, at: Loc, t: Ty) -> None:
        """The classes whose hash is generated."""
        match t:
            case TClass(i):
                c = self.cls(i)
                if find_method(c, "__hash__") is not None:
                    return
                if generic_of(c).dhash:
                    generic_of(c).hashed = True
                    return
                root = identity_root(c)
                if root is None:
                    return
                root.hashed = True
                if hash_or_eq_below(root):
                    what = f"{c.name} as a dict key or a set element, by its identity, is not supported yet"
                    why = "where a class of the same family has a __hash__ or an __eq__"
                    raise SourceError(at, f"{what} {why}: write them in {root.name}")
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.mark_hashed(at, u)
            case TTupleOf(u) | TOptional(u):
                self.mark_hashed(at, u)
            case _:
                pass

    # -- what fits where --

    def assignable(self, target: Ty, t: Ty) -> bool:
        """Whether a value of type t may be stored where a target is expected as it is."""
        if target == t:
            return True
        match target, t:
            case TOptional(), TNone():
                return True
            case TOptional(a), TOptional(b):
                return self.assignable(a, b)  # Sub | None where Base | None
            case TOptional(a), _:
                return self.assignable(a, t)
            case TClass(d), TClass(c):
                return subclass(self.cls(c), self.cls(d))
            case TType(TClass(d)), TType(TClass(c)):
                return subclass(self.cls(c), self.cls(d))
            case TType(TClass(d)), TType(TVar(n)):
                match self.bound_of(n):
                    case Upper(TClass(c)):
                        return subclass(self.cls(c), self.cls(d))
                    case _:
                        return False
            case TType(TAny()), TType():
                return True
            case TIter(a), TGen(y, _, _):
                return a == y  # a generator is an iterator
            case TPlain("exception_type"), TType(TClass(c)):
                # an exception class's type object where a type[BaseException] is expected
                root = self.cls(c)
                while root.base is not None:
                    root = root.base
                return root.builtin and root.name == "BaseException"
            case TLiteral(a, values), TLiteral(b, given):
                return a == b and all(v in values for v in given)
            case _, TLiteral(b, _):
                return target == b  # Literal['a'] where a str is expected
            case _:
                return False

    def member_of_union(self, target: Ty, t: Ty) -> bool:
        """Whether a value of type t is stored in the union as it is: a member's value (or a subclass's), or a union of some
        of the members."""
        match target, t:
            case TUnion(ts), TUnion(us):
                return all(any(self.assignable(m, u) for m in ts) for u in us)
            case TUnion(ts), _:
                return any(self.assignable(m, t) for m in ts)
            case _:
                return False

    def conform_error(self, c: Cls, proto: Cls) -> str:
        """Why the class does not conform to the Protocol ("" when it does): every attribute of the Protocol is one of the
        class's of the same type (mypy's invariance), every method one of the class's taking the same types and giving the
        same type (or a subclass of a class). Each check that passes makes the class's methods implementations of the
        Protocol's, which a call through it may run. (The fields of the class are known: the checker finds them first.)"""
        if c is proto:
            return ""
        if c.value:
            what = "is a value struct (a frozen dataclass or NamedTuple of values), which cannot be used as a Protocol yet"
            return f"{c.name} {what}"
        if c.host or c.builtin:
            return f"{c.name} is a host or built-in class, which cannot be used as a Protocol yet"
        for f in proto.fields:
            why = self.field_error(c, proto, f)
            if why != "":
                return why
        for m in proto.methods:
            why = self.method_error(c, proto, m)
            if why != "":
                return why
        for m in proto.methods:
            own = find_method(c, m.name)
            m.is_virtual = True
            if own is not None and not any(o is own for o in m.overrides):
                m.overrides.append(own)
        return ""

    def field_error(self, c: Cls, proto: Cls, f: FieldRec) -> str:
        own = find_field(c, f.name)
        if own is None:
            given = find_method(c, f.name)
            if given is not None and is_property(given):
                return (
                    f"its {f.name} is a property, where {proto.name}'s is an attribute, which can be assigned too "
                    f"(declare it in {proto.name} as a property to read it only)"
                )
            return f"it has no attribute {f.name}"
        if has_class_value(c, f.name):
            return f"its attribute {f.name} is the class's where the object has none, which is not supported yet"
        t = self.member_type(c, own.ty)
        if t == f.ty:
            return ""
        names = (ty_name(self.p, t), ty_name(self.p, f.ty))
        return f"its attribute {f.name} is of type {names[0]}, where {proto.name}'s is of type {names[1]}"

    def property_error(self, c: Cls, proto: Cls, m: Meth) -> str:
        """A property of the Protocol, which is only read: a property of the class or a field gives it, of its type or of a
        class below it (an object where one or None is expected too)."""
        own = find_method(c, m.name)
        held = find_field(c, m.name)
        if own is not None and not is_property(own):
            return f"its {m.name} is a method, where {proto.name}'s is a property"
        if own is None and held is not None and has_class_value(c, m.name):
            return f"its attribute {m.name} is the class's where the object has none, which is not supported yet"
        if own is None and held is None:
            return f"it has no attribute {m.name}"
        t = self.member_type(c, own.result if own is not None else held.ty if held is not None else m.result)
        if self.read_as(m.result, t):
            return ""
        what = "property" if own is not None else "attribute"
        names = (ty_name(self.p, t), ty_name(self.p, m.result))
        return f"its {what} {m.name} is of type {names[0]}, where {proto.name}'s is of type {names[1]}"

    def read_as(self, wanted: Ty, t: Ty) -> bool:
        if t == wanted or self.narrower(wanted, t):
            return True
        match wanted, t:
            case (TOptional(TClass() as b), TOptional(TClass() as d)) | (TOptional(TClass() as b), (TClass() as d)):
                return b == d or self.narrower(b, d)
            case _:
                return False

    def method_error(self, c: Cls, proto: Cls, m: Meth) -> str:
        if is_property(m):
            return self.property_error(c, proto, m)
        own = find_method(c, m.name)
        if own is None:
            return f"it has no method {m.name}"
        params = [self.member_type(c, q.ty) for q in own.params]
        result = self.member_type(c, own.result)
        wanted = [q.ty for q in m.params]
        if len(params) == len(wanted):
            for q, r in zip(m.params, own.params):
                if not taken_as(q.kind, r.kind):
                    how = (how_taken(r.kind), how_taken(q.kind))
                    return f"the parameter {r.name} of its method {m.name} is {how[0]}, where {proto.name}'s {q.name} is {how[1]}"
        if params == wanted and not is_property(own) and (result == m.result or self.narrower(m.result, result)):
            for q, r in zip(m.params, own.params):
                if q.default is not None and r.default is None:
                    return f"the parameter {r.name} of its method {m.name} has no default value, where {proto.name}'s {q.name} has one"
            return ""
        mine = self.signature(params, result)
        return f"its method {m.name} is {mine}, where {proto.name}'s is {self.signature(wanted, m.result)}"

    def narrower(self, wanted: Ty, result: Ty) -> bool:
        match wanted, result:
            case TClass(b), TClass(d):
                return not is_kind(self.cls(b), "protocol") and subclass(self.cls(d), self.cls(b))
            case _:
                return False

    def signature(self, params: list[Ty], result: Ty) -> str:
        return f"({', '.join([ty_name(self.p, t) for t in params])}) -> {ty_name(self.p, result)}"

    def class_of(self, t: Ty) -> Cls | None:
        """The class a value of the type is, for a conformance check: a class, or a type parameter's class bound."""
        match t:
            case TClass(i):
                return self.cls(i)
            case TVar(n):
                match self.bound_of(n):
                    case Upper(TClass(i)):
                        return self.cls(i)
                    case _:
                        return None
            case _:
                return None

    def ordered(self, t: Ty) -> bool:
        """The built-in types snakehead.types.Ordered admits (of the classes, satisfies): those sorted() orders without a
        key, as CPython does."""
        match t:
            case TInt() | TFloat() | TStr() | TBool() | TFixed():
                return True
            case TLiteral(b, _):
                return b == TInt() or b == TFloat() or b == TStr()
            case TTuple(ts):
                return all(u == TInt() or u == TFloat() or u == TStr() or u == TBool() for u in ts)
            case _:
                return False

    def satisfies(self, t: Ty, b: TypeBound) -> bool:
        """Whether a type a call binds a type parameter to meets its bound or constraints: a subclass of a class bound;
        exactly int, float, str or bool for those (a bool for `T: int` would be a C++ bool where the body computes with
        ints); one of the constraints. A type parameter of the caller meets them through its own."""
        match t:
            case TVar(n):
                match self.bound_of(n):
                    case None:
                        return False
                    case Upper(u):
                        return self.satisfies(u, b)
                    case OneOf(ts):
                        return all(self.satisfies(u, b) for u in ts)
                    case Ordered():
                        return b == Ordered()
            case _:
                pass
        match b:
            case Ordered():
                return self.ordered(t) or (isinstance(t, TClass) and ordered_class(self.p, self.cls(t.cls)))
            case OneOf(ts):
                return t in ts
            case Upper(u):
                match t, u:
                    case TClass(i), TClass(j):
                        d = self.cls(j)
                        if is_kind(d, "protocol"):
                            return self.conform_error(self.cls(i), d) == ""
                        return subclass(self.cls(i), d)
                    case _:
                        return t == u

    # -- Any --

    def boxed_value(self, c: Cls) -> bool:
        """A value class of a program with dynamic code: its values go into an Any in a box, a copy."""
        return any(m.dynamic for m in self.p.modules) and not (c.tparams or c.targs or c.builtin or c.host)

    def has_twin(self, i: int) -> bool:
        """Whether dynamic code has a class of its own for the Enum, in the module made beside the Enum's
        (compiler/ocaml/src/semantic/enum_twins.ml)."""
        e = self.p.enums[i]
        k = e.module.rfind(".") + 1
        twin = e.module[:k] + "_dyn_enums_" + e.module[k:].lstrip("_")
        return any(c.name == e.name and c.module == twin for c in self.p.classes)

    def class_unboxable(self, c: Cls) -> str:
        if is_kind(c, "protocol"):
            what = "is a Protocol, whose values are not held as objects of their own class (a stored one is a wrapper)"
            return f"{c.name} {what}: isinstance() could not give them back"
        if is_kind(c, "typed_dict"):
            what = "is a TypedDict: a dict at run time in CPython, where isinstance(x, dict) holds"
            return f"{c.name} {what}, but an object of its own type here"
        if c.value and not self.boxed_value(c):
            what = "is a value (a frozen dataclass or a NamedTuple whose fields are all values)"
            return f"{c.name} {what}, a C++ value without a type of its own"
        if (is_instance(c) or len(c.tparams) > 0) and not self.open_ended:
            return "an instance of a generic class could not be narrowed back (isinstance names no type arguments)"
        return "a host class's object as Any is not supported yet" if c.host else ""

    def unboxable(self, t: Ty) -> str:
        """What a box holds: None, a bool, an int, a float, a str, a list[Any], a dict[str, Any], or an object of a
        (non-generic, script) class. Why a value of another type could not be narrowed back to its type; "": it can."""
        item = maybe_item(t)
        if item is not None:
            return self.unboxable(item)
        match t:
            case TNone() | TBool() | TInt() | TFloat() | TStr() | TBytes() | TByteArray() | TAny():
                return ""
            case TArray() if any(m.dynamic for m in self.p.modules):
                return ""
            case TPlain("traceback") | TOptional(TPlain("traceback")) if any(m.dynamic for m in self.p.modules):
                return ""
            case TList(TAny()) | TDict(TStr(), TAny()):
                return ""
            case TTupleOf(u):
                return self.unboxable(u)  # isinstance(x, tuple) narrows to tuple[Any, ...]
            case TLiteral(b, _):
                return self.unboxable(b)
            case TVar(n) if n in self.p.protocols:
                return self.class_unboxable(self.p.protocols[n])  # a Protocol parameter
            case TList():
                only = "only a list[Any] can be stored as Any (isinstance(x, list) narrows to list[Any])"
                return only + ": build the list as a list[Any]"
            case TDict():
                only = "only a dict[str, Any] can be stored as Any (isinstance(x, dict) narrows to dict[str, Any])"
                return only + ": build the dict as a dict[str, Any]"
            case TClass(i) | TOptional(TClass(i)):
                return self.class_unboxable(self.cls(i))
            case TType() | TOptional(TType()):
                return ""  # a type object
            case TUnion(ts) | TTuple(ts):
                for u in ts:
                    why = self.unboxable(u)
                    if why != "":
                        return why
                return ""
            case TEnum(i) if self.has_twin(i):
                return ""  # the member of its twin
            case _:
                can = "(None, bool, int, float, str, bytes, bytearray, tuples of those, list[Any], dict[str, Any] and objects of classes can)"
                return f"a {ty_name(self.p, t)} cannot be stored as Any yet {can}"

    def any_reads_as(self, t: Ty) -> bool:
        """Whether an Any can be read back as the type with its tag checked, as a narrowed one is."""
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray():
                return True
            case TList(TAny()) | TDict(TStr(), TAny()):
                return True
            case TTupleOf(TAny()):
                return True
            case TClass():
                return self.unboxable(t) == ""
            case _:
                return False

    # -- dynamic code --

    def dyn_tuple_item(self, t: Ty) -> bool:
        """A field of a typed tuple that dynamic code boxes."""
        match t:
            case TTupleOf(TAny()):
                return True
            case TTuple(ts):
                return all(self.dyn_tuple_item(u) for u in ts)
            case TList(u):
                return self.unboxable(u) == ""
            case TOptional(u):
                return self.dyn_tuple_item(u)
            case _:
                return self.unboxable(t) == ""

    def table_part(self, t: Ty) -> bool:
        match t:
            case TList(u):
                return self.dyn_tuple_item(t) or self.dyn_tuple_item(u) or self.table(u)
            case _:
                return self.dyn_tuple_item(t) or self.table(t)

    def table(self, t: Ty) -> bool:
        """A typed dict or set that dynamic code takes by reference: its keys and values are what it reads."""
        match t:
            case TDict(TStr(), TAny()):  # (dynamic code's own)
                return False
            case TDict(k, v):
                return self.table_part(k) and self.table_part(v)
            case TSet(u) | TFrozenSet(u):
                return self.table_part(u)
            case _:
                return False

    def dyn_reads_as(self, t: Ty) -> bool:
        """Whether an Any of dynamic code is read as the type where one is expected, checked when it runs."""
        match t:
            case TAny():
                return True
            case TOptional(u):
                return self.dyn_reads_as(u)
            case TList(TList() | TDict() | TOptional()):
                return False
            case TList(u):
                return self.dyn_reads_as(u)  # a copy
            case TFunc(params, r):
                # a function or an iterator of dynamic code takes and gives Anys, which typed code would read as its own
                # types' values
                return all(u == ANY for u in params) and (r == ANY or r == NONE)
            case TIter(u) | TGen(u, _, _):
                return u == ANY
            case TTuple(ts):
                return all(self.dyn_reads_as(u) for u in ts)  # a copy
            case TDict(k, v) if self.table(t):
                return self.dyn_reads_as(k) and self.dyn_reads_as(v)
            case TSet(u) | TFrozenSet(u):
                return self.table(t) and self.dyn_reads_as(u)
            case TUnion(ts):
                return all(self.dyn_union_member(u) for u in ts)
            case TArray():
                return True
            case TPlain("traceback"):
                return self.unboxable(t) == ""
            case _:
                return self.dyn_union_member(t)

    def dyn_union_member(self, t: Ty) -> bool:
        """A member of a union an Any is read as: a type its value tells."""
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TNone():
                return True
            case TList(TAny()) | TTupleOf(TAny()) | TDict(TStr(), TAny()):
                return True
            case TClass() | TEnum():
                return self.unboxable(t) == ""
            case _:
                return False

    def immutable(self, t: Ty) -> bool:
        """Values that no copy tells apart: a deep copy leaves a field of them as it is."""
        match t:
            case (
                TInt() | TFloat() | TBool() | TStr() | TNone() | TBytes() | TEnum() | TFixed() | TLiteral() | TFunc() | TType()
            ):
                return True
            case TTuple(ts) | TUnion(ts):
                return all(self.immutable(u) for u in ts)
            case TTupleOf(u) | TOptional(u) | TFrozenSet(u):
                return self.immutable(u)
            case _:
                return False

    def deep_copied(self, t: Ty) -> bool:
        """Whether copy.deepcopy copies a field of the type: dynamic code reads it and writes it back."""
        if self.has_type_var(t) or self.immutable(t):
            return True
        match t:
            case TAny() | TByteArray() | TArray() | TList(TAny()) | TTupleOf(TAny()) | TDict(TStr(), TAny()):
                return True
            case TClass() | TOptional(TClass()):
                return self.unboxable(t) == ""
            case TList(TList() | TDict() | TOptional() | TUnion()):
                return False
            case TList(u):
                return self.dyn_reads_as(u) and self.deep_copied(u)
            case TTuple(ts):
                return all(self.deep_copied(u) for u in ts)
            case TUnion():
                return self.dyn_reads_as(t)
            case _:
                return False


def is_class(t: Ty) -> bool:
    match t:
        case TClass():
            return True
        case _:
            return False


class Unifier:
    """A type with type parameters to infer matched against another: what the parameters are bound to is `bind`'s, and
    where the two differ otherwise, `leaf`'s. Instances of a generic class match by their type arguments, and the class
    itself (in its own methods) by its own type parameters."""

    def __init__(
        self, types: Types, unknown: Callable[[str], bool], bind: Callable[[str, Ty], None], leaf: Callable[[Ty, Ty], None]
    ) -> None:
        self.types = types
        self.unknown = unknown
        self.bind = bind
        self.leaf = leaf

    def unify(self, p: Ty, t: Ty) -> None:
        match p, t:
            case TVar(n), _ if self.asks(n):
                bind = self.bind
                bind(n, t)
                return
            case _:
                pass
        a, b = maybe_item(p), maybe_item(t)
        if a is not None and b is not None:
            self.unify(a, b)
        elif (a is not None or b is not None) and p == t:
            leaf = self.leaf
            leaf(p, t)
        elif a is not None or b is not None:
            types = self.types
            self.unify(as_held(p) if a is not None else as_held(types.maybe(p)), as_held(t))
        else:
            self.apart(p, t)

    def apart(self, p: Ty, t: Ty) -> None:
        match p, t:
            case (
                (TList(a), TList(b))
                | (TTupleOf(a), TTupleOf(b))
                | (TSet(a), TSet(b))
                | (TFrozenSet(a), TFrozenSet(b))
                | (TOptional(a), TOptional(b))
                | (TIter(a), TIter(b) | TGen(b))
                | (TJob(a), TJob(b))
                | (TType(a), TType(b))
            ):
                self.unify(a, b)
            case TDict(a, c), TDict(b, d):
                self.unify(a, b)
                self.unify(c, d)
            case TDictView(w, a, c), TDictView(v, b, d) if w == v:
                self.unify(a, b)
                self.unify(c, d)
            case (TTuple(xs), TTuple(ys)) | (TUnion(xs), TUnion(ys)) if len(xs) == len(ys):
                self.each(list(xs), list(ys))
            case TFunc(xs, r), TFunc(ys, s) if len(xs) == len(ys):
                self.each(list(xs), list(ys))
                self.unify(r, s)
            case TClass(i), TClass(j):
                self.classes(self.types.cls(i), self.types.cls(j), p, t)
            case _:
                leaf = self.leaf
                leaf(p, t)

    def asks(self, name: str) -> bool:
        unknown = self.unknown
        return unknown(name)

    def each(self, xs: list[Ty], ys: list[Ty]) -> None:
        for x, y in zip(xs, ys):
            self.unify(x, y)

    def classes(self, c: Cls, d: Cls, p: Ty, t: Ty) -> None:
        g = c.origin
        if g is not None:
            if generic_of(d) is g and len(c.targs) == len(d.targs):
                self.each(c.targs, d.targs)
                return
            if d is g:
                own: list[Ty] = [TVar(n) for n in g.tparams]
                self.each(c.targs, own)
                return
            # an object of a class below an instance of it: IntBox(Box[int]) for Box[T]
            above = seen_from(d, g)
            if not c.is_self and generic_of(d) is not g and is_instance(above):
                self.unify(p, TClass(above.index))
                return
        leaf = self.leaf
        leaf(p, t)
