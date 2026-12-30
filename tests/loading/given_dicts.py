# SPDX-License-Identifier: MIT
"""Typed dicts that go to a loaded module and come from one (plugins/given_tables.py, given_wrong.py)."""
from dataclasses import dataclass, field


@dataclass
class Item:
    name: str
    price: float


prices: dict[str, float] = {"tea": 2.5}
groups: dict[str, list[str]] = {"a": ["x"]}


def total(d: dict[str, int]) -> int:
    return sum(d.values())


def names(d: dict[int, str]) -> str:
    return ",".join(f"{k}={v}" for k, v in d.items())


def counts(words: list[str]) -> dict[str, int]:
    d: dict[str, int] = {}
    for w in words:
        d[w] = d.get(w, 0) + 1
    return d


def by_id() -> dict[int, Item]:
    return {1: Item("tea", 2.5), 2: Item("jam", 4.0)}


class Store:
    def __init__(self) -> None:
        self.stock: dict[str, int] = {"tea": 3}
        self.tags: dict[str, list[str]] = {}
        self.items: dict[str, Item] = {}
        self.kept: dict[str, int] | None = None

    def keep(self, d: dict[str, int]) -> None:
        self.kept = d

    def bump(self) -> None:
        if self.kept is not None:
            for k in list(self.kept):
                self.kept[k] += 1

    def tag(self, more: dict[str, list[str]]) -> None:
        for k, v in more.items():
            self.tags.setdefault(k, []).extend(v)

    def take_tags(self, d: dict[str, list[str]]) -> None:
        self.tags = d
        self.tags["new"] = ["n"]

    def change_tags(self, d: dict[str, list[str]]) -> None:
        d["a"].append("typed")

    def show(self) -> None:
        print(self.stock, self.tags, self.kept, {k: v.price for k, v in self.items.items()})


def fill(d: dict[str, int]) -> None:
    d["filled"] = 1


def nested(d: dict[str, dict[str, int]]) -> int:
    return sum(sum(x.values()) for x in d.values())


def tabled() -> dict[str, dict[str, int]]:
    return {"p": {"q": 1}}


def show() -> None:
    print(prices, groups)
