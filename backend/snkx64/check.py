# SPDX-License-Identifier: MIT
"""Whether the rows of a function do what the rules' table says of them: a check for tests.

Of each instruction of MIR, by what `insts.py` says of the processor's:

- it writes no register but those of its results, of a value's that it moves on, and its rule's `breaks`;
- it reads no register but those of its operands, what it wrote itself, and the stack pointer;
- flags are read where the same instruction has set them, and nothing since has changed them.
"""

from __future__ import annotations

from snkbe.flat import MADE
from snkbe.shape import CALL, RET
from snkgen.alloc import Allocation
from snkgen.rows import *
from snkgen.target import NO_CALL
from snkx64.asm import RSP
from snkx64.insts import FORMS, INDEX
from snkx64.listing import line

NAMES = {"rax": 0, "rcx": 1, "rdx": 2, "rsp": 4}


def effects(rows: Rows, k: int) -> tuple[set[int], set[int], bool, bool]:
    """What a row reads and writes (16 and up: floats'), and whether it reads and sets the flags."""
    first, what, b = rows.all[k], rows.all[k + 1], rows.all[k + 2]
    kind, index, a = first & (1 << KIND) - 1, first >> KIND & 255, (first >> WHO) - 1
    reads: set[int] = set()
    writes: set[int] = set()
    if kind == ADDRESS:
        writes.add(a)
    if kind == JUMP_IF:
        return reads, writes, True, False
    if kind not in [REG, MEM, NEAR_]:
        return reads, writes, False, False
    f = FORMS[what >> INDEX]
    if kind == MEM:
        reads.add(b)
        if index:
            reads.add((index & 31) - 1)
    for how, o in zip(f.how, f.operands):
        if o == "cl":
            reads.add(1)
            continue
        if o[0] == "i":
            continue
        other = o[:2] in ["rm", "xm"] or o[0] == "m"
        if other and (kind != REG or not 0 <= b < 16):
            continue
        r = (b if other else a) + (16 if o[0] == "x" else 0)
        reads |= {r} if how in "rb" else set()
        writes |= {r} if how in "wb" else set()
    if f.name in ["xorpd", "pxor"] and a == b:  # (nothing, whatever it holds)
        reads.clear()
    for x in f.more:
        how, _, name = x.partition(":")
        if name:
            reads |= {NAMES[name]} if how in "rb" else set()
            writes |= {NAMES[name]} if how in "wb" else set()
    return reads, writes, "rf" in f.more, "wf" in f.more


class RowCheck:
    def __init__(self, rows: Rows, a: Allocation) -> None:
        self.rows = rows
        self.a = a
        self.faults: list[str] = []
        self.broke: dict[int, set[int]] = {}  # by rule: what it was seen to write beside its results

    def register(self, v: int) -> int:
        p = self.a.place[v]
        return p + 16 if self.a.f.shapes.floats[self.a.f.type[v]] else p

    def held(self, some: list[int]) -> set[int]:
        f = self.a.f
        return {self.register(v) for v in some if f.what[v] == MADE and self.a.place[v] >= 0}

    def of(self, n: int, start: int, end: int) -> None:
        """The rows from start to end are instruction n's."""
        f, s = self.a.f, self.a.s
        r = s.rule[n]
        rule = s.target.rules[r]
        may_read, may_write = {RSP, *rule.lends}, {RSP, *rule.lends}
        for i in [n, *s.took.get(n, [])]:
            may_read |= self.held(f.args[i])
            may_write |= self.held([f.first[i] + k for k in range(len(s.shape(i).results))])
        e = f.edges[n]
        for x in range(e, e + self.ways(n)):
            may_read |= self.held(f.given[x])
            may_write |= self.held(f.takes[f.to[x]])
        kept = self.held(self.a.across.get(n, []))
        may_read |= kept
        call = s.shape(n).kind == CALL
        flags = False
        for k in range(start, end, WIDTH):
            reads, writes, rf, wf = effects(self.rows, k)
            what = f"{f.name}, {rule.name} ({s.shape(n).inst.op}): {line(self.rows, k).strip()}"
            if not reads <= may_read:
                self.faults.append(f"{what}: it reads {sorted(reads - may_read)}")
            if rf and not flags:
                self.faults.append(f"{what}: it reads flags that it has not set")
            flags = flags or wf
            beside = writes - may_write
            self.broke.setdefault(r, set()).update(beside)
            if not beside <= set(rule.breaks) and not (call and rule.calls != NO_CALL or s.shape(n).kind == RET):
                self.faults.append(f"{what}: it writes {sorted(beside - set(rule.breaks))}, which its rule does not say")
            may_read |= writes
            if call and self.rows.all[k] & (1 << KIND) - 1 in [CALL_LABEL, CALL_NEAR] or call and "call" in what.rsplit(": ", 1)[1]:
                may_read |= set(range(32))  # (the results; and what was kept is written back)

    def ways(self, n: int) -> int:
        kind = self.a.f.shapes.all[self.a.f.shape[n]].inst.op
        return 1 if kind == "br" else 2 if kind == "brif" else 0

    def run(self) -> list[str]:
        """The rows are of one function, and tell what they are of (`telling`)."""
        at = [k for k in range(0, self.rows.used, WIDTH) if self.rows.all[k] & (1 << KIND) - 1 == SOURCE]
        for i in range(len(at)):
            self.of((self.rows.all[at[i]] >> WHO) - 1, at[i] + WIDTH, at[i + 1] if i + 1 < len(at) else self.rows.used)
        return self.faults
