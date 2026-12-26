# SPDX-License-Identifier: MIT
# A generic function as a function value orders the objects it is given by their own methods, as a call of it does,
# and what those methods raise reaches the handler; == of a dataclass compares its fields there too
from collections.abc import Callable
from dataclasses import dataclass

from snakehead.types import Ordered


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, o: "V") -> bool:
        return self.n < o.n

    def __le__(self, o: "V") -> bool:
        return self.n <= o.n

    def __gt__(self, o: "V") -> bool:
        return self.n > o.n

    def __ge__(self, o: "V") -> bool:
        return self.n >= o.n


class Bad:
    def __lt__(self, o: "Bad") -> bool:
        raise ValueError("no lt")

    def __le__(self, o: "Bad") -> bool:
        raise ValueError("no le")

    def __gt__(self, o: "Bad") -> bool:
        raise ValueError("no gt")

    def __ge__(self, o: "Bad") -> bool:
        raise ValueError("no ge")


@dataclass
class P:
    n: int


def less[T: Ordered](x: T, y: T) -> bool:
    return x < y


def order[T: Ordered](xs: list[T]) -> list[T]:
    return sorted(xs)


def least[T: Ordered](xs: list[T]) -> T:
    return min(xs)


def holds[T](xs: list[T], x: T) -> bool:
    return x in xs


def main() -> None:
    a: Callable[[V, V], bool] = less
    b: Callable[[list[V]], list[V]] = order
    c: Callable[[list[V]], V] = least
    p = V(2)
    q = V(1)
    print(a(p, q), a(q, p), a(p, p))
    print([v.n for v in b([V(3), V(1), V(2)])], c([V(3), V(1), V(2)]).n)
    d: Callable[[Bad, Bad], bool] = less
    try:
        print(d(Bad(), Bad()))
    except ValueError as e:
        print("caught", e)
    h: Callable[[list[P], P], bool] = holds
    print(h([P(1)], P(1)), h([P(1)], P(2)))


main()
