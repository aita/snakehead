# Nested functions that assign sets and dicts of objects to a captured object's fields.
from collections.abc import Callable

ACT: list[Callable[[], None]] = []


class K:
    def __init__(self, x: int) -> None:
        self.x = x


class H:
    def __init__(self) -> None:
        self.s = {K(1), K(2), K(3)}
        self.d = {K(1): 1, K(2): 2}


G: list[set[K]] = [{K(1), K(2), K(3)}]


def f(op: int) -> None:
    h = H()
    o = {K(3), K(4)}

    def act() -> None:
        h.s = {K(70), K(71), K(72), K(73), K(74), K(75), K(76)}
        G[0] ^= o

    act()
    print(op, len(h.s), len(G[0]))


def j() -> None:
    h = H()

    def act() -> None:
        h.d = {K(8): 8}

    act()
    print(len(h.d))


f(1)
j()
