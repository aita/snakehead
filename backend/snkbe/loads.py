# SPDX-License-Identifier: MIT
"""What was read before, or just written, is not read again.

Only loads that say of which memory they are (`mem: field`) are looked at: one that says nothing may be asked anew for a reason.

- An address is a base and a number of bytes. **In the regions `apart` a base is where an object starts**, so that two numbers of bytes
  are two places, whatever the bases are. The caller says which regions these are.
- Memory that nobody writes is the region that no store names.
- What a path has is what each way in has, as the same value. At a loop's head: what the way in from above has, less what the loop writes.
  Nothing is moved, and no parameter is made: a value that differs by the way is read again."""

from __future__ import annotations

from snkbe.cfg import Graph
from snkbe.flat import INT, MADE, SYM, Flat
from snkbe.shape import ADDR, LOAD, PTRADD, STORE

ANYWHERE = "any"


class Loads:
    def __init__(self, f: Flat, apart: list[str]) -> None:
        self.f = f
        self.apart = apart
        self.gone = 0
        # places: a base, an offset, a type and a region, by number
        self.ids: dict[tuple[int, int, int], int] = {}
        self.offset: list[int] = []
        self.region: list[str] = []
        self.base = -1
        self.bytes = 0
        self.symbols: dict[str, int] = {}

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
        key = (self.base, self.bytes, t)
        n = self.ids.get(key, -1)
        if n < 0:
            n = len(self.offset)
            self.ids[key] = n
            self.offset.append(self.bytes)
            self.region.append(region)
        return n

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
        g = f.graph()
        for v in range(len(f.type)):
            if f.what[v] == SYM and f.same[v] == v:
                name = f.symbols[f.num[v]]
                if name in self.symbols:
                    f.same[v] = self.symbols[name]
                else:
                    self.symbols[name] = v
        all_shapes = f.shapes.all
        writes: list[list[tuple[str, int]]] = [[] for _ in f.insts]
        for b in g.order:
            for i in f.insts[b]:
                if all_shapes[f.shape[i]].writes:
                    writes[b] += self.written(i)
        none: dict[int, int] = {}
        after = [none for _ in f.insts]
        for b in g.order:
            state: dict[int, int] = {}
            above = [p for p in g.preds[b] if not g.back_edge(p, b)]
            if above:
                state = dict(after[above[0]])
                for p in above[1:]:
                    other = after[p]
                    for n in list(state):
                        if n not in other or f.find(other[n]) != f.find(state[n]):
                            del state[n]
            if len(above) < len(g.preds[b]):
                for w, at in self.loop_writes(g, b, writes):
                    self.kill(state, w, at)
            if all_shapes[f.shape[f.insts[b][0]]].kind != f.shapes.all[f.shapes.unreachable].kind:
                self.block(b, state)
            after[b] = state
        for b in g.order:
            for i in f.insts[b]:
                args = f.args[i]
                for k in range(len(args)):
                    args[k] = f.find(args[k])
            for e in f.out(b):
                given = f.given[e]
                for k in range(len(given)):
                    given[k] = f.find(given[k])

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
                        f.same[r] = f.find(state[n])
                        self.gone += 1
                        continue
                    state[n] = r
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
