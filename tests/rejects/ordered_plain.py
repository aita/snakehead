# error: 5:13: Ordered is a bound, not a type of its own: write def f[T: Ordered](x: T)
from snakehead.types import Ordered


def less(a: Ordered, b: Ordered) -> bool:
    return a < b


print(less(1, 2))
