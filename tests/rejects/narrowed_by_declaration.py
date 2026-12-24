# error: 9:12: this value may be None: test `is not None` first
class P:
    def __init__(self) -> None:
        self.v = 1


def f() -> int:
    p: P | None = P()
    return p.v
