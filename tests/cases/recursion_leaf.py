# SPDX-License-Identifier: MIT
"""The recursion limit in a function that calls nothing: it raises at the depth that any other
function does, and counts nothing for what follows it."""
import sys
from collections.abc import Callable
from dataclasses import dataclass, field


def leaf(n: int) -> int:
    return n * 2 + 1


def inner(n: int) -> int:
    return n


def caller(n: int) -> int:
    return inner(n) + 1


@dataclass
class Point:
    x: int
    y: int

    def total(self) -> int:
        return self.x + self.y

    def put(self, xs: list[int], i: int) -> None:
        xs[i] = self.x
        self.y += 1

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Point) and self.x == other.x


def fresh() -> list[int]:
    return [inner(1)]


@dataclass
class Made:
    n: int
    xs: list[int] = field(default_factory=fresh)


def pair(n: int) -> Point:
    return Point(n, n)


def made(n: int) -> Made:
    return Made(n)


class Text:
    def __str__(self) -> str:
        return "text"


class Shown(Text):
    def __repr__(self) -> str:
        return "shown " + str(inner(3))


def deepest(kind: int, p: Point, depth: int) -> int:
    """The depth at which a call of this kind raises, counted by the recursion."""
    try:
        if kind == 0:
            leaf(depth)
        elif kind == 1:
            caller(depth)
        elif kind == 2:
            p.total()
        elif kind == 3:
            p.put([0], 0)
        elif kind == 4:
            pair(depth)
        elif kind == 5:
            made(depth)
        else:
            f: Callable[[int], int] = lambda v: v
            f(depth)
    except RecursionError:
        return depth
    try:
        return deepest(kind, p, depth + 1)
    except RecursionError:
        return -1


def many_leaves(n: int) -> int:
    total = 0
    for i in range(n):
        total += leaf(i)
    return total


def at_the_limit(depth: int, p: Point) -> str:
    """Out of room by one: the error's own text, and an index error of a leaf before it."""
    try:
        return at_the_limit(depth + 1, p)
    except RecursionError as e:
        return str(e).split(" in ")[0]


def main() -> None:
    p = Point(3, 4)
    base = deepest(0, p, 0)
    # one that calls another function raises one activation sooner
    print([deepest(k, p, 0) - base for k in (0, 1, 2, 3, 6)])
    # (a generated constructor counts nothing here and one in CPython)
    print(deepest(4, p, 0) >= base - 1, deepest(5, p, 0) < base, pair(2), made(3))
    print(many_leaves(5000), at_the_limit(0, p))
    # the count is what it was after leaves that raised
    try:
        p.put([], 2)
    except IndexError as e:
        print("IndexError", e)
    print(deepest(0, p, 0) == base, p == Point(3, 9), p != Point(1, 1))
    print(str(Text()), repr(Shown()), str(Shown()))
    sys.setrecursionlimit(200)
    print(deepest(0, p, 0) - deepest(1, p, 0), base - deepest(0, p, 0))
    sys.setrecursionlimit(1000)
    print(deepest(0, p, 0) == base)


if __name__ == "__main__":
    main()
