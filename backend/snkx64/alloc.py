# SPDX-License-Identifier: MIT
"""Where each value is: the order of the blocks, what lives where, and a linear scan.

A value has one interval, from its definition to its last use in the order, and one place for all of it: a register
or a slot of the frame. **A loop's blocks are together in the order**, so an interval that covers its first and its last block covers
the loop; what a loop reads and does not write lives to its end, by liveness.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.cfg import Cfg
from snkbe.ir import Function, Inst, Value
from snkbe.ty import is_float
from snkx64.asm import *


class Refused(Exception):
    pass


# rax, rdx and r11, xmm14 and xmm15 are the emitter's own
CALLER_SAVED = [RCX, RSI, RDI, R8, R9, R10]
CALLEE_SAVED = [RBX, R12, R13, R14, R15, RBP]
FLOATS = list(range(14))


@dataclass
class Interval:
    value: Value
    start: int
    end: int
    crosses: bool = False  # a call that comes back is within it
    hints: list[str] = field(
        default_factory=list
    )  # values whose place would save a move
    place: int = -1  # a register's number, or
    slot: int = -1


def is_exit(insts: list[Inst]) -> bool:
    """A block that calls and returns: what a guard leaves by. Its code is out of the way."""
    return insts[-1].op == "ret" and any(i.op == "call" for i in insts)


class Allocation:
    def __init__(self, fn: Function, registers: int = 99) -> None:
        self.fn = fn
        self.registers = (
            registers  # no more of each kind than so many (to test what spills)
        )
        self.cfg = Cfg(fn)
        self.order: list[int] = []
        self.cold: dict[int, bool] = {}  # the exits
        self.into: list[dict[str, Value]] = []  # by block: what lives into it
        self.intervals: dict[str, Interval] = {}
        self.at: list[int] = [0] * len(fn.blocks)  # a block's first position
        self.uses: dict[str, int] = {}
        self.slots = 0
        self.used: dict[int, bool] = {}  # callee-saved registers
        self.arrange()
        self.live()
        self.scan()

    # ---- the order

    def arrange(self) -> None:
        cfg = self.cfg
        n = len(self.fn.blocks)
        if cfg.irreducible_edge():
            raise Refused("a loop with two ways in")
        inside: list[list[int]] = [
            [] for _ in range(n)
        ]  # by block: the ranks of the loops' heads around it
        for h in cfg.order:
            tails = [p for p in cfg.preds[h] if cfg.back_edge(p, h)]
            if not tails:
                continue
            body = {h: True}
            while tails:
                b = tails.pop()
                if b not in body:
                    body[b] = True
                    tails += cfg.preds[b]
            for b in body:
                inside[b].append(cfg.rank[h])
        exits = [b for b in cfg.order if is_exit(self.fn.blocks[b].insts) and b != 0]
        rest = [b for b in cfg.order if b not in exits]
        rest.sort(key=lambda b: inside[b] + [cfg.rank[b]])
        # an exit comes right behind the last block that goes there, so that what it reads does not live through the loop
        place = {rest[i]: i for i in range(len(rest))}
        behind: dict[int, list[int]] = {}
        for e in exits:
            behind.setdefault(max([place[p] for p in cfg.preds[e]]), []).append(e)
        for i in range(len(rest)):
            self.order.append(rest[i])
            self.order += behind.get(i, [])
        for e in exits:
            self.cold[e] = True

    # ---- liveness

    def live(self) -> None:
        blocks = self.fn.blocks
        reads: list[dict[str, Value]] = []  # before it writes them
        writes: list[dict[str, bool]] = []
        for b in blocks:
            some: dict[str, Value] = {}
            own: dict[str, bool] = {}
            for p in b.params:
                own[p.name] = True
            for inst in b.insts:
                for a in inst.args:
                    if isinstance(a, Value) and a.name not in own:
                        some[a.name] = a
                    if isinstance(a, Value):
                        self.uses[a.name] = self.uses.get(a.name, 0) + 1
                for t in inst.targets:
                    for a in t.args:
                        if isinstance(a, Value) and a.name not in own:
                            some[a.name] = a
                        if isinstance(a, Value):
                            self.uses[a.name] = self.uses.get(a.name, 0) + 1
                for r in inst.results:
                    own[r.name] = True
            reads.append(some)
            writes.append(own)
        into = [dict(r) for r in reads]
        changed = True
        while changed:
            changed = False
            for i in reversed(self.cfg.order):
                have = into[i]
                for s in self.cfg.succs[i]:
                    for name in into[s]:
                        if name not in have and name not in writes[i]:
                            have[name] = into[s][name]
                            changed = True
        self.into = into
        at = 0
        calls: list[int] = []
        for p in self.fn.params:
            self.intervals[p.name] = Interval(p, 0, 0)
        for i in self.order:
            b = blocks[i]
            self.at[i] = at
            for p in b.params:
                self.touch(p, at)
            for name in into[i]:
                self.touch(into[i][name], at)
            at += 2
            for inst in b.insts:
                for a in inst.args:
                    if isinstance(a, Value):
                        self.touch(a, at)
                for t in inst.targets:
                    for a in t.args:
                        if isinstance(a, Value):
                            self.touch(a, at)
                if inst.op == "call" and i not in self.cold:
                    calls.append(at)
                for r in inst.results:
                    self.touch(r, at + 1)
                at += 2
            for s in self.cfg.succs[i]:
                for name in into[s]:
                    self.touch(into[s][name], at - 1)
        for i in self.cold:  # (what lives elsewhere is not live in an exit, whatever its interval covers)
            later: dict[str, bool] = {}
            for inst in reversed(blocks[i].insts):
                for r in inst.results:
                    later.pop(r.name, None)
                if inst.op == "call":
                    for name in later:
                        self.intervals[name].crosses = True
                for a in inst.args:
                    if isinstance(a, Value):
                        later[a.name] = True
        for c in calls:
            for v in self.intervals.values():
                if v.start < c < v.end:
                    v.crosses = True
        for b in blocks:
            for t in b.insts[-1].targets:
                params = blocks[self.cfg.index[t.block]].params
                for k in range(len(params)):
                    a = t.args[k]
                    if isinstance(a, Value):
                        self.intervals[a.name].hints.append(params[k].name)
                        self.intervals[params[k].name].hints.append(a.name)
            for inst in b.insts:
                if inst.results and inst.args:
                    first = inst.args[0]
                    if isinstance(first, Value) and first.type == inst.results[0].type:
                        self.intervals[inst.results[0].name].hints.append(first.name)

    def touch(self, v: Value, at: int) -> None:
        if v.name not in self.intervals:
            self.intervals[v.name] = Interval(v, at, at)
        else:
            i = self.intervals[v.name]
            i.start = min(i.start, at)
            i.end = max(i.end, at)

    # ---- the scan

    def scan(self) -> None:
        todo = sorted(self.intervals.values(), key=lambda i: i.start)
        active: list[Interval] = []
        for i in todo:
            active = [a for a in active if a.end >= i.start]
            floats = is_float(i.value.type)
            taken = {
                a.place: a
                for a in active
                if a.place >= 0 and is_float(a.value.type) == floats
            }
            if floats:
                may = [] if i.crosses else FLOATS[: self.registers]
            else:
                may = (CALLEE_SAVED if i.crosses else CALLER_SAVED + CALLEE_SAVED)[
                    : self.registers
                ]
            free = [r for r in may if r not in taken]
            if free:
                i.place = free[0]
                for h in i.hints:
                    p = self.intervals[h].place
                    if p in free:
                        i.place = p
                        break
            else:
                # the one that is needed last goes to memory: of those whose register would do
                last = i
                for r in may:
                    if taken[r].end > last.end:
                        last = taken[r]
                if last is not i:
                    i.place = last.place
                    last.place = -1
                last.slot = self.slots
                self.slots += 1
            active.append(i)
        for i in todo:
            if i.place in CALLEE_SAVED and not is_float(i.value.type):
                self.used[i.place] = True
