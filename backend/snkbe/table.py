# SPDX-License-Identifier: MIT
"""The table of instructions: each one's text, operands, types, rule and meaning, once.

The parser, the printer, the verifier, the interpreter and the backends' questions ("is it
pure?") all read these entries; none of them has a list of its own. An extension (`ext.py`) is an
entry with a `library`: MIR text of a function that does the same, which a backend that does not
know the instruction calls.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from enum import Enum

from snkbe import bits
from snkbe.ir import Inst
from snkbe.layout import Array, Layouts, MirError, Named, show_layout
from snkbe.machine import Machine, Ptr, Scalar, Trap, Undefined
from snkbe.ty import Type, is_float, is_int, is_ptr, is_scalar, show_type


class Part(Enum):
    """One piece of an instruction's text."""

    TYPE = "type"  # T, where the operands do not give it
    ARG = "arg"  # the next operand
    ARGS = "args"  # `(a, b)`: the rest of the operands
    LIST = "list"  # `a, b`: the same, bare
    PRED = "pred"
    ALIGN = "align"  # `align 1`, left out where natural
    LAYOUT = "layout"
    CHAIN = "chain"  # a base and its path: `%p[%i].x`
    CALLEE = "callee"  # `$name`
    SIG = "sig"  # `(i64) -> i64`
    TARGET = "target"  # `@block(a, b)`
    CASES = "cases"  # `[0: @a, 1: @b], @other`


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


type Meaning = Callable[[Machine, Inst, list[Scalar]], list[Scalar]]
type Choose = Callable[[Inst, list[Scalar]], int]
type Rule = Callable[[Layouts, Inst, list[Type]], str]


@dataclass
class LibFn:
    """A MIR function that does what an instruction does, with its operands as parameters."""

    name: str
    text: str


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


def in_class(t: Type, c: Class) -> bool:
    match c:
        case Class.INT:
            return is_int(t)
        case Class.FLOAT:
            return is_float(t)
        case Class.PTR:
            return is_ptr(t)
        case Class.INT_PTR:
            return is_int(t) or is_ptr(t)
        case Class.SCALAR:
            return is_scalar(t)


class Table:
    def __init__(self, defs: list[InstDef]) -> None:
        self.defs: dict[str, InstDef] = {}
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


def type_of(inst: Inst) -> Type:
    assert inst.type is not None
    return inst.type


def truth(b: bool) -> list[Scalar]:
    return [1 if b else 0]


# ---- makers of entries, by shape

type IntOp = Callable[[int, int, int], int]  # a, b, width


def int_binary(name: str, doc: str, op: IntOp) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        n = type_of(inst).bits
        return [bits.wrap(op(int_of(a[0]), int_of(a[1]), n), n)]

    two = [Part.ARG, Part.ARG]
    return InstDef(name, doc, two, [Arg.T, Arg.T], [Arg.T], Class.INT, Effect.PURE, meaning)


