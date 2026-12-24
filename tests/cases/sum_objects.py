# SPDX-License-Identifier: MIT
# sum() of objects by their __add__, begun by __radd__ of the int 0 or by a start, and of lists
from dataclasses import dataclass


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, other: "V") -> "V":
        print(f"{self.n}+{other.n}", end=" ")
        return V(self.n + other.n)

    def __radd__(self, other: int) -> "V":
        print(f"{other}+r{self.n}", end=" ")
        return V(self.n + other)


class Num:
    def __init__(self, n: int) -> None:
        self.n = n

    def __add__(self, other: "Num | int") -> "Num":
        if isinstance(other, int):
            return Num(self.n + other)
        return Num(self.n + other.n)

    def __radd__(self, other: "Num | int") -> "Num":
        return self + other


@dataclass(frozen=True)
class P:
    x: float
    y: float

    def __add__(self, other: "P") -> "P":
        return P(self.x + other.x, self.y + other.y)


class Strict:
    def __add__(self, other: "Strict") -> "Strict":
        raise ValueError("no sums")


vs = [V(1), V(2), V(3)]
print(sum(vs, V(10)).n)
total = sum(vs)
print(total.n if isinstance(total, V) else total)
none = sum(vs[:0])
print("none", none.n if isinstance(none, V) else none, sum(vs[:0], V(7)).n)
print(
    sum([Num(x) for x in range(4)], Num(0)).n,
    sum((V(x) for x in range(3)), start=V(0)).n,
)
print(
    sum([P(1.0, 2.0), P(0.5, 0.5)], P(0.0, 0.0)),
    sum([[1], [2, 3]], []),
    sum([[0.5]], [1.5]),
)
try:
    sum([Strict()], Strict())
except ValueError as e:
    print(e)


def over(xs: list[V], first: V) -> int:
    n = 0
    for _ in range(2):
        n += sum(xs, first).n
    return n + sum([sum([v, v], v).n for v in xs])


print(over(vs, V(0)))
