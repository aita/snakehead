# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A None that is written where a hint of dynamic code says another type: dataclasses, overrides, a property, nested functions, functions given.
from __future__ import annotations
from dataclasses import dataclass
from typing import Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


@dataclass
class D:
    a: int = None
    b: str = None
    c: P = None
    e: list[int] = None
    g: int = 3


class Base:
    def run(self, p: P = None) -> str:
        return "base" if p is None else "p"

    def get(self) -> int:
        return None


class Below(Base):
    def run(self, p: P = None) -> str:
        return super().run(p) + "!"

    def get(self) -> int:
        return 4


class Prop:
    def __init__(self) -> None:
        self._v: int = 0

    @property
    def v(self) -> int:
        return self._v

    @v.setter
    def v(self, v: int) -> None:
        self._v = v


print(D(), D(1), D(b=None, g=None))
for b in [Base(), Below()]:
    print(b.run(), b.run(None), b.run(P(1)), b.get())
p = Prop()
p.v = None
print(p.v)
p.v = 3
print(p.v + 1)


def outer(k: int = None) -> None:
    def inner(z: int = None) -> int:
        return 0 if z is None else z

    print(inner(), inner(k), inner(None), inner(7))


outer()
outer(2)


def cb(f: Callable[[int], int] = None) -> int:
    return -1 if f is None else f(None)


print(cb(), cb(None), cb(lambda q: 1 if q is None else 2))


def one(i: int) -> int:
    return 8 if i is None else i


print(cb(one))
