# error: 11:16: C.f is a method of an object: calling it on the class is not supported (call it on an object)
"""An object's method called on `cls` has no self (CPython: TypeError; mypy rejects it)."""


class C:
    def f(self) -> int:
        return 1

    @classmethod
    def g(cls) -> int:
        return cls.f()


print(C.g())
