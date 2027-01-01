# SPDX-License-Identifier: MIT
"""What was read before, or just written, is not read again; nor is what was worked out before, or a branch asked whose answer is known.

Only loads that say of which memory they are (`mem: field`) are looked at: one that says nothing may be asked anew for a reason.

- An address is a base and a number of bytes. **In the regions `apart` a base is where an object starts**, so that two numbers of bytes
  are two places, whatever the bases are. The caller says which regions these are.
- Memory that nobody writes is the region that no store names.
- What a path has is what each way in has, as the same value. At a loop's head: what the way in from above has, less what the loop writes.
- Where ways meet that each have a value for a place, but not the same one, the block gets a parameter for it, once something reads that place.
  Not at a loop's head: what the loop changes is read again there. Nothing is moved."""

from __future__ import annotations

from snkbe.cfg import Graph
from snkbe.flat import INT, MADE, SYM, Flat
from snkbe.shape import ADD, ADDR, ICMP, LOAD, MUL_OVF, ADD_OVF, LSHR, PTRADD, STORE

ANYWHERE = "any"


class Loads:
    def __init__(self, f: Flat, apart: list[str]) -> None:
        self.f = f
        self.apart = apart
        self.gone = 0
        # places: a base, an offset, a type and a region, by number
        self.ids: dict[tuple[int, int, int, str], int] = {}
        self.offset: list[int] = []
        self.region: list[str] = []
        self.base = -1
        self.bytes = 0
        self.symbols: dict[str, int] = {}
        self.type: list[int] = []
        # where ways with different values meet: the block, the place, and what each way in has (a value, or -2 and below: another of these)
        self.meet: list[tuple[int, int, list[tuple[int, int]]]] = []
        self.met: dict[int, int] = {}  # ... those that have a parameter
        self.graph = f.graph()
        self.had: dict[tuple[int, int, int], tuple[int, int]] = {}  # by an instruction and its operands: its first result, and the block that has it
        self.asked: dict[int, list[tuple[int, int]]] = {}  # by a truth value: blocks that are reached only if it is true (1) or not (0)

    def address(self, v: int) -> None:
        """Its base and the bytes behind it."""
        f = self.f
        self.bytes = 0
        v = f.find(v)
        while f.what[v] == MADE and f.num[v] >= 0:
            i = f.num[v]
            sh = f.shapes.all[f.shape[i]]
            args = f.args[i]
            if sh.kind == PTRADD:
                by = f.find(args[1])
                if f.what[by] != INT:
                    break
                self.bytes += f.num[by]
            elif sh.kind == ADDR and len(sh.plan) == 1:
                self.bytes += sh.plan[0]
            else:
                break
            v = f.find(args[0])
        self.base = v

    def place(self, address: int, t: int, region: str) -> int:
        self.address(address)
        key = (self.base, self.bytes, t, region)
        n = self.ids.get(key, -1)
        if n < 0:
            n = len(self.offset)
            self.ids[key] = n
            self.offset.append(self.bytes)
            self.region.append(region)
            self.type.append(t)
        return n

    def value(self, v: int) -> int:
        """What a state says of a place, as a value."""
        f = self.f
        if v >= 0:
            return f.find(v)
        c = -2 - v
        if c not in self.met:
            b, n, ways = self.meet[c]
            some = {p: self.value(x) for p, x in ways}
            v = f.fresh(self.type[n])
            self.met[c] = v
            f.takes[b] = f.takes[b] + [v]
            for p in some:
                e = f.edges[f.insts[p][-1]]
                for i in range(e, e + f.ways_out(p)):
                    if f.to[i] == b:
                        f.given[i] = f.given[i] + [some[p]]
        return self.met[c]

    def known(self, v: int) -> int:
        if v < -1 and -2 - v in self.met:
            v = self.met[-2 - v]
        return self.f.find(v) if v >= 0 else v

    def kill(self, state: dict[int, int], region: str, at: int) -> None:
        """`at`: the bytes behind an object's start where it is written; -1: anywhere in the region."""
        for n in list(state):
            r = self.region[n]
            if (r == region or region == ANYWHERE) and (at < 0 or self.offset[n] == at):
                del state[n]

    def written(self, i: int) -> list[tuple[str, int]]:
        """What an instruction writes."""
        f = self.f
        sh = f.shapes.all[f.shape[i]]
        if sh.kind == STORE and len(sh.writes) == 1:
            region = sh.writes[0]
            if region in self.apart:
                self.address(f.args[i][1])
                return [(region, self.bytes)]
            return [(region, -1)]
        return [(w, -1) for w in sh.writes]

    def run(self) -> None:
        f = self.f
        g = self.graph
        for v in range(len(f.type)):
            if f.what[v] == SYM and f.same[v] == v:
                name = f.symbols[f.num[v]]
                if name in self.symbols:
                    f.same[v] = self.symbols[name]
                else:
                    self.symbols[name] = v
        numbers: dict[tuple[int, int], int] = {}  # (a large number is a new value each time that it is written)
        for v in range(len(f.type)):
            if f.what[v] == INT and f.same[v] == v:
                n = numbers.get((f.type[v], f.num[v]), -1)
                if n < 0:
                    numbers[(f.type[v], f.num[v])] = v
                else:
                    f.same[v] = n
        all_shapes = f.shapes.all
        writes: list[list[tuple[str, int]]] = [[] for _ in f.insts]
        for b in g.order:
            for i in f.insts[b]:
                if all_shapes[f.shape[i]].writes:
                    writes[b] += self.written(i)
        none: dict[int, int] = {}
        after = [none for _ in f.insts]
        decided = False
        for b in g.order:
            state: dict[int, int] = {}
            above = [p for p in g.preds[b] if not g.back_edge(p, b)]
            if above:
                state = dict(after[above[0]])
                whole = len(above) == len(g.preds[b])
                for n in list(state):
                    ways = [(p, after[p].get(n, -1)) for p in above]
                    x = self.known(state[n])
                    if any([w == -1 for _, w in ways]):
                        del state[n]
                    elif any([self.known(w) != x for _, w in ways]):
                        if whole:
                            self.meet.append((b, n, ways))
                            state[n] = -1 - len(self.meet)
                        else:
                            del state[n]
            if len(above) < len(g.preds[b]):
                for w, at in self.loop_writes(g, b, writes):
                    self.kill(state, w, at)
            if all_shapes[f.shape[f.insts[b][0]]].kind != f.shapes.all[f.shapes.unreachable].kind:
                self.block(b, state)
            after[b] = state
            decided = self.branch(b) or decided
        for b in g.order:
            for i in f.insts[b]:
                args = f.args[i]
                for k in range(len(args)):
                    args[k] = f.find(args[k])
            for e in f.out(b):
                given = f.given[e]
                for k in range(len(given)):
                    given[k] = f.find(given[k])
        if decided:
            f.drop_unreached()

    def branch(self, b: int) -> bool:
        """What a branch says to the blocks that it alone leads to; or that it is known where it goes: then it does."""
        f = self.f
        last = f.insts[b][-1]
        if f.shape[last] != f.shapes.brif:
            return False
        c = f.find(f.args[last][0])
        e = f.edges[last]
        for at, true in self.asked.get(c, []):
            if self.graph.dominates(at, b):
                f.shape[last] = f.shapes.br
                f.args[last] = []
                f.edges[last] = e if true else e + 1
                return True
        if f.to[e] != f.to[e + 1]:
            for i in range(2):
                to = f.to[e + i]
                if len(self.graph.preds[to]) == 1:
                    if c not in self.asked:
                        self.asked[c] = []
                    self.asked[c].append((to, 1 - i))
        return False

    def loop_writes(self, g: Graph, head: int, writes: list[list[tuple[str, int]]]) -> list[tuple[str, int]]:
        seen = {head: True}
        todo = [p for p in g.preds[head] if g.back_edge(p, head)]
        out = list(writes[head])
        while todo:
            b = todo.pop()
            if b in seen:
                continue
            seen[b] = True
            out += writes[b]
            todo += g.preds[b]
        return out

    def block(self, b: int, state: dict[int, int]) -> None:
        f = self.f
        kept: list[int] = []
        for i in f.insts[b]:
            sh = f.shapes.all[f.shape[i]]
            args = f.args[i]
            for k in range(len(args)):
                args[k] = f.find(args[k])
            r = f.first[i]
            if sh.kind == LOAD:
                if sh.reads and sh.reads[0] != ANYWHERE:
                    n = self.place(args[0], sh.results[0], sh.reads[0])
                    if n in state:
                        f.same[r] = self.value(state[n])
                        self.gone += 1
                        continue
                    state[n] = r
            elif ADD <= sh.kind <= LSHR or ADD_OVF <= sh.kind <= MUL_OVF or sh.kind in [ICMP, PTRADD]:
                if sh.kind == PTRADD and f.what[args[1]] == INT:  # (a part of the load, or one instruction where it is wanted)
                    kept.append(i)
                    continue
                key = (f.shape[i], args[0], args[1])
                have = self.had.get(key, (-1, -1))
                if have[0] >= 0 and self.graph.dominates(have[1], b):
                    for k in range(len(sh.results)):
                        f.same[r + k] = f.find(have[0] + k)
                    self.gone += 1
                    continue
                self.had[key] = (r, b)
            elif sh.writes:
                for w, at in self.written(i):
                    self.kill(state, w, at)
                if sh.kind == STORE and sh.writes[0] != ANYWHERE:
                    state[self.place(args[1], f.type[args[0]], sh.writes[0])] = args[0]
            kept.append(i)
        f.insts[b] = kept


def forward_loads(f: Flat, apart: list[str]) -> int:
    """How many instructions it took out."""
    x = Loads(f, apart)
    x.run()
    return x.gone
