"""Methods that make an object of the class of theirs, of subclasses another module has."""

from typing import Self


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n

    def copy(self) -> Self:
        return type(self)(self.n)

    def grown(self, by: int) -> Self:
        made = type(self)(self.n + by)
        return made


def twice(s: Shape) -> Shape:
    return s.copy().grown(s.n)


print(type(Shape(1).copy()).__name__)
