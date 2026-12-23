# error: 14:1: the __init__ of D takes n: str, where cls(...) in a class method of a class above passes int: not supported yet
"""cls(1) in a class method of C makes a D when it is called on D, whose __init__ takes a str."""


class C:
    def __init__(self, n: int) -> None:
        self.n = n

    @classmethod
    def one(cls) -> "C":
        return cls(1)


class D(C):
    def __init__(self, n: str) -> None:
        super().__init__(len(n))


print(C.one().n)
