# SPDX-License-Identifier: MIT
"""Basic blocks, each compiled when it is first reached, for the types and the registers it is
reached with (lazy basic block versioning: Chevalier-Boisvert and Feeley, 2015; Ruby's YJIT).

There is no loop and no SSA here: one walk forward over the bytecode of a block. What is known at
an instruction is the context: by VM register, where its value is (its home in the VM's frame, a
machine register, a number), whether the home is behind, and whether it is known to be a small int
or a float. A branch ends in two edges, code that asks for the block behind it; the answer is
patched into the branch. A block at the same pc with another context is another version, up to a
limit; past that a context is made to fit a version that is there.

An instruction that is not known here is the baseline's: the block writes all home and jumps into the
baseline's code, which comes back at the next pc that has a way in (jit.inc)."""

from __future__ import annotations

from step0.code import EQ, F, FADD, FSUB, GT, I, LE, LT, NE, W, Unit
from step0.front import (
    ADDF, ADDI, BAND, BXOR, CONDS, FORGT, FORLT, I2F, JFEQF, JFEQI, JFGEF, JFGEI, JMP, LOADI, LOADK, LOOP, MODI, MOV,
    MULF, MULI, NEGF, NOP, RET, RET0, SUBI, WORDS,
)  # fmt: skip
from step0.x86 import (
    AT_INTERRUPT, AT_STEP, CC_A, CC_AE, CC_E, CC_GE, CC_NE, CC_O, CC_P, FLOATS, HOME, ICC, INTS, RAX, RCX, RDI, TURNED,
    X86, fits,
)  # fmt: skip

GPRS = [2, 8, 9, 10, 11]  # all that a stencil's caller does not want back, but rsi, the frame's record
XMMS = [18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31]
AT_HOME = -1
NUMBER = -2

# relocations, beside x86.py's
TO_EDGE = 4  # the VM's function that asks for an edge
LIST_OF_ANYS = 6  # the type of a list of Anys
TO_LEFT = 5  # ... that counts a guard that failed
TO_BASELINE = 16  # and up: the baseline's code of a pc

LOADB = 5
JT = 54
JF = 55
LGET = 66
LGETI = 69
LGETF = 70
LGETB = 71
LGETR = 72
LSETF = 74
LSETB = 75
LLEN = 81
BOX = 141
UNBOX = 143
DYN = 144
DYNTO = 145
DYN2 = 151
EQI = 31
GEI = 36
EQF = 37
GEF = 42
FDIVI = 11
LEN = 28
T_INT = 0
T_FLOAT = 1

# more types: of an Any (vm.cpp, anyw)
H = 4  # an int of 48 bits, held as 65536 times it, so that the overflow flag is the test
G = 5  # a float, held as it is
NO_INT = 6  # a word that was found to be no such int
NO_FLOAT = 7
NEITHER = 8

# dynamic operations (dynamic.hpp's Op); an augmented one is the plain one and 50
ADD = 0
SUB = 1
MUL = 2
TRUEDIV = 4
FLOORDIV = 5
MOD = 6
AND_ = 10
XOR_ = 12
EQ_ = 13
GE_ = 18
GETITEM = 38
FLOAT_OFFSET = 1 << 49

GETS = [LGET, LGETI, LGETF, LGETB, LGETR]

ARENA_HOT = 8192
ARENA = 32768


class Context:
    def __init__(self, loc: list[int], late: list[bool], ty: list[int], bits: list[int]) -> None:
        self.loc = loc
        self.late = late  # the home does not have it yet
        self.ty = ty
        self.bits = bits  # a number's

    def copy(self) -> Context:
        return Context(self.loc.copy(), self.late.copy(), self.ty.copy(), self.bits.copy())


class Version:
    def __init__(self, pc: int, at: int, c: Context) -> None:
        self.pc = pc
        self.at = at
        self.c = c


class Edge:
    def __init__(self, pc: int, c: Context, stub: int) -> None:
        self.pc = pc
        self.c = c
        self.stub = stub  # its code that asks
        self.jumps: list[int] = []  # where the places are of the jumps that lead to it
        self.done = False
        self.begins = 0  # the code its jumps go to now