def int_unary(name: str, doc: str, op: Callable[[int, int], int]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [op(int_of(a[0]), type_of(inst).bits)]

    return InstDef(name, doc, [Part.ARG], [Arg.T], [Arg.T], Class.INT, Effect.PURE, meaning)


def float_binary(name: str, doc: str, op: Callable[[float, float], float]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [bits.round_to(op(float_of(a[0]), float_of(a[1])), type_of(inst).bits)]

    two = [Part.ARG, Part.ARG]
    return InstDef(name, doc, two, [Arg.T, Arg.T], [Arg.T], Class.FLOAT, Effect.PURE, meaning)


def float_unary(name: str, doc: str, op: Callable[[float], float]) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [bits.round_to(op(float_of(a[0])), type_of(inst).bits)]

    return InstDef(name, doc, [Part.ARG], [Arg.T], [Arg.T], Class.FLOAT, Effect.PURE, meaning)


type Overflow = Callable[[int, int, int, int], bool]  # a, b, the wrapped result, width


def with_overflow(name: str, doc: str, op: Callable[[int, int], int], over: Overflow) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        x, y, n = int_of(a[0]), int_of(a[1]), type_of(inst).bits
        r = bits.wrap(op(x, y), n)
        return [r, 1 if over(x, y, r, n) else 0]

    two = [Part.ARG, Part.ARG]
    results = [Arg.T, Arg.COND]
    return InstDef(name, doc, two, [Arg.T, Arg.T], results, Class.INT, Effect.PURE, meaning)


type Convert = Callable[[Machine, Type, Type, Scalar], Scalar]  # from, to


def conversion(name: str, doc: str, source: Class, to: Class, rule: Rule, op: Convert) -> InstDef:
    def meaning(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
        return [op(m, inst.args[0].type, type_of(inst), a[0])]

    parts = [Part.TYPE, Part.ARG]
    d = InstDef(name, doc, parts, [Arg.SOURCE], [Arg.T], to, Effect.PURE, meaning)
    d.source = source
    d.rule = rule
    return d


# ---- rules


def no_rule(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return ""


def widens(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if type_of(inst).bits > types[0].bits else "the result has to be wider"


def narrows(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if type_of(inst).bits < types[0].bits else "the result has to be narrower"


def same_width(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "" if type_of(inst).bits == types[0].bits else "the widths differ"


def raw(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    return "the layout is logical: no raw pointers" if lay.data.logical else ""


def pointer_width(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    if lay.data.logical:
        return raw(lay, inst, types)
    if lay.data.bits(types[0]) != lay.data.bits(type_of(inst)):
        return "the integer has to be as wide as the pointer"
    return ""


def alignment(lay: Layouts, inst: Inst, types: list[Type]) -> str:
    a = inst.align
    lay.data.size(type_of(inst))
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
    assert inst.layout is not None
    lay.place(inst.layout)
    return ""


def chain_layout(lay: Layouts, inst: Inst) -> None:
    """Walks an access chain, raising where a step does not fit what it steps into."""
    assert inst.layout is not None
    at = inst.layout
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
        return truth(compare(inst.pred[1:], bits.ult(p, q, type_of(inst).bits), p == q))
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
    return [m.load(type_of(inst), ptr_of(a[0]), inst.align)]


def mean_store(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    m.store(type_of(inst), a[0], ptr_of(a[1]), inst.align)
    return []


def units(v: Scalar, width: int) -> int:
    """A size: an unsigned count of address units."""
    return int_of(v) & ((1 << width) - 1)


def mean_memcpy(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    size = units(a[2], inst.args[2].type.bits)
    m.copy(ptr_of(a[0]), ptr_of(a[1]), size, inst.op == "memmove")
    return []


def mean_memset(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    m.fill(ptr_of(a[0]), int_of(a[1]), units(a[2], inst.args[2].type.bits))
    return []


def mean_ptradd(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    return [m.move(ptr_of(a[0]), type_of(inst).name, int_of(a[1]))]


def mean_addr(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    assert inst.layout is not None
    at = inst.layout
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
    return [m.move(ptr_of(a[0]), type_of(inst).name, offset)]


def mean_slot(m: Machine, inst: Inst, a: list[Scalar]) -> list[Scalar]:
    assert inst.layout is not None
    p = m.layouts.place(inst.layout)
    return [m.allocate(f"slot %{inst.results[0].name}", type_of(inst).name, p.size, p.align, True)]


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
    t = show_type(type_of(inst))
    if inst.op == "mul.ovf":
        name = f"snkbe_mul_ovf_{t}"
        neg = f"""
@some:
    %minus = icmp eq %a, -1
    brif %minus, @flip, @divide
@flip:
    %least = icmp eq %b, {bits.least(type_of(inst).bits)}
    ret %r, %least"""
        first, div = "@some", "sdiv"
    else:
        name = f"snkbe_mul_ovfu_{t}"
        neg, first, div = "", "@divide", "udiv"
    return LibFn(
        name,
        f"""
fn ${name}({t} %a, {t} %b) -> ({t}, i8) fast {{
@entry:
    %r = mul %a, %b
    %none = icmp eq %a, 0
    brif %none, @fits, {first}
@fits:
    ret %r, 0{neg}
@divide:
    %q = {div} %r, %a
    %over = icmp ne %q, %b
    ret %r, %over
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
            "add.ovf",
            "and whether the signed sum wrapped",
            lambda a, b: a + b,
            lambda a, b, r, n: bits.add_overflows(a, b, r),
        ),
        with_overflow(
            "sub.ovf",
            "and whether the signed difference wrapped",
            lambda a, b: a - b,
            lambda a, b, r, n: bits.sub_overflows(a, b, r),
        ),
        with_overflow(
            "mul.ovf", "and whether the signed product wrapped", lambda a, b: a * b, bits.mul_overflows
        ),
        with_overflow(
            "add.ovfu",
            "and the carry",
            lambda a, b: a + b,
            lambda a, b, r, n: bits.ult(r, a, n),
        ),
        with_overflow(
            "sub.ovfu",
            "and the borrow",
            lambda a, b: a - b,
            lambda a, b, r, n: bits.ult(a, b, n),
        ),
        with_overflow(
            "mul.ovfu",
            "and whether the unsigned product wrapped",
            lambda a, b: a * b,
            bits.umul_overflows,
        ),
        float_binary("fadd", "", lambda a, b: a + b),
        float_binary("fsub", "", lambda a, b: a - b),
        float_binary("fmul", "", lambda a, b: a * b),
        float_binary("fdiv", "", bits.fdiv),
        float_unary("fneg", "flips the sign", lambda a: -a),
        float_unary("fabs", "clears the sign", abs),
        float_unary("fsqrt", "", bits.fsqrt),
        float_unary("ffloor", "", bits.ffloor),
        float_unary("fceil", "", bits.fceil),
        float_unary("ftrunc", "", bits.ftrunc),
        float_unary("fnearest", "ties to even", bits.fnearest),
    ]
    for d in out:
        if d.name in ["mul.ovf", "mul.ovfu"]:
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
    return inst.align if inst.align else lay.data.size(type_of(inst))


