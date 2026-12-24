# SPDX-License-Identifier: MIT
# The NamedTuple dyntuple.py uses
from typing import Any, NamedTuple


class N(NamedTuple):
    a: int
    b: str


def mk() -> N:
    return N(1, "b")


def take(n: N) -> str:
    return n.b


def pair(n: tuple[int, str]) -> str:
    return n[1]


def anys(n: tuple[Any, ...]) -> int:
    return len(n)
