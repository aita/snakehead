# SPDX-License-Identifier: MIT
# collections.abc.Hashable as a bound, alone and in a Protocol beside Ordered, and hash(x) of a type parameter's value
from collections.abc import Hashable
from dataclasses import dataclass
from enum import Enum
from typing import Protocol

from snakehead.types import Ordered


class Key(Ordered, Hashable, Protocol):
    pass


class Ranked(Key, Protocol):
    pass


class Named(Hashable, Protocol):
    name: str


class V:
    def __init__(self, n: int) -> None:
        self.n = n
        self.name = f"v{n}"

    def __eq__(self, other: object) -> bool:
        return isinstance(other, V) and self.n == other.n

    def __hash__(self) -> int:
        return self.n - 1

    def __lt__(self, other: "V") -> bool:
        return self.n < other.n

    def __le__(self, other: "V") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "V") -> bool:
        return self.n > other.n

    def __ge__(self, other: "V") -> bool:
        return self.n >= other.n


class Strict:
    def __hash__(self) -> int:
        raise ValueError("no hash")


@dataclass(frozen=True)
class P:
    x: int
    name: str


def unique[T: Hashable](xs: list[T]) -> list[T]:
    seen: set[T] = set()
    out: list[T] = []
    for x in xs:
        if x not in seen:
            seen.add(x)
            out.append(x)
    return out


def ranks[T: Key](xs: list[T]) -> dict[T, int]:
    return {x: i for i, x in enumerate(sorted(xs))}


def top[T: Ranked](xs: list[T]) -> T:
    return max(ranks(xs))


def buckets[T: Hashable](xs: list[T], n: int) -> list[int]:
    out = [0] * n
    for x in xs:
        out[hash(x) % n] += 1
    return out


def same_hash[T](x: T, y: T) -> bool:
    return hash(x) == hash(y)


def names[T: Named](xs: list[T]) -> list[str]:
    known = {x: x.name for x in xs}
    return list(known.values())


class Memo[K: Hashable, V]:
    def __init__(self) -> None:
        self.known: dict[K, V] = {}

    def put(self, k: K, v: V) -> V:
        self.known[k] = v
        return v


print(
    unique([1, 2, 1]),
    unique(["a", "b", "a"]),
    [v.n for v in unique([V(1), V(2), V(1)])],
    unique([(1, "a"), (1, "a")]),
)
print(
    unique([P(1, "p"), P(1, "p"), P(2, "q")]),
    ranks(["b", "a"]),
    {v.n: r for v, r in ranks([V(5), V(3)]).items()},
)
print(top([3, 1, 2]), top([V(1), V(9)]).n)
print(
    buckets([1, 2, 3, 8], 4),
    buckets([V(0), V(1), V(6)], 3),
    buckets([True, False], 2),
    buckets([1.5, 2.0], 5),
)
print(
    same_hash(1, 1),
    same_hash("ab", "ab"),
    same_hash((1, 2.5), (1, 2.5)),
    same_hash(V(0), V(0)),
    hash(V(0)),
)
print(names([V(2), V(1), V(2)]))
m = Memo[tuple[int, str], int]()
print(m.put((1, "a"), 5), m.known)
try:
    print(same_hash(Strict(), Strict()))
except ValueError as e:
    print(e)
