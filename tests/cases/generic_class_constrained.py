"""Constrained type parameters of a generic class: an operator of a class parameter and a
constant (`x * 2`) needs the parameter concrete, so a class whose type parameters are all
constrained is checked once per combination, each combination an explicit specialisation of the
member template (Box<Int>::twice()); a body that needs no such operator stays one template. A
method that calls a specialised one instantiates it for the combination's types."""

from dataclasses import dataclass


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = x * 2

    def twice(self) -> T:
        return self.x * 2

    def bump(self) -> None:
        self.x = self.x + 1

    def show(self) -> str:
        return "twice=" + str(self.twice())

    def label(self) -> str:
        return "box"


class Acc[T: (int, float)]:
    def __init__(self, first: T) -> None:
        self.items: list[T] = [first]

    def add(self, x: T) -> None:
        self.items.append(x)

    def sum2(self) -> T:
        t = self.items[0] * 2
        for x in self.items[1:]:
            t = t + x
        return t


class Grid[T: (int, float), U: (int, float)]:
    def __init__(self, x: T, y: U) -> None:
        self.x: T = x * 2
        self.y: U = y * 3

    def total(self) -> float:
        return self.x * self.y * 1.0


class Show[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.x: T = abs(x)
        self.tag = "v=" + str(x)

    def doubled(self) -> T:
        return self.x * 2

    def show(self) -> None:
        print(self.tag, self.x)


@dataclass
class Pair[T: (int, float)]:
    a: T
    b: T

    def total(self) -> T:
        return self.a + self.b

    def twice(self) -> T:
        return self.total() * 2


def main() -> None:
    b = Box(3)
    b.bump()
    print(b.x, b.twice(), b.show(), b.label())
    f: Box[float] = Box(1.5)
    f.bump()
    print(f.x, f.twice(), f.show(), f.label())
    a = Acc(4)
    a.add(5)
    print(a.sum2())
    c: Acc[float] = Acc(0.5)
    c.add(1.25)
    print(c.sum2())
    g = Grid(2, 3)
    print(g.x, g.y, g.total())
    h: Grid[float, int] = Grid(0.5, 4)
    print(h.x, h.y, h.total())
    p = Pair(2, 3)
    print(p, p.total(), p.twice())
    q: Pair[float] = Pair(1.5, 2.5)
    print(q, q.total(), q.twice())
    s = Show(-3)
    s.show()
    print(s.doubled())
    t: Show[float] = Show(-1.5)
    t.show()
    print(t.doubled())


if __name__ == "__main__":
    main()
