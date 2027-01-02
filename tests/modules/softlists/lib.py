# SPDX-License-Identifier: MIT
"""Typed functions that read, change and keep the lists of python mode they are given."""

from collections.abc import Callable
from typing import Any


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


class Stack:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def push(self, x: int) -> None:
        self.items.append(x)


class Floats:
    def __init__(self, items: list[float]) -> None:
        self.items = items


class Strs:
    def __init__(self, items: list[str]) -> None:
        self.items = items


class Bools:
    def __init__(self, items: list[bool]) -> None:
        self.items = items


class Nodes:
    def __init__(self, items: list[Node]) -> None:
        self.items = items


class KeepAny:
    def __init__(self, a: list[Any]) -> None:
        self.a = a

    def text(self) -> str:
        n = 0
        for x in self.a:
            if isinstance(x, int):
                n = n * 10 + x
        last = self.a[-1]
        text = last if isinstance(last, str) else "-"
        return f"{len(self.a)} {n} {text} {len([x for x in self.a])} {len(self.a[1:])}"

    def put(self, x: Any) -> None:
        self.a.append(x)


def total(xs: list[int]) -> int:
    return sum(xs)


def sort_it(xs: list[int]) -> None:
    xs.sort()


def add(xs: list[int], x: int) -> None:
    xs.append(x)


def each(xs: list[int], f: Callable[[int], Any]) -> int:
    n = 0
    for i in range(len(xs)):
        f(xs[i])
        n += 1
    return n + len(xs)


def change_and_call(xs: list[int], f: Callable[[], Any]) -> int:
    xs.append(100)
    f()
    xs.append(200)
    return len(xs)


def log(xs: list[Any]) -> int:
    return len(xs)


def back(xs: list[int]) -> list[int]:
    return xs


class Row:
    def __init__(self) -> None:
        self.n = 0

    @property
    def xs(self) -> list[int]:
        return [self.n]

    @xs.setter
    def xs(self, v: list[int]) -> None:
        v.append(len(v))
        self.n = sum(v)

    def __setitem__(self, i: int, v: list[int]) -> None:
        v.append(i)


def sort_back(xs: list[int]) -> list[int]:
    xs.sort()
    return xs


class K:
    def __init__(self) -> None:
        self.f: Callable[[], int] | None = None

    def lit(self, xs: list[int]) -> int:
        ys = [xs]
        return len(ys)

    def stays(self, xs: list[int]) -> None:
        self.f = lambda: xs[0]

    def lam(self, xs: list[int]) -> list[int]:
        return sorted([2, 1], key=lambda i: xs[0] * i)
