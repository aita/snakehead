# SPDX-License-Identifier: MIT
"""The table of instructions: each one's text, operands, types, rule and meaning, once.

The parser, the printer, the verifier, the interpreter and the backends' questions ("is it
pure?") all read these entries; none of them has a list of its own. An op that a module defines in
MIR (`ext.py` has two) is an entry whose signature and body are its `Op`. An entry of the core may
have a `library`: MIR text of a function that does the same, for a backend without the instruction.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from enum import Enum

from snkbe import bits
from snkbe.ir import Function, Generic, Inst, Module, Sig, Value, type_of
from snkbe.lexer import Token
from snkbe.layout import Array, Layout, Layouts, MirError, Named, show_layout
from snkbe.machine import Machine, Ptr, Scalar, Trap, Undefined
from snkbe.ty import Kind, Type, core_type, is_float, is_int, is_ptr, is_scalar, show_type


class Part(Enum):
    """One piece of an instruction's text."""

    TYPE = "type"  # T, where the operands do not give it: on the result, or `::<i64>`
    ARG = "arg"  # the next operand
    ARGS = "args"  # the rest of the operands
    LIST = "list"  # the same, bare, behind `return`
    PRED = "pred"  # the name says it: `lt_s`
    ALIGN = "align"  # `align: 1`, left out where natural
    LAYOUT = "layout"  # `::<Point>`
    CHAIN = "chain"  # an address and its path: `p[i].x`
    CALLEE = "callee"  # `call name`
    SIG = "sig"  # `::<fn(i64) -> i64>`
    TARGET = "target"  # `'block(a, b)`
    CASES = "cases"  # `0 => { .. } _ => { .. }`


class Arg(Enum):
    """What the type of an operand or a result has to be."""

    T = "T"
    SOURCE = "source"  # a conversion's operand: of the entry's `source` class
    COND = "i8"  # a truth value: 0, or anything else
    PTR = "ptr"
    FNPTR = "ptr<code>"
    INT = "int"  # of any width


class Class(Enum):
    """The types T (or a conversion's source) may be."""

    INT = "an integer"
    FLOAT = "a float"
    PTR = "a pointer"
    INT_PTR = "an integer or a pointer"
    SCALAR = "a scalar"


class Effect(Enum):
    PURE = "pure"  # may be moved, repeated or left out
    READ = "read"  # reads memory
    WRITE = "write"  # writes memory, or calls
    END = "end"  # ends a block


# what an op may do: the words of its attributes. `reads(x)` and `writes(x)` name the memory, `any` is all of it
FLAGS = ["allocates", "collects", "raises", "runs"]


@dataclass
class Effects:
    """What an instruction does beside its results; nothing: it may be moved, repeated or left out."""

    reads: list[str] = field(default_factory=list)
    writes: list[str] = field(default_factory=list)
    flags: list[str] = field(default_factory=list)  # of FLAGS: may allocate, collect, raise, run the program's code

    def pure(self) -> bool:
        return not self.reads and not self.writes and not self.flags

    def add(self, other: Effects) -> None:
        for have, more in [(self.reads, other.reads), (self.writes, other.writes), (self.flags, other.flags)]:
            for x in more:
                if x not in have:
                    have.append(x)

    def covers(self, other: Effects) -> bool:
        for have, more in [(self.reads, other.reads), (self.writes, other.writes)]:
            if "any" not in have and any(x not in have for x in more):
                return False
        return all(x in self.flags for x in other.flags)

    def show(self) -> str:
        words = [f"{word}({', '.join(names)})" for word, names in [("reads", self.reads), ("writes", self.writes)] if names]
        return ", ".join(words + self.flags) or "pure"


def anything() -> Effects:
    return Effects(["any"], ["any"], list(FLAGS))


Meaning = Callable[[Machine, Inst, list[Scalar]], list[Scalar]]
Choose = Callable[[Inst, list[Scalar]], int]
Rule = Callable[[Layouts, Inst, list[Type]], str]


@dataclass
class LibFn:
    """A MIR function that does what an instruction does, with its operands as parameters."""

    name: str
    text: str


@dataclass(frozen=True)
class Range:
    """What is known of an integer: its least and greatest value (signed), and how many low bits are 0."""

    lo: int
    hi: int
    zeros: int = 0


