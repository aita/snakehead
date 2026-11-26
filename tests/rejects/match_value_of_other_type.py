# error: 29:14: this value (a str) never matches a int | None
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


def f(v: int | None) -> int:
    match v:
        case "a":
            return 1
        case _:
            return 0
