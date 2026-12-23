class A:
    def __init__(self) -> None:
        self.n = 1


def g(a: A | None) -> None:
    print("true" if a else "false")
