# error: 8:20: i is assigned by a for loop: a closure sharing it is not supported yet
from collections.abc import Callable


def f() -> list[Callable[[], int]]:
    out: list[Callable[[], int]] = []
    for i in range(3):
        out.append(lambda: i)
    return out
