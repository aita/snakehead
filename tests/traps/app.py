# SPDX-License-Identifier: MIT
"""What the tests in tests/ are of (tests/test_command_test.py): the things in which typed code differs from CPython's, so that a
test could pass here and fail there, or the other way round"""
from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from enum import Enum
from typing import NamedTuple


class Color(Enum):
    RED = 1
    BLUE = 2


class Base:
    kind = "base"
    names = ["a", "b"]
    size = 1.5
    pair = (1, "x")
    seen = 0

    def __init__(self, n: int) -> None:
        self.n = n
        Base.seen += 1

    def show(self) -> str:
        return self.kind + str(self.n)

    @property
    def twice(self) -> int:
        return self.n * 2

    @staticmethod
    def three() -> int:
        return 3

    @classmethod
    def make(cls) -> "Base":
        return Base(9)


class Sub(Base):
    kind = "sub"


class Shape(ABC):
    @abstractmethod
    def area(self) -> int: ...

    @classmethod
    def named(cls, end: str = "!") -> str:
        return cls.__name__ + end


class Square(Shape):
    def area(self) -> int:
        return 1


@dataclass
class Item:
    name: str
    tags: list[str] = field(default_factory=list)
    n: int = 4
    f: float = 1  # snakehead: ignore[cpython-diff]
    pos: dict[str, int] = field(default_factory=lambda: {"a": 1})


@dataclass
class Tagged:
    name: str
    tags: list[str] = field(default_factory=list)
    n: int = 4


@dataclass(frozen=True)
class Conf:
    a: int = 1
    b: str = "b"


@dataclass(frozen=True)
class Point:
    x: int
    y: int


class Pt(NamedTuple):
    x: int
    y: int = 2


class Bag:
    def __init__(self, xs: list[float], names: list[list[str]]) -> None:
        self.xs = xs
        self.names = names

    def grow(self) -> None:
        self.xs.append(1.0)
        self.names[0].append("z")

    def undo(self) -> None:
        self.xs.pop()
        self.names[0].pop()


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.names: list[str] = []
        self.kids: list[int] = [1]

    def name(self, s: str) -> None:
        self.names.append(s)


class Holder:
    def __init__(self) -> None:
        self.point = Point(1, 2)


def keep(xs: list[int]) -> list[int]:
    return xs


def same_point(p: Point) -> Point:
    return p


def double(x: float) -> float:
    return x * 2


total = 0


def bump() -> int:
    global total
    total += 1
    return total


def same_pair(p: tuple[int, str]) -> tuple[int, str]:
    return p


def same_opt(xs: list[int] | None) -> list[int] | None:
    return xs


def add_one(xs: list[int]) -> None:
    xs.append(1)


def mean(xs: list[float]) -> float:
    return sum(xs, 0.0) / len(xs)


def same_base(b: Base) -> Base:
    return b


def main() -> None:
    b = Base(1)
    print(Square().area(), Square.named(), b.show(), b.twice, Base.three(), Base.make().n, Sub(2).show(), Item("a"), Tagged("b"), Conf(), Pt(1), Color.RED, Base.seen)
    g = Bag([1.0], [["a"]])
    g.grow()
    g.undo()
    print(bump(), same_pair((1, "a")), same_opt([1]), mean([1.0]), same_base(b).n, b.names, b.size, b.pair)
    ys = [1]
    add_one(ys)
    n = Node(1)
    n.name("a")
    print(n.names, n.kids, Holder().point, keep([1]), same_point(Point(1, 2)), double(1.0))


if __name__ == "__main__":
    main()
