# error: 9:27: add, whose types are inferred, is used as a function value of 1 parameter(s) but has 2: not supported yet
from typing import Callable


def add(a, b=10):
    return a + b


h: Callable[[int], int] = add
print(h(1))
