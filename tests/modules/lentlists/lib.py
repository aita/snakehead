# SPDX-License-Identifier: MIT
"""Typed functions that read, change and keep the lists they are given."""

from collections.abc import Callable, Iterator
from typing import Any


def sort_it(xs: list[int]) -> None:
    xs.sort()


def sort_bad(xs: list[int]) -> int:
    xs.sort(reverse=True)
    return xs[100]


def fsort(xs: list[float]) -> None:
    xs.sort()


def total(xs: list[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def push(xs: list[int], x: int) -> int:
    xs.append(x)
    return len(xs)


def two(xs: list[int], ys: list[int]) -> int:
    xs.append(1)
    return len(ys)


def each(xs: list[int], f: Callable[[int], object]) -> None:
    for x in list(xs):
        f(x)


def gen(xs: list[int]) -> Iterator[int]:
    for x in xs:
        yield x


class Stack:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def push(self, x: int) -> None:
        self.items.append(x)


def rows_total(rows: list[list[int]]) -> int:
    n = 0
    for r in rows:
        n += total(r)
    return n


def keep_row(rows: list[list[int]]) -> list[int]:
    return rows[0]


def grow(xs: list[Any]) -> str:
    try:
        xs.append(1)
        return "grown"
    except TypeError:
        return "no"


def put(xs: list[Any]) -> str:
    out = ""
    try:
        for i in range(len(xs)):
            xs[i] = 0
        out += "put"
    except TypeError:
        out += "no"
    try:
        xs.clear()
    except TypeError:
        out += " no"
    try:
        xs.reverse()
    except TypeError:
        out += " no"
    return out


def quiet(xs: list[Any]) -> None:
    xs.append(1)
    print("after")


def rebound(xs: list[int]) -> list[int]:
    """The name is bound again: what changes is not what was given."""
    n = sum(xs)
    xs = [0]
    xs.append(n)
    return xs


def rebound_if(xs: list[int], b: bool) -> int:
    if b:
        xs = [9]
    xs.append(1)
    return len(xs)


def rebound_later(xs: list[int]) -> int:
    for i in range(2):
        xs.append(i)
        xs = [i]
    return len(xs)


def rebound_or_left(xs: list[int]) -> list[int]:
    if len(xs) > 2:
        xs = xs[1:]
    else:
        return []
    xs.append(7)
    return xs


def by_key(xs: list[int]) -> list[int]:
    return sorted(range(len(xs)), key=lambda i: xs[i])
