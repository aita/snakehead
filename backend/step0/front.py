# SPDX-License-Identifier: MIT
"""Bytecode to MIR: the part of a function reachable from one pc, or the loop whose head that pc
is, as a unit whose parameters are the VM's registers there."""

from __future__ import annotations

from step0.code import (
    ENTRY, EQ, F, FADD, FBITS, FCMP, FMUL, FNEG, FSUB, GE, GT, I, ICMP, JUMP, KF, KI, LE, LEAVE, LT, NE, NONE, PARAM, POLL,
    PY_ADD, PY_AND, PY_I2F, PY_MASK, PY_MUL, PY_OR, PY_SUB, PY_XOR, W, Block, State, Unit,
)  # fmt: skip

# the opcodes, by runtime/vm/opcodes.def (written by hand: nothing compares them)
NOP = 0
MOV = 1
LOADK = 2
LOADI = 3
ADDI = 8
SUBI = 9
MULI = 10
MODI = 12
BAND = 14
BOR = 15
BXOR = 16
ADDF = 21
SUBF = 22
MULF = 23
NEGF = 28
I2F = 29
JMP = 53
LOOP = 56
RET = 60
RET0 = 61
JFEQI = 127
JFGEI = 132
JFEQF = 133
JFGEF = 138
FORLT = 139
FORGT = 140

# how a register is read next
DEAD = 0
WORD = 1
INT = 2
FLOAT = 3
MIXED = 4

CONDS = [EQ, NE, LT, LE, GT, GE]


def joined(x: int, y: int) -> int:
    if x == y or y == DEAD:
        return x
    if x < WORD or (x == WORD and y != DEAD):
        return y
    if y == WORD:
        return x
    return MIXED


