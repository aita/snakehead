# SPDX-License-Identifier: MIT
"""abs(), round(), int(), float() and divmod() of objects, through the methods of their class."""

from typing import overload


class Span:
    def __init__(self, days: int, name: str = "s") -> None:
        self.days = days
        self.name = name

    def __repr__(self) -> str:
        return f"{self.name}{self.days}"

    def __abs__(self) -> "Span":
        print("abs", self.days)
        return Span(-self.days) if self.days < 0 else self

    def __int__(self) -> int:
        return self.days

    def __float__(self) -> float:
        return self.days + 0.5

    def __round__(self, ndigits: int | None = None) -> str:
        return f"rounded {self.days} {ndigits}"

    def __divmod__(self, other: "Span") -> "tuple[int, Span]":
        q, r = divmod(self.days, other.days)
        return q, Span(r)


class Index:
    def __init__(self, n: int) -> None:
        self.n = n

    def __index__(self) -> int:
        return self.n


class Money:
    def __init__(self, cents: int) -> None:
        self.cents = cents

    @overload
    def __round__(self, ndigits: None = ...) -> int: ...
    @overload
    def __round__(self, ndigits: int) -> "Money": ...
    def __round__(self, ndigits: int | None = None) -> "int | Money":
        if ndigits is None:
            return round(self.cents / 100)
        return Money(round(self.cents, ndigits - 2))

    def __neg__(self) -> "Money":
        return Money(-self.cents)

    def __abs__(self) -> "Money":
        return self if self.cents >= 0 else -self


class Debt(Money):
    def __abs__(self) -> Money:
        return Money(0)


def total(m: Money) -> int:
    return abs(m).cents


s = Span(-3)
print(abs(s), abs(Span(4)), int(s) + 1, float(s), abs(s).days)
print(round(s), round(s, 2), round(s, ndigits=1), round(s, None))
q, r = divmod(Span(17), Span(5))
print(q, r, divmod(Span(9), Span(4)))
print(int(Index(7)), float(Index(7)))
m = Money(1257)
print(round(m), round(m, 1).cents, abs(-m).cents, total(m), total(Debt(-5)))
