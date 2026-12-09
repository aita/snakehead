"""Constrained generic classes whose combinations another module uses: each
combination's member functions are explicit specialisations of the class template's, and the
generic method's (`bump[U]`, `scale[V]`) overloads, one per combination of the class's,
also with two class parameters (Grid) and on a value class (a frozen dataclass: const members)."""
from dataclasses import dataclass


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x * 2

    def twice(self) -> T:
        return self.x * 2

    def bump[U](self, u: U) -> T:
        self.x = self.x + 1
        print(len([u, u]))
        return self.x * 3

    def label(self) -> str:
        return "box"


class Grid[T: (int, float), U: (int, float)]:
    def __init__(self, x: T, y: U) -> None:
        self.x: T = x * 2
        self.y: U = y * 3

    def total(self) -> float:
        return self.x * self.y * 1.0

    def scale[V](self, v: V) -> T:
        print(len([v]))
        return self.x * 2


@dataclass(frozen=True)
class Point[T: (int, float)]:
    n: int

    def scaled(self, x: T) -> T:
        return x * 2 + self.n

    def tagged[V](self, v: V, x: T) -> T:
        print(len([v, v, v]))
        return x * 3 + self.n


def local_use() -> None:
    b = Box(1)
    print(b.twice(), b.bump("s"), b.label())
    g = Grid(1, 2.5)
    print(g.scale("v"), g.total())
    p: Point[int] = Point(1)
    print(p.scaled(2), p.tagged(0.5, 3))
