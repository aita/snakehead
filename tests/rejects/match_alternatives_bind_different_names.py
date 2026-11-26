# error: 29:20: alternative patterns bind different names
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


def f(xs: list[int]) -> int:
    match xs:
        case [x] | [x, y]:
            return x
        case _:
            return 0
