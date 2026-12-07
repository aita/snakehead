"""Garbage on every step, some of it kept, and references moved between kept objects: the
collector frees the rest and keeps everything still reachable. The driver (churn_run.cpp; run.py
under CPython) takes a collector step after each step, in the collector's test mode. Each step
also drops a generator suspended inside a try/finally (SPEC.md 5.2 A8): the collector keeps it,
with the host Resource it holds, until it is closed after the collection that found it; one step
in ten keeps its generator open instead."""
from dataclasses import dataclass
from typing import Callable, Iterator

from pool import Resource


@dataclass
class Node:
    value: int
    next: "Node | None"


class Shape:
    def area(self) -> int:
        return 1


class Square(Shape):
    def __init__(self, side: int) -> None:
        self.side = side

    def area(self) -> int:
        return self.side * self.side


@dataclass
class Wide:
    f0: int
    f1: int
    f2: int
    f3: int
    f4: int
    f5: int
    f6: int
    f7: int
    f8: int
    f9: int
    f10: int
    f11: int
    f12: int
    f13: int
    f14: int
    f15: int
    f16: int
    f17: int
    f18: int
    f19: int
    f20: int
    f21: int
    f22: int
    f23: int
    f24: int
    f25: int
    f26: int
    f27: int
    f28: int
    f29: int
    f30: int
    f31: int
    f32: int
    f33: int
    f34: int
    f35: int


class Tracked(Resource):
    """A script class deriving from a host class with a finalizer: it inherits it."""

    def __init__(self, n: int) -> None:
        super().__init__()
        self.n = n


class HalfBuilt(Tracked):
    """A constructor that faults part-way for k > 0 (an index past the end): the object has its
    type and a zeroed rest before the constructor runs (SPEC.md 5.2 A1), so the collector traces
    it and runs its inherited finalizer though `picked` and `after` were never set."""

    def __init__(self, k: int) -> None:
        super().__init__(k)
        self.first = Node(k, None)
        self.items: list[Node] = [self.first, Node(k + 1, self.first)]
        self.picked = self.items[k * 2]
        self.after: Node | None = Node(k + 2, self.picked)


class State:
    def __init__(self) -> None:
        self.kept: list[Node] = []
        self.names: dict[str, int] = {}
        self.total = 0
        self.fns: list[Callable[[int], int]] = []
        self.shapes: list[Shape] = []
        self.wides: list[Wide] = []
        self.resources: list[Resource] = []
        self.halves: list[HalfBuilt] = []
        self.open: list[Iterator[int]] = []
        self.closed = 0
        self.closed_sum = 0


def evens(n: int) -> Iterator[int]:
    for i in range(n):
        if i % 2 == 0:
            yield i


def guarded(s: State, i: int) -> Iterator[int]:
    held = [Resource()]   # the host Resource lives while the generator does
    try:
        yield i
        yield i + 1
    finally:
        s.closed += 1
        s.closed_sum += i * len(held)


def adder(k: int) -> Callable[[int], int]:
    return lambda x: x + k


def new_state() -> State:
    return State()


def step(s: State, i: int) -> None:
    head: Node | None = None
    for j in range(50):
        head = Node(j + i, head)
    words: list[str] = []
    for j in range(20):
        words.append(str(j) + "-" + str(i))
    counts: dict[str, int] = {}
    for w in words:
        counts[w] = len(w)
    for e in evens(10):
        s.total += e
    shapes: list[Shape] = [Shape(), Square(i % 7)]
    wide = Wide(i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i, i)
    if i % 7 == 3 and len(s.kept) > 1:
        # references move between long-lived objects while a mark may be under way
        a = s.kept[0]
        s.kept[0] = s.kept[len(s.kept) - 1]
        s.kept[len(s.kept) - 1] = a
        a.next = Node(i, a.next)
    g = guarded(s, i)   # dropped suspended when the step returns, but one step in ten
    s.total += next(g)
    if i % 10 == 5:
        s.open.append(g)
    held: list[Resource] = [Resource(), Tracked(i)]   # two per step; one step in ten keeps them
    if i % 10 == 0:
        s.resources.append(held[0])
        s.resources.append(held[1])
    if i % 10 == 0 and head is not None:
        s.shapes.append(shapes[1])
        s.wides.append(wide)
        s.kept.append(head)
        s.names["k" + str(i)] = len(counts)
        s.fns.append(adder(i))


def half_built(s: State, k: int) -> None:
    """Faults for k > 0, inside HalfBuilt's constructor, leaving a half-built object behind."""
    s.halves.append(HalfBuilt(k))


def halves(s: State) -> int:
    total = 0
    for h in s.halves:
        total += h.picked.value
    return total * 1000 + len(s.halves)


def report(s: State) -> str:
    chain = 0
    for n in s.kept:
        cur: Node | None = n
        while cur is not None:
            chain += cur.value
            cur = cur.next
    names = 0
    for v in s.names.values():
        names += v
    f = 0
    for fn in s.fns:
        f += fn(1)
    areas = 0
    for sh in s.shapes:
        areas += sh.area()
    wides = 0
    for w in s.wides:
        wides += w.f0 + w.f35
    return f"{len(s.kept)} {chain} {names} {s.total} {f} {areas} {wides} {len(s.resources)} {len(s.open)} {s.closed} {s.closed_sum}"
