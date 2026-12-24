# SPDX-License-Identifier: MIT
from collections.abc import Iterable, Mapping, Sequence


def total(xs: Iterable[int]) -> int:
    return sum(xs)


def spread(xs: Sequence[float]) -> float:
    return max(xs) - min(xs)


def keys_of[K, V](d: Mapping[K, V]) -> list[K]:
    return [k for k in d]


class Tally:
    def __init__(self) -> None:
        self.n = 0

    def add(self, xs: Iterable[int]) -> None:
        for x in xs:
            self.n += x