class Front:
    def __init__(self, code: list[int], kwords: list[int], nregs: int, entry: int, loop: bool) -> None:
        self.code = code
        self.kwords = kwords
        self.nregs = nregs
        self.entry = entry
        self.loop = loop
        self.u = Unit()
        self.u.entry = entry
        # by pc: the instruction's fields; `next` 0: no instruction begins there
        n = len(code)
        self.op = [0] * n
        self.a = [0] * n
        self.b = [0] * n
        self.c = [0] * n
        self.next = [0] * n
        self.jump = [-1] * n  # where it may go beside the next one
        self.known = [False] * n  # it is translated here; else the unit is left before it
        self.starts = [False] * (n + 1)
        self.need: list[int] = []  # by pc and register
        # the bytecode's blocks, in reverse postorder
        self.heads: list[int] = []
        self.number: list[int] = [-1] * (n + 1)
        self.written = [False] * nregs
        self.env: list[int] = []
        self.home: list[int] = []  # what each register holds in the VM's frame: its entry's value
        self.cur = Block()
        self.waiting: list[list[list[int]]] = []  # by block: the environments of the edges into it so far
        self.from_block: list[list[int]] = []
        self.preds: list[int] = []
        self.ints: dict[int, int] = {}  # the constants, by their bits
        self.floats: dict[int, int] = {}
        self.others: dict[int, int] = {}

    def decode(self) -> None:
        pc = 0
        code = self.code
        n = len(code)
        w2 = 0
        last = -1
        while pc < n:
            ins = code[pc]
            op = ins & 0xFF
            self.op[pc] = op
            self.a[pc] = ins >> 8 & 0xFF
            self.b[pc] = ins >> 16 & 0xFF
            self.c[pc] = ins >> 24 & 0xFF
            size = 1
            known = False
            if op == JMP or op == LOOP:
                self.jump[pc] = pc + 1 + (ins >> 16 & 0xFFFF) - 32768
                known = True
            elif JFEQI <= op <= FORGT:
                w2 = code[pc + 1]
                self.jump[pc] = pc + 2 + (w2 - (1 << 32) if w2 >= 1 << 31 else w2)
                size = 2
                known = True
            elif NOP <= op <= LOADI or ADDI <= op <= MULI or BAND <= op <= BXOR or ADDF <= op <= MULF or op == NEGF or op == I2F:
                known = True
            elif op == MODI:
                known = last >= 0 and self.power(last, self.c[pc])  # (`flow` asks that no block begins between)
            else:
                size += WORDS[op]
            self.known[pc] = known
            self.next[pc] = pc + size
            last = pc
            pc += size

    def power(self, pc: int, r: int) -> bool:
        """Whether the instruction loads a power of two into r: % by it is a mask."""
        if self.a[pc] != r:
            return False
        w = 0
        if self.op[pc] == LOADI:
            w = ((self.code[pc] >> 16) - 32768) * 2
        elif self.op[pc] == LOADK:
            w = self.kwords[self.code[pc] >> 16]
        return w >= 2 and w & (w - 1) == 0

    def flow(self) -> None:
        """The blocks reachable from the entry, in reverse postorder."""
        n = len(self.code)
        starts = self.starts
        starts[self.entry] = True
        for pc in range(n):
            if self.next[pc] != 0 and self.jump[pc] >= 0:
                starts[self.jump[pc]] = True
                starts[self.next[pc]] = True
        for pc in range(n):
            if starts[pc] and self.op[pc] == MODI:
                self.known[pc] = False
        state = [0] * (n + 1)
        post: list[int] = []
        stack = [self.entry]
        while len(stack) > 0:
            at = stack[-1]
            if state[at] == 2:
                stack.pop()
                continue
            if state[at] == 1:
                state[at] = 2
                post.append(at)
                stack.pop()
                continue
            state[at] = 1
            last = self.last_of(at)
            if not self.known[last]:
                continue
            j = self.jump[last]
            nx = self.next[last]
            falls = self.op[last] != JMP and self.op[last] != LOOP
            if j >= 0 and state[j] == 0:
                stack.append(j)
            if falls and state[nx] == 0:
                stack.append(nx)
        post.reverse()
        self.heads = post
        for i in range(len(post)):
            self.number[post[i]] = i

    def last_of(self, at: int) -> int:
        pc = at
        while self.known[pc] and self.jump[pc] < 0 and not self.starts[self.next[pc]]:
            pc = self.next[pc]
        return pc

    def only_the_loop(self) -> None:
        """Keeps the blocks from which the entry is reached again."""
        n = len(self.heads)
        inside = [False] * n
        inside[0] = True
        changed = True
        found = False
        while changed:
            changed = False
            for i in range(n - 1, -1, -1):
                last = self.last_of(self.heads[i])
                if not self.known[last]:
                    continue
                hit = False
                j = self.jump[last]
                if j >= 0 and inside[self.number[j]]:
                    hit = True
                    found = found or j == self.entry
                if self.op[last] != JMP and self.op[last] != LOOP and inside[self.number[self.next[last]]]:
                    hit = True
                    found = found or self.next[last] == self.entry
                if hit and not inside[i]:
                    inside[i] = True
                    changed = True
        if not found:
            self.u.why = "no way round the loop"
        # a way out comes right behind the last block that goes there, so that what it reads does not live
        # through the rest of the loop (x86.py puts its code at the end)
        after = [-1] * n
        for i in range(n):
            last = self.last_of(self.heads[i])
            if inside[i] and self.known[last]:
                j = self.jump[last]
                if j >= 0:
                    after[self.number[j]] = i
                if self.op[last] != JMP and self.op[last] != LOOP:
                    after[self.number[self.next[last]]] = i
        kept: list[int] = []
        for i in range(n):
            if not inside[i]:
                continue
            kept.append(self.heads[i])
            for j in range(n):
                if not inside[j] and after[j] == i:
                    self.known[self.heads[j]] = False  # (a block that is left at once)
                    kept.append(self.heads[j])
        for at in self.heads:
            self.number[at] = -1
        for i in range(len(kept)):
            self.number[kept[i]] = i
        self.heads = kept

    # -- how the registers are read

    def kinds(self, pc: int, out: list[int]) -> None:
        """What is needed before the instruction, from what is needed after it (in `out`)."""
        op = self.op[pc]
        a = self.a[pc]
        b = self.b[pc]
        c = self.c[pc]
        if op == MOV:
            k = out[a]
            out[a] = DEAD
            out[b] = joined(out[b], k)
        elif op == LOADK or op == LOADI:
            out[a] = DEAD
        elif ADDI <= op <= BXOR:
            out[a] = DEAD
            out[b] = joined(out[b], INT)
            out[c] = joined(out[c], INT)
        elif ADDF <= op <= MULF:
            out[a] = DEAD
            out[b] = joined(out[b], FLOAT)
            out[c] = joined(out[c], FLOAT)
        elif op == NEGF:
            out[a] = DEAD
            out[b] = joined(out[b], FLOAT)
        elif op == I2F:
            out[a] = DEAD
            out[b] = joined(out[b], INT)
        elif JFEQI <= op <= JFGEI:
            out[a] = joined(out[a], INT)
            out[b] = joined(out[b], INT)
        elif JFEQF <= op <= JFGEF:
            out[a] = joined(out[a], FLOAT)
            out[b] = joined(out[b], FLOAT)
        elif op == FORLT or op == FORGT:
            out[a] = joined(out[a], INT)
            out[b] = joined(out[b], INT)
            out[c] = joined(out[c], INT)

    def needs(self) -> None:
        n = self.nregs
        self.need = [DEAD] * (n * (len(self.code) + 1))
        need = self.need
        out = [DEAD] * n
        pcs: list[int] = []
        changed = True
        while changed:
            changed = False
            for i in range(len(self.heads) - 1, -1, -1):
                pcs.clear()
                pc = self.heads[i]
                last = self.last_of(pc)
                while pc != last:
                    pcs.append(pc)
                    pc = self.next[pc]
                if not self.known[last]:
                    ends = self.op[last] == RET or self.op[last] == RET0
                    for r in range(n):
                        out[r] = DEAD if ends else WORD
                    if self.op[last] == RET:
                        out[self.a[last]] = WORD
                else:
                    for r in range(n):
                        out[r] = DEAD
                    j = self.jump[last] * n
                    nx = self.next[last] * n
                    if j >= 0:
                        for r in range(n):
                            out[r] = joined(out[r], need[j + r])
                    if self.op[last] != JMP and self.op[last] != LOOP:
                        for r in range(n):
                            out[r] = joined(out[r], need[nx + r])
                    self.kinds(last, out)
                for r in range(n):
                    if need[last * n + r] != out[r]:
                        need[last * n + r] = out[r]
                        changed = True
                for k in range(len(pcs) - 1, -1, -1):
                    self.kinds(pcs[k], out)
                    at = pcs[k] * n
                    for r in range(n):
                        if need[at + r] != out[r]:
                            need[at + r] = out[r]
                            changed = True

    # -- the translation

    def state(self, pc: int) -> int:
        """Go on at pc: the live registers that the VM's frame does not hold yet."""
        regs: list[int] = []
        vals: list[int] = []
        at = pc * self.nregs
        for r in range(self.nregs):
            v = self.env[r]
            if v >= 0 and v != self.home[r] and self.need[at + r] != DEAD:
                regs.append(r)
                vals.append(v)
        self.u.states.append(State(pc, regs, vals))
        return len(self.u.states) - 1

    def add(self, op: int, ty: int, a: int, b: int, imm: int, state: int) -> int:
        v = self.u.new(op, ty, a, b, imm, state)
        self.cur.insts.append(v)
        return v

    def constant(self, op: int, ty: int, bits: int) -> int:
        """A constant, once for the unit: in the entry."""
        known = self.floats if op == KF else self.ints if ty == I else self.others
        if bits not in known:
            v = self.u.new(op, ty, -1, -1, bits, -1)
            self.u.blocks[0].insts.append(v)
            known[bits] = v
        return known[bits]

    def read(self, r: int, ty: int) -> int:
        v = self.env[r]
        if v < 0:
            self.u.why = "a register that is read has no value"
            return 0
        t = self.u.vals[v].ty
        if (t == F) != (ty == F):
            self.u.why = "a register is read as another type"
        return v

    def edge(self, to: int) -> int:
        """Into the block at pc `to`: its arguments, now or when its parameters are known."""
        n = self.number[to]
        self.waiting[n].append(self.env.copy())
        self.from_block[n].append(len(self.u.blocks) - 1)
        return n + 1

    def block(self, i: int) -> None:
        """Starts block i: a parameter for each register that is live and may differ."""
        u = self.u
        n = self.nregs
        at = self.heads[i]
        b = Block()
        u.blocks.append(b)
        self.cur = b
        envs = self.waiting[i]
        env = [-1] * n
        b.head = self.preds[i] > len(envs)  # (an edge from below)
        for r in range(n):
            k = self.need[at * n + r]
            if k == DEAD:
                continue
            if k == MIXED:
                u.why = "a register is read as an int and as a float"
                return
            v = envs[0][r]
            if b.head:
                same = not self.written[r]
            else:
                same = True
                for e in envs:
                    same = same and e[r] == v
            if v < 0:
                continue
            if not same:
                ty = I if k == INT else F if k == FLOAT else W
                v = u.new(PARAM, ty, -1, -1, r, -1)
                b.params.append(v)
            env[r] = v
        self.env = env

    def fill(self) -> None:
        """The arguments of every edge, now that all blocks have their parameters."""
        u = self.u
        for i in range(len(self.heads)):
            params = u.blocks[i + 1].params
            if len(params) == 0:
                continue
            for k in range(len(self.waiting[i])):
                e = self.waiting[i][k]
                b = u.blocks[self.from_block[i][k]]
                args: list[int] = []
                for p in params:
                    v = e[u.vals[p].imm]
                    if v >= 0 and u.vals[v].ty == F and u.vals[p].ty == W:
                        v = u.new(FBITS, W, v, -1, 0, -1)  # (nobody reads it before it is written to the VM's frame)
                        b.insts.append(v)
                    if v < 0 or (u.vals[v].ty == F) != (u.vals[p].ty == F):
                        u.why = "a register has two types at a join"
                        return
                    args.append(v)
                if b.to0 == i + 1 and len(b.args0) == 0:
                    b.args0 = args
                else:
                    b.args1 = args

    def one(self, pc: int) -> None:
        """One instruction that does not jump."""
        op = self.op[pc]
        a = self.a[pc]
        b = self.b[pc]
        c = self.c[pc]
        env = self.env
        if op == NOP:
            return
        if op == MOV:
            v = env[b]
        elif op == LOADI:
            v = self.constant(KI, I, ((self.code[pc] >> 16) - 32768) * 2)
        elif op == LOADK:
            # (the VM's table has words without types: the reader says what it is)
            w = self.kwords[self.code[pc] >> 16]
            k = self.need[self.next[pc] * self.nregs + a]
            if k == FLOAT:
                v = self.constant(KF, F, w)
            else:
                if k == INT and w & 1 != 0:
                    self.u.why = "a constant that is a big int"
                v = self.constant(KI, I if k == INT else W, w)
        elif op == MODI:
            x = self.read(b, I)
            v = self.add(PY_MASK, I, x, -1, self.u.vals[self.read(c, I)].imm - 2, self.state(pc))
        elif op == ADDI or op == SUBI or op == MULI or BAND <= op <= BXOR:
            x = self.read(b, I)
            y2 = self.read(c, I)
            v = self.add(INT_OPS[op], I, x, y2, 0, self.state(pc))
        elif op == I2F:
            v = self.add(PY_I2F, F, self.read(b, I), -1, 0, self.state(pc))
        elif op == NEGF:
            v = self.add(FNEG, F, self.read(b, F), -1, 0, -1)
        else:
            x = self.read(b, F)
            y2 = self.read(c, F)
            v = self.add(FADD + op - ADDF, F, x, y2, 0, -1)
        env[a] = v

    def translate(self) -> None:
        u = self.u
        n = self.nregs
        for i in range(len(self.heads)):
            self.waiting.append([])
            self.from_block.append([])
            self.preds.append(0)
        self.preds[0] = 1
        for at in self.heads:
            pc = at
            while True:
                if not self.known[pc]:
                    break
                op = self.op[pc]
                if op < JFEQI or op > JFGEF:
                    if op != JMP and op != LOOP and op != NOP:
                        self.written[self.a[pc]] = True
                j = self.jump[pc]
                nx = self.next[pc]
                if j >= 0:
                    self.preds[self.number[j]] += 1
                    if op != JMP and op != LOOP:
                        self.preds[self.number[nx]] += 1
                    break
                if self.starts[nx]:
                    self.preds[self.number[nx]] += 1
                    break
                pc = nx
        # the entry: what the registers hold, each of them as it is read
        self.cur = Block()
        u.blocks.append(self.cur)
        self.env = [-1] * n
        for r in range(n):
            k = self.need[self.entry * n + r]
            if k == DEAD:
                continue
            self.env[r] = self.add(ENTRY, F if k == FLOAT else W, -1, -1, r, -1)
        self.home = self.env.copy()
        self.cur.end = JUMP
        self.cur.to0 = self.edge(self.entry)
        for i in range(len(self.heads)):
            self.block(i)
            if u.why != "":
                return
            pc = self.heads[i]
            cur = self.cur
            while True:
                if not self.known[pc]:
                    cur.end = LEAVE
                    cur.state = self.state(pc)
                    break
                if self.jump[pc] < 0:
                    self.one(pc)
                op = self.op[pc]
                j = self.jump[pc]
                nx = self.next[pc]
                if j < 0:
                    if self.starts[nx]:
                        cur.end = JUMP
                        cur.to0 = self.edge(nx)
                        break
                    pc = nx
                    continue
                if j <= pc:
                    self.add(POLL, NONE, -1, -1, 0, self.state(pc))
                if op == JMP or op == LOOP:
                    cur.end = JUMP
                    cur.to0 = self.edge(j)
                    break
                x = self.read(self.a[pc], F if JFEQF <= op <= JFGEF else I)
                y = self.read(self.b[pc], F if JFEQF <= op <= JFGEF else I)
                if op == FORLT or op == FORGT:
                    x = self.add(PY_ADD, I, x, self.read(self.c[pc], I), 0, self.state(pc))
                    self.env[self.a[pc]] = x
                    cur.end = ICMP
                    cur.cond = LT if op == FORLT else GT
                    cur.to0 = self.edge(j)
                    cur.to1 = self.edge(nx)
                else:
                    if op >= JFEQF:
                        cur.end = FCMP
                        cur.cond = CONDS[op - JFEQF]
                    else:
                        cur.end = ICMP
                        cur.cond = CONDS[op - JFEQI]
                        cur.state = self.state(pc)
                    cur.to0 = self.edge(nx)
                    cur.to1 = self.edge(j)
                cur.a = x
                cur.b = y
                break
            if u.why != "":
                return
        self.fill()

    def run(self) -> Unit:
        self.decode()
        self.flow()
        if self.u.why == "":
            self.needs()  # (of all that is reached, so that what is dead behind the loop is known)
            if self.loop:
                self.only_the_loop()
        if self.u.why == "":
            self.translate()
        return self.u


INT_OPS: dict[int, int] = {ADDI: PY_ADD, SUBI: PY_SUB, MULI: PY_MUL, BAND: PY_AND, BOR: PY_OR, BXOR: PY_XOR}
# the words that follow an instruction (image_format.hpp: words_after)
ONE_MORE = [49, 50, 57, 58, 59, 65, 82, 92, 93, 102, 103, 106, 109, 116, 117, 119, 122, 123, 124, 125, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 144, 145, 146, 147, 150, 151, 152]
TWO_MORE = [143]


def words() -> list[int]:
    out = [0] * 256
    for op in ONE_MORE:
        out[op] = 1
    for op in TWO_MORE:
        out[op] = 2
    return out


WORDS = words()
