# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Hints of the collections' classes in dynamic code, a class of one's own from one, and a match over
an Enum that is exhaustive."""
from collections import Counter, defaultdict, OrderedDict
from enum import Enum
class C(Enum):
    A = 1
    B = 2
def f(ws: list[str]):
    c: Counter[str] = Counter()
    for w in ws: c[w] += 1
    return c
def d(ws: list[str]) -> dict[str, int]:
    g: defaultdict[str, list[int]] = defaultdict(list)
    for w in ws: g[w].append(1)
    return {k: len(v) for k, v in g.items()}
def g(c: C) -> str:
    match c:
        case C.A: return "a"
        case C.B: return "b"
class L(OrderedDict):
    def twice(self): return len(self) * 2
print(f(["a", "a", "b"]), d(["x", "x"]), g(C.A), g(C.B))
l = L()
l["a"] = 1
print(l.twice(), l["a"])
def h(o: OrderedDict[str, int]) -> int: return len(o)
import collections
def q(o: collections.Counter[str]) -> int: return len(o)
print(h(OrderedDict(a=1)), q(collections.Counter("aab")))
