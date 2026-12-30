# SPDX-License-Identifier: MIT
"""MIR to x86-64: selection in place (the same data structure, LIR's instructions), a linear scan
over whole intervals, and the bytes.

rdi holds the frame's registers throughout; rax, rcx, xmm0 and xmm1 are for within an
instruction. The code is called as a stencil is and answers the pc to go on at."""

from __future__ import annotations

from step0.code import (
    ADDI, ADDO, AND, ANDI, ENTRY, EQ, F, FADD, FBITS, FCMP, FMUL, FNEG, FSUB, GE, GT, I2F, ICMP, ICMPI, IMULI, JUMP, KF, KI,
    LE, LEAVE, LT, MOVI, MOVSDK, MULO, NE, NONE, OR, ORI, POLL, SMALL, SUBI, SUBO, TESTI, XOR, XORI, Block, Unit,
)  # fmt: skip

RAX = 0
RCX = 1
RSP = 4
RDI = 7
POOL = [2, 6, 8, 9, 10, 11, 3, 5, 12, 13, 14, 15]  # rbx, rbp and r12 up are the caller's
SAVED = [False, False, False, True, False, True, False, False, False, False, False, False, True, True, True, True]
XPOOL = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
SLOT = 100  # a place from there on is on the machine's stack
HOME = 10000  # ... and from there on a VM register, which holds what it held at the entry

# condition codes
CC_O = 0
CC_E = 4
CC_NE = 5
CC_A = 7
CC_AE = 3
CC_P = 10
CC_GE = 13
ICC = [4, 5, 12, 14, 15, 13]
TURNED = [EQ, NE, GT, GE, LT, LE]

# what the code's relocations name
AT_INTERRUPT = 0
AT_STEP = 1
AT_FAILS = 2
AT_COUNT = 3


def fits(k: int) -> bool:
    return -(1 << 31) <= k < 1 << 31


