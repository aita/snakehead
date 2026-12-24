"""A module variable read right after its test raises nothing: @noraise holds."""

from snakehead.pragma import noraise


class N:
    def __init__(self) -> None:
        self.n = 3


cur: N | None = None


def set_cur() -> None:
    global cur
    cur = N()


@noraise
def f() -> int:
    global cur
    if cur is not None:
        return cur.n
    return 0


set_cur()
print(f())
