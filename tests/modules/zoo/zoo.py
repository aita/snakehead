"""A program of several modules (SPEC.md 9.5 S1): `import m`, `import pkg.m`,
`from m import x`, `from pkg import m`, re-exported names (`__all__`, `import x as x`), and
a relative import inside the package. Functions, classes (subclassed here: the base's
method becomes virtual in its own module), module constants, Enums, a user exception
raised in one module and caught in another, generators (one closed early, its finally
running), a generic function and @noalloc code cross module boundaries. The last line raises StockError in inventory.py,
uncaught."""
from collections.abc import Iterator

import geometry.shapes
import inventory
from geometry import Vec, unit_x
from geometry import vec as vec_module
from geometry.shapes import Shape, Square, total_area
from inventory import LIMIT, Kind, Priority, Stock, StockError, clamp

from snakehead.pragma import noalloc


class Circle(Shape):
    def __init__(self, at: Vec, radius: float) -> None:
        super().__init__("circle", at)
        self.radius = radius

    def area(self) -> float:
        return 3.0 * self.radius * self.radius


@noalloc
def capped(n: int) -> int:
    if n < 1 or n > 1000:
        return 0
    return max(clamp(n), inventory.clamp(n - 1))


def take_all(stocks: list[Stock], n: int) -> int:
    failures = 0
    for s in stocks:
        try:
            s.take(n)
        except StockError:
            failures += 1
    return failures


def main() -> None:
    a = Vec(1.0, 2.0)
    b = unit_x() + a.scaled(2.0)
    print(b.x, b.y, geometry.shapes.dot(a, b), vec_module.is_zero(Vec(0.0, 0.0)), vec_module.DIMENSIONS)
    shapes: list[Shape] = [Square(a, 2.0), Circle(b, 1.0), geometry.shapes.Square(Vec(0.0, 0.0), 0.5)]
    for s in shapes:
        print(s.describe())
    print(total_area(shapes), geometry.shapes.spread(shapes))
    stocks = [Stock(Kind.FOOD, 3), Stock(inventory.Kind.TOY, 1)]
    left = [c for c in inventory.counts(stocks)]
    print(take_all(stocks, 2), left)
    print(Kind.FOOD.label(), Kind(2), inventory.Priority.HIGH + 1, Priority.LOW < Priority.HIGH)
    print(inventory.pick([10, 20, 30], 4), inventory.pick(["a", "b"], 3), LIMIT, inventory.LIMIT)
    print(capped(9), capped(2))
    for c in inventory.guarded(stocks):
        print("first", c)
        break
    seen = [c for c in inventory.guarded(stocks)]
    print(sum(seen))
    for c in guarded(stocks):
        print("wrapped", c)
        break
    inventory.Stock(Kind.TOY, 0).take(1)


def guarded(stocks: list[Stock]) -> Iterator[int]:
    # named as the generator it iterates in inventory.py: closing this one closes that one,
    # whose finally runs
    for c in inventory.guarded(stocks):
        yield c * 10


if __name__ == "__main__":
    main()
