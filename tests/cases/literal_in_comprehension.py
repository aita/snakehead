# SPDX-License-Identifier: MIT
"""A name that a test narrowed to a Literal, as what a comprehension gives: the element's type is the Literal."""
from __future__ import annotations

from enum import Enum
from typing import Literal


class Color(Enum):
    RED = 1
    BLUE = 2


def reds(cs: list[Color]) -> list[Color]:
    return [c for c in cs if c is Color.RED]


def repeated(c: Literal["a", "b", "c"], n: int) -> str:
    if c == "a":
        return "".join([c for _ in range(n)])
    if c == "b":
        both: list[Literal["b", "c"]] = [c for _ in range(n)]
        both.append("c")
        some: set[Literal["b", "c"]] = {c for _ in range(n)}
        some.add("c")
        by: dict[Literal["b", "c"], Literal["a", "b"]] = {c: c for _ in range(n)}
        by["c"] = "a"
        return both[0] + both[-1] + str(len(some)) + by["b"] + by["c"]
    return c


def main() -> None:
    cs = [Color.RED, Color.BLUE, Color.RED]
    print(reds(cs))
    print([c for c in cs if c is Color.RED], [c for c in cs if c is not Color.RED])
    print([c for c in cs if c == Color.BLUE])
    only = {c for c in cs if c is Color.RED}
    print(len(only), Color.RED in only)
    print({c: c for c in cs if c is Color.BLUE})
    print([(c, 1) for c in cs if c is Color.RED], [[c] for c in cs if c is Color.BLUE])
    print(len(list(c for c in cs if c is Color.RED)))
    print(repeated("a", 3), repeated("b", 2), repeated("c", 1))


main()
