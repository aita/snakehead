# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Methods read off typed classes, abstract ones, exceptions and NamedTuples by dynamic code (C.m(o))."""

from abc import ABC, abstractmethod
from typing import NamedTuple

from shapes import Shape, Square, V, W


class A(ABC):
    @abstractmethod
    def f(self, k):
        return ("base", k)

    @staticmethod
    def s(k):
        return k


class B(A):
    def f(self, k):
        return ("b", A.f(self, k))


class E(Exception):
    def code(self, k):
        return (self.args, k)

    @classmethod
    def kind(cls):
        return cls.__name__


class T(NamedTuple):
    a: int

    def up(self, k):
        return self.a + k


def look(c, name, *args):
    return getattr(c, name)(*args)


print(look(A, "f", B(), 1), look(B, "f", B(), 2), look(A, "s", 3))
print(look(E, "code", E(1, 2), 3), look(E, "kind"), look(T, "up", T(1), 2))
print(
    look(Shape, "area", Square(3), 2),
    look(Square, "area", Square(3), 2),
    look(Square, "of", 4),
    look(Shape, "unit", 3),
)
print(look(V, "twice", V(4)), look(V, "zero"), look(V, "called", 2), look(W, "one"))
for c, name, args in ((Shape, "area", (1, 2)), (V, "twice", ())):
    try:
        print(look(c, name, *args))
    except (TypeError, AttributeError) as e:
        print("error")
