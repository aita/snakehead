# error: 15:16: expected B, got A
"""A Self parameter takes the receiver's class (mypy: expected "B")."""
from typing import Self


class A:
    def same(self, o: Self) -> bool:
        return self is o


class B(A):
    pass


print(B().same(A()))
