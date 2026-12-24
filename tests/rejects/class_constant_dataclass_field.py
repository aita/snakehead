# error: 15:5: the field x of B has the name of a constant of the class A: not supported yet
"""A dataclass's field of the name of a base's constant is not supported yet."""
from dataclasses import dataclass


class A:
    x = 1

    def f(self) -> int:
        return self.x


@dataclass
class B(A):
    x: int = 5


print(B(7).f())
