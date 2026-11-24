# error: 5:36: i is a comprehension's variable: a closure sharing it is not supported yet
from collections.abc import Callable

def f() -> list[int]:
    fs: list[Callable[[], int]] = [lambda: i for i in range(3)]
    return [g() for g in fs]
