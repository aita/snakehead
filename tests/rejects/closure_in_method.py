# error: 7:16: nested functions and lambdas in methods are not supported yet
from collections.abc import Callable


class A:
    def m(self) -> Callable[[], int]:
        return lambda: 1
