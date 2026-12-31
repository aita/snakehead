# SPDX-License-Identifier: MIT
"""Compiles the baseline JIT's stencils (stencils.cpp) into a C++ header of bytes and holes
(docs/design/jit.md).

    python runtime/vm/jit/build_stencils.py -o DIR/jit_stencils.h [--cxx clang++] [--machine aarch64]

clang compiles stencils.cpp to assembly; here each function's blocks are parted into its hot path
(the entry down to the jump to the next instruction, whose jump is dropped: the next instruction's
code follows) and the rest, its cold part, which jit.inc puts after the whole function's hot code.
Then the assembler makes an object, whose relocations are the holes.

A program compiled to C++ that loads modules has the same header of the compiler's own (compiler/ocaml/src/driver/stencils.ml), so that its
build needs no Python: a change here is one there. tests/loading_test.py compares them.
"""
from __future__ import annotations

import argparse
import pathlib
import re
import struct
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent

NEXT = "J_CONT"


class Target:
    """What the parting of the assembly and the holes ask of a processor. (Always for Linux: only the bytes are used, and a stencil's
    way of passing its arguments is the same on a Mac.)"""
    triple: str
    flags: list[str]
    comment: str
    go: str         # a jump, and where to
    cond: str       # a jump on a condition: all before where to, and where to
    ends: str       # control does not go on after it
    kinds: dict[int, str]   # the relocations' names as holes (jit.inc: fill)
    names: list[str]        # ... in the header's order

    def inverse(self, head: str) -> str | None:
        """a condition's jump turned round"""
        raise NotImplementedError

    def far(self, line: str) -> list[str]:
        """a jump on a condition that leaves its section, as it reaches any place of a function's code"""
        return [line]


class X86(Target):
    # -fno-pic -mcmodel=small: a hole that is a register's offset or a small constant is a 32-bit
    # displacement or immediate (R_X86_64_32S), as short as x86-64 has one for a symbol
    triple = "x86_64-unknown-linux-gnu"
    flags = ["-fcf-protection=none"]
    comment = "#"
    go = r"jmpq? (\S+)$"
    cond = r"(j(?!mp)\w+) (\S+)$"
    ends = r"(jmp|jmpq|ret|retq|ud2)\b"
    kinds = {1: "ABS64", 2: "PC32", 4: "PC32", 10: "ABS32U", 11: "ABS32S"}
    names = ["ABS64", "PC32", "ABS32U", "ABS32S"]
    turned = {"e": "ne", "ne": "e", "l": "ge", "ge": "l", "le": "g", "g": "le", "b": "ae", "ae": "b", "be": "a",
              "a": "be", "s": "ns", "ns": "s", "o": "no", "no": "o", "p": "np", "np": "p"}

    def inverse(self, head: str) -> str | None:
        return "j" + self.turned[head[1:]] if head[1:] in self.turned else None


class Arm64(Target):
    # x18 is the system's on a Mac; x15 is what far() takes. (__declspec: REG, stencils.cpp)
    triple = "aarch64-unknown-linux-gnu"
    flags = ["-mbranch-protection=none", "-ffixed-x15", "-ffixed-x18", "-fdeclspec"]
    comment = "//"
    go = r"b (\S+)$"
    cond = r"(b\.\w+|cbn?z \w+,|tbn?z \w+, #\d+,) (\S+)$"
    ends = r"(b|br|ret|brk)( |$)"
    kinds = {263: "G0", 264: "G0_NC", 265: "G1", 266: "G1_NC", 267: "G2", 268: "G2_NC", 269: "G3", 275: "PAGE", 277: "LOW", 278: "LOW_1",
             284: "LOW_2", 285: "LOW_4", 286: "LOW_8", 299: "LOW_16", 280: "BRANCH19", 282: "BRANCH26", 283: "CALL26"}
    names = list(kinds.values())
    turned = {"eq": "ne", "ne": "eq", "hs": "lo", "lo": "hs", "mi": "pl", "pl": "mi", "vs": "vc", "vc": "vs", "hi": "ls", "ls": "hi",
              "ge": "lt", "lt": "ge", "gt": "le", "le": "gt"}

    def inverse(self, head: str) -> str | None:
        if head.startswith("b."):
            return "b." + self.turned[head[2:]] if head[2:] in self.turned else None
        return head.replace("bnz", "bz", 1) if "bnz" in head else head.replace("bz", "bnz", 1)

    def far(self, line: str) -> list[str]:
        # a test of a bit reaches 32 KiB, of a register 1 MiB
        if not (m := re.match(r"tb(n?z) ([wx])(\w+), #(\d+), (\S+)$", line)):
            return [line]
        return [f"and {m.group(2)}15, {m.group(2)}{m.group(3)}, #{1 << int(m.group(4)):#x}", f"cb{m.group(1)} {m.group(2)}15, {m.group(5)}"]


