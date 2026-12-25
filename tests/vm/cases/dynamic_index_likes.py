# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An index or an operand that is a member of an Enum or an object with __index__, and a NamedTuple's own methods
from enum import IntEnum, StrEnum
from typing import NamedTuple


class S(StrEnum):
    A = "ab"


class I(IntEnum):
    ONE = 1


class P(NamedTuple):
    x: int
    y: int


class Q(NamedTuple):
    x: int
    y: int

    def __getitem__(self, i):
        return ("own", i)

    def __contains__(self, v):
        return v == 99


class X:
    def __index__(self):
        return 1


def get(a, b):
    return a[b]


def has(a, b):
    return b in a


def idx(a, b):
    return a.index(b)


def cnt(a, b):
    return a.count(b)


def eq(a, b):
    return a == b


def t(f, *args):
    try:
        print(f(*args))
    except Exception as e:
        print(type(e).__name__, e)


def main():
    r = range(5)
    a = S.A
    i = I.ONE
    p = P(1, 2)
    q = Q(1, 2)
    x = X()
    t(get, r, a)
    t(get, r, "ab")
    t(has, "xabc", a)
    t(has, "xabc", "ab")
    t(get, p, i)
    t(get, p, x)
    t(get, q, 0)
    t(has, q, 99)
    t(has, q, 1)
    t(get, "xyz", i)
    t(get, (1, 2), x)
    t(get, "xyz", x)
    t(get, b"xyz", a)


class E(NamedTuple):
    x: int
    y: int

    def __eq__(self, o):
        return True

    def __add__(self, o):
        return "added"

    def __mul__(self, o):
        return "times"

    def __hash__(self):
        return 3


def add(a, b):
    return a + b


def mul(a, b):
    return a * b


def lt(a, b):
    return (a < b, a > b)


def many(e):
    return len(e), list(e), bool(e), [x for x in e]


def unpack(e):
    a, b = e
    return a, b


t(many, E(1, 2))
t(unpack, E(1, 2))
t(add, E(1, 2), (3,))
t(mul, E(1, 2), 2)
t(eq, E(1, 2), 4)
t(many, P(1, 2))
t(add, P(1, 2), (3,))
t(get, E(1, 2), 1)
t(has, E(1, 2), 1)
t(get, [1, 2], S.A)
t(get, (1, 2), S.A)
t(get, {"ab": 4}, S.A)
main()
