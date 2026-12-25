# SPDX-License-Identifier: MIT
"""The call graph of a program's functions and methods, its components and a worklist over it
(compiler/ocaml/src/semantic/callgraph.ml)."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass

from hir.hir import Func, Meth


@dataclass(eq=False)
class NFunc:
    func: Func


@dataclass(eq=False)
class NMeth:
    meth: Meth


@dataclass(eq=False)
class NVirtual:
    """A virtual call of a method: it, or an override."""

    meth: Meth


@dataclass(eq=False)
class NSet:
    """A callee that is not one function, numbered by the analysis."""

    number: int


Node = NFunc | NMeth | NVirtual | NSet


def func_key(f: Func) -> str:
    return f"f:{f.module}:{f.name}:{f.line}:{f.col}"


def meth_key(m: Meth) -> str:
    return f"m:{m.cls.module}:{m.cls.name}.{m.name}"


def func_id(f: Func) -> str:
    """The function's own, where several have one func_key: those a generic function's instances make at one place."""
    return f"f{f.index}"


def meth_id(m: Meth) -> str:
    return f"m{m.index}"


def key_of(n: Node) -> str:
    match n:
        case NFunc(f):
            return func_key(f)
        case NMeth(m):
            return meth_key(m)
        case NVirtual(m):
            return "v" + meth_key(m)
        case NSet(k):
            return f"s{k}"


class Graph:
    """The graph of the roots, with an edge from each node to the nodes of each of its callees; a
    callee that is not among the roots is a node too, after them, whose own are followed."""

    def __init__(self, roots: list[Node], callees: Callable[[int, Node], list[Node]]) -> None:
        self.nodes: list[Node] = []
        self.index: dict[str, list[int]] = {}
        self.succ: list[list[int]] = []
        self.roots = len(roots)
        for n in roots:
            self.add(n)
        i = 0
        while i < len(self.nodes):
            targets: list[int] = []
            for c in callees(i, self.nodes[i]):
                found = self.index.get(key_of(c))
                if found is None:
                    targets.append(self.add(c))
                else:
                    targets.extend(found)
            self.succ.append(sorted(set(targets)))
            i += 1

    def add(self, n: Node) -> int:
        i = len(self.nodes)
        self.nodes.append(n)
        self.index.setdefault(key_of(n), []).append(i)
        return i

    def find(self, n: Node) -> list[int]:
        return self.index.get(key_of(n), [])


def dispatch(roots: list[Node], reads: list[list[Node]]) -> Graph:
    """The graph of what the roots' bodies read; a virtual call is the method and its overrides'."""
    count = len(roots)

    def callees(i: int, n: Node) -> list[Node]:
        match n:
            case NVirtual(m):
                out: list[Node] = [NMeth(m)]
                for o in m.overrides:
                    out.append(NVirtual(o))
                return out
            case NFunc() | NMeth() if i < count:
                return reads[i]
            case _:
                return []

    return Graph(roots, callees)


class Readers:
    """The roots with an edge to a node, directly or through nodes that are no roots."""

    def __init__(self, g: Graph) -> None:
        self.roots = g.roots
        self.preds: list[list[int]] = [[] for _ in g.nodes]
        for i, targets in enumerate(g.succ):
            for j in targets:
                self.preds[j].append(i)

    def of(self, i: int) -> list[int]:
        seen: set[int] = set()
        out: list[int] = []
        todo = [i]
        while todo:
            for p in self.preds[todo.pop()]:
                if p not in seen:
                    seen.add(p)
                    if p < self.roots:
                        out.append(p)
                    else:
                        todo.append(p)
        return out


def components(succ: list[list[int]]) -> list[list[int]]:
    """The strongly connected components (Tarjan's algorithm, without recursion), callees first."""
    n = len(succ)
    index = [-1] * n
    low = [0] * n
    on_stack = [False] * n
    stack: list[int] = []
    out: list[list[int]] = []
    count = 0
    for root in range(n):
        if index[root] >= 0:
            continue
        frames = [(root, 0)]
        while frames:
            v, e = frames.pop()
            if e == 0:
                index[v] = count
                low[v] = count
                count += 1
                stack.append(v)
                on_stack[v] = True
            if e < len(succ[v]):
                frames.append((v, e + 1))
                w = succ[v][e]
                if index[w] < 0:
                    frames.append((w, 0))
                elif on_stack[w]:
                    low[v] = min(low[v], index[w])
                continue
            if frames:
                u = frames[-1][0]
                low[u] = min(low[u], low[v])
            if low[v] == index[v]:
                part: list[int] = []
                w = -1
                while w != v:
                    w = stack.pop()
                    on_stack[w] = False
                    part.append(w)
                part.reverse()
                out.append(part)
    return out


def on_cycle(succ: list[list[int]]) -> list[bool]:
    """Whether each node is in a component of several nodes, or has an edge to itself."""
    cycle = [False] * len(succ)
    for part in components(succ):
        if len(part) > 1 or part[0] in succ[part[0]]:
            for v in part:
                cycle[v] = True
    return cycle


def nothing() -> None:
    """For a Worklist whose rounds begin with nothing."""


class Worklist:
    """A fixed point in rounds, each in increasing order, evaluating the nodes marked dirty: one
    after the node being evaluated in this round, one at or before it in the next."""

    def __init__(self, n: int) -> None:
        self.cur = [False] * n
        self.next = [True] * n
        self.at = -1
        self.more = n > 0

    def dirty(self, i: int) -> None:
        if i > self.at:
            self.cur[i] = True
        else:
            self.next[i] = True
            self.more = True

    def again(self) -> None:
        self.more = True

    def run(self, start: Callable[[], None], evaluate: Callable[[int], None]) -> None:
        n = len(self.cur)
        while self.more:
            for i in range(n):
                self.cur[i] = self.cur[i] or self.next[i]
                self.next[i] = False
            self.more = False
            self.at = -1
            start()
            for i in range(n):
                if self.cur[i]:
                    self.cur[i] = False
                    self.at = i
                    evaluate(i)