TARGETS = {"x86_64": X86(), "aarch64": Arm64()}
target: Target = TARGETS["x86_64"]


def flags() -> list[str]:
    return [f"--target={target.triple}", "-std=c++20", "-O2", "-fno-pic", "-mcmodel=small", "-fno-exceptions", "-fno-rtti",
            "-fno-asynchronous-unwind-tables", "-fomit-frame-pointer", "-fno-stack-protector", "-fno-jump-tables", "-ffp-contract=off",
            "-ffreestanding", "-fno-builtin", "-Wall", *target.flags]


class Block:
    def __init__(self, label: str | None) -> None:
        self.labels = [label] if label else []
        self.lines: list[str] = []

    def ends(self) -> bool:
        """whether control never falls out of it into the next block"""
        return bool(self.lines) and re.match(target.ends, self.lines[-1]) is not None


def blocks_of(lines: list[str]) -> list[Block]:
    out = [Block(None)]
    for raw in lines:
        ln = raw.split(target.comment)[0].strip()
        if not ln or ln.startswith(".p2align"):
            continue
        m = re.match(r"(\.L\w+):$", ln)
        if m:
            if out[-1].lines:
                out.append(Block(m.group(1)))
            else:
                out[-1].labels.append(m.group(1))
            continue
        if ln.startswith("."):
            raise SystemExit(f"build_stencils: a directive inside a stencil: {ln}")
        if out[-1].ends():   # (unreachable, or reached by fall through of nothing)
            out.append(Block(None))
        out[-1].lines.append(re.sub(r"\s+", " ", ln))
    return [b for b in out if b.lines]


def tidy(blocks: list[Block]) -> None:
    # `jcc J_CONT; jmp X`: the condition turned round, the fall through the next instruction's
    for b in blocks:
        if len(b.lines) < 2 or not (m := re.match(target.go, b.lines[-1])) or m.group(1) == NEXT or m.group(1).startswith("*"):
            continue
        c = re.match(target.cond, b.lines[-2])
        if c and c.group(2) == NEXT and (turned := target.inverse(c.group(1))):
            # (an unordered comparison's pair, jne and jp, stays as it is: two conditions)
            if len(b.lines) > 2 and re.match(target.cond, b.lines[-3]):
                continue
            b.lines[-2:] = [f"{turned} {m.group(1)}", *b.lines[-1:]]
            b.lines[-1] = b.lines[-1].replace(m.group(1), NEXT)


def thread(blocks: list[Block]) -> list[Block]:
    # a jump to a block that only jumps out goes there itself; such a block nothing reaches is dropped
    to = {lb: m.group(1) for b in blocks if len(b.lines) == 1 and (m := re.match(target.go, b.lines[0])) and m.group(1).startswith("J_") for lb in b.labels}
    for b in blocks:
        b.lines = [ln[: m.start(m.lastindex)] + to[m.group(m.lastindex)]
                   if (m := re.match(target.go, ln) or re.match(target.cond, ln)) and m.group(m.lastindex) in to else ln for ln in b.lines]
    return [b for k, b in enumerate(blocks) if not (k > 0 and b.labels and all(lb in to for lb in b.labels) and blocks[k - 1].ends())]


def goes_on(b: Block) -> bool:
    return (m := re.match(target.go, b.lines[-1])) is not None and m.group(1) == NEXT


def part(blocks: list[Block]) -> tuple[list[Block], list[Block]]:
    """hot: up to the first block that goes on to the next instruction (else the first that ends)"""
    first = next((i for i, b in enumerate(blocks) if goes_on(b)), None)
    if first is None:
        first = next((i for i, b in enumerate(blocks) if b.ends()), len(blocks) - 1)
    return blocks[: first + 1], blocks[first + 1:]


