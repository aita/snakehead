class A:
    def __init__(self) -> None:
        self.n = 1


def f(xs: list[A]) -> int:
    return len(list(filter(None, xs)))
