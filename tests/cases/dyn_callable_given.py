# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A typed function called through an Any with a function given as its Callable: a typed one, a value that holds it, a bound method
from collections.abc import Callable


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x)) + 1


def inc(n: int) -> int:
    return n + 1


class A:
    def m(self, n: int) -> int:
        return n * 3


t = [twice, 1][0]
g = [inc, 2][0]
print(t(inc, 1), t(g, 1), t(A().m, 2))
print(twice(lambda n: n + 1, 5))
