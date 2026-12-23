# error: 8:8: this value is never None
class P:
    def __init__(self, v: int) -> None:
        self.v = v


def f(q: P | None) -> int:
    if (q := P(1)) is not None:
        return q.v
    return 0