Facts = Callable[[Inst, list[Range]], list[Range]]
Choice = Callable[[Inst, list[Range]], str]


@dataclass
class InstDef:
    name: str
    doc: str
    syntax: list[Part]
    args: list[Arg]
    results: list[Arg]
    of: Class | None  # what T may be; None: the instruction has no T
    effect: Effect
    meaning: Meaning | None = None  # None: the interpreter's own (calls and `ret`), or `choose`
    choose: Choose | None = None  # a branch's meaning: which of its targets
    source: Class | None = None
    preds: list[str] = field(default_factory=list)
    rule: Rule | None = None  # what the types above do not say: "" or what is wrong
    library: Callable[[Inst], LibFn | None] | None = None
    settings: list[str] = field(default_factory=list)  # the names of those a use may have, `mem: items`
    op: Op | None = None  # it is defined in MIR: its signature and its body are there
    # what an extension may tell the pass `ranges` of its op (the core's are in ranges.py)
    facts: Facts | None = None  # its results' ranges, from its operands'; None: nothing is known
    cheaper: Choice | None = None  # the op that does the same for such operands, or ""
    order: Choice | None = None  # the predicate of `icmp` that its result is of such operands, or ""


@dataclass
class Bound:
    """One of an op's generics: a type of a class, or a number of a type."""

    name: str
    of: Class | None
    number: Type | None


@dataclass
class Op:
    """An operation defined in MIR (docs/design/mir-ops.md). The body is kept as words, and read for each
    choice of its generics: so it is checked with the types it has (`instance`, in `parser.py`)."""

    name: str  # `sat::add`
    home: str  # `sat`
    bounds: list[Bound]
    params: list[Value]  # a generic type is a Kind.PARAM
    results: list[Type]
    effects: Effects
    commutes: bool
    text: str  # all of the definition, as written
    body: list[Token]
    scope: Module  # the module it is defined in: what its names mean
    said: bool  # its effects are written, and not found from its body
    # what the names of its body mean, as the parser has them: types, the linker's names, signatures
    symbols: dict[str, Type] = field(default_factory=dict)
    linked: dict[str, str] = field(default_factory=dict)
    sigs: dict[str, Sig] = field(default_factory=dict)
    made: dict[str, Function] = field(default_factory=dict)  # the body, by the choice of generics


def bind(t: Type, env: dict[str, Generic]) -> Type:
    """A type of an op's signature, its generics being these."""
    if t.kind == Kind.PARAM and t.name in env:
        bound = env[t.name]
        if isinstance(bound, Type):
            return bound
    return t


def bindings(op: Op, inst: Inst) -> dict[str, Generic]:
    env: dict[str, Generic] = {}
    for i in range(min(len(op.bounds), len(inst.generics))):
        env[op.bounds[i].name] = inst.generics[i]
    return env


def in_class(t: Type, c: Class) -> bool:
    match c:
        case Class.INT:
            return is_int(t) and not t.lang
        case Class.FLOAT:
            return is_float(t) and not t.lang
        case Class.PTR:
            return is_ptr(t) and not t.lang
        case Class.INT_PTR:
            return (is_int(t) or is_ptr(t)) and not t.lang
        case Class.SCALAR:
            return is_scalar(t)


class Table:
    def __init__(self, defs: list[InstDef]) -> None:
        self.defs: dict[str, InstDef] = {}
        self.types: dict[str, Type] = {}  # the language types of the modules that were read
        self.modules: dict[str, Module] = {}  # ... and those that define ops or types, by name
        for d in defs:
            self.add(d)

    def add(self, d: InstDef) -> None:
        if d.name in self.defs:
            raise MirError(f"the instruction '{d.name}' is defined twice")
        self.defs[d.name] = d

    def get(self, name: str) -> InstDef:
        if name not in self.defs:
            raise MirError(f"no instruction '{name}'")
        return self.defs[name]


# ---- reading operands


def int_of(v: Scalar) -> int:
    assert isinstance(v, int)
    return v


def float_of(v: Scalar) -> float:
    assert isinstance(v, float)
    return v


def ptr_of(v: Scalar) -> Ptr:
    assert isinstance(v, Ptr)
    return v


def t_of(inst: Inst) -> Type:
    assert inst.type is not None
    return inst.type


