# SPDX-License-Identifier: MIT
# snakehead: mode=python
from collections.abc import Callable
from typing import Any


def total(xs: list[int], f: Callable[[int], int]) -> int:
    n = 0
    for x in xs:
        n += f(x)
    return n


def run(f: Any) -> None:
    print(total([1, 2], f))


run(lambda x: x * 2)
