# error: 8:5: last holds what say gives, None, and is bound to something else
from collections.abc import Callable

last: object = None


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        global last
        last = f(*args, **kwargs)
        r = last
        return last

    return wrapper


@q
def say(s: str) -> None:
    if s == "x":
        raise ValueError(s)
    print(s)


say("a")
say("x")
