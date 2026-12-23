# error: 20:6: a decorator on __exit__ is not supported yet
from collections.abc import Callable


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        print("in", f.__name__)
        r = f(*args, **kwargs)
        print("out", f.__name__)
        return r

    return w


class R:
    @log
    def __enter__(self) -> int:
        return 5

    @log
    def __exit__(self, a: object, b: object, c: object) -> None:
        print("exit", a is None)


with R() as r:
    print(r)
try:
    with R():
        raise ValueError(1)
except ValueError as e:
    print(e)
