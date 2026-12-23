# error: 7:5: this wrapper uses *args or **kwargs otherwise than as f(*args, **kwargs): a ParamSpec deco
from collections.abc import Callable


def count[**P, R](f: Callable[P, R]) -> Callable[P, R]:

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print(args)
        return f(*args, **kwargs)

    return wrapper


@count
def f(x: int) -> int:
    return x
