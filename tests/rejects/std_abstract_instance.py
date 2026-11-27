# error: 13:11: Can't instantiate abstract class Shape without an implementation for abstract method 'area'
"""An ABC with an abstract method, instantiated: CPython's TypeError, at compile time."""
from abc import ABC, abstractmethod


class Shape(ABC):
    @abstractmethod
    def area(self) -> float: ...


def main() -> None:
    print("start")
    print(Shape().area())


if __name__ == "__main__":
    main()