def split_assembly(text: str) -> tuple[str, list[str]]:
    names: list[str] = []
    out: list[str] = []
    rest: list[str] = []
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        m = re.match(r"([A-Z]\w*):", lines[i])
        if not m:
            rest.append(lines[i])
            i += 1
            continue
        name = m.group(1)
        i += 1
        body = []
        while not re.match(r"\.Lfunc_end\d+:", lines[i]):
            body.append(lines[i])
            i += 1
        i += 1
        blocks = thread(blocks_of(body))
        tidy(blocks)
        hot, cold = part(blocks)
        if goes_on(hot[-1]):
            hot[-1].lines.pop()
        names.append(name)
        for sect, bs in (("hot", hot), ("cold", cold)):
            out.append(f'.section .{sect}.{name},"ax",@progbits')
            here = {lb for b in bs for lb in b.labels}
            for b in bs:
                out += [f"{lb}:" for lb in b.labels]
                for ln in b.lines:
                    c = re.match(target.cond, ln)
                    out += ["\t" + x for x in ([ln] if c is None or c.group(2) in here else target.far(ln))]
    # the constants LLVM put in memory (.LCPI...), their sections as they were
    consts: list[str] = []
    keep = False
    for ln in rest:
        s = ln.strip()
        if s.startswith(".section"):
            keep = ".rodata" in s
        elif s.startswith(".text"):
            keep = False
        if keep and not s.startswith((".globl", ".type", ".size")):
            consts.append(ln)
    return "\n".join(consts + out) + "\n", names


