# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A typed function called through an Any with a function given as its Callable: a typed one, a value that holds it, a bound
# method, one without hints (which then has values of the hint's types, and gives one), a lambda, an object with __call__
from collections.abc import Callable


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x)) + 1


def join(f: Callable[[str, float], str], xs: list[str]) -> str:
    return ", ".join([f(x, 0.5) for x in xs])


def each(f: Callable[[int], None], n: int) -> None:
    f(n)
    f(n + 1)


def maybe(f: Callable[[list[int]], int] | None) -> int:
    return -1 if f is None else f([1, 2, 3])


def inc(n: int) -> int:
    return n + 1


def add(n):
    return n + 1


def total(xs):
    return sum(xs)


def text(n):
    return "x"


def fails(n):
    raise KeyError(n)


class A:
    def m(self, n: int) -> int:
        return n * 3


class Adder:
    def __init__(self, k):
        self.k = k

    def __call__(self, n):
        return n + self.k

    def by(self, n, m=5):
        return n * self.k + m


t = [twice, 1][0]
g = [inc, 2][0]
print(t(inc, 1), t(g, 1), t(A().m, 2))
print(twice(lambda n: n + 1, 5))
print(t(add, 1), t(lambda n: n * 2, 3), t(Adder(4), 1), t(Adder(4).by, 1), t(abs, -3))
print([join, 1][0](lambda s, x: s + str(x), ["a", "b"]))
seen = []
e = [each, 1][0]
e(seen.append, 4)
e(lambda n: seen.append(-n), 6)
print(seen)
m = [maybe, 1][0]
print(m(None), m(total), m(len))
try:
    print(t(text, 1))
except TypeError:
    print("TypeError")
try:
    t(fails, 9)
except KeyError as e:
    print("KeyError", e)
