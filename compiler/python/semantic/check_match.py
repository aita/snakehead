# SPDX-License-Identifier: MIT
"""Match statements (PEP 634; check_match in compiler/ocaml/src/semantic/check.ml), checked as the if statements they are: the
subject evaluated once, into a hidden local unless it is a local already, then each case's tests in turn. Cases made of
tests alone, their captures bound after the tests pass, are an if/elif chain; a case with a guard and captures, or whose
pattern takes a part of the subject out before testing it further, sets a flag that the later cases test instead."""

from __future__ import annotations

from dataclasses import dataclass

from hir import hidden, hir
from hir.hir import (
    Cls,
    FieldRec,
    TAny,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TEnum,
    TFloat,
    TFrozenSet,
    TInt,
    TList,
    TNone,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    Ty,
    generic_of,
    subclass,
)
from hir.type_names import ty_name
from hir.type_ops import field_owner, find_field, has_class_value, is_kind, of_program
from semantic.check_knot import Knot
from semantic.check_state import BClass, BEnum, BodyState, Place, TestNarrowing
from semantic.defassign import completes
from syntax.ast_names import pattern_names
from syntax.ast_walk import dotted_name, walrus_in
from syntax.pyast import (
    AnnAssign,
    Assign,
    Attribute,
    BoolOp,
    Call,
    Case,
    Compare,
    Comprehension,
    Constant,
    DictComp,
    Expr,
    If,
    IfExp,
    List,
    Loc,
    MatchAs,
    MatchClass,
    MatchMapping,
    MatchOr,
    MatchSequence,
    MatchSingleton,
    MatchStar,
    MatchValue,
    Name,
    Pattern,
    Raise,
    Simple,
    Slice,
    SourceError,
    Starred,
    Stmt,
    Subscript,
    Tuple,
    UnaryOp,
)

ON_OBJECT = "on an object, in a program with a module of its own of dynamic code"
BUILTIN_TYPES = ["int", "float", "str", "bool", "bytes", "bytearray", "list", "dict", "tuple", "set", "frozenset"]


@dataclass(eq=False)
class Test:
    test: Expr


@dataclass(eq=False)
class Let:
    """A statement naming a part of the subject: a capture, bound only once every test passed, or a hidden local that later
    tests read."""

    stmt: Stmt
    capture: bool


Step = Test | Let


@dataclass(eq=False)
class Alternative:
    """One of a | pattern: its pattern, and its steps."""

    pattern: Pattern
    steps: list[Step]


@dataclass(eq=False)
class Choice:
    """An alternative made of tests, and the value of each name it binds."""

    tests: list[Expr]
    binds: dict[str, Expr]


@dataclass(eq=False)
class Compiled:
    """A case: its steps without the captures, which come after."""

    case: Case
    steps: list[Step]
    captures: list[Stmt]


# -- the syntax the statement becomes ---------------------------------------------------------


def name_at(n: str, l: Loc) -> Expr:
    return Expr(Name(n), l)


def number_at(k: int, l: Loc) -> Expr:
    return Expr(Constant("int", str(k).encode("ascii")), l)


def none_at(l: Loc) -> Expr:
    return Expr(Constant("None", b""), l)


def truth_at(b: bool, l: Loc) -> Expr:
    return Expr(Constant("bool", b"1" if b else b"0"), l)


def call_at(f: str, args: list[Expr], l: Loc) -> Expr:
    return Expr(Call(name_at(f, l), args, []), l)


def compare_at(a: Expr, op: str, b: Expr, l: Loc) -> Expr:
    return Expr(Compare(a, [op], [b]), l)


def not_at(x: Expr, l: Loc) -> Expr:
    return Expr(UnaryOp("Not", x), l)


def assign_at(n: str, value: Expr, l: Loc) -> Stmt:
    return Stmt(Assign([name_at(n, l)], value), l)


def unpack_at(names: list[str], value: Expr, l: Loc) -> Stmt:
    return Stmt(Assign([Expr(Tuple([name_at(n, l) for n in names]), l)], value), l)


def if_at(test: Expr, then: list[Stmt], orelse: list[Stmt], l: Loc) -> Stmt:
    return Stmt(If(test, then, orelse), l)


def both(xs: list[Expr], l: Loc) -> Expr:
    return xs[0] if len(xs) == 1 else Expr(BoolOp("And", xs), l)


def either(xs: list[Expr], l: Loc) -> Expr:
    return xs[0] if len(xs) == 1 else Expr(BoolOp("Or", xs), l)


def tests_of(steps: list[Step]) -> list[Expr]:
    return [s.test for s in steps if isinstance(s, Test)]


def lets_of(steps: list[Step]) -> list[Stmt]:
    return [s.stmt for s in steps if isinstance(s, Let)]


def tests_flag(x: Expr) -> bool:
    match x.e:
        case Name(n):
            return hidden.is_matched_alt(n)
        case _:
            return False


def nest(steps: list[Step], inner: list[Stmt], l: Loc) -> list[Stmt]:
    """Each run of tests an `if` around the steps after it, `inner` where every test passed. A | pattern's flag is tested
    by itself, for the narrowing recorded with it and for Defassign, which follows it."""
    if len(steps) == 0:
        return inner
    match steps[0]:
        case Let(s, _):
            return [s] + nest(steps[1:], inner, l)
        case Test(first) if tests_flag(first):
            return [if_at(first, nest(steps[1:], inner, l), [], l)]
        case Test():
            tests: list[Expr] = []
            for step in steps:
                match step:
                    case Test(t) if not tests_flag(t):
                        tests.append(t)
                    case _:
                        break
            return [if_at(both(tests, l), nest(steps[len(tests) :], inner, l), [], l)]


# -- patterns ---------------------------------------------------------------------------------


def irrefutable(p: Pattern) -> bool:
    match p.p:
        case MatchAs(q, _):
            return q is None or irrefutable(q)
        case MatchOr(qs):
            return any(irrefutable(q) for q in qs)
        case _:
            return False


def bound_names(p: Pattern) -> list[str]:
    """The names a pattern binds, those of a | pattern once: every alternative binds the same."""
    match p.p:
        case MatchOr(qs) if len(qs) > 0:
            return bound_names(qs[0])
        case MatchAs(q, n) if q is not None:
            return bound_names(q) + ([] if n is None else [n])
        case MatchSequence(ps):
            return [n for q in ps for n in bound_names(q)]
        case MatchClass(_, ps, _, kps):
            return [n for q in ps + kps for n in bound_names(q)]
        case MatchMapping(_, ps, rest):
            return [n for q in ps for n in bound_names(q)] + ([] if rest is None else [rest])
        case _:
            return pattern_names(p)


