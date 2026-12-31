# SPDX-License-Identifier: MIT
"""Where each value is: the order of the blocks, what lives where, and a linear scan.

A value has one interval, from its definition to its last use in the order, and one place for all of it: a register
or a slot of the frame. **A loop's blocks are together in the order**, so an interval that covers its first and its last block covers
the loop; what a loop reads and does not write lives to its end, by liveness.
"""

from __future__ import annotations

from snkbe.flat import INT, MADE, Flat
from snkbe.shape import CALL, LOAD, PTRADD, RET, STORE
from snkx64.asm import *


class Refused(Exception):
    pass


# rax, rdx and r11, xmm14 and xmm15 are the emitter's own
CALLER_SAVED = [RCX, RSI, RDI, R8, R9, R10]
CALLEE_SAVED = [RBX, R12, R13, R14, R15, RBP]
FLOATS = list(range(14))
NOWHERE = -1  # a place: a register's number, or -2, -3 .. for the first and second slot of the frame


class Allocation:
    def __init__(self, f: Flat, registers: int = 99) -> None:
        self.f = f
        self.registers = registers  # no more of each kind than so many (to test what spills)
        self.graph = f.graph()
        n = len(f.type)
        self.order: list[int] = []
        self.cold = [False] * len(f.insts)  # the exits: a block that calls and returns, what a guard leaves by
        self.uses = [0] * n
        self.start = [-1] * n
        self.end = [0] * n
        self.crosses = [False] * n  # a call that comes back is within it
        self.place = [NOWHERE] * n
        self.hint = [-1] * n  # a value it would do well to share a place with, and which is placed before it
        self.values: list[int] = []  # by where they start
        self.slots = 0
        self.todo: list[int] = []
        self.used = [False] * 16  # callee-saved registers
        self.offset: dict[int, int] = {}  # by load or store: how far behind its address, which is what a constant was added to
        self.fold()
        self.arrange()
        self.live()
        self.scan()

    # ---- addresses

    def fold(self) -> None:
        """An address that is another and a constant is worked out where it is read or written, by the instruction itself."""
        f = self.f
        base: dict[int, int] = {}
        far: dict[int, int] = {}
        for b in self.graph.order:
            for n in f.insts[b]:
                kind = f.shapes.all[f.shape[n]].kind
                a = f.args[n]
                if kind == PTRADD:
                    p, k = f.find(a[0]), f.find(a[1])
                    if f.what[p] == MADE and f.what[k] == INT:
                        at = f.num[k] + far.get(p, 0)
                        if -(1 << 30) <= at < 1 << 30:
                            base[f.first[n]], far[f.first[n]] = base.get(p, p), at
                elif kind == LOAD or kind == STORE:
                    i = 0 if kind == LOAD else 1
                    p = f.find(a[i])
                    if p in base:
                        f.args[n] = [base[p]] if i == 0 else [a[0], base[p]]
                        self.offset[n] = far[p]
        # (what only they had read)
        read: dict[int, bool] = {}
        for b in reversed(self.graph.order):
            e = f.edges[f.insts[b][-1]]
            for i in range(e, e + f.ways_out(b)):
                for v in f.given[i]:
                    read[f.find(v)] = True
        for b in self.graph.order:
            for n in f.insts[b]:
                if f.first[n] not in base:
                    for v in f.args[n]:
                        read[f.find(v)] = True
        for b in reversed(self.graph.order):
            left: list[int] = []
            for n in reversed(f.insts[b]):
                r = f.first[n]
                if r in base and f.shapes.all[f.shape[n]].kind == PTRADD:
                    if r not in read:
                        continue
                    read[f.find(f.args[n][0])] = True
                left.append(n)
            left.reverse()
            f.insts[b] = left

    # ---- the order

    def is_exit(self, b: int) -> bool:
        f = self.f
        some = f.insts[b]
        return f.shapes.all[f.shape[some[-1]]].kind == RET and any([f.shapes.all[f.shape[n]].kind == CALL for n in some])

    def arrange(self) -> None:
        g = self.graph
        if g.irreducible_edge():
            raise Refused("a loop with two ways in")
        n = len(self.f.insts)
        rest = g.order
        for h in g.order:
            tails = [p for p in g.preds[h] if g.rank[h] <= g.rank[p]]
            if not tails:
                continue
            body = [False] * n
            body[h] = True
            while tails:
                b = tails.pop()
                if not body[b]:
                    body[b] = True
                    tails += g.preds[b]
            # the loop's blocks come together, where its head is; an outer loop's head is met first
            at = rest.index(h)
            rest = rest[:at] + [b for b in rest if body[b]] + [b for b in rest[at:] if not body[b]]
        exits = [b for b in g.order if b != 0 and self.is_exit(b)]
        for b in exits:
            self.cold[b] = True
        rest = [b for b in rest if not self.cold[b]]
        # an exit comes right behind the last block that goes there, so that what it reads does not live through the loop
        place = [0] * n
        for i in range(len(rest)):
            place[rest[i]] = i
        none: list[int] = []
        behind = [none] * len(rest)
        for b in exits:
            k = 0
            for p in g.preds[b]:
                k = max(k, place[p])
            behind[k] = behind[k] + [b]
        for i in range(len(rest)):
            self.order.append(rest[i])
            if behind[i]:
                self.order += behind[i]

    # ---- liveness

    def touch(self, v: int, at: int) -> None:
        if self.start[v] < 0:
            self.start[v] = self.end[v] = at
            self.values.append(v)
        elif at > self.end[v]:
            self.end[v] = at

    def live(self) -> None:
        f = self.f
        n = len(f.insts)
        first = [0] * n  # a block's first position, and the one behind it
        behind = [0] * n
        home = [-1] * len(f.type)  # by value: the block it is made in
        seen = [-1] * n  # by block: the last value that was found to live into it
        calls: list[int] = []
        at = 0
        for p in f.params:
            home[p] = 0
            self.touch(p, 0)
        for b in self.order:
            first[b] = at
            at += 2 * len(f.insts[b]) + 2
            behind[b] = at - 1
        for b in self.order:
            at = first[b]
            for p in f.takes[b]:
                home[p] = b
                self.touch(p, at)
            for i in f.insts[b]:
                at += 2
                args = f.args[i]
                for k in range(len(args)):
                    v = f.find(args[k])
                    args[k] = v
                    if f.what[v] == MADE:
                        self.uses[v] += 1
                        if home[v] == b:
                            if at > self.end[v]:
                                self.end[v] = at
                        else:
                            self.reach(v, b, at, home[v], first, behind, seen)
                sh = f.shapes.all[f.shape[i]]
                r = f.first[i]
                for k in range(len(sh.results)):
                    home[r + k] = b
                    self.touch(r + k, at + 1)
                if r >= 0 and args and f.type[args[0]] == f.type[r]:
                    self.hint[r] = args[0]
                if sh.kind == CALL and not self.cold[b] and sh.inst.callee[0] != "!":
                    calls.append(at)
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                for k in range(len(given)):
                    v = f.find(given[k])
                    given[k] = v
                    if f.what[v] == MADE:
                        self.uses[v] += 1
                        if home[v] == b:
                            if at > self.end[v]:
                                self.end[v] = at
                        else:
                            self.reach(v, b, at, home[v], first, behind, seen)
                        p = f.takes[f.to[e]][k]
                        if self.start[p] >= 0:  # (round a loop: p has its place first)
                            self.hint[v] = p
        for b in self.order:
            if self.cold[b]:  # (what lives elsewhere is not live in an exit, whatever its interval covers)
                self.exit(b)
        for v in self.values:
            for c in calls:
                if self.start[v] < c < self.end[v]:
                    self.crosses[v] = True
        # (a parameter is placed before the values that come to it round the loop, and after those that come from above)
        for b in self.order:
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                takes = f.takes[f.to[e]]
                for k in range(len(given)):
                    if f.what[given[k]] == MADE and self.hint[takes[k]] < 0:
                        self.hint[takes[k]] = given[k]

    def reach(self, v: int, b: int, at: int, home: int, first: list[int], behind: list[int], seen: list[int]) -> None:
        """v is read in block b, at a place, and made in another."""
        if at > self.end[v]:
            self.end[v] = at
        if seen[b] == v:
            return
        todo = self.todo
        todo.append(b)
        seen[b] = v
        while todo:
            b = todo.pop()
            for p in self.graph.preds[b]:
                if behind[p] > self.end[v]:
                    self.end[v] = behind[p]
                if p != home and seen[p] != v:
                    seen[p] = v
                    todo.append(p)

    def exit(self, b: int) -> None:
        f = self.f
        later: dict[int, bool] = {}
        for i in reversed(f.insts[b]):
            sh = f.shapes.all[f.shape[i]]
            for k in range(len(sh.results)):
                later.pop(f.first[i] + k, None)
            if sh.kind == CALL:
                for v in later:
                    self.crosses[v] = True
            for v in f.args[i]:
                if f.what[v] == MADE:
                    later[v] = True

    # ---- the scan

    def scan(self) -> None:
        f = self.f
        floats_of = f.shapes.floats
        saved = CALLEE_SAVED[: self.registers]
        any_int = (CALLER_SAVED + CALLEE_SAVED)[: self.registers]
        any_float = FLOATS[: self.registers]
        none: list[int] = []
        holds = [[-1] * 16, [-1] * 16]  # by register, of ints and of floats: the value in it
        for v in self.values:
            at = self.start[v]
            floats = floats_of[f.type[v]]
            held = holds[1 if floats else 0]
            if floats:
                may = none if self.crosses[v] else any_float
            else:
                may = saved if self.crosses[v] else any_int
            free = -1
            h = self.hint[v]
            p = self.place[h] if h >= 0 else -1
            if p >= 0 and p in may and (held[p] < 0 or self.end[held[p]] < at):
                free = p
            else:
                for r in may:
                    if held[r] < 0 or self.end[held[r]] < at:
                        free = r
                        break
            if free >= 0:
                self.place[v] = free
                held[free] = v
                if not floats:
                    self.used[free] = True
                continue
            # the one that is needed last goes to memory: of those whose register would do
            last = v
            for r in may:
                if self.end[held[r]] > self.end[last]:
                    last = held[r]
            if last != v:
                self.place[v] = self.place[last]
                held[self.place[v]] = v
            self.slots += 1
            self.place[last] = -1 - self.slots
