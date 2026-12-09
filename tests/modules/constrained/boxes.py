"""Constrained generic classes whose combinations another module uses: each
combination's member functions are explicit specialisations of the class template's, and the
generic method's (`bump[U]`) overloads, one per combination of the class's."""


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


def local_use() -> None:
    b = Box(1)
    print(b.twice(), b.bump("s"), b.label())
