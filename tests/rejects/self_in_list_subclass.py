# error: 15:11: a list[Self] of A used on an object of its subclass B is not supported yet (a Self inside another type)
"""A list[Self] of a base class's method is a list of the base's in C++."""
from typing import Self


class A:
    def kids(self) -> list[Self]:
        return [self]


class B(A):
    pass


print(len(B().kids()))
