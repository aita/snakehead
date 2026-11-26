# error: 29:14: Point() accepts 2 positional sub-patterns
from dataclasses import dataclass


@dataclass
class Point:
    x: int
    y: int


class Shape:
    def __init__(self) -> None:
        self.n = 0


class Circle(Shape):
    def __init__(self) -> None:
        super().__init__()
        self.r = 1.0


class Plain:
    def __init__(self, a: int) -> None:
        self.a = a


def f(p: Point) -> int:
    match p:
        case Point(a, b, c):
            return 1
        case _:
            return 0
