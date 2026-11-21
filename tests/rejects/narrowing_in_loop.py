# error: 10:19: this value may be None
class N:
    def __init__(self) -> None:
        self.v = 1


def f(x: N | None) -> None:
    if x is not None:
        while True:
            print(x.v)
            x = None
