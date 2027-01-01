# SPDX-License-Identifier: MIT
"""Rows of x86-64's instructions as text that an assembler reads (GNU's, in Intel's syntax): to read what was made, to test the bytes against another
assembler, and one day for code made ahead of time. The JIT does not have it.

    rows, _ = write_rows(functions)
    print(text_of(rows))
"""

from __future__ import annotations

from snkgen.rows import *
from snkx64.asm import *

R64 = ["rax", "rcx", "rdx", "rbx", "rsp", "rbp", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"]
R32 = ["eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi"] + [f"r{k}d" for k in range(8, 16)]
R8L = ["al", "cl", "dl", "bl", "spl", "bpl", "sil", "dil"] + [f"r{k}b" for k in range(8, 16)]
SIZES = {"64": "qword ptr ", "32": "dword ptr ", "8": "byte ptr "}


def register(kind: str, r: int) -> str:
    if kind[0] == "x":
        return f"xmm{r}"
    return (R64 if kind.endswith("64") else R32 if kind.endswith("32") else R8L)[r]


def signed(offset: int) -> str:
    return "" if offset == 0 else f" + {offset}" if offset > 0 else f" - {-offset}"


def inst(form: int, reg: int, other: str, imm: int) -> str:
    """`other`: the operand that may be memory: a register's number, or memory in brackets."""
    f = FORMS[form >> INDEX]
    out: list[str] = []
    for kind in f.operands:
        if kind == "cl":
            out.append("cl")
        elif kind[0] == "i":
            out.append(str(imm))
        elif kind[0] in "rx" and kind[:2] not in ["rm", "xm"]:
            out.append(register(kind, reg))
        else:
            size = "" if kind == "m" or kind == "xm128" else SIZES[kind.lstrip("rmx")]
            out.append(size + other if other[0] == "[" else register(kind, int(other)))
    name = f.name[:-2] + CONDITION_NAMES[(form & 255) - (f.word & 255)] if f.name.endswith("cc") else f.name
    return ("    " + name + " " + ", ".join(out)).rstrip()


def line(rows: Rows, k: int) -> str:
    """The row that begins at k; "" for one that says nothing to an assembler."""
    first, what, b, offset, imm = rows.all[k : k + WIDTH]
    kind, index, a = first & (1 << KIND) - 1, first >> KIND & 255, (first >> WHO) - 1
    if kind == REG:
        return inst(what, a, f"[rsp{signed(-8 * (b + 1))}]" if b < 0 else str(b) if b < POOL else f"[rip + .P{b - POOL}]", imm)
    if kind == MEM:
        return inst(what, a, f"[{R64[b]}{f' + {1 << (index >> 5)}*{R64[(index & 31) - 1]}' if index else ''}{signed(offset)}]", imm)
    if kind == NEAR_:
        return inst(what, a, f'[rip + "{rows.names[b]}"{signed(offset)}]', imm)
    if kind == ADDRESS:
        return f'    movabs {R64[a]}, offset "{rows.names[b]}"'
    if kind == LABEL:
        return f".L{a}:"
    if kind == ALIGN:
        return "    .p2align 4, 0xcc" if what else "    .p2align 4"
    if kind == SOURCE:
        return ""
    return {JUMP: f"    jmp .L{a}", JUMP_IF: f"    j{CONDITION_NAMES[what]} .L{a}", CALL_LABEL: f"    call .L{a}", CALL_NEAR: f'    call "{rows.names[a] if kind == CALL_NEAR else ""}"'}[kind]


def text_of(rows: Rows) -> str:
    lines = [line(rows, k) for k in range(0, rows.used, WIDTH)]
    pool = [f".P{k}: .quad {rows.pool[k] if k not in rows.addresses else '"' + rows.addresses[k] + '"'}" for k in range(len(rows.pool))]
    return "\n".join(["    .intel_syntax noprefix", *[x for x in lines if x], *(["    .p2align 4", *pool] if pool else [])]) + "\n"
