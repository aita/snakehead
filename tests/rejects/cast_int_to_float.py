# error: 6:12: cast(float, x) of an int: CPython keeps the int
from typing import cast


def f(n: int) -> float:
    return cast(float, n)
