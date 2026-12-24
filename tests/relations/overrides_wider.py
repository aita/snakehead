# SPDX-License-Identifier: MIT
"""An override with more parameters is reached through a method made between: what it changes ends what is known."""
class A:
    def __init__(self) -> None:
        self.xs = [1, 2, 3]

    def grow(self, n: int) -> "A":
        return self


class B(A):
    def grow(self, n: int, more: int = 1) -> "B":
        self.xs.clear()
        return self


class C(B):
    def grow(self, n: int, more: int = 1, most: int = 2) -> "B":
        self.xs = []
        return self


class D(A):
    pass


def use(a: A, xs: list[int]) -> int:
    t = 0
    if len(a.xs) == 3:
        a.grow(1)
        t += a.xs[0]
    if len(xs) == 3:
        D().grow(1)
        t += xs[0]
    return t


for a in (A(), B(), C()):
    try:
        print(use(a, a.xs))
    except IndexError:
        print("IndexError")
