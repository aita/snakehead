# error: 8:20: i is assigned more than once (or in a loop): a closure can read only a variable assigned once
from collections.abc import Callable


def f() -> list[Callable[[], int]]:
    out: list[Callable[[], int]] = []
    for i in range(3):
        out.append(lambda: i)
    return out
