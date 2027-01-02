# SPDX-License-Identifier: MIT
"""Functions that call nothing test no stack (SPEC.md 4.3): called deep in a recursion, up to the
limit and to the end of the native stack, they work, and the recursion ends in RecursionError."""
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


@dataclass(frozen=True)
class Row:
    a: float
    b: float
    c: float
    d: float
    e: float
    f: float
    g: float
    h: float


@dataclass(frozen=True)
class Block:
    a: Row
    b: Row
    c: Row
    d: Row
    e: Row
    f: Row
    g: Row
    h: Row


@dataclass(frozen=True)
class Large:
    """4 KiB held by value."""
    a: Block
    b: Block
    c: Block
    d: Block
    e: Block
    f: Block
    g: Block
    h: Block


def turned(x: Large) -> Large:
    """It calls nothing, but a frame that holds this many copies tests the stack itself."""
    y = Large(x.b, x.a, x.d, x.c, x.f, x.e, x.h, x.g)
    return Large(y.h, y.g, y.f, y.e, y.d, y.c, y.b, y.a)


def fall(n: int, p: Point, x: Large) -> float:
    """Down to the limit, or to the end of the native stack, with such calls at each depth."""
    if n < 0:
        return 0.0
    n = leaf(n) // 2 + 1
    s = pair(n).total() + p.total()
    t = turned(x).a.a.a
    return fall(n, p, x) + s + t


def wide(k: int) -> int:
    """It calls nothing, but a build without optimisation keeps some hundred bytes for each operator, most of what
    is free where a RecursionError is caught at the end of the native stack: it tests the stack itself too."""
    total: int = (k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k
            + k ** k // k + k ** k // k + k ** k // k + k ** k // k)
    return total


def ended(n: int) -> int:
    try:
        return ended(n + 1)
    except RecursionError:
        return wide(3)


def bottom() -> str:
    r = Row(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0)
    b = Block(r, r, r, r, r, r, r, r)
    try:
        return str(fall(0, Point(1, 2), Large(b, b, b, b, b, b, b, b)))
    except RecursionError as e:
        return type(e).__name__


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
    """The depth the recursion reaches with a call of this kind at each."""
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
        return depth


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
    # (the depth itself is Snakehead's own, and not one number for each of them: none is stopped early)
    print([deepest(k, p, 0) > 150 for k in range(7)], base > 150)
    print(many_leaves(5000), at_the_limit(0, p))
    # as much room as before after leaves that raised
    try:
        p.put([], 2)
    except IndexError as e:
        print("IndexError", e)
    print(deepest(0, p, 0) == base, p == Point(3, 9), p != Point(1, 1))
    print(str(Text()), repr(Shown()), str(Shown()))
    sys.setrecursionlimit(100)
    print(50 < deepest(0, p, 0) < base)
    sys.setrecursionlimit(1000)
    print(deepest(0, p, 0) == base, bottom())
    sys.setrecursionlimit(100_000)
    print(bottom(), ended(0))


if __name__ == "__main__":
    main()
