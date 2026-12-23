# error: 24:5: an augmented assignment to a A is not supported yet: B, a class below it, defines __iadd__


class A:
    def __init__(self) -> None:
        self.n = 1

    def __add__(self, k: int) -> "A":
        return A()


class B(A):
    def __iadd__(self, k: int) -> "B":
        self.n += k
        return self


class H:
    def __init__(self, a: A) -> None:
        self.a = a


def f(h: H) -> None:
    h.a += 1


f(H(B()))
