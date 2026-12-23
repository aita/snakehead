# error: 14:12: this value may be None: test `is not None` first
class P:
    def __init__(self) -> None:
        self.v = 1


def f(c: bool) -> int:
    p: P | None = None
    for i in range(3):
        if c:
            p = P()
        if i == 1:
            p = None
    return p.v
