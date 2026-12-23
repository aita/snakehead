"""A decorated method that overrides one of another module's class of the same name."""

import methlib
from collections.abc import Callable


def mine[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print("main", f.__name__)
        return f(*args, **kwargs)

    return wrapper


class C(methlib.C):
    @mine
    def m(self, x: int) -> int:
        return super().m(x) + 100


print(C().m(1), C().n(1), methlib.C().n(1))
