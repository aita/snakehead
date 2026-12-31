# SPDX-License-Identifier: MIT
"""The bytes that `asm.py` writes, and beside them the same as text that an assembler reads (GNU's, in Intel's syntax): to read what was made, and
to test the bytes against another assembler. The JIT does not have it.

    asm = Listing()
    compile_flat(functions, asm=asm)
    print(asm.text())
"""

from __future__ import annotations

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


class Listing(Asm):
    def __init__(self) -> None:
        super().__init__()
        self.lines: list[str] = []

    def said(self, form: int, reg: int, other: str, imm: int) -> None:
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
        self.lines.append(("    " + name + " " + ", ".join(out)).rstrip())

    def put(self, form: int, reg: int, rm: int, imm: int = 0) -> None:
        super().put(form, reg, rm, imm)
        self.said(form, reg, f"[rsp{signed(-8 * (rm + 1))}]" if rm < 0 else str(rm) if rm < 16 else f"[rip + .P{rm - POOL}]", imm)

    def near(self, form: int, reg: int, name: str, offset: int, imm: int = 0) -> None:
        super().near(form, reg, name, offset, imm)
        self.said(form, reg, f'[rip + "{name}"{signed(offset)}]', imm)

    def at(self, form: int, reg: int, base: int, offset: int, index: int = -1, scale: int = 0, imm: int = 0) -> None:
        super().at(form, reg, base, offset, index, scale, imm)
        self.said(form, reg, f"[{R64[base]}{f' + {1 << scale}*{R64[index]}' if index >= 0 else ''}{signed(offset)}]", imm)

    def short(self, form: int, r: int, imm: int = 0) -> None:
        super().short(form, r, imm)
        self.said(form, r, "", imm)

    def bare(self, form: int) -> None:
        super().bare(form)
        self.said(form, 0, "", 0)

    def symbol(self, to: int, name: str) -> None:
        super().symbol(to, name)
        self.lines.append(f'    movabs {R64[to]}, offset "{name}"')

    def align(self) -> None:
        super().align()
        self.lines.append("    .p2align 4")

    def here(self, label: int) -> None:
        super().here(label)
        self.lines.append(f".L{label}:")

    def jump(self, label: int) -> None:
        super().jump(label)
        self.lines.append(f"    jmp .L{label}")

    def jump_if(self, cond: int, label: int) -> None:
        super().jump_if(cond, label)
        self.lines.append(f"    j{CONDITION_NAMES[cond]} .L{label}")

    def call(self, label: int) -> None:
        super().call(label)
        self.lines.append(f"    call .L{label}")

    def call_near(self, name: str) -> None:
        super().call_near(name)
        self.lines.append(f'    call "{name}"')

    def text(self) -> str:
        pool = [f".P{k}: .quad {self.pool[k]}" for k in range(len(self.pool))]
        return "\n".join(["    .intel_syntax noprefix", *self.lines, *(["    .p2align 4", *pool] if pool else [])]) + "\n"
