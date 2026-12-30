# error: 5:19: a function whose result is a TypeIs[T] takes the value it tells of as its first argument
from typing import TypeIs


def f() -> TypeIs[int]:
    return True
