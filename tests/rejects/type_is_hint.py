# error: 5:10: TypeIs[T] is supported as the whole result of a function alone (it tells of the argument)
from typing import TypeIs


def f(x: TypeIs[int]) -> None:
    pass
