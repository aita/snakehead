# SPDX-License-Identifier: MIT
# round(x) of an object whose class overrides __round__ with another default: its own is used.
class A:
    def __round__(self, ndigits: int = 1) -> int:
        return ndigits


class B(A):
    def __round__(self, ndigits: int = 7) -> int:
        return ndigits * 10


xs: list[A] = [A(), B()]
print([round(x) for x in xs], [round(x, 3) for x in xs], round(B()))


class C(B):
    pass


class D(B):
    def __round__(self, ndigits: int = 2) -> int:
        return super().__round__(ndigits)


ys: list[B] = [B(), C(), D()]
print([round(y) for y in ys], [round(y, 4) for y in ys])
