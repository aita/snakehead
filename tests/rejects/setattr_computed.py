# error: 20:5: setattr() with a computed attribute name is not supported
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


def f(a: A, name: str) -> None:
    setattr(a, name, 3)
