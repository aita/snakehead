# SPDX-License-Identifier: MIT
# divmod(a, b) by the __divmod__ of a's class, or the __rdivmod__ of b's
from decimal import Decimal
from fractions import Fraction


class Mine:
    def __init__(self, n: int) -> None:
        self.n = n

    def __divmod__(self, other: int) -> tuple[int, int]:
        return self.n, other

    def __rdivmod__(self, other: int | str) -> tuple[str, int]:
        return f"r{other}", self.n


class Below(Decimal):
    pass


def first() -> int:
    print("first")
    return 17


def second() -> Mine:
    print("second")
    return Mine(4)


print(divmod(Decimal(17), Decimal(5)), divmod(Decimal(17), 5), divmod(17, Decimal(5)), divmod(-17, Decimal(5)))
print(divmod(Fraction(17, 2), Fraction(5, 3)), divmod(Fraction(17, 2), 5), divmod(17, Fraction(5, 3)))
print(divmod(int(True), Fraction(5, 3)))
print(divmod(Mine(3), 4), divmod(4, Mine(3)), divmod("a", Mine(3)))
print(divmod(first(), second()))
print(divmod(17, Below(5)), divmod(Below(17), Decimal(5)), divmod(Decimal(17), Below(5)))
q, r = divmod(100, Decimal("7.5"))
print(q + r)
