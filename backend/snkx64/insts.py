# SPDX-License-Identifier: MIT
"""x86-64's instructions, a line for each: what `encode.py` makes bytes of, `listing.py` text, and `tests/insts_test.py` its tests.

    form("add", "b:r64 r:rm64", "W 03 /r", "wf")

**Operands**, in Intel's order: `w` written, `r` read, `b` both, and what it may be: `r64` `r32` `r8` a register, `rm64` `rm32` `rm8` one or memory,
`x` a float's register, `xm64` one or 8 bytes of memory, `xm128` the whole register, `m` an address, `i8` `i32` `i64` a number, `cl`.
**Encoding**, as Intel's manual writes it: prefixes, `W` for REX.W, the instruction's bytes, `/r` or a digit, `+r` for a register in the last byte. A name
that ends with `cc`: a condition is added to the last byte.
**The rest**: registers that are not said (`r:rax`, `b:rdx`), and flags: `wf` written, `rf` read.

An instruction's number, which `form` gives, holds all that its bytes want (`word`). A new line here is a new instruction, and is tested.
"""

from __future__ import annotations

# where it is in the number: the last byte of the instruction, then these; `form >> INDEX` is its place in FORMS
TWO = 1 << 8  # 0x0F before that byte
DIGIT = 9  # three bits
WIDE = 1 << 12
BYTE_RM = 1 << 13  # sil, dil and their like need a REX: as the operand that may be memory, as the other
BYTE_REG = 1 << 14
PREFIX = 16  # eight bits
TAIL = 24  # four bits: how many bytes of a number are behind it
SHORT = 1 << 28  # its register is in its last byte
BARE = 1 << 29  # it has no operand
INDEX = 32


class Form:
    def __init__(self, name: str, operands: str, encoding: str, more: str) -> None:
        self.name = name
        self.operands = [x.split(":")[1] for x in operands.split()]
        self.how = [x.split(":")[0] for x in operands.split()]
        self.encoding = encoding
        self.more = more.split()
        self.word = word_of(self.operands, encoding)


def word_of(operands: list[str], encoding: str) -> int:
    out = 0 if operands else BARE
    parts = encoding.split()
    for i in range(len(parts)):
        p = parts[i]
        if p == "W":
            out |= WIDE
        elif p == "0F":
            out |= TWO
        elif p in ["66", "F2"] and i == 0 and len(parts) > 1:
            out |= int(p, 16) << PREFIX
        elif p[0] == "/":
            out |= 0 if p == "/r" else int(p[1:]) << DIGIT
        elif p == "+r":
            out |= SHORT
        else:
            out |= int(p, 16)
    for o in operands:
        out |= BYTE_RM if o == "rm8" else BYTE_REG if o == "r8" else int(o[1:]) // 8 << TAIL if o[0] == "i" else 0
    return out


FORMS: list[Form] = []


def form(name: str, operands: str, encoding: str, more: str = "") -> int:
    f = Form(name, operands, encoding, more)
    f.word |= len(FORMS) << INDEX
    FORMS.append(f)
    return f.word


# ---- ints

MOV = form("mov", "w:r64 r:rm64", "W 8B /r")
MOV32 = form("mov", "w:r32 r:rm32", "8B /r")
MOV_TO = form("mov", "w:rm64 r:r64", "W 89 /r")
MOV8_TO = form("mov", "w:rm8 r:r8", "88 /r")
MOV_I = form("mov", "w:rm64 r:i32", "W C7 /0")
MOV32_I = form("mov", "w:r32 r:i32", "B8 +r")
MOV_I64 = form("movabs", "w:r64 r:i64", "W B8 +r")
MOVZX8 = form("movzx", "w:r32 r:rm8", "0F B6 /r")
LEA = form("lea", "w:r64 r:m", "W 8D /r")
PUSH = form("push", "r:r64", "50 +r", "b:rsp")
POP = form("pop", "w:r64", "58 +r", "b:rsp")
PUSHF = form("pushf", "", "9C", "b:rsp rf")
POPF = form("popf", "", "9D", "b:rsp wf")

# these by the digit that x86 has for them
ADD_, OR_, ADC_, SBB_, AND_, SUB_, XOR_, CMP_ = range(8)
ALU_NAMES = ["add", "or", "adc", "sbb", "and", "sub", "xor", "cmp"]


