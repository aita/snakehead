# error: 8:5: n is assigned more than once (or in a loop): a closure can read only a variable assigned once
from collections.abc import Callable


def f() -> Callable[[], int]:
    n = 1

    def g() -> int:
        return n
    n = 2
    return g
