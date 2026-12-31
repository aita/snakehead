# SPDX-License-Identifier: MIT
"""x86-64's instructions as bytes: any of `insts.py`, and short names for what `emit.py` says often.

The half of an instruction that may be a register or memory is one number, a **place**: 0 to 15 a register, -1 and below a word of the
frame (-1 is at rsp), POOL and above a constant behind the code. Memory elsewhere is said by `at`, a register and an offset, or by `near`, a symbol.
Every instruction is written by one of `put`, `at`, `near`, `short`, `bare`, `symbol`, `align` and the jumps: `listing.py` adds their text.
"""

from __future__ import annotations

from snkx64.insts import *

RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15 = range(16)
POOL = 1 << 20
NOTHING = [
    [0x90], [0x66, 0x90], [0x0F, 0x1F, 0x00], [0x0F, 0x1F, 0x40, 0x00], [0x0F, 0x1F, 0x44, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x44, 0x00, 0x00],
    [0x0F, 0x1F, 0x80, 0x00, 0x00, 0x00, 0x00], [0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00],
]  # fmt: skip
NEAR = 1 << 40  # with the place of a symbol: how far it is, in four bytes, and not its address


class Asm:
    def __init__(self) -> None:
        self.code = bytearray()
        self.labels: list[int] = []  # by label: where it is
        self.jumps: list[tuple[int, int]] = []  # where four bytes wait for a label
        self.pool: list[int] = []  # constants of 8 bytes
        self.pooled: dict[int, int] = {}
        self.loads: list[tuple[int, int, int]] = []  # ... where they wait for one; behind them, so many bytes
        self.symbols: list[tuple[int, str]] = []  # where eight bytes wait for an address

    def byte(self, b: int) -> None:
        self.code.append(b)

    def four(self, n: int) -> None:
        code = self.code
        code.append(n & 255)
        code.append(n >> 8 & 255)
        code.append(n >> 16 & 255)
        code.append(n >> 24 & 255)

    def eight(self, n: int) -> None:
        self.four(n & 0xFFFFFFFF)
        self.four(n >> 32 & 0xFFFFFFFF)

    def constant(self, bits: int) -> int:
        """The place of a constant."""
        k = self.pooled.get(bits, -1)
        if k < 0:
            k = len(self.pool)
            self.pool.append(bits)
            self.pooled[bits] = k
        return POOL + k

    # ---- any instruction. `reg`: the operand that is a register; -1 where it has none but the other. `imm`: its number, if it has one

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

    def put(self, form: int, reg: int, rm: int, imm: int = 0) -> None:
        """`rm`: a place."""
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

    def near(self, form: int, reg: int, name: str, offset: int, imm: int = 0) -> None:
        """With memory at a symbol that is near the code."""
        if reg < 0:
            reg = form >> DIGIT & 7
        self.head(form, 4 if reg > 7 else 0, form & BYTE_REG != 0 and reg > 3)
        self.code.append((reg & 7) << 3 | 5)
        self.symbols.append((len(self.code) + NEAR, name))
        self.four(offset - 4 - (form >> TAIL & 15))
        self.tail(form, imm)

    def at(self, form: int, reg: int, base: int, offset: int, index: int = -1, scale: int = 0, imm: int = 0) -> None:
        """With memory at a register and an offset, and an index times 2^scale if there is one."""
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

    def short(self, form: int, r: int, imm: int = 0) -> None:
        """One with its register in the last byte (`+r`)."""
        self.head(form + (r & 7), 1 if r > 7 else 0, False)
        if form >> TAIL & 15 == 8:
            self.eight(imm)
        else:
            self.tail(form, imm)

    def bare(self, form: int) -> None:
        self.head(form, 0, False)

    def symbol(self, to: int, name: str) -> None:
        """The address of something outside."""
        self.head(MOV_I64 + (to & 7), 1 if to > 7 else 0, False)
        self.symbols.append((len(self.code), name))
        self.eight(0)

    # ---- integers

    def mov(self, to: int, rm: int) -> None:
        if to != rm:
            self.put(MOV, to, rm)

    def store(self, to: int, r: int) -> None:
        """A register into a word of the frame."""
        self.put(MOV_TO, r, to)

    def set(self, to: int, n: int) -> None:
        """A number, leaving the flags."""
        if 0 <= n < 1 << 32:
            self.short(MOV32_I, to, n)
        elif -(1 << 31) <= n < 0:
            self.put(MOV_I, -1, to, n)
        else:
            self.short(MOV_I64, to, n)

    def alu(self, op: int, to: int, rm: int) -> None:
        self.put(ALU[op], to, rm)

    def alu_imm(self, op: int, to: int, n: int) -> None:
        self.put(ALU_I8[op] if -128 <= n < 128 else ALU_I32[op], -1, to, n)

    def test(self, a: int, b: int) -> None:
        self.put(TEST, b, a)

    def test_imm(self, a: int, n: int) -> None:
        self.put(TEST_I if n < 0 else TEST32_I, -1, a, n)

    def idiv(self, rm: int) -> None:
        """rax by rm: rax the quotient, rdx the rest."""
        self.bare(CQO)
        self.put(IDIV, -1, rm)

    def setcc(self, cond: int, to: int, wide: int = -1) -> None:
        """1 or 0 in the register, by its byte; or in `wide` in the end."""
        self.put(SETCC + cond, -1, to)
        self.put(MOVZX8, wide if wide >= 0 else to, to)

    # ---- floats

    def movsd(self, to: int, rm: int) -> None:
        if not 0 <= rm < 16:
            self.put(MOVSD, to, rm)
        elif to != rm:
            self.put(MOVAPS, to, rm)

    def to_float(self, to: int, rm: int) -> None:
        self.put(PXOR, to, to)  # (or it waits for what the register held)
        self.put(CVTSI2SD, to, rm)

    # ---- where it goes

    def align(self) -> None:
        """To a multiple of 16, by instructions that do nothing (of up to 9 bytes)."""
        n = -len(self.code) & 15
        while n:
            k = min(n, 9)
            for b in NOTHING[k - 1]:
                self.byte(b)
            n -= k

    def label(self) -> int:
        self.labels.append(-1)
        return len(self.labels) - 1

    def here(self, label: int) -> None:
        self.labels[label] = len(self.code)

    def wait(self, label: int) -> None:
        self.jumps.append((len(self.code), label))
        self.four(0)

    def jump(self, label: int) -> None:
        self.byte(0xE9)
        self.wait(label)

    def jump_if(self, cond: int, label: int) -> None:
        self.byte(0x0F)
        self.byte(0x80 | cond)
        self.wait(label)

    def call(self, label: int) -> None:
        self.byte(0xE8)
        self.wait(label)

    def call_near(self, name: str) -> None:
        self.byte(0xE8)
        self.symbols.append((len(self.code) + NEAR, name))
        self.four(-4)

    def fill(self, at: int, n: int) -> None:
        for i in range(4):
            self.code[at + i] = n >> (8 * i) & 255

    def finish(self) -> bytes:
        for at, label in self.jumps:
            self.fill(at, self.labels[label] - at - 4)
        while len(self.code) % 16:
            self.byte(0xCC)
        start = len(self.code)
        for bits in self.pool:
            self.eight(bits)
        for at, k, tail in self.loads:
            self.fill(at, start + 8 * k - at - 4 - tail)
        return bytes(self.code)
