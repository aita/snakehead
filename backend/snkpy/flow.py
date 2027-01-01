# SPDX-License-Identifier: MIT
"""What each register holds, by the bytecode and the image alone: a walk forward, without a run.

A type is one of the image's (its tag first), or REFERENCE (an object, of what is not known in full), UNKNOWN,
or CLASH (it depends on the way here). What a native gives is its signature's (`natives.py`).
"""

from __future__ import annotations

from snkpy import image as im
from snkpy.image import Func, Image
from snkpy.natives import Signature
from snkpy.opcodes import *

T_INT, T_FLOAT, T_BOOL, T_NONE, T_STR = [im.INT], [im.FLOAT], [im.BOOL], [im.NONE], [im.STR]
T_EXC, T_GEN, T_FUNC, T_ANY, T_TYPE = [10], [11], [12], [13], [17]
T_BYTES, T_BYTEARRAY = [20, 0], [20, 1]
REFERENCE = [-1]
CLASH = [-2]
UNKNOWN = [-3]
ANY_LIST = 1 << 31  # in the word of LGETV and LSETV: the list is an Any's, and the rest the item's type
KINDS = [UNKNOWN, T_INT, T_FLOAT, T_BOOL]  # what a list of kind 1, 2, 3 holds

INTS = [LOADI, ADDI, SUBI, MULI, FDIVI, MODI, POWI, BAND, BOR, BXOR, SHL, SHR, NEGI, INVI, LLEN, DLEN, STRLEN, F2I, PARSEI, ABSI]
INTS += [FORLT, FORGT, LGETI]
FLOATS = [ADDF, SUBF, MULF, DIVF, FDIVF, MODF, POWF, NEGF, I2F, DIVI, PARSEF, ABSF, LGETF]
BOOLS = [LOADB, EQI, NEI, LTI, LEI, GTI, GEI, EQF, NEF, LTF, LEF, GTF, GEF, EQS, NES, LTS, LES, GTS, GES, CMPIF, EQT, IS, NOT]
BOOLS += [LIN, DIN, SIN, TRUTH, ISINST, ANYIS, LGETB]
STRS = [SGET, CONCAT, APPEND, STRMUL, SLICE, JOIN, TOSTR, REPR, FIXED, EXCSTR]
NOTHING = [NOP, SETG, JMP, JT, JF, LOOP, RET, RET0, SETF, SETFS, LSET, LAPPEND, LSETI, LSETF, LSETB, LSETR, LAPPENDI, LAPPENDF]
NOTHING += [LAPPENDB, LAPPENDR, LSETV, LAPPENDV, DSET, DDEL, PRINT, RAISE, RERAISE, ECHO, CHECK, NOTNONE, GEN, HALT, SHARE]
NOTHING += [INTO, JFEQI, JFNEI, JFLTI, JFLEI, JFGTI, JFGEI, JFEQF, JFNEF, JFLTF, JFLEF, JFGTF, JFGEF]

Types = dict[int, list[int]]
Shape = tuple[int, ...]


