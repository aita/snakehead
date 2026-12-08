"""A class whose __init__ calls a function of its own module, made while a is still
initialising."""
import a


def f() -> int:
    return 1


class K:
    def __init__(self) -> None:
        self.n = f()
