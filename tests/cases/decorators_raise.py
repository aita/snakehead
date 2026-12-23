"""A decorator that raises while the module is initialised, at its own line of a stack."""

from collections.abc import Callable


def bad(k: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        if k == 2:
            raise ValueError(k)
        return f

    return deco


@bad(1)
@bad(2)
@bad(3)
def f(x: int) -> int:
    return x


print(f(1))
