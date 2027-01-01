# error: 14:5: C.x is a descriptor here
class D:
    def __init__(self, n: int) -> None:
        self.n = n

    def __get__(self, obj: object, owner: object = None) -> int:
        return self.n


d = D(1)


class C:
    x = d
