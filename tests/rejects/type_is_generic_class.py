# error: 10:28: TypeIs[Box[int]] is not supported: no test shows a class's type arguments while the program runs
from typing import TypeIs


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


def f(x: object) -> TypeIs[Box[int]]:
    return isinstance(x, Box)
