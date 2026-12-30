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

**An `Any`** is one word in the general form. The guarded one takes it to be of the type that a run recorded there (`seen`),
tests that once, and holds what is in it: the rest is typed code. It becomes an `Any` again where the code is
left, or where ways of different types meet. A block has a version for each set of types it is reached with,
up to VERSIONS (one, where nothing was recorded); so a loop whose variable starts as an int and goes on as a float is there twice.
"""

from __future__ import annotations

from dataclasses import dataclass

from snkbe.bits import bits_float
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
from snkpy.flow import T_EXC, T_FUNC, T_GEN, T_TYPE, UNKNOWN, Flow
from snkpy.image import Func, Image
from snkpy.natives import Signature, passed
from snkpy.opcodes import *


class Refused(Exception):
    pass


# dynamic operations (runtime/include/snakehead/dynamic.hpp, Op); `a += b` is 50 and up, in the same order
D_ADD, D_SUB, D_MUL, D_TRUEDIV, D_FLOORDIV, D_MOD, D_EQ, D_GE, D_LEN, D_ITEM, D_BUILTIN, D_IADD = 0, 1, 2, 4, 5, 6, 13, 18, 28, 38, 49, 50
VERSIONS = 4  # of a block in the guarded form, one for each set of types
CONDITIONS = ["eq", "ne", "lt", "le", "gt", "ge"]

# what a register holds: a type of the image (its tag first), or one of these
T_INT, T_FLOAT, T_BOOL, T_NONE = [im.INT], [im.FLOAT], [im.BOOL], [im.NONE]
T_ANY = [13]
REFERENCES = [im.STR, im.LIST, im.DICT, im.CLASS, im.TUPLE, 10, 11, 12, 14, 16, 20]
OBJECT = [-1]  # a reference, of what is not known
CLASH = [-2]  # it depends on the way here, so nothing may read it
LIST_OF_ANYS = 100  # the first word of a list whose items are Anys (the tests' runtime writes it; the VM has a type's address)
HEADER = 16  # of an object; its fields are words behind it

Types = dict[int, list[int]]


# Instructions that become one call of the runtime with their operands: its name, and what else it is told (the word
# behind the instruction, or its field C)
PLAIN: dict[int, tuple[str, str]] = {
    SGET: ("str_item", ""), CONCAT: ("str_add", ""), STRMUL: ("str_mul", ""), SLICE: ("str_slice", ""), SIN: ("str_in", ""),
    JOIN: ("str_join", ""), TOSTR: ("str_of", "word"), REPR: ("repr_of", "word"), FIXED: ("str_fixed", "c"), EXCSTR: ("exc_str", ""),
    EQS: ("str_eq", ""), NES: ("str_ne", ""), LTS: ("str_lt", ""), LES: ("str_le", ""), GTS: ("str_gt", ""), GES: ("str_ge", ""),
    EQT: ("eq", "word"), LIN: ("list_in", "word"), DIN: ("dict_in", ""), DDEL: ("dict_del", ""), LSLICE: ("list_slice", ""),
    DKEYS: ("dict_keys", "c"), DVALUES: ("dict_values", "c"), DITEMS: ("dict_items", "word"), NEWTUP: ("tuple_new", "word"),
    TGET: ("tuple_item", "c"), TRUTH: ("truth", "word"), ISINST: ("isinstance", "word"), F2I: ("float_to_int", ""),
    PARSEI: ("int_of_str", ""), PARSEF: ("float_of_str", ""), ABSI: ("int_abs", ""), DIVI: ("int_div", ""), POWI: ("int_pow", ""),
    SHL: ("int_shl", ""), SHR: ("int_shr", ""), FDIVF: ("float_floordiv", ""), MODF: ("float_mod", ""), POWF: ("float_pow", ""),
    ORD: ("order", "word"), PRINT: ("print", "c"), NOTNONE: ("not_none", "word"), CHECK: ("check", "c"),
}  # fmt: skip


class Front(Code):
    def __init__(self, image: Image, table: Table, func: Func, guarded: bool = False, entry: int = 0) -> None:
        self.flow = Flow(image, func, image.signatures)  # what the instructions that are the same for both forms give
        self.image = image
        self.table = table
        super().__init__(func, entry)
        self.int = table.types["py::int"]
        self.ref = table.types["py::ref"]
        self.any = table.types["py::any"]
        self.before: dict[int, list[Types]] = {}  # what the registers hold before a block, by its pc: each version
        self.plain: dict[int, Types] = {}  # the general form's types, by instruction
        self.seen: dict[int, list[str]] = {}  # by pc and operand: the kinds of value a run recorded
        self.recording = -1  # the function's number, where the general form records
        self.live: dict[int, list[bool]] = {}
        self.regs: Types = {}
        self.env: dict[int, Operand] = {}
        self.fn = Function(func.name if entry < 0 or guarded else f"{func.name}${entry}", [], [], [], "export")
        self.guarded = guarded
        self.whole = entry < 0  # entered as it is called; else at a pc, `regs` being what the registers hold there
        self.live_at: dict[int, list[bool]] = {}  # by instruction
        # what the registers hold where it is left, by the way out: the pc, types there and here, values
        self.exits: dict[str, tuple[int, Types, Types, dict[int, Operand]]] = {}
        self.left: dict[int, Types] = {}  # by pc: the parameters of the general form from there
        self.version = ""
        self.held_types: Types = {}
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

    def reads(self, pc: int) -> list[int]:
        op, a, b, c = self.parts(pc)
        if op in [NOP, LOADK, LOADI, LOADNIL, LOADB, JMP, LOOP, RET0, NEW, NEWDICT, GETG]:
            return []
        if op == NEWEXC:
            return [b] if c else []
        if op in [MOV, NEGI, INVI, NEGF, I2F, NOT, GETF, LLEN, DLEN, STRLEN, BOX, ANYIS, UNBOX, TOSTR, REPR, FIXED, EXCSTR, DKEYS]:
            return [b]
        if op in [DVALUES, DITEMS, TGET, TRUTH, ISINST, F2I, PARSEI, PARSEF, ABSI, ABSF]:
            return [b]
        if op in [JT, JF, RET, SETG, NOTNONE, RAISE]:
            return [a]
        if op in [CALL, CALLN, PRINT]:
            return list(range(a, a + b))
        if op in [NEWLIST, DYN, JOIN, NEWTUP]:
            return list(range(b, b + c))
        if op in [SLICE, LSLICE]:
            return [b, c, c + 1]
        if op == CHECK:
            return [a, b] if c else [a]
        if op == SETF:
            return [a, c]
        if JFEQI <= op <= JFGEF or LAPPENDI <= op <= LAPPENDR or op == DDEL:
            return [a, b]
        if op in [FORLT, FORGT, DSET] or LSETI <= op <= LSETR:
            return [a, b, c]
        return [b, c]

    def writes(self, pc: int) -> int:
        op, a, _, _ = self.parts(pc)
        if op in [NOP, JMP, JT, JF, LOOP, RET, RET0, SETF, DSET, SETG, DDEL, PRINT, NOTNONE, CHECK, RAISE] or JFEQI <= op <= JFGEF or LSETI <= op <= LAPPENDR:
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

    def joined(self, a: list[int], b: list[int], plain: list[int]) -> list[int]:
        if a == b:
            return a
        if plain == T_ANY:
            return T_ANY
        if T_NONE in [a, b]:
            other = b if a == T_NONE else a
            return OBJECT if self.mir(other) == self.ref else CLASH
        return OBJECT if self.mir(a) == self.ref and self.mir(b) == self.ref else CLASH

    def mir(self, t: list[int]) -> Type:
        tag = t[0]
        if tag == im.INT:
            return self.int
        if tag == im.FLOAT:
            return F64
        if tag == im.BOOL:
            return I8
        if tag in REFERENCES or t == OBJECT:
            return self.ref
        if tag == 15:  # an Enum's member: its place
            return self.int
        if tag == im.OPT:  # None is no object, and beside a number it makes an Any
            return self.ref if self.mir(self.typed(t[1])) == self.ref else self.any
        if tag in [13, 18, 21]:  # (an Any, one of known members, a union)
            return self.any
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
            if k in self.image.raw and self.wants_any(pc):
                self.set(a, self.inside(self.image.raw[k])[0] if self.guarded else T_ANY)
            else:
                self.set(a, T_FLOAT if isinstance(x, float) else T_INT if isinstance(x, int) else [im.STR])
        elif op in [LOADB, NOT, DIN, CMPIF] or EQI <= op <= GEF:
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
            self.native(pc)
            self.set(a, self.given(pc))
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
        elif op == BOX:
            t = self.get(b)
            self.set(a, t if self.guarded and t in [T_INT, T_FLOAT, T_BOOL] else T_ANY)
        elif op == UNBOX:
            self.refine(pc, 0, b)
            if c & 1:
                raise Refused("an Any as an object of a class")
            self.set(a, self.typed(self.f.code[pc + 1]))
        elif op == ANYIS:
            self.refine(pc, 0, b)
            self.set(a, T_BOOL)
        elif op == DYN:
            what = self.f.code[pc + 1] & 255
            if what not in [D_LEN, D_BUILTIN]:
                raise Refused(f"the dynamic operation {what}")
            if what == D_LEN:
                self.refine(pc, 0, b)
            self.set(a, T_INT if what == D_LEN else T_ANY)
        elif op == DYN2:
            self.refine(pc, 0, b)
            self.refine(pc, 1, c)
            self.set(a, self.dynamic(self.dynamic_op(pc), self.get(b), self.get(c)))
        elif op in PLAIN or op in [GETG, ABSF, IS, NEWEXC]:
            for r in self.reads(pc):
                self.get(r)
            self.set(a, self.given(pc))
        else:
            raise Refused(f"the instruction {op}")

    def given(self, pc: int) -> list[int]:
        """The type of a result that does not depend on the form."""
        self.flow.regs = self.regs
        t = self.flow.result(pc)
        if t in [UNKNOWN, T_TYPE]:
            raise Refused(f"a result of a type that is not known ({self.parts(pc)[0]})")
        return t

    # ---- Anys

    def dynamic_op(self, pc: int) -> int:
        w = self.f.code[pc + 1]
        if w >> 8:
            raise Refused("a dynamic operation with a name")
        return w - D_IADD if w >= D_IADD else w

    def dynamic(self, what: int, x: list[int], y: list[int]) -> list[int]:
        """The type of what a dynamic operation gives; an Any but where both operands are known."""
        if D_EQ <= what <= D_GE:
            return T_BOOL
        both = x == T_INT and y == T_INT
        if self.numbers(x, y):
            if what in [D_ADD, D_SUB, D_MUL]:
                return T_INT if both else T_FLOAT
            if what == D_TRUEDIV:
                return T_FLOAT
            if what in [D_FLOORDIV, D_MOD] and both:
                return T_INT
        return T_ANY

    def numbers(self, x: list[int], y: list[int]) -> bool:
        return self.guarded and x in [T_INT, T_FLOAT] and y in [T_INT, T_FLOAT]

    def expected(self, pc: int, which: int) -> list[int]:
        """The type that an operand is taken to be of."""
        kinds = self.seen.get(4 * pc + which, [])
        if not self.guarded or len(kinds) != 1:
            return T_ANY
        if kinds[0] == "list":
            return [im.LIST, self.image.types.index(T_ANY), 0]
        return T_INT if kinds[0] == "int" else T_FLOAT if kinds[0] == "float" else T_ANY

    def refine(self, pc: int, which: int, r: int) -> None:
        if self.get(r) == T_ANY:
            self.regs[r] = self.expected(pc, which)

    def opened(self, pc: int, which: int, r: int) -> tuple[list[int], Operand]:
        """The operand in register r, tested to be what it is taken for if it is an Any."""
        t = self.get(r)
        x = self.have(r)
        if t != T_ANY:
            return t, x
        if self.recording >= 0:
            self.runtime("snk_record", [IntConst(I64, self.recording << 32 | 4 * pc + which), x], [])
        want = self.expected(pc, which)
        if want == T_ANY:
            return t, x
        if want[0] == im.LIST:
            out, no = self.op("py::any::try_object", [x], [self.ref, I8], [LIST_OF_ANYS])
        elif want == T_INT:
            out, no = self.op("py::any::try_int", [x], [self.int, I8], [])
        else:
            out, no = self.op("py::any::try_float", [x], [F64, I8], [])
        self.guard(no)
        self.regs[r] = want
        self.env[r] = out
        return want, out

    def convert(self, x: Operand, t: list[int], to: list[int]) -> Operand:
        """A value as another block or the general form holds it."""
        if to != T_ANY or t == T_ANY:
            if self.mir(t) != self.mir(to):
                raise Refused("a value of another type than is wanted")
            return x
        name = "int" if t == T_INT else "float" if t == T_FLOAT else "bool" if t == T_BOOL else "object"
        return self.op(f"py::any::of_{name}", [x], [self.any], [])[0]

    def have(self, r: int) -> Operand:
        x = self.env.get(r)
        if x is None:
            raise Refused(f"register {r} is read and holds nothing")
        return x

    def value(self, r: int, to: list[int]) -> Operand:
        """What register r holds, as something of type `to`."""
        if self.get(r) != T_NONE:
            return self.convert(self.have(r), self.get(r), to)
        if to != T_NONE and self.mir(to) not in [self.ref, self.any]:
            raise Refused("None as a number")
        return self.zero(self.ref if to == T_NONE else self.mir(to))

    def inside(self, bits: int) -> tuple[list[int], int]:
        """What an Any's word that is a constant holds: an int's value, or a float's bits."""
        w = bits & (1 << 64) - 1
        if w >> 48 == 0xFFFF:
            n = w & (1 << 48) - 1
            return T_INT, n - (1 << 48) if n >> 47 else n
        if w >= 1 << 49:
            n = w - (1 << 49)
            return T_FLOAT, n - (1 << 64) if n >> 63 else n
        return T_ANY, bits

    def wants_any(self, pc: int) -> bool:
        """Whether a constant without a type of its own (a float's bits, or an Any's word) is read as an Any."""
        r = self.f.code[pc] >> 8 & 255
        while True:
            pc = self.at[pc]
            if pc >= len(self.f.code):
                return False
            op, a, _, _ = self.parts(pc)
            if r in self.reads(pc):
                if op == MOV:
                    return a in self.f.declared and self.typed(self.f.declared[a]) == T_ANY
                if op == RET:
                    return self.typed(self.f.result) == T_ANY
                return op in [DYN, DYN2, UNBOX, ANYIS]
            if self.jump(pc) >= 0 or self.writes(pc) == r:
                return r in self.f.declared and self.typed(self.f.declared[r]) == T_ANY

    def number(self, t: list[int], x: Operand, exact: bool) -> Operand:
        """An int or a float as a float; `exact`: for a comparison."""
        if t == T_FLOAT:
            return x
        out, no = self.op("py::int::try_exact" if exact else "py::int::try_to_f64", [x], [F64, I8], [])
        self.guard(no)
        return out

    def two(self, pc: int, b: int, c: int) -> Operand:
        """DYN2."""
        what = self.dynamic_op(pc)
        t, x = self.opened(pc, 0, b)
        u, y = self.opened(pc, 1, c)
        if self.numbers(t, u):
            both = t == T_INT and u == T_INT
            if D_EQ <= what <= D_GE:
                if both:
                    return self.compared(what - D_EQ, x, y, False)
                return self.compared(what - D_EQ, self.number(t, x, True), self.number(u, y, True), True)
            if both and what in [D_ADD, D_SUB, D_MUL, D_FLOORDIV, D_MOD]:
                words = {D_ADD: "add", D_SUB: "sub", D_MUL: "mul", D_FLOORDIV: "floordiv", D_MOD: "mod"}
                return self.tried(f"py::int::{words[what]}", [x, y], self.int)
            if what in [D_ADD, D_SUB, D_MUL]:
                name = {D_ADD: "fadd", D_SUB: "fsub", D_MUL: "fmul"}[what]
                return self.emit(name, F64, [self.number(t, x, False), self.number(u, y, False)], [F64])[0]
            if what == D_TRUEDIV:  # (of two ints too: rounded once, as both are exact)
                return self.checked("py::float::div", [self.number(t, x, both), self.number(u, y, both)], F64)
        if what == D_ITEM and t[0] == im.LIST and u == T_INT:
            return self.op("py::list::get", [x, self.item(x, y)], [self.any], [self.any])[0]
        x, y = self.convert(x, t, T_ANY), self.convert(y, u, T_ANY)
        if D_EQ <= what <= D_GE:
            out, raised = self.op(f"py::any::{CONDITIONS[what - D_EQ]}", [x, y], [I8, I8], [])
        elif what in [D_ADD, D_SUB, D_MUL]:
            word = {D_ADD: "add", D_SUB: "sub", D_MUL: "mul"}[what]
            out, raised = self.op(f"py::any::{word}", [x, y], [self.any, I8], [])
        else:
            out, raised = self.runtime("snk_dyn", [IntConst(I32, what), x, y], [self.any, I8])
        self.leave_if(raised)
        return out

    def field(self, r: int, k: int) -> list[int]:
        t = self.get(r)
        if t[0] == im.OPT:  # (it was asked whether it is None, or this raises)
            t = self.typed(t[1])
        fields = self.flow.fields(t)
        if k >= len(fields):
            raise Refused("a field of an object whose class is not known")
        return self.typed(fields[k])

    def callee(self, pc: int) -> Func:
        name = self.image.funcrefs[self.f.code[pc + 1]]
        if name not in self.image.functions:
            raise Refused(f"a call of {name}")
        return self.image.functions[name]

    def native(self, pc: int) -> Signature:
        name = self.image.natives[self.f.code[pc + 1]]
        if name not in self.flow.natives:
            raise Refused(f"the native {name}, which has no signature")
        return self.flow.natives[name]

    def types(self) -> None:
        """A walk to a fixed point; a block that no walk meets is not translated."""
        self.before = {self.entry: [dict(self.regs)]}
        todo = [(self.entry, 0)]
        while todo:
            s, v = todo.pop()
            self.regs = dict(self.before[s][v])
            pcs = self.block(s)
            for pc in pcs:
                if not self.guarded:
                    self.plain[pc] = dict(self.regs)
                self.step(pc)
            after = self.regs
            for to in self.ends(pcs[-1]):
                k = self.reach(to, after)
                if k >= 0:
                    todo.append((to, k))

    def wanted(self, to: int, regs: Types) -> Types:
        """Of what the registers hold, what a block reads."""
        out: Types = {}
        for r in range(self.f.nregs):
            if self.live[to][r] and r in regs and regs[r] != CLASH:
                out[r] = regs[r]
        return out

    def reach(self, to: int, regs: Types) -> int:
        """The block is reached with these types: which version has to be looked at (again); -1: none."""
        want = self.wanted(to, regs)
        have = self.before.setdefault(to, [])
        if want in have:
            return -1
        if len(have) < (VERSIONS if self.seen else 1):
            have.append(want)
            return len(have) - 1
        old = have[-1]
        now: Types = {}
        for r in old:
            if r in want:
                t = self.joined(old[r], want[r], self.plain.get(to, {}).get(r, CLASH))
                if t != CLASH:
                    now[r] = t
        if now == old:
            return -1
        have[-1] = now
        return len(have) - 1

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

    def address(self, r: int) -> Operand:
        """Where the object is that register r holds."""
        if self.get(r) == T_NONE:
            return IntConst(PTR, 0)
        return self.emit("reinterpret", PTR, [self.read(r, self.ref)], [PTR])[0]

    def runtime(self, name: str, args: list[Operand], results: list[Type], effects: list[str] | None = None) -> list[Value]:
        """A call of the runtime; `effects`: what it may do, or None for anything."""
        # (one that takes several types has a declaration, and a name, for each)
        params = [Value(f"p{i}", type_of(args[i])) for i in range(len(args))]
        base = name
        k = 1
        while name in self.declared and self.declared[name].sig() != Function("", params, results, []).sig():
            k += 1
            name = f"{base}_{k}"
        if name not in self.declared:
            attrs = [] if effects is None else effects if effects else ["pure"]
            self.declared[name] = Function(name, params, results, [], "import", "c", list(attrs))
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
        way = f"exit{self.pc}{self.version}"
        if way not in self.exits:
            live = self.live_at[self.pc]
            regs: Types = {}
            for r in range(self.f.nregs):
                if live[r] and self.plain[self.pc].get(r, CLASH) not in [CLASH, T_NONE]:
                    regs[r] = self.plain[self.pc][r]
            self.exits[way] = (self.pc, regs, self.held_types, dict(self.held))
            self.left[self.pc] = regs
        on = f"kept{self.guards}"
        targets = [Target(way, []), Target(on, [])]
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
        for way in self.exits:
            pc, regs, types, held = self.exits[way]
            self.start(way, [])
            args = [self.convert(held[r], types[r], regs[r]) for r in regs]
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
        if t == self.any:
            return self.emit("reinterpret", t, [IntConst(I64, 0)], [t])[0]
        return IntConst(t, 0)

    def results(self, f: Func) -> list[Type]:
        t = self.typed(f.result)
        return [I8] if t == T_NONE else [self.mir(t), I8]

    def edge(self, to: int) -> Target:
        before, self.regs = self.regs, self.regs_after
        want = self.wanted(to, self.regs_after)
        have = self.before[to]
        k = have.index(want) if want in have else len(have) - 1
        args: list[Operand] = []
        for r in self.passed(to, k):
            args.append(self.value(r, have[k][r]))
        self.regs = before
        return Target(self.label(to, k), args)

    def label(self, to: int, k: int) -> str:
        return f"b{to}_{k}" if k else f"b{to}"

    def passed(self, to: int, k: int) -> list[int]:
        """The registers a block has parameters for: `params` finds out later which of them it needs."""
        have = self.before[to][k]
        return [r for r in have if have[r] != T_NONE]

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
            if self.regs_after[a] == T_ANY:
                out = self.emit("reinterpret", self.any, [IntConst(I64, self.image.raw[k])], [self.any])[0]
            elif k in self.image.raw and self.guarded and self.wants_any(pc):
                held, n = self.inside(self.image.raw[k])
                out = self.small(n) if held == T_INT else FloatConst(F64, bits_float(n, 64))
            elif isinstance(x, float):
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
        elif op == FDIVI:
            out = self.checked("py::int::floordiv", [self.read(b, self.int), self.read(c, self.int)], self.int)
        elif op == MODI:
            out = self.checked("py::int::mod", [self.read(b, self.int), self.read(c, self.int)], self.int)
        elif op in [ADDF, SUBF, MULF]:
            out = self.emit(["fadd", "fsub", "fmul"][op - ADDF], F64, [self.read(b, F64), self.read(c, F64)], [F64])[0]
        elif op == DIVF:
            out = self.checked("py::float::div", [self.read(b, F64), self.read(c, F64)], F64)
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
            kind = F64 if floats else self.int
            test = self.compared(op - (JFEQF if floats else JFEQI), self.read(a, kind), self.read(b, kind), floats)
            self.branch(test, self.edge(nxt), self.edge(self.jump(pc)))
        elif op in [FORLT, FORGT]:
            i = self.tried("py::int::add", [self.read(a, self.int), self.read(c, self.int)], self.int)
            self.env[a] = i
            test = self.compared(2 if op == FORLT else 4, i, self.read(b, self.int), False)
            self.branch(test, self.edge(self.jump(pc)), self.edge(nxt))
            return
        elif op == CALL:
            callee = self.callee(pc)
            args: list[Operand] = []
            for j in range(b):
                args.append(self.value(a + j, self.typed(callee.params[j])))
            types = self.results(callee)
            got = [self.fresh(t) for t in types]
            self.into.insts.append(Inst("call", None, args, list(got), callee=callee.name, line=self.line))
            self.leave_if(got[-1])
            out = got[0] if len(got) > 1 else None
        elif op == CALLN:
            native = self.native(pc)
            name = "snk_" + self.image.natives[self.f.code[pc + 1]].replace(".", "_").replace("sys:$", "sys_").replace("sys:", "")
            raises = native.effects is None or "raises" in native.effects
            some: list[Operand] = []
            for j in range(b):
                held = self.get(a + j)
                some.append(self.value(a + j, T_ANY if passed(native.params, j) == "a" and held not in [T_INT, T_BOOL] else held))
            gives = [] if self.regs_after[a] == T_NONE else [self.mir(self.regs_after[a])]
            found = self.runtime(name, some, gives + ([I8] if raises else []), native.effects)
            if raises:
                self.leave_if(found[-1])
            out = found[0] if gives else None
        elif op == NEW:
            out = self.runtime("snk_new", [IntConst(I32, k)], [self.ref])[0]
        elif op in [GETF, SETF]:
            ft = self.mir(self.field(b if op == GETF else a, c if op == GETF else b))
            p = self.emit("reinterpret", PTR, [self.read(b if op == GETF else a, self.ref)], [PTR])[0]
            at = self.emit("ptradd", PTR, [p, IntConst(I64, HEADER + 8 * (c if op == GETF else b))], [PTR])[0]
            if ft == I8:  # (the word of 0 or 1)
                if op == GETF:
                    out = self.emit("icmp", I64, [self.emit("load", I64, [at], [I64])[0], IntConst(I64, 0)], [I8], "ne")[0]
                else:
                    self.emit("store", I64, [self.emit("select", I64, [self.read(c, I8), IntConst(I64, 2), IntConst(I64, 0)], [I64])[0], at], [])
            elif op == GETF:
                out = self.emit("load", ft, [at], [ft])[0]
            elif ft == F64:
                self.emit("store", ft, [self.read(c, ft), at], [])
            else:  # (the write barrier; an int may be a large one)
                self.runtime("snk_store_" + ("int" if ft == self.int else "ref"), [at, self.read(c, ft)], [])
        elif op == NEWLIST:
            of_kind = self.f.code[pc + 1]
            out = self.runtime("snk_list_new", [IntConst(I32, of_kind)], [self.ref])[0]
            for j in range(c):
                self.append(out, self.have(b + j))
        elif LAPPENDI <= op <= LAPPENDR:
            self.append(self.read(a, self.ref), self.read(b, [self.int, F64, I8, self.ref][op - LAPPENDI]))
        elif LGETI <= op <= LGETR:
            et = [self.int, F64, I8, self.ref][op - LGETI]
            xs = self.read(b, self.ref)
            out = self.op("py::list::get", [xs, self.item(xs, self.read(c, self.int))], [et], [et])[0]
        elif LSETI <= op <= LSETR:
            et = [self.int, F64, I8, self.ref][op - LSETI]
            xs = self.read(a, self.ref)
            place = self.item(xs, self.read(b, self.int))
            if et in [F64, I8]:
                self.op("py::list::set", [xs, place, self.read(c, et)], [], [et])
            else:
                self.runtime("snk_list_set_" + ("int" if et == self.int else "ref"), [xs, place, self.read(c, et)], [])
        elif op == LLEN:
            out = self.op("py::list::len", [self.read(b, self.ref)], [self.int], [])[0]
        elif op in [DLEN, STRLEN]:
            out = self.runtime("snk_dict_len" if op == DLEN else "snk_str_len", [self.read(b, self.ref)], [self.int])[0]
        elif op == NEWDICT:
            out = self.runtime("snk_dict_new", [IntConst(I32, b)], [self.ref])[0]
        elif op == DSET:
            self.runtime("snk_dict_set", [self.read(a, self.ref), self.have(b), self.have(c)], [])
        elif op == DGET:
            vt = self.mir(self.regs_after[a])
            found = self.runtime("snk_dict_item", [self.read(b, self.ref), self.have(c)], [vt, I8])
            self.leave_if(found[1])
            out = found[0]
        elif op in [RET, RET0]:
            t2 = self.typed(self.f.result)
            back: list[Operand] = []
            if t2 != T_NONE:
                back.append(self.value(a, t2) if op == RET else self.zero(self.mir(t2)))
            self.into.insts.append(Inst("ret", None, back + [IntConst(I8, 0)], line=self.line))
        elif op == BOX:
            out = self.value(b, self.regs_after[a])
        elif op == UNBOX:
            t, x1 = self.opened(pc, 0, b)
            to2 = self.regs_after[a]
            if t == T_ANY:
                if to2 not in [T_INT, T_FLOAT]:
                    raise Refused("an Any as another type")
                word = "int" if to2 == T_INT else "float"
                out, raised = self.op(f"py::any::to_{word}", [x1], [self.mir(to2), I8], [])
                self.leave_if(raised)
            elif t == to2:
                out = x1
            else:  # (it raises, or an int is taken for a float: as the general form does it)
                self.guard(IntConst(I8, 1))
                out = self.zero(self.mir(to2))
        elif op == ANYIS:
            t, x1 = self.opened(pc, 0, b)
            if c or self.typed(self.f.code[pc + 1]) != T_FLOAT:
                raise Refused("a test for another type than float")
            if t == T_ANY:
                _, no = self.op("py::any::try_float", [x1], [F64, I8], [])
                out = self.emit("icmp", I8, [no, IntConst(I8, 0)], [I8], "eq")[0]
            else:
                out = IntConst(I8, 1 if t == T_FLOAT else 0)
        elif op == CMPIF:
            w1 = self.f.code[pc + 1]
            if w1 >= 8:
                raise Refused("a float compared with an int")
            if self.guarded:
                out = self.compared(w1, self.number(T_INT, self.read(b, self.int), True), self.read(c, F64), True)
            else:
                out = self.runtime("snk_compare", [IntConst(I32, w1), self.read(b, self.int), self.read(c, F64)], [I8])[0]
        elif op == DYN:
            what = self.f.code[pc + 1] & 255
            if what == D_BUILTIN:
                out = self.runtime("snk_dyn_builtin", [IntConst(I32, self.f.code[pc + 1] >> 8)], [self.any])[0]
            else:
                t, x1 = self.opened(pc, 0, b)
                if t[0] == im.LIST:
                    out = self.op("py::list::len", [x1], [self.int], [])[0]
                else:
                    out, raised = self.runtime("snk_dyn_len", [self.convert(x1, t, T_ANY)], [self.int, I8])
                    self.leave_if(raised)
        elif op == DYN2:
            out = self.two(pc, b, c)
        elif op == RAISE:
            self.runtime("snk_raise", [self.value(a, OBJECT)], [])
            self.into.insts.append(Inst("br", targets=[Target("raised", [])], line=self.line))
        elif op == NEWEXC:
            said: list[Operand] = [self.value(b, self.get(b))] if c else []
            out = self.runtime("snk_new_exception", [IntConst(I32, self.f.code[pc + 1]), *said], [self.ref])[0]
        elif op == ABSF:
            out = self.emit("fabs", F64, [self.read(b, F64)], [F64])[0]
        elif op == IS:
            out = self.emit("icmp", PTR, [self.address(b), self.address(c)], [I8], "eq")[0]
        elif op == GETG:
            out = self.runtime("snk_get_global", [IntConst(I32, k)], [self.mir(self.regs_after[a])], ["reads(globals)"])[0]
        elif op == SETG:
            self.runtime("snk_set_global", [IntConst(I32, k), self.value(a, self.get(a))], [], ["writes(globals)"])
        elif op in PLAIN:
            word2, told = PLAIN[op]
            taken = [self.value(r, self.get(r)) for r in self.reads(pc)]
            if told:
                taken.append(IntConst(I32, self.f.code[pc + 1] if told == "word" else c))
            nothing = self.writes(pc) < 0 or self.regs_after[a] == T_NONE
            back2 = self.runtime(f"snk_{word2}", taken, [I8] if nothing else [self.mir(self.regs_after[a]), I8])
            self.leave_if(back2[-1])
            out = None if nothing else back2[0]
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
        self.flow.at, self.flow.starts = self.at, self.starts
        self.liveness()
        if self.guarded:
            self.guarded = False
            self.types()
            self.guarded = True
            self.regs = dict(first)
        self.types()
        fn = self.fn
        fn.results = self.results(self.f)
        self.start("entry", [])
        for r in first:
            p = Value(f"r{r}", self.mir(first[r]))
            fn.params.append(p)
            self.env[r] = p
        if self.guarded:  # (a loop then asks no more whether its bound is small)
            self.regs, self.held, self.held_types = dict(first), dict(self.env), dict(first)
            for p in fn.params:
                if p.type == self.int and self.live_at[0][int(p.name[1:])]:
                    asked: list[Operand] = [p]
                    self.guard(self.op("py::int::large", asked, [I8], [])[0])
        self.regs_after = dict(first)
        self.into.insts.append(Inst("br", targets=[self.edge(self.entry)]))
        for s, k in [(s, k) for s in self.starts if s in self.before for k in range(len(self.before[s]))]:
            self.regs = dict(self.before[s][k])
            self.version = f"_{s}_{k}"
            self.env = {}
            params: list[Value] = []
            for r in self.passed(s, k):
                p = Value(f"r{r}_{self.label(s, k)}", self.mir(self.regs[r]))
                params.append(p)
                self.env[r] = p
            self.start(self.label(s, k), params)
            pcs = self.block(s)
            for pc in pcs:
                self.line = [n for at, n in self.f.lines if at <= pc][-1] if self.f.lines else 0
                was = dict(self.regs)
                self.step(pc)
                self.regs_after, self.regs = self.regs, was
                self.pc, self.held, self.held_types = pc, dict(self.env), dict(was)
                self.one(pc)
                self.regs = self.regs_after
            if self.jump(pcs[-1]) < 0 and self.f.code[pcs[-1]] & 255 not in LEAVES:
                self.into.insts.append(Inst("br", targets=[self.edge(self.at[pcs[-1]])], line=self.line))
        self.leave()
        self.start("raised", [])
        t = self.typed(self.f.result)
        zeros: list[Operand] = [] if t == T_NONE else [self.zero(self.mir(t))]
        self.into.insts.append(Inst("ret", None, zeros + [IntConst(I8, 1)]))
        drop_unreached(fn)
        reduce_params(fn)
        return fn


