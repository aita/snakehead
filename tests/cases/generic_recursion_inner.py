# An inner function of a generic one that calls it: a template used before it is defined.
from collections.abc import Callable


def fold[T](f: Callable[[T, int], T], acc: T, n: int) -> T:
    def step(a: T, b: int) -> T:
        return fold(f, a, b)

    if n <= 0:
        return acc
    return step(f(acc, n), n - 1)


print(fold(lambda a, b: a + b, 0, 4))
