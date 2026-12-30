# SPDX-License-Identifier: MIT
"""The classes whose damaged streams tests/pickle_test.py reads: each tell() reads every field, as typed code does."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, NamedTuple


@dataclass(frozen=True)
class Vec:
    x: float
    y: float


class Row(NamedTuple):
    key: int
    text: str


@dataclass(frozen=True)
class Key:
    name: str
    at: Vec


@dataclass
class Late:
    a: int
    b: str = "default"
    rows: list[Row] = field(default_factory=list)


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.parent: Node | None = None
        self.children: list[Node] = []
        self.sizes = [1, 2]
        self.grid = [[0.5], [1.5, 2.5]]
        self.at = Vec(1.0, 2.0)
        self.pair = (1, "a")
        self.late = Late(3)
        self.any: Any = None

    def tell(self, depth: int) -> str:
        up = self.parent.name.upper() if self.parent is not None else "-"
        down = ",".join([c.tell(depth - 1) for c in self.children]) if depth > 0 else str(len(self.children))
        grid = sum([sum(row, 0.0) for row in self.grid], 0.0)
        rows = ",".join([f"{r.key + 0}{r.text.upper()}" for r in self.late.rows])
        return (f"{self.name.upper()} {up} [{down}] {sum(self.sizes)} {grid:.6g} {self.at.x * 1.0:.6g} {self.at.y * 1.0:.6g} "
                f"{self.pair[0] + 0} {self.pair[1].upper()} {self.late.a + 0} {self.late.b.upper()} {rows} {self.any is None}")


class Group(NamedTuple):
    sizes: list[int]
    of: Any


class Watch:
    """A key whose hash reads the objects that it reaches"""

    def __init__(self) -> None:
        self.seen: Any = None
        self.group = Group([1, 2], None)

    def __hash__(self) -> int:
        n = sum(self.group.sizes)
        for x in (self.seen, self.group.of):
            if isinstance(x, list):
                for y in x:
                    if isinstance(y, Node):
                        n += len(y.name) + len(y.late.b)
        return n % 3

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Watch) and hash(self) == hash(other) and self.group.sizes == other.group.sizes


def tell(x: Any) -> str:
    if isinstance(x, Watch):
        return f"{hash(x)} {sum(x.group.sizes)}"
    if isinstance(x, Node):
        return x.tell(3)
    if isinstance(x, Late):
        return f"{x.a + 0} {x.b.upper()} {len(x.rows)}"
    if isinstance(x, Key):
        return f"{x.name.upper()} {x.at.x * 1.0:.6g} {x.at.y * 1.0:.6g}"
    return "?"
