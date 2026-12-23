"""Containers whose elements are words with a type (enum members, tuples) in a `T | None`, a union
and a dict of any key: printed, compared, and shared by the tuple that holds them."""

from enum import Enum, IntEnum, StrEnum


class E(Enum):
    A = 1
    B = 2


class I(IntEnum):
    X = 5
    Y = 6


class S(StrEnum):
    P = "p"
    Q = "q"


def a(n: int) -> list[tuple[int, str]] | None:
    return [(n, "a")] if n else None


def b(n: int) -> list[E] | None:
    return [E.B] if n else None


def c(n: int) -> dict[str, E] | None:
    return {"k": E.B} if n else None


def d(n: int) -> dict[E, int] | int:
    return {E.B: 3} if n else 4


def e(n: int) -> dict[str, tuple[int, float]] | None:
    return {"k": (1, 2.5)} if n else None


def g(n: int) -> list[list[tuple[E, int]]] | str:
    return [[(E.A, 1)]] if n else "s"


def h(n: int) -> list[I] | None:
    return [I.Y] if n else None


def i(n: int) -> list[S] | None:
    return [S.Q] if n else None


def j(n: int) -> set[E] | None:
    return {E.A} if n else None


def k(n: int) -> list[E | None] | None:
    return [E.A, None] if n else None


def m(n: int) -> list[bool] | None:
    return [True] if n else None


def o(n: int) -> tuple[list[E], bool] | None:
    return ([E.A], True) if n else None


print(a(3), a(0), a(3) == a(3), a(3) == a(4), a(3) == [(3, "a")])
print(
    b(1),
    b(0),
    b(1) == b(1),
    b(1) == [E.A],
    c(1),
    c(1) == c(1),
    d(1),
    d(1) == d(1),
    d(1) == d(0),
)
print(e(1), e(1) == e(1), g(1), g(1) == g(1), h(1), i(1), i(1) == i(1))
print(j(1) == j(1), k(1), k(1) == k(1), m(1), o(1), o(1) == o(1))
for x in [(3, "a")]:
    print(x[0] + 1, x[1])
bb = b(1)
if bb is not None:
    print(bb[0], bb[0] is E.B)
