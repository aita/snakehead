# error: 15:25: a function held in an untyped name of dynamic code where Callable[[int], int] is expected is not supported yet: it takes and gives Anys (write it there, as a lambda or as the name of a def with hints)
# SPDX-License-Identifier: MIT
# snakehead: dynamic
from collections.abc import Callable


def total(xs: list[int], f: Callable[[int], int]) -> int:
    n = 0
    for x in xs:
        n += f(x)
    return n


def run(f):
    print(total([1, 2], f))


run(lambda x: x * 2)
