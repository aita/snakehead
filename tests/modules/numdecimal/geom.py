"""Functions and a class of any number."""
from snakehead.types import Numeric


def poly[T: Numeric](x: T) -> T:
    return x * x + 2 * x + 1


def total[T: Numeric](xs: list[T], start: T) -> T:
    for x in xs:
        start = start + x
    return start


def half[T: Numeric](x: T, y: float) -> float:
    return x * y


class Vec[T: Numeric]:
    def __init__(self, x: T, y: T) -> None:
        self.x = x
        self.y = y

    def __add__(self, o: "Vec[T]") -> "Vec[T]":
        return Vec(self.x + o.x, self.y + o.y)

    def dot(self, o: "Vec[T]") -> T:
        return self.x * o.x + self.y * o.y

    def longer(self) -> bool:
        return self.x > self.y and self.x > 0
