# error: 16:1: g() calls f, which is defined only later in the module's top (line 19): CPython raises NameError
from collections.abc import Callable


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


def g() -> int:
    return f(1)


print(g())


@twice
def f(x: int) -> int:
    return x
