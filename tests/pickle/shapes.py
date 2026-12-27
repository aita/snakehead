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


def tell(x: Any) -> str:
    if isinstance(x, Node):
        return x.tell(3)
    if isinstance(x, Late):
        return f"{x.a + 0} {x.b.upper()} {len(x.rows)}"
    if isinstance(x, Key):
        return f"{x.name.upper()} {x.at.x * 1.0:.6g} {x.at.y * 1.0:.6g}"
    return "?"


def made() -> list[Any]:
    root = Node("root")
    child = Node("child")
    child.parent = root
    child.any = root
    root.children.append(child)
    root.late.rows.append(Row(7, "seven"))
    keys: Any = {Key("k", Vec(1.0, 2.0)): 1, Key("l", Vec(1.0, 3.0)): [Late(4, "four")]}
    return [root, child, Late(1), Key("k", Vec(0.5, 1.5)), [Late(1), Late(1)], keys, Row(1, "one"), Vec]
