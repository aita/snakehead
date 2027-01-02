# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Containers with a hint and without one, which a loaded module puts other things in (plugins/open_all.py)."""
from dataclasses import dataclass, field

registry = {}
names = ["a"]
pairs = []
seen = set()
count = 0
label = "x"
nested = {"a": [1]}
hinted: dict[str, int] = {}


def register(name: str, value: int) -> None:
    registry[name] = value
    pairs.append((name, value))
    seen.add(name)


class Store:
    kinds = []
    table = {"k": 1}

    def __init__(self) -> None:
        self.items = []
        self.by = {}
        self.n = 0

    def add(self, k: str, v: int) -> None:
        self.items.append(v)
        self.by[k] = v
        self.kinds.append(k)


store = Store()


def total(xs: list[int]) -> int:
    return len(xs)


def doubled(x: int) -> int:
    return x * 2


class Later:
    def __init__(self, n: int = None) -> None:
        self.n: int = n


def show() -> None:
    print(registry, names, pairs, len(seen), count, label, nested, hinted)
    print(store.items, store.by, store.kinds, Store.table, store.n)
    for k, v in registry.items():
        print(k, v)


@dataclass
class Row:
    cells: list[int] = field(default_factory=list)
    names: dict[str, int] = field(default_factory=dict)
    n: int = 0


row = Row([1])


def rows() -> str:
    return f"{row} {len(row.cells)}"
