# error: 5:2: d is defined only later in the module's top
from collections.abc import Callable


@d
def g(n: int) -> int:
    return n


def d(f: Callable[[int], int]) -> Callable[[int], int]:
    def w(n: int) -> int:
        return f(n)

    return w
