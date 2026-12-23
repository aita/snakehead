from typing import Protocol


class Shape(Protocol):
    def area(self) -> int: ...


class Named(Protocol):
    Named: str


class Sq:
    def __init__(self, n: int) -> None:
        self.n = n
        self.Named = "sq"

    def area(self) -> int:
        return self.n * self.n


class Other:
    def __init__(self) -> None:
        self.Shape = 4


def tot(xs: list[Shape]) -> int:
    return sum(x.area() for x in xs)


def loc(Shape: int) -> int:
    return tot([Sq(Shape)])


def name(n: Named) -> str:
    return n.Named


print(tot([Sq(2), Sq(3)]), Other().Shape, loc(5), name(Sq(1)))
