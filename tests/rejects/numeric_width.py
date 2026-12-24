# error: 11:16: f does not take u8: with it its line 6 is an error: a u8 where an int is expected: write int(x) (CPython would keep the u8, whose arithmetic wraps)
from snakehead.types import Numeric, u8


def f[T: Numeric](x: T, n: int) -> T:
    m: int = x * n
    print(m)
    return x


print(f(3, 2), f(u8(1), 2))
