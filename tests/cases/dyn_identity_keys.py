# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Objects as keys: by identity where their class has no __hash__ and no __eq__, else by those
from collections import namedtuple
from dataclasses import dataclass
from enum import Enum
from typing import NamedTuple


class Node:
    def __init__(self, n):
        self.n = n


class Leaf(Node):
    pass


class Same(Node):
    def __eq__(self, other):
        return isinstance(other, Node) and other.n == self.n

    def __hash__(self):
        return hash(self.n)


class Only(Node):
    def __eq__(self, other):
        return True


class Hashed(Node):
    def __hash__(self):
        return 7000003


class Pair(NamedTuple):
    a: object
    b: object


Loose = namedtuple("Loose", "a b")


@dataclass(frozen=True)
class Frozen:
    a: object


@dataclass
class Data:
    a: object


class Color(Enum):
    RED = 1


def use(xs):
    d = {}
    for i, x in enumerate(xs):
        try:
            d[x] = i
        except TypeError as e:
            print(type(x).__name__, "unhashable" in str(e))
    return d


a, b, c = Node(1), Node(1), Leaf(1)
d = use([a, b, c, a, Same(1000003), Same(1000003), Only(1), Hashed(5), Hashed(5), Pair(1, a), Pair(1, a), Loose(1, a), (1, a),
         Frozen(a), Frozen(a), Data(1), Color.RED, Color.RED, Node, Leaf, ValueError("x"), 1, "1", None, use, a.__init__])
print(len(d), d[a], d[b], d[c], d[Pair(1, a)], d[Frozen(a)], d[Color.RED], d[Same(1000003)])
print(Node(1) in d, d.get(Leaf(1), "no"), d.pop(b), b in d, a in d, len(d))
del d[c]
print(c in d, list(d)[0] is a, {**d}[a], dict(d) == d)
s = {a, b, a, c, Same(1000003), Same(1000003), Pair(2, 2), (2, 2)}
print(len(s), a in s, Node(1) in s, (2, 2) in s, len(s | {b, Leaf(1)}), len(s - {a}), len(s & set(d)))
print(hash(a) == hash(a), hash(Pair(1, 2)) == hash((1, 2)), {a: 1} == {b: 1}, {a: 1} == {a: 1})


def churn():
    kept = [Node(i) for i in range(300)]
    index = {k: k.n for k in kept}
    for i in range(30):
        more = {Node(j): j for j in range(200)}
        gone = set(more)
        assert all(k not in index for k in gone) and len(gone) == 200
        for k in kept[i::30]:
            del index[k]
            index[k] = k.n + 1000
    return sum(index[k] - k.n for k in kept), [k.n for k in index][:4], len(set(index) & set(kept))


print(churn())
