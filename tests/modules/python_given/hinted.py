# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Functions in python mode, with hints and without."""
COUNT = 3
LIMIT: int = 5


def area(r: float) -> float:
    print("in", r, type(r).__name__, r // 2)
    return r * r


def first(xs: list[float]) -> float:
    print("xs", xs)
    return xs[0]


def unhinted(x):
    return x * 2


def flag(n: int) -> int:
    print("n", n)
    return n


def dflt(x: float = 1) -> None:
    print("dflt", x)


class P:
    def __init__(self, w: float) -> None:
        self.w = w
        print("w", w)

    def grow(self, by: float) -> None:
        self.w = self.w + by
        print("grown", self.w)
