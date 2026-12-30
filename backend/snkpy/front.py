# SPDX-License-Identifier: MIT
"""The VM's bytecode to MIR, a function at a time, for code whose types are known.

A register's type is found going forward, from the instruction that writes it, the parameters and the
declared variables (mir.md, section 6: T1 to T3). An instruction becomes core MIR, one of the few ops of `ops.py`, or
a call of the runtime: `snk_...`, declared as it is used. What may raise is followed by a test, and an exception leaves
the function: it gives, behind its result, whether it raised. What is not known here is refused (`Refused`).

A function has two forms. The **general** one does every operation on whatever it meets. The **guarded** one only
has the usual case of each: small ints, an index in the list. Where a test fails it leaves: it calls the general form
*from that instruction on*, `f$12`, with what the registers hold there, and gives what that gives. So
leaving is a call like any other, and nothing in MIR or its passes knows of guards.
"""

from __future__ import annotations

from dataclasses import dataclass

from snkbe.cfg import drop_unreached
from snkbe.ir import (
    Block,
    FloatConst,
    Function,
    Generic,
    Inst,
    IntConst,
    Module,
    Operand,
    Target,
    Value,
    type_of,
)
from snkbe.layout import DataLayout
from snkbe.params import reduce_params
from snkbe.table import Table
from snkbe.ty import CODE, DATA, F64, I8, I32, I64, PTR, Type
from snkpy import image as im
from snkpy.image import Func, Image


class Refused(Exception):
    pass


# by runtime/vm/opcodes.def, whose order is the numbers (tests/py_test.py compares them)
NOP, MOV, LOADK, LOADI, LOADNIL, LOADB = range(6)
ADDI, SUBI, MULI, FDIVI, MODI = 8, 9, 10, 11, 12
BAND, BOR, BXOR = 14, 15, 16
NEGI, INVI = 19, 20
ADDF, SUBF, MULF, DIVF = 21, 22, 23, 24
NEGF, I2F = 28, 29
EQI, NEI, LTI, LEI, GTI, GEI = range(31, 37)
EQF, GEF = 37, 42
NOT, JMP, JT, JF, LOOP, CALL = 52, 53, 54, 55, 56, 57
CALLN, RET, RET0, NEW, GETF, SETF, NEWLIST = 59, 60, 61, 62, 63, 64, 65
LGETI, LGETF, LGETB, LGETR, LSETI, LSETF, LSETB, LSETR = range(69, 77)
LAPPENDI, LAPPENDF, LAPPENDB, LAPPENDR, LLEN = range(77, 82)
NEWDICT, DGET, DSET, DIN, DLEN = range(84, 89)
STRLEN = 95
JFEQI, JFGEI, JFEQF, JFGEF, FORLT, FORGT = 127, 132, 133, 138, 139, 140
ONE_MORE = [49, 50, 57, 58, 59, 65, 82, 92, 93, 102, 103, 106, 109, 116, 117, 119, 122, 123, 124, 125, 127, 128, 129, 130]
ONE_MORE += [131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 144, 145, 146, 147, 150, 151, 152]
JUMPS = [JMP, JT, JF, LOOP]
CONDITIONS = ["eq", "ne", "lt", "le", "gt", "ge"]

# what a register holds: a type of the image (its tag first), or one of these
T_INT, T_FLOAT, T_BOOL, T_NONE = [im.INT], [im.FLOAT], [im.BOOL], [im.NONE]
OBJECT = [-1]  # a reference, of what is not known
CLASH = [-2]  # it depends on the way here, so nothing may read it
HEADER = 16  # of an object; its fields are words behind it

Types = dict[int, list[int]]


SAME = [-3]  # what the first operand is
VALUE = [-4]  # a value of the dict that is the first operand
KEY = [-5]


@dataclass
class Native:
    """What a function of the runtime gives: a type, or one of its first operand's (SAME, VALUE, KEY)."""

    result: list[int]
    raises: bool


NATIVES: dict[str, Native] = {
    "list.repeat": Native(SAME, True),
    "dict.get": Native(VALUE, False),
    "dict.next_pos": Native(T_INT, True),
    "dict.item_at": Native(KEY, True),
}


