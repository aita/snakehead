# error: 20:11: setattr() is supported only as a statement of its own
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


def f(a: A) -> None:
    print(setattr(a, "n", 3))
