"""Cached functions whose arguments are objects, or that a method calls."""

import functools
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    x: int
    y: str


class Q:
    def __init__(self, k: int) -> None:
        self.k = k

    def __hash__(self) -> int:
        return hash(self.k)

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Q) and o.k == self.k

    def twice(self) -> int:
        return double(self, self.k)


@functools.cache
def show(p: P, n: int = 1) -> str:
    print("show", p, n)
    return p.y * n


@functools.lru_cache(maxsize=3, typed=False)
def double(q: Q, k: int) -> int:
    print("double", q.k)
    return q.k + k


@functools.cache
def edges(n: int) -> list[int]:
    return [n]


@functools.cache
def words(xs: tuple[str, int], fs: frozenset[int]) -> int:
    print("words")
    return len(xs[0]) + xs[1] + len(fs)


print(
    show(P(1, "a")),
    show(P(1, "a")),
    show(P(1, "a"), 2),
    show(n=2, p=P(1, "a")),
    show(p=P(1, "a"), n=2),
)
print(Q(3).twice(), Q(3).twice(), double(Q(3), 3), double.cache_info())
edges(1).append(5)
print(edges(1), edges(2))
print(words(("a", 1), frozenset([1, 2])), words(("a", 1), frozenset([2, 1])))
