"""A type parameter used as a dict key or a set element: the hash of what it stands for is made
wherever the generic function or class is given it."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Key:
    n: int


@dataclass(frozen=True)
class Other:
    s: str
    k: Key


class P:
    pass


class Q:
    pass


class R:
    pass


def uniq[T](xs: list[T]) -> int:
    s: set[T] = set()
    for x in xs:
        s.add(x)
    return len(s)


def inner[T](x: T, y: T) -> int:
    d = {x: 1, y: 2}
    return len(d)


def outer[U](a: U, b: U) -> int:
    return inner(a, b)


class Repo[K, V]:
    def __init__(self) -> None:
        self.d: dict[K, V] = {}

    def put(self, k: K, v: V) -> int:
        self.d[k] = v
        return len(self.d)


class Mid[A](Repo[A, int]):
    pass


class Rows(Mid[Q]):
    pass


class Keys(Repo[Other, str]):
    pass


class Bag[E]:
    def __init__(self) -> None:
        self.xs: list[E] = []

    def add(self, x: E) -> int:
        self.xs.append(x)
        return len({y for y in self.xs})


print(uniq([Key(1), Key(1), Key(2)]), uniq([P(), P()]), outer(R(), R()), outer(Key(1), Key(1)))
rows = Rows()
q = Q()
print(rows.put(q, 1), rows.put(q, 2), rows.put(Q(), 3))
keys = Keys()
print(keys.put(Other("a", Key(1)), "x"), keys.put(Other("a", Key(1)), "y"), keys.put(Other("a", Key(2)), "z"))
bag: Bag[P] = Bag()
print(bag.add(P()), bag.add(P()))
