# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Hints of Anys in containers: what is found is of narrower types, and each list and dict stays the one it is."""
from typing import Any, Optional


class Bag:
    def __init__(self) -> None:
        self.items: list[Any] = []
        self.named: dict[str, Any] = {}

    def get(self) -> list[Any]:
        return self.items

    def names(self) -> dict[str, Any]:
        return self.named


def fill(xs: list[Any], n: int) -> list[Any]:
    for i in range(n):
        xs.append(i)
    return xs


def mixed(xs: list[Any]) -> int:
    xs.append("s")
    return len(xs)


def maybe(xs: Optional[list[Any]] = None) -> list[Any]:
    if xs is None:
        xs = []
    xs.append(1.5)
    return xs


def total(xs: list[Any]) -> Any:
    t = 0
    for x in xs:
        t += x
    return t


def never(xs: list[Any]) -> int:
    return len(xs)


b = Bag()
ys: list[Any] = b.get()
ys.append(3)
fill(b.items, 2)
print(b.items, ys is b.items, total(ys), ys)
d: dict[str, Any] = b.names()
d["a"] = 1
print(b.named, d is b.named, b.names()["a"] + 1)
zs: list[Any] = [1, 2]
alias = zs
print(mixed(zs), zs, alias, alias is zs)
print(maybe(), maybe([0.5]), never([]))
e: dict[Any, Any] = {1: "x", "k": 2}
print(e, {**d})
t: tuple[Any, ...] = (1, 2)
print(t, sum(t))
