# SPDX-License-Identifier: MIT
import dataclasses
from dataclasses import KW_ONLY, InitVar, dataclass, field

import derive_data_api as api


def attempt(f):
    try:
        print(f())
    except (TypeError, ValueError) as e:
        print(type(e).__name__, e)


@dataclass
class Circle(api.Shape):
    r: float
    label: str = "c"
    points: list = field(default_factory=list, repr=False)

    def area(self):
        return self.r * 3


@dataclass(order=True)
class Extra(api.Item):
    size: int = 3
    _: KW_ONLY
    note: str = "-"

    def total(self):
        return super().total() * self.size

    def __post_init__(self):
        self.made = self.name + str(self.size)


@dataclass
class More(Extra):
    price: float = 9.0
    depth: int = 0


class Under(More):
    pass


@dataclass(eq=False, repr=False)
class Plain(api.Item):
    hidden: int = field(default=4, init=False)


@dataclass
class Own:
    a: int = 1


@dataclass
class Kept:
    a: int
    _: KW_ONLY
    b: int
    scale: InitVar[int] = 1

    def __post_init__(self, scale):
        self.a = self.a * scale


@dataclass
class Called(api.Named):
    """Below a class that is no dataclass, whose __init__ is not called by the one written here."""
    x: int = 1

    def __post_init__(self):
        super().__init__("given")


class No(api.Same):
    def __eq__(self, other):
        print("no asked")
        return NotImplemented


class Yes(api.Same):
    def __eq__(self, other):
        print("yes asked")
        return True


def equal():
    b, n, y = api.Same(1), No(1), Yes(1)
    for p in (b, n, y):
        for q in (b, n, y):
            print(type(p).__name__, type(q).__name__, api.equal(p, q), api.unequal(p, q), p == q)


def inside():
    """Classes of a function, each time another."""
    class More(api.Shape):
        def area(self):
            return super().area() + 1

        def me(self):
            return __class__.__name__, __class__ is type(self)

    @dataclass
    class Data(api.Shape):
        a: int = 0

    return More, Data


def main():
    c = Circle(2.0)
    print(c, c == Circle(2.0), c != Circle(3.0), c.points, Circle(1, "x", [1]).points)
    api.show(c)
    e = Extra("a", 2.0, ["t"], 5, note="n")
    print(e, e.made, e.total(), Extra("a") < Extra("b"), e > e, e >= e)
    api.sold(e)
    print(api.same(Extra("a"), Extra("a")), api.same(Extra("a"), Extra("a", size=9)))
    m = More("m")
    print(m, m.made, isinstance(m, api.Item), Under("u", 1.0), Under("u") == More("u"))
    api.sold(m)
    p = Plain("p")
    print(p.hidden, p == Plain("p"), p == p)
    print(dataclasses.asdict(e), dataclasses.astuple(m), [f.name for f in dataclasses.fields(Under)], dataclasses.replace(e, size=1))
    print(dataclasses.asdict(Own()), Extra.size, Circle.label)
    attempt(lambda: Circle())
    attempt(lambda: Circle(1, 2, 3, 4))
    attempt(lambda: Circle(1, r=2))
    attempt(lambda: Circle(1, q=2))
    attempt(lambda: Extra("a", 1.0, [], 1, "n"))
    attempt(lambda: hash(c))
    print(Kept(1, b=2), Kept(1, b=2, scale=4), dataclasses.astuple(Kept(3, b=4)))
    print(Called(), Called().name, Called(2) == Called(2))
    equal()
    m, d = inside()
    n, e = inside()
    print(m().area(), m().me(), n().area(), n().me(), d(), d(3) == d(3), d(3) == e(3), e(2).kind)
