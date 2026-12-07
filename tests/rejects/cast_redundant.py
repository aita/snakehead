# error: 6:12: redundant cast to int
from typing import cast


def f(n: int) -> int:
    return cast(int, n)
