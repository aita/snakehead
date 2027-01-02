# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What the values of a type parameter are, by what comes to them: numbers, objects of several classes, containers, None; and a
# variable of a module whose hint says `C | None` that only ever is None, beside one that a function sets later.
from typing import Any


class Cell[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self) -> T:
        return self.v

    def swap(self, v: T) -> T:
        old = self.v
        self.v = v
        return old


class Left:
    def __init__(self, n: int) -> None:
        self.n = n

    def rank(self, other: "Left") -> int:
        return self.n - other.n


class Right:
    def __init__(self, s: str) -> None:
        self.s = s

    def rank(self, other: "Right") -> int:
        return len(self.s) - len(other.s)


class Loose:
    def rank(self, other):
        return "loose"


class Best[T]:
    def __init__(self, first: T) -> None:
        self.top = first

    def offer(self, x: T) -> Any:
        r = x.rank(self.top)
        if r == "loose":
            return r
        if r > 0:
            self.top = x
        return r


NOTHING: Left | None = None
LATER: Left | None = None


def fill(n: int) -> None:
    global LATER
    LATER = Left(n)


def is_nothing(x: Left | None) -> bool:
    return NOTHING == x


def is_later(x: Left | None) -> bool:
    return LATER == x


a: Cell[float] = Cell(1.5)
b: Cell[int] = Cell(7)
c: Cell[list[int]] = Cell([1, 2])
d: Cell[str] = Cell("x")
e: Cell[bool] = Cell(True)
print(
    a.swap(2.5),
    a.get(),
    b.swap(8) + 1,
    b.get(),
    d.swap("y") + d.get(),
    e.swap(False),
    e.get(),
)
got = c.get()
got.append(3)
print(c.get(), c.swap([9]), c.get())

p = Best(Left(3))
q = Best(Right("abc"))
r = Best(Loose())
print(
    p.offer(Left(5)),
    p.top.n,
    p.offer(Left(1)),
    q.offer(Right("z")),
    q.offer(Right("long")),
    q.top.s,
    r.offer(Loose()),
)

one = Left(1)
print(is_nothing(one), is_nothing(None), is_later(None), is_later(one))
fill(4)
print(is_nothing(None), is_later(None), is_later(LATER), LATER is not None)
