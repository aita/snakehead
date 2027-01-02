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

What is made is held in numbers (`flat.py`). `translate` gives a module in the named form, with the ops as they are written here;
`translate_flat`, for a JIT, functions of core MIR, the ops' bodies in place.
"""

from __future__ import annotations

from snkbe.bits import wrap
from snkbe.flat import FLOAT, INT, MADE, Flat, unflatten
from snkbe.ir import Function, Generic, Inst, Module, Value
from snkbe.layout import DataLayout
from snkbe import shape as shapes
from snkbe.ranges import Ranges, find_ranges
from snkbe.shape import T_F64, T_I8, T_I32, T_I64, T_PTR
from snkbe.table import Table, bind
from snkbe.tidy import reduce_params, tidy
from snkbe.ty import CODE, DATA, core_type
from snkpy import image as im
from snkpy.flow import T_TYPE, UNKNOWN, Flow
from snkpy.image import Func, Image
from snkpy.kinds import *
from snkpy.natives import Signature, passed
from snkpy.opcodes import *


class Refused(Exception):
    pass


# dynamic operations (runtime/include/snakehead/dynamic.hpp, Op); `a += b` is 50 and up, in the same order
D_ADD, D_SUB, D_MUL, D_TRUEDIV, D_FLOORDIV, D_MOD, D_EQ, D_GE, D_LEN, D_ITEM, D_BUILTIN, D_IADD = 0, 1, 2, 4, 5, 6, 13, 18, 28, 38, 49, 50
VERSIONS = 4  # of a block in the guarded form, one for each set of types
CONDITIONS = ["eq", "ne", "lt", "le", "gt", "ge"]
FLOAT_CONDITIONS = ["fcmp eq", "fcmp ne", "fcmp lt", "fcmp le", "fcmp gt", "fcmp ge"]
LIST_OF_ANYS = 100  # the first word of a list whose items are Anys (the tests' runtime writes it; the VM has a type's address)
HEADER = 16  # of an object; its fields are words behind it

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


# which registers an instruction reads: none, or by its fields
R_NONE, R_A, R_B, R_BC, R_AB, R_ABC, R_AC, R_FROM_A, R_FROM_B, R_SLICE, R_NEWEXC, R_CHECK, R_ANY = range(13)
READS = [R_BC] * 256
for code in [NOP, LOADK, LOADI, LOADNIL, LOADB, JMP, LOOP, RET0, NEW, NEWDICT, GETG]:
    READS[code] = R_NONE
for code in [MOV, NEGI, INVI, NEGF, I2F, NOT, GETF, LLEN, DLEN, STRLEN, BOX, ANYIS, UNBOX, TOSTR, REPR, FIXED, EXCSTR, DKEYS, GETFC, DYNTO, BIND, BINDV]:
    READS[code] = R_B
for code in [DVALUES, DITEMS, TGET, TRUTH, ISINST, F2I, PARSEI, PARSEF, ABSI, ABSF]:
    READS[code] = R_B
for code in [JT, JF, RET, SETG, NOTNONE, RAISE, RERAISE]:
    READS[code] = R_A
for code in [CALL, CALLV, CALLN, CALLF, PRINT, INTO]:
    READS[code] = R_FROM_A
for code in [NEWLIST, DYN, JOIN, NEWTUP, FUNC]:  # (FUNC: what it closes over)
    READS[code] = R_FROM_B
for code in [SLICE, LSLICE]:
    READS[code] = R_SLICE
for code in [DDEL, *range(JFEQI, JFGEF + 1), LAPPEND, *range(LAPPENDI, LAPPENDR + 1), LAPPENDV]:
    READS[code] = R_AB
for code in [FORLT, FORGT, DSET, LSET, *range(LSETI, LSETR + 1), LSETV]:
    READS[code] = R_ABC
# (what is not translated, and may read more than its fields say: any register, for all that is known here)
for code in [CALLM, ECHO, QDYN, HALT, FIX]:
    READS[code] = R_ANY
READS[APPEND], READS[SHARE] = R_ABC, R_AB
READS[GEN], READS[YIELD] = R_NONE, R_A
READS[SETF], READS[SETFS], READS[NEWEXC], READS[CHECK] = R_AC, R_AC, R_NEWEXC, R_CHECK
WRITES = [True] * 256  # its register a
for code in [NOP, JMP, JT, JF, LOOP, RET, RET0, SETF, DSET, SETG, DDEL, PRINT, NOTNONE, CHECK, RAISE, SETFS, LSET, LAPPEND, INTO, GEN, YIELD, SHARE]:
    WRITES[code] = False
for code in [*range(JFEQI, JFGEF + 1), *range(LSETI, LAPPENDR + 1)]:
    WRITES[code] = False
# what an instruction gives whatever its operands are
GIVES = [UNSET] * 256
for code in [LOADB, NOT, DIN, CMPIF, ANYIS, *range(EQI, GEF + 1)]:
    GIVES[code] = K_BOOL
for code in [LOADI, LLEN, DLEN, STRLEN, NEGI, INVI, FORLT, FORGT, ADDI, SUBI, MULI, FDIVI, MODI, BAND, BOR, BXOR, LGETI]:
    GIVES[code] = K_SMALL
for code in [NEGF, I2F, LGETF, *range(ADDF, DIVF + 1)]:
    GIVES[code] = K_FLOAT
GIVES[LGETB], GIVES[LOADNIL], GIVES[NEWLIST], GIVES[NEWDICT] = K_BOOL, K_NONE, K_OBJECT, K_OBJECT
INT_WORDS = {ADDI: "add", SUBI: "sub", MULI: "mul", FDIVI: "floordiv", MODI: "mod", BAND: "and", BOR: "or", BXOR: "xor"}
DYNAMIC_WORDS = {D_ADD: "add", D_SUB: "sub", D_MUL: "mul", D_FLOORDIV: "floordiv", D_MOD: "mod"}


class Exit:
    """Where guards of an instruction leave to: the general form from there."""

    def __init__(self, pc: int, block: int, regs: list[int], values: list[int], kinds: list[int]) -> None:
        self.pc = pc
        self.block = block
        self.regs = regs  # those that it wants
        self.values = values  # what they hold, and of what type
        self.kinds = kinds
        self.used = False


class Front(Code):
    def __init__(self, kinds: Kinds, func: Func, guarded: bool = False, entry: int = 0, named: bool = True) -> None:
        super().__init__(func, entry)
        self.k = kinds
        self.kit = kinds.kit
        self.image = kinds.image
        self.walk = self.image.natives.index("dict.walk") if "dict.walk" in self.image.natives else -1
        self.flow = Flow(kinds.image, func, kinds.image.signatures)  # what the instructions that are the same for both forms give
        self.seen: dict[int, list[str]] = {}  # by pc and operand: the kinds of value a run recorded
        self.versions = 0  # of a block at most, if that is said
        self.recording = -1  # the function's number, where the general form records
        self.guarded = guarded
        self.tells_lost = False  # a register whose value is not known is K_CLASH, and not UNSET as one that nothing was put in
        self.whole = entry < 0  # entered as it is called; else at a pc, `regs` being what the registers hold there
        self.forced = -1  # a test: this guard asks `snk_force` whether to fail
        self.guards = 0
        n = len(func.code)
        # by block's pc: what the registers hold before it, each version; the blocks made of them; the edges that wait for one
        none: list[int] = []
        nothing: list[list[int]] = []
        self.before = [nothing] * n
        self.made = [none] * n
        self.ways = [nothing] * n
        self.headed = [False] * (n + 1)  # an edge from further down comes here
        self.plain = [none] * n  # the general form's types, by instruction
        self.live = [0] * n  # by pc: the registers read later, a bit each
        self.masks = [0] * n  # ... and those the instruction reads
        self.regs = [UNSET] * func.nregs  # types, and values
        self.env = [-1] * func.nregs
        self.held_types: list[int] = []  # what they hold before the instruction at hand
        self.regs_after: list[int] = []  # ... and behind it
        self.pc = 0
        self.exits: list[Exit] = []
        self.exit = -1  # of the instruction at hand
        self.left: dict[int, list[int]] = {}  # by pc: the parameters of the general form from there
        self.header = HEADER
        self.int = K_INT  # what an int is that an operation gives: in the guarded form a small one
        self.f_ = Flat(kinds.kit, func.name if entry < 0 or guarded else f"{func.name}${entry}")
        self.f_.plain = named
        self.named = named
        self.raised = -1  # the block that gives an exception on
        self.b = self.f_

    # ---- the bytecode

    def read_mask(self, pc: int) -> int:
        op, a, b, c = self.parts(pc)
        how = READS[op]
        if op == CALLN and self.f.code[pc + 1] == self.walk:
            return 15 << a + 1
        if how == R_NONE:
            return 0
        if how == R_ANY:
            return (1 << self.f.nregs) - 1
        if how == R_A:
            return 1 << a
        if how == R_B:
            return 1 << b
        if how == R_BC:
            return 1 << b | 1 << c
        if how == R_AB:
            return 1 << a | 1 << b
        if how == R_ABC:
            return 1 << a | 1 << b | 1 << c
        if how == R_AC:
            return 1 << a | 1 << c
        if how == R_FROM_A:
            if op == PRINT and c & 2:  # (and what goes between, and at the end)
                b += 2
            if op == CALLF:  # (the function value, and the arguments behind it)
                b += 1
            return ((1 << b) - 1) << a
        if how == R_FROM_B:
            return ((1 << c) - 1) << b
        if how == R_SLICE:
            return 1 << b | 3 << c
        if how == R_NEWEXC:
            return 1 << b if c else 0
        return 1 << a | (1 << b if c else 0)

    def reads(self, pc: int) -> list[int]:
        op, a, b, c = self.parts(pc)
        how = READS[op]
        if op == CALLN and self.f.code[pc + 1] == self.walk:
            return list(range(a + 1, a + 5))
        if how == R_NONE:
            return []
        if how == R_A:
            return [a]
        if how == R_B:
            return [b]
        if how == R_BC:
            return [b, c]
        if how == R_AB:
            return [a, b]
        if how == R_ABC:
            return [a, b, c]
        if how == R_AC:
            return [a, c]
        if how == R_FROM_A:
            return list(range(a, a + b + (2 if op == PRINT and c & 2 else 1 if op == CALLF else 0)))
        if how == R_FROM_B:
            return list(range(b, b + c))
        if how == R_SLICE:
            return [b, c, c + 1]
        if how == R_NEWEXC:
            return [b] if c else []
        return [a, b] if c else [a]

    def writes(self, pc: int) -> int:
        w = self.f.code[pc]
        return w >> 8 & 255 if WRITES[w & 255] else -1

    def liveness(self) -> None:
        """Which registers are read later, by instruction."""
        code = self.f.code
        for pc in range(len(code)):
            if self.at[pc] >= 0:
                self.masks[pc] = self.read_mask(pc)
        caught = [[h for h in self.f.handlers if h.start <= pc < h.end] for pc in range(len(code))] if self.f.handlers else []
        blocks = [self.block(s) for s in self.starts]
        for some in blocks:
            to = self.jump(some[-1])
            if 0 <= to <= some[-1]:
                self.headed[to] = True
        # (where a body begins nothing is in its registers but what was passed, as flow.py has it: a way out in it reads all there are, and
        # around a loop they would be live where the body is not open, and in a generator, which has no room for them, at a yield)
        passed = {r.start: (1 << r.shift + len(r.params)) - 1 for r in self.f.regions}
        changed = True
        while changed:
            changed = False
            for i in range(len(blocks) - 1, -1, -1):
                pcs = blocks[i]
                now = 0
                for to in self.ends(pcs[-1]):
                    now |= self.live[to]
                for j in range(len(pcs) - 1, -1, -1):
                    pc = pcs[j]
                    w = code[pc]
                    if WRITES[w & 255]:
                        bit = 1 << (w >> 8 & 255)
                        now = (now | bit) - bit
                    if w & 255 in [RESUME, CALLN, APPEND, SHARE, DYN2]:
                        for r in self.beside(pc):
                            now = (now | 1 << r) - (1 << r)
                    now |= self.masks[pc]
                    if caught:  # (what raises has written nothing)
                        for h in caught[pc]:
                            now |= self.wanted_by(h)
                    if pc in passed:
                        now &= passed[pc]
                    if self.live[pc] != now:
                        self.live[pc] = now
                        changed = changed or j == 0

    def wanted_by(self, h: im.Handler) -> int:
        """What a handler reads of what was there before it."""
        if h.register == im.DROPPED:
            return self.live[h.target]
        bit = 1 << h.register  # (gets the exception)
        return (self.live[h.target] | bit) - bit

    # ---- types

    def get(self, r: int) -> int:
        t = self.regs[r]
        if t == UNSET or t == K_CLASH:
            raise Refused(f"register {r} is read and has no one type")
        return t

    def type_of(self, r: int) -> list[int]:
        """The type in full."""
        return self.k.all[self.get(r)]

    def set(self, r: int, t: int) -> None:
        # (a variable's register: its declared type says more than "a reference")
        if (t == K_OBJECT or t > K_OBJECT and self.k.all[t][0] in [im.LIST, im.DICT] and self.k.all[t][1] < 0) and self.f.type_at(self.pc, r) >= 0:
            t = self.k.at(self.f.type_at(self.pc, r))
        self.regs[r] = t

    def joined(self, a: int, b: int, plain: int) -> int:
        if a == b:
            return a
        if a <= K_INT and b <= K_INT:
            return K_INT
        if plain == K_ANY:
            return K_ANY
        ref = self.k.ref
        # (an object's word is what an Any of it is)
        if self.tells_lost and (a == K_ANY and (b == K_NONE or self.mir(b) == ref) or b == K_ANY and (a == K_NONE or self.mir(a) == ref)):
            return K_ANY
        if a != K_NONE and self.mir(a) != ref or b != K_NONE and self.mir(b) != ref:
            return K_CLASH
        # (the general form knows more of it, where it is a variable: its declared type)
        return plain if plain >= 0 and self.k.mir[plain] == ref else K_OBJECT

    def mir(self, t: int) -> int:
        m = self.k.mir[t]
        if m < 0:
            raise Refused(f"a type with the tag {self.k.all[t][0]}")
        return m

    def step(self, pc: int) -> None:
        """The type of what an instruction writes."""
        op, a, b, c = self.parts(pc)
        k = self.f.code[pc] >> 16
        self.pc = pc
        if not WRITES[op]:
            return
        given = GIVES[op]
        if op == ANYIS:
            self.refine(pc, 0, b)
        if given != UNSET:
            if given == K_OBJECT:
                self.set(a, given)
            else:
                # (an item may be a large int)
                self.regs[a] = given if given != K_SMALL else K_INT if op == LGETI else self.int
        elif op == MOV:
            if self.regs[b] == UNSET:
                self.regs[a] = UNSET
            else:
                self.set(a, self.regs[b])
        elif op == LOADK:
            if k in self.image.raw:
                if self.wants_any(pc):
                    held = self.inside(self.image.raw[k])[0] if self.guarded else K_ANY
                    self.regs[a] = self.int if held == K_INT else held
                else:
                    self.regs[a] = K_FLOAT
            else:
                x = self.image.constants[k]
                self.regs[a] = K_FLOAT if isinstance(x, float) else self.int if isinstance(x, int) else K_STR
        elif op == CALL:
            self.set(a, self.k.at(self.callee(pc).result))
        elif op == CALLN:
            self.native(pc)
            self.set(a, self.given(pc))
        elif op == NEW:
            self.set(a, self.k.of([im.CLASS, k]))
        elif op == GETF or op == GETFC:
            self.set(a, self.field(b, c))
        elif op == LGETR:
            xs = self.type_of(b)
            self.set(a, self.k.at(xs[1]) if xs[0] == im.LIST else K_OBJECT)
        elif op == DGET:
            d = self.type_of(b)
            if d[0] != im.DICT:
                raise Refused("a dict of unknown values")
            self.set(a, self.k.at(d[2]))
        elif op == BOX:
            t = self.get(b)
            if self.type_in(pc) == im.ENUM:  # (its word is an int, and the Any an object)
                raise Refused("a member of an Enum made an Any")
            self.regs[a] = t if self.guarded and t <= K_BOOL else K_ANY
        elif op == UNBOX:
            self.refine(pc, 0, b)
            if c & 1:
                raise Refused("an Any as an object of a class")
            self.set(a, self.k.at(self.f.code[pc + 1]))
        elif op == DYN:
            what = self.f.code[pc + 1] & 255
            if what != D_LEN and what != D_BUILTIN:
                raise Refused(f"the dynamic operation {what}")
            if what == D_LEN:
                self.refine(pc, 0, b)
            self.regs[a] = K_ANY if what != D_LEN else self.int if self.get(b) != K_ANY else K_INT
        elif op == DYN2:
            self.refine(pc, 0, b)
            self.refine(pc, 1, c)
            self.regs[a] = self.dynamic(self.dynamic_op(pc), self.get(b), self.get(c))
        elif op in PLAIN or op in [GETG, ABSF, IS, NEWEXC]:
            for r in self.reads(pc):
                self.get(r)
            self.set(a, self.given(pc))
        else:
            raise Refused(f"the instruction {op}")

    def type_in(self, pc: int) -> int:
        """The tag of the type that the word behind an instruction names."""
        return self.k.all[self.k.at(self.f.code[pc + 1])][0]

    def given(self, pc: int) -> int:
        """The type of a result that does not depend on the form."""
        regs: dict[int, list[int]] = {}
        for r in range(len(self.regs)):
            if self.regs[r] != UNSET:
                regs[r] = self.k.all[self.regs[r]]
        self.flow.regs = regs
        t = self.flow.result(pc)
        if t == UNKNOWN or t == T_TYPE and not self.tells_lost:
            raise Refused(f"a result of a type that is not known ({self.parts(pc)[0]})")
        return self.k.of(t)

    # ---- Anys

    def dynamic_op(self, pc: int) -> int:
        w = self.f.code[pc + 1]
        if w >> 8:
            raise Refused("a dynamic operation with a name")
        return w - D_IADD if w >= D_IADD else w

    def dynamic(self, what: int, x: int, y: int) -> int:
        """The type of what a dynamic operation gives; an Any but where both operands are known."""
        if D_EQ <= what <= D_GE:
            return K_BOOL
        both = x <= K_INT and y <= K_INT
        if self.numbers(x, y):
            if what <= D_MUL:
                return self.int if both else K_FLOAT
            if what == D_TRUEDIV:
                return K_FLOAT
            if both and (what == D_FLOORDIV or what == D_MOD):
                return self.int
        return K_ANY

    def numbers(self, x: int, y: int) -> bool:
        return self.guarded and x <= K_FLOAT and y <= K_FLOAT

    def expected(self, pc: int, which: int) -> int:
        """The type that an operand is taken to be of."""
        if not self.guarded or 4 * pc + which not in self.seen:
            return K_ANY
        kinds = self.seen[4 * pc + which]
        if len(kinds) != 1:
            return K_ANY
        return K_ANYS if kinds[0] == "list" else K_SMALL if kinds[0] == "int" else K_FLOAT if kinds[0] == "float" else K_ANY

    def refine(self, pc: int, which: int, r: int) -> None:
        if self.get(r) == K_ANY:
            self.regs[r] = self.expected(pc, which)

    def opened(self, pc: int, which: int, r: int) -> int:
        """Tests the operand in register r to be what it is taken for, if it is an Any; its type now."""
        t = self.get(r)
        x = self.have(r)
        if t != K_ANY:
            return t
        if self.recording >= 0:
            self.runtime("snk_record", [self.b.number(T_I64, self.recording << 32 | 4 * pc + which), x], [T_I64, self.k.any], [])
        want = self.expected(pc, which)
        if want == K_ANY:
            return t
        name = "py::any::try_object<list>" if want == K_ANYS else "py::any::try_int" if want == K_SMALL else "py::any::try_float"
        out = self.tested(name, [x])[0]
        self.regs[r] = want
        self.env[r] = out
        return want

    def convert(self, x: int, t: int, to: int) -> int:
        """A value as another block or the general form holds it."""
        if to != K_ANY or t == K_ANY:
            if self.mir(t) != self.mir(to):
                raise Refused("a value of another type than is wanted")
            return x
        name = "int" if t <= K_INT else "float" if t == K_FLOAT else "bool" if t == K_BOOL else "object"
        return self.op(f"py::any::of_{name}", [x])[0]

    def have(self, r: int) -> int:
        x = self.env[r]
        if x < 0:
            raise Refused(f"register {r} is read and holds nothing")
        return x

    def value(self, r: int, to: int) -> int:
        """What register r holds, as something of type `to`."""
        t = self.get(r)
        if t != K_NONE:
            return self.convert(self.have(r), t, to)
        m = self.k.ref if to == K_NONE else self.mir(to)
        if m != self.k.ref and m != self.k.any:
            raise Refused("None as a number")
        return self.zero(m)

    def inside(self, bits: int) -> tuple[int, int]:
        """What an Any's word that is a constant holds: an int's value, or a float's bits."""
        if bits >> 48 & 0xFFFF == 0xFFFF:
            n = bits & (1 << 48) - 1
            return K_INT, n - (1 << 48) if n >> 47 else n
        if bits < 0 or bits >= 1 << 49:
            return K_FLOAT, wrap(bits - (1 << 49), 64)
        return K_ANY, bits

    def wants_any(self, pc: int) -> bool:
        """Whether a constant without a type of its own (a float's bits, or an Any's word) is read as an Any."""
        r = self.f.code[pc] >> 8 & 255
        pc = self.at[pc]
        for _ in range(len(self.f.code)):
            if pc >= len(self.f.code):
                return False
            op, a, _, _ = self.parts(pc)
            if op == JMP:
                pc = self.jump(pc)
                continue
            if self.masks[pc] >> r & 1:
                if op == MOV:
                    return self.k.at(self.f.type_at(pc, a)) == K_ANY
                if op == INTO:
                    x = self.f.regions[self.f.region(self.jump(pc))]
                    return self.k.at(x.params[r - a]) == K_ANY
                if op == CALL:
                    return self.k.at(self.callee(pc).params[r - a]) == K_ANY
                if op == RET:
                    return self.k.at(self.f.result) == K_ANY
                return op in [DYN, DYN2, UNBOX, ANYIS]
            if self.jump(pc) >= 0 or self.writes(pc) == r:
                return self.k.at(self.f.type_at(pc, r)) == K_ANY
            pc = self.at[pc]
        return False

    def number(self, t: int, x: int, exact: bool) -> int:
        """An int or a float as a float; `exact`: for a comparison."""
        if t == K_FLOAT:
            return x
        if t == K_SMALL and not exact:
            return self.op("py::int::fast_to_f64", [x])[0]
        return self.tested("py::int::try_exact" if exact else "py::int::try_to_f64", [x])[0]

    def two(self, pc: int, b: int, c: int) -> int:
        """DYN2."""
        what = self.dynamic_op(pc)
        t = self.opened(pc, 0, b)
        x = self.env[b]
        u = self.opened(pc, 1, c)
        y = self.env[c]
        if b == c:
            t, x = u, y
        if self.numbers(t, u):
            both = t <= K_INT and u <= K_INT
            small = t == K_SMALL and u == K_SMALL
            if D_EQ <= what <= D_GE:
                if both:
                    return self.compared(what - D_EQ, x, y, False, small)
                p = self.number(t, x, True)
                return self.compared(what - D_EQ, p, self.number(u, y, True), True)
            if both and what in DYNAMIC_WORDS:
                return self.tried("py::int::" + DYNAMIC_WORDS[what], [x, y], small and what <= D_MUL)
            if what <= D_MUL:
                p = self.number(t, x, False)
                return self.core("fadd" if what == D_ADD else "fsub" if what == D_SUB else "fmul", [p, self.number(u, y, False)])
            if what == D_TRUEDIV:  # (of two ints too: rounded once, as both are exact)
                p = self.number(t, x, both)
                return self.checked("py::float::div", [p, self.number(u, y, both)])
        if what == D_ITEM and self.k.all[t][0] == im.LIST and u <= K_INT:
            return self.op("py::list::get<any>", [x, self.item(x, y)])[0]
        x, y = self.convert(x, t, K_ANY), self.convert(y, u, K_ANY)
        if D_EQ <= what <= D_GE:
            return self.op("py::any::" + CONDITIONS[what - D_EQ], [x, y], self.raised)[0]
        if what <= D_MUL:
            return self.op("py::any::" + DYNAMIC_WORDS[what], [x, y], self.raised)[0]
        out = self.runtime("snk_dyn", [self.b.number(T_I32, what), x, y], [T_I32, self.k.any, self.k.any], [self.k.any, T_I8])
        self.leave_if(out + 1)
        return out

    def field(self, r: int, k: int) -> int:
        t = self.type_of(r)
        if t[0] == im.OPT:  # (it was asked whether it is None, or this raises)
            t = self.k.all[self.k.at(t[1])]
        fields = self.flow.fields(t)
        if k >= len(fields) and self.f.type_at(self.pc, r) >= 0:  # (a variable's register that was given an object for one of a class above it)
            fields = self.flow.fields(self.k.all[self.k.at(self.f.type_at(self.pc, r))])
        if k >= len(fields):
            raise Refused("a field of an object whose class is not known")
        return self.k.at(fields[k])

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
        for s in self.starts:
            self.before[s] = []
        self.before[self.entry] = [list(self.regs)]
        todo = [(self.entry, 0)]
        while todo:
            s, v = todo.pop()
            self.regs = list(self.before[s][v])
            pcs = self.block(s)
            for pc in pcs:
                if not self.guarded:
                    self.plain[pc] = list(self.regs)
                self.step(pc)
            after = self.regs
            for to in self.ends(pcs[-1]):
                k = self.reach(to, after)
                if k >= 0:
                    todo.append((to, k))

    def wanted(self, to: int, regs: list[int]) -> list[int]:
        """Of what the registers hold, what a block reads."""
        out = [UNSET] * len(regs)
        live = self.live[to]
        for r in range(len(regs)):
            if live >> r & 1 and (regs[r] != K_CLASH or self.tells_lost):
                out[r] = regs[r]
        return out

    def alike(self, a: list[int], b: list[int]) -> bool:
        """The same, but that an int is known to be small in one of them."""
        for r in range(len(a)):
            if a[r] != b[r] and (a[r] > K_INT or b[r] > K_INT or a[r] < 0 or b[r] < 0):
                return False
        return True

    def reach(self, to: int, regs: list[int]) -> int:
        """The block is reached with these types: which version has to be looked at (again); -1: none."""
        want = self.wanted(to, regs)
        have = self.before[to]
        for i in range(len(have)):
            if self.alike(have[i], want):
                old = have[i]
                now = [K_INT if old[r] != want[r] else old[r] for r in range(len(old))]
                if now == old:
                    return -1
                have[i] = now
                return i
        if len(have) < (self.versions if self.versions else VERSIONS if self.seen else 1):
            have.append(want)
            return len(have) - 1
        old = have[-1]
        now = [UNSET] * len(regs)
        plain = self.plain[to]
        for r in range(len(regs)):
            if old[r] != UNSET and want[r] != UNSET:
                t = self.joined(old[r], want[r], plain[r] if plain and plain[r] != UNSET else K_CLASH)
                if t != K_CLASH or self.tells_lost:
                    now[r] = t
            elif self.tells_lost and old[r] != want[r]:
                now[r] = K_CLASH
        if now == old:
            return -1
        have[-1] = now
        return len(have) - 1

    # ---- MIR

    def shape(self, name: str) -> int:
        """An op of the extension; `<..>` says its generics by a word."""
        s = self.k.shapes.get(name, -1)
        if s >= 0:
            return s
        full, _, word = name.rstrip(">").partition("<")
        generics: list[Generic] = []
        if word == "list":
            generics.append(LIST_OF_ANYS)
        elif word:
            generics.append(self.kit.types[{"any": self.k.any, "int": self.k.int, "float": T_F64, "bool": T_I8, "ref": self.k.ref}[word]])
        op = self.kit.table.get(full).op
        assert op is not None
        env = {op.bounds[i].name: generics[i] for i in range(len(generics))}
        args = [self.kit.type(bind(p.type, env)) for p in op.params]
        s = self.kit.simple(full, None, args, [self.kit.type(bind(t, env)) for t in op.results], "", generics)
        self.k.shapes[name] = s
        return s

    def op(self, name: str, args: list[int], fail: int = -1) -> list[int]:
        """One of the extension's: its results. With `fail`, without the last, which says that it goes to that block."""
        return self.b.put(self.shape(name), args, fail)

    def core(self, name: str, args: list[int]) -> int:
        """An instruction of the core that has one result or none."""
        s = self.k.shapes.get(name, -1)
        if s < 0:
            s = self.core_shape(name)
            self.k.shapes[name] = s
        return self.b.add(s, args)

    def core_shape(self, name: str) -> int:
        kit, k = self.kit, self.k
        i64, f64 = kit.types[T_I64], kit.types[T_F64]
        name, _, where = name.partition(" in ")  # (of which memory: `load float in field`)
        op, _, more = name.partition(" ")
        if op == "fcmp":
            return kit.simple(op, f64, [T_F64, T_F64], [T_I8], more)
        if op in ["fadd", "fsub", "fmul"]:
            return kit.simple(op, f64, [T_F64, T_F64], [T_F64])
        if op in ["fneg", "fabs", "fsqrt"]:
            return kit.simple(op, f64, [T_F64], [T_F64])
        if op == "not":
            return kit.simple("icmp", kit.types[T_I8], [T_I8, T_I8], [T_I8], "eq")
        if op == "set":
            return kit.simple("icmp", i64, [T_I64, T_I64], [T_I8], "ne")
        if op == "same":
            return kit.simple("icmp", kit.types[T_PTR], [T_PTR, T_PTR], [T_I8], "eq")
        if op == "or":
            return kit.simple("or", kit.types[T_I8], [T_I8, T_I8], [T_I8])
        if op == "select":
            return kit.simple("select", i64, [T_I8, T_I64, T_I64], [T_I64])
        if op == "ptradd":
            return kit.simple("ptradd", kit.types[T_PTR], [T_PTR, T_I64], [T_PTR])
        t = {"int": k.int, "any": k.any, "ref": k.ref, "ptr": T_PTR, "float": T_F64, "word": T_I64, "bool": T_I64}[more]
        if op == "reinterpret":
            return kit.simple(op, kit.types[t], [k.ref if t == T_PTR else T_I64], [t])
        c = t if self.named else kit.core[t]
        mem: dict[str, str] = {"mem": where} if where else {}
        if op == "load":
            if name == "load word" and where == "size":  # (nothing else is there but addresses)
                mem["of"] = "count"
            if more == "bool":  # (as a word: 2 or 0)
                mem["of"] = "bool"
            return kit.of(Inst("load", kit.types[c], settings=mem), [T_PTR], [c], kit.nothing)
        assert op == "store"
        return kit.of(Inst("store", kit.types[c], settings=mem), [c, T_PTR], [], kit.nothing)

    def word_of(self, t: int) -> str:
        return "int" if t == self.k.int else "any" if t == self.k.any else "ref" if t == self.k.ref else "float" if t == T_F64 else "word"

    def pointer(self, x: int) -> int:
        """An object as an address."""
        return self.core("reinterpret ptr", [x]) if self.named else x

    def address(self, r: int) -> int:
        """Where the object is that register r holds."""
        if self.get(r) == K_NONE:
            return self.b.number(T_PTR, 0)
        return self.pointer(self.read(r, self.k.ref))

    def runtime(self, name: str, args: list[int], types: list[int], results: list[int], effects: list[str] | None = None) -> int:
        """A call of the runtime: its first result, the others being behind it; `effects`: what it may do, or None for anything."""
        # (one that takes several types has a declaration, and a name, for each)
        if name not in self.k.runtime:
            self.k.runtime[name] = []
        some = self.k.runtime[name]
        for have, gives, s, _ in some:
            if have == types and gives == results:
                return self.b.add(s, args)
        own = name if not some else f"{name}_{len(some) + 1}"
        attrs = [] if effects is None else effects if effects else ["pure"]
        kit = self.kit
        params = [Value(f"p{i}", kit.types[types[i]]) for i in range(len(types))]
        f = Function(own, params, [kit.types[t] for t in results], [], "import", "c", list(attrs))
        module = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [f])
        core = [t if self.named else kit.core[t] for t in types]
        s = kit.call(own, core, [t if self.named else kit.core[t] for t in results], module)
        kit.declared[s] = f
        some.append((types, results, s, own))
        return self.b.add(s, args)

    def leave_if(self, raised: int) -> None:
        _, on = self.b.branch(raised, self.raised, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)

    def way(self) -> Exit:
        """Where the guards of the instruction at hand leave to."""
        if self.exit >= 0:
            return self.exits[self.exit]
        live = self.live[self.pc]
        plain = self.plain[self.pc]
        regs: list[int] = []
        values: list[int] = []
        kinds: list[int] = []
        left = [UNSET] * len(plain)
        for r in range(len(plain)):
            t = plain[r]
            if live >> r & 1 and t != UNSET and t != K_CLASH and t != K_NONE:
                regs.append(r)
                none = self.regs[r] == K_NONE
                values.append(self.zero(self.mir(t)) if none else self.env[r])
                kinds.append(t if none else self.regs[r])
                left[r] = t
        self.left[self.pc] = left
        self.exits.append(Exit(self.pc, self.b.block([]), regs, values, kinds))
        self.exit = len(self.exits) - 1
        return self.exits[self.exit]

    def tested(self, name: str, args: list[int]) -> list[int]:
        """An op whose last result says that it failed. Goes on only where it did not; else the general form does this instruction and
        the rest."""
        way = self.way()
        way.used = True
        if self.guards == self.forced:
            out = self.op(name, args)
            self.guard(out.pop())
            return out
        self.guards += 1
        return self.op(name, args, way.block)

    def guard(self, failed: int) -> None:
        way = self.way()
        way.used = True
        if self.guards == self.forced:
            failed = self.core("or", [failed, self.runtime("snk_force", [], [], [T_I8])])
        self.guards += 1
        _, on = self.b.branch(failed, way.block, [], -1, [])
        self.b.enter([on] if on >= 0 else [], [], 0)

    def tried(self, name: str, args: list[int], small: bool = False) -> int:
        """An op of ints with one result; the guarded form has only its usual case. `small`: they are known to be small ints."""
        if self.guarded and not self.named and (name == "py::int::mod" or name == "py::int::floordiv"):
            n = self.b.num[self.b.find(args[1])] if self.b.what[self.b.find(args[1])] == INT else 0
            if n > 1 and n & (n - 1) == 0:  # (the word of a power of two)
                if name == "py::int::mod":
                    return self.tested("py::int::try_mod_mask", [args[0], self.b.number(T_I64, n - 1)])[0]
                return self.tested("py::int::try_floordiv_shift", [args[0], self.b.number(T_I64, n.bit_length() - 2)])[0]
            if n > 1 and n & 1 == 0:
                return self.tested("py::int::try_mod_by" if name == "py::int::mod" else "py::int::try_floordiv_by", args)[0]
        if self.guarded:
            home, _, word = name.rpartition("::")
            if small:
                return self.tested(f"{home}::fast_{word}", args)[0]
            return self.tested(f"{home}::try_{word}", args)[0]
        return self.op(name, args)[0]

    def checked(self, name: str, args: list[int]) -> int:
        """One that may raise."""
        if self.guarded:
            return self.tried(name, args)
        return self.op(name, args, self.raised)[0]

    def leave(self) -> None:
        """The blocks behind the guards. What a JIT builds only has what they will need: most guards turn out never to fail, and the others
        are written by `write_exits`."""
        m = self.b
        for x in self.exits:
            if not x.used:
                continue
            m.start(x.block)
            for i in range(len(x.regs)):
                if x.values[i] < 0 or x.kinds[i] == UNSET:
                    raise Refused(f"register {x.regs[i]} is read and holds nothing")
            if self.named:
                plain = self.left[x.pc]
                self.leave_with(x, [self.convert(x.values[i], x.kinds[i], plain[x.regs[i]]) for i in range(len(x.regs))])
            else:
                args = [m.find(v) for v in x.values]
                m.inst(self.kit.unreachable, args)
                m.here = -1

    def leave_with(self, x: Exit, args: list[int]) -> None:
        plain = self.left[x.pc]
        self.b.give(self.called(f"{self.f.name}${x.pc}", args, [self.k.mir[plain[r]] for r in x.regs], self.results(self.f)))

    def write_exits(self, r: Ranges) -> None:
        m = self.b
        m.at = 0
        for x in self.exits:
            if not x.used or x.block not in m.order:
                continue
            held = m.args[m.insts[x.block].pop()]
            m.here = x.block
            plain = self.left[x.pc]
            args: list[int] = []
            for i in range(len(held)):
                v, t, to = held[i], x.kinds[i], plain[x.regs[i]]
                if t <= K_INT and to == K_ANY and m.what[v] == MADE:
                    r.fact(v, x.block)
                    if r.z and -(1 << 48) <= r.a and r.b < 1 << 48:
                        args.append(self.op("py::any::of_small", [v])[0])
                        continue
                args.append(self.convert(v, t, to))
            self.leave_with(x, args)

    def improved(self) -> Flat:
        """All that a JIT does with it."""
        f = self.translate()
        self.write_exits(find_ranges(f))
        tidy(f)
        return f

    def called(self, name: str, args: list[int], types: list[int], results: list[int]) -> list[int]:
        """A call of a function of the program."""
        core = [t if self.named else self.kit.core[t] for t in types]
        gives = [t if self.named else self.kit.core[t] for t in results]
        # (as a word: a function's arguments have one set of types, but where it is left there is one for each pc)
        s = self.k.shapes.get(name, -1)
        if s < 0 or self.kit.all[s].args != core or self.kit.all[s].results != gives:
            s = self.kit.call(name, core, gives, self.kit.nothing)
            self.k.shapes[name] = s
        r = self.b.add(s, args)
        return [r + i for i in range(len(results))]

    def read(self, r: int, want: int) -> int:
        have = self.env[r]
        if have < 0 or self.regs[r] == UNSET or self.regs[r] == K_CLASH or self.k.mir[self.regs[r]] != want:
            raise Refused(f"register {r} is read as another type than it was written")
        return have

    def small(self, n: int) -> int:
        """An int's word."""
        if not -(1 << 62) <= n < 1 << 62:
            raise Refused("a constant that is a large int")
        x = self.b.number(T_I64, 2 * n)
        return self.core("reinterpret int", [x]) if self.named else x

    def zero(self, t: int) -> int:
        if t == T_F64:
            return self.b.constant(FLOAT, T_F64, 0)
        if t == self.k.int:
            return self.small(0)
        if t == self.k.any:
            x = self.b.number(T_I64, 0)
            return self.core("reinterpret any", [x]) if self.named else x
        return self.b.number(t if self.named else self.kit.core[t], 0)

    def results(self, f: Func) -> list[int]:
        t = self.k.at(f.result)
        return [T_I8] if t == K_NONE else [self.mir(t), T_I8]

    def edge(self, to: int) -> tuple[int, int, list[int]]:
        """Where a way out goes: the block (-1: there is none yet), the version, and what its parameters get."""
        before, self.regs = self.regs, self.regs_after
        want = self.wanted(to, self.regs)
        have = self.before[to]
        k = len(have) - 1
        for i in range(len(have)):
            if self.alike(have[i], want):
                k = i
                break
        args: list[int] = []
        there = have[k]
        for r in range(len(there)):
            if there[r] != UNSET and there[r] != K_NONE and there[r] != K_CLASH:
                args.append(self.value(r, there[r]))
        self.regs = before
        return self.made[to][k], k, args

    def note(self, to: int, k: int, e: int) -> None:
        """An edge to a block that is not there yet."""
        if e >= 0 and self.made[to][k] < 0:
            self.ways[to][k].append(e)

    def go(self, to: int) -> None:
        block, k, args = self.edge(to)
        self.note(to, k, self.b.go(block, args))

    def branch(self, c: int, yes: int, no: int) -> None:
        """To one of two blocks of the bytecode."""
        a, i, some = self.edge(yes)
        b, j, others = self.edge(no)
        e, f = self.b.branch(c, a, some, b, others)
        self.note(yes, i, e)
        self.note(no, j, f)

    def compared(self, which: int, x: int, y: int, floats: bool, small: bool = False) -> int:
        """`x op y`, op by its place in CONDITIONS."""
        if floats:
            return self.core(FLOAT_CONDITIONS[which], [x, y])
        if which == 4 or which == 3:  # gt, le
            x, y = y, x
        if small:
            c = self.op("py::int::fast_eq" if which < 2 else "py::int::fast_lt", [x, y])[0]
        else:
            c = self.tried("py::int::eq" if which < 2 else "py::int::lt", [x, y])
        if which == 1 or which == 3 or which == 5:
            return self.core("not", [c, self.b.number(T_I8, 0)])
        return c

    def item(self, xs: int, i: int) -> int:
        return self.checked("py::list::index", [xs, i])

    def one(self, pc: int) -> None:
        op, a, b, c = self.parts(pc)
        k = self.f.code[pc] >> 16
        nxt = self.at[pc]
        out = -1
        m = self.b
        K = self.k
        if op == NOP or op == LOADNIL:
            pass
        elif op == MOV:
            out = self.env[b]
        elif op == LOADK:
            out = self.one_constant(pc, a, k)
        elif op == LOADI:
            out = self.small(k - 32768)
        elif op == LOADB:
            out = m.number(T_I8, b)
        elif ADDI <= op <= BXOR and op != POWI or op in [NEGI, INVI]:
            out = self.one_int(op, b, c)
        elif ADDF <= op <= MULF or op in [DIVF, NEGF, I2F]:
            out = self.one_float(op, b, c)
        elif EQI <= op <= GEI or EQF <= op <= GEF or op == NOT:
            out = self.one_test(op, b, c)
        elif op in [JMP, LOOP, JT, JF, FORLT, FORGT] or JFEQI <= op <= JFGEF:
            if self.one_jump(pc, op, a, b, c, nxt):
                return
        elif op == CALL or op == CALLN:
            out = self.one_call(pc, op, a, b)
        elif op == NEW:
            out = self.runtime("snk_new", [m.number(T_I32, k)], [T_I32], [K.ref])
        elif op == GETF or op == SETF:
            out = self.one_field(op, a, b, c)
        elif op in [NEWLIST, LLEN, DLEN, STRLEN, NEWDICT, DSET, DGET] or LAPPENDI <= op <= LAPPENDR or LGETI <= op <= LGETR or LSETI <= op <= LSETR:
            out = self.one_container(pc, op, a, b, c)
        elif op == RET or op == RET0:
            t2 = K.at(self.f.result)
            back: list[int] = []
            if t2 != K_NONE:
                back.append(self.value(a, t2) if op == RET else self.zero(self.mir(t2)))
            m.give(back + [m.number(T_I8, 0)])
        elif op in [BOX, UNBOX, ANYIS, CMPIF]:
            out = self.one_box(pc, op, a, b, c)
        elif op == DYN:
            out = self.one_dynamic(pc, b)
        elif op == DYN2:
            out = self.two(pc, b, c)
        elif op == RAISE or op == NEWEXC:
            out = self.one_raise(pc, op, a, b, c)
        elif op == ABSF:
            out = self.core("fabs", [self.read(b, T_F64)])
        elif op == IS:
            out = self.core("same", [self.address(b), self.address(c)])
        elif op == GETG:
            out = self.runtime("snk_get_global", [m.number(T_I32, k)], [T_I32], [self.mir(self.regs_after[a])], ["reads(globals)"])
        elif op == SETG:
            self.runtime("snk_set_global", [m.number(T_I32, k), self.value(a, self.get(a))], [T_I32, self.held(a)], [], ["writes(globals)"])
        elif op in PLAIN:
            out = self.one_plain(pc, op, a, c)
        else:
            raise Refused(f"the instruction {op}")
        if WRITES[op]:
            self.env[a] = out

    def one_constant(self, pc: int, a: int, k: int) -> int:
        """LOADK: a constant, as a number where the code knows it."""
        m = self.b
        K = self.k
        out = -1
        if self.regs_after[a] == K_ANY:
            out = m.number(T_I64, self.image.raw[k])
            out = self.core("reinterpret any", [out]) if self.named else out
        elif k in self.image.raw:
            held, n = self.inside(self.image.raw[k]) if self.guarded and self.wants_any(pc) else (K_FLOAT, self.image.raw[k])
            out = self.small(n) if held <= K_INT else m.constant(FLOAT, T_F64, n)
        else:
            x = self.image.constants[k]
            if isinstance(x, float):
                out = m.real(T_F64, x)
            elif isinstance(x, int):
                out = self.small(x)
            else:
                out = self.runtime("snk_constant", [m.number(T_I32, k)], [T_I32], [K.ref])
        return out

    def one_int(self, op: int, b: int, c: int) -> int:
        """Arithmetic of ints."""
        K = self.k
        out = -1
        if ADDI <= op <= BXOR and op != POWI:
            name = "py::int::" + INT_WORDS[op]
            args = [self.read(b, K.int), self.read(c, K.int)]
            out = self.checked(name, args) if op == FDIVI or op == MODI else self.tried(name, args, op <= MULI and self.small_ones(b, c))
        else:  # 0 - x, and -1 - x
            out = self.tried("py::int::sub", [self.small(0 if op == NEGI else -1), self.read(b, K.int)], self.small_ones(b, b))
        return out

    def one_float(self, op: int, b: int, c: int) -> int:
        """Arithmetic of floats, and an int made one."""
        K = self.k
        out = -1
        if ADDF <= op <= MULF:
            out = self.core("fadd" if op == ADDF else "fsub" if op == SUBF else "fmul", [self.read(b, T_F64), self.read(c, T_F64)])
        elif op == DIVF:
            out = self.checked("py::float::div", [self.read(b, T_F64), self.read(c, T_F64)])
        elif op == NEGF:
            out = self.core("fneg", [self.read(b, T_F64)])
        else:
            if self.regs[b] == K_SMALL:
                out = self.op("py::int::fast_to_f64", [self.read(b, K.int)])[0]
            else:
                out = self.checked("py::int::to_f64", [self.read(b, K.int)])
        return out

    def one_test(self, op: int, b: int, c: int) -> int:
        """A comparison, and `not`."""
        m = self.b
        K = self.k
        out = -1
        if EQI <= op <= GEI:
            out = self.compared(op - EQI, self.read(b, K.int), self.read(c, K.int), False, self.small_ones(b, c))
        elif EQF <= op <= GEF:
            out = self.compared(op - EQF, self.read(b, T_F64), self.read(c, T_F64), True)
        else:
            out = self.core("not", [self.read(b, T_I8), m.number(T_I8, 0)])
        return out

    def one_jump(self, pc: int, op: int, a: int, b: int, c: int, nxt: int) -> bool:
        """Jumps, branches and the step of a loop over a range."""
        K = self.k
        if op == JMP or op == LOOP:
            self.go(self.jump(pc))
        elif op == JT or op == JF:
            test = self.read(a, T_I8)
            if op == JT:
                self.branch(test, self.jump(pc), nxt)
            else:
                self.branch(test, nxt, self.jump(pc))
        elif JFEQI <= op <= JFGEF:
            floats = op >= JFEQF
            kind = T_F64 if floats else K.int
            test = self.compared(op - (JFEQF if floats else JFEQI), self.read(a, kind), self.read(b, kind), floats, self.small_ones(a, b))
            self.branch(test, nxt, self.jump(pc))
        else:
            i = self.tried("py::int::add", [self.read(a, K.int), self.read(c, K.int)], self.small_ones(a, c))
            test = self.compared(2 if op == FORLT else 4, i, self.read(b, K.int), False, self.small_ones(b, b))
            self.env[a] = i
            self.branch(test, self.jump(pc), nxt)
            return True
        return False

    def one_call(self, pc: int, op: int, a: int, b: int) -> int:
        """A call of a function or of a native."""
        K = self.k
        out = -1
        if op == CALL:
            callee = self.callee(pc)
            args = []
            types: list[int] = []
            for j in range(b):
                t = K.at(callee.params[j])
                args.append(self.value(a + j, t))
                types.append(K.ref if t == K_NONE else self.mir(t))
            got = self.called(callee.name, args, types, self.results(callee))
            self.leave_if(got[-1])
            out = got[0] if len(got) > 1 else -1
        else:
            native = self.native(pc)
            name = "snk_" + self.image.natives[self.f.code[pc + 1]].replace(".", "_").replace("sys:$", "sys_").replace("sys:", "")
            raises = native.effects is None or "raises" in native.effects
            args = []
            types = []
            for j in range(b):
                held = self.get(a + j)
                to = K_ANY if passed(native.params, j) == "a" and held > K_INT and held != K_BOOL else held
                args.append(self.value(a + j, to))
                types.append(K.ref if to == K_NONE else self.mir(to))
            nothing = self.regs_after[a] == K_NONE
            gives: list[int] = []
            if not nothing:
                gives.append(self.mir(self.regs_after[a]))
            out = self.runtime(name, args, types, gives + ([T_I8] if raises else []), native.effects)
            if raises:
                self.leave_if(out + len(gives))
            out = -1 if nothing else out
        return out

    def one_field(self, op: int, a: int, b: int, c: int) -> int:
        """A field of an object read or written."""
        m = self.b
        K = self.k
        out = -1
        ft = self.mir(self.field(b if op == GETF else a, c if op == GETF else b))
        p = self.pointer(self.read(b if op == GETF else a, K.ref))
        at = self.core("ptradd", [p, m.number(T_I64, self.header + 8 * (c if op == GETF else b))])
        if ft == T_I8:  # (the word of 0 or 1)
            if op == GETF:
                out = self.core("set", [self.core("load word", [at]), m.number(T_I64, 0)])
            else:
                self.core("store word", [self.core("select", [self.read(c, T_I8), m.number(T_I64, 2), m.number(T_I64, 0)]), at])
        elif op == GETF:
            out = self.core("load " + self.word_of(ft), [at])
        elif ft == T_F64:
            self.core("store float", [self.read(c, ft), at])
        else:  # (the write barrier; an int may be a large one)
            self.runtime("snk_store_" + ("int" if ft == K.int else "ref"), [at, self.read(c, ft)], [T_PTR, ft], [])
        return out

    def one_container(self, pc: int, op: int, a: int, b: int, c: int) -> int:
        """Lists, strs and dicts."""
        m = self.b
        K = self.k
        out = -1
        if op == NEWLIST:
            out = self.runtime("snk_list_new", [m.number(T_I32, self.f.code[pc + 1])], [T_I32], [K.ref])
            for j in range(c):
                self.append(out, self.have(b + j), self.mir(self.regs[b + j]))
        elif LAPPENDI <= op <= LAPPENDR:
            t = self.element(op - LAPPENDI)
            xs = self.read(a, K.ref)
            self.append(xs, self.read(b, t), t)
        elif LGETI <= op <= LGETR:
            xs = self.read(b, K.ref)
            out = self.op(f"py::list::get<{self.word(op - LGETI)}>", [xs, self.item(xs, self.read(c, K.int))])[0]
        elif LSETI <= op <= LSETR:
            t = self.element(op - LSETI)
            xs = self.read(a, K.ref)
            place = self.item(xs, self.read(b, K.int))
            if t == T_F64 or t == T_I8:
                self.op(f"py::list::set<{self.word(op - LSETI)}>", [xs, place, self.read(c, t)])
            else:
                self.runtime("snk_list_set_" + ("int" if t == K.int else "ref"), [xs, place, self.read(c, t)], [K.ref, T_I64, t], [])
        elif op == LLEN:
            out = self.op("py::list::len", [self.read(b, K.ref)])[0]
        elif op == DLEN or op == STRLEN:
            out = self.runtime("snk_dict_len" if op == DLEN else "snk_str_len", [self.read(b, K.ref)], [K.ref], [K.int])
        elif op == NEWDICT:
            out = self.runtime("snk_dict_new", [m.number(T_I32, b)], [T_I32], [K.ref])
        elif op == DSET:
            types = [K.ref, self.held(b), self.held(c)]
            self.runtime("snk_dict_set", [self.read(a, K.ref), self.have(b), self.have(c)], types, [])
        else:
            out = self.runtime("snk_dict_item", [self.read(b, K.ref), self.have(c)], [K.ref, self.held(c)], [self.mir(self.regs_after[a]), T_I8])
            self.leave_if(out + 1)
        return out

    def one_box(self, pc: int, op: int, a: int, b: int, c: int) -> int:
        """A value made an Any and back, its type asked, and an int compared with a float."""
        m = self.b
        K = self.k
        out = -1
        if op == BOX:
            out = self.value(b, self.regs_after[a])
        elif op == UNBOX:
            t = self.opened(pc, 0, b)
            to2 = self.regs_after[a]
            if t == K_ANY:
                if to2 > K_FLOAT:
                    raise Refused("an Any as another type")
                out = self.op("py::any::to_int" if to2 <= K_INT else "py::any::to_float", [self.env[b]], self.raised)[0]
            elif t == to2 or t == K_SMALL and to2 == K_INT:
                out = self.env[b]
            else:  # (it raises, or an int is taken for a float: as the general form does it)
                self.guard(m.number(T_I8, 1))
                out = self.zero(self.mir(to2))
        elif op == ANYIS:
            t = self.opened(pc, 0, b)
            if c or K.at(self.f.code[pc + 1]) != K_FLOAT:
                raise Refused("a test for another type than float")
            if t == K_ANY:
                no = self.op("py::any::try_float", [self.env[b]])[1]
                out = self.core("not", [no, m.number(T_I8, 0)])
            else:
                out = m.number(T_I8, 1 if t == K_FLOAT else 0)
        else:
            w1 = self.f.code[pc + 1]
            if w1 >= 8:
                if not self.guarded:
                    raise Refused("a float compared with an int")
                return self.compared(w1 - 8, self.read(b, T_F64), self.number(K_INT, self.read(c, K.int), True), True)
            x1, y1 = self.read(b, K.int), self.read(c, T_F64)
            if self.guarded:
                out = self.compared(w1, self.number(K_INT, x1, True), y1, True)
            else:
                out = self.runtime("snk_compare", [m.number(T_I32, w1), x1, y1], [T_I32, K.int, T_F64], [T_I8])
        return out

    def one_dynamic(self, pc: int, b: int) -> int:
        """A built-in function of dynamic code, and len() of an Any."""
        m = self.b
        K = self.k
        out = -1
        what = self.f.code[pc + 1] & 255
        if what == D_BUILTIN:
            out = self.runtime("snk_dyn_builtin", [m.number(T_I32, self.f.code[pc + 1] >> 8)], [T_I32], [K.any])
        else:
            t = self.opened(pc, 0, b)
            if K.all[t][0] == im.LIST:
                out = self.op("py::list::len", [self.env[b]])[0]
            else:
                out = self.runtime("snk_dyn_len", [self.convert(self.env[b], t, K_ANY)], [K.any], [K.int, T_I8])
                self.leave_if(out + 1)
        return out

    def one_raise(self, pc: int, op: int, a: int, b: int, c: int) -> int:
        """RAISE and NEWEXC."""
        m = self.b
        K = self.k
        out = -1
        if op == RAISE:
            self.runtime("snk_raise", [self.value(a, K_OBJECT)], [K.ref], [])
            m.go(self.raised, [])
        else:
            args = [m.number(T_I32, self.f.code[pc + 1])]
            types = [T_I32]
            if c:
                args.append(self.value(b, self.get(b)))
                types.append(self.held(b))
            out = self.runtime("snk_new_exception", args, types, [K.ref])
        return out

    def one_plain(self, pc: int, op: int, a: int, c: int) -> int:
        """An instruction that a function of the runtime does as the VM does."""
        m = self.b
        out = -1
        word2, told = PLAIN[op]
        args = []
        types = []
        for r in self.reads(pc):
            args.append(self.value(r, self.get(r)))
            types.append(self.held(r))
        if told:
            args.append(m.number(T_I32, self.f.code[pc + 1] if told == "word" else c))
            types.append(T_I32)
        nothing = not WRITES[op] or self.regs_after[a] == K_NONE
        gives = [T_I8] if nothing else [self.mir(self.regs_after[a]), T_I8]
        out = self.runtime("snk_" + word2, args, types, gives)
        self.leave_if(out + len(gives) - 1)
        out = -1 if nothing else out
        return out

    def small_ones(self, a: int, b: int) -> bool:
        return self.regs[a] == K_SMALL and self.regs[b] == K_SMALL

    def held(self, r: int) -> int:
        """MIR's type of what register r holds."""
        t = self.get(r)
        return self.k.ref if t == K_NONE else self.mir(t)

    def word(self, which: int) -> str:
        """Of a list's items."""
        return "int" if which == 0 else "float" if which == 1 else "bool" if which == 2 else "ref"

    def element(self, which: int) -> int:
        return self.k.int if which == 0 else T_F64 if which == 1 else T_I8 if which == 2 else self.k.ref

    def append(self, xs: int, x: int, t: int) -> None:
        kind = "int" if t == self.k.int else "float" if t == T_F64 else "bool" if t == T_I8 else "ref"
        self.runtime("snk_list_append_" + kind, [xs, x], [self.k.ref, t], [])

    def translate(self) -> Flat:
        """In the named form's shape, where that is wanted; else core MIR, with the ops' bodies in place."""
        if self.f.handlers:
            raise Refused("a function with handlers")
        k = self.k
        if self.whole:
            for i in range(len(self.f.params)):
                self.regs[i] = k.at(self.f.params[i])
        first = list(self.regs)
        self.decode()
        self.flow.at, self.flow.starts = self.at, self.starts
        self.liveness()
        if self.guarded:
            self.guarded = False
            self.types()
            self.guarded = True
            self.int = K_SMALL
            for r in range(len(first)):  # (it is tested where the function begins)
                if first[r] == K_INT and self.live[0] >> r & 1:
                    first[r] = K_SMALL
            self.regs = list(first)
        self.types()
        m = self.b
        m.start(m.block([]))
        self.raised = m.block([])
        for r in self.starts:
            self.made[r] = [-1] * len(self.before[r])
            some: list[list[int]] = []
            for _ in self.before[r]:
                none: list[int] = []
                some.append(none)
            self.ways[r] = some
        m.results = [t if self.named else self.kit.core[t] for t in self.results(self.f)]
        for r in range(len(first)):
            if first[r] != UNSET:
                t = self.mir(first[r])
                p = m.fresh(t if self.named else self.kit.core[t])
                m.params.append(p)
                self.env[r] = p
        if self.guarded:  # (a loop then asks no more whether its bound is small)
            self.pc = 0
            self.regs = list(first)
            for r in range(len(first)):
                if first[r] != UNSET and self.mir(first[r]) == k.int and self.live[0] >> r & 1:
                    self.tested("py::int::large", [self.env[r]])
        self.regs = self.regs_after = list(first)
        self.go(self.entry)
        lines = self.f.lines
        line = -1
        for s in self.starts:
            for v in range(len(self.before[s])):
                if not self.enter(s, v):
                    continue
                pcs = self.block(s)
                for pc in pcs:
                    line = 0 if pc == s else line
                    while line + 1 < len(lines) and lines[line + 1][0] <= pc:
                        line += 1
                    m.at = lines[line][1] if lines else 0
                    was = list(self.regs)
                    self.step(pc)
                    self.regs_after, self.regs = self.regs, was
                    self.pc, self.exit = pc, -1
                    self.one(pc)
                    self.regs = self.regs_after
                if self.jump(pcs[-1]) < 0 and self.f.code[pcs[-1]] & 255 not in LEAVES:
                    self.go(self.at[pcs[-1]])
        self.leave()
        m.at = 0
        if self.raised in m.to:
            m.start(self.raised)
            t = k.at(self.f.result)
            zeros: list[int] = []
            if t != K_NONE:
                zeros.append(self.zero(self.mir(t)))
            m.give(zeros + [m.number(T_I8, 1)])
        if self.named:
            m.drop_unreached()
        reduce_params(m)
        return m

    def enter(self, s: int, v: int) -> bool:
        """Begins version v of the block at s: what the registers hold. False: nothing leads there."""
        m = self.b
        self.regs = list(self.before[s][v])
        taken = [r for r in range(len(self.regs)) if self.regs[r] != UNSET and self.regs[r] != K_NONE and self.regs[r] != K_CLASH]
        types = [self.mir(self.regs[r]) for r in taken]
        if not self.named:
            types = [self.kit.core[t] for t in types]
        ways = self.ways[s][v]
        for r in range(len(self.env)):
            self.env[r] = -1
        if self.headed[s]:  # (ways from further down are not known yet)
            values = [m.fresh(t) for t in types]
            b = m.block(values)
            for e in ways:
                m.to[e] = b
            m.start(b)
            self.made[s][v] = b
        else:
            if not ways:
                return False
            values = m.enter(ways, types, len(types))
            self.made[s][v] = m.here
        for i in range(len(taken)):
            self.env[taken[i]] = values[i]
        return True


