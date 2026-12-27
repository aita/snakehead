# error: 39:10: this statement in a class body would run at import time; it is not supported
from collections.abc import Callable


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

    def w(c: "C", x: int) -> int:
        nonlocal n
        n += 1
        return f(c, x) + n

    return w


def g() -> None:
    class C:
        @log
        def m(self) -> int:
            return 1

    print(C().m())


class C: ...


g()
