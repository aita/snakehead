# SPDX-License-Identifier: MIT
"""Functions of core MIR, held in numbers (`flat.py`), to machine code, each value being where `alloc.py` put it.

Requires `core-types`. The System V convention: ints and floats in registers, up to two results. A comparison or an
overflow test that only the branch behind it reads becomes one with it; what an immediate or a memory operand can say needs no
register. An instruction it does not know is refused (`Refused`), not called for.
"""

from __future__ import annotations

from snkbe.flat import FLOAT, INT, MADE, SYM, Flat, Kit, flatten
from snkbe.ir import Module
from snkbe.shape import *
from snkbe.table import core_table
from snkx64.alloc import CALLEE_SAVED, Allocation, Refused
from snkx64.asm import *

INT_ARGS = [RDI, RSI, RDX, RCX, R8, R9]
X1, X2 = 14, 15  # the emitter's own floats
CONDITIONS = [E, NE_, L, GE, G, LE, B, AE, A, BE]  # by a comparison's number
VALUE = 1 << 30  # a move's source: this and a constant's number


def convention(shapes: Shapes, types: list[int]) -> list[int]:
    """Where arguments of these types go: a register's number, or -1, -2 for the first and second on the stack."""
    out: list[int] = []
    ints = floats = stack = 0
    for t in types:
        if shapes.floats[t] and floats < 8:
            out.append(floats)
            floats += 1
        elif not shapes.floats[t] and ints < 6:
            out.append(INT_ARGS[ints])
            ints += 1
        else:
            stack += 1
            out.append(-stack)
    return out


class Moves:
    """Moves that are made at once: none is written before it was read."""

    def __init__(self) -> None:
        self.to: list[int] = []
        self.source: list[int] = []  # a place, or VALUE and a constant
        self.floats: list[bool] = []

    def add(self, to: int, source: int, floats: bool) -> None:
        if to != source:
            self.to.append(to)
            self.source.append(source)
            self.floats.append(floats)


