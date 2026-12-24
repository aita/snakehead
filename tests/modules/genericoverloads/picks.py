# SPDX-License-Identifier: MIT
"""Overloads of which one is generic: a function's and a method's, called here and from main.py."""

from collections.abc import Callable
from typing import overload


@overload
def choice(seq: str) -> str: ...
@overload
def choice[T](seq: list[T]) -> T: ...
def choice[T](seq: str | list[T]) -> str | T:
    if isinstance(seq, str):
        return seq.upper()[0]
    return seq[1]


class Bag:
    def __init__(self) -> None:
        self.n = 1

    @overload
    def pick(self, xs: str, *, last: bool = ...) -> str: ...
    @overload
    def pick[T](self, xs: list[T], *, last: bool = ...) -> T: ...
    @overload
    def pick(self, xs: None, *, last: bool = ...) -> None: ...
    def pick[T](
        self, xs: str | list[T] | None, *, last: bool = False
    ) -> str | T | None:
        if xs is None:
            return None
        k = -1 if last else self.n
        return xs[k]


@overload
def apply(f: None, x: int) -> int: ...
@overload
def apply[R](f: Callable[[int], R], x: int) -> R: ...
def apply[R](f: Callable[[int], R] | None, x: int) -> int | R:
    if f is None:
        return x
    return f(x)
