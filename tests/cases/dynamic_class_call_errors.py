# SPDX-License-Identifier: MIT
# snakehead: mode=python
# CPython's TypeErrors of a class called as a value with wrong arguments: whose __init__ or __new__ they
# name, and which of several errors comes first
from typing import Any, NamedTuple
from dataclasses import dataclass


class A:
    def __init__(self, x, *, k=1):
        self.x = x


class B(A):
    pass


class C(B):
    def __init__(self, x, y=2):
        super().__init__(x)
        self.y = y


class D(C):
    z = 1


class E:
    pass


class F(E):
    def m(self):
        return 1


@dataclass
class G:
    a: int
    b: int = 2


@dataclass
class H(G):
    c: int = 3


class I(H):
    pass


class N(NamedTuple):
    a: int
    b: Any = 0


class X(ValueError):
    def __init__(self, a, b):
        super().__init__(a)
        self.b = b


class Y(X):
    pass


def main():
    for c in [A, B, C, D, E, F, G, H, I, N, X, Y]:
        for args in ((), (1,), (1, 2, 3, 4, 5)):
            for kw in ({}, {"zz": 1}, {"a": 5}, {"x": 5}, {"X": 1}):
                try:
                    c(*args, **kw)
                    print(c.__name__, args, kw, "ok")
                except TypeError as e:
                    print(c.__name__, args, kw, e)


main()
