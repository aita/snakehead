# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""What a dict that typed code holds does not take from dynamic code: a TypeError, where CPython takes it and typed code would read
a value of another type than its hint says (docs/differences.md)."""
from __future__ import annotations

from collections.abc import Callable
from enum import Enum


class Kind(Enum):
    A = 1
    B = 2


class Shop:
    def __init__(self) -> None:
        self.words: dict[str, int] = {"a": 1}
        self.lists: dict[str, list[int]] = {"a": [1, 2]}
        self.kinds: dict[str, Kind] = {"x": Kind.A}
        self.pairs: dict[str, tuple[int, list[int]]] = {}
        self.deep: dict[str, dict[str, dict[str, int]]] = {}
        self.many: dict[str, list[dict[str, int]]] = {}
        self.maybe: dict[str, int | None] = {}
        self.rows: list[dict[str, int]] = [{}]
        self.flags: dict[str, bool] = {}
        self.owners: dict[str, Shop] = {}
        self.calls: dict[str, Callable[[dict[str, int]], int]] = {"own": len_of}
        self.sets: dict[str, set[int]] = {}

    def grow(self, k: str, n: int) -> None:
        self.lists[k].append(n)

    def grow_pair(self, k: str) -> None:
        self.pairs[k][1].append(9)

    def show(self) -> str:
        return str(self.lists)

    def kind(self, k: str) -> str:
        return self.kinds[k].name

    def dig(self) -> None:
        self.deep["d"]["e"]["h"] = 3
        for k, v in self.deep.items():
            v["new"] = {}

    def dig_many(self) -> None:
        self.many["m"][1]["y"] = 25
        self.many["m"].append({"last": 0})

    def count_none(self) -> int:
        return sum(1 for v in self.maybe.values() if v is None)

    def grow_rows(self) -> None:
        self.rows[1]["s"] = 3
        self.rows.append({"t": 4})

    def own_pair(self) -> None:
        self.pairs["o"] = (3, [1])

    def owner_words(self) -> str:
        self.owners["me"].words["o"] = 3
        return str(self.owners["me"].words)

    def call(self, k: str) -> int:
        return self.calls[k](self.words)

    def count(self) -> int:
        return len(self.words)

    def has(self, k: str) -> bool:
        return k in self.words

    def set_size(self, k: str) -> int:
        return len(self.sets[k])

    def view(self) -> str:
        ks = self.words.keys()
        self.words["new"] = 7
        t = str(ks) + str(len(ks)) + str("new" in ks) + str(self.words.items()) + str(list(self.words.values()))
        del self.words["new"]
        return t + str(ks)

    def same(self, d: dict[str, int]) -> bool:
        return self.words is d

    def add(self, k: str) -> None:
        self.words[k] = len(self.words)


def len_of(d: dict[str, int]) -> int:
    return len(d)


HELD: list[dict[str, float]] = []


def hold(d: dict[str, float]) -> None:
    HELD.append(d)


def table(n: int) -> dict[int, list[list[str]]]:
    return {i: [[str(i)]] for i in range(n)}


def total(d: dict[str, int]) -> int:
    return sum(d.values())


def widths(d: dict[str, float]) -> float:
    n = 0.0
    for v in d.values():
        n += v
    return n


def longest(d: dict[str, list[int]]) -> int:
    return max(len(v) for v in d.values())


def keep(s: Shop, d: dict[str, int]) -> dict[str, int]:
    s.words = d
    return s.words


def back(d: dict[str, int]) -> dict[str, int]:
    return d


def merge(d, other):
    d |= other


def update(d, other):
    d.update(other)


def wrong(x):
    out = {}
    out["x"] = x
    return out


def list_held_changed(s):
    xs = [1]
    s.lists["x"] = xs
    xs.append(3)
    return s.show(), xs


def default(s):
    s.lists.setdefault("n", [3])
    s.grow("n", 4)
    return s.lists["n"], s.lists.setdefault("n", None), s.lists.get("q"), s.lists.get("n")


def pairs(s):
    s.pairs["p"] = (1, [2])
    s.grow_pair("p")
    return s.pairs, s.pairs["p"] == (1, [2, 9])


def pairs_changed(s):
    s.pairs["p"] = (1, [2])
    s.pairs["p"][1].append(4)
    s.grow_pair("p")
    return s.pairs


def values_bad(s):
    s.words["b"] = "x"


def values_none(s):
    s.words["b"] = None


def values_int_flag(s):
    s.flags["b"] = 1
    return s.flags


def keys_bad(s):
    s.words[1] = 1


def list_bad(s):
    s.lists["b"] = ["x"]


def list_item_bad(s):
    s.lists["a"].append("x")
    return s.lists


def nested_bad(s):
    s.deep["d"] = {"e": {"f": "x"}}


def nested_bad_later(s):
    s.deep["d"] = {"e": {"f": 1}}
    s.deep["d"]["e"]["f"] = "x"


def update_bad(s):
    update(s.words, wrong("y"))


def merge_bad(s):
    merge(s.words, wrong("y"))


def take_two(s):
    d = {}
    keep(s, d)
    hold(d)


def main():
    for f in [list_held_changed, default, pairs, pairs_changed, values_bad, values_none, values_int_flag, keys_bad, list_bad, list_item_bad, nested_bad, nested_bad_later, update_bad, merge_bad, take_two]:
        try:
            print(f.__name__, f(Shop()))
        except TypeError as e:
            print(f.__name__, e)


if __name__ == "__main__":
    main()
