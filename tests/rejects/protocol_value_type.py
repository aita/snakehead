# error: 15:21: type() of a Named value is not supported yet
from typing import Protocol


class Named(Protocol):
    name: str


class Box:
    def __init__(self, item: Named) -> None:
        self.item = item


def f(b: Box) -> str:
    return str(type(b.item))
