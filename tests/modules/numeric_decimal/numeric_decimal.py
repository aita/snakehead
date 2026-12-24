"""decimal.Decimal as a T: Numeric, in a program that loads decimal: arithmetic and orders with an int, a class of
it, a list, a value kept in a field."""
from decimal import Decimal, localcontext

from snakehead.types import Numeric


def poly[T: Numeric](x: T) -> T:
    return 3 - x * x + 2 * x - 1


def clamp[T: Numeric](x: T, lo: T, hi: T) -> T:
    if x < lo:
        return lo
    return hi if x > hi else x


def signs[T: Numeric](xs: list[T]) -> list[str]:
    return ["-" if x < 0 else "+" if x > 0 else "0" for x in xs]


def largest[T: Numeric](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if x >= best:
            best = x
    return best


class Sums[T: Numeric]:
    def __init__(self, start: T) -> None:
        self.start = start
        self.by: dict[str, T] = {}

    def add(self, k: str, x: T) -> T:
        self.by[k] = self.by.get(k, self.start) + x
        return -self.by[k]


def zero[T: Numeric](x: T) -> bool:
    return x == 0


def main() -> None:
    print(poly(Decimal("1.5")), poly(2), poly(0.5))
    print(clamp(Decimal(7), Decimal(1), Decimal("6.5")), clamp(7, 1, 6))
    print(signs([Decimal("-0.1"), Decimal(0), Decimal("1e-9")]), signs([-1.0, 0.0]))
    print(largest([Decimal(1), Decimal("1.0"), Decimal("0.9")]))
    s = Sums[Decimal](Decimal("0.00"))
    print(s.add("a", Decimal("1.10")), s.add("a", Decimal("2.20")), s.by)
    t = Sums[int](0)
    print(t.add("b", 2), t.by)
    print(zero(Decimal("0.0")), zero(0), zero(1.5))
    with localcontext() as ctx:
        ctx.prec = 3
        print(poly(Decimal("1.2345")))


main()