def layout_of(inst: Inst) -> Layout:
    lay = inst.layout
    assert lay is not None
    return lay


def truth(b: bool) -> list[Scalar]:
    return [1 if b else 0]


# ---- makers of entries, by shape

IntOp = Callable[[int, int, int], int]  # a, b, width


def int_binary(name: str, doc: str, op: IntOp) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        n = t_of(inst).bits
        return [bits.wrap(op(int_of(a[0]), int_of(a[1]), n), n)]

    two = [Part.ARG, Part.ARG]
    return InstDef(name, doc, two, [Arg.T, Arg.T], [Arg.T], Class.INT, Effect.PURE, meaning)


def int_unary(name: str, doc: str, op: Callable[[int, int], int]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [op(int_of(a[0]), t_of(inst).bits)]

    return InstDef(name, doc, [Part.ARG], [Arg.T], [Arg.T], Class.INT, Effect.PURE, meaning)


def float_binary(name: str, doc: str, op: Callable[[float, float], float]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [bits.round_to(op(float_of(a[0]), float_of(a[1])), t_of(inst).bits)]

    two = [Part.ARG, Part.ARG]
    return InstDef(name, doc, two, [Arg.T, Arg.T], [Arg.T], Class.FLOAT, Effect.PURE, meaning)


def float_unary(name: str, doc: str, op: Callable[[float], float]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [bits.round_to(op(float_of(a[0])), t_of(inst).bits)]

    return InstDef(name, doc, [Part.ARG], [Arg.T], [Arg.T], Class.FLOAT, Effect.PURE, meaning)


Overflow = Callable[[int, int, int, int], bool]  # a, b, the wrapped result, width


def with_overflow(name: str, doc: str, op: Callable[[int, int], int], over: Overflow) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        x, y, n = int_of(a[0]), int_of(a[1]), t_of(inst).bits
        r = bits.wrap(op(x, y), n)
        return [r, 1 if over(x, y, r, n) else 0]

    two = [Part.ARG, Part.ARG]
    results = [Arg.T, Arg.COND]
    return InstDef(name, doc, two, [Arg.T, Arg.T], results, Class.INT, Effect.PURE, meaning)


Convert = Callable[[Machine, Type, Type, Scalar], Scalar]  # from, to


def conversion(name: str, doc: str, source: Class, to: Class, rule: Rule, op: Convert) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [op(m, type_of(inst.args[0]), t_of(inst), a[0])]

    parts = [Part.TYPE, Part.ARG]
    d = InstDef(name, doc, parts, [Arg.SOURCE], [Arg.T], to, Effect.PURE, meaning)
    d.source = source
    d.rule = rule
    return d


# ---- rules


def no_rule(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return ""


def widens(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if t_of(inst).bits > types[0].bits else "the result has to be wider"


def narrows(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if t_of(inst).bits < types[0].bits else "the result has to be narrower"


def same_width(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if t_of(inst).bits == types[0].bits else "the widths differ"


def raw(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "the layout is logical: no raw pointers" if lay.data.logical else ""


def pointer_width(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    if lay.data.logical:
        return raw(lay, inst, types)
    if lay.data.bits(types[0]) != lay.data.bits(t_of(inst)):
        return "the integer has to be as wide as the pointer"
    return ""


def alignment(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    a = inst.align
    lay.data.size(t_of(inst))
    if a < 0 or a & (a - 1):
        return "an alignment is a power of two"
    return raw(lay, inst, types) if a else ""


def pointer_order(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    if is_ptr(types[0]) and inst.pred[0] == "s":
        return "pointers have no signed order"
    return ""


def fill_unit(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    if types[1].bits != lay.data.unit:
        return f"the value has to be one address unit, i{lay.data.unit}"
    return ""


def placed(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    lay.place(layout_of(inst))
    return ""


def chain_layout(lay: Layouts, inst: Inst) -> None:
    """Walks an access chain, raising where a step does not fit what it steps into."""
    at = layout_of(inst)
    for step in inst.path:
        if step != "":
            at = lay.field(at, step).layout
        elif isinstance(at, Array):
            at = at.element
        else:
            raise MirError(f"{show_layout(at)} is no array to index")


def chained(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    chain_layout(lay, inst)
    return ""


# ---- meanings


def compare(pred: str, less: bool, equal: bool) -> bool:
    """A predicate's answer, its sign letter left out."""
    match pred:
        case "eq":
            return equal
        case "ne":
            return not equal
        case "lt":
            return less
        case "le":
            return less or equal
        case "gt":
            return not (less or equal)
        case _:
            return not less


def mean_icmp(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    x, y = a[0], a[1]
    if isinstance(x, Ptr):
        there = ptr_of(y).addr
        return truth(compare(inst.pred.removeprefix("u"), x.addr < there, x.addr == there))
    p, q = int_of(x), int_of(y)
    if inst.pred.startswith("u"):
        return truth(compare(inst.pred[1:], bits.ult(p, q, t_of(inst).bits), p == q))
    return truth(compare(inst.pred.removeprefix("s"), p < q, p == q))


def mean_fcmp(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    x, y = float_of(a[0]), float_of(a[1])
    if x != x or y != y:
        return truth(inst.pred == "ne")
    return truth(compare(inst.pred, x < y, x == y))


def mean_select(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    return [a[1] if int_of(a[0]) != 0 else a[2]]


def divide_by(b: int) -> None:
    if b == 0:
        raise Undefined("division by zero")


def quotient_s(a: int, b: int, n: int) -> int:
    divide_by(b)
    if b == -1 and a == bits.least(n):
        raise Undefined("the quotient of the least integer and -1 does not fit")
    return bits.sdiv(a, b)


def remainder_s(a: int, b: int, n: int) -> int:
    divide_by(b)
    return 0 if b == -1 else a - bits.sdiv(a, b) * b


def quotient_u(a: int, b: int, n: int) -> int:
    divide_by(b)
    return bits.udiv(a, b, n)


def remainder_u(a: int, b: int, n: int) -> int:
    divide_by(b)
    return a - bits.udiv(a, b, n) * b


def zero_extend(m: Machine, source: Type, to: Type, v: Scalar) -> Scalar:
    return int_of(v) & ((1 << source.bits) - 1)


def mean_load(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    return [m.load(t_of(inst), ptr_of(a[0]), inst.align)]


def mean_store(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    m.store(t_of(inst), a[0], ptr_of(a[1]), inst.align)
    return []


def units(v: Scalar, width: int) -> int:
    """A size: an unsigned count of address units."""
    return int_of(v) & ((1 << width) - 1)


def mean_memcpy(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    size = units(a[2], type_of(inst.args[2]).bits)
    m.copy(ptr_of(a[0]), ptr_of(a[1]), size, inst.op == "memmove")
    return []


def mean_memset(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    m.fill(ptr_of(a[0]), int_of(a[1]), units(a[2], type_of(inst.args[2]).bits))
    return []


def mean_ptradd(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    return [m.move(ptr_of(a[0]), t_of(inst).name, int_of(a[1]))]


def mean_addr(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    at = layout_of(inst)
    offset = 0
    k = 1
    for step in inst.path:
        if step != "":
            assert isinstance(at, Named)
            offset += m.layouts.placed[at.name].offsets[step]
            at = m.layouts.field(at, step).layout
            continue
        assert isinstance(at, Array)
        i = int_of(a[k])
        k += 1
        if at.count is not None and not 0 <= i < at.count:
            raise Undefined(f"index {i} into {show_layout(at)}")
        offset += i * m.layouts.place(at.element).size
        at = at.element
    return [m.move(ptr_of(a[0]), t_of(inst).name, offset)]


def mean_slot(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    p = m.layouts.place(layout_of(inst))
    return [m.allocate(f"slot {inst.results[0].name}", t_of(inst).name, p.size, p.align, True)]


def mean_trap(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    raise Trap("trap")


def mean_unreachable(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    raise Undefined("unreachable is reached")


def choose_switch(inst: Inst, a: list[Scalar]) -> int:
    n = int_of(a[0])
    for i in range(len(inst.cases)):
        if inst.cases[i] == n:
            return i
    return len(inst.cases)


def same(m: Machine, source: Type, to: Type, v: Scalar) -> Scalar:
    return v


# ---- the 64-bit products' overflow, for targets with no 128-bit product


def mul_library(inst: Inst) -> LibFn | None:
    t = show_type(t_of(inst))
    if inst.op == "mul_ovf":
        name = f"snkbe_mul_ovf_{t}"
        least = bits.least(t_of(inst).bits)
        minus = f"if eq(a, -1) {{ least = eq(b, {least}); return r, least; }}"
        div = "sdiv"
    else:
        name = f"snkbe_mul_ovfu_{t}"
        minus, div = "", "udiv"
    return LibFn(
        name,
        f"""
fn {name}(a: {t}, b: {t}) -> ({t}, i8) {{
    r = mul(a, b);
    if eq(a, 0) {{ return r, 0; }}
    {minus}
    return r, ne({div}(r, a), b);
}}
""",
    )


# ---- the core table


ICMP = ["eq", "ne", "slt", "sle", "sgt", "sge", "ult", "ule", "ugt", "uge"]
FCMP = ["eq", "ne", "lt", "le", "gt", "ge"]


def arithmetic() -> list[InstDef]:
    out = [
        int_binary("add", "wraps", lambda a, b, n: a + b),
        int_binary("sub", "wraps", lambda a, b, n: a - b),
        int_binary("mul", "wraps", lambda a, b, n: a * b),
        int_binary("sdiv", "truncates; by 0, or least / -1: undefined", quotient_s),
        int_binary("srem", "the dividend's sign; by 0: undefined", remainder_s),
        int_binary("udiv", "by 0: undefined", quotient_u),
        int_binary("urem", "by 0: undefined", remainder_u),
        int_binary("and", "", lambda a, b, n: a & b),
        int_binary("or", "", lambda a, b, n: a | b),
        int_binary("xor", "", lambda a, b, n: a ^ b),
        int_binary("shl", "the count modulo the width", lambda a, b, n: a << (b & (n - 1))),
        int_binary(
            "lshr", "the count modulo the width", lambda a, b, n: bits.lshr(a, b & (n - 1), n)
        ),
        int_binary("ashr", "the count modulo the width", lambda a, b, n: a >> (b & (n - 1))),
        int_unary("clz", "leading zeros; the width for 0", bits.clz),
        int_unary("ctz", "trailing zeros; the width for 0", bits.ctz),
        int_unary("popcnt", "ones", bits.popcnt),
        with_overflow(
            "add_ovf",
            "and whether the signed sum wrapped",
            lambda a, b: a + b,
            lambda a, b, r, n: bits.add_overflows(a, b, r),
        ),
        with_overflow(
            "sub_ovf",
            "and whether the signed difference wrapped",
            lambda a, b: a - b,
            lambda a, b, r, n: bits.sub_overflows(a, b, r),
        ),
        with_overflow(
            "mul_ovf", "and whether the signed product wrapped", lambda a, b: a * b, bits.mul_overflows
        ),
        with_overflow(
            "add_ovfu",
            "and the carry",
            lambda a, b: a + b,
            lambda a, b, r, n: bits.ult(r, a, n),
        ),
        with_overflow(
            "sub_ovfu",
            "and the borrow",
            lambda a, b: a - b,
            lambda a, b, r, n: bits.ult(a, b, n),
        ),
        with_overflow(
            "mul_ovfu",
            "and whether the unsigned product wrapped",
            lambda a, b: a * b,
            bits.umul_overflows,
        ),
        float_binary("fadd", "", lambda a, b: a + b),
        float_binary("fsub", "", lambda a, b: a - b),
        float_binary("fmul", "", lambda a, b: a * b),
        float_binary("fdiv", "", bits.fdiv),
        float_unary("fneg", "flips the sign", lambda a: -a),
        float_unary("fabs", "clears the sign", lambda a: abs(a)),
        float_unary("fsqrt", "", bits.fsqrt),
        float_unary("ffloor", "", bits.ffloor),
        float_unary("fceil", "", bits.fceil),
        float_unary("ftrunc", "", bits.ftrunc),
        float_unary("fnearest", "ties to even", bits.fnearest),
    ]
    for d in out:
        if d.name in ["mul_ovf", "mul_ovfu"]:
            d.library = mul_library
    return out


def comparisons() -> list[InstDef]:
    two = [Part.PRED, Part.ARG, Part.ARG]
    pair = [Arg.T, Arg.T]
    icmp = InstDef(
        "icmp", "1 or 0", two, pair, [Arg.COND], Class.INT_PTR, Effect.PURE, mean_icmp
    )
    icmp.preds = ICMP
    icmp.rule = pointer_order
    fcmp = InstDef(
        "fcmp",
        "1 or 0; with a NaN only `ne` holds",
        two,
        pair,
        [Arg.COND],
        Class.FLOAT,
        Effect.PURE,
        mean_fcmp,
    )
    fcmp.preds = FCMP
    select = InstDef(
        "select",
        "the second operand if the first is not 0, else the third",
        [Part.ARG, Part.ARG, Part.ARG],
        [Arg.COND, Arg.T, Arg.T],
        [Arg.T],
        Class.SCALAR,
        Effect.PURE,
        mean_select,
    )
    return [icmp, fcmp, select]


def conversions() -> list[InstDef]:
    i, f, p = Class.INT, Class.FLOAT, Class.PTR
    return [
        conversion("sext", "sign-extends", i, i, widens, same),
        conversion("zext", "zero-extends", i, i, widens, zero_extend),
        conversion(
            "trunc", "drops the high bits", i, i, narrows, lambda m, s, t, v: bits.wrap(int_of(v), t.bits)
        ),
        conversion("fext", "exact", f, f, widens, same),
        conversion(
            "fround", "to the nearest", f, f, narrows, lambda m, s, t, v: bits.f32_round(float_of(v))
        ),
        conversion(
            "stof", "a signed integer, to the nearest float", i, f, no_rule,
            lambda m, s, t, v: bits.int_to_float(int_of(v), t.bits),
        ),
        conversion(
            "utof", "an unsigned integer, to the nearest float", i, f, no_rule,
            lambda m, s, t, v: bits.uint_to_float(int_of(v), s.bits, t.bits),
        ),
        conversion(
            "ftos", "truncates and saturates; a NaN gives 0", f, i, no_rule,
            lambda m, s, t, v: bits.float_to_int(float_of(v), t.bits),
        ),
        conversion(
            "ftou", "truncates and saturates, unsigned; a NaN gives 0", f, i, no_rule,
            lambda m, s, t, v: bits.float_to_uint(float_of(v), t.bits),
        ),
        conversion(
            "bitsf", "a float's bits", f, i, same_width,
            lambda m, s, t, v: bits.float_bits(float_of(v), s.bits),
        ),
        conversion(
            "fbits", "the float of these bits", i, f, same_width,
            lambda m, s, t, v: bits.bits_float(int_of(v), t.bits),
        ),
        conversion(
            "ptoi", "a pointer's address", p, i, pointer_width,
            lambda m, s, t, v: bits.wrap(ptr_of(v).addr, t.bits),
        ),
        conversion(
            "reinterpret", "the same bits as a language's type, or as what it is made of", Class.SCALAR, Class.SCALAR,
            lambda lay, inst, types: "" if core_type(t_of(inst)) == core_type(types[0]) else "the types are not made of the same", same,
        ),
        conversion(
            "itop", "the pointer at an address", i, p,
            lambda lay, inst, types: pointer_width(lay, inst, types),
            lambda m, s, t, v: m.find(t.name, int_of(v) & ((1 << s.bits) - 1)),
        ),
    ]


def memory() -> list[InstDef]:
    load = InstDef(
        "load",
        "out of bounds, unaligned, or of what was never written: undefined",
        [Part.TYPE, Part.ARG, Part.ALIGN],
        [Arg.PTR],
        [Arg.T],
        Class.SCALAR,
        Effect.READ,
        mean_load,
    )
    load.rule = alignment
    load.settings = ["mem"]
    store = InstDef(
        "store",
        "the first operand at the second; out of bounds, unaligned: undefined",
        [Part.ARG, Part.ARG, Part.ALIGN],
        [Arg.T, Arg.PTR],
        [],
        Class.SCALAR,
        Effect.WRITE,
        mean_store,
    )
    store.rule = alignment
    store.settings = ["mem"]
    slot = InstDef(
        "slot",
        "memory of the call's own, of a layout; only in the entry block",
        [Part.LAYOUT],
        [],
        [Arg.T],
        Class.PTR,
        Effect.PURE,
        mean_slot,
    )
    slot.rule = placed
    addr = InstDef(
        "addr",
        "the address a chain of fields and indexes leads to; an index past a counted array: "
        "undefined",
        [Part.LAYOUT, Part.CHAIN],
        [Arg.T],
        [Arg.T],
        Class.PTR,
        Effect.PURE,
        mean_addr,
    )
    addr.rule = chained
    ptradd = InstDef(
        "ptradd",
        "moves a pointer by address units (signed); wraps",
        [Part.ARG, Part.ARG],
        [Arg.T, Arg.INT],
        [Arg.T],
        Class.PTR,
        Effect.PURE,
        mean_ptradd,
    )
    ptradd.rule = raw
    out = [load, store, slot, addr, ptradd]
    for name, doc in [
        ("memcpy", "to, from, size (unsigned); overlapping: undefined"),
        ("memmove", "to, from, size (unsigned)"),
    ]:
        three = [Part.ARG, Part.ARG, Part.ARG]
        args = [Arg.PTR, Arg.PTR, Arg.INT]
        out.append(InstDef(name, doc, three, args, [], None, Effect.WRITE, mean_memcpy, None, None, [], raw))
    three = [Part.ARG, Part.ARG, Part.ARG]
    args = [Arg.PTR, Arg.INT, Arg.INT]
    fill = InstDef("memset", "to, value, size (unsigned)", three, args, [], None, Effect.WRITE, mean_memset)
    fill.rule = fill_unit
    out.append(fill)
    return out


def control() -> list[InstDef]:
    end = Effect.END
    return [
        InstDef("call", "", [Part.CALLEE, Part.ARGS], [], [], None, Effect.WRITE),
        InstDef(
            "call_indirect",
            "through a function's address; another signature: undefined",
            [Part.SIG, Part.ARG, Part.ARGS],
            [Arg.FNPTR],
            [],
            None,
            Effect.WRITE,
        ),
        InstDef("br", "", [Part.TARGET], [], [], None, end, None, lambda inst, a: 0),
        InstDef(
            "brif",
            "to the first target if the operand is not 0, else to the second",
            [Part.ARG, Part.TARGET, Part.TARGET],
            [Arg.COND],
            [],
            None,
            end,
            None,
            lambda inst, a: 0 if int_of(a[0]) != 0 else 1,
        ),
        InstDef(
            "switch",
            "to the operand's case, or to the last target",
            [Part.ARG, Part.CASES],
            [Arg.T],
            [],
            Class.INT,
            end,
            None,
            choose_switch,
        ),
        InstDef("ret", "", [Part.LIST], [], [], None, end),
        InstDef("trap", "stops the program", [], [], [], None, end, mean_trap),
        InstDef("unreachable", "reached: undefined", [], [], [], None, end, mean_unreachable),
    ]


def core_table() -> Table:
    return Table(arithmetic() + comparisons() + conversions() + memory() + control())


def natural(lay: Layouts, inst: Inst) -> int:
    """An access's alignment."""
    return inst.align if inst.align else lay.data.size(t_of(inst))


def effect_word(word: str) -> bool:
    """Whether a function's attribute is one of its effects: `pure`, `allocates`, `reads(items)`."""
    return word == "pure" or word in FLAGS or word.startswith("reads(") or word.startswith("writes(")


def declared(f: Function) -> Effects | None:
    """What a function says it may do; None: it says nothing."""
    words = [a for a in f.attrs if effect_word(a)]
    if not words:
        return None
    out = Effects()
    for w in words:
        if w in FLAGS:
            out.flags.append(w)
        elif w != "pure":
            kind, _, names = w.removesuffix(")").partition("(")
            some = out.reads if kind == "reads" else out.writes
            some += names.split(", ")
    return out


def effects_of(table: Table, module: Module, inst: Inst) -> Effects:
    """What this use of an instruction may do."""
    d = table.get(inst.op)
    if d.op is not None:
        return d.op.effects
    if inst.op == "call":
        f = module.function(inst.callee)
        said = None if f is None else declared(f)
        return said if said is not None else anything()
    if inst.op == "call_indirect":
        return anything()
    where = [inst.settings["mem"]] if "mem" in inst.settings else ["any"]
    match d.effect:
        case Effect.READ:
            return Effects(where)
        case Effect.WRITE:
            return Effects([], where)
        case _:
            return Effects([], [], ["raises"]) if inst.op == "trap" else Effects()
