# SPDX-License-Identifier: MIT
"""A function's flow graph: orders, dominators, loops. Blocks are indexes into `fn.blocks`."""

from __future__ import annotations

from snkbe.ir import Function


class Cfg:
    """The graph of the blocks reached from the entry; `order` is a reverse postorder."""

    def __init__(self, fn: Function) -> None:
        self.index: dict[str, int] = {}
        for i in range(len(fn.blocks)):
            self.index[fn.blocks[i].name] = i
        self.succs: list[list[int]] = []
        for b in fn.blocks:
            out: list[int] = []
            for t in b.insts[-1].targets:
                if self.index[t.block] not in out:
                    out.append(self.index[t.block])
            self.succs.append(out)
        self.order = reach(self.succs, 0, [False] * len(self.succs))
        self.order.reverse()
        # a block's place in the order; -1: not reached
        self.rank = [-1] * len(fn.blocks)
        for i in range(len(self.order)):
            self.rank[self.order[i]] = i
        self.preds: list[list[int]] = [[] for _ in fn.blocks]
        for i in self.order:
            for j in self.succs[i]:
                self.preds[j].append(i)
        self.idom = self.dominators()
        self.depth = [0] * len(fn.blocks)
        self.children: list[list[int]] = [[] for _ in fn.blocks]  # in the dominator tree, by rank
        for i in self.order[1:]:
            self.depth[i] = self.depth[self.idom[i]] + 1
            self.children[self.idom[i]].append(i)

    def dominators(self) -> list[int]:
        """Each block's immediate dominator (Cooper, Harvey and Kennedy); the entry's is itself."""
        idom = [-1] * len(self.succs)
        idom[0] = 0
        changed = True
        while changed:
            changed = False
            for b in self.order[1:]:
                new = -1
                for p in self.preds[b]:
                    if idom[p] < 0:
                        continue
                    if new < 0:
                        new = p
                        continue
                    q = p
                    while q != new:
                        while self.rank[q] > self.rank[new]:
                            q = idom[q]
                        while self.rank[new] > self.rank[q]:
                            new = idom[new]
                if idom[b] != new:
                    idom[b] = new
                    changed = True
        return idom

    def dominates(self, a: int, b: int) -> bool:
        while self.depth[b] > self.depth[a]:
            b = self.idom[b]
        return a == b

    def back_edge(self, source: int, to: int) -> bool:
        """Whether the edge goes against the order."""
        return self.rank[to] <= self.rank[source]

    def loop_header(self, b: int) -> bool:
        return any(self.back_edge(p, b) for p in self.preds[b])

    def irreducible_edge(self) -> bool:
        """Whether some loop is entered at two places: a backward edge whose target does not
        dominate its source."""
        for b in self.order:
            for s in self.succs[b]:
                if self.back_edge(b, s) and not self.dominates(s, b):
                    return True
        return False


def components(succs: list[list[int]], inside: list[int]) -> list[list[int]]:
    """The strongly connected components of the graph's part `inside` (Kosaraju), each sorted."""
    member = [False] * len(succs)
    for b in inside:
        member[b] = True
    preds: list[list[int]] = [[] for _ in succs]
    part: list[list[int]] = [[] for _ in succs]
    for b in inside:
        for s in succs[b]:
            if member[s]:
                part[b].append(s)
                preds[s].append(b)
    finished: list[int] = []
    seen = [False] * len(succs)
    for b in inside:
        if not seen[b]:
            for x in reach(part, b, seen):
                finished.append(x)
    out: list[list[int]] = []
    taken = [False] * len(succs)
    for b in reversed(finished):
        if not taken[b]:
            out.append(sorted(reach(preds, b, taken)))
    return out


def reach(succs: list[list[int]], start: int, seen: list[bool]) -> list[int]:
    """Postorder of what start reaches and `seen` does not hold yet. The stack is its own: a generated
    function's graph is deeper than Python's."""
    out: list[int] = []
    seen[start] = True
    stack: list[tuple[int, int]] = [(start, 0)]
    while stack:
        b, k = stack.pop()
        if k == len(succs[b]):
            out.append(b)
            continue
        stack.append((b, k + 1))
        s = succs[b][k]
        if not seen[s]:
            seen[s] = True
            stack.append((s, 0))
    return out
