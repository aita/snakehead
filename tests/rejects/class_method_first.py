# error: 7:11: a class method's first parameter must be cls
"""A class method takes cls first."""


class C:
    @classmethod
    def f(self) -> int:
        return 1


print(C.f())
