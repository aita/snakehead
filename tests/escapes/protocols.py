"""Protocol wrappers (type erasure) are allocations: one that stays in its function lives in
the frame, one stored in a field or a list escapes and so does the object it holds; a
template call (a Protocol parameter) makes none."""
from typing import Protocol


class Shape(Protocol):
    def area(self) -> float: ...


class Square:
    def __init__(self, side: float) -> None:
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Holder:
    def __init__(self) -> None:
        self.shapes: list[Shape] = []


def measure(s: Shape) -> float:
    return s.area()


def local_only() -> float:
    sq = Square(2.0)
    s: Shape = sq
    return s.area() + measure(sq)


def stored(h: Holder) -> None:
    h.shapes.append(Square(3.0))


def main() -> None:
    h = Holder()
    stored(h)
    print(local_only(), len(h.shapes))


if __name__ == "__main__":
    main()
