# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An attribute that one class of the program has, read and stored on objects of any kind: one of another class is given it, and others say AttributeError."""


class P:
    def __init__(self, v):
        self.v = v


class C:
    def __init__(self):
        self.pend = None
        self.num = 0

    def step(self, p):
        self.pend = p
        return self.num


class D:
    pass


class Holder:
    def __init__(self, o):
        self.o = o


def get(h):
    return h.o.pend


def put(h, p):
    h.o.pend = p


def bump(h):
    h.o.num += 1
    return h.o.num


hs = [Holder(C()), Holder(D()), Holder(3), Holder("s"), Holder(None), Holder([1])]
for h in hs:
    for what in (lambda: get(h), lambda: put(h, P(1)), lambda: get(h).v, lambda: bump(h), lambda: h.o.step(P(2)), lambda: get(h).v):
        try:
            print(what())
        except Exception as e:
            print(type(e).__name__, e)
