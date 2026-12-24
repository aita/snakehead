# SPDX-License-Identifier: MIT
"""Typed objects that hold lists, in lists and tuples too, and give them to dynamic code."""

from collections.abc import Iterator
from dataclasses import dataclass

import grower


@dataclass
class D:
    rows: list[list[int]]
    pair: tuple[list[str], list[float]]


class C:
    def __init__(self) -> None:
        self.xs: list[int] = [1]
        self.rows: list[list[int]] = [[1], [2]]
        self.deep: list[list[list[int]]] = [[[1]]]
        self.d = D([[1]], (["a"], [0.5]))

    def each(self) -> Iterator[list[int]]:
        for r in self.rows:
            yield r

    def pairs(self) -> Iterator[tuple[int, list[int]]]:
        for i in range(2):
            yield (i, self.rows[i])

    def show(self) -> str:
        return f"{self.xs} {self.rows} {self.deep} {self.d}"

    def give(self) -> None:
        grower.grow(self.xs)
        grower.grow(self.rows[0])


grid: list[list[int]] = [[1], [2]]


def total() -> int:
    return sum(sum(r) for r in grid)


class Own:
    def __init__(self) -> None:
        self._xs: list[int] = [1]
        self._rows: list[list[int]] = [[1], [2]]
        self._t: tuple[list[int], int] = ([1], 2)
        self._o: list[int] | None = [1]
        self._ts: list[tuple[list[int], int]] = [([1], 2)]

    def xs(self) -> list[int]:
        return self._xs

    @property
    def pxs(self) -> list[int]:
        return self._xs

    def rows(self) -> list[list[int]]:
        return self._rows

    def t(self) -> tuple[list[int], int]:
        return self._t

    def o(self) -> list[int] | None:
        return self._o

    def ts(self) -> list[tuple[list[int], int]]:
        return self._ts

    def show(self) -> str:
        return f"{self._xs} {self._rows} {self._t} {self._o} {self._ts}"


glob: list[int] = [1]


def gxs() -> list[int]:
    return glob
