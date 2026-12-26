# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Dicts of the program that dynamic code reads and changes, by what they hold: lists, tuples, an Enum's members, objects, dicts,
sets, None. Both sides have one dict, and one list in it."""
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


def lists(s):
    s.lists["a"].append(5)
    s.lists["b"] = [7]
    s.grow("b", 8)
    return s.show(), s.lists["b"]


def enums(s):
    s.kinds["k"] = Kind.B
    return s.kinds, s.kind("k"), s.kinds["k"] is Kind.B


def own_pairs(s):
    s.own_pair()
    s.pairs["o"][1].append(4)
    s.grow_pair("o")
    return s.pairs, s.pairs["o"][1]


def deep(s):
    s.deep["d"] = {"e": {"f": 1}}
    s.deep["d"]["e"]["g"] = 2
    s.dig()
    return s.deep


def deep_held(s):
    inner = {"f": 1}
    s.deep["d"] = {"e": inner}
    inner["i"] = 5
    s.dig()
    return s.deep, inner


def maybe(s):
    s.maybe["none"] = None
    s.maybe["some"] = 3
    return s.maybe, s.count_none()


def views(s):
    return s.view(), list(s.lists.keys()), s.words == {"a": 1}, {"a": 1} == s.words, s.words.keys() == {"a"}


def reads(s):
    return total({"a": 1, "b": 2}), total(s.words), widths({"a": 1.0, "b": 2.5})


def kept(s):
    e = {"q": 1}
    r = keep(s, e)
    e["w"] = 2
    s.add("t")
    return id(r) == id(e), s.same(e), e, s.words, len(s.words)


def copies(s):
    c = s.words.copy()
    c["n"] = "no int"
    return {**s.words, "zz": None}, s.words | {"n": None}, dict(s.words), c, s.words


def walks(s):
    out = []
    s.add("b")
    for k, v in s.words.items():
        out.append((k, v))
    return out, sorted(s.words.items()), max(s.words, key=s.words.get), sum(s.words.values())


def values_bool(s):
    s.flags["b"] = True
    s.words["b"] = s.flags["b"]
    return s.flags, s.words["b"] + 1


def take_floats_fine(s):
    d = {"a": 1.5}
    hold(d)
    d["b"] = 2.0
    return d


def classes(s):
    s.owners["me"] = s
    return s.owners["me"] is s, s.owner_words(), len(s.owners)


def tables(s):
    t = table(3)
    t[9] = [["x"]]
    t[0][0].append("y")
    return t, len(t), sorted(t)


def strs(s):
    return "-".join(s.words), "%(a)s" % s.words, "{a}".format(**s.words), dict(**s.words)


def pops(s):
    s.add("b")
    a = s.words.pop("a"), s.words.pop("nope", None), s.words.popitem(), s.words
    s.words.clear()
    return a, s.words, s.count()


def dels(s):
    del s.words["a"]
    s.words["a"] = 2
    s.words["z"] = 1
    return s.words, s.count(), s.has("a"), s.has("q")


def frozen(s):
    s.sets["s"] = {1, 2}
    s.sets["s"].add(3)
    return sorted(s.sets["s"]), s.set_size("s")


def members(s):
    d = {"a": 1}
    return id(back(d)) == id(d), back(d)


def read_lists(s):
    d = {"a": [1, 2], "b": []}
    n = longest(d)
    d["a"].append(1)
    return n, longest(d), d


def main():
    for f in [lists, enums, own_pairs, deep, deep_held, maybe, views, reads, kept, copies, walks, values_bool, take_floats_fine, classes, tables, strs, pops, dels, frozen, members, read_lists]:
        try:
            print(f.__name__, f(Shop()))
        except TypeError as e:
            print(f.__name__, e)


if __name__ == "__main__":
    main()
