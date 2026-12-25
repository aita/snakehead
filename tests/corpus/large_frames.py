"""Functions with large frames: a recursion of one ends in RecursionError, on the main thread and on another."""
import threading
from collections.abc import Iterator


# (in a build without optimisation its frame is larger than the stack that is kept free, 256 KiB)
def deep(k: int, left: int) -> int:
    t = 0
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
    if left == 0:
        return int(t)   # (mypy: int ** int is Any)
    return deep(k, left - 1) + int(t) % 3


class Walker:
    def __init__(self, k: int) -> None:
        self.k = k

    def walk(self, left: int) -> Iterator[int]:
        k = self.k
        t = 0
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        yield t
        if left > 0:
            yield from self.walk(left - 1)

    def deep(self, left: int) -> int:
        k = self.k
        t = 0
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        t += k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k + k ** k // k
        return t if left == 0 else self.deep(left - 1) + 1


# (each line's quotient is of all the lines before it: the compiler's text of it doubled with each)
def quotients(k: int) -> int:
    t = 0
    t += k // (k + 1) - t // 7
    t += k // (k + 2) - t // 7
    t += k // (k + 3) - t // 7
    t += k // (k + 4) - t // 7
    t += k // (k + 5) - t // 7
    t += k // (k + 6) - t // 7
    t += k // (k + 7) - t // 7
    t += k // (k + 8) - t // 7
    t += k // (k + 9) - t // 7
    t += k // (k + 10) - t // 7
    t += k // (k + 11) - t // 7
    t += k // (k + 12) - t // 7
    t += k // (k + 13) - t // 7
    t += k // (k + 14) - t // 7
    t += k // (k + 15) - t // 7
    t += k // (k + 16) - t // 7
    t += k // (k + 17) - t // 7
    t += k // (k + 18) - t // 7
    t += k // (k + 19) - t // 7
    t += k // (k + 20) - t // 7
    t += k // (k + 21) - t // 7
    t += k // (k + 22) - t // 7
    t += k // (k + 23) - t // 7
    t += k // (k + 24) - t // 7
    t += k // (k + 25) - t // 7
    t += k // (k + 26) - t // 7
    t += k // (k + 27) - t // 7
    t += k // (k + 28) - t // 7
    t += k // (k + 29) - t // 7
    t += k // (k + 30) - t // 7
    t += k // (k + 31) - t // 7
    t += k // (k + 32) - t // 7
    t += k // (k + 33) - t // 7
    t += k // (k + 34) - t // 7
    t += k // (k + 35) - t // 7
    t += k // (k + 36) - t // 7
    t += k // (k + 37) - t // 7
    t += k // (k + 38) - t // 7
    t += k // (k + 39) - t // 7
    t += k // (k + 40) - t // 7
    return t


def attempt(where: str) -> None:
    w = Walker(2)
    print(where, deep(2, 3), w.deep(3), sum(w.walk(3)), quotients(1000))
    for what in ("function", "method", "generator"):
        try:
            if what == "function":
                deep(2, 100000)
            elif what == "method":
                w.deep(100000)
            else:
                for _ in w.walk(100000):
                    pass
            print("no error")
        except RecursionError:
            print(where, what, "RecursionError")
    print(where, deep(2, 3))


attempt("main:")
other = threading.Thread(target=attempt, args=("thread:",))
other.start()
other.join()
