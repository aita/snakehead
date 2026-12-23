# error: 20:7: a Box[Self] of A used on an object of its subclass B is not supported yet (a Self inside another type)
"""A Box[Self] of a base class's method is a Box of the base in C++."""
from typing import Self


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class A:
    def boxed(self) -> Box[Self]:
        return Box(self)


class B(A):
    pass


print(B().boxed().v is None)
