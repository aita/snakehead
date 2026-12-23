# error: 8:8: this value is never None
class P:
    def __init__(self) -> None:
        self.v = 1


def f(q: P | None, p: P) -> int:
    if (q := p) is not None:
        return q.v
    return 0
