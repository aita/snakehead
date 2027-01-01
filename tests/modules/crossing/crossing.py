# SPDX-License-Identifier: MIT
"""Typed code that goes by the hints of a module in python mode: of the names that cross to it alone (Syntax.Crossing_names)."""
import shelf
from base import Shape
from shelf import inc


class Square(Shape):
    sides: int = 4

    def name(self) -> str:
        return "square"


@shelf.twice
def triple(x: int) -> int:
    return x * 3


b: shelf.Box[int] = shelf.Box(3)
print(b.get() + 1, b.x + 2, shelf.first(["a", "b"]).upper(), shelf.first([1, 2]) + 1)
print(triple(2) + 1, inc(5) + 1)
print(Square().text(), Shape().text())
shelf.show()
print(shelf.area(2.5))
