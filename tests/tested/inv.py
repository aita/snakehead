# SPDX-License-Identifier: MIT
print("inv top")
_stock = {"a": 1}
LIMIT = 3


class Box:
    limit = 7

    def __init__(self, n):
        self.n = n

    def grow(self, by=1):
        self.n += by
        return self


def _double(x):
    return x * 2


def total(xs):
    return sum(_double(x) for x in xs)


def _unused(x: int) -> int:
    return x


def _unnamed() -> int:
    return 1


def boom(n):
    if n > 2:
        raise ValueError(f"too big: {n}")
    return n


def set_limit(n):
    global LIMIT
    LIMIT = n
