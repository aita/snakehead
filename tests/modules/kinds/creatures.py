"""The base classes of the kinds program, and a subclass of its own; the program's first
module derives more from them."""
from dataclasses import dataclass
from typing import ClassVar, NamedTuple


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def sound(self) -> str:
        return "..."


class Dog(Animal):
    def __init__(self, name: str, tricks: int) -> None:
        super().__init__(name)
        self.tricks = tricks

    def sound(self) -> str:
        return "woof"


class Puppy(Dog):
    def __init__(self, name: str) -> None:
        super().__init__(name, 0)
        self.age_weeks = 8


@dataclass
class Tag:
    label: str
    KIND: ClassVar[int] = 4


@dataclass
class Badge(Tag):
    level: int = 1


class Spot(NamedTuple):
    x: int
    y: int


def tricks_of(a: Animal) -> int:
    # a downcast to a subclass of this module
    if isinstance(a, Dog):
        return a.tricks
    return -1


def kind(a: Animal) -> str:
    return type(a).__module__ + "." + type(a).__qualname__
