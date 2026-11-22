"""Classes beyond the first slice: super().__init__(args) calling a user base class's
__init__; == and != between dataclasses (by their fields, nested ones too); __str__ and
__repr__ of one's own, used by print, str(), repr(), f-strings and containers; printing
tuples and frozen value dataclasses. The last line indexes past a list (IndexError)."""
import sys
from dataclasses import dataclass


class Shape:
    def __init__(self, name: str, sides: int) -> None:
        self.name = name
        self.sides = sides

    def describe(self) -> str:
        return self.name + " with " + str(self.sides) + " sides"


class Square(Shape):
    def __init__(self, size: float) -> None:
        super().__init__("square", 4)
        self.size = size

    def area(self) -> float:
        return self.size * self.size


class Labelled(Square):
    def __init__(self, size: float, label: str) -> None:
        super().__init__(size)
        self.label = label

    def __str__(self) -> str:
        return "<" + self.label + ">"

    def __repr__(self) -> str:
        return "Labelled(" + repr(self.label) + ")"


@dataclass
class Point:
    x: int
    y: int


@dataclass
class Segment:
    a: Point
    b: Point
    weight: float = 1.0

    def __str__(self) -> str:
        return f"{self.a.x},{self.a.y}->{self.b.x},{self.b.y}"


@dataclass
class Team:
    members: list[Point]
    tag: tuple[int, str]


@dataclass(frozen=True)
class Vec:
    x: float
    y: float


def main() -> None:
    s = Square(3.0)
    print(s.describe(), s.area())
    lab = Labelled(2.0, "box")
    print(lab.describe(), lab.area(), lab, str(lab), repr(lab), f"[{lab}] {lab!r}", [lab])
    p, q = Point(1, 2), Point(1, 2)
    print(p == q, p != q, p == Point(2, 1), p)
    seg = Segment(p, Point(3, 4))
    other = Segment(Point(1, 2), Point(3, 4))
    print(seg == other, seg != Segment(p, p), seg, repr(seg), [seg])
    nan_seg = Segment(p, q, float("nan"))
    print(nan_seg == nan_seg, nan_seg == Segment(p, q, float("nan")))
    t = (1, "a", 2.5)
    pair = ("x", Point(0, 0))
    print(t, pair, (7,), [(1, 2), (3, 4)], repr(t), str(pair))
    v = Vec(0.5, -1.0)
    print(v, [v], Vec(1.0, 2.0) == Vec(1.0, 2.0), v == Vec(0.5, 1.0))
    print(Team([p, Point(5, 6)], (9, "z")))
    xs = [1]
    print(xs[len(sys.argv) + 1])


if __name__ == "__main__":
    main()
