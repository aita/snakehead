"""Enums, a user exception, a generator, a generic function and @noalloc code, used from
another module."""
from collections.abc import Iterator
from enum import Enum, IntEnum
from typing import Final

from snakehead.pragma import noalloc

LIMIT: Final = 5


class Kind(Enum):
    FOOD = 1
    TOY = 2

    def label(self) -> str:
        return self.name.lower()


class Priority(IntEnum):
    LOW = 1
    HIGH = 3


class StockError(Exception):
    pass


class Stock:
    def __init__(self, kind: Kind, count: int) -> None:
        self.kind = kind
        self.count = count

    def take(self, n: int) -> int:
        if n > self.count:
            raise StockError()
        self.count -= n
        return self.count


def counts(stocks: list[Stock]) -> Iterator[int]:
    for s in stocks:
        yield s.count


def guarded(stocks: list[Stock]) -> Iterator[int]:
    """A yield inside try/finally: the finally runs when a loop in another module leaves early."""
    try:
        for s in stocks:
            yield s.count
    finally:
        print("guarded done")


def pick[T](xs: list[T], i: int) -> T:
    return xs[i % len(xs)]


@noalloc
def clamp(n: int) -> int:
    return min(n, LIMIT)
