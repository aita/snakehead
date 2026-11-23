"""`from tools import *` binds what __all__ lists: helper is public, but not listed."""
__all__ = ["double", "triple", "Counter", "lookup"]


def double(n: int) -> int:
    return n * 2


def triple(n: int) -> int:
    return n * 3


def helper(n: int) -> int:
    return n + 1


class Counter:
    def __init__(self, n: int) -> None:
        self.n = n

    def bump(self) -> int:
        self.n = helper(self.n)
        return self.n


def lookup(key: str) -> int:
    table = {"one": 1, "two": 2}
    return table[key]
