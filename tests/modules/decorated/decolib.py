"""a library of decorators"""
from collections.abc import Callable

log: list[str] = []


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    log.append("twice")

    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


@twice
def inc(x: int) -> int:
    return x + 1


def spec[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        return f(*args, **kwargs)

    return wrapper
