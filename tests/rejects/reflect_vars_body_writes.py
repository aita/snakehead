# error: 13:14: the body of a loop over vars() may change a field
"""R6: a loop over vars() iterates a dict made when it starts, where CPython's __dict__ is
live: its body may not change a field."""


class P:
    def __init__(self) -> None:
        self.x = 1
        self.y = 2


def f(p: P) -> None:
    for k in vars(p):
        p.y = 3
        print(k)
