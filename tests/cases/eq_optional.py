# SPDX-License-Identifier: MIT
"""== and != of objects that may be None, whose class defines an __eq__."""

from dataclasses import dataclass


class T:
    def __init__(self, n: int = 0) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, T):
            return NotImplemented
        print("eq", self.n)
        return self.n == other.n


class U(T):
    pass


@dataclass(frozen=True)
class V:
    x: int

    def __eq__(self, other: object) -> bool:
        return isinstance(other, V) and self.x % 10 == other.x % 10


class Holder:
    def __init__(self, t: T | None) -> None:
        self.t = t

    def same(self, other: "Holder") -> bool:
        return self.t == other.t


def make(n: int) -> T | None:
    print("make", n)
    if n < 0:
        return None
    return T(n)


def compare(x: T | None, y: T | None, u: U | None) -> None:
    print(x == T(), T() == x, x != T(1), x == y, x != y)
    print(x == u, u == y)


compare(T(), T(), None)
compare(None, T(), None)
compare(T(1), None, None)
compare(None, None, None)
compare(T(1), T(1), None)
compare(T(2), None, U(2))
print(make(1) == make(1), make(-1) != make(2), make(-1) == make(-1))
print(
    Holder(None).same(Holder(None)),
    Holder(T(3)).same(Holder(T(3))),
    Holder(T(3)).same(Holder(None)),
)


def values(a: V | None, b: V | None) -> None:
    print(a == b, a != b, a == V(12), a == None)


values(V(2), V(12))
values(None, V(2))
values(None, None)
if make(5) == T(5) and make(-1) == None:
    print("done")
