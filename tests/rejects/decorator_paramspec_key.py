# error: 8:5: this wrapper uses *args or **kwargs otherwise than as f(*args, **kwargs)
from collections.abc import Callable


def memo[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    cache: dict[object, R] = {}

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        if args not in cache:
            cache[args] = f(*args, **kwargs)
        return cache[args]

    return wrapper


@memo
def g(x: int) -> int:
    return x


print(g(1))
