# SPDX-License-Identifier: MIT
# A T: Ordered given a type parameter that a list of types or a base class bounds
from dataclasses import dataclass

from snakehead.types import Ordered


@dataclass(order=True)
class D:
    a: int
    b: str


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "V") -> bool:
        return self.n < other.n

    def __le__(self, other: "V") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "V") -> bool:
        return self.n > other.n

    def __ge__(self, other: "V") -> bool:
        return self.n >= other.n


class W(V):
    pass


def middle[T: Ordered](xs: list[T]) -> T:
    return sorted(xs)[len(xs) // 2]


def of_list[T: (int, D, V)](xs: list[T]) -> T:
    return middle(xs)


def of_bound[T: V](xs: list[T]) -> T:
    return middle(xs)


print(
    of_list([3, 1, 2]),
    of_list([D(2, "x"), D(1, "z"), D(1, "a")]),
    of_list([V(5), V(1), V(3)]).n,
)
print(of_bound([W(5), W(1), W(3)]).n, of_bound([V(9), V(2)]).n)