def read_object(data: bytes) -> tuple[dict[str, bytes], dict[str, list[tuple[int, int, str, int]]]]:
    """the sections' bytes and their relocations: (offset, type, symbol or section, addend)"""
    shoff, = struct.unpack_from("<Q", data, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    heads = [struct.unpack_from("<IIQQQQIIQQ", data, shoff + k * shentsize) for k in range(shnum)]
    strtab = heads[shstrndx][4]

    def cstr(at: int) -> str:
        return data[at: data.index(b"\0", at)].decode()

    names = [cstr(strtab + h[0]) for h in heads]
    symtab = next(k for k, h in enumerate(heads) if h[1] == 2)
    symstr = heads[heads[symtab][6]][4]
    syms: list[tuple[str, int]] = []
    for at in range(heads[symtab][4], heads[symtab][4] + heads[symtab][5], 24):
        n, info, _, shndx, value, _ = struct.unpack_from("<IBBHQQ", data, at)
        if shndx != 0 and shndx < shnum:   # a section's or a local label's
            syms.append((names[shndx], value))
        else:
            syms.append((cstr(symstr + n), 0))
    sections = {names[k]: data[h[4]: h[4] + h[5]] for k, h in enumerate(heads) if h[1] == 1}
    relocs: dict[str, list[tuple[int, int, str, int]]] = {}
    for h in heads:
        if h[1] != 4:   # SHT_RELA
            continue
        rs = relocs.setdefault(names[h[7]], [])
        for at in range(h[4], h[4] + h[5], 24):
            off, info2, add = struct.unpack_from("<QQq", data, at)
            sym, base = syms[info2 >> 32]
            rs.append((off, info2 & 0xFFFFFFFF, sym, add + base))
    return sections, relocs


def main() -> int:
    global target
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--out", type=pathlib.Path, required=True)
    ap.add_argument("--cxx", default="clang++")
    ap.add_argument("--machine", choices=list(TARGETS), default="x86_64", help="the processor the code is for (x86_64)")
    ap.add_argument("--gc", choices=["mini", "incremental"], default="mini", help="the collector the VM is built with (build.py --gc)")
    ap.add_argument("--border", action="store_true", help="for the VM in a program compiled to C++ (docs/design/vm-in-programs.md)")
    ap.add_argument("--keep", type=pathlib.Path, help="keep the assembly there, as compiled and as parted")
    a = ap.parse_args()
    target = TARGETS[a.machine]
    with tempfile.TemporaryDirectory() as tmp:
        t = a.keep or pathlib.Path(tmp)
        t.mkdir(parents=True, exist_ok=True)
        subprocess.run([a.cxx, *flags(), *(["-DSNAKEHEAD_VM_GC_INCREMENTAL=1"] if a.gc == "incremental" else []), *(["-DSNAKEHEAD_VM_BORDER=1"] if a.border else []), "-S", str(HERE / "stencils.cpp"), "-o", str(t / "stencils.s")], check=True)
        text, names = split_assembly((t / "stencils.s").read_text())
        (t / "parted.s").write_text(text)
        subprocess.run([a.cxx, f"--target={target.triple}", "-c", str(t / "parted.s"), "-o", str(t / "parted.o")], check=True)
        sections, relocs = read_object((t / "parted.o").read_bytes())

    rodata = b""
    ro_at: dict[str, int] = {}
    for n, s in sections.items():
        if n.startswith(".rodata") and s:
            rodata += b"\0" * (-len(rodata) % 16)
            ro_at[n] = len(rodata)
            rodata += s
    code = b""
    holes: list[str] = []
    symbols: dict[str, int] = {}
    table = []

    def symbol(name: str) -> int:
        return symbols.setdefault(name, len(symbols))

    for special in ("CONT", "TARGET", "HOT", "COLD", "RODATA"):
        symbol(special)
    for n in names:
        entry = [len(code), len(sections[f".hot.{n}"]), len(sections.get(f".cold.{n}", b"")), len(holes)]
        for sect in ("hot", "cold"):
            for off, kind, sym, add in relocs.get(f".{sect}.{n}", []):
                if kind not in target.kinds:
                    raise SystemExit(f"build_stencils: {n}: relocation type {kind} against {sym}")
                if sym == f".hot.{n}":
                    sym = "HOT"
                elif sym == f".cold.{n}":
                    sym = "COLD"
                elif sym in ro_at:
                    add += ro_at[sym]
                    sym = "RODATA"
                elif sym.startswith("J_"):
                    sym = sym[2:]
                else:
                    raise SystemExit(f"build_stencils: {n}: refers to {sym}, which is no hole")
                holes.append(f"{{{off + (entry[1] if sect == 'cold' else 0)}, {target.kinds[kind]}, {symbol(sym)}, {add}}}")
            code += sections.get(f".{sect}.{n}", b"")
        table.append((n, *entry, len(holes) - entry[3]))

    def rows(items: list[str], per: int) -> str:
        return "\n".join("    " + " ".join(x + "," for x in items[k: k + per]) for k in range(0, len(items), per))

    text = f"""// Made by runtime/vm/jit/build_stencils.py from stencils.cpp: do not edit.
#pragma once
namespace snakehead::vm::jit {{
enum HoleKind : unsigned char {{ {", ".join(target.names)} }};
enum HoleSym : unsigned char {{
{rows(["H_" + s for s in symbols], 8)}
    hole_syms
}};
struct Hole {{ unsigned short at; unsigned char kind, sym; int add; }};
struct Stencil {{ unsigned at; unsigned short hot, cold; unsigned hole; unsigned short holes; }};
enum StencilId : unsigned short {{
{rows(["ST_" + t[0] for t in table], 8)}
    stencil_count
}};
inline constexpr const char* stencil_names[] = {{
{rows([f'"{t[0]}"' for t in table], 8)}
}};
inline constexpr Stencil stencils[] = {{
{rows([f"{{{t[1]}, {t[2]}, {t[3]}, {t[4]}, {t[5]}}}" for t in table], 6)}
}};
inline constexpr Hole holes[] = {{
{rows(holes, 6)}
}};
inline constexpr unsigned char stencil_code[] = {{
{rows([str(b) for b in code], 32)}
}};
alignas(16) inline constexpr unsigned char stencil_rodata[] = {{
{rows([str(b) for b in rodata + bytes(16 if not rodata else 0)], 32)}
}};
}}  // namespace snakehead::vm::jit
"""
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_text(text)
    print(f"{len(table)} stencils, {len(code)} bytes of code, {len(holes)} holes, {len(rodata)} bytes of constants")
    return 0


if __name__ == "__main__":
    sys.exit(main())
