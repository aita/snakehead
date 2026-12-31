# SPDX-License-Identifier: MIT
"""x86-64's instructions (`snkx64/insts.py`) as bytes, against LLVM's assembler.

- each line of the table, with every kind of operand that it takes and random registers and numbers: our bytes, and the text of `listing.py`
  assembled by llvm-mc, are the same when llvm-objdump reads them;
- random functions of `x64_test.py`, whole: jumps, alignment and constants behind the code too;
- what the table says that an instruction reads and writes, against what the processor does: each is run on random registers, and again
  with those changed that it is not said to read; nothing else may change, and what it writes may not either.

    python tests/insts_test.py [--each 60] [--seeds 0:60]
"""

from __future__ import annotations

import argparse
import ctypes
import random
import re
import struct
import subprocess
import tempfile
from pathlib import Path

import harness  # noqa: F401  (which puts the package on the path)
from machine_code import Code
from x64_test import Gen

from snkbe.flat import Kit, flatten
from snkbe.table import core_table
from snkx64.asm import *
from snkx64.emit import write_rows
from snkx64.encode import Encoder
from snkx64.insts import FORMS, Form
from snkx64.listing import text_of

NUMBERS = [0, 1, 7, 8, 127, 128, -1, -128, -129, 4096, (1 << 31) - 1, -(1 << 31)]


def taken(f: Form, k: int, rng: random.Random, asm: Asm) -> bool:
    """One instruction of this line, its operand that may be memory of the k-th kind: whether it takes that."""
    kinds = f.operands
    size = next((int(x[1:]) for x in kinds if x[0] == "i"), 0)
    imm = 0
    if size == 8:
        # (a shift by 1 has bytes of its own, which the assembler prefers: `read` makes them alike, but for the memory's)
        imm = rng.choice([0, 2, 7, 63, 127] if f.encoding[2:4] == "C1" else [0, 1, -1, 127, -128, rng.randrange(-128, 128)])
    elif size:
        imm = rng.choice(NUMBERS) if rng.random() < 0.5 else rng.randrange(-(1 << size - 1), 1 << size - 1)
    word = f.word + (rng.randrange(16) if f.name.endswith("cc") else 0)
    other = next((x for x in kinds if x[:2] in ["rm", "xm"] or x[0] == "m"), "")
    plain = [x for x in kinds if x[0] in "rx" and x != other]
    reg = rng.randrange(16) if plain else -1
    if not other:
        if k:
            return False
        if plain:
            asm.short(word, reg, imm % (1 << 32) if size == 32 else imm)
        else:
            asm.bare(word)
        return True
    if k == 0:
        if other[0] == "m":
            return False
        asm.put(word, reg, rng.randrange(16), imm)
    elif other == "xm128":  # (nothing here has memory of 16 bytes)
        return False
    elif k == 1:
        asm.put(word, reg, -1 - rng.choice([0, 1, 15, 16, 40, 3000]), imm)
    elif k == 2:
        base, index = rng.randrange(16), rng.choice([-1, *[r for r in range(16) if r != RSP]])
        asm.at(word, reg, base, rng.choice(NUMBERS), index, rng.randrange(4) if index >= 0 else 0, imm)
    else:
        asm.put(word, reg, asm.constant(rng.randrange(1 << 62)), imm)
    return True


