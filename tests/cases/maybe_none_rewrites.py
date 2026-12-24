# SPDX-License-Identifier: MIT
"""A `T | Any` met by the rewrites of the HIR, by comparisons a class defines, and in generic bodies."""

from __future__ import annotations

import re
from typing import Any


class Ver:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: Ver) -> bool:
        return self.n < other.n

    def __gt__(self, other: Ver) -> bool:
        return self.n > other.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Ver) and self.n == other.n

    def __hash__(self) -> int:
        return hash(self.n)


def ver(x: int) -> Ver | Any:
    return None if x < 0 else Ver(x)


def num(x: int) -> int | Any:
    return None if x < 0 else x


def text(x: int) -> str | Any:
    return None if x < 0 else "t" + str(x)


def tried(k: int, x: int) -> None:
    try:
        match k:
            case 0:
                print(ver(x) < Ver(3), ver(x) > Ver(3), ver(x) == Ver(3), Ver(3) == ver(x), ver(x) != Ver(1))
            case 1:
                print(Ver(3) < ver(x))
            case 2:
                print(sum([num(i) + 0 for i in range(x, 4)]), len([num(i) for i in range(x, 4)]))
            case 3:
                print(max([num(i) * 1 for i in range(x, 4)]), min([num(i) * 1 for i in range(x, 4)]))
            case 4:
                print("a" + text(x) + "b" + str(num(x)))
            case 5:
                print("<" + text(x))
            case 6:
                print(sorted([text(i) + '.' for i in range(x, 3)]))
            case 7:
                print(True and num(x) + 1 > 0)
            case 8:
                print(first(text(x), "z"), first(num(x), 9), first(ver(x), Ver(7)).n)
            case _:
                m = re.match(r"(a)|(b)", "b" if x > 0 else "a")
                assert m is not None
                print(m.group(2) == "b", [g or "-" for g in m.groups()])
    except (TypeError, AttributeError) as e:
        print(k, x, "TypeError" if k > 1 else "error")


def first[S](x: S | None, y: S) -> S:
    return y if x is None else x


for k in range(10):
    for x in (1, -1):
        tried(k, x)
