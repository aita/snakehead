"""Two-phase construction (specification 4.2): an __init__ that may raise (the object is
allocated, then its __init__ runs; the caller sees the exception), a subclass whose
super().__init__ comes after other statements or takes arguments that use self, a dataclass
whose __post_init__ may raise. The last line indexes past the cells of a grid (IndexError)."""
from dataclasses import dataclass


class BadSize(Exception):
    def __init__(self, size: int) -> None:
        super().__init__()
        self.size = size


class Grid:
    def __init__(self, w: int, h: int) -> None:
        if w <= 0 or h <= 0:
            raise BadSize(w * h)
        self.w = w
        self.h = h
        self.cells = [0] * (w * h)

    def area(self) -> int:
        return self.w * self.h


class LabelledGrid(Grid):
    def __init__(self, label: str, side: int) -> None:
        self.label = label.upper()
        super().__init__(side, side)
        self.title = self.label + " " + str(self.w * self.h)


class Shape:
    def __init__(self, name: str, sides: int) -> None:
        self.name = name
        self.sides = sides


class Square(Shape):
    def __init__(self, size: float) -> None:
        self.size = size
        super().__init__("square of " + str(self.size), 4)


class Polygon(Shape):
    def __init__(self, sides: int) -> None:
        self.extra = sides * 2
        super().__init__("polygon", self.extra // 2)


@dataclass
class Range:
    lo: int
    hi: int

    def __post_init__(self) -> None:
        if self.lo > self.hi:
            raise BadSize(self.lo - self.hi)


def make_grid(n: int) -> int:
    g = Grid(n, n)
    return g.area()


def main() -> None:
    print(Grid(2, 3).area(), make_grid(4))
    try:
        print(make_grid(0))
    except BadSize as e:
        print("bad size", e.size)
    lg = LabelledGrid("map", 3)
    print(lg.label, lg.title, lg.area(), len(lg.cells))
    try:
        LabelledGrid("none", -1)
    except BadSize as e:
        print("bad labelled size", e.size)
    sq = Square(2.5)
    print(sq.name, sq.sides, sq.size)
    p = Polygon(6)
    print(p.name, p.sides, p.extra)
    r = Range(1, 5)
    print(r)
    try:
        print(Range(9, 2))
    except BadSize as e:
        print("bad range", e.size)
    print(Grid(2, 2).cells[4])


if __name__ == "__main__":
    main()
