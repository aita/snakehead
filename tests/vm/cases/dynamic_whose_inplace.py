# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The same changed in place: ints of two classes, a str, a float, and the object evaluated once."""


class Base:
    pass


class P(Base):
    def __init__(self):
        self.count = 1
        self.name_ = "p"
        self.rate = 1.5


class Q(Base):
    def __init__(self):
        self.count = 2


def f(h, by):
    h.count += by
    h.count *= 3
    h.count -= h.count // 2
    return h.count


def g(h):
    h.name_ += "x"
    h.rate /= 2
    h.rate += 1
    return h.name_, h.rate


class H:
    def __init__(self, h, fn):
        self.h = h
        self.fn = fn

    def go(self):
        return self.fn(self.h)

    def by(self):
        return f(self.h, 2)


def tries(f):
    try:
        return f()
    except (AttributeError, TypeError) as e:
        return type(e).__name__, str(e)


def once():
    print("once")
    return P()


for o in [P(), Q(), Base()]:
    print(tries(H(o, g).go), tries(H(o, g).by))


def side(h):
    h().count += 1


H(once, side).go()
