# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Loops over an Enum of dynamic code: statements, comprehensions, generators, inside its own method."""

from enum import Enum


class S(Enum):
    A = "a"
    B = "b"

    @classmethod
    def names(cls):
        return [m.name for m in cls]


def gen():
    for s in S:
        yield s.value


for s in S:
    if s is S.B:
        continue
    print(s, s.value)
else:
    print("end")
print([s.value for s in S], {s: s.name for s in S}, list(gen()), S.names())
print([(a.name, b.name) for a in S for b in S if a is not b], any(s is S.A for s in S))
