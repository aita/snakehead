# SPDX-License-Identifier: MIT
"""The range of every int of a function (compiler/ocaml/src/semantic/ranges.ml, sections 2.2 and 2.4 to 2.6; the note is
docs/design/integers.md): for every int expression a range of exact integers, or none with the reason; for every int
local one range for the whole function (the hull of its definitions); how each is held; and the conversions of a machine
integer to a plain int that may allocate. The operations are ranges.py's."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass

from hir.folding import Folding, Ints
from hir.hidden import holds_operand, is_hidden
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoolOp,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    Chain,
    Cls,
    Comp,
    Compare,
    ConstRef,
    Enum,
    Expr,
    ExprStmt,
    Field,
    FieldRec,
    ForIter,
    ForList,
    ForRange,
    If,
    IfExp,
    Index,
    IntLit,
    Items,
    Leaf,
    Local,
    NarrowedAs,
    Neg,
    Not,
    NotNone,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TDict,
    TDictView,
    TFixed,
    TFrozenSet,
    TInt,
    TList,
    TLiteral,
    ToFloat,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    Ty,
    UnionCast,
    UnionGet,
    Unpack,
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    add_comp_blocks,
    children,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from semantic.ranges import (
    MINUS_ONE,
    NEG_INF,
    ONE,
    POS_INF,
    TAGGED,
    ZERO,
    Bound,
    Range,
    Ranges,
    fin,
    higher,
    less,
    lower,
    no_range,
    plus,
    sign,
    times,
)

# The bound of len() and of a loop over a container: an element takes a byte of the heap at least, and a heap reserves less
# than 2**48.
LENGTH_BITS = 48

MIN_OF = "snakehead::min_of<snakehead::Int>"
MAX_OF = "snakehead::max_of<snakehead::Int>"
READ_UINT = "snakehead::structs::read_uint"
READ_INT = "snakehead::structs::read_int"

Place = tuple[int, int]


# -- questions ----------------------------------------------------------------------------------------------------------------


def is_int(t: Ty) -> bool:
    match t:
        case TInt() | TLiteral(TInt(), _):
            return True
        case _:
            return False


def factable(v: Var) -> bool:
    """A local facts can be about: an int, no closure assigns it, not a module variable."""
    return v.ty == TInt() and not v.boxed and not v.is_global


def add_locals(x: Expr, out: list[int]) -> None:
    match x.e:
        case Local(v):
            out.append(v.id)
        case _:
            pass
    for y in children(x):
        add_locals(y, out)


def locals_in(x: Expr) -> list[int]:
    out: list[int] = []
    add_locals(x, out)
    return out


def defined_by(s: Stmt) -> list[Var]:
    out: list[Var] = []
    match s.s:
        case Assign(v, _) | AugLocal(v, _, _) | ForRange(v, _, _, _, _) | ForList(v, _, _) | ForIter(v, _, _):
            out.append(v)
        case Unpack(vs, _):
            out.extend(vs)
        case With(_, target, _, _, _) | Yield(_, target) | YieldFrom(_, target) | Await(_, target):
            if target is not None:
                out.append(target)
        case Try(_, hs, _, _):
            for h in hs:
                if h.var is not None:
                    out.append(h.var)
                if h.unbind is not None:
                    out.append(h.unbind)
        case _:
            pass
    return out


def add_defined(s: Stmt, out: list[list[Var]]) -> None:
    out.append(defined_by(s))
    for b in sub_blocks(s):
        for t in b:
            add_defined(t, out)


def defined_vars(ss: list[Stmt]) -> list[Var]:
    """What a block defines, the blocks and comprehensions inside it included; of each statement the last first."""
    out: list[Var] = []
    for s in ss:
        groups: list[list[Var]] = []
        add_defined(s, groups)
        for g in reversed(groups):
            out.extend(g)
    return out


def defined_ids(ss: list[Stmt]) -> list[int]:
    return [v.id for v in defined_vars(ss)]


def leaves(ss: list[Stmt]) -> bool:
    """Whether a block always leaves: its last statement is a return, a raise, a break, a continue, a failed assert, or an
    if both of whose blocks do."""
    if len(ss) == 0:
        return False
    match ss[-1].s:
        case Return() | Raise() | Simple("break" | "continue"):
            return True
        case ExprStmt(Expr(e=Call(CBuiltin(Builtin("assert_fail"))))):
            return True
        case If(_, a, b):
            return leaves(a) and leaves(b)
        case _:
            return False


def has_break(ss: list[Stmt]) -> bool:
    """A break of this loop in its body (not of a loop inside it)."""
    for s in ss:
        match s.s:
            case Simple("break"):
                return True
            case While() | ForRange() | ForList() | ForIter():
                pass
            case _:
                if any(has_break(b) for b in stmt_blocks(s)):
                    return True
    return False


# -- facts ------------------------------------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Fact:
    """v op e: the bounds of e where the comparison stands; `vars`: v and the locals that occur in e, any definition of
    which drops the fact."""

    var: int
    op: str
    lo: Bound
    hi: Bound
    vars: list[int]


OPPOSITE = {"lt": "ge", "le": "gt", "gt": "le", "ge": "lt"}
TURNED = {"lt": "gt", "le": "ge", "gt": "lt", "ge": "le", "eq": "eq"}


def dropped(ids: list[int], facts: list[Fact]) -> list[Fact]:
    """The facts left once these locals are defined again."""
    return [f for f in facts if not any(v in ids for v in f.vars)]


def cut(facts: list[Fact], var: int, r: Range) -> Range:
    """The range of a read of a local, cut by the facts in force. A cut that leaves nothing (the read cannot run) leaves
    the range as it was."""
    lo = r.lo
    hi = r.hi
    for f in facts:
        if f.var == var:
            match f.op:
                case "lt":
                    hi = lower(hi, plus(f.hi, MINUS_ONE))
                case "le":
                    hi = lower(hi, f.hi)
                case "gt":
                    lo = higher(lo, plus(f.lo, ONE))
                case "ge":
                    lo = higher(lo, f.lo)
                case _:
                    lo = higher(lo, f.lo)
                    hi = lower(hi, f.hi)
    if less(hi, lo):
        return r
    return Range(lo, hi, "" if lo.inf == 0 and hi.inf == 0 else r.why)


class Truth:
    """The facts where a condition holds, and where it does not."""

    def __init__(self, holds: list[Fact], fails: list[Fact]) -> None:
        self.holds = holds
        self.fails = fails


# -- what a walk finds --------------------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Info:
    range: Range
    held: str


class Def:
    """A definition of an analysed local (2.5's table). `op`: of an augmented assignment, "" of another; `operand`: its
    operand's range; `count`: how often it runs (2.6), -1 where that is not finite."""

    def __init__(self, line: int, text: str, range: Range, held: bool) -> None:
        self.line = line
        self.text = text
        self.range = range
        self.held = held  # what it stores is a machine integer
        self.plain = False  # it stores a tagged int of the small range, read as it is: a shift makes it one
        self.op = ""
        self.operand = range
        self.count = -1
        self.vars: list[int] = []  # the locals its own expressions read
        self.deps: list[int] = []  # and those of the facts it is under: 2.5's graph
        self.opaque = False  # it gives none whatever it reads (an unpacking, a with)


class Frame:
    """A loop around the statement being walked: its body, the position in it of the statement that holds the one walked,
    how often it runs at most (2.6; -1: no bound), and the locals of its range() bounds."""

    def __init__(self, body: list[Stmt], count: int, vars: list[int]) -> None:
        self.body = body
        self.at = 0
        self.count = count
        self.vars = vars


class Value:
    """An expression's or a statement's."""

    def __init__(self, line: int, col: int, info: Info) -> None:
        self.line = line
        self.col = col
        self.info = info


Text = Callable[[int, int], str]
FieldRange = Callable[[Cls, FieldRec], Range | None]  # a field's range over the whole program (field_ranges.py)


@dataclass(eq=False)
class Whole:
    """What is known over the whole program (field_ranges.py): of a field, a parameter and a call's result."""

    field: FieldRange
    param: Callable[[Var], Range | None]
    result: Callable[[Callee], Range | None]


class Walk:
    """2.2 to 2.4: the ranges of a function's expressions where its locals have those of `env`."""

    def __init__(self, ranges: Ranges, text: Text, enums: list[Enum], whole: Whole | None = None) -> None:
        self.ranges = ranges
        self.enums = enums
        self.whole = whole
        self.ints: Ints = ranges.ints
        self.folding = Folding(ranges.ints)
        self.text = text
        self.env: dict[int, Range] = {}  # the settled locals'
        self.machine: dict[int, bool] = {}  # the locals held as machine integers
        self.locals: dict[int, Var] = {}  # the analysed locals: int, not a parameter, not boxed, not global
        self.params: dict[int, bool] = {}
        self.defs: dict[int, list[Def]] = {}  # this walk's, in order
        self.frames: list[Frame] = []  # innermost last
        self.unsure: list[int] = []  # the locals a := in the statement walked binds: no facts about them
        # what the last walk records
        self.report = False
        self.exprs: dict[int, Value] = {}  # by id()
        self.results: list[Expr] = []  # the reads made here, kept for their id()
        self.augs: dict[int, Value] = {}  # an augmented assignment's value, by the statement's id
        self.reads: list[Value] = []  # reads of a local that facts cut
        self.conversions: list[Value] = []  # 2.7's that may allocate

    def run(self, body: list[Stmt]) -> None:
        self.defs = {}
        self.frames = []
        self.reads = []
        self.conversions = []
        self.exprs = {}
        self.augs = {}
        self.block([], body)

    def quoted(self, x: Expr) -> str:
        text = self.text
        return f"`{text(x.line, x.col)}`"

    # -- what has a range by itself --

    def type_range(self, t: Ty) -> Range | None:
        """The range a type gives every value of it: a fixed-width integer, a bool, a Literal of ints."""
        match t:
            case TBool():
                return self.ranges.of(0, 1)
            case TFixed(name):
                bits = int(name[1:])
                if name[0] == "i":
                    return self.ranges.of(-(1 << bits - 1), (1 << bits - 1) - 1)
                return self.ranges.of(0, (1 << bits) - 1) if name[0] == "u" else None
            case TLiteral(_, values):
                ints: list[int] = []
                for v in values:
                    kind, _, text = v.partition(" ")
                    if kind == "int":
                        ints.append(int(text))
                    elif kind == "bool":
                        ints.append(1 if text == "True" else 0)
                    else:
                        return None
                return None if len(ints) == 0 else self.ranges.of(min(ints), max(ints))
            case _:
                return None

    def field_range(self, c: Cls, f: FieldRec) -> Range | None:
        whole = self.whole
        if whole is None or f.ty != TInt():
            return None
        asked = whole.field
        return asked(c, f)

    def param_range(self, v: Var) -> Range | None:
        whole = self.whole
        if whole is None or v.id not in self.params:
            return None
        asked = whole.param
        return asked(v)

    def result_range(self, x: Expr) -> Range | None:
        whole = self.whole
        if whole is None or x.ty != TInt():
            return None
        match x.e:
            case Call(callee):
                asked = whole.result
                return asked(callee)
            case _:
                return None

    def fixed(self, r: Range) -> Info:
        return Info(r, self.ranges.held(r))

    def point(self, n: int) -> Info:
        return self.fixed(self.ranges.of(n, n))

    def by_type(self, x: Expr) -> Info:
        r = self.type_range(x.ty)
        return Info(no_range(self.no_rule(x)), TAGGED) if r is None else self.fixed(r)

    def no_rule(self, x: Expr) -> str:
        """Why an int expression that no rule covers has no range (rule 4)."""
        q = self.quoted(x)
        match x.e:
            case Field():
                return q + " is a field of plain int"
            case Index():
                return q + " is an element of plain int"
            case Call(CBuiltin(Builtin("enum_value"))):
                return q + " is the value of an IntEnum, not of a member named"
            case Call(CBuiltin()):
                return q + " is a built-in's result, which no rule gives a range"
            case Call() | CallValue():
                return q + " is a call's result of plain int"
            case ConstRef():
                return q + " is a module variable of plain int"
            case UnionGet() | UnionCast() | NarrowedAs() | NotNone():
                return q + " is an int out of a union"
            case _:
                return q + " has no rule that gives it a range"

    # -- expressions --

    def expr(self, facts: list[Fact], x: Expr) -> Info:
        i = self.value(facts, x)
        if self.report and is_int(x.ty):
            self.exprs[id(x)] = Value(x.line, x.col, i)
        return i

    def converts(self, x: Expr, i: Info) -> None:
        """A machine integer that goes where a plain int is: recorded when its range is not inside the small range."""
        if self.report and self.ints.big and is_int(x.ty) and i.held != TAGGED and not self.ranges.small(i.range):
            self.conversions.append(Value(x.line, x.col, i))

    def plain(self, facts: list[Fact], x: Expr) -> Info:
        """An operand that goes where a plain int is."""
        i = self.expr(facts, x)
        self.converts(x, i)
        return i

    def each(self, facts: list[Fact], xs: list[Expr]) -> None:
        for x in xs:
            self.expr(facts, x)

    def exponent(self, op: str, x: Expr) -> int | None:
        return self.folding.const_value(x) if op == "pow" and self.folding.exact(x) else None

    def selected(self, a: Expr, ia: Info, b: Expr, ib: Info, r: Range) -> Info:
        """min, max or a conditional expression, which gives one of its operands back."""
        held = self.ranges.selection(r, [ia.held, ib.held])
        if held == TAGGED:
            self.converts(a, ia)
            self.converts(b, ib)
        return Info(r, held)

    def value(self, facts: list[Fact], x: Expr) -> Info:
        match x.e:
            case IntLit(n):
                return self.point(n)
            case Leaf("bool", n):
                return self.point(n)
            case ConstRef(k):
                match k.value.e:
                    case IntLit(n) if not self.ints.fits(n):
                        return self.point(n)
                    case _:
                        pass
                if is_int(x.ty) and k.int_value is not None and k.runtime == "":
                    # a module constant folded to an int: its value, computed exactly
                    i = Walk(self.ranges, self.text, self.enums).value([], k.value)
                    if i.range.full():
                        return self.fixed(i.range)
                    return Info(no_range(f"`{k.name}` is not a constant of {self.ranges.wide} bits"), TAGGED)
                return self.by_type(x)
            case Local(v):
                return self.read(facts, x.ty, x.line, x.col, v)
            case Arith(op, a, b) if is_int(x.ty):
                folded = None if self.ints.big else self.folding.const_value(x)
                ia = self.expr(facts, a)
                ib = self.expr(facts, b)
                if folded is not None:
                    return self.point(folded)  # a constant expression, folded as it wraps
                return self.fixed(self.ranges.binop(op, ia.range, ib.range, self.exponent(op, b)))
            case Neg(a) if is_int(x.ty):
                folded = None if self.ints.big else self.folding.const_value(x)
                ia = self.expr(facts, a)
                return self.fixed(self.ranges.neg(ia.range)) if folded is None else self.point(folded)
            case Call(CBuiltin(made), args):
                return self.builtin(facts, x, made, args)
            case Widen(y):
                i = self.expr(facts, y)
                r = self.type_range(y.ty)
                if r is not None:
                    return self.fixed(r)
                return i if is_int(y.ty) else self.by_type(x)  # (int(x) of a fixed-width x: the int read again)
            case IfExp(c, a, b):
                t = self.cond(facts, c)
                ia = self.expr(t.holds + facts, a)
                ib = self.expr(t.fails + facts, b)
                if is_int(x.ty):
                    return self.selected(a, ia, b, ib, self.ranges.hull(ia.range, ib.range))
                return self.by_type(x)
            case Comp(body, out):
                self.block(facts, body)
                if is_int(x.ty) and is_hidden(out.name) and not holds_operand(out.name):
                    # what a comprehension's loops out; an assignment expression's is by its type
                    result = Expr(Local(out), out.ty, x.line, x.col)
                    self.results.append(result)
                    return self.expr([], result)
                return self.by_type(x)
            case Compare() | Chain() | BoolOp() | Not():
                self.cond(facts, x)
                return self.by_type(x)
            case Field(o, f, owner):
                self.expr(facts, o)
                known = self.field_range(owner, f) if x.ty == TInt() else None
                return self.by_type(x) if known is None else self.fixed(known)
            case Index(o, _):  # (an index is read as one: no conversion)
                self.each(facts, children(x))
                if is_int(x.ty) and (o.ty == TBytes() or o.ty == TByteArray()):
                    return Info(self.ranges.of(0, 255), TAGGED)
                return self.by_type(x)
            case ToFloat():
                self.each(facts, children(x))
                return self.by_type(x)
            case _:
                for y in children(x):
                    self.plain(facts, y)
                r = self.result_range(x)
                return self.by_type(x) if r is None else self.fixed(r)

    def builtin(self, facts: list[Fact], x: Expr, b: Builtin, args: list[Expr]) -> Info:
        match b.op:
            case "len":
                self.each(facts, args)
                return self.fixed(self.ranges.of(0, 1 << LENGTH_BITS))
            case "ord":  # a code point
                self.each(facts, args)
                return self.fixed(self.ranges.of(0, 0x10FFFF))
            case "pow_mod" if len(args) == 3:
                infos = [self.expr(facts, a) for a in args]
                return self.fixed(self.ranges.mod(no_range(""), infos[2].range))  # as a % m of an a without a range
            case "wrap_fixed" | "store_fixed":
                self.each(facts, args)
                return self.by_type(x)
            case _:
                pass
        if b.op == "enum_value" and len(args) == 1 and is_int(x.ty):
            match args[0].e:
                case Leaf("enum_member", enum, member):
                    self.expr(facts, args[0])
                    n = self.enum_int(enum, member)
                    return self.by_type(x) if n is None else self.point(n)
                case _:
                    pass
        if b.op == "runtime" and b.form == "function":
            if b.cpp == "snakehead::Int" and len(args) == 1 and args[0].ty == TBool():
                self.each(facts, args)  # a bool as an int, a new int
                return self.fixed(self.ranges.of(0, 1))
            if b.cpp == "snakehead::abs_int" and len(args) == 1:
                return self.fixed(self.ranges.abs(self.expr(facts, args[0]).range))
            if (b.cpp == READ_UINT or b.cpp == READ_INT) and len(args) == 4:
                match args[2].e:  # so many bytes read as an int
                    case IntLit(n) if n < 8 and (n <= 2 or self.ranges.ints.big or self.ranges.ints.bits != 32):
                        self.each(facts, args)
                        if b.cpp == READ_UINT:
                            return self.fixed(self.ranges.of(0, (1 << 8 * n) - 1))
                        return self.fixed(self.ranges.of(-(1 << 8 * n - 1), (1 << 8 * n - 1) - 1))
                    case _:
                        pass
            if (b.cpp == MIN_OF or b.cpp == MAX_OF) and len(args) == 2:
                first = self.expr(facts, args[0])
                second = self.expr(facts, args[1])
                if b.cpp == MIN_OF:
                    r = self.ranges.min(first.range, second.range)
                else:
                    r = self.ranges.max(first.range, second.range)
                return self.selected(args[0], first, args[1], second, r)
        for a in args:
            self.plain(facts, a)
        return self.by_type(x)

    def enum_int(self, enum: int, member: int) -> int | None:
        members = self.enums[enum].members
        if member < len(members):
            value = members[member][1]
            if isinstance(value, int):
                return value
        return None

    def read(self, facts: list[Fact], ty: Ty, line: int, col: int, v: Var) -> Info:
        r = self.type_range(v.ty)
        if r is not None:
            return self.fixed(r)
        if not is_int(ty):
            return Info(no_range(""), TAGGED)
        name = f"`{v.name}`"
        given = None if v.is_global or v.boxed else self.param_range(v)
        base = no_range(name + " is a local of the enclosing function")
        if v.is_global:
            base = no_range(name + " is a module variable")
        elif v.boxed:
            base = no_range(name + " is shared with a closure that assigns it")
        elif v.id in self.params:
            base = no_range(name + " is a parameter of plain int") if given is None else given
        elif v.id in self.env:
            base = self.env[v.id]
        elif v.id in self.locals:
            base = no_range(name + " has no range")
        r = cut(facts, v.id, base) if factable(v) else base
        machine = given is not None or (v.id in self.env and v.id in self.machine)
        i = Info(r, self.ranges.held(r) if machine else TAGGED)
        if self.report and (r.lo != base.lo or r.hi != base.hi):
            self.reads.append(Value(line, col, i))
        return i

    # -- conditions --

    def cond(self, facts: list[Fact], c: Expr) -> Truth:
        """Its operands are evaluated where they stand: the second operand of `and` under the facts of the first holding,
        of `or` under those of the first not holding."""
        match c.e:
            case Compare(op, a, b):
                ia = self.expr(facts, a)
                return self.pair(op, a, ia, b, self.expr(facts, b))
            case Chain(xs, ops):
                infos = [self.expr(facts, y) for y in xs]
                holds: list[Fact] = []
                for k, op in enumerate(ops):
                    holds += self.pair(op, xs[k], infos[k], xs[k + 1], infos[k + 1]).holds
                return Truth(holds, [])
            case BoolOp(xs, is_and):
                known: list[Fact] = []
                for y in xs:
                    t = self.cond(known + facts, y)
                    known += t.holds if is_and else t.fails
                return Truth(known, []) if is_and else Truth([], known)
            case Not(y):
                t = self.cond(facts, y)
                return Truth(t.fails, t.holds)
            case _:
                self.expr(facts, c)
                return Truth([], [])

    def pair(self, op: str, a: Expr, ia: Info, b: Expr, ib: Info) -> Truth:
        if op == "ne":
            return Truth([], self.about(a, ia, "eq", b, ib))
        if op not in TURNED:
            return Truth([], [])
        return Truth(self.about(a, ia, op, b, ib), self.about(a, ia, OPPOSITE[op], b, ib) if op in OPPOSITE else [])

    def about(self, a: Expr, ia: Info, op: str, b: Expr, ib: Info) -> list[Fact]:
        return dropped(self.unsure, self.side(a, op, b, ib) + self.side(b, TURNED[op], a, ia))

    def side(self, x: Expr, op: str, other: Expr, i: Info) -> list[Fact]:
        match x.e:
            case Local(v) if factable(v) and (is_int(other.ty) or self.type_range(other.ty) is not None):
                return [Fact(v.id, op, i.range.lo, i.range.hi, [v.id] + locals_in(other))]
            case _:
                return []

    # -- statements --

    def define(self, facts: list[Fact], v: Var, s: Stmt, r: Range, held: bool, vars: list[int]) -> Def:
        text = self.text
        d = Def(s.line, text(s.line, s.col), r, held)
        if v.id in self.locals:
            d.vars = vars
            d.deps = list(vars)
            for f in facts:
                d.deps.extend(f.vars)
            if v.id not in self.defs:
                self.defs[v.id] = []
            self.defs[v.id].append(d)
        return d

    def opaque(self, facts: list[Fact], v: Var, s: Stmt, why: str, x: Expr) -> None:
        """A definition that gives none for a plain int, the type's range for a fixed-width one."""
        r = self.type_range(v.ty)
        given = no_range(f"`{v.name}` is {why}") if r is None else r
        self.define(facts, v, s, given, False, locals_in(x)).opaque = True

    def count_of(self, v: Var) -> int:
        """2.6: how often the statement runs at most, outward through the loops around it, to an assignment before it in
        one of them; -1: no bound."""
        n = 1
        for f in reversed(self.frames):
            for s in f.body[: f.at]:
                match s.s:
                    case Assign(w, _) if w.id == v.id:
                        return n
                    case _:
                        pass
            if f.count < 0:
                return -1
            n *= f.count
        return n

    def block(self, facts: list[Fact], ss: list[Stmt]) -> list[Fact]:
        for s in ss:
            facts = self.stmt(facts, s)
        return facts

    def loop(self, facts: list[Fact], frame: Frame) -> None:
        self.frames.append(frame)
        for k, s in enumerate(frame.body):
            frame.at = k
            facts = self.stmt(facts, s)
        self.frames.pop()

    def stmt(self, facts: list[Fact], s: Stmt) -> list[Fact]:
        """A local that a `:=` in the statement binds: no fact about it holds in the statement or after it, whose operands
        may stand on either side of the binding."""
        comps: list[list[Stmt]] = []
        for x in stmt_exprs(s):
            add_comp_blocks(x, comps)
        bound: list[int] = []
        for b in comps:
            for t in b:
                add_assigned(t, bound)
        if len(bound) == 0:
            return self.walked(facts, s)
        saved = self.unsure
        self.unsure = bound + saved
        after = self.walked(dropped(bound, facts), s)
        self.unsure = saved
        return dropped(bound, after)

    def walked(self, facts: list[Fact], s: Stmt) -> list[Fact]:
        match s.s:
            case Assign(v, x):
                i = self.expr(facts, x)
                if v.id not in self.machine:
                    self.converts(x, i)
                d = self.define(facts, v, s, i.range, i.held != TAGGED, locals_in(x))
                d.plain = i.held == TAGGED and i.range.full() and self.ranges.small(i.range) and copies(x)
                return dropped([v.id], facts)
            case AugLocal(v, op, x):
                self.aug_local(facts, s, v, op, x)
                return dropped([v.id], facts)
            case Unpack(vs, x):
                self.expr(facts, x)
                self.unpack(facts, s, vs, x)
                return dropped([v.id for v in vs], facts)
            case ExprStmt(x):
                self.expr(facts, x)
                return facts
            case If(c, then, orelse):
                t = self.cond(facts, c)
                after_then = self.block(t.holds + facts, then)
                after_else = self.block(t.fails + facts, orelse)
                if leaves(then) and not leaves(orelse):
                    return after_else
                if leaves(orelse) and not leaves(then):
                    return after_then
                return dropped(defined_ids(then) + defined_ids(orelse), facts)
            case While(c, body):
                left = dropped(defined_ids([s]), facts)
                t = self.cond(left, c)
                self.loop(t.holds + left, Frame(body, -1, []))
                return left if has_break(body) else t.fails + left
            case ForRange(v, a, b, step, body):
                ia = self.expr(facts, a)
                ib = self.expr(facts, b)
                vars = locals_in(a) + locals_in(b)
                self.define(facts, v, s, self.position(ia.range, ib.range, step), True, vars)
                left = dropped(defined_ids([s]), facts)
                self.loop(left, Frame(body, steps(ia.range, ib.range, step), vars))
                return left
            case ForList(v, xs, body):
                self.expr(facts, xs)
                self.element(facts, s, v, xs)
                left = dropped(defined_ids([s]), facts)
                self.loop(left, Frame(body, 1 << LENGTH_BITS if has_length(xs.ty) else -1, []))
                return left
            case ForIter(v, xs, body):
                self.expr(facts, xs)
                self.opaque(facts, v, s, "the variable of a for over a generator", xs)
                left = dropped(defined_ids([s]), facts)
                self.loop(left, Frame(body, -1, []))
                return left
            case Try(body, hs, orelse, final):
                left = dropped(defined_ids([s]), facts)
                self.block(facts, body)
                for h in hs:
                    self.block(left, h.body)
                self.block(left, orelse)
                self.block(left, final)
                return left
            case With(m, target, _, _, body):
                self.expr(facts, m)
                self.block(self.given(facts, s, target, m, "the target of a with"), body)
                return dropped(defined_ids([s]), facts)
            case Yield(x, target):
                self.plain(facts, x)
                return self.given(facts, s, target, x, "what a yield or an await gives")
            case YieldFrom(x, target) | Await(x, target):
                self.expr(facts, x)
                return self.given(facts, s, target, x, "what a yield or an await gives")
            case SetField(o, x):
                self.expr(facts, o)
                self.plain(facts, x)
            case SetIndex(o, k, x):
                self.expr(facts, o)
                self.expr(facts, k)
                self.plain(facts, x)
            case AugField(o, f, op, x, owner):
                self.expr(facts, o)
                i = self.expr(facts, x)
                known = self.field_range(owner, f)
                if known is not None:
                    # (every value stored is inside the field's own range)
                    r = self.ranges.meet(self.ranges.binop(op, known, i.range, None), known)
                    if self.report:
                        self.augs[s.id] = Value(s.line, s.col, Info(r, TAGGED))
                elif is_int(f.ty):
                    text = self.text
                    own = self.type_range(f.ty)
                    none = no_range(f"`{text(o.line, o.col)}.{f.name}` is a field of plain int")
                    self.aug(s, op, none if own is None else own, i)
            case AugIndex(o, k, op, x):
                self.expr(facts, o)
                self.expr(facts, k)
                i = self.expr(facts, x)
                match o.ty:
                    case TList(TInt()) | TDict(_, TInt()):
                        self.aug(s, op, no_range("an element of plain int"), i)
                    case _:
                        pass
            case Return(value):
                if value is not None:
                    self.plain(facts, value)
            case Raise(exc, _):
                if exc is not None:
                    self.expr(facts, exc)
            case BaseInit(_, args, _):
                for x in args:
                    self.plain(facts, x)
            case Simple():
                pass
        return facts

    def given(self, facts: list[Fact], s: Stmt, target: Var | None, x: Expr, what: str) -> list[Fact]:
        if target is None:
            return facts
        self.opaque(facts, target, s, what, x)
        return dropped([target.id], facts)

    def aug(self, s: Stmt, op: str, r: Range, i: Info) -> None:
        """The value an augmented assignment stores where a plain int is."""
        if self.report:
            self.augs[s.id] = Value(s.line, s.col, Info(self.ranges.binop(op, r, i.range, None), TAGGED))

    def aug_local(self, facts: list[Fact], s: Stmt, v: Var, op: str, x: Expr) -> None:
        i = self.expr(facts, x)
        if v.id not in self.locals and not is_int(v.ty):
            return
        reporting = self.report
        self.report = False
        cur = self.read(facts, v.ty, s.line, s.col, v)
        self.report = reporting
        if v.id not in self.locals:
            # a parameter, a module variable, a boxed local: its operation has the operand's none
            self.aug(s, op, cur.range, i)
            return
        r = self.ranges.binop(op, cur.range, i.range, self.exponent(op, x))
        vars = [v.id] + locals_in(x)
        for f in self.frames:
            vars.extend(f.vars)
        d = self.define(facts, v, s, r, True, vars)
        d.op = op
        d.operand = i.range
        d.count = self.count_of(v)
        if self.report:
            # the value it stores: the operation's, within the local's own range
            held = TAGGED
            if v.id in self.env and self.env[v.id].full():
                whole = self.env[v.id]
                lo = higher(r.lo, whole.lo)
                hi = lower(r.hi, whole.hi)
                r = whole if less(hi, lo) else self.ranges.make(lo, hi)
                if v.id in self.machine:
                    held = self.ranges.held(whole)
            self.augs[s.id] = Value(s.line, s.col, Info(r, held))

    def unpack(self, facts: list[Fact], s: Stmt, vs: list[Var], x: Expr) -> None:
        match x.e:
            case Items(xs, False) if len(vs) == len(xs):
                # a, b = x, y: each target takes its own item, evaluated before any is stored (reported with the tuple)
                reporting = self.report
                self.report = False
                infos = [self.expr(facts, y) for y in xs]
                self.report = reporting
                for v, y, i in zip(vs, xs, infos):
                    if is_int(y.ty):
                        self.define(facts, v, s, i.range, False, locals_in(y))
                    else:
                        self.opaque(facts, v, s, "a target of an unpacking", y)
            case _:
                for v in vs:
                    self.opaque(facts, v, s, "a target of an unpacking", x)

    def position(self, a: Range, b: Range, step: int) -> Range:
        """A range() loop's variable. (A loop that never runs defines nothing: an empty range is left as its lower bound.)"""
        if step > 0:
            r = self.ranges.result([a, b], a.lo, plus(b.hi, MINUS_ONE))
        else:
            r = self.ranges.result([a, b], plus(b.lo, ONE), a.hi)
        return self.ranges.make(r.lo, r.lo) if r.full() and less(r.hi, r.lo) else r

    def element(self, facts: list[Fact], s: Stmt, v: Var, xs: Expr) -> None:
        r: Range | None = None
        match xs.ty:
            case TList(t) | TSet(t) | TFrozenSet(t) | TTupleOf(t) | TDict(t, _) | TDictView("keys", t, _):
                r = self.type_range(t)
            case TDictView("values", _, t):
                r = self.type_range(t)
            case TTuple(ts) if len(ts) > 0 and all(t == ts[0] for t in ts):
                r = self.type_range(ts[0])
            case _:
                pass
        if r is None:
            self.opaque(facts, v, s, "an element of plain int", xs)
        else:
            self.define(facts, v, s, r, True, locals_in(xs))


def add_assigned(s: Stmt, out: list[int]) -> None:
    match s.s:
        case Assign(v, _) if factable(v):
            out.append(v.id)
        case _:
            pass
    for b in sub_blocks(s):
        for t in b:
            add_assigned(t, out)


def has_length(t: Ty) -> bool:
    match t:
        case TList() | TSet() | TFrozenSet() | TTupleOf() | TTuple() | TDict() | TDictView():
            return True
        case TStr() | TBytes() | TByteArray() | TArray():
            return True
        case _:
            return False


def steps(a: Range, b: Range, step: int) -> int:
    """How often a range() loop runs at most; -1: no bound."""
    lo = a.lo if step > 0 else b.lo
    hi = b.hi if step > 0 else a.hi
    if lo.inf != 0 or hi.inf != 0:
        return -1
    return max(0, -(-(hi.n - lo.n) // abs(step)))


# -- the range of a local (2.5, 2.6) ---------------------------------------------------------------------------------------------


class LocalRange:
    """`how`: "" of its definitions' hull or rounds of them, "rule 3" of a count, else why it has none."""

    def __init__(self, var: Var, info: Info, how: str, has_range: bool, first_line: int) -> None:
        self.var = var
        self.info = info
        self.how = how
        self.has_range = has_range
        self.first_line = first_line


class Counted:
    """What rule 3 gives a local: a range, or why none."""

    def __init__(self, range: Range | None, why: str) -> None:
        self.range = range
        self.why = why


class How:
    def __init__(self, how: str, has_range: bool) -> None:
        self.how = how
        self.has_range = has_range


def toward_zero(d: Def) -> bool:
    """`v //= e` with e at least 1, `v >>= e` with e not negative."""
    lo = d.operand.lo
    return lo.inf == 0 and ((d.op == "floordiv" and lo.n >= 1) or (d.op == "rshift" and lo.n >= 0))


def moves_up(d: Def) -> bool:
    """`v += e` with e not negative, `v -= e` with e not positive."""
    e = d.operand
    return (d.op == "add" and sign(e.lo) >= 0) or (d.op == "sub" and sign(e.hi) <= 0)


def moves_down(d: Def) -> bool:
    e = d.operand
    return (d.op == "add" and sign(e.hi) <= 0) or (d.op == "sub" and sign(e.lo) >= 0)


def copies(x: Expr) -> bool:
    """Whether an expression gives a value that is held elsewhere already: a local's, an item's, one of two."""
    match x.e:
        case Local() | Index() | IfExp():
            return True
        case _:
            return False


class Components:
    """Tarjan's strongly connected components, dependencies first."""

    def __init__(self, nodes: list[int], succ: dict[int, list[int]]) -> None:
        self.succ = succ
        self.index: dict[int, int] = {}
        self.low: dict[int, int] = {}
        self.stack: list[int] = []
        self.out: list[list[int]] = []
        for v in nodes:
            if v not in self.index:
                self.visit(v)

    def visit(self, v: int) -> None:
        self.index[v] = len(self.index)
        self.low[v] = self.index[v]
        self.stack.append(v)
        for w in self.succ[v]:
            if w not in self.index:
                self.visit(w)
                self.low[v] = min(self.low[v], self.low[w])
            elif w in self.stack:
                self.low[v] = min(self.low[v], self.index[w])
        if self.low[v] == self.index[v]:
            at = self.stack.index(v)
            found = self.stack[at:]
            del self.stack[at:]
            found.reverse()
            self.out.append(found)


class Analysis:
    """The ranges of one function."""

    def __init__(
        self,
        ranges: Ranges,
        enums: list[Enum],
        text: Text,
        params: list[Var],
        body: list[Stmt],
        whole: Whole | None = None,
    ) -> None:
        self.ranges = ranges
        self.body = body
        self.walk = Walk(ranges, text, enums, whole)
        self.order: list[int] = []  # the analysed locals, by their first definitions
        self.deps: dict[int, list[int]] = {}
        self.how: dict[int, How] = {}
        # The walk's definitions of a local are good for it when every local it depends on was finished (settled or given
        # up) before the walk: one walk serves a run of components.
        self.finished: dict[int, int] = {}
        self.walked_at = 0
        self.locals: list[LocalRange] = []
        for v in params:
            self.walk.params[v.id] = True
        for v in defined_vars(body):
            if factable(v) and v.id not in self.walk.params and v.id not in self.walk.locals:
                self.walk.locals[v.id] = v
                self.order.append(v.id)
        self.settle()
        self.hold()
        self.finish()

    def defs(self, v: int) -> list[Def]:
        return self.walk.defs[v] if v in self.walk.defs else []

    def hull(self, ds: list[Def]) -> Range:
        if len(ds) == 0:
            return no_range("it is never defined")
        r = ds[0].range
        for d in ds[1:]:
            r = self.ranges.hull(r, d.range)
        return r

    def fresh_walk(self) -> None:
        self.walk.run(self.body)
        self.walked_at = len(self.finished)

    def settle(self) -> None:
        # the graph, from a walk where no local has a range (which locals a definition mentions does not depend on them)
        self.walk.run(self.body)
        for v in self.order:
            known: dict[int, bool] = {}
            for d in self.defs(v):
                for w in d.deps:
                    if w in self.walk.locals:
                        known[w] = True
            self.deps[v] = sorted(known)
        for comp in Components(self.order, self.deps).out:
            if len(comp) == 1 and comp[0] not in self.deps[comp[0]]:
                v = comp[0]
                if not all(w in self.finished and self.finished[w] <= self.walked_at for w in self.deps[v]):
                    self.fresh_walk()
                r = self.hull(self.defs(v))
                self.walk.env[v] = r
                self.how[v] = How("", r.full())
            else:
                self.rounds(comp)
            for v in comp:
                self.finished[v] = len(self.finished) + 1

    def rounds(self, unsettled: list[int]) -> None:
        """Each round from the state at its start: the locals whose definitions all have a range, else rule 3's."""
        while len(unsettled) > 0:
            self.fresh_walk()
            settled: dict[int, Range] = {}
            for v in unsettled:
                ds = self.defs(v)
                if len(ds) > 0 and all(d.range.full() for d in ds):
                    settled[v] = self.hull(ds)
            how = ""
            if len(settled) == 0:
                how = "rule 3"
                for v in unsettled:
                    ds = self.defs(v)
                    r = self.rule3(ds).range
                    w = self.one_way(ds)
                    if r is not None and w is not None:
                        settled[v] = self.ranges.meet(w, r)
                    elif r is not None:
                        settled[v] = r
                    elif w is not None:
                        settled[v] = w
            if len(settled) == 0:
                break
            for v, given in settled.items():
                self.walk.env[v] = given
                self.how[v] = How(how, True)
            unsettled = [v for v in unsettled if v not in settled]
        # what is left has no range (rule 4): the reason, from the last walk
        for v in unsettled:
            ds = self.defs(v)
            self.how[v] = How(self.why_none(v, ds), False)
            # it keeps what the last round's walk gives its definitions, where it and the other unsettled locals had none:
            # sound, and possibly one bound (`while k < 10: k += 1` leaves k at most 10)
            h = self.hull(ds)
            if h.lo != NEG_INF or h.hi != POS_INF:
                self.walk.env[v] = Range(h.lo, h.hi, f"`{self.walk.locals[v].name}` has no range")

    def why_none(self, v: int, ds: list[Def]) -> str:
        for d in ds:
            if d.op == "" and not d.range.full():
                if v in d.vars and not d.opaque:
                    return f"`{d.text}` on line {d.line} depends on itself through `=`"
                break
        r = self.rule3(ds)
        return r.why if r.range is None else "it depends on locals that have none"

    def rule3(self, ds: list[Def]) -> Counted:
        """2.6: rule 3 on an unsettled local, from a walk where it and the other unsettled locals have no range.
        An augmented assignment whose value has a range whatever v is (`v %= 97`, `v &= 0xFF`) counts as a base
        definition; one that moves v toward 0 keeps v in the hull of the rest and 0."""
        base: list[Def] = []
        resets: list[Def] = []
        counted: list[Def] = []
        shrinks = False
        for d in ds:
            if d.op == "":
                base.append(d)
            elif d.op != "add" and d.op != "sub" and d.range.full():
                resets.append(d)
            elif toward_zero(d):
                shrinks = True
            else:
                counted.append(d)
        for d in base:
            if not d.range.full():
                return Counted(None, f"`{d.text}` on line {d.line} has none: {d.range.why}")
        if len(base) == 0:
            return Counted(None, "it has no definition but augmented assignments")
        for d in counted:
            if d.op != "add" and d.op != "sub":
                only = "only += and -= are counted (rule 3; //= and >>= only toward 0)"
                return Counted(None, f"`{d.text}` on line {d.line} depends on itself, and {only}")
            if not d.operand.full():
                return Counted(None, f"in `{d.text}` on line {d.line}, {d.operand.why}")
            if d.count < 0:
                loop = "is in a loop without a bound (a while, or a for over a generator)"
                return Counted(None, f"`{d.text}` on line {d.line} {loop}")
        h = self.hull(base + resets)
        if shrinks:
            h = self.ranges.hull(h, self.ranges.of(0, 0))
        lo = h.lo
        hi = h.hi
        for d in counted:
            e = self.ranges.neg(d.operand) if d.op == "sub" else d.operand
            lo = plus(lo, lower(ZERO, times(fin(d.count), e.lo)))
            hi = plus(hi, higher(ZERO, times(fin(d.count), e.hi)))
        r = self.ranges.make(lo, hi)
        if not r.full():
            return Counted(None, f"the sum its counts give leaves {self.ranges.wide} bits")
        if not self.ranges.wrapping(r).full():
            bits = self.ranges.ints.bits
            return Counted(None, f"the sum its counts give may leave {bits} bits, where an int wraps (int = {bits})")
        return Counted(r, "")

    def one_way(self, ds: list[Def]) -> Range | None:
        """2.6: a local that only goes one way, whatever the number of rounds: every `+=` and `-=` of it moves it up (or
        every one down), so it is never below (above) what its other definitions give; its other end is what they and the
        facts in force at each step leave, from a walk where it and the other unsettled locals have no range."""
        base = [d for d in ds if d.op == "" or d.range.full()]
        moved = [d for d in ds if d.op != "" and not d.range.full()]
        if len(base) == 0 or not all(d.range.full() for d in base):
            return None
        b = self.hull(base)
        h = self.hull(ds)
        if all(moves_up(d) for d in moved):
            r = self.ranges.make(b.lo, h.hi)
        elif all(moves_down(d) for d in moved):
            r = self.ranges.make(h.lo, b.hi)
        else:
            return None
        return r if r.full() and self.ranges.wrapping(r).full() else None

    def held(self, v: int) -> bool:
        ds = self.defs(v)
        if not all(d.held or d.plain for d in ds):
            return False
        return is_hidden(self.walk.locals[v].name) or any(d.held for d in ds)

    def hold(self) -> None:
        """2.7: a local is held as a machine integer when it has a range and every definition is one, but for plain copies
        of small tagged ints beside one that is, or in a local of the compiler's own."""
        machine = self.walk.machine
        for v in self.order:
            if v in self.walk.env and self.walk.env[v].full():
                machine[v] = True
        changed = True
        while changed:
            changed = False
            self.walk.run(self.body)
            for v in self.order:
                if v in machine and not self.held(v):
                    del machine[v]
                    changed = True

    def finish(self) -> None:
        """The last walk, which records."""
        self.walk.report = True
        self.walk.run(self.body)
        for v in self.order:
            ds = self.defs(v)
            r = self.walk.env[v] if v in self.walk.env else no_range("")
            h = self.how[v]
            how = h.how
            if not h.has_range and how == "":
                # a hull without a range: the definition that has none
                how = "it depends on locals that have none"
                for d in ds:
                    if not d.range.full():
                        how = f"`{d.text}` on line {d.line} has none: {d.range.why}"
                        break
            held = self.ranges.held(r) if v in self.walk.machine else TAGGED
            first = ds[0].line if len(ds) > 0 else 0
            self.locals.append(LocalRange(self.walk.locals[v], Info(r, held), how, h.has_range, first))
