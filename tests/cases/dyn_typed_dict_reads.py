# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Typed dicts and sets that dynamic code reads: each operation on one that typed code made and holds, and on an equal one of
dynamic code. Both are as CPython's; a line starts with `differs` where the two are not alike."""
from __future__ import annotations

import copy
from dataclasses import dataclass


@dataclass
class Item:
    name: str
    n: int


class Shop:
    def __init__(self) -> None:
        self.words: dict[str, int] = {"a": 1, "b": 2, "c": 3}
        self.names: dict[int, str] = {3: "x", 1: "y", -1: "z"}
        self.costs: dict[str, float] = {"a": 1.5, "b": 2.0}
        self.lists: dict[str, list[int]] = {"a": [1, 2], "b": []}
        self.places: dict[tuple[int, int], str] = {(0, 1): "p", (1, 0): "q"}
        self.nested: dict[str, dict[str, int]] = {"a": {"b": 1}, "c": {}}
        self.items: dict[str, Item] = {"i": Item("i", 1)}
        self.flags: dict[int, bool] = {1: True, 2: False}
        self.empty: dict[str, int] = {}
        self.nums: set[int] = {5, 1, 9, 33}

    def grow(self) -> None:
        self.words["new"] = 4
        self.nums.add(100)

    def same(self, d: dict[str, int]) -> bool:
        return self.words is d


def result(f, *args):
    try:
        x = f(*args)
        return type(x).__name__ + " " + repr(x)
    except Exception as e:
        return type(e).__name__ + ": " + str(e)


def both(name, typed, plain, ops):
    for op, f in ops:
        one = result(f, typed)
        two = result(f, plain)
        print(name, op, one if one == two else "differs: " + one + " and " + two)


def loop(d):
    out = []
    for k in d:
        out.append(k)
    return out


def changed_copy(d):
    c = d.copy()
    c["zz"] = None
    return len(d), len(c), "zz" in d


def updated(d):
    out = {"z": 0}
    out.update(d)
    return out


def spread(**kw):
    return kw


def unpacked(d):
    first, *rest = d
    return first, rest


def matched(d):
    match d:
        case {"a": x, **rest}:
            return x, rest
        case {}:
            return "a mapping"
    return "none"


def popped(d):
    c = dict(d)
    x = c.popitem()
    return x, c


