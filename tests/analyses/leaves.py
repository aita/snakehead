# SPDX-License-Identifier: MIT
# What tests/analyses_test.py needs of the programs' HIR that no other test program has: objects made in loops
# whose arguments name the old one, base classes' __init__ that keep self, fields left to a class default.
from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from typing import Literal

from snakehead.types import i8


class Point:
    def __init__(self, x: int, next_x: int = 0) -> None:
        self.x = x
        self.next_x = next_x


# methods that begin no activation, whichever a call comes to, and objects compared by what they are
class Shape:
    def side(self) -> int:
        raise NotImplementedError("a shape")

    def same(self, other: Shape | None) -> bool:
        return self == other


class Square(Shape):
    def __init__(self, n: int) -> None:
        self.n = n

    def side(self) -> int:
        return self.n


class Counted(Square):
    def side(self) -> int:
        return total([self.n])


class Named:
    def __init__(self, name: str) -> None:
        self.name = name

    def __ne__(self, other: object) -> bool:
        return True


def side_of(s: Shape) -> int:
    return s.side()


def differ(a: Named, b: Named) -> bool:
    return a != b


def total(xs: list[int]) -> int:
    return sum(xs)


def replaced(n: int) -> int:
    p = Point(1)
    q = Point(2)
    r = Point(3)
    s = Point(4)
    for i in range(n):
        p = Point(p.x + 1)
        q = Point(total([q.x + k for k in range(i)]))
        r = Point(total([k for k in range(r.x) if k > i]))
        t = s
        s = Point(i)
        if t.x > 3:
            q = Point(t.x)
    return p.x + q.x + r.x + s.x


def guarded(xs: list[int], n: int) -> int:
    p = Point(0)
    for i in range(n):
        try:
            p = Point(xs[i])
        except IndexError:
            break
    return p.x


def shared(n: int) -> list[int]:
    p = Point(0)
    out: list[int] = []
    for i in range(n):
        q = Point(i)
        f: Callable[[int], int] = lambda k: k + q.x
        p = Point(f(p.x))
        out.append(p.x)
    return out


kept: list[Noted] = []


@dataclass
class Noted:
    name: str

    def __post_init__(self) -> None:
        kept.append(self)


class Loud(Noted):
    def __init__(self, name: str) -> None:
        super().__init__(name)
        self.loud = name.upper()


@dataclass
class Base:
    a: int
    later: int = field(init=False, default=7)

    def __post_init__(self) -> None:
        self.hook()

    def hook(self) -> None:
        print("hook", self.a)


class Seen:
    def __init__(self, n: int) -> None:
        self.n = n
        self.note()

    def note(self) -> None:
        print("note", self.n)


class Child(Seen):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.m = n + 1

    def note(self) -> None:
        print("child", self.n, hasattr(self, "m"))


class Late(Base):
    def __init__(self, a: int, b: int) -> None:
        super().__init__(a)
        self.b = b

    def hook(self) -> None:
        print("late hook", self.a, hasattr(self, "b"))


low = 0
high = 0


def bounds(xs: list[int]) -> int:
    global low, high
    low, high = min(xs), max(xs)
    return high - low


def held(p: Point, ps: list[Point]) -> bool:
    return p in ps or p is ps[0] or p not in ps


def down(stop: int, step_from: int) -> int:
    seen = 0
    for i in range(10, stop, -1):
        seen += i % 3
    for j in range(step_from, 0, -2):
        seen += j
    for k in reversed(range(stop, 5)):
        seen += k
    word = 1
    word += 2
    word //= 2
    return seen + word


Mark = Literal["a", "b"]


def displays(n: int) -> int:
    marks: list[Mark] = ["a", "b", "a", "b", "a", "b", "a", "b", "a"]
    longer: list[tuple[int, ...]] = [(1, 2), (3,), (4,), (5, 6), (7,), (8,), (9,), (10,), (11,)]
    rows = [(1, "x", 2.5), (2, "y", -1.0), (3, "z", 1e3), (4, "", 2), (5, "\0", 0.0), (6, "a", 1.0), (7, "b", 1.5), (8, "c", 2.0)]
    small = i8(n)
    return len(marks) + len(longer) + len(rows) + int(small)


def chain(n: int) -> int:
    return (n if n > 3 else (n + total([n, 1]))) + (total([n]) if total([2]) > n else 0)


def pairs(xs: list[int]) -> Iterator[int]:
    for x in xs:
        try:
            yield x
        finally:
            print("closed", x)


def both(xs: list[int]) -> Iterator[int]:
    yield from pairs(xs)
    if len(xs) > 2:
        yield from twice(xs[1:])


def twice(xs: list[int]) -> Iterator[int]:
    for x in both(xs):
        yield 2 * x


def main() -> None:
    print(down(-3, 9), displays(5), chain(2), list(twice([1, 2, 3])))
    print(replaced(4), guarded([1, 2, 3], 5), shared(4))
    loud = Loud("ann")
    print(loud.loud, kept[0].name)
    child = Child(3)
    print(child.m, getattr(child, "n"))
    late = Late(1, 2)
    print(late.later, late.b)
    for name, value in vars(late).items():
        print(name, isinstance(value, int))
    late.later = 8
    for name, value in vars(late).items():
        print(name, isinstance(value, int))
    print(low + bounds([3, 9, 4]) + high)
    p = Point(1)
    print(held(p, [p]))


main()
