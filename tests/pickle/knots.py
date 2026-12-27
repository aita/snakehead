# SPDX-License-Identifier: MIT
"""The classes of the random graphs of objects that tests/pickle_test.py writes (graphs.py reads them): typed fields that hold lists, dicts, sets
and tuples in a form of their own, beside fields of type Any that hold them as they are."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, NamedTuple


class Pair(NamedTuple):
    xs: list[int]
    of: Any


class Cell:
    def __init__(self) -> None:
        self.xs: list[int] = []
        self.ys: list[int] = []
        self.grid: list[list[int]] = []
        self.some: list[int] | None = None
        first: list[int] = []
        self.two = (first, 0)
        self.set_: set[int] = set()
        self.loose: list[Any] = []
        self.kids: list[Cell] = []
        self.link: Cell | None = None
        self.any: Any = None
        self.more: Any = None

    def tell(self) -> str:
        """Every typed field is read, and each list written"""
        for xs in [self.xs, self.ys, self.two[0]] + self.grid:
            xs.append(1)
        if self.some is not None:
            self.some.append(1)
        self.set_.add(7)
        self.loose.append(1)
        kids = [len(k.xs) for k in self.kids]
        return (f"{self.xs} {self.ys} {self.grid} {self.some} {self.two[0]} {self.two[1]} {sorted(self.set_)} {len(self.loose)} "
                f"{kids} {self.link is None}")


class Table:
    """Its dicts are what the VM does not take from a stream yet"""

    def __init__(self) -> None:
        self.names: dict[str, int] = {}
        self.lists: dict[str, list[int]] = {}
        self.deep: dict[str, dict[str, list[int]]] = {}
        self.xs: list[int] = []
        self.any: Any = None

    def tell(self) -> str:
        self.names["new"] = 1
        self.xs.append(1)
        for name in self.lists:
            self.lists[name].append(1)
        for name in self.deep:
            for inner in self.deep[name]:
                self.deep[name][inner].append(1)
        return f"{self.names} {self.lists} {self.deep} {self.xs}"


@dataclass
class Card:
    xs: list[int]
    any: Any
    n: int = 3
    rest: list[Any] = field(default_factory=list)


@dataclass(frozen=True)
class Seal:
    xs: list[int]
    any: Any


def tell(x: Any) -> str:
    if isinstance(x, Cell):
        return x.tell()
    if isinstance(x, Table):
        return x.tell()
    if isinstance(x, Card):
        x.xs.append(1)
        return f"{x.xs} {x.n} {len(x.rest)}"
    if isinstance(x, Seal):
        x.xs.append(1)
        return f"{x.xs}"
    if isinstance(x, Pair):
        x.xs.append(1)
        return f"{x.xs}"
    return "?"
