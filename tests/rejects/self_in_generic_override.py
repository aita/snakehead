# error: 17:5: boxed overrides A.boxed, which gives a Box[Self] | None: a Self inside another type is not supported in an override yet
"""An override of a method that gives a Box[Self] | None."""
from typing import Self


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class A:
    def boxed(self) -> Box[Self] | None:
        return Box(self)


class B(A):
    def boxed(self) -> Box[Self] | None:
        return None


print(B().boxed() is None)
