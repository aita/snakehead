# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Copies of an object that was given an attribute that another class sets."""

import copy
from dataclasses import asdict, dataclass, replace


class Base:
    pass


class P(Base):
    def __init__(self):
        self.pad = "p"
        self.only = 5
        self.also = "a"


class Q(Base):
    def __init__(self):
        self.other = [1]


def use(d):
    x = d.only
    d.also = "set"
    return x, d.also


def show(d):
    try:
        print(use(d))
    except AttributeError as e:
        print("AttributeError", e)


q = Q()
show(P())
@dataclass
class R(Base):
    size: int
    label: str = "r"


q = Q()
r = R(3)
for o in (q, r, copy.copy(q), copy.deepcopy(r), replace(r, size=4)):
    show(o)
q.only = 7
r.only = 8
for o in (q, r, copy.copy(q), copy.deepcopy(q), copy.copy(r), copy.deepcopy(r)):
    show(o)
    print(o.also)
show(replace(r, size=5))
print(asdict(r), q.other)
