# SPDX-License-Identifier: MIT
"""A function as rows of machine code, each value being where `alloc.py` put it: what is the same for every processor: the blocks and their order, the frame,
the ways between blocks, calls. Each instruction is written by its rule, which with the moves is the processor's (`snkx64/write.py`, `rules.py`)."""

from __future__ import annotations

from snkbe.flat import FLOAT, INT, MADE, Flat
from snkbe.shape import CALL, T_I8, Shape
from snkgen.alloc import Allocation
from snkgen.moves import VALUE, Moves
from snkgen.rows import Rows
from snkgen.target import LEAVES, TAKEN


class Writer:
    def __init__(self, rows: Rows, a: Allocation, known: dict[str, int]) -> None:
        self.rows = rows
        self.a = a
        self.s = a.s
        self.f: Flat = a.f
        self.target = a.target
        self.shapes = a.f.shapes
        self.known = known  # the labels of the functions that have code
        f = a.f
        self.saved = [r for r in self.target.saved if a.used[r]]
        # what is passed to calls on the stack, then the slots
        out = 0
        for b in f.order:
            for n in f.insts[b]:
                sh = f.shapes.all[f.shape[n]]
                if sh.kind == CALL and len(sh.args) > len(self.target.int_args):
                    out = max(out, max([0] + [-w for w in self.target.convention(f.shapes, sh.args[1:] if self.target.rules[self.s.rule[n]].pointer else sh.args)]))
        self.kept = -1 - out - a.slots  # the first word for what a call saves
        self.words = out + a.slots + a.saves  # of the frame
        self.place = a.place
        for v in a.values:
            if self.place[v] < 0:
                self.place[v] += 1 - out  # (a word of the frame)
        self.labels: list[int] = [-1] * len(f.insts)
        self.next = -1  # the block that follows
        self.nothing = Moves()

    # ---- the processor's

    def move(self, to: int, source: int, floats: bool) -> None:
        """From a place, or VALUE and a constant, to a place."""
        raise NotImplementedError

    def aside(self, floats: bool) -> int:
        """A register that no value is in."""
        raise NotImplementedError

    def enter(self) -> int:
        """Makes the frame. Arguments on the stack are words of it: this, less 1 for the first, 2 for the second."""
        raise NotImplementedError

    def leave(self) -> None:
        raise NotImplementedError

    def write(self, n: int) -> None:
        """The rule of instruction n."""
        raise NotImplementedError

    # ---- operands

    def shape(self, n: int) -> Shape:
        return self.shapes.all[self.f.shape[n]]

    def word(self, v: int) -> int:
        """A constant as a register holds it: an i8 has zeros above."""
        n = self.f.num[v]
        return n & 255 if self.f.type[v] == T_I8 else n

    def is_number(self, v: int) -> bool:
        return self.f.what[v] == INT

    def is_float(self, v: int) -> bool:
        return self.f.what[v] == FLOAT

    def source(self, v: int) -> int:
        if self.f.what[v] == MADE:
            return self.place[v]
        return VALUE + v

    def result(self, n: int) -> int:
        return self.place[self.f.first[n]]

    # ---- moves

    def moves(self, m: Moves) -> None:
        to, source, floats = m.to, m.source, m.floats
        while to:
            ready = m.ready()
            if ready >= 0:
                self.move(to.pop(ready), source.pop(ready), floats.pop(ready))
                continue
            # a ring: one of its sources is kept aside
            old, kind = source[0], floats[0]
            aside = self.aside(kind)
            self.move(aside, old, kind)
            for j in range(len(to)):
                if source[j] == old and floats[j] == kind:
                    source[j] = aside

    def edge(self, e: int) -> Moves:
        f = self.f
        takes = f.takes[f.to[e]]
        if not takes:
            return self.nothing
        out = Moves()
        given = f.given[e]
        for i in range(len(takes)):
            out.add(self.place[takes[i]], self.source(given[i]), self.shapes.floats[f.type[takes[i]]])
        return out

    # ---- a function

    def run(self) -> None:
        rows, f = self.rows, self.f
        above = self.enter()
        moves = Moves()
        where = self.target.convention(self.shapes, [f.type[p] for p in f.params])
        for i in range(len(where)):
            p = f.params[i]
            moves.add(self.place[p], where[i] if where[i] >= 0 else where[i] - above, self.shapes.floats[f.type[p]])
        self.moves(moves)
        # (what is seldom done and goes on, the collector's and what is noted of Anys: behind the rest, before the exits)
        cold, rules = self.a.cold, self.target.rules
        usual = [b for b in self.a.order if not cold[b]]
        seldom = [b for b in usual if b in f.seldom or any([self.s.rule[n] >= 0 and rules[self.s.rule[n]].calls == LEAVES for n in f.insts[b]])]
        order = [b for b in usual if b not in seldom] + seldom + [b for b in self.a.order if cold[b]]
        for b in order:
            self.labels[b] = rows.label()
        g = self.a.graph
        rule = self.s.rule
        for i in range(len(order)):
            if any([g.back_edge(p, order[i]) for p in g.preds[order[i]]]):
                rows.align()
            rows.here(self.labels[order[i]])
            self.next = order[i + 1] if i + 1 < len(order) else -1
            for n in f.insts[order[i]]:
                if rule[n] != TAKEN:
                    if rows.telling:
                        rows.source(n)
                    self.write(n)

    def go(self, block: int) -> None:
        if block != self.next:
            self.rows.jump(self.labels[block])

    def go_on(self, n: int) -> None:
        """A branch with one way."""
        e = self.f.edges[n]
        self.moves(self.edge(e))
        self.go(self.f.to[e])

    def give(self, n: int) -> None:
        """The function's end, with its results."""
        f = self.f
        to = self.target.results(self.shapes, f.results)
        back = Moves()
        for i in range(len(to)):
            back.add(to[i], self.source(f.args[n][i]), self.shapes.floats[f.results[i]])
        self.moves(back)
        self.leave()

    # ---- calls

    def keep(self, n: int) -> None:
        """What a call would change and is read behind it goes to the frame."""
        kept = self.a.across.get(n, [])
        for i in range(len(kept)):
            self.move(self.kept - i, self.place[kept[i]], self.shapes.floats[self.f.type[kept[i]]])

    def pass_on(self, n: int, first: int) -> Moves:
        """The arguments from the first on, to where the convention has them."""
        types = self.shape(n).args[first:]
        where = self.target.convention(self.shapes, types)
        out = Moves()
        for i in range(len(where)):
            out.add(where[i], self.source(self.f.args[n][first + i]), self.shapes.floats[types[i]])
        return out

    def behind(self, n: int) -> None:
        """The results of a call to their places, and back what was kept."""
        f = self.f
        types = self.shape(n).results
        got = self.target.results(self.shapes, types)
        back = Moves()
        for i in range(len(got)):
            back.add(self.place[f.first[n] + i], got[i], self.shapes.floats[types[i]])
        self.moves(back)
        kept = self.a.across.get(n, [])
        for i in range(len(kept)):
            self.move(self.place[kept[i]], self.kept - i, self.shapes.floats[f.type[kept[i]]])
