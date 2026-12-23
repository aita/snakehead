# error: 6:5: r holds what say gives, None, and is bound to something else in wrapper too: not supported
from collections.abc import Callable


def q[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        r = f(*args, **kwargs)
        g: Callable[[int], str] = lambda r: str(r)
        print(g(3))
        return r

    return wrapper


@q
def say(s: str) -> None:
    print(s)


say("a")
