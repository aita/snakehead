"""Constrained generic classes without field hints: inference writes `self.x: T`
for a field whose type names a constrained type parameter (mypy infers no one type for it), and
leaves a field of one type alone; an unannotated function elsewhere in the program changes
nothing for the classes. A field the first look at __init__ cannot type (a comparison with the
parameter) is found from the combinations, and an operator with a float constant gives a float
for every combination."""


def bump(n):
    return n + 1


class Box[T: (int, float)]:
    def __init__(self, x: T) -> None:
        self.pos = x > 0
        self.x = x * 2
        self.scale = x * 2.5

    def twice(self) -> T:
        return self.x * 2


class Grid[T: (int, float), U: (int, float)]:
    def __init__(self, x: T, y: U) -> None:
        self.x = x * 2
        self.y = abs(y)

    def total(self) -> float:
        return self.x * self.y * 1.0


class Calc:
    def scaled[T: (int, float)](self, x: T) -> T:
        f = lambda v: v * 2
        return x * 2 + f(1)


def main() -> None:
    print(bump(1))
    b = Box(3)
    print(b.pos, b.x, b.scale, b.twice())
    c: Box[float] = Box(-1.5)
    print(c.pos, c.x, c.scale, c.twice())
    g = Grid(2, -3)
    print(g.x, g.y, g.total())
    h: Grid[float, int] = Grid(0.5, 4)
    print(h.x, h.y, h.total())
    k = Calc()
    print(k.scaled(2), k.scaled(1.5))


if __name__ == "__main__":
    main()
