"""fractions.Fraction as a T: Numeric, in a program that loads fractions, beside a Decimal, an int and a float."""
from decimal import Decimal
from fractions import Fraction

from areas import poly, ratio, total
from snakehead.types import Numeric


def clamp[T: Numeric](x: T, lo: T, hi: T) -> T:
    if x < lo:
        return lo
    return hi if x > hi else x


def signs[T: Numeric](xs: list[T]) -> list[str]:
    return ["-" if x < 0 else "+" if x > 0 else "0" for x in xs]


def zero[T: Numeric](x: T) -> bool:
    return x == 0


class Vec[T: Numeric]:
    def __init__(self, x: T, y: T) -> None:
        self.x = x
        self.y = y

    def __add__(self, o: "Vec[T]") -> "Vec[T]":
        return Vec(self.x + o.x, self.y + o.y)

    def dot(self, o: "Vec[T]") -> T:
        return self.x * o.x + self.y * o.y

    def turned(self) -> "Vec[T]":
        return Vec(-self.y, self.x)


def main() -> None:
    half, third = Fraction(1, 2), Fraction(1, 3)
    print(poly(third), poly(half), poly(Decimal("0.5")), poly(2), poly(0.5))
    print(repr(total([half, third, Fraction(1, 6)], Fraction(0))), total([Decimal("1.5"), Decimal(2)], Decimal(0)), total([1, 2], 0))
    print(clamp(Fraction(7), half, Fraction(13, 2)), clamp(third, half, Fraction(1)), clamp(7, 1, 6))
    print(signs([-third, Fraction(0), half]), zero(half - half), zero(third), zero(Decimal(0)))
    v = Vec(half, third) + Vec(third, half)
    t = v.turned()
    print(v.x, v.y, v.dot(v), v.dot(t), t.x, Vec(1, 2).dot(Vec(3, 4)), Vec(Decimal(1), Decimal(2)).turned().x)
    print(ratio(half, third), ratio(third, 2), ratio(Decimal("1.5"), half))


main()