class Front:
    def __init__(self, image: Image, table: Table, func: Func, guarded: bool = False, entry: int = 0) -> None:
        self.image = image
        self.table = table
        self.f = func
        self.int = table.types["py::int"]
        self.ref = table.types["py::ref"]
        self.at: dict[int, int] = {}  # by pc: the next instruction's
        self.before: dict[int, Types] = {}  # what the registers hold before a block, by its pc
        self.live: dict[int, list[bool]] = {}
        self.starts: list[int] = []
        self.regs: Types = {}
        self.env: dict[int, Operand] = {}
        self.fn = Function(func.name if entry < 0 or guarded else f"{func.name}${entry}", [], [], [], "export")
        self.guarded = guarded
        self.entry = max(entry, 0)
        self.whole = entry < 0  # entered as it is called; else at a pc, `regs` being what the registers hold there
        self.live_at: dict[int, list[bool]] = {}  # by instruction
        self.exits: dict[int, tuple[Types, dict[int, Operand]]] = {}  # by pc: what the registers hold where it is left
        self.pc = 0
        self.held: dict[int, Operand] = {}  # what they hold before the instruction at hand
        self.guards = 0
        self.forced = -1  # a test: this guard asks `snk_force` whether to fail
        self.into = Block("", [], [])
        self.count = 0
        self.line = 0
        self.declared: dict[str, Function] = {}  # the runtime's functions used
        self.regs_after: Types = {}  # what they hold behind the instruction at hand

    # ---- the bytecode

    def parts(self, pc: int) -> tuple[int, int, int, int]:
        w = self.f.code[pc]
        return w & 255, w >> 8 & 255, w >> 16 & 255, w >> 24

    def decode(self) -> None:
        pc = 0
        while pc < len(self.f.code):
            op = self.f.code[pc] & 255
            self.at[pc] = pc + (3 if op == 143 else 2 if op in ONE_MORE else 1)
            pc = self.at[pc]
        starts: dict[int, bool] = {self.entry: True}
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
        if op in [RET, RET0]:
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
            op = self.f.code[pc] & 255
            if self.jump(pc) >= 0 or op in [RET, RET0] or self.at[pc] in self.starts:
                return out
            pc = self.at[pc]

    def reads(self, pc: int) -> list[int]:
        op, a, b, c = self.parts(pc)
        if op in [NOP, LOADK, LOADI, LOADNIL, LOADB, JMP, LOOP, RET0, NEW, NEWDICT]:
            return []
        if op in [MOV, NEGI, INVI, NEGF, I2F, NOT, GETF, LLEN, DLEN, STRLEN]:
            return [b]
        if op in [JT, JF, RET]:
            return [a]
        if op in [CALL, CALLN]:
            return list(range(a, a + b))
        if op == NEWLIST:
            return list(range(b, b + c))
        if op == SETF:
            return [a, c]
        if JFEQI <= op <= JFGEF or LAPPENDI <= op <= LAPPENDR:
            return [a, b]
        if op in [FORLT, FORGT, DSET] or LSETI <= op <= LSETR:
            return [a, b, c]
        return [b, c]

    def writes(self, pc: int) -> int:
        op, a, _, _ = self.parts(pc)
        if op in [NOP, JMP, JT, JF, LOOP, RET, RET0, SETF, DSET] or JFEQI <= op <= JFGEF or LSETI <= op <= LAPPENDR:
            return -1
        return a

    def liveness(self) -> None:
        """Which registers are read later, by block."""
        n = self.f.nregs
        for s in self.starts:
            self.live[s] = [False] * n
        changed = True
        while changed:
            changed = False
            for s in reversed(self.starts):
                pcs = self.block(s)
                now = [False] * n
                for to in self.ends(pcs[-1]):
                    now = [now[r] or self.live[to][r] for r in range(n)]
                for pc in reversed(pcs):
                    w = self.writes(pc)
                    if w >= 0:
                        now[w] = False
                    for r in self.reads(pc):
                        now[r] = True
                    self.live_at[pc] = list(now)
                if now != self.live[s]:
                    self.live[s] = now
                    changed = True

    # ---- types

    def typed(self, i: int) -> list[int]:
        return self.image.types[i] if 0 <= i < len(self.image.types) else OBJECT

    def get(self, r: int) -> list[int]:
        if r not in self.regs or self.regs[r] == CLASH:
            raise Refused(f"register {r} is read and has no one type")
        return self.regs[r]

    def set(self, r: int, t: list[int]) -> None:
        # (a variable's register: its declared type says more than "a reference")
        if t[0] == OBJECT[0] and r in self.f.declared:
            t = self.typed(self.f.declared[r])
        self.regs[r] = t

    def joined(self, a: list[int], b: list[int]) -> list[int]:
        if a == b:
            return a
        return OBJECT if self.mir(a) == self.ref and self.mir(b) == self.ref else CLASH

    def mir(self, t: list[int]) -> Type:
        tag = t[0]
        if tag == im.INT:
            return self.int
        if tag == im.FLOAT:
            return F64
        if tag == im.BOOL:
            return I8
        if tag in [im.STR, im.LIST, im.DICT, im.CLASS, im.TUPLE] or t == OBJECT:
            return self.ref
        if t == CLASH:
            return PTR  # (none that a register has)
        raise Refused(f"a type with the tag {tag}")

    def step(self, pc: int) -> None:
        """The type of what an instruction writes."""
        op, a, b, c = self.parts(pc)
        k = self.f.code[pc] >> 16
        if self.writes(pc) < 0:
            return
        if op == MOV:
            if b in self.regs:
                self.set(a, self.regs[b])
            elif a in self.regs:
                del self.regs[a]
        elif op == LOADK:
            x = self.image.constants[k]
            self.set(a, T_FLOAT if isinstance(x, float) else T_INT if isinstance(x, int) else [im.STR])
        elif op == LOADB or op == NOT or EQI <= op <= GEF or op == DIN:
            self.set(a, T_BOOL)
        elif op == LOADNIL:
            self.set(a, T_NONE)
        elif op in [LOADI, LLEN, DLEN, STRLEN, NEGI, INVI, FORLT, FORGT] or op in [ADDI, SUBI, MULI, FDIVI, MODI, BAND, BOR, BXOR]:
            self.set(a, T_INT)
        elif ADDF <= op <= DIVF or op in [NEGF, I2F]:
            self.set(a, T_FLOAT)
        elif op == CALL:
            callee = self.callee(pc)
            self.set(a, self.typed(callee.result))
        elif op == CALLN:
            native = self.native(pc)
            if native.result == SAME:
                self.set(a, self.get(a))
            elif native.result in [VALUE, KEY]:
                d = self.get(a)
                self.set(a, self.typed(d[2 if native.result == VALUE else 1]) if d[0] == im.DICT else OBJECT)
            else:
                self.set(a, native.result)
        elif op == NEW:
            self.set(a, [im.CLASS, k])
        elif op == GETF:
            self.set(a, self.field(b, c))
        elif op in [NEWLIST, NEWDICT]:
            self.set(a, OBJECT)
        elif LGETI <= op <= LGETB:
            self.set(a, [T_INT, T_FLOAT, T_BOOL][op - LGETI])
        elif op == LGETR:
            xs = self.get(b)
            self.set(a, self.typed(xs[1]) if xs[0] == im.LIST else OBJECT)
        elif op == DGET:
            d = self.get(b)
            if d[0] != im.DICT:
                raise Refused("a dict of unknown values")
            self.set(a, self.typed(d[2]))
        else:
            raise Refused(f"the instruction {op}")

    def field(self, r: int, k: int) -> list[int]:
        t = self.get(r)
        if t[0] != im.CLASS:
            raise Refused("a field of an object whose class is not known")
        return self.typed(self.image.classes[self.image.classrefs[t[1]]].fields[k][1])

    def callee(self, pc: int) -> Func:
        name = self.image.funcrefs[self.f.code[pc + 1]]
        if name not in self.image.functions:
            raise Refused(f"a call of {name}")
        return self.image.functions[name]

    def native(self, pc: int) -> Native:
        name = self.image.natives[self.f.code[pc + 1]]
        if name not in NATIVES:
            raise Refused(f"the native {name}, which has no signature")
        return NATIVES[name]

    def types(self) -> None:
        """A walk to a fixed point; a block that no walk meets is not translated."""
        self.before[self.entry] = dict(self.regs)
        todo = [self.entry]
        while todo:
            s = todo.pop()
            self.regs = dict(self.before[s])
            pcs = self.block(s)
            for pc in pcs:
                self.step(pc)
            for to in self.ends(pcs[-1]):
                if to not in self.before:
                    self.before[to] = dict(self.regs)
                    todo.append(to)
                    continue
                have = self.before[to]
                now: Types = {}
                for r in have:
                    if r in self.regs:
                        now[r] = self.joined(have[r], self.regs[r])
                if now != have:
                    self.before[to] = now
                    todo.append(to)

    # ---- MIR

    def fresh(self, t: Type) -> Value:
        self.count += 1
        return Value(f"v{self.count}", t)

    def emit(self, op: str, t: Type | None, args: list[Operand], results: list[Type], pred: str = "") -> list[Value]:
        out = [self.fresh(r) for r in results]
        self.into.insts.append(Inst(op, t, args, out, pred, line=self.line))
        return out

    def op(self, name: str, args: list[Operand], results: list[Type], generics: list[Generic]) -> list[Value]:
        """One of the extension's."""
        out = [self.fresh(r) for r in results]
        self.into.insts.append(Inst(name, None, args, out, generics=generics, line=self.line))
        return out

    def runtime(self, name: str, args: list[Operand], results: list[Type]) -> list[Value]:
        """A call of the runtime; what it does is not known."""
        if name not in self.declared:
            params = [Value(f"p{i}", type_of(args[i])) for i in range(len(args))]
            self.declared[name] = Function(name, params, results, [], "import", "c")
        out = [self.fresh(r) for r in results]
        self.into.insts.append(Inst("call", None, args, out, callee=name, line=self.line))
        return out

    def start(self, name: str, params: list[Value]) -> None:
        self.into = Block(name, params, [])
        self.fn.blocks.append(self.into)

    def leave_if(self, raised: Operand) -> None:
        self.count += 1
        on = f"on{self.count}"
        targets = [Target("raised", []), Target(on, [])]
        self.into.insts.append(Inst("brif", None, [raised], targets=targets, line=self.line))
        self.start(on, [])

    def guard(self, failed: Operand) -> None:
        """Goes on only where it did not fail; else the general form does this instruction and the rest."""
        if self.guards == self.forced:
            force = self.runtime("snk_force", [], [I8])[0]
            failed = self.emit("or", I8, [failed, force], [I8])[0]
        self.guards += 1
        if self.pc not in self.exits:
            live = self.live_at[self.pc]
            regs: Types = {}
            for r in self.regs:
                if live[r] and self.regs[r] not in [CLASH, T_NONE]:
                    regs[r] = self.regs[r]
            self.exits[self.pc] = (regs, dict(self.held))
        on = f"kept{self.guards}"
        targets = [Target(f"exit{self.pc}", []), Target(on, [])]
        self.into.insts.append(Inst("brif", None, [failed], targets=targets, line=self.line))
        self.start(on, [])

    def tried(self, name: str, args: list[Operand], t: Type) -> Operand:
        """An op of ints with one result; the guarded form has only its usual case."""
        home, _, word = name.rpartition("::")
        if not self.guarded:
            return self.op(name, args, [t], [])[0]
        out, failed = self.op(f"{home}::try_{word}", args, [t, I8], [])
        self.guard(failed)
        return out

    def checked(self, name: str, args: list[Operand], t: Type) -> Operand:
        """One that may raise."""
        if self.guarded:
            return self.tried(name, args, t)
        out, raised = self.op(name, args, [t, I8], [])
        self.leave_if(raised)
        return out

    def leave(self) -> None:
        """The blocks behind the guards."""
        for pc in self.exits:
            regs, held = self.exits[pc]
            args = [held[r] for r in regs]
            self.start(f"exit{pc}", [])
            got = [self.fresh(t) for t in self.fn.results]
            self.into.insts.append(Inst("call", None, args, list(got), callee=f"{self.f.name}${pc}"))
            back: list[Operand] = []
            for g in got:
                back.append(g)
            self.into.insts.append(Inst("ret", None, back))

    def read(self, r: int, want: Type) -> Operand:
        have = self.env.get(r)
        if have is None or r not in self.regs or self.regs[r] == CLASH or type_of(have) != want:
            raise Refused(f"register {r} is read as another type than it was written")
        return have

    def small(self, n: int) -> Operand:
        """An int's word."""
        if not -(1 << 62) <= n < 1 << 62:
            raise Refused("a constant that is a large int")
        return self.emit("reinterpret", self.int, [IntConst(I64, 2 * n)], [self.int])[0]

    def zero(self, t: Type) -> Operand:
        if t == F64:
            return FloatConst(F64, 0.0)
        if t == self.int:
            return self.small(0)
        return IntConst(t, 0)

    def results(self, f: Func) -> list[Type]:
        t = self.typed(f.result)
        return [I8] if t == T_NONE else [self.mir(t), I8]

    def edge(self, to: int) -> Target:
        return Target(f"b{to}", [self.env[r] for r in self.passed(to)])

    def passed(self, to: int) -> list[int]:
        """The registers a block has parameters for: `params` finds out later which of them it needs."""
        have = self.before[to]
        return [r for r in range(self.f.nregs) if self.live[to][r] and r in have and have[r] != CLASH and have[r] != T_NONE]

    def compared(self, which: int, x: Operand, y: Operand, floats: bool) -> Operand:
        """`x op y`, op by its place in CONDITIONS."""
        name = CONDITIONS[which]
        if floats:
            return self.emit("fcmp", F64, [x, y], [I8], name)[0]
        if name in ["gt", "le"]:
            x, y = y, x
        c = self.tried("py::int::eq" if which < 2 else "py::int::lt", [x, y], I8)
        if name in ["ne", "le", "ge"]:
            return self.emit("icmp", I8, [c, IntConst(I8, 0)], [I8], "eq")[0]
        return c

    def branch(self, c: Operand, yes: Target, no: Target) -> None:
        self.into.insts.append(Inst("brif", None, [c], targets=[yes, no], line=self.line))

    def item(self, xs: Operand, i: Operand) -> Operand:
        return self.checked("py::list::index", [xs, i], I64)

    def one(self, pc: int) -> None:
        op, a, b, c = self.parts(pc)
        k = self.f.code[pc] >> 16
        nxt = self.at[pc]
        out: Operand | None = None
        if op in [NOP, LOADNIL]:
            pass
        elif op == MOV:
            out = self.env.get(b)
        elif op == LOADK:
            x = self.image.constants[k]
            if isinstance(x, float):
                out = FloatConst(F64, x)
            elif isinstance(x, int):
                out = self.small(x)
            else:
                out = self.runtime("snk_constant", [IntConst(I32, k)], [self.ref])[0]
        elif op == LOADI:
            out = self.small(k - 32768)
        elif op == LOADB:
            out = IntConst(I8, b)
        elif op in [ADDI, SUBI, MULI, BAND, BOR, BXOR]:
            words = {ADDI: "add", SUBI: "sub", MULI: "mul", BAND: "and", BOR: "or", BXOR: "xor"}
            out = self.tried(f"py::int::{words[op]}", [self.read(b, self.int), self.read(c, self.int)], self.int)
        elif op in [NEGI, INVI]:  # 0 - x, and -1 - x
            out = self.tried("py::int::sub", [self.small(0 if op == NEGI else -1), self.read(b, self.int)], self.int)
        elif op == MODI:
            out = self.checked("py::int::mod", [self.read(b, self.int), self.read(c, self.int)], self.int)
        elif op in [ADDF, SUBF, MULF]:
            out = self.emit(["fadd", "fsub", "fmul"][op - ADDF], F64, [self.read(b, F64), self.read(c, F64)], [F64])[0]
        elif op == NEGF:
            out = self.emit("fneg", F64, [self.read(b, F64)], [F64])[0]
        elif op == I2F:
            out = self.checked("py::int::to_f64", [self.read(b, self.int)], F64)
        elif EQI <= op <= GEI:
            out = self.compared(op - EQI, self.read(b, self.int), self.read(c, self.int), False)
        elif EQF <= op <= GEF:
            out = self.compared(op - EQF, self.read(b, F64), self.read(c, F64), True)
        elif op == NOT:
            out = self.emit("icmp", I8, [self.read(b, I8), IntConst(I8, 0)], [I8], "eq")[0]
        elif op in [JMP, LOOP]:
            self.into.insts.append(Inst("br", targets=[self.edge(self.jump(pc))], line=self.line))
        elif op in [JT, JF]:
            to, on = self.edge(self.jump(pc)), self.edge(nxt)
            self.branch(self.read(a, I8), to if op == JT else on, on if op == JT else to)
        elif JFEQI <= op <= JFGEF:
            floats = op >= JFEQF
            t = F64 if floats else self.int
            test = self.compared(op - (JFEQF if floats else JFEQI), self.read(a, t), self.read(b, t), floats)
            self.branch(test, self.edge(nxt), self.edge(self.jump(pc)))
        elif op in [FORLT, FORGT]:
            i = self.tried("py::int::add", [self.read(a, self.int), self.read(c, self.int)], self.int)
            self.env[a] = i
            test = self.compared(2 if op == FORLT else 4, i, self.read(b, self.int), False)
            self.branch(test, self.edge(self.jump(pc)), self.edge(nxt))
            return
        elif op == CALL:
            callee = self.callee(pc)
            args = [self.read(a + j, self.mir(self.typed(callee.params[j]))) for j in range(b)]
            types = self.results(callee)
            got = [self.fresh(t) for t in types]
            self.into.insts.append(Inst("call", None, args, list(got), callee=callee.name, line=self.line))
            self.leave_if(got[-1])
            out = got[0] if len(got) > 1 else None
        elif op == CALLN:
            native = self.native(pc)
            name = "snk_" + self.image.natives[self.f.code[pc + 1]].replace(".", "_")
            gives = self.mir(self.regs_after[a])
            some = [self.env[a + j] for j in range(b)]
            found = self.runtime(name, some, [gives, I8] if native.raises else [gives])
            if native.raises:
                self.leave_if(found[1])
            out = found[0]
        elif op == NEW:
            out = self.runtime("snk_new", [IntConst(I32, k)], [self.ref])[0]
        elif op in [GETF, SETF]:
            t = self.mir(self.field(b if op == GETF else a, c if op == GETF else b))
            p = self.emit("reinterpret", PTR, [self.read(b if op == GETF else a, self.ref)], [PTR])[0]
            at = self.emit("ptradd", PTR, [p, IntConst(I64, HEADER + 8 * (c if op == GETF else b))], [PTR])[0]
            if t == I8:
                raise Refused("a field that is a bool")
            if op == GETF:
                out = self.emit("load", t, [at], [t])[0]
            elif t == F64:
                self.emit("store", t, [self.read(c, t), at], [])
            else:  # (the write barrier; an int may be a large one)
                self.runtime("snk_store_" + ("int" if t == self.int else "ref"), [at, self.read(c, t)], [])
        elif op == NEWLIST:
            kind = self.f.code[pc + 1]
            out = self.runtime("snk_list_new", [IntConst(I32, kind)], [self.ref])[0]
            for j in range(c):
                self.append(out, self.env[b + j])
        elif LAPPENDI <= op <= LAPPENDR:
            self.append(self.read(a, self.ref), self.read(b, [self.int, F64, I8, self.ref][op - LAPPENDI]))
        elif LGETI <= op <= LGETR:
            t = [self.int, F64, I8, self.ref][op - LGETI]
            xs = self.read(b, self.ref)
            out = self.op("py::list::get", [xs, self.item(xs, self.read(c, self.int))], [t], [t])[0]
        elif LSETI <= op <= LSETR:
            t = [self.int, F64, I8, self.ref][op - LSETI]
            xs = self.read(a, self.ref)
            place = self.item(xs, self.read(b, self.int))
            if t in [F64, I8]:
                self.op("py::list::set", [xs, place, self.read(c, t)], [], [t])
            else:
                self.runtime("snk_list_set_" + ("int" if t == self.int else "ref"), [xs, place, self.read(c, t)], [])
        elif op == LLEN:
            out = self.op("py::list::len", [self.read(b, self.ref)], [self.int], [])[0]
        elif op in [DLEN, STRLEN]:
            out = self.runtime("snk_dict_len" if op == DLEN else "snk_str_len", [self.read(b, self.ref)], [self.int])[0]
        elif op == NEWDICT:
            out = self.runtime("snk_dict_new", [IntConst(I32, b)], [self.ref])[0]
        elif op == DSET:
            self.runtime("snk_dict_set", [self.read(a, self.ref), self.env[b], self.env[c]], [])
        elif op == DGET:
            t = self.mir(self.regs_after[a])
            found = self.runtime("snk_dict_item", [self.read(b, self.ref), self.env[c]], [t, I8])
            self.leave_if(found[1])
            out = found[0]
        elif op in [RET, RET0]:
            t2 = self.typed(self.f.result)
            back: list[Operand] = [] if t2 == T_NONE else [self.read(a, self.mir(t2)) if op == RET else self.zero(self.mir(t2))]
            self.into.insts.append(Inst("ret", None, back + [IntConst(I8, 0)], line=self.line))
        else:
            raise Refused(f"the instruction {op}")
        w = self.writes(pc)
        if w >= 0:
            if out is None:
                self.env.pop(w, None)
            else:
                self.env[w] = out

    def append(self, xs: Operand, x: Operand) -> None:
        t = type_of(x)
        kind = "int" if t == self.int else "float" if t == F64 else "bool" if t == I8 else "ref"
        self.runtime(f"snk_list_append_{kind}", [xs, x], [])

    def translate(self) -> Function:
        if self.f.handlers:
            raise Refused("a function with handlers")
        if self.whole:
            for i in range(len(self.f.params)):
                self.regs[i] = self.typed(self.f.params[i])
        first = dict(self.regs)
        self.decode()
        self.liveness()
        self.types()
        fn = self.fn
        fn.results = self.results(self.f)
        self.start("entry", [])
        for r in first:
            p = Value(f"r{r}", self.mir(first[r]))
            fn.params.append(p)
            self.env[r] = p
        if self.guarded:  # (a loop then asks no more whether its bound is small)
            self.regs, self.held = first, dict(self.env)
            for p in fn.params:
                if p.type == self.int and self.live_at[0][int(p.name[1:])]:
                    asked: list[Operand] = [p]
                    self.guard(self.op("py::int::large", asked, [I8], [])[0])
        self.into.insts.append(Inst("br", targets=[self.edge(self.entry)]))
        for s in self.starts:
            if s not in self.before:
                continue
            self.regs = dict(self.before[s])
            self.env = {}
            params: list[Value] = []
            for r in self.passed(s):
                p = Value(f"r{r}_{s}", self.mir(self.regs[r]))
                params.append(p)
                self.env[r] = p
            self.start(f"b{s}", params)
            pcs = self.block(s)
            for pc in pcs:
                self.line = [n for at, n in self.f.lines if at <= pc][-1] if self.f.lines else 0
                was = dict(self.regs)
                self.step(pc)
                self.regs_after, self.regs = self.regs, was
                self.pc, self.held = pc, dict(self.env)
                self.one(pc)
                self.regs = self.regs_after
            if self.jump(pcs[-1]) < 0 and self.f.code[pcs[-1]] & 255 not in [RET, RET0]:
                self.into.insts.append(Inst("br", targets=[self.edge(self.at[pcs[-1]])], line=self.line))
        self.leave()
        self.start("raised", [])
        t = self.typed(self.f.result)
        zeros: list[Operand] = [] if t == T_NONE else [self.zero(self.mir(t))]
        self.into.insts.append(Inst("ret", None, zeros + [IntConst(I8, 1)]))
        drop_unreached(fn)
        reduce_params(fn)
        return fn


