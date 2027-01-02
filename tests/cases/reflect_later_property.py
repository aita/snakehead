# SPDX-License-Identifier: MIT
# Properties that give an object of a class defined further down, in a program that reads attributes by name: the classes give each other.
from __future__ import annotations

from dataclasses import dataclass


class Number:
    def __init__(self, n: int) -> None:
        self.n = n


class Four(Number):
    @property
    def six(self) -> Six:
        return Six(self.n * 100)

    @property
    def maybe(self) -> Six | None:
        return Six(self.n) if self.n > 3 else None

    @property
    def span(self) -> Span:
        return Span(self.n, self.n + 1)

    @property
    def all(self) -> list[Six]:
        return [Six(i) for i in range(self.n)]

    @property
    def count(self) -> int:
        return self.n


@dataclass(frozen=True)
class Span:
    first: int
    last: int

    @property
    def four(self) -> Four:
        return Four(self.first)


class Six(Number):
    @property
    def four(self) -> Four:
        return Four(self.n // 100)

    @property
    def next(self) -> Six:
        return Six(self.n + 1)


def number(x: Number, name: str) -> int:
    got = getattr(x, name)
    if isinstance(got, Four):
        return got.n
    if isinstance(got, Six):
        return -got.n
    return got if isinstance(got, int) else 0


four = Four(7)
print([number(four, name) for name in ("six", "maybe", "count")], number(Four(1), "maybe"))
print(number(four.six, "four"), number(four.six, "next"), four.span, four.span.four.n, [s.n for s in four.all])
print(hasattr(four, "six"), hasattr(four, "span"), hasattr(four, "all"))
