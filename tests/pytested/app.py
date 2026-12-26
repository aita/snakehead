# SPDX-License-Identifier: MIT
"""What the tests in tests/ are of (tests/pytested_test.py)"""
from __future__ import annotations

import logging
import sys
from dataclasses import dataclass
from enum import Enum
from pathlib import Path


class ShopError(Exception):
    def __init__(self, code: int, text: str) -> None:
        super().__init__(text)
        self.code = code


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass
class Item:
    name: str
    price: float


class Cart:
    def __init__(self) -> None:
        self.items: list[Item] = []

    def add(self, name: str, price: float) -> None:
        if price < 0:
            raise ShopError(4, f"a price below 0: {price} (of {name})")
        self.items.append(Item(name, price))

    def total(self) -> float:
        return sum([i.price for i in self.items], 0.0)

    def prices(self) -> list[float]:
        return [i.price for i in self.items]


class Shop:
    rate = 2
    title = "shop"
    tags = ["a"]
    limit: float = 1.5

    def __init__(self, n: int) -> None:
        self.n = n

    def price(self) -> int:
        return self.n * self.rate

    def label(self) -> str:
        return Shop.title + ":" + self.title

    def words(self) -> list[str]:
        return self.tags

    @classmethod
    def raised(cls, by: int) -> int:
        return cls.rate + by

    @staticmethod
    def open() -> "Shop":
        return Shop(1)


class Corner(Shop):
    title = "corner"


def half(n: int) -> int:
    if n % 2 != 0:
        raise ValueError(f"{n} is odd")
    return n // 2


def third(x: float) -> float:
    return x / 3


log: list[str] = []


def note(s: str) -> None:
    log.append(s)


def say(text: str, loud: bool = False) -> None:
    print(text)
    if loud:
        print(text.upper(), "!", sep="", file=sys.stderr)


def warn(text: str) -> None:
    logging.warning(text)


def save(to: Path, text: str) -> int:
    to.write_text(text)
    return len(to.read_text())


def main() -> None:
    c = Cart()
    c.add("a", 1.5)
    note("x")
    k = Corner(2)
    print(k.price(), k.label(), k.words(), k.limit, Corner.raised(1), Shop.open().n)
    say("main")
    warn("main")
    print(c.total(), c.prices(), half(2), third(1.0), Color.RED, log)


if __name__ == "__main__":
    main()
