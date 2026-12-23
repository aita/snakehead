# error: 16:2: the ParamSpec decorator count is not supported: it does more than define a function and re
from collections.abc import Callable


def count[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    n = 0

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        nonlocal n
        n += 1
        return f(*args, **kwargs)

    return wrapper


@count
def f(x: int) -> int:
    return x
