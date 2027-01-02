# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An IntEnum's or a StrEnum's member beside an object with a reflected operator: that gets the member, not its value.
import functools
import operator
from enum import IntEnum, StrEnum


class SE(StrEnum):
    A = "x"


class IE(IntEnum):
    A = 2


class Own:
    def __init__(self, x):
        self.x = x

    def __radd__(self, o):
        return Own(o)

    def __rmul__(self, o):
        return Own((o,))


for e in (SE.A, IE.A):
    print(repr((e + Own(1)).x), repr((e * Own(1)).x), repr(operator.add(e, Own(1)).x))
    print(repr(functools.reduce(operator.mul, [e, Own(1)]).x))
print(SE.A + "y", SE.A * 2, 2 * SE.A, SE.A + SE.A, IE.A * 3, IE.A * IE.A, IE.A * "ab", IE.A * [1], SE.A * IE.A, IE.A * 1.5)
for f in (lambda: SE.A + 1, lambda: SE.A + None, lambda: SE.A * "a", lambda: IE.A * None):
    try:
        print(f())
    except TypeError as e:
        print(e)
