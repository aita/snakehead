"""abc from snakehead's standard modules (stdlib/abc.py), against CPython's."""

import abc
from abc import ABC, abstractmethod
from dataclasses import dataclass


class Shape(ABC):
    @abstractmethod
    def area(self) -> float: ...

    @abstractmethod
    def name(self) -> str:
        """The shape's name."""
        raise NotImplementedError

    def describe(self) -> str:
        return f"{self.name()} of area {self.area():.2f}"


class Square(Shape):
    def __init__(self, side: float) -> None:
        self.side = side

    def area(self) -> float:
        return self.side * self.side

    def name(self) -> str:
        return "square"


@dataclass
class Circle(Shape):
    r: float

    def area(self) -> float:
        return 3.14159 * self.r * self.r

    def name(self) -> str:
        return "circle"


class Named(abc.ABC):
    @abc.abstractmethod
    def label(self) -> str: ...


class Tag(Named):
    def label(self) -> str:
        return "tag"


def main() -> None:
    shapes: list[Shape] = [Square(2.0), Circle(1.0)]
    for s in shapes:
        print(s.describe())
    print(Tag().label())
    print(isinstance(shapes[0], ABC))


if __name__ == "__main__":
    main()
