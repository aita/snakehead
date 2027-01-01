# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A frozen dataclass hashes as the tuple of its fields; a hash of 64 bits is taken as it is, a longer one
# hashed; a dataclass with order=True compares as its fields do; a container held by its own element
from dataclasses import dataclass


@dataclass(order=True)
class Pair:
    x: int
    y: int = 2


@dataclass(frozen=True)
class Key:
    x: object


@dataclass
class Holder:
    x: object


class Fixed:
    def __init__(self, h):
        self.h = h

    def __hash__(self):
        return self.h


class Four:
    def __iter__(self):
        return iter([1, 2, 3, 4])


print(hash(Key(1)) == hash((1,)), {Key(1): 2}[Key(1)], [Key("q")])
print(hash(Fixed(2**61)) == 2**61, hash(Fixed(-(2**63))) == -(2**63), hash(Fixed(2**70)) == hash(2**70))
print(Pair(1) < Pair(2), Pair(1, 3) >= Pair(1, 2), Pair(1) == Pair(1), Pair(1) != Pair(2), Pair(1) <= Pair(1))
a = []
a.append(Holder(a))
print(a)
first, *rest, last = Four()
print(first, rest, last)
s = {1, 2}
t = s
s |= s
print(t, s | s)
try:
    print({Pair(1)})
except TypeError as e:
    print(e)
