# error: 16:2: the ParamSpec decorator own is not supported: its wrapper has another variable named n, as the decorator's
from collections.abc import Callable


def own[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    n = 0

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        n = 5
        print(n)
        return f(*args, **kwargs)

    return wrapper


@own
def g(x: int) -> int:
    return x


print(g(1))
