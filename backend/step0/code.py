# SPDX-License-Identifier: MIT
"""Step 0's one data structure, for MIR and LIR alike: a unit of blocks with parameters, whose
values are numbers. Thrown away with the rest of this directory (README.md)."""

from __future__ import annotations

# types: W a word nobody has read yet, I an int's word (twice the value), F a float
W = 0
I = 1
F = 2
NONE = 3

# MIR, core
ENTRY = 0  # what VM register `imm` holds at the unit's entry
PARAM = 1
KI = 2  # an int's word, `imm`
KF = 3  # a float's bits, `imm`
FADD = 4
FSUB = 5
FMUL = 6
FNEG = 7
FBITS = 9  # a float's bits as a word: an argument of a join whose other sides are none
POLL = 8  # rt.poll: leaves by its state when the VM wants the thread
# py: ints of any size, small or not
PY_ADD = 10
PY_SUB = 11
PY_MUL = 12
PY_AND = 13
PY_OR = 14
PY_XOR = 15
PY_MASK = 16  # py.int.mod by a power of two: a & imm
PY_I2F = 17
# what they become: machine integers and guards
SMALL = 20  # a, tested to be no big int's address; else leaves by its state
ADDO = 21  # add_ovf and spec.guard of its flag, one instruction (docs/design/mir-step0.md)
SUBO = 22
MULO = 23  # (a >> 1) * b
AND = 24
OR = 25
XOR = 26
I2F = 27
# LIR: x86-64's, where its operands are not MIR's
MOVI = 40  # d = imm
MOVSDK = 41  # d = the float whose bits are imm
ADDI = 42  # d = a + imm, leaving at an overflow
SUBI = 43
IMULI = 44  # d = a * imm, the same
ANDI = 45
ORI = 46
XORI = 47
TESTI = 48  # an ANDI whose result only a branch asks for: the flags alone

# conditions
EQ = 0
NE = 1
LT = 2
LE = 3
GT = 4
GE = 5

# a block's end
JUMP = 1
ICMP = 2  # to the first target where `a cond b`, else to the second
FCMP = 3
LEAVE = 4
ICMPI = 5  # LIR: b is a number

NAMES: dict[int, str] = {
    0: "entry", 2: "ki", 3: "kf", 4: "fadd", 5: "fsub", 6: "fmul", 7: "fneg", 8: "rt.poll", 9: "bits",
    10: "py.int.add", 11: "py.int.sub", 12: "py.int.mul", 13: "py.int.and", 14: "py.int.or", 15: "py.int.xor",
    16: "py.int.mask", 17: "py.int.to_f64", 20: "guard.small", 21: "add.guard_ovf", 22: "sub.guard_ovf",
    23: "mul.guard_ovf", 24: "and", 25: "or", 26: "xor", 27: "to_f64", 40: "mov", 41: "movsd", 42: "add.jo",
    43: "sub.jo", 44: "imul.jo", 45: "and", 46: "or", 47: "xor", 48: "test",
}  # fmt: skip
TYPES = ["W", "I", "F", "-"]
CONDS = ["eq", "ne", "lt", "le", "gt", "ge"]


class Inst:
    """An instruction and the value it gives; `Unit.vals` has it at the value's number."""

    def __init__(self, op: int, ty: int, a: int, b: int, imm: int, state: int) -> None:
        self.op = op
        self.ty = ty
        self.a = a
        self.b = b
        self.imm = imm
        self.state = state


class State:
    """Go on at `pc` with these registers written: regs[i] = vals[i]."""

    def __init__(self, pc: int, regs: list[int], vals: list[int]) -> None:
        self.pc = pc
        self.regs = regs
        self.vals = vals


class Block:
    def __init__(self) -> None:
        self.params: list[int] = []
        self.insts: list[int] = []
        self.end = 0
        self.cond = 0
        self.a = -1
        self.b = -1
        self.imm = 0
        self.to0 = -1
        self.to1 = -1
        self.args0: list[int] = []
        self.args1: list[int] = []
        self.state = -1
        self.head = False  # a loop's


class Unit:
    def __init__(self) -> None:
        self.vals: list[Inst] = []
        self.blocks: list[Block] = []  # in reverse postorder, the entry first
        self.states: list[State] = []
        self.why = ""  # it is refused
        self.entry = 0  # the pc it is entered at

    def new(self, op: int, ty: int, a: int, b: int, imm: int, state: int) -> int:
        self.vals.append(Inst(op, ty, a, b, imm, state))
        return len(self.vals) - 1


def show_args(u: Unit, args: list[int]) -> str:
    return "(" + ", ".join([f"%{v}" for v in args]) + ")"


def show_state(u: Unit, s: int) -> str:
    st = u.states[s]
    return f"pc {st.pc} {{" + ", ".join([f"r{st.regs[i]}: %{st.vals[i]}" for i in range(len(st.regs))]) + "}"


def show(u: Unit) -> str:
    out: list[str] = []
    for n, b in enumerate(u.blocks):
        params = ", ".join([f"{TYPES[u.vals[p].ty]} %{p}" for p in b.params])
        out.append(f"@b{n}({params}):")
        for v in b.insts:
            i = u.vals[v]
            text = f"    %{v}: {TYPES[i.ty]} = {NAMES[i.op]}"
            if i.a >= 0:
                text += f" %{i.a}"
            if i.b >= 0:
                text += f", %{i.b}"
            if i.imm != 0 or i.op == ENTRY or i.op == KI or i.op == KF:
                text += f" #{i.imm}"
            if i.state >= 0:
                text += "  else " + show_state(u, i.state)
            out.append(text)
        if b.end == JUMP:
            out.append(f"    br @b{b.to0}{show_args(u, b.args0)}")
        elif b.end == LEAVE:
            out.append(f"    spec.exit {show_state(u, b.state)}")
        else:
            right = f"#{b.imm}" if b.end == ICMPI else f"%{b.b}"
            left = f"%{b.a}" if b.a >= 0 else "(the flags)"
            kind = "fcmp" if b.end == FCMP else "icmp"
            out.append(
                f"    brif {kind} {CONDS[b.cond]} {left}, {right}, @b{b.to0}{show_args(u, b.args0)}, "
                f"@b{b.to1}{show_args(u, b.args1)}"
            )
    return "\n".join(out) + "\n"
