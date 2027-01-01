# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A generator given to a parameter hinted Iterator[Any], beside a lambda.
from collections.abc import Iterator
from typing import Any


def numbers() -> Iterator[Any]:
    yield 5
    yield "six"


def f(xs: list[Any], it: Iterator[Any]) -> Any:
    ys = sorted(xs, key=lambda q: -q)
    return ys, next(it), xs


print(f([1, 2], numbers()))
