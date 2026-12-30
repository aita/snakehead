# SPDX-License-Identifier: MIT
# A loop variable that a closure in a nested generator function shares
from collections.abc import Callable, Iterator


def outer(n: int) -> list[int]:
    def g(k: int) -> Iterator[Callable[[], int]]:
        for x in range(k):
            yield lambda: x

    def h(xs: Iterator[int]) -> Iterator[Callable[[], int]]:
        for x in xs:
            yield lambda: x

    return [f() for f in g(n)] + [f() for f in h(iter([5, 6]))]


print(outer(3))
