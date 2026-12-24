# error: 14:7: SupportsFloat would be C, which does not meet its bound Numeric (int, float, the fixed-width ints i8 ... u64 and decimal.Decimal)
from typing import SupportsFloat


class C:
    def __float__(self) -> float:
        return 1.5


def f(x: SupportsFloat) -> float:
    return float(x)


print(f(C()))
