class A:
    def __init__(self) -> None:
        self.n = 1

    def __add__(self, k: int) -> "A":
        return A()


def f(a: A) -> None:
    a += 1
    print(a.n)
