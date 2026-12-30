# SPDX-License-Identifier: MIT
"""MIR to MIR: Python's ints become machine integers behind guards, and the guards that a fact
makes needless are left out. Then dead code."""

from __future__ import annotations

from step0.code import (
    ADDO, AND, ENTRY, I, I2F, ICMP, KI, MULO, OR, PARAM, PY_ADD, PY_AND, PY_I2F, PY_MASK, PY_MUL,
    PY_OR, PY_SUB, PY_XOR, SMALL, SUBO, W, XOR, State, Unit,
)  # fmt: skip

EXPANSION: dict[int, int] = {PY_ADD: ADDO, PY_SUB: SUBO, PY_MUL: MULO, PY_AND: AND, PY_OR: OR, PY_XOR: XOR, PY_I2F: I2F}


class Lower:
    def __init__(self, u: Unit) -> None:
        self.u = u
        self.small = [False] * len(u.vals)
        self.became = list(range(len(u.vals)))  # a value tested to be small, after its test

    def facts(self) -> None:
        """Which ints are small: a loop's parameter is, if all that goes into it is. What the unit
        finds in the VM's registers is taken to be, and tested once, before the loop."""
        u = self.u
        small = self.small
        for v in range(len(u.vals)):
            i = u.vals[v]
            small[v] = i.ty == I or (i.op == ENTRY and i.ty == W)
        changed = True
        while changed:
            changed = False
            for b in u.blocks:
                if b.to0 > 0:
                    changed = self.flows(u.blocks[b.to0].params, b.args0) or changed
                if b.to1 > 0:
                    changed = self.flows(u.blocks[b.to1].params, b.args1) or changed

    def flows(self, params: list[int], args: list[int]) -> bool:
        changed = False
        for k in range(len(params)):
            if self.small[params[k]] and not self.small[args[k]]:
                self.small[params[k]] = False
                changed = True
        return changed

    def entry_tests(self) -> None:
        """The entry's registers that an int comes out of: found from what is read as one."""
        u = self.u
        n = len(u.vals)
        wanted = [False] * n
        for v in range(n):
            i = u.vals[v]
            if PY_ADD <= i.op <= PY_I2F:
                wanted[i.a] = True
                if i.b >= 0:
                    wanted[i.b] = True
            elif i.op == PARAM and i.ty == I:
                wanted[v] = True
        for b in u.blocks:
            if b.end == ICMP:
                wanted[b.a] = True
                wanted[b.b] = True
        for b in u.blocks:
            if b.to0 > 0:
                self.back(wanted, u.blocks[b.to0].params, b.args0)
            if b.to1 > 0:
                self.back(wanted, u.blocks[b.to1].params, b.args1)
        entry = u.blocks[0]
        out: list[int] = []
        first = -1
        for v in entry.insts:
            out.append(v)
        for v in entry.insts:
            if u.vals[v].op == ENTRY and wanted[v] and u.vals[v].ty == W:
                if first < 0:
                    first = self.entry_state()
                t = self.new(SMALL, I, v, -1, 0, first)
                self.became[v] = t
                out.append(t)
        entry.insts = out

    def back(self, wanted: list[bool], params: list[int], args: list[int]) -> None:
        for k in range(len(params)):
            if wanted[params[k]]:
                wanted[args[k]] = True

    def entry_state(self) -> int:
        self.u.states.append(State(self.u.entry, [], []))
        return len(self.u.states) - 1

    def new(self, op: int, ty: int, a: int, b: int, imm: int, state: int) -> int:
        self.small.append(True)
        v = self.u.new(op, ty, a, b, imm, state)
        self.became.append(v)
        return v

    def int_of(self, v: int, out: list[int], state: int) -> int:
        """The int v, tested where nothing says that it is small."""
        r = self.became[v]
        if not self.small[r]:
            r = self.new(SMALL, I, r, -1, 0, state)
            out.append(r)
        return r

    def expand(self) -> None:
        u = self.u
        for b in u.blocks:
            out: list[int] = []
            for v in b.insts:
                i = u.vals[v]
                if PY_ADD <= i.op <= PY_I2F:
                    i.a = self.int_of(i.a, out, i.state)
                    if i.b >= 0:
                        i.b = self.int_of(i.b, out, i.state)
                    if i.op == PY_MASK:
                        i.b = self.new(KI, I, -1, -1, i.imm, -1)
                        out.append(i.b)
                        i.op = AND
                        i.imm = 0
                    else:
                        i.op = EXPANSION[i.op]
                    if i.op >= AND:
                        i.state = -1
                elif i.op != PARAM and i.a >= 0 and i.op != SMALL:
                    i.a = self.became[i.a]
                    if i.b >= 0:
                        i.b = self.became[i.b]
                out.append(v)
            if b.end == ICMP:
                b.a = self.int_of(b.a, out, b.state)
                b.b = self.int_of(b.b, out, b.state)
            b.insts = out
            for k in range(len(b.args0)):
                b.args0[k] = self.became[b.args0[k]]
            for k in range(len(b.args1)):
                b.args1[k] = self.became[b.args1[k]]
        for s in u.states:
            for k in range(len(s.vals)):
                s.vals[k] = self.became[s.vals[k]]

    def dead(self) -> None:
        """What nothing reads goes, parameters too."""
        u = self.u
        used = [False] * len(u.vals)
        work: list[int] = []

        def use(v: int) -> None:
            if v >= 0 and not used[v]:
                used[v] = True
                work.append(v)

        def state(s: int) -> None:
            if s >= 0:
                for v in u.states[s].vals:
                    use(v)

        where: dict[int, list[int]] = {}  # a parameter's arguments
        for b in u.blocks:
            for v in b.insts:
                i = u.vals[v]
                if i.state >= 0:
                    use(v)
            if b.end >= ICMP:
                use(b.a)
                use(b.b)
            state(b.state)
            if b.to0 > 0:
                for k, p in enumerate(u.blocks[b.to0].params):
                    where.setdefault(p, []).append(b.args0[k])
            if b.to1 > 0:
                for k, p in enumerate(u.blocks[b.to1].params):
                    where.setdefault(p, []).append(b.args1[k])
        while len(work) > 0:
            v = work.pop()
            i = u.vals[v]
            if i.op == PARAM:
                for x in where[v]:
                    use(x)
            else:
                use(i.a)
                use(i.b)
                state(i.state)
        for b in u.blocks:
            b.insts = [v for v in b.insts if used[v]]
            if b.to0 > 0:
                b.args0 = [b.args0[k] for k, p in enumerate(u.blocks[b.to0].params) if used[p]]
            if b.to1 > 0:
                b.args1 = [b.args1[k] for k, p in enumerate(u.blocks[b.to1].params) if used[p]]
        for b in u.blocks:
            b.params = [p for p in b.params if used[p]]

    def run(self) -> None:
        self.facts()
        self.entry_tests()
        self.expand()
        self.dead()
