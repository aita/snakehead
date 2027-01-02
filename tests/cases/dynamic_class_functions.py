# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method read from its class: a function that takes the object, C's own even for an object of a class below."""

from typing import NamedTuple


class A:
    def __init__(self, v):
        self.v = v

    def m(self):
        return self.v

    def add(self, k=1):
        return self.v + k

    def __len__(self):
        return self.v

    @staticmethod
    def s(x):
        return x * 2

    @property
    def p(self):
        return 1


class B(A):
    def m(self):
        return "b", A.m(self), A.add(self, k=5)


class C(B):
    pass


class I(NamedTuple):
    a: int = 0

    def twice(self):
        return self.a * 2


xs = [A(3), A(1), B(2)]
print(min(xs, key=A.m).v, A.add(xs[0]), A.add(xs[2], 4), B(7).m(), A.s(4))
print(max([I(1), I(5)], key=I.twice), I.twice(I(4)), A.m.__name__)


def reads(c, o):
    g = c.m
    out = [hasattr(c, n) for n in ("m", "__len__", "s", "zz", "v")]
    try:
        g()
    except TypeError as e:
        out.append(str(e))
    return (
        g(o),
        c.m(o),
        list(map(c.m, [o, o])),
        getattr(c, "__len__")(o),
        callable(g),
        getattr(c, "zz", None),
        out,
    )


for c, o in ((A, A(1)), (A, B(2)), (B, B(3)), (C, C(4))):
    print(reads(c, o))
table = {"m": B.m, "v": lambda o: o.v}
print([f(C(7)) for f in table.values()])
