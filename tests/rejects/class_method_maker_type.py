# error: 20:7: D.one() always raises TypeError: D.__init__() argument 1 must be str, not int
"""D.one() always raises: cls(1) makes a D, whose __init__ takes a str."""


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
print(D.one().n)
