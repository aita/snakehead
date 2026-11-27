# error: 17:15: Can't instantiate abstract class Point without an implementation for abstract method 'norm'
"""A dataclass deriving from an ABC without implementing its abstract method."""
from abc import ABC, abstractmethod
from dataclasses import dataclass


class Vector(ABC):
    @abstractmethod
    def norm(self) -> float: ...


@dataclass
class Point(Vector):
    x: float

    def show(self) -> None:
        print(Point(self.x))


def main() -> None:
    print(Point(1.0).x)


if __name__ == "__main__":
    main()
