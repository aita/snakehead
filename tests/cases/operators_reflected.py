# SPDX-License-Identifier: MIT
"""The reflected operators (__radd__, __rmul__...): the right operand's method, where the left's class
has none or does not take it; and `return NotImplemented`, CPython's TypeError where no other method
is left to ask."""

from dataclasses import dataclass


class Delta:
    def __init__(self, days: int) -> None:
        self.days = days

    def __repr__(self) -> str:
        return f"Delta({self.days})"

    def __mul__(self, k: int) -> "Delta":
        print("mul", k)
        return Delta(self.days * k)

    def __rmul__(self, k: int) -> "Delta":
        print("rmul", k)
        return Delta(k * self.days)

    def __radd__(self, other: int) -> "Delta":
        if isinstance(other, int):
            return self + other
        return NotImplemented

    def __rsub__(self, other: "int | str") -> str:
        return f"{other} - {self.days}"

    def __add__(self, other: "Delta | int") -> "Delta":
        if isinstance(other, Delta):
            return Delta(self.days + other.days)
        if other > 0:
            return Delta(self.days + other)
        return NotImplemented

    def __floordiv__(self, other: "Delta | int | None") -> int:
        if isinstance(other, Delta) and other.days != 0:
            return self.days // other.days
        return NotImplemented


class Date:
    def __init__(self, day: int) -> None:
        self.day = day

    def __repr__(self) -> str:
        return f"Date({self.day})"

    def __add__(self, other: Delta) -> "Date":
        if isinstance(other, Delta):
            print("add")
            return Date(self.day + other.days)
        return NotImplemented

    def __radd__(self, other: Delta) -> "Date":
        print("radd")
        return Date(self.day + other.days)


class Scale:
    def __rmul__(self, d: Date) -> int:
        return d.day * 100

    def __radd__(self, d: "Date | float") -> str:
        return "scaled " + (repr(d) if isinstance(d, Date) else str(d))


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def __mul__(self, k: float) -> "Vec":
        return Vec(self.x * k, self.y * k)

    def __rmul__(self, k: float) -> "Vec":
        return Vec(k * self.x, k * self.y)

    def __rmatmul__(self, k: list[int]) -> float:
        return k[0] * self.x + k[1] * self.y


def num(n: int) -> int:
    print("num", n)
    return n


def delta(n: int) -> Delta:
    print("delta", n)
    return Delta(n)


print(num(2) * delta(3))
print(delta(3) * num(2))
print(5 + Delta(2), 5 - Delta(2), "x" - Delta(3))
print(Date(1) + Delta(2))
print(Date(4) * Scale(), Date(4) + Scale(), 1.5 + Scale())
print(2.0 * Vec(1.0, 2.0), Vec(1.0, 2.0) * 3.0, [1, 2] @ Vec(3.0, 4.0))
n = 7
n2 = n * Delta(2)
print(n2, Delta(1) + Delta(2), Delta(1) + 4)
for bad in (0, 1):
    try:
        print(Delta(1) + (bad - 1))
    except TypeError as e:
        print(e)
for d in [Delta(2), Delta(0)]:
    try:
        print(Delta(4) // d)
    except TypeError as e:
        print(e)
try:
    print(Delta(4) // None)
except TypeError as e:
    print(e)
try:
    print(Delta(4) // 2)
except TypeError as e:
    print(e)
