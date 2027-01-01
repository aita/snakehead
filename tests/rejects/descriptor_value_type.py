# error: 14:39: the setter of x takes int | str and its getter gives int
class D:
    def __init__(self, n: int) -> None:
        self.n = n

    def __get__(self, obj: object, owner: object = None) -> int:
        return self.n

    def __set__(self, obj: object, value: int | str) -> None:
        self.n = int(value)


class C:
    x = D(1)
