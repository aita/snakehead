"""`T | None` of a type parameter in a module that is loaded: where T holds None itself, its None is None."""
from __future__ import annotations

from typing import Any


def first[T](xs: list[T], d: T | None = None) -> T | None:
    for x in xs:
        return x
    return d


def has[T](xs: list[T]) -> bool:
    return first(xs) is not None


class Cell[T]:
    def __init__(self) -> None:
        self.held: T | None = None

    def put(self, x: T) -> bool:
        self.held = x
        return self.held is None


def tried(n: int) -> str:
    some: list[int | None] = [None, n]
    mixed: list[int | str] = ["s", n]
    cell: Cell[int | None] = Cell()
    return f"{first(some)} {has(some)} {has([n])} {first(mixed)} {first(mixed[:0])} {cell.put(None)} {cell.put(n)}"


def register(app: Any) -> int:
    return app.add("optionals", tried)
