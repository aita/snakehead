# SPDX-License-Identifier: MIT
# Descriptors in typed code (Syntax.Typed_descriptors): with and without overloads for None, of a generic class, one below another, told their
# names, as a method's decorator
from __future__ import annotations

from collections.abc import Callable
from typing import Any, Generic, TypeVar, overload

T = TypeVar("T")


class Bounded:
    """One whose class has no overloads: the same type for an object and for its class"""

    def __init__(self, low: int) -> None:
        self.low = low
        self.name = ""

    def __set_name__(self, owner: type[Any], name: str) -> None:
        self.name = name

    def __get__(self, obj: Box | None, owner: type[Box] | None = None) -> int:
        if obj is None:
            return -1
        return obj.raw

    def __set__(self, obj: Box, value: int) -> None:
        if value < self.low:
            raise ValueError(f"{self.name}: {value}")
        obj.raw = value


class Box:
    width = Bounded(2)

    def __init__(self, n: int) -> None:
        self.raw = 0
        self.width = n


class Sub(Box):
    pass


class Field(Generic[T]):
    def __init__(self, default: T) -> None:
        self.default = default
        self.values: dict[int, T] = {}

    @overload
    def __get__(self, obj: None, owner: type[Any]) -> Field[T]: ...
    @overload
    def __get__(self, obj: Model, owner: type[Any]) -> T: ...
    def __get__(self, obj: Model | None, owner: type[Any]) -> Field[T] | T:
        if obj is None:
            return self
        return self.values.get(obj.key, self.default)

    def __set__(self, obj: Model, value: T) -> None:
        self.values[obj.key] = value


class Model:
    count = Field[int](3)
    title: Field[str] = Field("none")
    rate = Field(0.5)

    def __init__(self, key: int) -> None:
        self.key = key


class Positive(Bounded):
    def __init__(self) -> None:
        super().__init__(1)

    def __set__(self, obj: Box, value: int) -> None:
        print("set", value)
        super().__set__(obj, value)


class Other(Box):
    height = Positive()


class Twice:
    def __get__(self, obj: Box, owner: type[Any]) -> int:
        return obj.raw * 2


class Reads(Box):
    twice = Twice()


def total(b: Box, n: int) -> int:
    t = 0
    for _ in range(n):
        t += b.width
    return t


b = Sub(3)
b.width += 2
print(b.width, Box.width, Sub.width, total(b, 10))
try:
    b.width = 1
except ValueError as e:
    print(e)
m, n = Model(1), Model(2)
m.count += 1
m.title = m.title.upper() + "!"
print(m.count, n.count, m.title, n.title, m.rate + 1, Model.count.default, Model.title.default.upper())
o = Other(5)
o.height = 7
print(o.height, o.width, Other.height, Reads(4).twice)


class cached(Generic[T]):
    """computed once for each object"""

    def __init__(self, func: Callable[[Any], T]) -> None:
        self.func = func
        self.held: dict[int, T] = {}
    @overload
    def __get__(self, obj: None, owner: type[Any]) -> cached[T]: ...
    @overload
    def __get__(self, obj: Doc, owner: type[Any]) -> T: ...
    def __get__(self, obj: Doc | None, owner: type[Any]) -> cached[T] | T:
        if obj is None:
            return self
        if obj.key not in self.held:
            self.held[obj.key] = self.func(obj)
        return self.held[obj.key]


class Doc:

    def __init__(self, key: int) -> None:
        self.key = key

    @cached
    def name(self) -> str:
        print("computed", self.key)
        return f"p{self.key}"

    @cached
    def twice(self) -> int:
        return self.key * 2


p = Doc(3)
print(p.name.upper(), p.name, p.twice + 1, Doc.name.held, Doc(4).name)


class Told:
    """no descriptor, but told its name"""

    def __init__(self) -> None:
        self.name = ""

    def __set_name__(self, owner: type[Any], name: str) -> None:
        self.name = owner.__name__ + "." + name


class Tells:
    one = Told()
    two = Told()


print(Tells.one.name, Tells().two.name)
b.width = -5
