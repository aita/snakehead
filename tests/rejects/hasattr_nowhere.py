# error: 20:12: A has no attribute k, nor does any class derived from it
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


def f(a: A) -> bool:
    return hasattr(a, "k")
