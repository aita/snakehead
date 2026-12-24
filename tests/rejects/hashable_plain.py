# error: 5:10: Hashable is a bound, not a type of its own: write def f[T: Hashable](x: T)
from collections.abc import Hashable


def f(x: Hashable) -> int:
    return hash(x)


print(f(1))
