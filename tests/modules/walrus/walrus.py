# SPDX-License-Identifier: MIT
"""Names that assignment expressions bind at a module's top, read and rebound from another module;
and assignment expressions in methods."""

from __future__ import annotations

import names
from names import base, bump, flag, top


class Bag:
    def __init__(self, n: int) -> None:
        self.n = n
        self.__m = n

    def __bool__(self) -> bool:
        return self.n > 0

    def less(self) -> Bag | None:
        return Bag(self.n - 1) if self.n > -1 else None

    def priv(self) -> int:
        return (__q := self.__m) + __q

    @staticmethod
    def st(k: int) -> int:
        return (k := k + 1) * k

    @classmethod
    def cm(cls) -> int:
        return (obj := cls(4)).n + obj.n

    @property
    def p(self) -> int:
        return (t := self.n) * t


def star(*xs: int) -> int:
    return len(xs)


def main() -> None:
    print(base, flag, top, names.n, bump(), names.n, names.LIMIT)
    b: Bag | None = Bag(3)
    while b is not None and (b := b.less()):
        print(b.n)
    print(b is None)
    if not (c := Bag(0).less()):
        print("falsy", c is not None)
    print(Bag(2).priv(), Bag.st(1), Bag.cm(), Bag(5).p)
    a = d = (e := 5)
    print(a, d, e, star(*(ys := [1, 2, 3])), ys)
    print(1 < (m := 3) < (m := m + 2) < 9, m)


main()
