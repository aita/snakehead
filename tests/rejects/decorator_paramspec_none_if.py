# error: 9:9: r may be used before it is assigned
from collections.abc import Callable


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        if f.__name__ == "say":
            r = f(*args, **kwargs)
        return r

    return wrapper


@q
def say(s: str) -> None:
    if s == "x":
        raise ValueError(s)
    print(s)


say("a")
say("x")
