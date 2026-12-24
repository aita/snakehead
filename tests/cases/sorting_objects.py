# SPDX-License-Identifier: MIT
"""sorted(), list.sort(), min() and max() of objects ordered by a method of their class (__lt__) or by
@dataclass(order=True), without key=: CPython's comparisons in CPython's order."""

from dataclasses import dataclass

calls = 0


class V:
    def __init__(self, n: int, tag: str = "") -> None:
        self.n = n
        self.tag = tag

    def __repr__(self) -> str:
        return f"V({self.n}{self.tag})"

    def __lt__(self, other: "V") -> bool:
        global calls
        calls += 1
        return self.n < other.n


class Loud:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"L{self.n}"

    def __lt__(self, other: "Loud") -> bool:
        print("lt", self, other)
        return self.n < other.n


class Picky:
    def __init__(self, n: int) -> None:
        self.n = n

    def __gt__(self, other: "Picky") -> bool:
        if self.n == 13 or other.n == 13:
            raise ValueError("unlucky")
        return self.n > other.n


@dataclass(order=True)
class Card:
    rank: int
    suit: str


@dataclass(frozen=True, order=True)
class Point:
    x: int
    y: float


def fresh(n: int) -> list[V]:
    return [V((i * 7919) % 101) for i in range(n)]


xs = [V(3, "a"), V(1, "a"), V(3, "b"), V(2), V(1, "b")]
print(sorted(xs), sorted(xs, reverse=True), xs)
xs.sort()
print(xs, min(xs), max(xs))
xs.sort(reverse=True)
print(xs)
print(min(V(2), V(1), V(3)), max(V(2, "x"), V(2, "y")))
for n in (0, 1, 2, 10, 63, 64, 65, 200, 1000):
    calls = 0
    ys = sorted(fresh(n))
    print(n, calls, [y.n for y in ys] == sorted([y.n for y in fresh(n)]))
loud = [Loud(2), Loud(1), Loud(3)]
print(sorted(loud), min(loud), max(loud))
print(V(1) > V(0), V(1) < V(0))
ps = [Picky(3), Picky(1), Picky(2)]
print([p.n for p in sorted(ps)], max(ps).n, min(ps).n)
try:
    print(len(sorted(ps + [Picky(13)])))
except ValueError as e:
    print("ValueError", e)
try:
    print(max([Picky(13), Picky(1)]).n)
except ValueError as e:
    print("ValueError", e)
try:
    print(min(fresh(0)))
except ValueError as e:
    print(e)
print(max(fresh(0), default=V(-1)), min(fresh(5), default=V(-1)))
cards = [Card(2, "b"), Card(2, "a"), Card(1, "z")]
print(sorted(cards), max(cards), min(cards, default=Card(0, "")))
print(
    sorted([Point(1, 2.0), Point(1, 1.5), Point(0, 9.0)]),
    max(Point(1, 2.0), Point(3, 0.0)),
)