def top_sequence(p: Pattern) -> bool:
    match p.p:
        case MatchSequence():
            return True
        case MatchAs(q, n):
            return q is None and n is None
        case MatchOr(qs):
            return all(top_sequence(q) for q in qs)
        case _:
            return False


def star_name(p: Pattern) -> str | None:
    match p.p:
        case MatchStar(n):
            return n
        case _:
            return None


def is_star(p: Pattern) -> bool:
    return isinstance(p.p, MatchStar)


def takes_apart(s: Step) -> bool:
    """A step an alternative of a | pattern cannot test again to choose a name's value: a part of the subject held in a
    local, or a tuple unpacked into the captures."""
    match s:
        case Let(Stmt(s=Assign([Expr(e=Name())], _)), True) | Test():
            return False
        case Let():
            return True


def matches_builtin(n: str, t: Ty) -> bool:
    """Whether the built-in type's pattern matches every value of a type."""
    match n, t:
        case (
            ("int", TInt())
            | ("float", TFloat())
            | ("bool", TBool())
            | ("str", TStr())
            | ("bytes", TBytes())
            | ("bytearray", TByteArray())
            | ("list", TList())
            | ("dict", TDict())
            | ("tuple", (TTuple() | TTupleOf()))
            | ("set", TSet())
            | ("frozenset", TFrozenSet())
        ):
            return True
        case _:
            return False


def derives(c: Cls, g: Cls) -> bool:
    k: Cls | None = c
    while k is not None:
        if generic_of(k) is generic_of(g):
            return True
        k = k.base
    return False


def members_of(t: Ty) -> list[Ty]:
    match t:
        case TUnion(ts):
            return list(ts)
        case TOptional(u):
            return [u, TNone()]
        case _:
            return []


# -- a match statement ------------------------------------------------------------------------


