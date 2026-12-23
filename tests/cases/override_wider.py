# SPDX-License-Identifier: MIT
"""Overrides with another signature than the base's, as mypy takes them: a result of a subclass, or of
one member of the base's union, parameters of wider types, and more parameters with defaults."""

from abc import ABC, abstractmethod


class Shape(ABC):
    def __init__(self, n: int) -> None:
        self.n = n

    @abstractmethod
    def grown(self, k: int) -> "Shape": ...

    @property
    def parent(self) -> "Shape | None":
        return None

    def __add__(self, k: int) -> "Shape":
        return self.grown(k)

    def label(self, sep: str = "-") -> str:
        return f"shape{sep}{self.n}"

    def find(self, k: int) -> "int | str | None":
        return None if k == 0 else k

    def note(self, x: "Square") -> None:
        print("shape notes", x.n)


class Square(Shape):
    def grown(self, k: int, twice: bool = False) -> "Square":
        return Square(self.n + k * (2 if twice else 1))

    @property
    def parent(self) -> "Square":
        return Square(0)

    def __add__(self, k: int) -> "Square":
        return self.grown(k, True)

    def label(self, sep: str = "=", end: str = ".") -> str:
        return super().label(sep) + end

    def find(self, k: int) -> int:
        return k * 10

    def note(self, x: Shape, loud: bool = False) -> None:
        print("square notes", x.label(), loud)

    def side(self) -> int:
        return self.n


class Tile(Square):
    def grown(self, k: int, twice: bool = False) -> "Square":
        print("tile")
        return super().grown(k + 1, twice)

    def find(self, k: int, more: int = 5) -> int:
        return k + more

    def label(self, sep: str = "~", end: str = "!") -> str:
        return f"tile{sep}{self.n}{end}"


class Mosaic(Tile):
    def grown(self, k: int, twice: bool = False, thrice: bool = False) -> "Mosaic":
        return Mosaic(self.n + (100 if thrice else k))

    def __add__(self, k: int) -> "Mosaic":
        return Mosaic(self.n - k)


def through_shape(s: Shape) -> None:
    g = s.grown(1)
    print(g.label(), (s + 2).label(), s.label(), s.label(":"), s.find(2), s.find(0))
    p = s.parent
    print("none" if p is None else p.label())
    s.note(Square(9))


def through_square(s: Square) -> None:
    print(
        s.grown(1).side(),
        s.grown(1, twice=True).side(),
        (s + 1).side(),
        s.label(),
        s.label(end="?"),
    )
    print(s.find(3) + 1, s.parent.side())
    s.note(s, loud=True)


for s in [Square(1), Tile(2), Mosaic(3)]:
    through_shape(s)
    through_square(s)
m = Mosaic(5)
print(
    m.grown(1, thrice=True).grown(2).n,
    (m + 1).grown(1).n,
    m.find(1, 2),
    m.find(1),
    Tile(1).grown(1).n,
)
m += 2
print(m.n)
