# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A None that is written for hints of other kinds: an alias, a union, a tuple, an Enum, a type parameter, a generator, a coroutine, a NamedTuple.
from __future__ import annotations
from enum import Enum
from typing import Any, Callable, Iterator, Optional, TypeVar, Union, NamedTuple

T = TypeVar("T")
Alias = Optional[int]
Num = Union[int, float]


class Color(Enum):
    RED = 1


class NT(NamedTuple):
    a: int
    b: str = None


class A:
    def __init__(
        self,
        m: dict[str, int] = None,
        al: Alias = None,
        a: Any = None,
        o: object = None,
        u: Num = None,
        t: tuple[int, str] = None,
    ) -> None:
        self.m = {} if m is None else m
        self.al = al
        self.a = a
        self.o = o
        self.u = u
        self.t = t
        self.e: Color = None
        self.cb: Optional[Callable[[int], None]] = None

    def add(self, k: str = None, **more: int) -> A:
        if k is None:
            return self
        self.m[k] = more.get("v", None)
        return self


def first(xs: list[T], default: T = None) -> T:
    for x in xs:
        return x
    return default


def gen(n: int = None) -> Iterator[int]:
    yield None
    yield n


async def co(n: int = None) -> int:
    return None


a = A()
print(a.m, a.al, a.a, a.o, a.u, a.t, a.e, a.cb is None)
b = A({"x": 1}, 2, "q", 3, 1.5, (1, "z"))
print(b.m, b.al, b.a, b.o, b.u, b.t)
print(a.add().add("k", v=3).add("j").m)
print(first([]), first([1]), first([], 3), first(["a"], None))
print(list(gen()), list(gen(3)))
print(NT(1), NT(1, None))


def rec(n: int, acc: list[int] = None) -> list[int]:
    if acc is None:
        acc = []
    if n == 0:
        return acc
    acc.append(n)
    return rec(n - 1, acc)


print(rec(4))


def find(d: dict[str, int], k: str = None) -> int:
    for q in d:
        if q == k:
            return d[q]
    return None


print(find({"a": 1}), find({"a": 1}, "a"))
best: int = None
for v in [3, 1, 2]:
    if best is None or v < best:
        best = v
print(best, best + 1)


def upd() -> None:
    global best
    best = None


upd()
print(best)
x = None


def take(n: int) -> int:
    return 0 if n is None else n


print(take(x), take(n=x), take(n=None))
