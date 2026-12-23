# error: 13:5: f overrides C.f, a static method, with a class method: not supported
"""A static method overridden by a class method is not supported."""


class C:
    @staticmethod
    def f() -> int:
        return 1


class D(C):
    @classmethod
    def f(cls) -> int:
        return 2


print(C.f(), D.f())
