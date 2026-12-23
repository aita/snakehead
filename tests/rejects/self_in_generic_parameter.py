# error: 21:7: a Box[Self] of A used on an object of its subclass B is not supported yet (a Self inside another type)
"""A Box[Self] parameter of a base class's method, called on a subclass's object."""
from typing import Self


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class A:
    def eat(self, o: Box[Self]) -> int:
        return 1


class B(A):
    pass


b = B()
print(b.eat(Box(b)))