def begin(kinds: Kinds, name: str, guarded: bool, seen: dict[str, dict[int, list[str]]]) -> Front:
    """For a JIT: `improved()` of this is the function as core MIR; what it calls and leaves to is named by its calls."""
    front = Front(kinds, kinds.image.functions[name], guarded, -1, False)
    if name in seen:
        front.seen = seen[name]
    return front


def translate(image: Image, table: Table, names: list[str], guarded: bool = False, forced: tuple[str, int] = ("", -1), alone: bool = False, seen: dict[str, dict[int, list[str]]] | None = None, record: bool = False, direct: bool = False) -> Module:
    """These functions and those they call, as one module; guarded ones with the general forms they leave to.
    `alone`: what they call and leave to is only declared. `record`: the general form tells `snk_record` of the Anys
    it works on; what that saw is `seen`, by the function. `direct`: not the ops, but what a JIT makes of them, improved."""
    kinds = Kinds(image, table)
    module = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [])
    todo = list(names)
    declared: dict[str, Function] = {}
    done: dict[str, bool] = {}
    while todo:
        name = todo.pop()
        if name in done:
            continue
        done[name] = True
        front = Front(kinds, image.functions[name], guarded, -1, not direct)
        if seen is not None and name in seen:
            front.seen = seen[name]
        if record:
            front.recording = kinds.functions[name]
        if forced[0] == name:
            front.forced = forced[1]
        made = [front.improved() if direct else front.translate()]
        for pc in front.left if not alone else {}:
            rest = Front(kinds, image.functions[name], False, pc, not direct)
            rest.regs = list(front.left[pc])
            made.append(rest.improved() if direct else rest.translate())
        for f in made:
            for used in f.uses:
                declared[used] = f.uses[used]
            for b in f.order:
                for n in f.insts[b]:
                    sh = kinds.kit.all[f.shape[n]]
                    if f.shape[n] in kinds.kit.declared:
                        d = kinds.kit.declared[f.shape[n]]
                        declared[d.name] = d
                    elif sh.kind == shapes.CALL and sh.inst.callee != name:
                        if alone:
                            params = [Value(f"p{i}", kinds.kit.types[sh.args[i]]) for i in range(len(sh.args))]
                            declared[sh.inst.callee] = Function(sh.inst.callee, params, [kinds.kit.types[t] for t in sh.results], [], "import")
                        elif sh.inst.callee in image.functions:
                            todo.append(sh.inst.callee)
            fn = unflatten(f)
            fn.linkage = "export"
            module.functions.append(fn)
    if direct:
        module.structs = list(kinds.kit.structs.values())
        for d in declared.values():
            d.params = [Value(p.name, core_type(p.type)) for p in d.params]
            d.results = [core_type(t) for t in d.results]
    module.functions = list(declared.values()) + module.functions
    return module
