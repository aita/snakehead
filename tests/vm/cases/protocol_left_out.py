# SPDX-License-Identifier: MIT
# mypy: disable-error-code="safe-super, abstract"
# A class that names a Protocol and leaves some of it out is one for others to derive from, as mypy takes it: its methods may call
# what is left out, and an object of a class below that has it all is made. A method that returns None is there as CPython has it
from typing import Protocol, override


class Shape(Protocol):
    name: str

    def area(self) -> float: ...

    def drawn(self) -> None: ...

    def sides(self) -> int: ...


class Half(Shape):
    """(no object of it is made)"""

    def twice(self) -> float:
        return self.area() * 2

    def text(self) -> str:
        return f"{self.sides()} sides, {self.twice()}"


class Square(Half):
    def __init__(self, n: float) -> None:
        self.n = n
        self.name = "square"

    @override
    def area(self) -> float:
        return self.n * self.n

    def sides(self) -> int:
        return 4


class Loud(Square):
    def drawn(self) -> None:
        super().drawn()
        print("drawn")


class Direct(Shape):
    def __init__(self) -> None:
        self.name = "direct"

    def drawn(self) -> None:
        super().drawn()
        print("direct")

    @override
    def area(self) -> float:
        return 1.5

    def sides(self) -> int:
        return 0


def total(shapes: list[Shape]) -> float:
    for s in shapes:
        s.drawn()
    return sum([s.area() for s in shapes], 0.0)


def through(h: Half) -> str:
    h.drawn()
    return h.text()


def main() -> None:
    # (mypy takes a method that returns None for one left out too)
    square = Square(3.0)
    print(total([square, Loud(1.0), Direct()]))
    print(through(square), through(Loud(2.0)), square.name)


main()
