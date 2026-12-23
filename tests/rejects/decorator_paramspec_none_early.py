# error: 7:9: local variable r is used before it is assigned
from collections.abc import Callable


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print(r)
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
