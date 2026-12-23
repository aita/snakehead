# SPDX-License-Identifier: MIT
"""== and != of an object whose class defines __eq__ and a value of another type: not equal, both
evaluated."""

from dataclasses import dataclass


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, A):
            return NotImplemented
        return self.n == other.n


class B:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, B) and self.n == other.n


class C:
    def __eq__(self, other: object) -> bool:
        if isinstance(other, C):
            return True
        return False


@dataclass
class D:
    n: int


def say[T](text: str, x: T) -> T:
    print(text)
    return x


a = A(1)
b = B(1)
print(a == 1, a != 1, 1 == a, a == "1", a == A(1), a != A(2))
print(a == b, b == a, b != C(), C() == C(), C() == 1.5)
print(D(1) == a, a == D(1), a == [1], (1, 2) != b)
print(say("left", a) == say("right", 3))
print(say("left", 3) != say("right", b))
if a == b or a != b:
    print("different")
