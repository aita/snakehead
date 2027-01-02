# SPDX-License-Identifier: MIT
"""Typed code beside makes.py and asks.py."""
from collections.abc import Callable
from typing import Any

from snakehead.types import is_type, make, narrow


class Shape:
    pass


class Circle(Shape):
    pass


class Box[T]:
    def __init__(self, v: T, n: int = 0) -> None:
        self.v = v
        self.n = n


class Holds:
    def __init__(self, xs: list[float]) -> None:
        self.xs = xs


def total(xs: list[float]) -> float:
    return sum(xs, 0.0)


def floats(x: Any) -> list[float]:
    """Of a value whose type is known only as the program runs"""
    return make(list[float], x)


def look(x: Any) -> str:
    if is_type(x, list[int]):
        x.append(7)
        return f"ints {len(x)} {sum(x)}"
    if is_type(x, dict[str, int]) and len(x) > 0:
        return f"dict {x['a']}"
    if not is_type(x, tuple[int, str]):
        return "other"
    return f"pair {x[0] + 1} {x[1]}"


def grow(x: Any) -> int:
    while is_type(x, list[int]) and len(x) < 5:
        x.append(1)
    return len(x) if is_type(x, list[int]) else -1


def summed(x: Any) -> int:
    xs = narrow(list[int], x)
    t = 0
    for v in xs:
        t += v
    return t


class Keeps:
    def __init__(self, x: Any) -> None:
        self.x = x

    def size(self) -> int:
        if is_type(self.x, list[int]):
            return len(self.x)
        return -1


def meanwhile(x: Any, then: Callable[[], None]) -> int:
    """`then` runs while this has the list"""
    if is_type(x, list[int]):
        then()
        return len(x)
    return -1


class Kept:
    def __init__(self, x: Any) -> None:
        self.xs: list[int] = []
        if is_type(x, list[int]):
            self.xs = x


def kept(x: Any) -> Kept:
    k = Kept([0])
    k.xs = narrow(list[int], x)
    return k


def passed(x: Any, n: int) -> int:
    """Two conversions of one local, one of them in a loop, and a return before the end"""
    t = 0
    for i in range(n):
        if is_type(x, list[int]):
            t += x[0]
        if i == 3:
            return -t
    ys = narrow(list[int], x)
    return t + len(ys)
