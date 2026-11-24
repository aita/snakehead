# error: 11:11: printing a Named | None is not supported yet
class Named:
    def __init__(self, n: str) -> None:
        self.n = n

    def __str__(self) -> str:
        return self.n


def show(x: Named | None) -> None:
    print(x)   # str() of the object, or None: not yet