class X86:
    def __init__(self, u: Unit, regs: int, fail: int, every: int, lose: bool) -> None:
        self.u = u
        self.regs = regs  # how many registers of each kind may be used
        self.fail = fail  # tests: this guard fails (-1: none, -2: every one) ...
        self.every = every  # ... each so many times that it is met, a power of two
        self.lose = lose
        n = len(u.vals)
        self.loc = [-1] * n
        self.start = [-1] * n
        self.end = [-1] * n
        self.hint = [-1] * n
        self.free: list[int] = []  # by register, 16 and up the xmms: from which place on it is free
        self.holds = [-1] * 32
        self.slots = 0
        self.weighted = False  # who goes to the stack: the least read, by loops; else the longest
        self.weight = [0] * n
        self.read_again = [False] * n
        self.guards = 0
        self.out: list[int] = []
        self.block_at: list[int] = []
        self.after: list[int] = []  # by block: the one whose code follows
        self.fix_at: list[int] = []  # jumps to blocks and stubs
        self.fix_to: list[int] = []
        self.stub_state: list[int] = []
        self.stub_guard: list[bool] = []
        self.stub_edge: list[int] = []
        self.stub_undo: list[int] = []  # an add or a sub that was done in place
        self.stub_at: list[int] = []
        self.stub_locs: list[list[int]] = []  # by stub: where its state's values are (empty: `loc` says)
        self.snap: list[int] = []
        self.source: list[int] = []
        self.target: list[int] = []
        self.moved: list[int] = []
        self.relocs: list[int] = []
        self.frame = 0
        self.saved: list[int] = []

    # -- selection

    def constant(self, v: int) -> bool:
        return v >= 0 and self.u.vals[v].op == KI

    def uses(self) -> None:
        """Which values something reads, but the branch right behind them."""
        u = self.u
        read = self.read_again
        for b in u.blocks:
            for v in b.insts:
                i = u.vals[v]
                if i.a >= 0:
                    read[i.a] = True
                if i.b >= 0:
                    read[i.b] = True
                if i.state >= 0:
                    for w in u.states[i.state].vals:
                        read[w] = True
            if b.state >= 0 and b.end == LEAVE:
                for w in u.states[b.state].vals:
                    read[w] = True
            if b.end >= ICMP and b.end != LEAVE:
                at = len(b.insts) - 1
                while at >= 0 and (u.vals[b.insts[at]].op == KI or u.vals[b.insts[at]].op == KF):
                    at -= 1  # (constants go from here)
                last = b.insts[at] if at >= 0 else -1
                for w in (b.a, b.b):
                    if w >= 0 and w != last:
                        read[w] = True
            for w in b.args0:
                read[w] = True
            for w in b.args1:
                read[w] = True

    def select(self) -> None:
        u = self.u
        kept: list[bool] = [False] * len(u.vals)
        self.uses()
        for b in u.blocks:
            for v in b.insts:
                i = u.vals[v]
                op = i.op
                if ADDO <= op <= XOR:
                    if op != SUBO and self.constant(i.a):
                        i.a, i.b = i.b, i.a
                    if self.constant(i.b):
                        k = u.vals[i.b].imm
                        if op == MULO:
                            k >>= 1
                        if fits(k) or (op == AND and 0 <= k < 1 << 32):
                            i.op = IMMEDIATE[op]
                            i.imm = k
                            i.b = -1
                if i.a >= 0:
                    kept[i.a] = True
                if i.b >= 0:
                    kept[i.b] = True
            if b.end == ICMP:
                if self.constant(b.a):
                    b.a, b.b = b.b, b.a
                    b.cond = TURNED[b.cond]
                if self.constant(b.b) and fits(u.vals[b.b].imm):
                    b.end = ICMPI
                    b.imm = u.vals[b.b].imm
                    b.b = -1
            if b.a >= 0:
                kept[b.a] = True
            if b.b >= 0:
                kept[b.b] = True
            for v in b.args0:
                kept[v] = kept[v] or u.vals[v].op == KF
            for v in b.args1:
                kept[v] = kept[v] or u.vals[v].op == KF
        # the constants that need a register, once, before the loop
        first: list[int] = []
        for b in u.blocks:
            out: list[int] = []
            for v in b.insts:
                i = u.vals[v]
                if i.op == KI or i.op == KF:
                    if kept[v]:
                        i.op = MOVI if i.op == KI else MOVSDK
                        first.append(v)
                else:
                    out.append(v)
            b.insts = out
            if b.end == ICMPI and b.imm == 0 and b.cond <= NE and len(b.insts) > 0 and b.insts[-1] == b.a:
                i = u.vals[b.a]
                if i.op == ANDI and fits(i.imm) and not self.read_again[b.a]:
                    i.op = TESTI
                    b.a = -1  # (the flags are there)
        u.blocks[0].insts += first

    # -- registers

    def use(self, v: int, at: int) -> None:
        if v >= 0 and at > self.end[v]:
            self.end[v] = at

    def use_state(self, s: int, at: int) -> None:
        for v in self.u.states[s].vals:
            self.use(v, at)

    def intervals(self) -> None:
        u = self.u
        at = 0
        begins: list[int] = []
        ends: list[int] = []
        for b in u.blocks:
            begins.append(at)
            for p in b.params:
                self.start[p] = at
                self.end[p] = at
            at += 2
            for v in b.insts:
                i = u.vals[v]
                self.use(i.a, at)
                self.use(i.b, at)
                if i.state >= 0:
                    # (what an add or a sub changes in place, its exit changes back)
                    undone = i.a if (i.op <= SUBO or i.op == ADDI or i.op == SUBI) and i.a != i.b else -1
                    for w in u.states[i.state].vals:
                        self.use(w, at if w == undone else at + 1)
                self.start[v] = at + 1
                self.end[v] = max(self.end[v], at + 1)
                at += 2
            self.use(b.a, at)
            self.use(b.b, at)
            if b.state >= 0 and b.end == LEAVE:
                self.use_state(b.state, at)
            for v in b.args0:
                self.use(v, at + 1)
            for v in b.args1:
                self.use(v, at + 1)
            ends.append(at + 1)
            at += 2
        # what is made before a loop and read in it lives to the loop's end
        last = [-1] * len(u.blocks)
        for n, b in enumerate(u.blocks):
            if 0 < b.to0 <= n:
                last[b.to0] = n
            if 0 < b.to1 <= n:
                last[b.to1] = n
            for k, p in enumerate(u.blocks[b.to0].params if b.to0 > 0 else []):
                self.near(p, b.args0[k])
            for k, p in enumerate(u.blocks[b.to1].params if b.to1 > 0 else []):
                self.near(p, b.args1[k])
        for n in range(len(u.blocks) - 1, 0, -1):
            if last[n] < 0:
                continue
            # (a loop within may go on behind this one's last edge back: its body comes after its way out)
            m = n + 1
            while m <= last[n]:
                last[n] = max(last[n], last[m])
                m += 1
            end = ends[last[n]]
            for v in range(len(self.start)):
                if 0 <= self.start[v] < begins[n] <= self.end[v] < end:
                    self.end[v] = end

        if self.weighted:
            self.weigh(last)

    def weigh(self, last: list[int]) -> None:
        """How often each value is read or made, a loop's round counted as eight."""
        for n, b in enumerate(self.u.blocks):
            w = 1
            for h in range(1, n + 1):
                if last[h] >= n:
                    w *= 8
            for p in b.params:
                self.weight[p] += w
            for v in b.insts:
                i = self.u.vals[v]
                self.weight[v] += w
                if i.a >= 0:
                    self.weight[i.a] += w
                if i.b >= 0:
                    self.weight[i.b] += w
            if b.a >= 0:
                self.weight[b.a] += w
            if b.b >= 0:
                self.weight[b.b] += w
            for v in b.args0:
                self.weight[v] += w
            for v in b.args1:
                self.weight[v] += w
        for v in range(len(self.weight)):  # (for the room it takes)
            self.weight[v] = self.weight[v] * 1024 // (self.end[v] - self.start[v] + 1)

    def near(self, p: int, v: int) -> None:
        """p and v are best in one register."""
        if self.hint[v] < 0:
            self.hint[v] = p
        if self.hint[p] < 0:
            self.hint[p] = v

    def give(self, v: int) -> None:
        """A register for v, or a place on the stack for it or for what is needed again last."""
        xmm = self.u.vals[v].ty == F
        pool = XPOOL if xmm else POOL
        base = 16 if xmm else 0
        at = self.start[v]
        best = -1
        h = self.hint[v]
        if h >= 0 and 0 <= self.loc[h] < SLOT and self.free[base + self.loc[h]] < at:
            best = self.loc[h]
        k = 0
        while best < 0 and k < len(pool) and k < self.regs:
            if self.free[base + pool[k]] < at:
                best = pool[k]
            k += 1
        if best < 0:
            far = v
            for k in range(min(len(pool), self.regs)):
                w = self.holds[base + pool[k]]
                if self.weight[w] < self.weight[far] if self.weighted else self.end[w] > self.end[far]:
                    far = w
            slot = SLOT + self.slots
            self.slots += 1
            if far == v:
                self.loc[v] = slot
                return
            best = self.loc[far]
            self.loc[far] = slot
        self.loc[v] = best
        self.free[base + best] = self.end[v]
        self.holds[base + best] = v

    def allocate(self) -> None:
        self.free = [-1] * 32
        for b in self.u.blocks:
            for p in b.params:
                self.give(p)
            for v in b.insts:
                if self.u.vals[v].ty != NONE and self.u.vals[v].op != TESTI:
                    self.give(v)

    # -- bytes

    def d32(self, x: int) -> None:
        out = self.out
        out.append(x & 0xFF)
        out.append(x >> 8 & 0xFF)
        out.append(x >> 16 & 0xFF)
        out.append(x >> 24 & 0xFF)

    def rr(self, prefix: int, wide: int, op: int, reg: int, rm: int) -> None:
        """An instruction of two registers; op above 0xff: 0x0f before it."""
        out = self.out
        if prefix != 0:
            out.append(prefix)
        rex = wide << 3 | reg >> 3 << 2 | rm >> 3
        if rex != 0:
            out.append(0x40 | rex)
        if op > 0xFF:
            out.append(0x0F)
        out.append(op & 0xFF)
        out.append(0xC0 | (reg & 7) << 3 | rm & 7)

    def mem(self, prefix: int, wide: int, op: int, reg: int, base: int, disp: int) -> None:
        """The same with [base + disp], base rdi or rsp."""
        out = self.out
        if prefix != 0:
            out.append(prefix)
        rex = wide << 3 | reg >> 3 << 2
        if rex != 0:
            out.append(0x40 | rex)
        if op > 0xFF:
            out.append(0x0F)
        out.append(op & 0xFF)
        short = disp < 128
        out.append((0x40 if short else 0x80) | (reg & 7) << 3 | base)
        if base == RSP:
            out.append(0x24)
        if short:
            out.append(disp)
        else:
            self.d32(disp)

    def imm(self, ext: int, r: int, k: int) -> None:
        """add, or, and, sub, xor or cmp r, k"""
        if ext == 4 and k >= 1 << 31:  # (the upper half is cleared, which it is in k)
            wide = 0
        else:
            wide = 1
        if -128 <= k < 128:
            self.rr(0, wide, 0x83, ext, r)
            self.out.append(k & 0xFF)
        else:
            self.rr(0, wide, 0x81, ext, r)
            self.d32(k)

    def movi(self, r: int, k: int) -> None:
        if 0 <= k < 1 << 32:
            if r > 7:
                self.out.append(0x41)
            self.out.append(0xB8 | r & 7)
            self.d32(k)
        elif fits(k):
            self.rr(0, 1, 0xC7, 0, r)
            self.d32(k)
        else:
            self.out.append(0x48 | r >> 3)
            self.out.append(0xB8 | r & 7)
            self.d32(k)
            self.d32(k >> 32)

    def rip(self, name: int, after: int) -> None:
        """The place of `name`, from the end of the instruction, `after` bytes on."""
        self.relocs.append(len(self.out))
        self.relocs.append(name)
        self.relocs.append(after)
        self.d32(0)

    def jump(self, cc: int, to: int) -> None:
        """to: a block, or -1 - a stub; cc -1: always"""
        if cc < 0:
            self.out.append(0xE9)
        else:
            self.out.append(0x0F)
            self.out.append(0x80 | cc)
        self.fix_at.append(len(self.out))
        self.fix_to.append(to)
        self.d32(0)

    def stub(self, state: int, guard: bool, edge: int) -> int:
        self.stub_state.append(state)
        self.stub_guard.append(guard)
        self.stub_edge.append(edge)
        self.stub_undo.append(-1)
        self.stub_locs.append(self.snap)
        return -len(self.stub_state)

    def at_place(self, prefix: int, wide: int, op: int, reg: int, at: int) -> None:
        if at >= HOME:
            self.mem(prefix, wide, op, reg, RDI, (at - HOME) * 8)
        else:
            self.mem(prefix, wide, op, reg, RSP, (at - SLOT) * 8)

    def move(self, to: int, at: int, xmm: bool) -> None:
        if to == at:
            return
        if xmm:
            if at >= SLOT and to >= SLOT:
                self.move(1, at, True)
                self.move(to, 1, True)
            elif at >= SLOT:
                self.at_place(0xF2, 0, 0x110, to, at)
            elif to >= SLOT:
                self.at_place(0xF2, 0, 0x111, at, to)
            else:
                self.rr(0, 0, 0x128, to, at)
        elif at >= SLOT and to >= SLOT:
            self.move(RCX, at, False)
            self.move(to, RCX, False)
        elif at >= SLOT:
            self.at_place(0, 1, 0x8B, to, at)
        elif to >= SLOT:
            self.at_place(0, 1, 0x89, at, to)
        else:
            self.rr(0, 1, 0x89, at, to)

    def reg(self, v: int, scratch: int) -> int:
        """The register that v is in, or is brought into."""
        at = self.loc[v]
        if at < SLOT:
            return at
        self.move(scratch, at, self.u.vals[v].ty == F)
        return scratch

    def bits(self, x: int, k: int) -> None:
        self.movi(RAX, k)
        self.rr(0x66, 1, 0x16E, x, RAX)

    # -- the instructions

    def guard(self, state: int) -> int:
        """The stub of a guard; and, in a test, the guard that fails."""
        n = self.guards
        self.guards += 1
        s = self.stub(state, True, -1)
        if self.fail == n or self.fail == -2:
            if self.every > 1:
                self.out += [0xFF, 0x05]  # inc
                self.rip(AT_COUNT, 0)
                self.out += [0xF7, 0x05]  # test
                self.rip(AT_COUNT, 4)
                self.d32(self.every - 1)
                self.jump(CC_E, s)
            else:
                self.jump(-1, s)
        return s

    def undoing(self, s: int, v: int) -> int:
        """The stub s, or where the add or sub v took the place of its first operand, one that changes
        it back first."""
        i = self.u.vals[v]
        if i.op == IMULI or i.op == MULO or self.loc[v] != self.loc[i.a]:
            return s
        t = self.stub(self.stub_state[-1 - s], True, -1)
        self.stub_undo[-1 - t] = v
        return t

    def undo(self, v: int) -> None:
        i = self.u.vals[v]
        d = self.loc[v]
        if i.op == ADDI or i.op == SUBI:
            self.imm(5 if i.op == ADDI else 0, d, i.imm)
        else:
            self.rr(0, 1, 0x29 if i.op == ADDO else 0x01, self.reg(i.b, RCX), d)

    def inst(self, v: int) -> None:
        i = self.u.vals[v]
        op = i.op
        if op == POLL:
            s = self.stub(i.state, False, -1)
            self.out += [0x83, 0x3D]  # cmp dword [interrupt], 0
            self.rip(AT_INTERRUPT, 1)
            self.out.append(0)
            self.jump(CC_NE, s)
            self.out += [0x48, 0x83, 0x3D]  # cmp qword [to_step], 0
            self.rip(AT_STEP, 1)
            self.out.append(0)
            self.jump(CC_GE, s)
            return
        if op == TESTI:
            a = self.reg(i.a, RCX)
            self.rr(0, 0 if i.imm >= 0 else 1, 0xF7, 0, a)
            self.d32(i.imm)
            return
        to = self.loc[v]
        xmm = i.ty == F
        d = to if to < SLOT else 0  # (rax or xmm0)
        if op == ENTRY:
            if xmm:
                self.mem(0xF2, 0, 0x110, d, RDI, i.imm * 8)
            else:
                self.mem(0, 1, 0x8B, d, RDI, i.imm * 8)
        elif op == MOVI:
            self.movi(d, i.imm)
        elif op == FBITS:
            self.rr(0x66, 1, 0x17E, self.reg(i.a, 0), d)
        elif op == MOVSDK:
            self.bits(d, i.imm)
        elif op == SMALL:
            s = self.guard(i.state)
            a = self.reg(i.a, RAX)
            if a > 3:
                self.out.append(0x41 if a > 7 else 0x40)
            self.out += [0xF6, 0xC0 | a & 7, 1]
            self.jump(CC_NE, s)
            self.move(d, a, False)
        elif op == I2F:
            a = self.reg(i.a, RCX)
            self.move(RAX, a, False)
            self.rr(0, 1, 0xD1, 7, RAX)
            self.rr(0, 0, 0x157, d, d)
            self.rr(0xF2, 1, 0x12A, d, RAX)
        elif op == FNEG:
            a = self.reg(i.a, 1)
            self.move(0, a, True)
            self.bits(1, -(1 << 63))
            self.rr(0, 0, 0x157, 0, 1)
            self.move(d, 0, True)
        elif FADD <= op <= FMUL:
            a = self.reg(i.a, 0)
            b = self.reg(i.b, 1)
            if d == b and d != a:
                if op == FSUB:
                    self.move(0, a, True)
                    self.rr(0xF2, 0, 0x15C, 0, b)
                    self.move(d, 0, True)
                else:
                    self.rr(0xF2, 0, FLOATS[op - FADD], d, a)
            else:
                self.move(d, a, True)
                self.rr(0xF2, 0, FLOATS[op - FADD], d, b)
        elif op >= ADDI:
            s = self.guard(i.state) if op <= IMULI else 0
            a = self.reg(i.a, RCX)
            if op == IMULI:
                self.rr(0, 1, 0x69, d, a)
                self.d32(i.imm)
            else:
                self.move(d, a, False)
                self.imm(EXT[op - ADDI], d, i.imm)
            if op <= IMULI:
                self.jump(CC_O, self.undoing(s, v))
        else:
            s = self.guard(i.state) if op <= MULO else 0
            a = self.reg(i.a, RAX)
            b = self.reg(i.b, RCX)
            if op == MULO:
                self.move(RAX, a, False)
                self.rr(0, 1, 0xD1, 7, RAX)
                self.rr(0, 1, 0x1AF, RAX, b)
                self.jump(CC_O, s)
                self.move(d, RAX, False)
            else:
                if d == b and d != a:
                    if op == SUBO:
                        self.move(RAX, a, False)
                        self.rr(0, 1, 0x29, b, RAX)
                        self.move(d, RAX, False)
                    else:
                        self.rr(0, 1, INTS[op - ADDO], a, d)
                else:
                    self.move(d, a, False)
                    self.rr(0, 1, INTS[op - ADDO], b, d)
                if op <= SUBO:
                    self.jump(CC_O, self.undoing(s, v))
        if to >= SLOT:
            self.move(to, d, xmm)

    def edge(self, n: int, second: bool) -> None:
        """The moves of an edge of block n: `source`, `target` and `moved`, a constant's source -1."""
        b = self.u.blocks[n]
        args = b.args1 if second else b.args0
        params = self.u.blocks[b.to1 if second else b.to0].params
        self.source.clear()
        self.target.clear()
        self.moved.clear()
        for k in range(len(args)):
            if self.loc[args[k]] != self.loc[params[k]]:
                self.source.append(self.loc[args[k]])
                self.target.append(self.loc[params[k]])
                self.moved.append(args[k])

    def load(self, to: int, v: int) -> None:
        """The constant v, made in place."""
        i = self.u.vals[v]
        if to >= SLOT:
            self.movi(RAX, i.imm)
            self.move(to, RAX, False)
        elif i.ty == F:
            self.bits(to, i.imm)
        else:
            self.movi(to, i.imm)

    def in_xmm(self, moved: int) -> bool:
        return self.u.vals[moved].ty == F

    def pass_on(self, n: int, second: bool) -> None:
        """The moves of an edge, all at once."""
        self.edge(n, second)
        for xmm in (False, True):
            source: list[int] = []
            target: list[int] = []
            for k in range(len(self.source)):
                if self.source[k] >= 0 and self.in_xmm(self.moved[k]) == xmm:
                    source.append(self.source[k])
                    target.append(self.target[k])
            while len(source) > 0:
                k = 0
                while k < len(source) and target[k] in source:
                    k += 1
                if k == len(source):  # only rings are left: one of its values steps aside
                    aside = source[0]
                    self.move(0, aside, xmm)
                    for j in range(len(source)):
                        if source[j] == aside:
                            source[j] = 0
                    continue
                self.move(target[k], source[k], xmm)
                source.pop(k)
                target.pop(k)
        for k in range(len(self.source)):
            if self.source[k] < 0:
                self.load(self.target[k], self.moved[k])

    def end_of(self, n: int, b: Block) -> None:
        if b.end == LEAVE:
            self.leave(b.state, False, self.snap)
            return
        if b.end == JUMP:
            self.pass_on(n, False)
            if b.to0 != self.after[n]:
                self.jump(-1, b.to0)
            return
        # to0 where it holds, else to1: each way's moves are its own
        yes = b.to0
        no = b.to1
        turned = no != self.after[n] and yes == self.after[n]
        cond = NOT[b.cond] if turned and (b.end != FCMP or b.cond < LT) else b.cond
        if turned:
            yes, no = no, yes
        self.edge(n, turned)
        if len(self.source) > 0:
            yes = self.stub(-1, False, n * 2 + (1 if turned else 0))
        if b.end == FCMP:
            x = self.reg(b.a, 0)
            y = self.reg(b.b, 1)
            if cond == LT or cond == LE:
                x, y = y, x
            self.rr(0x66, 0, 0x12E, x, y)
            if cond == EQ:
                skip = len(self.out)
                self.out += [0x7A, 6]  # jp, over the jump
                self.jump(CC_E, yes)
                assert len(self.out) == skip + 8
            elif cond == NE:
                self.jump(CC_P, yes)
                self.jump(CC_NE, yes)
            else:
                cc = CC_A if cond == LT or cond == GT else CC_AE
                self.jump(cc ^ 1 if turned else cc, yes)  # (a NaN: the other way, whichever that is)
        else:
            if b.a >= 0:
                x = self.reg(b.a, RAX)
                if b.end == ICMPI:
                    self.imm(7, x, b.imm)
                else:
                    self.rr(0, 1, 0x39, self.reg(b.b, RCX), x)
            self.jump(ICC[cond], yes)
        self.pass_on(n, not turned)
        if no != self.after[n]:
            self.jump(-1, no)

    def leave(self, state: int, guard: bool, locs: list[int]) -> None:
        """Writes what the VM's registers do not hold yet, and answers the pc."""
        s = self.u.states[state]
        n = len(s.regs)
        if self.lose and n > 0:
            n -= 1
        for k in range(n):
            v = s.vals[k]
            at = self.loc[v] if len(locs) == 0 else locs[k]
            i = self.u.vals[v]
            if at < 0:
                self.movi(RAX, i.imm)
                at = RAX
            elif at >= SLOT:
                self.move(RAX, at, False)
                at = RAX
            elif i.ty == F:
                self.mem(0xF2, 0, 0x111, at, RDI, s.regs[k] * 8)
                continue
            self.mem(0, 1, 0x89, at, RDI, s.regs[k] * 8)
        if guard:
            self.out += [0xFF, 0x0D]  # dec
            self.rip(AT_FAILS, 0)
        self.movi(RAX, s.pc)
        if self.frame > 0:
            self.rr(0, 1, 0x81, 0, RSP)
            self.d32(self.frame)
        for k in range(len(self.saved) - 1, -1, -1):
            self.push(0x58, self.saved[k])
        self.out.append(0xC3)

    def push(self, op: int, r: int) -> None:
        if r > 7:
            self.out.append(0x41)
        self.out.append(op | r & 7)

    # what goralloc.py, where a value's place changes on the way, does around the instructions

    def begin(self, n: int) -> None:
        pass

    def place(self, v: int) -> None:
        pass

    def locate(self, v: int) -> None:
        pass

    def made(self, v: int) -> None:
        pass

    def finish(self, n: int) -> None:
        pass

    def callee_saved(self) -> list[bool]:
        used = [False] * 16
        for v in range(len(self.loc)):
            if 0 <= self.loc[v] < 16 and self.u.vals[v].ty != F:
                used[self.loc[v]] = True
        return used

    def emit(self) -> None:
        u = self.u
        used = self.callee_saved()
        for r in range(16):
            if used[r] and SAVED[r]:
                self.saved.append(r)
                self.push(0x50, r)
        self.frame = self.slots * 8
        if self.frame > 0:
            self.rr(0, 1, 0x81, 5, RSP)
            self.d32(self.frame)
        # the code of the ways out comes last
        order = [n for n, b in enumerate(u.blocks) if b.end != LEAVE or n == 0]
        order += [n for n, b in enumerate(u.blocks) if b.end == LEAVE and n > 0]
        self.block_at = [0] * len(order)
        self.after = [-1] * len(order)
        for k in range(len(order) - 1):
            self.after[order[k]] = order[k + 1]
        for n in order:
            b = u.blocks[n]
            self.block_at[n] = len(self.out)
            self.begin(n)
            for v in b.insts:
                self.place(v)
                self.inst(v)
                self.made(v)
            self.finish(n)
            self.end_of(n, b)
        k = 0
        while k < len(self.stub_state):
            self.stub_at.append(len(self.out))
            if self.stub_edge[k] >= 0:
                b = u.blocks[self.stub_edge[k] >> 1]
                second = self.stub_edge[k] & 1 == 1
                to = b.to1 if second else b.to0
                self.pass_on(self.stub_edge[k] >> 1, second)
                self.jump(-1, to)
            else:
                if self.stub_undo[k] >= 0:
                    self.locate(self.stub_undo[k])
                    self.undo(self.stub_undo[k])
                self.leave(self.stub_state[k], self.stub_guard[k], self.stub_locs[k])
            k += 1
        for k in range(len(self.fix_at)):
            to = self.fix_to[k]
            at = self.fix_at[k]
            x = (self.block_at[to] if to >= 0 else self.stub_at[-1 - to]) - at - 4
            self.out[at] = x & 0xFF
            self.out[at + 1] = x >> 8 & 0xFF
            self.out[at + 2] = x >> 16 & 0xFF
            self.out[at + 3] = x >> 24 & 0xFF

    def run(self) -> None:
        self.select()
        self.intervals()
        self.allocate()
        self.emit()


IMMEDIATE: dict[int, int] = {ADDO: ADDI, SUBO: SUBI, MULO: IMULI, AND: ANDI, OR: ORI, XOR: XORI}
EXT = [0, 5, 0, 4, 1, 6]  # ADDI's and on
FLOATS = [0x158, 0x15C, 0x159]
INTS = [0x01, 0x29, 0, 0x21, 0x09, 0x31]  # ADDO's and on
NOT = [NE, EQ, GE, GT, LE, LT]
