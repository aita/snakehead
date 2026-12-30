# SPDX-License-Identifier: MIT
"""A function's flow graph: orders, dominators, loops. Blocks are indexes into `fn.blocks`."""

from __future__ import annotations

from snkbe.ir import Function


class Graph:
    """The graph of the blocks reached from the entry; `order` is a reverse postorder."""

    def __init__(self, targets: list[list[int]]) -> None:
        n = len(targets)
        self.targets = targets  # of each branch, one written twice too
        self.succs: list[list[int]] = []
        for some in targets:
            if len(some) == 2 and some[0] == some[1]:
                self.succs.append([some[0]])
            elif len(some) > 2:
                out: list[int] = []
                for t in some:
                    if t not in out:
                        out.append(t)
                self.succs.append(out)
            else:
                self.succs.append(some)
        self.order = reach(self.succs, 0, [False] * n)
        self.order.reverse()
        self.rank = [-1] * n  # a block's place in the order; -1: not reached
        self.preds: list[list[int]] = [[] for _ in range(n)]
        self.idom = [-1] * n  # the immediate dominator; the entry's is itself
        # by block: its place in a walk of the dominators' tree from above, and that behind all it dominates
        self.above = [0] * n
        self.below = [0] * n
        for i in range(len(self.order)):
            self.rank[self.order[i]] = i
        for i in self.order:
            for j in self.succs[i]:
                self.preds[j].append(i)
        self.find_dominators()
        for i in reversed(self.order):
            self.below[i] += 1
            if i:
                self.below[self.idom[i]] += self.below[i]
        free = [1] * n  # the next place in the walk below a block
        for i in self.order:
            if i:
                up = self.idom[i]
                self.above[i] = free[up]
                free[up] += self.below[i]
                free[i] = self.above[i] + 1
        for i in self.order:
            self.below[i] += self.above[i]

    def find_dominators(self) -> None:
        """Cooper, Harvey and Kennedy's."""
        idom = self.idom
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

    def dominates(self, a: int, b: int) -> bool:
        return self.above[a] <= self.above[b] < self.below[a]

    def back_edge(self, source: int, to: int) -> bool:
        """Whether the edge goes against the order."""
        return self.rank[to] <= self.rank[source]

    def reached_often(self) -> list[bool]:
        """The blocks that several forward edges go to."""
        count = [0] * len(self.succs)
        for i in self.order:
            for j in self.targets[i]:
                count[j] += 0 if self.back_edge(i, j) else 1
        return [n > 1 for n in count]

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


class Cfg(Graph):
    """A function's."""

    def __init__(self, fn: Function) -> None:
        self.index: dict[str, int] = {}
        for i in range(len(fn.blocks)):
            self.index[fn.blocks[i].name] = i
        super().__init__([[self.index[t.block] for t in b.insts[-1].targets] for b in fn.blocks])
        self.children: list[list[int]] = [[] for _ in fn.blocks]  # in the dominator tree, by rank
        for i in self.order[1:]:
            self.children[self.idom[i]].append(i)


def drop_unreached(fn: Function) -> None:
    """Takes out the blocks no path leads to: the verifier refuses them, and the text has no place for them."""
    cfg = Cfg(fn)
    if len(cfg.order) < len(fn.blocks):
        fn.blocks = [fn.blocks[i] for i in range(len(fn.blocks)) if cfg.rank[i] >= 0]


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
