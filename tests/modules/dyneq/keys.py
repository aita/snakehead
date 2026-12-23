"""Typed classes, one with an __eq__, for dyneq.py."""


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, K) and o.n == self.n


class Sub(K):
    pass


class Other:
    def __init__(self) -> None:
        self.n = 1