def alu(digit: int, operands: str, encoding: str) -> int:
    name = ALU_NAMES[digit]
    return form(name, ("r:" if name == "cmp" else "b:") + operands, encoding, "rf wf" if name in ["adc", "sbb"] else "wf")


ALU = [alu(k, "r64 r:rm64", f"W {8 * k + 3:02X} /r") for k in range(8)]
ALU_I8 = [alu(k, "rm64 r:i8", f"W 83 /{k}") for k in range(8)]
ALU_I32 = [alu(k, "rm64 r:i32", f"W 81 /{k}") for k in range(8)]
CMP8_I = form("cmp", "r:rm8 r:i8", "80 /7", "wf")
TEST = form("test", "r:rm64 r:r64", "W 85 /r", "wf")
TEST_I = form("test", "r:rm64 r:i32", "W F7 /0", "wf")
TEST32_I = form("test", "r:rm32 r:i32", "F7 /0", "wf")
IMUL = form("imul", "b:r64 r:rm64", "W 0F AF /r", "wf")
IMUL_I = form("imul", "w:r64 r:rm64 r:i32", "W 69 /r", "wf")
CQO = form("cqo", "", "W 99", "r:rax w:rdx")
IMUL_HI = form("imul", "r:rm64", "W F7 /5", "b:rax w:rdx wf")
IDIV = form("idiv", "r:rm64", "W F7 /7", "b:rax b:rdx wf")

SHL_, SHR_, SAR_ = 4, 5, 7
SHIFTS = [0, 1, 2, 3, 4, 5, 4, 7]  # (Intel names no digit 6: it is shl's)
SHIFT_NAMES = ["rol", "ror", "rcl", "rcr", "shl", "shr", "", "sar"]
SHIFT_I = [form(SHIFT_NAMES[k], "b:rm64 r:i8", f"W C1 /{k}", "rf wf" if k in [2, 3] else "wf") for k in SHIFTS]
SHIFT_CL = [form(SHIFT_NAMES[k], "b:rm64 r:cl", f"W D3 /{k}", "rf wf" if k in [2, 3] else "wf") for k in SHIFTS]

# with a condition
O, NO, B, AE, E, NE_, BE, A, S, NS, P, NP, L, GE, LE, G = range(16)
CONDITION_NAMES = ["o", "no", "b", "ae", "e", "ne", "be", "a", "s", "ns", "p", "np", "l", "ge", "le", "g"]
SETCC = form("setcc", "w:rm8", "0F 90 /0", "rf")
CMOVCC = form("cmovcc", "b:r64 r:rm64", "W 0F 40 /r", "rf")

# ---- floats of 64 bits

MOVSD = form("movsd", "w:x r:m64", "F2 0F 10 /r")
MOVSD_TO = form("movsd", "w:m64 r:x", "F2 0F 11 /r")
MOVAPS = form("movaps", "w:x r:xm128", "0F 28 /r")
ADDSD = form("addsd", "b:x r:xm64", "F2 0F 58 /r")
MULSD = form("mulsd", "b:x r:xm64", "F2 0F 59 /r")
SUBSD = form("subsd", "b:x r:xm64", "F2 0F 5C /r")
DIVSD = form("divsd", "b:x r:xm64", "F2 0F 5E /r")
SQRTSD = form("sqrtsd", "w:x r:xm64", "F2 0F 51 /r")
UCOMISD = form("ucomisd", "r:x r:xm64", "66 0F 2E /r", "wf")
ANDPD = form("andpd", "b:x r:xm128", "66 0F 54 /r")
XORPD = form("xorpd", "b:x r:xm128", "66 0F 57 /r")
PXOR = form("pxor", "b:x r:xm128", "66 0F EF /r")
CVTSI2SD = form("cvtsi2sd", "w:x r:rm64", "F2 W 0F 2A /r")  # (the upper half stays: it waits for what the register held)
MOVQ_TO = form("movq", "w:rm64 r:x", "66 W 0F 7E /r")
MOVQ = form("movq", "w:x r:rm64", "66 W 0F 6E /r")

# ---- where it goes on (jumps to labels are `Asm`'s own: jump, jump_if, call)

CALL_R = form("call", "r:rm64", "FF /2")  # (what the convention lets it change is not said here)
RET_ = form("ret", "", "C3")
UD2 = form("ud2", "", "0F 0B")
INT3 = form("int3", "", "CC")
