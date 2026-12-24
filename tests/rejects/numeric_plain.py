# error: 5:10: Numeric is a bound, not a type of its own: write def f[T: Numeric](x: T)
from snakehead.types import Numeric


def f(x: Numeric) -> int:
    return 1


print(f(1))