class Flow(Code):
    def __init__(self, image: Image, func: Func, natives: dict[str, Signature]) -> None:
        super().__init__(func)
        self.image = image
        self.natives = natives
        self.walk = image.natives.index("dict.walk") if "dict.walk" in image.natives else -1
        self.before: dict[int, Types] = {}
        self.regs: Types = {}
        self.at_write = False  # the instruction before wrote a register
        self.anys: list[int] = []  # the pcs of constants that are words of Anys, and are read behind a branch

    def typed(self, i: int) -> list[int]:
        return self.image.types[i] if 0 <= i < len(self.image.types) else UNKNOWN

    def get(self, r: int) -> list[int]:
        return self.regs.get(r, UNKNOWN)

    def index_of(self, t: list[int]) -> int:
        return self.image.types.index(t) if t in self.image.types else -1

    def element(self, t: list[int]) -> list[int]:
        """Of a list, a tuple of any length."""
        if t[0] == im.LIST and t[1] >= 0 or t[0] == 14:
            return self.typed(t[1])
        if t[0] == im.LIST and 1 <= t[2] <= 3:
            return KINDS[t[2]]
        return UNKNOWN

    def list_of(self, t: list[int], kind: int) -> list[int]:
        return [im.LIST, self.index_of(t), kind]

    def result(self, pc: int) -> list[int]:
        """The type of what the instruction writes in its first register; [] if it writes none."""
        op, a, b, c = self.parts(pc)
        bx = self.f.code[pc] >> 16
        word = self.f.code[pc + 1] if self.at[pc] > pc + 1 else 0
        if op in NOTHING:
            return []
        if op == LOADI and a in self.rooms(pc):
            return REFERENCE
        if op in INTS or op == ORD:
            return T_BOOL if op == ORD and word >> 29 else T_INT
        if op in FLOATS:
            return T_FLOAT
        if op in BOOLS:
            return T_BOOL
        if op in STRS:
            return T_STR
        if op == MOV:
            return self.get(b)
        if op == LOADNIL:
            return T_NONE
        if op == LOADK:
            x = self.image.constants[bx]
            if bx in self.image.raw:  # (a float, or an Any's word: whoever reads it knows)
                return T_ANY if pc in self.anys else T_FLOAT
            return T_INT if isinstance(x, int) else T_STR if isinstance(x, str) else T_BYTES
        if op == GETG:
            return self.typed(self.image.globals[bx][1])
        if op in [CALL, CALLV]:
            name = self.callee(pc)
            return self.given_by(name) if name in self.image.functions else UNKNOWN
        if op == CALLN:
            return self.of_native(pc, self.image.natives[word], a, b)
        if op == NEW:
            return [im.CLASS, bx]
        if op == NEWEXC:
            return [im.CLASS, word]
        if op in [GETF, GETFC]:
            t = self.get(b)
            fields = self.fields(t)
            return self.typed(fields[c]) if c < len(fields) else UNKNOWN
        if op == NEWLIST:
            return [im.LIST, -1, word]
        if op == NEWDICT:
            return [im.DICT, -1, -1]
        if op == LGETV and word & ANY_LIST:
            return self.typed(word & ~ANY_LIST)  # (an item of an Any, as an int or a float)
        if op in [LGET, LGETR, LGETV]:
            t = self.element(self.get(b))
            # (LGET's list holds Anys, though it was just made and nothing says so yet)
            return REFERENCE if t == UNKNOWN and op == LGETR else T_ANY if t == UNKNOWN and op == LGET else t
        if op == LSLICE:
            return self.get(b)
        if op in [DGET, DKEYS, DVALUES, DITEMS]:
            t = self.get(b)
            if op == DGET:
                return self.typed(t[2]) if t[0] == im.DICT else UNKNOWN
            if op == DITEMS:
                return REFERENCE
            k = (t[1] if op == DKEYS else t[2]) if t[0] == im.DICT else -1
            return [im.LIST, k, c]
        if op == NEWTUP:
            return self.typed(word)
        if op == TGET:
            t = self.get(b)
            # (what was taken apart is a tuple of Anys)
            return T_ANY if t == T_ANY else self.typed(t[1 + c]) if t[0] == im.TUPLE and 1 + c < len(t) else UNKNOWN
        if op == LFIND:
            return T_NONE if word >> 30 == 2 else T_INT
        if op in [FUNC, BIND, BINDV]:
            return T_FUNC
        if op == DYN or op == DYN2:
            return self.of_dynamic(word & 255)
        if op == BOX:
            return T_ANY
        if op in [UNBOX, DYNTO]:
            if op == UNBOX and c & 1:
                return [im.CLASS, word]
            return self.typed(word)
        if op == RESUME:
            t = self.get(b)
            if word & 127 == 5:
                return T_NONE
            return T_ANY if t == T_ANY or word & 127 == 6 else self.typed(t[1]) if t[0] == T_GEN[0] and len(t) > 1 else UNKNOWN
        return UNKNOWN  # YIELD, CALLF, CALLM

    def given_by(self, name: str) -> list[int]:
        """What a call of a function gives: of a generator function a generator, with the type of what it yields."""
        f = self.image.functions[name]
        return [T_GEN[0], f.yields] if f.code[0] & 255 == GEN and f.yields >= 0 else self.typed(f.result)

    def of_dynamic(self, op: int) -> list[int]:
        """(runtime/include/snakehead/dynamic.hpp, Op)"""
        if 13 <= op <= 22 or op == 27:
            return T_BOOL
        return T_INT if op in [28, 31] else T_FLOAT if op == 32 else T_ANY  # (len, int(), float())

    def fields(self, t: list[int]) -> list[int]:
        if t[0] == im.OPT:  # (it was asked whether it is None)
            t = self.typed(t[1])
        if t[0] == im.TUPLE:  # (of one: what holds a variable that a function inside sets too)
            return t[1:]
        if t[0] != im.CLASS or t[1] >= len(self.image.classrefs):
            return []
        name = self.image.classrefs[t[1]]
        # (the last, <attrs>, has another place in a class below: one that the function takes the object for without a word in the image)
        return [f[1] for f in self.image.classes[name].fields if f[0] != "<attrs>"] if name in self.image.classes else []

    def callee(self, pc: int) -> str:
        op, a, _, _ = self.parts(pc)
        word = self.f.code[pc + 1]
        if op == CALL:
            return self.image.funcrefs[word]
        t = self.get(a)
        if t[0] != im.CLASS or t[1] >= len(self.image.classrefs):
            return ""
        name = self.image.classrefs[t[1]]
        table = self.image.classes[name].vtable if name in self.image.classes else []
        return table[word] if word < len(table) else ""

    def constant(self, pc: int, r: int) -> int:
        """The number that a LOADI above in the block has put in a register, or -1."""
        s = [s for s in self.starts if s <= pc][-1]
        found = -1
        for p in self.block(s):
            if p >= pc:
                break
            if self.f.code[p] >> 8 & 255 == r and self.f.code[p] & 255 not in NOTHING:
                found = (self.f.code[p] >> 16) - 32768 if self.f.code[p] & 255 == LOADI else -1
        return found

    def of_native(self, pc: int, name: str, a: int, n: int) -> list[int]:
        sig = self.natives.get(name)
        if sig is None:
            return UNKNOWN
        if name == "dict.walk":  # (it is compared as an int)
            return T_INT
        first = self.get(a) if n else UNKNOWN
        simple = {"i": T_INT, "f": T_FLOAT, "b": T_BOOL, "s": T_STR, "n": T_NONE, "a": T_ANY, "e": T_EXC, "E": T_EXC, "T": T_TYPE}
        lists = {"S": self.list_of(T_STR, 4), "J": self.list_of(T_INT, 1), "F": self.list_of(T_FLOAT, 2), "L": self.list_of(T_ANY, 0)}
        r = sig.result
        if r in simple:
            return simple[r]
        if r in lists:
            return lists[r]
        if r == "M" or r == "A":
            return T_BYTES if r == "M" else T_BYTEARRAY
        if r in ["=", "B"]:
            return first
        if r == "1":
            return self.element(first)
        if r == "w":  # (0, 1, 2: the key, the value, a tuple of a type that follows)
            which = self.constant(pc, a + 2)
            if which == 2:
                return self.typed(self.constant(pc, a + 3))
            r = "k" if which == 0 else "v" if which == 1 else "?"
        if r in ["k", "v"]:
            return self.typed(first[1 if r == "k" else 2]) if first[0] == im.DICT else UNKNOWN
        return REFERENCE if r == "r" else UNKNOWN

    def entry_of(self, t: list[int]) -> tuple[list[int], list[int]]:
        """The types of a dict's keys and values."""
        if t[0] == im.DICT:
            return self.typed(t[1]), self.typed(t[2])
        return (T_ANY, T_ANY) if t == T_ANY else (UNKNOWN, UNKNOWN)

    def joined(self, a: list[int], b: list[int]) -> list[int]:
        if a == b:
            return a
        if a == UNKNOWN or b == UNKNOWN:
            return UNKNOWN
        if a[0] == b[0] and a[0] in [im.LIST, im.DICT]:
            # one that was just made, and one whose type is known
            return a if -1 in b[1:] else b if -1 in a[1:] else REFERENCE
        x, y = self.held_as(a), self.held_as(b)
        if x == 1 and y in [1, 3] or y == 1 and x == 3:
            return REFERENCE
        # (an object's word is what an Any of it is)
        return T_ANY if x == 2 and y in [1, 2, 3] or y == 2 and x in [1, 3] else CLASH

    def held_as(self, t: list[int]) -> int:
        """1: an object's address, or 0; 2: an Any's word; 3: None, which is 0 as either; 0: another."""
        if t[0] == im.OPT:
            return 1 if self.held_as(self.typed(t[1])) == 1 else 2
        if t[0] in [im.STR, im.LIST, im.DICT, im.CLASS, im.TUPLE, 10, 11, 12, 14, 16, 20, -1]:
            return 1
        return 2 if t[0] in [13, 18, 21] else 3 if t[0] == im.NONE else 0

    def step(self, pc: int) -> None:
        op, _, b, c = self.parts(pc)
        if op == YIELD:  # (what is sent to it, in b)
            if c:
                self.regs[b] = self.typed(self.f.type_at(pc, b)) if self.f.type_at(pc, b) >= 0 else T_ANY if c == 2 else UNKNOWN
            return
        if op == SHARE or op == APPEND:
            self.regs[self.beside(pc)[0]] = REFERENCE
        t = self.result(pc)
        if not t:
            return
        if op == CALLN and self.f.code[pc + 1] == self.walk:
            a = self.f.code[pc] >> 8 & 255
            key, value = self.entry_of(self.get(a + 4))
            self.regs[a + 1] = self.regs[a + 2] = T_INT
            self.regs[a + 5], self.regs[a + 6] = key, value
        a = self.f.code[pc] >> 8 & 255
        declared = self.f.type_at(pc, a)
        if declared >= 0 and (t[0] != T_GEN[0] or self.typed(declared) != T_GEN):  # a variable's register (the image does not say what a generator yields)
            t = self.typed(declared)
        self.regs[a] = t
        if self.f.code[pc] & 255 == RESUME and self.f.code[pc + 1] & 127 in [1, 6, 7]:
            self.regs[a + 1] = T_BOOL

    def run(self) -> None:
        self.decode()
        self.regs = {}
        for i in range(len(self.f.params)):
            self.regs[i] = self.typed(self.f.params[i])
        first = dict(self.regs)
        for r in self.f.declared:
            first[r] = self.typed(self.f.declared[r])
        self.before = {0: dict(first)}
        todo = [0]
        while todo:
            s = todo.pop()
            self.enter(s)
            pcs = self.block(s)
            was = self.regs
            for pc in pcs:
                if pc in self.f.cases:
                    was = dict(self.regs)
                for h in self.f.handlers:
                    # (what raises has written nothing: a handler is reached with what was there before any of its instructions)
                    if h.start <= pc < h.end and (pc == s or pc == h.start or self.at_write):
                        regs = dict(self.regs)
                        if h.register != im.DROPPED:
                            regs[h.register] = T_EXC
                        if self.reach(h.target, regs):
                            todo.append(h.target)
                self.at_write = self.f.code[pc] & 255 not in NOTHING
                self.step(pc)
            bodies = self.bodies(pcs[-1])
            for to in self.ends(pcs[-1]):
                if self.reach(to, was if to in bodies else self.regs):
                    todo.append(to)

    def enter(self, s: int) -> None:
        """What the registers hold where a block begins."""
        self.regs = dict(self.before[s])
        i = self.f.region(s) if self.f.regions else -1
        if i >= 0 and self.f.regions[i].start == s:
            x = self.f.regions[i]
            self.regs = {r: self.regs[r] for r in self.regs if r < x.shift + len(x.params)}
            for k in range(len(x.params)):
                if x.params[k] >= 0:
                    self.regs[x.shift + k] = self.typed(x.params[k])

    def reach(self, to: int, regs: Types) -> bool:
        """The block is reached with these: whether that changes what is known there."""
        if to not in self.before:
            self.before[to] = dict(regs)
            return True
        have = self.before[to]
        now: Types = {}
        for r in have:
            if r in regs:
                now[r] = self.joined(have[r], regs[r])
        if now == have:
            return False
        self.before[to] = now
        return True


def grade(t: list[int]) -> str:
    """How much is known: "exact", "reference" or "unknown"."""
    if t in [UNKNOWN, CLASH]:
        return "unknown"
    if t in [REFERENCE, T_GEN, T_FUNC, T_EXC] or t[0] in [im.LIST, im.DICT] and -1 in t[1:]:
        return "reference"
    return "exact"
