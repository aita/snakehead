# SPDX-License-Identifier: MIT
"""Where each value is: the order of the blocks, what lives where, and a linear scan.

A value has one interval, from its definition to its last use in the order, and one place for all of it: a register
or a slot of the frame. Where registers are wanting, the value that is used least often goes to memory: a use counts by the loops around it,
and less in a block that calls the runtime. A value that lives across a call may be in a register that calls change, if it is used more often than
that call is made: the call saves it (`across`). **A loop's blocks are together in the order**, so an interval that covers its first and its last block covers
the loop; what a loop reads and does not write lives to its end, by liveness.
"""

from __future__ import annotations

from snkbe.flat import MADE
from snkbe.shape import CALL, RET
from snkgen.select import Selection
from snkgen.target import CHANGES, LEAVES, Refused

NOWHERE = -1  # a place: a register's number, or -2, -3 .. for the first and second slot of the frame


class Allocation:
    def __init__(self, s: Selection, registers: int = 99) -> None:
        self.s = s
        self.f = s.f
        self.target = s.target
        self.registers = registers  # no more of each kind than so many (to test what spills)
        self.graph = s.graph
        f = self.f
        n = len(f.type)
        self.order: list[int] = []
        self.cold = [False] * len(f.insts)  # the exits: a block that calls and returns, what a guard leaves by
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
        self.used = [False] * 32  # callee-saved registers
        self.arrange()
        self.live()
        self.scan()

    # ---- the order

    def is_exit(self, b: int) -> bool:
        f = self.f
        some = f.insts[b]
        return f.shapes.all[f.shape[some[-1]]].kind == RET and (b in f.exits or any([f.shapes.all[f.shape[n]].kind == CALL for n in some]))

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
            if not self.cold[b] and self.often[b] > 1 and (b in self.f.seldom or any([self.asks(i) for i in self.f.insts[b]])):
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
        r = self.target.rules[self.s.rule[i]] if self.s.rule[i] >= 0 else None
        return r is not None and r.calls == CHANGES and not r.pointer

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
                    v = args[k]
                    if f.what[v] == MADE:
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
                if sh.kind == CALL and not self.cold[b] and self.target.rules[self.s.rule[i]].calls != LEAVES:
                    calls.append((at, i, 2 * often))
            some = f.edges[f.insts[b][-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                for k in range(len(given)):
                    v = given[k]
                    if f.what[v] == MADE:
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
        target = self.target
        saved = target.saved[: self.registers]
        any_int = (target.changed + target.saved)[: self.registers]
        changed = [r for r in target.changed if r in any_int]
        any_float = target.floats[: self.registers]
        none: list[int] = []
        until: list[int] = []  # by slot of the frame: where the last value in it ends
        holds = [[-1] * 32, [-1] * 32]  # by register, of ints and of floats: the value in it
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
            self.across[i] = [v for v in self.across[i] if self.place[v] >= 0 and (floats_of[f.type[v]] or self.place[v] not in target.saved)]
            self.saves = max(self.saves, len(self.across[i]))
