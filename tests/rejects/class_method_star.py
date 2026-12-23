# error: 11:16: cls(...) with * or ** arguments is not supported yet
"""cls(*args) in a class method is not supported yet."""


class C:
    def __init__(self, *n: int) -> None:
        self.n = len(n)

    @classmethod
    def of(cls, n: list[int]) -> "C":
        return cls(*n)


print(C.of([1]).n)