def read(folder: Path, name: str, source: str, pool: int) -> list[str]:
    """What a disassembler makes of a file for the assembler, but for where it lies, and for the constants behind it, so many."""
    (folder / f"{name}.s").write_text(source)
    subprocess.run(["llvm-mc", "-filetype=obj", "-triple=x86_64", "-o", folder / f"{name}.o", folder / f"{name}.s"], check=True)
    said = subprocess.run(
        ["llvm-objdump", "-d", "-z", "--no-show-raw-insn", "--print-imm-hex", "-M", "intel", folder / f"{name}.o"], capture_output=True, text=True, check=True
    ).stdout
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", folder / f"{name}.o", folder / f"{name}.bin"], check=True)
    code = (folder / f"{name}.bin").read_bytes()
    lines: list[tuple[int, str]] = []
    for x in said.splitlines():
        m = re.match(r"\s*([0-9a-f]+):\s+(.*?)(\s+#.*)?(\s+<.*>)?$", x)
        if m and int(m[1], 16) < len(code) - 8 * pool:
            lines.append((int(m[1], 16), re.sub(r"\s+", " ", m[2])))
    behind = {lines[k][0]: lines[k + 1][0] for k in range(len(lines) - 1)}
    lines = [(at, x) for at, x in lines if not x.startswith("nop") and not x.startswith("int3")]
    number = {lines[k][0]: k for k in range(len(lines))}
    out: list[str] = []
    for at, x in lines:
        jump = re.match(r"(j\w+|call) 0x([0-9a-f]+)", x)
        near = re.search(r"\[rip( [+-] 0x[0-9a-f]+)?\]", x)
        if jump:  # (to which instruction: how long a jump is, is the assembler's choice)
            to = int(jump[2], 16)
            while to not in number and to < len(code):
                to += 1
            x = f"{jump[1]} {number.get(to, -1)}"
        elif near and at in behind:
            to = behind[at] + int((near[1] or "0").replace(" ", ""), 16)
            x = x.replace(near[0], code[to : to + 8].hex())
        out.append(re.sub(r"^((ro|sh|sa)[lr] \w+)$", r"\1, 0x1", x))
    return out


def of_bytes(code: bytes) -> str:
    return "\n".join([".byte " + ", ".join(map(str, code[k : k + 32])) for k in range(0, len(code), 32)]) + "\n"


def compare(folder: Path, asm: Asm, code: bytes, what: str) -> int:
    ours, theirs = read(folder, "ours", of_bytes(code), len(asm.pool)), read(folder, "theirs", text_of(asm), len(asm.pool))
    if ours != theirs:
        k = next((k for k in range(min(len(ours), len(theirs))) if ours[k] != theirs[k]), min(len(ours), len(theirs)))
        raise SystemExit(f"{what}: instruction {k}: our bytes are '{ours[k:k + 1]}', the text is '{theirs[k:k + 1]}'")
    return len(ours)


def check_table(folder: Path, each: int) -> int:
    rng = random.Random(1)
    asm = Asm()
    for f in FORMS:
        for k in range(4):
            for _ in range(each):
                if not taken(f, k, rng, asm):
                    break
    return compare(folder, asm, Encoder(asm).run(), "the table")


def check_functions(folder: Path, seeds: range) -> int:
    kit = Kit(core_table())
    done = 0
    for seed in seeds:
        m = Gen(seed).make()
        for registers in [99, 2]:
            asm, _ = write_rows([flatten(kit, m.functions[0], m)], registers)
            done += compare(folder, asm, Encoder(asm).run(), f"seed {seed}, {registers} registers")
    return done


# ---- what is read and written

GENERAL = [RAX, RCX, RDX, RBX, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15]


def state_code(f: Form, regs: list[int]) -> bytes:
    """void f(int64 *state): loads 14 ints, 16 floats and the flags, runs the instruction on `regs`, stores all."""
    asm = Asm()
    saved = [RBX, RBP, R12, R13, R14, R15]
    for r in saved:
        asm.short(PUSH, r)
    asm.mov(R15, RDI)
    for x in range(16):
        asm.at(MOVSD, x, R15, 8 * (16 + x))
    asm.at(MOV, RAX, R15, 8 * 32)
    asm.short(PUSH, RAX)
    asm.bare(POPF)
    for r in GENERAL:
        if r != R15:
            asm.at(MOV, r, R15, 8 * r)
    kinds = f.operands
    other = next((k for k in range(len(kinds)) if kinds[k][:2] in ["rm", "xm"]), -1)
    plain = next((k for k in range(len(kinds)) if k != other and kinds[k][0] in "rx"), -1)
    imm = 5 if any(x[0] == "i" for x in kinds) else 0
    word = f.word + (E if f.name.endswith("cc") else 0)
    if other >= 0:
        asm.put(word, regs[plain] if plain >= 0 else -1, regs[other], imm)
    elif plain >= 0:
        asm.short(word, regs[plain], imm)
    else:
        asm.bare(word)
    for r in GENERAL:
        if r != R15:
            asm.at(MOV_TO, r, R15, 8 * r)
    asm.bare(PUSHF)
    asm.short(POP, RAX)
    asm.at(MOV_TO, RAX, R15, 8 * 32)
    for x in range(16):
        asm.at(MOVSD_TO, x, R15, 8 * (16 + x))
    for r in reversed(saved):
        asm.short(POP, r)
    asm.bare(RET_)
    return Encoder(asm).run()


