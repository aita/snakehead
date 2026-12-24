# error: 13:12: this value may be None: test `is not None` first
class P:
    def __init__(self) -> None:
        self.v = 1


cur: P | None = None


def f() -> int:
    global cur
    cur = P()
    return cur.v
