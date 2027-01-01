# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An inner function of which the compiler makes a copy for each kind of argument, the copies using what they capture in different ways."""


def many(*a, **k):
    return "many", len(a), sorted(k)


class Other:
    def put(self, o, v):
        def inner(self):
            self.n = v

        inner(o)


class A:
    def m(self, x=1):
        return "A.m", x


class B:
    def __init__(self):
        self.n = many


def show(o):
    print(hasattr(o, "n"), o.n(5) if hasattr(o, "n") else None)


def known_a():
    o = A()
    show(o)
    Other().put(o, many)
    show(o)


def known_b():
    o = B()
    show(o)
    Other().put(o, lambda x: x)
    print(o.n(4))


known_a()
known_b()
