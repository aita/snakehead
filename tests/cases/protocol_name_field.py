from typing import Protocol


class Shape(Protocol):
    def area(self) -> int: ...


class Size(Protocol):
    size: int


class Sq:
    def __init__(self, n: int) -> None:
        self.n = n
        self.size = n

    def area(self) -> int:
        return self.n * self.n


class Holder:
    def __init__(self, s: Shape) -> None:
        self.Shape: Shape = s
        self.Shape_of = 7
        self.Size = 1

    def Shape_protocol(self) -> int:
        return self.Shape.area() + self.Shape_of


def one[T: Shape](Shape: T, Size: int) -> int:
    return Shape.area() + Size


def big(xs: list[Size]) -> int:
    return max(x.size for x in xs)


h = Holder(Sq(3))
print(h.Shape.area(), h.Shape_protocol(), one(Sq(4), 1), big([Sq(5), Sq(2)]), h.Size)
