# error: 15:1: x is a read-only property of C
class D:
    def __init__(self, n: int) -> None:
        self.n = n

    def __get__(self, obj: object, owner: object = None) -> int:
        return self.n


class C:
    x = D(1)


c = C()
c.x = 2
