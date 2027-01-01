# SPDX-License-Identifier: MIT
"""Rows of x86-64's instructions (`snkgen/rows.py`, by the table in `insts.py`) as bytes, and where they want an address: what the JIT puts in place."""

from __future__ import annotations

from snkgen.rows import ADDRESS, ALIGN, CALL_LABEL, CALL_NEAR, JUMP, JUMP_IF, KIND, LABEL, MEM, NEAR_, POOL, REG, WHO, WIDTH, Rows
from snkx64.insts import *

NOTHING = [
    [0x90], [0x66, 0x90], [0x0F, 0x1F, 0x00], [0x0F, 0x1F, 0x40, 0x00], [0x0F, 0x1F, 0x44, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x44, 0x00, 0x00],
    [0x0F, 0x1F, 0x80, 0x00, 0x00, 0x00, 0x00], [0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00],
]  # fmt: skip
NEAR = 1 << 40  # with the place of a symbol: how far it is, in four bytes, and not its address


class Encoder:
    def __init__(self, rows: Rows) -> None:
        self.rows = rows
        self.code = bytearray()
        self.labels = [-1] * rows.labels  # by label: where it is
        self.jumps: list[tuple[int, int]] = []  # where four bytes wait for a label
        self.loads: list[tuple[int, int, int]] = []  # ... and for a constant; behind them, so many bytes
        self.symbols: list[tuple[int, str]] = []  # where eight bytes wait for an address, or with NEAR four

    def four(self, n: int) -> None:
        code = self.code
        code.append(n & 255)
        code.append(n >> 8 & 255)
        code.append(n >> 16 & 255)
        code.append(n >> 24 & 255)

    def eight(self, n: int) -> None:
        self.four(n & 0xFFFFFFFF)
        self.four(n >> 32 & 0xFFFFFFFF)

    def head(self, form: int, rex: int, small: bool) -> None:
        """All before the operands. `small`: a register whose lowest byte only a REX can say."""
        out = self.code
        prefix = form >> PREFIX & 255
        if prefix:
            out.append(prefix)
        rex |= form >> 9 & 8
        if rex or small:
            out.append(0x40 | rex)
        if form & TWO:
            out.append(0x0F)
        out.append(form & 255)

    def tail(self, form: int, imm: int) -> None:
        size = form >> TAIL & 15
        if size == 1:
            self.code.append(imm & 255)
        elif size == 4:
            self.four(imm)

    def put(self, form: int, reg: int, rm: int, imm: int) -> None:
        if form & SHORT:
            self.short(form, reg, imm)
            return
        if form & BARE:
            self.head(form, 0, False)
            return
        if reg < 0:
            reg = form >> DIGIT & 7
        self.head(form, (4 if reg > 7 else 0) | (1 if 7 < rm < 16 else 0), form & BYTE_RM != 0 and 3 < rm < 16 or form & BYTE_REG != 0 and reg > 3)
        out = self.code
        mid = (reg & 7) << 3
        if rm < 0:
            at = -8 * (rm + 1)
            if at < 128:
                out.append(0x44 | mid)
                out.append(0x24)
                out.append(at)
            else:
                out.append(0x84 | mid)
                out.append(0x24)
                self.four(at)
        elif rm < 16:
            out.append(0xC0 | mid | rm & 7)
        else:
            out.append(mid | 5)
            self.loads.append((len(out), rm - POOL, form >> TAIL & 15))
            self.four(0)
        if form >> TAIL & 15:
            self.tail(form, imm)

    def near(self, form: int, reg: int, name: str, offset: int, imm: int) -> None:
        if reg < 0:
            reg = form >> DIGIT & 7
        self.head(form, 4 if reg > 7 else 0, form & BYTE_REG != 0 and reg > 3)
        self.code.append((reg & 7) << 3 | 5)
        self.symbols.append((len(self.code) + NEAR, name))
        self.four(offset - 4 - (form >> TAIL & 15))
        self.tail(form, imm)

    def at(self, form: int, reg: int, base: int, offset: int, index: int, scale: int, imm: int) -> None:
        if reg < 0:
            reg = form >> DIGIT & 7
        self.head(form, (4 if reg > 7 else 0) | (2 if index > 7 else 0) | (1 if base > 7 else 0), form & BYTE_REG != 0 and reg > 3)
        out = self.code
        small = -128 <= offset < 128
        none = offset == 0 and base & 7 != 5
        how = 0 if none else 0x40 if small else 0x80
        if index >= 0:
            out.append(how | (reg & 7) << 3 | 4)
            out.append(scale << 6 | (index & 7) << 3 | base & 7)
        else:
            out.append(how | (reg & 7) << 3 | base & 7)
            if base & 7 == 4:
                out.append(0x24)
        if none:
            pass
        elif small:
            out.append(offset & 255)
        else:
            self.four(offset)
        if form >> TAIL & 15:
            self.tail(form, imm)

    def short(self, form: int, r: int, imm: int) -> None:
        """One with its register in the last byte (`+r`)."""
        self.head(form + (r & 7), 1 if r > 7 else 0, False)
        if form >> TAIL & 15 == 8:
            self.eight(imm)
        else:
            self.tail(form, imm)

    def address(self, to: int, name: str) -> None:
        self.head(MOV_I64 + (to & 7), 1 if to > 7 else 0, False)
        self.symbols.append((len(self.code), name))
        self.eight(0)

    def align(self, fill: int) -> None:
        """By instructions of up to 9 bytes."""
        n = -len(self.code) & 15
        while n:
            k = 1 if fill else min(n, 9)
            if fill:
                self.code.append(fill & 255)
            else:
                for b in NOTHING[k - 1]:
                    self.code.append(b)
            n -= k

    def wait(self, label: int) -> None:
        self.jumps.append((len(self.code), label))
        self.four(0)

    def fill(self, at: int, n: int) -> None:
        for i in range(4):
            self.code[at + i] = n >> (8 * i) & 255

    def run(self) -> bytes:
        code = self.code
        some = self.rows.all
        names = self.rows.names
        for i in range(0, self.rows.used, WIDTH):
            first, what = some[i], some[i + 1]
            kind, a = first & (1 << KIND) - 1, (first >> WHO) - 1
            if kind == REG:
                self.put(what, a, some[i + 2], some[i + 4])
            elif kind == MEM:
                index = first >> KIND & 255
                self.at(what, a, some[i + 2], some[i + 3], (index & 31) - 1, index >> 5, some[i + 4])
            elif kind == NEAR_:
                self.near(what, a, names[some[i + 2]], some[i + 3], some[i + 4])
            elif kind == LABEL:
                self.labels[a] = len(code)
            elif kind == JUMP_IF:
                code.append(0x0F)
                code.append(0x80 | what)
                self.wait(a)
            elif kind == JUMP or kind == CALL_LABEL:
                code.append(0xE9 if kind == JUMP else 0xE8)
                self.wait(a)
            elif kind == ADDRESS:
                self.address(a, names[some[i + 2]])
            elif kind == CALL_NEAR:
                code.append(0xE8)
                self.symbols.append((len(code) + NEAR, names[a]))
                self.four(-4)
            elif kind == ALIGN:
                self.align(what)
        for at, label in self.jumps:
            self.fill(at, self.labels[label] - at - 4)
        while len(code) % 16:
            code.append(INT3 & 255)
        start = len(code)
        pool = self.rows.pool
        for k in range(len(pool)):
            if k in self.rows.addresses:
                self.symbols.append((len(code), self.rows.addresses[k]))
            self.eight(pool[k])
        for at, k, tail in self.loads:
            self.fill(at, start + 8 * k - at - 4 - tail)
        return bytes(code)
