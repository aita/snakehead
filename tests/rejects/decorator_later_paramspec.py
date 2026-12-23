# error: 5:2: the ParamSpec decorator d is not supported: it is defined only later in the module
from collections.abc import Callable


@d
def g(n: int) -> int:
    return n


def d[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        return f(*args, **kwargs)

    return w
