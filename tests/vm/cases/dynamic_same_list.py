# snakehead: mode=python
"""A list[Any] passed to dynamic code is the same list, not a copy."""

from typing import Any


class Box:
    def __init__(self) -> None:
        self.xs: list[Any] = [1]

    def held(self) -> list[Any]:
        return self.xs


def add(x):
    x.append(3)
    return x


ys: list[Any] = [1]
print(add(ys) is ys, ys)
b = Box()
add(b.xs)
add(b.held())
b.xs[0] = "a"
print(b.xs)


def typed(xs: list[Any]) -> None:
    xs.append(4)


zs = [1]
typed(zs)
print(zs)
