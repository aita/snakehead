# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Attributes set on a dataclass's object after __init__, new ones and those its class has, and what leaves them out."""

import copy
from dataclasses import dataclass, field, fields, replace


@dataclass(order=True)
class L:
    h: int = 0
    kind = "k"
    level = 0


@dataclass
class M(L):
    z: str = "z"
    kind = "m"


class P:
    kind = "p"
    level = 0


def sets(o):
    before = o.kind, o.level
    o.zz = 6
    o.kind = o.kind + "!"
    o.level += 2
    return before, o.zz, o.kind, o.level, type(o).kind, type(o).level


for c in (L, M, P):
    print(sets(c()), c.kind, c().level, hasattr(c(), "zz"))


@dataclass
class G:
    h: int = 0
    xs: list[int] = field(default_factory=list)
    kind = "g"
    level = 0


def generated(o: G):
    sets(o)
    c = copy.copy(o)
    d = copy.deepcopy(o)
    r = replace(o, h=3)
    print(o, c.zz, d.kind, r.kind, hasattr(r, "zz"))
    print([x.name for x in fields(o)], o == type(o)(), c == o)


generated(G())
print(M(5), M(5) == M(5))


@dataclass
class A:
    a: int

    def __post_init__(self):
        self.b = self.a + 1
        self.cache = None

    def get(self):
        if self.cache is None:
            self.cache = {"v": self.a}
        return self.cache


def swap(o):
    o.other = o.b
    return o.other, hasattr(o, "b"), o.get(), o


print(swap(A(3)))


@dataclass(frozen=True)
class F:
    a: int = 1
    k = 2


def refused(o):
    for name in ("a", "b", "k"):
        try:
            setattr(o, name, 1)
        except AttributeError as e:
            print(type(e).__name__, e)
    print(o, o.k)


refused(F())