class Matching:
    def __init__(self, knot: Knot, body: BodyState, loc: Loc, subject: Expr, cases: list[Case]) -> None:
        self.knot = knot
        self.body = body
        self.p = body.program.program
        self.loc = loc
        self.subject = subject
        self.cases = cases
        # the class patterns (their places) with a field that may not be set: such a pattern does not match where it is
        # not, so it covers no member of the subject's type
        self.guarded: dict[Loc, bool] = {}
        self.elements: dict[str, list[str]] = {}  # the locals that hold a tuple's elements, by the tuple's
        self.path = ""  # the local that is the subject
        self.ty: Ty = TNone()
        self.flag_read = False
        self.flag = hidden.matched(loc)

    def name(self, t: Ty) -> str:
        return ty_name(self.p, t)

    def cls(self, i: int) -> Cls:
        return self.p.classes[i]

    def past_every_member(self) -> None:
        """A match with a case for each member of the Enum of dynamic code that its subject's hint names: no value goes
        past it, which a last case says (a typed Enum's cases are known to cover it by its type)."""
        if not self.body.dynamic or not isinstance(self.subject.e, Name):
            return
        v = self.body.local(self.subject.e.id)
        if v is None or not isinstance(v.ty, TClass):
            return
        c = self.cls(v.ty.cls)
        home = self.body.program.modules.get(c.module)
        members = home.enums.get(c.name) if home is not None else None
        if members is None or any(k.guard is None and irrefutable(k.pattern) for k in self.cases):
            return
        seen: list[str] = []
        for k in self.cases:
            if k.guard is None:
                seen = seen + self.members_named(k.pattern, c, members)
        if all(first in seen for first in members.values()):
            l = self.cases[-1].pattern.loc
            fails = Stmt(Raise(name_at("AssertionError", l), None), l)
            self.cases = self.cases + [Case(Pattern(MatchAs(None, None), l), None, [fails])]

    def members_named(self, p: Pattern, c: Cls, members: dict[str, str]) -> list[str]:
        """The members of c the pattern is for, each by its first name."""
        match p.p:
            case MatchValue(Expr(Attribute(b, x))):
                n = dotted_name(b)
                g = self.body.bound(n) if n is not None else None
                return [members[x]] if isinstance(g, BClass) and g.cls is c and x in members else []
            case MatchOr(qs):
                return [m for q in qs for m in self.members_named(q, c, members)]
            case MatchAs(q, _) if q is not None:
                return self.members_named(q, c, members)
            case _:
                return []

    def check_syntax(self) -> None:
        """What CPython rejects when it compiles the statement."""
        for i, c in enumerate(self.cases):
            if i < len(self.cases) - 1 and c.guard is None and irrefutable(c.pattern):
                raise SourceError(c.pattern.loc, "this pattern makes the cases after it unreachable")
            names = bound_names(c.pattern)
            for n in names:
                if names.count(n) > 1:
                    raise SourceError(c.pattern.loc, f"the pattern binds {n} twice")

    # -- a type's name, for the isinstance() test of it --

    def global_name(self, t: Ty, l: Loc, what: str) -> Expr:
        found: list[str] = []
        for k, b in self.body.module.names.items():
            match b, t:
                case (BClass(c), TClass(i)) if c.index == i:
                    if self.body.bound(k) is not None:
                        found.append(k)
                case (BEnum(e), TEnum(i)) if e.index == i:
                    if self.body.bound(k) is not None:
                        found.append(k)
                case _:
                    pass
        if len(found) == 0:
            raise SourceError(l, f"{what} has no name in this module")
        return name_at(sorted(found)[0], l)

    def type_expr(self, t: Ty, l: Loc) -> Expr:
        match t:
            case TClass(i):
                return self.global_name(t, l, self.cls(i).name)
            case TEnum(i):
                return self.global_name(t, l, self.p.enums[i].name)
            case _:
                for n in BUILTIN_TYPES:
                    if matches_builtin(n, t):
                        return name_at(n, l)
                raise SourceError(l, f"a pattern testing for a {self.name(t)} is not supported")

    # -- the subject --

    def prepare(self) -> list[Stmt]:
        """The statements that evaluate the subject; self.path is then the local that holds it."""
        captured = [n for c in self.cases for n in pattern_names(c.pattern)]
        # a name that a := of the subject or of a guard binds is another value by then
        rebound = walrus_in(self.subject) + [n for c in self.cases if c.guard is not None for n in walrus_in(c.guard)]

        def simple(n: str) -> bool:
            return self.body.local(n) is not None and n not in captured and n not in rebound

        at = self.subject.loc
        match self.subject.e:
            case Name(n) if simple(n):
                self.path = n
                return []
            case Tuple(elts) if len(elts) > 0 and not any(isinstance(x.e, Starred) for x in elts):
                # match a, b: each element once, matched by the sequence patterns element by element
                pre: list[Stmt] = []
                names: list[str] = []
                for k, x in enumerate(elts):
                    match x.e:
                        case Name(m) if simple(m):
                            names.append(m)
                        case _:
                            held = hidden.subject_item(k, self.loc)
                            pre.append(assign_at(held, x, self.loc))
                            names.append(held)
                self.path = hidden.subject(self.loc)
                self.elements[self.path] = names
                if not all(top_sequence(c.pattern) for c in self.cases):
                    pre.append(assign_at(self.path, Expr(Tuple([name_at(e, at) for e in names]), at), self.loc))
                return pre
            case _:
                self.path = hidden.subject(self.loc)
                return [assign_at(self.path, self.subject, self.loc)]

    def note_paths(self, pre: list[Stmt]) -> None:
        """`match x.e:`: what the cases tell of the subject they tell of x.e."""
        for s in pre:
            match s.s:
                case Assign([Expr(e=Name(n))], Expr(e=Attribute()) as x):
                    place = self.body.place_of(self.knot.expr(self.body, x, None))
                    v = self.body.local(n)
                    if v is not None and place is not None and len(place.fields) > 0:
                        self.body.note_subject(v, place)
                case _:
                    pass

    def type_of(self, n: str) -> Ty:
        return self.knot.expr(self.body, name_at(n, self.subject.loc), None).ty

    def take_subject(self) -> list[hir.Stmt]:
        wanted = self.prepare()
        out = self.knot.block(self.body, wanted)
        if not self.body.dynamic:
            self.note_paths(wanted)
        # (`v = "a"`, then match v: a case for an int may stand there, though it never runs)
        for n in self.elements.get(self.path, [self.path]):
            v = self.body.local(n)
            if v is not None:
                self.body.forget_assigned(v)
        if self.path in self.elements:
            self.ty = TTuple(tuple([self.type_of(n) for n in self.elements[self.path]]))
            return out
        self.ty = self.type_of(self.path)
        match self.ty:
            case TTuple(ts) if any(isinstance(c.pattern.p, MatchSequence) for c in self.cases):
                # a tuple's elements, taken out once where a case matches them one by one
                names = [hidden.subject_item(k, self.loc) for k in range(len(ts))]
                self.elements[self.path] = names
                return out + self.knot.stmt(self.body, unpack_at(names, name_at(self.path, self.loc), self.loc))
            case _:
                return out

    # -- a pattern's steps, for a part of the subject (`path`) of type t --

    def compile(self, path: Expr, t: Ty, p: Pattern) -> list[Step]:
        l = p.loc
        match p.p:
            case MatchAs(q, n):
                steps = [] if q is None else self.compile(path, t, q)
                return steps if n is None else steps + [Let(assign_at(n, path, l), True)]
            case MatchOr(qs):
                return self.or_pattern(path, t, qs, l)
            case MatchValue(x):
                return self.value_test(path, t, x, l)
            case MatchSingleton(c):
                return self.singleton_test(path, t, c, l)
            case MatchClass():
                return self.class_pattern(path, t, p.p, l)
            case MatchSequence(ps):
                return self.sequence_pattern(path, t, ps, l)
            case MatchMapping(keys, ps, rest):
                return self.mapping_pattern(path, t, keys, ps, rest, l)
            case MatchStar():
                raise SourceError(l, "a starred name is only allowed in a sequence pattern")

    def or_pattern(self, path: Expr, t: Ty, qs: list[Pattern], l: Loc) -> list[Step]:
        names = sorted(set(pattern_names(qs[0])))
        for q in qs:
            if sorted(set(pattern_names(q))) != names:
                raise SourceError(q.loc, "alternative patterns bind different names")
        compiled = [Alternative(q, self.compile(path, t, q)) for q in qs]
        # a name is read again under its alternative's tests, which narrow the subject for it; of several tests, their
        # failing narrows nothing for the alternatives after
        retold = len(names) == 0 or not any(tests_several(a) for a in compiled)
        if not retold or any(takes_apart(s) for a in compiled for s in a.steps):
            return self.alternatives(path, t, compiled, names, l)
        choices: list[Choice] = []
        for a in compiled:
            made = Choice(tests_of(a.steps), {})
            for s in a.steps:
                match s:
                    case Let(Stmt(s=Assign([Expr(e=Name(n))], value)), _):
                        made.binds[n] = value
                    case _:
                        pass
            choices.append(made)
            if len(made.tests) == 0:
                break  # an irrefutable alternative: the later ones never run
        out: list[Step] = []
        if all(len(c.tests) > 0 for c in choices):
            out.append(Test(either([both(c.tests, l) for c in choices], l)))
        for name in names:
            out.append(Let(assign_at(name, self.chosen(choices, name, l), l), True))
        return out

    def chosen(self, choices: list[Choice], n: str, l: Loc) -> Expr:
        """A name's value, from the first alternative that matched: its tests again, which are pure."""
        value = choices[-1].binds[n]
        for c in reversed(choices[:-1]):
            value = Expr(IfExp(both(c.tests, l), c.binds[n], value), l)
        return value

    def alternatives(self, path: Expr, t: Ty, compiled: list[Alternative], names: list[str], l: Loc) -> list[Step]:
        """Alternatives that take parts out, `TList(TInt()) | TFun(_, TInt())`: a flag, set by the first that matches; the
        names it binds are held in hidden locals until the whole pattern has matched, as CPython binds them only then."""
        flag = hidden.matched_alt(l)
        out: list[Step] = [Let(assign_at(flag, truth_at(False, l), l), False)]
        for i, a in enumerate(compiled):
            captures: list[Stmt] = []
            steps: list[Step] = []
            for s in a.steps:
                match s:
                    case Let(Stmt(s=Assign(targets, value)) as made, True):
                        captures.append(Stmt(Assign([held_target(x, names, l) for x in targets], value), made.loc))
                    case _:
                        steps.append(s)
            inner = nest(steps, captures + [assign_at(flag, truth_at(True, l), l)], a.pattern.loc)
            for st in inner if i == 0 else [if_at(not_at(name_at(flag, l), l), inner, [], l)]:
                out.append(Let(st, False))
            if len(tests_of(a.steps)) == 0:
                break
        test = name_at(flag, l)
        self.narrow_by(test, path, t, compiled)
        out.append(Test(test))
        for n in names:
            out.append(Let(assign_at(n, name_at(held_name(n, l), l), l), True))
        return out

    def narrow_by(self, test: Expr, path: Expr, t: Ty, compiled: list[Alternative]) -> None:
        """Where the flag holds, the subject is of the members some alternative takes, if it is a local already."""
        match path.e:
            case Name(n) if self.body.local(n) is not None:
                left = [m for a in compiled for m in self.taken(t, a.pattern)]
                place = self.body.place_of(self.knot.expr(self.body, path, None))
                members = members_of(t)
                kept = [m for m in members if self.name(m) in left]
                if place is None or len(kept) == 0:
                    return
                if len(kept) == 1 and kept[0] != TNone():
                    self.note_test(test, place, kept[0])
                elif 1 < len(kept) < len(members):
                    self.note_test(test, place, TUnion(tuple(kept)))
            case _:
                pass

    def note_test(self, test: Expr, place: Place, t: Ty) -> None:
        self.body.tests[id(test)] = TestNarrowing(test, [(place, t)])

    def taken(self, t: Ty, p: Pattern) -> list[str]:
        """The members of the union t a pattern may match: all of them where it does not say."""
        match p.p:
            case MatchAs(q, _) if q is not None:
                return self.taken(t, q)
            case MatchOr(qs):
                return [m for a in qs for m in self.taken(t, a)]
            case MatchClass(Expr(e=Name(n)), _):
                b = self.body.bound(n)
                if isinstance(b, BClass):
                    out: list[str] = []
                    for u in members_of(t):
                        match u:
                            case TClass(i):
                                g = generic_of(self.cls(i))
                                if subclass(g, b.cls) or subclass(b.cls, g):
                                    out.append(self.name(u))
                            case _:
                                pass
                    return out
            case _:
                pass
        return [self.name(m) for m in members_of(t)]

    def needs_local(self, t: Ty, p: Pattern) -> bool:
        match p.p:
            case MatchAs(q, _):
                return q is not None and self.needs_local(t, q)
            case MatchStar():
                return False
            case MatchOr(qs):
                return any(self.needs_local(t, q) for q in qs)
            case MatchValue() | MatchSingleton():
                return isinstance(t, (TUnion, TOptional))
            case _:
                return True

    def part(self, path: Expr, t: Ty, p: Pattern, what: str) -> list[Step]:
        """A pattern of a part of the subject: tested on a hidden local holding that part where the tests need a local, to
        narrow it."""
        if isinstance(path.e, Name) or not self.needs_local(t, p):
            return self.compile(path, t, p)
        held = hidden.part(what, p.loc)
        out: list[Step] = [Let(assign_at(held, path, p.loc), False)]
        return out + self.compile(name_at(held, p.loc), t, p)

    def value_test(self, path: Expr, t: Ty, x: Expr, l: Loc) -> list[Step]:
        given = self.knot.expr(self.body, x, None).ty
        equal = compare_at(path, "Eq", x, l)
        match t:
            case TUnion(ts):
                tests: list[Expr] = []
                for m in ts:
                    if m == given or (m == TFloat() and given == TInt()) or (m == TInt() and given == TFloat()):
                        tests.append(both([self.isinstance_at(path, self.type_expr(m, l), l), equal], l))
                if len(tests) == 0:
                    raise SourceError(l, f"this value (a {self.name(given)}) never matches a {self.name(t)}")
                return [Test(either(tests, l))]
            case TOptional():
                return [Test(both([compare_at(path, "IsNot", none_at(l), l), equal], l))]
            case _:
                return [Test(equal)]

    def singleton_test(self, path: Expr, t: Ty, c: Constant, l: Loc) -> list[Step]:
        if c.kind == "None":
            if t == TNone():
                return []
            if t == TAny() or TNone() in members_of(t):
                return [Test(compare_at(path, "Is", none_at(l), l))]
            raise SourceError(l, f"None never matches a {self.name(t)}")
        if c.kind != "bool":
            raise SourceError(l, "this literal pattern is not supported")
        # by identity: only a bool is True or False
        test = path if c.text == b"1" else not_at(path, l)
        match t:
            case TBool():
                return [Test(test)]
            case TUnion(ts) if any(m == TBool() for m in ts):
                return [Test(both([self.isinstance_at(path, name_at("bool", l), l), test], l))]
            case TAny():
                return [Test(both([self.isinstance_at(path, name_at("bool", l), l), test], l))]
            case _:
                raise SourceError(l, f"{'True' if c.text == b'1' else 'False'} matches only a bool, never a {self.name(t)}")

    # -- class patterns --

    def class_pattern(self, path: Expr, t: Ty, p: MatchClass, l: Loc) -> list[Step]:
        match p.cls.e:
            case Name(n):
                b = self.body.bound(n)
                if b is None:
                    if n in BUILTIN_TYPES and self.body.is_builtin(n):
                        return self.builtin_pattern(path, t, p, n, l)
                    raise SourceError(p.cls.loc, f"unknown class {n}")
                match b:
                    case BEnum(e):
                        steps: list[Step] = []
                        if t != TEnum(e.index):
                            if not isinstance(t, TUnion) or TEnum(e.index) not in members_of(t):
                                raise SourceError(l, f"{n}() never matches a {self.name(t)}")
                            steps.append(Test(self.isinstance_at(path, p.cls, l)))
                        return steps + self.itself(path, TEnum(e.index), p, n, l)
                    case BClass(d):
                        return self.object_pattern(path, t, p, d, n, l)
                    case _:
                        raise SourceError(p.cls.loc, f"{n} is not a class")
            case _:
                raise SourceError(p.cls.loc, "a class pattern names a class")

    def itself(self, path: Expr, t: Ty, p: MatchClass, n: str, l: Loc) -> list[Step]:
        """int(x), Color(c): the one positional pattern matches the subject itself."""
        if len(p.kwd_attrs) > 0:
            raise SourceError(l, f"{n}() takes no keyword sub-patterns")
        if len(p.patterns) > 1:
            raise SourceError(l, f"{n}() accepts one positional sub-pattern")
        return self.compile(path, t, p.patterns[0]) if len(p.patterns) == 1 else []

    def builtin_pattern(self, path: Expr, t: Ty, p: MatchClass, n: str, l: Loc) -> list[Step]:
        tested: list[Step] = [Test(self.isinstance_at(path, p.cls, l))]
        match t:
            case TUnion(ts):
                members = [m for m in ts if matches_builtin(n, m)]
                if len(members) == 0:
                    raise SourceError(l, f"{n}() never matches a {self.name(t)}")
                if len(members) > 1:
                    raise SourceError(l, f"{n}() of a {self.name(t)}, which has several such members, is not supported")
                return tested + self.itself(path, members[0], p, n, l)
            case TAny():
                # the box's tag, as isinstance tests it (an int pattern matches a bool too)
                return tested + self.itself(path, self.held_by_any(n, l), p, n, l)
            case _:
                if not matches_builtin(n, t):
                    raise SourceError(l, f"{n}() never matches a {self.name(t)}")
                return self.itself(path, t, p, n, l)

    def held_by_any(self, n: str, l: Loc) -> Ty:
        if self.body.dynamic:
            return TAny()  # (its capture may be bound to another type by another case)
        match n:
            case "int":
                return TInt()
            case "float":
                return TFloat()
            case "bool":
                return TBool()
            case "str":
                return TStr()
            case "list":
                return TList(TAny())
            case "dict":
                return TAny() if self.body.dynamic else TDict(TStr(), TAny())
            case "bytes" if not self.body.dynamic:
                return TBytes()
            case "bytearray" if not self.body.dynamic:
                return TByteArray()
            case "tuple" if not self.body.dynamic:
                return TTupleOf(TAny())
            case _:
                raise SourceError(l, f"{n}() of an Any is not supported (an Any holds no {n})")

    def object_test(self, path: Expr, t: Ty, p: MatchClass, d: Cls, n: str, l: Loc) -> tuple[list[Step], Cls]:
        """The test that the subject is a d, and the class its fields are then read of."""
        types = self.body.program.types
        tested: list[Step] = [Test(self.isinstance_at(path, p.cls, l))]
        inner = t.item if isinstance(t, TOptional) else t
        match inner:
            case TClass(i):
                c = self.cls(i)
                if derives(c, d) or generic_of(c) is d:
                    here: list[Step] = [Test(compare_at(path, "IsNot", none_at(l), l))] if isinstance(t, TOptional) else []
                    return (here, c)
                # (a Protocol's value: the object's class asked)
                if subclass(d, c) or subclass(d, generic_of(c)) or (generic_of(c).kind == "protocol" and not d.value):
                    return (tested, d)
                # (a generic class below an instance: the object may be of one of its own instances)
                if len(d.tparams) > 0 and derives(d, c) and len(p.patterns) + len(p.kwd_attrs) == 0:
                    return (tested, d)
                if derives(d, c) and (len(c.tparams) > 0 or any(types.has_type_var(u) for u in c.targs)):
                    what = f"{n}() on a {self.name(t)}, whose type arguments are type parameters, is not supported yet"
                    raise SourceError(l, what)
            case TUnion(ts) if not isinstance(t, TOptional):
                # (a generic member class: the member, with what its parameters are)
                held = [self.cls(m.cls) for m in ts if isinstance(m, TClass)]
                instances = [k for k in held if generic_of(k) is d]
                if len(instances) == 1 and not any(k is d for k in held):
                    return (tested, instances[0])
                for m in ts:
                    match m:
                        case TClass(k) if k == d.index or (not self.cls(k).value and subclass(d, generic_of(self.cls(k)))):
                            # (a subclass of a member class: isinstance narrows the subject to it)
                            return (tested, d)
                        case _:
                            pass
            case TAny() if not isinstance(t, TOptional):
                return (tested, d)  # the box's descriptor, by the subtype test
            case _:
                pass
        raise SourceError(l, f"{n}() never matches a {self.name(t)}")

    def match_args(self, c: Cls) -> list[FieldRec]:
        """A dataclass's __match_args__: the fields that its __init__ takes by position, its bases' first; with
        match_args=False, those of the dataclass above, as any attribute's."""
        k: Cls | None = c
        while k is not None:
            g = generic_of(k)
            modules = self.body.program.modules
            if g.dataclass and not (g.module in modules and g.name in modules[g.module].no_match_args):
                return [f for f in g.dfields if f.init and not f.keyword_only]
            k = k.base
        return []

    def object_pattern(self, path: Expr, t: Ty, p: MatchClass, d: Cls, n: str, l: Loc) -> list[Step]:
        tests, c = self.object_test(path, t, p, d, n, l)
        self.knot.fields(self.body, c)
        names: list[str] = []
        if len(p.patterns) > 0:
            if not d.dataclass and not is_kind(d, "named_tuple"):
                only = "only a dataclass or a NamedTuple has one here"
                what = f"{d.name} has no __match_args__ ({only}): match its fields by keyword, {d.name}(name=...)"
                raise SourceError(l, what)
            matched = generic_of(d).fields if is_kind(d, "named_tuple") else self.match_args(d)
            for given in matched[: len(p.patterns)]:
                if given.init_var:
                    what = f"a positional sub-pattern of {d.name}() that is for the InitVar {given.name}, which the object does not have"
                    raise SourceError(l, f"{what}, is not supported: name the fields")
            names = [m.name for m in matched]
            if len(p.patterns) > len(names):
                k = len(names)
                what = f"{d.name}() accepts {k} positional sub-pattern{'' if k == 1 else 's'} (its __match_args__)"
                raise SourceError(l, what)
        attrs = names[: len(p.patterns)] + p.kwd_attrs
        patterns = p.patterns + p.kwd_patterns
        for i, a in enumerate(attrs):
            if a in attrs[i + 1 :]:
                again = patterns[i + 1 + attrs[i + 1 :].index(a)]
                raise SourceError(again.loc, f"{d.name}() matches the attribute {a} twice")
        # a field that may not be set: CPython finds no match where it is not, so the pattern tests its bit first
        # (hasattr) and goes on to the next case
        unset = [a for a in attrs if find_field(c, a) is not None and self.may_be_unset(c, a)]
        if len(unset) > 0:
            self.guarded[l] = True
        out = tests
        if self.body.dynamic and len(attrs) > 0 and self.of_dynamic_module(d):
            # dynamic code: any attribute the object has when it runs (a property, one set later)
            held = hidden.part("object", l)
            out = out + [Let(Stmt(AnnAssign(name_at(held, l), name_at("Any", l), path, True), l), False)]
            for a, q in zip(attrs, patterns):
                named = Expr(Constant("str", a.encode("utf-8")), q.loc)
                out = out + [Test(self.call_at("hasattr", [name_at(held, l), named], q.loc))]
                out = out + self.part(Expr(Attribute(name_at(held, l), a), q.loc), TAny(), q, a)
            return out
        if t == TAny() and len(unset) > 0:
            # an Any's test leaves the subject an Any's read: the object in a hidden local, which hasattr() takes
            held = hidden.part("object", l)
            out = out + [Let(assign_at(held, path, l), False)]
            path = name_at(held, l)
        for a, q in zip(attrs, patterns):
            f = find_field(c, a)
            if f is not None and has_class_value(c, a):
                what = f"a class pattern on {a}, an attribute of the class {c.name} that objects are given too"
                raise SourceError(q.loc, f"{what}, is not supported yet: test it in a guard")
            if f is None:
                raise SourceError(q.loc, f"{c.name} has no field {a} (a class pattern matches fields)")
            if a in unset:
                out = out + [Test(self.call_at("hasattr", [path, Expr(Constant("str", a.encode("utf-8")), q.loc)], q.loc))]
            member = self.body.program.types.member_type(c, f.ty)
            out = out + self.part(Expr(Attribute(path, a), q.loc), member, q, a)
        return out

    def of_dynamic_module(self, c: Cls) -> bool:
        return any(m.dynamic and m.name == c.module for m in self.body.program.types.p.modules)

    def own_dynamic_modules(self) -> bool:
        """Whether a module of the program's own is dynamic code."""
        return any(m.dynamic and "stdlib/" not in m.path for m in self.body.program.types.p.modules)

    def may_be_unset(self, c: Cls, a: str) -> bool:
        owner = field_owner(c, a)
        if owner is None:
            return False
        if owner.init_skipped:
            return True
        chain: list[Cls] = []
        k: Cls | None = owner
        while k is not None:
            chain.append(generic_of(k))
            k = of_program(generic_of(k).base)
        if any(g.name in self.body.in_progress for g in chain):
            return True
        for g in chain:
            self.knot.fields(self.body, g)
        return a in self.body.program.unset.late_fields(owner)

    # -- sequences and mappings --

    def sequence_test(self, path: Expr, t: Ty, l: Loc) -> tuple[list[Step], Ty]:
        match t:
            case TList() | TTuple() | TTupleOf():
                return ([], t)
            case TUnion(ts):
                members = [m for m in ts if isinstance(m, (TList, TTuple, TTupleOf))]
                if len(members) == 0:
                    raise SourceError(l, f"a sequence pattern never matches a {self.name(t)}")
                if len(members) > 1:
                    several = "which has several list or tuple members, is not supported"
                    raise SourceError(l, f"a sequence pattern on a {self.name(t)}, {several}")
                return ([Test(self.isinstance_at(path, self.type_expr(members[0], l), l))], members[0])
            case TAny() if self.body.dynamic:
                # a list, a tuple, a range, a deque (and a NamedTuple): collections.abc.Sequence's here
                kinds = [self.isinstance_at(path, name_at(n, l), l) for n in ("list", "tuple")]
                kinds.append(self.isinstance_at(path, Expr(Constant("str", b"<sequence>"), l), l))
                return ([Test(either(kinds, l))], TAny())
            case TAny():
                # of what an object holds in typed code a list and a tuple are sequences: held as a list[Any]
                if self.own_dynamic_modules():
                    what = "is not supported yet: a deque or a range of theirs matches in CPython"
                    raise SourceError(l, f"a sequence pattern {ON_OBJECT}, {what} (test isinstance(x, list) first)")
                is_list = self.isinstance_at(path, name_at("list", l), l)
                is_tuple = self.isinstance_at(path, name_at("tuple", l), l)
                other = Expr(IfExp(is_tuple, self.call_at("list", [path], l), Expr(List([]), l)), l)
                held = assign_at(hidden.part("sequence", l), Expr(IfExp(is_list, path, other), l), l)
                return ([Test(either([is_list, is_tuple], l)), Let(held, False)], TList(TAny()))
            case TStr():
                text = "a sequence pattern never matches a str (CPython does not match a str as a sequence)"
                raise SourceError(l, text)
            case _:
                raise SourceError(l, f"a sequence pattern matches a list or a tuple, never a {self.name(t)}")

    def sequence_pattern(self, path: Expr, t: Ty, ps: list[Pattern], l: Loc) -> list[Step]:
        stars = [i for i, q in enumerate(ps) if is_star(q)]
        if len(stars) > 1:
            raise SourceError(l, "a sequence pattern has one starred name at most")
        star = stars[0] if len(stars) == 1 else -1
        tests, inner = self.sequence_test(path, t, l)
        if t == TAny() and not self.body.dynamic:
            path = name_at(hidden.part("sequence", l), l)
        match inner:
            case TList(item):
                return tests + self.items_pattern(path, item, ps, star, False, l)
            case TTupleOf(item):
                return tests + self.items_pattern(path, item, ps, star, True, l)
            case TAny():
                return tests + self.items_pattern(path, inner, ps, star, True, l, True)
            case TTuple(ts):
                return tests + self.tuple_pattern(path, inner, list(ts), ps, star, l)
            case _:
                return tests

    def items_pattern(self, path: Expr, item: Ty, ps: list[Pattern], star: int, is_tuple: bool, l: Loc, is_any: bool = False) -> list[Step]:
        """Of a list or a tuple of any length: its length, then each item by its index."""
        n = len(ps)
        length = self.call_at("len", [path], l)
        out: list[Step] = []
        if star < 0:
            out.append(Test(compare_at(length, "Eq", number_at(n, l), l)))
        elif n > 1:  # ([*rest]: any list)
            out.append(Test(compare_at(length, "GtE", number_at(n - 1, l), l)))
        for i, q in enumerate(ps):
            if i != star:
                index = number_at(i, l) if star < 0 or i < star else Expr(UnaryOp("USub", number_at(n - i, l)), l)
                out = out + self.part(Expr(Subscript(path, index), l), item, q, "item")
                continue
            name = star_name(q)
            if name is not None:
                after = n - 1 - star
                stop = None if after == 0 else Expr(UnaryOp("USub", number_at(after, l)), l)
                # (a deque has no slices)
                whole = self.call_at("list", [path], l) if is_any else path
                rest = Expr(Subscript(whole, Expr(Slice(number_at(star, l), stop, None), l)), l)
                # (of a tuple[T, ...] too, a starred name is a list)
                out.append(Let(assign_at(name, self.call_at("list", [rest], l) if is_tuple else rest, q.loc), True))
        return out

    def tuple_pattern(self, path: Expr, t: Ty, ts: list[Ty], ps: list[Pattern], star: int, l: Loc) -> list[Step]:
        n = len(ps)
        m = len(ts)
        if m != n if star < 0 else m < n - 1:
            count = n if star < 0 else n - 1
            what = f"a sequence pattern of {count} element{'' if n == 1 else 's'} never matches a {self.name(t)}"
            raise SourceError(l, what)
        match path.e:
            case Name(s) if s in self.elements:
                return self.elements_pattern(self.elements[s], ts, ps, star, l)
            case _:
                pass
        plain: list[str] = []
        for q in ps:
            match q.p:
                case MatchAs(None, x):
                    plain.append(hidden.part("_", q.loc) if x is None else x)
                case _:
                    pass
        if star < 0 and len(plain) == n:
            return [Let(unpack_at(plain, path, l), True)]  # case (x, y): unpacked into the captures
        names = [hidden.part(f"item{i}", l) for i in range(m)]
        out: list[Step] = [Let(unpack_at(names, path, l), False)]
        return out + self.elements_pattern(names, ts, ps, star, l)

    def elements_pattern(self, names: list[str], ts: list[Ty], ps: list[Pattern], star: int, l: Loc) -> list[Step]:
        """The patterns of a tuple's elements, held by the locals `names`."""
        n = len(ps)
        m = len(ts)
        out: list[Step] = []
        for i, q in enumerate(ps):
            if i != star:
                k = i if star < 0 or i < star else m - (n - i)
                out = out + self.compile(name_at(names[k], l), ts[k], q)
                continue
            name = star_name(q)
            if name is None:
                continue
            taken = [j for j in range(star, star + m - (n - 1))]
            if len(taken) == 0:
                text = "a starred name that takes no element of a tuple is not supported (its list has no element type)"
                raise SourceError(q.loc, text)
            if any(ts[j] != ts[star] for j in taken):
                raise SourceError(q.loc, "a starred name over tuple elements of different types is not supported")
            out.append(Let(assign_at(name, Expr(List([name_at(names[j], l) for j in taken]), l), q.loc), True))
        return out

    def call_at(self, f: str, args: list[Expr], l: Loc) -> Expr:
        """A call of the built-in function, also where the program has a name of its own for it."""
        return call_at(f if self.body.is_builtin(f) else "$builtin_" + f, args, l)

    def isinstance_at(self, path: Expr, t: Expr, l: Loc) -> Expr:
        return self.call_at("isinstance", [path, t], l)

    def mapping_test(self, path: Expr, t: Ty, l: Loc) -> tuple[list[Step], Ty]:
        """The test that the subject is a dict, and the type of its values."""
        match t:
            case TDict(_, value):
                return ([], value)
            case TUnion(ts):
                values = [m.value for m in ts if isinstance(m, TDict)]
                if len(values) == 0:
                    raise SourceError(l, f"a mapping pattern never matches a {self.name(t)}")
                if len(values) > 1:
                    several = "which has several dict members, is not supported"
                    raise SourceError(l, f"a mapping pattern on a {self.name(t)}, {several}")
                return ([Test(self.isinstance_at(path, name_at("dict", l), l))], values[0])
            case TAny() if self.body.dynamic:
                return ([Test(self.isinstance_at(path, name_at("dict", l), l))], t)
            case TAny():  # (what an object holds in typed code: a dict[str, Any])
                if self.own_dynamic_modules():
                    what = "is not supported yet (test isinstance(x, dict) first)"
                    raise SourceError(l, f"a mapping pattern {ON_OBJECT}, {what}")
                return ([Test(self.isinstance_at(path, name_at("dict", l), l))], t)
            case _:
                raise SourceError(l, f"a mapping pattern matches a dict, never a {self.name(t)}")

    def mapping_pattern(self, path: Expr, t: Ty, keys: list[Expr], ps: list[Pattern], rest: str | None, l: Loc) -> list[Step]:
        out, value = self.mapping_test(path, t, l)
        for i, k in enumerate(keys):
            match k.e:
                case Constant(kind, text) if any(same_constant(x, kind, text) for x in keys[i + 1 :]):
                    raise SourceError(k.loc, "the mapping pattern has this key twice")
                case _:
                    pass
        # (CPython asks len() first, then get(), which a class below dict may have of its own)
        below_dict = self.body.dynamic and value == TAny() and any(m.name == "_dyn_bases" for m in self.p.modules)
        if below_dict and len(keys) > 0:
            out = out + [Test(compare_at(self.call_at("len", [path], l), "GtE", number_at(len(keys), l), l))]
        for k in keys:
            out = out + [Test(compare_at(k, "In", path, l))]
        for k, q in zip(keys, ps):
            read = Expr(Subscript(path, k), q.loc)
            if below_dict:
                read = Expr(Call(Expr(Attribute(path, "get"), q.loc), [k], []), q.loc)
            out = out + self.part(read, value, q, "value")
        if rest is not None:
            # **rest: the other items, in order
            key = name_at(hidden.REST_KEY, l)
            item = name_at(hidden.REST_VALUE, l)
            others = [compare_at(key, "NotEq", k, l) for k in keys]
            items = Expr(Call(Expr(Attribute(path, "items"), l), [], []), l)
            ifs = [both(others, l)] if len(others) > 0 else []
            gen = Comprehension(Expr(Tuple([key, item]), l), items, ifs)
            out = out + [Let(assign_at(rest, Expr(DictComp(key, item, [gen]), l), l), True)]
        return out

    # -- what the cases cover --

    def atoms(self) -> list[str] | None:
        """Every way the subject can be, where they can be told: an Enum's members, a union's, True and False."""
        match self.ty:
            case TEnum(i):
                e = self.p.enums[i]
                return None if e.kind in ("flag", "int_flag") else ["." + n for n, _ in e.members]
            case TBool():
                return ["True", "False"]
            case TUnion() | TOptional():
                return [self.name(m) if m != TNone() else "None" for m in members_of(self.ty)]
            case _:
                return None

    def covers(self, p: Pattern) -> list[str]:
        """The atoms a pattern takes in full."""
        every = self.atoms()
        if every is None:
            return []
        match p.p:
            case MatchAs(q, _):
                return every if q is None else self.covers(q)
            case MatchOr(qs):
                return [a for q in qs for a in self.covers(q)]
            case MatchValue(x):
                match self.knot.expr(self.body, x, None).e:
                    case hir.Leaf("enum_member", e, k) if self.ty == TEnum(e):
                        return ["." + self.p.enums[e].members[k][0]]
                    case _:
                        return []
            case MatchSingleton(c):
                if c.kind == "None":
                    return ["None"]
                return ["True" if c.text == b"1" else "False"] if c.kind == "bool" and self.ty == TBool() else []
            case MatchClass(Expr(e=Name(n)), ps, _, kps) if all(irrefutable(q) for q in ps + kps) and p.loc not in self.guarded:
                members = [m for m in members_of(self.ty) if m != TNone() or isinstance(self.ty, TUnion)]
                return [self.name(m) for m in members if self.takes_all(n, m)]
            case _:
                return []

    def takes_all(self, n: str, m: Ty) -> bool:
        match self.body.bound(n), m:
            case BClass(d), TClass(i):
                return subclass(generic_of(self.cls(i)), d)
            case BEnum(e), TEnum(i):
                return e.index == i
            case None, _:
                return matches_builtin(n, m) and self.body.is_builtin(n)
            case _:
                return False

    def covered(self, cases: list[Case]) -> list[str]:
        return [a for c in cases if c.guard is None for a in self.covers(c.pattern)]

    def without_last_test(self, compiled: list[Compiled]) -> list[Compiled]:
        """The last case of a match that covers every value of the subject's type is its `else`: it can be no other way,
        as mypy finds."""
        every = self.atoms()
        if every is None or len(compiled) == 0:
            return compiled
        last = compiled[-1]
        if last.case.guard is not None or not is_flat(last) or len(tests_of(last.steps)) == 0:
            return compiled
        covered = self.covered([c.case for c in reversed(compiled[:-1])])
        mine = self.covers(last.case.pattern)
        remaining = [a for a in every if a not in covered]
        if len(remaining) == 0 or not all(a in mine for a in remaining):
            return compiled
        kept: list[Step] = [s for s in last.steps if isinstance(s, Let)]
        return compiled[:-1] + [Compiled(last.case, kept, last.captures)]

    def exclusion(self, earlier: list[Case]) -> tuple[Place, Ty] | None:
        """Where no case of `earlier` matched: the subject without the members they took in full."""
        covered = self.covered(earlier)
        if not isinstance(self.ty, (TUnion, TOptional)):
            return None
        place = self.body.place_of(self.knot.expr(self.body, name_at(self.path, self.loc), None))
        if place is None:
            return None
        match self.ty:
            case TOptional(t):
                return (place, t) if "None" in covered and self.name(t) not in covered else None
            case TUnion(ts):
                left = [m for m in ts if self.name(m) not in covered]
                if len(left) == 1 and left[0] != TNone():
                    return (place, left[0])
                return (place, TUnion(tuple(left))) if 0 < len(left) < len(ts) else None
            case _:
                return None

    # -- the statements --

    def build(self, set_flag: bool, earlier: list[Case], compiled: list[Compiled]) -> list[Stmt]:
        if len(compiled) == 0:
            return []
        x = compiled[0]
        c = x.case
        l = c.pattern.loc
        rest = compiled[1:]
        if is_flat(x):
            tests = tests_of(x.steps) + ([] if c.guard is None else [c.guard])
            then = lets_of(x.steps) + x.captures + c.body
            if len(tests) == 0:
                return then  # the last case, or one only `if not matched` reaches
            return [if_at(both(tests, l), then, self.build(set_flag, earlier + [c], rest), l)]
        success = ([assign_at(self.flag, truth_at(True, l), l)] if set_flag else []) + c.body
        if c.guard is not None:
            success = [if_at(c.guard, success, [], l)]
        return nest(x.steps, x.captures + success, l) + self.later(set_flag, earlier + [c], rest, l)

    def later(self, set_flag: bool, earlier: list[Case], rest: list[Compiled], l: Loc) -> list[Stmt]:
        # (made once: made again to be looked at, it would take twice as long with each case)
        after = self.build(set_flag, earlier, rest)
        if all(is_pass(s) for s in after):
            return []  # (no case more, or case _: pass)
        test = not_at(name_at(self.flag, l), l)
        left = self.exclusion(earlier)
        if left is not None:
            place, t = left
            self.note_test(test, place, t)
        self.flag_read = True
        return [if_at(test, after, [], l)]

    def run(self) -> list[hir.Stmt]:
        self.past_every_member()
        self.check_syntax()
        pre = self.take_subject()
        compiled: list[Compiled] = []
        for c in self.cases:
            steps = self.compile(name_at(self.path, c.pattern.loc), self.ty, c.pattern)
            captures = [s.stmt for s in steps if isinstance(s, Let) and s.capture]
            compiled.append(Compiled(c, [s for s in steps if not (isinstance(s, Let) and s.capture)], captures))
        compiled = self.without_last_test(compiled)
        chain = self.build(True, [], compiled)
        # no case after the one that would set it: no flag
        needs_flag = self.flag_read and not all(is_flat(x) for x in compiled)
        if needs_flag:
            chain = [assign_at(self.flag, truth_at(False, self.loc), self.loc)] + chain
        else:
            chain = self.build(False, [], compiled)
        out = pre + self.knot.block(self.body, chain)
        if needs_flag and not completes(out):
            # every case returns or raises: the C++ compiler cannot see it past `if (!matched)`
            return out + [self.knot.new_stmt(hir.ExprStmt(unreachable(self.loc)), self.loc)]
        return out


