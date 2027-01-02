# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An attribute and a method that only classes below a value's class have, read, stored and called on objects of each, and of the class itself."""


class Base:
    pass


class P(Base):
    def __init__(self):
        self.count = 1
        self.pend = None

    def step(self, x):
        self.count += x
        return self.count


class Q(Base):
    def __init__(self):
        self.count = 2


class R(Base):
    def __init__(self):
        self.other = "o"


class PP(P):
    def step(self, x):
        return -x


class H:
    def __init__(self, h, fn):
        self.h = h
        self.fn = fn

    def run(self):
        return self.fn(self.h)


def tries(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__, str(e)


def a(h):
    h.count = h.count + 1
    return h.count


def b(h):
    h.pend = h
    return h.pend is h, h.pend.count


def c(h):
    return h.step(3)


def d(h):
    h.other = "new"
    return h.other


for o in [P(), Q(), R(), PP(), Base()]:
    for fn in (a, b, c, d, a):
        print(type(o).__name__, tries(H(o, fn).run))
