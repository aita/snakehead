# SPDX-License-Identifier: MIT
"""For tests/checker_parts_test.py: what the test programs have little of. Classes that nearly conform to a Protocol, and
constants of many types, which a job may read or not."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum
from typing import ClassVar, Final, Literal, Protocol, TypeAlias


class Color(Enum):
    RED = 1


class Shape(Protocol):
    name: str

    def area(self, by: int) -> float: ...

    def twin(self) -> Base: ...


class Base:
    pass


class Derived(Base):
    pass


class Square:
    def __init__(self) -> None:
        self.name = "square"

    def area(self, by: int) -> float:
        return by * 1.5

    def twin(self) -> Derived:
        return Derived()


class WrongField:
    def __init__(self) -> None:
        self.name = 1

    def area(self, by: int) -> float:
        return by * 1.5

    def twin(self) -> Base:
        return Base()


class ClassName:
    name: str = "class"

    def __init__(self, own: bool) -> None:
        if own:
            self.name = "own"

    def area(self, by: int) -> float:
        return by * 1.5

    def twin(self) -> Base:
        return Base()


class WrongResult:
    def __init__(self) -> None:
        self.name = "result"

    def area(self, by: int) -> float:
        return by * 1.5

    def twin(self) -> int:
        return 1


class WrongParameters:
    def __init__(self) -> None:
        self.name = "parameters"

    def area(self, by: float, more: list[int]) -> float:
        return by + len(more)

    def twin(self) -> Base:
        return Base()


class NoMethod:
    def __init__(self) -> None:
        self.name = "none"


class NoField:
    pass


@dataclass(frozen=True)
class Point:
    x: int
    y: int


@dataclass
class Box[T]:
    item: T
    items: list[T]

    def put(self, x: T) -> Box[T]:
        return Box(x, [self.item])


class Numbers:
    limits: ClassVar[list[int]] = [1, 2]

    def limit(self) -> int:
        return self.limits[0]


Kind: TypeAlias = Literal["a", "b"]

PAIR: Final = (1, "a")
PLACES: Final = (Point(1, 2), Point(3, 4))
POINT: Final = Point(1, 2)
KINDS: Final[tuple[Kind, ...]] = ("a", "b")
FROZEN: Final = frozenset([1, 2])
LISTS: Final = ([1], 2)
LIST: Final = [1, 2]
OBJECT: Final = Base()
COLOR: Final = Color.RED
NOTHING: Final = NoField()


def pair() -> str:
    return PAIR[1]


def places() -> int:
    return PLACES[0].x


def point() -> Point:
    return POINT


def kinds() -> int:
    return len(KINDS)


def frozen() -> int:
    return len(FROZEN)


def lists() -> int:
    return len(LISTS[0])


def a_list() -> int:
    return LIST[0]


def an_object() -> bool:
    return isinstance(OBJECT, Derived)


def color() -> Color:
    return COLOR


def through() -> int:
    return inner()


def inner() -> int:
    return a_list()


def shown(s: Shape) -> str:
    return f"{s.name} {s.area(2)}"


def drawn(f: Callable[[Shape], str], s: Shape) -> str:
    return f(s)


def main() -> None:
    print(shown(Square()), Numbers().limit(), Box("a", []).put("b"))
    print(ClassName(True).name, WrongField().name, WrongResult().twin(), WrongParameters().area(1.0, []), NoMethod().name, NOTHING is NOTHING)
    print(pair(), places(), point(), kinds(), frozen(), lists(), a_list(), an_object(), color(), through())
    s: Shape = Square()
    print(drawn(shown, s))


if __name__ == "__main__":
    main()
