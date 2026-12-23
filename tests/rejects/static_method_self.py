# error: 11:16: unknown name self
"""A static method has no self."""


class C:
    def __init__(self) -> None:
        self.n = 1

    @staticmethod
    def f() -> int:
        return self.n


print(C.f())
