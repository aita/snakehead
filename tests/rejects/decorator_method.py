# error: 13:6: method decorators are not supported yet
from collections.abc import Callable


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


class C:
    @twice
    def m(x: int) -> int:
        return x
