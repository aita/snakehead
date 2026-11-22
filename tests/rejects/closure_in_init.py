# error: 7:37: nested functions and lambdas in __init__ are not supported yet
from collections.abc import Callable


class A:
    def __init__(self) -> None:
        self.f: Callable[[], int] = lambda: 1
