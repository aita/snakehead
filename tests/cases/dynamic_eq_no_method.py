# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`==` and `!=` of objects of no known type: of two whose classes have no __eq__ it is `is`; a class that has
one, or inherits one, or gets one from @dataclass, is asked, from either side, as CPython asks."""
from dataclasses import dataclass


class Plain:
    def __init__(self, v):
        self.v = v


class Below(Plain):
    pass


class WithEq:
    def __init__(self, v):
        self.v = v

    def __eq__(self, other):
        return isinstance(other, WithEq) and self.v == other.v


class BelowEq(WithEq):
    pass


class Loud:
    def __eq__(self, other):
        print("Loud.__eq__")
        return True


class OnlyNe:
    def __ne__(self, other):
        return False


@dataclass
class Point:
    x: int
    y: int


class Failed(Exception):
    pass


def eq(a, b):
    return a == b


def ne(a, b):
    return a != b


def main():
    p, q, r = Plain(1), Plain(1), Below(1)
    w, x, y = WithEq(1), WithEq(1), BelowEq(1)
    loud = Loud()
    things = [p, q, r, w, x, y, loud, OnlyNe(), Point(1, 2), Point(1, 2), Failed("a"), Failed("a"), None, 1, "a"]
    for a in things:
        row = ""
        for b in things:
            row += ("1" if eq(a, b) else "0") + ("1" if ne(a, b) else "0") + " "
        print(row)
    print(eq(p, p), eq(p, q), ne(p, q), eq(p, r), eq(p, loud), eq(loud, p), [p, q].index(q), q in [p, r], p in [q, p])
    print([p, q, r].count(q), {1: p}[1] == p, (p, q) == (p, q), (p, q) == (q, p), [w] == [x], [p] == [q])


main()