def translate(image: Image, table: Table, names: list[str], guarded: bool = False, forced: tuple[str, int] = ("", -1), alone: bool = False, seen: dict[str, dict[int, list[str]]] | None = None, record: bool = False) -> Module:
    """These functions and those they call, as one module; guarded ones with the general forms they leave to.
    `alone`: what they call and leave to is only declared. `record`: the general form tells `snk_record` of the Anys
    it works on; what that saw is `seen`, by the function."""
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
        front.declared = declared
        if seen is not None and name in seen:
            front.seen = seen[name]
        if record:
            front.recording = list(image.functions).index(name)
        if forced[0] == name:
            front.forced = forced[1]
        made = [front.translate()]
        if alone:
            for b in made[0].blocks:
                for inst in b.insts:
                    if inst.op == "call" and not inst.callee.startswith("snk_") and inst.callee != name:
                        params = [Value(f"p{i}", type_of(inst.args[i])) for i in range(len(inst.args))]
                        results = [r.type for r in inst.results]
                        declared[inst.callee] = Function(inst.callee, params, results, [], "import")
        for pc in front.left if not alone else {}:
            rest = Front(image, table, image.functions[name], False, pc)
            rest.regs = front.left[pc]
            rest.declared = declared
            made.append(rest.translate())
        module.functions += made
        for fn in made:
            for b in fn.blocks:
                for inst in b.insts:
                    if inst.callee in image.functions and not alone:
                        todo.append(inst.callee)
    module.functions = list(declared.values()) + module.functions
    return module
