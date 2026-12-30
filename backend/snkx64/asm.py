# SPDX-License-Identifier: MIT
"""x86-64's instructions as bytes: those that `emit.py` uses."""

from __future__ import annotations

from dataclasses import dataclass, field

RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15 = range(16)

# an instruction's number for `op r, r/m`; `op r/m, imm` is the digit
ADD, OR, AND, SUB, XOR, CMP = 0x03, 0x0B, 0x23, 0x2B, 0x33, 0x3B
DIGIT = {ADD: 0, OR: 1, AND: 4, SUB: 5, XOR: 6, CMP: 7}
# conditions
O, NO, B, AE, E, NE, BE, A, S, NS, P, NP, L, GE, LE, G = range(16)
SHL, SHR, SAR = 4, 5, 7
ADDSD, MULSD, SUBSD, DIVSD, SQRTSD = 0x58, 0x59, 0x5C, 0x5E, 0x51


@dataclass(frozen=True)
class Mem:
    base: int
    at: int


@dataclass(frozen=True)
class Pool:
    """A constant of 8 bytes behind the code."""

    bits: int


Place = int | Mem | Pool  # what the r/m half of an instruction may be


@dataclass
class Asm:
    code: bytearray = field(default_factory=bytearray)
    labels: dict[str, int] = field(default_factory=dict)
    jumps: list[tuple[int, str]] = field(
        default_factory=list
    )  # where four bytes wait for a label
    pool: dict[int, int] = field(
        default_factory=dict
    )  # a constant's bits, and its place among them
    loads: list[tuple[int, int, int]] = field(
        default_factory=list
    )  # ... where they wait for one; behind them, so many bytes
    symbols: list[tuple[int, str]] = field(
        default_factory=list
    )  # where eight bytes wait for an address

    def raw(self, *some: int) -> None:
        for b in some:
            self.code.append(b & 255)

    def number(self, n: int, size: int) -> None:
        for i in range(size):
            self.code.append(n >> (8 * i) & 255)

    def op(
        self,
        prefix: int,
        wide: bool,
        code: list[int],
        reg: int,
        rm: Place,
        tail: int = 0,
        byte: bool = False,
    ) -> None:
        """[prefix] REX code modrm: `reg` in the middle, `rm` a register or memory; `tail`: bytes of an immediate behind it."""
        if prefix:
            self.raw(prefix)
        low = rm if isinstance(rm, int) else rm.base if isinstance(rm, Mem) else 0
        rex = 0x40 | (8 if wide else 0) | (4 if reg > 7 else 0) | (1 if low > 7 else 0)
        # (sil, dil and their like need one)
        if rex != 0x40 or byte and (isinstance(rm, int) and rm > 3 or reg > 3):
            self.raw(rex)
        self.raw(*code)
        mid = (reg & 7) << 3
        if isinstance(rm, int):
            self.raw(0xC0 | mid | rm & 7)
        elif isinstance(rm, Pool):
            self.raw(mid | 5)
            if rm.bits not in self.pool:
                self.pool[rm.bits] = len(self.pool)
            self.loads.append((len(self.code), rm.bits, tail))
            self.number(0, 4)
        else:
            small = -128 <= rm.at < 128
            self.raw((0x40 if small else 0x80) | mid | rm.base & 7)
            if rm.base & 7 == 4:
                self.raw(0x24)
            self.number(rm.at, 1 if small else 4)

    # ---- integers

    def mov(self, to: int, rm: Place) -> None:
        if to != rm:
            self.op(0, True, [0x8B], to, rm)

    def mov32(self, to: int, rm: Place) -> None:
        """The low half, with zeros above."""
        self.op(0, False, [0x8B], to, rm)

    def store(self, to: Mem, r: int) -> None:
        self.op(0, True, [0x89], r, to)

    def store8(self, to: Mem, r: int) -> None:
        self.op(0, False, [0x88], r, to, 0, True)

    def set(self, to: int, n: int) -> None:
        """A number, leaving the flags."""
        if 0 <= n < 1 << 32:
            self.raw(*([0x41] if to > 7 else []), 0xB8 | to & 7)
            self.number(n, 4)
        elif -(1 << 31) <= n < 0:
            self.op(0, True, [0xC7], 0, to)
            self.number(n, 4)
        else:
            self.raw(0x49 if to > 7 else 0x48, 0xB8 | to & 7)
            self.number(n, 8)

    def symbol(self, to: int, name: str) -> None:
        self.raw(0x49 if to > 7 else 0x48, 0xB8 | to & 7)
        self.symbols.append((len(self.code), name))
        self.number(0, 8)

    def alu(self, op: int, to: int, rm: Place) -> None:
        self.op(0, True, [op], to, rm)

    def alu_imm(self, op: int, to: Place, n: int) -> None:
        if -128 <= n < 128:
            self.op(0, True, [0x83], DIGIT[op], to, 1)
            self.number(n, 1)
        else:
            self.op(0, True, [0x81], DIGIT[op], to, 4)
            self.number(n, 4)

    def test(self, a: int, b: int) -> None:
        self.op(0, True, [0x85], b, a)

    def test_imm(self, a: Place, n: int) -> None:
        self.op(0, n < 0, [0xF7], 0, a, 4)
        self.number(n, 4)

    def imul(self, to: int, rm: Place) -> None:
        self.op(0, True, [0x0F, 0xAF], to, rm)

    def imul_imm(self, to: int, rm: Place, n: int) -> None:
        self.op(0, True, [0x69], to, rm, 4)
        self.number(n, 4)

    def shift(self, digit: int, r: int, n: int) -> None:
        self.op(0, True, [0xC1], digit, r)
        self.number(n, 1)

    def idiv(self, rm: Place) -> None:
        """rax by rm: rax the quotient, rdx the rest."""
        self.raw(0x48, 0x99)
        self.op(0, True, [0xF7], 7, rm)

    def setcc(self, cond: int, to: int) -> None:
        self.op(0, False, [0x0F, 0x90 | cond], 0, to, 0, True)
        self.op(0, False, [0x0F, 0xB6], to, to, 0, True)

    def cmov(self, cond: int, to: int, rm: Place) -> None:
        self.op(0, True, [0x0F, 0x40 | cond], to, rm)

    def low_byte(self, to: int, rm: Place) -> None:
        self.op(0, False, [0x0F, 0xB6], to, rm, 0, isinstance(rm, int))

    def lea(self, to: int, m: Mem) -> None:
        self.op(0, True, [0x8D], to, m)

    def lea_scaled(self, to: int, base: int, index: int, scale: int, at: int) -> None:
        """to = base + index * 2^scale + at"""
        self.raw(
            0x48
            | (4 if to > 7 else 0)
            | (2 if index > 7 else 0)
            | (1 if base > 7 else 0),
            0x8D,
        )
        self.raw(0x84 | (to & 7) << 3, scale << 6 | (index & 7) << 3 | base & 7)
        self.number(at, 4)

    # ---- floats

    def movsd(self, to: int, rm: Place) -> None:
        if isinstance(rm, int):
            if to != rm:
                self.op(0, False, [0x0F, 0x28], to, rm)
        else:
            self.op(0xF2, False, [0x0F, 0x10], to, rm)

    def store_sd(self, to: Mem, x: int) -> None:
        self.op(0xF2, False, [0x0F, 0x11], x, to)

    def sse(self, op: int, to: int, rm: Place) -> None:
        self.op(0xF2, False, [0x0F, op], to, rm)

    def compare_sd(self, a: int, rm: Place) -> None:
        self.op(0x66, False, [0x0F, 0x2E], a, rm)

    def logic_sd(self, op: int, to: int, rm: Place) -> None:
        self.op(0x66, False, [0x0F, op], to, rm)

    def to_float(self, to: int, rm: Place) -> None:
        self.logic_sd(0xEF, to, to)  # (or it waits for what the register held)
        self.op(0xF2, True, [0x0F, 0x2A], to, rm)

    def float_bits(self, to: int, x: int) -> None:
        self.op(0x66, True, [0x0F, 0x7E], x, to)

    def bits_float(self, to: int, r: int) -> None:
        self.op(0x66, True, [0x0F, 0x6E], to, r)

    # ---- where it goes

    def label(self, name: str) -> None:
        self.labels[name] = len(self.code)

    def jump(self, name: str) -> None:
        self.raw(0xE9)
        self.jumps.append((len(self.code), name))
        self.number(0, 4)

    def jump_if(self, cond: int, name: str) -> None:
        self.raw(0x0F, 0x80 | cond)
        self.jumps.append((len(self.code), name))
        self.number(0, 4)

    def call(self, name: str) -> None:
        self.raw(0xE8)
        self.jumps.append((len(self.code), name))
        self.number(0, 4)

    def call_register(self, r: int) -> None:
        self.op(0, False, [0xFF], 2, r)

    def push(self, r: int) -> None:
        self.raw(*([0x41] if r > 7 else []), 0x50 | r & 7)

    def pop(self, r: int) -> None:
        self.raw(*([0x41] if r > 7 else []), 0x58 | r & 7)

    def put(self, at: int, n: int) -> None:
        for i in range(4):
            self.code[at + i] = n >> (8 * i) & 255

    def finish(self) -> bytes:
        for at, name in self.jumps:
            self.put(at, self.labels[name] - at - 4)
        while len(self.code) % 16:
            self.raw(0xCC)
        start = len(self.code)
        for bits in self.pool:
            self.number(bits, 8)
        for at, bits, tail in self.loads:
            self.put(at, start + 8 * self.pool[bits] - at - 4 - tail)
        return bytes(self.code)
