# error: 20:12: getattr() with a computed attribute name is not supported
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


def f(a: A, name: str) -> int:
    return getattr(a, name)
