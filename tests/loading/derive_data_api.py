# SPDX-License-Identifier: MIT
"""Classes that dataclasses of a loaded module derive from (plugins/derive_data.py)."""
from dataclasses import InitVar, dataclass, field


class Shape:
    kind = "shape"

    def area(self) -> float:
        return 0.0

    def __repr__(self) -> str:
        return "a shape"


@dataclass
class Item:
    name: str
    price: float = 1.0
    tags: list[str] = field(default_factory=list)

    def total(self) -> float:
        return self.price


class Named:
    def __init__(self, name: str = "none") -> None:
        self.name = name


def show(s: Shape) -> None:
    print("shown", s, s.kind, s.area())


def sold(i: Item) -> None:
    print("sold", i, i.name, i.price, i.tags, i.total(), i == Item("a", 2.0))


def same(a: Item, b: Item) -> bool:
    return a == b


@dataclass
class Counted:
    a: int = 1

    def __post_init__(self) -> None:
        self.a += 1


@dataclass(frozen=True)
class Fixed:
    a: int = 1


@dataclass
class Scaled:
    a: int
    by: InitVar[int] = 1


class Labelled(Item):
    pass


class Same:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Same) and self.n == other.n

    def __hash__(self) -> int:
        return self.n


def equal(a: Same, b: Same) -> bool:
    return a == b


def unequal(a: Same, b: Same) -> bool:
    return a != b
