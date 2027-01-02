# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""raise x from y: both evaluated, then a class called and what is no exception refused, x first."""


class E(Exception):
    def __init__(self, a="d"):
        print("made", a)
        super().__init__(a)


def f(x):
    print("f", x)
    return x


def g(x, y):
    try:
        raise f(x) from f(y)
    except BaseException as e:
        print(type(e).__name__, e, repr(e.__cause__))


for x in (1, E("a"), None, KeyError("k")):
    for y in (2, None, E("b"), "s"):
        g(x, y)


def h(y):
    try:
        raise E("s") from f(y)
    except BaseException as e:
        print(type(e).__name__, e, repr(e.__cause__))


def k(y):
    try:
        raise E from f(y)
    except BaseException as e:
        print(type(e).__name__, e, repr(e.__cause__))


def m(x):
    try:
        raise f(x) from E
    except BaseException as e:
        print(type(e).__name__, e, repr(e.__cause__))


for y in (2, None, KeyError(1)):
    h(y)
    k(y)
    m(y)
