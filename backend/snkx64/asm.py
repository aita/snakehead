# SPDX-License-Identifier: MIT
"""x86-64's instructions as bytes: those that `emit.py` uses.

The half of an instruction that may be a register or memory is one number, a **place**: 0 to 15 a register, -1 and below a word of the
frame (-1 is at rsp), POOL and above a constant behind the code. Memory elsewhere is said by `at_`, a register and an offset.
"""

from __future__ import annotations

RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15 = range(16)
POOL = 1 << 20

# an instruction's number for `op r, r/m`; `op r/m, imm` is the digit
ADD_, OR_, AND_, SUB_, XOR_, CMP_ = 0x03, 0x0B, 0x23, 0x2B, 0x33, 0x3B  # the digit is bits 3 to 5
# conditions
O, NO, B, AE, E, NE_, BE, A, S, NS, P, NP, L, GE, LE, G = range(16)
SHL_, SHR_, SAR_ = 4, 5, 7
ADDSD, MULSD, SUBSD, DIVSD, SQRTSD = 0x58, 0x59, 0x5C, 0x5E, 0x51
NOTHING = [
    [0x90], [0x66, 0x90], [0x0F, 0x1F, 0x00], [0x0F, 0x1F, 0x40, 0x00], [0x0F, 0x1F, 0x44, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x44, 0x00, 0x00],
    [0x0F, 0x1F, 0x80, 0x00, 0x00, 0x00, 0x00], [0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00], [0x66, 0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00],
]  # fmt: skip
NEAR = 1 << 40  # with the place of a symbol: how far it is, in four bytes, and not its address
TWO = 0x100  # an instruction's number with 0x0F before it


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

    def op(self, prefix: int, wide: int, code: int, reg: int, rm: int, tail: int = 0, byte: bool = False) -> None:
        """[prefix] REX code modrm: `reg` in the middle; `wide`: 8 or 0; `tail`: bytes of an immediate behind it."""
        out = self.code
        if prefix:
            out.append(prefix)
        rex = 0x40 | wide | (4 if reg > 7 else 0) | (1 if 7 < rm < 16 else 0)
        # (sil, dil and their like need one)
        if rex != 0x40 or byte and (3 < rm < 16 or reg > 3):
            out.append(rex)
        if code >= TWO:
            out.append(0x0F)
        out.append(code & 255)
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
            self.loads.append((len(out), rm - POOL, tail))
            self.four(0)

    def near(self, prefix: int, wide: int, code: int, reg: int, name: str, offset: int, tail: int = 0, byte: bool = False) -> None:
        """The same with memory at a symbol that is near the code."""
        out = self.code
        if prefix:
            out.append(prefix)
        rex = 0x40 | wide | (4 if reg > 7 else 0)
        if rex != 0x40 or byte and reg > 3:
            out.append(rex)
        if code >= TWO:
            out.append(0x0F)
        out.append(code & 255)
        out.append((reg & 7) << 3 | 5)
        self.symbols.append((len(out) + NEAR, name))
        self.four(offset - 4 - tail)

    def call_near(self, name: str) -> None:
        self.byte(0xE8)
        self.symbols.append((len(self.code) + NEAR, name))
        self.four(-4)

    def at_(self, prefix: int, wide: int, code: int, reg: int, base: int, offset: int, byte: bool = False, index: int = -1, scale: int = 0) -> None:
        """The same with memory at a register and an offset, and an index if there is one."""
        out = self.code
        if prefix:
            out.append(prefix)
        rex = 0x40 | wide | (4 if reg > 7 else 0) | (2 if index > 7 else 0) | (1 if base > 7 else 0)
        if rex != 0x40 or byte and reg > 3:
            out.append(rex)
        if code >= TWO:
            out.append(0x0F)
        out.append(code & 255)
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

    # ---- integers

    def mov(self, to: int, rm: int) -> None:
        if to != rm:
            self.op(0, 8, 0x8B, to, rm)

    def mov32(self, to: int, rm: int) -> None:
        """The low half, with zeros above."""
        self.op(0, 0, 0x8B, to, rm)

    def store(self, to: int, r: int) -> None:
        """A register into a word of the frame."""
        self.op(0, 8, 0x89, r, to)

    def set(self, to: int, n: int) -> None:
        """A number, leaving the flags."""
        if 0 <= n < 1 << 32:
            if to > 7:
                self.byte(0x41)
            self.byte(0xB8 | to & 7)
            self.four(n)
        elif -(1 << 31) <= n < 0:
            self.op(0, 8, 0xC7, 0, to)
            self.four(n)
        else:
            self.byte(0x49 if to > 7 else 0x48)
            self.byte(0xB8 | to & 7)
            self.eight(n)

    def symbol(self, to: int, name: str) -> None:
        self.byte(0x49 if to > 7 else 0x48)
        self.byte(0xB8 | to & 7)
        self.symbols.append((len(self.code), name))
        self.eight(0)

    def alu(self, op: int, to: int, rm: int) -> None:
        self.op(0, 8, op, to, rm)

    def alu_imm(self, op: int, to: int, n: int) -> None:
        if -128 <= n < 128:
            self.op(0, 8, 0x83, op >> 3, to, 1)
            self.byte(n & 255)
        else:
            self.op(0, 8, 0x81, op >> 3, to, 4)
            self.four(n)

    def test(self, a: int, b: int) -> None:
        self.op(0, 8, 0x85, b, a)

    def test_imm(self, a: int, n: int) -> None:
        self.op(0, 8 if n < 0 else 0, 0xF7, 0, a, 4)
        self.four(n)

    def imul(self, to: int, rm: int) -> None:
        self.op(0, 8, TWO | 0xAF, to, rm)

    def imul_imm(self, to: int, rm: int, n: int) -> None:
        self.op(0, 8, 0x69, to, rm, 4)
        self.four(n)

    def shift(self, digit: int, r: int, n: int) -> None:
        self.op(0, 8, 0xC1, digit, r)
        self.byte(n)

    def shift_by_cl(self, digit: int, r: int) -> None:
        self.op(0, 8, 0xD3, digit, r)

    def idiv(self, rm: int) -> None:
        """rax by rm: rax the quotient, rdx the rest."""
        self.byte(0x48)
        self.byte(0x99)
        self.op(0, 8, 0xF7, 7, rm)

    def setcc(self, cond: int, to: int, wide: int = -1) -> None:
        """1 or 0 in the register, by its byte; or in `wide` in the end."""
        self.op(0, 0, TWO | 0x90 | cond, 0, to, 0, True)
        self.op(0, 0, TWO | 0xB6, wide if wide >= 0 else to, to, 0, True)

    def cmov(self, cond: int, to: int, rm: int) -> None:
        self.op(0, 8, TWO | 0x40 | cond, to, rm)

    def low_byte(self, to: int, rm: int) -> None:
        self.op(0, 0, TWO | 0xB6, to, rm, 0, 0 <= rm < 16)

    def lea(self, to: int, base: int, offset: int) -> None:
        self.at_(0, 8, 0x8D, to, base, offset)

    def lea_scaled(self, to: int, base: int, index: int, scale: int, at: int) -> None:
        """to = base + index * 2^scale + at"""
        self.byte(0x48 | (4 if to > 7 else 0) | (2 if index > 7 else 0) | (1 if base > 7 else 0))
        self.byte(0x8D)
        self.byte(0x84 | (to & 7) << 3)
        self.byte(scale << 6 | (index & 7) << 3 | base & 7)
        self.four(at)

    # ---- floats

    def movsd(self, to: int, rm: int) -> None:
        if 0 <= rm < 16:
            if to != rm:
                self.op(0, 0, TWO | 0x28, to, rm)
        else:
            self.op(0xF2, 0, TWO | 0x10, to, rm)

    def store_sd(self, to: int, x: int) -> None:
        self.op(0xF2, 0, TWO | 0x11, x, to)

    def sse(self, op: int, to: int, rm: int) -> None:
        self.op(0xF2, 0, TWO | op, to, rm)

    def compare_sd(self, a: int, rm: int) -> None:
        self.op(0x66, 0, TWO | 0x2E, a, rm)

    def logic_sd(self, op: int, to: int, rm: int) -> None:
        self.op(0x66, 0, TWO | op, to, rm)

    def to_float(self, to: int, rm: int) -> None:
        self.logic_sd(0xEF, to, to)  # (or it waits for what the register held)
        self.op(0xF2, 8, TWO | 0x2A, to, rm)

    def float_bits(self, to: int, x: int) -> None:
        self.op(0x66, 8, TWO | 0x7E, x, to)

    def bits_float(self, to: int, r: int) -> None:
        self.op(0x66, 8, TWO | 0x6E, to, r)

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

    def call_register(self, r: int) -> None:
        self.op(0, 0, 0xFF, 2, r)

    def push(self, r: int) -> None:
        if r > 7:
            self.byte(0x41)
        self.byte(0x50 | r & 7)

    def pop(self, r: int) -> None:
        if r > 7:
            self.byte(0x41)
        self.byte(0x58 | r & 7)

    def put(self, at: int, n: int) -> None:
        for i in range(4):
            self.code[at + i] = n >> (8 * i) & 255

    def finish(self) -> bytes:
        for at, label in self.jumps:
            self.put(at, self.labels[label] - at - 4)
        while len(self.code) % 16:
            self.byte(0xCC)
        start = len(self.code)
        for bits in self.pool:
            self.eight(bits)
        for at, k, tail in self.loads:
            self.put(at, start + 8 * k - at - 4 - tail)
        return bytes(self.code)
