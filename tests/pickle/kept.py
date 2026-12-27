# SPDX-License-Identifier: MIT
"""Typed classes of tests/pickle/reached.py"""
from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any, NamedTuple


class Name:
    def __init__(self, s: str) -> None:
        self.s = s


class K:
    """Its hash reads the objects that its list reaches"""

    def __init__(self) -> None:
        self.items: Any = None

    def __hash__(self) -> int:
        n = 7
        items = self.items
        if isinstance(items, list):
            for x in items:
                if isinstance(x, R):
                    n += len(x.name.s)
        return n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, K) and hash(self) == hash(other)


class R:
    def __init__(self) -> None:
        self.a: Any = None
        self.b: Any = None
        self.name = Name("root")


class Row(NamedTuple):
    xs: list[int]
    n: int


class Hold:
    def __init__(self, xs: list[int], other: list[int]) -> None:
        self.xs = xs
        self.row = Row(other, 1)

    def tell(self) -> str:
        self.xs.append(2)
        return f"{self.xs} {self.row.xs}"


class Shape(ABC):
    def __init__(self, n: int) -> None:
        self.n = n

    @abstractmethod
    def area(self) -> int: ...


class Square(Shape):
    def area(self) -> int:
        return self.n * self.n


@dataclass(frozen=True)
class Vec:
    x: float
    y: float


class Place:
    def __init__(self) -> None:
        self.at = Vec(1.0, 2.0)

    def tell(self) -> str:
        return f"{self.at.x} {self.at.y}"


class Dead:
    """No code names it"""

    def __init__(self) -> None:
        self.q = 1
