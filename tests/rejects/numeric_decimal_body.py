# error: 12:7: half does not take Decimal: with it its line 8 is an error: expected Decimal | int, got float
from decimal import Decimal

from snakehead.types import Numeric


def half[T: Numeric](x: T) -> T:
    return x * 0.5


print(half(2.0))
print(half(Decimal(1)))