def translate(image: Image, table: Table, names: list[str], guarded: bool = False, forced: tuple[str, int] = ("", -1), alone: bool = False) -> Module:
    """These functions and those they call, as one module; guarded ones with the general forms they leave to.
    `alone`: what they call and leave to is only declared."""
    module = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [])
    todo = list(names)
    declared: dict[str, Function] = {}
    done: dict[str, bool] = {}
    while todo:
        name = todo.pop()
        if name in done:
            continue
        done[name] = True
        front = Front(image, table, image.functions[name], guarded, -1)
        if forced[0] == name:
            front.forced = forced[1]
        fronts = [front]
        made = [front.translate()]
        if alone:
            for b in made[0].blocks:
                for inst in b.insts:
                    if inst.op == "call" and not inst.callee.startswith("snk_") and inst.callee != name:
                        params = [Value(f"p{i}", type_of(inst.args[i])) for i in range(len(inst.args))]
                        results = [r.type for r in inst.results]
                        declared[inst.callee] = Function(inst.callee, params, results, [], "import")
        for pc in front.exits if not alone else {}:
            rest = Front(image, table, image.functions[name], False, pc)
            rest.regs = front.exits[pc][0]
            fronts.append(rest)
            made.append(rest.translate())
        for f in fronts:
            for d in f.declared:
                declared[d] = f.declared[d]
        module.functions += made
        for fn in made:
            for b in fn.blocks:
                for inst in b.insts:
                    if inst.callee in image.functions and not alone:
                        todo.append(inst.callee)
    module.functions = list(declared.values()) + module.functions
    return module
