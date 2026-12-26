# Generic code given classes of the program, by a call, as a function value, through another generic, a closure, a
# method and a base: which classes a type parameter stands for, and the ==, order, hash and text it needs of them.
from collections.abc import Callable
from dataclasses import dataclass
from typing import NamedTuple

from snakehead.types import Ordered


@dataclass
class Plain:
    n: int


@dataclass
class Below(Plain):
    m: int


@dataclass(frozen=True)
class Key:
    n: int
    s: str


@dataclass(order=True)
class Rank:
    n: int


class Place(NamedTuple):
    n: int


class Own:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, o: "Own") -> bool:
        return self.n > o.n

    def __le__(self, o: "Own") -> bool:
        return self.n >= o.n

    def __gt__(self, o: "Own") -> bool:
        return self.n < o.n

    def __ge__(self, o: "Own") -> bool:
        return self.n <= o.n


def has[T](xs: list[T], x: T) -> bool:
    return x in xs


def among[T](xs: list[T], y: T) -> bool:
    def same(x: T) -> bool:
        return has([x], y)

    return any(same(x) for x in xs)


def distinct[T](xs: list[T]) -> int:
    seen: dict[T, int] = {}
    for x in xs:
        seen[x] = 1
    return len(seen)


def less[T: Ordered](x: T, y: T) -> bool:
    return x < y


def order[T: Ordered](xs: list[T]) -> list[T]:
    return sorted(xs)


class Bag[T]:
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def __contains__(self, x: T) -> bool:
        return x in self.xs

    def __repr__(self) -> str:
        return f"Bag({self.xs!r})"


class Ranks(Bag[Rank]):
    pass


def main() -> None:
    f: Callable[[list[Plain], Plain], bool] = among
    ps: list[Plain] = [Below(1, 2), Plain(3)]
    print(f(ps, Plain(3)), f(ps, Below(1, 2)), f(ps, Plain(1)))
    g: Callable[[list[Key]], int] = distinct
    print(g([Key(1, "a"), Key(1, "a"), Key(2, "a")]))
    h: Callable[[Own, Own], bool] = less
    print(h(Own(1), Own(2)), [o.n for o in order([Own(1), Own(3), Own(2)])])
    p: Callable[[Place, Place], bool] = less
    r: Callable[[list[Rank]], list[Rank]] = order
    print(p(Place(1), Place(2)), [k.n for k in r([Rank(2), Rank(1)])])
    b = Ranks([Rank(1)])
    print(b, Rank(1) in b, Rank(2) in b, Bag([Key(1, "k")]))


main()
