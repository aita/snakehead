# snakehead: mode=python
# A class that derives from a generic one: its base's methods are found by name in an object of no known type.


class A[T]:
    def v(self) -> int:
        return 5

    def w(self):
        return self.v()


class B(A[int]):
    pass


class C(B):
    def v(self) -> int:
        return 6


def f(o):
    return o.v(), o.w(), hasattr(o, "v"), getattr(o, "zz", 1)


print(f(B()), f(C()), B().w())
