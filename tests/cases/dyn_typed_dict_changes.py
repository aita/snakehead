# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Typed dicts and sets that dynamic code changes: each operation on one that typed code holds, and on an equal one of dynamic
code. What it gives, what it leaves, and what typed code sees then are CPython's (`differs`: the two are not alike)."""
from __future__ import annotations


class Item:
    def __init__(self, n: int) -> None:
        self.n = n


class Shop:
    def __init__(self) -> None:
        self.words: dict[str, int] = {"a": 1, "b": 2, "c": 3}
        self.names: dict[int, str] = {3: "x", 1: "y", -1: "z"}
        self.costs: dict[str, float] = {"a": 1.5, "b": 2.0}
        self.lists: dict[str, list[int]] = {"a": [1, 2], "b": []}
        self.places: dict[tuple[int, int], str] = {(0, 1): "p", (1, 0): "q"}
        self.nested: dict[str, dict[str, int]] = {"a": {"b": 1}, "c": {}}
        self.items: dict[str, Item] = {"i": Item(1)}
        self.nums: set[int] = {5, 1, 9, 33}
        self.tags: set[str] = {"t"}

    def seen(self) -> str:
        return str(self.words) + str(self.names) + str(self.lists) + str(self.places) + str(self.nested) + str(self.nums)


def result(f, *args):
    try:
        x = f(*args)
        return type(x).__name__ + " " + repr(x)
    except Exception as e:
        return type(e).__name__ + ": " + str(e)


def put(d, k, v):
    d[k] = v


def take(d, k):
    del d[k]


def add(d, k, v):
    d[k] += v


def merge(d, other):
    d |= other
    return d


def while_walked(d, k, v):
    for x in d:
        d[k] = v


def twice(d):
    return d.setdefault("new", 5), d.setdefault("new", 6)


WORDS = [
    ("put", lambda d: put(d, "z", 9)), ("put there", lambda d: put(d, "a", 9)), ("add", lambda d: add(d, "a", 4)), ("add none", lambda d: add(d, "q", 4)),
    ("del", lambda d: take(d, "b")), ("del none", lambda d: take(d, "q")), ("del list", lambda d: take(d, [])), ("del int", lambda d: take(d, 1)),
    ("pop", lambda d: d.pop("a")), ("pop none", lambda d: d.pop("q")), ("pop default", lambda d: d.pop("q", None)), ("pop list", lambda d: d.pop([], 1)),
    ("popitem", lambda d: d.popitem()), ("clear", lambda d: d.clear()), ("setdefault", lambda d: d.setdefault("a", 9)), ("setdefault new", twice),
    ("update", lambda d: d.update({"a": 7, "n": 8})), ("update pairs", lambda d: d.update([("p", 1)])), ("update names", lambda d: d.update(k=4)), ("update bad", lambda d: d.update([(1, 2, 3)])),
    ("merge", lambda d: merge(d, {"m": 1})), ("merge pairs", lambda d: merge(d, [("m", 1)])), ("while walked", lambda d: while_walked(d, "w", 1)), ("walked same", lambda d: while_walked(d, "a", 1)),
    ("put list", lambda d: put(d, [], 1)), ("put, del, put", lambda d: (put(d, "z", 1), take(d, "a"), put(d, "a", 5))),
]
NAMES = [("put", lambda d: put(d, 7, "s")), ("put 1.0", lambda d: put(d, 1.0, "s")), ("del 1.0", lambda d: take(d, 1.0)), ("pop True", lambda d: d.pop(True)), ("popitem", lambda d: d.popitem())]


def both(name, get, plain, ops):
    for op, f in ops:
        shop, own = Shop(), plain()
        held = get(shop)
        one = result(f, held) + " " + repr(held)
        two = result(f, own) + " " + repr(own)
        print(name, op, one if one == two else "differs: " + one + " and " + two, repr(get(shop)) in shop.seen(), get(shop) is held)


def main():
    both("words", lambda s: s.words, lambda: {"a": 1, "b": 2, "c": 3}, WORDS)
    both("names", lambda s: s.names, lambda: {3: "x", 1: "y", -1: "z"}, NAMES)
    shop = Shop()
    shop.costs["c"] = 3.5
    shop.lists["c"] = [4]
    shop.lists["a"].append(3)
    shop.places[(2, 2)] = "r"
    shop.nested["a"]["z"] = 5
    shop.nested["n"] = {"q": 1}
    shop.nested["n"]["r"] = 2
    shop.items["j"] = Item(2)
    shop.tags |= {"u", "v"}
    print(shop.costs, shop.seen(), sorted(shop.tags), shop.items["j"].n)
    given = {"s": 1}
    shop.nested["given"] = given
    given["t"] = 2
    shop.nested["given"]["u"] = 3
    print(given, shop.nested["given"], shop.nested["given"] is given)
    # each as an attribute that is set
    words, nums = {"w": 1}, {1, 2}
    shop.words, shop.nums = words, nums
    words["x"] = 2
    nums.add(3)
    print(shop.seen(), shop.words is words, shop.nums is nums)


if __name__ == "__main__":
    main()
