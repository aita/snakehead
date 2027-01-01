# SPDX-License-Identifier: MIT
"""Whether a function's values are where its instructions look for them, whoever placed them: a check of an `Allocation`, for tests; and its text.

It walks the code with what is in each register and slot, and does not look at intervals, hints or weights. Where ways meet, a place holds what it
does on all of them. What it cannot see is what the writer does within one instruction, or with two that it makes one.
"""

from __future__ import annotations

from snkbe.flat import INT, MADE, SYM, Flat
from snkbe.shape import CALL, Shape
from snkgen.alloc import Allocation
from snkgen.target import LEAVES

FLOAT_ = 32  # and up: floats' registers, as places


def where(a: Allocation, v: int) -> int:
    """A place as one number: ints' registers, FLOAT_ and up floats', negative a slot of the frame, which either may be in."""
    p = a.place[v]
    return p + FLOAT_ if p >= 0 and a.f.shapes.floats[a.f.type[v]] else p


def named(p: int) -> str:
    return "nowhere" if p == -1 else f"[{-2 - p}]" if p < 0 else f"r{p}" if p < FLOAT_ else f"x{p - FLOAT_}"


def operand(a: Allocation, v: int) -> str:
    f = a.f
    if f.what[v] == MADE:
        return f"v{v}:{named(where(a, v))}"
    return f.symbols[f.num[v]] if f.what[v] == SYM else f"{f.num[v]}" if f.what[v] == INT else f"float {f.num[v]:#x}"


def show_inst(a: Allocation, i: int) -> str:
    f = a.f
    sh = f.shapes.all[f.shape[i]]
    results = [operand(a, f.first[i] + k) for k in range(len(sh.results))]
    words = [", ".join(results) + " ="] if results else []
    words += [x for x in [sh.inst.op, sh.inst.pred, sh.inst.callee] if x] + [", ".join([operand(a, v) for v in f.args[i]])]
    if i in a.across:
        words.append("saves " + ", ".join([operand(a, v) for v in a.across[i]]))
    return " ".join(words).rstrip()


def show_allocation(a: Allocation) -> str:
    """The function in the order that its code will have, with the place of every value."""
    f = a.f
    lines = [f"{f.name}({', '.join([operand(a, p) for p in f.params])}): {a.slots} slots, {a.saves} saved"]
    for b in a.order:
        lines.append(f"b{b}({', '.join([operand(a, p) for p in f.takes[b]])}):" + (" cold" if a.cold[b] else ""))
        lines += ["    " + show_inst(a, i) for i in f.insts[b]]
        first = f.edges[f.insts[b][-1]]
        lines += [f"        -> b{f.to[e]}({', '.join([operand(a, v) for v in f.given[e]])})" for e in range(first, first + f.ways_out(b))]
    return "\n".join(lines) + "\n"


class Check:
    def __init__(self, a: Allocation) -> None:
        self.a = a
        self.f = a.f
        self.faults: list[str] = []
        self.telling = False  # (what is wrong is said once what is known no longer changes)

    def fault(self, i: int, why: str) -> None:
        if self.telling:
            self.faults.append(f"{self.f.name}: {show_inst(self.a, i)}: {why}")

    def read(self, i: int, holds: dict[int, int], v: int) -> None:
        if self.f.what[v] != MADE:
            return
        p = where(self.a, v)
        if holds.get(p, -1) != v:
            self.fault(i, f"v{v} is not in {named(p)}" + (f", where v{holds[p]} is" if p in holds else ""))

    def write(self, i: int, holds: dict[int, int], some: list[int]) -> None:
        """Values that are made at once."""
        places = [where(self.a, v) for v in some]
        for k in range(len(some)):
            if places[k] in places[:k]:
                self.fault(i, f"v{some[k]} is made in {named(places[k])} with another")
            holds[places[k]] = some[k]

    def call(self, i: int, sh: Shape, holds: dict[int, int]) -> None:
        if self.a.target.rules[self.a.s.rule[i]].calls == LEAVES:  # (it leaves every register as it was)
            return
        kept = self.a.across.get(i, [])
        if len(kept) > self.a.saves:
            self.fault(i, "more is saved than there is room for")
        # (a value may be saved whose interval covers the call and which does not live there: what its register holds comes back)
        before = [holds.get(where(self.a, v), -1) for v in kept]
        for p in self.a.target.changed + [FLOAT_ + x for x in self.a.target.floats]:
            holds.pop(p, None)
        made = [where(self.a, self.f.first[i] + k) for k in range(len(sh.results))]
        for k in range(len(kept)):
            p = where(self.a, kept[k])
            if p in made:
                self.fault(i, f"v{kept[k]} is written back over the result")
            if before[k] >= 0:
                holds[p] = before[k]

    def block(self, b: int, holds: dict[int, int]) -> None:
        f = self.f
        for i in f.insts[b]:
            sh = f.shapes.all[f.shape[i]]
            for v in f.args[i]:
                self.read(i, holds, v)
            if sh.kind == CALL:
                self.call(i, sh, holds)
            self.write(i, holds, [f.first[i] + k for k in range(len(sh.results))])

    def edge(self, b: int, e: int, holds: dict[int, int]) -> dict[int, int]:
        """What is where behind an edge; all that it passes on is moved at once."""
        f = self.f
        last = f.insts[b][-1]
        for v in f.given[e]:
            self.read(last, holds, v)
        out = dict(holds)
        self.write(last, out, f.takes[f.to[e]])
        return out

    def places(self) -> None:
        """Whether each value has a place of its kind that is not the emitter's own."""
        f, a = self.f, self.a
        for v in a.values:
            p = a.place[v]
            floats = f.shapes.floats[f.type[v]]
            fits = p in a.target.floats if floats else p in a.target.changed or p in a.target.saved
            if p >= 0 and not fits or p == -1 or p < -1 - a.slots:
                self.faults.append(f"{f.name}: v{v} is in {named(where(a, v))}, which no value may be in")
            if p in a.target.saved and not floats and not a.used[p]:
                self.faults.append(f"{f.name}: v{v} is in {named(p)}, which is not saved for the caller")

    def run(self) -> list[str]:
        f, a = self.f, self.a
        self.places()
        known: list[dict[int, int] | None] = [None] * len(f.insts)
        first: dict[int, int] = {}
        self.telling = True
        self.write(f.insts[a.order[0]][0], first, f.params)
        self.telling = False
        known[a.order[0]] = first
        todo = [a.order[0]]
        while todo:
            b = todo.pop()
            at = known[b]
            assert at is not None
            holds = dict(at)
            self.block(b, holds)
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                new, old = self.edge(b, e, holds), known[f.to[e]]
                if old is not None:
                    new = {p: old[p] for p in old if new.get(p, -1) == old[p]}
                if old is None or len(new) < len(old):
                    known[f.to[e]] = new
                    if f.to[e] not in todo:
                        todo.append(f.to[e])
        self.telling = True
        for b in a.order:
            at = known[b]
            if at is not None:
                holds = dict(at)
                self.block(b, holds)
                some = f.edges[f.insts[b][-1]]
                for e in range(some, some + f.ways_out(b)):
                    self.edge(b, e, holds)
        return self.faults


def check_allocation(a: Allocation) -> list[str]:
    """What is wrong with it."""
    return Check(a).run()
