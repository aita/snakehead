# error: 9:19: vars() of a P, whose class has slots: CPython raises TypeError (it has no __dict__)
class P:
    __slots__ = ("x",)
    def __init__(self) -> None:
        self.x = 1


def show(p: P) -> None:
    for k in vars(p):
        print(k)


show(P())
