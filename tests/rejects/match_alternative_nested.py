# error: 37:14: an alternative of a | pattern that matches a part of the subject further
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


def f(p: Point | None) -> int:
    match p:
        case Point(x=0) | None:
            return 0
        case _:
            return 1


def g(ps: list[Point]) -> int:
    match ps:
        case [Point(x=0)] | [Point(y=0)]:
            return 0
        case _:
            return 1
