# error: 9:7: T would be str, which does not meet its bound Numeric (int, float and the fixed-width ints i8 ... u64)
from snakehead.types import Numeric


def f[T: Numeric](x: T) -> T:
    return x + x


print(f("a"))