class Emitter:
    def __init__(self, asm: Asm, f: Flat, known: dict[str, int], registers: int = 99, near: list[str] | None = None) -> None:
        self.asm = asm
        self.f = f
        self.shapes = f.shapes
        self.known = known  # the labels of the functions that have code
        a = Allocation(f, registers, near)
        self.a = a
        self.saved = [r for r in CALLEE_SAVED if a.used[r]]
        # what is passed to calls on the stack, then the slots
        out = 0
        for b in f.order:
            for n in f.insts[b]:
                sh = f.shapes.all[f.shape[n]]
                if sh.kind == CALL and len(sh.args) > 6:
                    out = max(out, max([0] + [-w for w in convention(f.shapes, sh.args[1:] if sh.inst.callee[0] == "@" else sh.args)]))
        self.kept = -1 - out - a.slots  # the first word for what a call saves
        self.frame = 8 * (out + a.slots + a.saves)
        if (self.frame + 8 * len(self.saved)) % 16 == 0:
            self.frame += 8  # (a call finds the stack at a multiple of 16)
        self.place = a.place
        for v in a.values:
            if self.place[v] < 0:
                self.place[v] += 1 - out  # (a word of the frame)
        self.labels: list[int] = [-1] * len(f.insts)
        self.next = -1  # the block that follows
        self.nothing = Moves()

    # ---- operands

    def int_place(self, v: int, scratch: int) -> int:
        """The place of an operand, which is `scratch` for a constant."""
        what = self.f.what[v]
        if what == MADE:
            return self.place[v]
        if what == SYM:
            self.asm.symbol(scratch, self.f.symbols[self.f.num[v]])
            return scratch
        if what != INT:
            raise Refused("a float where an int is wanted")
        self.asm.set(scratch, self.word(v))
        return scratch

    def word(self, v: int) -> int:
        """A constant as a register holds it: an i8 has zeros above."""
        n = self.f.num[v]
        return n & 255 if self.f.type[v] == T_I8 else n

    def int_register(self, v: int, scratch: int) -> int:
        p = self.int_place(v, scratch)
        if p >= 0:
            return p
        self.asm.mov(scratch, p)
        return scratch

    def float_place(self, v: int) -> int:
        if self.f.what[v] == FLOAT:
            return self.asm.constant(self.f.num[v])
        return self.place[v]

    def immediate(self, v: int) -> bool:
        return self.f.what[v] == INT and -(1 << 31) <= self.word(v) < 1 << 31

    def source(self, v: int) -> int:
        if self.f.what[v] == MADE:
            return self.place[v]
        return VALUE + v

    def move(self, to: int, source: int, floats: bool) -> None:
        asm = self.asm
        if source >= VALUE:
            v = source - VALUE
            if self.f.what[v] == SYM:
                asm.symbol(to if to >= 0 else RAX, self.f.symbols[self.f.num[v]])
                if to < 0:
                    asm.store(to, RAX)
                return
            if self.f.what[v] == INT:
                n = self.word(v)
                if to >= 0:
                    asm.set(to, n)
                elif -(1 << 31) <= n < 1 << 31:
                    asm.op(0, 8, 0xC7, 0, to, 4)
                    asm.four(n)
                else:
                    asm.set(RAX, n)
                    asm.store(to, RAX)
                return
            source = asm.constant(self.f.num[v])
        if to == source:
            return
        if floats:
            if to >= 0:
                asm.movsd(to, source)
            else:
                x = source if 0 <= source < 16 else X1
                asm.movsd(x, source)
                asm.store_sd(to, x)
        elif to >= 0:
            asm.mov(to, source)
        else:
            r = source if source >= 0 else RAX
            asm.mov(r, source)
            asm.store(to, r)

    def moves(self, m: Moves) -> None:
        to, source, floats = m.to, m.source, m.floats
        while to:
            n = len(to)
            ready = -1
            for i in range(n):
                free = True
                for j in range(n):
                    if source[j] == to[i] and (to[i] < 0 or floats[i] == floats[j]) and i != j:
                        free = False
                        break
                if free:
                    ready = i
                    break
            if ready >= 0:
                self.move(to.pop(ready), source.pop(ready), floats.pop(ready))
                continue
            # a ring: one of its sources is kept aside
            old, kind = source[0], floats[0]
            aside = X2 if kind else R11
            self.move(aside, old, kind)
            for j in range(n):
                if source[j] == old and floats[j] == kind:
                    source[j] = aside

    def edge(self, e: int) -> Moves:
        f = self.f
        takes = f.takes[f.to[e]]
        if not takes:
            return self.nothing
        out = Moves()
        given = f.given[e]
        for i in range(len(takes)):
            out.add(self.place[takes[i]], self.source(given[i]), self.shapes.floats[f.type[takes[i]]])
        return out

    # ---- a function

    def run(self) -> None:
        asm = self.asm
        f = self.f
        for r in self.saved:
            asm.push(r)
        if self.frame:
            asm.alu_imm(SUB_, RSP, self.frame)
        moves = Moves()
        where = convention(self.shapes, [f.type[p] for p in f.params])
        above = self.frame // 8 + len(self.saved) + 1
        for i in range(len(where)):
            p = f.params[i]
            moves.add(self.place[p], where[i] if where[i] >= 0 else where[i] - above, self.shapes.floats[f.type[p]])
        self.moves(moves)
        # (what is seldom done and goes on, the collector's: behind the rest, before the exits)
        usual = [b for b in self.a.order if not self.a.cold[b]]
        seldom = [b for b in usual if any([self.shapes.all[f.shape[n]].kind == CALL and self.shapes.all[f.shape[n]].inst.callee[0] == "!" for n in f.insts[b]])]
        order = [b for b in usual if b not in seldom] + seldom + [b for b in self.a.order if self.a.cold[b]]
        for b in order:
            self.labels[b] = asm.label()
        g = self.a.graph
        for i in range(len(order)):
            if any([g.back_edge(p, order[i]) for p in g.preds[order[i]]]):
                asm.align()
            asm.here(self.labels[order[i]])
            self.next = order[i + 1] if i + 1 < len(order) else -1
            self.block(order[i])

    def block(self, b: int) -> None:
        f = self.f
        insts = f.insts[b]
        last = insts[-1]
        fused = masked = -1
        count = len(insts) - 1
        if count and self.shapes.all[f.shape[last]].kind == BRIF and self.fuses(insts[count - 1], f.args[last][0]):
            count -= 1
            fused = insts[count]
            if count and self.is_mask(insts[count - 1], fused):
                count -= 1
                masked = insts[count]
        told = -1  # a comparison that others read too: its flags are there for the branch
        if count and fused < 0 and self.shapes.all[f.shape[last]].kind == BRIF and f.first[insts[count - 1]] == f.args[last][0] and self.tells(insts[count - 1]):
            count -= 1
            told = insts[count]
        polled = -1  # a load of which the branch behind it asks alone whether it is 0, or less
        if count and self.shapes.all[f.shape[last]].kind == BRIF and masked < 0 and told < 0 and self.polls(insts[count - 1], last, fused):
            count -= 1
            polled = insts[count]
        k = 0
        while k < count:
            n = insts[k]
            k += 1
            if k < count and self.shapes.all[f.shape[n]].kind == ICMP and self.selects(n, insts[k]):
                n, by = insts[k], self.test(n, -1)
                k += 1
                self.move(self.place[f.first[n]], self.choose(n, by[0]), False)
                continue
            self.inst(n)
        self.end(last, fused, masked, polled, told)

    def tells(self, n: int) -> bool:
        """Whether an instruction leaves the flags as a branch by its result wants them."""
        sh = self.shapes.all[self.f.shape[n]]
        return sh.kind == ICMP or sh.kind in [AND, OR] and sh.bits == 8

    def selects(self, n: int, by: int) -> bool:
        """Whether a comparison is read by the select behind it alone."""
        f = self.f
        sh = self.shapes.all[f.shape[by]]
        return sh.kind == SELECT and not self.shapes.floats[sh.results[0]] and f.args[by][0] == f.first[n] and self.a.uses[f.first[n]] == 1 and f.first[n] not in f.args[by][1:]

    def polls(self, n: int, last: int, test: int) -> bool:
        f = self.f
        sh = self.shapes.all[f.shape[n]]
        if sh.kind != LOAD or self.shapes.floats[sh.results[0]] or self.a.uses[f.first[n]] != 1:
            return False
        if test < 0:
            return f.args[last][0] == f.first[n]
        by = self.shapes.all[f.shape[test]]
        return by.kind == ICMP and f.args[test][0] == f.first[n] and self.immediate(f.args[test][1]) and sh.bits in [8, 64] and not (sh.bits == 8 and by.pred > NE)

    def fuses(self, n: int, on: int) -> bool:
        f = self.f
        kind = self.shapes.all[f.shape[n]].kind
        if kind == ICMP or kind == FCMP:
            return f.first[n] == on and self.a.uses[on] == 1
        return ADD_OVF <= kind <= MUL_OVF and f.first[n] + 1 == on and self.a.uses[on] == 1

    def is_mask(self, n: int, test: int) -> bool:
        """`and(x, 8)`, of which only `eq(.., 0)` is asked: one instruction for both."""
        f = self.f
        sh = self.shapes.all[f.shape[test]]
        if self.shapes.all[f.shape[n]].kind != AND or sh.kind != ICMP or sh.pred > NE or not self.immediate(f.args[n][1]):
            return False
        x, zero = f.args[test]
        return x == f.first[n] and f.what[f.args[n][0]] == MADE and f.is_int(zero, 0) and self.a.uses[x] == 1

    def leave(self) -> None:
        if self.frame:
            self.asm.alu_imm(ADD_, RSP, self.frame)
        for r in reversed(self.saved):
            self.asm.pop(r)
        self.asm.byte(0xC3)

    def results(self, types: list[int]) -> list[int]:
        """The registers that a function's results are in."""
        out: list[int] = []
        ints = floats = 0
        for t in types:
            if self.shapes.floats[t]:
                out.append(floats)
                floats += 1
            else:
                out.append(RAX if ints == 0 else RDX)
                ints += 1
        if len(types) > 2:
            raise Refused("many results")
        return out

    def end(self, last: int, test: int, masked: int, polled: int, told: int) -> None:
        asm = self.asm
        f = self.f
        kind = self.shapes.all[f.shape[last]].kind
        if kind == BR:
            e = f.edges[last]
            self.moves(self.edge(e))
            self.go(f.to[e])
        elif kind == RET:
            to = self.results(f.results)
            back = Moves()
            for i in range(len(to)):
                back.add(to[i], self.source(f.args[last][i]), self.shapes.floats[f.results[i]])
            self.moves(back)
            self.leave()
        elif kind == BRIF:
            if polled >= 0:
                number = 0 if test < 0 else self.word(f.args[test][1])
                byte = self.shapes.all[f.shape[polled]].bits == 8
                short = byte or -128 <= number < 128
                self.memory(polled, 0, RAX, RDX, 0, 0 if byte else 8, 0x80 if byte else 0x83 if short else 0x81, 7, 1 if short else 4)
                if short:
                    asm.byte(number & 255)
                else:
                    asm.four(number)
                conds = [NE_ if test < 0 else CONDITIONS[self.shapes.all[f.shape[test]].pred]]
            elif told >= 0:
                if self.shapes.all[f.shape[told]].kind == ICMP:
                    conds = self.flag(told, self.place[f.first[told]])
                else:
                    self.binary(told, self.shapes.all[f.shape[told]])
                    conds = [NE_]
            else:
                conds = [NE_] if test < 0 else self.test(test, masked)
            if test < 0 and polled < 0 and told < 0:
                r = self.int_register(f.args[last][0], RAX)
                asm.test(r, r)
            e = f.edges[last]
            yes, no = f.to[e], f.to[e + 1]
            yes_moves, no_moves = self.edge(e), self.edge(e + 1)
            if len(conds) == 1:
                if not no_moves.to and (yes == self.next or yes_moves.to):
                    asm.jump_if(conds[0] ^ 1, self.labels[no])
                    self.moves(yes_moves)
                    self.go(yes)
                    return
                if not yes_moves.to:
                    asm.jump_if(conds[0], self.labels[yes])
                    self.moves(no_moves)
                    self.go(no)
                    return
            # (two for floats: `==` is E and not P, `!=` is NE or P)
            other = asm.label()
            if conds == [E, NP]:
                asm.jump_if(NE_, other)
                asm.jump_if(P, other)
            else:
                for cond in conds:
                    asm.jump_if(cond, other)
                yes, no = no, yes
                yes_moves, no_moves = no_moves, yes_moves
            self.moves(yes_moves)
            asm.jump(self.labels[yes])
            asm.here(other)
            self.moves(no_moves)
            self.go(no)
        elif kind == TRAP or kind == UNREACHABLE:
            asm.byte(0x0F)
            asm.byte(0x0B)
        else:
            raise Refused(f"the branch {self.shapes.all[f.shape[last]].inst.op}")

    def go(self, block: int) -> None:
        if block != self.next:
            self.asm.jump(self.labels[block])

    # ---- tests

    def test(self, n: int, masked: int) -> list[int]:
        """Leaves the flags, and says which conditions hold: all of [E, NP], any of others."""
        asm = self.asm
        f = self.f
        sh = self.shapes.all[f.shape[n]]
        if sh.kind == ICMP:
            a, b = f.args[n]
            cond = CONDITIONS[sh.pred]
            if masked >= 0:
                x, mask = f.args[masked]
                asm.test_imm(self.int_place(x, RAX), self.word(mask))
                return [cond]
            if f.type[a] == T_I8 and SLT <= sh.pred <= SLE:
                raise Refused("an order of i8")
            if f.what[a] != MADE:
                a, b, cond = b, a, CONDITIONS[TURNED[sh.pred]]
            if self.immediate(b):
                p = self.int_place(a, RAX)
                number = self.word(b)
                if number == 0 and p >= 0 and cond in [E, NE_, L, GE]:
                    asm.test(p, p)
                    return [S if cond == L else NS if cond == GE else cond]
                asm.alu_imm(CMP_, p, number)
                return [cond]
            r = self.int_register(a, RAX)
            asm.alu(CMP_, r, self.int_place(b, R11))
            return [cond]
        if sh.kind == FCMP:
            x, y = f.args[n]
            if sh.pred == SLT or sh.pred == SLE:  # (with a NaN neither A nor AE holds)
                x, y = y, x
            p1 = self.float_place(x)
            r1 = p1 if 0 <= p1 < 16 else X1
            asm.movsd(r1, p1)
            asm.compare_sd(r1, self.float_place(y))
            if sh.pred <= NE:
                return [E, NP] if sh.pred == EQ else [NE_, P]
            return [A if sh.pred == SLT or sh.pred == SGT else AE]
        self.binary(n, sh)
        return [O]

    def flag(self, n: int, to: int) -> list[int]:
        """The same as a value, 1 or 0. The flags of a comparison of ints stay."""
        asm = self.asm
        conds = self.test(n, -1)
        if len(conds) == 1 and to >= 0:
            asm.setcc(conds[0], RAX, to)
            return conds
        asm.setcc(conds[0], RAX)
        if len(conds) == 2:
            asm.setcc(conds[1], RDX)
            asm.alu(AND_ if conds[0] == E else OR_, RAX, RDX)
        self.move(to, RAX, False)
        return conds

    def choose(self, n: int, cond: int) -> int:
        """A select, by the flags: where it is worked out."""
        a = self.f.args[n]
        to = self.place[self.f.first[n]]
        other = self.int_place(a[1], R11)
        w = to if to >= 0 and to != other else RAX
        self.move(w, self.source(a[2]), False)
        self.asm.cmov(cond, w, other)
        return w

    # ---- instructions

    def binary(self, n: int, sh: Shape) -> None:
        """An int operation; the flags are left as it sets them."""
        asm = self.asm
        f = self.f
        kind = sh.kind
        kind = ADD if kind == ADD_OVF or kind == PTRADD else SUB if kind == SUB_OVF else MUL if kind == MUL_OVF else kind
        a, b = f.args[n]
        to = self.place[f.first[n]]
        if kind != SUB and f.what[a] == INT:
            a, b = b, a
        if kind != SUB and f.what[b] == MADE and self.place[b] == to:
            a, b = b, a
        w = to if to >= 0 else RAX
        number = self.word(b) if f.what[b] == INT else 0
        imm = self.immediate(b)
        if kind == MUL and imm:
            asm.imul_imm(w, self.int_place(a, RAX), number)
            self.move(to, w, False)
            return
        if kind == AND and f.what[b] == INT and number == (1 << 32) - 1:
            asm.mov32(w, self.int_place(a, RAX))
            self.move(to, w, False)
            return
        right = 0 if imm else self.int_place(b, R11)
        w = to if to >= 0 and (imm or right != to) else RAX
        self.move(w, self.source(a), False)
        if kind == MUL:
            asm.imul(w, right)
        else:
            op = ADD_ if kind == ADD else SUB_ if kind == SUB else AND_ if kind == AND else OR_ if kind == OR else XOR_
            if imm:
                asm.alu_imm(op, w, number)
            else:
                asm.alu(op, w, right)
        self.move(to, w, False)

    def inst(self, n: int) -> None:
        asm = self.asm
        f = self.f
        shapes = self.shapes
        sh = shapes.all[f.shape[n]]
        kind = sh.kind
        if kind == CALL:
            self.call(n, sh)
            return
        if not sh.plain:
            raise Refused(f"{sh.inst.op} of a type that has no register")
        a = f.args[n]
        # (an i8 has zeros above it: whatever wants its sign, or shifts by a number modulo 8, would be wrong)
        if sh.bits == 8 and (ADD <= kind <= MUL or SHL <= kind <= SDIV or ADD_OVF <= kind <= MUL_OVF) or kind == STOF and f.type[a[0]] == T_I8:
            raise Refused(f"{sh.inst.op} of 8 bits")
        if kind == STORE:
            self.store(n)
            return
        if not sh.results:
            raise Refused(sh.inst.op)
        first = f.first[n]
        to = self.place[first]
        floats = shapes.floats[sh.results[0]]
        w = to if to >= 0 else X1 if floats else RAX  # where it is worked out
        if ADD <= kind <= XOR or kind == PTRADD:
            self.binary(n, sh)
            return
        if ADD_OVF <= kind <= MUL_OVF:
            self.binary(n, sh)
            if self.a.uses[first + 1]:
                asm.setcc(O, RAX)
                self.move(self.place[first + 1], RAX, False)
            return
        if kind == ICMP or kind == FCMP:
            self.flag(n, to)
            return
        if SHL <= kind <= LSHR:
            how = SHL_ if kind == SHL else SHR_ if kind == LSHR else SAR_
            if f.what[a[1]] != INT:
                # (by cl alone: rcx, which may hold another value, waits in r11)
                self.move(RAX, self.source(a[0]), False)
                self.move(RDX, self.source(a[1]), False)
                asm.mov(R11, RCX)
                asm.mov(RCX, RDX)
                asm.shift_by_cl(how, RAX)
                asm.mov(RCX, R11)
                self.move(to, RAX, False)
                return
            self.move(w, self.source(a[0]), False)
            asm.shift(how, w, f.num[a[1]] & 63)
        elif kind == SDIV or kind == SREM:
            self.move(RAX, self.source(a[0]), False)
            by = self.int_place(a[1], R11)
            w = RAX if kind == SDIV else RDX
            if kind == SREM and f.what[a[1]] == MADE:  # (the least number by -1 has a rest, 0, but no quotient: the processor stops)
                divide, done = asm.label(), asm.label()
                asm.alu_imm(CMP_, by, -1)
                asm.jump_if(NE_, divide)
                asm.set(RDX, 0)
                asm.jump(done)
                asm.here(divide)
                asm.idiv(by)
                asm.here(done)
            elif kind == SREM and f.is_int(a[1], -1):
                asm.set(RDX, 0)
            else:
                asm.idiv(by)
        elif kind == SELECT:
            if floats:
                raise Refused("a select of floats")
            c = self.int_register(a[0], R11)
            asm.mov(RDX, c)
            asm.test(RDX, RDX)
            w = self.choose(n, NE_)
        elif kind == ZEXT or kind == TRUNC:
            asm.low_byte(w, self.int_place(a[0], RAX))
        elif FADD <= kind <= FDIV:
            left, right = a
            if (kind == FADD or kind == FMUL) and (f.what[left] == FLOAT or self.float_place(right) == to):
                left, right = right, left
            p = self.float_place(right)
            if p == w:
                w = X1
            asm.movsd(w, self.float_place(left))
            asm.sse(ADDSD if kind == FADD else SUBSD if kind == FSUB else MULSD if kind == FMUL else DIVSD, w, p)
        elif kind == FSQRT:
            asm.sse(SQRTSD, w, self.float_place(a[0]))
        elif kind == FNEG or kind == FABS:
            asm.movsd(X2, asm.constant(-(1 << 63) if kind == FNEG else (1 << 63) - 1))
            asm.movsd(w, self.float_place(a[0]))
            asm.logic_sd(0x57 if kind == FNEG else 0x54, w, X2)
        elif kind == STOF:
            asm.to_float(w, self.int_place(a[0], RAX))
        elif kind == BITSF:
            if f.what[a[0]] == FLOAT:
                asm.set(w, f.num[a[0]])
            else:
                p = self.place[a[0]]
                if p >= 0:
                    asm.float_bits(w, p)
                else:
                    asm.mov(w, p)
        elif kind == FBITS:
            q = self.int_place(a[0], RAX)
            if q >= 0:
                asm.bits_float(w, q)
            else:
                asm.movsd(w, q)
        elif kind == ITOP or kind == PTOI:
            self.move(w, self.source(a[0]), False)
        elif kind == LOAD:
            if floats:
                self.memory(n, 0, RAX, RDX, 0xF2, 0, TWO | 0x10, w)
            elif sh.bits == 8:
                self.memory(n, 0, RAX, RDX, 0, 0, TWO | 0xB6, w)
            else:
                self.memory(n, 0, RAX, RDX, 0, 8, 0x8B, w)
        elif kind == ADDR:
            self.address(a, sh.plan, w)
        else:
            raise Refused(f"the instruction {sh.inst.op}")
        self.move(to, w, floats)

    def memory(self, n: int, first: int, scratch: int, other: int, prefix: int, wide: int, code: int, reg: int, tail: int = 0, byte: bool = False) -> None:
        """An instruction with the memory that load or store n means, whose address is its operand `first`; the index behind it, in a slot, goes
        to `other`."""
        asm = self.asm
        f = self.f
        a = f.args[n]
        offset = self.a.offset.get(n, 0)
        p = a[first]
        if f.what[p] == SYM and f.symbols[f.num[p]] in self.a.near:
            asm.near(prefix, wide, code, reg, f.symbols[f.num[p]], offset, tail, byte)
            return
        base = self.int_register(p, scratch)
        if n in self.a.scale:
            asm.at_(prefix, wide, code, reg, base, offset, byte, self.int_register(a[first + 1], other), self.a.scale[n])
        else:
            asm.at_(prefix, wide, code, reg, base, offset, byte)

    def store(self, n: int) -> None:
        asm = self.asm
        x = self.f.args[n][0]
        t = self.f.type[x]
        if self.shapes.floats[t]:
            q = self.float_place(x)
            r = q if 0 <= q < 16 else X1
            asm.movsd(r, q)
            self.memory(n, 1, R11, RDX, 0xF2, 0, TWO | 0x11, r)
        elif t == T_I8:
            self.memory(n, 1, R11, RDX, 0, 0, 0x88, self.int_register(x, RAX), 0, True)
        elif self.immediate(x):
            self.memory(n, 1, R11, RDX, 0, 8, 0xC7, 0, 4)
            asm.four(self.word(x))
        else:
            self.memory(n, 1, R11, RDX, 0, 8, 0x89, self.int_register(x, RAX))

    def address(self, a: list[int], plan: list[int], w: int) -> None:
        """A path of fields and indexes: what is constant is summed, each index is scaled and added."""
        asm = self.asm
        f = self.f
        offset = plan[0]
        base = self.int_register(a[0], RAX)
        if len(plan) == 2 and plan[1] in [1, 2, 4, 8] and f.what[a[1]] != INT and self.shapes.bits[f.type[a[1]]] == 64:
            asm.lea_scaled(w, base, self.int_register(a[1], R11), [1, 2, 4, 8].index(plan[1]), offset)
            return
        for k in range(1, len(plan)):
            i, size = a[k], plan[k]
            if f.what[i] == INT:
                offset += f.num[i] * size
                continue
            if self.shapes.bits[f.type[i]] != 64:
                raise Refused("an index of fewer bits")
            r = self.int_register(i, R11)
            if size in [1, 2, 4, 8]:
                asm.lea_scaled(RAX, base, r, [1, 2, 4, 8].index(size), 0)
            else:
                asm.imul_imm(RDX, r, size)
                asm.lea_scaled(RAX, base, RDX, 0, 0)
            base = RAX
        if offset:
            asm.lea(w, base, offset)
        else:
            asm.mov(w, base)

    def call(self, n: int, sh: Shape) -> None:
        asm = self.asm
        f = self.f
        args = f.args[n]
        moves = Moves()
        kept = self.a.across.get(n, [])
        for i in range(len(kept)):
            self.move(self.kept - i, self.place[kept[i]], self.shapes.floats[f.type[kept[i]]])
        if sh.inst.callee[0] == "!":  # (it takes one word, in rax, and leaves every other register as it was)
            moves.add(RAX, self.source(args[0]), False)
            self.moves(moves)
            asm.symbol(R11, sh.inst.callee[1:])
            asm.call_register(R11)
            return
        there = 1 if sh.inst.callee[0] == "@" else 0  # (the first argument is the function's address)
        where = convention(self.shapes, sh.args[there:])
        for i in range(len(where)):
            moves.add(where[i], self.source(args[there + i]), self.shapes.floats[sh.args[there + i]])
        if there:
            moves.add(RAX, self.source(args[0]), False)
        self.moves(moves)
        label = self.known.get(sh.inst.callee, -1)
        if label >= 0:
            asm.call(label)
        elif there:
            asm.call_register(RAX)
        elif sh.inst.callee[0] == "*":  # (the word at an address says where the function is)
            asm.symbol(RAX, sh.inst.callee[1:])
            asm.byte(0xFF)
            asm.byte(0x10)
        else:
            if sh.inst.callee in self.a.near:
                asm.call_near(sh.inst.callee)
            else:
                asm.symbol(RAX, sh.inst.callee)
                asm.call_register(RAX)
        got = self.results(sh.results)
        back = Moves()
        for i in range(len(got)):
            back.add(self.place[f.first[n] + i], got[i], self.shapes.floats[sh.results[i]])
        self.moves(back)
        for i in range(len(kept)):
            self.move(self.place[kept[i]], self.kept - i, self.shapes.floats[f.type[kept[i]]])


def compile_flat(functions: list[Flat], registers: int = 99, near: list[str] | None = None) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
    """The code of the functions, one after another; where each begins; and where the address of a function outside is to be written. A symbol of
    `near` is reached from the code: where one is to be written, NEAR is added, for four bytes, which are how far it is from their own
    place, and hold what is to be added to that."""
    asm = Asm()
    known = {f.name: asm.label() for f in functions}
    starts: dict[str, int] = {}
    for f in functions:
        while len(asm.code) % 16:
            asm.byte(0xCC)
        starts[f.name] = len(asm.code)
        asm.here(known[f.name])
        Emitter(asm, f, known, registers, near).run()
    return asm.finish(), starts, asm.symbols


def compile_module(module: Module, registers: int = 99) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
    kit = Kit(core_table())
    return compile_flat([flatten(kit, f, module) for f in module.functions if f.blocks], registers)
