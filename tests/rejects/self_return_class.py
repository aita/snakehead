# error: 8:16: expected Self, got A
"""A method that gives a Self gives an object of its receiver's class (mypy: got "A", expected "Self")."""
from typing import Self


class A:
    def f(self) -> Self:
        return A()


A().f()
