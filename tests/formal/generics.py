# Generic functions and Protocol parameters: type parameters as abstract types; calls of them and
# method calls through a Protocol stay opaque parts.
from typing import Protocol


class Shape(Protocol):
    def area(self) -> int: ...


class Sq:
    def __init__(self, n: int) -> None:
        self.n = n

    def area(self) -> int:
        return self.n * self.n


def ident[T](x: T) -> T:
    return x


def pick[T](a: T, b: T, first: bool) -> T:
    if first:
        return a
    return b


def wrap[T](x: T) -> list[T]:
    return [x, x]


def total(s: Shape) -> int:
    return s.area() + 1


def keep(s: Shape) -> Shape:
    t = s
    return t


def main() -> None:
    print(ident(3), pick("a", "b", False), len(wrap(1.5)), total(Sq(3)), keep(Sq(2)).area())
