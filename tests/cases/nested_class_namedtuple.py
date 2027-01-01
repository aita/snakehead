# SPDX-License-Identifier: MIT
"""A NamedTuple in a class, and a class in a generic one that reads none of its type parameters."""
from typing import NamedTuple


class A[T]:
    class P(NamedTuple):
        x: int
        y: int = 2

    def __init__(self, v: T) -> None:
        self.v = v
        self.p = A.P(3)


a = A("s")
print(A.P(1), a.p, a.v, [A.P(1, 5)], repr(A.P(1)), a.p == A.P(3))
