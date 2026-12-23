# error: 12:5: same overrides A.same, one of whose parameters is a Self: not supported yet
"""An override of a method that takes a Self is not supported yet."""
from typing import Self


class A:
    def same(self, o: Self) -> bool:
        return self is o


class B(A):
    def same(self, o: Self) -> bool:
        return False


print(B().same(B()))
