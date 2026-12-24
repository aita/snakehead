# Generic functions: one copy per instantiation the program makes (ident[int], wrap[float]),
# as C++ instantiates the template; a constrained one once per combination of its constraints
# (double[int], double[str]). Protocol parameters and values are abstract types: method calls
# through a Protocol stay opaque parts.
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


def double[T: (int, str)](x: T) -> T:
    return x + x


def total(s: Shape) -> int:
    return s.area() + 1


def keep(s: Shape) -> Shape:
    t = s
    return t


def main() -> None:
    print(double(4), double("ab"))
    print(ident(3), pick("a", "b", False), len(wrap(1.5)), total(Sq(3)), keep(Sq(2)).area())
