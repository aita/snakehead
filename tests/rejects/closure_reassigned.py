# error: 8:9: a closure sharing the parameter n, which is assigned, is not supported yet
from collections.abc import Callable


def counter(n: int) -> Callable[[], int]:
    def bump() -> int:
        nonlocal n
        n += 1
        return n
    return bump
