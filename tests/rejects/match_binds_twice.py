# error: 29:14: the pattern binds x twice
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


def f(t: tuple[int, int]) -> int:
    match t:
        case (x, x):
            return x
        case _:
            return 0
