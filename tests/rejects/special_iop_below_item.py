# error: 19:5: an augmented assignment to a A is not supported yet: B, a class below it, defines __iadd__


class A:
    def __init__(self) -> None:
        self.n = 1

    def __add__(self, k: int) -> "A":
        return A()


class B(A):
    def __iadd__(self, k: int) -> "B":
        self.n += k
        return self


def f(xs: list[A]) -> None:
    xs[0] += 1


f([B()])
