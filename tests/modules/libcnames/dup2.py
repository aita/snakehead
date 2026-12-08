class Fd:
    def __init__(self, n: int) -> None:
        self.n = n


def copy(n: int) -> int:
    return Fd(n * 2).n
