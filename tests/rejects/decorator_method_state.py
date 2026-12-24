# error: 36:6: this decorator on a method is not supported yet: it does more than set
from collections.abc import Callable


DEEP = True


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        return f(*args, **kwargs)

    return wrapper


def one(f: Callable[["C", int], int]) -> Callable[["C", int], int]:
    def w(c: "C", x: int) -> int:
        return f(c, x)

    return w


def count(f: Callable[["C", int], int]) -> Callable[["C", int], int]:
    n = 0
    if DEEP:
        n = 1

    def w(c: "C", x: int) -> int:
        nonlocal n
        n += 1
        return f(c, x) + n

    return w


class C:
    @count
    def m(self, x: int) -> int:
        return x


print(C())
