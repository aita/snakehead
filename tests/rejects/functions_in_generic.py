# error: 18:7: comparing Callable[[], int] is not supported yet
from typing import Callable


def place[T](x: T, xs: list[T]) -> int:
    return xs.index(x)


def after[T](x: T, xs: list[T]) -> int:
    return place(x, xs) + 1


def one() -> int:
    return 1


f: Callable[[], int] = one
print(after(f, [f]))
