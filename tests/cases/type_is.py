# SPDX-License-Identifier: MIT
# A result TypeIs[T] narrows the argument of a call in a condition: the call is the test itself where the body is that test and no
# more, and otherwise the test follows it (Check.told)
import enum
from dataclasses import dataclass
from typing import Any, TypeIs


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name


class Dog(Animal):
    def bark(self) -> str:
        return self.name + " barks"


class Color(enum.Enum):
    RED = 1
    BLUE = 2


def is_str(x: object) -> TypeIs[str]:
    """Whether x is a str"""
    return isinstance(x, str)


def is_number(x: object) -> TypeIs[int | float]:
    return isinstance(x, (int, float))


def is_short(x: object) -> TypeIs[str]:
    return isinstance(x, str) and len(x) < 4


def is_dog(a: Animal | None) -> TypeIs[Dog]:
    print("asked")
    return isinstance(a, Dog)


def is_nothing(x: object) -> TypeIs[None]:
    return x is None


def is_list(x: object) -> TypeIs[list[Any]]:
    return isinstance(x, list)


def is_color(x: Color | str) -> "TypeIs[Color]":
    return isinstance(x, Color)


class Reader:
    def __init__(self, v: int | str) -> None:
        self.v = v

    def is_text(self, x: object) -> TypeIs[str]:
        return isinstance(x, str)

    @staticmethod
    def is_int(x: object) -> TypeIs[int]:
        return isinstance(x, int)

    def shown(self) -> str:
        if self.is_text(self.v):
            return self.v.upper()
        return str(self.v + 1)


def union(x: int | str | None) -> str:
    if is_str(x):
        return x.upper()
    if is_nothing(x):
        return "nothing"
    return str(x + 1)


def object_(x: object) -> str:
    if is_str(x) and len(x) > 1:
        return x.lower()
    if is_list(x):
        return str(len(x))
    if is_number(x):
        return "number"
    return "other"


def animal(a: Animal | None) -> str:
    if not is_dog(a):
        return "no dog"
    return a.bark()


def color(c: Color | str) -> str:
    return c.name if is_color(c) else c


def short(x: int | str) -> str:
    return x + "!" if is_short(x) else "long or int"


@dataclass(frozen=True)
class V:
    n: int


@dataclass(frozen=True)
class W:
    s: str


def is_v(x: V | W) -> TypeIs[V]:
    return isinstance(x, V)


def big(x: V | W) -> TypeIs[V]:
    return isinstance(x, V) and x.n > 0


def of_values(x: V | W) -> str:
    if is_v(x):
        return str(x.n)
    return x.s


def of_big(x: V | W) -> str:
    return str(x.n) if big(x) else "w"


def main() -> None:
    print(of_values(V(1)), of_values(W("a")), of_big(V(2)), of_big(W("b")), is_v(V(3)))
    print(union("a"), union(4), union(None))
    print(object_("ABC"), object_("a"), object_([1, 2]), object_(3), object_(2.5), object_(None))
    print(animal(Dog("Rex")), animal(Animal("Tom")), animal(None))
    print(color(Color.RED), color("green"))
    print(Reader("abc").shown(), Reader(4).shown())
    xs: list[int | str] = [1, "a", 2, "b"]
    print([x + "." for x in xs if is_str(x)], [x + 1 for x in xs if not is_str(x)], [x for x in xs if Reader.is_int(x)])
    y: int | str = xs[1]
    b = is_str(y) and y == "a"
    print(b, is_str(y), short("abc"), short(1))
    i = 0
    v: int | str = "x"
    while is_str(v):
        i += 1
        v = v + "x" if i < 4 else i
    print(v)
    assert is_number(v)
    print(v, Reader.is_int(x=3))


main()
