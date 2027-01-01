# SPDX-License-Identifier: MIT
"""How each instruction of MIR is written for x86-64: a table, and the functions that it names.

    rule(ADD, "i64 i64 -> i64", arithmetic, ADD_, breaks=[RAX, R11])

**What is not in the table is not taken** (`TARGET.takes`). `breaks`: the registers that are written beside the results', so that whoever gives them out may use the others:
no value is in them today (`tests/alloc_test.py` compares them with what is written). A rule with no types is for several instructions that belong together, and `X64.fuse` says where: a comparison
and the branch or the select that alone reads it, a test of a word that is only loaded for it.
"""

from __future__ import annotations

from collections.abc import Callable

from snkbe.flat import FLOAT, INT, MADE
from snkbe.shape import *
from snkgen.select import Selection
from snkgen.target import CHANGES, LEAVES, NO_CALL, Rule, Target
from snkx64.asm import *
from snkx64.write import CONDITIONS, X1, X2, X64Writer

FX = 16  # and up, in `breaks`: a float's register


class X64(Target):
    def allows(self, sh: Shape) -> bool:
        if sh.kind == ICMP and sh.args[0] == T_I8:
            return not SLT <= sh.pred <= SLE  # (an i8 has zeros above it: its order is that of what has no sign)
        return not (sh.kind in [CALL, RET] and len(sh.results if sh.kind == CALL else sh.args) > 2)

    def call_rule(self, sh: Shape) -> int:
        return {"!": BARRIER, "@": CALL_POINTER, "*": CALL_WORD}.get(sh.inst.callee[0], CALL_NAME)

    def fuse(self, s: Selection) -> None:
        """What two or three instructions one behind the other become together. (Not further apart: the registers that the first reads may be others' by then.)"""
        f = s.f
        for b in s.graph.order:
            insts = f.insts[b]
            count = len(insts) - 1
            if count and s.shape(insts[-1]).kind == BRIF:
                count -= fuse_branch(s, insts, count)
            for k in range(1, count):
                sh, test = s.shape(insts[k]), insts[k - 1]
                if sh.kind == SELECT and s.shape(test).kind == ICMP and read_by_one(s, test, 0, f.args[insts[k]]):
                    s.take(insts[k], SELECT_INTS, [test])
            for n in insts:
                if s.shape(n).kind == ADDR and not addressed(s, n):
                    s.refuse(n, "an index of fewer bits")


TARGET = X64("x64")
TARGET.changed = [RCX, RSI, RDI, R8, R9, R10]
TARGET.saved = [RBX, R12, R13, R14, R15, RBP]
TARGET.floats = list(range(14))
TARGET.int_args = [RDI, RSI, RDX, RCX, R8, R9]
TARGET.float_args = list(range(8))
TARGET.int_results = [RAX, RDX]
TARGET.float_results = [0, 1]
TARGET.scales = [1, 2, 4, 8]
TARGET.farthest = 1 << 30
WRITES: list[Callable[[X64Writer, int, int], None]] = []


def rule(kind: int, types: str, write: Callable[[X64Writer, int, int], None], op: int = 0, breaks: list[int] | None = None, calls: int = NO_CALL, pointer: bool = False, lends: list[int] | None = None) -> int:
    WRITES.append(write)
    return TARGET.add(Rule(KINDS[kind], op, [] if breaks is None else breaks, calls, pointer, lends), kind, types)


# ---- what belongs together


def read_by_one(s: Selection, n: int, result: int, args: list[int]) -> bool:
    """Whether this result of n is read once: as the first of these."""
    v = s.f.first[n] + result
    return args[0] == v and s.uses[v] == 1


def fits(s: Selection, v: int) -> bool:
    """A constant that an instruction holds: 32 bits with a sign."""
    f = s.f
    return f.what[v] == INT and -(1 << 31) <= (f.num[v] & 255 if f.type[v] == T_I8 else f.num[v]) < 1 << 31


def addressed(s: Selection, n: int) -> bool:
    f = s.f
    return all([f.what[i] == INT or f.shapes.bits[f.type[i]] == 64 for i in f.args[n][1:]])


