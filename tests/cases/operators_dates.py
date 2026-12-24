# SPDX-License-Identifier: MIT
"""The operators of a small date and timedelta, written as the standard library writes them:
overloads, `return NotImplemented` and `__radd__ = __add__`."""

from typing import overload


class timedelta:
    def __init__(self, days: int = 0, seconds: int = 0) -> None:
        self.days = days + seconds // 86400
        self.seconds = seconds % 86400

    def __repr__(self) -> str:
        return f"timedelta({self.days}, {self.seconds})"

    def __add__(self, other: "timedelta") -> "timedelta":
        if isinstance(other, timedelta):
            return timedelta(self.days + other.days, self.seconds + other.seconds)
        return NotImplemented

    def __radd__(self, other: "timedelta") -> "timedelta":
        return self + other

    def __sub__(self, other: "timedelta") -> "timedelta":
        if isinstance(other, timedelta):
            return self + -other
        return NotImplemented

    def __rsub__(self, other: "timedelta") -> "timedelta":
        if isinstance(other, timedelta):
            return -self + other
        return NotImplemented

    def __neg__(self) -> "timedelta":
        return timedelta(-self.days, -self.seconds)

    @overload
    def __floordiv__(self, other: "timedelta") -> int: ...
    @overload
    def __floordiv__(self, other: int) -> "timedelta": ...
    def __floordiv__(self, other: "int | timedelta") -> "int | timedelta":
        if not isinstance(other, (int, timedelta)):
            return NotImplemented
        us = self.days * 86400 + self.seconds
        if isinstance(other, timedelta):
            return us // (other.days * 86400 + other.seconds)
        return timedelta(0, us // other)

    @overload
    def __truediv__(self, other: "timedelta") -> float: ...
    @overload
    def __truediv__(self, other: float) -> "timedelta": ...
    def __truediv__(self, other: "float | timedelta") -> "float | timedelta":
        us = self.days * 86400 + self.seconds
        if isinstance(other, timedelta):
            return us / (other.days * 86400 + other.seconds)
        return timedelta(0, int(us / other))

    def __mul__(self, other: "int | float") -> "timedelta":
        if isinstance(other, int):
            return timedelta(self.days * other, self.seconds * other)
        if isinstance(other, float):
            return timedelta(0, int((self.days * 86400 + self.seconds) * other))
        return NotImplemented

    __rmul__ = __mul__

    def __lt__(self, other: "timedelta") -> bool:
        if isinstance(other, timedelta):
            return (self.days, self.seconds) < (other.days, other.seconds)
        return NotImplemented


class date:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"date({self.n})"

    def __add__(self, other: timedelta) -> "date":
        if isinstance(other, timedelta):
            return date(self.n + other.days)
        return NotImplemented

    __radd__ = __add__

    @overload
    def __sub__(self, other: "date") -> timedelta: ...
    @overload
    def __sub__(self, other: timedelta) -> "date": ...
    def __sub__(self, other: "timedelta | date") -> "timedelta | date":
        if isinstance(other, timedelta):
            return self + timedelta(-other.days)
        if isinstance(other, date):
            return timedelta(self.n - other.n)
        return NotImplemented


t = timedelta(1, 30)
d = date(5)
print(t + t, t - t, 2 * t, t * 1.5, t // t, t // 2, t / t, t / 2, t < t + t)
print(d + t, t + d, d - t, d - date(1), (d - date(1)).days)
try:
    print(2.5 * t, (t + t) * 2)
except TypeError as e:
    print(e)
