"""A class with decorated methods, for a class of the same name elsewhere."""

from collections.abc import Callable


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print("lib", f.__name__)
        return f(*args, **kwargs)

    return wrapper


class C:
    @log
    def m(self, x: int) -> int:
        return x + 1

    @log
    def n(self, x: int) -> int:
        return self.m(x) * 2
