# error: 10:5: this function value may raise Stop: function values that raise are not supported yet
from collections.abc import Callable


class Stop(Exception):
    pass


def f() -> Callable[[], None]:
    def g() -> None:
        raise Stop()
    return g
