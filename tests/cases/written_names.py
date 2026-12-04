"""Names a program shares with the C++ the compiler writes by hand.

A TypedDict's repr and ==, a dataclass's __eq__ and order, a NamedTuple's order and a
generator's next() have parameters and locals of their own; the program's fields and locals
here are named as they once were.
"""

from collections.abc import Iterator
from dataclasses import dataclass
from typing import NamedTuple, TypedDict


class Words(TypedDict):
    text: str
    sep: str
    i: int
    keys: int


@dataclass(order=True)
class Pair:
    this_: int
    other: int


@dataclass
class Base:
    other_: int


@dataclass
class Derived(Base):
    other: int


class Point(NamedTuple):
    x: int
    other: int


def counter(n: int) -> Iterator[int]:
    resume = 0
    while resume < n:
        yield resume * 10
        resume += 1


def main() -> None:
    w: Words = {"text": "t", "sep": "s", "i": 3, "keys": 4}
    print(w)
    v: Words = {"keys": 4, "i": 3, "sep": "s", "text": "t"}
    print(v, w == v)
    print(Pair(1, 2) == Pair(1, 3), Pair(1, 2) == Pair(1, 2), Pair(1, 2) < Pair(1, 3))
    a: Base = Derived(1, 2)
    b: Base = Derived(1, 3)
    print(a == b, a == Derived(1, 2))
    print(Point(1, 2) < Point(1, 3), Point(1, 3) <= Point(1, 2))
    print(list(counter(3)))


if __name__ == "__main__":
    main()
