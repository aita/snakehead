"""Typed functions that take iterators."""
from __future__ import annotations

from collections.abc import Callable, Iterator


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n


class Square(Shape):
    pass


def total(xs: Iterator[int]) -> int:
    return sum(xs)


def maybe(xs: Iterator[int] | None = None) -> int:
    return -1 if xs is None else sum(xs)


def corners(shapes: Iterator[Shape]) -> int:
    return sum(s.n for s in shapes)


def texts(xs: Iterator[object]) -> str:
    return ",".join(x if isinstance(x, str) else "?" for x in xs)


def mapped(xs: list[int], f: Callable[[int], str]) -> list[str]:
    return list(map(f, xs))


def kept(xs: list[int], f: Callable[[int], bool]) -> list[int]:
    return list(filter(f, xs))


def numbers(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def halves() -> Iterator[float]:
    yield 0.5


def words() -> Iterator[str]:
    yield "a"


def squares() -> Iterator[Square]:
    yield Square(4)
