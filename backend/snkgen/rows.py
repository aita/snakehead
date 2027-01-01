# SPDX-License-Identifier: MIT
"""Machine code before it is bytes: a list of a processor's instructions, labels and jumps, all held as numbers in one list, WIDTH for each.

A back end writes it once the registers are given out; then it is made bytes (`snkx64/encode.py`: the JIT) or text (`snkx64/listing.py`).

An operand that may be a register or memory is a **place**: 0 to 15 a register, -1 and below a word of the frame (-1 is at the stack pointer), POOL and
above a constant behind the code.
"""

from __future__ import annotations

POOL = 1 << 20
WIDTH = 5
# A row: its kind and, above KIND bits, an index, and above WHO bits the first of these; the instruction or condition; then up to three more
# REG: a register or -1; the instruction; a place, 0, the number
# MEM: a register or -1; the instruction; the base, the offset, the number. The index: 0: none; the register and 1, and 32 times the power of two it is scaled by
# NEAR_: a register or -1; the instruction; a symbol, the offset, the number; its memory is reached from the code
# ADDRESS: a register, which is to hold the address of; 0; a symbol
# LABEL, JUMP, CALL_LABEL: the label
# JUMP_IF: the label; the condition
# CALL_NEAR: a symbol
# ALIGN: 0; the instruction to fill with, 0: any that does nothing
# SOURCE: the instruction of MIR that the rows behind it are of
REG, MEM, NEAR_, ADDRESS, LABEL, JUMP, JUMP_IF, CALL_LABEL, CALL_NEAR, ALIGN, SOURCE = range(11)
KIND = 4
WHO = 16


class Rows:
    def __init__(self) -> None:
        self.all = [0] * (WIDTH << 10)  # (kept from one to the next: a new one each time costs more than what is written into it)
        self.begin()

    def begin(self) -> None:
        """Nothing is written."""
        self.used = 0  # of `all`
        self.labels = 0
        self.names: list[str] = []  # symbols
        self.pool: list[int] = []  # constants of 8 bytes
        self.pooled: dict[int, int] = {}
        self.addresses: dict[int, str] = {}  # those that are the address of a symbol, by their place among them
        self.addressed: dict[str, int] = {}
        self.telling = False  # whether SOURCE is written

    def row(self, kind: int, a: int, what: int = 0, b: int = 0, offset: int = 0, imm: int = 0) -> None:
        k = self.used
        self.used = k + WIDTH
        if k + WIDTH > len(self.all):
            self.all += [0] * len(self.all)
        out = self.all
        out[k] = kind | a + 1 << WHO
        out[k + 1] = what
        out[k + 2] = b
        out[k + 3] = offset
        out[k + 4] = imm

    def constant(self, bits: int) -> int:
        """The place of a constant."""
        k = self.pooled.get(bits, -1)
        if k < 0:
            k = len(self.pool)
            self.pool.append(bits)
            self.pooled[bits] = k
        return POOL + k

    def address(self, symbol: str) -> int:
        """The place of a constant that is where a symbol is."""
        k = self.addressed.get(symbol, -1)
        if k < 0:
            k = len(self.pool)
            self.pool.append(0)
            self.addressed[symbol] = k
            self.addresses[k] = symbol
        return POOL + k

    def name(self, symbol: str) -> int:
        self.names.append(symbol)
        return len(self.names) - 1

    # ---- any instruction. `reg`: the operand that is a register; -1 where it has none but the other. `imm`: its number, if it has one

    def put(self, form: int, reg: int, rm: int, imm: int = 0) -> None:
        self.row(REG, reg, form, rm, 0, imm)

    def at(self, form: int, reg: int, base: int, offset: int, index: int = -1, scale: int = 0, imm: int = 0) -> None:
        """With memory at a register and an offset, and an index times 2^scale if there is one."""
        self.row(MEM | (index + 1 + 32 * scale << KIND if index >= 0 else 0), reg, form, base, offset, imm)

    def near(self, form: int, reg: int, symbol: str, offset: int, imm: int = 0) -> None:
        """With memory at a symbol that is near the code."""
        self.row(NEAR_, reg, form, self.name(symbol), offset, imm)

    def symbol(self, to: int, name: str) -> None:
        self.row(ADDRESS, to, 0, self.name(name))

    # ---- where it goes

    def source(self, n: int) -> None:
        if self.telling:
            self.row(SOURCE, n)

    def align(self, fill: int = 0) -> None:
        """To a multiple of 16."""
        self.row(ALIGN, 0, fill)

    def label(self) -> int:
        self.labels += 1
        return self.labels - 1

    def here(self, label: int) -> None:
        self.row(LABEL, label)

    def jump(self, label: int) -> None:
        self.row(JUMP, label)

    def jump_if(self, cond: int, label: int) -> None:
        self.row(JUMP_IF, label, cond)

    def call(self, label: int) -> None:
        self.row(CALL_LABEL, label)

    def call_near(self, name: str) -> None:
        self.row(CALL_NEAR, self.name(name))
