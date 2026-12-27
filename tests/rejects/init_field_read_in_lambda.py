# error: 7:40: self is used before every field is assigned
from collections.abc import Callable


class P:
    def __init__(self, a: int) -> None:
        f: Callable[[], int] = lambda: self.x
        if a > 0:
            self.x = a
        else:
            self.x = f()