def fuse_branch(s: Selection, insts: list[int], count: int) -> int:
    """How many of the instructions before the branch it takes in."""
    f = s.f
    last, n = insts[-1], insts[count - 1]
    sh = s.shape(n)
    asks = f.args[last]
    before = insts[count - 2] if count > 1 else -1
    if sh.kind == ICMP and read_by_one(s, n, 0, asks):
        if before >= 0 and s.f.what[f.args[n][0]] == MADE and read_by_one(s, before, 0, f.args[n]) and f.first[before] != f.args[n][1]:
            by = s.shape(before)
            if by.kind == AND and sh.pred <= NE and fits(s, f.args[before][1]) and f.what[f.args[before][0]] == MADE and f.is_int(f.args[n][1], 0):
                s.take(last, BRANCH_BITS, [n, before])
                return 2
            if by.kind == LOAD and not f.shapes.floats[by.results[0]] and fits(s, f.args[n][1]) and by.bits in [8, 64] and not (by.bits == 8 and sh.pred > NE):
                s.take(last, BRANCH_WORD, [before, n])
                return 2
            if by.kind in [AND, OR, XOR, ADD, SUB] and by.bits == 64 and sh.pred <= NE and f.is_int(f.args[n][1], 0) and not any([f.what[x] == INT and not fits(s, x) for x in f.args[before]]):
                s.take(last, BRANCH_ZERO, [n, before])  # (its flags say whether it is 0)
                return 2
            if by.kind in [SHL, LSHR, ASHR] and sh.pred <= NE and f.is_int(f.args[n][1], 0) and f.what[f.args[before][1]] == INT and f.num[f.args[before][1]] & 63:
                s.take(last, BRANCH_ZERO, [n, before])
                return 2
        s.take(last, BRANCH_INTS, [n])
        return 1
    if sh.kind == FCMP and read_by_one(s, n, 0, asks):
        s.take(last, BRANCH_FLOATS, [n])
        return 1
    if ADD_OVF <= sh.kind <= MUL_OVF and read_by_one(s, n, 1, asks):
        s.take(last, BRANCH_OVER, [n])
        return 1
    if f.first[n] == asks[0] and (sh.kind == ICMP or sh.kind in [AND, OR] and sh.bits == 8):  # (others read it too: its flags are there for the branch)
        s.take(last, BRANCH_SAID, [n])
        return 1
    if sh.kind == LOAD and not f.shapes.floats[sh.results[0]] and read_by_one(s, n, 0, asks):
        s.take(last, BRANCH_WORD, [n])
        return 1
    return 0


# ---- ints


def arithmetic(w: X64Writer, n: int, op: int) -> None:
    """Two operands, of which the left is the result as well. The flags are left as it sets them."""
    asm, f = w.asm, w.f
    a, b = f.args[n]
    to = w.result(n)
    if op != SUB_ and f.what[a] == INT:
        a, b = b, a
    if op != SUB_ and f.what[b] == MADE and w.place[b] == to:
        a, b = b, a
    imm = w.immediate(b)
    if op == AND_ and f.what[b] == INT and w.word(b) == (1 << 32) - 1:
        r = to if to >= 0 else RAX
        asm.put(MOV32, r, w.int_place(a, RAX))
        w.move(to, r, False)
        return
    right = 0 if imm else w.operand(b, R11)
    r = to if to >= 0 and (imm or right != to) else RAX
    w.move(r, w.source(a), False)
    if imm:
        asm.alu_imm(op, r, w.word(b))
    else:
        asm.alu(op, r, right)
    w.move(to, r, False)


def plus(w: X64Writer, n: int, op: int) -> None:
    """A sum whose flags nobody asks: in one instruction where neither operand is in the result's register."""
    f = w.f
    a, b = f.args[n]
    to = w.result(n)
    if f.what[a] == INT:
        a, b = b, a
    p = w.place[a] if f.what[a] == MADE else -1
    if to >= 0 and p >= 0 and p != to:
        if w.immediate(b):
            w.asm.at(LEA, to, p, w.word(b))
            return
        q = w.place[b] if f.what[b] == MADE else -1
        if q >= 0 and q != to:
            w.asm.at(LEA, to, p, 0, q)
            return
    arithmetic(w, n, op)


