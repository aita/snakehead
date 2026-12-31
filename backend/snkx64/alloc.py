# SPDX-License-Identifier: MIT
"""Where each value is: the order of the blocks, what lives where, and a linear scan.

A value has one interval, from its definition to its last use in the order, and one place for all of it: a register
or a slot of the frame. Where registers are wanting, the value that is used least often goes to memory: a use counts by the loops around it,
and less in a block that calls the runtime. A value that lives across a call may be in a register that calls change, if it is used more often than
that call is made: the call saves it (`across`). **A loop's blocks are together in the order**, so an interval that covers its first and its last block covers
the loop; what a loop reads and does not write lives to its end, by liveness.
"""

from __future__ import annotations

from snkbe.flat import INT, MADE, SYM, Flat
from snkbe.shape import ADDR, CALL, ITOP, LOAD, PTOI, PTRADD, RET, STORE, T_I64
from snkx64.asm import *


class Refused(Exception):
    pass


# rax, rdx and r11, xmm14 and xmm15 are the emitter's own
CALLER_SAVED = [RCX, RSI, RDI, R8, R9, R10]
CALLEE_SAVED = [RBX, R12, R13, R14, R15, RBP]
FLOATS = list(range(14))
NOWHERE = -1  # a place: a register's number, or -2, -3 .. for the first and second slot of the frame