FLAGS = 0x8D5  # O S Z A P C
R64_NAMES = {"rax": RAX, "rdx": RDX}


def check_effects() -> int:
    rng = random.Random(2)
    done = 0
    for f in FORMS:
        kinds = f.operands
        if f.name in ["push", "pop", "pushf", "popf", "call", "ret", "ud2", "int3"] or "m" in kinds or "m64" in kinds or "" in kinds:
            continue  # (where the stack or the code is: not on random registers)
        reads: set[int] = set()
        writes: set[int] = set()
        regs: list[int] = []
        free = [RBX, RSI, R8, R9, R12]
        for k in range(len(kinds)):
            r = RCX if kinds[k] == "cl" else free[k]
            regs.append(r)
            if kinds[k][0] == "i":
                continue
            at = r + (16 if kinds[k][0] == "x" else 0)
            reads |= {at} if f.how[k] in "rb" else set()
            writes |= {at} if f.how[k] in "wb" else set()
            if kinds[k] in ["rm8", "r8"] and f.how[k] == "w":
                reads.add(at)  # (the bytes above stay)
        for x in f.more:
            how, _, name = x.partition(":")
            if name:
                reads |= {R64_NAMES[name]} if how in "rb" else set()
                writes |= {R64_NAMES[name]} if how in "wb" else set()
            elif x == "rf":
                reads.add(32)
            else:
                writes.add(32)
        code = Code(state_code(f, regs), {"f": 0})
        call = ctypes.CFUNCTYPE(None, ctypes.c_void_p)(code.base)

        def run(state: list[int]) -> list[int]:
            words = (ctypes.c_uint64 * 33)(*state)
            call(ctypes.addressof(words))
            out = list(words)
            out[32] &= FLAGS
            return out

        def fresh(k: int) -> int:
            if k >= 32:
                return rng.randrange(1 << 12) & FLAGS | 0x202
            if k >= 16:
                return int(struct.unpack("<Q", struct.pack("<d", rng.uniform(-9, 9)))[0])
            return rng.choice([rng.randrange(1 << 64), rng.randrange(256), 0])

        wrote: set[int] = set()
        for _ in range(60):
            state = [fresh(k) for k in range(33)]
            if f.name == "idiv":  # (a quotient that fits)
                state[RAX], state[RDX], state[regs[0]] = rng.randrange(1 << 62), 0, rng.randrange(1, 1 << 40)
            got = run(state)
            before = [*state[:32], state[32] & FLAGS]
            changed = {k for k in range(33) if got[k] != before[k] and k not in [RSP, R15]}
            wrote |= changed
            if changed - writes:
                raise SystemExit(f"{f.name} {f.operands}: changes {sorted(changed - writes)}, which the table does not say")
            again = [state[k] if k in reads else fresh(k) for k in range(33)]
            other = run(again)
            # (flags that a shift by 0 leaves, and those that are not defined, tell nothing)
            for k in writes - {32}:
                if other[k] != got[k]:
                    raise SystemExit(f"{f.name} {f.operands}: {k} depends on what the table does not say that it reads")
            done += 1
        if f.name == "idiv":  # (its flags are not defined; here they stay)
            wrote.add(32)
        if writes - wrote:
            raise SystemExit(f"{f.name} {f.operands}: never changes {sorted(writes - wrote)}, which the table says it writes")
    return done


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--each", type=int, default=60)
    ap.add_argument("--seeds", default="0:60")
    opts = ap.parse_args()
    first, last = [int(x) for x in opts.seeds.split(":")]
    with tempfile.TemporaryDirectory() as tmp:
        print(f"insts: {len(FORMS)} lines of the table, {check_table(Path(tmp), opts.each)} instructions as LLVM has them")
        print(f"insts: {check_functions(Path(tmp), range(first, last))} of random functions")
    print(f"insts: what is read and written is as the table says, {check_effects()} times")


if __name__ == "__main__":
    main()
