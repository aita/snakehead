# error: 15:20: getattr(x, "age") of a Named value: Named has no member age
from typing import Protocol


class Named(Protocol):
    name: str


class Box:
    def __init__(self, item: Named) -> None:
        self.item = item


def f(b: Box) -> int:
    return getattr(b.item, "age")
