# SPDX-License-Identifier: MIT
# snakehead: mode=python
# `list`, `dict`, `set`, `tuple`, `frozenset`, `deque` as hints with no arguments: ones of Anys, or of the type that
# every use agrees on.
import collections
from collections import deque
from dataclasses import dataclass
from typing import ClassVar, NamedTuple


class Bag:
    items: list
    seen: dict

    def __init__(self, items: list) -> None:
        self.items = items
        self.seen = {}
        self.names: set = set()
        self.one: tuple = (1, "a")


@dataclass
class Row:
    cells: list
    by_name: dict
    where: tuple = (0, 0)


class Point(NamedTuple):
    at: tuple
    tags: list


class Shape:
    known: dict = {}
    weights: ClassVar[dict] = {"a": 1.0}
    order: list = [3, "b"]


def collect(*args: int) -> tuple:
    return args


def total(xs: list) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def pick(d: dict, k: str, q: deque, f: frozenset, t: tuple | None = None) -> list:
    return [d[k], q.popleft(), len(f), t]


def either(flag: bool) -> list:
    if flag:
        return [1, 2]
    return ["a", None]


def pairs(xs: list[tuple], more: dict[str, list]) -> tuple:
    return xs[0], more["a"]


def numbered(s: set, t: "tuple") -> dict:
    out: dict = {}
    for i, x in enumerate(sorted(s)):
        out[i] = x
    out["t"] = t
    return out


def never_called(xs: list, d: dict) -> list:
    return xs


b = Bag([1, "x", 2.5])
b.names.add("n")
b.names.add(3)
b.seen["a"] = 1
b.seen[2] = "two"
print(b.items, sorted(b.names, key=str), b.one, b.seen)
b.items = ["other"]
b.items.append(4)
print(b.items, total([1, 2, 3]))
print(pick({"a": 1}, "a", deque([1, 2]), frozenset([1])))
print(pick({"a": 1}, "a", collections.deque([1, 2]), frozenset({1}), (1, 2, 3)))
xs: list = []
xs.append(1)
xs.append("two")
print(xs, isinstance(xs, list), either(True), either(False))
r = Row([1, "b"], {1: "one", "k": 2})
r.cells.append(None)
print(r, Point((1, "p"), ["t", 5]))
print(pairs([(1, 2), ("a", None)], {"a": [1, "z"]}), numbered({3, 1, 2}, (1,)))


def shown(x: dict | int | None, y: list | str = "") -> str:
    if isinstance(x, dict):
        return "dict " + str(sorted(x)) + str(y)
    return repr(x) + repr(y)


print(shown({"a": 1}, [1, "b"]), shown(3), shown(None, "s"), shown({}, []))
Shape.known["k"] = 1
Shape().order.append(None)
print(Shape.known, Shape.weights, Shape().order, collect(1, 2))
print(r == Row([1, "b", None], {1: "one", "k": 2}), r != Row([1.0, "b", None], {True: "one", "k": 2}), r in [Row([], {}), r])
