# error: 7:11: expected Decimal | int, got float
from decimal import Decimal


def f() -> None:
    d = Decimal("1")
    print(d + 1.5)


f()