class Allocation:
    def __init__(self, f: Flat, registers: int = 99, near: list[str] | None = None) -> None:
        """`near`: symbols that an instruction reaches by itself, from where it is."""
        self.f = f
        self.near = [] if near is None else near
        self.registers = registers  # no more of each kind than so many (to test what spills)
        self.graph = f.graph()
        n = len(f.type)
        self.order: list[int] = []
        self.cold = [False] * len(f.insts)  # the exits: a block that calls and returns, what a guard leaves by
        self.uses = [0] * n
        self.start = [-1] * n
        self.end = [0] * n
        self.crosses = [False] * n  # a call that comes back is within it
        self.saving = [0] * n  # ... what saving it there would cost
        self.weight = [0] * n  # how often it is used
        self.often = [1] * len(f.insts)  # ... and a block run
        self.across: dict[int, list[int]] = {}  # by call: the values that live on behind it
        self.saves = 0  # words of the frame for those in registers that it changes
        self.place = [NOWHERE] * n
        self.hint = [-1] * n  # a value it would do well to share a place with, and which is placed before it
        self.values: list[int] = []  # by where they start
        self.slots = 0
        self.todo: list[int] = []
        self.used = [False] * 16  # callee-saved registers
        self.offset: dict[int, int] = {}  # by load or store: how far behind its address, which is what a constant was added to
        self.scale: dict[int, int] = {}  # ... and what its last operand, an index, is multiplied by: 2 to that power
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
        index: dict[int, int] = {}
        sizes: dict[int, int] = {}
        for b in self.graph.order:  # (an address as a number, and the other way: in the same register)
            rest = [n for n in f.insts[b] if f.shapes.all[f.shape[n]].kind not in [ITOP, PTOI] or f.what[f.find(f.args[n][0])] != MADE]
            if len(rest) < len(f.insts[b]):
                for n in f.insts[b]:
                    if f.shapes.all[f.shape[n]].kind in [ITOP, PTOI] and f.what[f.find(f.args[n][0])] == MADE:
                        f.same[f.first[n]] = f.find(f.args[n][0])
                f.insts[b] = rest
        for b in self.graph.order:
            for n in f.insts[b]:
                kind = f.shapes.all[f.shape[n]].kind
                a = f.args[n]
                if kind == PTRADD:
                    p, k = f.find(a[0]), f.find(a[1])
                    if f.what[k] == INT and p not in index and (f.what[p] == MADE or f.what[p] == SYM and f.symbols[f.num[p]] in self.near):
                        at = f.num[k] + far.get(p, 0)
                        if -(1 << 30) <= at < 1 << 30:
                            base[f.first[n]], far[f.first[n]] = base.get(p, p), at
                elif kind == ADDR:
                    plan = f.shapes.all[f.shape[n]].plan
                    p = f.find(a[0])
                    at = plan[0] + far.get(p, 0)  # (indexes that are numbers are a part of the offset)
                    fixed = all([f.what[f.find(a[k])] == INT for k in range(1, len(plan))])
                    if fixed:
                        for k in range(1, len(plan)):
                            at += f.num[f.find(a[k])] * plan[k]
                    if fixed and f.what[p] == MADE and p not in index and -(1 << 30) <= at < 1 << 30:
                        base[f.first[n]], far[f.first[n]] = base.get(p, p), at
                    if not fixed and len(plan) == 2 and plan[1] in [1, 2, 4, 8] and f.what[p] == MADE:
                        i = f.find(a[1])
                        if f.what[i] == MADE and f.type[i] == T_I64 and p not in index:
                            base[f.first[n]], far[f.first[n]] = base.get(p, p), plan[0] + far.get(p, 0)
                            index[f.first[n]], sizes[f.first[n]] = i, [1, 2, 4, 8].index(plan[1])
                elif kind == LOAD or kind == STORE:
                    i = 0 if kind == LOAD else 1
                    p = f.find(a[i])
                    if p in base:
                        f.args[n] = [base[p]] if i == 0 else [a[0], base[p]]
                        self.offset[n] = far[p]
                        if p in index:
                            f.args[n].append(index[p])
                            self.scale[n] = sizes[p]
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
                if r in base and f.shapes.all[f.shape[n]].kind in [PTRADD, ADDR]:
                    if r not in read:
                        continue
                    for v in f.args[n]:
                        read[f.find(v)] = True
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
            for b in range(n):
                if body[b] and self.often[b] < 1 << 12:
                    self.often[b] *= 8
            # the loop's blocks come together, where its head is; an outer loop's head is met first
            at = rest.index(h)
            rest = rest[:at] + [b for b in rest if body[b]] + [b for b in rest[at:] if not body[b]]
        exits = [b for b in g.order if b != 0 and self.is_exit(b)]
        for b in exits:
            self.cold[b] = True
            self.often[b] = 0
        for b in rest:
            if not self.cold[b] and self.often[b] > 1 and any([self.asks(i) for i in self.f.insts[b]]):
                self.often[b] //= 8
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

    def asks(self, i: int) -> bool:
        """A call of the runtime's: longer than what is done around it."""
        sh = self.f.shapes.all[self.f.shape[i]]
        return sh.kind == CALL and sh.inst.callee[0] not in "!@"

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
        seen: list[dict[int, bool]] = [{} for _ in range(n)]  # by block: the values that were found to live into it
        calls: list[tuple[int, int, int]] = []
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
            often = self.often[b]
            for p in f.takes[b]:
                home[p] = b
                self.touch(p, at)
                self.weight[p] += often
            for i in f.insts[b]:
                at += 2
                args = f.args[i]
                for k in range(len(args)):
                    v = f.find(args[k])
                    args[k] = v
                    if f.what[v] == MADE:
                        self.uses[v] += 1
                        self.weight[v] += often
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
                    self.weight[r + k] += often
                if r >= 0 and args and f.type[args[0]] == f.type[r]:
                    self.hint[r] = args[0]
                if sh.kind == CALL and not self.cold[b] and sh.inst.callee[0] != "!":
                    calls.append((at, i, 2 * often))
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                for k in range(len(given)):
                    v = f.find(given[k])
                    given[k] = v
                    if f.what[v] == MADE:
                        self.uses[v] += 1
                        self.weight[v] += often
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
            low, high = 0, len(calls)  # (they are in order)
            while low < high:
                k = (low + high) // 2
                if calls[k][0] <= self.start[v]:
                    low = k + 1
                else:
                    high = k
            while low < len(calls) and calls[low][0] < self.end[v]:
                self.cross(v, calls[low][1], calls[low][2])
                low += 1
        # (a parameter is placed before the values that come to it round the loop, and after those that come from above)
        for b in self.order:
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                takes = f.takes[f.to[e]]
                for k in range(len(given)):
                    if f.what[given[k]] == MADE and self.hint[takes[k]] < 0:
                        self.hint[takes[k]] = given[k]

    def cross(self, v: int, call: int, cost: int) -> None:
        self.crosses[v] = True
        self.saving[v] += cost
        if call not in self.across:
            self.across[call] = []
        self.across[call].append(v)

    def reach(self, v: int, b: int, at: int, home: int, first: list[int], behind: list[int], seen: list[dict[int, bool]]) -> None:
        """v is read in block b, at a place, and made in another."""
        if at > self.end[v]:
            self.end[v] = at
        if v in seen[b]:
            return
        todo = self.todo
        todo.append(b)
        seen[b][v] = True
        while todo:
            b = todo.pop()
            for p in self.graph.preds[b]:
                if behind[p] > self.end[v]:
                    self.end[v] = behind[p]
                if p != home and v not in seen[p]:
                    seen[p][v] = True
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
                    self.cross(v, i, 0)
            for v in f.args[i]:
                if f.what[v] == MADE:
                    later[v] = True

    # ---- the scan

    def scan(self) -> None:
        f = self.f
        floats_of = f.shapes.floats
        saved = CALLEE_SAVED[: self.registers]
        any_int = (CALLER_SAVED + CALLEE_SAVED)[: self.registers]
        changed = [r for r in CALLER_SAVED if r in any_int]
        any_float = FLOATS[: self.registers]
        none: list[int] = []
        until: list[int] = []  # by slot of the frame: where the last value in it ends
        holds = [[-1] * 16, [-1] * 16]  # by register, of ints and of floats: the value in it
        for v in self.values:
            at = self.start[v]
            floats = floats_of[f.type[v]]
            held = holds[1 if floats else 0]
            saves = self.saving[v] < self.weight[v]
            if floats:
                may = none if self.crosses[v] and not saves else any_float
            elif self.crosses[v]:
                may = saved + changed if saves else saved
            else:
                may = any_int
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
            # the one that is used least goes to memory, of those the one that is needed last: of those whose register would do
            last = v
            for r in may:
                w = held[r]
                if self.weight[w] < self.weight[last] or self.weight[w] == self.weight[last] and self.end[w] > self.end[last]:
                    last = w
            if last != v:
                self.place[v] = self.place[last]
                held[self.place[v]] = v
            slot = 0
            while slot < self.slots and until[slot] >= self.start[last]:
                slot += 1
            if slot == self.slots:
                self.slots += 1
                until.append(0)
            until[slot] = self.end[last]
            self.place[last] = -2 - slot
        for i in self.across:
            self.across[i] = [v for v in self.across[i] if self.place[v] >= 0 and (floats_of[f.type[v]] or self.place[v] not in CALLEE_SAVED)]
            self.saves = max(self.saves, len(self.across[i]))
