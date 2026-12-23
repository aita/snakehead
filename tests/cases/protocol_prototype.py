"""A function with a Protocol parameter called before its definition's place in the C++ (by a class's
methods): its prototype names the Protocol's concept, so it stands after that Protocol."""
from typing import Protocol


class Goes(Protocol):
    def go(self, n: int) -> int: ...


class Named(Protocol):
    def label(self) -> str: ...


def distance(o: Goes) -> int:
    return o.go(3)


def both(o: Goes, n: Named) -> str:
    return n.label() + str(distance(o))


class Trip:
    def __init__(self, o: Goes, n: Named) -> None:
        self.length = distance(o)
        self.text = both(o, n)


class Car:
    def go(self, n: int) -> int:
        return n * 2

    def label(self) -> str:
        return "car"


def main() -> None:
    t = Trip(Car(), Car())
    print(t.length, t.text)


if __name__ == "__main__":
    main()
