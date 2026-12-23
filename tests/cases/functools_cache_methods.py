"""functools.cache and lru_cache on methods: self is a part of the key."""

from collections.abc import Callable
from dataclasses import dataclass
from functools import cache, lru_cache


@dataclass(frozen=True)
class Grid:
    w: int
    h: int

    @cache
    def ways(self, x: int, y: int) -> int:
        if x >= self.w or y >= self.h:
            return 0
        if (x, y) == (self.w - 1, self.h - 1):
            return 1
        return self.ways(x + 1, y) + self.ways(x, y + 1)

    @lru_cache(maxsize=2)
    def name(self, p: str = "g", *, n: int = 1) -> str:
        print("name", self, p, n)
        return f"{p}{self.w}x{self.h}" * n

    @cache
    def show(self) -> None:
        print("show", self.w)


class Node:
    def __init__(self, k: int) -> None:
        self.k = k
        self.runs = 0

    def __hash__(self) -> int:
        return self.k

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Node) and o.k == self.k

    @cache
    def total(self, n: int) -> int:
        self.runs += 1
        return self.k + n


class Leaf(Node):
    def go(self) -> int:
        return self.total(1) + self.total(n=1)


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def main() -> None:
    g = Grid(12, 12)
    print(g.ways(0, 0), Grid.ways.cache_info())
    print(
        g.name(), g.name(), Grid(12, 12).name(), g.name("g"), g.name(p="g"), g.name(n=2)
    )
    print(Grid.name.cache_info())
    Grid.name.cache_clear()
    print(Grid.name.cache_info().currsize)
    g.show()
    g.show()
    Grid(1, 2).show()
    a, b = Node(1), Node(1)
    print(a.total(1), b.total(1), a.runs, b.runs, a.total(2), a.total(n=2), a.runs)
    print(Leaf(7).go(), Leaf(7).go(), Node.total.cache_info())
    print(apply(a.total, 1), a.runs)


main()
