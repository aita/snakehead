# SPDX-License-Identifier: MIT
"""What the rules of x86-64 are written with: operands, moves, memory, and a branch behind what set the flags.

The System V convention. rax, rdx and r11, xmm14 and xmm15 hold no value: a rule may use them, and says so (`rules.py`, `breaks`).
"""

from __future__ import annotations

from collections.abc import Callable

from snkbe.flat import FLOAT, INT, MADE, SYM
from snkbe.shape import *
from snkgen.alloc import Allocation
from snkgen.moves import VALUE
from snkgen.target import Refused
from snkgen.write import Writer
from snkx64.asm import *

X1, X2 = 14, 15  # floats' registers that hold no value
CONDITIONS = [E, NE_, L, GE, G, LE, B, AE, A, BE]  # by a comparison's number


class X64Writer(Writer):
    def __init__(self, asm: Asm, a: Allocation, known: dict[str, int], writes: "list[Callable[[X64Writer, int, int], None]]") -> None:
        super().__init__(asm, a, known)
        self.asm = asm
        self.writes = writes  # by rule: what writes it, of the instruction and the rule's `op`
        self.frame = 8 * self.words
        if (self.frame + 8 * len(self.saved)) % 16 == 0:
            self.frame += 8  # (a call finds the stack at a multiple of 16)

    def write(self, n: int) -> None:
        r = self.s.rule[n]
        self.writes[r](self, n, self.target.rules[r].op)

    def enter(self) -> int:
        for r in self.saved:
            self.asm.short(PUSH, r)
        if self.frame:
            self.asm.alu_imm(SUB_, RSP, self.frame)
        return self.frame // 8 + len(self.saved) + 1

    def leave(self) -> None:
        if self.frame:
            self.asm.alu_imm(ADD_, RSP, self.frame)
        for r in reversed(self.saved):
            self.asm.short(POP, r)
        self.asm.bare(RET_)

    def aside(self, floats: bool) -> int:
        return X2 if floats else R11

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

    def operand(self, v: int, scratch: int) -> int:
        """As int_place, for an instruction that may have memory there: the address of a symbol is behind the code. (A large number is not: that was slower, as
        what is read of memory is most of what such code does.)"""
        if self.f.what[v] == SYM:
            return self.asm.address(self.f.symbols[self.f.num[v]])
        return self.int_place(v, scratch)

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
                    asm.put(MOV_I, -1, to, n)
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
                asm.put(MOVSD_TO, x, to)
        elif to >= 0:
            asm.mov(to, source)
        else:
            r = source if source >= 0 else RAX
            asm.mov(r, source)
            asm.store(to, r)

    def memory(self, n: int, first: int, scratch: int, other: int, form: int, reg: int, imm: int = 0) -> None:
        """An instruction with the memory that load or store n means, whose address is its operand `first`; the index behind it, in a slot, goes
        to `other`."""
        asm = self.asm
        f = self.f
        a = f.args[n]
        offset = self.s.offset.get(n, 0)
        p = a[first]
        if f.what[p] == SYM and f.symbols[f.num[p]] in self.s.near:
            asm.near(form, reg, f.symbols[f.num[p]], offset, imm)
            return
        base = self.int_register(p, scratch)
        if n in self.s.scale:
            asm.at(form, reg, base, offset, self.int_register(a[first + 1], other), self.s.scale[n], imm)
        else:
            asm.at(form, reg, base, offset, -1, 0, imm)

    # ---- branches

    def branch(self, n: int, conds: list[int]) -> None:
        """Two ways, by the flags: the first where these conditions hold: all of [E, NP], any of others."""
        asm, f = self.asm, self.f
        e = f.edges[n]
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
