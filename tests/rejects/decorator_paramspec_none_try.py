# error: 11:9: r may be used before it is assigned
from collections.abc import Callable


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        try:
            r = f(*args, **kwargs)
        except ValueError:
            print("failed")
        return r

    return wrapper


@q
def say(s: str) -> None:
    if s == "x":
        raise ValueError(s)
    print(s)


say("a")
say("x")