def unreachable(l: Loc) -> hir.Expr:
    b = hir.Builtin("runtime", "", None, "function", "snakehead::unreachable", False, False, level=1, args="passed")
    return hir.Expr(hir.Call(hir.CBuiltin(b), [], []), TNone(), l.line, l.col)


def is_pass(s: Stmt) -> bool:
    match s.s:
        case Simple("Pass"):
            return True
        case _:
            return False


def is_flat(x: Compiled) -> bool:
    """Whether the case is an if of an if/elif chain: no test after a let, and no guard that reads a capture."""
    named = False
    for s in x.steps:
        if isinstance(s, Let):
            named = True
        elif named:
            return False
    return x.case.guard is None or len(x.captures) == 0


def tests_several(a: Alternative) -> bool:
    tests = tests_of(a.steps)
    return len(tests) > 1 and any(narrows(x) for x in tests)


def narrows(x: Expr) -> bool:
    match x.e:
        case Call(Expr(e=Name("isinstance"))) | Compare(_, ["IsNot"], _):
            return True
        case _:
            return False


def held_name(n: str, l: Loc) -> str:
    return hidden.part("capture_" + n, l)


def held_target(x: Expr, names: list[str], l: Loc) -> Expr:
    match x.e:
        case Name(n) if n in names:
            return Expr(Name(held_name(n, l)), x.loc)
        case Tuple(xs):
            return Expr(Tuple([held_target(y, names, l) for y in xs]), x.loc)
        case _:
            return x


def same_constant(x: Expr, kind: str, text: bytes) -> bool:
    match x.e:
        case Constant(k, t):
            return k == kind and t == text
        case _:
            return False


def check_match(knot: Knot, body: BodyState, loc: Loc, subject: Expr, cases: list[Case]) -> list[hir.Stmt]:
    return Matching(knot, body, loc, subject, cases).run()
