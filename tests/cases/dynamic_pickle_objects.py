# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""pickle of objects, typed containers and sets, whose streams the runtime writes at once: the bytes are CPython's, and what it
leaves to pickle.py (a NamedTuple, an attribute of no field, a class in a function) is written or refused as before."""

import dataclasses
import pickle
from typing import Any, NamedTuple


@dataclasses.dataclass
class Point:
    x: int
    y: float
    name: str = "p"
    tags: list[str] = dataclasses.field(default_factory=list)
    more: dict[str, Any] = dataclasses.field(default_factory=dict)


@dataclasses.dataclass(frozen=True)
class Pair:
    a: object
    b: object


class Node:
    def __init__(self, value, next=None):
        self.value = value
        self.next = next


class Child(Node):
    def __init__(self, value):
        super().__init__(value)
        self.extra = {"held": value}


class Outer:
    class Inner:
        def __init__(self):
            self.name = "text"


class Empty:
    pass


class Named(NamedTuple):
    a: int
    b: str


@dataclasses.dataclass
class Table:
    ints: list[int]
    rows: list[list[int]]
    pairs: list[tuple[int, str]]
    table: dict[str, Any]


class Late:
    def __init__(self):
        self.a = 1

    def grow(self):
        self.b = 2
        return self


def show(what, value, load=True):
    for p in (4, 5):
        data = pickle.dumps(value, p)
        print(
            what,
            p,
            len(data),
            data if len(data) < 400 else hex(int.from_bytes(data, "big") % (2**61 - 1)),
        )
        assert not load or type(pickle.loads(data)) is type(value)


show("point", Point(1, 2.5))
show(
    "points",
    [Point(i, i / 2, f"p{i % 3}", ["t"] * (i % 4), {"k": i}) for i in range(30)],
)
show("many", [Point(i, 0.0) for i in range(3000)])
shared = [1, 2]
show("shared", [Pair(shared, shared), Pair(shared, "s"), Pair("t", "u")])
loop = Node(1)
loop.next = loop
show("loop", loop)
chain = None
for i in range(50):
    chain = Node(i, chain)
show("chain", chain)
show("child", [Child("text"), Child(None), Node((1, 2))])
show("nested", [Outer.Inner(), Outer(), Empty(), Outer.Inner()])
show("named", [Named(1, "x"), Named(2, "y")])
show("late", [Late(), Late().grow()])
show("types", [Point, Point(1, 1.0), Point])
show("strs", ["w", Point(1, 1.0), "v", "w"])


def typed():
    ints: list[int] = [1, 300, -5, 2**40, 2**80]
    show("ints", ints)
    held = Table(
        ints, [ints, [], ints, [7]], [(1, "k"), (2, "l")], {"m": ints, "o": ints}
    )
    show("table", held, False)
    show("all", (ints, 5, ints))
    big: list[float] = [i / 3 for i in range(2500)]
    show("big", big)
    show("numbered", {i: i * i for i in range(1000)})
    show("numbered", {i: i * i for i in range(2001)})
    show("one", [[5], {"k": 1}])
    show("pairs", [(1, "a"), (2, "b")])


typed()
show("set", [{7}, set(), frozenset({"q"}), frozenset(), {frozenset({3})}])
show("sets", [set(range(n)) for n in (999, 1000, 1001, 2000)])
show("frozen", frozenset(range(1200)))


def local():
    class Local:
        pass

    return Local()


for make in (local, lambda: [1, (x for x in "ab")]):
    try:
        print(pickle.dumps(make()))
    except (pickle.PicklingError, TypeError, AttributeError):
        print("refused")
