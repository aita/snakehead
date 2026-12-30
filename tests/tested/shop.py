# SPDX-License-Identifier: MIT
"""A small shop."""
from collections.abc import Iterator
from dataclasses import dataclass


class ShopError(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code


@dataclass(frozen=True)
class Point:
    x: int
    y: int


@dataclass
class Item:
    name: str
    price: int


class Cart:
    def __init__(self) -> None:
        self.items: list[Item] = []
        self._secret = 3

    def add(self, item: Item) -> None:
        self.items.append(item)

    def total(self) -> int:
        return sum(_price(i) for i in self.items)

    def _hidden(self) -> int:
        return self._secret


RATE = 2


def _price(i: Item) -> int:
    return i.price * RATE


def _only_tests(n: int) -> int:
    return n + 1


def only_tests(n: int) -> int:
    return n * 10


def countdown(n: int) -> Iterator[int]:
    while n:
        yield n
        n -= 1


def sort_in_place(xs: list[int]) -> None:
    xs.sort()


def counts(words: list[str]) -> dict[str, int]:
    out: dict[str, int] = {}
    for w in words:
        out[w] = out.get(w, 0) + 1
    return out


def first[T](xs: list[T]) -> T:
    return xs[0]


def fail(code: int) -> int:
    if code:
        raise ShopError(code)
    return 0


class Tally:
    """Its methods take and give what dynamic code has no form for."""

    def __init__(self) -> None:
        self.words: dict[str, int] = {}

    def add(self, w: str) -> dict[str, int]:
        self.words[w] = self.words.get(w, 0) + 1
        return self.words


class Slot:
    """Never changed: the shipped program may hold it by value."""

    def __init__(self, at: int) -> None:
        self.at = at


def mean(xs: list[float]) -> float:
    return sum(xs, 0.0) / len(xs)
