# SPDX-License-Identifier: MIT
"""Which rule each instruction is written by, and what it takes in: said here, before the registers are given out, for all that comes after.

It is a table beside the function, not another form of it: `rule` by instruction, TAKEN for one whose work another does; `took`, whose; and of
loads and stores the offset and the scale of the index that the address was found to have. Whatever has no rule is refused here.
"""

from __future__ import annotations

from snkbe.flat import INT, MADE, SYM, Flat
from snkbe.shape import ADDR, ITOP, LOAD, PTOI, PTRADD, STORE, T_I64, Shape
from snkgen.target import NONE, TAKEN, Refused, Target


class Selection:
    def __init__(self, f: Flat, target: Target, near: list[str] | None = None) -> None:
        """`near`: symbols that an instruction reaches by itself, from where it is."""
        self.f = f
        self.target = target
        self.near = [] if near is None else near
        self.graph = f.graph()
        self.rule = [NONE] * len(f.shape)
        self.took: dict[int, list[int]] = {}
        self.uses = [0] * len(f.type)
        self.offset: dict[int, int] = {}  # by load or store: how far behind its address, which is what a constant was added to
        self.scale: dict[int, int] = {}  # ... and what its last operand, an index, is multiplied by: 2 to that power
        # by address that is another and a constant, and perhaps an index: these; -1: it is none
        self.base = [-1] * len(f.type)
        self.far = [0] * len(f.type)
        self.index = [-1] * len(f.type)
        self.size = [0] * len(f.type)
        self.look()

    def shape(self, n: int) -> Shape:
        return self.f.shapes.all[self.f.shape[n]]

    def refuse(self, n: int, why: str = "") -> None:
        raise Refused(why if why else f"the instruction {self.shape(n).inst.op} of these types")

    def take(self, n: int, rule: int, some: list[int]) -> None:
        """n is written by another rule, which does the work of these too."""
        self.rule[n] = rule
        self.took[n] = some
        for i in some:
            self.rule[i] = TAKEN

    def look(self) -> None:
        """The rules by the instructions' types; how often each value is read; and an address that is another and a constant is worked out where it is read or
        written, by the instruction itself. In the blocks' order a value is met before what reads it, so once is enough."""
        f, target, uses, same, what = self.f, self.target, self.uses, self.f.same, self.f.what
        rules = target.known(f.shapes)
        emptied: list[int] = []  # blocks with an address that may not be wanted any more
        for b in self.graph.order:
            insts = f.insts[b]
            gone = folds = False
            for n in insts:
                s = f.shape[n]
                r = rules[s] if s < len(rules) else target.rule(f.shapes, s)
                if r == NONE:
                    self.refuse(n)
                self.rule[n] = r
                args = f.args[n]
                for k in range(len(args)):
                    v = args[k]
                    if same[v] != v:
                        args[k] = f.find(v)
                sh = f.shapes.all[s]
                kind = sh.kind
                if kind == LOAD:
                    if self.base[args[0]] >= 0:
                        self.reach(n, 0)
                elif kind == STORE:
                    if self.base[args[1]] >= 0:
                        self.reach(n, 1)
                elif kind == PTRADD or kind == ADDR:
                    folds = self.sum(n, sh) or folds
                elif (kind == ITOP or kind == PTOI) and what[args[0]] == SYM:  # (the address of a symbol as a number: the symbol)
                    same[f.first[n]] = f.symbol(f.type[f.first[n]], f.symbols[f.num[args[0]]])
                    for each in [uses, self.far, self.size]:
                        each.append(0)
                    self.base.append(-1)
                    self.index.append(-1)
                    self.rule[n] = NONE
                    gone = True
                    continue
                elif (kind == ITOP or kind == PTOI) and what[args[0]] == MADE:  # (an address as a number, and the other way: in the same register)
                    same[f.first[n]] = args[0]
                    self.rule[n] = NONE
                    gone = True
                    continue
                for v in f.args[n]:
                    if what[v] == MADE:
                        uses[v] += 1
            if gone:
                f.insts[b] = [n for n in insts if self.rule[n] != NONE]
            if folds:
                emptied.append(b)
            some = f.edges[insts[-1]]
            for e in range(some, some + f.ways_out(b)):
                given = f.given[e]
                for k in range(len(given)):
                    v = given[k]
                    if same[v] != v:
                        v = f.find(v)
                        given[k] = v
                    if what[v] == MADE:
                        uses[v] += 1
        for b in reversed(emptied):
            left: list[int] = []
            for n in reversed(f.insts[b]):
                r = f.first[n]
                if r >= 0 and self.base[r] >= 0 and uses[r] == 0:
                    self.rule[n] = NONE
                    for v in f.args[n]:
                        if what[v] == MADE:
                            uses[v] -= 1
                else:
                    left.append(n)
            left.reverse()
            f.insts[b] = left

    # ---- addresses

    def sum(self, n: int, sh: Shape) -> bool:
        """Whether this address is another, a constant, and perhaps an index times what the processor multiplies by."""
        f = self.f
        a = f.args[n]
        p, r = a[0], f.first[n]
        if self.index[p] >= 0:
            return False
        at = self.far[p]
        index = -1
        size = 0
        if sh.kind == PTRADD:
            if f.what[a[1]] != INT or not (f.what[p] == MADE or f.what[p] == SYM and f.symbols[f.num[p]] in self.near):
                return False
            at += f.num[a[1]]
        else:
            if f.what[p] != MADE:
                return False
            plan = sh.plan
            at += plan[0]
            for k in range(1, len(plan)):
                i = a[k]
                if f.what[i] == INT:  # (it is a part of the offset)
                    at += f.num[i] * plan[k]
                elif len(plan) > 2 or f.what[i] != MADE or f.type[i] != T_I64 or plan[k] not in self.target.scales:
                    return False
                else:
                    index, size = i, self.target.scales.index(plan[k])
        if not -self.target.farthest <= at < self.target.farthest:
            return False
        self.base[r] = self.base[p] if self.base[p] >= 0 else p
        self.far[r] = at
        self.index[r], self.size[r] = index, size
        return True

    def reach(self, n: int, i: int) -> None:
        """A load or store whose operand i is such an address."""
        a = self.f.args[n]
        p = a[i]
        some = [self.base[p]] if i == 0 else [a[0], self.base[p]]
        self.offset[n] = self.far[p]
        if self.index[p] >= 0:
            some.append(self.index[p])
            self.scale[n] = self.size[p]
        self.f.args[n] = some
