# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dicts and sets of dynamic code that typed code takes: where it only reads one, where it keeps one, and where it changes one,
both have one object, as in CPython."""
from __future__ import annotations


class Names:
    def __init__(self, names: dict[str, int], tags: set[int]) -> None:
        self.names = names
        self.tags = tags

    def add(self, name: str, n: int) -> None:
        self.names[name] = n
        self.tags.add(n)

    def total(self) -> int:
        return sum(self.names.values()) + sum(sorted(self.tags))


def total(d: dict[str, int]) -> int:
    n = 0
    for k in d:
        n += d[k]
    return n


def order(s: set[int]) -> str:
    return str(s)


def order_strs(s: set[str]) -> str:
    return str(s)


def fill(d: dict[str, int], n: int) -> None:
    for i in range(n):
        d["k" + str(i)] = i


def drop(d: dict[str, int], k: str) -> None:
    del d[k]


def grow(s: set[int], n: int) -> None:
    for i in range(n):
        s.add(i * 7)


def mean(d: dict[str, float]) -> float:
    return sum(d.values(), 0.0) / len(d)


def longest(d: dict[str, list[int]]) -> int:
    return max(len(v) for v in d.values())


def corner(d: dict[tuple[int, int], str]) -> str:
    return d[(0, 0)] + d.get((9, 9), "-")


def depth(d: dict[str, dict[str, int]]) -> int:
    return sum(len(v) for v in d.values())


def maybe(d: dict[str, int] | None) -> int:
    return -1 if d is None else len(d)


def frozen(s: frozenset[int]) -> int:
    return len(s)


def given_back(d: dict[str, int]) -> dict[str, int]:
    return d


def failed(f, *args):
    try:
        return f(*args)
    except KeyError as e:
        return "KeyError " + str(e)


def main():
    d = {"a": 1, "b": 2}
    print(total(d), d, total({"x": 5}), total({}), total(dict(q=3)))
    print(mean({"a": 1.5, "b": 2.5}), mean({"a": 1, "b": 2.0}), longest({"a": [1, 2], "b": []}), corner({(0, 0): "o"}), depth({"a": {"b": 1}, "c": {}}), maybe(None), maybe(d), frozen(frozenset({1, 2})))
    d["c"] = 3   # (it was only read)
    print(d, total(d))
    # the order of a set, that of one that lost some, and of one that grew
    s = {33, 1, 9, 17, 65}
    print(order(s), list(s), order(s) == str(s))
    s.discard(9)
    s.discard(1)
    s.add(41)
    print(order(s), list(s), order(s) == str(s), order(set()))
    t = set("snakehead") | {"zz", "y"}
    print(order_strs(t) == str(t))
    # changed by typed code
    e = {"a": 1, "x": 0, "b": 2}
    same = e
    keys = e.keys()
    del e["x"]
    steps = iter(e)
    first = next(steps)
    fill(e, 2)
    print(e, same is e, same, list(keys), len(e), "k1" in e, e["k0"], first)
    try:
        next(steps)
    except RuntimeError as x:
        print(x)
    drop(e, "a")
    print(e, failed(drop, e, "a"), e.get("a"), e == {"b": 2, "k0": 0, "k1": 1}, total(e))
    grow(s, 3)
    print(sorted(s), len(s), 14 in s)
    # given back
    g = {"a": 1}
    print(given_back(g) is g, given_back(g))
    # an iterator that is under way while typed code takes the dict
    h = {"a": 1, "b": 2, "c": 3, "d": 4}
    del h["a"]
    out = []
    for k in h:
        out.append((k, given_back(h)[k]))
    print(out, [k for k in reversed(h)])
    u = {1, 2, 3}
    v = {"n": 1}
    n = Names(v, u)
    n.add("m", 40)
    print(u, v, n.names is v, n.tags is u, n.total())
    walk = iter(u)
    print(next(walk) in n.tags, sorted(walk)[-1])


if __name__ == "__main__":
    main()
