# error: 9:7: T would be str, which does not meet its bound Numeric (int, float, the fixed-width ints i8 ... u64, decimal.Decimal and fractions.Fraction)
from snakehead.types import Numeric


def f[T: Numeric](x: T) -> T:
    return x + x


print(f("a"))
