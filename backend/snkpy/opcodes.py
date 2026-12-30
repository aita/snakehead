# SPDX-License-Identifier: MIT
"""The VM's opcodes, in the order of runtime/vm/opcodes.def (tests/py_test.py compares them), and what is
the same of all code: where an instruction ends, jumps and goes on."""

from __future__ import annotations

from snkpy.image import Func

(
    NOP, MOV, LOADK, LOADI, LOADNIL, LOADB, GETG, SETG, ADDI, SUBI, MULI, FDIVI, MODI, POWI, BAND, BOR,
    BXOR, SHL, SHR, NEGI, INVI, ADDF, SUBF, MULF, DIVF, FDIVF, MODF, POWF, NEGF, I2F, DIVI, EQI, NEI,
    LTI, LEI, GTI, GEI, EQF, NEF, LTF, LEF, GTF, GEF, EQS, NES, LTS, LES, GTS, GES, CMPIF, EQT, IS, NOT,
    JMP, JT, JF, LOOP, CALL, CALLV, CALLN, RET, RET0, NEW, GETF, SETF, NEWLIST, LGET, LSET, LAPPEND,
    LGETI, LGETF, LGETB, LGETR, LSETI, LSETF, LSETB, LSETR, LAPPENDI, LAPPENDF, LAPPENDB, LAPPENDR, LLEN,
    LIN, LSLICE, NEWDICT, DGET, DSET, DIN, DLEN, DDEL, DKEYS, DVALUES, DITEMS, NEWTUP, TGET, STRLEN,
    SGET, CONCAT, STRMUL, SLICE, SIN, JOIN, TOSTR, REPR, FIXED, PRINT, TRUTH, RAISE, RERAISE, NEWEXC,
    EXCSTR, F2I, PARSEI, PARSEF, ABSI, ABSF, ISINST, ECHO, CHECK, NOTNONE, GEN, YIELD, RESUME, FUNC,
    BIND, BINDV, CALLF, JFEQI, JFNEI, JFLTI, JFLEI, JFGTI, JFGEI, JFEQF, JFNEF, JFLTF, JFLEF, JFGTF,
    JFGEF, FORLT, FORGT, BOX, ANYIS, UNBOX, DYN, DYNTO, ORD, LFIND, SETFS, GETFC, CALLM, DYN2, QDYN,
    LGETV, LSETV, LAPPENDV, HALT,
) = range(157)  # fmt: skip
ONE_MORE = [
    EQT, ORD, LFIND, CMPIF, CALL, CALLV, CALLM, CALLN, NOTNONE, FUNC, BIND, BINDV, RESUME, NEWLIST, LIN, DITEMS, NEWTUP, TOSTR,
    REPR, TRUTH, NEWEXC, ISINST, ECHO, BOX, ANYIS, DYN, DYN2, QDYN, DYNTO, JFEQI, JFNEI, JFLTI, JFLEI, JFGTI, JFGEI, JFEQF, JFNEF,
    JFLTF, JFLEF, JFGTF, JFGEF, FORLT, FORGT,
]  # fmt: skip
JUMPS = [JMP, JT, JF, LOOP]
LEAVES = [RET, RET0, RAISE, RERAISE, HALT]
LENGTHS = [1] * 256
for op in ONE_MORE:
    LENGTHS[op] = 2
LENGTHS[UNBOX] = 3


class Code:
    """A function's instructions, and its blocks from `entry` on."""

    def __init__(self, func: Func, entry: int = 0) -> None:
        self.f = func
        self.entry = max(entry, 0)
        self.at: dict[int, int] = {}  # by pc: the next instruction's
        self.starts: list[int] = []

    def parts(self, pc: int) -> tuple[int, int, int, int]:
        w = self.f.code[pc]
        return w & 255, w >> 8 & 255, w >> 16 & 255, w >> 24

    def decode(self) -> None:
        pc = 0
        while pc < len(self.f.code):
            self.at[pc] = pc + LENGTHS[self.f.code[pc] & 255]
            pc = self.at[pc]
        starts: dict[int, bool] = {self.entry: True}
        for h in self.f.handlers:
            starts[h.target] = True
        for pc in self.at:
            to = self.jump(pc)
            if to >= 0:
                starts[to] = True
                starts[self.at[pc]] = True
        self.starts = sorted([s for s in starts if s < len(self.f.code)])

    def jump(self, pc: int) -> int:
        op = self.f.code[pc] & 255
        if op in JUMPS:
            return pc + 1 + (self.f.code[pc] >> 16) - 32768
        if JFEQI <= op <= FORGT:
            w = self.f.code[pc + 1]
            return pc + 2 + (w - (1 << 32) if w >> 31 else w)
        return -1

    def ends(self, pc: int) -> list[int]:
        """Where a block's last instruction goes on."""
        op = self.f.code[pc] & 255
        if op in LEAVES:
            return []
        to = self.jump(pc)
        if op in [JMP, LOOP]:
            return [to]
        return [self.at[pc]] + ([to] if to >= 0 else [])

    def block(self, start: int) -> list[int]:
        """The instructions of a block."""
        out: list[int] = []
        pc = start
        while True:
            out.append(pc)
            if self.jump(pc) >= 0 or self.f.code[pc] & 255 in LEAVES or self.at[pc] in self.starts:
                return out
            pc = self.at[pc]
