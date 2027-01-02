# SPDX-License-Identifier: MIT
# snakehead: mode=python
from collections.abc import Iterator
from typing import Any


def total(xs: Iterator[int]) -> int:
    n = 0
    for x in xs:
        n += x
    return n


def run(xs: Any) -> None:
    print(total(xs))


run(iter([1, 2]))
