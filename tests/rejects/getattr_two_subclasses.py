# error: 20:12: getattr(x, "m") where 2 classes derive from A with it (B, C) is not supported yet
class A:
    def __init__(self) -> None:
        self.n = 1


class B(A):
    def __init__(self) -> None:
        super().__init__()
        self.m = 2


class C(A):
    def __init__(self) -> None:
        super().__init__()
        self.m = 3


def f(a: A) -> int:
    return getattr(a, "m")
