# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""namedtuple() and NamedTuple: the fields, the items and what an unpacking gives have types (Flow.made_tuple)."""
from collections import namedtuple
from typing import NamedTuple
P = namedtuple("P", ["x", "y"])
Q = namedtuple("Q", "name size kids", defaults=[None])
class C(NamedTuple):
    a: int
    b: float = 1.5
    def total(self):
        return self.a + self.b
def norm(q):
    return q.x * q.x + q.y
def split(q):
    x, y = q
    return x - y, q[0], q[1]
p = P(1, y=2)
print(p.x + p.y, p, norm(p), split(p))
qs = [Q("a", 1), Q("b", 2, [3])]
for q in qs:
    print(q.name, q.size + 1, q.kids)
n, s, k = qs[0]
print(n, s, k, C(1).total(), C(2, 3.5).b, len(p), p == P(1, 2), sorted([P(2, 1), P(1, 5)]))
mixed = [1, "a", None]
for m in mixed:
    print(m)


class Item:
    def __init__(self, v):
        self.v = v

    def __eq__(self, other):
        return self.v == other.v


pair = P(Item(1), Item("s"))
print(pair == P(Item(1), Item("s")), pair.x.v, [type(i).__name__ for i in pair], pair[1].v, pair[-1].v)


class Sub(P):
    def both(self):
        return [self.x, self.y]


print(Sub(1.5, b"z").both(), Sub(*[3, 4]).x)
