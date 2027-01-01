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
    LGETV, LSETV, LAPPENDV, FIX, APPEND, SHARE, HALT,
) = range(160)  # fmt: skip
INTO = 200  # no instruction of the VM's: a call whose body was put in (inline.py). The arguments from A, B of them; C: a method's; a word: where to
ONE_MORE = [
    EQT, ORD, LFIND, CMPIF, CALL, CALLV, CALLM, CALLN, NOTNONE, FUNC, BIND, BINDV, RESUME, NEWLIST, LIN, DITEMS, NEWTUP, TOSTR,
    REPR, TRUTH, NEWEXC, ISINST, ECHO, BOX, ANYIS, DYN, DYN2, QDYN, DYNTO, JFEQI, JFNEI, JFLTI, JFLEI, JFGTI, JFGEI, JFEQF, JFNEF,
    JFLTF, JFLEF, JFGTF, JFGEF, FORLT, FORGT, INTO, LGETV, LSETV, LAPPENDV, FIX,
]  # fmt: skip
LEAVES = [RET, RET0, RAISE, RERAISE, HALT]
LENGTHS = [1] * 256
for one in ONE_MORE:
    LENGTHS[one] = 2
LENGTHS[UNBOX] = 3


# the operators of dynamic code, in the order of its operations (runtime/include/snakehead/dynamic.hpp, Op), by their methods' names
OPERATORS = ["add", "sub", "mul", "matmul", "truediv", "floordiv", "mod", "pow", "lshift", "rshift", "and", "or", "xor"]


def operator(w: int) -> str:
    """The method that a DYN2 of this word asks the first operand for; "": it is no such operation. Of `a += b` the one that `a + b` has."""
    what = w - 50 if w >= 50 else w
    return f"__{OPERATORS[what]}__" if 0 <= what < len(OPERATORS) else ""


class Code:
    """A function's instructions, and its blocks from `entry` on."""

    def __init__(self, func: Func, entry: int = 0) -> None:
        self.f = func
        self.entry = max(entry, 0)
        self.at: list[int] = []  # by pc: the next instruction's; -1: none begins there
        self.starts: list[int] = []
        self.is_start: list[bool] = []
        self.grows: dict[int, list[int]] = {}  # by region: the registers that hold how long a str's object may be (APPEND)
        self.walk = -1  # the number of the native `dict.walk`, for whoever knows the image

    def parts(self, pc: int) -> tuple[int, int, int, int]:
        w = self.f.code[pc]
        return w & 255, w >> 8 & 255, w >> 16 & 255, w >> 24

    def beside(self, pc: int) -> list[int]:
        """The registers that an instruction writes beside its own, A."""
        op, a, b, c = self.parts(pc)
        if op == RESUME and self.f.code[pc + 1] & 127 in [1, 6, 7]:  # (and whether it ended)
            return [a + 1]
        if op == CALLN and self.f.code[pc + 1] == self.walk:  # (the place, how many entries are left, the key, the value)
            return [a + 1, a + 2, a + 5, a + 6]
        if op == APPEND:  # (how long the str's object may be)
            return [c]
        if op == DYN2 and pc in self.f.cases:  # (the arguments of the method that went in)
            shift = self.f.regions[self.f.cases[pc][0][1]].shift
            return [shift, shift + 1]
        return [b] if op == SHARE else []

    def rooms(self, pc: int) -> list[int]:
        """The registers that hold how long the object of a str may be that grows in place (APPEND), where the instruction is: words that are no ints of
        the VM's, whatever is put there."""
        if not self.grows:
            return []
        return self.grows.get(self.f.region(pc) if self.f.regions else -1, [])

    def decode(self) -> None:
        code = self.f.code
        n = len(code)
        self.at = [-1] * n
        self.is_start = [False] * (n + 1)
        self.is_start[self.entry] = True
        for h in self.f.handlers:
            self.is_start[h.target] = True
        pc = 0
        self.grows = {}
        while pc < n:
            nxt = pc + LENGTHS[code[pc] & 255]
            if code[pc] & 255 in [APPEND, SHARE]:
                i = self.f.region(pc) if self.f.regions else -1
                self.grows[i] = self.grows.get(i, []) + self.beside(pc)
            self.at[pc] = nxt
            to = self.jump(pc)
            if to >= 0:
                self.is_start[to] = True
                self.is_start[nxt] = True
            pc = nxt
        for at in self.f.cases:
            self.is_start[self.at[at]] = True
            for _, i in self.f.cases[at]:
                self.is_start[self.f.regions[i].start] = True
        self.starts = [s for s in range(n) if self.is_start[s]]

    def jump(self, pc: int) -> int:
        w = self.f.code[pc]
        op = w & 255
        if JMP <= op <= LOOP:
            return pc + 1 + (w >> 16) - 32768
        if op == INTO:
            return self.f.code[pc + 1]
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
        if op == JMP or op == LOOP or op == INTO:
            return [to]
        if pc in self.f.cases:
            return [self.at[pc]] + self.bodies(pc)
        return [self.at[pc], to] if to >= 0 else [self.at[pc]]

    def bodies(self, pc: int) -> list[int]:
        """Where the bodies begin that a method's call leads to by its object's type."""
        out: list[int] = []
        for _, i in self.f.cases.get(pc, []):
            if self.f.regions[i].start not in out:
                out.append(self.f.regions[i].start)
        return out

    def block(self, start: int) -> list[int]:
        """The instructions of a block."""
        out: list[int] = []
        pc = start
        while True:
            out.append(pc)
            nxt = self.at[pc]
            if self.jump(pc) >= 0 or self.f.code[pc] & 255 in LEAVES or nxt < len(self.is_start) and self.is_start[nxt]:
                return out
            pc = nxt
