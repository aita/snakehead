# error: 20:23: isinstance() of a Named value is not supported yet
from typing import Protocol


class Named(Protocol):
    name: str


class Dog:
    def __init__(self, name: str) -> None:
        self.name = name


class Box:
    def __init__(self, item: Named) -> None:
        self.item = item


def f(b: Box) -> bool:
    return isinstance(b.item, Dog)