def product(w: X64Writer, n: int, op: int) -> None:
    asm, f = w.asm, w.f
    a, b = f.args[n]
    to = w.result(n)
    if f.what[a] == INT:
        a, b = b, a
    if f.what[b] == MADE and w.place[b] == to:
        a, b = b, a
    r = to if to >= 0 else RAX
    if w.immediate(b):
        asm.put(IMUL_I, r, w.int_place(a, RAX), w.word(b))
    else:
        right = w.operand(b, R11)
        r = to if to >= 0 and right != to else RAX
        w.move(r, w.source(a), False)
        asm.put(IMUL, r, right)
    w.move(to, r, False)


def over(w: X64Writer, n: int) -> None:
    """The result, and the flag O."""
    kind = w.shape(n).kind
    if kind == MUL_OVF:
        product(w, n, 0)
    else:
        arithmetic(w, n, ADD_ if kind == ADD_OVF else SUB_)


def with_overflow(w: X64Writer, n: int, op: int) -> None:
    over(w, n)
    if w.s.uses[w.f.first[n] + 1]:
        w.asm.setcc(O, RAX)
        w.move(w.place[w.f.first[n] + 1], RAX, False)


def shift(w: X64Writer, n: int, op: int, flags: bool = False) -> None:
    """`flags`: whether the result is 0 is asked of them, by a number that is none."""
    asm = w.asm
    a, by = w.f.args[n]
    to = w.result(n)
    if w.f.what[by] == INT:
        r = to if to >= 0 else RAX
        p = w.place[a] if w.f.what[a] == MADE else -1
        if op == SHL_ and w.f.num[by] == 1 and to >= 0 and p >= 0 and p != to and not flags:
            asm.at(LEA, to, p, 0, p)
            return
        w.move(r, w.source(a), False)
        asm.put(SHIFT_I[op], -1, r, w.f.num[by] & 63)
        w.move(to, r, False)
        return
    # (by cl alone: rcx, which may hold another value, waits in r11)
    w.move(RAX, w.source(a), False)
    w.move(RDX, w.source(by), False)
    asm.mov(R11, RCX)
    asm.mov(RCX, RDX)
    asm.put(SHIFT_CL[op], -1, RAX)
    asm.mov(RCX, R11)
    w.move(to, RAX, False)


def divide_by(w: X64Writer, n: int, op: int, d: int) -> None:
    """By a constant from 3 to 2**31, no power of two: a product's upper half (Granlund and Montgomery). With 2**(k - 1) < d < 2**k the
    factor is 2**(63 + k) // d + 1, between 2**63 and 2**64: as it is taken for 2**64 less, the number is added once."""
    asm, f = w.asm, w.f
    k = d.bit_length()
    # (the quotient's 64 bits in parts, as the compiler's own ints may have no more: the first is 1)
    high, rest = divmod(((1 << k) - d) << 31, d)
    last, rest = divmod(rest << 32, d)
    low = (high << 32) + last
    # (the half of it, where that is near enough: no addition)
    half = (rest if low & 1 == 0 else rest + d) // 2
    short = d - half < 1 << k - 1
    x = w.int_place(f.args[n][0], R11)
    asm.set(RAX, (1 << 62) + (low >> 1) + 1 if short else low + 1 - (1 << 62) - (1 << 62))
    asm.put(IMUL_HI, -1, x)
    if not short:
        asm.alu(ADD_, RDX, x)
    asm.put(SHIFT_I[SAR_], -1, RDX, k - 2 if short else k - 1)
    asm.mov(RAX, x)
    asm.put(SHIFT_I[SHR_], -1, RAX, 63)
    asm.alu(ADD_, RDX, RAX)  # (towards 0)
    if op == RDX:
        asm.put(IMUL_I, RAX, RDX, d)
        asm.mov(RDX, x)
        asm.alu(SUB_, RDX, RAX)
    w.move(w.result(n), RDX, False)


def divide(w: X64Writer, n: int, op: int) -> None:
    """`op`: the register that the answer is in."""
    asm, f = w.asm, w.f
    a, b = f.args[n]
    d = f.num[b] if f.what[b] == INT else 0
    if 2 < d < 1 << 31 and d & (d - 1) != 0:
        divide_by(w, n, op, d)
        return
    w.move(RAX, w.source(a), False)
    by = w.int_place(b, R11)
    if op == RDX and f.what[b] == MADE:  # (the least number by -1 has a rest, 0, but no quotient: the processor stops)
        divides, done = asm.label(), asm.label()
        asm.alu_imm(CMP_, by, -1)
        asm.jump_if(NE_, divides)
        asm.set(RDX, 0)
        asm.jump(done)
        asm.here(divides)
        asm.idiv(by)
        asm.here(done)
    elif op == RDX and f.is_int(b, -1):
        asm.set(RDX, 0)
    else:
        asm.idiv(by)
    w.move(w.result(n), op, False)


