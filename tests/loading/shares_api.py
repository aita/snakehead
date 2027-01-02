# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A module of dynamic code whose hints say the items of lists, which a loaded module imports (shares_app.py, plugins/shares.py)."""
from dataclasses import dataclass, field

type Row = list[str]
Rows = list[Row]
table: dict[str, Row] = {}
plain: list[int] = [1]
bare = {}
free = []
free.append([1])
known = [1]
known.append(2)


@dataclass
class Data:
    name: str
    xs: list[int] = field(default_factory=list)


class Store:
    kinds: list[str] = ["k"]
    loose = []

    def __init__(self, xs: list[int]) -> None:
        self.xs = xs
        self.rows: Rows = []
        self.by = {}
        self.by["a"] = [1]

    def add(self, row: Row) -> Row:
        self.rows.append(row)
        return row

    def many(self, rows: "list[Row]") -> None:
        self.rows = rows

    def total(self) -> int:
        n = 0
        for x in self.xs:
            n += x
        return n


store = Store([1])


def keep(xs: list[int], more: dict[str, list[int]] | None = None) -> list[int]:
    store.xs = xs
    if more is not None:
        store.by = more
    return xs


def later(xs: list[int]):
    for i in range(2):
        yield len(xs)
        xs.append(i)


def show() -> None:
    print("show", store.xs, store.rows, table, plain, Store.kinds, store.by)
    store.xs.append(1000)
    plain.append(1001)
    table["x"].append("end")
    print("show", store.xs, plain, table, Store.kinds)


def use(xs):
    xs.append(50)
    known.append(51)
    return xs


use([1])


class Hook:
    def __init__(self, log: list[str]) -> None:
        self.log = log

    def on(self, xs: list[int]) -> list[int]:
        self.log.append("base")
        return xs

    def fire(self, xs: list[int]) -> int:
        ys = self.on(xs)
        ys.append(len(xs))
        return len(xs)
