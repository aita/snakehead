# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Attributes set later on objects of a dynamic class below a typed one."""
from dataclasses import dataclass

from tb import T, use


class D(T):
    def __init__(self):
        self.a = 1


class D2(D):
    pass


@dataclass
class DC(T):
    k: int




for o in [D(), D2(), DC(3)]:
    o.extra = 5
    o.more = [1]
    print(o.extra, o.more, hasattr(o, "nope"), type(o).__name__, isinstance(o, T) and use(o))
d = DC(3)
d.extra = 1
print(d, d == DC(3), D().a, hasattr(D(), "extra"))


def call(o):
    return o.run(), o.go()


x = D2()
print(call(x))
x.run = lambda: "own"
print(call(x), call(D()), call(T()))
