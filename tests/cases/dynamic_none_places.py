# SPDX-License-Identifier: MIT
# snakehead: mode=python
# None where a hint of dynamic code says another type, by the ways that are not a plain call: an item of a list, a dict or a tuple, a
# property, a type parameter, functions in a table, *args and **kwargs, an abstract method.
from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Callable, TypeVar


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def me(self) -> P:
        return self


def pick(i: int) -> P | None:
    return P(i) if i > 0 else None


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def listed(i: int) -> int:
    xs: list[int] = [1]
    xs.append(num(i))
    print(xs)
    xs[0] = num(i)
    ys: list[int] = [num(i), 2]
    print(xs, ys)
    return ys[0] + 1


tried(lambda: listed(3))
tried(lambda: listed(0))


class Held:
    def __init__(self) -> None:
        self.items: list[P] = []
        self.by: dict[str, P] = {}

    def put(self, p: P) -> None:
        self.items.append(p)
        self.by["a"] = p

    def first(self) -> P:
        return self.items[0]


held = Held()
held.put(pick(0))
tried(lambda: held.first() is None)
tried(lambda: held.by["a"] is None)
tried(lambda: held.first().n)


def total(xs: list[P]) -> int:
    return sum(p.n for p in xs)


tried(lambda: total(held.items))
held.items[0] = pick(3)
tried(lambda: total(held.items))


def paired(i: int) -> tuple[P, int]:
    return pick(i), num(i)


a, b = paired(0)
print(a, b)
both: tuple[int, str] = (num(0), "a")
print(both)
tried(lambda: paired(0)[0].n)


class R:
    def __init__(self) -> None:
        self._p: P = P(1)

    @property
    def p(self) -> P:
        return self._p

    @p.setter
    def p(self, v: P) -> None:
        self._p = v


r = R()
print(r.p.n)
r.p = pick(0)
print(r.p)
tried(lambda: r.p.n)
setattr(r, "p", pick(4))
print(r.p.n)

T = TypeVar("T")


def same(x: T) -> T:
    return x


def fst(xs: list[T]) -> T:
    return xs[0]


def app(f: Callable[[T], int], x: T) -> int:
    return f(x)


def get(p: P) -> int:
    return 7 if p is None else p.n


tried(lambda: same(pick(0)))
tried(lambda: fst([pick(0), P(1)]))
tried(lambda: app(get, pick(0)))
tried(lambda: app(get, pick(5)))


def either(p: P) -> str:
    return "a" if p is None else str(p.n)


def other(p: P) -> str:
    return "b" + str(p.n)


table = {"a": either, "b": other}
fs = [either, other]
for k in table:
    tried(lambda: table[k](pick(0)))
    tried(lambda: table[k](pick(2)))
for f in fs:
    tried(lambda: f(pick(0)))
args = (pick(0),)
tried(lambda: either(*args))
kw = {"p": pick(0)}
tried(lambda: either(**kw))


class A(ABC):
    @abstractmethod
    def f(self, p: P) -> int: ...
    def g(self) -> P:
        return P(0)


class B(A):
    def f(self, p: P) -> int:
        return p.n

    def g(self) -> P:
        return pick(0)


class C(B):
    def f(self, p: P) -> int:
        return 9 if p is None else super().f(p)

    def g(self) -> P:
        return super().g()


xs: list[A] = [B(), C()]
for x in xs:
    tried(lambda: x.f(pick(0)))
    tried(lambda: x.f(pick(1)))
    tried(lambda: x.g())
    tried(lambda: x.g().n)
