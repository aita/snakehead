"""A ParamSpec wrapper on a function that returns None: the variable that holds the result."""

from collections.abc import Callable


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        try:
            r = f(*args, **kwargs)
        except ValueError:
            print("failed")
            r = f(*args, **kwargs)
        for _ in range(2):
            out = r
            print(out)
        while r is not None:
            pass
        print(r)
        return r

    return wrapper


@q
def say(s: str) -> None:
    if s == "x":
        raise ValueError(s)
    print(s)


say("a")
say("b")
