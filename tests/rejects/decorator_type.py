# error: 12:2: expected Callable[[int], int], got Callable[[int], str]
from collections.abc import Callable


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


@twice
def f(x: int) -> str:
    return str(x)
