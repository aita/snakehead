# SPDX-License-Identifier: MIT
from typing import Protocol, TypeVar

T = TypeVar("T", covariant=True)


class Source(Protocol[T]):
    def get(self) -> T: ...


class Pair[A, B](Protocol):
    def first(self) -> A: ...

    def second(self) -> B: ...


def int_of(s: Source[int]) -> int:
    return s.get() + 1


def ints(xs: list[Source[int]]) -> int:
    return sum([x.get() for x in xs])
