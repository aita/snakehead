# error: 10:1: B.x, a constant of the class, overrides the method A.x: not supported
"""A constant over a base's method is not supported."""


class A:
    def x(self) -> int:
        return 1


class B(A):
    x = 3


print(B.x)
