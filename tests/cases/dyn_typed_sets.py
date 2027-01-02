# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Typed sets, and typed dicts of keys that are no strs and no ints, in dynamic code: the rest of dyn_typed_dict_reads and
dyn_typed_dict_changes, whose dicts the register VM does not have there yet. These it has."""
from __future__ import annotations

import copy


class Shop:
    def __init__(self) -> None:
        self.tags: set[str] = {"t"}
        self.nums: set[int] = {5, 1, 9, 33}
        self.pairs: set[tuple[int, int]] = {(1, 2), (3, 4)}
        self.none: set[int] = set()
        self.frozen: frozenset[int] = frozenset({2, 4})
        self.places: dict[tuple[int, int], str] = {(0, 1): "p", (1, 0): "q"}

    def seen(self) -> str:
        return str(self.nums) + str(self.places)

    def grow(self) -> None:
        self.nums.add(100)
        self.places[(5, 5)] = "g"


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


def unpacked(d):
    first, *rest = d
    return first, rest


def merge(d, other):
    d |= other
    return d


def order(s: set[int]) -> str:
    return str(s)


def grow(s: set[int], n: int) -> None:
    for i in range(n):
        s.add(i * 7)


def corner(d: dict[tuple[int, int], str]) -> str:
    return d[(0, 0)] + d.get((9, 9), "-")


SET = [
    ("len", lambda s: len(s)), ("bool", lambda s: bool(s)), ("repr", lambda s: repr(s)), ("str", lambda s: f"{s}"), ("in 1", lambda s: 1 in s), ("in 5.0", lambda s: 5.0 in s),
    ("in str", lambda s: "t" in s), ("in tuple", lambda s: (1, 2) in s), ("in list", lambda s: [] in s), ("sorted", lambda s: sorted(s)), ("list", lambda s: list(s)), ("loop", loop),
    ("sum", lambda s: sum(s)), ("max", lambda s: max(s)), ("tuple", lambda s: tuple(s)), ("set", lambda s: set(s)), ("frozenset", lambda s: frozenset(s)), ("copy", lambda s: s.copy()),
    ("or", lambda s: s | {7}), ("or right", lambda s: {7} | s), ("and", lambda s: s & {1, 5}), ("and right", lambda s: {1, 5} & s), ("sub", lambda s: s - {1}), ("sub right", lambda s: {1, 7} - s),
    ("xor", lambda s: s ^ {1, 7}), ("xor right", lambda s: {1, 7} ^ s), ("union", lambda s: s.union([7], {8})), ("intersection", lambda s: s.intersection([1, 5])),
    ("difference", lambda s: s.difference([1])), ("symmetric", lambda s: s.symmetric_difference([1, 7])), ("isdisjoint", lambda s: s.isdisjoint([7])), ("isdisjoint set", lambda s: s.isdisjoint({1})),
    ("issubset", lambda s: s.issubset({1, 5, 9, 33, 2})), ("issuperset", lambda s: s.issuperset({1})), ("le", lambda s: s <= s), ("lt", lambda s: s < {1, 5, 9, 33, 2}), ("ge", lambda s: s >= {1}), ("gt", lambda s: s > set()),
    ("eq", lambda s: s == set(s)), ("eq right", lambda s: set(s) == s), ("ne", lambda s: s != {1}), ("eq list", lambda s: s == []), ("eq self", lambda s: s == s), ("within", lambda s: [s] == [set(s)]),
    ("isinstance", lambda s: isinstance(s, (set, frozenset))), ("type", lambda s: type(s).__name__), ("is", lambda s: s is s), ("call", lambda s: s()), ("add", lambda s: s + s), ("item", lambda s: s[0]),
    ("union of", lambda s: set().union(s)), ("comprehension", lambda s: {x for x in s}), ("display", lambda s: {*s}), ("enumerate", lambda s: list(enumerate(s))), ("deepcopy", lambda s: copy.deepcopy(s)),
    ("nothing", lambda s: s.nothing), ("reversed", lambda s: reversed(s)), ("fromkeys", lambda s: dict.fromkeys(s)), ("unpacked", unpacked), ("any", lambda s: any(s)),
]
NUMS = [
    ("add", lambda s: s.add(7)), ("add there", lambda s: s.add(5)), ("add 5.0", lambda s: s.add(5.0)), ("add list", lambda s: s.add([])), ("many", lambda s: [s.add(i * 5) for i in range(30)]),
    ("remove", lambda s: s.remove(9)), ("remove none", lambda s: s.remove(8)), ("remove list", lambda s: s.remove([])), ("discard", lambda s: s.discard(9)), ("discard none", lambda s: s.discard("x")),
    ("discard 1.0", lambda s: s.discard(1.0)), ("clear", lambda s: s.clear()), ("update", lambda s: s.update([1, 2], {40, 50})), ("update range", lambda s: s.update(range(3))), ("or", lambda s: merge(s, {2, 65})),
    ("and update", lambda s: s.intersection_update({1, 5, 6})), ("sub update", lambda s: s.difference_update({1, 5, 6})), ("xor update", lambda s: s.symmetric_difference_update({1, 5, 6})),
    ("remove, add", lambda s: (s.remove(1), s.remove(33), s.add(65), s.add(1))),
]


def main():
    shop = Shop()
    both("tags", shop.tags, {"t"}, SET)
    both("nums", shop.nums, {5, 1, 9, 33}, SET)
    both("pairs", shop.pairs, {(1, 2), (3, 4)}, SET)
    both("none", shop.none, set(), SET)
    both("frozen", shop.frozen, frozenset({2, 4}), SET + [("hash", lambda s: hash(s) == hash(frozenset({2, 4}))), ("as key", lambda s: {s: 1})])
    for op, f in NUMS:
        shop, own = Shop(), {5, 1, 9, 33}
        held = shop.nums
        one = result(f, held) + " " + repr(held)
        two = result(f, own) + " " + repr(own)
        print("changed", op, one if one == two else "differs: " + one + " and " + two, repr(held) in shop.seen(), shop.nums is held)
    s, places = shop.nums, shop.places
    shop.grow()
    print(100 in s, places[(5, 5)], len(places), (0, 1) in places, list(places), {**places} == places, places.pop((0, 1)), shop.seen())
    places[(7, 7)] = "n"
    print(shop.places is places, shop.seen(), corner({(0, 0): "o"}))
    s = {33, 1, 9, 17, 65}
    print(order(s) == str(s), order(s))
    s.discard(9)
    grow(s, 3)
    print(sorted(s), len(s), 14 in s, order(s) == str(s))


if __name__ == "__main__":
    main()
