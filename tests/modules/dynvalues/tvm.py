# SPDX-License-Identifier: MIT
# Value classes with ints past the small ones, which dynvalues_threads.py puts into shared places
from dataclasses import dataclass
from typing import NamedTuple


@dataclass(frozen=True)
class S:
    a: int
    b: int


class P(NamedTuple):
    x: int
    y: int


def mk(i: int) -> S:
    return S(10**20 + i, 10**20 - i)


def pt(i: int) -> P:
    return P(i, -i)


def add(s: S) -> int:
    return s.a + s.b
