# SPDX-License-Identifier: MIT
"""x86-64's instructions as rows (`snkgen/rows.py`): any of `insts.py`, and short names for what is said often."""

from __future__ import annotations

from snkgen.rows import *
from snkx64.insts import *

RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15 = range(16)


class Asm(Rows):
    def short(self, form: int, r: int, imm: int = 0) -> None:
        """One of a register alone, and a number."""
        self.row(REG, r, form, 0, 0, imm)

    def bare(self, form: int) -> None:
        """One without operands."""
        self.row(REG, 0, form)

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
