# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A `T | None` given where a hint says T, a type parameter that stands for a type with None, for one without, and for Any.
from typing import Any, Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


class Vec[T]:
    def __init__(self, n: int) -> None:
        self.s: list[T | None] = [None] * n

    def put(self, i: int, x: T) -> None:
        self.s[i] = x

    def each(self, f: Callable[[T], None]) -> None:
        for i in range(len(self.s)):
            f(self.s[i])

    def first(self) -> T:
        x = self.s[0]
        return x


def show(x: int | None) -> None:
    print("got", x)


def showp(x: P | None) -> None:
    print("gotp", x.n if x is not None else None)


a: Vec[int | None] = Vec(3)
a.put(1, 5)
a.each(show)
print(a.first())
b: Vec[P | None] = Vec(2)
b.put(1, P(4))
b.each(showp)
print(b.first() is None)


def anything(x: Any) -> None:
    print(x)


c: Vec[Any] = Vec(2)
c.put(1, 5)
c.each(anything)
d: Vec[int] = Vec(2)
d.put(1, 5)


def more(x: int) -> None:
    print("more", x + 1)


try:
    d.each(more)
except TypeError as e:
    print(e)
d.put(0, 6)
d.each(more)