class Blocks(X86):
    def __init__(self, unit: int, code: list[int], consts: list[int], nregs: int, entry_t: list[int], entry_f: list[int], points: list[int], limit: int, fail: int, lose: bool, handlers: bool, types: list[int]) -> None:
        super().__init__(Unit(), 100, fail, 1, lose)
        self.unit = unit
        self.code = code
        self.consts = consts
        self.nregs = nregs
        self.entry_t = entry_t
        self.entry_f = entry_f
        self.points = points
        self.limit = limit
        self.types = types  # by the image's index: the tag
        self.handlers = handlers  # (one may read any register, after any instruction)
        n = len(code)
        self.live = [0] * (n + 1)  # by pc, a bit a register: read before it is written
        self.ints = [0] * (n + 1)  # ... as an int
        self.floats = [0] * (n + 1)
        self.versions: dict[int, list[Version]] = {}
        self.edges: list[Edge] = []
        self.pool: dict[int, int] = {}  # float constants, by their bits: where they are
        self.owner = [-1] * 32
        self.c = Context([], [], [], [])
        self.top = 0  # the end of the hot code
        self.cold_top = ARENA_HOT
        self.base = 0  # where `out` goes
        self.cold: list[int] = []
        self.guards_met = 0
        self.stubs: list[int] = []  # of this answer: (jump's place, kind, pc) and its context
        self.stub_c: list[Context] = []
        self.undos: list[list[int]] = []
        self.values: list[int] = []  # what the VM's registers hold at this request
        self.fresh = 0  # ... and which of them do still
        self.big = 0  # registers whose value is a big int now
        self.flags_of = -1  # the register whose zeroness the flags tell, while no code came since
        self.flags_at = -1
        # the last branch, while it is the end of the hot code: its jcc's and its jmp's places, and their edges
        self.tail_jcc = -1
        self.tail_cc = -1
        self.tail_jmp = -1
        self.tail_yes = -1
        self.tail_no = -1
        self.patches: list[int] = []  # (place, value of 32 bits)
        self.bytes_at: list[int] = []  # (place, byte)
        self.blocks = 0
        self.at = 0  # the instruction at hand
        self.answer_of = -1  # the register that a comparison writes, whose answer the branch at hand tells
        self.answer_yes = 0
        self.liveness()

    # -- the function

    def known(self, pc: int) -> bool:
        op = self.code[pc] & 0xFF
        if op <= LOADB or ADDI <= op <= MULI or BAND <= op <= BXOR or ADDF <= op <= MULF:
            return True
        if op in GETS or op == LSETF or op == LSETB or op == LLEN or op == JT or op == JF:
            return True
        if op == FDIVI:
            return True
        if EQI <= op <= GEF:
            return self.fused(pc)
        if op == DYN and self.code[pc] >> 24 == 1:
            return self.code[pc + 1] & 0xFF == LEN
        if op == DYN2 or (op == DYN and self.code[pc] >> 24 == 2):
            return self.dynamic(pc) >= 0
        if op == BOX or op == DYNTO or op == UNBOX:
            return self.code[pc] >> 24 == 0 and self.types[self.code[pc + 1]] <= T_FLOAT
        return op == NEGF or op == I2F or op == JMP or op == LOOP or JFEQI <= op <= FORGT or op == MODI

    def dynamic(self, pc: int) -> int:
        """Which operation of two Anys it is; -1: one that is the baseline's."""
        op = self.code[pc + 1] & 0xFF
        if op >= 50:
            op -= 50
        if op <= MUL or TRUEDIV <= op <= MOD or AND_ <= op <= XOR_ or op == GETITEM:
            return op
        if EQ_ <= op <= GE_:  # (with the branch behind it, which alone reads the answer)
            return op if self.fused(pc) else -1
        return -1

    def fused(self, pc: int) -> bool:
        """The branch behind the comparison at pc asks for its answer."""
        nx = self.next_of(pc)
        if nx >= len(self.code):
            return False
        then = self.code[nx]
        return (then & 0xFF == JT or then & 0xFF == JF) and then >> 8 & 0xFF == self.code[pc] >> 8 & 0xFF

    def next_of(self, pc: int) -> int:
        op = self.code[pc] & 0xFF
        return pc + (2 if JFEQI <= op <= FORGT else 1 + WORDS[op])

    def jump_of(self, pc: int) -> int:
        op = self.code[pc] & 0xFF
        if JFEQI <= op <= FORGT:
            w = self.code[pc + 1]
            return pc + 2 + (w - (1 << 32) if w >= 1 << 31 else w)
        return pc + 1 + (self.code[pc] >> 16) - 32768

    def liveness(self) -> None:
        pcs: list[int] = []
        pc = 0
        while pc < len(self.code):
            pcs.append(pc)
            pc = self.next_of(pc)
        every = (1 << self.nregs) - 1
        changed = True
        while changed:
            changed = False
            for k in range(len(pcs) - 1, -1, -1):
                pc = pcs[k]
                ins = self.code[pc]
                op = ins & 0xFF
                a = 1 << (ins >> 8 & 0xFF)
                nx = self.next_of(pc)
                if op == RET:
                    live, ints, floats = a, 0, 0
                elif op == RET0:
                    live, ints, floats = 0, 0, 0
                elif not self.known(pc):
                    live, ints, floats = every, 0, 0
                else:
                    live = self.live[nx]
                    ints = self.ints[nx]
                    floats = self.floats[nx]
                    b = 1 << (ins >> 16 & 0xFF)
                    c = 1 << (ins >> 24)
                    if op == JMP or op == LOOP:
                        j = self.jump_of(pc)
                        live, ints, floats = self.live[j], self.ints[j], self.floats[j]
                    elif JFEQI <= op <= FORGT:
                        j = self.jump_of(pc)
                        live |= self.live[j] | a | b
                        ints |= self.ints[j]
                        floats |= self.floats[j]
                        if op >= FORLT:
                            live |= c
                            ints |= a | b | c
                        elif op >= JFEQF:
                            floats |= a | b
                        else:
                            ints |= a | b
                    elif op == JT or op == JF:
                        j = self.jump_of(pc)
                        live |= self.live[j] | a
                        ints |= self.ints[j]
                        floats |= self.floats[j]
                    elif op == DYN2 or op == DYN:
                        live = live & ~a | b | (c if op == DYN2 else b << 1 if ins >> 24 == 2 else 0)
                        ints &= ~a
                        floats &= ~a
                    elif op == BOX or op == UNBOX or op == DYNTO:
                        live = live & ~a | b
                        ints &= ~a
                        floats &= ~a
                        if op == BOX and self.types[self.code[pc + 1]] == T_INT:
                            ints |= b
                        elif op == BOX:
                            floats |= b
                    elif op == LSETF or op == LSETB:
                        live |= a | b | c
                        ints |= b
                        floats |= c if op == LSETF else 0
                    elif op != NOP:
                        was_int = ints & a != 0
                        was_float = floats & a != 0
                        was_live = live & a != 0
                        live &= ~a
                        ints &= ~a
                        floats &= ~a
                        if op == MOV:
                            live |= b if was_live else 0
                            ints |= b if was_int else 0
                            floats |= b if was_float else 0
                        elif EQF <= op <= GEF:
                            live |= b | c
                            floats |= b | c
                        elif ADDI <= op <= BXOR or EQI <= op <= GEI:
                            live |= b | c
                            ints |= b | c
                        elif ADDF <= op <= MULF:
                            live |= b | c
                            floats |= b | c
                        elif op == NEGF:
                            live |= b
                            floats |= b
                        elif op == I2F:
                            live |= b
                            ints |= b
                        elif op == LLEN:
                            live |= b
                        elif op >= LGET:
                            live |= b | c
                            ints |= c
                if self.handlers:
                    live = every
                if not self.known(pc):  # (what the baseline's code expects in its registers: they may stand for a live one too)
                    if self.entry_t[pc] >= 0:
                        live |= 1 << self.entry_t[pc]
                    if self.entry_f[pc] >= 0:
                        live |= 1 << self.entry_f[pc]
                if live != self.live[pc] or ints != self.ints[pc] or floats != self.floats[pc]:
                    self.live[pc] = live
                    self.ints[pc] = ints
                    self.floats[pc] = floats
                    changed = True

    # -- places

    def here(self) -> int:
        return self.base + len(self.out)

    def is_live(self, pc: int, r: int) -> bool:
        return self.live[pc] >> r & 1 != 0

    def drop(self, r: int) -> None:
        """VM register r's value is not needed, or is another from here on."""
        at = self.c.loc[r]
        if at >= 0:
            self.owner[at] = -1
        self.c.loc[r] = AT_HOME
        self.c.late[r] = False
        self.c.ty[r] = W

    def drop_dead(self, pc: int, r: int) -> None:
        if not self.is_live(pc, r):
            self.drop(r)

    def store(self, r: int) -> None:
        """r's value to its home, if that is behind."""
        c = self.c
        if c.late[r]:
            self.write_home(r, c.loc[r], c.bits[r], c.ty[r])
            c.late[r] = False

    def boxed(self, at: int, ty: int) -> None:
        """rax: the Any of the int or the float in machine register `at` (rcx is used too)."""
        if ty == H:
            self.move(RAX, at, False)
            self.rr(0, 1, 0xC1, 5, RAX)
            self.out.append(16)
            self.movi(RCX, -(1 << 48))
            self.rr(0, 1, 0x09, RCX, RAX)
            return
        x = at - 16
        self.rr(0x66, 1, 0x17E, x, RAX)
        self.rr(0x66, 0, 0x12E, x, x)
        self.out += [0x7B, 10]  # (every NaN is the one)
        self.movi(RAX, 0x7FF8 << 48)
        self.movi(RCX, FLOAT_OFFSET)
        self.rr(0, 1, 0x01, RCX, RAX)

    def write_home(self, r: int, at: int, bits: int, ty: int) -> None:
        if at >= 0 and (ty == H or ty == G):
            self.boxed(at, ty)
            self.mem(0, 1, 0x89, RAX, RDI, r * 8)
        elif at == NUMBER:
            if fits(bits):
                self.mem(0, 1, 0xC7, 0, RDI, r * 8)
                self.d32(bits)
            else:
                self.movi(RAX, bits)
                self.mem(0, 1, 0x89, RAX, RDI, r * 8)
        elif at >= 16:
            self.mem(0xF2, 0, 0x111, at - 16, RDI, r * 8)
        else:
            self.mem(0, 1, 0x89, at, RDI, r * 8)

    def machine(self, xmm: bool, keep1: int, keep2: int) -> int:
        """A free machine register: one of a value that is not wanted soon is written home if none is."""
        pool = XMMS if xmm else GPRS
        for m in pool:
            if self.owner[m] < 0:
                return m
        best = -1
        far = -1
        for m in pool:
            r = self.owner[m]
            if r == keep1 or r == keep2:
                continue
            d = self.how_far(r)
            if d > far or (d == far and self.c.late[self.owner[best]] and not self.c.late[r]):
                best = m
                far = d
        r = self.owner[best]
        saves = self.c.late[r] and (self.c.ty[r] == H or self.c.ty[r] == G)
        if saves:  # (its box takes rax and rcx, which may be in use: below the stack's end, as a leaf may)
            self.out += [0x48, 0x89, 0x44, 0x24, 0xF8, 0x48, 0x89, 0x4C, 0x24, 0xF0]
        self.store(r)
        if saves:
            self.out += [0x48, 0x8B, 0x44, 0x24, 0xF8, 0x48, 0x8B, 0x4C, 0x24, 0xF0]
        self.c.loc[r] = AT_HOME
        self.owner[best] = -1
        return best

    def how_far(self, r: int) -> int:
        """To the next instruction that names r, in the bytecode as it lies."""
        pc = self.at
        for n in range(24):
            if pc >= len(self.code):
                return n
            ins = self.code[pc]
            if ins >> 8 & 0xFF == r or ins >> 16 & 0xFF == r or ins >> 24 == r:
                return n
            pc = self.next_of(pc)
        return 24

    def hold(self, r: int, m: int) -> None:
        self.owner[m] = r
        self.c.loc[r] = m

    def put_in(self, r: int, xmm: bool, other: int) -> int:
        """r's value in a machine register of the kind."""
        at = self.c.loc[r]
        if at >= 0 and (at >= 16) == xmm:
            return at
        if at >= 0:  # (bits that are read as the other kind)
            self.store(r)
            self.owner[at] = -1
            self.c.loc[r] = AT_HOME
            at = AT_HOME
        m = self.machine(xmm, r, other)
        if at == NUMBER:
            if xmm:
                self.from_pool(0xF2, 0x110, m - 16, self.c.bits[r])
            else:
                self.movi(m, self.c.bits[r])
        else:
            self.load_home(m, r, self.c.ty[r])
        self.hold(r, m)
        return m

    def load_home(self, m: int, r: int, ty: int) -> None:
        if ty == G:
            self.mem(0, 1, 0x8B, RAX, RDI, r * 8)
            self.unbox_float(m)
        elif m >= 16:
            self.mem(0xF2, 0, 0x110, m - 16, RDI, r * 8)
        else:
            self.mem(0, 1, 0x8B, m, RDI, r * 8)
            if ty == H:
                self.shift(4, m, 16)

    def shift(self, ext: int, m: int, k: int) -> None:
        """shl (4), shr (5) or sar (7) m, k"""
        self.rr(0, 1, 0xC1, ext, m)
        self.out.append(k)

    def unbox_float(self, m: int) -> None:
        """The float whose Any is in rax, into m."""
        self.movi(RCX, FLOAT_OFFSET)
        self.rr(0, 1, 0x29, RCX, RAX)
        self.rr(0x66, 1, 0x16E, m - 16, RAX)

    def number(self, r: int) -> bool:
        return self.c.loc[r] == NUMBER

    def from_pool(self, prefix: int, op: int, reg: int, bits: int) -> None:
        """An xmm's instruction with a constant's place, in the cold part."""
        if bits not in self.pool:
            while (self.cold_top + len(self.cold)) % 8 != 0:
                self.cold.append(0xCC)
            self.pool[bits] = self.cold_top + len(self.cold)
            for k in range(8):
                self.cold.append(bits >> 8 * k & 0xFF)
        out = self.out
        out.append(prefix)
        if reg > 7:
            out.append(0x44)
        out.append(0x0F)
        out.append(op & 0xFF)
        out.append((reg & 7) << 3 | 5)
        self.d32(self.pool[bits] - self.here() - 4)

    # -- ways out: the jump's place, what is behind it, the context

    def leave_by(self, cc: int, kind: int, pc: int, undo: list[int]) -> None:
        """kind 0: at pc, by the interpreter; 1: the same, a guard's; undo: bytes that change a register back."""
        if cc < 0:
            self.out.append(0xE9)
        else:
            self.out.append(0x0F)
            self.out.append(0x80 | cc)
        self.stubs.append(self.here())
        self.stubs.append(kind)
        self.stubs.append(pc)
        self.d32(0)
        self.stub_c.append(self.c.copy())
        self.undos.append(undo)

    def cold_stubs(self) -> None:
        """The cold code of this answer: each way out writes home what is behind, and goes."""
        hot = self.out
        hot_base = self.base
        relocs = self.relocs
        self.out = self.cold
        self.base = self.cold_top
        for k in range(len(self.stub_c)):
            place = self.stubs[3 * k]
            kind = self.stubs[3 * k + 1]
            pc = self.stubs[3 * k + 2]
            self.patches.append(place)
            self.patches.append(self.here() - place - 4)
            if kind >= 2:
                self.edges[kind - 2].begins = self.here()
            self.out += self.undos[k]
            c = self.stub_c[k]
            lost = False
            for r in range(self.nregs):
                if c.late[r] and self.is_live(pc, r):
                    if self.lose and not lost:
                        lost = True
                        continue
                    self.write_home(r, c.loc[r], c.bits[r], c.ty[r])
            if kind >= 2:
                e = self.edges[kind - 2]
                e.stub = self.here()
                self.movi(2, self.unit << 16 | kind - 2)
                self.go(TO_EDGE)
            elif kind == 1:
                self.movi(2, self.unit << 16 | pc)
                self.go(TO_LEFT)
            else:
                self.movi(RAX, pc)
                self.out.append(0xC3)
        self.cold = self.out
        self.out = hot
        self.base = hot_base
        self.relocs = relocs

    def go(self, what: int) -> None:
        self.out.append(0xE9)
        self.relocs.append(self.here())
        self.relocs.append(what)
        self.relocs.append(0)
        self.d32(0)

    def rip(self, name: int, after: int) -> None:
        self.relocs.append(self.here())
        self.relocs.append(name)
        self.relocs.append(after)
        self.d32(0)

    def meet_guard(self, pc: int) -> None:
        """A test: this guard fails."""
        n = self.guards_met
        self.guards_met += 1
        if self.fail == n or self.fail == -2:
            self.leave_by(-1, 1, pc, [])

    def to_baseline(self, pc: int) -> None:
        """All home, and on in the baseline's code of pc, whose stencil may want two values in registers."""
        for r in range(self.nregs):
            if self.is_live(pc, r):
                self.store(r)
        t = self.entry_t[pc]
        f = self.entry_f[pc]
        lacks = (t >= 0 and not self.is_live(pc, t)) or (f >= 0 and not self.is_live(pc, f))
        if self.points[pc] != 0 or t == -2 or lacks:  # (its code would come right back; or it has none)
            self.movi(RAX, pc)
            self.out.append(0xC3)
            return
        if t >= 0:
            self.mem(0, 1, 0x8B, 2, RDI, t * 8)
        if f >= 0:
            self.mem(0xF2, 0, 0x110, 0, RDI, f * 8)
        self.go(TO_BASELINE + pc)

    # -- versions

    def at_pc(self, pc: int) -> Context:
        """The context now, as far as pc reads it."""
        c = self.c.copy()
        for r in range(self.nregs):
            if not self.is_live(pc, r):
                c.loc[r] = AT_HOME
                c.late[r] = False
                c.ty[r] = W
        return c

    def same_types(self, x: Context, y: Context) -> bool:
        for r in range(self.nregs):
            if x.ty[r] != y.ty[r]:
                return False
        return True

    def find(self, pc: int) -> Version | None:
        """A version to go to with the context now; none: one is to be made."""
        c = self.at_pc(pc)
        if pc not in self.versions:
            return None
        there = self.versions[pc]
        for v in there:
            if self.same_types(v.c, c):
                return v
        if len(there) < self.limit:
            return None
        best = -1
        most = -1
        for k, v in enumerate(there):
            n = 0
            for r in range(self.nregs):
                if v.c.ty[r] == c.ty[r]:
                    n += 1
                elif v.c.ty[r] != W or c.ty[r] >= NO_INT:  # (a test that failed is not forgotten, or it would be made for ever)
                    n = -1000
            if n > most:
                most = n
                best = k
        return there[best] if most >= 0 else None

    def general(self, pc: int) -> None:
        """Past the limit: everything home, and nothing known."""
        for r in range(self.nregs):
            if self.is_live(pc, r):
                self.store(r)
            failed = self.c.ty[r] >= NO_INT
            self.drop(r)
            if failed:
                self.c.ty[r] = NEITHER

    def edge(self, n: int, second: bool) -> None:  # (`pass_on` moves what `fit` has listed)
        pass

    def in_xmm(self, moved: int) -> bool:
        return moved == 1

    def fit(self, v: Version) -> None:
        """Makes the context now that of v."""
        c = self.c
        t = v.c
        self.source.clear()
        self.target.clear()
        self.moved.clear()
        numbers: list[int] = []
        for r in range(self.nregs):
            if not self.is_live(v.pc, r):
                continue
            want = t.loc[r]
            at = c.loc[r]
            crosses = want >= 0 and at >= 0 and (want >= 16) != (at >= 16)
            crosses = crosses or (c.ty[r] != t.ty[r] and (c.ty[r] == H or c.ty[r] == G))
            if c.late[r] and (want < 0 or not t.late[r] or crosses):
                self.write_home(r, at, c.bits[r], c.ty[r])
            if crosses:
                at = AT_HOME
            if want < 0 or want == at:
                continue
            if at == NUMBER or (at == AT_HOME and (t.ty[r] == H or t.ty[r] == G)):
                numbers.append(r)
                continue
            self.source.append(HOME + r if at < 0 else at & 15)
            self.target.append(want & 15)
            self.moved.append(0 if want < 16 else 1)
        if len(self.source) > 0:
            self.pass_on(0, False)
        for r in numbers:
            want = t.loc[r]
            if c.loc[r] != NUMBER:
                self.load_home(want, r, t.ty[r])
            elif want >= 16:
                self.from_pool(0xF2, 0x110, want - 16, c.bits[r])
            else:
                self.movi(want, c.bits[r])

    def go_to(self, pc: int) -> bool:
        """On at pc, in code that is there (True) or that follows."""
        v = self.find(pc)
        if v is not None:
            self.fit(v)
            self.out.append(0xE9)
            self.d32(v.at - self.here() - 4)
            return True
        if pc in self.versions and len(self.versions[pc]) >= self.limit:
            self.general(pc)
        for r in range(self.nregs):
            self.drop_dead(pc, r)
        for r in range(self.nregs):  # (a number is a constant of this block alone)
            if self.c.loc[r] == NUMBER:
                self.store(r)
                ty = self.c.ty[r]
                self.drop(r)
                self.c.ty[r] = ty
        self.flags_of = -1  # (others come here too)
        self.versions.setdefault(pc, []).append(Version(pc, self.here(), self.c.copy()))
        self.blocks += 1
        return False

    # -- a block, and on through what surely follows

    def small(self, r: int, pc: int, other: int) -> int:
        """The int r in a machine register, tested where it is not known to be small."""
        m = self.put_in(r, False, other)
        if self.c.ty[r] != I:
            self.meet_guard(pc)
            if m > 3:
                self.out.append(0x41 if m > 7 else 0x40)
            self.out += [0xF6, 0xC0 | m & 7, 1]
            self.leave_by(CC_NE, 1, pc, [])
            self.c.ty[r] = I
        return m

    def is_big(self, r: int) -> bool:
        return self.big >> r & 1 != 0 and self.c.loc[r] == AT_HOME and self.c.ty[r] == W

    def set_to(self, a: int, m: int, ty: int) -> None:
        """VM register a gets the value in machine register m."""
        self.fresh &= ~(1 << a)
        if self.c.loc[a] >= 0 and self.c.loc[a] != m:
            self.owner[self.c.loc[a]] = -1
        self.hold(a, m)
        self.c.late[a] = True
        self.c.ty[a] = ty

    def give_number(self, a: int, bits: int, ty: int) -> None:
        self.drop(a)
        self.fresh &= ~(1 << a)
        self.c.loc[a] = NUMBER
        self.c.late[a] = True
        self.c.ty[a] = ty
        self.c.bits[a] = bits

    def over(self, a: int, b: int, nx: int, m: int, xmm: bool, other: int) -> int:
        """Where the result of an operation on b, which is in m, goes: into m if b is read no more."""
        if a == b or not self.is_live(nx, b):
            return m
        d = self.machine(xmm, b, other)
        self.move(d & 15, m & 15, xmm)
        return d

    def let_go(self, r: int, a: int, nx: int, m: int) -> None:
        """An operand that is read no more, whose register the result may have taken."""
        if r != a and self.c.loc[r] >= 0 and not self.is_live(nx, r):
            if self.c.loc[r] != m:
                self.owner[self.c.loc[r]] = -1
            self.c.loc[r] = AT_HOME
            self.c.late[r] = False
            self.c.ty[r] = W

    def int_op(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> None:
        if self.number(b) and op != SUBI:
            b, c = c, b
        if self.number(b):
            self.put_in(b, False, c)
        mb = self.small(b, pc, c)
        if self.number(c):
            k = self.c.bits[c]
            mc = -1
        else:
            k = 0
            mc = self.small(c, pc, b)
        if op == MODI:
            op = BAND
            k -= 2
        if op == MULI:
            self.meet_guard(pc)
            if mc < 0 and fits(k >> 1):
                self.rr(0, 1, 0x69, RAX, mb)
                self.d32(k >> 1)
            else:
                self.move(RAX, mb, False)
                self.rr(0, 1, 0xD1, 7, RAX)
                if mc < 0:
                    self.movi(RCX, k)
                self.rr(0, 1, 0x1AF, RAX, RCX if mc < 0 else mc)
            self.leave_by(CC_O, 1, pc, [])
            d = mb if a == b or not self.is_live(nx, b) else self.machine(False, b, c)
            self.move(d, RAX, False)
        else:
            guarded = op == ADDI or op == SUBI
            if guarded:
                self.meet_guard(pc)
            before = self.c.copy()
            d = self.over(a, b, nx, mb, False, c)
            wide = mc < 0 and not fits(k) and not (op == BAND and 0 <= k < 1 << 32)
            if wide:
                self.movi(RCX, k)
                mc = RCX
            index = op - ADDI if guarded else op - BAND + 3
            if mc >= 0:
                self.rr(0, 1, INTS[index], mc, d)
            else:
                self.imm(IMMS[index], d, k)
            if guarded:
                undo: list[int] = []
                if d == mb:  # (the exit changes it back)
                    keep = self.out
                    self.out = undo
                    if mc >= 0 and b == c:  # (it was doubled)
                        self.rr(0, 1, 0xD1, 3, d)
                    elif mc >= 0:
                        self.rr(0, 1, 0x29 if op == ADDI else 0x01, mc, d)
                    else:
                        self.imm(5 if op == ADDI else 0, d, k)
                    undo = self.out
                    self.out = keep
                else:
                    before = self.c.copy()
                now = self.c
                self.c = before
                self.leave_by(CC_O, 1, pc, undo)
                self.c = now
        self.let_go(b, a, nx, d)
        self.let_go(c, a, nx, d)
        self.set_to(a, d, I)
        if op == BAND:
            self.flags_of = a
            self.flags_at = len(self.out)

    def float_reg(self, r: int, other: int) -> int:
        m = self.put_in(r, True, other)
        self.c.ty[r] = F
        return m

    def with_float(self, prefix: int, op: int, reg: int, r: int) -> None:
        """An instruction whose second operand is r's value, wherever it is."""
        at = self.c.loc[r]
        if at == NUMBER:
            self.from_pool(prefix, op, reg, self.c.bits[r])
        elif at >= 16:
            self.rr(prefix, 0, op, reg, at - 16)
        else:
            self.rr(prefix, 0, op, reg, self.float_reg(r, -1) - 16)

    def float_op(self, op: int, a: int, b: int, c: int, nx: int) -> None:
        f = FADD + op - ADDF
        if self.number(b) and f != FSUB:
            b, c = c, b
        mb = self.float_reg(b, c)
        if not self.number(c):
            self.float_reg(c, b)
        d = self.over(a, b, nx, mb, True, c)
        self.with_float(0xF2, FLOATS[f - FADD], d - 16, c)
        self.let_go(b, a, nx, d)
        self.let_go(c, a, nx, d)
        self.set_to(a, d, F)

    def one(self, pc: int, nx: int) -> bool:
        """An instruction that does not jump; False: it is the baseline's."""
        ins = self.code[pc]
        op = ins & 0xFF
        a = ins >> 8 & 0xFF
        b = ins >> 16 & 0xFF
        c = ins >> 24
        if op == NOP:
            return True
        if not self.is_live(nx, a) and MOV <= op <= LOADB:
            self.drop(a)
            return True
        if op == LOADI:
            self.give_number(a, ((ins >> 16) - 32768) * 2, I)
        elif op == LOADK:
            w = self.consts[ins >> 16]
            if self.floats[nx] >> a & 1 != 0:
                self.give_number(a, w, F)
            elif self.ints[nx] >> a & 1 != 0 and w & 1 == 0:
                self.give_number(a, w, I)
            else:
                self.give_number(a, w, W)
        elif op == MOV:
            if a == b:
                return True
            if self.number(b):
                self.give_number(a, self.c.bits[b], self.c.ty[b])
                return True
            xmm = self.c.ty[b] == F or self.c.ty[b] == G or self.floats[nx] >> a & 1 != 0
            if self.c.loc[b] >= 0:
                xmm = self.c.loc[b] >= 16
            m = self.put_in(b, xmm, -1)
            ty = self.c.ty[b]
            if self.is_live(nx, b):
                d = self.machine(xmm, b, -1)
                self.move(d & 15, m & 15, xmm)
            else:
                d = m
                self.let_go(b, a, nx, m)
            seen = self.fresh >> b & 1 != 0
            self.set_to(a, d, ty)
            if seen:
                self.values[a] = self.values[b]
                self.fresh |= 1 << a
        elif ADDI <= op <= MULI or op == MODI or BAND <= op <= BXOR:
            if self.is_big(b) or self.is_big(c):
                return False
            if op == MODI and not (self.number(c) and self.c.ty[c] == I and self.c.bits[c] >= 2 and self.c.bits[c] & self.c.bits[c] - 1 == 0):
                return False
            if (self.number(b) and self.c.ty[b] != I) or (self.number(c) and self.c.ty[c] != I) or (op == MODI and self.number(b)):
                return False
            if self.number(b) and self.number(c):
                self.put_in(b, False, c)
            self.int_op(op, pc, a, b, c, nx)
        elif ADDF <= op <= MULF:
            self.float_op(op, a, b, c, nx)
        elif op == I2F:
            if self.is_big(b) or (self.number(b) and self.c.ty[b] != I):
                return False
            m = self.small(b, pc, -1)
            self.move(RAX, m, False)
            self.rr(0, 1, 0xD1, 7, RAX)
            self.let_go(b, a, nx, -1)
            d = self.machine(True, b, -1)
            self.rr(0, 0, 0x157, d - 16, d - 16)
            self.rr(0xF2, 1, 0x12A, d - 16, RAX)
            self.set_to(a, d, F)
        elif op == LOADB:
            self.give_number(a, b * 2, W)
        elif op == LOADB - 1:  # (None)
            self.give_number(a, 0, W)
        elif op == LLEN:
            m = self.put_in(b, False, -1)
            self.field(0, 1, 0x8B, RAX, m, 16)
            self.let_go(b, a, nx, -1)
            d = self.machine(False, b, -1)
            self.rr(0, 1, 0x01, RAX, RAX)
            self.move(d, RAX, False)
            self.set_to(a, d, I)
        elif op == FDIVI:
            if self.is_big(b) or not (self.number(c) and self.c.ty[c] == I and self.c.bits[c] >= 2 and self.c.bits[c] & self.c.bits[c] - 1 == 0) or self.number(b):
                return False
            self.move(RAX, self.small(b, pc, c), False)
            n = 0
            while 2 << n < self.c.bits[c]:
                n += 1
            self.shift(7, RAX, n + 1)
            self.rr(0, 1, 0x01, RAX, RAX)
            self.let_go(b, a, nx, -1)
            self.let_go(c, a, nx, -1)
            d = self.c.loc[a] if 0 <= self.c.loc[a] < 16 else self.machine(False, -1, -1)
            self.move(d, RAX, False)
            self.set_to(a, d, I)
        elif op == BOX:
            return self.box(pc, a, b, nx)
        elif op == UNBOX or op == DYNTO:
            return self.unbox(op, pc, a, b, nx)
        elif op in GETS:
            return self.item(op, pc, a, b, c, nx)
        elif op == LSETF or op == LSETB:
            return self.set_item(op, pc, a, b, c, nx)
        else:  # NEGF
            m = self.float_reg(b, -1)
            d = self.over(a, b, nx, m, True, -1)
            self.movi(RAX, -(1 << 63))
            self.rr(0x66, 1, 0x16E, 1, RAX)
            self.rr(0, 0, 0x157, d - 16, 1)
            self.let_go(b, a, nx, d)
            self.set_to(a, d, F)
        return True

    def field(self, prefix: int, wide: int, op: int, reg: int, base: int, disp: int) -> None:
        """An instruction with [base + disp], a small disp and any base but rsp and r12."""
        if prefix != 0:
            self.out.append(prefix)
        rex = wide << 3 | reg >> 3 << 2 | base >> 3
        if rex != 0:
            self.out.append(0x40 | rex)
        if op > 0xFF:
            self.out.append(0x0F)
        self.out += [op & 0xFF, 0x40 | (reg & 7) << 3 | base & 7, disp]

    def element(self, prefix: int, wide: int, op: int, reg: int, index: int, scale: int) -> None:
        """The same with [rcx + index << scale]."""
        if prefix != 0:
            self.out.append(prefix)
        rex = wide << 3 | reg >> 3 << 2 | index >> 3 << 1
        if rex != 0 or (op == 0x88 and reg > 3):
            self.out.append(0x40 | rex)
        if op > 0xFF:
            self.out.append(0x0F)
        self.out += [op & 0xFF, 4 | (reg & 7) << 3, scale << 6 | (index & 7) << 3 | RCX]

    def spot(self, xs: int, i: int, pc: int) -> int:
        """rcx: the elements of the list xs, and the machine register with the index's word, in range;
        -1: this is the baseline's."""
        if self.is_big(i) or self.number(xs) or (self.number(i) and self.c.ty[i] != I):
            return -1
        m = self.put_in(xs, False, i)
        if self.number(i):
            self.put_in(i, False, xs)
        k = self.small(i, pc, xs)
        self.meet_guard(pc)
        self.field(0, 1, 0x8B, RAX, m, 16)
        self.rr(0, 1, 0x01, RAX, RAX)
        self.rr(0, 1, 0x39, RAX, k)
        self.leave_by(CC_AE, 1, pc, [])
        self.field(0, 1, 0x8B, RCX, m, 8)
        return k

    def item(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        k = self.spot(b, c, pc)
        if k < 0:
            return False
        if op == LGETB:
            self.move(RAX, k, False)
            self.rr(0, 1, 0xD1, 5, RAX)
        self.let_go(b, a, nx, -1)
        self.let_go(c, a, nx, -1)
        d = self.machine(op == LGETF, b, c)
        if op == LGETF:
            self.element(0xF2, 0, 0x110, d - 16, k, 2)
        elif op == LGETB:
            self.element(0, 0, 0x1B6, RAX, RAX, 0)
            self.rr(0, 0, 0x01, RAX, RAX)
            self.move(d, RAX, False)
        else:
            self.element(0, 1, 0x8B, d, k, 2)
        self.set_to(a, d, F if op == LGETF else W)
        return True

    def set_item(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        k = self.spot(a, b, pc)
        if k < 0:
            return False
        if op == LSETF:
            v = self.float_reg(c, -1)
            self.element(0xF2, 0, 0x111, v - 16, k, 2)
        else:
            self.move(RAX, k, False)
            self.rr(0, 1, 0xD1, 5, RAX)
            if self.number(c):
                self.element(0, 0, 0xC6, 0, RAX, 0)
                self.out.append(1 if self.c.bits[c] != 0 else 0)
            else:
                v = self.put_in(c, False, -1)
                self.rr(0, 1, 0xD1, 5, v)  # (a bool's word halved, and made whole again)
                self.element(0, 0, 0x88, v, RAX, 0)
                self.rr(0, 1, 0x01, v, v)
        for r in (a, b, c):
            self.let_go(r, -1, nx, -1)
        return True

    # -- Anys

    def kind(self, bits: int) -> int:
        """What an Any's word is: H, G or W, something else."""
        top = bits >> 48 & 0xFFFF
        return H if top == 0xFFFF else G if top >= 2 else W

    def settle(self, pc: int, r: int, item: bool) -> bool:
        """Finds out what the Any r is, by a test of what it was at this request. False: the code went
        to a version that knows, or that will ask when it is reached."""
        c = self.c
        ty = c.ty[r]
        if item or ty == H or ty == G or ty == NEITHER or c.loc[r] == NUMBER:
            return True
        if self.fresh >> r & 1 == 0:  # (made in this block: its type is seen when the code runs)
            if self.find(pc) is not None:
                return not self.go_to(pc)
            e = self.new_edge(pc)
            self.leave_by(-1, 2 + e, pc, [])
            self.edges[e].jumps.append(self.here() - 4)
            return False
        came = self.kind(self.values[r])
        if came == W or (came == H and ty == NO_INT) or (came == G and ty == NO_FLOAT):
            c.ty[r] = NEITHER  # (the baseline's, whatever comes next time)
            return True
        m = self.put_in(r, False, -1)
        self.move(RAX, m, False)
        if came == H:
            self.shift(7, RAX, 48)
            self.imm(7, RAX, -1)
            self.other_type(CC_NE, pc, r, NEITHER if ty == NO_FLOAT else NO_INT)
            self.shift(4, m, 16)
            c.ty[r] = H
            return True
        self.movi(RCX, FLOAT_OFFSET)
        self.rr(0, 1, 0x29, RCX, RAX)
        self.other_type(2, pc, r, NEITHER if ty == NO_INT else NO_FLOAT)
        if ty != NO_INT:
            self.move(RCX, RAX, False)
            self.shift(5, RCX, 48)
            self.imm(7, RCX, 0xFFFD)
            self.other_type(CC_AE, pc, r, NO_FLOAT)
        d = self.machine(True, r, -1)
        self.rr(0x66, 1, 0x16E, d - 16, RAX)
        late = c.late[r]
        self.owner[m] = -1
        self.hold(r, d)
        c.late[r] = late
        c.ty[r] = G
        return True

    def other_type(self, cc: int, pc: int, r: int, ty: int) -> None:
        """To a version of this pc for which r is known to be not that."""
        had = self.c.ty[r]
        self.c.ty[r] = ty
        e = self.new_edge(pc)
        self.leave_by(cc, 2 + e, pc, [])
        self.edges[e].jumps.append(self.here() - 4)
        self.c.ty[r] = had

    def kind_of(self, r: int) -> int:
        """H, G, or W: no number that is known."""
        if self.number(r):
            return self.kind(self.c.bits[r])
        ty = self.c.ty[r]
        return ty if ty == H or ty == G else W

    def number_of(self, r: int) -> int:
        """A constant Any's int as H has it, or its float's bits."""
        bits = self.c.bits[r]
        return ((bits & (1 << 48) - 1) - (1 << 48 if bits >> 47 & 1 != 0 else 0)) * 65536 if self.kind(bits) == H else bits - FLOAT_OFFSET

    def any_int(self, r: int, scratch: int, other: int) -> int:
        if self.number(r):
            self.movi(scratch, self.number_of(r))
            return scratch
        return self.put_in(r, False, other)

    def any_float(self, r: int, scratch: int, other: int) -> int:
        """r as a float in an xmm (its number from 0): an int is converted, into the scratch one."""
        if self.kind_of(r) == G:
            if self.number(r):
                self.from_pool(0xF2, 0x110, scratch, self.number_of(r))
                return scratch
            return self.put_in(r, True, other) - 16
        m = self.any_int(r, RAX, other)
        self.move(RAX, m, False)
        self.shift(7, RAX, 16)
        self.rr(0, 0, 0x157, scratch, scratch)
        self.rr(0xF2, 1, 0x12A, scratch, RAX)
        return scratch

    def any_op(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        kb = self.kind_of(b)
        kc = self.kind_of(c)
        if kb == W or kc == W or (self.number(b) and self.number(c)):
            return False
        if kb == G or kc == G or op == TRUEDIV:
            if op > TRUEDIV:
                return False
            x = self.any_float(b, 0, c)
            y = self.any_float(c, 1, b)
            if op == TRUEDIV:
                if x != 0:
                    self.move(0, x, True)
                self.meet_guard(pc)
                if y == 1:  # (the divisor is in xmm1: against a zero from the pool)
                    self.from_pool(0x66, 0x12E, 1, 0)
                else:
                    self.rr(0, 0, 0x157, 1, 1)
                    self.rr(0x66, 0, 0x12E, y, 1)
                self.out += [0x7A, 6]  # (a NaN is no zero)
                self.leave_by(CC_E, 1, pc, [])
                self.rr(0xF2, 0, 0x15E, 0, y)
            else:
                # (in place, where the left one is a float that is read no more)
                mine = self.c.loc[b]
                if x != 0 and mine >= 16 and b != c and (a == b or not self.is_live(nx, b)):
                    self.rr(0xF2, 0, FLOATS[op], x, y)
                    self.let_go(b, a, nx, mine)
                    self.let_go(c, a, nx, mine)
                    self.set_to(a, mine, G)
                    return True
                self.move(0, x, True)
                self.rr(0xF2, 0, FLOATS[op], 0, y)
            self.let_go(b, a, nx, -1)
            self.let_go(c, a, nx, -1)
            d = self.machine(True, -1, -1)
            self.move(d - 16, 0, True)
            self.set_to(a, d, G)
            return True
        if op == MOD or op == FLOORDIV:
            return self.any_divide(op, pc, a, b, c, nx)
        if self.number(b) and op != SUB:
            b, c = c, b
        x = self.any_int(b, RAX, c)
        k = self.number_of(c) if self.number(c) else 0
        small = self.number(c) and fits(k)
        # the result in rax, so that nothing has changed where it does not fit
        if op == MUL:
            self.move(RAX, x, False)
            self.shift(7, RAX, 16)
            y = self.any_int(c, RCX, b)
            self.meet_guard(pc)
            self.rr(0, 1, 0x1AF, RAX, y)
            self.leave_by(CC_O, 1, pc, [])
        else:
            y = -1 if small else self.any_int(c, RCX, b)
            self.move(RAX, x, False)
            index = op if op <= SUB else op - AND_
            index = index if op <= SUB else 3 if op == AND_ else 4 if op == AND_ + 1 else 5
            if op <= SUB:
                self.meet_guard(pc)
            if small:
                self.imm(IMMS[index], RAX, k)
            else:
                self.rr(0, 1, INTS[index], y, RAX)
            if op <= SUB:
                self.leave_by(CC_O, 1, pc, [])
        self.answer_int(a, b, c, nx)
        return True

    def answer_int(self, a: int, b: int, c: int, nx: int) -> None:
        self.let_go(b, a, nx, -1)
        self.let_go(c, a, nx, -1)
        d = self.c.loc[a] if 0 <= self.c.loc[a] < 16 else self.machine(False, -1, -1)
        self.move(d, RAX, False)
        self.set_to(a, d, H)

    def any_divide(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        """// and % of an int that is not negative by a positive one."""
        if self.number(c):
            k = self.number_of(c)
            if k <= 0:
                return False
            x = self.any_int(b, RAX, c)
            if k & (k - 1) == 0 and op == FLOORDIV:
                n = 0
                while 1 << 16 + n < k:
                    n += 1
                self.move(RAX, x, False)
                self.shift(7, RAX, 16 + n)
                self.shift(4, RAX, 16)
                self.answer_int(a, b, c, nx)
                return True
            if k & (k - 1) == 0:  # (floored, for one below zero too)
                self.move(RAX, x, False)
                if fits(k - 1):
                    self.imm(4, RAX, k - 1)
                else:
                    self.movi(RCX, k - 1)
                    self.rr(0, 1, 0x21, RCX, RAX)
                self.answer_int(a, b, c, nx)
                return True
        x = self.any_int(b, RAX, c)
        y = self.any_int(c, RCX, b)
        self.meet_guard(pc)
        self.rr(0, 1, 0x85, x, x)
        self.leave_by(8, 1, pc, [])
        if not self.number(c):
            self.rr(0, 1, 0x85, y, y)
            self.leave_by(14, 1, pc, [])
        self.move(RAX, x, False)
        self.move(RCX, y, False)
        self.shift(5, RAX, 16)
        self.shift(5, RCX, 16)
        # rdx is the division's: what it holds is kept below the stack's end meanwhile
        self.out += [0x48, 0x89, 0x54, 0x24, 0xF8]
        self.out += [0x48, 0x89, 0xC2, 0x48, 0x09, 0xCA, 0x48, 0xC1, 0xEA, 0x20]  # rdx = (rax | rcx) >> 32
        self.out += [0x75, 0x06]  # jnz
        self.out += [0x31, 0xD2, 0xF7, 0xF1, 0xEB, 0x05]  # of 32 bits, much the faster
        self.out += [0x31, 0xD2, 0x48, 0xF7, 0xF1]
        if op == MOD:
            self.out += [0x48, 0x89, 0xD0]
        self.out += [0x48, 0x8B, 0x54, 0x24, 0xF8]
        self.shift(4, RAX, 16)
        self.answer_int(a, b, c, nx)
        return True

    def compare_anys(self, op: int, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        """The comparison and the branch behind it."""
        kb = self.kind_of(b)
        kc = self.kind_of(c)
        then = self.next_of(nx)
        j = self.jump_of(nx)
        if kb == W or kc == W or (self.number(b) and self.number(c)) or self.points[nx] != 0:
            return False
        if j <= nx:
            return False
        self.answer_of = a
        self.answer_yes = 2 if self.code[nx] & 0xFF == JT else 0
        cond = CONDS[op - EQ_]
        jumps_if = self.code[nx] & 0xFF == JT
        if kb == H and kc == H:
            if self.number(b):
                b, c = c, b
                cond = TURNED[cond]
            x = self.any_int(b, RAX, c)
            if self.number(c) and fits(self.number_of(c)):
                self.imm(7, x, self.number_of(c))
            else:
                self.rr(0, 1, 0x39, self.any_int(c, RCX, b), x)
            cc = ICC[cond]
            self.branch([cc if jumps_if else cc ^ 1], j, then)
            return True
        if cond == LT or cond == LE:
            b, c = c, b
        x = self.any_float(b, 0, c)
        y = self.any_float(c, 1, b)
        self.rr(0x66, 0, 0x12E, x, y)
        if cond == EQ or cond == NE:
            if (cond == NE) == jumps_if:
                self.branch([CC_P, CC_NE], j, then)
            else:
                jp = len(self.out)
                self.out += [0x7A, 0]
                self.edge_if_equal(j, then, jp)
            return True
        cc = CC_A if cond == LT or cond == GT else CC_AE
        self.branch([cc if jumps_if else cc ^ 1], j, then)
        return True

    def any_item(self, pc: int, a: int, b: int, c: int, nx: int) -> bool:
        """xs[i], xs a list of Anys, i an int in range."""
        if self.kind_of(c) != H or self.number(b) or self.c.ty[b] != W:
            return False
        if self.fresh >> b & 1 != 0 and self.kind(self.values[b]) != W:
            return False
        m = self.put_in(b, False, c)
        k = self.any_int(c, RCX, b)
        self.meet_guard(pc)
        self.any_list(m, pc)
        self.field(0, 1, 0x8B, RAX, m, 16)
        self.shift(4, RAX, 16)
        self.rr(0, 1, 0x39, RAX, k)
        self.leave_by(CC_AE, 1, pc, [])
        self.move(RAX, k, False)
        self.field(0, 1, 0x8B, RCX, m, 8)
        self.shift(5, RAX, 13)
        self.let_go(b, a, nx, -1)
        self.let_go(c, a, nx, -1)
        d = self.machine(False, -1, -1)
        self.element(0, 1, 0x8B, d, RAX, 0)
        self.set_to(a, d, W)
        return True

    def any_len(self, pc: int, a: int, b: int, nx: int) -> bool:
        if self.number(b) or self.c.ty[b] != W or (self.fresh >> b & 1 != 0 and self.kind(self.values[b]) != W):
            return False
        m = self.put_in(b, False, -1)
        self.meet_guard(pc)
        self.any_list(m, pc)
        self.field(0, 1, 0x8B, RAX, m, 16)
        self.rr(0, 1, 0x01, RAX, RAX)
        self.let_go(b, a, nx, -1)
        d = self.machine(False, -1, -1)
        self.move(d, RAX, False)
        self.set_to(a, d, I)
        return True

    def any_list(self, m: int, pc: int) -> None:
        """Leaves where the Any in m is no list of Anys (rax is used)."""
        # an address: past the small words, and nothing in its high 16 bits
        self.move(RAX, m, False)
        self.imm(5, RAX, 8)
        self.shift(5, RAX, 48)
        self.leave_by(CC_NE, 1, pc, [])
        self.out += [0x48, 0x8D, 0x05]
        self.rip(LIST_OF_ANYS, 0)
        self.field(0, 1, 0x39, RAX, m, 0)
        self.leave_by(CC_NE, 1, pc, [])

    def box(self, pc: int, a: int, b: int, nx: int) -> bool:
        if self.types[self.code[pc + 1]] == T_FLOAT:
            m = self.float_reg(b, -1)
            d = self.over(a, b, nx, m, True, -1)
            self.let_go(b, a, nx, d)
            self.set_to(a, d, G)
            return True
        if self.is_big(b) or (self.number(b) and self.c.ty[b] != I):
            return False
        if self.number(b) and -(1 << 47) <= self.c.bits[b] >> 1 < 1 << 47:
            self.give_number(a, (self.c.bits[b] >> 1 & (1 << 48) - 1) - (1 << 48), W)
            return True
        m = self.small(b, pc, -1)
        self.move(RAX, m, False)
        self.shift(4, RAX, 15)
        self.move(RCX, RAX, False)
        self.shift(7, RCX, 15)
        self.meet_guard(pc)
        self.rr(0, 1, 0x39, m, RCX)
        self.leave_by(CC_NE, 1, pc, [])
        self.answer_int(a, b, b, nx)
        return True

    def unbox(self, op: int, pc: int, a: int, b: int, nx: int) -> bool:
        k = self.kind_of(b)
        if self.types[self.code[pc + 1]] == T_FLOAT:
            if k == W or (k == H and op == UNBOX):
                return False
            x = self.any_float(b, 0, -1)
            self.move(0, x, True)
            self.let_go(b, a, nx, -1)
            d = self.machine(True, -1, -1)
            self.move(d - 16, 0, True)
            self.set_to(a, d, F)
            return True
        if k != H:
            return False
        self.move(RAX, self.any_int(b, RAX, -1), False)
        self.shift(7, RAX, 15)
        self.let_go(b, a, nx, -1)
        d = self.machine(False, -1, -1)
        self.move(d, RAX, False)
        self.set_to(a, d, I)
        return True

    def poll(self, pc: int) -> None:
        self.out += [0x83, 0x3D]
        self.rip(AT_INTERRUPT, 1)
        self.out.append(0)
        self.leave_by(CC_NE, 0, pc, [])
        self.out += [0x48, 0x83, 0x3D]
        self.rip(AT_STEP, 1)
        self.out.append(0)
        self.leave_by(CC_GE, 0, pc, [])

    def new_edge(self, pc: int) -> int:
        self.edges.append(Edge(pc, self.at_pc(pc), 0))
        return len(self.edges) - 1

    def answered(self, bits: int) -> None:
        """On this side of a comparison its answer is a constant."""
        a = self.answer_of
        if a >= 0:
            self.c = self.c.copy()
            self.c.loc[a] = NUMBER
            self.c.late[a] = True
            self.c.ty[a] = W
            self.c.bits[a] = bits

    def past_tests(self, pc: int) -> int:
        """Where it goes on, past branches that ask for a constant."""
        while True:
            op = self.code[pc] & 0xFF
            a = self.code[pc] >> 8 & 0xFF
            if (op != JT and op != JF) or not self.number(a) or self.jump_of(pc) <= pc:
                return pc
            pc = self.jump_of(pc) if (self.c.bits[a] != 0) == (op == JT) else self.next_of(pc)

    def branch(self, ccs: list[int], yes: int, no: int) -> None:
        """To pc `yes` where one of the conditions holds, else to `no`: each an edge."""
        had = self.c
        self.answered(self.answer_yes)
        e1 = self.new_edge(yes)
        for cc in ccs:
            self.leave_by(cc, 2 + e1, yes, [])
            self.edges[e1].jumps.append(self.here() - 4)
        self.tail_jcc = self.here() - 4 if len(ccs) == 1 else -1
        self.tail_cc = ccs[0]
        self.c = had
        self.answered(2 - self.answer_yes)
        e2 = self.new_edge(no)
        self.leave_by(-1, 2 + e2, no, [])
        self.c = had
        self.answer_of = -1
        self.edges[e2].jumps.append(self.here() - 4)
        self.tail_jmp = self.here() - 4
        self.tail_yes = e1
        self.tail_no = e2

    def compare(self, op: int, pc: int, a: int, b: int, yes: int, no: int, step: int) -> bool:
        """The branch at pc; False: it is the baseline's."""
        if JFEQF <= op <= JFGEF:
            cond = CONDS[op - JFEQF]
            x, y = a, b
            if cond == LT or cond == LE:
                x, y = y, x
            self.float_reg(x, y)
            if not self.number(y):
                self.float_reg(y, x)
            self.with_float(0x66, 0x12E, self.c.loc[x] - 16, y)
            # (what holds is `no`'s jump over: the branch is taken where it does not, a NaN's way too)
            if cond == EQ:
                self.branch([CC_P, CC_NE], yes, no)
            elif cond == NE:
                jp = len(self.out)
                self.out += [0x7A, 0]  # a NaN is unequal to all: past the jump that asks for equal
                self.edge_if_equal(yes, no, jp)
            else:
                self.branch([(CC_A if cond == LT or cond == GT else CC_AE) ^ 1], yes, no)
            return True
        if self.is_big(a) or self.is_big(b) or (self.number(a) and self.c.ty[a] != I) or (self.number(b) and self.c.ty[b] != I):
            return False
        if op == FORLT or op == FORGT:
            cond = LT if op == FORLT else GT
        else:
            cond = CONDS[op - JFEQI]
        x, y = a, b
        if self.number(x):
            x, y = y, x
            cond = TURNED[cond]
        if self.number(x):
            self.put_in(x, False, y)
        flags = self.flags_of == x and self.flags_at == len(self.out)
        mx = self.small(x, pc, y)
        if self.number(y):
            k = self.c.bits[y]
            if k == 0 and flags and (cond == EQ or cond == NE):
                pass
            elif fits(k):
                self.imm(7, mx, k)
            else:
                self.movi(RAX, k)
                self.rr(0, 1, 0x39, RAX, mx)
        else:
            my = self.small(y, pc, x)
            self.rr(0, 1, 0x39, my, mx)
        cc = ICC[cond]
        self.branch([cc if step != 0 else cc ^ 1], yes, no)
        return True

    def edge_if_equal(self, yes: int, no: int, jp: int) -> None:
        self.branch([CC_E], yes, no)
        self.out[jp + 1] = self.tail_jcc + 4 - self.base - jp - 2
        self.tail_jcc = -1  # (not to be turned round)

    def follow(self, pc: int) -> None:
        """The code from pc on with the context now, to a branch or a way out."""
        self.tail_jmp = -1
        self.answer_of = -1
        while True:
            if not self.known(pc):
                self.to_baseline(pc)
                return
            op = self.code[pc] & 0xFF
            self.at = pc
            nx = self.next_of(pc)
            if op == JMP or op == LOOP:
                j = self.jump_of(pc)
                if j <= pc:
                    self.poll(pc)
                if self.go_to(j):
                    return
                pc = j
                continue
            if op == JT or op == JF:
                a = self.code[pc] >> 8 & 0xFF
                j = self.jump_of(pc)
                if j <= pc:
                    self.poll(pc)
                m = self.put_in(a, False, -1)
                self.rr(0, 1, 0x85, m, m)
                self.branch([CC_NE if op == JT else CC_E], j, nx)
                return
            if JFEQI <= op <= FORGT:
                ins = self.code[pc]
                a = ins >> 8 & 0xFF
                b = ins >> 16 & 0xFF
                j = self.jump_of(pc)
                if op >= FORLT:
                    c = ins >> 24
                    if self.is_big(a) or self.is_big(b) or self.is_big(c) or self.number(a) or self.number(b) or self.number(c) or a == c:
                        self.to_baseline(pc)
                        return
                    self.small(b, pc, a)
                    self.small(a, pc, c)
                    self.small(c, pc, a)
                    self.poll(pc)
                    # (nx reads what the branch reads: b lives on)
                    self.int_op(ADDI, pc, a, a, c, pc)
                    self.compare(op, pc, a, b, j, nx, 1)
                    return
                if j <= pc:
                    self.poll(pc)
                if not self.compare(op, pc, a, b, j, nx, 0):
                    self.to_baseline(pc)
                return
            if EQI <= op <= GEF:
                ins = self.code[pc]
                a = ins >> 8 & 0xFF
                j = self.jump_of(nx)
                then = self.next_of(nx)
                same = JFEQI + op - EQI
                self.answer_of = a
                self.answer_yes = 0  # (`yes` below is where the comparison does not hold)
                if self.points[nx] != 0 or j <= nx:
                    self.to_baseline(pc)
                elif self.code[nx] & 0xFF == JF:
                    if not self.compare(same, pc, ins >> 16 & 0xFF, ins >> 24, j, then, 0):
                        self.to_baseline(pc)
                elif not self.compare(same, pc, ins >> 16 & 0xFF, ins >> 24, then, j, 0):
                    self.to_baseline(pc)
                return
            if op == DYN and self.code[pc] >> 24 == 1:
                if not self.any_len(pc, self.code[pc] >> 8 & 0xFF, self.code[pc] >> 16 & 0xFF, nx):
                    self.to_baseline(pc)
                    return
                pc = nx
                continue
            if op == DYN2 or op == DYN:
                ins = self.code[pc]
                a = ins >> 8 & 0xFF
                b = ins >> 16 & 0xFF
                c = ins >> 24 if op == DYN2 else b + 1
                what = self.dynamic(pc)
                if not self.settle(pc, b, what == GETITEM) or (c != b and not self.settle(pc, c, False)):
                    return
                if EQ_ <= what <= GE_:
                    if not self.compare_anys(what, pc, a, b, c, nx):
                        self.to_baseline(pc)
                    return
                if not (self.any_item(pc, a, b, c, nx) if what == GETITEM else self.any_op(what, pc, a, b, c, nx)):
                    self.to_baseline(pc)
                    return
                pc = nx
                continue
            if (op == UNBOX or op == DYNTO) and not self.settle(pc, self.code[pc] >> 16 & 0xFF, False):
                return
            if not self.one(pc, nx):
                self.to_baseline(pc)
                return
            pc = nx

    # -- what the VM asks

    def prepare(self, values: list[int]) -> None:
        self.out = []
        self.cold = []
        self.relocs = []
        self.stubs = []
        self.stub_c = []
        self.undos = []
        self.patches = []
        self.bytes_at = []
        self.flags_of = -1
        self.big = 0
        self.values = values
        self.fresh = (1 << self.nregs) - 1
        for r in range(self.nregs):
            if values[r] & 1 != 0:
                self.big |= 1 << r

    def answer(self, entry: int) -> list[int]:
        """[entry, hot's place, its size, bytes..., cold's place, size, bytes..., patches, (place, 32 bits)...,
        bytes, (place, byte)..., relocations, (place, what, after)...]"""
        self.cold_stubs()
        out = [entry, self.base, len(self.out)]
        out += self.out
        out.append(self.cold_top)
        out.append(len(self.cold))
        out += self.cold
        out.append(len(self.patches) // 2)
        out += self.patches
        out.append(len(self.bytes_at) // 2)
        out += self.bytes_at
        out.append(len(self.relocs) // 3)
        out += self.relocs
        self.top = self.base + len(self.out)
        self.cold_top += len(self.cold)
        if self.tail_jmp + 4 != self.top:
            self.tail_jmp = -1
        return out

    def full(self) -> bool:
        return self.top + 2048 > ARENA_HOT or self.cold_top + 6144 > ARENA

    def set_context(self, c: Context) -> None:
        self.c = c.copy()
        for m in range(32):
            self.owner[m] = -1
        for r in range(self.nregs):
            if c.loc[r] >= 0:
                self.owner[c.loc[r]] = r

    def enter(self, pc: int, values: list[int]) -> list[int]:
        """The way in at pc, where all is home."""
        n = self.nregs
        if self.full():
            return []
        self.prepare(values)
        self.base = self.top
        self.set_context(Context([AT_HOME] * n, [False] * n, [W] * n, [0] * n))
        for v in self.versions.get(pc, []):
            if self.same_types(v.c, self.c) and v.c.loc == self.c.loc:
                return self.answer(v.at)
        self.versions.setdefault(pc, []).append(Version(pc, self.base, self.c.copy()))
        self.blocks += 1
        self.follow(pc)
        return self.answer(self.base)

    def reach(self, n: int, values: list[int]) -> list[int]:
        """The block behind edge n, which runs for the first time."""
        e = self.edges[n]
        self.prepare(values)
        if e.done:
            return []
        e.done = True
        if self.full():  # it leaves for good
            self.base = self.top
            keep = self.out
            self.out = []
            self.movi(RAX, e.pc)
            self.out.append(0xC3)
            for k in range(len(self.out)):
                self.bytes_at.append(e.stub + k)
                self.bytes_at.append(self.out[k])
            self.out = keep
            return self.answer(e.pc)
        self.set_context(e.c)
        # (what is in a register has its bits home too, now: `values` is right for all)
        to = self.past_tests(e.pc)
        v = self.find(to)
        plain = v is not None and self.fits_as_is(v)
        self.base = self.top
        if v is not None and plain:
            self.lead(e, v.at)
            return self.answer(e.pc)
        if self.tail_jmp >= 0 and self.tail_no == n:
            self.base = self.tail_jmp - 1  # in place of the jump
        elif self.tail_jmp >= 0 and self.tail_yes == n and self.tail_jcc >= 0:
            other = self.edges[self.tail_no]
            self.bytes_at.append(self.tail_jcc - 1)
            self.bytes_at.append(0x80 | self.tail_cc ^ 1)
            self.patches.append(self.tail_jcc)
            self.patches.append(self.target_of(other) - self.tail_jcc - 4)
            other.jumps = [self.tail_jcc]
            e.jumps = []
            self.base = self.tail_jmp - 1
        else:
            self.lead(e, self.base)
        self.tail_jmp = -1
        if not self.go_to(to):
            self.follow(to)
        return self.answer(e.pc)

    def target_of(self, e: Edge) -> int:
        return e.begins

    def lead(self, e: Edge, to: int) -> None:
        e.begins = to
        for j in e.jumps:
            self.patches.append(j)
            self.patches.append(to - j - 4)
            if j == self.tail_jmp:
                self.tail_jmp = -1

    def fits_as_is(self, v: Version) -> bool:
        for r in range(self.nregs):
            if not self.is_live(v.pc, r):
                continue
            if v.c.loc[r] != self.c.loc[r] or (self.c.late[r] and not v.c.late[r]):
                return False
        return True


IMMS = [0, 5, 0, 4, 1, 6]  # ADDI's and on, as INTS

units: dict[int, Blocks] = {}


def open_unit(
    unit: int, code: list[int], consts: list[int], nregs: int, entry_t: list[int], entry_f: list[int], points: list[int], limit: int, fail: int, lose: bool, handlers: bool, types: list[int]
) -> bool:
    if nregs > 60 or len(code) > 6000:
        return False
    units[unit] = Blocks(unit, code, consts, nregs, entry_t, entry_f, points, limit, fail, lose, handlers, types)
    return True


def enter_unit(unit: int, pc: int, values: list[int]) -> list[int]:
    return units[unit].enter(pc, values)


def reach_edge(unit: int, n: int, values: list[int]) -> list[int]:
    return units[unit].reach(n, values)


def close_unit(unit: int) -> list[int]:
    """[blocks, edges, edges reached, the most versions of a pc, pcs with a version, hot bytes, cold bytes]"""
    b = units.pop(unit)
    most = 0
    for v in b.versions.values():
        most = max(most, len(v))
    return [b.blocks, len(b.edges), sum([1 for e in b.edges if e.done]), most, len(b.versions), b.top, b.cold_top - ARENA_HOT]
