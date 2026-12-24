# SPDX-License-Identifier: MIT
"""Overloaded methods (typing.overload), special ones among them: a call takes the first overload
that takes its arguments, and gives its type; one implementation, as of an overloaded function."""

from dataclasses import dataclass
from typing import overload


class Delta:
    def __init__(self, days: int) -> None:
        self.days = days

    def __repr__(self) -> str:
        return f"Delta({self.days})"

    @overload
    def __truediv__(self, other: int) -> "Delta": ...
    @overload
    def __truediv__(self, other: "Delta") -> float: ...
    def __truediv__(self, other: "int | Delta") -> "Delta | float":
        if isinstance(other, Delta):
            return self.days / other.days
        return Delta(self.days // other)


class Date:
    def __init__(self, day: int) -> None:
        self.day = day

    def __repr__(self) -> str:
        return f"Date({self.day})"

    def __add__(self, other: Delta) -> "Date":
        return Date(self.day + other.days)

    @overload
    def __sub__(self, other: "Date") -> Delta: ...
    @overload
    def __sub__(self, other: Delta) -> "Date": ...
    def __sub__(self, other: "Date | Delta") -> "Delta | Date":
        if isinstance(other, Delta):
            return Date(self.day - other.days)
        return Delta(self.day - other.day)

    @overload
    def replace(self, day: int, times: int = ...) -> "Date": ...
    @overload
    def replace(self, day: None = ...) -> "Date | None": ...
    def replace(self, day: int | None = None, times: int = 1) -> "Date | None":
        return None if day is None else Date(day * times)


class Stamp(Date):
    def __init__(self, day: int, hour: int) -> None:
        super().__init__(day)
        self.hour = hour

    def back(self) -> int:
        d = super().replace(self.day - 1)
        return d.day


class Shelf[T]:
    def __init__(self, items: list[T]) -> None:
        self.items = items

    @overload
    def __getitem__(self, i: int) -> T: ...
    @overload
    def __getitem__(self, i: str) -> T: ...
    def __getitem__(self, i: int | str) -> T:
        if isinstance(i, int):
            return self.items[i]
        return self.items[len(i)]


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    @overload
    def __mul__(self, k: float) -> "Vec": ...
    @overload
    def __mul__(self, k: "Vec") -> float: ...
    def __mul__(self, k: "float | Vec") -> "Vec | float":
        if isinstance(k, Vec):
            return self.x * k.x + self.y * k.y
        return Vec(self.x * k, self.y * k)


def at(n: int) -> Date:
    print("at", n)
    return Date(n)


a = Date(10)
b = Date(3)
d = a - b
print(d, d.days, (a - d).day, a - Delta(4), a + (a - b))
print(at(9) - at(5), at(9) - Delta(5))
print(d / 2, d / Delta(2))
a -= Delta(1)
print(a)
print(a.replace(4).day, a.replace(4, 3), a.replace(day=2, times=5), a.replace())
s = Stamp(20, 5)
print(s - b, s - Delta(1), s.back())
print(Vec(1.0, 2.0) * 2.0, Vec(1.0, 2.0) * Vec(3.0, 4.0))
shelf = Shelf(["p", "q", "r"])
print(shelf[2], shelf["a"].upper())
