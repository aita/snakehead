# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A module in python mode whose hints typed code goes by (modeborder.py): here they are comments, so a value stays what it is."""
from __future__ import annotations

from typing import TYPE_CHECKING, Any, Optional

if TYPE_CHECKING:
    from strict import Point

LIMIT: int = 10
name: Optional[str] = None


def scale(x: float, by: float = 2) -> float:
    print("scale", x, by, type(x).__name__)
    return x * by


def count(n: int = None) -> int:
    return 7 if n is None else n


def first(xs: list[int]) -> Optional[int]:
    return xs[0] if xs else None


def either(k: int) -> int | str:
    n: int = "none" if k == 0 else k
    return n


def words(text: str) -> list[str]:
    return text.split()


def pair(p: Point) -> tuple[int, str]:
    return p.x, str(p)


def table(n: int) -> dict[str, int]:
    return {str(i): i for i in range(n)}


def counts(k: int) -> dict[str, int]:
    """(one that is not ints alone in every call)"""
    d = {"a": 1}
    if k:
        d["b"] = None
    return d


def free(x):
    return x


class Counter:
    step: int = 1

    def __init__(self, n: int = 0) -> None:
        self.n: int = n
        self.last: Optional[str] = None
        self.seen: list[Any] = []

    def add(self, by: int = None) -> int:
        self.n += self.step if by is None else by
        self.last = str(self.n)
        self.seen.append(by)
        return self.n

    @property
    def half(self) -> float:
        return self.n / 2

    def same(self, other: Counter) -> bool:
        return other.n == self.n

    def copy(self) -> Counter:
        return Counter(self.n)
