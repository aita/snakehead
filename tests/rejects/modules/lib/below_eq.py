class A:
    def __init__(self) -> None:
        self.n = 1


def within(a: A, xs: list[A]) -> bool:
    return a in xs
