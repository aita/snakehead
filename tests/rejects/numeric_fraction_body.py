# error: 12:7: half does not take Fraction: with it its line 8 is an error: expected Fraction, got float
from fractions import Fraction

from snakehead.types import Numeric


def half[T: Numeric](x: T) -> T:
    return x * 0.5


print(half(2.0))
print(half(Fraction(1)))