DICT = [
    ("len", lambda d: len(d)), ("bool", lambda d: bool(d)), ("not", lambda d: not d),
    ("repr", lambda d: repr(d)), ("str", lambda d: str(d)), ("format", lambda d: f"{d}"), ("format!r", lambda d: f"{d!r:>40}"),
    ("percent", lambda d: "%s" % (d,)), ("in a", lambda d: "a" in d), ("in 1", lambda d: 1 in d), ("in 1.0", lambda d: 1.0 in d), ("in True", lambda d: True in d),
    ("not in", lambda d: "q" not in d), ("in tuple", lambda d: (0, 1) in d), ("in list", lambda d: [] in d),
    ("item a", lambda d: d["a"]), ("item 1", lambda d: d[1]), ("item 1.0", lambda d: d[1.0]), ("item None", lambda d: d[None]), ("item list", lambda d: d[[]]),
    ("item tuple", lambda d: d[(0, 1)]), ("get", lambda d: d.get("a")), ("get none", lambda d: d.get("nope")), ("get default", lambda d: d.get("nope", 7)),
    ("keys", lambda d: d.keys()), ("values", lambda d: d.values()), ("items", lambda d: d.items()),
    ("len keys", lambda d: len(d.keys())), ("in keys", lambda d: "a" in d.keys()), ("in values", lambda d: 1 in d.values()), ("in items", lambda d: ("a", 1) in d.items()),
    ("keys and", lambda d: sorted(d.keys() & {"a", 1})), ("keys or", lambda d: len(d.keys() | {"a", 1})), ("keys sub", lambda d: len(d.keys() - {"a"})), ("keys eq", lambda d: d.keys() == set(d)),
    ("list", lambda d: list(d)), ("tuple", lambda d: tuple(d)), ("set", lambda d: set(d) == set(list(d))), ("loop", loop), ("reversed", lambda d: list(reversed(d))),
    ("reversed items", lambda d: list(reversed(d.items()))), ("list items", lambda d: list(d.items())), ("iter", lambda d: next(iter(d))),
    ("sorted", lambda d: sorted(d)), ("max", lambda d: max(d)), ("sum", lambda d: sum(d.values())), ("any", lambda d: any(d)), ("all", lambda d: all(d.values())),
    ("enumerate", lambda d: list(enumerate(d))), ("zip", lambda d: list(zip(d, d.values()))), ("map", lambda d: list(map(repr, d))), ("filter", lambda d: list(filter(None, d))),
    ("comprehension", lambda d: {k: v for k, v in d.items()}), ("display", lambda d: {**d, "y": 0}), ("list display", lambda d: [*d]), ("dict", lambda d: dict(d)),
    ("copy", lambda d: d.copy()), ("changed copy", changed_copy), ("update", updated), ("or", lambda d: d | {"o": 1}), ("or right", lambda d: {"o": 1} | d),
    ("spread", lambda d: spread(**d)), ("join", lambda d: "-".join(d)), ("unpacked", unpacked), ("matched", matched), ("popped", popped),
    ("eq copy", lambda d: d == d.copy()), ("eq dict", lambda d: dict(d) == d), ("eq self", lambda d: d == d), ("ne", lambda d: d != {}), ("eq list", lambda d: d == []), ("lt", lambda d: d < d),
    ("eq within", lambda d: [d] == [dict(d)]), ("in a list", lambda d: d in [1, dict(d)]), ("index", lambda d: [0, d].index(d)), ("within", lambda d: (d, [d])),
    ("isinstance", lambda d: isinstance(d, dict)), ("isinstance set", lambda d: isinstance(d, (set, list))), ("type", lambda d: type(d) is dict), ("is", lambda d: d is d),
    ("hash", lambda d: hash(d)), ("as key", lambda d: {d: 1}), ("in set", lambda d: {1, d}), ("call", lambda d: d()), ("add", lambda d: d + d), ("neg", lambda d: -d), ("int", lambda d: int(d)),
    ("nothing", lambda d: d.nothing), ("get none args", lambda d: d.get()),
    ("copy.copy", lambda d: copy.copy(d)), ("copy.deepcopy", lambda d: copy.deepcopy(d)), ("mapping", lambda d: "%(a)s" % d), ("fromkeys", lambda d: dict.fromkeys(d, 0)),
    ("hasattr", lambda d: hasattr(d, "items")), ("callable", lambda d: callable(d)), ("extend", lambda d: [0] + list(d)), ("min items", lambda d: min(d.items())),
]


def main():
    shop = Shop()
    both("words", shop.words, {"a": 1, "b": 2, "c": 3}, DICT)
    both("names", shop.names, {3: "x", 1: "y", -1: "z"}, DICT)
    both("costs", shop.costs, {"a": 1.5, "b": 2.0}, DICT)
    both("lists", shop.lists, {"a": [1, 2], "b": []}, DICT)
    both("places", shop.places, {(0, 1): "p", (1, 0): "q"}, DICT)
    both("nested", shop.nested, {"a": {"b": 1}, "c": {}}, DICT)
    both("items", shop.items, {"i": Item("i", 1)}, DICT)
    both("flags", shop.flags, {1: True, 2: False}, DICT)
    both("empty", shop.empty, {}, DICT)
    # the same one each time, and the program's changes are seen
    d, s = shop.words, shop.nums
    print(shop.words is d, shop.nums is s, shop.same(d), id(shop.words) == id(d), d is shop.empty)
    keys, items, steps = d.keys(), d.items(), iter(d)
    next(steps)
    shop.grow()
    print(len(d), d["new"], list(keys), list(items)[-1], 100 in s, len(s))
    print(result(lambda: next(steps)))
    each = iter(s)
    print(result(lambda: [shop.nums, next(each)][1] in s))
    # what it holds is the program's too
    shop.lists["a"].append(3)
    print(shop.lists, shop.nested["a"], shop.nested["a"] is shop.nested["a"], shop.items["i"] is shop.items["i"], shop.items["i"].n)


if __name__ == "__main__":
    main()
