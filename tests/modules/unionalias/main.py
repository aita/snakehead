# SPDX-License-Identifier: MIT
"""Aliases of unions with other modules' classes and aliases (`P = D | other.C`)."""

from datetime import date

import more
import shapes
from shapes import LOW, Perm, Shape, Square


class Dot:
    pass


Both = Dot | shapes.Circle
Imported = Square | shapes.Circle
Wider = Both | int | None
Maybe = shapes.Shape | None
Day = date | str
Items = list[Shape] | Square
flags = LOW | shapes.HIGH
perm = Perm.R | shapes.Perm.W


def size(x: Shape) -> int:
    return x.side if isinstance(x, Square) else x.radius


def both(x: Both) -> str:
    return "dot" if isinstance(x, Dot) else f"circle {x.radius}"


def wider(x: Wider) -> str:
    if x is None:
        return "none"
    if isinstance(x, int):
        return str(x)
    return both(x)


def imported(x: Imported, y: Maybe) -> int:
    return size(x) + (0 if y is None else size(y))


def day(x: Day) -> str:
    return x if isinstance(x, str) else x.isoformat()


def items(x: Items) -> int:
    return size(x) if isinstance(x, Square) else sum(size(s) for s in x)


def any2(x: more.Any2) -> str:
    return "line" if isinstance(x, more.Line) else str(x.side)


print(both(Dot()), both(shapes.Circle(3)), wider(None), wider(4), wider(Dot()))
print(imported(Square(2), None), imported(shapes.Circle(5), Square(1)))
print(
    day("today"),
    day(date(2024, 5, 6)),
    items([Square(1), shapes.Circle(2)]),
    items(Square(9)),
)
print(any2(more.Line()), any2(Square(8)), flags, perm)
