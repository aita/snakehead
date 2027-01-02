# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A module whose generic class, decorator and base class typed code needs the hints of; its other hints are comments."""
from collections.abc import Callable
from typing import Generic, TypeVar

from base import Shape

T = TypeVar("T")


class Box(Generic[T]):
    def __init__(self, x: T) -> None:
        self.x = x

    def get(self) -> T:
        return self.x


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


@twice
def inc(x: int) -> int:
    return x + 1


def first(xs: list[T]) -> T:
    return xs[0]


def helper(n: int = None) -> int:
    return n


def area(r: float) -> float:
    return r


class Own:
    n: int = "text"


def show() -> None:
    print(helper(), helper("s"), area(2), Own().n, Shape.sides)
