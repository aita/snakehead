# error: 8:12: this value may be None
class N:
    def __init__(self) -> None:
        self.v = 1


def f(n: N | None) -> int:
    return n.v
