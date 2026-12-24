# SPDX-License-Identifier: MIT
# snakehead.types.Ordered admits classes of the program with the four order methods, a dataclass(order=True)
# and a NamedTuple, beside the built-in types: a function, a class, a generic given on, bisect and operator.
import bisect
import operator
from collections.abc import Callable
from dataclasses import dataclass
from typing import NamedTuple

from snakehead.types import Ordered


class Version:
    def __init__(self, n: int, name: str = "") -> None:
        self.n = n
        self.name = name

    def __lt__(self, other: "Version") -> bool:
        return self.n < other.n

    def __le__(self, other: "Version") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "Version") -> bool:
        return self.n > other.n

    def __ge__(self, other: "Version") -> bool:
        return self.n >= other.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Version) and self.n == other.n


class Beta(Version):
    def __lt__(self, other: Version) -> bool:
        print("Beta.lt", end=" ")
        return self.n <= other.n

    def __gt__(self, other: Version) -> bool:
        print("Beta.gt", end=" ")
        return self.n >= other.n


class Strict:
    def __init__(self, n: int) -> None:
        self.n = n

    def check(self, other: "Strict") -> None:
        if self.n < 0 or other.n < 0:
            raise ValueError(f"negative {min(self.n, other.n)}")

    def __lt__(self, other: "Strict") -> bool:
        self.check(other)
        return self.n < other.n

    def __le__(self, other: "Strict") -> bool:
        self.check(other)
        return self.n <= other.n

    def __gt__(self, other: "Strict") -> bool:
        self.check(other)
        return self.n > other.n

    def __ge__(self, other: "Strict") -> bool:
        self.check(other)
        return self.n >= other.n


@dataclass(order=True)
class Card:
    rank: int
    suit: str


class Point(NamedTuple):
    x: int
    y: int


def largest[T: Ordered](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if best < x:
            best = x
    return best


def smallest[T: Ordered](xs: list[T]) -> T:
    return largest_by(xs, lambda a, b: a > b)


def largest_by[T: Ordered](xs: list[T], before: Callable[[T, T], bool]) -> T:
    best = xs[0]
    for x in xs[1:]:
        if before(best, x):
            best = x
    return best


def clamp[T: Ordered](x: T, lo: T, hi: T) -> T:
    if x <= lo:
        return lo
    return hi if x >= hi else x


def same[T: Ordered](a: T, b: T) -> tuple[bool, bool]:
    return a == b, a != b


class Sorted[T: Ordered]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def add(self, x: T) -> None:
        i = len(self.items)
        while i > 0 and x < self.items[i - 1]:
            i -= 1
        self.items.insert(i, x)

    def top(self) -> T:
        return largest(self.items)


class Range[T: Ordered]:
    def __init__(self, lo: T, hi: T) -> None:
        self.lo = lo
        self.hi = hi

    def has(self, x: T) -> bool:
        return self.lo <= x < self.hi


def main() -> None:
    print(largest([1, 3, 2]), largest(["a", "c", "b"]), largest([1.5, 0.5]))
    print(largest([Version(1), Version(5), Version(3)]).n, smallest([Version(4), Version(2)]).n)
    print(largest([Card(2, "h"), Card(2, "s")]), largest([Point(1, 2), Point(1, 9)]))
    print(clamp(Version(7), Version(1), Version(5)).n, clamp(3, 1, 5), clamp(Card(1, "a"), Card(2, "a"), Card(3, "a")))
    print(same(Version(1), Version(1)), same(Version(1), Version(2)), same(Card(1, "a"), Card(1, "a")), same(Point(1, 2), Point(1, 2)))
    mixed: list[Version] = [Version(2, "v"), Beta(2, "b"), Version(1, "w")]
    print(largest(mixed).name, smallest(mixed).name)
    s: Sorted[Version] = Sorted()
    for n in [3, 1, 2]:
        s.add(Version(n))
    print([v.n for v in s.items], s.top().n)
    print(operator.lt(Version(1), Version(2)), operator.ge(Version(1), Version(2)))
    print(Range(1, 5).has(5), Range(Version(1), Version(5)).has(Version(3)), Range(Card(1, "a"), Card(1, "c")).has(Card(1, "b")))
    vs = [Version(1), Version(3), Version(5)]
    print(bisect.bisect_left(vs, Version(3)), bisect.bisect(vs, Version(3)))
    for xs in [[Strict(1), Strict(2)], [Strict(1), Strict(-2)]]:
        try:
            print(largest(xs).n)
        except ValueError as e:
            print("raised", e)


main()