def low_byte(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else RAX
    w.asm.put(MOVZX8, r, w.int_place(w.f.args[n][0], RAX))
    w.move(to, r, False)


def same(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else RAX
    w.move(r, w.source(w.f.args[n][0]), False)
    w.move(to, r, False)


# ---- tests


def compare(w: X64Writer, n: int) -> int:
    """Two ints: the flags, and the condition."""
    asm, f = w.asm, w.f
    a, b = f.args[n]
    pred = w.shape(n).pred
    cond = CONDITIONS[pred]
    if f.what[a] != MADE:
        a, b, cond = b, a, CONDITIONS[TURNED[pred]]
    if w.immediate(b):
        p = w.int_place(a, RAX)
        number = w.word(b)
        if number == 0 and p >= 0 and cond in [E, NE_, L, GE]:
            asm.test(p, p)
            return S if cond == L else NS if cond == GE else cond
        asm.alu_imm(CMP_, p, number)
        return cond
    r = w.int_register(a, RAX)
    asm.alu(CMP_, r, w.operand(b, R11))
    return cond


def compare_floats(w: X64Writer, n: int) -> list[int]:
    """The flags, and which conditions hold: all of [E, NP], any of others."""
    x, y = w.f.args[n]
    pred = w.shape(n).pred
    if pred == SLT or pred == SLE:  # (with a NaN neither A nor AE holds)
        x, y = y, x
    p = w.float_place(x)
    r = p if 0 <= p < 16 else X1
    w.asm.movsd(r, p)
    w.asm.put(UCOMISD, r, w.float_place(y))
    if pred <= NE:
        return [E, NP] if pred == EQ else [NE_, P]
    return [A if pred == SLT or pred == SGT else AE]


def told(w: X64Writer, n: int, op: int) -> None:
    """A comparison of ints as a value, 1 or 0."""
    tell(w, n, compare(w, n))


def tell(w: X64Writer, n: int, cond: int) -> None:
    """The flags stay."""
    to = w.result(n)
    if to >= 0:
        w.asm.setcc(cond, RAX, to)
    else:
        w.asm.setcc(cond, RAX)
        w.move(to, RAX, False)


def told_floats(w: X64Writer, n: int, op: int) -> None:
    conds = compare_floats(w, n)
    if len(conds) == 1:
        tell(w, n, conds[0])
        return
    w.asm.setcc(conds[0], RAX)
    w.asm.setcc(conds[1], RDX)
    w.asm.alu(AND_ if conds[0] == E else OR_, RAX, RDX)
    w.move(w.result(n), RAX, False)


def choose(w: X64Writer, n: int, cond: int) -> None:
    """A select, by the flags."""
    a = w.f.args[n]
    to = w.result(n)
    other = w.int_place(a[1], R11)
    r = to if to >= 0 and to != other else RAX
    w.move(r, w.source(a[2]), False)
    w.asm.put(CMOVCC + cond, r, other)
    w.move(to, r, False)


def select(w: X64Writer, n: int, op: int) -> None:
    c = w.int_register(w.f.args[n][0], R11)
    w.asm.mov(RDX, c)
    w.asm.test(RDX, RDX)
    choose(w, n, NE_)


def select_ints(w: X64Writer, n: int, op: int) -> None:
    choose(w, n, compare(w, w.s.took[n][0]))


# ---- floats


def float_two(w: X64Writer, n: int, op: int) -> None:
    left, right = w.f.args[n]
    to = w.result(n)
    r = to if to >= 0 else X1
    if op in [ADDSD, MULSD] and (w.f.what[left] == FLOAT or w.float_place(right) == to):
        left, right = right, left
    p = w.float_place(right)
    if p == r:
        r = X1
    w.asm.movsd(r, w.float_place(left))
    w.asm.put(op, r, p)
    w.move(to, r, True)


def root(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else X1
    w.asm.put(SQRTSD, r, w.float_place(w.f.args[n][0]))
    w.move(to, r, True)


def sign(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else X1
    w.asm.movsd(X2, w.asm.constant(-(1 << 63) if op == XORPD else (1 << 63) - 1))
    w.asm.movsd(r, w.float_place(w.f.args[n][0]))
    w.asm.put(op, r, X2)
    w.move(to, r, True)


def float_of(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else X1
    w.asm.to_float(r, w.int_place(w.f.args[n][0], RAX))
    w.move(to, r, True)


def bits_of(w: X64Writer, n: int, op: int) -> None:
    v = w.f.args[n][0]
    to = w.result(n)
    r = to if to >= 0 else RAX
    if w.f.what[v] == FLOAT:
        w.asm.set(r, w.f.num[v])
    elif w.place[v] >= 0:
        w.asm.put(MOVQ_TO, w.place[v], r)
    else:
        w.asm.mov(r, w.place[v])
    w.move(to, r, False)


def of_bits(w: X64Writer, n: int, op: int) -> None:
    to = w.result(n)
    r = to if to >= 0 else X1
    q = w.int_place(w.f.args[n][0], RAX)
    if q >= 0:
        w.asm.put(MOVQ, r, q)
    else:
        w.asm.movsd(r, q)
    w.move(to, r, True)


# ---- memory


def load(w: X64Writer, n: int, op: int) -> None:
    floats = op == MOVSD
    to = w.result(n)
    r = to if to >= 0 else X1 if floats else RAX
    w.memory(n, 0, RAX, RDX, op, r)
    w.move(to, r, floats)


def store(w: X64Writer, n: int, op: int) -> None:
    x = w.f.args[n][0]
    if op == MOV_TO and w.immediate(x):
        w.memory(n, 1, R11, RDX, MOV_I, -1, w.word(x))
    else:
        w.memory(n, 1, R11, RDX, op, w.int_register(x, RAX))


def store_float(w: X64Writer, n: int, op: int) -> None:
    q = w.float_place(w.f.args[n][0])
    r = q if 0 <= q < 16 else X1
    w.asm.movsd(r, q)
    w.memory(n, 1, R11, RDX, MOVSD_TO, r)


def address(w: X64Writer, n: int, op: int) -> None:
    """A path of fields and indexes: what is constant is summed, each index is scaled and added."""
    asm, f = w.asm, w.f
    a, plan = f.args[n], w.shape(n).plan
    to = w.result(n)
    r = to if to >= 0 else RAX
    offset = plan[0]
    base = w.int_register(a[0], RAX)
    scales = TARGET.scales
    if len(plan) == 2 and plan[1] in scales and f.what[a[1]] != INT:
        asm.at(LEA, r, base, offset, w.int_register(a[1], R11), scales.index(plan[1]))
        w.move(to, r, False)
        return
    for k in range(1, len(plan)):
        i, size = a[k], plan[k]
        if f.what[i] == INT:
            offset += f.num[i] * size
            continue
        by = w.int_register(i, R11)
        if size in scales:
            asm.at(LEA, RAX, base, 0, by, scales.index(size))
        else:
            asm.put(IMUL_I, RDX, by, size)
            asm.at(LEA, RAX, base, 0, RDX)
        base = RAX
    if offset:
        asm.at(LEA, r, base, offset)
    else:
        asm.mov(r, base)
    w.move(to, r, False)


# ---- the ends of blocks


def go(w: X64Writer, n: int, op: int) -> None:
    w.go_on(n)


def give(w: X64Writer, n: int, op: int) -> None:
    w.give(n)


def stop(w: X64Writer, n: int, op: int) -> None:
    w.asm.bare(UD2)


def branch(w: X64Writer, n: int, op: int) -> None:
    r = w.int_register(w.f.args[n][0], RAX)
    w.asm.test(r, r)
    w.branch(n, [NE_])


def branch_ints(w: X64Writer, n: int, op: int) -> None:
    w.branch(n, [compare(w, w.s.took[n][0])])


def branch_bits(w: X64Writer, n: int, op: int) -> None:
    """`(x & 8) == 0`: one instruction for both."""
    test, masks = w.s.took[n]
    x, mask = w.f.args[masks]
    w.asm.test_imm(w.int_place(x, RAX), w.word(mask))
    w.branch(n, [CONDITIONS[w.shape(test).pred]])


def branch_zero(w: X64Writer, n: int, op: int) -> None:
    """Whether what was just worked out is 0, which nobody else reads."""
    test, by = w.s.took[n]
    kind = w.shape(by).kind
    if kind in SHIFTED:
        shift(w, by, SHIFTED[kind], True)
    else:
        arithmetic(w, by, {AND: AND_, OR: OR_, XOR: XOR_, ADD: ADD_, SUB: SUB_}[kind])
    w.branch(n, [CONDITIONS[w.shape(test).pred]])


def branch_floats(w: X64Writer, n: int, op: int) -> None:
    w.branch(n, compare_floats(w, w.s.took[n][0]))


def branch_over(w: X64Writer, n: int, op: int) -> None:
    over(w, w.s.took[n][0])
    w.branch(n, [O])


def branch_said(w: X64Writer, n: int, op: int) -> None:
    """By what others read too, which is a value as well."""
    by = w.s.took[n][0]
    kind = w.shape(by).kind
    if kind == ICMP:
        cond = compare(w, by)
        tell(w, by, cond)
        w.branch(n, [cond])
    else:
        arithmetic(w, by, AND_ if kind == AND else OR_)
        w.branch(n, [NE_])


def branch_word(w: X64Writer, n: int, op: int) -> None:
    """By a word or a byte of memory, compared where it is: with a number, or whether it is 0."""
    took = w.s.took[n]
    number = w.word(w.f.args[took[1]][1]) if len(took) > 1 else 0
    byte = w.shape(took[0]).bits == 8
    w.memory(took[0], 0, RAX, RDX, CMP8_I if byte else ALU_I8[CMP_] if -128 <= number < 128 else ALU_I32[CMP_], -1, number)
    w.branch(n, [CONDITIONS[w.shape(took[1]).pred] if len(took) > 1 else NE_])


# ---- calls


def barrier(w: X64Writer, n: int, op: int) -> None:
    """It takes one word, in rax, and leaves every other register as it was."""
    w.keep(n)
    w.move(RAX, w.source(w.f.args[n][0]), False)
    w.asm.put(CALL_R, -1, w.asm.address(w.shape(n).inst.callee[1:]))


def call(w: X64Writer, n: int, op: int) -> None:
    asm = w.asm
    name = w.shape(n).inst.callee
    w.keep(n)
    w.moves(w.pass_on(n, 0))
    label = w.known.get(name, -1)
    if label >= 0:
        asm.call(label)
    elif name in w.s.near:
        asm.call_near(name)
    else:
        asm.put(CALL_R, -1, asm.address(name))
    w.behind(n)


def call_word(w: X64Writer, n: int, op: int) -> None:
    """The word at a symbol says where the function is."""
    w.keep(n)
    w.moves(w.pass_on(n, 0))
    w.asm.symbol(RAX, w.shape(n).inst.callee[1:])
    w.asm.at(CALL_R, -1, RAX, 0)
    w.behind(n)


def call_pointer(w: X64Writer, n: int, op: int) -> None:
    """The first argument is the function's address."""
    w.keep(n)
    moves = w.pass_on(n, 1)
    moves.add(RAX, w.source(w.f.args[n][0]), False)
    w.moves(moves)
    w.asm.put(CALL_R, -1, RAX)
    w.behind(n)


# ---- the table

SHIFTED = {SHL: SHL_, ASHR: SAR_, LSHR: SHR_}
INTS = [RAX, R11]
SCRATCH = [RAX, R11, FX + X1, FX + X2]  # what moves on an edge may take

for kind_, op_ in [(ADD, ADD_), (SUB, SUB_), (AND, AND_), (OR, OR_), (XOR, XOR_)]:
    rule(kind_, "i64 i64 -> i64" + (", i8 i8 -> i8" if kind_ in [AND, OR, XOR] else ""), plus if kind_ == ADD else arithmetic, op_, INTS)
rule(PTRADD, "ptr i64 -> ptr", plus, ADD_, INTS)
rule(MUL, "i64 i64 -> i64", product, 0, INTS)
for kind_ in [ADD_OVF, SUB_OVF, MUL_OVF]:
    rule(kind_, "i64 i64 -> i64 i8", with_overflow, 0, INTS)
for kind_, op_ in SHIFTED.items():
    rule(kind_, "i64 i64 -> i64", shift, op_, [RAX, RDX, R11], lends=[RCX])
rule(SDIV, "i64 i64 -> i64", divide, RAX, [RAX, RDX, R11])
rule(SREM, "i64 i64 -> i64", divide, RDX, [RAX, RDX, R11])
rule(ZEXT, "i8 -> i64", low_byte, 0, [RAX])
rule(TRUNC, "i64 -> i8", low_byte, 0, [RAX])
rule(ITOP, "i64 -> ptr", same, 0, [RAX])
rule(PTOI, "ptr -> i64", same, 0, [RAX])
rule(ICMP, "i64 i64 -> i8, i8 i8 -> i8, ptr ptr -> i8, fnptr fnptr -> i8", told, 0, INTS)
rule(SELECT, "i8 i64 i64 -> i64, i8 i8 i8 -> i8, i8 ptr ptr -> ptr, i8 fnptr fnptr -> fnptr", select, 0, [RAX, RDX, R11])
SELECT_INTS = rule(SELECT, "", select_ints, 0, INTS)

FLOATS = [FX + X1]
rule(FCMP, "f64 f64 -> i8", told_floats, 0, [RAX, RDX, FX + X1])
for kind_, op_ in [(FADD, ADDSD), (FSUB, SUBSD), (FMUL, MULSD), (FDIV, DIVSD)]:
    rule(kind_, "f64 f64 -> f64", float_two, op_, FLOATS)
rule(FSQRT, "f64 -> f64", root, 0, FLOATS)
rule(FNEG, "f64 -> f64", sign, XORPD, [FX + X1, FX + X2])
rule(FABS, "f64 -> f64", sign, ANDPD, [FX + X1, FX + X2])
rule(STOF, "i64 -> f64", float_of, 0, [RAX, FX + X1])
rule(BITSF, "f64 -> i64", bits_of, 0, [RAX])
rule(FBITS, "i64 -> f64", of_bits, 0, [RAX, FX + X1])

rule(LOAD, "ptr -> i64, ptr -> ptr, ptr -> fnptr", load, MOV, [RAX, RDX])
rule(LOAD, "ptr -> i8", load, MOVZX8, [RAX, RDX])
rule(LOAD, "ptr -> f64", load, MOVSD, [RAX, RDX, FX + X1])
rule(STORE, "i64 ptr ->, ptr ptr ->, fnptr ptr ->", store, MOV_TO, [RAX, RDX, R11])
rule(STORE, "i8 ptr ->", store, MOV8_TO, [RAX, RDX, R11])
rule(STORE, "f64 ptr ->", store_float, 0, [RAX, RDX, R11, FX + X1])
rule(ADDR, "any", address, 0, [RAX, RDX, R11])

rule(BR, "any", go, 0, SCRATCH)
rule(RET, "any", give, 0, SCRATCH)
rule(TRAP, "any", stop)
rule(UNREACHABLE, "any", stop)
rule(BRIF, "any", branch, 0, SCRATCH)
BRANCH_INTS = rule(BRIF, "", branch_ints, 0, SCRATCH)
BRANCH_BITS = rule(BRIF, "", branch_bits, 0, SCRATCH)
BRANCH_ZERO = rule(BRIF, "", branch_zero, 0, SCRATCH)
BRANCH_FLOATS = rule(BRIF, "", branch_floats, 0, SCRATCH)
BRANCH_OVER = rule(BRIF, "", branch_over, 0, SCRATCH)
BRANCH_SAID = rule(BRIF, "", branch_said, 0, SCRATCH)
BRANCH_WORD = rule(BRIF, "", branch_word, 0, [RDX, *SCRATCH])

BARRIER = rule(CALL, "", barrier, 0, SCRATCH, LEAVES)
CALL_NAME = rule(CALL, "", call, 0, SCRATCH, CHANGES)
CALL_WORD = rule(CALL, "", call_word, 0, SCRATCH, CHANGES)
CALL_POINTER = rule(CALL, "", call_pointer, 0, SCRATCH, CHANGES, True)
