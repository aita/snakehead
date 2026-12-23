# error: 15:7: the field next of A, a Self | None, read on an object of its subclass B is not supported yet: annotate it as A's, or read it in A
"""A field of type Self read on an object of a subclass is not supported yet."""
from typing import Self


class A:
    def __init__(self) -> None:
        self.next: Self | None = None


class B(A):
    pass


print(B().next is None)
